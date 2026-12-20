extends Node
## Visual driver: the condition settings ("effect on tokens") – preview left, cards right – in a Compendium entry and in
## the manager dialog's content.
##   tools/shot.sh compendium /tmp/dmc-shots-cond-page/last.png 5 '{}' res://tests/conditions_page_shot.gd
## Shots in DMC_SHOT_OUT (default /tmp/dmc-shots-cond-page): 1_both (effect + symbol), 2_empty (no pictures),
## 3_compendium_symbol (the Compendium picture as the symbol, dark ground), 4_narrow (preview above the cards).

var OUT := OS.get_environment("DMC_SHOT_OUT") if not OS.get_environment("DMC_SHOT_OUT").is_empty() else "/tmp/dmc-shots-cond-page"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func shot(step: String, wait: int = 14) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(OUT)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT.path_join(step + ".png"))
		print("SHOT step ", step)


func view(id: String) -> Control:
	for c in get_tree().root.get_children():
		var views: Variant = c.get("_views")
		if views is Dictionary and (views as Dictionary).has(id):
			return views[id]
	return null


## A picture: a soft ring (aura), a disc (symbol) or a gradient card, on a see-through ground.
func _picture(name: String, kind: String, a: Color, b: Color, cat: String) -> String:
	var n := 256
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var r := Vector2(x - n * 0.5, y - n * 0.5).length() / (n * 0.5)
			var c := a.lerp(b, float(x + y) / float(2 * n))
			match kind:
				"ring":
					c.a = clampf(1.0 - absf(r - 0.78) * 6.0, 0.0, 1.0)
				"disc":
					c.a = 1.0 if r < 0.9 else 0.0
			img.set_pixel(x, y, c)
	var p := App.cache_dir("cond_page_shot").path_join(name + ".png")
	img.save_png(p)
	return str(Library.import_file(p, {"category": cat}).get("id", ""))


func run() -> void:
	I18n.setup("de")
	await Library.wait_idle()
	var aura := _picture("aura", "ring", Color("#e0a84a"), Color("#e5484d"), "effect")
	var mark := _picture("mark", "disc", Color("#3b6fd9"), Color("#9ad0ff"), "other")
	var card := _picture("card", "card", Color("#5a2b6b"), Color("#f2e3b0"), "other")
	ConditionStore.set_def("", "Prone", {"art": {"asset_id": aura, "placement": "under", "scale": 1.6}, "badge": {"asset_id": mark}, "picture": {"asset_id": card}})
	ConditionStore.set_def("", "Stunned", {"picture": {"asset_id": card}, "badge": {"use_picture": true}})
	await Library.wait_idle()
	var v := view("compendium")
	v.call("open", {"entry_id": "cond:Prone"})
	await shot("1_both")
	v.call("open", {"entry_id": "cond:Blinded"})
	await shot("2_empty")
	v.call("open", {"entry_id": "cond:Stunned"})
	await frames(4)
	for p in v.find_children("Preview", "", true, false):
		if p is ConditionPreview:
			(p as ConditionPreview).dark = true
	await shot("3_compendium_symbol")
	get_window().size = Vector2i(980, 700)
	v.call("open", {"entry_id": "cond:Prone"})
	await shot("4_narrow", 24)
