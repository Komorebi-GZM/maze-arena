#!/usr/bin/env python3
"""用 PPO 训练一台坦克（需要 `pip install stable-baselines3 gymnasium`）。

    # 1) 先确认桥能通（不需要任何 ML 库）
    python3 examples/rl/godot_env.py 200

    # 2) 训练（RTX 4060 Laptop 上跑 20 万步大约十几分钟；本游戏是 CPU 侧仿真）
    python3 examples/rl/train_ppo.py --steps 200000 --out teams/mytank/ppo.zip \\
            --export teams/mytank/policy.json

    # 3) 把 policy.json 交给 Godot 侧（tank/rl/mlp_policy.gd 直接读）

训练栈建议（4060 Laptop，8 GB 显存）：
- 网络：MlpPolicy，两层 64 足够（观测 33 维、动作 4 维，越大越容易过拟合这张图）
- PPO：n_steps=2048, batch_size=256, gamma=0.99, gae_lambda=0.95, lr=3e-4, ent_coef=0.01
- 并行：`--repeat 4` 让一次决策跨 4 个物理帧（≈15 决策/秒仿真时间），单进程就够
- 显存：这个规模远小于 8 GB，瓶颈在 CPU（Godot 单进程仿真）
"""

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--steps", type=int, default=200_000)
    ap.add_argument("--port", type=int, default=11008)
    ap.add_argument("--repeat", type=int, default=4)
    ap.add_argument("--out", default="", help="模型 .zip 存哪")
    ap.add_argument("--export", default="", help="导出成 policy.json（给 Godot 用）")
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--team", type=int, default=0, help="0..3，决定出生 slot（默认同号）")
    ap.add_argument("--spawn", type=int, default=None, help="手改出生 slot（默认=team）")
    ap.add_argument("--size", type=int, default=None, help="迷宫边长（默认场地默认值）")
    ap.add_argument("--opponent-scene", default="",
                    help="把某队的真车放进对角 slot 当对手，如 res://teams/alpha/tank.tscn")
    args = ap.parse_args()

    try:
        from stable_baselines3 import PPO
        from godot_env import Sb3GodotEnv
    except ImportError as exc:
        print(f"缺少依赖：{exc}")
        print("安装：pip install stable-baselines3 gymnasium")
        print("不装也能先验证桥：python3 examples/rl/godot_env.py 200")
        return 2
    if Sb3GodotEnv is None:
        print("Sb3GodotEnv 不可用（gymnasium 没装好）")
        return 2

    env = Sb3GodotEnv(port=args.port, repeat=args.repeat, seed=args.seed,
                      team=args.team, spawn=args.spawn, size=args.size,
                      opponent_scene=args.opponent_scene)
    model = PPO("MlpPolicy", env, n_steps=2048, batch_size=256, gamma=0.99,
                gae_lambda=0.95, learning_rate=3e-4, ent_coef=0.01,
                policy_kwargs={"net_arch": [64, 64]}, verbose=1, seed=args.seed)
    model.learn(total_timesteps=args.steps)
    if args.out:
        model.save(args.out)
        print("模型已保存:", args.out)
    if args.export:
        from export_policy import from_sb3
        # from_sb3 收的是 .zip 路径（内部 PPO.load），不是内存里的 model 对象；
        # 以前直接传 model 会在这里炸。没给 --out 就先落一个临时 zip。
        artifact = args.out
        tmp_zip = ""
        if not artifact:
            tmp_zip = args.export + ".tmp.zip"
            model.save(tmp_zip)
            artifact = tmp_zip
        try:
            from_sb3(artifact, args.export)
        finally:
            if tmp_zip and os.path.exists(tmp_zip):
                os.remove(tmp_zip)
        print("权重已导出:", args.export)
    env.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
