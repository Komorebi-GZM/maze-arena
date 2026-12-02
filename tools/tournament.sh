#!/usr/bin/env bash
# 阶段 D（组织方测评机）：一条命令把四队的提交排成名次。
#
#   bash tools/tournament.sh --seeds=1-20
#   bash tools/tournament.sh --seeds=1-3 --dry-run      # 只看它打算干什么
#   bash tools/tournament.sh --source=worktree --seeds=1-2   # 用当前工作区（自测脚本本身）
#   bash tools/tournament.sh --no-fetch --seeds=1-2         # 离线：直接用已有的 origin/team/*
#
# 它只读：在 /tmp 建隔离工作树（detached 到基准 tag），只把四队的 teams/<id>/ 拷进去，
# 不动你的工作目录、不改任何 teams/**。产物只写到 results/<时间戳>/。
#
# 前置：Godot 4.7.2；非浅克隆（三点 diff 需要共同祖先）；能 fetch 到 team/* 分支。
set -uo pipefail
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
cd "$(dirname "$0")/.." || exit 2

CONFIG=teams/final.json
BASE=""
SEEDS="1-20"
SOURCE=branch          # branch | worktree
BRANCH_PREFIX="team/"
OUT=""
DURATION=""
KEEP=0
DRY=0
VERIFY=1
NOFETCH=0

die() { echo "错误: $*" >&2; exit 2; }
say() { echo; echo "===== $* ====="; }

usage() {
	sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--config=*)  CONFIG="${1#*=}" ;;
		--base=*)    BASE="${1#*=}" ;;
		--seeds=*)   SEEDS="${1#*=}" ;;
		--source=*)  SOURCE="${1#*=}" ;;
		--branch-prefix=*) BRANCH_PREFIX="${1#*=}" ;;
		--out=*)     OUT="${1#*=}" ;;
		--duration=*) DURATION="${1#*=}" ;;
		--keep)      KEEP=1 ;;
		--dry-run)   DRY=1 ;;
		--no-verify) VERIFY=0 ;;
		--no-fetch)  NOFETCH=1 ;;
		-h|--help)   usage; exit 0 ;;
		*)           die "未知参数 $1（见 --help）" ;;
	esac
	shift
done

[ -x "$GODOT" ] || command -v "$GODOT" >/dev/null 2>&1 || die "找不到 Godot：${GODOT}（用 GODOT=... 指定）"
[ -f "$CONFIG" ] || die "比赛配置不存在：$CONFIG"
[ "$SOURCE" = "branch" ] || [ "$SOURCE" = "worktree" ] || die "--source 只能是 branch 或 worktree"

expand_seeds() {
	local spec="$1" out="" part lo hi i
	local IFS=','
	for part in $spec; do
		case "$part" in
			"") ;;
			*-*)
				lo="${part%%-*}"; hi="${part##*-}"
				case "$lo$hi" in *[!0-9]*) die "--seeds 里有非数字: $part" ;; esac
				[ "$lo" -le "$hi" ] || die "--seeds 范围反了: $part"
				i="$lo"; while [ "$i" -le "$hi" ]; do out="$out $i"; i=$((i + 1)); done ;;
			*)
				case "$part" in *[!0-9]*) die "--seeds 里有非数字: $part" ;; esac
				out="$out $part" ;;
		esac
	done
	echo "$out" | xargs
}

# ---------------------------------------------------------------- 预检

say "预检"
ENGINE_VERSION="$("$GODOT" --version 2>/dev/null | tail -1)"
echo "引擎      : $ENGINE_VERSION"
case "$ENGINE_VERSION" in
	4.7.*) ;;
	*) echo "警告: 规则是在 Godot 4.7.2 上冻结的，这是 $ENGINE_VERSION" >&2 ;;
esac

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "当前目录不是 git 仓库"
if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
	die "这是浅克隆，三点 diff 审计不可靠；先 git fetch --unshallow"
fi
git fetch --tags --quiet 2>/dev/null || true

if [ -z "$BASE" ]; then
	BASE="$(git describe --tags --abbrev=0 2>/dev/null)"
	[ -n "$BASE" ] || die "没有任何 tag 可作基准，用 --base=<ref> 指定"
fi
BASE_COMMIT="$(git rev-parse "$BASE^{commit}" 2>/dev/null)" || die "基准 ref 无效: $BASE"
echo "基准      : $BASE ($(git rev-parse --short "$BASE_COMMIT"))"
# 不变式：下发分支的 tip 必须**正好**是基准 tag。否则队伍从 tip 拉的分支会被三点 diff
# 把"基准之后的提交"算成越界改动（merge-base 退到 tag，别人的改动全记在队伍头上）。
HEAD_COMMIT="$(git rev-parse HEAD)"
if [ "$HEAD_COMMIT" != "$BASE_COMMIT" ]; then
	echo "警告: 当前 HEAD ($(git rev-parse --short "$HEAD_COMMIT")) 不是基准 $BASE 的提交；" >&2
	echo "      若队伍从 HEAD 拉分支，范围审计会把基准之后的提交算成越界。确认下发点后再说。" >&2
fi
echo "配置      : ${CONFIG}（$(shasum -a 256 "$CONFIG" | cut -c1-12)…）"

SEED_LIST="$(expand_seeds "$SEEDS")"
[ -n "$SEED_LIST" ] || die "--seeds 解析为空"
SEED_COUNT="$(echo "$SEED_LIST" | wc -w | tr -d ' ')"
echo "种子      : $SEED_COUNT 个（$(echo "$SEED_LIST" | cut -c1-40)…）"

# 队目录从配置里解析：res://teams/<id>/...
TEAM_IDS="$(grep -oE 'res://teams/[A-Za-z0-9_-]+/' "$CONFIG" | sed 's|res://teams/||; s|/$||' | awk '!seen[$0]++')"
[ -n "$TEAM_IDS" ] || die "配置里没有 res://teams/ 路径：$CONFIG"
echo "队伍      : $(echo "$TEAM_IDS" | tr '\n' ' ')"
for id in $TEAM_IDS; do
	case "$id" in
		_template|example) die "配置里有占位队（teams/${id}）：说明有队还没提交 tanks 场景" ;;
	esac
done

if [ "$DRY" = "1" ]; then
	say "计划（--dry-run，不做任何改动）"
	for id in $TEAM_IDS; do
		echo "  $id → ${BRANCH_PREFIX}${id}（${SOURCE}）"
	done
	echo "  隔离工作树 → /tmp/maze-arena-tournament-XXXX"
	echo "  结果目录   → ${OUT:-results/<时间戳>}"
	exit 0
fi

# ---------------------------------------------------------------- 取提交

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/maze-arena-tournament-XXXXXX")" || die "建不了临时目录"
cleanup() {
	if [ "$KEEP" = "1" ]; then
		echo "保留隔离工作树: $STAGE"
	else
		git worktree remove --force "$STAGE" >/dev/null 2>&1 || rm -rf "$STAGE"
	fi
}
trap cleanup EXIT

if [ "$SOURCE" = "branch" ]; then
	say "拉取提交（$BRANCH_PREFIX*）"
	if [ "$NOFETCH" = "1" ]; then
		echo "  --no-fetch：直接用本地已有的 origin/${BRANCH_PREFIX}* refs"
	else
		git fetch origin "refs/heads/${BRANCH_PREFIX}*:refs/remotes/origin/${BRANCH_PREFIX}*" --quiet 2>/dev/null || true
	fi
	MISSING=""
	for id in $TEAM_IDS; do
		if git rev-parse --verify --quiet "origin/${BRANCH_PREFIX}${id}" >/dev/null; then
			echo "  ${BRANCH_PREFIX}${id} @ $(git rev-parse --short "origin/${BRANCH_PREFIX}${id}")"
		else
			MISSING="$MISSING $id"
		fi
	done
	[ -z "$MISSING" ] || die "缺少分支（有队没推）：$MISSING"
fi

# ---------------------------------------------------------------- 范围审计

say "diff 范围审计（越界 = 取消资格）"
BAD=0
if [ "$SOURCE" = "branch" ]; then
	for id in $TEAM_IDS; do
		REF="origin/${BRANCH_PREFIX}${id}"
		# 分支不是从基准拉出来的（例如从上一版下发点分支，只差文档/工具提交）：
		# 三点 diff 用的是共同祖先，归因仍然正确，所以这里只警告不判负。
		if ! git merge-base --is-ancestor "$BASE_COMMIT" "$REF" 2>/dev/null; then
			echo "  WARN teams/${id}: 分支不是从 ${BASE} 拉出来的（共同祖先 $(git merge-base "$BASE_COMMIT" "$REF" | cut -c1-7)），按共同祖先做三点 diff"
		fi
		# 三点 diff：从共同祖先到分支末端，只看该队分支引入了什么
		TOUCHED="$(git diff --name-only "${BASE_COMMIT}...${REF}" -- . ":(exclude)teams/${id}" 2>/dev/null)"
		MINE="$(git diff --name-only "${BASE_COMMIT}...${REF}" -- "teams/${id}" 2>/dev/null | wc -l | tr -d ' ')"
		if [ -n "$TOUCHED" ]; then
			echo "  FAIL teams/$id: 越界 $(echo "$TOUCHED" | tr '\n' ' ')"
			BAD=1
		elif [ "$MINE" = "0" ]; then
			echo "  FAIL teams/$id: 分支里没有任何该目录的改动（推空了吗？）"
			BAD=1
		else
			echo "  OK   teams/$id: $MINE 个文件，范围干净"
		fi
	done
else
	for id in $TEAM_IDS; do
		[ -d "teams/$id" ] || { echo "  FAIL teams/$id 不存在"; BAD=1; continue; }
		echo "  OK   teams/${id}（工作区模式，审计跳过）"
	done
fi
[ "$BAD" = "0" ] || die "范围审计未通过，不开始测评"

# ---------------------------------------------------------------- 隔离工作树

say "搭隔离工作树"
rmdir "$STAGE" 2>/dev/null
git worktree add --detach "$STAGE" "$BASE_COMMIT" >/dev/null 2>&1 || die "worktree 创建失败"
if [ -d .godot ]; then
	cp -R .godot "$STAGE/.godot" 2>/dev/null
	echo "  复用本机导入缓存（省掉一次冷导入，约 1.5–5 分钟）"
[ -f "$STAGE/tools/standings.tscn" ] || die "基准 ${BASE} 里没有汇总工具（基准太旧？用 --base=<较新的 tag>）"
[ -f "$STAGE/tools/match_cli.tscn" ] || die "基准 ${BASE} 里没有比赛入口（基准太旧？）"
fi

for id in $TEAM_IDS; do
	if [ "$SOURCE" = "branch" ]; then
		git -C "$STAGE" checkout "origin/${BRANCH_PREFIX}${id}" -- "teams/${id}" 2>/dev/null \
			|| die "把 teams/$id 拷进工作树失败"
	else
		rm -rf "$STAGE/teams/$id"
		cp -R "teams/$id" "$STAGE/teams/$id" || die "拷贝 teams/$id 失败"
	fi
done

# 工作树里除了 teams/<id> 之外不许有任何改动
STRAY="$(git -C "$STAGE" status --porcelain | grep -v ' teams/' | head -5)"
if [ -n "$STRAY" ]; then
	echo "$STRAY" >&2
	die "隔离工作树出现 team 目录以外的改动"
fi

say "导入资源"
"$GODOT" --headless --path "$STAGE" --import >/dev/null 2>&1
echo "  导入完成"

# ---------------------------------------------------------------- 跑种子

[ -n "$OUT" ] || OUT="results/$(date +%Y%m%dT%H%M%S)"
mkdir -p "$OUT/logs" || die "建不了结果目录: $OUT"
# Godot 的相对路径是相对「项目目录」（隔离工作树），所以这里必须转绝对路径
OUT="$(cd "$OUT" && pwd)" || die "结果目录转型失败"
echo "结果目录: $OUT"

run_match() {  # $1=seed $2=输出文件 $3=日志
	local seed="$1" file="$2" log="$3"
	local extra=""
	[ -n "$DURATION" ] && extra="--duration=$DURATION"
	"$GODOT" --headless --fixed-fps 60 --path "$STAGE" res://tools/match_cli.tscn -- \
		--config="$CONFIG" --seed="$seed" $extra --out="$file" --quiet >"$log" 2>&1
	return $?
}

say "开打（$SEED_COUNT 场）"
FAILED=0
for s in $SEED_LIST; do
	T0="$(date +%s)"
	if ! run_match "$s" "$OUT/seed-$s.json" "$OUT/logs/seed-$s.log"; then
		echo "  seed $s: 失败（退出码 $?），日志 $OUT/logs/seed-$s.log"
		tail -5 "$OUT/logs/seed-$s.log" >&2
		FAILED=1
		break
	fi
	WINNER="$(grep -o '"winner_team":[-0-9]*' "$OUT/seed-$s.json" | tail -1 | cut -d: -f2)"
	[ -z "$WINNER" ] && WINNER="$(grep -o '"winner_team":[-0-9]*' "$OUT/logs/seed-$s.log" | tail -1 | cut -d: -f2)"
	echo "  seed $s: 完成（$(( $(date +%s) - T0 )) s，winner_team=${WINNER}）"
done
[ "$FAILED" = "0" ] || die "有比赛失败，结果不完整"

# ---------------------------------------------------------------- 复现校验

if [ "$VERIFY" = "1" ]; then
	say "复现校验（同一台机器跑两次同一 seed，必须逐字段一致）"
	FIRST="$(echo "$SEED_LIST" | awk '{print $1}')"
	run_match "$FIRST" "$OUT/logs/verify-a.json" "$OUT/logs/verify.log" || die "复现校验第一跑失败"
	run_match "$FIRST" "$OUT/logs/verify-b.json" "$OUT/logs/verify.log" || die "复现校验第二跑失败"
	"$GODOT" --headless --path "$STAGE" res://tools/standings.tscn -- \
		--compare="$OUT/logs/verify-a.json,$OUT/logs/verify-b.json" 2>/dev/null | grep '^STANDINGS '
	[ "${PIPESTATUS[0]:-0}" = "0" ] || die "复现校验不一致：这台机器的结果不可复现，别用来排名"
	echo "  OK: seed $FIRST 两次一致"
fi

# ---------------------------------------------------------------- 汇总

say "汇总排名"
"$GODOT" --headless --path "$STAGE" res://tools/standings.tscn -- \
	--dir="$OUT" --out="$OUT/standings" >/dev/null 2>&1
[ -f "$OUT/standings.md" ] || die "汇总失败"
cat "$OUT/standings.md"

# ---------------------------------------------------------------- 溯源

{
	echo "{"
	echo "  \"schema\": 1,"
	echo "  \"generated_at\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\","
	echo "  \"engine\": \"$ENGINE_VERSION\","
	echo "  \"base\": \"$BASE\","
	echo "  \"base_commit\": \"$BASE_COMMIT\","
	echo "  \"config\": \"$CONFIG\","
	echo "  \"config_sha256\": \"$(shasum -a 256 "$CONFIG" | cut -d' ' -f1)\","
	echo "  \"seeds\": \"$SEEDS\","
	echo "  \"source\": \"$SOURCE\","
	echo "  \"duration_override\": \"$DURATION\""
	for id in $TEAM_IDS; do
		REF="origin/${BRANCH_PREFIX}${id}"
		if [ "$SOURCE" = "branch" ] && git rev-parse --verify --quiet "$REF" >/dev/null; then
			echo "  ,\"team_${id}\": \"$(git rev-parse "$REF")\""
		else
			echo "  ,\"team_${id}\": \"worktree\""
		fi
	done
	echo "}"
} >"$OUT/provenance.json"

echo
echo "产物：$OUT/"
echo "  standings.md / standings.csv / provenance.json / seed-*.json / logs/"
if [ "$DURATION" != "" ]; then
	echo
	echo "注意：本次用了 --duration=$DURATION 缩短回合，**不是**正式口径。" >&2
fi
echo
echo "TOURNAMENT OK"
