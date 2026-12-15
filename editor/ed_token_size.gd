class_name EdTokenSize
extends RefCounted
## interact-fix (wave 10, D4): corner handles of the single selected, unlocked token in the map editor (select tool and
## token tool) — the same gesture as Play's token handles (PlayItemTools.token_handles): drag a corner to change the
## token's size in half-cell steps (⇧ or snapping off: 0.05 cells), the aspect ratio is always kept; dragging past the
## centre flips the art (flip_h / flip_v). The token follows live through its node's scale, the document is written once
## on release = one undo step. ESC cancels.

const MIN_SIZE := 0.25
const MAX_SIZE := 12.0

var ed: MapEditorView
var _id := ""                    # token being resized
var _start: Dictionary = {}      # {size, flip_h, flip_v} at the press
var _corner := Vector2.ONE       # grabbed corner relative to the token centre (map px)
var _size := 1.0
var _flip := Vector2i.ONE


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed


func is_active() -> bool:
	return not _id.is_empty()


## The single selected token that may be resized ({} otherwise: none, several, locked, layer / group locked, or drawn so
## small that the corners would cover the disc — then a press on the token must still move it).
func token() -> Dictionary:
	var t := ed.single("token")
	if t.is_empty() or ed.is_locked("token", t) or _radius(t) < 12.0 * _px():
		return {}
	return t


func _px() -> float:
	return ed.view.get_px_size() * UI.scale


func _center(t: Dictionary) -> Vector2:
	return Store.v2(t.get("pos", [0, 0]))


func _radius(t: Dictionary) -> float:
	return Store.f(t.get("size", 1.0), 1.0) * ed.view.get_cell_px() * 0.5


## The four corner handles (map px) of token t: the square around its disc.
func corners(t: Dictionary) -> PackedVector2Array:
	var c := _center(t)
	var r := _radius(t)
	return PackedVector2Array([c + Vector2(-r, -r), c + Vector2(r, -r), c + Vector2(r, r), c + Vector2(-r, r)])


func hit(p: Vector2) -> bool:
	var t := token()
	if t.is_empty():
		return false
	for q: Vector2 in corners(t):
		if q.distance_to(p) <= 9.0 * _px():
			return true
	return false


## Start resizing the selected token when p is on one of its corners. True if the press was consumed.
func press(p: Vector2) -> bool:
	if not hit(p):
		return false
	var t := token()
	_id = str(t["id"])
	_start = {"size": Store.f(t.get("size", 1.0), 1.0), "flip_h": bool(t.get("flip_h", false)), "flip_v": bool(t.get("flip_v", false))}
	_size = float(_start["size"])
	_flip = Vector2i.ONE
	var c := _center(t)
	var best := Vector2.INF
	for q: Vector2 in corners(t):
		if best == Vector2.INF or q.distance_to(p) < best.distance_to(p):
			best = q
	_corner = best - c
	return true


## Uniform factor + flip of the pointer against the grabbed corner (the same maths as the scale handles).
func _factor(p: Vector2, c: Vector2) -> Dictionary:
	var l := p - c
	var den := maxf(0.0001, _corner.x * _corner.x + _corner.y * _corner.y)
	var f := (absf(l.x) * absf(_corner.x) + absf(l.y) * absf(_corner.y)) / den
	var fx := -1 if (l.x * _corner.x < 0.0 and absf(_corner.x) > 0.001) else 1
	var fy := -1 if (l.y * _corner.y < 0.0 and absf(_corner.y) > 0.001) else 1
	return {"f": f, "flip": Vector2i(fx, fy)}


func drag(p: Vector2, m: Dictionary) -> void:
	if _id.is_empty():
		return
	var t := ed.find("token", _id)
	if t.is_empty():
		_id = ""
		return
	var sf := _factor(p, _center(t))
	_flip = sf["flip"]
	var start := float(_start["size"])
	var sz := start * float(sf["f"])
	var fine := EdTool.mod(m, "shift") or not ed.snap_on
	sz = snappedf(sz, 0.05) if fine else maxf(0.5, snappedf(sz, 0.5))
	_size = clampf(sz, MIN_SIZE, MAX_SIZE)
	var n := ed.view.get_token_node(_id)
	if n != null:   # the art follows live; name / bars are never mirrored (MapToken.show_pose)
		n.show_pose(_size / maxf(0.01, start), _flip)
	ed.redraw()


## The changes of the running gesture ({} = nothing changed).
func changes() -> Dictionary:
	var ch := {}
	if _start.is_empty():
		return ch
	if not is_equal_approx(_size, float(_start["size"])):
		ch["size"] = _size
	if _flip.x < 0:
		ch["flip_h"] = not bool(_start["flip_h"])
	if _flip.y < 0:
		ch["flip_v"] = not bool(_start["flip_v"])
	return ch


## Finish: write size / flip once (one undo step). True when the token changed.
func release() -> bool:
	if _id.is_empty():
		return false
	var id := _id
	var ch := changes()
	_reset_node()
	_id = ""
	_start = {}
	if ch.is_empty():
		return false
	ed.edit(I18n.t("Resize token"), [{"kind": "token", "id": id}], func(t: Dictionary) -> void:
		for k: String in ch:
			t[k] = ch[k])
	return true


func cancel() -> bool:
	if _id.is_empty():
		return false
	_reset_node()
	_id = ""
	_start = {}
	ed.redraw()
	return true


func _reset_node() -> void:
	var n := ed.view.get_token_node(_id)
	if n != null:
		n.show_pose(1.0)


## Label shown at the grabbed corner while dragging: "1.5 cells ⇄".
func label() -> String:
	var num := String.num(_size, 2)
	if I18n.language == "de":
		num = num.replace(".", ",")
	return I18n.t("%s cells") % num + ("  ⇄" if _flip.x < 0 or _flip.y < 0 else "")


func draw(ci: MapDrawNode) -> void:
	var t := ed.find("token", _id) if not _id.is_empty() else token()
	if t.is_empty() or ed.view.is_player_preview():
		return
	var k := _px()
	var c := _center(t)
	var cs := corners(t)
	if not _id.is_empty():
		# the live square of the new size
		var r := _size * ed.view.get_cell_px() * 0.5
		cs = PackedVector2Array([c + Vector2(-r, -r), c + Vector2(r, -r), c + Vector2(r, r), c + Vector2(-r, r)])
		for i in 4:
			ci.draw_line(cs[i], cs[(i + 1) % 4], Color(AppTheme.ACCENT, 0.7), 1.2 * k, true)
	var col := AppTheme.ACCENT if not _id.is_empty() else Color.WHITE
	for q: Vector2 in cs:
		var r2 := 4.5 * k
		ci.draw_rect(Rect2(q - Vector2(r2, r2), Vector2(r2, r2) * 2.0), Color(0.07, 0.07, 0.09))
		ci.draw_rect(Rect2(q - Vector2(r2, r2) * 0.72, Vector2(r2, r2) * 1.44), col)
	if not _id.is_empty():
		var font := ThemeDB.fallback_font
		var fs := UI.s(13)
		var txt := label()
		var size := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var at := cs[2] + Vector2(14.0, 14.0) * k
		ci.draw_set_transform(at, 0.0, Vector2(ed.view.get_px_size(), ed.view.get_px_size()))
		ci.draw_rect(Rect2(-Vector2(UI.s(5), UI.s(3)), size + Vector2(UI.s(10), UI.s(6))), Color(0.07, 0.075, 0.095, 0.92))
		ci.draw_string(font, Vector2(0.0, font.get_ascent(fs)), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AppTheme.ACCENT)
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
