class_name TankSensors
extends RefCounted

## 感知层：**只读物理世界**，不读地图、不读对手状态、不读任何全局单例。
## 这是"公平"的技术保证——四队拿到的是同一种传感器、同一个量程、同样的射线数，
## 谁看得远取决于自己的 spec（受 TankLimits 上限约束），不取决于有没有拿到地图数据。
##
## 观测是定长的：`vector_size(spec)` 与 spec 绑定，RL 侧据此构造 Box 空间。

## 前向扇形总张角（度），覆盖"通道 + 两侧墙角"
const FAN_DEG := 110.0
## 距离归一化用：命中距离 / 量程，命中不到记 1.0
const MISS_VALUE := 1.0
## 每个敌方接触占的维数：has / dist / bearing_sin / bearing_cos
const CONTACT_DIM := 4
## 自身运动状态维数：speed / heading_sin / heading_cos / turret_sin / turret_cos
const MOTION_DIM := 5
## 战斗状态维数：alive / can_fire / cooldown / hull / turret / track
const COMBAT_DIM := 6
const BACK_RAY_DIM := 1
## 夺点观测：距离/方位/在圈内/进度/争夺/我方持有/敌方持有
const OBJECTIVE_DIM := 8

## 部位满血值从裁判规则读（硬编码会在规则改动时静默失真）
var _rules: CombatRules

func _limits() -> CombatRules:
	if _rules == null:
		_rules = CombatRules.new()
	return _rules

func vector_size(spec: TankSpec) -> int:
	return MOTION_DIM + COMBAT_DIM + int(spec.sensor_rays) + BACK_RAY_DIM + CONTACT_DIM + OBJECTIVE_DIM

## 扫描一次：返回几何观测（不含战斗状态，由调用方补充）
func scan(unit: CollisionObject3D, spec: TankSpec, turret: Node3D = null, mask: int = 1 | 2) -> Dictionary:
	var space := unit.get_world_3d().direct_space_state
	var origin := unit.global_position + Vector3(0.0, 0.9, 0.0)
	var forward := unit.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var exclude: Array[RID] = [unit.get_rid()]

	var rays: Array[float] = []
	var contacts: Array = []
	var count := maxi(int(spec.sensor_rays), 3)
	for i in count:
		var t := float(i) / float(count - 1)
		var angle := deg_to_rad(lerpf(-FAN_DEG * 0.5, FAN_DEG * 0.5, t))
		var dir := forward.rotated(Vector3.UP, angle)
		var hit := _cast(space, origin, dir * spec.sensor_range, mask, exclude)
		if hit.is_empty():
			rays.append(MISS_VALUE)
			continue
		var dist: float = origin.distance_to(hit["position"] as Vector3)
		rays.append(clampf(dist / spec.sensor_range, 0.0, 1.0))
		var contact := _contact_of(unit, hit, origin, forward, spec.sensor_range)
		if not contact.is_empty():
			contacts.append(contact)

	# 背后一条：被贴脸跟随时至少知道自己被顶住了
	var back_dir := -forward
	var back_hit := _cast(space, origin, back_dir * spec.sensor_range, mask, exclude)
	var back_ray := MISS_VALUE
	if not back_hit.is_empty():
		back_ray = clampf(origin.distance_to(back_hit["position"] as Vector3) / spec.sensor_range, 0.0, 1.0)

	# 只取最近的敌方接触，保证定长
	var nearest := {}
	var best := INF
	for c in contacts:
		var d := float((c as Dictionary)["distance"])
		if d < best:
			best = d
			nearest = c

	var heading := atan2(forward.x, forward.z)
	var turret_forward := forward
	if turret != null and is_instance_valid(turret):
		turret_forward = turret.global_transform.basis.z
		turret_forward.y = 0.0
		if turret_forward.length_squared() < 0.0001:
			turret_forward = forward
		turret_forward = turret_forward.normalized()

	var velocity := Vector3.ZERO
	if unit is CharacterBody3D:
		velocity = (unit as CharacterBody3D).velocity
	return {
		"origin": origin,
		"forward": forward,
		"heading_rad": heading,
		"motion": {
			"speed": _horizontal_speed(velocity),
			"along": velocity.dot(forward),
			"heading_rad": heading,
			"turret_heading_rad": atan2(turret_forward.x, turret_forward.z),
		},
		"rays": rays,
		"back_ray": back_ray,
		"contact": nearest,
	}

## 定长向量化：RL 的 Box 观测就是它。顺序固定，改顺序等于改观测定义（必须记版本）。
func to_vector(obs: Dictionary, spec: TankSpec) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var motion: Dictionary = obs.get("motion", {})
	var speed := float(motion.get("speed", 0.0))
	var cap := maxf(spec.max_speed, 0.001)
	out.append(clampf(speed / cap, -1.5, 1.5))
	var heading := float(motion.get("heading_rad", 0.0))
	out.append(sin(heading))
	out.append(cos(heading))
	var th := float(motion.get("turret_heading_rad", 0.0))
	out.append(sin(th))
	out.append(cos(th))

	var combat: Dictionary = obs.get("combat", {})
	out.append(1.0 if bool(combat.get("alive", true)) else 0.0)
	out.append(1.0 if bool(combat.get("can_fire", true)) else 0.0)
	out.append(clampf(float(combat.get("cooldown_remaining", 0.0)) / 4.0, 0.0, 1.0))
	# 部位血量归一化：分母直接取裁判规则，规则改了这里自动跟着变
	var rules := _limits()
	out.append(clampf(float(combat.get("hull", rules.hull_hp)) / maxf(rules.hull_hp, 1.0), 0.0, 1.0))
	out.append(clampf(float(combat.get("turret", rules.turret_hp)) / maxf(rules.turret_hp, 1.0), 0.0, 1.0))
	out.append(clampf(float(combat.get("track", rules.track_hp)) / maxf(rules.track_hp, 1.0), 0.0, 1.0))

	for r in (obs.get("rays", []) as Array):
		out.append(float(r))
	out.append(float(obs.get("back_ray", MISS_VALUE)))

	var objective: Dictionary = obs.get("objective", {})
	if objective.is_empty():
		for i in OBJECTIVE_DIM:
			out.append(0.0)
	else:
		var radius := maxf(float(objective.get("radius", 8.0)), 0.001)
		out.append(clampf(float(objective.get("distance", radius)) / radius, 0.0, 3.0))
		out.append(float(objective.get("bearing_sin", 0.0)))
		out.append(float(objective.get("bearing_cos", 0.0)))
		out.append(1.0 if bool(objective.get("inside", false)) else 0.0)
		out.append(clampf(float(objective.get("progress", 0.0)), 0.0, 1.0))
		var state := str(objective.get("state", "neutral"))
		out.append(1.0 if state == "contested" else 0.0)
		var owner := int(objective.get("owner_team", -1))
		var my_team := int(objective.get("my_team", -1))
		out.append(1.0 if owner >= 0 and owner == my_team else 0.0)
		out.append(1.0 if owner >= 0 and owner != my_team else 0.0)

	var contact: Dictionary = obs.get("contact", {})
	if contact.is_empty():
		out.append(0.0)
		out.append(1.0)
		out.append(0.0)
		out.append(0.0)
	else:
		out.append(1.0)
		out.append(clampf(float(contact.get("distance", spec.sensor_range)) / spec.sensor_range, 0.0, 1.0))
		out.append(float(contact.get("bearing_sin", 0.0)))
		out.append(float(contact.get("bearing_cos", 0.0)))
	return out

func _cast(space: PhysicsDirectSpaceState3D, from: Vector3, to_displacement: Vector3,
		mask: int, exclude: Array[RID]) -> Dictionary:
	var to := from + to_displacement
	var query := PhysicsRayQueryParameters3D.create(from, to, mask)
	query.exclude = exclude
	return space.intersect_ray(query)

## 命中物如果是已登记单位，产出一条接触观测；墙/地面不算"敌方"
func _contact_of(unit: Node3D, hit: Dictionary, origin: Vector3, forward: Vector3, sensor_range: float) -> Dictionary:
	var collider = hit.get("collider")
	if not is_instance_valid(collider):
		return {}
	if not (collider is Node3D) or collider == unit:
		return {}
	if not bool((collider as Node3D).get_meta("combat_unit", false)):
		return {}
	var to_target: Vector3 = (collider as Node3D).global_position - origin
	to_target.y = 0.0
	if to_target.length_squared() < 0.0001:
		return {}
	to_target = to_target.normalized()
	var dist: float = origin.distance_to(hit["position"] as Vector3)
	return {
		"target": collider,
		"distance": dist,
		"bearing_sin": forward.cross(to_target).y,
		"bearing_cos": forward.dot(to_target),
	}

func _horizontal_speed(v: Vector3) -> float:
	return Vector2(v.x, v.z).length()
