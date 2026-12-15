extends Node
## Wave-10 integration regressions (docs/reports/wave10-integrate.md): the cross-step wiring of the asset + layer system
## (steps assets, interact, linking) through the REAL entry points (Finder drops on the Play view / map editor, the layer
## wheel, the import preview dialog, the edit-defaults dialog, PlayTools / editor tool input, the shared clipboard).
##  A  Finder FOLDER on the Play view → import preview (thumbnails, file-name sizes per chosen layer, shared defaults) →
##     imported + placed with the defaults and the file-name sizes, one undo step; default layer stored (D18)
##  B  ONE Finder file → layer wheel (remembered layer preselected) → Characters → Token / Picture (D1) → a token with
##     the file-name size; ⇧ skips the wheel (remembered layer + token choice); editor: file → wheel → Props object
##  C  "Edit defaults" (real dialog) → "Also update the copies" (real confirm) in Play and in the editor; one undo; the
##     map file stays untouched; the size stays live (D3)
##  D  a map-file object in Play: layer / lock / visibility / replace / align for THIS scene only (D2) — the map file
##     hash never changes, the overrides survive a restart
##  E  flip by handle (D4) on a parent: the attached torch ("flip" constraint) mirrors with it; one undo
##  F  locked by the asset's defaults: a plain click / drag does nothing, double-click and ⌘click select it (D10) — Play
##     (PlayTools input) and editor (select tool)
##  G  hidden by the asset's defaults: GM-only node at half opacity (D12) in Play and the editor
##  H  ⌥drag duplicates through real input (D11): Play PlayTools + editor select tool, the "copy" child comes along, one
##     undo step, no ping
##  I  clipboard editor → Play: hidden object stays hidden, torch stays on its crate, rider on its horse, squad renamed
##  J  constraints cascade (D13): delete takes the attachment along, a token rider is only detached, "delete" switched
##     off keeps the child — Play and editor
##  K  squad move with attachments (D14): arrow key / drag moves members and the torch exactly once — Play and editor
##  L  auto-attach on drop (D15): a library character dropped through the wheel onto a mount rides it (token in Play,
##     picture in the editor), with the ride constraint set
##   tools/godot.sh -s res://tools/test.gd -- res://tests/integrate_w10_test.gd

var failures := 0
var checks := 0
var _dir := ""
var _n := 0
var _toasts: Array = []


func ok(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func until(fn: Callable, max_frames: int = 900) -> bool:
	for i in max_frames:
		if bool(fn.call()):
			return true
		await get_tree().process_frame
	return bool(fn.call())


func near(a: Vector2, b: Vector2, eps: float = 0.6) -> bool:
	return a.distance_to(b) <= eps


func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	App.toast_requested.connect(func(t: String, _k: String) -> void: _toasts.append(t))
	_dir = App.cache_dir("w10_integrate")
	DirAccess.make_dir_recursive_absolute(_dir)
	await _a_folder_preview()
	await _b_wheel()
	await _c_edit_defaults()
	await _d_map_overrides()
	await _e_flip_cascade()
	await _f_g_locked_hidden()
	await _h_alt_drag()
	await _i_clipboard()
	await _j_cascade()
	await _k_squads()
	await _l_auto_attach()
	Play.stop()
	MapClipboard.clear()
	await frames(2)
	print("integrate_w10_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ---------------------------------------------------------------- helpers

func _png(path: String, w: int, h: int, col: Color) -> String:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := Image.create(maxi(1, w / 8), maxi(1, h / 8), false, Image.FORMAT_RGBA8)
	_n += 1
	img.fill(Color(col, 1.0 - _n * 0.002))   # every picture distinct (the library de-duplicates identical files)
	img.resize(w, h)
	img.save_png(path)
	return path


func _import(name: String, w: int, h: int, col: Color, opts: Dictionary = {}) -> Dictionary:
	var o := opts.duplicate()
	o["silent"] = true
	return Library.import_file(_png(_dir.path_join("lib").path_join(name + ".png"), w, h, col), o)


func _doc(title: String) -> Dictionary:
	var doc := Model.map(title, 2400, 1600)
	for spec: Array in [["Aria", "pc", "pc1", Vector2(250, 250)], ["Goblin", "monster", "gob1", Vector2(650, 1250)],
			["Wolf", "npc", "wolf1", Vector2(1050, 1250)]]:
		var t := Model.token(str(spec[0]))
		t["kind"] = spec[1]
		t["id"] = spec[2]
		t["pos"] = Store.arr(spec[3])
		t["hp_max"] = 7
		t["hp"] = 7
		doc["tokens"].append(t)
	return doc


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("W10 %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "W10 %s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _start(title: String, doc: Dictionary = {}) -> Dictionary:
	var sc := _scene(title, doc if not doc.is_empty() else _doc(title))
	Play.start_scene(sc)
	await frames(3)
	return sc


func _map_hash(map_id: String) -> String:
	var p := Library.doc_path(map_id)
	return FileAccess.get_sha256(p) if FileAccess.file_exists(p) else "missing"


func _play_view() -> Control:
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	add_child(pv)
	await frames(3)
	return pv


## The live MapView is parked in Play's holder first (as the main shell does before it rebuilds the play view).
func _free_pv(pv: Control) -> void:
	Play.claim_view(null)
	pv.queue_free()
	await frames(2)


func _editor(title: String) -> MapEditorView:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	_n += 1
	ed.create_map("%s %d" % [title, _n], 30, 20, 100.0)
	await frames(2)
	ed.view.set_zoom(1.0)
	return ed


func _steps(ed: MapEditorView) -> int:
	return ed.hist.ur.get_history_count()


func _tools() -> PlayTools:
	var host := Control.new()
	add_child(host)
	var tools := PlayTools.new()
	host.add_child(tools)
	tools.setup(Play.get_view(), host)
	tools.set_tool("select")
	return tools


func _free_tools(tools: PlayTools) -> void:
	tools.cancel()
	tools.get_parent().queue_free()
	await frames(1)


func _mb(pressed: bool, mods: Dictionary = {}, screen := Vector2(100, 100)) -> InputEventMouseButton:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = pressed
	mb.alt_pressed = bool(mods.get("alt", false))
	mb.meta_pressed = bool(mods.get("cmd", false))
	mb.double_click = bool(mods.get("double", false))
	mb.position = screen
	return mb


func _mm(screen_x: float, alt: bool = false) -> InputEventMouseMotion:
	var mm := InputEventMouseMotion.new()
	mm.alt_pressed = alt
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm.position = Vector2(screen_x, 100)
	return mm


## Every node of a script class (find_children cannot filter by class_name).
func _nodes(check: Callable) -> Array:
	var out: Array = []
	for n in get_tree().root.find_children("*", "", true, false):
		if check.call(n):
			out.append(n)
	return out


## Press OK as the GM would: the dialog hides first, then emits confirmed (a follow-up dialog can be exclusive).
func _ok(d: AcceptDialog) -> void:
	d.hide()
	d.confirmed.emit()


func _dialog_of(c: Node) -> AcceptDialog:
	var p := c.get_parent()
	while p != null and not (p is AcceptDialog):
		p = p.get_parent()
	return p as AcceptDialog


## The newest open ConfirmationDialog whose text contains `part`.
func _confirm_with(part: String) -> ConfirmationDialog:
	var found: ConfirmationDialog = null
	for n in _nodes(func(x: Node) -> bool: return x is ConfirmationDialog and not x.is_queued_for_deletion()):
		if (n as ConfirmationDialog).dialog_text.contains(part):
			found = n
	return found


func _by_name(list: Array, name: String) -> Dictionary:
	for d: Dictionary in list:
		if str(Library.get_item(str(d.get("asset_id", ""))).get("name", "")) == name:
			return d
	return {}

# ================================================================ A folder → preview → placed

func _a_folder_preview() -> void:
	var fold := _dir.path_join("Drop A")
	var ogre := _png(fold.path_join("Ogre 2x2.png"), 400, 400, Color.OLIVE)
	var crate := _png(fold.path_join("Crate 140dpi.png"), 280, 280, Color.PERU)
	var lamp := _png(fold.path_join("Lamp.png"), 256, 256, Color.GOLD)
	var skip := _png(fold.path_join("Skip me.png"), 128, 128, Color.GRAY)
	var sc := await _start("FolderDrop")
	var h0 := _map_hash(str(sc["map_id"]))
	var pv: Control = await _play_view()
	var n0 := Play.items.list.size()
	ok(pv.call("handle_files_dropped", PackedStringArray([fold])), "A: the Play view takes the Finder folder")
	var box := {"p": []}   # a lambda cannot reassign a captured local (ARCHITECTURE §6)
	await until(func() -> bool:
		box["p"] = _nodes(func(x: Node) -> bool: return x is LibImportPanel)
		return not (box["p"] as Array).is_empty())
	var panels: Array = box["p"]
	ok(panels.size() == 1, "A: a FOLDER opens the import preview (D7) (%d)" % panels.size())
	if panels.size() != 1:
		await _free_pv(pv)
		return
	var p: LibImportPanel = panels[0]
	ok(p.place and p.view_key == "play", "A: the preview places on the Play map")
	await until(func() -> bool: return p.scan_done() and p.row_info(ogre).get("has_thumb", false) and p.row_info(lamp).get("has_thumb", false))
	await frames(3)
	ok(bool(p.row_info(ogre).get("has_thumb", false)), "A: thumbnails decoded (worker)")
	p.set_frame(ogre, "mount")
	ok(str(p.row_info(ogre)["size"]).contains("2 × 2"), "A: \"Ogre 2x2\" on Mounts = a 2 × 2 footprint (D6) (%s)" % p.row_info(ogre)["size"])
	p.set_frame(ogre, "map")
	ok(str(p.row_info(ogre)["size"]).contains("Map grid") or str(p.row_info(ogre)["size"]).contains(I18n.t("Map grid %d × %d · from the file name").get_slice("%", 0)), "A: the same name on the Map layer = the map grid (D6) (%s)" % p.row_info(ogre)["size"])
	p.set_frame(ogre, "mount")
	ok(str(p.row_info(crate)["size"]).contains("2 × 2"), "A: \"140dpi\" on a 280 px picture = 2 × 2 cells (%s)" % p.row_info(crate)["size"])
	p.set_included(skip, false)
	UI.option_select(p.get("_lock"), "on")   # shared default: every picture locked
	var dlg := _dialog_of(p)
	ok(dlg != null, "A: the preview is a dialog")
	var u0: int = Play.items._undo.size()
	_ok(dlg)
	await until(func() -> bool: return int(pv.call("pending_imports")) == 0 and Play.items.list.size() >= n0 + 3)
	await frames(2)
	var placed: Array = Play.items.list.slice(n0)
	ok(placed.size() == 3, "A: three ticked pictures placed, the unticked one not (%d)" % placed.size())
	var po := _by_name(placed, "Ogre 2x2")
	var pc := _by_name(placed, "Crate 140dpi")
	var pl := _by_name(placed, "Lamp")
	ok(not po.is_empty() and str(po.get("frame")) == "mount", "A: the ogre on its per-file layer Mounts")
	ok(not pc.is_empty() and str(pc.get("frame")) == "prop" and not pl.is_empty(), "A: crate + lamp on their detected layer Props")
	ok(not po.is_empty() and near(Play.items.natural_cells(str(po["asset_id"])), Vector2(2, 2), 0.01), "A: the ogre is 2 × 2 cells on the map (file name)")
	ok(not pc.is_empty() and near(Play.items.natural_cells(str(pc["asset_id"])), Vector2(2, 2), 0.01), "A: the crate is 2 × 2 cells (140 dpi)")
	ok(placed.all(func(d: Dictionary) -> bool: return bool(d.get("locked", false))), "A: the shared default (locked) reached every placed copy")
	var oi := Library.get_item(str(po.get("asset_id", "")))
	ok(str(LibDefaults.raw(oi).get("frame", "")) == "mount" and str(oi.get("category", "")) != "mount", "A: default layer stored as defaults.frame, the library category untouched (D18) (%s)" % str(oi.get("category")))
	ok(Library.query({"text": "Skip me"}).is_empty(), "A: the unticked file was not imported")
	ok(Play.items._undo.size() == u0 + 1, "A: the whole import = ONE undo step (%d)" % (Play.items._undo.size() - u0))
	Play.items.undo()
	ok(Play.items.list.size() == n0, "A: one undo removes all three")
	ok(Library.has_item(str(po.get("asset_id", ""))), "A: undo never deletes the library asset")
	Play.items.redo()
	ok(_map_hash(str(sc["map_id"])) == h0, "A: the map file is not written by drops in Play")
	await _free_pv(pv)

# ================================================================ B wheel → token / picture, ⇧, editor

func _b_wheel() -> void:
	await _start("Wheel")
	var pv: Control = await _play_view()
	App.set_setting(LibDrop.frame_setting("play"), "note")
	var troll := _png(_dir.path_join("Drop B").path_join("Troll 3x3.png"), 600, 600, Color.DARK_GREEN)
	var t0 := Play.tokens().size()
	ok(pv.call("handle_files_dropped", PackedStringArray([troll])), "B: the Play view takes one Finder picture")
	await until(func() -> bool: return LayerWheel.current() != null)
	var w := LayerWheel.current()
	ok(w != null, "B: ONE file opens the layer wheel (D5)")
	if w == null:
		await _free_pv(pv)
		return
	ok(w.focused_id() == "note", "B: the remembered layer is preselected (%s)" % w.focused_id())
	ok(w.entries.size() == 6 and str(w.entries[0]["id"]) == "map" and str(w.entries[5]["id"]) == "note", "B: six layers back to front")
	w.choose("character")
	ok(LayerWheel.current() == w and w.entries.size() == 2, "B: Characters + an image morphs into Token / Picture (D1)")
	w.choose("token")
	await until(func() -> bool: return int(pv.call("pending_imports")) == 0 and Play.tokens().size() > t0)
	var tk: Dictionary = Play.tokens()[Play.tokens().size() - 1] if Play.tokens().size() > t0 else {}
	ok(not tk.is_empty() and bool(tk.get("scene_item", false)), "B: a real token from the dropped picture")
	ok(is_equal_approx(Store.f(tk.get("size", 0.0)), 3.0), "B: \"Troll 3x3\" on Characters = a 3-cell token (%s)" % str(tk.get("size")))
	ok(LibDrop.remembered_frame("play") == "character" and LibDrop.remembered_char("play") == "token", "B: layer + token choice remembered")
	# ⇧: no wheel, the remembered layer and choice
	var face := _import("B face", 256, 256, Color.PINK)
	var t1 := Play.tokens().size()
	var w2: Variant = pv.call("ask_drop_layer", [str(face["id"])], Vector2(1450, 450), Vector2(500, 300), true)
	ok(w2 == null and LayerWheel.current() == null, "B: ⇧ skips the wheel")
	ok(Play.tokens().size() == t1 + 1, "B: ⇧ placed a token on the remembered Characters layer")
	await _free_pv(pv)
	# editor: one file → wheel → Props
	var ed: MapEditorView = await _editor("Wheel ed")
	App.set_setting(LibDrop.frame_setting("editor"), "prop")
	var barrel := _png(_dir.path_join("Drop B").path_join("Barrel 1x1.png"), 300, 300, Color.SADDLE_BROWN)
	var o0 := ed.arr("object").size()
	ok(ed.handle_files_dropped(PackedStringArray([barrel])), "B: the editor takes one Finder picture")
	await until(func() -> bool: return LayerWheel.current() != null)
	var we := LayerWheel.current()
	ok(we != null and we.focused_id() == "prop", "B: editor wheel with its own remembered layer")
	if we != null:
		we.choose("prop")
	await until(func() -> bool: return ed.pending_imports() == 0 and ed.arr("object").size() > o0)
	var bo: Dictionary = ed.arr("object")[ed.arr("object").size() - 1] if ed.arr("object").size() > o0 else {}
	ok(not bo.is_empty() and ed.assets.frame_of("object", bo) == "prop", "B: the editor placed a Props object")
	var bi := Library.get_item(str(bo.get("asset_id", "")))
	ok(not bi.is_empty() and is_equal_approx(LibDefaults.ppc_for(bi), 300.0), "B: \"Barrel 1x1\" = one cell of 300 px (%s)" % LibDefaults.ppc_for(bi))
	ed.queue_free()
	await frames(2)

# ================================================================ C edit defaults → update copies

func _c_edit_defaults() -> void:
	var asset := _import("C statue", 256, 256, Color.LIGHT_SLATE_GRAY)
	var aid := str(asset["id"])
	var doc := _doc("Defaults")
	var mo := Model.map_object(aid)
	mo["id"] = "c_map_obj"
	mo["pos"] = [1850, 250]
	doc["objects"].append(mo)
	var sc := await _start("Defaults", doc)
	var h0 := _map_hash(str(sc["map_id"]))
	var a := Play.items.place(aid, Vector2(650, 650), "prop")
	var b := Play.items.place(aid, Vector2(1050, 650), "prop")
	ok(not bool(Play.items.find(str(a["id"])).get("gm_only", false)), "C: control: copies start visible")
	PlayOutlinerSource.edit_defaults(self, [aid])
	await frames(2)
	var panels := _nodes(func(x: Node) -> bool: return x is LibDefaultsPanel)
	ok(panels.size() == 1, "C: the edit-defaults dialog opens")
	if panels.size() != 1:
		return
	var p: LibDefaultsPanel = panels[0]
	p.set_field("visible", false)
	p.set_field("rotation", 90)
	_ok(_dialog_of(p))
	await frames(2)
	var ask := _confirm_with(I18n.t("Also update the %d copies in this scene?") % 2)
	ok(ask != null, "C: it asks to update the 2 copies in this scene (D3)")
	ok(not LibDefaults.raw(Library.get_item(aid)).get("visible", true), "C: the defaults are saved on the library asset")
	ok(not bool(Play.items.find(str(a["id"])).get("gm_only", false)), "C: nothing changes before the answer")
	var u0: int = Play.items._undo.size()
	if ask != null:
		_ok(ask)
	await frames(1)
	for e: Dictionary in [a, b]:
		var d := Play.items.find(str(e["id"]))
		ok(bool(d.get("gm_only", false)) and is_equal_approx(Store.f(d.get("rotation")), 90.0), "C: copy updated (hidden, 90°) (%s)" % str(d.get("rotation")))
	ok(Play.items._undo.size() == u0 + 1, "C: one undo step")
	ok(not bool(Play.get_view().find_item("object", "c_map_obj").get("gm_only", false)), "C: the map-file copy is not touched in Play")
	ok(_map_hash(str(sc["map_id"])) == h0, "C: the map file stays unchanged")
	Play.items.undo()
	ok(not bool(Play.items.find(str(a["id"])).get("gm_only", false)) and is_equal_approx(Store.f(Play.items.find(str(b["id"])).get("rotation")), 0.0), "C: one undo restores both copies")
	# new copies get the new defaults anyway
	var c := Play.items.place(aid, Vector2(1450, 650), "prop")
	ok(bool(Play.items.find(str(c["id"])).get("gm_only", false)), "C: a NEW copy gets the saved defaults")
	# D3 live size: an explicit 2 × 2 size resizes every copy at once
	LibDefaults.save(aid, {"scale_mode": "cols", "cols": 2})
	await frames(1)
	ok(near(Play.items.natural_cells(aid), Vector2(2, 2), 0.01), "C: size stays LIVE: all copies are 2 cells wide now (%s)" % Play.items.natural_cells(aid))
	Play.stop()
	await frames(2)
	# editor: the same dialog, scope "map"
	var ed: MapEditorView = await _editor("Defaults ed")
	var list: Array = ed.assets.place([aid, aid], Vector2(650, 650), "prop")
	ok(list.size() == 2, "C: two copies in the editor")
	ed.assets.edit_defaults([aid])
	await frames(2)
	var panels2 := _nodes(func(x: Node) -> bool: return x is LibDefaultsPanel and not x.is_queued_for_deletion())
	if panels2.is_empty():
		ok(false, "C: editor dialog")
		ed.queue_free()
		return
	var p2: LibDefaultsPanel = panels2[panels2.size() - 1]
	p2.set_field("locked", true)
	_ok(_dialog_of(p2))
	await frames(2)
	var ask2 := _confirm_with(I18n.t("Also update the %d copies on this map?") % 2)
	ok(ask2 != null, "C: the editor asks for the copies on this map")
	var s0 := _steps(ed)
	if ask2 != null:
		_ok(ask2)
	await frames(1)
	ok(list.all(func(e: Dictionary) -> bool: return bool(ed.find(str(e["kind"]), str(e["id"])).get("locked", false))), "C: editor copies locked")
	ok(_steps(ed) == s0 + 1, "C: editor: one undo step")
	ed.undo()
	ok(not bool(ed.find(str(list[0]["kind"]), str(list[0]["id"])).get("locked", false)), "C: editor undo")
	LibDefaults.save(aid, {"visible": true, "rotation": 0, "locked": false})
	ed.queue_free()
	await frames(2)

# ================================================================ D map-file object overrides in Play

func _d_map_overrides() -> void:
	var crate := _import("D crate", 256, 256, Color.PERU)
	var ogre := _import("D Ogre_2x2", 400, 400, Color.OLIVE_DRAB)
	var doc := _doc("Overrides")
	var mo := Model.map_object(str(crate["id"]))
	mo["id"] = "d_mo"
	mo["pos"] = [650, 650]
	mo["locked"] = true
	doc["objects"].append(mo)
	var sc := await _start("Overrides", doc)
	var map_id := str(sc["map_id"])
	var h0 := _map_hash(map_id)
	var v := Play.get_view()
	ok(Play.items.is_item_locked("object", "d_mo"), "D: the map object is locked in the map file")
	ok(Play.items.set_map_override("object", "d_mo", {"locked": false}) and not Play.items.is_item_locked("object", "d_mo"), "D: unlocked for this scene")
	ok(Play.items.map_to_layer("object", "d_mo", "mount") and v.get_item_node("object", "d_mo").get_parent() == v.frame_node("mount"), "D: moved to Mounts for this scene")
	ok(Play.items.replace_asset("object", "d_mo", str(ogre["id"]), LibReplace.FOOTPRINT), "D: picture replaced (footprint kept, D16)")
	ok(absf(Store.f(v.find_item("object", "d_mo").get("scale")) - 0.5) < 0.01, "D: the 2 × 2 picture at ×0.5 keeps the 1-cell footprint")
	# wave 11 (fitplay, M3): "Align map …" (PlayFit) replaced the two-crossings gesture — its Two crossings quick fit in
	# the SIZE step, committed as this scene's override (one undo step, the map file untouched)
	var host := Control.new()
	add_child(host)
	var pt := PlayTools.new()
	add_child(pt)
	pt.setup(v, host)
	var sc0 := Store.f(v.find_item("object", "d_mo").get("scale"))
	var c0 := Store.v2(v.find_item("object", "d_mo").get("pos"))
	ok(pt.begin_align("object", "d_mo") and pt.fit_running(), "D: Align map … runs on the map object")
	var fs := pt.fit.session
	fs.next()
	fs.set_two_mode(true)
	fs.press(c0 + Vector2(-25, -25))
	fs.release(c0 + Vector2(-25, -25))
	fs.press(c0)
	pt.fit.done()
	ok(not pt.fit_running() and absf(Store.f(v.find_item("object", "d_mo").get("scale")) - sc0 * 4.0) < 0.01 and Play.items.map_override("d_mo").has("scale"), "D: aligned to the grid (this scene's override)")
	pt.queue_free()
	host.queue_free()
	Play.items.set_map_override("object", "d_mo", {"gm_only": true})
	var node := v.get_item_node("object", "d_mo")
	ok(node != null and node.visibility_layer == 2, "D: hidden for this scene = GM-only node")
	ok(node != null and absf(node.modulate.a - MapView.GM_HIDDEN_ALPHA) < 0.01, "D: …and semi-transparent for the GM (D12)")
	ok(_map_hash(map_id) == h0, "D: the map file was never written (D2)")
	Play.save_now()
	Play.stop()
	await frames(2)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	var d2 := Play.get_view().find_item("object", "d_mo")
	ok(str(d2.get("asset_id")) == str(ogre["id"]) and str(d2.get("frame")) == "mount" and bool(d2.get("gm_only")) and not bool(d2.get("locked")), "D: all overrides back after a restart")
	var lib := Library.load_doc(map_id)
	var raw: Dictionary = {}
	for o: Variant in lib.get("objects", []):
		if o is Dictionary and str((o as Dictionary).get("id", "")) == "d_mo":
			raw = o
	ok(str(raw.get("asset_id", "")) == str(crate["id"]) and bool(raw.get("locked", false)) and not bool(raw.get("gm_only", false)), "D: the map file still holds the map's own version")
	ok(_map_hash(map_id) == h0, "D: map file hash unchanged after restart")
	Play.stop()
	await frames(2)

# ================================================================ E flip by handle + flip constraint

func _e_flip_cascade() -> void:
	var crate := _import("E crate", 256, 256, Color.BURLYWOOD)
	var torch := _import("E torch", 128, 128, Color.YELLOW)
	await _start("Flip")
	var items := Play.items
	var c := items.place(str(crate["id"]), Vector2(650, 650), "prop")
	var t := items.place(str(torch["id"]), Vector2(700, 650), "attachment")
	var cid := str(c["id"])
	var tid := str(t["id"])
	await frames(1)
	var cp := Store.v2(items.find(cid).get("pos"))
	var tp := Store.v2(items.find(tid).get("pos"))
	ok(items.attach("runtime", tid, "runtime", cid), "E: torch attached")
	ok(MapAttach.inherits(items.find(tid), "flip"), "E: a NEW attach link inherits flip (D13)")
	var it := PlayItemTools.new(Play.get_view())
	items.select([cid])
	var h := it.handles()
	var corner: Vector2 = (h["corners"] as PackedVector2Array)[2]
	var u0: int = items._undo.size()
	ok(it.press_handle(corner), "E: corner handle pressed")
	var mirror := Vector2(2.0 * cp.x - corner.x, corner.y)
	it.motion(mirror, false, true)
	it.release(mirror)
	ok(bool(items.find(cid).get("flip_h", false)) and absf(Store.f(items.find(cid).get("scale")) - 1.0) < 0.02, "E: dragged past the centre = flipped, size kept (D4)")
	ok(bool(items.find(tid).get("flip_h", false)), "E: the torch flipped with its parent")
	var tp2 := Store.v2(items.find(tid).get("pos"))
	ok(near(tp2, Vector2(2.0 * cp.x - tp.x, tp.y), 2.0), "E: the torch's offset mirrored (%s → %s)" % [tp, tp2])
	ok(items._undo.size() == u0 + 1, "E: one undo step")
	items.undo()
	ok(not bool(items.find(cid).get("flip_h", false)) and not bool(items.find(tid).get("flip_h", false)) and near(Store.v2(items.find(tid).get("pos")), tp, 2.0), "E: undo restores parent and torch")
	# editor: the same through the select tool
	var ed: MapEditorView = await _editor("Flip ed")
	var list: Array = ed.assets.place([str(crate["id"])], Vector2(650, 650), "prop")
	var oid := str(list[0]["id"])
	var tl: Array = ed.assets.place([str(torch["id"])], Vector2(1650, 1650), "attachment")
	var toid := str(tl[0]["id"])
	ed.find("object", toid)["pos"] = [700.0, 650.0]
	ok(ed._layers.attach_items([{"kind": "object", "id": toid}], "object", oid) == 1, "E: editor torch attached")
	ed.view.flush_updates()
	ed.set_tool("select")
	var ts: EdTool = ed.tool
	ed.select([{"kind": "object", "id": oid}])
	var f: Dictionary = ts.call("frame")
	var oc := Store.v2(ed.find("object", oid)["pos"])
	var ec: Vector2 = (f["corners"] as PackedVector2Array)[2]
	ok(bool(ts.call("begin_transform", "scale", ec)), "E: editor scale gesture")
	var sf: Dictionary = ts.call("scale_of", Vector2(2.0 * oc.x - ec.x, ec.y))
	ts.call("apply_transform", float(sf["f"]), sf["flip"])
	ts.call("end_transform")
	ok(bool(ed.find("object", oid).get("flip_h")) and bool(ed.find("object", toid).get("flip_h")), "E: editor: crate and torch flipped")
	ed.undo()
	ok(not bool(ed.find("object", oid).get("flip_h")) and not bool(ed.find("object", toid).get("flip_h")), "E: editor: one undo")
	ed.queue_free()
	await frames(1)

# ================================================================ F + G locked / hidden by the asset's defaults

func _f_g_locked_hidden() -> void:
	var stone := _import("F stone", 256, 256, Color.DIM_GRAY)
	var ghost := _import("G ghost", 256, 256, Color.LAVENDER)
	LibDefaults.save(str(stone["id"]), {"locked": true})
	LibDefaults.save(str(ghost["id"]), {"visible": false})
	await _start("Locked")
	var items := Play.items
	var v := Play.get_view()
	var s := items.place(str(stone["id"]), Vector2(650, 650), "prop")
	var sid := str(s["id"])
	var g := items.place(str(ghost["id"]), Vector2(1050, 650), "prop")
	await frames(1)
	ok(bool(items.find(sid).get("locked", false)), "F: placed locked (asset default copied, D3)")
	var at := Store.v2(items.find(sid).get("pos"))
	var tools := _tools()
	items.clear_selection()
	tools._on_map_input(_mb(true), at)
	tools._on_map_input(_mm(200), at + Vector2(200, 0))
	tools._on_map_input(_mm(300), at + Vector2(300, 0))
	tools._on_map_input(_mb(false, {}, Vector2(300, 100)), at + Vector2(300, 0))
	ok(near(Store.v2(items.find(sid).get("pos")), at), "F: a drag does not move the locked item (D9: and does not pan)")
	ok(not items.is_selected(sid), "F: a plain click does not select it")
	tools._on_map_input(_mb(true, {"double": true}), at)
	tools._on_map_input(_mb(false), at)
	ok(items.is_selected(sid), "F: double-click selects the locked item (D10)")
	items.clear_selection()
	tools._on_map_input(_mb(true, {"cmd": true}), at)
	tools._on_map_input(_mb(false), at)
	ok(items.is_selected(sid), "F: ⌘click selects the locked item (D10)")
	items.set_locked(sid, false)
	ok(not bool(items.find(sid).get("locked", false)), "F: …and it can be unlocked")
	await _free_tools(tools)
	# G: hidden by default
	var gid := str(g["id"])
	ok(bool(items.find(gid).get("gm_only", false)), "G: placed hidden (asset default visible = false)")
	var gn := v.get_item_node("runtime", gid)
	ok(gn != null and gn.visibility_layer == 2 and absf(gn.modulate.a - MapView.GM_HIDDEN_ALPHA) < 0.01, "G: GM-only node at half opacity (D12) (%s)" % (str(gn.modulate.a) if gn != null else "-"))
	# editor: locked + hidden by default, double-click / ⌘click
	var ed: MapEditorView = await _editor("Locked ed")
	var l1: Array = ed.assets.place([str(stone["id"])], Vector2(650, 650), "prop")
	var l2: Array = ed.assets.place([str(ghost["id"])], Vector2(1050, 650), "prop")
	ed.view.flush_updates()
	var eid := str(l1[0]["id"])
	ok(bool(ed.find("object", eid).get("locked", false)), "F: editor copy locked by default")
	ed.set_tool("select")
	var t: EdTool = ed.tool
	var ep := Store.v2(ed.find("object", eid)["pos"])
	ed.clear_selection()
	t.on_press(ep, {})
	t.on_move(ep + Vector2(200, 0), {})
	t.on_release(ep + Vector2(200, 0), {})
	ok(near(Store.v2(ed.find("object", eid)["pos"]), ep) and not ed.is_selected("object", eid), "F: editor: a plain drag neither moves nor selects it")
	t.on_press(ep, {"double": true})
	t.on_release(ep, {"double": true})
	ok(ed.is_selected("object", eid), "F: editor: double-click selects it")
	ed.clear_selection()
	t.on_press(ep, {"cmd": true})
	t.on_release(ep, {"cmd": true})
	ok(ed.is_selected("object", eid) and near(Store.v2(ed.find("object", eid)["pos"]), ep), "F: editor: ⌘click selects it, it stays put")
	var gid2 := str(l2[0]["id"])
	ok(bool(ed.find("object", gid2).get("gm_only", false)), "G: editor copy hidden by default")
	var en := ed.view.get_item_node("object", gid2)
	ok(en != null and en.visibility_layer == 2 and absf(en.modulate.a - MapView.GM_HIDDEN_ALPHA) < 0.01, "G: editor: GM-only + semi-transparent")
	ed.queue_free()
	LibDefaults.save(str(stone["id"]), {"locked": false})
	LibDefaults.save(str(ghost["id"]), {"visible": true})
	await frames(1)

# ================================================================ H ⌥drag duplicates

func _h_alt_drag() -> void:
	var crate := _import("H crate", 256, 256, Color.TAN)
	var torch := _import("H torch", 128, 128, Color.ORANGE)
	await _start("AltDrag")
	var items := Play.items
	var c := items.place(str(crate["id"]), Vector2(650, 650), "prop")
	var t := items.place(str(torch["id"]), Vector2(700, 650), "attachment")
	var cid := str(c["id"])
	items.attach("runtime", str(t["id"]), "runtime", cid)
	await frames(1)
	var p0 := Store.v2(items.find(cid).get("pos"))
	var n0 := items.list.size()
	var u0: int = items._undo.size()
	var pings := {"n": 0}
	var cb := func(_p: Vector2) -> void: pings["n"] += 1
	Play.pinged.connect(cb)
	var tools := _tools()
	items.clear_selection()
	tools._on_map_input(_mb(true, {"alt": true}), p0)
	tools._on_map_input(_mm(220, true), p0 + Vector2(0, 200))
	tools._on_map_input(_mm(300, true), p0 + Vector2(0, 300))
	tools._on_map_input(_mb(false, {}, Vector2(300, 100)), p0 + Vector2(0, 300))
	ok(items.list.size() == n0 + 2, "H: ⌥drag duplicated the crate and its torch (D11 + copy constraint) (%d)" % (items.list.size() - n0))
	ok(near(Store.v2(items.find(cid).get("pos")), p0), "H: the original stays")
	ok(items._undo.size() == u0 + 1, "H: one undo step")
	ok(int(pings["n"]) == 0, "H: ⌥ does not ping any more")
	Play.pinged.disconnect(cb)
	items.undo()
	ok(items.list.size() == n0, "H: one undo removes both copies")
	await _free_tools(tools)
	# editor
	var ed: MapEditorView = await _editor("AltDrag ed")
	var l: Array = ed.assets.place([str(crate["id"])], Vector2(650, 650), "prop")
	var oid := str(l[0]["id"])
	var tl: Array = ed.assets.place([str(torch["id"])], Vector2(1650, 1650), "attachment")
	ed.find("object", str(tl[0]["id"]))["pos"] = [700.0, 650.0]
	ed._layers.attach_items([{"kind": "object", "id": str(tl[0]["id"])}], "object", oid)
	ed.view.flush_updates()
	ed.set_tool("select")
	var tt: EdTool = ed.tool
	var e0 := Store.v2(ed.find("object", oid)["pos"])
	var no := ed.arr("object").size()
	var s0 := _steps(ed)
	ed.clear_selection()
	tt.on_press(e0, {"alt": true})
	tt.on_move(e0 + Vector2(0, 150), {"alt": true})
	tt.on_move(e0 + Vector2(0, 300), {"alt": true})
	tt.on_release(e0 + Vector2(0, 300), {"alt": true})
	ok(ed.arr("object").size() == no + 2 and near(Store.v2(ed.find("object", oid)["pos"]), e0), "H: editor ⌥drag duplicated crate + torch, the original stays")
	ok(_steps(ed) == s0 + 1, "H: editor: one undo step")
	ed.undo()
	ok(ed.arr("object").size() == no, "H: editor undo")
	ed.queue_free()
	await frames(1)

# ================================================================ I clipboard editor → Play

func _i_clipboard() -> void:
	var crate := _import("I crate", 256, 256, Color.SIENNA)
	var torch := _import("I torch", 128, 128, Color.GOLD)
	var horse := _import("I horse 2x1", 512, 256, Color.SADDLE_BROWN)
	var ghost := _import("I ghost", 256, 256, Color.LAVENDER)
	var ed: MapEditorView = await _editor("Clip ed")
	var lc: Array = ed.assets.place([str(crate["id"])], Vector2(650, 650), "prop")
	var lt: Array = ed.assets.place([str(torch["id"])], Vector2(1650, 1650), "attachment")
	var lh: Array = ed.assets.place([str(horse["id"])], Vector2(1050, 650), "mount")
	var lg: Array = ed.assets.place([str(ghost["id"])], Vector2(650, 1050), "prop")
	var rider := Model.token("Rider")
	rider["id"] = "i_rider"
	rider["kind"] = "npc"
	rider["pos"] = [1050.0, 650.0]
	ed.add_items("", [{"kind": "token", "item": rider}], false)
	var cid := str(lc[0]["id"])
	var tid := str(lt[0]["id"])
	ed.find("object", tid)["pos"] = [700.0, 650.0]
	ed._layers.attach_items([{"kind": "object", "id": tid}], "object", cid)
	ed._layers.attach_items([{"kind": "token", "id": "i_rider"}], "object", str(lh[0]["id"]), MapAttach.RIDE)
	ed.find("object", str(lg[0]["id"]))["gm_only"] = true
	ed.select([{"kind": "object", "id": str(lh[0]["id"])}, {"kind": "token", "id": "i_rider"}])
	var sq := ed.links.make_squad(ed.sel)
	ed.select([{"kind": "object", "id": cid}, {"kind": "object", "id": str(lh[0]["id"])}, {"kind": "token", "id": "i_rider"}, {"kind": "object", "id": str(lg[0]["id"])}])
	MapClipboard.clear()
	ed.copy_selection()
	ok(MapClipboard.has_items() and MapClipboard.source() == "editor", "I: the editor copied onto the shared clipboard")
	ed.queue_free()
	await frames(1)
	await _start("Clip play")
	var items := Play.items
	var made := items.paste_at(Vector2(1250, 850))
	var ids := {}
	for e: Dictionary in made:
		var d := items.find(str(e["id"])) if str(e["kind"]) == "runtime" else Play.find_token(str(e["id"]))
		ids[str(Library.get_item(str(d.get("asset_id", ""))).get("name", d.get("name", "")))] = str(e["id"])
	ok(made.size() == 5, "I: crate, torch, horse, rider, ghost pasted (%d: %s)" % [made.size(), str(ids.keys())])
	ok(MapAttach.parent_id(items.find(str(ids.get("I torch", "")))) == str(ids.get("I crate", "-")), "I: the torch hangs on the pasted crate")
	var rt := Play.find_token(str(ids.get("Rider", "")))
	ok(MapAttach.parent_id(rt) == str(ids.get("I horse 2x1", "-")) and str(rt.get("attach_kind", "")) == "ride", "I: the rider rides the pasted horse")
	var psq := str(items.find(str(ids.get("I horse 2x1", ""))).get("squad", ""))
	ok(not psq.is_empty() and str(rt.get("squad", "")) == psq, "I: the squad came along (%s → %s)" % [sq, psq])
	ok(str(items.find(str(ids.get("I horse 2x1", ""))).get("frame", "")) == "mount", "I: the horse is on Mounts")
	var gd := items.find(str(ids.get("I ghost", "")))
	ok(bool(gd.get("gm_only", false)), "I: the hidden object stays hidden in Play (D12)")
	var gn := Play.get_view().get_item_node("runtime", str(ids.get("I ghost", "")))
	ok(gn != null and gn.visibility_layer == 2, "I: …GM-only node")
	ok(bool(rt.get("play_added", false)), "I: the pasted token is undoable (play_added)")
	items.undo()
	ok(Play.find_token(str(ids.get("Rider", ""))).is_empty() and items.find(str(ids.get("I crate", ""))).is_empty(), "I: one undo removes the whole paste")
	Play.stop()
	await frames(2)

# ================================================================ J constraints cascade

func _j_cascade() -> void:
	var crate := _import("J crate", 256, 256, Color.PERU)
	var torch := _import("J torch", 128, 128, Color.YELLOW)
	var horse := _import("J horse", 512, 256, Color.SADDLE_BROWN)
	await _start("Cascade")
	var items := Play.items
	var c := items.place(str(crate["id"]), Vector2(650, 650), "prop")
	var t := items.place(str(torch["id"]), Vector2(700, 650), "attachment")
	var t2 := items.place(str(torch["id"]), Vector2(600, 650), "attachment")
	var h := items.place(str(horse["id"]), Vector2(1450, 650), "mount")
	items.attach("runtime", str(t["id"]), "runtime", str(c["id"]))
	items.attach("runtime", str(t2["id"]), "runtime", str(c["id"]))
	items.set_inherit("runtime", str(t2["id"]), ["position", "rotation", "visible"])   # "delete" switched off
	ok(items.attach("token", "gob1", "runtime", str(h["id"]), true), "J: goblin rides the horse")
	items.delete([str(c["id"])])
	ok(items.find(str(t["id"])).is_empty(), "J: deleting the crate takes the torch along (attach inherits delete)")
	ok(not items.find(str(t2["id"])).is_empty() and not MapAttach.is_attached(items.find(str(t2["id"]))), "J: the torch without \"delete\" stays, detached")
	items.undo()
	ok(MapAttach.parent_id(items.find(str(t["id"]))) == str(c["id"]) and MapAttach.parent_id(items.find(str(t2["id"]))) == str(c["id"]), "J: one undo restores crate + both torches, linked")
	items.delete([str(h["id"])])
	ok(not Play.find_token("gob1").is_empty() and not MapAttach.is_attached(Play.find_token("gob1")), "J: a token is never cascade-deleted, only detached")
	items.undo()
	Play.stop()
	await frames(1)
	# editor
	var ed: MapEditorView = await _editor("Cascade ed")
	var lc: Array = ed.assets.place([str(crate["id"])], Vector2(650, 650), "prop")
	var lt: Array = ed.assets.place([str(torch["id"])], Vector2(1650, 1650), "attachment")
	var oid := str(lc[0]["id"])
	var tid := str(lt[0]["id"])
	ed.find("object", tid)["pos"] = [700.0, 650.0]
	ed._layers.attach_items([{"kind": "object", "id": tid}], "object", oid)
	ed.select([{"kind": "object", "id": oid}])
	ed.delete_selection()
	ok(ed.find("object", tid).is_empty(), "J: editor: the torch goes with the crate")
	ed.undo()
	ok(MapAttach.parent_id(ed.find("object", tid)) == oid, "J: editor: undo restores both, linked")
	ed.queue_free()
	await frames(1)

# ================================================================ K squads with attachments

func _k_squads() -> void:
	var crate := _import("K crate", 256, 256, Color.BURLYWOOD)
	var torch := _import("K torch", 128, 128, Color.YELLOW)
	await _start("Squad")
	var items := Play.items
	var cell := Play.get_view().get_cell_px()
	var c := items.place(str(crate["id"]), Vector2(1250, 450), "prop")
	var t := items.place(str(torch["id"]), Vector2(1300, 450), "attachment")
	var cid := str(c["id"])
	var tid := str(t["id"])
	items.attach("runtime", tid, "runtime", cid)
	var sq := items.make_squad([{"kind": "token", "id": "gob1"}, {"kind": "runtime", "id": cid}, {"kind": "runtime", "id": tid}])
	ok(not sq.is_empty(), "K: squad formed (goblin, crate and its torch)")
	var g0 := Store.v2(Play.find_token("gob1").get("pos"))
	var c0 := Store.v2(items.find(cid).get("pos"))
	var t0 := Store.v2(items.find(tid).get("pos"))
	items.clear_selection()
	Play.set_selected("gob1")
	var u0: int = items._undo.size()
	items.nudge(Vector2i(1, 0))
	ok(near(Store.v2(Play.find_token("gob1").get("pos")), g0 + Vector2(cell, 0)), "K: arrow key: the goblin moves one cell")
	ok(near(Store.v2(items.find(cid).get("pos")), c0 + Vector2(cell, 0)), "K: …the crate follows")
	ok(near(Store.v2(items.find(tid).get("pos")), t0 + Vector2(cell, 0)), "K: …the torch moves exactly once (%s)" % (Store.v2(items.find(tid).get("pos")) - t0))
	ok(items._undo.size() == u0 + 1, "K: one undo step")
	items.undo()
	ok(near(Store.v2(items.find(tid).get("pos")), t0) and near(Store.v2(Play.find_token("gob1").get("pos")), g0), "K: one undo puts the squad back")
	Play.stop()
	await frames(1)
	# editor: a drag of the token moves the squad + the torch once
	var ed: MapEditorView = await _editor("Squad ed")
	var lc: Array = ed.assets.place([str(crate["id"])], Vector2(650, 650), "prop")
	var lt: Array = ed.assets.place([str(torch["id"])], Vector2(1650, 1650), "attachment")
	var oid := str(lc[0]["id"])
	var etid := str(lt[0]["id"])
	ed.find("object", etid)["pos"] = [700.0, 650.0]
	ed._layers.attach_items([{"kind": "object", "id": etid}], "object", oid)
	var orc := Model.token("Orc")
	orc["id"] = "k_orc"
	orc["kind"] = "monster"
	orc["pos"] = [1050.0, 650.0]
	ed.add_items("", [{"kind": "token", "item": orc}], false)
	ed.view.flush_updates()
	ed.select([{"kind": "object", "id": oid}, {"kind": "token", "id": "k_orc"}, {"kind": "object", "id": etid}])
	ok(not ed.links.make_squad(ed.sel).is_empty(), "K: editor squad formed")
	ed.set_tool("select")
	var tt: EdTool = ed.tool
	var o0 := Store.v2(ed.find("token", "k_orc")["pos"])
	var ec0 := Store.v2(ed.find("object", oid)["pos"])
	var et0 := Store.v2(ed.find("object", etid)["pos"])
	ed.clear_selection()
	var s0 := _steps(ed)
	tt.on_press(o0, {})
	tt.on_move(o0 + Vector2(0, 100), {})
	tt.on_move(o0 + Vector2(0, 200), {})
	tt.on_release(o0 + Vector2(0, 200), {})
	ok(near(Store.v2(ed.find("object", oid)["pos"]), ec0 + Vector2(0, 200)), "K: editor: the crate moved with the orc")
	ok(near(Store.v2(ed.find("object", etid)["pos"]), et0 + Vector2(0, 200)), "K: editor: the torch moved exactly once (%s)" % (Store.v2(ed.find("object", etid)["pos"]) - et0))
	ok(_steps(ed) == s0 + 1, "K: editor: one undo step")
	ed.queue_free()
	await frames(1)

# ================================================================ L auto-attach through the wheel

func _l_auto_attach() -> void:
	var horse := _import("L horse 2x2", 512, 512, Color.SADDLE_BROWN)
	var knight := _import("L knight", 256, 256, Color.STEEL_BLUE)
	await _start("Ride")
	var pv: Control = await _play_view()
	var h := Play.items.place(str(horse["id"]), Vector2(1250, 650), "mount")
	var hid := str(h["id"])
	await frames(1)
	var hp := Store.v2(Play.items.find(hid).get("pos"))
	var t0 := Play.tokens().size()
	pv.call("ask_drop_layer", [str(knight["id"])], hp, Vector2(500, 300), false)
	var w := LayerWheel.current()
	ok(w != null, "L: a library drop opens the wheel")
	if w != null:
		w.choose("character")
		w.choose("token")
	await frames(1)
	ok(Play.tokens().size() == t0 + 1, "L: a token was placed")
	var tk: Dictionary = Play.tokens()[Play.tokens().size() - 1]
	ok(MapAttach.parent_id(tk) == hid and str(tk.get("attach_kind", "")) == "ride", "L: dropped onto the mount = rides it (D15)")
	var inh := MapAttach.inherit_of(tk)
	ok(inh.has("position") and inh.has("rotation") and inh.has("visible") and not inh.has("delete") and not inh.has("scale"), "L: ride constraint set (position, rotation, visible) (%s)" % str(inh))
	await _free_pv(pv)
	Play.stop()
	await frames(2)
	# editor: a character PICTURE dropped on a mount object rides it
	var ed: MapEditorView = await _editor("Ride ed")
	var lh: Array = ed.assets.place([str(horse["id"])], Vector2(1050, 650), "mount")
	var eh := str(lh[0]["id"])
	ed.view.flush_updates()
	var ehp := Store.v2(ed.find("object", eh)["pos"])
	var no := ed.arr("object").size()
	ed.ask_drop_layer([str(knight["id"])], ehp, Vector2(500, 300), false)
	var we := LayerWheel.current()
	ok(we != null, "L: editor wheel")
	if we != null:
		we.choose("character")
		we.choose("picture")
	await frames(1)
	ok(ed.arr("object").size() == no + 1, "L: editor placed a character picture")
	var pic: Dictionary = ed.arr("object")[ed.arr("object").size() - 1]
	ok(ed.assets.frame_of("object", pic) == "character", "L: …on Characters")
	ok(MapAttach.parent_id(pic) == eh and str(pic.get("attach_kind", "")) == "ride", "L: editor: the picture rides the horse (D15)")
	ed.queue_free()
	await frames(1)
