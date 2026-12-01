class_name GridOverlay
extends MeshInstance3D

func build(grid: MazeGrid, config: MazeConfig) -> void:
	var cfg := config.normalized()
	var half_x := cfg.width * cfg.cell_size * 0.5
	var half_z := cfg.height * cfg.cell_size * 0.5
	var verts := PackedVector3Array()
	for x in grid.width + 1:
		var px := x * cfg.cell_size - half_x
		verts.append(Vector3(px, 0.03, -half_z))
		verts.append(Vector3(px, 0.03, half_z))
	for y in grid.height + 1:
		var pz := y * cfg.cell_size - half_z
		verts.append(Vector3(-half_x, 0.03, pz))
		verts.append(Vector3(half_x, 0.03, pz))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	var arr_mesh := ArrayMesh.new()
	arr_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	mesh = arr_mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 1.0, 1.0, 0.16)
	material_override = mat
