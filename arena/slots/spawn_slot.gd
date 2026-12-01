class_name SpawnSlot
extends Marker3D

@export var team_index: int = 0
## 外部单位场景：由接入方在编辑器里拖入，场地代码不硬编码任何外部路径。
@export var entry_scene: PackedScene

## 尝试部署；成功返回实例，失败返回 null 并打印全部拒绝原因。
func deploy() -> Node3D:
	if entry_scene == null:
		return null
	var instance := entry_scene.instantiate() as Node3D
	if instance == null:
		printerr("SpawnSlot(team %d): 场景根节点不是 Node3D，拒绝部署" % team_index)
		return null
	add_child(instance)
	instance.transform = Transform3D.IDENTITY
	var result := DeploymentValidator.validate(instance)
	if not result["ok"]:
		printerr("SpawnSlot(team %d) 拒绝部署: %s" % [team_index, ", ".join(result["reasons"])])
		remove_child(instance)
		instance.free()
		return null
	print("SpawnSlot(team %d): 已部署 %s（尺寸 %s）" % [team_index, instance.name, str(result["size"])])
	return instance
