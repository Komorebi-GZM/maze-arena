class_name TankModelBuilder
extends RefCounted

## 模型构建缝：把 `TankLayout` 的纯数据装配成可部署的节点树（网格 + 碰撞 + 炮口 + 部位声明）。
##
## 边界很清楚：
##   想改"车长什么样、怎么装配"→ 改这个文件或 `TankLayout`；
##   想改"车怎么打"→ 改 `tank/control/`，不要动这里；
##   想改"车有多强"→ 改 `TankSpec` 的数字，别在装配里偷偷加属性。
##
## 一条硬规则：**所有装饰几何必须落在布局盒内**。
## 部署校验把"所有 MeshInstance3D 的并集"当包围盒，越界就是超限。
## 所以这里不给车体加装甲板/天线/储物箱——想加，先改 `TankLayout` 把位置算出来。
## 断言 `local_aabb == layout.envelope` 就是这条规则的守卫。

const NODE_HULL := "Hull"
const NODE_HULL_PLATE := "HullPlate"
const NODE_HULL_SHAPE := "HullShape"
const NODE_TURRET := "TurretPivot"
const NODE_TURRET_MESH := "TurretMesh"
const NODE_TURRET_COLLAR := "TurretCollar"
const NODE_TURRET_CUPOLA := "TurretCupola"
const NODE_TURRET_SHAPE := "TurretShape"
const NODE_BARREL := "Barrel"
const NODE_TRACK_LEFT := "TrackL"
const NODE_TRACK_RIGHT := "TrackR"
const NODE_MUZZLE := "Muzzle"
const WHEELS_PER_TRACK := 4

const METAL_DIR := "res://assets/materials/metal_plate"
const PLATE_HEIGHT := 0.055

## 装配结果：控制层只认这几个句柄，不认具体网格结构
## {"layout", "turret_pivot", "muzzle", "tracks": Array[Node3D], "colliders": Array[CollisionShape3D]}
static func attach(root: Node3D, spec: TankSpec, team_color: Color = Color(0.72, 0.74, 0.78)) -> Dictionary:
	var layout := TankLayout.compute(spec)
	_clear_generated(root)

	var hull_color := team_color
	var turret_color := team_color.lightened(0.05)
	var track_color := Color(0.20, 0.21, 0.23)

	# —— 车体：底板压到包围盒边界（x/z），主体内收一圈，读得出"有裙板" ——
	var hull_plate := _mesh_node(NODE_HULL_PLATE,
		Vector3(layout.hull.size.x, PLATE_HEIGHT, layout.hull.size.z), hull_color.darkened(0.22))
	hull_plate.position = Vector3(0.0, layout.hull.position.y + PLATE_HEIGHT * 0.5, layout.hull.get_center().z)
	root.add_child(hull_plate)

	var hull_body := _mesh_node(NODE_HULL,
		Vector3(layout.hull.size.x * 0.93, layout.hull.size.y, layout.hull.size.z * 0.95), hull_color)
	hull_body.position = layout.hull.get_center() + Vector3(0.0, PLATE_HEIGHT * 0.0, 0.0)
	hull_body.position.y = layout.hull.position.y + layout.hull.size.y * 0.5
	root.add_child(hull_body)

	# —— 炮塔：座圈（占满 x/z）+ 塔身内收 + 指挥塔（占满 y 顶）——
	var turret_pivot := Node3D.new()
	turret_pivot.name = NODE_TURRET
	turret_pivot.position = Vector3(0.0, layout.turret.position.y, 0.0)
	root.add_child(turret_pivot)

	var collar_h: float = minf(PLATE_HEIGHT * 1.6, layout.turret.size.y * 0.3)
	var cupola_h: float = minf(PLATE_HEIGHT * 1.2, layout.turret.size.y * 0.25)
	var collar := _mesh_node(NODE_TURRET_COLLAR,
		Vector3(layout.turret.size.x, collar_h, layout.turret.size.z), turret_color.darkened(0.25))
	collar.position = Vector3(0.0, collar_h * 0.5, 0.0)
	turret_pivot.add_child(collar)

	var body_h: float = maxf(layout.turret.size.y - collar_h - cupola_h, 0.05)
	var turret_body := _mesh_node(NODE_TURRET_MESH,
		Vector3(layout.turret.size.x * 0.90, body_h, layout.turret.size.z * 0.90), turret_color)
	turret_body.position = Vector3(0.0, collar_h + body_h * 0.5, 0.0)
	turret_pivot.add_child(turret_body)

	var cupola := _mesh_node(NODE_TURRET_CUPOLA,
		Vector3(layout.turret.size.x * 0.52, cupola_h, layout.turret.size.z * 0.46),
		turret_color.darkened(0.12))
	cupola.position = Vector3(0.0, collar_h + body_h + cupola_h * 0.5, 0.0)
	turret_pivot.add_child(cupola)

	# —— 炮管：圆柱沿 +Z，横截面正好等于布局盒 ——
	var barrel_mesh := MeshInstance3D.new()
	barrel_mesh.name = NODE_BARREL
	var barrel_cyl := CylinderMesh.new()
	barrel_cyl.top_radius = layout.barrel.size.x * 0.5
	barrel_cyl.bottom_radius = layout.barrel.size.x * 0.5
	barrel_cyl.height = layout.barrel.size.z
	barrel_cyl.radial_segments = 14
	barrel_cyl.material = _metal(Color(0.22, 0.23, 0.25), 0.55)
	barrel_mesh.mesh = barrel_cyl
	barrel_mesh.rotation = Vector3(deg_to_rad(90.0), 0.0, 0.0)
	barrel_mesh.position = layout.barrel.get_center() - turret_pivot.position
	turret_pivot.add_child(barrel_mesh)

	var muzzle := Marker3D.new()
	muzzle.name = NODE_MUZZLE
	muzzle.position = layout.muzzle_local() - turret_pivot.position
	turret_pivot.add_child(muzzle)

	# —— 履带：上下两条带 + 负重轮（全部落在履带盒内，且外缘正好贴盒）——
	_track(root, NODE_TRACK_LEFT, layout.track_left, track_color)
	_track(root, NODE_TRACK_RIGHT, layout.track_right, track_color)

	# —— 碰撞：必须覆盖炮塔高度，否则射线从车体上方擦过去，炮塔永远打不中 ——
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
		"tracks": [root.get_node_or_null(NODE_TRACK_LEFT), root.get_node_or_null(NODE_TRACK_RIGHT)] as Array[Node3D],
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

# ---------------- 内部 ----------------

static func _track(root: Node3D, node_name: String, box: AABB, color: Color) -> void:
	var belt_h: float = minf(0.06, box.size.y * 0.2)
	# 上带（顶面贴盒顶）与下带（底面贴盒底）：两者一起把盒的 x/z 边界占满
	var top := _mesh_node(node_name, Vector3(box.size.x, belt_h, box.size.z), color)
	top.position = Vector3(box.get_center().x, box.end.y - belt_h * 0.5, box.get_center().z)
	root.add_child(top)
	var bottom := _mesh_node("%sLower" % node_name, Vector3(box.size.x, belt_h, box.size.z), color.darkened(0.2))
	bottom.position = Vector3(box.get_center().x, box.position.y + belt_h * 0.5, box.get_center().z)
	root.add_child(bottom)

	# 负重轮：轴沿 X，半径与高度都塞在盒内
	var radius: float = minf(minf(box.size.y * 0.5 - belt_h, box.size.x * 0.46), 0.30)
	if radius <= 0.02:
		return
	var span := box.size.z - radius * 2.0
	for i in WHEELS_PER_TRACK:
		var t := (float(i) + 0.5) / float(WHEELS_PER_TRACK)
		var wheel := MeshInstance3D.new()
		wheel.name = "%sWheel%d" % [node_name, i]
		var cyl := CylinderMesh.new()
		cyl.top_radius = radius
		cyl.bottom_radius = radius
		cyl.height = box.size.x * 0.9
		cyl.radial_segments = 10
		cyl.material = _metal(Color(0.36, 0.37, 0.39), 0.7)
		wheel.mesh = cyl
		wheel.rotation = Vector3(0.0, 0.0, deg_to_rad(90.0))
		wheel.position = Vector3(
			box.get_center().x,
			box.position.y + box.size.y * 0.5,
			box.position.z + radius + span * t
		)
		root.add_child(wheel)

static func _clear_generated(root: Node3D) -> void:
	for child in root.get_children():
		var n := String(child.name)
		if n in [NODE_HULL, NODE_HULL_PLATE, NODE_TURRET, NODE_TRACK_LEFT, NODE_TRACK_RIGHT,
				NODE_HULL_SHAPE, NODE_TURRET_SHAPE, "TrackLShape", "TrackRShape"] \
				or n.begins_with(NODE_TRACK_LEFT + "Wheel") \
				or n.begins_with(NODE_TRACK_RIGHT + "Wheel") \
				or n.ends_with("Lower"):
			root.remove_child(child)
			child.queue_free()

static func _mesh_node(node_name: String, size: Vector3, color: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = _metal(color, 0.35)
	var node := MeshInstance3D.new()
	node.name = node_name
	node.mesh = mesh
	return node

## 涂装金属：纯色 albedo（队伍色要能一眼分辨）+ 金属板法线细节（世界三平面，缺图自动退回）。
## 不直接把 metal_plate 的 albedo 拿来乘——它偏暗偏锈，乘上去整车会变成黑块。
static func _metal(color: Color, metallic: float) -> BaseMaterial3D:
	var mat := StandardMaterial3D.new()
	var normal := load("%s/normal_2k.jpg" % METAL_DIR) as Texture2D
	if normal != null:
		mat.normal_enabled = true
		mat.normal_texture = normal
		mat.uv1_triplanar = true
		mat.uv1_world_triplanar = true
		mat.uv1_scale = Vector3(0.55, 0.55, 0.55)
		mat.normal_scale = 0.55
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = clampf(0.92 - metallic * 0.35, 0.3, 1.0)
	return mat

static func _collider(node_name: String, box: AABB) -> CollisionShape3D:
	var shape := BoxShape3D.new()
	shape.size = box.size
	var cs := CollisionShape3D.new()
	cs.name = node_name
	cs.shape = shape
	cs.position = box.get_center()
	return cs
