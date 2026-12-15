extends Node
## Wave 9 (syncimg) screenshots of the sync status with pictures, EN + DE, minimum and large window:
##   SI_SIZE=min|max tools/shot.sh notes /tmp/dmc-shots-w9-syncimg/zz.png 2 '{}' res://tests/syncimg_shot.gd
##   German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}> (same command)
## 01 sync panel: a cloud-folder target after a REAL NotesSync run (2 pictures sent) and a Notion target after a real
##    engine run against the fake Notion API whose workspace limit is too small for one picture (fold "1 picture not
##    synced" opened: note, picture, reason), 02 the same with the fold closed, 03 the log with the picture lines.

const FakeNotionPics := preload("res://tests/syncimg_notion_fake.gd")
const IMG := preload("res://tests/syncimg_test.gd")

var S: GDScript
var _overlay: Control
var _out := "/tmp/dmc-shots-w9-syncimg"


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
	var tmp := "/tmp/dmc-shots-w9-syncimg/work-" + I18n.language
	OS.execute("rm", ["-rf", tmp])
	Store.ensure_dir(tmp.path_join("remote"))

	# a note with two pictures in the app's workspace, synced for real through NotesSync (cloud folder)
	var note: Dictionary = Notes.create_note("", "Hafenviertel", {"body": "Die Karte vom Hafen.\n"})
	var l1 := Notes.add_attachment(note, IMG.png(Color(0.2, 0.5, 0.8), 64, 40), "hafen-karte.png")
	var l2 := Notes.add_attachment(note, IMG.png(Color(0.8, 0.4, 0.2), 32, 32), "wappen.png")
	var full: Dictionary = Notes.get_note(str(note["id"]))
	full["body"] = "Die Karte vom Hafen.\n\n![Karte](%s)\n\n![Wappen|120](%s)\n" % [l1, l2]
	Notes.save_note(full)
	var folder: Dictionary = NotesSync.add_target("folder", "iCloud Obsidian", {"path": tmp.path_join("remote")})
	NotesSync.sync_now(str(folder["id"]))
	await NotesSync.sync_finished

	# Notion: a real engine run against the fake API; one picture is larger than the workspace allows
	var notion: Dictionary = NotesSync.add_target("notion", "Notion Kampagne", {"token": "secret", "data_source_id": "1a2b3c4d00004000800000000000abcd"})
	var res := await _notion_run(tmp)
	_record(notion, res)

	var panel := SyncPanel.new()
	_mount(panel, 860, 620)
	await S.frames(self, 4)
	for b in panel.find_children("*", "Button", true, false):
		if (b as Button).text.contains(I18n.t("%d picture not synced") % 1):
			(b as Button).pressed.emit()
	await _shot("01_panel_picture_problems", 16)
	for b in panel.find_children("*", "Button", true, false):
		if (b as Button).text.contains(I18n.t("%d picture not synced") % 1):
			(b as Button).pressed.emit()
	await _shot("02_panel_fold_closed", 14)
	for tc in panel.find_children("*", "TabContainer", true, false):
		(tc as TabContainer).current_tab = (tc as TabContainer).get_tab_count() - 1
	await S.frames(self, 4)
	for te in panel.find_children("*", "TextEdit", true, false):
		(te as TextEdit).scroll_vertical = float((te as TextEdit).get_line_count())
	await _shot("03_panel_log", 10)


func _notion_run(tmp: String) -> Dictionary:
	var api := {"limit": 3000}
	var ws := tmp.path_join("nws")
	Store.ensure_dir(ws.path_join("notes/attachments"))
	Store.write_bytes(ws.path_join("notes/attachments/skizze.png"), IMG.png(Color.DARK_GREEN, 20, 20))
	Store.write_bytes(ws.path_join("notes/attachments/burg-panorama.png"), IMG.noise_png(64, 64))
	var n1 := {"id": "si000001", "title": "Burg Rabenstein", "type": "note", "campaign": "", "session": "", "scene": "", "tags": [], "player_visible": false,
		"body": "Ansicht von Süden:\n\n![Panorama](attachments/burg-panorama.png)\n\n![Skizze](attachments/skizze.png)\n", "extra": {}}
	var p1 := ws.path_join("notes/burg-si000001.md")
	Store.write_text(p1, SyncEngine.compose_note(n1))
	var e := SyncEngine.new()
	e.provider = FakeNotionPics.new(api)
	e.layout = SyncLayout.new({})
	e.workspace = ws
	e.state_dir = tmp.path_join("nstate")
	e.locals = {"si000001": {"id": "si000001", "path": p1, "title": "Burg Rabenstein", "type": "note", "campaign": "", "session": "", "scene": "", "folder": ""}}
	return await e.run()


## Store a run result on a target exactly like NotesSync._run does after a sync.
func _record(t: Dictionary, res: Dictionary) -> void:
	var cur: Dictionary = NotesSync.get_target(str(t["id"]))
	cur["last_sync"] = Time.get_datetime_string_from_system()
	cur["last_result"] = {"ok": bool(res.get("ok", false)), "summary": NotesSync.summarize(res), "errors": (res.get("errors", []) as Array).duplicate(),
		"warnings": (res.get("warnings", []) as Array).size(), "guard": false, "notices": (res.get("notices", []) as Array).duplicate(),
		"img_sent": int(res.get("img_sent", 0)), "img_received": int(res.get("img_received", 0)),
		"img_problems": (res.get("img_problems", []) as Array).duplicate(true)}
	NotesSync.call("_append_log", cur, res)
	NotesSync.save_target(cur)
