# 队伍提交目录

每支队伍一个子目录，只放自己的东西：脚本、场景、`.tres` 参数、`match.json`。

```
teams/
  _template/        模板：复制过去就是起点（只做"能被场地接收"，不含任何战术）
  example/          可跑示例：模板车 + 一台配了 .tres 参数的车 + 冒烟配置
  <你的队名>/        你的目录（可以按需新建）
```

## 三步开打

```bash
# 1) 复制模板
cp -r teams/_template teams/mytank

# 2) 写算法：改 teams/mytank/tank_template.gd 的 _decide(obs)
#    调参数：改/新建 teams/mytank/*.tres（TankSpec 资源）

# 3) 填配置并自查 + 打一局
cp teams/example/match.json teams/mytank/match.json
#    把 units 里的路径改成你自己的 .tscn
bash tools/launch.sh check --config=teams/mytank/match.json
bash tools/launch.sh match --config=teams/mytank/match.json --out=teams/mytank/result.json
```

## 只改自己的目录

| 可以改 | 不可以改 |
|---|---|
| `teams/<你>/**` | `arena/**`（场地） |
| 你自己 `match.json` 里**属于你**的 `units` | `tank/spec|build|control|rl/**`（共用的骨架） |
| | 别人的 `teams/<别队>/**` |

目标：中央广场的**夺点圈**——独占并占领它才有分，光躲着不动一分拿不到。
参数合规、动作协议、观测定义、夺点与比分口径都在 [比赛入口](../docs/match-entry.md) 里。
参数上限与公平契约在 [坦克参数骨架](../docs/tank-skeleton.md)。

## 槽位怎么分工（重要）

| 槽位 | 会被用在 |
|---|---|
| **0 号** | 常规回合 + **平局加时（单挑）** |
| 1 / 2 号 | 常规回合 |

也就是说 **0 号位要能单打**：群战特化的车可以放 1/2 号位，但 0 号位如果单挑就崩，
平局时等于把胜负交出去。

## 提交前自查清单

一条命令全覆盖：`bash tools/team_check.sh <你的队名>`（六项门禁，全绿才推）

- [ ] 文件齐：`tank.gd` / `tank.tscn` / `spec.tres`（训练过的队伍再加 `policy.json`）
- [ ] `bash tools/launch.sh check --config=...` 全绿（每槽 OK，没有 FAIL）
- [ ] 自己的 `TankSpec` 合规：`spec.violations()` 为空
- [ ] 没有改 `arena/**`、`tank/**`、`tools/**`、`docs/**`、`teams/final.json`
- [ ] `_decide` 里没有遍历场景树/读 `arena.grid`（规则红线）
- [ ] `match` 跑满全场不报错，`events.rejected` 为 0
- [ ] 推到 `team/<你的队名>` 分支，而不是 `main` 或 `tournament/*`
