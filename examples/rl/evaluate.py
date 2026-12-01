#!/usr/bin/env python3
"""批量评测：拿一份 match.json，换多个种子跑多局，汇总每队的胜率/击杀/伤害。

这是**不需要 socket、不需要 SB3** 的训练/调参通道：黑盒优化（CMA-ES、随机搜索、
参数网格）都可以直接用它当适应度函数。比实时快 20 倍以上（20 s 对局 ≈ 0.7 s 墙钟）。

用法：
  python3 examples/rl/evaluate.py --config teams/example/match.json --seeds 1-5
  python3 examples/rl/evaluate.py --config teams/mytank/match.json --seeds 1-20 --out eval.json
  python3 examples/rl/evaluate.py --config ... --seeds 1-3 --duration 60

输出（stdout）：每队一行汇总；有 --out 时另写完整 JSON。
"""

import argparse
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LAUNCH = os.path.join(ROOT, "tools", "launch.sh")
RESULT_RE = re.compile(r"^MATCH_RESULT (\{.*\})\s*$", re.MULTILINE)


def parse_seeds(text):
    """支持 "1-5" / "1,3,7" / "2024" 三种写法。"""
    seeds = []
    for part in text.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            lo, hi = part.split("-", 1)
            seeds.extend(range(int(lo), int(hi) + 1))
        else:
            seeds.append(int(part))
    if not seeds:
        raise SystemExit("--seeds 至少给一个种子")
    return seeds


def run_match(config, seed, duration=None):
    cmd = ["bash", LAUNCH, "match", f"--config={config}", f"--seed={seed}", "--quiet"]
    if duration:
        cmd.append(f"--duration={duration}")
    proc = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    match = RESULT_RE.search(proc.stdout)
    if not match:
        raise SystemExit(
            f"种子 {seed} 没拿到 MATCH_RESULT（退出码 {proc.returncode}）\n"
            f"--- stdout ---\n{proc.stdout[-2000:]}\n--- stderr ---\n{proc.stderr[-2000:]}"
        )
    return json.loads(match.group(1))


def main():
    ap = argparse.ArgumentParser(description="多随机种子批量评测（无需 socket / SB3）")
    ap.add_argument("--config", required=True, help="match.json 路径")
    ap.add_argument("--seeds", default="1-10", help='种子，如 "1-10" / "1,3,7"')
    ap.add_argument("--duration", type=float, default=None, help="覆盖比赛时长（秒）")
    ap.add_argument("--out", default=None, help="把逐局结果写到这个 JSON")
    args = ap.parse_args()

    if not os.path.isfile(os.path.join(ROOT, args.config)):
        raise SystemExit(f"配置不存在: {args.config}")

    seeds = parse_seeds(args.seeds)
    rounds = []
    print(f"跑 {len(seeds)} 局：{args.config}")
    for i, seed in enumerate(seeds, 1):
        result = run_match(args.config, seed, args.duration)
        rounds.append(result)
        winner = result["winner_team"]
        label = "平局" if winner < 0 else result["teams"][winner]["name"]
        print(f"  [{i}/{len(seeds)}] seed={seed:<8} 胜者={label:<10} "
              f"命中={result['events']['hits']:<3} 阵亡={result['events']['deaths']}")

    teams = rounds[0]["teams"]
    print("\n队伍            胜场   胜率    击杀   伤害     场均存活")
    summary = []
    for idx, team in enumerate(teams):
        wins = sum(1 for r in rounds if r["winner_team"] == team["index"])
        kills = sum(r["teams"][idx]["kills"] for r in rounds)
        damage = sum(r["teams"][idx]["damage"] for r in rounds)
        alive = sum(r["teams"][idx]["survivors"] for r in rounds)
        n = len(rounds)
        win_rate = wins / n if n else 0.0
        print(f"{team['name']:<14} {wins:>4}  {win_rate:>6.1%}  {kills:>5}  "
              f"{damage:>7.1f}  {alive / max(n, 1):>6.2f}")
        summary.append({
            "team": team["name"], "index": team["index"],
            "wins": wins, "win_rate": round(win_rate, 4),
            "kills": kills, "damage": round(damage, 1),
            "survivors_avg": round(alive / max(n, 1), 3),
        })

    if args.out:
        payload = {"config": args.config, "seeds": seeds, "rounds": rounds, "summary": summary}
        with open(os.path.join(ROOT, args.out), "w", encoding="utf-8") as f:
            json.dump(payload, f, ensure_ascii=False, indent=2)
        print(f"\n逐局结果已写入 {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
