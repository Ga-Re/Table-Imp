class_name MapFitSession
extends RefCounted
## wave 11 (KEY fitsession): the 3-step "Align map …" session — OFFSET → SIZE → REFINE — independent of its host (map
## editor, Play, the library dialog, tests). Pure state machine in MAP space (the MapAlignGesture shape): the host feeds
## pointer / key events (or InputEvents through input()), shows the result live through `apply_pose` and draws draw()
## into its tool layer (MapView.tool_overlay — never the loupe, never the TV). Maths: MapFit (map_fit.gd).
##
## The pose is a map_image dictionary (pos = top-left of the shown picture, scale, stretch, rotation, flip_h / flip_v);
## `natural` = the unscaled picture size (MapImage.get_size() = ORIGINAL picture px, so result().record is in the
## record's px space). Map objects / scene items convert through object_pose() / apply_object_pose() and are
## uniform_only (Refine disabled with a reason, user decision M12 / D4).
##
##   OFFSET  the crosshair sits on the scene lattice node nearest the visible centre of the picture; dragging moves the
##           picture under it (pointer delta × gain). Double-click moves the crosshair to another node.
##   SIZE    the scene cell at the crosshair is highlighted; dragging scales about the picture point under the crosshair
##           (anchor_local): aspect_lock on = uniform (radial drag), off = per map axis. Trackpad pinch scales too.
##           Quick fit "Two crossings" (the wave-10 MapAlign solve, moved here; square + iso grids): mark two crossings
##           of the picture's grid cols × rows cells apart → one similarity, optionally with free rotation.
##   REFINE  a handle on the lattice node nearest the cursor (≥ MIN_HANDLE_CELLS from the anchor; with the current
##           scale the picture's lattice node there IS that scene node). Dragging PULLS the picture point under the
##           handle (the loupe stays on the handle): the GM pulls until the map's own crossing sits on the handle. X and
##           Y are scaled SEPARATELY with the anchor fixed (aspect_lock → false); the picture's axes are used, so at
##           90° / 270° a vertical pull changes the picture's X.
## ⌘ / Ctrl held (read from the event's modifiers) = fine (gain FINE_GAIN); toggling it mid-drag re-anchors (no jump).
## Arrow keys nudge 1 screen px (⇧ = 10). ⌘Z = one step back (the last gesture; at a step's start: the previous step).
## Esc = cancel (the start pose comes back). Enter = next / done. One session = ONE undo step in the host.

signal changed
signal pose_changed(pose: Dictionary)
signal finished(ok: bool)
## ⌘Z / Back brought back an older scene grid (a grid-type change was undone): the host must put its own grid (the
## map's, the dialog's chooser) back to `p_grid`; a set_grid() call from that handler only adopts it (fitsession-fix).
signal grid_restored(p_grid: Dictionary)

enum { OFFSET, SIZE, REFINE }
const STEP_KEYS: Array[String] = ["offset", "size", "refine"]
## English labels (translate at display).
const STEP_LABELS: Array[String] = ["Offset", "Size", "Refine"]
const FINE_GAIN := 0.2
## Refine handles are at least this many cells away from the anchor (a short lever is imprecise).
const MIN_HANDLE_CELLS := 2.0
## Screen px: a press this close to the shown handle grabs it (else the node nearest the press becomes the handle).
const HANDLE_PICK_PX := 14.0
## Two pinches further apart than this (ms) are separate gestures = separate undo entries (fitsession-fix).
const PINCH_GAP_MS := 350
const MIN_FACTOR := 0.0005
const MAX_FACTOR := 2000.0

## English reasons (translate at display).
const WHY_UNIFORM := "Objects and scene pictures keep their proportions – Refine works on map pictures only."
const WHY_TWO_HEX := "Hex grids have no line crossings – use Size and Refine instead."
const WHY_NO_GRID := "This map has no grid to align to."

## The thing being aligned: {kind, id} (the host's own keys).
var target: Dictionary = {}
var grid: Dictionary = {}
var natural := Vector2.ONE
var pose: Dictionary = {}
var base: Dictionary = {}
var step := OFFSET
var crosshair := Vector2.ZERO
## Picture-local px under the crosshair (taken when SIZE starts; the pivot of SIZE / REFINE).
var anchor_local := Vector2.ZERO
var aspect_lock := true
var uniform_only := false
var uniform_reason := WHY_UNIFORM
## false = `natural` is not the picture's original px (e.g. a composite) → result().record stays {}.
var natural_is_picture := true
## Map px per screen px (the host keeps it current: MapView.get_px_size()). Nudges move by these (physical) px.
var px := 1.0
## Logical → physical px (UI.scale; the host sets it): gizmo sizes and the handle pick radius are logical px.
var ui_scale := 1.0
## Visible map rect (crosshair start, default refine handle); the host keeps it current.
var view_rect := Rect2()
var loupe_zoom := 3
var show_grid := true
## Live preview: called with `pose` after every change (the host writes it to its map / override).
var apply_pose: Callable
# two crossings (SIZE quick fit)
var two_mode := false
var two_cols := 1
var two_rows := 1
var two_free := false
var two_a := Vector2.INF
# pointer
var hover := Vector2.INF
## REFINE: the handle = a scene lattice node (map px; INF = none yet) and the picture point it pulls (picture px, taken
## under the handle when a drag starts).
var handle_node := Vector2.INF
var handle_local := Vector2.INF
var dragging := ""            # "" | offset | size | refine | two
var ended := ""               # "" | done | cancel

var _hist: Array[Dictionary] = []
var _entry_idx: Dictionary = {}   # step → history index of the snapshot taken when it was entered
var _press := Vector2.ZERO
var _fine := false
var _drag_pose: Dictionary = {}   # the re-anchor base of a drag (moves on a ⌘ toggle)
var _drag_start: Dictionary = {}  # the snapshot at the press (history entry + what Esc restores; never re-anchored)
var _drag_handle := Vector2.ZERO  # REFINE: where the pulled point was when the drag (re-)anchored
var _moved := false
var _push_pending := false
var _coalesce := ""                # "nudge" / "pinch": consecutive ones share one history entry (reset by every other push)
var _pinch_ms := -100000           # ticks of the last pinch (a pause > PINCH_GAP_MS starts a new entry)
var _restoring := false            # inside _restore's grid_restored emission: set_grid only adopts
var _start_factor := Vector2.ONE
## The host goes on after the last step ("Prepare map"): the hint says "Enter next" there too.
var goes_on := false


# ================================================================ start

## Why a session cannot run on this grid ("" = it can) — English, translate at display.
static func why_not(p_grid: Dictionary) -> String:
	return WHY_NO_GRID if MapGeo.grid_type(p_grid) == "none" else ""


## Start on a pose (copied) of a picture with unscaled size `p_natural` over the scene grid `p_grid`. opts:
## uniform_only (bool), uniform_reason (English), natural_is_picture (bool, default true), view_rect (Rect2), px (float),
## loupe_zoom (int, default MapLoupe.remembered_zoom()), apply_pose (Callable). Returns false if the grid has none.
func begin(p_target: Dictionary, p_pose: Dictionary, p_natural: Vector2, p_grid: Dictionary, opts: Dictionary = {}) -> bool:
	if not why_not(p_grid).is_empty() or p_natural.x <= 0.0 or p_natural.y <= 0.0:
		return false
	target = p_target
	grid = p_grid.duplicate(true)
	natural = p_natural
	pose = p_pose.duplicate(true)
	base = p_pose.duplicate(true)
	uniform_only = bool(opts.get("uniform_only", false))
	uniform_reason = str(opts.get("uniform_reason", WHY_UNIFORM))
	natural_is_picture = bool(opts.get("natural_is_picture", true))
	view_rect = opts.get("view_rect", Rect2()) if opts.get("view_rect") is Rect2 else Rect2()
	px = maxf(0.000001, float(opts.get("px", 1.0)))
	loupe_zoom = MapLoupe.clamp_zoom(int(opts.get("loupe_zoom", MapLoupe.remembered_zoom())))
	if opts.get("apply_pose") is Callable:
		apply_pose = opts["apply_pose"]
	step = OFFSET
	aspect_lock = true
	_start_factor = MapProps.factor(pose)
	crosshair = MapGeo.lattice_node(_visible_center(), grid)
	anchor_local = _local(crosshair)
	_hist.clear()
	_entry_idx.clear()
	ended = ""
	changed.emit()
	return true


func active() -> bool:
	return not target.is_empty() and ended.is_empty()


# ================================================================ geometry helpers

func cell_px() -> float:
	return MapGeo.grid_px(grid)


func scene_type() -> String:
	var t := MapGeo.grid_type(grid)
	return t if MapFit.GRID_TYPES.has(t) else "square"


func quarter() -> int:
	return MapProps.quarter(Store.f(pose.get("rotation", 0.0)))


func right_angle() -> bool:
	return MapProps.is_right_angle(Store.f(pose.get("rotation", 0.0)))


## The picture's own lattice type (hex rows ↔ columns at odd quarter turns).
func picture_type() -> String:
	return MapFit.scene_type_for(scene_type(), quarter())


func xform() -> Transform2D:
	return MapFit.xform(pose, natural)


func _local(map_p: Vector2) -> Vector2:
	return xform().affine_inverse() * map_p


func _map(local_p: Vector2) -> Vector2:
	return xform() * local_p


## Map-space bounding box of the shown picture.
func picture_bounds() -> Rect2:
	var xf := xform()
	var r := Rect2(xf * Vector2.ZERO, Vector2.ZERO)
	for c: Vector2 in [Vector2(natural.x, 0), natural, Vector2(0, natural.y)]:
		r = r.expand(xf * c)
	return r


func _visible_center() -> Vector2:
	var b := picture_bounds()
	if view_rect.has_area() and b.intersects(view_rect):
		return b.intersection(view_rect).get_center()
	return b.get_center()


## Picture px per cell along the picture's x / y axis at the current factor.
func picture_ppc() -> Vector2:
	var f := MapProps.factor(pose)
	var k := MapFit.axis_k(picture_type(), quarter())
	var g := cell_px()
	return Vector2(g * k.x / maxf(0.000001, f.x), g * k.y / maxf(0.000001, f.y))


## The picture's lattice as a record anchored at the picture point under the crosshair.
func live_record() -> Dictionary:
	var t := picture_type()
	var p := picture_ppc()
	var a := _local(crosshair)
	return MapFit.make(t, p, a - p * MapFit.node0(t), aspect_lock)


## The scene cell highlighted in SIZE (at the crosshair: square = the cell right / below the crossing, iso = the diamond
## below its top vertex, hex = the hex around the centre).
func highlight_cell() -> Vector2i:
	var g := cell_px()
	match scene_type():
		"square":
			return MapGeo.cell_of(crosshair + Vector2(0.5, 0.5) * g, grid)
		"iso":
			return MapGeo.cell_of(crosshair + Vector2(0.0, 0.5 * MapGeo.ISO_H * g), grid)
	return MapGeo.cell_of(crosshair, grid)


func highlight_polygon() -> PackedVector2Array:
	return MapGeo.cell_polygon(highlight_cell(), grid)


## The handle's map position (REFINE: a scene node), INF if none.
func handle_map() -> Vector2:
	return handle_node


## Where the pulled picture point is now (REFINE, while / after a pull), INF if none.
func pulled_map() -> Vector2:
	return _map(handle_local) if handle_local.is_finite() else Vector2.INF


## Where the loupe looks (map px): OFFSET the crosshair; SIZE the pointer (dragging / hovering) else the far corner of the
## highlighted cell; REFINE the handle.
func loupe_focus() -> Vector2:
	match step:
		SIZE:
			if hover.is_finite():
				return hover
			var poly := highlight_polygon()
			return poly[2] if poly.size() > 2 else crosshair
		REFINE:
			var h := handle_map()
			if h.is_finite():
				return h
			return hover if hover.is_finite() else crosshair
	return crosshair


# ================================================================ steps

func refine_ok() -> bool:
	return why_no_refine().is_empty()


## Why REFINE is not available ("" = it is) — English, translate at display.
func why_no_refine() -> String:
	if uniform_only:
		return uniform_reason
	if not right_angle():
		return MapFit.WHY_ROTATED
	return ""


func two_ok() -> bool:
	return why_no_two().is_empty()


func why_no_two() -> String:
	return WHY_TWO_HEX if scene_type() in ["hex_h", "hex_v"] else ""


func can_next() -> bool:
	return step == OFFSET or (step == SIZE and refine_ok())


func can_back() -> bool:
	return step > OFFSET


func next() -> bool:
	if not active() or not can_next():
		return false
	_end_drag()
	_push()
	_entry_idx[step + 1] = _hist.size() - 1
	if step == OFFSET:
		anchor_local = _local(crosshair)
	step += 1
	two_mode = false
	if step == REFINE:
		_default_handle()
	changed.emit()
	return true


## Back to the previous step exactly as it was left (this step's changes are dropped).
func back() -> bool:
	if not active() or not can_back():
		return false
	_end_drag()
	var idx := int(_entry_idx.get(step, -1))
	if idx < 0 or idx >= _hist.size():
		return false
	var s: Dictionary = _hist[idx]
	_hist.resize(idx)
	_entry_idx.erase(step)
	_restore(s)
	return true


## Go to a step (chips): earlier = back() until there, later = next() while possible.
func go_to(s: int) -> bool:
	if not active():
		return false
	while step > s:
		if not back():
			return false
	while step < s:
		if not next():
			return false
	return true


## ⌘Z: undo the last gesture of this session (at a step's start: return to the previous step). False = nothing left.
func step_back() -> bool:
	if not active():
		return false
	_end_drag()
	if _hist.is_empty():
		return false
	var s: Dictionary = _hist.pop_back()
	for k: int in _entry_idx.keys():
		if int(_entry_idx[k]) >= _hist.size():
			_entry_idx.erase(k)
	_restore(s)
	return true


func done() -> void:
	if not active():
		return
	_end_drag()
	ended = "done"
	MapLoupe.remember_zoom(loupe_zoom)
	changed.emit()
	finished.emit(true)


## Esc: the start pose comes back.
func cancel() -> void:
	if not active():
		return
	_end_drag()
	pose = base.duplicate(true)
	ended = "cancel"
	_emit_pose()
	finished.emit(false)


## {pose, record, aspect_lock, changed}: record = the picture's alignment record relative to the scene grid (anchored
## at the crosshair node; {} for a free angle / a non-picture `natural`).
func result() -> Dictionary:
	var rec := {}
	if natural_is_picture and right_angle():
		var t := picture_type()
		var p := picture_ppc()
		var a := _local(crosshair)
		rec = MapFit.make(t, p, a - p * MapFit.node0(t), aspect_lock, "user")
	var out := pose.duplicate(true)
	_free_fit(out, base)
	return {"pose": out, "record": rec, "aspect_lock": aspect_lock, "changed": not _same_pose(pose, base)}


## An aligned pose is a FREE placement: a changed pose with fit image / grid / stretch becomes "free" (else the editor's
## refit would recompute it and lose the alignment; fitsession-fix). The start pose keeps its own fit.
static func _free_fit(p: Dictionary, p_base: Dictionary) -> void:
	if str(p.get("fit", "free")) != "free" and not _same_pose(p, p_base):
		p["fit"] = "free"


static func _same_pose(a: Dictionary, b: Dictionary) -> bool:
	for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v"]:
		if var_to_str(a.get(k)) != var_to_str(b.get(k)):
			return false
	return true


# ================================================================ settings from the bar

## Aspect lock (SIZE): on = uniform drags, off = per map axis. Uniform-only targets always keep it on. REFINE pulls are
## always per axis (they switch it off).
func set_aspect_lock(on: bool) -> void:
	if uniform_only:
		on = true
	if aspect_lock == on:
		return
	aspect_lock = on
	_coalesce = ""
	changed.emit()


func set_loupe_zoom(k: int) -> void:
	k = MapLoupe.clamp_zoom(k)
	if k == loupe_zoom:
		return
	loupe_zoom = k
	MapLoupe.remember_zoom(k)
	changed.emit()


func set_show_grid(on: bool) -> void:
	show_grid = on
	changed.emit()


## Two crossings quick fit (SIZE only, square / iso grids).
func set_two_mode(on: bool) -> void:
	on = on and step == SIZE and two_ok()
	two_mode = on
	_coalesce = ""
	two_a = Vector2.INF
	if dragging == "two":
		dragging = ""
	changed.emit()


## The scene grid changed (e.g. the bar's grid type): the alignment starts again at OFFSET — the crosshair goes to the
## nearest node of the new grid and the picture point under it becomes the pivot (a SIZE / REFINE pivot taken on the old
## lattice is no node of the new one; fitsession-fix). One history entry: ⌘Z brings the old grid and step back and
## emits grid_restored. While that signal runs (the host follows), a call here only adopts the grid.
func set_grid(p_grid: Dictionary) -> void:
	if why_not(p_grid) != "":
		return
	if _restoring:
		grid = p_grid.duplicate(true)
		return
	if var_to_str(p_grid) == var_to_str(grid):
		return
	_end_drag()
	_push()
	grid = p_grid.duplicate(true)
	crosshair = MapGeo.lattice_node(crosshair, grid)
	step = OFFSET
	anchor_local = _local(crosshair)
	two_mode = false
	two_a = Vector2.INF
	handle_node = Vector2.INF
	handle_local = Vector2.INF
	changed.emit()


func set_crosshair(map_p: Vector2) -> void:
	if step != OFFSET:
		return
	_push()
	crosshair = MapGeo.lattice_node(map_p, grid)
	anchor_local = _local(crosshair)
	changed.emit()


# ================================================================ input

static func mods_of(e: InputEvent) -> Dictionary:
	var m := e as InputEventWithModifiers
	if m == null:
		return {"cmd": false, "shift": false, "alt": false}
	return {"cmd": UI.cmd_pressed(m), "shift": m.shift_pressed, "alt": m.alt_pressed}


## Feed an InputEvent of the host's map control (map_pos = the pointer in map px). Returns true if consumed. Handles the
## left button, motion, trackpad pinch (SIZE), ⌥+wheel (loupe zoom) and keys (see key()).
func input(e: InputEvent, map_pos: Vector2) -> bool:
	if not active():
		return false
	if e is InputEventKey:
		return key(e as InputEventKey)
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.alt_pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			if mb.pressed:
				set_loupe_zoom(loupe_zoom + (1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1))
			return true
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false
		if mb.pressed:
			press(map_pos, mods_of(mb), mb.double_click)
		else:
			release(map_pos, mods_of(mb))
		return true
	if e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		motion(map_pos, mods_of(mm))
		return dragging != ""
	if e is InputEventMagnifyGesture:
		if step != SIZE:
			return false
		magnify((e as InputEventMagnifyGesture).factor, mods_of(e))
		return true
	return false


## Keys: Esc cancel (in Two crossings: leave it), Enter next / done, ⌘Z step back, arrows nudge (⇧ = 10 px).
func key(e: InputEventKey) -> bool:
	if not active() or not e.pressed:
		return false
	if UI.is_cmd_key(e, KEY_Z):
		if not e.echo:
			step_back()
		return true
	if UI.is_cmd_key(e, KEY_Z, true) or UI.is_cmd_key(e, KEY_Y):
		return true   # redo: consumed and ignored (the host's redo must not run mid-session — ONE undo step, M12)
	if UI.cmd_pressed(e) or e.alt_pressed:
		return false
	match e.keycode:
		KEY_ESCAPE:
			if e.echo:
				return true
			if two_mode:
				set_two_mode(false)
			elif dragging != "":
				_abort_drag()
			else:
				cancel()
			return true
		KEY_ENTER, KEY_KP_ENTER:
			if not e.echo:
				if can_next():
					next()
				else:
					done()
			return true
		KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN:
			var d := Vector2i(int(e.keycode == KEY_RIGHT) - int(e.keycode == KEY_LEFT), int(e.keycode == KEY_DOWN) - int(e.keycode == KEY_UP))
			nudge(d, e.shift_pressed)
			return true
	return false


func press(p: Vector2, mods: Dictionary = {}, double_click: bool = false) -> void:
	if not active():
		return
	hover = p
	_end_drag()
	_coalesce = ""
	if two_mode:
		if two_a == Vector2.INF:
			two_a = p
			dragging = "two"
			_press = p
		else:
			_finish_two(p)
		changed.emit()
		return
	if double_click and step == OFFSET:
		set_crosshair(p)
		return
	_fine = bool(mods.get("cmd", false))
	_press = p
	_drag_pose = pose.duplicate(true)
	_drag_start = _snap_of(pose)
	_moved = false
	_push_pending = true
	match step:
		OFFSET:
			dragging = "offset"
		SIZE:
			dragging = "size"
		REFINE:
			if refine_ok():
				var h := handle_map()
				if not h.is_finite() or h.distance_to(p) > HANDLE_PICK_PX * px * ui_scale:
					_pick_handle(p)
				if handle_node.is_finite():
					handle_local = _local(handle_node)
					dragging = "refine"
					_drag_handle = handle_node
	changed.emit()


func motion(p: Vector2, mods: Dictionary = {}) -> void:
	if not active():
		return
	hover = p
	if dragging == "" or dragging == "two":
		if step == REFINE and dragging == "" and refine_ok():
			_pick_handle(p)
		changed.emit()
		return
	var fine := bool(mods.get("cmd", false))
	if fine != _fine:
		# re-anchor: the gain changes from here on, nothing jumps
		_fine = fine
		_press = p
		_drag_pose = pose.duplicate(true)
		_drag_handle = pulled_map()
		return
	var g := FINE_GAIN if _fine else 1.0
	var d := (p - _press) * g
	if not _moved and d.length() < 0.000001:
		return
	if _push_pending:
		_hist.append(_drag_start.duplicate(true))
		_push_pending = false
		_coalesce = ""
	_moved = true
	match dragging:
		"offset":
			var pos := Store.v2(_drag_pose.get("pos", [0, 0])) + d
			pose["pos"] = [pos.x, pos.y]
		"size":
			_drag_size(_press + d)
		"refine":
			_refine_to(_drag_handle + d)
	_emit_pose()


func release(p: Vector2, mods: Dictionary = {}) -> void:
	if not active():
		return
	hover = p
	if dragging == "two":
		if p.distance_to(two_a) > 6.0 * px * ui_scale:
			_finish_two(p)
		else:
			dragging = ""
		changed.emit()
		return
	if dragging == "":
		return
	motion(p, mods)
	dragging = ""
	_push_pending = false
	changed.emit()


## Trackpad pinch in SIZE: scales about the anchor (fine with ⌘: gain FINE_GAIN).
func magnify(factor: float, mods: Dictionary = {}) -> void:
	if not active() or step != SIZE or factor <= 0.0:
		return
	var g := FINE_GAIN if bool(mods.get("cmd", false)) else 1.0
	var k := 1.0 + (factor - 1.0) * g
	var now := Time.get_ticks_msec()
	if _coalesce != "pinch" or now - _pinch_ms > PINCH_GAP_MS:
		_push()
		_coalesce = "pinch"
	_pinch_ms = now
	_scale_by(Vector2(k, k), MapProps.factor(pose))
	_emit_pose()


## Arrow keys: 1 screen px (⇧ = 10). OFFSET moves the picture; SIZE grows (→ / ↑) or shrinks (← / ↓) the highlighted
## cell's far side by that much (aspect lock off: x keys = map X, y keys = map Y); REFINE moves the handle.
func nudge(dir: Vector2i, big: bool = false) -> void:
	if not active() or dir == Vector2i.ZERO:
		return
	var n := (10.0 if big else 1.0) * px
	if _coalesce != "nudge":
		_push()
		_coalesce = "nudge"
	match step:
		OFFSET:
			var pos := Store.v2(pose.get("pos", [0, 0])) + Vector2(dir) * n
			pose["pos"] = [pos.x, pos.y]
		SIZE:
			var g := cell_px()
			var f0 := MapProps.factor(pose)
			if not _per_axis():
				var s := float(dir.x - dir.y)
				var k := 1.0 + signf(s) * n / g
				_scale_by(Vector2(k, k), f0)
			else:
				_scale_by(_to_picture_axes(Vector2(1.0 + dir.x * n / g, 1.0 - dir.y * n / g)), f0)
		REFINE:
			if not refine_ok():
				return
			if not handle_node.is_finite():
				_default_handle()
			if not handle_node.is_finite():
				return
			if not handle_local.is_finite():
				handle_local = _local(handle_node)
			_refine_to(_map(handle_local) + Vector2(dir) * n)
	_emit_pose()


# ================================================================ step maths

func _drag_size(pe: Vector2) -> void:
	var g := cell_px()
	var f0 := MapProps.factor(_drag_pose)
	var rel0 := _press - crosshair
	var rel := pe - crosshair
	pose = _drag_pose.duplicate(true)
	if not _per_axis():
		var u := rel0.normalized() if rel0.length() > 0.000001 else Vector2(1, 1).normalized()
		var r0 := maxf(rel0.length(), 0.5 * g)
		var k := maxf(0.02, (r0 + rel.dot(u) - rel0.length()) / r0)
		_scale_by(Vector2(k, k), f0)
	else:
		var km := Vector2(_axis_ratio(rel0.x, rel.x, g), _axis_ratio(rel0.y, rel.y, g))
		_scale_by(_to_picture_axes(km), f0)


## SIZE scales per map axis (aspect lock off, a map picture at a right angle)?
func _per_axis() -> bool:
	return not aspect_lock and not uniform_only and right_angle()


static func _axis_ratio(d0: float, d: float, g: float) -> float:
	var den := maxf(absf(d0), 0.5 * g)
	var s := 1.0 if d0 >= 0.0 else -1.0
	return maxf(0.02, (den + s * (d - d0)) / den)


## Map-axis multipliers → picture-axis multipliers (swapped at odd quarter turns).
func _to_picture_axes(k_map: Vector2) -> Vector2:
	return Vector2(k_map.y, k_map.x) if posmod(quarter(), 2) == 1 else k_map


## factor = f0 × k (per picture axis), clamped, about the anchor.
func _scale_by(k: Vector2, f0: Vector2) -> void:
	var f := Vector2(clampf(f0.x * k.x, MIN_FACTOR, MAX_FACTOR), clampf(f0.y * k.y, MIN_FACTOR, MAX_FACTOR))
	MapFit.scale_about(pose, natural, _anchor_now(), f)


## The picture point that must stay on the crosshair (OFFSET: the one under it now).
func _anchor_now() -> Vector2:
	return anchor_local if step != OFFSET else _local(crosshair)


## REFINE: put the pulled picture point (handle_local) at map point `t`, anchor fixed — per PICTURE axis (an axis the
## lever does not span keeps its factor); this decouples X and Y (aspect_lock → false).
func _refine_to(t: Vector2) -> void:
	if not handle_local.is_finite():
		return
	var a := anchor_local
	var dl := handle_local - a
	var dm := t - crosshair
	var f0 := MapProps.factor(pose)
	var r := deg_to_rad(Store.f(pose.get("rotation", 0.0)))
	var w := dm.rotated(-r)
	var sx := -1.0 if bool(pose.get("flip_h", false)) else 1.0
	var sy := -1.0 if bool(pose.get("flip_v", false)) else 1.0
	var p := picture_ppc()
	var f := f0
	if absf(dl.x) >= 0.25 * p.x:
		f.x = w.x / (sx * dl.x)
	if absf(dl.y) >= 0.25 * p.y:
		f.y = w.y / (sy * dl.y)
	f = Vector2(clampf(f.x, MIN_FACTOR, MAX_FACTOR), clampf(f.y, MIN_FACTOR, MAX_FACTOR))
	MapFit.scale_about(pose, natural, a, f)
	aspect_lock = false


## REFINE: the lattice node nearest `p`, at least MIN_HANDLE_CELLS from the anchor (the pulled point is taken at press).
func _pick_handle(p: Vector2) -> void:
	var g := cell_px()
	var dir := p - crosshair
	if dir.length() < 0.000001:
		dir = Vector2(1, 1)
	dir = dir.normalized()
	var q := p
	for i in 12:
		var s := MapGeo.lattice_node(q, grid)
		if s.distance_to(crosshair) >= MIN_HANDLE_CELLS * g * 0.999:
			if s != handle_node:
				handle_node = s
				handle_local = Vector2.INF
			return
		q = crosshair + dir * (MIN_HANDLE_CELLS + 0.5 * i) * g
	handle_node = Vector2.INF
	handle_local = Vector2.INF


## Pull the picture point `local_p` onto the map point `map_t` (REFINE; one history step) — what a pull does, also for
## scripts / tests. Returns false outside REFINE.
func refine_pair(local_p: Vector2, map_t: Vector2) -> bool:
	if not active() or step != REFINE or not refine_ok():
		return false
	_push()
	_coalesce = ""
	handle_local = local_p
	handle_node = map_t
	_refine_to(map_t)
	_emit_pose()
	return true


## REFINE entry: a handle toward the far corner of the visible picture (pulled in by a cell), else 3 cells away.
func _default_handle() -> void:
	if not refine_ok():
		handle_node = Vector2.INF
		handle_local = Vector2.INF
		return
	var b := picture_bounds()
	if view_rect.has_area() and b.intersects(view_rect):
		b = b.intersection(view_rect)
	var g := cell_px()
	var best := crosshair + Vector2(3, 3) * g
	var best_d := -1.0
	for c: Vector2 in [b.position, b.position + Vector2(b.size.x, 0), b.end, b.position + Vector2(0, b.size.y)]:
		var d := c.distance_to(crosshair)
		if d > best_d:
			best_d = d
			best = c + (crosshair - c).normalized() * g
	_pick_handle(best)


func _finish_two(b: Vector2) -> void:
	dragging = ""
	var a := two_a
	two_a = Vector2.INF
	var trial := pose.duplicate(true)
	if not solve_two(trial, natural, a, b, two_cols, two_rows, grid, two_free):
		return
	_push()
	pose = trial
	crosshair = MapGeo.lattice_node(a, grid)
	anchor_local = _local(crosshair)
	two_mode = false
	_emit_pose()


## "Two crossings" (the wave-10 MapAlign solve, moved here; square and iso grids): a, b = two crossings of the
## picture's own grid (map px) that lie cols × rows cells apart. The similarity S(p) = A* + k·R(φ)·(p − a) maps a onto
## the nearest scene node A* and a→b onto cols × rows cells (square: cell side; iso: diamond width × height); φ is
## squared to 90° unless `free_rotation`. Writes pos / scale (both axes) / rotation of the map_image dictionary.
static func solve_two(img: Dictionary, p_natural: Vector2, a: Vector2, b: Vector2, cols: int, rows: int, p_grid: Dictionary,
		free_rotation: bool = false) -> bool:
	var t := MapGeo.grid_type(p_grid)
	if t == "none" or t == "hex_h" or t == "hex_v":
		return false
	var v := b - a
	if v.length() < 1.0 or cols < 1 or rows < 1:
		return false
	var g := MapGeo.grid_px(p_grid)
	var unit := Vector2(g, g * MapGeo.ISO_H) if t == "iso" else Vector2(g, g)
	var tgt := Vector2(cols * unit.x * (1.0 if v.x >= 0.0 else -1.0), rows * unit.y * (1.0 if v.y >= 0.0 else -1.0))
	var k := tgt.length() / v.length()
	var rot := Store.f(img.get("rotation", 0.0))
	var phi := angle_difference(v.angle(), tgt.angle())
	var new_rot := rot + rad_to_deg(phi)
	if not free_rotation:
		new_rot = snappedf(new_rot, 90.0)
	var a_star := MapGeo.lattice_node(a, p_grid)
	var pivot := MapFit.xform(img, p_natural).affine_inverse() * a
	var f := MapProps.factor(img) * k
	img["rotation"] = wrapf(new_rot, -180.0, 180.0)
	MapFit.set_factor(img, Vector2(clampf(f.x, MIN_FACTOR, MAX_FACTOR), clampf(f.y, MIN_FACTOR, MAX_FACTOR)))
	var m := MapFit.xform(img, p_natural) * pivot
	var pos := Store.v2(img.get("pos", [0, 0])) + (a_star - m)
	img["pos"] = [pos.x, pos.y]
	if str(img.get("fit", "free")) != "free":
		img["fit"] = "free"
	return true


# ================================================================ history

## A history entry: everything a step back restores (the step-entry map too, so Back works after any ⌘Z sequence).
func _snap_of(p: Dictionary) -> Dictionary:
	return {"step": step, "pose": p.duplicate(true), "crosshair": crosshair, "anchor": anchor_local, "aspect_lock": aspect_lock,
		"handle": handle_node, "handle_local": handle_local, "grid": grid.duplicate(true), "two": two_mode,
		"entry": _entry_idx.duplicate()}


## Every history entry except a running nudge / pinch series ends that series (fitsession-fix: ⌘Z never skips a step).
func _push() -> void:
	_hist.append(_snap_of(pose))
	_coalesce = ""


func _restore(s: Dictionary) -> void:
	step = int(s["step"])
	pose = (s["pose"] as Dictionary).duplicate(true)
	crosshair = s["crosshair"]
	anchor_local = s["anchor"]
	aspect_lock = bool(s["aspect_lock"])
	handle_node = s["handle"]
	handle_local = s["handle_local"]
	var old_grid := var_to_str(grid)
	grid = (s["grid"] as Dictionary).duplicate(true)
	two_mode = bool(s.get("two", false)) and step == SIZE
	two_a = Vector2.INF
	_coalesce = ""
	if s.get("entry") is Dictionary:
		_entry_idx.clear()
		var e: Dictionary = s["entry"]
		for k: int in e.keys():
			if int(e[k]) < _hist.size():
				_entry_idx[k] = int(e[k])
	if var_to_str(grid) != old_grid:
		# a grid-type change was undone: the host puts its own grid (map / chooser) back
		_restoring = true
		grid_restored.emit(grid.duplicate(true))
		_restoring = false
	_emit_pose()


func history_size() -> int:
	return _hist.size()


func _end_drag() -> void:
	if dragging == "two":
		two_a = Vector2.INF
	dragging = ""
	_push_pending = false


## Esc during a drag: the pose (and aspect lock: a Refine pull clears it) of the PRESS comes back — not the re-anchor
## base of a ⌘ toggle (fitsession-fix) — and the drag's history entry goes again.
func _abort_drag() -> void:
	if dragging != "" and dragging != "two" and _moved and not _drag_start.is_empty():
		pose = (_drag_start["pose"] as Dictionary).duplicate(true)
		aspect_lock = bool(_drag_start["aspect_lock"])
		if not _push_pending and not _hist.is_empty():
			_hist.pop_back()
		_emit_pose()
	_end_drag()
	changed.emit()


func _emit_pose() -> void:
	_free_fit(pose, base)
	if apply_pose.is_valid():
		apply_pose.call(pose)
	pose_changed.emit(pose)
	changed.emit()


# ================================================================ objects / scene items (uniform)

## A map object / scene item (pos = its CENTRE, uniform scale) as a session pose. local_size = its unscaled map size
## (MapObject.get_bounds().size at scale 1), natural_px = its picture's original px (or local_size for a composite).
static func object_pose(d: Dictionary, local_size: Vector2, natural_px: Vector2) -> Dictionary:
	var k := local_size / Vector2(maxf(0.000001, natural_px.x), maxf(0.000001, natural_px.y))
	var sc := absf(Store.f(d.get("scale", 1.0), 1.0))
	var img := {"rotation": Store.f(d.get("rotation", 0.0)), "flip_h": bool(d.get("flip_h", false)), "flip_v": bool(d.get("flip_v", false))}
	MapFit.set_factor(img, k * sc)
	var shown := natural_px * MapProps.factor(img)
	var c := Store.v2(d.get("pos", [0, 0]))
	var pos := c - (shown * 0.5).rotated(deg_to_rad(Store.f(img["rotation"])))
	img["pos"] = [pos.x, pos.y]
	return img


## Write a session pose back onto a map object / scene item: pos (centre), uniform scale, rotation.
static func apply_object_pose(d: Dictionary, p: Dictionary, local_size: Vector2, natural_px: Vector2) -> void:
	var k := local_size.x / maxf(0.000001, natural_px.x)
	var f := MapProps.factor(p)
	var shown := natural_px * f
	var c := Store.v2(p.get("pos", [0, 0])) + (shown * 0.5).rotated(deg_to_rad(Store.f(p.get("rotation", 0.0))))
	d["pos"] = [c.x, c.y]
	d["scale"] = f.x / maxf(0.000001, k)
	d["rotation"] = Store.f(p.get("rotation", 0.0))


# ================================================================ texts

## Hint for the bar (translated).
func hint() -> String:
	var tail := I18n.t("⌘ fine · arrows nudge · Enter next · Esc cancels") if can_next() or goes_on else I18n.t("⌘ fine · arrows nudge · Enter done · Esc cancels")
	match step:
		OFFSET:
			var what := ""
			match scene_type():
				"hex_h", "hex_v":
					what = I18n.t("Offset: drag the map until the centre of one of its hexes sits under the crosshair")
				"iso":
					what = I18n.t("Offset: drag the map until a corner of one of its diamonds sits under the crosshair")
				_:
					what = I18n.t("Offset: drag the map until a crossing of its grid sits under the crosshair")
			return what + " · " + I18n.t("double-click moves the crosshair") + " · " + tail
		SIZE:
			if two_mode:
				if two_a == Vector2.INF:
					return I18n.t("Two crossings: click a crossing of the map's own grid (or drag to the second one)") + " · " + I18n.t("Esc leaves")
				return I18n.t("Two crossings: now the crossing %d × %d cells away") % [two_cols, two_rows] + " · " + I18n.t("Esc leaves")
			var lock := I18n.t("Size: drag to scale the map until its cell matches the highlighted cell") if aspect_lock \
				else I18n.t("Size: drag sideways / up and down to scale X / Y until the map's cell matches the highlighted cell")
			var txt := lock + " · " + I18n.t("pinch works too") + " · " + tail
			if not refine_ok():
				txt += " · " + I18n.t(why_no_refine())
			return txt
		REFINE:
			if not refine_ok():
				return I18n.t(why_no_refine())
			var what := ""
			match scene_type():
				"hex_h", "hex_v":
					what = I18n.t("Refine: drag at the handle until the centre of one of the map's own hexes sits on it – X and Y are scaled separately")
				"iso":
					what = I18n.t("Refine: drag at the handle until a corner of one of the map's own diamonds sits on it – X and Y are scaled separately")
				_:
					what = I18n.t("Refine: drag at the handle until the map's own crossing sits on it – X and Y are scaled separately")
			return what + " · " + tail
	return ""


# ================================================================ drawing (tool layer, map space)

## The gizmo: crosshair (OFFSET), highlighted cell (SIZE), handle + lever (REFINE), two crossings marks. px = map px
## per LOGICAL screen px (MapView.get_px_size() × UI.scale). Draw it into the host's TOOL layer (MapView.tool_overlay: GM view only — not the loupe, not the TV).
func draw(ci: CanvasItem, p_px: float, color: Color = Color("#e0a84a")) -> void:
	if not active():
		return
	var g := cell_px()
	match step:
		OFFSET:
			_cross(ci, crosshair, p_px, color, maxf(g * 0.9, 46.0 * p_px))
		SIZE:
			var poly := highlight_polygon()
			if poly.size() >= 3:
				ci.draw_colored_polygon(poly, Color(color, 0.16))
				var closed := poly.duplicate()
				closed.append(poly[0])
				ci.draw_polyline(closed, Color(0, 0, 0, 0.65), 4.0 * p_px, true)
				ci.draw_polyline(closed, color, 2.0 * p_px, true)
			_cross(ci, crosshair, p_px, color, 14.0 * p_px)
			if two_mode:
				_draw_two(ci, p_px, color)
		REFINE:
			_cross(ci, crosshair, p_px, color, 12.0 * p_px)
			var h := handle_map()
			if h.is_finite():
				ci.draw_line(crosshair, h, Color(0, 0, 0, 0.5), 3.0 * p_px, true)
				ci.draw_dashed_line(crosshair, h, color, 1.5 * p_px, 8.0 * p_px)
				var t := pulled_map()
				if dragging == "refine" and t.is_finite() and t.distance_to(h) > 0.5 * p_px:
					ci.draw_line(h, t, Color.WHITE, 1.2 * p_px, true)
					ci.draw_circle(t, 3.0 * p_px, Color.WHITE)
				# a ring with a hole: the crossing under it stays visible
				ci.draw_arc(h, 9.0 * p_px, 0.0, TAU, 32, Color(0, 0, 0, 0.6), 4.0 * p_px, true)
				ci.draw_arc(h, 9.0 * p_px, 0.0, TAU, 32, color, 2.0 * p_px, true)
				for d: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
					ci.draw_line(h + d * 11.0 * p_px, h + d * 16.0 * p_px, color, 1.5 * p_px, true)


func _draw_two(ci: CanvasItem, p_px: float, color: Color) -> void:
	if two_a == Vector2.INF:
		if hover.is_finite():
			_cross(ci, hover, p_px, color, 9.0 * p_px)
		return
	var e := hover if hover.is_finite() else two_a
	ci.draw_line(two_a, e, Color(0, 0, 0, 0.6), 4.0 * p_px, true)
	ci.draw_dashed_line(two_a, e, color, 2.0 * p_px, 7.0 * p_px)
	var box := Rect2(two_a, Vector2.ZERO).expand(e)
	ci.draw_rect(box, Color(color, 0.12))
	_cross(ci, two_a, p_px, color, 9.0 * p_px)
	_cross(ci, e, p_px, color, 9.0 * p_px)


## A crisp crosshair: dark outline + coloured hairline, a gap in the middle so the point itself stays visible.
func _cross(ci: CanvasItem, p: Vector2, p_px: float, color: Color, arm: float) -> void:
	var gap := 5.0 * p_px
	for d: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		ci.draw_line(p + d * gap, p + d * arm, Color(0, 0, 0, 0.7), 3.0 * p_px, true)
	for d: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		ci.draw_line(p + d * gap, p + d * arm, color, 1.2 * p_px, true)
	ci.draw_arc(p, gap * 1.8, 0.0, TAU, 24, Color(0, 0, 0, 0.6), 2.5 * p_px, true)
	ci.draw_arc(p, gap * 1.8, 0.0, TAU, 24, color, 1.0 * p_px, true)
