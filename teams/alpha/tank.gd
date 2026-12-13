# path: teams/alpha/tank.gd
extends TankAgent

const POLICY_PATH := "res://teams/alpha/policy.json"
const CELL := 5.0 # 公共比赛配置的格距，格子内容完全来自本车射线。
const FAN := deg_to_rad(55.0)
const WEAPON := "mg"

# 由官方评测决定是否启用混入。默认逐帧保持原启发式。
var policy_weight := 0.0

var _policy := MLPPolicy.new()
var _has_policy := false
var _seen := {} # Vector2i -> 1: 通行，负数: 障碍观测的失效帧
var _path: Array[Vector2i] = []
var _cursor := 0
var _stuck := 0
var _reverse := 0
var _scan_side := 1.0

func _after_build() -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string(POLICY_PATH))
	if not (data is Dictionary) or bool(data.get("placeholder", false)):
		return
	_has_policy = _policy.load_dict(data) and _policy.obs_size == observation_size() \
		and _policy.action_size == 4

func _decide(obs: Dictionary) -> Dictionary:
	if not external_action.is_empty():
		return external_action
	var combat: Dictionary = obs.get("combat", {})
	if not bool(combat.get("alive", true)):
		return TankControl.idle()
	var rays: Array = obs.get("rays", [])
	if rays.size() < 3:
		return TankControl.idle()
	var front := float(rays[rays.size() >> 1]) * spec.sensor_range
	var contact: Dictionary = obs.get("contact", {})
	var ready_to_fire := bool(combat.get("can_fire", false)) \
		and not bool(combat.get("spawn_protected", false)) \
		and float(combat.get("cooldown_remaining", 1.0)) <= 0.001

	var zone: Dictionary = obs.get("objective", {})
	var motion: Dictionary = obs["motion"]
	var heading := float(obs["heading_rad"])
	var pos3: Vector3 = obs["origin"]
	var pos := Vector2(pos3.x, pos3.z)
	var aim := 0.0
	if not contact.is_empty():
		var angle := heading + _bearing(contact)
		aim = wrapf(float(motion["turret_heading_rad"]) - angle, -PI, PI)
	else:
		aim = wrapf(float(motion["turret_heading_rad"]) - heading, -PI, PI)
	if zone.is_empty():
		return _drive(0.0, 0.0, aim, contact, combat, motion, ready_to_fire)
	if bool(zone["inside"]) and float(zone["distance"]) <= float(zone["radius"]) - 1.7:
		# 车体慢速扫视，炮塔独立跟踪；位置留在圈内。
		var sweep := 0.38 if contact.is_empty() else clampf(-_bearing(contact) * 0.45, -0.35, 0.35)
		return _drive(0.0, sweep, aim, contact, combat, motion, ready_to_fire)

	var goal_angle := heading + _bearing(zone)
	var goal := pos + Vector2(sin(goal_angle), cos(goal_angle)) * float(zone["distance"])
	if tick <= 1:
		_seen.clear()
		_path.clear()
		_cursor = 0
		_stuck = 0
		_reverse = 0
	if tick % 4 == 1:
		_observe(pos, goal, heading, rays, float(obs.get("back_ray", 1.0)))
	var reached := false
	while _reverse == 0 and _cursor < _path.size() \
			and pos.distance_to(goal + Vector2(_path[_cursor]) * CELL) < 0.85:
		_cursor += 1
		reached = true
	if _reverse == 0 and (_path.is_empty() or reached or _cursor >= _path.size()):
		if reached or tick % 24 == 1:
			_plan(pos, goal)
	if _cursor >= _path.size():
		return _drive(0.0, _scan_side, aim, contact, combat, motion, ready_to_fire)
	var waypoint := goal + Vector2(_path[_cursor]) * CELL
	var offset := waypoint - pos
	var steer_error := wrapf(heading - atan2(offset.x, offset.y), -PI, PI)
	var steer_cmd := clampf(2.5 * steer_error, -1.0, 1.0)
	var speed_goal := minf(spec.max_speed, sqrt(2.0 * spec.accel * maxf(front - 1.5, 0.0)))
	var aligned := clampf(1.0 - absf(steer_error) / 0.78, 0.0, 1.0)
	var throttle := speed_goal / spec.max_speed * aligned
	if _cursor < _path.size() - 1:
		# 按剩余距离刹车，避免越过转角后反复掉头回到同一个格心。
		throttle = minf(throttle, sqrt(2.0 * spec.accel * maxf(offset.length() - 0.38, 0.0)) / spec.max_speed)

	# 正对航点却长时间无位移（包括射线已使油门为零）时重选路线。
	if absf(steer_error) < 0.38 and float(motion["speed"]) < 0.45 and offset.length() > 0.9:
		_stuck += 1
	else:
		_stuck = maxi(0, _stuck - 1)
	if _stuck > 26:
		_stuck = 0
		var blocked := _path[_cursor]
		if blocked != _cell(pos, goal):
			_seen[blocked] = -(tick + 240)
		_reverse = 28
		_scan_side = -_scan_side
	if _reverse > 0:
		_reverse -= 1
		throttle = -0.48 if float(obs.get("back_ray", 0.0)) * spec.sensor_range > 1.85 else 0.0
		steer_cmd = _scan_side * 0.84
		if _reverse == 0:
			_plan(pos, goal)
	return _drive(throttle, steer_cmd, aim, contact, combat, motion, ready_to_fire)

func _drive(throttle: float, steer: float, aim: float, contact: Dictionary,
		combat: Dictionary, motion: Dictionary, ready_to_fire: bool) -> Dictionary:
	var weight := clampf(policy_weight, 0.0, 0.35)
	if weight > 0.0 and _has_policy:
		var output := _policy.forward(observation_vector())
		if output.size() == 4 and is_finite(output[0]) and is_finite(output[1]):
			throttle = lerpf(throttle, _ppo_axis(output[0]), weight)
			steer = lerpf(steer, _ppo_axis(output[1]), weight)
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var speed_ratio := clampf(absf(float(motion["along"])) / spec.max_speed, 0.0, 1.0)
	var hull_step := steer * deg_to_rad(spec.turn_rate) * lerpf(1.0, 0.62, speed_ratio) * dt
	var turret_step := deg_to_rad(spec.turret_rate) * dt
	var turret_cmd := clampf((aim - hull_step) / turret_step, -1.0, 1.0)
	var fire := false
	if ready_to_fire and not contact.is_empty():
		var distance := float(contact["distance"])
		var error := absf(aim - hull_step - turret_cmd * turret_step)
		fire = error < clampf(0.36 / maxf(distance, 1.0), 0.008, 0.12)
	return TankControl.action(_speed_limit(throttle, combat), steer, turret_cmd, fire, WEAPON)

func _ppo_axis(value: float) -> float:
	return atanh(clampf(value, -tanh(1.0), tanh(1.0)))

func _bearing(reading: Dictionary) -> float:
	return atan2(float(reading["bearing_sin"]), float(reading["bearing_cos"]))

func _speed_limit(throttle: float, combat: Dictionary) -> float:
	var cap := minf(1.0, 13.7 * float(combat.get("speed_factor", 1.0)) / spec.max_speed)
	return clampf(throttle, -minf(1.0, cap / 0.45), cap)

func _cell(pos: Vector2, goal: Vector2) -> Vector2i:
	return Vector2i(((pos - goal) / CELL).round())

func _observe(pos: Vector2, goal: Vector2, heading: float, rays: Array, back: float) -> void:
	_seen[_cell(pos, goal)] = 1
	for i in rays.size() + 1:
		var angle := heading + PI if i == rays.size() else \
			heading + lerpf(-FAN, FAN, float(i) / float(rays.size() - 1))
		var direction := Vector2(sin(angle), cos(angle))
		var fraction := back if i == rays.size() else float(rays[i])
		var length := fraction * spec.sensor_range
		var distance := 1.5
		while distance < length - 0.16:
			_seen[_cell(pos + direction * distance, goal)] = 1
			distance += 1.5
		if fraction < 0.999:
			var hit := _cell(pos + direction * (length + 0.15), goal)
			if not _seen.has(hit) or _seen[hit] < 0:
				_seen[hit] = -(tick + 720)

func _plan(pos: Vector2, goal: Vector2) -> void:
	var start := _cell(pos, goal)
	var lower := Vector2i(mini(start.x, 0), mini(start.y, 0)) - Vector2i(8, 8)
	var upper := Vector2i(maxi(start.x, 0), maxi(start.y, 0)) + Vector2i(9, 9)
	var graph := AStarGrid2D.new()
	graph.region = Rect2i(lower, upper - lower)
	graph.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	graph.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	graph.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	graph.update()
	graph.fill_weight_scale_region(graph.region, 2.8)
	for cell in _seen:
		if not graph.region.has_point(cell):
			continue
		if _seen[cell] < -tick and cell != Vector2i.ZERO:
			graph.set_point_solid(cell)
		elif _seen[cell] == 1:
			graph.set_point_weight_scale(cell, 1.0)
	_path = graph.get_id_path(start, Vector2i.ZERO, true)
	_cursor = 0
	if _path.size() > 1 and pos.distance_to(goal + Vector2(start) * CELL) < 1.0:
		_cursor = 1
