class_name StatBlockG
extends PanelContainer
## Monster stat block, layout "G": a narrow card (about 360–480 px) for Play (creature cards, initiative side panel).
## Header (type icon, name, type line, CR chip), a row AC / HP / Init / Speed, the six abilities in one row (modifier
## big, score small), one-line defences / senses / skills / languages, the traits in short form, the actions as small
## cards with roll buttons (attack bonus, save DC, damage dice) and recharge chips, the source footer.
## Long texts are cut to their first sentences; "more" shows the whole text.
##
## Rolls: every roll button, value and dice link emits roll_requested(expr, label) and dice_requested(payload) — connect
## ONE of them (dice_requested carries the full DiceText payload for DiceTray.roll_payload, e.g. an attack's damage).
## opts.dice = "tray" rolls through DiceTray instead. Other opts as StatBlockD (convert, linkify, roller, recharge).

signal roll_requested(expr: String, label: String)
signal dice_requested(payload: Dictionary)
signal link_clicked(meta: Variant)
signal recharge_changed(action: String, now_ready: bool)

const Norm := preload("res://compendium/compendium_normalize.gd")
const MORE := "statblock:more:"
## Characters of a short text before it is cut (at a sentence end if there is one).
const SHORT_LEN := 150

var _entry: Dictionary = {}
var _opts: Dictionary = {}
var _model: Dictionary = {}
var _texts: Array[RichTextLabel] = []
var _recharge: Dictionary = {}       # action name -> {min, text, ready, chip, roll, compact}
var _long: Dictionary = {}           # label instance id -> {full, short, expanded, action}


static func create(entry: Dictionary, source: Dictionary = {}, opts: Dictionary = {}) -> StatBlockG:
	var sb := StatBlockG.new()
	sb.build(entry, source, opts)
	return sb


func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func build(entry: Dictionary, source: Dictionary = {}, opts: Dictionary = {}) -> void:
	_entry = entry
	_opts = opts
	_model = StatBlockD.model(entry, source, opts)
	_texts.clear()
	_recharge.clear()
	_long.clear()
	for c in get_children():
		remove_child(c)
		c.queue_free()
	add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 14, AppTheme.BORDER, 1, 0, 0))
	var root := UI.vbox([], 0)
	add_child(root)
	root.add_child(_header())
	root.add_child(_line())
	root.add_child(_stats())
	if not (_model["abilities"] as Array).is_empty():
		root.add_child(_line())
		root.add_child(_abilities())
	var lines := _lines()
	if lines != null:
		root.add_child(_line())
		root.add_child(lines)
	var secs := _sections()
	if secs != null:
		root.add_child(_line())
		root.add_child(secs)
	var desc := _description()
	if desc != null:
		root.add_child(_line())
		root.add_child(desc)
	var foot := StatBlockD.footer_bb(_model, true)
	if not foot.is_empty():
		var f := StatBlockD.rich(foot, 12, AppTheme.FAINT)
		f.name = "Footer"
		f.meta_clicked.connect(_on_meta)
		root.add_child(UI.margin(f, 0, 16, 10))


func text_labels() -> Array[RichTextLabel]:
	return _texts.duplicate()


func get_model() -> Dictionary:
	return _model


func recharge_state() -> Dictionary:
	var out := {}
	for k: String in _recharge:
		out[k] = bool(_recharge[k]["ready"])
	return out


func set_recharge_ready(action: String, on: bool) -> void:
	if not _recharge.has(action):
		return
	var was := bool(_recharge[action]["ready"])
	_recharge[action]["ready"] = on
	_refresh(_recharge[action])
	if was != on:
		recharge_changed.emit(action, on)


func roll_recharge(action: String) -> int:
	if not _recharge.has(action):
		return 0
	var r: Dictionary = _recharge[action]
	var die := StatBlockD.roll_d6(_opts, int(r["min"]), action, str(_model.get("who", "")))
	set_recharge_ready(action, die >= int(r["min"]))
	return die


## Short form of a rules text: the first paragraph, cut after a sentence near SHORT_LEN ("…" when cut).
## -> {text, cut: bool}
static func short_text(text: String, max_len: int = SHORT_LEN) -> Dictionary:
	var t := text.strip_edges()
	var para := t
	var nl := t.find("\n")
	if nl >= 0:
		para = t.substr(0, nl).strip_edges()
	if para.length() <= max_len:
		return {"text": para, "cut": para.length() < t.length()}
	var best := -1
	var at := para.find(". ", 40)
	while at >= 0 and at < max_len:
		best = at
		at = para.find(". ", at + 1)
	if best > 0:
		return {"text": para.substr(0, best + 1), "cut": true}
	var sp := para.rfind(" ", max_len)
	return {"text": para.substr(0, sp if sp > 40 else max_len).strip_edges() + " …", "cut": true}


## Roll buttons of an action text: [{text, payload, primary}] — attack bonus, save DC, damage dice (the attack's hit
## damage, else the damage of a failed save, else the first dice).
static func roll_buttons(desc: String, action: String, who: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var rolls := DiceText.find_rolls(desc, action, who)
	var attack := {}
	var save := {}
	var first_damage := {}
	for r: Dictionary in rolls:
		var p: Dictionary = r["payload"]
		match str(p.get("k", "")):
			"attack":
				if attack.is_empty():
					attack = p
			"save":
				if save.is_empty():
					save = p
			"damage":
				if first_damage.is_empty():
					first_damage = p
	if not attack.is_empty():
		out.append({"text": Norm.signed(int(attack.get("b", 0))), "payload": attack, "primary": true})
	elif not save.is_empty():
		out.append({"text": I18n.t("DC %d##save") % int(save.get("dc", 10)), "payload": save, "primary": false})
	var dmg: Array = []
	if not attack.is_empty() and attack.get("d") is Array:
		dmg = attack["d"]
	elif not save.is_empty() and save.get("d") is Array:
		dmg = save["d"]
	if not dmg.is_empty():
		var parts := PackedStringArray()
		for f: Variant in dmg:
			parts.append(StatBlockD.strip_types(str(f)))
		var f2 := "+".join(parts)
		out.append({"text": StatBlockD.dice_label(f2), "payload": {"k": "damage", "f": f2, "l": DiceText.action_label(action), "w": who}, "primary": false})
	elif not first_damage.is_empty():
		var f3 := StatBlockD.strip_types(str(first_damage.get("f", "")))
		out.append({"text": StatBlockD.dice_label(f3), "payload": first_damage, "primary": false})
	return out

# ================================================================ build

func _line() -> Control:
	var c := ColorRect.new()
	c.color = AppTheme.BORDER
	c.custom_minimum_size.y = maxi(1, UI.s(1))
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _header() -> Control:
	var m := _model
	var icon_box := PanelContainer.new()
	icon_box.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE3, 10, AppTheme.BORDER, 1, 0, 0))
	icon_box.custom_minimum_size = Vector2(UI.s(44), UI.s(44))
	icon_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon_box.add_child(UI.icon_rect(str(m["icon"]), 24, AppTheme.ACCENT))
	var nm := StatBlockD.lbl(str(m["name"]), 19, AppTheme.TEXT, true)
	nm.name = "Name"
	nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var titles := UI.vbox([nm], 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if not str(m["kind_line"]).is_empty():
		var kind := StatBlockD.lbl(str(m["kind_line"]), 13, AppTheme.MUTED)
		kind.name = "KindLine"
		kind.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		titles.add_child(kind)
	var row := UI.hbox([icon_box, titles], 12)
	var chips: PackedStringArray = m["chips"]
	if not chips.is_empty():
		var c := StatBlockD.chip(chips[0], AppTheme.ACCENT, Color(AppTheme.ACCENT, 0.18), true, 12)
		c.name = "CR"
		if chips.size() > 1:
			c.tooltip_text = " · ".join(chips)
			c.mouse_filter = Control.MOUSE_FILTER_STOP
		row.add_child(c)
	return UI.margin(row, 0, 16, 12)


func _stat_cell(cap: String, value: String, value_color: Color, sub: String = "") -> VBoxContainer:
	var c := StatBlockD.lbl(cap.to_upper(), 10, AppTheme.MUTED, true)
	c.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	c.clip_text = true
	c.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var v := StatBlockD.lbl(value, 18, value_color, true)
	v.name = "Value"
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.clip_text = true
	v.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.tooltip_text = value
	v.mouse_filter = Control.MOUSE_FILTER_PASS
	var box := UI.vbox([c, v], 0)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not sub.is_empty():
		var s := StatBlockD.lbl(sub, 11, AppTheme.MUTED)
		s.name = "Sub"
		s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		s.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(s)
	return box


func _stats() -> Control:
	var m := _model
	var who := str(m["who"])
	var g := GridContainer.new()
	g.name = "Stats"
	g.columns = 4
	g.add_theme_constant_override("h_separation", UI.s(4))
	var ac: Dictionary = m["ac"]
	var ac_cell := _stat_cell(I18n.t("AC"), str(ac["value"]), AppTheme.TEXT)
	ac_cell.name = "AC"
	if not str(ac["detail"]).is_empty():
		ac_cell.tooltip_text = StatBlockD.converted(str(ac["detail"]), _opts)
		ac_cell.mouse_filter = Control.MOUSE_FILTER_STOP
	g.add_child(ac_cell)
	var hp: Dictionary = m["hp"]
	var hp_cell := _stat_cell(I18n.t("HP"), str(hp["value"]), AppTheme.TEXT, str(hp["dice"]))
	hp_cell.name = "HP"
	if not str(hp["formula"]).is_empty():
		StatBlockD.clickable(self, _opts, hp_cell, {"k": "damage", "f": str(hp["formula"]), "l": I18n.t("Hit Points"), "w": who}, I18n.t("Hit Points"), "signal")
	g.add_child(hp_cell)
	var init: Dictionary = m["init"]
	var init_cell := _stat_cell(I18n.t("Init"), str(init.get("value", "—")), AppTheme.ACCENT)
	init_cell.name = "Init"
	if not init.is_empty():
		StatBlockD.clickable(self, _opts, init_cell, {"k": "init", "b": int(init["bonus"]), "w": who}, I18n.t("Roll initiative"), "signal")
	g.add_child(init_cell)
	var sp: Dictionary = m["speed"]
	var sp_cell := _stat_cell(I18n.t("Speed##short"), StatBlockD.converted(str(sp["main"]), _opts), AppTheme.TEXT, StatBlockD.converted(str(sp["other"]), _opts))
	sp_cell.name = "Speed"
	g.add_child(sp_cell)
	return UI.margin(g, 0, 6, 8)


func _abilities() -> Control:
	var m := _model
	var who := str(m["who"])
	var g := GridContainer.new()
	g.name = "Abilities"
	g.columns = 6
	g.add_theme_constant_override("h_separation", UI.s(2))
	for a: Dictionary in m["abilities"]:
		var l := StatBlockD.lbl(str(a["label"]), 11, AppTheme.TEXT, true)
		var mod := StatBlockD.lbl(Norm.signed(int(a["mod"])), 15, AppTheme.ACCENT, true)
		mod.name = "Mod"
		var score := StatBlockD.lbl("%d" % int(a["score"]), 11, AppTheme.FAINT)
		score.name = "Score"
		for x: Label in [l, mod, score]:
			x.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var box := UI.vbox([l, mod, score], 0)
		box.name = "Ability_" + str(a["key"])
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tip := ""
		if bool(m["with_saves"]):
			tip = "%s %s" % [I18n.t("Save##throw"), Norm.signed(int(a["save"]))]
		StatBlockD.clickable(self, _opts, box, {"k": "check", "b": int(a["mod"]), "ab": str(a["key"]), "w": who}, tip, "signal")
		g.add_child(box)
	return UI.margin(g, 0, 6, 8)


func _lines() -> Control:
	var m := _model
	var who := str(m["who"])
	var box := UI.vbox([], 4)
	box.name = "Lines"
	var muted := AppTheme.MUTED.to_html(false)
	for pair: Array in m["details"]:
		var r := _text("[color=#%s]%s[/color]  %s" % [muted, str(pair[0]).replace("[", "[lb]"), StatBlockD.text_bb(str(pair[1]), _opts, "", who, false, StatBlockD.is_damage_row(pair))], 13)
		r.set_meta("label", str(pair[0]))
		box.add_child(r)
	if not str(m["skills"]).is_empty():
		var rs := _text("[color=#%s]%s[/color]  %s" % [muted, I18n.t("Skills"), StatBlockD.skills_bb(str(m["skills"]), _opts, who)], 13)
		rs.name = "Skills"
		box.add_child(rs)
	if str(m["languages"]) != "—":
		var rl := _text("[color=#%s]%s[/color]  %s" % [muted, I18n.t("Languages"), StatBlockD.text_bb(str(m["languages"]), _opts, "", who, false)], 13)
		rl.name = "Languages"
		box.add_child(rl)
	return UI.margin(box, 0, 16, 10) if box.get_child_count() > 0 else null


func _sections() -> Control:
	var m := _model
	var who := str(m["who"])
	var col := UI.vbox([], 8)
	for sec: Dictionary in m["sections"]:
		var title := StatBlockD.lbl(str(sec["title"]).to_upper(), 11, AppTheme.ACCENT, true)
		title.name = "Title"
		var box := UI.vbox([title], 6)
		box.name = "Section_" + str(sec["kind"])
		if not str(sec["intro"]).is_empty():
			box.add_child(_short_text(str(sec["intro"]), "", who, false, AppTheme.MUTED))
		for it: Dictionary in sec["items"]:
			if sec["kind"] == "trait":
				var nm := str(it["name"])
				var rc: Dictionary = it["recharge"]
				if rc.is_empty():
					box.add_child(_short_text(str(it["desc"]), nm, who, true))
				else:
					box.add_child(_card(it, who))
			else:
				box.add_child(_card(it, who))
		col.add_child(box)
	return UI.margin(col, 0, 16, 12) if col.get_child_count() > 0 else null


## The description (lore, gear and GM notes of a library creature) in short form with "more".
func _description() -> Control:
	var text := str(_model.get("description", "")).strip_edges()
	if text.is_empty():
		return null
	var title := StatBlockD.lbl(I18n.t("Description").to_upper(), 11, AppTheme.ACCENT, true)
	title.name = "Title"
	var box := UI.vbox([title, _short_text(text, "", str(_model["who"]), false, AppTheme.MUTED, 13)], 6)
	box.name = "Section_description"
	return UI.margin(box, 0, 16, 12)


## An action card: name, recharge chip, roll buttons; the short text below.
func _card(it: Dictionary, who: String) -> Control:
	var nm := str(it["name"])
	var title := StatBlockD.rich("[b][i]%s[/i][/b]" % nm.replace("[", "[lb]"), 14)
	title.name = "ActionName"
	title.selection_enabled = false
	var head := UI.hbox([title], 6)
	head.name = "Head"
	var rc: Dictionary = it["recharge"]
	if not rc.is_empty():
		var chip_btn := Button.new()
		chip_btn.name = "RechargeChip"
		chip_btn.focus_mode = Control.FOCUS_NONE
		chip_btn.add_theme_font_size_override("font_size", UI.s(11))
		chip_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		chip_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var roll_btn := _roll_button(I18n.t("d%d") % 6, false)
		roll_btn.name = "RechargeRoll"
		roll_btn.tooltip_text = I18n.t("Roll for recharge (%s)") % str(rc["text"])
		var state := {"min": int(rc["min"]), "text": str(rc["text"]), "ready": StatBlockD.initial_ready(_opts, nm), "chip": chip_btn, "roll": roll_btn, "compact": true}
		_recharge[nm] = state
		chip_btn.pressed.connect(func() -> void: set_recharge_ready(nm, not bool(_recharge[nm]["ready"])))
		roll_btn.pressed.connect(func() -> void: roll_recharge(nm))
		_refresh(state)
		head.add_child(chip_btn)
		head.add_child(roll_btn)
	for b: Dictionary in roll_buttons(str(it["desc"]), nm, who):
		var btn := _roll_button(str(b["text"]), bool(b["primary"]))
		btn.name = "Roll"
		var p: Dictionary = b["payload"]
		btn.set_meta("payload", p)
		btn.tooltip_text = DiceText.describe(p)
		btn.pressed.connect(func() -> void: StatBlockD.dispatch_roll(self, _opts, p, "signal"))
		head.add_child(btn)
	var body := UI.vbox([head], 2)
	if not str(it["desc"]).is_empty():
		body.add_child(_short_text(str(it["desc"]), nm, who, false, AppTheme.TEXT.lerp(AppTheme.MUTED, 0.25), 13))
	var p2 := PanelContainer.new()
	p2.name = "ActionCard"
	p2.set_meta("action", nm)
	p2.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10, AppTheme.BORDER, 1, 12, 8))
	p2.add_child(body)
	return p2


func _roll_button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = "Primary" if primary else ""
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", UI.s(12))
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b


func _refresh(state: Dictionary) -> void:
	StatBlockD.style_recharge(state["chip"], state["roll"], str(state["text"]), bool(state["ready"]), bool(state["compact"]))


## A short rules text with a "more" link when it was cut (the link shows the whole text, "less" the short one).
## with_name puts "Name." in front (traits; action cards show the name in their head).
func _short_text(text: String, action: String, who: String, with_name: bool, color: Color = Color(0, 0, 0, 0), px: float = 14.0) -> RichTextLabel:
	var st := short_text(text)
	var r := _text("", px, color)
	r.name = "Item"
	r.set_meta("action", action)
	_long[r.get_instance_id()] = {"full": text, "short": str(st["text"]), "cut": bool(st["cut"]), "expanded": false, "action": action, "who": who,
		"with_name": with_name and not action.is_empty()}
	_render_text(r)
	return r


func _render_text(r: RichTextLabel) -> void:
	var info: Dictionary = _long[r.get_instance_id()]
	var expanded := bool(info["expanded"])
	var bb := StatBlockD.text_bb(str(info["full"]) if expanded else str(info["short"]), _opts, str(info["action"]), str(info["who"]))
	if bool(info["with_name"]):
		bb = "[b][i]%s.[/i][/b] %s" % [str(info["action"]).replace("[", "[lb]"), bb]
	if bool(info["cut"]):
		bb += " [url=%s%d][color=#%s]%s[/color][/url]" % [MORE, r.get_instance_id(), AppTheme.INFO.to_html(false),
			I18n.t("less##text") if expanded else I18n.t("more##text")]
	r.text = bb


func _text(bb: String, px: float, color: Color = Color(0, 0, 0, 0)) -> RichTextLabel:
	var r := StatBlockD.rich(bb, px, color)
	r.meta_clicked.connect(_on_meta)
	_texts.append(r)
	return r


func _on_meta(meta: Variant) -> void:
	var s := str(meta)
	if s.begins_with(MORE):
		var id := int(s.substr(MORE.length()))
		if _long.has(id):
			_long[id]["expanded"] = not bool(_long[id]["expanded"])
			var obj := instance_from_id(id)
			if obj is RichTextLabel:
				_render_text(obj as RichTextLabel)
		return
	StatBlockD.handle_meta(self, _opts, meta, "signal")
