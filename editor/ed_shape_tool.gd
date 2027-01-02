class_name EdShapeTool
extends EdTool
## Shared behaviour of the tools that draw geometry items of the wave 3 kinds (path, floor shape,
## water, roof, building): one gesture state machine with live preview, snapping, ESC / Enter /
## double click, and node editing of the selected item afterwards.
##
## Shapes (`shape`):
##   rect / ellipse   press – drag – release (two opposite corners)
##   polygon / path   click per point; Enter, double click, right click or a click on the first
##                    point finishes; ⌫ / ⌘Z removes the last point; ESC discards. In "path" mode
##                    pressing and dragging draws freehand (simplified on release).
##   stroke           brush stroke: press – drag – release
## The item under construction lives in the document inside an open undo transaction, so the
## real renderer shows the preview and the whole gesture is exactly one undo step.
##
## With one item of the tool's kind selected: drag a handle to move a node (rect / ellipse: resize
## by the corners), double click the outline to insert a node, ⌥click / right click / ⌫ on a
## node deletes it, drag the body to move the item. ⌘click selects another item.

var kind := "shape"               # MapItems kind created / edited by this tool
var shape := "rect"               # current drawing mode
var template: Dictionary = {}     # settings for new items (also updated when a selected item is edited)

var _id := ""                     # item under construction
var _pts := PackedVector2Array()  # its fixed points
var _a := Vector2.ZERO
var _cur := Vector2.ZERO
var _press := Vector2.ZERO
var _held := false
var _drag := false                # rect / ellipse / stroke drag
var _free := false                # path: freehand drag running
var _free_from := 0
var _moving := false
var _node := -1                   # dragged handle
var _node_orig: Dictionary = {}
var _active_node := -1            # last touched handle (⌫ deletes it)
var _form: EdForm
var _head: Label
var _actions: Control
var _actions_fold: Collapsible

# ================================================================ to override

func _init_tool() -> void:
	template = MapItems.create(kind)
	for k in ["id", "points", "group", "name"]:
		template.erase(k)
	template.merge(EdTexturePalette.recall(id, template), true)


## Undo label of a finished gesture.
func action() -> String:
	return I18n.t("Draw")


func min_points(shape_kind: String) -> int:
	match shape_kind:
		"polygon":
			return 3
		"stroke":
			return 1
	return 2


## A new item of this tool from the template (not yet in the document).
func make_item(shape_kind: String, points: PackedVector2Array) -> Dictionary:
	var d := MapItems.create(kind)
	for k: String in template:
		var v: Variant = template[k]
		d[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
	if kind != "path":
		d["kind"] = shape_kind
	ed.fix_layer(d, kind)
	MapItems.set_points(d, points)
	return d


## The gesture is complete: `d` is the finished item (in the document, transaction still open).
func finalize(d: Dictionary) -> void:
	ed.hist.commit()
	ed.select([{"kind": kind, "id": str(d["id"])}])


# ---------------------------------------------------------------- iso-fix: boxes on the floor

## On iso maps a rectangle / ellipse of the floor, building, roof and water tools is drawn on the GROUND plane like the
## room tool (tool_room.room_outline): a rectangle follows the diamond lattice, an ellipse lies on the floor. Such a box
## is stored as a POLYGON (box items are axis-aligned on the screen); a roof becomes a flat roof (gable / hip need a
## screen rectangle). Square / hex maps unchanged.
func iso_box(shape_kind: String) -> bool:
	return shape_kind in ["rect", "ellipse"] and kind in ["shape", "water", "roof"] and MapGeo.grid_type(doc().get("grid", {})) == "iso"


## The floor outline (map px) of a rect / ellipse dragged from a to b on an iso map (see iso_box).
func box_outline(shape_kind: String, a: Vector2, b: Vector2) -> PackedVector2Array:
	var g: Dictionary = doc()["grid"]
	return MapGeo.from_ground_poly(EdOps.room_points(shape_kind, MapGeo.to_ground(a, g), MapGeo.to_ground(b, g), 32), g)


# The item for a gesture / add_shape: an iso box becomes a polygon item of its floor outline.
func _item_for(shape_kind: String, points: PackedVector2Array) -> Dictionary:
	if iso_box(shape_kind) and points.size() >= 2:
		var d := make_item("polygon", box_outline(shape_kind, points[0], points[1]))
		if kind == "water":
			d["smooth"] = 0.0   # like a water rectangle: sharp corners
		return d
	return make_item(shape_kind, points)


# The points stored for the gesture's fixed points `pts` (an iso box: its floor outline).
func _shown(pts: PackedVector2Array) -> PackedVector2Array:
	if iso_box(shape) and pts.size() >= 2:
		return box_outline(shape, pts[0], pts[1])
	return pts


## What a ⌘click on a hit selects (the building tool selects the whole group).
func select_entries(hit: Dictionary) -> Array:
	return [hit]

# ================================================================ public API (tests, other tools)

## Add a finished item directly. Returns its id ("" if the geometry is degenerate).
func add_shape(shape_kind: String, points: PackedVector2Array, extra: Dictionary = {}) -> String:
	if not _valid(shape_kind, points):
		return ""
	cancel()
	var d := _item_for(shape_kind, points)
	d.merge(extra, true)
	ed.hist.begin(action())
	ed.add_items(action(), [{"kind": kind, "item": d}], false)
	finalize(d)
	return str(d["id"])


func _valid(shape_kind: String, points: PackedVector2Array) -> bool:
	if points.size() < min_points(shape_kind):
		return false
	if shape_kind in ["rect", "ellipse"]:
		var s := (points[1] - points[0]).abs()
		if iso_box(shape_kind):   # iso-fix: the size on the floor
			var g: Dictionary = doc()["grid"]
			s = (MapGeo.to_ground(points[1], g) - MapGeo.to_ground(points[0], g)).abs()
		return s.x >= 1.0 and s.y >= 1.0
	if shape_kind == "stroke":
		return true
	return EdOps.polyline_length(points) >= 1.0


func is_drawing() -> bool:
	return not _id.is_empty()


## The single selected item of this tool's kind ({} if none).
func edit_item() -> Dictionary:
	return ed.single(kind)


## Control handles of an item: its points, or the 4 (rotated) corners of a rect / ellipse.
func handles(it: Dictionary) -> PackedVector2Array:
	if MapItems.is_box(kind, it):
		var r := MapItems.box(it)
		var c := r.get_center()
		var xf := Transform2D(deg_to_rad(Store.f(it.get("rotation", 0.0))), Vector2.ZERO)
		var out := PackedVector2Array()
		for q: Vector2 in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
			out.append(c + xf * (q - c))
		return out
	return MapItems.points(it)


func node_at(it: Dictionary, p: Vector2) -> int:
	var h := handles(it)
	var best := -1
	var bd := 9.0 * px()
	for i in h.size():
		var d := h[i].distance_to(p)
		if d <= bd:
			bd = d
			best = i
	return best


## Move handle `n` of the selected item to `q` (one undo step). Rect / ellipse: the opposite
## corner stays where it is.
func move_node(n: int, q: Vector2) -> bool:
	var it := edit_item()
	if it.is_empty() or n < 0 or n >= handles(it).size():
		return false
	var orig: Dictionary = it.duplicate(true)
	ed.edit(I18n.t("Move point"), [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void: _apply_node(d, orig, n, q))
	return true


func _apply_node(d: Dictionary, orig: Dictionary, n: int, q: Vector2) -> void:
	if MapItems.is_box(kind, orig):
		var h := handles(orig)
		var fixed := h[(n + 2) % 4]
		var c := (fixed + q) * 0.5
		var half := (Transform2D(-deg_to_rad(Store.f(orig.get("rotation", 0.0))), Vector2.ZERO) * (q - fixed)).abs() * 0.5
		half = half.max(Vector2(0.5, 0.5))
		MapItems.set_points(d, PackedVector2Array([c - half, c + half]))
	else:
		var p := MapItems.points(orig)
		if n < p.size():
			p[n] = q
			MapItems.set_points(d, p)


## Delete a control point of the selected item. False if it would become degenerate.
func delete_node(n: int) -> bool:
	var it := edit_item()
	if it.is_empty() or MapItems.is_box(kind, it):
		return false
	var p := MapItems.points(it)
	var need := 2 if (kind == "path" or str(it.get("kind", "")) == "stroke") else 3
	if n < 0 or n >= p.size() or p.size() <= need:
		return false
	p.remove_at(n)
	ed.edit(I18n.t("Delete point"), [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void: MapItems.set_points(d, p))
	_active_node = -1
	return true


## Insert a control point on the nearest segment of the selected item. Returns its index.
func insert_node(q: Vector2) -> int:
	var it := edit_item()
	if it.is_empty() or MapItems.is_box(kind, it):
		return -1
	var holder := [-1]
	ed.edit(I18n.t("Insert point"), [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void: holder[0] = MapItems.insert_point(kind, d, q))
	_active_node = int(holder[0])
	return _active_node


## Turn the selected rect / ellipse into a polygon so that its nodes can be edited.
func to_polygon() -> bool:
	var it := edit_item()
	if it.is_empty() or not MapItems.is_box(kind, it):
		return false
	var c := cell()
	ed.edit(I18n.t("Convert to polygon"), [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void:
		MapItems.to_polygon(kind, d, c)
		if kind == "roof":
			d["style"] = "flat")
	ed.rebuild_options()
	return true

# ================================================================ gesture

func _ensure_open() -> void:
	if not ed.hist.is_open():
		# another edit closed our transaction (layer toggle, …): continue in a new one
		ed.hist.begin(action())
		ed.hist.touch(kind, _id)


func _begin_item(shape_kind: String, points: PackedVector2Array) -> void:
	var d := _item_for(shape_kind, points)
	ed.clear_selection()
	ed.hist.begin(action())
	ed.add_items(action(), [{"kind": kind, "item": d}], false)
	_id = str(d["id"])


func _set_points(points: PackedVector2Array) -> void:
	var d := ed.find(kind, _id)
	if d.is_empty():
		return
	_ensure_open()
	MapItems.set_points(d, points)
	view.update_item(kind, _id)
	redraw()


func _reset() -> void:
	_id = ""
	_pts = PackedVector2Array()
	_drag = false
	_free = false
	_held = false


## Finish the running gesture. False (and discarded) if the geometry is degenerate.
func finish() -> bool:
	if _id.is_empty():
		return false
	var d := ed.find(kind, _id)
	var sk := shape
	if d.is_empty() or not _valid(sk, _pts):
		cancel()
		return false
	_ensure_open()
	MapItems.set_points(d, _shown(_pts))
	view.update_item(kind, _id)
	_reset()
	finalize(d)
	ed.refresh_hint()
	return true


func _remove_last() -> void:
	if _pts.size() <= 1:
		cancel()
		return
	_pts.remove_at(_pts.size() - 1)
	var pv := _pts.duplicate()
	pv.append(_cur)
	_set_points(pv)
	ed.refresh_hint()


func on_press(p: Vector2, m: Dictionary) -> void:
	_press = p
	_held = true
	var q := ed.snap(p, m)
	_cur = q
	if not _id.is_empty():
		_click_point(q, m)
		return
	if mod(m, "cmd"):
		var hit := view.pick_first(p, [kind])
		if hit.is_empty():
			ed.clear_selection()
		else:
			ed.select(select_entries(hit))
			_moving = ed.begin_move(p)
		return
	var it := edit_item()
	if not it.is_empty():
		var n := node_at(it, p)
		if n >= 0:
			if mod(m, "alt"):
				delete_node(n)
				return
			_active_node = n
			_node = n
			_node_orig = it.duplicate(true)
			ed.hist.begin(I18n.t("Move point"))
			ed.hist.touch(kind, str(it["id"]))
			return
		var on_body := MapItems.hit(kind, it, p, cell(), 5.0 * px())
		if on_body and mod(m, "double") and not MapItems.is_box(kind, it):
			insert_node(q)
			return
		if on_body and not ed.is_locked(kind, it):
			_moving = ed.begin_move(p)
			return
		ed.clear_selection()
	_active_node = -1
	match shape:
		"rect", "ellipse":
			_a = q
			_pts = PackedVector2Array([q, q])
			_begin_item(shape, _pts)
			_drag = true
		"stroke":
			_pts = PackedVector2Array([p])
			_begin_item("stroke", _pts)
			_drag = true
		_:
			_pts = PackedVector2Array([q])
			_begin_item(shape, _pts)
	ed.refresh_hint()


func _click_point(q: Vector2, m: Dictionary) -> void:
	if not shape in ["polygon", "path"]:
		return
	if _pts.size() >= 3 and q.distance_to(_pts[0]) <= 9.0 * px():
		if kind == "path":
			var d := ed.find(kind, _id)
			if not d.is_empty():
				_ensure_open()
				d["closed"] = true
		finish()
		return
	if _pts.is_empty() or q.distance_to(_pts[_pts.size() - 1]) > 0.5:
		_pts.append(q)
	if mod(m, "double") and _pts.size() >= min_points(shape):
		finish()
		return
	_free_from = _pts.size()
	_set_points(_pts)
	ed.refresh_hint()


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = ed.snap(p, m)
	if _moving:
		ed.update_move(p, m)
		return
	if _node >= 0:
		var it := edit_item()
		if not it.is_empty():
			_apply_node(it, _node_orig, _node, _cur)
			view.update_item(kind, str(it["id"]))
		redraw()
		return
	if _id.is_empty():
		redraw()
		return
	match shape:
		"rect", "ellipse":
			if _drag:
				_pts = PackedVector2Array([_a, _cur])
				_set_points(_shown(_pts))
		"stroke":
			if _drag and p.distance_to(_pts[_pts.size() - 1]) >= maxf(3.0 * px(), cell() * 0.08):
				_pts.append(p)
				_set_points(_pts)
		_:
			if shape == "path" and _held and (_free or p.distance_to(_press) > 7.0 * px()):
				# press + drag: freehand
				_free = true
				if p.distance_to(_pts[_pts.size() - 1]) >= maxf(4.0 * px(), cell() * 0.12):
					_pts.append(p)
				_set_points(_pts)
				return
			var pv := _pts.duplicate()
			pv.append(_cur)
			_set_points(pv)


func on_release(_p: Vector2, _m: Dictionary) -> void:
	_held = false
	if _moving:
		_moving = false
		ed.end_move(true)
		return
	if _node >= 0:
		var it := edit_item()
		_node = -1
		if not it.is_empty():
			view.update_item(kind, str(it["id"]))
		ed.hist.commit()
		return
	if _id.is_empty():
		return
	match shape:
		"rect", "ellipse":
			if _drag:
				_drag = false
				finish()
		"stroke":
			if _drag:
				_drag = false
				if _pts.size() > 2:
					_pts = MapContour.simplify(_pts, cell() * 0.06, false)
				finish()
		"path":
			if _free:
				_free = false
				var head := _pts.slice(0, maxi(0, _free_from - 1))
				var tail := _pts.slice(maxi(0, _free_from - 1))
				if tail.size() > 2:
					tail = MapContour.simplify(tail, cell() * 0.1, false)
				_pts = head + tail
				_set_points(_pts)
				ed.refresh_hint()


func on_right_click(p: Vector2, _m: Dictionary) -> bool:
	if not _id.is_empty():
		if shape in ["polygon", "path"]:
			finish()
		return true
	var it := edit_item()
	if not it.is_empty():
		var n := node_at(it, p)
		if n >= 0:
			delete_node(n)
			return true
	return false


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if mod(m, "cmd"):
		return false
	match e.keycode:
		KEY_ENTER, KEY_KP_ENTER:
			if not _id.is_empty():
				finish()
				return true
		KEY_BACKSPACE, KEY_DELETE:
			if not _id.is_empty():
				if shape in ["polygon", "path"]:
					_remove_last()
				else:
					cancel()
				return true
			if _active_node >= 0 and not edit_item().is_empty() and delete_node(_active_node):
				return true
	return false


func undo_step() -> bool:
	if not _id.is_empty() and shape in ["polygon", "path"] and _pts.size() > 1:
		_remove_last()
		return true
	return false


func cancel() -> bool:
	if _moving:
		_moving = false
		ed.end_move(false)
		return true
	if _node >= 0:
		_node = -1
		ed.hist.rollback()
		return true
	if _id.is_empty():
		return false
	var gone := _id
	_reset()
	if ed.hist.is_open():
		ed.hist.rollback()
	elif not ed.find(kind, gone).is_empty():
		ed.remove_items(action(), [{"kind": kind, "id": gone}])
	ed.refresh_hint()
	redraw()
	return true


## Leaving the tool keeps a path / polygon that is already complete instead of throwing it away.
func deactivate() -> void:
	if not _id.is_empty() and shape in ["polygon", "path"] and _valid(shape, _pts):
		finish()
	else:
		cancel()
	view.mouse_default_cursor_shape = Control.CURSOR_ARROW

# ================================================================ hints / drawing

func hint() -> String:
	if not _id.is_empty():
		match shape:
			"polygon":
				return I18n.t("Click: next corner · Enter / double click / right click or the first point: finish · ⌫ removes the last corner · ESC discards")
			"path":
				return I18n.t("Click: next point · drag: freehand · Enter / double click / right click: finish · click the first point: close the loop · ⌫ last point · ESC discards")
		return I18n.t("Release to finish · ⇧ without snapping · ESC discards")
	if not edit_item().is_empty():
		return I18n.t("Drag a handle to reshape · double click the outline: insert a point · ⌥click / right click a point: delete · drag the body to move · click elsewhere: draw a new one")
	match shape:
		"polygon":
			return I18n.t("Click to set the corners · ⇧ without snapping · ⌘click selects an existing one")
		"path":
			return I18n.t("Click to set points (or drag to draw freehand) · ⇧ without snapping · ⌘click selects an existing one")
		"stroke":
			return I18n.t("Drag to paint · ⌘click selects an existing one")
	return I18n.t("Drag to draw the shape · ⇧ without snapping · ⌘click selects an existing one")


func draw(ci: MapDrawNode) -> void:
	var acc := AppTheme.ACCENT
	if not _id.is_empty():
		match shape:
			"rect", "ellipse":
				if iso_box(shape):   # iso-fix: the floor box (a parallelogram along the diamonds), sizes in floor cells
					var g: Dictionary = doc()["grid"]
					var gs := (MapGeo.to_ground(_cur, g) - MapGeo.to_ground(_a, g)).abs()
					var ob := box_outline("rect", _a, _cur)
					for i in ob.size():
						draw_dashed(ci, ob[i], ob[(i + 1) % ob.size()], Color(acc, 0.8), 1.2)
					draw_label(ci, _cur, "%s × %s" % [EdOps.num(gs.x / cell(), 0.05), EdOps.num(gs.y / cell(), 0.05)])
				else:
					var r := Rect2(_a, _cur - _a).abs()
					draw_dashed_rect(ci, r, Color(acc, 0.8), 1.2)
					draw_label(ci, _cur, "%s × %s" % [EdOps.num(r.size.x / cell(), 0.05), EdOps.num(r.size.y / cell(), 0.05)])
			"polygon", "path":
				var pv := _pts.duplicate()
				if not _free:
					pv.append(_cur)
				draw_path(ci, pv, Color(acc, 0.75), 1.2, false)
				if shape == "polygon" and pv.size() > 2:
					draw_dashed(ci, pv[pv.size() - 1], pv[0], Color(acc, 0.6), 1.2)
				if not _free:
					for i in _pts.size():
						draw_handle(ci, _pts[i], Color.WHITE if i > 0 else acc, 4.0)
				if _pts.size() >= 3 and _cur.distance_to(_pts[0]) <= 9.0 * px():
					ci.draw_arc(_pts[0], 9.0 * px(), 0.0, TAU, 32, acc, 1.6 * px(), true)
		return
	var it := edit_item()
	if not it.is_empty() and not _moving:
		var h := handles(it)
		if MapItems.is_box(kind, it):
			draw_path(ci, h, Color(acc, 0.7), 1.2, true)
		elif h.size() >= 2:
			var closed := bool(it.get("closed", false)) if kind == "path" else str(it.get("kind", "")) == "polygon"
			draw_path(ci, h, Color(acc, 0.55), 1.0, closed)
		for i in h.size():
			draw_handle(ci, h[i], acc if i == _active_node else Color.WHITE, 4.5, MapItems.is_box(kind, it))
	elif shape != "stroke" and view.get_view_rect().has_point(_cur):
		draw_handle(ci, _cur, Color(acc, 0.9), 3.0)

# ================================================================ options helpers

func on_selection_changed() -> void:
	_active_node = -1
	_refresh_ui()


func on_doc_changed() -> void:
	_refresh_ui()


func _refresh_ui() -> void:
	if _form != null and is_instance_valid(_form):
		var f := _form.get_viewport().gui_get_focus_owner() if _form.is_inside_tree() else null
		if f == null or not ((f is LineEdit or f is TextEdit) and _form.is_ancestor_of(f)):
			_form.refresh()
	if _head != null and is_instance_valid(_head):
		_head.text = _head_text()
	if _actions != null and is_instance_valid(_actions):
		var it := edit_item()
		_actions_fold.expanded = not it.is_empty()   # animated: the row folds in with the selection
		var conv: Node = _actions.find_child("convert", true, false)
		if conv is Control:
			(conv as Control).visible = not it.is_empty() and MapItems.is_box(kind, it)


func _head_text() -> String:
	if edit_item().is_empty():
		return I18n.t("Settings for new items").to_upper()
	return (I18n.t("Selected: %s") % EdOps.kind_label(kind)).to_upper()


## Radio chips for the drawing mode; items: [[label, value], ...].
func opt_shapes(box: VBoxContainer, items: Array) -> void:
	opt_chips(box, "shape", items, func() -> void: cancel())


## Heading that says whether the form edits the selection or the template for new items.
func opt_head(box: VBoxContainer) -> void:
	var gap := Control.new()
	gap.custom_minimum_size.y = UI.s(2)
	box.add_child(gap)
	_head = UI.label(_head_text(), "Small")
	box.add_child(_head)


## Form bound to the selected item / the template (see EdTool.bound_form).
func opt_form(box: VBoxContainer, fill: Callable) -> EdForm:
	_form = bound_form(kind, template, I18n.t("Change %s") % EdOps.kind_inline(kind), _on_form_change)
	fill.call(_form)
	box.add_child(_form)
	return _form


func _on_form_change(path: String) -> void:
	if path == "__merge" or path == "asset_id" or path == "builtin":
		EdTexturePalette.remember(id, template)
	if not _id.is_empty():
		# settings changed while drawing: the preview follows
		var d := ed.find(kind, _id)
		if not d.is_empty():
			_ensure_open()
			for k: String in template:
				if k != "kind":
					var v: Variant = template[k]
					d[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
			view.update_item(kind, _id)


## Buttons that act on the selected item.
func opt_actions(box: VBoxContainer, extra: Array = []) -> void:
	var conv := UI.button(I18n.t("Edit as polygon"), "pentagon", func() -> void: to_polygon(), "", I18n.t("Turn the rectangle / ellipse into a polygon with editable corners"))
	conv.name = "convert"
	var items: Array = [conv]
	items.append_array(extra)
	items.append(UI.button(I18n.t("Duplicate"), "copy", ed.duplicate_selection, "", "⌘D"))
	items.append(UI.button(I18n.t("Delete"), "trash-2", ed.delete_selection, "", Platform.delete_key()))
	_actions = UI.flow(items, 6)
	_actions_fold = UI.collapsible(_actions, not edit_item().is_empty())
	box.add_child(_actions_fold)
	_refresh_ui()
