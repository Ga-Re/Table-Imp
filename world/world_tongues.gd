class_name WorldTongues
extends RefCounted
## Which languages a people speaks: dwarves Dwarvish, gnomes Gnomish … (assets/data/generators/tongues.json). A page
## "People & culture" of the world says it for its people (field "languages"), else what the GM chose in the world window
## (WorldPrefs languages.species), else the usual. NPCs and characters get the languages of their people when it is chosen
## (`follow`); what somebody changed by hand stays.
## A language is a key of the rules ("dwarvish") or the name of one of the world.

const COMMON := "common"
const FIELD := "languages"

static var _keys := {}                   # name in any language -> key of a language
static var _names := {}                  # name of a people -> its key


static func _read() -> void:
	if not _keys.is_empty():
		return
	var d := GenEngine.data("tongues")
	for k: String in d.get("languages", {}):
		_keys[k] = k
		for n: Variant in d["languages"][k]:
			_keys[str(n).to_lower()] = k
	for k: String in d.get("species", {}):
		_names[k] = k
		for n: Variant in d["species"][k]["names"]:
			_names[str(n)] = k

# ================================================================ names

## The key of a language written in any way ("Zwergisch" -> "dwarvish"); one the rules do not know stays as it is.
static func key(text: String) -> String:
	_read()
	return str(_keys.get(text.strip_edges().to_lower(), text.strip_edges()))


static func label(k: String) -> String:
	var names: Variant = (GenEngine.data("tongues").get("languages", {}) as Dictionary).get(k)
	return GenEngine.loc(names) if names is Array else k


static func text(list: Array) -> String:
	return ", ".join(PackedStringArray(list.map(func(k: Variant) -> String: return label(str(k)))))


## The key of a people: "Zwergin", "Dwarf" -> "dwarf"; an unknown one by its name, like WorldPrefs.slug.
static func species(name: String) -> String:
	_read()
	var low := name.get_slice("(", 0).strip_edges().to_lower()
	return str(_names[low]) if _names.has(low) else Store.slugify(low, 80)


## [[key, name]] of every language there is in a world, Common first.
static func all(wid: String) -> Array:
	_read()
	var own := WorldPrefs.languages(wid)
	var out: Array = []
	if own.is_empty() or not bool(WorldPrefs.sec(wid, "languages")["only"]):
		for k: String in GenEngine.data("tongues").get("languages", {}):
			out.append([k, label(k)])
	out.append_array(Array(own).filter(func(n: String) -> bool: return key(n) == n or out.is_empty()).map(func(n: String) -> Array: return [n, n]))
	out.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] == COMMON if (a[0] == COMMON) != (b[0] == COMMON) else str(a[1]).naturalnocasecmp_to(str(b[1])) < 0)
	return out


## A name for the language of a people that has none yet: "Naga" -> "Nagaish" / "Nagaisch".
static func suggest(people: String) -> String:
	var s := people.get_slice("(", 0).strip_edges()
	if s.is_empty():
		return ""
	while s.length() > 3 and s.right(1).to_lower() in ["e", "n", "s"] and GenEngine.lang_of() == "de":
		s = s.left(-1)
	return s + ("isch" if GenEngine.lang_of() == "de" else "ish")

# ================================================================ peoples

## What a people speaks as a rule; "Hill Dwarf" and "Hügelzwerg" like their people. [] = nothing special or unknown.
static func usual(slug: String) -> Array:
	_read()
	var all_of: Dictionary = GenEngine.data("tongues").get("species", {})
	if all_of.has(slug):
		return (all_of[slug]["languages"] as Array).duplicate()
	var best := ""
	for n: String in _names:
		if n.length() > maxi(best.length(), 2) and slug.ends_with(Store.slugify(n)):
			best = n
	return (all_of[_names[best]]["languages"] as Array).duplicate() if not best.is_empty() else []


## Do we know this people at all (humans have no language of their own, yet they are known)?
static func knows(slug: String) -> bool:
	_read()
	return (GenEngine.data("tongues").get("species", {}) as Dictionary).has(slug) or not usual(slug).is_empty()


static func own(wid: String) -> Dictionary:
	var d: Variant = WorldPrefs.sec(wid, "languages")["species"]
	return d if d is Dictionary else {}


## The languages in the field of a page, as keys.
static func on_page(n: Dictionary) -> Array:
	var v: Variant = Wiki.field(n, FIELD)
	var out: Array = []
	for x: Variant in (v if v is Array else str(v).split(",", false)):
		var k := key(str(x))
		if not k.is_empty() and not out.has(k):
			out.append(k)
	return out


## The page "People & culture" of a people with languages ({} = none).
static func culture(wid: String, slug: String) -> Dictionary:
	for p: Dictionary in Wiki.pages(wid, "culture"):
		if species(str(p["title"])) == slug and not on_page(p).is_empty():
			return p
	return {}


## {known, list}: the languages of a people besides the one everybody speaks.
static func of(wid: String, slug: String) -> Dictionary:
	if slug.is_empty():
		return {"known": false, "list": []}
	var page := culture(wid, slug)
	if not page.is_empty():
		return {"known": true, "list": on_page(page)}
	if own(wid).get(slug) is Array:
		return {"known": true, "list": (own(wid)[slug] as Array).map(func(x: Variant) -> String: return str(x))}
	var there := all(wid).map(func(l: Array) -> String: return str(l[0]))
	return {"known": knows(slug), "list": usual(slug).filter(func(k: Variant) -> bool: return there.has(str(k)))}


## Everything somebody of this people speaks. [] = the languages do not follow the people, or it is unknown.
static func spoken(wid: String, slug: String) -> Array:
	if wid.is_empty() or not bool(WorldPrefs.sec(wid, "languages")["follow"]):
		return []
	var o := of(wid, slug)
	if not bool(o["known"]):
		return []
	var out: Array = []
	var every := str(WorldPrefs.sec(wid, "languages")["everyone"])
	if not every.is_empty() and all(wid).any(func(l: Array) -> bool: return str(l[0]) == every):
		out.append(every)
	for k: String in o["list"]:
		if not out.has(k):
			out.append(k)
	return out

# ================================================================ pages of people

## What the field "species" of a page says, as the key of a people. A linked page counts by its title.
static func people_of(n: Dictionary) -> String:
	var v: Variant = Wiki.field(n, "species")
	var s := str((v as Array)[0]) if v is Array and not (v as Array).is_empty() else ("" if v is Array else str(v))
	if s.begins_with("[["):
		s = s.trim_prefix("[[").trim_suffix("]]").get_slice("|", 0)
	return species(s)


## Another people was put on a page (was = people_of before): its languages follow as long as nobody changed them.
## Changes n, saves nothing. -> true = something changed
static func follow(n: Dictionary, was: String) -> bool:
	var wid := Wiki.world_id_of(n)
	var now := people_of(n)
	if now.is_empty() or now == was or not has_field(wid, n):
		return false
	var to := follow_list(wid, on_page(n), was, now)
	if to == on_page(n):
		return false
	put(n, to)
	return true


## The languages after a change of the people from `was` to `now`.
static func follow_list(wid: String, list: Array, was: String, now: String) -> Array:
	if not list.is_empty() and list != spoken(wid, was):
		return list
	var to := spoken(wid, now)
	return to if not to.is_empty() else list


static func has_field(wid: String, n: Dictionary) -> bool:
	return not WikiTpl.find_field(WikiTpl.get_tpl(wid, Wiki.kind_of(n)), FIELD).is_empty()


static func put(n: Dictionary, list: Array) -> void:
	(n["extra"] as Dictionary).erase(WikiSource.REF_PREFIX + FIELD)
	Wiki.set_field(n, FIELD, list.map(stored), false)


## As it stands in the field: "common" is an option of the template, the others are written out.
static func stored(k: Variant) -> String:
	return COMMON if str(k) == COMMON else label(str(k))


## People of the world whose page says who they are but not what they speak: [page id].
static func silent(wid: String) -> Array:
	var out: Array = []
	for p: Dictionary in Wiki.pages(wid):
		if Wiki.kind_of(p) in ["npc", "pc"] and on_page(p).is_empty() and has_field(wid, p) and not spoken(wid, people_of(p)).is_empty():
			out.append(str(p["id"]))
	return out


static func fill_in(wid: String) -> int:
	var done := 0
	for id: String in silent(wid):
		var n := Notes.get_note(id)
		if not n.is_empty():
			put(n, spoken(wid, people_of(n)))
			Notes.save_note(n)
			done += 1
	return done
