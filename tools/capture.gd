extends Node

func _ready() -> void:
	var packed: PackedScene = load("res://arena/scene/main.tscn")
	var main = packed.instantiate()
	add_child(main)
	for i in 12:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path("res://.shot/arena.png")
	var err := img.save_png(path)
	print("capture -> %s err=%d size=%s" % [path, err, str(img.get_size())])
	print("draw_calls=%d objects=%d video_mem=%.1fMB" % [
		Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
	])
	get_tree().quit(0)
