> ⚠️ **本文件是设计期的提案，不是当前实现说明。** 实现已演进两处：
> ① 部位重叠规则从"交集 ≤ 20%"改成"完全包含或不相交"；
> ② 开火校验顺序调整（先校验入参，再判冷却）。
> 以 [接入规范](../../arena-entry-spec.md) 与代码为准。

# 对抗规则层（Combat Rules）设计

- 日期：2026-12-01
- 状态：待评审
- 依赖：现有竞技场（`arena/maze`、`arena/slots`）
- 参考实现：Godot-Easy-Vehicle-Physics（射线悬挂力驱动）、g-rcp2（质量/轮荷）、PsRealVehicle（履带车力驱动）、OpenRA（伤害 vs 装甲类别）、Warzone 2100（车体/底盘/武器三段参数）、ShellSimulator（入射角）

## 1. 目标

在**纯物理场地**之上加一层**全局裁判**，让四方对抗有统一、可复现、可复盘的结果：

1. 命中与伤害由场地判定，坦克只上报“开火意图”。
2. 伤害按**部位**（车体/炮塔/履带）结算，并考虑**入射角**。
3. 把几何隐含的约束**固化为强制规则**（速度、飞行、出界、瞬移、射速、视线）。
4. 车体给出**统一基线 + 允许调参**，避免“参数碾压”。

## 2. 非目标（本期不做）

- 回合制、计分、胜负判定、复活
- 观战 UI、伤害飘字、音效
- 弹药系统、抛物弹道、爆炸溅射
- 真正的沙箱防作弊（见 §3）

## 3. 权威模型与防作弊边界（重要）

坦克是**同进程代码**，无法真正防止恶意作弊。本层的定位：**保证四队结果一致、可复现**，并拦掉“不小心写错”和“明显占便宜”。

| 能防 | 防不住 |
|---|---|
| 自报伤害数值（只认武器表 ID） | 直接改内存、反射调用私有方法 |
| 自定射速/冷却、瞬移、飞行、超速 | 读取对手内部状态后瞬狙 |
| 穿墙射击（物理射线） | 篡改裁判节点本身 |
| 炮口位置造假（必须在车体包围盒内） | 替换/重写 `combat_parts` 声明以缩小受击面积 |

**结论**：规则层的价值是一致性与可复盘，不是安全边界。四队须自建“不互读内部状态”的君子协定。

## 4. 数据模型

### 4.1 `CombatRules`（Resource，全局常量）

| 字段 | 默认 | 说明 |
|---|---|---|
| `hull_hp` | 100 | 车体 HP（唯一下场条件） |
| `turret_hp` | 55 | 炮塔 HP |
| `track_hp` | 70 | 履带 HP |
| `hull_mult` / `turret_mult` / `track_mult` | 1.0 / 0.6 / 0.85 | 部位伤害系数 |
| `angle_min_factor` | 0.55 | 掠射时的伤害下限 |
| `spawn_protection_sec` | 3.0 | 出生保护（免伤 + 禁火） |
| `max_speed_cap` | 14.0 | 速度硬上限（基线 12 + 容差） |
| `max_height` | 1.2 | 车底高度上限（禁止飞行） |
| `max_step_per_tick` | 1.5 | 单物理帧位移上限（防瞬移） |
| `max_fire_range` | 100.0 | 最大射程 |
| `friendly_fire` | true | 是否队友伤害 |
| `out_of_bounds_kill` | true | 出界即阵亡 |

### 4.2 `WeaponTable`（常量表，场地规定）

| ID | 伤害 | 冷却 | 说明 |
|---|---|---|---|
| `ap` | 42 | 1.8 s | 通用穿甲 |
| `heat` | 65 | 3.4 s | 高伤慢装填 |
| `mg` | 7 | 0.18 s | 压制 |

- 冷却为**全局共享**：开火后无论换哪种武器，都要等本次冷却结束（防止交替切枪绕过射速）。
- 坦克不能自报伤害；未知 ID 直接拒绝。

### 4.3 `ChassisBaseline`（统一基线，四队在上限内调参）

| 参数 | 基线 | 说明 |
|---|---|---|
| `max_speed` | 12 m/s | 硬上限 14 |
| `accel` | 5.5 m/s² | 0→12 约 2.2 s |
| `brake` | 9.0 m/s² | 约 1.3 s 停住 |
| `coast_drag` | 2.5 m/s² | 松油门惯性可见 |
| `reverse_speed` | 5 m/s | |
| `turn_rate_static` | 55 °/s | 静止/低速转向 |
| `turn_rate_fast` | 35 °/s | 满速转向（履带车速度越快越难转） |
| `mass` | 45 t | 预留（撞车动量等） |

### 4.4 `UnitState`（裁判内部）

```
{team:int, hull:float, turret:float, track:float, alive:bool,
 spawn_protect_until:float, cooldown_until:float, last_pos:Vector3,
 violations:{speed:int, height:int, step:int, bounds:int}}
```

## 5. 命中结算链

```
坦克: request_fire(self, muzzle_global, aim_dir, weapon_id)
 1. 校验: 已登记/存活/非保护期/冷却已过/weapon_id 合法
 2. 校验: aim_dir 长度 > 0.9（否则归一化）；炮口在自身包围盒外扩 0.5 m 内
 3. 射线: 从 muzzle 沿归一化方向，长度 ≤ max_fire_range，掩码 1|2，排除自身
 4. 结果:
    - 命中墙 → {accepted:true, hit:false, blocked:true}
    - 命中单位 → 进入结算
    - 无命中 → {accepted:true, hit:false}
 5. 结算: 命中点转本地 → 部位 → 入射角 → 伤害 = weapon.damage × angle_factor × part_mult
    （目标处于出生保护 → 伤害 0，返回 hit=true, damage=0, reason="spawn_protected"）
 6. 扣血 + 触发效果 + 广播信号
```

### 5.1 部位判定（契约优先，几何兜底）

1. 若坦克根节点声明了 `combat_parts: Dictionary`（键 `hull`/`turret`/`track`，值为**本地坐标 AABB**）：
   - 部署时校验：必须含 `hull`；每盒在整体包围盒内（+5 cm 容差）；三盒体积交集 ≤ 任一部分体积 20%。
   - 命中点按 `turret → track → hull` 顺序做点包含，`zone_source = "declared"`。
2. 未声明则用几何启发（整体本地 AABB 归一化坐标）：
   - `y_norm > 0.62` → turret
   - `y_norm < 0.30` 且 `|x_norm| > 0.55` → track
   - 其余 → hull
   - `zone_source = "geometry"`

### 5.2 入射角

`incidence = abs(dot(ray_dir, hit_normal))`，`angle_factor = lerp(angle_min_factor, 1.0, incidence)`。
擦边命中（掠射）最低只造成 55%。

### 5.3 部位效果

| 部位归零 | 效果 |
|---|---|
| 车体 | 阵亡：标记 dead、广播 `unit_destroyed`、帧末 `queue_free()` |
| 炮塔 | 所有武器一律拒绝开火，原因 `turret_destroyed` |
| 履带 | 速度上限 ×0.35、转向 ×0.6（由裁判每帧钳制） |

## 6. 场地硬限制（固化）

| 限制 | 检查时机 | 违规处理 |
|---|---|---|
| `|velocity| ≤ max_speed_cap` | 每物理帧 | 钳制到上限，`violations.speed += 1` |
| 车底 `y ≤ max_height` | 每物理帧 | 位置压回 0，`violations.height += 1` |
| 中心在地图边界内 | 每物理帧 | 阵亡（`out_of_bounds`） |
| 单帧位移 ≤ `max_step_per_tick` | 每物理帧 | 回退到上一位置，`violations.step += 1` |
| 开火冷却 / 射速 | 开火时 | 拒绝，原因 `cooldown` |
| 出生保护 | 开火/受击时 | 拒绝开火；免疫伤害 |
| 视线遮挡 | 开火时 | 命中墙，不伤目标 |
| 尺寸/原点/碰撞层 | 部署时 | 拒绝部署（既有 validator） |

违规计数不直接惩罚，只广播 `rule_violation`；是否判负由后续回合层决定。

## 7. 对外接口（坦克视角）

```gdscript
# 1) 拿裁判
var combat := get_tree().get_first_node_in_group("combat_director")

# 2) 开火（唯一能造成伤害的途径）
var r: Dictionary = combat.request_fire(self, muzzle_global_position, aim_direction, "ap")
# {"accepted":bool, "reason":String, "hit":bool, "blocked":bool,
#  "target":Object, "zone":"hull|turret|track", "zone_source":"declared|geometry",
#  "angle_factor":float, "damage":float, "killed":bool}

# 3) 查自身状态
var s: Dictionary = combat.get_unit_state(self)
# {"alive","hull","turret","track","team","spawn_protected","cooldown_remaining"}

# 4) 可选单向回调（实现即被调用，不返回值）
func on_combat_event(event: Dictionary) -> void
#  event.type: "hit" | "destroyed" | "violation"
```

- 坦克**不实现**任何伤害计算；也不允许直接改 HP。
- 部署由 `SpawnSlot` 自动登记（`team_index` 由槽位决定），坦克无需自己注册。

## 8. 验证计划（headless 断言）

1. 规则默认值、武器表查询、未知武器被拒。
2. 部位判定：声明 `combat_parts` → 精确命中三部位；未声明 → 几何兜底且 `zone_source == "geometry"`。
3. 入射角：正射因子 ≈ 1.0；60° 掠射因子 < 0.8 且 ≥ `angle_min_factor`。
4. 伤害结算：`ap` 命中车体 → hull 100→58；命中炮塔 → turret 扣 42×0.6，hull 不变。
5. 冷却：连开两枪第二枪被拒；冷却后放行。
6. 出生保护：保护期内开火被拒，受击不扣血。
7. 视线：墙后目标不可命中（`blocked == true`，目标不掉血）。
8. 部件效果：炮塔归零 → 拒绝开火；履带归零 → 速度被钳到 12×0.35。
9. 场地限制：超速被钳制并计违规；`y=3` 被压回；单帧跳 5 m 被回退；出界阵亡。
10. 登记：经 `SpawnSlot` 部署后能查到 team；阵亡后从登记表移除。

## 9. 风险与边界

| 风险 | 缓解 |
|---|---|
| `combat_parts` 被声明得过小 → 少挨打 | 校验必须含 hull、必须在包围盒内、交集体积受限；同时 `zone_source` 会记录，复盘时可查 |
| 同进程作弊无法根除 | 文档明说（§3），规则层只保一致性 |
| 每帧遍历单位做限制检查的开销 | 单位数 ≤ 12，可忽略；实测计入性能断言 |
| 物理射线在高速下漏检 | 用 `intersect_ray` 单次检测即可（子弹按瞬时命中，非抛射物），无隧穿问题 |
| 阵亡时 `queue_free` 外部节点可能打断对方逻辑 | 广播 `destroyed` 事件在前，`queue_free` 在帧末；坦克可在回调里保存状态 |

## 10. 决策记录

- **场地裁判而非自报**：一致性优先；四队实现难度一致。
- **部件制而非装甲面**：更符合坦克题材，且履带/炮塔损坏能自然产生战术差异。
- **契约优先 + 几何兜底**：纯几何判定对模型差异太敏感；`combat_parts` 让判定可控，兜底保证不声明也能跑。
- **速度从 18 降到 12 m/s**：18 m/s 在 5 m 通道里 1.3 s 到顶速，撞车成了最优解；12 m/s 穿越 125 m 场地需 10 s，节奏更适合 4 队迷宫对抗。
- **武器表固定**：避免“自报伤害”这个最强作弊面。

## 11. 后续（不在本期）

回合与计分、复活与出生点轮换、伤害 UI、爆炸溅射、弹药、观战/回放。
