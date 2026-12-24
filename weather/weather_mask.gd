class_name WeatherMask
extends RefCounted
## Zones ("Prepare map") of a level → what the weather needs: where the sky is open, light through openings, ground,
## relative heights, places for puddles, the openings themselves. Static, no nodes, no files, no shared state: made for a
## worker (hand over masks nobody paints on meanwhile). Rules: the table at _solve().
##
##   var m := WeatherMask.build(size_px, cell_px, [{"id", "mask", "xform", "size"}], {"outdoor": true})
##
## PICTURES bottom → top. look (optional) = a small uncompressed copy of the picture, a few hundred px: with it puddles
##   keep off painted water and busy spots and are fainter on dark ground, and a snow cover leaves water and paths readable.
##   water (optional) = Image, every pixel with R > 0 is water (ground of the prepared picture), laid like the mask.
##   mask = MapPrep.load_mask() (null = no zones), xform = MapFit.xform(img, natural), size = the
##   `natural` used for it. id (optional, best the id of the placed picture) keeps the ids of the openings stable.
##   The topmost zone that is set wins. The kinds are read texel by texel, never filtered.
## OPTS (also the keys of a level in sky_stack / build_stack, there with "pictures")
##   outdoor = true          what UNSET means: open sky or not
##   roofs = []              [{"points": PackedVector2Array (level px), "visible": players see it}]
##   openings_open = {}      {opening id: bool}, missing = open
##   roles = {}              {opening id: "ceiling" | "floor"}, missing = guessed
##   level_below = false     is there a level below? (needed for "floor"; build_stack sets it)
##   sky_above = null        Image of sky_stack() for this level; null = nothing above
##   seed = 7                puddles
##   waters = []             [PackedVector2Array (level px)]: drawn water, takes no snow
##   base = {}               result of raster() for the same size and pictures: saves the slow part when only roofs /
##                           openings changed (it comes back as result.base)
## RESULT (positions in LEVEL px)
##   exposure: Image RGBA8 + mipmaps, long side 1024. R open sky, G light / weather through openings (already includes
##     open / closed and the levels above), B how well snow cover lies (rock ROCK_SNOW), A ground that carries water and
##     tracks. Exposed = max(R, G).
##   heights: Image L8 + mipmaps, own size: a texel is never finer than 4 weather px (60 per cell; snow collision)
##   puddles: Array[Vector4] (centre x, y, half axes); one per 5 × 5 cells at most, MAX_PUDDLES in all
##   puddle_tones: PackedFloat32Array, brightness 0 … 1 of the picture under each (1 without `look`)
##   openings: Array[{id, role, auto_role, open, rect: Rect2, area: px², center: a point inside, sky: 0 … 1}]
##   snow: Image RG8 for the snow cover: R water, G brightness of the surroundings; null without `look` and water
##   covered: Image L8 + mipmaps, painted roofs and tents: dry and bare, but in the light of the open sky; null = none
##   shafts: Array[{rect, area, center}], places lit through a hole in the floor of the level above
##   has_zones, has_outside (false = underground: only then the engine tints the rooms)

const EXPOSURE_LONG := 1024
const HEIGHTS_LONG := 1024
## Weather px per cell, and the finest height texel in weather px.
const CELL_WX := 60.0
const HEIGHT_TEXEL_WX := 4.0
const H_ROCK := 0.78
const H_BOULDER := 0.30
const H_HOUSE := 0.29
const H_COVERED := 0.24
## Rock thinner than this many cells is a boulder or a drawn wall, no massif.
const THIN_ROCK := 1.5
## Snow cover on rock: a little less than on the ground beside it.
const ROCK_SNOW := 0.8
## Without painted outside a level open to the sky counts as "outside" from this share of unset ground on (a cave with a
## few unset spots stays a cave).
const UNSET_OUTSIDE := 0.2
const PUDDLE_CELLS := 5.0
const MAX_PUDDLES := 1024
## Spread of the colours from which on the ground is too busy for a puddle.
const MAX_BUSY := 0.15
## So much may the middle of a puddle differ from its rim, or one half from the other: else it is a tree or a shore.
const MAX_STEP := 0.085
const RINGS: Array[float] = [0.5, 1.0, 1.35]
## Share of water in the picture that keeps a puddle away.
const NEAR_WATER := 0.2

const _OUT := MapPrep.OUTSIDE
const _INN := MapPrep.INTERIOR
const _ROCK := MapPrep.ROCK
const _COV := MapPrep.COVERED
const _BRK := MapPrep.BREAKTHROUGH   # in a raster: 5 … 255 = opening, 6 … with a label


static func build(size_px: Vector2, cell_px: float, pictures: Array, opts: Dictionary = {}) -> Dictionary:
	if not _usable(size_px, cell_px):
		return _nothing()
	var base: Dictionary = opts.get("base", {})
	if base.is_empty():
		base = raster(size_px, pictures)
	var s := _solve(base, size_px, cell_px, opts, false)
	var expo: Image = s["exposure"]
	if not base.has("snow"):
		base["snow"] = _snow_look(size_px, cell_px, pictures, opts.get("waters", []))
	var tones := PackedFloat32Array()
	var puddles := _puddles(s["bytes"], base["size"], size_px, cell_px, int(opts.get("seed", 7)), _looks(pictures), tones, base["snow"])
	expo.generate_mipmaps()
	if s["covered"] != null:
		(s["covered"] as Image).generate_mipmaps()
	(s["heights"] as Image).generate_mipmaps()
	return {"exposure": expo, "heights": s["heights"], "puddles": puddles, "puddle_tones": tones, "openings": s["openings"], "shafts": s["shafts"], "covered": s["covered"],
		"has_zones": base["has_zones"], "has_outside": s["has_outside"], "snow": base["snow"], "base": base}


## What the sky does above each level: levels bottom → top (MapLevels.list), each = OPTS + "pictures". result[i] belongs
## into opts.sky_above of level i: RG8, R = reaches an opening in the ceiling, G = falls through an open hole in the floor
## above. null = nothing above, or no opening that could matter.
static func sky_stack(size_px: Vector2, cell_px: float, levels: Array) -> Array:
	var out := []
	out.resize(levels.size())
	if not _usable(size_px, cell_px):
		return out
	var holes := []
	for l: Dictionary in levels:
		holes.append(_has_opening(l))
	for i in range(levels.size() - 2, -1, -1):
		if not (holes[i] or holes[i + 1]):
			continue
		var l: Dictionary = (levels[i + 1] as Dictionary).duplicate()
		l["level_below"] = true
		l["sky_above"] = out[i + 1]
		var base: Dictionary = l.get("base", {})
		if base.is_empty():
			base = raster(size_px, l.get("pictures", []))
		out[i] = _solve(base, size_px, cell_px, l, true)["down"]
	return out


## build() for some levels of a map (indices; [] = all) with the levels above taken into account → {index: result}.
static func build_stack(size_px: Vector2, cell_px: float, levels: Array, only: Array = []) -> Dictionary:
	var ls := []
	for i in levels.size():
		var l: Dictionary = (levels[i] as Dictionary).duplicate()
		if _usable(size_px, cell_px) and (l.get("base", {}) as Dictionary).is_empty() and (_has_opening(l) or only.is_empty() or i in only):
			l["base"] = raster(size_px, l.get("pictures", []))
		ls.append(l)
	var sky := sky_stack(size_px, cell_px, ls)
	var out := {}
	for i in ls.size():
		if only.is_empty() or i in only:
			var l: Dictionary = ls[i]
			l["sky_above"] = sky[i]
			l["level_below"] = i > 0
			out[i] = build(size_px, cell_px, l.get("pictures", []), l)
	return out


## The kinds of the level, one byte per texel: {size, kinds, ids: {value: opening id}, has_zones}. Read only.
static func raster(size_px: Vector2, pictures: Array) -> Dictionary:
	var dim := _dim(size_px, EXPOSURE_LONG)
	var w := dim.x
	var k := PackedByteArray()
	k.resize(w * dim.y)
	var ids := {}
	var next := [_BRK + 1]
	var empty := true
	for n in pictures.size():
		var pic: Dictionary = pictures[n]
		var src := _kinds(pic)
		if src.is_empty():
			continue
		var mask: Image = pic["mask"]
		var mw := mask.get_width()
		var mh := mask.get_height()
		_label(src, mw, mh, str(pic.get("id", n)), ids, next)
		var xf: Transform2D = pic["xform"]
		var ps: Vector2 = pic["size"]
		# texel of the level → texel of the mask
		var m := Transform2D(0.0, Vector2(mw, mh) / ps, 0.0, Vector2.ZERO) * xf.affine_inverse() \
				* Transform2D(0.0, size_px / Vector2(dim), 0.0, Vector2.ZERO)
		if empty and dim == mask.get_size() and m.origin.length() < 0.01 and m.x.distance_to(Vector2.RIGHT) * w < 0.01 and m.y.distance_to(Vector2.DOWN) * dim.y < 0.01:
			k = src
			empty = false
			continue
		empty = false
		var du := float(m.x.x)
		var dv := float(m.x.y)
		for y in dim.y:
			var u0 := float(m.origin.x) + m.y.x * (y + 0.5) + du * 0.5
			var v0 := float(m.origin.y) + m.y.y * (y + 0.5) + dv * 0.5
			var cut := _clip(v0, dv, mh, _clip(u0, du, mw, Vector2i(0, w)))
			var u := u0 + du * cut.x
			var v := v0 + dv * cut.x
			var i := y * w + cut.x
			if absf(dv) < 0.0000001:
				var row := int(v) * mw
				for x in range(cut.x, cut.y):
					var c := src[row + int(u)]
					if c:
						k[i] = c
					i += 1
					u += du
			else:
				for x in range(cut.x, cut.y):
					var c := src[int(v) * mw + int(u)]
					if c:
						k[i] = c
					i += 1
					u += du
					v += dv
	return {"size": dim, "kinds": k, "ids": ids, "has_zones": k.count(0) < k.size()}


## The openings of raster() in an editor: [{id, center: a point inside, level px}], in the order of the pictures.
static func places(size_px: Vector2, pictures: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _usable(size_px, 1.0) or not _has_opening({"pictures": pictures}):
		return out
	var base := raster(size_px, pictures)
	var k: PackedByteArray = base["kinds"]
	var w: int = base["size"].x
	for c: int in base["ids"]:
		var first := k.find(c)
		if first < 0:
			continue                 # under another picture
		# the middle texel of the longest run
		var best := Vector2i(first, 0)
		var i := first
		while i >= 0:
			var to := i + 1
			while to % w != 0 and k[to] == c:
				to += 1
			if to - i > best.y:
				best = Vector2i(i, to - i)
			i = k.find(c, to) if to < k.size() else -1
		var at := best.x + best.y / 2
		out.append({"id": base["ids"][c], "center": (Vector2(at % w, at / w) + Vector2(0.5, 0.5)) * size_px / Vector2(base["size"])})
	return out


## [weather gets in anywhere (open sky or an open hole), open sky anywhere] of an exposure.
static func openness(exposure: Image) -> Array[bool]:
	var small := exposure.duplicate() as Image
	small.clear_mipmaps()
	small.convert(Image.FORMAT_RG8)
	var d := small.get_data()
	var any := d.count(0) < d.size()
	small.convert(Image.FORMAT_R8)
	d = small.get_data()
	return [any, d.count(0) < d.size()]

# ================================================================ raster

static func _usable(size_px: Vector2, cell_px: float) -> bool:
	return size_px.is_finite() and size_px.x >= 1.0 and size_px.y >= 1.0 and is_finite(cell_px) and cell_px > 0.0


static func _nothing() -> Dictionary:
	var e := Image.create_empty(4, 4, true, Image.FORMAT_RGBA8)
	var h := Image.create_empty(4, 4, true, Image.FORMAT_L8)
	return {"exposure": e, "heights": h, "puddles": [] as Array[Vector4], "puddle_tones": PackedFloat32Array(),
		"openings": [] as Array[Dictionary], "shafts": [] as Array[Dictionary],
		"has_zones": false, "has_outside": false, "base": {}}


static func _dim(size_px: Vector2, long: int) -> Vector2i:
	var f := long / maxf(size_px.x, size_px.y)
	return Vector2i(maxi(4, roundi(size_px.x * f)), maxi(4, roundi(size_px.y * f)))


# the kinds of one picture ([] = none, or not usable)
static func _kinds(pic: Dictionary) -> PackedByteArray:
	var mask: Image = pic.get("mask")
	var xf: Transform2D = pic.get("xform", Transform2D.IDENTITY)
	var ps: Vector2 = pic.get("size", Vector2.ZERO)
	if mask == null or mask.is_empty() or ps.x <= 0.0 or ps.y <= 0.0 or not xf.is_finite() or absf(xf.determinant()) < 0.000000001:
		return PackedByteArray()
	if not MapPrep.mask_valid(mask):
		return PackedByteArray()
	var img := mask.duplicate() as Image
	img.clear_mipmaps()
	img.convert(Image.FORMAT_R8)
	return img.get_data()


static func _has_opening(level: Dictionary) -> bool:
	var base: Dictionary = level.get("base", {})
	if not base.is_empty():
		return not (base["ids"] as Dictionary).is_empty()
	for pic: Dictionary in level.get("pictures", []):
		if _kinds(pic).has(_BRK):
			return true
	return false


# give every connected opening of a mask its own value. The id comes from the picture and the opening's first texel in it:
# it survives moving, turning and scaling the picture and changes elsewhere in the mask.
static func _label(src: PackedByteArray, w: int, h: int, pic_id: String, ids: Dictionary, next: Array) -> void:
	var at := src.find(_BRK)
	while at >= 0:
		var id := "%s:%d_%d" % [pic_id, at % w, at / w]
		if next[0] > 255:
			ids[_BRK] = ids.get(_BRK, id)    # more than 250: the rest shares one entry
			return
		var c: int = next[0]
		next[0] += 1
		ids[c] = id
		var stack := PackedInt32Array([at])
		src[at] = c
		while not stack.is_empty():
			var i := stack[stack.size() - 1]
			stack.resize(stack.size() - 1)
			var x := i % w
			if x > 0 and src[i - 1] == _BRK:
				src[i - 1] = c
				stack.append(i - 1)
			if x < w - 1 and src[i + 1] == _BRK:
				src[i + 1] = c
				stack.append(i + 1)
			if i >= w and src[i - w] == _BRK:
				src[i - w] = c
				stack.append(i - w)
			if i + w < src.size() and src[i + w] == _BRK:
				src[i + w] = c
				stack.append(i + w)
		at = src.find(_BRK, at)


# the part of span (x from, to) where 0 <= a + d * x < limit
static func _clip(a: float, d: float, limit: int, span: Vector2i) -> Vector2i:
	var hi := limit - 0.00001
	var x0 := span.x
	var x1 := span.y
	if absf(d) < 0.0000001:
		return span if a >= 0.0 and a < hi else Vector2i.ZERO
	var p := (0.0 if d > 0.0 else hi) - a
	var q := (hi if d > 0.0 else 0.0) - a
	x0 = maxi(x0, ceili(clampf(p / d, -1.0, 100000.0)))
	x1 = mini(x1, floori(clampf(q / d, -2.0, 100000.0)) + 1)
	while x0 < x1 and (a + d * x0 < 0.0 or a + d * x0 > hi):
		x0 += 1
	while x0 < x1 and (a + d * (x1 - 1) < 0.0 or a + d * (x1 - 1) > hi):
		x1 -= 1
	return Vector2i(x0, x1) if x0 < x1 else Vector2i.ZERO

# ================================================================ rules

static func _root(p: PackedInt32Array, i: int) -> int:
	while p[i] != i:
		i = p[i]
	return i


## The table (own value of a texel; what a level hands down to the one below):
##   OUTSIDE, unset + outdoor   R 1  A 1  h 0            down 1
##   unset, not outdoor         R 0  A 1  h 0            down 0
##   INTERIOR                   G through  A 1  h house, cave 0     down 0
##   COVERED                    G through  A 1  h covered (underground 0)     down 0
##   ROCK                       R 1 if the map has outside, else 0; A 0; h massif / boulder     down 0
##   opening in the ceiling     G = open ? sky above (1 on top) : 0;  A 1  h 0     down = G
##   opening in the floor       R 1 beside outside, else G through;  A 0 while open;  h 0     down = open ? own : 0
##   roof players see           R 1  G 0  A 0  h house;  hidden: R 0.  Ground under a roof hands down 0
##   B (snow cover) = A, but ROCK_SNOW on rock.
##   (through = what falls through an open hole in the floor of the level above)
static func _solve(base: Dictionary, size_px: Vector2, cell_px: float, opts: Dictionary, want_down: bool) -> Dictionary:
	var dim: Vector2i = base["size"]
	var w := dim.x
	var h := dim.y
	var k: PackedByteArray = base["kinds"]
	var ids: Dictionary = base["ids"]
	var outdoor := bool(opts.get("outdoor", true))
	# ---- runs: rectangles of one kind, one row or several equal rows high
	var ry := PackedInt32Array()
	var rh := PackedInt32Array()
	var rx := PackedInt32Array()
	var re := PackedInt32Array()
	var rk := PackedInt32Array()
	var par := PackedInt32Array()
	# contacts of two runs of different kinds: a, b, length
	var ca := PackedInt32Array()
	var cb := PackedInt32Array()
	var cl := PackedInt32Array()
	var by_label := {}
	var prev_a := 0
	var prev_b := 0
	var y := 0
	while y < h:
		var row := k.slice(y * w, y * w + w)
		var tall := 1
		while y + tall < h and k.slice((y + tall) * w, (y + tall) * w + w) == row:
			tall += 1
		var first := rx.size()
		var x := 0
		var start := 0
		var cur := row[0]
		for c in row:
			if c != cur:
				ry.append(y); rh.append(tall); rx.append(start); re.append(x); rk.append(cur)
				start = x
				cur = c
			x += 1
		ry.append(y); rh.append(tall); rx.append(start); re.append(w); rk.append(cur)
		for i in range(first, rx.size()):
			par.append(i)
			var c := rk[i]
			if c >= _BRK:
				if by_label.has(c):
					par[i] = _root(par, by_label[c])
				else:
					by_label[c] = i
			if i > first:
				if c >= _BRK and rk[i - 1] >= _BRK:
					par[_root(par, i)] = _root(par, i - 1)
				else:
					ca.append(i - 1); cb.append(i); cl.append(tall)
		# against the row above
		var a := prev_a
		var b := first
		while a < prev_b and b < rx.size():
			var over := mini(re[a], re[b]) - maxi(rx[a], rx[b])
			if over > 0:
				if rk[a] == rk[b] or (rk[a] >= _BRK and rk[b] >= _BRK):
					var ra := _root(par, a)
					var rb := _root(par, b)
					if ra != rb:
						par[maxi(ra, rb)] = mini(ra, rb)
				else:
					ca.append(a); cb.append(b); cl.append(over)
			if re[a] < re[b]:
				a += 1
			else:
				b += 1
		prev_a = first
		prev_b = rx.size()
		y += tall
	# ---- areas
	var n := rx.size()
	var area := PackedInt64Array()
	area.resize(n)
	var edge := PackedInt64Array()
	edge.resize(n)
	var outs := PackedInt64Array()
	outs.resize(n)
	var rocks := PackedInt64Array()
	rocks.resize(n)
	for i in n:
		par[i] = _root(par, i)
		area[par[i]] += (re[i] - rx[i]) * rh[i]
	for i in ca.size():
		edge[par[ca[i]]] += cl[i]
		edge[par[cb[i]]] += cl[i]
	var texel := size_px.x / w / cell_px      # cells
	var solid := func(r: int) -> bool: return edge[r] == 0 or 2.0 * area[r] / edge[r] * texel >= THIN_ROCK
	for i in ca.size():
		var a := par[ca[i]]
		var b := par[cb[i]]
		var ka := rk[a]
		var kb := rk[b]
		if kb == _OUT or (kb == 0 and outdoor):
			outs[a] += cl[i]
		elif kb == _ROCK and ka == _INN and solid.call(b):
			rocks[a] += cl[i]
		if ka == _OUT or (ka == 0 and outdoor):
			outs[b] += cl[i]
		elif ka == _ROCK and kb == _INN and solid.call(a):
			rocks[b] += cl[i]
	var has_outside := k.has(_OUT) or (outdoor and k.count(0) >= UNSET_OUTSIDE * k.size())
	# ---- openings
	var openings: Array[Dictionary] = []
	var op := {}
	var longest := {}
	for i in n:
		if rk[i] < _BRK:
			continue
		var r := par[i]
		var id := str(ids.get(rk[i], ""))
		var box := Rect2i(rx[i], ry[i], re[i] - rx[i], rh[i])
		if not op.has(r):
			op[r] = {"id": id, "rect": box, "sky": 0.0}
		var o: Dictionary = op[r]
		o["id"] = id if id < str(o["id"]) else o["id"]
		o["rect"] = (o["rect"] as Rect2i).merge(box)
		if box.size.x > int(longest.get(r, 0)):
			longest[r] = box.size.x
			o["center"] = Vector2(box.position) + Vector2(box.size) * 0.5
	var to_px := size_px / Vector2(dim)
	var open_now: Dictionary = opts.get("openings_open", {})
	var roles: Dictionary = opts.get("roles", {})
	for r: int in op:
		var o: Dictionary = op[r]
		o["auto_role"] = "floor" if outs[r] > 0 and bool(opts.get("level_below", false)) else "ceiling"
		var role := str(roles.get(o["id"], ""))
		o["role"] = role if role in ["ceiling", "floor"] else o["auto_role"]
		o["open"] = bool(open_now.get(o["id"], true))
		o["center"] *= to_px
		o["rect"] = Rect2(Vector2(o["rect"].position) * to_px, Vector2(o["rect"].size) * to_px)
		o["area"] = area[r] * to_px.x * to_px.y
		openings.append(o)
	# ---- paint
	var sky := _sky_data(opts.get("sky_above"), dim)
	var falls := not sky.is_empty() and bool(sky["through"])
	var expo := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var down := Image.create_empty(w, h, false, Image.FORMAT_RG8) if want_down else null
	var covered := Image.create_empty(w, h, false, Image.FORMAT_L8) if has_outside and not want_down and k.has(_COV) else null
	var hs := _dim(size_px, clampi(int(maxf(size_px.x, size_px.y) / cell_px * CELL_WX / HEIGHT_TEXEL_WX), 4, HEIGHTS_LONG))
	var heights := Image.create_empty(hs.x, hs.y, false, Image.FORMAT_L8)
	var hf := Vector2(hs) / Vector2(dim)
	var later := PackedInt32Array()      # runs whose value comes from above, texel by texel
	for i in n:
		var c := rk[i]
		var r := par[i]
		var box := Rect2i(rx[i], ry[i], re[i] - rx[i], rh[i])
		var red := 0.0
		var ground := 1.0
		var height := 0.0
		var hand := 0.0
		if c == _OUT or c == 0:
			red = 1.0 if c == _OUT or outdoor else 0.0
			hand = red
		elif c == _ROCK:
			red = 1.0 if has_outside else 0.0
			ground = 0.0
			height = H_ROCK if solid.call(r) else H_BOULDER
		elif c == _INN:
			height = H_HOUSE if has_outside and outs[r] >= rocks[r] else 0.0
		elif c == _COV:
			height = H_COVERED if has_outside else 0.0
			if covered != null:
				covered.fill_rect(box, Color.WHITE)
		else:
			var o: Dictionary = op[r]
			if o["role"] == "floor":
				ground = 0.0 if o["open"] else 1.0
				red = 1.0 if outs[r] > 0 else 0.0
				hand = red if o["open"] else 0.0
				o["sky"] = red
				if falls and red == 0.0:
					later.append(i)
			elif o["open"]:
				later.append(i)
		if falls and (c == _INN or c == _COV):
			later.append(i)
		expo.fill_rect(box, Color(red, 0, ROCK_SNOW if c == _ROCK else ground, ground))
		if want_down and hand > 0.0:
			var hole := c >= _BRK
			down.fill_rect(box, Color(hand, hand if hole else 0.0, 0))
		if height > 0.0:
			_fill_height(heights, box, hf, height)
	var e := expo.get_data()
	var dn := down.get_data() if want_down else PackedByteArray()
	var lit := {}
	var spans: Array[Vector3i] = []      # what is lit through the floor above: (y, x from, x to)
	for i in later:
		var c := rk[i]
		var o: Dictionary = op.get(par[i], {})
		var ceiling: bool = c >= _BRK and o["role"] == "ceiling"
		var pass_on: bool = c >= _BRK and o["open"]
		var plane := 0 if ceiling else 1
		var sum := 0
		for yy in range(ry[i], ry[i] + rh[i]):
			var at := yy * w + rx[i]
			var from := -1
			for t in range(at, at + re[i] - rx[i]):
				var v := 255 if sky.is_empty() else int(sky["data"][t * 2 + plane])
				if v == 0:
					if from >= 0:
						spans.append(Vector3i(yy, from, t - yy * w))
						from = -1
					continue
				if from < 0 and not ceiling:
					from = t - yy * w
				e[t * 4 + 1] = v
				sum += v
				if want_down and pass_on:
					dn[t * 2] = v
					if not ceiling:
						dn[t * 2 + 1] = v
			if from >= 0:
				spans.append(Vector3i(yy, from, re[i]))
		if c >= _BRK:
			lit[par[i]] = int(lit.get(par[i], 0)) + sum
	for r: int in lit:
		op[r]["sky"] = lit[r] / 255.0 / area[r]
	# ---- roofs: hidden ones first, one the players see lies on top
	for shown: bool in [false, true]:
		for roof: Dictionary in opts.get("roofs", []):
			if bool(roof.get("visible", true)) != shown:
				continue
			for s in _spans(roof.get("points", PackedVector2Array()), dim, size_px):
				_fill_height(heights, Rect2i(s.y, s.x, s.z - s.y, 1), hf, H_HOUSE)
				if covered != null:
					covered.fill_rect(Rect2i(s.y, s.x, s.z - s.y, 1), Color.BLACK)
				for t in range(s.x * w + s.y, s.x * w + s.z):
					if want_down and e[t * 4]:
						dn[t * 2] = 0
						dn[t * 2 + 1] = 0
					if shown:
						e[t * 4] = 255
						e[t * 4 + 1] = 0
						e[t * 4 + 2] = 0
						e[t * 4 + 3] = 0
					elif e[t * 4] and k[t] != _ROCK:
						e[t * 4] = 0
	return {"exposure": Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, e), "bytes": e, "heights": heights,
		"down": Image.create_from_data(w, h, false, Image.FORMAT_RG8, dn) if want_down else null,
		"openings": openings, "shafts": _patches(spans, to_px), "has_outside": has_outside, "covered": covered}


# connected areas of spans (y, x from, x to)
static func _patches(spans: Array[Vector3i], to_px: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if spans.is_empty():
		return out
	spans.sort()
	var par := PackedInt32Array(range(spans.size()))
	var a := 0
	for b in spans.size():
		var s := spans[b]
		if b > 0 and spans[b - 1].x == s.x and spans[b - 1].z == s.y:
			par[_root(par, b)] = _root(par, b - 1)
		while spans[a].x < s.x - 1 or (spans[a].x == s.x - 1 and spans[a].z <= s.y):
			a += 1
		var i := a
		while i < b and spans[i].x == s.x - 1 and spans[i].y < s.z:
			par[_root(par, b)] = _root(par, i)
			i += 1
	var at := {}
	for i in spans.size():
		var s := spans[i]
		var r := _root(par, i)
		var box := Rect2(Vector2(s.y, s.x) * to_px, Vector2(s.z - s.y, 1) * to_px)
		if not at.has(r):
			at[r] = out.size()
			out.append({"rect": box, "area": 0.0, "center": box.get_center(), "_w": box.size.x})
		var o := out[at[r]]
		o["rect"] = (o["rect"] as Rect2).merge(box)
		o["area"] += box.get_area()
		if box.size.x > o["_w"]:
			o["_w"] = box.size.x
			o["center"] = box.get_center()
	for o in out:
		o.erase("_w")
	return out


# {data: RG bytes in the size of the raster, through: any hole in the floor above} or {}
static func _sky_data(img: Image, dim: Vector2i) -> Dictionary:
	if img == null or img.is_empty():
		return {}
	var s := img.duplicate() as Image
	s.clear_mipmaps()
	if s.get_format() == Image.FORMAT_L8:
		s = Image.create_from_data(s.get_width(), s.get_height(), false, Image.FORMAT_R8, s.get_data())
	s.convert(Image.FORMAT_RG8)
	if s.get_size() != dim:
		s.resize(dim.x, dim.y, Image.INTERPOLATE_NEAREST)
	var d := s.get_data()
	# the same bytes read as grey + alpha: "invisible" = no hole in the floor above
	return {"data": d, "through": not Image.create_from_data(dim.x, dim.y, false, Image.FORMAT_LA8, d).is_invisible()}


# the height texels whose centre lies in `box` (raster texels)
static func _fill_height(img: Image, box: Rect2i, f: Vector2, v: float) -> void:
	var a := Vector2i((Vector2(box.position) * f - Vector2(0.5, 0.5)).ceil())
	var b := Vector2i((Vector2(box.end) * f - Vector2(0.5, 0.5)).ceil())
	if b.x > a.x and b.y > a.y:
		img.fill_rect(Rect2i(a, b - a), Color(v, v, v))


# rows of a polygon (level px) as (y, x from, x to) in raster texels, even-odd
static func _spans(points: PackedVector2Array, dim: Vector2i, size_px: Vector2) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	if points.size() < 3:
		return out
	var pts := Transform2D(0.0, Vector2(dim) / size_px, 0.0, Vector2.ZERO) * points
	var top := INF
	var bottom := -INF
	for p in pts:
		if not p.is_finite():
			return out
		top = minf(top, p.y)
		bottom = maxf(bottom, p.y)
	for y in range(maxi(0, floori(clampf(top, 0, dim.y))), mini(dim.y, ceili(clampf(bottom, 0, dim.y)))):
		var yc := y + 0.5
		var xs := PackedFloat32Array()
		for i in pts.size():
			var a := pts[i]
			var b := pts[(i + 1) % pts.size()]
			if (a.y <= yc) != (b.y <= yc):
				xs.append(a.x + (b.x - a.x) * (yc - a.y) / (b.y - a.y))
		xs.sort()
		for i in range(0, xs.size() - 1, 2):
			var x0 := clampi(ceili(clampf(xs[i], -1, dim.x) - 0.5), 0, dim.x)
			var x1 := clampi(ceili(clampf(xs[i + 1], -1, dim.x) - 0.5), 0, dim.x)
			if x1 > x0:
				out.append(Vector3i(y, x0, x1))
	return out

# ================================================================ puddles

# one try per field of 5 × 5 cells (larger fields on huge maps), each with its own seed: a change in one place leaves the
# other puddles where they are
static func _puddles(e: PackedByteArray, dim: Vector2i, size_px: Vector2, cell_px: float, seed_: int, looks: Array, tones: PackedFloat32Array, ground: Image) -> Array[Vector4]:
	var out: Array[Vector4] = []
	var field := maxf(PUDDLE_CELLS * cell_px, sqrt(size_px.x * size_px.y / MAX_PUDDLES))
	var f := Vector2(dim) / size_px
	var rng := RandomNumberGenerator.new()
	for cy in ceili(size_px.y / field):
		for cx in ceili(size_px.x / field):
			rng.seed = hash(Vector3i(cx, cy, seed_))
			for t in 4:
				var c := Vector2(cx + rng.randf(), cy + rng.randf()) * field
				var r := Vector2(rng.randf_range(0.3, 1.2) * cell_px, 0)
				r.y = r.x * rng.randf_range(0.45, 0.65)
				var ok := true
				var tone := 1.0
				for q in 13:
					var p := (c + (Vector2.from_angle(q * TAU / 12.0) * r * 1.35 if q < 12 else Vector2.ZERO)) * f
					if p.x < 0.0 or p.y < 0.0 or p.x >= dim.x or p.y >= dim.y:
						ok = false
						break
					var i := (int(p.y) * dim.x + int(p.x)) * 4
					if e[i] < 255 or e[i + 3] < 255 or (ground != null and ground.get_pixelv(Vector2i(p / f / size_px * Vector2(ground.get_size()))).r > NEAR_WATER):
						ok = false
						break
				if ok and not looks.is_empty():
					tone = _tone(looks, c, r)
					ok = tone >= 0.0
				if ok and out.size() < MAX_PUDDLES:
					tones.append(tone)
					out.append(Vector4(c.x, c.y, r.x, r.y))
					break
	return out


# pictures with a small copy, top → bottom: [image, level px → its px]
static func _looks(pictures: Array) -> Array:
	var out := []
	for pic: Dictionary in pictures:
		var img: Image = pic.get("look")
		var xf: Transform2D = pic.get("xform", Transform2D.IDENTITY)
		var ps: Vector2 = pic.get("size", Vector2.ZERO)
		if img == null or img.is_empty() or img.is_compressed() or ps.x <= 0.0 or ps.y <= 0.0 or not xf.is_finite() or absf(xf.determinant()) < 0.000000001:
			continue
		out.push_front([img, Transform2D(0.0, Vector2(img.get_size()) / ps, 0.0, Vector2.ZERO) * xf.affine_inverse()])
	return out


# ================================================================ snow cover

const SNOW_LONG := 384
## Cells the "surroundings" of a place reach.
const AROUND := 4.0

# what the snow cover has to spare: painted water, and how bright the ground is around each place
static func _snow_look(size_px: Vector2, cell_px: float, pictures: Array, waters: Array) -> Image:
	var looks := _looks(pictures)
	var masks := []
	for pic: Dictionary in pictures:
		var wet: Image = pic.get("water")
		var one := _looks([{"look": wet, "xform": pic.get("xform", Transform2D.IDENTITY), "size": pic.get("size", Vector2.ZERO)}]) if wet != null else []
		masks.append_array(one)
	if looks.is_empty() and masks.is_empty() and waters.is_empty():
		return null
	var dim := _dim(size_px, SNOW_LONG)
	var step := size_px / Vector2(dim)
	var rgb := Image.create_empty(dim.x, dim.y, false, Image.FORMAT_RGB8)
	var wet := Image.create_empty(dim.x, dim.y, false, Image.FORMAT_L8)
	if not looks.is_empty():
		_lay(rgb, looks, step)
		var d := rgb.get_data()
		# how blue the whole picture is: on a winter map the snow is blue as well
		var blue := 0.0
		for i in range(0, d.size(), 33):
			blue += d[i - i % 3 + 2] - d[i - i % 3]
		blue = blue / (d.size() / 33.0)
		var w := PackedByteArray()
		w.resize(dim.x * dim.y)
		for i in w.size():
			var r := float(d[i * 3])
			var g := float(d[i * 3 + 1])
			var b := float(d[i * 3 + 2])
			var hi := maxf(b, g)
			if hi > r * 1.12 and b > g * 0.8 and hi < 225.0:
				var over := (b - r) - maxf(0.0, blue)
				w[i] = int(255.0 * smoothstep(10.0, 34.0, over) * smoothstep(0.16, 0.34, (hi - r) / maxf(hi, 1.0)))
		wet = Image.create_from_data(dim.x, dim.y, false, Image.FORMAT_L8, w)
		# single blue specks (flowers, tiles) are no water
		wet.resize(maxi(1, dim.x / 3), maxi(1, dim.y / 3), Image.INTERPOLATE_BILINEAR)
		wet.resize(dim.x, dim.y, Image.INTERPOLATE_BILINEAR)
	for m: Array in masks:
		var img: Image = m[0]
		for y in dim.y:
			for x in dim.x:
				var at := Vector2i(((m[1] as Transform2D) * (Vector2(x + 0.5, y + 0.5) * step)).floor())
				if Rect2i(Vector2i.ZERO, img.get_size()).has_point(at) and img.get_pixelv(at).r > 0.0:
					wet.set_pixel(x, y, Color.WHITE)
	for poly: PackedVector2Array in waters:
		for s in _spans(poly, dim, size_px):
			wet.fill_rect(Rect2i(s.y, s.x, s.z - s.y, 1), Color.WHITE)
	var around := Image.create_empty(dim.x, dim.y, false, Image.FORMAT_L8)
	if not looks.is_empty():
		around = rgb
		around.convert(Image.FORMAT_L8)
		# water does not count: a dark sea must not make the shore look bright
		var tone := around.get_data()
		var dry := PackedByteArray()
		dry.resize(tone.size())
		var sea := wet.get_data()
		for i in tone.size():
			dry[i] = maxi(255 - sea[i], 24)
			tone[i] = tone[i] * dry[i] / 255
		var n := (size_px / (cell_px * AROUND)).ceil()
		var part: Array[PackedByteArray] = []
		for bytes: PackedByteArray in [tone, dry]:
			var img := Image.create_from_data(dim.x, dim.y, false, Image.FORMAT_L8, bytes)
			img.resize(clampi(int(n.x), 1, dim.x), clampi(int(n.y), 1, dim.y), Image.INTERPOLATE_TRILINEAR)
			img.resize(dim.x, dim.y, Image.INTERPOLATE_BILINEAR)
			part.append(img.get_data())
		for i in tone.size():
			tone[i] = mini(255, part[0][i] * 255 / maxi(1, part[1][i]))
		around = Image.create_from_data(dim.x, dim.y, false, Image.FORMAT_L8, tone)
	var a := wet.get_data()
	var b := around.get_data()
	var out := PackedByteArray()
	out.resize(a.size() * 2)
	for i in a.size():
		out[i * 2] = a[i]
		out[i * 2 + 1] = maxi(b[i], 2) if not looks.is_empty() else 0
	return Image.create_from_data(dim.x, dim.y, false, Image.FORMAT_RG8, out)


# the pictures as they lie on the level, topmost first; a picture that fills the level is only scaled
static func _lay(out: Image, looks: Array, step: Vector2) -> void:
	var dim := out.get_size()
	var top: Image = looks[0][0]
	var m: Transform2D = looks[0][1] * Transform2D(0.0, step, 0.0, Vector2.ZERO)
	if m.origin.length() < 1.0 and absf(m.x.y) < 0.001 and absf(m.y.x) < 0.001 and (m * Vector2(dim)).distance_to(Vector2(top.get_size())) < 1.5 \
			and (looks.size() == 1 or top.detect_alpha() == Image.ALPHA_NONE):
		var copy := top.duplicate() as Image
		copy.clear_mipmaps()
		copy.convert(Image.FORMAT_RGB8)
		copy.resize(dim.x, dim.y, Image.INTERPOLATE_TRILINEAR)
		out.blit_rect(copy, Rect2i(Vector2i.ZERO, dim), Vector2i.ZERO)
		return
	for y in dim.y:
		for x in dim.x:
			for l: Array in looks:
				var img: Image = l[0]
				var at := Vector2i(((l[1] as Transform2D) * (Vector2(x + 0.5, y + 0.5) * step)).floor())
				if Rect2i(Vector2i.ZERO, img.get_size()).has_point(at):
					var c := img.get_pixelv(at)
					if c.a >= 0.5:
						out.set_pixel(x, y, c)
						break


# brightness of the picture under a puddle; -1 = no place for one: painted water, a busy spot (bushes, flowers, wood), or
# an edge below it (a shore, the crown of a tree)
static func _tone(looks: Array, c: Vector2, r: Vector2) -> float:
	var sum := Color(0, 0, 0)
	var squares := 0.0
	var middle := Color(0, 0, 0)
	var rim: Array[Color] = []         # eight directions, on and outside the edge
	var n := 0
	for q in 25:
		var ring := q / 8
		var p := c + (Vector2.from_angle(q * TAU / 8.0) * r * RINGS[ring] if q < 24 else Vector2.ZERO)
		var col := _colour(looks, p)
		if col.a < 0.5:
			return 1.0 if q == 0 else -1.0
		if ring == 1:
			rim.append(col)
		elif ring == 2:
			rim[q - 16] = (rim[q - 16] + col) * 0.5
			continue
		else:
			middle += col / 9.0
		sum += col
		squares += col.r * col.r + col.g * col.g + col.b * col.b
		n += 1
	var mean := sum / n
	# blue to blue-green; bright and pale is snow
	if mean.b > mean.r * 1.08 and mean.b > mean.g * 0.8 and mean.s > 0.15 and mean.v < 0.8:
		return -1.0
	var spread := squares / n - (mean.r * mean.r + mean.g * mean.g + mean.b * mean.b)
	if sqrt(maxf(0.0, spread)) > MAX_BUSY:
		return -1.0
	var around := Color(0, 0, 0)
	for col in rim:
		around += col / 8.0
	if _apart(middle, around) > MAX_STEP:
		return -1.0
	for i in 4:
		var one := Color(0, 0, 0)
		var two := Color(0, 0, 0)
		for k in 3:
			one += rim[(i + k) % 8] / 3.0
			two += rim[(i + k + 4) % 8] / 3.0
		if _apart(one, two) > MAX_STEP * 1.6:
			return -1.0
	return mean.get_luminance()


static func _apart(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()


# the topmost picture at a place (level px); alpha 0 = none
static func _colour(looks: Array, p: Vector2) -> Color:
	for l: Array in looks:
		var img: Image = l[0]
		var at := Vector2i(((l[1] as Transform2D) * p).floor())
		if Rect2i(Vector2i.ZERO, img.get_size()).has_point(at):
			var col := img.get_pixelv(at)
			if col.a >= 0.5:
				return col
	return Color(0, 0, 0, 0)
