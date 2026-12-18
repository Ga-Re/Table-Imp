class_name PlayPanel
extends VBoxContainer
## Base of the dock panels of the play view: rebuilds lazily (only while visible, coalesced).

var _stale := true
var _queued := false


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(8))
	visibility_changed.connect(_on_visibility)


func _ready() -> void:
	setup()
	invalidate()


## Connect signals here (called once).
func setup() -> void:
	pass


## Build / refresh the content (called lazily while visible).
func rebuild() -> void:
	pass


func invalidate() -> void:
	_stale = true
	if is_visible_in_tree() and not _queued:
		_queued = true
		_flush.call_deferred()


func _on_visibility() -> void:
	if _stale and is_visible_in_tree() and not _queued:
		_queued = true
		_flush.call_deferred()


func _flush() -> void:
	_queued = false
	if _stale and is_visible_in_tree():
		_stale = false
		rebuild()


## The play view this panel lives in (null outside of it) — for actions that need the map UI
## (random encounter placement).
func play_view() -> Control:
	var n: Node = get_parent()
	while n != null:
		if n.has_method("open_random_encounter"):
			return n as Control
		n = n.get_parent()
	return null


func open_random_encounter() -> void:
	var v := play_view()
	if v != null:
		v.call("open_random_encounter")


## Small colored dot for token / combatant kinds.
static func kind_color(kind: String) -> Color:
	match kind:
		"pc": return Color("#4c9be8")
		"npc": return Color("#9aa1b0")
		"marker": return Color("#e0a84a")
	return Color("#d2524a")


static func dot(col: Color, px: float = 10.0) -> TextureRect:
	var r := TextureRect.new()
	r.texture = UI.disc_texture(UI.s(px), col)
	r.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


static func title_label(text: String) -> Label:
	var l := UI.label(text)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## Markdown in a RichTextLabel that grows with its content. place: term links of that place ("scenes", "notes",
## "play" …; TermLinker.enabled_for) – "" = none.
static func rich(md: String, place: String = "") -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.selection_enabled = true
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED    # user text / rules text
	r.text = Markdown.to_bbcode(md)
	if not place.is_empty():
		r.text = TermLinker.linkify_bbcode(r.text, {"place": place})
	AppLinks.wire(r)
	return r


## Scene kind key -> English label (translated in scene_kind_label()).
const SCENE_KINDS := {"exploration": "Exploration", "combat": "Combat", "social": "Social", "travel": "Travel", "other": "Other"}
## [document key, English abbreviation] of the six abilities (translated at display).
const ABILITIES: Array = [["str", "STR"], ["dex", "DEX"], ["con", "CON"], ["int", "INT"], ["wis", "WIS"], ["cha", "CHA"]]
## [creature document key, English label] of the one-line stat block fields (translated at display).
const CREATURE_FIELDS: Array = [["saves", "Saving throws"], ["skills", "Skills"], ["senses", "Senses"], ["languages", "Languages"], ["resistances", "Resistances"], ["immunities", "Immunities"], ["vulnerabilities", "Vulnerabilities"], ["condition_immunities", "Condition immunities"]]
## Action kind key -> English heading (translated at display).
const ACTION_GROUPS := {"action": "Actions", "bonus": "Bonus actions", "reaction": "Reactions", "legendary": "Legendary actions"}


## Conditions are stored as the stable English keys of Model.CONDITIONS or as own "custom:<id>" keys; this is their
## display label (Conditions.label: built-ins translated, own ones the user's name).
static func condition_label(cond: String, list: Variant = null) -> String:
	# playgap (wave 8, gengap request): "Exhaustion N" (character sheet / dice format) reads as its level
	if cond.strip_edges().begins_with("Exhaustion"):
		var lvl := PeopleUtil.exhaustion_level(list if list is Array else [cond])
		if lvl > 1:
			return I18n.t("Exhaustion %d") % lvl
		return I18n.t("Exhaustion")
	return Conditions.label(cond)


## playgap (wave 8): is a condition chip on? "Exhaustion" is on at ANY exhaustion level ("Exhaustion 3" of a sheet).
static func condition_on(list: Variant, cond: String) -> bool:
	if not (list is Array):
		return false
	if cond == "Exhaustion":
		return PeopleUtil.exhaustion_level(list) > 0
	return (list as Array).has(cond)


## playgap (wave 8): toggle a condition in a conditions array in place; "Exhaustion" switches every exhaustion entry
## off (any level) or sets level 1. Returns the new state.
static func toggle_condition_in(list: Array, cond: String) -> bool:
	if cond == "Exhaustion":
		var on := PeopleUtil.exhaustion_level(list) == 0
		PeopleUtil.set_exhaustion(list, 1 if on else 0)
		return on
	var on2 := not list.has(cond)
	if on2:
		list.append(cond)
	else:
		list.erase(cond)
	return on2


## Translated label of a scene kind key; `fallback` (already translated) for unknown kinds.
static func scene_kind_label(kind: String, fallback: String = "") -> String:
	if SCENE_KINDS.has(kind):
		return I18n.t(str(SCENE_KINDS[kind]))
	return fallback if not fallback.is_empty() else I18n.t("Scene")


## Option list [[English label, value], …] held in a const -> the same list with translated labels.
static func localized(items: Array) -> Array:
	var out: Array = []
	for it in items:
		if it is Array and (it as Array).size() >= 2:
			out.append([I18n.t(str(it[0])), it[1]])
		else:
			out.append(it)
	return out


## Stat block as markdown for a combatant / token: library creature doc, compendium entry or
## character sheet ("" if nothing is linked).
static func stat_block_md(creature_id: String, compendium_id: String, character_id: String) -> String:
	if not character_id.is_empty():
		var ch: Dictionary = Campaigns.get_character(character_id)
		if not ch.is_empty():
			var lines := PackedStringArray()
			var head := PackedStringArray()
			for key in ["species", "class_name", "subclass"]:
				if not str(ch.get(key, "")).is_empty():
					head.append(str(ch[key]))
			lines.append(I18n.t("*%s · Level %d*") % [" ".join(head), Store.i(ch.get("level", 1))])
			lines.append("")
			lines.append(I18n.t("**AC** %d · **HP** %d/%d · **Speed** %s") % [Store.i(ch.get("ac", 0)), Store.i(ch.get("hp", 0)), Store.i(ch.get("hp_max", 0)), CampaignUnits.feet(str(Play.active_scene().get("campaign_id", "")), Store.f(ch.get("speed", 30)))])
			var supplies := PackedStringArray()
			for f: Array in CampaignRules.supplies(str(Play.active_scene().get("campaign_id", ""))):
				supplies.append("**%s** %d" % [f[1], Store.i(ch.get(str(f[0]), 0))])
			if not supplies.is_empty():
				lines.append(" · ".join(supplies))
			lines.append(I18n.t("**Initiative** %+d · **Passive Perception** %d · **Spell save DC** %d") % [Store.i(ch.get("init_bonus", 0)), Store.i(ch.get("passive_perception", 10)), Store.i(ch.get("spell_save_dc", 0))])
			var ab: Dictionary = ch.get("abilities", {}) if ch.get("abilities") is Dictionary else {}
			var parts := PackedStringArray()
			for a: Array in ABILITIES:
				var v := Store.i(ab.get(a[0], 10), 10)
				parts.append("**%s** %d (%+d)" % [I18n.t(str(a[1])), v, int(floor((v - 10) / 2.0))])
			lines.append("")
			lines.append(" · ".join(parts))
			if Store.f(ch.get("darkvision", 0.0)) > 0.0:
				lines.append("")
				lines.append(I18n.t("**Darkvision** %d cells") % int(Store.f(ch["darkvision"])))
			if not str(ch.get("languages", "")).is_empty():
				lines.append("")
				lines.append(I18n.t("**Languages** %s") % str(ch["languages"]))
			if not str(ch.get("notes", "")).is_empty():
				lines.append("")
				lines.append("---")
				lines.append(str(ch["notes"]))
			return "\n".join(lines)
	if not creature_id.is_empty():
		var doc: Dictionary = Library.load_doc(creature_id)
		if not doc.is_empty():
			return creature_md(doc)
	if not compendium_id.is_empty():
		var entry: Dictionary = Compendium.get_entry(compendium_id)
		if not entry.is_empty():
			var render: Variant = load("res://compendium/compendium_render.gd")
			if render is GDScript and (render as GDScript).has_method("markdown"):
				# an entry of a compendium package carries the package's attribution (licence requirement)
				var foot := str((render as GDScript).call("attribution_md", entry))
				return str((render as GDScript).call("markdown", entry)) + ("\n\n---\n\n" + foot if not foot.is_empty() else "")
			return str(entry.get("body_md", entry.get("summary", "")))
	return ""


## The monster of a combatant / token as a stat block entry: the library creature (StatBlockD.from_creature), else the
## compendium monster (Compendium.get_entry: distances in the campaign's unit, a package's attribution in entry.attr).
## {} when neither is linked or found.
static func monster_entry(creature_id: String, compendium_id: String) -> Dictionary:
	if not creature_id.is_empty():
		var doc: Dictionary = Library.load_doc(creature_id)
		if not doc.is_empty():
			var item: Dictionary = Library.get_item(creature_id)
			Model.fill(doc, Model.creature(str(item.get("name", ""))))
			var e := StatBlockD.from_creature(doc)
			if Store.i(e["data"].get("xp", 0)) <= 0 and not str(e["data"].get("cr", "")).is_empty():
				e["data"]["xp"] = EnemyDB.cr_xp(str(e["data"]["cr"]))
			# a creature copied from a compendium package keeps the package's attribution (licence requirement)
			StatBlockD.set_attr(e, Compendium.creature_attr(doc, item))
			return e
	if not compendium_id.is_empty():
		var entry: Dictionary = Compendium.get_entry(compendium_id)
		if not entry.is_empty() and str(entry.get("type", "")) == "monster":
			return entry
	return {}


## The narrow stat block card (layout G) of a monster entry for Play: roll buttons and dice links roll in the dice
## tray (save links for the targeted tokens, PlaySaves), terms get their hover card, recharge states are kept on the
## combatant (combatant_id, for this session).
static func stat_card(entry: Dictionary, combatant_id: String = "") -> StatBlockG:
	var src := Compendium.get_source(str(entry.get("source", "")))
	var rc := {}
	var c: Dictionary = Play.initiative.find(combatant_id) if not combatant_id.is_empty() else {}
	if c.get("recharge") is Dictionary:
		rc = (c["recharge"] as Dictionary).duplicate()
	var o := TermLinker.statblock_opts({"place": "play", "self_id": str(entry.get("id", "")), "system": str(src.get("system", ""))})
	o.merge({"dice": "signal", "recharge": rc}, true)
	var g := StatBlockG.create(entry, src, o)
	g.name = "StatCard"
	g.dice_requested.connect(func(p: Dictionary) -> void: PlaySaves.handle_meta(DiceText.meta_for(p)))
	if not combatant_id.is_empty():
		g.recharge_changed.connect(func(action: String, now_ready: bool) -> void:
			var cc: Dictionary = Play.initiative.find(combatant_id)
			if cc.is_empty():
				return
			if not (cc.get("recharge") is Dictionary):
				cc["recharge"] = {}
			(cc["recharge"] as Dictionary)[action] = now_ready)
	TermLinker.attach_all(g.text_labels())
	return g


## Stat block of a combatant / token: a character opens its sheet window (SheetWindow, the view of "sheet_view_play",
## non-modal and reused per character), a monster the card of layout G (stat_card); a character whose sheet cannot be
## opened (or nothing linked) falls back to the text of stat_block_md (show_stat_block).
## Returns the window (the sheet window or the dialog).
static func show_creature(owner: Node, title: String, creature_id: String, compendium_id: String, character_id: String,
		combatant_id: String = "") -> Window:
	if not character_id.is_empty():
		var sw := SheetWindow.open(owner, character_id, "play")
		if sw != null:
			return sw
	var entry := monster_entry(creature_id, compendium_id) if character_id.is_empty() else {}
	if entry.is_empty():
		return show_stat_block(owner, title, stat_block_md(creature_id, compendium_id, character_id))
	var card := stat_card(entry, combatant_id)
	var sc := UI.scroll(UI.margin(card, 2))
	sc.custom_minimum_size = UI.sv(440, 560)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var d := UI.dialog(owner, title, sc, Callable(), I18n.t("Close"), 480, 640)
	card.link_clicked.connect(func(m: Variant) -> void: AppLinks.handle(d, str(m)))
	return d


static func creature_md(doc: Dictionary) -> String:
	var lines := PackedStringArray()
	var head := PackedStringArray()
	for key in ["size", "type", "alignment"]:
		if not str(doc.get(key, "")).is_empty():
			head.append(str(doc[key]))
	if not head.is_empty():
		lines.append("*%s*" % ", ".join(head))
		lines.append("")
	var hp := I18n.t("**HP** %d") % Store.i(doc.get("hp", 0))
	if not str(doc.get("hit_dice", "")).is_empty():
		hp += " (%s)" % str(doc["hit_dice"])
	lines.append(I18n.t("**AC** %d · %s · **Speed** %s") % [Store.i(doc.get("ac", 0)), hp, str(doc.get("speed", ""))])
	lines.append(I18n.t("**CR** %s · **Initiative** %+d") % [str(doc.get("cr", "–")), Store.i(doc.get("init_bonus", 0))])
	var ab: Dictionary = doc.get("abilities", {}) if doc.get("abilities") is Dictionary else {}
	var parts := PackedStringArray()
	for a: Array in ABILITIES:
		var v := Store.i(ab.get(a[0], 10), 10)
		parts.append("**%s** %d (%+d)" % [I18n.t(str(a[1])), v, int(floor((v - 10) / 2.0))])
	lines.append("")
	lines.append(" · ".join(parts))
	lines.append("")
	for f: Array in CREATURE_FIELDS:
		if not str(doc.get(f[0], "")).is_empty():
			lines.append("**%s** %s  " % [I18n.t(str(f[1])), str(doc[f[0]])])
	var traits: Array = doc.get("traits", []) if doc.get("traits") is Array else []
	if not traits.is_empty():
		lines.append("")
		for t in traits:
			if t is Dictionary:
				lines.append("***%s.*** %s" % [str(t.get("name", "")), str(t.get("desc", ""))])
				lines.append("")
	var actions: Array = doc.get("actions", []) if doc.get("actions") is Array else []
	for kind: String in ACTION_GROUPS:
		var first := true
		for a in actions:
			if a is Dictionary and str(a.get("kind", "action")) == kind:
				if first:
					lines.append("### " + I18n.t(str(ACTION_GROUPS[kind])))
					first = false
				lines.append("***%s.*** %s" % [str(a.get("name", "")), str(a.get("desc", ""))])
				lines.append("")
	if not str(doc.get("notes", "")).is_empty():
		lines.append("---")
		lines.append(str(doc["notes"]))
	return "\n".join(lines)


## playint-fix: dice links of a rendered stat block (BBCode), one action at a time like EnemyRender /
## CompendiumRender: a line "[b][i]Scimitar.[/i][/b] …" (markdown "***Scimitar.*** …") is linkified with its action
## name, so an attack only carries the damage of its own line ("Scimitar · attack", not every later action's
## damage) and log / TV name the action. Other lines get no action name. who = creature name.
static func link_dice(bb: String, who: String) -> String:
	var rx := RegEx.create_from_string("^\\s*\\[b\\]\\[i\\](.+?)\\[/i\\]\\[/b\\]")
	var tags := RegEx.create_from_string("\\[[^\\]]*\\]")
	var out := PackedStringArray()
	for line in bb.split("\n"):
		var action := ""
		var m := rx.search(line)
		if m != null:
			action = DiceText.action_label(tags.sub(m.get_string(1), "", true))
		out.append(DiceText.linkify(line, action, who))
	return "\n".join(out)


## Stat block popup (dialog with scrollable rendered markdown). place: the term links' place ("play"; a map note:
## "notes"). Returns the dialog.
static func show_stat_block(owner: Node, title: String, md: String, place: String = "play") -> AcceptDialog:
	var r := rich(md if not md.is_empty() else I18n.t("*No stat block linked.*"))
	# playint (wave 7): attacks, damage, saves, abilities are dice links (DiceText) → the dice tray
	r.text = link_dice(r.text, title)
	# terms after the dice: dice links are [url]s, terms are never linked inside them
	r.text = TermLinker.linkify_bbcode(r.text, {"place": place})
	r.meta_clicked.connect(func(meta: Variant) -> void:
		if not PlaySaves.handle_meta(meta) and str(meta).begins_with("http"):   # playgap: saves for the targeted tokens
			OS.shell_open(str(meta)))
	var sc := UI.scroll(UI.margin(r, 4))
	sc.custom_minimum_size = UI.sv(520, 480)
	return UI.dialog(owner, title, sc, Callable(), I18n.t("Close"), 560, 520)
