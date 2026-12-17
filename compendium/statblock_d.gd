class_name StatBlockD
extends PanelContainer
## Monster stat block, layout "D" (compendium detail pane and bestiary): a header (type icon, name, type line,
## CR / XP / PB chips), four value tiles (Armor Class, Hit Points + hit dice, Initiative + fixed value, Speed + other
## speeds), then on the LEFT a column of the six abilities (score, MOD, save) with skills and languages, on the RIGHT
## the defences / senses grid, the traits, actions, bonus actions, reactions and legendary actions (recharge chips
## with a ready / used state and a d6 roll), the description and the source footer (licence + attribution).
## Below NARROW_PX the ability column moves above the details as a 3 × 2 grid.
##
## Build: StatBlockD.create(entry, source, opts) or new() + build(). entry = a normalized monster entry
## (Compendium.get_entry), source = Compendium.get_source(entry.source). Entries of a translated / localized source may
## carry data.kind_line (type line) and data.facts ([[label, value], …], e.g. ["RK", "17"], ["Sinne", "Dunkelsicht 36 m;
## Passive Wahrnehmung 20"]): the facts then replace the texts built from the data (the numbers stay the data's).
## opts:
##   convert: Callable(text) -> text   distances of rules texts into the campaign unit (CompUnits.convert_distances)
##   linkify: Callable(bb) -> bb        term linking, applied to every rules text after the dice links
##   dice: "tray" (default) rolls through DiceTray | "signal" only emits roll_requested + dice_requested
##   roller: Callable(min: int, label: String, who: String) -> int   the d6 of a recharge (default: DiceTray)
##   recharge: {action name: bool ready}  initial recharge states (default: all ready)
##   show_name: false hides the name in the header (the host shows it)
## text_labels() lists the RichTextLabels with rules text (term linking can hook into them). Rules texts are user
## data: the whole block has auto translation off; its own labels are translated through I18n.t.
## The Markdown / BBCode renderer (compendium_render.gd) stays for the clipboard copy and other text places.

## A roll of a stat-block value (dice "signal" mode, and always for G cards): a formula and a readable label.
signal roll_requested(expr: String, label: String)
## The same roll as a DiceText payload (attack with its damage, save with DC …), for DiceTray.roll_payload.
signal dice_requested(payload: Dictionary)
## A link in a rules text that is neither a dice link nor a web address (e.g. a term link).
signal link_clicked(meta: Variant)
## A recharge chip changed (click or d6 roll).
signal recharge_changed(action: String, now_ready: bool)

const Render := preload("res://compendium/compendium_render.gd")
const Norm := preload("res://compendium/compendium_normalize.gd")

## Below this width (scaled) the ability column becomes a grid above the details.
const NARROW_PX := 700.0
## Below this width (scaled) the four value tiles go into two rows.
const TILES_WIDE_PX := 780.0
## Below this width (scaled) the defence / senses grid has one column.
const DETAILS_WIDE_PX := 520.0
## Narrow layout: from this width the abilities are a 3 × 2 grid, below it 2 × 3.
const ABILITIES_3_PX := 500.0
## creature type -> icon
const TYPE_ICONS := {
	"aberration": "eye", "beast": "footprints", "celestial": "sun", "construct": "wrench", "dragon": "flame",
	"elemental": "wind", "fey": "sparkles", "fiend": "skull", "giant": "mountain", "humanoid": "user",
	"monstrosity": "bug", "ooze": "droplets", "plant": "trees", "undead": "ghost", "swarm": "users-round",
}
## Fact labels of localized entries (lower case, English and German) -> slot. Unknown labels stay extra details.
const FACT_SLOTS := {
	"ac": "ac", "armor class": "ac", "rk": "ac",
	"rüstungsklasse": "ac",   # i18n-ok
	"hp": "hp", "hit points": "hp", "tp": "hp", "trefferpunkte": "hp",
	"initiative": "init", "init": "init",
	"speed": "speed", "bewegungsrate": "speed", "bewegung": "speed",
	"senses": "senses", "sinne": "senses",
	"languages": "languages", "sprachen": "languages",
	"skills": "skills", "fertigkeiten": "skills",
	"cr": "cr", "challenge": "cr", "challenge rating": "cr", "hg": "cr", "herausforderungsgrad": "cr",
	"saving throws": "saves", "saves": "saves",
	"rettungswürfe": "saves",   # i18n-ok
	"immunities": "immunities",
	"immunitäten": "immunities",   # i18n-ok
	"damage immunities": "immunities",
	"resistances": "resistances", "damage resistances": "resistances", "resistenzen": "resistances",
	"vulnerabilities": "vulnerabilities", "damage vulnerabilities": "vulnerabilities",
	"anfälligkeiten": "vulnerabilities",   # i18n-ok
	"condition immunities": "condition_immunities",
	"zustandsimmunitäten": "condition_immunities",   # i18n-ok
	"gear": "gear",
	"ausrüstung": "gear",   # i18n-ok
	"habitat": "habitat", "lebensraum": "habitat",
}
## Detail slots in display order: [slot, English catalog key of the label]
const DETAIL_SLOTS := [
	["saves", "Saving throws"], ["vulnerabilities", "Vulnerabilities"], ["resistances", "Resistances"],
	["immunities", "Immunities"], ["condition_immunities", "Condition immunities"], ["senses", "Senses"], ["gear", "Gear"],
]

static var _rx_cache: Dictionary = {}

var _entry: Dictionary = {}
var _source: Dictionary = {}
var _opts: Dictionary = {}
var _model: Dictionary = {}
var _texts: Array[RichTextLabel] = []
var _recharge: Dictionary = {}       # action name -> {min, text, ready, chip: Button, roll: Button}
var _narrow := false
var _tiles_cols := 4
# layout nodes switched by width
var _tiles: GridContainer
var _body: BoxContainer
var _left: PanelContainer
var _ab_head: Control
var _ab_grid: GridContainer
var _ab_caps: Array[Control] = []
var _details: GridContainer
var _chips: HFlowContainer
var _chips_wide: Container
var _chips_narrow: Container


## A stat block built from an entry (see the header for opts).
static func create(entry: Dictionary, source: Dictionary = {}, opts: Dictionary = {}) -> StatBlockD:
	var sb := StatBlockD.new()
	sb.build(entry, source, opts)
	return sb


func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resized.connect(_apply_width)


## (Re)build the block for an entry.
func build(entry: Dictionary, source: Dictionary = {}, opts: Dictionary = {}) -> void:
	_entry = entry
	_source = source
	_opts = opts
	_model = model(entry, source, opts)
	_texts.clear()
	_recharge.clear()
	_ab_caps.clear()
	for c in get_children():
		remove_child(c)
		c.queue_free()
	add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 16, AppTheme.BORDER, 1, 0, 0))
	var root := UI.vbox([], 0)
	add_child(root)
	root.add_child(_build_header())
	root.add_child(_build_tiles())
	_body = BoxContainer.new()
	_body.add_theme_constant_override("separation", 0)
	_left = _build_abilities()
	if _left != null:
		_body.add_child(_left)
	_body.add_child(_build_main())
	var body_panel := PanelContainer.new()
	var top := StyleBoxFlat.new()
	top.bg_color = Color.TRANSPARENT
	top.border_color = AppTheme.BORDER
	top.border_width_top = maxi(1, UI.s(1))
	body_panel.add_theme_stylebox_override("panel", top)
	body_panel.add_child(_body)
	root.add_child(body_panel)
	_narrow = false
	_apply_layout(size.x if size.x > 0.0 else float(UI.s(1100)))


## The RichTextLabels with rules text (details, skills, languages, traits, actions, description) — for term linking.
func text_labels() -> Array[RichTextLabel]:
	return _texts.duplicate()


## The model the block was built from (see model()).
func get_model() -> Dictionary:
	return _model


## True while the narrow layout (abilities above the details) is in use.
func is_narrow() -> bool:
	return _narrow


## {action name: ready} of every action with a recharge.
func recharge_state() -> Dictionary:
	var out := {}
	for k: String in _recharge:
		out[k] = bool(_recharge[k]["ready"])
	return out


## Set an action's recharge state (no-op for unknown names).
func set_recharge_ready(action: String, on: bool) -> void:
	if not _recharge.has(action):
		return
	var was := bool(_recharge[action]["ready"])
	_recharge[action]["ready"] = on
	_refresh_recharge(_recharge[action])
	if was != on:
		recharge_changed.emit(action, on)


## Roll the d6 of an action's recharge: at least the minimum makes it ready again. -> the die (0 = unknown action)
func roll_recharge(action: String) -> int:
	if not _recharge.has(action):
		return 0
	var r: Dictionary = _recharge[action]
	var die := roll_d6(_opts, int(r["min"]), action, str(_model.get("who", "")))
	set_recharge_ready(action, die >= int(r["min"]))
	return die

# ================================================================ model (shared with StatBlockG)

## Display model of a monster entry:
## {name, who, kind_line, icon, chips: [String], cr_chip, ac {value, detail}, hp {value, dice, formula},
##  init {value, bonus, fixed} ({} when unknown), perception, speed {main, other}, abilities [{key, label, score, mod, save,
##  proficient}], with_saves, skills, languages, details [[label, value]], sections [{kind, title, intro, items [{name,
##  desc, recharge {min, text}}]}], description, habitat, source_line, attribution, url}.
## Texts are raw (Markdown); distances are converted at display (text_bb).
static func model(entry: Dictionary, source: Dictionary = {}, _opts_unused: Dictionary = {}) -> Dictionary:
	var d: Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
	var facts := facts_of(d)
	var localized := not facts.is_empty()
	var slot := {}       # slot -> [label, value]
	var extra: Array = []
	for f: Array in facts:
		var key := str(FACT_SLOTS.get(str(f[0]).strip_edges().trim_suffix(":").to_lower(), ""))
		if key.is_empty():
			extra.append(f)
		elif not slot.has(key):
			slot[key] = f
	# packaged entries: localized one-line texts of the data (when the facts do not have them)
	for pair: Array in [["speed", "speed_text", "Speed##creature"], ["senses", "senses_text", "Senses"], ["skills", "skills_text", "Skills"],
			["cr", "cr_text", "CR"]]:
		if not slot.has(pair[0]) and not str(d.get(pair[1], "")).strip_edges().is_empty():
			slot[pair[0]] = [I18n.t(str(pair[2])), str(d[pair[1]])]
	var mh := Render.monster_head(d, entry)
	var m := {}
	m["name"] = str(entry.get("name", ""))
	m["who"] = m["name"]
	m["kind_line"] = str(d["kind_line"]) if not str(d.get("kind_line", "")).is_empty() else str(mh["kind_line"])
	m["icon"] = str(TYPE_ICONS.get(str(d.get("type", "")).strip_edges().to_lower(), "skull"))
	# ---- chips: challenge (+ XP, PB) or level
	var chips := PackedStringArray()
	if slot.has("cr"):
		var p := _paren(str(slot["cr"][1]))
		chips.append("%s %s" % [str(slot["cr"][0]).trim_suffix(":"), p[0]])
		for part in str(p[1]).split(";"):
			if not part.strip_edges().is_empty():
				chips.append(part.strip_edges())
	elif not str(d.get("cr", "")).is_empty():
		chips.append(I18n.t("CR %s") % str(d["cr"]))
		chips.append_array(Render._cr_extra(d))
	elif d.has("level"):
		chips.append(I18n.t("Level %d") % Store.i(d["level"]))
	m["chips"] = chips
	# ---- value tiles
	var ac := {"value": "%d" % Store.i(d.get("ac", 10)), "detail": str(d.get("ac_detail", ""))}
	if slot.has("ac"):
		var pa := _paren(str(slot["ac"][1]))
		if not str(pa[0]).is_empty():
			ac["value"] = pa[0]
		ac["detail"] = pa[1]
	m["ac"] = ac
	var formula := str(d.get("hit_dice", "")).replace(" ", "")
	var hp := {"value": "%d" % Store.i(d.get("hp", 0)), "dice": dice_label(formula), "formula": DiceText.clean_formula(formula)}
	if slot.has("hp"):
		var ph := _paren(str(slot["hp"][1]))
		if not str(ph[0]).is_empty():
			hp["value"] = ph[0]
		if not str(ph[1]).is_empty():
			hp["dice"] = ph[1]
			hp["formula"] = DiceText.clean_formula(str(ph[1]))
	m["hp"] = hp
	var init := {}
	if d.has("init_bonus"):
		var b := Store.i(d["init_bonus"])
		init = {"value": Norm.signed(b), "bonus": b, "fixed": "%d" % (10 + b)}
		if slot.has("init"):
			var pi := _paren(str(slot["init"][1]))
			if not str(pi[1]).is_empty():
				init["fixed"] = pi[1]
	m["init"] = init
	m["perception"] = Norm.signed(Store.i(d["perception"])) if d.has("perception") else ""
	var speed_text := ""
	if slot.has("speed"):
		speed_text = str(slot["speed"][1])
	elif d.get("speed") is Dictionary:
		speed_text = Norm.speed_text(d["speed"], true)
	else:
		speed_text = str(d.get("speed", ""))
	var cut := speed_text.find(", ")
	m["speed"] = {"main": speed_text if cut < 0 else speed_text.substr(0, cut), "other": "" if cut < 0 else speed_text.substr(cut + 2)}
	# ---- abilities
	var abilities: Array = []
	var i := 0
	for a: Dictionary in mh["abilities"]:
		var row := a.duplicate()
		row["key"] = Norm.ABILITIES[i]
		abilities.append(row)
		i += 1
	m["abilities"] = abilities
	m["with_saves"] = bool(mh["with_saves"])
	# ---- skills, languages, details
	var skills: Variant = d.get("skills", {})
	if slot.has("skills"):
		m["skills"] = str(slot["skills"][1])
	elif not localized and skills is Dictionary and not (skills as Dictionary).is_empty():
		m["skills"] = Norm.bonus_list(skills)
	else:
		m["skills"] = ""
	if slot.has("languages"):
		m["languages"] = str(slot["languages"][1])
	else:
		m["languages"] = "" if localized else str(d.get("languages", ""))
	if str(m["languages"]).strip_edges().is_empty():
		m["languages"] = "—"
	var details: Array = []
	for ds: Array in DETAIL_SLOTS:
		var key2 := str(ds[0])
		if slot.has(key2):
			details.append([str(slot[key2][0]).trim_suffix(":"), str(slot[key2][1]), key2])
		elif not localized:
			var v := ""
			match key2:
				"saves":
					v = str(d.get("saves_text", ""))
				"senses":
					v = Norm.senses_text(d["senses"], true) if d.get("senses") is Dictionary else str(d.get("senses", ""))
				"gear":
					v = Render.value_text(d.get("gear", ""))
				_:
					v = Norm.cap(str(d.get(key2, "")))
			if not v.strip_edges().is_empty():
				details.append([I18n.t(str(ds[1])), v, key2])
	if not localized:
		for k: String in ["rarity", "trait_list", "publication"]:
			var t := Render.value_text(d.get(k, ""))
			if not t.is_empty():
				details.append([Render.key_label(k), t])
	for f: Array in extra:
		if not str(f[1]).strip_edges().is_empty():
			details.append([str(f[0]).trim_suffix(":"), str(f[1])])
	m["details"] = details
	# ---- traits and actions
	var body := str(entry.get("body_md", ""))
	var legendary_intro := str(d.get("legendary_intro", ""))
	var lm := _re("leg_intro", "(?im)^\\s*\\*\\*(?:legendäre aktionen|legendary actions)\\.?\\*\\*\\.?\\s*([^\\n]*)").search(body)   # i18n-ok
	if lm != null:
		if legendary_intro.is_empty():
			legendary_intro = lm.get_string(1).strip_edges()
		body = (body.substr(0, lm.get_start()) + body.substr(lm.get_end())).strip_edges()
	var sections: Array = []
	var traits: Array = []
	if d.get("traits") is Array:
		for t: Variant in d["traits"]:
			if t is Dictionary:
				traits.append(_item(t))
	if not traits.is_empty():
		sections.append({"kind": "trait", "title": I18n.t("Traits"), "intro": "", "items": traits})
	var actions: Array = d.get("actions", []) if d.get("actions") is Array else []
	for kh: Array in Render.KIND_HEADINGS:
		var items: Array = []
		for a: Variant in actions:
			if a is Dictionary and str((a as Dictionary).get("kind", "action")) == str(kh[0]):
				items.append(_item(a))
		if not items.is_empty():
			sections.append({"kind": str(kh[0]), "title": I18n.t(str(kh[1])), "intro": legendary_intro if kh[0] == "legendary" else "", "items": items})
	m["sections"] = sections
	m["description"] = body
	# ---- habitat, source
	var hab := ""
	if slot.has("habitat"):
		hab = str(slot["habitat"][1])
	else:
		for k: String in ["habitat", "habitats", "environments", "environment"]:
			if d.has(k):
				hab = Render.value_text(d[k])
				break
	m["habitat"] = hab
	# a packaged source's attribution goes with its entries (entry.attr, Compendium.get_entry)
	var at: Dictionary = entry["attr"] if entry.get("attr") is Dictionary else {}
	var lic := str(at.get("license", source.get("license", entry.get("license", ""))))
	var sname := str(at.get("name", source.get("name", "")))
	m["source_line"] = (I18n.t("Source: %s (%s)") % [sname, lic]) if not sname.is_empty() and not lic.is_empty() \
		else (I18n.t("License: %s") % lic if not lic.is_empty() else sname)
	m["license"] = lic
	m["source_name"] = sname
	m["attribution"] = str(at.get("attribution", source.get("attribution", ""))).strip_edges().replace("\n", " ")
	m["url"] = str(entry.get("url", ""))
	return m


## A monster entry for the stat blocks made from a Model.creature() document (custom enemies, library creatures): the
## free-text fields become the one-line texts (speed, senses, skills, saves), the notes the description.
static func from_creature(doc: Dictionary) -> Dictionary:
	var ab: Dictionary = doc["abilities"] if doc.get("abilities") is Dictionary else {}
	var abilities := {}
	for a: String in Norm.ABILITIES:
		abilities[a] = Store.i(ab.get(a, 10), 10)
	var d := {"size": str(doc.get("size", "")), "type": str(doc.get("type", "")), "alignment": str(doc.get("alignment", "")),
		"ac": Store.i(doc.get("ac", 10), 10), "hp": Store.i(doc.get("hp", 0)), "hit_dice": str(doc.get("hit_dice", "")),
		"init_bonus": Store.i(doc.get("init_bonus", 0)), "abilities": abilities, "speed": str(doc.get("speed", "")),
		"senses": str(doc.get("senses", "")), "languages": str(doc.get("languages", "")), "cr": str(doc.get("cr", "")),
		"xp": Store.i(doc.get("xp", 0)), "traits": doc.get("traits", []) if doc.get("traits") is Array else [],
		"actions": doc.get("actions", []) if doc.get("actions") is Array else [],
		"legendary_intro": str(doc.get("legendary_intro", ""))}
	for k: String in ["resistances", "immunities", "vulnerabilities", "condition_immunities"]:
		d[k] = str(doc.get(k, ""))
	if not str(doc.get("saves", "")).strip_edges().is_empty():
		d["saves_text"] = str(doc["saves"])
	if not str(doc.get("skills", "")).strip_edges().is_empty():
		d["skills_text"] = str(doc["skills"])
	return {"id": "", "type": "monster", "name": str(doc.get("name", "")), "data": d, "body_md": str(doc.get("notes", "")),
		"license": "", "url": ""}


## Give an entry made by from_creature() the attribution of its package (Compendium.creature_attr; {} = none): the
## footer shows it, and the description loses the attribution paragraph that to_creature() wrote into the notes.
static func set_attr(entry: Dictionary, attr: Dictionary) -> void:
	if attr.is_empty():
		return
	entry["attr"] = attr
	entry["license"] = str(attr.get("license", ""))
	if str(entry.get("url", "")).is_empty():
		entry["url"] = str(attr.get("url", ""))
	var at := str(attr.get("attribution", "")).strip_edges().replace("\n", " ").replace("*", "")
	var keep := PackedStringArray()
	for para in str(entry.get("body_md", "")).split("\n\n"):
		if not at.is_empty() and para.strip_edges().replace("*", "") == at:
			continue
		keep.append(para)
	entry["body_md"] = "\n\n".join(keep).strip_edges()


## data.facts of a localized entry as [[label, value], …] (pairs or {label, value} dictionaries; [] when none).
static func facts_of(d: Dictionary) -> Array:
	var out: Array = []
	var fv: Variant = d.get("facts", [])
	if fv is Dictionary:
		for k: Variant in fv:
			out.append([str(k), str((fv as Dictionary)[k])])
	elif fv is Array:
		for f: Variant in fv:
			if f is Array and (f as Array).size() >= 2:
				out.append([str(f[0]), str(f[1])])
			elif f is Dictionary and (f as Dictionary).has("label"):
				out.append([str(f["label"]), str(f.get("value", ""))])
	return out


## An action / trait: {name (without the recharge part), desc, recharge: {min, text} or {}}.
static func _item(el: Dictionary) -> Dictionary:
	var nm := str(el.get("name", "")).strip_edges()
	var rc := {}
	var m := _re("recharge", "(?i)\\s*\\((?:recharge|aufladung)\\s*(\\d)(?:\\s*[–\\-−]\\s*(\\d))?\\)").search(nm)   # i18n-ok
	if m != null:
		var lo := int(m.get_string(1))
		rc = {"min": lo, "text": ("%d–%s" % [lo, m.get_string(2)]) if not m.get_string(2).is_empty() and m.get_string(2) != m.get_string(1) else "%d" % lo}
		nm = (nm.substr(0, m.get_start()) + nm.substr(m.get_end())).strip_edges()
	return {"name": nm.trim_suffix("."), "desc": str(el.get("desc", "")).strip_edges(), "recharge": rc}


## "150 (20W10+40)" -> ["150", "20W10+40"]; without brackets [text, ""].
static func _paren(s: String) -> Array:
	var m := _re("paren", "^(.*?)\\s*\\((.*)\\)\\s*$").search(s.strip_edges())
	return [m.get_string(1).strip_edges(), m.get_string(2).strip_edges()] if m != null else [s.strip_edges(), ""]


static func _re(key: String, pattern: String) -> RegEx:
	if not _rx_cache.has(key):
		_rx_cache[key] = RegEx.create_from_string(pattern)
	return _rx_cache[key]


## Dice in the notation of the active language: "5d6+5" -> "5W6+5" (German).
static func dice_label(f: String) -> String:
	var out := ""
	var at := 0
	for m in _re("dice", "(\\d*)[dDwW](\\d+)").search_all(f):
		out += f.substr(at, m.get_start() - at) + m.get_string(1) + I18n.t("d%d") % int(m.get_string(2))
		at = m.get_end()
	return out + f.substr(at)


## BBCode of a rules text: distances converted (opts.convert), Markdown, dice links, term links (opts.linkify).
## md = false escapes the text instead of reading it as Markdown (one-line values).
## damage: a resistances / immunities / vulnerabilities line – linked with opts.linkify_damage when given (bare damage
## types link as damage types).
static func text_bb(text: String, opts: Dictionary, action: String = "", who: String = "", md: bool = true, damage: bool = false) -> String:
	var t := text
	var conv: Variant = opts.get("convert")
	if conv is Callable and (conv as Callable).is_valid():
		t = str((conv as Callable).call(t))
	var bb := Markdown.to_bbcode(t).strip_edges() if md else t.replace("[", "[lb]")
	bb = DiceText.linkify(bb, action, who)
	var lf: Variant = opts.get("linkify_damage") if damage and opts.get("linkify_damage") is Callable else opts.get("linkify")
	if lf is Callable and (lf as Callable).is_valid():
		bb = str((lf as Callable).call(bb))
	return bb


## Skills line "Stealth +6, Perception +4": every bonus a check roll link, then the term links.
static func skills_bb(text: String, opts: Dictionary, who: String) -> String:
	var head := "[color=#%s][/color]" % AppTheme.MUTED.to_html(false)
	var bb := DiceText.link_bonuses(head + converted(text, opts).replace("[", "[lb]"), "check", who).substr(head.length())
	var lf: Variant = opts.get("linkify")
	if lf is Callable and (lf as Callable).is_valid():
		bb = str((lf as Callable).call(bb))
	return bb


## Initial recharge state of an action (opts.recharge, default ready).
static func initial_ready(opts: Dictionary, action: String) -> bool:
	var rc: Variant = opts.get("recharge")
	return bool((rc as Dictionary).get(action, true)) if rc is Dictionary else true


## True for a details row [label, value, key] that lists damage types (resistances, immunities, vulnerabilities).
static func is_damage_row(pair: Array) -> bool:
	return pair.size() > 2 and str(pair[2]) in ["resistances", "immunities", "vulnerabilities"]


## A plain value through opts.convert (no Markdown, no links): tiles and chips.
static func converted(text: String, opts: Dictionary) -> String:
	var conv: Variant = opts.get("convert")
	return str((conv as Callable).call(text)) if conv is Callable and (conv as Callable).is_valid() else text


## The d6 of a recharge: opts.roller, else a recorded DiceTray roll.
static func roll_d6(opts: Dictionary, min_v: int, label: String, who: String) -> int:
	var r: Variant = opts.get("roller")
	if r is Callable and (r as Callable).is_valid():
		return int((r as Callable).call(min_v, label, who))
	var res := DiceTray.roll_payload({"k": "recharge", "min": min_v, "l": label, "w": who})
	return int(res.get("total", 0)) if bool(res.get("ok", false)) else randi_range(1, 6)


## The formula of a DiceText payload ("1d20+5", "2d6+3"; damage type annotations removed).
static func payload_expr(p: Dictionary) -> String:
	match str(p.get("k", "")):
		"attack", "check", "init":
			var b := int(p.get("b", 0))
			return "1d20%+d" % b if b != 0 else "1d20"
		"damage":
			return strip_types(str(p.get("f", "")))
		"recharge":
			return "1d6"
	return "1d20"


static func strip_types(f: String) -> String:
	return _re("types", "\\[[^\\]]*\\]").sub(f, "", true)


## Roll a payload: dice "signal" mode emits the signals, else DiceTray (save links ask who saves).
static func dispatch_roll(block: Control, opts: Dictionary, p: Dictionary, default_mode: String) -> void:
	if str(opts.get("dice", default_mode)) == "signal":
		block.emit_signal("dice_requested", p)
		block.emit_signal("roll_requested", payload_expr(p), DiceText.describe(p))
		return
	DiceTray.handle_meta(DiceText.meta_for(p))


## Make a control a roll button for a payload (pointer cursor, tooltip, left click).
static func clickable(block: Control, opts: Dictionary, c: Control, p: Dictionary, tip: String, default_mode: String) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for ch in c.find_children("*", "Control", true, false):
		(ch as Control).mouse_filter = Control.MOUSE_FILTER_PASS if (ch as Control).mouse_filter == Control.MOUSE_FILTER_STOP else (ch as Control).mouse_filter
		(ch as Control).mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	c.tooltip_text = (tip + "\n" if not tip.is_empty() else "") + I18n.t("Click to roll · ⇧ advantage · ⌥ disadvantage")
	c.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			dispatch_roll(block, opts, p, default_mode)
			c.accept_event())


## A RichTextLabel for rules text (BBCode, wraps, grows with its content).
static func rich(bb: String, font_px: float = 15.0, color: Color = Color(0, 0, 0, 0)) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.selection_enabled = true
	r.focus_mode = Control.FOCUS_CLICK
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	for key: String in ["normal_font_size", "bold_font_size", "italics_font_size", "bold_italics_font_size", "mono_font_size"]:
		r.add_theme_font_size_override(key, UI.s(font_px))
	if color.a > 0.0:
		r.add_theme_color_override("default_color", color)
	r.text = bb
	return r


## Label with a fixed size / colour (no auto translation: values and captions come translated).
static func lbl(text: String, px: float, color: Color, bold: bool = false, variation: String = "") -> Label:
	var l := UI.label(text, "Number" if bold and variation.is_empty() else variation)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_font_size_override("font_size", UI.s(px))
	l.add_theme_color_override("font_color", color)
	return l


## Small rounded chip.
static func chip(text: String, fg: Color, bg: Color, bold: bool = false, px: float = 13.0) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.pill(bg, 999, Color.TRANSPARENT, 0, 10, 3))
	p.add_child(lbl(text, px, fg, bold))
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return p


## Recharge chip text: "Recharge 5–6 · ready" / "… · used" (compact = the short form of the G cards).
static func recharge_text(text: String, on: bool, compact: bool) -> String:
	if compact:
		return (I18n.t("Rch. %s · ready") if on else I18n.t("Rch. %s · used")) % text
	return (I18n.t("Recharge %s · ready") if on else I18n.t("Recharge %s · used")) % text


## Style a recharge chip button for its state.
static func style_recharge(chip_btn: Button, roll_btn: Button, text: String, on: bool, compact: bool) -> void:
	chip_btn.text = recharge_text(text, on, compact)
	var fg := AppTheme.SUCCESS if on else AppTheme.MUTED
	var bg := Color(AppTheme.SUCCESS, 0.2) if on else Color(AppTheme.MUTED, 0.14)
	for st: String in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		var box := AppTheme.pill(bg if st != "hover" else Color(fg, 0.28), 999, Color.TRANSPARENT, 0, 9, 2)
		if st == "focus":
			box = StyleBoxEmpty.new()
		chip_btn.add_theme_stylebox_override(st, box)
	for c: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		chip_btn.add_theme_color_override(c, fg)
	chip_btn.tooltip_text = I18n.t("Click: mark as used / ready")
	if roll_btn != null:
		roll_btn.visible = not on
		roll_btn.text = I18n.t("d%d") % 6


## Link handling of a stat block's rich texts: dice -> roll, "more:" -> expand, web -> browser, else link_clicked.
static func handle_meta(block: Control, opts: Dictionary, meta: Variant, default_mode: String) -> void:
	var p := DiceText.payload(meta)
	if not p.is_empty():
		dispatch_roll(block, opts, p, default_mode)
		return
	var url := str(meta)
	if url.begins_with("http://") or url.begins_with("https://"):
		UI.open_link(url)
	else:
		block.emit_signal("link_clicked", meta)


## Footer BBCode: habitat, source + licence, entry address, attribution (web addresses linked).
static func footer_bb(m: Dictionary, compact: bool = false) -> String:
	var first := PackedStringArray()
	if not str(m.get("habitat", "")).is_empty():
		first.append(I18n.t("Habitat: %s") % str(m["habitat"]))
	if not str(m.get("source_line", "")).is_empty():
		first.append(str(m["source_line"]))
	if not compact and not str(m.get("url", "")).is_empty():
		first.append(str(m["url"]))
	var lines := PackedStringArray()
	if not first.is_empty():
		lines.append(Render.linked_bb(" · ".join(first)))
	if not str(m.get("attribution", "")).is_empty():
		lines.append(Render.linked_bb(str(m["attribution"])))
	return "[i]%s[/i]" % "\n".join(lines) if not lines.is_empty() else ""

# ================================================================ build

func _build_header() -> Control:
	var m := _model
	var icon_box := PanelContainer.new()
	icon_box.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE3, 12, AppTheme.BORDER, 1, 0, 0))
	icon_box.custom_minimum_size = Vector2(UI.s(56), UI.s(56))
	icon_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var ic := UI.icon_rect(str(m["icon"]), 30, AppTheme.ACCENT)
	icon_box.add_child(ic)
	var nm := UI.label(str(m["name"]), "H1")
	nm.name = "Name"
	nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var titles := UI.vbox([nm], 2)
	# opts.show_name = false: the host shows the name itself (compendium detail pane: title row with the favourite star)
	nm.visible = bool(_opts.get("show_name", true))
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if not str(m["kind_line"]).is_empty():
		var kind := rich("[i]%s[/i]" % str(m["kind_line"]).replace("[", "[lb]"), 15, AppTheme.MUTED)
		kind.name = "KindLine"
		kind.selection_enabled = false
		titles.add_child(kind)
	# chips wrap in the narrow layout ("EP 15.000 oder 18.000 im Hort" is long)
	_chips = HFlowContainer.new()
	_chips.add_theme_constant_override("h_separation", UI.s(6))
	_chips.add_theme_constant_override("v_separation", UI.s(6))
	_chips.name = "Chips"
	var first := true
	for c: String in m["chips"]:
		_chips.add_child(chip(c, AppTheme.ACCENT if first else AppTheme.TEXT, AppTheme.SURFACE3, first))
		first = false
	_chips_narrow = UI.hbox([], 0)
	titles.add_child(_chips_narrow)
	_chips_wide = UI.hbox([_chips], 0)
	_chips_wide.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := UI.hbox([icon_box, titles, _chips_wide], 16)
	return UI.margin(row, 0, 24, 20)


func _tile_box(content: Control) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 12, AppTheme.BORDER, 1, 14, 10))
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_child(content)
	return p


func _caption(text: String) -> Label:
	var l := lbl(text.to_upper(), 11, AppTheme.MUTED, true)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.tooltip_text = text
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


func _build_tiles() -> Control:
	var m := _model
	_tiles = GridContainer.new()
	_tiles.name = "Tiles"
	_tiles.columns = 4
	_tiles.add_theme_constant_override("h_separation", UI.s(12))
	_tiles.add_theme_constant_override("v_separation", UI.s(12))
	var who := str(m["who"])
	# armour class with a shield
	var ac: Dictionary = m["ac"]
	var ac_box := UI.vbox([_caption(I18n.t("Armor Class")), lbl(str(ac["value"]), 26, AppTheme.TEXT, true)], 0)
	ac_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not str(ac["detail"]).is_empty():
		var det := lbl(converted(str(ac["detail"]), _opts), 12, AppTheme.MUTED)
		det.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ac_box.add_child(det)
	var ac_tile := _tile_box(UI.hbox([UI.icon_rect("shield", 30, AppTheme.MUTED), ac_box], 12))
	ac_tile.name = "TileAC"
	_tiles.add_child(ac_tile)
	# hit points + hit dice chip (click rolls the hit dice)
	var hp: Dictionary = m["hp"]
	var hp_row := UI.hbox([lbl(str(hp["value"]), 26, AppTheme.TEXT, true)], 8)
	if not str(hp["dice"]).is_empty():
		var dc := chip(str(hp["dice"]), AppTheme.ACCENT, AppTheme.SURFACE3, false, 14)
		dc.name = "HitDice"
		if not str(hp["formula"]).is_empty():
			clickable(self, _opts, dc, {"k": "damage", "f": str(hp["formula"]), "l": I18n.t("Hit Points"), "w": who}, I18n.t("Hit Points"), "tray")
		hp_row.add_child(dc)
	var hp_tile := _tile_box(UI.vbox([_caption(I18n.t("Hit Points")), hp_row], 0))
	hp_tile.name = "TileHP"
	_tiles.add_child(hp_tile)
	# initiative + fixed value (click rolls initiative); creatures without one show their Perception
	var init: Dictionary = m["init"]
	if not init.is_empty():
		var row := UI.hbox([lbl(str(init["value"]), 26, AppTheme.ACCENT, true), lbl(I18n.t("fixed %s") % str(init["fixed"]), 13, AppTheme.MUTED)], 8)
		var init_tile := _tile_box(UI.vbox([_caption(I18n.t("Initiative")), row], 0))
		init_tile.name = "TileInit"
		clickable(self, _opts, init_tile, {"k": "init", "b": int(init["bonus"]), "w": who}, I18n.t("Roll initiative"), "tray")
		_tiles.add_child(init_tile)
	elif not str(m["perception"]).is_empty():
		var per_tile := _tile_box(UI.vbox([_caption(I18n.t("Perception")), lbl(str(m["perception"]), 26, AppTheme.ACCENT, true)], 0))
		per_tile.name = "TileInit"
		_tiles.add_child(per_tile)
	# speed + other speeds
	var sp: Dictionary = m["speed"]
	var sp_box := UI.vbox([_caption(I18n.t("Speed##creature")), lbl(converted(str(sp["main"]), _opts), 22, AppTheme.TEXT, true)], 0)
	if not str(sp["other"]).is_empty():
		var other := lbl(converted(str(sp["other"]), _opts), 13, AppTheme.MUTED)
		other.name = "OtherSpeeds"
		other.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sp_box.add_child(other)
	var sp_tile := _tile_box(sp_box)
	sp_tile.name = "TileSpeed"
	_tiles.add_child(sp_tile)
	var wrap := UI.margin(_tiles, 0, 24, 0)
	wrap.add_theme_constant_override("margin_bottom", UI.s(20))
	return wrap


func _build_abilities() -> PanelContainer:
	var m := _model
	var abilities: Array = m["abilities"]
	var col := UI.vbox([], 8)
	var who := str(m["who"])
	var with_saves := bool(m["with_saves"])
	if not abilities.is_empty():
		# column head: MOD / SAVE
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", UI.s(10))
		var sp := Control.new()
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(sp)
		head.add_child(_num_cap(I18n.t("MOD##ability")))
		if with_saves:
			head.add_child(_num_cap(I18n.t("Save##throw")))
		_ab_head = UI.margin(head, 0, 10, 0)
		col.add_child(_ab_head)
		_ab_grid = GridContainer.new()
		_ab_grid.name = "Abilities"
		_ab_grid.columns = 1
		_ab_grid.add_theme_constant_override("h_separation", UI.s(8))
		_ab_grid.add_theme_constant_override("v_separation", UI.s(8))
		for a: Dictionary in abilities:
			_ab_grid.add_child(_ability_tile(a, with_saves, who))
		col.add_child(_ab_grid)
	for pair: Array in [[I18n.t("Skills"), str(m["skills"]), "Skills"], [I18n.t("Languages"), str(m["languages"]), "Languages"]]:
		if str(pair[1]).strip_edges().is_empty():
			continue
		var bb := skills_bb(str(pair[1]), _opts, who) if pair[2] == "Skills" else text_bb(str(pair[1]), _opts, "", who, false)
		var r := _text(bb, 13, AppTheme.MUTED)
		r.name = str(pair[2])
		var cap := lbl(str(pair[0]), 12, AppTheme.TEXT, true)
		col.add_child(UI.vbox([cap, r], 1))
	if col.get_child_count() == 0:
		return null
	var p := PanelContainer.new()
	p.name = "AbilityColumn"
	p.add_child(UI.margin(col, 16))
	return p


func _num_cap(text: String) -> Label:
	var l := lbl(text.to_upper(), 10, AppTheme.FAINT, true)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.custom_minimum_size.x = UI.s(30)
	return l


func _ability_tile(a: Dictionary, with_saves: bool, who: String) -> PanelContainer:
	var nm := lbl(str(a["label"]), 12, AppTheme.TEXT, true)
	var score := lbl("%d" % int(a["score"]), 22, AppTheme.TEXT, true)
	var left := UI.vbox([nm, score], 0)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([left], 10)
	row.name = "Row"
	var mod := _ability_value("MOD", I18n.t("MOD##ability"), Norm.signed(int(a["mod"])), AppTheme.ACCENT)
	clickable(self, _opts, mod, {"k": "check", "b": int(a["mod"]), "ab": str(a["key"]), "w": who}, "", "tray")
	row.add_child(mod)
	if with_saves:
		var prof := bool(a["proficient"])
		var sv := _ability_value("Save", I18n.t("Save##throw"), Norm.signed(int(a["save"])), AppTheme.ACCENT if prof else AppTheme.MUTED)
		clickable(self, _opts, sv, {"k": "check", "b": int(a["save"]), "l": I18n.t("%s save") % str(a["label"]), "w": who},
			I18n.t("Proficient saving throw") if prof else "", "tray")
		row.add_child(sv)
	var p := PanelContainer.new()
	p.name = "Ability_" + str(a["key"])
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10, AppTheme.BORDER, 1, 10, 8))
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_child(row)
	return p


## A MOD / SAVE value of an ability tile; its caption only shows in the narrow grid (the column head says it otherwise).
func _ability_value(node_name: String, caption: String, value: String, color: Color) -> VBoxContainer:
	var cap := _num_cap(caption)
	cap.visible = false
	_ab_caps.append(cap)
	var v := lbl(value, 15, color, true)
	v.name = "Value"
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.custom_minimum_size.x = UI.s(30)
	var box := UI.vbox([cap, v], 0)
	box.name = node_name
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return box


func _build_main() -> Control:
	var m := _model
	var who := str(m["who"])
	var col := UI.vbox([], 14)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var details: Array = m["details"]
	if not details.is_empty():
		_details = GridContainer.new()
		_details.name = "Details"
		_details.columns = 2
		_details.add_theme_constant_override("h_separation", UI.s(28))
		_details.add_theme_constant_override("v_separation", UI.s(10))
		for pair: Array in details:
			var r := _text(text_bb(str(pair[1]), _opts, "", who, false, is_damage_row(pair)), 15)
			r.set_meta("label", str(pair[0]))
			var cell := UI.vbox([_caption(str(pair[0])), r], 1)
			cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_details.add_child(cell)
		col.add_child(_details)
	for sec: Dictionary in m["sections"]:
		var box := UI.vbox([_section_title(str(sec["title"]))], 8)
		box.name = "Section_" + str(sec["kind"])
		if not str(sec["intro"]).is_empty():
			var intro := _text(text_bb(str(sec["intro"]), _opts, "", who), 15, AppTheme.MUTED)
			intro.name = "Intro"
			box.add_child(intro)
		for it: Dictionary in sec["items"]:
			box.add_child(_item_view(it, who))
		col.add_child(box)
	if not str(m["description"]).strip_edges().is_empty():
		var desc := UI.vbox([_section_title(I18n.t("Description"))], 8)
		desc.name = "Section_description"
		desc.add_child(_text(text_bb(str(m["description"]), _opts, "", who), 15))
		col.add_child(desc)
	var foot := footer_bb(m)
	if not foot.is_empty():
		var f := rich(foot, 13, AppTheme.FAINT)
		f.name = "Footer"
		f.meta_clicked.connect(func(meta: Variant) -> void: handle_meta(self, _opts, meta, "tray"))
		col.add_child(f)
	var mc := UI.margin(col, 0, 24, 18)
	mc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return mc


func _section_title(title: String) -> Control:
	var l := lbl(title.to_upper(), 13, AppTheme.ACCENT, true)
	var p := PanelContainer.new()
	var line := StyleBoxFlat.new()
	line.bg_color = Color.TRANSPARENT
	line.border_color = AppTheme.ACCENT_DIM
	line.border_width_bottom = maxi(1, UI.s(1))
	line.content_margin_bottom = UI.s(6)
	p.add_theme_stylebox_override("panel", line)
	p.add_child(l)
	p.name = "Title"
	return p


## One trait / action: "Name. text" as one paragraph; with a recharge a head row (name, chip, d6) above the text.
func _item_view(it: Dictionary, who: String) -> Control:
	var nm := str(it["name"])
	var desc_bb := text_bb(str(it["desc"]), _opts, nm, who)
	var rc: Dictionary = it["recharge"]
	if rc.is_empty():
		var bb := ("[b][i]%s.[/i][/b] %s" % [nm.replace("[", "[lb]"), desc_bb]) if not nm.is_empty() else desc_bb
		var r := _text(bb.strip_edges(), 15)
		r.name = "Item"
		r.set_meta("action", nm)
		return r
	var title := rich("[b][i]%s.[/i][/b]" % nm.replace("[", "[lb]"), 15)
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	title.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	title.selection_enabled = false
	var chip_btn := Button.new()
	chip_btn.name = "RechargeChip"
	chip_btn.focus_mode = Control.FOCUS_NONE
	chip_btn.add_theme_font_size_override("font_size", UI.s(12))
	chip_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var roll_btn := UI.button(I18n.t("d%d") % 6, "dice-5")
	roll_btn.name = "RechargeRoll"
	roll_btn.add_theme_font_size_override("font_size", UI.s(12))
	roll_btn.tooltip_text = I18n.t("Roll for recharge (%s)") % str(rc["text"])
	var state := {"min": int(rc["min"]), "text": str(rc["text"]), "ready": initial_ready(_opts, nm), "chip": chip_btn, "roll": roll_btn, "compact": false}
	_recharge[nm] = state
	chip_btn.pressed.connect(func() -> void: set_recharge_ready(nm, not bool(_recharge[nm]["ready"])))
	roll_btn.pressed.connect(func() -> void: roll_recharge(nm))
	_refresh_recharge(state)
	var head := UI.hbox([title, chip_btn, roll_btn], 8)
	var r2 := _text(desc_bb, 15)
	r2.name = "Item"
	r2.set_meta("action", nm)
	var box := UI.vbox([head, r2], 2)
	box.name = "RechargeItem"
	return box


func _refresh_recharge(state: Dictionary) -> void:
	style_recharge(state["chip"], state["roll"], str(state["text"]), bool(state["ready"]), bool(state["compact"]))


## A rules text label (listed in text_labels()).
func _text(bb: String, px: float, color: Color = Color(0, 0, 0, 0)) -> RichTextLabel:
	var r := rich(bb, px, color)
	r.meta_clicked.connect(func(meta: Variant) -> void: handle_meta(self, _opts, meta, "tray"))
	_texts.append(r)
	return r

# ================================================================ width

func _apply_width() -> void:
	if size.x > 0.0:
		_apply_layout(size.x)


func _apply_layout(w: float) -> void:
	if _tiles == null or _body == null:
		return
	var narrow := w < UI.s(NARROW_PX)
	var cols := 4 if w >= UI.s(TILES_WIDE_PX) else 2
	if cols != _tiles_cols or _tiles.columns != cols:
		_tiles_cols = cols
		_tiles.columns = cols
	if _details != null:
		var dcols := 2 if (w - (0.0 if narrow else UI.s(232))) >= UI.s(DETAILS_WIDE_PX) else 1
		if _details.columns != dcols:
			_details.columns = dcols
	if _ab_grid != null:
		var acols := 1 if not narrow else (3 if w >= UI.s(ABILITIES_3_PX) else 2)
		if _ab_grid.columns != acols:
			_ab_grid.columns = acols
	if narrow == _narrow and _body.get_meta("set", false):
		return
	_narrow = narrow
	_body.set_meta("set", true)
	_body.vertical = narrow
	# chips: right of the name (wide) or below the type line (narrow)
	if _chips != null:
		var want: Container = _chips_narrow if narrow else _chips_wide
		if _chips.get_parent() != want:
			_chips.get_parent().remove_child(_chips)
			want.add_child(_chips)
		_chips_wide.visible = not narrow
		# wide: one row right of the name (a flow container alone would wrap to its widest chip)
		var cw := 0.0
		if not narrow:
			for c in _chips.get_children():
				cw += (c as Control).get_combined_minimum_size().x
			cw += UI.s(6) * maxi(0, _chips.get_child_count() - 1)
		_chips.custom_minimum_size.x = cw
	if _left == null:
		return
	var st := StyleBoxFlat.new()
	st.bg_color = AppTheme.SURFACE.lerp(AppTheme.BG, 0.35)
	st.border_color = AppTheme.BORDER
	if narrow:
		st.border_width_bottom = maxi(1, UI.s(1))
	else:
		st.border_width_right = maxi(1, UI.s(1))
	_left.add_theme_stylebox_override("panel", st)
	_left.custom_minimum_size.x = 0.0 if narrow else float(UI.s(200))
	_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL if narrow else Control.SIZE_FILL
	if _ab_head != null:
		_ab_head.visible = not narrow
	for c in _ab_caps:
		c.visible = narrow
