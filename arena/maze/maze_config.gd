class_name MazeConfig
extends Resource

const MIN_DIM := 9
const MIN_BASE_SIZE := 3

@export var width: int = 25
@export var height: int = 25
@export var cell_size: float = 5.0
@export var wall_height: float = 4.0
@export var seed_value: int = 0
@export var braid_ratio: float = 0.30
@export var base_size: int = 3
@export var plaza_size: int = 5
@export var units_per_team: int = 1

func normalized() -> MazeConfig:
	var n := MazeConfig.new()
	# 场地只支持正方形：四重旋转必须绕真正的中心，非方形会静默产出错位地图。
	var side := _odd_at_least(maxi(width, height), MIN_DIM)
	n.width = side
	n.height = side
	n.cell_size = maxf(cell_size, 1.0)
	n.wall_height = maxf(wall_height, 0.5)
	n.seed_value = seed_value
	n.braid_ratio = clampf(braid_ratio, 0.0, 1.0)
	var max_base := maxi(MIN_BASE_SIZE, (side - 3) / 2)
	var b := clampi(base_size, MIN_BASE_SIZE, max_base)
	if b % 2 == 0:
		b = mini(b + 1, max_base)
		if b % 2 == 0:
			b -= 1
	n.base_size = maxi(b, MIN_BASE_SIZE)
	n.plaza_size = maxi(plaza_size, 1)
	n.units_per_team = clampi(units_per_team, 1, 3)
	return n

static func _odd_at_least(value: int, minimum: int) -> int:
	var v := maxi(value, minimum)
	if v % 2 == 0:
		v += 1
	return v
