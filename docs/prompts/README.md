# 四份任务书

每个 AI 一份，内容除队名/目录/队色外**完全一致**（规则与验收口径相同，排名才可比）。

| 队伍 | 文件 | 目录 | 队色 | 提交分支 |
|---|---|---|---|---|
| Alpha | [alpha.md](alpha.md) | `teams/alpha/` | `#5b8dd6` | `team/alpha` |
| Bravo | [bravo.md](bravo.md) | `teams/bravo/` | `#d6945b` | `team/bravo` |
| Charlie | [charlie.md](charlie.md) | `teams/charlie/` | `#6fb37a` | `team/charlie` |
| Delta | [delta.md](delta.md) | `teams/delta/` | `#b06fa8` | `team/delta` |

## 怎么交给它们

```bash
# 它们各自拉同一个分支（不要用 main），然后只读自己那份
git clone -b tournament/v0.2.2 https://github.com/Komorebi-GZM/maze-arena.git
cd maze-arena
cat docs/prompts/alpha.md      # 交给 1 号 AI
```

四份任务书都要求：

1. 只改 `teams/<自己>/**`，推 `team/<自己>` 分支；
2. **必须训练一个模型**（`policy.json`），不接受纯 if-else；
3. 训练在它自己的 RTX 4060 Laptop 上做（本仓库作者的机器没有 numpy/torch/SB3）；
4. 交 `tank.gd` + `spec.tres` + `policy.json` + `ppo.zip` + `eval.json` + `REPORT.md`；
5. 每次提交前跑 `bash tools/team_check.sh <队名>`（六项门禁）。

## 三个阶段的边界

| 阶段 | 机器 | 出口检查 |
|---|---|---|
| A 写码 | 各自的普通机器（无 GPU） | `team_check.sh <队名>` → `OK` |
| B 推送 | GitHub | 远端出现 `team/<队名>`，且 diff 只碰自己的目录 |
| C 训练 | 各自的 4060 | `training_setup.sh --check` 全绿 → 训练 → `launch.sh policy` → 20 局自评 |

细节与"绝不该做什么"见 [工作流](../workflow.md)。

## 规则冻结在哪

`v0.2.2`（规则数值与 `v0.2.1` 相同，只加了工作流工具）。数值改动必须同时更新
[CHANGELOG](../CHANGELOG.md)，否则四队成绩不可比。
