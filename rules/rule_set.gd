class_name RuleSet
extends RefCounted
## One loaded rules package (design 2.2, format 3.2): the data plus the edition adapter, with lookups.
## Pure: nothing here touches the workspace (RuleSets loads and caches the installed ones).
## Names are data ({en, de, …} → I18n.language, then en, then the slug); they are never passed through tr().

var id := ""
var edition := "2024"                 # "2024" | "2014"
var system := ""                      # compendium system id ("dnd5e-2024" | "dnd5e-2014")
var data: Dictionary = {}
var adapter: RulesAdapter
var origin := "official"              # "official" | "file" | "package:<pkg id>"
var version := ""

var _spell_lists: Dictionary = {}     # class slug -> PackedStringArray (cache)
var _lineage_owner: Dictionary = {}   # lineage slug -> species slug


## A rule set from package data; null (with a warning) when RulesSchema finds errors.
static func from_data(d: Dictionary, p_origin := "official") -> RuleSet:
	var errs := RulesSchema.check(d)
	if not errs.is_empty():
		push_warning("RuleSet: invalid rules package %s: %s" % [str(d.get("id", "?")), errs[0]])
		return null
	var rs := RuleSet.new()
	rs.data = d
	rs.id = str(d.get("id", ""))
	rs.edition = str(d.get("edition", "2024"))
	rs.system = str(d.get("system", "dnd5e-" + rs.edition))
	rs.version = str(d.get("version", ""))
	rs.origin = p_origin
	if rs.edition == "2014":
		rs.adapter = Rules2014.new()
	else:
		rs.adapter = Rules2024.new()
	for sp: Variant in rs.table("species"):
		var lin: Variant = (rs.table("species")[sp] as Dictionary).get("lineages", {})
		if lin is Dictionary:
			for l: Variant in lin:
				rs._lineage_owner[str(l)] = str(sp)
	return rs


## A top-level table of the data ({} when missing).
func table(key: String) -> Dictionary:
	var t: Variant = data.get(key)
	return t if t is Dictionary else {}


func core(key: String, default: Variant = null) -> Variant:
	return table("core").get(key, default)


## Localized title (data.title[lang] → en).
func title() -> String:
	return localized(data.get("title", id), id)


## Text of a name value: a string, or {lang: text} in the UI language, then English; `fallback` when empty.
static func localized(v: Variant, fallback: String = "") -> String:
	if v is String and not (v as String).is_empty():
		return v
	if v is Dictionary:
		var d: Dictionary = v
		var t := str(d.get(I18n.language, ""))
		if t.is_empty():
			t = str(d.get("en", ""))
		if t.is_empty() and not d.is_empty():
			t = str(d.values()[0])
		if not t.is_empty():
			return t
	return fallback


## Display name of a rules key. kind: class|subclass|species|lineage|background|feat|feature|spell|item|magic_item|armor|
## weapon|gear|skill|language|tool|damage|ability|armor_cat|weapon_prop|mastery|condition. Falls back to a readable slug.
func name_of(kind: String, slug: String) -> String:
	if slug.is_empty():
		return ""
	if kind == "language" and WorldPrefs.all_languages().has(slug):
		return slug
	var row: Dictionary = {}
	match kind:
		"class":
			row = klass(slug)
		"subclass":
			row = subclass(slug)
		"species":
			row = species(slug)
		"lineage":
			row = lineage(slug)
		"background":
			row = background(slug)
		"feat":
			row = feat(slug)
		"feature", "trait":
			row = feature(slug)
		"spell":
			row = spell(slug)
		"armor":
			row = armor(slug)
		"weapon":
			row = weapon(slug)
		"gear":
			row = gear(slug)
		"magic_item":
			row = magic_item(slug)
		"item":
			var s := slug.trim_prefix("item:")
			if slug.begins_with("magic_item:"):
				row = magic_item(slug.trim_prefix("magic_item:"))
			else:
				row = item_row(s)
		_:
			var names: Variant = table("core").get("names", {})
			if names is Dictionary and (names as Dictionary).get(kind) is Dictionary:
				var v: Variant = (names[kind] as Dictionary).get(slug)
				if v != null:
					return localized(v, pretty(slug))
	if row.has("name"):
		return localized(row["name"], pretty(slug))
	return pretty(slug)


## "sleight-of-hand" → "Sleight of hand"; "item:chain-mail" → "Chain mail".
static func pretty(slug: String) -> String:
	var s := slug.get_slice(":", slug.get_slice_count(":") - 1).replace("-", " ").replace("_", " ").strip_edges()
	return s.substr(0, 1).to_upper() + s.substr(1) if not s.is_empty() else ""


func klass(slug: String) -> Dictionary:
	return _row("classes", slug)


func subclass(slug: String) -> Dictionary:
	return _row("subclasses", slug)


func species(slug: String) -> Dictionary:
	return _row("species", slug)


## A lineage/legacy/ancestry (2024) or subrace (2014) by its slug; species_slug narrows the search.
func lineage(slug: String, species_slug: String = "") -> Dictionary:
	var owner := species_slug if not species_slug.is_empty() else str(_lineage_owner.get(slug, ""))
	var lin: Variant = species(owner).get("lineages", {})
	if lin is Dictionary and (lin as Dictionary).get(slug) is Dictionary:
		return lin[slug]
	return {}


func lineages_of(species_slug: String) -> PackedStringArray:
	var lin: Variant = species(species_slug).get("lineages", {})
	return PackedStringArray((lin as Dictionary).keys()) if lin is Dictionary else PackedStringArray()


func background(slug: String) -> Dictionary:
	return _row("backgrounds", slug)


func feat(slug: String) -> Dictionary:
	return _row("feats", slug)


func feature(fid: String) -> Dictionary:
	return _row("features", fid)


func armor(slug: String) -> Dictionary:
	return _row("armor", slug)


func weapon(slug: String) -> Dictionary:
	return _row("weapons", slug)


func gear(slug: String) -> Dictionary:
	return _row("gear", slug)


func magic_item(slug: String) -> Dictionary:
	return _row("magic_items", slug)


## A mundane item from armor, weapons or gear.
func item_row(slug: String) -> Dictionary:
	var r := armor(slug)
	if r.is_empty():
		r = weapon(slug)
	if r.is_empty():
		r = gear(slug)
	return r


## Spell index row: {name, level, school, classes, ritual, concentration, save, attack, damage}.
func spell(slug: String) -> Dictionary:
	return _row("spells", slug)


## Slugs of the spells on a class list (the class's cast.list, else its slug) – from the rules spell index only.
func spell_list(class_slug: String) -> PackedStringArray:
	if _spell_lists.has(class_slug):
		return _spell_lists[class_slug]
	var list_id := class_slug
	var cast: Variant = klass(class_slug).get("cast", {})
	if cast is Dictionary and not str((cast as Dictionary).get("list", "")).is_empty():
		list_id = str(cast["list"])
	var out := PackedStringArray()
	var spells := table("spells")
	for s: Variant in spells:
		var row: Variant = spells[s]
		if row is Dictionary and (row as Dictionary).get("classes") is Array and list_id in (row["classes"] as Array):
			out.append(str(s))
	out.sort()
	_spell_lists[class_slug] = out
	return out


## Spell replacement mode of a class: what "spells"|"cantrips" → level_up_one|long_rest_one|long_rest_any|never.
func swap_mode(class_slug: String, what: String) -> String:
	var cast := cast_of(class_slug)
	if cast.is_empty():
		return "never"
	var swap: Variant = cast.get("swap", {})
	if swap is Dictionary:
		var m := str((swap as Dictionary).get(what, ""))
		if m in RulesSchema.SWAP_MODES:
			return m
	return "never"


## The class's spellcasting block ({} for non-casters).
func cast_of(class_slug: String) -> Dictionary:
	var cast: Variant = klass(class_slug).get("cast", {})
	return cast if cast is Dictionary else {}


## Row of a class table at a class level (1..20); {} when missing.
func class_row(class_slug: String, class_level: int) -> Dictionary:
	var rows: Variant = klass(class_slug).get("levels", [])
	if rows is Array and class_level >= 1 and class_level <= (rows as Array).size() and rows[class_level - 1] is Dictionary:
		return rows[class_level - 1]
	return {}


## A class table column at a class level: columns.<col>[level-1], else the row's x.<col>; 0 when missing.
func class_col(class_slug: String, col: String, class_level: int) -> int:
	if class_level < 1:
		return 0
	var cols: Variant = klass(class_slug).get("columns", {})
	if cols is Dictionary and (cols as Dictionary).get(col) is Array:
		var arr: Array = cols[col]
		if arr.is_empty():
			return 0
		return Store.i(arr[mini(class_level, arr.size()) - 1])
	var x: Variant = class_row(class_slug, class_level).get("x", {})
	if x is Dictionary:
		return Store.i((x as Dictionary).get(col, 0))
	return 0


## Spell slots of a class at its level from its own table: [max of level 1, 2, …] without trailing zeros.
func class_slots(class_slug: String, class_level: int) -> Array:
	var s: Variant = class_row(class_slug, class_level).get("s", [])
	var out: Array = []
	if s is Array:
		for v: Variant in s:
			out.append(Store.i(v))
	while not out.is_empty() and int(out[-1]) == 0:
		out.pop_back()
	return out


func classes() -> PackedStringArray:
	return _keys("classes")


func species_list() -> PackedStringArray:
	return _keys("species")


func backgrounds() -> PackedStringArray:
	return _keys("backgrounds")


## Feat slugs (optionally of one category: origin|general|fighting_style|epic_boon). The ASI option itself
## ("ability-score-improvement", flagged asi_option) is never listed: an ASI level offers it separately (2.8 (11)).
func feats(category := "") -> PackedStringArray:
	var out := PackedStringArray()
	var ft := table("feats")
	for slug: Variant in ft:
		var f: Dictionary = ft[slug] if ft[slug] is Dictionary else {}
		if is_asi_option(str(slug)):
			continue
		if not category.is_empty() and str(f.get("category", "")) != category:
			continue
		out.append(str(slug))
	out.sort()
	return out


## True for the feat that IS the ability score improvement option (2024 "Ability Score Improvement").
func is_asi_option(feat_slug: String) -> bool:
	return feat_slug == "ability-score-improvement" or bool(feat(feat_slug).get("asi_option", false))


func subclasses_of(class_slug: String) -> PackedStringArray:
	var out := PackedStringArray()
	var subs := table("subclasses")
	for s: Variant in subs:
		if subs[s] is Dictionary and str((subs[s] as Dictionary).get("class", "")) == class_slug:
			out.append(str(s))
	out.sort()
	return out


func skill_ability(skill: String) -> String:
	var sk: Variant = core("skills", {})
	return str((sk as Dictionary).get(skill, "")) if sk is Dictionary else ""


func skills() -> PackedStringArray:
	var sk: Variant = core("skills", {})
	var out := PackedStringArray((sk as Dictionary).keys()) if sk is Dictionary else PackedStringArray()
	out.sort()
	return out


func abilities() -> PackedStringArray:
	var a: Variant = core("abilities", RulesSchema.ABILITIES)
	return PackedStringArray(a if a is Array else RulesSchema.ABILITIES)


func pb(level: int) -> int:
	var t: Variant = core("pb", [])
	var l := clampi(level, 1, 20)
	if t is Array and (t as Array).size() >= l:
		return Store.i(t[l - 1], 2)
	return 2 + (l - 1) / 4


## XP needed for a level (1..20); -1 beyond the table.
func xp_for(level: int) -> int:
	var t: Variant = core("xp", [])
	if t is Array and level >= 1 and level <= (t as Array).size():
		return Store.i(t[level - 1])
	return -1


func level_for_xp(xp: int) -> int:
	var t: Variant = core("xp", [])
	var lv := 1
	if t is Array:
		for i in (t as Array).size():
			if xp >= Store.i(t[i]):
				lv = i + 1
	return lv


## Values of a list id (2.5 choose.from): lists.<id>, core tables and built-ins. [] = unknown (not validated).
func list_values(id_or_list: Variant) -> Array:
	if id_or_list is Array:
		return id_or_list
	if not (id_or_list is String):
		return []
	var lid: String = id_or_list
	var out := _list_of(lid)
	return out + Array(WorldPrefs.all_languages()) if lid in ["languages", "standard_languages", "rare_languages"] else out


func _list_of(lid: String) -> Array:
	var lists := table("lists")
	if lists.get(lid) is Array:
		return lists[lid]
	var tools: Variant = core("tools", {})
	var langs: Variant = core("languages", {})
	match lid:
		"skills":
			return Array(skills())
		"abilities":
			return Array(abilities())
		"standard_languages":
			return _sub(langs, "standard")
		"rare_languages":
			return _sub(langs, "rare")
		"languages":
			return _sub(langs, "standard") + _sub(langs, "rare")
		"artisan_tools":
			return _sub(tools, "artisan")
		"instruments":
			return _sub(tools, "instruments")
		"gaming":
			return _sub(tools, "gaming")
		"other_tools":
			return _sub(tools, "other")
		"tools":
			var all: Array = []
			if tools is Dictionary:
				for k: Variant in tools:
					all.append_array(_sub(tools, str(k)))
			return all
		"weapons":
			return Array(_keys("weapons"))
		"martial_weapons", "simple_weapons":
			var cat := "martial" if lid == "martial_weapons" else "simple"
			var out: Array = []
			for w: String in _keys("weapons"):
				if str(weapon(w).get("cat", "")) == cat:
					out.append(w)
			return out
		"mastery_weapons":
			var out2: Array = []
			for w: String in _keys("weapons"):
				if not str(weapon(w).get("mastery", "")).is_empty():
					out2.append(w)
			return out2
		"armor":
			return Array(_keys("armor"))
		"origin_feats":
			return Array(feats("origin"))
		"general_feats":
			return Array(feats("general"))
		"fighting_style_feats":
			return Array(feats("fighting_style"))
		"epic_boon_feats":
			return Array(feats("epic_boon"))
		"feats":
			return Array(feats())
		"sizes":
			return _sub(table("core"), "sizes")
		"classes":
			return Array(classes())
	if tools is Dictionary and (tools as Dictionary).get(lid) is Array:
		return tools[lid]
	if langs is Dictionary and (langs as Dictionary).get(lid) is Array:
		return langs[lid]
	if lid.begins_with("feats:"):
		return Array(feats(lid.substr(6)))
	if lid.begins_with("class_skills:"):
		var sk: Variant = klass(lid.substr(13)).get("skills", {})
		return list_values((sk as Dictionary).get("from", [])) if sk is Dictionary else []
	if lid.begins_with("spells:"):
		# spells:<class>[:<level>]
		var parts := lid.split(":")
		var lst := Array(spell_list(parts[1])) if parts.size() > 1 else []
		if parts.size() > 2 and parts[2].is_valid_int():
			var lv := parts[2].to_int()
			return lst.filter(func(s: Variant) -> bool: return Store.i(spell(str(s)).get("level", -1)) == lv)
		return lst
	return []


## Item reference "item:<slug>" or "magic_item:<slug>" of a bare slug (armor/weapons/gear first, then magic items); "" if unknown.
func item_ref(slug: String) -> String:
	if slug.begins_with("item:") or slug.begins_with("magic_item:"):
		return slug
	if not item_row(slug).is_empty():
		return "item:" + slug
	if not magic_item(slug).is_empty():
		return "magic_item:" + slug
	return ""


func _row(key: String, slug: String) -> Dictionary:
	var t := table(key)
	var r: Variant = t.get(slug)
	return r if r is Dictionary else {}


func _keys(key: String) -> PackedStringArray:
	var out := PackedStringArray(table(key).keys())
	out.sort()
	return out


static func _sub(d: Variant, key: String) -> Array:
	if d is Dictionary and (d as Dictionary).get(key) is Array:
		return (d as Dictionary)[key]
	return []
