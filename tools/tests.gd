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
