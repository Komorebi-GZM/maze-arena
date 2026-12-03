#!/usr/bin/env bash
# Run on the remote training machine; this script never commits or pushes.
set -euo pipefail
cd "$(dirname "$0")/../.."

python="${TRAIN_PYTHON:-.venv-train/bin/python}"
model=teams/alpha/ppo.zip
policy=teams/alpha/policy.json
if ! command -v "$python" >/dev/null 2>&1; then
    printf '找不到训练 Python：%s；请先配置 .venv-train 或 TRAIN_PYTHON。\n' "$python" >&2
    exit 2
fi

"$python" -c 'import stable_baselines3, gymnasium'
bash tools/launch.sh check --config=teams/final.json --quiet

# v0.2.4 的 train_ppo.py --export 把模型对象当成 ZIP 路径。单独导出。
"$python" examples/rl/train_ppo.py --team=0 --size=25 \
    --opponent-scene=res://teams/charlie/tank.tscn --steps=400000 --out "$model"

# 在验证通过前不覆盖现有比赛权重。
tmp_policy="$(mktemp teams/alpha/.policy-r2.XXXXXX)"
trap 'rm -f -- "$tmp_policy"' EXIT
"$python" examples/rl/export_policy.py --from-sb3 "$model" --out "$tmp_policy"
"$python" - "$tmp_policy" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as stream:
    policy = json.load(stream)
if (policy.get("obs_size"), policy.get("action_size")) != (33, 4):
    raise SystemExit("ALPHA 需要 33 维观测、4 维动作，未替换比赛权重")
PY
bash tools/launch.sh policy --policy="$tmp_policy"
mv -- "$tmp_policy" "$policy"

printf '\nR2 权重已导出。policy_weight 仍保持原值；改动混入比例后必须重跑官方验收。\n'
