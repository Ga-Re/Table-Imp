class_name MapWallGizmos
extends Node2D
## Performance package 4: the GM's wall gizmo layer of a MapView (walls, the sound blockers of placed composites, door
## badges), kept between frames PER WALL. Before, all of it was one canvas item: one moved wall point or one door that
## opened drew every wall of the map again (300 walls: two smoothed lines and ten squares each, about 9 ms in every
## frame of a wall drag).
##
## One MapDrawNode per wall of the document in list order (so walls cover each other as before), then one for the
## sound blockers, then one for the door badges on top. Only what changed is drawn again:
##     refresh(ids)         these walls (and the badges when a door is among them)
##     refresh_blockers()   the sound blockers
##     refresh_all()        everything: another zoom step of the gizmos, a gizmo switch, a rebuild, walls added or removed
## A companion of MapView: it reads the view's gizmo switches, scale and wall list directly.

var view: MapView
## Counters (tests, profiling): how often a wall, the blockers and the badges were drawn.
var walls_drawn := 0
var blockers_drawn := 0
var badges_drawn := 0

var _walls: Array = []               # the document's wall dictionaries the nodes draw, in list order
var _nodes: Array[MapDrawNode] = []
var _by_id: Dictionary = {}          # wall id -> Array[int] (an id may be double in a broken document)
var _blockers: MapDrawNode
var _badges: MapDrawNode


func _init(p_view: MapView) -> void:
	view = p_view
	_blockers = _node(_draw_blockers)
	_badges = _node(_draw_badges)


func _node(fn: Callable) -> MapDrawNode:
	var n := MapDrawNode.new()
	n.material = MapView.unshaded_material()
	n.draw_fn = fn
	add_child(n)
	return n


## Number of wall nodes (tests).
func wall_count() -> int:
	return _nodes.size()


# The node list follows the document's wall list. -> true when the number of walls changed (then everything is drawn).
func _sync() -> bool:
	_walls = view._arr("walls")
	var resized := _walls.size() != _nodes.size()
	while _nodes.size() > _walls.size():
		var n: MapDrawNode = _nodes.pop_back()
		remove_child(n)
		n.queue_free()
	while _nodes.size() < _walls.size():
		var i := _nodes.size()
		var n := _node(_draw_wall.bind(i))
		move_child(n, i)             # below the blockers and the badges
		_nodes.append(n)
	_by_id = {}
	for i in _walls.size():
		var id := str((_walls[i] as Dictionary).get("id", ""))
		if not _by_id.has(id):
			_by_id[id] = []
		(_by_id[id] as Array).append(i)
	return resized


func refresh_all() -> void:
	_sync()
	for n in _nodes:
		n.queue_redraw()
	_blockers.queue_redraw()
	_badges.queue_redraw()


## These walls changed (points, look, door state); the others keep what they drew.
func refresh(ids: Array) -> void:
	if _sync():
		refresh_all()
		return
	var door := false
	for id: Variant in ids:
		for i: int in _by_id.get(str(id), []):
			_nodes[i].queue_redraw()
			door = door or MapWalls.is_door(_walls[i])
	if door:
		_badges.queue_redraw()


func refresh_blockers() -> void:
	_blockers.queue_redraw()


func _draw_wall(ci: MapDrawNode, i: int) -> void:
	walls_drawn += 1
	if i >= _walls.size() or not view.gizmos["walls"]:
		return
	var w: Dictionary = _walls[i]
	var pts := Store.points(w.get("points", []))
	if pts.size() < 2:
		return
	var k := view._gizmo_scale * UI.s(1)
	var is_door := MapWalls.is_door(w)
	var col := view._wall_color(w)
	if is_door and int(w.get("door_state", 0)) == Model.DOOR_OPEN:
		col.a = 0.35
	var line := pts.duplicate()
	if bool(w.get("closed", false)) and pts.size() > 2:
		line.append(pts[0])
	ci.draw_polyline(line, Color(0, 0, 0, 0.55 * col.a), (4.5 if is_door else 3.5) * k, true)
	ci.draw_polyline(line, col, (3.0 if is_door else 2.0) * k, true)
	var dir := int(w.get("dir", Model.DIR_BOTH))
	if dir != Model.DIR_BOTH:
		for j in line.size() - 1:
			var d := (line[j + 1] - line[j]).normalized()
			var nrm := Vector2(d.y, -d.x) * (1.0 if dir == Model.DIR_LEFT else -1.0)
			var mid := (line[j] + line[j + 1]) * 0.5
			ci.draw_line(mid, mid + nrm * 9.0 * k, col, 2.0 * k, true)
	if view._gizmo_scale < 6.0:      # the points of a wall, unless zoomed far out
		var h := 2.6 * k
		for p in pts:
			ci.draw_rect(Rect2(p - Vector2(h, h), Vector2(h, h) * 2.0), col)


# Sound blockers of placed composites (GM only; the asset editor draws its own).
func _draw_blockers(ci: MapDrawNode) -> void:
	blockers_drawn += 1
	if not (view.gizmos["sounds"] and view.gizmos["walls"]):
		return
	var k := view._gizmo_scale * UI.s(1)
	var col := Color("#d59cff")
	for e: Dictionary in view._obj_sound.values():
		for w: Dictionary in e["walls"]:
			var line := Store.points(w["points"])
			if bool(w["closed"]):
				line.append(line[0])
			for i in line.size() - 1:
				ci.draw_dashed_line(line[i], line[i + 1], col, 2.0 * k, 7.0 * k, true, true)


func _draw_badges(ci: MapDrawNode) -> void:
	badges_drawn += 1
	if not view.gizmos["doors"]:
		return
	for w: Dictionary in _walls:
		if not MapWalls.is_door(w) or Store.points(w.get("points", [])).size() < 2:
			continue
		var st := int(w.get("door_state", 0))
		var col := Color("#e5484d") if st == Model.DOOR_LOCKED else (Color("#46a758") if st == Model.DOOR_OPEN else Color("#f5a524"))
		var icon_name := "lock" if st == Model.DOOR_LOCKED else ("door-open" if st == Model.DOOR_OPEN else "door-closed")
		view._draw_badge(ci, view._door_center(w), col, icon_name, 10.0, int(w.get("door", 0)) == Model.DOOR_SECRET)
