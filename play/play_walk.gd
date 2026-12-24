class_name PlayWalk
extends Node
## The walk tool of Play (key S, December 2026): click a figure = pick it (⇧ adds / removes), click the ground = the picked
## figures walk there on the way MapRoute finds; hovering shows the way. Child of PlayTools (`tools.walk`), which hands over
## presses and mouse moves while the tool is on. Figures go on walking when another tool is chosen.
##
## WHO SEES WHAT: way, target, length and marks are drawn on MapView.tool_overlay (visibility layer LAYER_TOOL: only the GM's
## own view – never the player display, the TV's level view, the loupe or the phones), the passages are PlayPassages (a
## Control on the GM's view). The players see the figure walk and what it sees.
##
## WALKING: every frame the figure's node goes on along its way at an even speed on the floor (MapView.step_token); at most
## every STEP_MS its place becomes the real one (MapView.move_token): document, sight, light, sound, explored fog, triggers,
## autosave. So the saved place is always one the figure stood on. A figure stops where a trigger area reacts
## (PlayFlow.stop_point; its whole group stops with it), goes round what changed on the way (doors, walls, enemies) or stops:
## only who is affected, one new way per frame. Scene pictures of a squad move with the leader's real steps; a walk of several
## or with pictures is one undo step, as a drag.
## Whoever else moves, drags, removes a walking figure or changes the level / scene ends its walk.
##
## HIDDEN FIGURES never change the way of figures the players see (that would give them away): it leads past or onto them as
## if they were not there; only the GM's preview marks and names them. Hidden figures themselves avoid everybody. For the
## party's figures the same goes for everybody the players cannot see right now: in the dark, round a corner, in the fog
## (MapView.token_seen_by_players = what the TV shows).
## COMES INTO SIGHT: an enemy that was in the dark and is seen after a real step stops the party's whole group; the GM gets a
## message and a mark. Once per enemy and walk (`known`, `dark` of the order); the next walk leads around him. Nobody of the group
## ends in his place or behind him (_fall_back: in a corridor they go back the way they came).
##
##   press(event, pos) · hover(event, pos) · leave()          from PlayTools
##   walk_to(pos, snap, stair = "") -> bool                   the picked figures; stair: ask / change the level on arrival
##   stop() -> bool    everybody stops (snapping: goes on into the cell he stands in); false = nobody walks on purpose
##   drop(id) · abort()   end at once, where the figure is      is_walking(id = "")
##   change_level(stair, ids)   they land beside the stair on the other level (PlayLevels.move_group)

## Several figures arrived at a passage: the view asks once (PlayActionMenu.open_ask).
signal asked(stair_id: String, ids: PackedStringArray)
## Selection, walking or preview state changed what the hint line says.
signal hint_changed

const FORMATIONS: Array = [["Spread out", "spread"], ["Keep formation", "keep"], ["Single file", "file"], ["Two abreast", "pairs"]]
const SET_FORMATION := "play_walk_formation"
const SET_SPEED := "play_walk_speed"
const SPEED_MIN := 1.0
const SPEED_MAX := 15.0
const STEP_MS := 40
## The ways of a whole group are worked out when the mouse rests this long (they take up to 40 ms).
const REST := 0.15
const COL_FAR := Color("#ff9d3c")
const COL_NO := Color("#ff5d5d")
## A figure that has to look for a new way looks this far ahead (cells) while it waits for its turn.
const AHEAD := 0.6
## Longest real step (cells) near somebody in the dark: at 0.75 cells a figure sees him even without any light.
const PEER := 0.3
## How long the GM sees the mark on an enemy who came into sight (seconds).
const SPOT := 2.5

var _said := ""             # last toast and when, see _say()
var _said_ms := 0
var tools: PlayTools
var view: MapView
var route: MapRoute
var passages: PlayPassages
## The sound of the steps (GroundMap: what they walk on).
var steps: PlaySteps
var formation := "spread"
var speed := 5.0                         # cells per second
## Everything drawn on the map (GM only).
var gizmo: MapDrawNode

# ---- walking
var _walks: Dictionary = {}              # token id -> {pts, cum, run, at, end, size, snap, doc, order, settling, lost, stale, unseen}
var _orders: Dictionary = {}             # number -> {ids, left, stair, lead, from, pics: [{kind, id, pos, at}], arrived: {id: place}, undo, party, known, dark, stopped}
var _next_order := 1
var _last_step := 0
## New ways looked for on the way so far (tests).
var replans := 0
var _recheck := false
var _walls_rev := 0
var _todo: Array = []                    # walking figures whose way has to be looked at (doors, walls, others changed)
var _at_stair: Dictionary = {}           # stair id -> {token id: place}: who arrived there last
var _met: Dictionary = {}                # enemy id -> place: came into sight there; known until he moves or the party leaves
var _spotted: Dictionary = {}            # enemy id -> msec until the GM sees the mark on him
var _news: Array = []                    # enemies the GM has to be told about once the group stands
var _dark_ids: Array = []                # who was not seen by the players at the last look
var _landed := false                     # somebody reached the end of his way in this frame: a real step too
var _advancing := false
var _asks: Array = []                    # [order, stair, ids]: arrived at a passage, asked once everybody has looked around
# ---- hovering
var _hover := Vector2.INF
var _hover_snap := true
var _hover_stair := ""
var _dirty := false
var _plan: Dictionary = {}               # the leader's plan
var _cut: Dictionary = {}                # MapRoute.split() of it by the speed
var _speed_units := -1.0
var _unseen: Array = []                  # hidden figures on the leader's way
var _group: Dictionary = {}              # plans of the whole group, once the mouse rests
var _rest := 0.0
var _seen_cell := Vector2.INF
var _quiet := Vector2.INF                # after a click: no preview until the mouse leaves this place
var _speeds: Dictionary = {}             # token id -> feet


func setup(p_tools: PlayTools) -> void:
	tools = p_tools
	view = tools.view
	name = "Walk"
	formation = str(App.get_setting(SET_FORMATION, "spread"))
	if not MapRoute.FORMATIONS.has(formation):
		formation = "spread"
	speed = clampf(Store.f(App.get_setting(SET_SPEED, 5.0), 5.0), SPEED_MIN, SPEED_MAX)
	steps = PlaySteps.new().setup(view)
	add_child(steps)
	gizmo = MapDrawNode.new()
	gizmo.name = "WalkGizmo"
	gizmo.material = MapView.unshaded_material()
	gizmo.visibility_layer = MapView.LAYER_TOOL
	gizmo.draw_fn = _draw
	view.tool_overlay.add_child(gizmo)
	passages = PlayPassages.new()
	passages.setup(view)
	passages.arranged.connect(func() -> void:      # the length keeps off the pills
		if not _plan.is_empty():
			_redraw())
	Play.items.on_the_way = _undo_ids
	Play.scene_changed.connect(abort)
	Play.selection_set_changed.connect(_on_selection)
	Play.tokens_changed.connect(_on_others)
	view.level_changed.connect(_on_level)
	view.token_moved.connect(_on_token_moved)
	view.door_changed.connect(func(_id: String, _st: int) -> void: _on_others())
	view.derived_walls_changed.connect(_on_others)
	view.vision_changed.connect(_on_sight)
	view.view_changed.connect(_redraw)
	view.mouse_exited.connect(leave)
	set_process(false)


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	App.set_continuous("play_walk", false)
	if Play.items != null and is_instance_valid(Play.items) and Play.items.on_the_way.is_valid() and Play.items.on_the_way.get_object() == self:
		Play.items.on_the_way = Callable()
	# the live MapView outlives this node (language switch rebuilds the UI)
	if gizmo != null and is_instance_valid(gizmo):
		gizmo.draw_fn = Callable()
		gizmo.queue_free()
	if passages != null and is_instance_valid(passages):
		passages.queue_free()


func _exit_tree() -> void:
	for id: String in _walks.keys():         # nothing moves out here: they stay where they are
		drop(id)


func active() -> bool:
	return tools.tool == "walk" and Play.has_map() and not tools.fit_running() and not tools.is_placing()


func set_formation(id: String) -> void:
	if MapRoute.FORMATIONS.has(id):
		formation = id
		App.set_setting(SET_FORMATION, id)
		_again()


func set_speed(v: float) -> void:
	speed = clampf(v, SPEED_MIN, SPEED_MAX)
	App.set_setting(SET_SPEED, speed)

# ================================================================ input (PlayTools)

## The tool was chosen / left.
func on_tool() -> void:
	passages.walk_tool = tools.tool == "walk"
	if tools.item_tools != null:
		tools.item_tools.show_token_handles = tools.tool != "walk"
	if tools.tool != "walk":
		leave()
		return
	_quiet = Vector2.INF
	_warm_up()


func press(mb: InputEventMouseButton, pos: Vector2) -> void:
	var sid := passages.hit(mb.position)
	if not sid.is_empty():
		_press_stair(sid)
		return
	var tid := view.token_at(pos)
	if not tid.is_empty():
		if mb.shift_pressed:
			Play.toggle_token_selected(tid)
		else:
			Play.set_selected(tid)
		return
	walk_to(pos, tools.snap_on and not mb.shift_pressed and not UI.cmd_pressed(mb))


func hover(mm: InputEventMouseMotion, pos: Vector2) -> void:
	_hover = pos
	_hover_snap = tools.snap_on and not mm.shift_pressed and not mm.ctrl_pressed and not mm.meta_pressed
	var sid := passages.hit(mm.position)
	var over := not sid.is_empty() or not view.token_at(pos).is_empty()
	view.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if over else Control.CURSOR_ARROW
	_hover_stair = sid
	if not sid.is_empty():
		_hover = Store.v2(view.find_item("stair", sid).get("pos"))
	elif over:
		_hover = Vector2.INF
	var cell := _hover
	if _hover != Vector2.INF and _hover_snap:
		cell = view.snap_center(_hover)
	if _quiet != Vector2.INF and (cell == Vector2.INF or cell.distance_to(_quiet) > view.get_cell_px() * 0.45):
		_quiet = Vector2.INF
	if cell == _seen_cell:
		return
	_seen_cell = cell
	_again()


## The mouse left the map / the tool was left: no preview.
func leave() -> void:
	_hover = Vector2.INF
	_seen_cell = Vector2.INF
	_hover_stair = ""
	_plan = {}
	_group = {}
	_dirty = false
	if passages != null:
		passages.hover_at(Vector2(-1e6, -1e6))
		passages.set_places([])
	_redraw()


# the way under the mouse has to be found again
func _again() -> void:
	_dirty = true
	_group = {}
	_rest = 0.0
	passages.set_places([])
	set_process(true)


func _on_selection() -> void:
	_speeds.clear()
	if tools.tool == "walk":
		_quiet = Vector2.INF
		_warm_up()
		_again()
	hint_changed.emit()


# the walk grids of the picked figures are built on a worker before the first click
func _warm_up() -> void:
	if not active():
		return
	for m: Dictionary in members():
		_route().prepare(float(m["size"]))


func _route() -> MapRoute:
	if route == null:
		route = MapRoute.new(view)
	return route


func _on_others() -> void:
	if not _walks.is_empty():
		_recheck = true
	if tools.tool == "walk" and _hover != Vector2.INF:
		_again()


func _on_token_moved(id: String, _from: Vector2, _to: Vector2) -> void:
	if not _walks.has(id):
		if is_party(Play.find_token(id)):
			_met.clear()                     # the party was put somewhere else
		_on_others()


# the players see more or less than before: the way under the mouse may be another one
func _on_sight() -> void:
	if _walks.is_empty() and tools.tool == "walk" and _hover != Vector2.INF:
		_again.call_deferred()


func _on_level(_lid: String) -> void:
	abort()

# ================================================================ who walks

## The picked figures that can walk, the leader first: [{id, from, size}]. The rules of a drag: squads come along, whatever
## is locked stays, riders and attachments are carried by what they sit on (PlayItems.group_movers).
func members() -> Array:
	return _movers()["figures"]


func _movers() -> Dictionary:
	var out := {"figures": [], "pics": []}
	if Play.selected_tokens.is_empty():
		return out
	for e: Dictionary in Play.items.group_movers(Play.selection_entries()):
		var id := str(e["id"])
		if str(e["kind"]) == "token":
			var t := Play.find_token(id)
			var m := {"id": id, "from": place_of(id), "size": Store.f(t.get("size", 1.0), 1.0)}
			if id == Play.selected_token:
				(out["figures"] as Array).push_front(m)
			else:
				(out["figures"] as Array).append(m)
		else:
			(out["pics"] as Array).append({"kind": str(e["kind"]), "id": id, "pos": Store.v2(view.find_item(str(e["kind"]), id).get("pos"))})
	return out


## Where a figure stands right now (a walking one: where it is drawn).
func place_of(id: String) -> Vector2:
	if _walks.has(id):
		var n := view.get_token_node(id)
		if n != null:
			return n.position
	return Store.v2(Play.find_token(id).get("pos"))


## Is this figure hidden from the players: by itself or with its fixed layer?
func is_unseen(t: Dictionary) -> bool:
	return bool(t.get("hidden", false)) or bool(view.layer_gm_parts("token", t)["band"])


## Does this figure belong to the players' side?
static func is_party(t: Dictionary) -> bool:
	return not t.is_empty() and MapRoute.side_of(t) == "party"


## Not hidden, but the players cannot see it right now (dark, out of sight, fog, under a roof) and did not just meet it.
func in_the_dark(t: Dictionary) -> bool:
	var id := str(t.get("id", ""))
	return view.get_token_node(id) != null and not view.token_seen_by_players(id) and not _is_met(t)


func _is_met(t: Dictionary) -> bool:
	var at: Variant = _met.get(str(t.get("id", "")))
	return at != null and (at as Vector2).distance_to(Store.v2(t.get("pos"))) < 1.0


# figures that must not change the way of this group: hidden ones ([] when the players do not see the group either) and for
# the party's figures everybody of another side who is in the dark
func _unseen_for(group: Array, tokens: Array) -> Array:
	var who: Array = group.map(func(id: String) -> Dictionary: return Play.find_token(id))
	if who.all(is_unseen):
		return []
	var party := who.any(is_party)
	var out: Array = []
	for t: Dictionary in tokens:
		var id := str(t.get("id", ""))
		if not group.has(id) and (is_unseen(t) or party and not is_party(t) and in_the_dark(t)):
			out.append(id)
	return out


# everybody in the way of `lead`; `skip` = the walking group. Where other groups are heading counts like somebody who stands
# there already (an enemy is walked around).
func _occupants(lead: String, skip: Array) -> Array:
	var down: Array = []
	for t: Dictionary in Play.tokens():
		if PlayLoot.is_defeated(t):
			down.append(str(t.get("id", "")))
	var all := skip + _unseen_for(skip, Play.tokens())
	var who := Play.find_token(lead)
	var out := MapRoute.occupants(Play.tokens(), who, all, down)
	var there: Array = []
	for id: String in _walks:
		if not all.has(id):
			var t := Play.find_token(id).duplicate()
			t["pos"] = Store.arr(_walks[id]["end"])
			there.append(t)
	out.append_array(MapRoute.occupants(there, who, all, down))
	return out


# unseen figures a way leads past closely (or onto): their ids, for the GM's marks
func _passed(points: PackedVector2Array, size: float, group: Array) -> Array:
	var out: Array = []
	var ids := _unseen_for(group, Play.tokens())
	var grid := view.get_grid()
	var px := view.get_cell_px()
	for id: String in ids:
		var t := Play.find_token(id)
		if str(t.get("kind", "")) == "marker" or not str(t.get("attached_to", "")).is_empty():
			continue
		var at := Store.v2(t.get("pos"))
		var reach := (size + Store.f(t.get("size", 1.0), 1.0)) * 0.42
		for i in points.size():
			if MapGeo.ground_dist(Geometry2D.get_closest_point_to_segment(at, points[maxi(0, i - 1)], points[i]), at, grid) / px < reach:
				out.append(id)
				break
	return out


func _opts(lead: String, skip: Array, snap: bool, size: float, wait: bool) -> Dictionary:
	return {"size": size, "snap": snap, "occupants": _occupants(lead, skip), "wait": wait}

# ================================================================ passages

func _press_stair(sid: String) -> void:
	var s := view.find_item("stair", sid)
	if s.is_empty():
		return
	var ids := PackedStringArray()
	for m: Dictionary in members():
		ids.append(str(m["id"]))
	if ids.is_empty():
		_nobody()
		return
	if not is_walking_any(ids) and stands_at(sid, ids) and not MapLevels.stair_target(view.get_map(), s).is_empty():
		change_level(sid, ids)
		return
	walk_to(Store.v2(s.get("pos")), tools.snap_on, sid)


## Do all of them stand at this passage: on it or right beside it with nothing between, or they just arrived there?
func stands_at(sid: String, ids: PackedStringArray) -> bool:
	var s := view.find_item("stair", sid)
	if s.is_empty() or ids.is_empty():
		return false
	var p := Store.v2(s.get("pos"))
	var grid := view.get_grid()
	var arrived: Dictionary = _at_stair.get(sid, {})
	for id in ids:
		var t := Play.find_token(id)
		var at := Store.v2(t.get("pos"))
		if arrived.has(id) and (arrived[id] as Vector2).distance_to(at) < 1.0:
			continue
		var reach := (Store.f(s.get("size", 1.0), 1.0) + Store.f(t.get("size", 1.0), 1.0)) * 0.5 + 0.45
		if t.is_empty() or MapGeo.ground_dist(at, p, grid) / view.get_cell_px() > reach or view.is_move_blocked(at, p):
			return false
	return true


## The figures take the passage: they land on free places beside its other end (never on it: it stays visible and nobody is
## asked again). Returns the ids that changed.
func change_level(sid: String, ids: PackedStringArray) -> PackedStringArray:
	var doc := view.get_map()
	var tgt := MapLevels.stair_target(doc, view.find_item("stair", sid))
	if tgt.is_empty():
		return PackedStringArray()
	for id in ids:
		drop(id)
	_at_stair.erase(sid)
	var here := PackedStringArray()
	for id in ids:
		if not Play.find_token(id).is_empty():
			here.append(id)
	return PlayLevels.move_group(landing(str(tgt["level"]), tgt["pos"], here), str(tgt["level"]))


## Free places around `at` on a level for these figures of the shown level: [{id, pos}] in their order.
func landing(level: String, at: Vector2, ids: PackedStringArray) -> Array:
	var out: Array = []
	if ids.is_empty():
		return out
	var doc := view.get_map()
	var there := PlayTvLevel.build_doc(doc, level)
	var r := MapRoute.new()
	r.use_doc(there)
	# Enemies there count although the players do not see them yet: a figure put down right on one would stand in his place.
	# On the way it would have stopped before him. Only those the GM hides are ignored.
	var occ := MapRoute.occupants(there.get("tokens", []), Play.find_token(ids[0]), _unseen_for(Array(ids), there.get("tokens", [])))
	for o: Dictionary in occ:
		o["hostile"] = false                       # they land, they do not walk past anybody
	for s: Variant in there.get("stairs", []):     # nobody stands on a passage
		if s is Dictionary:
			occ.append({"pos": Store.v2((s as Dictionary).get("pos")), "size": minf(1.0, Store.f((s as Dictionary).get("size", 1.0), 1.0)), "hostile": false})
	var list: Array = []
	for id in ids:
		list.append({"id": id, "from": at, "size": Store.f(Play.find_token(id).get("size", 1.0), 1.0)})
	var plans := {}
	for reach: float in [3.0, 8.0]:
		var g := r.plan_group(list, at, "spread", {"snap": tools.snap_on, "occupants": occ, "reach": reach})
		plans = g["plans"]
		if ids.size() == plans.size() and Array(ids).all(func(id: String) -> bool: return bool(plans[id]["ok"])):
			break
	for id in ids:
		# no free place anywhere near (or the passage lies inside a wall): on the passage, as before
		var ok: bool = plans.has(id) and bool(plans[id]["ok"])
		out.append({"id": id, "pos": plans[id]["end"] if ok else at})
	return out

# ================================================================ starting

# A toast; the same text not again for three seconds (several clicks in a row).
func _say(text: String, kind: String) -> void:
	var now := Time.get_ticks_msec()
	if text == _said and now - _said_ms < 3000:
		return
	_said = text
	_said_ms = now
	App.toast(text, kind)


func _nobody() -> void:
	if Play.selected_tokens.is_empty():
		_say(I18n.t("Click a figure first, then the place it should walk to."), "info")
	else:
		_say(I18n.t("Locked – unlock it first (menu or outliner)."), "info")


## The picked figures walk to a map position. false: nobody can (a toast says why).
func walk_to(pos: Vector2, snap: bool, stair: String = "") -> bool:
	if not Play.has_map():
		return false
	var mv := _movers()
	var list: Array = mv["figures"]
	if list.is_empty():
		_nobody()
		return false
	var lead := str(list[0]["id"])
	var ids: Array = list.map(func(m: Dictionary) -> String: return str(m["id"]))
	view.flush_updates()                     # whom the players see now
	var opts := _opts(lead, ids, snap, float(list[0]["size"]), true)
	var plans := {}
	var reason := ""
	if list.size() == 1:
		plans[lead] = _route().plan(list[0]["from"], pos, opts)
		reason = str(plans[lead]["reason"])
	else:
		var g := _route().plan_group(list, pos, formation, opts)
		plans = g["plans"]
		reason = str(g["reason"])
	_quiet = view.snap_center(pos) if snap else pos
	_plan = {}
	_group = {}
	var going: Array = []
	var stay := 0
	for id: String in ids:
		if bool(plans[id]["ok"]):
			going.append(id)
		else:
			stay += 1
	if going.is_empty():
		_say(reason_text(reason), "warning")
		_redraw()
		return false
	if stay > 0:
		_say((I18n.t("%d figures found no way and stay.") % stay) if stay != 1 else I18n.t("1 figure found no way and stays."), "info")
	# a plain click that ends on a passage is an arrival there too
	if stair.is_empty() and going.has(lead):
		var under := view.stairs_under(plans[lead]["end"])
		if not under.is_empty() and not view.stairs_under(list[0]["from"]).has(under[0]):
			stair = under[0]
	if not stair.is_empty() and MapLevels.stair_target(view.get_map(), view.find_item("stair", stair)).is_empty():
		stair = ""
	var no := _next_order
	_next_order += 1
	var watch := {"party": ids.any(func(id: String) -> bool: return is_party(Play.find_token(id))), "known": {}, "dark": {}}
	_note(watch)
	for id: String in ids:
		_take_out(id)
	var pics: Array = []
	for p: Dictionary in mv["pics"]:         # read again: the walk that just ended put them down somewhere else
		var at := Store.v2(Play.items.find(str(p["id"])).get("pos"))
		pics.append({"kind": p["kind"], "id": p["id"], "pos": at, "at": at})
		for o: Dictionary in _orders.values():
			o["pics"] = (o["pics"] as Array).filter(func(q: Dictionary) -> bool: return str(q["id"]) != str(p["id"]))
	var front := lead if going.has(lead) else str(going[0])
	# one undo step for all of it, taken now; a single figure's plain move is none (both as for a drag)
	var undo := going.size() > 1 or not pics.is_empty()
	if undo:
		var fields := {}
		for id: String in going:
			fields[id] = ["pos"]
		Play.items.begin_batch(fields)
	_orders[no] = {"ids": going, "left": going.size(), "stair": stair, "lead": front, "from": place_of(front), "pics": pics, "arrived": {}, "undo": undo}
	(_orders[no] as Dictionary).merge(watch)
	for m: Dictionary in list:
		var id := str(m["id"])
		if not going.has(id):
			continue
		if MapAttach.is_attached(Play.find_token(id)) and str(plans[id]["reason"]) != "here":
			Play.items.detach("token", id)       # it gets off what it sat on, as when it is dragged away
		_start(id, plans[id], float(m["size"]), snap, no)
	steps.begin()
	if undo:
		Play.items.end_batch(going.any(func(id: String) -> bool: return str(plans[id]["reason"]) != "here"))
	_begin()
	return true


func _begin() -> void:
	_recheck = true                          # those who walk already learn where the new ones are heading
	_last_step = Time.get_ticks_msec()
	App.set_continuous("play_walk", not _walks.is_empty())
	set_process(true)
	hint_changed.emit()
	_redraw()


func _start(id: String, plan: Dictionary, size: float, snap: bool, order: int, settling: bool = false, trail := PackedVector2Array()) -> void:
	_walks[id] = {"end": plan["end"], "size": size, "snap": snap, "doc": Store.v2(Play.find_token(id).get("pos")), "order": order, "settling": settling, "lost": false, "stale": false, "trail": trail}
	_set_way(_walks[id], plan["points"])
	_walks[id]["unseen"] = _passed(plan["points"], size, _orders[order]["ids"])


func _set_way(w: Dictionary, pts: PackedVector2Array) -> void:
	var cum := PackedFloat32Array([0.0])
	var grid := view.get_grid()
	var px := view.get_cell_px()
	for i in range(1, pts.size()):
		cum.append(cum[i - 1] + MapGeo.ground_dist(pts[i - 1], pts[i], grid) / px)
	w["pts"] = pts
	w["cum"] = cum
	w["run"] = cum[cum.size() - 1]
	w["at"] = 0.0


static func reason_text(reason: String) -> String:
	match reason:
		"enemies":
			return I18n.t("Enemies block the way.")
		"no_space":
			return I18n.t("No free place there.")
		"start":
			return I18n.t("The figure cannot get away from its place.")
		"outside":
			return I18n.t("That is outside the map.")
		"too_big":
			return I18n.t("The map has too many cells for finding ways.")
	return I18n.t("No way there.")

# ================================================================ walking

func is_walking(id: String = "") -> bool:
	return not _walks.is_empty() if id.is_empty() else _walks.has(id)


func is_walking_any(ids: PackedStringArray) -> bool:
	for id in ids:
		if _walks.has(id):
			return true
	return false


func _process(delta: float) -> void:
	if not _walks.is_empty():
		_advance(minf(delta, 0.1))
	if _dirty:
		_look()
	elif not _plan.is_empty() and _group.is_empty() and Play.selected_tokens.size() > 1:
		_rest += delta
		if _rest >= REST:
			_look_group()
	if _walks.is_empty() and not _dirty and (_plan.is_empty() or not _group.is_empty() or Play.selected_tokens.size() < 2):
		set_process(false)


func _advance(delta: float) -> void:
	if view.walls_rev != _walls_rev:
		_walls_rev = view.walls_rev
		_recheck = true
	if _recheck:
		_recheck = false
		for id: String in _walks:
			if not _todo.has(id):
				_todo.append(id)
	if not _todo.is_empty():
		view.flush_updates()                 # whom the players see now
		_go_round()
	var now := Time.get_ticks_msec()
	var step := now - _last_step >= STEP_MS
	var parts := 1
	if speed * (delta + STEP_MS / 1000.0) > PEER and _near_dark():
		step = true                          # nobody in the dark is jumped over
		parts = maxi(1, ceili(speed * delta / PEER))
	if step:
		_last_step = now
	_advancing = true
	for i in parts:
		if _walks.is_empty():
			break
		var orders: Array = _orders.values()     # who arrives with this step still looks around
		_landed = false
		_move_all(delta / parts, step)
		if step or _landed:
			_look_out(orders)
	_advancing = false
	_tell()
	_ask()
	tools.redraw()
	_redraw()
	if _walks.is_empty():
		steps.rest()
		App.set_continuous("play_walk", false)
		App.keep_smooth(0.3)
		hint_changed.emit()


func _move_all(delta: float, step: bool) -> void:
	var cell := view.get_cell_px()
	for id: String in _walks.keys():
		if not _walks.has(id):               # its group stopped a moment ago
			continue
		var w: Dictionary = _walks[id]
		var t := Play.find_token(id)
		var n := view.get_token_node(id)
		if t.is_empty() or n == null or Store.v2(t.get("pos")).distance_to(w["doc"]) > 0.5 or bool(t.get("locked", false)):
			drop(id, false)                  # removed, moved by somebody else, locked
			continue
		if bool(w["stale"]) and not _free_ahead(id, w, speed * delta):
			continue                         # it waits for its new way
		w["at"] = minf(float(w["at"]) + speed * delta, w["run"])
		var to := _point(w)
		var from := n.position
		if not bool(w["settling"]):
			var hit: Dictionary = Play.flow.stop_point(id, from, to, cell * 0.12)
			if not hit.is_empty():
				_stop_group(int(w["order"]), id, hit)
				continue
		steps.moved(id, from, to)
		if float(w["at"]) >= float(w["run"]):
			_arrive(id)
		elif step:
			view.move_token(id, to)
			w["doc"] = to
		else:
			view.step_token(id, to)
		if _walks.has(id):
			_carry(int(w["order"]), id, to, step)

# ================================================================ who comes into sight

# Whom do the players see now? Fills known / dark of a group; returns the enemies that were in the dark until now.
func _note(o: Dictionary) -> Array:
	var out: Array = []
	if not bool(o.get("party", false)):
		return out
	var known: Dictionary = o["known"]
	var dark: Dictionary = o["dark"]
	for t: Dictionary in Play.tokens():
		var id := str(t.get("id", ""))
		if known.has(id) or MapRoute.side_of(t) != "hostile":
			continue
		if is_unseen(t):                     # hidden by the GM: never comes into sight by itself
			dark.erase(id)
		elif in_the_dark(t):
			dark[id] = true
		else:
			known[id] = true
			if dark.erase(id) and not PlayLoot.is_defeated(t):
				out.append(id)
	return out


# After a real step: an enemy the players did not see before stops the group (one message for all of them).
func _look_out(orders: Array) -> void:
	view.flush_updates()
	var dark: Array = []
	for t: Dictionary in Play.tokens():
		if not is_party(t) and in_the_dark(t):
			dark.append(str(t.get("id", "")))
	if dark != _dark_ids:
		_dark_ids = dark
		_recheck = true                      # whoever is seen now has to be walked around
	var found := {}
	var halt: Array = []
	for o: Dictionary in orders:
		var ids := _note(o)
		for id: String in ids:
			found[id] = true
		if not ids.is_empty():
			halt.append(o)
	if found.is_empty():
		return
	for id: String in found:
		_met[id] = Store.v2(Play.find_token(id).get("pos"))
		_spotted[id] = Time.get_ticks_msec() + int(SPOT * 1000.0)
	for o: Dictionary in halt:
		o["stair"] = ""
		o["stopped"] = true
		_fall_back(o, found.keys())
	for id: String in found:
		if not _news.has(id):
			_news.append(id)
	get_tree().create_timer(SPOT + 0.05).timeout.connect(_redraw)


# The message comes when the stopped figures stand: whoever is seen with their last half cell is in it too.
func _tell() -> void:
	if _news.is_empty():
		return
	for w: Dictionary in _walks.values():
		if bool(w["settling"]) and (_orders.get(w["order"], {}) as Dictionary).has("stopped"):
			return
	var there := _news.filter(func(id: String) -> bool: return not Play.find_token(id).is_empty())      # removed meanwhile: no news
	_news = []
	if not there.is_empty():
		App.toast(sight_text(there.map(func(id: String) -> String: return str(Play.find_token(id).get("name", "")))), "info")


static func sight_text(names: Array) -> String:
	var each := {}
	for n: String in names:
		if not n.strip_edges().is_empty():
			each[n] = true
	if names.size() == 1:
		return I18n.t("%s comes into sight") % (names[0] if each.size() == 1 else I18n.t("An enemy"))
	if names.size() > 3 or each.size() < names.size():
		return I18n.t("%d enemies come into sight") % names.size()
	return I18n.t("%s come into sight") % ", ".join(PackedStringArray(names))


# is somebody in the dark so near to a walking figure that it could pass him within one step?
func _near_dark() -> bool:
	var px := view.get_cell_px()
	var grid := view.get_grid()
	for o: Dictionary in _orders.values():
		for e: String in o["dark"]:
			var at := Store.v2(Play.find_token(e).get("pos"))
			for id: String in o["ids"]:
				if _walks.has(id) and MapGeo.ground_dist(place_of(id), at, grid) / px < speed * 0.2 + 1.2:
					return true
	return false


func _point(w: Dictionary) -> Vector2:
	var cum: PackedFloat32Array = w["cum"]
	var pts: PackedVector2Array = w["pts"]
	var at := float(w["at"])
	var i := clampi(cum.bsearch(at), 1, maxi(1, cum.size() - 1))
	if pts.size() < 2:
		return w["end"]
	var len := cum[i] - cum[i - 1]
	return pts[i - 1].lerp(pts[i], (at - cum[i - 1]) / len if len > 0.0 else 1.0)


# Scene pictures of the squad / the selection go along by the leader's step. real: their places in the document too – always
# together with the leader's own, so whatever is saved or shown again holds a matching pair.
func _carry(no: int, id: String, to: Vector2, real: bool) -> void:
	var o: Dictionary = _orders.get(no, {})
	if o.is_empty() or str(o["lead"]) != id or (o["pics"] as Array).is_empty():
		return
	var places := {}
	for p: Dictionary in (o["pics"] as Array).duplicate():
		var pid := str(p["id"])
		var d := Play.items.find(pid)
		if d.is_empty() or Store.v2(d.get("pos")).distance_to(p["at"]) > 0.5 or (tools.item_tools.is_active() and tools.item_tools.item_id == pid):
			(o["pics"] as Array).erase(p)     # removed, moved or grabbed by somebody else
			continue
		var at: Vector2 = (p["pos"] as Vector2) + to - (o["from"] as Vector2)
		if real:
			places[pid] = at
			p["at"] = at
			continue
		var n := view.get_item_node(str(p["kind"]), pid)
		if n != null:
			n.position = at
			tools.item_tools._drag_children_of(pid, at, Store.f(d.get("rotation", 0.0)))
	if not places.is_empty():
		Play.items.carry(places)


# The leader is gone or was moved by somebody else: the pictures stay where the document has them.
func _leave_pics(no: int, id: String) -> void:
	var o: Dictionary = _orders.get(no, {})
	if o.is_empty() or str(o["lead"]) != id:
		return
	for p: Dictionary in o["pics"]:
		view.update_item(str(p["kind"]), str(p["id"]))
	o["pics"] = []


# the figures whose places belong to an undo step made right now (PlayItems.on_the_way)
func _undo_ids() -> Array:
	return _walks.keys().filter(func(id: String) -> bool: return bool((_orders.get(_walks[id]["order"], {}) as Dictionary).get("undo", false)))


# the way that is left, from the figure on; reach: only so many cells of it
func _ahead_of(w: Dictionary, reach: float = INF) -> PackedVector2Array:
	var pts := PackedVector2Array([_point(w)])
	var cum: PackedFloat32Array = w["cum"]
	for i in cum.size():
		if cum[i] >= float(w["at"]) + reach:
			break
		if cum[i] > float(w["at"]) + 0.001:
			pts.append((w["pts"] as PackedVector2Array)[i])
	if reach < INF:
		pts.append(_point({"cum": cum, "pts": w["pts"], "end": w["end"], "at": minf(float(w["at"]) + reach, w["run"])}))
	return pts


# the way it has come since the click, up to where it is now
func _behind(w: Dictionary) -> PackedVector2Array:
	var out: PackedVector2Array = (w["trail"] as PackedVector2Array).duplicate()
	var cum: PackedFloat32Array = w["cum"]
	for i in cum.size():
		if cum[i] >= float(w["at"]):
			break
		out.append((w["pts"] as PackedVector2Array)[i])
	out.append(_point(w))
	return out


# may a figure that still waits for its new way go on for this step?
func _free_ahead(id: String, w: Dictionary, step: float) -> bool:
	var pts := _ahead_of(w, step + AHEAD)
	var state := _route().check(pts, {"size": w["size"], "occupants": _occupants(id, _orders[w["order"]]["ids"])}, false)
	if state == "building":
		for i in range(1, pts.size()):
			if view.is_move_blocked(pts[i - 1], pts[i]):
				return false
		return true
	return state.is_empty()


# Doors, walls or figures changed: whose way is not open any more looks for another one from where he is – one figure per
# frame (a way takes up to 10 ms on a large map); the others go on.
func _go_round() -> void:
	var planned := false
	for id: String in _todo.duplicate():
		if not _walks.has(id) or bool(_walks[id]["settling"]):
			_todo.erase(id)
			continue
		var w: Dictionary = _walks[id]
		if planned and bool(w["stale"]):
			continue
		var occ := _occupants(id, _orders[w["order"]]["ids"])
		for other: String in _orders[w["order"]]["ids"]:
			if other != id:
				occ.append({"id": other, "pos": _walks[other]["end"] if _walks.has(other) else place_of(other), "size": Store.f(Play.find_token(other).get("size", 1.0), 1.0), "hostile": false})
		var state := _route().check(_ahead_of(w), {"size": w["size"], "occupants": occ})
		w["stale"] = not state.is_empty()
		if state.is_empty():
			_todo.erase(id)
			w["unseen"] = _passed(_ahead_of(w), w["size"], _orders[w["order"]]["ids"])
			continue
		if planned or state == "building":
			continue
		planned = true
		replans += 1
		_todo.erase(id)
		w["stale"] = false
		var r := _route().plan(place_of(id), w["end"], {"size": w["size"], "snap": w["snap"], "occupants": occ})
		if bool(r["ok"]):
			w["end"] = r["end"]
			w["trail"] = _behind(w)
			_set_way(w, r["points"])
			w["unseen"] = _passed(r["points"], w["size"], _orders[w["order"]]["ids"])
		else:
			_say(I18n.t("The way is blocked now: %s") % reason_text(str(r["reason"])), "info")
			w["lost"] = true                 # it did not arrive; the others of its group still do
			_settle(id)


func _arrive(id: String) -> void:
	var w: Dictionary = _walks[id]
	view.move_token(id, w["end"])
	var no := int(w["order"])
	_carry(no, id, w["end"], true)
	_walks.erase(id)
	_landed = true
	_recheck = true                          # it stands here now: in the way of others?
	Play.items.after_token_drop(id)          # onto a mount = rides it, as after a drag
	_done(no, id, not bool(w["lost"]))


func _done(no: int, id: String, arrived: bool) -> void:
	var o: Dictionary = _orders.get(no, {})
	if o.is_empty():
		return
	o["left"] = int(o["left"]) - 1
	var there: Dictionary = o["arrived"]
	if arrived and not Play.find_token(id).is_empty():
		there[id] = Store.v2(Play.find_token(id).get("pos"))
	if int(o["left"]) > 0:
		return
	_orders.erase(no)
	if there.size() == (o["ids"] as Array).size() and not o.has("stopped"):      # the party has gone on: who is out of sight now is news again
		view.flush_updates()
		for e: String in _met.keys():
			if not view.token_seen_by_players(e):
				_met.erase(e)
	var sid := str(o["stair"])
	if sid.is_empty() or view.find_item("stair", sid).is_empty():
		return
	var ids := PackedStringArray()
	var places := {}
	for a: String in o["ids"]:               # who arrived and was not sent, moved or taken away since
		if there.has(a) and not _walks.has(a) and Store.v2(Play.find_token(a).get("pos")).distance_to(there[a]) < 1.0:
			ids.append(a)
			places[a] = there[a]
	if ids.is_empty():
		return
	_at_stair[sid] = places
	_asks.append([o, sid, ids])
	if not _advancing:
		_ask()


# The question at a passage. Not when an enemy came into sight with the very last step: the GM has the message to deal with;
# they stand there, so a click on the passage changes the level at once.
func _ask() -> void:
	var list := _asks
	_asks = []
	for a: Array in list:
		if not str(a[0]["stair"]).is_empty():
			asked.emit(a[1], a[2])

# ================================================================ stopping

## Everybody stops (Esc). With snapping they still step into the cell they are in. false: nobody walks (any more).
func stop() -> bool:
	var had := false
	for id: String in _walks.keys():
		if _walks.has(id) and not bool(_walks[id]["settling"]):
			had = true
			_orders[_walks[id]["order"]]["stair"] = ""
			_orders[_walks[id]["order"]]["stopped"] = true
			_settle(id)
	if had:
		_quiet = Vector2.INF
		hint_changed.emit()
	return had


# A trigger reacts to figure `id`: it enters the area (the event runs), it and its whole group stop there.
func _stop_group(no: int, id: String, hit: Dictionary) -> void:
	var o: Dictionary = _orders[no]
	o["stair"] = ""
	o["stopped"] = true
	view.move_token(id, hit["pos"])
	_walks[id]["doc"] = hit["pos"]
	_carry(no, id, hit["pos"], true)
	_settle(id, str(hit["area"]))
	for other: String in o["ids"]:
		if other != id and _walks.has(other) and not bool(_walks[other]["settling"]):
			_settle(other)


# The figure's place is where it is now; with snapping it steps on into the nearest free cell (area: only one inside it).
func _settle(id: String, area: String = "") -> void:
	var w: Dictionary = _walks[id]
	var here := place_of(id)
	view.move_token(id, here)
	w["doc"] = here
	var no := int(w["order"])
	_carry(no, id, here, true)
	if bool(w["snap"]):
		# mates who are still walking are only passing by: where they are drawn right now is no taken place (they settle after
		# this one); where they are heading counts when only this one stops
		var mates: Array = (_orders[no]["ids"] as Array).filter(func(o: String) -> bool: return o != id and _walks.has(o) and not bool(_walks[o]["settling"]))
		var occ := _occupants(id, [id] + mates)
		if bool(w["lost"]):
			for o: String in mates:
				occ.append({"id": o, "pos": _walks[o]["end"], "size": _walks[o]["size"], "hostile": false})
		var ahead := (_point({"cum": w["cum"], "pts": w["pts"], "end": w["end"], "at": minf(float(w["at"]) + 0.5, w["run"])}) - here)
		var tries: Array = [[here, 1.5]] if area.is_empty() else [[here, 1.5], [here + ahead, 1.5]]
		for t: Array in tries:
			var r := _route().plan(here, t[0], {"size": w["size"], "snap": w["snap"], "occupants": occ, "reach": t[1]})
			if not bool(r["ok"]) or float(r["run"]) > float(t[1]) + 0.1:
				continue
			if not area.is_empty() and not SceneFlow.areas_at(view.get_map(), view.get_level(), r["end"]).has(area):
				continue
			_start(id, r, w["size"], w["snap"], no, true)
			_walks[id]["lost"] = w["lost"]
			return
	_walks.erase(id)
	_recheck = true
	_done(no, id, not bool(w["lost"]))


# Enemies came into sight, maybe right in front of them: the whole group stops on free places, never past an enemy or nearer
# to him than a figure beside him stands. Whoever is nearest to him takes the nearest place; those behind go back the way
# they came when there is no room (a corridor). Somebody already settling only when an enemy just seen stands in his way.
func _fall_back(o: Dictionary, found: Array) -> void:
	var grid := view.get_grid()
	var px := view.get_cell_px()
	var gap := func(at: Vector2) -> float:   # px to the nearest of them
		var least := INF
		for e: String in found:
			least = minf(least, MapGeo.ground_dist(at, Store.v2(Play.find_token(e).get("pos")), grid))
		return least
	var near := {}                           # who has to find a place -> its gap
	for id: String in o["ids"]:
		if not _walks.has(id) or not is_same(_orders.get(_walks[id]["order"]), o):
			continue
		var w: Dictionary = _walks[id]
		if bool(w["settling"]) and _route().check(_ahead_of(w), {"size": w["size"], "occupants": _occupants(id, o["ids"])}).is_empty():
			continue
		near[id] = gap.call(place_of(id))
	var who: Array = near.keys()
	who.sort_custom(func(a: String, b: String) -> bool: return near[a] < near[b])
	while not who.is_empty():
		var id: String = who.pop_front()
		if not _walks.has(id):
			continue
		var w: Dictionary = _walks[id]
		var no := int(w["order"])
		var here := place_of(id)
		var trail := _behind(w)
		view.move_token(id, here)
		w["doc"] = here
		_carry(no, id, here, true)
		var occ := _occupants(id, o["ids"])
		for m: String in o["ids"]:           # those of the group who have their place
			var t := Play.find_token(m)
			if m != id and not who.has(m) and not t.is_empty() and not MapAttach.is_attached(t):
				occ.append({"id": m, "pos": _walks[m]["end"] if _walks.has(m) else place_of(m), "size": Store.f(t.get("size", 1.0), 1.0), "hostile": false})
		var back := trail.duplicate()
		back.reverse()
		var opts := {"size": w["size"], "snap": w["snap"], "occupants": occ}
		var way := PackedVector2Array()
		for reach: float in [1.5, 0.0, 3.0 + (o["ids"] as Array).size()]:
			if reach == 0.0:
				way = _route().retreat(back, opts)
			else:
				var r := _route().plan(here, here, opts.merged({"reach": reach}))
				way = r["points"] if bool(r["ok"]) and float(r["run"]) <= reach + 0.1 else PackedVector2Array()
				if reach == 1.5 and not way.is_empty() and float(gap.call(r["end"])) < float(near[id]) - 0.75 * px:
					way = PackedVector2Array()       # on into its own cell, but not past the others towards him
			if not way.is_empty():
				break
		if way.is_empty() or MapGeo.ground_dist(here, way[way.size() - 1], grid) < 0.01 * px:
			if not way.is_empty():           # it stands well; else there is no room anywhere: right here
				view.move_token(id, way[way.size() - 1])
				_carry(no, id, way[way.size() - 1], true)
			_walks.erase(id)
			_recheck = true
			_done(no, id, not bool(w["lost"]))
			continue
		_start(id, {"points": way, "end": way[way.size() - 1]}, w["size"], w["snap"], no, true, trail)
		_walks[id]["lost"] = w["lost"]


## The walk of one figure ends at once where it is (somebody grabs it). keep: its place now is the real one. The others of
## its group go on (and are still asked at the stairs).
func drop(id: String, keep: bool = true) -> void:
	if not _walks.has(id):
		return
	var no := int(_walks[id]["order"])
	if keep and view.get_token_node(id) != null and not Play.find_token(id).is_empty():
		view.move_token(id, place_of(id))
		_carry(no, id, place_of(id), true)
	_leave_pics(no, id)
	_walks.erase(id)
	_recheck = true
	_done(no, id, false)
	_tell()
	if _walks.is_empty():
		App.set_continuous("play_walk", false)
		hint_changed.emit()
	_redraw()


# out of its old group, because it gets a new way
func _take_out(id: String) -> void:
	for o: Dictionary in _orders.values():
		(o["arrived"] as Dictionary).erase(id)       # it leaves the passage again: not asked with the others
	drop(id)


## Another scene / level is shown: every walk ends; the figures stand where they were put last.
func abort() -> void:
	var had := not _walks.is_empty()
	steps.rest()
	_walks.clear()
	_orders.clear()
	_todo.clear()
	_at_stair.clear()
	_met.clear()
	_spotted.clear()
	_news = []
	_asks = []
	_dark_ids.clear()
	_speeds.clear()
	_recheck = false
	leave()
	_quiet = Vector2.INF
	if had:
		App.set_continuous("play_walk", false)
		hint_changed.emit()
	if passages != null:
		passages.touch()
	_warm_up.call_deferred()

# ================================================================ the preview

# The leader's way to the mouse, at most once per frame and only for a new place.
func _look() -> void:
	_dirty = false
	_plan = {}
	_cut = {}
	_unseen = []
	var list := members() if active() and _hover != Vector2.INF and _quiet == Vector2.INF else []
	if not list.is_empty() and not _walks.has(str(list[0]["id"])):
		var ids: Array = list.map(func(m: Dictionary) -> String: return str(m["id"]))
		_plan = _route().plan(list[0]["from"], _hover, _opts(str(list[0]["id"]), ids, _hover_snap or not _hover_stair.is_empty() and tools.snap_on, float(list[0]["size"]), false))
		if str(_plan["reason"]) == "building":
			_plan = {}
			_dirty = true                  # the grid is being built on a worker: look again next frame
		elif bool(_plan["ok"]):
			_speed_units = slowest(ids)
			_unseen = _passed(_plan["points"], float(list[0]["size"]), ids)
			_cut = MapRoute.split(_plan["points"], view.get_grid(), _speed_units) if _speed_units > 0.0 else {"near": _plan["points"], "far": PackedVector2Array()}
	_redraw()


# where the others of a group would stand
func _look_group() -> void:
	var list := members()
	if list.size() < 2 or _hover == Vector2.INF:
		_group = {"plans": {}}
		return
	var ids: Array = list.map(func(m: Dictionary) -> String: return str(m["id"]))
	_group = _route().plan_group(list, _hover, formation, _opts(str(list[0]["id"]), ids, _hover_snap, float(list[0]["size"]), false))
	var rings: Array = []                    # their places also above the pills
	for id: String in _group["plans"]:
		if id != str(list[0]["id"]) and bool(_group["plans"][id]["ok"]):
			rings.append(_ring(_group["plans"][id]["end"], Store.f(Play.find_token(id).get("size", 1.0), 1.0)))
	passages.set_places(rings)
	_redraw()


## The preview under the mouse: {} or {plan, near, far, speed, group} (tests).
func preview() -> Dictionary:
	if _plan.is_empty():
		return {}
	return {"plan": _plan, "near": _cut.get("near", PackedVector2Array()), "far": _cut.get("far", PackedVector2Array()), "speed": _speed_units, "group": _group, "unseen": _unseen}


## The walking speed of the slowest of them in the map's unit (-1 = nobody's is known).
func slowest(ids: Array) -> float:
	var out := -1.0
	for id: String in ids:
		if not _speeds.has(id):
			_speeds[id] = speed_ft(Play.find_token(id))
		var ft := float(_speeds[id])
		if ft > 0.0:
			var u := to_units(ft, view.get_grid())
			if u > 0.0 and (out < 0.0 or u < out):
				out = u
	return out


## Feet -> the map's own unit; -1 for a unit that has nothing to do with a turn (miles, hours …).
static func to_units(ft: float, grid: Dictionary) -> float:
	match str(grid.get("unit", "ft")).strip_edges().to_lower().trim_suffix("."):
		"ft", "feet", "foot", "fuß", "fuss", "'":
			return ft
		"m", "meter", "metre", "meters", "metres":
			return ft * 0.3
		"cells", "cell", "squares", "square", "felder", "feld", "kästchen":
			return ft / 5.0 * Store.f(grid.get("units_per_cell", 1.0), 1.0)
	return -1.0


## Walking speed of a figure in feet: its character sheet, else its creature (own or compendium), else its NPC's stat block.
## -1 = not known.
static func speed_ft(t: Dictionary) -> float:
	var ch := str(t.get("character_id", ""))
	if not ch.is_empty():
		return parse_speed(Campaigns.get_character(ch).get("speed"))
	var ref := ""
	if not str(t.get("creature_id", "")).is_empty():
		ref = "mine:" + str(t["creature_id"])
		if not Library.has_item(str(t["creature_id"])):
			return -1.0
		return parse_speed(Library.load_doc(str(t["creature_id"])).get("speed"))
	if not str(t.get("compendium_id", "")).is_empty():
		ref = "cmp:" + str(t["compendium_id"])
	elif not str(t.get("npc_id", "")).is_empty():
		var sb: Variant = NpcStore.get_npc(str(t["npc_id"])).get("statblock")
		ref = str((sb as Dictionary).get("ref", "")) if sb is Dictionary else ""
	return parse_speed(EnemyDB.creature_doc(ref).get("speed")) if not ref.is_empty() else -1.0


## "30 ft., climb 30 ft." -> 30 · "9 m" -> 30 · {walk: 30} -> 30 · 30 -> 30 · "" / null -> -1. A text that starts with
## another kind of moving ("fly 60 ft.") has no walking speed.
static func parse_speed(v: Variant) -> float:
	if v is int or v is float:
		return float(v) if float(v) > 0.0 else -1.0
	if v is Dictionary:
		return parse_speed((v as Dictionary).get("walk"))
	if not (v is String):
		return -1.0
	var re := RegEx.create_from_string("^\\s*(?:(?:walk|speed|gehen|zu fuß)\\s*:?\\s*)?(\\d+(?:[.,]\\d+)?)\\s*(m\\b|meter)?")
	var m := re.search((v as String).to_lower())
	if m == null:
		return -1.0
	var n := m.get_string(1).replace(",", ".").to_float()
	if n <= 0.0:
		return -1.0
	return n / 0.3 if not m.get_string(2).is_empty() else n


## What the hint line says beyond the plain hint of the tool ("" = that one). short: for a small window.
func hint(short: bool = false) -> String:
	if not _walks.is_empty():
		return I18n.t("On the way  —  Click: walk somewhere else · Esc: stop")
	var n := Play.selected_tokens.size()
	if n == 0:
		return ""
	var who := str(Play.find_token(Play.selected_token).get("name", "")) if n == 1 else I18n.t("%d figures") % n
	if short:
		return I18n.t("%s  —  Click: walk there · stair / portal: change level · Esc: deselect") % who
	return I18n.t("%s  —  Click: walk there · stair / portal: change level · ⇧click: add / remove · Esc: deselect") % who

# ================================================================ drawing (GM only)

func _redraw() -> void:
	if gizmo != null and is_instance_valid(gizmo):
		gizmo.queue_redraw()


## Does the gizmo draw something right now? (tests)
func shows() -> bool:
	return not _walks.is_empty() or not _plan.is_empty()


## Enemies who came into sight a moment ago: marked for the GM.
func spotted() -> Array:
	return _spotted.keys().filter(func(id: String) -> bool: return int(_spotted[id]) > Time.get_ticks_msec() and not Play.find_token(id).is_empty())


func _draw(ci: MapDrawNode) -> void:
	if view == null or not Play.has_map() or tools.fit_running():
		return
	var px := view.get_px_size()
	for id: String in _walks:
		var w: Dictionary = _walks[id]
		if bool(w["settling"]):
			continue
		_line(ci, _ahead_of(w), Color(AppTheme.ACCENT, 0.9), px)
		_mark_unseen(ci, w["unseen"], px)
		_target(ci, w["end"], w["size"], AppTheme.ACCENT, px, 0.7)
	for id: String in spotted():
		var t := Play.find_token(id)
		_target(ci, Store.v2(t.get("pos")), Store.f(t.get("size", 1.0), 1.0) * 1.45, COL_FAR, px)
	if _plan.is_empty():
		return
	var lead := str(Play.selected_token)
	var size := Store.f(Play.find_token(lead).get("size", 1.0), 1.0)
	if not bool(_plan["ok"]):
		var at: Vector2 = _plan["target"]
		var k := _radius(size) * 0.36
		_target(ci, at, size, COL_NO, px)
		for d: Vector2 in [Vector2(1, 1), Vector2(1, -1)]:
			ci.draw_line(at - d * k, at + d * k, Color(0, 0, 0, 0.6), UI.s(5) * px, true)
			ci.draw_line(at - d * k, at + d * k, COL_NO, UI.s(2.5) * px, true)
	else:
		var far: PackedVector2Array = _cut["far"]
		var plans: Dictionary = _group.get("plans", {})
		for id: String in plans:
			if id != lead and bool(plans[id]["ok"]):
				_target(ci, plans[id]["end"], Store.f(Play.find_token(id).get("size", 1.0), 1.0), Color.WHITE, px, 0.6)
		_line(ci, _cut["near"], Color.WHITE, px)
		if not far.is_empty():
			_line(ci, far, COL_FAR, px, true)
			ci.draw_circle(far[0], UI.s(6) * px, Color(0, 0, 0, 0.6))
			ci.draw_circle(far[0], UI.s(4.5) * px, COL_FAR)
		_target(ci, _plan["end"], size, Color.WHITE if far.is_empty() else COL_FAR, px)
		_mark_unseen(ci, _unseen, px)
	var l := label()
	tools._text(ci, view.screen_to_map((l["rect"] as Rect2).get_center()), l["text"], l["color"])


## The text at the target of the preview: {text, color, rect: screen px of the view} ({} = no preview).
func label() -> Dictionary:
	if _plan.is_empty():
		return {}
	var px := view.get_px_size()
	var gap := _radius(Store.f(Play.find_token(Play.selected_token).get("size", 1.0), 1.0)) * 0.8 + UI.s(6) * px
	if not bool(_plan["ok"]):
		var no := reason_text(str(_plan["reason"]))
		return {"text": no, "color": COL_NO, "rect": _label_rect(_plan["target"], gap, no, [_plan["target"]], false)}
	var txt := CampaignUnits.text(str(Play.active_scene().get("campaign_id", "")), float(_plan["cells"]), str(_plan["text"]), "map")
	var col := Color.WHITE
	if not (_cut["far"] as PackedVector2Array).is_empty():
		col = COL_FAR
		txt += "  ·  " + I18n.t("speed %s") % MapGeo.format_distance(_speed_units, str(_plan["unit"]))
	if _unseen.size() == 1:
		txt += "  ·  " + I18n.t("hidden on the way: %s") % str(Play.find_token(str(_unseen[0])).get("name", ""))
	elif _unseen.size() > 1:
		txt += "  ·  " + I18n.t("%d hidden figures on the way") % _unseen.size()
	if Play.weather.is_hard_way(view, _plan["points"]):
		txt += "  ·  " + I18n.t("difficult ground")
	var ends: Array = [_plan["end"]]
	var plans: Dictionary = _group.get("plans", {})
	for id: String in plans:
		if bool(plans[id]["ok"]):
			ends.append(plans[id]["end"])
	var at: Vector2 = _plan["end"]
	var pl := passages.pill(_hover_stair) if not _hover_stair.is_empty() else {}
	if not pl.is_empty():       # the pill stands on the spot: the length goes under it
		at = view.screen_to_map((pl["rect"] as Rect2).get_center())
		ends.append(at)
		gap = maxf(gap, UI.s(PlayPassages.R + PlayPassages.HALO + 1.0) * px)
	return {"text": txt, "color": col, "rect": _label_rect(at, gap, txt, ends, not pl.is_empty())}


# Where a text goes (screen px): above the target `at` and every other target in its column (below = true: below them all); where that is taken by a
# pill, the hint line, the quick bar or the view's edge, the nearest free place around it. Map px, gap = from a target's
# middle to the text.
func _label_rect(at: Vector2, gap: float, text: String, ends: Array, below: bool) -> Rect2:
	var font := passages._font()
	var half := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(13)) * 0.5 + Vector2(UI.s(6), UI.s(3))
	var area := passages.free_area().grow(-UI.s(2))
	var g := gap / view.get_px_size()
	var spot := view.map_to_screen(at)
	var c := Vector2(clampf(spot.x, area.position.x + half.x, maxf(area.position.x + half.x, area.end.x - half.x)), spot.y)
	var top := spot.y
	var bottom := spot.y
	var taken := passages.blocks()
	for e: Vector2 in ends:
		var q := view.map_to_screen(e)
		if absf(q.x - c.x) < half.x + g:
			top = minf(top, q.y)
			bottom = maxf(bottom, q.y)
		taken.append(Rect2(q, Vector2.ZERO).grow(g - UI.s(5)))
	var tries: Array = []                    # [middle, cost]
	for k in 18:
		var more := k * float(UI.s(12))
		tries.append([Vector2(c.x, top - g - half.y - more), k * 2.0 + (3.0 if below else 0.0)])
		tries.append([Vector2(c.x, bottom + g + half.y + more), k * 2.0 + (0.0 if below else 3.0)])
	tries.append([Vector2(spot.x + g + half.x, spot.y), 5.0])
	tries.append([Vector2(spot.x - g - half.x, spot.y), 6.0])
	var best := INF
	for t: Array in tries:
		var box := Rect2((t[0] as Vector2) - half, half * 2.0)
		var cost := float(t[1]) + (0.0 if area.encloses(box) else 300.0)
		for r in taken:
			if r.intersects(box):
				cost += 100.0
		if cost < best:
			best = cost
			c = t[0]
	return Rect2(c - half, half * 2.0)


func _radius(size: float) -> float:
	return view.get_cell_px() * size * 0.5


func _line(ci: MapDrawNode, pts: PackedVector2Array, col: Color, px: float, dashed: bool = false) -> void:
	if pts.size() < 2:
		return
	ci.draw_polyline(pts, Color(0, 0, 0, 0.55), UI.s(5) * px, true)
	if not dashed:
		ci.draw_polyline(pts, col, UI.s(2.5) * px, true)
		return
	for i in range(1, pts.size()):
		ci.draw_dashed_line(pts[i - 1], pts[i], col, UI.s(2.5) * px, UI.s(8) * px)


# unseen figures the way leads past: a dashed ring, for the GM only
func _mark_unseen(ci: MapDrawNode, ids: Array, px: float) -> void:
	for id: String in ids:
		var t := Play.find_token(id)
		if t.is_empty():
			continue
		var ring := MapGeo.ground_circle(Store.v2(t.get("pos")), _radius(Store.f(t.get("size", 1.0), 1.0)) * 1.12, view.get_grid(), 32)
		for i in range(0, ring.size(), 2):
			var b := ring[(i + 1) % ring.size()]
			ci.draw_line(ring[i], b, Color(0, 0, 0, 0.6), UI.s(5) * px, true)
			ci.draw_line(ring[i], b, COL_FAR, UI.s(2.5) * px, true)


func _ring(at: Vector2, size: float) -> PackedVector2Array:
	return MapGeo.ground_circle(at, _radius(size) * 0.8, view.get_grid(), 40)


# the place somebody ends on: the cell diamonds on iso maps, else a ring
func _target(ci: MapDrawNode, at: Vector2, size: float, col: Color, px: float, alpha: float = 1.0) -> void:
	var ring := _ring(at, size)
	ci.draw_colored_polygon(ring, Color(col, 0.16 * alpha))
	ring.append(ring[0])
	ci.draw_polyline(ring, Color(0, 0, 0, 0.55 * alpha), UI.s(4) * px, true)
	ci.draw_polyline(ring, Color(col, alpha), UI.s(2) * px, true)
