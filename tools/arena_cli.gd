class_name ArenaCli
extends Node

## 场地交付入口（无头）：解析命令行 → 生成场地 → 输出机器可读清单 → 退出。
##
## 这是"把地图交给四支队伍"的标准通道：同一个 seed 在任何机器上得到同一张图，
## 清单里的出生点/边界/规则数字就是各队共享的客观事实。
##
## 用法（`--` 之后的参数才是我们的）：
##   godot --headless --path . res://tools/arena_cli.tscn -- --seed=7 --json=out.json
## 单条命令入口见 tools/launch.sh。

const ARENA_SCENE := "res://arena/scene/main.tscn"
## 打印清单时加的前缀，方便从引擎日志里 grep 出来。
const JSON_PREFIX := "ARENA_JSON "
## 合法键白名单：拼错必须能发现，不能被静默忽略（否则 seed 拼错就变成随机图）
const KNOWN_KEYS: Array[String] = [
	"seed", "size", "width", "height", "cell_size", "wall_height", "braid",
	"base_size", "plaza_size", "units_per_team", "frames", "json", "strict", "quiet", "help",
]

const HELP := """
场地交付入口（无头）

  参数                含义                                      默认
  --seed=INT          地图种子（同种子必得同图）                 随机
  --size=INT          正方形边长（格），会规范化为 >=9 的奇数     25
  --cell_size=FLOAT   单格世界尺寸                            5.0
  --wall_height=FLOAT 墙高                                   4.0
  --braid=FLOAT       打环比例 0..1（降低死胡同）               0.30
  --base_size=INT     基地区域边长（奇数）                      3
  --plaza_size=INT    中央广场边长                             5
  --units_per_team=INT 每队实例化的槽位数 1..3                  1
  --frames=INT        打印清单前等待的物理帧数                  2
  --json=PATH         把清单写入文件
  --strict            有任何单位被拒绝、或一台都没部署成功时退出码 1（CI 用）
  --quiet             不打印人读摘要，只输出 ARENA_JSON 行
  --help              显示本帮助

示例
  godot --headless --path . res://tools/arena_cli.tscn -- --seed=42 --json=/tmp/arena.json
"""

## 把 `--k=v` / `--flag` 解析成 {String: String}；非 `--` 开头的参数忽略。
static func parse_args(argv: PackedStringArray) -> Dictionary:
	var out := {}
	for raw in argv:
		var a := String(raw)
		if not a.begins_with("--"):
			continue
		var key := a.substr(2)
		var value := "1"
		var eq := key.find("=")
		if eq >= 0:
			value = key.substr(eq + 1)
			key = key.substr(0, eq)
		if key.is_empty():
			continue
		out[key] = value
	return out

func _ready() -> void:
	var args := parse_args(OS.get_cmdline_user_args())
	if args.has("help"):
		print(HELP)
		get_tree().quit(0)
		return
	var quiet := args.has("quiet")
	var strict := args.has("strict")

	# 拼错的参数必须吵出来：静默忽略会让 --seed 写错变成随机图，评测就无法复现
	var unknown: Array[String] = []
	for key in args.keys():
		if not KNOWN_KEYS.has(str(key)):
			unknown.append("--%s" % key)
	if not unknown.is_empty():
		printerr("未知参数（已忽略）: %s；合法参数见 --help" % ", ".join(PackedStringArray(unknown)))
		if strict:
			printerr("--strict 模式下不接受未知参数，退出")
			get_tree().quit(2)
			return

	var arena: ArenaMain = load(ARENA_SCENE).instantiate() as ArenaMain
	if arena == null:
		printerr("入口错误：无法实例化 %s" % ARENA_SCENE)
		get_tree().quit(2)
		return
	# 覆盖必须发生在入树（_ready → regenerate）之前，否则会用默认参数先生成一遍。
	arena.apply_overrides(args)
	add_child(arena)

	var frames := maxi(int(args.get("frames", "2")), 1)
	for i in frames:
		await get_tree().physics_frame

	var info: Dictionary = arena.describe()
	if not info.has("grid"):
		printerr("入口错误：场地清单生成失败（见上方 SCRIPT ERROR）")
		get_tree().quit(2)
		return
	var line := JSON.stringify(info, "", false)
	print(JSON_PREFIX + line)

	if not quiet:
		var grid: Dictionary = info["grid"]
		var units: Dictionary = info["units"]
		print("场地 %dx%d seed=%d 开放格=%d 墙=%d 半边长=%.1f" % [
			int(grid["width"]), int(grid["height"]), int(info["seed"]),
			int(grid["open_cells"]), int(grid["wall_cells"]),
			float((info["world"] as Dictionary)["half_extent"]),
		])
		print("出生位 %d 个（4 队 × %d），已部署 %d 台，被拒 %d 台" % [
			(info["spawns"] as Array).size(), int((info["world"] as Dictionary)["units_per_team"]),
			int(units["deployed"]), int(units["rejected"]),
		])

	var path := String(args.get("json", ""))
	if not path.is_empty():
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			printerr("清单写入失败 %s: %s" % [path, error_string(FileAccess.get_open_error())])
			get_tree().quit(2)
			return
		f.store_string(line)
		f.close()
		if not quiet:
			print("清单已写入 ", path)

	if strict:
		var units: Dictionary = info["units"]
		var rejected := int(units["rejected"])
		var deployed := int(units["deployed"])
		if rejected > 0:
			printerr("--strict: 有 %d 台被拒绝部署" % rejected)
			get_tree().quit(1)
			return
		if deployed == 0:
			printerr("--strict: 一台都没部署成功（槽位是空的？）")
			get_tree().quit(1)
			return
	get_tree().quit(0)
