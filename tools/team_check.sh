#!/usr/bin/env bash
# 阶段 A 门禁（写码机）：确认"能上场"，不训练、不跑长局。
#
#   bash tools/team_check.sh alpha
#   bash tools/team_check.sh alpha --lenient     # diff 越界只警告（调试用）
#   bash tools/team_check.sh bravo --base=<提交>  # 组织方：把基准钉到该队提交之前
#   bash tools/team_check.sh bravo --base=A --at=B   # 复核对齐：只 diff A→B 已提交差异
#
# 六项：文件齐 / 本队配置自查 / 四队同场自查（只看本队槽位）/ 权重可加载 / diff 范围 / 15 s 冒烟。
# 全部通过才打印 TEAM_CHECK <id>: OK；任何一项失败退出码 1。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.." || exit 2

ID=""
LENIENT=0
BASE=""
AT=""
for a in "$@"; do
	case "$a" in
		--lenient) LENIENT=1 ;;
		--base=*) BASE="${a#*=}" ;;
		--at=*) AT="${a#*=}" ;;
		-*) echo "未知参数 $a" >&2; exit 2 ;;
		*) ID="$a" ;;
	esac
done
[ -n "$ID" ] || { echo "用法: bash tools/team_check.sh <队名> [--lenient]" >&2; exit 2; }
DIR="teams/$ID"
[ -d "$DIR" ] || { echo "没有 ${DIR}（先 bash tools/new_team.sh ${ID}）" >&2; exit 2; }
[ -x "$GODOT" ] || command -v "$GODOT" >/dev/null 2>&1 || { echo "找不到 Godot：$GODOT" >&2; exit 2; }

FAIL=0
ok()   { echo "  OK   $*"; }
bad()  { echo "  FAIL $*"; FAIL=1; }
warn() { echo "  WARN $*"; }
step() { echo; echo "----- $* -----"; }

step "1/6 文件"
for f in tank.gd tank.tscn spec.tres; do
	if [ -f "$DIR/$f" ]; then ok "$DIR/$f"; else bad "缺 $DIR/$f"; fi
done
[ -f "$DIR/policy.json" ] && ok "$DIR/policy.json（训练权重）" || warn "还没有 $DIR/policy.json（阶段 C 才产出）"
if grep -q "MLPPolicy" "$DIR/tank.gd" 2>/dev/null && [ ! -f "$DIR/policy.json" ]; then
	warn "tank.gd 里用了 MLPPolicy 但没有 policy.json —— 现在能加载吗？"
fi
if [ -f "$DIR/policy.json" ] && ! grep -q "MLPPolicy" "$DIR/tank.gd" 2>/dev/null; then
	warn "有 policy.json 但 tank.gd 没引用 MLPPolicy —— 权重白训了"
fi

step "2/6 导入资源"
if [ ! -f .godot/global_script_class_cache.cfg ]; then
	echo "  首次运行，导入中（约 5 分钟，只需一次）…"
	"$GODOT" --headless --path . --import >/dev/null 2>&1
fi
ok "class_name 缓存就绪"

step "3/6 本队配置自查"
CFG="$DIR/match.json"
if [ ! -f "$CFG" ]; then
	CFG="$(mktemp -t "${ID}_match").json"
	cat >"$CFG" <<EOF
{"schema":1,"seed":20260101,"duration_sec":30,"maze":{"size":21},
 "rules":{"rounds":1,"round_sec":30,"capture_sec":4},
 "teams":[
  {"name":"$ID","color":"#5b8dd6","units":["res://$DIR/tank.tscn"]},
  {"name":"Bravo","color":"#d6945b","units":["res://teams/_template/tank_template.tscn"]},
  {"name":"Charlie","color":"#6fb37a","units":["res://teams/_template/tank_template.tscn"]},
  {"name":"Delta","color":"#b06fa8","units":["res://teams/_template/tank_template.tscn"]}]}
EOF
	warn "没有 ${CFG}，用临时配置（${CFG}）"
fi
OUT_SELF="$(bash tools/launch.sh check --config="$CFG" --quiet 2>/dev/null | grep '^MATCH_RESULT ' | head -1)"
case "$OUT_SELF" in
	*'"ok":true'*) ok "本队能上场" ;;
	*) bad "本队部署自查未通过：$(echo "$OUT_SELF" | head -c 300)" ;;
esac

step "4/6 四队同场自查（只看本队槽位）"
if [ ! -f teams/final.json ]; then
	warn "没有 teams/final.json（拿不到四队配置），跳过"
else
	# 队伍顺序 = final.json 里 res://teams/<dir>/ 首次出现顺序，与 teams 数组下标一致
	IDX="$(grep -oE 'res://teams/[A-Za-z0-9_-]+/' teams/final.json | sed 's|res://teams/||; s|/$||' | awk '!seen[$0]++' | grep -nx "$ID" | cut -d: -f1)"
	if [ -z "$IDX" ]; then
		warn "teams/final.json 里没有 ${DIR}，跳过"
	else
		IDX=$((IDX - 1))
		echo "  本队在 final.json 里是 #$IDX"
		REPORT="$(bash tools/launch.sh check --config=teams/final.json --quiet 2>/dev/null | grep '^MATCH_RESULT ' | head -1)"
		MINE="$(echo "$REPORT" | tr '{' '\n' | grep "\"team\":$IDX," | grep '"deployed":false' | grep -c '"error":"[^"]')"
		NOMINE="$(echo "$REPORT" | tr '{' '\n' | grep -c "\"team\":$IDX,")"
		if [ "$NOMINE" = "0" ]; then
			bad "final.json 自查输出里找不到本队槽位"
		elif [ "$MINE" -gt 0 ]; then
			bad "本队有 $MINE 个槽位被拒：$(echo "$REPORT" | tr '{' '\n' | grep "\"team\":$IDX," | grep -o '"error":"[^"]*"' | head -2 | tr '\n' ' ')"
		else
			ok "本队 $NOMINE 个槽位全部部署成功"
		fi
		OTHER="$(echo "$REPORT" | tr '{' '\n' | grep '"deployed":false' | grep -v "\"team\":$IDX," | grep -c '"error":"[^"]')"
		[ "$OTHER" -gt 0 ] && warn "别的队有 $OTHER 台被拒（不是你的问题，但会影响同场表现）"
	fi
fi

step "5/6 权重可加载"
if [ -f "$DIR/policy.json" ]; then
	P="$(bash tools/launch.sh policy --policy="$DIR/policy.json" 2>/dev/null | grep '^POLICY ' | head -1)"
	case "$P" in
		*'"ok":true'*) ok "policy.json 能被 Godot 前向一次" ;;
		*) bad "权重加载失败：$(echo "$P" | head -c 300)" ;;
	esac
else
	warn "没有 policy.json，跳过（阶段 C 结束后再跑一次这个脚本）"
fi

step "6/6 diff 范围 + 15 s 冒烟"
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
	[ -n "$BASE" ] || BASE="$(git describe --tags --abbrev=0 2>/dev/null)"
	TOUCHED=""
	if [ -n "$BASE" ] && [ -n "$AT" ]; then
		# 组织方用：只看 base→commit 之间已提交的差异（不含工作区噪声）
		TOUCHED="$(git diff --name-only "$BASE" "$AT" 2>/dev/null)"
	elif [ -n "$BASE" ]; then
		TOUCHED="$(git diff --name-only "$BASE" -- . 2>/dev/null)
$(git status --porcelain 2>/dev/null | awk '{print $2}')"
	fi
	STRAY="$(echo "$TOUCHED" | grep -v "^$DIR/" | grep -v '^$' | sort -u | head -10)"
	if [ -n "$STRAY" ]; then
		if [ "$LENIENT" = "1" ]; then
			warn "动到了 $DIR/ 之外的文件（--lenient 只警告）：$(echo "$STRAY" | tr '\n' ' ')"
		else
			bad "动到了 $DIR/ 之外的文件（评审会判负）：$(echo "$STRAY" | tr '\n' ' ')"
		fi
	else
		ok "改动只在 $DIR/ 里"
	fi
else
	warn "不在 git 仓库里，跳过 diff 范围"
fi

SMOKE_LOG="$(mktemp -t "${ID}_smoke")"
bash tools/launch.sh match --config="$CFG" --duration=15 --quiet >"$SMOKE_LOG" 2>&1
RC=$?
if [ $RC -eq 0 ] && grep -q '^MATCH_RESULT ' "$SMOKE_LOG"; then
	ok "15 s 冒烟对局跑通（无崩溃、无被拒）"
else
	bad "冒烟失败（退出码 ${RC}）：$(grep -E 'SCRIPT ERROR|被拒|错误' "$SMOKE_LOG" | head -3 | tr '\n' ' ')"
fi
if grep -q "SCRIPT ERROR" "$SMOKE_LOG"; then
	bad "冒烟里有 SCRIPT ERROR：$(grep -m2 'SCRIPT ERROR' "$SMOKE_LOG" | tr '\n' ' ')"
fi
rm -f "$SMOKE_LOG"

echo
if [ "$FAIL" -eq 0 ]; then
	echo "TEAM_CHECK ${ID}: OK（可以 commit + push 到 team/${ID}）"
else
	echo "TEAM_CHECK ${ID}: FAILED（按上面 FAIL 项改，别跳过）"
fi
exit "$FAIL"
