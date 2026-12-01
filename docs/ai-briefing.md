# 任务书（直接交给一个 AI 用）

> 这是一份**通用**任务书。每队的专属版本（含分支、目录、队色）在
> [`docs/prompts/`](prompts/README.md)：`alpha.md` / `bravo.md` / `charlie.md` / `delta.md`。
>
> ⚠️ **训练不在建场的机器上做**：那边只有引擎与桥（纯标准库验证过连通），
> 没有 numpy / torch / stable-baselines3。训练在各队自己的 **RTX 4060 Laptop** 上执行。

## 你的任务

在一个已完成的四队迷宫竞技场里，**设计一台坦克（参数改装）并实现它的作战算法**，
让它在一局比赛里尽可能多地赢下来。

你要交三样东西：**一套参数**（`.tres`）、**一个训练好的战斗模型**（`policy.json`）、
以及把它接进游戏的**决策函数**（`_decide`）。
场地、物理、裁判、计分、训练桥全部现成，不要重写。

> **训练是必做项**：只写 if-else 规则不算完成。你要用仓库里的训练桥训练一个网络（PPO 等），
> 导出成 `policy.json`，再用 `MLPPolicy` 在比赛里推理。

```bash
# 一键生成你的工程（队名自己取，全小写）
bash tools/new_team.sh mytank
```

生成 `teams/mytank/`：`tank.gd`（你的算法）、`spec.tres`（你的参数）、`tank.tscn`、`match.json`。

## 比赛怎么算赢

一局 = 若干回合（默认 3 × 60 s 或按配置）。每回合：

| 事件 | 得分 |
|---|---|
| 独占并占领中央夺点，每秒 | **1** |
| 击杀任何人 | **6** |
| 击杀**当前领先方** | 额外 `min(分差 × 0.25, 30)` |
| 回合最后 25% 时间内的击杀 | 上面两项 **× 1.5** |
| **打死占点方** | 夺点直接被打回中立，你还白得 25% 抢点进度 |
| **阵亡** | 会复活：越靠后死复活越快（8 s → 2 s）；**有队伍完全占领夺点后，全员秒复活** |

排序：**回合胜场 → 总得分 → 击杀 → 伤害 → 存活**。
全平 → **加时单挑**：每队只出 **0 号位那 1 台**，先见血或先占点者胜；30 s 没结果就依次比
伤害 → 剩余血量 → 前两名并列则**双双淘汰、顺延给下一名**。

> 所以：**只会打不会占点赢不了；只会占不会打守不住；只缩着不打会在加时里被淘汰。**
> 地图**每回合随机生成**，别指望记住一张图；要训练"看到什么躲什么、往哪儿压"的通用策略。

## 硬约束

| 约束 | 说明 |
|---|---|
| 只改 `teams/mytank/**` | `arena/**`（场地）与 `tank/**`（骨架）是四队共用，改了就是作弊 |
| 参数受预算约束 | 火力/机动/防护三维各 10–50 分、合计 ≤ 115、单维 > 42 时另两维均值 ≤ 30；硬上限见文档 |
| 外形必须合规 | 长 2.4–3.6、宽 1.8–2.6、高 1.2–1.8，车底贴地（模型由参数推导，别超出） |
| 不偷看 | 不能遍历场景树读对手位置、不能读 `arena.grid`；观测只给射线与裁判状态 |
| 不刷数量 | 一队最多 3 台，加时只出 0 号位 |

参数不合规会在**登记时被拒**（不是警告），`check` 会逐槽告诉你原因。

## 你能看到什么

`_decide(obs)` 每物理帧被调用一次，`obs` 里：

- `obs["rays"]`：前向扇形射线（0 = 贴脸，1 = 通畅），张角 110°
- `obs["contact"]`：最近敌方 `{distance, bearing_sin, bearing_cos}`（`sin > 0` 在右边）
- `obs["objective"]`：夺点 `{distance, bearing_sin, bearing_cos, inside, owner_team, state, progress}`
- `obs["combat"]`：自己的血量/冷却/能否开火/违规计数
- `obs["motion"]`：速度与朝向

返回 `TankControl.action(throttle, steer, turret, fire, weapon)`。
炮塔与车体解耦——**可以一边倒车一边炮塔盯着目标**。

## 训练（这条是硬要求）

```bash
# 1) 连通性/吞吐自检（不需要任何 ML 库）
python3 examples/rl/godot_env.py 200
#    本机实测 ≈461 决策/秒、1842 物理帧/秒（约 30× 实时）；你的 4060 机器上瓶颈在 CPU

# 2) 训练（pip install stable-baselines3 gymnasium）
python3 examples/rl/train_ppo.py --steps 200000 \
        --out teams/mytank/ppo.zip --export teams/mytank/policy.json

# 3) 校验权重能被 Godot 读进来
bash tools/launch.sh policy --policy=teams/mytank/policy.json
```

**RTX 4060 Laptop（8 GB）建议**：两层 64 的 MLP 就够（观测 33 维、动作 4 维）；
`n_steps=2048, batch_size=256, lr=3e-4, ent_coef=0.01, gamma=0.99`；
20 万步大约十几分钟到半小时。显存不是瓶颈——瓶颈是 Godot 单进程仿真的 CPU 速度。
想加吞吐就开多个桥进程（不同 `--port`），每个进程一台坦克。

**把模型接进比赛**（`teams/mytank/tank.gd`）：

```gdscript
extends TankAgent
var _policy := MLPPolicy.new()

func _after_build() -> void:
	_policy.load_json("res://teams/mytank/policy.json")

func _decide(_obs: Dictionary) -> Dictionary:
	return _policy.act(observation_vector())
```

权重格式（`export_policy.py` 会产出）：`{"obs_size":33,"action_size":4,"layers":[{"w":[[...]],"b":[...]}]}`，
每层过 `tanh`。也可以 `--from-json` / `--from-npz` 转任何框架产出的权重。

## 工作流

```bash
# 1) 能不能上场
bash tools/launch.sh check --config=teams/mytank/match.json

# 2) 打一局（20 s 对局约 0.7 s 墙钟）
bash tools/launch.sh match --config=teams/mytank/match.json

# 3) 多种子评测（拿胜率与场均数据）
python3 examples/rl/evaluate.py --config teams/mytank/match.json --seeds 1-20 --out eval.json
```

迭代循环：**改算法/参数 → check → evaluate 20 局 → 看胜率与伤害 → 再改**。
想用强化学习就走 `tank/rl/`（gym 语义环境），但**批量评测已经足够做黑盒优化**。

## 交付与自检

- [ ] `bash tools/launch.sh check --config=teams/mytank/match.json` 全绿
- [ ] `spec.violations()` 为空（或 `check` 没报"规则违规"）
- [ ] `policy.json` 能被 `bash tools/launch.sh policy --policy=...` 加载
- [ ] 20 局评测有非零胜率
- [ ] 没改 `arena/**`、`tank/**`、别人的目录
- [ ] `_decide` 里没有读地图/遍历场景树
- [ ] 0 号位的车**单挑不崩**（加时会用到它）

## 常见的坑

| 现象 | 原因 |
|---|---|
| `拒绝部署: 根节点必须是 CharacterBody3D` | 根节点类型不对 |
| `拒绝部署: 长度/宽度/高度` | 外形参数超了（注意炮管也算长度） |
| `拒绝部署: 规则违规` | 参数超预算/硬上限/武器表外/装填快于武器表冷却 |
| 一直打不到人 | 炮口要朝目标：先用 `turret` 把 `contact.bearing_sin` 归零，再 `fire` |
| 飞不出出生区 | 出生点朝向地图中心，但迷宫要绕；用射线做墙跟随，别硬顶 |
| 占点不涨分 | 圈里有敌人时是**争夺**，进度冻结——先把人清掉 |

## 一句话策略提示（不是最优解，别照抄）

占点收益是 1 分/秒，击杀 6 分，悬赏最高 30 分——**能打到领先方的人时，打人比占点划算**；
但你不占点就没有"领先"，所以真正的最优解是：**占着点，等别人来送悬赏**。
