extends TankAgent

## delta：高机动 + mg 速射。
## 导航：只用自身里程（obs.origin）+ 射线 + 夺点方位，按 5 m 网格做"最少访问"探索（LRTA*），
##       墙是否存在靠"对正后看前向射线"现场探测——不读场景树、不读 arena.grid。
## 战斗：炮塔与车体解耦，见敌即锁即射 mg（武器表里 DPS 最高）。
## 学习策略（policy.json）：无敌情且处于直道时按 policy_weight 混入转向（默认 0，见 REPORT）。

const WEAPON := "mg"
const AIM_TOL := 0.07
const MEMORY_TICKS := 50
const CELL := 5.0
const DEBUG := false
const DIRS: Array[Vector2i] = [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0)]

var _policy := MLPPolicy.new()
var policy_weight := 0.35
var _stuck := 0
var _recover := 0
var _recover_dir := 1.0
var _last_rel := 0.0
var _last_dist := 0.0
var _mem := 0
var _min_od := 999.0

# 探索记忆
var _visits := {}            # Vector2i -> float
var _blocked := {}           # "x,z,d" -> true
var _cell := Vector2i(99999, 99999)
var _tgt_dir := -1
var _checked := false
var _decided := false
var _prev_off := 99.0
var _last_org := Vector3.ZERO

func _after_build() -> void:
	_policy.load_json("res://teams/delta/policy.json")

func _wrap(a: float) -> float:
	return wrapf(a, -PI, PI)

func _cell_of(p: Vector3) -> Vector2i:
	return Vector2i(int(round(p.x / CELL)), int(round(p.z / CELL)))

func _bk(c: Vector2i, d: int) -> String:
	return "%d,%d,%d" % [c.x, c.y, d]

func _dir_angle(d: int) -> float:
	return atan2(float(DIRS[d].x), float(DIRS[d].y))

func _decide(obs: Dictionary) -> Dictionary:
	var rays: Array = obs.get("rays", [])
	var n := rays.size()
	if n < 3:
		return TankControl.idle()
	var rng := float(spec.sensor_range)
	var combat: Dictionary = obs.get("combat", {})
	var zone: Dictionary = obs.get("objective", {})
	var contact: Dictionary = obs.get("contact", {})
	var motion: Dictionary = obs.get("motion", {})
	var speed := float(motion.get("speed", 0.0))
	var heading := float(obs.get("heading_rad", 0.0))
	var t_head := float(motion.get("turret_heading_rad", heading))
	var org: Vector3 = obs["origin"]
	var fwd: Vector3 = obs["forward"]

	# 换图/复活瞬移：清空探索记忆
	if org.distance_to(_last_org) > 6.0 and tick > 1:
		_visits.clear()
		_blocked.clear()
		_cell = Vector2i(99999, 99999)
		_tgt_dir = -1
		_stuck = 0
		_recover = 0
	_last_org = org

	# ---------- 炮塔 / 开火 ----------
	var has_enemy := not contact.is_empty()
	if has_enemy:
		_last_rel = atan2(float(contact["bearing_sin"]), float(contact["bearing_cos"]))
		_last_dist = float(contact["distance"])
		_mem = MEMORY_TICKS
	elif _mem > 0:
		_mem -= 1
	var turret_cmd := 0.0
	var fire := false
	if has_enemy or _mem > 0:
		var err := _wrap(t_head - (heading - _last_rel))      # >0：炮塔需右转
		turret_cmd = clampf(err * 6.0, -1.0, 1.0)
		fire = has_enemy and absf(err) < AIM_TOL + 0.6 / maxf(_last_dist, 6.0) \
			and bool(combat.get("can_fire", true))
	else:
		turret_cmd = clampf(_wrap(t_head - heading) * 3.0, -1.0, 1.0)

	# ---------- 夺点信息 ----------
	var inside := bool(zone.get("inside", false))
	var dist_obj := float(zone.get("distance", 0.0))
	var radius := float(zone.get("radius", 8.0))
	var have_goal := not zone.is_empty()
	var goal_cell := Vector2i.ZERO
	var goal_rel := 0.0
	if have_goal:
		goal_rel = atan2(float(zone.get("bearing_sin", 0.0)), float(zone.get("bearing_cos", 1.0)))
		var gdir := fwd.rotated(Vector3.UP, -goal_rel)
		goal_cell = _cell_of(org + gdir * dist_obj)

	var throttle := 0.0
	var steer := 0.0
	var front_m := float(rays[n / 2]) * rng

	if inside and dist_obj < radius * 0.45 and not has_enemy:
		throttle = 0.0            # 圈心附近：站定守点
	elif inside and has_enemy:
		throttle = 0.3 if front_m > 5.0 else -0.4        # 圈内交火：小幅横移
		steer = clampf(_last_rel * 1.5, -1.0, 1.0) * 0.3
	elif inside and dist_obj >= radius * 0.45:
		steer = clampf(goal_rel * 2.0, -1.0, 1.0)         # 圈内向圈心靠拢
		throttle = 0.5 if front_m > 4.0 else 0.0
	else:
		var res := _navigate(org, heading, rays, front_m, float(obs.get("back_ray", 1.0)) * rng, have_goal, goal_cell, goal_rel, dist_obj)
		throttle = res[0]
		steer = res[1]
		if policy_weight > 0.0 and _policy.ready and not has_enemy and absf(steer) < 0.2 and throttle > 0.5:
			var out := _policy.forward(observation_vector())
			if out.size() >= 2:
				steer = clampf(steer * (1.0 - policy_weight) + out[1] * policy_weight, -1.0, 1.0)

	# ---------- 卡死恢复：先直倒，再反向前压 ----------
	if _recover > 0:
		_recover -= 1
		if _recover > 18:
			throttle = -1.0
			steer = 0.0
		else:
			throttle = 0.8
			steer = _recover_dir
	else:
		if absf(throttle) > 0.15 and absf(speed) < 0.8:
			_stuck += 1
		else:
			_stuck = maxi(_stuck - 1, 0)
		if _stuck > 25:
			_stuck = 0
			_recover = 40
			_recover_dir = 1.0 if float(rays[0]) > float(rays[n - 1]) else -1.0
			if absf(float(rays[0]) - float(rays[n - 1])) < 0.02:
				_recover_dir = 1.0 if randf() < 0.5 else -1.0
			if _tgt_dir >= 0:
				var tc := _cell + DIRS[_tgt_dir]
				_visits[tc] = float(_visits.get(tc, 0.0)) + 2.0
			_tgt_dir = -1

	_min_od = minf(_min_od, dist_obj)
	if DEBUG and tick % 120 == 0 and tick < 3500 and spec.id == "delta_a":
		print("DBG t=%d p=(%.1f,%.1f) cell=%s dir=%d chk=%s sp=%.1f thr=%.2f st=%.2f fr=%.1f od=%.0f rec=%d vis=%d blk=%d" % [tick, org.x, org.z, str(_cell), _tgt_dir, str(_checked), speed, throttle, steer, front_m, dist_obj, _recover, _visits.size(), _blocked.size()])
	if DEBUG and tick == 3500 and spec.id == "delta_a":
		print("MINOD %.0f" % _min_od)
	return TankControl.action(throttle, steer, turret_cmd, fire, WEAPON)

## 返回 [throttle, steer]
func _speed_cap(front_m: float) -> float:
	# 刹得住：v_max = sqrt(2·a·(余量))，a≈8 m/s²，折成油门
	return clampf(sqrt(maxf(front_m - 3.2, 0.0) * 16.0) / 13.5, 0.15, 0.9)

func _navigate(org: Vector3, heading: float, rays: Array, front_m: float, back_m: float,
		have_goal: bool, goal_cell: Vector2i, goal_rel: float, dist_obj: float) -> Array:
	var here := _cell_of(org)
	var center := Vector3(here.x * CELL, org.y, here.y * CELL)
	var off := Vector2(org.x - center.x, org.z - center.z).length()

	if here != _cell:                       # 进入新格：先开到格心再决策
		_cell = here
		_visits[here] = float(_visits.get(here, 0.0)) + 1.0
		_tgt_dir = -1
		_checked = false
		_decided = false
		_prev_off = 99.0

	if not _decided:
		var closing := off < _prev_off
		_prev_off = off
		if off > 1.0 and (closing or off > 2.2):
			var to_c := Vector2(center.x - org.x, center.z - org.z)
			var rel_c := _wrap(heading - atan2(to_c.x, to_c.y))
			return [_speed_cap(front_m), clampf(rel_c * 2.6, -1.0, 1.0)]
		_decided = true
		_infer_walls(here, heading, rays, front_m, back_m, off)
		_tgt_dir = _pick_dir(here, heading, have_goal, goal_cell)
		_checked = false
		if _tgt_dir < 0:
			return [0.0, 1.0]

	if _tgt_dir < 0:
		_tgt_dir = _pick_dir(here, heading, have_goal, goal_cell)
		_checked = false
		if _tgt_dir < 0:
			return [0.0, 1.0]

	var theta := _dir_angle(_tgt_dir)
	var rel := _wrap(heading - theta)
	var tgt_center := Vector3((here.x + DIRS[_tgt_dir].x) * CELL, org.y, (here.y + DIRS[_tgt_dir].y) * CELL)

	if not _checked:
		if absf(rel) > 0.2:
			return [-0.15 if off > 1.6 else 0.0, clampf(rel * 3.0, -1.0, 1.0)]   # 原地对正
		if front_m > 4.0:
			_checked = true
		else:
			_blocked[_bk(here, _tgt_dir)] = true
			_tgt_dir = -1
			return [0.0, 0.0]

	var to := Vector2(tgt_center.x - org.x, tgt_center.z - org.z)
	var rel_aim := _wrap(heading - atan2(to.x, to.y))
	var st := clampf(rel_aim * 2.6, -1.0, 1.0)
	var th := _speed_cap(front_m)
	if absf(rel_aim) > 0.5:
		th = minf(th, 0.25)
	elif absf(rel_aim) > 0.25:
		th = minf(th, 0.5)
	if front_m < 2.6 and absf(rel_aim) < 0.3:
		_blocked[_bk(here, _tgt_dir)] = true
		_tgt_dir = -1
		return [-0.3, 0.0]
	return [th, st]

## 在格心、车头基本对齐网格轴时，用 ±55° 斜射线 + 背射线先排除明显堵死的方向，省掉原地试探。
## 5 m 通道：墙在侧面时斜射线 ≈3.05 m，侧面开口时 ≥4.3 m。
func _infer_walls(c: Vector2i, heading: float, rays: Array, front_m: float, back_m: float, off: float) -> void:
	if off > 1.3:
		return
	var q := heading / (PI * 0.5)
	if absf(q - roundf(q)) > 0.13:
		return
	var f := ((int(roundf(q)) % 4) + 4) % 4
	var n := rays.size()
	var right_m := float(rays[0]) * float(spec.sensor_range)
	var left_m := float(rays[n - 1]) * float(spec.sensor_range)
	if front_m < 3.6:
		_blocked[_bk(c, f)] = true
	if right_m < 3.6:
		_blocked[_bk(c, (f + 3) % 4)] = true
	if left_m < 3.6:
		_blocked[_bk(c, (f + 1) % 4)] = true
	if back_m < 3.6:
		_blocked[_bk(c, (f + 2) % 4)] = true

func speed_small() -> bool:
	return absf(velocity.length()) < 4.0

## LRTA* 式：邻格访问次数 + 启发（到夺点的曼哈顿距离）+ 掉头惩罚
func _pick_dir(c: Vector2i, heading: float, have_goal: bool, goal_cell: Vector2i) -> int:
	var best := -1
	var best_cost := 1e9
	for d in 4:
		if _blocked.has(_bk(c, d)):
			continue
		var nc := c + DIRS[d]
		var cost := float(_visits.get(nc, 0.0)) * 1.0
		if have_goal:
			cost += 0.28 * float(absi(nc.x - goal_cell.x) + absi(nc.y - goal_cell.y))
		var turn := absf(_wrap(heading - _dir_angle(d)))
		cost += turn * 0.25
		if cost < best_cost:
			best_cost = cost
			best = d
	return best
