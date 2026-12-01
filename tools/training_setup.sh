#!/usr/bin/env bash
# 阶段 C 门禁（训练机）：这台机器能不能训练？缺什么、怎么装。
#
#   bash tools/training_setup.sh --check      # 只体检，不动环境（默认）
#   bash tools/training_setup.sh --install    # 建 .venv-train 并装 SB3 + gymnasium
#   bash tools/training_setup.sh --check --venv=/path/to/venv
#
# 为什么必须用 venv：这台机器可能已经有系统级的 torch（版本和 SB3 不匹配），
# 装进系统 Python 会把整台机器的环境搞脏，而且写码机上根本装不上。
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

MODE=check
VENV=".venv-train"
for a in "$@"; do
	case "$a" in
		--check) MODE=check ;;
		--install) MODE=install ;;
		--venv=*) VENV="${a#*=}" ;;
		-h|--help)
			sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
			exit 0 ;;
		*) echo "未知参数 $a" >&2; exit 2 ;;
	esac
done

FAIL=0
ok()   { echo "  OK   $*"; }
warn() { echo "  WARN $*"; }
bad()  { echo "  FAIL $*"; FAIL=1; }
step() { echo; echo "----- $* -----"; }

PY="$(command -v python3 || command -v python || true)"
VPY="$VENV/bin/python"
[ -f "$VPY" ] || VPY=""

step "1/5 Godot"
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
if [ -x "$GODOT" ] || command -v "$GODOT" >/dev/null 2>&1; then
	V="$("$GODOT" --version 2>/dev/null | tail -1)"
	case "$V" in
		4.7.*) ok "Godot $V" ;;
		*) warn "Godot ${V}（规则在 4.7.2 上冻结；训练能用，但结果未必与测评机一致）" ;;
	esac
else
	bad "找不到 Godot：${GODOT}（export GODOT=/path/to/Godot）"
fi
if [ -f .godot/global_script_class_cache.cfg ]; then
	ok "资源已导入"
else
	warn "还没导入（先跑 bash tools/launch.sh check --config=teams/final.json，会顺带导入）"
fi

step "2/5 Python"
if [ -n "$VPY" ]; then
	ok "venv: $VENV → $("$VPY" --version 2>&1)"
elif [ -n "$PY" ]; then
	PV="$("$PY" --version 2>&1)"
	ok "系统 Python: ${PV}（${PY}）"
	case "$PV" in
		*"3.10"*|*"3.11"*|*"3.12"*) ;;
		*"3.13"*|*"3.14"*|*"3.15"*|*"3.16"*)
			warn "Python 太新：SB3/torch 的轮子通常滞后，建议用 3.10–3.12 建 venv" ;;
		*"3.9"*|*"3.8"*|*"3.7"*) warn "Python 太旧：SB3 需要 ≥3.10" ;;
		*) warn "未验证的 Python 版本，SB3 需要 3.10–3.12" ;;
	esac
else
	bad "没有 python3（微软商店/Git Bash 可能需要装 Python 3.12）"
fi

step "3/5 训练依赖"
if [ -n "$VPY" ]; then CUR="$VPY"; else CUR="$PY"; fi
if [ -n "$CUR" ]; then
	"$CUR" - <<'PYEOF' 2>/dev/null
import importlib, sys
res = {}
for m in ("numpy", "torch", "gymnasium", "stable_baselines3"):
    try:
        mod = importlib.import_module(m)
        res[m] = getattr(mod, "__version__", "?")
    except Exception:
        res[m] = None
for m, v in res.items():
    print(f"  {'OK  ' if v else 'MISS'} {m:<20} {v or '(未安装)'}")
try:
    import torch
    print(f"  cuda: {torch.cuda.is_available()}"
          + (f" ({torch.cuda.get_device_name(0)})" if torch.cuda.is_available() else " (CPU 也能跑)"))
except Exception:
    pass
sys.exit(0 if res.get("stable_baselines3") and res.get("gymnasium") else 3)
PYEOF
	if [ $? -ne 0 ]; then
		warn "SB3 / gymnasium 还没装（--install 会装到 ${VENV}）"
		FAIL=1
	else
		ok "SB3 + gymnasium 就绪"
	fi
else
	warn "没有 Python，跳过依赖检查"
	FAIL=1
fi

step "4/5 磁盘与 CPU"
DF="$(df -h . 2>/dev/null | awk 'NR==2 {print $4}')"
[ -n "$DF" ] && ok "可用空间 ${DF}（装依赖约需 2 GB，训练产物几十 MB）"
CORES="$( (sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null) | head -1)"
[ -n "$CORES" ] && ok "CPU 核心 ${CORES}（桥是单进程仿真，多核靠多开桥）"

step "5/5 桥连通（不需要 ML 库）"
echo "  手动验证："
if [ -n "$CUR" ]; then
	echo "    $CUR examples/rl/godot_env.py 200"
else
	echo "    python3 examples/rl/godot_env.py 200"
fi
echo "  参考吞吐（开发机实测）：461 决策/秒、1842 物理帧/秒"

echo
if [ "$MODE" = "install" ]; then
	[ -n "$PY" ] || { echo "没有 Python，无法安装" >&2; exit 2; }
	echo "===== 安装到 ${VENV}（约 2 GB） ====="
	if [ ! -f "$VENV/bin/python" ]; then
		"$PY" -m venv "$VENV" || { echo "venv 创建失败" >&2; exit 2; }
	fi
	"$VENV/bin/python" -m pip install --upgrade pip --quiet
	"$VENV/bin/python" -m pip install stable-baselines3 gymnasium || { echo "安装失败" >&2; exit 2; }
	echo
	echo "安装完成。之后用 $VENV/bin/python 跑训练："
	echo "  $VENV/bin/python examples/rl/train_ppo.py --steps 200000 \\"
	echo "      --out teams/<id>/ppo.zip --export teams/<id>/policy.json"
	exit 0
fi

echo
if [ "$FAIL" -eq 0 ]; then
	echo "TRAINING_SETUP: OK（可以开始训练）"
else
	echo "TRAINING_SETUP: 还差东西 —— 先 bash tools/training_setup.sh --install"
fi
exit "$FAIL"
