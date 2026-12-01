class_name MazeBuilder
extends Node3D

const WALL_COLOR := Color(0.62, 0.63, 0.67)
const FLOOR_COLOR := Color(0.45, 0.46, 0.48)
## 四队色：军事废土取向，压低明度、提高饱和度，保证斜俯视下能分辨（OpenRA 的阵营色纪律）
const TEAM_COLORS: Array[Color] = [
	Color(0.52, 0.10, 0.09),
	Color(0.10, 0.22, 0.52),
	Color(0.26, 0.36, 0.12),
	Color(0.60, 0.47, 0.10),
]
const TRIM_HEIGHT := 0.18

var wall_body: StaticBody3D
var floor_body: StaticBody3D
var wall_multimesh: MultiMeshInstance3D
var floor_mesh: MeshInstance3D
var trim_multimesh: MultiMeshInstance3D
var pads: MultiMeshInstance3D
var pad_frames: MultiMeshInstance3D
## 基地色块中心：MultiMesh 数据在 headless 下不可回读，这里留一份纯数据副本供断言/调试
var pad_centers: Array[Vector3] = []
var aprons: MultiMeshInstance3D

var _materials: ArenaMaterials

func build(grid: MazeGrid, config: MazeConfig, materials: ArenaMaterials = null) -> void:
	var cfg := config.normalized()
	_clear()
	_materials = materials if materials != null else ArenaMaterials.build()
	_build_walls(grid, cfg)
	_build_floor(grid, cfg)
	_build_trim(grid, cfg)
	_build_aprons(grid, cfg)
	_build_pads(grid, cfg)

func wall_collider_count() -> int:
	return wall_body.get_child_count() if wall_body != null else 0

static func cell_to_world(cell: Vector2i, config: MazeConfig) -> Vector3:
	return _world_of(cell, config.normalized())

static func _world_of(cell: Vector2i, cfg: MazeConfig) -> Vector3:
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
		var pos := _world_of(cell, cfg)
		var dir := Vector3(-pos.x, 0.0, -pos.z)
		if dir.length_squared() < 0.0001:
			dir = Vector3.FORWARD
		dir = dir.normalized()
		out.append(Transform3D(Basis.looking_at(-dir, Vector3.UP), pos))
	return out

func _clear() -> void:
	for child in get_children():
		remove_child(child)
		child.free()
	wall_body = null
	floor_body = null
	wall_multimesh = null
	floor_mesh = null
	trim_multimesh = null
	aprons = null
	pads = null
	pad_frames = null
	pad_centers.clear()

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
	wall_multimesh.material_override = _materials.wall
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
		var center := _world_of(walls[i], cfg) + Vector3(0.0, y, 0.0)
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
	floor_mesh.material_override = _materials.floor_mat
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

## 墙顶金属压条：纯视觉，不带任何碰撞（物理契约不变），仍是一个 draw call。
func _build_trim(grid: MazeGrid, cfg: MazeConfig) -> void:
	var walls := grid.wall_cells()
	var cap := BoxMesh.new()
	cap.size = Vector3(cfg.cell_size * 0.98, TRIM_HEIGHT, cfg.cell_size * 0.98)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = cap
	mm.instance_count = walls.size()
	trim_multimesh = MultiMeshInstance3D.new()
	trim_multimesh.name = "WallTrim"
	trim_multimesh.multimesh = mm
	trim_multimesh.material_override = _materials.trim
	add_child(trim_multimesh)
	var y := cfg.wall_height + TRIM_HEIGHT * 0.5
	for i in walls.size():
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, _world_of(walls[i], cfg) + Vector3(0.0, y, 0.0)))

## 混凝土裙板：基地与中央广场铺一块浅色混凝土地坪，把“土场地 + 硬化区”的层次做出来。纯视觉，无碰撞。
func _build_aprons(grid: MazeGrid, cfg: MazeConfig) -> void:
	var rects: Array[Rect2i] = grid.base_rects.duplicate()
	if grid.plaza_rect.size.x > 0:
		rects.append(grid.plaza_rect)
	if rects.is_empty():
		return
	var unit := PlaneMesh.new()
	unit.size = Vector2.ONE
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = unit
	mm.instance_count = rects.size()
	aprons = MultiMeshInstance3D.new()
	aprons.name = "Aprons"
	aprons.multimesh = mm
	aprons.material_override = _materials.apron
	add_child(aprons)
	for i in rects.size():
		var rect := rects[i]
		var center := _world_of(rect.position, cfg) + Vector3((rect.size.x - 1) * cfg.cell_size * 0.5, 0.0, (rect.size.y - 1) * cfg.cell_size * 0.5)
		var span := Vector2(rect.size.x, rect.size.y) * cfg.cell_size
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3(span.x, 1.0, span.y)), Vector3(center.x, 0.012, center.z)))

## 基地色块 + 边框：每队一块贴地标记 + 一圈队色描边；无碰撞，不占通道。
func _build_pads(grid: MazeGrid, cfg: MazeConfig) -> void:
	var count := mini(grid.base_rects.size(), MazeGenerator.TEAMS)
	if count == 0:
		return
	var b := grid.base_rects[0].size.x
	var pad_span := float(b) * cfg.cell_size
	var centers: Array[Vector3] = []
	for t in count:
		var rect: Rect2i = grid.base_rects[t]
		var first := _world_of(rect.position, cfg)
		var offset := (float(rect.size.x) - 1.0) * cfg.cell_size * 0.5
		centers.append(Vector3(first.x + offset, 0.0, first.z + offset))
	pad_centers = centers.duplicate()

	var plane := PlaneMesh.new()
	plane.size = Vector2(pad_span, pad_span)
	var fill_mm := MultiMesh.new()
	fill_mm.transform_format = MultiMesh.TRANSFORM_3D
	fill_mm.use_colors = true
	fill_mm.mesh = plane
	fill_mm.instance_count = count
	pads = MultiMeshInstance3D.new()
	pads.name = "BasePads"
	pads.multimesh = fill_mm
	# 色块是“油漆”：压到与地面同量级，避免正对太阳过曝成粉彩
	pads.material_override = _vertex_color_material(Color(0.5, 0.5, 0.5, 1.0), 0.95, false)
	add_child(pads)

	var edge := 0.34
	var bar := BoxMesh.new()
	bar.size = Vector3.ONE
	var frame_mm := MultiMesh.new()
	frame_mm.transform_format = MultiMesh.TRANSFORM_3D
	frame_mm.use_colors = true
	frame_mm.mesh = bar
	frame_mm.instance_count = count * 4
	pad_frames = MultiMeshInstance3D.new()
	pad_frames.name = "BaseFrames"
	pad_frames.multimesh = frame_mm
	pad_frames.material_override = _vertex_color_material(Color(1.0, 1.0, 1.0, 1), 0.45, true, true)
	add_child(pad_frames)

	var half := pad_span * 0.5 - edge * 0.5
	var bar_y := 0.05
	var idx := 0
	for t in count:
		var c := centers[t]
		var color := TEAM_COLORS[t % TEAM_COLORS.size()]
		fill_mm.set_instance_color(t, color)
		fill_mm.set_instance_transform(t, Transform3D(Basis.IDENTITY, Vector3(c.x, 0.02, c.z)))
		var bars := [
			[Vector3(c.x, bar_y, c.z - half), Vector3(pad_span, 0.09, edge)],
			[Vector3(c.x, bar_y, c.z + half), Vector3(pad_span, 0.09, edge)],
			[Vector3(c.x - half, bar_y, c.z), Vector3(edge, 0.09, pad_span - edge * 2.0)],
			[Vector3(c.x + half, bar_y, c.z), Vector3(edge, 0.09, pad_span - edge * 2.0)],
		]
		for spec in bars:
			var basis := Basis.IDENTITY.scaled(spec[1])
			frame_mm.set_instance_transform(idx, Transform3D(basis, spec[0]))
			frame_mm.set_instance_color(idx, color)
			idx += 1

func _vertex_color_material(color: Color, rough: float, additive: bool, unshaded := false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.vertex_color_use_as_albedo = true
	mat.roughness = rough
	mat.metallic = 0.0
	if unshaded:
		# 边框做成“漆线”：不受光照影响，斜俯视下也能读清队伍归属
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if additive and color.a < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat
