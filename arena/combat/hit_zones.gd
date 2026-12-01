class_name HitZones
extends RefCounted

## 部位判定：契约（combat_parts）优先，几何启发兜底。

const SOURCE_DECLARED := "declared"
const SOURCE_GEOMETRY := "geometry"
const PARTS_REQUIRED := "hull"
const PARTS_VALID := ["hull", "turret", "track"]
const DECLARED_TOLERANCE := 0.05
const OVERLAP_RATIO_MAX := 0.2

## 读取坦克声明的部件盒：支持脚本属性 combat_parts，也支持 set_meta 注入。
static func read_parts(unit: Node3D):
	var value = unit.get("combat_parts")
	if value == null:
		value = unit.get_meta("combat_parts", null)
	if value is Dictionary and not (value as Dictionary).is_empty():
		return value
	return null

## 校验声明：必须有 hull、盒有体积、在整体包围盒内、两两重叠不超过较小者 20%
static func validate_parts(parts: Dictionary, unit_aabb: AABB) -> PackedStringArray:
	var problems := PackedStringArray()
	if not parts.has(PARTS_REQUIRED):
		problems.append("combat_parts 必须包含 hull")
		return problems
	var grown := unit_aabb.grow(DECLARED_TOLERANCE)
	var boxes: Array = []
	for key in parts.keys():
		if not PARTS_VALID.has(key):
			problems.append("combat_parts 含未知部位 %s" % str(key))
			continue
		var box = parts[key]
		if not (box is AABB) or not (box as AABB).has_volume():
			problems.append("部位 %s 不是有效 AABB" % str(key))
			continue
		var aabb: AABB = box
		if not grown.encloses(aabb):
			problems.append("部位 %s 超出车体包围盒" % str(key))
		boxes.append([key, aabb])
	for i in boxes.size():
		for j in range(i + 1, boxes.size()):
			var a: AABB = boxes[i][1]
			var b: AABB = boxes[j][1]
			var inter := a.intersection(b)
			if not inter.has_volume():
				continue
			# 履带/炮塔天然嵌在车体盒里，允许"完全包含"；只禁止"部分重叠"造成的边界歧义
			var smaller := minf(a.get_volume(), b.get_volume())
			var overlap := inter.get_volume()
			var contained := absf(overlap - smaller) <= smaller * 0.02
			var disjoint := overlap <= smaller * OVERLAP_RATIO_MAX
			if not (contained or disjoint):
				problems.append("部位 %s 与 %s 部分重叠（应完全包含或不相交）" % [str(boxes[i][0]), str(boxes[j][0])])
	return problems

## 返回 {"zone": "hull|turret|track", "source": "declared|geometry"}
static func classify(unit: Node3D, hit_local: Vector3) -> Dictionary:
	var parts = read_parts(unit)
	if parts is Dictionary and (parts as Dictionary).has(PARTS_REQUIRED):
		var declared: Dictionary = parts
		for key in ["turret", "track", PARTS_REQUIRED]:
			if declared.has(key) and declared[key] is AABB and (declared[key] as AABB).has_point(hit_local):
				return {"zone": key, "source": SOURCE_DECLARED}
		return {"zone": PARTS_REQUIRED, "source": SOURCE_DECLARED}
	return _classify_geometry(unit, hit_local)

static func _classify_geometry(unit: Node3D, hit_local: Vector3) -> Dictionary:
	var box := DeploymentValidator.local_aabb(unit)
	if not box.has_volume():
		return {"zone": PARTS_REQUIRED, "source": SOURCE_GEOMETRY}
	var n := (hit_local - box.position) / box.size
	var y_norm := clampf(n.y, 0.0, 1.0)
	var x_edge := absf(clampf(n.x, 0.0, 1.0) * 2.0 - 1.0)
	if y_norm > 0.62:
		return {"zone": "turret", "source": SOURCE_GEOMETRY}
	if y_norm < 0.30 and x_edge > 0.55:
		return {"zone": "track", "source": SOURCE_GEOMETRY}
	return {"zone": PARTS_REQUIRED, "source": SOURCE_GEOMETRY}

## 入射角因子：正射 1.0，掠射下限 min_factor
static func angle_factor(ray_dir: Vector3, hit_normal: Vector3, min_factor: float) -> float:
	if ray_dir.length_squared() < 0.000001 or hit_normal.length_squared() < 0.000001:
		return 1.0
	var incidence := absf(ray_dir.normalized().dot(hit_normal.normalized()))
	return lerpf(min_factor, 1.0, clampf(incidence, 0.0, 1.0))
