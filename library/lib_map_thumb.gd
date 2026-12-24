class_name LibMapThumb
extends RefCounted
## Thumbnail of a DRAWN map (no background image): a simplified raster of the map document,
## rendered on the CPU (pure Image work, worker-thread safe, works headless).
##
## Drawn, in this order: background colour, painted terrain (splat weights × average slot colours),
## cave floor / rock, pattern shapes, water, paths (by z), placed objects (their cached library
## thumbnails), roofs, walls / doors, a faint grid. Textures are reduced to their average colour.
## Text labels, lights and tokens are left out.
##
##   var ctx := LibMapThumb.prepare(Library, doc)     # main thread: resolves library facts
##   var img := LibMapThumb.render(ctx)               # any thread: Image (RGBA8, longer side SIZE)
##
## The library calls this itself after `Library.save_doc()` of a map (debounced) and lazily for maps
## without thumbnail. The map editor may hand over a GPU-rendered thumbnail instead with
## `Library.set_map_thumbnail(id, image)`, which always wins over this approximation.

const SIZE := 512
const MAX_OBJECT_ASSETS := 64
const MAX_OBJECTS := 3000
const _COMPUTE_MAX := 256          # resolution cap of the per-pixel terrain / cave passes


## Main thread: everything render() needs from the library and the built-in texture tables.
## `lib` is the Library autoload. Returns {doc, colors: {asset_id: Color}, builtin: {key: Color},
## files: {key: path} of the used textures of the app, terrain_png, cave_png, assets: {asset_id: {src, cache, w, h, ppc}},
## thumb_fn: Callable}.
## own: doc_in belongs to this call (freshly loaded), no copy is needed.
static func prepare(lib: Node, doc_in: Dictionary, own: bool = false) -> Dictionary:
	var doc: Dictionary = doc_in if own else doc_in.duplicate(true)
	var builtin := {}
	var table: Dictionary = MapTextures.defs()
	for key: String in table:
		builtin[key] = _avg_hex((table[key] as Dictionary).get("colors", []))
	var assets := {}
	var colors := {}
	# surfaces: average colour of their image
	var surface_ids := {}
	var files := {}
	var use := func(src: Dictionary) -> void:
		if not str(src.get("asset_id", "")).is_empty():
			surface_ids[str(src["asset_id"])] = true
		var file := str((table.get(str(src.get("builtin", "")), {}) as Dictionary).get("file", ""))
		if not file.is_empty():
			files[str(src["builtin"])] = file
	for key in ["shapes", "roofs", "paths"]:
		for it in _arr(doc.get(key)):
			if it is Dictionary:
				use.call(it)
	for key in ["terrain", "cave"]:
		var st: Variant = doc.get(key)
		if st is Dictionary:
			for slot in [st.get("base"), st.get("floor"), st.get("rock")] + _arr(st.get("slots")):
				if slot is Dictionary:
					use.call(slot)
	for id: String in surface_ids:
		var a := _asset(lib, id)
		if not a.is_empty():
			assets[id] = a
			colors[id] = true
	# paths: resolve the width now (MapTextures.path_width would ask the library on the worker)
	for p in _arr(doc.get("paths")):
		if p is Dictionary and Store.f(p.get("width", 0.0)) <= 0.0:
			var w := 0.0
			var aid := str(p.get("asset_id", ""))
			if not aid.is_empty():
				var item: Dictionary = lib.call("get_item", aid)
				if not item.is_empty():
					w = Store.f((item["meta"] as Dictionary).get("path_width_cells", 0.0))
			if w <= 0.0:
				w = Store.f((table.get(str(p.get("builtin", "dirt_road")), {}) as Dictionary).get("path_width", 1.0), 1.0)
			p["width"] = w
	# objects: their thumbnails (composites: the representative sprite)
	var obj_assets := {}
	for o in _arr(doc.get("objects")):
		if not (o is Dictionary) or obj_assets.size() >= MAX_OBJECT_ASSETS:
			continue
		var aid := str(o.get("asset_id", ""))
		if aid.is_empty() or obj_assets.has(aid):
			continue
		var item: Dictionary = lib.call("get_item", aid)
		if item.is_empty():
			continue
		var img_id := aid
		var ppc := Store.f((item["meta"] as Dictionary).get("ppc", 0.0))
		if str(item["kind"]) == "composite":
			img_id = str((item["meta"] as Dictionary).get("thumb_asset", ""))
			var ref: Dictionary = lib.call("get_item", img_id)
			if ref.is_empty():
				continue
			ppc = Store.f((ref["meta"] as Dictionary).get("ppc", 0.0))
		var a := _asset(lib, img_id)
		if a.is_empty():
			continue
		a["ppc"] = ppc if ppc > 0.0 else Model.ASSET_PPC
		obj_assets[aid] = true
		assets[aid] = a
	return {
		"doc": doc, "builtin": builtin, "files": files, "assets": assets, "colors": colors,
		"terrain_png": _mask_path(doc.get("terrain")), "cave_png": _mask_path(doc.get("cave")),
		"thumb_fn": Callable(lib, "make_thumbnail_image"),
	}


static func _asset(lib: Node, id: String) -> Dictionary:
	var item: Dictionary = lib.call("get_item", id)
	if item.is_empty():
		return {}
	var src := str(lib.call("_image_path", item))
	if src.is_empty():
		return {}
	var meta: Dictionary = item["meta"]
	return {"src": src, "cache": str(lib.call("thumb_cache_path", id, 128)),
		"w": Store.f(meta.get("w", 0.0)), "h": Store.f(meta.get("h", 0.0)), "ppc": Model.ASSET_PPC}


static func _mask_path(st: Variant) -> String:
	if not (st is Dictionary) or not bool(st.get("enabled", false)):
		return ""
	var file := str(st.get("file", ""))
	if file.is_empty():
		return ""
	var p := file if file.is_absolute_path() else App.ws(file)
	return p if FileAccess.file_exists(p) else ""


# ================================================================ render (thread-safe)

## Render the thumbnail. null if the map has no size.
static func render(ctx: Dictionary) -> Image:
	var doc: Dictionary = ctx.get("doc", {})
	var msize := Store.v2(doc.get("size", [0, 0]))
	if msize.x < 1.0 or msize.y < 1.0:
		return null
	var k := float(SIZE) / maxf(msize.x, msize.y)
	var w := maxi(1, roundi(msize.x * k))
	var h := maxi(1, roundi(msize.y * k))
	var canvas := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var env: Dictionary = doc.get("environment", {}) if doc.get("environment") is Dictionary else {}
	canvas.fill(Store.color(env.get("background", "#101114"), Color("#101114")))
	var grid: Dictionary = doc.get("grid", {}) if doc.get("grid") is Dictionary else {}
	var cell := maxf(1.0, Store.f(grid.get("px", 100.0), 100.0))
	var colors := _resolve_colors(ctx)
	_resolve_files(ctx)
	var hidden := _hidden_layers(doc)
	_draw_terrain(canvas, doc, ctx, colors)
	_draw_cave(canvas, doc, ctx, colors)
	# ground content by z: shapes, water, paths
	var ground: Array = []
	for kind in ["shape", "water", "path"]:
		for it in _arr(doc.get(kind + "s")):
			if it is Dictionary and not hidden.has(str(it.get("layer", ""))):
				ground.append([Store.i(it.get("z", 0)), ground.size(), kind, it])
	ground.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	for g: Array in ground:
		_draw_item(canvas, g[2], g[3], k, cell, colors, ctx.get("builtin", {}))
	_draw_objects(canvas, doc, ctx, k, cell, hidden)
	for r in _arr(doc.get("roofs")):
		if r is Dictionary and not hidden.has(str(r.get("layer", ""))):
			_draw_item(canvas, "roof", r, k, cell, colors, ctx.get("builtin", {}))
	_draw_walls(canvas, doc, k, cell)
	_draw_grid(canvas, grid, k)
	return canvas


static func _hidden_layers(doc: Dictionary) -> Dictionary:
	var out := {}
	for l in _arr(doc.get("layers")):
		if l is Dictionary and l.get("visible", true) == false:
			out[str(l.get("id", ""))] = true
	return out


## asset id -> average colour (computed from the cached thumbnail).
static func _resolve_colors(ctx: Dictionary) -> Dictionary:
	var out := {}
	var assets: Dictionary = ctx.get("assets", {})
	for id: String in ctx.get("colors", {}):
		var img := _asset_image(ctx, assets.get(id, {}))
		if img != null:
			out[id] = average_color(img)
	return out


## Swapped and added textures of the app: the colour of the picture instead of the one from the table.
static func _resolve_files(ctx: Dictionary) -> void:
	var files: Dictionary = ctx.get("files", {})
	if files.is_empty():
		return
	var folder := AppAssets.at(MapTextures.FOLDER)
	var made: Variant = AppAssets.data(folder.path_join(MapTextures.MADE)).get("files", {})
	for key: String in files:
		var path := str(files[key])
		if made is Dictionary and FileAccess.get_sha256(path) == str((made as Dictionary).get(path.trim_prefix(folder + "/"), "")):
			continue
		var img := AppAssets.image(path, 128)
		if img != null:
			ctx["builtin"][key] = average_color(img)


static func _asset_image(ctx: Dictionary, a: Dictionary) -> Image:
	if a.is_empty():
		return null
	var fn: Callable = ctx.get("thumb_fn", Callable())
	var img: Image = null
	if fn.is_valid():
		img = fn.call(str(a["src"]), str(a["cache"]), 128, false)
	else:
		img = LibImport.load_image(str(a["src"]))
		if img != null:
			LibImport.make_thumb(img, 128)
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img


## Alpha-weighted average colour of an image (opaque result).
static func average_color(src: Image) -> Color:
	var img := src.duplicate() as Image
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	if img.get_width() > 32 or img.get_height() > 32:
		img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
	var d := img.get_data()
	var r := 0.0
	var g := 0.0
	var b := 0.0
	var wsum := 0.0
	for i in range(0, d.size(), 4):
		var a := float(d[i + 3])
		r += d[i] * a
		g += d[i + 1] * a
		b += d[i + 2] * a
		wsum += a
	if wsum <= 0.0:
		return Color(0.5, 0.5, 0.5)
	return Color(r / wsum / 255.0, g / wsum / 255.0, b / wsum / 255.0)


static func _avg_hex(list: Variant) -> Color:
	if not (list is Array) or (list as Array).is_empty():
		return Color(0.5, 0.5, 0.5)
	var c := Color(0, 0, 0)
	for x in list:
		c += Color(str(x))
	var n := float((list as Array).size())
	return Color(c.r / n, c.g / n, c.b / n)


## Colour of a texture source (terrain slot, shape, path, roof): asset average or built-in, tinted.
static func _src_color(ctx_colors: Dictionary, src: Variant, fallback_key: String, builtin: Dictionary) -> Color:
	var d: Dictionary = src if src is Dictionary else {}
	var c: Color
	var aid := str(d.get("asset_id", ""))
	if not aid.is_empty() and ctx_colors.has(aid):
		c = ctx_colors[aid]
	else:
		c = builtin.get(str(d.get("builtin", fallback_key)), builtin.get(fallback_key, Color(0.5, 0.5, 0.5)))
	var tint := Store.color(d.get("tint", "#ffffff"), Color.WHITE)
	return Color(c.r * tint.r, c.g * tint.g, c.b * tint.b, 1.0)


static func _draw_terrain(canvas: Image, doc: Dictionary, ctx: Dictionary, colors: Dictionary) -> void:
	var st: Variant = doc.get("terrain")
	if not (st is Dictionary) or not bool(st.get("enabled", false)):
		return
	var builtin: Dictionary = ctx.get("builtin", {})
	var base := _src_color(colors, st.get("base"), "grass", builtin)
	var path := str(ctx.get("terrain_png", ""))
	var splat: Image = Image.load_from_file(path) if not path.is_empty() else null
	if splat == null or splat.is_empty() or splat.get_height() < 2:
		canvas.fill(base)
		return
	var slots: Array = []
	for s in _arr(st.get("slots")):
		slots.append(_src_color(colors, s, "dirt", builtin))
	while slots.size() < 6:
		slots.append(base)
	if splat.get_format() != Image.FORMAT_RGB8:
		splat.convert(Image.FORMAT_RGB8)
	var pw := splat.get_width()
	var ph := splat.get_height() / 2
	var tw := mini(pw, mini(canvas.get_width(), _COMPUTE_MAX))
	var th := maxi(1, roundi(float(tw) * float(ph) / float(pw)))
	var p0 := splat.get_region(Rect2i(0, 0, pw, ph))
	var p1 := splat.get_region(Rect2i(0, ph, pw, ph))
	p0.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	p1.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	var d0 := p0.get_data()
	var d1 := p1.get_data()
	var cols := PackedFloat32Array()
	for c: Color in [base] + slots:
		cols.append_array([c.r * 255.0, c.g * 255.0, c.b * 255.0])
	var out := PackedByteArray()
	out.resize(tw * th * 4)
	for i in tw * th:
		var w := PackedFloat32Array([0, d0[i * 3] / 255.0, d0[i * 3 + 1] / 255.0, d0[i * 3 + 2] / 255.0,
			d1[i * 3] / 255.0, d1[i * 3 + 1] / 255.0, d1[i * 3 + 2] / 255.0])
		var sum := w[1] + w[2] + w[3] + w[4] + w[5] + w[6]
		w[0] = maxf(0.0, 1.0 - sum)
		var r := 0.0
		var g := 0.0
		var b := 0.0
		for s in 7:
			r += w[s] * cols[s * 3]
			g += w[s] * cols[s * 3 + 1]
			b += w[s] * cols[s * 3 + 2]
		var norm := maxf(1.0, sum + w[0])
		out[i * 4] = clampi(roundi(r / norm), 0, 255)
		out[i * 4 + 1] = clampi(roundi(g / norm), 0, 255)
		out[i * 4 + 2] = clampi(roundi(b / norm), 0, 255)
		out[i * 4 + 3] = 255
	var layer := Image.create_from_data(tw, th, false, Image.FORMAT_RGBA8, out)
	layer.resize(canvas.get_width(), canvas.get_height(), Image.INTERPOLATE_BILINEAR)
	canvas.blit_rect(layer, Rect2i(Vector2i.ZERO, layer.get_size()), Vector2i.ZERO)


static func _draw_cave(canvas: Image, doc: Dictionary, ctx: Dictionary, colors: Dictionary) -> void:
	var st: Variant = doc.get("cave")
	if not (st is Dictionary) or not bool(st.get("enabled", false)):
		return
	var builtin: Dictionary = ctx.get("builtin", {})
	var floor_c := _src_color(colors, st.get("floor"), "cave_floor", builtin)
	var rock_c := _src_color(colors, st.get("rock"), "rock", builtin)
	var solid := bool(st.get("solid", false))
	var path := str(ctx.get("cave_png", ""))
	var mask: Image = Image.load_from_file(path) if not path.is_empty() else null
	if mask == null or mask.is_empty():
		if solid:
			canvas.fill(rock_c)
		return
	if mask.get_format() != Image.FORMAT_L8:
		mask.convert(Image.FORMAT_L8)
	var tw := mini(mask.get_width(), mini(canvas.get_width(), _COMPUTE_MAX))
	var th := maxi(1, roundi(float(tw) * mask.get_height() / float(mask.get_width())))
	mask.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	var m := mask.get_data()
	var out := PackedByteArray()
	out.resize(tw * th * 4)
	var fr := roundi(floor_c.r * 255.0)
	var fg := roundi(floor_c.g * 255.0)
	var fb := roundi(floor_c.b * 255.0)
	for i in tw * th:
		out[i * 4] = fr
		out[i * 4 + 1] = fg
		out[i * 4 + 2] = fb
		out[i * 4 + 3] = m[i]
	var layer := Image.create_from_data(tw, th, false, Image.FORMAT_RGBA8, out)
	layer.resize(canvas.get_width(), canvas.get_height(), Image.INTERPOLATE_BILINEAR)
	if solid:
		canvas.fill(rock_c)
	canvas.blend_rect(layer, Rect2i(Vector2i.ZERO, layer.get_size()), Vector2i.ZERO)


static func _draw_item(canvas: Image, kind: String, it: Dictionary, k: float, cell: float, colors: Dictionary, builtin: Dictionary) -> void:
	var poly := MapItems.polygon(kind, it, cell)
	if poly.size() < 3:
		return
	var c: Color
	match kind:
		"water":
			var deep := Store.color(it.get("deep", "#1d4b6b"))
			var shallow := Store.color(it.get("shallow", "#3f7f9a"))
			c = shallow.lerp(deep, 0.6)
			c.a = clampf(Store.f(it.get("opacity", 0.9), 0.9), 0.0, 1.0)
		_:
			var fallback := {"shape": "stone_tiles", "path": "dirt_road", "roof": "roof_shingles"}[kind] as String
			c = _src_color(colors, it, fallback, builtin)
			c.a = clampf(Store.f(it.get("opacity", 1.0), 1.0), 0.0, 1.0) * Store.color(it.get("tint", "#ffffff"), Color.WHITE).a
	var scaled := _scale(poly, k)
	fill_polygons(canvas, [scaled], c)
	var ow := Store.f(it.get("outline_width", 0.0)) * cell * k
	if kind in ["shape", "roof"] and ow > 0.2:
		var loop := scaled.duplicate()
		loop.append(scaled[0])
		stroke(canvas, loop, maxf(0.8, ow), Store.color(it.get("outline_color", "#1b1612")))


static func _draw_objects(canvas: Image, doc: Dictionary, ctx: Dictionary, k: float, cell: float, hidden: Dictionary) -> void:
	var assets: Dictionary = ctx.get("assets", {})
	var objs: Array = []
	for o in _arr(doc.get("objects")):
		if o is Dictionary and assets.has(str(o.get("asset_id", ""))) and not hidden.has(str(o.get("layer", ""))):
			objs.append(o)
	if objs.is_empty():
		return
	objs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.i(a.get("z", 0)) < Store.i(b.get("z", 0)))
	var imgs := {}
	var scaled_cache := {}
	var drawn := 0
	for o: Dictionary in objs:
		if drawn >= MAX_OBJECTS:
			break
		var aid := str(o["asset_id"])
		var a: Dictionary = assets[aid]
		if not imgs.has(aid):
			imgs[aid] = _asset_image(ctx, a)
		var img: Image = imgs[aid]
		if img == null:
			continue
		var nat := Vector2(Store.f(a.get("w", 0.0)), Store.f(a.get("h", 0.0)))
		if nat.x <= 0.0 or nat.y <= 0.0:
			nat = Vector2(img.get_size())
		var sc := maxf(0.001, Store.f(o.get("scale", 1.0), 1.0))
		var size := nat / maxf(1.0, Store.f(a.get("ppc", Model.ASSET_PPC), Model.ASSET_PPC)) * cell * sc * k
		var quarter := posmod(roundi(Store.f(o.get("rotation", 0.0)) / 90.0), 4)
		if quarter % 2 == 1:
			size = Vector2(size.y, size.x)
		var sw := roundi(size.x)
		var sh := roundi(size.y)
		if sw < 2 or sh < 2 or sw > SIZE * 2 or sh > SIZE * 2:
			continue
		var key := "%s|%d|%d|%d|%s|%s" % [aid, sw, sh, quarter, o.get("flip_h", false), o.get("flip_v", false)]
		var piece: Image = scaled_cache.get(key)
		if piece == null:
			piece = img.duplicate() as Image
			if o.get("flip_h", false) == true:
				piece.flip_x()
			if o.get("flip_v", false) == true:
				piece.flip_y()
			for q in quarter:
				piece.rotate_90(CLOCKWISE)
			piece.resize(sw, sh, Image.INTERPOLATE_BILINEAR)
			if scaled_cache.size() < 256:
				scaled_cache[key] = piece
		var pos := Store.v2(o.get("pos", [0, 0])) * k - Vector2(sw, sh) * 0.5
		canvas.blend_rect(piece, Rect2i(0, 0, sw, sh), Vector2i(roundi(pos.x), roundi(pos.y)))
		drawn += 1


static func _draw_walls(canvas: Image, doc: Dictionary, k: float, cell: float) -> void:
	var width := maxf(1.0, cell * k * 0.12)
	for w in _arr(doc.get("walls")):
		if not (w is Dictionary):
			continue
		var pts := Store.points(w.get("points", []))
		if pts.size() < 2:
			continue
		var c := Color("#e8d9a8")
		if Store.i(w.get("door", 0)) != 0:
			c = Color("#ff9d4a")
		elif Model.WALL_PRESETS.has(str(w.get("preset", ""))):
			c = Color(str(Model.WALL_PRESETS[str(w["preset"])].get("color", "#e8d9a8")))
		var s := _scale(pts, k)
		if w.get("closed", false) == true:
			s.append(s[0])
		stroke(canvas, s, width, c)


static func _draw_grid(canvas: Image, grid: Dictionary, k: float) -> void:
	var gtype := str(grid.get("type", "square"))
	if grid.get("visible", true) == false or not (gtype in ["square", "iso"]):
		return
	var step := Store.f(grid.get("px", 100.0), 100.0) * k
	if step < 5.0:
		return
	var off := Store.v2(grid.get("offset", [0, 0])) * k
	var c := Store.color(grid.get("color", "#000000"), Color.BLACK)
	c.a = clampf(Store.f(grid.get("opacity", 0.25), 0.25), 0.0, 1.0) * 0.7
	var w := canvas.get_width()
	var h := canvas.get_height()
	var mask := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	if gtype == "iso":
		# wave 11 (KEY iso): the two diagonal line families of the 2:1 diamond lattice (MapGeo.iso_ab): a = x/w + y/dh
		# and b = y/dh − x/w at integers → per pixel column the lines sit every dh px (dh = diamond height); slope ½,
		# so one pixel per column draws them without gaps
		var dh := step * MapGeo.ISO_H
		if dh < 3.0:
			return
		for xi in w:
			var t := (float(xi) - off.x) / step * dh
			for y0: float in [fposmod(off.y - t, dh), fposmod(off.y + t, dh)]:
				var yy := y0
				while yy < h:
					mask.set_pixel(xi, int(yy), Color.WHITE)
					yy += dh
	else:
		var x := fposmod(off.x, step)
		while x < w:
			mask.fill_rect(Rect2i(int(x), 0, 1, h), Color.WHITE)
			x += step
		var y := fposmod(off.y, step)
		while y < h:
			mask.fill_rect(Rect2i(0, int(y), w, 1), Color.WHITE)
			y += step
	var src := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	src.fill(c)
	canvas.blend_rect_mask(src, mask, Rect2i(0, 0, w, h), Vector2i.ZERO)

# ================================================================ rasterizer

## Fill polygons (even-odd, so holes work) with alpha blending. Points in canvas px.
static func fill_polygons(canvas: Image, polys: Array, color: Color) -> void:
	if color.a <= 0.0:
		return
	var bounds := Rect2()
	var first := true
	var edges: Array = []      # [x0, y0, x1, y1] with y0 < y1
	for raw in polys:
		var poly := _simplify(raw as PackedVector2Array)
		var n := poly.size()
		if n < 3:
			continue
		for i in n:
			var a := poly[i]
			var b := poly[(i + 1) % n]
			if is_equal_approx(a.y, b.y):
				continue
			edges.append([a.x, a.y, b.x, b.y] if a.y < b.y else [b.x, b.y, a.x, a.y])
			if first:
				bounds = Rect2(a, Vector2.ZERO)
				first = false
			bounds = bounds.expand(a).expand(b)
	if edges.is_empty():
		return
	var cw := canvas.get_width()
	var ch := canvas.get_height()
	var x0 := clampi(floori(bounds.position.x), 0, cw)
	var y0 := clampi(floori(bounds.position.y), 0, ch)
	var x1 := clampi(ceili(bounds.end.x) + 1, 0, cw)
	var y1 := clampi(ceili(bounds.end.y) + 1, 0, ch)
	if x1 <= x0 or y1 <= y0:
		return
	var rw := x1 - x0
	var rh := y1 - y0
	# bucket edges by their first scanline (active edge table)
	var buckets: Array = []
	buckets.resize(rh)
	for e: Array in edges:
		var row := clampi(ceili(float(e[1]) - 0.5) - y0, 0, rh)
		if row >= rh:
			continue
		if buckets[row] == null:
			buckets[row] = []
		buckets[row].append(e)
	var mask := Image.create_empty(rw, rh, false, Image.FORMAT_RGBA8)
	var active: Array = []
	var any := false
	for row in rh:
		var yc := float(y0 + row) + 0.5
		if buckets[row] != null:
			active.append_array(buckets[row])
		var xs := PackedFloat32Array()
		var keep: Array = []
		for e: Array in active:
			if float(e[3]) <= yc:
				continue
			keep.append(e)
			if float(e[1]) <= yc:
				xs.append(float(e[0]) + (yc - float(e[1])) * (float(e[2]) - float(e[0])) / (float(e[3]) - float(e[1])))
		active = keep
		if xs.size() < 2:
			continue
		xs.sort()
		var i := 0
		while i + 1 < xs.size():
			var a := clampi(roundi(xs[i]) - x0, 0, rw)
			var b := clampi(roundi(xs[i + 1]) - x0, 0, rw)
			if b > a:
				mask.fill_rect(Rect2i(a, row, b - a, 1), Color.WHITE)
				any = true
			i += 2
	if not any:
		return
	var src := Image.create_empty(rw, rh, false, Image.FORMAT_RGBA8)
	src.fill(color)
	canvas.blend_rect_mask(src, mask, Rect2i(0, 0, rw, rh), Vector2i(x0, y0))


## Thick polyline (round joints / caps). Points in canvas px, width in px.
static func stroke(canvas: Image, pts: PackedVector2Array, width: float, color: Color) -> void:
	var p := _simplify(pts, 0.5)
	if p.size() < 2:
		return
	var polys := Geometry2D.offset_polyline(p, maxf(0.5, width * 0.5), Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND)
	fill_polygons(canvas, polys, color)


static func _scale(pts: PackedVector2Array, k: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(pts.size())
	for i in pts.size():
		out[i] = pts[i] * k
	return out


## Drop points closer than `eps` px to the previous kept one (smoothed outlines have thousands).
static func _simplify(pts: PackedVector2Array, eps: float = 0.75) -> PackedVector2Array:
	if pts.size() < 4:
		return pts
	var out := PackedVector2Array([pts[0]])
	var e2 := eps * eps
	for i in range(1, pts.size()):
		if pts[i].distance_squared_to(out[out.size() - 1]) >= e2:
			out.append(pts[i])
	return out


static func _arr(v: Variant) -> Array:
	return v if v is Array else []
