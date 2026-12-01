class_name MatchConfig
extends RefCounted

## 一场比赛的配置：地图参数 + 四支队伍各自提交的单位场景。
##
## 这是"坦克代码"与"场地"之间的**唯一装配点**：场地不认识坦克，只拿到 12 个 PackedScene。
## 队伍把 `.tscn` 路径写进 JSON，比赛运行器负责把它们塞进对应槽位、跑完、出比分。
##
## JSON 形如（见 teams/match.example.json）：
## {
##   "schema": 1,
##   "seed": 12345,
##   "duration_sec": 120,
##   "maze": {"size": 25, "braid": 0.3},
##   "teams": [
##     {"name": "Alpha", "color": "#5b8dd6", "units": ["res://teams/alpha/a.tscn"]},
##     ... 共 4 支
##   ]
## }

const SCHEMA := 1
const TEAM_COUNT := 4
const MAX_UNITS_PER_TEAM := 3
const MIN_DURATION := 5.0
const MAX_DURATION := 3600.0
const MAX_ROUNDS := 7
const MIN_ROUND_SEC := 5.0
const MAZE_KEYS: Array[String] = [
	"size", "width", "height", "cell_size", "wall_height", "braid", "base_size", "plaza_size",
]

var schema := SCHEMA
var seed_value := 0
var duration_sec := 120.0
## 可选的地图覆盖（只认 MAZE_KEYS）
var maze: Dictionary = {}

# —— 回合与计分（可通过 "rules" 覆盖）——
## 回合数：1 就是"打一场"，>1 是系列赛
var rounds := 1
## 单回合时长；<= 0 时用 duration_sec
var round_sec := 0.0
## 单回合得分上限；<= 0 表示不设上限、按时间结束
var score_limit := 0.0
## 占领夺点所需秒数（中立 → 满进度）
var capture_sec := 4.0
## 持有时每秒得分
var score_per_sec := 1.0

# —— 击杀与反杀（落后方的"赚回来"通道）——
## 基础击杀分：击杀本身也是得分手段，但打不过夺点（夺点 1 分/秒）
var kill_score := 6.0
## 领先方悬赏比例：悬赏 = (领先方分数 - 第二名分数) × 该比例
var bounty_ratio := 0.25
## 单次悬赏上限（防止一次团灭直接抹平整场）
var bounty_cap := 30.0
## 终局加权：最后这个比例的回合时间内，击杀分（含悬赏）乘以下面的倍数
var final_phase_ratio := 0.25
var final_phase_multiplier := 1.5

# —— 打断占领（打死占点方 → 点归中立）——
var hold_break_enabled := true
## 打断后击杀方白得的抢点进度（0 = 纯中立，0.25 = 白送 1/4 进度）
var hold_break_credit := 0.25

# —— 复活（死亡时刻 → 复活时长）——
var respawn_enabled := true
## 回合开始就死：等待 early 秒
var respawn_early := 8.0
## 回合末尾才死：等待 late 秒（越靠后越快）
var respawn_late := 2.0
## 追分阶段（有队伍已占领夺点）的复活策略："all" 全队秒活 / "trailing" 只有落后方秒活
var respawn_instant_mode := "all"

# —— 地图随机化 ——
## true = 每回合换一张随机地图（seed=0 时才有意义；seed>0 仍按种子固定）
var maze_per_round := false

# —— 平局加时（每队只出 N 台，先见血或先占点者胜）——
var tiebreak_enabled := true
var tiebreak_sec := 30.0
var tiebreak_units := 1
## 加时都打不出结果时的兜底：先比剩余血量；若前两名仍然并列 → 双双淘汰、顺延给下一名
var tiebreak_cascade := true
## [{"name": String, "color": String, "scenes": Array[PackedScene|Null]}]
var teams: Array = []
var source_path := ""

## 读 JSON。文件不存在/不是对象 → 返回 null（调用方负责报错，不静默降级）。
static func from_file(path: String) -> MatchConfig:
	if not FileAccess.file_exists(path):
		return null
	var text := FileAccess.get_file_as_string(path)
	if text.strip_edges().is_empty():
		return null
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return null
	var cfg := MatchConfig.new()
	cfg.source_path = path
	cfg.from_dict(parsed as Dictionary)
	return cfg

func from_dict(d: Dictionary) -> void:
	schema = int(d.get("schema", SCHEMA))
	seed_value = int(d.get("seed", 0))
	duration_sec = float(d.get("duration_sec", 120.0))
	var rules_in = d.get("rules", {})
	if rules_in is Dictionary:
		rounds = clampi(int((rules_in as Dictionary).get("rounds", rounds)), 1, MAX_ROUNDS)
		round_sec = float((rules_in as Dictionary).get("round_sec", round_sec))
		score_limit = float((rules_in as Dictionary).get("score_limit", score_limit))
		capture_sec = float((rules_in as Dictionary).get("capture_sec", capture_sec))
		score_per_sec = float((rules_in as Dictionary).get("score_per_sec", score_per_sec))
		kill_score = float((rules_in as Dictionary).get("kill_score", kill_score))
		bounty_ratio = float((rules_in as Dictionary).get("bounty_ratio", bounty_ratio))
		bounty_cap = float((rules_in as Dictionary).get("bounty_cap", bounty_cap))
		final_phase_ratio = float((rules_in as Dictionary).get("final_phase_ratio", final_phase_ratio))
		final_phase_multiplier = float((rules_in as Dictionary).get("final_phase_multiplier", final_phase_multiplier))
		hold_break_enabled = bool((rules_in as Dictionary).get("hold_break_enabled", hold_break_enabled))
		hold_break_credit = float((rules_in as Dictionary).get("hold_break_credit", hold_break_credit))
		tiebreak_enabled = bool((rules_in as Dictionary).get("tiebreak_enabled", tiebreak_enabled))
		tiebreak_sec = float((rules_in as Dictionary).get("tiebreak_sec", tiebreak_sec))
		tiebreak_units = int((rules_in as Dictionary).get("tiebreak_units", tiebreak_units))
		tiebreak_cascade = bool((rules_in as Dictionary).get("tiebreak_cascade", tiebreak_cascade))
		respawn_enabled = bool((rules_in as Dictionary).get("respawn_enabled", respawn_enabled))
		respawn_early = float((rules_in as Dictionary).get("respawn_early", respawn_early))
		respawn_late = float((rules_in as Dictionary).get("respawn_late", respawn_late))
		respawn_instant_mode = str((rules_in as Dictionary).get("respawn_instant_mode", respawn_instant_mode))
		maze_per_round = bool((rules_in as Dictionary).get("maze_per_round", maze_per_round))
	maze = {}
	var maze_in = d.get("maze", {})
	if maze_in is Dictionary:
		for key in (maze_in as Dictionary).keys():
			if MAZE_KEYS.has(str(key)):
				maze[str(key)] = (maze_in as Dictionary)[key]
	teams.clear()
	var list = d.get("teams", [])
	if not (list is Array):
		return
	for row in (list as Array):
		if not (row is Dictionary):
			continue
		var t: Dictionary = row
		var scenes: Array = []
		var units = t.get("units", [])
		if units is Array:
			for p in (units as Array):
				if str(p).is_empty():
					scenes.append(null)
				else:
					scenes.append(load(str(p)) as PackedScene)
		teams.append({
			"name": str(t.get("name", "team%d" % teams.size())),
			"color": str(t.get("color", "")),
			"scenes": scenes,
		})

## 合规检查。返回空 = 可以开打；每条都是给人类看的一句话。
func validate() -> Array[String]:
	var out: Array[String] = []
	if schema != SCHEMA:
		out.append("schema=%d 不受支持（当前 %d）" % [schema, SCHEMA])
	if seed_value < 0:
		out.append("seed 必须是非负整数")
	if duration_sec < MIN_DURATION or duration_sec > MAX_DURATION:
		out.append("duration_sec=%.1f 不在 %.0f–%.0f" % [duration_sec, MIN_DURATION, MAX_DURATION])
	if rounds < 1 or rounds > MAX_ROUNDS:
		out.append("rounds=%d 不在 1–%d" % [rounds, MAX_ROUNDS])
	var rs := effective_round_sec()
	if rs < MIN_ROUND_SEC or rs > MAX_DURATION:
		out.append("单回合时长 %.1f 不在 %.0f–%.0f" % [rs, MIN_ROUND_SEC, MAX_DURATION])
	if score_limit < 0.0:
		out.append("score_limit 不能为负")
	if capture_sec < 0.5 or capture_sec > 60.0:
		out.append("capture_sec=%.1f 不在 0.5–60" % capture_sec)
	if score_per_sec <= 0.0:
		out.append("score_per_sec 必须为正")
	if kill_score < 0.0:
		out.append("kill_score 不能为负")
	if bounty_ratio < 0.0 or bounty_ratio > 2.0:
		out.append("bounty_ratio=%.2f 不在 0–2" % bounty_ratio)
	if bounty_cap < 0.0:
		out.append("bounty_cap 不能为负")
	if final_phase_ratio < 0.0 or final_phase_ratio > 0.9:
		out.append("final_phase_ratio=%.2f 不在 0–0.9" % final_phase_ratio)
	if final_phase_multiplier < 1.0 or final_phase_multiplier > 5.0:
		out.append("final_phase_multiplier=%.2f 不在 1–5" % final_phase_multiplier)
	if hold_break_credit < 0.0 or hold_break_credit > 0.9:
		out.append("hold_break_credit=%.2f 不在 0–0.9" % hold_break_credit)
	if tiebreak_sec < 5.0 or tiebreak_sec > 300.0:
		out.append("tiebreak_sec=%.1f 不在 5–300" % tiebreak_sec)
	if tiebreak_units < 1 or tiebreak_units > 3:
		out.append("tiebreak_units=%d 不在 1–3" % tiebreak_units)
	if respawn_early < 0.0 or respawn_early > 60.0 or respawn_late < 0.0 or respawn_late > 60.0:
		out.append("respawn_early/late 必须在 0–60 s")
	if respawn_late > respawn_early:
		out.append("respawn_late 应 ≤ respawn_early（要求「越靠后越快」）")
	if respawn_instant_mode != "all" and respawn_instant_mode != "trailing":
		out.append("respawn_instant_mode 只能是 all / trailing")
	if teams.is_empty():
		out.append("没有任何队伍")
	if teams.size() > TEAM_COUNT:
		out.append("队伍数 %d 超过 %d" % [teams.size(), TEAM_COUNT])
	for i in teams.size():
		var t: Dictionary = teams[i]
		var scenes: Array = t["scenes"]
		if scenes.size() > MAX_UNITS_PER_TEAM:
			out.append("队伍 %d（%s）提交了 %d 台，上限 %d" % [i, t["name"], scenes.size(), MAX_UNITS_PER_TEAM])
		for j in scenes.size():
			if scenes[j] == null:
				out.append("队伍 %d（%s）第 %d 台的场景加载失败" % [i, t["name"], j])
	return out

## 不影响开打、但值得看一眼的问题（例如各队单位数不一致 → 人数不对等）
func warnings() -> Array[String]:
	var out: Array[String] = []
	var counts := unit_counts()
	var positive := {}
	var total := 0
	var empty_teams := 0
	for c in counts:
		total += int(c)
		if c > 0:
			positive[int(c)] = true
		else:
			empty_teams += 1
	if positive.size() > 1:
		out.append("各队单位数不一致 %s：人数不对等，公平性由你自己负责" % str(counts))
	if total > 0 and empty_teams > 0:
		out.append("%d 支队伍没有提交单位，本场少人" % empty_teams)
	if total == 0:
		out.append("还没有任何队伍提交场景（配置里 units 全是空的）")
	return out

## 单回合实际时长（round_sec 没填就用 duration_sec）
func effective_round_sec() -> float:
	return round_sec if round_sec > 0.0 else duration_sec

func unit_counts() -> Array[int]:
	var counts: Array[int] = []
	for t in teams:
		counts.append(((t as Dictionary)["scenes"] as Array).size())
	return counts

func units_per_team() -> int:
	var best := 1
	for c in unit_counts():
		best = maxi(best, c)
	return clampi(best, 1, MAX_UNITS_PER_TEAM)

## 12 个槽位（team0-0 … team3-2）对应的场景；没提交的填 null
func slot_scenes() -> Array[PackedScene]:
	var out: Array[PackedScene] = []
	for team in TEAM_COUNT:
		var scenes: Array = []
		if team < teams.size():
			scenes = (teams[team] as Dictionary)["scenes"] as Array
		for slot in MAX_UNITS_PER_TEAM:
			out.append(scenes[slot] as PackedScene if slot < scenes.size() else null)
	return out

static func team_of_slot(index: int) -> int:
	return index / MAX_UNITS_PER_TEAM

static func slot_of_index(index: int) -> int:
	return index % MAX_UNITS_PER_TEAM

func team_name(team: int) -> String:
	if team < 0 or team >= teams.size():
		return "team%d" % team
	return str((teams[team] as Dictionary)["name"])
