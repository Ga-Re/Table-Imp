extends Node
## Visual driver: the pictures of compendium entries (CompArtBar) left of the entry – formats, monster, no picture,
## the controls under the pointer, a narrow pane.
##   tools/shot.sh compendium /tmp/dmc-shots-comp-art/last.png 5 '{}' res://tests/comp_art_shot.gd
## Shots in DMC_SHOT_OUT (default /tmp/dmc-shots-comp-art): 1_wide, 2_tall, 3_monster, 4_hover, 5_none, 6_narrow, 7_card_square / 8_card_wide (the hover card).

var OUT := OS.get_environment("DMC_SHOT_OUT") if not OS.get_environment("DMC_SHOT_OUT").is_empty() else "/tmp/dmc-shots-comp-art"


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


func _entry(type: String, key: String, name: String) -> Dictionary:
	var body := "A longer text of %s, so the entry has something to read next to its picture.\n\n" % name
	for i in 6:
		body += "Paragraph %d. The quick brown fox jumps over the lazy dog and keeps on running through the whole line of the entry until it wraps.\n\n" % (i + 1)
	return {"id": "shot:%s:%s" % [type, key], "source": "shot", "system": "dnd5e-2024", "type": type, "name": name, "summary": "", "tags": [],
		"num": 0.0, "data": {}, "body_md": body, "license": "CC-BY-4.0", "url": ""}


## A picture of w × h: a gradient, or (round) a disc on a see-through ground.
func _picture(name: String, w: int, h: int, a: Color, b: Color, round_shape := false, cat := "other") -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var c := a.lerp(b, float(x + y) / float(w + h))
			if round_shape and Vector2(x - w * 0.5, y - h * 0.5).length() > w * 0.48:
				c = Color(0, 0, 0, 0)
			img.set_pixel(x, y, c)
	var p := App.cache_dir("comp_art_shot").path_join(name + ".png")
	img.save_png(p)
	return str(Library.import_file(p, {"category": cat}).get("id", ""))


func run() -> void:
	await Library.wait_idle()
	var p := App.cache_dir("comp_art_shot").path_join("shot.json")
	Store.write_json(p, {"format": 1, "kind": "compendium_source", "manifest": {"id": "shot", "name": "Shot pack", "system": "dnd5e-2024", "language": "en",
		"license": "CC-BY-4.0", "version": "1.0"}, "entries": [_entry("item", "rope", "Rope"), _entry("spell", "light", "Light"),
		_entry("monster", "goblin", "Goblin"), _entry("item", "torch", "Torch")]})
	await Compendium.install_package(p)
	for s in Compendium.sources():
		Compendium.set_source_enabled(str(s["id"]), true)
	CompArt.set_art("shot:item:rope", {"asset_id": _picture("wide", 640, 360, Color("#2b4a6b"), Color("#e0a84a"))})
	CompArt.set_art("shot:spell:light", {"asset_id": _picture("tall", 360, 600, Color("#5a2b6b"), Color("#f2e3b0"))})
	CompArt.set_art("shot:monster:goblin", {"portrait_asset": _picture("portrait", 420, 560, Color("#30502a"), Color("#c9d27a"), false, "portrait"),
		"token_asset": _picture("token", 256, 256, Color("#7a2b2b"), Color("#e0a84a"), true, "token")})
	await Library.wait_idle()
	var v := view("compendium")
	v.call("open", {"entry_id": "shot:item:rope"})
	await shot("1_wide")
	v.call("open", {"entry_id": "shot:spell:light"})
	await shot("2_tall")
	v.call("open", {"entry_id": "shot:monster:goblin"})
	await shot("3_monster")
	var bar := v.get("_art_bar") as CompArtBar
	for o in bar.find_children("Over", "Control", true, false):
		(o as Control).visible = true
	# as under the pointer: the same sizing the hover does (a warp, so the picture's own check sees the pointer)
	var pic := bar.ctl["Choose_portrait_asset"] as Control
	get_viewport().warp_mouse(pic.get_global_rect().get_center())
	await frames(3)
	bar.call("_rehot")
	await shot("4_hover")
	v.call("open", {"entry_id": "shot:item:torch"})
	await shot("5_none")
	# the hover card of an entry with a picture: the picture over the whole width, the text below
	var square := _picture("square", 512, 512, Color("#3a2a20"), Color("#e9d9b0"))
	CompArt.set_art("shot:item:torch", {"asset_id": square})
	await Library.wait_idle()
	for step: Array in [["7_card_square", "shot:item:torch"], ["8_card_wide", "shot:item:rope"]]:
		get_viewport().warp_mouse(Vector2(1500, 1100))
		TermHover.show_card(AppLinks.href("cmp", str(step[1])), Vector2(420, 120))
		await shot(str(step[0]))
	TermHover.close_card()
	get_window().size = Vector2i(980, 700)
	v.call("open", {"entry_id": "shot:monster:goblin"})
	await shot("6_narrow", 24)
