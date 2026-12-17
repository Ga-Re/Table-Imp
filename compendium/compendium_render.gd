extends RefCounted
## Detail renderers of the compendium: normalized entry -> Markdown (shown through
## Markdown.to_bbcode in a RichTextLabel, also used for "Copy as Markdown").
## Dedicated layouts: spell card, monster stat block, class / subclass / species pages, feats,
## backgrounds, items; everything else falls back to a key/value table + the markdown body.
## Pure static, no scene tree. Labels are translated (I18n.t), rules text stays in the source language.
## Entries of packaged sources (e.g. the German SRD 5.2.1) carry their own type line and facts (data.kind_line,
## data.facts [[label, value]]): those replace the fact list built from code values for non-monsters; monsters
## keep their stat block with the package's type line. Their attribution (entry.attr, set by Compendium.get_entry)
## goes with them: attribution_md / attribution_bb.

const Norm := preload("res://compendium/compendium_normalize.gd")
const Map := preload("res://compendium/compendium_map.gd")

## [kind, section heading (English catalog key, translated at display)]
const KIND_HEADINGS := [["action", "Actions"], ["bonus", "Bonus actions"], ["reaction", "Reactions"], ["legendary", "Legendary actions"]]
## Labels of well-known data keys (generic fallback table and fact lists): English catalog keys,
## translated at display by key_label().
const KEY_LABELS := {
	"level": "Level##character", "school": "School", "classes": "Classes", "casting_time": "Casting time", "range": "Range##spell",
	"duration": "Duration##spell", "components": "Components", "concentration": "Concentration", "ritual": "Ritual",
	"damage": "Damage", "damage_types": "Damage type", "save": "Saving throw", "attack": "Attack roll",
	"hit_die": "Hit die", "caster_type": "Spellcasting", "primary_abilities": "Primary abilities",  # i18n-ok
	"saving_throws": "Saving throws", "subclass_of": "Class", "feature_count": "Features",
	"size": "Size", "speed": "Speed##creature", "creature_type": "Creature type", "subspecies_of": "Subspecies of",
	"traits": "Traits", "category": "Category", "prerequisite": "Prerequisite",
	"ability_scores": "Ability scores", "feat": "Feat", "skills": "Skills", "tools": "Tools",
	"rarity": "Rarity", "attunement": "Attunement", "attunement_detail": "Attunement by", "cost": "Cost",
	"weight": "Weight", "properties": "Properties", "mastery": "Mastery", "weapon_type": "Weapon type",
	"armor_class": "Armor Class", "armor_category": "Armor type", "stealth": "Stealth", "strength": "Minimum Strength",
	"ruleset": "Chapter", "traditions": "Traditions", "target": "Target##spell", "area": "Area##spell", "trait_list": "Traits",
	"publication": "Publication", "group": "Group##rules", "languages": "Languages", "alignment": "Alignment##creature",
}
## Monster value tiles: key -> [caption, short caption for narrow panes] (English catalog keys).
const TILE_LABELS := {
	"ac": ["Armor Class", "AC"], "hp": ["Hit Points", "HP"], "init": ["Initiative", "Init"],
	"perception": ["Perception", "Perc."], "cr": ["Challenge", "CR"], "level": ["Level##character", "Level##character"],
}


static var _url_re: RegEx   # web addresses in attributions (linked_bb)

## Markdown page of an entry. `source` = Compendium.get_source(entry.source) (may be {}).
## with_title adds a "# Name" heading and a source/attribution footer (clipboard export).
static func markdown(entry: Dictionary, source: Dictionary = {}, with_title: bool = false) -> String:
	if entry.is_empty():
		return ""
	var d: Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
	var parts := PackedStringArray()
	if with_title:
		parts.append("# " + str(entry.get("name", "")))
	var body := ""
	var type := str(entry.get("type", ""))
	var own_facts := not (type in ["monster", "rule", "condition"]) and (d.get("facts") is Array and not (d["facts"] as Array).is_empty() \
		or not str(d.get("kind_line", "")).is_empty())
	match "facts" if own_facts else type:
		"facts":
			body = _facts_md(entry, d)
		"spell":
			body = _spell(entry, d)
		"monster":
			body = _monster(entry, d)
		"class", "subclass":
			body = _facts_page(entry, d, ["subclass_of", "hit_die", "primary_abilities", "saving_throws", "caster_type"])
		"species":
			body = _facts_page(entry, d, ["subspecies_of", "creature_type", "size", "speed", "traits"])
		"feat":
			body = _facts_page(entry, d, ["category", "prerequisite"])
		"background":
			body = _facts_page(entry, d, ["ability_scores", "feat", "skills", "tools"])
		"item", "magic_item":
			body = _item(entry, d)
		"rule":
			body = _rule(entry, d)
		"condition":
			body = str(entry.get("body_md", ""))
			if body.is_empty():
				body = _generic(entry, d)
		_:
			body = _generic(entry, d)
	parts.append(body)
	if with_title:
		var foot := PackedStringArray()
		if not source.is_empty():
			foot.append(I18n.t("Source: %s (%s)") % [source.get("name", ""), source.get("license", "")])
		elif not str(entry.get("license", "")).is_empty():
			foot.append(I18n.t("License: %s") % str(entry["license"]))
		if not str(entry.get("url", "")).is_empty():
			foot.append(str(entry["url"]))
		if not foot.is_empty():
			parts.append("---\n*%s*" % " · ".join(foot))
		if not str(source.get("attribution", "")).is_empty():
			parts.append("*%s*" % str(source["attribution"]).replace("\n", " ").replace("*", ""))
		elif not attribution_md(entry).is_empty():
			parts.append(attribution_md(entry))
	return "\n\n".join(parts).strip_edges()


## Type line and facts of a packaged entry ({subtitle: data.kind_line, facts: data.facts}; {} when it has neither).
static func tr_of(entry: Dictionary) -> Dictionary:
	var d: Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
	var facts: Array = d["facts"] if d.get("facts") is Array else []
	if str(d.get("kind_line", "")).is_empty() and facts.is_empty():
		return {}
	return {"subtitle": str(d.get("kind_line", "")), "facts": facts}


## Short source line of an entry that carries an attribution ("" if it has none): "Source: <name> (<licence>)".
static func attribution_line(entry: Dictionary) -> String:
	var at: Dictionary = entry["attr"] if entry.get("attr") is Dictionary else {}
	if at.is_empty():
		return ""
	return I18n.t("Source: %s (%s)") % [at.get("name", ""), at.get("license", "")]


## Attribution footer of an entry of a packaged source as Markdown ("" for other entries): source name, licence and
## the entry's address, then the whole attribution. The package's licence (e.g. CC BY 4.0) asks for it wherever
## its text is shown or goes (detail pane, link windows, stat blocks, the Markdown copy).
static func attribution_md(entry: Dictionary) -> String:
	var at: Dictionary = entry["attr"] if entry.get("attr") is Dictionary else {}
	if at.is_empty():
		return ""
	var tl := attribution_line(entry)
	if not str(at.get("url", "")).is_empty():
		tl += " · " + str(at["url"])
	var parts := PackedStringArray(["*%s*" % tl.replace("*", "")])
	var ta := str(at.get("attribution", "")).strip_edges()
	if not ta.is_empty():
		parts.append("*%s*" % ta.replace("\n", " ").replace("*", ""))
	return "\n\n".join(parts)


## The attribution footer as BBCode for a RichTextLabel ("" for entries without one): muted, web addresses as links.
static func attribution_bb(entry: Dictionary) -> String:
	var at: Dictionary = entry["attr"] if entry.get("attr") is Dictionary else {}
	if at.is_empty():
		return ""
	var lines := PackedStringArray([linked_bb(attribution_line(entry))])
	var ta := str(at.get("attribution", "")).strip_edges()
	if not ta.is_empty():
		lines.append(linked_bb(ta.replace("\n", " ")))
	return "[color=#%s]%s[/color]" % [AppTheme.MUTED.to_html(false), "\n".join(lines)]


## BBCode of a plain text (a licence attribution) with its web addresses as links: "[" is escaped, every http(s)
## address becomes [url]; a full stop, comma or bracket right after an address stays outside the link.
static func linked_bb(text: String) -> String:
	if _url_re == null:
		_url_re = RegEx.create_from_string("https?://[^\\s<>\"“”„‚‘’»«\\[\\]]+")
	var out := ""
	var pos := 0
	for m in _url_re.search_all(text):
		var url := m.get_string()
		var tail := ""
		while not url.is_empty() and ".,;:!?)".contains(url.right(1)):
			tail = url.right(1) + tail
			url = url.left(-1)
		out += text.substr(pos, m.get_start() - pos).replace("[", "[lb]")
		out += "[url=%s][color=#%s]%s[/color][/url]" % [url, AppTheme.INFO.to_html(false), url] + tail.replace("[", "[lb]")
		pos = m.get_end()
	return out + text.substr(pos).replace("[", "[lb]")


## Page of a packaged entry: its own type line, its facts (label / value pairs) and the text.
static func _facts_md(entry: Dictionary, d: Dictionary) -> String:
	var lines := PackedStringArray()
	if not str(d.get("kind_line", "")).is_empty():
		lines.append("*%s*" % str(d["kind_line"]).replace("*", ""))
		lines.append("")
	for f: Variant in d.get("facts", []):
		if f is Array and (f as Array).size() >= 2 and not str(f[1]).strip_edges().is_empty():
			lines.append("**%s:** %s" % [str(f[0]).trim_suffix(":"), str(f[1]).replace("\n", " ").strip_edges()])
	var body := str(entry.get("body_md", ""))
	if not body.is_empty():
		lines.append("")
		lines.append("---")
		lines.append("")
		lines.append(body)
	return "\n".join(lines).strip_edges()


## One-line subtitle for the detail header: "Spell · SRD 5.2 (Open5e)".
static func subtitle(entry: Dictionary, type_label: String, source: Dictionary = {}) -> String:
	var parts := PackedStringArray([type_label])
	if not str(source.get("name", "")).is_empty():
		parts.append(str(source["name"]))
	return " · ".join(parts)


static func key_label(key: String) -> String:
	return I18n.t(KEY_LABELS[key]) if KEY_LABELS.has(key) else Norm.cap(key.replace("_", " "))


## Display text of a data value by key (dice follow the notation of the active language).
static func _keyed_value(key: String, value: Variant) -> Variant:
	return Norm.die_label(str(value)) if key == "hit_die" else value


static func value_text(v: Variant) -> String:
	if v is bool:
		return I18n.t("Yes") if v else I18n.t("No")
	if v is Dictionary:
		var parts := PackedStringArray()
		for k: Variant in v:
			parts.append("%s %s" % [Norm.cap(str(k).replace("_", " ")), value_text((v as Dictionary)[k])])
		return ", ".join(parts)
	if v is Array:
		var parts2 := PackedStringArray()
		for el: Variant in v:
			var t := value_text(el)
			if not t.is_empty():
				parts2.append(t)
		return ", ".join(parts2)
	return Map.to_text(v, ", ").strip_edges()


static func _fact(lines: PackedStringArray, label: String, value: Variant) -> void:
	var t := value_text(value).replace("\n", " ").strip_edges()
	if not t.is_empty():
		lines.append("**%s:** %s" % [label, t])

# ================================================================ spell card

static func _spell(entry: Dictionary, d: Dictionary) -> String:
	var lines := PackedStringArray()
	var level := Store.i(d.get("level", 0))
	var school := Norm.school_label(str(d.get("school", "")))
	var is_5e := not d.has("traditions") and not str(entry.get("system", "")).begins_with("pf")
	var head := ""
	if is_5e:
		head = I18n.t("Cantrip") if level == 0 else I18n.t("Level %d spell") % level
		if not school.is_empty():
			head += " · " + school
		if bool(d.get("ritual", false)):
			head += " (%s)" % I18n.t("Ritual")
	else:
		head = I18n.t("Spell · Rank %d") % level
	lines.append("*%s*" % head)
	lines.append("")
	_fact(lines, I18n.t("Casting time"), Norm.time_text(str(d.get("casting_time", "")), false))
	var rng := Norm.range_text(str(d.get("range", "")))
	_fact(lines, I18n.t("Range##spell"), rng)
	_fact(lines, I18n.t("Area##spell"), d.get("area", ""))
	_fact(lines, I18n.t("Target##spell"), d.get("target", ""))
	_fact(lines, I18n.t("Components"), d.get("components", ""))
	var dur := Norm.duration_text(str(d.get("duration", "")))
	if bool(d.get("concentration", false)) and not dur.is_empty():
		dur = I18n.t("Concentration, %s") % dur
	_fact(lines, I18n.t("Duration##spell"), dur)
	_fact(lines, I18n.t("Traditions"), d.get("traditions", ""))
	_fact(lines, I18n.t("Classes"), d.get("classes", []))
	var combat := PackedStringArray()
	if bool(d.get("attack", false)):
		combat.append(I18n.t("Attack roll"))
	if not str(d.get("save", "")).is_empty():
		combat.append(I18n.t("Saving throw: %s") % Norm.cap(str(d["save"])))
	var dmg := ("%s %s" % [str(d.get("damage", "")), value_text(d.get("damage_types", ""))]).strip_edges()
	if not dmg.is_empty():
		combat.append(I18n.t("Damage: %s") % dmg)
	if not combat.is_empty():
		lines.append("**%s:** %s" % [I18n.t("Effect##spell"), " · ".join(combat)])
	_fact(lines, I18n.t("Traits"), d.get("trait_list", ""))
	var body := str(entry.get("body_md", ""))
	if not body.is_empty():
		lines.append("")
		lines.append("---")
		lines.append("")
		lines.append(body)
	return "\n".join(lines)

# ================================================================ monster stat block

static func _monster(entry: Dictionary, d: Dictionary) -> String:
	var lines := PackedStringArray()
	var st := Norm.size_type_label(str(d.get("size", "")), str(d.get("type", "")))
	var align := str(d.get("alignment", ""))
	var head := st
	if not align.is_empty():
		head += (", " if not head.is_empty() else "") + align
	if not str(tr_of(entry).get("subtitle", "")).is_empty():
		head = str(tr_of(entry)["subtitle"])
	if not head.is_empty():
		lines.append("*%s*" % head)
		lines.append("")
	var ac := "%d" % Store.i(d.get("ac", 10))
	if not str(d.get("ac_detail", "")).is_empty():
		ac += " (%s)" % d["ac_detail"]
	lines.append("**%s:** %s" % [I18n.t("Armor Class"), ac])
	var hp := "%d" % Store.i(d.get("hp", 0))
	if not str(d.get("hit_dice", "")).is_empty():
		hp += " (%s)" % d["hit_dice"]
	lines.append("**%s:** %s" % [I18n.t("Hit Points"), hp])
	var speed: Variant = d.get("speed", {})
	if not str(d.get("speed_text", "")).is_empty():   # packaged entries: localized text
		_fact(lines, I18n.t("Speed##creature"), d["speed_text"])
	elif speed is Dictionary:
		_fact(lines, I18n.t("Speed##creature"), Norm.speed_text(speed, true))
	else:
		_fact(lines, I18n.t("Speed##creature"), speed)
	if d.has("init_bonus"):
		lines.append("**%s:** %s" % [I18n.t("Initiative"), Norm.signed(Store.i(d["init_bonus"]))])
	# ability table: score (modifier) and saving throw
	var ab: Variant = d.get("abilities", {})
	if ab is Dictionary and not (ab as Dictionary).is_empty():
		var saves: Dictionary = d.get("saves", {}) if d.get("saves") is Dictionary else {}
		var head_row := PackedStringArray([" "])
		var score_row := PackedStringArray([I18n.t("Score")])
		var save_row := PackedStringArray([I18n.t("Save##throw")])
		for a: String in Norm.ABILITIES:
			var score := Store.i(ab.get(a, 10), 10)
			var mod := Norm.ability_mod(score)
			head_row.append(Norm.ability_label(a))
			score_row.append("%d (%s)" % [score, Norm.signed(mod)])
			var sv := Store.i(saves.get(a, mod), mod)
			save_row.append(("**%s**" if sv != mod else "%s") % Norm.signed(sv))
		lines.append("")
		lines.append("| " + " | ".join(head_row) + " |")
		lines.append("|" + "---|".repeat(head_row.size()))
		lines.append("| " + " | ".join(score_row) + " |")
		if str(d.get("saves_text", "")).is_empty():
			lines.append("| " + " | ".join(save_row) + " |")
		lines.append("")
	_fact(lines, I18n.t("Saving throws"), d.get("saves_text", ""))
	var skills: Variant = d.get("skills", {})
	if not str(d.get("skills_text", "")).is_empty():
		lines.append("**%s:** %s" % [I18n.t("Skills"), d["skills_text"]])
	elif skills is Dictionary and not (skills as Dictionary).is_empty():
		lines.append("**%s:** %s" % [I18n.t("Skills"), Norm.bonus_list(skills)])
	if d.has("perception"):
		lines.append("**%s:** %s" % [I18n.t("Perception"), Norm.signed(Store.i(d["perception"]))])
	_fact(lines, I18n.t("Vulnerabilities"), Norm.cap(str(d.get("vulnerabilities", ""))))
	_fact(lines, I18n.t("Resistances"), Norm.cap(str(d.get("resistances", ""))))
	_fact(lines, I18n.t("Immunities"), Norm.cap(str(d.get("immunities", ""))))
	_fact(lines, I18n.t("Condition immunities"), Norm.cap(str(d.get("condition_immunities", ""))))
	_fact(lines, I18n.t("Gear"), d.get("gear", ""))
	var senses: Variant = d.get("senses", {})
	if not str(d.get("senses_text", "")).is_empty():
		_fact(lines, I18n.t("Senses"), d["senses_text"])
	elif senses is Dictionary:
		_fact(lines, I18n.t("Senses"), Norm.senses_text(senses, true))
	var langs := str(d.get("languages", ""))
	lines.append("**%s:** %s" % [I18n.t("Languages"), langs if not langs.is_empty() else "—"])
	if not str(d.get("cr_text", "")).is_empty():
		lines.append("**%s:** %s" % [I18n.t("Challenge rating"), d["cr_text"]])
	elif not str(d.get("cr", "")).is_empty():
		var cr := str(d["cr"])
		var extra := _cr_extra(d)
		lines.append("**%s:** %s%s" % [I18n.t("Challenge rating"), cr, (" (%s)" % ", ".join(extra)) if not extra.is_empty() else ""])
	elif d.has("level"):
		lines.append("**%s:** %d" % [I18n.t("Level##character"), Store.i(d["level"])])
	_fact(lines, I18n.t("Rarity"), d.get("rarity", ""))
	_fact(lines, I18n.t("Traits"), d.get("trait_list", ""))
	_fact(lines, I18n.t("Publication"), d.get("publication", ""))
	var traits: Variant = d.get("traits", [])
	if traits is Array and not (traits as Array).is_empty():
		lines.append("")
		lines.append("## " + I18n.t("Traits"))
		for t: Variant in traits:
			if t is Dictionary:
				_named(lines, t)
	var actions: Variant = d.get("actions", [])
	if actions is Array:
		for kh: Array in KIND_HEADINGS:
			var first := true
			for a: Variant in actions:
				if not (a is Dictionary) or str(a.get("kind", "action")) != kh[0]:
					continue
				if first:
					lines.append("")
					lines.append("## " + I18n.t(str(kh[1])))
					first = false
				_named(lines, a)
	var body := str(entry.get("body_md", ""))
	if not body.is_empty():
		lines.append("")
		lines.append("## " + I18n.t("Description"))
		lines.append("")
		lines.append(body)
	return "\n".join(lines)


## "***Name.*** text" paragraph; multi-paragraph descriptions keep their structure.
static func _named(lines: PackedStringArray, el: Dictionary) -> void:
	var name := str(el.get("name", "")).strip_edges()
	var desc := str(el.get("desc", "")).strip_edges()
	lines.append("")
	if name.is_empty():
		lines.append(desc)
	elif desc.is_empty():
		lines.append("**%s.**" % name.trim_suffix("."))
	else:
		lines.append("**%s.** %s" % [name.trim_suffix("."), desc])


## "XP 5,900" and "PB +3" parts behind a challenge rating.
static func _cr_extra(d: Dictionary) -> PackedStringArray:
	var extra := PackedStringArray()
	if Store.i(d.get("xp", 0)) > 0:
		extra.append(I18n.t("%s XP") % _thousands(Store.i(d["xp"])))
	if Store.i(d.get("pb", 0)) > 0:
		extra.append(I18n.t("PB %s") % Norm.signed(Store.i(d["pb"])))
	return extra


static func _thousands(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	var sep := I18n.t(",##thousands separator")
	while s.length() > 3:
		out = sep + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out

# ================================================================ pages with a fact list

static func _facts_page(entry: Dictionary, d: Dictionary, keys: Array) -> String:
	var lines := PackedStringArray()
	for k: String in keys:
		if d.has(k):
			_fact(lines, key_label(k), _keyed_value(k, d[k]))
	for k: Variant in d:
		if not keys.has(k) and k != "feature_count" and not (d[k] is Dictionary or d[k] is Array):
			_fact(lines, key_label(str(k)), _keyed_value(str(k), d[k]))
	var body := str(entry.get("body_md", ""))
	if not body.is_empty():
		if not lines.is_empty():
			lines.append("")
			lines.append("---")
			lines.append("")
		lines.append(body)
	return "\n".join(lines)


static func _item(entry: Dictionary, d: Dictionary) -> String:
	var lines := PackedStringArray()
	var head := PackedStringArray()
	if not str(d.get("category", "")).is_empty():
		head.append(Norm.item_category_label(str(d["category"])))
	if not str(d.get("rarity", "")).is_empty():
		head.append(Norm.rarity_label(str(d["rarity"])))
	if bool(d.get("attunement", false)):
		var det := _attunement_detail(str(d.get("attunement_detail", "")))
		head.append(I18n.t("requires attunement") if det.is_empty() else I18n.t("requires attunement (%s)") % det)
	if not head.is_empty():
		lines.append("*%s*" % ", ".join(head))
		lines.append("")
	for k: String in ["weapon_type", "damage", "properties", "mastery", "armor_category", "armor_class", "strength", "stealth", "cost", "weight"]:
		if d.has(k):
			_fact(lines, key_label(k), d[k])
	for k: Variant in d:
		if not (k in ["category", "rarity", "attunement", "attunement_detail", "weapon_type", "damage", "properties", "mastery", "armor_category", "armor_class", "strength", "stealth", "cost", "weight"]):
			_fact(lines, key_label(str(k)), d[k])
	var body := str(entry.get("body_md", ""))
	if not body.is_empty():
		if lines.size() > 2 or (lines.size() > 0 and head.is_empty()):
			lines.append("")
			lines.append("---")
			lines.append("")
		elif not lines.is_empty() and not lines[lines.size() - 1].is_empty():
			lines.append("")
		lines.append(body)
	return "\n".join(lines).strip_edges()


## "Requires Attunement by a Wizard" -> "by a Wizard" (the label already says "requires attunement").
static func _attunement_detail(det: String) -> String:
	var t := det.strip_edges()
	if t.to_lower().begins_with("requires attunement"):
		t = t.substr(19).strip_edges()
	return t


## Rule chapter page: chapter as a quiet head line, then the text.
static func _rule(entry: Dictionary, d: Dictionary) -> String:
	var lines := PackedStringArray()
	if not str(d.get("ruleset", "")).is_empty():
		lines.append("*%s*" % (I18n.t("Chapter: %s") % str(d["ruleset"])))
		lines.append("")
	for k: Variant in d:
		if not (str(k) in ["ruleset", "chapter", "effects", "en"]):
			_fact(lines, key_label(str(k)), d[k])
	var body := str(entry.get("body_md", ""))
	if not body.is_empty():
		lines.append(body)
	return "\n".join(lines).strip_edges()

# ================================================================ generic fallback

static func _generic(entry: Dictionary, d: Dictionary) -> String:
	var lines := PackedStringArray()
	var rows := PackedStringArray()
	for k: Variant in d:
		var t := value_text(d[k]).replace("\n", " ").replace("|", "/").strip_edges()
		if t.is_empty() or t.length() > 400:
			continue
		rows.append("| %s | %s |" % [key_label(str(k)), t])
	if not rows.is_empty():
		lines.append("| %s | %s |" % [I18n.t("Field"), I18n.t("Value")])
		lines.append("|---|---|")
		lines.append_array(rows)
		lines.append("")
	var body := str(entry.get("body_md", ""))
	if not body.is_empty():
		lines.append(body)
	return "\n".join(lines).strip_edges()

# ================================================================ BBCode (detail pane)

## BBCode page of an entry for a RichTextLabel (bbcode_enabled). Monsters get a real stat block
## (key value tiles, ability row, separators); every other type is the Markdown page converted with
## full-width rules and tidied tables.
## with_head = false leaves out the monster's value tiles and ability row (the view shows them as
## real controls built from monster_head()).
static func bbcode(entry: Dictionary, source: Dictionary = {}, with_head: bool = true) -> String:
	if entry.is_empty():
		return ""
	if str(entry.get("type", "")) == "monster":
		var d: Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
		return _monster_bb(entry, d, with_head)
	return md_to_bb(markdown(entry, source))


## Markdown -> BBCode with compendium polish: tables without a header row become fact lines,
## horizontal rules span the full width and "Table: X" captions are set off.
static func md_to_bb(md: String) -> String:
	var bb := Markdown.to_bbcode(_tidy_md(md))
	var rule_rx := RegEx.create_from_string("\\n*\\[color=#[0-9a-fA-F]{6}\\]─{8,}\\[/color\\]\\n*")
	return rule_rx.sub(bb, "\n" + _hr(AppTheme.BORDER) + "\n", true).strip_edges()


## Source data quirks: two-column tables with an EMPTY header row ("|||") are key/value lists, and
## "Table: Name" caption lines belong to the table below them.
static func _tidy_md(md: String) -> String:
	var lines := md.replace("\r\n", "\n").split("\n")
	var out := PackedStringArray()
	var i := 0
	while i < lines.size():
		var st := lines[i].strip_edges()
		if st.begins_with("|") and st.replace("|", "").strip_edges().is_empty() and i + 1 < lines.size() and lines[i + 1].strip_edges().begins_with("|-"):
			var cols := st.count("|") - 1
			i += 2
			while i < lines.size() and lines[i].strip_edges().begins_with("|"):
				var cells := lines[i].strip_edges().trim_prefix("|").trim_suffix("|").split("|")
				if cols == 2 and cells.size() >= 2:
					out.append("**%s:** %s" % [cells[0].strip_edges(), cells[1].strip_edges()])
				else:
					var parts := PackedStringArray()
					for c in cells:
						if not c.strip_edges().is_empty():
							parts.append(c.strip_edges())
					out.append(" · ".join(parts))
					out.append("")
				i += 1
			continue
		if st.begins_with("Table: ") and st.length() < 90:
			out.append("**%s**" % st.substr(7).strip_edges())
			i += 1
			# the caption sits directly on its table
			while i < lines.size() and lines[i].strip_edges().is_empty():
				i += 1
			continue
		out.append(lines[i])
		i += 1
	return "\n".join(out)


static func _hex(c: Color) -> String:
	return "#" + c.to_html(false)


static func _hr(c: Color, height: float = 1.0) -> String:
	return "[hr width=100%% height=%d color=%s]" % [maxi(1, int(round(height * UI.scale))), _hex(c)]


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


static func _bb_fact(lines: PackedStringArray, label: String, value: Variant) -> void:
	var t := value_text(value).replace("\n", " ").strip_edges()
	if not t.is_empty():
		lines.append("[color=%s][b]%s[/b][/color]  %s" % [_hex(AppTheme.ACCENT), label, _esc(t)])


## One value tile of the stat block head: big value over a small caption.
static func _tile(caption: String, value: String, detail: String = "") -> String:
	var k := UI.scale
	var s := "[cell bg=%s padding=%d,%d,%d,%d][center][font_size=%d][color=%s]%s[/color][/font_size]\n[font_size=%d][b]%s[/b][/font_size]" % [
		_hex(AppTheme.SURFACE3), int(8 * k), int(6 * k), int(8 * k), int(6 * k),
		int(11 * k), _hex(AppTheme.MUTED), caption.to_upper(), int(20 * k), _esc(value)]
	if not detail.is_empty():
		s += "\n[font_size=%d][color=%s]%s[/color][/font_size]" % [int(12 * k), _hex(AppTheme.MUTED), _esc(detail)]
	return s + "[/center][/cell]"


static func _section(lines: PackedStringArray, title: String) -> void:
	lines.append("")
	lines.append("[font_size=%d][color=%s][b]%s[/b][/color][/font_size]" % [int(17 * UI.scale), _hex(AppTheme.ACCENT), title])
	lines.append(_hr(AppTheme.ACCENT_DIM))


static func _named_bb(lines: PackedStringArray, el: Dictionary, first: bool, who: String = "") -> void:
	var name := str(el.get("name", "")).strip_edges().trim_suffix(".")
	var desc := Markdown.to_bbcode(str(el.get("desc", "")).strip_edges())
	if not first:
		lines.append("[font_size=%d] [/font_size]" % int(5 * UI.scale))
	if name.is_empty():
		lines.append(DiceText.linkify(desc, "", who))   # dice (wave 7): clickable rolls
	else:
		lines.append(DiceText.linkify(("[b][i]%s.[/i][/b] %s" % [_esc(name), desc]).strip_edges(), name, who))


## Head values of a monster stat block:
## {kind_line, tiles: [{key, caption, short, value, detail}], abilities: [{label, score, mod, save, proficient}], with_saves}.
## Tile keys: ac | hp | init | perception | cr | level; caption / short are translated.
## entry (optional): a packaged entry's own type line (data.kind_line, see tr_of) replaces the kind line.
static func monster_head(d: Dictionary, entry: Dictionary = {}) -> Dictionary:
	var head := Norm.size_type_label(str(d.get("size", "")), str(d.get("type", "")))
	var align := str(d.get("alignment", ""))
	if not align.is_empty():
		head += (", " if not head.is_empty() else "") + align
	if not str(tr_of(entry).get("subtitle", "")).is_empty():
		head = str(tr_of(entry)["subtitle"])
	var tiles: Array[Dictionary] = []
	tiles.append(_tile_info("ac", "%d" % Store.i(d.get("ac", 10)), str(d.get("ac_detail", ""))))
	tiles.append(_tile_info("hp", "%d" % Store.i(d.get("hp", 0)), str(d.get("hit_dice", ""))))
	if d.has("init_bonus"):
		tiles.append(_tile_info("init", Norm.signed(Store.i(d["init_bonus"]))))
	elif d.has("perception"):
		tiles.append(_tile_info("perception", Norm.signed(Store.i(d["perception"]))))
	if not str(d.get("cr", "")).is_empty():
		tiles.append(_tile_info("cr", I18n.t("CR %s") % str(d["cr"]), " · ".join(_cr_extra(d))))
	elif d.has("level"):
		tiles.append(_tile_info("level", "%d" % Store.i(d["level"])))
	var abilities: Array[Dictionary] = []
	var ab: Variant = d.get("abilities", {})
	if ab is Dictionary and not (ab as Dictionary).is_empty():
		var saves: Dictionary = d.get("saves", {}) if d.get("saves") is Dictionary else {}
		for a: String in Norm.ABILITIES:
			var score := Store.i(ab.get(a, 10), 10)
			var mod := Norm.ability_mod(score)
			var sv := Store.i(saves.get(a, mod), mod)
			abilities.append({"label": Norm.ability_label(a), "score": score, "mod": mod, "save": sv, "proficient": sv != mod})
	return {"kind_line": head, "tiles": tiles, "abilities": abilities, "with_saves": str(d.get("saves_text", "")).is_empty()}


static func _tile_info(key: String, value: String, detail: String = "") -> Dictionary:
	var labels: Array = TILE_LABELS[key]
	return {"key": key, "caption": I18n.t(str(labels[0])), "short": I18n.t(str(labels[1])), "value": value, "detail": detail}


static func _monster_bb(entry: Dictionary, d: Dictionary, with_head: bool = true) -> String:
	var k := UI.scale
	var lines := PackedStringArray()
	var mh := monster_head(d, entry)
	var who := str(entry.get("name", ""))   # dice (wave 7): roll labels
	if with_head:
		if not str(mh["kind_line"]).is_empty():
			lines.append("[i][color=%s]%s[/color][/i]" % [_hex(AppTheme.MUTED), _esc(str(mh["kind_line"]))])
			lines.append("[font_size=%d] [/font_size]" % int(4 * k))
		var tiles := PackedStringArray()
		for t: Dictionary in mh["tiles"]:
			var tile := _tile(str(t["caption"]), str(t["value"]), str(t["detail"]))
			if t["key"] == "init":   # dice (wave 7): roll initiative
				tile = DiceText.link_cell(tile, {"k": "init", "b": Store.i(d.get("init_bonus", 0)), "w": who})
			tiles.append(tile)
		lines.append("[table=%d]%s[/table]" % [tiles.size(), "".join(tiles)])
		var cells := PackedStringArray()
		for a: Dictionary in mh["abilities"]:
			var cell := "[cell bg=%s padding=%d,%d,%d,%d][center][font_size=%d][color=%s][b]%s[/b][/color][/font_size]\n[font_size=%d]%d[/font_size] [color=%s](%s)[/color]" % [
				_hex(AppTheme.SURFACE), int(4 * k), int(5 * k), int(4 * k), int(5 * k),
				int(12 * k), _hex(AppTheme.ACCENT), a["label"], int(16 * k), int(a["score"]), _hex(AppTheme.MUTED), Norm.signed(int(a["mod"]))]
			if bool(mh["with_saves"]):
				var sv_text := I18n.t("Save %s##throw") % Norm.signed(int(a["save"]))
				cell += "\n[font_size=%d]%s[/font_size]" % [int(12 * k),
					("[b]%s[/b]" % sv_text) if bool(a["proficient"]) else "[color=%s]%s[/color]" % [_hex(AppTheme.MUTED), sv_text]]
			# dice (wave 7): the ability tile rolls an ability check
			cells.append(DiceText.link_cell(cell + "[/center][/cell]", {"k": "check", "b": int(a["mod"]), "ab": Norm.ABILITIES[cells.size()], "w": who}))
		if not cells.is_empty():
			lines.append("[table=6]%s[/table]" % "".join(cells))
		lines.append("[font_size=%d] [/font_size]" % int(4 * k))
	# ---- fact lines
	var speed: Variant = d.get("speed", {})
	if not str(d.get("speed_text", "")).is_empty():   # packaged entries: localized text
		_bb_fact(lines, I18n.t("Speed##creature"), d["speed_text"])
	elif speed is Dictionary:
		_bb_fact(lines, I18n.t("Speed##creature"), Norm.speed_text(speed, true))
	else:
		_bb_fact(lines, I18n.t("Speed##creature"), speed)
	var nf := lines.size()
	_bb_fact(lines, I18n.t("Saving throws"), d.get("saves_text", ""))
	if lines.size() > nf:   # dice (wave 7): "Dex +4" rolls the save
		lines[nf] = DiceText.link_bonuses(lines[nf], "save", who)
	var skills: Variant = d.get("skills", {})
	if not str(d.get("skills_text", "")).is_empty() or (skills is Dictionary and not (skills as Dictionary).is_empty()):
		nf = lines.size()
		_bb_fact(lines, I18n.t("Skills"), d["skills_text"] if not str(d.get("skills_text", "")).is_empty() else Norm.bonus_list(skills))
		if lines.size() > nf:
			lines[nf] = DiceText.link_bonuses(lines[nf], "check", who)
	if d.has("perception") and d.has("init_bonus"):
		_bb_fact(lines, I18n.t("Perception"), Norm.signed(Store.i(d["perception"])))
	_bb_fact(lines, I18n.t("Vulnerabilities"), Norm.cap(str(d.get("vulnerabilities", ""))))
	_bb_fact(lines, I18n.t("Resistances"), Norm.cap(str(d.get("resistances", ""))))
	_bb_fact(lines, I18n.t("Immunities"), Norm.cap(str(d.get("immunities", ""))))
	_bb_fact(lines, I18n.t("Condition immunities"), Norm.cap(str(d.get("condition_immunities", ""))))
	_bb_fact(lines, I18n.t("Gear"), d.get("gear", ""))
	var senses: Variant = d.get("senses", {})
	if not str(d.get("senses_text", "")).is_empty():
		_bb_fact(lines, I18n.t("Senses"), d["senses_text"])
	elif senses is Dictionary:
		_bb_fact(lines, I18n.t("Senses"), Norm.senses_text(senses, true))
	var langs := str(d.get("languages", ""))
	_bb_fact(lines, I18n.t("Languages"), langs if not langs.is_empty() else "—")
	_bb_fact(lines, I18n.t("Rarity"), d.get("rarity", ""))
	_bb_fact(lines, I18n.t("Traits"), d.get("trait_list", ""))
	_bb_fact(lines, I18n.t("Publication"), d.get("publication", ""))
	# ---- traits and actions
	var traits: Variant = d.get("traits", [])
	if traits is Array and not (traits as Array).is_empty():
		_section(lines, I18n.t("Traits"))
		var first := true
		for t: Variant in traits:
			if t is Dictionary:
				_named_bb(lines, t, first, who)
				first = false
	var actions: Variant = d.get("actions", [])
	if actions is Array:
		for kh: Array in KIND_HEADINGS:
			var first := true
			for a: Variant in actions:
				if not (a is Dictionary) or str(a.get("kind", "action")) != kh[0]:
					continue
				if first:
					_section(lines, I18n.t(str(kh[1])))
				_named_bb(lines, a, first, who)
				first = false
	var body := str(entry.get("body_md", ""))
	if not body.is_empty():
		_section(lines, I18n.t("Description"))
		lines.append(md_to_bb(body))
	return "\n".join(lines)
