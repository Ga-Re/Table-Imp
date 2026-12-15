extends Node
## notesimg (wave 9) screenshots — pictures in notes, EN + DE, maximised + minimum window:
##   NI_SIZE=max|min NI_OUT=/tmp/dmc-shots-w9-notesimg/en tools/shot.sh notes /tmp/dmc-shots-w9-notesimg/en/last.png 2 '{}' res://tests/notesimg_shot.gd
##   German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}> (same command)
## 01 note with pictures (map with caption, GIF embed with width, portrait, a missing picture), 02 a selected
## picture + its context menu (the real items, drawn in the window because native popups are separate windows),
## 03 "Picture from the library" picker (the real AssetBrowser), 04 Markdown view with the split preview,
## 05 the "Clean up unused pictures" dialog content.

var _out := "/tmp/dmc-shots-w9-notesimg"
var _size := "max"
var _overlay: Control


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


func _mount(content: Control, w: float, h: float, at: Vector2 = Vector2(-1, -1)) -> void:
	_unmount()
	var dim := Control.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var panel := UI.panel(UI.margin(content, 8), "Card")
	panel.custom_minimum_size = UI.sv(w, h)
	if at.x < 0:
		var bg := ColorRect.new()
		bg.color = Color(0, 0, 0, 0.55)
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		dim.add_child(bg)
		var center := CenterContainer.new()
		center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		center.add_child(panel)
		dim.add_child(center)
	else:
		panel.position = at
		dim.add_child(panel)
	var host: Node = get_tree().current_scene if get_tree().current_scene != null else get_tree().root
	host.add_child(dim)
	_overlay = dim


func _unmount() -> void:
	if _overlay != null:
		_overlay.queue_free()
		_overlay = null


## A battle-map-like test picture (own drawing, no third-party art).
func _map_png(path: String, w: int, h: int) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color("#2b2f26"))
	for y in h:
		for x in w:
			if (x / 40 + y / 40) % 2 == 0:
				img.set_pixel(x, y, Color("#34392e"))
	img.fill_rect(Rect2i(60, 50, 220, 140), Color("#7a6a52"))
	img.fill_rect(Rect2i(300, 120, 160, 200), Color("#6b5d48"))
	img.fill_rect(Rect2i(270, 150, 40, 30), Color("#7a6a52"))
	img.fill_rect(Rect2i(120, 240, 90, 90), Color("#3d6e8f"))
	for x in range(0, w, 40):
		img.fill_rect(Rect2i(x, 0, 1, h), Color(0, 0, 0, 0.35))
	for y in range(0, h, 40):
		img.fill_rect(Rect2i(0, y, w, 1), Color(0, 0, 0, 0.35))
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


func _portrait_png(path: String, s: int, tint: Color) -> String:
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color("#1e2230"))
	var c := Vector2(s * 0.5, s * 0.42)
	for y in s:
		for x in s:
			var d := Vector2(x, y).distance_to(c)
			if d < s * 0.22:
				img.set_pixel(x, y, tint)
			elif Vector2(x, y).distance_to(Vector2(s * 0.5, s * 1.05)) < s * 0.48:
				img.set_pixel(x, y, tint.darkened(0.35))
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


func run() -> void:
	_out = OS.get_environment("NI_OUT") if not OS.get_environment("NI_OUT").is_empty() else _out
	_size = OS.get_environment("NI_SIZE") if not OS.get_environment("NI_SIZE").is_empty() else "max"
	var win := get_window()
	if _size == "min":
		win.mode = Window.MODE_WINDOWED
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	var de := TranslationServer.get_locale().begins_with("de")
	var cid := str(Campaigns.create_campaign("Aschenfurt").get("id", ""))
	var tmp := App.workspace.path_join("_shot_src")
	var n := Notes.create_note(cid, "Glockenturm" if de else "Bell tower", {"folder": "Orte" if de else "Places", "type": "location"})
	var map_link := Notes.add_attachment(n, _map_png(tmp.path_join("bell tower ground floor.png"), 520, 360), "bell tower ground floor.png")
	var face_link := Notes.add_attachment(n, _portrait_png(tmp.path_join("sexton.png"), 220, Color("#c8a27a")), "sexton.png")
	# a GIF as Obsidian embed (own encoder output from the test file)
	var test: Node = (load("res://tests/notesimg_test.gd") as GDScript).new()
	var pal := [Color("#e8c170"), Color("#a05a2c"), Color("#2d1e12"), Color("#f4ead5")]
	var idx: Array = []
	for y in 24:
		for x in 64:
			idx.append(((x / 8) + (y / 8)) % 4)
	var gif: PackedByteArray = test.call("_gif", 64, 24, pal, idx, -1)
	test.free()
	Notes.import_attachment(n, gif, "banner.gif")
	var cap_map := "Erdgeschoss – Seile führen nach oben" if de else "Ground floor – ropes lead upwards"
	var cap_face := "Küster Albrecht Vehl" if de else "Sexton Albrecht Vehl"
	var body := ("## Erdgeschoss\n\nSchwere Eichentür (verschlossen, SG 15). Dahinter Seile, die in die Dunkelheit führen.\n\n" if de else \
		"## Ground floor\n\nHeavy oak door (locked, DC 15). Behind it, ropes vanish into the dark.\n\n") + \
		"![%s](%s)\n\n![[banner.gif|240]]\n\n" % [cap_map, map_link] + \
		("Der Küster weiß mehr, als er sagt:\n\n" if de else "The sexton knows more than he says:\n\n") + \
		"![%s|160](%s)\n\n![%s](../attachments/old-sketch-0000000000.png)\n" % [cap_face, face_link, "Alte Skizze" if de else "Old sketch"]
	n["body"] = body
	Notes.save_note(n)
	# an unused picture for the cleanup dialog
	Notes.add_attachment(n, _portrait_png(tmp.path_join("unused draft.png"), 64, Color.SLATE_GRAY), "unused draft.png")
	await frames(6)
	var v := _view("notes")
	if v == null:
		print("DRIVER notesimg: no notes view")
		return
	v.call("open", {"note_id": n["id"]})
	await frames(20)
	await _shot("01_note_images", 30)
	# 02 select the map picture and show its context menu items
	var md: MarkdownEditor = v.find_children("*", "MarkdownEditor", true, false)[0]
	var rich := md.get_rich_editor()
	var bi := -1
	for k in rich.document.blocks.size():
		if rich.document.blocks[k].type == RichBlock.IMAGE:
			bi = k
			break
	rich.grab_focus()
	rich.document.set_caret(Vector2i(bi, 0))
	await frames(4)
	var menu := VBoxContainer.new()
	menu.add_theme_constant_override("separation", 0)
	for it in md.call("_image_menu", bi):
		if it == null:
			menu.add_child(HSeparator.new())
			continue
		var b := Button.new()
		b.flat = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text = str(it[0])
		b.icon = UI.icon(str(it[1]), 16)
		menu.add_child(b)
	var r := rich.get_global_rect()
	_mount(menu, 230, 0, r.position + Vector2(UI.s(260), UI.s(90)))
	await _shot("02_context_menu", 12)
	_unmount()
	# 03 library picker with a few pictures
	for k in 6:
		Library.import_file(_portrait_png(tmp.path_join("lib %d.png" % k), 96, Color.from_hsv(k / 6.0, 0.5, 0.85)), {"kind": "image", "silent": true})
	Library.import_file(_map_png(tmp.path_join("lib map.png"), 320, 240), {"kind": "image", "silent": true})
	var browser := AssetBrowser.new()
	browser.filter = {"kind": ["image", "handout"]}
	browser.icon_size = 88.0
	browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var title := UI.h3(tr("Insert a picture from the library"))
	_mount(UI.vbox([title, browser], 8), 760, 460)
	await _shot("03_library_picker", 24)
	_unmount()
	# 04 Markdown view with the split preview
	md.set_view("markdown")
	md.set_mode("split")
	await frames(10)
	await _shot("04_preview", 30)
	md.set_view("rich")
	# 05 cleanup dialog content
	var unused := Notes.unused_attachments(cid)
	v.call("_confirm_clean_up", cid, unused)
	await frames(4)
	var dlg: AcceptDialog = null
	for c in get_window().get_children():
		if c is AcceptDialog:
			dlg = c
	if dlg != null:
		var content: Control = dlg.get_child(dlg.get_child_count() - 1) as Control
		for c in dlg.get_children():
			if c is VBoxContainer:
				content = c
		dlg.remove_child(content)
		dlg.queue_free()
		_mount(content, 480, 0)
		await _shot("05_cleanup", 10)
		_unmount()
	print("DRIVER notesimg done")
