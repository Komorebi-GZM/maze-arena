extends Node

## 结果汇总（无头、零外部依赖）：把一批比赛结果 JSON 聚合成排名表。
##
##   bash tools/launch.sh standings --dir=results/20261201T2114 --out=results/20261201T2114/standings
##   bash tools/launch.sh standings --compare=results/a/seed-1.json,results/b/seed-1.json
##
## 只做统计：不仿真、不开 socket、不需要 Python（测评机上只要有 Godot）。

const PREFIX := "STANDINGS "

const HELP := """
结果汇总（无头）

  --dir=PATH       结果目录；读取其中所有 seed-*.json（match_cli --out 写出）
  --out=PREFIX     另写 PREFIX.md 与 PREFIX.csv
  --compare=A,B    逐字段比较两份结果 JSON（跨机复现校验）
  --quiet          只输出 STANDINGS 一行
  --help           本帮助

退出码：0 正常 / 比较一致；1 比较不一致；2 参数或数据错误
"""

const KNOWN_KEYS: Array[String] = ["dir", "out", "compare", "quiet", "help"]
## 排名口径：与比赛层一致（胜场 → 均分 → 场均击杀分 → 场均击杀 → 场均伤害）
const RANK_KEYS: Array[String] = ["wins", "avg_score", "avg_kill_points", "avg_kills", "avg_damage"]
## 跨机比较允许的误差（同一份代码理应逐位一致，留一点浮点余量）
const TOL := 1e-6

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

	if args.has("compare"):
		get_tree().quit(_compare(String(args["compare"])))
		return

	var dir := String(args.get("dir", ""))
	if dir.is_empty():
		printerr("缺少 --dir=<结果目录>")
		get_tree().quit(2)
		return
	var results := _load_dir(dir)
	if results.is_empty():
		printerr("目录里没有可读的 seed-*.json: %s" % dir)
		get_tree().quit(2)
		return

	var table := _aggregate(results)
	var out := String(args.get("out", ""))
	if not out.is_empty():
		_write_md(out + ".md", dir, results, table)
		_write_csv(out + ".csv", table)
	print(PREFIX + JSON.stringify({
		"matches": int(table["matches"]),
		"ranking": table["order"],
		"teams": table["teams"],
	}))
	if not args.has("quiet"):
		print(_render(dir, results, table))
	get_tree().quit(0)

# ---------------------------------------------------------------- 读取

func _load_dir(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		printerr("打不开目录: %s（%s）" % [dir, error_string(DirAccess.get_open_error())])
		return out
	for name in d.get_files():
		if not (name.begins_with("seed-") and name.ends_with(".json")):
			continue
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(name)))
		if typeof(data) != TYPE_DICTIONARY:
			printerr("跳过无法解析的文件: %s" % name)
			continue
		var r: Dictionary = data
		if int(r.get("schema", -1)) != 1:
			printerr("跳过 schema 不匹配的文件: %s" % name)
			continue
		out.append(r)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["seed"]) < int(b["seed"]))
	return out

# ---------------------------------------------------------------- 聚合

func _aggregate(results: Array) -> Dictionary:
	var teams_cfg: Array = (results[0] as Dictionary)["teams"]
	var count := teams_cfg.size()
	var acc: Array = []
	for i in count:
		acc.append({
			"index": i,
			"name": str((teams_cfg[i] as Dictionary)["name"]),
			"matches": 0, "wins": 0,
			"score_sum": 0.0, "kill_points_sum": 0.0, "kills": 0,
			"damage_sum": 0.0, "round_wins": 0,
			"best": -INF, "worst": INF,
		})
	var winners: Array = []
	for r in results:
		var rows: Array = r["teams"]
		if rows.size() != count:
			printerr("队伍数量与第一份结果不一致（seed=%d），跳过" % int(r["seed"]))
			continue
		var winner := int(r["winner_team"])
		winners.append({"seed": int(r["seed"]), "winner": winner})
		for i in count:
			var row: Dictionary = rows[i]
			var a: Dictionary = acc[i]
			if str(row["name"]) != str(a["name"]):
				printerr("队名顺序不一致（seed=%d，#%d）：%s vs %s" % [
					int(r["seed"]), i, str(row["name"]), str(a["name"])])
			var score := float(row["score"])
			a["matches"] = int(a["matches"]) + 1
			if winner == i:
				a["wins"] = int(a["wins"]) + 1
			a["score_sum"] = float(a["score_sum"]) + score
			a["kill_points_sum"] = float(a["kill_points_sum"]) + float(row.get("kill_points", 0.0))
			a["kills"] = int(a["kills"]) + int(row["kills"])
			a["damage_sum"] = float(a["damage_sum"]) + float(row["damage"])
			a["round_wins"] = int(a["round_wins"]) + int(row["round_wins"])
			a["best"] = maxf(float(a["best"]), score)
			a["worst"] = minf(float(a["worst"]), score)

	var matches := 0
	for a in acc:
		matches = maxi(matches, int((a as Dictionary)["matches"]))
	for a in acc:
		var n := maxi(int(a["matches"]), 1)
		a["avg_score"] = snappedf(float(a["score_sum"]) / n, 0.01)
		a["avg_kill_points"] = snappedf(float(a["kill_points_sum"]) / n, 0.01)
		a["avg_kills"] = snappedf(float(a["kills"]) / n, 0.01)
		a["avg_damage"] = snappedf(float(a["damage_sum"]) / n, 0.1)
		a["avg_round_wins"] = snappedf(float(a["round_wins"]) / n, 0.01)
		a["win_rate"] = snappedf(float(a["wins"]) / n, 0.001)

	var order: Array = []
	for i in count:
		order.append(i)
	order.sort_custom(func(x: int, y: int) -> bool:
		var a: Dictionary = acc[x]
		var b: Dictionary = acc[y]
		for k in RANK_KEYS:
			if absf(float(a[k]) - float(b[k])) > 1e-9:
				return float(a[k]) > float(b[k])
		return x < y)
	return {"matches": matches, "teams": acc, "order": order, "winners": winners}

func _same_rank(a: Dictionary, b: Dictionary) -> bool:
	for k in RANK_KEYS:
		if absf(float(a[k]) - float(b[k])) > 1e-9:
			return false
	return true

# ---------------------------------------------------------------- 渲染

func _render(dir: String, results: Array, table: Dictionary) -> String:
	var lines: Array[String] = []
	lines.append("")
	lines.append("汇总 %d 场（%s）" % [int(table["matches"]), dir])
	lines.append("")
	lines.append("| 名次 | 队伍 | 胜场 | 胜率 | 均分 | 场均击杀分 | 场均击杀 | 场均伤害 | 均回合胜 | 最好 | 最差 |")
	lines.append("|---|---|---|---|---|---|---|---|---|---|---|")
	var order: Array = table["order"]
	var teams: Array = table["teams"]
	var rank := 0
	var prev: Dictionary = {}
	for i in order.size():
		var t: Dictionary = teams[int(order[i])]
		if prev.is_empty() or not _same_rank(prev, t):
			rank = i + 1
		prev = t
		lines.append("| %d | %s | %d | %.0f%% | %.1f | %.1f | %.2f | %.1f | %.2f | %.1f | %.1f |" % [
			rank, str(t["name"]), int(t["wins"]), float(t["win_rate"]) * 100.0,
			float(t["avg_score"]), float(t["avg_kill_points"]), float(t["avg_kills"]),
			float(t["avg_damage"]), float(t["avg_round_wins"]),
			float(t["best"]), float(t["worst"])])
	var winners: Array = table["winners"]
	if not winners.is_empty():
		lines.append("")
		lines.append("每场胜者：")
		var bits: Array[String] = []
		for w in winners:
			var d: Dictionary = w
			var wi := int(d["winner"])
			var label := "平" if wi < 0 else str((teams[wi] as Dictionary)["name"])
			bits.append("seed %d → %s" % [int(d["seed"]), label])
		lines.append("  " + "；".join(PackedStringArray(bits)))
	return "\n".join(PackedStringArray(lines))

func _write_md(path: String, dir: String, results: Array, table: Dictionary) -> void:
	var body := "# 比赛结果汇总\n" + _render(dir, results, table) + "\n"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		printerr("写入失败 %s: %s" % [path, error_string(FileAccess.get_open_error())])
		return
	f.store_string(body)
	f.close()
	print("已写入 ", path)

func _write_csv(path: String, table: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		printerr("写入失败 %s: %s" % [path, error_string(FileAccess.get_open_error())])
		return
	f.store_string("rank,team,matches,wins,win_rate,avg_score,avg_kill_points,avg_kills,avg_damage,avg_round_wins,best,worst\n")
	var order: Array = table["order"]
	var teams: Array = table["teams"]
	for i in order.size():
		var t: Dictionary = teams[int(order[i])]
		f.store_string("%d,%s,%d,%d,%.3f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f\n" % [
			i + 1, str(t["name"]), int(t["matches"]), int(t["wins"]), float(t["win_rate"]),
			float(t["avg_score"]), float(t["avg_kill_points"]), float(t["avg_kills"]),
			float(t["avg_damage"]), float(t["avg_round_wins"]),
			float(t["best"]), float(t["worst"])])
	f.close()
	print("已写入 ", path)

# ---------------------------------------------------------------- 比较

func _compare(pair: String) -> int:
	var parts := pair.split(",", false)
	if parts.size() != 2:
		printerr("--compare 需要两个路径：A,B")
		return 2
	var a := _read_one(parts[0])
	var b := _read_one(parts[1])
	if a.is_empty() or b.is_empty():
		return 2
	var problems: Array[String] = []
	if int(a["seed"]) != int(b["seed"]):
		problems.append("种子不同：%d vs %d" % [int(a["seed"]), int(b["seed"])])
	var ta: Array = a["teams"]
	var tb: Array = b["teams"]
	if ta.size() != tb.size():
		problems.append("队伍数量不同：%d vs %d" % [ta.size(), tb.size()])
	else:
		for i in ta.size():
			var ra: Dictionary = ta[i]
			var rb: Dictionary = tb[i]
			if str(ra["name"]) != str(rb["name"]):
				problems.append("#%d 队名不同：%s vs %s" % [i, str(ra["name"]), str(rb["name"])])
			for key in ["score", "damage", "kill_points"]:
				if absf(float(ra[key]) - float(rb[key])) > TOL:
					problems.append("%s.%s：%.6f vs %.6f" % [
						str(ra["name"]), key, float(ra[key]), float(rb[key])])
			for key in ["kills", "round_wins"]:
				if int(ra[key]) != int(rb[key]):
					problems.append("%s.%s：%d vs %d" % [str(ra["name"]), key, int(ra[key]), int(rb[key])])
	if int(a["winner_team"]) != int(b["winner_team"]):
		problems.append("胜者不同：%d vs %d" % [int(a["winner_team"]), int(b["winner_team"])])
	print(PREFIX + JSON.stringify({
		"compare": "相同" if problems.is_empty() else "不同",
		"seed": int(a["seed"]), "problems": problems,
	}))
	if problems.is_empty():
		print("比较：两份结果逐字段一致（seed=%d，%d 队）" % [int(a["seed"]), ta.size()])
		return 0
	printerr("比较：发现 %d 处不同 —— 跨机复现失败，不要用这批结果排名" % problems.size())
	for p in problems:
		printerr("  " + p)
	return 1

func _read_one(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		printerr("文件不存在: %s" % path)
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		printerr("无法解析: %s" % path)
		return {}
	return data
