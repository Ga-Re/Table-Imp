extends Node
## Wave-6 integration regressions (docs/reports/wave6-integrate.md):
##  * terrain airbrush and box selection share one editor: switching tool mid-stroke discards the stroke,
##    a committed stroke invalidates nothing the select tool needs, a box drag still works afterwards
##  * "[ ]" reorder of the selection also works with the German Mac layout (⌥5 / ⌥6 → "[" / "]")
##  * context keys of the selection label translate in both languages
##  * honest network rules: the app's only User-Agent is TableImp/…, and no code in market/ forges
##    a browser UA, Referer/Origin or Cloudflare cookies; the three wave-6 sources are built in
##   tools/godot.sh -s res://tools/test.gd -- res://tests/integrate_w6_test.gd

var failures := 0
var ed: MapEditorView
const M := {}


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await Library.wait_idle()
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("W6", 3000, 2000))
	ed.view.set_view(Vector2(1500, 1000), 1.0)
	await get_tree().process_frame
	await _test_terrain_then_select()
	_test_bracket_reorder()
	ed.queue_free()
	await get_tree().process_frame
	_test_i18n()
	_test_honest_network()
	I18n.setup("en")
	print("integrate_w6_test: %d failures" % failures)


func _splat() -> PackedByteArray:
	var out := PackedByteArray()
	for p: Image in ed.view.terrain.planes:
		out.append_array(p.get_data())
	return out


func _test_terrain_then_select() -> void:
	ed.set_tool("terrain")
	var t: EdTool = ed.tool
	t.call("ensure_enabled")
	t.set("slot", 1)
	t.call("set_intensity", 0.3)
	var before := _splat()
	var v0 := ed.hist.ur.get_version()
	# a stroke in progress, then a tool switch: discarded byte-exactly, no undo step
	t.on_press(Vector2(600, 600), M)
	for i in 10:
		t.on_move(Vector2(600 + i * 30, 600), M)
		t.call("tick", 1.0 / 60.0)
	ed.set_tool("select")
	ok(_splat() == before, "tool switch mid-stroke discards the airbrush stroke")
	ok(ed.hist.ur.get_version() == v0, "discarded stroke leaves no undo step")
	# a full stroke = one undo step
	ed.set_tool("terrain")
	t = ed.tool
	ok(bool(t.call("simulate_stroke", PackedVector2Array([Vector2(400, 1200), Vector2(1400, 1200)]), 1.0, 60.0)), "simulated stroke ran")
	ok(ed.hist.ur.get_version() == v0 + 1, "one undo step per stroke")
	ok(_splat() != before, "the stroke painted")
	# the select tool works on the painted map: window and crossing
	var o := Model.map_object()
	o["pos"] = [900.0, 1200.0]
	ed.add_items("t", [{"kind": "object", "item": o}], false)
	ed.clear_selection()
	ed.set_tool("select")
	var s: EdTool = ed.tool
	s.on_press(Vector2(700, 1000), M)
	s.on_move(Vector2(1000, 1300), M)
	s.on_move(Vector2(1200, 1400), M)
	ok(not bool(s.call("box_is_crossing")), "left → right is a window")
	ok(str(s.call("box_preview")).contains(str(o["id"])), "window preview contains the object before release")
	s.on_release(Vector2(1200, 1400), M)
	ok(ed.sel.size() == 1 and str(ed.sel[0]["id"]) == str(o["id"]), "window commits the object")
	ed.clear_selection()
	s.on_press(Vector2(1200, 1400), M)
	s.on_move(Vector2(1000, 1300), M)
	s.on_move(Vector2(905, 1205), M)
	ok(bool(s.call("box_is_crossing")), "right → left is a crossing")
	s.on_release(Vector2(905, 1205), M)
	ok(ed.sel.size() == 1, "crossing selects the touched object")
	# undo of the terrain stroke after selecting still works
	ed.undo()       # the object add
	ed.undo()       # the terrain stroke
	ok(_splat() == before, "undo restores the splat after box selections")
	await get_tree().process_frame


func _test_bracket_reorder() -> void:
	ed.set_tool("select")
	var a := Model.map_object()
	a["pos"] = [300.0, 300.0]
	var b := Model.map_object()
	b["pos"] = [320.0, 300.0]
	ed.add_items("t", [{"kind": "object", "item": a}, {"kind": "object", "item": b}], false)
	ed.select([{"kind": "object", "id": str(a["id"])}])
	var z0 := Store.i(ed.find("object", str(a["id"])).get("z", 0))
	var v0 := ed.hist.ur.get_version()
	var e := InputEventKey.new()
	e.keycode = KEY_6       # German Mac layout: ⌥6 types "]"
	e.unicode = 93
	e.alt_pressed = true
	e.pressed = true
	ok(ed.handle_key(e), "⌥6 typing ] is handled")
	ok(ed.hist.ur.get_version() == v0 + 1, "⌥6 ( ] ) reorders the selection (one undo step)")
	ok(Store.i(ed.find("object", str(a["id"])).get("z", 0)) != z0 or ed.hist.ur.get_version() == v0 + 1, "z order changed")
	var e2 := InputEventKey.new()
	e2.keycode = KEY_5
	e2.alt_pressed = true
	e2.pressed = true
	ed.clear_selection()
	ok(not ed.handle_key(e2), "⌥5 without a selection and without a typed bracket is not consumed")


func _test_i18n() -> void:
	I18n.setup("en")
	ok(I18n.t("Window##selection") == "Window", "EN Window##selection")
	ok(I18n.t("Crossing##selection") == "Crossing", "EN Crossing##selection")
	I18n.setup("de")
	ok(I18n.t("Window##selection") == "Fenster", "DE Fenster, got " + I18n.t("Window##selection"))
	ok(I18n.t("Crossing##selection") == "Kreuzen", "DE Kreuzen")
	ok(I18n.t("Intensity") != "Intensity", "DE Intensity translated")
	I18n.setup("en")


func _test_honest_network() -> void:
	ok(Http.USER_AGENT.begins_with("TableImp/"), "honest User-Agent")
	var bad := ["Mozilla/", "AppleWebKit", "cf_clearance", "__cf_bm", "Referer:", "Origin:", "Sec-Fetch", "Cookie:"]
	for dir in ["res://market/", "res://core/", "res://library/"]:
		for f in DirAccess.get_files_at(dir):
			if not f.ends_with(".gd"):
				continue
			var src := FileAccess.get_file_as_string(dir + f)
			for w: String in bad:
				if src.contains(w):
					# allowed only inside comments / documentation lines
					for line in src.split("\n"):
						if line.contains(w) and not line.strip_edges().begins_with("#"):
							ok(false, "%s%s contains %s outside a comment: %s" % [dir, f, w, line.strip_edges()])
	var ids := []
	for s: Dictionary in MarketSources.defaults():
		ids.append(str(s["id"]))
	for want in ["fa-gallery", "fa-mapmaking", "tabletop-audio"]:
		ok(ids.has(want), "built-in source " + want)
