extends Node
## Wave 12 integration: the cross-step wiring through the REAL entry points — headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/integrate_w12_test.gd
## A  library (N6): rail "Maps" = map files only, "Map pictures" = pictures + video maps; cross-links (maps_using /
##    map_backgrounds / "Used by N scenes")
## B  N7 + scene page: a picture picked on the scene page of TWO scenes asks "Use the existing map" (default) → both scenes
##    use the ONE map file, no duplicate
## C  N1 / N3: "Set up scene" (scene page button → App.navigate("scene_editor", {scene_id})) → the scene editor writes
##    the scene's overlay, the map file hash never changes. Package P3: the scene editor is its own view
##    (SceneEditorView) and adds no walls any more (states-only rule) — the scene's own item "wa" is a LIGHT now
## D  N5 + N7: a PICTURE scene opened in the scene editor asks the reuse question and switches to the map file
## E  N2: the second scene on the same map file differs; a later edit of the map file flows through to both scenes
## F  Play composes the scene (map file + overlay); the other scene does not show it
## G  N8: ⇧click selects 3 map tokens, a click on a member opens the group menu, "Form a squad (3)" = one squad
## H  N4: "Keep in this scene" moves the squad (integrate fix) + a placed picture into the overlay; ⌘Z / ⇧⌘Z; "Reset
##    scene" keeps them; the map file is unchanged; the other scene has none of it; a duplicated scene has them; N1 fork
##    = a map file of its own with them, the shared map file untouched.
##    Scene editor P2: the goblins added to the map FILE in E become the scenes' own tokens (SceneMigration.migrate_map,
##    what the start migration does), so their squad is kept in the overlay's `add`; the grid switch is no scene content
##    any more (states-only rule, SceneRules) — it stays play state and "Reset scene" drops it
## I  N10: a note with two tables edited as a real grid in the notes view: the edited table is canonical GFM (pipe
##    escaped), the untouched table and the text around stay BYTE-IDENTICAL, an untouched note saves byte-identically;
##    renderers / sync converters (Markdown.to_bbcode, MdHtml, NotionMd) round-trip the edited table
## J  N9: the checkbox kit in real views (settings view, the reuse question, the scene page, the Play group menu)

var failures := 0
var checks := 0
var _tmp := ""
var _nav: Array = []
var pic: Dictionary = {}
var mid := ""
var c: Dictionary = {}
var se: Dictionary = {}
var sa: Dictionary = {}   # "Camp after the raid"
var sb: Dictionary = {}   # "Camp before the raid"
var h_base := ""


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func settle() -> void:
	await get_tree().create_timer(0.3).timeout
	await frames(3)


func _md5(id: String) -> String:
	return FileAccess.get_md5(Library.doc_path(id))


func _find(doc: Dictionary, key: String, id: String) -> Dictionary:
	for it: Variant in doc.get(key, []):
		if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
			return it
	return {}


func _wall(x: float, id: String) -> Dictionary:
	var w := Model.wall()
	w["id"] = id
	w["points"] = [[x, 100.0], [x, 900.0]]
	return w


func _token(name: String, pos: Vector2, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = "monster"
	t["pos"] = Store.arr(pos)
	t["id"] = id
	t["hp_max"] = 10
	t["hp"] = 10
	return t


## Every open dialog (recursive: UI dialogs live under the owner's window).
func _dialogs() -> Array:
	var out: Array = []
	for d in get_tree().root.find_children("*", "AcceptDialog", true, false):
		if not (d as Node).is_queued_for_deletion():
			out.append(d)
	return out


func _reuse_dialog() -> AcceptDialog:
	for d in _dialogs():
		if not (d as Node).find_children("*", "LibMapReuse", true, false).is_empty():
			return d
	return null


## What OK does: hide, then "confirmed".
func _confirm(d: AcceptDialog) -> void:
	d.hide()
	d.confirmed.emit()
	d.queue_free()


func _campaign_view() -> CampaignView:
	var v: CampaignView = (load("res://campaign/campaign_view.gd") as GDScript).new()
	v.size = Vector2(1400, 900)
	get_tree().root.add_child(v)
	return v


func _mb(pos: Vector2, pressed: bool, shift := false) -> InputEventMouseButton:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = pressed
	mb.position = pos
	mb.shift_pressed = shift
	return mb


func _click(t: PlayTools, pos: Vector2, shift := false) -> void:
	t._on_map_input(_mb(pos, true, shift), pos)
	t._on_map_input(_mb(pos, false, shift), pos)


func _tpos(id: String) -> Vector2:
	return Store.v2(Play.find_token(id).get("pos"))


## The scene's tokens in its overlay {id: token}: its own tokens (`add`) — scene editor P2: the map file's goblins are
## the scenes' own tokens since the migration — plus field changes of map tokens (`change`).
func _ov_tokens_change(sdir: String) -> Dictionary:
	var lv: Dictionary = ((MapOverlay.load_file(sdir).get("levels", {}) as Dictionary).get("main", {}) as Dictionary)
	var out: Dictionary = ((lv.get("change", {}) as Dictionary).get("tokens", {}) as Dictionary).duplicate(true)
	for t: Variant in ((lv.get("add", {}) as Dictionary).get("tokens", []) as Array):
		if t is Dictionary:
			out[str((t as Dictionary).get("id", ""))] = t
	return out


func _ov_has_add(sdir: String, key: String, id: String) -> bool:
	var lv: Dictionary = ((MapOverlay.load_file(sdir).get("levels", {}) as Dictionary).get("main", {}) as Dictionary)
	return ((lv.get("add", {}) as Dictionary).get(key, []) as Array).any(func(o: Variant) -> bool: return o is Dictionary and str((o as Dictionary).get("id", "")) == id)


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	App.navigate_requested.connect(func(v: String, a: Dictionary) -> void: _nav.append([v, a]))
	_tmp = App.cache_dir("integrate_w12_src")
	Store.ensure_dir(_tmp)
	var img := Image.create(1600, 1200, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.32, 0.4, 0.28))
	var p := _tmp.path_join("raid-camp.png")
	img.save_png(p)
	pic = Library.import_file(p, {"category": "map_image"})
	var red := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	red.fill(Color8(240, 0, 0))
	MapAssets.register_texture("iw12-red", ImageTexture.create_from_image(red))
	await _test_a()
	await _test_b()
	await _test_c()
	await _test_d()
	await _test_e()
	await _test_f_to_h()
	await _test_i()
	await _test_j()
	Play.stop()
	MapTasks.join_all()
	print("integrate_w12_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ A library separation

func _test_a() -> void:
	# "New map from image" path without users: created at once (no question)
	var out := {"item": {}, "created": false}
	CampaignOps.map_for_asset(self, pic, func(it: Dictionary, created: bool) -> void:
		out["item"] = it
		out["created"] = created)
	await frames()
	check(bool(out["created"]) and str((out["item"] as Dictionary).get("kind", "")) == "map", "(A) the picture's first map file is created at once")
	mid = str((out["item"] as Dictionary).get("id", ""))
	check(_reuse_dialog() == null, "(A) no question for an unused picture")
	var rail := {}
	var rail_defs: Array = (load("res://library/library_view.gd") as GDScript).get_script_constant_map().get("RAIL", [])
	for r: Dictionary in rail_defs:
		rail[str(r["key"])] = r["filter"]
	eq(rail.get("map"), {"kind": "map"}, "(A) rail “Maps” = map files only")
	eq(rail.get("map_image"), {"map_picture": true}, "(A) rail “Map pictures” = pictures + video maps")
	var maps := Library.query_ids(rail["map"])
	var pics := Library.query_ids(rail["map_image"])
	check(maps.has(mid) and not maps.has(str(pic["id"])), "(A) the map file is under Maps, its picture is not")
	check(pics.has(str(pic["id"])) and not pics.has(mid), "(A) the picture is under Map pictures, the map file is not")
	eq(Library.maps_using(str(pic["id"])), PackedStringArray([mid]), "(A) cross-link: the picture is used in 1 map")
	check(Library.map_backgrounds(mid).has(str(pic["id"])), "(A) cross-link: the map's background picture")
	check(Library.is_map_picture(pic) and not Library.is_map_picture(Library.get_item(mid)), "(A) is_map_picture")
	eq(str(Library.get_item(str(pic["id"])).get("category", "")), "map_image", "(A) the category is never rewritten (D18)")

# ================================================================ B scene page → reuse question

func _pick_on_scene_page(view: CampaignView, sc: Dictionary) -> void:
	view.open({"scene_id": str(sc["id"])})
	await frames(3)
	var panel := view.detail_panel() as SceneDetailPanel
	check(panel != null, "(B) the scene page is open")
	if panel == null:
		return
	panel.call("_on_map_picked", Library.get_item(str(pic["id"])))
	await frames(2)
	var d := _reuse_dialog()
	check(d != null, "(B) picking the picture asks “Use the existing map” / “Create another map”")
	if d != null:
		var reuse: LibMapReuse = d.find_children("*", "LibMapReuse", true, false)[0]
		eq(reuse.choice, LibMapReuse.USE, "(B) “Use the existing map” is the default")
		eq(reuse.chosen_map_id(), mid, "(B) …the map file that shows the picture")
		_confirm(d)
	await frames(3)
	view.flush()


func _test_b() -> void:
	c = Campaigns.create_campaign("Raid")
	se = Campaigns.create_session(str(c["id"]), "Night")
	sa = Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp after the raid")
	sb = Campaigns.create_scene(str(c["id"]), str(se["id"]), "Camp before the raid")
	var n0 := Library.query_ids({"kind": "map"}).size()
	var view := _campaign_view()
	await frames(2)
	await _pick_on_scene_page(view, sa)
	await _pick_on_scene_page(view, sb)
	sa = Campaigns.find_scene(str(sa["id"]))
	sb = Campaigns.find_scene(str(sb["id"]))
	eq(str(sa.get("map_id", "")), mid, "(B) scene A uses the map file")
	eq(str(sb.get("map_id", "")), mid, "(B) scene B uses the SAME map file")
	eq(Library.query_ids({"kind": "map"}).size(), n0, "(B) no duplicate map file")
	# the scene page shows the shared map (summary) and the scene editor entry
	view.open({"scene_id": str(sa["id"])})
	await settle()
	var panel := view.detail_panel() as SceneDetailPanel
	var summ: Label = panel.find_child("SceneMapSummary", true, false) if panel != null else null
	check(summ != null and summ.text.contains(I18n.t("shared by %d scenes") % 2), "(B) scene page: “shared by 2 scenes” (%s)" % (summ.text if summ != null else "none"))
	var own: Button = panel.find_child("SetUpScene", true, false) if panel != null else null
	check(own != null and panel.find_child("ForkMap", true, false) != null, "(B) scene page: “Set up scene” + “Fork …”")
	# C starts from this button
	_nav.clear()
	if own != null:
		own.pressed.emit()
	await frames(1)
	check(_nav.size() == 1 and str(_nav[0][0]) == "scene_editor" and str((_nav[0][1] as Dictionary).get("scene_id", "")) == str(sa["id"]), "(B) “Set up scene” navigates to the scene editor (%s)" % str(_nav))
	view.queue_free()
	await frames(2)

# ================================================================ C scene editor → overlay, map hash unchanged

var ed: MapEditorView


func _test_c() -> void:
	ed = SceneEditorView.new()
	ed.size = Vector2(1400, 900)
	add_child(ed)
	await frames(3)
	var args: Dictionary = _nav[0][1] if not _nav.is_empty() else {"scene_id": str(sa["id"])}
	ed.open(args)
	await frames(2)
	check(ed.scene.active() and ed.scene.scene_id() == str(sa["id"]) and ed.map_id == "", "(C) the scene editor has the scene")
	h_base = _md5(mid)   # (after the one-time id stamp of the first open)
	var l := Model.light()
	l["id"] = "la"
	l["pos"] = [400.0, 400.0]
	var lw := Model.light()
	lw["id"] = "wa"
	lw["pos"] = [1300.0, 500.0]
	ed.add_items("Add light", [{"kind": "light", "item": lw}])
	ed.add_items("Add light", [{"kind": "light", "item": l}])
	ed.save_now(true)
	var sdir := Campaigns.scene_dir(sa)
	check(FileAccess.file_exists(MapOverlay.path(sdir)), "(C) the scene editor wrote map_overlay.json")
	check(_ov_has_add(sdir, "lights", "wa") and _ov_has_add(sdir, "lights", "la"), "(C) the overlay holds the scene's two lights")
	eq(_md5(mid), h_base, "(C) the map file was not written")
	# N3: the level structure and the map size are locked with the reason
	check(not ed.scene.allow("size") and not ed.scene.lock_reason("size").is_empty(), "(C) N3: the map size is locked (with the reason)")
	check(not ed.scene.allow("levels") and not ed.scene.lock_reason("levels").is_empty(), "(C) N3: the levels are locked (with the reason)")
	ed.close_map()

# ================================================================ D picture scene (N5 + N7)

func _test_d() -> void:
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Old picture scene")
	sc["map_id"] = str(pic["id"])   # a scene made before wave 12 (picture shown directly)
	Campaigns.save_scene(sc)
	var n0 := Library.query_ids({"kind": "map"}).size()
	check(not ed.open_scene(str(sc["id"])), "(D) a picture scene asks first (pending)")
	await frames(2)
	var d := _reuse_dialog()
	check(d != null, "(D) the reuse question (N7) — a map file already shows the picture")
	if d != null:
		_confirm(d)
	await frames(4)
	eq(str(Campaigns.find_scene(str(sc["id"])).get("map_id", "")), mid, "(D) the scene switched to the existing map file")
	eq(Library.query_ids({"kind": "map"}).size(), n0, "(D) no new map file")
	check(ed.scene.active() and ed.scene.base_id == mid, "(D) then the scene editor opened on it")
	eq(_md5(mid), h_base, "(D) the map file is still unchanged")
	ed.close_map()

# ================================================================ E second scene differs + base edit flows through

## The scene's composed map (map file + the scene's overlay for it; no overlay = the map file).
func _scene_doc(sc: Dictionary) -> Dictionary:
	var s := Campaigns.find_scene(str(sc["id"]))
	var m := str(s.get("map_id", ""))
	return MapOverlay.compose(Library.load_doc(m), Campaigns.scene_dir(s), m)


func _test_e() -> void:
	var ca := _scene_doc(sa)
	var cb := _scene_doc(sb)
	check(not _find(ca["doc"], "lights", "wa").is_empty(), "(E) scene A composes its own light")
	check(_find(cb["doc"], "lights", "wa").is_empty() and _find(cb["doc"], "lights", "la").is_empty(), "(E) scene B (same map file) has none of it")
	# the map file itself is edited (map editor, base mode): a wall + three goblins
	var dd := Library.load_doc(mid)
	(dd["walls"] as Array).append(_wall(200, "wbase"))
	for spec: Array in [["Goblin 1", Vector2(650, 650), "t1"], ["Goblin 2", Vector2(850, 650), "t2"], ["Goblin 3", Vector2(650, 850), "t3"]]:
		(dd["tokens"] as Array).append(_token(spec[0], spec[1], spec[2]))
	Library.save_doc(mid, dd)
	Library.flush()
	# scene editor P2: tokens of a map file used by scenes become the scenes' own start setup (as the start migration does)
	var mg := SceneMigration.migrate_map(mid)
	check(int(mg["tokens"]) == 3 and int(mg["scenes"]) >= 2, "(E) the goblins became the scenes' own tokens (%s)" % str(mg))
	check(not SceneMigration.map_has_setup(Library.load_doc(mid)), "(E) …and left the map file")
	h_base = _md5(mid)
	ca = _scene_doc(sa)
	cb = _scene_doc(sb)
	check(not _find(ca["doc"], "walls", "wbase").is_empty() and not _find(ca["doc"], "lights", "wa").is_empty(), "(E) N2: the map file's new wall reaches scene A, its own light stays")
	check(not _find(ca["doc"], "tokens", "t1").is_empty(), "(E) N2: the map file's new tokens reach scene A")
	check(not _find(cb["doc"], "walls", "wbase").is_empty() and _find(cb["doc"], "lights", "wa").is_empty(), "(E) scene B gets the map file's wall only")

# ================================================================ F–H Play: composition, multi-select squad, keep, reset, duplicate, fork

func _test_f_to_h() -> void:
	Play.start_scene(Campaigns.find_scene(str(sa["id"])))
	await frames(3)
	var m := Play.active_map()
	check(not _find(m, "lights", "wa").is_empty() and not _find(m, "walls", "wbase").is_empty(), "(F) Play shows the composition (scene light + map file wall)")
	check(not Play.get_view().find_item("light", "la").is_empty(), "(F) the live map has the scene's light")
	eq(Play.overlay_dir, Campaigns.scene_dir(sa), "(F) Play composes the scene's overlay")
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	get_tree().root.add_child(pv)
	await frames(3)
	_pv_checks(pv)
	var tools: PlayTools = pv.get("tools")
	tools.set_tool("select")
	# ---- G: ⇧click multi-select + group menu "Form a squad"
	_click(tools, _tpos("t1"))
	_click(tools, _tpos("t2"), true)
	_click(tools, _tpos("t3"), true)
	check(Play.selected_tokens.size() == 3, "(G) ⇧click selected 3 tokens (%s)" % str(Play.selected_tokens))
	_click(tools, _tpos("t2"))
	await frames(1)
	var menu: PlayActionMenu = pv.call("action_menu")
	check(menu.is_open() and menu.kind == "multi", "(G) a click on a member opens the group menu (%s)" % menu.kind)
	var form: Button = null
	for b in menu.find_children("*", "Button", true, false):
		if (b as Button).text.contains(I18n.t("Form a squad (%d)") % 3):
			form = b
	check(form != null, "(G) “Form a squad (3)” row")
	if form != null:
		form.pressed.emit()
	var sq := MapAttach.squad_of(Play.find_token("t1"))
	check(not sq.is_empty() and MapAttach.squad_of(Play.find_token("t2")) == sq and MapAttach.squad_of(Play.find_token("t3")) == sq, "(G) the three goblins are one squad (%s)" % sq)
	menu.close()
	await frames(1)
	# ---- H: keep in this scene (squad + a placed picture + the grid switch)
	var placed := Play.items.place("iw12-red", Vector2(1100, 400), "prop")
	var pid := str(placed.get("id", ""))
	var g0 := Play.items.grid_shown()
	Play.items.toggle_grid()
	var g1 := Play.items.grid_shown()
	check(g1 != g0, "(H) “Show grid” switched the grid for this scene")
	var s := PlaySceneKeep.summary()
	check(int(s["links"]) == 3 and int(s["items"]) == 1 and int(s["stays"]["grid"]) >= 1 and str(s["refused"]).is_empty(), "(H) keep summary: 3 squad members, 1 picture; the grid stays play state (%s)" % str(s))
	var q := PlaySceneKeep.confirm_content(s)
	var rows := q.find_child("KeepRows", true, false)
	check(rows != null and rows.get_child_count() == 2, "(H) the question lists picture / squads")
	check(q.find_child("KeepStays", true, false) != null, "(H) …and says the grid switch stays play state")
	q.free()
	var sdir := Campaigns.scene_dir(sa)
	var before := MapOverlay.load_file(sdir)
	check(PlaySceneKeep.keep(), "(H) Keep in this scene")
	var tch := _ov_tokens_change(sdir)
	check(str((tch.get("t1", {}) as Dictionary).get("squad", "")) == sq and str((tch.get("t3", {}) as Dictionary).get("squad", "")) == sq, "(H) the squad is part of the scene's overlay (%s)" % str(tch))
	check(_ov_has_add(sdir, "objects", pid), "(H) the placed picture is part of the overlay")
	check(Play.items.list.is_empty() and not Play.items.grid_over.is_empty(), "(H) the picture left the runtime; the grid switch stays play state")
	eq(_md5(mid), h_base, "(H) the map file is unchanged")
	# ⌘Z / ⇧⌘Z: one step
	check(Play.items.undo(), "(H) ⌘Z")
	eq(MapOverlay.load_file(sdir), before, "(H) ⌘Z: the overlay as before")
	eq(MapAttach.squad_of(Play.find_token("t1")), sq, "(H) ⌘Z: the squad is play state again (not lost)")
	check(Play.items.list.size() == 1, "(H) ⌘Z: the picture is a scene item again")
	check(Play.items.redo(), "(H) ⇧⌘Z")
	eq(str((_ov_tokens_change(sdir).get("t2", {}) as Dictionary).get("squad", "")), sq, "(H) ⇧⌘Z: the squad is kept again")
	# Reset keeps it
	Play.reset_scene()
	await frames(3)
	eq(MapAttach.squad_of(Play.find_token("t1")), sq, "(H) after “Reset scene” the squad is still there")
	eq(MapAttach.squad_of(Play.find_token("t3")), sq, "(H) …for every member")
	check(not _find(Play.active_map(), "objects", pid).is_empty(), "(H) after Reset the kept picture is there")
	eq(Play.items.grid_shown(), g0, "(H) after Reset the grid is the map's again (the switch was play state)")
	eq(_md5(mid), h_base, "(H) the map file is still unchanged")
	Play.claim_view(null)
	pv.queue_free()
	await frames(2)
	# the other scene on the same map file: none of it
	Play.start_scene(Campaigns.find_scene(str(sb["id"])))
	await frames(3)
	check(MapAttach.squad_of(Play.find_token("t1")).is_empty() and _find(Play.active_map(), "objects", pid).is_empty(), "(H) scene B: no squad, no kept picture")
	check(_find(Play.active_map(), "lights", "wa").is_empty(), "(H) scene B: no scene light")
	Play.stop()
	# a duplicated scene has them
	var cp := CampaignOps.duplicate_scene(Campaigns.find_scene(str(sa["id"])))
	var cc := _scene_doc(cp)
	eq(str(_find(cc["doc"], "tokens", "t2").get("squad", "")), sq, "(H) the duplicated scene keeps the squad")
	check(not _find(cc["doc"], "objects", pid).is_empty() and not _find(cc["doc"], "lights", "wa").is_empty(), "(H) …and the picture + the scene light")
	# N1 fork
	var fk := SceneMapOps.fork(Campaigns.find_scene(str(sa["id"])), "Camp – after")
	var nid := str(fk.get("id", ""))
	check(not nid.is_empty() and str(fk.get("kind", "")) == "map", "(H) fork made a map file")
	eq(str(Campaigns.find_scene(str(sa["id"])).get("map_id", "")), nid, "(H) the scene uses its own map file now")
	check(not FileAccess.file_exists(MapOverlay.path(sdir)), "(H) the overlay left the scene")
	var fd := Library.load_doc(nid)
	eq(str(_find(fd, "tokens", "t1").get("squad", "")), sq, "(H) the fork has the squad")
	check(not _find(fd, "lights", "wa").is_empty() and not _find(fd, "objects", pid).is_empty(), "(H) the fork has the scene light + the kept picture")
	eq(_md5(mid), h_base, "(H) the shared map file is untouched by the fork")
	eq(str(Campaigns.find_scene(str(sb["id"])).get("map_id", "")), mid, "(H) scene B stays on the shared map file")
	check(Library.maps_using(str(pic["id"])).has(nid) and Library.maps_using(str(pic["id"])).has(mid), "(H) the picture is now used in 2 maps (cross-link)")

# ================================================================ I notes table (N10)

const NOTE_SRC := "Intro\n\n| Name | HP |\n| --- | ---: |\n| Goblin | 7 |\n| Orc \\| Boss | `15` |\n\nMiddle text\n\nName | Value\n---|---:\nSword | 15 gp\nShield|10 gp\n\nEnd.\n"
const UNTOUCHED_TABLE := "Name | Value\n---|---:\nSword | 15 gp\nShield|10 gp\n"


func _key(ed2: Control, keycode: Key, unicode: int = 0, shift := false) -> void:
	var e := InputEventKey.new()
	e.keycode = keycode
	e.unicode = unicode
	e.pressed = true
	e.shift_pressed = shift
	ed2.call("_gui_input", e)


func _test_i() -> void:
	var note := Notes.create_note(str(c["id"]), "Loot", {"body": NOTE_SRC})
	var other := Notes.create_note(str(c["id"]), "Loot copy", {"body": NOTE_SRC})
	var path := str(other["path"])
	var raw0 := FileAccess.get_file_as_string(path)
	var nv: Control = (load("res://notes/notes_view.gd") as GDScript).new()
	nv.size = Vector2(1400, 900)
	add_child(nv)
	await frames(3)
	# an untouched note saves byte-identically
	nv.call("open", {"note_id": str(other["id"])})
	await frames(3)
	var md: MarkdownEditor = nv.get("_md")
	eq(md.text, NOTE_SRC, "(I) the editor reads the note unchanged")
	nv.call("_flush")
	nv.call("_save_now")
	eq(FileAccess.get_file_as_string(path), raw0, "(I) an untouched note is written back byte-identically")
	# the real grid: type into a cell of the first table
	nv.call("open", {"note_id": str(note["id"])})
	await frames(3)
	md.set_view("rich")
	await frames(2)
	var rich := md.get_rich_editor()
	var doc := rich.document
	var tb := -1
	for i in doc.blocks.size():
		if doc.blocks[i].type == RichBlock.TABLE:
			tb = i
			break
	check(tb >= 0, "(I) the table is a TABLE block (a real grid, not Markdown text)")
	if tb < 0:
		nv.queue_free()
		return
	var n_tables := doc.blocks.filter(func(b: RichBlock) -> bool: return b.type == RichBlock.TABLE).size()
	eq(n_tables, 2, "(I) both tables are grids")
	var rg := doc.table_cell_range(tb, 0, 1)
	doc.set_caret(Vector2i(tb, rg.y))
	rich.grab_focus()
	for ch in " king|":
		_key(rich, KEY_NONE, ch.unicode_at(0))
	rg = doc.table_cell_range(tb, 0, 1)
	eq(doc.blocks[tb].text.substr(rg.x, rg.y - rg.x), "Goblin king|", "(I) typed into the cell (the pipe is text)")
	_key(rich, KEY_TAB)
	eq(doc.table_cell(doc.caret), Vector2i(1, 1), "(I) Tab → next cell")
	nv.call("_flush")
	var body := str(Notes.get_note(str(note["id"])).get("body", ""))
	check(body.begins_with("Intro\n\n| Name |"), "(I) the text before the table is unchanged")
	check(body.contains("\n\nMiddle text\n\n" + UNTOUCHED_TABLE + "\nEnd.\n"), "(I) the untouched table + the text around it stay byte-identical:\n" + body)
	check(body.contains("Goblin king\\|"), "(I) the typed pipe is stored escaped")
	var t1 := body.substr(body.find("| Name"), body.find("\n\nMiddle") - body.find("| Name")) + "\n"
	var parsed := RichTable.parse(t1)
	check(int(parsed.get("cols", 0)) == 2 and (parsed.get("rows", []) as Array).size() == 3, "(I) the edited table is GFM with 2 columns, 3 rows (%s)" % t1)
	check(t1.contains("---:"), "(I) the column alignment is kept")
	check(t1.contains("Orc \\| Boss"), "(I) the escaped pipe of the other cell is kept")
	# renderers + sync converters round-trip the edited table
	var bb := Markdown.to_bbcode(body, {"images": "off"})
	eq(bb.count("[table=2]"), 2, "(I) Markdown.to_bbcode renders both tables with 2 columns")
	check(bb.contains("Goblin king|"), "(I) …the typed pipe as text")
	var html := MdHtml.to_html(t1)
	check(html.contains("<td>Goblin king|</td>") and html.count("<th>") == 2, "(I) MdHtml: one cell with the pipe: " + html)
	var back := MdHtml.to_markdown(html)
	check(RichTable.parse(back.strip_edges() + "\n").get("rows", []).size() == 3 and back.contains("Goblin king\\|"), "(I) MdHtml round trip: " + back)
	var notion := NotionMd.from_notion(NotionMd.to_notion(t1.strip_edges()))
	eq(notion, t1.strip_edges(), "(I) Notion round trip of the edited table")
	var rd := RichDocument.new()
	rd.set_markdown(body)
	eq(rd.get_markdown(), body, "(I) the saved note opens and saves again byte-identically")
	nv.queue_free()
	await frames(2)

# ================================================================ J checkbox kit in real views (N9)

func _checks_in(n: Node, out: Array) -> void:
	if n is CheckBox or n is CheckButton:
		out.append(n)
	for ch in n.get_children():
		_checks_in(ch, out)


## N9 in the real Play view (under the root window = the app's theme chain).
func _pv_checks(pv: Control) -> void:
	var boxes: Array = []
	_checks_in(pv, boxes)
	check(not boxes.is_empty(), "(J) the Play view has check boxes / switches (%d)" % boxes.size())
	for b: Button in boxes:
		check(not b.has_theme_icon_override("checked") and not b.has_theme_icon_override("unchecked"), "(J) Play: %s has no icon override" % b.name)
		if b is CheckButton:
			check(b.get_theme_icon("checked", "CheckButton").get_height() == UI.s(AppTheme.SWITCH_H), "(J) Play: the theme switch (%s)" % b.name)
		else:
			check(b.get_theme_icon("unchecked", "CheckBox").get_width() == UI.s(AppTheme.CHECK_PX), "(J) Play: the theme box (%s)" % b.name)


func _test_j() -> void:
	var host := VBoxContainer.new()
	host.size = Vector2(1400, 900)
	get_tree().root.add_child(host)
	# settings view: its OptionButton lists are radio items with the theme's radio circle
	var sv: Control = (load("res://app/views/settings_view.gd") as GDScript).new()
	sv.custom_minimum_size = Vector2(1400, 600)
	host.add_child(sv)
	await frames(3)
	var opts := sv.find_children("*", "OptionButton", true, false)
	check(not opts.is_empty(), "(J) the settings view has option lists")
	for o in opts:
		var pop := (o as OptionButton).get_popup()
		check(pop.item_count > 0 and pop.is_item_radio_checkable(0), "(J) settings: the list items are radio items")
		check(pop.get_theme_icon("radio_checked", "PopupMenu") == UI.radio_icon(true, false, AppTheme.MENU_CHECK_PX), "(J) settings: the list shows the theme radio")
		check(pop.get_theme_icon("radio_unchecked", "PopupMenu") == UI.radio_icon(false, false, AppTheme.MENU_CHECK_PX), "(J) settings: unchecked radio visible (ring)")
	sv.queue_free()
	# the reuse question's radio boxes
	var panel := LibMapReuse.new()
	check(panel.setup(str(pic["id"])), "(J) the reuse question for a used picture")
	host.add_child(panel)
	await frames(1)
	check(panel.use_box.get_theme_icon("radio_checked", "CheckBox") == UI.radio_icon(true, false, AppTheme.CHECK_PX), "(J) the reuse question uses the theme radio")
	panel.queue_free()
	# the scene page's toggles (handout "Shown") use the theme box
	var sdp := SceneDetailPanel.new()
	var row: Control = sdp.call("_handout_row", {"title": "Map", "asset_id": "", "shown": false}, 0, 1)
	host.add_child(row)
	await frames(1)
	var hb: Array = []
	_checks_in(row, hb)
	check(hb.size() == 1 and not (hb[0] as Button).has_theme_icon_override("unchecked") and (hb[0] as Button).get_theme_icon("unchecked", "CheckBox").get_width() == UI.s(AppTheme.CHECK_PX), "(J) scene page handout box = theme box")
	row.queue_free()
	sdp.free()
	# menus: check items show the FULL box (unchecked visible too)
	var pm := PopupMenu.new()
	pm.add_check_item("Grid on TV")
	host.add_child(pm)
	await frames(1)
	check(pm.get_theme_icon("unchecked", "PopupMenu") == UI.check_icon("off", false, AppTheme.MENU_CHECK_PX), "(J) menus: an unchecked item shows the box")
	host.queue_free()
	await frames(2)
