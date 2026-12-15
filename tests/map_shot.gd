extends SceneTree
## Windowed screenshot of the map demo (needs a display, NOT headless):
##   DMC_WORKSPACE=/tmp/ws godot --path . -s res://tests/map_shot.gd -- <out.png> [player]
## Loads everything at runtime (a -s script compiles before autoloads exist).

func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	OS.low_processor_usage_mode = false
	var a := OS.get_cmdline_user_args()
	var out := a[0] if a.size() > 0 else "user://map_shot.png"
	var demo: Control = (load("res://map/demo/map_demo.gd") as GDScript).new()
	root.add_child(demo)
	for i in 30:
		await process_frame
	var view: Object = demo.get("view")
	var doc: Dictionary = demo.get("doc")
	# walk the first PC through the open door towards the lower room
	var id := str(doc["tokens"][0]["id"])
	for p: Vector2 in [Vector2(750, 850), Vector2(750, 1050)]:
		view.call("move_token", id, p)
		for i in 10:
			await process_frame
	view.call("fog_reveal_rect", Rect2(1900, 1300, 500, 400))
	var mode := a[1] if a.size() > 1 else "gm"
	if mode == "player" or mode == "explored":
		view.call("set_player_preview", true)
	if mode == "explored":
		# both PCs leave room A -> it must stay "explored" (dimmed); then save / reset / restore
		view.call("move_token", id, Vector2(650, 1500))
		view.call("move_token", str(doc["tokens"][1]["id"]), Vector2(750, 1050))
		for i in 6:
			await process_frame
		view.call("move_token", str(doc["tokens"][1]["id"]), Vector2(850, 1500))
		doc["grid"]["type"] = "hex_h"
		doc["grid"]["color"] = "#ffffff"
		view.call("update_grid")
		for i in 10:
			await process_frame
		var png := out.get_basename() + "_mask.png"
		print("fog saved: ", view.call("fog_save", png))
		view.call("fog_reset")
		for i in 6:
			await process_frame
		print("fog loaded: ", view.call("fog_load", png))
	for i in 40:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out)
	print("SHOT saved %s (%dx%d)" % [out, img.get_width(), img.get_height()])
	quit(0)
