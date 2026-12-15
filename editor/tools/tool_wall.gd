extends EdTool
## Wand (W): polyline walls. Draw mode: click adds points, Enter / double click / right click
## finishes, clicking the start point closes the loop, Cmd+click on an endpoint of an existing
## wall continues it. Edit mode: drag vertices, click a segment to insert a vertex, Alt+click or
## Entf deletes, X splits, J joins.

const WALL_PRESETS: Array[String] = ["solid", "terrain", "invisible", "ethereal", "window"]

var mode := "draw"                 # draw | edit
var template: Dictionary = {}
var _pts := PackedVector2Array()
var _cur := Vector2.ZERO
var _chain_id := ""
var _hover: Dictionary = {}        # {wall, vertex, seg, point}
var _active: Dictionary = {}       # {wall, vertex}
var _dragging := false
var _stale := false                # the MapView lags behind the dragged vertex (throttled)
var _form: EdForm
var _edit_box: Control


func _init_tool() -> void:
	template = Model.wall("solid")
	template.erase("id")
	template.erase("points")


func hint() -> String:
	if mode == "edit":
		return I18n.t("Drag a point · click a segment to insert a point · ⌥click / Del deletes · X splits · J joins ends · Tab: draw")
	if _pts.is_empty():
		return I18n.t("Click to set the first point · ⌘click a wall end to continue that wall · ⇧ without snapping · Tab: edit points")
	return I18n.t("Click: next point · Enter / double click / right click: finish · click the first point: close · ⌫ last point · ESC discards")


func deactivate() -> void:
	cancel()
	_hover = {}
	_active = {}


func _tol() -> float:
	return 9.0 * px()

# ---------------------------------------------------------------- draw mode (public for tests)

## Add a point of the wall in progress (already snapped). Returns true if the wall was finished
## (closed on its start point).
func add_point(q: Vector2, chain: bool = false) -> bool:
	if _pts.is_empty():
		_chain_id = ""
		if chain:
			var ep := _endpoint_at(q)
			if not ep.is_empty():
				_chain_id = str(ep["wall"])
				q = ep["point"]
		_pts.append(q)
		ed.refresh_hint()
		return false
	if _pts.size() >= 3 and _chain_id.is_empty() and q.distance_to(_pts[0]) <= maxf(_tol(), 0.5):
		finish(true)
		return true
	if q.distance_to(_pts[_pts.size() - 1]) > 0.5:
		_pts.append(q)
	return false


## Finish the wall in progress. Returns the wall id ("" if it had fewer than two points).
func finish(closed: bool = false) -> String:
	var points := EdOps.dedupe(_pts, closed)
	var chain := _chain_id
	_pts = PackedVector2Array()
	_chain_id = ""
	ed.refresh_hint()
	redraw()
	if points.size() < 2:
		return ""
	if not chain.is_empty():
		var w := ed.find("wall", chain)
		if w.is_empty():
			return ""
		ed.hist.begin(I18n.t("Continue wall"))
		ed.hist.touch("wall", chain)
		var from := points[0]
		if EdOps.wall_extend(w, from, points.slice(1), 1.0):
			var wp := EdOps.pts(w)
			if wp.size() > 3 and wp[0].distance_to(wp[wp.size() - 1]) <= 1.0:
				wp.remove_at(wp.size() - 1)
				EdOps.set_pts(w, wp)
				w["closed"] = true
			view.update_item("wall", chain)
		ed.hist.commit()
		return chain
	var wall := Model.wall(str(template.get("preset", "solid")))
	for k: String in template:
		wall[k] = template[k]
	EdOps.set_pts(wall, points)
	wall["closed"] = closed and points.size() >= 3
	ed.add_items(I18n.t("Draw wall"), [{"kind": "wall", "item": wall}], false)
	return str(wall["id"])


func _endpoint_at(p: Vector2) -> Dictionary:
	var best := {}
	var bd := _tol()
	for w: Variant in ed.arr("wall"):
		if not (w is Dictionary) or bool(w.get("closed", false)):
			continue
		var wp := EdOps.pts(w)
		if wp.size() < 2:
			continue
		for q: Vector2 in [wp[0], wp[wp.size() - 1]]:
			var d := q.distance_to(p)
			if d <= bd:
				bd = d
				best = {"wall": str(w.get("id", "")), "point": q}
	return best

# ---------------------------------------------------------------- edit mode (public for tests)

func _hit(p: Vector2) -> Dictionary:
	var hits := view.pick(p, ["wall"], {"tolerance": 9.0})
	if hits.is_empty():
		return {}
	# prefer a vertex hit
	var h: Dictionary = hits[0]
	for x in hits:
		if int(x.get("vertex", -1)) >= 0:
			h = x
			break
	var w := ed.find("wall", str(h["id"]))
	var wp := EdOps.pts(w)
	var out := {"wall": str(h["id"]), "vertex": int(h.get("vertex", -1)), "seg": -1, "point": p}
	if int(out["vertex"]) >= 0:
		out["point"] = wp[int(out["vertex"])]
	else:
		var ns := EdOps.nearest_segment(wp, bool(w.get("closed", false)), p)
		out["seg"] = int(ns["index"])
		out["point"] = ns["point"]
	return out


func set_active(wall_id: String, vertex: int) -> void:
	_active = {"wall": wall_id, "vertex": vertex}
	ed.select([{"kind": "wall", "id": wall_id}])
	if _form != null and is_instance_valid(_form):
		_form.refresh()


func delete_vertex(wall_id: String, idx: int) -> void:
	var w := ed.find("wall", wall_id)
	if w.is_empty():
		return
	ed.hist.begin(I18n.t("Delete wall point"))
	ed.hist.touch("wall", wall_id)
	if EdOps.wall_delete_vertex(w, idx):
		view.update_item("wall", wall_id)
	else:
		ed.arr("wall").erase(w)
		view.remove_item("wall", wall_id)
	ed.hist.commit()
	_active = {}
	_hover = {}
	ed._sanitize_selection()
	ed._selection_updated()


func delete_segment(wall_id: String, seg: int) -> void:
	var w := ed.find("wall", wall_id)
	if w.is_empty():
		return
	ed.hist.begin(I18n.t("Delete wall segment"))
	ed.replace_item("wall", wall_id, EdOps.wall_delete_segment(w.duplicate(true), seg))
	ed.hist.commit()
	_active = {}
	_hover = {}
	ed._sanitize_selection()
	ed._selection_updated()


func split_at(wall_id: String, idx: int) -> void:
	var w := ed.find("wall", wall_id)
	if w.is_empty():
		return
	var parts := EdOps.wall_split(w.duplicate(true), idx)
	if parts.size() == 1 and not bool(w.get("closed", false)):
		App.toast(I18n.t("There is nothing to split at an end point."))
		return
	ed.hist.begin(I18n.t("Split wall"))
	ed.replace_item("wall", wall_id, parts)
	ed.hist.commit()
	_active = {}


## Join the wall with another open wall whose endpoint touches the given endpoint.
func join_at(wall_id: String, idx: int) -> bool:
	var w := ed.find("wall", wall_id)
	var wp := EdOps.pts(w)
	if w.is_empty() or bool(w.get("closed", false)) or wp.size() < 2 or (idx != 0 and idx != wp.size() - 1):
		App.toast(I18n.t("To join, select an end point that touches the end of another wall."))
		return false
	var end := wp[idx]
	var tol := maxf(1.5, _tol() * 0.5)
	for o: Variant in ed.arr("wall"):
		if not (o is Dictionary) or str(o.get("id", "")) == wall_id or bool(o.get("closed", false)) or int(o.get("door", 0)) != int(w.get("door", 0)):
			continue
		var op := EdOps.pts(o)
		if op.size() < 2 or (op[0].distance_to(end) > tol and op[op.size() - 1].distance_to(end) > tol):
			continue
		# make the touching endpoints identical so the pure join succeeds
		var a: Dictionary = w.duplicate(true)
		var b: Dictionary = (o as Dictionary).duplicate(true)
		var bp := EdOps.pts(b)
		if bp[0].distance_to(end) <= tol:
			bp[0] = end
		else:
			bp[bp.size() - 1] = end
		EdOps.set_pts(b, bp)
		var merged := EdOps.wall_join(a, b, 0.5)
		if merged.is_empty():
			continue
		ed.hist.begin(I18n.t("Join walls"))
		ed.hist.touch("wall", str(o.get("id", "")))
		ed.arr("wall").erase(o)
		view.remove_item("wall", str(o.get("id", "")))
		ed.replace_item("wall", wall_id, [merged])
		ed.hist.commit()
		_active = {}
		return true
	App.toast(I18n.t("No other wall end found at this point."))
	return false

# ---------------------------------------------------------------- input

func on_press(p: Vector2, m: Dictionary) -> void:
	if mode == "draw":
		var q := ed.snap(p, m, true)
		if add_point(q, mod(m, "cmd")):
			return
		if mod(m, "double") and _pts.size() >= 2:
			finish(false)
		return
	var h := _hit(p)
	if h.is_empty():
		_active = {}
		ed.clear_selection()
		return
	var wid := str(h["wall"])
	if mod(m, "alt"):
		if int(h["vertex"]) >= 0:
			delete_vertex(wid, int(h["vertex"]))
		else:
			delete_segment(wid, int(h["seg"]))
		return
	var w := ed.find("wall", wid)
	if int(h["vertex"]) >= 0:
		ed.hist.begin(I18n.t("Move wall point"))
		ed.hist.touch("wall", wid)
		set_active(wid, int(h["vertex"]))
	else:
		ed.hist.begin(I18n.t("Insert wall point"))
		ed.hist.touch("wall", wid)
		var idx := EdOps.wall_insert_vertex(w, int(h["seg"]), h["point"])
		view.update_item("wall", wid)
		set_active(wid, idx)
	_dragging = true


func on_move(p: Vector2, m: Dictionary) -> void:
	if mode == "draw":
		_cur = ed.snap(p, m, true)
		redraw()
		return
	if _dragging and not _active.is_empty():
		var wid := str(_active["wall"])
		var w := ed.find("wall", wid)
		var wp := EdOps.pts(w)
		var i := int(_active["vertex"])
		if i >= 0 and i < wp.size():
			var q := ed.snap(p, m, true, wid)
			if wp[i] != q:
				wp[i] = q
				EdOps.set_pts(w, wp)
				_stale = not ed.live_update("wall", wid)
		redraw()
		return
	var h := _hit(p)
	if h != _hover:
		_hover = h
		redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _dragging:
		_dragging = false
		# a vertex dropped onto its neighbour collapses
		if not _active.is_empty():
			var w := ed.find("wall", str(_active["wall"]))
			if _stale:
				_stale = false
				view.update_item("wall", str(_active["wall"]))
			if not w.is_empty():
				var closed := bool(w.get("closed", false))
				var cleaned := EdOps.dedupe(EdOps.pts(w), closed)
				if cleaned.size() != EdOps.pts(w).size() and cleaned.size() >= 2:
					EdOps.set_pts(w, cleaned)
					if cleaned.size() < 3:
						w["closed"] = false
					view.update_item("wall", str(_active["wall"]))
					_active["vertex"] = mini(int(_active["vertex"]), cleaned.size() - 1)
		ed.hist.commit()


func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	if mode == "draw" and not _pts.is_empty():
		finish(false)
		return true
	return false


func on_key(e: InputEventKey, _m: Dictionary) -> bool:
	match e.keycode:
		KEY_TAB:
			set_mode("edit" if mode == "draw" else "draw")
			return true
		KEY_ENTER, KEY_KP_ENTER:
			if mode == "draw" and not _pts.is_empty():
				finish(false)
				return true
		KEY_BACKSPACE, KEY_DELETE:
			if mode == "draw" and not _pts.is_empty():
				_pts.remove_at(_pts.size() - 1)
				ed.refresh_hint()
				return true
			if mode == "edit" and not _active.is_empty():
				delete_vertex(str(_active["wall"]), int(_active["vertex"]))
				return true
		KEY_X:
			if mode == "edit" and not _active.is_empty():
				split_at(str(_active["wall"]), int(_active["vertex"]))
				return true
		KEY_J:
			if mode == "edit" and not _active.is_empty():
				join_at(str(_active["wall"]), int(_active["vertex"]))
				return true
	return false


func cancel() -> bool:
	if _dragging:
		_dragging = false
		ed.hist.rollback()
		return true
	if not _pts.is_empty():
		_pts = PackedVector2Array()
		_chain_id = ""
		ed.refresh_hint()
		return true
	return false


func set_mode(v: String) -> void:
	cancel()
	mode = v
	_hover = {}
	_active = {}
	ed.rebuild_options.call_deferred()
	ed.refresh_hint()
	redraw()


func on_selection_changed() -> void:
	if mode == "edit" and not _active.is_empty() and not ed.is_selected("wall", str(_active["wall"])):
		_active = {}
	if _form != null and is_instance_valid(_form):
		_form.refresh()


func on_doc_changed() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()

# ---------------------------------------------------------------- drawing

func draw(ci: MapDrawNode) -> void:
	var col := Store.color(Model.WALL_PRESETS.get(str(template.get("preset", "solid")), Model.WALL_PRESETS["solid"])["color"])
	if mode == "draw":
		if _pts.is_empty():
			draw_handle(ci, _cur, col, 3.5)
			return
		var pl := _pts.duplicate()
		pl.append(_cur)
		ci.draw_polyline(pl, col, 3.0 * px(), true)
		for i in _pts.size():
			draw_handle(ci, _pts[i], col if i > 0 else Color.WHITE, 4.5)
		if _pts.size() >= 3 and _chain_id.is_empty() and _cur.distance_to(_pts[0]) <= _tol():
			ci.draw_arc(_pts[0], 9.0 * px(), 0.0, TAU, 32, AppTheme.SUCCESS, 2.0 * px(), true)
			draw_label(ci, _cur, I18n.t("Close##verb"), AppTheme.SUCCESS)
		else:
			var last := _pts[_pts.size() - 1]
			draw_label(ci, _cur, str(view.measure(last, _cur, "euclidean").get("text", "")))
		return
	if _dragging and not _active.is_empty():
		# the wall being dragged, drawn by the tool so it follows the mouse every frame
		var dw := ed.find("wall", str(_active["wall"]))
		draw_path(ci, EdOps.pts(dw), Color(col, 0.9), 2.0, bool(dw.get("closed", false)))
	for key in ["hover", "active"]:
		var st: Dictionary = _hover if key == "hover" else _active
		if st.is_empty():
			continue
		var w := ed.find("wall", str(st["wall"]))
		var wp := EdOps.pts(w)
		for i in wp.size():
			var is_active: bool = not _active.is_empty() and _active["wall"] == st["wall"] and int(_active["vertex"]) == i
			draw_handle(ci, wp[i], AppTheme.ACCENT if is_active else Color.WHITE, 5.5 if is_active else 4.0)
	if not _hover.is_empty() and not _dragging:
		if int(_hover["vertex"]) < 0:
			draw_handle(ci, _hover["point"], AppTheme.SUCCESS, 4.5)
			draw_label(ci, _hover["point"], I18n.t("Insert point"), AppTheme.MUTED)
		else:
			ci.draw_arc(_hover["point"], 8.0 * px(), 0.0, TAU, 28, AppTheme.ACCENT, 1.6 * px(), true)

# ---------------------------------------------------------------- options

func _target() -> Dictionary:
	if mode == "edit":
		var w := ed.single("wall")
		if not w.is_empty():
			return w
	return template


func build_options(box: VBoxContainer) -> void:
	opt_chips(box, "mode", [[I18n.t("Draw"), "draw"], [I18n.t("Edit points"), "edit", "Tab"]], func() -> void: set_mode(mode))
	_form = EdForm.new()
	_form.getter = func(path: String) -> Variant:
		if path == "preset":
			return EdOps.matching_preset(_target())
		return EdForm.get_value(_target(), path)
	_form.setter = func(path: String, value: Variant) -> void:
		var t := _target()
		if is_same(t, template):
			if path == "preset":
				EdOps.apply_preset(template, str(value))
			else:
				EdForm.set_value(template, path, value)
				template["preset"] = EdOps.matching_preset(template) if not EdOps.matching_preset(template).is_empty() else "solid"
		else:
			ed.edit(I18n.t("Change wall"), [{"kind": "wall", "id": str(t["id"])}], func(w: Dictionary) -> void:
				if path == "preset":
					EdOps.apply_preset(w, str(value))
				else:
					EdForm.set_value(w, path, value)
					var mp := EdOps.matching_preset(w)
					if not mp.is_empty():
						w["preset"] = mp, "wall:" + path)
		_form.refresh.call_deferred()
		redraw()
	_form.title(I18n.t("Wall type") if is_same(_target(), template) else I18n.t("Selected wall"))
	var items: Array = []
	for p in WALL_PRESETS:
		items.append([I18n.t(str(Model.WALL_PRESETS[p]["label"])), p])
	_form.chips("preset", items)
	_form.title(I18n.t("Channels"))
	_form.option(I18n.t("Movement"), "move", [[I18n.t("Blocked"), 20], [I18n.t("Free"), 0]])
	_form.option(I18n.t("Sight"), "sight", EdOps.tr_items(EdOps.SENSE_ITEMS))
	_form.option(I18n.t("Light"), "light", EdOps.tr_items(EdOps.SENSE_ITEMS))
	_form.option(I18n.t("Sound##acoustics"), "sound", EdOps.tr_items(EdOps.SENSE_ITEMS))
	_form.option(I18n.t("Direction"), "dir", EdOps.tr_items(EdOps.DIR_ITEMS))
	_form.spin(I18n.t("Threshold"), "threshold", 0.0, 50.0, 0.5, I18n.t(" cells")).tooltip_text = I18n.t("Distance for the “Proximity” and “Distance” levels")
	box.add_child(_form)
	if mode == "edit":
		opt_title(box, I18n.t("Active point"))
		box.add_child(UI.flow([
			UI.button(I18n.t("Delete"), "trash-2", func() -> void:
				if not _active.is_empty():
					delete_vertex(str(_active["wall"]), int(_active["vertex"])), "", I18n.t("Del / ⌥click")),
			UI.button(I18n.t("Split"), "scissors", func() -> void:
				if not _active.is_empty():
					split_at(str(_active["wall"]), int(_active["vertex"])), "", I18n.t("X – split the wall in two at this point")),
			UI.button(I18n.t("Join"), "link", func() -> void:
				if not _active.is_empty():
					join_at(str(_active["wall"]), int(_active["vertex"])), "", I18n.t("J – join with the end of another wall")),
		], 6))
		opt_note(box, I18n.t("Click a point and drag it. Clicking a segment inserts a point, ⌥click on a segment removes it."))
	else:
		opt_note(box, I18n.t("Snapping: grid and existing wall points. ⌘click a wall end to continue that wall."))
