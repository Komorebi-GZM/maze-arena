#!/usr/bin/env bash
# 场地交付入口：一个命令覆盖「图形启动 / 无头清单 / 自检」三种交付方式。
#
#   bash tools/launch.sh                     # 图形启动（Godot 编辑器外的独立运行）
#   bash tools/launch.sh headless --seed=42 --json=/tmp/arena.json
#   bash tools/launch.sh match --config=teams/match.json   # 打一局
#   bash tools/launch.sh check --config=teams/match.json   # 只校验部署
#   bash tools/launch.sh bridge --port=11008 # 起训练桥（给 Python 侧连）
#   bash tools/launch.sh policy --policy=teams/alpha/policy.json   # 校验训练权重
#   bash tools/launch.sh test                # 全部 headless 断言
#   bash tools/launch.sh standings --dir=results/x --out=results/x/s  # 汇总排名
#
# 可用环境变量：
#   GODOT=/path/to/Godot   # 覆盖引擎可执行文件
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.."

MODE="${1:-gui}"
[ "$#" -gt 0 ] && shift

if [ ! -x "$GODOT" ] && ! command -v "$GODOT" >/dev/null 2>&1; then
	echo "找不到 Godot 可执行文件：$GODOT（用 GODOT=... 指定）" >&2
	exit 2
fi

# 首次运行（或清过 .godot）需要先 import，否则 class_name 全局类不可用。
# 冷导入要处理 32 MB 的 2K 贴图与 HDRI，实测约 5 分钟，只需一次。
# 想跳过（确认缓存已存在时）：MAZE_ARENA_SKIP_IMPORT=1
ensure_import() {
	if [ "${MAZE_ARENA_SKIP_IMPORT:-0}" = "1" ]; then
		return 0
	fi
	if [ ! -f .godot/global_script_class_cache.cfg ]; then
		local t0 t1
		t0=$(date +%s)
		echo "首次运行：导入资源（约 5 分钟，只需一次；之后是秒级）…"
		"$GODOT" --headless --path . --import >/dev/null 2>&1
		t1=$(date +%s)
		echo "导入完成，用时 $((t1 - t0)) s"
	fi
}

case "$MODE" in
	gui)
		ensure_import
		exec "$GODOT" --path . "$@"
		;;
	match|battle)
		ensure_import
		# --fixed-fps 关掉实时同步：20 s 对局 ≈ 0.8 s 墙钟（比实时快 20 倍以上）
		exec "$GODOT" --headless --fixed-fps 60 --path . res://tools/match_cli.tscn -- "$@"
		;;
	check|verify)
		ensure_import
		exec "$GODOT" --headless --fixed-fps 60 --path . res://tools/match_cli.tscn -- --check "$@"
		;;
	policy)
		ensure_import
		exec "$GODOT" --headless --path . res://tools/check_policy.tscn -- "$@"
		;;
	standings|rank)
		ensure_import
		exec "$GODOT" --headless --path . res://tools/standings.tscn -- "$@"
		;;
	bridge)
		ensure_import
		exec "$GODOT" --headless --fixed-fps 60 --path . res://tools/rl_bridge.tscn -- "$@"
		;;
	headless|manifest)
		ensure_import
		exec "$GODOT" --headless --path . res://tools/arena_cli.tscn -- "$@"
		;;
	test)
		exec bash tools/run_tests.sh "$@"
		;;
	-h|--help|help)
		sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
		;;
	*)
		echo "未知模式：$MODE（可选 gui / headless / match / check / bridge / policy / test / help）" >&2
		exit 2
		;;
esac
