class_name EdTool
extends RefCounted
## Base class of a map editor tool. Tools get plain map-space positions plus a modifier
## dictionary {shift, cmd, alt, double} — so tests can drive them without real input events.
## Mouse motion is delivered at most once per frame by the editor.

var ed: MapEditorView
var view: MapView
var id := ""


func setup(p_ed: MapEditorView, p_id: String) -> void:
	ed = p_ed
	view = p_ed.view
	id = p_id
	_init_tool()


func _init_tool() -> void:
	pass


func doc() -> Dictionary:
	return ed.doc


func activate() -> void:
	pass


func deactivate() -> void:
	cancel()


func on_press(_p: Vector2, _m: Dictionary) -> void:
	pass


## Hover and drag (the left button state is the tool's own business).
func on_move(_p: Vector2, _m: Dictionary) -> void:
	pass


func on_release(_p: Vector2, _m: Dictionary) -> void:
	pass


## Right click without drag. Return true if consumed (otherwise the editor shows a context menu).
func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	return false


func on_key(_e: InputEventKey, _m: Dictionary) -> bool:
	return false


## Wheel with Alt / Shift held over the map (dir = +1 up / -1 down). True if consumed.
func on_wheel(_dir: int, _m: Dictionary) -> bool:
	return false


## ESC. True if an operation in progress was cancelled.
func cancel() -> bool:
	return false


## Cancel only a gesture in progress (⌘Z / redo), keeping an armed state such as the chosen
## asset or stamp. Default: the same as cancel().
func cancel_gesture() -> bool:
	return cancel()


## ⌘Z while a gesture is in progress: take back its last step (e.g. the last point of a path).
## True if consumed; otherwise the editor cancels the gesture / undoes the last action.
func undo_step() -> bool:
	return false


## Build the tool options into `box` (called on activation).
func build_options(_box: VBoxContainer) -> void:
	pass


func hint() -> String:
	return ""


## Tool gizmos, drawn in map space on the GM overlay.
func draw(_ci: MapDrawNode) -> void:
	pass


## An asset was chosen in the asset palette. True if this tool uses it.
func accept_asset(_item: Dictionary) -> bool:
	return false


## Place the tool's current template at a map position (drag & drop). Returns the new item id.
func place_at(_p: Vector2) -> String:
	return ""


func on_doc_changed() -> void:
	pass


func on_selection_changed() -> void:
	pass

# ================================================================ helpers

static func mod(m: Dictionary, key: String) -> bool:
	return bool(m.get(key, false))


## Map px per logical screen px (use for gizmo sizes: `8 * px()` = 8 logical px on screen).
func px() -> float:
	return view.get_px_size() * UI.scale


func cell() -> float:
	return view.get_cell_px()


func redraw() -> void:
	ed.redraw()


func draw_handle(ci: CanvasItem, p: Vector2, color: Color = AppTheme.ACCENT, radius: float = 4.5, square: bool = false) -> void:
	var r := radius * px()
	if square:
		ci.draw_rect(Rect2(p - Vector2(r, r), Vector2(r, r) * 2.0), Color(0.07, 0.07, 0.09))
		ci.draw_rect(Rect2(p - Vector2(r, r) * 0.72, Vector2(r, r) * 1.44), color)
	else:
		ci.draw_circle(p, r, Color(0.07, 0.07, 0.09))
		ci.draw_circle(p, r * 0.72, color)


func draw_path(ci: CanvasItem, points: PackedVector2Array, color: Color, width: float = 2.0, closed: bool = false) -> void:
	if points.size() < 2:
		return
	var pl := points.duplicate()
	if closed and points.size() > 2:
		pl.append(points[0])
	ci.draw_polyline(pl, color, width * px(), true)


func draw_dashed(ci: CanvasItem, a: Vector2, b: Vector2, color: Color, width: float = 1.5, dash: float = 6.0) -> void:
	if a.distance_to(b) > 0.01:
		ci.draw_dashed_line(a, b, color, width * px(), dash * px())


func draw_dashed_rect(ci: CanvasItem, r: Rect2, color: Color, width: float = 1.5) -> void:
	var c := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		draw_dashed(ci, c[i], c[(i + 1) % 4], color, width)


func fill_poly(ci: CanvasItem, points: PackedVector2Array, color: Color) -> void:
	if points.size() >= 3 and not Geometry2D.triangulate_polygon(points).is_empty():
		ci.draw_colored_polygon(points, color)


## Text pill at a map position, rendered at screen resolution regardless of the zoom.
func draw_label(ci: CanvasItem, p: Vector2, text: String, color: Color = AppTheme.TEXT, offset: Vector2 = Vector2(12, -12)) -> void:
	if text.is_empty():
		return
	var font := ThemeDB.fallback_font
	var fs := UI.s(13)
	var k := view.get_px_size()
	var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := Vector2(UI.s(6), UI.s(3))
	var box := Rect2(Vector2.ZERO, size + pad * 2.0)
	var at := p + offset * px()
	# mapgap-fix: a long label near the right / top edge of the view flips to the other side of the point
	var vr: Rect2 = view.get_view_rect()
	if vr.size.x > 0.0:
		if at.x + box.size.x * k > vr.end.x and p.x - offset.x * px() - box.size.x * k >= vr.position.x:
			at.x = p.x - offset.x * px() - box.size.x * k
		if at.y < vr.position.y:
			at.y = p.y + absf(offset.y) * px()
	ci.draw_set_transform(at, 0.0, Vector2(k, k))
	ci.draw_style_box(_label_box(), box)
	ci.draw_string(font, pad + Vector2(0, font.get_ascent(fs)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


static var _lbl_box: StyleBoxFlat

static func _label_box() -> StyleBoxFlat:
	if _lbl_box == null:
		_lbl_box = StyleBoxFlat.new()
		_lbl_box.bg_color = Color(0.07, 0.075, 0.095, 0.92)
		_lbl_box.border_color = Color(1, 1, 1, 0.16)
		_lbl_box.set_border_width_all(maxi(1, UI.s(1)))
		_lbl_box.set_corner_radius_all(UI.s(5))
	return _lbl_box


## Section header + content helpers for option panels.
func opt_title(box: VBoxContainer, text: String) -> void:
	if box.get_child_count() > 0:
		var gap := Control.new()
		gap.custom_minimum_size.y = UI.s(4)
		box.add_child(gap)
	box.add_child(UI.label(text.to_upper(), "Small"))


func opt_note(box: VBoxContainer, text: String) -> Label:
	var l := UI.muted(text, true)
	l.theme_type_variation = "Small"
	box.add_child(l)
	return l


## Radio chips bound to a property of this tool (calls on_change after setting it).
func opt_chips(box: Control, prop: String, items: Array, on_change: Callable = Callable()) -> HFlowContainer:
	var group := ButtonGroup.new()
	var flow := UI.flow([], 4)
	for it: Array in items:
		var b := UI.chip(str(it[0]), get(prop) == it[1])
		b.button_group = group
		if it.size() > 2:
			b.tooltip_text = str(it[2])
		var value: Variant = it[1]
		b.pressed.connect(func() -> void:
			set(prop, value)
			if on_change.is_valid():
				on_change.call()
			redraw()
			ed.refresh_hint())
		flow.add_child(b)
	box.add_child(flow)
	return flow


## Form bound to the single selected item of `kind` (undoable edits) or, when nothing of that
## kind is selected, to the tool's template for new items. Edits always update the template
## too, so the next placed item inherits the last used settings.
func bound_form(kind: String, template: Dictionary, action: String, on_change: Callable = Callable()) -> EdForm:
	var f := EdForm.new()
	f.getter = func(path: String) -> Variant:
		var it := ed.single(kind)
		return EdForm.get_value(it if not it.is_empty() else template, path)
	f.setter = func(path: String, value: Variant) -> void:
		var it := ed.single(kind)
		if not it.is_empty():
			ed.edit(action, [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void:
				EdForm.set_value(d, path, value.duplicate(true) if (value is Array or value is Dictionary) else value), kind + ":" + path)
		EdForm.set_value(template, path, value.duplicate(true) if (value is Array or value is Dictionary) else value)
		if on_change.is_valid():
			on_change.call(path)
		redraw()
	return f


## Form bound to a document section (doc.terrain, doc.cave, …): every edit is an undoable
## section change, rapid edits of one field merge into one undo step.
func section_form(key: String, action_label: String, on_change: Callable = Callable()) -> EdForm:
	var f := EdForm.new()
	f.getter = func(path: String) -> Variant: return EdForm.get_value(doc().get(key, {}), path)
	f.setter = func(path: String, value: Variant) -> void:
		ed.edit_section(action_label, key, func() -> void:
			EdForm.set_value(doc()[key], path, value.duplicate(true) if (value is Array or value is Dictionary) else value), "sec:" + key + ":" + path)
		if on_change.is_valid():
			on_change.call(path)
		redraw()
	return f
