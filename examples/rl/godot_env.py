#!/usr/bin/env python3
"""Godot 训练桥的 Python 客户端（**只用标准库**，不需要 numpy）。

    from godot_env import GodotTankEnv
    env = GodotTankEnv(port=11008, repeat=4)      # 自动拉起 headless Godot
    obs, info = env.reset(seed=0)
    obs, r, term, trunc, info = env.step([0.6, 0.0, 0.0, 0])
    env.close()

接口与 `tank/rl/tank_env.gd` 一一对应：
    reset() -> (obs, info)
    step(a) -> (obs, reward, terminated, truncated, info)

要接 SB3 就用 `Sb3GodotEnv`（需要 `pip install stable-baselines3 gymnasium`）；
不接 SB3 也能用：随机策略 / CMA-ES / 自己写的优化器都只需要 reset/step。
"""

import json
import os
import random
import socket
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFAULT_GODOT = os.environ.get("GODOT", "/Applications/Godot.app/Contents/MacOS/Godot")


class GodotTankEnv:
    """一条到 Godot 桥的连接 = 一台学习用坦克。"""

    def __init__(self, port=11008, repeat=4, seed=0, team=0, godot=None,
                 auto_launch=True, host="127.0.0.1", quiet=True, extra_args=None,
                 spawn=None, opponent_scene=None, size=None):
        self.port = int(port)
        self.host = host
        self.action_size = 4
        self.observation_size = 0
        self._proc = None
        self._sock = None
        self._file = None
        if auto_launch:
            godot = godot or DEFAULT_GODOT
            args = [godot, "--headless", "--fixed-fps", "60", "--path", ROOT,
                    "res://tools/rl_bridge.tscn", "--",
                    f"--port={self.port}", f"--repeat={repeat}",
                    f"--seed={seed}", f"--team={team}"]
            # 出生位默认 = team（与比赛同一 slot）；显式 spawn 才覆盖
            if spawn is not None:
                args.append(f"--spawn={int(spawn)}")
            if size is not None:
                args.append(f"--size={int(size)}")
            if opponent_scene:
                args.append(f"--opponent_scene={opponent_scene}")
            args.extend(extra_args or [])
            out = subprocess.DEVNULL if quiet else None
            self._proc = subprocess.Popen(args, stdout=out, stderr=out)
        self._connect()

    # ---------- 连接 ----------

    def _connect(self, timeout=60.0):
        deadline = time.time() + timeout
        last = None
        while time.time() < deadline:
            try:
                self._sock = socket.create_connection((self.host, self.port), timeout=10)
                self._sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                self._file = self._sock.makefile("rwb", 0)
                return
            except OSError as exc:      # 端口还没起来
                last = exc
                time.sleep(0.2)
        raise RuntimeError(f"连不上 Godot 桥 {self.host}:{self.port}（{last}）。"
                           f"先手动跑 tools/launch.sh bridge 看报错。")

    def _call(self, payload):
        self._file.write((json.dumps(payload) + "\n").encode())
        line = self._file.readline()
        if not line:
            raise RuntimeError("桥断开了（Godot 进程退出？）")
        reply = json.loads(line)
        if "error" in reply:
            raise RuntimeError(f"桥返回错误: {reply['error']}")
        return reply

    # ---------- gym 语义 ----------

    @staticmethod
    def _sanitize(reply):
        """Godot 侧 info 里有 int 型 "episode"，SB3 的 Monitor 会把它当回合统计而崩。
        这里改名成 "episode_index"：数值不丢，SB3 也不会误判。"""
        info = reply.get("info")
        if isinstance(info, dict) and "episode" in info:
            info["episode_index"] = info.pop("episode")
        return reply

    def reset(self, seed=None):
        reply = self._sanitize(self._call({"cmd": "reset", "seed": -1 if seed is None else int(seed)}))
        obs = reply["obs"]
        self.observation_size = len(obs)
        return obs, reply.get("info", {})

    def step(self, action):
        if hasattr(action, "tolist"):
            action = action.tolist()
        reply = self._sanitize(self._call({"cmd": "step", "action": [float(x) for x in list(action)[:4]]}))
        return (reply["obs"], float(reply["reward"]),
                bool(reply["terminated"]), bool(reply["truncated"]), reply.get("info", {}))

    def close(self):
        try:
            if self._file is not None:
                self._file.write((json.dumps({"cmd": "close"}) + "\n").encode())
                self._file.readline()
        except Exception:
            pass
        for closeable in (self._file, self._sock):
            try:
                if closeable is not None:
                    closeable.close()
            except Exception:
                pass
        self._file = None
        self._sock = None
        if self._proc is not None:
            try:
                self._proc.wait(timeout=5)
            except Exception:
                self._proc.kill()
            self._proc = None

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        self.close()


def random_policy(step, rng=None):
    rng = rng or random
    return [rng.uniform(-1, 1) for _ in range(3)] + [1.0 if rng.random() < 0.15 else 0.0]


def smoke(steps=200, port=11008, repeat=4):
    """不装任何 ML 库也能跑的连通性/吞吐自检。"""
    env = GodotTankEnv(port=port, repeat=repeat)
    try:
        obs, info = env.reset(seed=0)
        print(f"观测维度 {len(obs)}，动作 4 维，repeat={repeat}")
        total, episodes = 0.0, 1
        t0 = time.time()
        for i in range(steps):
            obs, reward, terminated, truncated, info = env.step(random_policy(i))
            total += reward
            if terminated or truncated:
                obs, info = env.reset(seed=0)
                episodes += 1
        dt = time.time() - t0
        ticks = steps * repeat
        print(f"{steps} 步 / {episodes} 局 / {dt:.1f}s → {steps / dt:.0f} 决策每秒, "
              f"{ticks / dt:.0f} 物理帧每秒（本机，非 4060）")
        print(f"累计奖励 {total:.2f}，最后 info: {info.get('hull')} HP, "
              f"击伤 {info.get('damage_dealt')}")
    finally:
        env.close()


# ---------- SB3 适配（可选） ----------

try:                                    # 只有装了 gymnasium 才会注册
    import gymnasium as gym
    from gymnasium import spaces

    class Sb3GodotEnv(gym.Env):
        """SB3 直接可用：`PPO("MlpPolicy", Sb3GodotEnv())`。"""

        metadata = {"render_modes": []}

        def __init__(self, port=11008, repeat=4, seed=0, team=0, spawn=None,
                     size=None, opponent_scene=None):
            super().__init__()
            self._env = GodotTankEnv(port=port, repeat=repeat, seed=seed, team=team,
                                     spawn=spawn, size=size,
                                     opponent_scene=opponent_scene)
            obs, _ = self._env.reset(seed=0)
            self.action_space = spaces.Box(-1.0, 1.0, (4,), dtype="float32")
            self.observation_space = spaces.Box(-3.0, 3.0, (len(obs),), dtype="float32")
            self._obs = obs

        def reset(self, *, seed=None, options=None):
            obs, info = self._env.reset(seed=seed or 0)
            self._obs = obs
            return obs, info

        def step(self, action):
            obs, reward, terminated, truncated, info = self._env.step(action)
            self._obs = obs
            return obs, reward, terminated, truncated, info

        def close(self):
            self._env.close()

except ImportError:                     # 没装 gymnasium：照样能用 GodotTankEnv
    Sb3GodotEnv = None


if __name__ == "__main__":
    smoke(steps=int(sys.argv[1]) if len(sys.argv) > 1 else 200)
