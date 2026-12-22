class_name WikiFilter
extends RefCounted
## What the wiki list's filter lets through (static, headless-safe). The choices live in the list's prefs; every one but
## the scope and the age is a list, so several can be chosen (a plain text, as older versions saved it, counts as one):
##   cat, tpl   categories and templates. A category means all of it, unless templates of it are chosen too
##   tag        tags; tag_all = true: an entry needs all of them, else one is enough      not_tag  tags it must not have
##   know       "known" | "rumour" | "unknown": what the players of the campaign know
##   missing    "tags" | "summary": entries that still lack it (one of the chosen is enough)
##   age        "1" | "7" | "30": edited within that many days
##   scope      "both" | "world" | "campaign" | "all" (WikiList.visible_pages applies it)
## Within a group one hit is enough, the groups all have to agree.

const LISTS := ["cat", "tpl", "tag", "not_tag", "know", "missing"]
const KNOW := ["known", "rumour", "unknown"]
const MISSING := [["tags", "Without tags"], ["summary", "Without a short description"]]
const AGES := [["1", "Last 24 hours"], ["7", "Last 7 days"], ["30", "Last 30 days"]]
const SCOPES := [["both", "World + campaign"], ["world", "Only the world"], ["campaign", "Only this campaign"], ["all", "All campaigns"]]


static func picked(prefs: Dictionary, key: String) -> Array:
	var v: Variant = prefs.get(key, [])
	var out: Array = []
	for x: Variant in (v if v is Array else [v]):
		var s := str(x).strip_edges()
		if not s.is_empty() and not out.has(s):
			out.append(s)
	return out


static func put(prefs: Dictionary, key: String, values: Array) -> void:
	if values.is_empty():
		prefs.erase(key)
	else:
		prefs[key] = values


static func toggle(prefs: Dictionary, key: String, value: String) -> void:
	var l := picked(prefs, key)
	if l.has(value):
		l.erase(value)
	else:
		l.append(value)
	put(prefs, key, l)


static func scope(prefs: Dictionary) -> String:
	var s := str(prefs.get("scope", "both"))
	return s if SCOPES.any(func(x: Array) -> bool: return x[0] == s) else "both"


## How many choices are made (the badge of the filter button).
static func count(prefs: Dictionary) -> int:
	var n := 0
	for k: String in LISTS:
		n += picked(prefs, k).size()
	return n + (1 if not str(prefs.get("age", "")).is_empty() else 0) + (1 if scope(prefs) != "both" else 0)


static func reset(prefs: Dictionary) -> void:
	for k: String in LISTS + ["age", "scope", "tag_all"]:
		prefs.erase(k)


## The choices of prefs, ready to test many entries. know_cid: whose players' knowledge counts ("" = nobody's).
static func compile(wid: String, prefs: Dictionary, know_cid: String) -> Test:
	var t := Test.new()
	t.wid = wid
	t.know_cid = know_cid
	t.cats = picked(prefs, "cat")
	t.tpls = picked(prefs, "tpl")
	for k: String in t.tpls:
		t.refined[t.category(k)] = true
	t.tags = picked(prefs, "tag").map(func(x: String) -> String: return x.to_lower())
	t.not_tags = picked(prefs, "not_tag").map(func(x: String) -> String: return x.to_lower())
	t.all_tags = bool(prefs.get("tag_all", false))
	t.know = picked(prefs, "know") if not know_cid.is_empty() else []
	t.missing = picked(prefs, "missing")
	var days := int(str(prefs.get("age", "")))
	t.since = int(Time.get_unix_time_from_system()) - days * 86400 if days > 0 else 0
	return t


class Test extends RefCounted:
	var wid := ""
	var know_cid := ""
	var cats: Array = []
	var tpls: Array = []
	var refined: Dictionary = {}          # category id -> true: templates of it are chosen
	var tags: Array = []
	var not_tags: Array = []
	var all_tags := false
	var know: Array = []
	var missing: Array = []
	var since := 0
	var _cat_of: Dictionary = {}

	func category(tpl: String) -> String:
		if not _cat_of.has(tpl):
			_cat_of[tpl] = WikiTpl.category_of(wid, tpl)
		return _cat_of[tpl]

	## Does anything narrow the list (besides the scope)?
	func active() -> bool:
		return by_kind() or not (tags.is_empty() and not_tags.is_empty() and know.is_empty() and missing.is_empty()) or since > 0

	func by_kind() -> bool:
		return not cats.is_empty() or not tpls.is_empty()

	## Can entries of this category be in the list at all?
	func shows_category(cat: String) -> bool:
		return not by_kind() or cats.has(cat) or refined.has(cat)

	## skip: a group left out ("kind" | "tag" | "know" | "missing" | "age"), for the counts at the choices of that group.
	func passes(p: Dictionary, skip: String = "") -> bool:
		if skip != "kind" and by_kind():
			var k := Wiki.kind_of(p)
			var c := category(k)
			if not tpls.has(k) and (not cats.has(c) or refined.has(c)):
				return false
		if since > 0 and skip != "age" and int(p.get("mtime", 0)) < since:
			return false
		if not know.is_empty() and skip != "know" and not know.has(Wiki.known(know_cid, str(p["id"]))):
			return false
		if not missing.is_empty() and skip != "missing" and not missing.any(func(m: String) -> bool: return lacks(p, m)):
			return false
		if not tags.is_empty() or not not_tags.is_empty():
			var have := (p.get("tags", []) as Array).map(func(t: Variant) -> String: return str(t).to_lower())
			if not_tags.any(func(t: String) -> bool: return have.has(t)):
				return false
			if not tags.is_empty() and skip != "tag":
				var has := func(t: String) -> bool: return have.has(t)
				if not (tags.all(has) if all_tags else tags.any(has)):
					return false
		return true

	static func lacks(p: Dictionary, what: String) -> bool:
		return (p.get("tags", []) as Array).is_empty() if what == "tags" else str(Wiki.field(p, "summary")).strip_edges().is_empty()
