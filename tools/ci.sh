#!/usr/bin/env bash
# CI 入口：一条命令跑完"能交给别人用"的全部检查。
#   1) import（注册 class_name）
#   2) 四套 headless 断言
#   3) 地图清单确定性（同 seed 两次必须一致）
#   4) 坦克提交自查 + 冒烟对局
# 任何一步失败即退出码非 0。CI 上直接调它即可。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."

FAIL=0
step() { echo; echo "===== $* ====="; }

step "import"
"$GODOT" --headless --path . --import >/dev/null 2>&1 || { echo "FAIL: import"; exit 1; }

step "断言（四套）"
bash tools/run_tests.sh || FAIL=1

step "地图清单确定性"
h1=$("$GODOT" --headless --path . res://tools/arena_cli.tscn -- --seed=1523657305 --quiet 2>/dev/null | grep '^ARENA_JSON ' | md5 -q)
h2=$("$GODOT" --headless --path . res://tools/arena_cli.tscn -- --seed=1523657305 --quiet 2>/dev/null | grep '^ARENA_JSON ' | md5 -q)
if [ -z "$h1" ] || [ "$h1" != "$h2" ]; then
	echo "FAIL: 同 seed 两次清单不一致（$h1 vs $h2）"; FAIL=1
else
	echo "OK: 清单一致 $h1"
fi

step "坦克提交自查"
if bash tools/launch.sh check --config=teams/example/match.json --quiet 2>/dev/null | grep -q '"ok":true'; then
	echo "OK: 示例配置全部部署成功"
else
	echo "FAIL: 示例配置自查未通过"; FAIL=1
fi

step "脚手架（new_team.sh 生成的队伍能直接上场）"
rm -rf teams/citest
if bash tools/new_team.sh citest >/dev/null 2>&1; then
	"$GODOT" --headless --path . --import >/dev/null 2>&1
	if bash tools/launch.sh check --config=teams/citest/match.json --quiet 2>/dev/null | grep -q '"ok":true'; then
		echo "OK: 脚手架 → 自查通过"
	else
		echo "FAIL: 脚手架生成的队伍上不了场"; FAIL=1
	fi
else
	echo "FAIL: new_team.sh 执行失败"; FAIL=1
fi
rm -rf teams/citest

step "夺点端到端（能动的车占点 → 得分 → 判胜）"
if bash tools/launch.sh match --config=tools/fixtures/capture_demo.json --quiet 2>/dev/null | grep -q '"winner_team":0'; then
	echo "OK: 占点方被判胜"
else
	echo "FAIL: 夺点端到端未通过"; FAIL=1
fi

step "冒烟对局"
if bash tools/launch.sh match --config=teams/example/match.json --quiet 2>/dev/null | grep -q '"schema":1'; then
	echo "OK: 冒烟对局跑通"
else
	echo "FAIL: 冒烟对局失败"; FAIL=1
fi

echo
[ "$FAIL" -eq 0 ] && echo "CI OK" || echo "CI FAILED"
exit "$FAIL"
