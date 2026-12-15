extends Node
## Wave 7 (notesync) screenshot driver: inbox badge + highlighted inbox, defensive HTML rendering of the user's
## damaged Notion note, the target wizard (cloud-folder presets, WebDAV, GitHub), the sync panel with a retired
## Apple Notes target, and the note after "Clean up formatting".
##   tools/shot.sh notes /tmp/dmc-shots-w7-notesync/zz.png 2 '{}' res://tests/notesync_shot.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}> and OUT_SUFFIX via env DMC_SHOT_LANG=de.

const REMOTE := "/tmp/dmc-shots-w7-notesync/remote"

var S: GDScript
var _overlay: Control
var _out := "/tmp/dmc-shots-w7-notesync"


func _shot(name: String, wait: int = 8) -> void:
	await S.frames(self, wait)
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(_out)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(_out.path_join(name + ".png"))
		print("SHOT step ", name)


func _mount(content: Control, w: float, h: float) -> void:
	_unmount()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.add_child(center)
	var panel := UI.panel(UI.margin(content, 8), "")
	panel.custom_minimum_size = UI.sv(w, h)
	center.add_child(panel)
	get_tree().root.add_child(dim)
	_overlay = dim


func _unmount() -> void:
	if _overlay != null:
		_overlay.queue_free()
		_overlay = null


func _wizard(provider: String) -> SyncTargetDialog:
	var w := SyncTargetDialog.new()
	_mount(w, 660, 0)
	w.call("_start", provider)
	return w


func run() -> void:
	S = load("res://tests/notes_shot_seed.gd")
	var lang := I18n.language
	_out = _out.path_join(lang)
	OS.execute("rm", ["-rf", REMOTE])
	Store.ensure_dir(REMOTE)
	var ctx: Dictionary = S.seed(self)
	var damaged: Dictionary = Notes.create_note("", "Unbenannt", {"body": "# Notiz 1\n\n# <b>Tolle sachen</b>\n\n- alles wichtige\n\n- [ ] asd\n\nAus Notion: <i>kursiv</i>, <u>unterstrichen</u>, <mark>markiert</mark>, <s>gestrichen</s>, <code>W20 + 5</code>, H<sub>2</sub>O, 2<sup>10</sup><br>neue Zeile"})
	await S.frames(self, 10)
	# a folder target + a note dropped into its Inbox on the go
	var t: Dictionary = NotesSync.add_target("folder", "iCloud Drive", {"path": REMOTE})
	NotesSync.add_target("apple", "Apple Notizen", {"mode": "export", "path": REMOTE + "-apple"}, {"enabled": false})
	NotesSync.sync_now(str(t["id"]))
	await NotesSync.sync_finished
	Store.write_text(REMOTE.path_join("Inbox/Idee aus der Bahn.md"), "Was, wenn der Fährmann die Gruppe wiedererkennt?\n")
	Store.write_text(REMOTE.path_join("Inbox/Name für den Wirt.md"), "- Odo\n- Brannigan\n")
	NotesSync.sync_now(str(t["id"]))
	await NotesSync.sync_finished
	await S.frames(self, 6)
	var v: Control = S.view(self, "notes")
	v.call("_on_tree_selected", "inbox")
	await _shot("01_inbox_badge", 14)
	v.call("_on_tree_selected", "all")
	v.call("open", {"note_id": damaged["id"]})
	await _shot("02_damaged_note_rendered", 14)

	_wizard("")
	await _shot("03_wizard_picker")
	var w := _wizard("folder")
	await S.frames(self, 4)
	await _shot("04_wizard_cloud_presets")
	((w.get("_fields") as Dictionary)["path"] as LineEdit).text = REMOTE + "-neu"
	w.call("_on_path_changed")
	await w.call("_test")
	await _shot("05_wizard_folder_tested")
	w = _wizard("webdav")
	((w.get("_fields") as Dictionary)["url"] as LineEdit).text = "https://cloud.example.com/remote.php/dav/files/gm/Table Imp"
	((w.get("_fields") as Dictionary)["user"] as LineEdit).text = "gm"
	((w.get("_fields") as Dictionary)["token"] as LineEdit).text = "app-passwort"
	w.call("_validate")
	await _shot("06_wizard_webdav")
	_wizard("github")
	await _shot("07_wizard_github")
	_mount(SyncPanel.new(), 780, 600)
	await _shot("08_panel_retired_apple")
	_unmount()
	NotesOps.clean_formatting([damaged["id"]])
	await S.frames(self, 6)
	v.call("open", {"note_id": damaged["id"]})
	await _shot("09_after_cleanup", 14)
	print("DRIVER notesync done")
