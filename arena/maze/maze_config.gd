class_name MazeConfig
extends Resource

const MIN_DIM := 5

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
	n.width = _odd_at_least(width, MIN_DIM)
	n.height = _odd_at_least(height, MIN_DIM)
	n.cell_size = maxf(cell_size, 1.0)
	n.wall_height = maxf(wall_height, 0.5)
	n.seed_value = seed_value
	n.braid_ratio = clampf(braid_ratio, 0.0, 1.0)
	n.base_size = maxi(base_size, 1)
	n.plaza_size = maxi(plaza_size, 1)
	n.units_per_team = clampi(units_per_team, 0, 3)
	return n

static func _odd_at_least(value: int, minimum: int) -> int:
	var v := maxi(value, minimum)
	if v % 2 == 0:
		v += 1
	return v
