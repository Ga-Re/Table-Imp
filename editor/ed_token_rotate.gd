class_name EdTokenRotate
extends RefCounted
## Rotation handle of the selected token (select tool and token tool, wave 5). The handle sits on a
## stalk in the token's facing direction; dragging it turns the token (15° steps, ⇧ = free; the art
## follows live through MapToken.show_rotation, the document is written once on release = one undo
## step). Shift + mouse wheel turns the selected tokens by 15°, R / ⇧R by 90°
## (MapEditorView.rotate_tokens).

var ed: MapEditorView
var _id := ""                    # token being turned
var _deg := 0.0
var _orig := 0.0


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed


func is_active() -> bool:
	return not _id.is_empty()


## The single selected, unlocked token ({} otherwise).
func token() -> Dictionary:
	var t := ed.single("token")
	if t.is_empty() or bool(t.get("locked", false)):
		return {}
	return t


func _px() -> float:
	return ed.view.get_px_size() * UI.scale


func _center(t: Dictionary) -> Vector2:
	return Store.v2(t.get("pos", [0, 0]))


func _radius(t: Dictionary) -> float:
	return Store.f(t.get("size", 1.0), 1.0) * ed.view.get_cell_px() * 0.5


## Map position of the handle of token t (at facing `deg`).
func handle_pos(t: Dictionary, deg: float = INF) -> Vector2:
	var d := Store.f(t.get("rotation", 0.0)) if deg == INF else deg
	return _center(t) + Vector2.from_angle(deg_to_rad(d) - PI * 0.5) * (_radius(t) + 26.0 * _px())


func hit(p: Vector2) -> bool:
	var t := token()
	return not t.is_empty() and handle_pos(t).distance_to(p) <= 9.0 * _px()


## Start turning the selected token when p is on its handle. True if the press was consumed.
func press(p: Vector2) -> bool:
	if not hit(p):
		return false
	var t := token()
	_id = str(t["id"])
	_orig = Store.f(t.get("rotation", 0.0))
	_deg = _orig
	return true


func drag(p: Vector2, m: Dictionary) -> void:
	if _id.is_empty():
		return
	var t := ed.find("token", _id)
	if t.is_empty():
		_id = ""
		return
	var deg := rad_to_deg((p - _center(t)).angle() + PI * 0.5)
	if ed.snap_on and not EdTool.mod(m, "shift"):
		deg = snappedf(deg, 15.0)
	_deg = fposmod(deg, 360.0)
	var n := ed.view.get_token_node(_id)
	if n != null:
		n.show_rotation(_deg)
	ed.redraw()


func release() -> void:
	if _id.is_empty():
		return
	var id := _id
	_id = ""
	if absf(angle_difference(deg_to_rad(_deg), deg_to_rad(_orig))) < 0.0001:
		var n := ed.view.get_token_node(id)
		if n != null:
			n.show_rotation(_orig)
		return
	ed.set_token_rotation([{"kind": "token", "id": id}], _deg, false)


func cancel() -> bool:
	if _id.is_empty():
		return false
	var n := ed.view.get_token_node(_id)
	if n != null:
		n.show_rotation(_orig)
	_id = ""
	ed.redraw()
	return true


func draw(ci: MapDrawNode) -> void:
	var t := ed.find("token", _id) if not _id.is_empty() else token()
	if t.is_empty() or ed.view.is_player_preview():
		return
	var k := _px()
	var deg := _deg if not _id.is_empty() else Store.f(t.get("rotation", 0.0))
	var c := _center(t)
	var r := _radius(t)
	var hp := handle_pos(t, deg)
	var dir := Vector2.from_angle(deg_to_rad(deg) - PI * 0.5)
	var acc := AppTheme.ACCENT
	ci.draw_arc(c, r + 3.0 * k, 0.0, TAU, 48, Color(acc, 0.35), 1.2 * k, true)
	ci.draw_line(c + dir * (r + 2.0 * k), hp, Color(0.07, 0.07, 0.09, 0.8), 3.4 * k, true)
	ci.draw_line(c + dir * (r + 2.0 * k), hp, acc, 1.6 * k, true)
	ci.draw_circle(hp, 7.0 * k, Color(0.07, 0.07, 0.09))
	ci.draw_circle(hp, 5.0 * k, acc)
	# little curved arrow inside the knob
	ci.draw_arc(hp, 2.6 * k, -PI * 0.9, PI * 0.4, 10, Color(0.07, 0.07, 0.09), 1.2 * k, true)
	if not _id.is_empty():
		# sweep from the old facing to the new one + the angle
		var a0 := deg_to_rad(_orig) - PI * 0.5
		var a1 := a0 + angle_difference(deg_to_rad(_orig), deg_to_rad(deg))
		ci.draw_arc(c, r + 10.0 * k, minf(a0, a1), maxf(a0, a1), 32, Color(acc, 0.8), 2.0 * k, true)
		var font := ThemeDB.fallback_font
		var fs := UI.s(13)
		var txt := "%d°" % roundi(deg)
		var size := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var at := hp + dir * 18.0 * k
		ci.draw_set_transform(at, 0.0, Vector2(ed.view.get_px_size(), ed.view.get_px_size()))
		ci.draw_rect(Rect2(-size * 0.5 - Vector2(UI.s(5), UI.s(3)), size + Vector2(UI.s(10), UI.s(6))), Color(0.07, 0.075, 0.095, 0.92))
		ci.draw_string(font, Vector2(-size.x * 0.5, font.get_ascent(fs) - size.y * 0.5), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, acc)
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
