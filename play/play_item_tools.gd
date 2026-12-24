class_name PlayItemTools
extends RefCounted
## wave 9 (KEY layersplay): select / move / rotate / resize the scene items (Play.items) on the Play map with the
## select tool. PlayTools delegates to it: press on an item selects it (release without moving = its action menu),
## dragging moves it (snapped to the grid, ⌘ / Ctrl = free), the round handle above the selection rotates it
## (15° steps, ⇧ = free). Nodes move visually while dragging (attached children follow); the document changes once on
## release (one undo step), so nothing heavy runs per mouse event.
##
## wave 10 (KEY interact, D4): the full handle set like the map editor — four corner handles scale PROPORTIONALLY
## around the centre (half-cell steps, ⇧ = free); dragging a corner past the centre line FLIPS the picture (left /
## right = horizontal, up / down = vertical). A multi-selection (outliner, ⇧click) gets one frame around all of it:
## move, rotate, scale and flip act on every unlocked item together (one undo step). The selected TOKEN gets corner
## handles too (size in cells, half-cell steps; past the centre = flip). Locked items / layers get no handles.
##
## wave 10 (KEY linking): ⌥drag DUPLICATES (D11: the copies are dragged, the originals stay; one undo step), a moved
## item's SQUAD moves along (D14: pictures and tokens, walls checked for tokens when enabled; no double moves of
## attached children), and the drop follows the shared link rule (D15, MapLinkDrop) with live feedback (link_plan).

const ROTATE_STEP := 15.0

## The size handles of the selected token are drawn (off in the walk tool: a click means a figure or the ground there).
var show_token_handles := true
var view: MapView
## "" | "press" | "move" | "rotate" | "scale" | "token_scale"
var mode := ""
var item_id := ""
var moved := false

var _press_map := Vector2.ZERO
var _grab := Vector2.ZERO
var _start_pos := Vector2.ZERO
var _start_rot := 0.0
var _start_scale := 1.0
var _cur_pos := Vector2.ZERO
var _cur_rot := 0.0
var _cur_scale := 1.0
## interact: the gesture's frame + every item it changes
var _pivot := Vector2.ZERO
var _frame_rot := 0.0            # radians: the frame's own rotation (single item: the item's, several: 0)
var _corner := Vector2.ZERO      # grabbed corner in frame-local coordinates (relative to the pivot)
var _a0 := 0.0                   # rotate: start angle of the pointer around the pivot
var _starts: Dictionary = {}     # id -> {pos, rot, scale, flip_h, flip_v}
var _poses: Dictionary = {}      # id -> live pose (committed on release)
var _flip := Vector2i.ONE        # live flip of the gesture (-1 = mirrored on that frame axis)
var _token := ""                 # token_scale: the token
var _tok_start: Dictionary = {}
var _tok_size := 1.0
## linking: ⌥drag duplicates on the first move; squad tokens dragged along {id: start pos}; the live link plan (D15)
var dup_on_drag := false
var _dup_batch := false
var _tok_follow: Dictionary = {}
var link_plan: Dictionary = {}
## performance package 4: the possible parents of the pressed item, collected once per move (MapLinkDrop.parents_for):
## the live feedback asked the whole map at every pointer step. The drop searches anew (PlayItems.after_item_drop).
var _among: Dictionary = {}
## wave 12 (multiselect): the press was a ⇧click (it adds to the selection) — its release opens no menu
var _no_menu := false


func _init(p_view: MapView) -> void:
	view = p_view


func _items() -> PlayItems:
	return Play.items


func _node(id: String) -> MapObject:
	return view.get_item_node("runtime", id) as MapObject


## The one selected scene item ("" for none / several).
func single() -> String:
	var sel := _items().selected
	return sel[0] if sel.size() == 1 else ""


## Selected scene items the handles may change (unlocked, on an unlocked layer, drawn). wave 12 (multiselect): none
## while tokens are selected too — a mixed selection gets rings only (handles belong to pictures without tokens).
func editable() -> Array[String]:
	var out: Array[String] = []
	if not Play.selected_tokens.is_empty():
		return out
	for id in _items().selected:
		if not _items().is_item_locked("runtime", id) and _node(id) != null:
			out.append(id)
	return out


## Handle positions of the selection: {rotate, scale (bottom-right corner), corners, top, center, rot} in map space
## ({} when nothing editable is selected). id: one item (tests), "" = the current selection.
func handles(id: String = "") -> Dictionary:
	var ids: Array[String] = []
	if not id.is_empty():
		if _node(id) != null:
			ids.append(id)
	else:
		ids = editable()
	if ids.is_empty():
		return {}
	var c: PackedVector2Array
	var rot := 0.0
	if ids.size() == 1:
		var n := _node(ids[0])
		c = n.get_corners()
		rot = n.rotation
		# a mirrored node lists its corners mirrored: bring them back into clockwise order from the top-left
		var lb := n.get_local_bounds()
		var xf := Transform2D(rot, n.position)
		var s := absf(n.scale.x)
		c = PackedVector2Array([xf * (lb.position * s), xf * (Vector2(lb.end.x, lb.position.y) * s), xf * (lb.end * s), xf * (Vector2(lb.position.x, lb.end.y) * s)])
	else:
		var r := Rect2()
		var first := true
		for i in ids:
			var b := _node(i).get_bounds()
			r = b if first else r.merge(b)
			first = false
		r = r.grow(UI.s(4) * view.get_px_size())
		c = PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	var center := (c[0] + c[2]) * 0.5
	var top := (c[0] + c[1]) * 0.5
	var up := (top - center).normalized()
	if up.length() < 0.5:
		up = Vector2.UP
	var px := view.get_px_size()
	return {"rotate": top + up * UI.s(18) * px, "scale": c[2], "corners": c, "top": top, "center": center, "rot": rot, "ids": ids}


## Corner handles of the selected token (square around its disc) or {} — wave 12: only when it is the ONE selected thing.
func token_handles() -> Dictionary:
	var tid := Play.selected_token
	if tid.is_empty() or Play.selection_size() != 1 or _items().is_item_locked("token", tid):
		return {}
	var tn := view.get_token_node(tid)
	if tn == null:
		return {}
	var r := tn.get_radius_px()
	var p := tn.position
	return {"corners": PackedVector2Array([p + Vector2(-r, -r), p + Vector2(r, -r), p + Vector2(r, r), p + Vector2(-r, r)]), "center": p, "id": tid}


## "rotate" | "scale" | "token_scale" | "" under the pointer.
func handle_at(pos: Vector2) -> String:
	var r := UI.s(9) * view.get_px_size()
	var h := handles()
	if not h.is_empty():
		if (h["rotate"] as Vector2).distance_to(pos) <= r:
			return "rotate"
		for c: Vector2 in h["corners"]:
			if c.distance_to(pos) <= r:
				return "scale"
	var th := token_handles()
	if not th.is_empty():
		for c2: Vector2 in th["corners"]:
			if c2.distance_to(pos) <= r:
				return "token_scale"
	return ""


## Press on a handle of the selection. Returns true when it started a rotate / resize drag.
func press_handle(pos: Vector2) -> bool:
	var k := handle_at(pos)
	if k.is_empty():
		return false
	moved = false
	_press_map = pos
	_flip = Vector2i.ONE
	if k == "token_scale":
		var th := token_handles()
		_token = str(th["id"])
		var t := Play.find_token(_token)
		_tok_start = {"size": Store.f(t.get("size", 1.0), 1.0), "flip_h": bool(t.get("flip_h", false)), "flip_v": bool(t.get("flip_v", false))}
		_tok_size = float(_tok_start["size"])
		_pivot = th["center"]
		_frame_rot = 0.0
		_corner = _nearest(th["corners"], pos) - _pivot
		mode = k
		return true
	var h := handles()
	_capture(h["ids"])
	_pivot = h["center"]
	_frame_rot = float(h["rot"])
	_corner = (_nearest(h["corners"], pos) - _pivot).rotated(-_frame_rot)
	_a0 = (pos - _pivot).angle()
	item_id = str((h["ids"] as Array)[0])
	_start_pos = Store.v2(_items().find(item_id).get("pos"))
	_start_rot = Store.f(_items().find(item_id).get("rotation", 0.0))
	_start_scale = Store.f(_items().find(item_id).get("scale", 1.0), 1.0)
	_cur_rot = _start_rot
	_cur_scale = _start_scale
	mode = k
	return true


static func _nearest(pts: PackedVector2Array, p: Vector2) -> Vector2:
	var best := pts[0]
	for q in pts:
		if q.distance_to(p) < best.distance_to(p):
			best = q
	return best


func _capture(ids: Array) -> void:
	_starts.clear()
	_poses.clear()
	for id: Variant in ids:
		var d := _items().find(str(id))
		if d.is_empty():
			continue
		_starts[str(id)] = {"pos": Store.v2(d.get("pos")), "rot": Store.f(d.get("rotation", 0.0)), "scale": Store.f(d.get("scale", 1.0), 1.0),
			"flip_h": bool(d.get("flip_h", false)), "flip_v": bool(d.get("flip_v", false))}


## Press on a scene item (picked by PlayItems.pick): select it (⇧ adds / removes; pressing an item that is already part of
## a multi-selection keeps it, so the drag moves all of them); a drag will move it.
func press_item(id: String, pos: Vector2, additive: bool = false, duplicate: bool = false) -> void:
	dup_on_drag = duplicate
	link_plan = {}
	_no_menu = additive   # wave 12 (multiselect, N8 fix): a ⇧click never opens the single-item menu
	if additive:
		if _items().is_selected(id):
			_items().deselect([id])   # multiselect-fix: the other pictures AND the selected tokens stay
			mode = ""
			return
		_items().select([id], true)
	elif not _items().is_selected(id):
		_items().select([id])
	_begin(id, pos)
	mode = "press"


func _begin(id: String, pos: Vector2) -> void:
	var d := _items().find(id)
	item_id = id
	moved = false
	_press_map = pos
	_start_pos = Store.v2(d.get("pos"))
	_start_rot = Store.f(d.get("rotation", 0.0))
	_start_scale = Store.f(d.get("scale", 1.0), 1.0)
	_grab = pos - _start_pos
	_cur_pos = _start_pos
	_cur_rot = _start_rot
	_cur_scale = _start_scale


func is_active() -> bool:
	return not mode.is_empty()


## A drag that must not be interrupted (live reload waits).
func is_busy() -> bool:
	return mode in ["move", "rotate", "scale", "token_scale"]


func _size_cells(d: Dictionary) -> float:
	var n := _node(str(d.get("id", "")))
	if n == null:
		return 1.0
	var s := n.get_local_bounds().size * absf(Store.f(d.get("scale", 1.0), 1.0))
	return maxf(1.0, roundf(maxf(s.x, s.y) / maxf(1.0, view.get_cell_px())))


## free_snap: ⌘ / Ctrl while moving; fine: ⇧ while rotating / resizing.
func motion(pos: Vector2, free_snap: bool, fine: bool) -> void:
	match mode:
		"press", "move":
			_motion_move(pos, free_snap)
		"rotate":
			moved = true
			var deg := rad_to_deg(angle_difference(_a0, (pos - _pivot).angle()))
			if not fine:
				deg = snappedf(deg, ROTATE_STEP)
			_cur_rot = fposmod(_start_rot + deg, 360.0)
			_apply_rotation(deg)
		"scale":
			moved = true
			_apply_scale(pos, fine)
		"token_scale":
			moved = true
			_apply_token_scale(pos, fine)


func _motion_move(pos: Vector2, free_snap: bool) -> void:
	var d := _items().find(item_id)
	var n := _node(item_id)
	if d.is_empty() or n == null:
		return
	if mode == "press":
		if pos.distance_to(_press_map) < UI.s(4) * view.get_px_size():
			return
		if _items().is_item_locked("runtime", item_id):
			return   # D9: a locked item does not move and the map does not pan either
		mode = "move"
		if dup_on_drag:
			_start_duplicate()
			d = _items().find(item_id)
			n = _node(item_id)
			if d.is_empty() or n == null:
				mode = ""
				return
		_capture(_movers())
		_among = MapLinkDrop.parents_for(view, "runtime", d)
	moved = true
	var p := pos - _grab
	if not free_snap and not (str(d.get("frame", "")) in ["attachment", "note"]):
		p = view.snap_center(p, _size_cells(d))
	_cur_pos = p
	var delta := p - _start_pos
	_poses.clear()
	for id: String in _starts:
		var np: Vector2 = (_starts[id] as Dictionary)["pos"] + delta
		_poses[id] = {"pos": np}
		var cn := _node(id)
		if cn != null:
			cn.position = np
		_drag_children_of(id, np, float((_starts[id] as Dictionary)["rot"]))
	for tid: String in _tok_follow:   # linking (D14): squad tokens follow visually
		var tn := view.get_token_node(tid)
		if tn != null:
			var tp: Vector2 = _tok_follow[tid] + delta
			tn.position = tp
			_drag_children_of(tid, tp, Store.f(tn.data.get("rotation", 0.0)))
	var ex := {}
	for k: String in _starts:
		ex[k] = true
	for k2: String in _tok_follow:
		ex[k2] = true
	link_plan = MapLinkDrop.plan(view, "runtime", d, p, ex, _among)   # linking (D15): live feedback


## Items a move drags along: the pressed one plus the other unlocked selected items (no child of a moved parent: it
## follows its parent anyway). linking (D14): + the unlocked members of their squads (tokens go to _tok_follow).
## wave 12 (multiselect): + the selected TOKENS of a mixed selection (they follow like squad tokens, walls checked).
func _movers() -> Array:
	var ents: Array = [{"kind": "runtime", "id": item_id}]
	if Play.in_multi_selection("runtime", item_id):
		for e: Dictionary in Play.selection_entries():
			if str(e["id"]) != item_id:
				ents.append(e)
	var all := _items().group_movers(ents)
	var out: Array = []
	_tok_follow.clear()
	for e: Dictionary in all:
		if str(e["kind"]) == "runtime":
			out.append(str(e["id"]))
		else:
			_tok_follow[str(e["id"])] = Store.v2(Play.find_token(str(e["id"])).get("pos"))
	return out


## D11: ⌥drag — the movers are duplicated in place (one undo step with the move), the copies are dragged.
## wave 12 (multiselect): a mixed selection duplicates its tokens too; the copies become the selection.
func _start_duplicate() -> void:
	var ents: Array = [{"kind": "runtime", "id": item_id}]
	if Play.in_multi_selection("runtime", item_id):
		for e: Dictionary in Play.selection_entries():
			if str(e["id"]) != item_id and not _items().is_item_locked(str(e["kind"]), str(e["id"])):
				ents.append(e)
	_items().begin_batch()
	_dup_batch = true
	var made := _items().duplicate_entries(ents, Vector2.ZERO)
	if made.is_empty():
		return
	var nid := str(_items().last_copy_map.get(item_id, ""))
	if nid.is_empty() or _items().find(nid).is_empty():
		for m: Dictionary in made:
			if str(m["kind"]) == "runtime":
				nid = str(m["id"])
				break
	if not nid.is_empty():
		item_id = nid


func _apply_rotation(deg: float) -> void:
	var rad := deg_to_rad(deg)
	_poses.clear()
	for id: String in _starts:
		var st: Dictionary = _starts[id]
		var np: Vector2 = _pivot + ((st["pos"] as Vector2) - _pivot).rotated(rad)
		var nr := fposmod(float(st["rot"]) + deg, 360.0)
		_poses[id] = {"pos": np, "rotation": nr}
		var n := _node(id)
		if n != null:
			n.position = np
			n.rotation = deg_to_rad(nr)
		_drag_children_of(id, np, nr)


## Uniform scale factor and flip of the pointer against the grabbed corner, in the frame's own axes.
func _scale_of(pos: Vector2) -> Dictionary:
	var l := (pos - _pivot).rotated(-_frame_rot)
	var c := _corner
	var den := c.x * c.x + c.y * c.y
	var f := (absf(l.x) * absf(c.x) + absf(l.y) * absf(c.y)) / maxf(0.0001, den)
	var fx := -1 if (l.x * c.x < 0.0 and absf(c.x) > 0.001) else 1
	var fy := -1 if (l.y * c.y < 0.0 and absf(c.y) > 0.001) else 1
	return {"f": maxf(0.02, f), "flip": Vector2i(fx, fy)}


func _apply_scale(pos: Vector2, fine: bool) -> void:
	var sf := _scale_of(pos)
	var f := float(sf["f"])
	_flip = sf["flip"]
	var cell := maxf(1.0, view.get_cell_px())
	if not fine and _starts.size() == 1:
		var n0 := _node(item_id)
		var side := maxf(n0.get_local_bounds().size.x, n0.get_local_bounds().size.y) * _start_scale / cell
		if side > 0.01:
			f = maxf(0.5, snappedf(side * f, 0.5)) / side
	_poses.clear()
	for id: String in _starts:
		var st: Dictionary = _starts[id]
		var s := clampf(float(st["scale"]) * f, 0.05, 40.0)
		var p := pose_after_scale(st, _pivot, f, _flip, _starts.size() == 1, _frame_rot)
		p["scale"] = s
		_poses[id] = p
		if id == item_id:
			_cur_scale = s
		var n := _node(id)
		if n != null:
			n.position = p["pos"]
			n.rotation = deg_to_rad(float(p["rotation"]))
			n.scale = Vector2(-s if bool(p["flip_h"]) else s, -s if bool(p["flip_v"]) else s)
		_drag_children_of(id, p["pos"], float(p["rotation"]), {"scale": s, "fh": bool(p["flip_h"]), "fv": bool(p["flip_v"])})


## Pose of one item after a uniform scale by f around the pivot with flip (-1 per frame axis): single = the item's own
## frame (it flips in place), several = the frame is axis-aligned and the items are mirrored around the pivot (a
## mirrored item's rotation turns to −rotation; mirrored on both axes = a half turn). Static for tests.
static func pose_after_scale(st: Dictionary, pivot: Vector2, f: float, flip: Vector2i, single_item: bool, frame_rot: float = 0.0) -> Dictionary:
	var fh := bool(st.get("flip_h", false))
	var fv := bool(st.get("flip_v", false))
	var rot := float(st.get("rot", 0.0))
	var pos: Vector2 = st["pos"]
	if single_item:
		return {"pos": pivot + (pos - pivot) * f, "rotation": rot, "flip_h": fh != (flip.x < 0), "flip_v": fv != (flip.y < 0)}
	var l := (pos - pivot).rotated(-frame_rot) * f * Vector2(flip)
	var np := pivot + l.rotated(frame_rot)
	if flip.x < 0 and flip.y < 0:
		rot += 180.0
	elif flip.x < 0:
		rot = -rot
		fh = not fh
	elif flip.y < 0:
		rot = -rot
		fv = not fv
	return {"pos": np, "rotation": fposmod(rot, 360.0), "flip_h": fh, "flip_v": fv}


func _apply_token_scale(pos: Vector2, fine: bool) -> void:
	var tn := view.get_token_node(_token)
	if tn == null:
		return
	var sf := _scale_of(pos)
	_flip = sf["flip"]
	var start := float(_tok_start["size"])
	var sz := start * float(sf["f"])
	sz = clampf(snappedf(sz, 0.05) if fine else maxf(0.5, snappedf(sz, 0.5)), 0.25, 12.0)
	_tok_size = sz
	tn.show_pose(sz / maxf(0.01, start), _flip)   # interact-fix: only the art mirrors, the name stays readable


## Children of a dragged item follow visually (tokens and scene items attached to it).
## squaddrag-fix: from the parent's FULL pose (scale / flip from its document, `live` overrides them while a scale
## gesture runs) like MapView._drag_children and the commit — a partial pose (pos + rot) placed the children of a
## scaled / flipped parent off during the drag, and they jumped on the drop.
func _drag_children_of(id: String, pos: Vector2, rot: float, live: Dictionary = {}) -> void:
	var pool: Array = Play.tokens().duplicate()
	pool.append_array(_items().items_here())
	if not MapAttach.has_children(pool, id):
		return
	var pd: Dictionary = MapAttach.index(pool).get(id, {})
	var pp := MapAttach.pose(pd) if not pd.is_empty() else {}
	pp.merge(live, true)
	pp["pos"] = pos
	pp["rot"] = rot
	var poses := MapAttach.follow_poses(pool, id, pp)
	for cid: String in poses:
		var cn: Node2D = view.get_item_node("runtime", cid)
		var tok := false
		if cn == null:
			cn = view.get_token_node(cid)
			tok = cn != null
		if cn != null:
			cn.position = (poses[cid] as Dictionary)["pos"]
			var r := float((poses[cid] as Dictionary).get("rot", 0.0))
			if tok:
				(cn as MapToken).show_rotation(r)
			else:
				cn.rotation = deg_to_rad(r)


## Release. Returns true when the press was a click (no drag) — the caller opens the item's action menu.
func release(_pos: Vector2) -> bool:
	var m := mode
	var id := item_id
	mode = ""
	item_id = ""
	match m:
		"press":
			var menu := not _no_menu
			_no_menu = false
			dup_on_drag = false
			return menu
		"move":
			if _cur_pos.distance_to(_start_pos) > 0.5 or _dup_batch:
				var delta := _cur_pos - _start_pos
				var toks: Array = []
				for tid: String in _tok_follow:
					toks.append({"kind": "token", "id": tid})
				_items().begin_batch()   # linking-fix: move + squad + link / unlink = ONE undo step
				if toks.is_empty():
					_items().set_poses(_poses)
				else:
					# squaddrag-fix: the squad tokens already stand at their drop positions (no snap-back + second slide)
					_items().move_followers(toks, delta, _poses, "", false)
				_reset_followers()   # a token a wall blocked goes back to its place
				_items().after_item_drop(id)   # linking (D15): the dragged item links / unlinks
				_items().end_batch(true)
			else:
				_reset_followers()
				_reset_all()
		"rotate", "scale":
			if moved and not _poses.is_empty():
				_items().set_poses(_poses)
			else:
				_reset_all()
		"token_scale":
			var tid := _token
			var tn := view.get_token_node(tid)
			if tn != null:
				tn.show_pose(1.0)
			var ch := {}
			if not is_equal_approx(_tok_size, float(_tok_start.get("size", 1.0))):
				ch["size"] = _tok_size
			if _flip.x < 0:
				ch["flip_h"] = not bool(_tok_start.get("flip_h", false))
			if _flip.y < 0:
				ch["flip_v"] = not bool(_tok_start.get("flip_v", false))
			if moved and not ch.is_empty():
				_items().set_token_pose(tid, ch)
			_token = ""
	_end_dup()
	_tok_follow.clear()
	link_plan = {}
	_among = {}
	_starts.clear()
	_poses.clear()
	return false


func _end_dup() -> void:
	dup_on_drag = false
	if _dup_batch:
		_dup_batch = false
		_items().end_batch(true)


## Squad tokens (and their attachments) where their documents say: after a committed move that is where they stand
## already; a token a wall blocked / a cancelled drag goes back to its start.
func _reset_followers() -> void:
	for tid: String in _tok_follow:
		var tn := view.get_token_node(tid)
		var p := Store.v2(Play.find_token(tid).get("pos"))
		if tn != null and tn.position.distance_to(p) > 0.5:
			tn.position = p
			_drag_children_of(tid, p, Store.f(tn.data.get("rotation", 0.0)))


func cancel() -> void:
	if mode.is_empty():
		return
	var m := mode
	mode = ""
	item_id = ""
	link_plan = {}
	_among = {}
	_reset_followers()
	_tok_follow.clear()
	if _dup_batch:   # ⌥drag cancelled: the copies go again
		_starts.clear()
		_end_dup()
		_items().undo()
		_items().clear_redo()
		return
	dup_on_drag = false
	if m == "token_scale":
		var tn := view.get_token_node(_token)
		if tn != null:
			tn.show_pose(1.0)
		_token = ""
		return
	_reset_all()


## Put the nodes (and their children) back where the document says.
func _reset_all() -> void:
	for id: String in _starts:
		var d := _items().find(id)
		if d.is_empty():
			continue
		view.update_item("runtime", id)
		_drag_children_of(id, Store.v2(d.get("pos")), Store.f(d.get("rotation", 0.0)))
	_starts.clear()
	_poses.clear()


## Selection frames + handles (PlayTools' gizmo draws it).
func draw(ci: MapDrawNode, px: float) -> void:
	var accent := Color("#e0a84a")
	for id in _items().selected:
		var outline := view.item_outline("runtime", id)
		if outline.size() < 3:
			continue
		var pts := outline.duplicate()
		pts.append(outline[0])
		ci.draw_polyline(pts, Color(0, 0, 0, 0.6), UI.s(3) * px, true)
		for i in outline.size():
			ci.draw_dashed_line(outline[i], outline[(i + 1) % outline.size()], Color.WHITE, UI.s(1.5) * px, UI.s(6) * px)
		if _items().is_item_locked("runtime", id):
			var b := view.item_bounds("runtime", id)
			_lock_badge(ci, Vector2(b.end.x, b.position.y), px)
	var th := token_handles()
	if not th.is_empty() and mode != "move" and show_token_handles:
		for c: Vector2 in th["corners"]:
			_square(ci, c, px, accent if mode == "token_scale" else Color.WHITE)
	if mode == "move":
		return
	var h := handles()
	if h.is_empty():
		return
	var c4: PackedVector2Array = h["corners"]
	if (h["ids"] as Array).size() > 1:
		for i in 4:
			ci.draw_dashed_line(c4[i], c4[(i + 1) % 4], Color(accent, 0.8), UI.s(1.2) * px, UI.s(5) * px)
	var rp: Vector2 = h["rotate"]
	ci.draw_line(h["top"], rp, Color(0, 0, 0, 0.6), UI.s(3) * px, true)
	ci.draw_line(h["top"], rp, Color.WHITE, UI.s(1.5) * px, true)
	ci.draw_circle(rp, UI.s(7) * px, Color(0, 0, 0, 0.7))
	ci.draw_circle(rp, UI.s(5.5) * px, accent if mode == "rotate" else Color.WHITE)
	for q in c4:
		_square(ci, q, px, accent if mode == "scale" else Color.WHITE)


func _square(ci: MapDrawNode, p: Vector2, px: float, col: Color) -> void:
	var hs := UI.s(5.5) * px
	ci.draw_rect(Rect2(p - Vector2(hs + px, hs + px), Vector2(hs + px, hs + px) * 2.0), Color(0, 0, 0, 0.7))
	ci.draw_rect(Rect2(p - Vector2(hs, hs), Vector2(hs, hs) * 2.0), col)


## A small lock badge at the frame of a selected locked item (D10: selected, but no handles until it is unlocked).
func _lock_badge(ci: MapDrawNode, p: Vector2, px: float) -> void:
	ci.draw_circle(p, UI.s(10) * px, Color(0, 0, 0, 0.75))
	var tex := UI.icon("lock", 14)
	if tex != null:
		var s := Vector2(UI.s(12), UI.s(12)) * px
		ci.draw_texture_rect(tex, Rect2(p - s * 0.5, s), false, Color("#e0a84a"))


## Label shown next to the cursor while rotating / resizing ("" otherwise).
func drag_label() -> String:
	match mode:
		"rotate":
			return "%d°" % int(round(_cur_rot))
		"scale":
			var n := _node(single()) if not single().is_empty() else null
			var flip_txt := "  ⇄" if _flip.x < 0 or _flip.y < 0 else ""
			if n == null:
				return "×%s%s" % [PlayCalibration.fmt(_cur_scale / maxf(0.01, _start_scale), 2), flip_txt]
			var side := maxf(n.get_local_bounds().size.x, n.get_local_bounds().size.y) * _cur_scale / maxf(1.0, view.get_cell_px())
			return I18n.t("%s cells") % PlayCalibration.fmt(side, 1) + flip_txt
		"token_scale":
			return I18n.t("%s cells") % PlayCalibration.fmt(_tok_size, 1) + ("  ⇄" if _flip.x < 0 or _flip.y < 0 else "")
	return ""
