class_name ArenaMain
extends Node3D

const HDRI_PATH := "res://assets/env/wasteland_clouds_1k.hdr"
## 场地清单格式版本：字段增删改时自增，工具侧据此拒绝解析旧清单。
const MANIFEST_SCHEMA := 1

## 场地生成完成（工具/CI/回合层订阅用）。坦克不要依赖它拿地图数据。
signal arena_generated(info: Dictionary)

@export var config: MazeConfig
## 四队注入通道：按 slot 顺序放 12 个场景（team0 的 3 个槽在最前）。
## 场地代码不引用任何外部路径，只持有这里塞进来的 PackedScene。
@export var slot_scenes: Array[PackedScene] = []

var grid: MazeGrid
var builder: MazeBuilder
var camera_rig: CameraRig
var overlay: GridOverlay
var walker: ProbeWalker
var slots: Array[SpawnSlot] = []
var materials: ArenaMaterials
var combat: CombatDirector
var objective: CapturePoint
var objective_marker: ObjectiveMarker
var rng_seed: int = 0
var units_deployed: int = 0
var units_rejected: int = 0
var last_info: Dictionary = {}

func _ready() -> void:
	if config == null:
		config = MazeConfig.new()
	_setup_environment()
	materials = ArenaMaterials.build()
	combat = CombatDirector.new()
	combat.name = "Combat"
	add_child(combat)
	builder = MazeBuilder.new()
	builder.name = "Maze"
	add_child(builder)
	camera_rig = CameraRig.new()
	camera_rig.name = "CameraRig"
	add_child(camera_rig)
	objective_marker = ObjectiveMarker.new()
	objective_marker.name = "ObjectiveMarker"
	add_child(objective_marker)
	overlay = GridOverlay.new()
	overlay.name = "GridOverlay"
	overlay.visible = false
	add_child(overlay)
	walker = ProbeWalker.new()
	walker.name = "ProbeWalker"
	add_child(walker)
	regenerate(config.seed_value if config.seed_value != 0 else randi())

func regenerate(seed_value: int) -> void:
	if builder == null:
		return
	rng_seed = seed_value
	grid = MazeGenerator.generate(config, rng_seed)
	builder.build(grid, config, materials)
	overlay.build(grid, config)
	combat.configure(grid, config)
	_setup_objective(config.normalized())
	_place_slots()
	walker.global_position = MazeBuilder.cell_to_world(grid.spawn_cells[0], config) + Vector3(0.0, 1.2, 0.0)
	walker.velocity = Vector3.ZERO
	var cfg := config.normalized()
	if not is_equal_approx(cfg.cell_size, 5.0) or not is_equal_approx(cfg.wall_height, 4.0):
		push_warning("cell_size/wall_height 已偏离 5/4：接入规范里的尺寸上限是按 5 单位通道推导的，需同步重新推导")
	var span := float(maxi(grid.width, grid.height)) * cfg.cell_size
	var bounds := AABB(
		Vector3(-span * 0.5, 0.0, -span * 0.5),
		Vector3(span, cfg.wall_height, span)
	)
	camera_rig.fit_to(bounds)
	print("arena seed=%d open=%d walls=%d" % [rng_seed, grid.open_count(), builder.wall_collider_count()])
	last_info = describe()
	arena_generated.emit(last_info)

## 命令行/CI 覆盖场地参数。必须在下一次生成前调用（_ready 之前，或 regenerate 之前）。
## 只接受白名单键；未知名键**静默忽略**而不是报错——入口脚本不该因为多了个平台专有参数就失败。
func apply_overrides(overrides: Dictionary) -> void:
	if config == null:
		config = MazeConfig.new()
	if overrides.has("seed"):
		config.seed_value = int(overrides["seed"])
	if overrides.has("size"):
		var s := int(overrides["size"])
		config.width = s
		config.height = s
	if overrides.has("width"):
		config.width = int(overrides["width"])
	if overrides.has("height"):
		config.height = int(overrides["height"])
	if overrides.has("cell_size"):
		config.cell_size = float(overrides["cell_size"])
	if overrides.has("wall_height"):
		config.wall_height = float(overrides["wall_height"])
	if overrides.has("braid"):
		config.braid_ratio = float(overrides["braid"])
	if overrides.has("base_size"):
		config.base_size = int(overrides["base_size"])
	if overrides.has("plaza_size"):
		config.plaza_size = int(overrides["plaza_size"])
	if overrides.has("units_per_team"):
		config.units_per_team = int(overrides["units_per_team"])

## 场地清单：纯数据快照（可直接 JSON 序列化）。
## 这是给工具/CI/回合层/复盘用的，**不是**坦克的输入通道——单位必须靠自己的传感器理解环境。
func describe() -> Dictionary:
	var cfg := config.normalized() if config != null else MazeConfig.new().normalized()
	var spawns: Array = []
	var slot_rows: Array = []
	if grid != null:
		var transforms := MazeBuilder.spawn_transforms(grid, cfg)
		for i in transforms.size():
			var tf: Transform3D = transforms[i]
			var cell: Vector2i = grid.spawn_cells[i]
			spawns.append({
				"index": i,
				"team": i / MazeGenerator.SLOTS_PER_TEAM,
				"slot": i % MazeGenerator.SLOTS_PER_TEAM,
				"cell": [cell.x, cell.y],
				"position": _v3(tf.origin),
				"forward": _v3(tf.basis.z.normalized()),
			})
	for i in slots.size():
		var slot: SpawnSlot = slots[i]
		var unit := slot.deployed_unit
		slot_rows.append({
			"team": slot.team_index,
			"slot": i % MazeGenerator.SLOTS_PER_TEAM,
			"has_scene": slot.entry_scene != null,
			"deployed": is_instance_valid(unit),
			"unit": str(unit.name) if is_instance_valid(unit) else "",
			"error": slot.last_error,
		})
	var r := CombatRules.new()
	var c := ChassisBaseline.new()
	return {
		"schema": MANIFEST_SCHEMA,
		"seed": rng_seed,
		"grid": {
			"width": grid.width if grid != null else 0,
			"height": grid.height if grid != null else 0,
			"open_cells": grid.open_count() if grid != null else 0,
			"wall_cells": (grid.width * grid.height - grid.open_count()) if grid != null else 0,
			"hash": grid.hash() if grid != null else "",
		},
		"world": {
			"cell_size": cfg.cell_size,
			"wall_height": cfg.wall_height,
			"half_extent": (float(maxi(grid.width, grid.height)) * cfg.cell_size * 0.5) if grid != null else 0.0,
			"units_per_team": cfg.units_per_team,
			"braid_ratio": cfg.braid_ratio,
			"base_size": cfg.base_size,
			"plaza_size": cfg.plaza_size,
		},
		"spawns": spawns,
		"slots": slot_rows,
		"objective": objective.to_dict() if objective != null else {},
		"units": {
			"deployed": units_deployed,
			"rejected": units_rejected,
			"registered": combat.get_unit_count() if combat != null else 0,
		},
		"rules": {
			"hull_hp": r.hull_hp,
			"turret_hp": r.turret_hp,
			"track_hp": r.track_hp,
			"hull_mult": r.hull_mult,
			"turret_mult": r.turret_mult,
			"track_mult": r.track_mult,
			"angle_min_factor": r.angle_min_factor,
			"spawn_protection_sec": r.spawn_protection_sec,
			"max_speed_cap": r.max_speed_cap,
			"max_height": r.max_height,
			"max_step_per_tick": r.max_step_per_tick,
			"max_fire_range": r.max_fire_range,
			"track_speed_factor": r.track_speed_factor,
			"track_turn_factor": r.track_turn_factor,
			"weapons": WeaponTable.WEAPONS.duplicate(true),
		},
		"chassis_baseline": {
			"max_speed": c.max_speed,
			"accel": c.accel,
			"brake": c.brake,
			"coast_drag": c.coast_drag,
			"reverse_speed": c.reverse_speed,
			"turn_rate_static": c.turn_rate_static,
			"turn_rate_fast": c.turn_rate_fast,
			"mass": c.mass,
		},
	}

static func _v3(v: Vector3) -> Array:
	return [snappedf(v.x, 0.0001), snappedf(v.y, 0.0001), snappedf(v.z, 0.0001)]


## 夺点：放在中央广场中心，半径按广场大小取（保证四个出生点到中心都要穿越迷宫）
func _setup_objective(cfg: MazeConfig) -> void:
	if objective == null:
		objective = CapturePoint.new()
	objective.center = Vector3.ZERO
	objective.radius = maxf(6.0, float(cfg.plaza_size) * cfg.cell_size * 0.35)
	objective.reset()
	if combat != null:
		combat.set_objective(objective)
	if objective_marker != null:
		objective_marker.setup(objective)

## 回合重开：清掉场上单位并按槽位重新部署，地图与种子不变。
## per_team > 0 时只部署每队前 N 台（加时赛只出 1 台的"单挑"用）。
func redeploy(per_team := -1) -> void:
	if builder == null or grid == null:
		return
	if objective != null:
		objective.reset()
	_place_slots(per_team)
	last_info = describe()

func _place_slots(per_team := -1) -> void:
	for slot in slots:
		if is_instance_valid(slot):
			if is_instance_valid(slot.deployed_unit) and combat != null:
				combat.unregister_unit(slot.deployed_unit)
			remove_child(slot)      # 先摘除，释放名字，避免新槽被引擎改名
			slot.queue_free()
	slots.clear()
	var transforms := MazeBuilder.spawn_transforms(grid, config)
	var per := clampi(config.normalized().units_per_team, 1, 3)
	if per_team > 0:
		per = clampi(per_team, 1, 3)
	units_deployed = 0
	units_rejected = 0
	for i in transforms.size():
		var slot := SpawnSlot.new()
		slot.name = "SpawnSlot%02d" % i
		slot.team_index = i / MazeGenerator.SLOTS_PER_TEAM
		slot.transform = transforms[i]
		add_child(slot)
		slots.append(slot)
		if i < slot_scenes.size():
			slot.entry_scene = slot_scenes[i]
		if slot.entry_scene != null and i % MazeGenerator.SLOTS_PER_TEAM < per:
			if slot.deploy() != null:
				units_deployed += 1
			else:
				units_rejected += 1
	if units_deployed > 0 or units_rejected > 0:
		print("arena units: deployed=%d rejected=%d" % [units_deployed, units_rejected])

func _setup_environment() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-62.0, -30.0, 0.0)
	sun.light_color = Color(1.0, 0.94, 0.86)
	sun.light_energy = 1.95
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 500.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	add_child(sun)

	# 补光：不投影，把被墙阴影压黑的通道提亮（三点光的 fill）
	var fill := DirectionalLight3D.new()
	fill.name = "Fill"
	fill.rotation_degrees = Vector3(-25.0, 150.0, 0.0)
	fill.light_energy = 0.16
	fill.light_color = Color(0.72, 0.80, 1.0)
	fill.shadow_enabled = false
	add_child(fill)

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = _make_environment()
	add_child(world_env)

## 环境来自 CC0 的 wasteland HDRI（assets/env），缺图时回退纯色背景。
func _make_environment() -> Environment:
	var env := Environment.new()
	var hdr := load(HDRI_PATH)
	if hdr is Texture2D:
		var pano := PanoramaSkyMaterial.new()
		pano.panorama = hdr
		pano.filter = true
		pano.energy_multiplier = 0.65
		var sky := Sky.new()
		sky.sky_material = pano
		sky.radiance_size = Sky.RADIANCE_SIZE_256
		env.sky = sky
		# HDRI 只作为环境光/反射来源：俯视镜头若把它当可见背景，画面全是它地平线的草地。
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.055, 0.058, 0.064)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		env.ambient_light_sky_contribution = 0.38
		env.ambient_light_energy = 0.38
	else:
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.09, 0.10, 0.12)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.45, 0.47, 0.50)
		env.ambient_light_energy = 0.38

	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.15
	env.tonemap_white = 6.0

	# 环境光遮蔽：迷宫缝隙与墙脚需要接触阴影才有体积感
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 2.0
	env.ssao_power = 1.6
	env.ssao_detail = 0.6

	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.1

	# 距离雾：地图 125 单位、相机约 250 单位远，指数雾给远处加空气感
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.62, 0.56, 0.48)
	env.fog_light_energy = 1.0
	env.fog_density = 0.0006
	env.fog_sky_affect = 0.0

	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.14
	env.adjustment_saturation = 1.15
	return env
