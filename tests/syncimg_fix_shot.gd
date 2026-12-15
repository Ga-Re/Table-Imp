extends Node
## Wave 9 (syncimg-fix) screenshots, EN + DE, minimum and large window:
##   SI_SIZE=min|max [SI_PART=joplin] tools/shot.sh notes /tmp/dmc-shots-w9-syncimg-fix/zz.png 2 '{}' res://tests/syncimg_fix_shot.gd
##   German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}> (same command)
## 01 sync panel after a REAL NotesSync run to a cloud folder where a picture was changed in the app AND in the vault
##    (status "1 notice in the log"), 02 its log with the notice naming the saved copy, 03 the notes view showing a
##    picture that was resized in Joplin (<img width=…>) and synced by a real engine run (shown with its size).

const IMG := preload("res://tests/syncimg_test.gd")

var S: GDScript
var _overlay: Control
var _out := "/tmp/dmc-shots-w9-syncimg-fix"


func _size() -> Vector2i:
	return Vector2i(UI.s(1600), UI.s(1000)) if OS.get_environment("SI_SIZE") == "max" else Vector2i(UI.s(1100), UI.s(680))


func _shot(name: String, wait: int = 8) -> void:
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = _size()
	await S.frames(self, wait)
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(_out)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(_out.path_join(name + ".png"))
		print("SHOT step ", name)


func _mount(content: Control, w: float, h: float) -> void:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.add_child(center)
	var panel := UI.panel(UI.margin(content, 8), "")
	panel.custom_minimum_size = UI.sv(w, h)
	center.add_child(panel)
	var host: Node = get_tree().current_scene if get_tree().current_scene != null else get_tree().root
	host.add_child(dim)
	_overlay = dim


func run() -> void:
	S = load("res://tests/notes_shot_seed.gd")
	_out = _out.path_join(I18n.language).path_join(OS.get_environment("SI_SIZE") if not OS.get_environment("SI_SIZE").is_empty() else "min")
	get_window().size = _size()
	S.seed(self)
	var tmp := "/tmp/dmc-shots-w9-syncimg-fix/work-" + I18n.language
	OS.execute("rm", ["-rf", tmp])
	Store.ensure_dir(tmp.path_join("remote"))

	if OS.get_environment("SI_PART") == "joplin":
		await _joplin(tmp)
		return
	# a picture changed in the app AND in the vault between two real NotesSync runs
	var note: Dictionary = Notes.create_note("", "Hafenviertel", {"body": "Die Karte vom Hafen.\n"})
	var l1 := Notes.add_attachment(note, IMG.png(Color(0.2, 0.5, 0.8), 64, 40), "hafen-karte.png")
	var full: Dictionary = Notes.get_note(str(note["id"]))
	full["body"] = "Die Karte vom Hafen.\n\n![Karte](%s)\n" % l1
	Notes.save_note(full)
	var folder: Dictionary = NotesSync.add_target("folder", "iCloud Obsidian", {"path": tmp.path_join("remote")})
	NotesSync.sync_now(str(folder["id"]))
	await NotesSync.sync_finished
	OS.delay_msec(1100)
	var local_pic := str(Notes.get_note(str(note["id"]))["path"]).get_base_dir().path_join(l1).simplify_path()
	Store.write_bytes(local_pic, IMG.png(Color(0.9, 0.3, 0.3), 64, 40))
	for p in Store.walk(tmp.path_join("remote"), PackedStringArray(["png"])):
		Store.write_bytes(p, IMG.png(Color(0.3, 0.8, 0.3), 70, 44))
	NotesSync.sync_now(str(folder["id"]))
	await NotesSync.sync_finished

	var panel := SyncPanel.new()
	_mount(panel, 860, 620)
	await _shot("01_panel_both_sides_notice", 16)
	for tc in panel.find_children("*", "TabContainer", true, false):
		(tc as TabContainer).current_tab = (tc as TabContainer).get_tab_count() - 1
	await S.frames(self, 4)
	for te in panel.find_children("*", "TextEdit", true, false):
		(te as TextEdit).scroll_vertical = float((te as TextEdit).get_line_count())
	await _shot("02_panel_log", 10)
	_overlay.queue_free()


func _joplin(tmp: String) -> void:
	# a picture resized in Joplin (<img src=":/id" width=…>), fetched by a real engine run into this workspace
	var api = IMG.FakeJoplin.new()
	var rid: String = IMG.FakeJoplin.new_id(901, "r")
	api.resources[rid] = {"title": "turmruine.png", "filename": "turmruine.png", "file_extension": "png", "bytes": IMG.png(Color(0.55, 0.45, 0.3), 320, 200), "updated_time": api.tick()}
	var nid: String = IMG.FakeJoplin.new_id(950, "n")
	api.notes[nid] = {"title": "Turmruine", "body": "Vom Handy, in Joplin verkleinert:\n\n<img src=\":/%s\" alt=\"Turm\" width=\"240\" height=\"150\" class=\"jop-noMdConv\">\n\nDer Turm steht schief." % rid,
		"parent_id": "0000000000000000000000000000f000", "updated_time": api.tick()}
	var e := SyncEngine.new()
	e.provider = api
	e.layout = SyncLayout.new(NotesSync.layout_snapshot())
	e.workspace = App.workspace
	e.state_dir = tmp.path_join("jstate")
	e.locals = {}
	var res: Dictionary = await e.run()
	print("SHOT joplin run: received %d, new %s" % [int(res.get("img_received", 0)), str(res.get("new_notes", []))])
	Notes.rescan()
	await S.frames(self, 4)
	var new_id := str((res.get("new_notes", []) as Array)[0]["id"]) if not (res.get("new_notes", []) as Array).is_empty() else ""
	App.navigate("notes", {"note_id": new_id})
	await _shot("03_notes_joplin_resized_picture", 24)
