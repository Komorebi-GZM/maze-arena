# 队伍：alpha

| 文件 | 作用 | 能不能改 |
|---|---|---|
| `tank.gd` | **作战逻辑**（`_decide`） | 随便改 |
| `spec.tres` | **坦克参数**（速度/防护/火力/感知/外形） | 随便改，但必须过 TankLimits |
| `tank.tscn` | 把上面两个接起来 | 一般不用动 |
| `match.json` | 比赛配置（本队占 0 号位） | 只改属于你的那一行 |

## 三条命令

```bash
bash tools/launch.sh check --config=teams/alpha/match.json      # 能不能上场（秒级）
bash tools/launch.sh match --config=teams/alpha/match.json      # 打一局，看比分
python3 examples/rl/evaluate.py --config=teams/alpha/match.json --seeds 1-10   # 十局胜率
```

## R2：在远程训练机运行

从 `v0.2.4` 基准加上本目录的 R2 代码开始，其他三队保持基准。准备好 Godot 4.7.2 和含 SB3、Gymnasium 的 `.venv-train`（非默认路径可设 `TRAIN_PYTHON` 和 `GODOT`）。在工程根目录运行：

```bash
bash teams/alpha/train_r2.sh
```

脚本使用 25×25 地图、ALPHA 0 号出生位、对角 CHARLIE 实车，训练 400,000 步。先保存模型，再单独导出并检查 33→4 权重，绕过 v0.2.4 的 `--export` 路径错误。训练脚本不改共用桥和奖励，不自动提交或推送。

导出不会启用策略。`tank.gd` 的 `policy_weight` 默认 `0.0`，使用原启发式；仅在验证增益后才尝试小比例混入（上限 `0.35`）。权重只影响油门和转向，开火、瞄准、武器仍由启发式决定。先验证 `0.0`，再对拟交付的比例复跑同一验收：

```bash
bash tools/team_check.sh alpha
bash tools/tournament.sh --source=worktree --seeds=1-5
```

仅当官方均分 ≥ 91.6、五个种子的 `events.violations` 均为 0、门禁 6/6，才提交并推送。旧 `origin/team/alpha` 的 R1 提交基于旧 tag；不要用 `--force` 覆盖它，先和组织方确认 R2 分支如何切到 `v0.2.4`。

## 红线

- 不改 `arena/**` 与 `tank/**`（场地与骨架，四队共用）
- 不改别人的 `teams/<别队>/**`
- 不在 `_decide` 里遍历场景树/读 `arena.grid`（评测会被查）

具体规则、观测字段、比分口径：[docs/match-entry.md](../../docs/match-entry.md)；
只查函数签名：[docs/api-surface.md](../../docs/api-surface.md)。
