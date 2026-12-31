class_name PlayTools
extends Node
## Map tools of the GM play view: token dragging with distance read-out, doors, fog brush /
## rectangle / polygon, room reveal, ping, ruler + templates, light switches, party marker,
## dragging the TV viewport rectangle. Hooks MapView.map_input and draws its gizmos into
## view.overlay (GM only).

signal tool_changed(tool: String)
signal hint_changed(text: String)
## Click without drag (or right-click / long press) on a token, object with switches, light, sound,
## door or note: the view opens the action menu next to `screen_pos` (MapView-local pixels).
signal item_menu_requested(kind: String, id: String, map_pos: Vector2, screen_pos: Vector2)
## Right-click / long press on empty map space (region actions, ping, TV view …).
signal map_menu_requested(map_pos: Vector2, screen_pos: Vector2)
## Any press on the map (the view closes an open action menu).
signal map_pressed

## Degrees per rotation step of the rotate handle / Shift+wheel (Shift on the handle = free).
const ROTATE_STEP := 15.0

## id -> [label, icon, shortcut key label, keycode, hint] — label + hint are English source strings,
## translated where they are displayed (tool_label() / tool_hint()).
const TOOLS := {
	"select": ["Select / move tokens", "mouse-pointer-2", "V", KEY_V, "Drag a token · click a token or torch: actions · ⇧click: add to / remove from the selection · drag on empty map: box select (⇧ adds, ⌘ includes locked) · click a door · Shift+wheel / handle: rotate · double-click / ⌘click: select locked items · ⌥drag: duplicate · right-click = menu"],
	"walk": ["Walk##tool", "footprints", "S", KEY_S, "Click a figure: pick it · ⇧click: add / remove · click the ground: the picked figures walk there · click a stair or portal: walk there and change the level · ⇧ / ⌘ while clicking: do not snap · Esc: stop"],
	"door": ["Open / close door", "door-open", "D", KEY_D, "Click a door: open / close · Shift+click: lock / unlock"],
	"fog_brush": ["Fog: brush", "brush", "N", KEY_N, "Drag: reveal · Shift: hide"],
	"fog_rect": ["Fog: rectangle", "rectangle-horizontal", "R", KEY_R, "Drag a rectangle: reveal · Shift: hide"],
	"fog_poly": ["Fog: polygon", "pentagon", "G", KEY_G, "Click points, double-click or Enter closes the shape · Shift: hide · Esc: cancel"],
	"room": ["Reveal room", "scan", "A", KEY_A, "Click a room: reveal / hide again"],
	"ping": ["Ping", "target", "P", KEY_P, "Click: ping on the GM map and the player display"],
	"pointer": ["Pointer", "pointer", "Z", KEY_Z, "Hold and drag: a red dot with a fading trail on the GM map and the player display"],
	"measure": ["Measure", "ruler", "M", KEY_M, "Drag: measure a distance · pick a template in the bar · Esc: clear"],
	"light": ["Light on / off", "lightbulb", "L", KEY_L, "Click a light source: switch on / off"],
	"marker": ["Place party marker", "users-round", "K", KEY_K, "Click or drag: place the party marker (vision source for physical miniatures)"],
}
const ORDER: Array[String] = ["select", "walk", "door", "fog_brush", "fog_rect", "fog_poly", "room", "ping", "pointer", "measure", "light", "marker"]
## [English label (translated at display), key]
const MEASURE_SHAPES: Array = [["Line", "line"], ["Circle", "circle"], ["Cone", "cone"], ["Cube", "cube"]]

var view: MapView
var tool := "select"
var fog_hide := false
var brush_cells := 1.5
var measure_shape := "line"
var show_tv_rect := true
## scene editor P7, quick bar "Snap" (setting play_qb_snap): token / marker / picture drags snap to the grid; ⌘ / Ctrl or ⇧
## held while dragging bypasses it for a moment.
var snap_on := true

var _gizmo: MapDrawNode
var _foot: MapDrawNode   # wave 11 (KEY iso): footprint outline above a dragged token
var _host: Control
var _hover := Vector2.ZERO
var _shift := false
# select
var _press_token := ""
var _press_screen := Vector2.ZERO
var _press_map := Vector2.ZERO
var _dragging := false
var _drag_start := Vector2.ZERO
var _drag_pos := Vector2.ZERO
var _tv_drag := false
var _tv_offset := Vector2.ZERO
var _long_press: Timer
var _long_pos := Vector2.ZERO
# fog
var _stroke := false
var _last := Vector2.ZERO
var _rect_on := false
var _rect_a := Vector2.ZERO
var _poly := PackedVector2Array()
# measure
var _m_on := false
var _m_size := ""                         # the size in words, when a spell gave it
var _m_drag := false
var _m_a := Vector2.ZERO
var _m_b := Vector2.ZERO
var _marker_drag := false
var _ptr_drag := false
# click = action menu
var _press_item: Dictionary = {}   # {kind, id} pressed with the select tool (menu on release without drag)
## wave 10 (linking): ⌥ held on the token press (D11: the drag duplicates); squad members dragged with the token
## {id: {kind, pos}} (D14); live link plan of the dragged token (D15)
var _dup_token := false
var _tok_dup_batch := false   # linking-fix: the ⌥drag copy + its move are one undo step; Esc takes the copy away again
var _fol: Dictionary = {}
## squaddrag-fix: tokens whose node still slides to its document position (an animated move_token: arrow-key nudge of
## a token / selection / squad) {id: target pos} — the gizmo redraws every frame until they arrived (the rings follow the
## token instead of staying on its old cell); _slide_until (Time msec) is only a safety stop
var _sliding: Dictionary = {}
var _slide_until := 0
var _tok_plan: Dictionary = {}
## Performance package 2: what the dragged token could link to (MapLinkDrop.parents_for), collected when its drag
## begins — the link feedback is asked for with every step of the pointer.
var _tok_among: Dictionary = {}
var _moved := false
## wave 12 (multiselect, N8): box selection on empty map space — armed by the press, live once the pointer moved;
## ⇧ adds to the selection, ⌘ includes locked items (D10); preview = what the release selects
var _box_arm := false
var _box_on := false
var _box_add := false
var _box_locked := false
var _box_a := Vector2.ZERO
var _box_b := Vector2.ZERO
var _box_hits: Array = []
# rotate handle
var _rot_drag := false
var _rot_token := ""
var _rot_deg := 0.0
# placement mode (random encounter: "click on the map")
var _place_cb := Callable()
var _turn_place := false
var _turn_held := false
var _place_hint := ""
var _place_cells := 1.2                  # radius of the circle at the mouse, in cells
var _place_color := Color("#ff6b5d")
## layersplay (wave 9): select / move / rotate / resize the scene items placed during play (Play.items)
var item_tools: PlayItemTools
## wave 11 (fitplay): "Align map …" — the 3-step alignment session (PlayFit) on a map picture / map object / scene item;
## it replaced the wave-10 "Align image" gesture (two crossings + cell count, M3).
var fit: PlayFit
## The Control the session's bar and loupe live in (the play view's map host; set by the view).
var fit_ui: Control
## Walk tool (December 2026): figures walk to a click on a found way; the passages (stairs …) as pills on the GM's map.
var walk: PlayWalk
## Openings and drifting mist as pills on the GM's map while the tab "Weather" is open.
var marks: PlayWeatherMarks
## Emitted when an alignment session starts / ends (the view updates its hint, closes menus).
signal fit_changed(active: bool)


func setup(p_view: MapView, host: Control) -> void:
	view = p_view
	_host = host
	snap_on = bool(App.get_setting("play_qb_snap", true))
	_gizmo = MapDrawNode.new()
	_gizmo.material = MapView.unshaded_material()
	_gizmo.draw_fn = _draw
	view.overlay.add_child(_gizmo)
	# wave 11 (KEY iso): the footprint outline of a dragged token on iso maps lies ABOVE the token (the dragged token is
	# drawn above this overlay, z 10, and a size-N token's round art covers its N × N diamonds) — a child of the gizmo,
	# GM-only like it
	_foot = MapDrawNode.new()
	_foot.material = MapView.unshaded_material()
	_foot.z_index = 20
	_foot.draw_fn = _draw_footprint
	_gizmo.add_child(_foot)
	item_tools = PlayItemTools.new(view)   # layersplay
	fit = PlayFit.new(self)   # fitplay (wave 11)
	walk = PlayWalk.new()
	add_child(walk)
	walk.setup(self)
	marks = PlayWeatherMarks.new()
	marks.setup(view, walk.passages)
	Play.items.selection_changed.connect(redraw)
	view.map_input.connect(_on_map_input)
	view.view_changed.connect(redraw)
	view.token_moved.connect(_on_token_moved)
	Play.tv_changed.connect(redraw)
	Play.selection_changed.connect(func(_id: String) -> void: redraw())
	Play.selection_set_changed.connect(redraw)   # multiselect: one ring per selected token
	Play.initiative_changed.connect(redraw)
	Play.scene_changed.connect(cancel)
	# fitplay: a live reload (forced) or a level switch ends a running alignment (everything back)
	Play.map_reloaded.connect(_cancel_fit)
	view.level_changed.connect(func(_l: String) -> void: _cancel_fit())
	_long_press = Timer.new()
	_long_press.one_shot = true
	_long_press.wait_time = 0.55
	_long_press.timeout.connect(_on_long_press)
	add_child(_long_press)
	brush_cells = clampf(float(App.get_setting("play_brush_cells", 1.5)), 0.25, 12.0)


func _notification(what: int) -> void:
	# the live MapView outlives this node (language switch rebuilds the UI): take the gizmo along
	if what == NOTIFICATION_PREDELETE and fit != null:
		fit.abort()   # fitplay: the item goes back, the TV hold ends
	if what == NOTIFICATION_PREDELETE and marks != null and is_instance_valid(marks):
		marks.queue_free()
	if what == NOTIFICATION_PREDELETE and _gizmo != null and is_instance_valid(_gizmo):
		_gizmo.draw_fn = Callable()
		if _tv_node != null and is_instance_valid(_tv_node):
			_tv_node.queue_free()
		_gizmo.queue_free()


## Translated tool name / usage hint of a tool id.
static func tool_label(id: String) -> String:
	return I18n.t(str(TOOLS[id][0])) if TOOLS.has(id) else id


static func tool_hint(id: String) -> String:
	return I18n.t(str(TOOLS[id][4])) if TOOLS.has(id) else ""


func redraw() -> void:
	if _gizmo != null:
		_gizmo.queue_redraw()
	_sync_tv_measure()
	if _foot != null and is_instance_valid(_foot):
		_foot.queue_redraw()
	if walk != null and walk.passages != null:
		walk.passages.touch()   # a dragged / sliding figure may come near a passage


## squaddrag-fix: the rings / handles are drawn at the token NODES. An animated move (MapView.move_token animate: the
## node slides 0.14 s after the document moved) emits token_moved before the node moves — redraw every frame while it
## slides, else the ring stays on the old cell (an empty "ghost" ring).
func _on_token_moved(id: String, _from: Vector2, to: Vector2) -> void:
	redraw()
	var tn := view.get_token_node(id) if view != null else null
	if tn != null and tn.position.distance_to(to) > 1.0:
		_sliding[id] = to
		_slide_until = Time.get_ticks_msec() + 2000
		set_process(true)


func _process(_delta: float) -> void:
	redraw()   # first, so the frame a token arrives in is drawn too
	for id: String in _sliding.keys():
		var tn := view.get_token_node(id) if view != null else null
		if tn == null or tn.position.distance_to(_sliding[id]) <= 0.5:
			_sliding.erase(id)
	if _sliding.is_empty() or Time.get_ticks_msec() > _slide_until:
		_sliding.clear()
		set_process(false)


## wave 11 (KEY iso): the N × N diamonds a dragged token will stand on (iso maps only; the fill is drawn under the token).
func footprint_preview() -> PackedVector2Array:
	if not _dragging or view == null or MapGeo.grid_type(view.get_grid()) != "iso":
		return PackedVector2Array()
	return MapGeo.footprint_polygon(_drag_pos, view.get_grid(), Store.f(Play.find_token(_press_token).get("size", 1.0), 1.0))


func _draw_footprint(ci: MapDrawNode) -> void:
	_draw_drag_label(ci)
	var fp := footprint_preview()
	if fp.size() < 3:
		return
	var px := view.get_px_size()
	fp.append(fp[0])
	ci.draw_polyline(fp, Color(0, 0, 0, 0.6), UI.s(3.5) * px, true)
	ci.draw_polyline(fp, Color.WHITE if not view.is_move_blocked(_drag_start, _drag_pos) else Color("#ff5d5d"), UI.s(1.5) * px, true)


## iso-fix: where the distance label of a token drag sits — above the dragged token's art (its radius, at least half a
## cell), so a big token never covers it. Vector2.INF while nothing is dragged.
func drag_label_pos() -> Vector2:
	if not _dragging or view == null:
		return Vector2.INF
	var px := view.get_px_size()
	var r := view.get_cell_px() * 0.5
	var at := _drag_pos
	var dtn := view.get_token_node(_press_token)
	if dtn != null:
		r = maxf(r, dtn.get_radius_px())
		at = dtn.position   # the dragged token is drawn where the drag put it
	return at - Vector2(0, r + UI.s(18) * px)


# The distance label of a token drag, drawn by _foot (z 20: above the dragged token, which lies above the gizmo overlay).
func _draw_drag_label(ci: MapDrawNode) -> void:
	var at := drag_label_pos()
	if at == Vector2.INF:
		return
	var blocked := view.is_move_blocked(_drag_start, _drag_pos)
	var txt := str(view.measure(_drag_start, _drag_pos).get("text", ""))
	if blocked:
		txt = tr("%s  ·  wall!") % txt
	_text(ci, at, txt, Color("#ff5d5d") if blocked else Color.WHITE)


func set_tool(id: String) -> void:
	if not TOOLS.has(id):
		return
	cancel()
	tool = id
	walk.on_tool()
	tool_changed.emit(id)
	hint_changed.emit(tool_hint(id))
	redraw()


## linking (D14): the squad members that move with a dragged token (unlocked; no child of a moving parent).
## wave 12 (multiselect): + the other members of a multi-selection the token belongs to (tokens and pictures).
func _begin_followers(tid: String) -> void:
	_fol.clear()
	for e: Dictionary in Play.items.selection_followers("token", tid):
		var d := view.find_item(str(e["kind"]), str(e["id"]))
		if not d.is_empty():
			walk.drop(str(e["id"]))
			_fol[str(e["id"])] = {"kind": str(e["kind"]), "pos": Store.v2(d.get("pos"))}


## Squad members follow the dragged token visually (their attachments too).
func _drag_followers(delta: Vector2) -> void:
	for id: String in _fol:
		var f: Dictionary = _fol[id]
		var n: Node2D = view.get_token_node(id) if str(f["kind"]) == "token" else view.get_item_node("runtime", id)
		if n == null:
			continue
		var p: Vector2 = (f["pos"] as Vector2) + delta
		n.position = p
		var d := view.find_item(str(f["kind"]), id)
		item_tools._drag_children_of(id, p, Store.f(d.get("rotation", 0.0)))


## The dragged followers as [{kind, id}] (their nodes stay where the drag put them).
func _follower_entries() -> Array:
	var out: Array = []
	for id: String in _fol:
		out.append({"kind": str((_fol[id] as Dictionary)["kind"]), "id": id})
	return out


## End the followers' drag preview: every follower node (and its attachments) goes where its DOCUMENT says. After a
## committed drop that is where it already stands (PlayItems.move_followers moved the documents without animation);
## a follower a wall blocked, a refused / too-short / cancelled drag goes back to its start.
## squaddrag-fix: the nodes used to be put back to the drag start BEFORE the commit, which then slid them from there a
## second time (0.14 s tween) — the followers visibly jumped back and moved again, and the selection rings were drawn
## while they still stood at the start (empty "ghost" rings one drag distance behind).
func _end_followers() -> void:
	for id: String in _fol:
		var kind := str((_fol[id] as Dictionary)["kind"])
		var d := view.find_item(kind, id)
		var n: Node2D = view.get_token_node(id) if kind == "token" else view.get_item_node("runtime", id)
		if d.is_empty() or n == null:
			continue
		var p := Store.v2(d.get("pos"))
		if n.position.distance_to(p) <= 0.5:
			continue
		if kind == "token":
			n.position = p
		else:
			view.update_item("runtime", id)
		item_tools._drag_children_of(id, p, Store.f(d.get("rotation", 0.0)))
	_fol.clear()
	redraw()


## linking-fix: close the ⌥drag copy's undo batch; commit = false takes the copy away again (and leaves no redo step).
func _end_dup_token(commit: bool) -> void:
	if not _tok_dup_batch:
		return
	_tok_dup_batch = false
	Play.items.end_batch(true)
	if not commit and Play.has_map():
		Play.items.undo()
		Play.items.clear_redo()


## Abort the running interaction (Esc). Returns true if there was something to cancel.
func cancel() -> bool:
	var had := _dragging or _tv_drag or _stroke or _rect_on or not _poly.is_empty() or _m_on or _rot_drag or _place_cb.is_valid() \
		or (item_tools != null and item_tools.is_active()) or fit_running() or _box_on
	if item_tools != null:
		item_tools.cancel()   # layersplay
	_cancel_fit()   # fitplay
	if _dragging and view != null:
		view.end_token_drag(_press_token, false)
		_end_followers()
	_end_dup_token(false)   # linking-fix: an ⌥drag copy goes again (no redo step left)
	_tok_plan = {}
	_tok_among = {}
	_dup_token = false
	if _rot_drag and view != null:
		var tn := view.get_token_node(_rot_token)
		if tn != null:
			tn.show_rotation(tn.get_rotation_deg())
	_rot_drag = false
	_rot_token = ""
	_press_item = {}
	if marks != null and marks.is_held():
		had = true
		marks.drop()
	if _place_cb.is_valid():
		_turn_held = false
		_turn_place = false
		_place_cb = Callable()
		_place_hint = ""
		hint_changed.emit(tool_hint(tool))
	_dragging = false
	_press_token = ""
	_tv_drag = false
	_stroke = false
	_rect_on = false
	_poly = PackedVector2Array()
	_m_on = false
	_m_drag = false
	_marker_drag = false
	_end_pointer()
	_box_end()
	if _long_press != null:
		_long_press.stop()
	redraw()
	return had


## playgap (wave 8): an interaction on the map is running (token / rotation / TV frame / marker drag, fog stroke or
## rectangle or polygon, measuring drag) — Play's live reload waits for it (Play.interaction_busy).
func is_busy() -> bool:
	return _dragging or _rot_drag or _tv_drag or _marker_drag or _stroke or _rect_on or _m_drag or not _poly.is_empty() \
		or (item_tools != null and item_tools.is_busy()) or fit_running() or _box_on or (walk != null and walk.is_walking())   # fitplay: an alignment session waits too


## The figures that walk right now (Play.walkers).
func walkers() -> Array:
	return walk.walking() if walk != null else []


func stop_walkers() -> void:
	if walk != null:
		for id: String in walk.walking():
			walk.drop(id)


## wave 11 (fitplay): an "Align map …" session is running.
func fit_running() -> bool:
	return fit != null and fit.running()


func _cancel_fit() -> void:
	if fit_running():
		fit.cancel()


func set_brush_cells(v: float) -> void:
	brush_cells = clampf(v, 0.25, 12.0)
	App.set_setting("play_brush_cells", brush_cells)
	redraw()


func _reveal() -> bool:
	return not (fog_hide != _shift)


## Placement mode: the next left click on the map calls `on_place(map_pos)` (any tool; Esc cancels).
func begin_place(on_place: Callable, hint: String, radius_cells: float = 1.2, color: Color = Color("#ff6b5d")) -> void:
	cancel()
	_place_cells = radius_cells
	_place_color = color
	_place_cb = on_place
	_place_hint = hint
	hint_changed.emit(hint)
	redraw()


func begin_stamp(cb: Callable, title: String) -> void:
	begin_place(cb, title, 0.65, AppTheme.ACCENT)
	_turn_place = true


func is_placing() -> bool:
	return _place_cb.is_valid()


func placement_hint() -> String:
	return _place_hint


## Item under the cursor that has an action menu (select tool click): objects with switches
## (torches, braziers …), light / sound / note gizmos, stairs that lead somewhere (playint: "Show <level>"). {} if none.
func menu_item_at(pos: Vector2) -> Dictionary:
	for hit in view.pick(pos, ["light", "sound", "note", "object", "stair"]):
		var kind := str(hit["kind"])
		if kind == "object":
			var o := view.get_item_node("object", str(hit["id"])) as MapObject
			if o == null or o.switch_defs().is_empty():
				continue
		if kind == "stair" and view.get_actions("stair", str(hit["id"])).is_empty():
			continue
		return hit
	return {}


## Map position of the rotate handle of a token (above the token in its facing direction).
func rotate_handle_pos(token_id: String) -> Vector2:
	var tn := view.get_token_node(token_id)
	if tn == null:
		return Vector2.INF
	var deg := _rot_deg if _rot_drag and _rot_token == token_id else tn.get_rotation_deg()
	return tn.position + Vector2(0.0, -(tn.get_radius_px() + UI.s(16) * view.get_px_size())).rotated(deg_to_rad(deg))


func _rotate_handle_hit(pos: Vector2) -> String:
	if tool != "select" or Play.selected_token.is_empty() or Play.selection_size() != 1:   # multiselect: handles of ONE item only
		return ""
	var t := Play.find_token(Play.selected_token)
	if t.is_empty() or bool(t.get("locked", false)):
		return ""
	var h := rotate_handle_pos(Play.selected_token)
	return Play.selected_token if h != Vector2.INF and h.distance_to(pos) <= UI.s(9) * view.get_px_size() else ""


## Rotate a token by `steps` × ROTATE_STEP degrees (Shift+wheel). Returns false without a token.
func rotate_by_steps(token_id: String, steps: float) -> bool:
	if token_id.is_empty() or view.get_token_node(token_id) == null:
		return false
	view.rotate_token(token_id, steps * ROTATE_STEP, false)
	redraw()
	return true

# ================================================================ input

func _on_map_input(e: InputEvent, pos: Vector2) -> void:
	if not Play.has_map():
		return
	if fit_running():   # fitplay: the session takes its input first (MapFitHost); clicks, menus and keys of the tools are off
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		_shift = mb.shift_pressed
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_press(mb, pos)
			elif not marks.release(mb.position):
				_release(pos)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and not mb.pressed:
			if not marks.menu(mb.position):
				_context(pos)
	elif e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		_shift = mm.shift_pressed
		_motion(mm, pos)
	elif e is InputEventKey:
		var k := e as InputEventKey
		if k.keycode == KEY_SHIFT:
			_shift = k.pressed
			redraw()
		elif k.pressed and not k.echo and (k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER) and tool == "fog_poly":
			_finish_poly()


func _press(mb: InputEventMouseButton, pos: Vector2) -> void:
	_press_screen = mb.position
	_press_map = pos
	_moved = false
	_press_item = {}
	map_pressed.emit()
	if _place_cb.is_valid():
		if _turn_place:
			_turn_held = true
			_hover = pos
			redraw()
			return
		var cb := _place_cb
		_place_cb = Callable()
		_place_hint = ""
		hint_changed.emit(tool_hint(tool))
		cb.call(pos)
		redraw()
		return
	if tool in ["select", "walk"] and marks.press(mb.position):
		return
	# linking (D11): ⌥ no longer pings (the ping tool / long press does) — ⌥drag on an item duplicates it
	match tool:
		"select":
			_box_arm = false
			# interact (D10): double-click / ⌘click select a LOCKED item (scene item, token, map object / image) and open
			# its menu (Unlock …); unlocked items keep the normal press (⌘ = free placement while dragging).
			# multiselect: a drag that follows a ⌘press becomes a box that includes locked items (the menu closes then)
			if mb.double_click or UI.cmd_pressed(mb):
				var lk := Play.items.pick_locked(pos)
				if not lk.is_empty() and Play.items.is_item_locked(str(lk["kind"]), str(lk["id"])) and select_locked(lk, pos, mb.position):
					if not mb.double_click:
						_box_start(pos, mb.shift_pressed, true)
					return
			var rot := _rotate_handle_hit(pos)
			if not rot.is_empty():
				_rot_drag = true
				_rot_token = rot
				_rot_deg = view.get_token_node(rot).get_rotation_deg()
				return
			# layersplay: handles of the selected scene item, then scene items above the tokens (attachments, notes)
			if item_tools.press_handle(pos):
				return
			var tid := view.token_at(pos)
			var rid := Play.items.pick(pos)
			var item_first := not rid.is_empty() and (tid.is_empty() or PlayItems.above_tokens(Play.items.find(rid)))
			# wave 12 (multiselect, N8): ⇧click toggles a token / picture in the selection without a menu — also a token
			# standing in a doorway (or a picture lying ABOVE that token). An EMPTY door (no token on the spot) keeps
			# ⇧click = lock / unlock, even under a scene picture — the same door-first order as a plain click
			# (multiselect-fix #2).
			if mb.shift_pressed and not tid.is_empty():
				if item_first:
					item_tools.press_item(rid, pos, true, mb.alt_pressed)
				else:
					_shift_token(tid, pos, mb.alt_pressed)
				return
			var door := view.door_at(pos)
			if not door.is_empty():
				Play.toggle_door(door, mb.shift_pressed)
				return
			if mb.shift_pressed and item_first:
				item_tools.press_item(rid, pos, true, mb.alt_pressed)
				return
			if item_first:
				_press_picture(rid, pos, mb)
				return
			if not tid.is_empty():
				# a plain press on a member of a multi-selection keeps it (a drag moves all, a click opens the group menu)
				if not Play.in_multi_selection("token", tid):
					Play.items.clear_selection()
					Play.set_selected(tid)
				_press_token = tid
				_dup_token = mb.alt_pressed
				_press_item = {"kind": "token", "id": tid}
				_dragging = false
				_long_pos = pos
				_long_press.start()
				return
			if _tv_hit(pos):
				_tv_drag = true
				_tv_offset = pos - Play.tv_center()
				return
			if not rid.is_empty():   # layersplay: props / mounts / maps placed during play (below the tokens)
				if mb.shift_pressed:
					item_tools.press_item(rid, pos, true, mb.alt_pressed)
				else:
					_press_picture(rid, pos, mb)
				return
			# empty map space: a click clears the selection (⇧ keeps it), a drag draws a selection box
			if not mb.shift_pressed:
				Play.clear_selection()
			_box_start(pos, mb.shift_pressed, UI.cmd_pressed(mb))
			_press_item = menu_item_at(pos)
			_long_pos = pos
			_long_press.start()
		"walk":
			walk.press(mb, pos)
		"door":
			var d := view.door_at(pos)
			if d.is_empty():
				d = str(view.pick_first(pos, ["door"]).get("id", ""))
			if not d.is_empty():
				Play.toggle_door(d, mb.shift_pressed)
		"fog_brush":
			_stroke = true
			_last = pos
			view.fog_brush(pos, pos, brush_cells * view.get_cell_px(), _reveal())
		"fog_rect":
			_rect_on = true
			_rect_a = pos
		"fog_poly":
			if mb.double_click and _poly.size() >= 3:
				_finish_poly()
			elif _poly.size() >= 3 and _poly[0].distance_to(pos) < UI.s(10) * view.get_px_size():
				_finish_poly()
			else:
				_poly.append(pos)
		"room":
			var hit := view.pick_first(pos, ["region"])
			if hit.is_empty():
				if (Play.active_map().get("regions", []) as Array).is_empty():
					App.toast(tr("This map has no rooms. Rooms are created as regions in the map editor."), "info")
			else:
				var r := view.find_item("region", str(hit["id"]))
				view.fog_reveal_region(str(hit["id"]), not bool(r.get("revealed", false)))
				Play.mark_fog_dirty()
		"ping":
			Play.ping(pos)
		"pointer":
			_ptr_drag = true
			Play.pointer_move(pos)
		"measure":
			_m_on = true
			_m_size = ""
			_m_drag = true
			_m_a = pos if mb.shift_pressed else view.snap(pos, "half")
			_m_b = _m_a
		"light":
			var l := view.pick_first(pos, ["light"], {"tolerance": 14})
			if not l.is_empty():
				var on := Play.toggle_light(str(l["id"]))
				hint_changed.emit(tr("Light switched on.") if on else tr("Light switched off."))
		"marker":
			_marker_drag = true
			Play.place_party_marker(view.snap_center(pos))
	redraw()


## wave 12 (multiselect): ⇧press on a token — it joins the selection (a drag then moves the whole selection) or leaves it.
## Never a menu.
func _shift_token(tid: String, pos: Vector2, alt: bool) -> void:
	if Play.toggle_token_selected(tid):
		_press_token = tid
		_dup_token = alt
		_dragging = false
		_long_pos = pos
	_press_item = {}


## A plain press on a scene picture: a fresh selection unless it is a member of a multi-selection (kept: the drag moves
## all of it, a click opens the group menu).
func _press_picture(rid: String, pos: Vector2, mb: InputEventMouseButton) -> void:
	if not Play.in_multi_selection("runtime", rid):
		Play.set_selected("")
	item_tools.press_item(rid, pos, false, mb.alt_pressed)


func _box_start(pos: Vector2, add: bool, locked_ok: bool) -> void:
	_box_arm = true
	_box_on = false
	_box_add = add
	_box_locked = locked_ok
	_box_a = pos
	_box_b = pos
	_box_hits = []


func _box_end() -> void:
	_box_arm = false
	_box_on = false
	_box_hits = []


## wave 12 (multiselect, N8): tokens and scene pictures of the shown level inside a map rectangle — the centre inside or
## the whole thing enclosed; hidden fixed layers never, locked things (own / layer / parent lock) only with locked_ok.
## [{kind token | runtime, id}]
func box_hits(r: Rect2, locked_ok: bool = false) -> Array:
	var out: Array = []
	if view == null or not Play.has_map():
		return out
	r = r.abs()
	var doc := Play.active_map()
	for t: Variant in Play.tokens():
		var id := str((t as Dictionary).get("id", ""))
		var tn := view.get_token_node(id)
		if tn == null or not MapLayers.frame_visible(doc, MapLayers.item_frame("token", t, [])):
			continue
		if not locked_ok and Play.items.is_item_locked("token", id):
			continue
		var rad := tn.get_radius_px()
		if r.has_point(tn.position) or r.encloses(Rect2(tn.position - Vector2(rad, rad), Vector2(rad, rad) * 2.0)):
			out.append({"kind": "token", "id": id})
	for d: Dictionary in Play.items.items_here():
		var rid := str(d.get("id", ""))
		var n := view.get_item_node("runtime", rid)
		if n == null or not (n as CanvasItem).visible or not MapLayers.frame_visible(doc, str(d.get("frame", ""))):
			continue
		if not locked_ok and Play.items.is_item_locked("runtime", rid):
			continue
		var b := view.item_bounds("runtime", rid)
		if r.has_point(b.get_center()) or (b.has_area() and r.encloses(b)):
			out.append({"kind": "runtime", "id": rid})
	return out


## The live selection box in map space (Rect2() while none is drawn) — tests / drivers.
func box_rect() -> Rect2:
	return Rect2(_box_a, Vector2.ZERO).expand(_box_b) if _box_on else Rect2()


func _motion(mm: InputEventMouseMotion, pos: Vector2) -> void:
	_hover = pos
	if _turn_held:
		redraw()
		return
	var left := (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
	if not left:
		if not marks.hover_at(mm.position):
			walk.passages.hover_at(mm.position)
		if tool == "walk" and not _place_cb.is_valid():
			walk.hover(mm, pos)
		if tool in ["fog_brush", "fog_poly"] or _place_cb.is_valid():
			redraw()
		if _host != null and tool == "select":
			_host.mouse_default_cursor_shape = Control.CURSOR_MOVE if (_tv_hit(pos) and view.token_at(pos).is_empty()) else Control.CURSOR_ARROW
		return
	if marks.is_held():
		marks.motion(mm.position)
		return
	if mm.position.distance_to(_press_screen) > UI.s(5):
		_moved = true
		if not _long_press.is_stopped():
			_long_press.stop()
	if item_tools.is_active():   # layersplay
		item_tools.motion(pos, mm.ctrl_pressed or mm.meta_pressed or not snap_on, mm.shift_pressed)
		redraw()
		return
	if _rot_drag:
		var tn := view.get_token_node(_rot_token)
		if tn != null:
			var deg := rad_to_deg((pos - tn.position).angle()) + 90.0
			_rot_deg = fposmod(deg if mm.shift_pressed else snappedf(deg, ROTATE_STEP), 360.0)
			tn.show_rotation(_rot_deg)
			redraw()
		return
	if not _press_token.is_empty():
		if not _dragging and mm.position.distance_to(_press_screen) > UI.s(4):
			# layersplay: a fixed layer locked for this scene (outliner) keeps its tokens in place
			if Play.items.frame_locked(MapLayers.item_frame("token", Play.find_token(_press_token), [])) or Play.items.is_item_locked("token", _press_token):
				_press_token = ""
			else:
				if _dup_token and not PlayItems.can_duplicate_token(Play.find_token(_press_token)):
					# multiselect-fix #5: a player character (or the party marker) under the pointer is never copied —
					# refuse the whole ⌥drag up front, nothing moves and the selection stays as it was
					_dup_token = false
					_press_token = ""
					App.toast(I18n.t("Player characters are not duplicated – each character has exactly one token."), "info")
				elif _dup_token:   # linking (D11): ⌥drag drags a fresh copy (PCs are refused with a toast)
					_dup_token = false
					Play.items.begin_batch()   # linking-fix: copy + move = one step (cancel removes the copy)
					_tok_dup_batch = true
					# wave 12 (multiselect): ⌥drag on a member of a multi-selection duplicates the whole selection; the copies
					# become the selection and the pressed token's copy leads the drag
					var src: Array = [{"kind": "token", "id": _press_token}]
					if Play.in_multi_selection("token", _press_token):
						src = Play.selection_entries().filter(func(e: Dictionary) -> bool: return not Play.items.is_item_locked(str(e["kind"]), str(e["id"])))
					var made := Play.items.duplicate_entries(src, Vector2.ZERO)
					var lead := str(Play.items.last_copy_map.get(_press_token, "")) if not made.is_empty() else ""
					_press_token = lead if not lead.is_empty() and not Play.find_token(lead).is_empty() else ""
					if made.is_empty():   # refused (a player character): no step at all
						_tok_dup_batch = false
						Play.items.end_batch(false)
				walk.drop(_press_token)   # a walking figure is grabbed
				if not _press_token.is_empty() and view.begin_token_drag(_press_token, Play.check_walls):
					_dragging = true
					_drag_start = Store.v2(Play.find_token(_press_token).get("pos"))
					_begin_followers(_press_token)
					_tok_among = MapLinkDrop.parents_for(view, "token", Play.find_token(_press_token))
				else:
					_press_token = ""
					_end_dup_token(false)
		if _dragging:
			_drag_pos = view.drag_token(_press_token, pos, snap_on and not mm.ctrl_pressed and not mm.meta_pressed and not mm.shift_pressed)
			_drag_followers(_drag_pos - _drag_start)
			var ex := {}
			for k: String in _fol:
				ex[k] = true
			_tok_plan = MapLinkDrop.plan(view, "token", Play.find_token(_press_token), _drag_pos, ex, _tok_among)   # linking (D15)
			redraw()
	elif _tv_drag:
		Play.send_tv_view(pos - _tv_offset, false)
	elif _box_arm:   # multiselect: the box follows the pointer once it left the press point
		if not _box_on and mm.position.distance_to(_press_screen) > UI.s(5):
			_box_on = true
			_press_item = {}
			map_pressed.emit()   # an open menu (e.g. of a ⌘clicked locked item) closes
		if _box_on:
			_box_b = pos
			_box_hits = box_hits(box_rect(), _box_locked)
			redraw()
	elif _stroke:
		if pos.distance_to(_last) > brush_cells * view.get_cell_px() * 0.15:
			view.fog_brush(_last, pos, brush_cells * view.get_cell_px(), _reveal())
			_last = pos
		redraw()
	elif _rect_on:
		redraw()
	elif _m_drag:
		_m_b = pos if mm.shift_pressed else view.snap(pos, "half")
		redraw()
	elif _ptr_drag:
		Play.pointer_move(pos)
	elif _marker_drag:
		var p := view.snap_center(pos) if snap_on and not mm.shift_pressed else pos
		var m := Play.party_marker()
		if not m.is_empty() and Store.v2(m.get("pos")).distance_to(p) > 1.0:
			view.move_token(str(m["id"]), p)


func _release(pos: Vector2) -> void:
	if _turn_held:
		var cb := _place_cb
		var deg := rad_to_deg((pos - _press_map).angle()) if pos.distance_to(_press_map) > 5.0 * view.get_px_size() else INF
		cancel()
		if cb.is_valid():
			cb.call(_press_map, deg)
		return
	_end_pointer()
	var long_fired: bool = _long_press.is_stopped() and not _press_item.is_empty() and _press_item.get("long", false)
	_long_press.stop()
	if item_tools.is_active():   # layersplay: click on a scene item = its action menu, a drag commits once
		var rid := item_tools.item_id
		if item_tools.release(pos) and tool == "select":
			# multiselect: a click on a member of a multi-selection opens the group menu
			if Play.in_multi_selection("runtime", rid):
				item_menu_requested.emit("multi", "", pos, _press_screen)
			else:
				item_menu_requested.emit("runtime", rid, pos, _press_screen)
		redraw()
		return
	if _box_on:   # multiselect: commit the box (⇧ adds to the selection)
		var hits := box_hits(box_rect(), _box_locked)
		_box_end()
		_press_item = {}
		Play.set_selection(hits, _box_add)
		redraw()
		return
	_box_arm = false
	if _rot_drag:
		_rot_drag = false
		if view.get_token_node(_rot_token) != null:
			var was := Store.f(Play.find_token(_rot_token).get("rotation", 0.0))
			if not is_equal_approx(fposmod(was, 360.0), fposmod(_rot_deg, 360.0)):
				Play.items.checkpoint({_rot_token: ["rotation"]})   # interact: the rotate handle is one undo step too
			view.set_token_rotation(_rot_token, _rot_deg)
		_rot_token = ""
		redraw()
		return
	if not _dragging and not _moved and not _press_item.is_empty() and not long_fired and tool == "select":
		var it := _press_item
		_press_item = {}
		_press_token = ""
		if Play.in_multi_selection(str(it["kind"]), str(it["id"])):   # multiselect: the group menu
			item_menu_requested.emit("multi", "", pos, _press_screen)
		else:
			item_menu_requested.emit(str(it["kind"]), str(it["id"]), pos, _press_screen)
		redraw()
		return
	_press_item = {}
	if _dragging:
		var id := _press_token
		_dragging = false
		_press_token = ""
		_tok_plan = {}
		_tok_among = {}
		var moved := _drag_pos.distance_to(_drag_start) > 1.0
		var fol := _follower_entries()   # squaddrag-fix: no snap-back to the start before the commit
		# linking-fix: the token's move + its squad + ride / attach / detach = ONE undo step (a plain token move stays
		# outside the undo stack, as before: the step is dropped again when nothing else changed)
		var tf := {id: ["pos"]}
		for f: Dictionary in fol:
			if str(f["kind"]) == "token":
				tf[str(f["id"])] = ["pos"]
		Play.items.begin_batch(tf)
		var changed := false
		if not view.end_token_drag(id, true, Play.check_walls) and moved:
			App.toast(tr("A wall blocks the way."), "warning")
		elif moved:
			if not fol.is_empty():   # linking (D14): the squad moves by the same delta (walls checked per token)
				# squaddrag-fix: the follower nodes already stand at their targets — commit without a slide
				Play.items.move_followers(fol, _drag_pos - _drag_start, {}, "", false)
				changed = true
			changed = Play.items.after_token_drop(id) or changed   # layersplay: onto a mount = ride it; away = get off
		_end_followers()   # wall-blocked followers (or all of them: lead blocked / no move) go back to their places
		Play.items.end_batch(changed)
		_end_dup_token(true)
	_press_token = ""
	if _tv_drag:
		_tv_drag = false
		Play.mark_dirty()
	if _stroke:
		_stroke = false
		Play.mark_fog_dirty()
	if _rect_on:
		_rect_on = false
		var r := Rect2(_rect_a, Vector2.ZERO).expand(pos)
		if r.size.x > 2.0 and r.size.y > 2.0:
			if _reveal():
				view.fog_reveal_rect(r)
			else:
				view.fog_hide_rect(r)
			Play.mark_fog_dirty()
	_m_drag = false
	_marker_drag = false
	_end_pointer()
	redraw()


func _end_pointer() -> void:
	if _ptr_drag:
		_ptr_drag = false
		Play.pointer_end()


func _finish_poly() -> void:
	if _poly.size() >= 3:
		if _reveal():
			view.fog_reveal_polygon(_poly)
		else:
			view.fog_hide_polygon(_poly)
		Play.mark_fog_dirty()
	_poly = PackedVector2Array()
	redraw()


func _on_long_press() -> void:
	if tool != "select" or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return
	# long press (touch): the full menu of the item / map point; on empty map space without a
	# region it pings as before
	if not _press_item.is_empty():
		_press_item["long"] = true
		_press_token = ""
		_box_end()
		if Play.in_multi_selection(str(_press_item["kind"]), str(_press_item["id"])):   # multiselect
			item_menu_requested.emit("multi", "", _long_pos, _press_screen)
		else:
			item_menu_requested.emit(str(_press_item["kind"]), str(_press_item["id"]), _long_pos, _press_screen)
		return
	_box_end()
	var door := view.door_at(_long_pos)
	if not door.is_empty():
		_press_item = {"kind": "wall", "id": door, "long": true}
		item_menu_requested.emit("wall", door, _long_pos, _press_screen)
		return
	if not view.pick_first(_long_pos, ["region"]).is_empty():
		_press_item = {"kind": "map", "id": "", "long": true}
		map_menu_requested.emit(_long_pos, _press_screen)
		return
	Play.ping(_long_pos)


## Is the map position on the border / label of the TV rectangle?
func _tv_hit(pos: Vector2) -> bool:
	if not show_tv_rect or not str(Play.tv["mode"]) in ["physical", "free"]:
		return false
	var r := Play.tv_view_rect()
	if r.size.x <= 0.0:
		return false
	var tol := UI.s(7) * view.get_px_size()
	if Rect2(r.position - Vector2(0, UI.s(22) * view.get_px_size()), Vector2(UI.s(64), UI.s(22)) * view.get_px_size()).has_point(pos):
		return true
	return r.grow(tol).has_point(pos) and not r.grow(-tol).has_point(pos)


func _context(pos: Vector2) -> void:
	map_pressed.emit()
	var screen := view.map_to_screen(pos)
	var tid := view.token_at(pos)
	var rid := Play.items.pick(pos)   # layersplay: scene items have their own menu
	# multiselect: a right-click on a member of a multi-selection keeps it and opens the group menu
	var hit_kind := "runtime" if not rid.is_empty() and (tid.is_empty() or PlayItems.above_tokens(Play.items.find(rid))) else ("token" if not tid.is_empty() else "")
	if not hit_kind.is_empty() and Play.in_multi_selection(hit_kind, rid if hit_kind == "runtime" else tid):
		item_menu_requested.emit("multi", "", pos, screen)
		return
	if not rid.is_empty() and (tid.is_empty() or PlayItems.above_tokens(Play.items.find(rid))):
		Play.set_selected("")
		Play.items.select([rid])
		item_menu_requested.emit("runtime", rid, pos, screen)
		return
	if not tid.is_empty():
		Play.set_selected(tid)
		item_menu_requested.emit("token", tid, pos, screen)
		return
	var door := view.door_at(pos)
	if not door.is_empty():
		item_menu_requested.emit("wall", door, pos, screen)
		return
	var hit := view.pick_first(pos, ["light", "sound", "note", "object"])
	if hit.is_empty() and not rid.is_empty():
		Play.items.select([rid])
		item_menu_requested.emit("runtime", rid, pos, screen)
		return
	if hit.is_empty():
		hit = menu_item_at(pos)   # playint: stairs ("Show <level>") on right-click too
	if not hit.is_empty():
		item_menu_requested.emit(str(hit["kind"]), str(hit["id"]), pos, screen)
		return
	map_menu_requested.emit(pos, screen)


## interact (D10): select a locked item found by double-click / ⌘click and open its action menu (it offers Unlock).
## Returns true when something was selected.
func select_locked(entry: Dictionary, pos: Vector2, screen: Vector2) -> bool:
	var kind := str(entry.get("kind", ""))
	var id := str(entry.get("id", ""))
	match kind:
		"runtime":
			Play.set_selected("")
			Play.items.select([id])
		"token":
			Play.items.clear_selection()
			Play.set_selected(id)
		"object", "image":
			Play.items.clear_selection()
			Play.set_selected("")
		_:
			return false
	item_menu_requested.emit(kind, id, pos, screen)
	redraw()
	return true


## interact (wave 10) → wave 11 (fitplay, M3): start "Align map …" — the 3-step tool (PlayFit) — on an instance (kind
## runtime | object | image). Refusals / the M8 question: PlayFit.begin. cols / rows: kept for old callers (the cells of
## "Two crossings" are chosen in the SIZE step's bar now). Returns true when the session runs or its question is open.
func begin_align(kind: String, id: String, _cols: int = 1, _rows: int = 1) -> bool:
	if not Play.has_map() or fit == null:
		return false
	return fit.begin(kind, id)


## End a running alignment (everything back).
func end_align() -> void:
	_cancel_fit()


## Add a token to the initiative (character sheet or token values, initiative rolled).
static func token_to_initiative(t: Dictionary) -> void:
	var cid := str(t.get("character_id", ""))
	var c: Dictionary
	if not cid.is_empty() and not Campaigns.get_character(cid).is_empty():
		c = Play.initiative.add_character(Campaigns.get_character(cid))
	else:
		# package 4: rolled d20 + the creature's initiative bonus, like "Start a fight"
		c = Play.initiative.add(CombatStart.token_combatant(t, CombatStart.creature_bonus(t)))
	c["token_id"] = str(t["id"])
	Play.initiative.changed.emit()

# ================================================================ drawing

func _text(ci: MapDrawNode, pos: Vector2, text: String, col: Color = Color.WHITE, bg: Color = Color(0, 0, 0, 0.72)) -> void:
	var px := view.get_px_size() if _text_px <= 0.0 else _text_px
	var font := view.get_theme_default_font()
	if font == null:
		font = ThemeDB.fallback_font
	var fs := UI.s(13)
	var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := Vector2(UI.s(6), UI.s(3))
	ci.draw_set_transform(pos, 0.0, Vector2(px, px))
	var box := Rect2(-size.x * 0.5 - pad.x, -size.y * 0.5 - pad.y, size.x + pad.x * 2.0, size.y + pad.y * 2.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(UI.s(4))
	ci.draw_style_box(sb, box)
	ci.draw_string(font, Vector2(-size.x * 0.5, -size.y * 0.5 + font.get_ascent(fs)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## A dashed selection ring (black halo + coloured dashes).
## The centres of the dashed selection rings _draw puts around the selected tokens {token id: map pos} — where each
## token's NODE stands (during a drag / a slide that is not its document position yet). Tests / drivers.
func selection_rings() -> Dictionary:
	var out := {}
	for sid in Play.selected_tokens:
		var sn := view.get_token_node(sid)
		if sn != null:
			out[sid] = sn.position
	return out


func _dashed_ring(ci: MapDrawNode, c: Vector2, rr: float, col: Color, px: float) -> void:
	var steps := 16
	ci.draw_arc(c, rr, 0.0, TAU, 48, Color(0, 0, 0, 0.45), UI.s(3.5) * px, true)
	for i in steps:
		if i % 2 == 0:
			ci.draw_arc(c, rr, TAU * i / steps, TAU * (i + 1) / steps, 6, col, UI.s(2) * px, true)


func _dashed_rect(ci: MapDrawNode, r: Rect2, col: Color, w: float, dash: float) -> void:
	var pts := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		ci.draw_dashed_line(pts[i], pts[(i + 1) % 4], col, w, dash)


## The feedback line of a link plan ("Release: rides “Horse”"), translated; "" for none.
func link_plan_text(plan: Dictionary) -> String:
	var t := MapLinkDrop.plan_text(plan)
	if t.is_empty():
		return ""
	var e := MapLinkDrop.plan_entry(plan)
	return tr(t) % Play.items._name_of(str(e.get("kind", "")), str(e.get("id", "")))


func _draw(ci: MapDrawNode) -> void:
	if view == null or not Play.has_map():
		return
	if fit_running():
		return   # fitplay: only the session's own gizmo (tool layer) — nothing of the tools shows in the loupe
	var px := view.get_px_size()
	var cell := view.get_cell_px()
	var accent := Color("#e0a84a")
	# ---- TV viewport
	if show_tv_rect:
		var r := Play.tv_view_rect()
		if r.size.x > 0.0:
			var open := Play.is_player_window_open()
			var col := Color("#4cc2ff") if open else Color(0.6, 0.75, 0.85, 0.7)
			var movable := str(Play.tv["mode"]) in ["physical", "free"]
			if open:
				ci.draw_rect(r, Color(0, 0, 0, 0.55), false, UI.s(4) * px)
				ci.draw_rect(r, col, false, UI.s(2) * px)
			else:
				_dashed_rect(ci, r, col, UI.s(2) * px, UI.s(8) * px)
			var tag := Rect2(r.position - Vector2(0, UI.s(22) * px), Vector2(UI.s(64), UI.s(22)) * px)
			var font := view.get_theme_default_font()
			var label := "TV" if movable else tr("TV (fixed)")
			if Play.tv["freeze"]:
				label = "TV ❄"
			elif PlayLevels.is_peeking():
				# playgap: the frame shows where the TV looks — on the party's level, not the level you look at
				label = "TV · %s" % MapLevels.level_name(Play.active_map(), PlayLevels.tv_level())
				if font != null:
					tag.size.x = maxf(tag.size.x, (font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(12)).x + UI.s(12)) * px)
			ci.draw_rect(tag, col)
			if font != null:
				ci.draw_set_transform(tag.position, 0.0, Vector2(px, px))
				ci.draw_string(font, Vector2(UI.s(6), UI.s(16)), label, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(12), Color("#07151d"))
				ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# ---- layersplay: selected scene items (frame + rotate / resize handles)
	if item_tools != null:
		item_tools.draw(ci, px)
		var lbl := item_tools.drag_label()
		if not lbl.is_empty():
			_text(ci, _hover + Vector2(0, -UI.s(22) * px), lbl, accent)
	# ---- linking (D15): where the dragged token / picture would ride / be attached / be detached
	var plan: Dictionary = _tok_plan if _dragging else (item_tools.link_plan if item_tools != null and item_tools.mode == "move" else {})
	if not plan.is_empty():
		MapLinkDrop.draw(ci, view, plan, px)
		var ptxt := link_plan_text(plan)
		if not ptxt.is_empty():
			var at := _hover + Vector2(0, UI.s(30) * px)
			var dtn := view.get_token_node(_press_token) if _dragging else null
			if dtn != null:   # linking-fix: below the dragged token and its name (the token is drawn above this overlay)
				at = Vector2(dtn.position.x, maxf(at.y, dtn.position.y + dtn.get_radius_px() + UI.s(44) * px))
			_text(ci, at, ptxt, MapLinkDrop.text_color(plan))
	# ---- current turn + selection rings
	var cur: Dictionary = Play.initiative.current()
	if not cur.is_empty() and not str(cur["token_id"]).is_empty():
		var tn := view.get_token_node(str(cur["token_id"]))
		if tn != null:
			ci.draw_arc(tn.position, tn.get_radius_px() + UI.s(5) * px, 0.0, TAU, 48, Color(0, 0, 0, 0.6), UI.s(5) * px, true)
			ci.draw_arc(tn.position, tn.get_radius_px() + UI.s(5) * px, 0.0, TAU, 48, accent, UI.s(3) * px, true)
	# wave 12 (multiselect): a dashed ring on EVERY selected token; the rotate handle only for a single selection
	var rings := selection_rings()
	for sid: String in rings:
		var sn := view.get_token_node(sid)
		_dashed_ring(ci, rings[sid], sn.get_radius_px() + UI.s(2) * px, Color.WHITE, px)
		if sid != Play.selected_token or Play.selection_size() != 1:
			continue
		# rotate handle (drag: 15° steps, Shift: free)
		var st := Play.find_token(sid)
		if tool == "select" and not _dragging and not bool(st.get("locked", false)):
			var h := rotate_handle_pos(sid)
			var base := sn.position + (h - sn.position).normalized() * sn.get_radius_px()
			ci.draw_line(base, h, Color(0, 0, 0, 0.6), UI.s(3) * px, true)
			ci.draw_line(base, h, Color.WHITE, UI.s(1.5) * px, true)
			ci.draw_circle(h, UI.s(7) * px, Color(0, 0, 0, 0.7))
			ci.draw_circle(h, UI.s(5.5) * px, accent if _rot_drag else Color.WHITE)
			if _rot_drag:
				_text(ci, h + Vector2(0, -UI.s(18) * px), "%d°" % int(round(_rot_deg)), accent)
	# ---- multiselect: the selection box + what its release selects (accent rings / outlines)
	if _box_on:
		var br := box_rect()
		var bcol := Color("#4cc2ff")
		ci.draw_rect(br, Color(bcol, 0.10))
		_dashed_rect(ci, br, Color(0, 0, 0, 0.55), UI.s(3) * px, UI.s(7) * px)
		_dashed_rect(ci, br, bcol, UI.s(1.5) * px, UI.s(7) * px)
		for e: Dictionary in _box_hits:
			if str(e["kind"]) == "token":
				var bn := view.get_token_node(str(e["id"]))
				if bn != null:
					ci.draw_arc(bn.position, bn.get_radius_px() + UI.s(4) * px, 0.0, TAU, 40, bcol, UI.s(2) * px, true)
			else:
				var ol := view.item_outline("runtime", str(e["id"]))
				if ol.size() >= 3:
					ol.append(ol[0])
					ci.draw_polyline(ol, bcol, UI.s(2) * px, true)
		if _box_add or _box_locked:
			var tag := (tr("adds") if _box_add else "") + (" · " if _box_add and _box_locked else "") + (tr("with locked") if _box_locked else "")
			_text(ci, Vector2(br.get_center().x, br.position.y) - Vector2(0, UI.s(14) * px), tag, bcol)
	# ---- token drag
	if _dragging:
		var blocked := view.is_move_blocked(_drag_start, _drag_pos)
		var col2 := Color("#ff5d5d") if blocked else Color.WHITE
		var fp := footprint_preview()   # wave 11 (KEY iso): the diamonds it lands on (outline above the token: _foot)
		if fp.size() >= 3:
			ci.draw_colored_polygon(fp, Color(col2, 0.14))
		ci.draw_line(_drag_start, _drag_pos, Color(0, 0, 0, 0.6), UI.s(4) * px, true)
		ci.draw_dashed_line(_drag_start, _drag_pos, col2, UI.s(2) * px, UI.s(7) * px)
		ci.draw_circle(_drag_start, UI.s(4) * px, col2)
		# iso-fix: the distance label is drawn by _foot (above the dragged token, see _draw_drag_label)
	# ---- fog tools
	var fog_col := Color("#7ee081") if _reveal() else Color("#ff7a7a")
	if tool == "fog_brush":
		# iso-fix: the brush is a floor circle (a 2:1 ellipse on iso, MapView.fog_brush)
		var ring := MapGeo.ground_circle(_hover, brush_cells * cell, view.get_grid(), 48)
		ring.append(ring[0])
		ci.draw_polyline(ring, Color(0, 0, 0, 0.6), UI.s(3) * px, true)
		ci.draw_polyline(ring, fog_col, UI.s(1.5) * px, true)
	if _rect_on:
		var rr2 := Rect2(_rect_a, Vector2.ZERO).expand(_hover)
		ci.draw_rect(rr2, Color(fog_col, 0.18))
		ci.draw_rect(rr2, fog_col, false, UI.s(2) * px)
	if not _poly.is_empty():
		var pts := _poly.duplicate()
		pts.append(_hover)
		if pts.size() >= 3 and not Geometry2D.triangulate_polygon(pts).is_empty():
			ci.draw_colored_polygon(pts, Color(fog_col, 0.15))
		pts.append(_poly[0])
		ci.draw_polyline(pts, fog_col, UI.s(2) * px, true)
		for p in _poly:
			ci.draw_circle(p, UI.s(4) * px, fog_col)
	# ---- house rule "Flanking gives advantage" (CampaignRules): marks, only in combat
	_draw_flanked(ci, px)
	# ---- measure
	if _m_on:
		_draw_measure(ci, px, cell)
	# ---- placement mode (random encounter)
	if _place_cb.is_valid():
		var red := _place_color
		var wide := cell * _place_cells
		var anchor := _press_map if _turn_held else _hover
		if _turn_held:
			ci.draw_line(anchor, _hover, red, 2 * px)
		ci.draw_circle(anchor, wide, Color(red, 0.16))
		ci.draw_arc(anchor, wide, 0.0, TAU, 48, red, UI.s(2) * px, true)
		_text(ci, _hover + Vector2(0, -wide - UI.s(14) * px), tr("Place here"), red)


func _draw_flanked(ci: MapDrawNode, px: float) -> void:
	if Play.initiative.is_empty() or not CampaignRules.is_on(str(Play.active_scene().get("campaign_id", "")), "flanking") or MapGeo.grid_type(view.get_grid()) != "square":
		return
	var icon := UI.icon("swords", 14, Color.WHITE)
	for id: String in CampaignRules.flanked(Play.tokens(), view.get_cell_px()):
		var n := view.get_token_node(id)
		if n == null or not n.is_visible_in_tree():
			continue
		var at := n.position + Vector2(-1, -1).normalized() * (n.get_radius_px() + UI.s(3) * px)
		ci.draw_circle(at, UI.s(11) * px, Color(0, 0, 0, 0.65))
		ci.draw_circle(at, UI.s(9.5) * px, Color("#c2452d"))
		var s := Vector2.ONE * UI.s(13) * px
		ci.draw_texture_rect(icon, Rect2(at - s * 0.5, s), false)


# ---- the GM's measurement on the player display (CampaignUnits "tv_measure"), with the unit the players see

var _text_px := 0.0                      # > 0 while drawing for the player display
var _tv_node: MapDrawNode


func _sync_tv_measure() -> void:
	var on := _m_on and view != null and Play.window != null and bool(CampaignUnits.of(str(Play.active_scene().get("campaign_id", "")))["tv_measure"])
	if on and (_tv_node == null or not is_instance_valid(_tv_node)):
		var shared: Node2D = Play.get("_shared")
		if shared == null or not is_instance_valid(shared):
			return
		_tv_node = MapDrawNode.new()
		_tv_node.name = "TvMeasure"
		_tv_node.material = MapView.unshaded_material()
		_tv_node.visibility_layer = MapView.LAYER_PLAYER
		_tv_node.draw_fn = _draw_tv_measure
		shared.add_child(_tv_node)
	if _tv_node != null and is_instance_valid(_tv_node):
		_tv_node.visible = on
		_tv_node.queue_redraw()


func _draw_tv_measure(ci: MapDrawNode) -> void:
	if not _m_on or view == null or Play.window == null:
		return
	_text_px = 2.0 * Play.window.k() / maxf(0.001, Play.window.get_zoom()) / maxf(0.01, UI.scale)
	_draw_measure(ci, _text_px, view.get_cell_px(), true)
	_text_px = 0.0


func _draw_measure(ci: MapDrawNode, px: float, cell: float, players: bool = false) -> void:
	var col := Color("#ffd166")
	var fill := Color(col, 0.2)
	# wave 11 (KEY iso): an iso template's size is its length on the floor ("Straight line"): a drag across the screen
	# runs diagonally through the diamonds, where the 5e count would understate the radius
	var iso_area := measure_shape != "line" and MapGeo.grid_type(view.get_grid()) == "iso"
	var m := view.measure(_m_a, _m_b, "euclidean" if iso_area else "chebyshev")
	var d := _m_a.distance_to(_m_b)
	var dir := (_m_b - _m_a).normalized() if d > 0.01 else Vector2.RIGHT
	var label := CampaignUnits.text(str(Play.active_scene().get("campaign_id", "")), float(m.get("cells", 0.0)), str(m.get("text", "")), "map", players)
	if not _m_size.is_empty():
		label = _m_size
	match measure_shape:
		"circle":
			if MapGeo.grid_type(view.get_grid()) == "iso":
				# wave 11 (KEY iso): a circle on the iso floor = a 2:1 ellipse (MapGeo ground plane)
				var el := template_polygon()
				if el.size() >= 3:
					ci.draw_colored_polygon(el, fill)
					el.append(el[0])
					ci.draw_polyline(el, col, UI.s(2) * px, true)
			else:
				ci.draw_circle(_m_a, d, fill)
				ci.draw_arc(_m_a, d, 0.0, TAU, 64, col, UI.s(2) * px, true)
			label = tr("Radius %s") % label
		"cone":
			var pts := template_polygon()
			if d > 1.0:
				ci.draw_colored_polygon(pts, fill)
				pts.append(_m_a)
				ci.draw_polyline(pts, col, UI.s(2) * px, true)
			label = tr("Cone %s") % label
		"cube":
			var sq := template_polygon()
			if d > 1.0:
				ci.draw_colored_polygon(sq, fill)
				sq.append(sq[0])
				ci.draw_polyline(sq, col, UI.s(2) * px, true)
			label = tr("Cube %s") % label
	ci.draw_line(_m_a, _m_b, Color(0, 0, 0, 0.6), UI.s(4) * px, true)
	ci.draw_line(_m_a, _m_b, col, UI.s(2) * px, true)
	ci.draw_circle(_m_a, UI.s(4) * px, col)
	ci.draw_circle(_m_b, UI.s(4) * px, col)
	_text(ci, _m_b + Vector2(0, -UI.s(20) * px) + dir * cell * 0.1, label, col)
	if players:
		return                           # the targets are the GM's business
	# playgap: the tokens in the area are the targets of the next save link (stat block) — marked with a reticle
	var red := Color("#ff6b5d")
	for tid in save_targets():
		var tn := view.get_token_node(tid)
		if tn == null:
			continue
		var rr := tn.get_radius_px() + UI.s(4) * px
		ci.draw_arc(tn.position, rr, 0.0, TAU, 40, Color(0, 0, 0, 0.6), UI.s(4) * px, true)
		ci.draw_arc(tn.position, rr, 0.0, TAU, 40, red, UI.s(2) * px, true)
		for k in 4:
			var a := Vector2.RIGHT.rotated(TAU * k / 4.0)
			ci.draw_line(tn.position + a * (rr - UI.s(5) * px), tn.position + a * (rr + UI.s(5) * px), red, UI.s(2) * px, true)


## playgap (wave 8): area of the measuring template as a polygon (cone: 5e cone, width = length; cube: square on the
## drag line). Empty for line / circle (circle: centre + radius, line: segment) or while no template is drawn.
## wave 11 (KEY iso): the shapes are built on the GROUND plane (MapGeo.to_ground) and projected back, so on iso maps a
## circle is a 2:1 ellipse (returned as a polygon there), a cube a diamond-aligned square, a cone opens on the floor.
## Square / hex maps: ground = map space, unchanged.
func template_polygon() -> PackedVector2Array:
	if not _m_on or _m_a.distance_to(_m_b) <= 0.01 or measure_shape == "line":
		return PackedVector2Array()
	var grid: Dictionary = view.get_grid() if view != null else {}
	if measure_shape == "circle" and MapGeo.grid_type(grid) != "iso":
		return PackedVector2Array()
	return shape_polygon(measure_shape, _m_a, _m_b, grid)


## Outline of a template from a to b (map px). A line is one cell wide.
static func shape_polygon(shape: String, from: Vector2, to: Vector2, grid: Dictionary, cell: float = 0.0) -> PackedVector2Array:
	var a := MapGeo.to_ground(from, grid)
	var b := MapGeo.to_ground(to, grid)
	var gd := a.distance_to(b)
	if gd <= 0.01:
		return PackedVector2Array()
	var dir := (b - a) / gd
	var n := dir.orthogonal()
	match shape:
		"cone":
			var pts := PackedVector2Array([a])
			var half := atan(0.5)          # 5e cone: width = length
			for i in 13:
				pts.append(a + dir.rotated(-half + 2.0 * half * i / 12.0) * gd)
			return MapGeo.from_ground_poly(pts, grid)
		"cube":
			return MapGeo.from_ground_poly(PackedVector2Array([a + n * gd * 0.5, a - n * gd * 0.5, b - n * gd * 0.5, b + n * gd * 0.5]), grid)
		"circle":
			return MapGeo.ground_circle(from, gd, grid, 64)
		"line":
			var w := maxf(2.0, cell) * 0.5
			return MapGeo.from_ground_poly(PackedVector2Array([a + n * w, a - n * w, b - n * w, b + n * w]), grid)
	return PackedVector2Array()


## playgap (wave 8): tokens of the shown level whose centre lies in the measuring template (circle, cone, cube; a line
## is 1 cell wide) — the targets of the next save link in Play (Play.save_target_source). [] without a template.
func save_targets() -> PackedStringArray:
	var out := PackedStringArray()
	if view == null or not _m_on or not Play.has_map():
		return out
	var d := _m_a.distance_to(_m_b)
	if d < 1.0:
		return out
	var poly := template_polygon()
	var cell := view.get_cell_px()
	var grid := view.get_grid()   # wave 11 (KEY iso): distances on the ground plane (= map px off iso)
	var ga := MapGeo.to_ground(_m_a, grid)
	var gb := MapGeo.to_ground(_m_b, grid)
	for t in Play.tokens():
		if not (t is Dictionary):
			continue
		var p := Store.v2((t as Dictionary).get("pos"))
		var gp := MapGeo.to_ground(p, grid)
		var inside := false
		match measure_shape:
			"circle":
				inside = gp.distance_to(ga) <= ga.distance_to(gb) + 0.5
			"line":
				inside = Geometry2D.get_closest_point_to_segment(gp, ga, gb).distance_to(gp) <= cell * 0.5
			_:
				inside = poly.size() >= 3 and Geometry2D.is_point_in_polygon(p, poly)
		if inside and str((t as Dictionary).get("kind", "")) != "marker":
			out.append(str((t as Dictionary).get("id", "")))
	return out


## Lay a measuring template (a spell dropped on the map, tests): shape "line" | "circle" | "cone" | "cube", a → b.
## size: the size as the rules name it ("20 ft"; "" = as measured on the grid).
func set_template(shape: String, a: Vector2, b: Vector2, size: String = "") -> void:
	measure_shape = shape
	_m_on = true
	_m_size = size
	_m_drag = false
	_m_a = a
	_m_b = b
	redraw()
