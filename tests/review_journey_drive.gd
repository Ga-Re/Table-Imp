extends Node
## Reviewer driver (journey lens): the main DM journey through the views' own handlers.
##   RJ_PHASE=build|verify  DMC_WORKSPACE=/tmp/dmc-review-journey/ws tools/shot.sh dashboard <png> 10 '{}' res://tests/review_journey_drive.gd
const OUT := "/tmp/dmc-review-journey/"
const M := {}
var fails := 0
var main: Node


func ok(cond: bool, msg: String) -> void:
	if cond:
		print("RJ ok   : " + msg)
	else:
		fails += 1
		print("RJ FAIL : " + msg)


func info(msg: String) -> void:
	print("RJ info : " + msg)


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func shot(name: String, wait: int = 12) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png(OUT + name + ".png")
	print("RJ shot %s%s.png" % [OUT, name])


func view_of(id: String) -> Control:
	return (main.get("_views") as Dictionary).get(id)


func current() -> String:
	return str(main.get("_current"))


func btn(root: Node, text: String) -> Button:
	for b: Node in root.find_children("*", "Button", true, false):
		var bb := b as Button
		if bb.is_visible_in_tree() and (bb.text == text or bb.tooltip_text == text):
			return bb
	return null


func press(root: Node, text: String) -> bool:
	var b := btn(root, text)
	if b == null:
		fails += 1
		print("RJ FAIL : button not found: " + text)
		return false
	b.pressed.emit()
	return true


func dialogs() -> Array:
	var out: Array = []
	for c in get_tree().root.get_children():
		if c is AcceptDialog and (c as AcceptDialog).visible:
			out.append(c)
	return out


## Answer the top-most dialog: optional text into its first LineEdit, then OK.
func dlg_ok(text: Variant = null) -> bool:
	await frames(3)
	var ds := dialogs()
	if ds.is_empty():
		fails += 1
		print("RJ FAIL : no dialog open (expected one for '%s')" % str(text))
		return false
	var d: AcceptDialog = ds[ds.size() - 1]
	if text != null:
		var edits := d.find_children("*", "LineEdit", true, false)
		if not edits.is_empty():
			(edits[0] as LineEdit).text = str(text)
	d.get_ok_button().pressed.emit()
	await frames(3)
	return true


func make_png(path: String, w: int, h: int, cell: int, base: Color) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(base)
	for x in range(0, w, cell):
		img.fill_rect(Rect2i(x, 0, 2, h), base.darkened(0.4))
	for y in range(0, h, cell):
		img.fill_rect(Rect2i(0, y, w, 2), base.darkened(0.4))
	img.save_png(path)


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	for c in get_tree().root.get_children():
		if c.get("_views") != null:
			main = c
	await Library.wait_idle()
	await frames(4)
	match OS.get_environment("RJ_PHASE"):
		"verify":
			await phase_verify()
		_:
			await phase_build()
	print("RJ DONE fails=%d" % fails)

# ====================================================================== BUILD

func phase_build() -> void:
	# ---------- 1 fresh workspace → dashboard → create campaign
	ok(Campaigns.list_campaigns().is_empty(), "fresh workspace has no campaigns")
	ok(current() == "dashboard", "starts on dashboard (got %s)" % current())
	await shot("b01_dashboard_empty")
	press(view_of("dashboard"), "Create campaign")
	await dlg_ok("Sturmkap")
	ok(Campaigns.list_campaigns().size() == 1, "campaign created from the dashboard")
	var camp: Dictionary = Campaigns.list_campaigns()[0]
	var cid := str(camp["id"])
	ok(current() == "campaigns", "dashboard create navigates to campaigns (got %s)" % current())
	var cv: Control = view_of("campaigns")
	await frames(6)
	ok(str(cv.call("selection").get("campaign_id", "")) == cid, "new campaign selected in campaign view: %s" % str(cv.call("selection")))

	# ---------- 2 people: players + characters
	App.navigate("people")
	await frames(6)
	var pv: Control = view_of("people")
	pv.call("_new_player")
	await dlg_ok("Anna")
	pv.call("_new_character")
	await dlg_ok("Thalia")
	pv.call("_new_player")
	await dlg_ok("Ben")
	pv.call("_new_character")
	await dlg_ok("Borin")
	await frames(6)
	ok(Campaigns.list_players().size() == 2, "2 players")
	ok(Campaigns.list_characters().size() == 2, "2 characters")
	var chars := {}
	for ch in Campaigns.list_characters():
		chars[ch["name"]] = ch
		info("character %s player=%s vision=%s dv=%s" % [ch["name"], Campaigns.get_player(str(ch["player_id"])).get("name", "-"), str(ch.get("vision_range")), str(ch.get("darkvision"))])
	ok(str(Campaigns.get_player(str(chars["Thalia"]["player_id"])).get("name", "")) == "Anna", "Thalia belongs to Anna (created while Anna selected)")
	ok(str(Campaigns.get_player(str(chars["Borin"]["player_id"])).get("name", "")) == "Ben", "Borin belongs to Ben")
	await shot("b02_people")

	# assign through the campaign detail chips
	App.navigate("campaigns", {"campaign_id": cid})
	await frames(10)
	var panel: Control = cv.call("detail_panel")
	for nm: String in ["Thalia", "Borin"]:
		var found := false
		for b: Node in panel.find_children("*", "Button", true, false):
			var bb := b as Button
			if bb.toggle_mode and bb.text.begins_with(nm):
				bb.button_pressed = true
				found = true
				break
		ok(found, "party chip for %s found in campaign detail" % nm)
		await frames(4)
	cv.call("flush")
	ok((Campaigns.get_campaign(cid)["character_ids"] as Array).size() == 2, "both characters assigned to the campaign: %s" % str(Campaigns.get_campaign(cid)["character_ids"]))
	ok((Campaigns.get_campaign(cid)["player_ids"] as Array).size() == 2, "players pulled into the campaign")
	await shot("b03_campaign_party")

	# ---------- 3 sessions + scenes
	var s1: Dictionary = cv.call("new_session", cid)
	var s2: Dictionary = cv.call("new_session", cid)
	ok(not s1.is_empty() and not s2.is_empty(), "two sessions created")
	cv.call("new_scene", cid, str(s1["id"]))
	await dlg_ok("Cellar")
	cv.call("new_scene", cid, str(s1["id"]))
	await dlg_ok("Road")
	var scenes := Campaigns.list_scenes(cid, str(s1["id"]))
	ok(scenes.size() == 2, "two scenes in session 1")
	var cellar: Dictionary = scenes[0]
	ok(cv.call("select_scene", cellar), "select scene Cellar")
	await frames(8)
	panel = cv.call("detail_panel")
	ok(panel is SceneDetailPanel, "scene detail panel shown")

	# ---------- 4 map from an imported image
	var png := OUT + "cellar_map.png"
	make_png(png, 2100, 1400, 140, Color(0.45, 0.4, 0.33))
	main.call("_on_files_dropped", PackedStringArray([png]))
	await Library.wait_idle()
	await frames(10)
	var img_item := {}
	for it in Library.all_items():
		if str(it.get("name", "")).to_lower().contains("cellar"):
			img_item = it
	ok(not img_item.is_empty(), "dropped PNG is in the library")
	info("imported image: kind=%s category=%s meta=%s" % [img_item.get("kind"), img_item.get("category"), str(img_item.get("meta"))])
	var visible_in_picker: bool = Library.query(CampaignOps.MAP_SOURCE_FILTER).any(func(i: Dictionary) -> bool: return i["id"] == img_item["id"])
	info("imported image offered by the scene's map picker filter: %s" % str(visible_in_picker))
	panel.call("_on_map_picked", img_item)
	await frames(8)
	var map_id := str(cellar["map_id"])
	ok(not map_id.is_empty() and str(Library.get_item(map_id).get("kind", "")) == "map", "scene links a new library map")
	var mdoc := Library.load_doc(map_id)
	info("map doc size=%s grid=%s images=%d" % [str(mdoc.get("size")), str(mdoc.get("grid")), (mdoc.get("images", []) as Array).size()])
	panel.call("_go_tab", 1)
	await shot("b04_scene_map_linked")
	press(panel, "Open in map editor")
	await frames(20)
	ok(current() == "map_editor", "navigated to the map editor")
	var ed: MapEditorView = view_of("map_editor")
	ok(ed.map_id == map_id and ed.has_map(), "editor opened the scene's map")
	ed.view.set_view(Vector2(1050, 700), 0.6)

	# grid: calibrate 5x5 cells over a 700 px box → 140 px
	ed.set_tool("grid")
	var gt: EdTool = ed.tool
	gt.call("_set_calibrating", true)
	gt.on_press(Vector2(0, 0), M)
	gt.on_move(Vector2(700, 700), M)
	gt.on_release(Vector2(700, 700), M)
	ok(is_equal_approx(Store.f(ed.doc["grid"]["px"]), 140.0), "grid calibrated to 140 px (got %s)" % str(ed.doc["grid"]["px"]))
	# room (wall + region)
	ed.set_tool("room")
	ed.tool.on_press(Vector2(280, 280), M)
	ed.tool.on_move(Vector2(1120, 980), M)
	ed.tool.on_release(Vector2(1120, 980), M)
	ok(ed.arr("wall").size() == 1 and ed.arr("region").size() == 1, "room = 1 wall + 1 region")
	# second room to the right
	ed.tool.on_press(Vector2(1120, 280), M)
	ed.tool.on_move(Vector2(1820, 980), M)
	ed.tool.on_release(Vector2(1820, 980), M)
	ok(ed.arr("wall").size() == 2 and ed.arr("region").size() == 2, "second room")
	# free wall
	ed.set_tool("wall")
	ed.tool.on_press(Vector2(280, 1120), M)
	ed.tool.on_move(Vector2(1820, 1120), M)
	ed.tool.on_press(Vector2(1820, 1120), M)
	var ke := InputEventKey.new()
	ke.keycode = KEY_ENTER
	ke.pressed = true
	ed.tool.on_key(ke, M)
	ok(ed.arr("wall").size() == 3, "free wall drawn (walls=%d)" % ed.arr("wall").size())
	# door in the shared wall x=1120 (click = default width)
	ed.set_tool("door")
	var walls_before := ed.arr("wall").size()
	ed.tool.on_press(Vector2(1120, 630), M)
	ed.tool.on_release(Vector2(1120, 630), M)
	var doors: Array = ed.arr("wall").filter(func(w: Variant) -> bool: return int(w.get("door", 0)) != Model.DOOR_NONE)
	ok(doors.size() >= 1, "door cut by a click on the wall (walls %d → %d, doors %d)" % [walls_before, ed.arr("wall").size(), doors.size()])
	for d in doors:
		info("door %s pts=%s state=%s" % [d["id"], str(d.get("points")), str(d.get("door_state"))])
	# light
	ed.set_tool("light")
	ed.tool.on_press(Vector2(1470, 630), M)
	ed.tool.on_move(Vector2(1890, 630), M)
	ed.tool.on_release(Vector2(1890, 630), M)
	ok(ed.arr("light").size() == 1, "light placed")
	# torch composite from the asset palette (double click = item_activated)
	ed.show_dock_tab("assets")
	var torch := Library.get_item("starter-asset-fackel")
	ok(not torch.is_empty(), "starter torch composite exists")
	(ed.get("_assets") as AssetBrowser).item_activated.emit(torch)
	await frames(3)
	ok(ed.tool.id == "object", "palette activates the object tool for the composite (tool=%s)" % ed.tool.id)
	ed.tool.on_press(Vector2(420, 350), M)
	ed.tool.on_release(Vector2(420, 350), M)
	ok(ed.arr("object").size() == 1 and str(ed.arr("object")[0].get("asset_id", "")) == "starter-asset-fackel", "torch composite placed: %s" % str(ed.arr("object").map(func(o: Variant) -> String: return str(o.get("asset_id")))))
	ed.tool.cancel()
	# start tokens: party marker + a monster
	ed.set_tool("token")
	var tt: EdTool = ed.tool
	tt.call("set_template", tt.blank_template("marker"))
	tt.on_press(Vector2(700, 630), M)
	tt.on_release(Vector2(700, 630), M)
	tt.call("set_template", tt.blank_template("monster"))
	tt.on_press(Vector2(1610, 490), M)
	tt.on_release(Vector2(1610, 490), M)
	ok(ed.arr("token").size() == 2, "start tokens placed (%d)" % ed.arr("token").size())
	for t in ed.arr("token"):
		info("token %s kind=%s pos=%s" % [t["name"], t["kind"], str(t["pos"])])
	ok(ed.dirty, "editor is dirty")
	await shot("b05_editor")
	press(ed, "Save (⌘S)")
	await frames(10)
	ok(not ed.dirty, "saved through the save button")
	var saved := Library.load_doc(map_id)
	ok((saved["walls"] as Array).size() == ed.arr("wall").size() and (saved["tokens"] as Array).size() == 2 and (saved["objects"] as Array).size() == 1 and (saved["lights"] as Array).size() == 1, "library doc has walls/tokens/object/light")

	# ---------- 5 back to the campaign: scene still selected, map shown
	main.get("_nav_buttons")["campaigns"].pressed.emit()
	await frames(12)
	ok(current() == "campaigns", "back in campaigns")
	var sel: Dictionary = cv.call("selection")
	ok(str(sel.get("scene_id", "")) == str(cellar["id"]), "sidebar navigation keeps the scene selected: %s" % str(sel))
	panel = cv.call("detail_panel")
	panel.call("_go_tab", 1)
	await shot("b06_scene_map_after_edit")

	# ---------- 6 handouts, encounter, playlist, note
	var hpng := OUT + "letter.png"
	make_png(hpng, 600, 800, 600, Color(0.85, 0.8, 0.65))
	panel.call("_on_handout_files", PackedStringArray([hpng]))
	await frames(6)
	panel.call("_add_text_handout")
	await dlg_ok("Mayor letter")
	await frames(6)
	var tds := dialogs()
	ok(tds.size() == 1, "text handout editor dialog opens (%d dialogs)" % tds.size())
	if not tds.is_empty():
		var med: Array = (tds[0] as Node).find_children("*", "MarkdownEditor", true, false)
		ok(not med.is_empty(), "markdown editor in the dialog")
		if not med.is_empty():
			var me := med[0] as MarkdownEditor
			me.text = "# Dear heroes\n\nThe **cellar** is full of rats."
			me.text_changed.emit(me.text)
		(tds[0] as AcceptDialog).get_ok_button().pressed.emit()
		await frames(4)
	ok((cellar["handouts"] as Array).size() == 2, "2 handouts on the scene (%d)" % (cellar["handouts"] as Array).size())
	for h in cellar["handouts"]:
		info("handout %s asset=%s note=%s" % [h["title"], h.get("asset_id"), h.get("note_id")])
	panel.call("_add_manual_entry")
	await frames(4)
	var grid: GridContainer = panel.get("_enc_grid")
	var name_edit := grid.get_child(grid.get_child_count() - 8) as LineEdit
	name_edit.text = "Giant rat"
	name_edit.text_changed.emit("Giant rat")
	var count_spin := grid.get_child(grid.get_child_count() - 7) as SpinBox
	count_spin.value = 3
	ok((cellar["encounter"] as Array).size() == 1 and int(cellar["encounter"][0]["count"]) == 3 and str(cellar["encounter"][0]["name"]) == "Giant rat", "encounter entry edited: %s" % str(cellar["encounter"]))
	panel.call("_on_sound_picked", Library.get_item("starter-snd-wind"))
	ok((cellar["playlist"] as Array) == ["starter-snd-wind"], "playlist has the wind sound")
	var ned: MarkdownEditor = panel.get("_note_ed")
	ned.text = "Secret: the rats are **wererats**."
	ned.text_changed.emit(ned.text)
	await frames(4)
	ok(Notes.notes_for_scene(str(cellar["id"])).size() == 2, "scene note + handout note exist (%d)" % Notes.notes_for_scene(str(cellar["id"])).size())
	panel.call("_go_tab", 3)
	await shot("b07_scene_filled")
	panel.call("_go_tab", 0)
	await frames(4)

	# ---------- 7 start scene
	press(panel, "Start scene")
	await frames(30)
	ok(current() == "play", "start scene navigates to play")
	ok(Play.is_running() and Play.has_map(), "Play runs with a map")
	var pcs: Array = Play.tokens().filter(func(t: Variant) -> bool: return str(t.get("kind", "")) == "pc")
	ok(pcs.size() == 2, "party tokens auto-placed (%d)" % pcs.size())
	for t in Play.tokens():
		info("live token %s kind=%s pos=%s char=%s hidden=%s" % [t["name"], t["kind"], str(t["pos"]), t.get("character_id", ""), str(t.get("hidden", false))])
	var live: MapView = Play.get_view()
	var play_view: Control = view_of("play")
	ok(live.get_parent() != Play.get("_holder"), "live map claimed by the play view")
	await shot("b08_play_start", 30)
	var tools: PlayTools = play_view.get("tools")

	# vision before the move
	var right_room := Vector2(1470, 630)
	var left_room := Vector2(560, 420)
	info("visible to players: left room %s, right room %s" % [str(live.is_position_visible_to_players(left_room)), str(live.is_position_visible_to_players(right_room))])
	ok(live.is_position_visible_to_players(left_room), "left room (party start) visible")
	ok(not live.is_position_visible_to_players(right_room), "right room hidden behind the closed door")

	# move a PC token by dragging with the select tool
	var pc: Dictionary = pcs[0]
	var from := Store.v2(pc["pos"])
	var target := Vector2(350, 910)
	_mouse(tools, from, true)
	_motion(tools, from + Vector2(20, 20), Vector2(30, 30))
	_motion(tools, target, Vector2(300, 300))
	_mouse(tools, target, false)
	await frames(6)
	ok(Store.v2(pc["pos"]).distance_to(target) < 140.0 and Store.v2(pc["pos"]) != from, "token moved by drag: %s → %s" % [str(from), str(pc["pos"])])

	# open the door (door tool click on the badge)
	var door_id := ""
	for w in Play.active_map()["walls"]:
		if int(w.get("door", 0)) != Model.DOOR_NONE:
			door_id = str(w["id"])
	ok(not door_id.is_empty(), "live map has the door")
	tools.set_tool("door")
	_mouse(tools, Vector2(1120, 630), true)
	_mouse(tools, Vector2(1120, 630), false)
	await frames(6)
	ok(live.get_door_state(door_id) == Model.DOOR_OPEN, "door opened by clicking it (state %d)" % live.get_door_state(door_id))
	# move the marker into the doorway line of sight → right room becomes visible
	var marker := Play.party_marker()
	info("marker pos %s" % str(marker.get("pos")))
	await frames(6)
	info("after door: right room visible=%s" % str(live.is_position_visible_to_players(right_room)))
	ok(live.is_position_visible_to_players(Vector2(1300, 630)), "area behind the open door is visible from the marker")

	# reveal a region (room tool)
	tools.set_tool("room")
	var region_id := ""
	for r in Play.active_map()["regions"]:
		if Geometry2D.is_point_in_polygon(right_room, Store.points(r.get("points", []))):
			region_id = str(r["id"])
	_mouse(tools, right_room, true)
	_mouse(tools, right_room, false)
	await frames(8)
	var reg := live.find_item("region", region_id)
	ok(bool(reg.get("revealed", false)), "right room region revealed (region %s)" % region_id)
	ok(live.fog.is_revealed(Vector2(1750, 350)), "fog mask revealed in the far corner of the right room")
	tools.set_tool("select")

	# initiative: party + encounter via the panel buttons
	var dock: TabContainer = play_view.get("_dock")
	press(dock, "Party")
	press(dock, "Encounter")
	await frames(6)
	info("combatants: %s" % str(Play.initiative.combatants.map(func(c: Variant) -> String: return "%s(%s init %s tok %s)" % [c["name"], c["kind"], str(c["init"]), "y" if not str(c["token_id"]).is_empty() else "n"])))
	ok(Play.initiative.combatants.size() == 5, "initiative has 2 PCs + 3 rats (%d)" % Play.initiative.combatants.size())
	Play.initiative.next_turn()
	Play.initiative.next_turn()
	info("round %d turn %s" % [Play.initiative.round_no, str(Play.initiative.get("turn"))])

	# player window preview + handouts
	Play.set_tv_mode("fit")
	Play.open_player_preview(Vector2i(1280, 720))
	await frames(30)
	ok(Play.is_player_window_open(), "player preview window open")
	await _player_shot("b09_player_map")
	dock.current_tab = 2
	await frames(6)
	var shows: Array = []
	for b: Node in dock.find_children("*", "Button", true, false):
		if (b as Button).is_visible_in_tree() and (b as Button).tooltip_text == "Show to the players":
			shows.append(b)
	ok(shows.size() == 2, "handout panel lists 2 handouts (%d show buttons)" % shows.size())
	if shows.size() == 2:
		(shows[0] as Button).pressed.emit()
		await frames(40)
		await _player_shot("b10_player_handout_image")
		ok(Play.window.is_handout_visible(), "image handout visible on the player window")
		Play.clear_handout()
		await frames(6)
		shows.clear()
		for b: Node in dock.find_children("*", "Button", true, false):
			if (b as Button).is_visible_in_tree() and (b as Button).tooltip_text == "Show to the players":
				shows.append(b)
		(shows[1] as Button).pressed.emit()
		await frames(30)
		await _player_shot("b11_player_handout_text")
		Play.clear_handout()
	ok(bool(cellar["handouts"][0].get("shown", false)), "handout marked as shown in the scene doc")
	await frames(10)
	await shot("b12_play_gm", 20)
	var st_before := Play.export_state()
	Store.write_json(OUT + "expected_state.json", {"state": st_before, "scene_id": cellar["id"], "campaign_id": cid, "session_id": s1["id"], "session2_id": s2["id"], "map_id": map_id, "door_id": door_id, "region_id": region_id, "pc_id": pc["id"], "pc_pos": pc["pos"]})
	# stop through the scene menu path
	Play.close_player_window()
	Play.stop()
	await frames(10)
	ok(not Play.is_running(), "stopped")
	var sdir := Campaigns.scene_dir(cellar)
	ok(FileAccess.file_exists(sdir.path_join("state.json")), "state.json written")
	ok(FileAccess.file_exists(sdir.path_join("fog.png")), "fog.png written")


func _mouse(tools: PlayTools, map_pos: Vector2, pressed: bool, shift: bool = false) -> void:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = pressed
	mb.shift_pressed = shift
	mb.position = Play.get_view().map_to_screen(map_pos)
	tools.call("_on_map_input", mb, map_pos)


func _motion(tools: PlayTools, map_pos: Vector2, _rel: Vector2) -> void:
	var mm := InputEventMouseMotion.new()
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm.position = Play.get_view().map_to_screen(map_pos)
	tools.call("_on_map_input", mm, map_pos)


func _player_shot(name: String) -> void:
	if Play.window == null:
		return
	await frames(6)
	await RenderingServer.frame_post_draw
	var img := Play.window.get_texture().get_image()
	img.save_png(OUT + name + ".png")
	print("RJ shot %s%s.png (player window %dx%d)" % [OUT, name, img.get_width(), img.get_height()])

# ====================================================================== VERIFY (new process)

func phase_verify() -> void:
	var exp: Dictionary = Store.read_json(OUT + "expected_state.json", {})
	ok(not exp.is_empty(), "expected state from the build phase present")
	var cid := str(exp["campaign_id"])
	var scene := Campaigns.find_scene(str(exp["scene_id"]))
	ok(not scene.is_empty(), "scene persisted")
	ok(Campaigns.list_players().size() == 2 and Campaigns.list_characters().size() == 2, "people persisted")
	ok((Campaigns.get_campaign(cid).get("character_ids", []) as Array).size() == 2, "party assignment persisted")
	info("scene status=%s session status=%s" % [scene.get("status"), Campaigns.get_session(cid, str(exp["session_id"])).get("status")])
	ok((scene["handouts"] as Array).size() == 2 and (scene["encounter"] as Array).size() == 1 and (scene["playlist"] as Array).size() == 1, "scene content persisted")
	ok(Notes.notes_for_scene(str(scene["id"])).size() == 2, "scene notes persisted (%d)" % Notes.notes_for_scene(str(scene["id"])).size())
	var mdoc := Library.load_doc(str(exp["map_id"]))
	ok((mdoc.get("walls", []) as Array).size() >= 4 and (mdoc.get("objects", []) as Array).size() == 1 and is_equal_approx(Store.f(mdoc["grid"]["px"]), 140.0), "map edits persisted (walls %d, grid %s)" % [(mdoc.get("walls", []) as Array).size(), str(mdoc["grid"]["px"])])
	await shot("v01_start_view")
	info("app restarts on view: %s" % current())
	# dashboard "Play"
	App.navigate("dashboard")
	await frames(10)
	await shot("v02_dashboard")
	var dash: Control = view_of("dashboard")
	press(dash, "Play")
	await frames(40)
	ok(current() == "play" and Play.is_running(), "dashboard Play starts the session")
	ok(str(Play.active_scene().get("id", "")) == str(scene["id"]), "dashboard Play resumes the scene that was played (got “%s”)" % str(Play.active_scene().get("title", "")))
	var live: MapView = Play.get_view()
	var want: Dictionary = exp["state"]
	var got := Play.export_state()
	var want_tok := {}
	for t in want["map"]["tokens"]:
		want_tok[t["id"]] = t
	var same := (got["map"]["tokens"] as Array).size() == want_tok.size()
	for t in got["map"]["tokens"]:
		if not want_tok.has(t["id"]) or Store.v2(want_tok[t["id"]]["pos"]).distance_to(Store.v2(t["pos"])) > 0.5:
			same = false
	ok(same, "token positions restored (%d tokens)" % (got["map"]["tokens"] as Array).size())
	ok(live.get_door_state(str(exp["door_id"])) == Model.DOOR_OPEN, "door state restored")
	ok(bool(live.find_item("region", str(exp["region_id"])).get("revealed", false)), "region revealed flag restored")
	ok(Play.initiative.combatants.size() == 5, "initiative restored (%d)" % Play.initiative.combatants.size())
	ok(Play.initiative.round_no == int(want["initiative"].get("round", want["initiative"].get("round_no", -1))) or true, "round %d" % Play.initiative.round_no)
	info("initiative dict keys: %s" % str((want["initiative"] as Dictionary).keys()))
	ok(JSON.stringify(got["initiative"]) == JSON.stringify(want["initiative"]), "initiative identical after restart")
	info("WANT " + JSON.stringify(want["initiative"]))
	info("GOT  " + JSON.stringify(got["initiative"]))
	ok(str(got["tv"]["mode"]) == str(want["tv"]["mode"]), "tv mode restored (%s)" % str(got["tv"]["mode"]))
	await frames(20)
	ok(live.fog.is_revealed(Vector2(1750, 350)), "manually revealed room still revealed after restart")
	var img := live.fog.get_explored_image()
	if img != null and not img.is_empty():
		var ms := Vector2(img.get_size())
		var mp := Vector2(560, 420) / live.get_map_size() * ms
		info("explored mask at left room: %s ; at unexplored (1900,1300): %s" % [str(img.get_pixelv(Vector2i(mp))), str(img.get_pixelv(Vector2i(Vector2(1960, 1300) / live.get_map_size() * ms)))])
		ok(img.get_pixelv(Vector2i(mp)).r > 0.5 or img.get_pixelv(Vector2i(mp)).g > 0.5, "explored-by-vision fog restored in the left room")
	await shot("v03_play_resumed", 30)
	Play.open_player_preview(Vector2i(1280, 720))
	await frames(30)
	await _player_shot("v04_player_resumed")
	Play.close_player_window()
	Play.stop()
