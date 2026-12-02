# 判定：第一轮训练提交（R1）——四队全部打回

- 判定时间：2026-12-02
- 被判定对象：`origin/team/{alpha,bravo,charlie,delta}` 的 `头`（各一条 `训练权重 20 万步` 提交）
- 判定人：组织方（本仓库维护方）
- 口径：`teams/final.json`（25×25、braid 0.3、90 s × 3 回合、1 车/队）＋ `seeds 1-5`
- 结论：**ALPHA / BRAVO / CHARLIE / DELTA 四队全部打回**，拒绝并入比赛名单

## 1. 判定表

| 队 | 提交后均分 | 提交前均分 | 伤害/场 | 击杀 | 0 分局数 | 判定 |
|---|---|---|---|---|---|---|
| ALPHA | **0.0** | 91.6 | 0 | 0 | 5/5 | 打回（完全回归） |
| BRAVO | **0.0** | 3.7 | 0 | 0 | 5/5 | 打回（回归） |
| CHARLIE | **0.0** | 65.3 | 0 | 0 | 5/5 | 打回（完全回归） |
| DELTA | **0.0** | 0.0 | 3 | 0 | 5/5 | 打回（无改善，仍 0 分） |

口径：官方四队同场，`tools/tournament.sh` 同款仿真；"提交前"= 基准 tag `train-20261202` 的原文件，
"提交后"= 只把该队 `teams/<id>/` 换成远端分支版本，其余三队保持基准（单变量对照，每队 5 个种子）。

## 2. 证据

### 2.1 单变量对照（组织方复跑，A/B swing）

| 变体 | 该队均分 | 伤害/场 | 击杀 | 0 分种子 |
|---|---|---|---|---|
| 基准 ALPHA | 91.6 | 454 | 11 | 0/5 |
| 基准 BRAVO | 3.7 | 86 | 1 | 4/5 |
| 基准 CHARLIE | 65.3 | 503 | 22 | 1/5 |
| 基准 DELTA | 0.0 | 0 | 0 | 5/5 |
| **R1 ALPHA** | **0.0** | **0** | **0** | **5/5** |
| **R1 BRAVO** | **0.0** | **0** | **0** | **5/5** |
| **R1 CHARLIE** | **0.0** | **0** | **0** | **5/5** |
| **R1 DELTA** | **0.0** | **3** | **0** | **5/5** |

### 2.2 各队自评 `eval.json`（不是官方口径，仅作旁证）

各队 `match.json` 是 1 车打 3 台模板桩（21×21、60 s、1 回合），与官方 25×25 不可比，但能看出"车是否还动"：

| 队 | 20 种子自评 | 说明 |
|---|---|---|
| ALPHA | 0 分 / 0 伤害 / 0 击杀 | 60 回合里一次点都没占到 |
| BRAVO | 0 分 / 5.8 伤害（合计） | 等于不动 |
| CHARLIE | 0 分 / 0 伤害 / 0 击杀 | 同上；训练前同口径是 95% 胜率 |
| DELTA | 36 分 / 664 伤害 / 5 击杀 | 唯一还在动的一队（启发式没拆） |

### 2.3 合规性（不是打回原因）

四队 `tools/team_check.sh <id>` 均 **6/6 通过**：只改了自己目录、本队配置合法、四队同场只占自己槽位、
权重可加载、diff 范围干净、15 s 冒烟无崩溃。全部对局 `violations = 0`。
**打回纯粹是成绩问题，不是作弊或越界。**

## 3. 根因（两层，第二层是组织方的错）

### 3.1 队伍侧：把可用战术换成了"常量网络"

ALPHA / BRAVO / CHARLIE 在删掉占位门控键后，`_decide()` 变成**只走 policy 并直接 return**：

- `alpha/tank.gd`：`if _use_policy: return 动作来自 _policy.forward(...)`
- `bravo/tank.gd`：`if _policy.ready and not _policy_placeholder: return _guard(obs, _policy.act(...))`
- `charlie/tank.gd`：`if _use_trained_policy and _policy.ready: return _policy_decide(obs)`

导出权重在典型观测上的输出接近常量（throttle≈0、fire<0），于是坦克既不推进也不开火。
启发式（射线建图 + A* / 最长缝 / 里程计记忆）被整段旁路，没有回退路径。

DELTA 保留了启发式、只把 policy 以 `policy_weight=0.35` 混进转向，所以没有回归——但它 25×25 从来是 0 分，
这次也没有改善。

### 3.2 组织侧：训练桥的两个接线错误（已在 v0.2.4 修）

1. **出生位错位**：`tools/rl_bridge.gd` 用 `_team * 3` 当出生 slot（那是"一队三车"的槽位约定），
   而 `teams/final.json` 是**一车/队** → BRAVO/CHARLIE/DELTA 的训练出生点是它们比赛里永远站不到的位置。
2. **没有对手**：`_env.configure(..., null)` → 训练局里没有敌车，`reward_kill / reward_damage_scale`
   永远拿不到，只剩"占点 + 步惩罚"，学到的是"少动、别死"。

v0.2.4 修法：`--spawn` 默认 = `--team`（与比赛同 slot）；新增 `--opponent_scene=res://teams/<某队>/tank.tscn`
把一支真车放到对角 slot 当对手（带它自己的 AI）；`train_ppo.py` 增加 `--team/--spawn/--size/--opponent-scene`。
校验：桥日志出现 `RL_BRIDGE_OPPONENT ... ok=true`，对手会自己占点（`objective_owner` 变 3）。

## 4. 返工门槛（下一轮 R2 的验收口径）

一条命令出结论，四队通用：

```bash
bash tools/tournament.sh --source=worktree --seeds=1-5
```

要求（同时满足）：

1. **自己那一行的均分 ≥ 基准**：ALPHA ≥ 91.6、BRAVO ≥ 3.7、CHARLIE ≥ 65.3、DELTA > 0（且伤害/场 > 50）。
2. `violations = 0`，`team_check.sh <id>` 6/6。
3. 允许继续用 policy，但**启发式必须留着做主控**且能一键关掉（`policy_weight = 0` 时行为回到 R1 之前）；
   policy 只允许"混入"，不允许"独占 return"。
4. `eval.json` 用官方 `teams/final.json` 口径跑（25×25），便于横向比较。

## 5. 归档

R1 的四条分支头保留为证据，打 tag `r1/alpha`、`r1/bravo`、`r1/charlie`、`r1/delta`；
本判定文档在 `main` 上，R1 的 `policy.json` / `ppo.zip` / `eval.json` 不进主线，主线仍是可用的基准版本。
