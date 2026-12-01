class_name CapturePoint
extends RefCounted

## 夺点的**纯逻辑**：谁在圈里、占了多少、现在归谁。
## 不含计分/回合——那些属于比赛层（match/），场地只负责"物理事实"。
##
## 规则（写死，四队一致）：
##   圈内只有一队在 → 进度朝该队涨；涨满即占领
##   圈内两队以上   → 争夺，进度冻结（不会偷偷涨）
##   圈内没人       → 进度朝中立回落；归零即变中立
##   已有归属时被敌方抢 → 进度先归零再重新涨（不保留敌方进度）

const STATE_NEUTRAL := "neutral"
const STATE_CAPTURING := "capturing"
const STATE_HELD := "held"
const STATE_CONTESTED := "contested"
const STATE_DECAYING := "decaying"

var center := Vector3.ZERO
var radius := 8.0
var capture_sec := 4.0
var decay_sec := 6.0

var owner_team := -1
var pending_team := -1
var progress := 0.0
var state := STATE_NEUTRAL

func contains(pos: Vector3) -> bool:
	var flat := Vector2(pos.x - center.x, pos.z - center.z)
	return flat.length() <= radius

## presence: {team:int -> count:int}，只传圈内的存活单位。
## 返回 {"changed": bool, "state": String, "owner": int, "progress": float}
func tick(delta: float, presence: Dictionary) -> Dictionary:
	var present: Array[int] = []
	for team in presence.keys():
		if int(presence[team]) > 0:
			present.append(int(team))

	var prev_owner := owner_team
	var prev_state := state

	if present.is_empty():
		if owner_team >= 0 or progress > 0.0:
			progress = maxf(0.0, progress - delta / maxf(decay_sec, 0.1))
			state = STATE_DECAYING
			if progress <= 0.0:
				owner_team = -1
				pending_team = -1
				state = STATE_NEUTRAL
		else:
			state = STATE_NEUTRAL
	elif present.size() > 1:
		state = STATE_CONTESTED
	else:
		var team: int = present[0]
		if team == owner_team:
			progress = 1.0
			pending_team = team
			state = STATE_HELD
		else:
			if pending_team != team:
				# 换人抢点：对方/中立进度一律作废，从头开始
				pending_team = team
				progress = 0.0
			progress = clampf(progress + delta / maxf(capture_sec, 0.1), 0.0, 1.0)
			if progress >= 1.0:
				owner_team = team
				state = STATE_HELD
			else:
				state = STATE_CAPTURING

	return {
		"changed": owner_team != prev_owner or state != prev_state,
		"state": state,
		"owner": owner_team,
		"progress": progress,
	}

## 占点方被打死时调用：点直接变中立，击杀方白得 credit 比例的进度（"打断"的奖励）。
## 说明：不做"扣部分进度"，因为占点方只要还站在圈里，下一帧就会把进度补回 1.0，
## 部分扣减等于没扣——必须真的把归属打掉。
func break_hold(credit_team: int, credit_ratio: float) -> Dictionary:
	if owner_team < 0 and progress <= 0.0:
		return {"changed": false, "owner_team": owner_team, "progress": progress}
	var previous := owner_team
	owner_team = -1
	progress = clampf(credit_ratio, 0.0, 0.999)
	pending_team = credit_team if progress > 0.0 else -1
	state = STATE_CAPTURING if progress > 0.0 else STATE_NEUTRAL
	return {
		"changed": true, "previous_owner": previous, "owner_team": owner_team,
		"progress": progress, "credit_team": credit_team,
	}

func to_dict() -> Dictionary:
	return {
		"center": [center.x, center.y, center.z],
		"radius": radius,
		"capture_sec": capture_sec,
		"decay_sec": decay_sec,
		"owner_team": owner_team,
		"pending_team": pending_team,
		"progress": snappedf(progress, 0.001),
		"state": state,
	}

func reset() -> void:
	owner_team = -1
	pending_team = -1
	progress = 0.0
	state = STATE_NEUTRAL
