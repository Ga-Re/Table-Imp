class_name AtlasLandDraw
extends RefCounted
## Draws regions, routes and the ways of journeys for an AtlasCanvas. Players see them below the veil.

const PAPER := Color("#f4ead2")
const ROUTE_COLORS := {"road": Color("#e8c98a"), "trail": Color("#d9b98a"), "river": Color("#7cc4ea"), "sea": Color("#a8dcf2")}

static var _triangles: Dictionary = {}   # region id -> [points, indices]


static func forget() -> void:
	_triangles.clear()


static func draw(cv: AtlasCanvas, ci: CanvasItem, player: bool) -> void:
	var edit := cv.mode == "land"
	for r: Dictionary in AtlasLand.regions_of(cv.cid, cv.map_id):
		if not player or bool(r["shown"]):
			_region(cv, ci, r, player, edit)
	for r: Dictionary in AtlasLand.routes_of(cv.cid, cv.map_id):
		if not player or bool(r["shown"]):
			_route(cv, ci, r, player, edit)


static func _region(cv: AtlasCanvas, ci: CanvasItem, r: Dictionary, player: bool, edit: bool) -> void:
	var points := _points(cv, r)
	if points.size() < 3:
		return
	var screen := _screen(cv, points)
	var col := Color.from_string(str(r["color"]), AppTheme.ACCENT)
	var by := not player and not cv.paint.is_empty()
	if by:
		col = (cv.painted_by()["colors"] as Dictionary).get(str(r["id"]), Color(0.5, 0.5, 0.5))
	var look := cv.look()
	var lit := not player and cv.land_hover == str(r["id"])
	var strong := not player and cv.shape == str(r["id"])
	var fill := clampf((0.2 if edit or player else 0.1) * float(look["fill"]), 0.0, 0.85)
	if by:
		fill = maxf(fill, 0.38)
	if strong or lit:
		fill = maxf(fill, 0.3 if strong else 0.2)
	var tri: Array = _triangles.get(str(r["id"]), [])
	if tri.is_empty() or tri[0] != points:
		tri = [points.duplicate(), Geometry2D.triangulate_polygon(points)]        # empty for a shape that crosses itself: only its border
		_triangles[str(r["id"])] = tri
	if not (tri[1] as PackedInt32Array).is_empty():
		var colors := PackedColorArray()
		colors.resize(screen.size())
		colors.fill(Color(col, fill))
		RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), tri[1], screen, colors)
	var ring := screen.duplicate()
	ring.append(screen[0])
	var w := maxf(1.0, cv._pin_r() * 0.12) * float(look["borders"])
	if strong or lit:
		w = maxf(w, maxf(1.0, cv._pin_r() * 0.12)) * (1.6 if strong else 2.0)
	if w > 0.01:
		if lit:                                  # a glow around the border under the pointer
			ci.draw_polyline(ring, Color(col.lerp(Color.WHITE, 0.3), 0.35), w * 3.4, true)
		ci.draw_polyline(ring, Color(0, 0, 0, 0.35), w * 2.2, true)
		ci.draw_polyline(ring, Color(col.lerp(Color.WHITE, 0.35) if lit else col, 0.95 if edit or player or strong or lit else 0.5), w, true)
	if strong or lit or bool(look["regions"]) and _name_fits(cv, screen, r, look):
		cv.write(ci, _free_spot(cv, points), AtlasLand.title(r) + (" ▸" if not player and cv.nested().has(str(r["id"])) else ""), 15.0, Color(col.lerp(Color.WHITE, 0.65), 1.0 if edit or player else 0.7))


## A name wider than its region, or of one much bigger than what is on the screen, only gets in the way.
static func _name_fits(cv: AtlasCanvas, screen: PackedVector2Array, r: Dictionary, look: Dictionary) -> bool:
	if str(look["zoom"]) == "all":
		return true
	var box := Rect2(screen[0], Vector2.ZERO)
	for p in screen:
		box = box.expand(p)
	var name := cv.get_theme_default_font().get_string_size(AtlasLand.title(r), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(cv._name_px(15.0))))
	return name.x <= box.size.x * 1.25 and name.y <= box.size.y and (cv.bare or box.size.x < cv._area().x * 3.0 or box.size.y < cv._area().y * 3.0)


## The middle of a region, or a spot above / below it where no place has its pin and name.
static func _free_spot(cv: AtlasCanvas, points: PackedVector2Array) -> Vector2:
	var at := cv.to_screen(middle(points))
	var r := cv._pin_r()
	var pins := PackedVector2Array()
	for pl: Dictionary in Atlas.places_of(cv.cid, cv.map_id):
		if cv.fit_of(pl) < AtlasPins.DOT:
			pins.append(cv.to_screen(Store.v2(pl["pos"])))
	for dy: float in [0.0, -2.6, 2.6, -5.2, 5.2, -7.8, 7.8]:
		var p := at + Vector2(0, dy * r)
		if not Geometry2D.is_point_in_polygon(cv.to_map(p), points):
			continue
		var free := true
		for pin in pins:
			var d := p - pin
			if absf(d.x) < r * 7.0 and d.y > -r * 2.0 and d.y < r * 3.2:
				free = false
				break
		if free:
			return p
	return at


static func _route(cv: AtlasCanvas, ci: CanvasItem, r: Dictionary, player: bool, edit: bool) -> void:
	var points := _points(cv, r)
	if points.size() < 2:
		return
	var line := _screen(cv, points)
	var kind := str(r["kind"])
	var col: Color = ROUTE_COLORS.get(kind, PAPER)
	var strong := not player and str(r["id"]) in [cv.shape, cv.land_hover]
	var w := maxf(1.5, cv._pin_r() * 0.2) * (1.5 if strong else 1.0)
	if strong:
		ci.draw_polyline(line, Color(AppTheme.ACCENT, 0.6), w * 3.4, true)
	match kind:
		"road", "river":
			ci.draw_polyline(line, Color(0.1, 0.08, 0.05, 0.6), w * 2.0, true)
			ci.draw_polyline(line, col, w, true)
		"trail":
			dashed(ci, line, col, w * 0.9, w * 3.0, w * 2.6)
		_:
			dashed(ci, line, col, w, w * 0.6, w * 3.0)
	if edit or strong:
		cv.write(ci, cv.to_screen(AtlasLand.cut(Atlas.get_map(cv.cid, cv.map_id), points, 0.0, 0.5)[-1]) - Vector2(0, cv._pin_r() * 0.9), AtlasLand.title(r), 12.0, col.lerp(Color.WHITE, 0.5))


## While a shape is being changed the canvas holds its live points.
static func _points(cv: AtlasCanvas, r: Dictionary) -> PackedVector2Array:
	return cv.live if cv.shape == str(r["id"]) and not cv.live.is_empty() else AtlasLand.unpack(r["points"])


static func _screen(cv: AtlasCanvas, points: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in points:
		out.append(cv.to_screen(p))
	return out


## A point well inside a shape for its name.
static func middle(points: PackedVector2Array) -> Vector2:
	var sum := 0.0
	var c := Vector2.ZERO
	for i in points.size():
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		var x := a.cross(b)
		sum += x
		c += (a + b) * x
	if absf(sum) > 0.0000001:
		c /= 3.0 * sum
		if Geometry2D.is_point_in_polygon(c, points):
			return c
	var tri := Geometry2D.triangulate_polygon(points)
	var best := -1.0
	for i in range(0, tri.size(), 3):
		var area := absf((points[tri[i + 1]] - points[tri[i]]).cross(points[tri[i + 2]] - points[tri[i]]))
		if area > best:
			best = area
			c = (points[tri[i]] + points[tri[i + 1]] + points[tri[i + 2]]) / 3.0
	return c if best >= 0.0 else points[0]


## Dashes that run on around the corners.
static func dashed(ci: CanvasItem, line: PackedVector2Array, col: Color, w: float, dash: float, gap: float, outline: float = 0.6) -> void:
	var parts := PackedVector2Array()
	dash = maxf(dash, 1.0)
	gap = maxf(gap, 1.0)
	var left := dash                         # rest of the current dash (> 0) or gap (< 0)
	for i in range(1, line.size()):
		var a := line[i - 1]
		var b := line[i]
		var long := a.distance_to(b)
		var at := 0.0
		while at < long - 0.0001 and parts.size() < 8000:
			var step := minf(absf(left), long - at)
			if left > 0.0:
				parts.append(a.lerp(b, at / long))
				parts.append(a.lerp(b, (at + step) / long))
				left -= step
				if left <= 0.001:
					left = -gap
			else:
				left += step
				if left >= -0.001:
					left = dash
			at += step
	if outline > 0.0:
		for i in range(0, parts.size(), 2):
			ci.draw_line(parts[i], parts[i + 1], Color(0, 0, 0, outline * col.a), w * 2.0, true)
	for i in range(0, parts.size(), 2):
		ci.draw_line(parts[i], parts[i + 1], col, w, true)

# ================================================================ journeys

## Earlier journeys (thin), the rest of the way of a running trip (GM), the trail of the last journey.
static func ways(cv: AtlasCanvas, ci: CanvasItem, player: bool) -> void:
	var st := Atlas.state(cv.cid)
	var m := Atlas.get_map(cv.cid, cv.map_id)
	var w := cv._pin_r() * 0.26
	var old := str(m.get("old_trails", ""))
	var last := str((st["trail"] as Dictionary).get("journey", ""))
	for j: Dictionary in AtlasTrip.journeys_of(cv.cid, cv.map_id):
		var picked := not player and cv.journey == str(j["id"])
		if picked or str(j["id"]) != last and (old == "all" or old == "me" and not player):
			dashed(ci, _screen(cv, AtlasLand.unpack(j["points"])), AppTheme.ACCENT if picked else Color(PAPER, 0.55), w * (0.9 if picked else 0.6), w * 1.2, w * 2.4, 0.5)
	if not player and AtlasTrip.is_on(cv.cid, cv.map_id):
		var t := AtlasTrip.of(cv.cid)
		var ahead := AtlasLand.cut(m, AtlasTrip.way(t), Store.f(t["f"]), 1.0)
		if AtlasWalk.is_walking(cv.cid, cv.map_id):
			ahead = AtlasWalk.rest() + ahead.slice(1)
		dashed(ci, _screen(cv, ahead), Color(AppTheme.ACCENT, 0.9), w * 0.6, w * 1.4, w * 1.8, 0.5)
	var points := PackedVector2Array()
	if AtlasWalk.is_walking(cv.cid, cv.map_id):
		points = AtlasWalk.trail()
	elif str((st["trail"] as Dictionary).get("map_id", "")) == cv.map_id and not cv.map_id.is_empty():
		points = AtlasLand.unpack(st["trail"]["points"])
	if points.size() < 2:
		return
	dashed(ci, _screen(cv, points), PAPER, w, w * 3.2, w * 2.2, 0.65)
	ci.draw_circle(cv.to_screen(points[0]), w * 1.7, Color(0, 0, 0, 0.65))
	ci.draw_circle(cv.to_screen(points[0]), w * 1.1, PAPER)

# ================================================================ editing

## The shape being drawn, and the handles of the selected one.
static func tools(cv: AtlasCanvas, ci: CanvasItem) -> void:
	if not cv.draft_kind.is_empty():
		var line := _screen(cv, cv.draft)
		if cv._cursor != Vector2.INF:
			line.append(cv.to_screen(cv.snap_land(cv._cursor)))
		if cv.draft_kind == "region" and line.size() > 2:
			line.append(line[0])
		if line.size() > 1:
			ci.draw_polyline(line, Color(0, 0, 0, 0.6), UI.s(5), true)
			ci.draw_polyline(line, AppTheme.ACCENT, UI.s(2.5), true)
		for p in cv.draft:
			_handle(ci, cv.to_screen(p), UI.s(4.5), AppTheme.ACCENT)
		return
	var r := AtlasLand.get_shape(cv.cid, cv.shape)
	if r.is_empty():
		return
	if cv.is_locked():
		return
	var points := _points(cv, r)
	for i in points.size():
		if i + 1 < points.size() or AtlasLand.is_region(r):
			_handle(ci, cv.to_screen((points[i] + points[(i + 1) % points.size()]) * 0.5), UI.s(3), Color(AppTheme.ACCENT, 0.6))
	for p in points:
		_handle(ci, cv.to_screen(p), UI.s(5.5), Color.WHITE)


static func _handle(ci: CanvasItem, at: Vector2, r: float, col: Color) -> void:
	ci.draw_circle(at, r + UI.s(1.5), Color(0, 0, 0, 0.75 * col.a))
	ci.draw_circle(at, r, col)
