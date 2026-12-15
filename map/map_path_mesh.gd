class_name MapPathMesh
extends RefCounted
## Pure geometry of textured paths (no nodes, headless-safe, unit-tested):
##   smooth()  — cardinal / Catmull-Rom curve through control points
##   build()   — triangle strip along a curve with round joints, repeat UVs, edge / end fading
##   length(), sample(), nearest() — helpers for tools (arc length, point at distance, closest point)

const JOINT_STEP := deg_to_rad(15.0)
const JOINT_MIN := deg_to_rad(18.0)


## Remove consecutive duplicates (and the closing duplicate of a closed line).
static func dedupe(pts: PackedVector2Array, closed: bool = false, eps: float = 0.01) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		if out.is_empty() or out[out.size() - 1].distance_to(p) > eps:
			out.append(p)
	if closed and out.size() > 1 and out[0].distance_to(out[out.size() - 1]) <= eps:
		out.remove_at(out.size() - 1)
	return out


## Curve through all control points. amount 0 = the polyline itself, 1 = full Catmull-Rom tangents.
## Segments are sampled every `max_seg` px (at most 24 samples per segment). For closed = true the
## result is a ring WITHOUT a duplicated end point.
static func smooth(points: PackedVector2Array, closed: bool = false, amount: float = 0.5, max_seg: float = 24.0) -> PackedVector2Array:
	var pts := dedupe(points, closed)
	var n := pts.size()
	amount = clampf(amount, 0.0, 1.0)
	if n < 3 or amount <= 0.001:
		return pts
	# tangents (limited by the shorter neighbouring segment to avoid loops)
	var tans := PackedVector2Array()
	tans.resize(n)
	for i in n:
		var prev := pts[(i - 1 + n) % n] if (closed or i > 0) else pts[i]
		var next := pts[(i + 1) % n] if (closed or i < n - 1) else pts[i]
		var t := (next - prev) * 0.5
		if not closed and (i == 0 or i == n - 1):
			t = next - prev
		var lim := minf(pts[i].distance_to(prev) if prev != pts[i] else INF, pts[i].distance_to(next) if next != pts[i] else INF)
		if t.length() > lim:
			t = t.normalized() * lim
		tans[i] = t * amount
	var out := PackedVector2Array()
	var segs := n if closed else n - 1
	max_seg = maxf(2.0, max_seg)
	for i in segs:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		var ta := tans[i]
		var tb := tans[(i + 1) % n]
		var steps := clampi(int(ceil(a.distance_to(b) / max_seg)), 1, 24)
		# a straight segment between collinear tangents needs no subdivision
		if absf(ta.cross(b - a)) < 0.01 and absf(tb.cross(b - a)) < 0.01:
			steps = 1
		for s in steps:
			var t := float(s) / float(steps)
			var t2 := t * t
			var t3 := t2 * t
			out.append(a * (2.0 * t3 - 3.0 * t2 + 1.0) + ta * (t3 - 2.0 * t2 + t) + b * (-2.0 * t3 + 3.0 * t2) + tb * (t3 - t2))
	if not closed:
		out.append(pts[n - 1])
	return dedupe(out, closed)


## Total length of a polyline.
static func length(curve: PackedVector2Array, closed: bool = false) -> float:
	var l := 0.0
	for i in curve.size() - 1:
		l += curve[i].distance_to(curve[i + 1])
	if closed and curve.size() > 2:
		l += curve[curve.size() - 1].distance_to(curve[0])
	return l


## Point at arc length `dist` (clamped).
static func sample(curve: PackedVector2Array, dist: float, closed: bool = false) -> Vector2:
	var n := curve.size()
	if n == 0:
		return Vector2.ZERO
	var segs := n if (closed and n > 2) else n - 1
	var acc := 0.0
	for i in segs:
		var a := curve[i]
		var b := curve[(i + 1) % n]
		var l := a.distance_to(b)
		if acc + l >= dist and l > 0.0:
			return a.lerp(b, clampf((dist - acc) / l, 0.0, 1.0))
		acc += l
	return curve[0] if (closed and n > 2) else curve[n - 1]


## Closest point on a polyline: {pos, dist, segment (index of the segment start), offset (arc length)}.
static func nearest(curve: PackedVector2Array, p: Vector2, closed: bool = false) -> Dictionary:
	var best := {"pos": Vector2.ZERO, "dist": INF, "segment": -1, "offset": 0.0}
	var n := curve.size()
	if n == 1:
		return {"pos": curve[0], "dist": curve[0].distance_to(p), "segment": 0, "offset": 0.0}
	var segs := n if (closed and n > 2) else n - 1
	var acc := 0.0
	for i in segs:
		var a := curve[i]
		var b := curve[(i + 1) % n]
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d := q.distance_to(p)
		if d < float(best["dist"]):
			best = {"pos": q, "dist": d, "segment": i, "offset": acc + a.distance_to(q)}
		acc += a.distance_to(b)
	return best


# insert a point at arc length `dist` (open polylines)
static func _split_at(curve: PackedVector2Array, dist: float) -> PackedVector2Array:
	if dist <= 0.01:
		return curve
	var acc := 0.0
	for i in curve.size() - 1:
		var l := curve[i].distance_to(curve[i + 1])
		if dist > acc + 0.01 and dist < acc + l - 0.01:
			var out := curve.duplicate()
			out.insert(i + 1, curve[i].lerp(curve[i + 1], (dist - acc) / l))
			return out
		acc += l
	return curve


## Build the mesh of a strip of `width` px along `curve` (map px; use smooth() first).
## opts: tile_len (px of path per texture repeat, default = width), fade_edges (0..0.5 of the width
##       fading to transparent on each side), fade_start / fade_end (px, open paths),
##       max_extent (px: split into pieces not larger than this; 0 = one piece).
## Returns {pieces: [{vertices, uvs, colors, indices, bounds}], length, sections, outline, curve}.
## UV.x runs along the path (1 = one tile), UV.y across (0 left .. 1 right). Vertex colours carry
## the fading in alpha. Closed curves get an integer number of tiles.
static func build(curve_in: PackedVector2Array, closed: bool, width: float, opts: Dictionary = {}) -> Dictionary:
	var curve := dedupe(curve_in, closed)
	var result := {"pieces": [], "length": 0.0, "sections": 0, "outline": PackedVector2Array(), "curve": curve}
	if curve.size() < 2 or width <= 0.0:
		return result
	if curve.size() < 3:
		closed = false
	var total := length(curve, closed)
	var fade_start := 0.0 if closed else clampf(float(opts.get("fade_start", 0.0)), 0.0, total)
	var fade_end := 0.0 if closed else clampf(float(opts.get("fade_end", 0.0)), 0.0, total - fade_start)
	if fade_start > 0.0:
		curve = _split_at(curve, fade_start)
	if fade_end > 0.0:
		curve = _split_at(curve, total - fade_end)
	var n := curve.size()
	var tile_len := maxf(1.0, float(opts.get("tile_len", width)))
	if closed:
		tile_len = total / maxf(1.0, roundf(total / tile_len))
	var fade := clampf(float(opts.get("fade_edges", 0.0)), 0.0, 0.5)
	var half := width * 0.5
	var max_extent := float(opts.get("max_extent", 0.0))

	# cross sections: centre, offset direction (may be longer than 1 for mitres), arc length
	var centers := PackedVector2Array()
	var normals := PackedVector2Array()
	var dists := PackedFloat32Array()
	var count := n + 1 if closed else n
	var acc := 0.0
	for k in count:
		var i := k % n
		var p := curve[i]
		var has_prev := closed or k > 0
		var has_next := closed or k < n - 1
		var d0 := (p - curve[(i - 1 + n) % n]).normalized() if has_prev else Vector2.ZERO
		var d1 := (curve[(i + 1) % n] - p).normalized() if has_next else Vector2.ZERO
		if k > 0:
			acc += curve[(i - 1 + n) % n].distance_to(p)
		if not has_prev:
			d0 = d1
		if not has_next:
			d1 = d0
		var n0 := Vector2(-d0.y, d0.x)
		var n1 := Vector2(-d1.y, d1.x)
		var ang := d0.angle_to(d1)
		if absf(ang) < JOINT_MIN:
			var m := n0 + n1
			var ml := m.length()
			m = m / ml if ml > 0.0001 else n0
			var c := maxf(0.5, m.dot(n0))
			centers.append(p)
			normals.append(m / c)
			dists.append(acc)
		else:
			# round joint: fan of unit normals from n0 to n1
			var steps := int(ceil(absf(ang) / JOINT_STEP))
			for s in steps + 1:
				centers.append(p)
				normals.append(n0.rotated(ang * float(s) / float(steps)))
				dists.append(acc)
	var sections := centers.size()
	result["length"] = total
	result["sections"] = sections

	# vertex columns across the width
	var cols: Array = [[-1.0, 0.0, 1.0], [1.0, 1.0, 1.0]]          # [offset, v, alpha]
	if fade > 0.0:
		var inner := 1.0 - 2.0 * fade
		cols = [[-1.0, 0.0, 0.0], [-inner, fade, 1.0], [inner, 1.0 - fade, 1.0], [1.0, 1.0, 0.0]]
	var nc := cols.size()

	var left := PackedVector2Array()
	var right := PackedVector2Array()
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var start := 0                       # first section of the current piece
	var box := Rect2()
	var pieces: Array = result["pieces"]
	for s in sections:
		var c := centers[s]
		var nr := normals[s]
		var a := 1.0
		if fade_start > 0.0:
			a *= clampf(dists[s] / fade_start, 0.0, 1.0)
		if fade_end > 0.0:
			a *= clampf((total - dists[s]) / fade_end, 0.0, 1.0)
		a = a * a * (3.0 - 2.0 * a)
		for col: Array in cols:
			verts.append(c + nr * (half * float(col[0])))
			uvs.append(Vector2(dists[s] / tile_len, float(col[1])))
			colors.append(Color(1, 1, 1, a * float(col[2])))
		var l := c - nr * half
		var r := c + nr * half
		left.append(l)
		right.append(r)
		var sb := Rect2(l, Vector2.ZERO).expand(r)
		box = sb if s == start else box.merge(sb)
		var last := s == sections - 1
		var split := max_extent > 0.0 and s - start >= 1 and maxf(box.size.x, box.size.y) > max_extent
		if last or split:
			pieces.append(_piece(verts, uvs, colors, nc, s - start + 1, box))
			if not last:
				# the next piece starts with this section again
				var keep := nc
				verts = verts.slice(verts.size() - keep)
				uvs = uvs.slice(uvs.size() - keep)
				colors = colors.slice(colors.size() - keep)
				start = s
				box = sb
	right.reverse()
	left.append_array(right)
	result["outline"] = left
	return result


static func _piece(verts: PackedVector2Array, uvs: PackedVector2Array, colors: PackedColorArray, nc: int, rows: int, box: Rect2) -> Dictionary:
	var idx := PackedInt32Array()
	for s in rows - 1:
		for j in nc - 1:
			var a := s * nc + j
			var b := a + 1
			var c := a + nc + 1
			var d := a + nc
			idx.append_array(PackedInt32Array([a, b, c, a, c, d]))
	return {"vertices": verts.duplicate(), "uvs": uvs.duplicate(), "colors": colors.duplicate(), "indices": idx, "bounds": box}


## ArrayMesh of one piece returned by build() (null for an empty piece).
static func to_mesh(piece: Dictionary) -> ArrayMesh:
	var verts: PackedVector2Array = piece.get("vertices", PackedVector2Array())
	var idx: PackedInt32Array = piece.get("indices", PackedInt32Array())
	if verts.size() < 3 or idx.size() < 3:
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = piece["uvs"]
	arrays[Mesh.ARRAY_COLOR] = piece["colors"]
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
