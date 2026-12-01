class_name TankLimits
extends RefCounted

## 公平性契约：**四队共用这一份数字**。改这里等于改比赛规则，必须记进 changelog 并重跑审计。
##
## 公平不是"大家一样强"，而是"没有免费的强"：
##   R1 每维分数有下限与上限     —— 不允许废掉某一维（避免极端到不可对战）
##   R2 三维之和有总预算         —— 拉满一维必须牺牲另外两维
##   R3 交换律                   —— 某一维超过高位线时，另外两维均值必须低于低位线
##   R4 硬上限                   —— 与裁判的场地硬限制对齐（速度/炮塔转速/口径/质量/感知）
##   R5 包围盒                   —— 必须能过部署校验（2.4–3.6 × 1.8–2.6 × 1.2–1.8）
##
## R2/R3 是"预算 + 交换"，R1 是"不许摆烂"；三者叠加后设计空间是一个凸多面体，
## 更新版本时只需保证默认 TankSpec 仍在里面。

const RULES_VERSION := 1

# —— R5 场地包围盒（与 docs/arena-entry-spec.md §1 完全一致）——
const ENVELOPE_MIN := Vector3(1.8, 1.2, 2.4)
const ENVELOPE_MAX := Vector3(2.6, 1.8, 3.6)
const GROUND_EPS := 0.05

# —— R1/R2 分数预算（0–100）——
const DIM_MIN := 10.0
const DIM_MAX := 50.0
const TOTAL_MAX := 115.0
# —— R3 交换律 ——
const EXCHANGE_HIGH := 42.0
const EXCHANGE_OTHER_MEAN := 30.0

# —— R4 硬上限 ——
const MAX_SPEED := 14.0            # = CombatRules.max_speed_cap
const MAX_TURRET_RATE := 60.0
const MAX_CALIBER := 122.0
const MIN_CALIBER := 30.0
const MIN_MASS := 20.0
const MAX_MASS := 70.0
const MIN_SENSOR_RANGE := 20.0
const MAX_SENSOR_RANGE := 80.0
const MIN_SENSOR_RAYS := 3
const MAX_SENSOR_RAYS := 17
const MIN_REFRESH_HZ := 5.0
const MAX_REFRESH_HZ := 60.0

# —— 审计带（中位数比值）——
const AUDIT_LOW := 0.65
const AUDIT_HIGH := 1.55
const AUDIT_MIN_SAMPLES := 4

const DIMS: Array[String] = ["firepower", "mobility", "protection"]

## 三维分数。锚点是"这个维度从多烂到多好"，不随版本变动时应保持稳定，否则历史录像不可比。
static func scores(spec: TankSpec) -> Dictionary:
	var fire := 100.0 * (
		0.30 * _n(spec.caliber_mm, 30.0, 130.0)
		+ 0.30 * _n(spec.damage, 25.0, 450.0)
		+ 0.25 * _n(spec.damage / maxf(spec.reload_sec, 0.1), 8.0, 220.0)
		+ 0.15 * _n(1.0 / maxf(spec.aim_time_sec, 0.1), 0.2, 2.6))
	var mob := 100.0 * (
		0.40 * _n(spec.max_speed, 3.0, 22.0)
		+ 0.20 * _n(spec.accel, 2.0, 22.0)
		+ 0.20 * _n(spec.turn_rate, 15.0, 170.0)
		+ 0.20 * _n(spec.turret_rate, 10.0, 100.0))
	var prot := 100.0 * (
		0.40 * _n(spec.hull_hp, 50.0, 170.0)
		+ 0.30 * _n(spec.front_mm, 15.0, 210.0)
		+ 0.18 * _n(spec.side_mm, 10.0, 130.0)
		+ 0.12 * _n(spec.rear_mm, 8.0, 110.0))
	return {
		"firepower": snappedf(fire, 0.1),
		"mobility": snappedf(mob, 0.1),
		"protection": snappedf(prot, 0.1),
	}

static func total_of(s: Dictionary) -> float:
	return snappedf(float(s["firepower"]) + float(s["mobility"]) + float(s["protection"]), 0.1)

## 违规清单。字符串前缀是稳定 key，测试与审计按前缀匹配。
static func violations(spec: TankSpec) -> Array[String]:
	var out: Array[String] = []

	# R5 包围盒
	var env := spec.layout().envelope
	var size := env.size
	if absf(env.position.y) > GROUND_EPS:
		out.append("包围盒: 车底离地 %.3f（要求 |y| ≤ %.2f）" % [env.position.y, GROUND_EPS])
	if size.x < ENVELOPE_MIN.x - 0.001 or size.x > ENVELOPE_MAX.x + 0.001:
		out.append("包围盒: 宽 %.2f 不在 %.1f–%.1f" % [size.x, ENVELOPE_MIN.x, ENVELOPE_MAX.x])
	if size.y < ENVELOPE_MIN.y - 0.001 or size.y > ENVELOPE_MAX.y + 0.001:
		out.append("包围盒: 高 %.2f 不在 %.1f–%.1f" % [size.y, ENVELOPE_MIN.y, ENVELOPE_MAX.y])
	if size.z < ENVELOPE_MIN.z - 0.001 or size.z > ENVELOPE_MAX.z + 0.001:
		out.append("包围盒: 长 %.2f 不在 %.1f–%.1f" % [size.z, ENVELOPE_MIN.z, ENVELOPE_MAX.z])

	# R4 硬上限
	if spec.max_speed > MAX_SPEED + 0.001:
		out.append("硬上限: 最高速 %.2f > %.1f" % [spec.max_speed, MAX_SPEED])
	if spec.max_speed <= 0.0 or spec.accel <= 0.0:
		out.append("硬上限: 最高速/加速度必须为正")
	if spec.turret_rate <= 0.0 or spec.turret_rate > MAX_TURRET_RATE + 0.001:
		out.append("硬上限: 炮塔转速 %.1f 不在 (0, %.1f]" % [spec.turret_rate, MAX_TURRET_RATE])
	if spec.caliber_mm < MIN_CALIBER or spec.caliber_mm > MAX_CALIBER:
		out.append("硬上限: 口径 %.0f 不在 %.0f–%.0f" % [spec.caliber_mm, MIN_CALIBER, MAX_CALIBER])
	if spec.mass_t < MIN_MASS or spec.mass_t > MAX_MASS:
		out.append("硬上限: 质量 %.0f t 不在 %.0f–%.0f" % [spec.mass_t, MIN_MASS, MAX_MASS])
	if spec.sensor_range < MIN_SENSOR_RANGE or spec.sensor_range > MAX_SENSOR_RANGE:
		out.append("硬上限: 感知距离 %.0f 不在 %.0f–%.0f" % [spec.sensor_range, MIN_SENSOR_RANGE, MAX_SENSOR_RANGE])
	if spec.sensor_rays < MIN_SENSOR_RAYS or spec.sensor_rays > MAX_SENSOR_RAYS:
		out.append("硬上限: 射线数 %d 不在 %d–%d" % [spec.sensor_rays, MIN_SENSOR_RAYS, MAX_SENSOR_RAYS])
	if spec.sensor_refresh_hz < MIN_REFRESH_HZ or spec.sensor_refresh_hz > MAX_REFRESH_HZ:
		out.append("硬上限: 感知频率 %.0f Hz 不在 %.0f–%.0f" % [spec.sensor_refresh_hz, MIN_REFRESH_HZ, MAX_REFRESH_HZ])
	if spec.reload_sec < 0.1 or spec.aim_time_sec < 0.1:
		out.append("硬上限: 装填/瞄准时间必须 ≥ 0.1 s")
	if spec.hull_hp <= 0.0:
		out.append("硬上限: 车体 HP 必须为正")
	if spec.track_width <= 0.0 or spec.track_height <= 0.0 or spec.barrel_radius <= 0.0:
		out.append("硬上限: 外形尺寸必须为正")

	# 武器必须是场地武器表里的 ID，且装填不得快于武器表冷却（否则等于自定射速）
	if not WeaponTable.has(spec.primary_weapon):
		out.append("武器: 主武器 %s 不在武器表 %s" % [spec.primary_weapon, str(WeaponTable.ids())])
	else:
		var floor_sec := WeaponTable.cooldown_of(spec.primary_weapon)
		if spec.reload_sec < floor_sec - 0.0001:
			out.append("武器: 装填 %.2f s 快于武器表冷却 %.2f s（自定射速无效）" % [spec.reload_sec, floor_sec])

	# R1/R2/R3 三维预算
	var s := scores(spec)
	for dim in DIMS:
		var v := float(s[dim])
		if v < DIM_MIN - 0.05:
			out.append("预算: %s 分数 %.1f < 下限 %.1f" % [dim, v, DIM_MIN])
		if v > DIM_MAX + 0.05:
			out.append("预算: %s 分数 %.1f > 上限 %.1f" % [dim, v, DIM_MAX])
	var total := total_of(s)
	if total > TOTAL_MAX + 0.05:
		out.append("预算: 总分 %.1f > %.1f" % [total, TOTAL_MAX])
	var top := ""
	var top_value := -1.0
	for dim in DIMS:
		var v := float(s[dim])
		if v > top_value:
			top_value = v
			top = dim
	if top_value > EXCHANGE_HIGH:
		var others: Array[float] = []
		for dim in DIMS:
			if dim != top:
				others.append(float(s[dim]))
		var mean := (others[0] + others[1]) * 0.5
		if mean > EXCHANGE_OTHER_MEAN:
			out.append("交换律: %s=%.1f 超过 %.0f，但另外两维均值 %.1f > %.0f" % [
				top, top_value, EXCHANGE_HIGH, mean, EXCHANGE_OTHER_MEAN])

	return out

## 车队审计：同一 role 内按中位数比值找掉队者/超标者（样本不足不判）。
## 返回每条越界记录；空数组 = 车队内部相对均衡。
static func audit(specs: Array) -> Array:
	var groups := {}
	for spec in specs:
		var s := spec as TankSpec
		if s == null:
			continue
		if not groups.has(s.role):
			groups[s.role] = []
		(groups[s.role] as Array).append(s)

	var out: Array = []
	for role in groups.keys():
		var members: Array = groups[role]
		if members.size() < AUDIT_MIN_SAMPLES:
			continue
		var medians := {}
		for dim in DIMS:
			var values: Array[float] = []
			for m in members:
				values.append(float((m as TankSpec).scores()[dim]))
			medians[dim] = _median(values)
		for m in members:
			var s := m as TankSpec
			var sc := s.scores()
			for dim in DIMS:
				var med := float(medians[dim])
				if med <= 0.01:
					continue
				var ratio: float = float(sc[dim]) / med
				if ratio < AUDIT_LOW or ratio > AUDIT_HIGH:
					out.append({
						"id": s.id, "role": role, "dim": dim,
						"score": float(sc[dim]), "median": snappedf(med, 0.1),
						"ratio": snappedf(ratio, 0.01),
						"flag": "低" if ratio < AUDIT_LOW else "高",
					})
	return out

static func _median(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var copy := values.duplicate()
	copy.sort()
	var n := copy.size()
	if n % 2 == 1:
		return copy[n / 2]
	return (copy[n / 2 - 1] + copy[n / 2]) * 0.5

static func _n(v: float, lo: float, hi: float) -> float:
	if hi <= lo:
		return 0.0
	return clampf((v - lo) / (hi - lo), 0.0, 1.0)
