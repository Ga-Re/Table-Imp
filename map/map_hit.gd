class_name MapHit
extends RefCounted
## Pure geometry for box (marquee) selection in AutoCAD style. No nodes, headless-safe.
##   window   — the shape lies COMPLETELY inside the rectangle (borders count as inside)
##   crossing — the shape touches the rectangle or lies inside it
## A shape is (type, points, pad):
##   CIRCLE    points = [center], pad = radius (tokens, light / sound / note icons)
##   POLYLINE  open line through the points, pad = half stroke width (walls, paths, freehand)
##   RING      closed line, the inside is empty (closed walls, unfilled drawn rects / polygons)
##   POLYGON   filled area (regions, rooms, rotated object / image / label frames), pad = stroke
##   BOX       axis-aligned filled rectangle, points = [position, end]
## For an axis-aligned selection rectangle "completely inside" is exactly "the bounding box is
## inside", so window tests only need bounds(); crossing tests use the real geometry.

const CIRCLE := 0
const POLYLINE := 1
const RING := 2
const POLYGON := 3
const BOX := 4


## Map-space bounding box of a shape (pad included).
static func bounds(type: int, pts: PackedVector2Array, pad: float = 0.0) -> Rect2:
	if pts.is_empty():
		return Rect2()
	if type == CIRCLE:
		return Rect2(pts[0] - Vector2(pad, pad), Vector2(pad, pad) * 2.0)
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = lo.min(p)
		hi = hi.max(p)
	return Rect2(lo, hi - lo).grow(pad)


## Window test: the shape is completely inside `r`.
static func inside(type: int, pts: PackedVector2Array, pad: float, r: Rect2) -> bool:
	return not pts.is_empty() and encloses(r, bounds(type, pts, pad))


## Crossing test: the shape touches or lies inside `r`.
static func touches(type: int, pts: PackedVector2Array, pad: float, r: Rect2) -> bool:
	if pts.is_empty():
		return false
	var b := bounds(type, pts, pad)
	if not overlaps(r, b):
		return false
	if encloses(r, b):
		return true
	match type:
		CIRCLE:
			return circle_touches_rect(pts[0], pad, r)
		POLYLINE, RING:
			# a thick line is the band of points within `pad` of its centre line (round ends, like
			# MapView.pick); r.grow(pad) would over-select near ends and corners
			if pad <= 0.0:
				return polyline_touches_rect(pts, type == RING, r)
			return polyline_near_rect(pts, type == RING, r, pad)
		POLYGON:
			if polygon_touches_rect(pts, r):
				return true
			return pad > 0.0 and polyline_near_rect(pts, true, r, pad)
		BOX:
			return true      # bounds overlap = the filled box overlaps
	return false


## r contains b (borders inclusive).
static func encloses(r: Rect2, b: Rect2) -> bool:
	return b.position.x >= r.position.x and b.position.y >= r.position.y and b.end.x <= r.end.x and b.end.y <= r.end.y


## r and b share at least one point (borders inclusive).
static func overlaps(r: Rect2, b: Rect2) -> bool:
	return b.position.x <= r.end.x and b.end.x >= r.position.x and b.position.y <= r.end.y and b.end.y >= r.position.y


static func point_in_rect(p: Vector2, r: Rect2) -> bool:
	return p.x >= r.position.x and p.x <= r.end.x and p.y >= r.position.y and p.y <= r.end.y


## Segment a–b touches the rectangle (Liang–Barsky clipping, borders inclusive).
static func seg_touches_rect(a: Vector2, b: Vector2, r: Rect2) -> bool:
	if point_in_rect(a, r) or point_in_rect(b, r):
		return true
	# quick reject: both ends on the same outer side
	if (a.x < r.position.x and b.x < r.position.x) or (a.x > r.end.x and b.x > r.end.x) \
			or (a.y < r.position.y and b.y < r.position.y) or (a.y > r.end.y and b.y > r.end.y):
		return false
	var d := b - a
	var t := Vector2(0.0, 1.0)       # (t0, t1)
	t = _clip(-d.x, a.x - r.position.x, t)
	t = _clip(d.x, r.end.x - a.x, t)
	t = _clip(-d.y, a.y - r.position.y, t)
	t = _clip(d.y, r.end.y - a.y, t)
	return t.x <= t.y


# One Liang–Barsky boundary; an empty interval comes back as (1, 0).
static func _clip(p: float, q: float, t: Vector2) -> Vector2:
	if t.x > t.y:
		return t
	if absf(p) < 1e-9:
		return t if q >= 0.0 else Vector2(1.0, 0.0)
	var s := q / p
	if p < 0.0:
		return Vector2(maxf(t.x, s), t.y) if s <= t.y else Vector2(1.0, 0.0)
	return Vector2(t.x, minf(t.y, s)) if s >= t.x else Vector2(1.0, 0.0)


static func polyline_touches_rect(pts: PackedVector2Array, closed: bool, r: Rect2) -> bool:
	var n := pts.size()
	if n == 1:
		return point_in_rect(pts[0], r)
	for i in n - 1:
		if seg_touches_rect(pts[i], pts[i + 1], r):
			return true
	return closed and n > 2 and seg_touches_rect(pts[n - 1], pts[0], r)


## A filled polygon touches the rectangle: an edge crosses / lies in it, or the rectangle lies
## completely inside the polygon (then no edge touches it and any rectangle point is inside).
static func polygon_touches_rect(poly: PackedVector2Array, r: Rect2) -> bool:
	if poly.size() < 3:
		return polyline_touches_rect(poly, false, r)
	if polyline_touches_rect(poly, true, r):
		return true
	return Geometry2D.is_point_in_polygon(r.get_center(), poly)


## Squared distance from point p to the rectangle (0 inside / on the border).
static func point_rect_dist_sq(p: Vector2, r: Rect2) -> float:
	var q := Vector2(clampf(p.x, r.position.x, r.end.x), clampf(p.y, r.position.y, r.end.y))
	return q.distance_squared_to(p)


## Squared distance between segment a–b and the rectangle (0 if they touch). For disjoint convex
## shapes the minimum lies between a vertex of one and the other shape: the segment ends against
## the rectangle, or a rectangle corner against the segment.
static func seg_rect_dist_sq(a: Vector2, b: Vector2, r: Rect2) -> float:
	if seg_touches_rect(a, b, r):
		return 0.0
	var d := minf(point_rect_dist_sq(a, r), point_rect_dist_sq(b, r))
	for c: Vector2 in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
		d = minf(d, Geometry2D.get_closest_point_to_segment(c, a, b).distance_squared_to(c))
	return d


## The band of half-width `pad` around a polyline (round ends) touches the rectangle.
static func polyline_near_rect(pts: PackedVector2Array, closed: bool, r: Rect2, pad: float) -> bool:
	var n := pts.size()
	if n == 0:
		return false
	var pad2 := pad * pad
	if n == 1:
		return point_rect_dist_sq(pts[0], r) <= pad2
	var rg := r.grow(pad)
	var last := n if closed and n > 2 else n - 1
	for i in last:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		# cheap reject: the segment's box grown by pad misses the rectangle
		if (a.x < rg.position.x and b.x < rg.position.x) or (a.x > rg.end.x and b.x > rg.end.x) \
				or (a.y < rg.position.y and b.y < rg.position.y) or (a.y > rg.end.y and b.y > rg.end.y):
			continue
		if seg_rect_dist_sq(a, b, r) <= pad2:
			return true
	return false


static func circle_touches_rect(c: Vector2, radius: float, r: Rect2) -> bool:
	var q := Vector2(clampf(c.x, r.position.x, r.end.x), clampf(c.y, r.position.y, r.end.y))
	return q.distance_squared_to(c) <= radius * radius
