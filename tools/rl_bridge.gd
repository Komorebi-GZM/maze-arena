extends Node

## 训练桥（Godot 侧）：把 TankEnv 暴露成 **TCP + 行分隔 JSON**，让 Python 侧（SB3 等）驱动。
##
##   godot --headless --fixed-fps 60 --path . res://tools/rl_bridge.tscn -- --port=11008 --repeat=4
##
## 报文（每行一个 JSON）：
##   客户端 → 服务端  {"cmd":"reset","seed":0}             seed=0 换随机图，>0 固定图
##                    {"cmd":"step","action":[t,s,tur,fire]}
##                    {"cmd":"close"}
##   服务端 → 客户端  {"obs":[...],"reward":0.0,"terminated":false,"truncated":false,"info":{...}}
##                    reset 只回 {"obs":[...],"info":{...}}
##                    {"error":"..."} 表示这条命令失败
##
## 单连接、单智能体。四条连接 = 四队各自训练，互不影响。
##
## 出生位（v0.2.4 修）：默认 `--spawn=<team>`，**与比赛同一 slot**（一队一车时 team i 站 slot i）。
## v0.2.3 及以前用的是 `team*3`（那是"一队三车"的槽位约定），与 `teams/final.json` 的一车制不符，
## 导致 Bravo/Charlie/Delta 在自己永远站不到的出生点上学路线。
##
## 对手（v0.2.4 新）：`--opponent_scene=res://teams/alpha/tank.tscn` 会把这支真车放进对角 slot，
## 带自己的 AI 与你对打；不给则仍是"无对手"单机环境。注意对手车只读它自己的 spec，
## 训练侧看不到额外信息，公平性不变。

const PORT_DEFAULT := 11008
const ARENA_SCENE := "res://arena/scene/main.tscn"

var _server: TCPServer
var _peer: StreamPeerTCP
var _buffer := ""
var _closing := false
var _env: TankEnv
var _arena: ArenaMain
var _port := PORT_DEFAULT
var _repeat := 4
var _team := 0
var _seed := 0
var _spec_path := ""
var _spawn := -1
var _opponent_scene := ""
var _opponent: TankAgent

func _ready() -> void:
	var args := ArenaCli.parse_args(OS.get_cmdline_user_args())
	_port = int(args.get("port", str(PORT_DEFAULT)))
	_repeat = maxi(int(args.get("repeat", "4")), 1)
	_team = clampi(int(args.get("team", "0")), 0, 3)
	_seed = int(args.get("seed", "0"))
	_spec_path = String(args.get("spec", ""))
	_spawn = int(args.get("spawn", "-1"))
	_opponent_scene = String(args.get("opponent_scene", ""))

	_arena = load(ARENA_SCENE).instantiate() as ArenaMain
	var overrides := {"seed": _seed}
	if args.has("size"):
		overrides["size"] = int(args["size"])
	_arena.apply_overrides(overrides)
	add_child(_arena)
	await get_tree().process_frame

	var spec := TankSpec.new()
	if not _spec_path.is_empty():
		var loaded = load(_spec_path)
		if loaded is TankSpec:
			spec = loaded
	_env = TankEnv.new()
	_env.action_repeat = _repeat
	add_child(_env)
	var spawn_index := _spawn if _spawn >= 0 else _team
	_env.configure(_arena, spec, _team, spawn_index, null)
	if not _opponent_scene.is_empty():
		_spawn_scene_opponent(_opponent_scene)

	_server = TCPServer.new()
	var err := _server.listen(_port, "127.0.0.1")
	if err != OK:
		printerr("端口 %d 监听失败: %s" % [_port, error_string(err)])
		get_tree().quit(2)
		return
	print("RL_BRIDGE_READY port=%d repeat=%d obs=%d act=%d" % [
		_port, _repeat, int(_env.observation_space()["size"]), TankEnv.ACTION_DIM])
	_loop()

func _loop() -> void:
	while not _closing:
		if _peer == null:
			if _server.is_connection_available():
				_peer = _server.take_connection()
				print("RL_BRIDGE_CONNECTED")
			else:
				await get_tree().process_frame
			continue

		_peer.poll()
		var status := _peer.get_status()
		if status != StreamPeerTCP.STATUS_CONNECTED:
			_peer = null
			_buffer = ""
			print("RL_BRIDGE_DISCONNECTED")
			continue

		var line := _take_line()
		if line.is_empty():
			await get_tree().process_frame
			continue
		await _handle(line)

	get_tree().quit(0)

func _handle(line: String) -> void:
	var parsed = JSON.parse_string(line)
	if not (parsed is Dictionary):
		_send({"error": "bad json"})
		return
	var msg: Dictionary = parsed
	match str(msg.get("cmd", "")):
		"reset":
			var seed_value := int(msg.get("seed", -1))
			if seed_value > 0:
				_env.reset(seed_value)
			else:
				_env.reset()
			_reset_opponent()
			_send({"obs": Array(_env.agent.observation_vector()), "info": _env.info()})
		"step":
			var action = msg.get("action", [0.0, 0.0, 0.0, 0.0])
			var t: Dictionary = await _env.step(action)
			_send({
				"obs": Array(t["observation"]),
				"reward": float(t["reward"]),
				"terminated": bool(t["terminated"]),
				"truncated": bool(t["truncated"]),
				"info": t["info"],
			})
		"close":
			_send({"ok": true})
			_closing = true
		_:
			_send({"error": "unknown cmd"})

func _spawn_scene_opponent(path: String) -> void:
	var packed = load(path)
	if not (packed is PackedScene):
		printerr("RL_BRIDGE_OPPONENT_FAIL 载入失败: %s" % path)
		return
	var unit = (packed as PackedScene).instantiate()
	if not (unit is TankAgent):
		printerr("RL_BRIDGE_OPPONENT_FAIL 根节点不是 TankAgent: %s" % path)
		unit.queue_free()
		return
	var team := (_team + 2) % 4
	var transforms: Array = MazeBuilder.spawn_transforms(_arena.grid, _arena.config)
	if transforms.is_empty():
		printerr("RL_BRIDGE_OPPONENT_FAIL 场地没有出生点")
		unit.queue_free()
		return
	var idx := clampi(team, 0, transforms.size() - 1)
	_arena.add_child(unit)
	var tf: Transform3D = transforms[idx]
	unit.global_position = tf.origin
	unit.rotation = Vector3(0.0, tf.basis.get_euler().y, 0.0)
	_opponent = unit as TankAgent
	var reg := {}
	if _arena.combat != null:
		reg = _arena.combat.register_unit(unit, team)
		_arena.combat.clear_protection(unit)
	print("RL_BRIDGE_OPPONENT path=%s team=%d spawn=%d ok=%s" % [
		path, team, idx, str(reg.get("ok", false))])

func _reset_opponent() -> void:
	# 每回合都把自己摆回对角出生点并满血：否则新种子重生成迷宫后，它会卡在旧坐标的墙里
	if _opponent == null or not is_instance_valid(_opponent):
		return
	var transforms: Array = MazeBuilder.spawn_transforms(_arena.grid, _arena.config)
	if transforms.is_empty():
		return
	var team := (_team + 2) % 4
	var tf: Transform3D = transforms[clampi(team, 0, transforms.size() - 1)]
	_opponent.reset_to(tf.origin, tf.basis.get_euler().y)
	_opponent.clear_external_action()
	if _arena.combat != null:
		_arena.combat.register_unit(_opponent, team)
		_arena.combat.clear_protection(_opponent)
	print("RL_BRIDGE_OPPONENT_RESET pos=%s" % str(_opponent.global_position.round()))

func _take_line() -> String:
	var available := _peer.get_available_bytes()
	if available <= 0:
		return ""
	var chunk := _peer.get_utf8_string(available)
	_buffer += chunk
	var idx := _buffer.find("\n")
	if idx < 0:
		return ""
	var line := _buffer.substr(0, idx).strip_edges()
	_buffer = _buffer.substr(idx + 1)
	return line

func _send(payload: Dictionary) -> void:
	if _peer == null:
		return
	_peer.put_data((JSON.stringify(payload, "", false) + "\n").to_utf8_buffer())
