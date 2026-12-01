#!/usr/bin/env python3
"""把训练好的 MLP 权重导出成 `tank/rl/mlp_policy.gd` 能读的 JSON。

三种来源：
    --from-json  weights.json       原样校验+规范化（任何框架自己产出的也行）
    --from-sb3   ppo.zip            从 SB3 模型里抽 actor 的 MLP（需要 torch）
    --from-npz   policy.npz         从 numpy 数组（需要 numpy）

JSON 格式：
    {"obs_size":33, "action_size":4,
     "layers":[{"w":[[...],[...]], "b":[...]}, ...]}

约定：每层后都过 tanh（隐藏层是激活，最后一层是动作压缩，与 SB3 的 squash 一致）。
"""

import argparse
import json
import sys


def _normalize(data):
    obs_size = int(data["obs_size"])
    action_size = int(data.get("action_size", 4))
    layers = data["layers"]
    prev = obs_size
    out = []
    for i, layer in enumerate(layers):
        w = layer["w"]
        b = layer["b"]
        if len(w) != len(b):
            raise ValueError(f"第 {i} 层 w/b 行数不一致")
        for row in w:
            if len(row) != prev:
                raise ValueError(f"第 {i} 层某行长度 {len(row)} != {prev}")
        out.append({"w": [[float(v) for v in row] for row in w],
                    "b": [float(v) for v in b]})
        prev = len(b)
    if prev != action_size:
        raise ValueError(f"输出维度 {prev} != action_size {action_size}")
    return {"obs_size": obs_size, "action_size": action_size, "layers": out}


def from_json(src, dst):
    with open(src, encoding="utf-8") as f:
        data = _normalize(json.load(f))
    with open(dst, "w", encoding="utf-8") as f:
        json.dump(data, f)
    print(f"{src} → {dst}（{len(data['layers'])} 层，obs={data['obs_size']}，act={data['action_size']}）")
    return data


def _layers_from_sequential(module):
    """把 nn.Sequential 里的 Linear 抽出来（忽略激活，统一按 tanh 处理）。"""
    layers = []
    for m in module:
        weight = getattr(m, "weight", None)
        if weight is None:
            continue
        layers.append({"w": weight.detach().cpu().tolist(),
                       "b": m.bias.detach().cpu().tolist()})
    return layers


def from_sb3(zip_path, dst):
    from stable_baselines3 import PPO  # noqa: F401  只为确认环境可用
    model = PPO.load(zip_path)
    policy = model.policy
    layers = _layers_from_sequential(policy.mlp_extractor.policy_net)
    net = policy.action_net
    layers.append({"w": net.weight.detach().cpu().tolist(),
                   "b": net.bias.detach().cpu().tolist()})
    data = _normalize({
        "obs_size": int(model.observation_space.shape[0]),
        "action_size": int(model.action_space.shape[0]),
        "layers": layers,
    })
    with open(dst, "w", encoding="utf-8") as f:
        json.dump(data, f)
    print(f"{zip_path} → {dst}（{len(data['layers'])} 层）")


def from_npz(npz_path, dst):
    import numpy as np
    z = np.load(npz_path)
    names = sorted(k for k in z.files if k.endswith("_w"))
    layers = [{"w": z[n].tolist(), "b": z[n.replace("_w", "_b")].tolist()} for n in names]
    data = _normalize({"obs_size": z[names[0]].shape[1],
                       "action_size": z[names[-1]].shape[0], "layers": layers})
    with open(dst, "w", encoding="utf-8") as f:
        json.dump(data, f)
    print(f"{npz_path} → {dst}（{len(data['layers'])} 层）")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--from-json")
    ap.add_argument("--from-sb3")
    ap.add_argument("--from-npz")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    if a.from_json:
        from_json(a.from_json, a.out)
    elif a.from_sb3:
        from_sb3(a.from_sb3, a.out)
    elif a.from_npz:
        from_npz(a.from_npz, a.out)
    else:
        ap.error("需要 --from-json / --from-sb3 / --from-npz 之一")
    sys.exit(0)
