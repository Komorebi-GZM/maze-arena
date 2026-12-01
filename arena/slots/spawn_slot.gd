class_name SpawnSlot
extends Marker3D

@export var team_index: int = 0
## 外部单位场景：由接入方在编辑器里拖入，场地代码不硬编码任何外部路径。
@export var entry_scene: PackedScene
## 当前部署在该槽的单位实例（未部署/已被销毁时为 null）。只读，供清单与复盘查询。
var deployed_unit: Node3D = null
## 最近一次部署失败的原因（空 = 没被拒）。队伍排错要看这个，不能只靠 stderr。
var last_error := ""

## 找到"自己所属场地"的裁判：同场景可能有多个场地（工具/测试），
## 不能盲取 group 里的第一个，否则单位会登记到别人的裁判上。
func find_director() -> CombatDirector:
	var node := get_parent()
	while node != null:
		if node is ArenaMain:
			return (node as ArenaMain).combat
		node = node.get_parent()
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(CombatDirector.GROUP) as CombatDirector

## 尝试部署；成功返回实例，失败返回 null 并打印全部拒绝原因。
func deploy(verbose := true) -> Node3D:
	last_error = ""
	if entry_scene == null:
		last_error = "槽位为空（没有配置场景）"
		return null
	var root := entry_scene.instantiate()
	var instance := root as Node3D
	if instance == null:
		last_error = "场景根节点不是 Node3D"
		printerr("SpawnSlot(team %d): 场景根节点不是 Node3D，拒绝部署" % team_index)
		root.free()
		return null
	# 根类型在入树前就挡掉：不让不合格场景的 _ready 先执行一遍（可能注册全局状态）。
	if not (instance is CharacterBody3D or instance is RigidBody3D):
		last_error = "根节点必须是 CharacterBody3D 或 RigidBody3D，实际为 %s" % instance.get_class()
		printerr("SpawnSlot(team %d) 拒绝部署: %s" % [team_index, last_error])
		root.free()
		return null
	# 入树前定好变换，避免单位脚本在 _ready 里缓存到错误的全局位置。
	instance.transform = Transform3D.IDENTITY
	add_child(instance)
	var result := DeploymentValidator.validate(instance)
	if not result["ok"]:
		last_error = ", ".join(PackedStringArray(result["reasons"]))
		printerr("SpawnSlot(team %d) 拒绝部署: %s" % [team_index, last_error])
		remove_child(instance)
		instance.free()
		return null
	var director := find_director()
	if director != null:
		var reg: Dictionary = director.register_unit(instance, team_index)
		if not reg.get("ok", false):
			last_error = "对抗规则校验: %s" % str(reg.get("reason", ""))
			printerr("SpawnSlot(team %d) 拒绝部署: %s" % [team_index, last_error])
			remove_child(instance)
			instance.free()
			return null
	if verbose:
		print("SpawnSlot(team %d): 已部署 %s（尺寸 %s）" % [team_index, instance.name, str(result["size"])])
	deployed_unit = instance
	return instance
