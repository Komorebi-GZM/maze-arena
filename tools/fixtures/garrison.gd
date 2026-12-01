extends TankAgent

## 测试夹具：开局把自己瞬移到夺点中心、然后站着不动。
## **只为端到端证明"占点 → 计分 → 回合结果"这条链**，不是给队伍的示例（这算作弊行为）。
## 用 director.teleport_unit() 瞬移，否则会被防瞬移判定弹回出生点。

@export var spawn_at_center := true

func _after_build() -> void:
	if not spawn_at_center:
		return
	var director := find_director()
	if director != null and director.objective != null:
		director.teleport_unit(self, director.objective.center)

func _decide(_obs: Dictionary) -> Dictionary:
	return TankControl.idle()
