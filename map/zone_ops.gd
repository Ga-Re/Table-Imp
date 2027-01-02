class_name ZoneOps
extends RefCounted
## Zone mask maths ("Prepare map"): painting with exact values, areas, magic wand, walls from the zone borders. Pure,
## static, headless; also usable on a worker as long as nobody else touches the same image meanwhile.
##
## A mask is an RGB8 image: R = kind (MapPrep.UNSET ...), G = 255 where unsure. All positions are TEXELS of the mask
## unless a comment says original px. Never resize a mask with filtering.
##
## An "area" is {kind, unsure, rect: Rect2i, count, share, size: Vector2i, rows: PackedInt32Array}; rows are flat triples
## y, x0, x1 (x1 exclusive), sorted by y. areas() adds "center" (a texel position well inside the area).
##
##   layer.mark_dirty(ZoneOps.paint_capsule(mask, a, b, 6.0, MapPrep.INTERIOR))
##   var walls := ZoneOps.regenerate(ZoneOps.walls_from_zones(mask, orig_size), record, orig_size, mask.get_size())

## Class of a texel while the borders are traced. STRIP = rock / unset strip that became one centre
## line, GAP = breakthrough.
const C_UNSET := 0
const C_OUT := 1
const C_IN := 2
const C_ROCK := 3
const C_STRIP := 4
const C_GAP := 5

const L_RIGHT := 1
const L_DOWN := 2
const L_LEFT := 4
const L_UP := 8

static var _simple := PackedByteArray()      # 8 neighbours -> 1 if the texel may go without breaking a line

# ================================================================ painting

## Mask colour of a kind. The quarter step keeps the value exact whether Image cuts off (up to Godot 4.7) or rounds (since 4.8);
## a half step would become the next kind when rounding.
static func color_of(kind: int, unsure: bool = false) -> Color:
	return Color((float(kind) + 0.25) / 255.0, 1.0 if unsure else 0.0, 0.0)


static func new_mask(size: Vector2i, kind: int = MapPrep.UNSET, unsure: bool = false) -> Image:
	var img := Image.create_empty(maxi(1, size.x), maxi(1, size.y), false, Image.FORMAT_RGB8)
	img.fill(color_of(kind, unsure))
	return img


static func kind_at(mask: Image, px: Vector2) -> int:
	var t := Vector2i(px.floor())
	if mask == null or not Rect2i(Vector2i.ZERO, mask.get_size()).has_point(t):
		return MapPrep.UNSET
	return mask.get_pixelv(t).r8


static func unsure_at(mask: Image, px: Vector2) -> bool:
	var t := Vector2i(px.floor())
	if mask == null or not Rect2i(Vector2i.ZERO, mask.get_size()).has_point(t):
		return false
	return mask.get_pixelv(t).g8 > 127


## Fill a polygon (even-odd). Returns the touched texels.
static func paint_polygon(mask: Image, pts: PackedVector2Array, kind: int) -> Rect2i:
	if mask == null or pts.size() < 3:
		return Rect2i()
	var box := MapGeo.polygon_bounds(pts)
	var from := Vector2i(box.position.floor()) - Vector2i.ONE
	var r := Rect2i(from, Vector2i(box.end.ceil()) + Vector2i.ONE - from).intersection(Rect2i(Vector2i.ZERO, mask.get_size()))
	if not r.has_area():
		return Rect2i()
	MapRaster.fill_polygons(mask, [pts], color_of(kind))
	return r


## Brush stroke segment with round ends (a == b: one dab). The texels under a and b are always hit.
static func paint_capsule(mask: Image, a: Vector2, b: Vector2, radius: float, kind: int) -> Rect2i:
	if mask == null:
		return Rect2i()
	var full := Rect2i(Vector2i.ZERO, mask.get_size())
	var rect := paint_polygon(mask, MapGeo.capsule_polygon(a, b, maxf(0.75, radius)), kind)
	for p: Vector2 in [a, b]:
		var t := Vector2i(p.floor())
		if full.has_point(t):
			mask.set_pixelv(t, color_of(kind))
			var one := Rect2i(t, Vector2i.ONE)
			rect = rect.merge(one) if rect.has_area() else one
	return rect


## Give an area a kind (also areas of another mask size: they are scaled to nearest texels).
static func set_area(mask: Image, area: Dictionary, kind: int, unsure: bool = false) -> Rect2i:
	if mask == null or area.is_empty():
		return Rect2i()
	var a := scaled_area(area, mask.get_size())
	var rows: PackedInt32Array = a["rows"]
	var c := color_of(kind, unsure)
	for i in range(0, rows.size(), 3):
		mask.fill_rect(Rect2i(rows[i + 1], rows[i], rows[i + 2] - rows[i + 1], 1), c)
	return a["rect"]

# ================================================================ areas

## 4-connected area of the same kind AND unsure flag around a texel position; {} outside the mask.
static func area_at(mask: Image, px: Vector2) -> Dictionary:
	var t := Vector2i(px.floor())
	if mask == null or mask.is_empty() or not Rect2i(Vector2i.ZERO, mask.get_size()).has_point(t):
		return {}
	var size := mask.get_size()
	var keys := _keys(mask, true)
	var rows := _runs(keys, size.x, size.y)
	var lab := _label(rows)
	var want := -1
	var row: PackedInt32Array = rows[t.y]
	for i in range(0, row.size(), 3):
		if t.x < row[i + 1]:
			want = (lab[t.y] as PackedInt32Array)[i / 3]
			break
	var out := PackedInt32Array()
	for y in size.y:
		var r: PackedInt32Array = rows[y]
		var l: PackedInt32Array = lab[y]
		for i in l.size():
			if l[i] == want:
				out.append_array(PackedInt32Array([y, r[i * 3], r[i * 3 + 1]]))
	var key := keys[t.y * size.x + t.x]
	return _area(key & 127, key > 127, out, size)


## Every area from `min_share` (0..1 of the mask) on, the largest first, with "center".
static func areas(mask: Image, min_share: float = 0.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if mask == null or mask.is_empty():
		return out
	var size := mask.get_size()
	var keys := _keys(mask, true)
	var rows := _runs(keys, size.x, size.y)
	var lab := _label(rows)
	var counts := {}
	for y in size.y:
		var r: PackedInt32Array = rows[y]
		var l: PackedInt32Array = lab[y]
		for i in l.size():
			counts[l[i]] = int(counts.get(l[i], 0)) + r[i * 3 + 1] - r[i * 3]
	var need := maxf(1.0, min_share * size.x * size.y)
	var lists := {}                      # label -> Array of [y, x0, x1] (arrays are shared by reference, packed ones are not)
	var kinds := {}
	for y in size.y:
		var r: PackedInt32Array = rows[y]
		var l: PackedInt32Array = lab[y]
		for i in l.size():
			var id := l[i]
			if int(counts[id]) < need:
				continue
			if not lists.has(id):
				lists[id] = []
				kinds[id] = r[i * 3 + 2]
			(lists[id] as Array).append_array([y, r[i * 3], r[i * 3 + 1]])
	for id: int in lists:
		var a := _area(int(kinds[id]) & 127, int(kinds[id]) > 127, PackedInt32Array(lists[id] as Array), size)
		a["center"] = _center(a, keys)
		out.append(a)
	out.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return int(p["count"]) > int(q["count"]))
	return out


## Magic wand on the picture as it is shown (any size; the area has that picture's size, set_area() scales it).
## `seed_px` in px of image_small, tolerance 5..80.
static func wand(image_small: Image, seed_px: Vector2, tolerance: float = 30.0) -> Dictionary:
	if image_small == null or image_small.is_empty():
		return {}
	return area_from_bytes(ZoneSeg.wand(image_small, Vector2i(seed_px.floor()), tolerance), image_small.get_size())


## An area out of one byte per texel (!= 0 belongs to it), e.g. ZoneSuggest.area_bytes(); {} when nothing is set.
static func area_from_bytes(data: PackedByteArray, size: Vector2i, kind: int = MapPrep.UNSET) -> Dictionary:
	if size.x <= 0 or size.y <= 0 or data.size() < size.x * size.y:
		return {}
	var out := PackedInt32Array()
	var rows := _runs(data, size.x, size.y)
	for y in size.y:
		var r: PackedInt32Array = rows[y]
		for i in range(0, r.size(), 3):
			if r[i + 2] != 0:
				out.append_array(PackedInt32Array([y, r[i], r[i + 1]]))
	return {} if out.is_empty() else _area(kind, false, out, size)


## The same area on a mask of another size (nearest texels, no gaps).
static func scaled_area(area: Dictionary, to: Vector2i) -> Dictionary:
	var from: Vector2i = area.get("size", to)
	if from == to or area.is_empty():
		return area
	var by_row := {}
	var rows: PackedInt32Array = area["rows"]
	for i in range(0, rows.size(), 3):
		if not by_row.has(rows[i]):
			by_row[rows[i]] = []
		(by_row[rows[i]] as Array).append(Vector2i(rows[i + 1], rows[i + 2]))
	var out := PackedInt32Array()
	var kx := float(to.x) / from.x
	for y in to.y:
		var src := mini(from.y - 1, int((y + 0.5) * from.y / to.y))
		for r: Vector2i in by_row.get(src, []):
			# texel x belongs to the run when its centre does
			var x0 := clampi(ceili(r.x * kx - 0.5), 0, to.x)
			var x1 := clampi(ceili(r.y * kx - 0.5), 0, to.x)
			if x1 > x0:
				out.append_array(PackedInt32Array([y, x0, x1]))
	return _area(int(area.get("kind", 0)), bool(area.get("unsure", false)), out, to)


static func area_has(area: Dictionary, px: Vector2) -> bool:
	var rows: PackedInt32Array = area.get("rows", PackedInt32Array())
	var t := Vector2i(px.floor())
	for i in range(0, rows.size(), 3):
		if rows[i] == t.y and t.x >= rows[i + 1] and t.x < rows[i + 2]:
			return true
	return false


static func _area(kind: int, unsure: bool, rows: PackedInt32Array, size: Vector2i) -> Dictionary:
	var count := 0
	var lo := size
	var hi := Vector2i.ZERO
	for i in range(0, rows.size(), 3):
		count += rows[i + 2] - rows[i + 1]
		lo = Vector2i(mini(lo.x, rows[i + 1]), mini(lo.y, rows[i]))
		hi = Vector2i(maxi(hi.x, rows[i + 2]), maxi(hi.y, rows[i] + 1))
	return {
		"kind": kind, "unsure": unsure, "rect": Rect2i(lo, hi - lo) if count > 0 else Rect2i(), "count": count,
		"share": float(count) / maxf(1.0, float(size.x) * size.y), "size": size, "rows": rows,
	}


# a point well inside: of about 32 wide runs, the one with the most room to all four sides
static func _center(area: Dictionary, keys: PackedByteArray) -> Vector2:
	var rows: PackedInt32Array = area["rows"]
	var size: Vector2i = area["size"]
	var widest := 0
	for i in range(0, rows.size(), 3):
		widest = maxi(widest, rows[i + 2] - rows[i + 1])
	var good := PackedInt32Array()
	for i in range(0, rows.size(), 3):
		if (rows[i + 2] - rows[i + 1]) * 2 >= widest:
			good.append(i)
	var best := Vector2(rows[1] + 0.5, rows[0] + 0.5)
	var best_room := -1
	var step := maxi(1, good.size() / 32)
	for g in range(step / 2, good.size(), step):
		var i := good[g]
		var x := (rows[i + 1] + rows[i + 2]) / 2
		var y := rows[i]
		var half := (rows[i + 2] - rows[i + 1]) / 2
		var key := keys[y * size.x + x]
		var room := 0
		while room < half and y - room - 1 >= 0 and y + room + 1 < size.y and keys[(y - room - 1) * size.x + x] == key and keys[(y + room + 1) * size.x + x] == key:
			room += 1
		if room > best_room:
			best_room = room
			best = Vector2(x + 0.5, y + 0.5)
	return best


# one byte per texel: the kind, + 128 where unsure
static func _keys(mask: Image, with_unsure: bool) -> PackedByteArray:
	var img := mask
	if img.get_format() != Image.FORMAT_RGB8 or img.has_mipmaps():
		img = mask.duplicate()
		img.clear_mipmaps()
		img.convert(Image.FORMAT_RGB8)
	var d := img.get_data()
	var n := img.get_width() * img.get_height()
	var out := PackedByteArray()
	out.resize(n)
	var j := 0
	if with_unsure:
		for i in n:
			out[i] = d[j] | (d[j + 1] & 128)
			j += 3
	else:
		for i in n:
			out[i] = d[j]
			j += 3
	return out


# per row flat triples x0, x1, value. Rows equal to the one above share its list.
static func _runs(data: PackedByteArray, w: int, h: int) -> Array[PackedInt32Array]:
	var out: Array[PackedInt32Array] = []
	var before := PackedByteArray()
	for y in h:
		var row := data.slice(y * w, y * w + w)
		if y > 0 and row == before:
			out.append(out[y - 1])
			continue
		before = row
		var r := PackedInt32Array()
		var from := 0
		var cur := row[0]
		for x in w:
			if row[x] != cur:
				r.append(from)
				r.append(x)
				r.append(cur)
				from = x
				cur = row[x]
		r.append(from)
		r.append(w)
		r.append(cur)
		out.append(r)
	return out


# 4-connected labels, one per run, same order as in _runs()
static func _label(rows: Array[PackedInt32Array]) -> Array[PackedInt32Array]:
	var out: Array[PackedInt32Array] = []
	var par := PackedInt32Array()
	var above := PackedInt32Array()
	var above_lab := PackedInt32Array()
	for r in rows:
		var n := r.size() / 3
		var lab := PackedInt32Array()
		lab.resize(n)
		var k := 0
		var an := above_lab.size()
		for i in n:
			var x0 := r[i * 3]
			var x1 := r[i * 3 + 1]
			var v := r[i * 3 + 2]
			while k > 0 and above[k * 3] > x0:
				k -= 1
			while k < an and above[k * 3 + 1] <= x0:
				k += 1
			var mine := -1
			var q := k
			while q < an and above[q * 3] < x1:
				if above[q * 3 + 2] == v:
					var root := above_lab[q]
					while par[root] != root:
						root = par[root]
					if mine < 0:
						mine = root
					elif root != mine:
						var lo := mini(root, mine)
						par[maxi(root, mine)] = lo
						mine = lo
				q += 1
			if mine < 0:
				mine = par.size()
				par.append(mine)
			lab[i] = mine
		out.append(lab)
		above = r
		above_lab = lab
	for i in par.size():
		par[i] = par[par[i]]             # parents have smaller numbers: one pass is enough
	for y in out.size():
		var lab := out[y]
		for i in lab.size():
			lab[i] = par[lab[i]]
		out[y] = lab
	return out

# ================================================================ walls from zones

## Walls (record dictionaries, auto = true, points in ORIGINAL px) along the zone borders.
## A room (interior, covered) gets a wall against everything else, rock also one against the outside. A breakthrough
## (a hole knocked through) only gets one against rock / unset: it opens the way between rooms and to the outside. Nothing runs along the picture edge. A strip of rock / unset texels thinner than `thin`
## (the drawn wall between two rooms) becomes ONE line in its middle.
## opts: rock (true: also walls between rock and outside), straighten (true: nearly level / upright lines become exactly
##       that), eps (2.0: allowed deviation in texels; 1 = finer, three times the pieces), thin (1.6 % of the long side, texels; 0 = off)
static func walls_from_zones(mask: Image, orig_size: Vector2, opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if mask == null or mask.is_empty() or orig_size.x <= 0.0 or orig_size.y <= 0.0:
		return out
	var size := mask.get_size()
	var long_side := maxi(size.x, size.y)
	var eps := maxf(0.5, Store.f(opts.get("eps", 2.0), 2.0))
	var thin := int(opts.get("thin", maxi(3, roundi(long_side * 0.016))))
	var min_area := maxf(4.0, 36.0 * pow(long_side / 1024.0, 2.0))
	var cls := _classes(_keys(mask, false), size.x, size.y, bool(opts.get("rock", true)), int(min_area / 2.0))
	if not cls.has(C_IN) and not cls.has(C_ROCK):
		return out
	var lines: Array[Dictionary] = []    # {pts, closed, ends: ["edge" | "join" | "free", ...]}
	if thin > 1:
		lines.append_array(_strips(cls, size.x, size.y, thin))
	lines.append_array(_borders(cls, size.x, size.y, min_area))
	for l in lines:
		l["pts"] = _tidy(l["pts"], bool(l["closed"]), eps, bool(opts.get("straighten", true)))
	var k := orig_size / Vector2(size)
	var reach := maxf(4.0 * eps, thin * 1.5)
	for i in lines.size():
		var l: Dictionary = lines[i]
		if bool(l["closed"]):
			continue
		for e in 2:
			if str((l["ends"] as Array)[e]) == "join":
				l["pts"] = _join(l["pts"], e == 1, lines, i, reach, 0.5 / minf(k.x, k.y))
	for l in lines:
		var pts: PackedVector2Array = l["pts"]
		if pts.size() < 2 or (bool(l["closed"]) and pts.size() < 3):
			continue
		var o := PackedVector2Array()
		for p in pts:
			o.append((p * k).clamp(Vector2.ZERO, orig_size))
		out.append(_wall(o, bool(l["closed"])))
	return out


static func _wall(pts: PackedVector2Array, closed: bool, id: String = "") -> Dictionary:
	var arr: Array = []
	for p in pts:
		arr.append([snappedf(p.x, 0.1), snappedf(p.y, 0.1)])
	return {"id": id if not id.is_empty() else Store.new_id(), "points": arr, "closed": closed, "preset": "solid", "door_state": 0, "auto": true}


## Number of straight pieces of record or document walls (the costs in Play).
static func segment_count(walls: Array) -> int:
	var n := 0
	for w: Dictionary in walls:
		var c := (w.get("points", []) as Array).size()
		n += c if bool(w.get("closed", false)) and c > 2 else maxi(0, c - 1)
	return n


# kinds -> classes; specks are given to their surroundings
static func _classes(keys: PackedByteArray, w: int, h: int, rock: bool, speck: int) -> PackedByteArray:
	var to := PackedByteArray()
	to.resize(256)
	to[MapPrep.OUTSIDE] = C_OUT
	to[MapPrep.INTERIOR] = C_IN
	to[MapPrep.COVERED] = C_IN
	to[MapPrep.ROCK] = C_ROCK if rock else C_UNSET
	to[MapPrep.BREAKTHROUGH] = C_GAP
	var rows := _runs(keys, w, h)
	for y in h:
		var r := rows[y]
		for i in range(2, r.size(), 3):
			r[i] = to[r[i]]
		rows[y] = r
	var out := PackedByteArray()
	var lab := _label(rows)
	var count := {}
	for y in h:
		for i in lab[y].size():
			count[lab[y][i]] = int(count.get(lab[y][i], 0)) + rows[y][i * 3 + 1] - rows[y][i * 3]
	var beside := {}                     # label of a speck -> border length per class
	for id: int in count:
		if int(count[id]) < speck:
			beside[id] = [0, 0, 0, 0, 0, 0]
	if not beside.is_empty():
		for y in h:
			var k := 0
			var r := rows[y]
			var l := lab[y]
			for i in l.size():
				if i > 0:
					_touch(beside, l[i], r[i * 3 - 1], 1)
					_touch(beside, l[i - 1], r[i * 3 + 2], 1)
				if y == 0:
					continue
				var up := rows[y - 1]
				var ul := lab[y - 1]
				while k < ul.size() and up[k * 3 + 1] <= r[i * 3]:
					k += 1
				var q := k
				while q < ul.size() and up[q * 3] < r[i * 3 + 1]:
					if ul[q] != l[i]:
						var n := mini(r[i * 3 + 1], up[q * 3 + 1]) - maxi(r[i * 3], up[q * 3])
						_touch(beside, l[i], up[q * 3 + 2], n)
						_touch(beside, ul[q], r[i * 3 + 2], n)
					q += 1
	for y in h:
		for i in lab[y].size():
			var c := rows[y][i * 3 + 2]
			if beside.has(lab[y][i]):
				var b: Array = beside[lab[y][i]]
				if int(b.max()) > 0:
					c = b.find(b.max())
			var part := PackedByteArray()
			part.resize(rows[y][i * 3 + 1] - rows[y][i * 3])
			part.fill(c)
			out.append_array(part)
	# a hair of another kind along the picture edge (not painted to the very end) is no border
	var hair := maxi(2, roundi(maxi(w, h) * 0.003))
	if mini(w, h) > hair * 4:
		for y in h:
			_no_hair(out, y * w, 1, hair)
			_no_hair(out, y * w + w - 1, -1, hair)
		for x in w:
			_no_hair(out, x, w, hair)
			_no_hair(out, (h - 1) * w + x, -w, hair)
	return out


static func _no_hair(cls: PackedByteArray, from: int, step: int, most: int) -> void:
	var c := cls[from]
	for k in range(1, most + 1):
		if cls[from + step * k] != c:
			for j in k:
				cls[from + step * j] = cls[from + step * k]
			return


static func _touch(beside: Dictionary, id: int, c: int, n: int) -> void:
	if beside.has(id):
		(beside[id] as Array)[c] += n

# ---------------------------------------------------------------- borders of the thick parts

static func _is_wall(a: int, b: int, rock_unset: bool) -> bool:
	var lo := mini(a, b)
	var hi := maxi(a, b)
	if lo == hi:
		return false
	if hi >= C_STRIP:
		return lo == C_UNSET or lo == C_ROCK
	if hi == C_IN or lo == C_IN:
		return true
	return hi == C_ROCK and (lo == C_OUT or rock_unset)


# border chains between texels; coordinates are texel corners
static func _borders(cls: PackedByteArray, w: int, h: int, min_area: float) -> Array[Dictionary]:
	# rock beside unset texels only counts while there is no room at all (else walls would double around rooms)
	var rock_unset := not cls.has(C_IN)
	var wall := PackedByteArray()
	wall.resize(36)
	for a in 6:
		for b in 6:
			wall[a * 6 + b] = 1 if _is_wall(a, b, rock_unset) else 0
	var pw := w + 1
	var link := PackedByteArray()
	link.resize(pw * (h + 1))
	var used := PackedInt32Array()
	var rows := _runs(cls, w, h)
	for y in h:
		var r := rows[y]
		for i in range(3, r.size(), 3):
			if wall[r[i - 1] * 6 + r[i + 2]] == 1:
				var n := y * pw + r[i]
				link[n] |= L_DOWN
				link[n + pw] |= L_UP
				used.append(n)
		if y == 0 or r == rows[y - 1]:
			continue
		var up := rows[y - 1]
		var a := 0
		var b := 0
		while a < r.size() and b < up.size():
			var x0 := maxi(r[a], up[b])
			var x1 := mini(r[a + 1], up[b + 1])
			if wall[r[a + 2] * 6 + up[b + 2]] == 1:
				for x in range(x0, x1):
					var n := y * pw + x
					link[n] |= L_RIGHT
					link[n + 1] |= L_LEFT
					used.append(n)
			if r[a + 1] <= x1:
				a += 3
			if up[b + 1] <= x1:
				b += 3
	var chains: Array[Dictionary] = []
	# first from the ends and forks, then the closed rest
	var forks := {}
	for n0 in used:
		for n: int in [n0, n0 + 1, n0 + pw]:
			if n < link.size() and link[n] != 0 and _bits(link[n]) != 2:
				forks[n] = true
	for n: int in forks:
		while link[n] != 0:
			chains.append(_walk(link, pw, n, forks))
	for n in used:
		if link[n] != 0:
			chains.append(_walk(link, pw, n, forks))
	var out: Array[Dictionary] = []
	for c in _merge(chains, 12.0):
		var pts: PackedVector2Array = c["pts"]
		var ends: Array = c["ends"]
		for e in 2:
			var p := pts[0] if e == 0 else pts[pts.size() - 1]
			if p.x <= 0.0 or p.y <= 0.0 or p.x >= w or p.y >= h:
				ends[e] = "edge"
		var size := absf(MapContour.area(pts))
		if size < min_area and (bool(c["closed"]) or (str(ends[0]) == "edge" and str(ends[1]) == "edge" and pts[0].distance_to(pts[pts.size() - 1]) < sqrt(min_area) * 2.0)):
			continue
		out.append(c)
	return out


static func _bits(v: int) -> int:
	return (v & 1) + ((v >> 1) & 1) + ((v >> 2) & 1) + ((v >> 3) & 1)


# follow one chain and take its links away. Only corners are stored.
static func _walk(link: PackedByteArray, pw: int, start: int, forks: Dictionary) -> Dictionary:
	var pts := PackedVector2Array([Vector2(start % pw, start / pw)])
	var n := start
	var last := 0
	while link[n] != 0:
		var v := link[n]
		var d := last if (v & last) != 0 else (v & -v)
		var to := n + 1
		var back := L_LEFT
		if d == L_DOWN:
			to = n + pw
			back = L_UP
		elif d == L_LEFT:
			to = n - 1
			back = L_RIGHT
		elif d == L_UP:
			to = n - pw
			back = L_DOWN
		link[n] = v & ~d
		link[to] = link[to] & ~back
		if d == last:
			pts[pts.size() - 1] = Vector2(to % pw, to / pw)
		else:
			pts.append(Vector2(to % pw, to / pw))
		last = d
		n = to
		if n == start or forks.has(n):
			break
	var closed := n == start and not forks.has(n)
	if closed:
		pts.remove_at(pts.size() - 1)
	return {"pts": pts, "closed": closed, "nodes": [start, n], "ends": ["free", "free"]}


# Join chains that meet in a fork: always the two that go on straightest. What is left over ends there ("join").
static func _merge(chains: Array[Dictionary], look: float) -> Array[Dictionary]:
	var at := {}                         # node -> Array of [chain, end]
	for i in chains.size():
		if not bool(chains[i]["closed"]):
			for e in 2:
				var node: int = (chains[i]["nodes"] as Array)[e]
				if not at.has(node):
					at[node] = []
				(at[node] as Array).append([i, e])
	# next[chain * 2 + end] = the chain end it goes on with
	var next := {}
	for node: int in at:
		var list: Array = at[node]
		if list.size() < 2:
			continue
		var dirs: Array[Vector2] = []
		for q: Array in list:
			dirs.append(_heading(chains[q[0]]["pts"], q[1] == 1, look))
		var pairs: Array = []
		for a in list.size():
			for b in range(a + 1, list.size()):
				pairs.append([dirs[a].dot(dirs[b]), a, b])
		pairs.sort()
		var done := {}
		for p: Array in pairs:
			if done.has(p[1]) or done.has(p[2]):
				continue
			done[p[1]] = true
			done[p[2]] = true
			var ka: int = list[p[1]][0] * 2 + list[p[1]][1]
			var kb: int = list[p[2]][0] * 2 + list[p[2]][1]
			next[ka] = kb
			next[kb] = ka
		for a in list.size():
			if not done.has(a):
				(chains[list[a][0]]["ends"] as Array)[list[a][1]] = "join"
	var out: Array[Dictionary] = []
	var seen := {}
	for from_ends: bool in [true, false]:      # chains with a real end first, then rings
		for i in chains.size():
			if seen.has(i):
				continue
			if bool(chains[i]["closed"]):
				seen[i] = true
				out.append(chains[i])
				continue
			var e0 := -1
			for e in 2:
				if not next.has(i * 2 + e):
					e0 = e
					break
			if from_ends and e0 < 0:
				continue
			var key := i * 2 + maxi(0, e0)
			var pts := PackedVector2Array()
			var ends: Array = [str((chains[i]["ends"] as Array)[maxi(0, e0)]), "free"]
			var closed := false
			while true:
				var c := key / 2
				seen[c] = true
				var part: PackedVector2Array = (chains[c]["pts"] as PackedVector2Array).duplicate()
				if key % 2 == 1:
					part.reverse()
				for p in part:
					if pts.is_empty() or not pts[pts.size() - 1].is_equal_approx(p):
						pts.append(p)
				var tail := c * 2 + (1 - key % 2)
				if not next.has(tail):
					ends[1] = str((chains[c]["ends"] as Array)[1 - key % 2])
					break
				key = next[tail]
				if seen.has(key / 2):
					closed = true
					break
			if closed and pts.size() > 1 and pts[0].is_equal_approx(pts[pts.size() - 1]):
				pts.remove_at(pts.size() - 1)
			if closed and pts.size() < 3:
				closed = false
			out.append({"pts": pts, "closed": closed, "ends": ends})
	return out


# direction away from an end, taken `look` texels along the line
static func _heading(pts: PackedVector2Array, from_end: bool, look: float) -> Vector2:
	var n := pts.size()
	var p := pts[n - 1] if from_end else pts[0]
	var left := look
	var cur := p
	for i in range(1, n):
		var q := pts[n - 1 - i] if from_end else pts[i]
		var d := cur.distance_to(q)
		if d >= left:
			cur = cur.lerp(q, left / d)
			break
		left -= d
		cur = q
	return (cur - p).normalized()

# ---------------------------------------------------------------- strips -> centre lines

# Turns thin strips of rock / unset texels in `cls` into C_STRIP and returns their centre lines.
static func _strips(cls: PackedByteArray, w: int, h: int, thin: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var weak := _thin_texels(cls, w, h, thin)
	if weak.is_empty():
		return out
	# 8-connected groups; only long ones are strips (short ones: pillars, sharp corners)
	var state := PackedByteArray()       # 1 weak, 2 taken
	state.resize(w * h)
	for i in weak:
		state[i] = 1
	var strip := PackedInt32Array()
	for i0 in weak:
		if state[i0] != 1:
			continue
		var group := PackedInt32Array([i0])
		state[i0] = 2
		var lo := Vector2i(w, h)
		var hi := Vector2i.ZERO
		var rock := false
		var room := false
		var k := 0
		while k < group.size():
			var i := group[k]
			k += 1
			var x := i % w
			var y := i / w
			lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
			hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
			rock = rock or cls[i] == C_ROCK
			for dy in range(-1 if y > 0 else 0, 2 if y < h - 1 else 1):
				for dx in range(-1 if x > 0 else 0, 2 if x < w - 1 else 1):
					var j := i + dy * w + dx
					if cls[j] == C_IN:
						room = true
					if state[j] == 1:
						state[j] = 2
						group.append(j)
		if not rock and not room:
			for i in group:
				cls[i] = C_OUT           # an unset slit in the open: nothing
		elif maxi(hi.x - lo.x, hi.y - lo.y) + 1 >= thin * 2:
			strip.append_array(group)
	if strip.is_empty():
		return out
	# foreground: 1 strip, 2 thick rock / unset (stays)
	var fg := PackedByteArray()
	fg.resize(w * h)
	var solid := PackedByteArray([1, 0, 0, 1, 0, 0])
	for i in w * h:
		if solid[cls[i]] == 1:
			fg[i] = 2
	for i in strip:
		fg[i] = 1
		cls[i] = C_STRIP
	var left := _skeleton(fg, w, h, strip)
	for c in _merge(_skeleton_chains(fg, w, h, left, float(thin)), float(thin)):
		var pts: PackedVector2Array = c["pts"]
		if not bool(c["closed"]):
			for e in 2:
				if str((c["ends"] as Array)[e]) == "free":
					pts = _lengthen(pts, e == 1, cls, w, h, thin)
			c["pts"] = pts
		out.append(c)
	return out


# solid texels (rock, unset) that no solid square of thin x thin texels covers; beyond the picture counts as solid
static func _thin_texels(cls: PackedByteArray, w: int, h: int, thin: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var side := thin + 1
	var bw := w + side
	var solid := PackedByteArray([1, 0, 0, 1, 0, 0])
	var down := PackedInt32Array()       # rows in a row whose last `side` texels are solid
	down.resize(bw)
	down.fill(side)
	var ok: Array[PackedInt32Array] = [] # per row: [from, to) of the places where a square may end
	for y in h + side:
		var spans := PackedInt32Array()
		var run := side
		var open := -1
		if y < h:
			var o := y * w
			for x in bw:
				run = run + 1 if x >= w or solid[cls[o + x]] == 1 else 0
				var good := false
				if run >= side:
					down[x] += 1
					good = down[x] >= side
				else:
					down[x] = 0
				if good != (open >= 0):
					if good:
						open = x
					else:
						spans.append(open)
						spans.append(x)
						open = -1
		else:
			for x in bw:
				down[x] += 1
				if (down[x] >= side) != (open >= 0):
					if open < 0:
						open = x
					else:
						spans.append(open)
						spans.append(x)
						open = -1
		if open >= 0:
			spans.append(open)
			spans.append(bw)
		ok.append(spans)
	# a texel is covered when a square ends at most side - 1 further right / down
	var last := PackedInt32Array()       # lowest row with a square over this column
	last.resize(w)
	last.fill(1 << 30)
	for y in range(h + side - 1, -1, -1):
		var spans := ok[y]
		for i in range(0, spans.size(), 2):
			for x in range(maxi(0, spans[i] - side + 1), mini(w, spans[i + 1])):
				last[x] = y
		if y >= h:
			continue
		var o := y * w
		for x in w:
			if last[x] - y >= side and solid[cls[o + x]] == 1:
				out.append(o + x)
	return out


# the 8 neighbours of a texel as bits, clockwise from the right
static func _around(fg: PackedByteArray, w: int, h: int, i: int) -> int:
	var x := i % w
	var y := i / w
	var r := x < w - 1
	var l := x > 0
	var v := 0
	if r and fg[i + 1] != 0: v |= 1
	if l and fg[i - 1] != 0: v |= 16
	if y < h - 1:
		if r and fg[i + w + 1] != 0: v |= 2
		if fg[i + w] != 0: v |= 4
		if l and fg[i + w - 1] != 0: v |= 8
	if y > 0:
		if l and fg[i - w - 1] != 0: v |= 32
		if fg[i - w] != 0: v |= 64
		if r and fg[i - w + 1] != 0: v |= 128
	return v


# 1 where a texel with these neighbours may go: the rest stays in one piece and it is not the end of a line
static func _simple_table() -> PackedByteArray:
	if _simple.size() == 256:
		return _simple
	var t := PackedByteArray()
	t.resize(256)
	for v in 256:
		var n := 0
		var c := 0
		for k in 8:
			n += (v >> k) & 1
		for k: int in [0, 2, 4, 6]:
			var a := 1 - ((v >> k) & 1)
			c += a - a * (1 - ((v >> (k + 1)) & 1)) * (1 - ((v >> ((k + 2) % 8)) & 1))
		t[v] = 1 if c == 1 and n >= 2 else 0
	_simple = t
	return t


# thin the strip texels (fg == 1) to lines, from all four sides in turn
static func _skeleton(fg: PackedByteArray, w: int, h: int, strip: PackedInt32Array) -> PackedInt32Array:
	var simple := _simple_table()
	var left := strip
	var gone := true
	while gone:
		gone = false
		for side: int in [64, 4, 1, 16]:
			var rim := PackedInt32Array()
			for i in left:
				if fg[i] == 1:
					var v := _around(fg, w, h, i)
					if (v & side) == 0 and simple[v] == 1:
						rim.append(i)
			for i in rim:
				if simple[_around(fg, w, h, i)] == 1:
					fg[i] = 0
					gone = true
		var rest := PackedInt32Array()
		for i in left:
			if fg[i] == 1:
				rest.append(i)
		left = rest
	return left


# lines of a skeleton as chains between forks; short dead ends are left out
static func _skeleton_chains(fg: PackedByteArray, w: int, h: int, texels: PackedInt32Array, spur: float) -> Array[Dictionary]:
	var links := {}                      # texel -> Array of neighbour texels
	var anchored := {}                   # touches thick rock
	var steps := [1, w + 1, w, w - 1, -1, -w - 1, -w, -w + 1]
	for i in texels:
		var v := _around(fg, w, h, i)
		var list: Array = []
		for k in 8:
			if (v >> k) & 1 == 0:
				continue
			# a diagonal neighbour only counts when no straight one leads there
			if k % 2 == 1 and ((v >> (k - 1)) & 1 == 1 or (v >> ((k + 1) % 8)) & 1 == 1):
				continue
			var j: int = i + steps[k]
			if fg[j] == 2:
				anchored[i] = true
			else:
				list.append(j)
		links[i] = list
	# forks that touch are one node in their middle
	var node := {}
	var spot := {}
	for i in texels:
		if (links[i] as Array).size() < 3 or node.has(i):
			continue
		var group: Array[int] = [i]
		node[i] = i
		var sum := Vector2.ZERO
		var k := 0
		while k < group.size():
			var a := group[k]
			k += 1
			sum += Vector2(a % w + 0.5, a / w + 0.5)
			for b: int in links[a]:
				if not node.has(b) and (links[b] as Array).size() >= 3:
					node[b] = i
					group.append(b)
		spot[i] = sum / group.size()
	for i in texels:
		if (links[i] as Array).size() < 2 and not node.has(i):
			node[i] = i
			spot[i] = Vector2(i % w + 0.5, i / w + 0.5)
	var chains: Array[Dictionary] = []
	var used := {}
	var starts: Array = node.keys()
	starts.append_array(Array(texels))   # rings have no node
	for s: int in starts:
		if not node.has(s) and used.has(s):
			continue
		for first: int in links[s]:
			if node.has(s) and node.has(first) and node[s] == node[first]:
				continue
			if used.has(first) and not node.has(first):
				continue
			if node.has(first) and (used.has(Vector2i(s, first)) or used.has(Vector2i(first, s))):
				continue
			var pts := PackedVector2Array([spot[node[s]] if node.has(s) else Vector2(s % w + 0.5, s / w + 0.5)])
			var before := s
			var cur := first
			used[Vector2i(s, first)] = true
			used[s] = true
			while not node.has(cur) and cur != s:
				used[cur] = true
				pts.append(Vector2(cur % w + 0.5, cur / w + 0.5))
				var to := -1
				for j: int in links[cur]:
					if j != before:
						to = j
				before = cur
				if to < 0:
					break
				cur = to
			if not node.has(s):
				if pts.size() >= 3:
					chains.append({"pts": pts, "closed": true, "nodes": [s, s], "ends": ["free", "free"]})
				break
			used[Vector2i(before, cur)] = true
			if node.has(cur):
				pts.append(spot[node[cur]])
				chains.append({"pts": pts, "closed": false, "nodes": [node[s], node[cur]], "ends": ["join" if anchored.has(s) and (links[s] as Array).size() < 2 else "free", "join" if anchored.has(cur) and (links[cur] as Array).size() < 2 else "free"]})
	var out: Array[Dictionary] = []
	for c in chains:
		if not bool(c["closed"]):
			var dead := 0
			var fork := 0
			for e in 2:
				var n: int = (c["nodes"] as Array)[e]
				if (links[n] as Array).size() >= 3:
					fork += 1
				elif str((c["ends"] as Array)[e]) == "free":
					dead += 1
			if dead == 1 and fork == 1 and _length(c["pts"]) < spur:
				continue
		out.append(c)
	return out


static func _length(pts: PackedVector2Array) -> float:
	var l := 0.0
	for i in range(1, pts.size()):
		l += pts[i - 1].distance_to(pts[i])
	return l


# Thinning eats the ends of a strip and bends them into a corner: drop the last bit and go on in the direction before it
# to where the strip really ends.
static func _lengthen(pts: PackedVector2Array, at_end: bool, cls: PackedByteArray, w: int, h: int, thin: int) -> PackedVector2Array:
	if pts.size() < 2:
		return pts
	if _length(pts) > thin * 3.0:
		var line := pts.duplicate()
		if at_end:
			line.reverse()
		var cut := thin * 0.7
		while line.size() > 2 and line[0].distance_to(line[1]) <= cut:
			cut -= line[0].distance_to(line[1])
			line.remove_at(0)
		if at_end:
			line.reverse()
		pts = line
	var n := pts.size()
	var p := pts[n - 1] if at_end else pts[0]
	var dir := -_heading(pts, at_end, thin * 2.0)
	if absf(dir.x) < 0.1:
		dir = Vector2(0, signf(dir.y))
	elif absf(dir.y) < 0.1:
		dir = Vector2(signf(dir.x), 0)
	var q := p
	for i in thin * 4:
		var t := q + dir * 0.5
		if t.x < 0.0 or t.y < 0.0 or t.x >= w or t.y >= h:
			q = t.clamp(Vector2.ZERO, Vector2(w, h))
			break
		if cls[int(t.y) * w + int(t.x)] != C_STRIP:
			break
		q = t
	if q.distance_to(p) < 0.25:
		return pts
	if at_end:
		pts.append(q)
	else:
		pts.insert(0, q)
	return pts

# ---------------------------------------------------------------- simplify, straighten, join

static func _tidy(raw: PackedVector2Array, closed: bool, eps: float, straighten: bool) -> PackedVector2Array:
	if closed and raw.size() > 3:
		# start at a corner, never in the middle of a side
		var mid := Vector2.ZERO
		for p in raw:
			mid += p
		mid /= raw.size()
		var far := 0
		for k in raw.size():
			if raw[k].distance_squared_to(mid) > raw[far].distance_squared_to(mid):
				far = k
		raw = raw.slice(far) + raw.slice(0, far)
	var pts := MapContour.simplify(raw, eps, closed)
	if not straighten or pts.size() < 2:
		return pts
	# segments: axis 0 free, 1 level, 2 upright; at = its y / x; w = weight. A shaky stretch that stays within a narrow
	# band is one segment, at the mean height of the raw line.
	var segs: Array[Dictionary] = []
	var ri := 0
	var n := pts.size()
	var ends := n if closed else n - 1
	var band := maxf(2.0, eps * 2.0)
	var i := 0
	while i < ends:
		var axis := 0
		var to := i + 1
		var best := 0.0
		for ax: int in [1, 2]:
			var lo := INF
			var hi := -INF
			for j in range(i, ends + 1):
				var v := pts[j % n]
				var minor := v.y if ax == 1 else v.x
				lo = minf(lo, minor)
				hi = maxf(hi, minor)
				if hi - lo > band:
					break
				var d := (v - pts[i]).abs()
				var far := d.x if ax == 1 else d.y
				if far > best and far >= (hi - lo) * 5.0:
					best = far
					axis = ax
					to = j
		var a := pts[i]
		var b := pts[to % n]
		var sum := 0.0
		var weight := 0.0
		for j in range(i + 1, to + 1):
			var guard := raw.size() + 1
			while guard > 0:
				guard -= 1
				var p := raw[ri % raw.size()]
				var q := raw[(ri + 1) % raw.size()]
				var part := absf(q.x - p.x) if axis == 1 else absf(q.y - p.y)
				sum += part * ((p.y + q.y) if axis == 1 else (p.x + q.x)) * 0.5
				weight += part
				ri += 1
				if q == pts[j % n]:
					break
		segs.append({"axis": axis, "at": sum / weight if weight > 0.0 else 0.0, "w": weight, "a": a, "b": b})
		i = to
	# neighbours on nearly the same line are one
	var list: Array[Dictionary] = []
	for s in segs:
		if not list.is_empty() and _same_line(list[list.size() - 1], s, eps):
			_add_seg(list[list.size() - 1], s)
		else:
			list.append(s)
	if closed and list.size() > 3 and _same_line(list[list.size() - 1], list[0], eps):
		var tail: Dictionary = list.pop_back()
		_add_seg(tail, list[0])
		list[0] = tail
	var out := PackedVector2Array()
	var m := list.size()
	for k in m:
		var cur := list[k]
		if k == 0 and not closed:
			_push(out, _on(cur, cur["a"]))
			continue
		_corner(out, list[(k - 1 + m) % m], cur)
	if not closed:
		_push(out, _on(list[m - 1], list[m - 1]["b"]))
	elif out.size() > 1 and out[0].distance_to(out[out.size() - 1]) < 0.05:
		out.remove_at(out.size() - 1)
	return out if out.size() >= (3 if closed else 2) else pts


static func _same_line(a: Dictionary, b: Dictionary, eps: float) -> bool:
	return int(a["axis"]) != 0 and a["axis"] == b["axis"] and absf(float(a["at"]) - float(b["at"])) <= eps * 1.5


static func _add_seg(a: Dictionary, b: Dictionary) -> void:
	var w := float(a["w"]) + float(b["w"])
	a["at"] = (float(a["at"]) * float(a["w"]) + float(b["at"]) * float(b["w"])) / maxf(0.001, w)
	a["w"] = w
	a["b"] = b["b"]


static func _on(s: Dictionary, p: Vector2) -> Vector2:
	match int(s["axis"]):
		1: return Vector2(p.x, float(s["at"]))
		2: return Vector2(float(s["at"]), p.y)
	return p


static func _corner(out: PackedVector2Array, a: Dictionary, b: Dictionary) -> void:
	var p: Vector2 = b["a"]
	if int(a["axis"]) == int(b["axis"]):
		_push(out, _on(a, p))
		_push(out, _on(b, p))
	else:
		_push(out, _on(b, _on(a, p)))


static func _push(out: PackedVector2Array, p: Vector2) -> void:
	if out.is_empty() or out[out.size() - 1].distance_to(p) > 0.05:
		out.append(p)


# let the open end of line `me` meet the line it belongs to (a hair beyond it, so that no light slips through)
static func _join(pts: PackedVector2Array, at_end: bool, lines: Array[Dictionary], me: int, reach: float, over: float) -> PackedVector2Array:
	var n := pts.size()
	if n < 2:
		return pts
	var p := pts[n - 1] if at_end else pts[0]
	var q := pts[n - 2] if at_end else pts[1]
	var dir := (p - q).normalized()
	var best := reach
	var hit := Vector2.INF
	var near := reach
	var near_p := Vector2.INF
	for i in lines.size():
		var o: PackedVector2Array = lines[i]["pts"]
		var on := o.size()
		for k in on if bool(lines[i]["closed"]) else on - 1:
			if i == me and k == (n - 2 if at_end else 0):
				continue
			var a := o[k]
			var b := o[(k + 1) % on]
			var c := Geometry2D.get_closest_point_to_segment(p, a, b)
			if c.distance_to(p) < near and (i != me or c.distance_to(q) > 0.05):
				near = c.distance_to(p)
				near_p = c
			var x: Variant = Geometry2D.segment_intersects_segment(q, p + dir * reach, a - (b - a).normalized() * 0.1, b + (b - a).normalized() * 0.1)
			if x != null and (x as Vector2).distance_to(p) < best and (x as Vector2).distance_to(q) > 0.05:
				best = (x as Vector2).distance_to(p)
				hit = x
	if hit != Vector2.INF:
		pts[n - 1 if at_end else 0] = hit + dir * over
	elif near_p != Vector2.INF and near > 0.01:
		if at_end:
			pts.append(near_p)
		else:
			pts.insert(0, near_p)
	return pts

# ================================================================ generate again

## The wall list of a record after "Create walls from zones": `fresh` (walls_from_zones) plus everything that is not an
## untouched generated wall. Doors, secret doors, windows and open passages are cut into the fresh walls and keep their
## ids; where a wall of the user's own runs along a border, the generated one is left out. An unchanged wall keeps its id.
## Does not change its arguments; `record` = {walls, passages}, everything in ORIGINAL px.
static func regenerate(fresh: Array, record: Dictionary, orig_size: Vector2, mask_size: Vector2i) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var texel := maxf(orig_size.x / maxi(1, mask_size.x), orig_size.y / maxi(1, mask_size.y))
	var own: Array[Dictionary] = []      # {pts, closed}
	var borders: Array[Dictionary] = []  # {line, pts, closed}: where a changed generated wall came from, and that wall
	var gaps: Array[PackedVector2Array] = []
	var old_ids := {}
	for w: Dictionary in record.get("walls", []):
		var pts := Store.points(w.get("points", []))
		if is_generated(w):
			old_ids[_shape_key(w)] = str(w.get("id", ""))
			continue
		out.append(w.duplicate(true))
		if pts.size() < 2:
			continue
		if is_opening(w):
			gaps.append(PackedVector2Array([pts[0], pts[pts.size() - 1]]))
		else:
			own.append({"pts": pts, "closed": bool(w.get("closed", false)) and pts.size() > 2})
			for line: Variant in w["from"] if w.get("from") is Array else []:
				var l := Store.points(line)
				if l.size() > 1:
					borders.append({"line": l, "own": _ring(own[own.size() - 1])})
	for p: Dictionary in record.get("passages", []):
		var ab := Store.points([p.get("a", []), p.get("b", [])])
		if ab.size() == 2:
			gaps.append(ab)
	for f: Dictionary in fresh:
		var parts: Array[Dictionary] = [{"pts": Store.points(f["points"]), "closed": bool(f.get("closed", false))}]
		parts = _without_own(parts, own, texel * 3.0)
		# the border of a wall the user changed: that wall stands for it now, wherever it was moved
		for b in borders:
			var left: Array[Dictionary] = []
			for part in parts:
				left.append_array(_without_line(part, b["line"], texel * 5.0, texel * 15.0, b["own"], texel * 30.0))
			parts = left
		for g in gaps:
			var rest: Array[Dictionary] = []
			for part in parts:
				rest.append_array(cut_gap(part["pts"], bool(part["closed"]), g[0], g[1], texel * 6.0))
			parts = rest
		for part in parts:
			if (part["pts"] as PackedVector2Array).size() < 2:
				continue
			var w := _wall(part["pts"], bool(part["closed"]))
			var key := _shape_key(w)
			if old_ids.has(key):
				w["id"] = old_ids[key]
				old_ids.erase(key)
			out.append(w)
	return out


## A generated wall nobody changed: "generate again" replaces it.
static func is_generated(wall: Dictionary) -> bool:
	return bool(wall.get("auto", false)) and str(wall.get("preset", "solid")) == "solid"


static func is_opening(wall: Dictionary) -> bool:
	return str(wall.get("preset", "")) in ["door", "secret", "window"]


static func _shape_key(w: Dictionary) -> String:
	var s := "c" if bool(w.get("closed", false)) else "o"
	for p in Store.points(w.get("points", [])):
		s += "|%d,%d" % [roundi(p.x * 10.0), roundi(p.y * 10.0)]
	return s


## Take the stretch a-b out of a polyline; the pieces end exactly in a and b. Unlike MapBuild.cut_polyline this also
## works across corners and on curved (cave) walls. Returns the unchanged line when a-b does not run along it.
static func cut_gap(pts: PackedVector2Array, closed: bool, a: Vector2, b: Vector2, tol: float) -> Array[Dictionary]:
	var whole: Array[Dictionary] = [{"pts": pts, "closed": closed}]
	var width := a.distance_to(b)
	if pts.size() < 2 or width < 0.5:
		return whole
	var seq := pts.duplicate()
	if closed:
		seq.append(pts[0])
	var total := _length(seq)
	var pa := _project(seq, a)
	var pb := _project(seq, b)
	# never further off than the gap is wide (a small door must not cut a wall beside it)
	var most := minf(tol, width * 0.75)
	if pa.y > most or pb.y > most:
		return whole
	var from := minf(pa.x, pb.x)
	var to := maxf(pa.x, pb.x)
	var first := a if pa.x <= pb.x else b
	var second := b if pa.x <= pb.x else a
	var wraps := closed and to - from > total * 0.5
	var gone := total - (to - from) if wraps else to - from
	if gone < width * 0.4 or gone > width * 1.7 + most * 2.0:
		return whole
	var out: Array[Dictionary] = []
	if wraps:
		var mid := _between(seq, from, to)
		_add_piece(out, first, mid, second)
	elif closed:
		var line := _between(seq, to, total)
		if not line.is_empty() and line[line.size() - 1].distance_to(seq[0]) < 0.01:
			line.remove_at(line.size() - 1)
		line.append(seq[0])
		line.append_array(_between(seq, 0.0, from))
		_add_piece(out, second, line, first)
	else:
		if from > 0.5:
			var head := PackedVector2Array([seq[0]])
			head.append_array(_between(seq, 0.0, from))
			_add_piece(out, Vector2.INF, head, first)
		if total - to > 0.5:
			var tail := _between(seq, to, total)
			tail.append(seq[seq.size() - 1])
			_add_piece(out, second, tail, Vector2.INF)
	return out


static func _add_piece(out: Array[Dictionary], first: Vector2, mid: PackedVector2Array, last: Vector2) -> void:
	var line := PackedVector2Array()
	if first != Vector2.INF:
		line.append(first)
	for p in mid:
		if line.is_empty() or line[line.size() - 1].distance_to(p) > 0.05:
			line.append(p)
	if last != Vector2.INF and (line.is_empty() or line[line.size() - 1].distance_to(last) > 0.05):
		line.append(last)
	if line.size() >= 2:
		out.append({"pts": line, "closed": false})


# corners strictly between two places along the line
static func _between(seq: PackedVector2Array, from: float, to: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var at := 0.0
	for i in range(1, seq.size()):
		at += seq[i - 1].distance_to(seq[i])
		if at > from + 0.05 and at < to - 0.05:
			out.append(seq[i])
	return out


# nearest place on a polyline: x = distance along it, y = distance from it
static func _project(seq: PackedVector2Array, p: Vector2) -> Vector2:
	var best := Vector2(0.0, INF)
	var at := 0.0
	for i in range(1, seq.size()):
		var c := Geometry2D.get_closest_point_to_segment(p, seq[i - 1], seq[i])
		var d := c.distance_to(p)
		if d < best.y:
			best = Vector2(at + seq[i - 1].distance_to(c), d)
		at += seq[i - 1].distance_to(seq[i])
	return best


# leave out what runs along the user's own walls for a while (a mere crossing stays)
static func _without_own(parts: Array[Dictionary], own: Array[Dictionary], tol: float) -> Array[Dictionary]:
	for o in own:
		var line := _ring(o)
		var next: Array[Dictionary] = []
		for part in parts:
			next.append_array(_without_line(part, line, tol, tol * 5.0, line, tol * 1.5))
		parts = next
	return parts


# the points of a wall, a closed one with its first point again at the end
static func _ring(o: Dictionary) -> PackedVector2Array:
	var line: PackedVector2Array = (o["pts"] as PackedVector2Array).duplicate()
	if bool(o["closed"]):
		line.append(line[0])
	return line


# most: a shorter stretch along the line counts as a crossing. What is left ends on the wall `meet`, a cut end when that
# is within `reach` (the user may have moved it), any other end only when it lies beside it.
static func _without_line(part: Dictionary, line: PackedVector2Array, tol: float, most: float, meet: PackedVector2Array, reach: float) -> Array[Dictionary]:
	var same: Array[Dictionary] = [part]
	var pts: PackedVector2Array = (part["pts"] as PackedVector2Array).duplicate()
	if pts.size() < 2 or not MapGeo.polygon_bounds(pts).grow(tol).intersects(MapGeo.polygon_bounds(line).grow(tol)):
		return same
	var closed := bool(part["closed"])
	if closed:
		pts.append(pts[0])
	# short steps, each free or covered; then stretches of equal state
	var spans: Array[Dictionary] = []    # {covered, pts, len}
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var n := maxi(1, ceili(a.distance_to(b) / tol))
		for k in n:
			var p := a.lerp(b, float(k) / n)
			var q := a.lerp(b, float(k + 1) / n)
			var covered := _project(line, (p + q) * 0.5).y <= tol
			if spans.is_empty() or bool(spans[spans.size() - 1]["covered"]) != covered:
				spans.append({"covered": covered, "pts": PackedVector2Array([p]), "len": 0.0})
			var s := spans[spans.size() - 1]
			var sp: PackedVector2Array = s["pts"]
			# corners only
			if sp.size() > 1 and k > 0:
				sp[sp.size() - 1] = q
			else:
				sp.append(q)
			s["pts"] = sp
			s["len"] = float(s["len"]) + p.distance_to(q)
	for s in spans:
		if bool(s["covered"]) and float(s["len"]) < most:
			s["covered"] = false
	var out: Array[Dictionary] = []
	var any := false
	var open := false
	for s in spans:
		if bool(s["covered"]):
			any = true
			open = false
			continue
		if open:
			var l: PackedVector2Array = out[out.size() - 1]["pts"]
			l.append_array((s["pts"] as PackedVector2Array).slice(1))
			out[out.size() - 1]["pts"] = l
		else:
			out.append({"pts": s["pts"], "closed": false})
			open = true
	if not any:
		return same
	if closed and out.size() > 1 and not bool(spans[0]["covered"]) and not bool(spans[spans.size() - 1]["covered"]):
		var tail: PackedVector2Array = out.pop_back()["pts"]
		tail.append_array((out[0]["pts"] as PackedVector2Array).slice(1))
		out[0]["pts"] = tail
	var keep: Array[Dictionary] = []
	for o in out:
		var l := MapContour.simplify(o["pts"], 0.05, false)
		if _length(l) < tol * 2.0:
			continue
		# meet the own wall instead of stopping beside it
		for e in 2:
			var p := l[0] if e == 0 else l[l.size() - 1]
			var c := _closest(meet, p)
			var was_end := not closed and (p.distance_to(pts[0]) < 0.05 or p.distance_to(pts[pts.size() - 1]) < 0.05)
			if c.distance_to(p) <= (tol * 1.5 if was_end else reach) and c.distance_to(p) > 0.05:
				if e == 0:
					l.insert(0, c)
				else:
					l.append(c)
		keep.append({"pts": l, "closed": false})
	return keep


static func _closest(line: PackedVector2Array, p: Vector2) -> Vector2:
	var best := Vector2.INF
	for i in range(1, line.size()):
		var c := Geometry2D.get_closest_point_to_segment(p, line[i - 1], line[i])
		if best == Vector2.INF or c.distance_to(p) < best.distance_to(p):
			best = c
	return best
