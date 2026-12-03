extends TankAgent

## delta：高机动 + mg 速射。
## 导航：只用自身里程（obs.origin）+ 射线 + 夺点方位——把每条射线"穿过的格子"记成通行、
##       "命中的格子"记成墙（5 m 网格，与图对齐），在已知/未知混合的网格上 A* 到夺点；
##       不读场景树、不读 arena.grid。复活=新实例，所以记忆放静态变量，用出生点射线签名判断是否同一张图。
## 注意：文档把 bearing_sin>0 说成"右"，实测目标朝向 = heading + atan2(sin,cos)（与 steer>0 反号）。
## 战斗：炮塔与车体解耦。命中由裁判判定，空射无代价，所以一直按住 mg（武器表里 DPS 最高）；
##       看不见敌人但点不是我的时，炮塔盲指圈心扫射；圈内点未归我时车体慢转扫描。
## 学习策略（policy.json，PPO）：policy_weight 把策略的 转向/油门 混进规则输出（也可混炮塔与开火），
##       policy_weight=0 时与纯规则版完全一致。

const WEAPON := "mg"
const MEMORY_TICKS := 50
const CELL := 5.0
const FAN := deg_to_rad(55.0)
const REGION := 15           # A* 区域 ±15 格（覆盖 31×31 以内的图）
const DEBUG := false

## ≥ 0：混入强度。0 = 纯规则。
const POLICY_WEIGHT := 0.0
## 有敌人时是否也混入（False：只在无敌情时混）
const POLICY_IN_COMBAT := true

static var S_SEEN := {}      # Vector2i -> 1 通行 / -1 墙
static var S_PEN := {}       # Vector2i -> 额外代价（卡住过的格子）
static var S_SIG := ""

var _seen := S_SEEN
var _pen := S_PEN
var _policy := MLPPolicy.new()
var _sig_done := false
var _path: Array[Vector2i] = []
var _cursor := 0
var _plan_tick := -999
var _stuck := 0
var _reverse := 0
var _scan_side := 1.0
var _last_err := 0.0
var _turn_stall := 0
var _last_rel := 0.0
var _last_dist := 0.0
var _mem := 0
var _last_org := Vector3.ZERO
var _min_od := 999.0

func _after_build() -> void:
	_policy.load_json("res://teams/delta/policy.json")

func _wrap(a: float) -> float:
	return wrapf(a, -PI, PI)

func _gcell(p: Vector2) -> Vector2i:
	return Vector2i((p / CELL).round())

func _decide(obs: Dictionary) -> Dictionary:
	var h := _heuristic(obs)
	if POLICY_WEIGHT <= 0.0 or not _policy.ready:
		return h
	if not POLICY_IN_COMBAT and not (obs.get("contact", {}) as Dictionary).is_empty():
		return h
	var out := _policy.forward(observation_vector())
	if out.size() < 4:
		return h
	var w := POLICY_WEIGHT
	var has_contact := not (obs.get("contact", {}) as Dictionary).is_empty()
	var steer := float(h["steer"]) * (1.0 - w) + out[1] * w
	var throttle := float(h["throttle"]) * (1.0 - w) + out[0] * w
	var turret := float(h["turret"])
	if not has_contact:
		turret = turret * (1.0 - w) + out[2] * w
	var fire := bool(h["fire"]) or (out[3] > 0.0)
	return TankControl.action(throttle, steer, turret, fire, WEAPON)

func _heuristic(obs: Dictionary) -> Dictionary:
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
	var pos := Vector2(org.x, org.z)

	# 新实例第一帧：出生点射线读数当"地图签名"，相同图/出生点才沿用记忆
	if not _sig_done:
		_sig_done = true
		var sig := str(rays) + str(snappedf(org.x, 0.5)) + str(snappedf(org.z, 0.5))
		if sig != S_SIG:
			S_SEEN.clear()
			S_PEN.clear()
			S_SIG = sig
		_seen = S_SEEN
		_pen = S_PEN
	if org.distance_to(_last_org) > 6.0 and tick > 1:       # 瞬移（换图）
		_seen.clear()
		_pen.clear()
		_path.clear()
	_last_org = org

	# ---------- 炮塔 / 开火 ----------
	var has_enemy := not contact.is_empty()
	if has_enemy:
		_last_rel = atan2(float(contact["bearing_sin"]), float(contact["bearing_cos"]))
		_last_dist = float(contact["distance"])
		_mem = MEMORY_TICKS
	elif _mem > 0:
		_mem -= 1
	var fire := bool(combat.get("can_fire", true))         # 空射无代价：一直按住
	var have_obj := not zone.is_empty()
	var obj_not_mine := have_obj and int(zone.get("owner_team", -1)) != int(zone.get("my_team", -2))
	var turret_cmd := 0.0
	if has_enemy or _mem > 0:
		turret_cmd = clampf(_wrap(t_head - (heading + _last_rel)) * 6.0, -1.0, 1.0)
	elif obj_not_mine and float(zone.get("distance", 99.0)) < 70.0:
		var gr := atan2(float(zone.get("bearing_sin", 0.0)), float(zone.get("bearing_cos", 1.0)))
		var sweep := sin(float(tick) * 0.09) * 0.22
		turret_cmd = clampf(_wrap(t_head - (heading + gr + sweep)) * 6.0, -1.0, 1.0)
	else:
		turret_cmd = clampf(_wrap(t_head - heading) * 3.0, -1.0, 1.0)

	var inside := bool(zone.get("inside", false))
	var dist_obj := float(zone.get("distance", 0.0))
	var radius := float(zone.get("radius", 8.0))
	var goal_rel := 0.0
	var goal_cell := Vector2i.ZERO
	var goal_pos := Vector2.ZERO
	if have_obj:
		goal_rel = atan2(float(zone.get("bearing_sin", 0.0)), float(zone.get("bearing_cos", 1.0)))
		var ga := heading + goal_rel
		goal_pos = pos + Vector2(sin(ga), cos(ga)) * dist_obj
		goal_cell = _gcell(goal_pos)
		if DEBUG and tick % 200 == 0 and tick <= 1000:
			var pm := pos + Vector2(sin(heading - goal_rel), cos(heading - goal_rel)) * dist_obj
			var pp := pos + Vector2(sin(heading + goal_rel), cos(heading + goal_rel)) * dist_obj
			print("GOALSIGN t=%d minus=(%.1f,%.1f) plus=(%.1f,%.1f)" % [tick, pm.x, pm.y, pp.x, pp.y])
	var front_m := float(rays[n / 2]) * rng

	var throttle := 0.0
	var steer := 0.0
	if inside and dist_obj < radius * 0.45 and not has_enemy:
		throttle = 0.0                                       # 圈心：站定
		if obj_not_mine:
			steer = 0.45                                     # 点未归我：慢转扫描
	elif inside and has_enemy:
		throttle = 0.3 if front_m > 5.0 else -0.4            # 圈内交火：小幅横移
		steer = clampf(-_last_rel * 1.5, -1.0, 1.0) * 0.3
	elif inside:
		steer = clampf(-goal_rel * 2.0, -1.0, 1.0)           # 向圈心靠拢
		throttle = 0.5 if front_m > 4.0 else 0.0
	elif not have_obj:
		throttle = 0.4 if front_m > 6.0 else 0.0
		steer = 0.5
	else:
		var res := _drive_path(obs, rays, pos, heading, front_m, goal_pos, goal_cell, speed)
		throttle = res[0]
		steer = res[1]

	_min_od = minf(_min_od, dist_obj)
	if DEBUG and tick % 300 == 0 and tick <= 5400 and spec.id == "delta_a":
		var mn := Vector2i(9999, 9999)
		var mx := Vector2i(-9999, -9999)
		for c in _seen:
			mn = Vector2i(mini(mn.x, c.x), mini(mn.y, c.y))
			mx = Vector2i(maxi(mx.x, c.x), maxi(mx.y, c.y))
		print("BBOX %s %s" % [str(mn), str(mx)])
		print("DBG t=%d alive=%s hull=%.0f inside=%s en=%s p=(%.1f,%.1f) od=%.0f path=%d cur=%d seen=%d" % [tick, str(combat.get("alive")), float(combat.get("hull", 0.0)), str(inside), str(has_enemy), pos.x, pos.y, dist_obj, _path.size(), _cursor, _seen.size()])
	return TankControl.action(throttle, steer, turret_cmd, fire, WEAPON)

## ---------- 建图 + A* + 路径跟随 ----------

func _observe(pos: Vector2, heading: float, rays: Array, back: float) -> void:
	_seen[_gcell(pos)] = 1
	var n := rays.size()
	for i in n + 1:
		var angle := heading + PI if i == n else heading + lerpf(-FAN, FAN, float(i) / float(n - 1))
		var d := Vector2(sin(angle), cos(angle))
		var frac := back if i == n else float(rays[i])
		var length := frac * float(spec.sensor_range)
		var dist := 1.5
		while dist < length - 0.16:
			_seen[_gcell(pos + d * dist)] = 1
			dist += 1.5
		if frac < 0.999:
			var hit := _gcell(pos + d * (length + 0.15))
			if int(_seen.get(hit, 0)) != 1:
				_seen[hit] = -1

func _plan(pos: Vector2, goal_cell: Vector2i) -> void:
	var start := _gcell(pos)
	var g := AStarGrid2D.new()
	g.region = Rect2i(-REGION, -REGION, REGION * 2 + 1, REGION * 2 + 1)
	g.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	g.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	g.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	g.update()
	g.fill_weight_scale_region(g.region, 2.5)               # 未知格：可走但更贵
	for c in _seen:
		if not g.region.has_point(c):
			continue
		if int(_seen[c]) == 1:
			g.set_point_weight_scale(c, 1.0 + float(_pen.get(c, 0.0)))
		else:
			g.set_point_solid(c)
	for c in _pen:
		if g.region.has_point(c) and not _seen.has(c):
			g.set_point_weight_scale(c, 2.5 + float(_pen[c]))
	if not g.region.has_point(start) or not g.region.has_point(goal_cell):
		_path.clear()
		return
	g.set_point_solid(start, false)
	_path = g.get_id_path(start, goal_cell, true)
	_cursor = 1 if _path.size() > 1 else 0               # 起点格心不当航点，直接朝下一格走

func _dump(pos: Vector2, goal_cell: Vector2i) -> void:
	var me := _gcell(pos)
	var rows := PackedStringArray()
	for z in range(14, -15, -1):
		var line := ""
		for x in range(-14, 15):
			var c := Vector2i(x, z)
			var ch := "?"
			if _seen.has(c):
				ch = "." if int(_seen[c]) == 1 else "#"
			if _path.has(c):
				ch = "*"
			if c == goal_cell:
				ch = "G"
			if c == me:
				ch = "T"
			line += ch
		rows.append(line)
	print("MAP t=%d\n%s" % [tick, "\n".join(rows)])

func _drive_path(obs: Dictionary, rays: Array, pos: Vector2, heading: float, front_m: float,
		goal_pos: Vector2, goal_cell: Vector2i, speed: float) -> Array:
	if DEBUG and tick == 900:
		_dump(pos, goal_cell)
	if tick % 4 == 1:
		_observe(pos, heading, rays, float(obs.get("back_ray", 1.0)))
	var advanced := false
	while _reverse == 0 and _cursor < _path.size():
		var wp := Vector2(_path[_cursor]) * CELL
		var reach := 0.9
		# 前方一段是直线时提前换点，少减速
		if _cursor + 1 < _path.size() and _cursor > 0 \
				and (_path[_cursor] - _path[_cursor - 1]) == (_path[_cursor + 1] - _path[_cursor]):
			reach = 2.4
		if pos.distance_to(wp) < reach:
			_cursor += 1
			advanced = true
		else:
			break
	if _reverse == 0:
		var need := _path.is_empty() or _cursor >= _path.size() or tick - _plan_tick > 60
		if not need and tick - _plan_tick > 6:
			if advanced:
				need = true
			else:
				for k in range(_cursor, mini(_cursor + 6, _path.size())):      # 新发现的墙压在路上才重规划
					if int(_seen.get(_path[k], 0)) == -1:
						need = true
						break
		if need and (tick - _plan_tick > 6 or _path.is_empty()):
			_plan(pos, goal_cell)
			_plan_tick = tick
	if _cursor >= _path.size():
		return [0.0, _scan_side]                            # 没路：原地转着看
	var wp2 := Vector2(_path[_cursor]) * CELL
	var off := wp2 - pos
	var err := _wrap(heading - atan2(off.x, off.y))
	var steer := clampf(2.5 * err, -1.0, 1.0)
	var accel := float(spec.accel)
	var vmax := float(spec.max_speed)
	var speed_goal := minf(vmax, sqrt(2.0 * accel * maxf(front_m - 1.6, 0.0)))
	var aligned := clampf(1.0 - absf(err) / 0.85, 0.0, 1.0)
	var throttle := speed_goal / vmax * aligned
	# 拐角前按剩余距离刹车
	if _cursor + 1 < _path.size():
		var turning := (_path[_cursor] - (_path[_cursor - 1] if _cursor > 0 else _gcell(pos))) != (_path[_cursor + 1] - _path[_cursor])
		if turning:
			throttle = minf(throttle, sqrt(2.0 * accel * 0.9 * maxf(off.length() - 0.5, 0.0)) / vmax + 0.12)

	# 卡死：①正对航点却不动 ②全舵转向却转不动（贴墙）
	if absf(err) < 0.4 and absf(speed) < 0.5 and off.length() > 0.9:
		_stuck += 1
	else:
		_stuck = maxi(_stuck - 1, 0)
	if tick % 30 == 0:                                   # 每 0.5 s 看一次对正有没有进展
		if absf(err) > 0.6 and absf(speed) < 0.9 and absf(err) > _last_err - 0.2:
			_turn_stall += 1
		else:
			_turn_stall = 0
		_last_err = absf(err)
	if front_m > 2.8 and absf(err) > 0.4:
		throttle = maxf(throttle, 0.15)                      # 边走边转，别原地死等
	if _stuck > 26:
		_stuck = 0
		var bc := _path[_cursor]
		_pen[bc] = float(_pen.get(bc, 0.0)) + 3.0
		_reverse = 28
		_scan_side = -_scan_side
	elif _turn_stall >= 1:
		_turn_stall = 0
		_reverse = 30
		_scan_side = signf(steer)                              # 倒车同时继续朝目标方向转，腾出转弯空间
	if _reverse > 0:
		_reverse -= 1
		throttle = -0.5 if float(obs.get("back_ray", 0.0)) * float(spec.sensor_range) > 1.9 else 0.0
		steer = _scan_side * 0.85
		if _reverse == 0:
			_plan_tick = -999
	if DEBUG and tick % 25 == 0 and tick >= 600 and tick <= 1100:
		print("WP t=%d pos=(%.1f,%.1f) wp=%s cur=%d err=%.2f front=%.1f thr=%.2f st=%.2f stuck=%d rev=%d spd=%.1f" % [tick, pos.x, pos.y, str(_path[_cursor]), _cursor, err, front_m, throttle, steer, _stuck, _reverse, speed])
	return [clampf(throttle, -1.0, 1.0), steer]
