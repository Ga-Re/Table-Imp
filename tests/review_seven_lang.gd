extends Node
## Reviewer (seven): runtime language switch EN -> DE -> EN with open state in every view.
var failures := 0

func _f(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func note(m: String) -> void:
	print("RV: " + m)

func check(ok: bool, m: String) -> void:
	note(("ok   " if ok else "FAIL ") + m)

func key(code: int, uni: int = 0) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.unicode = uni
	e.pressed = true
	get_viewport().push_input(e)
	var r := e.duplicate() as InputEventKey
	r.pressed = false
	get_viewport().push_input(r)

func type(s: String) -> void:
	for i in s.length():
		key(0, s.unicode_at(i))

func main() -> Node:
	return get_tree().current_scene

func run() -> void:
	get_tree().change_scene_to_file("res://app/main.tscn")
	await _f(15)
	await Library.wait_idle()
	check(main() != null, "main scene is current scene")
	var seed_script: GDScript = load("res://tests/campaign_shot_seed.gd")
	var d: Dictionary = seed_script.call("seed_all")
	var sc: Dictionary = d["scenes"]["entrance"]
	var cid := str(d["campaign"]["id"])
	var n := Notes.create_note(cid, "Lang note", {"body": "start"})
	await _f(5)
	var ids := ["dashboard", "campaigns", "play", "map_editor", "asset_editor", "library", "people", "notes", "compendium", "market", "settings"]
	for id: String in ids:
		App.navigate(id, {})
		await _f(8)
	# --- state: running play session
	Play.start_scene(sc)
	await _f(10)
	App.navigate("play", {"scene_id": sc["id"]})
	await _f(10)
	check(Play.is_running(), "play running before switch")
	var tok_before := Play.tokens().size()
	if true:
		Play.open_player_window()
		await _f(10)
	note("player window: %s" % str(Play.get("window")))
	# --- state: map editor with an unsaved edit
	App.navigate("map_editor", {"map_id": d["map_id"]})
	await _f(15)
	var ed: Node = RvSeven.find_script(main(), "map_editor_view.gd")[0]
	var walls_before: int = (ed.get("doc")["walls"] as Array).size()
	ed.call("set_tool", "wall")
	await _f(3)
	ed.call("add_items", "rv wall", [{"kind": "wall", "item": {"id": "rvwall1", "a": [10, 10], "b": [300, 10], "type": "wall"}}])
	await _f(3)
	note("editor dirty=%s walls %d -> %d" % [ed.get("dirty"), walls_before, (ed.get("doc")["walls"] as Array).size()])
	# --- state: unsaved note text typed right before the switch (stay ON the notes view: shortcut Cmd+, -> settings)
	App.navigate("notes", {"note_id": n["id"]})
	await _f(10)
	var nv: Node = RvSeven.find_script(main(), "notes_view.gd")[0]
	var md: MarkdownEditor = nv.get("_md")
	md.focus_editor()
	await _f(2)
	type("RVTYPED ")
	await _f(1)
	App.navigate("settings")
	await _f(2)
	var t0 := Time.get_ticks_msec()
	App.set_language("de")
	await _f(20)
	note("switch took %d ms incl. 20 frames; language=%s" % [Time.get_ticks_msec() - t0, I18n.language])
	check(main() != null and is_instance_valid(main()), "main scene rebuilt")
	var body := FileAccess.get_file_as_string(str(Notes.get_note(str(n["id"]))["path"]))
	check(body.contains("RVTYPED"), "typed note text flushed: " + body.right(40).replace("\n", "\\n"))
	var doc: Dictionary = Library.load_doc(str(d["map_id"]))
	check((doc["walls"] as Array).size() == walls_before + 1, "map edit on disk: %d walls" % (doc["walls"] as Array).size())
	check(Play.is_running() and Play.tokens().size() == tok_before, "play still running, tokens %d" % Play.tokens().size())
	note("player window after: %s" % str(Play.get("window")))
	var nav: Array = RvSeven.find_class(main(), "Button")
	var texts := []
	for b: Button in nav:
		if b.theme_type_variation == "Nav":
			texts.append(b.text)
	note("nav: " + str(texts))
	# revisit every view in German
	for id: String in ids:
		App.navigate(id, {"scene_id": sc["id"]} if id == "play" else {})
		await _f(10)
	check(Play.get_view() != null and Play.get_view().is_inside_tree(), "play map view re-claimed: parent=%s" % str(Play.get_view().get_parent()))
	# --- defaults created in German
	var c2 := Campaigns.create_campaign(I18n.t("New campaign"))
	var s2 := Campaigns.create_session(str(c2["id"]))
	var sc2 := Campaigns.create_scene(str(c2["id"]), str(s2["id"]))
	note("DE defaults: campaign=%s session=%s scene=%s" % [c2["name"], s2["title"], sc2["title"]])
	var n2 := Notes.create_note("", "", {})
	note("DE default note title=%s file=%s" % [n2["title"], str(n2["path"]).get_file()])
	App.navigate("settings")
	await _f(3)
	App.set_language("en")
	await _f(20)
	check(I18n.language == "en", "back to en")
	note("EN session label of DE-created: %s  is_auto=%s" % [CampaignOps.session_label(Campaigns.get_session(str(c2["id"]), str(s2["id"]))), str(CampaignOps.is_default_session_title(str(s2["title"]), int(s2["number"])))])
	for id: String in ids:
		App.navigate(id, {})
		await _f(8)
	check(Play.is_running(), "play still running after 2nd switch")
	note("starter names EN: " + str(Library.query({"collection": "starter"}).slice(0, 4).map(func(i: Dictionary) -> String: return str(i["name"]))))
	Play.stop()
	await _f(5)
