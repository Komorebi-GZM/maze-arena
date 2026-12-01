#!/usr/bin/env bash
# 一键跑 headless 自检：先 import（注册 class_name），再运行测试场景。
# 成功条件：Godot 退出码 0 且 无 SCRIPT ERROR 且 无对象泄漏 且 断言数 > 0 且 0 failed。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."

"$GODOT" --headless --path . --import >/dev/null 2>&1

LOG=$(mktemp -t maze_arena_tests)
trap 'rm -f "$LOG"' EXIT

timeout 120 "$GODOT" --headless --path . --quit-after 1200 res://tools/tests.tscn >"$LOG" 2>&1
RC=$?

grep -vE "Could not create directory|Error attempting to create data dir|Failed to open log file|ensure_user_data_dir|rotate_file|make_dir_recursive|dir_access\.cpp|os\.cpp:|logger\.cpp" "$LOG"

[ "$RC" -eq 0 ] || { echo "FAIL: godot 退出码 $RC（124 = 超时/挂起）"; exit 1; }
grep -q "SCRIPT ERROR" "$LOG" && { echo "FAIL: 输出中存在 SCRIPT ERROR"; exit 1; }
grep -q "ObjectDB instances leaked" "$LOG" && { echo "FAIL: 存在对象泄漏"; exit 1; }

CHECKS=$(grep -oE "^[0-9]+ checks" "$LOG" | tail -1 | cut -d' ' -f1)
FAILED=$(grep -oE "[0-9]+ failed" "$LOG" | tail -1 | cut -d' ' -f1)
[ -n "${CHECKS:-}" ] && [ "$CHECKS" -gt 0 ] || { echo "FAIL: 没有任何断言执行"; exit 1; }
[ "${FAILED:-1}" = "0" ] || { echo "FAIL: $FAILED 项断言失败"; exit 1; }
echo "OK: $CHECKS checks, 0 failed"
