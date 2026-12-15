extends Node
## Wave 6 terrain brush (time-based airbrush), headless pixel tests on the splat planes:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/terrain_brush_test.gd

var failures := 0
const M := {}
const CELL := 100.0
const W8 := 1.0 / 255.0


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func near(a: float, b: float, tol: float, msg: String) -> void:
	ok(absf(a - b) <= tol, "%s (got %.4f, expected %.4f ± %.4f)" % [msg, a, b, tol])


func _terrain(cells: int = 50, slots: int = 6) -> MapTerrain:
	var t := MapTerrain.new()
	add_child(t)
	var list: Array = []
	for i in slots:
		list.append(Model.terrain_slot(["dirt", "sand", "snow", "mud", "rock", "stone"][i]))
	t.setup({"enabled": true, "texel": 8, "base": Model.terrain_slot("grass"), "slots": list, "blend": 0.6}, Vector2(cells, cells) * CELL, CELL)
	return t


func _brush(t: MapTerrain, slot: int, intensity: float, radius_cells: float = 2.0, softness: float = 0.7) -> TerrainAirbrush:
	var ab := t.airbrush(slot)
	ab.intensity = intensity
	ab.radius_px = radius_cells * CELL
	ab.softness = softness
	return ab


## Hold still at p for `seconds` at `fps`.
func _hold(t: MapTerrain, slot: int, p: Vector2, seconds: float, fps: float, intensity: float = 0.3, softness: float = 0.7) -> void:
	var ab := _brush(t, slot, intensity, 2.0, softness)
	ab.begin(p)
	for i in roundi(seconds * fps):
		ab.tick(1.0 / fps)
	ab.finish()


## Straight drag a -> b in `seconds`; `steps` motion events, one tick each.
func _drag(t: MapTerrain, slot: int, a: Vector2, b: Vector2, seconds: float, steps: int, intensity: float = 0.3, spacing := 0.10) -> TerrainAirbrush:
	var ab := _brush(t, slot, intensity)
	ab.spacing_frac = spacing
	ab.begin(a)
	for i in range(1, steps + 1):
		ab.move_to(a.lerp(b, float(i) / float(steps)))
		ab.tick(seconds / float(steps))
	ab.finish()
	return ab


func w(t: MapTerrain, slot: int, p: Vector2) -> float:
	return t.weights_at(p)[slot]


func run() -> void:
	await Library.wait_idle()
	MapTextures.synchronous = true
	test_first_dab()
	test_fps_independence()
	test_no_stall()
	test_passes()
	test_time_dominant()
	test_event_rate()
	test_speed()
	test_spacing()
	test_falloff()
	test_replace()
	test_erase()
	test_round_trip()
	test_height_alpha()
	await test_editor()
	test_perf()

# ---------------------------------------------------------------- airbrush law

func test_first_dab() -> void:
	var t := _terrain()
	var p := Vector2(1000, 1000)
	var ab := _brush(t, 1, 0.3)
	ab.begin(p)
	ab.tick(1.0 / 60.0)
	ok(w(t, 1, p) < 0.05, "30 %%: press + one frame paints only a trace (%.3f)" % w(t, 1, p))
	ok(w(t, 1, p) > 0.0, "30 %: a click shows a little paint")
	ab.finish()
	ok(ab.float_tile_count() == 0, "float tiles freed after finish")
	var q := Vector2(3000, 1000)
	var hard := _brush(t, 2, 1.0)
	hard.begin(q)
	hard.finish()
	ok(w(t, 2, q) >= 0.99, "100 %% paints at once (%.3f)" % w(t, 2, q))
	t.queue_free()


func test_fps_independence() -> void:
	var t := _terrain()
	var vals: Array[float] = []
	var x := 800.0
	for fps: float in [30.0, 60.0, 144.0]:
		_hold(t, 1, Vector2(x, 1000), 1.0, fps)
		vals.append(w(t, 1, Vector2(x, 1000)))
		x += 1200.0
	var expect := 1.0 - exp(-TerrainAirbrush.rate_of(0.3) * (1.0 + 1.0 / 60.0))
	print("INFO hold 1 s at 30 %%: 30 fps %.4f · 60 fps %.4f · 144 fps %.4f · model %.4f" % [vals[0], vals[1], vals[2], expect])
	near(vals[0], vals[1], 2.0 * W8, "hold 1 s: 30 fps == 60 fps")
	near(vals[2], vals[1], 2.0 * W8, "hold 1 s: 144 fps == 60 fps")
	near(vals[1], 0.51, 0.03, "hold 1 s at 30 % ≈ 1 - 0.7^2")
	t.queue_free()


func test_no_stall() -> void:
	var t := _terrain()
	var p := Vector2(1500, 1500)
	_hold(t, 1, p, 12.0, 60.0)
	var wt := t.weights_at(p)
	ok(wt[1] >= 0.999, "holding long reaches 100 %% (no 8-bit stall, got %.4f)" % wt[1])
	ok(wt[2] == 0.0 and wt[4] == 0.0 and wt[0] <= 0.001, "the other channels are 0")
	# slot 5 lives in the second plane
	var q := Vector2(3500, 1500)
	_hold(t, 5, q, 12.0, 60.0)
	ok(w(t, 5, q) >= 0.999, "second plane reaches 100 % too")
	t.queue_free()


func test_passes() -> void:
	var t := _terrain()
	var c1 := TerrainAirbrush.stroke_coverage(0.3, 0.1, 2000.0, 200.0, 0.7)
	# one quick pass (0.1 s for 2000 px): faint, the paint depends mainly on time
	_drag(t, 1, Vector2(500, 1000), Vector2(2500, 1000), 0.1, 6)
	var one := w(t, 1, Vector2(1500, 1000))
	_drag(t, 1, Vector2(500, 1000), Vector2(2500, 1000), 0.1, 6)
	var two := w(t, 1, Vector2(1500, 1000))
	print("INFO one quick pass %.3f · two passes %.3f · model one pass %.3f" % [one, two, c1])
	ok(one > 0.05 and one < 0.25, "one quick pass at 30 %% is faint but visible (%.3f)" % one)
	near(one, c1, 0.03, "one pass ≈ the pass model")
	ok(two > one * 1.6, "a second pass builds up (%.3f -> %.3f)" % [one, two])
	near(two, 1.0 - pow(1.0 - one, 2.0), 0.03, "two passes ≈ 1 - (1 - one)^2")
	ok(w(t, 1, Vector2(1500, 1000 + 1.9 * CELL)) < one * 0.2, "soft edge near the rim")
	t.queue_free()


## Review finding 1 (wave 6): one drag at default settings painted ~65 % regardless of speed.
## The same path in 0.1 s vs 2 s must differ clearly: a flick is faint, a slow drag strong.
func test_time_dominant() -> void:
	var t := _terrain()
	var vals := {}
	var y := 800.0
	for dur: float in [0.05, 0.1, 0.25, 1.0, 2.0, 4.0]:
		var steps := maxi(1, roundi(dur * 60.0))
		_drag(t, 1, Vector2(200, y), Vector2(1800, y), dur, steps)
		vals[dur] = w(t, 1, Vector2(1000, y))
		y += 600.0
	print("INFO 16-cell pass at 30 %%: 0.05 s %.3f · 0.1 s %.3f · 0.25 s %.3f · 1 s %.3f · 2 s %.3f · 4 s %.3f" % [vals[0.05], vals[0.1], vals[0.25], vals[1.0], vals[2.0], vals[4.0]])
	var fast: float = vals[0.1]
	var slow: float = vals[2.0]
	ok(fast < 0.25, "a 0.1 s swipe at 30 %% stays faint (%.3f)" % fast)
	ok(fast > 0.05, "a 0.1 s swipe still leaves a trace (%.3f)" % fast)
	ok(slow / fast > 2.0, "a 2 s drag paints clearly more than a 0.1 s swipe (%.3f vs %.3f)" % [slow, fast])
	ok(float(vals[0.05]) <= float(vals[0.25]) and float(vals[0.25]) < float(vals[1.0]) and float(vals[1.0]) < float(vals[2.0]) and float(vals[2.0]) < float(vals[4.0]), "slower is always stronger")
	near(slow, TerrainAirbrush.stroke_coverage(0.3, 2.0, 1600.0, 200.0, 0.7), 0.04, "2 s drag ≈ the time model")
	# lower intensities are fainter still
	var t2 := _terrain()
	_drag(t2, 1, Vector2(200, 1000), Vector2(1800, 1000), 0.1, 6, 0.1)
	ok(w(t2, 1, Vector2(1000, 1000)) < fast * 0.5, "10 %% swipe fainter than 30 %% (%.3f)" % w(t2, 1, Vector2(1000, 1000)))
	t.queue_free()
	t2.queue_free()


func test_event_rate() -> void:
	var t := _terrain()
	_drag(t, 1, Vector2(500, 1000), Vector2(1700, 1000), 0.5, 5)
	_drag(t, 1, Vector2(500, 3000), Vector2(1700, 3000), 0.5, 200)
	var worst := 0.0
	for x in range(700, 1550, 50):
		worst = maxf(worst, absf(w(t, 1, Vector2(x, 1000)) - w(t, 1, Vector2(x, 3000))))
	print("INFO event-rate independence: max diff %.4f (%.1f / 255)" % [worst, worst * 255.0])
	ok(worst <= 3.0 * W8, "5 big vs 200 small motion steps paint the same (max diff %.4f)" % worst)
	t.queue_free()


func test_speed() -> void:
	var t := _terrain()
	_drag(t, 1, Vector2(500, 1000), Vector2(2500, 1000), 0.5, 30)
	_drag(t, 1, Vector2(500, 3000), Vector2(2500, 3000), 2.0, 120)
	var lo := 1.0
	var hi := 0.0
	var slower := true
	for x in range(900, 2150, 25):
		var f := w(t, 1, Vector2(x, 1000))
		lo = minf(lo, f)
		hi = maxf(hi, f)
		if w(t, 1, Vector2(x, 3000)) <= f:
			slower = false
	ok(slower, "a slow drag paints more than a fast one")
	ok(lo > 0.0 and lo / hi >= 0.7, "no gaps along a fast stroke (min %.3f / max %.3f)" % [lo, hi])
	t.queue_free()


func test_spacing() -> void:
	var t := _terrain()
	var ys := {0.05: 600.0, 0.1: 1800.0, 0.2: 3000.0}
	for sp: float in ys:
		_drag(t, 1, Vector2(500, ys[sp]), Vector2(1700, ys[sp]), 0.3, 20, 0.3, sp)
	var d10 := 0.0
	var d20 := 0.0
	for x in range(800, 1450, 25):
		var ref := w(t, 1, Vector2(x, 600))
		d10 = maxf(d10, absf(w(t, 1, Vector2(x, 1800)) - ref))
		d20 = maxf(d20, absf(w(t, 1, Vector2(x, 3000)) - ref))
	print("INFO spacing vs 0.05 D: 0.1 D (default) max diff %.1f / 255 · 0.2 D max diff %.1f / 255" % [d10 * 255.0, d20 * 255.0])
	ok(d10 <= 3.0 * W8, "default spacing paints like a dense one (max diff %.1f / 255)" % (d10 * 255.0))
	ok(d20 <= 8.0 * W8, "even a coarse spacing stays close (max diff %.1f / 255)" % (d20 * 255.0))
	t.queue_free()


func test_falloff() -> void:
	var t := _terrain()
	var p := Vector2(1000, 1000)
	var hard := _brush(t, 1, 1.0, 2.0, 0.0)
	hard.begin(p)
	hard.finish()
	ok(w(t, 1, p + Vector2(0.85 * 2.0 * CELL, 0)) >= 0.99, "softness 0: full coverage near the rim")
	var q := Vector2(3000, 1000)
	_hold(t, 1, q, 0.5, 60.0, 0.3, 1.0)
	var prev := 2.0
	var mono := true
	var vals := []
	for f: float in [0.0, 0.25, 0.5, 0.75, 0.97]:
		var v := w(t, 1, q + Vector2(f * 2.0 * CELL, 0))
		vals.append(snappedf(v, 0.001))
		if v > prev + 0.0001:
			mono = false
		prev = v
	ok(mono, "softness 1: coverage falls off towards the rim %s" % str(vals))
	ok(float(vals[4]) < 0.03 and float(vals[0]) > 0.1, "softness 1: ~0 at the rim %s" % str(vals))
	t.queue_free()


func test_replace() -> void:
	var t := _terrain()
	t.fill_slot(1)
	var p := Vector2(1500, 1500)
	var last := 1.0
	var mono := true
	var sum_ok := true
	for i in 5:
		_hold(t, 4, p, 0.4, 60.0)
		var wt := t.weights_at(p)
		if wt[1] > last + 0.0001:
			mono = false
		last = wt[1]
		var raw := wt[1] + wt[2] + wt[3] + wt[4] + wt[5] + wt[6]
		if raw > 1.0 + 2.0 * W8:
			sum_ok = false
	ok(mono and last < 0.3, "painting slot 4 pushes slot 1 down (now %.3f)" % last)
	ok(sum_ok, "weights stay normalised (sum <= 1)")
	ok(w(t, 4, p) > 0.6, "slot 4 replaces slot 1")
	t.queue_free()


func test_erase() -> void:
	var t := _terrain()
	t.fill_slot(2)
	var p := Vector2(2000, 2000)
	_hold(t, 0, p, 0.5, 60.0)
	var part := w(t, 0, p)
	ok(part > 0.1 and part < 0.6, "erasing fades back gradually (base %.3f)" % part)
	_hold(t, 0, p, 12.0, 60.0)
	ok(w(t, 0, p) >= 0.999, "erasing long reaches the base completely (%.4f)" % w(t, 0, p))
	ok(w(t, 2, Vector2(200, 200)) >= 0.999, "elsewhere untouched")
	t.queue_free()


func test_round_trip() -> void:
	var t := _terrain(40)
	_hold(t, 2, Vector2(1000, 1000), 0.8, 60.0)
	_drag(t, 5, Vector2(300, 2500), Vector2(3500, 2800), 0.4, 20)
	var img := t.get_image()
	ok(img.get_format() == Image.FORMAT_RGB8 and img.get_height() == t.tex_size.y * 2, "save format unchanged (RGB8, two planes stacked)")
	var dir := OS.get_temp_dir().path_join("dmc-terrain-test-%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("splat.png")
	ok(t.save_png(path), "splat saved")
	var t2 := _terrain(40)
	ok(t2.load_png(path), "splat loaded")
	ok(t2.get_image().get_data() == img.get_data(), "save / load round trip is byte-exact")
	# a splat written by the old brush (same RGB8 layout) loads unchanged
	var old := Image.create(t.tex_size.x, t.tex_size.y * 2, false, Image.FORMAT_RGB8)
	old.fill(Color8(0, 0, 0))
	old.fill_rect(Rect2i(10, 10, 20, 20), Color8(128, 64, 0))
	old.fill_rect(Rect2i(10, t.tex_size.y + 10, 20, 20), Color8(0, 0, 63))
	old.save_png(dir.path_join("old.png"))
	var t3 := _terrain(40)
	ok(t3.load_png(dir.path_join("old.png")), "old splat loaded")
	var wt := t3.weights_at((Vector2(15, 15) + Vector2(0.5, 0.5)) * t3.texel_px)
	near(wt[1], 128.0 / 255.0, 0.001, "old splat: slot 1 weight unchanged")
	near(wt[2], 64.0 / 255.0, 0.001, "old splat: slot 2 weight unchanged")
	near(wt[6], 63.0 / 255.0, 0.001, "old splat: slot 6 weight unchanged")
	ok(t3.get_image().get_data() == old.get_data(), "old splat round trip is byte-exact")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(dir.path_join("old.png"))
	DirAccess.remove_absolute(dir)
	for n: MapTerrain in [t, t2, t3]:
		n.queue_free()


func test_height_alpha() -> void:
	var grad := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			grad.set_pixel(x, y, Color(0.5, 0.4, 0.3, float(x) / 63.0))
	ok(MapTerrain.is_height_alpha(grad), "an alpha gradient is a height map")
	var flat := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	flat.fill(Color(0.5, 0.4, 0.3, 1.0))
	ok(not MapTerrain.is_height_alpha(flat), "opaque texture: no height map")
	flat.set_pixel(3, 3, Color(0.5, 0.4, 0.3, 0.5))
	ok(not MapTerrain.is_height_alpha(flat), "a few soft pixels are no height map")
	ok(not MapTerrain.is_height_alpha(null), "null image")

# ---------------------------------------------------------------- editor tool

func _key(ed: MapEditorView, code: Key, unicode: int = 0, m: Dictionary = {}) -> bool:
	var e := InputEventKey.new()
	e.keycode = code
	e.unicode = unicode
	e.pressed = true
	e.shift_pressed = bool(m.get("shift", false))
	e.alt_pressed = bool(m.get("alt", false))
	return ed.handle_key(e)


func test_editor() -> void:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("Terrain", 3000, 2000))
	ed.view.set_view(Vector2(1500, 1000), 1.0)
	await get_tree().process_frame
	ed.set_tool("terrain")
	var t: EdTool = ed.tool
	t.set("slot", 1)
	t.set("intensity", 0.3)
	t.set("softness", 0.7)
	t.call("set_size", 2.0)
	t.call("ensure_enabled")
	var layer := ed.view.terrain
	# one undo step per stroke, including the held time
	var v0 := ed.hist.ur.get_version()
	var before := layer.get_image().get_data()
	ok(bool(t.call("simulate_stroke", PackedVector2Array([Vector2(600, 600)]), 2.0, 60.0)), "held stroke painted")
	near(w(layer, 1, Vector2(600, 600)), TerrainAirbrush.hold_coverage(0.3, 2.0 + 1.0 / 60.0), 0.03, "2 s hold through the tool")
	ok(bool(t.call("simulate_stroke", PackedVector2Array([Vector2(400, 1200), Vector2(2400, 1300)]), 0.6, 60.0)), "dragged stroke painted")
	ok(ed.hist.ur.get_version() == v0 + 2, "two strokes = two undo steps (got %d)" % (ed.hist.ur.get_version() - v0))
	var after := layer.get_image().get_data()
	ed.undo()
	ed.undo()
	ok(layer.get_image().get_data() == before, "undo restores the splat byte-exactly")
	ed.redo()
	ed.redo()
	ok(layer.get_image().get_data() == after, "redo restores the splat byte-exactly")
	ok(t.get("_air") == null, "no stroke left open after commit")
	# ESC in the middle of a stroke
	var v1 := ed.hist.ur.get_version()
	t.on_press(Vector2(2000, 500), M)
	for i in 10:
		t.on_move(Vector2(2000 + i * 40, 500), M)
		t.call("tick", 1.0 / 60.0)
	ok(layer.get_image().get_data() != after, "paint is visible during the stroke")
	ok(_key(ed, KEY_ESCAPE), "ESC during the stroke")
	t.on_release(Vector2(2400, 500), M)
	ok(layer.get_image().get_data() == after, "ESC leaves the splat byte-identical")
	ok(ed.hist.ur.get_version() == v1, "ESC leaves no undo step")
	ok(t.get("_air") == null, "float tiles freed after ESC")
	# real frames: holding still builds up through the TerrainTicker (no mouse motion at all)
	var p := Vector2(2600, 1600)
	t.on_move(p, M)
	t.on_press(p, M)
	var w0 := w(layer, 1, p)
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < 400:
		await get_tree().process_frame
	var w1 := w(layer, 1, p)
	t.on_release(p, M)
	ok(w1 > w0 + 0.02, "holding the button still builds up over frames (%.3f -> %.3f)" % [w0, w1])
	ok(ed.hist.ur.get_version() == v1 + 1, "held stroke = one undo step")
	var tick := ed.get_node_or_null("TerrainTicker")
	ok(tick != null and not tick.is_processing(), "ticker stops on release")
	# erase mode through the tool
	t.set("mode", "erase")
	ok(bool(t.call("simulate_stroke", PackedVector2Array([Vector2(600, 600)]), 0.5, 60.0)), "erase stroke")
	var b := w(layer, 0, Vector2(600, 600))
	ok(b > 0.25 and b < 0.95, "erase fades back gradually (base %.3f)" % b)
	t.set("mode", "paint")
	# shortcuts
	var s0 := float(t.get("size"))
	ok(_key(ed, KEY_BRACKETLEFT, 91), "[ handled")
	ok(float(t.get("size")) < s0, "[ shrinks the brush")
	var s1 := float(t.get("size"))
	ok(_key(ed, KEY_5, 91, {"alt": true}), "⌥5 (German [) handled")
	ok(float(t.get("size")) < s1 and int(t.get("slot")) == 1, "⌥5 shrinks the brush and does not pick slot 5")
	ok(_key(ed, KEY_BRACKETRIGHT, 93), "] handled")
	var i0 := float(t.get("intensity"))
	ok(_key(ed, KEY_BRACKETRIGHT, 125, {"shift": true}), "⇧] handled")
	near(float(t.get("intensity")), i0 + 0.1, 0.001, "⇧] raises the intensity by 10 %")
	ok(_key(ed, KEY_8, 123, {"alt": true}), "{ (German ⌥8) handled")
	near(float(t.get("intensity")), i0, 0.001, "{ lowers the intensity")
	ok(t.on_wheel(-1, {"shift": true}), "⇧ + wheel handled")
	near(float(t.get("intensity")), i0 - 0.05, 0.001, "⇧ + wheel changes the intensity")
	var s2 := float(t.get("size"))
	ok(t.on_wheel(1, {"alt": true}) and float(t.get("size")) > s2, "⌥ + wheel changes the size")
	t.call("set_intensity", 0.05)
	t.call("step_intensity", -1)
	near(float(t.get("intensity")), 0.03, 0.001, "fine intensity steps below 10 %")
	t.call("set_intensity", 0.3)
	# brush settings are remembered
	t.call("_remember_brush")
	var mem: Variant = App.get_setting("editor_terrain_brush", {})
	ok(mem is Dictionary and is_equal_approx(float((mem as Dictionary).get("intensity", 0)), 0.3), "brush settings remembered")
	# smooth blending toggle (one undo step, shader follows)
	ed.view.flush_updates()
	t.call("set_smooth_blending", true)
	ed.view.flush_updates()
	ok(is_zero_approx(float(ed.doc["terrain"]["blend"])), "smooth blending sets blend = 0")
	ok(is_zero_approx(float(layer.chunk_material.get_shader_parameter("blend"))), "shader switched to smooth blending")
	ed.undo()
	ed.view.flush_updates()
	near(float(ed.doc["terrain"]["blend"]), 0.6, 0.001, "undo brings organic blending back")
	t.call("set_smooth_blending", true)
	t.call("set_smooth_blending", false)
	near(float(ed.doc["terrain"]["blend"]), 0.6, 0.001, "organic strength remembered")
	# options panel builds (dock) with the new controls
	var box := VBoxContainer.new()
	add_child(box)
	t.build_options(box)
	ok(t.get("_int_slider") != null, "intensity slider in the options")
	# review finding 4: Organic / Smooth are two visible chips (no invisible unchecked check box)
	var chips: Array = t.get("_blend_chips")
	ok(chips.size() == 2 and (chips[0] as Button).button_pressed and not (chips[1] as Button).button_pressed, "blending chips: Organic pressed by default")
	var found_check := false
	for c in box.find_children("*", "CheckBox", true, false):
		if (c as CheckBox).text == I18n.t("Smooth blending"):
			found_check = true
	ok(not found_check, "no 'Smooth blending' check box any more")
	(chips[1] as Button).pressed.emit()
	ok(is_zero_approx(float(ed.doc["terrain"]["blend"])), "Smooth chip switches to smooth blending")
	ed.undo()
	await get_tree().process_frame     # the editor refreshes tools deferred
	ok((chips[0] as Button).button_pressed and not (chips[1] as Button).button_pressed, "undo syncs the chips back to Organic")
	box.queue_free()
	await _test_hide_and_slot_keys(ed, t)
	ed.set_tool("select")
	ed.queue_free()
	await get_tree().process_frame

## Review findings 2 and 3 (wave 6): hiding the editor mid-stroke commits the stroke; a slot key
## during a stroke continues painting with the new slot.
func _test_hide_and_slot_keys(ed: MapEditorView, t: EdTool) -> void:
	var layer := ed.view.terrain
	t.set("mode", "paint")
	t.call("set_slot", 1)
	t.set("intensity", 0.3)
	var v0 := ed.hist.ur.get_version()
	var p := Vector2(400, 1700)
	t.on_move(p, M)
	t.on_press(p, M)
	for i in 40:
		t.on_move(p + Vector2(i * 20, 0), M)
		t.call("tick", 1.0 / 60.0)
	var probe := p + Vector2(400, 0)
	var during := w(layer, 1, probe)
	ok(during > 0.05, "paint during the stroke (%.3f)" % during)
	ed.visible = false
	await get_tree().process_frame
	ok(not bool(t.get("_down")), "hiding ends the stroke")
	near(w(layer, 1, probe), during, 2.0 * W8, "hiding the editor mid-stroke keeps the paint")
	ok(ed.hist.ur.get_version() == v0 + 1, "the hidden stroke is one undo step (got %d)" % (ed.hist.ur.get_version() - v0))
	ok(t.get("_air") == null, "float tiles freed after the hide commit")
	ed.visible = true
	await get_tree().process_frame
	ed.undo()
	ok(w(layer, 1, probe) == 0.0, "undo removes the committed stroke")
	# ESC still discards (editor visible)
	var before := layer.get_image().get_data()
	t.on_press(p, M)
	for i in 10:
		t.on_move(p + Vector2(i * 20, 0), M)
		t.call("tick", 1.0 / 60.0)
	ok(_key(ed, KEY_ESCAPE), "ESC during the stroke (visible editor)")
	t.on_release(p, M)
	ok(layer.get_image().get_data() == before, "ESC still discards the stroke")
	# slot key in the middle of a stroke
	var v1 := ed.hist.ur.get_version()
	var q := Vector2(1600, 300)
	t.on_move(q, M)
	t.on_press(q, M)
	for i in 30:
		t.on_move(q + Vector2(i * 20, 0), M)
		t.call("tick", 1.0 / 60.0)
	ok(_key(ed, KEY_2, 50), "2 during the stroke")
	eq_int(int(t.get("slot")), 2, "slot 2 selected")
	ok(bool(t.get("_down")), "the button is still held: painting continues")
	var r := q + Vector2(0, 0)
	for i in 30:
		t.on_move(q + Vector2(580, i * 20), M)
		t.call("tick", 1.0 / 60.0)
	t.on_release(q + Vector2(580, 580), M)
	var first := w(layer, 1, q + Vector2(300, 0))
	var second := w(layer, 2, q + Vector2(580, 400))
	print("INFO slot key mid-stroke: old part slot 1 %.3f · new part slot 2 %.3f (slot 1 there %.3f)" % [first, second, w(layer, 1, q + Vector2(580, 400))])
	ok(first > 0.05, "the part before the key keeps slot 1")
	ok(second > 0.05 and w(layer, 1, q + Vector2(580, 400)) < 0.01, "after the key the stroke paints slot 2, not slot 1")
	ok(ed.hist.ur.get_version() == v1 + 2, "slot switch splits the stroke into two undo steps (got %d)" % (ed.hist.ur.get_version() - v1))
	ok(w(layer, 2, r) < second, "slot 2 did not touch the start")
	# a digit key with no change (same slot) keeps the stroke as one undo step
	var v2 := ed.hist.ur.get_version()
	t.on_press(q, M)
	t.call("tick", 1.0 / 60.0)
	ok(_key(ed, KEY_2, 50), "2 again")
	t.call("tick", 1.0 / 60.0)
	t.on_release(q, M)
	ok(ed.hist.ur.get_version() == v2 + 1, "same slot key: still one undo step")
	t.call("set_slot", 1)


func eq_int(a: int, b: int, msg: String) -> void:
	ok(a == b, "%s (got %d, expected %d)" % [msg, a, b])

# ---------------------------------------------------------------- performance

func test_perf() -> void:
	# 50 x 50 cells, a stroke across the whole map at 60 fps (size 2 and 6 cells)
	for r: float in [2.0, 6.0]:
		var t := _terrain(50)
		var ab := _brush(t, 1, 0.3, r)
		var a := Vector2(100, 2500)
		var b := Vector2(4900, 2600)
		var frames := 90
		ab.begin(a)
		var worst := 0.0
		var total := 0.0
		for i in range(1, frames + 1):
			var t0 := Time.get_ticks_usec()
			ab.move_to(a.lerp(b, float(i) / frames))
			ab.tick(1.0 / 60.0)
			t.flush()
			var ms := (Time.get_ticks_usec() - t0) / 1000.0
			worst = maxf(worst, ms)
			total += ms
		ab.finish()
		print("PERF terrain airbrush 50x50 cells, r = %.0f cells, 1.5 s stroke across the map at 60 fps: avg %.2f ms · worst %.2f ms per frame (paint + write-back + chunk upload)" % [r, total / frames, worst])
		ok(worst < 12.0, "no stall on a 50x50 map (worst frame %.2f ms)" % worst)
		t.queue_free()
	# spec bench: 200 x 200 cells, r = 12 cells, 600 frames of fast motion
	var big := _terrain(200)
	var ab2 := _brush(big, 3, 0.3, 12.0)
	var pts := PackedVector2Array()
	for i in 601:
		pts.append(Vector2(1500 + i * 28.0, 10000 + sin(i * 0.05) * 4000.0))
	ab2.begin(pts[0])
	var t1 := Time.get_ticks_usec()
	var worst2 := 0.0
	for i in range(1, 601):
		var t2 := Time.get_ticks_usec()
		ab2.move_to(pts[i])
		ab2.tick(1.0 / 60.0)
		worst2 = maxf(worst2, (Time.get_ticks_usec() - t2) / 1000.0)
	var avg := (Time.get_ticks_usec() - t1) / 1000.0 / 600.0
	ab2.finish()
	print("PERF terrain airbrush 200x200 cells, r = 12 cells, 600 frames fast drag: avg %.2f ms · worst %.2f ms per frame (paint + write-back) · %d dabs" % [avg, worst2, ab2.dabs])
	ok(avg <= 3.0, "big brush on a big map: <= 3 ms per frame on average (%.2f ms)" % avg)
	# very fast (up to ~12000 px/s) single pass: faint by design (time-based deposit), but present
	ok(w(big, 3, pts[300]) > 0.05, "the fast stroke painted (%.3f)" % w(big, 3, pts[300]))
	big.queue_free()
