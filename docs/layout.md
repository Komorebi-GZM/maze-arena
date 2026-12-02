# 目录与分支结构（v0.2.3 起）

## 1. 现在的树（131 MB，其中 60 MB 是 Godot 缓存）

```
maze-arena/
├── project.godot  main.tscn  README.md
├── arena/          场地、迷宫、夺点、裁判            （只读）
├── tank/           参数 / 构建 / 控制 / RL 接口      （只读）
├── match/          比赛层：配置、装配、计时、记分    （只读）
├── assets/         贴图与环境光（30 MB）
├── teams/          四队当前可跑版本（每队 5–7 个文件）
│   ├── alpha/  bravo/  charlie/  delta/
│   └── _template/  example/
├── archive/        到达快照，逐字节 + sha256        （只增不改）
│   └── submissions/{ALPHA,BRAVO,CHARLIE,DELTA}/
├── tools/          launch / team_check / training_setup / tournament / standings / clean_workspace
├── examples/rl/    训练桥客户端、PPO 脚本、权重导出
└── docs/           任务书、规则、工作流、训练策略、本文件
```

## 2. 已删除的东西与理由

| 路径 | 曾占 | 为什么删 | 怎么恢复 |
|---|---|---|---|
| `participant/` | **301 MB** | 每队的**整包工作区**（含 `.godot` 与 `assets` 副本）；与 `teams/` 逐字节一致，纯重复 | 不需要恢复：`teams/` 与 `archive/` 都在 git 里 |
| `dist/` | **31 MB** | 交付用 zip，可随时重建 | `git archive -o dist/maze-arena.zip v0.2.3` |
| `.shot/` | 7 MB | 开发截图草稿（4 张与 `docs/` 逐字节重复） | 重跑截图 |

从 463 MB → **131 MB**。

## 3. 分支模型（训练后分开优化用这个）

| 分支 | 用途 | 谁能推 |
|---|---|---|
| `main` | 主线（工具与规则演进） | 组织方 |
| `tournament/v0.2.2` | **冻结基线**：规则数值 + 四队交付快照 | 只读 |
| `team/alpha` `team/bravo` `team/charlie` `team/delta` | 各队独立优化（训练权重、战术迭代） | 该队自己 |

四条 `team/*` 分支已从 `tournament/v0.2.2` 顶端拉出并推到远端，**起点完全相同**；
各队只改 `teams/<id>/`，所以将来合并时天然无冲突。

## 4. 一队训练完怎么落地（四步）

```bash
git fetch && git switch team/alpha            # 1. 切到自己的分支
bash tools/training_setup.sh --check          # 2. 体检（缺什么装什么）
.venv-train/bin/python examples/rl/train_ppo.py --steps 200000 \
        --out teams/alpha/ppo.zip --export teams/alpha/policy.json   # 3. 训练 + 导出
bash tools/team_check.sh alpha                # 4. 门禁
git commit -am "alpha: 训练权重 20 万步" && git push
```

**别忘了删占位标记**，否则网络不会接管：ALPHA `placeholder`、BRAVO `source`、
CHARLIE `untrained_placeholder`、DELTA 无标记但 `policy_weight=0`。

## 5. 体积预算

| 项 | 目标 | 说明 |
|---|---|---|
| `.godot/` | 60 MB | 导入缓存，可 `--godot` 清（下次重导入 ~100 s） |
| `.git/` | 34 MB | 主要是贴图历史 |
| `assets/` | 30 MB | 贴图与环境光 |
| 其余 | < 10 MB | 代码、文档、团队交付、存档 |
| **合计** | **~131 MB** | 清理前 463 MB |

## 6. 三条硬规矩

1. **不把整包工程提交进 git**（尤其 `.godot/`）：`participant/` 与 `dist/` 已进 `.gitignore`；
2. **不再用投放目录**：以后交付一律走 `team/<id>` 分支，`tournament.sh` 也只认这个；
3. **`archive/` 只增不改**：它是"到达时的样子"，修复另存 `fixes/`，保证任何时候都能还原。
