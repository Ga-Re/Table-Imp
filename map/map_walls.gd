class_name MapWalls
extends RefCounted
## Performance package 4: the blocking segments of a map's walls, kept PER WALL, so that one changed wall point does not
## work every wall of the map out again in all four channels (300 walls: about 9 ms, at every step of a wall drag).
##
##     var walls := MapWalls.new()
##     walls.rebuild(list, cell_px)                 # everything (the reference: full())
##     var res := walls.patch(list, changed_ids)    # {} = not a simple change -> rebuild(); else see patch()
##     walls.segs["sight"]                          # walls that are no doors, in list order
##     walls.doors                                  # the door walls in list order (their segments depend on their state:
##                                                  # MapView joins them behind segs, see MapView._joined)
##
## RULES
##   * Same lists as MapGeo.wall_segments() over all walls at once, in the same order: the segments of a wall depend on
##     that wall alone, so joining the kept lists of every wall in list order IS the full list.
##   * A joined list is a NEW array after every change. Lists that were handed out (to the sight jobs on worker threads,
##     to MapVision) are never changed, and neither is a segment dictionary.
##   * patch() does not trust the ids it is told alone: with `verify` every wall is compared with the copy taken when
##     its segments were made, so a wall somebody changed without telling is found as well — as the full rebuild found
##     it before. What is not a simple change (a wall added, removed or moved in the list, a wall that became a door or
##     stopped being one) answers {}: the caller rebuilds everything.

const CHANNELS: Array[String] = ["sight", "light", "sound", "move"]

## Compare every wall with its copy at each patch (see RULES). false: only the ids that were named are looked at.
static var verify := true

var cell := 100.0
var segs := {"sight": [] as Array[Dictionary], "light": [] as Array[Dictionary], "sound": [] as Array[Dictionary], "move": [] as Array[Dictionary]}
var doors: Array = []
## Counters (tests): full rebuilds, patches, walls worked out again by patches.
var rebuilds := 0
var patches := 0
var patched_walls := 0

# per wall in list order: {id, wall (the document's dictionary), copy (deep, as it was), door: bool, segs: {channel: Array[Dictionary]}}
var _list: Array[Dictionary] = []
# rebuild() works the lists out in one go, as before the package (per wall it cost half as much again: a full rebuild
# must not pay for patches that may never come). The pieces of each wall are cut out of those lists when the first
# patch needs them (_cut): in a list the segments of one wall stand together, in wall order.
var _is_cut := true
var _own_ids := true     # every wall that is no door has an id of its own (else the runs cannot be told apart)


static func is_door(w: Dictionary) -> bool:
	return int(w.get("door", 0)) != Model.DOOR_NONE


## The reference: the lists of the walls that are no doors, worked out in one go as before the package.
static func full(walls: Array, cell_px: float) -> Dictionary:
	var rest: Array = []
	for w: Variant in walls:
		if w is Dictionary and not is_door(w):
			rest.append(w)
	var out := {}
	for ch in CHANNELS:
		out[ch] = MapGeo.wall_segments(rest, ch, cell_px)
	return out


## Everything anew. walls: the document's walls followed by the derived ones (dictionaries, by reference).
func rebuild(walls: Array, cell_px: float) -> void:
	cell = cell_px
	rebuilds += 1
	_list = []
	doors = []
	var rest: Array = []
	var ids := {}
	_own_ids = true
	for w: Variant in walls:
		if not (w is Dictionary):
			continue
		var id := str((w as Dictionary).get("id", ""))
		var door := is_door(w)
		_list.append({"id": id, "wall": w, "copy": (w as Dictionary).duplicate(true), "door": door, "segs": {}})
		if door:
			doors.append(w)
		else:
			rest.append(w)
			if ids.has(id):
				_own_ids = false
			ids[id] = true
	for ch in CHANNELS:
		segs[ch] = MapGeo.wall_segments(rest, ch, cell)
	_is_cut = false


# The pieces of every wall, from the lists of the last rebuild() (see _is_cut). Where the runs cannot be told apart
# (two walls with one id) each wall is worked out alone — from its COPY: the state the lists were made from.
func _cut() -> void:
	if _is_cut:
		return
	_is_cut = true
	var ok := _own_ids
	if ok:
		for ch in CHANNELS:
			var list: Array[Dictionary] = segs[ch]
			var n := list.size()
			var k := 0
			for e in _list:
				if e["door"]:
					continue
				var start := k
				var id: String = e["id"]
				while k < n and list[k]["wall"] == id:
					k += 1
				e["segs"][ch] = list.slice(start, k)
			if k != n:
				ok = false
				break
	if not ok:
		for e in _list:
			if not e["door"]:
				e["segs"] = _segs_of(e["copy"])


func _segs_of(w: Dictionary) -> Dictionary:
	var out := {}
	for ch in CHANNELS:
		out[ch] = MapGeo.wall_segments([w], ch, cell)
	return out


func _join(ch: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _list:
		if not e["door"]:
			out.append_array(e["segs"][ch])
	return out


## These walls are known as they are now (a door whose state MapView changed and worked in itself).
func accept(ids: Array) -> void:
	for e in _list:
		if ids.has(e["id"]):
			e["copy"] = (e["wall"] as Dictionary).duplicate(true)


static func _grow(box: Array, w: Dictionary) -> void:
	for p: Vector2 in Store.points(w.get("points", [])):
		box[0] = Rect2(p, Vector2.ZERO) if not box[1] else (box[0] as Rect2).expand(p)
		box[1] = true


## Some walls changed in place (points, senses, direction, threshold, closed, a door's state): work only those out
## again. walls: the same list as for rebuild(), as it is now; ids: the wall ids that were reported.
## -> {} when the change is not a simple one (see RULES), otherwise
##    {ids: the walls that changed (Array[String]), area: Rect2 around their old and new points, has_area: bool,
##     channels: {channel: true} whose list is a new one, doors: bool (a door among them)}.
func patch(walls: Array, ids: Array) -> Dictionary:
	if walls.size() != _list.size():
		return {}
	var named := {}
	for id: Variant in ids:
		named[str(id)] = true
	var changed: Array[int] = []
	for i in walls.size():
		var w: Variant = walls[i]
		var e := _list[i]
		if not (w is Dictionary) or str((w as Dictionary).get("id", "")) != e["id"]:
			return {}                     # another wall stands here: the list itself changed
		if named.has(e["id"]) or not is_same(w, e["wall"]) or (verify and w != e["copy"]):
			if is_door(w) != bool(e["door"]):
				return {}
			changed.append(i)
	patches += 1
	if not changed.is_empty():
		_cut()
	var out := {"ids": [] as Array[String], "area": Rect2(), "has_area": false, "channels": {}, "doors": false}
	var box := [Rect2(), false]
	for i in changed:
		var e := _list[i]
		var w: Dictionary = walls[i]
		if w == e["copy"] and is_same(w, e["wall"]):
			continue                      # named, but the same as before
		(out["ids"] as Array[String]).append(str(e["id"]))
		_grow(box, e["copy"])
		_grow(box, w)
		if e["door"]:
			out["doors"] = true
		else:
			var fresh := _segs_of(w)
			for ch in CHANNELS:
				if fresh[ch] != e["segs"][ch]:
					out["channels"][ch] = true
			e["segs"] = fresh
			patched_walls += 1
		e["wall"] = w
		e["copy"] = w.duplicate(true)
	if out["doors"]:
		doors = []
		for e in _list:
			if e["door"]:
				doors.append(e["wall"])
	for ch: String in out["channels"]:
		segs[ch] = _join(ch)
	out["area"] = box[0]
	out["has_area"] = box[1]
	return out
