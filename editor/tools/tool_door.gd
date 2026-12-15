extends EdTool
## Door & window (D): drag along a wall to cut a door (door, secret door) or a window into it —
## every wall on that line is split into wall – door – wall (shared walls of two rooms too). Away
## from walls two points make a freestanding door. Clicking an existing door toggles open / closed,
## ⌥click (or right click) locks it. Wave 5: openings snap to the grid (ends on grid vertices or
## cell edge midpoints, width in whole / half cells); ⇧ or the "Snap to the grid" option turns it off.

var preset := "door"             # door | secret | window
var default_width := 1.0         # cells, for a single click on a wall
var new_locked := false
var snap_doors := true           # openings snap to the grid
var snap_step := 1.0             # 1 = whole cells, 0.5 = half cells
var _snapped: Dictionary = {}    # current preview opening {a, b, cells, snapped}
var _shift := false
var _wall_id := ""
var _a := Vector2.ZERO
var _b := Vector2.ZERO
var _dragging := false
var _free_first := false
var _hover: Dictionary = {}       # {wall, point}


func hint() -> String:
	if _free_first:
		return I18n.t("Click the second point of the free-standing door · ESC cancels")
	var h: String
	if preset == "window":
		h = I18n.t("Drag along a wall (or click) to cut a window into it · away from walls: two clicks = free-standing · click a door: open / close · ⌥click: lock / unlock")
	else:
		h = I18n.t("Drag along a wall (or click) to cut a door into it · away from walls: two clicks = free-standing · click a door: open / close · ⌥click: lock / unlock")
	if not ed.doors_snap_to_grid():   # wave 11 (KEY iso)
		h += " · " + I18n.t("not snapped on isometric grids")
	elif snap_doors and ed.snap_on:
		h += I18n.t(" · snaps to the grid (⇧: free)")
	return h


func _wall_at(p: Vector2) -> Dictionary:
	for h in view.pick(p, ["wall"], {"tolerance": 10.0}):
		var w := ed.find("wall", str(h["id"]))
		if int(w.get("door", 0)) == Model.DOOR_NONE and str(w.get("preset", "")) != "window":
			var ns := EdOps.nearest_segment(EdOps.pts(w), bool(w.get("closed", false)), p)
			return {"wall": str(h["id"]), "point": ns["point"]}
	return {}


## Opening on wall `wall_id` for the drag a-b (a == b: click = default width), snapped to the grid
## unless snapping is off (tool option, ⇧ or the global snap toggle). {a, b, cells, snapped} or {}.
func opening(wall_id: String, a: Vector2, b: Vector2, m: Dictionary = {}) -> Dictionary:
	var w := ed.find("wall", wall_id)
	if w.is_empty():
		return {}
	return EdDoors.opening_on_wall(EdOps.pts(w), bool(w.get("closed", false)), a, b, doc()["grid"], {
		"width": default_width, "step": snap_step, "snap": snapping(m), "cell_px": cell()})


## Door snapping is on: tool option + global snap toggle, ⇧ bypasses it.
## wave 11 (KEY iso): never on iso grids (MapGeo.WHY_ISO_DOORS) — the ends stay where they are drawn on the wall.
func snapping(m: Dictionary = {}) -> bool:
	return snap_doors and ed.snap_on and not mod(m, "shift") and ed.doors_snap_to_grid()


## Cut a door / window into a wall between two points (snapped, see opening()). Every wall running
## along the opening is cut — two rooms sharing an edge both have a wall there (review finding: a
## door cut into only one of them never opened the line of sight) — and so is straight wall art.
## Returns the id of the new door / window wall, "" if nothing was cut. Public for tests.
func cut(wall_id: String, a: Vector2, b: Vector2, m: Dictionary = {}) -> String:
	var o := opening(wall_id, a, b, m)
	if o.is_empty():
		return ""
	var st := Model.DOOR_LOCKED if new_locked and preset != "window" else Model.DOOR_CLOSED
	var edit := MapBuild.insert_door_into_wall(doc(), wall_id, o["a"], o["b"], {"preset": preset, "door_state": st})
	if edit.is_empty():
		return ""
	var door: Dictionary = edit["door"]
	if preset == "window":
		door["dir"] = int(ed.find("wall", wall_id).get("dir", 0))
	elif str(door.get("group", "")).is_empty() and not str(ed.find("wall", wall_id).get("group", "")).is_empty():
		door["group"] = str(ed.find("wall", wall_id)["group"])
	ed.apply_edit(I18n.t("Insert window") if preset == "window" else I18n.t("Insert door"), edit)
	ed.select([{"kind": "wall", "id": str(door["id"])}])
	return str(door["id"])


## Freestanding door between two points. Returns its id.
func add_free(a: Vector2, b: Vector2) -> String:
	if a.distance_to(b) < 2.0:
		return ""
	var door := Model.wall(preset)
	EdOps.set_pts(door, PackedVector2Array([a, b]))
	if new_locked and int(door.get("door", 0)) != Model.DOOR_NONE:
		door["door_state"] = Model.DOOR_LOCKED
	ed.add_items(I18n.t("Draw window") if preset == "window" else I18n.t("Draw door"), [{"kind": "wall", "item": door}])
	return str(door["id"])


## Toggle open / closed (lock = toggle locked instead). Undoable.
func toggle(door_id: String, lock: bool = false) -> void:
	ed.edit(I18n.t("Lock / unlock door") if lock else I18n.t("Open / close door"), [{"kind": "wall", "id": door_id}], func(w: Dictionary) -> void:
		var st := int(w.get("door_state", 0))
		if lock:
			w["door_state"] = Model.DOOR_CLOSED if st == Model.DOOR_LOCKED else Model.DOOR_LOCKED
		else:
			w["door_state"] = Model.DOOR_CLOSED if st == Model.DOOR_OPEN else Model.DOOR_OPEN)
	ed.select([{"kind": "wall", "id": door_id}])


func on_press(p: Vector2, m: Dictionary) -> void:
	_shift = mod(m, "shift")
	if _free_first:
		_free_first = false
		add_free(_a, _free_end(_a, p, m))
		ed.refresh_hint()
		return
	var door := view.door_at(p)
	if not door.is_empty():
		toggle(door, mod(m, "alt"))
		return
	var hit := _wall_at(p)
	_dragging = true
	if hit.is_empty():
		_wall_id = ""
		_a = _free_point(p, m)
	else:
		_wall_id = str(hit["wall"])
		_a = _project(p)
	_b = _a
	_update_preview(m)


func _project(p: Vector2) -> Vector2:
	var w := ed.find("wall", _wall_id)
	if w.is_empty():
		return p
	return EdOps.nearest_segment(EdOps.pts(w), bool(w.get("closed", false)), p)["point"]


## A free-standing door end: grid vertex (or half step) when snapping, else the usual snap.
func _free_point(p: Vector2, m: Dictionary) -> Vector2:
	if snapping(m) and MapGeo.grid_type(doc()["grid"]) == "square":
		var h := cell() * (0.5 if snap_step < 0.75 else 1.0)
		var off := Store.v2(doc()["grid"].get("offset", [0, 0]))
		return off + ((p - off) / h).round() * h
	return ed.snap(p, m, true)


## Second end of a free-standing door: snapped like an opening (8 directions, whole / half cells).
func _free_end(a: Vector2, p: Vector2, m: Dictionary) -> Vector2:
	if snapping(m) and a.distance_to(p) > 1.0:
		var s := EdDoors.snap(a, p, doc()["grid"], snap_step)
		return a + ((s["b"] as Vector2) - (s["a"] as Vector2))
	return ed.snap(p, m, true)


func _update_preview(m: Dictionary) -> void:
	if _dragging and not _wall_id.is_empty():
		_snapped = opening(_wall_id, _a, _b, m)
	elif not _dragging and not _free_first and not _hover.is_empty():
		var q: Vector2 = _hover["point"]
		_snapped = opening(str(_hover["wall"]), q, q, m)
	else:
		_snapped = {}


func on_move(p: Vector2, m: Dictionary) -> void:
	_shift = mod(m, "shift")
	if _dragging:
		_b = _project(p) if not _wall_id.is_empty() else _free_end(_a, p, m)
	elif _free_first:
		_b = _free_end(_a, p, m)
	else:
		_hover = _wall_at(p) if view.door_at(p).is_empty() else {}
		_b = p
	_update_preview(m)
	redraw()


func on_release(p: Vector2, m: Dictionary) -> void:
	if not _dragging:
		return
	_dragging = false
	if not _wall_id.is_empty():
		var id := cut(_wall_id, _a, _b, m)
		if id.is_empty():
			App.toast(I18n.t("An opening does not fit into the wall here."), "warning")
	elif _a.distance_to(_free_end(_a, p, m)) > 4.0 * px():
		add_free(_a, _free_end(_a, p, m))
	else:
		_free_first = true      # click-click mode
		ed.refresh_hint()
	_wall_id = ""
	_snapped = {}


func on_right_click(p: Vector2, _m: Dictionary) -> bool:
	var door := view.door_at(p)
	if not door.is_empty():
		toggle(door, true)
		return true
	return false


func cancel() -> bool:
	if _dragging or _free_first:
		_dragging = false
		_free_first = false
		_wall_id = ""
		_snapped = {}
		ed.refresh_hint()
		return true
	return false


## Small diamond = a snapped door end (on a grid vertex / cell edge midpoint).
func _snap_mark(ci: MapDrawNode, p: Vector2, col: Color) -> void:
	var r := 5.5 * px()
	var pts := PackedVector2Array([p + Vector2(0, -r), p + Vector2(r, 0), p + Vector2(0, r), p + Vector2(-r, 0)])
	ci.draw_colored_polygon(pts, Color(0.07, 0.07, 0.09))
	var r2 := r * 0.62
	ci.draw_colored_polygon(PackedVector2Array([p + Vector2(0, -r2), p + Vector2(r2, 0), p + Vector2(0, r2), p + Vector2(-r2, 0)]), col)


func draw(ci: MapDrawNode) -> void:
	var col := Store.color(Model.WALL_PRESETS[preset]["color"])
	var acc := AppTheme.ACCENT
	if not _snapped.is_empty():
		var sa: Vector2 = _snapped["a"]
		var sb: Vector2 = _snapped["b"]
		var on_grid := bool(_snapped.get("snapped", false))
		var alpha := 1.0 if _dragging else 0.75
		ci.draw_line(sa, sb, Color(0.07, 0.07, 0.09, 0.8 * alpha), 8.0 * px(), true)
		ci.draw_line(sa, sb, Color(col, alpha), 5.0 * px(), true)
		if on_grid:
			_snap_mark(ci, sa, acc)
			_snap_mark(ci, sb, acc)
		else:
			draw_handle(ci, sa, col)
			draw_handle(ci, sb, col)
		# wave 11 (KEY iso): the length on the floor (ground plane; = the stored cells off iso)
		var n_cells := float(_snapped.get("cells", 0.0)) if ed.doors_snap_to_grid() else MapGeo.ground_dist(sa, sb, doc()["grid"]) / cell()
		var txt := I18n.t("%s cells") % EdOps.num(n_cells, 0.05)
		if on_grid:
			txt += "  ·  " + I18n.t("on the grid")
		draw_label(ci, sb, txt, AppTheme.TEXT if not on_grid else acc)
		return
	if _dragging or _free_first:
		ci.draw_line(_a, _b, col, 5.0 * px(), true)
		var snapped := snapping({"shift": _shift})
		if snapped:
			_snap_mark(ci, _a, acc)
			_snap_mark(ci, _b, acc)
		else:
			draw_handle(ci, _a, col)
			draw_handle(ci, _b, col)
		if _a.distance_to(_b) > 1.0:
			draw_label(ci, _b, I18n.t("%s cells") % EdOps.num(MapGeo.ground_dist(_a, _b, doc()["grid"]) / cell(), 0.05))


func build_options(box: VBoxContainer) -> void:
	opt_title(box, I18n.t("Type"))
	opt_chips(box, "preset", [[I18n.t("Door"), "door"], [I18n.t("Secret door"), "secret"], [I18n.t("Window"), "window"]])
	var f := EdForm.new()
	f.getter = func(path: String) -> Variant: return get(path)
	f.setter = func(path: String, v: Variant) -> void:
		set(path, v)
		ed.refresh_hint()
		redraw()
	f.spin(I18n.t("Width (click)"), "default_width", 0.5, 6.0, 0.5, I18n.t(" cells"))
	f.check(I18n.t("New doors are locked"), "new_locked")
	var snap_check := f.check(I18n.t("Snap to the grid"), "snap_doors")
	box.add_child(f)
	var steps := opt_chips(box, "snap_step", [[I18n.t("Whole cells"), 1.0, I18n.t("Door ends on grid vertices")], [I18n.t("Half cells"), 0.5, I18n.t("Door ends on grid vertices or cell edge midpoints")]])
	if not ed.doors_snap_to_grid():
		# iso-fix: doors never snap on iso — the snapping switch and the step chips are off, the reason is their tooltip
		snap_check.disabled = true
		snap_check.tooltip_text = I18n.t(MapGeo.WHY_ISO_DOORS)
		for ch in steps.get_children():
			if ch is BaseButton:
				(ch as BaseButton).disabled = true
				(ch as BaseButton).tooltip_text = I18n.t(MapGeo.WHY_ISO_DOORS)
	if not ed.doors_snap_to_grid():
		opt_note(box, I18n.t(MapGeo.WHY_ISO_DOORS))   # wave 11 (KEY iso): the reason instead of a misbehaving snap
	else:
		opt_note(box, I18n.t("Openings snap to the grid: the ends sit on grid vertices (half cells: also on the middle of a cell edge), the width is a whole (or half) number of cells. Hold ⇧ to place freely. A door is cut into every wall on that line, so doors between two rooms open both."))
	opt_title(box, I18n.t("Selected door"))
	var align_btn := UI.button(I18n.t("Align to grid"), "grid-3x3", func() -> void:
		var d := ed.single("wall")
		if not ed.doors_snap_to_grid():
			App.toast(I18n.t(MapGeo.WHY_ISO_DOORS), "info")
		elif d.is_empty() or (int(d.get("door", 0)) == Model.DOOR_NONE and str(d.get("preset", "")) != "window"):
			App.toast(I18n.t("Select a door or window first."))
		elif not ed.align_door_to_grid(str(d["id"])):
			App.toast(I18n.t("The door already sits on the grid.")))
	if not ed.doors_snap_to_grid():   # wave 11 (KEY iso): disabled, the reason as its tooltip
		align_btn.disabled = true
		align_btn.tooltip_text = I18n.t(MapGeo.WHY_ISO_DOORS)
	box.add_child(UI.flow([
		UI.button(I18n.t("Open / close"), "door-open", func() -> void:
			var d := ed.single("wall")
			if int(d.get("door", 0)) != Model.DOOR_NONE:
				toggle(str(d["id"]))),
		UI.button(I18n.t("Lock / unlock"), "lock", func() -> void:
			var d := ed.single("wall")
			if int(d.get("door", 0)) != Model.DOOR_NONE:
				toggle(str(d["id"]), true)),
		align_btn,
	], 6))
	opt_note(box, I18n.t("Doors are two-point walls with a door state. Players do not see secret doors as doors. Windows block movement but let sight and light through."))
