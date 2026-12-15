class_name MapDrawing
extends Node2D
## A drawing on the map (Model.drawing()): freehand | line | rect | ellipse | polygon | text.
## Points are map-space px. Drawings are annotations: unshaded, never darkened by lighting.

var data: Dictionary = {}
var _pts := PackedVector2Array()


func setup(d: Dictionary) -> void:
	data = d
	_pts = Store.points(d.get("points", []))
	var gm := bool(d.get("gm_only", false))
	visibility_layer = 2 if gm else 1
	modulate.a = MapView.GM_HIDDEN_ALPHA if gm else 1.0   # interact (D12): hidden = semi-transparent for the GM
	if material == null:
		material = MapView.unshaded_material()
	queue_redraw()


func kind() -> String:
	return str(data.get("kind", "freehand"))


func _font_size() -> int:
	return maxi(6, Store.i(data.get("font_size", 32), 32))


func _text_size() -> Vector2:
	return ThemeDB.fallback_font.get_multiline_string_size(str(data.get("text", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size())


func _shape_rect() -> Rect2:
	if _pts.size() < 2:
		return Rect2(_pts[0] if _pts.size() == 1 else Vector2.ZERO, Vector2.ZERO)
	return Rect2(_pts[0], _pts[1] - _pts[0]).abs()


## Map-space bounding box.
func get_bounds() -> Rect2:
	var w := Store.f(data.get("stroke_width", 4.0), 4.0) * 0.5
	match kind():
		"text":
			var p := _pts[0] if _pts.size() > 0 else Vector2.ZERO
			return Rect2(p, _text_size()).grow(4.0)
		"rect", "ellipse":
			return _shape_rect().grow(w)
		_:
			return MapGeo.polygon_bounds(_pts).grow(w)


func hit(map_pos: Vector2, tolerance: float = 6.0) -> bool:
	var w := Store.f(data.get("stroke_width", 4.0), 4.0) * 0.5 + tolerance
	var filled := Store.color(data.get("fill", "#00000000"), Color.TRANSPARENT).a > 0.02
	match kind():
		"text":
			return get_bounds().has_point(map_pos)
		"rect":
			var r := _shape_rect()
			if filled:
				return r.grow(tolerance).has_point(map_pos)
			return r.grow(w).has_point(map_pos) and not r.grow(-w).has_point(map_pos)
		"ellipse":
			var e := _shape_rect()
			if e.size.x < 0.01 or e.size.y < 0.01:
				return false
			var q := (map_pos - e.get_center()) / (e.size * 0.5)
			var d := q.length()
			if filled:
				return d <= 1.0 + tolerance / maxf(1.0, minf(e.size.x, e.size.y) * 0.5)
			return absf(d - 1.0) * minf(e.size.x, e.size.y) * 0.5 <= w
		"polygon":
			if filled and _pts.size() >= 3 and Geometry2D.is_point_in_polygon(map_pos, _pts):
				return true
			return MapGeo.dist_to_polyline(map_pos, _pts, true) <= w
		_:
			return MapGeo.dist_to_polyline(map_pos, _pts, false) <= w


func _draw() -> void:
	var stroke := Store.color(data.get("stroke", "#ffffff"))
	var fill := Store.color(data.get("fill", "#00000000"), Color.TRANSPARENT)
	var w := maxf(0.5, Store.f(data.get("stroke_width", 4.0), 4.0))
	match kind():
		"text":
			var p := _pts[0] if _pts.size() > 0 else Vector2.ZERO
			var size := _text_size()
			var fs := _font_size()
			if fill.a > 0.02:
				draw_rect(Rect2(p, size).grow(6.0), fill)
			var font := ThemeDB.fallback_font
			draw_multiline_string_outline(font, p + Vector2(0, font.get_ascent(fs)), str(data.get("text", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, -1, maxi(2, fs / 8), Color(0, 0, 0, 0.75 * stroke.a))
			draw_multiline_string(font, p + Vector2(0, font.get_ascent(fs)), str(data.get("text", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, -1, stroke)
		"rect":
			if _pts.size() >= 2:
				var r := _shape_rect()
				if fill.a > 0.02:
					draw_rect(r, fill)
				if stroke.a > 0.02:
					draw_rect(r, stroke, false, w)
		"ellipse":
			if _pts.size() >= 2:
				var poly := MapGeo.ellipse_polygon(_shape_rect(), 64)
				if fill.a > 0.02 and _shape_rect().has_area():
					draw_colored_polygon(poly, fill)
				poly.append(poly[0])
				if stroke.a > 0.02:
					draw_polyline(poly, stroke, w, true)
		"polygon":
			if _pts.size() >= 3 and fill.a > 0.02 and not Geometry2D.triangulate_polygon(_pts).is_empty():
				draw_colored_polygon(_pts, fill)
			if _pts.size() >= 2 and stroke.a > 0.02:
				var closed := _pts.duplicate()
				closed.append(_pts[0])
				draw_polyline(closed, stroke, w, true)
		_:
			if _pts.size() >= 2 and stroke.a > 0.02:
				draw_polyline(_pts, stroke, w, true)
				if w >= 3.0:
					draw_circle(_pts[0], w * 0.5, stroke)
					draw_circle(_pts[_pts.size() - 1], w * 0.5, stroke)
			elif _pts.size() == 1:
				draw_circle(_pts[0], w * 0.5, stroke)
