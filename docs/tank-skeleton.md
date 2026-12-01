# 坦克基础参数骨架

> 本仓库仍然**不做坦克**。这里给的是四队共用的**骨架**：参数表、公平契约、两个可以各自演化的算法缝
> （作战逻辑 / 模型构建），以及一条通往强化学习的适配层。
> 目录在 `tank/`，与 `arena/`（场地）只通过公开契约单向依赖：坦克读场地规则，场地不认坦克。

```
tank/
  spec/     tank_spec.gd   tank_layout.gd   tank_limits.gd      ← 参数与公平契约（纯数据）
  build/    tank_model_builder.gd                              ← 模型构建缝
  control/  tank_agent.gd  tank_sensors.gd  tank_mover.gd  tank_control.gd   ← 作战逻辑缝
  rl/       tank_env.gd    tank_agent_adapter.gd               ← 强化学习适配
```

![骨架装配](screenshot-tank-skeleton.png)

> 上图是 `TankModelBuilder` 用两个不同 `TankSpec` 装配出来的默认车（`tools/capture_tank.tscn` 自己渲染）。
> 这是**骨架**：四队各自会写出自己的车，这里只证明"参数 → 布局 → 节点树"这条路是通的，
> 而且**装饰几何全部落在布局盒内**（否则部署包围盒会变大，断言会红）。

## 1. 两条缝，各管一件事

| 缝 | 文件 | 你改什么 | 不影响什么 |
|---|---|---|---|
| **模型构建** | `tank/build/tank_model_builder.gd` + `tank/spec/tank_layout.gd` | 车体怎么由盒子拼出来：尺寸、炮塔、履带、披挂、命中盒 | 决策、物理、裁判、公平分数 |
| **作战逻辑** | `tank/control/tank_agent.gd` 的 `_decide(obs)` | 看到什么、想干什么（追击/绕后/卡点/撤退） | 模型、参数、裁判结算 |

两者的公共信封：

- 模型构建只吃 `TankSpec` 的外形段，吐 `TankLayout`（纯数据）+ 节点树（`TankModelBuilder.attach()`）。
- 作战逻辑只吃**观测字典**，吐**动作字典**（`{throttle, steer, turret, fire, weapon}`），
  动作由 `TankMover` 翻译成物理，开火由 `TankControl`→`TankMover`→场地裁判结算。
- 所以：换模型不会改变打法，换打法不会改变模型——两条算法可以四队各自独立演进。

### 模型构建缝的最小例子

```gdscript
# 1) 只改数字：加宽车体、加长炮管（仍然受 2.4–3.6 × 1.8–2.6 × 1.2–1.8 约束）
var spec := TankSpec.new()
spec.hull_size = Vector3(2.6, 0.65, 2.6)
spec.barrel_length = 1.1
print(spec.violations())          # 空数组 = 能参赛

# 2) 改结构：覆盖 attach()，在 TankLayout 的盒子上加"装甲披挂/储物箱"
#    —— 只要最终 `DeploymentValidator.local_aabb()` 仍等于 layout.envelope 即可（有断言保证）
```

### 作战逻辑缝的最小例子

```gdscript
class_name MyTank
extends TankAgent

func _decide(obs: Dictionary) -> Dictionary:
	# obs["rays"] 前向 N 条（0=贴脸 … 1=通畅）、obs["contact"] 最近敌方、obs["combat"] 部位血量
	var front: float = obs["rays"][obs["rays"].size() / 2]
	if front < 0.25:
		return TankControl.action(0.0, 1.0, -0.6, false)   # 快撞墙：右转 + 炮塔回正
	var contact: Dictionary = obs.get("contact", {})
	if contact.is_empty():
		return TankControl.action(0.7, 0.0, 0.0, false)     # 没目标：沿墙巡
	return TankControl.action(0.0, 0.0, signf(float(contact["bearing_sin"])), true, "ap")
```

## 2. 参数表

`TankSpec` 只有数字，没有行为。分五段，每段都被至少一个消费者读取：

| 段 | 关键字段 | 谁读 |
|---|---|---|
| 身份 | `id` `team` `role` `primary_weapon` | 清单、审计、裁判（武器白名单） |
| 火力 | `caliber_mm` `reload_sec` `aim_time_sec` `damage` `penetration_mm` `normalization_deg` `ricochet_deg` | 公平分数、决策（何时开火）、**下一层装甲模型** |
| 机动 | `max_speed` `accel` `turn_rate` `turret_rate` `mass_t` | `TankMover` 实际执行、公平分数 |
| 防护 | `hull_hp` `front_mm` `side_mm` `rear_mm` `turret_mm` | 公平分数、下一层装甲模型 |
| 感知 | `sensor_range` `sensor_rays` `sensor_refresh_hz` | `TankSensors` 实际执行、观测维度 |
| 外形 | `hull_size` `turret_size` `barrel_length` `barrel_radius` `track_width` `track_height` | `TankLayout` → `TankModelBuilder` |

## 3. 公平契约（`TankLimits`）

四队共用一份数字，改它等于改规则。当前 `RULES_VERSION = 1`：

| 规则 | 内容 | 为什么 |
|---|---|---|
| R1 下限 | 任一维度分数 ≥ **10** | 不许摆烂到不可对战 |
| R1 上限 | 任一维度分数 ≤ **50** | 单维优势有天花板 |
| R2 总预算 | 三维之和 ≤ **115** | 想拉满一维，必须砍另外两维 |
| R3 交换律 | 某维 > **42** 时，另外两维均值必须 ≤ **30** | 禁止"六边形战士" |
| R4 硬上限 | 速度 ≤ 14 m/s、炮塔 ≤ 60°/s、口径 30–122 mm、质量 20–70 t、感知 20–80 m | 与裁判硬限制/通道尺度对齐 |
| R5 包围盒 | 2.4–3.6 × 1.8–2.6 × 1.2–1.8，车底贴地 | 必须能过部署校验、能在 5 单位通道内原地转向 |

三维分数的归一化锚点写在 `TankLimits.scores()` 里（每个字段从"多烂"到"多好"的线性映射）。
默认车 ≈ **火力 27.8 / 机动 33.2 / 防护 36.0 = 97.0 分**，是合规的基线。

**执法点在哪**：不是靠队伍自己调用 `spec.violations()`。`CombatDirector.register_unit()` 会向单位要
`get_spec_for_referee()` 快照并强制校验，非法参数**直接拒绝部署**（`SpawnSlot` 打印原因并丢弃实例）。
这条是公平的技术保证——尤其是 `sensor_range`/`sensor_rays` 这类不进裁判结算的字段，
如果只在队伍侧校验，就变成"调大就变强"的免费午餐。

此外 `TankLimits.audit(specs)` 给组织者用：同一 `role` 内按中位数比值带
（`< 0.65` 或 `> 1.55`，样本 < 4 不判）找掉队者与超标者。**这是"相对公平"，和上面的"绝对预算"互补**。

## 4. 今天强制执行 vs 留给下一层

认清边界比多写代码重要。下表是**当前真实行为**，不是愿景：

| 参数 | 今天 | 说明 |
|---|---|---|
| 全部参数（R1–R5） | ✅ 裁判在**登记时**强制校验，非法即拒绝部署 | `CombatDirector.register_unit` → `get_spec_for_referee()` |
| 包围盒 / 原点 / 碰撞层 | ✅ 裁判拒绝部署 | `DeploymentValidator` |
| `max_speed` | ✅ 裁判每帧钳制 ≤ 14，`TankMover` 按 spec 自限 | 双层保险 |
| `turret_rate` / `turn_rate` / `accel` | ✅ `TankMover` 执行 | 超上限由 R4 拦在参数校验 |
| `sensor_range` / `sensor_rays` | ✅ `TankSensors` 执行 | 观测维度因此固定 |
| `sensor_refresh_hz` | ⚠️ 只进参数校验 | 目前每物理帧都扫一次；节流会让观测变旧，需与 `action_repeat` 一起设计 |
| `primary_weapon` | ✅ 裁判只认武器表 ID | 自报伤害无效 |
| `reload_sec` | ⚠️ 只能**更慢**，不能更快 | 裁判按武器表冷却执行 |
| `hull_hp` / 部位 HP | ⚠️ 不生效（裁判用固定 100/55/70） | 见 §5 |
| `damage` / `penetration_mm` / 各向 `*_mm` | ❌ 未接线 | 等装甲/穿深模型，见 §5 |
| `normalization_deg` / `ricochet_deg` | ❌ 未接线 | 同上 |
| `mass_t` | ⚠️ 只进分数与审计 | 未参与加速度计算 |

`TankSpec.referee_loadout()` 明确返回"裁判今天会采信的部分"（武器 + 自限速度），
其它字段标为声明值。**不要以为改 `damage` 就能改伤害**——伤害只认裁判的武器表。

## 5. 下一层要接线的东西（按优先级）

1. **装甲/穿深模型**：把 `front_mm/side_mm/rear_mm/turret_mm` 变成等效厚度，
   替换现在裁判里的固定部位系数。可实现的公式（业界常见、可直接算）：

   ```text
   θ  = acos(clamp(dot(-ray_dir, plate_normal), 0, 1))    # 与装甲板法线夹角
   跳弹：AP/APCR θ > 70°，HEAT θ > 85°（HE 不跳弹）
   归一化：θ' = max(0, θ - normalization_deg)
   等效厚度：t_eff = thickness / cos(θ')
   超口径（可选）：caliber ≥ 3×thickness 时跳过跳弹判定
   穿透条件：penetration_mm × U(0.75,1.25) ≥ t_eff
   ```

   出处：`t/cos θ` 与算例来自 WoT 社区广为引用的 *The Chieftain's Guide: Armor Angles*；
   归一化角/跳弹线/±25% 穿深随机属社区整理资料（不同版本有冲突），因此**全部做成可配置字段**，
   默认值与出处一起写进 `TankSpec`，不写死在代码里。三倍口径跳过跳弹这一条是社区惯例，不是官方规则。

2. **弹药与抛射物**：把即时射线换成 `layer 3` 的抛射体，裁判只结算命中结果。
3. **回合/计分**：裁判已广播 `unit_hit` / `unit_destroyed` / `rule_violation`，回合层订阅即可。

## 6. 与场地的边界（不要越线）

- `tank/**` 可以 `load()`/引用 `arena/**` 的**公开契约**（`WeaponTable`、`CombatDirector.GROUP`、
  `DeploymentValidator`、`MazeBuilder.spawn_transforms`），因为规则本来就是公开的。
- `arena/**` **不允许**出现任何 `res://tank` 字样——`tools/tests.gd` 有断言守着。
- 坦克**不能**读 `arena.grid`（迷宫数据）做决策：`TankSensors` 只发物理射线。
  想验证这点，看 `TankSensors.scan()` 里没有任何 `grid`/`MazeGrid` 引用。

## 7. 参考与取舍

| 主题 | 参考 | 我们的取舍 |
|---|---|---|
| 运动模型 | Godot 4 `CharacterBody3D` / `RigidBody3D` / `VehicleBody3D` 官方文档；开源履带车多走"射线悬挂 + 左右差速" | 选**运动学** `CharacterBody3D`：无抖动、可复现、好回放；差速/悬挂留作下一层（`TankMover` 是唯一改动点） |
| 部位伤害 | 主流商业坦克游戏都是"部件化"（炮塔/履带/发动机/弹药架各带 HP 与后果） | 先做三部位（车体/炮塔/履带），后果固定且写进裁判；装甲板级模型留给 §5 |
| 参数公平 | 多数开源项目用"同组中位数比值带"做平衡审计，而非简单总点数 | 两者都做：绝对预算（R1–R3）保证没有免费强度，比值带（`audit`）给组织者做车队体检 |
| RL 接入 | stable-baselines3 的 `gym.Env`/`VecEnv` 契约；Unity ml-agents 的 `Agent` 契约；godot-rl 的 `AIController3D` 契约 | 以 `TankEnv` 为唯一事实源，另写同名适配器，**不把任何插件变成依赖**；详见 [rl-bridge.md](rl-bridge.md) |

> 说明：上述 RL 契约来自各自官方文档；godot-rl 的方法名按其公开仓库整理，
> 未在本仓库内验证其在 Godot 4.7 上开箱可用——适配器只承诺方法名与语义，插件由使用者自装。
