class_name TankMover
extends RefCounted

## 运动执行层：把**抽象动作**翻译成物理运动 + 炮塔旋转 + 开火请求。
##
## 动作字典（唯一跨边界的动作协议）：
##   {"throttle": -1..1, "steer": -1..1, "turret": -1..1, "fire": bool, "weapon": String}
##
## 约定：throttle > 0 前进、steer > 0 右转、turret > 0 炮塔右转。
## 这里**不做**任何伤害/判定的决定：开火只是向场地裁判提出请求，命中与否由裁判算。

const WEAPON_DEFAULT := "ap"
## 倒车速度系数（相对 spec.max_speed）
const REVERSE_RATIO := 0.45
## 刹车强度系数（相对 spec.accel）——TankSpec 只暴露一个加速度，刹车按倍数放大
const BRAKE_RATIO := 1.6
## 满速时转向能力保留比例（高速转向更迟钝，避免"原地陀螺"式手感）
const TURN_AT_SPEED := 0.62
const IDLE_SNAP := 0.05

static func apply(unit: CharacterBody3D, action: Dictionary, spec: TankSpec, dt: float,
		turret: Node3D = null, muzzle: Node3D = null) -> Dictionary:
	var throttle := clampf(float(action.get("throttle", 0.0)), -1.0, 1.0)
	var steer := clampf(float(action.get("steer", 0.0)), -1.0, 1.0)
	var turret_input := clampf(float(action.get("turret", 0.0)), -1.0, 1.0)
	var weapon := str(action.get("weapon", WEAPON_DEFAULT))

	var forward := unit.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	forward = forward.normalized()

	# —— 纵向速度：加速 / 滑行 / 刹车 ——
	var along := unit.velocity.dot(forward)
	var target := 0.0
	if throttle > 0.0:
		target = throttle * spec.max_speed
	elif throttle < 0.0:
		target = throttle * spec.max_speed * REVERSE_RATIO
	var next := along
	if absf(target) < IDLE_SNAP:
		next = move_toward(along, 0.0, spec.accel * dt)
	elif signf(target) != signf(along) and absf(along) > IDLE_SNAP:
		next = move_toward(along, 0.0, spec.accel * BRAKE_RATIO * dt)
	else:
		next = move_toward(along, target, spec.accel * dt)

	# —— 转向：随速度衰减；+Y 旋转是左转，所以右转取负 ——
	var ratio := clampf(absf(next) / maxf(spec.max_speed, 0.001), 0.0, 1.0)
	var turn := steer * deg_to_rad(spec.turn_rate) * lerpf(1.0, TURN_AT_SPEED, ratio) * dt
	if absf(turn) > 0.000001:
		unit.rotate_y(-turn)
		forward = unit.global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized()

	unit.velocity = forward * next
	unit.velocity.y = -0.5   # 贴地：不让车体离开地面
	unit.move_and_slide()

	# —— 炮塔独立旋转 ——
	if turret != null and is_instance_valid(turret):
		if absf(turret_input) > 0.000001:
			turret.rotate_y(-turret_input * deg_to_rad(spec.turret_rate) * dt)

	# —— 开火：只提请求，不判命中 ——
	var fired := false
	var fire_result: Dictionary = {}
	if bool(action.get("fire", false)) and turret != null and is_instance_valid(turret):
		var director := unit.get_tree().get_first_node_in_group("combat_director")
		if director != null:
			var origin := turret.global_position + turret.global_transform.basis.z * muzzle_offset(turret)
			var aim := turret.global_transform.basis.z
			fire_result = director.request_fire(unit, origin, aim, weapon)
			fired = bool(fire_result.get("accepted", false))
		else:
			fire_result = {"accepted": false, "reason": "no_director"}

	return {"speed": next, "fired": fired, "fire": fire_result}

## 炮口相对炮塔转轴的前向偏移（优先取装配时挂的 Muzzle，退化时用炮管末端）
static func muzzle_offset(turret: Node3D) -> float:
	var marker := turret.get_node_or_null(TankModelBuilder.NODE_MUZZLE) as Marker3D
	if marker != null:
		return marker.position.z
	return _barrel_end(turret)

static func _barrel_end(turret: Node3D) -> float:
	for child in turret.get_children():
		var mi := child as MeshInstance3D
		if mi == null or String(mi.name) != TankModelBuilder.NODE_BARREL:
			continue
		var mesh := mi.mesh as BoxMesh
		if mesh == null:
			continue
		return mi.position.z + mesh.size.z * 0.5
	return 0.0
