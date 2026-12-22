class_name EnemyRender
extends RefCounted
## BBCode stat block of a Model.creature() document (custom enemies), in the same look as the
## compendium's monster stat block (value tiles, ability row, fact lines, sections). Compendium
## monsters are rendered with the compendium's own renderer (see compendium/compendium_view.gd).
## Descriptions are Markdown. Pure static.

const KIND_HEADINGS := [["action", "Actions"], ["bonus", "Bonus actions"], ["reaction", "Reactions"], ["legendary", "Legendary actions"]]
const ABILITIES := [["str", "STR##ability"], ["dex", "DEX"], ["con", "CON"], ["int", "INT"], ["wis", "WIS"], ["cha", "CHA"]]


static var _fonts: Dictionary = {}


## RichTextLabel for stat blocks / Markdown with real bold and italic faces. The theme's SystemFont
## weight flags are not honoured by the macOS font lookup (same workaround as the compendium view).
static func rich_label() -> RichTextLabel:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.selection_enabled = true
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rt.meta_clicked.connect(func(m: Variant) -> void: DiceTray.handle_meta(m))   # dice (wave 7): roll links
	# the faces are built from the control's own default font once it is in the themed tree
	rt.tree_entered.connect(func() -> void: _apply_fonts(rt), CONNECT_ONE_SHOT)
	return rt


static func _apply_fonts(rt: RichTextLabel) -> void:
	if _fonts.is_empty():
		var base: Font = rt.get_theme_default_font()
		var slant := Transform2D(Vector2(1.0, 0.0), Vector2(0.2, 1.0), Vector2.ZERO)
		var bold := FontVariation.new()
		bold.base_font = base
		bold.variation_embolden = 0.55
		var italic := FontVariation.new()
		italic.base_font = base
		italic.variation_transform = slant
		var bold_italic := FontVariation.new()
		bold_italic.base_font = base
		bold_italic.variation_embolden = 0.55
		bold_italic.variation_transform = slant
		_fonts = {"bold_font": bold, "italics_font": italic, "bold_italics_font": bold_italic}
	for k: String in _fonts:
		rt.add_theme_font_override(k, _fonts[k])


## Button that opens a PopupMenu below itself (styled like the other buttons; MenuButton is flat in
## this theme). The menu: b.get_meta("popup") as PopupMenu.
static func popup_button(text: String, icon_name: String = "", tooltip: String = "") -> Button:
	var b := UI.button(text, icon_name, Callable(), "", tooltip)
	var pm := PopupMenu.new()
	b.add_child(pm)
	b.set_meta("popup", pm)
	b.pressed.connect(func() -> void:
		pm.reset_size()
		var pos := Vector2i(b.get_screen_position() + Vector2(0, b.size.y + UI.s(2)))
		pm.popup(Rect2i(pos, Vector2i(int(b.size.x), 0))))
	return b


static func _hex(c: Color) -> String:
	return "#" + c.to_html(false)


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


static func signed(n: int) -> String:
	return ("+%d" % n) if n >= 0 else ("−%d" % -n)


static func mod(score: int) -> int:
	return int(floor((score - 10) / 2.0))


static func _tile(caption: String, value: String, detail: String = "") -> String:
	var k := UI.scale
	var s := "[cell bg=%s padding=%d,%d,%d,%d][center][font_size=%d][color=%s]%s[/color][/font_size]\n[font_size=%d][b]%s[/b][/font_size]" % [
		_hex(AppTheme.SURFACE3), int(8 * k), int(6 * k), int(8 * k), int(6 * k),
		int(11 * k), _hex(AppTheme.MUTED), caption.to_upper(), int(20 * k), _esc(value)]
	if not detail.is_empty():
		s += "\n[font_size=%d][color=%s]%s[/color][/font_size]" % [int(12 * k), _hex(AppTheme.MUTED), _esc(detail)]
	return s + "[/center][/cell]"


static func _fact(lines: PackedStringArray, label: String, value: String) -> void:
	var t := value.replace("\n", " ").strip_edges()
	if not t.is_empty():
		lines.append("[color=%s][b]%s[/b][/color]  %s" % [_hex(AppTheme.ACCENT), label, _esc(t)])


static func _section(lines: PackedStringArray, title: String) -> void:
	lines.append("")
	lines.append("[font_size=%d][color=%s][b]%s[/b][/color][/font_size]" % [int(17 * UI.scale), _hex(AppTheme.ACCENT), title])
	lines.append("[hr width=100%% height=%d color=%s]" % [maxi(1, int(round(UI.scale))), _hex(AppTheme.ACCENT_DIM)])


static func _named(lines: PackedStringArray, el: Dictionary, first: bool, who: String = "") -> void:
	var name := str(el.get("name", "")).strip_edges().trim_suffix(".")
	var desc := Markdown.to_bbcode(str(el.get("desc", "")).strip_edges())
	if not first:
		lines.append("[font_size=%d] [/font_size]" % int(5 * UI.scale))
	if name.is_empty():
		lines.append(DiceText.linkify(desc, "", who))   # dice (wave 7): clickable rolls
	else:
		lines.append(DiceText.linkify(("[b][i]%s.[/i][/b] %s" % [_esc(name), desc]).strip_edges(), name, who))


## "Medium Humanoid (Goblinoid), neutral evil"
static func kind_line(doc: Dictionary) -> String:
	var parts := PackedStringArray()
	var size := EnemyDB.size_key(str(doc.get("size", "")))
	var st := EnemyDB.size_label(size) if not size.is_empty() else str(doc.get("size", ""))
	var t := str(doc.get("type", "")).strip_edges()
	if not t.is_empty():
		st = (st + " " + t).strip_edges()
	if not st.is_empty():
		parts.append(st)
	if not str(doc.get("alignment", "")).is_empty():
		parts.append(str(doc["alignment"]))
	return ", ".join(parts)


static func bbcode(doc: Dictionary) -> String:
	if doc.is_empty():
		return ""
	var k := UI.scale
	var lines := PackedStringArray()
	var kl := kind_line(doc)
	if not kl.is_empty():
		lines.append("[i][color=%s]%s[/color][/i]" % [_hex(AppTheme.MUTED), _esc(kl)])
		lines.append("[font_size=%d] [/font_size]" % int(4 * k))
	var tiles := PackedStringArray()
	tiles.append(_tile(I18n.t("Armor Class"), str(Store.i(doc.get("ac", 10)))))
	tiles.append(_tile(I18n.t("Hit Points"), str(Store.i(doc.get("hp", 0))), str(doc.get("hit_dice", ""))))
	var who := str(doc.get("name", ""))
	# dice (wave 7): the initiative tile rolls initiative
	tiles.append(DiceText.link_cell(_tile(I18n.t("Initiative"), signed(Store.i(doc.get("init_bonus", 0)))), {"k": "init", "b": Store.i(doc.get("init_bonus", 0)), "w": who}))
	var cr := str(doc.get("cr", ""))
	if not cr.is_empty():
		var xp := Store.i(doc.get("xp", 0))
		if xp <= 0:
			xp = EnemyDB.cr_xp(cr)
		tiles.append(_tile(I18n.t("Challenge"), I18n.t("CR %s") % cr, I18n.t("%d XP") % xp))
	lines.append("[table=%d]%s[/table]" % [tiles.size(), "".join(tiles)])
	var cells := PackedStringArray()
	var ab: Dictionary = doc.get("abilities", {}) if doc.get("abilities") is Dictionary else {}
	for a: Array in ABILITIES:
		var score := Store.i(ab.get(a[0], 10), 10)
		cells.append(DiceText.link_cell("[cell bg=%s padding=%d,%d,%d,%d][center][font_size=%d][color=%s][b]%s[/b][/color][/font_size]\n[font_size=%d]%d[/font_size] [color=%s](%s)[/color][/center][/cell]" % [
			_hex(AppTheme.SURFACE), int(4 * k), int(5 * k), int(4 * k), int(5 * k),
			int(12 * k), _hex(AppTheme.ACCENT), I18n.t(str(a[1])), int(16 * k), score, _hex(AppTheme.MUTED), signed(mod(score))],
			{"k": "check", "b": mod(score), "ab": a[0], "w": who}))   # dice (wave 7)
	lines.append("[table=6]%s[/table]" % "".join(cells))
	lines.append("[font_size=%d] [/font_size]" % int(4 * k))
	_fact(lines, I18n.t("Speed##creature"), str(doc.get("speed", "")))
	var nf := lines.size()
	_fact(lines, I18n.t("Saving throws"), str(doc.get("saves", "")))
	if lines.size() > nf:   # dice (wave 7): "Dex +4" rolls the save
		lines[nf] = DiceText.link_bonuses(lines[nf], "save", who)
	nf = lines.size()
	_fact(lines, I18n.t("Skills"), str(doc.get("skills", "")))
	if lines.size() > nf:
		lines[nf] = DiceText.link_bonuses(lines[nf], "check", who)
	_fact(lines, I18n.t("Vulnerabilities"), str(doc.get("vulnerabilities", "")))
	_fact(lines, I18n.t("Resistances"), str(doc.get("resistances", "")))
	_fact(lines, I18n.t("Immunities"), str(doc.get("immunities", "")))
	_fact(lines, I18n.t("Condition immunities"), str(doc.get("condition_immunities", "")))
	_fact(lines, I18n.t("Senses"), str(doc.get("senses", "")))
	var langs := str(doc.get("languages", ""))
	_fact(lines, I18n.t("Languages"), langs if not langs.is_empty() else "—")
	var envs: Array = doc.get("environments", []) if doc.get("environments") is Array else []
	if not envs.is_empty():
		var names := PackedStringArray()
		for e: Variant in envs:
			names.append(EnemyDB.env_label(str(e)))
		_fact(lines, I18n.t("Environments"), ", ".join(names))
	var traits: Variant = doc.get("traits", [])
	if traits is Array and not (traits as Array).is_empty():
		_section(lines, I18n.t("Traits"))
		var first := true
		for t: Variant in traits:
			if t is Dictionary:
				_named(lines, t, first, who)
				first = false
	var actions: Variant = doc.get("actions", [])
	if actions is Array:
		for kh: Array in KIND_HEADINGS:
			var first := true
			for a: Variant in actions:
				if not (a is Dictionary) or str(a.get("kind", "action")) != kh[0]:
					continue
				if first:
					_section(lines, I18n.t(str(kh[1])))
					if kh[0] == "legendary" and not str(doc.get("legendary_intro", "")).strip_edges().is_empty():
						lines.append(Markdown.to_bbcode(str(doc["legendary_intro"]).strip_edges()))
						lines.append("[font_size=%d] [/font_size]" % int(5 * k))
				_named(lines, a, first, who)
				first = false
	var notes := str(doc.get("notes", "")).strip_edges()
	if not notes.is_empty():
		_section(lines, I18n.t("Notes"))
		lines.append(Markdown.to_bbcode(notes))
	return "\n".join(lines)
