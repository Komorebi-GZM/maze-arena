class_name MatchRunner
extends Node

## 比赛运行器：把配置里的 12 个场景塞进场地 → 跑 duration_sec → 出比分。
##
## 它只做三件事：装配、计时、记分。不带任何战术，也不读取坦克内部状态——
## 战果完全来自裁判广播的 `unit_hit` / `unit_destroyed` / `rule_violation`。
##
## 计分口径（写死在这里，四队一致）：
##   击杀 = 由我造成的、导致对方阵亡的命中（attacker_team == 我）
##   伤害 = 我对敌方造成的伤害累计（友军/保护期/0 伤害不计）
##   存活 = 结束时我还活着几台
## 排名依次比较：击杀 ↓、伤害 ↓、存活 ↓；全平 → 平局（winner_team = -1）

signal match_finished(result: Dictionary)

const SCHEMA := 1
const ARENA_SCENE := "res://arena/scene/main.tscn"

var config: MatchConfig
var arena: ArenaMain
var director: CombatDirector
var running := false

var _kills := {}
var _damage := {}
var _score := {}
var _round_score := {}
var _round_wins := {}
var _rounds: Array = []
var _kill_points := {}
var _bounty_points := {}
var _bounties_awarded := 0
var _round_elapsed := 0.0
var _round_limit := 0.0
var _bounty_markers: Array[Node3D] = []
var _pending_respawns: Array = []
var _respawns := 0
var _round_active := false
var _seeds_used: Array[int] = []
var _objective_changes := 0
var _hold_breaks := 0
var _tiebreak: Dictionary = {}
var _tiebreak_active := false
var _tiebreak_first_kill_team := -1
var _tiebreak_damage := {}
var _hits := 0
var _deaths := 0
var _violations := 0
var _elapsed := 0.0
var _result: Dictionary = {}

## 建场地但**不入树**：调用方负责 add_child（这样可以在入树前装配槽位）
static func build_arena(config_ref: MatchConfig) -> ArenaMain:
	var scene := load(ARENA_SCENE) as PackedScene
	if scene == null:
		return null
	var arena := scene.instantiate() as ArenaMain
	var overrides := config_ref.maze.duplicate()
	overrides["seed"] = config_ref.seed_value
	overrides["units_per_team"] = config_ref.units_per_team()
	arena.apply_overrides(overrides)
	arena.slot_scenes = config_ref.slot_scenes()
	return arena

## 场地入树之后调用
func attach(arena_ref: ArenaMain, config_ref: MatchConfig) -> void:
	config = config_ref
	arena = arena_ref
	director = arena.get_node_or_null("Combat") as CombatDirector
	if director == null:
		director = get_tree().get_first_node_in_group(CombatDirector.GROUP)
	if director != null and director.objective != null:
		# 配置里的占点时长必须真的生效（否则 rules.capture_sec 就是个摆设）
		director.objective.capture_sec = config.capture_sec
	if director != null:
		director.unit_hit.connect(_on_hit)
		director.unit_destroyed.connect(_on_destroyed)
		director.rule_violation.connect(_on_violation)
		if not director.objective_changed.is_connected(_on_objective_changed):
			director.objective_changed.connect(_on_objective_changed)
	_kills.clear()
	_damage.clear()
	_score.clear()
	_round_wins.clear()
	_rounds.clear()
	_objective_changes = 0
	_hold_breaks = 0
	_pending_respawns.clear()
	_respawns = 0
	_seeds_used.clear()
	_tiebreak.clear()
	_tiebreak_active = false
	_tiebreak_first_kill_team = -1
	for i in config.teams.size():
		_kills[i] = 0
		_damage[i] = 0.0
		_score[i] = 0.0
		_round_wins[i] = 0
		_round_score[i] = 0.0
		_kill_points[i] = 0.0
		_bounty_points[i] = 0.0
		_tiebreak_damage[i] = 0.0

## 跑完所有回合（或到 max_sec 提前收）。每回合重新部署、夺点归零。
func run(max_sec := -1.0) -> Dictionary:
	if arena == null or config == null:
		return {}
	running = true
	_elapsed = 0.0
	for index in config.rounds:
		await _run_round(index, max_sec)
		if max_sec >= 0.0 and _elapsed >= max_sec:
			break
	# 打完了还是平局 → 加时（每队只出 tiebreak_units 台，先见血或先占点者胜）
	if config.tiebreak_enabled and max_sec < 0.0:
		var preliminary := to_dict()
		if int(preliminary["winner_team"]) < 0 and _teams_alive() >= 2:
			await _run_tiebreak()
	running = false
	_result = to_dict()
	match_finished.emit(_result)
	return _result

func _run_round(index: int, max_sec: float) -> void:
	if config.maze_per_round and index > 0 and config.seed_value == 0:
		arena.regenerate(randi() % 1000000000)
	_seeds_used.append(int(arena.rng_seed))
	_round_active = true
	_pending_respawns.clear()
	arena.redeploy()
	_round_score.clear()
	for i in config.teams.size():
		_round_score[i] = 0.0
	var dt := 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
	var limit := config.effective_round_sec()
	_round_limit = limit
	_round_elapsed = 0.0
	if max_sec >= 0.0:
		limit = minf(limit, maxf(max_sec - _elapsed, dt))
	var sec := 0.0
	while sec < limit:
		await get_tree().physics_frame
		sec += dt
		_round_elapsed = sec
		_accrue(dt)
		_process_respawns()
		if int(sec * 60.0) % 30 == 0:
			_refresh_bounty_markers()
		if config.score_limit > 0.0 and _best_round_score() >= config.score_limit:
			break
		if _teams_alive() <= 1:
			break
	_round_active = false
	_pending_respawns.clear()
	_elapsed += sec
	var winner := _round_winner()
	_rounds.append({
		"index": index,
		"sec": snappedf(sec, 0.01),
		"score": _round_score.duplicate(),
		"winner_team": winner,
	})
	if winner >= 0:
		_round_wins[winner] = int(_round_wins.get(winner, 0)) + 1
	for i in config.teams.size():
		_score[i] = float(_score.get(i, 0.0)) + float(_round_score.get(i, 0.0))

## 加时赛：重新部署（默认每队 1 台）→ 先见血 / 先占点 / 时限（按伤害、存活）
func _run_tiebreak() -> void:
	_tiebreak = {"used": true, "sec": 0.0, "winner_team": -1, "reason": "timeout", "units": config.tiebreak_units}
	arena.redeploy(config.tiebreak_units)
	if director != null and director.objective != null:
		director.objective.capture_sec = config.capture_sec
	_round_score.clear()
	for i in config.teams.size():
		_round_score[i] = 0.0
		_tiebreak_damage[i] = 0.0
	_tiebreak_first_kill_team = -1
	_tiebreak_active = true
	var dt := 1.0 / maxf(float(Engine.physics_ticks_per_second), 1.0)
	var sec := 0.0
	while sec < config.tiebreak_sec:
		await get_tree().physics_frame
		sec += dt
		if _tiebreak_first_kill_team >= 0 or _objective_held_team() >= 0:
			break
	_tiebreak_active = false
	var outcome := _tiebreak_outcome()
	_tiebreak["sec"] = snappedf(sec, 0.01)
	_tiebreak["winner_team"] = int(outcome["winner"])
	_tiebreak["reason"] = str(outcome["reason"])

func _tiebreak_outcome() -> Dictionary:
	if _tiebreak_first_kill_team >= 0:
		return {"winner": _tiebreak_first_kill_team, "reason": "first_blood"}
	var holder := _objective_held_team()
	if holder >= 0:
		return {"winner": holder, "reason": "capture"}
	# 伤害 → 剩余血量 → 并列淘汰顺延
	var by_damage := _unique_max(_tiebreak_damage, true)
	if by_damage >= 0:
		return {"winner": by_damage, "reason": "damage"}
	var hp := {}
	for i in config.teams.size():
		hp[i] = _team_hp(i)
	var by_hp := _unique_max(hp, false)
	if by_hp >= 0:
		return {"winner": by_hp, "reason": "hp"}
	if config.tiebreak_cascade:
		var cascaded := _cascade_winner()
		if cascaded >= 0:
			return {"winner": cascaded, "reason": "cascade"}
	return {"winner": -1, "reason": "draw"}

## 唯一最大值；并列或全为 0（require_positive 时）返回 -1
func _unique_max(values: Dictionary, require_positive: bool) -> int:
	var best := -1
	var best_value := -INF
	var tie := false
	for key in values.keys():
		var v := float(values[key])
		if v > best_value + 0.001:
			best_value = v
			best = int(key)
			tie = false
		elif absf(v - best_value) <= 0.001:
			tie = true
	if tie or best < 0:
		return -1
	if require_positive and best_value <= 0.001:
		return -1
	return best

## 并列淘汰顺延：先按"伤害 → 剩余血量"找唯一最优；找不到就把并列第一整组淘汰，
## 在剩下的队伍里重新比。全都淘汰光 = 这场就是平局。
## 赛制含义：两队都缩着不打，那就都别拿第一，让第三名捡走。
func _cascade_winner() -> int:
	var alive: Array = []
	for i in config.teams.size():
		alive.append(i)
	var guard := 0
	while not alive.is_empty() and guard < 8:
		guard += 1
		var best := _best_among(alive)
		if best >= 0:
			return best
		var leaders := _leaders_among(alive)
		for team in leaders:
			alive.erase(team)
	if alive.size() == 1:
		return int(alive[0])
	return -1

func _best_among(group: Array) -> int:
	var damage := {}
	var hp := {}
	for i in group:
		damage[i] = float(_tiebreak_damage.get(i, 0.0))
		hp[i] = _team_hp(i)
	var by_damage := _unique_max(damage, true)
	if by_damage >= 0:
		return by_damage
	return _unique_max(hp, false)

## 并列第一的那一组（用于整体淘汰）
func _leaders_among(group: Array) -> Array:
	var best := -INF
	for i in group:
		best = maxf(best, float(_tiebreak_damage.get(i, 0.0)))
	if best <= 0.001:
		for i in group:
			best = maxf(best, _team_hp(i))
		var hp_leaders: Array = []
		for i in group:
			if absf(_team_hp(i) - best) <= 0.001:
				hp_leaders.append(i)
		return hp_leaders
	var leaders: Array = []
	for i in group:
		if absf(float(_tiebreak_damage.get(i, 0.0)) - best) <= 0.001:
			leaders.append(i)
	return leaders

## 队伍剩余血量（只算存活单位）
func _team_hp(team: int) -> float:
	var total := 0.0
	if arena == null:
		return 0.0
	for slot in arena.slots:
		var s := slot as SpawnSlot
		if s == null or s.team_index != team:
			continue
		if not is_instance_valid(s.deployed_unit):
			continue
		var unit = s.deployed_unit
		if not unit.has_method("combat_state"):
			continue
		var st: Dictionary = unit.call("combat_state")
		if st.is_empty() or not bool(st.get("alive", false)):
			continue
		total += float(st.get("hull", 0.0))
	return total

func _objective_held_team() -> int:
	if director == null or director.objective == null:
		return -1
	var point := director.objective
	if point.state != CapturePoint.STATE_HELD:
		return -1
	return point.owner_team

## 击杀计分（含悬赏与终局加权）。这是落后方的"翻盘通道"，但不能白送：
## 只有打死**当前领先方**的单位才吃到悬赏，且悬赏 = 分差 × 比例（有上限）。
func _award_kill(attacker_team: int, victim_team: int) -> void:
	if attacker_team < 0 or attacker_team >= config.teams.size():
		return
	if _tiebreak_active:
		return      # 加时赛不刷分：胜负由加时自己决定
	var mult := _phase_multiplier()
	var points := config.kill_score * mult
	_kill_points[attacker_team] = float(_kill_points.get(attacker_team, 0.0)) + config.kill_score * mult
	if config.bounty_ratio > 0.0 and victim_team >= 0 and victim_team != attacker_team:
		var gap := _bounty_gap()
		var leader := _leader_team()
		if leader == victim_team and gap > 0.0:
			var bounty := minf(gap * config.bounty_ratio, config.bounty_cap) * mult
			points += bounty
			_bounty_points[attacker_team] = float(_bounty_points.get(attacker_team, 0.0)) + bounty
			_bounties_awarded += 1
	_round_score[attacker_team] = float(_round_score.get(attacker_team, 0.0)) + points

## 打死占点方 → 点被打回中立，击杀方白得一部分进度
func _break_hold(attacker_team: int, victim_team: int) -> void:
	if not config.hold_break_enabled:
		return
	if director == null or director.objective == null:
		return
	var point := director.objective
	if point.owner_team < 0 or point.owner_team != victim_team:
		return
	var result := point.break_hold(attacker_team, config.hold_break_credit)
	if bool(result.get("changed", false)):
		_hold_breaks += 1
		_objective_changes += 1

## 当前领先队伍（按本回合得分；没有正分则 -1）
func _leader_team() -> int:
	var best := -1
	var best_score := 0.0
	for i in config.teams.size():
		var sc := float(_round_score.get(i, 0.0))
		if sc > best_score + 0.001:
			best_score = sc
			best = i
	if best_score <= 0.001:
		return -1
	return best

## 领先幅度 = 第一名 - 第二名（悬赏只跟"领先多少"挂钩，不跟绝对分数挂钩）
func _bounty_gap() -> float:
	var first := 0.0
	var second := 0.0
	for i in config.teams.size():
		var sc := float(_round_score.get(i, 0.0))
		if sc > first:
			second = first
			first = sc
		elif sc > second:
			second = sc
	return maxf(first - second, 0.0)

## 终局加权：最后 final_phase_ratio 的回合时间内击杀分翻倍，给"最后还能翻"留窗口
func _phase_multiplier() -> float:
	if config.final_phase_ratio <= 0.0 or config.final_phase_multiplier <= 1.0:
		return 1.0
	if _round_limit <= 0.0:
		return 1.0
	if _round_elapsed >= _round_limit * (1.0 - config.final_phase_ratio):
		return config.final_phase_multiplier
	return 1.0

## 悬赏标记：给领先方每台活车套一圈金环（只是可视化）
func _refresh_bounty_markers() -> void:
	for node in _bounty_markers:
		if is_instance_valid(node):
			node.queue_free()
	_bounty_markers.clear()
	if arena == null:
		return
	var leader := _leader_team()
	if leader < 0 or _bounty_gap() <= 0.0:
		return
	for slot in arena.slots:
		var s := slot as SpawnSlot
		if s == null or s.team_index != leader:
			continue
		var unit := s.deployed_unit
		if not is_instance_valid(unit):
			continue
		var marker := BountyMarker.new()
		arena.add_child(marker)
		marker.attach(unit)
		_bounty_markers.append(marker)

## 夺点计分：只有"独占且已占领"才加分；争夺/衰减都不加
func _accrue(dt: float) -> void:
	if _tiebreak_active:
		return      # 加时赛不计分
	if director == null or director.objective == null:
		return
	var point := director.objective
	if point.state != CapturePoint.STATE_HELD:
		return
	var owner := point.owner_team
	if owner < 0 or owner >= config.teams.size():
		return
	_round_score[owner] = float(_round_score.get(owner, 0.0)) + config.score_per_sec * dt

func _best_round_score() -> float:
	var best := 0.0
	for team in _round_score.keys():
		best = maxf(best, float(_round_score[team]))
	return best

## 回合胜者：得分最高；平手看存活；再平看本回合伤害（没有就判平）
func _round_winner() -> int:
	var best := -1
	var best_score := 0.0
	var tie := false
	for i in config.teams.size():
		var s := float(_round_score.get(i, 0.0))
		if s > best_score + 0.001:
			best_score = s
			best = i
			tie = false
		elif absf(s - best_score) <= 0.001 and s > 0.001:
			tie = true
	if tie:
		return -1
	if best_score <= 0.001:
		return -1
	return best

## 只检查部署，不打。返回 {"ok", "deployed", "rejected", "slots": [...]}
func check() -> Dictionary:
	var slots: Array = []
	var deployed := 0
	var rejected := 0
	if arena != null:
		for i in arena.slots.size():
			var slot: SpawnSlot = arena.slots[i]
			var live := is_instance_valid(slot.deployed_unit)
			if live:
				deployed += 1
			elif slot.last_error != "":
				rejected += 1
			slots.append({
				"index": i,
				"team": slot.team_index,
				"slot": i % MazeGenerator.SLOTS_PER_TEAM,
				"has_scene": slot.entry_scene != null,
				"deployed": live,
				"unit": str(slot.deployed_unit.name) if live else "",
				"error": slot.last_error,
			})
	return {
		"ok": deployed > 0 and rejected == 0,
		"deployed": deployed,
		"rejected": rejected,
		"slots": slots,
		"units_per_team": config.units_per_team() if config != null else 0,
	}

func result() -> Dictionary:
	return _result

func to_dict() -> Dictionary:
	var rows: Array = []
	var total_deployed := 0
	for i in config.teams.size():
		var d := _deployed_of_team(i)
		total_deployed += d
		rows.append({
			"index": i,
			"name": config.team_name(i),
			"deployed": d,
			"kills": int(_kills.get(i, 0)),
			"damage": snappedf(float(_damage.get(i, 0.0)), 0.1),
			"survivors": _alive_of_team(i),
			"score": snappedf(float(_score.get(i, 0.0)), 0.1),
			"kill_points": snappedf(float(_kill_points.get(i, 0.0)), 0.1),
			"bounty_points": snappedf(float(_bounty_points.get(i, 0.0)), 0.1),
			"round_wins": int(_round_wins.get(i, 0)),
		})
	var ranking := _rank(rows)
	var winner := -1
	if not _tiebreak.is_empty() and int(_tiebreak.get("winner_team", -1)) >= 0:
		winner = int(_tiebreak["winner_team"])
		# 加时判出的胜者要排到第一，否则输出会自相矛盾（排名第一却输）
		var reordered: Array = [winner]
		for i in ranking:
			if int(i) != winner:
				reordered.append(int(i))
		ranking = reordered
	elif ranking.size() >= 2:
		var first: Dictionary = rows[ranking[0]]
		var second: Dictionary = rows[ranking[1]]
		# 只有"确有优势"才算赢；全平就是平局（不能因为下标小就当赢）
		if _strictly_better(first, second):
			winner = int(first["index"])
	return {
		"schema": SCHEMA,
		"seed": int(_seeds_used[-1]) if not _seeds_used.is_empty() else config.seed_value,
		"seed_requested": config.seed_value,
		"maps": _seeds_used.duplicate(),
		"duration_sec": config.duration_sec,
		"elapsed_sec": snappedf(_elapsed, 0.01),
		"units_per_team": config.units_per_team(),
		"rounds_configured": config.rounds,
		"rounds": _rounds.duplicate(true),
		"tiebreak": _tiebreak.duplicate(true),
		"teams": rows,
		"ranking": ranking,
		"winner_team": winner,
		"events": {
			"hits": _hits,
			"deaths": _deaths,
			"violations": _violations,
			"objective_changes": _objective_changes,
			"bounties": _bounties_awarded,
			"hold_breaks": _hold_breaks,
			"respawns": _respawns,
			"deployed": total_deployed,
			"rejected": _rejected_count(),
		},
	}

# ---------------- 记分 ----------------

func _on_hit(info: Dictionary) -> void:
	_hits += 1
	var team := int(info.get("attacker_team", -1))
	if team < 0:
		return
	var damage := float(info.get("damage", 0.0))
	if damage > 0.0:
		_damage[team] = float(_damage.get(team, 0.0)) + damage
		if _tiebreak_active:
			_tiebreak_damage[team] = float(_tiebreak_damage.get(team, 0.0)) + damage
	if bool(info.get("killed", false)):
		_kills[team] = int(_kills.get(team, 0)) + 1
		var victim_team := int(info.get("team", -1))
		if _tiebreak_active:
			_tiebreak_first_kill_team = team
			return
		_award_kill(team, victim_team)
		_break_hold(team, victim_team)

func _on_destroyed(info: Dictionary) -> void:
	_deaths += 1
	if not config.respawn_enabled or not _round_active:
		return
	var target = info.get("target")
	if not is_instance_valid(target) or arena == null:
		return
	for slot in arena.slots:
		var s := slot as SpawnSlot
		if s == null or s.deployed_unit != target:
			continue
		s.deployed_unit = null
		var team := s.team_index
		_pending_respawns.append({
			"slot": s,
			"team": team,
			"at": _round_elapsed + _respawn_delay_for(team),
		})
		return

## 复活时长：死亡时刻越靠后越短；追分阶段（有队已占领夺点）按配置秒复活
func _respawn_delay_for(team: int) -> float:
	var chasing := false
	var owner_score := 0.0
	if director != null and director.objective != null:
		var point := director.objective
		if point.state == CapturePoint.STATE_HELD and point.owner_team >= 0:
			chasing = true
			owner_score = float(_round_score.get(point.owner_team, 0.0))
	var trailing := float(_round_score.get(team, 0.0)) + 0.001 < owner_score
	return RespawnRule.delay(_round_elapsed, _round_limit, config.respawn_early,
		config.respawn_late, chasing, config.respawn_instant_mode, trailing)

func _process_respawns() -> void:
	if _pending_respawns.is_empty() or arena == null:
		return
	var still: Array = []
	for row in _pending_respawns:
		var s := row["slot"] as SpawnSlot
		if s == null or not is_instance_valid(s):
			continue
		if _round_elapsed + 0.0001 < float(row["at"]):
			still.append(row)
			continue
		if is_instance_valid(s.deployed_unit):
			continue
		if s.deploy(false) != null:
			_respawns += 1
	_pending_respawns = still

func _on_violation(_info: Dictionary) -> void:
	_violations += 1

func _on_objective_changed(_info: Dictionary) -> void:
	_objective_changes += 1

# ---------------- 统计 ----------------

func _deployed_of_team(team: int) -> int:
	var n := 0
	if arena == null:
		return 0
	for i in arena.slots.size():
		var slot: SpawnSlot = arena.slots[i]
		if slot.team_index != team:
			continue
		if slot.entry_scene == null:
			continue
		if is_instance_valid(slot.deployed_unit):
			n += 1
	return n

func _alive_of_team(team: int) -> int:
	var n := 0
	if arena == null:
		return 0
	for i in arena.slots.size():
		var slot: SpawnSlot = arena.slots[i]
		if slot.team_index != team:
			continue
		if not is_instance_valid(slot.deployed_unit):
			continue
		var unit = slot.deployed_unit
		if unit.has_method("is_alive"):
			if bool(unit.call("is_alive")):
				n += 1
		else:
			n += 1
	return n

func _teams_alive() -> int:
	var n := 0
	for i in config.teams.size():
		if _deployed_of_team(i) > 0 and _alive_of_team(i) > 0:
			n += 1
	return n

func _rejected_count() -> int:
	var n := 0
	if arena == null:
		return 0
	for slot in arena.slots:
		var s := slot as SpawnSlot
		if s != null and not is_instance_valid(s.deployed_unit) and s.last_error != "":
			n += 1
	return n

func _rank(rows: Array) -> Array:
	var idx: Array = []
	for i in rows.size():
		idx.append(i)
	idx.sort_custom(func(a: int, b: int) -> bool: return _better(rows[a] as Dictionary, rows[b] as Dictionary))
	return idx

## 系列赛排序：回合胜场 ↓ → 总得分 ↓ → 击杀 ↓ → 存活 ↓
func _strictly_better(a: Dictionary, b: Dictionary) -> bool:
	if int(a["round_wins"]) != int(b["round_wins"]):
		return int(a["round_wins"]) > int(b["round_wins"])
	if not is_equal_approx(float(a["score"]), float(b["score"])):
		return float(a["score"]) > float(b["score"])
	if int(a["kills"]) != int(b["kills"]):
		return int(a["kills"]) > int(b["kills"])
	if not is_equal_approx(float(a["damage"]), float(b["damage"])):
		return float(a["damage"]) > float(b["damage"])
	return int(a["survivors"]) > int(b["survivors"])

func _better(a: Dictionary, b: Dictionary) -> bool:
	if int(a["round_wins"]) != int(b["round_wins"]):
		return int(a["round_wins"]) > int(b["round_wins"])
	if not is_equal_approx(float(a["score"]), float(b["score"])):
		return float(a["score"]) > float(b["score"])
	if int(a["kills"]) != int(b["kills"]):
		return int(a["kills"]) > int(b["kills"])
	if not is_equal_approx(float(a["damage"]), float(b["damage"])):
		return float(a["damage"]) > float(b["damage"])
	if int(a["survivors"]) != int(b["survivors"]):
		return int(a["survivors"]) > int(b["survivors"])
	# 全平也要有确定顺序（否则同一场比赛两次跑出不同排名）
	return int(a["index"]) < int(b["index"])
