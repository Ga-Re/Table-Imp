class_name SheetStatKit
extends RefCounted
## Shared building blocks of the stats & identity widgets (sheets/stats, design 5.2): roll buttons with the right-click menu
## (advantage, disadvantage, hidden, situational reminders of the rules), deviation markers of overrides (1.4), value fields
## that are labels with a "parts" tooltip while the rules helper is on and SpinBoxes with "↺ rule value" in free mode,
## and the display names of skills, sizes and other game terms (rules data names when a rule set is loaded).
##
## Everything is static and works on a SheetWidget (its session, place and editable()). Only containers are used, so
## nothing overlaps; sizes go through UI.s.

const ORANGE_DOT := "●"
## Skill slug -> English label (used when no rule set is loaded; otherwise the rules data names, 3.4).
const SKILL_LABELS := {"acrobatics": "Acrobatics##skill", "animal-handling": "Animal Handling##skill", "arcana": "Arcana##skill",
	"athletics": "Athletics##skill", "deception": "Deception##skill", "history": "History##skill", "insight": "Insight##skill",
	"intimidation": "Intimidation##skill", "investigation": "Investigation##skill", "medicine": "Medicine##skill",
	"nature": "Nature##skill", "perception": "Perception##skill", "performance": "Performance##skill",
	"persuasion": "Persuasion##skill", "religion": "Religion##skill", "sleight-of-hand": "Sleight of Hand##skill",
	"stealth": "Stealth##skill", "survival": "Survival##skill"}
## Creature sizes (key -> English label) for sheets without a rule set.
const SIZE_LABELS := {"tiny": "Tiny##size", "small": "Small##size", "medium": "Medium##size", "large": "Large##size",
	"huge": "Huge##size", "gargantuan": "Gargantuan##size"}
const SIZES: Array[String] = ["tiny", "small", "medium", "large", "huge", "gargantuan"]

# ================================================================ state

## May the widget change rules values (free mode, not a preview)? While the rules helper is on – also when its rules
## package is missing (3.6) – derived values are read-only.
static func free_edit(w: SheetWidget) -> bool:
	return w.editable() and not w.session.strict()


## "ok" | "missing" | "none" (no rule set).
static func rules_state(s: SheetSession) -> String:
	return str(s.derived.get("rules_state", "none"))


## Effective value of an override key ("ac", "ability.str", "skill.stealth" …): overrides applied, else the computed value.
static func eff(s: SheetSession, key: String) -> Variant:
	var e: Variant = s.derived.get("eff")
	if e is Dictionary and (e as Dictionary).has(key):
		return e[key]
	return SheetDoc.computed(s.derived, key)


static func eff_int(s: SheetSession, key: String, fallback: int = 0) -> int:
	var v: Variant = eff(s, key)
	return Store.i(v, fallback) if v != null else fallback


## The override record of a key, or {}.
static func override_of(s: SheetSession, key: String) -> Dictionary:
	var ov: Variant = SheetDoc.dig(s.doc, ["sheet", "overrides", key])
	return ov if ov is Dictionary else {}


static func signed(n: int) -> String:
	return "%+d" % n


static func dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func arr(v: Variant) -> Array:
	return v if v is Array else []

# ================================================================ names

## Display name of a skill: the rules data name, else the built-in label.
static func skill_name(s: SheetSession, slug: String) -> String:
	if s != null and s.rs != null:
		return s.name_of("skill", slug)
	if SKILL_LABELS.has(slug):
		return I18n.t(str(SKILL_LABELS[slug]))
	return RuleSet.pretty(slug)


## Display name of a creature size key ("medium").
static func size_name(s: SheetSession, key: String) -> String:
	if key.is_empty():
		return ""
	if s != null and s.rs != null:
		return s.name_of("size", key)
	if SIZE_LABELS.has(key):
		return I18n.t(str(SIZE_LABELS[key]))
	return key


## Readable name of a "parts" source ("item:chain-mail", "background:soldier", "pb", "con" …).
static func src_label(s: SheetSession, src: String) -> String:
	match src:
		"base":
			return I18n.t("Base value")
		"mod":
			return I18n.t("Modifier")
		"pb":
			return I18n.t("Proficiency bonus")
		"half_prof":
			return I18n.t("Half proficiency")
		"armor":
			return I18n.t("Armor")
		"dex":
			return SheetDoc.ability_name("dex")
		"species":
			var sp := str(SheetDoc.dig(s.derived, ["species_text"]) if s != null else "")
			return sp if not sp.is_empty() and sp != "<null>" else I18n.t("Species")
		"armor_str":
			return I18n.t("Armor too heavy (Strength)")
		"levels":
			return I18n.t("Hit dice")
		"class":
			return I18n.t("Class")
	if src in SheetDoc.ABILITIES:
		return SheetDoc.ability_name(src)
	if src.contains(":"):
		var kind := src.get_slice(":", 0)
		var slug := src.substr(kind.length() + 1)
		match kind:
			"level":
				return I18n.t("Level %s") % slug
			"exhaustion":
				return PeopleUtil.condition_label("Exhaustion")
			"item", "magic_item", "species", "lineage", "background", "feat", "feature", "trait", "class", "subclass", "spell":
				var n := s.name_of(kind, slug.get_slice(":", 0)) if s != null else ""
				return n if not n.is_empty() else RuleSet.pretty(slug)
		return RuleSet.pretty(slug)
	return RuleSet.pretty(src)


## "Armor class 18 = Chain mail 16 + Shield 2" from Derived parts; "" when there are none.
static func parts_text(s: SheetSession, title: String, value: Variant, parts: Variant) -> String:
	var list := arr(parts)
	if list.is_empty():
		return ""
	var bits := PackedStringArray()
	for p: Variant in list:
		if not (p is Dictionary):
			continue
		var v := Store.i((p as Dictionary).get("v", 0))
		var n := src_label(s, str((p as Dictionary).get("src", "")))
		if bits.is_empty():
			bits.append("%s %d" % [n, v])
		else:
			bits.append(("+ %s %d" if v >= 0 else "− %s %d") % [n, absi(v)])
	return "%s %s = %s" % [title, fmt(value), " ".join(bits)]


## A value for display: ints without decimals, null as "—".
static func fmt(v: Variant) -> String:
	if v == null:
		return "—"
	if v is float and is_equal_approx(v, roundf(v)):
		return str(int(v))
	return str(v)

# ================================================================ markers (1.4)

## Tooltip of the deviation marker of an override key; "" when the effective value equals the rule value (or the rules
## cannot be computed: no rule set, rules package missing).
static func marker_text(s: SheetSession, key: String) -> String:
	if s == null or rules_state(s) != "ok":
		return ""
	var o := override_of(s, key)
	if o.is_empty():
		return ""
	var r: Variant = SheetDoc.computed(s.derived, key)
	if r == null:
		return ""
	var e: Variant = eff(s, key)
	var rule: Variant = o.get("rule")
	var origin := str(o.get("origin", "manual"))
	var moved := origin == "manual" and rule != null and not SheetDoc.same(rule, r)
	if SheetDoc.same(e, r) and not moved:
		return ""
	var why := ""
	if str(o.get("mode", "pin")) == "offset":
		var diff := Store.i(o.get("value", 0)) - Store.i(rule, 0)
		why = (I18n.t("changed outside the sheet, offset %s") if origin == "foreign" else I18n.t("imported, offset %s")) % signed(diff)
	elif bool(o.get("default", false)):
		why = I18n.t("old default value, probably never entered")
	else:
		match origin:
			"import":
				why = I18n.t("imported")
			"foreign":
				why = I18n.t("changed outside the sheet")
			_:
				why = I18n.t("typed in")
	var text := I18n.t("Rule value %s · Own value %s") % [fmt(r), fmt(e)] + " (" + why + ")"
	if moved:
		text = I18n.t("Rule value changed: %s → %s") % [fmt(rule), fmt(r)] + "\n" + text
	return text


## The orange deviation dot of an override key (tooltip = marker_text), or null. Right click: use the rule value / keep
## the own value (free mode).
static func marker(w: SheetWidget, key: String) -> Control:
	var text := marker_text(w.session, key)
	if text.is_empty():
		return null
	var l := UI.label(ORANGE_DOT, "Small")
	l.name = "Marker"
	l.add_theme_color_override("font_color", AppTheme.WARNING)
	l.tooltip_text = text
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.set_meta("marker_key", key)
	if w.editable():
		l.gui_input.connect(func(e: InputEvent) -> void:
			var mb := e as InputEventMouseButton
			if mb != null and mb.pressed and mb.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_LEFT]:
				UI.context_menu(l, marker_menu(w, key)))
	return l


## Menu rows of a marker: [label, icon, Callable].
static func marker_menu(w: SheetWidget, key: String) -> Array:
	var s := w.session
	var items: Array = [[I18n.t("Use the rule value"), "rotate-ccw", func() -> void: _report(s.set_value(key, null))]]
	var o := override_of(s, key)
	if free_edit(w) and not o.is_empty() and o.get("value") != null:
		var v: Variant = o["value"]
		items.append([I18n.t("Keep own value"), "check", func() -> void: _report(s.set_value(key, v))])
	return items

# ================================================================ value fields

## A rules value: read-only label (helper on, preview) with the parts tooltip, or – in free mode – a SpinBox writing an
## override plus a "↺" button while one exists. Always followed by the deviation marker. opts: min, max, step, suffix,
## width, tip (extra tooltip), big (bool), shown (Callable(value) -> String for the label), set (Callable(int) -> Dictionary
## instead of set_value(key, …)).
static func value_field(w: SheetWidget, key: String, title: String, parts: Variant, opts: Dictionary = {}) -> HBoxContainer:
	var s := w.session
	var v: Variant = eff(s, key)
	var row := UI.hbox([], 4)
	row.name = "Value_" + key.replace(".", "_")
	row.set_meta("value_key", key)
	var tip := parts_text(s, title, v, parts)
	if not str(opts.get("tip", "")).is_empty():
		tip = (tip + "\n" if not tip.is_empty() else "") + str(opts["tip"])
	if free_edit(w):
		var sp := UI.spin(float(opts.get("min", -99)), float(opts.get("max", 999)), float(opts.get("step", 1)), float(Store.i(v, 0)),
			Callable(), str(opts.get("suffix", "")))
		sp.name = "Spin"
		sp.custom_minimum_size.x = UI.s(float(opts.get("width", 76)))
		sp.tooltip_text = tip
		var setter: Callable = opts.get("set", Callable())
		sp.value_changed.connect(func(nv: float) -> void:
			if v == null or int(nv) != Store.i(v, 0):
				_report(setter.call(int(nv)) if setter.is_valid() else s.set_value(key, int(nv))))
		row.add_child(sp)
		if not override_of(s, key).is_empty():
			var reset := UI.icon_button("rotate-ccw", I18n.t("Back to the rule value"), func() -> void: _report(s.set_value(key, null)), 14)
			reset.name = "Reset"
			row.add_child(reset)
	else:
		var shown: Callable = opts.get("shown", Callable())
		var text := str(shown.call(v)) if shown.is_valid() and v != null else fmt(v)
		var l := UI.label(text, "H2" if bool(opts.get("big", false)) else "")
		l.name = "Label"
		l.tooltip_text = tip
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		row.add_child(l)
	var m := marker(w, key)
	if m != null:
		row.add_child(m)
	return row


## A small caption that never cuts a word: it wraps at spaces and is at least as wide as its longest word (the box
## around it grows instead; German terms such as "Rüstungsklasse" are long single words).
static func caption(title: String, variation: String = "Small") -> Label:
	var cap := UI.label(title, variation)
	cap.name = "Caption"
	cap.autowrap_mode = TextServer.AUTOWRAP_WORD
	cap.tooltip_text = title
	fit_words(cap)
	return cap


## Keeps the minimum width of a wrapping label at its longest word (again whenever the theme changes, e.g. on entering the
## tree or a design change). The label must wrap at words (AUTOWRAP_WORD).
static func fit_words(l: Label) -> void:
	var fit := func() -> void:
		if is_instance_valid(l):
			l.custom_minimum_size.x = ceilf(word_width(l)) + 1.0
	l.theme_changed.connect(fit)
	fit.call()


## The width a wrapping caption needs at least (its longest word); 0 before it has a font.
static func word_width(l: Label) -> float:
	var font := l.get_theme_font("font")
	if font == null:
		return 0.0
	var w := 0.0
	for word: String in l.text.split(" ", false):
		w = maxf(w, font.get_string_size(word.to_upper() if l.uppercase else word, HORIZONTAL_ALIGNMENT_LEFT, -1,
			l.get_theme_font_size("font_size")).x)
	return w


## A small caption above a control.
static func field(title: String, control: Control, min_w: float = 0.0) -> VBoxContainer:
	var cap := caption(title)
	var v := UI.vbox([cap, control], 3)
	if min_w > 0.0:
		v.custom_minimum_size.x = UI.s(min_w)
	return v


## A tile of the combat strip: caption + value, on an inset panel. The caption wraps (two lines for "Passive
## Wahrnehmung") and the tile grows to its longest word – never "Rüstungskl…".
static func tile(title: String, content: Control, tip: String = "") -> PanelContainer:
	var cap := caption(title)
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var p := UI.panel(UI.vbox([cap, content], 2), "Inset")
	p.custom_minimum_size.x = UI.s(92)
	p.tooltip_text = tip
	return p


## A line edit that commits on Enter, when the focus leaves, and after a short pause in typing (never on every key).
static func line(text: String, placeholder: String, commit: Callable, read_only: bool = false) -> LineEdit:
	var e := UI.line_edit(placeholder, text)
	e.editable = not read_only
	var last := {"t": text}
	var push := func(txt: String) -> void:
		if txt != str(last["t"]):
			last["t"] = txt
			commit.call(txt)
	e.text_submitted.connect(push)
	e.focus_exited.connect(func() -> void: push.call(e.text))
	var t := idle_commit(e, func() -> void: push.call(e.text))
	e.text_changed.connect(func(_t: String) -> void:
		if t.is_inside_tree():
			t.start())
	return e


## Adds a one-shot timer (0.8 s) to `c` (meta "idle_timer") that calls `fn` when it times out.
static func idle_commit(c: Control, fn: Callable, delay: float = 0.8) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = delay
	t.timeout.connect(fn)
	c.add_child(t, false, Node.INTERNAL_MODE_BACK)
	c.set_meta("idle_timer", t)
	return t

# ================================================================ rolls (5.2)

## The roll keys whose situational rows (2.5) concern `key`.
static func situational_targets(s: SheetSession, key: String) -> Array[String]:
	var out: Array[String] = [key]
	var head := key.get_slice(".", 0)
	var rest := key.substr(head.length() + 1)
	match head:
		"save":
			out.append_array(["save.all", "save"])
		"check":
			out.append_array(["check.all", "check"])
		"skill":
			var ab := str(SheetDoc.dig(s.derived, ["skills", rest, "ability"]))
			if ab in SheetDoc.ABILITIES:
				out.append("check." + ab)
			out.append_array(["check.all", "check"])
		"init":
			out.append_array(["check.dex", "check.all", "check"])
		"attack":
			out.append_array(["attack.weapon", "attack"])
	return out


## Situational rows of the rules for a roll key: [{src, text, adv}], shown next to the value and offered in the roll menu,
## never added (2.5).
static func situational(s: SheetSession, key: String) -> Array:
	var sit := dict(s.derived.get("situational"))
	var out: Array = []
	for t: String in situational_targets(s, key):
		for r: Variant in arr(sit.get(t)):
			if r is Dictionary and not str((r as Dictionary).get("text", "")).is_empty():
				out.append(r)
	return out


## Tooltip lines of situational rows ("Advantage: …").
static func situational_text(rows: Array) -> String:
	var lines := PackedStringArray()
	for r: Variant in rows:
		lines.append(sit_line(r))
	return "\n".join(lines)


## A small reminder mark (tooltip = the situational rows) or null.
static func situational_mark(s: SheetSession, key: String) -> Control:
	var rows := situational(s, key)
	if rows.is_empty():
		return null
	var r := UI.icon_rect("info", 14, AppTheme.INFO)
	r.name = "Situational"
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	r.tooltip_text = situational_text(rows)
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return r


## A roll button: left click rolls (Shift = advantage, Alt = disadvantage), right click opens the roll menu with
## advantage / disadvantage / hidden and the situational reminders. Disabled in previews.
static func roll_button(w: SheetWidget, key: String, text: String, tip: String = "") -> Button:
	var b := UI.button(text, "", Callable(), "", tip)
	b.name = "Roll_" + key.replace(".", "_").replace(":", "_")
	b.set_meta("roll_key", key)
	var rows := situational(w.session, key)
	if not rows.is_empty():
		b.tooltip_text = (tip + "\n" if not tip.is_empty() else "") + situational_text(rows)
	b.disabled = not w.editable()
	b.pressed.connect(func() -> void: do_roll(w.session, key, DiceTray.current_mods().merged({"live": true})))
	b.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT and w.editable():
			UI.context_menu(b, roll_menu(w.session, key) + own_value_menu(w, key)))
	return b


## Free mode: "Own value…" / "Back to the rule value" rows for an overridable roll value (saves, skills).
static func own_value_menu(w: SheetWidget, key: String) -> Array:
	if not free_edit(w) or not SheetDoc.is_overridable(key):
		return []
	var s := w.session
	var items: Array = [null, [I18n.t("Own value …"), "square-pen", func() -> void:
		UI.prompt(w, I18n.t("Own value"), SheetDoc.label(key, func(sk: String) -> String: return skill_name(s, sk)),
			str(eff_int(s, key)), func(t: String) -> void:
				if t.strip_edges().is_valid_int():
					_report(s.set_value(key, t.strip_edges().to_int())))]]
	if not override_of(s, key).is_empty():
		items.append([I18n.t("Back to the rule value"), "rotate-ccw", func() -> void: _report(s.set_value(key, null))])
	return items


## Menu rows of the roll menu: [label, icon, Callable] (null = separator).
static func roll_menu(s: SheetSession, key: String) -> Array:
	var items: Array = [
		[I18n.t("Advantage"), "", func() -> void: do_roll(s, key, {"adv": true, "live": true})],
		[I18n.t("Disadvantage"), "", func() -> void: do_roll(s, key, {"dis": true, "live": true})],
		[I18n.t("Hidden roll"), "eye-off", func() -> void: do_roll(s, key, {"hidden": true, "live": true})],
	]
	var rows := situational(s, key)
	if not rows.is_empty():
		items.append(null)
		for r: Variant in rows:
			var adv := str((r as Dictionary).get("adv", ""))
			var mods := {"adv": true} if adv == "adv" else ({"dis": true} if adv == "dis" else {})
			items.append([sit_line(r), "info", func() -> void: do_roll(s, key, mods.merged({"live": true}))])
	return items


## Rolls through the session (dice tray, history, log, TV). Errors become a toast.
static func do_roll(s: SheetSession, key: String, mods: Dictionary = {}) -> Dictionary:
	if s == null or s.is_closed():
		return {"ok": false}
	var m := {"adv": bool(mods.get("adv", false)), "dis": bool(mods.get("dis", false)), "hidden": bool(mods.get("hidden", false))}
	for k: String in ["seed", "open", "visibility", "live"]:
		if mods.has(k):
			m[k] = mods[k]
	var r := s.roll(key, m)
	if not bool(r.get("ok", false)) and not str(r.get("error", "")).is_empty():
		App.toast(str(r["error"]), "warning")
	return r


static func sit_line(r: Variant) -> String:
	var d := dict(r)
	var t := str(d.get("text", ""))
	match str(d.get("adv", "")):
		"adv":
			return I18n.t("Advantage: %s") % t
		"dis":
			return I18n.t("Disadvantage: %s") % t
	return I18n.t("Remember: %s") % t


## A trimmed text, or null when it is empty (clears an own value).
static func text_or_null(t: String) -> Variant:
	var s := t.strip_edges()
	if s.is_empty():
		return null
	return s


## Shows the error of a refused change as a toast.
static func _report(r: Dictionary) -> void:
	if not bool(r.get("ok", true)) and not str(r.get("error", "")).is_empty():
		App.toast(str(r["error"]), "warning")


## Public alias of _report for the widgets.
static func report(r: Dictionary) -> Dictionary:
	_report(r)
	return r
