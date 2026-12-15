extends Node
## Wave 10 linking-fix regression tests (headless) — one section per review finding (docs/reports/wave10-linking-fix.md):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/linkingfix_test.gd
## (F1)  D12: copies of items on a GM-only sub-layer / a layer hidden for the scene stay hidden from the players
## (F2)  Play squad moves (arrow keys, item drags, token drags) are ONE undo step for every member (redo too)
## (F3)  Play drags that end in ride / attach / detach are ONE undo step (pictures and tokens); a plain token move adds
##       no step and keeps the redo stack
## (F4)  editor arrow keys move squads (one step)
## (F5)  editor "Duplicate group" makes a NEW squad of the copies
## (F6)  editor token tool drags: squads, drop rule (D15), lock by parent, ⌥drag duplicate, Esc
## (F7)  Play ⌥drag of a token: Esc removes the copy (no redo), a release = one undo step
## (F8)  a refused auto-attach (ring / depth) is reported by the plan (both views) and toasted on the drop
## (F9)  the Play outliner's pointer row names the ping tool, not ⌥click
## (F10) ride links: the offset follows the mount's size and mirroring (legacy links unchanged)
## (F11) a pasted 2×2 picture lands on the grid lines (like a duplicate)
## (F12) clipboard pictures are encoded to PNG on a worker
## (F13) Play map-file objects / images can be duplicated (scene pictures, one step)

var failures := 0
var _n := 0
var _toasts: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	App.toast_requested.connect(func(t: String, _k: String) -> void: _toasts.append(t))
	for spec: Array in [["lf-horse", 512, 256, Color.SADDLE_BROWN], ["lf-torch", 128, 128, Color.YELLOW], ["lf-crate", 256, 256, Color.BURLYWOOD],
			["lf-face", 256, 256, Color.PINK]]:
		var img := Image.create(int(spec[1]), int(spec[2]), false, Image.FORMAT_RGBA8)
		img.fill(spec[3])
		MapAssets.register_texture(str(spec[0]), ImageTexture.create_from_image(img))
	await _f1_gm_copies()
	await _f2_squad_undo()
	await _f3_drop_undo()
	await _f4_f5_editor_squads()
	await _f6_token_tool()
	await _f7_token_dup_cancel()
	await _f8_refused()
	_f9_ping_text()
	await _f10_ride_offset()
	await _f11_paste_snap()
	await _f12_png_worker()
	await _f13_duplicate_map_items()
	Play.stop()
	MapClipboard.clear()
	print("linkingfix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _token(name: String, pos: Vector2, kind: String, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["id"] = id
	t["hp_max"] = 7
	t["hp"] = 3
	return t


func _obj(id: String, asset: String, pos: Vector2, frame: String = "", layer: String = "objects") -> Dictionary:
	var o := Model.map_object(asset)
	o["id"] = id
	o["pos"] = Store.arr(pos)
	o["frame"] = frame
	o["layer"] = layer
	return o


func _doc() -> Dictionary:
	var doc := Model.map("Linking fix", 2000, 1200)
	doc["tokens"].append(_token("Aria", Vector2(250, 250), "pc", "pc1"))
	doc["tokens"].append(_token("Goblin", Vector2(650, 650), "monster", "gob1"))
	doc["tokens"].append(_token("Wolf", Vector2(850, 650), "npc", "wolf1"))
	return doc


func _start(title: String, doc: Dictionary = {}) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("LF %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "LF %s %d" % [title, _n], {"doc": doc if not doc.is_empty() else _doc()})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	return sc


func _near(a: Vector2, b: Vector2, eps: float = 0.6) -> bool:
	return a.distance_to(b) <= eps


func _tpos(id: String) -> Vector2:
	return Store.v2(Play.find_token(id).get("pos"))


func _ipos(id: String) -> Vector2:
	return Store.v2(Play.items.find(id).get("pos"))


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


## A left-button press / drag / release through PlayTools (screen positions only matter for the drag threshold).
func _press(tools: PlayTools, at: Vector2, alt: bool = false) -> void:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.alt_pressed = alt
	mb.position = Vector2(100, 100)
	tools._on_map_input(mb, at)


func _drag(tools: PlayTools, at: Vector2, screen_x: float, alt: bool = false) -> void:
	var mm := InputEventMouseMotion.new()
	mm.alt_pressed = alt
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm.position = Vector2(screen_x, 100)
	tools._on_map_input(mm, at)


func _release(tools: PlayTools, at: Vector2) -> void:
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = false
	mb.position = Vector2(300, 100)
	tools._on_map_input(mb, at)


func _editor() -> MapEditorView:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	_n += 1
	ed.create_map("Linking fix %d" % _n, 30, 20, 100.0)
	await frames(2)
	ed.view.set_zoom(1.0)
	return ed


func _add(ed: MapEditorView, kind: String, item: Dictionary) -> Dictionary:
	if kind == "object" and str(item.get("layer", "")) != "gm":
		ed.fix_layer(item, "object")
	ed.add_items("", [{"kind": kind, "item": item}], false)
	ed.view.flush_updates()
	return ed.find(kind, str(item["id"]))


func _steps(ed: MapEditorView) -> int:
	return ed.hist.ur.get_history_count()

# ================================================================ F1 D12 GM-only layers survive copies

func _f1_gm_copies() -> void:
	# pure helpers
	var e := {"kind": "object", "item": {"id": "a"}, "object": {"id": "a"}}
	MapClipboard.mark_gm(e, {"sub": true, "band": false})
	check(bool(e["item"].get("clip_gm", false)) and bool(e["object"].get("clip_gm", false)) and not e["item"].has("clip_band_gm"), "(F1) mark_gm marks item + object")
	var it: Dictionary = e["item"]
	MapClipboard.apply_gm("runtime", it, false, false)
	check(not it.has("gm_only") and not it.has("clip_gm"), "(F1) a copy that keeps its sub-layer is not flagged; marks cleared")
	var it2 := {"clip_gm": true}
	MapClipboard.apply_gm("runtime", it2, true, false)
	check(bool(it2.get("gm_only", false)), "(F1) a copy that lost its GM-only sub-layer is GM-only itself")
	var tk := {"clip_band_gm": true}
	MapClipboard.apply_gm("token", tk, false, true)
	check(bool(tk.get("hidden", false)), "(F1) a token whose scene layer was hidden comes over hidden")
	# Play: copy + paste of a map object on the GM-only sub-layer "gm"
	var doc := _doc()
	doc["objects"].append(_obj("secret", "lf-crate", Vector2(1450, 450), "", "gm"))
	await _start("GMcopy", doc)
	var v := Play.get_view()
	var on := v.get_item_node("object", "secret") as MapObject
	check(on != null and on.layer_gm_only, "(F1) control: the map object's sub-layer is GM-only")
	check(bool(v.layer_gm_parts("object", v.find_item("object", "secret"))["sub"]), "(F1) MapView.layer_gm_parts sees the GM-only sub-layer")
	MapClipboard.clear()
	Play.items.copy_entries([{"kind": "object", "id": "secret"}])
	var made := Play.items.paste_at(Vector2(1050, 850))
	await frames(1)
	check(made.size() == 1, "(F1) pasted")
	if made.size() == 1:
		var rid := str(made[0]["id"])
		var rn := v.get_item_node("runtime", rid) as MapObject
		check(bool(Play.items.find(rid).get("gm_only", false)) and rn != null and rn.visibility_layer != MapView.LAYER_ALL,
			"(F1) the Play copy of a GM-only-layer object is not on the TV (gm_only %s, layer %d)" % [Play.items.find(rid).get("gm_only"), rn.visibility_layer if rn else -1])
		check(not Play.items.find(rid).has("clip_gm"), "(F1) no clipboard marks left on the scene item")
	# Play duplicate of the map object (F13 path) keeps it hidden too
	var dup := Play.items.duplicate_entries([{"kind": "object", "id": "secret"}])
	check(dup.size() == 1 and bool(Play.items.find(str(dup[0]["id"])).get("gm_only", false)), "(F1) a Play duplicate of a GM-only-layer object stays GM-only")
	# a picture on a layer hidden for THIS scene: pasted in the same scene it stays on that hidden layer (not flagged);
	# in the editor (no scene switches) it comes over GM-only
	var crate := Play.items.place("lf-crate", Vector2(450, 950), "prop")
	Play.items.set_frame_players("prop", false)
	MapClipboard.clear()
	Play.items.copy_entries([{"kind": "runtime", "id": str(crate["id"])}])
	var same := Play.items.paste_at(Vector2(650, 950))
	check(same.size() == 1 and not bool(Play.items.find(str(same[0]["id"])).get("gm_only", false)), "(F1) same scene: the copy follows the scene's layer switch (no own flag)")
	var ed: MapEditorView = await _editor()
	var n0 := ed.arr("object").size()
	ed.paste(Vector2(800, 500))
	var pasted: Dictionary = ed.arr("object")[ed.arr("object").size() - 1] if ed.arr("object").size() > n0 else {}
	check(bool(pasted.get("gm_only", false)) and not pasted.has("clip_band_gm"), "(F1) Play copy of a hidden-layer picture pasted in the editor is GM-only")
	Play.items.set_frame_players("prop", true)
	# editor: an object on the editor's "GM only" sub-layer, copied in the editor
	var g := _add(ed, "object", _obj("eg", "lf-crate", Vector2(450, 450), "", "gm"))
	check(str(g.get("layer", "")) == "gm", "(F1) control: editor object on the GM-only sub-layer")
	ed.select([{"kind": "object", "id": "eg"}])
	ed.copy_selection()
	# … pasted in the same editor map: it stays on its sub-layer (no own flag)
	var n1 := ed.arr("object").size()
	ed.paste(Vector2(900, 900))
	var ep: Dictionary = ed.arr("object")[ed.arr("object").size() - 1] if ed.arr("object").size() > n1 else {}
	check(str(ep.get("layer", "")) == "gm" and not bool(ep.get("gm_only", false)) and not ep.has("clip_gm"), "(F1) editor → editor keeps the GM-only sub-layer")
	# … pasted into Play: GM-only scene picture
	var pm := Play.items.paste_at(Vector2(1250, 850))
	await frames(1)
	check(pm.size() == 1 and bool(Play.items.find(str(pm[0]["id"])).get("gm_only", false)), "(F1) editor GM-only sub-layer object pasted into Play is GM-only")
	# … pasted into another editor map without that sub-layer: GM-only by itself
	ed.select([{"kind": "object", "id": "eg"}])
	ed.copy_selection()
	ed.doc["layers"] = (ed.doc["layers"] as Array).filter(func(l: Dictionary) -> bool: return str(l.get("id", "")) != "gm")
	var n2 := ed.arr("object").size()
	ed.paste(Vector2(1200, 300))
	var ep2: Dictionary = ed.arr("object")[ed.arr("object").size() - 1] if ed.arr("object").size() > n2 else {}
	check(str(ep2.get("layer", "")) != "gm" and bool(ep2.get("gm_only", false)), "(F1) a copy that lost its GM-only sub-layer is GM-only (layer %s)" % str(ep2.get("layer", "")))
	ed.queue_free()
	await frames(1)

# ================================================================ F2 squad moves = one undo step

func _f2_squad_undo() -> void:
	await _start("SquadUndo")
	var items := Play.items
	var cell := Play.get_view().get_cell_px()
	var crate := items.place("lf-crate", Vector2(1250, 450), "prop")
	await frames(1)
	var cid := str(crate["id"])
	items.make_squad([{"kind": "runtime", "id": cid}, {"kind": "token", "id": "gob1"}])
	# arrow key on the picture
	var g0 := _tpos("gob1")
	var c0 := _ipos(cid)
	items.select([cid])
	var u0: int = items._undo.size()
	check(items.nudge(Vector2i(1, 0)) == 1, "(F2) arrow key moved the squad picture")
	check(_near(_tpos("gob1"), g0 + Vector2(cell, 0)), "(F2) …and the squad goblin")
	check(items._undo.size() == u0 + 1, "(F2) one undo step")
	items.undo()
	check(_near(_tpos("gob1"), g0) and _near(_ipos(cid), c0), "(F2) undo moves the whole squad back (goblin %s, crate %s)" % [_tpos("gob1"), _ipos(cid)])
	items.redo()
	check(_near(_tpos("gob1"), g0 + Vector2(cell, 0)) and _near(_ipos(cid), c0 + Vector2(cell, 0)), "(F2) redo moves the whole squad again")
	items.undo()
	# arrow key on the token
	items.clear_selection()
	Play.set_selected("gob1")
	u0 = items._undo.size()
	items.nudge(Vector2i(0, 1))
	check(_near(_ipos(cid), c0 + Vector2(0, cell)) and items._undo.size() == u0 + 1, "(F2) arrow key on the squad token: picture follows, one step")
	items.undo()
	check(_near(_tpos("gob1"), g0) and _near(_ipos(cid), c0), "(F2) undo puts the token AND the picture back")
	# item drag
	var it := PlayItemTools.new(Play.get_view())
	u0 = items._undo.size()
	it.press_item(cid, c0)
	it.motion(c0 + Vector2(300, 0), true, false)
	it.motion(c0 + Vector2(400, 0), true, false)
	it.release(c0 + Vector2(400, 0))
	check(_near(_tpos("gob1"), g0 + Vector2(400, 0)), "(F2) a picture drag moves the squad goblin")
	check(items._undo.size() == u0 + 1, "(F2) one undo step for the drag (%d)" % (items._undo.size() - u0))
	items.undo()
	check(_near(_tpos("gob1"), g0) and _near(_ipos(cid), c0), "(F2) one undo: squad back together (goblin %s)" % _tpos("gob1"))
	# token drag (PlayTools)
	var tools := _tools()
	items.clear_selection()
	u0 = items._undo.size()
	_press(tools, g0)
	_drag(tools, g0 + Vector2(150, 0), 200)
	_drag(tools, g0 + Vector2(200, 0), 260)
	_release(tools, g0 + Vector2(200, 0))
	check(_near(_ipos(cid), c0 + Vector2(200, 0)), "(F2) a token drag moves the squad picture (%s)" % _ipos(cid))
	check(items._undo.size() == u0 + 1, "(F2) one undo step for the squad token drag")
	items.undo()
	check(_near(_tpos("gob1"), g0) and _near(_ipos(cid), c0), "(F2) one undo puts the dragged token and the picture back")
	await _free_tools(tools)

# ================================================================ F3 drop rule inside the move's step

func _f3_drop_undo() -> void:
	await _start("RideUndo")
	var items := Play.items
	var it := PlayItemTools.new(Play.get_view())
	var horse := items.place("lf-horse", Vector2(450, 950), "mount")
	var face := items.place("lf-face", Vector2(1450, 950), "character", "picture")
	await frames(1)
	var fid := str(face["id"])
	var hid := str(horse["id"])
	var hp := _ipos(hid)
	var fp := _ipos(fid)
	var u0: int = items._undo.size()
	it.press_item(fid, fp)
	it.motion(fp + (hp - fp) * 0.5, false, false)
	it.motion(hp, true, false)
	it.release(hp)
	check(MapAttach.parent_id(items.find(fid)) == hid, "(F3) the picture rides the horse")
	check(items._undo.size() == u0 + 1, "(F3) drag + ride = ONE undo step (%d)" % (items._undo.size() - u0))
	items.undo()
	check(not MapAttach.is_attached(items.find(fid)) and _near(_ipos(fid), fp), "(F3) one undo: back at the start, not riding (%s)" % _ipos(fid))
	items.redo()
	check(MapAttach.parent_id(items.find(fid)) == hid and _near(_ipos(fid), hp, 60.0), "(F3) redo: rides again")
	# dragged away: detach + move = one step
	u0 = items._undo.size()
	var at := _ipos(fid)
	it.press_item(fid, at)
	it.motion(at + Vector2(600, -500), true, false)
	it.release(at + Vector2(600, -500))
	check(not MapAttach.is_attached(items.find(fid)) and items._undo.size() == u0 + 1, "(F3) drag away + get off = one step")
	items.undo()
	check(MapAttach.parent_id(items.find(fid)) == hid and _near(_ipos(fid), at), "(F3) one undo: on the horse again")
	# a token dragged onto the horse (PlayTools): ride + move = one step
	var tools := _tools()
	var g0 := _tpos("gob1")
	var hp2 := _ipos(hid) - Vector2(1, 1)   # the snapped token centre lands inside the horse
	var redo_before := items.can_redo()
	u0 = items._undo.size()
	_press(tools, g0)
	_drag(tools, g0 + (hp2 - g0) * 0.5, 200)
	_drag(tools, hp2, 260)
	_release(tools, hp2)
	check(MapAttach.parent_id(Play.find_token("gob1")) == hid, "(F3) the goblin token rides the horse")
	check(items._undo.size() == u0 + 1, "(F3) token drag + ride = one undo step")
	items.undo()
	check(not MapAttach.is_attached(Play.find_token("gob1")) and _near(_tpos("gob1"), g0), "(F3) one undo: the goblin is back and on foot (%s)" % _tpos("gob1"))
	# a plain token move: no undo step, the redo stack stays
	check(items.can_redo(), "(F3) control: a redo step exists")
	u0 = items._undo.size()
	var w0 := _tpos("wolf1")
	_press(tools, w0)
	_drag(tools, w0 + Vector2(100, 200), 200)
	_drag(tools, w0 + Vector2(200, 300), 260)
	_release(tools, w0 + Vector2(200, 300))
	check(not _near(_tpos("wolf1"), w0) and items._undo.size() == u0 and items.can_redo(), "(F3) a plain token move adds no step and keeps redo")
	var _r := redo_before
	await _free_tools(tools)

# ================================================================ F4 / F5 editor squads

func _f4_f5_editor_squads() -> void:
	var ed: MapEditorView = await _editor()
	_add(ed, "object", _obj("c1", "lf-crate", Vector2(650, 650)))
	_add(ed, "token", _token("Orc", Vector2(1050, 650), "monster", "o1"))
	await frames(1)
	ed.select([{"kind": "object", "id": "c1"}, {"kind": "token", "id": "o1"}])
	var nm := ed.links.make_squad(ed.sel)
	ed.select([{"kind": "object", "id": "c1"}])
	var o0 := Store.v2(ed.find("token", "o1")["pos"])
	var c0 := Store.v2(ed.find("object", "c1")["pos"])
	var steps := _steps(ed)
	ed.nudge_selection(Vector2.RIGHT, false)
	var dx := Store.v2(ed.find("object", "c1")["pos"]).x - c0.x
	check(dx > 0.5 and _near(Store.v2(ed.find("token", "o1")["pos"]), o0 + Vector2(dx, 0)), "(F4) editor arrow key moves the squad mate (orc %s)" % Store.v2(ed.find("token", "o1")["pos"]))
	check(_steps(ed) == steps + 1, "(F4) one undo step")
	ed.undo()
	check(_near(Store.v2(ed.find("token", "o1")["pos"]), o0) and _near(Store.v2(ed.find("object", "c1")["pos"]), c0), "(F4) undo moves both back")
	# a locked squad member stays
	ed.edit("", [{"kind": "token", "id": "o1"}], func(d: Dictionary) -> void: d["locked"] = true)
	ed.select([{"kind": "object", "id": "c1"}])
	ed.nudge_selection(Vector2.RIGHT, false)
	check(_near(Store.v2(ed.find("token", "o1")["pos"]), o0), "(F4) a locked squad member stays")
	ed.edit("", [{"kind": "token", "id": "o1"}], func(d: Dictionary) -> void: d["locked"] = false)
	ed.undo()
	# F5: duplicate group
	ed.select([{"kind": "object", "id": "c1"}, {"kind": "token", "id": "o1"}])
	ed.group_selection(true)
	var gid := str(ed.find("object", "c1").get("group", ""))
	var copies: Array = ed._layers.duplicate_group(gid)
	check(copies.size() == 2, "(F5) group duplicated")
	check(ed.links.squad_entries(nm).size() == 2, "(F5) the original squad keeps its 2 members (%d)" % ed.links.squad_entries(nm).size())
	var sqs := {}
	for e: Dictionary in copies:
		sqs[str(ed.find(str(e["kind"]), str(e["id"])).get("squad", ""))] = true
	check(sqs.size() == 1 and not sqs.has(nm) and not sqs.has(""), "(F5) the copies form a NEW squad (%s)" % str(sqs.keys()))
	var before := {}
	for e: Dictionary in copies:
		before[str(e["id"])] = Store.v2(ed.find(str(e["kind"]), str(e["id"]))["pos"])
	var oc := Store.v2(ed.find("token", "o1")["pos"])
	ed.select([{"kind": "token", "id": "o1"}])
	ed.begin_move(oc)
	ed.update_move(oc + Vector2(300, 0))
	ed.update_move(oc + Vector2(400, 0))
	ed.end_move(true)
	var moved := 0
	for id: String in before:
		var k := "token" if not ed.find("token", id).is_empty() else "object"
		if Store.v2(ed.find(k, id)["pos"]).distance_to(before[id]) > 1.0:
			moved += 1
	check(moved == 0, "(F5) dragging the original orc leaves the group copies (%d moved)" % moved)
	ed.queue_free()
	await frames(1)

# ================================================================ F6 editor token tool

func _f6_token_tool() -> void:
	var ed: MapEditorView = await _editor()
	_add(ed, "object", _obj("h1", "lf-horse", Vector2(450, 450), "mount"))
	_add(ed, "token", _token("Rider", Vector2(450, 450), "npc", "r1"))
	_add(ed, "token", _token("Mate", Vector2(1250, 450), "npc", "m1"))
	await frames(1)
	ed._layers.attach_items([{"kind": "token", "id": "r1"}], "object", "h1", MapAttach.RIDE)
	ed.select([{"kind": "token", "id": "r1"}, {"kind": "token", "id": "m1"}])
	ed.links.make_squad(ed.sel)
	ed.clear_selection()
	ed.set_tool("token")
	var t: EdTool = ed.tool
	var m0 := Store.v2(ed.find("token", "m1")["pos"])
	var r0 := Store.v2(ed.find("token", "r1")["pos"])
	var steps := _steps(ed)
	t.on_press(r0, {})
	t.on_move(r0 + Vector2(0, 300), {})
	t.on_move(r0 + Vector2(0, 600), {})
	check(str(ed.links.plan.get("action", "")) == "detach" and t.hint().contains(I18n.t("Release: detached from “%s”").get_slice("%", 0)), "(F6) live feedback: would get off (%s)" % str(ed.links.plan))
	t.on_release(r0 + Vector2(0, 600), {})
	ed.view.flush_updates()
	check(not MapAttach.is_attached(ed.find("token", "r1")), "(F6) D15: the rider dragged off the horse got off")
	check(_near(Store.v2(ed.find("token", "m1")["pos"]), m0 + Vector2(0, 600), 1.0), "(F6) D14: the squad mate moved along (%s)" % Store.v2(ed.find("token", "m1")["pos"]))
	check(_steps(ed) == steps + 1, "(F6) one undo step")
	ed.undo()
	check(MapAttach.parent_id(ed.find("token", "r1")) == "h1" and _near(Store.v2(ed.find("token", "m1")["pos"]), m0), "(F6) undo: riding again, mate back")
	# lock by parent (D13): the rider inherits the horse's lock only when "lock" is in its set
	ed.links.toggle_inherit("token", "r1", "lock", true)
	ed.edit("", [{"kind": "object", "id": "h1"}], func(d: Dictionary) -> void: d["locked"] = true)
	ed.clear_selection()
	t.on_press(r0, {})
	t.on_move(r0 + Vector2(0, 300), {})
	t.on_release(r0 + Vector2(0, 300), {})
	check(_near(Store.v2(ed.find("token", "r1")["pos"]), r0), "(F6) a rider locked by its horse does not move")
	ed.edit("", [{"kind": "object", "id": "h1"}], func(d: Dictionary) -> void: d["locked"] = false)
	# ⌥drag duplicates (one step), Esc during a drag rolls back
	ed.links.dissolve(ed.links.squads()[0] if not ed.links.squads().is_empty() else "")
	ed.clear_selection()
	var n0 := ed.arr("token").size()
	steps = _steps(ed)
	t.on_press(m0, {"alt": true})
	t.on_move(m0 + Vector2(0, 150), {"alt": true})
	t.on_move(m0 + Vector2(0, 300), {"alt": true})
	t.on_release(m0 + Vector2(0, 300), {"alt": true})
	check(ed.arr("token").size() == n0 + 1 and _near(Store.v2(ed.find("token", "m1")["pos"]), m0), "(F6) D11 ⌥drag in the token tool duplicates, the original stays")
	check(_steps(ed) == steps + 1, "(F6) …one undo step")
	ed.undo()
	check(ed.arr("token").size() == n0, "(F6) undo removes the copy")
	t.on_press(m0, {})
	t.on_move(m0 + Vector2(200, 0), {})
	check(t.cancel(), "(F6) Esc cancels the drag")
	check(_near(Store.v2(ed.find("token", "m1")["pos"]), m0), "(F6) …the token is back")
	ed.queue_free()
	await frames(1)

# ================================================================ F7 Play ⌥drag of a token

func _f7_token_dup_cancel() -> void:
	await _start("TokDup")
	var tools := _tools()
	var items := Play.items
	var gp := _tpos("gob1")
	var n0 := Play.tokens().size()
	_press(tools, gp, true)
	_drag(tools, gp + Vector2(150, 0), 200, true)
	_drag(tools, gp + Vector2(250, 0), 260, true)
	check(Play.tokens().size() == n0 + 1, "(F7) control: the ⌥drag made a copy")
	tools.cancel()
	await frames(1)
	var stacked := 0
	for t: Dictionary in Play.tokens():
		if _near(Store.v2(t.get("pos")), gp, 1.0):
			stacked += 1
	check(Play.tokens().size() == n0 and stacked == 1 and not items.can_redo(), "(F7) Esc: no copy left, nothing stacked, no redo (%d tokens)" % Play.tokens().size())
	# a released ⌥drag = one undo step
	var u0: int = items._undo.size()
	_press(tools, gp, true)
	_drag(tools, gp + Vector2(150, 0), 200, true)
	_drag(tools, gp + Vector2(300, 0), 260, true)
	_release(tools, gp + Vector2(300, 0))
	check(Play.tokens().size() == n0 + 1 and _near(_tpos("gob1"), gp) and items._undo.size() == u0 + 1, "(F7) ⌥drag release: copy moved, original stays, one step")
	items.undo()
	check(Play.tokens().size() == n0, "(F7) one undo removes the copy")
	# a PC is refused without leaving a step
	u0 = items._undo.size()
	var pp := _tpos("pc1")
	_press(tools, pp, true)
	_drag(tools, pp + Vector2(150, 0), 200, true)
	_release(tools, pp + Vector2(150, 0))
	check(Play.tokens().size() == n0 and items._undo.size() == u0, "(F7) a PC ⌥drag copies nothing and leaves no step")
	await _free_tools(tools)

# ================================================================ F8 refused auto-attach

func _f8_refused() -> void:
	await _start("Cycle")
	var v := Play.get_view()
	var items := Play.items
	# the horse hangs on the goblin and lies under it: putting the goblin down there would close a ring
	var horse := items.place("lf-horse", _tpos("gob1"), "mount")
	await frames(1)
	var hid := str(horse["id"])
	check(items.attach("runtime", hid, "token", "gob1"), "(F8) control: the horse hangs on the goblin")
	var hp := _tpos("gob1")
	var pl := MapLinkDrop.plan(v, "token", Play.find_token("gob1"), hp)
	check(str(pl["action"]) == "refused" and str((pl["refused"] as Dictionary).get("error", "")) == "cycle", "(F8) plan reports the refusal (%s)" % str(pl))
	check(not MapLinkDrop.plan_text(pl).is_empty() and MapLinkDrop.text_color(pl) == AppTheme.WARNING, "(F8) feedback text + warning colour")
	# the drop toasts why (PlayTools drag of the goblin onto the horse)
	var tools := _tools()
	var g0 := _tpos("gob1")
	_toasts.clear()
	var u0: int = items._undo.size()
	_press(tools, g0)
	_drag(tools, g0 + Vector2(60, 0), 200)
	_drag(tools, g0 + Vector2(100, 0), 260)
	check(tools.link_plan_text(tools._tok_plan).contains(items._name_of("runtime", hid)) or tools.link_plan_text(tools._tok_plan).contains(MapAssets.item_name("lf-horse")), "(F8) Play drag feedback names the refusing parent (%s)" % tools.link_plan_text(tools._tok_plan))
	_release(tools, g0 + Vector2(100, 0))
	var want := MapAttach.link_error_text("cycle", items._name_of("runtime", hid))
	check(_toasts.has(want), "(F8) Play drop toasts the refusal (%s)" % str(_toasts))
	check(not MapAttach.is_attached(Play.find_token("gob1")), "(F8) the goblin is not linked")
	var _u := u0
	await _free_tools(tools)
	# editor
	var ed: MapEditorView = await _editor()
	_add(ed, "object", _obj("h1", "lf-horse", Vector2(1450, 1250), "mount"))
	_add(ed, "object", _obj("f1", "lf-face", Vector2(1450, 1250), "character"))
	await frames(1)
	ed._layers.attach_items([{"kind": "object", "id": "h1"}], "object", "f1")
	var pl2 := MapLinkDrop.plan(ed.view, "object", ed.find("object", "f1"), Vector2(1450, 1250))
	check(str(pl2["action"]) == "refused", "(F8) editor plan reports the refusal (%s)" % str(pl2))
	ed.set_tool("select")
	var t: EdTool = ed.tool
	var fp := Store.v2(ed.find("object", "f1")["pos"])
	var hp2 := Store.v2(ed.find("object", "h1")["pos"])
	ed.clear_selection()
	_toasts.clear()
	var _h := hp2
	t.on_press(fp, {})
	t.on_move(fp + Vector2(50, 0), {})
	t.on_move(fp + Vector2(100, 0), {})
	check(str(ed.links.plan.get("action", "")) == "refused" and not ed.links.plan_text().is_empty(), "(F8) editor drag feedback shows the refusal (%s)" % str(ed.links.plan))
	t.on_release(fp + Vector2(100, 0), {})
	check(_toasts.any(func(x: String) -> bool: return x.begins_with(MapAttach.link_error_text("cycle", "X").get_slice("„", 0).get_slice("“", 0))), "(F8) editor drop toasts the refusal (%s)" % str(_toasts))
	check(not MapAttach.is_attached(ed.find("object", "f1")), "(F8) the face is not linked")
	ed.queue_free()
	await frames(1)

# ================================================================ F9 ping text

func _f9_ping_text() -> void:
	var src := FileAccess.get_file_as_string("res://play/play_outliner_source.gd")
	check(not src.contains("Pings (Alt+click)"), "(F9) the pointer row no longer says Alt+click")
	check(src.contains("Pings (ping tool P or a long press) – everyone sees them"), "(F9) it names the ping tool")
	var de := FileAccess.get_file_as_string("res://play/i18n_de.gd")
	check(not de.contains("Alt+click or long press = ping") and not de.contains("Pings (Alt+click)"), "(F9) orphaned catalog keys removed")

# ================================================================ F10 ride offset follows the mount

func _f10_ride_offset() -> void:
	# pure: a ride link (kind defaults: no "scale" / "flip") — the offset still scales and mirrors
	var horse := {"id": "h", "pos": [1000, 600], "rotation": 0.0, "scale": 1.0}
	var rider := {"id": "r", "pos": [1050, 650], "rotation": 0.0, "scale": 1.0}
	MapAttach.attach([horse, rider], rider, horse, MapAttach.RIDE)
	check(not MapAttach.inherits(rider, "scale") and not MapAttach.inherits(rider, "flip"), "(F10) control: ride defaults without scale / flip")
	var wp := MapAttach.world_pose(rider, {"pos": Vector2(1000, 600), "rot": 0.0, "scale": 2.0, "fh": true, "fv": false})
	check(_near(wp["pos"], Vector2(1000, 600) + Vector2(-100, 100)), "(F10) offset scaled by 2 and mirrored (%s)" % wp["pos"])
	check(not wp.has("scale") and not wp.has("fh"), "(F10) the rider's own size / mirroring do not follow")
	# legacy link (no attach_ref): unchanged
	var legacy := {"id": "l", "pos": [1050, 650], "attached_to": "h", "attach_kind": "ride", "attach_offset": [50, 50], "attach_rotation": 0.0}
	var wl := MapAttach.world_pose(legacy, {"pos": Vector2(1000, 600), "rot": 0.0, "scale": 2.0, "fh": true})
	check(_near(wl["pos"], Vector2(1050, 650)), "(F10) a legacy link keeps the plain offset (%s)" % wl["pos"])
	# Play: horse picture flipped + doubled
	await _start("RideFlip")
	var items := Play.items
	var h := items.place("lf-horse", Vector2(1000, 600), "mount")
	var f := items.place("lf-face", Vector2(1080, 600), "character", "picture")
	await frames(1)
	var hid := str(h["id"])
	var fid := str(f["id"])
	items.attach("runtime", fid, "runtime", hid, true)
	var off0 := _ipos(fid) - _ipos(hid)
	items.set_poses({hid: {"flip_h": true, "scale": Store.f(items.find(hid).get("scale", 1.0), 1.0) * 2.0}})
	var off1 := _ipos(fid) - _ipos(hid)
	check(_near(off1, Vector2(-off0.x, off0.y) * 2.0, 1.0), "(F10) Play: the rider stays on the saddle (%s -> %s)" % [off0, off1])

# ================================================================ F11 paste snap

func _f11_paste_snap() -> void:
	await _start("Snap", Model.map("Snap", 2000, 1200))
	var v := Play.get_view()
	var cell := v.get_cell_px()
	var crate := Play.items.place("lf-crate", Vector2(1000, 600), "prop")
	var id := str(crate["id"])
	await frames(1)
	Play.items.set_scale(id, Store.f(Play.items.find(id).get("scale", 1.0), 1.0) * 2.0)
	await frames(1)
	var off := func(r: Rect2) -> Vector2: return Vector2(fposmod(r.position.x + 0.01, cell), fposmod(r.position.y + 0.01, cell))
	var b0 := v.item_bounds("runtime", id)
	check(is_equal_approx(roundf(b0.size.x / cell), 2.0), "(F11) control: a 2×2 picture (%s)" % b0)
	MapClipboard.clear()
	Play.items.copy_entries([{"kind": "runtime", "id": id}])
	var made := Play.items.paste_at(Vector2(1230, 760))
	await frames(1)
	var bp := v.item_bounds("runtime", str(made[0]["id"]))
	check(_near(off.call(bp), Vector2(0.01, 0.01), 0.5), "(F11) the pasted 2×2 picture lies on the grid lines (%s)" % bp)

# ================================================================ F12 PNG on a worker

func _f12_png_worker() -> void:
	for f: String in ["res://play/play_view.gd", "res://editor/map_editor_view.gd"]:
		var src := FileAccess.get_file_as_string(f)
		var body := src.get_slice("func paste_image(", 1).get_slice("\nfunc ", 0)
		check(not body.contains("img.save_png(") and body.contains("MapClipboard.save_png_async"), "(F12) %s paste_image encodes on a worker" % f.get_file())
	var img := Image.create(64, 32, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var box := {"path": "", "calls": 0}
	MapClipboard.save_png_async(img, func(p: String) -> void:
		box["path"] = p
		box["calls"] = int(box["calls"]) + 1)
	check(int(box["calls"]) == 0, "(F12) save_png_async returns before the file is written")
	for i in 120:
		if int(box["calls"]) > 0:
			break
		await frames(1)
	check(int(box["calls"]) == 1 and FileAccess.file_exists(str(box["path"])), "(F12) the callback gets the saved file (%s)" % str(box["path"]))
	var back := Image.load_from_file(str(box["path"])) if FileAccess.file_exists(str(box["path"])) else null
	check(back != null and back.get_width() == 64, "(F12) the PNG loads")
	MapTasks.join_all()

# ================================================================ F13 duplicate map items in Play

func _f13_duplicate_map_items() -> void:
	var doc := _doc()
	doc["objects"].append(_obj("mo1", "lf-crate", Vector2(1450, 450)))
	var im := Model.map_image("lf-crate")
	im["id"] = "mi1"
	im["pos"] = [100, 900]
	im["background"] = false
	doc["images"].append(im)
	await _start("DupMap", doc)
	var v := Play.get_view()
	var items := Play.items
	var n0 := items.list.size()
	var u0: int = items._undo.size()
	var made := items.duplicate_entries([{"kind": "object", "id": "mo1"}])
	check(made.size() == 1 and items.list.size() == n0 + 1 and items._undo.size() == u0 + 1, "(F13) a map object duplicates as a scene picture, one step")
	if made.size() == 1:
		var d := items.find(str(made[0]["id"]))
		var bo := v.item_bounds("object", "mo1")
		var bd := v.item_bounds("runtime", str(made[0]["id"]))
		check(str(d.get("frame", "")) == "prop" and _near(bd.position - bo.position, Vector2(v.get_cell_px(), v.get_cell_px()), 1.0),
			"(F13) …on Props, one cell further (%s)" % (bd.position - bo.position))
	check(v.find_item("object", "mo1").size() > 0 and not (Play._lib_doc.get("objects", []) as Array).is_empty(), "(F13) the map object itself stays")
	items.undo()
	check(items.list.size() == n0, "(F13) undo removes it")
	var mi := items.duplicate_entries([{"kind": "image", "id": "mi1"}])
	check(mi.size() == 1 and str(items.find(str(mi[0]["id"])).get("frame", "")) == "map", "(F13) a map image duplicates as a picture on the Maps layer")
	var menu := PlayOutlinerSource.map_item_menu("object", "mo1")
	var dup_row: Array = []
	for r: Variant in menu:
		if r is Array and str((r as Array)[0]) == I18n.t("Duplicate as a scene picture"):
			dup_row = r
	check(not dup_row.is_empty(), "(F13) the map-item menu offers Duplicate")
	if not dup_row.is_empty():
		var n1 := items.list.size()
		(dup_row[2] as Callable).call()
		check(items.list.size() == n1 + 1, "(F13) …and the menu row duplicates")
