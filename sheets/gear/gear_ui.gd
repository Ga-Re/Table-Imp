class_name SheetGearUI
extends RefCounted
## Shared building blocks of the gear, magic and feature widgets and of the compendium add panel (sheets/gear, P10):
## roll buttons with the right-click menu (advantage, disadvantage, hidden, situational reminders, design 5.2), compendium
## name links that open the info card, badges, inline error lines and the display names of items.
##
## Everything here works on a SheetSession (or, for the add panel, on its draft context) and only reads lower layers.

const Norm := preload("res://compendium/compendium_normalize.gd")

## Situational targets that apply to every roll of a kind (shown in the roll menu next to the specific ones).
const SITUATIONAL_ALL := {"save": "save.all", "check": "check.all", "skill": "check.all", "attack": "attack"}


## Compendium system of a session's rules: the rule set's system, or the official id while its package is missing.
static func system_of(session: SheetSession) -> String:
	if session == null:
		return ""
	if session.rs != null:
		return session.rs.system
	return system_of_rules(str(SheetGearUI.sheet_of(session.doc).get("rules", "")))


## Compendium system of a rules id without a loaded rule set ("" for unknown package ids).
static func system_of_rules(rules_id: String) -> String:
	var rs := RuleSets.get_set(rules_id) if not rules_id.is_empty() else null
	if rs != null:
		return rs.system
	return rules_id if rules_id in RuleSets.OFFICIAL else ""

# ================================================================ rolls

## A button that rolls a sheet key (left click; Shift = advantage, Alt = disadvantage) and offers the roll menu on a right
## click. targets: situational targets (2.5) listed as reminders in the menu ("save.con", "attack" …).
static func roll_button(session: SheetSession, text: String, key: String, targets: Array = [], tip: String = "") -> Button:
	var b := UI.button(text, "", Callable(), "", tip if not tip.is_empty() else I18n.t("Roll (right click: more)"))
	b.set_meta("roll_key", key)
	b.pressed.connect(func() -> void:
		if session != null and not session.is_closed():
			session.roll(key, DiceTray.current_mods().merged({"live": true})))
	b.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			UI.context_menu(b, roll_menu(session, key, targets)))
	return b


## Items of the roll menu (UI.context_menu format): normal, advantage, disadvantage, hidden, then the situational rows of the
## targets – choosing one rolls with its advantage / disadvantage.
static func roll_menu(session: SheetSession, key: String, targets: Array = []) -> Array:
	var items: Array = [
		[I18n.t("Roll"), "dices", func() -> void: session.roll(key, {"live": true})],
		[I18n.t("Advantage"), "", func() -> void: session.roll(key, {"adv": true, "live": true})],
		[I18n.t("Disadvantage"), "", func() -> void: session.roll(key, {"dis": true, "live": true})],
		[I18n.t("Hidden roll"), "eye-off", func() -> void: session.roll(key, {"hidden": true, "live": true})],
	]
	var sit := situational(session, key, targets)
	if not sit.is_empty():
		items.append(null)
		for s: Dictionary in sit:
			var mods := {}
			if str(s["adv"]) == "adv":
				mods["adv"] = true
			elif str(s["adv"]) == "dis":
				mods["dis"] = true
			items.append([str(s["label"]), "", func() -> void: session.roll(key, mods.merged({"live": true}))])
	return items


## Situational reminders of a roll: [{label, adv, text}] from derived.situational for the targets and the kind's "all" target.
static func situational(session: SheetSession, key: String, targets: Array = []) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if session == null:
		return out
	var sit: Variant = session.derived.get("situational", {})
	if not (sit is Dictionary):
		return out
	var want: Array = targets.duplicate()
	var head := key.get_slice(".", 0)
	if SITUATIONAL_ALL.has(head) and not (SITUATIONAL_ALL[head] in want):
		want.append(SITUATIONAL_ALL[head])
	for t: Variant in want:
		for r: Variant in (sit as Dictionary).get(str(t), []):
			if not (r is Dictionary):
				continue
			var adv := str((r as Dictionary).get("adv", ""))
			var txt := RuleSet.localized((r as Dictionary).get("text", ""), "")
			if txt.is_empty():
				continue
			var lead := I18n.t("Advantage") if adv == "adv" else I18n.t("Disadvantage") if adv == "dis" else I18n.t("Note##rule")
			out.append({"label": "%s: %s" % [lead, txt], "adv": adv, "text": txt})
	return out

# ================================================================ texts and links

## A RichTextLabel for BBCode with app links (hover card, click = info window) and term links.
static func rich(bb: String, wrapped: bool = true) -> RichTextLabel:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.selection_enabled = false
	rt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wrapped else TextServer.AUTOWRAP_OFF
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.text = bb
	AppLinks.wire(rt)
	return rt


## The picture assigned to a compendium entry in the Compendium, as a small thumbnail before a row's name (animated
## ones play); null when the entry has none. The world of the character's campaign decides (else the global set).
static func entry_thumb(session: SheetSession, entry_id: String, px: float = 22.0) -> Control:
	if entry_id.is_empty():
		return null
	var wid := Conditions.world_of_campaign(session.campaign_id()) if session != null else ""
	var pic := CompArt.picture(entry_id, wid if not wid.is_empty() else "-")
	if pic.is_empty() or not Library.has_item(pic):
		return null
	var t := AnimThumb.make(px)
	t.name = "Picture"
	t.side = 64
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	t.show_asset(pic)
	return t


## BBCode of a name: a link to its compendium entry (info card) when there is one, else the escaped text.
static func link_bb(label: String, entry_id: String, bold: bool = false) -> String:
	var t := SheetWidget.esc(label)
	if bold:
		t = "[b]%s[/b]" % t
	if entry_id.is_empty():
		return t
	return "[url=%s]%s[/url]" % [AppLinks.href("cmp", entry_id), t]


## Markdown of a rules text (feature, trait, feat …) as BBCode with the term links of the sheet.
static func rules_bb(md: String, system: String) -> String:
	if md.strip_edges().is_empty():
		return ""
	var opts := {"place": "sheet"}
	if not system.is_empty():
		opts["system"] = system
	return TermLinker.markdown_bb(md, opts)


## A small pill with a text (reasons, states). tone: "" | "warn" | "info" | "ok".
static func badge(text: String, tone: String = "") -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = "Small"
	var c := AppTheme.MUTED
	match tone:
		"warn":
			c = AppTheme.WARNING
		"info":
			c = AppTheme.INFO
		"ok":
			c = AppTheme.SUCCESS
		"danger":
			c = AppTheme.DANGER
	l.add_theme_color_override("font_color", c)
	l.add_theme_stylebox_override("normal", AppTheme.pill(Color(c, 0.14), 9.0, Color(c, 0.5), 1.0))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	l.set_meta("badge", text)
	return l


## A muted line that shows the last refusal of an action (hidden while empty).
static func status_line() -> Label:
	var l := UI.muted("", true)
	l.add_theme_color_override("font_color", AppTheme.DANGER)
	l.visible = false
	l.set_meta("status", true)
	return l


## Shows the error of an action result in a status line; true when the action went through.
static func report(line: Label, res: Dictionary) -> bool:
	var ok := bool(res.get("ok", false))
	if line != null and is_instance_valid(line):
		line.text = "" if ok else str(res.get("error", ""))
		line.visible = not line.text.is_empty()
	return ok


## A heading inside a widget (group of a list).
static func group_title(text: String) -> Label:
	var l := UI.label(text, "Bold")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


## A muted, wrapping detail line ("" → hidden).
static func detail(text: String) -> Label:
	var l := UI.muted(text, true)
	l.theme_type_variation = "Small"
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.visible = not text.is_empty()
	return l

# ================================================================ names

## Display name of a sheet item: its own name, else "<base> +N" for variant items, else the rules/compendium name.
static func item_name(session: SheetSession, item: Dictionary) -> String:
	var own := str(item.get("name", "")).strip_edges()
	if not own.is_empty():
		return own
	var ref := str(item.get("ref", ""))
	var plus := Store.i(item.get("plus", 0))
	var base := str(item.get("base", ""))
	if ref.begins_with("magic_item:") and plus > 0 and not base.is_empty():
		return "%s +%d" % [ref_name(session, base), plus]
	return ref_name(session, ref)


## Display name of an item / magic item reference ("item:longsword", "magic_item:ring-of-protection", or a bare slug).
static func ref_name(session: SheetSession, ref: String) -> String:
	if ref.is_empty():
		return ""
	if ref.begins_with("magic_item:"):
		return session.name_of("magic_item", ref.substr(11)) if session != null else RuleSet.pretty(ref)
	var slug := ref.trim_prefix("item:")
	return session.name_of("item", slug) if session != null else RuleSet.pretty(slug)


## Compendium entry id of an item reference ("" when no source has it).
static func item_entry(system: String, ref: String) -> String:
	if system.is_empty() or ref.is_empty():
		return ""
	if ref.begins_with("magic_item:"):
		return RulesRefs.entry_id(system, "magic_item", ref.substr(11))
	return RulesRefs.entry_id(system, "item", ref.trim_prefix("item:"))


## The sheet item with this uid ({} if none).
static func item_by_uid(session: SheetSession, uid: String) -> Dictionary:
	for it: Variant in SheetGearUI.sheet_of(session.doc).get("items", []):
		if it is Dictionary and str((it as Dictionary).get("uid", "")) == uid:
			return it
	return {}


## derived.items row of a uid ({} if none).
static func item_state(session: SheetSession, uid: String) -> Dictionary:
	for it: Variant in session.derived.get("items", []):
		if it is Dictionary and str((it as Dictionary).get("uid", "")) == uid:
			return it
	return {}


## "+5" / "-1".
static func signed(v: int) -> String:
	return "+%d" % v if v >= 0 else "%d" % v


## Coins of a cost in copper: "15 GP", "5 SP", "2 CP" (largest exact unit).
static func cost_text(cp: int) -> String:
	if cp <= 0:
		return ""
	if cp % 100 == 0:
		return I18n.t("%s GP") % str(cp / 100)
	if cp % 10 == 0:
		return I18n.t("%s SP") % str(cp / 10)
	return I18n.t("%s CP") % str(cp)


## Weight in lb with one decimal when needed, or as the world of the campaign shows it.
static func weight_text(lb: float, cid: String = "", players: bool = false) -> String:
	if lb <= 0.0:
		return ""
	if Measures.changes(cid, "weight", players):
		return Measures.text(cid, "weight", lb, false, players)
	var t := str(int(lb)) if is_equal_approx(lb, roundf(lb)) else "%.1f" % lb
	return I18n.t("%s lb") % t


## A weapon range [normal, long] in feet as text in the campaign's unit.
static func range_text(session: SheetSession, rng: Variant) -> String:
	if not (rng is Array) or (rng as Array).is_empty():
		return ""
	var a: Array = rng
	var n := Store.i(a[0])
	var orig := ("%d/%d ft" % [n, Store.i(a[1])]) if a.size() > 1 else ("%d ft" % n)
	var cid := session.campaign_id() if session != null else ""
	return CampaignUnits.text(cid, n / CampaignUnits.FT_PER_CELL, orig, "sheet")


## Localized damage type name of the rules data ("slashing" → "Hieb").
static func damage_name(session: SheetSession, t: String) -> String:
	if t.is_empty():
		return ""
	if session != null and session.rs != null:
		return session.rs.name_of("damage", t)
	return RuleSet.pretty(t)

# ================================================================ pips and folds

## A row of use pips (filled = used). on_click(delta): +1 use, -1 regain. Disabled when not editable.
static func pips(mx: int, used: int, enabled: bool, on_click: Callable) -> HFlowContainer:
	var f := UI.flow([], 2)
	f.set_meta("pips", true)
	for i in mx:
		var spent := i < used
		var b := Button.new()
		b.flat = true
		b.focus_mode = Control.FOCUS_NONE
		b.icon = UI.check_icon("on" if spent else "off", not enabled, 16.0)
		b.tooltip_text = I18n.t("Used – click to regain") if spent else I18n.t("Free – click to use")
		b.disabled = not enabled
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.set_meta("pip", i)
		b.pressed.connect(func() -> void: on_click.call(-1 if spent else 1))
		f.add_child(b)
	return f


## Header button that shows / hides a body control (chevron). open: start state; on_toggle(open) remembers it.
static func fold_button(body: Control, open: bool, on_toggle: Callable = Callable()) -> Button:
	var b := UI.icon_button("chevron-down" if open else "chevron-right", I18n.t("Show text"), Callable(), 16)
	body.visible = open
	b.pressed.connect(func() -> void:
		body.visible = not body.visible
		b.icon = UI.icon("chevron-down" if body.visible else "chevron-right", 16)
		if on_toggle.is_valid():
			on_toggle.call(body.visible))
	return b


## "Short rest" / "Long rest" label of a reset key.
static func reset_text(reset: String) -> String:
	match reset:
		"short":
			return I18n.t("Short rest")
		"short_one":
			return I18n.t("Short rest (one use)")
		"long":
			return I18n.t("Long rest")
	return reset


## Rarity slug of the rules data ("very-rare") as text; "" for unknown values ("varies").
static func rarity_text(r: String) -> String:
	match r:
		"common":
			return I18n.t("Common##rarity")
		"uncommon":
			return I18n.t("Uncommon")
		"rare":
			return I18n.t("Rare")
		"very-rare":
			return I18n.t("Very rare")
		"legendary":
			return I18n.t("Legendary")
		"artifact":
			return I18n.t("Artifact")
	return ""


## doc.sheet as stored ({} without one) – read-only access without SheetDoc.sheet()'s fill and normalize.
static func sheet_of(doc: Dictionary) -> Dictionary:
	var sh: Variant = doc.get("sheet")
	return sh if sh is Dictionary else {}
