# 三队训练策略（参赛方自述）

> 本文件**只记录参赛方自己写的东西**（REPORT、回执、交付文件里的声明），
> 不含组织方判断或建议。记录时点：2026-12-02，依据 commit `a7aef25` 与 `archive/submissions/`。

## 总览

| 队 | 已训练？ | 门控字段（去掉/改掉才走网络） | 观测 | 动作 | 当前交付 |
|---|---|---|---|---|---|
| ALPHA | 否 | `placeholder` | 33 | 4 | 占位权重 + 规则后备 |
| BRAVO | 否 | `source == "placeholder"` | 33 | 4 | 占位权重 + 战术接管 |
| CHARLIE | 否（`untrained_placeholder: true`） | `untrained_placeholder` | 41（兼容 33） | 4 | 占位权重 + 战术接管 |
| DELTA | **是**（PPO 20 万步，ep_rew_mean≈-0.6） | 无（`policy_weight=0`，权重未参与决策） | 33 | 4 | 真权重但未接管，仍走战术 |

三队都声明：训练由组织方在 4060 上做，训练完删掉各自的门控字段即切换为网络策略。

## ALPHA

原文（`teams/alpha/REPORT.md`）：

> 无训练交付：离线环境缺 PPO 依赖。占位由规则后备接管：射线建图、优先抢圈、进圈扫视，接触后用 MG。
> 窄车体与高转速便于绕墙，纸面装甲不影响伤害。自检：部署 4/4，权重 33→4 可加载；
> 随机三回合对静止车 2 胜 1 平，103.3 分，0 违规。部分地图未能到点，回击对手与加时对抗未验证。

其回执中的要求原文：

> 训练尚未进行，`policy.json` 当前是合法占位权重；由于脚本会检测 `placeholder: true`，比赛会使用规则后备逻辑；
> 你后续训练并导出新的 `policy.json` 后，删除或改掉 `placeholder: true`，脚本就会启用训练策略。

要求组织方执行的复核命令（其回执给出）：

```bash
bash tools/launch.sh policy --policy=teams/alpha/policy.json
bash tools/launch.sh check --config=teams/alpha/match.json
bash tools/launch.sh match --config=teams/alpha/match.json
```

## BRAVO

原文（`teams/bravo/REPORT.md`）：

> 无完整训练。本机 Python 3.15 无 stable-baselines3，policy.json 为 obs33/action4 占位，
> source=placeholder，战术接管。导出后删除 source 即改走网络。

> 机动 49.9、火力 10.4、防护 10。车高 1.22，水平弹越顶，用机枪。
> 沿最长缝前进，近圈反号转向后停住，炮塔独立射击。

其回执给出的训练命令：

```bash
pip install stable-baselines3 gymnasium
python3 examples/rl/godot_env.py 200
python3 examples/rl/train_ppo.py --steps 200000 \
        --out teams/bravo/ppo.zip --export teams/bravo/policy.json
bash tools/launch.sh policy --policy=teams/bravo/policy.json
```

## CHARLIE

有 `REPORT.md` 与 `TRAIN_PLAN.md`（后者是它自己写的训练需求文档）。

`REPORT.md` 原文：

> - 思路：未本地训，`policy.json`占位；`tank.gd`可切已训权重，占位态用访问记忆寻路、炮塔自瞄与近距`mg`。
> - 参数：机49.8(13.9m/s,87°/s,塔60°/s),火28.2/防30.3(总108.3),1.84×1.24×2.42,17线80m。
> - 自检：`check`/`policy`过，20局胜19，0违规。

`TRAIN_PLAN.md` 里它给出的训练策略（原文要点）：

1. **网络与超参**：`net_arch=[64,64]`（`tanh`，匹配 `MLPPolicy`）；
   `n_steps=2048, batch_size=256, gamma=0.99, gae_lambda=0.95, lr=3e-4, ent_coef=0.01, repeat=4`。
2. **观测维度对齐**：训练时给 `rl_bridge.tscn` 追加 `--spec=teams/charlie/spec.tres`，
   直接用 17 射线 / 41 维 / 80 m；若用默认 `train_ppo.py`（33 维 / 9 射线），
   `tank.gd` 会把 17 条射线等间隔抽样成 9 条来兼容。
3. **多图域随机化**：每局 `reset(seed)` 用不同正整数，避免背图。
4. **多进程提速**：`--port=11008..11015` 起 4–8 个 `rl_bridge` 配 `SubprocVecEnv`。
5. **动作后处理（可选）**：`MLPPolicy.act()` 只输出 `ap`；若要近战 DPS，可在
   `_policy_decide()` 里保留网络输出、只把武器位按距离映射成 `mg`。
6. **训后验收门禁**（它给的四条）：`policy` → `check` → `match` → `evaluate.py --seeds 1-20`。

切换逻辑（`tank.gd` 原文）：`policy.json` 含 `"untrained_placeholder": true` 时走战术，
训练导出后去掉该键即 `_use_trained_policy = true`。

## DELTA

唯一**真的训练过**的一队（其余三队都是占位）。其 `REPORT.md` 与回执原文：

> **参数**：机动拉满(≈50)、火力/防护压低（裁判只认武器表，spec 的 damage/装甲未接线）。
> speed 11.5（14.0 会因 y=-0.5 分量被判超速违规）、accel 8、turn 120、turret 60、感知 80 m。
>
> **战术**：mg（武器表 DPS 最高）+ 炮塔独立锁敌；导航用 5 m 网格 LRTA* 探索（自身里程+射线，不读图），
> 斜射线预判侧墙；圈内站定守点。

训练相关回执原文：

> 共用的 `train_ppo.py` 会崩：环境返回的 `info["episode"]` 是整数，被 SB3 当成回合统计。
> 所以我在 `teams/delta/train.py` 里改名绕过，奖励函数和超参没动。
> 20 万步跑完，`ep_rew_mean` 仍约 -0.6，策略基本没学会。
> `tank.gd` 里 `policy_weight` 为 0，策略不参与决策。

它的自检（回执）：`check` 4/4、`policy` obs 33 通过、
`match(seed=12, 3 回合, 对木头车)`：胜 3 / 18.0 分 / 3 击杀 / 302.1 伤害 / 命中 48 / 违规 0；
另两个种子（11、13）三回合 0 分。它自己写明：**未测对手会还手、未做加时专项**。

组织方已修共用环境：`examples/rl/godot_env.py` 现在把 `info["episode"]` 改名成
`info["episode_index"]`（SB3 Monitor 不再误判），因此后来者不必再写 `train.py` 这类绕行脚本。

## 三队要求的差异（事实清单）

| 项 | ALPHA | BRAVO | CHARLIE |
|---|---|---|---|
| 门控字段 | `placeholder` | `source` | `untrained_placeholder` |
| 观测维度 | 33 | 33 | 41（也吃 33） |
| 给出训练命令 | 只给了复核命令 | 给了完整训练命令 | 未给 |
| REPORT 里声明的自检 | 有（部署/权重/3 回合） | 有（check/policy/多 seed） | 无 |
