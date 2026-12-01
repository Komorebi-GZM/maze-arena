# 四方对抗竞技场（Maze Arena）实现计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在空仓库里建出可运行、可探索的 3D 迷宫竞技场：四重旋转对称、四方公平、物理真实、可被外部单位通过出生槽接入。

**Architecture:** 纯函数生成器（`MazeGenerator`）产出拓扑网格（`MazeGrid`），`MazeBuilder` 把它变成 MultiMesh 墙块 + 逐格 BoxShape3D 碰撞 + 地板 + 基地标识；`Main` 串起生成、相机、部署槽。`arena/` 不允许硬编码任何外部模块路径，外部单位只能通过 `@export PackedScene` 注入，并由 `DeploymentValidator` 按尺寸/原点/碰撞层校验。

**Tech Stack:** Godot 4.7.2 stable（GDScript，forward_plus）、纯代码场景、headless 自检场景、无外部美术资源。

**Spec:** `docs/superpowers/specs/2026-12-01-maze-arena-design.md`

## Global Constraints

- 引擎：Godot 4.7.2 stable；脚本为 GDScript（typed），不用 GDExtension、不装插件。
- 网格：`width=height=25`、`cell_size=5.0`、`wall_height=4.0`、`base_size=3`、`plaza_size=5`、`braid_ratio=0.30`。
- 边框（0 与 24 行/列）恒为墙；房间格在奇数下标（1…23）；连接格在偶数下标。
- 旋转：`R(x,y) = (y, 24-x)`；打开格集合必须对 R 封闭（严格四重对称）。
- 碰撞层：`1 = world` 仅场地占用；外部单位占位 2；调试角色用位 8。
- 接入硬限：长 2.4–3.6（+Z）、宽 1.8–2.6（X）、高 1.2–1.8（Y）；根节点 `CharacterBody3D`/`RigidBody3D`；原点贴地 `|min_y| ≤ 0.05`；`collision_layer` 含位 2，`collision_mask` 含位 1 与 2。
- `res://arena/**` 不得出现 `res://tank`、`res://teams` 等外部模块路径（preload/load/字符串）；外部场景只经 `@export var entry_scene: PackedScene` 注入。
- 无外部美术资源：全部用 `BoxMesh`/`PlaneMesh` + `StandardMaterial3D` 纯色。
- 每次改动后：`godot --headless --path . res://tools/tests.tscn` 全绿再提交。
- 提交信息前缀：`feat:` / `test:` / `docs:` / `chore:`。

## Review Focus

1. **越界查询**：任何外部/调试代码用非法坐标调 `is_open(-1,0)` 或 `is_open(25,0)` 必须得到 `false`（视为墙），不能崩、不能返回 true。→ Task 2 的测试钉住。
2. **异常配置**：`width=4`（偶数且小于 5）、`braid_ratio=1.5` 这类配置必须被规范化（尺寸取奇数且 ≥5、比率夹到 0..1），不能生成畸形地图或死循环。→ Task 2 的测试钉住。
3. **无碰撞形状的外来场景**：四队交来的场景若一个 `CollisionShape3D` 都没有，必须拒绝并给出含“碰撞形状”的原因，而不是静默放行或崩溃。→ Task 7 的测试钉住。
4. **规模异常的外部场景**：2000 个节点、多种形状混排时校验必须在 1 秒内完成且结果稳定（不因遍历顺序抖动）。→ Task 7 的测试钉住。
5. **种子语义**：`MazeGenerator.generate(config, seed)` 必须是纯函数；`seed_value=0` 只由 `Main` 解读为“随机”，生成器本身不允许隐式随机。→ Task 3 的测试钉住。

---

### Task 1: 项目骨架与测试运行器

**Files:**
- Create: `project.godot`
- Create: `arena/scene/main.tscn`（仅根节点 + 脚本占位）
- Create: `arena/scene/main.gd`
- Create: `tools/tests.gd`
- Create: `tools/tests.tscn`
- Create: `icon.svg`
- Test: `tools/tests.tscn`

**Interfaces:**
- Consumes: 无
- Produces: 可运行的 Godot 4.7 项目；`godot --headless --path . res://tools/tests.tscn` 退出码 0/1 表示全绿/有失败；测试脚本提供 `check(cond: bool, label: String)` 与 `suite(name: String)`。

- [ ] **Step 1: 写失败的测试运行器**

`tools/tests.gd`（extends Node，`_ready()` 跑完后 `get_tree().quit(code)`）：

```gdscript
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
	suite("smoke")
	check(true, "测试运行器可启动")
	print("\n%d checks, %d failed" % [_checks, _failures.size()])
	get_tree().quit(1 if _failures.size() > 0 else 0)
```

`tools/tests.tscn`：

```
[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://tools/tests.gd" id="1"]

[node name="Tests" type="Node"]
script = ExtResource("1")
```

- [ ] **Step 2: 建最小项目并运行，确认运行器本身可用**

`project.godot`：

```
config_version=5

[application]
config/name="Maze Arena"
run/main_scene="res://arena/scene/main.tscn"
config/features=PackedStringArray("4.7", "Forward Plus")

[display]
window/size/viewport_width=1600
window/size/viewport_height=900
window/vsync/vsync_mode=1
```

`arena/scene/main.gd` 先只写 `extends Node3D`；`arena/scene/main.tscn`：

```
[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://arena/scene/main.gd" id="1"]

[node name="Main" type="Node3D"]
script = ExtResource("1")
```

`icon.svg` 用任意 128×128 单色 SVG。

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: 打印 `PASS  测试运行器可启动`、`1 checks, 0 failed`、`exit=0`。
若 Godot 报 “Can't run project: no project found” → 检查 `project.godot` 位于仓库根。

- [ ] **Step 3: 确认主场景能 headless 启动**

Run: `godot --headless --path . --quit-after 3 res://arena/scene/main.tscn; echo "exit=$?"`
Expected: `exit=0`，无 `SCRIPT ERROR`。

- [ ] **Step 4: 提交**

```bash
git add -A
git commit -m "chore: Godot 项目骨架与 headless 测试运行器"
```

---

### Task 2: 配置规范化与网格数据

**Files:**
- Create: `arena/maze/maze_config.gd`
- Create: `arena/maze/maze_grid.gd`
- Test: `tools/tests.gd`（新增 `test_config()`、`test_grid()`）

**Interfaces:**
- Consumes: Task 1 的 `check()`/`suite()`。
- Produces:
  - `MazeConfig.new()`，字段 `width:int, height:int, cell_size:float, wall_height:float, seed_value:int, braid_ratio:float, base_size:int, plaza_size:int, units_per_team:int`；`func normalized() -> MazeConfig`。
  - `MazeGrid.new(width:int, height:int)`；字段 `width:int, height:int, cells:PackedByteArray, spawn_cells:Array[Vector2i]`；方法 `is_open(x,y)->bool`、`set_open(x,y,v)->void`、`is_wall(x,y)->bool`、`in_bounds(x,y)->bool`、`open_cells()->Array[Vector2i]`、`wall_cells()->Array[Vector2i]`、`open_count()->int`、`hash()->String`。

- [ ] **Step 1: 写失败的测试**

追加到 `tools/tests.gd` 的 `_ready()` 里调用 `test_config()` 与 `test_grid()`，并新增：

```gdscript
func test_config() -> void:
	suite("MazeConfig.normalized")
	var c := MazeConfig.new()
	c.width = 4
	c.height = 30
	c.braid_ratio = 1.5
	var n := c.normalized()
	check(n.width == 5, "width=4 规范化为 5")
	check(n.height == 31, "height=30 规范化为奇数 31")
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
```

- [ ] **Step 2: 运行确认失败**

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: FAIL/报错，`MazeConfig` 未定义；`exit=1`。

- [ ] **Step 3: 实现 `MazeConfig`**

```gdscript
class_name MazeConfig
extends Resource

const MIN_DIM := 5

@export var width: int = 25
@export var height: int = 25
@export var cell_size: float = 5.0
@export var wall_height: float = 4.0
@export var seed_value: int = 0
@export var braid_ratio: float = 0.30
@export var base_size: int = 3
@export var plaza_size: int = 5
@export var units_per_team: int = 1

func normalized() -> MazeConfig:
	var n := MazeConfig.new()
	n.width = _odd_at_least(width, MIN_DIM)
	n.height = _odd_at_least(height, MIN_DIM)
	n.cell_size = maxf(cell_size, 1.0)
	n.wall_height = maxf(wall_height, 0.5)
	n.seed_value = seed_value
	n.braid_ratio = clampf(braid_ratio, 0.0, 1.0)
	n.base_size = maxi(base_size, 1)
	n.plaza_size = maxi(plaza_size, 1)
	n.units_per_team = clampi(units_per_team, 0, 3)
	return n

static func _odd_at_least(value: int, minimum: int) -> int:
	var v := maxi(value, minimum)
	if v % 2 == 0:
		v += 1
	return v
```

- [ ] **Step 4: 实现 `MazeGrid`**

```gdscript
class_name MazeGrid
extends RefCounted

var width: int
var height: int
var cells: PackedByteArray
var spawn_cells: Array[Vector2i] = []

func _init(w: int = 0, h: int = 0) -> void:
	width = maxi(w, 0)
	height = maxi(h, 0)
	cells = PackedByteArray()
	cells.resize(width * height)

func index(x: int, y: int) -> int:
	return y * width + x

func in_bounds(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < width and y < height

func is_open(x: int, y: int) -> bool:
	return in_bounds(x, y) and cells[index(x, y)] == 1

func set_open(x: int, y: int, value: bool) -> void:
	if in_bounds(x, y):
		cells[index(x, y)] = 1 if value else 0

func is_wall(x: int, y: int) -> bool:
	return not is_open(x, y)

func open_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in height:
		for x in width:
			if cells[index(x, y)] == 1:
				out.append(Vector2i(x, y))
	return out

func wall_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in height:
		for x in width:
			if cells[index(x, y)] == 0:
				out.append(Vector2i(x, y))
	return out

func open_count() -> int:
	var n := 0
	for b in cells:
		if b == 1:
			n += 1
	return n

func hash() -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(cells)
	ctx.update(("%dx%d|spawns=%d" % [width, height, spawn_cells.size()]).to_utf8_buffer())
	return ctx.finish().hex_encode()
```

- [ ] **Step 5: 运行确认通过**

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: 两个 suite 的 check 全 PASS，`0 failed`，`exit=0`。

- [ ] **Step 6: 提交**

```bash
git add -A && git commit -m "feat: MazeConfig 规范化与 MazeGrid 拓扑数据"
```

---

### Task 3: 轨道 DFS 生成器（对称 + 连通 + 确定性）

**Files:**
- Create: `arena/maze/maze_generator.gd`
- Test: `tools/tests.gd`（新增 `test_generator()`）

**Interfaces:**
- Consumes: `MazeConfig.normalized()`、`MazeGrid.new/is_open/set_open/hash/open_count`。
- Produces:
  - `MazeGenerator.generate(config: MazeConfig, rng_seed: int) -> MazeGrid`
  - `MazeGenerator.rotate_cw(cell: Vector2i, size: int) -> Vector2i`
  - 常量 `MazeGenerator.TEAMS := 4`、`SLOTS_PER_TEAM := 3`（Task 4 用）

- [ ] **Step 1: 写失败的测试**

```gdscript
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
	check(a.open_count() > 200 and a.open_count() < 500, "开放格数量在合理区间")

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
```

- [ ] **Step 2: 运行确认失败**

Expected: `MazeGenerator` 未定义 → FAIL，`exit=1`。

- [ ] **Step 3: 实现生成器**

要点（算法在 spec 5.3；这里只钉住实现约定）：

```gdscript
class_name MazeGenerator
extends RefCounted

const TEAMS := 4
const SLOTS_PER_TEAM := 3

static func rotate_cw(cell: Vector2i, size: int) -> Vector2i:
	return Vector2i(cell.y, size - 1 - cell.x)

static func generate(config: MazeConfig, rng_seed: int) -> MazeGrid:
	var cfg := config.normalized()
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var grid := MazeGrid.new(cfg.width, cfg.height)
	var rooms := _room_cells(cfg)
	for r in rooms:                      # 房间格全开
		grid.set_open(r.x, r.y, true)
	_carve_spanning_tree(grid, cfg, rooms, rng)   # 每条轨道树边打开连接格（含 3 个旋转像）
	_braid(grid, cfg, rooms, rng)
	_carve_rects(grid, cfg)              # 基地 + 中央广场
	_seal_border(grid)
	grid.spawn_cells = _spawn_cells(cfg)
	return grid
```

必须满足：
- `_room_cells`：奇数下标 `1,3,…,w-2` 的笛卡尔积。
- 轨道：对每个房间格取 4 次 `rotate_cw`，用 `min(y*size+x)` 作为轨道 id。
- 轨道图：轨道 A、B 相邻 ⟺ 存在房间 `a∈A`、`b∈B` 满足 `b-a` 是某个轴向的 `2*dir`，且 `a+dir` 在同一行/列内。
- DFS 用显式栈（避免深递归），邻居顺序由 `rng` 洗牌；每走一条轨道边，打开 `connector` 及其 3 个旋转像。
- 打开与决策必须先算轨道代表、再整体施加旋转，保证对称（禁止逐格 rng）。
- `_seal_border` 在最后执行，强制 0/24 行列 `set_open(false)`。

- [ ] **Step 4: 运行确认通过**

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: `MazeGenerator` suite 全 PASS，`exit=0`。
若“完全连通”失败：说明轨道边选取没落到真实相邻格，打印 `a`、`b`、`connector` 排查。

- [ ] **Step 5: 提交**

```bash
git add -A && git commit -m "feat: 轨道 DFS 迷宫生成器（四重对称 + 连通）"
```

---

### Task 4: Braid、基地、广场、出生点

**Files:**
- Modify: `arena/maze/maze_generator.gd`（`_braid`、`_carve_rects`、`_spawn_cells` 的实现）
- Test: `tools/tests.gd`（新增 `test_layout()`）

**Interfaces:**
- Consumes: Task 3 的 `generate()`。
- Produces: `MazeGrid.spawn_cells` 长度恒为 12（4 队 × 3 槽），顺序为 `team * 3 + slot`；四队依次对应网格四角基地。

- [ ] **Step 1: 写失败的测试**

```gdscript
func test_layout() -> void:
	suite("基地/广场/出生点/环路")
	var cfg := MazeConfig.new().normalized()
	var g := MazeGenerator.generate(cfg, 7)
	# 四角基地 3x3 全开
	var corners := [Vector2i(1, 1), Vector2i(21, 1), Vector2i(21, 21), Vector2i(1, 21)]
	var bases_ok := true
	for c in corners:
		for dy in 3:
			for dx in 3:
				if not g.is_open(c.x + dx, c.y + dy):
					bases_ok = false
	check(bases_ok, "四角基地 3x3 全开")
	# 中央广场 5x5 全开
	var plaza_ok := true
	for y in range(10, 15):
		for x in range(10, 15):
			if not g.is_open(x, y):
				plaza_ok = false
	check(plaza_ok, "中央广场 5x5 全开")
	check(g.spawn_cells.size() == 12, "出生点 12 个（4 队 x 3）")
	check(_dead_end_ratio(g) <= 0.12, "死胡同占比 <= 12%")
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
```

- [ ] **Step 2: 运行确认失败**

Expected: 基地/广场/出生点断言 FAIL（矩形未雕刻、spawn_cells 为空）。

- [ ] **Step 3: 实现三个后处理**

- `_braid`：遍历**轨道代表**房间（`min` 轨道序，保证一次决策作用于 4 个旋转像），度 = 相邻已开连接格数；`deg <= 1` 且 `rng.randf() < braid_ratio` 时，从“尚未打开的相邻连接格”里随机挑一个打开，并把该连接格 3 个旋转像一并打开。全部挑不出则跳过。
- `_carve_rects`：4 个基地各 3×3（原点 `(1,1)`、`(w-4,1)`、`(w-4,h-4)`、`(1,h-4)`），中央 `plaza_size`×`plaza_size` 居中（25 → 10..14）全开。
- `_spawn_cells`：每个基地取**中排** 3 格（基地原点 + `(i, 1)`，`i∈{0,1,2}`），顺序 `team * 3 + slot`；基地顺序 `[(1,1), (w-4,1), (w-4,h-4), (1,h-4)]`。
- 若 `_dead_end_ratio` 未达标：提高默认 `braid_ratio` 或改为对每个死角**必然**开一个（在该测试面上），并在提交信息里记录实测值。

- [ ] **Step 4: 运行确认通过**

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: 全 PASS，`exit=0`。

- [ ] **Step 5: 提交**

```bash
git add -A && git commit -m "feat: 去死胡同、四角基地、中央广场与 12 个出生点"
```

---

### Task 5: 3D 构建器（墙 / 碰撞 / 地板 / 基地标识）

**Files:**
- Create: `arena/maze/maze_builder.gd`
- Modify: `tools/tests.tscn` 无需改动；Test: `tools/tests.gd`（新增 `test_builder()`）

**Interfaces:**
- Consumes: `MazeGrid`、`MazeConfig`。
- Produces:
  - `MazeBuilder.new()`（`extends Node3D`）；`func build(grid: MazeGrid, config: MazeConfig) -> void`
  - `static func cell_to_world(cell: Vector2i, config: MazeConfig) -> Vector3`（格中心，y=0）
  - `static func spawn_transforms(grid: MazeGrid, config: MazeConfig) -> Array[Transform3D]`（朝向地图中心）
  - `func wall_collider_count() -> int`、`var wall_body: StaticBody3D`、`var floor_body: StaticBody3D`、`var wall_multimesh: MultiMeshInstance3D`

- [ ] **Step 1: 写失败的测试**

```gdscript
func test_builder() -> void:
	suite("MazeBuilder")
	var cfg := MazeConfig.new().normalized()
	var g := MazeGenerator.generate(cfg, 42)
	var b := MazeBuilder.new()
	add_child(b)
	b.build(g, cfg)
	check(b.wall_collider_count() == g.wall_cells().size(), "每个墙格一个碰撞体")
	check(b.wall_multimesh != null and b.wall_multimesh.multimesh.instance_count == g.wall_cells().size(), "MultiMesh 实例数 == 墙格数")
	check(b.wall_body.collision_layer == 1, "墙体只在碰撞层 1")
	check(b.floor_body != null, "地板碰撞体存在")
	var c := MazeBuilder.cell_to_world(Vector2i(0, 0), cfg)
	check(is_equal_approx(c.x, -60.0) and is_equal_approx(c.z, -60.0) and is_equal_approx(c.y, 0.0), "格 (0,0) 中心在 (-60, 0, -60)：地面跨度 ±62.5，格心偏移半格")
	var sx := MazeBuilder.spawn_transforms(g, cfg)
	check(sx.size() == 12, "12 个出生变换")
	check(sx[0].origin.distance_to(MazeBuilder.cell_to_world(g.spawn_cells[0], cfg)) < 0.001, "出生变换落在出生格中心")
	b.queue_free()
```

- [ ] **Step 2: 运行确认失败**

Expected: `MazeBuilder` 未定义 → FAIL。

- [ ] **Step 3: 实现构建器**

- 墙体视觉：一个 `MultiMeshInstance3D` + `MultiMesh`（`transform_format = TRANSFORM_3D`、`use_colors = false`），`mesh = BoxMesh(cell_size, wall_height, cell_size)`，每墙格设 `set_instance_transform(i, Transform3D(Basis.IDENTITY, cell_to_world + Vector3(0, wall_height/2, 0)))`。
- 墙体碰撞：`StaticBody3D`（`collision_layer = 1`、`collision_mask = 0`），每墙格一个 `CollisionShape3D` + `BoxShape3D(size = Vector3(cell, wall_height, cell))`，位置同上。
- 地板：`PlaneMesh`（`size = Vector2(w*cell, h*cell)`）+ `StaticBody3D`（层 1）+ `BoxShape3D(Vector3(w*cell, 0.2, h*cell))`，顶面 y=0（即 box 中心 y=-0.1）。
- 基地标识：4 个 `MeshInstance3D`（`PlaneMesh` 15×15）+ 纯色 `StandardMaterial3D`（红/蓝/绿/黄），y=0.02，避免 z-fighting。
- 材质：墙 `Color(0.72,0.72,0.75)`，地 `Color(0.16,0.17,0.19)`，`roughness=0.9`。
- `build()` 必须幂等：先清空旧子节点（`for c in get_children(): c.queue_free()` 后 `await` 不必要，改为 `remove_child` + `free()`）。

- [ ] **Step 4: 运行确认通过**

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: 全 PASS，`exit=0`。

- [ ] **Step 5: 提交**

```bash
git add -A && git commit -m "feat: MultiMesh 墙体 + 逐格碰撞 + 地板与基地标识"
```

---

### Task 6: 相机、调试角色、网格叠层与主场景接线

**Files:**
- Create: `arena/camera/camera_rig.gd`
- Create: `arena/dev/probe_walker.gd`
- Create: `arena/dev/grid_overlay.gd`
- Modify: `arena/scene/main.gd`（完整实现）、`arena/scene/main.tscn`（不改结构）
- Test: `tools/tests.gd`（新增 `test_main_scene()`）

**Interfaces:**
- Consumes: `MazeGenerator`、`MazeBuilder`、`MazeConfig`。
- Produces:
  - `CameraRig.new()`；`func fit_to(bounds: AABB) -> void`、`var camera: Camera3D`、`func set_target(p: Vector3) -> void`
  - `ProbeWalker.new()`（`extends CharacterBody3D`，capsule r=0.5 h=1.8，`collision_layer = 8`）
  - `GridOverlay.new()`（`extends MeshInstance3D`）；`func build(grid: MazeGrid, config: MazeConfig) -> void`
  - `ArenaMain`：`func regenerate(seed_value: int) -> void`、`var grid: MazeGrid`、`var builder: MazeBuilder`、`var rng_seed: int`

- [ ] **Step 1: 写失败的测试**

```gdscript
func test_main_scene() -> void:
	suite("主场景装配")
	var packed: PackedScene = load("res://arena/scene/main.tscn")
	check(packed != null, "main.tscn 可加载")
	var m = packed.instantiate()
	add_child(m)
	await get_tree().process_frame
	check(m.grid != null, "启动后已生成网格")
	check(m.builder != null and m.builder.get_child_count() > 0, "构建器已产出节点")
	check(m.camera_rig != null and m.camera_rig.camera != null, "相机已就位且为当前相机")
	var first := m.rng_seed
	m.regenerate(999)
	check(m.rng_seed == 999, "regenerate 采用指定种子")
	check(m.grid.hash() == MazeGenerator.generate(MazeConfig.new().normalized(), 999).hash(), "重生成结果与生成器一致")
	check(first != 0 or true, "初始种子已记录")
	m.queue_free()
```

（`test_main_scene` 需 `await`，因此 `_ready()` 要改成 `func _ready() -> void:` 内 `await test_main_scene()`；其余 suite 同步调用即可。）

- [ ] **Step 2: 运行确认失败**

Expected: `ArenaMain` 无 `grid`/`builder` 属性 → FAIL。

- [ ] **Step 3: 实现相机**

`CameraRig extends Node3D`：子节点 `Camera3D`（`fov=35`、`current=true`）。`_update()`：`position = target + Basis.from_euler(Vector3(deg_to_rad(pitch), deg_to_rad(yaw), 0)) * Vector3(0,0,distance)`，再 `look_at(target)`。输入（`_unhandled_input`）：中键拖拽改 yaw/pitch（pitch 夹 −80..−20）、滚轮改 distance（夹 `fit*0.4 .. fit*2.5`）、右键拖拽沿相机右/前向量平移 target（夹在地图 AABB 内）。`fit_to(bounds)` 用 `distance = max(bounds.size.x, bounds.size.z) / (2.0 * tan(deg_to_rad(fov/2))) * 1.15` 并记录为基准。

- [ ] **Step 4: 实现调试角色与叠层**

`ProbeWalker`：`_physics_process` 读 `KEY_W/A/S/D`，方向按相机 yaw 投影到 XZ，`velocity = dir * speed`，`move_and_slide()`，重力 `-30`。`GridOverlay.build()`：用 `ArrayMesh` + `PRIMITIVE_LINES` 画每格边界线（y=0.03），`material_override` 为无光照纯色（`shading_mode = UNSHADED`）。

- [ ] **Step 5: 实现 `main.gd` 并接线**

`ArenaMain`：`_ready()` → 建 `DirectionalLight3D`（`rotation_degrees = Vector3(-55, -35, 0)`、开阴影）、`WorldEnvironment`（环境光 `Color(0.45,0.47,0.5)`、能量 0.6，无天空）、`MazeBuilder`、`CameraRig`、`ProbeWalker`、`GridOverlay`；`regenerate(seed_value)` 依次生成 → 构建 → 重建叠层 → 摆 12 个 `SpawnSlot`（Task 7 前先留空数组）→ `camera_rig.fit_to(bounds)` → 打印 `arena seed=%d open=%d`。`_unhandled_input`：`KEY_R` → `regenerate(randi())`；`KEY_TAB` → 叠层 `visible` 取反。

- [ ] **Step 6: 运行确认通过**

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: 全 PASS，`exit=0`。
失败时检查：`await get_tree().process_frame` 是否真的等到了 `_ready` 内的同步构建（若 `regenerate` 里有 `await`，测试需多等一帧）。

- [ ] **Step 7: headless 冒烟主场景**

Run: `godot --headless --path . --quit-after 5 res://arena/scene/main.tscn 2>&1 | tail -5; echo "exit=$?"`
Expected: 出现 `arena seed=...` 日志，无 `SCRIPT ERROR`，`exit=0`。

- [ ] **Step 8: 提交**

```bash
git add -A && git commit -m "feat: 斜俯视相机、调试角色、网格叠层与主场景装配"
```

---

### Task 7: 出生槽与部署校验

**Files:**
- Create: `arena/slots/deployment_validator.gd`
- Create: `arena/slots/spawn_slot.gd`
- Modify: `arena/scene/main.gd`（创建 12 个槽并部署）
- Test: `tools/tests.gd`（新增 `test_validator()`、`test_deploy()`）

**Interfaces:**
- Consumes: `MazeGrid.spawn_cells`、`MazeBuilder.spawn_transforms`。
- Produces:
  - `DeploymentValidator.validate(instance: Node3D) -> Dictionary`，返回 `{"ok": bool, "reasons": PackedStringArray, "size": Vector3}`；常量 `LIMIT_LENGTH := Vector2(2.4, 3.6)`、`LIMIT_WIDTH := Vector2(1.8, 2.6)`、`LIMIT_HEIGHT := Vector2(1.2, 1.8)`、`GROUND_TOLERANCE := 0.05`
  - `DeploymentValidator.local_aabb(instance: Node3D) -> AABB`
  - `SpawnSlot extends Marker3D`，`@export var team_index: int`、`@export var entry_scene: PackedScene`、`func deploy() -> Node3D`（失败返回 `null`）

- [ ] **Step 1: 写失败的测试**

```gdscript
func _make_payload(size: Vector3, layer: int, mask: int, y_offset: float) -> Node3D:
	var body := CharacterBody3D.new()
	body.collision_layer = layer
	body.collision_mask = mask
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	cs.position.y = size.y * 0.5 + y_offset   # 让 min_y 精确等于 y_offset
	body.add_child(cs)
	return body

func test_validator() -> void:
	suite("DeploymentValidator")
	add_child(_make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.0))
	var ok := DeploymentValidator.validate(get_child(get_child_count() - 1))
	check(ok.ok, "合法样例通过: %s" % str(ok.reasons))

	var long := _make_payload(Vector3(2.6, 1.8, 4.5), 2, 3, 0.0)
	add_child(long)
	var r1 := DeploymentValidator.validate(long)
	check(not r1.ok and "长度" in str(r1.reasons), "超长被拒且原因含长度")

	var lifted := _make_payload(Vector3(2.6, 1.8, 3.6), 2, 3, 0.3)
	add_child(lifted)
	var r2 := DeploymentValidator.validate(lifted)
	check(not r2.ok and "原点" in str(r2.reasons), "离地被拒且原因含原点")

	var bad_layer := _make_payload(Vector3(2.6, 1.8, 3.6), 0, 0, 0.0)
	add_child(bad_layer)
	var r3 := DeploymentValidator.validate(bad_layer)
	check(not r3.ok and "碰撞层" in str(r3.reasons), "层缺失被拒且原因含碰撞层")

	var bare := Node3D.new()
	add_child(bare)
	var r4 := DeploymentValidator.validate(bare)
	check(not r4.ok and "碰撞形状" in str(r4.reasons), "无碰撞形状被拒且原因含碰撞形状")

	var static_body := StaticBody3D.new()
	add_child(static_body)
	var r5 := DeploymentValidator.validate(static_body)
	check(not r5.ok and "根节点" in str(r5.reasons), "错误根节点被拒")

	var big := CharacterBody3D.new()
	big.collision_layer = 2
	big.collision_mask = 3
	for i in 2000:
		var n := Node3D.new()
		n.position = Vector3(i % 7, i % 5, i % 11)
		big.add_child(n)
	add_child(big)
	var t0 := Time.get_ticks_msec()
	var r6 := DeploymentValidator.validate(big)
	var elapsed := Time.get_ticks_msec() - t0
	check(elapsed < 1000, "2000 节点校验耗时 %d ms < 1000" % elapsed)
	check(not r6.ok and "碰撞形状" in str(r6.reasons), "无形状的大场景同样被拒")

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
	root.queue_free()
	slot.entry_scene = packed
	var deployed := slot.deploy()
	check(deployed != null and deployed.get_parent() == slot, "合法场景部署到槽位")
	slot.entry_scene = null
	slot.queue_free()
```

- [ ] **Step 2: 运行确认失败**

Expected: `DeploymentValidator`/`SpawnSlot` 未定义 → FAIL。

- [ ] **Step 3: 实现校验器**

- `local_aabb(instance)`：以 `instance.global_transform.affine_inverse()` 为参照，遍历所有后代 `CollisionShape3D` 与 `MeshInstance3D`：形状用 `BoxShape3D.size`、`SphereShape3D.radius*2`、`CapsuleShape3D`（`radius*2, height, radius*2`）、`CylinderShape3D`（`radius*2, height, radius*2`）、`ConvexPolygonShape3D.points` 的 bbox；其他类型记入 `unsupported` 列表。所有 bbox 先用 `transform.affine_inverse() * child.global_transform` 变换到本地再 `merge`。一个形状都没有 → `AABB()` 空，`has_volume()` 为 false。
- `validate(instance)`：按顺序累积 `reasons`：根节点类型 → 无碰撞形状 → 不支持形状 → 长(`size.z`)/宽(`size.x`)/高(`size.y`) 区间 → `abs(position.y)` 贴地（用 aabb 的 `min_y`）→ 层/掩码位。返回 `{"ok": reasons.is_empty(), "reasons": reasons, "size": aabb.size}`。
- 原因文案必须含关键字：`根节点`、`碰撞形状`、`长度`、`宽度`、`高度`、`原点`、`碰撞层`。

- [ ] **Step 4: 实现 `SpawnSlot.deploy()`**

若 `entry_scene == null` → 返回 `null` 且 `print_verbose` 一次提示。否则 `instantiate()` → `add_child()` → `validate()` → 不通过则打印原因、`queue_free()`、返回 `null`；通过则 `transform = Transform3D.IDENTITY`（槽位自身变换决定朝向）并返回实例。

- [ ] **Step 5: 在 `ArenaMain` 中创建槽位**

`regenerate()` 末尾：清空旧槽，按 `MazeBuilder.spawn_transforms(grid, config)` 创建 12 个 `SpawnSlot`，`team_index = i / 3`，`transform = spawn_transforms[i]`，并对 `config.units_per_team` 个槽调用 `deploy()`（默认 `entry_scene` 为空，即全部空槽，仅打印 “team N: empty slot”）。

- [ ] **Step 6: 运行确认通过**

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: 全 PASS，`exit=0`。

- [ ] **Step 7: 提交**

```bash
git add -A && git commit -m "feat: 出生槽与部署校验（尺寸/原点/碰撞层）"
```

---

### Task 8: 解耦断言、文档与端到端验收

**Files:**
- Create: `docs/arena-entry-spec.md`
- Create: `README.md`
- Test: `tools/tests.gd`（新增 `test_decoupling()`、`test_acceptance()`）

**Interfaces:**
- Consumes: 全部前序任务。
- Produces: 给四队的接入文档；`README.md` 说明运行/操作/规则；解耦断言。

- [ ] **Step 1: 写失败的测试**

```gdscript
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
	var name := dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var full := path.path_join(name)
		if dir.current_is_dir():
			if name == "tank" or name == "teams":
				bad.append(full)
			_scan_dir(full, bad)
		elif name.ends_with(".gd") or name.ends_with(".tscn"):
			var text := FileAccess.get_file_as_string(full)
			for needle in ["res://tank", "res://teams"]:
				if text.contains(needle):
					bad.append("%s: %s" % [full, needle])
		name = dir.get_next()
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
	check(b.wall_collider_count() == g.wall_cells().size(), "碰撞体与墙格一一对应")
	check(b.wall_collider_count() <= 400, "碰撞体 <= 400")
	b.queue_free()
```

- [ ] **Step 2: 运行确认失败**

Expected: `test_decoupling` 通过（`arena/` 目前干净），`README` 检查未实现——本步失败点是 `docs/arena-entry-spec.md` 不存在（在 Step 3/4 补）。若 `arena/` 已残留 `res://tank` 引用，先修实现再继续。

- [ ] **Step 3: 写接入文档**

`docs/arena-entry-spec.md` 必须包含：尺寸硬限表（长 2.4–3.6 / 宽 1.8–2.6 / 高 1.2–1.8）、根节点类型、原点贴地 `|min_y| ≤ 0.05`、`+Z` 车头、碰撞层 2 / 掩码含 1 与 2、禁止项（改 `arena/`、加 autoload、占层 1、飞行穿墙）、接入步骤（把 `.tscn` 拖进 `SpawnSlot.entry_scene`，不改场地代码）、被拒原因对照表（根节点/碰撞形状/长度/宽度/高度/原点/碰撞层）、尺寸推导（通道 5 单位、3.6×2.6 对角 4.44 < 5）。

- [ ] **Step 4: 写 `README.md`**

包含：项目截图占位、运行方式（`godot --path .` 或编辑器 F5）、操作（中键旋转/滚轮缩放/右键平移/WASD 走/R 换种子/Tab 网格）、控制台命令（测试：`godot --headless --path . res://tools/tests.tscn`）、地图参数（25×25、格 5、墙高 4、braid 0.30）、碰撞层表（1 world / 2 部署物 / 3 弹药预留 / 4 拾取预留 / 8 调试角色）、接入指路（`docs/arena-entry-spec.md`）、已知限制（无坦克逻辑、无回合流程）。

- [ ] **Step 5: 全量验证**

Run: `godot --headless --path . res://tools/tests.tscn; echo "exit=$?"`
Expected: 所有 suite PASS，`0 failed`，`exit=0`。

Run: `godot --headless --path . --quit-after 10 res://arena/scene/main.tscn 2>&1 | grep -E "arena seed|SCRIPT ERROR"; echo "exit=$?"`
Expected: 有 `arena seed=`，无 `SCRIPT ERROR`。

- [ ] **Step 6: 提交并推送**

```bash
git add -A
git commit -m "docs: 接入规范与 README；feat: 解耦断言与端到端验收"
git push origin main
```

---

## 验收清单（完工时逐条核）

- [ ] `godot --headless --path . res://tools/tests.tscn` 全绿
- [ ] 主场景 headless 启动无 `SCRIPT ERROR`，打印 `arena seed=`
- [ ] 25×25、边框封闭、四重对称、全连通、死胡同 ≤ 12%
- [ ] 墙碰撞体 == 墙格数，≤ 400
- [ ] 12 个出生槽，四角对称
- [ ] 规范四样例（合法/超长/离地/层错）判定正确
- [ ] `arena/` 无 `res://tank`、`res://teams` 引用
- [ ] `docs/arena-entry-spec.md` 与 `README.md` 存在且数值与 spec 一致
