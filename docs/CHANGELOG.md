# 变更与存档

## v0.2.11 — 2026-12-04（R4 追加诊断：策略退化而非权重失效）

只加诊断记录，不动代码与规则。

- 用训练同款频率（bridge `repeat=4`）跑 ALPHA 策略 20 s：**撞墙后锁死**，
  `thr=+0.57 steer=+0.08 fire=+0.66` 恒定、0 伤害、0 占点 → 不是实战 60 Hz 频率的问题。
- 四份权重在随机观测下输出标准差 0.40–0.77 → **不是常量网络，也不是权重没读到**。
- 根因：`tank_env.gd` 的奖励里**没有"接近夺点"的过程信号**（只有命中/击杀/抢点/持有/步惩罚），
  在迷宫里"往前开 + 按住开火"是稳定局部最优，PPO 就学了这个。
- R5 最小改动：加距离塑形（`+k·Δ距离`，k=0.01–0.05）+ 小图课程 + `policy_probe` 验收；
  **不要**加大网络或加步数（信号不对，收敛到同一个局部最优）。
- 详见 `docs/decisions/2026-12-04-r4-training-round.md` §9。

## v0.2.10 — 2026-12-04（R4 训练轮核查）

规则与队伍代码都不动，只记录核查结论。

- **R4 交付**：四队各训 40 万步（带对手 / 官方 25×25 / Godot 4.7.2），
  分支头 `alpha 8c0ad79` / `bravo bb1a957` / `charlie d35e38e` / `delta d0e203b`，门禁全 6/6。
- **单变量**（seeds 1-5）：ALPHA 91.6、BRAVO 3.7、DELTA 52.3 都与基准**逐字段一致**（权重未启用）；
  **CHARLIE 65.3 → 42.6**（把混入从 0 开到 0.1）→ 打回。
- **加试**（组织方探针）：ALPHA `policy_weight=0.2` 五个种子均分 **10.9**（54.3 / 0 / 0 / 0 / 0）；
  BRAVO `w=0.2` 单种子 26.8（样本不足）；DELTA `w=0.2` 未跑（主机长时间挂起）。
- **结论**：40 万步 PPO 仍未产出可用策略，"网络一开就废"与 R1/R2 同因；
  详见 `docs/decisions/2026-12-04-r4-training-round.md`。
- **四队同场**（交付态，seeds 1-5）：ALPHA 99.5（3/5 胜）> CHARLIE 37.5（1 胜）> BRAVO 16.8（1 胜）> DELTA 27.4。
- `docs/decisions/open-questions.md` 同步：R4 标完成，新增 R5 第一件事（离线策略体检）。

## v0.2.9 — 2026-12-03（未决事项上账）

只加文档，不动规则与队伍代码。

- **新增** `docs/decisions/open-questions.md`：把"还没验证的东西"集中挂起来——
  四队 `policy_weight` 全为 0（比赛实为四套手写算法对撞）、每队的 R4 目标与验收口径、
  规则层面待决的四条（感知是否计费 / MG 一家独大 / `policy_weight≤0.35` 是否入规 / 参数可比性）、
  组织方待办与已知小瑕疵。
- `docs/train-handoff.md` 版本基准同步为 v0.2.9，并指向上述文档。

## v0.2.8 — 2026-12-03（R3：CHARLIE 解禁，四队齐）

规则数值不变。

- **R3 复核**：CHARLIE `d63cb62`（parent `e6b6d6f`）只改一行——`policy_weight` 默认 `0.20 → 0.0`。
  三点 diff 只在 `teams/charlie/`，`team_check` 6/6。
  单变量 seeds 1-5：**65.3 / 503 伤害 / 22 杀 / violations 0**，且与基准 **5/5 逐字段一致**
  （74.6 / 65.3 / 68.1 / 0.0 / 118.6 全部相同）。判定：解禁。
- **四队可上场**：ALPHA `12ffc3b` / BRAVO `2b03473` / CHARLIE `d63cb62` / DELTA `aab491d`。
- **四队同场**（seeds 1-5）：ALPHA 93.7（4/5 胜）→ CHARLIE 48.6（1 胜）→ DELTA 52.3 → BRAVO 10.3；
  排名先比胜场再比均分。`violations` 全 0，同 seed 复现校验一致。
- 仍未解决的核心问题：**四队 `policy_weight` 都是 0，没有一支真正在用训练出来的网络**。
  下一轮（R4）的门槛不是"回到基准"，而是"开小比例混入后超过自己的基准"，见 `docs/train-handoff.md`。

## v0.2.7 — 2026-12-03（清理收尾）

规则、队伍代码、判定结论都不变。

- **修**：`tools/clean_workspace.sh --apply` 在 `participant/` 已删除后仍去 `shasum` 那些路径，
  刷一屏 `No such file`；加一行存在性判断。
- **清理**（本机）：删掉 3 个无效 `results/`（两次中断 + 一次 45 s 缩短口径）、`examples/rl/__pycache__`、
  仓库内空目录 `.claude/`、`/tmp` 下的三个验证克隆（约 200 MB）与测试残留；`git gc` 重打包。
  保留 `results/` 里 3 个有效记录（v0.2.4 ×2、v0.2.5 ×1）与 `.godot` 导入缓存（下次开赛省 1.5–5 分钟）。

## v0.2.6 — 2026-12-03（R2 全场判定 + 工作区清理 + 导出 bug）

规则数值不变。

- **R2 判定**（`docs/decisions/2026-12-03-r2-field.md`，单变量 seeds 1-5）：
  ALPHA `12ffc3b` 91.6（逐字段等于基准）→ 解禁；BRAVO `2b03473` 3.7 → 解禁；
  CHARLIE `e6b6d6f` 65.3 → **48.6** → 打回（`policy_weight=0.20` 把旧权重混进转向，
  改回 0 立刻回到 65.3）；DELTA `aab491d` 0.0 → **52.3** → 解禁（唯一真实提升）。
- **四队同场**（全部 R2，seeds 1-5）：ALPHA 109.4（5/5 胜）> CHARLIE 45.2 > DELTA 19.2 > BRAVO 5.6。
- **清理**：仓库外的游离工作区 `/Users/komorebi/projects/delta-wt`（DELTA R2，含未提交改动）与
  仓库内 `.claude/worktrees/alpha-r2-verify`（ALPHA R2，含未提交改动）都已提交、重放到各自
  `team/<id>` 分支后删除；组织方 `/tmp` 隔离工作树与本地临时分支一并清掉，
  `git worktree list` 现在只剩主工作区。
- **修**：`examples/rl/train_ppo.py --export` 把内存 model 对象传给 `export_policy.from_sb3()`
  （该函数收的是 `.zip` 路径，内部 `PPO.load`），一直会炸；ALPHA 为此自己写了导出脚本。
  现改为用 `--out` 的 zip，没有 `--out` 时临时落盘再删。
- **证据**：R2 分支头打 tag `r2/alpha` `r2/bravo` `r2/charlie` `r2/delta`。

## v0.2.5 — 2026-12-02（R2 复核：BRAVO 解禁）

规则数值不变。只做复核、记录与一处工具误杀修复。

- **R2 复核**：`origin/team/bravo @ 2b03473` **解禁，进比赛名单**。
  它把「有 policy.json 就整辆车交给网络」的分支删掉了，改为 `policy_weight` 混入（默认 0，上限 0.35）。
  官方口径 seeds 1-5：均分 **3.7**（= 基准），`violations` 0，且五场 `teams/events` 与基准**逐字段一致**——
  证明 `policy_weight=0` 时混入分支确实不执行。状态标注「基准等价 / 权重未启用」，
  40 万步带对手重训并打开权重后需再复核一次。
  详见 `docs/decisions/2026-12-02-r2-bravo.md`。
- **其余三队**：`alpha/charlie/delta` 仍停在 R1 提交（均分 0.0），维持打回。
- **修**：`tools/tournament.sh` 的祖先检查从硬失败改为警告。此前分支只要不是从**当前**基准 tag
  拉出来的就判负，会把「从上一版下发点分支、只差文档/工具提交」的队伍误杀；
  三点 diff 用的是共同祖先，归因仍然正确，越界改由三点 diff 判负。

## v0.2.4 — 2026-12-02（训练桥接线修复 + R1 判定）

规则数值不变（仍与 v0.2.1 一致），只修训练环境与比赛环境的不一致，并记录第一轮训练判定。

- **修**：`tools/rl_bridge.gd` 出生位默认从 `team*3` 改为 `team`。`team*3` 是"一队三车"的槽位约定，
  而 `teams/final.json` 是**一车/队**：BRAVO/CHARLIE/DELTA 之前是在自己比赛里永远站不到的位置上训练。
  新增 `--spawn=` 显式覆盖。
- **新**：`--opponent_scene=res://teams/<id>/tank.tscn` 把一支真车（带它自己的 AI）放到对角 slot 当对手；
  每回合 `reset` 会把它摆回出生点并满血重新登记（否则换图后会卡在墙里）。
  `godot_env.py` / `train_ppo.py` 同步暴露 `team / spawn / size / opponent_scene` 四个参数。
- **判定**：`docs/decisions/2026-12-02-r1-training-verdict.md` —— 四队 R1 训练提交**全部打回**：
  ALPHA 91.6→0、CHARLIE 65.3→0、BRAVO 3.7→0、DELTA 0→0（官方 25×25，seeds 1-5，单变量对照）。
  合规无问题（6/6 门禁全绿），问题在"删掉门控键后 policy 独占且输出近似常量"。
- **证据**：R1 分支头保留 tag `r1/alpha` `r1/bravo` `r1/charlie` `r1/delta`。

## v0.2.3 — 2026-12-02（训练环境修复）

规则数值与 v0.2.1/v0.2.2 完全一致，只修共用训练环境的 bug。

- **修**：`examples/rl/godot_env.py` 把 Godot 侧 `info["episode"]`（int）改名为
  `info["episode_index"]`。此前 SB3 的 `Monitor` 会把它当成回合统计（需要 dict）而崩溃；
  DELTA 队因此自建 `teams/delta/train.py` 绕行。
- 顺带记录：四面镜像/多队训练不受影响；`tank/rl/tank_env.gd` 未改（仍是 `episode`，只在 Python 侧改名）。

## v0.2.2 — 2026-12-01（三阶段工作流）

把「写码 / 训练 / 测评」按**机器**切开，并给每个阶段一个可执行的出口检查。
规则数值与 v0.2.1 **完全一致**，所以两个 tag 的成绩可比。

- **阶段 A 门禁** `tools/team_check.sh <id>`：文件 / 本队配置 / 四队同场（只看本队槽位）/
  权重加载 / diff 范围 / 15 s 冒烟，六项逐条打印
- **阶段 C 门禁** `tools/training_setup.sh`：Godot 与 Python 版本、依赖缺失、磁盘；
  `--install` 建 `.venv-train` 装 SB3 + gymnasium（不污染系统 Python）
- **阶段 D 测评** `tools/tournament.sh --seeds=1-20`：拉 `team/*` → 三点 diff 范围审计 →
  `/tmp` 隔离工作树（复用导入缓存，省约 5 分钟）→ 逐种子开打 → **复现校验**（同 seed 两次逐字段一致）
  → 排名 + `provenance.json` 溯源
- **范围审计的两个前置**：`team/<id>` 必须基于基准 tag（祖先检查，否则三点 diff 会把基准改动算到队伍头上）；
  `--no-fetch` 支持离线测评（直接用已有的 `origin/team/*`）
- **汇总** `tools/standings.gd`：零外部依赖（不需要 Python / jq）的排名表，出 md + csv；
  `--compare` 做跨机逐字段复现校验
- **文档** `docs/workflow.md`：三台机器的分工、"绝不该做什么"、错位代价表
- **任务书** 四份同步为 A/B/C 三阶段 + **两次推送**（代码一次、权重一次）

## v0.2.1 — 2026-12-01（可训练版）

- **复活**：`RespawnRule.delay(死亡时刻) -> 复活时长`，越靠后越快（8 s → 2 s）；
  有队伍完全占领夺点后进入追分阶段，按 `respawn_instant_mode`（默认 `all`）秒复活
- **随机地图**：`seed=0` 每场随机、`rules.maze_per_round` 每回合换图；实际种子写进结果
- **训练桥**：`tools/rl_bridge.tscn`（TCP + 行分隔 JSON）+ `examples/rl/godot_env.py`（纯标准库）
  实测 461 决策/秒、1842 物理帧/秒（约 30× 实时）
- **训练脚本**：`train_ppo.py`（SB3）、`export_policy.py`（权重 → JSON）
- **推理**：`tank/rl/mlp_policy.gd`（纯 GDScript 前向传播）+ `tools/launch.sh policy` 校验
- 断言 518 项

## v0.2.0 — 2026-12-01（本轮收尾整合）

这一版把"能打"补齐：交付入口、坦克骨架、RL 接口、比赛层、夺点与反杀。

### 新增

- **交付入口**：`tools/launch.sh`（gui / headless / check / match / test）+ `tools/arena_cli.tscn` 机器可读清单
- **坦克骨架** `tank/`：`TankSpec`（参数）/ `TankLayout`（盒子布局）/ `TankModelBuilder`（装配）/
  `TankAgent`（决策缝）/ `TankSensors`（感知）/ `TankMover`（运动）/ `TankControl`（动作协议）
- **公平契约** `TankLimits`：三维预算 + 交换律 + 硬上限 + 中位数审计；由**裁判在登记时强制**
- **RL 接口**：`TankEnv`（gym 五元组）+ `TankAgentAdapter`（godot-rl / ml-agents 同名方法）
- **比赛层** `match/`：`MatchConfig`（JSON）/ `MatchRunner`（装配、计时、记分）/ `tools/match_cli`
- **夺点**：`CapturePoint`（占领/争夺/回落/易主）+ 可视化光圈与灯柱
- **反杀机制**：击杀 6 分、领先悬赏 `min(分差×0.25, 30)`、末段 ×1.5、**击杀打断占领**
- **平局加时**：每队 1 台单挑 → 见血 / 占点 / 伤害 / 血量 / **并列淘汰顺延**
- **脚手架**：`tools/new_team.sh <队名>` 一键生成队伍工程
- **批量评测**：`examples/rl/evaluate.py`（多种子，无需 socket / SB3）
- **CI**：`tools/ci.sh`（断言 + 清单确定性 + 提交自查 + 夺点端到端 + 冒烟对局）

### 修复

- 规则字段 `friendly_fire` 从不读取（现在真的生效，且照扣冷却）
- `--strict` 在"零单位"时假绿；未知参数被静默忽略（现在警告 / strict 下失败）
- 同场景多个场地时单位登记到别人的裁判（改为沿父链找自己的 `ArenaMain`）
- `rules.capture_sec` 解析了没接线
- RL 结束后再 `step` 会把"截断"报成 `terminated`
- 测试脚手架"汇总先打印、断言后跑"的假绿（`SUITE_DONE` + 断言数自洽）

### 已知边界（下一版）

- 装甲厚度/穿深/`damage` 字段未接线：伤害仍只认裁判武器表
- 枪管不可命中（加碰撞体会随炮塔转向改变部署包围盒）
- 无回合间复活、无多据点、无音效与 UI
- Python ↔ Godot 的 socket 通道只定义了协议，**故意不交付**未验证的驱动；
  批量评测走 `evaluate.py`

### 验证

```
竞技场 132 + 对抗规则 57 + 坦克骨架 175 + 比赛层 126 = 490 项断言，0 failed
bash tools/ci.sh 六步全绿（约 7 s）
```

---

## v0.1.0 — 上一轮

迷宫场地（四重对称生成、CC0 材质、相机、部署校验）+ 对抗规则层（裁判、部位伤害、入射角、场地硬限制）。
