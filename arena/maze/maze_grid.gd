class_name MazeGrid
extends RefCounted

var width: int
var height: int
var cells: PackedByteArray
var spawn_cells: Array[Vector2i] = []
var base_rects: Array[Rect2i] = []
var plaza_rect: Rect2i = Rect2i()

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
	ctx.update(("%dx%d" % [width, height]).to_utf8_buffer())
	var spawn_bytes := PackedInt32Array()
	for c in spawn_cells:
		spawn_bytes.append(c.x)
		spawn_bytes.append(c.y)
	# 空缓冲喂给 HashingContext 会打一条引擎错误（哈希本身不变），先挡掉保持日志干净。
	if spawn_bytes.size() > 0:
		ctx.update(spawn_bytes.to_byte_array())
	return ctx.finish().hex_encode()
