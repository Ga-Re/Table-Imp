extends EdTool
## Zeichnen (P): freehand, line, rectangle, ellipse, polygon and text annotations with stroke /
## fill / width / font size, on a chosen layer, optionally GM-only. Clicking an existing drawing
## with Cmd held selects it (the options then edit that drawing).

var shape := "freehand"           # freehand | line | rect | ellipse | polygon | text
var template: Dictionary = {}
var _id := ""                     # drawing being dragged out
var _a := Vector2.ZERO
var _pts := PackedVector2Array()
var _cur := Vector2.ZERO
var _moving := false
var _form: EdForm
var _head: Label


func _init_tool() -> void:
	template = Model.drawing()
	for k in ["id", "points", "kind", "text"]:
		template.erase(k)
	template["stroke"] = "#e0a84a"
	template["layer"] = ""


func activate() -> void:
	ed.fix_layer(template, "drawing")


func hint() -> String:
	match shape:
		"polygon":
			if not _pts.is_empty():
				return I18n.t("Click: next corner · Enter / double click / right click or the first point: close · ⌫ last corner · ESC discards")
			return I18n.t("Click to set the corners of the polygon · ⌘click selects an existing drawing")
		"text":
			return I18n.t("Click to place a text · ⌘click selects an existing drawing")
		"freehand":
			return I18n.t("Drag to draw freehand · ⌘click selects an existing drawing · ESC cancels")
	return I18n.t("Drag to draw the shape · ⇧ without snapping · ⌘click selects an existing drawing · ESC cancels")


func _make(kind: String, points: PackedVector2Array) -> Dictionary:
	var d := Model.drawing(kind)
	for k: String in template:
		d[k] = template[k]
	ed.fix_layer(d, "drawing")
	EdOps.set_pts(d, points)
	return d


## Add a finished drawing (public for tests). Returns its id, "" if degenerate.
func add_shape(kind: String, points: PackedVector2Array, text: String = "") -> String:
	var need := {"text": 1, "polygon": 3}.get(kind, 2) as int
	if points.size() < need or (kind == "text" and text.strip_edges().is_empty()):
		return ""
	if kind != "text" and kind != "freehand" and EdOps.polyline_length(points) < 1.0:
		return ""
	var d := _make(kind, points)
	d["text"] = text
	ed.add_items(I18n.t("Place text") if kind == "text" else I18n.t("Draw"), [{"kind": "drawing", "item": d}])
	return str(d["id"])


## Ramer–Douglas–Peucker simplification for freehand strokes.
static func simplify(points: PackedVector2Array, eps: float) -> PackedVector2Array:
	if points.size() < 3:
		return points
	var keep := PackedByteArray()
	keep.resize(points.size())
	keep[0] = 1
	keep[points.size() - 1] = 1
	var stack: Array = [[0, points.size() - 1]]
	while not stack.is_empty():
		var seg: Array = stack.pop_back()
		var a: int = seg[0]
		var b: int = seg[1]
		var best := -1
		var bd := eps
		for i in range(a + 1, b):
			var d := MapGeo.dist_to_segment(points[i], points[a], points[b])
			if d > bd:
				bd = d
				best = i
		if best >= 0:
			keep[best] = 1
			stack.append([a, best])
			stack.append([best, b])
	var out := PackedVector2Array()
	for i in points.size():
		if keep[i] == 1:
			out.append(points[i])
	return out


func on_press(p: Vector2, m: Dictionary) -> void:
	if mod(m, "cmd") and _pts.is_empty():
		var hit := view.pick_first(p, ["drawing"])
		if hit.is_empty():
			ed.clear_selection()
		else:
			ed.select([hit])
			_moving = ed.begin_move(p)
		return
	var q := ed.snap(p, m)
	match shape:
		"text":
			if App.is_headless():
				return
			UI.prompt(ed, I18n.t("Text on the map"), I18n.t("Text"), "", func(t: String) -> void: add_shape("text", PackedVector2Array([q]), t))
		"polygon":
			if _pts.size() >= 3 and q.distance_to(_pts[0]) <= 9.0 * px():
				_finish_polygon()
				return
			if _pts.is_empty() or q.distance_to(_pts[_pts.size() - 1]) > 0.5:
				_pts.append(q)
			if mod(m, "double") and _pts.size() >= 3:
				_finish_polygon()
			ed.refresh_hint()
		_:
			ed.clear_selection()
			_a = p if shape == "freehand" else q
			var d := _make(shape, PackedVector2Array([_a, _a]))
			ed.hist.begin(I18n.t("Draw"))
			ed.add_items(I18n.t("Draw"), [{"kind": "drawing", "item": d}], false)
			_id = str(d["id"])
			_pts = PackedVector2Array([_a])


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = ed.snap(p, m)
	if _moving:
		ed.update_move(p, m)
		return
	if _id.is_empty():
		redraw()
		return
	var d := ed.find("drawing", _id)
	if d.is_empty():
		return
	if shape == "freehand":
		if p.distance_to(_pts[_pts.size() - 1]) < 2.0 * px():
			return
		_pts.append(p)
		EdOps.set_pts(d, _pts)
	else:
		EdOps.set_pts(d, PackedVector2Array([_a, _cur]))
	view.update_item("drawing", _id)


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _moving:
		_moving = false
		ed.end_move(true)
		return
	if _id.is_empty():
		return
	var id := _id
	_id = ""
	var d := ed.find("drawing", id)
	var points := EdOps.pts(d)
	if shape == "freehand":
		points = simplify(_pts, 1.2 * px())
		EdOps.set_pts(d, points)
		view.update_item("drawing", id)
	_pts = PackedVector2Array()
	if points.size() < 2 or (shape != "freehand" and points[0].distance_to(points[points.size() - 1]) < 2.0 * px()):
		ed.hist.rollback()
		return
	ed.hist.commit()


func _finish_polygon() -> void:
	var points := EdOps.dedupe(_pts, true)
	_pts = PackedVector2Array()
	add_shape("polygon", points)
	ed.refresh_hint()


func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	if shape == "polygon" and not _pts.is_empty():
		_finish_polygon()
		return true
	return false


func on_key(e: InputEventKey, _m: Dictionary) -> bool:
	if shape != "polygon" or _pts.is_empty() or not _id.is_empty():
		return false
	if e.keycode == KEY_ENTER or e.keycode == KEY_KP_ENTER:
		_finish_polygon()
		return true
	if e.keycode == KEY_BACKSPACE or e.keycode == KEY_DELETE:
		_pts.remove_at(_pts.size() - 1)
		ed.refresh_hint()
		return true
	return false


func cancel() -> bool:
	if _moving:
		_moving = false
		ed.end_move(false)
		return true
	if not _id.is_empty():
		_id = ""
		_pts = PackedVector2Array()
		ed.hist.rollback()
		return true
	if not _pts.is_empty():
		_pts = PackedVector2Array()
		ed.refresh_hint()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	var col := Store.color(template.get("stroke", "#e0a84a"))
	if shape == "polygon" and not _pts.is_empty() and _id.is_empty():
		var pl := _pts.duplicate()
		pl.append(_cur)
		var fill := Store.color(template.get("fill", "#00000000"), Color.TRANSPARENT)
		if fill.a > 0.02:
			fill_poly(ci, pl, fill)
		ci.draw_polyline(pl, col, maxf(1.0 * px(), Store.f(template.get("stroke_width", 4.0), 4.0)), true)
		draw_dashed(ci, _cur, _pts[0], Color(col, 0.6))
		for q in _pts:
			draw_handle(ci, q, col, 3.5)
	elif _id.is_empty() and shape != "freehand":
		draw_handle(ci, _cur, col, 3.0)

# ---------------------------------------------------------------- options

func on_selection_changed() -> void:
	_refresh()


func on_doc_changed() -> void:
	_refresh()


func _refresh() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()
		_head.text = (I18n.t("Selected drawing") if not ed.single("drawing").is_empty() else I18n.t("Pen")).to_upper()


func _set_stroke(c: String) -> void:
	if _form != null and is_instance_valid(_form):
		_form.setter.call("stroke", c)
		_form.refresh()


func build_options(box: VBoxContainer) -> void:
	opt_title(box, I18n.t("Shape"))
	opt_chips(box, "shape", EdOps.tr_items(EdForms.DRAW_KINDS), func() -> void: cancel())
	_form = bound_form("drawing", template, I18n.t("Change drawing"))
	_head = _form.title(I18n.t("Pen"))
	EdForms.drawing(_form, ed.layer_items(["drawing"]))
	_form.text(I18n.t("Text"), "text", I18n.t("text drawings only"))
	box.add_child(_form)
	var sw := UI.flow([], 4)
	for c: String in ["#ffffff", "#000000", "#e0a84a", "#e5484d", "#46a758", "#5b9dff", "#c39bff"]:
		var b := UI.button("", "", _set_stroke.bind(c), "Flat", I18n.t("Stroke colour"))
		b.icon = UI.disc_texture(UI.s(16), Color(c))
		sw.add_child(b)
	box.add_child(sw)
	opt_note(box, I18n.t("Players do not see drawings on the “GM only” layer or with “Visible to the GM only”. ⌘click selects a drawing so you can move it."))
	_refresh()
