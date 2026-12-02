# 训练交接（同一台机器，依次训完四队）

> 交接方式：把这个仓库**某个提交**（哈希）拿到 4060 上，按下面顺序跑完，把权重提交回来。

## 0. 取到这一版

```bash
git clone https://github.com/Komorebi-GZM/maze-arena.git
cd maze-arena
git checkout <交接哈希>
```

确认版本：`git log --oneline -1`，应为 `docs(train-handoff)` 那条。

## 1. 一次性的环境准备（只做一次）

```bash
bash tools/training_setup.sh --check      # 逐项告诉你缺什么
bash tools/training_setup.sh --install    # 建 .venv-train，装 SB3 + gymnasium（约 2 GB）
.venv-train/bin/python examples/rl/godot_env.py 200   # 桥连通 + 吞吐（参考 461 决策/秒）
```

## 2. 依次训四队（顺序无所谓，每队独立）

命令只有队名不同：

```bash
.venv-train/bin/python examples/rl/train_ppo.py --steps 200000 \
        --out teams/<id>/ppo.zip --export teams/<id>/policy.json
```

单队 20 万步约 15–30 分钟，四队合计 1–2 小时（瓶颈是 Godot 单进程仿真，不是 GPU）。

## 3. 训完必须做的事：删掉"占位门控"字段

不删的话，坦克仍走内置战术，权重白训。**四队的字段名各不相同**：

| 队 | 训练后要改的地方 | 观测维度 |
|---|---|---|
| alpha | 删除 `teams/alpha/policy.json` 里的 `"placeholder"` 键 | 33 → 4 |
| bravo | 删除 `teams/bravo/policy.json` 里的 `"source"` 键 | 33 → 4 |
| charlie | 删除 `teams/charlie/policy.json` 里的 `"untrained_placeholder"` 键 | 41 → 4（**也吃 33**：会用降采样） |
| delta | 权重已训过（ep_rew≈-0.6）；要用它就把 `teams/delta/tank.gd` 的 `policy_weight` 从 `0.0` 改成 `>0` | 33 → 4 |

`charlie` 若想训 41 维：默认 `train_ppo.py` 走 9 射线（33 维），而它的 `tank.gd` 已兼容；
要训 17 射线（41 维）需自建入口给 `rl_bridge` 传 `--spec=teams/charlie/spec.tres`。

## 4. 每队训完的校验（三条，缺一不可）

```bash
bash tools/launch.sh policy --policy=teams/<id>/policy.json        # 权重能被 Godot 加载
python3 examples/rl/evaluate.py --config teams/<id>/match.json \
        --seeds 1-20 --out teams/<id>/eval.json                    # 20 局自评
bash tools/team_check.sh <id>                                      # 六项门禁
```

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
| 训完坦克行为没变 | 忘了删门控字段（见 §3） |
| `policy` 报维度不匹配 | 权重 `obs_size` 与车的射线数不一致；charlie 可吃 33/41，其他队要 33 |
| 想复现排名 | 组织方用 `bash tools/tournament.sh --seeds=1-20`，只认 `origin/team/*` |

## 7. 当前四队的门控字段快照（训练前后对照用）

| 队 | policy.json 关键字段 | 观测 | 战术后备 |
|---|---|---|---|
| alpha | `"placeholder": true` | 33 | 射线建图 + A* |
| bravo | `"source": "placeholder"` | 33 | 最长缝贪心导航 |
| charlie | `"untrained_placeholder": true` | 41 | 里程计访问记忆寻路 |
| delta | 无门控（`policy_weight=0`） | 33 | 5 m 网格 LRTA* |
