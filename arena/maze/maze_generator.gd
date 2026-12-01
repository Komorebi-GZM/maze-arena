class_name MazeGenerator
extends RefCounted

const TEAMS := 4
const SLOTS_PER_TEAM := 3
const MAX_DEAD_END_RATIO := 0.12
const DIRS: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]

## 纯函数：给定配置与种子，产出确定性的四重对称迷宫网格。
static func generate(config: MazeConfig, rng_seed: int) -> MazeGrid:
	if config == null:
		push_error("MazeGenerator.generate: config 为 null")
		return MazeGrid.new(9, 9)
	var cfg := config.normalized()
	var size := _square_size(cfg)
	if size != cfg.width or size != cfg.height:
		push_warning("MazeConfig 非正方形，已按 %dx%d 生成" % [size, size])
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var grid := MazeGrid.new(size, size)
	var rooms := _room_cells(size)
	for r in rooms:
		grid.set_open(r.x, r.y, true)
	_carve_spanning_tree(grid, size, rooms, rng)
	_braid(grid, size, rooms, cfg.braid_ratio, rng)
	_guarantee_dead_ends(grid, size, rooms, cfg.braid_ratio, rng)
	_carve_rects(grid, size, cfg)
	_seal_border(grid, size)
	grid.spawn_cells = _spawn_cells(size, cfg.base_size)
	_assert_spawns(grid)
	return grid

## 绕中心顺时针 90°：R(x,y) = (y, size-1-x)
static func rotate_cw(cell: Vector2i, size: int) -> Vector2i:
	return Vector2i(cell.y, size - 1 - cell.x)

static func _square_size(cfg: MazeConfig) -> int:
	var s := maxi(cfg.width, cfg.height)
	if s % 2 == 0:
		s += 1
	return s

static func _room_cells(size: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in range(1, size - 1, 2):
		for x in range(1, size - 1, 2):
			out.append(Vector2i(x, y))
	return out

static func _is_room(c: Vector2i, size: int) -> bool:
	return c.x >= 1 and c.y >= 1 and c.x <= size - 2 and c.y <= size - 2 \
		and c.x % 2 == 1 and c.y % 2 == 1

static func _orbit_key(c: Vector2i, size: int) -> int:
	var best := c
	var cur := c
	for i in 3:
		cur = rotate_cw(cur, size)
		if cur.y * size + cur.x < best.y * size + best.x:
			best = cur
	return best.y * size + best.x

static func _carve_connector(grid: MazeGrid, connector: Vector2i, size: int) -> void:
	var c := connector
	for i in 4:
		grid.set_open(c.x, c.y, true)
		c = rotate_cw(c, size)

## 在轨道图上跑随机化 DFS：每条树边打开一个连接格及其全部旋转像。
static func _carve_spanning_tree(grid: MazeGrid, size: int, rooms: Array[Vector2i], rng: RandomNumberGenerator) -> void:
	var orbit_of := {}
	var orbit_rep := {}
	for r in rooms:
		var k := _orbit_key(r, size)
		orbit_of[r.y * size + r.x] = k
		if not orbit_rep.has(k):
			orbit_rep[k] = r
	var adj := {}
	for k in orbit_rep:
		var r: Vector2i = orbit_rep[k]
		var list: Array = []
		for d in DIRS:
			var mid: Vector2i = r + d
			var tgt: Vector2i = r + d * 2
			if not _is_room(tgt, size):
				continue
			var tk: int = orbit_of[tgt.y * size + tgt.x]
			if tk == k:
				continue
			list.append({"to": tk, "connector": mid})
		adj[k] = list
	var start := _orbit_key(Vector2i(1, 1), size)
	var visited := {start: true}
	var stack: Array[int] = [start]
	while not stack.is_empty():
		var cur: int = stack[stack.size() - 1]
		var options: Array = []
		for e in adj.get(cur, []):
			if not visited.has(e["to"]):
				options.append(e)
		if options.is_empty():
			stack.pop_back()
			continue
		var e: Dictionary = options[rng.randi_range(0, options.size() - 1)]
		_carve_connector(grid, e["connector"], size)
		visited[e["to"]] = true
		stack.append(e["to"])

## 死胡同是"策略性质量"目标：随机种子偶尔会超阈值，这里确定性地补刀直到达标。
static func _guarantee_dead_ends(grid: MazeGrid, size: int, rooms: Array[Vector2i], ratio: float, rng: RandomNumberGenerator) -> void:
	var pass_ratio := ratio
	for i in 8:
		if _dead_end_ratio(grid, rooms) <= MAX_DEAD_END_RATIO:
			return
		_braid(grid, size, rooms, pass_ratio, rng)
		pass_ratio = 1.0

static func _dead_end_ratio(grid: MazeGrid, rooms: Array[Vector2i]) -> float:
	if rooms.is_empty():
		return 0.0
	var dead := 0
	for r in rooms:
		if _room_degree(grid, r) <= 1:
			dead += 1
	return float(dead) / float(rooms.size())

static func _assert_spawns(grid: MazeGrid) -> void:
	for c in grid.spawn_cells:
		if not grid.in_bounds(c.x, c.y) or not grid.is_open(c.x, c.y):
			push_error("出生点非法（越界或位于墙内）: %s" % str(c))

static func _room_degree(grid: MazeGrid, r: Vector2i) -> int:
	var deg := 0
	for d in DIRS:
		if grid.is_open(r.x + d.x, r.y + d.y):
			deg += 1
	return deg

## 死胡同按 braid_ratio 概率打通，保持四重对称（只对轨道代表决策一次）。
static func _braid(grid: MazeGrid, size: int, rooms: Array[Vector2i], ratio: float, rng: RandomNumberGenerator) -> void:
	var reps: Array[Vector2i] = []
	for r in rooms:
		if _orbit_key(r, size) == r.y * size + r.x:
			reps.append(r)
	reps.sort()
	for r in reps:
		if _room_degree(grid, r) > 1:
			continue
		if rng.randf() >= ratio:
			continue
		var candidates: Array[Vector2i] = []
		for d in DIRS:
			var mid: Vector2i = r + d
			var tgt: Vector2i = r + d * 2
			if not _is_room(tgt, size):
				continue
			if grid.is_open(mid.x, mid.y):
				continue
			candidates.append(mid)
		if candidates.is_empty():
			continue
		_carve_connector(grid, candidates[rng.randi_range(0, candidates.size() - 1)], size)

static func _base_origins(size: int, b: int) -> Array[Vector2i]:
	return [
		Vector2i(1, 1),
		Vector2i(size - 1 - b, 1),
		Vector2i(size - 1 - b, size - 1 - b),
		Vector2i(1, size - 1 - b),
	]

static func _carve_rects(grid: MazeGrid, size: int, cfg: MazeConfig) -> void:
	var b := clampi(cfg.base_size, 1, (size - 3) / 2)
	grid.base_rects.clear()
	for o in _base_origins(size, b):
		var rect := Rect2i(o, Vector2i(b, b))
		grid.base_rects.append(rect)
		_fill(grid, rect)
	var plaza := _plaza_rect(size, cfg, b)
	grid.plaza_rect = plaza
	_fill(grid, plaza)

## 广场必须与 size 同奇偶，否则矩形不以中心为不动点，四重对称会被打破。
static func _plaza_rect(size: int, cfg: MazeConfig, base_size: int) -> Rect2i:
	var p := maxi(cfg.plaza_size, 1)
	if p % 2 != size % 2:
		p += 1
	var limit := maxi(size - 2 * (base_size + 2), 1)
	p = mini(p, limit)
	if p % 2 != size % 2 and p > 1:
		p -= 1
	p = maxi(p, 1)
	var origin := (size - p) / 2
	return Rect2i(Vector2i(origin, origin), Vector2i(p, p))

static func _fill(grid: MazeGrid, rect: Rect2i) -> void:
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			grid.set_open(x, y, true)

static func _seal_border(grid: MazeGrid, size: int) -> void:
	for i in size:
		grid.set_open(i, 0, false)
		grid.set_open(i, size - 1, false)
		grid.set_open(0, i, false)
		grid.set_open(size - 1, i, false)

## 每队 3 个出生位，落在基地「朝向中心的内侧边」，四队互为旋转像。
static func _spawn_cells(size: int, base_size: int) -> Array[Vector2i]:
	var b := clampi(base_size, 1, (size - 3) / 2)
	var origins := _base_origins(size, b)
	var out: Array[Vector2i] = []
	for idx in origins.size():
		var o: Vector2i = origins[idx]
		var start := maxi((b - SLOTS_PER_TEAM) / 2, 0)
		for i in SLOTS_PER_TEAM:
			var offset := start + i
			var p := o
			match idx:
				0:
					p = Vector2i(o.x + b - 1, o.y + offset)
				1:
					p = Vector2i(o.x + offset, o.y + b - 1)
				2:
					p = Vector2i(o.x, o.y + offset)
				_:
					p = Vector2i(o.x + offset, o.y)
			out.append(p)
	return out
