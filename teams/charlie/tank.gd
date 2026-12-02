extends TankAgent

const POLICY_PATH := "res://teams/charlie/policy.json"
const FAN_HALF_RAD := deg_to_rad(55.0)
const DT := 1.0 / 60.0
const TANK_HALF_CLEAR := 1.04
const CELL_M := 5.0
const MAX_POLICY_WEIGHT := 0.35

@export_range(0.0, 0.35, 0.01) var policy_weight := 0.20

var _policy := MLPPolicy.new()
var _use_trained_policy := false

var _visits := {}              # Dictionary[Vector2i, int] 自身里程计访问计数（纯本地传感器记忆）
var _cur_cell := Vector2i(9999, 9999)
var _wall_side := 1.0
var _escape_ticks := 0
var _escape_steer := 1.0
var _last_escape_tick := -999
var _hit_react_ticks := 0
var _prev_hp := 225.0
var _anchor_pos := Vector3.ZERO
var _anchor_tick := 0
var _has_anchor := false
var _last_target_yaw := 0.0
var _has_prev_target := false

func _after_build() -> void:
	_policy.load_json(POLICY_PATH)
	_use_trained_policy = false
	if _policy.ready:
		var text := FileAccess.get_file_as_string(POLICY_PATH)
		var parsed = JSON.parse_string(text)
		if parsed is Dictionary and not bool((parsed as Dictionary).get("untrained_placeholder", false)):
			_use_trained_policy = true

func _decide(obs: Dictionary) -> Dictionary:
	return _tactical_decide(obs)

func _policy_forward() -> PackedFloat32Array:
	if not _use_trained_policy or not _policy.ready:
		return PackedFloat32Array()
	var vec := observation_vector()
	if _policy.obs_size == vec.size():
		return _policy.forward(vec)
	if _policy.obs_size == 33 and vec.size() == 41:
		var down := PackedFloat32Array()
		for i in 11:
			down.append(vec[i])
		for k in 9:
			down.append(vec[11 + k * 2])
		for i in range(28, 41):
			down.append(vec[i])
		return _policy.forward(down)
	return PackedFloat32Array()

func _cell_of(pos: Vector3) -> Vector2i:
	return Vector2i(roundi(pos.x / CELL_M), roundi(pos.z / CELL_M))

func _tactical_decide(obs: Dictionary) -> Dictionary:
	var rays_raw: Array = obs.get("rays", [])
	var n := rays_raw.size()
	if n < 3:
		return TankControl.idle()

	var sr := maxf(spec.sensor_range, 20.0)
	var dists: Array[float] = []
	var angles: Array[float] = []
	dists.resize(n)
	angles.resize(n)
	for i in n:
		dists[i] = float(rays_raw[i]) * sr
		angles[i] = lerpf(-FAN_HALF_RAD, FAN_HALF_RAD, float(i) / float(n - 1))
	var back_m := float(obs.get("back_ray", 1.0)) * sr

	# 按车体宽度计算各射线方向上的真实可通行距离
	var pass_dist: Array[float] = []
	pass_dist.resize(n)
	for i in n:
		var pd := dists[i]
		var ai := angles[i]
		for j in n:
			var da := angles[j] - ai
			var ca := cos(da)
			if ca <= 0.05:
				continue
			if dists[j] * absf(sin(da)) < TANK_HALF_CLEAR:
				pd = minf(pd, dists[j] * ca)
		pass_dist[i] = pd

	var mid := n / 2
	var front_pass := pass_dist[mid]
	var front_raw := dists[mid]

	var motion: Dictionary = obs.get("motion", {})
	var speed := float(motion.get("speed", 0.0))
	var heading := float(motion.get("heading_rad", 0.0))
	var turret_heading := float(motion.get("turret_heading_rad", heading))
	var origin: Vector3 = obs.get("origin", Vector3.ZERO)

	var combat: Dictionary = obs.get("combat", {})
	var can_fire := bool(combat.get("can_fire", true))
	var protected := bool(combat.get("spawn_protected", false))
	var cd := float(combat.get("cooldown_remaining", 0.0))
	var hp_now := float(combat.get("hull", 100.0)) + float(combat.get("turret", 55.0)) + float(combat.get("track", 70.0))

	var zone: Dictionary = obs.get("objective", {})
	var has_zone := not zone.is_empty()
	var z_dist := float(zone.get("distance", 0.0))
	var z_rad := maxf(float(zone.get("radius", 8.0)), 1.0)
	var z_inside := bool(zone.get("inside", false))
	var z_sin := float(zone.get("bearing_sin", 0.0))
	var z_cos := float(zone.get("bearing_cos", 1.0))
	var z_owner := int(zone.get("owner_team", -1))
	var z_team := int(zone.get("my_team", -1))
	var z_state := str(zone.get("state", "neutral"))
	var holding_zone := has_zone and z_inside and z_owner == z_team and z_state == "held"

	var contact: Dictionary = obs.get("contact", {})
	var has_contact := not contact.is_empty()

	# 更新自身里程计网格访问记录（仅基于 obs["origin"]）
	var cell := _cell_of(origin)
	if cell != _cur_cell:
		_cur_cell = cell
		_visits[cell] = int(_visits.get(cell, 0)) + 1
	if z_inside:
		_visits.clear()

	# 视野外受击转身反击
	if not has_contact and hp_now < _prev_hp - 0.5:
		_hit_react_ticks = 26
	_prev_hp = hp_now

	# 左右扇区开阔度（i=0 在右对应 steer>0；i=n-1 在左对应 steer<0）
	var right_sum := 0.0
	var left_sum := 0.0
	for i in mid:
		right_sum += dists[i]
		left_sum += dists[n - 1 - i]
	var open_steer := 1.0 if right_sum >= left_sum else -1.0

	# 卡死检测（占点稳守时不触发）
	if not _has_anchor:
		_anchor_pos = origin
		_anchor_tick = tick
		_has_anchor = true
	if holding_zone or (z_inside and z_state == "capturing"):
		_anchor_pos = origin
		_anchor_tick = tick
	elif tick - _anchor_tick >= 55:
		if origin.distance_to(_anchor_pos) < 1.5 and _escape_ticks == 0:
			_escape_ticks = 26
			_escape_steer = _escape_steer if (tick - _last_escape_tick < 60) else open_steer
			_last_escape_tick = tick
			_wall_side = _escape_steer
		_anchor_pos = origin
		_anchor_tick = tick

	# 死胡同/撞墙前脱困（带迟滞并惩罚前方死胡同格）
	if _escape_ticks == 0 and not holding_zone and front_pass < 1.85:
		_escape_ticks = 40
		var is_repeat := (tick - _last_escape_tick < 90)
		_escape_steer = _escape_steer if is_repeat else open_steer
		_last_escape_tick = tick
		if not is_repeat:
			var dead_pt := origin + Vector3(sin(heading), 0.0, cos(heading)) * 3.5
			var dead_cell := _cell_of(dead_pt)
			if dead_cell != _cur_cell:
				_visits[dead_cell] = int(_visits.get(dead_cell, 0)) + 2

	# —— 1. 车体机动决策 ——
	var throttle := 0.0
	var steer := 0.0

	if _escape_ticks > 0:
		_escape_ticks -= 1
		if front_pass > 5.8 and _escape_ticks < 24:
			_escape_ticks = 0
		if front_pass < 2.6 and back_m > 2.1:
			throttle = -0.80
		elif front_pass < 3.2:
			throttle = 0.0
		else:
			throttle = 0.40
		steer = _escape_steer
	elif _hit_react_ticks > 0 and not has_contact:
		_hit_react_ticks -= 1
		throttle = 0.25 if front_pass > 3.5 else -0.45
		steer = _wall_side
	elif holding_zone:
		var obj_ang := atan2(z_sin, z_cos)
		if z_dist > z_rad * 0.68:
			steer = clampf(-obj_ang / 0.45, -1.0, 1.0)
			throttle = 0.75 if front_pass > 3.0 else -0.4
		elif has_contact:
			var c_ang := atan2(float(contact["bearing_sin"]), float(contact["bearing_cos"]))
			var desired_ang := c_ang + _wall_side * 0.75
			steer = clampf(-wrapf(desired_ang, -PI, PI) / 0.5, -1.0, 1.0)
			var wave := 1.0 if ((tick / 45) % 2 == 0) else -1.0
			throttle = 0.45 * wave
			if throttle > 0.0 and front_pass < 2.8:
				throttle = -0.5
			elif throttle < 0.0 and back_m < 2.8:
				throttle = 0.5
		else:
			steer = 0.65 * _wall_side
			throttle = 0.28 if front_pass > 3.5 else -0.35
	elif z_inside and not has_contact:
		var obj_ang := atan2(z_sin, z_cos)
		if z_dist > z_rad * 0.55:
			steer = clampf(-obj_ang / 0.45, -1.0, 1.0)
			throttle = 0.70 if front_pass > 3.0 else -0.35
		else:
			steer = 0.70 * _wall_side
			throttle = 0.22 if front_pass > 3.2 else -0.3
	else:
		# 在线访问记忆 + 目标对齐综合评分（自动避开已走过的死胡同与外墙环路）
		var goal_ang := atan2(z_sin, z_cos) if has_zone else 0.0
		var goal_dist := z_dist if has_zone else 30.0
		var target_ang := 0.0
		var direct_ok := false

		if has_zone and absf(goal_ang) <= deg_to_rad(50.0):
			var best_diff := INF
			var g_pd := 0.0
			var g_ang := goal_ang
			for i in n:
				var da := absf(angles[i] - goal_ang)
				if da < best_diff:
					best_diff = da
					g_pd = pass_dist[i]
					g_ang = angles[i]
			if g_pd >= minf(goal_dist + 0.3, 6.5):
				direct_ok = true
				target_ang = g_ang

		if not direct_ok:
			var best_score := -INF
			for i in n:
				var pd := pass_dist[i]
				if pd < 2.15:
					continue
				var ray_ang := angles[i]
				var wyaw := heading + ray_ang
				var fwd_vec := Vector3(sin(wyaw), 0.0, cos(wyaw))
				var probe_d1 := clampf(pd - 0.8, 3.0, 5.5)
				var c1 := _cell_of(origin + fwd_vec * probe_d1)
				var vis_pen := float(_visits.get(c1, 0)) if c1 != _cur_cell else 0.0
				if pd > 8.0:
					var c2 := _cell_of(origin + fwd_vec * minf(pd - 1.0, 10.0))
					var v2 := float(_visits.get(c2, 0)) if c2 != _cur_cell else 0.0
					vis_pen = 0.65 * vis_pen + 0.35 * v2
				var align := cos(ray_ang - goal_ang) if has_zone else cos(ray_ang)
				var smooth := cos(ray_ang) * 1.4
				var score := -vis_pen * 18.0 + align * 7.5 + minf(pd, 15.0) * 0.65 + smooth
				if score > best_score:
					best_score = score
					target_ang = ray_ang
			if best_score < -1e8:
				target_ang = -open_steer * FAN_HALF_RAD

		steer = clampf(-target_ang / 0.42, -1.0, 1.0)

		var right_near := minf(dists[0], dists[1])
		var left_near := minf(dists[n - 1], dists[n - 2])

		var pw := clampf(policy_weight, 0.0, MAX_POLICY_WEIGHT)
		if pw > 0.0 and _use_trained_policy and _policy.ready and front_pass >= 4.2 and right_near >= 1.8 and left_near >= 1.8:
			var p_out := _policy_forward()
			if p_out.size() >= 2:
				var p_steer := clampf(float(p_out[1]), -1.0, 1.0)
				steer = clampf(lerpf(steer, p_steer, pw), -1.0, 1.0)

		# 贴墙侧向排斥（防止刮墙减速）
		if right_near < 1.45:
			steer = clampf(steer - 0.42, -1.0, 1.0)
		if left_near < 1.45:
			steer = clampf(steer + 0.42, -1.0, 1.0)

		if front_pass < 2.6:
			throttle = -0.55 if speed > 2.5 else 0.10
		elif front_pass < 6.8:
			throttle = lerpf(0.22, 0.90, (front_pass - 2.6) / 4.2)
		elif absf(target_ang) > 0.55:
			throttle = 0.60
		elif has_contact and float(contact["distance"]) < 14.0 and not z_inside:
			throttle = 0.85
		else:
			throttle = 1.0

	# —— 2. 炮塔解耦瞄准与开火 ——
	var speed_ratio := clampf(absf(speed) / maxf(spec.max_speed, 0.001), 0.0, 1.0)
	var d_hull := -steer * deg_to_rad(spec.turn_rate) * lerpf(1.0, 0.62, speed_ratio) * DT
	var max_t := maxf(deg_to_rad(spec.turret_rate) * DT, 0.001)

	var turret_cmd := 0.0
	var fire := false
	var weapon := "mg"

	if has_contact:
		var c_dist := float(contact["distance"])
		var c_sin := float(contact["bearing_sin"])
		var c_cos := float(contact["bearing_cos"])
		var target_yaw := wrapf(heading + atan2(c_sin, c_cos), -PI, PI)
		var lead_vel := 0.0
		if _has_prev_target:
			lead_vel = clampf(wrapf(target_yaw - _last_target_yaw, -PI, PI), -0.025, 0.025)
		_last_target_yaw = target_yaw
		_has_prev_target = true

		var turret_err := wrapf(target_yaw - turret_heading, -PI, PI)
		var need_local := turret_err + lead_vel - d_hull
		turret_cmd = clampf(-need_local / max_t, -1.0, 1.0)

		if absf(turret_err) > 0.45 and front_raw > 4.5 and not holding_zone and _escape_ticks == 0:
			steer = clampf(steer + clampf(-turret_err, -0.45, 0.45), -1.0, 1.0)

		var fire_tol := clampf(atan2(0.72, maxf(c_dist, 2.0)), 0.022, 0.14)
		if can_fire and not protected and cd <= 0.001 and absf(turret_err) <= fire_tol:
			fire = true
			if c_dist > 44.0 and absf(turret_err) <= fire_tol * 0.7:
				weapon = "heat"
			elif c_dist > 30.0 and absf(turret_err) <= fire_tol * 0.85:
				weapon = "ap"
			else:
				weapon = "mg"
	else:
		_has_prev_target = false
		if _hit_react_ticks > 0:
			turret_cmd = _wall_side
		else:
			var pre_yaw := heading
			if has_zone and z_dist < z_rad * 2.4:
				pre_yaw = wrapf(heading + atan2(z_sin, z_cos), -PI, PI)
			else:
				var best_r := -1.0
				var best_ang := 0.0
				for i in n:
					if dists[i] > best_r:
						best_r = dists[i]
						best_ang = angles[i]
				pre_yaw = wrapf(heading + best_ang, -PI, PI)
			var pre_err := wrapf(pre_yaw - turret_heading, -PI, PI)
			turret_cmd = clampf(-(pre_err - d_hull) / max_t, -1.0, 1.0)

	return TankControl.action(throttle, steer, turret_cmd, fire, weapon)
