# 比赛入口：写一台坦克，放进场地打一局

这是给**写坦克算法的人（或 AI）**的完整入口说明。你要交付的是一个 `.tscn` + 一个脚本；
剩下的装配、计时、结算、比分都由仓库提供。

```
你的产物                     仓库提供的
────────────────────────     ──────────────────────────────────
teams/<队名>/xxx.gd          场地（maze/相机/物理）
teams/<队名>/xxx.tscn        裁判（命中/伤害/硬限制）
teams/<队名>/xxx.tres        骨架（感知/运动/装配）
match.json（填路径）          比赛运行器（跑一局、出比分）
```

---

## 1. 五分钟跑通

```bash
# ① 复制模板
cp -r teams/_template teams/mytank

# ② 改 teams/mytank/tank_template.gd 里的 _decide()（这就是你的算法）

# ③ 在配置里填你的场景（每次改都要自查）
cp teams/example/match.json teams/mytank/match.json
#   把 "units": ["res://teams/_template/tank_template.tscn"]
#   改成 ["res://teams/mytank/tank_template.tscn"]

# ④ 自查：能不能被场地接收（逐槽 OK / FAIL + 原因）
bash tools/launch.sh check --config=teams/mytank/match.json

# ⑤ 打一局（20 s 对局约 0.7 s 墙钟）
bash tools/launch.sh match --config=teams/mytank/match.json --out=result.json
```

输出末尾是一行 `MATCH_RESULT {...}`（完整 JSON）加一段人读比分。

---

## 2. 你只能动两处

| 缝 | 改什么 | 在哪 |
|---|---|---|
| **作战逻辑** | 观测 → 动作 | 你的脚本里覆盖 `_decide(obs)` |
| **参数** | 火力/机动/防护/感知/外形 | 你的 `.tres`（`TankSpec` 资源） |

其余全部只读：`arena/**`（场地）、`tank/spec|build|control|rl/**`（骨架）。
想改骨架的行为，先提 issue——改了会让四队不公平。

### 2.1 最小脚本

```gdscript
extends TankAgent

func _decide(obs: Dictionary) -> Dictionary:
	# 前向正中那条射线：1.0 = 通畅，0.0 = 贴脸
	var front: float = obs["rays"][int(obs["rays"].size()) / 2]
	if front < 0.2:
		return TankControl.action(0.0, 1.0, 0.0, false)   # 快撞墙：右转
	var contact: Dictionary = obs.get("contact", {})
	if contact.is_empty():
		return TankControl.action(0.6, 0.0, 0.0, false)    # 没目标：巡
	# 有目标：炮塔转向方位 + 开火（命中与伤害由裁判决定）
	return TankControl.action(0.0, 0.0, signf(float(contact["bearing_sin"])), true, "ap")
```

`TankControl.action(throttle, steer, turret, fire, weapon)` 会帮你夹到合法范围，
`TankControl.idle()` 是空动作。你也可以直接返回字典/数组，`TankControl.sanitize()` 会兜底。

### 2.2 参数（`.tres`）

新建 `TankSpec` 资源存成 `.tres`，在场景里挂到根节点的 `spec` 属性：

```ini
# teams/mytank/spec.tres（片段）
[gd_resource type="Resource" script_class="TankSpec" load_steps=2 format=3]
[ext_resource type="Script" path="res://tank/spec/tank_spec.gd" id="1"]
[resource]
script = ExtResource("1")
max_speed = 13.0
hull_hp = 80.0
sensor_range = 55.0
```

完整字段与合规约束见 [坦克参数骨架](tank-skeleton.md)。**参数不合规的车会被裁判拒绝部署**
（不是警告，是上不了场），拒绝原因见 §8。

---

## 3. 观测

`_decide(obs)` 拿到的是字典（`TankSensors.scan()` 的结果 + 裁判状态）：

| 键 | 类型 | 含义 |
|---|---|---|
| `origin` | `Vector3` | 传感器原点（车体中心上方 0.9 m） |
| `forward` | `Vector3` | 车头水平单位向量 |
| `heading_rad` | `float` | 车体朝向角 |
| `motion.speed` | `float` | 当前速度（m/s） |
| `motion.along` | `float` | 速度在车头方向上的投影（负 = 倒车） |
| `motion.turret_heading_rad` | `float` | 炮塔朝向角 |
| `rays` | `Array[float]` | 前向扇形射线，长度 = `spec.sensor_rays`，**0 = 贴脸，1 = 通畅**（张角 110°） |
| `back_ray` | `float` | 背后一条射线，同上 |
| `contact` | `Dictionary` | 最近敌方接触，空字典 = 没看到 |
| `contact.distance` | `float` | 距离（m） |
| `contact.bearing_sin` | `float` | 方位叉乘：**> 0 在右，< 0 在左**（与 `steer > 0` 同号） |
| `contact.bearing_cos` | `float` | 方位点乘：1 = 正前方 |
| `combat` | `Dictionary` | 裁判状态，见下表 |
| `objective` | `Dictionary` | 夺点状态，见"目标"一节（空字典 = 场地没有夺点） |

`combat`（来自 `CombatDirector.get_unit_state()`）：

| 键 | 含义 |
|---|---|
| `alive` | 是否存活 |
| `hull` / `turret` / `track` | 部位剩余 HP |
| `can_fire` | 炮塔是否还能开火（炮塔被打爆 → false） |
| `speed_factor` / `turn_factor` | 履带受损后的机动系数 |
| `spawn_protected` | 是否在出生保护期（此时开火会被拒） |
| `cooldown_remaining` | 冷却剩余秒数 |
| `violations` | 违规计数 `{speed,height,step,bounds}` |
| `team` / `zone_source` | 队伍号 / 部位判定来源（`declared` 或 `geometry`） |

### 3.0 目标（夺点）

场地中央广场有一个**夺点圈**（半径 ≈ 广场尺寸 × 0.35，默认 25 格图约 8.75 m）；
地面有光圈与半透明地盘、中心有高出墙面的灯柱，颜色随归属变化（争夺时橙色呼吸）。
占点位置对四队都是公开信息（类似小地图上的旗子），**不属于地图数据**。

规则：圈内只有一队 → 进度朝它涨满即占领；两队以上 → 争夺，进度冻结；没人 → 回落至中立。
**只有"独占且已占领"才得分**（每秒 1 分），争夺时不加分——所以躲着不动一分也拿不到。

### 3.0.1 击杀得分与反杀（落后方怎么翻）

| 事件 | 得分 |
|---|---|
| 占点方每秒 | **1** |
| 击杀任何人 | **6** |
| 击杀**当前领先方** | 再 **+ min(分差 × 0.25, 30)** |
| 回合最后 25% 时间内的击杀 | 上面两项 **× 1.5** |

领先队伍的车脚下会亮一圈**金环**（悬赏标记），谁值钱一眼可见。

**翻盘算例**（单队 3 台，回合 90 s）：领先方占点拿到 40 分，落后方一次团灭对方 3 台 →
`3 × (6 + min(40×0.25, 30)) = 3 × 16 = 48` → 直接反超。再团灭一次就是 96 分差。
但单次悬赏封顶 30，所以**不会出现"一次团灭抹平整场"**。

设计依据（三条来自实际资料，不是拍脑袋）：

- Riot 的复活机制设计文：翻盘必须"**earned**"——它应当来自领先方的失误，而不是系统白送；
  同时悬赏会**逼领先方把优势用出去**，而不是苟着（[Comeback Mechanics](https://www.leagueoflegends.com/en-gb/news/dev/quick-gameplay-thoughts-2-25-comeback-mechanics)）。
- LoL 的悬赏按**个人表现累积、有上限、可被兑现**，不是按名次直接发钱
  （[Champion gold bounties](https://wiki.leagueoflegends.com/en-us/Champion_gold_bounties)）。
- 桌游设计角度：明着"补贴落后方"是反竞技、让人不爽的；应该用**斜坡/大动作**（例如末轮翻倍）
  把翻盘藏进别的机制里，保持"还有 5% 机会"的张力（[Catch-Up Mechanics](https://daniel.games/catch-up-mechanics)）。

所以我们**没有**做"给落后方加分"这类直补；只做了三件事：击杀本身值钱、领先方值更多钱（有上限）、
末段击杀加权。全部可在 `rules` 里关掉或调平。

### 3.0.2 击杀打断占领

**打死正在占点的那一方的车 → 点立刻被打回中立**，而且击杀方白得 25% 抢点进度。

> 为什么不是"扣一部分进度"：占点方只要还站在圈里，下一帧就会把进度补回 1.0，
> 部分扣减等于没扣。要真的动摇局面，必须把**归属**打掉。
> 想温和一点就把 `hold_break_credit` 调小（0 = 纯中立，0.5 = 白送一半），或直接关掉 `hold_break_enabled`。

这条让"围绕点打架"第一次有了直接收益：你不需要先把点占到，只要把占点的人打死。

### 3.0.2b 复活（死亡时刻 → 复活时长）

**越靠后死，复活越快**；一旦有队伍完全占领夺点，进入**追分阶段**，全员秒复活。

```
delay = lerp(respawn_early, respawn_late, 死亡时刻 / 回合时长)
追分阶段（某队已占领夺点且正在得分）→ delay = 0
```

| 参数 | 默认 | 含义 |
|---|---|---|
| `respawn_enabled` | true | 关掉就是"死一次出局到回合结束" |
| `respawn_early` | 8 s | 回合刚开始就死，等最久 |
| `respawn_late` | 2 s | 回合快结束才死，只等 2 s |
| `respawn_instant_mode` | `all` | 追分阶段：`all` 全员秒活 / `trailing` 只有落后于占领方的队秒活 |

复活位置是原出生点，带 3 s 出生保护（保护期内免伤也**禁火**，不能拿它当免费进攻）。
意义：领先方没法靠"杀人清场"把时间耗完——后期和追分阶段永远有人能压上。

### 3.0.3 平局：加时单挑

所有回合打完仍然是平局时，自动进入**加时赛**：

| 项 | 默认 | 说明 |
|---|---|---|
| 出场 | 每队 **1 台**（槽位 0） | 只考"单台改装 + 个人操作"，不考群战配合 |
| 时长 | 30 s | 超时后按本加时段的伤害判定，仍平则判平 |
| 结束条件 | **先见血** 或 **先占点** | 见血 = 谁先被打死，击杀方胜；占点 = 谁先让点变 held，谁胜 |
| 超时兜底 | 伤害 → **剩余血量** → **并列淘汰顺延** | 见下 |

**超时兜底链**（加时 30 s 内没人死、也没人占点）：

1. 比**本加时段伤害**，唯一最高 → 胜（`reason: damage`）；
2. 仍并列 → 比**剩余血量总和**，唯一最高 → 胜（`reason: hp`）；
3. 前两名还分不出来 → **他俩淘汰，顺延给下一名**（`reason: cascade`）；
4. 全都并列 → 全淘汰 → 判平（`reason: draw`）。

第 3 条是刻意的反僵持规则：**两队都缩着不打，那就都别拿第一，让第三名捡走。**
（`tiebreak_cascade: false` 可关掉，退回"并列即平局"。）

⚠️ **对队伍的含义**：加时只出 **槽位 0** 的车。适合群战的车可以放 1/2 号位，
但 0 号位必须是"单挑也不吃亏"的改装——这是对改装全面性的考验，不是惩罚群战流派。
（你说的"适合群战未必适合单挑"，就是这条规则在赛制上的落点：两种能力都要有。）

`obs["objective"]`：

| 键 | 含义 |
|---|---|
| `distance` | 到圈心距离（m） |
| `bearing_sin` / `bearing_cos` | 圈心方位（与 `steer > 0` 同号；cos=1 表示正前方） |
| `inside` | 是否已在圈内 |
| `owner_team` | 当前归属（-1 = 中立） |
| `state` | `neutral` / `capturing` / `held` / `contested` / `decaying` |
| `progress` | 当前进度 0–1 |
| `radius` | 圈半径 |
| `my_team` | 自己队伍号 |

> 观测**只来自物理射线与裁判状态**，不含地图、不含对手内部状态。
> 训练时你可以读整张图当"上帝"，但 policy 的输入里没有——这条是公平性的底线。

### 3.1 定长向量（给 RL 用）

`agent.observation_vector()` 返回 `PackedFloat32Array`，长度 `24 + sensor_rays`：

| 索引 | 内容 | 索引 | 内容 |
|---|---|---|---|
| 0 | 速度 / `max_speed`（钳到 ±1.5） | 11 … 10+rays | 前向射线逐条 |
| 1–2 | `sin/cos(车体朝向)` | 11+rays | 背后射线 |
| 3–4 | `sin/cos(炮塔朝向)` | 12+rays | 是否有接触（0/1） |
| 5 | 存活（0/1） | 13+rays | 接触距离 / `sensor_range` |
| 6 | 能开火（0/1） | 14+rays | `bearing_sin` |
| 7 | 冷却剩余 / 4 s | 15+rays | `bearing_cos` |
| 8–10 | 车体/炮塔/履带 HP 归一化 | 16+rays | 到圈心距离 / 半径（钳到 3） |
| | | 17+rays | 圈心方位 `bearing_sin` |
| | | 18+rays | 圈心方位 `bearing_cos` |
| | | 19+rays | 是否在圈内（0/1） |
| | | 20+rays | 占领进度（0–1） |
| | | 21+rays | 是否争夺中（0/1） |
| | | 22+rays | 我方持有（0/1） |
| | | 23+rays | 敌方持有（0/1） |

---

## 4. 动作

```gdscript
TankControl.action(throttle, steer, turret, fire, weapon)
#                     -1..1    -1..1   -1..1   bool   "ap"|"heat"|"mg"
```

| 维度 | 语义 | 备注 |
|---|---|---|
| `throttle` | > 0 前进，< 0 倒车 | 倒车速度是前进的 0.45 倍 |
| `steer` | > 0 右转 | 高速时转向能力衰减到 62% |
| `turret` | > 0 炮塔右转 | 与车体解耦，转速受 `turret_rate` 限制 |
| `fire` | 开火请求 | **只是请求**，命中与伤害由裁判算 |
| `weapon` | 武器 ID | 只能从武器表选：`ap` 42/1.8 s、`heat` 65/3.4 s、`mg` 7/0.18 s |

冷却按**每台车一个计时器**：同一台车换武器不重置冷却，车与车互不影响。

---

## 5. 硬规则（裁判强制，不接受"我算过了"）

| 项 | 值 |
|---|---|
| 尺寸 | 长 2.4–3.6（+Z）、宽 1.8–2.6（X）、高 1.2–1.8（Y），车底贴地 |
| 根节点 | `CharacterBody3D`（或 `RigidBody3D`），`+Z` 车头 |
| 碰撞层 | `layer` 含位 2、`mask` 含位 1 与 2；**禁止占位 1** |
| 速度 | ≤ 14 m/s（超了钳制 + 记违规） |
| 高度 | 车底 ≤ 1.2 m（超了压回地面 + 记违规） |
| 单帧位移 | ≤ 1.5 m（超了回退 + 记违规，视为瞬移） |
| 出界 | 中心越出地图 → 阵亡 |
| 出生保护 | 3 s 免伤 + 禁火 |
| 部位 | 车体 100（阵亡）、炮塔 55（禁火）、履带 70（速度 ×0.35、转向 ×0.6） |
| 伤害 | 武器伤害 × 入射角因子（`lerp(0.55,1.0,|dot|)`）× 部位系数 |
| 友军伤害 | 由 `friendly_fire` 控制；关掉时 0 伤害但照扣冷却 |

---

## 6. 比赛配置 `match.json`

```json
{
  "schema": 1,
  "seed": 424242,
  "duration_sec": 120,
  "maze": { "size": 25, "braid": 0.3 },
  "rules": { "rounds": 3, "round_sec": 90, "score_limit": 0, "capture_sec": 4 },
  "teams": [
    { "name": "Alpha",   "color": "#5b8dd6", "units": ["res://teams/alpha/a.tscn"] },
    { "name": "Bravo",   "color": "#d6945b", "units": ["res://teams/bravo/b.tscn"] },
    { "name": "Charlie", "color": "#6fb37a", "units": [] },
    { "name": "Delta",   "color": "#b06fa8", "units": [] }
  ]
}
```

| 字段 | 说明 |
|---|---|
| `seed` | 地图种子；**`0` = 每场随机生成**（实际种子会写进结果）；同非零种子必得同图 |
| `duration_sec` | 比赛时长（5–3600），只剩一队存活时会提前结束 |
| `maze` | 可选覆盖：`size`/`cell_size`/`wall_height`/`braid`/`base_size`/`plaza_size` |
| `rules.rounds` | 回合数 1–7；1 = 单场，>1 = 系列赛（每回合重新部署、夺点归零） |
| `rules.round_sec` | 单回合时长（≤0 则用 `duration_sec`） |
| `rules.score_limit` | 单回合得分上限（0 = 不设限，按时间结束） |
| `rules.capture_sec` | 占点所需秒数 |
| `rules.score_per_sec` | 持有时每秒得分 |
| `rules.kill_score` | 每次击杀的基础分（默认 6） |
| `rules.bounty_ratio` | 悬赏比例：`分差 × 该值`（默认 0.25） |
| `rules.bounty_cap` | 单次悬赏上限（默认 30） |
| `rules.final_phase_ratio` | 末段加权覆盖的回合比例（默认 0.25） |
| `rules.final_phase_multiplier` | 末段击杀分倍数（默认 1.5） |
| `rules.hold_break_enabled` | 打死占点方是否打回中立（默认开） |
| `rules.hold_break_credit` | 打断后击杀方白得的进度（默认 0.25） |
| `rules.tiebreak_enabled` | 平局是否加时（默认开） |
| `rules.tiebreak_sec` | 加时时长（默认 30） |
| `rules.tiebreak_units` | 加时每队出场台数（默认 1） |
| `rules.tiebreak_cascade` | 前两名并列时是否双双淘汰、顺延给下一名（默认开） |
| `rules.respawn_enabled` / `respawn_early` / `respawn_late` | 复活规则（见 §3.0.2b） |
| `rules.respawn_instant_mode` | `all` / `trailing` |
| `rules.maze_per_round` | 每回合换一张随机地图（`seed=0` 时生效） |
| `teams[].units` | 该队提交的场景，**最多 3 个**；顺序对应槽位 0/1/2 |

槽位编号是 `team*3 + slot`（team2 的 unit1 = 槽位 7）。
各队单位数不一致时运行器会提示"人数不对等"——它不禁止，公平性由你自己负责。

---

## 7. 结果

`--out` 写出的 JSON 与 `MATCH_RESULT` 行内容相同：

```json
{
  "schema": 1, "seed": 424242, "duration_sec": 120, "elapsed_sec": 120.0,
  "units_per_team": 1,
  "rounds_configured": 3,
  "rounds": [
    {"index": 0, "sec": 90.0, "score": {"0": 47.0, "1": 0.0}, "winner_team": 0}
  ],
  "teams": [
    {"index": 0, "name": "Alpha", "deployed": 1, "kills": 2, "damage": 210.4,
     "survivors": 1, "score": 47.0, "round_wins": 2}
  ],
  "ranking": [0, 3, 1, 2],
  "winner_team": 0,
  "events": {"hits": 37, "deaths": 3, "violations": 0, "objective_changes": 5,
             "deployed": 4, "rejected": 0}
}
```

| 字段 | 含义 |
|---|---|
| `round_wins` | 赢下的回合数（系列赛的主排序键） |
| `score` | 总得分（夺点 + 击杀，每回合累加） |
| `kill_points` | 其中击杀基础分 |
| `bounty_points` | 其中悬赏分 |
| `kills` | 我造成的、导致对方阵亡的命中数（按 `attacker_team` 归属） |
| `damage` | 我对**敌方**造成的伤害累计（友军/保护期/0 伤害不计） |
| `survivors` | 结束时我队还活着几台 |
| `tiebreak` | 加时记录 `{used, sec, winner_team, reason, units}`；`reason` = `first_blood` / `capture` / `damage` / `hp` / `cascade` / `draw` |
| `ranking` | 回合胜场 ↓ → 总得分 ↓ → 击杀 ↓ → 伤害 ↓ → 存活 ↓；全平按队伍序号稳定排序 |
| `winner_team` | 只有"确有优势"才算赢，全平且加时也没分出 → `-1` |
| `events.rejected` | 被拒绝部署的单位数（> 0 时命令退出码为 1） |
| `events.hold_breaks` | 打断占领的次数 |
| `events.respawns` | 复活次数 |
| `seed_requested` / `maps` | 请求的种子 / 本局实际用到的地图种子列表（每回合一张） |
| `events.bounties` | 悬赏兑现次数 |

---

## 8. 被拒绝部署？对照这张表

`check` 会逐槽打印原因（`SpawnSlot.last_error`）：

| 关键字 | 含义 | 怎么改 |
|---|---|---|
| `槽位为空` | `units` 里这条是空字符串/没填 | 填 `.tscn` 路径 |
| `根节点必须是 CharacterBody3D 或 RigidBody3D` | 根类型不对 | 换根节点类型 |
| `根节点不是 Node3D` | 场景根不是 3D 节点 | 同上 |
| `长度/宽度/高度` | 包围盒超限 | 改形状尺寸，注意**可见网格也算** |
| `原点` | 车底离地 | 把碰撞体/模型挪到 y=0 贴地 |
| `碰撞层/层 1` | 层或掩码配错 | `layer` 含位 2、`mask` 含 1 与 2 |
| `零体积/奇异` | 包围盒没体积 / 缩放含 0 | 修形状与缩放 |
| `对抗规则校验: 规则违规` | 参数超预算/硬上限 | 跑 `spec.violations()` 看具体条目 |
| `对抗规则校验: combat_parts` | 部位声明不合法 | 用 `TankLayout.combat_parts()`，别手写 |

自查一次就够快：`bash tools/launch.sh check --config=...`（秒级）。

---

## 9. 训练

- **本仓库原生**：`tank/rl/tank_env.gd` 是 gym 语义环境（`reset()` / `step()` 五元组），
  观测就是上面的定长向量，动作就是四元组。
- **SB3 / ml-agents / godot-rl**：`tank/rl/tank_agent_adapter.gd` 提供同名方法，
  映射表与 Python 侧胶水见 [强化学习桥接](rl-bridge.md)。
奖励里已经内置目标收益：抢下夺点 `+0.5`，守住且自己在圈内 `0.02/s`——"躲着不动"不再是最优解
（换算见 [强化学习桥接 §3.1](rl-bridge.md)）。

- **批量评测比训练更快**：`match` 模式用 `--fixed-fps` 关掉实时同步，
  20 s 对局 ≈ 0.7 s 墙钟。不用写循环，直接用现成的：

```bash
python3 examples/rl/evaluate.py --config teams/mytank/match.json --seeds 1-20 --out eval.json
```

  它逐局调 `launch.sh match`，汇总每队胜率/击杀/伤害/场均存活，可直接当黑盒优化的适应度函数。

---

## 10. 公平红线（会被裁判或评审抓住）

| 红线 | 后果 |
|---|---|
| 改 `arena/**` 或 `tank/spec|build|control|rl/**` | 四队共用，改了就是作弊；评审会看 diff |
| 参数超预算/硬上限 | 裁判在**登记时**拒绝部署，上不了场 |
| 自报伤害 / 自定射速 / 伪造命中 | 无效：伤害只认裁判的武器表 |
| 在 `_decide` 里遍历场景树读对手位置或读 `arena.grid` | 目前**无法技术阻断**（同进程），属规则红线：查出来即取消资格 |
| 每帧做上万次物理查询 | 同样无法阻断，但会拖慢所有人；评审按算力预算抽查 |

> 诚实说明：同进程下没有真正的沙箱。裁判能保证"结算一致、可复现、可复盘"，
> 但不能阻止一段代码去偷看。这条信任成本由赛制（代码公开评审 + 同预算）承担。

---

## 10.1 打目标的示例

```gdscript
extends TankAgent

func _decide(obs: Dictionary) -> Dictionary:
	var zone: Dictionary = obs.get("objective", {})
	var contact: Dictionary = obs.get("contact", {})
	# 有敌人：先打
	if not contact.is_empty():
		return TankControl.action(0.0, 0.0, signf(float(contact["bearing_sin"])), true, "ap")
	if zone.is_empty():
		return TankControl.action(0.5, 0.0, 0.0, false)
	if bool(zone["inside"]):
		return TankControl.action(0.0, 0.0, 0.0, false)   # 站住圈里拿分
	# 没在圈里：一边朝圈心方向转向，一边看前向射线决定敢不敢踩油门
	var front: float = obs["rays"][int(obs["rays"].size()) / 2]
	var throttle := 0.8 if front > 0.35 else -0.4        # 前面堵了就倒一点再转
	return TankControl.action(throttle, signf(float(zone["bearing_sin"])), 0.0, false)
```

（真正的寻路是你们算法的核心：场地只给射线和夺点方位，不给地图。）

## 11. 已知边界（不是 bug，是当前阶段的取舍）

- **枪管不可命中**：命中盒只有车体/炮塔/履带三块。枪管若加碰撞体，随炮塔转向会改变部署包围盒，
  与"尺寸上限"冲突，所以有意不加。
- **装甲厚度/穿深未接线**：`front_mm` 等字段目前只进分数与审计，伤害仍是"武器表 × 入射角 × 部位系数"。
  下一层的公式已写在 [骨架文档 §5](tank-skeleton.md)。
- **没有回合/复活/占点**：一场 = 连续对抗到时间结束或只剩一队。
- **没有音效/UI**：比分看 `match.json`。
