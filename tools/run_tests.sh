#!/usr/bin/env bash
# 一键跑 headless 自检：先 import（注册 class_name），再依次运行竞技场 / 对抗规则 / 坦克参数 / 比赛层四套断言。
# 成功条件：四套都退出码 0、无 SCRIPT ERROR/对象泄漏、断言数 > 0、0 failed。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."

# macOS 不自带 GNU timeout：有就用，没有就裸跑（会不会挂住靠 --quit-after 兜底）
TIMEOUT_BIN=""
for c in timeout gtimeout; do
	if command -v "$c" >/dev/null 2>&1; then TIMEOUT_BIN="$c"; break; fi
done
run_godot() {
	local secs="$1"; shift
	if [ -n "$TIMEOUT_BIN" ]; then "$TIMEOUT_BIN" "$secs" "$GODOT" "$@"; else "$GODOT" "$@"; fi
}

"$GODOT" --headless --path . --import >/dev/null 2>&1

FAILED=0
run_suite() {
	local scene="$1" label="$2"
	local log rc checks failed
	log=$(mktemp -t maze_arena_tests)
	run_godot 180 --headless --path . --fixed-fps 60 --quit-after 40000 "$scene" >"$log" 2>&1
	rc=$?
	echo "----- $label -----"
	grep -vE "Could not create directory|Error attempting to create data dir|Failed to open log file|ensure_user_data_dir|rotate_file|make_dir_recursive|dir_access\.cpp|os\.cpp:|logger\.cpp" "$log"
	if [ "$rc" -ne 0 ]; then echo "FAIL($label): godot 退出码 $rc（124=超时/挂起）"; FAILED=1; fi
	if grep -q "SCRIPT ERROR" "$log"; then echo "FAIL($label): 存在 SCRIPT ERROR"; FAILED=1; fi
	if grep -q "ObjectDB instances leaked" "$log"; then echo "FAIL($label): 存在对象泄漏"; FAILED=1; fi
	if ! grep -q "^SUITE_DONE" "$log"; then
		echo "FAIL($label): 未跑到结尾（SUITE_DONE 缺失，可能被提前掐断/协程没 await）"
		FAILED=1
	fi
	checks=$(grep -oE "^[0-9]+ checks" "$log" | tail -1 | cut -d' ' -f1)
	failed=$(grep -oE "[0-9]+ failed" "$log" | tail -1 | cut -d' ' -f1)
	if [ -z "${checks:-}" ] || [ "$checks" -le 0 ] 2>/dev/null; then echo "FAIL($label): 没有任何断言执行"; FAILED=1; fi
	# 自洽性：打印出来的 PASS/FAIL 行数必须等于汇总里的断言数。
	# 这条能抓住"协程没 await，汇总先打印、后续断言在汇总之后才跑"的假绿。
	local printed
	printed=$(grep -cE "^  (PASS|FAIL)" "$log")
	if [ -n "${checks:-}" ] && [ "$printed" -ne "$checks" ] 2>/dev/null; then
		echo "FAIL($label): 汇总说 $checks 项，实际打印 $printed 行（测试被提前汇总）"
		FAILED=1
	fi
	if [ "${failed:-1}" != "0" ]; then echo "FAIL($label): $failed 项断言失败"; FAILED=1; fi
	rm -f "$log"
}

run_suite "res://tools/tests.tscn" "竞技场"
run_suite "res://tools/combat_tests.tscn" "对抗规则"
run_suite "res://tools/tank_tests.tscn" "坦克参数"
run_suite "res://tools/match_tests.tscn" "比赛层"

[ "$FAILED" -eq 0 ] && echo "OK: 四套断言全部通过" || echo "FAILED"
exit "$FAILED"
