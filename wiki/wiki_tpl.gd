class_name WikiTpl
extends RefCounted
## Templates and categories of a world (plan docs/PLAN-wiki-merge.md §3.2). Standard templates come from WikiTplStd; a
## world stores only what differs, so app updates still reach changed standard templates. Own templates are stored whole.
##
## World file (worlds/<id>.json):
##   templates_v2: {key: record}
##       standard: {"dev": {changed properties}, "seen": {"fields": [keys], "tabs": [keys], "sections": [keys]}, "retired": [field keys]}
##                 dev holds whole lists (fields / tabs / sections) once they differ; std items that are not in "seen" are new
##                 from an app update and are added. A user's removal wins (the key is in "seen" but not in the list).
##       own:      {"own": template, "retired": [field keys]}   (key "x_<name>")
##   categories:   [{id, label, templates: [keys]}]   (missing = WikiTplStd.CATEGORIES; unplaced templates → "misc")
##   templates_on: {key: bool}   (missing = WikiTplStd.CORE and own templates are on)
## Templates are dictionaries as described in WikiTplStd; resolved ones also carry "modified" (standard + deviation).

const PROPS := ["label", "icon", "color", "badge", "scope", "combat", "family", "description", "words", "start"]
const MAX_START := 20000
const LISTS := ["fields", "tabs", "sections"]
const DEFAULT_COLOR := "#5a6b8c"
const MAX_TEXT := 80
const MAX_DESCRIPTION := 240
const MAX_KEY := 30
const OWN_PREFIX := "x_"
const COLORS := ["#e2ad6b", "#7db7e8", "#ef918b", "#93cf9d", "#d4ba7f", "#86c6ba", "#bba7ea", "#e9c75e", "#dfa5cf", "#7fb3d5"]
const LOCKED := ["body", "secret"]

static var _tpl_cache: Dictionary = {}    # "<workspace>|<world id>|<key>" -> [Wiki.world_revision(), template]


static func _world(wid: String) -> Dictionary:
	return Wiki.get_world(wid)


static func _records(w: Dictionary) -> Dictionary:
	if not (w.get("templates_v2") is Dictionary):
		w["templates_v2"] = {}
	return w["templates_v2"]

# ================================================================ reading

## Every template key of the world: standard first (category order), then own ones.
static func keys(wid: String) -> Array:
	var out: Array = WikiTplStd.keys()
	var w := _world(wid)
	if not w.is_empty():
		for k: String in _records(w):
			if not out.has(k) and (_records(w)[k] as Dictionary).has("own"):
				out.append(k)
	return out


static func exists(wid: String, key: String) -> bool:
	return keys(wid).has(key)


static func is_own(wid: String, key: String) -> bool:
	var w := _world(wid)
	return not w.is_empty() and ((_records(w).get(key, {}) as Dictionary).has("own"))


## The resolved, cleaned template ({} = unknown). Kept per world until a world file changes (a fresh copy each call).
static func get_tpl(wid: String, key: String) -> Dictionary:
	var w := _world(wid)
	var ck := "%s|%s|%s" % [App.workspace, wid, key]
	var hit: Array = _tpl_cache.get(ck, [])
	if not hit.is_empty() and int(hit[0]) == Wiki.world_revision():
		return (hit[1] as Dictionary).duplicate(true)
	var t := _resolve(w, key)
	_tpl_cache[ck] = [Wiki.world_revision(), t]
	return t.duplicate(true)


static func _resolve(w: Dictionary, key: String) -> Dictionary:
	var rec: Dictionary = _records(w).get(key, {}) if not w.is_empty() else {}
	if rec.has("own"):
		var own: Dictionary = (rec["own"] as Dictionary).duplicate(true)
		own["key"] = key
		own["builtin"] = false
		own["retired"] = (rec.get("retired", []) as Array).duplicate()
		own["modified"] = false
		return sanitize(own)
	if not WikiTplStd.has(key):
		return {}
	var t := merge(WikiTplStd.get_template(key), rec)
	return sanitize(t)


## A standard template with a stored record applied (static for tests: no world needed).
static func merge(std: Dictionary, rec: Dictionary) -> Dictionary:
	var t := std.duplicate(true)
	var dev: Dictionary = rec.get("dev", {})
	var seen: Dictionary = rec.get("seen", {})
	for p: String in PROPS:
		if dev.has(p):
			t[p] = dev[p]
	if dev.has("fields"):
		var list: Array = (dev["fields"] as Array).duplicate(true)
		_renew_rarity(list, std["fields"])
		var have := _keys_of(list)
		for f: Dictionary in std["fields"]:
			if not (seen.get("fields", []) as Array).has(f["key"]) and not have.has(f["key"]):
				list.append(f.duplicate(true))
		t["fields"] = list
	if dev.has("tabs"):
		var tabs: Array = (dev["tabs"] as Array).duplicate(true)
		var have_tabs := tabs.map(func(x: Array) -> String: return str(x[0]))
		for tab: Array in std["tabs"]:
			if not (seen.get("tabs", []) as Array).has(tab[0]) and not have_tabs.has(tab[0]):
				tabs.append(tab.duplicate())
		t["tabs"] = tabs
	if dev.has("sections"):
		var secs: Array = (dev["sections"] as Array).duplicate(true)
		var have_secs := secs.map(func(x: Array) -> String: return str(x[0]))
		var tab_keys: Array = (t["tabs"] as Array).map(func(x: Array) -> String: return str(x[0]))
		for s: Array in std["sections"]:
			if (seen.get("sections", []) as Array).has(s[0]) or have_secs.has(s[0]):
				continue
			if str(s[0]).begins_with("f:") and not _keys_of(t["fields"]).has(str(s[0]).substr(2)):
				continue
			secs.append([s[0], s[1] if tab_keys.has(s[1]) else (tab_keys[0] if not tab_keys.is_empty() else "")])
		t["sections"] = secs
	t["retired"] = (rec.get("retired", []) as Array).duplicate()
	t["modified"] = not dev.is_empty()
	t["builtin"] = true
	return t


## A changed item template from before "Rarity" became "what sort of thing it is" (December 2026) gets the wider choice,
## unless its own choice was changed.
static func _renew_rarity(list: Array, std_fields: Array) -> void:
	for i in list.size():
		var f: Dictionary = list[i]
		if str(f.get("key", "")) != "rarity" or str(f.get("label", "")) != "Rarity" or (f.get("sources", []) as Array).size() != 1:
			continue
		var values: Array = ((f["sources"][0] as Dictionary).get("options", []) as Array).map(func(o: Array) -> String: return str(o[0]))
		if values != ["", "common", "uncommon", "rare", "very rare", "legendary", "artifact"]:
			continue
		for s: Dictionary in std_fields:
			if str(s["key"]) == "rarity":
				list[i] = s.duplicate(true)


static func _keys_of(fields: Array) -> Array:
	return fields.map(func(f: Variant) -> String: return str((f as Dictionary).get("key", "")) if f is Dictionary else "")


## How many pages of the world use the template.
static func usage(wid: String, key: String) -> int:
	return Wiki.pages(wid, key).size()

# ================================================================ writing

## Store a (changed) template. Standard templates keep only what differs from the shipped one.
static func save_tpl(wid: String, tpl: Dictionary) -> Dictionary:
	var w := _world(wid)
	if w.is_empty():
		return {}
	var t := sanitize(tpl.duplicate(true))
	var key := str(t["key"])
	var recs := _records(w)
	if WikiTplStd.has(key) and not (recs.get(key, {}) as Dictionary).has("own"):
		var rec := diff(WikiTplStd.get_template(key), t)
		if rec.is_empty():
			recs.erase(key)
		else:
			recs[key] = rec
	else:
		var own := t.duplicate(true)
		for k: String in ["builtin", "modified", "retired"]:
			own.erase(k)
		recs[key] = {"own": own, "retired": (t.get("retired", []) as Array).duplicate()}
	Wiki.save_world(w)
	return get_tpl(wid, key)


## The record that turns std into t ({} = no difference).
static func diff(raw_std: Dictionary, t: Dictionary) -> Dictionary:
	var std := sanitize(raw_std.duplicate(true))
	var dev := {}
	for p: String in PROPS:
		if t.get(p) != std.get(p):
			dev[p] = t[p]
	for p: String in LISTS:
		if not _same(t.get(p, []), std.get(p, [])):
			dev[p] = (t[p] as Array).duplicate(true)
	var retired: Array = t.get("retired", [])
	if dev.is_empty() and retired.is_empty():
		return {}
	var seen := {"fields": _keys_of(std["fields"]), "tabs": (std["tabs"] as Array).map(func(x: Array) -> String: return str(x[0])),
		"sections": (std["sections"] as Array).map(func(x: Array) -> String: return str(x[0]))}
	return {"dev": dev, "seen": seen, "retired": retired.duplicate()}


static func _same(a: Variant, b: Variant) -> bool:
	return JSON.stringify(a) == JSON.stringify(b)


## Back to the shipped standard template (values in the pages stay). Returns the removed record for undo.
static func reset(wid: String, key: String) -> Dictionary:
	var w := _world(wid)
	if w.is_empty() or not WikiTplStd.has(key):
		return {}
	var rec: Dictionary = _records(w).get(key, {})
	if rec.has("own"):
		return {}
	_records(w).erase(key)
	Wiki.save_world(w)
	return rec


## Put a record back (undo of reset / delete).
static func restore(wid: String, key: String, rec: Dictionary, category: String = "") -> void:
	var w := _world(wid)
	if w.is_empty():
		return
	if rec.is_empty():
		_records(w).erase(key)
	else:
		_records(w)[key] = rec.duplicate(true)
	if not category.is_empty():
		_place(w, key, category)
	Wiki.save_world(w)


## A new own template: from scratch or as a copy. Returns it.
static func create(wid: String, label: String, from_key: String = "", category: String = "") -> Dictionary:
	var w := _world(wid)
	if w.is_empty():
		return {}
	var name := clean_text(label)
	if name.is_empty():
		name = I18n.t("New template")
	var key := own_key(wid, name)
	var t: Dictionary
	if not from_key.is_empty() and exists(wid, from_key):
		t = get_tpl(wid, from_key)
		t["retired"] = []
	else:
		t = blank(name, key)
	t["key"] = key
	t["label"] = name
	t["builtin"] = false
	if from_key.is_empty() or not exists(wid, from_key):
		t["badge"] = clean_text(name).left(2)
	t["words"] = {I18n.language: [word(name)]}
	var recs := _records(w)
	var own := sanitize(t)
	for k: String in ["builtin", "modified", "retired"]:
		own.erase(k)
	recs[key] = {"own": own, "retired": []}
	var on := _on_map(w)
	on[key] = true
	_place(w, key, category if not category.is_empty() else (category_of(wid, from_key) if not from_key.is_empty() else WikiTplStd.MISC))
	Wiki.save_world(w)
	return get_tpl(wid, key)


## "Copy of …" in the same category, right after the original.
static func duplicate_tpl(wid: String, key: String) -> Dictionary:
	var src := get_tpl(wid, key)
	if src.is_empty():
		return {}
	return create(wid, I18n.t("Copy of %s") % I18n.t(str(src["label"])), key, category_of(wid, key))


## A template that starts empty (document: one tab, description, relations, secrets, references; no fields, no icon).
static func blank(label: String, key: String) -> Dictionary:
	return {"key": key, "label": label, "icon": "", "color": COLORS[abs(hash(label)) % COLORS.size()], "badge": label.left(2), "scope": "world",
		"combat": false, "family": false, "words": {}, "description": "", "fields": [],
		"tabs": [["general", "General##tab", false]],
		"sections": [["body", "general"], ["relations", "general"], ["secret", "general"], ["refs", "general"]], "builtin": false, "retired": []}


## Own templates only, and only while no page uses them. Returns the removed record ({} = not deleted).
static func delete_tpl(wid: String, key: String) -> Dictionary:
	var w := _world(wid)
	if w.is_empty() or not is_own(wid, key) or usage(wid, key) > 0:
		return {}
	var rec: Dictionary = _records(w)[key]
	_records(w).erase(key)
	_on_map(w).erase(key)
	for c: Dictionary in _stored_categories(w):
		(c["templates"] as Array).erase(key)
	Wiki.save_world(w)
	return rec


## Copy a template into another world. mode: "replace" (same key there) or "both" (a new key when taken). A select
## field whose source is a smart folder takes the folder along (WikiSmart.carry_sources: one like it there, or a copy;
## the pages and campaigns its rules name follow by name). report gets what could not be matched there
## (WikiSmart.report_text makes the GM's message of it). A template that is in no category there goes into the
## category it has here, where that world has it (_follow_category).
static func copy_to_world(wid: String, key: String, to_wid: String, mode: String = "both", report: Array = []) -> String:
	var t := get_tpl(wid, key).duplicate(true)
	if t.is_empty() or _world(to_wid).is_empty():
		return ""
	WikiSmart.carry_sources(t, wid, to_wid, report)
	var new_key := put(to_wid, t, mode)
	if not new_key.is_empty():
		_follow_category(wid, key, to_wid, new_key)
	return new_key


## A template copied into another world (new_key there, in no category yet) goes into the category it has in its own
## world, found there by id, else by name; this includes a category WikiSmart.carry_sources has just carried along for
## a smart folder (a folder of the template's own category would else find nothing there). A template the GM has put
## into a category there stays put; a category that world does not have is not made (it stays in "Other").
static func _follow_category(wid: String, key: String, to_wid: String, new_key: String) -> void:
	var cat := category_of(wid, key)
	if cat == WikiTplStd.MISC or category_of(to_wid, new_key) != WikiTplStd.MISC:
		return
	var label := ""
	for c: Dictionary in categories(wid):
		if str(c["id"]) == cat:
			label = I18n.t(str(c["label"]))
	var there := categories(to_wid).filter(func(c: Dictionary) -> bool: return str(c["id"]) != WikiTplStd.MISC)
	var target := ""
	for c: Dictionary in there:
		if str(c["id"]) == cat:
			target = cat
	if target.is_empty() and not label.is_empty():
		for c: Dictionary in there:
			if target.is_empty() and I18n.t(str(c["label"])) == label:
				target = str(c["id"])
	if not target.is_empty():
		set_category(to_wid, new_key, target)


## Put a whole template (from another world or a package) into a world. mode: "replace" (same key there) or "both" (a
## new own key when taken). Returns the key it has there ("" = no world).
static func put(to_wid: String, tpl: Dictionary, mode: String = "both") -> String:
	var t := tpl.duplicate(true)
	var key := str(t.get("key", ""))
	var w2 := _world(to_wid)
	if w2.is_empty() or key.is_empty():
		return ""
	var new_key := key
	if exists(to_wid, key) and mode != "replace":
		new_key = own_key(to_wid, I18n.t(str(t.get("label", key))))
	t["key"] = new_key
	if WikiTplStd.has(new_key):
		var rec := diff(WikiTplStd.get_template(new_key), t)
		if rec.is_empty():
			_records(w2).erase(new_key)
		else:
			_records(w2)[new_key] = rec
	else:
		var own := t.duplicate(true)
		for k: String in ["builtin", "modified", "retired"]:
			own.erase(k)
		_records(w2)[new_key] = {"own": own, "retired": (t.get("retired", []) as Array).duplicate()}
		_on_map(w2)[new_key] = true
	Wiki.save_world(w2)
	return new_key


static func own_key(wid: String, label: String) -> String:
	var base := OWN_PREFIX + safe_key(label).left(MAX_KEY - 4)
	if base == OWN_PREFIX:
		base = OWN_PREFIX + "template"
	var key := base
	var i := 2
	while exists(wid, key):
		key = "%s_%d" % [base, i]
		i += 1
	return key

# ================================================================ on / off

static func _on_map(w: Dictionary) -> Dictionary:
	if not (w.get("templates_on") is Dictionary):
		w["templates_on"] = {}
	return w["templates_on"]


static func is_on(wid: String, key: String) -> bool:
	var w := _world(wid)
	var on: Dictionary = _on_map(w) if not w.is_empty() else {}
	if on.has(key):
		return bool(on[key])
	return WikiTplStd.CORE.has(key) or is_own(wid, key)


static func set_on(wid: String, key: String, on: bool) -> void:
	var w := _world(wid)
	if w.is_empty() or is_on(wid, key) == on:
		return
	_on_map(w)[key] = on
	Wiki.save_world(w)


## The keys that "+ New", the slash menu and the start page offer.
static func enabled(wid: String) -> Array:
	return keys(wid).filter(func(k: String) -> bool: return is_on(wid, k))

# ================================================================ categories

static func _stored_categories(w: Dictionary) -> Array:
	if not (w.get("categories") is Array):
		var out: Array = []
		for c: Array in WikiTplStd.CATEGORIES:
			out.append({"id": c[0], "label": c[1], "templates": (c[2] as Array).duplicate()})
		w["categories"] = out
	return w["categories"]


## [{id, label, templates}] in display order; templates in no category come last under "misc".
static func categories(wid: String) -> Array:
	var w := _world(wid)
	var all := keys(wid)
	var out: Array = []
	var placed := {}
	var stored: Array = _stored_categories(w).duplicate(true) if not w.is_empty() else WikiTplStd.CATEGORIES.map(
		func(c: Array) -> Dictionary: return {"id": c[0], "label": c[1], "templates": (c[2] as Array).duplicate()})
	for c: Dictionary in stored:
		var ts: Array = []
		for k: Variant in c.get("templates", []):
			if all.has(str(k)) and not placed.has(str(k)):
				ts.append(str(k))
				placed[str(k)] = true
		out.append({"id": str(c["id"]), "label": str(c["label"]), "templates": ts})
	var misc: Array = all.filter(func(k: String) -> bool: return not placed.has(k))
	if not misc.is_empty():
		out.append({"id": WikiTplStd.MISC, "label": WikiTplStd.MISC_LABEL, "templates": misc})
	return out


static func category_of(wid: String, key: String) -> String:
	for c: Dictionary in categories(wid):
		if (c["templates"] as Array).has(key):
			return str(c["id"])
	return WikiTplStd.MISC


static func _place(w: Dictionary, key: String, cat_id: String) -> void:
	var cats := _stored_categories(w)
	for c: Dictionary in cats:
		(c["templates"] as Array).erase(key)
	for c: Dictionary in cats:
		if str(c["id"]) == cat_id:
			(c["templates"] as Array).append(key)
			return


## Move a template into a category (WikiTplStd.MISC = none). index < 0 = at the end.
static func set_category(wid: String, key: String, cat_id: String, index: int = -1) -> void:
	var w := _world(wid)
	if w.is_empty():
		return
	_place(w, key, cat_id)
	if index >= 0:
		for c: Dictionary in _stored_categories(w):
			if str(c["id"]) == cat_id:
				var ts: Array = c["templates"]
				ts.erase(key)
				ts.insert(clampi(index, 0, ts.size()), key)
	Wiki.save_world(w)


## A new category at the end. want_id: the id it gets when that is free (a category carried along from another world,
## WikiSmart); else one made from the label.
static func add_category(wid: String, label: String, want_id: String = "") -> String:
	var w := _world(wid)
	if w.is_empty():
		return ""
	var cats := _stored_categories(w)
	var taken := func(x: String) -> bool: return x == WikiTplStd.MISC or cats.any(func(c: Dictionary) -> bool: return str(c["id"]) == x)
	var base := "c_" + safe_key(label).left(20)
	var id := want_id.strip_edges() if not want_id.strip_edges().is_empty() and not taken.call(want_id.strip_edges()) else base
	var i := 2
	while taken.call(id):
		id = "%s_%d" % [base, i]
		i += 1
	cats.append({"id": id, "label": clean_text(label) if not clean_text(label).is_empty() else I18n.t("New category"), "templates": []})
	Wiki.save_world(w)
	return id


static func rename_category(wid: String, id: String, label: String) -> void:
	var w := _world(wid)
	var name := clean_text(label)
	if w.is_empty() or name.is_empty():
		return
	for c: Dictionary in _stored_categories(w):
		if str(c["id"]) == id:
			c["label"] = name
	Wiki.save_world(w)


## delta -1 = up, +1 = down.
static func move_category(wid: String, id: String, delta: int) -> void:
	var w := _world(wid)
	if w.is_empty():
		return
	var cats := _stored_categories(w)
	for i in cats.size():
		if str(cats[i]["id"]) == id:
			var j := clampi(i + delta, 0, cats.size() - 1)
			var c: Dictionary = cats[i]
			cats.remove_at(i)
			cats.insert(j, c)
			break
	Wiki.save_world(w)


## Its templates go to "misc". Returns the removed category for undo ({} = none).
static func delete_category(wid: String, id: String) -> Dictionary:
	var w := _world(wid)
	if w.is_empty():
		return {}
	var cats := _stored_categories(w)
	for i in cats.size():
		if str(cats[i]["id"]) == id:
			var c: Dictionary = cats[i]
			cats.remove_at(i)
			Wiki.save_world(w)
			return {"index": i, "category": c}
	return {}


static func restore_category(wid: String, removed: Dictionary) -> void:
	var w := _world(wid)
	if w.is_empty() or removed.is_empty():
		return
	var cats := _stored_categories(w)
	var c: Dictionary = removed["category"]
	for k: Variant in c["templates"]:
		for other: Dictionary in cats:
			(other["templates"] as Array).erase(k)
	cats.insert(clampi(int(removed["index"]), 0, cats.size()), c)
	Wiki.save_world(w)


## Category switch: all its templates on or off.
static func set_category_on(wid: String, id: String, on: bool) -> void:
	var w := _world(wid)
	if w.is_empty():
		return
	for c: Dictionary in categories(wid):
		if str(c["id"]) == id:
			for k: String in c["templates"]:
				_on_map(w)[k] = on
	Wiki.save_world(w)

# ================================================================ editing a template (in memory; save_tpl() stores)

static func field_keys(t: Dictionary) -> Array:
	return _keys_of(t.get("fields", []))


static func find_field(t: Dictionary, key: String) -> Dictionary:
	for f: Dictionary in t.get("fields", []):
		if str(f["key"]) == key:
			return f
	return {}


## A readable key from the label, never one in use or retired ("captain", "captain_2" …).
static func new_field_key(t: Dictionary, label: String) -> String:
	var base := safe_key(label)
	if base.is_empty():
		base = "field"
	var taken := field_keys(t) + (t.get("retired", []) as Array)
	var key := base
	var i := 2
	while taken.has(key) or LOCKED.has(key):
		key = "%s_%d" % [base, i]
		i += 1
	return key


static func add_field(t: Dictionary, label: String, type: String = "text") -> Dictionary:
	var f := {"key": new_field_key(t, label), "label": clean_text(label), "type": type if WikiTplStd.TYPES.has(type) else "text",
		"multi": false, "max": 0, "add_option": false, "create": false, "default": {}, "sources": [], "rel": "", "reverse": false}
	if f["type"] == "select":
		f["sources"] = [{"kind": "options", "options": []}]
	(t["fields"] as Array).append(f)
	if WikiTplStd.SECTION_TYPES.has(f["type"]):
		_insert_before_secret(t, "f:" + str(f["key"]))
	return f


static func remove_field(t: Dictionary, key: String) -> void:
	var fields: Array = t["fields"]
	for i in fields.size():
		if str(fields[i]["key"]) == key:
			fields.remove_at(i)
			break
	t["sections"] = (t["sections"] as Array).filter(func(s: Array) -> bool: return str(s[0]) != "f:" + key)
	if not (t.get("retired", []) as Array).has(key):
		if not (t.get("retired") is Array):
			t["retired"] = []
		(t["retired"] as Array).append(key)


## Changing the type keeps the stored values; section types get or lose their section.
static func set_field_type(t: Dictionary, key: String, type: String) -> void:
	var f := find_field(t, key)
	if f.is_empty() or not WikiTplStd.TYPES.has(type):
		return
	var was := WikiTplStd.SECTION_TYPES.has(str(f["type"]))
	var now := WikiTplStd.SECTION_TYPES.has(type)
	f["type"] = type
	if type == "select" and (f.get("sources", []) as Array).is_empty():
		f["sources"] = [{"kind": "options", "options": []}]
	if now and not was:
		_insert_before_secret(t, "f:" + key)
	elif was and not now:
		t["sections"] = (t["sections"] as Array).filter(func(s: Array) -> bool: return str(s[0]) != "f:" + key)


static func _first_tab(t: Dictionary) -> String:
	return str(t["tabs"][0][0]) if not (t["tabs"] as Array).is_empty() else "general"


static func _insert_before_secret(t: Dictionary, skey: String) -> void:
	var secs: Array = t["sections"]
	for s: Array in secs:
		if str(s[0]) == skey:
			return
	var ft := _first_tab(t)
	for i in secs.size():
		if str(secs[i][0]) == "secret" and str(secs[i][1]) == ft:
			secs.insert(i, [skey, ft])
			return
	var last := -1
	for i in secs.size():
		if str(secs[i][1]) == ft:
			last = i
	secs.insert(last + 1 if last >= 0 else secs.size(), [skey, ft])


static func set_combat(t: Dictionary, on: bool) -> void:
	t["combat"] = on
	_toggle_section(t, "combat", on)


static func set_family(t: Dictionary, on: bool) -> void:
	t["family"] = on
	_toggle_section(t, "family", on)


static func _toggle_section(t: Dictionary, skey: String, on: bool) -> void:
	var has := (t["sections"] as Array).any(func(s: Array) -> bool: return str(s[0]) == skey)
	if on and not has:
		(t["sections"] as Array).append([skey, _first_tab(t)])
	elif not on and has:
		t["sections"] = (t["sections"] as Array).filter(func(s: Array) -> bool: return str(s[0]) != skey)


static func add_tab(t: Dictionary, label: String) -> String:
	var base := safe_key(label)
	if base.is_empty():
		base = "tab"
	var have: Array = (t["tabs"] as Array).map(func(x: Array) -> String: return str(x[0]))
	var key := base
	var i := 2
	while have.has(key):
		key = "%s_%d" % [base, i]
		i += 1
	(t["tabs"] as Array).append([key, clean_text(label), false])
	return key


## At least one tab stays; the sections of a removed tab go to the first tab.
static func remove_tab(t: Dictionary, key: String) -> bool:
	var tabs: Array = t["tabs"]
	if tabs.size() <= 1:
		return false
	for i in tabs.size():
		if str(tabs[i][0]) == key:
			tabs.remove_at(i)
			break
	var ft := _first_tab(t)
	for s: Array in t["sections"]:
		if str(s[1]) == key:
			s[1] = ft
	return true


## Put a section into a tab ("" = hidden). Locked sections cannot be hidden. Returns false if refused.
static func move_section(t: Dictionary, skey: String, tab: String) -> bool:
	if tab.is_empty() and is_locked(t, skey):
		return false
	for s: Array in t["sections"]:
		if str(s[0]) == skey:
			s[1] = tab
			return true
	return false


## Description, secrets and every longtext / checklist / wares field are always shown.
static func is_locked(t: Dictionary, skey: String) -> bool:
	if LOCKED.has(skey):
		return true
	if skey.begins_with("f:"):
		return WikiTplStd.SECTION_TYPES.has(str(find_field(t, skey.substr(2)).get("type", "")))
	return false


## English label (I18n.t) of a section of t.
static func section_label(t: Dictionary, skey: String) -> String:
	if skey.begins_with("f:"):
		return str(find_field(t, skey.substr(2)).get("label", skey))
	if skey.begins_with("via:"):
		return skey.substr(4)
	var info := WikiTplStd.section_info(skey)
	return str(info[1]) if not info.is_empty() else skey


## The tabs a page shows: not hidden (template or page) and with at least one section.
static func visible_tabs(t: Dictionary, hidden_on_page: Array = []) -> Array:
	var out: Array = []
	for tab: Array in t["tabs"]:
		if bool(tab[2]) or hidden_on_page.has(tab[0]):
			continue
		if (t["sections"] as Array).any(func(s: Array) -> bool: return str(s[1]) == str(tab[0])):
			out.append(tab)
	return out


static func sections_in(t: Dictionary, tab: String) -> Array:
	return (t["sections"] as Array).filter(func(s: Array) -> bool: return str(s[1]) == tab).map(func(s: Array) -> String: return str(s[0]))

# ================================================================ cleaning (document "Regeln beim Laden und Speichern")

static func clean_text(s: Variant, max_len: int = MAX_TEXT) -> String:
	var out := str(s)
	for ch in ["<", ">", "\"", "'", "`"]:
		out = out.replace(ch, "")
	return out.strip_edges().left(max_len)


static func safe_key(s: String) -> String:
	var t := s.to_lower().replace("ä", "ae").replace("ö", "oe").replace("ü", "ue").replace("ß", "ss")
	var out := ""
	var last_us := true
	for ch in t:
		var ok := (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9")
		if ok:
			out += ch
			last_us = false
		elif not last_us:
			out += "_"
			last_us = true
	return out.trim_suffix("_").left(MAX_KEY)


static func _valid_key(s: Variant) -> bool:
	var k := str(s)
	if k.is_empty() or k.length() > MAX_KEY:
		return false
	for ch in k:
		if not ((ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "_"):
			return false
	return true


## A link word: lower case letters (umlauts too) and digits, no spaces.
static func word(s: String) -> String:
	var out := ""
	for ch in s.to_lower():
		if ch.is_valid_identifier() or (ch >= "0" and ch <= "9") or "äöüß".contains(ch):
			out += ch
	return out.replace("_", "").left(MAX_KEY)


static func _valid_color(s: Variant) -> bool:
	var c := str(s)
	if c.length() != 7 or not c.begins_with("#"):
		return false
	return c.substr(1).is_valid_hex_number()


static func sanitize(t: Dictionary) -> Dictionary:
	t["label"] = clean_text(t.get("label", ""))
	if str(t["label"]).is_empty():
		t["label"] = "Template"
	t["badge"] = clean_text(t.get("badge", ""), 3)
	t["description"] = clean_text(t.get("description", ""), MAX_DESCRIPTION)
	t["icon"] = str(t.get("icon", ""))
	t["start"] = str(t.get("start", "")).left(MAX_START)
	t["color"] = str(t.get("color", "")) if _valid_color(t.get("color", "")) else DEFAULT_COLOR
	t["scope"] = "campaign" if str(t.get("scope", "")) == "campaign" else "world"
	t["combat"] = bool(t.get("combat", false))
	t["family"] = bool(t.get("family", false))
	var words := {}
	if t.get("words") is Dictionary:
		for lang: Variant in t["words"]:
			var list: Array = []
			for wd: Variant in (t["words"][lang] if t["words"][lang] is Array else []):
				var x := word(str(wd))
				if not x.is_empty() and not list.has(x):
					list.append(x)
			if not list.is_empty():
				words[str(lang)] = list
	t["words"] = words
	if not (t.get("retired") is Array):
		t["retired"] = []
	# fields
	var fields: Array = []
	var seen := {}
	for f: Variant in (t.get("fields") if t.get("fields") is Array else []):
		if not (f is Dictionary) or not _valid_key((f as Dictionary).get("key", "")) or seen.has(str(f["key"])):
			continue
		seen[str(f["key"])] = true
		fields.append(_clean_field(f))
	t["fields"] = fields
	# tabs
	var tabs: Array = []
	var tab_keys: Array = []
	for tab: Variant in (t.get("tabs") if t.get("tabs") is Array else []):
		if not (tab is Array) or (tab as Array).size() < 2 or not _valid_key(tab[0]) or tab_keys.has(str(tab[0])):
			continue
		tab_keys.append(str(tab[0]))
		var label := clean_text(tab[1])
		tabs.append([str(tab[0]), label if not label.is_empty() else "Tab", bool(tab[2]) if (tab as Array).size() > 2 else false])
	if tabs.is_empty():
		tabs = [["general", "General##tab", false]]
		tab_keys = ["general"]
	t["tabs"] = tabs
	var ft := str(tabs[0][0])
	# sections
	var section_fields := {}
	for f: Dictionary in fields:
		if WikiTplStd.SECTION_TYPES.has(str(f["type"])):
			section_fields[str(f["key"])] = true
	var secs: Array = []
	var have := {}
	for s: Variant in (t.get("sections") if t.get("sections") is Array else []):
		if not (s is Array) or (s as Array).size() < 2:
			continue
		var sk := str(s[0])
		if have.has(sk):
			continue
		if sk.begins_with("f:"):
			if not section_fields.has(sk.substr(2)):
				continue
		elif sk.begins_with("via:"):
			pass
		elif WikiTplStd.section_info(sk).is_empty():
			continue
		if sk == "combat" and not t["combat"] or sk == "family" and not t["family"]:
			continue
		var tab := str(s[1])
		if not tab_keys.has(tab) and not tab.is_empty():
			tab = ft
		if tab.is_empty() and (LOCKED.has(sk) or sk.begins_with("f:")):
			tab = ft
		have[sk] = true
		secs.append([sk, tab])
	t["sections"] = secs
	for sk: String in ["body"]:
		if not have.has(sk):
			secs.insert(0, [sk, ft])
			have[sk] = true
	for f: Dictionary in fields:
		var sk := "f:" + str(f["key"])
		if section_fields.has(str(f["key"])) and not have.has(sk):
			_insert_before_secret(t, sk)
			have[sk] = true
	if not have.has("secret"):
		secs.append(["secret", ft])
	if t["combat"] and not have.has("combat"):
		secs.append(["combat", ft])
	if t["family"] and not have.has("family"):
		secs.append(["family", ft])
	return t


static func _clean_field(f: Dictionary) -> Dictionary:
	var out := {"key": str(f["key"]), "label": clean_text(f.get("label", "")), "type": str(f.get("type", "text")),
		"multi": bool(f.get("multi", false)), "max": maxi(0, int(f.get("max", 0))), "add_option": bool(f.get("add_option", false)),
		"create": bool(f.get("create", false)), "default": f.get("default", {}) if f.get("default") is Dictionary else {},
		"sources": [], "rel": str(f.get("rel", "")), "reverse": bool(f.get("reverse", false))}
	if f.get("aka") is Array and not (f["aka"] as Array).is_empty():
		out["aka"] = (f["aka"] as Array).map(func(x: Variant) -> String: return clean_text(x)).filter(func(x: String) -> bool: return not x.is_empty())
	if str(out["label"]).is_empty():
		out["label"] = str(out["key"])
	if not WikiTplStd.TYPES.has(out["type"]):
		out["type"] = "text"
	if not out["rel"].is_empty() and Wiki.relation(out["rel"]).is_empty():
		out["rel"] = ""
		out["reverse"] = false
	if out["type"] in ["select", "wares"]:
		for s: Variant in (f.get("sources") if f.get("sources") is Array else []):
			var cs := WikiSource.clean_source(s)
			if not cs.is_empty():
				(out["sources"] as Array).append(cs)
		if out["sources"].is_empty() and out["type"] == "select":
			out["sources"] = [{"kind": "options", "options": []}]
	return out
