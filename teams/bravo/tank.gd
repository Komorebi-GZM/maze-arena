extends TankAgent

## BRAVO：先占中央圈，炮塔解耦射击，车体负责绕墙。
## 观测只用射线和裁判字段。external_action 留给训练桥。
## 最长缝贪心是主控。policy 只按 policy_weight 混油门/转向。
## policy_weight=0 时与混入之前的战术完全一致（删掉 policy.json 的 source 也不会被网络接管）。
## 远程训练（本机不跑）：
##   .venv-train/bin/python examples/rl/train_ppo.py --team=1 --size=25 \
##       --opponent-scene=res://teams/alpha/tank.tscn --steps 400000 \
##       --out teams/bravo/ppo.zip --export teams/bravo/policy.json

var _policy := MLPPolicy.new()
## 0 = 纯启发式。训完后最多开到 0.35，不能让网络独占。
var policy_weight := 0.0

var _stall := 0.0
var _last_dist := -1.0
var _side := 1.0
var _spin_left := 0.0
var _spin_dir := 1.0
var _steer_s := 0.0
var _last_ray := -1
var _creep := 0.0

func _after_build() -> void:
	_policy.load_json("res://teams/bravo/policy.json")

func _decide(obs: Dictionary) -> Dictionary:
	if not external_action.is_empty():
		return external_action
	var combat: Dictionary = obs.get("combat", {})
	if not bool(combat.get("alive", true)):
		return TankControl.idle()
	return _tactical(obs)

func _tactical(obs: Dictionary) -> Dictionary:
	var dt := 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
	var rays: Array = obs.get("rays", [])
	var contact: Dictionary = obs.get("contact", {})
	var zone: Dictionary = obs.get("objective", {})
	var combat: Dictionary = obs.get("combat", {})
	var motion: Dictionary = obs.get("motion", {})
	var has_contact := not contact.is_empty()
	var front_m := _front_meters(rays)

	var inside := false
	var dist := 999.0
	var radius := 8.0
	var obj_sin := 0.0
	var obj_cos := 1.0
	if not zone.is_empty():
		inside = bool(zone.get("inside", false))
		dist = float(zone.get("distance", 999.0))
		radius = maxf(float(zone.get("radius", 8.0)), 0.5)
		obj_sin = float(zone.get("bearing_sin", 0.0))
		obj_cos = float(zone.get("bearing_cos", 1.0))

	var throttle := 0.0
	var steer := 0.0
	if inside or dist < radius * 0.92:
		_stall = 0.0
		_spin_left = 0.0
		_creep = 0.0
		_last_dist = dist
		# 实车 steer 与 bearing_sin 反号，才能把圆心转到车头。
		if obj_cos < 0.4:
			throttle = 0.0
			steer = -1.0 if obj_sin >= 0.0 else 1.0
		elif dist > radius * 0.42:
			throttle = 0.42
			steer = clampf(-obj_sin * 2.2, -1.0, 1.0)
		elif has_contact:
			throttle = 0.0
			steer = 0.0
		else:
			throttle = 0.0
			steer = 0.0
	else:
		_update_bias(dt, dist)
		if dist < radius * 1.45 and front_m > 1.8:
			_creep = 0.0
			_spin_left = 0.0
			if obj_cos < 0.28:
				throttle = 0.0
				steer = -1.0 if obj_sin >= 0.0 else 1.0
			else:
				throttle = 0.58 if dist > radius * 0.95 else 0.28
				steer = clampf(-obj_sin * 2.2, -1.0, 1.0)
				if front_m < 2.6:
					throttle = 0.0
					steer = _open_side(rays)
		else:
			var drive := _navigate(rays, obj_sin, obj_cos, dt)
			throttle = drive.x
			steer = drive.y
			var hull_hp := float(combat.get("hull", 100.0))
			if hull_hp < 38.0 and has_contact and float(contact.get("distance", 99.0)) < 14.0 and front_m > 3.0:
				throttle = -0.35
				steer = -_side

	var along := float(motion.get("along", 0.0))
	if throttle > 0.45 and along < 0.4 and dist > radius * 3.0:
		_creep += dt
	else:
		_creep = maxf(0.0, _creep - dt)
	if _creep > 0.4 and dist > radius * 3.0:
		throttle = -0.5
		steer = _open_side(rays)
		if _creep > 1.0:
			_creep = 0.0
	if absf(throttle) < 0.08 or dist < radius * 1.45:
		_steer_s = steer
	else:
		_steer_s = lerpf(_steer_s, steer, 0.5)
		steer = _steer_s

	var aim := _aim(contact, motion, combat, has_contact)
	# 权重为 0 时下面整段不执行，油门/转向保持启发式原值。
	var w := clampf(policy_weight, 0.0, 0.35)
	if w > 0.0 and _policy.ready:
		var net := _policy.act(observation_vector())
		throttle = clampf(lerpf(throttle, float(net.get("throttle", throttle)), w), -1.0, 1.0)
		steer = clampf(lerpf(steer, float(net.get("steer", steer)), w), -1.0, 1.0)
		if front_m < 1.6 and throttle > 0.05:
			throttle = -0.45
			steer = _open_side(rays)
	return TankControl.action(throttle, steer, aim.x, aim.y > 0.5, "mg")

func _guard(obs: Dictionary, action: Dictionary) -> Dictionary:
	var rays: Array = obs.get("rays", [])
	var front_m := _front_meters(rays)
	var throttle := float(action.get("throttle", 0.0))
	var steer := float(action.get("steer", 0.0))
	if front_m < 1.6 and throttle > 0.05:
		throttle = -0.45
		steer = _open_side(rays)
	var contact: Dictionary = obs.get("contact", {})
	var combat: Dictionary = obs.get("combat", {})
	var motion: Dictionary = obs.get("motion", {})
	var aim := _aim(contact, motion, combat, not contact.is_empty())
	return TankControl.action(throttle, steer, aim.x, aim.y > 0.5, "mg")

func _aim(contact: Dictionary, motion: Dictionary, combat: Dictionary, has_contact: bool) -> Vector2:
	# 正转指令会把航向减小，炮口误差要取反。没目标时炮塔自己转，方便进圈后发现人。
	if not has_contact:
		return Vector2(0.75, 0.0)
	var hull_h := float(motion.get("heading_rad", 0.0))
	var tur_h := float(motion.get("turret_heading_rad", 0.0))
	var rel := atan2(float(contact.get("bearing_sin", 0.0)), float(contact.get("bearing_cos", 1.0)))
	var err := _wrap(_wrap(hull_h + rel) - tur_h)
	var turret_cmd := clampf(-err / deg_to_rad(6.0), -1.0, 1.0)
	var dist := maxf(float(contact.get("distance", 20.0)), 1.0)
	var limit := clampf(1.15 / dist, 0.03, 0.2)
	var ready := bool(combat.get("can_fire", true))
	var protected := bool(combat.get("spawn_protected", false))
	var cool := float(combat.get("cooldown_remaining", 0.0))
	var fire := 0.0
	if absf(err) < limit and ready and not protected and cool <= 0.03:
		fire = 1.0
	return Vector2(turret_cmd, fire)

func _update_bias(dt: float, dist: float) -> void:
	if _last_dist < 0.0:
		_last_dist = dist
	if dist < _last_dist - 0.45:
		_stall = 0.0
	else:
		_stall += dt
	_last_dist = dist
	if _stall > 6.0 and _spin_left <= 0.0:
		_side = -_side
		_stall = 0.0

## 实测：steer>0 会把射线数组靠前的那一侧转到车头。跟着最长的缝走。
func _navigate(rays: Array, obj_sin: float, obj_cos: float, _dt: float) -> Vector2:
	var n := rays.size()
	if n == 0:
		return Vector2(0.6, 0.0)
	var mid := n / 2
	var range_m := maxf(spec.sensor_range, 1.0)
	var prefer := -obj_sin * float(mid)
	var best_i := mid
	var best_s := -1.0e9
	for i in n:
		var dist_m := float(rays[i]) * range_m
		var align := 1.0 - clampf(absf(float(i - mid) - prefer) / float(n), 0.0, 1.0)
		var score := dist_m + align * 2.0
		if i == _last_ray:
			score += 0.8
		if score > best_s:
			best_s = score
			best_i = i
	_last_ray = best_i
	var front := float(rays[mid]) * range_m
	var best_d := float(rays[best_i]) * range_m
	var off := best_i - mid
	if front + 1.6 >= best_d:
		off = 0
	var steer := -signf(float(off))
	if is_zero_approx(steer):
		steer = _side
	if front > 6.2:
		_spin_left = 0.0
		var nudge := clampf(-float(off) * 0.45, -0.55, 0.55)
		if obj_cos > 0.45:
			nudge = clampf(nudge + obj_sin * 0.35, -0.7, 0.7)
		return Vector2(1.0, nudge)
	if _spin_left > 0.0:
		_spin_left = maxf(0.0, _spin_left - _dt)
		return Vector2(-0.2 if front < 1.65 else 0.0, _spin_dir)
	if off != 0:
		_spin_dir = steer
		_spin_left = 0.48
		return Vector2(-0.2 if front < 1.65 else 0.0, _spin_dir)
	return Vector2(0.55, 0.0)

func _open_side(rays: Array) -> float:
	var n := rays.size()
	if n == 0:
		return _side
	var mid := n / 2
	var low := 0.0
	var high := 0.0
	var range_m := maxf(spec.sensor_range, 1.0)
	for i in n:
		var open := clampf(float(rays[i]) * range_m / 7.0, 0.0, 1.0)
		if i < mid:
			low += open
		elif i > mid:
			high += open
	# 低索引对应 steer>0。
	if low > high + 0.08:
		return 1.0
	if high > low + 0.08:
		return -1.0
	return _side if _side != 0.0 else 1.0

func _front_meters(rays: Array) -> float:
	if rays.is_empty():
		return spec.sensor_range
	var i := rays.size() / 2
	return float(rays[i]) * spec.sensor_range

func _wrap(a: float) -> float:
	a = fmod(a, TAU)
	if a > PI:
		a -= TAU
	elif a < -PI:
		a += TAU
	return a
