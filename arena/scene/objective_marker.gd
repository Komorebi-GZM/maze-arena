class_name ObjectiveMarker
extends Node3D

## 夺点的**可视化**：地面圈 + 半透明地盘 + 一根高于墙的灯柱。
## 只负责"让人和回放看得见"，不参与任何判定——判定在 CapturePoint 里。
## 颜色：中立灰白 / 我方或敌方归属用队伍色 / 争夺时橙色闪烁。

const BEACON_HEIGHT := 7.0

var point: CapturePoint
var _ring_mat: StandardMaterial3D
var _disc_mat: StandardMaterial3D
var _beacon_mat: StandardMaterial3D

func setup(p: CapturePoint) -> void:
	point = p
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_build()

func _build() -> void:
	var radius := maxf(point.radius, 1.0)

	var torus := TorusMesh.new()
	torus.inner_radius = radius - 0.28
	torus.outer_radius = radius
	torus.rings = 64
	torus.ring_segments = 8
	_ring_mat = _unshaded(Color(0.82, 0.83, 0.86), 0.95)
	torus.material = _ring_mat
	var ring := MeshInstance3D.new()
	ring.name = "Ring"
	ring.mesh = torus
	ring.position.y = 0.06
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)

	var disc := CylinderMesh.new()
	disc.top_radius = radius
	disc.bottom_radius = radius
	disc.height = 0.02
	disc.radial_segments = 64
	_disc_mat = _plate(Color(0.82, 0.83, 0.86), 0.10)
	disc.material = _disc_mat
	var plate := MeshInstance3D.new()
	plate.name = "Plate"
	plate.mesh = disc
	plate.position.y = 0.04
	plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(plate)

	# 灯柱高出墙（墙高 4），远处也能看见"点在哪儿"
	var pillar := CylinderMesh.new()
	pillar.top_radius = 0.22
	pillar.bottom_radius = 0.22
	pillar.height = BEACON_HEIGHT
	pillar.radial_segments = 12
	_beacon_mat = _unshaded(Color(1.0, 1.0, 1.0), 0.8)
	pillar.material = _beacon_mat
	var beacon := MeshInstance3D.new()
	beacon.name = "Beacon"
	beacon.mesh = pillar
	beacon.position.y = BEACON_HEIGHT * 0.5
	beacon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(beacon)

func _process(_delta: float) -> void:
	if point == null:
		return
	var color := Color(0.82, 0.83, 0.86)
	var glow := 0.95
	if point.owner_team >= 0:
		var colors := MazeBuilder.TEAM_COLORS
		color = colors[point.owner_team % colors.size()].lightened(0.15)
	if point.state == CapturePoint.STATE_CONTESTED:
		# 争夺：橙色呼吸，提示"这里在打"
		var pulse := 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) / 180.0)
		color = Color(1.0, 0.55, 0.2).lerp(Color(1.0, 0.85, 0.4), pulse)
		glow = 0.8 + 0.2 * pulse
	elif point.state == CapturePoint.STATE_CAPTURING or point.state == CapturePoint.STATE_DECAYING:
		color = color.lerp(Color(1.0, 0.9, 0.5), point.progress * 0.6)
	_ring_mat.albedo_color = Color(color.r, color.g, color.b, 0.95)
	_disc_mat.albedo_color = Color(color.r, color.g, color.b, 0.10)
	_beacon_mat.albedo_color = Color(color.r, color.g, color.b, 0.8)
	_beacon_mat.emission = color
	_beacon_mat.emission_energy_multiplier = glow

## 地面地盘：只染一点点色，不发光（否则整块广场会糊成一团白）
static func _plate(color: Color, alpha: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat

static func _unshaded(color: Color, alpha: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(color.r, color.g, color.b, alpha)
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 0.9
	return mat
