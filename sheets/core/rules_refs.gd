class_name RulesRefs
extends RefCounted
## Rules keys (slugs of the rules packages) ⇄ compendium entries: display names, long texts, spell and item cards. Texts only:
## everything the rules helper VALIDATES lives in the rules package. Works on the compendium alone (never on a RuleSet), so
## every function takes the compendium system string ("dnd5e-2024", "dnd5e-2014").
##
## The index (system, compendium type, slug) -> [entry ids] covers the ENABLED sources; it is rebuilt lazily after
## Compendium.changed (reindex()). A second index by the slug of the entry's English name catches sources whose keys
## differ from the rules slugs. Preference when several sources have the entry: a source in the UI language first
## (German UI -> srd521-de), then any SRD source, then any. Nothing from the compendium is stored – only slugs are.

## Compendium types that are indexed (monsters are not rules keys).
const TYPES := ["class", "subclass", "species", "background", "feat", "spell", "item", "magic_item", "condition", "rule"]
## Key prefixes of SRD sources that are not part of the rules slug ("srd-2024_cleric" -> "cleric").
const PREFIXES := ["srd-2024_", "srd-2014_", "srd_"]

static var _by_slug: Dictionary = {}    # "system|type|slug" -> Array of entry ids
static var _by_name: Dictionary = {}    # "system|type|slugified English name" -> Array of entry ids
static var _src: Dictionary = {}        # source id -> {lang, srd}
static var _dirty := true
static var _hooked := false
static var _heading_re: RegEx
static var _level_re: RegEx


## The rules slug of an entry id or index row: "srd521-de:class:fighter" -> "fighter",
## "open5e-srd-2024:class:srd-2024_cleric" -> "cleric", "srd_cleric" -> "cleric", "5e-bits-2024:class:cleric" -> "cleric",
## "item:longsword" -> "longsword".
static func slug_of(row_or_id: Variant) -> String:
	var s := str((row_or_id as Dictionary).get("id", "")) if row_or_id is Dictionary else str(row_or_id)
	var parts := s.split(":", true, 2)
	s = parts[parts.size() - 1]
	s = s.strip_edges().to_lower()
	for p: String in PREFIXES:
		if s.begins_with(p):
			s = s.substr(p.length())
			break
	return s


## Called on Compendium.changed: the index is rebuilt on the next lookup.
static func reindex() -> void:
	_dirty = true


## Best compendium entry id for a rules key ("" when no enabled source has it). kind = compendium type.
static func entry_id(system: String, kind: String, slug: String) -> String:
	var ids := _ids(system, kind, slug)
	return ids[0] if not ids.is_empty() else ""


## Is any enabled compendium source of that system installed?
static func has_source(system: String) -> bool:
	_ensure()
	for k: String in _by_slug:
		if k.begins_with(system + "|"):
			return true
	return false


## Hint for sheets without texts (no compendium source of the rules' system).
static func no_source_hint() -> String:
	return I18n.t("Install a compendium source for rules texts.")


## Display name of a rules key from the compendium, in the UI language ("" when there is none; callers fall back to the
## rules data name). A source in another language gives its English name (packaged entries carry name_en).
static func display_name(system: String, kind: String, slug: String) -> String:
	var id := entry_id(system, kind, slug)
	if id.is_empty():
		return ""
	var row := Compendium.get_row(id)
	if row.is_empty():
		return ""
	var lang := str((_src.get(str(row.get("source", "")), {}) as Dictionary).get("lang", "en"))
	if lang == I18n.language:
		return str(row.get("name", ""))
	var en := str(row.get("name_en", ""))
	if not en.is_empty():
		return en
	return str(row.get("name", "")) if lang == "en" else ""


## Spell card data: the entry's data (casting_time, range, duration, components, damage, save, …; distances in the
## campaign's unit – cid "" = current campaign) plus id, name, summary, level, school, kind_line, body_md, attr. {} if none.
static func spell_card(system: String, slug: String, cid := "") -> Dictionary:
	var id := entry_id(system, "spell", slug)
	if id.is_empty():
		return {}
	var e := Compendium.get_entry(id, {"cid": cid})
	if e.is_empty():
		return {}
	var out: Dictionary = (e.get("data", {}) as Dictionary).duplicate(true) if e.get("data") is Dictionary else {}
	out["id"] = id
	out["name"] = str(e.get("name", ""))
	out["summary"] = str(e.get("summary", ""))
	out["level"] = Store.i(out.get("level", e.get("num", 0)))
	out["school"] = str(out.get("school", ""))
	out["kind_line"] = str(out.get("kind_line", ""))
	out["body_md"] = str(e.get("body_md", ""))
	out["attr"] = e.get("attr", {})
	return out


## Item card data for "item:<slug>", "magic_item:<slug>" or a bare slug (item first, then magic item): the entry's data
## (cost, weight, rarity, attunement, category, kind_line, …) plus id, type, name, summary, body_md, attr. {} if none.
static func item_card(system: String, ref: String, cid := "") -> Dictionary:
	var kinds: Array[String] = ["item", "magic_item"]
	var slug := ref
	if ref.begins_with("item:"):
		kinds = ["item"]
		slug = ref.substr(5)
	elif ref.begins_with("magic_item:"):
		kinds = ["magic_item"]
		slug = ref.substr(11)
	for k in kinds:
		var id := entry_id(system, k, slug)
		if id.is_empty():
			continue
		var e := Compendium.get_entry(id, {"cid": cid})
		if e.is_empty():
			continue
		var out: Dictionary = (e.get("data", {}) as Dictionary).duplicate(true) if e.get("data") is Dictionary else {}
		out["id"] = id
		out["type"] = k
		out["name"] = str(e.get("name", ""))
		out["summary"] = str(e.get("summary", ""))
		out["kind_line"] = str(out.get("kind_line", ""))
		out["body_md"] = str(e.get("body_md", ""))
		out["attr"] = e.get("attr", {})
		return out
	return {}


## Body (Markdown) of the best entry ("" if none).
static func entry_md(system: String, kind: String, slug: String) -> String:
	for id: String in _ids(system, kind, slug):
		var e := Compendium.get_entry(id)
		if not e.is_empty():
			return str(e.get("body_md", ""))
	return ""


## Text of one feature inside its owner's entry (class, subclass, species, feat, background): the Markdown section whose
## heading is "(Level|Stufe) N: <name>" with any of names ({en, de, …}); both words and both names count, because an
## English source synced under a German UI has "Stufe N: <English name>". level <= 0: a heading with just the name.
## Every source with the owner is tried (preferred first). "" if not found.
static func feature_text(system: String, owner_kind: String, owner_slug: String, names: Dictionary, level: int) -> String:
	for id: String in _ids(system, owner_kind, owner_slug):
		var e := Compendium.get_entry(id)
		if e.is_empty():
			continue
		var t := section_of(str(e.get("body_md", "")), names, level)
		if not t.is_empty():
			return t
	return ""


## The section of a Markdown text under the heading of a feature (see feature_text). Pass 1: "(Level|Stufe) <level>: name";
## pass 2: a heading that is just the name; pass 3: the name at any level. "" if not found.
static func section_of(md: String, names: Dictionary, level: int) -> String:
	if md.is_empty():
		return ""
	if _heading_re == null:
		_heading_re = RegEx.create_from_string("^(#{1,6})\\s+(.+?)\\s*#*\\s*$")
		_level_re = RegEx.create_from_string("(?i)^(?:level|stufe)\\s+(\\d+)\\s*[:.\\-–]\\s*(.+)$")
	var wanted := {}
	for k: Variant in names:
		var n := _norm(str(names[k]))
		if not n.is_empty():
			wanted[n] = true
	if wanted.is_empty():
		return ""
	var lines := md.split("\n")
	var heads: Array = []     # [line index, hashes, level (-1 none), name]
	for i in lines.size():
		var m := _heading_re.search(lines[i])
		if m == null:
			continue
		var text := m.get_string(2)
		var lv := -1
		var lm := _level_re.search(text)
		if lm != null:
			lv = int(lm.get_string(1))
			text = lm.get_string(2)
		heads.append([i, m.get_string(1).length(), lv, _norm(text)])
	var pick: Array = []
	for pass_no in 3:
		for h: Array in heads:
			if not wanted.has(h[3]):
				continue
			if (pass_no == 0 and level > 0 and int(h[2]) == level) or (pass_no == 1 and int(h[2]) < 0) or pass_no == 2:
				pick = h
				break
		if not pick.is_empty():
			break
	if pick.is_empty():
		return ""
	var out := PackedStringArray()
	for i in range(int(pick[0]) + 1, lines.size()):
		var m := _heading_re.search(lines[i])
		if m != null and m.get_string(1).length() <= int(pick[1]):
			break
		out.append(lines[i])
	return "\n".join(out).strip_edges()

# ================================================================ index

static func _norm(s: String) -> String:
	var t := s.strip_edges().to_lower().replace("’", "'").replace("*", "").replace("_", "")
	while t.contains("  "):
		t = t.replace("  ", " ")
	return t.trim_suffix(".").strip_edges()


static func _ensure() -> void:
	if not _hooked:
		_hooked = true
		Compendium.changed.connect(func() -> void: RulesRefs.reindex())
	if _dirty:
		_rebuild()


static func _rebuild() -> void:
	_dirty = false
	_by_slug = {}
	_by_name = {}
	_src = {}
	for s: Dictionary in Compendium.sources():
		_src[str(s.get("id", ""))] = {"lang": str(s.get("language", "en")), "srd": Compendium.is_srd_source(str(s.get("id", "")))}
	for row: Dictionary in Compendium.search("", TYPES, 0, {"all": true}):
		var key := "%s|%s|" % [str(row.get("system", "")), str(row.get("type", ""))]
		var id := str(row.get("id", ""))
		_add(_by_slug, key + slug_of(id), id)
		var en := str(row.get("name_en", ""))
		_add(_by_name, key + Store.slugify(en if not en.is_empty() else str(row.get("name", "")), 80), id)


static func _add(index: Dictionary, key: String, id: String) -> void:
	if not index.has(key):
		index[key] = []
	(index[key] as Array).append(id)


## Entry ids for a rules key, preferred first.
static func _ids(system: String, kind: String, slug: String) -> Array[String]:
	_ensure()
	var out: Array[String] = []
	if slug.is_empty():
		return out
	var key := "%s|%s|" % [system, kind]
	var s := slug_of(slug).replace("_", "-")
	var found: Array = _by_slug.get(key + s, _by_slug.get(key + slug_of(slug), []))
	if found.is_empty():
		found = _by_name.get(key + s, [])
	for id: Variant in found:
		out.append(str(id))
	out.sort_custom(func(a: String, b: String) -> bool:
		var ra := _rank(a)
		var rb := _rank(b)
		return ra < rb if ra != rb else a < b)
	return out


static func _rank(id: String) -> int:
	var src: Dictionary = _src.get(id.split(":")[0], {})
	if str(src.get("lang", "")) == I18n.language:
		return 0
	if bool(src.get("srd", false)):
		return 1
	return 2
