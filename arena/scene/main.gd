class_name ArenaMain
extends Node3D

@export var config: MazeConfig

var grid: MazeGrid
var builder: MazeBuilder
var camera_rig: CameraRig
var overlay: GridOverlay
var walker: ProbeWalker
var slots: Array[SpawnSlot] = []
var rng_seed: int = 0

func _ready() -> void:
	if config == null:
		config = MazeConfig.new()
	_setup_environment()
	builder = MazeBuilder.new()
	builder.name = "Maze"
	add_child(builder)
	camera_rig = CameraRig.new()
	camera_rig.name = "CameraRig"
	add_child(camera_rig)
	overlay = GridOverlay.new()
	overlay.name = "GridOverlay"
	overlay.visible = false
	add_child(overlay)
	walker = ProbeWalker.new()
	walker.name = "ProbeWalker"
	add_child(walker)
	regenerate(config.seed_value if config.seed_value != 0 else randi())

func regenerate(seed_value: int) -> void:
	rng_seed = seed_value
	grid = MazeGenerator.generate(config, rng_seed)
	builder.build(grid, config)
	overlay.build(grid, config)
	_place_slots()
	walker.global_position = MazeBuilder.cell_to_world(grid.spawn_cells[0], config) + Vector3(0.0, 1.2, 0.0)
	walker.velocity = Vector3.ZERO
	var cfg := config.normalized()
	var span := float(maxi(grid.width, grid.height)) * cfg.cell_size
	var bounds := AABB(
		Vector3(-span * 0.5, 0.0, -span * 0.5),
		Vector3(span, cfg.wall_height, span)
	)
	camera_rig.fit_to(bounds)
	print("arena seed=%d open=%d walls=%d" % [rng_seed, grid.open_count(), builder.wall_collider_count()])

func _place_slots() -> void:
	for slot in slots:
		if is_instance_valid(slot):
			slot.queue_free()
	slots.clear()
	var transforms := MazeBuilder.spawn_transforms(grid, config)
	var per := clampi(config.normalized().units_per_team, 0, 3)
	for i in transforms.size():
		var slot := SpawnSlot.new()
		slot.name = "SpawnSlot%02d" % i
		slot.team_index = i / MazeGenerator.SLOTS_PER_TEAM
		slot.transform = transforms[i]
		add_child(slot)
		slots.append(slot)
		if i % MazeGenerator.SLOTS_PER_TEAM < per:
			slot.deploy()

func _setup_environment() -> void:
	var light := DirectionalLight3D.new()
	light.name = "Sun"
	light.rotation_degrees = Vector3(-40.0, -35.0, 0.0)
	light.light_energy = 1.25
	light.shadow_enabled = true
	light.directional_shadow_max_distance = 500.0
	light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	add_child(light)

	# 补光：不投影，只把被墙阴影压黑的通道提亮（三点光的 fill）。
	var fill := DirectionalLight3D.new()
	fill.name = "Fill"
	fill.rotation_degrees = Vector3(-28.0, 145.0, 0.0)
	fill.light_energy = 0.45
	fill.light_color = Color(0.78, 0.84, 1.0)
	fill.shadow_enabled = false
	add_child(fill)

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.09, 0.10, 0.12)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.45, 0.47, 0.50)
	env.ambient_light_energy = 0.5
	world_env.environment = env
	add_child(world_env)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		if key.keycode == KEY_R:
			regenerate(randi())
		elif key.keycode == KEY_TAB:
			overlay.visible = not overlay.visible
