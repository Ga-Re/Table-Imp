extends Node
## Procedural starter textures (LibTextures): every spec generates, has the documented size, tiles
## seamlessly and stays within the time budget. LIB_TEX_OUT=<dir> also writes contact sheets
## (each texture tiled 2 x 2) for visual QA.

var failures := 0


func _fail(msg: String) -> void:
	failures += 1
	print("TEST FAIL: ", msg)


func run() -> void:
	var out := OS.get_environment("LIB_TEX_OUT")
	var total := 0.0
	var ids := {}
	var counts := {}
	var sheet: Image = null
	var slot := 0
	for spec: Dictionary in LibTextures.SPECS:
		var id := str(spec["id"])
		if ids.has(id):
			_fail("duplicate id " + id)
		ids[id] = true
		counts[spec["category"]] = int(counts.get(spec["category"], 0)) + 1
		var t0 := Time.get_ticks_usec()
		var img := LibTextures.generate(str(spec["gen"]))
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		total += ms
		if img == null or img.is_empty():
			_fail("no image for " + id)
			continue
		var is_path := str(spec["category"]) == "path"
		if img.get_width() != LibTextures.S or (not is_path and img.get_height() != LibTextures.S):
			_fail("%s has size %s" % [id, img.get_size()])
		var meta := LibTextures.meta_for(spec, img)
		if float(meta["tile_cells"]) <= 0.0 or float(meta["ppc"]) <= 0.0:
			_fail(id + ": bad meta")
		if is_path:
			if absf(float(img.get_width()) / float(meta["ppc"]) - float(meta["tile_cells"])) > 0.01:
				_fail("%s: tile_cells %s does not match length %s px at %s ppc" % [id, meta["tile_cells"], img.get_width(), meta["ppc"]])
			if not str(spec["gen"]) in ["stone_wall"] and img.get_pixel(img.get_width() / 2, 0).a > 0.05:
				_fail(id + ": path strip should have a transparent top edge")
		elif img.detect_alpha() != Image.ALPHA_NONE:
			_fail(id + ": fill texture must be opaque")
		# seam: the wrap-around step must not be rougher than neighbouring steps inside the image
		var sx := _seam(img, true)
		if sx > 1.6:
			_fail("%s: visible vertical seam (ratio %.2f)" % [id, sx])
		if not is_path:
			var sy := _seam(img, false)
			if sy > 1.6:
				_fail("%s: visible horizontal seam (ratio %.2f)" % [id, sy])
		print("  %-22s %4d x %-4d %6.1f ms  seam %.2f" % [id, img.get_width(), img.get_height(), ms, sx])
		if not out.is_empty():
			if sheet == null:
				sheet = Image.create(6 * 532, 4 * 532, false, Image.FORMAT_RGBA8)
				sheet.fill(Color("#ff00ff") if false else Color("#20242c"))
			var small := img.duplicate() as Image
			small.resize(256, 256 * img.get_height() / img.get_width(), Image.INTERPOLATE_BILINEAR)
			var origin := Vector2i((slot % 6) * 532 + 10, (slot / 6) * 532 + 10)
			for ty in (2 if not is_path else 3):
				for tx in 2:
					var gap := 0 if not is_path else 20
					sheet.blend_rect(small, Rect2i(Vector2i.ZERO, small.get_size()), origin + Vector2i(tx * 256, ty * (small.get_height() + gap)))
			slot += 1
	print("  total %.0f ms for %d textures" % [total, LibTextures.SPECS.size()])
	if total > 6000.0:
		_fail("texture generation too slow: %.0f ms" % total)
	if int(counts.get("terrain", 0)) < 10 or int(counts.get("path", 0)) < 6 or int(counts.get("pattern", 0)) < 5 or int(counts.get("roof", 0)) < 2:
		_fail("not enough textures per category: %s" % [counts])
	if LibTextures.generate("nope") != null:
		_fail("unknown key should return null")
	if sheet != null:
		DirAccess.make_dir_recursive_absolute(out)
		sheet.save_png(out.path_join("textures.png"))


## Mean colour step across the wrap-around edge divided by the roughest mean step between
## neighbouring columns / rows inside the image (probed at several positions incl. the joints of
## regular patterns). <= ~1 means the seam is indistinguishable from the texture itself.
func _seam(img: Image, vertical: bool) -> float:
	var w := img.get_width()
	var h := img.get_height()
	var n := h if vertical else w
	var span := w if vertical else h
	var wrap := 0.0
	var probes := [0.2, 0.37, 0.61, 0.83, 0.125, 0.25, 0.5, 0.75]
	var inner := PackedFloat32Array()
	inner.resize(probes.size())
	for i in range(0, n, 3):
		var a := img.get_pixel(w - 1, i) if vertical else img.get_pixel(i, h - 1)
		var b := img.get_pixel(0, i) if vertical else img.get_pixel(i, 0)
		wrap += _diff(a, b)
		for k in probes.size():
			var q := clampi(int(float(probes[k]) * span) - 1, 0, span - 2)
			var c := img.get_pixel(q, i) if vertical else img.get_pixel(i, q)
			var d := img.get_pixel(q + 1, i) if vertical else img.get_pixel(i, q + 1)
			inner[k] += _diff(c, d)
	var worst := 0.02 * n / 3.0
	for v in inner:
		worst = maxf(worst, v)
	return wrap / worst


func _diff(a: Color, b: Color) -> float:
	return absf(a.r * a.a - b.r * b.a) + absf(a.g * a.a - b.g * b.a) + absf(a.b * a.a - b.b * b.a) + absf(a.a - b.a)
