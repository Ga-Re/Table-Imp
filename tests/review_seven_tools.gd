extends Node
## Reviewer (seven): drive every wave-3 map editor tool with REAL input events pushed into the window.
## Windowed: run through the reviewer's launcher (like tools/shot.sh with view map_editor).
var failures := 0
var ed: MapEditorView
var view: MapView
const OUT := "/tmp/dmc-review-seven/"

func _f(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame

func note(m: String) -> void:
	print("RV: " + m)

func check(ok: bool, m: String) -> void:
	note(("ok   " if ok else "FAIL ") + m)

func spos(p: Vector2) -> Vector2:
	return view.get_global_rect().position + view.map_to_screen(p)

func mmove(p: Vector2, mods: Dictionary = {}, held := false) -> void:
	var e := InputEventMouseMotion.new()
	e.position = spos(p)
	e.global_position = e.position
	e.shift_pressed = mods.get("shift", false)
	e.meta_pressed = mods.get("cmd", false)
	e.alt_pressed = mods.get("alt", false)
	if held:
		e.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(e)
	await _f(1)

func mbtn(p: Vector2, pressed: bool, mods: Dictionary = {}, button := MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseButton.new()
	e.position = spos(p)
	e.global_position = e.position
	e.button_index = button
	e.pressed = pressed
	e.double_click = mods.get("double", false) and pressed
	e.shift_pressed = mods.get("shift", false)
	e.meta_pressed = mods.get("cmd", false)
	e.alt_pressed = mods.get("alt", false)
	if pressed and button == MOUSE_BUTTON_LEFT:
		e.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(e)

func click(p: Vector2, mods: Dictionary = {}) -> void:
	await mmove(p, mods)
	mbtn(p, true, mods)
	mbtn(p, false, mods)
	await _f(1)

func drag(a: Vector2, b: Vector2, mods: Dictionary = {}, steps := 8) -> void:
	await mmove(a, mods)
	mbtn(a, true, mods)
	for i in range(1, steps + 1):
		await mmove(a.lerp(b, float(i) / steps), mods, true)
	mbtn(b, false, mods)
	await _f(1)

func key(code: Key, cmd := false, shift := false, uni := 0) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.unicode = uni
	e.pressed = true
	e.meta_pressed = cmd
	e.shift_pressed = shift
	get_viewport().push_input(e)
	var r := e.duplicate() as InputEventKey
	r.pressed = false
	get_viewport().push_input(r)
	await _f(1)

func counts() -> Dictionary:
	var c := {}
	for k in ["paths", "shapes", "waters", "roofs", "labels", "traces", "objects", "walls"]:
		c[k] = (ed.doc[k] as Array).size()
	c["terrain"] = str(ed.doc["terrain"]).hash()
	c["cave"] = str(ed.doc["cave"]).hash()
	return c

func diff(a: Dictionary, b: Dictionary) -> String:
	var out := []
	for k: String in a:
		if a[k] != b[k]:
			out.append("%s %s->%s" % [k, a[k], b[k]] if not k in ["terrain", "cave"] else k + " changed")
	return ", ".join(out)

func shot(name: String) -> void:
	await _f(6)
	await RenderingServer.frame_post_draw
	get_tree().root.get_texture().get_image().save_png(OUT + name + ".png")

## run a gesture, verify the doc changed, then Cmd+Z / Cmd+Shift+Z through real key events
func step(tool_key: Key, tid: String, what: String, gesture: Callable) -> void:
	await mmove(Vector2(2900, 1900))
	await key(tool_key)
	if ed.tool.id != tid:
		note("FAIL shortcut %s did not select tool %s (tool is %s, focus=%s)" % [OS.get_keycode_string(tool_key), tid, ed.tool.id, str(get_viewport().gui_get_focus_owner())])
		ed.set_tool(tid)
		await _f(2)
	var before := ed.doc.duplicate(true)
	var c0 := counts()
	await gesture.call()
	await _f(2)
	var c1 := counts()
	var after := ed.doc.duplicate(true)
	var d := diff(c0, c1)
	check(not d.is_empty(), "%s: %s" % [what, d if not d.is_empty() else "NOTHING CHANGED"])
	await mmove(Vector2(2900, 1900))
	await key(KEY_Z, true)
	await _f(2)
	check(ed.doc == before, what + ": Cmd+Z restores the document exactly" + ("" if ed.doc == before else "  now: " + diff(c0, counts())))
	await key(KEY_Z, true, true)
	await _f(2)
	check(ed.doc == after, what + ": Cmd+Shift+Z restores" + ("" if ed.doc == after else "  now: " + diff(c1, counts())))

func run() -> void:
	App.set_continuous("rv_seven", true)
	await Library.wait_idle()
	await _f(10)
	ed = RvSeven.find_script(get_tree().root, "map_editor_view.gd")[0]
	ed.create_map("RV tools", 30, 20, 100.0)
	await _f(20)
	view = ed.view
	view.fit(false)
	await _f(5)
	note("view rect %s zoom %.3f tools in palette: %d" % [view.get_global_rect(), view.get_zoom(), MapEditorView.TOOLS.size()])

	await step(KEY_Y, "terrain", "terrain brush drag", func() -> void:
		await drag(Vector2(200, 300), Vector2(1400, 500), {}, 12))
	await step(KEY_U, "water", "water stroke drag", func() -> void:
		await drag(Vector2(100, 1700), Vector2(2800, 1800), {}, 12))
	await step(KEY_A, "path", "path 3 clicks + double click", func() -> void:
		await click(Vector2(100, 1000))
		await click(Vector2(900, 900))
		await click(Vector2(1500, 1100))
		await mmove(Vector2(2900, 1000))
		mbtn(Vector2(2900, 1000), true, {"double": true})
		mbtn(Vector2(2900, 1000), false)
		await _f(1))
	await key(KEY_ESCAPE)
	await step(KEY_E, "floor", "floor rect drag", func() -> void:
		await drag(Vector2(1800, 200), Vector2(2400, 600)))
	await key(KEY_ESCAPE)
	await step(KEY_B, "building", "building rect drag", func() -> void:
		await drag(Vector2(400, 1100), Vector2(1000, 1500)))
	await key(KEY_ESCAPE)
	await step(KEY_H, "roof", "roof rect drag", func() -> void:
		await drag(Vector2(1800, 1100), Vector2(2400, 1500)))
	await key(KEY_ESCAPE)
	await step(KEY_C, "cave", "cave brush drag", func() -> void:
		await drag(Vector2(2500, 200), Vector2(2800, 700), {}, 10))
	# scatter needs a set: pick two starter objects through the tool's asset hook (same as clicking in the Assets tab)
	ed.set_tool("scatter")
	var objs := Library.query({"kind": "image"})
	var n_added := 0
	for it: Dictionary in objs:
		if n_added < 2 and ed.tool.accept_asset(it):
			n_added += 1
	note("scatter set: %d assets of %d candidates" % [n_added, objs.size()])
	await step(KEY_X, "scatter", "scatter brush drag", func() -> void:
		await drag(Vector2(1200, 150), Vector2(1600, 700), {}, 10))
	await step(KEY_J, "text", "text click + typing", func() -> void:
		await click(Vector2(600, 150))
		await _f(3)
		var fo := get_viewport().gui_get_focus_owner()
		note("focus after text click: %s" % str(fo))
		for ch in "Yard":
			await key(0, false, false, ch.unicode_at(0)))
	note("labels: %s  tool now: %s" % [str(ed.doc["labels"]).left(200), ed.tool.id])
	# release focus from the text box
	await key(KEY_ESCAPE)
	await mmove(Vector2(2900, 1900))
	# trace image: starter image as trace
	ed.set_tool("trace")
	var c0 := counts()
	var imgs := Library.query({"kind": "token"})
	var tid: String = ed.tool.call("add_trace", str(imgs[0]["id"])) if not imgs.is_empty() else ""
	await _f(3)
	check(counts()["traces"] == c0["traces"] + 1, "trace image added (%s)" % tid)
	# prefab: select all objects -> save -> stamp by click
	ed.set_tool("select")
	ed.select_all(["object"])
	ed.set_tool("prefab")
	var pid: String = ed.tool.call("save_selection", "RV prefab")
	ed.tool.call("set_current", pid)
	await step(KEY_Q, "prefab", "prefab stamp click", func() -> void:
		await click(Vector2(2600, 1300)))
	await key(KEY_ESCAPE)
	await key(KEY_ESCAPE)
	await key(KEY_ESCAPE)
	await shot("tools_editor")

	# ---- select / move / duplicate / delete each kind with the select tool (real events)
	ed.set_tool("select")
	await _f(2)
	for probe: Array in [["path", Vector2(900, 900)], ["shape", Vector2(2100, 400)], ["water", Vector2(1400, 1750)], ["roof", Vector2(2100, 1300)], ["label", Vector2(600, 150)]]:
		ed.clear_selection()
		await click(probe[1])
		var kinds := []
		for s: Dictionary in ed.sel:
			kinds.append(s["kind"])
		var okk: bool = kinds.has(probe[0])
		check(okk, "select tool click picks %s at %s -> %s" % [probe[0], probe[1], str(kinds)])
		if not okk:
			continue
		var b0 := view.item_bounds(probe[0], str(ed.sel[0]["id"]))
		await drag(probe[1], probe[1] + Vector2(100, 100), {}, 5)
		var b1 := view.item_bounds(probe[0], str(ed.sel[0]["id"])) if not ed.sel.is_empty() else Rect2()
		check(b1.position.distance_to(b0.position + Vector2(100, 100)) < 30.0, "  drag moves %s: %s -> %s" % [probe[0], b0.position, b1.position])
		await key(KEY_Z, true)
		var n0 := counts()
		await click(probe[1])
		await key(KEY_D, true)
		check(diff(n0, counts()) != "", "  Cmd+D duplicates %s: %s" % [probe[0], diff(n0, counts())])
		await key(KEY_BACKSPACE)
		check(diff(n0, counts()) == "", "  Backspace deletes the duplicate: %s" % diff(n0, counts()))
	ed.clear_selection()

	# ---- save -> reload -> identical
	ed.save_now(true)
	await _f(10)
	var mid := ed.map_id
	var saved: Dictionary = ed.doc.duplicate(true)
	var disk: Dictionary = Library.load_doc(mid)
	var same := true
	for k: String in saved:
		if str(saved[k]) != str(disk.get(k)):
			same = false
			note("  differs after save: %s\n     mem  %s\n     disk %s" % [k, str(saved[k]).left(300), str(disk.get(k)).left(300)])
	check(same, "saved doc equals editor doc")
	ed.close_map()
	await _f(5)
	ed.open_map(mid)
	await _f(30)
	view = ed.view
	view.fit(false)
	check(counts() == counts() and str(ed.doc["paths"]) == str(saved["paths"]) and str(ed.doc["terrain"]) == str(saved["terrain"]) and str(ed.doc["cave"]) == str(saved["cave"]), "reopened doc identical (paths/terrain/cave)")
	await shot("tools_editor_reopened")
	# player preview in the editor
	await mmove(Vector2(2900, 1900))
	await key(KEY_P, false, true)
	await _f(10)
	note("player preview: %s" % view.is_player_preview())
	await shot("tools_editor_playerpreview")
	await key(KEY_P, false, true)

	# ---- shortcut must not fire while typing in a text field of the option dock
	ed.set_tool("text")
	await _f(3)
	var te: TextEdit = ed.tool.get("_text")
	if te != null and te.editable:
		te.grab_focus()
	else:
		var les: Array = RvSeven.find_class(ed, "LineEdit")
		for le: LineEdit in les:
			if le.is_visible_in_tree() and le.editable:
				le.grab_focus()
				break
	await _f(2)
	var fo2 := get_viewport().gui_get_focus_owner()
	var paths0: int = (ed.doc["paths"] as Array).size()
	await key(KEY_A, false, false, "a".unicode_at(0))
	await key(KEY_BACKSPACE)
	check(ed.tool.id == "text", "typing 'a' in %s keeps the tool (tool=%s)" % [str(fo2), ed.tool.id])
	# mouse over the map while a text field has focus, then type
	await mmove(Vector2(1500, 1000))
	await key(KEY_B, false, false, "b".unicode_at(0))
	check(ed.tool.id == "text", "typing 'b' with the mouse over the map keeps the tool (tool=%s focus=%s)" % [ed.tool.id, str(get_viewport().gui_get_focus_owner())])
	note("done paths=%d" % paths0)
	ed.save_now(true)
	await _f(5)
	# ---- play: scene with this map
	var c := Campaigns.create_campaign("RV")
	var s := Campaigns.create_session(str(c["id"]))
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "RV scene")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	App.navigate("play", {"scene_id": sc["id"]})
	await _f(10)
	Play.start_scene(sc)
	await _f(30)
	Play.fog_reveal_all()
	await _f(20)
	await shot("tools_play_gm")
	Play.open_player_preview(Vector2i(1500, 1000))
	await _f(40)
	if Play.window != null:
		await RenderingServer.frame_post_draw
		(Play.window as Window).get_texture().get_image().save_png(OUT + "tools_player.png")
		note("player window texture saved")
	Play.close_player_window()
	Play.stop()
	await _f(5)
