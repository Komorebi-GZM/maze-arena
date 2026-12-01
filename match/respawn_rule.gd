class_name RespawnRule
extends RefCounted

## 复活时长函数：**输入死亡时刻，输出复活时长**。
##
##   delay = lerp(early, late, 死亡时刻 / 回合时长)     ← 越靠后越快
##   追分阶段（有队伍已完全占领夺点并正在得分）→ 0（秒复活）
##
## 为什么这样设计：
##   - 前期死亡代价高 → 认真打，不乱冲；
##   - 后期复活快 → 比赛结尾必然是连续交火，而不是"先死就躺到底"；
##   - 追分阶段秒复活 → 领先方无法靠"杀人清场"把时间耗完，追分方永远有人能压上。
##
## 纯函数，方便断言：给定死亡时刻就能算出复活时长，不看任何全局状态。

## instant_mode:
##   "all"      → 追分阶段所有队秒复活（默认，对称）
##   "trailing" → 只有分数落后于占领方的队秒复活（对落后方更强）
const MODE_ALL := "all"
const MODE_TRAILING := "trailing"

static func delay(death_sec: float, round_sec: float, early: float, late: float,
		chasing := false, instant_mode := MODE_ALL, is_trailing := true) -> float:
	var d := maxf(early, 0.0)
	if round_sec > 0.0 and not is_equal_approx(early, late):
		var t := clampf(death_sec / round_sec, 0.0, 1.0)
		d = lerpf(maxf(early, 0.0), maxf(late, 0.0), t)
	if chasing:
		if instant_mode == MODE_ALL:
			return 0.0
		if instant_mode == MODE_TRAILING and is_trailing:
			return 0.0
	return maxf(d, 0.0)
