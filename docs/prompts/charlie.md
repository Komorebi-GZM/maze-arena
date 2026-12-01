# CHARLIE 作战坦克任务书（无仓库版）

> 你拿到的是**一个压缩包**，不是 git 仓库。解压后可读可改，但只准改 `teams/charlie/`。

## 0. 你手上有什么

- `maze-arena.zip`：Godot 4.7.2 工程（约 30 MB，含全部场地/骨架/训练桥/文档）。
  **不要联网 clone，不要去 GitHub 找同名仓库**，一切以 zip 里的为准。
- 必读四份：`docs/ai-briefing.md`（任务）、`docs/api-surface.md`（函数与字段）、
  `docs/match-entry.md`（规则/观测/比分）、`docs/rl-bridge.md`（训练桥与导出）。
- **只写** `teams/charlie/`；`arena/**`、`tank/**`、`match/**`、`tools/**`、`docs/**`、
  其他 `teams/<别队>/**`、`teams/final.json` 全部只读。改了任何一处 = 判负。
- 你的队名 `charlie`，队色 `#6fb37a`（绿）。

## 1. 交付方式（在聊天里给完整文件，不要 diff、不要 `...` 省略）

每个文件一个代码块，代码块第一行注明路径，例如 `# path: teams/charlie/tank.gd`：

| 文件 | 内容 |
|---|---|
| `teams/charlie/spec.tres` | 坦克参数（TankSpec 资源文本） |
| `teams/charlie/tank.gd` | 作战逻辑，重写 `_decide(obs)` |
| `teams/charlie/policy.json` | 训练权重（见 §4；不能训就给可跑的占位 + 命令） |
| `teams/charlie/REPORT.md` | 思路 / 参数取舍 / 自检结果 / 已知弱点，200 字内 |

`tank.tscn` 一般不用改；要改也给完整文件。

## 2. 规则（已冻结，不可协商）

- **夺点**：独占并占领中央圈 → 1 分/秒；圈内有敌人 = 争夺，进度冻结、不计分
- **击杀**：6 分；打「当前领先方」额外 `min(分差×0.25, 30)`；回合最后 25% 内击杀 ×1.5
- **打断**：打死正在占点那方的车 → 夺点被打回中立，击杀方白得 25% 抢点进度
- **复活**：`delay = lerp(8s, 2s, 死亡时刻/回合时长)`，越靠后越快；
  有队伍完全占领后进入追分阶段，**全员秒复活**（那时打不死人，只能抢点）
- **3 回合，每回合随机换图**（`seed=0`），不要背图、不要对单张图调参
- **加时**：0 号位 1 台 30 s 单挑，见血或占点者胜；全平按 伤害 → 剩余血量 → 并列淘汰顺延

## 3. 参数与公平（超一点就上不了场）

- 火力 / 机动 / 防护 各 10–50 分，合计 ≤115；单维 >42 时另两维均值必须 ≤30
- 速度 ≤14 m/s；长 2.4–3.6 × 宽 1.8–2.6 × 高 1.2–1.8，车底贴地
- 武器：`ap` 42 伤 / 1.8 s、`heat` 65 / 3.4 s、`mg` 7 / 0.18 s（每车一个冷却，换枪不重置）
- 观测只有物理射线 + 裁判状态：**禁止遍历场景树读对手、禁止读 `arena.grid`**（红线）

## 4. 训练（在你的 4060 Laptop 上做；你做不了就交命令）

```bash
pip install stable-baselines3 gymnasium        # 约 2 GB
python3 examples/rl/godot_env.py 200           # 桥连通 + 吞吐，不需要 ML 库
python3 examples/rl/train_ppo.py --steps 200000 \
        --out teams/charlie/ppo.zip --export teams/charlie/policy.json
```

- 参考吞吐：461 决策/秒、1842 物理帧/秒（≈30× 实时）；20 万步约 15–30 分钟
- **奖励函数是共用的，不能改**。你能动的是：动作映射、观测特征选择、网络结构/超参、参数取舍
- 不能训练时：交一份 `obs_size`/`action_size` 维度正确的 `policy.json`（随机初始化即可，
  保证 `tools/launch.sh policy` 能过），并列出上表四条命令让用户自己训
- 接进游戏：`extends TankAgent`，在 `_after_build()` 里 `MLPPolicy.load_json(...)`，
  `_decide()` 里 `return _policy.act(observation_vector())`

## 5. 自检（能执行就跑，贴**真实输出**；不能执行就写「未验证」，不许编）

```bash
bash tools/launch.sh check  --config=teams/charlie/match.json   # 能否上场（秒级）
bash tools/launch.sh policy --policy=teams/charlie/policy.json  # 权重能否加载
bash tools/launch.sh match  --config=teams/charlie/match.json   # 打一局看比分
```

## 6. 排名怎么算（别自欺）

组织方用 `teams/final.json` 四队同场、20 个种子、每回合随机图排名。
你自评的对手只有"原地不动的木头车"，赢了不代表名次；按"对手会还手"来设计。

## 7. 直接判负的四条

1. 改了 `teams/charlie/` 之外任何文件
2. `spec.tres` 违反 §3 任一条（裁判登记时拒收，0 分）
3. 只给 if-else、没有 `policy.json`（除非明确标注「无训练交付」并说明原因）
4. 聊天里给 diff、片段或省略号文件（落不了地）
