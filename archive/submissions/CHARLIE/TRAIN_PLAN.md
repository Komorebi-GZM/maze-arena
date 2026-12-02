# CHARLIE 4060 Laptop 强化学习训练需求文档

> 当前状态：`teams/charlie/policy.json` 为可加载占位权重（`obs_size=41, action_size=4`，带 `"untrained_placeholder": true` 标记）。本地未执行训练，交由 RTX 4060 Laptop 接手训练并覆盖导出 `teams/charlie/policy.json`。

## 1. 训练目标与输入输出契约

- **权重输出路径**：`teams/charlie/policy.json`（`MLPPolicy` 纯 GDScript 前向推理，每层 `tanh`）。
- **Charlie 车体观测维度**：`spec.tres` 配置 `sensor_rays = 17`、`sensor_range = 80.0`，对应 `observation_vector()` 长度为 `24 + 17 = 41` 维；动作空间 `4` 维连续 `[-1, 1]`（`throttle, steer, turret, fire`）。
- **自动兼容机制**：`teams/charlie/tank.gd` 的 `_after_build()` 会检测 `policy.json`。一旦 4060 导出真实训练权重（不再含 `"untrained_placeholder"`），`_decide()` 自动切入 `_policy_decide()`：
  - 若训练时传入 `--spec=teams/charlie/spec.tres`，导出 `obs_size = 41`，直接原样推理；
  - 若使用仓库默认 `train_ppo.py`（未改桥接参数，`TankSpec` 默认 9 射线），导出 `obs_size = 33`，`tank.gd` 会自动将 17 条射线等间隔抽样为 9 条，无缝兼容。

## 2. 4060 端执行命令（按顺序执行）

```bash
# 1) 安装训练依赖（约 2 GB）
pip install stable-baselines3 gymnasium

# 2) 验证 Godot 训练桥连通性与吞吐（无需 ML 库，参考 ~461 决策/秒）
python3 examples/rl/godot_env.py 200

# 3) 启动 PPO 训练并导出权重（20 万步约 15–30 分钟，瓶颈在 Godot CPU 仿真）
python3 examples/rl/train_ppo.py --steps 200000 \
        --out teams/charlie/ppo.zip --export teams/charlie/policy.json

# 4) 校验导出的权重可被 Godot 正常加载并前向推理
bash tools/launch.sh policy --policy=teams/charlie/policy.json
```

## 3. 训练策略与超参数建议（供 4060 侧调优）

- **推荐网络与 PPO 超参**（与 `examples/rl/train_ppo.py` 对齐）：
  - `net_arch = [64, 64]`（激活 `tanh`，匹配 `MLPPolicy`）
  - `n_steps = 2048, batch_size = 256, gamma = 0.99, gae_lambda = 0.95, learning_rate = 3e-4, ent_coef = 0.01, repeat = 4`
- **强烈建议的 4060 侧进阶增强（不改裁判共享奖励函数）**：
  1. **对齐 `spec.tres` 观测维度**：在自建训练入口中启动 `rl_bridge.tscn` 时追加 `--spec=teams/charlie/spec.tres`，使训练期直接使用 17 射线（41 维）、80 m 探测与 13.9 m/s 机动特性，避免 9→17 射线抽样损失视野精度。
  2. **多图域随机化**：`reset(seed)` 每局切换不同正整数 seed（而非固定 `seed=0` 单图），防止策略背图，逼出沿墙寻路与抢点泛化能力。
  3. **多进程并行提速**：4060 Laptop 显存远未打满，瓶颈在 Godot 单进程物理仿真；可按 `--port=11008..11015` 启动 4–8 个 `rl_bridge` 实例配合 `SubprocVecEnv` 提升采样吞吐。
  4. **动作后处理（可选优化）**：`MLPPolicy.act()` 默认仅使用 `"ap"` 武器；若训练导出后希望进一步提升近战 DPS，可在 `_policy_decide()` 中保留 `_policy.forward()` 输出的机动/瞄准/开火触发，仅将武器位按距离映射为近距 `"mg"`（38.89 DPS）。

## 4. 训练完成后的验收门禁

```bash
bash tools/launch.sh policy --policy=teams/charlie/policy.json
bash tools/launch.sh check  --config=teams/charlie/match.json
bash tools/launch.sh match  --config=teams/charlie/match.json
python3 examples/rl/evaluate.py --config teams/charlie/match.json --seeds 1-20 --out eval_trained.json
```
