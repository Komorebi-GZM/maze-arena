class_name WeaponTable
extends RefCounted

## 场地统一武器表：坦克只能上报 ID，不能自报伤害。

const WEAPONS := {
	"ap": {"damage": 42.0, "cooldown": 1.8},
	"heat": {"damage": 65.0, "cooldown": 3.4},
	"mg": {"damage": 7.0, "cooldown": 0.18},
}

static func has(id: String) -> bool:
	return WEAPONS.has(id)

static func damage_of(id: String) -> float:
	return float(WEAPONS[id]["damage"]) if WEAPONS.has(id) else 0.0

static func cooldown_of(id: String) -> float:
	return float(WEAPONS[id]["cooldown"]) if WEAPONS.has(id) else 0.0

static func ids() -> Array:
	return WEAPONS.keys()
