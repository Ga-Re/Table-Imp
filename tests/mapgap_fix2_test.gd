extends Node
## Wave 8 review round 2 (KEY mapgap-fix), regression tests for docs/reports/fix-input/w8-mapgap.md (round 2):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/mapgap_fix2_test.gd
##  #1  corridor pictures (≤ 3 cells on the short side, first line close to the edge): the short axis is fitted with
##      the period of the long one (2 lines are enough) → the true crossing, no invented y = 0; a picture with lines
##      in one direction only is never applied (below MEDIUM, note "axis"); end to end through the editor
##  #2  ⅓ / ¼ running bond, flagstones and parquet: a floor pattern (below MEDIUM, note "stagger"), never applied;
##      a grid drawn only in the middle of the picture, a grid with furniture over it, tiles: unchanged
##  #3  hex grids (pointy-top rows / flat-top columns) are recognised: note hex_h / hex_v, the hex size and the
##      lattice position (checked against MapGeo); the texts are neutral; Map tab "Use hex grid" (one undo step)
##  #4  library detail grid row: an unknown cell size is an empty field with the placeholder "unknown" (no 0.0),
##      "detecting the grid …" only while a detection runs; no poster / unreadable file say so; a cleared value is
##      detected again; Enter on an estimate confirms it, leaving the field unchanged stores nothing; the video
##      detail shows one grid row (no second "0 px" spin box)

const T := preload("res://tests/mapgap_fix_detect_test.gd")

var failures := 0
var g: Node                 # generators of mapgap_fix_detect_test (bricks, tiles, parquet, grid_over …)
var rng := RandomNumberGenerator.new()
var ed: MapEditorView
var rows: Array = []
var _toasts: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	rng.seed = 7
	g = T.new()
	g.rng.seed = 42
	await Library.wait_idle()
	App.toast_requested.connect(func(t: String, k: String) -> void: _toasts.append("%s: %s" % [k, t]))
	_corridor_detect()
	_patterns_detect()
	_hex_detect()
	_large_detect()
	_texts()
	ed = MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("R2", 1000, 800))
	ed.show_map_properties()
	await get_tree().process_frame
	await _corridor_e2e()
	await _bond_e2e()
	await _hex_e2e()
	ed.queue_free()
	await get_tree().process_frame
	await _library_row()
	g.free()
	print("| Picture | Size | Truth | Detected px | Origin | Confidence | Level | Note | Time |")
	print("|---|---|---|---|---|---|---|---|---|")
	for r: Array in rows:
		print("| " + " | ".join(PackedStringArray(r.map(func(x: Variant) -> String: return str(x)))) + " |")
	print("mapgap_fix2_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ generators

func _base(w: int, h: int) -> Image:
	return g._base(w, h, Color(0.6, 0.55, 0.45))


## running bond: bricks bw × bh, each row shifted by `shift` px more (⅓ bond: bw 120, shift 40)
func bond(w: int, h: int, bw: int, bh: int, shift: int, m: int) -> Image:
	var img: Image = g._base(w, h, Color(0.3, 0.27, 0.25))
	var row := 0
	var y := 0
	while y < h:
		var x := -((row * shift) % bw)
		while x < w:
			g._fill(img, x + m / 2, y + m / 2, bw - m, bh - m, _jit(Color(0.62, 0.35, 0.28), 0.08))
			x += bw
		y += bh
		row += 1
	return img


## flagstones: random slabs 1–3 units wide / high on a u lattice (seams on the lattice, but not continuous)
func slabs(w: int, h: int, u: int) -> Image:
	var img: Image = g._base(w, h, Color(0.22, 0.21, 0.2))
	var gw := w / u + 1
	var gh := h / u + 1
	var used := PackedByteArray()
	used.resize(gw * gh)
	for gy in gh:
		for gx in gw:
			if used[gy * gw + gx] != 0:
				continue
			var sw := mini(rng.randi_range(1, 3), gw - gx)
			var sh := mini(rng.randi_range(1, 3), gh - gy)
			for yy in sh:
				for xx in sw:
					if used[(gy + yy) * gw + gx + xx] != 0:
						sw = mini(sw, xx)
			sw = maxi(1, sw)
			for yy in sh:
				for xx in sw:
					used[(gy + yy) * gw + gx + xx] = 1
			g._fill(img, gx * u + 2, gy * u + 2, sw * u - 4, sh * u - 4, _jit(Color(0.58, 0.56, 0.52), 0.07))
	return img


func _jit(c: Color, a: float) -> Color:
	var d := rng.randf_range(-a, a)
	return Color(clampf(c.r + d, 0, 1), clampf(c.g + d, 0, 1), clampf(c.b + d, 0, 1))


## a grid drawn only in the middle half of a noisy parchment picture
func partial_grid(w: int, h: int, cell: float, off: Vector2) -> Image:
	var img: Image = g._base(w, h, Color(0.8, 0.72, 0.55))
	for k in 30000:
		g._fill(img, rng.randi_range(0, w - 4), rng.randi_range(0, h - 4), 4, 4, _jit(Color(0.75, 0.68, 0.5), 0.12))
	var inner := Rect2i(w / 4, h / 4, w / 2, h / 2)
	g._fill(img, inner.position.x, inner.position.y, inner.size.x, inner.size.y, Color(0.55, 0.5, 0.42))
	var x := off.x
	while x < w:
		if x >= inner.position.x and x < inner.end.x:
			g._fill(img, int(x), inner.position.y, 2, inner.size.y, Color(0.1, 0.1, 0.1))
		x += cell
	var y := off.y
	while y < h:
		if y >= inner.position.y and y < inner.end.y:
			g._fill(img, inner.position.x, int(y), inner.size.x, 2, Color(0.1, 0.1, 0.1))
		y += cell
	return img


## only vertical lines (every `cell` px from `x0`)
func vlines(w: int, h: int, cell: float, x0: float) -> Image:
	var img := _base(w, h)
	var x := x0
	while x < w:
		g._fill(img, int(roundf(x)) - 1, 0, 3, h, Color(0.1, 0.1, 0.1))
		x += cell
	return img


## a hex grid drawn from the app's own lattice (MapProps.hex_outlines): {type, px, offset}
func hexpic(w: int, h: int, type: String, px: float, off: Vector2) -> Image:
	var img := _base(w, h)
	var dark := Color(0.15, 0.13, 0.1)
	for poly: PackedVector2Array in MapProps.hex_outlines(Rect2(0, 0, w, h), px, off, type, 100000):
		for i in poly.size() - 1:
			var a := poly[i]
			var b := poly[i + 1]
			var n := maxi(1, int(ceil(a.distance_to(b))))
			for k in n + 1:
				var p := a.lerp(b, float(k) / n)
				for d: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1)]:
					var q := Vector2i(int(floor(p.x)), int(floor(p.y))) + d
					if q.x >= 0 and q.y >= 0 and q.x < w and q.y < h:
						img.set_pixelv(q, dark)
	return img

# ================================================================ helpers

func _run(name: String, img: Image, truth: float) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var r := LibGridDetect.detect(img)
	var ms := Time.get_ticks_msec() - t0
	var conf := float(r.get("confidence", 0.0)) if bool(r.get("ok", false)) else 0.0
	r["level"] = LibGridDetect.level(conf)
	var o: Vector2 = r.get("origin", Vector2.ZERO)
	rows.append([name, "%d×%d" % [img.get_width(), img.get_height()], str(truth) if truth > 0.0 else "–",
		("%.2f" % float(r.get("px", 0.0))) if bool(r.get("ok", false)) else "–", "%.1f / %.1f" % [o.x, o.y], "%.2f" % conf, r["level"], str(r.get("note", "")), "%d ms" % ms])
	return r


## distance of a detected crossing from the true lattice (square, mod cell)
func _o_err(o: Vector2, truth: Vector2, cell: float) -> float:
	return Vector2(fposmod(o.x - truth.x + cell / 2, cell) - cell / 2, fposmod(o.y - truth.y + cell / 2, cell) - cell / 2).length()


## worst distance of hex centres of grid `a` from the nearest centre of grid `b` (same lattice → ~0)
func _hex_err(a: Dictionary, b: Dictionary, area: Rect2) -> float:
	var worst := 0.0
	for cy in range(1, 6):
		for cx in range(1, 6):
			var c := MapGeo.cell_center(Vector2i(cx, cy), a)
			if not area.has_point(c):
				continue
			var nb := MapGeo.cell_center(MapGeo.cell_of(c, b), b)
			worst = maxf(worst, c.distance_to(nb))
	return worst


func _find(n: Node, pred: Callable) -> Array:
	var out: Array = []
	for c in n.get_children():
		if pred.call(c):
			out.append(c)
		out.append_array(_find(c, pred))
	return out


func _import(img: Image, file: String, name: String) -> String:
	var path := OS.get_user_data_dir().path_join("mapgap_fix2").path_join(file)
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	var it := Library.import_file(path, {"category": "map_image", "name": name})
	return str(it.get("id", ""))


func _wait(id: String) -> void:
	for i in 900:
		if not Library.is_detecting_grid(id) and not Library.needs_grid_detection(id):
			break
		await get_tree().process_frame

# ================================================================ #1 corridor

func _corridor_detect() -> void:
	for spec: Array in [["corridor 30×3 cells (reviewer: y 11 px off)", 4200, 420, 140.0, 3],
			["bridge 20×3 cells of 256 px", 5120, 768, 256.0, 3],
			["tiny 4×3 cells", 560, 420, 140.0, 2],
			["corridor 30×2 cells", 4200, 280, 140.0, 3],
			["tall corridor 3×30 cells", 420, 4200, 140.0, 3]]:
		var cell: float = spec[3]
		var truth := Vector2(37, 11) if int(spec[1]) > int(spec[2]) else Vector2(11, 37)
		var img: Image = g.grid_over(_base(int(spec[1]), int(spec[2])), cell, truth, int(spec[4]), Color(0, 0, 0, 0.6))
		var r := _run(spec[0], img, cell)
		var lvl := str(r["level"])
		check(absf(float(r.get("px", 0.0)) - cell) < 0.7, "%s: cell size %.2f" % [spec[0], float(r.get("px", 0.0))])
		if lvl != "estimated":
			# applied (check / known) → the crossing must be measured, never made up
			check(_o_err(r["origin"], truth, cell) < 1.5, "%s: applied (%s) with the true crossing (%s)" % [spec[0], lvl, str(r["origin"])])
		check(lvl == "known", "%s: both axes measured → known (%s %.3f)" % [spec[0], lvl, float(r.get("confidence", 0.0))])
	# lines in one direction only: nothing to measure across → never applied, note "axis"
	var one := _run("vertical lines only, 100 px", vlines(2000, 1500, 100.0, 37.0), 0.0)
	check(float(one.get("confidence", 1.0)) < LibGridDetect.MEDIUM, "one direction only: below MEDIUM (%.3f)" % float(one.get("confidence", 0.0)))
	check(str(one.get("note", "")) in ["axis", "tiles"], "one direction only: note axis (%s)" % str(one.get("note", "")))


func _corridor_e2e() -> void:
	var aid := _import(g.grid_over(_base(4200, 420), 140.0, Vector2(37, 11), 3, Color(0, 0, 0, 0.6)), "corridor.png", "Corridor 30x3")
	await _wait(aid)
	ed.load_doc(Model.map("Corridor", 1000, 800))
	await get_tree().process_frame
	ed.map_panel.set_background(aid)
	await _wait(aid)
	await get_tree().process_frame
	var st := MapProps.grid_status(Library.get_item(aid))
	check(str(st["state"]) == "detected" and _o_err(st["origin"], Vector2(37, 11), 140.0) < 1.5, "corridor item: detected through 37/11 (%s)" % str(st))
	var off := Store.v2(ed.doc["grid"]["offset"])
	check(absf(Store.f(ed.doc["grid"]["px"]) - 140.0) < 0.5 and _o_err(off, Vector2(37, 11), 140.0) < 1.5, "corridor map grid on the picture's lines (px %s, offset %s)" % [str(ed.doc["grid"]["px"]), str(off)])

# ================================================================ #2 bonds / flagstones

func _patterns_detect() -> void:
	for spec: Array in [["bricks ⅓ bond 120×40 (reviewer: check)", bond(2400, 1800, 120, 40, 40, 4)],
			["bricks ¼ bond 160×40 (reviewer: check)", bond(2400, 1800, 160, 40, 40, 4)],
			["bricks ⅓ bond 150×50 (reviewer: check)", bond(2400, 1800, 150, 50, 50, 4)],
			["bricks ½ bond 120×60", bond(2400, 1800, 120, 60, 60, 4)],
			["flagstones on a 50 lattice (reviewer: check)", slabs(2400, 1800, 50)],
			["flagstones on a 100 lattice (reviewer: check)", slabs(2400, 1800, 100)],
			["parquet 120 (was: check, tiles)", g.parquet(2400, 1800, 120)]]:
		var r := _run(spec[0], spec[1], 0.0)
		check(float(r.get("confidence", 0.0)) < LibGridDetect.MEDIUM, "%s: never applied (%.3f %s)" % [spec[0], float(r.get("confidence", 0.0)), str(r.get("structure", {}))])
		check(str(r.get("note", "")) == "stagger", "%s: note stagger (%s)" % [spec[0], str(r.get("note", ""))])
	# positives stay: a grid drawn only in the middle (present 0.26 in long runs), furniture over a grid, tiles
	var pg := _run("grid 100 only in the middle, parchment border", partial_grid(2400, 1800, 100.0, Vector2(37, 11)), 100.0)
	check(str(pg["level"]) == "known" and _o_err(pg["origin"], Vector2(37, 11), 100.0) < 1.5, "partial grid: still known (%s %s)" % [pg["level"], str(pg.get("structure", {}))])
	var t := _run("tiles 64 (straight seams)", g.tiles(2400, 1800, 64, 3), 0.0)
	check(str(t["level"]) == "check" and str(t.get("note", "")) == "tiles", "tiles: still 'check' + tiles note (%s %s)" % [t["level"], str(t.get("note", ""))])


func _bond_e2e() -> void:
	var aid := _import(bond(2400, 1800, 120, 40, 40, 4), "bond.png", "Cellar bricks third bond")
	ed.load_doc(Model.map("Bond", 1000, 800))
	await get_tree().process_frame
	_toasts.clear()
	ed.map_panel.set_background(aid)
	var grid0: Dictionary = (ed.doc["grid"] as Dictionary).duplicate(true)
	await _wait(aid)
	await get_tree().process_frame
	var st := MapProps.grid_status(Library.get_item(aid))
	check(str(st["state"]) == "estimated" and str(st.get("note", "")) == "stagger", "bond item: estimated, stagger (%s)" % str(st))
	check(str(ed.doc["grid"]) == str(grid0), "bond: the map grid is not changed by the detection (%s → %s)" % [str(grid0), str(ed.doc["grid"])])
	check(not str(_toasts).contains("floor tiles"), "bond: no 'floor tiles' toast (%s)" % str(_toasts))

# ================================================================ #3 hex

func _hex_detect() -> void:
	for spec: Array in [["hex rows (pointy-top) 100 px", 2000, 1500, "hex_h", 100.0, Vector2(23, 31)],
			["hex rows (pointy-top) 70 px", 2100, 1400, "hex_h", 70.0, Vector2(5, 12)],
			["hex columns (flat-top) 100 px", 2000, 1500, "hex_v", 100.0, Vector2(40, 7)],
			["hex columns (flat-top) 140 px", 2800, 2100, "hex_v", 140.0, Vector2(11, 60)]]:
		var type: String = spec[3]
		var px: float = spec[4]
		var truth := {"type": type, "px": px, "offset": [spec[5].x, spec[5].y]}
		var r := _run(spec[0], hexpic(int(spec[1]), int(spec[2]), type, px, spec[5]), px)
		check(str(r.get("note", "")) == type, "%s: recognised as %s (%s %s)" % [spec[0], type, str(r.get("note", "")), str(r.get("structure", {}))])
		check(absf(float(r.get("px", 0.0)) - px) / px < 0.01, "%s: hex size %.2f" % [spec[0], float(r.get("px", 0.0))])
		check(float(r.get("confidence", 1.0)) < LibGridDetect.MEDIUM, "%s: a square grid is never applied" % spec[0])
		if str(r.get("note", "")) == type:
			var o: Vector2 = r["origin"]
			var det := {"type": type, "px": float(r["px"]), "offset": [o.x, o.y]}
			var err := _hex_err(det, truth, Rect2(0, 0, int(spec[1]), int(spec[2])))
			check(err < 1.5, "%s: lattice position (worst centre error %.2f px)" % [spec[0], err])
	# bricks are not hexes (½ bond and the 100 × 100 bond have the same stagger)
	for spec2: Array in [["bricks 100×100", g.bricks(2400, 1800, 100, 100, 4)], ["bricks 120×60", g.bricks(2400, 1800, 120, 60, 4)]]:
		var b := _run(spec2[0] + " (not hex)", spec2[1], 0.0)
		check(not str(b.get("note", "")).begins_with("hex"), "%s: not a hex grid (%s)" % [spec2[0], str(b.get("note", ""))])
	# the library keeps the hex size as the estimate (replaces the importer's size guess) and says so
	var it := {"meta": {"grid_px": 100.0, "grid_source": "estimated", "grid_guess": true}}
	Library.apply_grid_detection(it, {"ok": true, "px": 70.0, "origin": Vector2(5, 12), "confidence": 0.3, "note": "hex_h"})
	var st := MapProps.grid_status(it)
	check(str(st["state"]) == "estimated" and absf(float(st["px"]) - 70.0) < 0.01 and MapProps.item_hex_type(it) == "hex_h", "library: hex size is the estimate, type kept (%s)" % str(st))


## (r2, round-1 limit "grids above 400 px are not detected") cells up to MAX_CELL 640 px; a period above LARGE_CELL
## is never a multiple of a fully drawn finer grid; a repeating big texture tile is no grid
func _large_detect() -> void:
	const Pics := preload("res://tests/mapgap_detect_test.gd")
	check(LibGridDetect.MAX_CELL >= 600.0, "large cells allowed (MAX_CELL %.0f)" % LibGridDetect.MAX_CELL)
	for spec: Array in [[512.0, 5120, 3584, 4], [600.0, 4800, 3600, 4], [450.0, 4500, 3150, 3]]:
		var cell: float = spec[0]
		var r := _run("grid %d px (large)" % int(cell), Pics.make(int(spec[1]), int(spec[2]), cell, Vector2(37, 11), {"texture": true, "alpha": 0.6, "thick": int(spec[3]), "seed": 5}), cell)
		check(str(r["level"]) == "known" and absf(float(r.get("px", 0.0)) - cell) < 1.0 and _o_err(r["origin"], Vector2(37, 11), cell) < 2.0, "%d px grid: known, exact (%s %.2f %s)" % [int(cell), r["level"], float(r.get("px", 0.0)), str(r.get("origin", ""))])
	var tile := Pics.make(500, 500, 0, Vector2.ZERO, {"texture": true, "tex_freq": 0.02, "seed": 9})
	var big := Image.create(5000, 3500, false, Image.FORMAT_RGB8)
	for y in range(0, 3500, 500):
		for x in range(0, 5000, 500):
			big.blit_rect(tile, Rect2i(0, 0, 500, 500), Vector2i(x, y))
	var t := _run("repeating 500 px texture tile, no lines", big, 0.0)
	check(float(t.get("confidence", 0.0)) < LibGridDetect.MEDIUM, "a repeating 500 px texture is no grid (%.2f)" % float(t.get("confidence", 0.0)))
	var heavy := Pics.make(3000, 2400, 120.0, Vector2(20, 30), {"thick": 2})
	var k := 20.0
	while k < 3000.0:
		g._fill(heavy, int(k) - 3, 0, 7, 2400, Color(0.1, 0.1, 0.1))
		k += 480.0
	k = 30.0
	while k < 2400.0:
		g._fill(heavy, 0, int(k) - 3, 3000, 7, Color(0.1, 0.1, 0.1))
		k += 480.0
	var hv := _run("120 px grid, heavy line every 4th (no 480 px)", heavy, 120.0)
	check(absf(float(hv.get("px", 0.0)) - 120.0) < 0.7, "heavy line every 4th cell: 120, not 480 (%.2f)" % float(hv.get("px", 0.0)))


func _texts() -> void:
	var stag := MapProps.grid_note_text("stagger")
	check(stag.contains("hex") and not stag.contains("not a grid"), "stagger text is neutral and points to hex grids (%s)" % stag)
	check(MapProps.grid_note_text("hex_h").contains("Hex (rows)") and MapProps.grid_note_text("hex_v").contains("Hex (columns)"), "hex texts name the grid type")
	check(not MapProps.grid_note_text("axis").is_empty(), "axis note has a text")
	var keys := PackedStringArray([stag, MapProps.grid_note_text("hex_h"), MapProps.grid_note_text("hex_v"), MapProps.grid_note_text("axis")])
	keys.append_array(PackedStringArray(["No poster frame to analyse yet – enter the cell size of the video.", "The picture file cannot be read – enter the cell size.",
		"No grid found in the picture – enter the cell size.", "Use hex grid", "unknown"]))
	I18n.setup("de")
	check(I18n.missing("de", keys).is_empty(), "German for the notes (%s)" % str(I18n.missing("de", keys)))
	I18n.setup("en")


func _hex_e2e() -> void:
	var off := Vector2(23, 31)
	var aid := _import(hexpic(2000, 1500, "hex_h", 100.0, off), "hexmap.png", "Hex island")
	await _wait(aid)
	ed.load_doc(Model.map("Hex", 1000, 800))
	await get_tree().process_frame
	ed.map_panel.set_background(aid)
	await _wait(aid)
	ed.map_panel.rebuild()
	await get_tree().process_frame
	check(MapProps.item_hex_type(Library.get_item(aid)) == "hex_h", "hex picture recognised in the library (%s)" % str(MapProps.grid_status(Library.get_item(aid))))
	check(str(ed.doc["grid"].get("type", "square")) == "square", "a hex picture never gets a square grid applied")
	var btn := ed.map_panel.find_child("UseHexGrid", true, false) as Button
	check(btn != null and btn.visible and not btn.disabled, "Map tab offers 'Use hex grid'")
	var v0 := ed.hist.ur.get_version()
	check(ed.map_panel.use_hex_grid(), "use_hex_grid applies")
	check(ed.hist.ur.get_version() == v0 + 1, "one undo step")
	var gd: Dictionary = ed.doc["grid"]
	check(str(gd["type"]) == "hex_h" and absf(Store.f(gd["px"]) - 100.0) < 1.0, "map grid: hex rows, 100 px (%s)" % str(gd))
	var bg := MapProps.background(ed.doc)
	var pos := Store.v2(bg.get("pos", [0, 0]))
	var truth := {"type": "hex_h", "px": 100.0, "offset": [off.x + pos.x, off.y + pos.y]}
	var err := _hex_err(gd, truth, Rect2(pos, Vector2(2000, 1500)))
	check(err < 1.5, "map hex grid lies on the picture's hexes (worst centre error %.2f px)" % err)
	ed.map_panel.rebuild()
	await get_tree().process_frame
	btn = ed.map_panel.find_child("UseHexGrid", true, false) as Button
	check(btn != null and not btn.visible, "button gone once the picture has its own value")
	ed.hist.undo()
	check(str(ed.doc["grid"].get("type", "square")) == "square" and Store.f(MapProps.background(ed.doc).get("ppc", 0.0)) == 0.0, "undo restores grid and picture")
	# rotated / stretched picture: refused (the lattice offset is in picture px)
	bg = MapProps.background(ed.doc)
	bg["rotation"] = 90.0
	check(not EdMapPanel.hex_possible(bg) and not ed.map_panel.use_hex_grid(), "rotated picture: refused")
	bg["rotation"] = 0.0
	bg["stretch"] = [1.2, 1.0]
	check(not EdMapPanel.hex_possible(bg), "stretched picture: refused")
	bg["stretch"] = [1.0, 1.0]

# ================================================================ #4 library detail grid row

func _row_state(row: Control) -> Dictionary:
	var edit := row.find_child("GridPx", true, false) as LineEdit
	var lbl := row.find_child("GridSource", true, false) as Label
	return {"text": edit.text if edit else "?", "placeholder": edit.placeholder_text if edit else "?", "label": lbl.text if lbl else "?",
		"spin": _find(row, func(n: Node) -> bool: return n is SpinBox).size()}


func _library_row() -> void:
	# video without a poster: nothing to analyse → no endless "detecting", says so, empty field
	var vid := Library.create_item("video", "No poster", {"category": "map_video", "meta": {"w": 1920, "h": 1080}})
	var vrow := LibDetail.grid_row(self, str(vid["id"]), true)
	add_child(vrow)
	await get_tree().process_frame
	var s := _row_state(vrow)
	check(not Library.is_detecting_grid(str(vid["id"])), "video without poster: nothing runs")
	check(not str(s["label"]).contains("detecting"), "video without poster: no endless 'detecting' (%s)" % str(s))
	check(str(s["label"]).contains("poster"), "video without poster: says there is no poster frame (%s)" % str(s))
	check(str(s["text"]).is_empty() and str(s["placeholder"]) == "unknown" and int(s["spin"]) == 0, "unknown: empty field, placeholder 'unknown', no 0.0 spin (%s)" % str(s))
	vrow.free()
	# the video detail has ONE grid row (was: a bare "0 px" spin box in the form + the row in the Video section)
	var det := LibDetail.new()
	add_child(det)
	det.show_items(PackedStringArray([str(vid["id"])]))
	await get_tree().process_frame
	var fields := _find(det, func(n: Node) -> bool: return n is LineEdit and n.name == "GridPx")
	var spins := _find(det, func(n: Node) -> bool: return n is SpinBox and (n as SpinBox).suffix.contains("px") and (n as SpinBox).value == 0.0)
	check(fields.size() == 1 and spins.is_empty(), "video detail: one grid row, no '0 px' spin box (%d rows, %d spins)" % [fields.size(), spins.size()])
	det.queue_free()
	await get_tree().process_frame
	# unreadable picture file
	var bad := Library.create_item("image", "Broken file", {"category": "map_image", "meta": {"w": 2000, "h": 1500}})
	bad["file"] = "does-not-exist.png"
	var brow := LibDetail.grid_row(self, str(bad["id"]), true)
	add_child(brow)
	for i in 300:
		if not Library.is_detecting_grid(str(bad["id"])):
			break
		await get_tree().process_frame
	await get_tree().process_frame
	s = _row_state(brow)
	check(Library.grid_detection_problem(str(bad["id"])) == "unreadable" and str(s["label"]).contains("cannot be read"), "unreadable file: says so (%s)" % str(s))
	brow.free()
	# a real picture: detected, then the user's value cleared → analysed again (not an unexplained "unknown")
	var aid := _import(g.grid_over(_base(1500, 1100), 100.0, Vector2(30, 40), 3, Color(0, 0, 0, 0.6)), "row.png", "Row picture")
	await _wait(aid)
	var live := Library.get_item(aid)
	LibDetail.set_user_grid(live, 72.0)
	Library.save_item(live)
	LibDetail.set_user_grid(live, 0.0)
	Library.save_item(live)
	check(Library.needs_grid_detection(aid), "a cleared value is detected again")
	var prow := LibDetail.grid_row(self, aid, false)
	add_child(prow)
	s = _row_state(prow)
	check(str(s["text"]).is_empty() and str(s["placeholder"]) == "unknown" and not str(s["label"]).contains("detecting"), "cleared, not analysed yet: empty field, no fake 'detecting' (%s)" % str(s))
	prow.free()
	Library.request_grid_detection(aid)
	await _wait(aid)
	prow = LibDetail.grid_row(self, aid, true)
	add_child(prow)
	s = _row_state(prow)
	check(str(s["text"]) == "100" and str(s["label"]).contains("detected"), "detected again: 100 (%s)" % str(s))
	# leaving the field unchanged stores nothing; Enter on an estimate confirms it
	var edit := prow.find_child("GridPx", true, false) as LineEdit
	edit.focus_exited.emit()
	check(str(MapProps.grid_status(Library.get_item(aid))["state"]) == "detected", "unchanged field: the detected value stays detected")
	prow.free()
	var est := Library.create_item("image", "Estimate", {"category": "map_image", "meta": {"w": 2000, "h": 1500, "grid_px": 100.0, "grid_source": "estimated", "grid_guess": true, "grid_detect_v": LibGridDetect.VERSION}})
	var erow := LibDetail.grid_row(self, str(est["id"]), false)
	add_child(erow)
	var e2 := erow.find_child("GridPx", true, false) as LineEdit
	check(e2.text == "100", "estimate shown as 100")
	e2.focus_exited.emit()
	check(str(MapProps.grid_status(Library.get_item(str(est["id"])))["state"]) == "estimated", "focus loss on an unchanged estimate stores nothing")
	e2.text_submitted.emit("100")
	check(str(MapProps.grid_status(Library.get_item(str(est["id"])))["state"]) == "file" and MapProps.item_ppc(Library.get_item(str(est["id"]))) == 100.0, "Enter confirms the estimate as the user's value")
	e2.text = "64"
	e2.text_submitted.emit("64")
	check(MapProps.item_ppc(Library.get_item(str(est["id"]))) == 64.0, "typed 64 stored")
	e2.text = ""
	e2.text_submitted.emit("")
	check(not (Library.get_item(str(est["id"]))["meta"] as Dictionary).has("grid_px") and Library.needs_grid_detection(str(est["id"])), "empty field removes the value (automatic again)")
	erow.free()
