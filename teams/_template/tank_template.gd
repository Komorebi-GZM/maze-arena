extends TankAgent

## 模板坦克：**什么都不做**，只保证"能被场地接收"。
##
## 用法：
##   1. 复制整个 `teams/_template/` 到 `teams/<你的队名>/`；
##   2. 改 `_decide(obs)`（作战逻辑缝）与 `spec`（参数，见 docs/tank-skeleton.md）；
##   3. 在 `teams/<队名>/match.json` 的 units 里填你的 `.tscn` 路径；
##   4. `bash tools/launch.sh check --config=...` 自查，再 `match` 打一局。
##
## 不要修改 `arena/**` 与 `tank/**`：那是所有队伍共用的场地与骨架。
## 你能动的只有：这个目录里的脚本、场景、你自己的 `TankSpec` 数值。

## 唯一需要你写的方法：读观测，出动作。
## 动作四元组：{throttle:-1..1, steer:-1..1, turret:-1..1, fire:bool, weapon:"ap|heat|mg"}
## 观测（定长 16 + sensor_rays）：见 docs/match-entry.md 的"观测"一节。
func _decide(obs: Dictionary) -> Dictionary:
	# 模板：原地不动、不开火。把它换成你的算法。
	return TankControl.idle()
