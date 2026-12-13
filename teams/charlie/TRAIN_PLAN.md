# CHARLIE R2 4060 Laptop 强化学习训练与验收文档

> 当前状态：已完成 R2 逻辑修复（**里程计防环寻路启发式主控 + `policy_weight <= 0.35` 仅混入转向**），本地**不执行训练**；远程 4060 端在 `v0.2.4`（含出生位与对手修复）环境下重训 `400,000` 步并覆盖导出 `teams/charlie/policy.json` 后交回。

## 1. R2 核心改动与安全约束

- **根因修复**：R1 删掉 `"untrained_placeholder"` 后 `_decide()` 旁路了启发式主控且网络输出近似常量，导致官方 25×25 均分从 `65.3` 归零。
- **R2 架构（`teams/charlie/tank.gd`）**：
  - `_decide()` 恒定走 `_tactical_decide()`（里程计访问记忆寻路 + 车宽扫描避障 + 炮塔解耦自瞄 + `mg`/`ap`/`heat` 分段选枪）；
  - `policy` 仅在常规导航转向分支通过 `lerpf(steer, p_steer, pw)` 混入转向（`pw = clampf(policy_weight, 0.0, 0.35)`，默认 `0.20`）；
  - 当 `policy_weight == 0.0` 时严格退化为 R1 训练前纯启发式行为；
  - 兼容 41 维（`--spec=res://teams/charlie/spec.tres`）与 33 维（9 射线降采样）权重。

## 2. 远程 4060 重训命令（41 维显式挂载 `spec.tres`）

> 请先确保训练机合并/处于 `v0.2.4`（`c8078f0`）训练桥，或直接运行本目录提供的透传包装脚本 `teams/charlie/train_r2.py`（自动将 `--spec=res://teams/charlie/spec.tres` 经 `extra_args` 传给 `rl_bridge.tscn`）：

```bash
# 0) 环境确认（若尚未安装）
bash tools/training_setup.sh --check
bash tools/training_setup.sh --install
.venv-train/bin/python examples/rl/godot_env.py 200

# 1) 41 维显式 spec + 25x25 + 真车对手 + 40 万步 PPO 重训
.venv-train/bin/python teams/charlie/train_r2.py --team=2 --size=25 \
    --spec=teams/charlie/spec.tres \
    --opponent-scene=res://teams/alpha/tank.tscn --steps 400000 \
    --out teams/charlie/ppo.zip --export teams/charlie/policy.json
```

（若直接调用 `examples/rl/train_ppo.py` 未透传 `--spec`，导出为 33 维，`tank.gd` 仍可通过 17→9 抽样分支兼容；推荐优先使用 `teams/charlie/train_r2.py` 以获得完整 17 射线 41 维观测。）

## 3. 训后官方口径验收与交回

```bash
bash tools/launch.sh policy --policy=teams/charlie/policy.json
bash tools/team_check.sh charlie
bash tools/tournament.sh --source=worktree --seeds=1-5
```

- **验收线**：`standings.md` 中 `Charlie` 均分 **≥ 65.3**、`team_check.sh charlie` **6/6** 全绿、`violations = 0`。
- **交回分支**：

```bash
git add teams/charlie
git commit -m "charlie: R2 权重（启发式主控+policy 混入）"
git push origin HEAD:team/charlie
```
