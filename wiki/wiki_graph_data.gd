class_name WikiGraphData
extends RefCounted
## The pages of a world as a graph (wiki stage 5): nodes = pages, edges = typed relations (labelled) and [[links]] in the
## text (thin, dashed). Filters: kinds, relation types, links on / off, what a campaign knows, radius around a page.
## Positions the GM dragged are kept in the world file ("graph": {page id: [x, y]}).

const LINK := "link"                     # rel of an edge that is a [[link]] in the text

static var _link_rx: RegEx


## opts: kinds (Array of kind keys, [] / missing = all), rels (Array of relation keys + LINK, missing = all), links (bool,
## default true), cid (only pages its players know or heard of; node "state"), center (page id), radius (int, 0 = all).
## -> {nodes: [{id, title, kind, icon, state}], edges: [{a, b, rel, label, link}]}
static func build(wid: String, opts: Dictionary = {}) -> Dictionary:
	var kinds: Array = opts.get("kinds", [])
	var rels: Variant = opts.get("rels", null)
	var links := bool(opts.get("links", true))
	var cid := str(opts.get("cid", ""))
	var pages := Wiki.pages(wid)
	var by_id := {}
	var by_title := {}
	for p: Dictionary in pages:
		by_id[str(p["id"])] = p
		by_title[str(p["title"]).strip_edges().to_lower()] = str(p["id"])
	var keep := func(id: String) -> bool:
		var p: Dictionary = by_id.get(id, {})
		if p.is_empty():
			return false
		if not kinds.is_empty() and not kinds.has(Wiki.kind_of(p)):
			return false
		return cid.is_empty() or Wiki.known(cid, id) != "unknown"
	var edges: Array = []
	var seen := {}
	for p: Dictionary in pages:
		var a := str(p["id"])
		if not keep.call(a):
			continue
		for l: Dictionary in Wiki.links(p):
			var b := str(l["id"])
			if b.is_empty() or b == a or not keep.call(b) or (rels is Array and not (rels as Array).has(str(l["rel"]))):
				continue
			var key := _pair(a, b) + "|" + str(l["rel"])
			if seen.has(key):
				continue
			seen[key] = true
			seen[_pair(a, b)] = true
			edges.append({"a": a, "b": b, "rel": str(l["rel"]), "label": I18n.t(str(Wiki.relation(str(l["rel"]))[1])), "link": false})
	if links and (not (rels is Array) or (rels as Array).has(LINK)):
		for p: Dictionary in pages:
			var a := str(p["id"])
			if not keep.call(a):
				continue
			for t: String in link_titles(WikiText.body_of(p) if cid.is_empty() else Wiki.strip_gm(WikiText.body_of(p))):
				var b := str(by_title.get(t.strip_edges().to_lower(), ""))
				if b.is_empty() or b == a or not keep.call(b) or seen.has(_pair(a, b)):
					continue
				seen[_pair(a, b)] = true
				edges.append({"a": a, "b": b, "rel": LINK, "label": "", "link": true})
	var ids: Array = by_id.keys().filter(func(id: String) -> bool: return keep.call(id))
	var center := str(opts.get("center", ""))
	var radius := int(opts.get("radius", 0))
	if not center.is_empty() and radius > 0 and ids.has(center):
		var near := around(center, edges, radius)
		ids = ids.filter(func(id: String) -> bool: return near.has(id))
		edges = edges.filter(func(e: Dictionary) -> bool: return near.has(str(e["a"])) and near.has(str(e["b"])))
	var nodes: Array = []
	for id: String in ids:
		var p: Dictionary = by_id[id]
		nodes.append({"id": id, "title": str(p["title"]), "kind": Wiki.kind_of(p), "icon": str(Wiki.kind(wid, Wiki.kind_of(p))[2]),
			"state": Wiki.known(cid, id) if not cid.is_empty() else "known"})
	return {"nodes": nodes, "edges": edges}


## Page ids at most `radius` steps from `center` -> {id: steps}.
static func around(center: String, edges: Array, radius: int) -> Dictionary:
	var adj := {}
	for e: Dictionary in edges:
		for pair: Array in [[str(e["a"]), str(e["b"])], [str(e["b"]), str(e["a"])]]:
			if not adj.has(pair[0]):
				adj[pair[0]] = []
			(adj[pair[0]] as Array).append(pair[1])
	var out := {center: 0}
	var front: Array = [center]
	for step in range(1, radius + 1):
		var next: Array = []
		for id: String in front:
			for n: String in adj.get(id, []):
				if not out.has(n):
					out[n] = step
					next.append(n)
		front = next
	return out


## Titles of the [[links]] in a text (without |shown and #part).
static func link_titles(md: String) -> Array:
	if _link_rx == null:
		_link_rx = RegEx.new()
		_link_rx.compile("(?<!!)\\[\\[([^\\]|#]+)")
	var out: Array = []
	for m: RegExMatch in _link_rx.search_all(md):
		var t := m.get_string(1).strip_edges()
		if not t.is_empty() and not out.has(t):
			out.append(t)
	return out


static func _pair(a: String, b: String) -> String:
	return a + "~" + b if a < b else b + "~" + a


## Positions the GM gave the pages of a world {id: Vector2}.
static func positions(wid: String) -> Dictionary:
	var out := {}
	var g: Variant = Wiki.get_world(wid).get("graph", {})
	if g is Dictionary:
		for id: Variant in g:
			out[str(id)] = Store.v2(g[id])
	return out


static func save_positions(wid: String, pos: Dictionary) -> void:
	var w := Wiki.get_world(wid)
	if w.is_empty():
		return
	var g := {}
	for id: Variant in pos:
		var v: Vector2 = pos[id]
		g[str(id)] = [snappedf(v.x, 0.1), snappedf(v.y, 0.1)]
	w["graph"] = g
	Wiki.save_world(w, true)
