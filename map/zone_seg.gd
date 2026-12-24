class_name ZoneSeg
extends RefCounted
## Splits a map picture into connected areas (no kinds yet, see ZoneKinds) and the magic wand flood.
## Pure image maths without nodes or shared state: safe on a worker thread. Library: ZoneSuggest.
##
##   var seg := ZoneSeg.new()
##   if seg.partition(img):  seg.merge()       # seg.labels: area number 1..count per small-picture pixel
##   var mask := ZoneSeg.wand(img_small, Vector2i(120, 80), 30.0)   # one byte (0/1) per pixel
##
## Steps: shrink to LONG px → colour/ink edges → distance to the edges → one marker per open spot →
## bucket flood (cheapest edge first) → join neighbours of like colour without a drawn edge between them.
## All pixel constants belong to a picture of LONG px on its long side.

const LONG := 512
## An edge counts as "drawn" from STRONG × the edge threshold on.
const STRONG := 1.35
const MARKER_DIST := 12             # chamfer units (3 per px)
const SMALL_AREA := 0.0012
const TINY_AREA := 0.0004
const WAND_HOLE := 0.003            # enclosed holes below this share are filled

var w := 0
var h := 0
var edge := PackedInt32Array()      # 0..255
var threshold := 0
## Brightness, blueness and redness of the slightly blurred picture.
var c0 := PackedInt32Array()
var c1 := PackedInt32Array()
var c2 := PackedInt32Array()
var fine := PackedInt32Array()      # texture: |sharp - blurred| + |blurred - coarse|, at most 63
var labels := PackedInt32Array()
var count := 0
## Per area (index = label, 0 unused): pixels and mean colour.
var area := PackedFloat64Array()
var mean0 := PackedFloat64Array()
var mean1 := PackedFloat64Array()
var mean2 := PackedFloat64Array()
## Per area: {neighbour label: PackedInt32Array[common border, strong part]}.
var near: Array[Dictionary] = []
var _borders := {}                  # low * (count + 1) + high -> [common, strong]


## Any picture as RGB8; transparent parts become black (never the hidden colour below them).
## Changes `img`: pass an owned copy.
static func to_rgb(img: Image) -> void:
	if img.is_compressed():
		img.decompress()
	if img.has_mipmaps():
		img.clear_mipmaps()
	if img.detect_alpha() != Image.ALPHA_NONE:
		img.convert(Image.FORMAT_RGBA8)
		img.premultiply_alpha()
	img.convert(Image.FORMAT_RGB8)


## Quick halving while the picture stays at LONG px or above. A 1 px side cannot be halved by the
## engine (error, size unchanged), such pictures are left to the final resize.
static func halve(img: Image) -> void:
	while maxi(img.get_width(), img.get_height()) >= LONG * 2 and mini(img.get_width(), img.get_height()) >= 2:
		img.shrink_x2()


## Shrinks (or enlarges) to LONG px on the long side. Changes `img`.
static func fit(img: Image) -> void:
	halve(img)
	var s := float(LONG) / maxi(img.get_width(), img.get_height())
	var tw := maxi(1, roundi(img.get_width() * s))
	var th := maxi(1, roundi(img.get_height() * s))
	if tw != img.get_width() or th != img.get_height():
		img.resize(tw, th, Image.INTERPOLATE_LANCZOS)


## Shrunk to 1/k and back with the engine's own filters, as RGB8 bytes: quick, good enough for the wand.
static func _blur(src: Image, k: int) -> PackedByteArray:
	var b: Image = src.duplicate()
	if k > 2 and mini(b.get_width(), b.get_height()) >= 2:
		b.shrink_x2()
	return _down_up(b, src.get_size(), k)


static func _down_up(half: Image, full: Vector2i, k: int) -> PackedByteArray:
	var to := (full / k).max(Vector2i.ONE)
	if half.get_size() != to:
		half.resize(to.x, to.y, Image.INTERPOLATE_LANCZOS if k > 2 else Image.INTERPOLATE_BILINEAR)
	half.resize(full.x, full.y, Image.INTERPOLATE_BILINEAR)
	return half.get_data()


## Half size with 1-3-3-1 weights in both directions. The engine's bilinear shrink only averages
## 2×2 px, which leaves so much noise that the picture falls into twice as many areas.
static func _soft_half(src: Image) -> Image:
	var bw := src.get_width()
	var bh := src.get_height()
	var hw := maxi(1, bw / 2)
	var hh := maxi(1, bh / 2)
	var d := src.get_data()
	var mid := PackedInt32Array()
	mid.resize(hw * bh * 3)
	var o := 0
	for y in bh:
		var row := y * bw * 3
		for x in hw:
			var a := row + (x * 2 - 1 if x > 0 else 0) * 3
			var b := row + x * 6
			var c := row + mini(bw - 1, x * 2 + 1) * 3
			var e := row + mini(bw - 1, x * 2 + 2) * 3
			mid[o] = d[a] + 3 * (d[b] + d[c]) + d[e]
			mid[o + 1] = d[a + 1] + 3 * (d[b + 1] + d[c + 1]) + d[e + 1]
			mid[o + 2] = d[a + 2] + 3 * (d[b + 2] + d[c + 2]) + d[e + 2]
			o += 3
	var out := PackedByteArray()
	out.resize(hw * hh * 3)
	var line := hw * 3
	o = 0
	for y in hh:
		var a := (y * 2 - 1 if y > 0 else 0) * line
		var b := y * 2 * line
		var c := mini(bh - 1, y * 2 + 1) * line
		var e := mini(bh - 1, y * 2 + 2) * line
		for x in line:
			out[o] = (mid[a + x] + 3 * (mid[b + x] + mid[c + x]) + mid[e + x] + 32) >> 6
			o += 1
	return Image.create_from_data(hw, hh, false, Image.FORMAT_RGB8, out)


## First pass: many small areas. `img` must be RGB8 and already fitted; it is only read.
func partition(img: Image) -> bool:
	w = img.get_width()
	h = img.get_height()
	if w <= 0 or h <= 0:
		return false
	_find_edges(img)
	_flood_areas(_edge_distance())
	return true


func _find_edges(img: Image) -> void:
	var n := w * h
	var sharp := img.get_data()
	var half := _soft_half(img)
	var coarse := _down_up(half.duplicate(), img.get_size(), 6)
	var soft := _down_up(half, img.get_size(), 2)
	var a0 := PackedInt32Array()
	a0.resize(n)
	var a1 := a0.duplicate()
	var a2 := a0.duplicate()
	var e := a0.duplicate()
	var tx := a0.duplicate()
	var j := 0
	for i in n:
		var r := soft[j]
		var b := soft[j + 2]
		var y := (r * 77 + soft[j + 1] * 151 + b * 28) >> 8
		var ys := (sharp[j] * 77 + sharp[j + 1] * 151 + sharp[j + 2] * 28) >> 8
		var yc := (coarse[j] * 77 + coarse[j + 1] * 151 + coarse[j + 2] * 28) >> 8
		a0[i] = y
		a1[i] = b - y
		a2[i] = r - y
		# thin dark lines: darker than their surroundings
		e[i] = clampi(yc - ys - 22, 0, 127) * 2
		tx[i] = mini(absi(ys - y) + absi(y - yc), 63)
		j += 3
	var hist := PackedInt32Array()
	hist.resize(256)
	for y in h:
		var row := y * w
		for x in w:
			var i := row + x
			var l := i - 1 if x > 0 else i
			var r := i + 1 if x < w - 1 else i
			var u := i - w if y > 0 else i
			var d := i + w if y < h - 1 else i
			var gx := absi(a0[r] - a0[l]) + (absi(a1[r] - a1[l]) + absi(a2[r] - a2[l])) / 2
			var gy := absi(a0[d] - a0[u]) + (absi(a1[d] - a1[u]) + absi(a2[d] - a2[u])) / 2
			var v := mini(255, maxi(e[i], maxi(gx, gy)))
			e[i] = v
			hist[v] += 1
	c0 = a0
	c1 = a1
	c2 = a2
	fine = tx
	edge = e
	threshold = _threshold_of(hist, n)


## Edge threshold: 72nd percentile of the edge strengths, within sensible limits.
static func _threshold_of(hist: PackedInt32Array, total: int) -> int:
	var t := 0
	var acc := hist[0]
	while acc < 0.72 * total and t < 255:
		t += 1
		acc += hist[t]
	return clampi(t, 16, 46)


func _edge_distance() -> PackedInt32Array:
	var dist := PackedInt32Array()
	dist.resize(w * h)
	for i in w * h:
		dist[i] = 0 if edge[i] >= threshold else 99999
	chamfer(dist, w, h)
	return dist


## 3-4 chamfer distance in place: 0 = target pixels, anything large elsewhere. 3 units = 1 px.
static func chamfer(dist: PackedInt32Array, dw: int, dh: int) -> void:
	for y in dh:
		var row := y * dw
		for x in dw:
			var i := row + x
			var v := dist[i]
			if v == 0:
				continue
			if x > 0:
				v = mini(v, dist[i - 1] + 3)
			if y > 0:
				v = mini(v, dist[i - dw] + 3)
				if x > 0:
					v = mini(v, dist[i - dw - 1] + 4)
				if x < dw - 1:
					v = mini(v, dist[i - dw + 1] + 4)
			dist[i] = v
	for y in range(dh - 1, -1, -1):
		var row := y * dw
		for x in range(dw - 1, -1, -1):
			var i := row + x
			var v := dist[i]
			if v == 0:
				continue
			if x < dw - 1:
				v = mini(v, dist[i + 1] + 3)
			if y < dh - 1:
				v = mini(v, dist[i + dw] + 3)
				if x > 0:
					v = mini(v, dist[i + dw - 1] + 4)
				if x < dw - 1:
					v = mini(v, dist[i + dw + 1] + 4)
			dist[i] = v


## Markers = connected spots far from every edge; then every pixel joins the marker that reaches it
## over the weakest edge (watershed with 256 buckets, linked lists in two flat arrays).
func _flood_areas(dist: PackedInt32Array) -> void:
	var n := w * h
	var lab := PackedInt32Array()
	lab.resize(n)
	var nxt := PackedInt32Array()
	nxt.resize(n)
	var seeds := PackedInt32Array()
	var m := 0
	for i0 in n:
		if dist[i0] < MARKER_DIST or lab[i0] != 0:
			continue
		m += 1
		lab[i0] = m
		nxt[0] = i0                 # used as a stack here
		var top := 1
		while top > 0:
			top -= 1
			var i := nxt[top]
			var x := i % w
			seeds.append(i)
			if x > 0 and dist[i - 1] >= MARKER_DIST and lab[i - 1] == 0:
				lab[i - 1] = m
				nxt[top] = i - 1
				top += 1
			if x < w - 1 and dist[i + 1] >= MARKER_DIST and lab[i + 1] == 0:
				lab[i + 1] = m
				nxt[top] = i + 1
				top += 1
			if i >= w and dist[i - w] >= MARKER_DIST and lab[i - w] == 0:
				lab[i - w] = m
				nxt[top] = i - w
				top += 1
			if i < n - w and dist[i + w] >= MARKER_DIST and lab[i + w] == 0:
				lab[i + w] = m
				nxt[top] = i + w
				top += 1
	if m == 0:                      # no open spot anywhere: the whole picture is one area
		m = 1
		lab[0] = 1
		seeds.append(0)
	seeds.sort()
	var head := PackedInt32Array()
	head.resize(256)
	head.fill(-1)
	var e := edge
	var lv := 0
	var si := 0
	var ns := seeds.size()
	while true:
		var i := 0
		if si < ns:
			i = seeds[si]
			si += 1
		else:
			while lv < 256 and head[lv] < 0:
				lv += 1
			if lv == 256:
				break
			i = head[lv]
			head[lv] = nxt[i]
		var l := lab[i]
		var x := i % w
		if x > 0 and lab[i - 1] == 0:
			lab[i - 1] = l
			var q := maxi(e[i - 1], lv)
			nxt[i - 1] = head[q]
			head[q] = i - 1
		if x < w - 1 and lab[i + 1] == 0:
			lab[i + 1] = l
			var q := maxi(e[i + 1], lv)
			nxt[i + 1] = head[q]
			head[q] = i + 1
		if i >= w and lab[i - w] == 0:
			lab[i - w] = l
			var q := maxi(e[i - w], lv)
			nxt[i - w] = head[q]
			head[q] = i - w
		if i < n - w and lab[i + w] == 0:
			lab[i + w] = l
			var q := maxi(e[i + w], lv)
			nxt[i + w] = head[q]
			head[q] = i + w
	labels = lab
	count = m


## Second pass: joins neighbours of like colour without a drawn edge between them, renumbers the
## areas 1..count and fills area, mean colours and `near`.
func merge() -> void:
	_measure_borders()
	var n := w * h
	var m := count
	var par := PackedInt32Array()
	par.resize(m + 1)
	for i in m + 1:
		par[i] = i
	for turn in 12:
		var joins := []
		for key: int in _borders:
			var a := key / (m + 1)
			var b := key % (m + 1)
			var r: PackedInt32Array = _borders[key]
			var dc := 0.7 * absf(mean0[a] - mean0[b]) + absf(mean1[a] - mean1[b]) + absf(mean2[a] - mean2[b])
			var share := float(r[1]) / r[0]
			var least := minf(area[a], area[b])
			var small := least < SMALL_AREA * n
			var lim_c := 60.0 if small else 15.0
			var lim_e := 1.1 if small else 0.42
			var cost := dc / lim_c + share / lim_e
			if (dc < lim_c and share < lim_e and cost < 1.35) or least < TINY_AREA * n:
				joins.append([cost, a, b])
		if joins.is_empty():
			break
		joins.sort()
		var used := {}              # one join per area and round keeps the means honest
		for q: Array in joins:
			var a: int = q[1]
			var b: int = q[2]
			if used.has(a) or used.has(b):
				continue
			used[a] = true
			used[b] = true
			par[b] = a
			var sum := area[a] + area[b]
			mean0[a] = (mean0[a] * area[a] + mean0[b] * area[b]) / sum
			mean1[a] = (mean1[a] * area[a] + mean1[b] * area[b]) / sum
			mean2[a] = (mean2[a] * area[a] + mean2[b] * area[b]) / sum
			area[a] = sum
		var joined := {}
		for key: int in _borders:
			var a := par[key / (m + 1)]
			var b := par[key % (m + 1)]
			if a == b:
				continue
			var r: PackedInt32Array = _borders[key]
			var k2 := mini(a, b) * (m + 1) + maxi(a, b)
			if joined.has(k2):
				var o: PackedInt32Array = joined[k2]
				joined[k2] = PackedInt32Array([o[0] + r[0], o[1] + r[1]])
			else:
				joined[k2] = r
		_borders = joined
	_renumber(par)


## Common border and its strong part for every pair of neighbours, plus size and colour of the areas.
func _measure_borders() -> void:
	var m := count
	var lab := labels
	var e := edge
	var s := PackedFloat64Array()
	s.resize(m + 1)
	var s0 := s.duplicate()
	var s1 := s.duplicate()
	var s2 := s.duplicate()
	var lim := STRONG * threshold
	var table := {}
	for y in h:
		for x in w:
			var i := y * w + x
			var l := lab[i]
			s[l] += 1.0
			s0[l] += c0[i]
			s1[l] += c1[i]
			s2[l] += c2[i]
			for k in 2:             # 0: pixel to the left, 1: pixel above
				if (x if k == 0 else y) == 0:
					continue
				var o := lab[i - 1 if k == 0 else i - w]
				if o == l:
					continue
				var strong := 0
				for yy in range(maxi(0, y - 1 - k), mini(h, y + 2)):
					for xx in range(maxi(0, x - 2 + k), mini(w, x + 2)):
						if e[yy * w + xx] >= lim:
							strong = 1
				var key := mini(o, l) * (m + 1) + maxi(o, l)
				if table.has(key):
					var r: PackedInt32Array = table[key]
					r[0] += 1
					r[1] += strong
					table[key] = r
				else:
					table[key] = PackedInt32Array([1, strong])
	for l in range(1, m + 1):
		var d := maxf(s[l], 1.0)
		s0[l] /= d
		s1[l] /= d
		s2[l] /= d
	area = s
	mean0 = s0
	mean1 = s1
	mean2 = s2
	_borders = table


func _renumber(par: PackedInt32Array) -> void:
	var m := count
	var to := PackedInt32Array()
	to.resize(m + 1)
	var k := 0
	for i in range(1, m + 1):
		if par[i] == i:
			k += 1
			to[i] = k
			area[k] = area[i]
			mean0[k] = mean0[i]
			mean1[k] = mean1[i]
			mean2[k] = mean2[i]
	for i in range(1, m + 1):
		var r := i
		while par[r] != r:
			r = par[r]
		if r != i:
			to[i] = to[r]
	var lab := labels
	for i in lab.size():
		lab[i] = to[lab[i]]
	labels = lab
	count = k
	for list: PackedFloat64Array in [area, mean0, mean1, mean2]:
		list.resize(k + 1)
	near.clear()
	for i in k + 1:
		near.append({})
	for key: int in _borders:
		var a := to[key / (m + 1)]
		var b := to[key % (m + 1)]
		near[a][b] = _borders[key]
		near[b][a] = _borders[key]
	_borders = {}

# ---------------------------------------------------------------- magic wand

## Pixels (1) around `seed` with nearly the same colour; drawn edges stop the spread and small
## enclosed holes are filled. Result: one byte per pixel of `img_small`, row by row. All 0 when the
## seed lies outside. `tol` 5..80, 30 is a good start. Keeps nothing between calls and only reads
## the picture. Pictures above LONG px are worked on at LONG px, so the cost stays the same.
static func wand(img_small: Image, seed: Vector2i, tol: float) -> PackedByteArray:
	var out := PackedByteArray()
	if img_small == null or img_small.is_empty():
		return out
	var full := img_small.get_size()
	out.resize(full.x * full.y)
	if seed.x < 0 or seed.y < 0 or seed.x >= full.x or seed.y >= full.y:
		return out
	var img: Image = img_small.duplicate()
	to_rgb(img)
	if maxi(full.x, full.y) > LONG:
		fit(img)
	var ww := img.get_width()
	var wh := img.get_height()
	var got := _wand_flood(img, Vector2i(seed.x * ww / full.x, seed.y * wh / full.y), tol)
	if img.get_size() == full:
		return got
	var big := Image.create_from_data(ww, wh, false, Image.FORMAT_L8, got)
	big.resize(full.x, full.y, Image.INTERPOLATE_NEAREST)
	out = big.get_data()
	out[seed.y * full.x + seed.x] = 1
	return out


static func _wand_flood(img: Image, at: Vector2i, tol: float) -> PackedByteArray:
	var ww := img.get_width()
	var wh := img.get_height()
	var n := ww * wh
	var p := _blur(img, 2)
	var ref := _median_colour(p, ww, wh, at)
	var r0 := ref.x
	var r1 := ref.y
	var r2 := ref.z
	var sharp := img.get_data()
	var coarse := _blur(img, 6)
	var stop := maxi(24, _sample_threshold(sharp, p, coarse, ww, wh)) + tol
	var lim := tol * 10.0
	var got := PackedByteArray()
	got.resize(n)
	var stack := PackedInt32Array()
	stack.resize(n)
	var first := at.y * ww + at.x
	stack[0] = first
	got[first] = 1
	var top := 1
	var y1 := wh - 1
	var x1 := ww - 1
	while top > 0:
		top -= 1
		var i := stack[top]
		var x := i % ww
		var y := i / ww
		# a pixel on a strong edge is taken, but does not pass the flood on
		if i != first and _edge_at(sharp, p, coarse, i, x, y, ww, wh) >= stop:
			continue
		for q in 4:
			var o := i
			if q == 0:
				if x == 0:
					continue
				o = i - 1
			elif q == 1:
				if x == x1:
					continue
				o = i + 1
			elif q == 2:
				if y == 0:
					continue
				o = i - ww
			else:
				if y == y1:
					continue
				o = i + ww
			if got[o] != 0:
				continue
			var j := o * 3
			var r := p[j]
			var b := p[j + 2]
			var l := (r * 77 + p[j + 1] * 151 + b * 28) >> 8
			if absi(l - r0) * 7 + (absi(b - l - r1) + absi(r - l - r2)) * 10 > lim:
				continue
			got[o] = 1
			stack[top] = o
			top += 1
	_fill_holes(got, stack, ww, wh)
	return got


## Edge strength of one pixel, the same measure as in _find_edges.
static func _edge_at(sharp: PackedByteArray, p: PackedByteArray, coarse: PackedByteArray, i: int, x: int, y: int, ww: int, wh: int) -> int:
	var j := i * 3
	var ys := (sharp[j] * 77 + sharp[j + 1] * 151 + sharp[j + 2] * 28) >> 8
	var yc := (coarse[j] * 77 + coarse[j + 1] * 151 + coarse[j + 2] * 28) >> 8
	var v := clampi(yc - ys - 22, 0, 127) * 2
	for k in 2:
		var a := j
		var b := j
		if k == 0:
			a = j - 3 if x > 0 else j
			b = j + 3 if x < ww - 1 else j
		else:
			a = j - ww * 3 if y > 0 else j
			b = j + ww * 3 if y < wh - 1 else j
		var ya := (p[a] * 77 + p[a + 1] * 151 + p[a + 2] * 28) >> 8
		var yb := (p[b] * 77 + p[b + 1] * 151 + p[b + 2] * 28) >> 8
		v = maxi(v, absi(yb - ya) + (absi(p[b + 2] - yb - p[a + 2] + ya) + absi(p[b] - yb - p[a] + ya)) / 2)
	return mini(v, 255)


## The edge threshold from about 6000 spread pixels.
static func _sample_threshold(sharp: PackedByteArray, p: PackedByteArray, coarse: PackedByteArray, ww: int, wh: int) -> int:
	var hist := PackedInt32Array()
	hist.resize(256)
	var n := ww * wh
	var step := maxi(1, n / 6000) | 1
	if step > 1 and ww % step == 0:
		step += 2                   # do not run down the same columns
	var total := 0
	for i in range(0, n, step):
		hist[_edge_at(sharp, p, coarse, i, i % ww, i / ww, ww, wh)] += 1
		total += 1
	return _threshold_of(hist, total)


## Median colour (brightness, blueness, redness) of the 5×5 px around `at`.
static func _median_colour(p: PackedByteArray, ww: int, wh: int, at: Vector2i) -> Vector3i:
	var a := PackedInt32Array()
	var b := PackedInt32Array()
	var c := PackedInt32Array()
	for y in range(maxi(0, at.y - 2), mini(wh, at.y + 3)):
		for x in range(maxi(0, at.x - 2), mini(ww, at.x + 3)):
			var j := (y * ww + x) * 3
			var l := (p[j] * 77 + p[j + 1] * 151 + p[j + 2] * 28) >> 8
			a.append(l)
			b.append(p[j + 2] - l)
			c.append(p[j] - l)
	a.sort()
	b.sort()
	c.sort()
	return Vector3i(a[a.size() / 2], b[b.size() / 2], c[c.size() / 2])


## Fills holes (0) below WAND_HOLE that do not touch the picture border. `stack`: n scratch entries.
static func _fill_holes(got: PackedByteArray, stack: PackedInt32Array, ww: int, wh: int) -> void:
	var n := ww * wh
	var most := WAND_HOLE * n
	var i0 := got.find(0)
	while i0 >= 0:
		# list the hole; stack doubles as the queue, so all its pixels stay in stack[0..size)
		var size := 1
		var done := 0
		var open := false
		stack[0] = i0
		got[i0] = 2
		while done < size:
			var i := stack[done]
			done += 1
			var x := i % ww
			if x == 0 or x == ww - 1 or i < ww or i >= n - ww:
				open = true
			if x > 0 and got[i - 1] == 0:
				got[i - 1] = 2
				stack[size] = i - 1
				size += 1
			if x < ww - 1 and got[i + 1] == 0:
				got[i + 1] = 2
				stack[size] = i + 1
				size += 1
			if i >= ww and got[i - ww] == 0:
				got[i - ww] = 2
				stack[size] = i - ww
				size += 1
			if i < n - ww and got[i + ww] == 0:
				got[i + ww] = 2
				stack[size] = i + ww
				size += 1
		if not open and size < most:
			for k in size:
				got[stack[k]] = 1
		i0 = got.find(0, i0 + 1)
	for i in n:
		if got[i] == 2:
			got[i] = 0
