extends Node
## Reviewer (xmod): scene note editor (campaign view) vs. the same note changed by sync / notes view.
var failures := 0

func note(msg: String) -> void:
	print("XMOD: " + msg)

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout

func _external_edit(id: String, add: String) -> void:
	# what a sync pull does: rewrite the file on disk, then Notes.rescan()
	var n := Notes.get_note(id)
	var path := str(n["path"])
	var txt := FileAccess.get_file_as_string(path)
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(txt.strip_edges(false, true) + "\n" + add + "\n")
	fa.close()
	Notes.rescan()

func run() -> void:
	await Library.wait_idle()
	var c := Campaigns.create_campaign("C")
	var s := Campaigns.create_session(c["id"], "S")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Scene")
	var cv: Control = (load("res://campaign/campaign_view.gd") as GDScript).new()
	get_tree().root.add_child(cv)
	cv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cv.call("open", {"campaign_id": c["id"], "session_id": s["id"], "scene_id": sc["id"]})
	await _wait(0.5)
	var panel: Object = cv.get("_panel")
	var ed: MarkdownEditor = panel.get("_note_ed")
	note("panel=%s editor=%s" % [panel, ed])
	for focus_case in [false, true]:
		if focus_case:
			ed.set_view("markdown")
		ed.focus_editor()
		await _wait(0.2)
		ed.text = "GM secret line %s" % focus_case
		panel.call("_on_primary_note_changed", ed.text)
		await _wait(1.2)
		var entry: Dictionary = CampaignOps.primary_scene_note(str(sc["id"]))
		var id := str(entry["id"])
		if not focus_case:
			get_viewport().gui_release_focus()
			await _wait(0.1)
		note("case caret_in_editor=%s: focus inside=%s" % [focus_case, CampaignUi.text_focus_inside(ed)])
		await _wait(1.1)   # mtime has 1 s resolution
		_external_edit(id, "PHONE EDIT %s" % focus_case)
		await _wait(1.5)
		note("  disk after external edit has PHONE EDIT: %s" % str(Notes.get_note(id)["body"]).contains("PHONE EDIT %s" % focus_case))
		note("  editor shows PHONE EDIT: %s" % ed.text.contains("PHONE EDIT %s" % focus_case))
		# the GM continues typing in the editor
		var typed := ed.text + " +typed"
		ed.text = typed
		panel.call("_on_primary_note_changed", typed)
		await _wait(1.2)
		var body := str(Notes.get_note(id)["body"])
		note("  after typing: note on disk still has PHONE EDIT: %s   body=%s" % [body.contains("PHONE EDIT %s" % focus_case), body.c_escape()])
	cv.queue_free()
	await _wait(0.1)
