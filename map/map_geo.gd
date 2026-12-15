class_name MapGeo
extends RefCounted
## Pure geometry for the map engine: wall -> segment conversion, visibility polygons, grid
## snapping, cell math, measurement. No nodes, no state — safe to use from tools and tests.
##
## Conventions
##   * all positions are map-space px, y down.
##   * a wall "blocks" a channel ("sight" | "light" | "sound" | "move") if its level is not
##     SENSE_NONE and it is not an open door.
##   * one-way walls: for a segment a -> b, DIR_LEFT blocks only viewers standing on the left-hand
##     side when looking from a to b (screen: a left, b right => viewer above), DIR_RIGHT the opposite.

const SQRT3 := 1.7320508075688772
const HEX_H := 0.8660254037844386      # row distance of a hex grid in cells (sqrt(3)/2)
const HEX_R := 0.5773502691896258      # circumradius of a hex in cells (1/sqrt(3))
const RAY_EPS := 0.00012

# ================================================================ walls

static func wall_blocks(wall: Dictionary, channel: String) -> bool:
	if int(wall.get("door", 0)) != Model.DOOR_NONE and int(wall.get("door_state", 0)) == Model.DOOR_OPEN:
		return false
	return int(wall.get(channel, Model.SENSE_NORMAL)) != Model.SENSE_NONE


## Flatten wall polylines into blocking segments for one channel.
## Returns [{a: Vector2, b: Vector2, level: int, dir: int, threshold: float (px), wall: String, index: int}]
static func wall_segments(walls: Array, channel: String, grid_px: float = 100.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for w in walls:
		if not (w is Dictionary) or not wall_blocks(w, channel):
			continue
		var pts := Store.points(w.get("points", []))
		var n := pts.size()
		if n < 2:
			continue
		var level := int(w.get(channel, Model.SENSE_NORMAL))
		var dir := int(w.get("dir", Model.DIR_BOTH))
		var thr := float(w.get("threshold", 0.0)) * grid_px
		var count := n if (bool(w.get("closed", false)) and n > 2) else n - 1
		for i in count:
			var a := pts[i]
			var b := pts[(i + 1) % n]
			if a.distance_squared_to(b) < 0.0001:
				continue
			out.append({"a": a, "b": b, "level": level, "dir": dir, "threshold": thr, "wall": str(w.get("id", "")), "index": i})
	return out


## Does this segment block a viewer/emitter standing at `origin` (one-way + proximity/distance rules)?
static func segment_blocks_from(seg: Dictionary, origin: Vector2) -> bool:
	var a: Vector2 = seg["a"]
	var b: Vector2 = seg["b"]
	var dir: int = seg["dir"]
	if dir != Model.DIR_BOTH:
		var side := (b - a).cross(origin - a)
		if dir == Model.DIR_LEFT and side >= 0.0:
			return false
		if dir == Model.DIR_RIGHT and side <= 0.0:
			return false
	var level: int = seg["level"]
	if level == Model.SENSE_PROXIMITY or level == Model.SENSE_DISTANCE:
		var d := Geometry2D.get_closest_point_to_segment(origin, a, b).distance_to(origin)
		var thr: float = seg["threshold"]
		return d > thr if level == Model.SENSE_PROXIMITY else d < thr
	return true


## Number of blocking segments crossed by the straight line from `from` to `to`
## (LIMITED segments count half: two of them make one full block).
static func count_crossings(from: Vector2, to: Vector2, segments: Array) -> float:
	var n := 0.0
	var minx := minf(from.x, to.x)
	var maxx := maxf(from.x, to.x)
	var miny := minf(from.y, to.y)
	var maxy := maxf(from.y, to.y)
	for s in segments:
		var a: Vector2 = s["a"]
		var b: Vector2 = s["b"]
		if maxf(a.x, b.x) < minx or minf(a.x, b.x) > maxx or maxf(a.y, b.y) < miny or minf(a.y, b.y) > maxy:
			continue
		if Geometry2D.segment_intersects_segment(from, to, a, b) == null:
			continue
		if not segment_blocks_from(s, from):
			continue
		n += 0.5 if int(s["level"]) == Model.SENSE_LIMITED else 1.0
	return n


## True if nothing blocks the straight line between two points.
static func has_line_of_sight(from: Vector2, to: Vector2, segments: Array) -> bool:
	return count_crossings(from, to, segments) < 1.0

# ================================================================ visibility polygon

## Visibility polygon seen from `origin` against blocking `segments` (from wall_segments()).
## radius > 0 limits the result to a circle; radius <= 0 means unlimited inside `bounds`
## (the map rect). LIMITED segments block at the second crossing. Angular sweep with
## range pre-culling and angular bucketing — call on change, not per frame.
static func visibility_polygon(origin: Vector2, segments: Array, radius: float = 0.0, bounds: Rect2 = Rect2()) -> PackedVector2Array:
	var box: Rect2
	if radius > 0.0:
		box = Rect2(origin - Vector2(radius, radius) * 1.03, Vector2(radius, radius) * 2.06)
	elif bounds.has_area():
		box = bounds.expand(origin).grow(32.0)
	else:
		box = Rect2(origin - Vector2(20000, 20000), Vector2(40000, 40000))
	var bx0 := box.position.x
	var by0 := box.position.y
	var bx1 := box.end.x
	var by1 := box.end.y
	var box_poly := PackedVector2Array([Vector2(bx0, by0), Vector2(bx1, by0), Vector2(bx1, by1), Vector2(bx0, by1)])

	# segment arrays relative to the origin
	var sax := PackedFloat64Array()
	var say := PackedFloat64Array()
	var sdx := PackedFloat64Array()
	var sdy := PackedFloat64Array()
	var slim := PackedByteArray()
	for s in segments:
		var a: Vector2 = s["a"]
		var b: Vector2 = s["b"]
		if maxf(a.x, b.x) < bx0 or minf(a.x, b.x) > bx1 or maxf(a.y, b.y) < by0 or minf(a.y, b.y) > by1:
			continue
		if not segment_blocks_from(s, origin):
			continue
		if not (box.has_point(a) and box.has_point(b)):
			var parts := Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([a, b]), box_poly)
			if parts.is_empty() or parts[0].size() < 2:
				continue
			a = parts[0][0]
			b = parts[0][parts[0].size() - 1]
		sax.append(a.x - origin.x)
		say.append(a.y - origin.y)
		sdx.append(b.x - a.x)
		sdy.append(b.y - a.y)
		slim.append(1 if int(s["level"]) == Model.SENSE_LIMITED else 0)
	for i in 4:
		var a2 := box_poly[i]
		var b2 := box_poly[(i + 1) % 4]
		sax.append(a2.x - origin.x)
		say.append(a2.y - origin.y)
		sdx.append(b2.x - a2.x)
		sdy.append(b2.y - a2.y)
		slim.append(0)
	var n := sax.size()

	# unique endpoint angles (two rays per endpoint, slightly left and right of it)
	var seen := {}
	var angles := PackedFloat64Array()
	for i in n:
		for e in 2:
			var px := sax[i] + (sdx[i] if e == 1 else 0.0)
			var py := say[i] + (sdy[i] if e == 1 else 0.0)
			var key := Vector2i(roundi(px * 8.0), roundi(py * 8.0))
			if seen.has(key):
				continue
			seen[key] = true
			var ang := atan2(py, px)
			angles.append(ang - RAY_EPS)
			angles.append(ang + RAY_EPS)
	angles.sort()

	# angular buckets: each ray only tests the segments overlapping its sector, nearest first
	# (segments sorted by their distance to the origin: a ray stops as soon as the next segment
	# cannot be closer than the hit found so far — review-perf P2)
	var dmin := PackedFloat64Array()
	dmin.resize(n)
	var order: Array[Vector2] = []
	order.resize(n)
	for i in n:
		var ax := sax[i]
		var ay := say[i]
		var l2s := sdx[i] * sdx[i] + sdy[i] * sdy[i]
		var tt := 0.0 if l2s < 1e-12 else clampf(-(ax * sdx[i] + ay * sdy[i]) / l2s, 0.0, 1.0)
		var cx := ax + sdx[i] * tt
		var cy := ay + sdy[i] * tt
		dmin[i] = sqrt(cx * cx + cy * cy)
		order[i] = Vector2(dmin[i], i)
	order.sort()
	var k := clampi(n, 8, 1024)
	var sectors: Array[PackedInt32Array] = []
	sectors.resize(k)
	var kf := float(k) / TAU
	for oi in n:
		var i := int(order[oi].y)
		var a0 := atan2(say[i], sax[i])
		var a1 := atan2(say[i] + sdy[i], sax[i] + sdx[i])
		var d := wrapf(a1 - a0, -PI, PI)
		var start := a0 if d >= 0.0 else a1
		var first := int(floor((start + PI) * kf)) - 1
		var cnt := mini(int(ceil(absf(d) * kf)) + 3, k)
		for j in cnt:
			sectors[posmod(first + j, k)].append(i)

	var out := PackedVector2Array()
	var out_seg := PackedInt32Array()      # segment each output point lies on
	var last := Vector2(INF, INF)
	for ang in angles:
		var dx := cos(ang)
		var dy := sin(ang)
		var best := INF
		var best_i := -1
		var l1 := INF
		var l2 := INF
		var l1_i := -1
		var l2_i := -1
		var sector: PackedInt32Array = sectors[posmod(int(floor((wrapf(ang, -PI, PI) + PI) * kf)), k)]
		for i in sector:
			if dmin[i] >= best or dmin[i] >= l2:
				break
			var ex := sdx[i]
			var ey := sdy[i]
			var den := dx * ey - dy * ex
			if den > -1e-12 and den < 1e-12:
				continue
			var qx := sax[i]
			var qy := say[i]
			var t := (qx * ey - qy * ex) / den
			if t <= 1e-7 or t >= best:
				continue
			var u := (qx * dy - qy * dx) / den
			if u < -1e-9 or u > 1.000000001:
				continue
			if slim[i] == 1:
				if t < l1:
					l2 = l1
					l2_i = l1_i
					l1 = t
					l1_i = i
				elif t < l2:
					l2 = t
					l2_i = i
			else:
				best = t
				best_i = i
		if l2 < best:
			best = l2
			best_i = l2_i
		if best == INF:
			continue
		var p := Vector2(origin.x + dx * best, origin.y + dy * best)
		if p.distance_squared_to(last) > 0.0004:
			# consecutive hits on the same segment are collinear: keep only the first and the
			# last one (cuts the vertex count of wall-heavy maps several times; review-perf P2)
			var m := out.size()
			var merge := m >= 2 and out_seg[m - 1] == best_i and out_seg[m - 2] == best_i
			if not merge and m >= 2:
				# also collinear runs over several segments of one straight wall
				# (dropping the middle point moves the outline by its distance to the chord: < 0.05 px)
				var u := out[m - 1] - out[m - 2]
				var chord := p - out[m - 2]
				var cl := chord.length()
				merge = cl > 0.001 and u.dot(p - out[m - 1]) > 0.0 and absf(chord.cross(u)) / cl < 0.05
			if merge:
				out[m - 1] = p
			else:
				out.append(p)
				out_seg.append(best_i)
			last = p
	if out.size() > 1 and out[0].distance_squared_to(out[out.size() - 1]) <= 0.0004:
		out.remove_at(out.size() - 1)
	if out.size() < 3:
		return PackedVector2Array()
	if radius > 0.0:
		return clip_to_circle(out, origin, radius)
	return out


## Polygon ∩ circle; returns the piece that contains `center` (or the largest one).
static func clip_to_circle(poly: PackedVector2Array, center: Vector2, radius: float, steps: int = 48) -> PackedVector2Array:
	var res := Geometry2D.intersect_polygons(poly, circle_polygon(center, radius, steps))
	return pick_polygon(res, center, poly)


## From a boolean-op result choose the outer polygon containing `p` (else the largest); `fallback` if empty.
static func pick_polygon(polys: Array, p: Vector2, fallback: PackedVector2Array = PackedVector2Array()) -> PackedVector2Array:
	var best := fallback
	var best_area := -1.0
	for q in polys:
		var pq: PackedVector2Array = q
		if pq.size() < 3 or Geometry2D.is_polygon_clockwise(pq):
			continue
		if Geometry2D.is_point_in_polygon(p, pq):
			return pq
		var ar := absf(polygon_area(pq))
		if ar > best_area:
			best_area = ar
			best = pq
	return best


## Intersection pieces of two polygons without holes (outer boundaries only).
static func intersect(a: PackedVector2Array, b: PackedVector2Array) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if a.size() < 3 or b.size() < 3:
		return out
	for q in Geometry2D.intersect_polygons(a, b):
		var pq: PackedVector2Array = q
		if pq.size() >= 3 and not Geometry2D.is_polygon_clockwise(pq):
			out.append(pq)
	return out


static func polygon_area(poly: PackedVector2Array) -> float:
	var s := 0.0
	var n := poly.size()
	for i in n:
		s += poly[i].cross(poly[(i + 1) % n])
	return s * 0.5


static func polygon_bounds(poly: PackedVector2Array) -> Rect2:
	if poly.is_empty():
		return Rect2()
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


static func polygon_centroid(poly: PackedVector2Array) -> Vector2:
	if poly.is_empty():
		return Vector2.ZERO
	var c := Vector2.ZERO
	for p in poly:
		c += p
	return c / float(poly.size())


static func point_in_polygons(p: Vector2, polys: Array) -> bool:
	for q in polys:
		if Geometry2D.is_point_in_polygon(p, q):
			return true
	return false

# ================================================================ shapes

static func circle_polygon(center: Vector2, radius: float, steps: int = 48) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(steps)
	for i in steps:
		var a := TAU * float(i) / float(steps)
		out[i] = center + Vector2(cos(a), sin(a)) * radius
	return out


static func ellipse_polygon(rect: Rect2, steps: int = 48) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(steps)
	var c := rect.get_center()
	var r := rect.size * 0.5
	for i in steps:
		var a := TAU * float(i) / float(steps)
		out[i] = c + Vector2(cos(a) * r.x, sin(a) * r.y)
	return out


static func rect_polygon(rect: Rect2) -> PackedVector2Array:
	var r := rect.abs()
	return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])


## Stadium shape around the segment a-b (brush stroke).
static func capsule_polygon(a: Vector2, b: Vector2, radius: float, steps: int = 12) -> PackedVector2Array:
	if a.distance_squared_to(b) < 0.01:
		return circle_polygon(a, radius, steps * 2)
	var out := PackedVector2Array()
	var base := (b - a).angle()
	for i in steps + 1:
		var ang := base + PI * 0.5 + PI * float(i) / float(steps)
		out.append(a + Vector2(cos(ang), sin(ang)) * radius)
	for i in steps + 1:
		var ang2 := base - PI * 0.5 + PI * float(i) / float(steps)
		out.append(b + Vector2(cos(ang2), sin(ang2)) * radius)
	return out


## Cone / sector polygon (apex at `center`), angles in degrees, 0 = +X, clockwise.
static func sector_polygon(center: Vector2, radius: float, rotation_deg: float, angle_deg: float, steps: int = 32) -> PackedVector2Array:
	if angle_deg >= 359.9:
		return circle_polygon(center, radius, steps)
	var out := PackedVector2Array([center])
	var a0 := deg_to_rad(rotation_deg - angle_deg * 0.5)
	var span := deg_to_rad(angle_deg)
	var n := maxi(2, int(ceil(steps * angle_deg / 360.0)))
	for i in n + 1:
		var a := a0 + span * float(i) / float(n)
		out.append(center + Vector2(cos(a), sin(a)) * radius)
	return out


static func dist_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	return Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p)


## Distance from p to a polyline; `closed` adds the closing edge.
static func dist_to_polyline(p: Vector2, pts: PackedVector2Array, closed: bool = false) -> float:
	var n := pts.size()
	if n == 0:
		return INF
	if n == 1:
		return p.distance_to(pts[0])
	var best := INF
	var count := n if closed else n - 1
	for i in count:
		best = minf(best, dist_to_segment(p, pts[i], pts[(i + 1) % n]))
	return best

# ================================================================ grid cells

static func grid_px(grid: Dictionary) -> float:
	return maxf(1.0, float(grid.get("px", 100.0)))


static func grid_type(grid: Dictionary) -> String:
	return str(grid.get("type", "square"))


## Cell coordinates of a map position (square: col,row; hex: offset coordinates; wave 11 iso: the diamond's lattice
## coordinates (floor a, floor b), see iso_ab()).
## iso-fix: a point ON a grid line (a vertex / an edge — where even-sized tokens snap) belongs to the cell after it, as
## an exact value always did; float noise of a snapped position (±1e-5 cells) no longer flips it to the cell before
## (that broke the row parity of iso arrow steps and made vertex-to-vertex measures ±1 cell off).
static func cell_of(pos: Vector2, grid: Dictionary) -> Vector2i:
	var px := grid_px(grid)
	var p := (pos - Store.v2(grid.get("offset", [0, 0]))) / px
	match grid_type(grid):
		"hex_h":
			return _hex_cell(p)
		"hex_v":
			var c := _hex_cell(Vector2(p.y, p.x))
			return Vector2i(c.y, c.x)
		"iso":
			var ab := _iso_ab_cells(p)
			return Vector2i(_line_floor(ab.x), _line_floor(ab.y))
		_:
			return Vector2i(_line_floor(p.x), _line_floor(p.y))


## Tolerance (in cells) within which a coordinate counts as lying ON a grid line (cell_of).
const LINE_EPS := 0.0005


## floor() that treats a value within LINE_EPS of an integer as that integer.
static func _line_floor(v: float) -> int:
	var r := roundf(v)
	if absf(v - r) < LINE_EPS:
		return int(r)
	return int(floor(v))


## Center of a cell in map px.
static func cell_center(cell: Vector2i, grid: Dictionary) -> Vector2:
	var px := grid_px(grid)
	var off := Store.v2(grid.get("offset", [0, 0]))
	match grid_type(grid):
		"hex_h":
			return off + _hex_center(cell) * px
		"hex_v":
			var c := _hex_center(Vector2i(cell.y, cell.x))
			return off + Vector2(c.y, c.x) * px
		"iso":
			return off + _iso_from_ab_cells(Vector2(cell) + Vector2(0.5, 0.5)) * px
		_:
			return off + (Vector2(cell) + Vector2(0.5, 0.5)) * px

# ---------------------------------------------------------------- wave 11 (fitcore): iso lattice + lattice helpers
#
# ISO grid ("iso"): a 2:1 diamond lattice. Cell px w = the diamond's WIDTH, its height is ISO_H · w. Grid lines are the
# two families a = x/w + y/h and b = y/h − x/w (h = ISO_H · w, x / y relative to grid.offset) at integer values; their
# crossings (a, b integer) are the lattice NODES (diamond vertices; grid.offset is one of them). Diamond (i, j) =
# a ∈ [i, i+1), b ∈ [j, j+1); its top vertex is node (i, j), its centre (a, b) = (i + ½, j + ½). A picture's own iso
# ratio (true isometric ≈ 0.577, 2:1, …) is absorbed by a per-axis Y scale (MapFit / Refine), so the map lattice stays 2:1.

## Diamond height / width of the iso grid.
const ISO_H := 0.5


# (a, b) of a point given in CELL units relative to the offset
static func _iso_ab_cells(p: Vector2) -> Vector2:
	return Vector2(p.x + p.y / ISO_H, p.y / ISO_H - p.x)


# inverse of _iso_ab_cells: cell units relative to the offset
static func _iso_from_ab_cells(ab: Vector2) -> Vector2:
	return Vector2((ab.x - ab.y) * 0.5, (ab.x + ab.y) * 0.5 * ISO_H)


## Iso lattice coordinates (a, b) of a map point (see the ISO note above).
static func iso_ab(pos: Vector2, grid: Dictionary) -> Vector2:
	return _iso_ab_cells((pos - Store.v2(grid.get("offset", [0, 0]))) / grid_px(grid))


## Map point of iso lattice coordinates (a, b).
static func iso_from_ab(ab: Vector2, grid: Dictionary) -> Vector2:
	return Store.v2(grid.get("offset", [0, 0])) + _iso_from_ab_cells(ab) * grid_px(grid)


# ---------------------------------------------------------------- wave 11 (KEY iso): the GROUND plane
#
# An iso map shows a square floor in projection. GROUND space is that floor unprojected: the iso lattice becomes a
# square grid of grid.px px per cell with node (0, 0) at grid.offset (a = ground x, b = ground y, see iso_ab). The iso
# METRIC is the square metric on the ground: one cell = one diamond (its edge is one cell side, its width = grid.px is
# the cell SIZE — what the cell size field, the TV 1:1 calibration and token art use), rulers count diamond steps along
# the lattice with the same rules as squares (5e Chebyshev, 5-10-5, Manhattan), "Straight line" is the ground distance,
# and areas (templates, "reveal here") are ground circles / cones / squares, i.e. 2:1 ellipses … on the screen. For every
# other grid type ground space IS map space (all helpers are the identity), so square / hex maths never change.

## Map px → ground px (identity for square / hex / none).
static func to_ground(pos: Vector2, grid: Dictionary) -> Vector2:
	if grid_type(grid) != "iso":
		return pos
	return Store.v2(grid.get("offset", [0, 0])) + iso_ab(pos, grid) * grid_px(grid)


## Ground px → map px (identity for square / hex / none).
static func from_ground(g: Vector2, grid: Dictionary) -> Vector2:
	if grid_type(grid) != "iso":
		return g
	var off := Store.v2(grid.get("offset", [0, 0]))
	return iso_from_ab((g - off) / grid_px(grid), grid)


## Ground distance of two map points in map px of the cell size (= screen distance except on iso).
static func ground_dist(a: Vector2, b: Vector2, grid: Dictionary) -> float:
	return to_ground(a, grid).distance_to(to_ground(b, grid))


## The square grid of the ground plane of `grid` (same px / offset / snap; only meaningful for iso).
static func _ground_grid(grid: Dictionary) -> Dictionary:
	var g := grid.duplicate()
	g["type"] = "square"
	return g


## A ground polygon (ground px) projected back onto the map.
static func from_ground_poly(poly: PackedVector2Array, grid: Dictionary) -> PackedVector2Array:
	if grid_type(grid) != "iso":
		return poly
	var out := PackedVector2Array()
	for p in poly:
		out.append(from_ground(p, grid))
	return out


## Map polygon of a ground circle around the map point `center` with a radius of `radius_px` ground px (a circle on
## square / hex grids, an axis-aligned 2:1-flattened ellipse on iso).
static func ground_circle(center: Vector2, radius_px: float, grid: Dictionary, steps: int = 48) -> PackedVector2Array:
	if grid_type(grid) != "iso":
		return circle_polygon(center, radius_px, steps)
	return from_ground_poly(circle_polygon(to_ground(center, grid), radius_px, steps), grid)


## iso-fix: the LINEAR part of from_ground (ground px → map px) as a Transform2D without origin: identity off iso; on
## iso the a-axis → (½, ¼), the b-axis → (−½, ¼) (= scale (√½, √½·½) after a 45° turn). Radii given in cells (vision,
## darkvision, lights, sounds, the fog brush) are ground radii: a circle of r ground px is basis · circle(r), the 2:1
## ellipse with half axes r·√½ and r·√½·½. Light nodes / vision / sound distances use it (MapLight.set_ground,
## MapVision.ground, MapSound.ground).
static func ground_basis(grid: Dictionary) -> Transform2D:
	if grid_type(grid) != "iso":
		return Transform2D.IDENTITY
	return Transform2D(Vector2(0.5, ISO_H * 0.5), Vector2(-0.5, ISO_H * 0.5), Vector2.ZERO)


## The ground direction (radians) of a SCREEN direction `screen_rad` under `basis` (ground_basis): a cone pointing that
## way on the screen points this way on the floor. Identity basis → screen_rad.
static func ground_angle(screen_rad: float, basis: Transform2D) -> float:
	if basis == Transform2D.IDENTITY:
		return screen_rad
	var g := basis.affine_inverse().basis_xform(Vector2.from_angle(screen_rad))
	return g.angle()


## Map polygon of a ground circle of `radius` ground px around `center` under `basis` (ground_basis; a circle for the
## identity). Same shape as ground_circle, but needs only the basis (MapVision / MapLight have no grid).
static func basis_circle(center: Vector2, radius: float, basis: Transform2D, steps: int = 48) -> PackedVector2Array:
	if basis == Transform2D.IDENTITY:
		return circle_polygon(center, radius, steps)
	var out := PackedVector2Array()
	for p in circle_polygon(Vector2.ZERO, radius, steps):
		out.append(center + basis.basis_xform(p))
	return out


## Map polygon of a ground cone (sector) of `radius` ground px: the screen direction `screen_deg` (0 = +x, clockwise)
## and the opening `angle_deg` are taken on the floor (iso: a sector of the 2:1 ellipse). Identity = sector_polygon.
static func basis_sector(center: Vector2, radius: float, screen_deg: float, angle_deg: float, basis: Transform2D, steps: int = 32) -> PackedVector2Array:
	if basis == Transform2D.IDENTITY:
		return sector_polygon(center, radius, screen_deg, angle_deg, steps)
	var gdeg := rad_to_deg(ground_angle(deg_to_rad(screen_deg), basis))
	var out := PackedVector2Array()
	for p in sector_polygon(Vector2.ZERO, radius, gdeg, angle_deg, steps):
		out.append(center + basis.basis_xform(p))
	return out


## The largest map-px reach of a ground radius of 1 under `basis` (iso √½, else 1): bounding radius for culling / LOS.
static func basis_reach(basis: Transform2D) -> float:
	if basis == Transform2D.IDENTITY:
		return 1.0
	return maxf(basis.basis_xform(Vector2(1, 1).normalized()).length(), basis.basis_xform(Vector2(1, -1).normalized()).length())


## The fog brush stroke from a to b with a radius of `radius_px` GROUND px: a capsule (identity off iso), on iso the
## ground capsule projected (a band of 2:1 ellipses).
static func ground_capsule(a: Vector2, b: Vector2, radius_px: float, grid: Dictionary, steps: int = 12) -> PackedVector2Array:
	if grid_type(grid) != "iso":
		return capsule_polygon(a, b, radius_px, steps)
	return from_ground_poly(capsule_polygon(to_ground(a, grid), to_ground(b, grid), radius_px, steps), grid)


## The cells a footprint of `size_cells` covers when its CENTRE is at `pos` (snapped with snap_center): square and iso
## an N × N block (iso: N × N diamonds = one big diamond), sizes < 1 the cell under the centre, hex the hex under it.
static func footprint_cells(pos: Vector2, grid: Dictionary, size_cells: float = 1.0) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var type := grid_type(grid)
	if type == "none":
		return out
	var n := maxi(1, roundi(size_cells))
	if type == "hex_h" or type == "hex_v" or size_cells < 0.99:
		out.append(cell_of(pos, grid))
		return out
	# square / iso: the block's first cell = the cell that contains the point half a cell inside its top-left corner
	var px := grid_px(grid)
	var g := to_ground(pos, grid) - Vector2(n, n) * px * 0.5 + Vector2(0.5, 0.5) * px
	var c0 := cell_of(from_ground(g, grid), grid)
	for dy in n:
		for dx in n:
			out.append(c0 + Vector2i(dx, dy))
	return out


## Outline (map px, not closed) of a footprint of `size_cells` centred at `pos`: square = an N-cell square, iso = an
## N-diamond diamond (its top vertex first), hex / sizes < 1 = the cell under the centre. [] for "none".
static func footprint_polygon(pos: Vector2, grid: Dictionary, size_cells: float = 1.0) -> PackedVector2Array:
	var type := grid_type(grid)
	if type == "none":
		return PackedVector2Array()
	if type == "hex_h" or type == "hex_v" or size_cells < 0.99:
		return cell_polygon(cell_of(pos, grid), grid)
	var h := float(maxi(1, roundi(size_cells))) * grid_px(grid) * 0.5
	var g := to_ground(pos, grid)
	return from_ground_poly(PackedVector2Array([g + Vector2(-h, -h), g + Vector2(h, -h), g + Vector2(h, h), g + Vector2(-h, h)]), grid)


## The lattice NODE nearest `pos` (map px): square = the nearest line crossing, iso = the nearest diamond vertex, hex =
## the nearest hex CENTRE; "none" = pos itself. What alignment snaps onto (crosshair, refine handles).
static func lattice_node(pos: Vector2, grid: Dictionary) -> Vector2:
	var px := grid_px(grid)
	var off := Store.v2(grid.get("offset", [0, 0]))
	match grid_type(grid):
		"none":
			return pos
		"hex_h", "hex_v":
			return cell_center(cell_of(pos, grid), grid)
		"iso":
			# nearest of the integer (a, b) points around pos (the lattice is skewed: check a 4 × 4 block, not one rounding)
			var ab := iso_ab(pos, grid)
			var best := pos
			var best_d := INF
			for da in range(-1, 3):
				for db in range(-1, 3):
					var q := iso_from_ab(Vector2(floorf(ab.x) + da, floorf(ab.y) + db), grid)
					var d := q.distance_squared_to(pos)
					if d < best_d:
						best_d = d
						best = q
			return best
	return off + ((pos - off) / px).round() * px


## Outline of a cell (map px, not closed): square 4 corners, hex 6 corners, iso the diamond's 4 vertices (top, right,
## bottom, left). [] for "none".
static func cell_polygon(cell: Vector2i, grid: Dictionary) -> PackedVector2Array:
	var px := grid_px(grid)
	var out := PackedVector2Array()
	match grid_type(grid):
		"none":
			return out
		"hex_h", "hex_v":
			var c := cell_center(cell, grid)
			var start := PI / 6.0 if grid_type(grid) == "hex_h" else 0.0
			for i in 6:
				var ang := start + i * PI / 3.0
				out.append(c + Vector2(cos(ang), sin(ang)) * px * HEX_R)
			return out
		"iso":
			var a := Vector2(cell)
			for d: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
				out.append(iso_from_ab(a + d, grid))
			return out
	var o := Store.v2(grid.get("offset", [0, 0])) + Vector2(cell) * px
	return PackedVector2Array([o, o + Vector2(px, 0), o + Vector2(px, px), o + Vector2(0, px)])


# pointy-top hex lattice in cell units: odd rows are shifted right by half a cell
static func _hex_center(cell: Vector2i) -> Vector2:
	return Vector2(cell.x + 0.5 + 0.5 * posmod(cell.y, 2), cell.y * HEX_H + HEX_R)


static func _hex_cell(p: Vector2) -> Vector2i:
	var r0 := int(floor((p.y - HEX_R) / HEX_H + 0.5))
	var best := Vector2i(0, r0)
	var best_d := INF
	for r in range(r0 - 1, r0 + 2):
		var c0 := int(floor(p.x - 0.5 * posmod(r, 2)))
		for c in range(c0 - 1, c0 + 2):
			var d := _hex_center(Vector2i(c, r)).distance_squared_to(p)
			if d < best_d:
				best_d = d
				best = Vector2i(c, r)
	return best

## wave 10 (interact, D17): where something at `pos` lands after one arrow-key step `dir` (x / y = -1, 0, 1) — exactly
## one cell. Square grid / no grid: pos + dir × cell px (an item that sits between lines keeps its offset). Hex grids:
## the neighbouring hex — left / right along the row (hex_h) or column (hex_v), up / down to the next row alternating
## between the two neighbours so repeated presses run straight; the offset from the cell centre is kept.
## wave 11 (KEY iso): iso grids step on diamonds the way hex rows do — the diamonds whose centres share a screen row are
## a row: left / right = the next diamond in the row (one diamond width, they touch at a vertex), up / down = an
## EDGE neighbour in the row above / below, alternating between the left and the right one (by row parity) so repeated
## presses run straight up / down; a diagonal dir = the edge neighbour in that direction. Every diamond is reachable,
## every press is one 5e cell (MapGeo.measure); the offset from the diamond centre is kept.
static func step_cell(pos: Vector2, dir: Vector2i, grid: Dictionary) -> Vector2:
	var px := grid_px(grid)
	var type := grid_type(grid)
	if type == "iso":
		return _iso_step(pos, dir, grid)
	if type != "hex_h" and type != "hex_v":
		return pos + Vector2(dir) * px
	var c := cell_of(pos, grid)
	var center := cell_center(c, grid)
	var target := center
	if type == "hex_h":
		if dir.x != 0:
			target += Vector2(dir.x * px, 0.0)
		if dir.y != 0:
			var bias := -0.25 if posmod(c.y, 2) == 0 else 0.25
			target += Vector2(bias * px if dir.x == 0 else 0.0, dir.y * HEX_H * px)
	else:
		if dir.y != 0:
			target += Vector2(0.0, dir.y * px)
		if dir.x != 0:
			var bias2 := -0.25 if posmod(c.x, 2) == 0 else 0.25
			target += Vector2(dir.x * HEX_H * px, bias2 * px if dir.y == 0 else 0.0)
	var n := cell_of(target, grid)
	if n == c:
		return pos
	return pos + (cell_center(n, grid) - center)


static func _iso_step(pos: Vector2, dir: Vector2i, grid: Dictionary) -> Vector2:
	if dir == Vector2i.ZERO:
		return pos
	var c := cell_of(pos, grid)
	var da := 0
	var db := 0
	if dir.x != 0 and dir.y != 0:
		# diagonal: the edge neighbour (down-right a+1, down-left b+1, up-left a-1, up-right b-1)
		if dir.x > 0:
			if dir.y > 0:
				da = 1
			else:
				db = -1
		else:
			if dir.y > 0:
				db = 1
			else:
				da = -1
	elif dir.x != 0:
		da = dir.x
		db = -dir.x
	else:
		# row r = a + b; even rows go to the left neighbour, odd rows to the right one, so presses run straight
		var left := posmod(c.x + c.y, 2) == 0
		if dir.y > 0:
			if left:
				db = 1
			else:
				da = 1
		else:
			if left:
				da = -1
			else:
				db = -1
	var n := c + Vector2i(da, db)
	return pos + (cell_center(n, grid) - cell_center(c, grid))

# ================================================================ snapping

## Snap a point to the grid. mode: "none" | "full" | "half" | "quarter" ("" = grid.snap).
## square: lattice of px / (1|2|4) (full = cell corners; half adds edge mids + centers).
## hex: full = hex centers, half = centers + corners, quarter = centers + corners + edge mids.
static func snap_point(pos: Vector2, grid: Dictionary, mode: String = "") -> Vector2:
	if mode.is_empty():
		mode = str(grid.get("snap", "half"))
	var type := grid_type(grid)
	if mode == "none" or type == "none":
		return pos
	if type == "iso":
		# wave 11 (KEY iso): the square rules on the ground — full = diamond vertices, half = + edge midpoints and
		# centres, quarter = the quarter-diamond lattice
		return from_ground(snap_point(to_ground(pos, grid), _ground_grid(grid), mode), grid)
	var px := grid_px(grid)
	var off := Store.v2(grid.get("offset", [0, 0]))
	if type == "hex_h" or type == "hex_v":
		var center := cell_center(cell_of(pos, grid), grid)
		if mode == "full":
			return center
		var best := center
		var best_d := center.distance_squared_to(pos)
		var rot := 0.0 if type == "hex_h" else PI / 6.0
		for i in 6:
			var a := rot + PI / 6.0 + float(i) * PI / 3.0      # corners
			var corner := center + Vector2(cos(a), sin(a)) * px * HEX_R
			var d := corner.distance_squared_to(pos)
			if d < best_d:
				best_d = d
				best = corner
			if mode == "quarter":
				var am := rot + float(i) * PI / 3.0            # edge midpoints
				var mid := center + Vector2(cos(am), sin(am)) * px * 0.5
				var dm := mid.distance_squared_to(pos)
				if dm < best_d:
					best_d = dm
					best = mid
		return best
	var step := px
	if mode == "half":
		step = px * 0.5
	elif mode == "quarter":
		step = px * 0.25
	return off + ((pos - off) / step).round() * step


## Snap the CENTER of something with a footprint of `size_cells` (tokens, objects):
## odd sizes sit in cell centers, even sizes on cell corners, sizes < 1 in half-cell centers.
## wave 11 (KEY iso): iso footprints follow the same rules on the ground — odd sizes in diamond centres, even sizes on
## diamond vertices, sizes < 1 in the centres of the quarter diamonds; the footprint is the N × N diamond block
## (footprint_cells / footprint_polygon).
static func snap_center(pos: Vector2, grid: Dictionary, size_cells: float = 1.0) -> Vector2:
	var type := grid_type(grid)
	if type == "none":
		return pos
	if type == "iso":
		return from_ground(snap_center(to_ground(pos, grid), _ground_grid(grid), size_cells), grid)
	if type != "square":
		return cell_center(cell_of(pos, grid), grid)
	var px := grid_px(grid)
	var off := Store.v2(grid.get("offset", [0, 0]))
	if size_cells < 0.99:
		var h := px * 0.5
		return off + (((pos - off) / h).floor() + Vector2(0.5, 0.5)) * h
	if int(round(size_cells)) % 2 == 1:
		return off + (((pos - off) / px).floor() + Vector2(0.5, 0.5)) * px
	return off + ((pos - off) / px).round() * px


## Nearest wall vertex within `radius` px; returns `pos` unchanged (and found=false) if none.
## Result: {pos: Vector2, found: bool, wall: String, index: int}
static func snap_to_vertices(pos: Vector2, walls: Array, radius: float, exclude_wall: String = "") -> Dictionary:
	var best := {"pos": pos, "found": false, "wall": "", "index": -1}
	var best_d := radius * radius
	for w in walls:
		if not (w is Dictionary) or str(w.get("id", "")) == exclude_wall:
			continue
		var pts: Array = w.get("points", [])
		for i in pts.size():
			var p := Store.v2(pts[i])
			var d := p.distance_squared_to(pos)
			if d <= best_d:
				best_d = d
				best = {"pos": p, "found": true, "wall": str(w.get("id", "")), "index": i}
	return best

# ================================================================ measurement

## Distance between two points honoring the grid.
## rule (square grids): "chebyshev" (5e default, diagonal = 1 cell) | "alternating" (5-10-5)
##                      | "manhattan" | "euclidean" (free, not cell based)
## hex grids count hex steps; grid type "none" is always euclidean.
## iso (wave 11): the square rules on the GROUND (see to_ground) — diamond steps along the two lattice directions,
## "euclidean" = the ground distance / cell size.
## Returns {cells: float, units: float, unit: String, text: String}
static func measure(a: Vector2, b: Vector2, grid: Dictionary, rule: String = "chebyshev") -> Dictionary:
	return measure_path(PackedVector2Array([a, b]), grid, rule)


## Same for a path with waypoints (alternating diagonals carry over between legs).
static func measure_path(points: PackedVector2Array, grid: Dictionary, rule: String = "chebyshev") -> Dictionary:
	var type := grid_type(grid)
	var px := grid_px(grid)
	var cells := 0.0
	var diagonals := 0
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		if type == "none" or rule == "euclidean":
			cells += ground_dist(a, b, grid) / px   # wave 11 (KEY iso): the ground distance (= a.distance_to(b) off iso)
		elif type == "square" or type == "iso":   # wave 11: iso counts diamond steps (a / b) like squares
			var ca := cell_of(a, grid)
			var cb := cell_of(b, grid)
			var dx := absi(ca.x - cb.x)
			var dy := absi(ca.y - cb.y)
			match rule:
				"manhattan":
					cells += dx + dy
				"alternating":
					cells += maxi(dx, dy)
					diagonals += mini(dx, dy)
				_:
					cells += maxi(dx, dy)
		else:
			cells += hex_distance(cell_of(a, grid), cell_of(b, grid), type)
	if rule == "alternating":
		cells += diagonals / 2
	var upc := float(grid.get("units_per_cell", 5.0))
	var unit := str(grid.get("unit", "ft"))
	var units := cells * upc
	return {"cells": cells, "units": units, "unit": unit, "text": format_distance(units, unit)}


## Translated to the decimal separator of the active language.
const DECIMAL_POINT := "decimal point##number"


static func format_distance(units: float, unit: String) -> String:
	if absf(units - round(units)) < 0.05:
		return ("%d %s" % [int(round(units)), unit]).strip_edges()
	var text := ("%.1f %s" % [units, unit]).strip_edges()
	# decimal separator of the active language ("4.5 m" / "4,5 m"); the unit is user data
	return text.replace(".", ",") if I18n.t(DECIMAL_POINT) == "," else text


## Steps between two hex cells given in offset coordinates (see cell_of).
static func hex_distance(a: Vector2i, b: Vector2i, type: String = "hex_h") -> int:
	var ca := _hex_cube(a, type)
	var cb := _hex_cube(b, type)
	return (absi(ca.x - cb.x) + absi(ca.y - cb.y) + absi(ca.z - cb.z)) / 2


static func _hex_cube(c: Vector2i, type: String) -> Vector3i:
	var q: int
	var r: int
	if type == "hex_v":
		q = c.x
		r = c.y - (c.x - posmod(c.x, 2)) / 2
	else:
		q = c.x - (c.y - posmod(c.y, 2)) / 2
		r = c.y
	return Vector3i(q, r, -q - r)


## px length of `cells` grid cells.
static func cells_to_px(cells: float, grid: Dictionary) -> float:
	return cells * grid_px(grid)

# ================================================================ doors (wave 5)

## Grid-aligned door endpoints for a door drawn from a to b (map px). Returns {a, b, cells}.
## Square grids: the door becomes horizontal, vertical or diagonal (nearest 45° direction), its
## length a whole number of cells (>= 1, `min_cells`) and both endpoints land on grid vertices —
## i.e. the door centre sits on a cell-edge midpoint (odd lengths) or a vertex (even lengths), so
## the door covers exactly the cell edges of the wall it is cut into. `cells` = length in cells.
## Hex grids: endpoints snap to hex corners (one hex edge minimum). Gridless: unchanged.
## wave 11 (KEY iso): why doors are not snapped / aligned on iso grids (English, translate at display).
const WHY_ISO_DOORS := "Doors do not snap to isometric grids – they are placed freely along the wall (door snapping works on square and hex grids)."


## wave 11 (KEY iso): iso grids do NOT snap doors (WHY_ISO_DOORS): unchanged ends, `cells` = the ground length.
static func snap_door(a: Vector2, b: Vector2, grid: Dictionary, min_cells: int = 1) -> Dictionary:
	var type := grid_type(grid)
	var px := grid_px(grid)
	if type == "none" or px <= 0.0:
		return {"a": a, "b": b, "cells": a.distance_to(b) / maxf(px, 1.0)}
	if type == "iso":
		return {"a": a, "b": b, "cells": ground_dist(a, b, grid) / px}
	if type == "hex_h" or type == "hex_v":
		var ha := snap_point(a, grid, "half")
		var hb := snap_point(b, grid, "half")
		if ha.distance_to(hb) < px * HEX_R * 0.5:
			# both ends on the same corner: take the hex edge along the drawn direction
			var dir := (b - a).normalized() if a.distance_to(b) > 0.01 else Vector2.RIGHT
			hb = snap_point(ha + dir * px * HEX_R, grid, "half")
		return {"a": ha, "b": hb, "cells": ha.distance_to(hb) / (px * HEX_R)}
	var off := Store.v2(grid.get("offset", [0, 0]))
	var v := b - a
	if v.length() < 0.001:
		v = Vector2(px, 0)
	# nearest of the 8 directions; diagonals only when the drawn line is clearly diagonal
	var ang := snappedf(v.angle(), PI / 4.0)
	var dir2 := Vector2.from_angle(ang)
	dir2 = Vector2(roundf(dir2.x), roundf(dir2.y))       # (±1|0, ±1|0)
	var step := px * dir2.length()                         # length of one cell along dir2
	var n := maxi(maxi(1, min_cells), int(round(v.length() / step)))
	var center := (a + b) * 0.5
	# snap the start vertex so that start + n * dir2 * px is centred on the drawn centre
	var start := center - dir2 * px * float(n) * 0.5
	start = off + ((start - off) / px).round() * px
	return {"a": start, "b": start + dir2 * px * float(n), "cells": float(n)}


## Parameter t (0..1) of the projection of p onto segment a-b and its distance to the line.
static func project_on_segment(p: Vector2, a: Vector2, b: Vector2) -> Dictionary:
	var d := b - a
	var l2 := d.length_squared()
	if l2 < 1e-9:
		return {"t": 0.0, "dist": p.distance_to(a)}
	var t := (p - a).dot(d) / l2
	return {"t": t, "dist": absf(d.cross(p - a)) / sqrt(l2)}


## Do segments a-b and c-d lie on one line and overlap over more than `min_overlap` px?
## tol = max. distance of c / d from the line a-b.
static func segments_overlap(a: Vector2, b: Vector2, c: Vector2, d: Vector2, tol: float = 1.0, min_overlap: float = 1.0) -> bool:
	var pc := project_on_segment(c, a, b)
	var pd := project_on_segment(d, a, b)
	if float(pc["dist"]) > tol or float(pd["dist"]) > tol:
		return false
	var seg_len := a.distance_to(b)
	var lo := maxf(0.0, minf(float(pc["t"]), float(pd["t"])))
	var hi := minf(1.0, maxf(float(pc["t"]), float(pd["t"])))
	return (hi - lo) * seg_len > min_overlap
