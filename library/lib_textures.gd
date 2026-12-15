class_name LibTextures
extends RefCounted
## Procedural, seamless (tileable) textures of the starter content: terrain, path strips, fill
## patterns and roofs. Pure Image / PackedByteArray work without GPU access — made for a worker
## thread (LibStarter.build). Everything is deterministic (fixed seeds).
##
##   var img := LibTextures.generate("grass")          # Image (RGBA8), see SPECS for the keys
##
## Tiling contract (also stored in the item meta, see library/README.md):
##   terrain / pattern / roof : S x S px, tileable in x and y, one tile covers `tile_cells` cells.
##   path                     : horizontally tileable strip; the image height is the path width
##                              (`path_width_cells` by default), one tile is `tile_cells` long.

const S := 512

## Stable id suffix, generator key, English name (translated at creation time), category,
## English tags, file, extra meta. Ids are "starter-" + id.
const SPECS: Array = [
	# ---- terrain (tileable ground), 2 x 2 cells per tile
	{"id": "terrain-grass", "gen": "grass", "name": "Grass", "category": "terrain", "tags": ["Nature"], "tile_cells": 2.0},
	{"id": "terrain-dirt", "gen": "dirt", "name": "Dirt", "category": "terrain", "tags": ["Nature"], "tile_cells": 2.0},
	{"id": "terrain-sand", "gen": "sand", "name": "Sand", "category": "terrain", "tags": ["Nature"], "tile_cells": 2.0},
	{"id": "terrain-stone", "gen": "rock", "name": "Rock", "category": "terrain", "tags": ["Stone"], "tile_cells": 2.0},
	{"id": "terrain-snow", "gen": "snow", "name": "Snow", "category": "terrain", "tags": ["Nature"], "tile_cells": 2.0},
	{"id": "terrain-water", "gen": "water", "name": "Water", "category": "terrain", "tags": ["Water"], "tile_cells": 2.0},
	{"id": "terrain-wood", "gen": "wood_floor", "name": "Wooden floor", "category": "terrain", "tags": ["Wood", "Building"], "tile_cells": 2.0},
	{"id": "terrain-cobble", "gen": "cobble", "name": "Cobblestone", "category": "terrain", "tags": ["Stone", "Building"], "tile_cells": 2.0},
	{"id": "terrain-cave", "gen": "cave", "name": "Cave floor", "category": "terrain", "tags": ["Stone", "Cave"], "tile_cells": 2.0},
	{"id": "terrain-lava", "gen": "lava", "name": "Lava", "category": "terrain", "tags": ["Fire"], "tile_cells": 2.0},
	# ---- path strips (tile horizontally, drawn along a path)
	{"id": "path-dirt-road", "gen": "dirt_road", "name": "Dirt road", "category": "path", "tags": ["Road"], "tile_cells": 2.0, "path_width_cells": 1.0},
	{"id": "path-cobble-road", "gen": "cobble_road", "name": "Cobbled road", "category": "path", "tags": ["Road", "Stone"], "tile_cells": 2.0, "path_width_cells": 1.0},
	{"id": "path-river", "gen": "river", "name": "River", "category": "path", "tags": ["Water"], "tile_cells": 4.0, "path_width_cells": 2.0},
	{"id": "path-fence", "gen": "fence", "name": "Wooden fence", "category": "path", "tags": ["Wood"], "tile_cells": 2.0, "path_width_cells": 0.5},
	{"id": "path-stone-wall", "gen": "stone_wall", "name": "Stone wall", "category": "path", "tags": ["Stone", "Building"], "tile_cells": 2.0, "path_width_cells": 0.5},
	{"id": "path-rope-bridge", "gen": "rope_bridge", "name": "Rope bridge", "category": "path", "tags": ["Wood"], "tile_cells": 2.0, "path_width_cells": 1.0},
	# ---- patterns (tileable fills)
	{"id": "pattern-stone-tiles", "gen": "stone_tiles", "name": "Stone tiles", "category": "pattern", "tags": ["Stone", "Building"], "tile_cells": 2.0},
	{"id": "pattern-planks", "gen": "planks", "name": "Wood planks", "category": "pattern", "tags": ["Wood", "Building"], "tile_cells": 2.0},
	{"id": "pattern-bricks", "gen": "bricks", "name": "Bricks", "category": "pattern", "tags": ["Stone", "Building"], "tile_cells": 2.0},
	{"id": "pattern-checker", "gen": "checker", "name": "Checkerboard", "category": "pattern", "tags": ["Stone", "Building"], "tile_cells": 2.0},
	{"id": "pattern-hex", "gen": "hex", "name": "Hex tiles", "category": "pattern", "tags": ["Stone", "Building"], "tile_cells": 2.0},
	# ---- roofs
	{"id": "roof-clay", "gen": "roof_clay", "name": "Clay roof tiles", "category": "roof", "tags": ["Building"], "tile_cells": 2.0},
	{"id": "roof-thatch", "gen": "roof_thatch", "name": "Thatched roof", "category": "roof", "tags": ["Building"], "tile_cells": 2.0},
]

## English label of the tag every item of a category gets (translated at creation time).
const CATEGORY_TAGS := {"terrain": "Terrain", "path": "Path", "pattern": "Pattern", "roof": "Roof"}


## Item meta the map editor needs for one spec (merged into the image meta by LibStarter).
static func meta_for(spec: Dictionary, img: Image) -> Dictionary:
	var meta := {"seamless": true, "tile_cells": float(spec["tile_cells"])}
	if str(spec["category"]) == "path":
		var width := float(spec["path_width_cells"])
		meta["tileable"] = "x"
		meta["path_width_cells"] = width
		meta["ppc"] = float(img.get_height()) / width
	else:
		meta["tileable"] = "xy"
		meta["ppc"] = float(img.get_width()) / float(spec["tile_cells"])
	return meta


## Build one texture. Returns null for an unknown key.
static func generate(key: String) -> Image:
	match key:
		"grass":
			var px := _ramp(_noise(11, 110.0, 4), _lut([[0.0, "#2f5a27"], [0.35, "#3f7430"], [0.65, "#538a3a"], [1.0, "#7da64a"]]), _noise(12, 7.0, 2), 150)
			var rng := _rng(13)
			_speckle(px, S, S, rng, 900, 1, 2, Color("#86b552"), 0.55)
			_speckle(px, S, S, rng, 700, 1, 2, Color("#274d22"), 0.5)
			_speckle(px, S, S, rng, 26, 2, 3, Color("#e8dc7a"), 0.9)
			return _img(S, S, px)
		"dirt":
			var px := _ramp(_noise(21, 130.0, 4), _lut([[0.0, "#4a3524"], [0.4, "#6b4d33"], [0.7, "#83613f"], [1.0, "#9c7a52"]]), _noise(22, 5.0, 2), 120)
			var rng := _rng(23)
			_speckle(px, S, S, rng, 500, 1, 3, Color("#3b2a1c"), 0.55)
			_speckle(px, S, S, rng, 260, 1, 3, Color("#b39a78"), 0.7)
			return _img(S, S, px)
		"sand":
			var px := _ramp(_noise(31, 150.0, 3), _lut([[0.0, "#c9a86a"], [0.5, "#dcc086"], [1.0, "#efd9a4"]]), _stretch(_noise(32, 14.0, 2, S, S / 8), S, S / 8, 8, false), 110, 180)
			_speckle(px, S, S, _rng(33), 1400, 1, 1, Color("#b08f55"), 0.45)
			return _img(S, S, px)
		"rock":
			var px := _ramp(_noise(41, 120.0, 5), _lut([[0.0, "#4d4f55"], [0.45, "#6c6f76"], [0.8, "#878a90"], [1.0, "#a3a6aa"]]), _noise(42, 60.0, 4, S, S, true), -170)
			_speckle(px, S, S, _rng(43), 500, 1, 2, Color("#3f4146"), 0.5)
			return _img(S, S, px)
		"snow":
			var px := _ramp(_noise(51, 160.0, 4), _lut([[0.0, "#c3d2e6"], [0.4, "#dde7f3"], [0.75, "#f1f5fa"], [1.0, "#ffffff"]]), _noise(52, 9.0, 2), 50)
			_speckle(px, S, S, _rng(53), 500, 1, 1, Color("#ffffff"), 0.9)
			return _img(S, S, px)
		"water":
			return _img(S, S, _ramp(_noise(61, 170.0, 3), _lut([[0.0, "#173f6e"], [0.45, "#22609a"], [0.8, "#3a86bd"], [0.93, "#7fc1de"], [1.0, "#d6f1f7"]]), _noise(62, 70.0, 3, S, S, true), 150, 200))
		"cave":
			var px := _ramp(_noise(71, 120.0, 5), _lut([[0.0, "#24211f"], [0.4, "#3a3531"], [0.75, "#504941"], [1.0, "#6a6156"]]), _noise(72, 45.0, 4, S, S, true), -150)
			var rng := _rng(73)
			_speckle(px, S, S, rng, 380, 1, 3, Color("#1b1917"), 0.6)
			_speckle(px, S, S, rng, 220, 1, 3, Color("#7d7468"), 0.65)
			return _img(S, S, px)
		"lava":
			return _img(S, S, _ramp(_noise(81, 120.0, 4, S, S, true), _lut([[0.0, "#fff3a0"], [0.1, "#ffb52e"], [0.22, "#f05a12"], [0.36, "#a11d0a"], [0.5, "#3a1410"], [0.75, "#231514"], [1.0, "#33211e"]]), _noise(82, 30.0, 3), 70, 330))
		"cobble":
			return _img(S, S, _cobbles(S, S, 8, 8, 91, Color("#7d7f86"), Color("#34312f"), false))
		"wood_floor":
			return _img(S, S, _tiles(S, S, 1, 4, {"base": Color("#8a5f38"), "vary": 0.16, "gap": 2, "mortar": Color("#2e1d10"), "offset": -1.0, "seed": 101,
				"grain": _stretch(_noise(102, 9.0, 3, S / 8, S), S / 8, S, 8, true), "grain_amt": 150, "bevel": 3}))
		"stone_tiles":
			return _img(S, S, _tiles(S, S, 2, 2, {"base": Color("#8b8d92"), "vary": 0.12, "gap": 4, "mortar": Color("#3a3a3e"), "offset": 0.0, "seed": 111,
				"grain": _noise(112, 40.0, 5), "grain_amt": 120, "bevel": 6}))
		"planks":
			return _img(S, S, _tiles(S, S, 2, 8, {"base": Color("#b08a5a"), "vary": 0.2, "gap": 2, "mortar": Color("#4a3320"), "offset": -1.0, "seed": 121,
				"grain": _stretch(_noise(122, 7.0, 3, S / 8, S), S / 8, S, 8, true), "grain_amt": 120, "bevel": 2}))
		"bricks":
			return _img(S, S, _tiles(S, S, 4, 8, {"base": Color("#9c4a36"), "vary": 0.2, "hue": 0.02, "gap": 4, "mortar": Color("#b9b0a2"), "offset": 0.5, "seed": 131,
				"grain": _noise(132, 10.0, 3), "grain_amt": 110, "bevel": 3}))
		"checker":
			return _img(S, S, _tiles(S, S, 4, 4, {"base": Color("#e6e1d6"), "alt": Color("#2f2d33"), "vary": 0.05, "gap": 2, "mortar": Color("#5a5650"), "offset": 0.0, "seed": 141,
				"grain": _noise(142, 60.0, 5, S, S, true), "grain_amt": 70, "bevel": 3}))
		"hex":
			return _img(S, S, _hexes(S, S, 7, 4, 151, Color("#a8937a"), Color("#4c4037")))
		"roof_clay":
			return _img(S, S, _tiles(S, S, 8, 8, {"base": Color("#b5553a"), "vary": 0.18, "hue": 0.015, "gap": 2, "mortar": Color("#4a1f16"), "offset": 0.5, "seed": 161,
				"grain": _noise(162, 12.0, 3), "grain_amt": 90, "bevel": 3, "shade_y": 0.5, "round": true}))
		"roof_thatch":
			var px := _ramp(_stretch(_noise(171, 5.0, 3, S, S / 8), S, S / 8, 8, false), _lut([[0.0, "#5e4a22"], [0.4, "#8f7434"], [0.75, "#b89a4c"], [1.0, "#dcc478"]]), _noise(172, 120.0, 3), 110, 300)
			_rows_shade(px, S, S, 4, 0.4)
			return _img(S, S, px)
		"dirt_road":
			return _path_soft(S, S / 2, _ramp(_noise(181, 90.0, 4, S, S / 2), _lut([[0.0, "#5d452d"], [0.5, "#7d603f"], [1.0, "#a08561"]]), _noise(182, 5.0, 2, S, S / 2), 110), 183, 34.0, [0.3, 0.7], Color.TRANSPARENT)
		"river":
			return _path_soft(S, S / 2, _ramp(_noise(191, 110.0, 3, S, S / 2), _lut([[0.0, "#1b4a7c"], [0.5, "#2a6ea6"], [0.85, "#4b97c6"], [1.0, "#bfe6f2"]]), _noise(192, 50.0, 3, S, S / 2, true), 140, 190), 193, 30.0, [], Color("#d9eef2"))
		"cobble_road":
			return _img(S, S / 2, _cobbles(S, S / 2, 10, 5, 201, Color("#8a8780"), Color("#3d3731"), true))
		"fence":
			return _fence(S, S / 4)
		"stone_wall":
			var px := _tiles(S, S / 4, 4, 2, {"base": Color("#85868c"), "vary": 0.16, "gap": 3, "mortar": Color("#2c2c30"), "offset": 0.5, "seed": 211,
				"grain": _noise(212, 16.0, 4, S, S / 4), "grain_amt": 110, "bevel": 5})
			return _img(S, S / 4, px)
		"rope_bridge":
			return _bridge(S, S / 2)
	return null

# ================================================================ building blocks

static func _rng(seed: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	return rng


static func _img(w: int, h: int, rgba: PackedByteArray) -> Image:
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, rgba)


## Seamless fractal noise, one byte per pixel (0 … 255, normalised). `period` = feature size in px.
static func _noise(seed: int, period: float, octaves: int = 4, w: int = S, h: int = S, ridged: bool = false) -> PackedByteArray:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = seed
	n.frequency = 1.0 / period
	n.fractal_type = FastNoiseLite.FRACTAL_RIDGED if ridged else FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	var img := n.get_seamless_image(w, h, false, false, 0.3, true)
	if img.get_format() != Image.FORMAT_L8:
		img.convert(Image.FORMAT_L8)
	return img.get_data()


## Stretch a noise field by an integer factor along x (`along_x`) or y with wrap-around linear
## interpolation — long fibres for wood grain, straw and sand ripples. Stays seamless.
static func _stretch(src: PackedByteArray, sw: int, sh: int, factor: int, along_x: bool) -> PackedByteArray:
	var w := sw * factor if along_x else sw
	var h := sh if along_x else sh * factor
	var out := PackedByteArray()
	out.resize(w * h)
	var i := 0
	if along_x:
		for y in h:
			var row := y * sw
			for x in w:
				var x0 := x / factor
				var f := x - x0 * factor
				var x1 := x0 + 1
				if x1 >= sw:
					x1 = 0
				out[i] = (src[row + x0] * (factor - f) + src[row + x1] * f) / factor
				i += 1
	else:
		for y in h:
			var y0 := y / factor
			var f := y - y0 * factor
			var y1 := y0 + 1
			if y1 >= sh:
				y1 = 0
			var r0 := y0 * sw
			var r1 := y1 * sw
			var g := factor - f
			for x in w:
				out[i] = (src[r0 + x] * g + src[r1 + x] * f) / factor
				i += 1
	return out


## 256-entry colour table (3 bytes each) from gradient stops [[pos, "#hex"], …].
static func _lut(stops: Array) -> PackedByteArray:
	var g := Gradient.new()
	var offs := PackedFloat32Array()
	var cols := PackedColorArray()
	for s: Array in stops:
		offs.append(float(s[0]))
		cols.append(Color(str(s[1])))
	g.offsets = offs
	g.colors = cols
	var out := PackedByteArray()
	out.resize(768)
	for i in 256:
		var c := g.sample(i / 255.0)
		out[i * 3] = c.r8
		out[i * 3 + 1] = c.g8
		out[i * 3 + 2] = c.b8
	return out


## Colour-map a noise field: value = 128 + (a - 128) * a_gain/256 + (b - 128) * b_amt/256.
static func _ramp(a: PackedByteArray, lut: PackedByteArray, b: PackedByteArray = PackedByteArray(), b_amt: int = 0, a_gain: int = 256) -> PackedByteArray:
	var n := a.size()
	var out := PackedByteArray()
	out.resize(n * 4)
	var has_b := b.size() == n and b_amt != 0
	var o := 0
	for i in n:
		var v := 128 + (((a[i] - 128) * a_gain) >> 8)
		if has_b:
			v += ((b[i] - 128) * b_amt) >> 8
		if v < 0:
			v = 0
		elif v > 255:
			v = 255
		v *= 3
		out[o] = lut[v]
		out[o + 1] = lut[v + 1]
		out[o + 2] = lut[v + 2]
		out[o + 3] = 255
		o += 4
	return out


## Scatter small round dots (pebbles, blades, sparkles) with wrap-around.
static func _speckle(px: PackedByteArray, w: int, h: int, rng: RandomNumberGenerator, count: int, rmin: int, rmax: int, color: Color, alpha: float) -> void:
	var cr := color.r8
	var cg := color.g8
	var cb := color.b8
	var a := int(alpha * 256.0)
	var ia := 256 - a
	for k in count:
		var cx := rng.randi_range(0, w - 1)
		var cy := rng.randi_range(0, h - 1)
		var r := rng.randi_range(rmin, rmax)
		var rr := r * r
		for dy in range(-r + 1, r):
			var y := posmod(cy + dy, h)
			for dx in range(-r + 1, r):
				if dx * dx + dy * dy >= rr:
					continue
				var o := (y * w + posmod(cx + dx, w)) * 4
				px[o] = (px[o] * ia + cr * a) >> 8
				px[o + 1] = (px[o + 1] * ia + cg * a) >> 8
				px[o + 2] = (px[o + 2] * ia + cb * a) >> 8


## Darken towards the top of each of `rows` horizontal bands (overlapping thatch layers).
static func _rows_shade(px: PackedByteArray, w: int, h: int, rows: int, amount: float) -> void:
	var th := h / rows
	for y in h:
		var py := y % th
		var t := float(py) / float(th)
		var k := int((1.0 - amount * (1.0 - t) * (1.0 - t)) * 256.0)
		if py < 3:
			k = int(k * 0.6)
		var o := y * w * 4
		for x in w:
			px[o] = (px[o] * k) >> 8
			px[o + 1] = (px[o + 1] * k) >> 8
			px[o + 2] = (px[o + 2] * k) >> 8
			o += 4


static func _tint(base: Color, rng: RandomNumberGenerator, vary: float, hue: float) -> Color:
	var v := clampf(base.v * (1.0 + rng.randf_range(-vary, vary)), 0.0, 1.0)
	return Color.from_hsv(fposmod(base.h + rng.randf_range(-hue, hue), 1.0), clampf(base.s * (1.0 + rng.randf_range(-vary, vary) * 0.5), 0.0, 1.0), v)


## Rectangular tiles / boards / bricks / shingles. cols must divide w, rows must divide h.
## o: base, alt (checker colour), vary, hue, gap (px), mortar, offset (row shift in tiles; < 0 =
## random per row), seed, grain (noise bytes), grain_amt (0 … 256), bevel (px), shade_y (0 … 1,
## shadow under the row above), round (rounded lower corners), clear_gap (transparent joints).
static func _tiles(w: int, h: int, cols: int, rows: int, o: Dictionary) -> PackedByteArray:
	var rng := _rng(int(o.get("seed", 1)))
	var tw := w / cols
	var th := h / rows
	var gap := int(o.get("gap", 2))
	var bevel := int(o.get("bevel", 0))
	var base: Color = o["base"]
	var has_alt := o.has("alt")
	var vary := float(o.get("vary", 0.1))
	var hue := float(o.get("hue", 0.0))
	var tr := PackedInt32Array()
	var tg := PackedInt32Array()
	var tb := PackedInt32Array()
	for r in rows:
		for c in cols:
			var src := base
			if has_alt and (r + c) % 2 == 1:
				src = o["alt"]
			var col := _tint(src, rng, vary, hue)
			tr.append(col.r8)
			tg.append(col.g8)
			tb.append(col.b8)
	var offset := float(o.get("offset", 0.0))
	var shift := PackedInt32Array()
	for r in rows:
		shift.append(rng.randi_range(0, w - 1) if offset < 0.0 else posmod(int(r * offset * tw), w))
	var mortar: Color = o.get("mortar", Color.BLACK)
	var mr := mortar.r8
	var mg := mortar.g8
	var mb := mortar.b8
	var clear_gap := bool(o.get("clear_gap", false))
	var grain: PackedByteArray = o.get("grain", PackedByteArray())
	var grain_amt := int(o.get("grain_amt", 0)) if grain.size() == w * h else 0
	var shade_y := float(o.get("shade_y", 0.0))
	var rounded := bool(o.get("round", false))
	var row_k := PackedInt32Array()            # brightness per pixel row inside a tile
	for py in th:
		var t := float(py) / float(th)
		row_k.append(int((1.0 - shade_y * (1.0 - t) * (1.0 - t)) * 256.0))
	var bev := PackedInt32Array()              # brightness by distance to the joint
	for d in bevel + 1:
		bev.append(int(lerpf(0.62, 1.0, float(d) / float(maxi(1, bevel))) * 256.0))
	var corner := th / 3
	var out := PackedByteArray()
	out.resize(w * h * 4)
	var i := 0
	var p := 0
	for y in h:
		var row := y / th
		var py := y - row * th
		var dy := mini(py, th - 1 - py)
		var sh := shift[row]
		var rb := row * cols
		var ky := row_k[py]
		for x in w:
			var xx := x + sh
			if xx >= w:
				xx -= w
			var col := xx / tw
			var qx := xx - col * tw
			var dx := mini(qx, tw - 1 - qx)
			var d := mini(dx, dy)
			if rounded and py > th - corner and dx < corner:
				# rounded lower corners of a shingle
				var ex := corner - dx
				var ey := py - (th - corner)
				var dist := corner - int(sqrt(float(ex * ex + ey * ey)))
				d = mini(d, dist)
			var gk := 256
			if grain_amt != 0:
				gk += ((grain[i] - 128) * grain_amt) >> 8
			if d < gap:
				out[p] = mini(255, (mr * gk) >> 8)
				out[p + 1] = mini(255, (mg * gk) >> 8)
				out[p + 2] = mini(255, (mb * gk) >> 8)
				out[p + 3] = 0 if clear_gap else 255
			else:
				var k := (gk * ky) >> 8
				var e := d - gap
				if e < bevel:
					k = (k * bev[e]) >> 8
				var t := rb + col
				out[p] = mini(255, (tr[t] * k) >> 8)
				out[p + 1] = mini(255, (tg[t] * k) >> 8)
				out[p + 2] = mini(255, (tb[t] * k) >> 8)
				out[p + 3] = 255
			i += 1
			p += 4
	return out


## Rounded stones from a periodic Voronoi diagram (jittered grid). `road` = strip with stones that
## end at a ragged, transparent top / bottom edge.
static func _cobbles(w: int, h: int, cols: int, rows: int, seed: int, base: Color, mortar: Color, road: bool) -> PackedByteArray:
	var rng := _rng(seed)
	var cw := float(w) / cols
	var ch := float(h) / rows
	var n := cols * rows
	var sx := PackedFloat32Array()
	var sy := PackedFloat32Array()
	var tr := PackedInt32Array()
	var tg := PackedInt32Array()
	var tb := PackedInt32Array()
	for r in rows:
		for c in cols:
			sx.append((c + 0.5 + rng.randf_range(-0.36, 0.36)) * cw)
			sy.append((r + 0.5 + rng.randf_range(-0.36, 0.36)) * ch)
			var col := _tint(base, rng, 0.2, 0.02)
			tr.append(col.r8)
			tg.append(col.g8)
			tb.append(col.b8)
	# the 9 candidate sites of every grid cell, already shifted for wrap-around
	var nx := PackedFloat32Array()
	var ny := PackedFloat32Array()
	var ni := PackedInt32Array()
	for r in rows:
		for c in cols:
			for oy in [-1, 0, 1]:
				for ox in [-1, 0, 1]:
					var cc: int = c + ox
					var rr: int = r + oy
					var wc := posmod(cc, cols)
					var wr := posmod(rr, rows)
					var idx := wr * cols + wc
					if road and wr != rr:
						# strips do not wrap vertically: push the site far away
						nx.append(-99999.0)
						ny.append(-99999.0)
					else:
						nx.append(sx[idx] + (cc - wc) * cw)
						ny.append(sy[idx] + (rr - wr) * ch)
					ni.append(idx)
	var grain := _noise(seed + 1, 14.0, 3, w, h)
	var mr := mortar.r8
	var mg := mortar.g8
	var mb := mortar.b8
	var out := PackedByteArray()
	out.resize(w * h * 4)
	var p := 0
	var i := 0
	var gap := 3.2
	for y in h:
		var fy := float(y) + 0.5
		var crow := mini(rows - 1, int(fy / ch)) * cols
		for x in w:
			var fx := float(x) + 0.5
			var b := (crow + mini(cols - 1, int(fx / cw))) * 9
			var d1 := 1e12
			var d2 := 1e12
			var id := 0
			for k in 9:
				var ddx := fx - nx[b + k]
				var ddy := fy - ny[b + k]
				var dd := ddx * ddx + ddy * ddy
				if dd < d1:
					d2 = d1
					d1 = dd
					id = ni[b + k]
				elif dd < d2:
					d2 = dd
			var e := (sqrt(d2) - sqrt(d1)) * 0.5        # ~ distance to the joint
			var gk := 256 + (((grain[i] - 128) * 110) >> 8)
			var alpha := 255
			if road:
				# no vertical wrap: stones are rounded off at the strip edge, the mortar bed ends
				# a little further in with a ragged, transparent rim
				var edge := minf(fy, float(h) - fy)
				e = minf(e, edge - 4.0)
				if e < gap:
					alpha = clampi(int((edge - 5.0 + (grain[i] - 128) * 0.05) * 32.0), 0, 255)
			if e < gap:
				out[p] = mini(255, (mr * gk) >> 8)
				out[p + 1] = mini(255, (mg * gk) >> 8)
				out[p + 2] = mini(255, (mb * gk) >> 8)
				out[p + 3] = alpha
			else:
				var k := gk
				if e < gap + 9.0:
					k = int(k * (0.6 + 0.4 * (e - gap) / 9.0))
				out[p] = mini(255, (tr[id] * k) >> 8)
				out[p + 1] = mini(255, (tg[id] * k) >> 8)
				out[p + 2] = mini(255, (tb[id] * k) >> 8)
				out[p + 3] = 255
			p += 4
			i += 1
	return out


## Hexagonal tiles; `nx` hexes across, `ny` double rows down (stretched by ~1 % to tile exactly).
static func _hexes(w: int, h: int, hx: int, hy: int, seed: int, base: Color, mortar: Color) -> PackedByteArray:
	var rng := _rng(seed)
	# lattice in units of the hex radius: columns sqrt(3) apart, rows 1.5 apart, odd rows shifted
	var ux := hx * sqrt(3.0) / float(w)
	var uy := hy * 3.0 / float(h)
	var rows := hy * 2
	var tr := PackedInt32Array()
	var tg := PackedInt32Array()
	var tb := PackedInt32Array()
	for k in rows * hx:
		var col := _tint(base, rng, 0.16, 0.025)
		tr.append(col.r8)
		tg.append(col.g8)
		tb.append(col.b8)
	var grain := _noise(seed + 1, 30.0, 4, w, h)
	var mr := mortar.r8
	var mg := mortar.g8
	var mb := mortar.b8
	var s3 := sqrt(3.0)
	var px_per_unit := float(w) / (hx * s3)
	var out := PackedByteArray()
	out.resize(w * h * 4)
	var p := 0
	var i := 0
	for y in h:
		var v := (float(y) + 0.5) * uy
		var r0 := int(floor(v / 1.5))
		for x in w:
			var u := (float(x) + 0.5) * ux
			var best := 1e9
			var id := 0
			var bdx := 0.0
			var bdy := 0.0
			for k in 4:
				var rr := r0 + (k >> 1)
				var off := 0.5 * s3 if (rr & 1) == 1 else 0.0
				var cc := int(floor((u - off) / s3)) + (k & 1)
				var dx := u - (cc * s3 + off)
				var dy := v - rr * 1.5
				var dd := dx * dx + dy * dy
				if dd < best:
					best = dd
					bdx = absf(dx)
					bdy = absf(dy)
					id = posmod(rr, rows) * hx + posmod(cc, hx)
			# distance to the hex border (pointy top): inner radius sqrt(3)/2
			var e := (s3 * 0.5 - maxf(bdx, bdx * 0.5 + bdy * s3 * 0.5)) * px_per_unit
			var gk := 256 + (((grain[i] - 128) * 100) >> 8)
			if e < 2.5:
				out[p] = mini(255, (mr * gk) >> 8)
				out[p + 1] = mini(255, (mg * gk) >> 8)
				out[p + 2] = mini(255, (mb * gk) >> 8)
			else:
				var k := gk
				if e < 7.5:
					k = int(k * (0.7 + 0.3 * (e - 2.5) / 5.0))
				out[p] = mini(255, (tr[id] * k) >> 8)
				out[p + 1] = mini(255, (tg[id] * k) >> 8)
				out[p + 2] = mini(255, (tb[id] * k) >> 8)
			out[p + 3] = 255
			p += 4
			i += 1
	return out


## Soft-edged strip (road, river): the opaque colour field fades out towards a wavy top / bottom
## edge. `ruts` = relative y positions of darker wheel tracks, `foam` = lighter rim colour.
static func _path_soft(w: int, h: int, px: PackedByteArray, seed: int, fade: float, ruts: Array, foam: Color) -> Image:
	var wave := _noise(seed, 90.0, 3, w, 16)         # one seamless row per edge
	var has_foam := foam.a > 0.0
	var fr := foam.r8
	var fg := foam.g8
	var fb := foam.b8
	var rut_k := PackedInt32Array()
	for y in h:
		var k := 1.0
		for r: float in ruts:
			var d := (float(y) / float(h) - r) / 0.07
			k -= 0.2 * exp(-d * d)
		rut_k.append(int(k * 256.0))
	for x in w:
		var top := 6.0 + wave[x] * 0.09
		var bottom := 6.0 + wave[8 * w + x] * 0.09
		for y in h:
			var e := minf(float(y) - top, float(h - 1 - y) - bottom)
			var o := (y * w + x) * 4
			if e <= 0.0:
				px[o + 3] = 0
				continue
			var k := rut_k[y]
			if k != 256:
				px[o] = (px[o] * k) >> 8
				px[o + 1] = (px[o + 1] * k) >> 8
				px[o + 2] = (px[o + 2] * k) >> 8
			if e < fade:
				var t := e / fade
				if has_foam:
					var f := int((1.0 - t) * (1.0 - t) * 200.0)
					px[o] = (px[o] * (256 - f) + fr * f) >> 8
					px[o + 1] = (px[o + 1] * (256 - f) + fg * f) >> 8
					px[o + 2] = (px[o + 2] * (256 - f) + fb * f) >> 8
				px[o + 3] = int(minf(1.0, t * (2.2 if has_foam else 1.3)) * 255.0)
	return _img(w, h, px)


static func _fill(px: PackedByteArray, w: int, h: int, r: Rect2i, c: Color, grain: PackedByteArray, amt: int) -> void:
	var cr := c.r8
	var cg := c.g8
	var cb := c.b8
	for y in range(maxi(0, r.position.y), mini(h, r.end.y)):
		for x in range(r.position.x, r.end.x):
			var xx := posmod(x, w)
			var i := y * w + xx
			var k := 256 + (((grain[i] - 128) * amt) >> 8)
			# darker rim
			if y == r.position.y or y == r.end.y - 1 or x == r.position.x or x == r.end.x - 1:
				k = (k * 150) >> 8
			var o := i * 4
			px[o] = mini(255, (cr * k) >> 8)
			px[o + 1] = mini(255, (cg * k) >> 8)
			px[o + 2] = mini(255, (cb * k) >> 8)
			px[o + 3] = 255


## Top view of a wooden fence: two thin rails and a post every quarter tile; the rest is transparent.
static func _fence(w: int, h: int) -> Image:
	var px := PackedByteArray()
	px.resize(w * h * 4)
	var grain := _stretch(_noise(221, 6.0, 3, w / 8, h), w / 8, h, 8, true)
	var rail := Color("#8a6238")
	var mid := h / 2
	_fill(px, w, h, Rect2i(0, mid - 9, w, 18), rail, grain, 150)
	var rng := _rng(222)
	var step := w / 4
	for k in 4:
		var post := _tint(Color("#6d4a28"), rng, 0.12, 0.0)
		var cx := k * step + step / 2
		_fill(px, w, h, Rect2i(cx - 20, mid - 20, 40, 40), post, grain, 120)
		_fill(px, w, h, Rect2i(cx - 9, mid - 9, 18, 18), post.lightened(0.18), grain, 90)
	return _img(w, h, px)


## Planks laid across the path with rope rails along both edges; gaps between planks are transparent.
static func _bridge(w: int, h: int) -> Image:
	var px := PackedByteArray()
	px.resize(w * h * 4)
	var grain := _stretch(_noise(231, 6.0, 3, w, h / 8), w, h / 8, 8, false)
	var rng := _rng(232)
	var n := 8
	var pw := w / n
	for k in n:
		var plank := _tint(Color("#94683c"), rng, 0.16, 0.01)
		var top := 14 + rng.randi_range(0, 8)
		var bottom := h - 14 - rng.randi_range(0, 8)
		_fill(px, w, h, Rect2i(k * pw + 4, top, pw - 8, bottom - top), plank, grain, 150)
	# ropes: twisted look from alternating shades
	var rope_a := Color("#c9ae7a")
	var rope_b := Color("#8f7648")
	for edge in [26, h - 34]:
		for x in w:
			var c := rope_a if (x / 6) % 2 == 0 else rope_b
			for y in range(edge, edge + 8):
				var o := (y * w + x) * 4
				var k := 256 if y > edge and y < edge + 7 else 150
				px[o] = (c.r8 * k) >> 8
				px[o + 1] = (c.g8 * k) >> 8
				px[o + 2] = (c.b8 * k) >> 8
				px[o + 3] = 255
	return _img(w, h, px)
