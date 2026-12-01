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
const MAZE_KEYS: Array[String] = [
	"size", "width", "height", "cell_size", "wall_height", "braid", "base_size", "plaza_size",
]

var schema := SCHEMA
var seed_value := 0
var duration_sec := 120.0
## 可选的地图覆盖（只认 MAZE_KEYS）
var maze: Dictionary = {}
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
