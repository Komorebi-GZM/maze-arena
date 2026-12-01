class_name TankSpec
extends Resource

## 坦克基础参数骨架。**只放数字，不放行为**。
##
## 设计目标（见 docs/tank-skeleton.md）：
##   1. 四队在同一张参数表上调参，没有隐藏字段；
##   2. 两个可调算法各自只读自己那段：`作战逻辑` 读火力/机动/感知，
##      `模型构建` 读外形段（hull_size/turret_size/barrel_*/track_*）；
##   3. 参数是纯数据，能被 RL 侧直接序列化，也能被裁判/审计读取。
##
## 哪些参数"今天就被强制执行"、哪些只是"声明/留给下一层"，见 docs/tank-skeleton.md §4。

const SCHEMA := 1

@export_group("身份")
@export var id := "tank"
@export var display_name := "未命名坦克"
@export var team := 0
## 公平审计的分组键（light / medium / heavy / custom）
@export var role := "medium"
## 主武器：只能从场地武器表里选（WeaponTable.ids()）
@export var primary_weapon := "ap"

@export_group("火力")
@export_range(30.0, 130.0, 1.0) var caliber_mm := 75.0
## 装填时间：不得低于武器表冷却（裁判执行的是武器表）
@export var reload_sec := 2.4
@export var aim_time_sec := 1.6
@export var damage := 120.0
@export var penetration_mm := 110.0
## 归一化角（度）：入射角先减它再算等效厚度
@export var normalization_deg := 5.0
## 跳弹角（度）：超过即跳弹
@export var ricochet_deg := 70.0

@export_group("机动")
@export var max_speed := 12.0
@export var accel := 5.5
@export var turn_rate := 55.0
## 炮塔转速（度/秒）——与车体朝向解耦
@export var turret_rate := 35.0
@export var mass_t := 45.0

@export_group("防护")
@export var hull_hp := 100.0
@export var front_mm := 90.0
@export var side_mm := 45.0
@export var rear_mm := 30.0
@export var turret_mm := 70.0

@export_group("感知")
## 射线探测距离：卡在通道尺度上，过短等于瞎、过长等于透视
@export var sensor_range := 60.0
## 前向扇形射线数（奇数，含正中一条）
@export var sensor_rays := 9
@export var sensor_refresh_hz := 20.0

@export_group("外形（模型构建输入）")
@export var hull_size := Vector3(2.4, 0.65, 2.6)
@export var turret_size := Vector3(1.5, 0.55, 1.6)
@export var barrel_length := 0.9
@export var barrel_radius := 0.08
@export var track_width := 0.45
@export var track_height := 0.5

func layout() -> TankLayout:
	return TankLayout.compute(self)

## 三维公平分数（0–100），由 TankLimits 的归一化锚点算出来。
func scores() -> Dictionary:
	return TankLimits.scores(self)

## 违规清单（空 = 合规）。这是"能不能参赛"的唯一判据。
func violations() -> Array[String]:
	return TankLimits.violations(self)

func is_legal() -> bool:
	return violations().is_empty()

## 裁判今天会采信的部分：主武器 ID 与自限最高速。
## 其它字段（装甲厚度/伤害/穿深）目前只用于建模与后续装甲模型，裁判暂不读——
## 这条边界写在 docs/tank-skeleton.md §4，避免有人以为改这里就能改伤害。
func referee_loadout() -> Dictionary:
	return {
		"weapon": primary_weapon,
		"self_max_speed": max_speed,
	}

## 纯数据导出：Vector3 转成 [x,y,z]，保证 `JSON.stringify(to_dict())` 可用（RL/配置交换要用）。
func to_dict() -> Dictionary:
	var out := {"schema": SCHEMA}
	for prop in get_property_list():
		var name := str(prop["name"])
		if not (int(prop["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		if name.begins_with("_"):
			continue
		var value = get(name)
		if value is Vector3:
			var v: Vector3 = value
			out[name] = [v.x, v.y, v.z]
		else:
			out[name] = value
	return out

func from_dict(d: Dictionary) -> void:
	for key in d.keys():
		var name := str(key)
		if not d.has(name) or not _has_property(name):
			continue
		var value = d[name]
		var current = get(name)
		if current is Vector3 and value is Array and (value as Array).size() == 3:
			var a: Array = value
			set(name, Vector3(float(a[0]), float(a[1]), float(a[2])))
		else:
			set(name, value)

func _has_property(name: String) -> bool:
	for prop in get_property_list():
		if str(prop["name"]) == name:
			return true
	return false

func clone() -> TankSpec:
	var c := TankSpec.new()
	c.from_dict(to_dict())
	return c
