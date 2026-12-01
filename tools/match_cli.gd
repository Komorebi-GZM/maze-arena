extends Node

## 比赛入口（无头）：读 match.json → 装配四队坦克 → 跑完 → 输出比分。
##
##   godot --headless --path . res://tools/match_cli.tscn -- --config=teams/match.json
##   ... -- --config=... --check        # 只校验部署，不打（提交前自查）
##   ... -- --config=... --out=match.json --quiet
##
## 推荐用 tools/launch.sh match / check 调用。

const PREFIX := "MATCH_RESULT "

const HELP := """
比赛入口（无头）

  --config=PATH     比赛配置 JSON（必填，见 teams/match.example.json）
  --out=PATH        把结果 JSON 另存一份
  --check           只校验槽位部署，不打比赛（提交前自查）
  --duration=SEC    把单回合缩短到 SEC 秒（冒烟测试用，≥5）
  --seed=INT        覆盖配置里的地图种子
  --quiet           只输出 MATCH_RESULT 行
  --help            显示本帮助

退出码：0 正常；1 有单位被拒绝部署；2 配置/参数错误
"""

const KNOWN_KEYS: Array[String] = [
	"config", "out", "check", "duration", "seed", "quiet", "help",
]

func _ready() -> void:
	var args := ArenaCli.parse_args(OS.get_cmdline_user_args())
	if args.has("help"):
		print(HELP)
		get_tree().quit(0)
		return
	var unknown: Array[String] = []
	for key in args.keys():
		if not KNOWN_KEYS.has(str(key)):
			unknown.append("--%s" % key)
	if not unknown.is_empty():
		printerr("未知参数: %s；见 --help" % ", ".join(PackedStringArray(unknown)))
		get_tree().quit(2)
		return

	var quiet := args.has("quiet")
	var path := String(args.get("config", ""))
	if path.is_empty():
		printerr("缺少 --config=<比赛配置>")
		get_tree().quit(2)
		return
	var cfg := MatchConfig.from_file(path)
	if cfg == null:
		printerr("无法读取比赛配置: %s（文件不存在、不是 JSON 对象，或路径写错）" % path)
		get_tree().quit(2)
		return
	if args.has("seed"):
		cfg.seed_value = int(args["seed"])
	if args.has("duration"):
		# --duration 是"把这局缩短到 N 秒"的冒烟开关，单回合长度也要一起改，
		# 否则 round_sec > 0 时它会被 effective_round_sec() 忽略
		cfg.duration_sec = float(args["duration"])
		cfg.round_sec = cfg.duration_sec
	var problems := cfg.validate()
	if not problems.is_empty():
		for p in problems:
			printerr("配置错误: %s" % p)
		get_tree().quit(2)
		return
	for w in cfg.warnings():
		if not quiet:
			print("提示: %s" % w)

	var arena := MatchRunner.build_arena(cfg)
	if arena == null:
		printerr("场地场景加载失败")
		get_tree().quit(2)
		return
	add_child(arena)
	await get_tree().process_frame

	var runner := MatchRunner.new()
	runner.name = "MatchRunner"
	add_child(runner)
	runner.attach(arena, cfg)

	if args.has("check"):
		var report := runner.check()
		print(PREFIX + JSON.stringify(report))
		if not quiet:
			print("部署自查：成功 %d 台，被拒 %d 台（每队上限 %d）" % [
				int(report["deployed"]), int(report["rejected"]), int(report["units_per_team"])])
			for row in (report["slots"] as Array):
				var slot: Dictionary = row
				if bool(slot["deployed"]):
					print("  team%d-%d  OK   %s" % [int(slot["team"]), int(slot["slot"]), str(slot["unit"])])
				elif str(slot["error"]) != "":
					print("  team%d-%d  FAIL %s" % [int(slot["team"]), int(slot["slot"]), str(slot["error"])])
		get_tree().quit(0 if bool(report["ok"]) else 1)
		return

	var result := await runner.run()
	print(PREFIX + JSON.stringify(result))
	var rejected := int((result["events"] as Dictionary)["rejected"])
	if not quiet:
		_print_summary(result)
	var out_path := String(args.get("out", ""))
	if not out_path.is_empty():
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		if f == null:
			printerr("结果写入失败 %s: %s" % [out_path, error_string(FileAccess.get_open_error())])
			get_tree().quit(2)
			return
		f.store_string(JSON.stringify(result, "  ", false))
		f.close()
		if not quiet:
			print("结果已写入 ", out_path)
	get_tree().quit(1 if rejected > 0 else 0)

func _print_summary(result: Dictionary) -> void:
	var teams: Array = result["teams"]
	var rounds: Array = result["rounds"]
	var secs := 0.0
	for r in rounds:
		secs += float((r as Dictionary)["sec"])
	print("比分（seed=%d，回合 %d，实际 %.1f s）：" % [
		int(result["seed"]), int(result["rounds_configured"]), secs])
	for row in teams:
		var t: Dictionary = row
		print("  %-10s 胜场 %-2d 得分 %-6.1f 击杀 %-3d 伤害 %-7.1f 存活 %d/%d" % [
			str(t["name"]), int(t["round_wins"]), float(t["score"]),
			int(t["kills"]), float(t["damage"]), int(t["survivors"]), int(t["deployed"])])
	if not rounds.is_empty():
		var bits := []
		for r in rounds:
			var d: Dictionary = r
			var w := int(d["winner_team"])
			bits.append("R%d:%s" % [int(d["index"]) + 1, "平" if w < 0 else str(teams[w]["name"])])
		print("  回合：" + "  ".join(PackedStringArray(bits)))
	var tb: Dictionary = result.get("tiebreak", {})
	if not tb.is_empty() and bool(tb.get("used", false)):
		var tw := int(tb["winner_team"])
		var tlabel := "平局" if tw < 0 else str(teams[tw]["name"])
		print("  加时：%s（%s，%.1f s，每队 %d 台）" % [
			tlabel, str(tb["reason"]), float(tb["sec"]), int(tb["units"])])
	var winner := int(result["winner_team"])
	if winner < 0:
		print("  结果：平局（或没有分出胜负）")
	else:
		for row in teams:
			if int((row as Dictionary)["index"]) == winner:
				print("  结果：%s 胜" % str((row as Dictionary)["name"]))
	var events: Dictionary = result["events"]
	print("  事件：命中 %d，阵亡 %d，违规 %d，被拒 %d" % [
		int(events["hits"]), int(events["deaths"]), int(events["violations"]), int(events["rejected"])])
