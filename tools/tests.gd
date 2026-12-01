extends Node

var _failures: Array[String] = []
var _checks := 0

func check(cond: bool, label: String) -> void:
	_checks += 1
	if cond:
		print("  PASS  ", label)
	else:
		_failures.append(label)
		print("  FAIL  ", label)

func suite(title: String) -> void:
	print("\n== ", title, " ==")

func _ready() -> void:
	test_config()
	test_grid()
	test_generator()
	test_layout()
	test_builder()
	test_config_contract()
	test_plaza_parity()
	test_base_sizes()
	test_dead_end_all_seeds()
	test_degenerate_rejection()
	test_mesh_and_disabled()
	test_layer1_rejected()
	test_hash_includes_spawns()
	test_arena_materials()
	test_decoupling()
	test_acceptance()
	test_validator()
	test_deploy()
	await test_main_scene_setup()
	await test_camera_frame()
	await test_regenerate_stability()
	await test_injection_and_layout()
	test_shape_types_and_offtree()
	test_manifest_and_overrides()

	print("\n%d checks, %d failed" % [_checks, _failures.size()])
	# 哨兵：只有真正跑完才会打印。协程被提前掐断时它能立刻暴露"假绿"
	print("SUITE_DONE")
	get_tree().quit(1 if _failures.size() > 0 else 0)

# ---------- 场地交付入口 ----------

func test_manifest_and_overrides() -> void:
	suite("场地交付入口（参数解析 / 清单 / 确定性）")

	var parsed := ArenaCli.parse_args(PackedStringArray([
		"--seed=7", "--json=/tmp/x.json", "positional", "--strict"]))
	check(str(parsed.get("seed", "")) == "7", "parse_args 解析 --k=v")
	check(str(parsed.get("json", "")) == "/tmp/x.json", "parse_args 保留 = 之后的内容（路径斜杠不丢）")
	check(str(parsed.get("strict", "")) == "1", "parse_args 裸开关记为 \"1\"")
	check(not parsed.has("positional"), "非 -- 开头的参数被忽略")
	check(ArenaCli.parse_args(PackedStringArray(["--seed=1=2"])).get("seed", "") == "1=2",
		"parse_args 只按第一个 = 切分")

	var fired: Array = []
	var arena: ArenaMain = load("res://arena/scene/main.tscn").instantiate() as ArenaMain
	arena.arena_generated.connect(func(i: Dictionary) -> void: fired.append(i))
	arena.apply_overrides({"seed": 424242, "size": 15, "units_per_team": 2})
	add_child(arena)
	check(fired.size() == 1, "入树即生成并广播 arena_generated")

	var info: Dictionary = arena.describe()
	var grid_info: Dictionary = info["grid"]
	var world_info: Dictionary = info["world"]
	check(int(info["seed"]) == 424242, "覆盖 seed 生效")
	check(int(grid_info["width"]) == 15 and int(grid_info["height"]) == 15, "覆盖 size 生效")
	check(int(world_info["units_per_team"]) == 2, "覆盖 units_per_team 生效")
	check(int(grid_info["open_cells"]) + int(grid_info["wall_cells"]) == 225, "开放格+墙格 = 格数")

	var spawns: Array = info["spawns"]
	check(spawns.size() == 12, "清单给出 12 个出生位")
	var s0: Dictionary = spawns[0]
	var pos0: Array = s0["position"]
	var fwd0: Array = s0["forward"]
	check(pos0.size() == 3, "出生位坐标是 3 个浮点（无 Vector3 泄漏）")
	var fwd := Vector3(fwd0[0], fwd0[1], fwd0[2])
	check(absf(fwd.length() - 1.0) < 0.001, "出生朝向是单位向量")
	var outward := Vector3(pos0[0], 0.0, pos0[2]).normalized()
	check(fwd.dot(outward) < -0.9, "出生朝向指向地图中心")
	check(int(s0["team"]) == 0 and int(s0["slot"]) == 0, "出生位带队伍/槽位编号")

	var slot_rows: Array = info["slots"]
	var slot0: Dictionary = slot_rows[0]
	check(slot_rows.size() == 12, "槽位清单 12 条")
	check(not bool(slot0["deployed"]) and not bool(slot0["has_scene"]), "未注入场景时槽位未部署")

	var rules_info: Dictionary = info["rules"]
	check(is_equal_approx(float(rules_info["hull_hp"]), 100.0), "清单带全局规则数字")
	check((rules_info["weapons"] as Dictionary).has("ap"), "清单带武器表")
	check((info["chassis_baseline"] as Dictionary).has("turn_rate_static"), "清单带车体基线")

	var as_text := JSON.stringify(info)
	var rt = JSON.parse_string(as_text)
	check(rt is Dictionary and int(rt["schema"]) == ArenaMain.MANIFEST_SCHEMA,
		"清单可 JSON 往返（无不可序列化对象）")
	check((as_text as String).find("Vector3") < 0, "清单文本里不出现 Vector3")

	# 确定性：同 seed 的另一个实例必须得到同一张图
	var same: ArenaMain = load("res://arena/scene/main.tscn").instantiate() as ArenaMain
	same.apply_overrides({"seed": 424242, "size": 15})
	add_child(same)
	var same_grid: Dictionary = same.describe()["grid"]
	check(str(same_grid["hash"]) == str(grid_info["hash"]), "同 seed 两个实例得到同一张图")
	same.regenerate(99)
	var re_grid: Dictionary = same.describe()["grid"]
	check(str(re_grid["hash"]) != str(grid_info["hash"]), "regenerate 换 seed 换图")
	check(int(same.describe()["seed"]) == 99, "清单 seed 跟随 regenerate")

	# 规范化：越界参数被夹回契约，而不是静默产出怪图
	var clamped: ArenaMain = load("res://arena/scene/main.tscn").instantiate() as ArenaMain
	clamped.apply_overrides({"seed": 5, "size": 4, "units_per_team": 9})
	add_child(clamped)
	var ci: Dictionary = clamped.describe()
	check(int((ci["grid"] as Dictionary)["width"]) == 9, "size=4 被规范化为 9")
	check(int((ci["world"] as Dictionary)["units_per_team"]) == 3, "units_per_team=9 被夹到 3")


func test_config() -> void:
	suite("MazeConfig.normalized")
	var c := MazeConfig.new()
	c.width = 4
	c.height = 30
	c.braid_ratio = 1.5
	var n := c.normalized()
	check(n.width == 31 and n.height == 31, "非方形 4x30 规范化为方形奇数 31x31")
	check(n.braid_ratio == 1.0, "braid_ratio 夹到 1.0")
	var d := MazeConfig.new().normalized()
	check(d.width == 25 and d.height == 25, "默认尺寸 25x25")

func test_grid() -> void:
	suite("MazeGrid")
	var g := MazeGrid.new(5, 5)
	check(g.open_count() == 0, "新建网格全为墙")
	check(g.is_open(-1, 0) == false, "越界 is_open 返回 false")
	g.set_open(-1, 0, true)
	check(g.open_count() == 0, "越界 set_open 无副作用")
	g.set_open(1, 1, true)
	check(g.is_open(1, 1) and g.open_count() == 1, "set_open 生效")
	var h1 := g.hash()
	g.set_open(2, 1, true)
	check(h1 != g.hash(), "内容变化导致哈希变化")
	var g2 := MazeGrid.new(5, 5)
	g2.set_open(1, 1, true)
	check(g2.hash() == g2.hash(), "同内容哈希稳定")

func test_generator() -> void:
	suite("MazeGenerator")
	var cfg := MazeConfig.new().normalized()
	var a := MazeGenerator.generate(cfg, 12345)
	var b := MazeGenerator.generate(cfg, 12345)
	check(a.hash() == b.hash(), "同 seed 生成结果一致")
	check(MazeGenerator.generate(cfg, 999).hash() != a.hash(), "不同 seed 结果不同")
	check(a.width == 25 and a.height == 25, "尺寸 25x25")
	var border_ok := true
	for i in 25:
		if a.is_open(i, 0) or a.is_open(i, 24) or a.is_open(0, i) or a.is_open(24, i):
			border_ok = false
	check(border_ok, "边框一圈全为墙")
	var sym_ok := true
	for y in 25:
		for x in 25:
			var r := MazeGenerator.rotate_cw(Vector2i(x, y), 25)
			if a.is_open(x, y) != a.is_open(r.x, r.y):
				sym_ok = false
	check(sym_ok, "严格四重旋转对称")
	check(_all_reachable(a), "全部开放格连通")
	check(a.open_count() > 200 and a.open_count() < 500, "开放格数量在合理区间 (%d)" % a.open_count())

func _all_reachable(g: MazeGrid) -> bool:
	var open := g.open_cells()
	if open.is_empty():
		return false
	var seen := {}
	var stack: Array[Vector2i] = [open[0]]
	seen[open[0]] = true
	while not stack.is_empty():
		var c: Vector2i = stack.pop_back()
		for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = c + d
			if g.is_open(n.x, n.y) and not seen.has(n):
				seen[n] = true
				stack.append(n)
	return seen.size() == open.size()

func test_layout() -> void:
	suite("基地/广场/出生点/环路")
	var cfg := MazeConfig.new().normalized()
	var g := MazeGenerator.generate(cfg, 7)
	var corners := [Vector2i(1, 1), Vector2i(21, 1), Vector2i(21, 21), Vector2i(1, 21)]
	var bases_ok := true
	for c in corners:
		for dy in 3:
			for dx in 3:
				if not g.is_open(c.x + dx, c.y + dy):
					bases_ok = false
	check(bases_ok, "四角基地 3x3 全开")
	var plaza_ok := true
	for y in range(10, 15):
		for x in range(10, 15):
			if not g.is_open(x, y):
				plaza_ok = false
	check(plaza_ok, "中央广场 5x5 全开")
	check(g.spawn_cells.size() == 12, "出生点 12 个（4 队 x 3）")
	var rotated_ok := true
	for c in g.spawn_cells:
		var r := MazeGenerator.rotate_cw(c, 25)
		if not g.spawn_cells.has(r):
			rotated_ok = false
	check(rotated_ok, "出生点集合旋转对称")
	var ratio := _dead_end_ratio(g)
	check(ratio <= 0.12, "死胡同占比 %.1f%% <= 12%%" % (ratio * 100.0))
	check(_all_reachable(g), "后处理后仍全连通")

func _dead_end_ratio(g: MazeGrid) -> float:
	var rooms: Array[Vector2i] = []
	for y in range(1, g.height - 1, 2):
		for x in range(1, g.width - 1, 2):
			rooms.append(Vector2i(x, y))
	var dead := 0
	for r in rooms:
		var deg := 0
		for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			if g.is_open(r.x + d.x, r.y + d.y):
				deg += 1
		if deg <= 1:
			dead += 1
	return float(dead) / float(rooms.size())

func test_builder() -> void:
	suite("MazeBuilder")
	var cfg := MazeConfig.new().normalized()
	var g := MazeGenerator.generate(cfg, 42)
	var b := MazeBuilder.new()
	add_child(b)
	b.build(g, cfg)
	check(b.wall_collider_count() == g.wall_cells().size(), "每个墙格一个碰撞体 (%d)" % b.wall_collider_count())
	check(b.wall_multimesh != null and b.wall_multimesh.multimesh.instance_count == g.wall_cells().size(), "MultiMesh 实例数 == 墙格数")
	check(b.wall_body.collision_layer == 1, "墙体只在碰撞层 1")
	check(b.floor_body != null and b.floor_body.collision_layer == 1, "地板碰撞体存在且在层 1")
	var c := MazeBuilder.cell_to_world(Vector2i(0, 0), cfg)
	check(is_equal_approx(c.x, -60.0) and is_equal_approx(c.z, -60.0) and is_equal_approx(c.y, 0.0), "格 (0,0) 中心在 (-60, 0, -60)")
	var sx := MazeBuilder.spawn_transforms(g, cfg)
	check(sx.size() == 12, "12 个出生变换")
	check(sx[0].origin.distance_to(MazeBuilder.cell_to_world(g.spawn_cells[0], cfg)) < 0.001, "出生变换落在出生格中心")
	check(sx[0].basis.z.dot(Vector3(1, 0, 1)) > 0.0, "0 号出生位朝地图中心")
	b.queue_free()

func test_main_scene_setup() -> void:
	suite("主场景装配")
	var packed: PackedScene = load("res://arena/scene/main.tscn")
	check(packed != null, "main.tscn 可加载")
	var m = packed.instantiate()
	add_child(m)
	await get_tree().process_frame
	check(m.grid != null, "启动后已生成网格")
	check(m.builder != null and m.builder.get_child_count() > 0, "构建器已产出节点")
	check(m.camera_rig != null and m.camera_rig.camera != null, "相机已就位")
	check(m.overlay != null and not m.overlay.visible, "网格叠层默认隐藏")
	check(m.slots.size() == 12, "12 个出生槽已就位")
	check(String(m.slots[0].name) == "SpawnSlot00", "槽位命名稳定 (SpawnSlot00)")
	var expect := MazeGenerator.generate(MazeConfig.new().normalized(), 999).hash()
	m.regenerate(999)
	check(m.rng_seed == 999, "regenerate 采用指定种子")
	check(m.grid.hash() == expect, "重生成结果与生成器一致")
	m.queue_free()

func _make_payload(size: Vector3, layer: int, mask: int, y_offset: float) -> Node3D:
	var body := CharacterBody3D.new()
	body.collision_layer = layer
	body.collision_mask = mask
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	cs.position.y = size.y * 0.5 + y_offset
	body.add_child(cs)
	cs.owner = body   # PackedScene.pack 依赖 owner 关系，否则子节点不会被打包
	return body

func test_validator() -> void:
	suite("DeploymentValidator")
	var valid := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0)
	add_child(valid)
	var r0 := DeploymentValidator.validate(valid)
	check(r0.ok, "合法样例通过: %s" % str(r0.reasons))

	var long_payload := _make_payload(Vector3(2.6, 1.8, 4.5), 2, 3, 0.0)
	add_child(long_payload)
	var r1 := DeploymentValidator.validate(long_payload)
	check(not r1.ok and "长度" in str(r1.reasons), "超长被拒且原因含长度")

	var wide := _make_payload(Vector3(3.0, 1.8, 3.0), 2, 3, 0.0)
	add_child(wide)
	var r2 := DeploymentValidator.validate(wide)
	check(not r2.ok and "宽度" in str(r2.reasons), "超宽被拒且原因含宽度")

	var lifted := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.3)
	add_child(lifted)
	var r3 := DeploymentValidator.validate(lifted)
	check(not r3.ok and "原点" in str(r3.reasons), "离地被拒且原因含原点")

	var bad_layer := _make_payload(Vector3(2.6, 1.8, 3.6), 0, 0, 0.0)
	add_child(bad_layer)
	var r4 := DeploymentValidator.validate(bad_layer)
	check(not r4.ok and "碰撞层" in str(r4.reasons), "层缺失被拒且原因含碰撞层")

	var bare := Node3D.new()
	add_child(bare)
	var r5 := DeploymentValidator.validate(bare)
	check(not r5.ok and "碰撞形状" in str(r5.reasons) and "根节点" in str(r5.reasons), "无碰撞形状/错误根节点被拒")

	var static_body := StaticBody3D.new()
	add_child(static_body)
	var r6 := DeploymentValidator.validate(static_body)
	check(not r6.ok and "根节点" in str(r6.reasons), "错误根节点被拒")

	var big := CharacterBody3D.new()
	big.collision_layer = 2
	big.collision_mask = 3
	for i in 2000:
		var n := Node3D.new()
		n.position = Vector3(i % 7, i % 5, i % 11)
		big.add_child(n)
	add_child(big)
	var t0 := Time.get_ticks_msec()
	var r7 := DeploymentValidator.validate(big)
	var elapsed := Time.get_ticks_msec() - t0
	check(elapsed < 1000, "2000 节点校验耗时 %d ms < 1000" % elapsed)
	check(not r7.ok and "碰撞形状" in str(r7.reasons), "无形状的大场景同样被拒")

func test_deploy() -> void:
	suite("SpawnSlot.deploy")
	var slot := SpawnSlot.new()
	slot.team_index = 0
	add_child(slot)
	check(slot.deploy() == null, "未注入场景时返回 null")
	var packed := PackedScene.new()
	var root := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0)
	root.name = "Payload"
	packed.pack(root)
	root.free()
	slot.entry_scene = packed
	var deployed := slot.deploy()
	check(deployed != null and deployed.get_parent() == slot, "合法场景部署到槽位")
	slot.entry_scene = null
	slot.queue_free()

func test_decoupling() -> void:
	suite("解耦")
	var bad: Array[String] = []
	_scan_dir("res://arena", bad)
	check(bad.is_empty(), "arena/ 无外部模块路径引用: %s" % str(bad))

func _scan_dir(path: String, bad: Array[String]) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry.begins_with("."):
			entry = dir.get_next()
			continue
		var full := path.path_join(entry)
		if dir.current_is_dir():
			if entry == "tank" or entry == "teams":
				bad.append(full)
			_scan_dir(full, bad)
		elif entry.ends_with(".gd") or entry.ends_with(".tscn"):
			var text := FileAccess.get_file_as_string(full)
			for needle in ["res://tank", "res://teams"]:
				if text.contains(needle):
					bad.append("%s: %s" % [full, needle])
		entry = dir.get_next()
	dir.list_dir_end()

func test_acceptance() -> void:
	suite("端到端验收")
	var cfg := MazeConfig.new().normalized()
	var g := MazeGenerator.generate(cfg, 2026)
	check(g.spawn_cells.size() == 12, "12 个出生点")
	check(_all_reachable(g), "整图连通")
	var b := MazeBuilder.new()
	add_child(b)
	b.build(g, cfg)
	check(b.wall_collider_count() == g.wall_cells().size(), "碰撞体与墙格一一对应（装饰不改变物理）")
	check(b.has_node("WallTrim") and b.get_node("WallTrim").get_child_count() == 0,
		"墙顶压条存在且不带碰撞体")
	check(b.has_node("BasePads") and b.has_node("BaseFrames"), "基地色块与边框存在")
	check(b.has_node("Aprons") and b.get_node("Aprons").get_child_count() == 0, "混凝土地坪存在且无碰撞体")
	check(b.wall_collider_count() <= 400, "碰撞体 %d <= 400" % b.wall_collider_count())
	b.queue_free()

func test_camera_frame() -> void:
	suite("相机取景")
	var m = load("res://arena/scene/main.tscn").instantiate()
	add_child(m)
	await get_tree().process_frame
	var cam: Camera3D = m.camera_rig.camera
	var screen := get_viewport().get_visible_rect().size
	var cfg := MazeConfig.new().normalized()
	var span := float(maxi(m.grid.width, m.grid.height)) * cfg.cell_size
	var worst := 0.0
	for i in 8:
		var corner := Vector3(
			-span * 0.5 if (i & 1) == 0 else span * 0.5,
			0.0 if (i & 2) == 0 else cfg.wall_height,
			-span * 0.5 if (i & 4) == 0 else span * 0.5
		)
		var p := cam.unproject_position(corner)
		worst = maxf(worst, maxf(absf(p.x / screen.x * 2.0 - 1.0), absf(p.y / screen.y * 2.0 - 1.0)))
	check(worst <= 0.95, "整图 8 角都在画面 95%% 内 (worst=%.2f)" % worst)
	m.queue_free()

func test_regenerate_stability() -> void:
	suite("重复生成稳定性")
	var m = load("res://arena/scene/main.tscn").instantiate()
	add_child(m)
	await get_tree().process_frame
	var baseline: int = m.get_child_count()
	for i in 3:
		m.regenerate(1000 + i)
		await get_tree().process_frame
	check(m.slots.size() == 12, "重生成后槽位仍为 12")
	check(m.builder.wall_collider_count() == m.grid.wall_cells().size(), "重生成后碰撞体与墙格一致")
	check(m.get_child_count() == baseline, "子节点数量稳定 (%d -> %d)" % [baseline, m.get_child_count()])
	m.queue_free()

func test_config_contract() -> void:
	suite("配置契约")
	var c := MazeConfig.new()
	c.width = 30
	c.height = 25
	c.units_per_team = 0
	var n := c.normalized()
	check(n.width == n.height and n.width == 31, "非方形被归一为 31x31（不是警告后继续）")
	check(n.units_per_team == 1, "units_per_team 夹到 1..3")
	var tiny := MazeConfig.new()
	tiny.width = 4
	tiny.base_size = 1
	var t := tiny.normalized()
	check(t.width >= 9, "最小边长 >= 9")
	check(t.base_size >= 3, "base_size 至少容纳 3 个出生槽")
	var odd_cfg := MazeConfig.new()
	odd_cfg.base_size = 4
	check(odd_cfg.normalized().base_size == 5, "偶数 base_size 规范化为奇数 5（保证 3 槽居中且旋转闭合）")

func test_plaza_parity() -> void:
	suite("广场尺寸奇偶性")
	for plaza in [3, 4, 5, 6, 7]:
		var cfg := MazeConfig.new()
		cfg.plaza_size = plaza
		var g := MazeGenerator.generate(cfg.normalized(), 31)
		var sym := true
		for y in 25:
			for x in 25:
				var r := MazeGenerator.rotate_cw(Vector2i(x, y), 25)
				if g.is_open(x, y) != g.is_open(r.x, r.y):
					sym = false
		check(sym, "plaza_size=%d 仍严格对称" % plaza)

func test_base_sizes() -> void:
	suite("基地尺寸 3/4/5")
	for b in [3, 4, 5]:
		var cfg := MazeConfig.new()
		cfg.base_size = b
		var g := MazeGenerator.generate(cfg.normalized(), 77)
		var all_open := true
		var all_inside := true
		var closed := true
		for c in g.spawn_cells:
			if not g.is_open(c.x, c.y):
				all_open = false
			if not g.in_bounds(c.x, c.y):
				all_inside = false
			if not g.spawn_cells.has(MazeGenerator.rotate_cw(c, 25)):
				closed = false
		check(all_open and all_inside, "base_size=%d 出生格全开且在界内" % b)
		check(closed, "base_size=%d 出生集合旋转闭合" % b)

func test_dead_end_all_seeds() -> void:
	suite("死胡同全种子")
	var cfg := MazeConfig.new().normalized()
	var worst := 0.0
	var bad := 0
	for s in 120:
		var g := MazeGenerator.generate(cfg, s * 7919 + 13)
		var r := _dead_end_ratio(g)
		worst = maxf(worst, r)
		if r > 0.12:
			bad += 1
	check(bad == 0, "120 个种子全部 <= 12%%（最差 %.1f%%）" % (worst * 100.0))

func _make_mesh(size: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	return mi

func test_degenerate_rejection() -> void:
	suite("退化包围盒拒绝")
	var empty_convex := CharacterBody3D.new()
	empty_convex.collision_layer = 2
	empty_convex.collision_mask = 3
	var cs := CollisionShape3D.new()
	cs.shape = ConvexPolygonShape3D.new()
	empty_convex.add_child(cs)
	add_child(empty_convex)
	var r1 := DeploymentValidator.validate(empty_convex)
	check(not r1.ok, "空 Convex 被拒: %s" % str(r1.reasons))

	var flat := _make_payload(Vector3(2.6, 0.0, 3.6), 2, 3, 0.0)
	add_child(flat)
	var r2 := DeploymentValidator.validate(flat)
	check(not r2.ok, "零高度被拒: %s" % str(r2.reasons))

	var scaled := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0)
	scaled.scale = Vector3(0.0, 1.0, 1.0)
	add_child(scaled)
	var r3 := DeploymentValidator.validate(scaled)
	check(not r3.ok, "奇异缩放被拒: %s" % str(r3.reasons))

func test_mesh_and_disabled() -> void:
	suite("网格参与包围盒 / disabled 形状忽略")
	var with_mesh := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0)
	with_mesh.add_child(_make_mesh(Vector3(1.0, 1.0, 9.0)))
	add_child(with_mesh)
	var r1 := DeploymentValidator.validate(with_mesh)
	check(not r1.ok and "长度" in str(r1.reasons), "超长视觉网格被拒: %s" % str(r1.reasons))

	var with_disabled := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0)
	var extra := CollisionShape3D.new()
	var big := BoxShape3D.new()
	big.size = Vector3(9.0, 9.0, 9.0)
	extra.shape = big
	extra.disabled = true
	with_disabled.add_child(extra)
	add_child(with_disabled)
	var r2 := DeploymentValidator.validate(with_disabled)
	check(r2.ok, "disabled 形状不参与包围盒: %s" % str(r2.reasons))

func test_layer1_rejected() -> void:
	suite("禁止占用碰撞层 1")
	var payload := _make_payload(Vector3(2.6, 1.8, 3.6), 3, 3, 0.0)
	add_child(payload)
	var r := DeploymentValidator.validate(payload)
	check(not r.ok and "层 1" in str(r.reasons), "占用层 1 被拒: %s" % str(r.reasons))

func test_hash_includes_spawns() -> void:
	suite("哈希覆盖出生点")
	var g1 := MazeGenerator.generate(MazeConfig.new().normalized(), 5)
	var g2 := MazeGenerator.generate(MazeConfig.new().normalized(), 5)
	g2.spawn_cells = g2.spawn_cells.duplicate()
	g2.spawn_cells[0] = Vector2i(23, 23)
	check(g1.hash() != g2.hash(), "出生点变化改变哈希")

func test_injection_and_layout() -> void:
	suite("注入通道与几何一致性")
	var cfg := MazeConfig.new().normalized()
	var g := MazeGenerator.generate(cfg, 4242)
	var b := MazeBuilder.new()
	add_child(b)
	b.build(g, cfg)
	# 碰撞体位置必须与墙格一一对应
	var walls := g.wall_cells()
	var pos_ok := true
	for i in mini(walls.size(), 30):
		var cs := b.wall_body.get_child(i) as CollisionShape3D
		var expect := MazeBuilder.cell_to_world(walls[i], cfg) + Vector3(0.0, cfg.wall_height * 0.5, 0.0)
		if cs.position.distance_to(expect) > 0.001:
			pos_ok = false
	check(pos_ok, "墙碰撞体位置 == 墙格世界坐标（前 30 个）")
	# 基地薄片与基地矩形中心对齐
	var rect: Rect2i = g.base_rects[0]
	var offset := float(rect.size.x - 1) * cfg.cell_size * 0.5
	var expect_pad := MazeBuilder.cell_to_world(rect.position, cfg) + Vector3(offset, 0.0, offset)
	var pad_ok := b.pad_centers.size() == 4 \
		and Vector2(b.pad_centers[0].x - expect_pad.x, b.pad_centers[0].z - expect_pad.z).length() < 0.01
	check(pad_ok, "基地色块中心 == 基地矩形中心")
	b.queue_free()

	# C1：注入通道
	var payload := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0)
	payload.name = "TeamZeroTank"
	var packed := PackedScene.new()
	packed.pack(payload)
	payload.free()
	var m = load("res://arena/scene/main.tscn").instantiate()
	add_child(m)
	await get_tree().process_frame
	check(m.slots[0].get_child_count() == 0, "未注入时槽位为空")
	var scenes: Array[PackedScene] = [packed]
	m.slot_scenes = scenes
	m.regenerate(4321)
	await get_tree().process_frame
	check(m.slots[0].get_child_count() == 1, "注入后 team0 首个槽位已部署")
	check(m.slots[1].get_child_count() == 0, "未注入的槽位仍为空")
	check(String(m.slots[0].name) == "SpawnSlot00", "重生成后槽位命名仍稳定")
	m.queue_free()

func test_shape_types_and_offtree() -> void:
	suite("形状类型与离树校验")
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.5
	capsule.height = 1.8
	var body := CharacterBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 3
	var cs := CollisionShape3D.new()
	cs.shape = capsule
	cs.position.y = 0.9
	body.add_child(cs)
	add_child(body)
	var box := DeploymentValidator.local_aabb(body)
	check(box.size.distance_to(Vector3(1.0, 1.8, 1.0)) < 0.01 and absf(box.position.y) < 0.01,
		"Capsule 包围盒 = 直径 x 总高 (%s)" % str(box.size))

	var cylinder := CylinderShape3D.new()
	cylinder.radius = 1.0
	cylinder.height = 1.5
	var cs2 := CollisionShape3D.new()
	cs2.shape = cylinder
	cs2.position.y = 0.75
	var body2 := CharacterBody3D.new()
	body2.collision_layer = 2
	body2.collision_mask = 3
	body2.add_child(cs2)
	add_child(body2)
	var box2 := DeploymentValidator.local_aabb(body2)
	check(box2.size.distance_to(Vector3(2.0, 1.5, 2.0)) < 0.01 and absf(box2.position.y) < 0.01,
		"Cylinder 包围盒 = 直径 x 高 (%s)" % str(box2.size))

	var convex := ConvexPolygonShape3D.new()
	convex.points = PackedVector3Array([
		Vector3(-1.2, 0, -1.8), Vector3(1.2, 0, -1.8), Vector3(1.2, 0, 1.8), Vector3(-1.2, 0, 1.8),
		Vector3(-1.2, 1.6, -1.8), Vector3(1.2, 1.6, -1.8), Vector3(1.2, 1.6, 1.8), Vector3(-1.2, 1.6, 1.8),
	])
	var body3 := CharacterBody3D.new()
	body3.collision_layer = 2
	body3.collision_mask = 3
	var cs3 := CollisionShape3D.new()
	cs3.shape = convex
	body3.add_child(cs3)
	add_child(body3)
	var r3 := DeploymentValidator.validate(body3)
	check(r3.ok, "Convex 单位通过: %s" % str(r3.reasons))

	# 子节点内部旋转会让本地包围盒变大（场地按单位自身坐标系判定）
	var rotated := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0)
	var extra := CollisionShape3D.new()
	var slab := BoxShape3D.new()
	slab.size = Vector3(2.6, 1.8, 3.6)
	extra.shape = slab
	extra.position.y = 0.9
	extra.rotation.y = deg_to_rad(45.0)
	rotated.add_child(extra)
	add_child(rotated)
	var r4 := DeploymentValidator.validate(rotated)
	check(not r4.ok, "内部旋转导致本地包围盒超界被拒: %s" % str(r4.reasons))

	var off := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0)
	var r2 := DeploymentValidator.validate(off)
	check(not r2.ok and "场景树" in str(r2.reasons), "离树校验被明确拒绝")
	off.free()

func test_arena_materials() -> void:
	suite("竞技场材质")
	var mats := ArenaMaterials.build()
	check(mats.has_textures, "四套贴图全部加载成功")
	check(mats.wall is ORMMaterial3D, "墙面用 ORMMaterial3D")
	check(mats.apron is ORMMaterial3D and mats.trim is ORMMaterial3D, "地坪/压条同样走 PBR")
	var wall := mats.wall as ORMMaterial3D
	check(wall.uv1_triplanar and wall.uv1_world_triplanar, "墙面开世界三平面映射（MultiMesh 无逐块 UV）")
	check(wall.albedo_texture != null and wall.normal_texture != null and wall.orm_texture != null,
		"albedo/normal/orm 三张都在")

	var fallback := ArenaMaterials.build("res://assets/does_not_exist")
	check(not fallback.has_textures, "贴图缺失时标记为回退")
	check(fallback.wall is StandardMaterial3D, "回退到纯色 StandardMaterial3D")
	check(fallback.wall.albedo_color.a >= 0.0, "回退材质可用")
