# 训练交接（同一台机器，依次训完四队）

> 交接方式：把这个仓库**某个提交**（哈希）拿到 4060 上，按下面顺序跑完，把权重提交回来。

---

## 现状（2026-12-03 R3 之后）：四队都可上场，**但权重都还没启用**

| 队 | R2 分支头 | 官方均分（seeds 1-5） | 状态 | 下一步 |
|---|---|---|---|---|
| ALPHA | `12ffc3b` | 91.6（与基准逐字段一致） | 解禁 | 训 40 万步 → `policy_weight` 试 0.1–0.2 |
| BRAVO | `2b03473` | 3.7（与基准逐字段一致） | 解禁 | 训 40 万步 → 试 0.2 |
| CHARLIE | `d63cb62` | 65.3（与基准逐字段一致） | 解禁（R3 修好） | 训 41 维 → 先 0，再试 0.1/0.2 |
| DELTA | `aab491d` | **52.3（基准 0.0）** | 解禁 | 唯一真实提升；权重仍未启用 |

四队 `policy_weight` 目前都是 0 或近似 0 —— **没有一支真正在用训练出来的网络**。
所以这次交接的目标很明确：把 40 万步训出来，打开小比例混入，用官方口径证明 ≥ 自己的基准。

四队同场（全部 R2/R3，seeds 1-5）：ALPHA 93.7 均分（4/5 胜）> CHARLIE 48.6（1 胜）> DELTA 52.3 > BRAVO 10.3。

每队的 R4 目标、验收口径、规则层面的待决项都挂在 `docs/decisions/open-questions.md`。
排名口径是"先胜场后均分"，所以 CHARLIE 均分低于 DELTA 但排在前面（它赢过一场）。

---

## R1 判定（2026-12-02）：全部打回（历史，仍值得读）

第一轮"20 万步 + 删门控键"让 ALPHA/CHARLIE 从 91.6/65.3 掉到 **0**，BRAVO 3.7→0，DELTA 仍是 0。
原因两条：① 删键后 policy 独占 `_decide()`，网络输出近似常量，车不动；② 训练桥出生位用 `team*3`
（比赛是一车/队，应为 `team`），且没有对手 → 战斗奖励永远拿不到。
第 ② 条已在 **v0.2.4** 修好（`--spawn` 默认 = `--team`，新增 `--opponent_scene`）。
判定与证据见 `docs/decisions/2026-12-02-r1-training-verdict.md`。

**这一版的三条硬要求**：启发式必须留着做主控（`policy_weight=0` 要能回到训练前行为）、
训练必须带对手、自评必须用官方 25×25 口径且不低于基准分。

---

## 0. 取到这一版

```bash
git clone https://github.com/Komorebi-GZM/maze-arena.git
cd maze-arena
git checkout <交接哈希>
```

确认版本：`git describe --tags --abbrev=0` 应为 `v0.2.9`（四队也有各自的分支头，见下）。

## 1. 一次性的环境准备（只做一次）

```bash
bash tools/training_setup.sh --check      # 逐项告诉你缺什么
bash tools/training_setup.sh --install    # 建 .venv-train，装 SB3 + gymnasium（约 2 GB）
.venv-train/bin/python examples/rl/godot_env.py 200   # 桥连通 + 吞吐（参考 461 决策/秒）
```

## 2. 依次训四队（顺序无所谓，每队独立）

命令只有队名不同：

```bash
.venv-train/bin/python examples/rl/train_ppo.py --team=<i> --size=25 \
        --opponent-scene=res://teams/<另一个队>/tank.tscn \
        --steps 300000 --out teams/<id>/ppo.zip --export teams/<id>/policy.json
```

- `--team=<i>`：0..3，决定出生 slot（**默认就是同号 slot，与比赛一致**，不要再手算 `team*3`）
- `--size=25`：训练图设成官方边长
- `--opponent-scene=...`：把一支真车放到对角 slot 当对手（带它自己的 AI）。
  纯单机无对手时 `reward_kill/reward_damage_scale` 永远拿不到，R1 就是这么训崩的。

单队 30 万步约 20–40 分钟，四队合计 2–3 小时（瓶颈是 Godot 单进程仿真，不是 GPU）。

## 3. 训完之后：**不要把启发式删掉**

R1 的教训：删掉门控键让 policy 独占 `_decide()` 之后，一个输出近似常量的网络直接把队伍从
91.6/65.3 打到 0。正确做法是**启发式做主控、policy 混入**，并且 `policy_weight = 0` 时必须回到训练前行为。

| 队 | 允许改的地方 | 观测 |
|---|---|---|
| alpha | 门控键可留可删，但 `_decide()` 必须保留启发式分支，新增 `policy_weight`（≤0.35）混入 | 33 → 4 |
| bravo | 同上（`_guarded` 里已有 `_guard()` 结构，可复用） | 33 → 4 |
| charlie | 同上（已有 33/41 降采样分支） | 41 → 4（也吃 33） |
| delta | `policy_weight` 已是 0.35 的混入写法，**照这个模式**，但 0.35 仍测不出效果，需重训 | 33 → 4 |

`charlie` 若想训 41 维：默认 `train_ppo.py` 走 9 射线（33 维），而它的 `tank.gd` 已兼容；
要训 17 射线（41 维）需自建入口给 `rl_bridge` 传 `--spec=teams/charlie/spec.tres`。

## 4. 每队训完的校验（四条，缺一不可）

```bash
bash tools/launch.sh policy --policy=teams/<id>/policy.json   # 权重能被 Godot 加载
bash tools/team_check.sh <id>                                  # 六项门禁（合规）

# 官方口径自评：25×25、90 s × 3 回合、四队同场，跑 5 个种子
bash tools/tournament.sh --source=worktree --seeds=1-5

# 想留档再跑一次黑盒自评（1 车打 3 桩，仅作旁证，不是验收口径）
python3 examples/rl/evaluate.py --config teams/<id>/match.json --seeds 1-20 --out teams/<id>/eval.json
```

**验收线（不满足就别推）**：`--source=worktree` 里自己那一行的均分不低于基准 ——
ALPHA ≥ 91.6、BRAVO ≥ 3.7、CHARLIE ≥ 65.3、DELTA > 0（伤害/场 > 50）。

`team_check.sh` 第 6 项会检查"是否只改了 `teams/<id>/`"——训练只该动
`teams/<id>/policy.json`、`ppo.zip`、`eval.json`，不要碰其他目录。

## 5. 交回

两种都行：

```bash
# A) 推回自己的分支（推荐）
git add teams/<id> && git commit -m "<id>: 训练权重 20 万步" && git push origin HEAD:team/<id>

# B) 只把四个 policy.json（+ ppo.zip）发回
```

## 6. 常见失败

| 现象 | 原因 / 处理 |
|---|---|
| `ModuleNotFoundError: stable_baselines3` | 用了系统 Python；改用 `.venv-train/bin/python` |
| 训练不涨、`ep_rew_mean` 持平 | 先确认它占得到点（占点是唯一稳定正收益）；躲着不打是负分 |
| 训完坦克行为变呆 / 0 分 | policy 独占且没对抗训练：保留启发式主控 + 用 `--opponent-scene`（见 §3） |
| `policy` 报维度不匹配 | 权重 `obs_size` 与车的射线数不一致；charlie 可吃 33/41，其他队要 33 |
| 想复现排名 | 组织方用 `bash tools/tournament.sh --seeds=1-20`，只认 `origin/team/*` |

## 7. 交接时的状态快照

| 队 | 主控 | 观测 | policy_weight | 官方均分（单变量 seeds 1-5） |
|---|---|---|---|---|
| alpha | 射线建图 + A* | 33 | `0.0` | 91.6 |
| bravo | 最长缝贪心 | 33 | `0.0` | 3.7 |
| charlie | 里程计记忆寻路 | 41（也吃 33） | `0.20`（打回，建议先置 0） | 48.6（基准 65.3） |
| delta | 射线建图 + 5 m 网格 A* | 33 | `0.0`（const） | 52.3 |

`main` 上是基准版本；R1/R2 的训练权重与代码在 tag `r1/*`、`r2/*` 和 `team/*` 分支里留档。

## 8. 导出（v0.2.6 修）

`examples/rl/train_ppo.py --export` 以前把内存 model 传给 `export_policy.from_sb3()`，
而它收的是 `.zip` 路径，会直接报错。现在：

```bash
.venv-train/bin/python examples/rl/train_ppo.py --team=0 --size=25 \
        --opponent-scene=res://teams/charlie/tank.tscn --steps 400000 \
        --out teams/alpha/ppo.zip --export teams/alpha/policy.json
```

给了 `--out` 就用这个 zip 导出；没给会临时落盘再删。导出后务必确认
`obs_size/action_size` 与车的射线数一致（alpha/bravo/delta 33/4，charlie 41/4 或 33/4 降采样）。
