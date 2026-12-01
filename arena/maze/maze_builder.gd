class_name MazeBuilder
extends Node3D

const WALL_COLOR := Color(0.72, 0.72, 0.75)
const FLOOR_COLOR := Color(0.16, 0.17, 0.19)
const TEAM_COLORS: Array[Color] = [
	Color(0.82, 0.25, 0.25),
	Color(0.25, 0.45, 0.85),
	Color(0.28, 0.72, 0.36),
	Color(0.88, 0.75, 0.20),
]

var wall_body: StaticBody3D
var floor_body: StaticBody3D
var wall_multimesh: MultiMeshInstance3D
var floor_mesh: MeshInstance3D

func build(grid: MazeGrid, config: MazeConfig) -> void:
	var cfg := config.normalized()
	_clear()
	_build_walls(grid, cfg)
	_build_floor(grid, cfg)
	_build_pads(grid, cfg)

func wall_collider_count() -> int:
	return wall_body.get_child_count() if wall_body != null else 0

static func cell_to_world(cell: Vector2i, config: MazeConfig) -> Vector3:
	var cfg := config.normalized()
	var half_x := cfg.width * cfg.cell_size * 0.5
	var half_z := cfg.height * cfg.cell_size * 0.5
	return Vector3(
		(float(cell.x) + 0.5) * cfg.cell_size - half_x,
		0.0,
		(float(cell.y) + 0.5) * cfg.cell_size - half_z
	)

## 每个出生位的朝向：+Z 车头指向地图中心。
static func spawn_transforms(grid: MazeGrid, config: MazeConfig) -> Array[Transform3D]:
	var cfg := config.normalized()
	var out: Array[Transform3D] = []
	for cell in grid.spawn_cells:
		var pos := cell_to_world(cell, cfg)
		var dir := Vector3(-pos.x, 0.0, -pos.z)
		if dir.length_squared() < 0.0001:
			dir = Vector3.FORWARD
		dir = dir.normalized()
		var basis := Basis.looking_at(-dir, Vector3.UP)
		out.append(Transform3D(basis, pos))
	return out

func _clear() -> void:
	for child in get_children():
		remove_child(child)
		child.free()
	wall_body = null
	floor_body = null
	wall_multimesh = null
	floor_mesh = null

func _build_walls(grid: MazeGrid, cfg: MazeConfig) -> void:
	var walls := grid.wall_cells()
	var size := Vector3(cfg.cell_size, cfg.wall_height, cfg.cell_size)

	var box := BoxMesh.new()
	box.size = size
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = box
	mm.instance_count = walls.size()
	wall_multimesh = MultiMeshInstance3D.new()
	wall_multimesh.name = "WallsVisual"
	wall_multimesh.multimesh = mm
	wall_multimesh.material_override = _material(WALL_COLOR)
	add_child(wall_multimesh)

	wall_body = StaticBody3D.new()
	wall_body.name = "WallsCollision"
	wall_body.collision_layer = 1
	wall_body.collision_mask = 0
	add_child(wall_body)

	var shape := BoxShape3D.new()
	shape.size = size
	var y := cfg.wall_height * 0.5
	for i in walls.size():
		var cell: Vector2i = walls[i]
		var center := cell_to_world(cell, cfg) + Vector3(0.0, y, 0.0)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, center))
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = center
		wall_body.add_child(cs)

func _build_floor(grid: MazeGrid, cfg: MazeConfig) -> void:
	var span := Vector2(grid.width * cfg.cell_size, grid.height * cfg.cell_size)
	var plane := PlaneMesh.new()
	plane.size = span
	floor_mesh = MeshInstance3D.new()
	floor_mesh.name = "FloorVisual"
	floor_mesh.mesh = plane
	floor_mesh.material_override = _material(FLOOR_COLOR)
	add_child(floor_mesh)

	floor_body = StaticBody3D.new()
	floor_body.name = "FloorCollision"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var slab := BoxShape3D.new()
	slab.size = Vector3(span.x, 0.2, span.y)
	cs.shape = slab
	cs.position = Vector3(0.0, -0.1, 0.0)
	floor_body.add_child(cs)
	add_child(floor_body)

func _build_pads(grid: MazeGrid, cfg: MazeConfig) -> void:
	var slots: Array[Vector2i] = grid.spawn_cells
	if slots.size() < MazeGenerator.TEAMS * MazeGenerator.SLOTS_PER_TEAM:
		return
	var pad := PlaneMesh.new()
	pad.size = Vector2(cfg.base_size * cfg.cell_size, cfg.base_size * cfg.cell_size)
	for team in MazeGenerator.TEAMS:
		var centroid := Vector3.ZERO
		for s in MazeGenerator.SLOTS_PER_TEAM:
			centroid += cell_to_world(slots[team * MazeGenerator.SLOTS_PER_TEAM + s], cfg)
		centroid /= float(MazeGenerator.SLOTS_PER_TEAM)
		var inward := Vector3(-centroid.x, 0.0, -centroid.z)
		if inward.length_squared() > 0.0001:
			centroid += inward.normalized() * cfg.cell_size
		var node := MeshInstance3D.new()
		node.name = "BasePadTeam%d" % team
		node.mesh = pad
		node.material_override = _material(TEAM_COLORS[team % TEAM_COLORS.size()])
		node.position = Vector3(centroid.x, 0.02, centroid.z)
		add_child(node)

func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.9
	mat.metallic = 0.0
	return mat
