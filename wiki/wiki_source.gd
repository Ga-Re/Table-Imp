class_name WikiSource
extends RefCounted
## "Sources & filters" of select fields, wares lists and computed sections (plan docs/PLAN-wiki-merge.md §3.2).
##
## A source:     {kind, …} — kinds (KINDS):
##   options     {options: [[value, label], …]}              own options of the template
##   wiki        {templates: [keys], categories: [ids], where: [cond]}   templates + categories empty = every template
##   compendium  {types: [compendium types], where: [cond]}  conds: {op:"tag", value:"type:undead"} · {op:"range", value:[min, max]}
##                                                           (CR, spell level, rarity rank) · {op:"source", value: source id}
##   players · campaigns · sessions · scenes · library {kinds: ["map" | "sound" | "creature" …]} · atlas (world map markers)
##   calendar (a date of the world calendar: a picker, no list) · values (values of the same field in other pages)
##   tags · log (session log entries) · weather
##   smart       {folder: smart folder id, where: [cond]}    the entries of a smart folder of the world (WikiSmart.pages for
##                                                           the page's campaign; refs "wiki/<id>" like a wiki source)
## A condition (wiki, smart): {field, op, value}
##   op:     is · is_not · within (the field's page lies in the value, any depth) · located_in (the candidate itself lies in
##           the value, any depth: its own place, lives in, seat …) · tag · scope ("world" | "campaign") · known (a state)
##           · empty · not_empty · gt ge lt le (the field's number, read like WikiSmart.number_of, against the value) ·
##           between (value [min, max] or "min..max"; an empty end is open). A candidate without a number never passes.
##   value:  a literal (page id, option value, tag) or "living": {"this": true} (the page being edited) ·
##           {"field": "region"} / {"field": "quest>region"} (a field of this page, hops through linked pages) ·
##           {"campaign": true}. A living value that is still empty (the field is not filled in yet) does not filter.
## Filters are strict: candidates() returns only what passes; fits() tells whether a stored value still passes.
##
## Values (refs): "wiki/<page id>" · "opt/<value>" · "text/<free text>" · "<compendium type>/<entry id>" · "player/<id>" ·
##   "campaign/<id>" · "session/<id>" · "scene/<id>" · "<library kind>/<item id>" · "marker/<id>" · "date/<y-m-d>" ·
##   "tag/<tag>" · "log/<session id>/<entry id>" · "weather/<state>".
## Storage in a page (write()/read()): the readable value under the field key (wiki pages "[[Title]]", options their value,
##   the rest their name), the stable refs in "dmc_ref_<field key>" when any value is not a wiki page or an option.
##   Fields with "rel" keep using the wiki relation (frontmatter key = the relation key); "reverse" fields edit the other side.

const KINDS := ["options", "wiki", "smart", "compendium", "players", "campaigns", "sessions", "scenes", "library", "atlas", "calendar",
	"values", "tags", "log", "weather"]
const OPS := ["is", "is_not", "within", "located_in", "tag", "scope", "known", "empty", "not_empty", "gt", "ge", "lt", "le", "between",
	"range", "source"]
## Number ops of a wiki / smart condition.
const NUMBER_OPS := ["gt", "ge", "lt", "le", "between"]
## Frontmatter keys that say where a page lies (for within / located_in).
const POSITION := ["located_in", "lives_in", "seat", "quest_place", "region", "parent"]
const REF_PREFIX := "dmc_ref_"
const MAX_DEPTH := 24

static var _rx_hyphen: RegEx            # a hyphen between two numbers ("300-1000"), for _range_ends

# ================================================================ cleaning

static func clean_source(s: Variant) -> Dictionary:
	if not (s is Dictionary):
		return {}
	var kind := str((s as Dictionary).get("kind", ""))
	if not KINDS.has(kind):
		return {}
	var out := {"kind": kind}
	match kind:
		"options":
			var opts: Array = []
			var seen := {}
			for o: Variant in (s.get("options") if s.get("options") is Array else []):
				var pair: Array = o if o is Array and (o as Array).size() >= 2 else [str(o), str(o)]
				var v := WikiTpl.clean_text(pair[0])
				if seen.has(v):
					continue
				seen[v] = true
				opts.append([v, WikiTpl.clean_text(pair[1]) if not WikiTpl.clean_text(pair[1]).is_empty() else v])
			out["options"] = opts
		"wiki":
			out["templates"] = _strings(s.get("templates", []))
			out["categories"] = _strings(s.get("categories", []))
			out["where"] = _conds(s.get("where", []))
		"smart":
			out["folder"] = str(s.get("folder", "")).strip_edges()
			out["where"] = _conds(s.get("where", []))
		"compendium":
			out["types"] = _strings(s.get("types", [])).filter(func(t: String) -> bool: return Compendium.TYPES.has(t))
			out["where"] = _conds(s.get("where", []))
		"library":
			out["kinds"] = _strings(s.get("kinds", [])).filter(func(k: String) -> bool: return Model.LIBRARY_KINDS.has(k))
			out["where"] = _conds(s.get("where", []))
		_:
			if s.get("where") is Array:
				out["where"] = _conds(s["where"])
	return out


static func _strings(v: Variant) -> Array:
	var out: Array = []
	for x: Variant in (v if v is Array else []):
		var s := str(x).strip_edges()
		if not s.is_empty() and not out.has(s):
			out.append(s)
	return out


static func _conds(v: Variant) -> Array:
	var out: Array = []
	for c: Variant in (v if v is Array else []):
		if c is Dictionary and OPS.has(str((c as Dictionary).get("op", ""))):
			out.append({"field": str(c.get("field", "")), "op": str(c["op"]), "value": c.get("value", "")})
	return out

# ================================================================ context

## What candidates() needs to know about the page being edited. values: field key -> refs not saved yet.
class Ctx extends RefCounted:
	var wid := ""
	var cid := ""
	var page: Dictionary = {}
	var tpl: Dictionary = {}
	var values: Dictionary = {}
	var _pages: Array = []
	var _by_id: Dictionary = {}
	var _by_title: Dictionary = {}
	var _parents: Dictionary = {}

	func _init(world_id: String, campaign_id: String = "", the_page: Dictionary = {}, template: Dictionary = {}) -> void:
		wid = world_id
		cid = campaign_id
		page = the_page
		tpl = template

	## Read the pages again (after one was made or changed).
	func forget() -> void:
		_pages = []
		_by_id.clear()
		_by_title.clear()
		_parents.clear()

	func pages() -> Array:
		if _pages.is_empty():
			_pages = Wiki.pages(wid)
			for p: Dictionary in _pages:
				_by_id[str(p["id"])] = p
				_by_title[str(p["title"]).strip_edges().to_lower()] = str(p["id"])
		return _pages

	func page_of(id: String) -> Dictionary:
		pages()
		if id == str(page.get("id", "")) and not page.is_empty():
			return page
		return _by_id.get(id, {})

	func id_of_title(title: String) -> String:
		pages()
		return str(_by_title.get(NotesOps.link_title(title).strip_edges().to_lower(), ""))

	## Pages a page directly lies in (POSITION keys).
	func parents(id: String) -> Array:
		if _parents.has(id):
			return _parents[id]
		var out: Array = []
		var p := page_of(id)
		for key: String in POSITION:
			for ref: String in WikiSource.raw_refs(self, p, key):
				if ref.begins_with("wiki/") and not out.has(ref.substr(5)):
					out.append(ref.substr(5))
		_parents[id] = out
		return out

	## Every page id lies in, any depth (cycle safe).
	func ancestors(id: String) -> Array:
		var out: Array = []
		var todo: Array = parents(id).duplicate()
		var guard := 0
		while not todo.is_empty() and guard < 400:
			guard += 1
			var x := str(todo.pop_front())
			if out.has(x) or x == id:
				continue
			out.append(x)
			if out.size() < MAX_DEPTH * 8:
				todo.append_array(parents(x))
		return out

# ================================================================ reading and writing values of a page

## The refs stored in a page under key (no template needed; [[Title]] → wiki refs).
static func raw_refs(ctx: Ctx, n: Dictionary, key: String) -> Array:
	if n.is_empty():
		return []
	if ctx.values.has(key) and str(n.get("id", "")) == str(ctx.page.get("id", "")):
		return (ctx.values[key] as Array).duplicate()
	var extra: Dictionary = n.get("extra", {}) if n.get("extra") is Dictionary else {}
	var v: Variant = extra.get(key)
	var list: Array = v if v is Array else ([v] if v != null and not str(v).is_empty() else [])
	var refs: Variant = extra.get(REF_PREFIX + key)
	var ref_list: Array = refs if refs is Array else ([refs] if refs is String and not str(refs).is_empty() else [])
	var out: Array = []
	for i in list.size():
		if i < ref_list.size() and not str(ref_list[i]).is_empty():
			out.append(str(ref_list[i]))
			continue
		var s := str(list[i]).strip_edges()
		if s.begins_with("[[") and s.ends_with("]]"):
			var id := ctx.id_of_title(s.substr(2, s.length() - 4))
			out.append("wiki/" + id if not id.is_empty() else "text/" + NotesOps.link_title(s.substr(2, s.length() - 4)))
		elif not s.is_empty():
			out.append("opt/" + s)
	return out


## The refs of a field of a page (reverse fields: the pages that name this one with the relation).
static func read(ctx: Ctx, n: Dictionary, field: Dictionary) -> Array:
	var key := str(field["key"])
	if bool(field.get("reverse", false)) and not str(field.get("rel", "")).is_empty():
		if ctx.values.has(key) and str(n.get("id", "")) == str(ctx.page.get("id", "")):
			return (ctx.values[key] as Array).duplicate()
		var out: Array = []
		var me := "wiki/" + str(n.get("id", ""))
		for p: Dictionary in ctx.pages():
			if str(p["id"]) != str(n.get("id", "")) and raw_refs(ctx, p, str(field["rel"])).has(me):
				out.append("wiki/" + str(p["id"]))
		return out
	return raw_refs(ctx, n, str(field.get("rel", "")) if not str(field.get("rel", "")).is_empty() else key)


## Store refs in a page (n.extra; the caller saves n). Reverse fields change the other pages: returns the notes that
## must be saved besides n.
static func write(ctx: Ctx, n: Dictionary, field: Dictionary, refs: Array) -> Array:
	var others: Array = []
	if not (n.get("extra") is Dictionary):
		n["extra"] = {}
	var rel := str(field.get("rel", ""))
	if bool(field.get("reverse", false)) and not rel.is_empty():
		var before := read(ctx, n, field)
		for r: String in before:
			if not refs.has(r) and r.begins_with("wiki/"):
				var p := Notes.get_note(r.substr(5))
				if not p.is_empty():
					Wiki.remove_link(p, rel, str(n["title"]), false)
					others.append(p)
		for r: Variant in refs:
			if not before.has(r) and str(r).begins_with("wiki/"):
				var p := Notes.get_note(str(r).substr(5))
				if not p.is_empty():
					Wiki.add_link(p, rel, str(n["id"]), false)
					others.append(p)
		return others
	var key := rel if not rel.is_empty() else str(field["key"])
	var shown: Array = []
	var stable: Array = []
	var plain := true
	for r: Variant in refs:
		var ref := str(r)
		if ref.begins_with("wiki/"):
			var p := ctx.page_of(ref.substr(5))
			shown.append("[[%s]]" % (p["title"] if not p.is_empty() else ref.substr(5)))
			stable.append("")
		elif ref.begins_with("opt/") or ref.begins_with("text/"):
			shown.append(ref.substr(ref.find("/") + 1))
			stable.append("")
		else:
			shown.append(label_of(ctx, ref))
			stable.append(ref)
			plain = false
	var multi := bool(field.get("multi", false)) or not rel.is_empty()
	if shown.is_empty():
		(n["extra"] as Dictionary).erase(key)
	else:
		n["extra"][key] = shown if multi else shown[0]
	if plain:
		(n["extra"] as Dictionary).erase(REF_PREFIX + key)
	else:
		n["extra"][REF_PREFIX + key] = stable if multi else stable[0]
	return others

# ================================================================ candidates

## [{ref, label, kind (source kind), type, icon}] of a field for ctx, strictly filtered. query = search text.
static func candidates(ctx: Ctx, field: Dictionary, query: String = "", limit: int = 200) -> Array:
	var out: Array = []
	var seen := {}
	for s: Dictionary in field.get("sources", []):
		for item: Dictionary in _from_source(ctx, field, s, query, limit):
			if not seen.has(item["ref"]):
				seen[item["ref"]] = true
				out.append(item)
			if limit > 0 and out.size() >= limit:
				return out
	return out


## Does a stored ref still pass the field's sources and filters? (Values that do not are kept and marked, never dropped.)
static func fits(ctx: Ctx, field: Dictionary, ref: String) -> bool:
	for s: Dictionary in field.get("sources", []):
		if _source_fits(ctx, field, s, ref):
			return true
	return false


static func _q(label: String, query: String) -> bool:
	return query.is_empty() or label.to_lower().contains(query.strip_edges().to_lower())


static func _from_source(ctx: Ctx, field: Dictionary, s: Dictionary, query: String, limit: int) -> Array:
	var out: Array = []
	match str(s["kind"]):
		"options":
			for o: Array in s.get("options", []):
				var label := I18n.t(str(o[1]))
				if _q(label, query):
					out.append({"ref": "opt/" + str(o[0]), "label": label, "kind": "options", "type": "", "icon": ""})
		"wiki":
			var allowed := wiki_templates(ctx.wid, s)
			for p: Dictionary in ctx.pages():
				if str(p["id"]) == str(ctx.page.get("id", "")):
					continue
				var kind := Wiki.kind_of(p)
				if (not allowed.is_empty() and not allowed.has(kind)) or not _q(str(p["title"]), query):
					continue
				if not _visible(ctx, p) or not _passes(ctx, p, s.get("where", [])):
					continue
				out.append({"ref": "wiki/" + str(p["id"]), "label": str(p["title"]), "kind": "wiki", "type": kind, "icon": ""})
		"smart":
			for p: Dictionary in smart_pages(ctx, s):
				if str(p["id"]) == str(ctx.page.get("id", "")) or not _q(str(p["title"]), query):
					continue
				if not _passes(ctx, p, s.get("where", [])):
					continue
				out.append({"ref": "wiki/" + str(p["id"]), "label": str(p["title"]), "kind": "smart", "type": Wiki.kind_of(p), "icon": ""})
		"compendium":
			var opts := _cmp_opts(s.get("where", []))
			var rows: Array = Compendium.search(query, s.get("types", []), limit, opts)
			for row: Dictionary in rows:
				out.append({"ref": "%s/%s" % [row["type"], row["id"]], "label": str(row["name"]), "kind": "compendium", "type": str(row["type"]),
					"icon": "", "source": str(row.get("source", ""))})
		"players":
			for p: Dictionary in Campaigns.list_players():
				if _q(_name(p), query):
					out.append({"ref": "player/" + str(p["id"]), "label": _name(p), "kind": "players", "type": "player", "icon": "user"})
		"campaigns":
			for c: Dictionary in Campaigns.list_campaigns():
				if _q(_name(c), query):
					out.append({"ref": "campaign/" + str(c["id"]), "label": _name(c), "kind": "campaigns", "type": "campaign", "icon": "flag"})
		"sessions":
			if not ctx.cid.is_empty():
				for x: Dictionary in Campaigns.list_sessions(ctx.cid):
					if _q(_name(x), query):
						out.append({"ref": "session/" + str(x["id"]), "label": _name(x), "kind": "sessions", "type": "session", "icon": "calendar"})
		"scenes":
			if not ctx.cid.is_empty():
				for x: Dictionary in Campaigns.list_sessions(ctx.cid):
					for sc: Dictionary in Campaigns.list_scenes(ctx.cid, str(x["id"])):
						if _q(_name(sc), query):
							out.append({"ref": "scene/" + str(sc["id"]), "label": _name(sc), "kind": "scenes", "type": "scene", "icon": "film"})
		"library":
			var kinds: Array = s.get("kinds", [])
			for it: Dictionary in Library.all_items():
				var k := str(it.get("kind", ""))
				if (kinds.is_empty() or kinds.has(k)) and _q(_name(it), query):
					out.append({"ref": "%s/%s" % [k, it["id"]], "label": _name(it), "kind": "library", "type": k, "icon": ""})
		"atlas":
			for m: Variant in Atlas.world_places(ctx.wid):
				if m is Dictionary and _q(_name(m), query):
					out.append({"ref": "marker/" + str(m.get("id", "")), "label": _name(m), "kind": "atlas", "type": "marker", "icon": "map-pin"})
		"values":
			var key := str(field["key"])
			if key == "languages":               # the ones of the rules and of the world
				for l: Array in WorldTongues.all(ctx.wid):
					if l[0] != WorldTongues.COMMON and _q(str(l[1]), query):
						out.append({"ref": "opt/" + str(l[1]), "label": str(l[1]), "kind": "values", "type": "", "icon": ""})
			var tkey := str(ctx.tpl.get("key", Wiki.kind_of(ctx.page) if not ctx.page.is_empty() else ""))
			for p: Dictionary in ctx.pages():
				if not tkey.is_empty() and Wiki.kind_of(p) != tkey:
					continue
				for r: String in raw_refs(ctx, p, key):
					if r.begins_with("opt/") and _q(r.substr(4), query):
						out.append({"ref": r, "label": r.substr(4), "kind": "values", "type": "", "icon": ""})
		"tags":
			var tags := {}
			for p: Dictionary in ctx.pages():
				for t: Variant in p.get("tags", []):
					tags[str(t)] = true
			for t: String in tags:
				if _q(t, query):
					out.append({"ref": "tag/" + t, "label": "#" + t, "kind": "tags", "type": "tag", "icon": ""})
		"log":
			var slog := _node("SessionLog")
			if slog != null and not ctx.cid.is_empty():
				for x: Dictionary in Campaigns.list_sessions(ctx.cid):
					for e: Variant in slog.call("entries", ctx.cid, str(x["id"])):
						if e is Dictionary and _q(str(e.get("text", "")), query):
							out.append({"ref": "log/%s/%s" % [x["id"], e.get("id", "")], "label": str(e.get("text", "")).left(80), "kind": "log",
								"type": "log", "icon": "scroll"})
		"weather":
			for st: String in CalendarWeather.STATES:
				var label := CalendarWeather.label(st)
				if _q(label, query):
					out.append({"ref": "weather/" + st, "label": label, "kind": "weather", "type": "weather", "icon": CalendarWeather.icon(st)})
	return out


static func _source_fits(ctx: Ctx, field: Dictionary, s: Dictionary, ref: String) -> bool:
	match str(s["kind"]):
		"options":
			return ref.begins_with("opt/") and (s.get("options", []) as Array).any(func(o: Array) -> bool: return "opt/" + str(o[0]) == ref)
		"values":
			return ref.begins_with("opt/")
		"wiki":
			if not ref.begins_with("wiki/"):
				return false
			var p := ctx.page_of(ref.substr(5))
			if p.is_empty():
				return false
			var allowed := wiki_templates(ctx.wid, s)
			return (allowed.is_empty() or allowed.has(Wiki.kind_of(p))) and _passes(ctx, p, s.get("where", []))
		"smart":
			if not ref.begins_with("wiki/"):
				return false
			var id := ref.substr(5)
			for p: Dictionary in smart_pages(ctx, s):
				if str(p["id"]) == id:
					return _passes(ctx, p, s.get("where", []))
			return false
		"compendium":
			var type := ref.get_slice("/", 0)
			if not (s.get("types", []) as Array).is_empty() and not (s["types"] as Array).has(type):
				return false
			var row := Compendium.get_row(ref.substr(type.length() + 1))
			return not row.is_empty() and _row_passes(row, s.get("where", []))
		"players":
			return ref.begins_with("player/")
		"campaigns":
			return ref.begins_with("campaign/")
		"sessions":
			return ref.begins_with("session/")
		"scenes":
			return ref.begins_with("scene/")
		"library":
			var kinds: Array = s.get("kinds", [])
			return kinds.is_empty() and Model.LIBRARY_KINDS.has(ref.get_slice("/", 0)) or kinds.has(ref.get_slice("/", 0))
		"atlas":
			return ref.begins_with("marker/")
		"calendar":
			return ref.begins_with("date/")
		"tags":
			return ref.begins_with("tag/")
		"log":
			return ref.begins_with("log/")
		"weather":
			return ref.begins_with("weather/")
	return false


## Template keys a wiki source allows ([] = all).
static func wiki_templates(wid: String, s: Dictionary) -> Array:
	var out: Array = (s.get("templates", []) as Array).duplicate()
	var cats: Array = s.get("categories", [])
	if not cats.is_empty():
		for c: Dictionary in WikiTpl.categories(wid):
			if cats.has(c["id"]):
				for k: String in c["templates"]:
					if not out.has(k):
						out.append(k)
	return out


## The entries of a smart source's folder for ctx: WikiSmart.pages with the page's campaign (its living rules see that
## campaign), only the world and that campaign like a wiki source (_visible: never pages of other campaigns, also for a
## folder of "all campaigns"). Light entries (never change them); [] = no folder or an unknown one. WikiSmart caches.
static func smart_pages(ctx: Ctx, s: Dictionary) -> Array:
	var fid := str(s.get("folder", ""))
	if fid.is_empty() or ctx.wid.is_empty():
		return []
	return WikiSmart.pages(ctx.wid, fid, ctx.cid).filter(func(p: Dictionary) -> bool: return _visible(ctx, p))


## Pages of the world and of the current campaign; pages of other campaigns are not offered.
static func _visible(ctx: Ctx, p: Dictionary) -> bool:
	var pc := str(p.get("campaign", ""))
	return pc.is_empty() or pc == ctx.cid


static func _node(name: String) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("/root/" + name) if tree != null else null


static func _name(d: Dictionary) -> String:
	for k: String in ["title", "name", "label"]:
		if not str(d.get(k, "")).is_empty():
			return str(d[k])
	return str(d.get("id", ""))

# ================================================================ conditions

static func _passes(ctx: Ctx, p: Dictionary, where: Array) -> bool:
	for c: Dictionary in where:
		if not _cond(ctx, p, c):
			return false
	return true


## The targets of a condition value: Array of strings (page ids, option values …); null = living value still empty.
static func targets(ctx: Ctx, value: Variant) -> Variant:
	if value is Dictionary:
		var d: Dictionary = value
		if d.get("this", false):
			return [str(ctx.page.get("id", ""))] if not ctx.page.is_empty() else null
		if d.get("campaign", false):
			return [ctx.cid] if not ctx.cid.is_empty() else null
		if d.has("field"):
			var ids: Array = [str(ctx.page.get("id", ""))] if not ctx.page.is_empty() else []
			var hops := str(d["field"]).split(">", false)
			var vals: Array = []
			for i in hops.size():
				vals = []
				for id: String in ids:
					for r: String in raw_refs(ctx, ctx.page_of(id), _storage_key(ctx, id, hops[i])):
						vals.append(r)
				ids = vals.filter(func(r: String) -> bool: return r.begins_with("wiki/")).map(func(r: String) -> String: return r.substr(5))
			var out: Array = []
			for r: String in vals:
				out.append(r.substr(5) if r.begins_with("wiki/") else r.substr(r.find("/") + 1))
			return out if not out.is_empty() else null
		return null
	if value is Array:
		return (value as Array).map(func(x: Variant) -> String: return str(x))
	var s := str(value)
	return [s] if not s.is_empty() else null


## The frontmatter key of a field (its relation when it has one) on the page id.
static func _storage_key(ctx: Ctx, id: String, key: String) -> String:
	var p := ctx.page_of(id)
	var t := ctx.tpl if id == str(ctx.page.get("id", "")) and not ctx.tpl.is_empty() else WikiTpl.get_tpl(ctx.wid, Wiki.kind_of(p))
	var f := WikiTpl.find_field(t, key) if not t.is_empty() else {}
	return str(f.get("rel", "")) if not str(f.get("rel", "")).is_empty() and not bool(f.get("reverse", false)) else key


static func _cond(ctx: Ctx, p: Dictionary, c: Dictionary) -> bool:
	var op := str(c["op"])
	var id := str(p["id"])
	match op:
		"tag":
			var tag := str(c["value"]).trim_prefix("#").to_lower()
			return (p.get("tags", []) as Array).any(func(t: Variant) -> bool: return str(t).to_lower() == tag)
		"scope":
			var is_camp := not str(p.get("campaign", "")).is_empty()
			return is_camp == (str(c["value"]) == "campaign")
		"known":
			return not ctx.cid.is_empty() and Wiki.known(ctx.cid, id) == str(c["value"])
		"empty", "not_empty":
			var has := not raw_refs(ctx, p, _storage_key(ctx, id, str(c["field"]))).is_empty()
			return has == (op == "not_empty")
	var tg: Variant = targets(ctx, c["value"])
	if tg == null:
		return true
	var want: Array = tg
	if NUMBER_OPS.has(op):
		return _number_cond(ctx, p, str(c["field"]), op, want)
	match op:
		"located_in":
			if want.has(id):
				return true
			for a: String in ctx.ancestors(id):
				if want.has(a):
					return true
			return false
		"is", "is_not", "within":
			var have := _values_of(ctx, p, str(c["field"]))
			var hit := false
			for v: String in have:
				if want.has(v):
					hit = true
				elif op == "within" and ctx.ancestors(v).any(func(a: String) -> bool: return want.has(a)):
					hit = true
				if hit:
					break
			return hit if op != "is_not" else not hit
	return true


## gt / ge / lt / le / between of a condition: the candidate's number in the field (the first one, read tolerantly like
## WikiSmart.number_of: "ca. 12.000" is 12000) against the targets (between: [min, max], or one text "min..max" / "min–max";
## an empty end is open). No number in the field, or no number in the value: false.
static func _number_cond(ctx: Ctx, p: Dictionary, key: String, op: String, want: Array) -> bool:
	var extra: Dictionary = p.get("extra", {}) if p.get("extra") is Dictionary else {}
	var have: Variant = WikiSmart.number_of(extra.get(_storage_key(ctx, str(p["id"]), key)))
	if have == null:
		return false
	var a := float(have)
	if op == "between":
		var ends: Array = want
		if ends.size() == 1:
			ends = _range_ends(str(ends[0]))
		var lo: Variant = WikiSmart.number_of(str(ends[0])) if ends.size() > 0 and not str(ends[0]).strip_edges().is_empty() else null
		var hi: Variant = WikiSmart.number_of(str(ends[1])) if ends.size() > 1 and not str(ends[1]).strip_edges().is_empty() else null
		if lo == null and hi == null:
			return false
		return (lo == null or a >= float(lo)) and (hi == null or a <= float(hi))
	var b: Variant = WikiSmart.number_of(str(want[0])) if not want.is_empty() else null
	if b == null:
		return false
	match op:
		"gt":
			return a > float(b)
		"ge":
			return a >= float(b)
		"lt":
			return a < float(b)
		"le":
			return a <= float(b)
	return false


## "min..max", "min – max", "min—max", "min;max", "300-1000", "1.000-20.000" → [min, max] (texts; one may be empty: open);
## anything else [text, ""]. A minus before a number stays its sign ("-5-10" → ["-5", "10"], "-5--3" → ["-5", "-3"]).
static func _range_ends(text: String) -> Array:
	for sep: String in ["..", "…", "–", "—", ";", " - ", " bis ", " to "]:
		var at := text.find(sep)
		if at >= 0:
			return [text.substr(0, at).strip_edges(), text.substr(at + sep.length()).strip_edges()]
	if _rx_hyphen == null:
		_rx_hyphen = RegEx.create_from_string("(?<=\\d)\\s*-\\s*(?=-?\\d)")
	var m := _rx_hyphen.search(text)
	if m != null:
		return [text.substr(0, m.get_start()).strip_edges(), text.substr(m.get_end()).strip_edges()]
	return [text.strip_edges(), ""]


## The values of a field of a candidate page as plain strings (page ids for wiki refs, else the value).
static func _values_of(ctx: Ctx, p: Dictionary, key: String) -> Array:
	var t := WikiTpl.get_tpl(ctx.wid, Wiki.kind_of(p))
	var f := WikiTpl.find_field(t, key) if not t.is_empty() else {}
	var refs: Array = read(ctx, p, f) if not f.is_empty() else raw_refs(ctx, p, key)
	return refs.map(func(r: String) -> String: return r.substr(5) if r.begins_with("wiki/") else r.substr(r.find("/") + 1))


static func _cmp_opts(where: Array) -> Dictionary:
	var opts := {}
	var tags: Array = []
	for c: Dictionary in where:
		match str(c["op"]):
			"tag":
				tags.append(str(c["value"]).to_lower())
			"range":
				var v: Variant = c["value"]
				if v is Array and (v as Array).size() == 2:
					if str(v[0]) != "":
						opts["num_min"] = float(v[0])
					if str(v[1]) != "":
						opts["num_max"] = float(v[1])
			"source":
				opts["source"] = str(c["value"])
	if not tags.is_empty():
		opts["tags"] = tags
	return opts


static func _row_passes(row: Dictionary, where: Array) -> bool:
	var opts := _cmp_opts(where)
	for t: String in opts.get("tags", []):
		if not (row.get("tags", []) as Array).has(t):
			return false
	var num := float(row.get("num", 0.0))
	if opts.has("num_min") and num < float(opts["num_min"]) or opts.has("num_max") and num > float(opts["num_max"]):
		return false
	return not opts.has("source") or str(row.get("source", "")) == str(opts["source"])

# ================================================================ labels and defaults

## The name shown for a ref.
static func label_of(ctx: Ctx, ref: String) -> String:
	var kind := ref.get_slice("/", 0)
	var rest := ref.substr(kind.length() + 1)
	match kind:
		"wiki":
			var p := ctx.page_of(rest)
			return str(p["title"]) if not p.is_empty() else I18n.t("Missing page")
		"opt", "text", "date":
			return rest
		"tag":
			return "#" + rest
		"player":
			for p: Dictionary in Campaigns.list_players():
				if str(p["id"]) == rest:
					return _name(p)
		"campaign":
			for c: Dictionary in Campaigns.list_campaigns():
				if str(c["id"]) == rest:
					return _name(c)
		"session":
			if not ctx.cid.is_empty():
				for x: Dictionary in Campaigns.list_sessions(ctx.cid):
					if str(x["id"]) == rest:
						return _name(x)
		"weather":
			return CalendarWeather.label(rest)
		"marker":
			for m: Variant in Atlas.world_places(ctx.wid):
				if m is Dictionary and str(m.get("id", "")) == rest:
					return _name(m)
		_:
			if Compendium.TYPES.has(kind):
				var row := Compendium.get_row(rest)
				if not row.is_empty():
					return str(row["name"])
			elif Model.LIBRARY_KINDS.has(kind):
				var it: Dictionary = Library.get_item(rest)
				if not it.is_empty():
					return _name(it)
	return rest


## The default refs of a field for a new page ({} default = none).
static func default_refs(ctx: Ctx, field: Dictionary) -> Array:
	var d: Dictionary = field.get("default", {})
	if d.has("value"):
		var v: Variant = d["value"]
		return (v as Array).duplicate() if v is Array else [str(v)]
	if d.get("campaign", false) and not ctx.cid.is_empty():
		return ["campaign/" + ctx.cid]
	if d.get("session", false):
		var slog := _node("SessionLog")
		if slog != null:
			var live: Dictionary = slog.call("live")
			if not live.is_empty() and str(live.get("campaign_id", "")) == ctx.cid:
				return ["session/" + str(live["session_id"])]
		if not ctx.cid.is_empty():
			var ss := Campaigns.list_sessions(ctx.cid)
			if not ss.is_empty():
				return ["session/" + str(ss[-1]["id"])]
	return []
