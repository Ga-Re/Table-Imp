extends Node
## Reviewer (xmod): Settings -> "change workspace folder" at runtime while the (cached, hidden) views still hold
## documents of the old workspace.
var failures := 0

func note(msg: String) -> void:
	print("XMOD: " + msg)

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout

func _mk(path: String) -> Control:
	var v: Control = (load(path) as GDScript).new()
	get_tree().root.add_child(v)
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return v

func run() -> void:
	await Library.wait_idle()
	var old_ws := App.workspace
	var new_ws := old_ws.get_base_dir().path_join(old_ws.get_file() + "-B")
	# --- old workspace content, opened in the views (as after normal use)
	var ed := _mk("res://editor/map_editor_view.gd")
	await get_tree().process_frame
	ed.call("open", {"new": true})
	await get_tree().process_frame
	var map_id := str(ed.get("map_id"))
	ed.call("save_now", true)
	var n := Notes.create_note("", "Old workspace note", {"body": "old body"})
	var nv := _mk("res://notes/notes_view.gd")
	await _wait(0.3)
	nv.call("open", {"note_id": n["id"]})
	await _wait(0.3)
	var c := Campaigns.create_campaign("Old campaign")
	var s := Campaigns.create_session(c["id"], "S")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Old scene")
	var cv := _mk("res://campaign/campaign_view.gd")
	cv.call("open", {"campaign_id": c["id"], "session_id": s["id"], "scene_id": sc["id"]})
	await _wait(0.5)
	Library.flush()
	# views are hidden when the user goes to the settings
	for v: Control in [ed, nv, cv]:
		v.visible = false
	await _wait(0.2)

	# --- Settings -> change workspace folder
	App.set_workspace(new_ws)
	await _wait(0.3)
	await Library.wait_idle()
	note("switched: maps in new library=%d, notes=%d, campaigns=%d" % [Library.query({"kind": "map"}).size(), Notes.list_notes().size(), Campaigns.list_campaigns().size()])

	# --- back to the map editor
	ed.visible = true
	ed.call("open", {})
	await _wait(0.2)
	note("map editor after the switch: still shows a map=%s map_id=%s (in new library: %s)" % [ed.call("has_map"), ed.get("map_id"), Library.has_item(str(ed.get("map_id")))])
	if ed.call("has_map"):
		ed.call("add_items", "Add token", [{"kind": "tokens", "item": Model.token("Goblin")}])
		await _wait(0.1)
		ed.call("save_now", true)
		Library.flush()
		note("  after one edit + autosave: map exists in NEW workspace library=%s ; old workspace doc has the token=%s" % [
			Library.has_item(map_id), str(FileAccess.get_file_as_string(old_ws.path_join("library/collections/local/docs/%s.json" % map_id))).contains("Goblin")])
	# --- back to the notes view
	nv.visible = true
	nv.call("open", {})
	await _wait(0.4)
	var cur: Dictionary = nv.get("_current")
	note("notes view after the switch: open note=%s" % str(cur.get("title", "(none)")))
	if not cur.is_empty():
		var md: Object = nv.get("_md")
		md.set("text", "typed after the switch")
		nv.call("_on_body_changed", "typed after the switch")
		await _wait(0.3)
		var listed: Array = []
		for e in Notes.list_notes():
			listed.append("%s -> %s" % [e["title"], "OLD workspace file" if str(e["path"]).begins_with(old_ws + "/") else "new workspace file"])
		note("  after typing: notes of the NEW workspace: %s" % str(listed))
		note("  old workspace note body now: %s" % str(Frontmatter.parse(FileAccess.get_file_as_string(str(n["path"])))["body"]).strip_edges())
	# --- back to the campaign view
	cv.visible = true
	cv.call("open", {})
	await _wait(0.6)
	var panel: Object = cv.get("_panel")
	note("campaign view after the switch: panel doc=%s" % (str((panel.get("doc") as Dictionary).get("title", (panel.get("doc") as Dictionary).get("name", "?"))) if panel != null and is_instance_valid(panel) and panel.get("doc") is Dictionary else "(none)"))
	if panel != null and is_instance_valid(panel) and panel.get("doc") is Dictionary and not (panel.get("doc") as Dictionary).is_empty():
		var d: Dictionary = panel.get("doc")
		d["description"] = "edited after switch"
		cv.call("touch", "scene" if d.has("session_id") else "campaign", d, true)
		await _wait(0.2)
	note("  stray campaign folders in the NEW workspace: %s" % str(Store.list_dirs(new_ws.path_join("campaigns"))))
	for v: Control in [ed, nv, cv]:
		v.queue_free()
	await _wait(0.1)
