class_name TankModelBuilder
extends RefCounted

## 模型构建缝：把 `TankLayout` 的纯数据装配成可部署的节点树（网格 + 碰撞 + 炮口 + 部位声明）。
##
## 边界很清楚：
##   想改"车长什么样、怎么装配"→ 改这个文件或 `TankLayout`；
##   想改"车怎么打"→ 改 `tank/control/`，不要动这里；
##   想改"车有多强"→ 改 `TankSpec` 的数字，别在装配里偷偷加属性。
##
## 输出是可断言的：装配完的 `DeploymentValidator.local_aabb()` 必须与 `layout.envelope` 完全一致。

const NODE_HULL := "Hull"
const NODE_HULL_SHAPE := "HullShape"
const NODE_TURRET := "TurretPivot"
const NODE_TURRET_MESH := "TurretMesh"
const NODE_TURRET_SHAPE := "TurretShape"
const NODE_BARREL := "Barrel"
const NODE_TRACK_LEFT := "TrackL"
const NODE_TRACK_RIGHT := "TrackR"
const NODE_MUZZLE := "Muzzle"

## 装配结果：控制层只认这几个句柄，不认具体网格结构
## {"layout", "turret_pivot", "muzzle", "tracks": Array[Node3D], "colliders": Array[CollisionShape3D]}
static func attach(root: Node3D, spec: TankSpec, team_color: Color = Color(0.72, 0.74, 0.78)) -> Dictionary:
	var layout := TankLayout.compute(spec)
	_clear_generated(root)

	var hull_color := team_color
	var turret_color := team_color.lightened(0.06)
	var track_color := Color(0.14, 0.15, 0.17)

	# —— 网格 ——
	var hull_mesh := _mesh_node(NODE_HULL, layout.hull.size, hull_color, 0.55)
	hull_mesh.position = layout.hull.get_center()
	root.add_child(hull_mesh)

	var turret_pivot := Node3D.new()
	turret_pivot.name = NODE_TURRET
	turret_pivot.position = Vector3(0.0, layout.turret.position.y, 0.0)
	root.add_child(turret_pivot)

	var turret_mesh := _mesh_node(NODE_TURRET_MESH, layout.turret.size, turret_color, 0.45)
	turret_mesh.position = layout.turret.get_center() - turret_pivot.position
	turret_pivot.add_child(turret_mesh)

	var barrel_mesh := _mesh_node(NODE_BARREL,
		Vector3(layout.barrel.size.x, layout.barrel.size.y, layout.barrel.size.z),
		Color(0.20, 0.21, 0.23), 0.35)
	barrel_mesh.position = layout.barrel.get_center() - turret_pivot.position
	turret_pivot.add_child(barrel_mesh)

	var muzzle := Marker3D.new()
	muzzle.name = NODE_MUZZLE
	muzzle.position = layout.muzzle_local() - turret_pivot.position
	turret_pivot.add_child(muzzle)

	# —— 履带 ——
	var track_l := _mesh_node(NODE_TRACK_LEFT, layout.track_left.size, track_color, 0.85)
	track_l.position = layout.track_left.get_center()
	root.add_child(track_l)
	var track_r := _mesh_node(NODE_TRACK_RIGHT, layout.track_right.size, track_color, 0.85)
	track_r.position = layout.track_right.get_center()
	root.add_child(track_r)

	# —— 碰撞：必须覆盖炮塔高度，否则射线从车体上方"擦过去"，炮塔永远打不中 ——
	var colliders: Array[CollisionShape3D] = []
	colliders.append(_collider(NODE_HULL_SHAPE, layout.hull))
	colliders.append(_collider(NODE_TURRET_SHAPE, layout.turret))
	colliders.append(_collider("TrackLShape", layout.track_left))
	colliders.append(_collider("TrackRShape", layout.track_right))
	for c in colliders:
		root.add_child(c)

	# 部位声明交给裁判（用 meta，避免依赖根节点必须声明该属性）
	root.set_meta("combat_parts", layout.combat_parts())

	return {
		"layout": layout,
		"turret_pivot": turret_pivot,
		"muzzle": muzzle,
		"tracks": [track_l, track_r] as Array[Node3D],
		"colliders": colliders,
	}

## 供测试/工具用的独立车体（根节点类型符合场地要求：CharacterBody3D）
static func build_standalone(spec: TankSpec, team_color: Color = Color(0.72, 0.74, 0.78)) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	body.name = "Tank"
	body.collision_layer = 2          # 只占"部队"层
	body.collision_mask = 1 | 2       # 撞墙 + 车车碰撞
	attach(body, spec, team_color)
	return body

static func _clear_generated(root: Node3D) -> void:
	for child in root.get_children():
		if child.name in [NODE_HULL, NODE_TURRET, NODE_TRACK_LEFT, NODE_TRACK_RIGHT,
				NODE_HULL_SHAPE, NODE_TURRET_SHAPE, "TrackLShape", "TrackRShape"]:
			root.remove_child(child)
			child.queue_free()

static func _mesh_node(node_name: String, size: Vector3, color: Color, metallic: float) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = clampf(0.85 - metallic * 0.4, 0.2, 1.0)
	mesh.material = mat
	var node := MeshInstance3D.new()
	node.name = node_name
	node.mesh = mesh
	return node

static func _collider(node_name: String, box: AABB) -> CollisionShape3D:
	var shape := BoxShape3D.new()
	shape.size = box.size
	var cs := CollisionShape3D.new()
	cs.name = node_name
	cs.shape = shape
	cs.position = box.get_center()
	return cs
