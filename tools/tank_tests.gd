extends Node

## 坦克参数骨架 headless 断言：公平契约、三维分数、交换律、审计带、纯数据往返、布局。
## 这里不涉及任何场景节点——参数层必须先被证明是自洽的，再谈建模与决策。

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
	_test_defaults()
	_test_envelope_and_parts()
	_test_hard_caps()
	_test_budget()
	_test_exchange()
	_test_audit()
	_test_plain_data()
	_test_layout()
	_test_builder()
	_test_action_protocol()
	await _test_control()
	await _test_env()
	await _test_adapter()
	await _test_fairness_enforcement()
	_test_baseline_consistency()
	_test_mlp_policy()

	print("\n%d checks, %d failed" % [_checks, _failures.size()])
	# 哨兵：只有真正跑完才会打印。协程被提前掐断时它能立刻暴露"假绿"
	print("SUITE_DONE")
	get_tree().quit(1 if _failures.size() > 0 else 0)

# ---------------- helpers ----------------

## 按"锚点反解"造一辆分数恰为 (tf, tm, tp)*100 的车，用来精确测试预算与交换律。
func _tuned(tf: float, tm: float, tp: float) -> TankSpec:
	var s := TankSpec.new()
	s.caliber_mm = 30.0 + tf * 100.0
	s.damage = 25.0 + tf * 425.0
	var dps := 8.0 + tf * 212.0
	s.reload_sec = maxf(s.damage / dps, WeaponTable.cooldown_of(s.primary_weapon))
	s.aim_time_sec = 1.0 / (0.2 + tf * 2.4)
	s.max_speed = 3.0 + tm * 19.0
	s.accel = 2.0 + tm * 20.0
	s.turn_rate = 15.0 + tm * 155.0
	s.turret_rate = 10.0 + tm * 90.0
	s.hull_hp = 50.0 + tp * 120.0
	s.front_mm = 15.0 + tp * 195.0
	s.side_mm = 10.0 + tp * 120.0
	s.rear_mm = 8.0 + tp * 102.0
	return s

func _has_prefix(list: Array, prefix: String) -> bool:
	for item in list:
		if str(item).begins_with(prefix):
			return true
	return false

# ---------------- 用例 ----------------

func _test_defaults() -> void:
	suite("默认参数合规")
	var s := TankSpec.new()
	var v := s.violations()
	check(v.is_empty(), "默认 TankSpec 合规: %s" % str(v))
	check(s.primary_weapon == "ap", "默认主武器在武器表内")
	var sc := s.scores()
	var total := TankLimits.total_of(sc)
	check(total <= TankLimits.TOTAL_MAX + 0.05, "默认总分 %.1f ≤ %.0f" % [total, TankLimits.TOTAL_MAX])
	check(total >= TankLimits.DIM_MIN * 3.0, "默认总分不是白给（%.1f）" % total)
	for dim in TankLimits.DIMS:
		var val := float(sc[dim])
		check(val >= TankLimits.DIM_MIN - 0.05 and val <= TankLimits.DIM_MAX + 0.05,
			"%s=%.1f 落在 [%.0f, %.0f]" % [dim, val, TankLimits.DIM_MIN, TankLimits.DIM_MAX])

func _test_envelope_and_parts() -> void:
	suite("包围盒与部位声明")
	var s := TankSpec.new()
	var layout := s.layout()
	var env := layout.envelope
	check(is_equal_approx(env.position.y, 0.0), "车底贴地 y=%.3f" % env.position.y)
	check(env.size.x >= TankLimits.ENVELOPE_MIN.x - 0.001 and env.size.x <= TankLimits.ENVELOPE_MAX.x + 0.001,
		"宽 %.2f 在 %.1f–%.1f" % [env.size.x, TankLimits.ENVELOPE_MIN.x, TankLimits.ENVELOPE_MAX.x])
	check(env.size.y >= TankLimits.ENVELOPE_MIN.y - 0.001 and env.size.y <= TankLimits.ENVELOPE_MAX.y + 0.001,
		"高 %.2f 在 %.1f–%.1f" % [env.size.y, TankLimits.ENVELOPE_MIN.y, TankLimits.ENVELOPE_MAX.y])
	check(env.size.z >= TankLimits.ENVELOPE_MIN.z - 0.001 and env.size.z <= TankLimits.ENVELOPE_MAX.z + 0.001,
		"长 %.2f 在 %.1f–%.1f" % [env.size.z, TankLimits.ENVELOPE_MIN.z, TankLimits.ENVELOPE_MAX.z])

	var parts := layout.combat_parts()
	check(parts.has("hull") and parts.has("turret") and parts.has("track"), "部位声明含 hull/turret/track")
	var problems := HitZones.validate_parts(parts, env)
	check(problems.is_empty(), "部位声明过裁判校验: %s" % str(problems))

	# 命中点分类应当命中对应部位
	var turret_box: AABB = parts["turret"]
	var center := turret_box.get_center()
	var fake := Node3D.new()
	fake.set_meta("combat_parts", parts)
	add_child(fake)
	var zone := HitZones.classify(fake, center)
	check(zone["zone"] == "turret", "炮塔中心命中判为 turret（实际 %s）" % zone["zone"])
	var track_center: Vector3 = (parts["track"] as AABB).get_center()
	check(HitZones.classify(fake, track_center)["zone"] == "track", "履带中心命中判为 track")
	var hull_center: Vector3 = (parts["hull"] as AABB).get_center()
	check(HitZones.classify(fake, hull_center)["zone"] == "hull", "车体中心命中判为 hull")
	fake.free()

	# 炮口必须在包围盒外（否则裁判会判 origin_off_unit 之外还算命中自己）
	var muzzle := layout.muzzle_local()
	check(not layout.hull.has_point(muzzle), "炮口在车体盒外（不会一开火就命中自己）")
	check(muzzle.z > layout.hull.end.z, "炮口越过车头（z=%.2f > %.2f）" % [muzzle.z, layout.hull.end.z])

func _test_hard_caps() -> void:
	suite("硬上限（R4/R5）")
	var fast := TankSpec.new()
	fast.max_speed = 20.0
	check(_has_prefix(fast.violations(), "硬上限: 最高速"), "超速 20 被拒: %s" % str(fast.violations()))

	var quick := TankSpec.new()
	quick.reload_sec = 0.5
	check(_has_prefix(quick.violations(), "武器: 装填"), "装填快于武器表被拒（自定射速无效）")

	var wrong_gun := TankSpec.new()
	wrong_gun.primary_weapon = "railgun"
	check(_has_prefix(wrong_gun.violations(), "武器: 主武器"), "武器表外的武器被拒")

	var slow_turret := TankSpec.new()
	slow_turret.turret_rate = 90.0
	check(_has_prefix(slow_turret.violations(), "硬上限: 炮塔转速"), "炮塔转速 90 被拒")

	var fat := TankSpec.new()
	fat.hull_size = Vector3(2.4, 0.9, 2.6)
	fat.turret_size = Vector3(1.5, 0.7, 1.6)
	check(_has_prefix(fat.violations(), "包围盒: 高"), "总高 2.1 超 1.8 被拒")

	var short := TankSpec.new()
	short.hull_size = Vector3(1.2, 0.65, 2.0)
	short.turret_size = Vector3(1.0, 0.55, 1.0)
	short.track_width = 0.25
	short.barrel_length = 0.3
	check(_has_prefix(short.violations(), "包围盒: 宽"), "窄车体被拒（宽 < 1.8）")

	var blind := TankSpec.new()
	blind.sensor_range = 5.0
	check(_has_prefix(blind.violations(), "硬上限: 感知距离"), "感知距离 5 被拒（太短等于瞎）")

func _test_budget() -> void:
	suite("预算（R1/R2）")
	var maxed := _tuned(1.0, 1.0, 1.0)
	var v := maxed.violations()
	check(_has_prefix(v, "预算"), "三维拉满触发预算违规: %s" % str(v))

	var glass := _tuned(0.45, 0.20, 0.20)
	var gs := glass.scores()
	check(int(glass.violations().size()) == 0, "一维强+两维弱可以合规: %s / %s" % [str(gs), str(glass.violations())])
	check(float(gs["firepower"]) > 40.0, "火力 %.1f 确实拉高" % float(gs["firepower"]))
	check(TankLimits.total_of(gs) < TankLimits.TOTAL_MAX, "总分 %.1f 未超预算" % TankLimits.total_of(gs))

	var lazy := _tuned(0.02, 0.02, 0.02)
	check(_has_prefix(lazy.violations(), "预算"), "三维都摆烂触发下限违规")

func _test_exchange() -> void:
	suite("交换律（R3）")
	var heavy := _tuned(0.45, 0.34, 0.33)
	var hs := heavy.scores()
	check(float(hs["firepower"]) > TankLimits.EXCHANGE_HIGH,
		"构造出超过高位线的火力 %.1f" % float(hs["firepower"]))
	check(TankLimits.total_of(hs) <= TankLimits.TOTAL_MAX, "该配置总分 %.1f 本身没超预算" % TankLimits.total_of(hs))
	check(_has_prefix(heavy.violations(), "交换律"), "六边形战士被交换律拦下: %s" % str(heavy.violations()))

	var lopsided := _tuned(0.45, 0.20, 0.20)
	check(not _has_prefix(lopsided.violations(), "交换律"), "偏科但另外两维够低 → 不触发交换律")

func _test_audit() -> void:
	suite("车队审计（中位数带）")
	var strong: Array = []
	for i in 3:
		var s := _tuned(0.45, 0.45, 0.45)
		s.id = "strong_%d" % i
		strong.append(s)
	var weak := _tuned(0.20, 0.20, 0.20)
	weak.id = "weak"
	var roster: Array = strong.duplicate()
	roster.append(weak)

	var flags := TankLimits.audit(roster)
	check(flags.size() == 3, "掉队者三维各一条标记（实际 %d）" % flags.size())
	var all_low := true
	for f in flags:
		if str((f as Dictionary)["id"]) != "weak" or str((f as Dictionary)["flag"]) != "低":
			all_low = false
	check(all_low, "标记全部指向 weak 且为「低」")
	check(TankLimits.audit(strong).is_empty(), "样本 <4 不判（3 辆全部合规）")
	check(TankLimits.audit([]).is_empty(), "空车队审计不炸")

func _test_plain_data() -> void:
	suite("纯数据往返")
	var s := TankSpec.new()
	s.id = "alpha"
	s.hull_size = Vector3(2.5, 0.7, 2.7)
	s.damage = 321.5
	var d := s.to_dict()
	check(d["hull_size"] is Array and (d["hull_size"] as Array).size() == 3, "Vector3 导出成 3 元数组")
	var text := JSON.stringify(d)
	var parsed = JSON.parse_string(text)
	check(parsed is Dictionary, "参数可 JSON 序列化")

	var back := TankSpec.new()
	back.from_dict(parsed)
	check(back.id == "alpha" and is_equal_approx(back.damage, 321.5), "标量往返一致")
	check((back.hull_size as Vector3).is_equal_approx(s.hull_size), "Vector3 往返一致")
	check(back.layout().envelope.size.is_equal_approx(s.layout().envelope.size), "往返后布局不变")

	var clone := s.clone()
	check(clone != s and clone.to_dict() == s.to_dict(), "clone 是独立副本")
	check(clone.violations().size() == s.violations().size(), "clone 的合规结论一致")

func _test_layout() -> void:
	suite("模型构建数据层")
	var s := TankSpec.new()
	var a := TankLayout.compute(s)
	var b := TankLayout.compute(s)
	check(a.envelope.size.is_equal_approx(b.envelope.size), "同参数布局确定")
	check(a.hull.size.is_equal_approx(b.hull.size) and a.turret.position.is_equal_approx(b.turret.position),
		"各盒体逐项一致")

	# 改外形参数必须真的改变布局（否则"模型构建"参数是死的）
	var wide := s.clone()
	wide.hull_size = Vector3(2.6, 0.65, 2.6)
	var c := TankLayout.compute(wide)
	check(c.envelope.size.x > a.envelope.size.x + 0.1, "加宽车体后包围盒变宽")

	var long_gun := s.clone()
	long_gun.barrel_length = 1.0
	var d := TankLayout.compute(long_gun)
	check(d.envelope.size.z > a.envelope.size.z + 0.05, "加长炮管后包围盒变长")
	check(long_gun.is_legal(), "加长炮管后仍合规（长 3.1 未超 3.6）")

	var too_long := s.clone()
	too_long.hull_size = Vector3(2.4, 0.65, 2.9)
	too_long.barrel_length = 1.5
	check(_has_prefix(too_long.violations(), "包围盒: 长"), "炮管再加长会超 3.6 → 拒绝")

	# 部件互不部分重叠：三块盒两两边界清晰
	var parts := a.combat_parts()
	var hull: AABB = parts["hull"]
	var turret: AABB = parts["turret"]
	var track: AABB = parts["track"]
	check(hull.end.y <= turret.position.y + 0.0001, "车体顶 ≤ 炮塔底（不重叠）")
	check(track.end.y <= hull.position.y + 0.0001, "履带顶 ≤ 车体底（不重叠）")
	check(turret.end.y <= a.envelope.end.y + 0.0001, "炮塔在包围盒内")

func _test_builder() -> void:
	suite("模型构建缝（装配）")
	var spec := TankSpec.new()
	var body := TankModelBuilder.build_standalone(spec)
	add_child(body)
	var res := DeploymentValidator.validate(body)
	check(bool(res["ok"]), "装配出的车体过部署校验: %s" % str(res.get("reasons", [])))

	var box := DeploymentValidator.local_aabb(body)
	var layout := spec.layout()
	check(box.size.is_equal_approx(layout.envelope.size),
		"碰撞+网格包围盒 = 布局 envelope（%s vs %s）" % [str(box.size), str(layout.envelope.size)])
	check(box.position.is_equal_approx(layout.envelope.position), "包围盒原点一致（车底贴地）")

	var parts = HitZones.read_parts(body)
	check(parts is Dictionary, "装配后能直接读到 combat_parts（裁判用）")
	check(HitZones.validate_parts(parts, box).is_empty(), "装配出的部位声明合法")

	var pivot := body.get_node_or_null(TankModelBuilder.NODE_TURRET) as Node3D
	check(pivot != null, "存在炮塔转轴节点（与车体解耦）")
	check(pivot.position.y >= layout.hull.end.y - 0.001, "转轴在车体顶面之上（y=%.2f）" % pivot.position.y)
	var muzzle := body.get_node_or_null("%s/%s" % [TankModelBuilder.NODE_TURRET, TankModelBuilder.NODE_MUZZLE]) as Marker3D
	check(muzzle != null, "炮口挂在炮塔转轴下（跟炮塔转）")

	var before := muzzle.global_position
	pivot.rotation.y = PI * 0.5
	var after := muzzle.global_position
	check(before.distance_to(after) > 0.3,
		"转炮塔后炮口横移 %.2f m 且车体朝向不变" % before.distance_to(after))
	check(absf(after.y - before.y) < 0.001, "炮塔旋转不改变炮口高度")

	# 外形参数必须真的驱动装配（否则"模型构建"就是摆设）
	var wide := spec.clone()
	wide.hull_size = Vector3(2.6, 0.65, 2.6)
	var wide_body := TankModelBuilder.build_standalone(wide)
	add_child(wide_body)
	var wide_box := DeploymentValidator.local_aabb(wide_body)
	check(wide_box.size.x > box.size.x + 0.15, "加宽外形 → 实际包围盒变宽 %.2f → %.2f" % [box.size.x, wide_box.size.x])
	check(bool(DeploymentValidator.validate(wide_body)["ok"]), "加宽后仍在场地允许范围内")

	# 重复装配必须一致（可复现）
	var again := TankModelBuilder.build_standalone(spec)
	add_child(again)
	var again_box := DeploymentValidator.local_aabb(again)
	check(again_box.size.is_equal_approx(box.size), "重复装配结果一致")
	check(again_box.position.is_equal_approx(box.position), "重复装配原点一致")

	# 碰撞体必须覆盖炮塔高度：否则射线从车体上方擦过，炮塔永远打不中
	var covered := false
	for child in body.get_children():
		var cs := child as CollisionShape3D
		if cs == null:
			continue
		if not (cs.shape is BoxShape3D):
			continue
		var half: float = (cs.shape as BoxShape3D).size.y * 0.5
		if cs.position.y + half >= layout.turret.end.y - 0.001:
			covered = true
	check(covered, "有碰撞体覆盖到炮塔顶（射线能命中炮塔）")

	# 拆掉测试车体：它们停在原点，会挡住后面运动测试的路
	for b in [body, wide_body, again]:
		var node := b as Node3D
		node.get_parent().remove_child(node)
		node.free()

func _test_action_protocol() -> void:
	suite("动作协议（作战逻辑缝的公共信封）")
	var a := TankControl.action(2.0, -3.0, 0.5, true, "heat")
	check(is_equal_approx(float(a["throttle"]), 1.0) and is_equal_approx(float(a["steer"]), -1.0),
		"越界输入被夹到 [-1,1]")
	check(a["fire"] == true and a["weapon"] == "heat", "开火与武器原样保留")
	var bad := TankControl.action(0, 0, 0, false, "railgun")
	check(bad["weapon"] == TankControl.DEFAULT_WEAPON, "武器表外的武器退回默认")

	var dirty := TankControl.sanitize({"throttle": NAN, "steer": INF, "turret": "1.5", "fire": 1})
	check(is_equal_approx(float(dirty["throttle"]), 0.0), "NaN 油门被清零（不允许一条 NaN 崩掉物理）")
	check(is_equal_approx(float(dirty["steer"]), 0.0), "Inf 转向被清零")
	check(is_equal_approx(float(dirty["turret"]), 1.0), "字符串数字能转成浮点")
	check(dirty["fire"] == true, "真值能转成 bool")

	var arr := TankControl.sanitize([1.0, 0.0, -1.0, 0.7, "mg"])
	check(arr["weapon"] == "mg" and is_equal_approx(float(arr["turret"]), -1.0), "数组形式也能规整（RL 直接喂数组）")
	var nothing := TankControl.sanitize(null)
	check(nothing["fire"] == false and is_equal_approx(float(nothing["throttle"]), 0.0), "null 退化为空动作")

func _test_control() -> void:
	suite("感知 / 运动 / 开火（作战逻辑缝）")
	var arena: ArenaMain = load("res://arena/scene/main.tscn").instantiate() as ArenaMain
	arena.apply_overrides({"seed": 20241201, "size": 21})
	add_child(arena)
	await get_tree().process_frame
	var director: CombatDirector = get_tree().get_first_node_in_group(CombatDirector.GROUP)
	check(director != null, "竞技场提供裁判节点")

	var spec := TankSpec.new()
	var agent := TankAgent.new()
	agent.spec = spec
	agent.position = Vector3(0.0, 0.0, -6.0)
	add_child(agent)
	check(not agent.handle.is_empty(), "_ready 自动装配模型")
	check(bool(director.register_unit(agent, 0)["ok"]), "骨架可直接登记进裁判")
	director.clear_protection(agent)

	# —— 观测定长 ——
	await get_tree().physics_frame
	var vec := agent.observation_vector()
	check(vec.size() == agent.observation_size(), "观测向量长度 = 声明长度（%d）" % vec.size())
	check(vec.size() == 24 + int(spec.sensor_rays), "长度 = 24 + 射线数（%d）" % vec.size())
	check((agent.observation["rays"] as Array).size() == int(spec.sensor_rays), "射线数来自 spec")
	check(agent.observation.has("back_ray"), "带一条背后射线（被贴脸时有感知）")
	check(agent.observation["combat"].has("hull"), "观测里带裁判提供的部位血量")
	var obj: Dictionary = agent.observation.get("objective", {})
	check(not obj.is_empty(), "观测里带夺点信息")
	check(obj.has("distance") and obj.has("bearing_sin") and obj.has("bearing_cos"),
		"夺点信息含距离与方位")
	check(float(obj["distance"]) > 0.0, "到夺点中心距离为正（%.1f）" % float(obj["distance"]))
	check(bool(obj["inside"]), "测试车停在广场中心附近 → 在夺点圈内")
	check(int(obj["owner_team"]) == -1, "刚开局夺点是中立的")

	# —— 前进 ——
	var start := agent.global_position
	agent.apply_external_action(TankControl.action(1.0, 0.0, 0.0, false))
	for i in 70:
		await get_tree().physics_frame
	var moved := agent.global_position.distance_to(start)
	var speed := Vector2(agent.velocity.x, agent.velocity.z).length()
	check(moved > 3.0, "全油门 70 帧前进 %.2f m（加速 5.5 → 理论 3.7）" % moved)
	check(speed > 5.0, "已经跑起来（%.2f m/s）" % speed)
	check(speed <= maxf(spec.max_speed, 14.0) + 0.01, "速度未超自限/裁判上限（%.2f）" % speed)

	# —— 转向：车体朝向变化，炮塔朝向不变 ——
	var hull_heading: float = agent.observation["motion"]["heading_rad"]
	agent.apply_external_action(TankControl.action(0.0, 1.0, 0.0, false))
	for i in 20:
		await get_tree().physics_frame
	var hull_after: float = agent.observation["motion"]["heading_rad"]
	check(absf(hull_after - hull_heading) > 0.05, "右转改变车体朝向（Δ=%.2f rad）" % absf(hull_after - hull_heading))

	# —— 炮塔独立旋转 ——
	var turret: Node3D = agent.handle["turret_pivot"]
	var turret_before := turret.rotation.y
	agent.apply_external_action(TankControl.action(0.0, 0.0, 1.0, false))
	for i in 10:
		await get_tree().physics_frame
	check(absf(turret.rotation.y - turret_before) > 0.05, "炮塔能独立转动（Δ=%.2f rad）" % absf(turret.rotation.y - turret_before))
	check(absf(agent.observation["motion"]["turret_heading_rad"] - agent.observation["motion"]["heading_rad"]) > 0.01,
		"炮塔朝向与车体朝向已分离")

	# —— 开火：只提请求，命中由裁判判 ——
	agent.apply_external_action(TankControl.action(0.0, 0.0, 0.0, true, "ap"))
	var fire: Dictionary = {}
	for i in 8:
		await get_tree().physics_frame
		if bool(agent.move_result.get("fired", false)):
			fire = agent.move_result["fire"]
			break
	check(not fire.is_empty(), "开火请求被裁判接受（%s）" % str(fire))
	check(fire.has("hit"), "裁判返回命中结论（hit=%s）" % str(fire.get("hit")))

	# —— 无目标时开火不会误伤自己 ——
	check(agent.is_alive(), "开火后自己仍存活")

	# —— 感知敌方 ——
	var enemy_spec := TankSpec.new()
	enemy_spec.id = "enemy"
	enemy_spec.team = 1
	var enemy := TankAgent.new()
	enemy.spec = enemy_spec
	var fwd: Vector3 = agent.observation["forward"]
	enemy.position = agent.global_position + fwd * 6.0
	add_child(enemy)
	check(bool(director.register_unit(enemy, 1)["ok"]), "第二台车也能登记")
	director.clear_protection(enemy)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var contact: Dictionary = agent.observation.get("contact", {})
	check(not contact.is_empty(), "传感器看到前方 6 m 的敌方单位")
	if not contact.is_empty():
		check(absf(float(contact["distance"]) - 6.0) < 3.0, "测距合理（%.2f m）" % float(contact["distance"]))
		check(float(contact["bearing_cos"]) > 0.7, "方位在前方")

	# —— 复位（RL episode）——
	agent.reset_to(Vector3(2.0, 0.0, 2.0), 0.0)
	check(agent.global_position.distance_to(Vector3(2.0, 0.0, 2.0)) < 0.01, "reset_to 归位")
	check(agent.tick == 0 and agent.velocity.length() < 0.01, "reset_to 清零速度与计数")
	check((agent.handle["turret_pivot"] as Node3D).rotation.is_equal_approx(Vector3.ZERO), "reset_to 归零炮塔")

	# —— 裁判硬限制仍然生效（骨架不能绕过）——
	check(not director.get_unit_state(agent).is_empty(), "骨架在裁判处可见")
	await _teardown(arena)

## 每个用例结束后必须拆掉场地：多个 ArenaMain 共享同一个 World3D，
## 留着会叠在一起（B 图的墙压在 A 图的出生点上），后续用例必假失败。
func _teardown(arena: ArenaMain) -> void:
	if arena != null and is_instance_valid(arena):
		arena.queue_free()
	await get_tree().process_frame

func _make_arena(seed_value: int) -> ArenaMain:
	var arena: ArenaMain = load("res://arena/scene/main.tscn").instantiate() as ArenaMain
	arena.apply_overrides({"seed": seed_value, "size": 21})
	add_child(arena)
	return arena

func _test_env() -> void:
	suite("RL 适配缝（gym 接口）")
	var arena := _make_arena(777)
	await get_tree().process_frame

	var spec := TankSpec.new()
	var enemy_spec := TankSpec.new()
	enemy_spec.id = "dummy"
	enemy_spec.team = 2
	var env := TankEnv.new()
	env.action_repeat = 4
	add_child(env)
	env.configure(arena, spec, 0, 0, enemy_spec)

	var os := env.observation_space()
	check(int(os["size"]) == env.agent.observation_size(), "观测空间维度 = 传感器维度（%d）" % int(os["size"]))
	check(float(os["low"]) < 0.0 and float(os["high"]) > 0.0, "观测空间有界")
	var aspace := env.action_space()
	check(int(aspace["size"]) == TankEnv.ACTION_DIM, "动作空间 4 维")
	check((aspace["low"] as Array).size() == 4 and (aspace["high"] as Array).size() == 4, "动作上下界各 4 个")
	check((JSON.stringify(aspace) as String).length() > 20, "动作空间可 JSON 序列化（Python 侧要读）")
	check(env.opponent != null, "可配置对手（同一场景内多智能体）")

	var first: Dictionary = env.reset()
	check(first.has("observation") and first.has("info"), "reset 返回 (obs, info)")
	check((first["observation"] as PackedFloat32Array).size() == int(os["size"]), "reset 观测长度正确")

	var start := env.agent.global_position
	var t: Dictionary = await env.step([1.0, 0.0, 0.0, 0.0])
	for key in ["observation", "reward", "terminated", "truncated", "info"]:
		check(t.has(key), "step 返回 %s" % key)
	check(typeof(t["reward"]) == TYPE_FLOAT, "reward 是浮点")
	check(t["terminated"] == false and t["truncated"] == false, "正常帧不结束")
	for i in 8:
		t = await env.step([1.0, 0.0, 0.0, 0.0])
	check(env.agent.global_position.distance_to(start) > 0.2, "连续 step 让车前进 %.2f m" % env.agent.global_position.distance_to(start))
	check(bool(t["info"].has("hull")), "info 带自身血量")
	check(bool(t["info"].has("opponent_hull")), "info 带对手血量")

	var a := env.to_action([2.0, -5.0, 0.0, 1.0])
	check(is_equal_approx(float(a["throttle"]), 1.0) and a["fire"] == true, "数组动作被规整成动作字典")

	# 阵亡：单帧奖励 = reward_death，step 报 terminated
	env.agent.destroyed = true
	check(is_equal_approx(env._tick_reward(), env.reward_death), "阵亡时单帧奖励 = reward_death")
	t = await env.step([0.0, 0.0, 0.0, 0.0])
	check(bool(t["terminated"]), "阵亡后 step 报 terminated")
	check(float(t["reward"]) <= 0.0, "阵亡帧奖励不为正（%.3f）" % float(t["reward"]))

	# episode 复用
	var episode_before := env.episode
	env.reset()
	check(env.episode == episode_before + 1, "reset 递增 episode")
	check(env.agent != null and env.agent.is_alive(), "reset 后重新出厂并存活")
	check(env.steps == 0, "reset 清零步数")

	# 截断
	env.max_steps = 2
	env.reset()
	await env.step([0.0, 0.0, 0.0, 0.0])
	t = await env.step([0.0, 0.0, 0.0, 0.0])
	check(bool(t["truncated"]) and not bool(t["terminated"]), "达到 max_steps 时 truncated 而非 terminated")
	check(bool(t["done"]), "done 是 terminated/truncated 的合并（godot-rl 只要一个 bool）")

	# 结束之后再 step：必须原样回报"截断"，不能改口说成 terminated
	var t2: Dictionary = await env.step([0.0, 0.0, 0.0, 0.0])
	check(bool(t2["truncated"]) and not bool(t2["terminated"]), "结束后再 step 仍报 truncated（不篡改结束原因）")

	# 截断收尾奖励：默认 0，开了之后要加进去
	env.reward_truncation_bonus = 0.5
	env.max_steps = 1
	env.reset()
	var t3: Dictionary = await env.step([0.0, 0.0, 0.0, 0.0])
	check(bool(t3["truncated"]) and float(t3["reward"]) > 0.4,
		"截断收尾奖励生效（reward=%.3f）" % float(t3["reward"]))
	env.reward_truncation_bonus = 0.0

	# 夺点奖励：抢下 +0.5，持有且自己在圈内按秒给
	env.max_steps = 600
	env.reset()
	env.agent.destroyed = false
	var point: CapturePoint = env.director.objective
	check(point != null, "环境里有夺点")
	if point != null:
		point.owner_team = env._team
		point.state = CapturePoint.STATE_HELD
		var r_capture := env._tick_reward()
		check(r_capture >= env.reward_capture, "抢下夺点给一次性奖励（%.2f）" % r_capture)
		env.agent.observation["objective"] = {"inside": true, "radius": 8.0, "distance": 1.0}
		var r_hold := env._tick_reward()
		check(r_hold > 0.0 and r_hold < env.reward_capture, "已在持有状态时只给少量每秒收益（%.4f）" % r_hold)
		point.owner_team = (env._team + 1) % 4
		env.agent.observation["objective"] = {"inside": true, "radius": 8.0, "distance": 1.0}
		var r_enemy := env._tick_reward()
		check(is_equal_approx(r_enemy, 0.0), "敌方持有时不给占点收益（%.3f）" % r_enemy)

	# 地图随机化：reset(seed) 换图并重建车体
	var hash_before := env.arena.grid.hash()
	env.max_steps = 600
	env.reset(999)
	var hash_after := env.arena.grid.hash()
	check(int(env.arena.rng_seed) == 999, "reset(seed) 换了地图种子")
	check(hash_after != hash_before, "换图后网格哈希变化")
	check(env.agent != null and env.agent.is_alive(), "换图后车体重新出厂并存活")
	check(int(env.director.get_unit_count()) >= 1, "换图后仍在裁判处登记")
	check(env.agent.global_position.distance_to(Vector3.ZERO) > 1.0, "出生点在新图边缘")
	env.close()
	await _teardown(arena)

func _test_adapter() -> void:
	suite("外部框架适配器（godot-rl / ml-agents 命名）")
	var arena := _make_arena(778)
	await get_tree().process_frame
	var env := TankEnv.new()
	env.action_repeat = 2
	add_child(env)
	env.configure(arena, TankSpec.new(), 1, 3)
	var adapter := TankAgentAdapter.new()
	add_child(adapter)
	adapter.bind(env)

	var obs := adapter.get_obs()
	check((obs["obs"] as Array).size() == int(env.observation_space()["size"]), "get_obs 返回定长观测")
	check(int((adapter.get_action_space()["move"] as Dictionary)["size"]) == TankEnv.ACTION_DIM,
		"get_action_space 声明 4 维连续动作")
	var obs_space: Dictionary = adapter.get_obs_space()["obs"]
	check((obs_space["size"] as Array).size() == 1, "get_obs_space 声明 1 维 Box")

	adapter.set_action([0.5, 0.0, 0.0, 1.0])
	check(not env.agent.external_action.is_empty(), "set_action 把动作写进骨架")
	check(is_equal_approx(float(env.agent.external_action["throttle"]), 0.5), "动作内容正确")

	check(adapter.collect_observations().size() == adapter.observe().size(), "collect_observations = observe")
	adapter.add_reward(0.5)
	adapter.add_reward(-0.2)
	check(is_equal_approx(adapter.get_cumulative_reward(), 0.3), "add_reward 累加")
	check(is_equal_approx(adapter.get_reward(), 0.3), "get_reward 取走累计值")
	check(is_equal_approx(adapter.get_cumulative_reward(), 0.0), "get_reward 取走后清零")

	adapter.accumulate({"reward": 1.5, "done": false})
	check(is_equal_approx(adapter.get_reward(), 1.5), "accumulate 把 step 奖励并入")
	check(int(adapter.get_action_spec()["continuous_size"]) == TankEnv.ACTION_DIM, "ml-agents ActionSpec 连续维度")

	adapter.end_episode()
	check(adapter.get_done() and adapter.episode_done(), "end_episode 后 done")
	adapter.on_episode_begin()
	check(not adapter.episode_done(), "on_episode_begin 复位 episode")
	env.close()
	await _teardown(arena)

func _test_fairness_enforcement() -> void:
	suite("公平性由场地强制（不靠队伍自觉）")
	var arena := _make_arena(4321)
	await get_tree().process_frame
	var director: CombatDirector = get_tree().get_first_node_in_group(CombatDirector.GROUP)
	check(director != null, "取得裁判")

	var ok_agent := TankAgent.new()
	ok_agent.spec = TankSpec.new()
	arena.add_child(ok_agent)
	check(bool(director.register_unit(ok_agent, 0)["ok"]), "合规坦克可以登记")

	# 最容易被忽略的漏洞：感知距离不进裁判结算，若不在此拦截就是"调大就变强"
	var peeker := TankAgent.new()
	var peeker_spec := TankSpec.new()
	peeker_spec.sensor_range = 500.0
	peeker.spec = peeker_spec
	arena.add_child(peeker)
	var r1 := director.register_unit(peeker, 0)
	check(not bool(r1["ok"]), "超远感知被裁判拒绝")
	check(str(r1.get("reason", "")).begins_with("规则违规"), "拒绝原因标明规则违规: %s" % str(r1.get("reason", "")))

	var speeder := TankAgent.new()
	var speeder_spec := TankSpec.new()
	speeder_spec.max_speed = 30.0
	speeder.spec = speeder_spec
	arena.add_child(speeder)
	check(not bool(director.register_unit(speeder, 1)["ok"]), "超速被裁判拒绝")

	var monster := TankAgent.new()
	var monster_spec := TankSpec.new()
	monster_spec.hull_hp = 900.0
	monster_spec.front_mm = 900.0
	monster_spec.damage = 900.0
	monster.spec = monster_spec
	arena.add_child(monster)
	check(not bool(director.register_unit(monster, 2)["ok"]), "超预算被裁判拒绝")

	# 端到端：即使队伍从不调用 violations()，出生槽部署也会被拦
	var slot := SpawnSlot.new()
	slot.team_index = 0
	slot.name = "FairnessSlot"
	slot.transform = Transform3D.IDENTITY
	arena.add_child(slot)
	var bad := TankAgent.new()
	bad.name = "IllegalTank"
	var bad_spec := TankSpec.new()
	bad_spec.sensor_range = 500.0
	bad.spec = bad_spec
	var packed := PackedScene.new()
	check(int(packed.pack(bad)) == OK, "把非法坦克打成一个场景")
	bad.free()
	slot.entry_scene = packed
	check(slot.deploy() == null, "出生槽拒绝部署非法参数的坦克")
	check(slot.deployed_unit == null, "被拒后槽位仍为空")

	await _teardown(arena)

func _test_baseline_consistency() -> void:
	suite("消除双份真相：TankSpec 默认值 vs 场地基线")
	var spec := TankSpec.new()
	var base := ChassisBaseline.new()
	check(is_equal_approx(spec.max_speed, base.max_speed),
		"max_speed 一致（%%.1f / %%.1f）" % [spec.max_speed, base.max_speed])
	check(is_equal_approx(spec.accel, base.accel),
		"accel 一致（%%.2f / %%.2f）" % [spec.accel, base.accel])
	check(is_equal_approx(spec.turn_rate, base.turn_rate_static),
		"turn_rate 一致（%%.1f / %%.1f）" % [spec.turn_rate, base.turn_rate_static])
	check(is_equal_approx(spec.mass_t, base.mass),
		"mass 一致（%%.1f / %%.1f）" % [spec.mass_t, base.mass])
	check(spec.max_speed <= TankLimits.MAX_SPEED and base.turn_rate_fast <= spec.turn_rate,
		"基线本身不违反裁判上限，且满速转向弱于原地转向")
	check(spec.get("sensor_refresh_hz") == null, "未接线的 sensor_refresh_hz 已从参数表移除（不留死字段）")
	var weird := TankSpec.new()
	weird.role = "my_custom_role"
	check(_has_prefix(weird.violations(), "身份: role"), "自造 role 被拒（否则可绕过公平审计）")

func _test_mlp_policy() -> void:
	suite("训练好的网络搬进 Godot（MLPPolicy）")
	var policy := MLPPolicy.new()
	# 2 → 2(恒等) → 4，逐层 tanh：out = tanh(tanh(x))
	var ok := policy.load_dict({
		"obs_size": 2, "action_size": 4,
		"layers": [
			{"w": [[1.0, 0.0], [0.0, 1.0]], "b": [0.0, 0.0]},
			{"w": [[1.0, 0.0], [0.0, 1.0], [0.0, 1.0], [1.0, 0.0]], "b": [0.0, 0.0, 0.0, 0.0]},
		],
	})
	check(ok and policy.ready, "权重加载成功: %s" % policy.error)
	var out := policy.forward(PackedFloat32Array([0.5, -0.25]))
	var h1 := tanh(0.5)
	var h2 := tanh(-0.25)
	check(out.size() == 4, "输出 4 维")
	check(absf(out[0] - tanh(h1)) < 0.0001, "第 1 维前向正确（%.4f）" % out[0])
	check(absf(out[1] - tanh(h2)) < 0.0001, "第 2 维前向正确（%.4f）" % out[1])
	var action := policy.act(PackedFloat32Array([0.5, -0.25]))
	check(bool(action["fire"]), "输出大于 0 时开火")
	check(float(action["throttle"]) > 0.0 and float(action["throttle"]) <= 1.0, "动作被压缩在 [-1,1]")

	var bad := MLPPolicy.new()
	check(not bad.load_dict({"obs_size": 2, "action_size": 4, "layers": [{"w": [[1.0]], "b": [0.0]}]}),
		"维度不符时拒绝加载（%s）" % bad.error)
	check(bad.act(PackedFloat32Array([0.1, 0.2]))["fire"] == false, "没加载成功 → 退化为空动作")

	var mismatch := MLPPolicy.new()
	mismatch.load_dict({
		"obs_size": 2, "action_size": 4,
		"layers": [{"w": [[1.0, 0.0], [0.0, 1.0]], "b": [0.0, 0.0]}],
	})
	check(mismatch.forward(PackedFloat32Array([1.0, 2.0, 3.0])).is_empty(), "观测长度不对 → 返回空")
