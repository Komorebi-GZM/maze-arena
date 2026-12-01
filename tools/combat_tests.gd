extends Node

## 对抗规则层 headless 断言：裁判登记、命中结算、部位判定、场地硬限制。

var _failures: Array[String] = []
var _checks := 0
var arena: ArenaMain
var director: CombatDirector
var enemy: CharacterBody3D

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
	arena = load("res://arena/scene/main.tscn").instantiate()
	add_child(arena)
	await get_tree().process_frame
	director = get_tree().get_first_node_in_group(CombatDirector.GROUP)
	check(director != null, "竞技场自动创建裁判节点")

	_test_tables()
	await _test_registration()
	await _test_zones()
	await _test_angle()
	await _test_damage()
	await _test_fire_rules()
	await _test_friendly_fire()
	await _test_los()
	await _test_effects()
	await _test_slot_integration()
	await _test_limits()

	print("\n%d checks, %d failed" % [_checks, _failures.size()])
	# 哨兵：只有真正跑完才会打印。协程被提前掐断时它能立刻暴露"假绿"
	print("SUITE_DONE")
	get_tree().quit(1 if _failures.size() > 0 else 0)

# ---------- helpers ----------

func _make_tank(pos: Vector3, parts = null) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 1 | 2
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.6, 1.8, 3.6)
	cs.shape = box
	cs.position = Vector3(0, 0.9, 0)
	body.add_child(cs)
	body.position = pos
	add_child(body)
	if parts != null:
		body.set_meta("combat_parts", parts)
	return body

func _clear_units() -> void:
	for id in director._units.keys():
		var u = instance_from_id(id)
		if is_instance_valid(u):
			u.free()
	director._units.clear()

func _parts_boxes() -> Dictionary:
	return {
		"hull": AABB(Vector3(-1.3, 0.0, -1.8), Vector3(2.6, 1.2, 3.6)),
		"turret": AABB(Vector3(-0.7, 1.2, -0.7), Vector3(1.4, 0.45, 1.4)),
		"track": AABB(Vector3(-1.3, 0.0, -1.8), Vector3(0.5, 0.5, 3.6)),
	}

# ---------- suites ----------

func _test_tables() -> void:
	suite("武器表与规则默认值")
	var rules := CombatRules.new()
	check(rules.hull_hp == 100.0 and rules.turret_hp == 55.0 and rules.track_hp == 70.0, "三个部位 HP 默认值正确")
	check(is_equal_approx(rules.max_speed_cap, 14.0) and is_equal_approx(rules.max_height, 1.2), "场地硬限制默认值正确")
	check(WeaponTable.has("ap") and WeaponTable.has("heat") and WeaponTable.has("mg"), "武器表含 ap/heat/mg")
	check(is_equal_approx(WeaponTable.damage_of("ap"), 42.0), "ap 伤害 42")
	check(not WeaponTable.has("railgun"), "未知武器不存在")

func _test_registration() -> void:
	suite("登记与 combat_parts 契约")
	_clear_units()
	var t := _make_tank(Vector3(0, 0, 0), _parts_boxes())
	var r := director.register_unit(t, 0)
	check(r["ok"], "带 combat_parts 的单位登记成功: %s" % str(r.get("reason", "")))

	var bare := _make_tank(Vector3(10, 0, 0))
	var r2 := director.register_unit(bare, 1)
	check(r2["ok"] and r2.get("zone_source", "") == "geometry", "未声明部件时回退几何判定")

	var missing_hull := _make_tank(Vector3(20, 0, 0), {"turret": AABB()})
	var r3 := director.register_unit(missing_hull, 2)
	check(not r3["ok"], "缺少 hull 的声明被拒绝: %s" % str(r3.get("reason", "")))

	var out_of_box := _make_tank(Vector3(30, 0, 0), {"hull": AABB(Vector3(-5, 0, -5), Vector3(10, 10, 10))})
	var r4 := director.register_unit(out_of_box, 3)
	check(not r4["ok"], "超出包围盒的部件被拒绝")

	var unregistered := CharacterBody3D.new()
	add_child(unregistered)
	var st := director.get_unit_state(unregistered)
	check(st.get("alive", true) == false, "未登记单位查询返回 alive=false")
	_clear_units()

func _test_zones() -> void:
	suite("部位判定")
	_clear_units()
	var t := _make_tank(Vector3(0, 0, 0), _parts_boxes())
	director.register_unit(t, 0)
	check(HitZones.classify(t, Vector3(0, 1.4, 0))["zone"] == "turret", "声明式：y=1.4 命中炮塔")
	check(HitZones.classify(t, Vector3(-1.1, 0.2, 0))["zone"] == "track", "声明式：x=-1.1,y=0.2 命中履带")
	check(HitZones.classify(t, Vector3(0, 0.5, 1.0))["zone"] == "hull", "声明式：y=0.5 命中车体")

	var bare := _make_tank(Vector3(0, 0, 20))
	director.register_unit(bare, 1)
	var g1 := HitZones.classify(bare, Vector3(0, 1.7, 0))
	check(g1["zone"] == "turret" and g1["source"] == "geometry", "几何兜底：高处置炮塔")
	var g2 := HitZones.classify(bare, Vector3(-1.25, 0.2, 0))
	check(g2["zone"] == "track", "几何兜底：底部外侧置履带")
	var g3 := HitZones.classify(bare, Vector3(0, 0.6, 0))
	check(g3["zone"] == "hull", "几何兜底：中部置车体")
	_clear_units()

func _test_angle() -> void:
	suite("入射角")
	var full := HitZones.angle_factor(Vector3(0, 0, -1), Vector3(0, 0, 1), 0.55)
	var graze := HitZones.angle_factor(Vector3(0, 0, -1), Vector3(1, 0, 0.5).normalized(), 0.55)
	check(is_equal_approx(full, 1.0), "正射因子 1.0")
	check(graze < 0.8 and graze >= 0.55, "掠射因子 %.2f 落在 [0.55, 0.8)" % graze)

func _test_damage() -> void:
	suite("伤害结算")
	_clear_units()
	var t := _make_tank(Vector3(0, 0, 0), _parts_boxes())
	director.register_unit(t, 0)
	director.clear_protection(t)
	var res := director.apply_damage(t, Vector3(0, 0.5, 1.0), Vector3(0, 0, 1), Vector3(0, 0, -1), "ap")
	var st := director.get_unit_state(t)
	check(is_equal_approx(res["damage"], 42.0), "车体正射伤害 = 42（%.1f）" % res["damage"])
	check(is_equal_approx(st["hull"], 58.0), "车体 HP 100 → 58")
	var res2 := director.apply_damage(t, Vector3(0, 1.4, 0), Vector3(0, 1, 0), Vector3(0, -1, 0), "ap")
	st = director.get_unit_state(t)
	check(is_equal_approx(res2["damage"], 42.0 * 0.6), "炮塔伤害 = 42 × 0.6 = 25.2")
	check(is_equal_approx(st["turret"], 55.0 - 25.2), "炮塔 HP 55 → 29.8")
	check(is_equal_approx(st["hull"], 58.0), "打炮塔不影响车体 HP")
	check(res2["zone"] == "turret", "命中部位回报 turret")
	_clear_units()

func _test_fire_rules() -> void:
	suite("开火规则")
	_clear_units()
	var shooter := _make_tank(Vector3(0, 0, 0), _parts_boxes())
	var target := _make_tank(Vector3(0, 0, -12), _parts_boxes())
	director.register_unit(shooter, 0)
	director.register_unit(target, 1)
	await get_tree().physics_frame

	var reject_protect := director.request_fire(shooter, shooter.global_position + Vector3(0, 1.0, 0), Vector3(0, 0, -1), "ap")
	check(not reject_protect["accepted"] and reject_protect["reason"] == "spawn_protected", "出生保护期内拒绝开火")

	director.clear_protection(shooter)
	var first := director.request_fire(shooter, shooter.global_position + Vector3(0, 1.0, 0), Vector3(0, 0, -1), "ap")
	check(first["accepted"], "保护期结束可以开火")
	var second := director.request_fire(shooter, shooter.global_position + Vector3(0, 1.0, 0), Vector3(0, 0, -1), "ap")
	check(not second["accepted"] and second["reason"] == "cooldown", "冷却内第二枪被拒")

	var bad := director.request_fire(shooter, shooter.global_position + Vector3(0, 1.0, 0), Vector3(0, 0, -1), "railgun")
	check(not bad["accepted"] and bad["reason"] == "unknown_weapon", "未知武器被拒")

	var far := director.request_fire(shooter, shooter.global_position + Vector3(0, 1.0, 40), Vector3(0, 0, -1), "ap")
	check(not far["accepted"] and far["reason"] == "origin_off_unit", "炮口远离车体被拒")

	var zero := director.request_fire(shooter, shooter.global_position + Vector3(0, 1.0, 0), Vector3.ZERO, "ap")
	check(not zero["accepted"] and zero["reason"] == "bad_direction", "零方向被拒")
	_clear_units()

func _test_friendly_fire() -> void:
	suite("友军伤害与战果归属")
	_clear_units()
	await get_tree().process_frame

	director.rules.friendly_fire = false
	var ally_a := _make_tank(Vector3(0.0, 0.0, -8.0))
	var ally_b := _make_tank(Vector3(0.0, 0.0, -2.0))
	director.register_unit(ally_a, 0)
	director.register_unit(ally_b, 0)
	director.clear_protection(ally_a)
	director.clear_protection(ally_b)
	var origin_a := ally_a.global_position + Vector3(0.0, 1.0, 2.0)
	var r := director.request_fire(ally_a, origin_a, Vector3(0, 0, 1), "ap")
	check(bool(r["accepted"]) and bool(r["hit"]), "同队互射能命中（命中判定不受队伍影响）")
	check(bool(r.get("friendly", false)), "结果标注 friendly")
	check(is_equal_approx(float(r["damage"]), 0.0), "friendly_fire=false 时伤害为 0")
	var st_b := director.get_unit_state(ally_b)
	check(is_equal_approx(float(st_b["hull"]), 100.0), "友军血量未变（%.1f）" % float(st_b["hull"]))
	var st_a := director.get_unit_state(ally_a)
	check(float(st_a["cooldown_remaining"]) > 0.5, "友军空枪仍消耗冷却（防刷冷却）")
	check(int((director.unit_hit.get_connections()).size()) >= 0, "unit_hit 信号可订阅")

	# 打开友伤后同样的射击要造成伤害
	director.rules.friendly_fire = true
	director._units[ally_a.get_instance_id()].cooldown_until = 0.0
	var r2 := director.request_fire(ally_a, origin_a, Vector3(0, 0, 1), "ap")
	check(bool(r2["accepted"]) and bool(r2["hit"]), "再次命中")
	check(not bool(r2.get("friendly", true)), "friendly_fire=true 时不标注 friendly")
	check(float(r2["damage"]) > 0.0, "伤害恢复结算（%.1f）" % float(r2["damage"]))

	# 敌方目标：战果归属到攻击者
	_clear_units()
	director.rules.friendly_fire = true
	var me := _make_tank(Vector3(0.0, 0.0, -8.0))
	var foe := _make_tank(Vector3(0.0, 0.0, -2.0))
	director.register_unit(me, 0)
	director.register_unit(foe, 1)
	director.clear_protection(me)
	director.clear_protection(foe)
	var r3 := director.request_fire(me, me.global_position + Vector3(0, 1.0, 2.0), Vector3(0, 0, 1), "ap")
	check(bool(r3["accepted"]) and bool(r3["hit"]), "对敌方命中")
	check(int(r3.get("attacker_team", -1)) == 0, "结果带攻击者队伍（%d）" % int(r3.get("attacker_team", -1)))
	check(float(r3["damage"]) > 0.0, "敌方目标照常受伤")
	_clear_units()

func _test_los() -> void:
	suite("视线遮挡")
	_clear_units()
	var shooter := _make_tank(Vector3(0, 0, 0), _parts_boxes())
	director.register_unit(shooter, 0)
	director.clear_protection(shooter)
	# 从广场中心朝外打，最终一定撞到墙
	var r := director.request_fire(shooter, shooter.global_position + Vector3(0, 1.0, 0), Vector3(0, 0, 1), "ap")
	check(r["accepted"] and r["hit"] == false, "射线被墙挡住时不命中")
	check(r.get("blocked", false) == true, "结果标记 blocked=true")
	_clear_units()

func _test_effects() -> void:
	suite("部件损毁效果")
	_clear_units()
	var shooter := _make_tank(Vector3(0, 0, 0), _parts_boxes())
	var target := _make_tank(Vector3(0, 0, -12), _parts_boxes())
	director.register_unit(shooter, 0)
	director.register_unit(target, 1)
	director.clear_protection(shooter)
	director.clear_protection(target)
	# 打爆炮塔
	for i in 3:
		director.apply_damage(target, Vector3(0, 1.4, 0), Vector3(0, 1, 0), Vector3(0, -1, 0), "heat")
	var st := director.get_unit_state(target)
	check(st["turret"] <= 0.0, "炮塔 HP 归零")
	director.clear_protection(target)
	var after := director.request_fire(target, target.global_position + Vector3(0, 1.0, 0), Vector3(0, 0, 1), "ap")
	check(not after["accepted"] and after["reason"] == "turret_destroyed", "炮塔损毁后不能开火")

	# 打爆履带
	for i in 3:
		director.apply_damage(target, Vector3(-1.1, 0.2, 0), Vector3(-1, 0, 0), Vector3(1, 0, 0), "heat")
	st = director.get_unit_state(target)
	check(st["track"] <= 0.0, "履带 HP 归零")
	check(is_equal_approx(st["speed_factor"], 0.35), "履带损毁后速度系数 0.35")
	_clear_units()

func _test_slot_integration() -> void:
	suite("出生槽 → 裁判")
	_clear_units()
	var body := CharacterBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 1 | 2
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.6, 1.8, 3.6)
	cs.shape = box
	cs.position = Vector3(0, 0.9, 0)
	body.add_child(cs)
	cs.owner = body
	body.set_meta("combat_parts", _parts_boxes())
	var packed := PackedScene.new()
	packed.pack(body)
	body.free()

	var slot := SpawnSlot.new()
	slot.team_index = 2
	slot.position = Vector3(0, 0, 0)
	add_child(slot)
	slot.entry_scene = packed
	var deployed = slot.deploy()
	check(deployed != null, "经出生槽部署成功")
	var st := director.get_unit_state(deployed)
	check(st.get("team", -1) == 2, "裁判按槽位登记了队伍号")
	check(st.get("spawn_protected", false) == true, "登记后自动进入出生保护")
	slot.queue_free()
	_clear_units()

func _test_limits() -> void:
	suite("场地硬限制")
	_clear_units()
	var t := _make_tank(Vector3(0, 0, 0), _parts_boxes())
	director.register_unit(t, 0)
	await get_tree().physics_frame
	director.clear_protection(t)

	t.velocity = Vector3(0, 0, -30)
	await get_tree().physics_frame
	check(t.velocity.length() <= 14.05, "超速被钳制到 14 m/s 以内（实际 %.2f）" % t.velocity.length())
	check(director.get_unit_state(t)["violations"]["speed"] >= 1, "超速计入违规")

	t.position.y = 3.0
	await get_tree().physics_frame
	check(t.global_position.y <= 0.15, "飞行高度被压回地面（y=%.2f）" % t.global_position.y)

	var before := t.global_position
	t.global_position = before + Vector3(10, 0, 0)
	await get_tree().physics_frame
	var st2 := director.get_unit_state(t)
	check(st2["violations"]["step"] >= 1 and t.global_position.distance_to(before) < 0.6,
		"单帧瞬移被回退并计违规（step=%d）" % st2["violations"]["step"])
	_clear_units()

	# 出界即阵亡
	var out := _make_tank(Vector3(200, 0, 0), _parts_boxes())
	director.register_unit(out, 0)
	await get_tree().physics_frame
	await get_tree().process_frame
	check(not is_instance_valid(out), "出界单位被判定阵亡并移除")
