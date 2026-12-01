extends Node

## 比赛层 headless 断言：配置校验、槽位映射、部署自查、计分、排名、跑完一场。

var _failures: Array[String] = []
var _checks := 0

func check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("  PASS  ", label)
	else:
		_failures.append(label)
		print("  FAIL  ", label)

func suite(title: String) -> void:
	print("\n== ", title, " ==")

func _ready() -> void:
	_test_config_file()
	_test_slot_mapping()
	await _test_run_and_score()

	print("\n%d checks, %d failed" % [_checks, _failures.size()])
	# 哨兵：只有真正跑完才会打印。协程被提前掐断时它能立刻暴露"假绿"
	print("SUITE_DONE")
	get_tree().quit(1 if _failures.size() > 0 else 0)

# ---------------- helpers ----------------

func _packed_tank() -> PackedScene:
	var unit := TankAgent.new()
	unit.name = "TestTank"
	var scene := PackedScene.new()
	scene.pack(unit)
	unit.free()
	return scene

func _config(unit_scenes: Array, duration := 5.0, size := 15) -> MatchConfig:
	var cfg := MatchConfig.new()
	cfg.seed_value = 7
	cfg.duration_sec = duration
	cfg.maze = {"size": size}
	for i in MatchConfig.TEAM_COUNT:
		var own: Array = []
		if i < unit_scenes.size():
			var scene = unit_scenes[i]
			if scene != null:
				own.append(scene)
		cfg.teams.append({"name": "T%d" % i, "color": "", "scenes": own})
	return cfg

# ---------------- 用例 ----------------

func _test_config_file() -> void:
	suite("比赛配置（JSON）")
	var cfg := MatchConfig.from_file("res://teams/example/match.json")
	check(cfg != null, "示例配置可加载")
	check(cfg.validate().is_empty(), "示例配置合规: %s" % str(cfg.validate()))
	check(cfg.teams.size() == 4, "示例配置有 4 支队伍")
	check(cfg.units_per_team() == 1, "示例配置每队 1 台")
	check(cfg.duration_sec > 0.0, "时长 %.1f s" % cfg.duration_sec)

	var missing := MatchConfig.from_file("res://teams/does_not_exist.json")
	check(missing == null, "不存在的配置返回 null（不静默降级）")

	var bad := MatchConfig.new()
	bad.schema = 99
	bad.duration_sec = 1.0
	bad.teams = []
	check(not bad.validate().is_empty(), "坏配置能报出问题: %s" % str(bad.validate()).substr(0, 60))

	var too_many := MatchConfig.new()
	too_many.duration_sec = 30.0
	for i in 4:
		too_many.teams.append({"name": "T", "scenes": [null, null, null, null]})
	check(not too_many.validate().is_empty(), "超过每队 3 台上限被拒")

	var lop := MatchConfig.new()
	lop.duration_sec = 30.0
	lop.teams = [
		{"name": "A", "scenes": [null]},
		{"name": "B", "scenes": []},
	]
	check(not lop.warnings().is_empty(), "有队伍没提交单位时给出警告: %s" % str(lop.warnings()))

	var uneven := MatchConfig.new()
	uneven.duration_sec = 30.0
	uneven.teams = [
		{"name": "A", "scenes": [null, null]},
		{"name": "B", "scenes": [null]},
	]
	check(not uneven.warnings().is_empty(), "人数不对等（2 vs 1）给出警告")

func _test_slot_mapping() -> void:
	suite("槽位映射（team*3+slot）")
	check(MatchConfig.team_of_slot(0) == 0 and MatchConfig.team_of_slot(2) == 0, "前 3 槽属于 team0")
	check(MatchConfig.team_of_slot(3) == 1, "第 4 槽属于 team1")
	check(MatchConfig.team_of_slot(11) == 3 and MatchConfig.slot_of_index(11) == 2, "第 12 槽 = team3-2")
	check(MatchConfig.slot_of_index(7) == 1, "下标 7 = slot 1")

	var scene := _packed_tank()
	var cfg := MatchConfig.new()
	cfg.duration_sec = 10.0
	for i in 4:
		cfg.teams.append({"name": "T%d" % i, "scenes": []})
	var row: Dictionary = cfg.teams[2]
	row["scenes"] = [null, scene]
	cfg.teams[2] = row
	var slots := cfg.slot_scenes()
	check(slots.size() == 12, "槽位数组固定 12 项")
	check(slots[7] == scene, "team2 的 unit1 → 下标 7")
	check(slots[0] == null and slots[11] == null, "未提交的槽位是 null")

func _test_run_and_score() -> void:
	suite("部署自查与计分")
	var scene := _packed_tank()
	var cfg := _config([scene, scene, scene, scene], 5.0, 15)
	var arena := MatchRunner.build_arena(cfg)
	check(arena != null, "能按配置建场地")
	add_child(arena)
	await get_tree().process_frame
	check(arena.slot_scenes.size() == 12, "场地收到 12 个槽位场景")
	check(arena.units_deployed == 4, "4 台模板车部署成功（实际 %d）" % arena.units_deployed)

	var runner := MatchRunner.new()
	add_child(runner)
	runner.attach(arena, cfg)

	var report := runner.check()
	check(bool(report["ok"]), "自查通过: %s" % str(report["deployed"]))
	check(int(report["deployed"]) == 4 and int(report["rejected"]) == 0, "自查计数 4/0")
	check((report["slots"] as Array).size() == 12, "自查覆盖 12 个槽位")
	check(str((report["slots"] as Array)[0]["unit"]) != "", "自查给出单位名")

	# —— 计分：合成的裁判事件（不依赖真的打中）——
	runner._on_hit({"attacker_team": 0, "damage": 42.0, "killed": false})
	runner._on_hit({"attacker_team": 0, "damage": 21.0, "killed": false})
	runner._on_hit({"attacker_team": 1, "damage": 0.0, "killed": false})   # 友军/保护期 0 伤害
	runner._on_hit({"attacker_team": 0, "damage": 42.0, "killed": true})
	runner._on_hit({"attacker_team": -1, "damage": 42.0, "killed": true})  # 无归属（如出界）
	var d := runner.to_dict()
	var rows: Array = d["teams"]
	check(int((rows[0] as Dictionary)["kills"]) == 1, "击杀记在攻击者队伍（team0=1）")
	check(is_equal_approx(float((rows[0] as Dictionary)["damage"]), 105.0),
		"伤害累加正确（%0.1f）" % float((rows[0] as Dictionary)["damage"]))
	check(is_equal_approx(float((rows[1] as Dictionary)["damage"]), 0.0), "0 伤害不计入")
	check(int(d["winner_team"]) == 0, "有击杀的队伍获胜")
	check(int((d["ranking"] as Array)[0]) == 0, "排名第一是 team0")
	var events: Dictionary = d["events"]
	check(int(events["hits"]) == 5 and int(events["deaths"]) == 0, "事件计数（命中 5 / 阵亡 0）")

	# —— 全平 → 平局（不能因为下标小就判赢）——
	var cfg2 := _config([scene, scene, scene, scene], 5.0, 15)
	var arena2 := MatchRunner.build_arena(cfg2)
	add_child(arena2)
	await get_tree().process_frame
	var runner2 := MatchRunner.new()
	add_child(runner2)
	runner2.attach(arena2, cfg2)
	var d2 := runner2.to_dict()
	check(int(d2["winner_team"]) == -1, "全平是平局（winner_team=-1）")
	check((d2["ranking"] as Array).size() == 4, "排名覆盖 4 支队伍")
	check(int((d2["ranking"] as Array)[0]) == 0 and int((d2["ranking"] as Array)[3]) == 3,
		"全平时排名稳定按顺序（0,1,2,3）")

	# —— 提交物示例：.tres 里配好的参数必须真的生效 ——
	var light := load("res://teams/example/light_tank.tscn") as PackedScene
	check(light != null, "示例坦克（带 .tres 参数）能加载")
	var probe := light.instantiate() as TankAgent
	add_child(probe)
	await get_tree().process_frame
	check(probe != null and probe.spec != null, "示例坦克带上了 TankSpec")
	check(is_equal_approx(probe.spec.max_speed, 13.0), "参数来自 .tres（max_speed=%.1f）" % probe.spec.max_speed)
	check(probe.spec.is_legal(), "示例参数合规: %s" % str(probe.spec.violations()))
	check(probe.get_parent() != null, "示例坦克能入树")

	# —— 真跑一小段：4 台木头车 1 秒，谁也没事 ——
	var ran := await runner2.run(1.0)
	check(float(ran["elapsed_sec"]) >= 0.9, "跑了约 1 秒（%.2f）" % float(ran["elapsed_sec"]))
	check(int(ran["winner_team"]) == -1, "没人开火 → 平局")
	for row in (ran["teams"] as Array):
		check(int((row as Dictionary)["survivors"]) == 1, "%s 存活 1 台" % str((row as Dictionary)["name"]))
	check(int((ran["events"] as Dictionary)["hits"]) == 0, "没有命中事件")
