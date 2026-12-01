#!/usr/bin/env bash
# 一键跑 headless 自检：先 import（注册 class_name），再运行测试场景。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."

"$GODOT" --headless --path . --import >/dev/null 2>&1

LOG=$(mktemp -t maze_arena_tests)
if ! timeout 90 "$GODOT" --headless --path . --quit-after 1200 res://tools/tests.tscn >"$LOG" 2>&1; then
	:
fi
grep -vE "Could not create directory|Error attempting to create data dir|Failed to open log file|ensure_user_data_dir|rotate_file|make_dir_recursive|dir_access\.cpp|os\.cpp:|logger\.cpp" "$LOG"
grep -q ", 0 failed" "$LOG" && ! grep -q "SCRIPT ERROR" "$LOG"
