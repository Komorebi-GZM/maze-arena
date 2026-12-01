# 任务书 · CHARLIE

> 把这一份交给一个 AI（或一个人）就够了。它自包含：环境、规则、训练、交付、验收。

## 0. 环境

| 项 | 值 |
|---|---|
| 代码 | `git clone -b tournament/v0.2.2 https://github.com/Komorebi-GZM/maze-arena.git`（私有仓库用 PAT / SSH，或让组织方打包给你） |
| 分支 | 从 `tournament/v0.2.2` 拉 `team/charlie`（**不要用 main**，也不许推 `tournament/*`） |
| 引擎 | Godot **4.7.2**，路径不同就 `export GODOT=/path/to/Godot` |
| 训练机 | **你自己的 RTX 4060 Laptop（8 GB）**，Python 3.10–3.12 |
| 你的目录 | `teams/charlie/`（已建好，不要重建/删除） |
| 队色 | `#6fb37a`（绿） |

### 三个阶段（严格分开，别混着用）

| 阶段 | 在哪台机器 | 做什么 | 产物 |
|---|---|---|---|
| **A 写码** | 你手边这台（**不需要 GPU**） | 写 `tank.gd`、调 `spec.tres`，跑 `bash tools/team_check.sh charlie` | 代码 commit |
| **B 推送** | GitHub | `git push -u origin team/charlie` | `team/charlie` 分支 |
| **C 训练** | **你的 4060** | 装依赖 → 训练 → 导出 `policy.json` → 20 局自评 → 再推一次 | `policy.json` / `ppo.zip` / `eval.json` |

完整说明见 `docs/workflow.md`（含每台机器"该做什么/绝不该做什么"）。三条硬规矩：

1. **A 机不装 torch**：作者这台机器是 Python 3.15，SB3 的轮子根本装不上；装了也是白等。
2. **C 机只碰 `teams/charlie/`**：动别的文件在评审时直接判负。
3. **只有 git 是通道**：不要用网盘/聊天软件传权重，评审要能查到 commit。

## 1. 任务（三样都要交）

1. **参数** `teams/charlie/spec.tres`
2. **训练一个战斗模型** `teams/charlie/policy.json` —— **必做项，只写 if-else 不算完成**
3. **接进游戏** `teams/charlie/tank.gd`（用 `MLPPolicy` 推理）

场地、物理、命中、计分、复活、训练桥全部现成，**不要重写**。

## 2. 只允许改这些

```
teams/charlie/tank.gd
teams/charlie/spec.tres
teams/charlie/policy.json
teams/charlie/ppo.zip
teams/charlie/REPORT.md
```

禁止：`arena/**`、`tank/**`、`docs/**`、`tools/**`、其他 `teams/<别队>/**`、`teams/final.json`。
（评审看 diff 范围，改共用文件直接判负。）

推送：`git checkout -b team/charlie && git push -u origin team/charlie`。越界的 commit 会在测评时被拒。

## 3. 先读这四份（约 20 分钟）

| 文档 | 作用 |
|---|---|
| `docs/ai-briefing.md` | 任务书：规则摘要、约束、常见坑 |
| `docs/api-surface.md` | 函数名 / 字段名 / 观测键（照着写） |
| `docs/match-entry.md` | 完整规则、比分、复活、加时、拒绝原因 |
| `docs/rl-bridge.md` | 训练桥协议、吞吐、导出与回灌 |

## 4. 规则（已冻结，不可协商）

- **占点**：独占并占领中央夺点 → 1 分/秒；圈内有敌人 = 争夺，进度冻结、不计分
- **击杀**：6 分；击杀「当前领先方」额外 `min(分差×0.25, 30)`；回合最后 25% 内击杀分 ×1.5
- **打断**：打死正在占点那方的车 → 夺点被打回中立，击杀方白得 25% 抢点进度
- **复活**：阵亡不退出。`delay = lerp(8s, 2s, 死亡时刻/回合时长)`，**越靠后越快**；
  一旦有队伍完全占领夺点进入「追分阶段」，**全员秒复活**。复活在原出生点，3 s 出生保护（免伤也禁火）
- **地图**：每场随机生成、**每回合换一张图**（`seed=0`），别指望背图
- **排序**：回合胜场 → 总得分 → 击杀 → 伤害 → 存活；全平进**加时**：0 号位 1 台 30 s，
  见血/占点者胜，否则 伤害 → 剩余血量 → 前两名并列则双双淘汰、顺延下一名
- **参数预算**：火力/机动/防护 各 10–50 分、合计 ≤115、单维 >42 时另两维均值 ≤30
- **硬限制**：速度 ≤14 m/s；2.4–3.6(长) × 1.8–2.6(宽) × 1.2–1.8(高)，车底贴地
- **武器**：ap 42/1.8s、heat 65/3.4s、mg 7/0.18s（每车一个冷却，换枪不重置）
- **观测只有物理射线 + 裁判状态**；禁止遍历场景树读对手、禁止读 `arena.grid`（规则红线）

## 5. 训练（阶段 C：在你自己的 4060 机器上）

```bash
# 5.1 体检 + 准备（只在这台机器上做一次）
bash tools/training_setup.sh --check     # 缺什么一目了然
bash tools/training_setup.sh --install   # 建 .venv-train 装 SB3 + gymnasium（约 2 GB）

# 5.2 连通性 + 吞吐自检（不需要 ML 库，约 1 秒）
.venv-train/bin/python examples/rl/godot_env.py 200
#   参考：作者机器上 461 决策/秒、1842 物理帧/秒（≈30× 实时）

# 5.3 训练并直接导出权重（用 venv 里的解释器，别用系统 Python）
.venv-train/bin/python examples/rl/train_ppo.py --steps 200000 \
        --out teams/charlie/ppo.zip --export teams/charlie/policy.json

# 5.4 校验权重能被 Godot 读懂
bash tools/launch.sh policy --policy=teams/charlie/policy.json
```

训练完**第二次推送**（权重也是交付物）：

```bash
git add teams/charlie/policy.json teams/charlie/ppo.zip teams/charlie/eval.json
git commit -m "charlie: 训练权重 + 20 局自评"
git push
```

**超参与预算建议**：`MlpPolicy` 两层 64；`n_steps=2048, batch_size=256, lr=3e-4,
ent_coef=0.01, gamma=0.99`。20 万步在 4060 Laptop 上约十几分钟到半小时。
显存远不是瓶颈（网络很小），瓶颈是 Godot 单进程仿真的 CPU 速度；
想加吞吐就开多个桥进程（不同 `--port`），每个进程一台坦克。
**先跑 1–2 万步确认 reward 在涨**，再拉长；不涨先查奖励理解（躲着不打是负分）。

## 6. 接进游戏

```gdscript
# teams/charlie/tank.gd
extends TankAgent
var _policy := MLPPolicy.new()

func _after_build() -> void:
	_policy.load_json("res://teams/charlie/policy.json")

func _decide(_obs: Dictionary) -> Dictionary:
	return _policy.act(observation_vector())
```

也可以规则 + 网络混用（状态机兜底、网络做微操），但**必须有训练出来的模型**。

## 7. 工作流（每条命令真跑，并贴真实输出）

```bash
bash tools/team_check.sh charlie                                  # 六项门禁（阶段 A 的出口）
bash tools/launch.sh match --config=teams/charlie/match.json      # 打一局看比分
bash tools/launch.sh match --config=teams/charlie/match.json     # 打一局
python3 examples/rl/evaluate.py --config teams/charlie/match.json --seeds 1-20 \
        --out teams/charlie/eval.json                             # 20 局自评
```

节奏：`team_check` 全绿 → 推 `team/charlie` → 换机 → 桥连通 → 2 万步 → 导出 → `check` → 20 局自评 → 加步数/改结构 → 再自评（至少 3 轮）→ 再推。

## 8. 交付物

- `tank.gd` / `spec.tres` 能通过 `check`
- `policy.json` 能通过 `bash tools/launch.sh policy --policy=...`
- `eval.json`（20 局原始输出）
- `REPORT.md`：算法思路 / 网络结构 / 训练步数与耗时 / 参数取舍 / 20 局数据 / 已知弱点（诚实写）

## 9. 验收口径（重要）

你自评的对手是"原地不动的木头车"，且地图每回合随机。
**最终排名由组织方在另一台机器上用 `bash tools/tournament.sh --seeds=1-20` 判定**（四队同场、每回合随机图）。
所以别只对一张图、一个对手过拟合——按"有对手会还手"来设计。

## 10. 常见失败

| 现象 | 原因 |
|---|---|
| 桥连不上 | 手动跑 `bash tools/launch.sh bridge --port=11008` 看报错 |
| 训练不涨 | 先确认奖励里有占点收益（躲着是负的）；再看 `--repeat` 与动作缩放 |
| 权重维度错 | `launch.sh policy` 会指出哪一层不匹配 |
| 一直打不到人 | 炮塔先用 `contact.bearing_sin` 归零，再 `fire` |
| 参数不合规 | `check` 逐槽报原因，按提示改 `spec.tres` |
| `git pull` 后跑不动 | 换分支后先 `godot --headless --path . --import` |
| 训练脚本说缺 `stable_baselines3` | 用了系统 Python；改用 `.venv-train/bin/python` |
| 测评脚本说「这是浅克隆」 | 克隆时用了 `--depth`；`git fetch --unshallow` 再跑 |

开始。先 `check` + `godot_env.py 200` 确认基线能通，再动算法。
