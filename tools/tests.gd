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
	print("\n%d checks, %d failed" % [_checks, _failures.size()])
	get_tree().quit(1 if _failures.size() > 0 else 0)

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
