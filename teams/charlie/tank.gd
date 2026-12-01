extends TankAgent

## charlie 的作战逻辑。**只改这个文件里的 _decide()**（参数改 spec.tres）。
## 协议与观测字段见 docs/match-entry.md；可调 API 见 docs/api-surface.md。
##
## obs 里最常用：
##   obs["rays"]                        前向射线，0 = 贴脸，1 = 通畅
##   obs["contact"]                     {} 或 {distance, bearing_sin, bearing_cos}（sin>0 在右边）
##   obs["objective"]                   {distance, bearing_sin, bearing_cos, inside, owner_team, state, progress}
##   obs["combat"]                      {alive, hull, turret, track, can_fire, cooldown_remaining, ...}
##
## 返回 TankControl.action(throttle, steer, turret, fire, weapon)：
##   throttle>0 前进 / steer>0 右转 / turret>0 炮塔右转 / weapon: "ap"|"heat"|"mg"

func _decide(obs: Dictionary) -> Dictionary:
	# TODO: 你的算法。下面是"能跑但什么都不做"的起点。
	return TankControl.idle()
