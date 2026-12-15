extends Node
## Wave 8 (KEY mapgap): grid detection by image analysis (LibGridDetect) on generated pictures.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/mapgap_detect_test.gd
## Prints the accuracy table (copied into docs/reports/wave8-mapgap.md) and checks:
##   * gridded pictures (70/100/140/256 px, offsets, thin/thick/dashed/faint/light lines, noise, JPEG + blur,
##     textured floors, non-square sizes) → cell size within 0.5 %, origin within 2 px, confidence >= HIGH
##     (faint / heavily degraded ones at least MEDIUM)
##   * textured floors WITHOUT a grid → never HIGH (and below MEDIUM)
##   * Library integration: import of a gridded PNG fills meta {grid_px, grid_origin, grid_confidence,
##     grid_source "detected"}; a gridless picture keeps the estimate (grid_source "estimated"); lazy
##     detection of an old item; MapProps status helpers.

var failures := 0
var rows: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await Library.wait_idle()
	_cases()
	await _library()
	_print_table()
	print("mapgap_detect_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ picture generator

## opts: bg Color, line Color, alpha, thick, dash (0 = solid), texture (noise floor), noise (fine grain 0..1),
##       jpeg (quality, 0 = none), blur (bool), seed
static func make(w: int, h: int, cell: float, off: Vector2, opts: Dictionary = {}) -> Image:
	var img: Image
	var sd := int(opts.get("seed", 7))
	if bool(opts.get("texture", false)):
		var nz := FastNoiseLite.new()
		nz.seed = sd
		nz.frequency = float(opts.get("tex_freq", 0.012))
		nz.fractal_octaves = 5
		img = nz.get_image(w, h)
		img.convert(Image.FORMAT_RGBA8)
		# tint like a stone floor
		var tint := Image.create(w, h, false, Image.FORMAT_RGBA8)
		tint.fill(Color(0.45, 0.38, 0.28, 0.45))
		img.blend_rect(tint, Rect2i(0, 0, w, h), Vector2i.ZERO)
	else:
		img = Image.create(w, h, false, Image.FORMAT_RGBA8)
		img.fill(opts.get("bg", Color(0.62, 0.57, 0.48)))
	var grain := float(opts.get("noise", 0.0))
	if grain > 0.0:
		var nz2 := FastNoiseLite.new()
		nz2.seed = sd + 1
		nz2.noise_type = FastNoiseLite.TYPE_VALUE
		nz2.frequency = 0.9
		nz2.fractal_type = FastNoiseLite.FRACTAL_NONE
		var gi := nz2.get_image(w, h)
		# grain as a translucent layer over the floor (alpha = grain)
		gi.convert(Image.FORMAT_LA8)
		var la := gi.get_data()
		var a8 := int(grain * 255.0)
		for i in range(1, la.size(), 2):
			la[i] = a8
		var layer := Image.create_from_data(w, h, false, Image.FORMAT_LA8, la)
		layer.convert(Image.FORMAT_RGBA8)
		img.blend_rect(layer, Rect2i(0, 0, w, h), Vector2i.ZERO)
	if cell > 0.0:
		var col: Color = opts.get("line", Color(0.08, 0.07, 0.06))
		col.a = float(opts.get("alpha", 0.85))
		var t := int(opts.get("thick", 1))
		var dash := int(opts.get("dash", 0))
		var vline := Image.create(t, h, false, Image.FORMAT_RGBA8)
		var hline := Image.create(w, t, false, Image.FORMAT_RGBA8)
		if dash > 0:
			vline.fill(Color(0, 0, 0, 0))
			hline.fill(Color(0, 0, 0, 0))
			var y := 0
			while y < h:
				vline.fill_rect(Rect2i(0, y, t, dash), col)
				y += dash * 2
			var x := 0
			while x < w:
				hline.fill_rect(Rect2i(x, 0, dash, t), col)
				x += dash * 2
		else:
			vline.fill(col)
			hline.fill(col)
		# "major": every n-th line is drawn `major_thick` px wide (maps with a thicker line every 5 cells)
		var major := int(opts.get("major", 0))
		var mt := int(opts.get("major_thick", 6))
		var mv := Image.create(mt, h, false, Image.FORMAT_RGBA8)
		mv.fill(col)
		var mh := Image.create(w, mt, false, Image.FORMAT_RGBA8)
		mh.fill(col)
		var k := int(floor(-off.x / cell)) - 1
		while off.x + k * cell < w + cell:
			var cx := off.x + k * cell
			if major > 0 and posmod(k, major) == 0:
				img.blend_rect(mv, Rect2i(0, 0, mt, h), Vector2i(int(floor(cx - mt * 0.5 + 0.5)), 0))
			else:
				img.blend_rect(vline, Rect2i(0, 0, t, h), Vector2i(int(floor(cx - t * 0.5 + 0.5)), 0))
			k += 1
		k = int(floor(-off.y / cell)) - 1
		while off.y + k * cell < h + cell:
			var cy := off.y + k * cell
			if major > 0 and posmod(k, major) == 0:
				img.blend_rect(mh, Rect2i(0, 0, w, mt), Vector2i(0, int(floor(cy - mt * 0.5 + 0.5))))
			else:
				img.blend_rect(hline, Rect2i(0, 0, w, t), Vector2i(0, int(floor(cy - t * 0.5 + 0.5))))
			k += 1
	img.convert(Image.FORMAT_RGB8)
	if bool(opts.get("blur", false)):
		img.resize(w / 2, h / 2, Image.INTERPOLATE_BILINEAR)
		img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var q := float(opts.get("jpeg", 0.0))
	if q > 0.0:
		var buf := img.save_jpg_to_buffer(q)
		var j := Image.new()
		j.load_jpg_from_buffer(buf)
		img = j
	return img

# ================================================================ cases

func _case(name: String, w: int, h: int, cell: float, off: Vector2, opts: Dictionary, expect: String) -> void:
	var img := make(w, h, cell, off, opts)
	var t0 := Time.get_ticks_msec()
	var r := LibGridDetect.detect(img)
	var ms := Time.get_ticks_msec() - t0
	var ok := bool(r.get("ok", false))
	var px := float(r.get("px", 0.0))
	var conf := float(r.get("confidence", 0.0))
	var o: Vector2 = r.get("origin", Vector2.ZERO)
	var err_px := absf(px - cell) / cell * 100.0 if cell > 0.0 else 0.0
	var err_o := 0.0
	if cell > 0.0 and ok:
		var dx := fposmod(o.x - off.x + cell * 0.5, cell) - cell * 0.5
		var dy := fposmod(o.y - off.y + cell * 0.5, cell) - cell * 0.5
		err_o = Vector2(dx, dy).length()
	var lvl := LibGridDetect.level(conf) if ok else "none"
	rows.append([name, "%d×%d" % [w, h], str(snappedf(cell, 0.01)) if cell > 0.0 else "–", ("%.2f" % px) if ok else "–", ("%.2f %%" % err_px) if (ok and cell > 0.0) else "–", ("%.1f" % err_o) if (ok and cell > 0.0) else "–", "%.2f" % conf, lvl, "%d ms" % ms])
	match expect:
		"high":
			check(ok and err_px <= 0.5, "%s: cell %.2f (expected %d)" % [name, px, cell])
			check(ok and err_o <= 2.0, "%s: origin %s off by %.2f (expected %s)" % [name, str(o), err_o, str(off)])
			check(conf >= LibGridDetect.HIGH, "%s: confidence %.2f >= HIGH" % [name, conf])
		"medium":
			check(ok and err_px <= 0.5, "%s: cell %.2f (expected %d)" % [name, px, cell])
			check(ok and err_o <= 2.0, "%s: origin off by %.2f" % [name, err_o])
			check(conf >= LibGridDetect.MEDIUM, "%s: confidence %.2f >= MEDIUM" % [name, conf])
		"none":
			check(conf < LibGridDetect.HIGH, "%s: gridless picture must not be HIGH (%.2f)" % [name, conf])
			check(conf < LibGridDetect.MEDIUM, "%s: gridless picture below MEDIUM (%.2f)" % [name, conf])


func _cases() -> void:
	_case("70 px thin, plain floor", 1680, 1260, 70, Vector2(0, 0), {}, "high")
	_case("70 px offset 23/41, noise", 1750, 1190, 70, Vector2(23, 41), {"noise": 0.35}, "high")
	_case("100 px thick 6 px, offset 37/11", 2000, 1500, 100, Vector2(37, 11), {"thick": 6}, "high")
	_case("100 px JPEG + blur", 2000, 1400, 100, Vector2(50, 50), {"jpeg": 0.45, "blur": true, "noise": 0.2}, "high")
	_case("140 px dashed, offset 12/90", 2800, 2100, 140, Vector2(12, 90), {"dash": 7}, "high")
	_case("140 px textured floor + grid", 2800, 1960, 140, Vector2(70, 30), {"texture": true, "alpha": 0.5, "thick": 2}, "high")
	_case("256 px faint (alpha 0.12), offset 100/30", 3072, 2048, 256, Vector2(100, 30), {"alpha": 0.12, "thick": 2}, "high")
	_case("256 px textured + faint + noise", 3072, 2304, 256, Vector2(5, 200), {"texture": true, "alpha": 0.18, "thick": 3, "noise": 0.25}, "medium")
	_case("light lines on dark floor 100 px", 1900, 1300, 100, Vector2(60, 20), {"bg": Color(0.12, 0.12, 0.14), "line": Color(0.85, 0.85, 0.9), "alpha": 0.5}, "high")
	_case("70 px non-square, size not a multiple", 1777, 1203, 70, Vector2(31, 64), {"noise": 0.2}, "high")
	_case("200 px textured, thin faint, JPEG", 2600, 1800, 200, Vector2(140, 10), {"texture": true, "alpha": 0.3, "jpeg": 0.6}, "medium")
	_case("93.33 px (downscaled picture), offset 10/20", 2240, 1680, 93.333, Vector2(10, 20), {"noise": 0.2, "blur": true}, "high")
	_case("45 px small cells, offset 7/30", 1800, 1350, 45, Vector2(7, 30), {"noise": 0.25}, "high")
	_case("380 px large cells", 3800, 2660, 380, Vector2(150, 90), {"texture": true, "alpha": 0.6, "thick": 3}, "high")
	_case("100 px, every 5th line thick (no 500 px)", 2500, 2000, 100, Vector2(40, 60), {"major": 5, "major_thick": 7, "noise": 0.2}, "high")
	_case("textured floor WITHOUT grid (seed 3)", 2400, 1800, 0, Vector2.ZERO, {"texture": true, "seed": 3}, "none")
	_case("textured floor WITHOUT grid + noise (seed 11)", 2800, 2100, 0, Vector2.ZERO, {"texture": true, "noise": 0.3, "seed": 11}, "none")
	_case("fine textured floor WITHOUT grid (seed 5)", 2000, 2000, 0, Vector2.ZERO, {"texture": true, "tex_freq": 0.04, "seed": 5}, "none")
	_case("plain noise WITHOUT grid", 1800, 1200, 0, Vector2.ZERO, {"noise": 0.5, "seed": 9}, "none")
	_tiled_case()


## A floor made of one repeating 300 px texture tile (seamless repetition, no drawn lines): a periodic picture
## that is not a grid. Must not be reported as a confident grid.
func _tiled_case() -> void:
	var tile := make(300, 300, 0, Vector2.ZERO, {"texture": true, "tex_freq": 0.03, "seed": 21})
	var img := Image.create(2400, 1800, false, Image.FORMAT_RGB8)
	for y in range(0, 1800, 300):
		for x in range(0, 2400, 300):
			img.blit_rect(tile, Rect2i(0, 0, 300, 300), Vector2i(x, y))
	var r := LibGridDetect.detect(img)
	var conf := float(r.get("confidence", 0.0))
	rows.append(["repeating 300 px texture tile, no lines", "2400×1800", "–", ("%.2f" % float(r.get("px", 0.0))) if bool(r.get("ok", false)) else "–", "–", "–", "%.2f" % conf, LibGridDetect.level(conf), "–"])
	check(conf < LibGridDetect.HIGH, "repeating texture without lines must not be HIGH (%.2f)" % conf)

# ================================================================ library integration

func _library() -> void:
	var dir := OS.get_user_data_dir().path_join("mapgap_detect")
	Store.ensure_dir(dir)
	var gridded := dir.path_join("Crypt gridded.png")
	make(1680, 1190, 70, Vector2(20, 33), {"noise": 0.2}).save_png(gridded)
	var plain := dir.path_join("Swamp battlemap.png")
	make(1400, 1400, 0, Vector2.ZERO, {"texture": true, "seed": 4}).save_png(plain)
	Library.import_paths(PackedStringArray([gridded, plain]), {"silent": true, "category": "map_image"})
	await Library.wait_idle()
	var a := _find("Crypt gridded")
	var b := _find("Swamp battlemap")
	check(not a.is_empty() and not b.is_empty(), "both pictures imported")
	# detection runs on a worker after the import
	for i in 300:
		if Library.grid_detection_pending() == 0:
			break
		await get_tree().process_frame
	a = _find("Crypt gridded")
	b = _find("Swamp battlemap")
	var ma: Dictionary = a.get("meta", {})
	check(str(ma.get("grid_source", "")) == "detected", "gridded import: grid_source detected (%s)" % str(ma))
	check(absf(Store.f(ma.get("grid_px", 0.0)) - 70.0) < 0.35, "gridded import: grid_px 70 (%s)" % str(ma.get("grid_px")))
	var go := Store.v2(ma.get("grid_origin", [0, 0]))
	check(Vector2(fposmod(go.x - 20.0 + 35.0, 70.0) - 35.0, fposmod(go.y - 33.0 + 35.0, 70.0) - 35.0).length() < 2.0, "gridded import: origin 20/33 (%s)" % str(go))
	check(Store.f(ma.get("grid_confidence", 0.0)) >= LibGridDetect.HIGH, "gridded import: high confidence")
	check(MapProps.item_ppc(a) > 69.0 and MapProps.grid_status(a)["state"] == "detected", "detected high = known (%s)" % str(MapProps.grid_status(a)))
	check(MapProps.item_grid_origin(a).distance_to(go) < 0.01, "item_grid_origin")
	check(not MapProps.is_grid_guess(a), "a confident detection is not a guess")
	var mb: Dictionary = b.get("meta", {})
	check(str(mb.get("grid_source", "")) == "estimated", "gridless import keeps the estimate (%s)" % str(mb))
	check(Store.f(mb.get("grid_confidence", 1.0)) < LibGridDetect.MEDIUM, "gridless: low confidence")
	check(MapProps.item_ppc(b) == 0.0 and MapProps.item_ppc_estimate(b) > 0.0, "gridless: estimate only")
	check(MapProps.grid_status(b)["state"] == "estimated", "gridless status estimated")
	# a medium detection: shown as "please check", used as a start value only
	var med := {"meta": {"grid_px": 100.0, "grid_source": "detected", "grid_confidence": 0.45}}
	check(MapProps.item_ppc(med) == 0.0 and MapProps.item_ppc_estimate(med) == 100.0 and MapProps.grid_status(med)["state"] == "check", "medium detection = check")
	# file-declared grids stay known
	check(MapProps.grid_status({"meta": {"grid_px": 140.0}})["state"] == "file", "file grid")
	check(MapProps.grid_status({"meta": {"grid_px": 140.0, "grid_guess": true}})["state"] == "estimated", "legacy guess = estimated")
	# lazy detection of an existing (old) item without grid_source
	var lz := _find("Crypt gridded")
	var lm: Dictionary = lz["meta"]
	for key: String in ["grid_source", "grid_confidence", "grid_origin", "grid_detect_v"]:
		lm.erase(key)
	lm["grid_px"] = 140.0
	lm["grid_guess"] = true
	Library.save_item(lz)
	var got := {"done": false}
	Library.request_grid_detection(str(lz["id"]), func(_id: String, _res: Dictionary) -> void: got["done"] = true)
	check(Library.grid_detection_pending() >= 1 or bool(got["done"]), "lazy detection queued (never blocks)")
	for i in 300:
		if bool(got["done"]):
			break
		await get_tree().process_frame
	lz = _find("Crypt gridded")
	check(bool(got["done"]) and absf(Store.f(lz["meta"].get("grid_px", 0.0)) - 70.0) < 0.35 and str(lz["meta"].get("grid_source", "")) == "detected", "lazy detection replaced the 2× guess (%s)" % str(lz["meta"]))
	check(not (lz["meta"] as Dictionary).has("grid_guess"), "grid_guess flag removed")
	# cached: a second request does not run again
	var again := {"n": 0}
	Library.request_grid_detection(str(lz["id"]), func(_id: String, _res: Dictionary) -> void: again["n"] += 1)
	check(Library.grid_detection_pending() == 0 and int(again["n"]) == 1, "cached: answered at once without a new run")
	# a value the user entered is never overwritten
	lz["meta"]["grid_source"] = "file"
	lz["meta"]["grid_px"] = 72.0
	lz["meta"].erase("grid_detect_v")
	Library.save_item(lz)
	Library.request_grid_detection(str(lz["id"]))
	for i in 120:
		if Library.grid_detection_pending() == 0:
			break
		await get_tree().process_frame
	check(Store.f(_find("Crypt gridded")["meta"]["grid_px"]) == 72.0, "file / user grid kept")
	# guess ordering: a 1400 px square picture is guessed with ~20 cells, not 7
	var gi := LibImport.guess_image("cave map", [], 1400, 1400)
	check(Store.f(gi["meta"].get("grid_px", 0)) == 70.0 and gi["meta"].get("grid_guess", false) == true, "guess prefers ~20 cells (%s)" % str(gi["meta"]))
	check(str(gi["meta"].get("grid_source", "")) == "estimated", "guess carries grid_source estimated")
	var gf := LibImport.guess_image("cave 20x20", [], 1400, 1400)
	check(str(gf["meta"].get("grid_source", "")) == "file" and Store.f(gf["meta"]["grid_px"]) == 70.0, "file name grid = source file")


func _find(name: String) -> Dictionary:
	for it in Library.query({"kind": "image"}):
		if str(it["name"]) == name:
			return it
	return {}


func _print_table() -> void:
	print("| Picture | Size | Truth px | Detected px | Error | Origin error px | Confidence | Result | Time |")
	print("|---|---|---|---|---|---|---|---|---|")
	for r: Array in rows:
		print("| " + " | ".join(PackedStringArray(r.map(func(x: Variant) -> String: return str(x)))) + " |")
