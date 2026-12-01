# 队伍：charlie

| 文件 | 作用 | 能不能改 |
|---|---|---|
| `tank.gd` | **作战逻辑**（`_decide`） | 随便改 |
| `spec.tres` | **坦克参数**（速度/防护/火力/感知/外形） | 随便改，但必须过 TankLimits |
| `tank.tscn` | 把上面两个接起来 | 一般不用动 |
| `match.json` | 比赛配置（本队占 0 号位） | 只改属于你的那一行 |

## 三条命令

```bash
bash tools/launch.sh check --config=teams/charlie/match.json      # 能不能上场（秒级）
bash tools/launch.sh match --config=teams/charlie/match.json      # 打一局，看比分
python3 examples/rl/evaluate.py --config=teams/charlie/match.json --seeds 1-10   # 十局胜率
```

## 红线

- 不改 `arena/**` 与 `tank/**`（场地与骨架，四队共用）
- 不改别人的 `teams/<别队>/**`
- 不在 `_decide` 里遍历场景树/读 `arena.grid`（评测会被查）

具体规则、观测字段、比分口径：[docs/match-entry.md](../../docs/match-entry.md)；
只查函数签名：[docs/api-surface.md](../../docs/api-surface.md)。
