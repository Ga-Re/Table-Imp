class_name WikiGraphData
extends RefCounted
## The pages of a world as a graph (wiki stage 5): nodes = pages, edges = typed relations (labelled) and [[links]] in the
## text (thin, dashed). Filters: kinds, relation types, links on / off, what a campaign knows, radius around a page.
## Positions the GM dragged are kept in the world file ("graph": {page id: [x, y]}).

const LINK := "link"                     # rel of an edge that is a [[link]] in the text

static var _link_rx: RegEx
static var _raw: Dictionary = {}          # "<world id>|g" / "|p" (players: without GM text) -> [Wiki.revision(), edges]


## opts: kinds (Array of kind keys, [] / missing = all), rels (Array of relation keys + LINK, missing = all), links (bool,
## default true), cid (only pages its players know or heard of; node "state"), center (page id), radius (int, 0 = all).
## -> {nodes: [{id, title, kind, icon, state}], edges: [{a, b, rel, label, link}]}
static func build(wid: String, opts: Dictionary = {}) -> Dictionary:
	var kinds: Array = (opts.get("kinds", []) as Array).duplicate()
	if kinds.has("place"):                          # the old kind: locations and regions
		kinds.append_array(WikiTplStd.PLACES)
	var rels: Variant = opts.get("rels", null)
	var links := bool(opts.get("links", true)) and (not (rels is Array) or (rels as Array).has(LINK))
	var cid := str(opts.get("cid", ""))
	var raw := _raw_edges(wid, not cid.is_empty())
	var by_id: Dictionary = raw[2]
	var keep := func(id: String) -> bool:
		var p: Dictionary = by_id.get(id, {})
		if p.is_empty():
			return false
		if not kinds.is_empty() and not kinds.has(Wiki.kind_of(p)):
			return false
		return cid.is_empty() or Wiki.known(cid, id) != "unknown"
	var all: Array = raw[0]
	var ok := func(i: int) -> bool:
		var r: Array = all[i]
		if bool(r[3]):
			if not links:
				return false
		elif rels is Array and not (rels as Array).has(str(r[2])):
			return false
		return keep.call(str(r[0])) and keep.call(str(r[1]))
	# the edges to look at: all of them, or (radius around a page) those reached from it step by step
	var center := str(opts.get("center", ""))
	var radius := int(opts.get("radius", 0))
	var near := {}
	var todo: Array = []
	if not center.is_empty() and radius > 0 and keep.call(center):
		var adj: Dictionary = raw[1]
		near[center] = 0
		var front: Array = [center]
		var cand := {}
		for step in range(1, radius + 1):
			var next: Array = []
			for id: String in front:
				for i: int in adj.get(id, []):
					if not ok.call(i):
						continue
					cand[i] = true
					var r: Array = all[i]
					var other := str(r[1]) if str(r[0]) == id else str(r[0])
					if not near.has(other):
						near[other] = step
						next.append(other)
			front = next
		for id: String in front:                      # edges between pages of the last step
			for i: int in adj.get(id, []):
				if not cand.has(i) and ok.call(i) and near.has(str(all[i][0])) and near.has(str(all[i][1])):
					cand[i] = true
		todo = cand.keys()
		todo.sort()                                   # relations come before links (the order of all)
	else:
		todo = range(all.size()).filter(func(i: int) -> bool: return ok.call(i))
	var edges: Array = []
	var seen := {}
	for i: int in todo:
		var r: Array = all[i]
		var a := str(r[0])
		var b := str(r[1])
		if not near.is_empty() and not (near.has(a) and near.has(b)):
			continue
		if bool(r[3]):
			if seen.has(_pair(a, b)):
				continue
			seen[_pair(a, b)] = true
			edges.append({"a": a, "b": b, "rel": LINK, "label": "", "link": true})
			continue
		var key := _pair(a, b) + "|" + str(r[2])
		if seen.has(key):
			continue
		seen[key] = true
		seen[_pair(a, b)] = true
		edges.append({"a": a, "b": b, "rel": str(r[2]), "label": I18n.t(str(Wiki.relation(str(r[2]))[1])), "link": false})
	var nodes: Array = []
	var icons := {}                                   # kind -> symbol (once per kind)
	for id: String in by_id:
		if (near.is_empty() and keep.call(id)) or near.has(id):
			var p: Dictionary = by_id[id]
			var k := Wiki.kind_of(p)
			if not icons.has(k):
				icons[k] = str(Wiki.kind(wid, k)[2])
			nodes.append({"id": id, "title": str(p["title"]), "kind": k, "icon": icons[k],
				"state": Wiki.known(cid, id) if not cid.is_empty() else "known"})
	return {"nodes": nodes, "edges": edges}


## Every edge of the world before the filters, kept until a note changes (Wiki.revision()):
## [[[a, b, rel, is link]] (relations first, then links in the text), {page id: [edge indices]}, {page id: page}].
## players: links in the GM's parts of the text left out.
static func _raw_edges(wid: String, players: bool) -> Array:
	var key := wid + ("|p" if players else "|g")
	var rev := Wiki.revision()
	var hit: Array = _raw.get(key, [])
	if not hit.is_empty() and int(hit[0]) == rev:
		return hit[1]
	var pages := Wiki.pages(wid)
	var by_id := {}
	var by_title := {}
	for p: Dictionary in pages:
		by_id[str(p["id"])] = p
		by_title[str(p["title"]).strip_edges().to_lower()] = str(p["id"])
	var all: Array = []
	var link_edges: Array = []
	for p: Dictionary in pages:
		var a := str(p["id"])
		for l: Dictionary in Wiki.links(p):
			var b := str(l["id"])
			if not b.is_empty() and b != a and by_id.has(b):
				all.append([a, b, str(l["rel"]), false])
		var text := WikiText.body_of(p) if not players else Wiki.strip_gm(WikiText.body_of(p))
		var targets: Array = []
		for t: String in link_titles(text):
			targets.append(str(by_title.get(t.strip_edges().to_lower(), "")))
		if text.contains("(dmc:"):                   # wiki merge: typed links [Name](dmc:<type>/<id>)
			for l: Dictionary in TypeLinks.find_all(text):
				targets.append(str(l["id"]))
		for b: String in targets:
			if not b.is_empty() and b != a and by_id.has(b):
				link_edges.append([a, b, LINK, true])
	all.append_array(link_edges)
	var adj := {}
	for i in all.size():
		for id: String in [str(all[i][0]), str(all[i][1])]:
			if not adj.has(id):
				adj[id] = []
			(adj[id] as Array).append(i)
	var out := [all, adj, by_id]
	_raw[key] = [rev, out]
	return out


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
