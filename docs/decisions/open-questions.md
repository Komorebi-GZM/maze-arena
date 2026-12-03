# 未决事项（活文档）

> 最后更新：2026-12-03（v0.2.9）
> 用法：有新决定就改这里，并同步 `docs/CHANGELOG.md`。这不是判负清单，是"还没验证的东西"。

## 1. 核心未决：四队都没有真正在用训练出来的网络

当前四队都能上场、都过门禁，但 `policy_weight` 全是 0 —— **比赛实际是四套手写算法的对撞**。

| 队 | 分支头 | `policy_weight` | 现有均分（seeds 1-5） | 当前主控 | R4 目标 |
|---|---|---|---|---|---|
| ALPHA | `12ffc3b` | 0.0 | 91.6 | 射线建图 + A* | 开 0.1–0.2 后 **> 91.6** |
| BRAVO | `2b03473` | 0.0 | 3.7 | 最长缝贪心 | 开 0.2 后 **> 3.7**（且 > 20 才算真有起色） |
| CHARLIE | `d63cb62` | 0.0 | 65.3 | 里程计记忆寻路（41 维） | 开 0.1–0.2 后 **> 65.3** |
| DELTA | `aab491d` | 0.0（const） | 52.3 | 射线建图 + 5 m 网格 A* | 开混入后 **> 52.3** |

**R4 验收口径**（唯一，别用 21×21 自评）：

```bash
bash tools/tournament.sh --source=worktree --seeds=1-5
```

- 必须报告两组数字：`policy_weight=0` 的值、以及试过的每个比例的值；
- 只有某个比例 **超过自己的基准且 violations=0** 才允许保留它；
- 否则最终交付保持 0，并把"试过、变差"的数值一起报上来（这本身算有效结论，不算失败）。

## 2. 训练在哪、怎么回

- 交接哈希：**`v0.2.9`**（`docs/train-handoff.md` 有完整命令）
- 每队入口：`teams/alpha/train_r2.sh`、`examples/rl/train_ppo.py`（BRAVO）、
  `teams/charlie/train_r2.py`（会传 `--spec`，训 41 维）、`teams/delta/train.py`
- 权重必须带对手训练：`--team=<i> --size=25 --opponent-scene=res://teams/<rival>/tank.tscn`
- 交回：`git add teams/<id> && git commit && git push origin HEAD:team/<id>`（**禁止 force-push**）

## 3. 规则层面待决（只登记，**不改当前数值**）

改了会破坏历史可比性，所以先挂着，等 R4 结论再一起动：

1. **感知是免费的**：`sensor_range` 有硬上限 80 m、射线上限 17 条，但不进 `TankLimits` 预算，
   所以四队全部顶格（CHARLIE 17 线/80 m，DELTA 9 线/80 m）。是否在 v0.3 给感知计费？
2. **机枪一家独大**：MG 7 伤 / 0.18 s ≈ 38.9 DPS，AP 23.3、HEAT 19.1，四队全部收敛到 MG。
   是否需要削 MG 或提 AP/HEAT，让武器选择重新有意义？
3. **`policy_weight ≤ 0.35` 目前只是约定**，不在裁判校验里。要不要写进规则（违反即判负）？
4. **DELTA 的 13.0 m/s**：R2 把 `max_speed` 从 11.5 提到 13.0（机动 48.6→48.5，合规）。
   若之后有人要求"同一台车不同版本参数不可比"，需要另立规则。

## 4. 组织方待办

- [x] 四队 R2/R3 全部复核完（`docs/decisions/2026-12-03-r2-field.md`）
- [x] 游离工作区清理（`delta-wt`、`.claude/worktrees/alpha-r2-verify` 已入库再删）
- [ ] 收到首批训练权重后：跑三件套（`team_check` / 单变量 seeds 1-5 / 四队同场），写入新判定文档
- [ ] 定正式赛赛制：四队全上单循环，还是先淘汰再决赛（受"谁真在用网络"影响）
- [ ] 决定 §3 的四条是否进 v0.3（进则必须改 CHANGELOG 并声明历史成绩不可比）

## 5. 已知的小瑕疵（不影响判定）

- `teams/bravo/tank.gd` 的 `_guard()` 已无调用点（死代码）
- `teams/charlie/` 同时存在 `TRAIN_PLAN.md` 与 `train_r2.py`，与 `docs/prompts/` 里的任务书有重复描述
- `teams/delta/train.py` 与 `examples/rl/train_ppo.py` 功能重叠（前者绕过了旧的 `--export` bug；
  v0.2.6 已修，之后可以合并）
