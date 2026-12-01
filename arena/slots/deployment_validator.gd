class_name DeploymentValidator
extends RefCounted

const LIMIT_LENGTH := Vector2(2.4, 3.6)
const LIMIT_WIDTH := Vector2(1.8, 2.6)
const LIMIT_HEIGHT := Vector2(1.2, 1.8)
const GROUND_TOLERANCE := 0.05
## 浮点容差：经过旋转的 AABB 会有 1e-7 级误差，不能把 3.60 判成超限。
const SIZE_EPSILON := 0.001
const REQUIRED_LAYER_BIT := 2
const REQUIRED_MASK := 3

## 校验外部单位是否可以部署到场地。返回 {"ok", "reasons", "size"}。
static func validate(instance: Node3D) -> Dictionary:
	var reasons := PackedStringArray()
	if not (instance is CharacterBody3D or instance is RigidBody3D):
		reasons.append("根节点必须是 CharacterBody3D 或 RigidBody3D，实际为 %s" % instance.get_class())
	if not instance.is_inside_tree():
		reasons.append("必须在场景树内校验（包围盒依赖 global_transform）")
		return {"ok": false, "reasons": reasons, "size": Vector3.ZERO}
	var shapes := _collect_shapes(instance)
	if shapes.is_empty():
		reasons.append("没有任何碰撞形状（CollisionShape3D）")
	var unsupported: Array[String] = []
	var box := local_aabb(instance, unsupported)
	for name in unsupported:
		reasons.append("存在无法判定的碰撞形状: %s" % name)
	if not shapes.is_empty() and not box.has_volume():
		reasons.append("包围盒退化为零体积，无法判定尺寸")
	elif not shapes.is_empty():
		_check_range(reasons, "长度(Z, +Z 为车头)", box.size.z, LIMIT_LENGTH)
		_check_range(reasons, "宽度(X)", box.size.x, LIMIT_WIDTH)
		_check_range(reasons, "高度(Y)", box.size.y, LIMIT_HEIGHT)
		if absf(box.position.y) > GROUND_TOLERANCE:
			reasons.append("原点未贴地: 底部 y=%.3f，允许误差 ±%.2f" % [box.position.y, GROUND_TOLERANCE])
	if instance is CollisionObject3D:
		var body := instance as CollisionObject3D
		if (body.collision_layer & REQUIRED_LAYER_BIT) == 0:
			reasons.append("碰撞层 collision_layer 未占用位 2（当前 %d）" % body.collision_layer)
		if (body.collision_mask & REQUIRED_MASK) != REQUIRED_MASK:
			reasons.append("碰撞掩码 collision_mask 未包含位 1 与位 2（当前 %d）" % body.collision_mask)
		if (body.collision_layer & 1) != 0:
			reasons.append("不得占用碰撞层 1（场地专用），当前 collision_layer=%d" % body.collision_layer)
	return {"ok": reasons.is_empty(), "reasons": reasons, "size": box.size}

## 合并所有碰撞形状与可见网格的包围盒，返回实例本地坐标系下的 AABB。
## 形状被 disabled 时跳过；根变换奇异（scale 含 0）时返回空 AABB 并记入 unsupported。
static func local_aabb(instance: Node3D, unsupported = null) -> AABB:
	var sink: Array = unsupported if unsupported != null else []
	var root_xf := instance.global_transform
	if absf(root_xf.basis.determinant()) < 1e-8:
		sink.append("根变换奇异（scale 含 0），无法判定")
		return AABB()
	var inv := root_xf.affine_inverse()
	var box := AABB()
	var first := true
	for cs in _collect_shapes(instance):
		if cs.shape == null:
			sink.append("CollisionShape3D(空形状) @%s" % cs.name)
			continue
		var local = _shape_aabb(cs.shape)
		if local == null:
			sink.append(cs.shape.get_class())
			continue
		var world := _transform_aabb(local, inv * cs.global_transform)
		if first:
			box = world
			first = false
		else:
			box = box.merge(world)
	for mi in _collect_meshes(instance):
		var mbox := _transform_aabb(mi.get_aabb(), inv * mi.global_transform)
		if first:
			box = mbox
			first = false
		else:
			box = box.merge(mbox)
	return box

static func _collect_meshes(instance: Node3D) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var stack: Array[Node] = [instance]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			out.append(node as MeshInstance3D)
	return out

static func _check_range(reasons: PackedStringArray, label: String, value: float, limits: Vector2) -> void:
	if value < limits.x - SIZE_EPSILON or value > limits.y + SIZE_EPSILON:
		reasons.append("%s %.2f 超出范围 [%.2f, %.2f]" % [label, value, limits.x, limits.y])

static func _collect_shapes(instance: Node3D) -> Array[CollisionShape3D]:
	var out: Array[CollisionShape3D] = []
	var stack: Array[Node] = [instance]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node is CollisionShape3D and not (node as CollisionShape3D).disabled:
			out.append(node)
	return out

static func _shape_aabb(shape: Shape3D):
	if shape is BoxShape3D:
		var box := shape as BoxShape3D
		var bs: Vector3 = box.size
		return AABB(-bs * 0.5, bs)
	if shape is SphereShape3D:
		var sphere := shape as SphereShape3D
		var d: float = sphere.radius * 2.0
		return AABB(Vector3(-d, -d, -d) * 0.5, Vector3(d, d, d))
	if shape is CapsuleShape3D:
		var cap := shape as CapsuleShape3D
		var cr: float = cap.radius
		var ch: float = cap.height
		return AABB(Vector3(-cr, -ch * 0.5, -cr), Vector3(cr * 2.0, ch, cr * 2.0))
	if shape is CylinderShape3D:
		var cyl := shape as CylinderShape3D
		var yr: float = cyl.radius
		var yh: float = cyl.height
		return AABB(Vector3(-yr, -yh * 0.5, -yr), Vector3(yr * 2.0, yh, yr * 2.0))
	if shape is ConvexPolygonShape3D:
		var convex := shape as ConvexPolygonShape3D
		var pts: PackedVector3Array = convex.points
		if pts.is_empty():
			return null
		var b := AABB(pts[0], Vector3.ZERO)
		for p in pts:
			b = b.expand(p)
		return b
	return null

static func _transform_aabb(box: AABB, xf: Transform3D) -> AABB:
	var out := AABB()
	var first := true
	for i in 8:
		var corner := box.position + Vector3(
			box.size.x if (i & 1) != 0 else 0.0,
			box.size.y if (i & 2) != 0 else 0.0,
			box.size.z if (i & 4) != 0 else 0.0
		)
		var p := xf * corner
		if first:
			out = AABB(p, Vector3.ZERO)
			first = false
		else:
			out = out.expand(p)
	return out
