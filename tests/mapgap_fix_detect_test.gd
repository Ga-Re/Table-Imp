extends Node
## Wave 8 review fixes (KEY mapgap-fix): grid detection must not take floor patterns for a grid, and must not
## report small grids at twice their size.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/mapgap_fix_detect_test.gd
## Findings (docs/reports/fix-input/w8-mapgap.md):
##   #1 gridless bricks / tiles / parquet were "detected" with full confidence and auto-applied
##      → bricks, staggered or not, parquet, planks: never "known"; brick bonds / parquet below MEDIUM where the
##        joints alternate; straight tile seams in both directions (geometrically a grid) at most "check" (note tiles)
##   #6 grids below MIN_CELL (25 / 30 / 36 px) were reported as 50 / 60 / 72 px "check"
##      → the true size (note "small", capped at "check"), never the multiple
## Gridded pictures with furniture drawn over the grid, void areas or bricks / tiles under the grid stay correct.
## Library: the note is stored (meta.grid_note) and grid_status passes it on; detector VERSION 3 re-detects v2 items.

const Pics := preload("res://tests/mapgap_detect_test.gd")

var failures := 0
var rng := RandomNumberGenerator.new()
var rows: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	rng.seed = 42
	await Library.wait_idle()
	_negatives()
	_small()
	_positives()
	_library_note()
	print("| Picture | Size | Truth | Detected px | Confidence | Level | Note | Time |")
	print("|---|---|---|---|---|---|---|---|")
	for r: Array in rows:
		print("| " + " | ".join(PackedStringArray(r.map(func(x: Variant) -> String: return str(x)))) + " |")
	print("mapgap_fix_detect_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ generators (gridless floors)

func _fill(img: Image, x0: int, y0: int, w: int, h: int, c: Color) -> void:
	var r := Rect2i(x0, y0, w, h).intersection(Rect2i(0, 0, img.get_width(), img.get_height()))
	if r.size.x > 0 and r.size.y > 0:
		img.fill_rect(r, c)


func _base(w: int, h: int, c: Color) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return img


func _jit(c: Color, amt: float) -> Color:
	var d := rng.randf_range(-amt, amt)
	return Color(clampf(c.r + d, 0, 1), clampf(c.g + d, 0, 1), clampf(c.b + d, 0, 1))


## bricks bw × bh with mortar m; every other row shifted by half a brick when `stagger`
func bricks(w: int, h: int, bw: int, bh: int, m: int, stagger := true) -> Image:
	var img := _base(w, h, Color(0.3, 0.27, 0.25))
	var row := 0
	var y := 0
	while y < h:
		var x := -((bw / 2) if (stagger and row % 2 == 1) else 0)
		while x < w:
			_fill(img, x + m / 2, y + m / 2, bw - m, bh - m, _jit(Color(0.62, 0.35, 0.28), 0.08))
			x += bw
		y += bh
		row += 1
	return img


## square tiles t px with seam s (each tile its own shade)
func tiles(w: int, h: int, t: int, s: int, seam: Color = Color(0.25, 0.25, 0.25)) -> Image:
	var img := _base(w, h, seam)
	for yy in range(0, h, t):
		for xx in range(0, w, t):
			_fill(img, xx + s, yy + s, t - s, t - s, _jit(Color(0.6, 0.6, 0.58), 0.06))
	return img


## blocks of b px, each of 4 planks, horizontal and vertical in a checkerboard
func parquet(w: int, h: int, b: int) -> Image:
	var img := _base(w, h, Color(0.2, 0.12, 0.06))
	for by in range(0, h, b):
		for bx in range(0, w, b):
			var horiz := ((bx / b) + (by / b)) % 2 == 0
			for k in 4:
				if horiz:
					_fill(img, bx + 1, by + k * b / 4 + 1, b - 2, b / 4 - 2, _jit(Color(0.6, 0.42, 0.25), 0.06))
				else:
					_fill(img, bx + k * b / 4 + 1, by + 1, b / 4 - 2, b - 2, _jit(Color(0.6, 0.42, 0.25), 0.06))
	return img


## planks of height ph, random lengths
func planks(w: int, h: int, ph: int) -> Image:
	var img := _base(w, h, Color(0.2, 0.13, 0.08))
	var y := 0
	while y < h:
		var x := -rng.randi_range(0, 300)
		while x < w:
			var l := rng.randi_range(180, 520)
			_fill(img, x + 2, y + 2, l - 3, ph - 3, _jit(Color(0.55, 0.38, 0.22), 0.07))
			x += l
		y += ph
	return img


## grid lines (cell, offset, thickness, colour with alpha) over a picture
func grid_over(img: Image, cell: float, off: Vector2, thick: int, col: Color) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var ov := Image.create(w, h, false, Image.FORMAT_RGBA8)
	ov.fill(Color(0, 0, 0, 0))
	var x := off.x
	while x < w:
		_fill(ov, int(roundf(x)) - thick / 2, 0, thick, h, col)
		x += cell
	var y := off.y
	while y < h:
		_fill(ov, 0, int(roundf(y)) - thick / 2, w, thick, col)
		y += cell
	img.blend_rect(ov, Rect2i(0, 0, w, h), Vector2i.ZERO)
	return img

# ================================================================ cases

func _run(name: String, img: Image, truth: float) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var r := LibGridDetect.detect(img)
	var ms := Time.get_ticks_msec() - t0
	var conf := float(r.get("confidence", 0.0)) if bool(r.get("ok", false)) else 0.0
	r["level"] = LibGridDetect.level(conf)
	rows.append([name, "%d×%d" % [img.get_width(), img.get_height()], str(truth) if truth > 0.0 else "–",
		("%.2f" % float(r.get("px", 0.0))) if bool(r.get("ok", false)) else "–", "%.2f" % conf, r["level"], str(r.get("note", "")), "%d ms" % ms])
	return r


func _negatives() -> void:
	# brick bonds and parquet: the joints alternate from row to row → never a grid (below MEDIUM)
	for spec: Array in [["bricks 120×60 (reviewer: 60 px known)", bricks(2400, 1800, 120, 60, 4)],
			["bricks 140×70 (reviewer: 70 px known)", bricks(2800, 2100, 140, 70, 6)],
			["bricks 100×100 staggered", bricks(2400, 1800, 100, 100, 4)]]:
		var r := _run(spec[0], spec[1], 0.0)
		check(float(r.get("confidence", 0.0)) < LibGridDetect.MEDIUM, "%s: below MEDIUM (%.3f)" % [spec[0], float(r.get("confidence", 0.0))])
		check(str(r.get("note", "")) == "stagger" or float(r.get("confidence", 0.0)) < 0.35, "%s: note stagger (%s)" % [spec[0], str(r.get("note", ""))])
	# straight continuous seams in both directions = geometrically a square grid: at most "check", with the note
	for spec2: Array in [["tiles 64 (reviewer: known)", tiles(2400, 1800, 64, 3)],
			["faint tiles 50 (reviewer: known)", tiles(2000, 1500, 50, 2, Color(0.45, 0.45, 0.44))],
			["tiles 200 (reviewer: known)", tiles(3000, 2000, 200, 4)],
			["parquet 120 (reviewer: 60 px known)", parquet(2400, 1800, 120)]]:
		var r2 := _run(spec2[0], spec2[1], 0.0)
		check(float(r2.get("confidence", 0.0)) < LibGridDetect.HIGH, "%s: never known (%.3f)" % [spec2[0], float(r2.get("confidence", 0.0))])
		if float(r2.get("confidence", 0.0)) >= LibGridDetect.MEDIUM:
			check(str(r2.get("note", "")) == "tiles", "%s: 'check' carries the tiles note (%s)" % [spec2[0], str(r2.get("note", ""))])
	for spec3: Array in [["bricks 90×45 not staggered", bricks(2400, 1800, 90, 45, 4, false)], ["planks 45", planks(2400, 1800, 45)], ["planks 70", planks(2400, 1800, 70)]]:
		var r3 := _run(spec3[0], spec3[1], 0.0)
		check(float(r3.get("confidence", 0.0)) < LibGridDetect.HIGH, "%s: never known (%.3f)" % [spec3[0], float(r3.get("confidence", 0.0))])


func _small() -> void:
	for spec: Array in [[25.0, 1500, 1000, 1], [30.0, 1500, 1050, 2], [36.0, 1800, 1260, 2], [20.0, 1200, 900, 1]]:
		var cell: float = spec[0]
		var img := grid_over(_base(int(spec[1]), int(spec[2]), Color(0.6, 0.55, 0.45)), cell, Vector2(5, 9), int(spec[3]), Color(0, 0, 0, 0.6))
		var r := _run("grid %d px (small)" % int(cell), img, cell)
		var px := float(r.get("px", 0.0))
		var lvl := str(r["level"])
		check(lvl == "estimated" or absf(px - cell) / cell < 0.01, "%d px grid: true size or estimated, never the multiple (px %.2f, %s)" % [int(cell), px, lvl])
		check(lvl != "known", "%d px grid: small cells at most 'check' (%s)" % [int(cell), lvl])
		if lvl == "check":
			check(str(r.get("note", "")) == "small", "%d px: note small" % int(cell))


func _positives() -> void:
	# a real grid over tiles / bricks (not on their seams), the reviewer's positive cases: still found
	var t70 := _run("grid 140 over tiles 70", grid_over(tiles(2800, 2100, 70, 2, Color(0.4, 0.4, 0.4)), 140.0, Vector2(37, 11), 3, Color(0, 0, 0, 0.6)), 140.0)
	check(str(t70["level"]) == "known" and absf(float(t70["px"]) - 140.0) < 0.7, "grid over tiles 70: known 140 (%s %.2f)" % [t70["level"], float(t70.get("px", 0))])
	var b70 := _run("grid 140 over bricks 70×35", grid_over(bricks(2800, 2100, 70, 35, 3), 140.0, Vector2(37, 11), 3, Color(0, 0, 0, 0.55)), 140.0)
	# (its profile confidence depends on the brick shades – pre-existing, between 0 and 0.52; the structure check
	# must not be what lowers it: continuous drawn lines over bricks are no "stagger")
	check(absf(float(b70["px"]) - 140.0) < 0.7 and str(b70.get("note", "")).is_empty(), "grid over bricks: 140, no pattern note (%s, %s)" % [b70["level"], str(b70.get("note", ""))])
	# furniture drawn OVER the grid (opaque rectangles cover parts of many lines)
	var img := Pics.make(2400, 1800, 100.0, Vector2(30, 40), {"texture": true, "alpha": 0.7, "thick": 2})
	for i in 45:
		var sz := Vector2i(rng.randi_range(80, 260), rng.randi_range(80, 260))
		_fill(img, rng.randi_range(0, 2400), rng.randi_range(0, 1800), sz.x, sz.y, _jit(Color(0.35, 0.25, 0.18), 0.15))
	var f := _run("grid 100 + 45 pieces of furniture over it", img, 100.0)
	check(str(f["level"]) == "known" and absf(float(f["px"]) - 100.0) < 0.5, "furniture over the grid: still known 100 (%s, %.2f, note %s, %s)" % [f["level"], float(f.get("px", 0)), str(f.get("note", "")), str(f.get("structure", {}))])
	# a dungeon: grid only in the rooms, black void around them (35 %)
	var d := Pics.make(2400, 1800, 70.0, Vector2(20, 50), {"noise": 0.25})
	_fill(d, 0, 0, 2400, 380, Color.BLACK)
	_fill(d, 0, 0, 520, 1800, Color.BLACK)
	_fill(d, 1500, 1100, 900, 700, Color.BLACK)
	var dv := _run("grid 70, rooms in black void", d, 70.0)
	check(str(dv["level"]) == "known" and absf(float(dv["px"]) - 70.0) < 0.5, "void around the rooms: still known 70 (%s, note %s, %s)" % [dv["level"], str(dv.get("note", "")), str(dv.get("structure", {}))])


## The note reaches the library item and grid_status; a v2 detection is re-run (VERSION 3).
func _library_note() -> void:
	check(LibGridDetect.VERSION >= 3, "detector version bumped (old v2 results are re-detected)")
	var it := Library.create_item("image", "Tile floor", {"category": "map_image", "meta": {"w": 2400, "h": 1800, "grid_px": 100.0, "grid_source": "estimated", "grid_guess": true}})
	var live := Library.get_item(str(it["id"]))
	Library.apply_grid_detection(live, {"ok": true, "px": 64.0, "origin": Vector2(1, 1), "confidence": 0.59, "note": "tiles"})
	var st := MapProps.grid_status(live)
	check(str(st["state"]) == "check" and str(st.get("note", "")) == "tiles", "tiles note kept in the library (%s)" % str(st))
	Library.apply_grid_detection(live, {"ok": true, "px": 60.0, "origin": Vector2(1, 1), "confidence": 0.3, "note": "stagger"})
	st = MapProps.grid_status(live)
	check(str(st["state"]) == "estimated" and str(st.get("note", "")) == "stagger" and absf(float(st["px"]) - 64.0) < 0.01, "pattern: estimated, earlier value kept as the estimate (%s)" % str(st))
	Library.apply_grid_detection(live, {"ok": true, "px": 70.0, "origin": Vector2(3, 4), "confidence": 0.9, "note": ""})
	st = MapProps.grid_status(live)
	check(str(st["state"]) == "detected" and str(st.get("note", "")).is_empty(), "a clean detection clears the note (%s)" % str(st))
	live["meta"]["grid_detect_v"] = 2
	check(Library.needs_grid_detection(str(it["id"])), "a v2 result is detected again")
