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
	_test_capture_point()
	await _test_run_and_score()
	await _test_rounds()
	await _test_objective_integration()
	await _test_capture_scores_end_to_end()
	await _test_comeback()
	await _test_hold_break()
	await _test_tiebreak()
	await _test_respawn()
	await _test_random_maps()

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

	arena.queue_free()
	arena2.queue_free()
	await get_tree().process_frame

func _test_capture_point() -> void:
	suite("夺点逻辑（纯逻辑，不含计分）")
	var p := CapturePoint.new()
	p.center = Vector3.ZERO
	p.radius = 5.0
	p.capture_sec = 2.0
	p.decay_sec = 2.0

	check(p.contains(Vector3(3.0, 0.0, 0.0)), "半径内判定为在圈内")
	check(not p.contains(Vector3(6.0, 0.0, 0.0)), "半径外判定为不在圈内")
	check(p.state == CapturePoint.STATE_NEUTRAL, "初始中立")
	p.tick(0.5, {})
	check(p.state == CapturePoint.STATE_NEUTRAL, "没人时保持中立")

	# 一队独占 → 涨进度
	for i in 8:
		p.tick(0.25, {0: 1})
	check(p.owner_team == 0, "独占 2 s 后归 team0（实际 owner=%d）" % p.owner_team)
	check(p.state == CapturePoint.STATE_HELD, "状态变为 held")
	var r := p.tick(0.25, {0: 2})
	check(p.progress == 1.0 and p.owner_team == 0, "已占领后进度保持 1")

	# 两队争夺 → 冻结，不会被抢
	var frozen := p.progress
	p.tick(0.5, {0: 1, 1: 1})
	check(p.state == CapturePoint.STATE_CONTESTED, "两队同圈 → contended")
	check(is_equal_approx(p.progress, frozen), "争夺时进度冻结")

	# 敌方独占 → 先清零再从头涨
	p.tick(0.5, {1: 1})
	check(p.pending_team == 1 and p.progress < 0.5, "敌方开始抢点，进度从头来")
	for i in 12:
		p.tick(0.25, {1: 1})
	check(p.owner_team == 1, "敌方抢满后易主（owner=%d）" % p.owner_team)

	# 没人 → 衰减回中立
	for i in 12:
		p.tick(0.25, {})
	check(p.state == CapturePoint.STATE_NEUTRAL and p.owner_team == -1, "无人后回落为中立")

func _test_rounds() -> void:
	suite("回合制与夺点计分")
	var scene := _packed_tank()
	var cfg := _config([scene, scene, scene, scene], 5.0, 15)
	cfg.rounds = 2
	cfg.round_sec = 1.0
	cfg.score_limit = 0.0
	var arena := MatchRunner.build_arena(cfg)
	add_child(arena)
	await get_tree().process_frame
	var runner := MatchRunner.new()
	add_child(runner)
	runner.attach(arena, cfg)

	# 计分累加：只有"独占且已占领"才加分
	var ids_before := []
	for i in 4:
		var slot: SpawnSlot = arena.slots[i]
		ids_before.append(slot.deployed_unit.get_instance_id() if is_instance_valid(slot.deployed_unit) else -1)
	check(int(runner._best_round_score()) == 0, "开局没有得分")

	arena.objective.owner_team = 0
	arena.objective.state = CapturePoint.STATE_HELD
	runner._accrue(1.5)
	check(is_equal_approx(float(runner._round_score[0]), 1.5), "独占时按秒得分（%.1f）" % float(runner._round_score[0]))
	check(int(runner._round_winner()) == 0, "有得分的队伍赢下该回合")

	arena.objective.state = CapturePoint.STATE_CONTESTED
	runner._accrue(1.0)
	check(is_equal_approx(float(runner._round_score[0]), 1.5), "争夺时不加分")

	arena.objective.owner_team = -1
	arena.objective.state = CapturePoint.STATE_NEUTRAL
	runner._accrue(1.0)
	check(is_equal_approx(float(runner._round_score.get(1, 0.0)), 0.0), "中立时谁都不加分")

	# 跑两个回合
	var result := await runner.run()
	check(int(result["rounds_configured"]) == 2, "配置了 2 个回合")
	check((result["rounds"] as Array).size() == 2, "实际跑了 2 个回合（%d）" % (result["rounds"] as Array).size())
	for row in (result["rounds"] as Array):
		check(int((row as Dictionary)["winner_team"]) == -1, "木头车没人占点 → 每回合平局")
	check(int(result["winner_team"]) == -1, "系列赛全平 → 平局")
	for row in (result["teams"] as Array):
		check(int((row as Dictionary)["round_wins"]) == 0, "%s 回合胜场 0" % str((row as Dictionary)["name"]))

	# 回合重开会重新部署（新实例）
	var ids_after := []
	for i in 4:
		var slot2: SpawnSlot = arena.slots[i]
		ids_after.append(slot2.deployed_unit.get_instance_id() if is_instance_valid(slot2.deployed_unit) else -1)
	check(ids_before != ids_after, "回合重开重新部署了车体")
	check(arena.objective.owner_team == -1, "回合重开时夺点归零")

	arena.queue_free()
	await get_tree().process_frame

func _test_objective_integration() -> void:
	suite("夺点集成（裁判统计圈内单位 → 占领）")
	var scene := _packed_tank()
	var cfg := _config([scene, scene], 5.0, 15)
	var arena := MatchRunner.build_arena(cfg)
	add_child(arena)
	await get_tree().process_frame
	var director: CombatDirector = arena.combat
	check(director != null and director.objective != null, "场地创建了夺点")
	check(director.objective.owner_team == -1, "开局中立")

	director.objective.capture_sec = 0.3
	var changes: Array = []
	director.objective_changed.connect(func(info: Dictionary) -> void: changes.append(info))

	var slot: SpawnSlot = arena.slots[0]
	var unit: Node3D = slot.deployed_unit
	check(is_instance_valid(unit), "team0 有车可操作")
	director.teleport_unit(unit, Vector3.ZERO)     # 挪进圈心（同步防瞬移基线）
	for i in 40:
		await get_tree().physics_frame
	check(int(director.objective.owner_team) == 0, "team0 独占后占下夺点（owner=%d）" % director.objective.owner_team)
	check(director.objective.state == CapturePoint.STATE_HELD, "状态 held")
	check(changes.size() >= 1, "归属变化广播了事件（%d 次）" % changes.size())

	# 敌方也进来 → 变成争夺
	var enemy: Node3D = (arena.slots[MazeGenerator.SLOTS_PER_TEAM] as SpawnSlot).deployed_unit
	director.teleport_unit(enemy, Vector3(1.0, 0.0, 0.0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(director.objective.state == CapturePoint.STATE_CONTESTED, "两队同圈 → contested")

	# 我方撤出 → 敌方独占开始抢点
	director.teleport_unit(unit, Vector3(20.0, 0.0, 20.0))   # 撤出圈子（仍在场地内）
	director.objective.capture_sec = 0.3
	for i in 40:
		await get_tree().physics_frame
	check(int(director.objective.owner_team) == 1, "敌方抢下夺点（owner=%d）" % director.objective.owner_team)

	# 观测里能读到夺点状态（用还在场的敌方车验证）
	if is_instance_valid(enemy) and enemy.has_method("objective_state"):
		var st: Dictionary = enemy.call("objective_state")
		check(int(st.get("owner_team", -9)) == 1, "车辆观测读到「我方已持有」（owner=1）")
		check(bool(st.get("inside", false)), "该车仍在圈内")

	arena.queue_free()
	await get_tree().process_frame

func _set_team_hull(arena: ArenaMain, team: int, value: float) -> void:
	for slot in arena.slots:
		var s := slot as SpawnSlot
		if s == null or s.team_index != team:
			continue
		if not is_instance_valid(s.deployed_unit):
			continue
		var st = arena.combat._units.get(s.deployed_unit.get_instance_id())
		if st != null:
			st.hull = value

func _garrison_scene() -> PackedScene:
	var unit = load("res://tools/fixtures/garrison.gd").new()
	unit.name = "Garrison"
	var scene := PackedScene.new()
	scene.pack(unit)
	unit.free()
	return scene

func _test_capture_scores_end_to_end() -> void:
	suite("端到端：占点 → 计分 → 分出胜负")
	var garrison := _garrison_scene()
	var idle := _packed_tank()
	var cfg := _config([garrison, idle, idle, idle], 5.0, 15)
	cfg.capture_sec = 1.0
	cfg.round_sec = 4.0
	var arena := MatchRunner.build_arena(cfg)
	add_child(arena)
	await get_tree().process_frame
	var runner := MatchRunner.new()
	add_child(runner)
	runner.attach(arena, cfg)
	check(is_equal_approx(arena.objective.capture_sec, 1.0), "配置里的 capture_sec 生效（%.2f）" % arena.objective.capture_sec)

	var result := await runner.run()
	var rows: Array = result["teams"]
	var alpha: Dictionary = rows[0]
	check(float(alpha["score"]) > 1.0, "占点方拿到了分（%.1f）" % float(alpha["score"]))
	check(int(alpha["round_wins"]) == 1, "赢下该回合")
	check(int(result["winner_team"]) == 0, "比赛判给占点方")
	for i in range(1, 4):
		check(float((rows[i] as Dictionary)["score"]) == 0.0,
			"%s 没占点所以 0 分" % str((rows[i] as Dictionary)["name"]))
	check(int((result["events"] as Dictionary)["objective_changes"]) >= 1, "归属变化被记录")

	arena.queue_free()
	await get_tree().process_frame

func _test_comeback() -> void:
	suite("反杀机制：击杀分 + 领先悬赏 + 终局加权")
	var scene := _packed_tank()
	var cfg := _config([scene, scene], 5.0, 15)
	cfg.kill_score = 6.0
	cfg.bounty_ratio = 0.25
	cfg.bounty_cap = 30.0
	cfg.final_phase_ratio = 0.25
	cfg.final_phase_multiplier = 1.5
	var arena := MatchRunner.build_arena(cfg)
	add_child(arena)
	await get_tree().process_frame
	var runner := MatchRunner.new()
	add_child(runner)
	runner.attach(arena, cfg)

	# 1) 基础击杀分（没有分差 → 没有悬赏）
	runner._on_hit({"attacker_team": 1, "team": 0, "damage": 42.0, "killed": true})
	check(is_equal_approx(float(runner._round_score[1]), 6.0), "击杀得基础分 6（%.1f）" % float(runner._round_score[1]))
	check(int(runner._bounties_awarded) == 0, "分差为 0 时没有悬赏")

	# 2) 打死领先方 → 基础分 + 悬赏（分差 20-6=14，×0.25 = 3.5）
	runner._round_score[0] = 20.0
	runner._on_hit({"attacker_team": 1, "team": 0, "damage": 42.0, "killed": true})
	check(is_equal_approx(float(runner._bounty_points[1]), 3.5), "悬赏 = 分差 × 比例（%.2f）" % float(runner._bounty_points[1]))
	check(is_equal_approx(float(runner._round_score[1]), 15.5), "落后方一次击杀 +9.5（%.1f）" % float(runner._round_score[1]))
	check(int(runner._bounties_awarded) == 1, "记录了一次悬赏")

	# 3) 打死非领先方 → 只有基础分
	runner._on_hit({"attacker_team": 0, "team": 1, "damage": 42.0, "killed": true})
	check(is_equal_approx(float(runner._kill_points[0]), 6.0), "打非领先方只拿基础分（%.1f）" % float(runner._kill_points[0]))
	check(is_equal_approx(float(runner._bounty_points[0]), 0.0), "非领先方不产生悬赏")

	# 4) 悬赏封顶（分差 100，×0.25 = 25 < cap 30；先测 25）
	runner._round_score[0] = 100.0
	runner._round_score[1] = 0.0
	var before := float(runner._round_score[1])
	runner._on_hit({"attacker_team": 1, "team": 0, "damage": 42.0, "killed": true})
	check(is_equal_approx(float(runner._round_score[1]) - before, 31.0), "一次击毁领先方拿 31 分（6+25）")

	# 5) 封顶生效：分差 400 → 悬赏仍 ≤ 30
	runner._round_score[0] = 400.0
	runner._round_score[1] = 0.0
	before = float(runner._round_score[1])
	runner._on_hit({"attacker_team": 1, "team": 0, "damage": 42.0, "killed": true})
	check(is_equal_approx(float(runner._round_score[1]) - before, 36.0), "悬赏封顶 30（6+30）")

	# 6) 终局加权：最后 25% 时间里击杀分 ×1.5
	runner._round_limit = 90.0
	runner._round_elapsed = 10.0
	check(is_equal_approx(float(runner._phase_multiplier()), 1.0), "平时击杀分不加成")
	runner._round_elapsed = 80.0
	check(is_equal_approx(float(runner._phase_multiplier()), 1.5), "最后 25% 时间 ×1.5")
	runner._round_score[0] = 400.0
	before = float(runner._round_score[1])
	runner._on_hit({"attacker_team": 1, "team": 0, "damage": 42.0, "killed": true})
	check(is_equal_approx(float(runner._round_score[1]) - before, 54.0), "终局一次击杀 9 + 30×1.5 = 54")

	# 7) 领先方有悬赏标记（可视化）
	runner._round_elapsed = 10.0
	runner._round_score[0] = 50.0
	runner._round_score[1] = 0.0
	runner._refresh_bounty_markers()
	var markers := 0
	for child in arena.get_children():
		if child is BountyMarker:
			markers += 1
	check(markers == 1, "领先方仅有的 1 台车带悬赏环（%d）" % markers)
	runner._round_score[0] = 0.0
	runner._refresh_bounty_markers()
	await get_tree().process_frame      # queue_free 要到帧末才真正移除
	markers = 0
	for child in arena.get_children():
		if child is BountyMarker:
			markers += 1
	check(markers == 0, "没有领先后标记被清掉")

	arena.queue_free()
	await get_tree().process_frame

func _test_hold_break() -> void:
	suite("击杀打断占领")
	var point := CapturePoint.new()
	point.radius = 5.0
	var noop := point.break_hold(1, 0.25)
	check(not bool(noop["changed"]), "中立时打断是空操作")

	point.owner_team = 0
	point.progress = 1.0
	point.state = CapturePoint.STATE_HELD
	var r := point.break_hold(1, 0.25)
	check(bool(r["changed"]) and point.owner_team == -1, "打死占点方 → 归属被打掉")
	check(is_equal_approx(point.progress, 0.25), "击杀方白得 1/4 进度（%.2f）" % point.progress)
	check(int(point.pending_team) == 1, "进度记在击杀方名下")

	# 比赛层：击杀持点方要真的触发打断
	var scene := _packed_tank()
	var cfg := _config([scene, scene], 5.0, 15)
	var arena := MatchRunner.build_arena(cfg)
	add_child(arena)
	await get_tree().process_frame
	var runner := MatchRunner.new()
	add_child(runner)
	runner.attach(arena, cfg)
	arena.objective.owner_team = 0
	arena.objective.progress = 1.0
	arena.objective.state = CapturePoint.STATE_HELD
	runner._on_hit({"attacker_team": 1, "team": 0, "damage": 42.0, "killed": true})
	check(arena.objective.owner_team == -1, "比赛里击杀占点方 → 点归中立")
	check(int(runner._hold_breaks) == 1, "统计了一次打断")

	# 关掉规则就不生效
	cfg.hold_break_enabled = false
	arena.objective.owner_team = 0
	arena.objective.progress = 1.0
	arena.objective.state = CapturePoint.STATE_HELD
	runner._on_hit({"attacker_team": 1, "team": 0, "damage": 42.0, "killed": true})
	check(arena.objective.owner_team == 0, "hold_break_enabled=false 时不打断")

	arena.queue_free()
	await get_tree().process_frame

func _test_tiebreak() -> void:
	suite("平局加时（每队 1 台的单挑）")
	var scene := _packed_tank()
	var cfg := _config([scene, scene, scene, scene], 5.0, 15)
	cfg.rounds = 1
	cfg.round_sec = 1.0
	cfg.tiebreak_units = 1
	cfg.tiebreak_sec = 1.0
	var arena := MatchRunner.build_arena(cfg)
	add_child(arena)
	await get_tree().process_frame
	var runner := MatchRunner.new()
	add_child(runner)
	runner.attach(arena, cfg)

	# 4 台木头车 → 全场 0 分 → 触发加时
	var result := await runner.run()
	check(bool((result["tiebreak"] as Dictionary).get("used", false)), "平局触发了加时")
	check(int(result["winner_team"]) == -1, "加时也没分出胜负 → 仍然平局")
	check(str((result["tiebreak"] as Dictionary)["reason"]) == "draw", "加时原因是 draw")
	check(int((result["tiebreak"] as Dictionary)["units"]) == 1, "加时每队只出 1 台")

	# 加时判定：先见血 / 先占点 / 按伤害 / 平
	runner._tiebreak_first_kill_team = 2
	var o1 := runner._tiebreak_outcome()
	check(int(o1["winner"]) == 2 and str(o1["reason"]) == "first_blood", "先见血 → 击杀方胜")

	runner._tiebreak_first_kill_team = -1
	arena.objective.owner_team = 3
	arena.objective.state = CapturePoint.STATE_HELD
	var o2 := runner._tiebreak_outcome()
	check(int(o2["winner"]) == 3 and str(o2["reason"]) == "capture", "先占点 → 占点方胜")

	arena.objective.owner_team = -1
	arena.objective.state = CapturePoint.STATE_NEUTRAL
	runner._tiebreak_damage[1] = 50.0
	var o3 := runner._tiebreak_outcome()
	check(int(o3["winner"]) == 1 and str(o3["reason"]) == "damage", "时限内按伤害定")

	runner._tiebreak_damage[1] = 0.0
	var o4 := runner._tiebreak_outcome()
	check(int(o4["winner"]) == -1 and str(o4["reason"]) == "draw", "都没有 → 还是平局")

	# 血量兜底：伤害都 0 时按剩余血量定
	_set_team_hull(arena, 0, 30.0)
	_set_team_hull(arena, 1, 90.0)
	_set_team_hull(arena, 2, 50.0)
	_set_team_hull(arena, 3, 10.0)
	var o5 := runner._tiebreak_outcome()
	check(int(o5["winner"]) == 1 and str(o5["reason"]) == "hp",
		"血量兜底：剩血最多的赢（winner=%d reason=%s）" % [int(o5["winner"]), str(o5["reason"])])

	# 前两名并列 → 双双淘汰，顺延给第三
	for t in 4:
		_set_team_hull(arena, t, 100.0)
	runner._tiebreak_damage[0] = 50.0
	runner._tiebreak_damage[1] = 50.0
	runner._tiebreak_damage[2] = 10.0
	runner._tiebreak_damage[3] = 0.0
	var o6 := runner._tiebreak_outcome()
	check(int(o6["winner"]) == 2 and str(o6["reason"]) == "cascade",
		"前二并列 → 他俩淘汰、顺延给第三（winner=%d）" % int(o6["winner"]))

	# 关掉顺延 → 并列就是平局
	cfg.tiebreak_cascade = false
	var o7 := runner._tiebreak_outcome()
	check(int(o7["winner"]) == -1 and str(o7["reason"]) == "draw", "关掉顺延后并列仍是平局")
	cfg.tiebreak_cascade = true

	# 全员并列 → 全淘汰 → 平局
	for t in 4:
		runner._tiebreak_damage[t] = 0.0
		_set_team_hull(arena, t, 100.0)
	var o8 := runner._tiebreak_outcome()
	check(int(o8["winner"]) == -1 and str(o8["reason"]) == "draw", "全员并列 → 全淘汰 → 平局")

	arena.queue_free()
	await get_tree().process_frame

	# 每队 2 台时，加时只会出 1 台（单挑口径）
	var cfg2 := MatchConfig.new()
	cfg2.seed_value = 7
	cfg2.duration_sec = 5.0
	cfg2.maze = {"size": 15}
	for i in MatchConfig.TEAM_COUNT:
		var own: Array = []
		if i < 2:
			own = [scene, scene]
		cfg2.teams.append({"name": "T%d" % i, "color": "", "scenes": own})
	cfg2.rounds = 1
	cfg2.round_sec = 1.0
	cfg2.tiebreak_units = 1
	cfg2.tiebreak_sec = 1.0
	var arena2 := MatchRunner.build_arena(cfg2)
	add_child(arena2)
	await get_tree().process_frame
	check(arena2.units_deployed == 4, "加时前每队 2 台（共 %d）" % arena2.units_deployed)
	var runner2 := MatchRunner.new()
	add_child(runner2)
	runner2.attach(arena2, cfg2)
	await runner2.run()
	var after := 0
	for slot in arena2.slots:
		var sp := slot as SpawnSlot
		if sp != null and is_instance_valid(sp.deployed_unit):
			after += 1
	check(after == 2, "加时后只剩每队 1 台（共 %d）" % after)

	arena2.queue_free()
	await get_tree().process_frame

func _test_respawn() -> void:
	suite("复活时长函数（死亡时刻 → 复活时长）")
	check(is_equal_approx(RespawnRule.delay(0.0, 90.0, 8.0, 2.0), 8.0), "回合开始就死 → 等满 8 s")
	check(is_equal_approx(RespawnRule.delay(90.0, 90.0, 8.0, 2.0), 2.0), "回合末尾才死 → 只等 2 s")
	check(is_equal_approx(RespawnRule.delay(45.0, 90.0, 8.0, 2.0), 5.0), "中点 → 5 s（线性）")
	check(RespawnRule.delay(10.0, 90.0, 8.0, 2.0) > RespawnRule.delay(80.0, 90.0, 8.0, 2.0),
		"越靠后越快（单调）")
	check(is_equal_approx(RespawnRule.delay(45.0, 90.0, 8.0, 2.0, true, "all"), 0.0),
		"追分阶段 all → 秒复活")
	check(is_equal_approx(RespawnRule.delay(45.0, 90.0, 8.0, 2.0, true, "trailing", true), 0.0),
		"trailing 模式下落后方秒复活")
	check(is_equal_approx(RespawnRule.delay(45.0, 90.0, 8.0, 2.0, true, "trailing", false), 5.0),
		"trailing 模式下领先方仍按曲线等")

	# 比赛层：死了要真的进队列、到点真的重新出厂
	var scene := _packed_tank()
	var cfg := _config([scene, scene], 5.0, 15)
	cfg.respawn_enabled = true
	cfg.respawn_early = 8.0
	cfg.respawn_late = 2.0
	var arena := MatchRunner.build_arena(cfg)
	add_child(arena)
	await get_tree().process_frame
	var runner := MatchRunner.new()
	add_child(runner)
	runner.attach(arena, cfg)
	runner._round_active = true
	runner._round_limit = 60.0
	runner._round_elapsed = 0.0

	var slot: SpawnSlot = arena.slots[0]
	var unit: Node3D = slot.deployed_unit
	arena.combat.clear_protection(unit)          # 出生保护期内不掉血
	var old_id := unit.get_instance_id()
	for i in 5:
		arena.combat.apply_damage(unit, Vector3(0.0, 0.9, 0.0), Vector3.FORWARD, Vector3.FORWARD, "ap")
	check(runner._pending_respawns.size() == 1, "阵亡后进入复活队列")
	check(absf(float((runner._pending_respawns[0] as Dictionary)["at"]) - 8.0) < 0.05,
		"复活时刻 = 死亡时刻 0 + 8 s（实际 %.2f）" % float((runner._pending_respawns[0] as Dictionary)["at"]))
	check(not is_instance_valid(slot.deployed_unit), "阵亡后槽位空出来")

	runner._round_elapsed = 3.0
	runner._process_respawns()
	check(not is_instance_valid(slot.deployed_unit), "没到时间不复活")
	runner._round_elapsed = 9.0
	runner._process_respawns()
	check(is_instance_valid(slot.deployed_unit), "到点复活")
	check(slot.deployed_unit.get_instance_id() != old_id, "复活的是新实例")
	check(int(runner._respawns) == 1, "统计了 1 次复活")

	# 追分阶段：有队已占领 → 秒复活
	runner._round_score[1] = 40.0
	arena.objective.owner_team = 1
	arena.objective.state = CapturePoint.STATE_HELD
	var unit2: Node3D = slot.deployed_unit
	arena.combat.clear_protection(unit2)
	for i in 5:
		arena.combat.apply_damage(unit2, Vector3(0.0, 0.9, 0.0), Vector3.FORWARD, Vector3.FORWARD, "ap")
	runner._process_respawns()
	check(is_instance_valid(slot.deployed_unit) and int(runner._respawns) == 2,
		"追分阶段死亡后立刻复活")

	arena.queue_free()
	await get_tree().process_frame

func _test_random_maps() -> void:
	suite("地图随机生成（seed=0 → 随机，实际种子进结果）")
	var scene := _packed_tank()
	var cfg := _config([scene, scene, scene, scene], 5.0, 15)
	cfg.seed_value = 0
	cfg.maze_per_round = true
	cfg.rounds = 3
	cfg.round_sec = 1.0
	cfg.tiebreak_enabled = false
	var arena := MatchRunner.build_arena(cfg)
	add_child(arena)
	await get_tree().process_frame
	var runner := MatchRunner.new()
	add_child(runner)
	runner.attach(arena, cfg)
	var result := await runner.run()
	var maps: Array = result["maps"]
	check(maps.size() == 3, "3 个回合记录了 3 张地图（%d）" % maps.size())
	check(int(result["seed_requested"]) == 0, "请求的种子是 0（=随机）")
	check(int(result["seed"]) == int(maps[maps.size() - 1]), "结果里的 seed 是实际用到的最后一个")
	check(maps[0] != maps[1] or maps[1] != maps[2], "每回合确实换了不同的图")

	arena.queue_free()
	await get_tree().process_frame
