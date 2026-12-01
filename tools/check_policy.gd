extends Node

## 校验训练权重能否被 Godot 侧加载：`bash tools/launch.sh policy --policy=res://teams/alpha/policy.json`
## 只做"能不能加载 + 前向一次"，不做任何仿真。

func _ready() -> void:
	var args := ArenaCli.parse_args(OS.get_cmdline_user_args())
	var path := String(args.get("policy", ""))
	if path.is_empty():
		printerr("缺少 --policy=<权重 json>")
		get_tree().quit(2)
		return
	if not path.begins_with("res://") and not path.begins_with("/"):
		path = "res://" + path
	var policy := MLPPolicy.new()
	var ok := policy.load_json(path)
	var probe := PackedFloat32Array()
	if ok:
		probe.resize(policy.obs_size)
		for i in probe.size():
			probe[i] = 0.0
		probe = policy.forward(probe)
	print("POLICY ", JSON.stringify({
		"ok": ok, "path": path, "obs_size": policy.obs_size,
		"action_size": policy.action_size, "error": policy.error,
		"output": Array(probe),
	}))
	get_tree().quit(0 if ok else 1)
