#!/usr/bin/env bash
# 工作区清理：把「可再生的缓存」和「重复副本」分类列出；默认只报告，不删。
#
#   bash tools/clean_workspace.sh                     # 只报告（dry-run）
#   bash tools/clean_workspace.sh --apply             # 删缓存 + 已存档的投放目录
#   bash tools/clean_workspace.sh --apply --godot     # 连 .godot 导入缓存一起删（下次跑要重导入 ~100 s）
#   bash tools/clean_workspace.sh --apply --dist      # 连 dist/*.zip 一起删（可用 git archive 重生成）
#   bash tools/clean_workspace.sh --apply --gc        # 顺手 git gc --prune=now（清掉 force-retag 的悬空对象）
#
# 投放目录 participant/ 自 v0.2.3 起废弃（见 docs/layout.md），此脚本只做兜底结转。
# 安全线：只有 archive/submissions/<TEAM>/ 与投放目录逐字节一致时，才允许删该投放目录；
#         participant/CHARLIE、participant/DELTA 这类还在写的目录不会被碰。
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

APPLY=0; DO_GODOT=0; DO_DIST=0; DO_GC=0
for a in "$@"; do
	case "$a" in
		--apply) APPLY=1 ;;
		--godot) DO_GODOT=1 ;;
		--dist) DO_DIST=1 ;;
		--gc) DO_GC=1 ;;
		-h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "未知参数 $a" >&2; exit 2 ;;
	esac
done

human() { du -sh "$1" 2>/dev/null | awk '{print $1}'; }
TOTAL=0
note() { printf "  %-46s %-7s %s\n" "$1" "$(human "$1")" "$2"; }
act() {
	local path="$1"
	[ -e "$path" ] || return 0
	if [ "$APPLY" = "1" ]; then
		rm -rf "$path" && echo "    删除 $path"
	else
		echo "    将删除 $path（加 --apply 才执行）"
	fi
}

echo "===== 1. 可再生缓存 ====="
[ -d examples/rl/__pycache__ ] && note examples/rl/__pycache__ "Python 缓存，删了自动重建"
[ -d .shot ] && note .shot "开发截图草稿（其中 4 张与 docs/ 逐字节重复）"
[ -d .godot ] && note .godot "Godot 导入缓存（删后首次运行需重导入 ~100 s）"

echo
echo "===== 2. 重复副本（与仓库内容重复） ====="
for pair in ALPHA:alpha BRAVO:bravo CHARLIE:charlie DELTA:delta; do
	TAG="${pair%%:*}"; ID="${pair##*:}"
	SRC="participant/$TAG"
	ARC="archive/submissions/$TAG"
	[ -d "$SRC" ] || continue
	if [ ! -d "$ARC" ]; then
		note "$SRC" "未存档 → 跳过（可能还在写）"
		continue
	fi
	MISMATCH=0
	for f in spec.tres tank.gd policy.json REPORT.md match.json; do
		# 修复快照优先（fixes/*-<文件名>），否则用首次存档
		REF="$(ls "$ARC/fixes/"*"-${f}" 2>/dev/null | tail -1)"
		[ -n "$REF" ] || REF="$ARC/$f"
		[ -f "$REF" ] || continue
		[ "$(shasum -a 256 "$REF" | cut -c1-64)" = "$(shasum -a 256 "$SRC/teams/$ID/$f" | cut -c1-64)" ] || MISMATCH=1
	done
	if [ "$MISMATCH" = "0" ]; then
		note "$SRC" "已存档且逐字节一致"
	else
		note "$SRC" "存档与投放不一致 → 跳过，先核对"
	fi
done
[ -d dist ] && note dist "交付用 zip（可由 git archive 重建）"

echo
echo "===== 3. git 对象 ====="
git count-objects -v | sed 's/^/  /'
echo "  说明：悬空对象来自 force-retag 与探针提交，--gc 可清"

echo
echo "===== 4. 仓库外残留（本机 /tmp） ====="
du -sh /tmp/{basecheck,ziptest,verify-clone,verify2,tour1,tour2,tour-clone,tour-branch,tour-pos,tour-old,tour-neg} 2>/dev/null | sort -hr | head -6 | sed 's/^/  /'

echo
if [ "$APPLY" = "1" ]; then
	echo "===== 执行 ====="
	act examples/rl/__pycache__
	act .shot
	for pair in ALPHA:alpha BRAVO:bravo; do
		TAG="${pair%%:*}"; SRC="participant/$TAG"; ARC="archive/submissions/$TAG"
		[ -d "$ARC" ] || continue
		# participant/ 已删除时别再拿它去 shasum，否则 --apply 会刷一屏 "No such file"
		[ -d "$SRC" ] || continue
		OK=1
		for f in spec.tres tank.gd policy.json REPORT.md match.json; do
			REF="$(ls "$ARC/fixes/"*"-${f}" 2>/dev/null | tail -1)"
			[ -n "$REF" ] || REF="$ARC/$f"
			[ -f "$REF" ] || continue
			[ "$(shasum -a 256 "$REF" | cut -c1-64)" = "$(shasum -a 256 "$SRC/teams/${pair##*:}/$f" | cut -c1-64)" ] || OK=0
		done
		[ "$OK" = "1" ] && act "$SRC"
	done
	[ "$DO_GODOT" = "1" ] && act .godot
	[ "$DO_DIST" = "1" ] && rm -f dist/*.zip && echo "    删除 dist/*.zip"
	[ "$DO_GC" = "1" ] && git gc --prune=now --quiet && echo "    已 git gc"
else
	echo "===== 只报告（未删除任何东西） ====="
	echo "确认后：bash tools/clean_workspace.sh --apply            # 缓存 + 已存档投放目录"
	echo "        bash tools/clean_workspace.sh --apply --godot --dist --gc   # 一并清干净"
fi
