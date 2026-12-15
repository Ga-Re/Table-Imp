extends RefCounted
## Declarative field mapping engine of the compendium (pure static, thread-safe, no scene tree).
##
## A source manifest describes COLLECTIONS; each collection maps raw JSON items of an external
## source to normalized entries through a MAP:
##
##   {"id": <expr>, "name": <expr>, "body": <expr>, "summary": <expr>, "tags": <expr>,
##    "url": <expr>, "data": {key: <expr>, ...}}
##
## Expressions:
##   "a.b.c"            dotted path into dictionaries
##   "list[].name"      projection over an array (or the values of a dictionary) -> Array
##   "list[0].value"    index (negative = from the end)
##   "a|b|=text"         first non-empty alternative (a "=literal" alternative always matches)
##   "{a.b} – {c}"      template; "{@base}" reads the context (base, endpoint, source, system)
##   "=text"            literal
##   "@scalars"         all scalar top-level fields of the item (generic key/value data)
##   [expr, expr]       concatenation: non-empty results, arrays flattened
##   {"path": expr, "as": "named|bullets|html|join|text", "label": "Bold label",        (label / heading of the built-in presets are English
##    "heading": "Section heading", "join": ", "}       catalog keys, translated when applied)
##   {"k": expr, ...}   nested object (any dictionary without a "path" key)
##
## Built-in MAP PRESETS (`map_preset` on source or collection) supply default collections and
## maps so a user manifest can be as small as {"type": "open5e_v2", "params": {"document__key__in": "x"}}.

const ADAPTERS := ["open5e_v2", "json_file", "json_index"]

# ================================================================ expression engine

static func is_empty(v: Variant) -> bool:
	if v == null:
		return true
	if v is String:
		return (v as String).strip_edges().is_empty()
	if v is Array:
		return (v as Array).is_empty()
	if v is Dictionary:
		return (v as Dictionary).is_empty()
	return false


static func resolve(item: Variant, expr: Variant, ctx: Dictionary = {}) -> Variant:
	if expr is Array:
		var out: Array = []
		for e: Variant in expr:
			var v: Variant = resolve(item, e, ctx)
			if is_empty(v):
				continue
			if v is Array:
				out.append_array(v)
			else:
				out.append(v)
		return out
	if expr is Dictionary:
		var d: Dictionary = expr
		if d.has("path"):
			return format_value(resolve(item, d["path"], ctx), d)
		var obj := {}
		for k: Variant in d:
			var v2: Variant = resolve(item, d[k], ctx)
			if v2 != null:
				obj[k] = v2
		return obj
	if not (expr is String):
		return expr
	var s: String = expr
	if s.begins_with("="):
		return s.substr(1)
	if s.contains("{"):
		return _template(item, s, ctx)
	if s.contains("|"):
		for alt in s.split("|"):
			var a := alt.strip_edges()
			if a.begins_with("="):
				return a.substr(1)
			var v3: Variant = _path(item, a, ctx)
			if not is_empty(v3):
				return v3
		return null
	return _path(item, s, ctx)


static func _template(item: Variant, tpl: String, ctx: Dictionary) -> String:
	var out := ""
	var pos := 0
	while true:
		var a := tpl.find("{", pos)
		if a < 0:
			break
		var b := tpl.find("}", a)
		if b < 0:
			break
		out += tpl.substr(pos, a - pos)
		out += to_text(resolve(item, tpl.substr(a + 1, b - a - 1), ctx), ", ")
		pos = b + 1
	return out + tpl.substr(pos)


static func _path(item: Variant, path: String, ctx: Dictionary) -> Variant:
	if path == "@scalars":
		return scalars(item)
	if path == "@":
		return item
	if path.begins_with("@"):
		return ctx.get(path.substr(1))
	var cur: Variant = item
	var segs := path.split(".")
	for i in segs.size():
		var seg: String = segs[i]
		var key := seg
		var idx := ""
		var b := seg.find("[")
		if b >= 0 and seg.ends_with("]"):
			key = seg.substr(0, b)
			idx = seg.substr(b + 1, seg.length() - b - 2)
			if idx.is_empty():
				idx = "*"
		if not key.is_empty():
			if cur is Dictionary:
				cur = (cur as Dictionary).get(key)
			else:
				return null
		if idx.is_empty():
			continue
		if idx == "*":
			var list: Array = []
			if cur is Array:
				list = cur
			elif cur is Dictionary:
				list = (cur as Dictionary).values()
			else:
				return null
			var rest := ".".join(segs.slice(i + 1))
			var out: Array = []
			for el: Variant in list:
				var v: Variant = el if rest.is_empty() else _path(el, rest, ctx)
				if is_empty(v):
					continue
				if v is Array:
					out.append_array(v)
				else:
					out.append(v)
			return out
		if cur is Array and idx.is_valid_int():
			var a: Array = cur
			var n := idx.to_int()
			if n < 0:
				n += a.size()
			cur = a[n] if n >= 0 and n < a.size() else null
		else:
			return null
	return cur


## Formatting options of a {"path": ...} expression (see header).
static func format_value(v: Variant, opts: Dictionary) -> Variant:
	if is_empty(v):
		return null
	var text := ""
	match str(opts.get("as", "text")):
		"named":
			var parts := PackedStringArray()
			for el: Variant in (v if v is Array else [v]):
				if el is Dictionary:
					var n := to_text(first_of(el, ["name", "title"]), ", ")
					var body := clean_text(to_text(first_of(el, ["desc", "description", "text", "value"])))
					if n.is_empty() and body.is_empty():
						continue
					if n.is_empty():
						parts.append(body)
					elif body.is_empty():
						parts.append("**%s**" % n)
					else:
						parts.append("**%s.** %s" % [n.trim_suffix("."), body])
				elif not is_empty(el):
					parts.append(to_text(el))
			text = "\n\n".join(parts)
		"bullets":
			var lines := PackedStringArray()
			for el: Variant in (v if v is Array else [v]):
				var t := to_text(first_of(el, ["desc", "description", "name"]) if el is Dictionary else el, ", ")
				if not t.is_empty():
					lines.append("- " + clean_text(t).replace("\n", " "))
			text = "\n".join(lines)
		"html":
			text = html_to_md(to_text(v))
		"join":
			text = to_text(v, str(opts.get("join", ", ")))
		_:
			text = clean_text(to_text(v))
	if text.strip_edges().is_empty():
		return null
	if opts.has("label"):
		text = "**%s.** %s" % [I18n.t(str(opts["label"])), text]
	if opts.has("heading"):
		text = "## %s\n\n%s" % [I18n.t(str(opts["heading"])), text]
	return text


static func first_of(d: Variant, keys: Array) -> Variant:
	if d is Dictionary:
		for k: Variant in keys:
			var v: Variant = (d as Dictionary).get(k)
			if not is_empty(v):
				return v
	return null


## Human readable text of any JSON value (arrays joined with `sep`, whole floats without ".0").
static func to_text(v: Variant, sep: String = "\n\n") -> String:
	if v == null:
		return ""
	if v is String:
		return v
	if v is bool:
		return "ja" if v else "nein"
	if v is float or v is int:
		return num_str(v)
	if v is Array:
		var parts := PackedStringArray()
		for el: Variant in v:
			var t := to_text(el, sep)
			if not t.strip_edges().is_empty():
				parts.append(t)
		return sep.join(parts)
	if v is Dictionary:
		var named: Variant = first_of(v, ["name", "title", "desc", "description", "value"])
		if named != null:
			return to_text(named, sep)
		var kv := PackedStringArray()
		for k: Variant in v:
			var t2 := to_text((v as Dictionary)[k], ", ")
			if not t2.is_empty():
				kv.append("%s %s" % [str(k), t2])
		return ", ".join(kv)
	return str(v)


static func num_str(v: Variant) -> String:
	var f := float(v)
	if is_equal_approx(f, roundf(f)):
		return str(int(roundf(f)))
	return str(snappedf(f, 0.001))


static func clean_text(s: String) -> String:
	return s.replace("\r\n", "\n").replace("\r", "\n").strip_edges()


## Scalar top-level fields of an item (dictionaries with a name collapse to that name).
static func scalars(item: Variant) -> Dictionary:
	var out := {}
	if not (item is Dictionary):
		return out
	for k: Variant in item:
		var key := str(k)
		if key in ["key", "index", "slug", "id", "_id", "url", "name", "title", "desc", "description", "text", "body", "content", "document", "img", "image", "_ref", "_sha"]:
			continue
		var v: Variant = (item as Dictionary)[k]
		if v is String or v is float or v is int or v is bool:
			if not is_empty(v):
				out[key] = v
		elif v is Dictionary and (v as Dictionary).has("name"):
			out[key] = (v as Dictionary)["name"]
		elif v is Array and not (v as Array).is_empty() and (v as Array).size() <= 12:
			var t := to_text(v, ", ")
			if not t.is_empty() and t.length() < 200:
				out[key] = t
	return out


## Apply a map to one raw item -> {id, name, body, summary, tags: Array, url, data: Dictionary}.
static func apply(item: Variant, map: Dictionary, ctx: Dictionary = {}) -> Dictionary:
	var data: Variant = resolve(item, map.get("data", {}), ctx)
	var tags: Array = []
	var tv: Variant = resolve(item, map.get("tags", []), ctx)
	for t: Variant in (tv if tv is Array else [tv]):
		var ts := to_text(t, ", ").strip_edges().to_lower()
		if not ts.is_empty() and not tags.has(ts):
			tags.append(ts)
	return {
		"id": to_text(resolve(item, map.get("id", "key|index|slug|id|_id|name"), ctx), "-").strip_edges(),
		"name": to_text(resolve(item, map.get("name", "name|title"), ctx), " ").strip_edges(),
		"body": clean_text(to_text(resolve(item, map.get("body", "desc|description|text|body|content"), ctx))),
		"summary": to_text(resolve(item, map.get("summary", ""), ctx), " ").strip_edges() if map.has("summary") else "",
		"tags": tags,
		"url": to_text(resolve(item, map.get("url", ""), ctx), "").strip_edges() if map.has("url") else "",
		"data": data if data is Dictionary else {},
	}


## Collection filters: "filter" {path: value} (all must match; null = empty) and "filter_not".
static func passes(item: Variant, col: Dictionary) -> bool:
	var docs: Variant = col.get("_docs")
	if docs is Array and item is Dictionary and (item as Dictionary).has("document"):
		var doc: Variant = (item as Dictionary)["document"]
		var key := ""
		if doc is Dictionary:
			key = str((doc as Dictionary).get("key", ""))
		elif doc is String:
			key = (doc as String).trim_suffix("/").get_file()
		if not key.is_empty() and not (docs as Array).has(key):
			return false
	var f: Variant = col.get("filter")
	if f is Dictionary:
		for p: Variant in f:
			if not _matches(resolve(item, str(p)), (f as Dictionary)[p]):
				return false
	var fn: Variant = col.get("filter_not")
	if fn is Dictionary:
		for p: Variant in fn:
			if _matches(resolve(item, str(p)), (fn as Dictionary)[p]):
				return false
	return true


static func _matches(v: Variant, want: Variant) -> bool:
	if want == null:
		return is_empty(v)
	if is_empty(v):
		return false
	if (v is float or v is int) and (want is float or want is int):
		return is_equal_approx(float(v), float(want))
	if v is bool or want is bool:
		return v == want
	return to_text(v, ",").to_lower() == to_text(want, ",").to_lower()

# ================================================================ HTML -> markdown

static var _rx_cache: Dictionary = {}
static var _rx_mutex := Mutex.new()


static func rx(pattern: String) -> RegEx:
	_rx_mutex.lock()
	var r: RegEx = _rx_cache.get(pattern)
	if r == null:
		r = RegEx.new()
		r.compile(pattern)
		_rx_cache[pattern] = r
	_rx_mutex.unlock()
	return r


## Small HTML subset (+ Foundry enrichers like @UUID[..]{Label}) to markdown.
static func html_to_md(html: String) -> String:
	var s := html.replace("\r", "")
	if not s.contains("<") and not s.contains("@") and not s.contains("&"):
		return s.strip_edges()
	# Foundry inline enrichers
	s = rx("@UUID\\[[^\\]]*\\]\\{([^}]*)\\}").sub(s, "$1", true)
	s = rx("@UUID\\[[^\\]]*\\.([^\\].]+)\\]").sub(s, "$1", true)
	s = rx("@Damage\\[(?:[^\\[\\]]|\\[[^\\]]*\\])*\\]\\{([^}]*)\\}").sub(s, "$1", true)
	for m in rx("@Damage\\[((?:[^\\[\\]]|\\[[^\\]]*\\])*)\\]").search_all(s):
		var inner := m.get_string(1).split("|")[0]
		inner = rx("\\[([^\\]]*)\\]").sub(inner, " $1", true).replace(",", ", ")
		inner = inner.replace("(", "").replace(")", "")
		s = s.replace(m.get_string(0), inner.strip_edges())
	s = rx("@(?:Check|Template)\\[[^\\]]*\\]\\{([^}]*)\\}").sub(s, "$1", true)
	for m in rx("@(Check|Template)\\[([^\\]]*)\\]").search_all(s):
		var bits := PackedStringArray()
		for part in m.get_string(2).split("|"):
			var kv := part.split(":")
			if kv.size() == 1:
				if part != "basic" or m.get_string(1) == "Check":
					bits.append(part)
			elif kv[0] == "dc":
				bits.append("DC " + kv[1])
			elif kv[0] == "distance":
				bits.insert(0, kv[1] + " ft.")
			elif kv[0] == "type":
				bits.append(kv[1])
		s = s.replace(m.get_string(0), " ".join(bits))
	s = rx("\\[\\[[^\\]]*\\]\\]\\{([^}]*)\\}").sub(s, "$1", true)
	s = rx("\\[\\[/\\w+\\s+([^\\]#]*)[^\\]]*\\]\\]").sub(s, "$1", true)
	s = rx("@\\w+\\[[^\\]]*\\]\\{([^}]*)\\}").sub(s, "$1", true)
	s = rx("@Localize\\[[^\\]]*\\]").sub(s, "", true)
	s = rx("@\\w+\\[([^\\]]*)\\]").sub(s, "$1", true)
	# tables
	for m in rx("(?is)<table.*?</table>").search_all(s):
		var md := "\n\n"
		var first := true
		for row in rx("(?is)<tr.*?</tr>").search_all(m.get_string(0)):
			var cells := PackedStringArray()
			for c in rx("(?is)<t[dh][^>]*>(.*?)</t[dh]>").search_all(row.get_string(0)):
				cells.append(rx("(?s)<[^>]+>").sub(c.get_string(1), "", true).replace("\n", " ").replace("|", "/").strip_edges())
			if cells.is_empty():
				continue
			md += "| " + " | ".join(cells) + " |\n"
			if first:
				md += "|" + "---|".repeat(cells.size()) + "\n"
				first = false
		s = s.replace(m.get_string(0), md + "\n")
	s = rx("(?i)<br\\s*/?>").sub(s, "\n", true)
	s = rx("(?i)<hr\\s*/?>").sub(s, "\n\n---\n\n", true)
	s = rx("(?i)<h[1-6][^>]*>").sub(s, "\n\n### ", true)
	s = rx("(?i)</h[1-6]>").sub(s, "\n\n", true)
	s = rx("(?i)<li[^>]*>\\s*").sub(s, "\n- ", true)
	s = rx("(?i)\\s*</li>").sub(s, "", true)
	s = rx("(?i)</?(ul|ol)[^>]*>").sub(s, "\n\n", true)
	s = rx("(?i)\\s*</p>").sub(s, "\n\n", true)
	s = rx("(?i)<p[^>]*>").sub(s, "", true)
	s = rx("(?i)<(strong|b)(\\s[^>]*)?>\\s*").sub(s, "**", true)
	s = rx("(?i)\\s*</(strong|b)>").sub(s, "**", true)
	s = rx("(?i)<(em|i)(\\s[^>]*)?>\\s*").sub(s, "*", true)
	s = rx("(?i)\\s*</(em|i)>").sub(s, "*", true)
	s = rx("(?s)<[^>]+>").sub(s, "", true)
	for pair: Array in [["&nbsp;", " "], ["&amp;", "&"], ["&lt;", "<"], ["&gt;", ">"], ["&quot;", "\""], ["&#39;", "'"], ["&apos;", "'"], ["&ndash;", "–"], ["&mdash;", "—"], ["&minus;", "−"], ["&times;", "×"], ["&hellip;", "…"]]:
		s = s.replace(pair[0], pair[1])
	# bold/italic markers directly followed by a word need a space ("**Trigger**A")
	s = rx("(\\*\\*[^*\\n]+\\*\\*)(?=\\w)").sub(s, "$1 ", true)
	s = rx("[ \\t]+\\n").sub(s, "\n", true)
	s = rx("\\n{3,}").sub(s, "\n\n", true)
	return s.strip_edges()

# ================================================================ presets: default collections + maps

const _O5_URL := "{@base}{@endpoint}{key}/"
const _BITS_URL := "https://www.dnd5eapi.co{url}"
const _PF_URL := "{@blob}{_ref}"

const PRESET_COLLECTIONS := {
	"open5e_v2": [
		{"type": "spell", "endpoint": "/spells/"},
		{"type": "monster", "endpoint": "/creatures/"},
		{"type": "species", "endpoint": "/species/"},
		{"type": "class", "endpoint": "/classes/", "filter": {"subclass_of": null}},
		{"type": "subclass", "endpoint": "/classes/", "filter_not": {"subclass_of": null}},
		{"type": "feat", "endpoint": "/feats/"},
		{"type": "background", "endpoint": "/backgrounds/"},
		{"type": "item", "endpoint": "/items/"},
		{"type": "magic_item", "endpoint": "/magicitems/"},
		{"type": "rule", "endpoint": "/rules/"},
	],
	"5e_bits": [
		{"type": "spell", "endpoint": "/5e-SRD-Spells.json"},
		{"type": "monster", "endpoint": "/5e-SRD-Monsters.json"},
		{"type": "species", "endpoint": "/5e-SRD-Species.json"},
		{"type": "class", "endpoint": "/5e-SRD-Classes.json"},
		{"type": "subclass", "endpoint": "/5e-SRD-Subclasses.json"},
		{"type": "feat", "endpoint": "/5e-SRD-Feats.json"},
		{"type": "background", "endpoint": "/5e-SRD-Backgrounds.json"},
		{"type": "item", "endpoint": "/5e-SRD-Equipment.json"},
		{"type": "magic_item", "endpoint": "/5e-SRD-Magic-Items.json"},
		{"type": "condition", "endpoint": "/5e-SRD-Conditions.json"},
	],
	"generic": [],
	"pf2e_foundry": [],
}

const PRESET_MAPS := {
	"open5e_v2": {
		"spell": {"id": "key", "name": "name", "body": "desc", "url": _O5_URL, "data": {
			"level": "level", "school": "school.name", "classes": "classes[].name",
			"casting_time": "casting_time", "reaction_condition": "reaction_condition",
			"range": "range_text", "duration": "duration", "concentration": "concentration", "ritual": "ritual",
			"verbal": "verbal", "somatic": "somatic", "material": "material", "material_text": "material_specified",
			"higher_level": "higher_level", "damage": "damage_roll", "damage_types": "damage_types",
			"save": "saving_throw_ability", "attack": "attack_roll"}},
		"monster": {"id": "key", "name": "name", "body": "desc", "url": _O5_URL, "data": {
			"size": "size.name", "type": "type.name", "alignment": "alignment",
			"cr": "challenge_rating", "xp": "experience_points", "pb": "proficiency_bonus",
			"ac": "armor_class", "ac_detail": "armor_detail", "hp": "hit_points", "hit_dice": "hit_dice",
			"speed": "speed", "hover": "speed_all.hover", "abilities": "ability_scores",
			"saves": "saving_throws", "skills": "skill_bonuses", "init_bonus": "initiative_bonus",
			"passive_perception": "passive_perception", "darkvision": "darkvision_range",
			"blindsight": "blindsight_range", "tremorsense": "tremorsense_range", "truesight": "truesight_range",
			"languages": "languages.as_string",
			"resistances": "resistances_and_immunities.damage_resistances_display|resistances_and_immunities.damage_resistances[].name",
			"immunities": "resistances_and_immunities.damage_immunities_display|resistances_and_immunities.damage_immunities[].name",
			"vulnerabilities": "resistances_and_immunities.damage_vulnerabilities_display|resistances_and_immunities.damage_vulnerabilities[].name",
			"condition_immunities": "resistances_and_immunities.condition_immunities_display|resistances_and_immunities.condition_immunities[].name",
			"traits": "traits", "actions": "actions", "environments": "environments[].name"}},
		"species": {"id": "key", "name": "name", "body": ["desc", {"path": "traits", "as": "named"}], "url": _O5_URL, "data": {
			"subspecies_of": "subspecies_of.name", "traits": "traits"}},
		"class": {"id": "key", "name": "name", "body": "desc", "url": _O5_URL, "data": {
			"hit_die": "hit_dice", "caster_type": "caster_type", "primary_abilities": "primary_abilities",
			"saving_throws": "saving_throws[].name", "features": "features"}},
		"subclass": {"id": "key", "name": "name", "body": "desc", "url": _O5_URL, "data": {
			"subclass_of": "subclass_of.name", "features": "features"}},
		"feat": {"id": "key", "name": "name", "body": ["desc", {"path": "benefits", "as": "bullets"}], "url": _O5_URL, "data": {
			"category": "type", "prerequisite": "prerequisite"}},
		"background": {"id": "key", "name": "name", "body": ["desc", {"path": "benefits", "as": "named"}], "url": _O5_URL, "data": {
			"benefits": "benefits"}},
		"item": {"id": "key", "name": "name", "body": "desc", "url": _O5_URL, "data": {
			"category": "category.name", "cost": "cost", "weight": "weight", "weight_unit": "weight_unit",
			"weapon": "weapon", "armor": "armor"}},
		"magic_item": {"id": "key", "name": "name", "body": "desc", "url": _O5_URL, "data": {
			"category": "category.name", "rarity": "rarity.name", "attunement": "requires_attunement",
			"attunement_detail": "attunement_detail", "cost": "cost", "weight": "weight", "weight_unit": "weight_unit",
			"weapon": "weapon", "armor": "armor"}},
		"rule": {"id": "key", "name": "name", "body": "desc", "url": _O5_URL, "data": {"ruleset": "ruleset"}},
		"condition": {"id": "key", "name": "name", "body": "desc|descriptions[0].desc", "url": _O5_URL, "data": {}},
		"*": {"id": "key", "name": "name", "body": "desc", "url": _O5_URL, "data": "@scalars"},
	},
	"5e_bits": {
		"spell": {"id": "index", "name": "name", "body": "description|desc", "url": _BITS_URL, "data": {
			"level": "level", "school": "school.name", "classes": "classes[].name",
			"casting_time": "casting_time", "range": "range", "duration": "duration",
			"concentration": "concentration", "ritual": "ritual", "components": "components",
			"material_text": "material", "higher_level": "higher_level",
			"damage_types": "damage.damage_type.name", "save": "dc.dc_type.name", "attack": "attack_type"}},
		"monster": {"id": "index", "name": "name", "body": "desc", "url": _BITS_URL, "data": {
			"size": "size", "type": "type", "alignment": "alignment",
			"cr": "challenge_rating", "xp": "xp", "pb": "proficiency_bonus",
			"ac": "armor_class[0].value|armor_class", "ac_detail": {"path": "armor_class[0].armor[].name", "as": "join"},
			"hp": "hit_points", "hit_dice": "hit_points_roll|hit_dice", "speed": "speed",
			"abilities": {"str": "strength", "dex": "dexterity", "con": "constitution", "int": "intelligence", "wis": "wisdom", "cha": "charisma"},
			"proficiencies": "proficiencies", "senses": "senses", "languages": "languages",
			"resistances": "damage_resistances", "immunities": "damage_immunities",
			"vulnerabilities": "damage_vulnerabilities", "condition_immunities": "condition_immunities",
			"traits": "special_abilities", "actions": "actions", "bonus_actions": "bonus_actions",
			"reactions": "reactions", "legendary_actions": "legendary_actions", "gear": "gear"}},
		"species": {"id": "index", "name": "name", "body": [{"path": "traits[].name", "as": "bullets", "heading": "Traits"}, {"path": "subspecies[].name", "as": "bullets", "heading": "Subspecies"}], "url": _BITS_URL, "data": {
			"size": "size", "speed": "speed", "creature_type": "type", "trait_names": "traits[].name"}},
		"class": {"id": "index", "name": "name", "body": [
				{"path": "proficiencies[].name", "as": "join", "label": "Proficiencies"},
				{"path": "subclasses[].name", "as": "join", "label": "Subclasses"}], "url": _BITS_URL, "data": {
			"hit_die": "hit_die", "primary_abilities": "primary_ability.desc", "saving_throws": "saving_throws[].name"}},
		"subclass": {"id": "index", "name": "name", "body": ["summary", "description|desc"], "url": _BITS_URL, "data": {
			"subclass_of": "class.name", "features": "features"}},
		"feat": {"id": "index", "name": "name", "body": "description|desc", "url": _BITS_URL, "data": {
			"category": "type", "prerequisite": "prerequisites[].name|prerequisite"}},
		"background": {"id": "index", "name": "name", "body": [
				{"path": "ability_scores[].name", "as": "join", "label": "Ability scores"},
				{"path": "feat.name", "label": "Feat"},
				{"path": "proficiencies[].name", "as": "join", "label": "Proficiencies"},
				{"path": "equipment_options[].desc", "as": "join", "join": "; ", "label": "Equipment"}], "url": _BITS_URL, "data": {
			"ability_scores": {"path": "ability_scores[].name", "as": "join"}, "feat": "feat.name"}},
		"item": {"id": "index", "name": "name", "body": "description|desc", "url": _BITS_URL, "data": {
			"category": "equipment_categories[0].name|equipment_category.name", "cost": "{cost.quantity} {cost.unit}", "weight": "weight",
			"damage": "{damage.damage_dice} {damage.damage_type.name}", "properties": {"path": "properties[].name", "as": "join"},
			"mastery": "mastery.name", "armor_class": "armor_class.base"}},
		"magic_item": {"id": "index", "name": "name", "body": "desc|description", "url": _BITS_URL, "data": {
			"category": "equipment_category.name", "rarity": "rarity.name", "attunement": "attunement"}},
		"condition": {"id": "index", "name": "name", "body": "description|desc", "url": _BITS_URL, "data": {}},
		"*": {"id": "index", "name": "name", "body": "description|desc", "url": _BITS_URL, "data": "@scalars"},
	},
	"pf2e_foundry": {
		"monster": {"id": "_id", "name": "name", "body": {"path": "system.details.publicNotes", "as": "html"}, "url": _PF_URL, "data": {
			"level": "system.details.level.value", "ac": "system.attributes.ac.value", "hp": "system.attributes.hp.max",
			"speed": {"walk": "system.attributes.speed.value"}, "other_speeds": "system.attributes.speed.otherSpeeds",
			"perception": "system.perception.mod", "pf_senses": "system.perception.senses[].type",
			"pf_size": "system.traits.size.value", "rarity": "system.traits.rarity",
			"pf_traits": "system.traits.value", "languages": {"path": "system.details.languages.value", "as": "join"},
			"fortitude": "system.saves.fortitude.value", "reflex": "system.saves.reflex.value", "will": "system.saves.will.value",
			"ability_mods": {"str": "system.abilities.str.mod", "dex": "system.abilities.dex.mod", "con": "system.abilities.con.mod",
				"int": "system.abilities.int.mod", "wis": "system.abilities.wis.mod", "cha": "system.abilities.cha.mod"},
			"pf_skills": "system.skills", "pf_items": "items", "publication": "system.details.publication.title"}},
		"spell": {"id": "_id", "name": "name", "body": {"path": "system.description.value", "as": "html"}, "url": _PF_URL, "data": {
			"level": "system.level.value", "traditions": {"path": "system.traits.traditions", "as": "join"},
			"pf_traits": "system.traits.value", "range": "system.range.value", "area": "{system.area.value} ft. {system.area.type}",
			"casting_time": "system.time.value", "duration": "system.duration.value", "target": "system.target.value",
			"save": "system.defense.save.statistic", "damage": {"path": "system.damage[].formula", "as": "join"},
			"damage_types": "system.damage[].type", "rarity": "system.traits.rarity", "publication": "system.publication.title"}},
		"*": {"id": "_id", "name": "name", "body": {"path": "system.description.value", "as": "html"}, "url": _PF_URL, "data": {
			"level": "system.level.value", "rarity": "system.traits.rarity", "pf_traits": "system.traits.value",
			"group": "system.group", "publication": "system.publication.title"}},
	},
	"generic": {
		"*": {"id": "key|index|slug|id|_id|name", "name": "name|title", "body": "desc|description|text|body|content", "url": "url|permalink", "data": "@scalars"},
	},
}


static func default_preset(adapter: String) -> String:
	match adapter:
		"open5e_v2":
			return "open5e_v2"
		"json_index":
			return "generic"
	return "generic"


## Collections of a manifest with defaults applied: every collection gets
## {type, adapter, map_preset, url, raw (cache key), map (complete), params, filter...}.
static func collections_for(src: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var adapter := str(src.get("type", "json_file"))
	var preset := str(src.get("map_preset", default_preset(adapter)))
	var cols: Variant = src.get("collections")
	if not (cols is Array) or (cols as Array).is_empty():
		cols = PRESET_COLLECTIONS.get(preset, [])
		if (cols as Array).is_empty() and adapter != "open5e_v2":
			# single file / index source without collections: one free-form collection
			cols = [{"type": str(src.get("entry_type", "rule"))}]
	var base := str(src.get("base_url", "")).trim_suffix("/")
	var used := {}
	for c: Variant in cols:
		if not (c is Dictionary):
			continue
		var col: Dictionary = (c as Dictionary).duplicate(true)
		var type := str(col.get("type", "")).strip_edges()
		if type.is_empty():
			continue
		col["type"] = type
		var cad := str(col.get("adapter", adapter))
		col["adapter"] = cad
		var cpreset := str(col.get("map_preset", preset if cad == adapter else default_preset(cad)))
		col["map_preset"] = cpreset
		# endpoint default from the preset's collection list
		if not col.has("endpoint") and not col.has("url") and not col.has("path") and not col.has("index_url"):
			for pc: Dictionary in PRESET_COLLECTIONS.get(cpreset, []):
				if pc["type"] == type:
					col.merge(pc.duplicate(true), false)
					break
		var endpoint := str(col.get("endpoint", ""))
		var url := ""
		match cad:
			"json_index":
				url = str(col.get("index_url", src.get("index_url", "")))
				if not col.has("index_url") and not endpoint.is_empty() and not url.is_empty():
					url = url.trim_suffix("/") + endpoint
			_:
				url = str(col.get("url", col.get("path", "")))
				if url.is_empty():
					if not endpoint.is_empty():
						url = base + endpoint
					else:
						url = str(src.get("url", src.get("path", base)))
		col["url"] = url
		var params := {}
		for pd: Variant in [src.get("params"), col.get("params")]:
			if pd is Dictionary and (cad == adapter or pd == col.get("params")):
				for k: Variant in pd:
					params[str(k)] = to_text((pd as Dictionary)[k], ",")
		if cad == "open5e_v2":
			if not params.has("limit"):
				params["limit"] = "500"
			# Open5e silently IGNORES the exact "document__key" filter on /items/ and /magicitems/
			# (everything of every document comes back); the "__in" form works on all endpoints.
			if params.has("document__key") and not params.has("document__key__in"):
				params["document__key__in"] = params["document__key"]
			params.erase("document__key")
			# second line of defence: drop results of other documents client-side (see passes())
			var docs: Array = []
			for dk: String in str(params.get("document__key__in", "")).split(",", false):
				docs.append(dk.strip_edges())
			if not docs.is_empty():
				col["_docs"] = docs
		col["params"] = params
		# raw cache key: one file per distinct request
		var sig := "%s|%s|%s" % [cad, url, JSON.stringify(params)]
		if not used.has(sig):
			var key := raw_key(endpoint if not endpoint.is_empty() else url)
			var n := 2
			var k2 := key
			while used.values().has(k2):
				k2 = "%s-%d" % [key, n]
				n += 1
			used[sig] = k2
		col["raw"] = used[sig]
		col["map"] = map_for(cpreset, type, col.get("map"))
		out.append(col)
	return out


static func raw_key(s: String) -> String:
	var t := s.get_basename() if s.get_extension().length() in [3, 4] else s
	var i := t.find("://")
	if i >= 0:
		t = t.substr(i + 3)
	var parts := t.trim_suffix("/").split("/", false)
	var last: String = parts[parts.size() - 1] if not parts.is_empty() else "data"
	var out := ""
	for ch in last.to_lower():
		var c := ch.unicode_at(0)
		out += ch if (c >= 97 and c <= 122) or (c >= 48 and c <= 57) else "-"
	out = out.strip_edges().trim_prefix("-").trim_suffix("-")
	return out if not out.is_empty() else "data"


## Complete map: preset default for the type (or the preset's "*" fallback) overlaid with the
## manifest's own map (its "data" dictionary is merged key by key).
static func map_for(preset: String, type: String, override: Variant = null) -> Dictionary:
	var maps: Dictionary = PRESET_MAPS.get(preset, PRESET_MAPS["generic"])
	var base: Dictionary = (maps.get(type, maps.get("*", PRESET_MAPS["generic"]["*"])) as Dictionary).duplicate(true)
	if override is Dictionary:
		for k: Variant in override:
			if k == "data" and (override as Dictionary)[k] is Dictionary and base.get("data") is Dictionary:
				(base["data"] as Dictionary).merge((override as Dictionary)[k], true)
			else:
				base[k] = (override as Dictionary)[k]
	return base
