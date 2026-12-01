# 竞技场接入规范（给四支队伍的硬性要求）

竞技场只提供**空间与物理**。四支队伍各自实现自己的车辆、算法与参数，最终以「场景文件」的形式放进场地。
场地不会读取你的任何代码、不提供寻路、不提供地图数据——你的单位必须靠自己的传感器（射线、扫描、碰撞）理解环境。

## 1. 硬性尺寸

| 维度 | 允许范围 | 对应轴 |
|---|---|---|
| 长（车头方向） | **2.4 – 3.6** | +Z |
| 宽 | **1.8 – 2.6** | X |
| 高 | **1.2 – 1.8** | Y |

包围盒由你场景里**所有启用的** `CollisionShape3D` **加上所有可见网格** `MeshInstance3D` 合并得出，不是单个形状。
所以贴图/炮管之类的视觉部件不能显著超出上表——否则会被判超限。`disabled = true` 的碰撞形状不计入。

**为什么是这个范围**：通道宽 5 单位。最不利情形是 3.6 × 2.6 的车在通道内原地转向，其扫掠对角直径 √(3.6² + 2.6²) ≈ 4.44 < 5，可以转过来；再长或再宽就会卡死。

## 2. 根节点与坐标

- 根节点必须是 **`CharacterBody3D`**（推荐）或 `RigidBody3D`。
- 原点在**车底中心**，落地时 `|min_y| ≤ 0.05`（即包围盒底部贴着 y = 0）。
- **+Z 是车头**。出生朝向由场地给定，你不需要自己处理起始角度。
- 不要求也不禁止悬挂/履带等实现细节，只要包围盒与碰撞形状符合上表。

## 3. 碰撞层（唯一的跨方协议）

| Godot 层号 | bit 值 | 用途 |
|---|---|---|
| 1 | 1 | **场地**（墙、地面）——只读，**禁止占用**（占用会被直接拒绝） |
| 2 | 2 | **你的单位**（必须占用） |
| 3 | 4 | 弹药（预留） |
| 4 | 8 | 拾取物（预留） |
| 8 | 128 | 场地调试角色（无视它） |

- `collision_layer` 必须包含位 2。
- `collision_mask` 必须同时包含位 1（撞墙、贴地）与位 2（车车碰撞）。

## 4. 禁止

- 修改或覆盖 `arena/**` 下任何文件。
- 新增 autoload（全局单例）——场地不接受场景以外的全局状态。
- 占用碰撞层 1。
- 飞行、穿墙、瞬移越墙（靠射线或碰撞位移越界都会被物理拒绝，且视为违规）。
- 在加载时替换或改写场景树根。

## 5. 接入步骤

1. 把你的坦克做成一个 `.tscn`，按上面要求配好根节点、尺寸、原点、朝向、碰撞层。
2. 场地主场景 `arena/scene/main.tscn` 的根节点 `ArenaMain` 有一个导出属性 **`slot_scenes`（`Array[PackedScene]`，12 个）**，顺序固定：
   `team0-槽0, team0-槽1, team0-槽2, team1-槽0, … team3-槽2`。把 `.tscn` 拖进你队对应的槽位即可。
3. 每队 3 个槽位，场地按 `units_per_team`（1–3）在前 N 个槽位实例化；未填的槽保持空。
4. 不修改 `arena/**` 的任何代码——数据（`slot_scenes` 属性）属于场景装配，不属于代码。
5. 场地在加载/重生成时自动校验，不合格**拒绝加载**并打印原因（`arena units: deployed=N rejected=M`）。

## 6. 被拒原因对照

| 日志关键字 | 含义 | 怎么改 |
|---|---|---|
| `根节点` | 根节点不是 CharacterBody3D / RigidBody3D | 换根节点类型 |
| `碰撞形状` | 一个 `CollisionShape3D` 都没有，或用了不支持的形状 | 加上 Box/Sphere/Capsule/Cylinder/Convex 之一 |
| `长度` | Z 向包围盒超出 2.4–3.6 | 缩放或改模型 |
| `宽度` | X 向超出 1.8–2.6 | 同上 |
| `高度` | Y 向超出 1.2–1.8 | 同上 |
| `原点` | 包围盒底部离地超过 ±0.05 | 把模型/碰撞体挪到 y = 0 贴地 |
| `碰撞层` | `collision_layer` 未含位 2，或 `collision_mask` 未含位 1 与 2 | 改碰撞层/掩码 |
| `层 1` | 误占了场地专用的碰撞层 1 | 把 `collision_layer` 改成只含位 2（以及你自己的其它位） |
| `零体积` / `奇异` | 包围盒没有体积，或根节点 scale 含 0 | 修形状尺寸/缩放 |
| `场景树` | 在树外调用校验（只影响工具脚本，正常部署不会出现） | 先入树再校验 |

## 7. 对抗规则接入（命中与伤害由场地裁判）

伤害**只能**由场地裁判结算。坦克不允许自行扣血、自报伤害或伪造命中。

### 7.1 开火

```gdscript
var combat := get_tree().get_first_node_in_group("combat_director")
var r: Dictionary = combat.request_fire(self, muzzle_global_position, aim_direction, "ap")
# r = {"accepted":bool, "reason":String, "hit":bool, "blocked":bool,
#      "zone":"hull|turret|track", "zone_source":"declared|geometry",
#      "angle_factor":float, "damage":float, "killed":bool,
#      "attacker":Node3D, "attacker_team":int, "friendly":bool}
```

拒绝原因：`not_registered` / `dead` / `spawn_protected` / `turret_destroyed` / `unknown_weapon` / `bad_direction` / `origin_off_unit` / `cooldown`。

- 武器只能报 ID：`ap`（42 伤害，1.8 s）、`heat`（65，3.4 s）、`mg`（7，0.18 s）。
  冷却按**每台车一个计时器**算：同一台车换武器不会重置冷却，所以不能靠切枪绕过射速；
  不同车之间互不影响。
- **友军伤害**：由 `CombatRules.friendly_fire` 控制（默认开）。关掉时同队互射伤害为 0，
  但**仍然消耗冷却**——不给你"空枪骗冷却"的口子。命中结果里带 `friendly` 标记。
- 炮口必须在自己车体包围盒外扩 0.6 m 内，否则拒绝。
- 射线从炮口出发，最长 100 m；被墙挡住只算命中墙，不伤目标。

### 7.2 状态查询

```gdscript
var s := combat.get_unit_state(self)
# {"alive","hull","turret","track","team","spawn_protected","cooldown_remaining","violations"}
```

### 7.3 部件声明（推荐）

在坦克根节点声明三个**本地坐标 AABB**，裁判用它判定命中部位：

```gdscript
var combat_parts := {
	"hull":   AABB(Vector3(-1.3, 0.0, -1.8), Vector3(2.6, 1.2, 3.6)),
	"turret": AABB(Vector3(-0.7, 1.2, -0.7), Vector3(1.4, 0.45, 1.4)),
	"track":  AABB(Vector3(-1.3, 0.0, -1.8), Vector3(0.5, 0.5, 3.6)),
}
```

也可以用 `set_meta("combat_parts", ...)` 注入。规则：

- 必须含 `hull`（唯一下场条件）。
- 每个盒要有体积、在整体包围盒内（±5 cm）。
- 两两之间只允许**完全包含**或**不相交**；部分重叠会被拒绝部署。
- 判定优先级 `turret → track → hull`。
- 不声明则退回几何启发（`y_norm > 0.62` 炮塔、底部外侧履带、其余车体），并在事件里标 `zone_source = "geometry"`。

| 部位 | HP | 系数 | 归零后果 |
|---|---|---|---|
| 车体 | 100 | ×1.0 | 阵亡（裁判帧末销毁节点） |
| 炮塔 | 55 | ×0.6 | 不能开火 |
| 履带 | 70 | ×0.85 | 最高速 ×0.35、转向 ×0.6 |

伤害 = 武器伤害 × 入射角因子（`lerp(0.55, 1.0, |dot(射线, 法线)|)`）× 部位系数。

### 7.4 场地硬限制（裁判强制执行）

| 限制 | 处理 |
|---|---|
| 速度 > 14 m/s | 钳制 + 记违规 |
| 车底 y > 1.2 | 压回地面 + 记违规 |
| 单帧位移 > 1.5 m | 回退位置 + 记违规 |
| 中心越出地图边界 | 判阵亡 |
| 出生保护 3 s | 免伤 + 禁火 |
| 自报伤害 / 自定射速 | 无效（只认裁判） |
| 瞬移（单帧位移 > 1.5 m） | 回退位置 + 记违规；工具/摆位请用 `combat.teleport_unit(unit, pos)` |
| 同队互射 | 受 `friendly_fire` 控制，关掉时 0 伤害但照扣冷却 |

### 7.5 夺点（目标）

场地中央广场有一个夺点圈（半径 = 广场尺寸 × 0.35，默认 25 格图约 8.75 m）。
**圈的位置是公开信息**（相当于小地图上的旗子），与你单位的位置无关，不属于地图数据。

```gdscript
var o: Dictionary = combat.get_objective_state(self)
# {"distance","bearing_sin","bearing_cos","inside","owner_team","state",
#  "progress","radius","my_team"}
```

规则：圈内只有一队 → 进度朝它涨满即占领；两队以上 → 争夺，进度冻结；没人 → 回落至中立；
已有归属被敌方抢时进度先归零。**只有"独占且已占领"才得分。**

归属变化时裁判广播 `objective_changed`（只给回放/UI 用，坦克不需要订阅）。

### 7.6 可选回调

实现即被调用（不需要返回值）：

```gdscript
func on_combat_event(event: Dictionary) -> void:
	# event.type: "hit" | "destroyed"
```

## 8. 支持的碰撞形状

`BoxShape3D`、`SphereShape3D`、`CapsuleShape3D`、`CylinderShape3D`、`ConvexPolygonShape3D`。
其他形状（如 `ConcavePolygonShape3D`、`WorldBoundaryShape3D`）判为**无法判定**，直接拒绝——请改成上面支持的形状。
空点集的 `ConvexPolygonShape3D` 同样按无法判定拒绝（它在物理上根本没有体积）。

## 8. 校验时机

根节点类型在**入树之前**检查，因此根类型不合格的场景不会执行任何 `_ready`。
其余检查（尺寸/原点/层）需要 `global_transform`，发生在入树之后——如果你在 `_ready` 里做有副作用的初始化，请注意它已经执行过了。
