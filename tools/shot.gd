extends SceneTree
## Windowed screenshot helper (needs a display, NOT headless):
## NOTE: -s scripts compile BEFORE autoloads exist: never reference class_names here that use autoloads.
##   DMC_WORKSPACE=/tmp/ws godot --path . -s res://tools/shot.gd -- <view_id> <out.png> [frames] [json-args]
## Boots the main scene, opens the view, waits, saves the root viewport as PNG.

func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	OS.low_processor_usage_mode = false
	var a := OS.get_cmdline_user_args()
	var view := a[0] if a.size() > 0 else "dashboard"
	var out := a[1] if a.size() > 1 else "user://shot.png"
	var frames := int(a[2]) if a.size() > 2 else 40
	var args: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	for i in 10:
		await process_frame
	root.get_node("App").call("navigate", view, args if args is Dictionary else {})
	# optional driver script: `extends Node`, `func run() -> void` (may await) — seed data, click
	# through the UI, call App.navigate again ... It runs with autoloads available.
	if a.size() > 4 and not a[4].is_empty():
		var drv: Node = (load(a[4]) as GDScript).new()
		root.add_child(drv)
		await drv.call("run")
	# integrate (wave 8, mapgap-fix request): the app (or a driver via App.set_continuous) may have switched
	# low-processor mode back on; an idle view then never draws again and frame_post_draw never arrives.
	OS.low_processor_usage_mode = false
	for i in frames:
		await process_frame
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out)
	print("SHOT saved %s (%dx%d)" % [out, img.get_width(), img.get_height()])
	quit(0)
