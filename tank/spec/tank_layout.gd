class_name TankLayout
extends RefCounted

## 模型构建的**纯数据层**：把 TankSpec 里的尺寸参数推导成一组 AABB（车体/炮塔/炮管/左右履带）。
##
## 这一层不含任何场景节点，所以可以被断言直接验证——想调整"模型构建算法"，
## 改这里就够了：调整装配顺序、加装甲披挂、换悬挂形式，都体现为盒子怎么摆。
##
## 约定（与 docs/arena-entry-spec.md 一致）：
##   +Z 车头、原点在车底中心、y = 0 为地面、x 向右、y 向上。

## 车体（不含履带）
var hull: AABB
## 炮塔
var turret: AABB
## 炮管（从炮塔前缘向 +Z 伸出）
var barrel: AABB
var track_left: AABB
var track_right: AABB
## 所有部件并集 = 部署校验看到的包围盒
var envelope: AABB

## 车体与履带之间的横向间隙系数（0 = 贴死，1 = 完全分开）
const TRACK_INSET := 1.0

static func compute(spec: TankSpec) -> TankLayout:
	var l := TankLayout.new()
	var w: float = maxf(spec.hull_size.x, 1.0)
	var h: float = maxf(spec.hull_size.y, 0.3)
	var d: float = maxf(spec.hull_size.z, 1.0)
	# 履带不能吃掉整个车宽，否则车体没有横向空间
	var tw: float = clampf(spec.track_width, 0.2, w * 0.30)
	var th: float = clampf(spec.track_height, 0.2, 0.9)
	# 车体骑在履带**顶上**（y 方向不相交），横向也留出履带宽度：
	# 这样 hull / turret / track 三块天然满足裁判的"完全包含或不相交"规则，
	# 不用靠容差吃饭。代价是总高 = 履带 + 车体 + 炮塔，必须压进 1.8。
	var base_y := th
	var hull_w := w - tw * 2.0 * TRACK_INSET
	l.hull = AABB(
		Vector3(-hull_w * 0.5, base_y, -d * 0.5),
		Vector3(hull_w, h, d)
	)

	var hull_top := base_y + h
	var sw: float = clampf(spec.turret_size.x, 0.6, l.hull.size.x)
	var sh: float = clampf(spec.turret_size.y, 0.25, 0.8)
	var sd: float = clampf(spec.turret_size.z, 0.6, l.hull.size.z)
	l.turret = AABB(
		Vector3(-sw * 0.5, hull_top, -sd * 0.5),
		Vector3(sw, sh, sd)
	)

	var bl: float = clampf(spec.barrel_length, 0.2, 2.0)
	var br: float = clampf(spec.barrel_radius, 0.03, 0.2)
	# 炮管根部要**扎进炮塔身**（塔身内收到 0.90，前端在 0.45*sd），
	# 否则从 0.5*sd 起会露出一段空隙，看着像炮管浮在塔外。末端位置不变，包围盒不变。
	var barrel_z0 := sd * 0.44
	l.barrel = AABB(
		Vector3(-br, hull_top + sh * 0.52, barrel_z0),
		Vector3(br * 2.0, br * 2.0, sd * 0.5 - barrel_z0 + bl)
	)

	l.track_left = AABB(Vector3(-w * 0.5, 0.0, -d * 0.5), Vector3(tw, th, d))
	l.track_right = AABB(Vector3(w * 0.5 - tw, 0.0, -d * 0.5), Vector3(tw, th, d))

	var env := l.hull
	env = env.merge(l.turret)
	env = env.merge(l.barrel)
	env = env.merge(l.track_left)
	env = env.merge(l.track_right)
	l.envelope = env
	return l

## 交给裁判的部位声明（本地坐标 AABB）。履带整体作为一块，避免左右履带被同时判定。
func combat_parts() -> Dictionary:
	return {
		"hull": hull,
		"turret": turret,
		"track": AABB(
			Vector3(track_left.position.x, 0.0, track_left.position.z),
			Vector3(track_right.end.x - track_left.position.x, track_left.size.y, track_left.size.z)
		),
	}

## 炮口位置（本地坐标）：炮管末端中心
func muzzle_local() -> Vector3:
	return Vector3(0.0, barrel.position.y + barrel.size.y * 0.5, barrel.end.z)

## 各盒体的中心/尺寸，方便装配网格时逐个摆放
func boxes() -> Array:
	return [
		{"name": "hull", "box": hull},
		{"name": "turret", "box": turret},
		{"name": "barrel", "box": barrel},
		{"name": "track_left", "box": track_left},
		{"name": "track_right", "box": track_right},
	]
