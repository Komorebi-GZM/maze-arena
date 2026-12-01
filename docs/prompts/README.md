# 四份任务书

每个 AI 一份，内容除队名/目录/队色外**完全一致**（规则与验收口径相同，排名才可比）。

| 队伍 | 文件 | 目录 | 队色 |
|---|---|---|---|
| Alpha | [alpha.md](alpha.md) | `teams/alpha/` | `#5b8dd6` |
| Bravo | [bravo.md](bravo.md) | `teams/bravo/` | `#d6945b` |
| Charlie | [charlie.md](charlie.md) | `teams/charlie/` | `#6fb37a` |
| Delta | [delta.md](delta.md) | `teams/delta/` | `#b06fa8` |

## 怎么交给它们

```bash
# 它们各自拉同一个分支（不要用 main）
git clone -b tournament/v0.2.1 https://github.com/Komorebi-GZM/maze-arena.git
cd maze-arena
cat docs/prompts/alpha.md      # 交给 1 号 AI
```

四份任务书都要求：
1. 只改 `teams/<自己>/**`；
2. **必须训练一个模型**（`policy.json`），不接受纯 if-else；
3. 训练在它自己的 RTX 4060 Laptop 上做（本仓库作者的机器没有 numpy/torch/SB3）；
4. 交 `tank.gd` + `spec.tres` + `policy.json` + `eval.json` + `REPORT.md`。

## 规则冻结在哪

`v0.2.1` / 分支 `tournament/v0.2.1`。数值改动必须同时更新 [CHANGELOG](../CHANGELOG.md)，
否则四队成绩不可比。
