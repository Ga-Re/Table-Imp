extends RefCounted
## Normalization of mapped raw items into compendium entries (pure static, thread-safe).
## `build()` applies a collection's map (compendium_map.gd) and then a per-type finisher that
## brings `data` into the documented standard shape, builds summaries, facet tags
## ("level:3", "school:evocation", "cr:1/4", "type:fey", "rarity:rare" ...) and the sort/filter
## number `num` (spell level, monster CR, item rarity rank).
##
## Rules TEXT stays in the language of the source; only labels/summaries are translated: they are
## built with I18n.t() in the language active while normalizing (the Compendium autoload rebuilds
## the cache when the language changes). The label consts below hold ENGLISH catalog keys.

const Map := preload("res://compendium/compendium_map.gd")

const ABILITIES := ["str", "dex", "con", "int", "wis", "cha"]
const ABILITY_LONG := {"strength": "str", "dexterity": "dex", "constitution": "con", "intelligence": "int", "wisdom": "wis", "charisma": "cha"}
const ABILITY_LABELS := {"str": "STR", "dex": "DEX", "con": "CON", "int": "INT", "wis": "WIS", "cha": "CHA"}
const ABILITY_EN := {"str": "Str", "dex": "Dex", "con": "Con", "int": "Int", "wis": "Wis", "cha": "Cha"}
const SCHOOL_LABELS := {"abjuration": "Abjuration", "conjuration": "Conjuration", "divination": "Divination", "enchantment": "Enchantment", "evocation": "Evocation", "illusion": "Illusion", "necromancy": "Necromancy", "transmutation": "Transmutation"}
## Size adjectives. Languages with grammatical gender add the forms "<key> m" / "<key> f" / "<key> n".
const SIZE_LABELS := {"tiny": "Tiny##size", "small": "Small##size", "medium": "Medium##size", "large": "Large##size", "huge": "Huge##size", "gargantuan": "Gargantuan##size"}
## Creature type nouns. A catalog may give the grammatical gender as "##gender:<type>" -> m | f | n.
const CREATURE_TYPE_LABELS := {
	"aberration": "Aberration", "beast": "Beast", "celestial": "Celestial", "construct": "Construct",
	"dragon": "Dragon", "elemental": "Elemental", "fey": "Fey", "fiend": "Fiend", "giant": "Giant",
	"humanoid": "Humanoid", "monstrosity": "Monstrosity", "ooze": "Ooze", "plant": "Plant", "undead": "Undead",
}
const RARITY_LABELS := {"common": "Common##rarity", "uncommon": "Uncommon##rarity", "rare": "Rare##rarity", "very rare": "Very rare##rarity", "legendary": "Legendary##rarity", "artifact": "Artifact##rarity", "varies": "Varies##rarity", "unique": "Unique##rarity"}
const RARITY_RANK := {"common": 1, "uncommon": 2, "rare": 3, "very rare": 4, "legendary": 5, "artifact": 6, "unique": 6}
const ITEM_CATEGORY_LABELS := {
	"weapon": "Weapon", "armor": "Armor", "shield": "Shield", "adventuring gear": "Adventuring gear",
	"tools": "Tools##item", "potion": "Potion", "ring": "Ring", "rod": "Rod", "scroll": "Scroll",
	"staff": "Staff", "wand": "Wand##item", "wondrous item": "Wondrous item",
	"wondrous items": "Wondrous item", "ammunition": "Ammunition", "mount": "Mount",
	"poison": "Poison", "trade good": "Trade good", "land vehicle": "Land vehicle",
	"waterborne vehicle": "Waterborne vehicle", "equipment pack": "Equipment pack", "spellcasting focus": "Spellcasting focus",
}
const FEAT_CATEGORY_LABELS := {"general": "General##feat", "origin": "Origin##feat", "fighting style": "Fighting style", "epic boon": "Epic boon"}
const COIN_LABELS := {"gp": "gp", "sp": "sp", "cp": "cp", "ep": "ep", "pp": "pp"}
const SPEED_LABELS := {"walk": "Walk", "fly": "Fly", "swim": "Swim", "climb": "Climb", "burrow": "Burrow"}
const SENSE_LABELS := {"darkvision_ft": "Darkvision", "blindsight_ft": "Blindsight", "tremorsense_ft": "Tremorsense", "truesight_ft": "Truesight"}
## time unit -> [singular pattern, plural pattern]
const UNIT_LABELS := {
	"minute": ["%d minute", "%d minutes"], "hour": ["%d hour", "%d hours"], "round": ["%d round", "%d rounds"],
	"day": ["%d day", "%d days"], "week": ["%d week", "%d weeks"], "year": ["%d year", "%d years"],
}
const SPEED_ORDER := ["walk", "burrow", "climb", "fly", "swim"]
const XP_BY_CR := {
	"0": 10, "1/8": 25, "1/4": 50, "1/2": 100, "1": 200, "2": 450, "3": 700, "4": 1100, "5": 1800, "6": 2300,
	"7": 2900, "8": 3900, "9": 5000, "10": 5900, "11": 7200, "12": 8400, "13": 10000, "14": 11500, "15": 13000,
	"16": 15000, "17": 18000, "18": 20000, "19": 22000, "20": 25000, "21": 33000, "22": 41000, "23": 50000,
	"24": 62000, "25": 75000, "26": 90000, "27": 105000, "28": 120000, "29": 135000, "30": 155000,
}
const PF_SIZES := {"tiny": "Tiny", "sm": "Small", "med": "Medium", "lg": "Large", "huge": "Huge", "grg": "Gargantuan"}

# ================================================================ entry construction

## Normalized entry for one raw item ({} if the item has no usable name/id).
static func build(src: Dictionary, col: Dictionary, item: Variant, fetched_at: int = 0) -> Dictionary:
	var type := str(col.get("type", "rule"))
	var ctx := {
		"base": str(src.get("base_url", "")).trim_suffix("/"),
		"endpoint": str(col.get("endpoint", "")),
		"source": str(src.get("id", "")),
		"system": str(src.get("system", "")),
		"blob": str(col.get("web_base", src.get("web_base", ""))),
	}
	var m := Map.apply(item, col.get("map", {}), ctx)
	var name := str(m["name"])
	var key := str(m["id"])
	if name.is_empty():
		return {}
	if key.is_empty():
		key = name
	key = key.replace(":", "_").replace("/", "_")
	var e := {
		"id": "%s:%s:%s" % [ctx["source"], type, key],
		"source": ctx["source"], "system": ctx["system"], "type": type,
		"name": name, "name_local": null,
		"summary": str(m["summary"]), "tags": m["tags"], "num": 0.0,
		"data": m["data"], "body_md": str(m["body"]),
		"license": str(src.get("license", "")), "url": str(m["url"]), "fetched_at": fetched_at,
	}
	if str(col.get("map_preset", "")) == "pf2e_foundry":
		_finish_pf2e(type, e)
	else:
		match type:
			"spell":
				_finish_spell(e)
			"monster":
				_finish_monster(e)
			"class", "subclass":
				_finish_class(e)
			"species":
				_finish_species(e)
			"feat":
				_finish_feat(e)
			"background":
				_finish_background(e)
			"item", "magic_item":
				_finish_item(e)
			"rule":
				_finish_rule(e)
	if str(e["summary"]).is_empty():
		e["summary"] = first_line(e["body_md"])
	return e

# ================================================================ small helpers

static func _i(v: Variant, default: int = 0) -> int:
	if v is float or v is int:
		return int(roundf(float(v)))
	if v is String:
		var m := Map.rx("-?\\d+").search(v)
		if m:
			return m.get_string(0).to_int()
	return default


static func _f(v: Variant, default: float = 0.0) -> float:
	if v is float or v is int:
		return float(v)
	if v is String:
		var s: String = (v as String).strip_edges()
		if s.contains("/"):
			var p := s.split("/")
			if p.size() == 2 and p[1].to_float() != 0.0:
				return p[0].to_float() / p[1].to_float()
		if s.is_valid_float():
			return s.to_float()
	return default


static func _b(v: Variant) -> bool:
	if v is bool:
		return v
	if v is String:
		return (v as String).to_lower() in ["true", "yes", "1"]
	if v is float or v is int:
		return float(v) != 0.0
	return false


static func _s(v: Variant) -> String:
	return Map.to_text(v, ", ").strip_edges()


static func _add_tag(e: Dictionary, tag: String) -> void:
	var t := tag.to_lower().strip_edges()
	var tags: Array = e["tags"]
	if not t.is_empty() and not t.ends_with(":") and not tags.has(t):
		tags.append(t)


static func cap(s: String) -> String:
	return s.substr(0, 1).to_upper() + s.substr(1) if not s.is_empty() else s


static func signed(n: int) -> String:
	return ("+%d" % n) if n >= 0 else ("−%d" % -n)


static func ability_mod(score: int) -> int:
	return int(floor((score - 10) / 2.0))


## First plain-text line of a markdown body (list summaries).
static func first_line(md: String, max_len: int = 110) -> String:
	for line in md.split("\n"):
		var st := line.strip_edges()
		if st.is_empty() or st.begins_with("|") or st.begins_with("---") or st.begins_with("#"):
			continue
		st = Map.rx("[*_`>\\[\\]]").sub(st, "", true).strip_edges()
		if st.begins_with("- "):
			st = st.substr(2)
		if st.is_empty():
			continue
		return st if st.length() <= max_len else st.substr(0, max_len - 1).strip_edges() + "…"
	return ""

# ---------------------------------------------------------------- translated labels

static func unit_text(n: int, unit: String) -> String:
	var pair: Variant = UNIT_LABELS.get(unit)
	if pair is Array:
		return I18n.t(pair[0 if n == 1 else 1]) % n
	return "%d %s" % [n, unit]


static func _span_text(s: String) -> String:
	var m := Map.rx("^(\\d+)\\s*(minute|hour|round|day|week|year)s?$").search(s)
	if m:
		return unit_text(m.get_string(1).to_int(), m.get_string(2))
	return ""


static func ability_label(ability: String) -> String:
	return I18n.t(ABILITY_LABELS[ability]) if ABILITY_LABELS.has(ability) else ability.to_upper()


## Dice notation of the active language: "d8" -> "d8" / "W8". Other texts pass through.
static func die_label(die: String) -> String:
	var m := Map.rx("^[dDwW](\\d+)$").search(die.strip_edges())
	return (I18n.t("d%d") % m.get_string(1).to_int()) if m else die


## Casting time: "action" / "bonus-action" / "1minute" / "Reaction, which you take ..." -> label.
static func time_text(raw: String, short: bool = true) -> String:
	var s := raw.strip_edges()
	var rest := ""
	var comma := s.find(",")
	if comma > 0:
		rest = s.substr(comma)
		s = s.substr(0, comma)
	var l := s.to_lower().replace("-", " ").replace("_", " ").strip_edges()
	var out := s
	if l == "action" or l == "1 action":
		out = I18n.t("Action")
	elif l == "bonus action" or l == "1 bonus action":
		out = I18n.t("Bonus action")
	elif l == "reaction" or l == "1 reaction":
		out = I18n.t("Reaction")
	else:
		var span := _span_text(l)
		if not span.is_empty():
			out = span
	return out if short or rest.is_empty() else out + rest


static func duration_text(raw: String) -> String:
	var l := raw.to_lower().strip_edges()
	var up_to := false
	if l.begins_with("concentration,"):
		l = l.substr(14).strip_edges()
	if l.begins_with("up to "):
		l = l.substr(6)
		up_to = true
	match l:
		"instantaneous", "instant":
			return I18n.t("Instantaneous")
		"until dispelled":
			return I18n.t("Until dispelled")
		"until dispelled or triggered":
			return I18n.t("Until dispelled or triggered")
		"special":
			return I18n.t("Special##rules")
	var span := _span_text(l)
	if not span.is_empty():
		return (I18n.t("up to %s") % span) if up_to else span
	return raw.strip_edges()


static func range_text(raw: String) -> String:
	var s := raw.strip_edges()
	var l := s.to_lower()
	if l.begins_with("self"):
		return I18n.t("Self##range") + s.substr(4)
	match l:
		"touch":
			return I18n.t("Touch##range")
		"sight":
			return I18n.t("Sight##range")
		"unlimited":
			return I18n.t("Unlimited##range")
		"special":
			return I18n.t("Special##rules")
	var m := Map.rx("^(\\d+)\\s*(feet|foot|ft\\.?)$").search(l)
	if m:
		return m.get_string(1) + " ft"
	m = Map.rx("^(\\d+)\\s*miles?$").search(l)
	if m:
		return I18n.t("%s mile" if m.get_string(1) == "1" else "%s miles") % m.get_string(1)
	return s


static func school_label(school: String) -> String:
	var l := school.to_lower().strip_edges()
	return I18n.t(SCHOOL_LABELS[l]) if SCHOOL_LABELS.has(l) else school


static func size_label(size: String) -> String:
	var l := size.to_lower().strip_edges()
	if SIZE_LABELS.has(l):
		return I18n.t(SIZE_LABELS[l])
	var parts := PackedStringArray()
	for w in l.split(" ", false):
		parts.append(I18n.t(SIZE_LABELS[w]) if SIZE_LABELS.has(w) else (I18n.t("or") if w == "or" else w))
	return " ".join(parts)


static func creature_type_label(type: String) -> String:
	var l := type.to_lower().strip_edges()
	return I18n.t(CREATURE_TYPE_LABELS[l]) if CREATURE_TYPE_LABELS.has(l) else cap(type)


## "Small Fey", "Huge Dragon" (German: "Kleines Feenwesen", "Große Aberration" — the size adjective
## follows the grammatical gender of the type); falls back to "Size, Type" for unknown values.
static func size_type_label(size: String, type: String) -> String:
	var t := type.to_lower().strip_edges()
	var sz := size.to_lower().strip_edges()
	if CREATURE_TYPE_LABELS.has(t) and SIZE_LABELS.has(sz):
		var gender_key := "##gender:" + t
		var gender := I18n.t(gender_key)
		var adjective := I18n.t(str(SIZE_LABELS[sz]) + " " + gender) if not gender.is_empty() else I18n.t(SIZE_LABELS[sz])
		return "%s %s" % [adjective, I18n.t(CREATURE_TYPE_LABELS[t])]
	var parts := PackedStringArray()
	if not size.is_empty():
		parts.append(size_label(size))
	if not type.is_empty():
		parts.append(creature_type_label(type))
	return ", ".join(parts)


static func rarity_label(r: String) -> String:
	var l := r.to_lower().strip_edges()
	return I18n.t(RARITY_LABELS[l]) if RARITY_LABELS.has(l) else cap(r)


static func item_category_label(c: String) -> String:
	var l := c.to_lower().strip_edges()
	return I18n.t(ITEM_CATEGORY_LABELS[l]) if ITEM_CATEGORY_LABELS.has(l) else c


static func feat_category_label(c: String) -> String:
	var l := c.to_lower().strip_edges()
	return I18n.t(FEAT_CATEGORY_LABELS[l]) if FEAT_CATEGORY_LABELS.has(l) else cap(c)


static func cr_text(cr: float) -> String:
	if is_equal_approx(cr, 0.125):
		return "1/8"
	if is_equal_approx(cr, 0.25):
		return "1/4"
	if is_equal_approx(cr, 0.5):
		return "1/2"
	return Map.num_str(cr)


## "30 ft., Fly 80 ft. (hover)". translated = true uses the labels of the active language
## (SPEED_LABELS), false keeps the English rules wording.
static func speed_text(speed: Dictionary, translated: bool = false) -> String:
	var parts := PackedStringArray()
	var keys: Array = SPEED_ORDER.duplicate()
	for k: Variant in speed:
		if not keys.has(k) and k != "hover":
			keys.append(k)
	for k: Variant in keys:
		if not speed.has(k):
			continue
		var ft := _i(speed[k])
		if ft <= 0 and k != "walk":
			continue
		var t := "%d ft." % ft
		if k != "walk":
			t = "%s %s" % [I18n.t(SPEED_LABELS[k]) if translated and SPEED_LABELS.has(k) else cap(str(k)), t]
		if k == "fly" and _b(speed.get("hover", false)):
			t += " (%s)" % (I18n.t("hover") if translated else "hover")
		parts.append(t)
	return ", ".join(parts)


static func bonus_list(d: Dictionary, names: Dictionary = {}) -> String:
	var parts := PackedStringArray()
	for k: Variant in d:
		parts.append("%s %s" % [names.get(k, cap(str(k).replace("_", " "))), signed(_i(d[k]))])
	return ", ".join(parts)


## translated = true uses the labels of the active language, false keeps the English rules wording.
static func senses_text(senses: Dictionary, translated: bool = false) -> String:
	var parts := PackedStringArray()
	for k: String in ["blindsight_ft", "darkvision_ft", "tremorsense_ft", "truesight_ft"]:
		if _i(senses.get(k, 0)) > 0:
			parts.append("%s %d ft." % [I18n.t(SENSE_LABELS[k]) if translated else str(SENSE_LABELS[k]), _i(senses[k])])
	if not _s(senses.get("text", "")).is_empty():
		parts.append(_s(senses["text"]))
	if senses.has("passive_perception"):
		parts.append("%s %d" % [I18n.t("Passive Perception") if translated else "Passive Perception", _i(senses["passive_perception"])])
	return ", ".join(parts)

# ================================================================ spell

static func _finish_spell(e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var level := _i(d.get("level", 0))
	var school := cap(_s(d.get("school", "")))
	var classes: Array = []
	var cv: Variant = d.get("classes", [])
	for c: Variant in (cv if cv is Array else [cv]):
		var cn := _s(c)
		if not cn.is_empty():
			classes.append(cn)
	var casting := _s(d.get("casting_time", ""))
	var rc := _s(d.get("reaction_condition", ""))
	if not rc.is_empty() and not casting.contains(","):
		casting += ", " + rc
	var comps := PackedStringArray()
	if d.get("components") is Array:
		for c: Variant in d["components"]:
			comps.append(_s(c))
	else:
		if _b(d.get("verbal", false)):
			comps.append("V")
		if _b(d.get("somatic", false)):
			comps.append("S")
		if _b(d.get("material", false)):
			comps.append("M")
	var comp_text := ", ".join(comps)
	var material := _s(d.get("material_text", ""))
	if not material.is_empty():
		comp_text += " (%s)" % material
	var higher := Map.clean_text(Map.to_text(d.get("higher_level", "")))
	var duration := _s(d.get("duration", ""))
	var conc := _b(d.get("concentration", false)) or duration.to_lower().begins_with("concentration")
	var out := {
		"level": level, "school": school, "classes": classes,
		"casting_time": casting, "range": _s(d.get("range", "")), "duration": duration,
		"concentration": conc, "ritual": _b(d.get("ritual", false)), "components": comp_text,
	}
	if not higher.is_empty():
		out["higher_level"] = higher
		e["body_md"] = "%s\n\n**%s.** %s" % [e["body_md"], I18n.t("Cantrip upgrade") if level == 0 else I18n.t("Using a higher-level spell slot"), higher]
	for k: String in ["damage", "damage_types", "save"]:
		var t := _s(d.get(k, ""))
		if not t.is_empty():
			out[k] = cap(t)
	if d.get("attack") is bool:
		if d["attack"]:
			out["attack"] = true
	elif not _s(d.get("attack", "")).is_empty():
		out["attack"] = true
	e["data"] = out
	e["num"] = float(level)
	_add_tag(e, "level:%d" % level)
	_add_tag(e, "school:" + school)
	for c: String in classes:
		_add_tag(e, "class:" + c)
	if conc:
		_add_tag(e, "concentration")
	if out["ritual"]:
		_add_tag(e, "ritual")
	if str(e["summary"]).is_empty():
		e["summary"] = spell_summary(out)


static func spell_summary(d: Dictionary) -> String:
	var level := _i(d.get("level", 0))
	var school := school_label(_s(d.get("school", "")))
	var head := ""
	if level == 0:
		head = I18n.t("Cantrip") if school.is_empty() else I18n.t("Cantrip · %s") % school
	else:
		head = (I18n.t("Level %d##spell") % level) if school.is_empty() else I18n.t("Level %d %s##spell") % [level, school]
	var parts := PackedStringArray([head])
	var rng := range_text(_s(d.get("range", "")))
	if not rng.is_empty():
		parts.append(rng)
	var dur := duration_text(_s(d.get("duration", "")))
	if not dur.is_empty():
		parts.append(dur)
	if _b(d.get("concentration", false)):
		parts.append(I18n.t("Conc."))
	if _b(d.get("ritual", false)):
		parts.append(I18n.t("Ritual"))
	return " · ".join(parts)

# ================================================================ monster

static func _finish_monster(e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var out := {}
	out["size"] = cap(_s(d.get("size", "")))
	out["type"] = cap(_s(d.get("type", "")))
	out["alignment"] = _s(d.get("alignment", ""))
	var crv: Variant = d.get("cr")
	var cr := _f(crv)
	out["cr"] = cr_text(cr) if crv != null else ""
	out["cr_num"] = cr
	var xp := _i(d.get("xp", 0))
	if xp <= 0 and crv != null:
		xp = int(XP_BY_CR.get(out["cr"], 0))
	out["xp"] = xp
	var pb := _i(d.get("pb", 0))
	if pb <= 0:
		pb = 2 + maxi(0, int(ceil(cr)) - 1) / 4
	out["pb"] = pb
	# armor class: number, or [{value, ...}] (5e-bits)
	var acv: Variant = d.get("ac")
	if acv is Array and not (acv as Array).is_empty():
		acv = (acv as Array)[0]
	if acv is Dictionary:
		acv = (acv as Dictionary).get("value", (acv as Dictionary).get("base", 10))
	out["ac"] = _i(acv, 10)
	out["ac_detail"] = _s(d.get("ac_detail", ""))
	out["hp"] = _i(d.get("hp", 0))
	out["hit_dice"] = _s(d.get("hit_dice", "")).replace(" ", "")
	# speed: {walk: 30, fly: 60, hover: true} in feet
	var speed := {}
	var sv: Variant = d.get("speed", {})
	if sv is Dictionary:
		for k: Variant in sv:
			var key := str(k).to_lower()
			if key == "unit":
				continue
			if key == "hover":
				if _b(sv[k]):
					speed["hover"] = true
				continue
			var ft := _i(sv[k])
			if ft > 0 or key == "walk":
				speed[key] = ft
	elif sv != null:
		speed["walk"] = _i(sv)
	if _b(d.get("hover", false)):
		speed["hover"] = true
	if not speed.has("walk"):
		speed["walk"] = 0
	out["speed"] = speed
	# abilities
	var abilities := {}
	var av: Variant = d.get("abilities", {})
	for a: String in ABILITIES:
		abilities[a] = 10
	if av is Dictionary:
		for k: Variant in av:
			var short: String = ABILITY_LONG.get(str(k).to_lower(), str(k).to_lower())
			if abilities.has(short):
				abilities[short] = _i(av[k], 10)
	out["abilities"] = abilities
	# saves / skills
	var saves := {}
	var skills := {}
	var svs: Variant = d.get("saves", {})
	if svs is Dictionary:
		for k: Variant in svs:
			var short2: String = ABILITY_LONG.get(str(k).to_lower(), str(k).to_lower())
			saves[short2] = _i(svs[k])
	var sk: Variant = d.get("skills", {})
	if sk is Dictionary:
		for k: Variant in sk:
			skills[str(k).to_lower()] = _i(sk[k])
	var profs: Variant = d.get("proficiencies", [])
	if profs is Array:
		for p: Variant in profs:
			if not (p is Dictionary):
				continue
			var idx := _s(Map.resolve(p, "proficiency.index|index"))
			if idx.begins_with("saving-throw-"):
				saves[idx.substr(13)] = _i(p.get("value", 0))
			elif idx.begins_with("skill-"):
				skills[idx.substr(6).replace("-", "_")] = _i(p.get("value", 0))
	out["saves"] = saves
	out["skills"] = skills
	# senses
	var senses := {}
	var sn: Variant = d.get("senses", {})
	if sn is Dictionary:
		for k: Variant in sn:
			var key2 := str(k).to_lower()
			if key2 == "passive_perception":
				senses["passive_perception"] = _i(sn[k])
			elif key2 in ["darkvision", "blindsight", "tremorsense", "truesight"]:
				senses[key2 + "_ft"] = _i(sn[k])
			else:
				senses["text"] = (str(senses.get("text", "")) + ", " + "%s %s" % [cap(key2), _s(sn[k])]).trim_prefix(", ")
	for k: String in ["darkvision", "blindsight", "tremorsense", "truesight"]:
		if d.get(k) != null and _i(d[k]) > 0:
			senses[k + "_ft"] = _i(d[k])
	if d.get("passive_perception") != null:
		senses["passive_perception"] = _i(d["passive_perception"])
	if not senses.has("darkvision_ft"):
		senses["darkvision_ft"] = 0
	out["senses"] = senses
	out["languages"] = _s(d.get("languages", ""))
	for k: String in ["resistances", "immunities", "vulnerabilities", "condition_immunities"]:
		out[k] = _s(d.get(k, ""))
	var gear := _s(d.get("gear", ""))
	if not gear.is_empty():
		out["gear"] = gear
	# traits + actions
	out["traits"] = _named_list(d.get("traits", []))
	var actions: Array = []
	actions.append_array(_actions(d.get("actions", []), ""))
	actions.append_array(_actions(d.get("bonus_actions", []), "bonus"))
	actions.append_array(_actions(d.get("reactions", []), "reaction"))
	actions.append_array(_actions(d.get("legendary_actions", []), "legendary"))
	var order := {"action": 0, "bonus": 1, "reaction": 2, "legendary": 3}
	var n := 0
	for a: Dictionary in actions:
		a["_o"] = int(order.get(a["kind"], 0)) * 100000 + _i(a.get("_o", 0)) * 1000 + n
		n += 1
	actions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["_o"]) < int(b["_o"]))
	for a: Dictionary in actions:
		a.erase("_o")
	out["actions"] = actions
	out["init_bonus"] = _i(d["init_bonus"]) if d.get("init_bonus") != null else ability_mod(abilities["dex"])
	e["data"] = out
	e["num"] = cr
	_add_tag(e, "type:" + str(out["type"]))
	_add_tag(e, "size:" + str(out["size"]))
	if crv != null:
		_add_tag(e, "cr:" + str(out["cr"]))
	if str(e["summary"]).is_empty():
		e["summary"] = monster_summary(out)


static func monster_summary(d: Dictionary) -> String:
	var parts := PackedStringArray()
	var st := size_type_label(_s(d.get("size", "")), _s(d.get("type", "")))
	if not st.is_empty():
		parts.append(st)
	if not _s(d.get("cr", "")).is_empty():
		parts.append(I18n.t("CR %s") % _s(d["cr"]))
	elif d.has("level"):
		parts.append(I18n.t("Level %s##creature") % signed(_i(d["level"])).trim_prefix("+"))
	parts.append(I18n.t("AC %d") % _i(d.get("ac", 10)))
	parts.append(I18n.t("HP %d") % _i(d.get("hp", 0)))
	return " · ".join(parts)


static func _named_list(v: Variant) -> Array:
	var out: Array = []
	if not (v is Array):
		return out
	for el: Variant in v:
		if not (el is Dictionary):
			continue
		var name := _s(el.get("name", "")) + _usage(el)
		var desc := Map.clean_text(Map.to_text(Map.first_of(el, ["desc", "description"])))
		if name.is_empty() and desc.is_empty():
			continue
		out.append({"name": name, "desc": desc})
	return out


static func _usage(el: Dictionary) -> String:
	if _s(el.get("name", "")).contains("("):
		return ""
	var u: Variant = el.get("usage_limits", el.get("usage"))
	if not (u is Dictionary):
		return ""
	var t := str(u.get("type", "")).to_lower().replace("_", " ")
	match t:
		"per day":
			var times := _i(u.get("param", u.get("times", 0)))
			var lair := _i(u.get("times_in_lair", 0))
			if lair > 0:
				return " (%d/Day, or %d/Day in Lair)" % [times, lair]
			return " (%d/Day)" % times if times > 0 else ""
		"recharge on roll", "recharge":
			var lo := _i(u.get("param", u.get("min_value", 6)))
			return " (Recharge 6)" if lo >= 6 else " (Recharge %d–6)" % lo
		"recharge after rest":
			return " (Recharge after a Short or Long Rest)"
	return ""


static func _actions(v: Variant, kind: String) -> Array:
	var out: Array = []
	if not (v is Array):
		return out
	for el: Variant in v:
		if not (el is Dictionary):
			continue
		var k := kind
		if k.is_empty():
			match str(el.get("action_type", el.get("kind", "action"))).to_upper():
				"BONUS_ACTION", "BONUS":
					k = "bonus"
				"REACTION":
					k = "reaction"
				"LEGENDARY_ACTION", "LEGENDARY", "LAIR_ACTION", "MYTHIC_ACTION":
					k = "legendary"
				_:
					k = "action"
		var name := _s(el.get("name", "")) + _usage(el)
		var cost := _i(el.get("legendary_action_cost", 0))
		if k == "legendary" and cost > 1 and not name.contains("("):
			name += " (Costs %d Actions)" % cost
		var desc := Map.clean_text(Map.to_text(Map.first_of(el, ["desc", "description"])))
		if name.is_empty() and desc.is_empty():
			continue
		out.append({"name": name, "desc": desc, "kind": k, "_o": _i(el.get("order_in_statblock", 0))})
	return out

# ================================================================ class / subclass

static func _finish_class(e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var out := {}
	var hd := _s(d.get("hit_die", ""))
	if not hd.is_empty():
		out["hit_die"] = "d" + str(_i(hd)) if _i(hd) > 0 else hd
	var caster := _s(d.get("caster_type", ""))
	if not caster.is_empty() and caster.to_upper() != "NONE":
		out["caster_type"] = cap(caster.to_lower())
	for k: String in ["primary_abilities", "saving_throws", "subclass_of"]:
		var t := _s(d.get(k, ""))
		if not t.is_empty():
			out[k] = t
	# features: level features, table columns, core traits
	var leveled: Array = []      # {level, name, desc}
	var columns: Array = []      # {name, values: {level: text}, pb: bool}
	var core := ""
	var extra: Array = []
	var fv: Variant = d.get("features", [])
	if fv is Array:
		for f: Variant in fv:
			if not (f is Dictionary):
				continue
			var name := _s(f.get("name", ""))
			var desc := Map.clean_text(Map.to_text(Map.first_of(f, ["desc", "description"])))
			var ftype := str(f.get("feature_type", "CLASS_LEVEL_FEATURE"))
			var table: Variant = f.get("data_for_class_table", [])
			if ftype == "CORE_TRAITS_TABLE":
				core = desc
			elif table is Array and not (table as Array).is_empty() and ftype != "CLASS_LEVEL_FEATURE":
				var values := {}
				for row: Variant in table:
					if row is Dictionary:
						values[_i(row.get("level", 0))] = _s(row.get("column_value", ""))
				columns.append({"name": name, "values": values, "pb": ftype == "PROFICIENCY_BONUS", "slot": ftype == "SPELL_SLOTS"})
			else:
				var lvl := 0
				var ga: Variant = f.get("gained_at")
				if ga is Array:
					for g: Variant in ga:
						if g is Dictionary:
							var gl := _i(g.get("level", 0))
							if gl > 0 and (lvl == 0 or gl < lvl):
								lvl = gl
				elif f.get("level") != null:
					lvl = _i(f["level"])
				if lvl > 0:
					leveled.append({"level": lvl, "name": name, "desc": desc, "levels": ga if ga is Array else []})
				elif not desc.is_empty() and desc != "[Column data]":
					extra.append({"name": name, "desc": desc})
	leveled.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["level"]) < int(b["level"]) if int(a["level"]) != int(b["level"]) else str(a["name"]) < str(b["name"]))
	var body := PackedStringArray()
	if not str(e["body_md"]).is_empty():
		body.append(e["body_md"])
	if not core.is_empty():
		body.append("## %s\n\n%s" % [I18n.t("Core traits"), core])
	if not columns.is_empty():
		body.append("## %s\n\n%s" % [I18n.t("Class table"), _class_table(leveled, columns)])
	if not leveled.is_empty():
		var sec := PackedStringArray(["## " + I18n.t("Features")])
		for f: Dictionary in leveled:
			sec.append("### %s\n\n%s" % [I18n.t("Level %d: %s##feature") % [f["level"], f["name"]], f["desc"]])
		body.append("\n\n".join(sec))
	for x: Dictionary in extra:
		body.append("## %s\n\n%s" % [x["name"], x["desc"]])
	e["body_md"] = "\n\n".join(body)
	out["feature_count"] = leveled.size()
	e["data"] = out
	if out.has("subclass_of"):
		_add_tag(e, "class:" + str(out["subclass_of"]))
	if str(e["summary"]).is_empty():
		var parts := PackedStringArray()
		if e["type"] == "subclass":
			parts.append(I18n.t("Subclass"))
			if out.has("subclass_of"):
				parts.append(str(out["subclass_of"]))
		else:
			parts.append(I18n.t("Class"))
			if out.has("hit_die"):
				parts.append(I18n.t("HD %s") % die_label(str(out["hit_die"])))
			if out.has("primary_abilities"):
				parts.append(str(out["primary_abilities"]))
			elif out.has("saving_throws"):
				parts.append(I18n.t("Saves %s") % str(out["saving_throws"]))
			if out.has("caster_type"):
				parts.append(I18n.t("Spellcaster"))
		e["summary"] = " · ".join(parts)


static func _class_table(leveled: Array, columns: Array) -> String:
	var cols: Array = []
	var slots: Array = []
	var pb: Dictionary = {}
	for c: Dictionary in columns:
		if c["pb"]:
			pb = c
		elif c["slot"]:
			slots.append(c)
		else:
			cols.append(c)
	slots.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _i(a["name"]) < _i(b["name"]))
	cols.append_array(slots)
	var head := PackedStringArray([I18n.t("Level##character")])
	if not pb.is_empty():
		head.append(I18n.t("PB"))
	head.append(I18n.t("Features"))
	for c: Dictionary in cols:
		head.append(str(c["name"]))
	var lines := PackedStringArray(["| " + " | ".join(head) + " |", "|" + "---|".repeat(head.size())])
	for lvl in range(1, 21):
		var row := PackedStringArray([str(lvl)])
		if not pb.is_empty():
			row.append(str((pb["values"] as Dictionary).get(lvl, "")))
		var names := PackedStringArray()
		for f: Dictionary in leveled:
			var at := int(f["level"]) == lvl
			for g: Variant in f["levels"]:
				if g is Dictionary and _i(g.get("level", 0)) == lvl:
					at = true
			if at:
				names.append(str(f["name"]))
		row.append(", ".join(names) if not names.is_empty() else "—")
		for c: Dictionary in cols:
			row.append(str((c["values"] as Dictionary).get(lvl, "—")))
		lines.append("| " + " | ".join(row) + " |")
	return "\n".join(lines)

# ================================================================ species / feat / background / item / rule

static func _finish_species(e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var out := {}
	var names := PackedStringArray()
	var tv: Variant = d.get("traits", [])
	if tv is Array:
		for t: Variant in tv:
			if not (t is Dictionary):
				continue
			var n := _s(t.get("name", ""))
			match n.to_lower():
				"size":
					out["size"] = _s(t.get("desc", ""))
				"speed":
					out["speed"] = _s(t.get("desc", ""))
				"creature type":
					out["creature_type"] = _s(t.get("desc", ""))
				_:
					if not n.is_empty():
						names.append(n)
	var tn: Variant = d.get("trait_names", [])
	if tn is Array:
		for t: Variant in tn:
			names.append(_s(t))
	for k: String in ["size", "creature_type", "subspecies_of"]:
		if not out.has(k) and not _s(d.get(k, "")).is_empty():
			out[k] = _s(d[k])
	if not out.has("speed") and d.get("speed") != null:
		out["speed"] = "%d feet" % _i(d["speed"]) if (d["speed"] is float or d["speed"] is int) else _s(d["speed"])
	if not names.is_empty():
		out["traits"] = ", ".join(names)
	e["data"] = out
	if str(e["summary"]).is_empty():
		var parts := PackedStringArray([(I18n.t("Subspecies of %s") % str(out["subspecies_of"])) if out.has("subspecies_of") else I18n.t("Species")])
		if out.has("speed"):
			parts.append(range_text(str(out["speed"])))
		if not names.is_empty():
			var shown := names.slice(0, 3)
			parts.append(", ".join(shown) + (" …" if names.size() > 3 else ""))
		e["summary"] = " · ".join(parts)


static func _finish_feat(e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var out := {}
	var cat := _s(d.get("category", ""))
	if not cat.is_empty():
		out["category"] = cap(cat.replace("-", " ").replace("_", " "))
		_add_tag(e, "feat:" + str(out["category"]))
	var pre := _s(d.get("prerequisite", ""))
	if not pre.is_empty():
		out["prerequisite"] = pre
	e["data"] = out
	if str(e["summary"]).is_empty():
		var parts := PackedStringArray()
		parts.append((I18n.t("Feat (%s)") % feat_category_label(str(out["category"]))) if out.has("category") else I18n.t("Feat"))
		if out.has("prerequisite"):
			parts.append(I18n.t("Prerequisite: %s") % pre)
		else:
			var fl := first_line(e["body_md"], 80)
			if not fl.is_empty():
				parts.append(fl)
		e["summary"] = " · ".join(parts)


static func _finish_background(e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var out := {}
	var bv: Variant = d.get("benefits", [])
	if bv is Array:
		for b: Variant in bv:
			if not (b is Dictionary):
				continue
			var t := str(b.get("type", "")).to_lower()
			var desc := _s(b.get("desc", ""))
			if desc.is_empty():
				continue
			match t:
				"ability_score":
					out["ability_scores"] = desc
				"feat":
					out["feat"] = desc
				"skill_proficiency":
					out["skills"] = desc
				"tool_proficiency":
					out["tools"] = desc
	for k: String in ["ability_scores", "feat"]:
		if not out.has(k) and not _s(d.get(k, "")).is_empty():
			out[k] = _s(d[k])
	e["data"] = out
	if str(e["summary"]).is_empty():
		var parts := PackedStringArray([I18n.t("Background")])
		if out.has("ability_scores"):
			parts.append(str(out["ability_scores"]))
		if out.has("feat"):
			parts.append(I18n.t("Feat: %s") % str(out["feat"]))
		e["summary"] = " · ".join(parts)


static func cost_text(v: Variant) -> String:
	if v is String:
		var m := Map.rx("^\\s*([\\d.,]+)\\s*([a-zA-Z]{2})\\s*$").search(v)
		if m:
			var coin := m.get_string(2).to_lower()
			return "%s %s" % [m.get_string(1), I18n.t(COIN_LABELS[coin]) if COIN_LABELS.has(coin) else m.get_string(2).to_upper()]
		if not (v as String).strip_edges().is_valid_float():
			return (v as String).strip_edges()
	var gp := _f(v)
	if gp <= 0.0:
		return ""
	if gp >= 1.0 and is_equal_approx(gp, roundf(gp)):
		return "%d %s" % [int(roundf(gp)), I18n.t(COIN_LABELS["gp"])]
	var sp := gp * 10.0
	if is_equal_approx(sp, roundf(sp)):
		return "%d %s" % [int(roundf(sp)), I18n.t(COIN_LABELS["sp"])]
	return "%d %s" % [int(roundf(gp * 100.0)), I18n.t(COIN_LABELS["cp"])]


static func _finish_item(e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var out := {}
	var cat := _s(d.get("category", ""))
	if not cat.is_empty():
		out["category"] = cat
		_add_tag(e, "category:" + cat)
	var rarity := _s(d.get("rarity", ""))
	if not rarity.is_empty():
		out["rarity"] = cap(rarity)
		_add_tag(e, "rarity:" + rarity)
		e["num"] = float(RARITY_RANK.get(rarity.to_lower(), 0))
	if d.has("attunement"):
		var att := _b(d["attunement"])
		out["attunement"] = att
		if att:
			_add_tag(e, "attunement")
			var det := _s(d.get("attunement_detail", ""))
			if not det.is_empty():
				out["attunement_detail"] = det
	var cost := cost_text(d.get("cost"))
	if not cost.strip_edges().is_empty():
		out["cost"] = cost
	var w := _f(d.get("weight"))
	if w > 0.0:
		out["weight"] = "%s %s" % [Map.num_str(w), _s(d.get("weight_unit", "lb")) if not _s(d.get("weight_unit", "")).is_empty() else "lb"]
	var weapon: Variant = d.get("weapon")
	if weapon is Dictionary:
		var dmg := ("%s %s" % [_s(weapon.get("damage_dice", "")), _s(Map.resolve(weapon, "damage_type.name"))]).strip_edges()
		if not dmg.is_empty():
			out["damage"] = dmg
		var props := PackedStringArray()
		var pv: Variant = weapon.get("properties", [])
		if pv is Array:
			for p: Variant in pv:
				if not (p is Dictionary):
					continue
				var pn := _s(Map.resolve(p, "property.name|name"))
				var ptype := _s(Map.resolve(p, "property.type"))
				var detail := _s(p.get("detail", ""))
				if ptype.to_lower() == "mastery":
					out["mastery"] = pn
				elif not pn.is_empty():
					props.append(pn + (" (%s)" % detail if not detail.is_empty() else ""))
		if not props.is_empty():
			out["properties"] = ", ".join(props)
		out["weapon_type"] = "Martial" if _b(weapon.get("is_martial", false)) else "Simple"
	var armor: Variant = d.get("armor")
	if armor is Dictionary:
		var acd := _s(armor.get("ac_display", ""))
		if not acd.is_empty():
			out["armor_class"] = acd
		if not _s(armor.get("category", "")).is_empty():
			out["armor_category"] = cap(_s(armor["category"]))
		if _b(armor.get("grants_stealth_disadvantage", false)):
			out["stealth"] = "Disadvantage"
		if _i(armor.get("strength_score_required", 0)) > 0:
			out["strength"] = _i(armor["strength_score_required"])
	for k: String in ["damage", "properties", "mastery", "armor_class"]:
		if not out.has(k) and not _s(d.get(k, "")).is_empty():
			out[k] = _s(d[k])
	e["data"] = out
	if str(e["summary"]).is_empty():
		var parts := PackedStringArray()
		if not cat.is_empty():
			parts.append(item_category_label(cat))
		if out.has("rarity"):
			parts.append(rarity_label(rarity))
		if _b(out.get("attunement", false)):
			parts.append(I18n.t("Attunement"))
		for k: String in ["damage", "armor_class", "cost", "weight"]:
			if out.has(k) and (e["type"] == "item" or k in ["damage", "armor_class"]):
				parts.append((I18n.t("AC %s") % str(out[k])) if k == "armor_class" else str(out[k]))
		e["summary"] = " · ".join(parts)


static func _finish_rule(e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var out := {}
	var rs := _s(d.get("ruleset", ""))
	if not rs.is_empty():
		var i := rs.find("_")
		var words := PackedStringArray()
		for w in (rs.substr(i + 1) if i >= 0 else rs).replace("-", " ").split(" ", false):
			words.append(cap(w))
		var pretty := " ".join(words)
		out["ruleset"] = pretty
		_add_tag(e, "ruleset:" + pretty)
	for k: Variant in d:
		if k != "ruleset" and not Map.is_empty(d[k]) and not (d[k] is Dictionary or d[k] is Array):
			out[k] = d[k]
	e["data"] = out
	if str(e["summary"]).is_empty():
		var fl := first_line(e["body_md"], 90)
		e["summary"] = ("%s · %s" % [out["ruleset"], fl]) if out.has("ruleset") and not fl.is_empty() else (fl if not fl.is_empty() else str(out.get("ruleset", "")))

# ================================================================ PF2e (Foundry pack JSON)

static func _finish_pf2e(type: String, e: Dictionary) -> void:
	var d: Dictionary = e["data"]
	var traits: Array = d.get("pf_traits", []) if d.get("pf_traits") is Array else []
	var out := {}
	if d.get("level") != null:
		out["level"] = _i(d["level"])
		e["num"] = float(out["level"])
		_add_tag(e, "level:%d" % out["level"])
	var rarity := _s(d.get("rarity", ""))
	if not rarity.is_empty() and rarity != "common":
		out["rarity"] = cap(rarity)
		_add_tag(e, "rarity:" + rarity)
	for t: Variant in traits:
		_add_tag(e, "trait:" + _s(t))
	if not traits.is_empty():
		out["trait_list"] = ", ".join(PackedStringArray(traits))
	if not _s(d.get("publication", "")).is_empty():
		out["publication"] = _s(d["publication"])
	match type:
		"monster":
			out["size"] = PF_SIZES.get(_s(d.get("pf_size", "")), cap(_s(d.get("pf_size", ""))))
			out["type"] = cap(_s(traits[traits.size() - 1])) if not traits.is_empty() else ""
			out["alignment"] = ""
			out["cr"] = ""
			out["ac"] = _i(d.get("ac", 10))
			out["hp"] = _i(d.get("hp", 0))
			out["hit_dice"] = ""
			var speed := {"walk": _i(Map.resolve(d, "speed.walk"))}
			var os: Variant = d.get("other_speeds", [])
			if os is Array:
				for o: Variant in os:
					if o is Dictionary:
						speed[_s(o.get("type", "other"))] = _i(o.get("value", 0))
			out["speed"] = speed
			var abilities := {}
			var mods: Variant = d.get("ability_mods", {})
			for a: String in ABILITIES:
				abilities[a] = 10 + 2 * _i((mods as Dictionary).get(a, 0) if mods is Dictionary else 0)
			out["abilities"] = abilities
			out["saves"] = {}
			out["saves_text"] = "Fort %s, Ref %s, Will %s" % [signed(_i(d.get("fortitude", 0))), signed(_i(d.get("reflex", 0))), signed(_i(d.get("will", 0)))]
			var skills := {}
			var sk: Variant = d.get("pf_skills", {})
			if sk is Dictionary:
				for k: Variant in sk:
					skills[str(k)] = _i(Map.resolve(sk[k], "base|value"))
			out["skills"] = skills
			out["perception"] = _i(d.get("perception", 0))
			var senses := {"darkvision_ft": 0}
			var st: Variant = d.get("pf_senses", [])
			if st is Array and not (st as Array).is_empty():
				senses["text"] = ", ".join(PackedStringArray(st))
				# PF2e darkvision has no range limit; 60 ft. is used as the token vision default
				if (st as Array).has("darkvision") or (st as Array).has("greater-darkvision"):
					senses["darkvision_ft"] = 60
			out["senses"] = senses
			out["languages"] = _s(d.get("languages", ""))
			out["init_bonus"] = out["perception"]
			var passives: Array = []
			var actions: Array = []
			var items: Variant = d.get("pf_items", [])
			if items is Array:
				for it: Variant in items:
					if not (it is Dictionary):
						continue
					var sys: Variant = it.get("system", {})
					if not (sys is Dictionary):
						continue
					var name := _s(it.get("name", ""))
					match str(it.get("type", "")):
						"melee":
							var dmg := PackedStringArray()
							var rolls: Variant = sys.get("damageRolls", {})
							if rolls is Dictionary:
								for r: Variant in (rolls as Dictionary).values():
									if r is Dictionary:
										dmg.append("%s %s" % [_s(r.get("damage", "")), _s(r.get("damageType", ""))])
							var tr := _s(Map.resolve(sys, "traits.value"))
							var desc := "Strike %s%s; Damage %s" % [signed(_i(Map.resolve(sys, "bonus.value"))), " (%s)" % tr if not tr.is_empty() else "", " plus ".join(dmg)]
							var extra := Map.html_to_md(_s(Map.resolve(sys, "description.value")))
							if not extra.is_empty():
								desc += "\n\n" + extra
							actions.append({"name": name, "desc": desc, "kind": "action"})
						"action":
							var at := _s(Map.resolve(sys, "actionType.value"))
							var body := Map.html_to_md(_s(Map.resolve(sys, "description.value")))
							if at == "passive":
								passives.append({"name": name, "desc": body})
							else:
								var n := _i(Map.resolve(sys, "actions.value"))
								if at == "free":
									name += " (Free Action)"
								elif at == "action" and n > 1:
									name += " (%d Actions)" % n
								actions.append({"name": name, "desc": body, "kind": "reaction" if at == "reaction" else "action"})
			out["traits"] = passives
			out["actions"] = actions
			_add_tag(e, "size:" + str(out["size"]))
			e["summary"] = " · ".join(PackedStringArray([I18n.t("Creature %d") % _i(out.get("level", 0)), size_label(str(out["size"])),
				I18n.t("AC %d") % int(out["ac"]), I18n.t("HP %d") % int(out["hp"])]))
		"spell":
			var ct := _s(d.get("casting_time", ""))
			if ct.is_valid_int():
				ct = I18n.t("%s action" if ct == "1" else "%s actions") % ct
			out["casting_time"] = ct
			for k: String in ["traditions", "range", "target", "duration", "save", "damage"]:
				if not _s(d.get(k, "")).is_empty():
					out[k] = _s(d[k])
			var area := _s(d.get("area", "")).strip_edges()
			if not area.is_empty() and not area.begins_with("ft"):
				out["area"] = area
			var dt := _s(d.get("damage_types", ""))
			if not dt.is_empty():
				out["damage_types"] = dt
			if out.has("traditions"):
				for t: String in str(out["traditions"]).split(", "):
					_add_tag(e, "tradition:" + t)
			var parts := PackedStringArray([I18n.t("Rank %d") % _i(out.get("level", 0))])
			for k: String in ["traditions", "range"]:
				if out.has(k):
					parts.append(str(out[k]))
			e["summary"] = " · ".join(parts)
		_:
			if not _s(d.get("group", "")).is_empty():
				out["group"] = _s(d["group"])
	e["data"] = out


# ================================================================ own entries (Compendium.own_save)

## Facet tags of an own entry, the same ones the sources' entries get (quick filters of the view).
static func own_tags(type: String, d: Dictionary) -> Array:
	var tags: Array = []
	match type:
		"spell":
			tags.append("level:%d" % int(d.get("level", 0)))
			if not str(d.get("school", "")).strip_edges().is_empty():
				tags.append("school:" + str(d["school"]).strip_edges().to_lower())
			for c in str(d.get("classes", "")).split(",", false):
				if not c.strip_edges().is_empty():
					tags.append("class:" + c.strip_edges().to_lower())
			for flag: String in ["concentration", "ritual"]:
				if bool(d.get(flag, false)):
					tags.append(flag)
		"magic_item":
			if not str(d.get("rarity", "")).strip_edges().is_empty():
				tags.append("rarity:" + str(d["rarity"]).strip_edges().to_lower())
			if bool(d.get("attunement", false)):
				tags.append("attunement")
		"item":
			if not str(d.get("category", "")).strip_edges().is_empty():
				tags.append("category:" + str(d["category"]).strip_edges().to_lower())
	return tags


## Sort number of an own entry (spell level; 0 otherwise).
static func own_num(type: String, d: Dictionary) -> float:
	return float(int(d.get("level", 0))) if type == "spell" else 0.0
