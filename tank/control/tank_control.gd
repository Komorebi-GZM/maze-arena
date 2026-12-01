class_name TankControl
extends RefCounted

## **作战逻辑缝**的协议层：动作是什么、非法动作怎么兜底。
##
## 四队各自实现自己的决策（子类覆盖 `TankAgent._decide()`，或直接由外部策略写
## `TankAgent.apply_external_action()`），但动作**必须**是这个五元组——
## 这是"能接进场地"与"能接进 RL"的公共前提。
##
## 想改战术不走这里；这里只负责把动作规整成合法范围，避免一条 NaN 让整个物理崩掉。

const DEFAULT_WEAPON := "ap"

static func action(throttle: float, steer: float, turret: float, fire: bool,
		weapon: String = DEFAULT_WEAPON) -> Dictionary:
	return {
		"throttle": clampf(throttle, -1.0, 1.0),
		"steer": clampf(steer, -1.0, 1.0),
		"turret": clampf(turret, -1.0, 1.0),
		"fire": fire,
		"weapon": weapon if WeaponTable.has(weapon) else DEFAULT_WEAPON,
	}

static func idle() -> Dictionary:
	return action(0.0, 0.0, 0.0, false)

## 把任意输入（含 RL 的数组、缺失键、NaN）规整成合法动作字典。
static func sanitize(raw) -> Dictionary:
	if raw is Dictionary:
		var d: Dictionary = raw
		return action(
			_to_float(d.get("throttle", 0.0)),
			_to_float(d.get("steer", 0.0)),
			_to_float(d.get("turret", 0.0)),
			bool(d.get("fire", false)),
			str(d.get("weapon", DEFAULT_WEAPON))
		)
	if raw is Array:
		var a: Array = raw
		return action(
			_to_float(a[0]) if a.size() > 0 else 0.0,
			_to_float(a[1]) if a.size() > 1 else 0.0,
			_to_float(a[2]) if a.size() > 2 else 0.0,
			_to_float(a[3]) > 0.5 if a.size() > 3 else false,
			str(a[4]) if a.size() > 4 else DEFAULT_WEAPON
		)
	return idle()

static func _to_float(v) -> float:
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return 0.0
	return f
