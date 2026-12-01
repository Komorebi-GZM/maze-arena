class_name DeploymentValidator
extends RefCounted

const LIMIT_LENGTH := Vector2(2.4, 3.6)
const LIMIT_WIDTH := Vector2(1.8, 2.6)
const LIMIT_HEIGHT := Vector2(1.2, 1.8)
const GROUND_TOLERANCE := 0.05
const REQUIRED_LAYER_BIT := 2
const REQUIRED_MASK := 3

## 校验外部单位是否可以部署到场地。返回 {"ok", "reasons", "size"}。
static func validate(instance: Node3D) -> Dictionary:
	var reasons := PackedStringArray()
	if not (instance is CharacterBody3D or instance is RigidBody3D):
		reasons.append("根节点必须是 CharacterBody3D 或 RigidBody3D，实际为 %s" % instance.get_class())
	var shapes := _collect_shapes(instance)
	if shapes.is_empty():
		reasons.append("没有任何碰撞形状（CollisionShape3D）")
	var unsupported: Array[String] = []
	var box := local_aabb(instance, unsupported)
	for name in unsupported:
		reasons.append("存在无法判定的碰撞形状: %s" % name)
	if not shapes.is_empty() and box.has_volume():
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
	return {"ok": reasons.is_empty(), "reasons": reasons, "size": box.size}

## 合并所有碰撞形状的包围盒，返回实例本地坐标系下的 AABB。
static func local_aabb(instance: Node3D, unsupported: Array = []) -> AABB:
	var inv := instance.global_transform.affine_inverse()
	var box := AABB()
	var first := true
	for cs in _collect_shapes(instance):
		if cs.shape == null:
			unsupported.append("CollisionShape3D(空形状) @%s" % cs.name)
			continue
		var local = _shape_aabb(cs.shape)
		if local == null:
			unsupported.append(cs.shape.get_class())
			continue
		var world := _transform_aabb(local, inv * cs.global_transform)
		if first:
			box = world
			first = false
		else:
			box = box.merge(world)
	return box

static func _check_range(reasons: PackedStringArray, label: String, value: float, limits: Vector2) -> void:
	if value < limits.x or value > limits.y:
		reasons.append("%s %.2f 超出范围 [%.2f, %.2f]" % [label, value, limits.x, limits.y])

static func _collect_shapes(instance: Node3D) -> Array[CollisionShape3D]:
	var out: Array[CollisionShape3D] = []
	var stack: Array[Node] = [instance]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node is CollisionShape3D:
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
			return AABB()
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
