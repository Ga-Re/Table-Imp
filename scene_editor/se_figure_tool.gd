class_name SeFigureTool
extends SeTool
## Base of the figure tools of the scene editor (package P4: Line-up, Enemies, NPC): figures already on the map can be
## clicked (select, ⇧ adds), double clicked (their properties in Select) and dragged (moved, one undo step) — the
## tools' own clicks (placing) come first in their on_press. Ghost figures follow the cursor while something is armed.

var _drag_id := ""
var _cur := Vector2.INF


func ops() -> SeFigureOps:
	return se().figures


## Press on a figure of the scene: select / properties / drag. True when a figure was hit.
func press_figure(p: Vector2, m: Dictionary) -> bool:
	var id := view.token_at(p)
	if id.is_empty():
		return false
	var t := ed.find("token", id)
	if mod(m, "shift"):
		ed.select([{"kind": "token", "id": id}], true)
		return true
	if not ed.is_selected("token", id):
		ed.select([{"kind": "token", "id": id}])
	if mod(m, "double"):
		ed.focus_inspector()
		return true
	if ed.is_locked("token", t):
		return true
	if ed.begin_move(p, false):
		_drag_id = id
	return true


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = p
	if not _drag_id.is_empty():
		ed.update_move(p, m)
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _drag_id.is_empty():
		return
	_drag_id = ""
	ed.end_move(true)
	ed.refresh_hint()


func dragging() -> bool:
	return not _drag_id.is_empty()


## Esc / tool change: a drag in progress goes back.
func cancel_drag() -> bool:
	if _drag_id.is_empty():
		return false
	_drag_id = ""
	ed.end_move(false)
	return true


func cancel() -> bool:
	return cancel_drag()


## ⌘Z while armed keeps the armed type (only a drag is cancelled).
func cancel_gesture() -> bool:
	return cancel_drag()


func deactivate() -> void:
	cancel_drag()
	disarm()


## Subclasses: stop placing (Esc, tool change).
func disarm() -> void:
	pass


## The map position for a figure of `size` cells (snapped to the cells unless snapping is off or ⌥ is held).
func snapped_pos(p: Vector2, m: Dictionary, size: float = 1.0) -> Vector2:
	if not ed.snap_on or mod(m, "alt"):
		return p
	return view.snap_center(p, size)


## A ghost figure (dashed ring + tag) at a map position.
func draw_ghost(ci: MapDrawNode, p: Vector2, size: float, color: Color, label: String, alpha: float = 0.9) -> void:
	var r := size * cell() * 0.5
	ci.draw_circle(p, r, Color(color, 0.16 * alpha))
	var n := 28
	for i in n:
		if i % 2 == 0:
			ci.draw_arc(p, r, TAU * i / n, TAU * (i + 1) / n, 4, Color(color, alpha), 2.0 * px(), true)
	if not label.is_empty():
		var font := ThemeDB.fallback_font
		var fs := UI.s(12)
		var k := view.get_px_size()
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		ci.draw_set_transform(p, 0.0, Vector2(k, k))
		ci.draw_string(font, Vector2(-ts.x * 0.5, font.get_ascent(fs) - ts.y * 0.5), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(color, alpha).lightened(0.3))
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Gold rings around tokens (highlight of a group / the target group).
func draw_rings(ci: MapDrawNode, ids: Array, color: Color = AppTheme.ACCENT) -> void:
	for id: Variant in ids:
		var t := ed.find("token", str(id))
		if t.is_empty():
			continue
		var r := Store.f(t.get("size", 1.0), 1.0) * cell() * 0.5 + 4.0 * px()
		ci.draw_arc(Store.v2(t.get("pos", [0, 0])), r, 0.0, TAU, 40, color, 2.2 * px(), true)


## Is the cursor over the map (a ghost is drawn only then)?
func has_cursor() -> bool:
	return _cur != Vector2.INF and not view.is_player_preview()
