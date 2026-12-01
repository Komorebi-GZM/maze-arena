class_name MLPPolicy
extends RefCounted

## 把训练好的小网络搬进 Godot：纯 GDScript 前向传播，**不需要任何 ML 运行时**。
##
## 权重文件格式（JSON）：
##   {"obs_size": 33, "action_size": 4,
##    "layers": [{"w": [[...obs_size 个...], ...hidden 行], "b": [...hidden]},
##               {"w": [[...hidden 个...], ...action_size 行], "b": [...action_size]}]}
##
## 约定：每层都过 tanh（隐藏层是激活，输出层是动作压缩到 [-1,1]，与 SB3 的 squash 一致）。
## 导出脚本见 examples/rl/export_policy.py；四层以内的 MLP 足够打这个游戏。

var obs_size := 0
var action_size := 4
var ready := false
var error := ""

var _weights: Array = []
var _bias: Array = []

func load_json(path: String) -> bool:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		error = "读不到权重文件: %s" % path
		return false
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		error = "权重文件不是 JSON 对象"
		return false
	return load_dict(parsed)

func load_dict(data: Dictionary) -> bool:
	ready = false
	error = ""
	obs_size = int(data.get("obs_size", 0))
	action_size = int(data.get("action_size", 4))
	var layers = data.get("layers", [])
	if not (layers is Array) or (layers as Array).is_empty():
		error = "layers 为空"
		return false
	_weights.clear()
	_bias.clear()
	var prev := obs_size
	for row in (layers as Array):
		if not (row is Dictionary):
			error = "layer 不是对象"
			return false
		var w = (row as Dictionary).get("w", [])
		var b = (row as Dictionary).get("b", [])
		if not (w is Array) or not (b is Array) or (w as Array).size() != (b as Array).size():
			error = "w/b 维度不匹配"
			return false
		for r in (w as Array):
			if not (r is Array) or (r as Array).size() != prev:
				error = "某行权重长度与上一层不一致（期望 %d）" % prev
				return false
		_weights.append(w)
		_bias.append(b)
		prev = (b as Array).size()
	if prev != action_size:
		error = "最后一层输出 %d 与 action_size=%d 不一致" % [prev, action_size]
		return false
	ready = true
	return true

func forward(obs: PackedFloat32Array) -> PackedFloat32Array:
	var x := obs
	if not ready or obs.size() != obs_size:
		return PackedFloat32Array()
	for i in _weights.size():
		var w: Array = _weights[i]
		var b: Array = _bias[i]
		var out := PackedFloat32Array()
		out.resize(b.size())
		for row in b.size():
			var weights: Array = w[row]
			var sum := float(b[row])
			for col in weights.size():
				sum += float(weights[col]) * float(x[col])
			out[row] = tanh(sum)
		x = out
	return x

## 直接给 TankAgent 用：观测 → 动作字典
func act(obs: PackedFloat32Array) -> Dictionary:
	var out := forward(obs)
	if out.size() < 4:
		return TankControl.idle()
	return TankControl.action(out[0], out[1], out[2], out[3] > 0.0)
