class_name MapContour
extends RefCounted
## Contour extraction for masks (cave brush → walls). Pure, headless-safe, thread-safe.
##
##   var loops := MapContour.trace(bytes, w, h, 128)          # closed loops in texel coordinates
##   loops = MapContour.simplify_all(loops, 0.75)             # Douglas-Peucker
##   var walls := MapContour.to_walls(loops, texel_px, Vector2.ZERO, "solid", "cave")
##
## trace() is marching squares with linear interpolation: a texel value is taken at the texel
## centre (x + 0.5, y + 0.5); everything outside the image counts as 0, so every loop is closed.
## Loops are oriented consistently (the inside — values >= threshold — is always on the same side).

# case (tl 8 | tr 4 | br 2 | bl 1) -> [from edge, to edge, ...]; edges: 0 top, 1 right, 2 bottom, 3 left
const CASES := [
	[], [2, 3], [1, 2], [1, 3], [0, 1], [0, 1, 2, 3], [0, 2], [0, 3],
	[3, 0], [2, 0], [3, 0, 1, 2], [1, 0], [3, 1], [2, 1], [3, 2], [],
]


## Closed contour loops of `data` (w*h bytes, row-major) around all areas >= threshold.
static func trace(data: PackedByteArray, w: int, h: int, threshold: int = 128) -> Array[PackedVector2Array]:
	var loops: Array[PackedVector2Array] = []
	if w <= 0 or h <= 0 or data.size() < w * h:
		return loops
	# pad with a border of zeros
	var pw := w + 2
	var ph := h + 2
	var pad := PackedByteArray()
	var zero_row := PackedByteArray()
	zero_row.resize(pw)
	pad.append_array(zero_row)
	for y in h:
		pad.append(0)
		pad.append_array(data.slice(y * w, y * w + w))
		pad.append(0)
	pad.append_array(zero_row)

	var next := {}                       # from edge key -> to edge key
	for cy in ph - 1:
		var r0 := cy * pw
		var r1 := r0 + pw
		var tl := 0
		var bl := 0
		var tr := 1 if pad[r0] >= threshold else 0
		var br := 1 if pad[r1] >= threshold else 0
		for cx in pw - 1:
			tl = tr
			bl = br
			tr = 1 if pad[r0 + cx + 1] >= threshold else 0
			br = 1 if pad[r1 + cx + 1] >= threshold else 0
			var c := tl * 8 + tr * 4 + br * 2 + bl
			if c == 0 or c == 15:
				continue
			var segs: Array = CASES[c]
			var base := (r0 + cx) * 2
			# edge keys: horizontal edge at sample i -> i*2, vertical edge at sample i -> i*2+1
			var keys := [base, base + 3, base + pw * 2, base + 1]
			var k := 0
			while k < segs.size():
				next[keys[segs[k]]] = keys[segs[k + 1]]
				k += 2

	var thr := float(threshold) - 0.5
	var seen := {}
	for start: int in next:
		if seen.has(start):
			continue
		var loop := PackedVector2Array()
		var key := start
		var guard := next.size() + 2
		while guard > 0:
			guard -= 1
			seen[key] = true
			loop.append(_edge_point(pad, pw, key, thr))
			if not next.has(key):
				break
			key = next[key]
			if key == start:
				break
		if loop.size() >= 3:
			loops.append(loop)
	return loops


static func _edge_point(pad: PackedByteArray, pw: int, key: int, thr: float) -> Vector2:
	var i := key >> 1
	var x := i % pw
	var y := i / pw
	var a := float(pad[i])
	var vertical := (key & 1) == 1
	var b := float(pad[i + pw]) if vertical else float(pad[i + 1])
	var t := 0.5
	if absf(b - a) > 0.001:
		t = clampf((thr - a) / (b - a), 0.0, 1.0)
	# padded sample (x, y) is the centre of texel (x - 1, y - 1)
	if vertical:
		return Vector2(float(x) - 0.5, float(y) - 0.5 + t)
	return Vector2(float(x) - 0.5 + t, float(y) - 0.5)


## Contours of an image channel (any format; the red / luminance channel is used).
## max_dim > 0 downsamples large masks first (loops are returned in ORIGINAL texel coordinates).
static func trace_image(img: Image, threshold: float = 0.5, max_dim: int = 0) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if img == null or img.is_empty():
		return out
	var work := img
	if img.get_format() != Image.FORMAT_L8 or img.has_mipmaps():
		work = img.duplicate()
		work.clear_mipmaps()
		work.convert(Image.FORMAT_L8)
	var scale := Vector2.ONE
	if max_dim > 0 and maxi(work.get_width(), work.get_height()) > max_dim:
		if work == img:
			work = img.duplicate()
		var k := float(max_dim) / float(maxi(work.get_width(), work.get_height()))
		var nw := maxi(1, int(round(work.get_width() * k)))
		var nh := maxi(1, int(round(work.get_height() * k)))
		scale = Vector2(float(img.get_width()) / float(nw), float(img.get_height()) / float(nh))
		work.resize(nw, nh, Image.INTERPOLATE_BILINEAR)
	out = trace(work.get_data(), work.get_width(), work.get_height(), int(round(threshold * 255.0)))
	if scale != Vector2.ONE:
		for i in out.size():
			var loop := out[i]
			for j in loop.size():
				loop[j] = loop[j] * scale
			out[i] = loop
	return out


## Douglas-Peucker simplification. eps in the units of the points. Closed loops keep >= 3 points.
static func simplify(pts: PackedVector2Array, eps: float, closed: bool = true) -> PackedVector2Array:
	var n := pts.size()
	if n < 4 or eps <= 0.0:
		return pts
	var keep := PackedByteArray()
	keep.resize(n)
	var ranges: Array = []
	if closed:
		# anchor: point 0 and the point farthest from it
		var far := 0
		var best := -1.0
		for i in n:
			var d := pts[i].distance_squared_to(pts[0])
			if d > best:
				best = d
				far = i
		keep[0] = 1
		keep[far] = 1
		ranges = [[0, far], [far, n]]         # index n == index 0
	else:
		keep[0] = 1
		keep[n - 1] = 1
		ranges = [[0, n - 1]]
	while not ranges.is_empty():
		var r: Array = ranges.pop_back()
		var a: int = r[0]
		var b: int = r[1]
		if b - a < 2:
			continue
		var pa := pts[a]
		var pb := pts[b % n]
		var worst := -1.0
		var wi := -1
		for i in range(a + 1, b):
			var d := Geometry2D.get_closest_point_to_segment(pts[i], pa, pb).distance_squared_to(pts[i])
			if d > worst:
				worst = d
				wi = i
		if worst > eps * eps:
			keep[wi] = 1
			ranges.append([a, wi])
			ranges.append([wi, b])
	var out := PackedVector2Array()
	for i in n:
		if keep[i] == 1:
			out.append(pts[i])
	return out


static func simplify_all(loops: Array[PackedVector2Array], eps: float, min_points: int = 3) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	for l in loops:
		var s := simplify(l, eps, true)
		if s.size() >= min_points:
			out.append(s)
	return out


## Signed area (sign tells the orientation; holes have the opposite sign of outer loops).
static func area(loop: PackedVector2Array) -> float:
	var a := 0.0
	for i in loop.size():
		a += loop[i].cross(loop[(i + 1) % loop.size()])
	return a * 0.5


## Closed Model.wall() dictionaries for loops. Points = loop * scale + offset (map px).
## ids are deterministic when `id_prefix` is given ("<prefix><index>").
static func to_walls(loops: Array[PackedVector2Array], scale: float, offset: Vector2 = Vector2.ZERO, preset: String = "solid", group: String = "", id_prefix: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in loops.size():
		var w := Model.wall(preset)
		if not id_prefix.is_empty():
			w["id"] = id_prefix + str(i)
		var pts: Array = []
		for p in loops[i]:
			var q := p * scale + offset
			pts.append([snappedf(q.x, 0.1), snappedf(q.y, 0.1)])
		w["points"] = pts
		w["closed"] = true
		if not group.is_empty():
			w["group"] = group
		out.append(w)
	return out
