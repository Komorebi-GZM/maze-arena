extends TankAgent

## 测试夹具：只会"朝夺点方向开、撞墙就倒车转向"。**没有任何战术**，不是给队伍的示例。
## 唯一用途：证明"能动的车 → 能占点 → 比分真的出现"这条链是通的。

func _decide(obs: Dictionary) -> Dictionary:
	var rays: Array = obs["rays"]
	var front := float(rays[int(rays.size()) / 2])
	if front < 0.25:
		return TankControl.action(-0.5, 1.0, 0.0, false)   # 贴脸：倒车右转
	var zone: Dictionary = obs.get("objective", {})
	if zone.is_empty():
		return TankControl.action(0.8, 0.0, 0.0, false)
	if bool(zone.get("inside", false)):
		return TankControl.action(0.0, 0.0, 0.0, false)     # 站住拿分
	return TankControl.action(0.8, signf(float(zone["bearing_sin"])) * 0.8, 0.0, false)
