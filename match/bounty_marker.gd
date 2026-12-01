class_name BountyMarker
extends Node3D

## 领先方的"悬赏标记"：脚下套一圈金环，谁值钱一眼可见。
## 只是可视化——真正的悬赏值在 MatchRunner 里算。

const RING_HEIGHT := 0.09

var _unit: Node3D
var _ring: MeshInstance3D

func attach(unit: Node3D, radius := 0.9) -> void:
	_unit = unit
	var torus := TorusMesh.new()
	torus.inner_radius = radius - 0.12
	torus.outer_radius = radius
	torus.rings = 32
	torus.ring_segments = 6
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.0, 0.82, 0.25, 0.9)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.78, 0.2)
	mat.emission_energy_multiplier = 1.6
	torus.material = mat
	_ring = MeshInstance3D.new()
	_ring.mesh = torus
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring)

func _process(_delta: float) -> void:
	if not is_instance_valid(_unit):
		queue_free()
		return
	global_position = _unit.global_position + Vector3(0.0, RING_HEIGHT, 0.0)
	var t := float(Time.get_ticks_msec()) / 320.0
	if _ring != null:
		_ring.scale = Vector3.ONE * (1.0 + 0.06 * sin(t))
