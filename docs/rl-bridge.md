# 强化学习桥接

目标：**同一个场地、同一套观测/动作/奖励，四队可以各自用不同的学习栈训练**。
本仓库提供事实源（`TankEnv`：gym 语义）与命名适配器（`TankAgentAdapter`），
但**不依赖**任何第三方插件——插件由训练方自装，栈升级不会卡住场地。

```
stable-baselines3 ─┐
Unity ml-agents  ─┼─→ TankAgentAdapter（同名方法）─→ TankEnv ─→ TankAgent ─→ 场地裁判
godot-rl          ─┘                                  ↑
                                              传感器（只读物理）
```

## 1. 观测定义（定长 = `24 + sensor_rays`）

`TankEnv.observation_space()` 给出 `Box(size=24+rays, low=-2, high=2)`。索引顺序即定义，**改顺序等于改观测版本**：

| 索引 | 含义 | 归一化 |
|---|---|---|
| 0 | 自身速度 | `v / max_speed`，钳到 `[-1.5, 1.5]` |
| 1–2 | 车体朝向 | `sin(yaw), cos(yaw)` |
| 3–4 | 炮塔朝向 | `sin(yaw), cos(yaw)`（与车体解耦） |
| 5 | 存活 | 0/1 |
| 6 | 能开火（炮塔未毁） | 0/1 |
| 7 | 冷却剩余 | `/4 s`，钳到 `[0,1]` |
| 8–10 | 车体/炮塔/履带 HP | `/100、/55、/70` |
| 11 … 11+rays-1 | 前向扇形射线 | `命中距离 / sensor_range`，**0 = 贴脸，1 = 通畅** |
| 11+rays | 背后 1 条射线 | 同上 |
| 12+rays | 是否有敌方接触 | 0/1 |
| 13+rays | 接触距离 | `/ sensor_range` |
| 14–15+rays | 接触方位 | `bearing_sin, bearing_cos`（相对车头） |
| 16+rays | 到夺点距离 | `/ radius`，钳到 3 |
| 17–18+rays | 夺点方位 | `bearing_sin, bearing_cos` |
| 19+rays | 在圈内 | 0/1 |
| 20+rays | 占领进度 | 0–1 |
| 21+rays | 争夺中 | 0/1 |
| 22+rays | 我方持有 | 0/1 |
| 23+rays | 敌方持有 | 0/1 |

默认 `sensor_rays = 9` → 观测 25 维。射线张角 110°、量程 = `spec.sensor_range`（20–80 m），
都由 `TankLimits` 卡住，**任何队伍无法通过调参获得额外感知**。

## 2. 动作定义（4 维连续）

| 索引 | 名称 | 范围 | 语义 |
|---|---|---|---|
| 0 | `throttle` | −1…1 | 前进/倒车（倒车速度是前进的 0.45 倍） |
| 1 | `steer` | −1…1 | 左/右转（随速度衰减到 62%） |
| 2 | `turret` | −1…1 | 炮塔左/右转（与车体解耦） |
| 3 | `fire` | 0…1 | `> 0.5` 视为开火请求（由裁判判定） |

`TankControl.sanitize()` 会把 NaN/Inf/越界/字符串全部规整掉，数组与字典两种形式都收。

## 3. 奖励（全部 `@export`，训练侧不得私改）

| 事件 | 值 |
|---|---|
| 造成伤害 | `damage × 0.01` |
| 击毁对手 | `+1.0` |
| 自己被击毁 | `−1.0` |
| 违规（超速/瞬移/出界…） | `−0.2 / 次` |
| 每步 | `−0.001` |

奖励写在环境里（裁判侧代码），队伍改不了——这是"不能靠改奖励刷指标"的技术保证。

## 3.1 奖励的真实数学

默认参数下跑满 600 步不做事：`600 × (−0.001) = −0.6`。阵亡是 `−1.0`，一次 `ap` 命中约 `+0.42`。
**光靠这些，随机策略的最优解是"不动"**——所以奖励里必须有目标收益：

| 行为 | 回报 |
|---|---|
| 全程躲着不动 | −0.60 |
| 打两炮然后死 | −0.16 |
| **抢下夺点** | **+0.5** 一次性 |
| **守住 30 s（人也在圈里）** | **+0.6**（`0.02/s`） |

也就是说"抢点并守住"≈ `−0.6 + 0.5 + 0.6 = +0.5`，明显优于躲藏。三个旋钮（都在 `TankEnv`，`@export`）：

| 参数 | 默认 | 作用 |
|---|---|---|
| `reward_capture` | 0.5 | 我方抢下夺点的一次性奖励 |
| `reward_hold_per_sec` | 0.02 | 我方持有点、且自己在圈内时每秒收益 |
| `reward_step_penalty` | −0.001 | 时间压力 |
| `reward_truncation_bonus` | 0.0 | 活到结束的收尾奖励（保守打法可开） |

**注意**：持有收益要求"自己在圈内"，所以"队友占着、自己在外面晃"拿不到——这一条是刻意的，
避免学出"one bot perches, rest roam"的搭便车行为。

## 4. 三套框架怎么接

### 4.1 stable-baselines3（gym 语义，本仓库原生）

`TankEnv` 的 `reset()` / `step()` 返回值与 SB3 要求一一对应，只差一个跨进程通道：

```python
import gymnasium as gym, numpy as np
from stable_baselines3 import PPO
from stable_baselines3.common.vec_env import DummyVecEnv

OBS_DIM, ACT_DIM = 33, 4      # 33 = 24 + 9 条射线；换 sensor_rays 要同步

class GodotTankEnv(gym.Env):
    def __init__(self, port=11008):
        self.action_space = gym.spaces.Box(-1.0, 1.0, (ACT_DIM,), np.float32)
        self.observation_space = gym.spaces.Box(-2.0, 2.0, (OBS_DIM,), np.float32)
        self.port = port

    def reset(self, *, seed=None, options=None):
        # 发 {"type": "reset"}；Godot 侧回 {"observation": [...], "info": {...}}
        obs, info = self._rpc({"type": "reset"})
        return np.asarray(obs, np.float32), info

    def step(self, action):
        # 发 {"type": "step", "action": action.tolist()}；回五元组
        obs, rew, term, trunc, info = self._rpc({"type": "step", "action": action.tolist()})
        return np.asarray(obs, np.float32), float(rew), bool(term), bool(trunc), info

env = DummyVecEnv([lambda: GodotTankEnv()])
PPO("MlpPolicy", env, n_steps=1024, batch_size=256, verbose=1).learn(200_000)
```

> **通道还没实现**：本仓库只提供 Godot 侧的方法契约，JSON 报文格式与 godot-rl 的
> `env_info/reset/step/action` 一致（`type` + `obs` + `reward` + `done` + `info` + `action_space`），
> socket 由训练方实现——避免把某个插件的版本写进场地仓库。
>
> 多智能体：四队 × 每队 1–3 台，推荐"每台一个 env + `DummyVecEnv` 共享 policy"（`shared_policy`），
> 想做自博弈再用两条 `VecEnv`（A 队 vs B 队）交替训练。

### 4.2 Unity ml-agents

| ml-agents | 本仓库 |
|---|---|
| `CollectObservations(VectorSensor)` | `TankAgentAdapter.collect_observations() -> PackedFloat32Array` |
| `OnActionReceived(ActionBuffers)` | `TankAgentAdapter.on_action_received(actions)` |
| `AddReward(float)` | `TankAgentAdapter.add_reward(v)` |
| `EndEpisode()` | `TankAgentAdapter.end_episode()` |
| `OnEpisodeBegin()` | `TankAgentAdapter.on_episode_begin()` → `env.reset()` |
| `BehaviorParameters` 的连续动作 | `get_action_spec()` → `{continuous_size: 4, discrete_branches: 0}` |
| `MaxStep` 截断 | `TankEnv.max_steps` → `truncated` |

ml-agents 与 Godot 之间没有官方通道（它是 Unity 专用），可行路径是"gRPC side channel 或自建 TCP"。
本仓库的态度：**语义对齐即可**，不承诺开箱即用。

### 4.3 godot-rl（`AIController3D` 命名）

| godot-rl | 本仓库 |
|---|---|
| `get_obs() -> {"obs": [...]}` | `adapter.get_obs()` |
| `get_reward() -> float` | `adapter.get_reward()`（取走累计值并清零，符合它每步取一次的习惯） |
| `get_action_space() -> {"move": {"size": 4, "action_type": "continuous"}}` | `adapter.get_action_space()` |
| `get_obs_space()` | `adapter.get_obs_space()` |
| `set_action(action)` | `adapter.set_action(action)` |
| `done` / `needs_reset` | `adapter.get_done()` / `env.reset()` |

> 方法名按 godot-rl 的公开文档整理；本项目未验证其在 Godot 4.7 上开箱可用。
> 若版本改名，只改适配器这一层，`TankEnv` 与坦克骨架不受影响。

## 5. 无头加速：能开到什么程度

```bash
# 只跑逻辑，不出画面
godot --headless --path . --fixed-fps 60 <你的训练场景>.tscn

# 首次/清过 .godot 之后要先 import（否则 class_name 不可用）
godot --headless --path . --import
```

已知事实与坑（官方文档口径）：

- `--fixed-fps N`：**"Force a fixed number of frames per second. This setting disables real-time
  synchronization."** —— 这是脱离实时的关键开关。
- `Engine.time_scale` **不会**自动调整 `physics_ticks_per_second`；`time_scale > 1` 时每个物理 tick
  跨越更多引擎时间、精度下降，官方建议同时提高 `physics_ticks_per_second`。
- `Engine.max_physics_steps_per_frame` 默认 **8**：主循环卡顿时物理步会被限流，靠调 `time_scale`
  提速容易被它吃掉。
- 无头下**没有渲染结果**：任何"相机/视口截图"类观测恒为空。本项目的观测全是射线，天然无此问题。
- `TankEnv.step()` 的实现是 `await get_tree().physics_frame` × `action_repeat`，
  因此它跟随引擎物理帧；要"比实时更快"，先调 `physics_ticks_per_second`，并让 `action_repeat`
  与决策频率一起缩放（否则每秒决策次数会变，训练分布就变了）。

## 6. 公平性约束（训练也必须遵守）

| 约束 | 实现处 |
|---|---|
| 观测只来自物理射线，不含地图/对手内部状态 | `TankSensors.scan()` 只用 `direct_space_state` |
| 四队同一套观测/动作/奖励定义 | 共用 `TankEnv` 与 `TankAgent` |
| 参数受同一份预算与硬上限约束 | `TankLimits`（训练前先 `spec.violations()` 必须为空） |
| 出生点固定、地图由 seed 决定 | `arena.reset()` + `MazeBuilder.spawn_transforms` |
| 不因训练放宽规则 | 裁判在 `arena/`，训练脚本改不到；改规则要过 `RULES_VERSION` 与断言 |
| 角色不能自造（防止绕过审计） | `TankLimits.ALLOWED_ROLES = light/medium/heavy`，非法 role 直接拒绝部署 |
| 奖励不可由队伍自定义 | 奖励写在 `TankEnv`（裁判侧） |

**自博弈提示**：两队用同 `role`、同预算的 `TankSpec`，只允许差在 `TankLimits` 允许的交换空间内，
否则"训练出来的强"其实是"参数给的多"。用 `TankLimits.audit()` 定期体检车队。

## 6.0 训练桥（TCP + 行分隔 JSON，已经能跑）

Python 侧不需要任何 ML 库就能连通；装 SB3 就能训练：

```bash
# 一条命令：自动拉 headless Godot + 连上 + 跑 200 步随机策略（连通性/吞吐自检）
python3 examples/rl/godot_env.py 200
# → 观测维度 33，动作 4 维，repeat=4
# → 300 步 / 0.7 s ≈ 461 决策每秒、1842 物理帧每秒（本机实测，约 30× 实时）

# 训练（需要 pip install stable-baselines3 gymnasium）
python3 examples/rl/train_ppo.py --steps 200000 --out teams/alpha/ppo.zip \
        --export teams/alpha/policy.json
```

### 出生位与对手（v0.2.4）

```bash
# 与比赛同一出生点（一车/队时 team i 站 slot i），不要再用 team*3 的旧约定
python3 examples/rl/train_ppo.py --team=2 --steps 200000 \
        --out teams/charlie/ppo.zip --export teams/charlie/policy.json

# 带对手：把一支真车（它自己的 AI）放到对角 slot
python3 examples/rl/train_ppo.py --team=2 --opponent-scene=res://teams/alpha/tank.tscn \
        --steps 300000 --out teams/charlie/ppo.zip --export teams/charlie/policy.json
```

桥启动后会打印 `RL_BRIDGE_OPPONENT ... ok=true`；每次 `reset` 打印 `RL_BRIDGE_OPPONENT_RESET`。
`--size=25` 可把训练图设成官方边长（默认取场地默认值）。

协议（每行一个 JSON，`tools/rl_bridge.gd`）：

| 方向 | 报文 |
|---|---|
| 客户端 → 桥 | `{"cmd":"reset","seed":0}` / `{"cmd":"step","action":[t,s,tur,fire]}` / `{"cmd":"close"}` |
| 桥 → 客户端 | `{"obs":[...],"reward":0.0,"terminated":false,"truncated":false,"info":{...}}`（reset 只回 obs+info） |

**训练好的模型怎么进比赛**：导出成 JSON 权重，用 `tank/rl/mlp_policy.gd`（纯 GDScript 前向传播）加载：

```gdscript
extends TankAgent
var _policy := MLPPolicy.new()

func _after_build() -> void:
	_policy.load_json("res://teams/alpha/policy.json")

func _decide(_obs: Dictionary) -> Dictionary:
	return _policy.act(observation_vector())
```

导出：`python3 examples/rl/export_policy.py --from-sb3 ppo.zip --out policy.json`
（也支持 `--from-json` / `--from-npz`，任何框架产出的权重都能转成这个格式）。
约定每层过 `tanh`，最后一层就是动作压缩，与 SB3 的 squash 一致。

**RTX 4060 Laptop（8 GB）建议**：这个任务的瓶颈是 CPU（Godot 单进程仿真），不是显存。
两层 64 的 MLP 足够（观测 33 维、动作 4 维）；`n_steps=2048, batch=256, lr=3e-4, ent_coef=0.01`；
20 万步大约十几分钟到半小时。想加吞吐就开多个桥进程（不同 `--port`），每个进程一台坦克。

## 6.1 批量评测（不需要 socket，已经能跑）

黑盒优化（CMA-ES、随机搜索、参数网格）用它当适应度函数即可：

```bash
python3 examples/rl/evaluate.py --config teams/mytank/match.json --seeds 1-20 --out eval.json
```

每局走 `tools/launch.sh match --seed=… --quiet`，解析 `MATCH_RESULT`，输出每队胜率/击杀/伤害/场均存活。
实测 4 局（每局 20 s 仿真）共 3.2 s。这条路径不依赖 Python 的任何 RL 库，也不需要 socket。

## 7. 还没做的（诚实清单）

- Python ↔ Godot 的 socket 通道（只定义了报文语义）。**故意不交付**一个不能端到端验证的
  Python 驱动：宁可给协议 + 可跑通的 batch 评测（见 §6.1），也不塞一段"看起来能用"的代码。
- 地图随机化：`TankEnv.reset(seed)` 已支持换图（重建车体、重新登记），但默认训练仍固定一张图；
  想要域随机化就在每 episode 传不同 seed。
- 比实时更快的批量滚动训练循环。
- 观测堆叠（frame stack）与归一化 wrapper——建议在 Python 侧做（`VecFrameStack`、`VecNormalize`）。
- 多智能体集中式 critic / PettingZoo 接口。
