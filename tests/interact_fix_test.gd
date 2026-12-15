extends Node
## Wave 10 interact-fix regression tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/interact_fix_test.gd
## F1 Play align bar stays visible when "Align" is started again while an align runs (stale fade-out callback) — wave 11
##    (fitplay, M3): the bar is the "Align map …" step bar (MapFitBar); a new session replaces the running one (which is
##    cancelled: everything back) and its bar stays; Cancel removes the bar
## F2 building tool note teaches ⌥click = single part (D10), EN + DE, no "⌘click a single part" left in editor/
## F3 trace tool: double-click / ⌘click reach a locked trace image (D10), a plain click / ⌥click do not
## F4 Play token Lock / Unlock = one undo step (undo / redo)
## F5 editor token corner handles (select tool + token tool): size in half cells, past the centre = flip, one undo step,
##    ESC cancels, locked tokens get none

var failures := 0
var _n := 0
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	_dir = App.cache_dir("interact_fix_test")
	await _test_align_bar()
	_test_building_note()
	await _test_trace_locked()
	await _test_token_lock_undo()
	await _test_editor_token_handles()
	Play.stop()
	print("interact_fix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _png(name: String, w: int, h: int, col: Color) -> String:
	var p := _dir.path_join(name + ".png")
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(col)
	img.save_png(p)
	return p


func _import(name: String, w: int, h: int, col: Color) -> Dictionary:
	_n += 1
	return Library.import_file(_png(name, w, h, Color(col, 1.0 - _n * 0.001)))


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("IAF %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _wait_ms(ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		await frames(1)


func _play_doc(asset: String) -> Dictionary:
	var doc := Model.map("IAF", 2000, 1200)
	doc["fog"]["enabled"] = false
	var tk := Model.token("Aria")
	tk["id"] = "pc1"
	tk["pos"] = [250, 250]
	doc["tokens"].append(tk)
	for i in 2:
		var o := Model.map_object(asset)
		o["id"] = "mo%d" % (i + 1)
		o["pos"] = [650 + 300 * i, 650]
		doc["objects"].append(o)
	return doc

# ================================================================ F1 align bar

func _test_align_bar() -> void:
	var crate := _import("IAF crate", 128, 128, Color.ORANGE)
	Play.start_scene(_scene("Align", _play_doc(str(crate["id"]))))
	await frames(3)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	add_child(pv)
	await frames(3)
	var tools: PlayTools = pv.get("tools")
	var p1 := Store.v2(Play.get_view().find_item("object", "mo1").get("pos"))
	check(bool(pv.call("start_align", "object", "mo1")), "F1 first align starts")
	await _wait_ms(300)
	var bar1: Control = pv.call("align_bar")
	check(bar1 != null and bar1.visible and bar1.modulate.a > 0.95, "F1 the bar is shown for the first align")
	# move the first one a little: starting another align cancels it (everything back)
	tools.fit.session.press(p1)
	tools.fit.session.motion(p1 + Vector2(20, 0))
	tools.fit.session.release(p1 + Vector2(20, 0))
	# "Align map …" for another item (outliner / popover) while the first align still runs
	check(bool(pv.call("start_align", "object", "mo2")), "F1 second align starts while the first runs")
	await _wait_ms(600)
	check(tools.fit_running() and str(tools.fit.target.get("id", "")) == "mo2", "F1 the second align is active")
	check(near_v(Store.v2(Play.get_view().find_item("object", "mo1").get("pos")), p1), "F1 the first one was cancelled (its picture back)")
	var bar2: Control = pv.call("align_bar")
	check(bar2 != null and bar2.visible and bar2.modulate.a > 0.95, "F1 the bar stays visible for the second align (visible %s, alpha %.2f)" % [bar2.visible if bar2 != null else false, bar2.modulate.a if bar2 != null else 0.0])
	# start → cancel at once → start again: the fade-out of the cancel must not hide the new bar either
	tools.cancel()
	check(bool(pv.call("start_align", "object", "mo1")), "F1 third align right after a cancel")
	await _wait_ms(500)
	var bar3: Control = pv.call("align_bar")
	check(bar3 != null and bar3.visible and bar3.modulate.a > 0.95, "F1 cancel + immediate restart keeps the bar")
	# a real cancel still fades the bar out and removes it
	tools.cancel()
	await _wait_ms(400)
	check(not tools.fit_running() and pv.call("align_bar") == null and not is_instance_valid(bar3), "F1 cancel removes the bar after its fade")
	Play.claim_view(null)
	pv.queue_free()
	Play.stop()
	await frames(2)


func near_v(a: Vector2, b: Vector2) -> bool:
	return a.distance_to(b) < 0.01

# ================================================================ F2 building note

func _test_building_note() -> void:
	var src := FileAccess.get_file_as_string("res://editor/tools/tool_building.gd")
	check(src.contains("one click selects the building, ⌥click a single part."), "F2 building note says ⌥click a single part")
	check(not src.contains("⌘click a single part") and not src.contains("(⌘click in the select tool picks a single part)"), "F2 no ⌘click = single part left in the building tool")
	var de: Dictionary = (load("res://editor/i18n_de.gd") as GDScript).get("DATA")
	var key := "Floor, wall art and vision wall form a group: one click selects the building, ⌥click a single part. Cut doors with the “Door / window” mode."
	check(de.has(key) and str(de[key]).contains("⌥Klick ein einzelnes Teil"), "F2 German note says ⌥Klick ein einzelnes Teil")
	# nowhere in the editor's sources / catalog does ⌘click still mean "single part"
	var bad: Array = []
	for f: String in ["res://editor/i18n_de.gd", "res://editor/tools/tool_select.gd", "res://editor/tools/tool_building.gd", "res://editor/README.md"]:
		var s := FileAccess.get_file_as_string(f)
		for needle: String in ["⌘click a single part", "⌘Klick ein einzelnes Teil", "⌘click selects a single part", "⌘click: one part"]:
			if s.contains(needle):
				bad.append("%s: %s" % [f.get_file(), needle])
	check(bad.is_empty(), "F2 stale ⌘click = single part texts: %s" % str(bad))

# ================================================================ F3 trace tool, locked trace image

func _click(t: EdTool, p: Vector2, m: Dictionary) -> void:
	t.on_press(p, m)
	t.on_release(p, m)


func _test_trace_locked() -> void:
	var pic := _import("IAF trace", 400, 300, Color.CORAL)
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	ed.create_map("Trace map", 30, 20, 100.0)
	await frames(2)
	ed.set_tool("trace")
	var t: EdTool = ed.tool
	var tid := str(t.call("add_trace", str(pic["id"])))
	check(not tid.is_empty(), "F3 trace image added")
	ed.view.flush_updates()
	await frames(2)
	var poly := MapItems.polygon("trace", ed.find("trace", tid), 100.0)
	var c := MapGeo.polygon_bounds(poly).get_center()
	ed.clear_selection()
	_click(t, c, {})
	var pickable := ed.is_selected("trace", tid)
	if not pickable:
		check(App.is_headless(), "F3 trace picking needs the loaded texture (skipped headless)")
	else:
		print("F3: trace picking active, locked checks run")
		ed.set_locked_selection(true)
		check(bool(ed.find("trace", tid).get("locked")), "F3 trace image locked")
		ed.clear_selection()
		_click(t, c, {})
		check(not ed.is_selected("trace", tid), "F3 a plain click does not reach a locked trace image")
		_click(t, c, {"alt": true})
		check(not ed.is_selected("trace", tid), "F3 ⌥click no longer selects locked items (D10)")
		_click(t, c, {"double": true})
		check(ed.is_selected("trace", tid), "F3 double-click selects the locked trace image")
		ed.clear_selection()
		var p0 := Store.v2(ed.find("trace", tid).get("pos"))
		t.on_press(c, {"cmd": true})
		t.on_move(c + Vector2(200, 100), {"cmd": true})
		t.on_release(c + Vector2(200, 100), {"cmd": true})
		check(ed.is_selected("trace", tid), "F3 ⌘click selects the locked trace image")
		check(Store.v2(ed.find("trace", tid).get("pos")) == p0, "F3 …and a drag does not move it")
	check(str(t.call("hint")).contains("⌘click selects a locked one"), "F3 the hint names double-click / ⌘click")
	ed.queue_free()
	await frames(1)

# ================================================================ F4 token lock = undo step

func _test_token_lock_undo() -> void:
	var crate := _import("IAF lock", 128, 128, Color.TAN)
	Play.start_scene(_scene("Lock", _play_doc(str(crate["id"]))))
	await frames(3)
	var n0: int = (Play.items.get("_undo") as Array).size()
	Play.items.set_token_locked("pc1", true)
	check(bool(Play.find_token("pc1").get("locked")), "F4 token locked")
	check((Play.items.get("_undo") as Array).size() == n0 + 1, "F4 lock = one undo step")
	Play.items.set_token_locked("pc1", true)
	check((Play.items.get("_undo") as Array).size() == n0 + 1, "F4 locking a locked token adds no step")
	check(Play.items.undo() and not bool(Play.find_token("pc1").get("locked")), "F4 undo unlocks the token")
	check(Play.items.redo() and bool(Play.find_token("pc1").get("locked")), "F4 redo locks it again")
	Play.items.set_token_locked("pc1", false)
	check(not bool(Play.find_token("pc1").get("locked")) and Play.items.undo() and bool(Play.find_token("pc1").get("locked")), "F4 unlock is undoable too")
	# an old token without the key (not filled) still gets a restorable step
	var t := Play.find_token("pc1")
	t.erase("locked")
	Play.items.set_token_locked("pc1", true)
	check(Play.items.undo() and not bool(Play.find_token("pc1").get("locked", false)), "F4 undo on a token without a 'locked' key")
	Play.stop()
	await frames(2)

# ================================================================ F5 editor token corner handles

func _test_editor_token_handles() -> void:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	ed.create_map("Token map", 30, 20, 100.0)
	await frames(2)
	ed.view.set_zoom(1.0)
	await frames(1)
	var tk := Model.token("Ogre")
	tk["pos"] = [650.0, 650.0]
	ed.add_items("token", [{"kind": "token", "item": tk}], false)
	var id := str(tk["id"])
	ed.view.flush_updates()
	await frames(1)
	for tool_id: String in ["select", "token"]:
		ed.set_tool(tool_id)
		var t: EdTool = ed.tool
		var tag := "F5 (%s)" % tool_id
		ed.select([{"kind": "token", "id": id}])
		var hs: EdTokenSize = t.get("_tsize")
		check(hs != null and not hs.token().is_empty(), "%s the single selected token has corner handles" % tag)
		var cs := hs.corners(ed.find("token", id))
		check(cs.size() == 4 and cs[2] == Vector2(700, 700), "%s corners around the disc (%s)" % [tag, str(cs)])
		# grow ×2 (half-cell snapping): one undo step
		var u0: int = ed.hist.ur.get_current_action()
		t.on_press(cs[2], {})
		check(hs.is_active(), "%s pressing a corner starts the resize" % tag)
		t.on_move(Vector2(752, 748), {})
		var n := ed.view.get_token_node(id)
		check(n != null and n.scale.x > 1.9, "%s live feedback through the node scale (%s)" % [tag, str(n.scale if n != null else null)])
		check(hs.label().contains("2"), "%s drag label shows the size (%s)" % [tag, hs.label()])
		t.on_release(Vector2(752, 748), {})
		check(is_equal_approx(Store.f(ed.find("token", id).get("size")), 2.0), "%s size 2 cells (%s)" % [tag, ed.find("token", id).get("size")])
		check(n == null or n.scale == Vector2.ONE, "%s node scale reset after release" % tag)
		check(Store.v2(ed.find("token", id).get("pos")) == Vector2(650, 650), "%s the token stays in place" % tag)
		check(ed.hist.ur.get_current_action() == u0 + 1, "%s one undo step (%d -> %d)" % [tag, u0, ed.hist.ur.get_current_action()])
		ed.undo()
		check(is_equal_approx(Store.f(ed.find("token", id).get("size")), 1.0), "%s undo restores the size" % tag)
		# past the centre = flip_h, size kept
		ed.select([{"kind": "token", "id": id}])
		cs = hs.corners(ed.find("token", id))
		t.on_press(cs[2], {})
		t.on_move(Vector2(600, 700), {})
		check(hs.label().contains("⇄"), "%s the label shows the flip" % tag)
		check(n == null or n.scale.x > 0.0, "%s the flip preview mirrors only the art, never the name (node scale %s)" % [tag, str(n.scale if n != null else null)])
		t.on_release(Vector2(600, 700), {})
		var d := ed.find("token", id)
		check(bool(d.get("flip_h")) and not bool(d.get("flip_v")) and is_equal_approx(Store.f(d.get("size")), 1.0), "%s past the centre flips (%s)" % [tag, str([d.get("flip_h"), d.get("flip_v"), d.get("size")])])
		ed.undo()
		check(not bool(ed.find("token", id).get("flip_h")), "%s undo of the flip" % tag)
		# ⇧ = free size (0.05 steps)
		ed.select([{"kind": "token", "id": id}])
		t.on_press(cs[2], {})
		t.on_move(Vector2(715, 715), {"shift": true})
		t.on_release(Vector2(715, 715), {"shift": true})
		check(is_equal_approx(Store.f(ed.find("token", id).get("size")), 1.3), "%s ⇧ resizes freely (%s)" % [tag, ed.find("token", id).get("size")])
		ed.undo()
		# ESC cancels without a step
		ed.select([{"kind": "token", "id": id}])
		t.on_press(cs[2], {})
		t.on_move(Vector2(800, 800), {})
		check(t.cancel(), "%s ESC cancels the resize" % tag)
		check(is_equal_approx(Store.f(ed.find("token", id).get("size")), 1.0) and (n == null or n.scale == Vector2.ONE), "%s cancel keeps the size" % tag)
		# a click on the disc still selects / moves (the corner does not take it)
		check(not hs.hit(Vector2(650, 650)), "%s the disc centre is not a handle" % tag)
	# locked token: no handles
	ed.set_tool("select")
	ed.select([{"kind": "token", "id": id}])
	ed.set_locked_selection(true)
	var hs2: EdTokenSize = ed.tool.get("_tsize")
	check(hs2.token().is_empty() and not hs2.hit(Vector2(700, 700)), "F5 a locked token gets no corner handles")
	ed.set_locked_selection(false)
	# several tokens: no single-token handles
	var tk2 := Model.token("Imp")
	tk2["pos"] = [950.0, 650.0]
	ed.add_items("token", [{"kind": "token", "item": tk2}], false)
	ed.select([{"kind": "token", "id": id}, {"kind": "token", "id": str(tk2["id"])}])
	check(hs2.token().is_empty(), "F5 two tokens: no single-token corner handles")
	# hint names the corners
	ed.select([{"kind": "token", "id": id}])
	check(str(ed.tool.call("hint")).contains("corners"), "F5 the select hint names the corner handles")
	ed.queue_free()
	await frames(1)
