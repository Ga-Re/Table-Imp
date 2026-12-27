class_name LibPrepWalls
extends LibPrepStep
## Parked step of "Prepare map" (LibPrepareDialog, PARKED): walls, doors, windows and open passages on the picture.
##
## SELECT    click = select, drag a point, drag a line = new point there; doors & co. slide along their wall. ⌥click removes
##           a point or a piece, X splits, J joins, Del removes. Points lying on each other move together (⌘ = only this one).
## WALL      click by click; ⌘click on a wall end continues that wall, a click on the first point closes it.
## DOOR / WINDOW / OPEN PASSAGE  click or drag on a wall cuts the opening into it, away from walls a drag makes a door or
##           window standing free. An opening that is there already is never cut or covered.
## ZONES     "Create walls from zones" runs on a worker (ZoneOps); only untouched generated walls are replaced.
## Everything is kept in ORIGINAL picture px (LibPrepWallTools); each change is one step of the window's undo history.

const KEY_OF := {"select": KEY_V, "wall": KEY_W, "door": KEY_D, "window": KEY_F, "passage": KEY_O}
const SNAP_PX := 10.0
const HIT_PX := 9.0
const DRAG_PX := 4.0
const FINE := {"fine": 1.0, "normal": 2.0, "coarse": 4.0}      # allowed deviation in texels
const TYPE_TIPS := {
	"solid": "Blocks movement, sight, light and sound",
	"terrain": "Blocks movement; you can look over one of them, but not over two in a row (low walls, rubble)",
	"invisible": "Blocks movement only (cliff edge, glass)",
	"ethereal": "Blocks sight and light only (curtain, thick fog)",
	"door": "Can be opened, closed and locked in Play",
	"secret": "Looks like a wall to the players until you open it",
	"window": "Blocks movement and sound, sight and light pass",
	"passage": "A gap in the wall: nothing is blocked",
}
const ICONS := {"door": "door-closed", "secret": "eye-off", "window": "rectangle-horizontal", "passage": "move-horizontal"}

## Tool options: kept while the app runs.
static var opts := {"wall": "solid", "door": "door", "state": 0, "width": 1.0, "grid": false, "zones": true,
	"rock": true, "straighten": true, "fine": "normal"}

## Id of the selected wall / opening and its active point (-1 = none).
var selected := ""
var vertex := -1

var _pts: PackedVector2Array = []        # wall being drawn, map px
var _from: Dictionary = {}               # {id, last}: the wall it continues
var _cur := Vector2.INF
var _on := ""                            # what the pointer snapped to
var _hover: Dictionary = {}
var _drag: Dictionary = {}               # select: a point / opening being dragged
var _cut: Dictionary = {}                # opening tools: {wall, a, b, press} while the button is down
var _op: Dictionary = {}                 # opening shown now (LibPrepWallTools.opening_on, + free)
var _live: Array = []                    # items while dragging
var _shown_at := 0
var _shown_ms := 0
var _shapes: Array[Dictionary] = []
var _shapes_of: Array = []               # [walls, passages, pose] _shapes were made from
var _msg := ""
var _making := false
var _gen := 0


func label() -> String:
	return "Walls & openings"


func enter() -> void:
	_show_zones()
	dlg.show_walls(true)


func leave() -> void:
	_finish_drawn()
	cancel_gesture()
	_hover = {}
	_op = {}
	_msg = ""
	if _making:             # "Create" and at once "Done": do not lose it
		var r := _job()
		_made(_gen, LibPrepWalls._work(r[0], r[1], r[2], r[3]), dlg.walls(), dlg.passages())
	select("")


## Another step, another tool or Done while a wall is drawn: it is finished, not thrown away (Esc does that).
func _finish_drawn() -> void:
	if _pts.size() > 1:
		finish_wall()


func discard() -> void:
	_drop_job()
	cancel_gesture()


func dirty() -> bool:
	return _pts.size() > 1 or _making


# the running "Create walls": its result is not wanted any more
func _drop_job() -> void:
	_gen += 1
	_making = false


func filled() -> bool:
	return not dlg.walls().is_empty() or not dlg.passages().is_empty()


func _show_zones() -> void:
	dlg.show_zones(0.45 if bool(opts["zones"]) else 0.0)

# ================================================================ tools

func tools() -> Array:
	var out: Array = []
	for d: Array in [["select", I18n.t("Select##rail"), "mouse-pointer-2"], ["wall", I18n.t("Wall"), "brick-wall"], ["door", I18n.t("Door"), "door-closed"],
			["window", I18n.t("Window"), "rectangle-horizontal"], ["passage", I18n.t("Open passage"), "move-horizontal"]]:
		var k := OS.get_keycode_string(KEY_OF[d[0]])
		out.append({"id": d[0], "label": d[1], "icon": d[2], "key": k, "tooltip": "%s (%s)" % [d[1], k]})
	return out


func set_tool(id: String) -> void:
	_finish_drawn()
	super(id)
	_hover = {}
	_op = {}
	_msg = ""
	if id == "wall":
		select("")


func _cuts() -> bool:
	return tool in ["door", "window", "passage"]


func _preset() -> String:
	return str(opts["door"]) if tool == "door" else tool


func hint() -> String:
	if not _msg.is_empty():
		return _msg
	match tool:
		"select":
			var w := selection()
			if w.is_empty():
				return I18n.t("Click a wall, door or window to change it")
			if LibPrepWallTools.is_opening(w):
				return I18n.t("Drag: move along the wall · drag an end: width · Del: remove")
			return I18n.t("Drag points · drag a line: new point · ⌥click: remove · X: split · J: join · ⇧: no snapping")
		"wall":
			if _pts.is_empty():
				return I18n.t("Click where the wall starts · ⌘click a wall end: continue that wall · ⇧: no snapping")
			return I18n.t("Click: next point · click the first point: close · Enter or double-click: finish · Backspace: one back")
		"door", "window":
			return I18n.t("Click or drag on a wall · away from walls: drag to place it freely")
		"passage":
			return I18n.t("Click or drag on a wall to open it there")
	return ""


## A short answer in the footer (the window covers the app's toasts); the next click clears it.
func _say(text: String) -> void:
	_msg = text
	dlg.refresh()

# ================================================================ items

func items() -> Array:
	return LibPrepWallTools.items(dlg.walls(), dlg.passages())


## The selected item, {} = none.
func selection() -> Dictionary:
	return {} if selected.is_empty() else LibPrepWallTools.find(items(), selected)


func select(id: String, point: int = -1) -> void:
	selected = id
	vertex = point


func shapes() -> Array[Dictionary]:
	var pose := dlg.pose()
	if _shapes_of.is_empty() or not is_same(_shapes_of[0], dlg.walls()) or not is_same(_shapes_of[1], dlg.passages()) or _shapes_of[2] != pose:
		_shapes = LibPrepWallTools.shapes(items(), pose)
		_shapes_of = [dlg.walls(), dlg.passages(), pose]
	return _shapes


func _shape(id: String) -> Dictionary:
	for s in shapes():
		if s["id"] == id:
			return s
	return {}


## Original px per map px (tolerances).
func _k() -> float:
	return 1.0 / maxf(0.0001, sqrt(absf(dlg.pose().determinant())))


func _put(text: String, list: Array, merge_key: String = "") -> void:
	dlg.set_walls(text, LibPrepWallTools.walls_of(list), LibPrepWallTools.passages_of(list), merge_key)


## Is the grid of the picture known (record on the entry or set in step 1)?
func grid_known() -> bool:
	return not dlg.align_record().is_empty() or not MapFit.record(Library.get_item(dlg.item_id)).is_empty()


func _grid(e: InputEventMouse = null) -> Dictionary:
	if not bool(opts["grid"]) or not grid_known() or (e != null and e.shift_pressed):
		return {}
	return dlg.doc["grid"]


# keep a point on the picture: walls outside are of no use
func _inside(pos: Vector2) -> Vector2:
	return dlg.to_map(dlg.to_orig(pos).clamp(Vector2.ZERO, dlg.orig))


func _snap(pos: Vector2, e: InputEventMouse, skip: Dictionary = {}) -> Vector2:
	_on = ""
	if e.shift_pressed:
		return _inside(pos)
	var s := LibPrepWallTools.snap(shapes(), pos, SNAP_PX * dlg.px(), _grid(e), skip)
	_on = s["on"]
	return s["pos"] if _on in ["point", "line"] else _inside(s["pos"])

# ================================================================ draw a wall

func _add_point(pos: Vector2, e: InputEventMouseButton) -> void:
	var q := _next_point(pos, e)
	if _pts.is_empty():
		_from = {}
		if UI.cmd_pressed(e):
			_from = _wall_end(q)
			if _from.is_empty():
				_say(I18n.t("There is no wall end here to continue."))
				return
		_pts.append(q)
	elif _closes(q) and _from.is_empty():
		finish_wall(true)
	elif q.distance_to(_pts[-1]) > maxf(0.5, dlg.px()):
		_pts.append(q)
		if e.double_click:
			finish_wall()
	elif e.double_click and _pts.size() > 1:
		finish_wall()


func _next_point(pos: Vector2, e: InputEventMouse) -> Vector2:
	if _pts.size() > 2 and _from.is_empty() and pos.distance_to(_pts[0]) <= SNAP_PX * dlg.px():
		_on = "point"
		return _pts[0]
	var q := _snap(pos, e)
	if _on.is_empty() and not _pts.is_empty() and not e.shift_pressed:
		q = LibPrepWallTools.straighten(_pts[-1], q, 6.0 * dlg.px())
	return q


func _closes(q: Vector2) -> bool:
	return _pts.size() > 2 and q.distance_to(_pts[0]) < 0.01


# the open wall ending at a map position
func _wall_end(q: Vector2) -> Dictionary:
	for w: Dictionary in dlg.walls():
		if LibPrepWallTools.is_opening(w) or bool(w.get("closed", false)):
			continue
		for last: bool in [true, false]:
			if dlg.to_map(Store.v2(w["points"][-1 if last else 0])).distance_to(q) < 0.05:
				return {"id": str(w["id"]), "last": last}
	return {}


## Ends the wall being drawn. Returns its id ("" = fewer than two points).
func finish_wall(closed: bool = false) -> String:
	var pts := PackedVector2Array()
	for p in _pts:
		pts.append(LibPrepWallTools.snapped_point(dlg.to_orig(p)))
	var from := _from
	_pts.clear()
	_from = {}
	pts = EdOps.dedupe(pts, closed)
	if pts.size() < 2:
		dlg.refresh()
		return ""
	var list := items()
	var w: Dictionary
	var text := "Draw wall"
	if from.is_empty():
		w = LibPrepWallTools.make(pts, str(opts["wall"]), closed)
	else:
		text = "Continue wall"
		var old := LibPrepWallTools.find(list, str(from["id"]))
		var line := Store.points(old["points"])
		if not bool(from["last"]):
			line.reverse()
		line.append_array(pts.slice(1))
		w = LibPrepWallTools.with_points(old, LibPrepWallTools.to_arr(line), false)
		if line.size() > 3 and line[0].distance_to(line[-1]) <= LibPrepWallTools.JOINT:
			line.remove_at(line.size() - 1)
			w["points"] = LibPrepWallTools.to_arr(line)
			w["closed"] = true
	var parts := LibPrepWallTools.cut_by_openings(w, list, 2.0 * _k())
	if from.is_empty():
		list.append_array(parts)
	else:
		list = LibPrepWallTools.replaced(list, str(from["id"]), parts)
	_put(text, list)
	dlg.refresh_panel()
	return str(w["id"]) if not parts.is_empty() else ""

# ================================================================ openings

## The opening under the pointer: on a wall, or free (a drag away from walls).
func _opening(a: Vector2, b: Vector2, wall: String, e: InputEventMouse) -> Dictionary:
	var grid: Dictionary = dlg.doc["grid"]
	if not wall.is_empty():
		var s := _shape(wall)
		if s.is_empty():
			return {}
		var o := LibPrepWallTools.opening_on(s, a, b, grid, float(opts["width"]), not _grid(e).is_empty())
		if not o.is_empty():
			o["wall"] = wall
		return o
	if tool == "passage" or a.distance_to(b) < LibPrepWallTools.MIN_OPENING * LibPrepareDialog.CELL:
		return {}
	return {"a": a, "b": b, "cells": a.distance_to(b) / LibPrepareDialog.CELL, "snapped": false, "bent": false, "wall": ""}


# the nearest wall (no opening) under the pointer
func _wall_at(pos: Vector2) -> String:
	var walls := shapes().filter(func(s: Dictionary) -> bool: return not bool(s["opening"]))
	return str(LibPrepWallTools.hit(walls, pos, SNAP_PX * dlg.px()).get("id", ""))


func _opening_at(pos: Vector2) -> String:
	var list := shapes().filter(func(s: Dictionary) -> bool: return bool(s["opening"]))
	for s: Dictionary in list:       # the badge in its middle
		if ((s["pts"] as PackedVector2Array)[0] + (s["pts"] as PackedVector2Array)[-1]).distance_to(pos * 2.0) <= 22.0 * dlg.px():
			return s["id"]
	return str(LibPrepWallTools.hit(list, pos, HIT_PX * dlg.px()).get("id", ""))


## Cut the opening shown now (_opening()) into the wall, or place it freely. Returns its id, "" = not possible.
func add_opening(o: Dictionary) -> String:
	if o.is_empty():
		_say(I18n.t("Click on a wall.") if tool == "passage" else I18n.t("Click on a wall, or drag to place it freely."))
		return ""
	var list := items()
	var a := dlg.to_orig(o["a"])
	var b := dlg.to_orig(o["b"])
	var preset := _preset()
	var state := int(opts["state"]) if tool == "door" else 0
	var tol := 2.0 * _k()
	var id := ""
	if str(o["wall"]).is_empty():
		var w := LibPrepWallTools.make(PackedVector2Array([a, b]), preset, false, state)
		if LibPrepWallTools.taken(list, a, b, tol):
			_say(I18n.t("There is an opening here already."))
			return ""
		list.append(w)
		id = str(w["id"])
	else:
		var r := LibPrepWallTools.insert_opening(list, str(o["wall"]), a, b, bool(o["bent"]), preset, state, tol)
		if r.has("error"):
			_say(I18n.t("There is an opening here already.") if r["error"] == "taken" else I18n.t("An opening does not fit into the wall here."))
			return ""
		list = r["items"]
		id = r["id"]
	_put({"door": "Insert door", "window": "Insert window", "passage": "Open the wall"}[tool], list)
	select(id)
	dlg.refresh_panel()
	return id

# ================================================================ change what is selected

## Another type for the selected wall or opening.
func set_type(preset: String) -> void:
	var w := selection()
	if w.is_empty() or str(w["preset"]) == preset:
		return
	var n := w.duplicate()
	n["preset"] = preset
	if not preset in ["door", "secret"]:
		n["door_state"] = 0
	_put("Change opening" if LibPrepWallTools.is_opening(w) else "Change wall", LibPrepWallTools.replaced(items(), selected, [n]))
	dlg.refresh_panel()


func set_door_state(state: int) -> void:
	var w := selection()
	if w.is_empty() or int(w["door_state"]) == state:
		return
	var n := w.duplicate()
	n["door_state"] = state
	_put("Change opening", LibPrepWallTools.replaced(items(), selected, [n]))
	dlg.refresh_panel()


## Del: the active point, else the whole wall; an opening closes the wall again.
func remove_selected(whole: bool = false) -> void:
	var w := selection()
	if w.is_empty():
		return
	if LibPrepWallTools.is_opening(w):
		_put("Remove opening", LibPrepWallTools.close_opening(items(), selected))
		select("")
	elif vertex >= 0 and not whole:
		_put("Delete wall point", LibPrepWallTools.without_point(items(), selected, vertex))
		vertex = -1
	else:
		_put("Delete wall", LibPrepWallTools.replaced(items(), selected, []))
		select("")
	dlg.refresh_panel()


func _remove_piece(id: String, seg: int) -> void:
	var parts: Array = []
	var from := LibPrepWallTools.from_of(LibPrepWallTools.find(items(), id))
	for p in EdOps.wall_delete_segment(LibPrepWallTools.find(items(), id).duplicate(true), seg):
		LibPrepWallTools.made_own(p, from)
		parts.append(p)
	_put("Delete wall segment", LibPrepWallTools.replaced(items(), id, parts))
	select(id if not parts.is_empty() else "")
	dlg.refresh_panel()


func split() -> void:
	var w := selection()
	var n := (w.get("points", []) as Array).size()
	if w.is_empty() or LibPrepWallTools.is_opening(w) or vertex < 0 or (not bool(w["closed"]) and vertex in [0, n - 1]):
		_say(I18n.t("Click a point in the middle of a wall first."))
		return
	var parts: Array = []
	for p in EdOps.wall_split(w.duplicate(true), vertex):
		LibPrepWallTools.made_own(p, LibPrepWallTools.from_of(w))
		parts.append(p)
	_put("Split wall", LibPrepWallTools.replaced(items(), selected, parts))
	vertex = -1
	dlg.refresh_panel()


## Join the wall with the one that ends where its active end point lies.
func join() -> void:
	var w := selection()
	var n := (w.get("points", []) as Array).size()
	if w.is_empty() or LibPrepWallTools.is_opening(w) or bool(w["closed"]) or not vertex in [0, n - 1]:
		_say(I18n.t("Click the end point of a wall first."))
		return
	for r in LibPrepWallTools.joined(items(), selected, vertex):
		var o := LibPrepWallTools.find(items(), str(r["id"]))
		if r["id"] == selected or LibPrepWallTools.is_opening(o) or bool(o["closed"]) or not int(r["vertex"]) in [0, (o["points"] as Array).size() - 1]:
			continue
		# the common point last / first, so that exactly this end is joined
		var pa := Store.points(w["points"])
		if vertex == 0:
			pa.reverse()
		var pb := Store.points(o["points"])
		if int(r["vertex"]) != 0:
			pb.reverse()
		pa.append_array(pb.slice(1))
		var one := LibPrepWallTools.with_points(w, LibPrepWallTools.to_arr(pa), false)
		LibPrepWallTools.made_own(one, LibPrepWallTools.merged_from(w, o))
		var list := LibPrepWallTools.replaced(LibPrepWallTools.replaced(items(), str(r["id"]), []), selected, [one])
		list = LibPrepWallTools.tidied(list, [selected])
		_put("Join walls", list)
		vertex = -1
		dlg.refresh_panel()
		return
	_say(I18n.t("No other wall ends at this point."))


func remove_all() -> void:
	select("")
	_put("Remove all walls", [])
	dlg.refresh_panel()

# ================================================================ drag (select tool)

func _press_select(pos: Vector2, e: InputEventMouseButton) -> void:
	var px := dlg.px()
	var h := LibPrepWallTools.hit(shapes(), pos, HIT_PX * px, selected)
	if h.is_empty() or int(h["vertex"]) < 0:
		var o := _opening_at(pos)
		if not o.is_empty():
			h = {"id": o, "vertex": -1, "seg": 0, "point": pos}
	if h.is_empty():
		select("")
		return
	var id := str(h["id"])
	var w := LibPrepWallTools.find(items(), id)
	var opening := LibPrepWallTools.is_opening(w)
	if e.alt_pressed:
		select(id, int(h["vertex"]))
		if opening:
			remove_selected()
		elif int(h["vertex"]) >= 0:
			remove_selected()
		else:
			_remove_piece(id, int(h["seg"]))
		return
	select(id, int(h["vertex"]) if not opening else -1)
	_drag = {"press": pos, "vertex": int(h["vertex"]), "seg": int(h["seg"]), "point": h["point"], "opening": opening, "on": false}


func _start_drag(e: InputEventMouse) -> void:
	_drag["on"] = true
	var list := items()
	var v := int(_drag["vertex"])
	if bool(_drag["opening"]):
		var rail := LibPrepWallTools.rail(list, selected)
		if v < 0:
			# the whole opening: only along a straight wall
			_drag["slide"] = 2 if float(rail["back"]) >= 0.0 and float(rail["on"]) >= 0.0 else -1
		elif float(rail["back" if v == 0 else "on"]) >= 0.0:
			_drag["slide"] = 0 if v == 0 else 1
		_drag["dir"] = rail["dir"]
		_drag["text"] = "Move opening"
	else:
		_drag["text"] = "Move wall point"
		if v < 0:
			v = int(_drag["seg"]) + 1
			list = LibPrepWallTools.with_point(list, selected, v - 1, dlg.to_orig(_drag["point"]))
			_drag["text"] = "Insert wall point"
		vertex = v
	_drag["base"] = list
	if not _drag.has("slide"):
		var refs := LibPrepWallTools.joined(list, selected, v)
		if UI.cmd_pressed(e):
			refs = [{"id": selected, "vertex": v}] as Array[Dictionary]
		_drag["refs"] = refs
		var skip := {}
		for r in refs:
			if not skip.has(r["id"]):
				skip[r["id"]] = []
			(skip[r["id"]] as Array).append(int(r["vertex"]))
		if int(_drag["vertex"]) < 0:
			skip = {selected: range((LibPrepWallTools.find(list, selected)["points"] as Array).size())}
		_drag["skip"] = skip


func _move_drag(pos: Vector2, e: InputEventMouseMotion) -> void:
	if not bool(_drag["on"]):
		if pos.distance_to(_drag["press"]) < DRAG_PX * dlg.px():
			return
		_start_drag(e)
	var base: Array = _drag["base"]
	if _drag.has("slide"):
		var which := int(_drag["slide"])
		if which < 0:
			_say(I18n.t("This opening cannot slide: drag its ends, or remove it and set it again."))
			return
		var rail := LibPrepWallTools.rail(base, selected)
		var dir: Vector2 = rail["dir"]
		var by := (dlg.to_orig(pos) - dlg.to_orig(_drag["press"])).dot(dir)
		var grid := _grid(e)
		if not grid.is_empty():        # the moved end (the first one of a whole opening) on the grid
			var end: Vector2 = rail["b"] if which == 1 else rail["a"]
			by = (dlg.to_orig(MapGeo.snap_point(dlg.to_map(end + dir * by), grid, "half")) - end).dot(dir)
		_live = LibPrepWallTools.slid(base, selected, which, by, LibPrepWallTools.MIN_OPENING * LibPrepareDialog.CELL * _k())
	else:
		_live = LibPrepWallTools.moved(base, _drag["refs"], dlg.to_orig(_snap(pos, e, _drag["skip"])))
	_preview()


# the view follows as fast as it can redraw; the overlay always shows the newest state
func _preview() -> void:
	var now := Time.get_ticks_msec()
	if now - _shown_at < _shown_ms * 3:
		return
	for w: Dictionary in _live:
		if str(w["preset"]) != LibPrepWallTools.PASSAGE and not is_same(dlg.find_wall(str(w["id"])), w):
			dlg.preview_wall(w)
	_shown_at = Time.get_ticks_msec()
	_shown_ms = _shown_at - now


func _end_drag() -> void:
	var d := _drag
	var list := _live
	_drag = {}
	_live = []
	if not bool(d.get("on", false)) or list.is_empty():
		dlg.refresh_panel()
		return
	var ids: Array = []
	var was := items()
	for w: Dictionary in list:
		if JSON.stringify(w["points"]) != JSON.stringify(LibPrepWallTools.find(was, str(w["id"])).get("points", [])):
			ids.append(str(w["id"]))
	if not ids.is_empty():
		list = LibPrepWallTools.tidied(list, ids)
	if ids.is_empty() or list.is_empty():
		dlg.end_preview()
	else:
		_put(str(d["text"]), list)
	dlg.refresh_panel()

# ================================================================ input

func press(pos: Vector2, e: InputEventMouseButton) -> void:
	_msg = ""
	_cur = pos
	match tool:
		"select":
			_press_select(pos, e)
			if _drag.is_empty():
				dlg.refresh_panel()
		"wall":
			_add_point(pos, e)
		_:
			var there := _opening_at(pos)
			if not there.is_empty():
				select(there)
				dlg.refresh_panel()
				return
			var wall := _wall_at(pos)
			var at := pos if not wall.is_empty() else _snap(pos, e)
			_cut = {"wall": wall, "a": at, "b": at, "press": pos}
			_op = _opening(at, at, wall, e)


func motion(pos: Vector2, e: InputEventMouseMotion) -> void:
	_cur = pos
	if not _drag.is_empty():
		_move_drag(pos, e)
		return
	match tool:
		"select":
			_hover = LibPrepWallTools.hit(shapes(), pos, HIT_PX * dlg.px(), selected)
		"wall":
			_cur = _next_point(pos, e)
		_:
			if _cut.is_empty():
				var wall := _wall_at(pos) if _opening_at(pos).is_empty() else ""
				_op = _opening(pos, pos, wall, e) if not wall.is_empty() else {}
				return
			var a: Vector2 = _cut["a"]
			var b: Vector2 = a
			if pos.distance_to(_cut["press"]) > DRAG_PX * dlg.px():
				b = pos if not str(_cut["wall"]).is_empty() else _snap(pos, e)
				if str(_cut["wall"]).is_empty() and _on.is_empty() and not e.shift_pressed:
					b = LibPrepWallTools.straighten(a, b, 6.0 * dlg.px())
			_op = _opening(a, b, str(_cut["wall"]), e)


func release(_pos: Vector2, _e: InputEventMouseButton) -> void:
	if not _drag.is_empty():
		_end_drag()
	elif not _cut.is_empty():
		var o := _op
		_cut = {}
		_op = {}
		add_opening(o)


func right_click(_pos: Vector2, _e: InputEventMouseButton) -> void:
	if not _pts.is_empty():
		finish_wall()


func key(e: InputEventKey) -> bool:
	if not _drag.is_empty() or not _cut.is_empty():
		return false
	if e.keycode in [KEY_BACKSPACE, KEY_DELETE]:
		if not _pts.is_empty():
			undo()
			return true
		if not selected.is_empty() and not e.echo:
			remove_selected()
			return true
		return false
	if e.alt_pressed or e.shift_pressed or e.echo or UI.cmd_pressed(e) or tool != "select" or selected.is_empty():
		return false
	if e.keycode == KEY_X:
		split()
		return true
	if e.keycode == KEY_J:
		join()
		return true
	return false


func enter_key() -> bool:
	if _pts.is_empty():
		return false
	finish_wall()
	return true


func cancel_gesture() -> bool:
	if not _pts.is_empty():
		_pts.clear()
		_from = {}
		return true
	if not _cut.is_empty():
		_cut = {}
		_op = {}
		return true
	if not _drag.is_empty():
		var on := bool(_drag["on"])
		_drag = {}
		_live = []
		if on:
			dlg.end_preview()
			vertex = -1
		return on
	return false


func drop_selection() -> bool:
	if selected.is_empty():
		return false
	select("")
	dlg.refresh_panel()
	return true


func can_undo() -> bool:
	return _making or not _pts.is_empty()


## ⌘Z while drawing takes the last point back; while walls are being created it stops that.
func undo() -> bool:
	if _making:
		_drop_job()
		dlg.refresh_panel()
		return true
	if not _pts.is_empty():
		_pts.resize(_pts.size() - 1)
		if _pts.is_empty():
			_from = {}
		return true
	return cancel_gesture()

# ================================================================ from the zones

func _job() -> Array:
	return [dlg.mask.duplicate(), dlg.orig, {"rock": bool(opts["rock"]), "straighten": bool(opts["straighten"]), "eps": float(FINE[opts["fine"]])},
		{"walls": dlg.walls(), "passages": dlg.passages()}]


## Worker (or main thread): the complete new wall list.
static func _work(mask: Image, orig: Vector2, how: Dictionary, rec: Dictionary) -> Array:
	return ZoneOps.regenerate(ZoneOps.walls_from_zones(mask, orig, how), rec, orig, mask.get_size())


## "Create walls from zones". Runs on a worker; making() tells when it is done.
func create_walls() -> void:
	if _making or not dlg.has_zones():
		return
	_finish_drawn()
	cancel_gesture()
	_making = true
	_gen += 1
	var gen := _gen
	var job := _job()
	var was := dlg.walls()
	var was_p := dlg.passages()
	var ref: WeakRef = weakref(self)
	Store.spawn(func() -> void:
		var list := LibPrepWalls._work(job[0], job[1], job[2], job[3])
		(func() -> void:
			var me: LibPrepWalls = ref.get_ref()
			if me != null and is_instance_valid(me.dlg):
				me._made(gen, list, was, was_p)).call_deferred(), "Walls from zones", true)
	dlg.refresh_panel()


func making() -> bool:
	return _making


func _made(gen: int, list: Array, was: Array, was_p: Array) -> void:
	if gen != _gen or not _making:
		return
	_making = false
	if not is_same(was, dlg.walls()) or not is_same(was_p, dlg.passages()):
		create_walls()      # changed meanwhile: once more with the newest walls
		return
	var n := list.filter(ZoneOps.is_generated).size()
	var kept := list.filter(func(w: Dictionary) -> bool: return w.has("from")).size()
	var had := was.any(ZoneOps.is_generated)
	if n == 0 and kept == 0 and not had:
		_say(I18n.t("No walls: the zones have no border that needs one. Mark rooms as “Interior” first."))
	else:
		if n > 0 or had:   # only walls the user changed: the list stays as it is, no empty undo step
			select("")
			dlg.set_walls("Create walls from zones", list, was_p)
		var bits := PackedStringArray()
		if n > 0 or had:
			bits.append(I18n.t("Walls created: %d") % n)
		if kept > 0:
			bits.append(I18n.t("1 wall you changed was kept") if kept == 1 else I18n.t("%d walls you changed were kept") % kept)
		_say(" · ".join(bits))
	if dlg.current() == self:
		dlg.refresh_panel()

# ================================================================ drawing

func draw(ci: MapDrawNode, p: float) -> void:
	var list: Array = _live if not _live.is_empty() else items()
	var pose := dlg.pose()
	for w: Dictionary in list:
		if str(w["preset"]) == LibPrepWallTools.PASSAGE:
			_draw_passage(ci, pose * Store.v2(w["points"][0]), pose * Store.v2(w["points"][-1]), p, 1.0)
	if tool == "select" and _drag.is_empty() and not _hover.is_empty() and dlg.pointer_on_map():
		var s := _shape(str(_hover["id"]))
		if not s.is_empty():
			_draw_line(ci, s["pts"], bool(s["closed"]), Color(AppTheme.TEXT, 0.55), 2.0 * p)
			if int(_hover["vertex"]) >= 0:
				ci.draw_arc(_hover["point"], 8.0 * p, 0.0, TAU, 28, on_map(AppTheme.ACCENT), 1.6 * p, true)
	var sel := LibPrepWallTools.find(list, selected) if not selected.is_empty() else {}
	if not sel.is_empty():
		var pts: PackedVector2Array = pose * Store.points(sel["points"])
		_draw_line(ci, pts, bool(sel["closed"]), Color(0, 0, 0, 0.6), 6.0 * p)
		_draw_line(ci, pts, bool(sel["closed"]), on_map(AppTheme.ACCENT), 3.0 * p)
		for i in pts.size():
			_handle(ci, pts[i], on_map(AppTheme.ACCENT) if i == vertex else Color.WHITE, (6.0 if i == vertex else 4.5) * p)
		if LibPrepWallTools.is_opening(sel):
			_badge(ci, (pts[0] + pts[-1]) * 0.5, str(sel["preset"]), int(sel["door_state"]), 1.0)
		if not _drag.is_empty() and bool(_drag["on"]) and bool(_drag["opening"]):
			_label(ci, pts[-1], _cells(pts[0].distance_to(pts[-1])))
	if not _pts.is_empty():
		_draw_new(ci, p)
	elif tool == "wall" and _cur.is_finite() and dlg.pointer_on_map():
		_snap_mark(ci, p)
	if not _op.is_empty():
		_draw_opening(ci, p)


func _draw_line(ci: MapDrawNode, pts: PackedVector2Array, closed: bool, col: Color, width: float) -> void:
	var l := pts.duplicate()
	if closed and l.size() > 2:
		l.append(l[0])
	if l.size() > 1:
		ci.draw_polyline(l, col, width, true)


func _handle(ci: MapDrawNode, at: Vector2, col: Color, r: float) -> void:
	ci.draw_circle(at, r, Color(0, 0, 0, 0.8))
	ci.draw_circle(at, r * 0.7, col)


# where the next click goes: a ring on a wall point or line
func _snap_mark(ci: MapDrawNode, p: float) -> void:
	if _on in ["point", "line"]:
		ci.draw_arc(_cur, 9.0 * p, 0.0, TAU, 28, on_map(AppTheme.SUCCESS), 2.0 * p, true)
	_handle(ci, _cur, _color(str(opts["wall"])), 4.0 * p)


func _color(preset: String) -> Color:
	return on_map(AppTheme.SUCCESS) if preset == LibPrepWallTools.PASSAGE else Store.color(Model.WALL_PRESETS[preset]["color"])


func _draw_new(ci: MapDrawNode, p: float) -> void:
	var line := _pts.duplicate()
	if _cur.is_finite():
		line.append(_cur)
	_draw_line(ci, line, false, Color(0, 0, 0, 0.6), 5.0 * p)
	_draw_line(ci, line, false, _color(str(opts["wall"])), 3.0 * p)
	for i in _pts.size():
		_handle(ci, _pts[i], Color.WHITE if i == 0 else on_map(AppTheme.ACCENT), (6.0 if i == 0 and _pts.size() > 2 else 4.5) * p)
	if not _cur.is_finite():
		return
	_snap_mark(ci, p)
	if _from.is_empty() and _closes(_cur):
		_label(ci, _cur, I18n.t("Close##verb"))
	elif _cur.distance_to(_pts[-1]) > 2.0 * p and grid_known():
		_label(ci, _cur, _cells(_cur.distance_to(_pts[-1])))


func _draw_opening(ci: MapDrawNode, p: float) -> void:
	var a: Vector2 = _op["a"]
	var b: Vector2 = _op["b"]
	var preset := _preset()
	var alpha := 1.0 if not _cut.is_empty() else 0.8
	if preset == LibPrepWallTools.PASSAGE:
		ci.draw_line(a, b, Color(0, 0, 0, 0.8 * alpha), 8.0 * p, true)
		_draw_passage(ci, a, b, p, alpha)
	else:
		ci.draw_line(a, b, Color(0, 0, 0, 0.7 * alpha), 8.0 * p, true)
		ci.draw_line(a, b, Color(_color(preset), alpha), 5.0 * p, true)
	for q: Vector2 in [a, b]:
		_handle(ci, q, on_map(AppTheme.ACCENT) if bool(_op["snapped"]) else Color.WHITE, 4.5 * p)
	_label(ci, b, _cells(a.distance_to(b)))


# dashed, with a bar at both ends
func _draw_passage(ci: MapDrawNode, a: Vector2, b: Vector2, p: float, alpha: float) -> void:
	var col := Color(_color(LibPrepWallTools.PASSAGE), alpha)
	var bar := (b - a).normalized().orthogonal() * 6.0 * p
	for d: Array in [[Color(0, 0, 0, 0.6 * alpha), 4.5], [col, 2.2]]:
		ci.draw_dashed_line(a, b, d[0], float(d[1]) * p, 4.0 * p)
		for q: Vector2 in [a, b]:
			ci.draw_line(q - bar, q + bar, d[0], float(d[1]) * p, true)
	if a.distance_to(b) > 34.0 * p:
		_badge(ci, (a + b) * 0.5, LibPrepWallTools.PASSAGE, 0, alpha)


# the same badge as MapView gives the doors
func _badge(ci: MapDrawNode, at: Vector2, preset: String, state: int, alpha: float) -> void:
	if preset in ["door", "secret"]:
		var col := Color("#e5484d") if state == Model.DOOR_LOCKED else (Color("#46a758") if state == Model.DOOR_OPEN else Color("#f5a524"))
		dlg.view._draw_badge(ci, at, col, "lock" if state == Model.DOOR_LOCKED else ("door-open" if state == Model.DOOR_OPEN else "door-closed"), 10.0, preset == "secret", alpha)
	else:
		dlg.view._draw_badge(ci, at, _color(preset), str(ICONS[preset]), 9.0, false, alpha)


func _cells(map_px: float) -> String:
	var n := map_px / LibPrepareDialog.CELL
	return I18n.t("1 cell") if is_equal_approx(n, 1.0) else I18n.t("%s cells") % EdOps.num(snappedf(n, 0.05), 0.05)


# text beside a map position, the same size at every zoom, never outside the view
func _label(ci: MapDrawNode, at: Vector2, text: String) -> void:
	var font := ThemeDB.fallback_font
	var fs := UI.s(13)
	var k := dlg.view.get_px_size()
	var pad := UI.sv(6, 3)
	var box := Rect2(Vector2.ZERO, font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs) + pad * 2.0)
	var off := UI.sv(14, 14) * k
	var room: Rect2 = dlg.view.get_view_rect()
	var pos := at + Vector2(off.x, -off.y - box.size.y * k)
	if pos.x + box.size.x * k > room.end.x:
		pos.x = at.x - off.x - box.size.x * k
	if pos.y < room.position.y:
		pos.y = at.y + off.y
	ci.draw_set_transform(pos, 0.0, Vector2(k, k))
	ci.draw_style_box(EdTool._label_box(), box)
	ci.draw_string(font, pad + Vector2(0, font.get_ascent(fs)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

# ================================================================ panel

func build_panel(panel: SePanel) -> void:
	var w := selection()
	if w.is_empty() or vertex >= (w["points"] as Array).size():
		vertex = -1
	if w.is_empty():
		selected = ""        # gone (undo)
	var body := panel.body
	if tool == "select":
		if not w.is_empty():
			var preset := str(w["preset"])
			panel.set_head(str(ICONS.get(preset, "brick-wall")), _type_label(preset, true), I18n.t(str(TYPE_TIPS[preset])))
			_build_selected(body, w)
			return
		panel.set_head("brick-wall", I18n.t("Walls & openings"), I18n.t("The walls run along the borders of the zones. Here you correct them and add doors and windows."))
		_build_generate(body)
		if filled():
			body.add_child(UI.sep())
			body.add_child(_summary())
		body.add_child(_view_options())
		return
	var def := {}
	for d: Dictionary in tools():
		if d["id"] == tool:
			def = d
	if def.is_empty():
		return
	var info := {"wall": I18n.t("Draws walls by hand, for example where the zones have no border."), "door": I18n.t("Cuts a door into a wall."),
		"window": I18n.t("Cuts a window into a wall: sight and light pass, nobody walks through."), "passage": I18n.t("Opens a wall for good, for example at a cave mouth or an archway.")}
	panel.set_head(str(def["icon"]), str(def["label"]), info[tool])
	if tool == "wall":
		body.add_child(_types(LibPrepWallTools.WALL_TYPES, str(opts["wall"]), func(t: String) -> void:
			opts["wall"] = t
			dlg.refresh_panel()))
		body.add_child(_small(I18n.t(str(TYPE_TIPS[opts["wall"]]))))
	elif tool == "door":
		body.add_child(_types(["door", "secret"], str(opts["door"]), func(t: String) -> void:
			opts["door"] = t
			dlg.refresh_panel()))
		body.add_child(_small(I18n.t("At the start")))
		body.add_child(_states(int(opts["state"]), func(s: int) -> void: opts["state"] = s))
	var form := EdForm.new().bind_dict(opts, func(_path: String) -> void: dlg.refresh())
	form.name = "ToolOptions"
	form.label_width = 76.0
	if tool != "wall":
		form.spin(I18n.t("Width"), "width", 0.5, 10.0, 0.5, I18n.t(" cells"))
	var grid := form.check(I18n.t("Snap to the grid"), "grid", I18n.t("Hold ⇧ to place freely"))
	grid.name = "SnapGrid"
	if not grid_known():
		grid.disabled = true
		grid.tooltip_text = I18n.t("The grid of this picture is not known yet. Set it in step 1.")
	body.add_child(form)
	if tool == "wall":
		body.add_child(_small(I18n.t("Points snap to wall ends and wall lines. Hold ⇧ to place freely.")))
	if not w.is_empty():
		body.add_child(UI.sep())
		var head := UI.label(I18n.t("Selected: %s") % _type_label(str(w["preset"]), true))
		head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(head)
		_build_selected(body, w)
	elif dlg.walls().is_empty() and dlg.has_zones():
		body.add_child(UI.sep())
		_build_generate(body)


func _type_label(preset: String, long: bool = false) -> String:
	if preset == LibPrepWallTools.PASSAGE:
		return I18n.t("Open passage")
	if long and preset in ["terrain", "invisible", "ethereal"]:
		return "%s: %s" % [I18n.t("Wall"), I18n.t(str(Model.WALL_PRESETS[preset]["label"]))]
	return I18n.t(str(Model.WALL_PRESETS[preset]["label"]))


func _small(text: String) -> Label:
	var l := UI.muted(text, true)
	l.theme_type_variation = "Small"
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


func _types(list: Array, now: String, pick: Callable) -> Control:
	var group := ButtonGroup.new()
	var row := UI.flow([], 6)
	row.name = "Types"
	for t: String in list:
		var c := UI.chip(_type_label(t), t == now)
		c.name = "Type_" + t
		c.button_group = group
		c.tooltip_text = I18n.t(str(TYPE_TIPS[t]))
		c.pressed.connect(pick.bind(t))
		row.add_child(c)
	return row


func _states(now: int, pick: Callable) -> Control:
	var group := ButtonGroup.new()
	var row := UI.flow([], 6)
	row.name = "DoorState"
	for d: Array in [[I18n.t("Closed##door"), Model.DOOR_CLOSED], [I18n.t("Open##door"), Model.DOOR_OPEN], [I18n.t("Locked##door"), Model.DOOR_LOCKED]]:
		var c := UI.chip(str(d[0]), int(d[1]) == now)
		c.name = "State%d" % int(d[1])
		c.button_group = group
		c.pressed.connect(pick.bind(int(d[1])))
		row.add_child(c)
	return row


func _build_selected(body: Control, w: Dictionary) -> void:
	var opening := LibPrepWallTools.is_opening(w)
	body.add_child(_small(I18n.t("Type")))
	body.add_child(_types(LibPrepWallTools.OPENING_TYPES if opening else LibPrepWallTools.WALL_TYPES, str(w["preset"]), set_type))
	if str(w["preset"]) in ["door", "secret"]:
		body.add_child(_small(I18n.t("At the start")))
		body.add_child(_states(int(w["door_state"]), set_door_state))
	if opening:
		var gone := UI.button(I18n.t("Remove"), "trash-2", remove_selected, "", I18n.t("The wall is closed again here (Del)"))
		gone.name = "RemoveOpening"
		body.add_child(gone)
		return
	var row := UI.flow([], 6)
	row.name = "WallActions"
	var n := (w["points"] as Array).size()
	var closed := bool(w["closed"])
	if vertex >= 0:
		var del := UI.button(I18n.t("Delete point"), "minus", remove_selected, "", I18n.t("Del or ⌥click"))
		del.name = "DeletePoint"
		row.add_child(del)
		if closed or not vertex in [0, n - 1]:
			var cut := UI.button(I18n.t("Split"), "scissors", split, "", I18n.t("Two walls that meet at this point (X)"))
			cut.name = "Split"
			row.add_child(cut)
		else:
			var link := UI.button(I18n.t("Join"), "link", join, "", I18n.t("One wall with the one that ends at this point (J)"))
			link.name = "Join"
			row.add_child(link)
	var all := UI.button(I18n.t("Delete wall"), "trash-2", remove_selected.bind(true), "", "" if vertex >= 0 else I18n.t("Del"))
	all.name = "DeleteWall"
	row.add_child(all)
	body.add_child(row)
	if ZoneOps.is_generated(w):
		body.add_child(_small(I18n.t("Made from the zones. Once you change it, it is yours and stays when walls are created again.")))


func _build_generate(body: Control) -> void:
	var again := dlg.walls().any(ZoneOps.is_generated)
	var make := UI.button(I18n.t("Create walls again") if again else I18n.t("Create walls from zones"), "wand-sparkles", create_walls, "" if again else "Primary",
		I18n.t("Your own walls, doors, windows and passages stay."))
	make.name = "CreateWalls"
	make.disabled = _making or not dlg.has_zones()
	body.add_child(make)
	if not dlg.has_zones():
		body.add_child(_small(I18n.t("There are no zones yet. Set them in step 2, or draw the walls yourself.")))
		return
	if _making:
		body.add_child(busy_row(I18n.t("Creating the walls …")))
	var form := EdForm.new().bind_dict(opts)
	form.name = "GenerateOptions"
	form.label_width = 90.0
	var fine := form.option(I18n.t("Accuracy"), "fine", [[I18n.t("Exact (many points)"), "fine"], [I18n.t("Normal"), "normal"], [I18n.t("Simple (few points)"), "coarse"]])
	fine.fit_to_longest_item = false      # the panel keeps its width
	form.check(I18n.t("Straighten nearly straight walls"), "straighten")
	form.check(I18n.t("Also between rock and outside"), "rock")
	EdOps.wrap_checks(form)
	body.add_child(form)
	body.add_child(_small(I18n.t("Entrances are closed too: open them with “Open passage” or a door.")))


func _summary() -> Control:
	var n := {"walls": 0, "doors": 0, "windows": 0, "passages": dlg.passages().size()}
	for w: Dictionary in dlg.walls():
		n["doors" if str(w["preset"]) in ["door", "secret"] else ("windows" if str(w["preset"]) == "window" else "walls")] += 1
	var box := UI.vbox([], 6)
	box.name = "Summary"
	var parts := PackedStringArray()
	for row: Array in [["walls", "1 wall", "%d walls"], ["doors", "1 door", "%d doors"], ["windows", "1 window", "%d windows"],
			["passages", "1 open passage", "%d open passages"]]:
		var c := int(n[row[0]])
		if c > 0:
			parts.append(I18n.t(row[1]) if c == 1 else I18n.t(row[2]) % c)
	box.add_child(_small(", ".join(parts)))
	var clear := UI.button(I18n.t("Remove all"), "trash-2", remove_all, "Flat", I18n.t("Removes all walls and openings. You can undo it."))
	clear.name = "RemoveAll"
	clear.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(clear)
	return box


func _view_options() -> Control:
	var c := UI.check(I18n.t("Show zones"), bool(opts["zones"]), func(on: bool) -> void:
		opts["zones"] = on
		_show_zones())
	c.name = "ShowZones"
	return c
