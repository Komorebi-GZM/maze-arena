class_name CombatDirector
extends Node3D

## 全局裁判：唯一有权判定命中、结算伤害、执行场地硬限制的节点。
## 坦克只通过 request_fire / get_unit_state 与它交互；同进程下无法真正防作弊，
## 本层保证的是四队结果一致、可复现、可复盘。

const GROUP := "combat_director"
const LAYER_WORLD := 1
const LAYER_UNITS := 2

signal unit_hit(info: Dictionary)
signal unit_destroyed(info: Dictionary)
signal rule_violation(info: Dictionary)
signal objective_changed(info: Dictionary)

var rules := CombatRules.new()
## 夺点（可空）：场地只负责物理事实，计分规则在 match/ 里
var objective: CapturePoint = null

var _units := {}
var _bounds := 62.5
var _now := 0.0

func _ready() -> void:
	add_to_group(GROUP)

func configure(grid: MazeGrid, config: MazeConfig) -> void:
	var cfg := config.normalized()
	_bounds = float(grid.width) * cfg.cell_size * 0.5

func set_objective(point: CapturePoint) -> void:
	objective = point

## 某个单位眼里的夺点：距离/方位/是否在圈内/归属/进度（公开信息，不是地图数据）
func get_objective_state(unit: Node3D) -> Dictionary:
	if objective == null or not is_instance_valid(unit):
		return {}
	var st = _state_of(unit)
	var pos := unit.global_position
	var to_center := objective.center - pos
	to_center.y = 0.0
	var dist := to_center.length()
	var fwd := unit.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var dir := to_center / maxf(dist, 0.001)
	var my_team := -1
	if st != null:
		my_team = st.team
	return {
		"distance": dist,
		"bearing_sin": fwd.cross(dir).y,
		"bearing_cos": fwd.dot(dir),
		"inside": objective.contains(pos),
		"owner_team": objective.owner_team,
		"state": objective.state,
		"progress": objective.progress,
		"radius": objective.radius,
		"my_team": my_team,
	}

# ---------------- 登记 ----------------

func register_unit(unit: Node3D, team: int) -> Dictionary:
	if not is_instance_valid(unit):
		return {"ok": false, "reason": "invalid_unit"}
	# 公平性由场地强制，而不是靠队伍自觉：只要单位带参数快照，就按 TankLimits 校验。
	# 感知距离/射线数这类不进裁判结算的字段，如果不在这里拦，就是"调大就变强"的免费午餐。
	if unit.has_method("get_spec_for_referee"):
		var snap = unit.call("get_spec_for_referee")
		if snap is TankSpec:
			var problems: Array = (snap as TankSpec).violations()
			if not problems.is_empty():
				return {"ok": false, "reason": "规则违规: %s" % ", ".join(PackedStringArray(problems))}
	var box := DeploymentValidator.local_aabb(unit)
	var parts = HitZones.read_parts(unit)
	var zone_source := HitZones.SOURCE_GEOMETRY
	if parts != null:
		var problems := HitZones.validate_parts(parts, box)
		if not problems.is_empty():
			return {"ok": false, "reason": ", ".join(problems)}
		zone_source = HitZones.SOURCE_DECLARED
	var st := UnitState.new()
	st.team = team
	st.hull = rules.hull_hp
	st.turret = rules.turret_hp
	st.track = rules.track_hp
	st.spawn_protect_until = _now + rules.spawn_protection_sec
	st.last_pos = unit.global_position
	st.zone_source = zone_source
	_units[unit.get_instance_id()] = st
	unit.set_meta("combat_unit", true)
	return {"ok": true, "zone_source": zone_source}

func unregister_unit(unit: Node3D) -> void:
	if is_instance_valid(unit):
		_units.erase(unit.get_instance_id())

## 仅用于测试/回合开始：立即结束出生保护
func clear_protection(unit: Node3D) -> void:
	var st = _state_of(unit)
	if st != null:
		st.spawn_protect_until = _now

## 当前登记在册的单位数（阵亡/销毁的单位会即时摘除）。
func get_unit_count() -> int:
	return _units.size()

## 仅工具/测试/回合摆位用：瞬移并同步"防瞬移"基线，否则会被 _enforce 弹回去
func teleport_unit(unit: Node3D, pos: Vector3) -> void:
	if not is_instance_valid(unit):
		return
	var st = _state_of(unit)
	if st != null:
		st.last_pos = pos
	(unit as Node3D).global_position = pos

func get_unit_state(unit: Node3D) -> Dictionary:
	var st = _state_of(unit)
	if st == null:
		return {"alive": false, "reason": "not_registered"}
	var d := st.to_dict()
	d["spawn_protected"] = _now < st.spawn_protect_until
	d["cooldown_remaining"] = maxf(0.0, st.cooldown_until - _now)
	return d

# ---------------- 开火 ----------------

func request_fire(shooter: Node3D, origin: Vector3, aim_dir: Vector3, weapon_id: String) -> Dictionary:
	var st = _state_of(shooter)
	if st == null:
		return _reject("not_registered")
	if not st.alive:
		return _reject("dead")
	if _now < st.spawn_protect_until:
		return _reject("spawn_protected")
	if not st.can_fire:
		return _reject("turret_destroyed")
	# 先校验入参合法性，再判冷却：否则错误原因会被 cooldown 掩盖
	if not WeaponTable.has(weapon_id):
		return _reject("unknown_weapon")
	if aim_dir.length() < 0.5:
		return _reject("bad_direction")
	var box := DeploymentValidator.local_aabb(shooter)
	var reach := box.size.length() * 0.5 + 0.6
	if origin.distance_to(shooter.global_position) > reach:
		return _reject("origin_off_unit")
	if _now < st.cooldown_until:
		return _reject("cooldown")

	var dir := aim_dir.normalized()
	st.cooldown_until = _now + WeaponTable.cooldown_of(weapon_id)

	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		origin, origin + dir * rules.max_fire_range, LAYER_WORLD | LAYER_UNITS)
	if shooter is CollisionObject3D:
		query.exclude = [(shooter as CollisionObject3D).get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return {"accepted": true, "hit": false, "blocked": false}

	var collider = hit.get("collider")
	var target_st = _state_of(collider) if is_instance_valid(collider) else null
	if target_st == null:
		return {"accepted": true, "hit": false, "blocked": true}

	var local_hit: Vector3 = (collider as Node3D).global_transform.affine_inverse() * (hit["position"] as Vector3)
	var result := apply_damage(collider, local_hit, hit["normal"], dir, weapon_id, shooter)
	return {
		"accepted": true, "hit": true, "blocked": false,
		"target": collider, "zone": result["zone"], "zone_source": result["zone_source"],
		"angle_factor": result["angle_factor"], "damage": result["damage"], "killed": result["killed"],
		"protected": result.get("protected", false), "friendly": result.get("friendly", false),
		"attacker": shooter, "attacker_team": result.get("attacker_team", -1),
	}

# ---------------- 伤害结算 ----------------

## 伤害结算。attacker 用于`friendly_fire`判定与战果归属（击杀算谁的）。
func apply_damage(target: Node3D, hit_local: Vector3, hit_normal: Vector3,
		ray_dir: Vector3, weapon_id: String, attacker: Node3D = null) -> Dictionary:
	var st = _state_of(target)
	if st == null:
		return {"damage": 0.0, "zone": "", "zone_source": "", "angle_factor": 0.0, "killed": false}
	if not WeaponTable.has(weapon_id):
		return {"damage": 0.0, "zone": "", "zone_source": "", "angle_factor": 0.0, "killed": false}

	var zone_info := HitZones.classify(target, hit_local)
	var zone: String = zone_info["zone"]
	var mult := rules.hull_mult
	match zone:
		"turret":
			mult = rules.turret_mult
		"track":
			mult = rules.track_mult

	var angle := HitZones.angle_factor(ray_dir, hit_normal, rules.angle_min_factor)
	var damage := WeaponTable.damage_of(weapon_id) * angle * mult
	var protected: bool = _now < st.spawn_protect_until
	var attacker_st = _state_of(attacker) if is_instance_valid(attacker) else null
	var attacker_team := -1
	if attacker_st != null:
		attacker_team = attacker_st.team
	# 友军伤害：规则关掉时同队互射 0 伤害（但仍然消耗冷却，不做"空枪骗冷却"的漏洞）
	var friendly: bool = attacker_team >= 0 and attacker_team == st.team and not rules.friendly_fire
	if protected or friendly:
		damage = 0.0

	match zone:
		"turret":
			st.turret = maxf(0.0, st.turret - damage)
		"track":
			st.track = maxf(0.0, st.track - damage)
		_:
			st.hull = maxf(0.0, st.hull - damage)

	if st.turret <= 0.0:
		st.can_fire = false
	if st.track <= 0.0:
		st.speed_factor = rules.track_speed_factor
		st.turn_factor = rules.track_turn_factor

	var killed := false
	if st.hull <= 0.0 and st.alive:
		st.alive = false
		killed = true

	var info := {
		"target": target, "team": st.team, "zone": zone, "zone_source": zone_info["source"],
		"damage": damage, "angle_factor": angle, "protected": protected,
		"attacker": attacker if is_instance_valid(attacker) else null,
		"attacker_team": attacker_team, "friendly": friendly,
		"hull": st.hull, "turret": st.turret, "track": st.track, "killed": killed,
	}
	unit_hit.emit(info)
	_notify(target, {"type": "hit", "zone": zone, "damage": damage, "hull": st.hull,
		"turret": st.turret, "track": st.track, "killed": killed,
		"attacker_team": attacker_team, "friendly": friendly})
	if killed:
		unit_destroyed.emit(info)
		_notify(target, {"type": "destroyed", "team": st.team})
		_units.erase(target.get_instance_id())
		if is_instance_valid(target):
			target.call_deferred("queue_free")
	return {"damage": damage, "zone": zone, "zone_source": zone_info["source"],
		"angle_factor": angle, "killed": killed, "protected": protected,
		"friendly": friendly, "attacker_team": attacker_team}

# ---------------- 场地硬限制 ----------------

func _physics_process(delta: float) -> void:
	_now += delta
	var dead: Array = []
	for id in _units.keys():
		var st: UnitState = _units[id]
		var unit = instance_from_id(id)
		if not is_instance_valid(unit) or not (unit is Node3D) or not (unit as Node3D).is_inside_tree():
			dead.append(id)
			continue
		_enforce(unit as Node3D, st)
	for id in dead:
		_units.erase(id)
	_tick_objective(delta)

## 统计圈内存活单位 → 交给 CapturePoint 推进；归属变化时广播
func _tick_objective(delta: float) -> void:
	if objective == null:
		return
	var presence := {}
	for id in _units.keys():
		var st: UnitState = _units[id]
		if not st.alive:
			continue
		var unit = instance_from_id(id)
		if not is_instance_valid(unit) or not (unit is Node3D):
			continue
		if not objective.contains((unit as Node3D).global_position):
			continue
		presence[st.team] = int(presence.get(st.team, 0)) + 1
	var previous := objective.owner_team
	var result := objective.tick(delta, presence)
	if bool(result["changed"]):
		objective_changed.emit({
			"previous_owner": previous,
			"owner_team": objective.owner_team,
			"state": objective.state,
			"progress": objective.progress,
		})

func _enforce(unit: Node3D, st: UnitState) -> void:
	if not st.alive:
		return
	var pos := unit.global_position

	# 出界即阵亡（先判，否则会被瞬移回退掩盖）
	if rules.out_of_bounds_kill and (absf(pos.x) > _bounds or absf(pos.z) > _bounds):
		st.violations["bounds"] += 1
		st.alive = false
		rule_violation.emit({"unit": unit, "rule": "out_of_bounds", "position": pos})
		unit_destroyed.emit({"target": unit, "team": st.team, "zone": "out_of_bounds", "killed": true})
		_notify(unit, {"type": "destroyed", "team": st.team, "reason": "out_of_bounds"})
		_units.erase(unit.get_instance_id())
		unit.call_deferred("queue_free")
		return

	# 单帧位移上限（防瞬移）
	if pos.distance_to(st.last_pos) > rules.max_step_per_tick:
		st.violations["step"] += 1
		unit.global_position = st.last_pos
		rule_violation.emit({"unit": unit, "rule": "teleport", "delta": pos.distance_to(st.last_pos)})
		pos = unit.global_position

	# 飞行高度
	if pos.y > rules.max_height:
		st.violations["height"] += 1
		unit.global_position = Vector3(pos.x, 0.0, pos.z)
		rule_violation.emit({"unit": unit, "rule": "flying", "height": pos.y})
		pos = unit.global_position

	# 速度上限（含履带损伤系数）
	var limit := rules.max_speed_cap * st.speed_factor
	var vel := _velocity_of(unit)
	if vel.length() > limit:
		st.violations["speed"] += 1
		_set_velocity(unit, vel.normalized() * limit)
		rule_violation.emit({"unit": unit, "rule": "overspeed", "speed": vel.length()})

	st.last_pos = unit.global_position

func _velocity_of(unit) -> Vector3:
	if unit is CharacterBody3D:
		return (unit as CharacterBody3D).velocity
	if unit is RigidBody3D:
		return (unit as RigidBody3D).linear_velocity
	return Vector3.ZERO

func _set_velocity(unit, value: Vector3) -> void:
	if unit is CharacterBody3D:
		(unit as CharacterBody3D).velocity = value
	elif unit is RigidBody3D:
		(unit as RigidBody3D).linear_velocity = value

# ---------------- 内部 ----------------

func _state_of(unit) -> UnitState:
	if not is_instance_valid(unit):
		return null
	return _units.get(unit.get_instance_id())

func _notify(unit, event: Dictionary) -> void:
	if is_instance_valid(unit) and unit.has_method("on_combat_event"):
		unit.call("on_combat_event", event)

func _reject(reason: String) -> Dictionary:
	return {"accepted": false, "reason": reason, "hit": false}
