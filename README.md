# Maze Arena — 四方对抗竞技场

`v0.2.0` · 3D 俯视斜角（2.5D 观感）的程序生成迷宫竞技场。**本仓库只做场地与骨架，不做坦克。**
四支队伍各自实现独立算法与参数的车辆，通过出生槽接入同一个物理场地对抗。

- 引擎：Godot **4.7.2** stable（本项目用 `/Applications/Godot.app` 验证）
- 美术资源全部为 **CC0**（Poly Haven 混凝土/沥青/金属板 + 废土 HDRI），见 [assets/CREDITS.md](assets/CREDITS.md)；贴图缺失时自动回退纯色，项目仍可运行

| 美化前（纯色） | 美化后（CC0 材质） |
|---|---|
| ![before](docs/screenshot-flat.png) | ![after](docs/screenshot.png) |

## 画面构成

| 元素 | 做法 | draw call |
|---|---|---|
| 墙体 | MultiMesh + 混凝土 PBR（世界三平面投影） | 1 |
| 地面 | 单张平面 + 沥青 PBR | 1 |
| 墙顶压条 | MultiMesh + 金属板 | 1 |
| 混凝土地坪（四基地 + 广场） | MultiMesh（同混凝土、压暗） | 1 |
| 四队色块 / 描边 | MultiMesh + 顶点色（描边不受光，保证远距离可读） | 1 + 1 |
| 合计 | | **12**（含光照与阴影 pass） |

实测：`video_mem ≈ 230 MB`（2K 贴图已开 VRAM 压缩 + 4096 阴影图）。键控点：`sun.light_energy` / `env.fog_density` / `env.adjustment_contrast` / `ArenaMaterials.uv1_scale`。

## 启动入口

统一入口脚本 `tools/launch.sh`，三种交付方式：

```bash
bash tools/launch.sh                            # 图形启动（Godot --path .）
bash tools/launch.sh headless --seed=42         # 无头生成 + 机器可读清单
bash tools/launch.sh check  --config=teams/example/match.json   # 坦克提交自查（秒级）
bash tools/launch.sh match  --config=teams/example/match.json   # 四队打一局，出比分
bash tools/launch.sh policy --policy=teams/alpha/policy.json     # 校验训练出来的权重
bash tools/launch.sh bridge --port=11008         # 训练桥（给 Python 侧连）
bash tools/launch.sh test                       # 全部 headless 断言
```

`match` 用 `--fixed-fps` 关掉实时同步：**20 秒对局 ≈ 0.7 秒墙钟**，适合批量评测与训练。

底层官方入口仍是仓库根目录的 **`res://main.tscn`**（转发到 `res://arena/scene/main.tscn`），已写入 `project.godot` 的 `run/main_scene`；编辑器打开本目录按 F5 即可。

```bash
# 无头清单（同 seed 必得同图，含出生点/边界/规则数字，可直接给四队）
bash tools/launch.sh headless --seed=42 --json=/tmp/arena.json
# 只有单位全部通过校验才退出 0（CI 用）
bash tools/launch.sh headless --seed=42 --strict --quiet
```

详细参数、清单字段、退出码与复现性见 **[docs/arena-launch.md](docs/arena-launch.md)**。

启动成功会打印一行 `arena seed=<种子> open=<通路格数> walls=<墙块数>`。

## 操作

| 输入 | 作用 |
|---|---|
| 中键拖拽 | 旋转视角（俯仰 −20°…−80°） |
| 滚轮 | 缩放（0.4×–2.5×） |
| 右键拖拽 | 平移视点（限制在地图内） |
| `W` `A` `S` `D` | 移动调试角色（胶囊体，用来验证碰撞与尺度） |
| `R` | 换随机种子重新生成 |
| `Tab` | 显示/隐藏网格叠层（**仅人类调试**，不提供任何数据接口） |

## 地图参数

| 参数 | 值 |
|---|---|
| 网格 | 25 × 25 |
| 格子尺寸 | 5 × 5 单位 |
| 墙高 | 4 单位 |
| 结构 | 完美迷宫（轨道 DFS）+ 30% 去死胡同 |
| 对称性 | 严格四重旋转对称（`R(x,y) = (y, 24-x)`） |
| 基地 | 四角各 3 × 3 格（15 × 15 单位），每队 3 个出生位 |
| 中央 | 5 × 5 格（25 × 25 单位）开放广场 |
| 碰撞体 | 约 300–340 个（逐格 BoxShape3D，射线不漏） |

## 截图（不开窗口也能出图）

```bash
/Applications/Godot.app/Contents/MacOS/Godot --path . --resolution 1280x800 res://tools/capture.tscn
# 输出 .shot/arena.png
```

用 Godot 自身渲染并保存视口，不依赖系统录屏权限。

## 物理验证记录（验证完已删除坦克）

为了确认场地物理契约可用，曾用一台**临时**的常规运动学坦克（长 3.6 / 宽 2.6 / 高 1.8，层 2 / 掩码 1|2，原点贴地，+Z 车头）通过 `slot_scenes` 注入四队出生位，跑 24 项物理断言，全部通过：

| 验证项 | 结果 |
|---|---|
| 接入规范校验、碰撞层、掩码 | 通过 |
| 静止贴地不沉陷 | `y = 0.000` |
| 加速 / 松油门滑行停止 | 0.75 s 达 10.5 m/s；松油门后 0.00 m/s |
| 通道内最高速 | 18.0 / 18.0 m/s |
| 转向 | 0.5 s 满舵 38°（起始 7.0 m/s） |
| 撞墙不穿透 / 不隧穿 | 违规帧 0；车头余量 0.00 m；单帧位移 0.07 m |
| 5 单位通道通行 | 前进 25.7 m，全程未穿出通道 |
| 车车碰撞 | 间距 3.59 m（未穿透）、未越过对方、速度吸收 |
| 四队 `slot_scenes` 注入 | 4/4 部署、4/4 贴地、4/4 通过规范校验 |

| 通道内的坦克（宽 2.6 过 5 单位通道） | 两车对撞（间距 3.77 m 未穿透） |
|---|---|
| ![tank corridor](docs/screenshot-tank-corridor.png) | ![tank collide](docs/screenshot-tank-collide.png) |

**验证后已删除全部坦克代码**（含 `verification/` 目录与相关断言），原因：
1. 四支队伍要各自实现自己的坦克与算法，仓库里留一份参考实现会形成不公平的起点；
2. `arena/` 与坦克必须保持解耦——验证是对外契约的一次性检查，不是产品代码；
3. 场地本身不需要任何坦克代码即可运行。

需要复现这套验证时，按上表自己写一台符合 [接入规范](docs/arena-entry-spec.md) 的车即可。

## 对抗规则（全局裁判）

伤害**只**由场地裁判结算（`arena/combat/`），坦克只上报开火意图，不能自报伤害。

| 项 | 值 |
|---|---|
| 武器 | `ap` 42/1.8 s、`heat` 65/3.4 s、`mg` 7/0.18 s（每台车一个冷却计时器，换枪不重置） |
| 部位 | 车体 100（阵亡）、炮塔 55（禁火）、履带 70（速度 ×0.35） |
| 命中 | 射线命中点 → 部位（契约 AABB 优先）→ 入射角因子 → 伤害 |
| 硬限制 | 速度 ≤ 14 m/s、车底 y ≤ 1.2、单帧位移 ≤ 1.5 m、出界即死、出生保护 3 s |
| 车体基线 | 最高速 12 m/s、加速 5.5、转向 55°/s 静止 → 35°/s 满速 |

```gdscript
var combat := get_tree().get_first_node_in_group("combat_director")
combat.request_fire(self, muzzle_global, aim_dir, "ap")   # 唯一造成伤害的途径
combat.get_unit_state(self)                                # {alive, hull, turret, track, ...}
```

攻击方面对的是**同进程代码**：本层保证四队结果一致、可复现、可复盘，不构成沙箱。详见 [接入规范 §7](docs/arena-entry-spec.md)。

## 打一局（交付入口）

四支队伍各自提交 `.tscn`，写进 `match.json`，一条命令开打：

```bash
bash tools/new_team.sh mytank                                   # 一键生成你的队伍工程
bash tools/launch.sh check --config=teams/mytank/match.json      # 先自查能不能上场
bash tools/launch.sh match --config=teams/mytank/match.json --out=result.json
```

写坦克的人（或 AI）只需要读 **[任务书](docs/ai-briefing.md)**；要查函数签名看
**[可调 API 面](docs/api-surface.md)**。

```
比分（seed=20260101，时长 20.0 s，实际 20.0 s）：
  Alpha      击杀 0   伤害 0.0     存活 1/1
  ...
  结果：平局（或没有分出胜负）
  事件：命中 0，阵亡 0，违规 0，被拒 0
```

**夺点是主要得分手段**：中央广场有一个夺点圈（地面有光圈、中心有高出墙的灯柱），
独占且占领后每秒得 1 分；争夺时不给分。圈的颜色就是当前归属方的队伍色。

**但领先不等于赢**：击杀 = 6 分；打死**当前领先方**额外拿 `min(分差×0.25, 30)` 的悬赏
（领先方脚下有金环标记）；回合最后 25% 时间内击杀分 ×1.5。
**打死占点方会把点直接打回中立**，还给击杀方 25% 抢点进度。
落后者一次团灭 3 台领先方即可反超 40 分。

**地图是随机生成的**：`seed=0` 每场随机、`maze_per_round` 每回合换图，实际种子写进结果。
**阵亡不退出**：越靠后复活越快（8 s → 2 s）；一旦有队伍完全占领夺点进入追分阶段，全员秒复活。

**打平怎么办**：自动进加时，每队只出 **0 号位那 1 台**，先见血或先占点者胜；
30 s 内没结果就依次比**伤害 → 剩余血量**；前两名还并列就**双双淘汰、顺延给下一名**（反僵持）。
设计依据、算例与调参见 [比赛入口 §3.0.1–3.0.3](docs/match-entry.md)。

![objective](docs/screenshot-objective.png)
`rules.rounds` 控制回合数（>1 为系列赛，每回合重新部署、夺点归零）。
排序口径：**回合胜场 ↓ → 总得分 ↓ → 击杀 ↓ → 伤害 ↓ → 存活 ↓**，全平才算平局。战果全部来自裁判广播
（`unit_hit` / `unit_destroyed` / `rule_violation`），运行器不读坦克内部状态。
被拒绝部署的单位会逐槽打印原因（`SpawnSlot.last_error`），可用退出码接入 CI。

**给写坦克的人/模型看的是 [比赛入口](docs/match-entry.md)**：观测与动作协议、参数约束、
比分字段、拒绝原因对照表、公平红线。合作目录约定见 [teams/README.md](teams/README.md)。

## 坦克骨架（不是坦克实现）

仓库**仍然不含任何成品坦克**。`tank/` 提供的是四队共用的骨架，把"可调的地方"明确切成两条互不干扰的算法缝：

| 缝 | 位置 | 可调内容 |
|---|---|---|
| 模型构建 | `tank/build/tank_model_builder.gd` + `tank/spec/tank_layout.gd` | 车体怎么由盒子拼出来（尺寸/炮塔/履带/披挂/命中盒） |

| 骨架默认装配（两个不同 spec） |
|---|
| ![tank skeleton](docs/screenshot-tank-skeleton.png) |
| 作战逻辑 | `tank/control/tank_agent.gd` 的 `_decide(obs)` | 看到什么、想干什么（感知→决策→动作） |

公共信封：**观测是定长向量**（`24 + 射线数`，含夺点），**动作是四元组**（`throttle/steer/turret/fire`）。
所以换模型不影响打法，换打法不影响模型。

公平契约 `TankLimits`（四队共用同一份数字）：

| 规则 | 内容 |
|---|---|
| R1 | 每维分数 10–50（不许摆烂，也没有无限强项） |
| R2 | 三维之和 ≤ 115（拉满一维必须砍另外两维） |
| R3 交换律 | 某维 > 42 时，另外两维均值必须 ≤ 30（禁止六边形战士） |
| R4 硬上限 | 速度 ≤ 14 m/s、炮塔 ≤ 60°/s、口径 30–122、质量 20–70 t、感知 20–80 m |
| R5 包围盒 | 2.4–3.6 × 1.8–2.6 × 1.2–1.8，车底贴地 |

默认车 ≈ 火力 27.8 / 机动 33.2 / 防护 36.0 = 97 分，是合规基线。
`TankLimits.audit()` 另给组织者一份"同 role 中位数比值带"体检（`<0.65` / `>1.55`，样本 <4 不判）。

公平不是靠自觉：`CombatDirector.register_unit()` 会向单位要参数快照并按上面的契约强制校验，
非法参数**直接拒绝部署**——`sensor_range` 这类不进裁判结算的字段尤其需要这道闸。

强化学习已留好位置：`tank/rl/tank_env.gd` 提供 gym 语义的 `reset()/step()`，
`tank_agent_adapter.gd` 同时提供 godot-rl 与 ml-agents 的方法名，**不把任何插件变成依赖**。

详见 **[坦克参数骨架](docs/tank-skeleton.md)**、**[强化学习桥接](docs/rl-bridge.md)**，
以及逐条登记出处的 **[参考来源](docs/references.md)**。

## 自检

```bash
bash tools/launch.sh test        # 四套断言
bash tools/ci.sh                 # CI 一键：断言 + 清单确定性 + 提交自查 + 冒烟对局（约 7 s）
```

先 `--import` 注册 `class_name`，再 headless 跑三套断言，最后校验 `0 failed` 且无 `SCRIPT ERROR`，退出码 0/1。

覆盖内容（竞技场 132 + 对抗规则 57 + 坦克骨架 184 + 比赛层 145 = 518 项）：配置规范化与契约、网格边界、四重对称（含 plaza/base_size 变体）、连通性、确定性、120 个种子的死胡同占比、12 个出生点、碰撞体位置与墙格一致、主场景装配与槽位命名稳定、注入通道端到端、部署校验（超长/超宽/离地/层错/误占层1/退化包围盒/奇异缩放/网格超限/disabled 形状/离树/5 种形状）、2000 节点性能、相机取景、重复生成无泄漏、`arena/` 解耦断言、**交付入口（参数解析 / 清单 JSON 往返 / 覆盖与规范化 / 同 seed 同图）**、**公平契约（预算/交换律/硬上限/审计带）、裁判侧强制校验（超远感知/超速/超预算/出生槽端到端）、模型装配与部位声明、感知与运动、gym 五元组与三套框架命名、友军伤害与攻击者归属、比赛配置/槽位映射/部署自查/计分/排名/平局、夺点（占领/争夺/回落/易主）与回合重开、击杀分/悬赏/末段加权与悬赏标记、击杀打断占领、平局加时（单挑口径 / 伤害→血量→并列淘汰）**。

脚手架本身有两道防假绿闸：每套测试结束打印 `SUITE_DONE`（缺它 = 进程被掐断），
以及"汇总项数 == 实际 PASS/FAIL 行数"（抓"汇总先打印、断言后跑"的协程漏 await）。

## 目录

```
arena/maze/     maze_config.gd  maze_grid.gd  maze_generator.gd  maze_builder.gd
arena/scene/    main.tscn  main.gd（装配与热重生成）
arena/camera/   camera_rig.gd（斜俯视相机）
arena/dev/      probe_walker.gd  grid_overlay.gd（仅人类调试）
arena/slots/    spawn_slot.gd  deployment_validator.gd（外部单位接入与校验）
tank/spec/      tank_spec.gd  tank_layout.gd  tank_limits.gd（参数与公平契约）
tank/build/     tank_model_builder.gd（模型构建缝）
tank/control/   tank_agent.gd  tank_sensors.gd  tank_mover.gd  tank_control.gd（作战逻辑缝）
tank/rl/        tank_env.gd  tank_agent_adapter.gd（gym / godot-rl / ml-agents）
match/          match_config.gd  match_runner.gd（比赛配置、装配、计时、记分）
teams/          _template/（模板）example/（可跑示例）<队名>/（各队提交物）
archive/        submissions/<队>/（到达快照，只增不改）
examples/rl/    evaluate.py（多种子批量评测，无需 socket / SB3）
tools/fixtures/ garrison.gd（占点演示夹具）dumb_driver.gd  capture_demo.json
tools/          tests.gd  combat_tests.gd  tank_tests.gd  match_tests.gd  arena_cli.gd  match_cli.gd  launch.sh  run_tests.sh
                standings.gd（汇总排名）tournament.sh（组织方测评）team_check.sh  training_setup.sh
docs/           ai-briefing.md  api-surface.md  match-entry.md  tank-skeleton.md  rl-bridge.md  workflow.md
docs/prompts/   alpha.md  bravo.md  charlie.md  delta.md（四份可直接下发的任务书）
                arena-entry-spec.md  arena-launch.md  references.md  CHANGELOG.md
```

## 碰撞层

| Godot 层号 / bit 值 | 用途 |
|---|---|
| 1 / 1 | 场地（墙、地面），仅场地占用；外部误占会被校验器拒绝 |
| 2 / 2 | 部队单位（外部实现） |
| 3 / 4 | 弹药（预留） |
| 4 / 8 | 拾取物（预留） |
| 8 / 128 | 场地调试角色 |

## 给四支队伍

**先读 [接入规范](docs/arena-entry-spec.md)**。要点：长 2.4–3.6、宽 1.8–2.6、高 1.2–1.8，根节点 `CharacterBody3D`，原点贴地，`+Z` 车头，碰撞层 2 / 掩码 1|2。

接入方式：在 `arena/scene/main.tscn` 根节点 `ArenaMain` 的 **`slot_scenes`（12 个 PackedScene）** 里按 `team0-0…team3-2` 的顺序放入你的 `.tscn`，不改任何场地代码。场地加载/重生成时自动校验并打印 `arena units: deployed=N rejected=M`。

场地与单位之间**只**通过碰撞层与真实碰撞几何交互。场地不提供地图数据、寻路或拓扑查询——这正是要求各单位具备独立感知分析能力的原因。

## 文档地图

| 你在做什么 | 读哪份 |
|---|---|
| 要给 AI 派任务 / 自己写坦克 | [任务书 ai-briefing](docs/ai-briefing.md)，每队专属版在 [docs/prompts/](docs/prompts/README.md) |
| 查函数名与字段名 | [可调 API 面 api-surface](docs/api-surface.md) |
| 搞清规则、观测、比分、加时 | [比赛入口 match-entry](docs/match-entry.md) |
| 调参数、看公平预算 | [坦克参数骨架 tank-skeleton](docs/tank-skeleton.md) |
| 做训练 / 接 SB3 | [强化学习桥接 rl-bridge](docs/rl-bridge.md) |
| 分清「谁在哪台机器做什么」 | [三阶段工作流 workflow](docs/workflow.md) |
| 目录怎么排、分支怎么用 | [目录与分支 layout](docs/layout.md) |
| 摆场景、改地图、跑清单 | [接入规范](docs/arena-entry-spec.md) / [交付入口](docs/arena-launch.md) |
| 这版改了什么 / 底线在哪 | [CHANGELOG](docs/CHANGELOG.md) / [参考来源](docs/references.md) |

## 已知限制

- 没有任何成品坦克（骨架在 `tank/`，四队自己写算法）、没有回合与计分逻辑。
- `tank/` 里的装甲/穿深/`damage` 字段**尚未接线**：伤害只认裁判的武器表，见 [骨架文档 §4](docs/tank-skeleton.md)。
- 出生槽默认为空；接入方通过 `ArenaMain.slot_scenes` 注入。
- 美术是"军事废土"取向；想更干净就把 `arena_materials.gd` 里的 `albedo_color` 提亮、`fog_density` 降到 0，想更旧就把沥青换成 gravel、墙脚加锈迹材质。
- 场地只支持正方形地图（非方形会被归一）；`base_size` 强制奇数、`plaza_size` 自动对齐奇偶，否则四重对称会被破坏。
- 网格叠层与调试角色仅为人类观察服务。
