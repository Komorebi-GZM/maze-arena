class_name CameraRig
extends Node3D

@export var pitch_deg := -58.0
@export var yaw_deg := 45.0
@export var distance := 120.0
@export var fov := 35.0
@export var pitch_min := -80.0
@export var pitch_max := -20.0
@export var target := Vector3.ZERO

var camera: Camera3D
var fit_distance := 120.0

var _bounds := AABB(Vector3(-62.5, 0.0, -62.5), Vector3(125.0, 4.0, 125.0))
var _rotating := false
var _panning := false

func _ready() -> void:
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.fov = fov
	camera.near = 0.1
	camera.far = 800.0
	camera.current = true
	add_child(camera)
	var view := get_viewport()
	if view != null and not view.size_changed.is_connected(_on_viewport_resized):
		view.size_changed.connect(_on_viewport_resized)
	_apply()

func fit_to(bounds: AABB) -> void:
	_bounds = bounds
	target = bounds.position + Vector3(bounds.size.x * 0.5, 0.0, bounds.size.z * 0.5)
	var span := maxf(bounds.size.x, bounds.size.z)
	fit_distance = span / (2.0 * tan(deg_to_rad(fov * 0.5))) * 1.2
	distance = fit_distance
	_apply()
	if camera == null or not is_inside_tree():
		return
	var view := get_viewport()
	if view == null:
		return
	var screen := view.get_visible_rect().size
	if screen.x <= 0.0 or screen.y <= 0.0:
		return
	# 迭代：把包围盒 8 个角投影到屏幕，按最大越界比例放大距离，直到全部落在 88% 画面内。
	for i in 10:
		_apply()
		var worst := 0.0
		for corner in _bounds_corners():
			var p := camera.unproject_position(corner)
			worst = maxf(worst, maxf(absf(p.x / screen.x * 2.0 - 1.0), absf(p.y / screen.y * 2.0 - 1.0)))
		var factor := worst / 0.88
		if absf(factor - 1.0) < 0.005:
			break
		distance *= clampf(factor, 0.5, 2.0)
	fit_distance = distance
	_apply()

func _on_viewport_resized() -> void:
	if camera == null:
		return
	var keep := distance / maxf(fit_distance, 0.001)
	fit_to(_bounds)
	distance = clampf(fit_distance * keep, fit_distance * 0.4, fit_distance * 2.5)
	_apply()

func _bounds_corners() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for i in 8:
		out.append(_bounds.position + Vector3(
			_bounds.size.x if (i & 1) != 0 else 0.0,
			_bounds.size.y if (i & 2) != 0 else 0.0,
			_bounds.size.z if (i & 4) != 0 else 0.0
		))
	return out

func set_target(point: Vector3) -> void:
	target = point
	_apply()

func _apply() -> void:
	if camera == null:
		return
	var basis := Basis.from_euler(Vector3(deg_to_rad(pitch_deg), deg_to_rad(yaw_deg), 0.0))
	camera.position = target + basis * Vector3(0.0, 0.0, distance)
	camera.look_at(target, Vector3.UP)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_MIDDLE:
				_rotating = mb.pressed
			MOUSE_BUTTON_RIGHT:
				_panning = mb.pressed
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					_zoom(0.9)
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					_zoom(1.1)
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _rotating:
			yaw_deg -= mm.relative.x * 0.3
			pitch_deg = clampf(pitch_deg - mm.relative.y * 0.2, pitch_min, pitch_max)
			_apply()
		elif _panning:
			var right := camera.global_transform.basis.x
			var forward := Vector3(right.z, 0.0, -right.x)
			target += (-right * mm.relative.x + forward * mm.relative.y) * (distance * 0.0015)
			_clamp_target()
			_apply()

func _zoom(factor: float) -> void:
	distance = clampf(distance * factor, fit_distance * 0.4, fit_distance * 2.5)
	_apply()

func _clamp_target() -> void:
	target.x = clampf(target.x, _bounds.position.x, _bounds.position.x + _bounds.size.x)
	target.z = clampf(target.z, _bounds.position.z, _bounds.position.z + _bounds.size.z)
	target.y = 0.0
