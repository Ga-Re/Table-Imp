class_name MapLinkDrop
extends RefCounted
## wave 10 (KEY linking, D15): the ONE rule the map editor and Play use when a token / object / scene item is put down
## after a drag, plus the live feedback while dragging. Pure queries on a MapView — the views change their own
## documents (undo steps) with the answer.
##
## RULE
##   * an attached child put down AWAY from its parent (centre outside the parent's area grown by a quarter cell) is
##     detached; put down on its parent it stays attached (its new offset is kept).
##   * a free item (or one that just left its parent) put down ON a fitting parent is linked to it (auto-attach):
##       character (token or picture on Characters)  onto a mount (Mounts layer)        -> rides it   (kind "ride")
##       attachment (Attachments layer)              onto a character (token / picture) -> attached   (kind "attach")
##   * refused links (rings, depth) are reported (MapAttach.link_error) — never silently: linking-fix — the plan's action
##     is "refused" (or "detach" + `refused`) with the parent and the error; the views draw it and toast
##     MapAttach.link_error_text on the drop.

## child fixed layer -> [parent fixed layer, link kind]
const RULES := {"character": ["mount", MapAttach.RIDE], "attachment": ["character", MapAttach.ATTACH]}
const KINDS: Array[String] = ["token", "runtime", "object"]
## Performance package 4: true = the search of before the package, which looks up the fixed layer of EVERY item of the
## map (tests compare the quick search with it; see quick_skip()).
static var whole_map := false


## Fixed layer of a token / object / runtime item of the shown level.
static func frame_of(view: MapView, kind: String, d: Dictionary) -> String:
	if kind == "runtime":
		return str(d.get("frame", "prop"))
	return MapLayers.item_frame(kind, d, view.get_map().get("layers", []))


## {kind, id} of the item a pool id belongs to on the shown level ({} if gone).
static func entry_of(view: MapView, id: String) -> Dictionary:
	for k in KINDS:
		if not view.find_item(k, id).is_empty():
			return {"kind": k, "id": id}
	return {}


## Is the item's centre on its parent (area grown by a quarter cell)?
static func on_parent(view: MapView, d: Dictionary, at: Vector2 = Vector2.INF) -> bool:
	var p := entry_of(view, MapAttach.parent_id(d))
	if p.is_empty():
		return false
	var pos := Store.v2(d.get("pos")) if at == Vector2.INF else at
	return view.item_bounds(str(p["kind"]), str(p["id"])).grow(view.get_cell_px() * 0.25).has_point(pos)


## Performance package 4 (spatial search): can the objects that do not name `want` in their own `frame` field be left
## out without asking for their fixed layer? Yes for every layer a rule asks for today: an object stands on mount /
## character / attachment / note ONLY through its own `frame` field (MapLayers.item_frame); every other object lives
## on a sub-layer, and sub-layers belong to map / prop / drawing / text (MapLayers.SUB_FRAMES) — never to a layer of
## RULES. Looking the sub-layer of each of 4 000 objects up was the whole cost of a search (6.5 ms; the hit test only
## ever ran for the handful on the wanted layer). Same loop, same order, same answers: the objects left out are exactly
## those frame_of() would refuse. Should a rule ever ask for a sub-layer's fixed layer, this answers false and the
## search is the old one.
static func quick_skip(kind: String, want: String) -> bool:
	return not whole_map and kind == "object" and MapLayers.OBJECT_FRAMES.has(want) and not MapLayers.SUB_FRAMES.has(want)


## Every item of one kind of KINDS on the shown level (the document's array, by reference).
static func _items(view: MapView, k: String) -> Array:
	return view.get_runtime_items() if k == "runtime" else (view.get_map().get("tokens" if k == "token" else "objects", []) as Array)


## Performance package 2 (drag without jumps): the items an item of `kind` / `d` could link to at all — per kind of
## KINDS the dictionaries (by reference) on the fixed layer its rule asks for; {} = it links to nothing. Collected ONCE
## per drag and handed to target_at() / plan() as `among`: looking up the fixed layer of every item of a big map at
## every step of a drag cost about 6 ms (4 000 objects). The answers are the same as without it as long as no item is
## added and none changes its layer — true while one item is dragged. A drop never reuses the list of its drag: the
## editor collects it anew at the drop, once per fixed layer of the dragged items (EdLinks.apply_drop), Play searches
## the whole map per item. Performance package 4: both searches leave out the objects of the sub-layers before asking
## for a fixed layer (quick_skip), so a search without `among` costs a fraction of what it did.
static func parents_for(view: MapView, kind: String, d: Dictionary) -> Dictionary:
	var rule: Array = RULES.get(frame_of(view, kind, d), [])
	if rule.is_empty():
		return {}
	var want := str(rule[0])
	var out := {}
	for k in KINDS:
		var list: Array = []
		var quick := quick_skip(k, want)
		for it: Variant in _items(view, k):
			if not (it is Dictionary) or (quick and str((it as Dictionary).get("frame", "")) != want):
				continue
			if frame_of(view, k, it) == want:
				list.append(it)
		out[k] = list
	return out


## The parent an item of `kind` / `d` would link to when put down at `pos`: {kind, id, link (ride | attach), name?} or {}.
## exclude: ids that move together with it (never a parent). linking-fix: when every fitting parent under the point is
## refused (ring / depth), the smallest of them is returned with `error` (MapAttach.link_error) — never silently.
## among: parents_for() of this item — only those are looked at (the live feedback of a drag).
static func target_at(view: MapView, kind: String, d: Dictionary, pos: Vector2, exclude: Dictionary = {}, among: Dictionary = {}) -> Dictionary:
	var rule: Array = RULES.get(frame_of(view, kind, d), [])
	if rule.is_empty():
		return {}
	var want := str(rule[0])
	var id := str(d.get("id", ""))
	var pool: Array = []
	var pooled := false          # the pool (a filtered copy of every token and object) is only needed for a hit
	var best := {}
	var best_area := INF
	var refused := {}
	var refused_area := INF
	for k in KINDS:
		var items: Array = among[k] if among.has(k) else _items(view, k)
		var quick := quick_skip(k, want)
		for it: Variant in items:
			if not (it is Dictionary) or (quick and str((it as Dictionary).get("frame", "")) != want):
				continue
			var pid := str((it as Dictionary).get("id", ""))
			if pid == id or exclude.has(pid) or frame_of(view, k, it) != want:
				continue
			var n := view.get_item_node(k, pid)
			if n == null or not n.is_visible_in_tree():
				continue
			if not (n.has_method("contains") and bool(n.call("contains", pos))):
				continue
			var area := view.item_bounds(k, pid).get_area()
			if not pooled:
				pool = view.attach_pool()
				pooled = true
			var err := MapAttach.link_error(pool, id, pid)
			if not err.is_empty():
				if area < refused_area:
					refused_area = area
					refused = {"kind": k, "id": pid, "link": str(rule[1]), "error": err}
				continue
			if area < best_area:   # the smallest fitting parent under the point (a rider on the pony, not the wagon)
				best_area = area
				best = {"kind": k, "id": pid, "link": str(rule[1])}
	return best if not best.is_empty() else refused


## What putting `d` down at `pos` would do: {action: "" | "keep" | "detach" | "ride" | "attach" | "refused",
## parent: {kind, id}, target: {kind, id, link}, refused: {kind, id, link, error} (a fitting parent that cannot take it:
## ring / depth — with "detach" the item still gets off its old parent)}. Used for the live feedback and on the drop.
## among: parents_for() of this item, for the many steps of one drag or the many items of one drop (see there).
static func plan(view: MapView, kind: String, d: Dictionary, pos: Vector2, exclude: Dictionary = {}, among: Dictionary = {}) -> Dictionary:
	var out := {"action": "", "parent": {}, "target": {}, "refused": {}}
	if MapAttach.is_attached(d):
		out["parent"] = entry_of(view, MapAttach.parent_id(d))
		if not (out["parent"] as Dictionary).is_empty() and on_parent(view, d, pos):
			out["action"] = "keep"
			return out
		out["action"] = "detach"
	var t := target_at(view, kind, d, pos, exclude, among)
	if not t.is_empty() and str(t["id"]) != MapAttach.parent_id(d):
		if t.has("error"):
			out["refused"] = t
			if str(out["action"]).is_empty():
				out["action"] = "refused"
		else:
			out["target"] = t
			out["action"] = str(t["link"])
	return out


## The item a plan's feedback is about: the target (ride / attach), the old parent (detach), the refusing parent.
static func plan_entry(p: Dictionary) -> Dictionary:
	match str(p.get("action", "")):
		"ride", "attach":
			return p.get("target", {})
		"detach":
			return p.get("parent", {})
		"refused":
			return p.get("refused", {})
	return {}


## Colour of the feedback text.
static func text_color(p: Dictionary) -> Color:
	match str(p.get("action", "")):
		"detach":
			return Color.WHITE
		"refused":
			return AppTheme.WARNING
	return AppTheme.SUCCESS


## Feedback text for a plan (English source; the caller translates; %s = the parent's name).
static func plan_text(p: Dictionary) -> String:
	match str(p.get("action", "")):
		"ride":
			return "Release: rides “%s”"
		"attach":
			return "Release: attached to “%s”"
		"detach":
			return "Release: detached from “%s”"
		"refused":
			if str((p.get("refused", {}) as Dictionary).get("error", "")) == "depth":
				return "Release: not attached to “%s” – the chain would be too long"
			return "Release: not attached – “%s” already carries this item"
	return ""


## Draw the feedback: the target's outline (accent, ride / attach) or the old parent's outline (dashed, detach).
static func draw(ci: Node2D, view: MapView, p: Dictionary, px: float) -> void:
	var act := str(p.get("action", ""))
	var e := plan_entry(p)
	if e.is_empty():
		return
	var outline := view.item_outline(str(e["kind"]), str(e["id"]))
	if outline.size() < 3:
		var b := view.item_bounds(str(e["kind"]), str(e["id"]))
		outline = PackedVector2Array([b.position, Vector2(b.end.x, b.position.y), b.end, Vector2(b.position.x, b.end.y)])
	var pts := outline.duplicate()
	pts.append(outline[0])
	if act in ["detach", "refused"]:
		var dc := Color(1, 1, 1, 0.85) if act == "detach" else AppTheme.WARNING
		for i in outline.size():
			ci.draw_dashed_line(outline[i], outline[(i + 1) % outline.size()], dc, UI.s(2) * px, UI.s(6) * px)
		return
	var col := AppTheme.SUCCESS
	ci.draw_polyline(pts, Color(0, 0, 0, 0.55), UI.s(6) * px, true)
	ci.draw_polyline(pts, col, UI.s(3) * px, true)
