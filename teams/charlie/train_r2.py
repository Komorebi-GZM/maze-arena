#!/usr/bin/env python3
"""CHARLIE R2 41-dim PPO training entry (passes --spec to rl_bridge via extra_args).

Remote 4060 Laptop usage (do not run training locally):
    .venv-train/bin/python teams/charlie/train_r2.py --team=2 --size=25 \
        --spec=teams/charlie/spec.tres \
        --opponent-scene=res://teams/alpha/tank.tscn --steps 400000 \
        --out teams/charlie/ppo.zip --export teams/charlie/policy.json
"""

import argparse
import inspect
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
RL_DIR = os.path.join(ROOT, "examples", "rl")
if RL_DIR not in sys.path:
    sys.path.insert(0, RL_DIR)


def _to_res_path(path: str) -> str:
    if not path:
        return ""
    if path.startswith("res://"):
        return path
    return "res://" + path.lstrip("./")


def main() -> int:
    ap = argparse.ArgumentParser(description="Charlie R2 41-dim PPO trainer")
    ap.add_argument("--steps", type=int, default=400_000)
    ap.add_argument("--port", type=int, default=11008)
    ap.add_argument("--repeat", type=int, default=4)
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--team", type=int, default=2)
    ap.add_argument("--spawn", type=int, default=None)
    ap.add_argument("--size", type=int, default=25)
    ap.add_argument("--spec", default="teams/charlie/spec.tres")
    ap.add_argument("--opponent-scene", default="res://teams/alpha/tank.tscn")
    ap.add_argument("--out", default="teams/charlie/ppo.zip")
    ap.add_argument("--export", default="teams/charlie/policy.json")
    args = ap.parse_args()

    try:
        import gymnasium as gym
        from gymnasium import spaces
        from stable_baselines3 import PPO
        from godot_env import GodotTankEnv
    except ImportError as exc:
        print(f"缺少依赖：{exc}")
        print("安装：bash tools/training_setup.sh --install")
        return 2

    spec_res = _to_res_path(args.spec)
    extra_args = []
    if spec_res:
        extra_args.append(f"--spec={spec_res}")

    sig = inspect.signature(GodotTankEnv.__init__).parameters
    env_kwargs = {
        "port": args.port,
        "repeat": args.repeat,
        "seed": args.seed,
        "team": args.team,
        "extra_args": extra_args,
    }
    if "spawn" in sig and args.spawn is not None:
        env_kwargs["spawn"] = args.spawn
    if "size" in sig:
        env_kwargs["size"] = args.size
    elif args.size:
        extra_args.append(f"--size={args.size}")
    if "opponent_scene" in sig:
        env_kwargs["opponent_scene"] = args.opponent_scene
    elif args.opponent_scene:
        extra_args.append(f"--opponent_scene={args.opponent_scene}")

    class CharlieR2Env(gym.Env):
        metadata = {"render_modes": []}

        def __init__(self):
            super().__init__()
            self._env = GodotTankEnv(**env_kwargs)
            obs, _ = self._env.reset(seed=args.seed)
            self.action_space = spaces.Box(-1.0, 1.0, (4,), dtype="float32")
            self.observation_space = spaces.Box(-3.0, 3.0, (len(obs),), dtype="float32")

        def reset(self, *, seed=None, options=None):
            return self._env.reset(seed=args.seed if seed is None else seed)

        def step(self, action):
            return self._env.step(action)

        def close(self):
            self._env.close()

    env = CharlieR2Env()
    model = PPO(
        "MlpPolicy",
        env,
        n_steps=2048,
        batch_size=256,
        gamma=0.99,
        gae_lambda=0.95,
        learning_rate=3e-4,
        ent_coef=0.01,
        policy_kwargs={"net_arch": [64, 64]},
        verbose=1,
        seed=args.seed,
    )
    try:
        model.learn(total_timesteps=args.steps)
        if args.out:
            model.save(args.out)
            print("模型已保存:", args.out)
        if args.export:
            from export_policy import from_sb3
            from_sb3(model, args.export)
            print("权重已导出:", args.export)
    finally:
        env.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
