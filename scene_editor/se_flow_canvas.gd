class_name SeFlowCanvas
extends RefCounted
## What the flow tools draw on the map (package P5, preview SeAblauf): areas in their colour (highlighted when the
## selected trigger uses them), blue lightning badges on areas that fire triggers (a number when several do), rings
## around the lights / doors / sound sources / figures a trigger switches. Pure drawing + hit tests in map space
## through a tool (EdTool.px() for screen-constant sizes). Players never see any of it (GM overlay).
##
##   SeFlowCanvas.area_color(region) -> Color                      region.color or the area colour of the previews
##   SeFlowCanvas.draw_area(tool, ci, region, strong)              fill + outline (+ name when strong)
##   SeFlowCanvas.badge_pos(tool, region) -> Vector2               top right corner of the area's bounds (inset)
##   SeFlowCanvas.draw_badges(tool, ci, triggers, hot_ids)         lightning badges of every area with triggers
##   SeFlowCanvas.badge_at(tool, p, triggers) -> area id ("")      hit test of the badges
##   SeFlowCanvas.area_at(ed, p) -> area id ("")                   the smallest area (shown level) containing p
##   SeFlowCanvas.draw_ring(tool, ci, kind, id, color)             a ring around an item of the map

const BADGE_R := 9.0


static func area_color(r: Dictionary) -> Color:
	var c := str(r.get("color", ""))
	return Store.color(c, SeTool.COL_AREA) if not c.is_empty() else SeTool.COL_AREA


static func draw_area(tool: EdTool, ci: CanvasItem, r: Dictionary, strong: bool) -> void:
	var poly := SceneFlow.polygon_of(r)
	if poly.size() < 3:
		return
	var col := area_color(r)
	tool.fill_poly(ci, poly, Color(col, 0.30 if strong else 0.10))
	var closed := poly.duplicate()
	closed.append(poly[0])
	if strong:
		ci.draw_polyline(closed, Color(col, 0.95), 3.0 * tool.px(), true)
		tool.draw_label(ci, MapGeo.polygon_centroid(poly), str(r.get("name", "")), col.lightened(0.45), Vector2(-20, -10))
	else:
		for i in poly.size():
			tool.draw_dashed(ci, poly[i], poly[(i + 1) % poly.size()], Color(col, 0.75), 1.5, 6.0)


static func badge_pos(tool: EdTool, r: Dictionary) -> Vector2:
	var poly := SceneFlow.polygon_of(r)
	if poly.is_empty():
		return Vector2.ZERO
	var b := MapGeo.polygon_bounds(poly)
	var inset := (BADGE_R + 4.0) * tool.px()
	return Vector2(b.end.x - minf(inset, b.size.x * 0.5), b.position.y + minf(inset, b.size.y * 0.5))


## Lightning badges on every area (of the shown level) that fires triggers; hot_ids = areas of the selected trigger
## (ringed in the accent colour).
static func draw_badges(tool: EdTool, ci: CanvasItem, triggers: Array, hot_ids: Dictionary = {}) -> void:
	var with := SceneFlow.areas_with_triggers(triggers)
	for r: Variant in tool.ed.arr("region"):
		if not (r is Dictionary):
			continue
		var rid := str((r as Dictionary).get("id", ""))
		if not with.has(rid):
			continue
		var n := 0
		for t: Variant in triggers:
			if t is Dictionary:
				for c: Variant in (t as Dictionary).get("when", []):
					if c is Dictionary and str((c as Dictionary).get("type", "")) == "enter_area" and str((c as Dictionary).get("area_id", "")) == rid:
						n += 1
						break
		draw_badge(tool, ci, badge_pos(tool, r), n, hot_ids.has(rid))


static func draw_badge(tool: EdTool, ci: CanvasItem, p: Vector2, n: int, hot: bool) -> void:
	var k := tool.px()
	var r := BADGE_R * k
	if hot:
		ci.draw_circle(p, r + 3.0 * k, AppTheme.ACCENT)
	ci.draw_circle(p, r, SeTool.COL_TRIGGER)
	ci.draw_arc(p, r, 0.0, TAU, 24, Color(0, 0, 0, 0.55), 1.0 * k, true)
	# a lightning bolt (zap) in white
	var s := r * 0.62
	var bolt := PackedVector2Array([p + Vector2(0.15, -1.0) * s, p + Vector2(-0.55, 0.15) * s, p + Vector2(0.0, 0.15) * s,
		p + Vector2(-0.15, 1.0) * s, p + Vector2(0.55, -0.15) * s, p + Vector2(0.0, -0.15) * s])
	ci.draw_colored_polygon(bolt, Color.WHITE)
	if n > 1:
		tool.draw_label(ci, p, str(n), Color.WHITE, Vector2(8, -18))


static func badge_at(tool: EdTool, p: Vector2, triggers: Array) -> String:
	var with := SceneFlow.areas_with_triggers(triggers)
	for r: Variant in tool.ed.arr("region"):
		if r is Dictionary and with.has(str((r as Dictionary).get("id", ""))):
			if badge_pos(tool, r).distance_to(p) <= (BADGE_R + 3.0) * tool.px():
				return str((r as Dictionary)["id"])
	return ""


static func area_at(ed: MapEditorView, p: Vector2) -> String:
	var best := ""
	var best_area := INF
	for r: Variant in ed.arr("region"):
		if not (r is Dictionary):
			continue
		var poly := SceneFlow.polygon_of(r)
		if poly.size() >= 3 and Geometry2D.is_point_in_polygon(p, poly):
			var a := absf(MapGeo.polygon_area(poly))
			if a < best_area:
				best_area = a
				best = str((r as Dictionary).get("id", ""))
	return best


static func draw_ring(tool: EdTool, ci: CanvasItem, kind: String, id: String, color: Color) -> void:
	var b: Rect2 = tool.view.item_bounds(kind, id)
	if b.size.length() < 1.0:
		var it := tool.ed.find(kind, id)
		if it.is_empty():
			return
		var c := Store.v2(it.get("pos", [0, 0]))
		b = Rect2(c, Vector2.ZERO)
	var r := maxf(b.size.length() * 0.5, tool.cell() * 0.45) + 4.0 * tool.px()
	ci.draw_arc(b.get_center(), r, 0.0, TAU, 40, color, 2.0 * tool.px(), true)
