class_name TankEnv
extends Node

## RL 适配缝：把场地 + 一台坦克骨架包装成 **gym 风格**的 reset/step 环境。
##
## 只依赖两个既有契约：
##   观测 = `TankSensors` 的定长向量（只读物理）
##   动作 = `TankControl` 的四元组（throttle/steer/turret/fire）
## 所以"换算法"不影响环境，"换环境"也不影响算法。
##
## 与外部框架的对应关系（详见 docs/rl-bridge.md）：
##   SB3  : `reset() -> (obs, info)`、`step(a) -> (obs, r, terminated, truncated, info)` —— 与本类一一对应
##   godot_rl : `get_obs()/get_reward()/get_action_space()/set_action()` —— 见 tank/rl/tank_agent_adapter.gd
##   ml-agents: `collect_observations()/on_action_received()/add_reward()/end_episode()` —— 同一适配器
##
## 公平性：训练侧可以看到整张图，但**观测只来自传感器**；四队用同一套观测/动作定义与同一套奖励。

signal stepped(transition: Dictionary)

const ACTION_DIM := 4
const ACTION_NAMES: Array[String] = ["throttle", "steer", "turret", "fire"]

@export var action_repeat := 4
@export var max_steps := 600
@export var time_limit_sec := 90.0
@export var reward_damage_scale := 0.01
@export var reward_kill := 1.0
@export var reward_death := -1.0
@export var reward_step_penalty := -0.001
@export var reward_violation := -0.2
## 截断时仍存活给的收尾奖励（默认 0：不额外鼓励"苟到时间结束"）
@export var reward_truncation_bonus := 0.0
## 抢下夺点的一次性奖励（我方从"非我方"变成"我方持有"）
@export var reward_capture := 0.5
## 我方持有点时每秒奖励（只有自己也在圈内才算）
@export var reward_hold_per_sec := 0.02

var arena: ArenaMain
var agent: TankAgent
var opponent: TankAgent
var director: CombatDirector

var steps := 0
var episode := 0
var done := false
var _spec: TankSpec
var _team := 0
var _spawn_index := 0
var _opponent_index := 3
var _damage_dealt := 0.0
var _violations := 0
var _pending_violations := 0
var _episode_reward := 0.0
var _episode_time := 0.0
var _opponent_spec: TankSpec
var _last_terminated := false
var _last_truncated := false
var _last_owner := -1

func configure(arena_ref: ArenaMain, spec: TankSpec, team := 0, spawn_index := 0,
		opponent_spec: TankSpec = null) -> void:
	arena = arena_ref
	_spec = spec
	_team = team
	_spawn_index = clampi(spawn_index, 0, 11)
	_opponent_index = ((team + 2) % 4) * MazeGenerator.SLOTS_PER_TEAM
	director = arena.get_node_or_null("Combat") as CombatDirector
	if director == null:
		director = get_tree().get_first_node_in_group(CombatDirector.GROUP)
	_opponent_spec = opponent_spec
	agent = _spawn_agent(spec, team, _spawn_index)
	if opponent_spec != null:
		opponent = _spawn_agent(opponent_spec, (team + 2) % 4, _opponent_index)
	if director != null and not director.rule_violation.is_connected(_on_rule_violation):
		director.rule_violation.connect(_on_rule_violation)

## ================= 空间定义 =================

func observation_space() -> Dictionary:
	var n := agent.observation_size() if _agent_ready() else 0
	return {"type": "box", "shape": [n], "size": n, "low": -2.0, "high": 2.0}

func action_space() -> Dictionary:
	return {
		"type": "box", "shape": [ACTION_DIM], "size": ACTION_DIM,
		"low": [-1.0, -1.0, -1.0, 0.0], "high": [1.0, 1.0, 1.0, 1.0],
		"names": ACTION_NAMES.duplicate(),
	}

## 把任意形式的动作（数组/字典）规整成动作字典
func to_action(raw) -> Dictionary:
	return TankControl.sanitize(raw)

## ================= gym 接口 =================

## seed_value >= 0 且与当前地图不同 → 换一张图重开（地图随机化）。
## 换图会重建车体：旧车被场地登记过，直接复用会留在旧迷宫里。
func reset(seed_value: int = -1) -> Dictionary:
	steps = 0
	done = false
	episode += 1
	_damage_dealt = 0.0
	_violations = 0
	_pending_violations = 0
	_episode_reward = 0.0
	_episode_time = 0.0
	_last_terminated = false
	_last_truncated = false
	_last_owner = -1
	if seed_value >= 0 and arena != null and int(arena.rng_seed) != seed_value:
		_dispose_agents()
		arena.regenerate(seed_value)
		agent = _spawn_agent(_spec, _team, _spawn_index)
		if _opponent_spec != null:
			opponent = _spawn_agent(_opponent_spec, (_team + 2) % 4, _opponent_index)
	if not _agent_ready():
		agent = _spawn_agent(_spec, _team, _spawn_index)
	if not _agent_ready():
		return {"observation": PackedFloat32Array(), "info": {"error": "not_configured"}}
	var tf := _spawn_transform(_spawn_index)
	agent.reset_to(tf.origin, tf.basis.get_euler().y)
	agent.clear_external_action()
	if opponent != null and not is_instance_valid(opponent):
		opponent = null
	if opponent != null:
		var otf := _spawn_transform(_opponent_index)
		opponent.reset_to(otf.origin, otf.basis.get_euler().y)
		opponent.clear_external_action()
	# 训练不需要"出生保护"：它不是规则的一部分，只是防抢跑；这里显式解除并记进文档
	if director != null:
		director.clear_protection(agent)
		if opponent != null:
			director.clear_protection(opponent)
	return {"observation": agent.observation_vector(), "info": info()}

## 异步：等 action_repeat 个物理帧后返回 (obs, reward, terminated, truncated, info)
func step(raw_action) -> Dictionary:
	if not _agent_ready() or done:
		# 已经结束的 episode 再 step：原样回报上一次的结束原因，
		# 不能把"截断"也报成 terminated（SB3 会把截断当终止，自举目标就错了）
		return {
			"observation": agent.observation_vector() if _agent_ready() else PackedFloat32Array(),
			"reward": 0.0, "terminated": _last_terminated, "truncated": _last_truncated,
			"done": true, "info": info(),
		}
	agent.apply_external_action(raw_action)
	var reward := 0.0
	var repeat := maxi(action_repeat, 1)
	for i in repeat:
		await get_tree().physics_frame
		reward += _tick_reward()
		if not is_instance_valid(agent) or not agent.is_alive():
			break
	steps += 1
	_episode_time += float(repeat) / maxf(float(Engine.physics_ticks_per_second), 1.0)
	reward += reward_step_penalty
	_episode_reward += reward

	var terminated := not is_instance_valid(agent) or not agent.is_alive()
	var truncated := (not terminated) and (steps >= max_steps or _episode_time >= time_limit_sec)
	if truncated:
		reward += reward_truncation_bonus
		_episode_reward += reward_truncation_bonus
	done = terminated or truncated
	_last_terminated = terminated
	_last_truncated = truncated
	var transition := {
		"observation": agent.observation_vector(),
		"reward": snappedf(reward, 0.0001),
		"terminated": terminated,
		"truncated": truncated,
		"done": done,
		"info": info(),
	}
	stepped.emit(transition)
	return transition

## 同步应用动作（给"引擎自己驱动帧"的用法留的口子，不推进时间）
func apply_action(raw_action) -> void:
	if agent != null:
		agent.apply_external_action(raw_action)

func _objective() -> CapturePoint:
	if director == null:
		return null
	return director.objective

func _agent_ready() -> bool:
	return agent != null and is_instance_valid(agent) and agent.is_inside_tree()

func info() -> Dictionary:
	var d := {
		"steps": steps,
		"episode": episode,
		"episode_reward": snappedf(_episode_reward, 0.001),
		"damage_dealt": snappedf(_damage_dealt, 0.1),
		"violations": _violations,
		"observation_size": agent.observation_size() if _agent_ready() else 0,
		"objective_owner": _objective().owner_team if _objective() != null else -1,
		"action_size": ACTION_DIM,
	}
	if _agent_ready():
		var st := agent.combat_state()
		d["alive"] = bool(st.get("alive", false))
		d["hull"] = float(st.get("hull", 0.0))
	if opponent != null and is_instance_valid(opponent):
		var os := opponent.combat_state()
		d["opponent_alive"] = bool(os.get("alive", false))
		d["opponent_hull"] = float(os.get("hull", 0.0))
	return d

func _dispose_agents() -> void:
	for unit in [agent, opponent]:
		var node := unit as Node
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	agent = null
	opponent = null

func close() -> void:
	for unit in [agent, opponent]:
		var node := unit as Node
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	agent = null
	opponent = null

# ================= 内部 =================

func _spawn_agent(spec: TankSpec, team: int, index: int) -> TankAgent:
	var unit := TankAgent.new()
	unit.spec = spec
	var colors := MazeBuilder.TEAM_COLORS
	unit.team_color = colors[team % colors.size()]
	arena.add_child(unit)
	var tf := _spawn_transform(index)
	unit.global_position = tf.origin
	unit.rotation = Vector3(0.0, tf.basis.get_euler().y, 0.0)
	unit.name = "EnvTank_%d_%d" % [team, index]
	if director != null:
		var reg := director.register_unit(unit, team)
		if not bool(reg.get("ok", false)):
			push_warning("TankEnv 登记失败: %s" % str(reg.get("reason", "")))
	return unit

func _spawn_transform(index: int) -> Transform3D:
	if arena == null or arena.grid == null:
		return Transform3D.IDENTITY
	var transforms := MazeBuilder.spawn_transforms(arena.grid, arena.config)
	if transforms.is_empty():
		return Transform3D.IDENTITY
	return transforms[clampi(index, 0, transforms.size() - 1)]

func _tick_reward() -> float:
	if not is_instance_valid(agent):
		return reward_death
	var r := 0.0
	var fire: Dictionary = agent.move_result.get("fire", {})
	if bool(fire.get("accepted", false)) and bool(fire.get("hit", false)):
		var damage := float(fire.get("damage", 0.0))
		_damage_dealt += damage
		r += damage * reward_damage_scale
		if bool(fire.get("killed", false)):
			r += reward_kill
	# 夺点：抢下给一次性奖励，持有且自己在圈里给每秒收益
	var point := _objective()
	if point != null:
		var owner := point.owner_team
		if owner == _team and _last_owner != _team:
			r += reward_capture
		if owner == _team and point.state == CapturePoint.STATE_HELD:
			var me_in_zone: bool = bool(agent.observation.get("objective", {}).get("inside", false))
			if me_in_zone:
				r += reward_hold_per_sec / maxf(float(Engine.physics_ticks_per_second), 1.0)
		_last_owner = owner
	if not agent.is_alive():
		r += reward_death
	if _pending_violations > 0:
		_violations += _pending_violations
		r += float(_pending_violations) * reward_violation
		_pending_violations = 0
	return r

func _on_rule_violation(info: Dictionary) -> void:
	if is_instance_valid(info.get("unit")) and info.get("unit") == agent:
		_pending_violations += 1
