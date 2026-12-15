class_name MapRaster
extends RefCounted
## CPU rasterisation helpers for mask images (terrain splat, cave mask, water masks). Everything
## heavy is done by native Image calls (fill_rect / blend_rect / shrink_x2 / resize); GDScript only
## walks polygon edges. Pure and headless-safe.

static var _brushes: Dictionary = {}     # key -> Image (RGBA8)


## Fill polygons into `img` with the even-odd rule (holes = polygons inside polygons).
## Polygon points are transformed with `xform` into pixel coordinates first.
static func fill_polygons(img: Image, polys: Array, color: Color, xform: Transform2D = Transform2D.IDENTITY) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var rows: Array = []
	rows.resize(h)
	var any := false
	for poly: PackedVector2Array in polys:
		var n := poly.size()
		if n < 3:
			continue
		var prev := xform * poly[n - 1]
		for i in n:
			var cur := xform * poly[i]
			var a := prev
			var b := cur
			prev = cur
			if is_equal_approx(a.y, b.y):
				continue
			var r0 := maxi(0, int(ceil(minf(a.y, b.y) - 0.5)))
			var r1 := mini(h - 1, int(ceil(maxf(a.y, b.y) - 0.5)) - 1)
			if r1 < r0:
				continue
			var slope := (b.x - a.x) / (b.y - a.y)
			for r in range(r0, r1 + 1):
				if rows[r] == null:
					rows[r] = []
				(rows[r] as Array).append(a.x + (float(r) + 0.5 - a.y) * slope)
				any = true
	if not any:
		return
	for r in h:
		if rows[r] == null:
			continue
		var xs: Array = rows[r]
		xs.sort()
		var i := 0
		while i + 1 < xs.size():
			var x0 := clampi(int(round(float(xs[i]))), 0, w)
			var x1 := clampi(int(round(float(xs[i + 1]))), 0, w)
			if x1 > x0:
				img.fill_rect(Rect2i(x0, r, x1 - x0, 1), color)
			i += 2


## Anti-aliased coverage image (w x h) of polygons: rasterised at 2^levels times the resolution and
## box-filtered down. `xform` maps polygon points to pixel coordinates of the result.
## FORMAT_L8: white on black. FORMAT_RGBA8: rgb = color everywhere, alpha = coverage (ready for
## Image.blend_rect).
static func coverage(polys: Array, w: int, h: int, xform: Transform2D = Transform2D.IDENTITY, color: Color = Color.WHITE, format: int = Image.FORMAT_L8, levels: int = 2) -> Image:
	var k := 1 << levels
	var big := Image.create(w * k, h * k, false, format as Image.Format)
	if format == Image.FORMAT_RGBA8:
		big.fill(Color(color.r, color.g, color.b, 0.0))
		color.a = 1.0
	fill_polygons(big, polys, color, Transform2D(0.0, Vector2(k, k), 0.0, Vector2.ZERO) * xform)
	for i in levels:
		big.shrink_x2()
	return big


## Blurred copy of a mask: box-shrunk `levels` times and resized back (cubic). Cheap wide blur.
static func blurred(img: Image, levels: int) -> Image:
	var out: Image = img.duplicate()
	var w := img.get_width()
	var h := img.get_height()
	for i in levels:
		if out.get_width() < 4 or out.get_height() < 4:
			break
		out.shrink_x2()
	if out.get_width() != w or out.get_height() != h:
		out.resize(w, h, Image.INTERPOLATE_CUBIC)
	return out


## Round brush as RGBA8 image of `size` px: rgb = color, alpha = strength * falloff.
## softness 0 = hard edge, 1 = falloff from the centre. Cached.
static func brush(size: int, softness: float, color: Color, strength: float) -> Image:
	size = clampi(size, 1, 1024)
	softness = snappedf(clampf(softness, 0.0, 1.0), 0.05)
	strength = snappedf(clampf(strength, 0.0, 1.0), 0.02)
	var key := "%d|%.2f|%s|%.2f" % [size, softness, color.to_html(false), strength]
	if _brushes.has(key):
		return _brushes[key]
	var mkey := "m|%.2f|%s|%.2f" % [softness, color.to_html(false), strength]
	var master: Image = _brushes.get(mkey)
	if master == null:
		var m := 64
		var data := PackedByteArray()
		data.resize(m * m * 4)
		var r8 := int(color.r * 255.0)
		var g8 := int(color.g * 255.0)
		var b8 := int(color.b * 255.0)
		var inner := 1.0 - maxf(0.04, softness)
		for y in m:
			for x in m:
				var d := Vector2(float(x) + 0.5 - m * 0.5, float(y) + 0.5 - m * 0.5).length() / (m * 0.5)
				var a := 1.0 - smoothstep(inner, 1.0, d)
				var o := (y * m + x) * 4
				data[o] = r8
				data[o + 1] = g8
				data[o + 2] = b8
				data[o + 3] = int(a * strength * 255.0)
		master = Image.create_from_data(m, m, false, Image.FORMAT_RGBA8, data)
		_brushes[mkey] = master
	var img: Image = master.duplicate()
	if size != 64:
		img.resize(size, size, Image.INTERPOLATE_BILINEAR if size > 8 else Image.INTERPOLATE_NEAREST)
	if size <= 2:
		img.fill(Color(color.r, color.g, color.b, strength))
	if _brushes.size() > 96:
		_brushes.clear()
		_brushes[mkey] = master
	_brushes[key] = img
	return img
