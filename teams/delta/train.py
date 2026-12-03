#!/usr/bin/env python3
"""delta 训练脚本（只放在 teams/delta/，不改共用 examples/）。

与 examples/rl/train_ppo.py 的超参 / 奖励 / 桥一致，区别：
  1. 共用环境 info 里有个 int 型 "episode" 键，会被 SB3 误当成 Monitor 的回合统计而崩溃，
     这里在 info 里改名成 "episode_idx"。
  2. 多图：每次 reset 用不同 seed 换图（--no-random-maps 可关）。
  3. 出生位 = --team（delta 是 3，与比赛同一 slot），对手默认放 alpha（对角 slot）。
     v0.2.4 之前的旧版没有这两项，R1 就是因为单机无对手、出生位错而训崩的。

用法（项目根目录，远程机器上用 .venv-train）：
  .venv-train/bin/python teams/delta/train.py --steps 400000 --team 3 \
      --opponent-scene res://teams/alpha/tank.tscn \
      --out teams/delta/ppo.zip --export teams/delta/policy.json

训完不要改 tank.gd 的启发式主控；policy_weight 的选择在 tank.gd 的 POLICY_WEIGHT 里做。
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
    ap.add_argument("--steps", type=int, default=400_000)
    ap.add_argument("--port", type=int, default=11008)
    ap.add_argument("--repeat", type=int, default=4)
    ap.add_argument("--team", type=int, default=3, help="0..3，delta = 3，决定出生 slot")
    ap.add_argument("--spawn", type=int, default=None, help="手改出生 slot（默认 = team）")
    ap.add_argument("--size", type=int, default=25, help="迷宫边长（官方 25）")
    ap.add_argument("--opponent-scene", default="res://teams/alpha/tank.tscn",
                    help="对角 slot 的对手真车（空串 = 无对手，不推荐）")
    ap.add_argument("--no-random-maps", action="store_true")
    ap.add_argument("--out", default="teams/delta/ppo.zip")
    ap.add_argument("--export", default="teams/delta/policy.json")
    ap.add_argument("--seed", type=int, default=0)
    a = ap.parse_args()

    env = Monitor(Clean(
        Sb3GodotEnv(port=a.port, repeat=a.repeat, seed=a.seed, team=a.team,
                    spawn=a.spawn, size=a.size,
                    opponent_scene=a.opponent_scene or None),
        random_maps=not a.no_random_maps))
    model = PPO("MlpPolicy", env, n_steps=2048, batch_size=256, gamma=0.99, gae_lambda=0.95,
                learning_rate=3e-4, ent_coef=0.01, policy_kwargs={"net_arch": [64, 64]},
                verbose=1, seed=a.seed)
    model.learn(total_timesteps=a.steps)
    if a.out:
        model.save(a.out)
    if a.export:
        from export_policy import from_sb3
        from_sb3(a.out, a.export)     # from_sb3 接收的是 .zip 路径
    env.close()


if __name__ == "__main__":
    main()
