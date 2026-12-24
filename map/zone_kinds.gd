class_name ZoneKinds
extends RefCounted
## Guesses what the areas of a map picture are: rock, interior, outside or covered, each with a
## confidence. Works on a finished ZoneSeg; no nodes, no shared state, thread-safe. See ZoneSuggest.
##
##   var k := ZoneKinds.new()
##   k.classify(seg, clear_share)     # -> k.kind[i], k.conf[i], k.is_bg[i], k.status, k.reason
##
## Idea: the areas along the picture border with a common colour are the surroundings. What they are
## (rock or open ground) follows from colour, texture, straight outlines and dark rims; the rest is
## judged by where it lies. If there are no clear surroundings, the answer is "none" on purpose.

# the values of MapPrep / the zone mask
const UNSET := 0
const OUTSIDE := 1
const INTERIOR := 2
const ROCK := 3
const COVERED := 4
## From here on a guess counts as sure.
const SURE := 0.7

var status := "none"                # ok | unsure | none
var reason := ""                    # short English note for logs and tests
var kind := PackedInt32Array()      # per area (index = label, 0 unused)
var conf := PackedFloat64Array()
## The surroundings: every area whose kind stands and falls with what surrounds the rooms.
var is_bg := PackedByteArray()
## Kind and confidence of the surroundings (UNSET when none were found).
var bg_kind := UNSET
var bg_conf := 0.0

var _seg: ZoneSeg
var _n := 0                         # areas + 1
var _long := 0
# features per area
var _share := PackedFloat64Array()  # of the picture
var _rim := PackedFloat64Array()    # of the picture border
var _tex := PackedFloat64Array()    # median texture
var _busy := PackedFloat64Array()   # share of strongly textured pixels
var _lift := PackedFloat64Array()   # brightness deep inside minus brightness near the border
var _depth := PackedFloat64Array()  # largest distance to the border, px
var _bdist := PackedFloat64Array()  # colour distance to the surroundings
var _around := PackedFloat64Array() # total common border with other areas
var _bg := PackedByteArray()
var _pocket := PackedByteArray()    # enclosed, coloured like the surroundings
var _isl := PackedByteArray()       # everything else


## `clear_share`: per area the transparent share, or empty when the picture has no transparency.
func classify(seg: ZoneSeg, clear_share := PackedFloat64Array()) -> void:
	_seg = seg
	_n = seg.count + 1
	_long = maxi(seg.w, seg.h)
	kind.resize(_n)
	kind.fill(UNSET)
	conf.resize(_n)
	conf.fill(0.0)
	is_bg.resize(_n)
	is_bg.fill(0)
	if seg.count < 1:
		return
	_measure()
	_judge(clear_share)


func _done(state: String, why: String) -> void:
	status = state
	reason = why
	if state == "none":
		kind.fill(UNSET)
		conf.fill(0.0)
		is_bg.fill(0)
		bg_kind = UNSET
		bg_conf = 0.0

# ---------------------------------------------------------------- features

func _measure() -> void:
	var w := _seg.w
	var h := _seg.h
	var n := w * h
	var lab := _seg.labels
	var fine := _seg.fine
	var bright := _seg.c0
	var zero := PackedFloat64Array()
	zero.resize(_n)
	_share = zero.duplicate()
	_rim = zero.duplicate()
	_tex = zero.duplicate()
	_busy = zero.duplicate()
	_lift = zero.duplicate()
	_depth = zero.duplicate()
	_bdist = zero.duplicate()
	_around = zero.duplicate()
	for i in range(1, _n):
		_share[i] = _seg.area[i] / n
		for r: PackedInt32Array in _seg.near[i].values():
			_around[i] += r[0]
	for x in w:
		_rim[lab[x]] += 1.0
		_rim[lab[n - w + x]] += 1.0
	for y in h:
		_rim[lab[y * w]] += 1.0
		_rim[lab[y * w + w - 1]] += 1.0
	for i in _n:
		_rim[i] /= 2.0 * (w + h)
	# distance to the border of the own area (3 units per px)
	var dist := PackedInt32Array()
	dist.resize(n)
	dist.fill(99999)
	for y in h:
		for x in w:
			var i := y * w + x
			if x > 0 and lab[i] != lab[i - 1]:
				dist[i] = 0
				dist[i - 1] = 0
			if y > 0 and lab[i] != lab[i - w]:
				dist[i] = 0
				dist[i - w] = 0
	ZoneSeg.chamfer(dist, w, h)
	var hist := PackedInt32Array()
	hist.resize(_n * 64)
	var far := PackedInt32Array()
	far.resize(_n)
	var rim_sum := far.duplicate()
	var rim_cnt := far.duplicate()
	var mid_sum := far.duplicate()
	var mid_cnt := far.duplicate()
	for i in n:
		var l := lab[i]
		hist[l * 64 + fine[i]] += 1
		var d := dist[i]
		if d > far[l]:
			far[l] = d
		if d >= 42:                 # 14 px
			mid_sum[l] += bright[i]
			mid_cnt[l] += 1
		elif d >= 9 and d < 24:     # 3..8 px
			rim_sum[l] += bright[i]
			rim_cnt[l] += 1
	for l in range(1, _n):
		_depth[l] = minf(far[l] / 3.0, _long)
		if mid_cnt[l] > 60:
			_lift[l] = float(mid_sum[l]) / mid_cnt[l] - float(rim_sum[l]) / maxi(rim_cnt[l], 1)
		var half := _seg.area[l] * 0.5
		var acc := 0
		var median := -1
		var rough := 0
		for t in 64:
			acc += hist[l * 64 + t]
			if median < 0 and acc >= half:
				median = t
			if t >= 24:
				rough += hist[l * 64 + t]
		_tex[l] = median
		_busy[l] = rough / maxf(_seg.area[l], 1.0)


func _colour_gap(a: int, b: int) -> float:
	return 0.7 * absf(_seg.mean0[a] - _seg.mean0[b]) + absf(_seg.mean1[a] - _seg.mean1[b]) + absf(_seg.mean2[a] - _seg.mean2[b])


func _is_green(i: int) -> bool:
	return _seg.mean1[i] < -15.0 and _seg.mean2[i] < 2.0


## Mean of `values` over the marked areas, weighted with their size.
func _mean_of(values: PackedFloat64Array, marked: PackedByteArray) -> float:
	var sum := 0.0
	var weight := 0.0
	for i in range(1, _n):
		if marked[i]:
			sum += values[i] * _share[i]
			weight += _share[i]
	return sum / maxf(weight, 1e-9)


## Share of the outline of the marked areas that runs along the picture axes.
func _straight(marked: PackedByteArray) -> float:
	var w := _seg.w
	var h := _seg.h
	var lab := _seg.labels
	var cw := maxi(1, w / 4)
	var ch := maxi(1, h / 4)
	var sums := PackedInt32Array()
	sums.resize(cw * ch)
	for y in mini(h, ch * 4):
		var row := (y >> 2) * cw
		for x in mini(w, cw * 4):
			if marked[lab[y * w + x]]:
				sums[row + (x >> 2)] += 1
	# cells of 4×4 px, then 1-6-1 in both directions = a soft shrink to a quarter
	var cell := PackedInt32Array()
	cell.resize(cw * ch)
	for y in ch:
		for x in cw:
			var i := y * cw + x
			cell[i] = sums[i - 1 if x > 0 else i] + 6 * sums[i] + sums[i + 1 if x < cw - 1 else i]
	var soft := PackedInt32Array()
	soft.resize(cw * ch)
	for y in ch:
		for x in cw:
			var i := y * cw + x
			var v := cell[i - cw if y > 0 else i] + 6 * cell[i] + cell[i + cw if y < ch - 1 else i]
			soft[i] = v * 255 / 1024
	var along := 0
	var total := 0
	for y in ch:
		for x in cw:
			var row := y * cw
			var gx := absi(soft[row + mini(cw - 1, x + 2)] - soft[row + maxi(0, x - 2)])
			var gy := absi(soft[mini(ch - 1, y + 2) * cw + x] - soft[maxi(0, y - 2) * cw + x])
			if gx + gy > 180:
				total += 1
				if mini(gx, gy) * 5 < maxi(gx, gy):
					along += 1
	return float(along) / maxi(total, 1)


## Group number per marked area; neighbours belong together when `joined.call(i, j, border)`.
func _groups(marked: PackedByteArray, joined: Callable) -> PackedInt32Array:
	var grp := PackedInt32Array()
	grp.resize(_n)
	var k := 0
	for i0 in range(1, _n):
		if not marked[i0] or grp[i0] != 0:
			continue
		k += 1
		grp[i0] = k
		var todo := PackedInt32Array([i0])
		while not todo.is_empty():
			var i := todo[todo.size() - 1]
			todo.resize(todo.size() - 1)
			for j: int in _seg.near[i]:
				if marked[j] and grp[j] == 0 and joined.call(_seg.near[i][j]):
					grp[j] = k
					todo.append(j)
	return grp

# ---------------------------------------------------------------- kinds

func _judge(clear_share: PackedFloat64Array) -> void:
	# --- the surroundings: border areas coloured like the one with the longest picture border
	var first := 1
	for i in range(1, _n):
		if _rim[i] > _rim[first]:
			first = i
	_bg.resize(_n)
	_bg.fill(0)
	_pocket = _bg.duplicate()
	_isl = _bg.duplicate()
	var bg_rim := 0.0
	var bg_area := 0.0
	var bg_depth := 0.0
	for i in range(1, _n):
		if _rim[i] > 0.0 and _colour_gap(i, first) < 24.0:
			_bg[i] = 1
			bg_rim += _rim[i]
			bg_area += _share[i]
			bg_depth = maxf(bg_depth, _depth[i])
	var m0 := _mean_of(_seg.mean0, _bg)
	var m1 := _mean_of(_seg.mean1, _bg)
	var m2 := _mean_of(_seg.mean2, _bg)
	for i in range(1, _n):
		_bdist[i] = 0.7 * absf(_seg.mean0[i] - m0) + absf(_seg.mean1[i] - m1) + absf(_seg.mean2[i] - m2)
	var tex := _mean_of(_tex, _bg)
	var flat := tex <= 3.0
	# a thin ring: the wall of a room that fills the picture, or a printed frame
	if bg_rim >= 0.5 and bg_depth < 0.047 * _long:
		if m0 < 95.0 and bg_area < 0.12:
			for i in range(1, _n):
				kind[i] = ROCK if _bg[i] else INTERIOR
				conf[i] = 0.5
				is_bg[i] = _bg[i]
			bg_kind = ROCK
			bg_conf = 0.5
			_done("unsure", "room fills the picture")
			return
		_done("none", "picture frame")
		return
	if bg_rim < 0.35 or bg_area < 0.12:
		_done("none", "no common surroundings")
		return
	var green := m1 < -15.0 and m2 < 2.0
	if not flat and not green and _is_crossed():
		_done("none", "open ground crossed by edges")
		return

	var isl_area := 0.0
	var like_paper := 0.0
	var calm := 0.0
	var lift := 0.0
	var lift_weight := 0.0
	for i in range(1, _n):
		if _bg[i]:
			continue
		if _rim[i] == 0.0 and _bdist[i] < 30.0:
			_pocket[i] = 1
			if _bdist[i] < 20.0 and _busy[i] < 0.45:
				like_paper += _share[i]
			continue
		_isl[i] = 1
		isl_area += _share[i]
		if _busy[i] < 0.45:
			calm += _share[i]
		if _lift[i] != 0.0:
			lift += _lift[i] * _share[i]
			lift_weight += _share[i]
	lift /= maxf(lift_weight, 1e-6)
	var straight := _straight(_isl)
	# a plan drawn with lines only: rooms look like the paper
	var line := tex <= 6.0 and m0 > 190.0 and not green and like_paper > 0.08 and calm < 0.10

	if green:
		_set_bg(OUTSIDE, 0.85)
	elif flat:
		_set_bg(ROCK, 0.75 if line and m0 >= 90.0 else 0.9)
	elif m0 < 80.0:
		_set_bg(ROCK, 0.7)
	elif straight >= 0.72:
		_set_bg(OUTSIDE, 0.6)
	elif straight < 0.6 and lift - _mean_of(_lift, _bg) >= 15.0:
		_set_bg(ROCK, 0.72)
	else:
		_set_bg(ROCK, 0.5)
	# cut-out picture: nothing is drawn around the rooms, so nobody can tell from the picture
	if not clear_share.is_empty() and _mean_of(clear_share, _bg) > 0.5:
		bg_conf = minf(bg_conf, 0.5)
	for i in range(1, _n):
		if _bg[i]:
			_give(i, bg_kind, bg_conf)
			is_bg[i] = 1

	if line:
		_judge_paper_pockets()
	else:
		for i in range(1, _n):
			if _pocket[i]:
				_give(i, bg_kind, minf(bg_conf, 0.75) if _bdist[i] < 18.0 else 0.55)
				is_bg[i] = 1
		if isl_area < 0.03:
			_judge_bare(green)
			return
	_judge_islands(green)
	if line:
		for i in range(1, _n):
			if _isl[i]:
				if _busy[i] >= 0.45:
					_give(i, ROCK, 0.7)
				else:
					_give(i, INTERIOR, 0.5)
	elif bg_kind == ROCK:
		_judge_open_ground()
	_judge_objects(line)
	var sure := 0.0
	for i in range(1, _n):
		if conf[i] >= SURE:
			sure += _share[i]
	_done("ok" if sure >= 0.5 else "unsure", "")


func _set_bg(k: int, c: float) -> void:
	bg_kind = k
	bg_conf = c


func _give(i: int, k: int, c: float) -> void:
	kind[i] = k
	conf[i] = c


## True when the "surroundings" are open ground cut into pieces by drawn edges (a mountain path, a
## printed land map) and no large closed place lies inside them.
func _is_crossed() -> bool:
	var grp := _groups(_bg, func(r: PackedInt32Array) -> bool: return r[0] >= 8 and float(r[1]) / r[0] < 0.75)
	var sizes := {}
	for i in range(1, _n):
		if _bg[i]:
			sizes[grp[i]] = float(sizes.get(grp[i], 0.0)) + _share[i]
	var big := 0.0
	var sum := 0.0
	for s: float in sizes.values():
		big = maxf(big, s)
		sum += s
	if sizes.size() < 2 or sum - big <= maxf(0.10, 0.35 * big):
		return false
	# the largest walkable group that never reaches the picture border
	var walk := PackedByteArray()
	walk.resize(_n)
	for i in range(1, _n):
		walk[i] = 0 if _bg[i] or (_rim[i] == 0.0 and _bdist[i] < 30.0) else 1
	grp = _groups(walk, func(_r: PackedInt32Array) -> bool: return true)
	var closed := {}
	for i in range(1, _n):
		if walk[i]:
			closed[grp[i]] = float(closed.get(grp[i], 0.0)) + (_share[i] if _rim[i] == 0.0 else -10.0)
	for s: float in closed.values():
		if s >= 0.25:
			return false
	return true


## Line plan: enclosed spots with the colour of the paper are hatching or rooms.
func _judge_paper_pockets() -> void:
	var hatch := 0.0
	for i in range(1, _n):
		if _busy[i] >= 0.45 and _rim[i] < 0.3:
			hatch += _share[i]
	var hatched := hatch > 0.02 or _mean_of(_busy, _bg) > 0.15
	for i in range(1, _n):
		if _pocket[i]:
			if _busy[i] >= 0.45:
				_give(i, ROCK, 0.7)
			else:
				_give(i, INTERIOR, 0.65 if hatched else 0.5)


## Nearly nothing but surroundings.
func _judge_bare(green: bool) -> void:
	for i in range(1, _n):
		conf[i] = minf(conf[i], 0.6)
	bg_conf = minf(bg_conf, 0.6)
	if green:
		_done("unsure", "only surroundings found")
		return
	var sum := 0.0
	for i in range(1, _n):
		if _pocket[i] and _share[i] >= 0.02:
			sum += _share[i]
	if sum < 0.08:
		_done("none", "only surroundings found")
		return
	for i in range(1, _n):
		if _pocket[i] and _share[i] >= 0.02:
			_give(i, INTERIOR, 0.5)
			is_bg[i] = 0
	_done("unsure", "areas look like their surroundings")


## Everything that is not surroundings, in connected groups.
func _judge_islands(green: bool) -> void:
	var grp := _groups(_isl, func(r: PackedInt32Array) -> bool: return r[0] >= 4)
	var groups := {}
	for i in range(1, _n):
		if grp[i] != 0:
			var list: Array = groups.get_or_add(grp[i], [])
			list.append(i)
	for list: Array in groups.values():
		var size := 0.0
		if bg_kind == ROCK:
			for i: int in list:
				size += _share[i]
			for i: int in list:
				if size < 0.004:        # a speck in the surroundings
					_give(i, ROCK, 0.5)
					is_bg[i] = 1
				else:
					_give(i, INTERIOR, 0.8 if size >= 0.02 else 0.5)
			continue
		var members := PackedByteArray()
		members.resize(_n)
		for i: int in list:
			if green and _is_green(i):
				_give(i, OUTSIDE, 0.75)
				is_bg[i] = 1        # a different green is the same meadow or forest
			else:
				members[i] = 1
				size += _share[i]
		var k := OUTSIDE
		var c := 0.6
		if size >= 0.006 and _straight(members) >= 0.7:
			k = INTERIOR if size >= 0.06 else COVERED
			c = 0.75 if size >= 0.06 else 0.5
		for i: int in list:
			if members[i]:
				_give(i, k, c)


## Rock around: a large area at the picture border that is not rock may be open ground.
func _judge_open_ground() -> void:
	var open := PackedByteArray()
	open.resize(_n)
	for i in range(1, _n):
		if _isl[i] and _rim[i] >= 0.05:
			open[i] = 1
	for i in range(1, _n):
		if not open[i]:
			continue
		_give(i, OUTSIDE, 0.5)
		for j in range(1, _n):
			if _isl[j] and (_rim[j] > 0.0 or _seg.near[i].has(j)) and _colour_gap(i, j) < 24.0:
				_give(j, OUTSIDE, 0.5)
	for i in range(1, _n):
		if not _isl[i] or open[i] or kind[i] == OUTSIDE:
			continue
		var total := maxf(_around[i], 1.0)
		var rocky := 0.0
		var airy := 0.0
		for j: int in _seg.near[i]:
			var common: int = _seg.near[i][j][0]
			if _bg[j] or _pocket[j]:
				rocky += common
			if kind[j] == OUTSIDE:
				airy += common
		if airy / total > 0.2:
			conf[i] = 0.5
		if _depth[i] < 0.03 * _long and rocky / total > 0.35:
			conf[i] = 0.5
		elif _bdist[i] < 45.0:
			conf[i] = minf(conf[i], 0.6)


## Furniture: small areas lying in one other area take over its kind.
func _judge_objects(line: bool) -> void:
	if line:
		return
	var order := []
	for i in range(1, _n):
		if _share[i] < 0.012 and _rim[i] <= 0.02 and not _pocket[i]:
			order.append([_share[i], i])
	order.sort()
	for q: Array in order:
		var i: int = q[1]
		if kind[i] == COVERED or _seg.near[i].is_empty():
			continue
		var host := 0
		var room := 0
		for j: int in _seg.near[i]:
			var common: int = _seg.near[i][j][0]
			if common > _touch(i, host):
				host = j
			if kind[j] == INTERIOR and common > _touch(i, room):
				room = j
		if bg_kind == ROCK and (_bg[host] or _pocket[host]):
			if room != 0 and _touch(i, room) >= 0.15 * _around[i] and conf[i] < SURE:
				_give(i, INTERIOR, 0.6)
				is_bg[i] = 0
		elif _touch(i, host) >= 0.6 * _around[i] and _share[host] > _share[i]:
			_give(i, kind[host], conf[host])
			is_bg[i] = is_bg[host]


func _touch(i: int, j: int) -> int:
	return _seg.near[i][j][0] if _seg.near[i].has(j) else 0
