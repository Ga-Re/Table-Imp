extends Node
## notesimg-fix screenshot driver: (1) picture inserted at runtime after a paragraph (must not cover it),
## (2) a picture whose file name has parentheses in the rich editor + Markdown preview, (3) a RichTextLabel fed by
## Markdown.to_bbcode() default (TV handout path) — placeholder first, picture filled in by the worker decode.
##   NF_SIZE=max|min NF_OUT=<dir> tools/shot.sh notes <dir>/last.png 2 '{}' res://tests/notesimg_fix_shot.gd

var _out := "/tmp/dmc-shots-w9-notesimg-fix"
var _size := "max"


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _view(id: String) -> Control:
	for c in get_tree().root.get_children():
		var v: Variant = c.get("_views")
		if v is Dictionary and (v as Dictionary).has(id):
			return v[id]
	return null


func _shot(name: String, wait: int = 10) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(_out)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(_out.path_join("%s_%s.png" % [_size, name]))
		print("SHOT step ", name)


func _png(path: String, w: int, h: int, c: Color) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(c)
	img.fill_rect(Rect2i(w / 4, h / 4, w / 2, h / 2), c.inverted())
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


func run() -> void:
	_out = OS.get_environment("NF_OUT") if not OS.get_environment("NF_OUT").is_empty() else _out
	_size = OS.get_environment("NF_SIZE") if not OS.get_environment("NF_SIZE").is_empty() else "max"
	var win := get_window()
	if _size == "min":
		win.mode = Window.MODE_WINDOWED
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	var cid := str(Campaigns.create_campaign("Fix").get("id", ""))
	var src := App.workspace.path_join("_src")
	var v := _view("notes")
	# (1) runtime insertion after the caret paragraph
	var n := Notes.create_note(cid, "Inserted", {"body": "First paragraph.\n\nSecond paragraph.\n", "player_visible": true})
	await frames(6)
	v.call("open", {"note_id": n["id"]})
	await frames(30)
	var md: MarkdownEditor = v.find_children("*", "MarkdownEditor", true, false)[0]
	var rich := md.get_rich_editor()
	rich.document.set_caret(Vector2i(1, 5))
	var got := {"n": 0}
	md.images_added.connect(func(_l: PackedStringArray) -> void: got["n"] += 1)
	md.add_images([_png(src.path_join("inserted.png"), 300, 160, Color("#8f3d6e"))])
	for i in 180:
		if got["n"] > 0:
			break
		await get_tree().process_frame
	await _shot("01_runtime_insert", 30)
	# (2) parentheses in the file name (Obsidian writes spaces as %20, parentheses raw)
	var p := Notes.create_note(cid, "Parentheses", {"folder": "Maps"})
	_png(Notes.attachments_dir(p).path_join("map (1).png"), 320, 180, Color("#3d6e8f"))
	p["body"] = "Map from the vault:\n\n![Map (1)](../attachments/map%20(1).png)\n\nText below the map.\n"
	Notes.save_note(p)
	v.call("open", {"note_id": p["id"]})
	await frames(30)
	await _shot("02_parens_rich", 20)
	md.set_view("markdown")
	md.set_mode("split")
	await frames(30)
	await _shot("03_parens_split", 20)
	md.set_view("rich")
	# (3) to_bbcode default (TV handout path): no main-thread decode, placeholder filled in place
	var big := Image.create(3000, 2000, false, Image.FORMAT_RGB8)
	big.fill(Color("#557744"))
	big.fill_rect(Rect2i(750, 500, 1500, 1000), Color("#e0c060"))
	var big_path := Notes.attachments_dir(p).path_join("handout-big.png")
	big.save_png(big_path)
	var t0 := Time.get_ticks_usec()
	var bb := Markdown.to_bbcode("**Handout**\n\n![Big handout](attachments/handout-big.png)\n\nCaption text under it.", {"max_width": UI.s(420), "max_height": UI.s(280)})
	print("NF to_bbcode default: %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 8.0, AppTheme.BORDER, 1.0, 16.0, 16.0))
	panel.position = Vector2(UI.s(380), UI.s(120))
	panel.custom_minimum_size = Vector2(UI.s(460), UI.s(380))
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.custom_minimum_size = Vector2(UI.s(440), UI.s(360))
	label.text = bb
	panel.add_child(label)
	get_tree().root.add_child(panel)
	for i in 300:
		if str(RichImage.request(big_path)["state"]) == "ok":
			break
		await get_tree().process_frame
	await _shot("04_bbcode_filled", 20)
	print("NF done")
