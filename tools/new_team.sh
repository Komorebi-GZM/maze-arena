#!/usr/bin/env bash
# 给一支队伍（或一个 AI）生成可跑的最小工程：脚本 + 场景 + 参数 + 比赛配置。
#
#   bash tools/new_team.sh alpha
#
# 生成后：
#   bash tools/launch.sh check --config=teams/alpha/match.json   # 能不能上场
#   bash tools/launch.sh match --config=teams/alpha/match.json   # 打一局
#   python3 examples/rl/evaluate.py --config=teams/alpha/match.json --seeds 1-10
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="${1:-}"
if [ -z "$NAME" ]; then
	echo "用法: bash tools/new_team.sh <队名>   （例如 alpha）" >&2
	exit 2
fi
if ! [[ "$NAME" =~ ^[a-z][a-z0-9_-]{1,23}$ ]]; then
	echo "队名只能用 2–24 位小写字母/数字/下划线/短横线，且以字母开头" >&2
	exit 2
fi

DIR="teams/$NAME"
if [ -e "$DIR" ]; then
	echo "$DIR 已存在，不覆盖。换个名字或先删掉它。" >&2
	exit 1
fi

mkdir -p "$DIR"

cat > "$DIR/tank.gd" <<EOF
extends TankAgent

## $NAME 的作战逻辑。**只改这个文件里的 _decide()**（参数改 spec.tres）。
## 协议与观测字段见 docs/match-entry.md；可调 API 见 docs/api-surface.md。
##
## obs 里最常用：
##   obs["rays"]                        前向射线，0 = 贴脸，1 = 通畅
##   obs["contact"]                     {} 或 {distance, bearing_sin, bearing_cos}（sin>0 在右边）
##   obs["objective"]                   {distance, bearing_sin, bearing_cos, inside, owner_team, state, progress}
##   obs["combat"]                      {alive, hull, turret, track, can_fire, cooldown_remaining, ...}
##
## 返回 TankControl.action(throttle, steer, turret, fire, weapon)：
##   throttle>0 前进 / steer>0 右转 / turret>0 炮塔右转 / weapon: "ap"|"heat"|"mg"

func _decide(obs: Dictionary) -> Dictionary:
	# TODO: 你的算法。下面是"能跑但什么都不做"的起点。
	return TankControl.idle()
EOF

cat > "$DIR/tank.tscn" <<EOF
[gd_scene load_steps=3 format=3]

[ext_resource type="Script" path="res://teams/$NAME/tank.gd" id="1"]
[ext_resource type="Resource" path="res://teams/$NAME/spec.tres" id="2"]

[node name="${NAME}Tank" type="CharacterBody3D"]
script = ExtResource("1")
spec = ExtResource("2")
EOF

if [ -f teams/example/light_tank.tres ]; then
	sed "s/^id = .*/id = \"${NAME}_a\"/" teams/example/light_tank.tres > "$DIR/spec.tres"
else
	echo "缺少 teams/example/light_tank.tres，跳过参数文件（将使用 TankSpec 默认值）" >&2
fi

cat > "$DIR/match.json" <<EOF
{
  "schema": 1,
  "seed": 20260101,
  "duration_sec": 60,
  "maze": { "size": 21 },
  "rules": {
    "rounds": 1,
    "round_sec": 60,
    "capture_sec": 4,
    "hold_break_credit": 0.25,
    "tiebreak_enabled": true,
    "tiebreak_cascade": true
  },
  "teams": [
    { "name": "$NAME", "color": "#5b8dd6", "units": ["res://teams/$NAME/tank.tscn"] },
    { "name": "Bravo",   "color": "#d6945b", "units": ["res://teams/_template/tank_template.tscn"] },
    { "name": "Charlie", "color": "#6fb37a", "units": ["res://teams/_template/tank_template.tscn"] },
    { "name": "Delta",   "color": "#b06fa8", "units": ["res://teams/_template/tank_template.tscn"] }
  ]
}
EOF

cat > "$DIR/README.md" <<EOF
# 队伍：$NAME

| 文件 | 作用 | 能不能改 |
|---|---|---|
| \`tank.gd\` | **作战逻辑**（\`_decide\`） | 随便改 |
| \`spec.tres\` | **坦克参数**（速度/防护/火力/感知/外形） | 随便改，但必须过 TankLimits |
| \`tank.tscn\` | 把上面两个接起来 | 一般不用动 |
| \`match.json\` | 比赛配置（本队占 0 号位） | 只改属于你的那一行 |

## 三条命令

\`\`\`bash
bash tools/launch.sh check --config=teams/$NAME/match.json      # 能不能上场（秒级）
bash tools/launch.sh match --config=teams/$NAME/match.json      # 打一局，看比分
python3 examples/rl/evaluate.py --config=teams/$NAME/match.json --seeds 1-10   # 十局胜率
\`\`\`

## 红线

- 不改 \`arena/**\` 与 \`tank/**\`（场地与骨架，四队共用）
- 不改别人的 \`teams/<别队>/**\`
- 不在 \`_decide\` 里遍历场景树/读 \`arena.grid\`（评测会被查）

具体规则、观测字段、比分口径：[docs/match-entry.md](../../docs/match-entry.md)；
只查函数签名：[docs/api-surface.md](../../docs/api-surface.md)。
EOF

echo "已生成 $DIR/："
ls -1 "$DIR" | sed 's/^/  /'
echo
echo "下一步："
echo "  bash tools/launch.sh check --config=$DIR/match.json"
echo "  bash tools/launch.sh match --config=$DIR/match.json"
