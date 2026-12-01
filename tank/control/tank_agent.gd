class_name TankAgent
extends CharacterBody3D

## 可部署的坦克骨架：**模型 + 感知 + 运动执行 + 一个空的决策钩子**。
##
## 它自己不含任何战术。四队要做的只有两件事：
##   1. 换 `spec`（数字，走 TankLimits 公平契约）；
##   2. 覆盖 `_decide(obs)`（逻辑，想怎么写就怎么写）。
## RL 侧不覆盖任何东西，直接用 `apply_external_action()` 写动作、读 `observation_vector()`。
##
## 生命周期：`_ready` 装配模型 → 每物理帧 扫描 → 决策 → 执行。
## 场地裁判在 `_physics_process` 里于本节点之后运行，因此超速/瞬移会被当场纠正。

@export var spec: TankSpec
@export var team_color := Color(0.74, 0.76, 0.80)

## 装配句柄：{"layout", "turret_pivot", "muzzle", "tracks", "colliders"}
var handle: Dictionary = {}
var sensors := TankSensors.new()
## 最近一帧的观测（原始字典，便于人类调试）
var observation: Dictionary = {}
## 最近一帧真正执行的动作（已 sanitize）
var last_action: Dictionary = {}
## 最近一帧的运动/开火结果
var move_result: Dictionary = {}
## 外部策略写入的动作（RL/脚本遥控）；非空时优先于 `_decide`
var external_action: Dictionary = {}
var tick := 0
var last_event: Dictionary = {}
## 是否已被裁判判定阵亡（节点可能已被队列释放，故单独记一个稳定标志）
var destroyed := false

func _ready() -> void:
	# 复制一份：同一个 .tres 可能被多台车引用，运行时调参不能互相污染
	if spec != null:
		spec = spec.duplicate(true) as TankSpec
	else:
		spec = TankSpec.new()
	collision_layer = 2
	collision_mask = 1 | 2
	handle = TankModelBuilder.attach(self, spec, team_color)
	_after_build()

## 子类钩子：装配完成后的一次性初始化
func _after_build() -> void:
	pass

func _physics_process(delta: float) -> void:
	tick += 1
	var turret: Node3D = handle.get("turret_pivot")
	var muzzle: Node3D = handle.get("muzzle")
	observation = sensors.scan(self, spec, turret)
	observation["combat"] = combat_state()
	observation["objective"] = _objective_state()
	last_action = TankControl.sanitize(_decide(observation))
	move_result = TankMover.apply(self, last_action, spec, delta, turret, muzzle)

## ================= 作战逻辑缝 =================
## 覆盖这里实现你的战术。obs 结构见 TankSensors.scan() 与 observation_vector()。
func _decide(obs: Dictionary) -> Dictionary:
	if not external_action.is_empty():
		return external_action
	return TankControl.idle()

## 外部策略（RL / 遥控）驱动：粘性动作，直到下一次写入
func apply_external_action(action) -> void:
	external_action = TankControl.sanitize(action)

func clear_external_action() -> void:
	external_action = {}

## 观测向量（定长，供 RL 的 Box 空间）
func observation_vector() -> PackedFloat32Array:
	if observation.is_empty():
		observation = sensors.scan(self, spec, handle.get("turret_pivot"))
		observation["combat"] = combat_state()
	if not observation.has("objective"):
		observation["objective"] = _objective_state()
	return sensors.to_vector(observation, spec)

func observation_size() -> int:
	return sensors.vector_size(spec)

## ================= 裁判交互 =================

## 参数快照：裁判据此做公平性校验（四队不许自己声明"我合规"）。
func get_spec_for_referee() -> TankSpec:
	return spec

## 夺点信息（公开信息：占点位置对所有队伍可见，不属于地图数据）
func _objective_state() -> Dictionary:
	var director := find_director()
	if director == null or not director.has_method("get_objective_state"):
		return {}
	return director.get_objective_state(self)

func objective_state() -> Dictionary:
	return _objective_state()

## 找自己所属场地的裁判（同场景多场地时不串台）
func find_director() -> CombatDirector:
	var node := get_parent()
	while node != null:
		if node is ArenaMain:
			return (node as ArenaMain).combat
		node = node.get_parent()
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(CombatDirector.GROUP) as CombatDirector

func combat_state() -> Dictionary:
	var director := find_director()
	if director == null:
		return {}
	return director.get_unit_state(self)

func is_alive() -> bool:
	if destroyed:
		return false
	var st := combat_state()
	return bool(st.get("alive", true))

## 场地裁判回调（命中/阵亡）。覆盖 `_on_combat_event` 接自己的逻辑。
func on_combat_event(event: Dictionary) -> void:
	last_event = event
	_on_combat_event(event)

func _on_combat_event(event: Dictionary) -> void:
	if str(event.get("type", "")) == "destroyed":
		destroyed = true

## ================= 复位（RL episode 用）=================

func reset_to(pos: Vector3, yaw_rad: float = 0.0) -> void:
	global_position = pos
	rotation = Vector3(0.0, yaw_rad, 0.0)
	velocity = Vector3.ZERO
	tick = 0
	destroyed = false
	observation = {}
	last_action = {}
	move_result = {}
	last_event = {}
	var turret := handle.get("turret_pivot") as Node3D
	if turret != null:
		turret.rotation = Vector3.ZERO

## 便于人类/工具：一行摘要
func summary() -> Dictionary:
	return {
		"id": spec.id,
		"team": spec.team,
		"alive": is_alive(),
		"speed": _horizontal_speed(),
		"tick": tick,
		"weapon": last_action.get("weapon", ""),
		"fired": bool(move_result.get("fired", false)),
	}

func _horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()
