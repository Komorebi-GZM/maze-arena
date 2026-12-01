# 可调 API 面（给写坦克的人 / AI）

**只列出你会用到的**。函数签名与字段名就是代码里的真名，照着写就行。
版本：`API v1`（加字段向后兼容，删改会升版本并写进 [CHANGELOG](CHANGELOG.md)）。

## 1. 你的坦克（继承 `TankAgent`）

```gdscript
extends TankAgent

func _decide(obs: Dictionary) -> Dictionary     # 唯一必须实现的：观测 → 动作
func _after_build() -> void                     # 可选：模型装配完成后的初始化
func _on_combat_event(event: Dictionary) -> void # 可选：被命中/阵亡回调
```

`TankAgent` 上可直接读的成员：

| 成员 | 类型 | 说明 |
|---|---|---|
| `spec` | `TankSpec` | 你挂上去的参数（`_ready` 会复制一份，改它不会污染别人） |
| `handle` | `Dictionary` | 装配结果 `{layout, turret_pivot, muzzle, tracks, colliders}` |
| `observation` | `Dictionary` | 最近一帧观测（见 §3） |
| `last_action` | `Dictionary` | 最近一帧真正执行的动作（已 sanitize） |
| `move_result` | `Dictionary` | `{speed, fired, fire}`，`fire` 是裁判返回的原始结果 |
| `tick` | `int` | 本车物理帧计数 |
| `last_event` | `Dictionary` | 最近一次裁判事件 |

可调方法：

| 方法 | 返回 | 用途 |
|---|---|---|
| `observation_vector()` | `PackedFloat32Array` | 定长观测（`24 + sensor_rays` 维），RL 用 |
| `observation_size()` | `int` | 上面那个的长度 |
| `combat_state()` | `Dictionary` | 裁判里的自己（血量/冷却/违规…）；未登记返回 `{}` |
| `objective_state()` | `Dictionary` | 夺点：距离/方位/是否在圈内/归属/进度 |
| `find_director()` | `CombatDirector` | 自己所属场地的裁判（多场地不串台） |
| `is_alive()` | `bool` | 是否还活着（裁判判定为准） |
| `apply_external_action(action)` | `void` | 外部策略（RL/遥控）写动作，优先于 `_decide` |
| `clear_external_action()` | `void` | 取消外部动作 |
| `reset_to(pos, yaw_rad = 0.0)` | `void` | 归位（RL episode 用） |
| `summary()` | `Dictionary` | 一行摘要（调试/日志） |

## 2. 动作

```gdscript
TankControl.action(throttle, steer, turret, fire, weapon = "ap") -> Dictionary
TankControl.idle() -> Dictionary
TankControl.sanitize(raw) -> Dictionary     # NaN/Inf/越界/字符串 都能兜住
```

| 参数 | 范围 | 语义 |
|---|---|---|
| `throttle` | −1…1 | > 0 前进，< 0 倒车（倒车 = 前进的 0.45 倍） |
| `steer` | −1…1 | > 0 右转；高速时转向能力降到 62% |
| `turret` | −1…1 | > 0 炮塔右转（与车体解耦） |
| `fire` | `bool` | 开火**请求**，命中与伤害由裁判判定 |
| `weapon` | `"ap"` / `"heat"` / `"mg"` | 只能从武器表选 |

## 3. 观测

`obs`（`TankSensors.scan()` 结果 + 裁判状态）：

| 键 | 类型 | 说明 |
|---|---|---|
| `origin` | `Vector3` | 传感器原点（车体上方 0.9 m） |
| `forward` | `Vector3` | 车头水平单位向量 |
| `heading_rad` | `float` | 车体朝向 |
| `motion` | `Dictionary` | `{speed, along, heading_rad, turret_heading_rad}` |
| `rays` | `Array[float]` | 前向扇形（张角 110°），长度 = `spec.sensor_rays`，**0 = 贴脸，1 = 通畅** |
| `back_ray` | `float` | 背后一条 |
| `contact` | `Dictionary` | `{}` 或 `{target, distance, bearing_sin, bearing_cos}`；`bearing_sin > 0` 在右 |
| `combat` | `Dictionary` | 裁判状态 `{alive, hull, turret, track, can_fire, speed_factor, turn_factor, spawn_protected, cooldown_remaining, violations, team, zone_source}` |
| `objective` | `Dictionary` | `{distance, bearing_sin, bearing_cos, inside, owner_team, state, progress, radius, my_team}` |

`objective.state ∈ {neutral, capturing, held, contested, decaying}`。

## 4. 参数（`TankSpec`）

| 段 | 字段 |
|---|---|
| 身份 | `id` `display_name` `team` `role`（`light`/`medium`/`heavy`）`primary_weapon` |
| 火力 | `caliber_mm` `reload_sec` `aim_time_sec` `damage` `penetration_mm` `normalization_deg` `ricochet_deg` |
| 机动 | `max_speed` `accel` `turn_rate` `turret_rate` `mass_t` |
| 防护 | `hull_hp` `front_mm` `side_mm` `rear_mm` `turret_mm` |
| 感知 | `sensor_range`（20–80）`sensor_rays`（3–17） |
| 外形 | `hull_size` `turret_size` `barrel_length` `barrel_radius` `track_width` `track_height` |

```gdscript
spec.violations() -> Array[String]   # 空 = 合规；非空 = 上不了场
spec.is_legal() -> bool
spec.scores() -> Dictionary          # {firepower, mobility, protection} 0–100
spec.layout() -> TankLayout          # 盒子布局（envelope / combat_parts / muzzle_local）
```

公平约束 `TankLimits`：每维 10–50 分、总分 ≤ 115、单维 > 42 时另两维均值 ≤ 30；
硬上限见 [坦克参数骨架 §3](tank-skeleton.md)。

## 5. 裁判（只读/请求，不能改）

```gdscript
var combat := find_director()
combat.request_fire(self, muzzle_global, aim_dir, "ap")   # 唯一造成伤害的途径
combat.get_unit_state(self)        # 同 combat_state()
combat.get_objective_state(self)   # 同 objective_state()
```

`request_fire` 返回：

```gdscript
{"accepted": bool, "reason": String, "hit": bool, "blocked": bool,
 "zone": "hull|turret|track", "zone_source": "declared|geometry",
 "angle_factor": float, "damage": float, "killed": bool,
 "attacker_team": int, "friendly": bool}
```

拒绝原因：`not_registered` / `dead` / `spawn_protected` / `turret_destroyed` /
`unknown_weapon` / `bad_direction` / `origin_off_unit` / `cooldown`。

## 6. 规则常量（只读）

```gdscript
WeaponTable.WEAPONS          # {"ap": {"damage": 42.0, "cooldown": 1.8}, ...}
WeaponTable.damage_of("ap")  # 42.0
WeaponTable.cooldown_of("ap")# 1.8
CombatRules.new()            # hull_hp / turret_hp / track_hp / *_mult / max_speed_cap / ...
```

## 7. 保证与禁止

| 保证 | 说明 |
|---|---|
| 观测纯净 | 只来自物理射线 + 裁判状态；不含地图、不含对手内部状态 |
| 结算唯一 | 伤害/命中/阵亡只由裁判判定，自报无效 |
| 物理硬限制 | 速度 ≤ 14 m/s、车底 ≤ 1.2 m、单帧位移 ≤ 1.5 m、出界即阵亡 |
| 参数强制 | 参数不合规在**登记时**被拒（`SpawnSlot.last_error` 给出原因） |
| 复现 | 同 seed 必得同图（清单里 `grid.hash` 可核对） |

| 禁止 | 后果 |
|---|---|
| 改 `arena/**` 或 `tank/**` | 评审看 diff，等同作弊 |
| 遍历场景树读对手位置 / 读 `arena.grid` | 同进程无法技术阻断，属**规则红线**，查出取消资格 |
| 每帧上万次物理查询 | 拖慢所有人，按算力预算抽查 |

## 8. RL（可选）

```gdscript
TankEnv.new()                  # gym 语义：reset() / step(action) → (obs, r, terminated, truncated, info)
env.configure(arena, spec, team, spawn_index, opponent_spec)
env.reset(seed)                # seed ≥ 0 会换图并重建车体
TankAgentAdapter.new()         # godot-rl / ml-agents 同名方法
```

观测 = `observation_vector()`，动作 = §2 的四元组。细节见 [强化学习桥接](rl-bridge.md)。

训练好的网络搬进 Godot（纯 GDScript，无 ML 运行时）：

```gdscript
var policy := MLPPolicy.new()
policy.load_json("res://teams/alpha/policy.json")   # 或 load_dict(dict)
policy.act(observation_vector()) -> Dictionary      # 直接返回动作字典
policy.forward(obs) -> PackedFloat32Array           # 原始输出（[-1,1]）
```

权重格式：`{"obs_size":33,"action_size":4,"layers":[{"w":[[...]],"b":[...]}, ...]}`，每层过 `tanh`。
