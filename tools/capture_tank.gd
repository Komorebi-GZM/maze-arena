extends Node

## 骨架渲染图：把 TankModelBuilder 装配出来的车放进广场拍一张，验证"模型构建缝"真的能出车。
## 用法（需要渲染，不能 --headless）：
##   godot --path . --resolution 1280x800 res://tools/capture_tank.tscn

const OUT_PATH := "res://.shot/tank-skeleton.png"

func _ready() -> void:
	var arena: ArenaMain = load("res://arena/scene/main.tscn").instantiate() as ArenaMain
	arena.apply_overrides({"seed": 1523657305, "size": 25})
	add_child(arena)
	await get_tree().process_frame
	if arena.walker != null:
		arena.walker.visible = false
	if arena.overlay != null:
		arena.overlay.visible = false

	var cam := Camera3D.new()
	cam.name = "ShotCamera"
	cam.fov = 42.0
	add_child(cam)
	cam.global_position = Vector3(7.4, 5.4, 9.2)
	cam.look_at(Vector3(0.4, 0.9, 0.0))
	cam.current = true

	# 两种外形：同一套 builder，不同参数 → 不同的车
	var medium := TankSpec.new()
	medium.id = "medium"
	medium.hull_size = Vector3(2.4, 0.65, 2.6)
	medium.turret_size = Vector3(1.5, 0.55, 1.6)
	medium.barrel_length = 0.9
	_spawn(arena, medium, Vector3(-1.5, 0.0, 0.4), 0.42, Color(0.62, 0.68, 0.74))

	var heavy := TankSpec.new()
	heavy.id = "heavy"
	heavy.hull_size = Vector3(2.6, 0.62, 2.9)
	heavy.turret_size = Vector3(1.7, 0.6, 1.8)
	heavy.barrel_length = 1.15
	heavy.barrel_radius = 0.11
	heavy.track_width = 0.5
	heavy.track_height = 0.52
	_spawn(arena, heavy, Vector3(2.3, 0.0, -1.2), -0.85, Color(0.78, 0.66, 0.46))

	for i in 8:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path(OUT_PATH)
	var err := img.save_png(path)
	print("capture -> %s err=%d size=%s" % [path, err, str(img.get_size())])
	get_tree().quit(0)

func _spawn(arena: Node3D, spec: TankSpec, pos: Vector3, yaw: float, color: Color) -> void:
	var unit := TankAgent.new()
	unit.spec = spec
	unit.team_color = color
	arena.add_child(unit)
	unit.global_position = pos
	unit.rotation = Vector3(0.0, yaw, 0.0)
