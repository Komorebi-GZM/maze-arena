#!/usr/bin/env python3
"""delta 训练脚本（只放在 teams/delta/，不改共用 examples/）。
与 examples/rl/train_ppo.py 相同的桥/奖励/超参；唯一区别：
共用环境的 info 里有个 int 型 "episode" 键，会被 SB3 误当成 Monitor 的回合统计而崩溃，
这里在 info 里把它改名成 "episode_idx"。多图：每次 reset 用不同 seed 换图。
用法（项目根目录）：
  python3 teams/delta/train.py --steps 200000 --out teams/delta/ppo.zip --export teams/delta/policy.json
"""
import argparse, os, sys, random
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "examples", "rl"))
import gymnasium as gym
from godot_env import Sb3GodotEnv
from stable_baselines3 import PPO
from stable_baselines3.common.monitor import Monitor


class Clean(gym.Wrapper):
    def __init__(self, env, random_maps=True):
        super().__init__(env)
        self.random_maps = random_maps

    def reset(self, **kw):
        if self.random_maps:
            kw["seed"] = random.randint(1, 10**6)
        obs, info = self.env.reset(**kw)
        info.pop("episode", None)
        return obs, info

    def step(self, a):
        obs, r, te, tr, info = self.env.step(a)
        info["episode_idx"] = info.pop("episode", 0)
        return obs, r, te, tr, info


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--steps", type=int, default=200_000)
    ap.add_argument("--port", type=int, default=11008)
    ap.add_argument("--out", default="")
    ap.add_argument("--export", default="")
    ap.add_argument("--seed", type=int, default=0)
    a = ap.parse_args()
    env = Monitor(Clean(Sb3GodotEnv(port=a.port, repeat=4, seed=a.seed)))
    model = PPO("MlpPolicy", env, n_steps=2048, batch_size=256, gamma=0.99, gae_lambda=0.95,
                learning_rate=3e-4, ent_coef=0.01, policy_kwargs={"net_arch": [64, 64]},
                verbose=1, seed=a.seed)
    model.learn(total_timesteps=a.steps)
    if a.out:
        model.save(a.out)
    if a.export:
        from export_policy import from_sb3
        from_sb3(a.out, a.export)
    env.close()


if __name__ == "__main__":
    main()
