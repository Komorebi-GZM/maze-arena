class_name TankAgentAdapter
extends Node

## 外部学习框架适配器：**不依赖任何第三方插件**，只提供同名方法。
##
## 三套命名都映射到同一个 `TankEnv`：
##   godot-rl (AIController3D) : get_obs / get_reward / get_action_space / get_obs_space / set_action / get_done / reset
##   Unity ml-agents (Agent)   : collect_observations / on_action_received / add_reward / end_episode / get_cumulative_reward / get_action_spec
##   本仓库原生                 : observe / reward / act / episode_done
##
## 为什么不在仓库里直接依赖插件：四队可能用不同的训练栈，
## 适配层只承诺"方法名与语义"，插件由使用者自己装；这样任何一栈升级都不会卡住场地。

var env: TankEnv

var _accumulated := 0.0
var _episode_ended := false

func bind(env_ref: TankEnv) -> void:
	env = env_ref
	_accumulated = 0.0
	_episode_ended = false

# ================= godot-rl 风格 =================

func get_obs() -> Dictionary:
	return {"obs": Array(observe())}

func get_reward() -> float:
	var r := _accumulated
	_accumulated = 0.0
	return r

func get_action_space() -> Dictionary:
	return {
		"move": {
			"size": TankEnv.ACTION_DIM,
			"action_type": "continuous",
			"names": TankEnv.ACTION_NAMES.duplicate(),
		},
	}

func get_obs_space() -> Dictionary:
	var size := int(env.observation_space()["size"]) if env != null else 0
	return {"obs": {"size": [size], "space": "box"}}

func set_action(action) -> void:
	act(action)

func get_done() -> bool:
	return _episode_ended or (env != null and env.done)

func reset_episode() -> void:
	if env != null:
		env.reset()
	_accumulated = 0.0
	_episode_ended = false

# ================= ml-agents 风格 =================

func collect_observations() -> PackedFloat32Array:
	return observe()

func on_action_received(actions) -> void:
	act(actions)

func add_reward(value: float) -> void:
	_accumulated += value

func get_cumulative_reward() -> float:
	return _accumulated

func end_episode() -> void:
	_episode_ended = true

func on_episode_begin() -> void:
	reset_episode()

func get_action_spec() -> Dictionary:
	return {
		"continuous_size": TankEnv.ACTION_DIM,
		"discrete_branches": 0,
		"names": TankEnv.ACTION_NAMES.duplicate(),
	}

# ================= 本仓库原生 =================

func observe() -> PackedFloat32Array:
	if env == null or env.agent == null:
		return PackedFloat32Array()
	return env.agent.observation_vector()

func act(raw_action) -> void:
	if env == null:
		return
	env.apply_action(raw_action)

func episode_done() -> bool:
	return _episode_ended or (env != null and env.done)

## 把一次 step 的奖励冲进累计值（训练循环里调用）
func accumulate(transition: Dictionary) -> void:
	add_reward(float(transition.get("reward", 0.0)))
	if bool(transition.get("done", false)):
		_episode_ended = true
