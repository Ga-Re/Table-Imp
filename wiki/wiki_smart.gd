class_name WikiSmart
extends RefCounted
## Smart folders of the wiki (decided 21 Dec 2026): saved rules that collect the entries of ONE category ("NPCs in
## Neverwinter", "towns with more than 5,000 inhabitants"). They exist in every category, places included, and only ever
## collect pages of their own category. The rule dialog is WikiSmartEditor.
##
## Storage: the world file (Wiki.get_world / Wiki.save_world), key "smart_folders":
##   [{id, name, category (category id, WikiTpl.categories), icon ("" = DEFAULT_ICON), rules, sort ("az" | "recent"),
##     color ("" = the accent colour; only stored when set), campaigns ("current": the world + the current campaign, "all": the world + every campaign of the world), created,
##     missing (only when needed), origin (only on a carried copy)}]
##   in the order they were made (list() keeps it; an undone delete puts a folder back at its place).
##   missing: rule values that name a page or campaign this world does not have (a folder that came along with a template
##   from another world or a package) with their names, {value: {kind "page" | "campaign", title, tpl, cat}}: the dialog
##   and describe() show them as missing ("Grauenfels (missing in this world)"); as soon as the world has a page (same
##   title and template, else same category) or a campaign of that name, the folder uses it (_lazy) and stores it as a
##   normal ref. origin: what the folder was made from (carry_sources finds its copy again, even after it changed).
## Changes are saved with Wiki.save_world(): Wiki.bus().changed(world id) fires and Wiki.world_revision() counts up, so
## lists that already follow world changes (the wiki list's signature, the wiki view) refresh by themselves.
##
## Rules: a group {mode: "and" | "or", not: bool, items: [rule | group]} (groups nest up to MAX_DEPTH levels; the dialog
## offers two). A rule {field, op, value, not}:
##   field "template"   op is / is_not        value template key (or [keys])
##         "title"      op contains / is / starts                        value text
##         "words"      op contains           value text: every word in the title, short description or tags (like the
##                                            filter of the wiki list; "#tag" words too)
##         "text"       op contains           value text (the page text; players' view: without the GM parts)
##         "tag"        op has                value tag (without "#")
##         "scope"      op is                 value "world" | "campaign" (any) | "current" | "campaign/<id>" | {"campaign": true}
##         "known"      op is                 value "unknown" | "rumour" | "known" | "heard" (known or rumour) — what the
##                                            players of the CURRENT campaign know
##         "position"   op within             value refs: the entry itself lies / lives in one of the pages, any depth
##                                            (WikiSource.POSITION keys; the page itself does not count)
##         "f:<key>"    a field of the category's templates; the ops by field type (ops_for):
##                      number    eq ne gt ge lt le between empty not_empty   value number ([min, max] for between; "" = open)
##                      text, longtext   contains is empty not_empty           value text
##                      select    is is_not empty not_empty, within when a source is the wiki   value refs (WikiSource:
##                                "wiki/<id>", "opt/<value>", "campaign/<id>" …; several = any of them) or {"campaign": true}
##                      scale     eq gt lt (ge le ne) empty not_empty         value a key of WikiTplStd.SCALE
##                      checklist has_item all_done empty not_empty           value text (has_item)
##                      wares     has_item empty not_empty                    value text
##   The only living value is the current campaign ({"campaign": true}, scope "current", "known"): without a current
##   campaign nothing is in it and the players know nothing. Numbers are read tolerantly from text ("ca. 12.000" → 12000,
##   number_of = WikiMigrate.parse_number, the one number reader of the app), so rules work on text fields and number
##   fields alike. A rule whose value is still empty does not filter (nor does an empty group).
##
## Players' view (players_cid): a folder only ever shows entries that campaign knows, and its rules only see what those
## players can read (Ctx); shown() leaves out folders that show nothing there.
##
## Evaluation: pages() (cached until a note, a world file or what the players know changes) · count() · matches().
## Used by: the wiki list (WikiList: rows, gallery / print / export, "Save the current filter as a smart folder …"), ⌘K
## (WikiQuick.folder_rows), the wiki panel in Play (PlayWikiPanel.fill_smart), the folder card over the map
## (WikiCardHost.open_folder), select fields (WikiSource kind "smart"; templates copied to another world or shipped in a
## package take their folders along: export_def / carry_sources) – each with pages() for its campaign; search() finds
## folders by name; describe() is the tooltip text (the GM's: it names the rules' fields and values).
## In another world: a template copied there (WikiTpl.copy_to_world) or brought by a package (PkgTemplates) takes its
## smart sources' folders along (carry_sources): the pages and campaigns the rules name follow — by the ids a package
## import made (PkgTemplates.finish → settle), else by name; what has no match stays named (missing); a category the
## world lacks is carried along. report_text() is the GM's message about what could not be matched.

const KEY := "smart_folders"
const SORTS := ["az", "recent"]
const DEFAULT_ICON := "wand-sparkles"
const MAX_DEPTH := 4
const MAX_NAME := 80
## Fields every category has (besides the fields of its templates, "f:<key>").
const BASE_FIELDS := ["template", "title", "words", "text", "tag", "scope", "known", "position"]
const BASE_LABELS := {"template": "Template", "title": "Title", "words": "Name, short description or tag", "text": "Text of the entry",
	"tag": "Tag##smart", "scope": "Applies to", "known": "Players' knowledge", "position": "Lies / lives in"}
const OP_LABELS := {"is": "is", "is_not": "is not", "contains": "contains", "starts": "starts with", "has": "has the tag",
	"within": "lies in (any depth)", "empty": "is empty", "not_empty": "is filled in", "eq": "=", "ne": "≠", "gt": ">", "ge": "≥",
	"lt": "<", "le": "≤", "between": "between", "has_item": "has an item", "all_done": "all ticked"}
## Ops that need no value.
const NO_VALUE := ["empty", "not_empty", "all_done"]
const KNOWN_VALUES := ["known", "heard", "rumour", "unknown"]
const KNOWN_LABELS := {"known": "Known##wiki", "heard": "Known or rumour", "rumour": "Rumour", "unknown": "Unknown##wiki"}
const SCOPE_LABELS := {"world": "World", "campaign": "Any campaign", "current": "Current campaign"}
const MAX_CACHE := 200

static var _cache: Dictionary = {}       # key -> [stamp, pages]
static var _rev := 0                     # counts Wiki.bus().changed (knowledge, world and page changes)
static var _watching := false

# ================================================================ evaluation context

## What the rules are checked against: the world, the current campaign (cid), the folder's category and caches for one
## evaluation (templates, reverse relations, texts). The players' view (pcid = that campaign): rules see only what those
## players can read (wiki_page.gd / Wiki.players_md / WikiPrint): a page they only heard of has its title, template and
## what they heard (Wiki.rumour) as its text, nothing else; of a known page the fields not for the GM and not held
## back, the text sections of its visible tabs that are not held back, without the GM parts; links only to pages they
## know or heard of ("lies in" too).
class Ctx extends WikiSource.Ctx:
	var cat := ""
	var cat_keys: Array = []
	var players := false
	var pcid := ""
	var _tpls: Dictionary = {}
	var _fdefs: Dictionary = {}
	var _reverse: Dictionary = {}
	var _bodies: Dictionary = {}
	var _states: Dictionary = {}
	var _held: Dictionary = {}
	var _open: Dictionary = {}

	func _init(world_id: String, campaign_id: String = "", category: String = "", players_cid: String = "") -> void:
		super(world_id, campaign_id)
		cat = category
		pcid = players_cid
		players = not players_cid.is_empty()
		cat_keys = WikiSmart.category_templates(world_id, category)

	func tpl_of(key: String) -> Dictionary:
		if not _tpls.has(key):
			_tpls[key] = WikiTpl.get_tpl(wid, key)
		return _tpls[key]

	## The field of the page's template ({} = its template has none).
	func field_of(p: Dictionary, key: String) -> Dictionary:
		var kind := Wiki.kind_of(p)
		var ck := kind + "|" + key
		if not _fdefs.has(ck):
			var t := tpl_of(kind)
			_fdefs[ck] = WikiTpl.find_field(t, key) if not t.is_empty() else {}
		return _fdefs[ck]

	## The field "key" of the category's templates ({} = none of them has it).
	func cat_field(key: String) -> Dictionary:
		var ck := "*|" + key
		if not _fdefs.has(ck):
			_fdefs[ck] = WikiSmart.field_def(wid, cat, "f:" + key)
		return _fdefs[ck]

	## What the players of the view know of a page: unknown | rumour | known (the GM's view: known).
	func state(id: String) -> String:
		if not players:
			return "known"
		if not _states.has(id):
			_states[id] = Wiki.known(pcid, id)
		return _states[id]

	func _held_of(id: String) -> Array:
		if not _held.has(id):
			_held[id] = Wiki.held(pcid, id)
		return _held[id]

	## The section keys of a known page the players can read (visible tabs not held back, sections not held back).
	func _readable(p: Dictionary) -> Dictionary:
		var id := str(p["id"])
		if not _open.has(id):
			var out := {}
			var t := tpl_of(Wiki.kind_of(p))
			if t.has("tabs") and t.has("sections"):
				var held := _held_of(id)
				for tab: Array in WikiTpl.visible_tabs(t, WikiSections.hidden_tabs(p)):
					if held.has("tab:" + str(tab[0])):
						continue
					for skey: String in WikiTpl.sections_in(t, str(tab[0])):
						if skey != "secret" and not held.has(skey):
							out[skey] = true
			_open[id] = out
		return _open[id]

	## Is the field `key` of page p out of the players' sight? Never for the GM. For the players: on a page they do not
	## know (well), a field for the GM, one held back, a text section in a held back or hidden tab.
	func hidden(p: Dictionary, key: String) -> bool:
		if not players:
			return false
		var id := str(p["id"])
		if state(id) != "known" or _held_of(id).has("f:" + key):
			return true
		var f := field_of(p, key)
		if bool(f.get("gm", false)):
			return true
		if WikiTplStd.SECTION_TYPES.has(str(f.get("type", ""))):
			return not _readable(p).has("f:" + key)
		return false

	## The value of a field as the view sees it ("" = hidden).
	func value(p: Dictionary, key: String) -> Variant:
		if hidden(p, key):
			return ""
		return WorldFactions.standing(cid, p) if key == WorldFactions.FIELD else Wiki.field(p, key)

	## The page's tags as the view sees them (the players: only of a known page).
	func tags_of(p: Dictionary) -> Array:
		if players and state(str(p["id"])) != "known":
			return []
		return p.get("tags", []) if p.get("tags") is Array else []

	## Players' view: a page lies in what a known page says it lies in (fields they see), and only pages they know or
	## heard of count.
	func parents(id: String) -> Array:
		if not players:
			return super.parents(id)
		if _parents.has(id):
			return _parents[id]
		var out: Array = []
		var p := page_of(id)
		if not p.is_empty() and state(id) == "known":
			for key: String in WikiSource.POSITION:
				if hidden(p, key):
					continue
				for ref: String in WikiSource.raw_refs(self, p, key):
					if ref.begins_with("wiki/") and not out.has(ref.substr(5)) and state(ref.substr(5)) != "unknown":
						out.append(ref.substr(5))
		_parents[id] = out
		return out

	## The refs of a select field of a page (reverse fields: the pages that name it with the relation). Players' view:
	## [] when the field is hidden, links only to pages they know or heard of, reverse links only from known pages that
	## show the relation.
	func refs_of(p: Dictionary, key: String, f: Dictionary) -> Array:
		if hidden(p, key):
			return []
		var rel := str(f.get("rel", ""))
		var out: Array
		if bool(f.get("reverse", false)) and not rel.is_empty():
			if not _reverse.has(rel):
				var idx := {}
				for q: Dictionary in pages():
					if players and hidden(q, rel):
						continue
					for r: String in WikiSource.raw_refs(self, q, rel):
						if r.begins_with("wiki/"):
							if not idx.has(r.substr(5)):
								idx[r.substr(5)] = []
							(idx[r.substr(5)] as Array).append("wiki/" + str(q["id"]))
				_reverse[rel] = idx
			out = ((_reverse[rel] as Dictionary).get(str(p["id"]), []) as Array).duplicate()
		elif f.is_empty():
			out = WikiSource.raw_refs(self, p, key)
		else:
			out = WikiSource.raw_refs(self, p, rel if not rel.is_empty() else key)
		if players:
			out = out.filter(func(r: String) -> bool: return not r.begins_with("wiki/") or state(r.substr(5)) != "unknown")
		return out

	## The page text (players' view: what they may read — Wiki.players_md without the GM parts; what they heard of a
	## rumour).
	func body(p: Dictionary) -> String:
		var id := str(p["id"])
		if not _bodies.has(id):
			if not players:
				_bodies[id] = WikiText.body_of(p)
			else:
				match state(id):
					"known":
						var n := p.duplicate()
						n["body"] = WikiText.body_of(p)
						_bodies[id] = Wiki.strip_gm(Wiki.players_md(pcid, n))
					"rumour":
						_bodies[id] = Wiki.rumour(pcid, id)
					_:
						_bodies[id] = ""
		return _bodies[id]

	## The text of a long text / checklist / wares field (its section of the page text; players' view: "" when hidden).
	func section(p: Dictionary, key: String) -> String:
		if hidden(p, key):
			return ""
		var t := tpl_of(Wiki.kind_of(p))
		var text := WikiSections.get_text(WikiText.body_of(p), "f:" + key, t)
		return Wiki.strip_gm(text) if players else text


## cid: the current campaign (living values); players_cid: the players' view of that campaign ("" = the GM's).
static func context(wid: String, cid: String = "", players_cid: String = "", category: String = "") -> Ctx:
	return Ctx.new(wid, cid if not cid.is_empty() else players_cid, category, players_cid)

# ================================================================ storage

## The stored list of the world dictionary w (made when missing; change it, then Wiki.save_world(w)).
static func _store(w: Dictionary) -> Array:
	if w.is_empty():
		return []
	if not (w.get(KEY) is Array):
		w[KEY] = []
	return w[KEY]


## The smart folders of a world (cat_id "" = all), as copies, in the order they were made. A folder whose category was
## deleted is only listed with cat_id "" (and finds nothing).
static func list(wid: String, cat_id: String = "") -> Array:
	var out: Array = []
	for f: Variant in _store(Wiki.get_world(wid)):
		if f is Dictionary and (cat_id.is_empty() or str((f as Dictionary).get("category", "")) == cat_id):
			out.append(clean(f))
	return out


## Folders whose name contains the query (⌘K), as copies.
static func search(wid: String, query: String = "") -> Array:
	var q := query.strip_edges().to_lower()
	return list(wid).filter(func(f: Dictionary) -> bool: return q.is_empty() or str(f["name"]).to_lower().contains(q))


static func get_folder(wid: String, id: String) -> Dictionary:
	if id.is_empty():
		return {}
	for f: Variant in _store(Wiki.get_world(wid)):
		if f is Dictionary and str((f as Dictionary).get("id", "")) == id:
			return clean(f)
	return {}


## Store a folder (new: an id and "created" are given). The category must be one of the world ({} = not saved).
## A folder that is not stored yet goes to the end, or to index `at` (also folder.at, as delete_folder() gives it: an
## undone delete puts the folder back at its place). Returns the stored copy.
static func save_folder(wid: String, folder: Dictionary, at: int = -1) -> Dictionary:
	var w := Wiki.get_world(wid)
	var f := clean(folder)
	var pos := at
	if pos < 0 and (folder.get("at") is int or folder.get("at") is float):
		pos = int(folder["at"])
	if w.is_empty() or not _category_ids(wid).has(str(f["category"])):
		return {}
	if str(f["id"]).is_empty():
		f["id"] = Store.new_id()
	if str(f["created"]).is_empty():
		f["created"] = Store.now_iso()
	if str(f["name"]).is_empty():
		f["name"] = I18n.t("Smart folder")
	var store := _store(w)
	var have := _index(store, str(f["id"]))
	if have >= 0:
		store[have] = f
	elif pos >= 0:
		store.insert(mini(pos, store.size()), f)
	else:
		store.append(f)
	Wiki.save_world(w)
	return f.duplicate(true)


## Removes a folder. Returns it with "at" (its index) for undo: save_folder(wid, gone) puts it back with the same id at
## the same place. {} = unknown.
static func delete_folder(wid: String, id: String) -> Dictionary:
	var w := Wiki.get_world(wid)
	var store := _store(w)
	var at := _index(store, id)
	if at < 0:
		return {}
	var gone := clean(store[at])
	store.remove_at(at)
	Wiki.save_world(w)
	gone["at"] = at
	return gone


## "Copy of …" right after the original. Returns the copy ({} = unknown).
static func duplicate_folder(wid: String, id: String) -> Dictionary:
	var w := Wiki.get_world(wid)
	var store := _store(w)
	var at := _index(store, id)
	if at < 0:
		return {}
	var f := clean(store[at])
	f["id"] = Store.new_id()
	f["created"] = Store.now_iso()
	f["name"] = _name(I18n.t("Copy of %s") % str(f["name"]))
	f.erase("origin")                    # the GM's own folder: a carried template does not take it for its copy
	store.insert(at + 1, f)
	Wiki.save_world(w)
	return f.duplicate(true)


static func rename(wid: String, id: String, name: String) -> bool:
	var w := Wiki.get_world(wid)
	var store := _store(w)
	var at := _index(store, id)
	var n := _name(name)
	if at < 0 or n.is_empty():
		return false
	if str((store[at] as Dictionary).get("name", "")) == n:
		return true
	store[at]["name"] = n
	Wiki.save_world(w)
	return true


static func icon_of(folder: Dictionary) -> String:
	var i := str(folder.get("icon", ""))
	return i if not i.is_empty() else DEFAULT_ICON


static func color_of(folder: Dictionary) -> Color:
	return WikiLook.color_or(folder.get("color", ""), AppTheme.ACCENT)


static func set_look(wid: String, id: String, icon: String, color: String) -> void:
	var f := get_folder(wid, id)
	if not f.is_empty():
		f["icon"] = icon
		f["color"] = color
		save_folder(wid, f)


static func _index(store: Array, id: String) -> int:
	for i in store.size():
		if store[i] is Dictionary and str((store[i] as Dictionary).get("id", "")) == id:
			return i
	return -1


static func _name(s: Variant) -> String:
	return str(s).replace("\n", " ").replace("\t", " ").strip_edges().left(MAX_NAME)

# ================================================================ cleaning

## A clean copy of a folder (unknown keys dropped, rules checked; missing only for values the rules still have).
static func clean(f: Variant) -> Dictionary:
	var d: Dictionary = f if f is Dictionary else {}
	var sort := str(d.get("sort", "az"))
	var out := {"id": str(d.get("id", "")).strip_edges(), "name": _name(d.get("name", "")), "category": str(d.get("category", "")).strip_edges(),
		"icon": str(d.get("icon", "")).strip_edges(), "rules": clean_group(d.get("rules", {})), "sort": sort if SORTS.has(sort) else "az",
		"campaigns": "all" if str(d.get("campaigns", "")) == "all" else "current", "created": str(d.get("created", ""))}
	if not WikiLook.clean_color(d.get("color", "")).is_empty():
		out["color"] = str(d["color"])
	if d.get("missing") is Dictionary and not (d["missing"] as Dictionary).is_empty():
		var miss := _clean_missing(d["missing"], out["rules"])
		if not miss.is_empty():
			out["missing"] = miss
	if not str(d.get("origin", "")).strip_edges().is_empty():
		out["origin"] = str(d["origin"]).strip_edges()
	return out


## The names of values the rules still have that are missing ({value: {kind, title, tpl, cat}}; a value the GM removed or
## changed no longer misses).
static func _clean_missing(m: Dictionary, rules: Dictionary) -> Dictionary:
	var have := {}
	_all_values(rules, have)
	var out := {}
	for k: Variant in m:
		var n: Variant = m[k]
		if not have.has(str(k)) or not (n is Dictionary) or str((n as Dictionary).get("title", "")).strip_edges().is_empty():
			continue
		var nd: Dictionary = n
		out[str(k)] = {"kind": "campaign" if str(nd.get("kind", "")) == "campaign" else "page", "title": str(nd["title"]).strip_edges(),
			"tpl": str(nd.get("tpl", "")), "cat": str(nd.get("cat", ""))}
	return out


## Every string value of the rules (any depth) as keys of out.
static func _all_values(g: Dictionary, out: Dictionary) -> void:
	for it: Variant in g.get("items", []):
		if not (it is Dictionary):
			continue
		var r: Dictionary = it
		if r.has("items"):
			_all_values(r, out)
		elif r.get("value") is Array:
			for x: Variant in r["value"]:
				out[str(x)] = true
		elif r.get("value") is String:
			out[str(r["value"])] = true


static func clean_group(g: Variant, depth: int = 0) -> Dictionary:
	var d: Dictionary = g if g is Dictionary else {}
	var items: Array = []
	for it: Variant in (d.get("items") if d.get("items") is Array else []):
		if not (it is Dictionary):
			continue
		if (it as Dictionary).has("items"):
			if depth + 1 < MAX_DEPTH:
				items.append(clean_group(it, depth + 1))
		elif not str((it as Dictionary).get("field", "")).is_empty():
			items.append(clean_rule(it))
	return {"mode": "or" if str(d.get("mode", "and")) == "or" else "and", "not": bool(d.get("not", false)), "items": items}


static func clean_rule(r: Dictionary) -> Dictionary:
	return {"field": str(r.get("field", "")).strip_edges(), "op": str(r.get("op", "")).strip_edges(), "value": _clean_value(r.get("value", "")),
		"not": bool(r.get("not", false))}


static func _clean_value(v: Variant) -> Variant:
	if v is Dictionary:
		return {"campaign": true} if bool((v as Dictionary).get("campaign", false)) else ""
	if v is Array:
		var out: Array = []
		for x: Variant in v:
			if x is int or x is float:
				out.append(x)
			elif x != null:
				out.append(str(x))
		return out
	if v is int or v is float or v is bool:
		return v
	return str(v) if v != null else ""


static func _category_ids(wid: String) -> Array:
	return WikiTpl.categories(wid).map(func(c: Dictionary) -> String: return str(c["id"]))


## The template keys of a category ([] = unknown category).
static func category_templates(wid: String, cat_id: String) -> Array:
	for c: Dictionary in WikiTpl.categories(wid):
		if str(c["id"]) == cat_id:
			return (c["templates"] as Array).duplicate()
	return []


static func category_label(wid: String, cat_id: String) -> String:
	for c: Dictionary in WikiTpl.categories(wid):
		if str(c["id"]) == cat_id:
			return I18n.t(str(c["label"]))
	return cat_id

# ================================================================ pages of a folder

## The pages of a smart folder (an id or a folder / draft dictionary), sorted by the folder's sort: only pages of its
## category and only those the wiki list shows — the world and the current campaign cid (cid "", all_campaigns or the
## folder's campaigns "all": every campaign of the world); players_cid: the players' view, only what that campaign
## knows (nothing of other campaigns), rules checked against what those players can read. The current campaign of the
## rules is cid (or players_cid). Light page entries like Wiki.pages() (never change them). Cached until a note, a world
## file or what the players know changes.
static func pages(wid: String, folder_or_id: Variant, cid: String, players_cid: String = "", all_campaigns: bool = false) -> Array:
	var f: Dictionary = get_folder(wid, str(folder_or_id)) if folder_or_id is String else clean(folder_or_id)
	if f.is_empty() or wid.is_empty():
		return []
	_watch()
	f = _lazy(wid, f)                     # values of another world that this world has by now
	var cur := cid if not cid.is_empty() else players_cid
	var every := all_campaigns or str(f["campaigns"]) == "all"
	var ck := "%s|%s|%s|%s|%s|%s" % [App.workspace, wid, cid, players_cid, every, JSON.stringify([f["category"], f["rules"], f["sort"]])]
	var stamp := "%d|%d|%d" % [Wiki.revision(), Wiki.world_revision(), _rev]
	var know := players_cid if not players_cid.is_empty() else (cur if _uses_known(f["rules"]) else "")
	if not know.is_empty():
		stamp += "|%d" % Wiki.known_map(know).hash()
	var hit: Array = _cache.get(ck, [])
	if not hit.is_empty() and str(hit[0]) == stamp:
		return (hit[1] as Array).duplicate()
	var ctx := Ctx.new(wid, cur, str(f["category"]), players_cid)
	var out: Array = []
	if not ctx.cat_keys.is_empty():
		var keys := {}
		for k: String in ctx.cat_keys:
			keys[k] = true
		for p: Dictionary in ctx.pages():
			if not keys.has(Wiki.kind_of(p)):
				continue
			var pc := str(p.get("campaign", ""))
			if not cid.is_empty() and not every and not pc.is_empty() and pc != cid:
				continue
			if not players_cid.is_empty():
				if not pc.is_empty() and pc != players_cid:
					continue
				if Wiki.known(players_cid, str(p["id"])) == "unknown":
					continue
			if matches(ctx, p, f["rules"]):
				out.append(p)
	if str(f["sort"]) == "recent":
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var ma := int(a.get("mtime", 0))
			var mb := int(b.get("mtime", 0))
			return ma > mb if ma != mb else str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	else:
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	if _cache.size() >= MAX_CACHE:
		_cache.clear()
	_cache[ck] = [stamp, out]
	return out.duplicate()


static func count(wid: String, folder_or_id: Variant, cid: String, players_cid: String = "", all_campaigns: bool = false) -> int:
	return pages(wid, folder_or_id, cid, players_cid, all_campaigns).size()


## The smart folders of a category as a list shows them: every one for the GM; in the players' view (players_cid) only
## those that show at least one entry (a folder of only unknown entries, or none, would tell the players something).
static func shown(wid: String, cat_id: String, cid: String, players_cid: String = "", all_campaigns: bool = false) -> Array:
	var out := list(wid, cat_id)
	if players_cid.is_empty():
		return out
	return out.filter(func(f: Dictionary) -> bool: return count(wid, f, cid, players_cid, all_campaigns) > 0)


## Forget every cached result (tests; normally the revisions do it).
static func forget() -> void:
	_cache.clear()


static func _watch() -> void:
	if _watching:
		return
	_watching = true
	Wiki.bus().changed.connect(_on_changed)


static func _on_changed(_wid: String) -> void:
	_rev += 1


static func _uses_known(g: Dictionary) -> bool:
	for it: Dictionary in g.get("items", []):
		if it.has("items"):
			if _uses_known(it):
				return true
		elif str(it.get("field", "")) == "known":
			return true
	return false

# ================================================================ matching

## Does the page pass the rules (a group)? ctx: context() / Ctx.new() with the folder's category.
static func matches(ctx: Ctx, p: Dictionary, rules: Dictionary) -> bool:
	var r: Variant = _group(ctx, p, rules)
	return r == null or bool(r)


## true / false, null = nothing in the group filters.
static func _group(ctx: Ctx, p: Dictionary, g: Dictionary) -> Variant:
	var any := str(g.get("mode", "and")) == "or"
	var counted := false
	var res := not any
	for it: Variant in g.get("items", []):
		if not (it is Dictionary):
			continue
		var r: Variant = _group(ctx, p, it) if (it as Dictionary).has("items") else _rule(ctx, p, it)
		if r == null:
			continue
		counted = true
		if any and bool(r):
			res = true
			break
		if not any and not bool(r):
			res = false
			break
	if not counted:
		return null
	return res != bool(g.get("not", false))


static func _rule(ctx: Ctx, p: Dictionary, r: Dictionary) -> Variant:
	var op := str(r.get("op", ""))
	var value: Variant = r.get("value", "")
	if not NO_VALUE.has(op) and is_blank(value, op):
		return null
	var hit: Variant = _check(ctx, p, str(r.get("field", "")), op, value)
	if hit == null:
		return null
	return bool(hit) != bool(r.get("not", false))


## A value that does not filter yet (nothing chosen or typed in).
static func is_blank(value: Variant, op: String = "") -> bool:
	if value == null:
		return true
	if value is Dictionary:
		return not bool((value as Dictionary).get("campaign", false))
	if value is Array:
		if op == "between":
			return (value as Array).size() < 2 or (number_of(value[0]) == null and number_of(value[1]) == null)
		return (value as Array).is_empty()
	if value is String:
		return (value as String).strip_edges().is_empty()
	return false


static func _strings(v: Variant) -> Array:
	var out: Array = []
	for x: Variant in (v if v is Array else [v]):
		var s := str(x).strip_edges()
		if not s.is_empty():
			out.append(s)
	return out


static func _check(ctx: Ctx, p: Dictionary, field: String, op: String, value: Variant) -> Variant:
	match field:
		"template":
			var hit := _strings(value).has(Wiki.kind_of(p))
			return hit if op != "is_not" else not hit
		"title":
			return _text_op(str(p.get("title", "")), op, value)
		"words":
			var hay := (str(p.get("title", "")) + " " + str(ctx.value(p, "summary")) + " " + " ".join(PackedStringArray(ctx.tags_of(p).map(
				func(t: Variant) -> String: return "#" + str(t))))).to_lower()
			for w in str(value).to_lower().split(" ", false):
				if not hay.contains(w):
					return false
			return true
		"text":
			return _text_op(ctx.body(p), "contains" if op.is_empty() else op, value)
		"tag":
			var want := str(value).strip_edges().trim_prefix("#").to_lower()
			return ctx.tags_of(p).any(func(t: Variant) -> bool: return str(t).strip_edges().to_lower() == want)
		"scope":
			return _scope(ctx, p, value)
		"known":
			var kc := ctx.pcid if ctx.players else ctx.cid
			var state := Wiki.known(kc, str(p["id"])) if not kc.is_empty() else "unknown"
			var v := str(value)
			if v == "heard":
				return state != "unknown"
			return state == v if Wiki.STATES.has(v) else null
		"position":
			var want := _wanted(ctx, value)
			for a: String in ctx.ancestors(str(p["id"])):
				if want.has(a) or want.has("wiki/" + a):
					return true
			return false
	if field.begins_with("f:"):
		return _field_check(ctx, p, field.substr(2), op, value)
	return null


static func _scope(ctx: Ctx, p: Dictionary, value: Variant) -> Variant:
	var pc := str(p.get("campaign", ""))
	var v := "current" if value is Dictionary else str(value)
	match v:
		"world":
			return pc.is_empty()
		"campaign":
			return not pc.is_empty()
		"current":
			return not ctx.cid.is_empty() and pc == ctx.cid
	if v.begins_with("campaign/"):
		return pc == v.substr(9)
	return null


## The values a rule compares with (refs and plain values); {"campaign": true} = the current campaign ([] without one).
static func _wanted(ctx: Ctx, value: Variant) -> Array:
	if value is Dictionary:
		return ["campaign/" + ctx.cid, ctx.cid] if bool((value as Dictionary).get("campaign", false)) and not ctx.cid.is_empty() else []
	return _strings(value)


static func _ref_hit(ref: String, want: Array) -> bool:
	return want.has(ref) or want.has(ref.substr(ref.find("/") + 1))


static func _text_op(have: String, op: String, value: Variant) -> Variant:
	var h := have.strip_edges().to_lower()
	var v := str(value).strip_edges().to_lower()
	match op:
		"contains":
			return h.contains(v)
		"is":
			return h == v
		"is_not":
			return h != v
		"starts":
			return h.begins_with(v)
		"empty":
			return h.is_empty()
		"not_empty":
			return not h.is_empty()
	return null


static func _field_check(ctx: Ctx, p: Dictionary, key: String, op: String, value: Variant) -> Variant:
	var f := ctx.field_of(p, key)
	var type := str(f.get("type", ""))
	if type.is_empty():                   # the page's template has no such field: the category's type, else a guess
		type = str(ctx.cat_field(key).get("type", ""))
	if type.is_empty():
		var raw: Variant = ctx.value(p, key)
		type = "select" if op == "within" or value is Array or value is Dictionary or raw is Array or str(raw).begins_with("[[") \
			or (p.get("extra", {}) as Dictionary).has(WikiSource.REF_PREFIX + key) else "text"
	match op:
		"empty", "not_empty":
			var has: bool
			match type:
				"select":
					has = not ctx.refs_of(p, key, f).is_empty()
				"longtext", "checklist", "wares":
					has = not ctx.section(p, key).strip_edges().is_empty()
				_:
					has = not str(ctx.value(p, key)).strip_edges().is_empty()
			return has == (op == "not_empty")
		"eq", "ne", "gt", "ge", "lt", "le", "between":
			if type == "scale":
				var i := WorldFactions.index(ctx.wid, str(ctx.value(p, key)))
				var j := WorldFactions.index(ctx.wid, str(value))
				if j < 0:
					return null
				return i >= 0 and _compare(float(i), op, float(j))
			var n: Variant = number_of(ctx.value(p, key))
			if op == "between":
				var lo: Variant = number_of(value[0]) if value is Array and (value as Array).size() > 0 else null
				var hi: Variant = number_of(value[1]) if value is Array and (value as Array).size() > 1 else null
				return n != null and (lo == null or float(n) >= float(lo)) and (hi == null or float(n) <= float(hi))
			var want: Variant = number_of(value)
			if want == null:
				return null
			return n != null and _compare(float(n), op, float(want))
		"has_item", "all_done":
			var md := ctx.section(p, key)
			if type == "wares":
				var rows := WikiSections.wares(md)
				if op == "all_done":
					return null
				var w := str(value).strip_edges().to_lower()
				return rows.any(func(row: Dictionary) -> bool: return str(row["item"]).to_lower().contains(w))
			var items := WikiSections.checklist(md)
			if op == "all_done":
				return not items.is_empty() and items.all(func(it: Dictionary) -> bool: return bool(it["done"]))
			var t := str(value).strip_edges().to_lower()
			return items.any(func(it: Dictionary) -> bool: return str(it["text"]).to_lower().contains(t))
	if type == "select":
		match op:
			"is", "is_not", "within":
				var want := _wanted(ctx, value)
				var hit := false
				for r: String in ctx.refs_of(p, key, f):
					if _ref_hit(r, want):
						hit = true
					elif op == "within" and r.begins_with("wiki/"):
						hit = ctx.ancestors(r.substr(5)).any(func(a: String) -> bool: return want.has(a) or want.has("wiki/" + a))
					if hit:
						break
				return hit if op != "is_not" else not hit
			"contains":
				var labels := ctx.refs_of(p, key, f).map(func(r: String) -> String: return WikiSource.label_of(ctx, r))
				return _text_op(" ".join(PackedStringArray(labels)), "contains", value)
		return null
	var text := ctx.section(p, key) if type in ["longtext", "checklist", "wares"] else str(ctx.value(p, key))
	return _text_op(text, op, value)


static func _compare(a: float, op: String, b: float) -> bool:
	match op:
		"eq":
			return is_equal_approx(a, b)
		"ne":
			return not is_equal_approx(a, b)
		"gt":
			return a > b
		"ge":
			return a >= b or is_equal_approx(a, b)
		"lt":
			return a < b
		"le":
			return a <= b or is_equal_approx(a, b)
	return false

# ================================================================ numbers

## The first number in a value, read tolerantly: numbers stay, text gives its first number ("ca. 12.000" → 12000,
## "12,000" → 12000, "2,75" → 2.75, "1.500.000 (estimate)" → 1500000, "1'200" → 1200, "1,2 Mio." → 1200000). The reading
## is WikiMigrate.parse_number's (the one number reader of the app: the population conversion, the number fields and
## the rules agree). null = none.
static func number_of(v: Variant) -> Variant:
	if v is int or v is float:
		return float(v)
	if v == null or v is bool or v is Dictionary:
		return null
	if v is Array:
		return number_of(v[0]) if not (v as Array).is_empty() else null
	var parsed: Variant = WikiMigrate.parse_number(str(v))
	var n: Variant = (parsed as Dictionary).get("value") if parsed is Dictionary else null
	return float(n) if n is int or n is float else null

# ================================================================ fields and ops (for the dialog)

## [{key, label, type}] a rule of the category can look at: the base fields, then the fields of its templates (a key
## used by several templates once, with the first one's label and type). type: "base" for the base fields.
static func fields(wid: String, cat_id: String) -> Array:
	var out: Array = []
	for k: String in BASE_FIELDS:
		out.append({"key": k, "label": I18n.t(BASE_LABELS[k]), "type": "base"})
	var seen := {}
	for tk: String in category_templates(wid, cat_id):
		var t := WikiTpl.get_tpl(wid, tk)
		for f: Dictionary in t.get("fields", []):
			var key := str(f["key"])
			if seen.has(key):
				continue
			seen[key] = true
			out.append({"key": "f:" + key, "label": I18n.t(str(f["label"])), "type": str(f["type"])})
	return out


## The field of the category's templates behind "f:<key>" ({} = none).
static func field_def(wid: String, cat_id: String, field: String) -> Dictionary:
	if not field.begins_with("f:"):
		return {}
	for tk: String in category_templates(wid, cat_id):
		var f := WikiTpl.find_field(WikiTpl.get_tpl(wid, tk), field.substr(2))
		if not f.is_empty():
			return f
	return {}


static func field_label(wid: String, cat_id: String, field: String) -> String:
	if BASE_LABELS.has(field):
		return I18n.t(BASE_LABELS[field])
	var f := field_def(wid, cat_id, field)
	return I18n.t(str(f["label"])) if not f.is_empty() else field.trim_prefix("f:")


static func _has_source(f: Dictionary, kind: String) -> bool:
	return (f.get("sources", []) as Array).any(func(s: Variant) -> bool: return s is Dictionary and str(s.get("kind", "")) == kind)


## The ops a rule on the field offers, in order.
static func ops_for(wid: String, cat_id: String, field: String) -> Array:
	match field:
		"template":
			return ["is", "is_not"]
		"title":
			return ["contains", "is", "starts"]
		"words", "text":
			return ["contains"]
		"tag":
			return ["has"]
		"scope", "known":
			return ["is"]
		"position":
			return ["within"]
	var f := field_def(wid, cat_id, field)
	match str(f.get("type", "text")):
		"number":
			return ["eq", "ne", "gt", "ge", "lt", "le", "between", "empty", "not_empty"]
		"select":
			var ops: Array = ["is", "is_not"]
			# a wiki or smart folder source stores page refs: "lies in" works on them like on a relation
			if _has_source(f, "wiki") or _has_source(f, "smart") or not str(f.get("rel", "")).is_empty():
				ops.append("within")
			return ops + ["empty", "not_empty"]
		"scale":
			return ["eq", "gt", "lt", "empty", "not_empty"]
		"checklist":
			return ["has_item", "all_done", "empty", "not_empty"]
		"wares":
			return ["has_item", "empty", "not_empty"]
	return ["contains", "is", "empty", "not_empty"]


static func op_label(op: String) -> String:
	return I18n.t(str(OP_LABELS.get(op, op)))


## What the value of a rule is edited with: none · text · number · range · template · tag · scope · known · scale · ref
## (a picker of the field's candidates; WikiSmartEditor).
static func value_kind(wid: String, cat_id: String, field: String, op: String) -> String:
	if NO_VALUE.has(op):
		return "none"
	match field:
		"template", "tag", "scope", "known":
			return field
		"position":
			return "ref"
		"title", "words", "text":
			return "text"
	var type := str(field_def(wid, cat_id, field).get("type", "text"))
	if op == "between":
		return "range"
	if op in ["eq", "ne", "gt", "ge", "lt", "le"]:
		return "scale" if type == "scale" else "number"
	if type == "select" and op in ["is", "is_not", "within"]:
		return "ref"
	return "text"


## The first value of a new rule (or of one whose field / op changed).
static func default_value(wid: String, cat_id: String, field: String, op: String) -> Variant:
	match value_kind(wid, cat_id, field, op):
		"template":
			var keys := category_templates(wid, cat_id)
			return str(keys[0]) if not keys.is_empty() else ""
		"scope":
			return "current"
		"known":
			return "known"
		"scale":
			return "neutral"
		"ref":
			return []
		"range":
			return ["", ""]
	return ""


## Can the rule's value be the current campaign (a select field with campaigns as a source)?
static func offers_campaign(wid: String, cat_id: String, field: String) -> bool:
	return _has_source(field_def(wid, cat_id, field), "campaigns")


## The field whose candidates the value picker of a "ref" rule offers (several values, no "+ New", no free text;
## wiki sources without their filters: a rule may name any page of those templates).
static func picker_field(wid: String, cat_id: String, field: String) -> Dictionary:
	var f: Dictionary
	if field == "position":
		f = {"key": "position", "label": BASE_LABELS["position"], "type": "select",
			"sources": [{"kind": "wiki", "templates": WikiTplStd.PLACES.duplicate(), "categories": [], "where": []}]}
	else:
		f = field_def(wid, cat_id, field).duplicate(true)
	var sources: Array = []
	for s: Variant in f.get("sources", []):
		if s is Dictionary:
			var c := (s as Dictionary).duplicate(true)
			if str(c.get("kind", "")) == "wiki":
				c["where"] = []
			sources.append(c)
	f["sources"] = sources
	f["multi"] = true
	f["max"] = 0
	f["create"] = false
	f["add_option"] = false
	f["reverse"] = false
	f["rel"] = ""
	f["default"] = {}
	return f

# ================================================================ describing

## A short readable summary of the rules ("NPC · Lives in: Neverwinter (any depth) · …") for tooltips. AND joins with
## " · ", OR with " or ", a group in brackets, "not: …" for a turned round rule or group; max_len cuts it with " …".
## A value of another world shows as "Grauenfels (missing in this world)".
static func describe(wid: String, folder: Dictionary, max_len: int = 160) -> String:
	var f := _lazy(wid, clean(folder))
	var text := _describe_group(wid, str(f["category"]), f["rules"], f.get("missing", {}))
	if text.is_empty():
		text = I18n.t("All entries in “%s”") % category_label(wid, str(f["category"]))
	if str(f["campaigns"]) == "all":
		text += " · " + I18n.t("All campaigns")
	return text if text.length() <= max_len else text.left(max_len - 2).strip_edges() + " …"


static func _describe_group(wid: String, cat: String, g: Dictionary, missing: Dictionary = {}) -> String:
	var parts := PackedStringArray()
	for it: Dictionary in g.get("items", []):
		var s := ""
		if it.has("items"):
			s = _describe_group(wid, cat, it, missing)
			if not s.is_empty() and (it["items"] as Array).size() > 1 and not bool(it.get("not", false)):
				s = "(%s)" % s
		else:
			s = _describe_rule(wid, cat, it, missing)
		if not s.is_empty():
			parts.append(s)
	if parts.is_empty():
		return ""
	var text := (" · " if str(g.get("mode", "and")) == "and" else " %s " % I18n.t("or")).join(parts)
	if bool(g.get("not", false)):
		text = I18n.t("not: %s") % ("(%s)" % text if parts.size() > 1 else text)
	return text


static func _describe_rule(wid: String, cat: String, r: Dictionary, missing: Dictionary = {}) -> String:
	var field := str(r.get("field", ""))
	var op := str(r.get("op", ""))
	var v: Variant = r.get("value", "")
	if not NO_VALUE.has(op) and is_blank(v, op):
		return ""
	var s := ""
	match field:
		"template":
			var names := PackedStringArray(_strings(v).map(func(k: String) -> String: return I18n.t(str(WikiTpl.get_tpl(wid, k).get("label", k)))))
			s = ", ".join(names) if op != "is_not" else I18n.t("not: %s") % ", ".join(names)
		"tag":
			s = "#" + str(v).trim_prefix("#")
		"words":
			s = I18n.t("“%s”") % str(v)
		"scope":
			s = "%s: %s" % [I18n.t("Applies to"), scope_label(v, missing)]
		"known":
			s = "%s: %s" % [I18n.t("Players' knowledge"), I18n.t(str(KNOWN_LABELS.get(str(v), str(v))))]
		_:
			var label := field_label(wid, cat, field)
			match op:
				"within":
					s = I18n.t("%s: %s (any depth)") % [label, value_label(wid, cat, field, v, missing)]
				"empty", "not_empty", "all_done":
					s = "%s %s" % [label, op_label(op)]
				"between":
					var lo: Variant = number_of(v[0]) if v is Array and (v as Array).size() > 0 else null
					var hi: Variant = number_of(v[1]) if v is Array and (v as Array).size() > 1 else null
					s = I18n.t("%s between %s and %s") % [label, format_number(lo) if lo != null else "…", format_number(hi) if hi != null else "…"]
				_:
					s = "%s %s %s" % [label, op_label(op), value_label(wid, cat, field, v, missing)]
	if bool(r.get("not", false)) and not s.is_empty():
		s = I18n.t("not: %s") % s
	return s


## missing: the folder's missing values (a campaign of another world shows by its name, as missing).
static func scope_label(v: Variant, missing: Dictionary = {}) -> String:
	var s := "current" if v is Dictionary else str(v)
	if SCOPE_LABELS.has(s):
		return I18n.t(SCOPE_LABELS[s])
	if missing.get(s) is Dictionary:
		return missing_label(missing[s])
	if s.begins_with("campaign/"):
		var c := Campaigns.get_campaign(s.substr(9))
		return str(c["name"]) if not c.is_empty() and c.has("name") else I18n.t("Unknown campaign")
	return s


## The value of a rule as text (page titles, option labels, numbers, quoted text). missing: the folder's missing values
## (shown by their names, as missing: missing_label).
static func value_label(wid: String, cat: String, field: String, v: Variant, missing: Dictionary = {}) -> String:
	if v is Dictionary:
		return I18n.t("Current campaign")
	var f := field_def(wid, cat, field)
	match str(f.get("type", "")):
		"scale":
			var step := WorldFactions.label(wid, str(v))
			return step if not step.is_empty() else str(v)
		"number":
			var n: Variant = number_of(v)
			return format_number(n) if n != null else str(v)
	if field == "position" or str(f.get("type", "")) == "select" or _strings(v).any(func(x: String) -> bool: return missing.has(x)):
		var ctx := WikiSource.Ctx.new(wid)
		var names := PackedStringArray()
		for ref: String in _strings(v):
			if missing.get(ref) is Dictionary:
				names.append(missing_label(missing[ref]))
			elif ref.begins_with("opt/"):
				names.append(_option_label(f, ref.substr(4)))
			elif ref.contains("/"):
				names.append(WikiSource.label_of(ctx, ref))
			else:
				names.append(WikiSource.label_of(ctx, "wiki/" + ref) if not ctx.page_of(ref).is_empty() else ref)
		return ", ".join(names)
	if v is int or v is float:
		return format_number(v)
	return I18n.t("“%s”") % str(v)


static func _option_label(f: Dictionary, value: String) -> String:
	for s: Variant in f.get("sources", []):
		if s is Dictionary:
			for o: Variant in (s as Dictionary).get("options", []):
				if o is Array and (o as Array).size() >= 2 and str(o[0]) == value:
					return I18n.t(str(o[1]))
	return value


## A number as the app writes it in the UI language (WikiMigrate.format_number: 12.000 / 12,000, 2,5 / 2.5); number_of
## reads it back. null → "".
static func format_number(n: Variant) -> String:
	if n == null:
		return ""
	return WikiMigrate.format_number(n)

# ================================================================ smart folders in other worlds

## The key of a smart source (WikiSource kind "smart") that carries a copy of its folder in a package (export_def).
const SOURCE_DEF := "folder_def"
## Ops of a rule on a field whose values are refs (pages, campaigns, options).
const REF_OPS := ["is", "is_not", "within"]

static var _lazy_cache: Dictionary = {}  # workspace|world|missing -> [stamp, {old value: new value}]


## The name a missing value shows with: "Grauenfels (missing in this world)".
static func missing_label(name: Dictionary) -> String:
	return I18n.t("%s (missing in this world)") % str(name.get("title", ""))


## A smart folder as it travels to another world (a template copied there or put in a package; {} = unknown): the folder
## with the label and the template keys of its category (an own category may have another id there, or be missing: then
## it is carried along) and "names": what each page or campaign its rules name is called ({value: {kind "page" |
## "campaign", title, tpl, cat (category label)}}; values the folder already misses keep their names), so the other
## world can find its own by name.
static func export_def(wid: String, id: String) -> Dictionary:
	var f := get_folder(wid, id)
	if f.is_empty():
		return {}
	for c: Dictionary in WikiTpl.categories(wid):
		if str(c["id"]) == str(f["category"]):
			f["category_label"] = str(c["label"])
			f["category_templates"] = (c["templates"] as Array).duplicate()
	f["names"] = _names(wid, f)
	return f


## The pages and campaigns the rules of f name, with their names (see export_def).
static func _names(wid: String, f: Dictionary) -> Dictionary:
	var out := {}
	var miss: Dictionary = f.get("missing", {}) if f.get("missing") is Dictionary else {}
	var values := _named_values(f["rules"])
	if values.is_empty():
		return out
	var ctx := WikiSource.Ctx.new(wid)
	var cat_label := {}
	for c: Dictionary in WikiTpl.categories(wid):
		for k: Variant in c["templates"]:
			cat_label[str(k)] = str(c["label"])
	for v: String in values:
		if miss.get(v) is Dictionary:
			out[v] = (miss[v] as Dictionary).duplicate()
		elif v.begins_with("campaign/"):
			var c: Dictionary = Campaigns.get_campaign(v.substr(9))
			if not c.is_empty():
				out[v] = {"kind": "campaign", "title": str(c.get("name", "")), "tpl": "", "cat": ""}
		else:
			var p := ctx.page_of(_id_of(v))
			if not p.is_empty():
				var k := Wiki.kind_of(p)
				out[v] = {"kind": "page", "title": str(p["title"]), "tpl": k, "cat": str(cat_label.get(k, ""))}
	return out


## The rule values (any depth) that may name a page or a campaign: the refs of "lies in" and of fields (is / is not / lies
## in) — "wiki/<id>", a bare page id, "campaign/<id>" — and the campaign of "applies to". Living values
## ({"campaign": true}) are none of them.
static func _named_values(g: Dictionary) -> Array:
	var out: Array = []
	_collect_named(g, out)
	return out


static func _collect_named(g: Dictionary, out: Array) -> void:
	for it: Variant in g.get("items", []):
		if not (it is Dictionary):
			continue
		var r: Dictionary = it
		if r.has("items"):
			_collect_named(r, out)
			continue
		var field := str(r.get("field", ""))
		var v: Variant = r.get("value", "")
		if v is Dictionary:
			continue
		if field == "scope":
			if v is String and str(v).begins_with("campaign/") and not out.has(str(v)):
				out.append(str(v))
		elif field == "position" or (field.begins_with("f:") and REF_OPS.has(str(r.get("op", "")))):
			for s: String in _strings(v):
				if (s.begins_with("wiki/") or s.begins_with("campaign/") or not s.contains("/")) and not out.has(s):
					out.append(s)


## The id in a value: "wiki/<id>", "campaign/<id>" or a bare page id.
static func _id_of(v: String) -> String:
	if v.begins_with("wiki/"):
		return v.substr(5)
	if v.begins_with("campaign/"):
		return v.substr(9)
	return v


## The value v with another id, in the same form.
static func _with_id(v: String, id: String) -> String:
	if v.begins_with("wiki/"):
		return "wiki/" + id
	if v.begins_with("campaign/"):
		return "campaign/" + id
	return id


## What finding pages and campaigns by name in wid needs: titles (lower case) -> light pages, template key -> category
## id, category label (translated, lower case) -> id, campaign name (lower case) -> id.
static func _name_index(wid: String) -> Dictionary:
	var titles := {}
	for p: Dictionary in Wiki.pages(wid):
		var t := str(p["title"]).strip_edges().to_lower()
		if not titles.has(t):
			titles[t] = []
		(titles[t] as Array).append(p)
	var cat_of := {}
	var cat_by_label := {}
	for c: Dictionary in WikiTpl.categories(wid):
		if str(c["id"]) == WikiTplStd.MISC:
			continue                         # "Other" is no category: its templates have nothing in common
		cat_by_label[I18n.t(str(c["label"])).to_lower()] = str(c["id"])
		for k: Variant in c["templates"]:
			cat_of[str(k)] = str(c["id"])
	var camps := {}
	for c: Dictionary in Wiki.campaigns_of(wid):
		var n := str(c.get("name", "")).strip_edges().to_lower()
		if not n.is_empty() and not camps.has(n):
			camps[n] = str(c["id"])
	return {"titles": titles, "cat_of": cat_of, "cat_by_label": cat_by_label, "campaigns": camps}


## The page (or campaign) id the name has in the index (_name_index): a page with the same title (any case) and the same
## template, else one of that title in the same category; a campaign with the same name. tplmap: template keys an import
## changed (old → new). "" = none.
static func _find_named(idx: Dictionary, name: Dictionary, tplmap: Dictionary = {}) -> String:
	var title := str(name.get("title", "")).strip_edges().to_lower()
	if title.is_empty():
		return ""
	if str(name.get("kind", "")) == "campaign":
		return str((idx["campaigns"] as Dictionary).get(title, ""))
	var tpl := str(tplmap.get(str(name.get("tpl", "")), name.get("tpl", "")))
	var cat_of: Dictionary = idx["cat_of"]
	var cat := str(cat_of.get(tpl, ""))
	if cat.is_empty() and not str(name.get("cat", "")).is_empty():
		cat = str((idx["cat_by_label"] as Dictionary).get(I18n.t(str(name["cat"])).to_lower(), ""))
	var same_cat := ""
	for p: Dictionary in (idx["titles"] as Dictionary).get(title, []):
		var k := Wiki.kind_of(p)
		if not tpl.is_empty() and k == tpl:
			return str(p["id"])
		if same_cat.is_empty() and not cat.is_empty() and str(cat_of.get(k, "")) == cat:
			same_cat = str(p["id"])
	return same_cat


## New values in world wid for missing ones (miss: {value: name}): by the ids an import made first (ids.page /
## ids.campaign: old id → new id), else by name (_find_named; ids.tpl: template keys the import changed). Values whose id
## is in ids.later (the import still brings that page or campaign) wait. -> {old value: new value}
static func _match(wid: String, miss: Dictionary, ids: Dictionary = {}) -> Dictionary:
	var out := {}
	var idx := {}
	var later: Dictionary = ids.get("later", {}) if ids.get("later") is Dictionary else {}
	var tplmap: Dictionary = ids.get("tpl", {}) if ids.get("tpl") is Dictionary else {}
	for v: String in miss:
		var n: Dictionary = miss[v] if miss[v] is Dictionary else {}
		var kind := "campaign" if str(n.get("kind", "")) == "campaign" else "page"
		var old := _id_of(v)
		var map: Dictionary = ids.get(kind, {}) if ids.get(kind) is Dictionary else {}
		var id := ""
		if map.has(old):
			id = str(map[old])
		elif later.has(old):
			continue
		else:
			if idx.is_empty():
				idx = _name_index(wid)
			id = _find_named(idx, n, tplmap)
		if not id.is_empty():
			out[v] = _with_id(v, id)
	return out


## Put new values into the folder's rules (any depth); they no longer miss.
static func _apply(f: Dictionary, found: Dictionary) -> void:
	_swap(f["rules"], found)
	if f.get("missing") is Dictionary:
		for v: Variant in found:
			(f["missing"] as Dictionary).erase(v)
		if (f["missing"] as Dictionary).is_empty():
			f.erase("missing")


static func _swap(g: Dictionary, found: Dictionary) -> void:
	for it: Variant in g.get("items", []):
		if not (it is Dictionary):
			continue
		var r: Dictionary = it
		if r.has("items"):
			_swap(r, found)
		elif r.get("value") is String and found.has(r["value"]):
			r["value"] = found[r["value"]]
		elif r.get("value") is Array:
			var arr: Array = r["value"]
			for i in arr.size():
				if arr[i] is String and found.has(arr[i]):
					arr[i] = found[arr[i]]


## The folder with the missing values the world has by now (a page or campaign of that name came): found by name, kept
## until the pages, the world file or the names of the world's campaigns change. The stored folder takes them too, so
## from then on they are normal refs. Nothing to do (fast) when nothing misses.
static func _lazy(wid: String, f: Dictionary) -> Dictionary:
	var miss: Dictionary = f.get("missing", {}) if f.get("missing") is Dictionary else {}
	if miss.is_empty() or wid.is_empty():
		return f
	# per folder: each stored folder that finds its values takes them itself (_save_found), not only the first one
	var key := "%s|%s|%s|%s" % [App.workspace, wid, f.get("id", ""), JSON.stringify(miss)]
	var stamp := _lazy_stamp(wid, miss)
	var hit: Array = _lazy_cache.get(key, [])
	var found: Dictionary
	if not hit.is_empty() and str(hit[0]) == stamp:
		found = hit[1]
	else:
		found = _match(wid, miss)
		if not found.is_empty() and not str(f.get("id", "")).is_empty():
			_save_found(wid, str(f["id"]), found)
			stamp = _lazy_stamp(wid, miss)
		if _lazy_cache.size() >= MAX_CACHE:
			_lazy_cache.clear()
		_lazy_cache[key] = [stamp, found]
	if found.is_empty():
		return f
	var out := f.duplicate(true)
	_apply(out, found)
	return out


static func _lazy_stamp(wid: String, miss: Dictionary) -> String:
	var stamp := "%d|%d" % [Wiki.revision(), Wiki.world_revision()]
	if miss.values().any(func(n: Variant) -> bool: return n is Dictionary and str((n as Dictionary).get("kind", "")) == "campaign"):
		stamp += "|%d" % Wiki.campaigns_of(wid).map(func(c: Dictionary) -> String: return str(c.get("name", ""))).hash()
	return stamp


## The folder (a clean copy, e.g. the rule dialog's draft) with the missing values the world has by now (_lazy).
static func resolved(wid: String, folder: Dictionary) -> Dictionary:
	return _lazy(wid, clean(folder))


## The stored folder fid of wid takes the found values it still misses (and is saved).
static func _save_found(wid: String, fid: String, found: Dictionary) -> void:
	var w := Wiki.get_world(wid)
	var store := _store(w)
	var at := _index(store, fid)
	if at < 0:
		return
	var f := clean(store[at])
	var miss: Dictionary = f.get("missing", {})
	var now := {}
	for v: Variant in found:
		if miss.has(v):
			now[v] = found[v]
	if now.is_empty():
		return
	_apply(f, now)
	store[at] = clean(f)
	Wiki.save_world(w, true)             # quiet: what the folder finds is the same (lists need not refresh)


## How many rules of a folder (any depth) name something that is missing and how many such values: [rules, values].
static func missing_counts(folder: Dictionary) -> Array:
	var counts := [0, 0]
	var miss: Dictionary = folder.get("missing", {}) if folder.get("missing") is Dictionary else {}
	if not miss.is_empty() and folder.get("rules") is Dictionary:
		_count_missing(folder["rules"], miss, counts)
	return counts


static func _count_missing(g: Dictionary, miss: Dictionary, counts: Array) -> void:
	for it: Variant in g.get("items", []):
		if not (it is Dictionary):
			continue
		var r: Dictionary = it
		if r.has("items"):
			_count_missing(r, miss, counts)
			continue
		var v: Variant = r.get("value")
		var n := 0
		for x: Variant in (v if v is Array else [v]):
			if x is String and miss.has(x):
				n += 1
		if n > 0:
			counts[0] = int(counts[0]) + 1
			counts[1] = int(counts[1]) + n


## The smart sources of a template's select fields for world to_wid (tpl changed in place): a template copied from world
## from_wid, or one of a package whose sources carry their folder (SOURCE_DEF; from_wid ""). In the same world nothing
## changes. Else each source points to a folder of to_wid: the same one, its earlier copy (same origin), one with the same
## name, category and rules, or a copy made there (a new id). Its category: by id, else by label, else it is carried
## along (_category_for). The pages and campaigns the rules name follow (_remap): ids.page / ids.campaign (an import's
## old → new ids) first, else by name; ids.later: ids the import still brings (they wait for settle()); what is not found
## stays named in "missing". A folder that cannot be made there (unknown, or its category "Other" that the world does not
## have): the source stays as it is (the template editor shows a missing folder) — never dropped. report gets one entry
## per smart source: {world, folder (id there, "" = failed), name, template (label), category (label when carried along),
## failed} (report_text).
static func carry_sources(tpl: Dictionary, from_wid: String, to_wid: String, report: Array = [], ids: Dictionary = {}) -> void:
	for fv: Variant in (tpl.get("fields") if tpl.get("fields") is Array else []):
		if not (fv is Dictionary) or not ((fv as Dictionary).get("sources") is Array):
			continue
		for sv: Variant in (fv as Dictionary)["sources"]:
			if not (sv is Dictionary) or str((sv as Dictionary).get("kind", "")) != "smart":
				continue
			var src: Dictionary = sv
			var def: Dictionary = src[SOURCE_DEF] if src.get(SOURCE_DEF) is Dictionary else {}
			src.erase(SOURCE_DEF)
			var fid := str(src.get("folder", ""))
			if fid.is_empty() or (not from_wid.is_empty() and from_wid == to_wid):
				continue
			if def.is_empty() and not from_wid.is_empty():
				def = export_def(from_wid, fid)
			if def.is_empty() and not get_folder(to_wid, fid).is_empty():
				continue                         # an older package without the folder, back in its own world
			var entry := {"world": to_wid, "folder": "", "name": str(def.get("name", "")), "template": str(tpl.get("label", "")), "category": "",
				"failed": false}
			var id := _folder_for(to_wid, def, ids, entry) if not def.is_empty() else ""
			if id.is_empty():
				entry["failed"] = true           # the source stays: the template editor shows "Missing smart folder"
			else:
				src["folder"] = id
				entry["folder"] = id
				entry["name"] = str(get_folder(to_wid, id).get("name", entry["name"]))
			report.append(entry)


## The id of a folder of wid like def (export_def): the same one, its earlier copy (same origin, even when it changed
## since), one with the same name and rules, or a new copy ("" = impossible: no such category and it cannot be carried).
## entry: carry_sources' report entry (category: set when the category was carried along).
static func _folder_for(wid: String, def: Dictionary, ids: Dictionary = {}, entry: Dictionary = {}) -> String:
	var cat := _category_for(wid, def, entry)
	if cat.is_empty():
		return ""
	var origin := _origin(def)
	var want := _remap(def, wid, ids)
	want["category"] = cat
	want["origin"] = origin
	var same := func(f: Dictionary) -> bool:
		if str(f["category"]) != cat:
			return false
		if str(f.get("origin", "")) == origin:
			return true
		return JSON.stringify(f["rules"]) == JSON.stringify(want["rules"]) and str(f["sort"]) == str(want["sort"]) \
			and str(f["campaigns"]) == str(want["campaigns"])
	var have := get_folder(wid, str(want["id"]))
	if not have.is_empty() and same.call(have):
		return str(have["id"])
	for f: Dictionary in list(wid, cat):
		if (str(f["name"]) == str(want["name"]) or str(f.get("origin", "")) == origin) and same.call(f):
			return str(f["id"])
	want["id"] = ""
	want["created"] = ""
	return str(save_folder(wid, want).get("id", ""))


## What a folder was made from (def as it left its world): its copies carry it as "origin".
static func _origin(def: Dictionary) -> String:
	var c := clean(def)
	return JSON.stringify([c["id"], c["name"], str(def.get("category_label", "")), c["rules"], c["sort"], c["campaigns"]]).md5_text()


## def as a folder of world wid (not saved): the values its rules name follow (_match with ids); what is not found keeps
## its name in "missing" (shown as missing, found later by name: _lazy).
static func _remap(def: Dictionary, wid: String, ids: Dictionary) -> Dictionary:
	var want := clean(def)
	var miss: Dictionary = (want.get("missing", {}) as Dictionary).duplicate(true)
	var names: Dictionary = def.get("names", {}) if def.get("names") is Dictionary else {}
	for v: Variant in names:
		if names[v] is Dictionary and not str((names[v] as Dictionary).get("title", "")).strip_edges().is_empty():
			miss[str(v)] = (names[v] as Dictionary).duplicate()
	var tplmap: Dictionary = ids.get("tpl", {}) if ids.get("tpl") is Dictionary else {}
	for v: Variant in miss:                  # template keys the import changed: the names look for the new ones
		var n: Dictionary = miss[v]
		if tplmap.has(str(n.get("tpl", ""))):
			n["tpl"] = str(tplmap[str(n["tpl"])])
	want["missing"] = miss
	_apply(want, _match(wid, miss, ids))
	return clean(want)


## The category of world wid for def's folder: the same id, else one with the same label (translated), else it is carried
## along: made with the same id when that is free (else a new one), its label and those of its templates that wid has in
## no category (entry["category"] = its label). "" = impossible ("Other" is no real category; no world).
static func _category_for(wid: String, def: Dictionary, entry: Dictionary = {}) -> String:
	var cat := str(def.get("category", ""))
	var label := str(def.get("category_label", ""))
	var cats := WikiTpl.categories(wid)
	for c: Dictionary in cats:
		if str(c["id"]) == cat:
			return cat
	if not label.is_empty():
		for c: Dictionary in cats:
			if I18n.t(str(c["label"])) == I18n.t(label):
				return str(c["id"])
	if cat.is_empty() or cat == WikiTplStd.MISC or Wiki.get_world(wid).is_empty():
		return ""
	var made := WikiTpl.add_category(wid, label if not label.is_empty() else cat, cat)
	if made.is_empty():
		return ""
	for k: Variant in (def.get("category_templates") if def.get("category_templates") is Array else []):
		if WikiTpl.exists(wid, str(k)) and WikiTpl.category_of(wid, str(k)) == WikiTplStd.MISC:
			WikiTpl.set_category(wid, str(k), made)
	entry["category"] = label if not label.is_empty() else cat
	return made


## After a package import (PkgTemplates.finish): the folders in report (carry_sources' entries) take the ids the import
## made for the values that waited for it or still miss (ids.page / ids.campaign), else names; template keys the import
## changed go into the names that stay missing.
static func settle(report: Array, ids: Dictionary) -> void:
	var done := {}
	var tplmap: Dictionary = ids.get("tpl", {}) if ids.get("tpl") is Dictionary else {}
	for e: Variant in report:
		if not (e is Dictionary) or bool((e as Dictionary).get("failed", false)):
			continue
		var wid := str((e as Dictionary).get("world", ""))
		var fid := str((e as Dictionary).get("folder", ""))
		if fid.is_empty() or done.has(wid + "|" + fid):
			continue
		done[wid + "|" + fid] = true
		var w := Wiki.get_world(wid)
		var store := _store(w)
		var at := _index(store, fid)
		if at < 0:
			continue
		var f := clean(store[at])
		var miss: Dictionary = f.get("missing", {})
		if miss.is_empty():
			continue
		var changed := false
		for v: Variant in miss:
			var n: Dictionary = miss[v]
			if tplmap.has(str(n.get("tpl", ""))) and str(tplmap[str(n["tpl"])]) != str(n["tpl"]):
				n["tpl"] = str(tplmap[str(n["tpl"])])
				changed = true
		var found := _match(wid, miss, {"page": ids.get("page", {}), "campaign": ids.get("campaign", {}), "tpl": tplmap})
		if not found.is_empty():
			_apply(f, found)
			changed = true
		if changed:
			store[at] = clean(f)
			Wiki.save_world(w)


## The GM's message after templates went to another world (a copy, a package): what could not be matched there, one
## line per folder (report: carry_sources' entries). "" = everything found its place.
static func report_text(report: Array) -> String:
	var lines := PackedStringArray()
	var seen := {}
	var any_missing := false
	# a folder that serves fields of several templates (a package) is told of once, with the category any of them made
	var made_cat := {}
	for e: Variant in report:
		if e is Dictionary and not bool((e as Dictionary).get("failed", false)) and not str((e as Dictionary).get("category", "")).is_empty():
			made_cat["%s|%s" % [(e as Dictionary).get("world", ""), (e as Dictionary).get("folder", "")]] = str((e as Dictionary)["category"])
	for e: Variant in report:
		if not (e is Dictionary):
			continue
		var r: Dictionary = e
		var wid := str(r.get("world", ""))
		var name := str(r.get("name", ""))
		var failed := bool(r.get("failed", false))
		var key := "%s|%s|%s|%s|1" % [wid, r.get("folder", ""), name, r.get("template", "")] if failed else "%s|%s" % [wid, r.get("folder", "")]
		if seen.has(key):
			continue
		seen[key] = true
		var world := str(Wiki.get_world(wid).get("name", ""))
		if failed:
			if name.is_empty():
				lines.append(I18n.t("A field of the template “%s” uses a smart folder that “%s” does not have. “Templates & categories” shows it as missing.")
					% [I18n.t(str(r.get("template", ""))), world])
			else:
				lines.append(I18n.t("The smart folder “%s” could not be taken along to “%s”. “Templates & categories” shows it as missing.") % [name, world])
			continue
		if made_cat.has(key):
			lines.append(I18n.t("The category “%s” was added to “%s” for the smart folder “%s”.") % [I18n.t(str(made_cat[key])), world, name])
		var counts := missing_counts(get_folder(wid, str(r.get("folder", ""))))
		if int(counts[0]) <= 0:
			continue
		any_missing = true
		if int(counts[0]) > 1:
			lines.append(I18n.t("%d rules in the smart folder “%s” point to entries that “%s” does not have.") % [int(counts[0]), name, world])
		elif int(counts[1]) > 1:
			lines.append(I18n.t("A rule in the smart folder “%s” points to entries that “%s” does not have.") % [name, world])
		else:
			lines.append(I18n.t("A rule in the smart folder “%s” points to an entry that “%s” does not have.") % [name, world])
	if any_missing:
		lines.append(I18n.t("Editing the folder shows which ones. They start working as soon as an entry with that name exists there."))
	return "\n".join(lines)

# ================================================================ from the list's filter

## A draft (not saved) from the wiki list's filter: prefs (WikiFilter: cat, tpl, tag, not_tag, know, scope; sort) and the
## filter text (words in title, short description or tags). The category is prefs.cat or the templates'; {} when there is
## none or more than one. The name is made from the filter. Scope "all" gives a folder over every campaign (campaigns
## "all"), so it shows what the list showed wherever it is used.
static func from_filter(wid: String, prefs: Dictionary, text: String) -> Dictionary:
	var tpls := WikiFilter.picked(prefs, "tpl")
	var cats := WikiFilter.picked(prefs, "cat")
	for k: String in tpls:
		if not cats.has(WikiTpl.category_of(wid, k)):
			cats.append(WikiTpl.category_of(wid, k))
	if cats.size() != 1 or not _category_ids(wid).has(cats[0]):
		return {}
	var cat := str(cats[0])
	var items: Array = []
	var names := PackedStringArray()
	# several of a group: one of them is enough
	var one_of := func(field: String, op: String, values: Array) -> void:
		var rules := values.map(func(v: String) -> Dictionary: return {"field": field, "op": op, "value": v, "not": false})
		if rules.size() == 1:
			items.append(rules[0])
		elif rules.size() > 1:
			items.append({"mode": "or", "not": false, "items": rules})
	tpls = tpls.filter(func(k: String) -> bool: return category_templates(wid, cat).has(k))
	one_of.call("template", "is", tpls)
	if tpls.is_empty():
		names.append(category_label(wid, cat))
	for k: String in tpls:
		names.append(I18n.t(str(WikiTpl.get_tpl(wid, k).get("label", k))))
	var tags := WikiFilter.picked(prefs, "tag").map(func(t: String) -> String: return t.trim_prefix("#"))
	if bool(prefs.get("tag_all", false)):
		for t: String in tags:
			one_of.call("tag", "has", [t])
	else:
		one_of.call("tag", "has", tags)
	for t: String in tags:
		names.append("#" + t)
	for t: String in WikiFilter.picked(prefs, "not_tag"):
		items.append({"field": "tag", "op": "has", "value": t.trim_prefix("#"), "not": true})
		names.append("− #" + t.trim_prefix("#"))
	var know := WikiFilter.picked(prefs, "know")
	one_of.call("known", "is", know)
	for k: String in know:
		names.append(I18n.t(str(KNOWN_LABELS.get(k, k))))
	match str(prefs.get("scope", "both")):
		"world":
			items.append({"field": "scope", "op": "is", "value": "world", "not": false})
			names.append(I18n.t("World"))
		"campaign":
			items.append({"field": "scope", "op": "is", "value": "current", "not": false})
			names.append(I18n.t("Current campaign"))
		"all":
			names.append(I18n.t("All campaigns"))
	var words := text.strip_edges()
	if not words.is_empty():
		items.append({"field": "words", "op": "contains", "value": words, "not": false})
		names.append(I18n.t("“%s”") % words)
	var sort := str(prefs.get("sort", "az"))
	return clean({"name": " · ".join(names), "category": cat, "rules": {"mode": "and", "not": false, "items": items},
		"sort": sort if SORTS.has(sort) else "az", "campaigns": "all" if str(prefs.get("scope", "")) == "all" else "current"})
