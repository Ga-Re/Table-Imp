class_name SheetAddPanel
extends VBoxContainer
## Compendium add panel (design 5.5): spells, items, magic items, feats and weapons & armor to put on a character sheet.
## Used in the sidebar view, as the "+ Add…" popup of the list widgets and – through picker() – as the spell / feat picker of
## the assistants.
##
## Rows come from the tables of the RULES PACKAGE (spells, gear, weapons + armor, magic_items, feats); the compendium of the
## same system adds display names, info cards (row name = link) and rows it alone has (homebrew sources: added as free rows,
## badge "keine Regeldaten"). Without a rule set the compendium rows are all there is (free).
##
## With the rules helper on, rows are filtered by CharValidate (spell_allowed, feat_allowed) for the character: a row that is
## not allowed is hidden; "Alle zeigen" shows it greyed with the reason ("nicht auf deiner Liste", "Stufe zu hoch",
## "Voraussetzung fehlt: STÄ 13", "Tausch erst nach langer Rast") and a disabled add button. Free mode: everything can be
## added, the reasons stay as information. Variant magic items ("Weapon, +1, +2, or +3", Flame Tongue, Belt of Giant
## Strength) ask for +N, the base item or the variant first.
##
## The panel works on a SheetSession (adds through session.act, one undo step each) or on a draft {doc, rs, derived?} of an
## assistant; in picker mode opts.on_pick(pick) receives {kind, ref, slug, name, free, action, args, row} instead.

signal picked(pick: Dictionary)

const KINDS: Array[String] = ["spell", "item", "magic_item", "feat", "weapon"]
const KIND_LABELS := {"spell": "Spells", "item": "Items", "magic_item": "Magic items", "feat": "Feats", "weapon": "Weapons & armor"}
## Compendium type per tab.
const CMP_TYPE := {"spell": "spell", "item": "item", "magic_item": "magic_item", "feat": "feat", "weapon": "item"}
## Rows shown at most (the rest: "refine the search").
const MAX_SHOWN := 150
## Seconds after the last key stroke before the rows are filtered again.
const SEARCH_DELAY := 0.15
## Bases of magic items that stand for "any weapon / armor / ammunition" (the base item is asked for).
const GENERIC_BASES: Array[String] = ["weapon", "armor", "ammunition"]
## English labels of gear, magic item and feat categories (rules data slugs).
const CATEGORY_LABELS := {"adventuring-gear": "Adventuring gear", "tools": "Tools", "ammunition": "Ammunition", "equipment-pack": "Equipment pack",
	"spellcasting-focus": "Spellcasting focus", "potion": "Potion", "poison": "Poison", "scroll": "Scroll", "mount": "Mount",
	"land-vehicle": "Land vehicle", "waterborne-vehicle": "Waterborne vehicle", "wondrous-item": "Wondrous item", "ring": "Ring",
	"rod": "Rod", "staff": "Staff", "wand": "Wand##item", "weapon": "Weapon", "armor": "Armor",
	"origin": "Origin feat", "general": "General feat", "fighting_style": "Fighting style feat", "epic_boon": "Epic boon"}
## Badge texts of a full spell list per swap mode (2.8 (6)).
const FULL_TEXT := {"long_rest_one": "Swap only after a long rest", "level_up_one": "Swap only on a level-up", "never": "Cannot be replaced"}

var session: SheetSession
## Assistant context without a session: {doc, rs, derived?}.
var draft: Dictionary = {}
var kind := "spell"
## make()/picker() options: class, max_level, at_level, limit, on_pick (Callable), picker (bool), kinds (Array), strict (bool).
var opts: Dictionary = {}
var show_all := false
var query := ""
var level_filter := -1
var class_filter := ""
var ritual_only := false
var concentration_only := false
var category := ""
var attune_only := false
## The rows shown now (after filters), each {key, kind, slug, ref, name, name_en, sub, level, cat, cmp_id, rules, ok, reason,
## badge, choice}.
var rows: Array[Dictionary] = []
## Rows hidden by the rules helper (strict, "show all" off) in the last refresh.
var hidden_count := 0
var picks := 0

var _kind_bar: HFlowContainer
var _search: LineEdit
var _filter_bar: HFlowContainer
var _all_btn: CheckButton
var _variant_box: VBoxContainer
var _list: VBoxContainer
var _more: Label
var _status: Label
var _buttons: Dictionary = {}       # row key -> add Button
var _names: Dictionary = {}         # "kind|slug" -> display name
var _draft_derived: Dictionary = {}
var _gen := 0                       # search debounce generation
var _filters_for := ""              # strict() and casting classes the filter bar was built for (_filter_sig)
var _row_uis: Dictionary = {}       # row key -> [what the row shows (_row_look), its Control]
var _depends := 0                   # hash of what the rows were computed from (_row_inputs)
var _outdated := false              # the rows must be computed again as soon as the panel is seen
var _queued := false                # a refresh waits for the end of this frame

# ================================================================ creation

## A panel on a session's character. kind: spell | item | magic_item | feat | weapon.
static func make(p_session: SheetSession, p_kind: String = "spell", p_opts: Dictionary = {}) -> SheetAddPanel:
	var p := SheetAddPanel.new()
	p.setup(p_session, {}, p_kind, p_opts)
	return p


## The spell / feat picker of the assistants: session_or_draft is a SheetSession or a draft {doc, rs, derived?}; opts: class
## (preselected and fixed), max_level (highest spell level offered), at_level (character level for feat prerequisites),
## limit (picks allowed, 0 = any), on_pick(pick) – called instead of adding to the sheet.
static func picker(session_or_draft: Variant, p_kind: String, p_opts: Dictionary = {}) -> SheetAddPanel:
	var o := p_opts.duplicate()
	o["picker"] = true
	if not o.has("kinds"):
		o["kinds"] = [p_kind]
	var p := SheetAddPanel.new()
	if session_or_draft is SheetSession:
		p.setup(session_or_draft, {}, p_kind, o)
	else:
		p.setup(null, session_or_draft if session_or_draft is Dictionary else {}, p_kind, o)
	return p


func _campaign() -> String:
	return session.campaign_id() if session != null else str(draft.get("campaign", ""))


func setup(p_session: SheetSession, p_draft: Dictionary, p_kind: String, p_opts: Dictionary) -> void:
	session = p_session
	draft = p_draft
	opts = p_opts
	kind = p_kind if p_kind in KINDS else "spell"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(6))
	class_filter = str(opts.get("class", ""))
	if class_filter.is_empty():
		var sc := casting_classes()
		class_filter = sc[0] if not sc.is_empty() else ""
	_build()
	refresh_rows()
	if session != null and not session.changed.is_connected(_on_session_changed):
		session.changed.connect(_on_session_changed)
	if not Compendium.changed.is_connected(_on_compendium_changed):
		Compendium.changed.connect(_on_compendium_changed)


func _notification(what: int) -> void:
	if (what == NOTIFICATION_VISIBILITY_CHANGED or what == NOTIFICATION_ENTER_TREE) and _outdated:
		_refresh_when_seen()

# ================================================================ context

func doc() -> Dictionary:
	if session != null:
		return session.doc
	return draft.get("doc", {}) if draft.get("doc") is Dictionary else {}


func rules() -> RuleSet:
	if session != null:
		return session.rs
	return draft.get("rs") as RuleSet if draft.get("rs") is RuleSet else null


func derived() -> Dictionary:
	if session != null:
		return session.derived
	if draft.get("derived") is Dictionary:
		return draft["derived"]
	if _draft_derived.is_empty():
		_draft_derived = CharCalc.derive(doc(), rules(), {})
	return _draft_derived


## The rules helper decides (rule set installed and the sheet's helper on; opts.strict false switches it off).
func strict() -> bool:
	if rules() == null or not bool(opts.get("strict", true)):
		return false
	if session != null:
		return session.helper_on()
	var sh: Variant = doc().get("sheet")
	return sh is Dictionary and bool((sh as Dictionary).get("helper", false))


func system() -> String:
	if rules() != null:
		return rules().system
	if session != null:
		return SheetGearUI.system_of(session)
	var sh: Variant = doc().get("sheet")
	return SheetGearUI.system_of_rules(str((sh as Dictionary).get("rules", ""))) if sh is Dictionary else ""


## Spellcasting classes of the character (derived.spellcasting order).
func casting_classes() -> Array[String]:
	var out: Array[String] = []
	for sc: Variant in derived().get("spellcasting", []):
		if sc is Dictionary:
			out.append(str((sc as Dictionary).get("class", "")))
	return out


func picker_mode() -> bool:
	return bool(opts.get("picker", false))

# ================================================================ UI

func _build() -> void:
	_kind_bar = UI.flow([], 4)
	_kind_bar.name = "Kinds"
	var group := ButtonGroup.new()
	var allowed: Variant = opts.get("kinds", [])
	for k: String in KINDS:
		if allowed is Array and not (allowed as Array).is_empty() and not (k in allowed):
			continue
		var b := UI.chip(I18n.t(str(KIND_LABELS[k])), k == kind, func(on: bool) -> void:
			if on:
				set_kind(k))
		b.button_group = group
		b.name = "Kind_" + k
		_kind_bar.add_child(b)
	_kind_bar.visible = _kind_bar.get_child_count() > 1
	add_child(_kind_bar)
	_search = UI.search_box(I18n.t("Search …"), func(t: String) -> void:
		query = t
		_refresh_soon())
	_search.name = "Search"
	add_child(_search)
	_filter_bar = UI.flow([], 6)
	_filter_bar.name = "Filters"
	add_child(_filter_bar)
	_variant_box = UI.vbox([], 4)
	_variant_box.name = "Variant"
	_variant_box.visible = false
	add_child(_variant_box)
	_status = SheetGearUI.status_line()
	add_child(_status)
	_list = UI.vbox([], 4)
	_list.name = "Rows"
	var sc := UI.scroll(_list)
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.custom_minimum_size.y = UI.s(220)
	add_child(sc)
	_more = UI.muted("", true)
	_more.visible = false
	add_child(_more)
	_build_filters()


## Switches the tab (kind) and rebuilds filters and rows.
func set_kind(k: String) -> void:
	if not (k in KINDS) or k == kind:
		return
	kind = k
	category = ""
	attune_only = false
	_close_variant()
	_build_filters()
	refresh_rows()


## What the filter bar depends on besides the tab: the rules helper ("Show all", the strict class list) and the casting classes.
func _filter_sig() -> String:
	return "%s|%s" % [strict(), ",".join(casting_classes())]


func _build_filters() -> void:
	UI.clear(_filter_bar)
	_filters_for = _filter_sig()
	var rs := rules()
	if kind == "spell" and strict() and not (picker_mode() and opts.has("class")):
		# the strict class list holds the character's casting classes only: keep the filter on one of them
		var own := casting_classes()
		if not own.is_empty() and not (class_filter in own):
			class_filter = own[0]
	match kind:
		"spell":
			var classes: Array = []
			var mine := casting_classes()
			for c: String in mine:
				classes.append([_class_name(c), c])
			if not strict() or mine.is_empty():
				if rs != null:
					for c: String in rs.classes():
						if not (c in mine) and not rs.cast_of(c).is_empty():
							classes.append([_class_name(c), c])
				classes.append([I18n.t("No class"), ""])
			if not picker_mode() or not opts.has("class"):
				var o := UI.option(classes, class_filter, func(v: Variant) -> void:
					class_filter = str(v)
					refresh_rows())
				o.name = "Class"
				o.tooltip_text = I18n.t("The spell is added for this class.")
				_filter_bar.add_child(o)
			var levels: Array = [[I18n.t("All levels"), -1], [I18n.t("Cantrips"), 0]]
			for i in range(1, 10):
				levels.append([I18n.t("Level %d##spell") % i, i])
			var lo := UI.option(levels, level_filter, func(v: Variant) -> void:
				level_filter = int(v)
				refresh_rows())
			lo.name = "Level"
			_filter_bar.add_child(lo)
			var r := UI.chip(I18n.t("Ritual"), ritual_only, func(on: bool) -> void:
				ritual_only = on
				refresh_rows())
			r.name = "Ritual"
			_filter_bar.add_child(r)
			var c2 := UI.chip(I18n.t("Concentration"), concentration_only, func(on: bool) -> void:
				concentration_only = on
				refresh_rows())
			c2.name = "Concentration"
			_filter_bar.add_child(c2)
		"item", "magic_item", "feat", "weapon":
			var cats := _categories()
			if cats.size() > 1:
				var o2 := UI.option(cats, category, func(v: Variant) -> void:
					category = str(v)
					refresh_rows())
				o2.name = "Category"
				_filter_bar.add_child(o2)
			if kind == "magic_item":
				var a := UI.chip(I18n.t("Needs attunement"), attune_only, func(on: bool) -> void:
					attune_only = on
					refresh_rows())
				a.name = "Attune"
				_filter_bar.add_child(a)
	_all_btn = UI.toggle(I18n.t("Show all"), show_all, func(on: bool) -> void:
		show_all = on
		refresh_rows())
	_all_btn.name = "ShowAll"
	_all_btn.tooltip_text = I18n.t("Also show what the rules do not allow, with the reason.")
	_all_btn.visible = strict()
	_filter_bar.add_child(_all_btn)


## [label, value] of the category filter of the current tab ("" = all).
func _categories() -> Array:
	var out: Array = [[I18n.t("All categories"), ""]]
	var rs := rules()
	if rs == null:
		return out
	var seen := {}
	match kind:
		"item":
			for s: Variant in rs.table("gear"):
				seen[str((rs.gear(str(s))).get("cat", ""))] = true
		"magic_item":
			for s: Variant in rs.table("magic_items"):
				seen[str((rs.magic_item(str(s))).get("category", ""))] = true
		"feat":
			for s: Variant in rs.table("feats"):
				seen[str((rs.feat(str(s))).get("category", ""))] = true
		"weapon":
			for c: String in ["simple", "martial", "light", "medium", "heavy", "shield"]:
				seen[c] = true
	var keys: Array = seen.keys()
	keys.erase("")
	var labelled: Array = []
	for k: Variant in keys:
		labelled.append([category_label(str(k)), str(k)])
	labelled.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]).naturalnocasecmp_to(str(b[0])) < 0)
	out.append_array(labelled)
	return out


## Display label of a category slug.
func category_label(c: String) -> String:
	var rs := rules()
	if kind == "weapon" and rs != null:
		if c in ["simple", "martial"]:
			return rs.name_of("weapon_cat", c)
		return rs.name_of("armor_cat", c)
	if CATEGORY_LABELS.has(c):
		return I18n.t(str(CATEGORY_LABELS[c]))
	return RuleSet.pretty(c)

# ================================================================ rows

## Rebuilds the rows of the current tab (filters, strict check, compendium-only rows) and the list.
func refresh_rows() -> void:
	_outdated = false
	_draft_derived = {}
	if _filter_bar != null and _filter_sig() != _filters_for:
		# the helper was switched or a level-up changed the casting classes while the panel stayed open
		_build_filters()
	var all := _collect()
	rows = []
	hidden_count = 0
	var hiding := strict() and not show_all
	for r: Dictionary in all:
		if hiding and not bool(r["ok"]):
			hidden_count += 1
			continue
		rows.append(r)
	_depends = _row_inputs()
	_fill_list()


## Hash of everything about the character that decides which rows there are and what they show (see _check_spell, _full and
## _check_feat). Hit points, notes, spent slots … are not part of it: such a change leaves the rows as they are.
func _row_inputs() -> int:
	var rs := rules()
	var parts: Array = [rs.get_instance_id() if rs != null else 0, rs.version if rs != null else "", system(), _filter_sig(), class_filter, I18n.language]
	if kind == "spell" or kind == "feat":
		var der := derived()
		for k: String in ["spellcasting", "spells_extra", "swaps", "abilities", "features", "profs", "feats", "level"]:
			parts.append(der.get(k))
		var sh: Variant = doc().get("sheet")
		parts.append((sh as Dictionary).get("spells") if sh is Dictionary else null)
	return parts.hash()


## Every row of the tab that matches the search and filters, with ok / reason / badge.
func _collect() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var rs := rules()
	var q := query.strip_edges().to_lower()
	var seen := {}
	var gone := WorldPrefs.banned(WorldPrefs.world_for(_campaign()), kind)      # does not exist in the world of the campaign
	if rs != null:
		match kind:
			"spell":
				for s: Variant in rs.table("spells"):
					if gone.has(str(s)):
						continue
					var r := _spell_row(str(s))
					if _match(r, q) and _spell_filters(r):
						_check_spell(r)
						out.append(r)
					seen[str(s)] = true
			"item":
				for s: Variant in rs.table("gear"):
					var r := _item_row(str(s), rs.gear(str(s)), "gear")
					if _match(r, q) and (category.is_empty() or str(r["cat"]) == category):
						out.append(r)
					seen[str(s)] = true
			"weapon":
				for t: String in ["weapons", "armor"]:
					for s: Variant in rs.table(t):
						var r := _item_row(str(s), rs.weapon(str(s)) if t == "weapons" else rs.armor(str(s)), t)
						if _match(r, q) and (category.is_empty() or str(r["cat"]) == category):
							out.append(r)
						seen[str(s)] = true
			"magic_item":
				for s: Variant in rs.table("magic_items"):
					if gone.has(str(s)):
						continue
					var md := rs.magic_item(str(s))
					seen[str(s)] = true
					if md.has("variant_of"):
						continue        # chosen through the parent row
					var r := _magic_row(str(s), md)
					if _match(r, q) and (category.is_empty() or str(r["cat"]) == category) and (not attune_only or bool(r["attune"])):
						out.append(r)
			"feat":
				for s: Variant in rs.table("feats"):
					if rs.is_asi_option(str(s)):
						continue
					var r := _feat_row(str(s))
					if _match(r, q) and (category.is_empty() or str(r["cat"]) == category):
						_check_feat(r)
						out.append(r)
					seen[str(s)] = true
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if kind == "spell" and Store.i(a["level"]) != Store.i(b["level"]):
			return Store.i(a["level"]) < Store.i(b["level"])
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	out.append_array(_compendium_rows(q, seen))
	return out


func _match(r: Dictionary, q: String) -> bool:
	if q.is_empty():
		return true
	return str(r["name"]).to_lower().contains(q) or str(r.get("name_en", "")).to_lower().contains(q) or str(r["slug"]).contains(q.replace(" ", "-"))


## A row skeleton. name_kind: the rules kind for the display name (spell, item, magic_item, feat).
func _base(k: String, slug: String, name_kind: String) -> Dictionary:
	return {"key": "%s:%s" % [k, slug], "kind": k, "slug": slug, "ref": slug, "name": _name(name_kind, slug), "name_en": "", "sub": "", "level": 0,
		"cat": "", "cmp_id": "", "rules": true, "ok": true, "reason": "", "badge": "", "choice": {}, "attune": false}


func _name(k: String, slug: String) -> String:
	var ck := "%s|%s|%s" % [k, slug, I18n.language]
	if _names.has(ck):
		return str(_names[ck])
	var n := ""
	if session != null:
		n = session.name_of(k, slug)
	else:
		var ctype := "item" if k in ["gear", "weapon", "armor"] else k
		n = RulesRefs.display_name(system(), ctype, slug) if not system().is_empty() else ""
		if n.is_empty() and rules() != null:
			n = rules().name_of(k, slug)
	if n.is_empty():
		n = RuleSet.pretty(slug)
	_names[ck] = n
	return n


func _class_name(c: String) -> String:
	if session != null:
		return session.name_of("class", c)
	return rules().name_of("class", c) if rules() != null else RuleSet.pretty(c)


func _spell_row(slug: String) -> Dictionary:
	var sd := rules().spell(slug)
	var r := _base("spell", slug, "spell")
	r["name_en"] = str((sd.get("name", {}) as Dictionary).get("en", "")) if sd.get("name") is Dictionary else ""
	r["level"] = Store.i(sd.get("level", 0))
	r["ritual"] = bool(sd.get("ritual", false))
	r["concentration"] = bool(sd.get("concentration", false))
	var bits := PackedStringArray()
	bits.append(I18n.t("Cantrip") if int(r["level"]) == 0 else I18n.t("Level %d##spell") % int(r["level"]))
	var school := str(sd.get("school", ""))
	if not school.is_empty():
		bits.append(rules().name_of("school", school))
	if bool(r["ritual"]):
		bits.append(I18n.t("Ritual"))
	if bool(r["concentration"]):
		bits.append(I18n.t("Concentration"))
	r["sub"] = " · ".join(bits)
	r["cmp_id"] = RulesRefs.entry_id(system(), "spell", slug) if not system().is_empty() else ""
	return r


func _spell_filters(r: Dictionary) -> bool:
	if level_filter >= 0 and int(r["level"]) != level_filter:
		return false
	if ritual_only and not bool(r["ritual"]):
		return false
	if concentration_only and not bool(r["concentration"]):
		return false
	if opts.has("max_level") and int(r["level"]) > Store.i(opts["max_level"]):
		return false
	return true


## ok / reason / badge of a rules spell for the chosen class (CharValidate.spell_allowed + already there + full list).
func _check_spell(r: Dictionary) -> void:
	var rs := rules()
	var slug := str(r["slug"])
	var cls := class_filter
	var der := derived()
	if cls.is_empty():
		if strict():
			_refuse(r, "not_a_caster", I18n.t("Not on your list"))
		return
	var sp := rs.spell(slug).duplicate()
	sp["slug"] = slug
	var res := CharValidate.spell_allowed(doc(), rs, der, sp, cls)
	if not bool(res["ok"]) and str(res["reason"]) == "level_too_high" and opts.has("max_level") and int(r["level"]) <= Store.i(opts["max_level"]):
		res = {"ok": true, "reason": "", "text": ""}
	if not bool(res["ok"]):
		_refuse(r, str(res["reason"]), str(res["text"]))
		return
	if _has_spell(slug, cls):
		_refuse(r, "have", I18n.t("Already on the sheet"))
		return
	if not picker_mode():
		var full := _full(cls, int(r["level"]))
		if not full.is_empty():
			_refuse(r, "full", full)


## Marks a row as not allowed (reason code + badge text).
func _refuse(r: Dictionary, reason: String, text: String) -> void:
	r["ok"] = false
	r["reason"] = reason
	r["badge"] = text


func _has_spell(slug: String, cls: String) -> bool:
	var sh: Variant = doc().get("sheet")
	if not (sh is Dictionary):
		return false
	for s: Variant in (sh as Dictionary).get("spells", []):
		if s is Dictionary and str((s as Dictionary).get("ref", "")) == slug and str((s as Dictionary).get("class", "")) == cls:
			return true
	return false


## "" when the class has room for one more spell of that level, else the badge text (the replacement rule of the class).
## Classes with a spellbook always have room: their spells go to the spellbook.
func _full(cls: String, lv: int) -> String:
	var sc: Dictionary = {}
	for row: Variant in derived().get("spellcasting", []):
		if row is Dictionary and str((row as Dictionary).get("class", "")) == cls:
			sc = row
	if sc.is_empty():
		return ""
	if lv > 0 and bool(sc.get("spellbook", false)):
		return ""
	var rs := rules()
	var counted := "cantrips"
	var limit := Store.i(sc.get("cantrips_max", 0))
	if lv > 0:
		if Store.i(sc.get("known_max", -1)) >= 0:
			counted = "known"
			limit = Store.i(sc["known_max"])
		else:
			counted = "prepared"
			limit = Store.i(sc.get("prepared_max", -1))
	if limit < 0:
		return ""
	var n := 0
	var sh: Dictionary = doc().get("sheet", {}) if doc().get("sheet") is Dictionary else {}
	for s: Variant in sh.get("spells", []):
		if not (s is Dictionary) or str((s as Dictionary).get("class", "")) != cls or str((s as Dictionary).get("src", "class")) != "class":
			continue
		var sl := Store.i(rs.spell(str((s as Dictionary).get("ref", ""))).get("level", 0))
		if (counted == "cantrips" and sl == 0) or (counted != "cantrips" and sl > 0 and str((s as Dictionary).get("state", "")) == counted):
			n += 1
	if n < limit:
		return ""
	var what := "cantrips" if lv == 0 else "spells"
	var mode := rs.swap_mode(cls, what)
	var left := Store.i(SheetDoc.dig(derived(), ["swaps", cls, what, "left"]))
	if FULL_TEXT.has(mode) and (left == 0 or mode == "never"):
		return I18n.t(str(FULL_TEXT[mode]))
	return I18n.t("No free place – unprepare or remove a spell first.")


func _item_row(slug: String, d: Dictionary, table: String) -> Dictionary:
	var r := _base("item" if table == "gear" else "weapon", slug, "item")
	r["ref"] = "item:" + slug
	r["name_en"] = str((d.get("name", {}) as Dictionary).get("en", "")) if d.get("name") is Dictionary else ""
	r["cat"] = str(d.get("cat", ""))
	var bits := PackedStringArray()
	match table:
		"weapons":
			bits.append(("%s %s" % [str(d.get("die", "")), rules().name_of("damage", str(d.get("type", "")))]).strip_edges())
			bits.append(category_label(str(r["cat"])))
		"armor":
			if str(r["cat"]) == "shield":
				bits.append(I18n.t("AC +%d") % Store.i(d.get("bonus", 2), 2))
			else:
				bits.append(I18n.t("AC %d") % Store.i(d.get("base", 10), 10))
			bits.append(category_label(str(r["cat"])))
		_:
			if CATEGORY_LABELS.has(str(r["cat"])):
				bits.append(category_label(str(r["cat"])))
	var c := SheetGearUI.cost_text(Store.i(d.get("cost_cp", 0)))
	if not c.is_empty():
		bits.append(c)
	var w := SheetGearUI.weight_text(Store.f(d.get("weight", 0.0)), CompUnits.current_campaign())
	if not w.is_empty():
		bits.append(w)
	r["sub"] = " · ".join(bits)
	r["cmp_id"] = RulesRefs.entry_id(system(), "item", slug) if not system().is_empty() else ""
	return r


func _magic_row(slug: String, d: Dictionary) -> Dictionary:
	var r := _base("magic_item", slug, "magic_item")
	r["ref"] = "magic_item:" + slug
	r["name_en"] = str((d.get("name", {}) as Dictionary).get("en", "")) if d.get("name") is Dictionary else ""
	r["cat"] = str(d.get("category", ""))
	r["attune"] = bool(d.get("attune", false))
	var bits := PackedStringArray()
	if CATEGORY_LABELS.has(str(r["cat"])):
		bits.append(category_label(str(r["cat"])))
	var rar := SheetGearUI.rarity_text(str(d.get("rarity", "")))
	if not rar.is_empty():
		bits.append(rar)
	if bool(r["attune"]):
		var by: Array = d.get("attune_by", []) if d.get("attune_by") is Array else []
		bits.append(I18n.t("Attunement") if by.is_empty() else I18n.t("Attunement by %s") % ", ".join(PackedStringArray(by.map(_attune_by_name))))
	r["sub"] = " · ".join(bits)
	r["choice"] = variant_choice(d)
	r["cmp_id"] = RulesRefs.entry_id(system(), "magic_item", slug) if not system().is_empty() else ""
	return r


func _attune_by_name(b: Variant) -> String:
	var s := str(b)
	if s == "spellcaster":
		return I18n.t("a spellcaster")
	if s.begins_with("species:"):
		return _name("species", s.substr(8))
	return _class_name(s)


## What a magic item asks before it is added: {plus: [1,2,3]?, base_table: "weapons"|"armor"|"ammunition"?, variants: [...]?}
## ({} = nothing to choose).
func variant_choice(d: Dictionary) -> Dictionary:
	var out := {}
	var plus: Array = d.get("plus", []) if d.get("plus") is Array else []
	var base := str(d.get("base", ""))
	var variants: Array = d.get("variants", []) if d.get("variants") is Array else []
	if not plus.is_empty():
		out["plus"] = plus
		if base in GENERIC_BASES:
			out["base_table"] = base
	elif not variants.is_empty():
		out["variants"] = variants
	elif base in GENERIC_BASES:
		out["base_table"] = base
	return out


func _feat_row(slug: String) -> Dictionary:
	var fd := rules().feat(slug)
	var r := _base("feat", slug, "feat")
	r["name_en"] = str((fd.get("name", {}) as Dictionary).get("en", "")) if fd.get("name") is Dictionary else ""
	r["cat"] = str(fd.get("category", ""))
	var bits := PackedStringArray([category_label(str(r["cat"]))])
	if bool(fd.get("repeatable", false)):
		bits.append(I18n.t("repeatable"))
	r["sub"] = " · ".join(bits)
	r["cmp_id"] = RulesRefs.entry_id(system(), "feat", slug) if not system().is_empty() else ""
	return r


func _check_feat(r: Dictionary) -> void:
	var der := derived()
	var at := Store.i(opts.get("at_level", der.get("level", 1)), 1)
	var res := CharValidate.feat_allowed(doc(), rules(), der, str(r["slug"]), at)
	if bool(res["ok"]):
		return
	match str(res["reason"]):
		"prereq":
			_refuse(r, "prereq", I18n.t("Prerequisite missing: %s") % str(res["text"]))
		_:
			_refuse(r, str(res["reason"]), str(res["text"]))


## Rows only the compendium has (homebrew sources): free rows with the badge "No rules data". Without a rule set every
## compendium row of the system is one.
func _compendium_rows(q: String, seen: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sys := system()
	var ctype := str(CMP_TYPE[kind])
	var o := {}
	if not sys.is_empty():
		o["system"] = sys
	if kind == "spell":
		# the spell filters inside the search: a cut before them would hide rows (the list shows MAX_SHOWN anyway)
		if level_filter >= 0:
			o["num_min"] = level_filter
			o["num_max"] = level_filter
		if opts.has("max_level"):
			o["num_max"] = mini(Store.i(opts["max_level"]), level_filter) if level_filter >= 0 else Store.i(opts["max_level"])
		var tags: Array = []
		if ritual_only:
			tags.append("ritual")
		if concentration_only:
			tags.append("concentration")
		if not tags.is_empty():
			o["tags"] = tags
	for row: Dictionary in Compendium.search(q, [ctype], 0, o):
		var id := str(row.get("id", ""))
		var slug := RulesRefs.slug_of(id).replace("_", "-")
		var en_slug := Store.slugify(str(row.get("name_en", "")), 80) if not str(row.get("name_en", "")).is_empty() else ""
		if rules() != null and (seen.has(slug) or (not en_slug.is_empty() and seen.has(en_slug)) or _in_rules(slug)):
			continue
		if ctype == "item":
			var tags: Array = row.get("tags", []) if row.get("tags") is Array else []
			var weaponish := tags.has("category:weapon") or tags.has("category:armor")
			if (kind == "weapon") != weaponish:
				continue
		var r := {"key": "cmp:" + id, "kind": kind, "slug": "", "ref": "", "name": str(row.get("name", "")), "name_en": str(row.get("name_en", "")),
			"sub": Compendium.row_summary(row), "level": Store.i(row.get("num", 0)), "cat": "", "cmp_id": id, "rules": false, "ok": true,
			"reason": "", "badge": I18n.t("No rules data") if rules() != null else "", "choice": {}, "attune": false, "cmp_slug": slug}
		if kind == "spell" and level_filter >= 0 and int(r["level"]) != level_filter:
			continue
		out.append(r)
	return out


## The compendium slug is a rules key of this tab under another table (e.g. a weapon in the item tab).
func _in_rules(slug: String) -> bool:
	var rs := rules()
	match kind:
		"spell":
			return not rs.spell(slug).is_empty()
		"item", "weapon":
			return not rs.item_row(slug).is_empty() or not rs.magic_item(slug).is_empty()
		"magic_item":
			return not rs.magic_item(slug).is_empty() or not rs.item_row(slug).is_empty()
		"feat":
			return not rs.feat(slug).is_empty()
	return false


func _fill_list() -> void:
	if _list == null:
		return
	# rows that look the same stay; building 150 of them anew would hold up the window
	var old := _row_uis
	_row_uis = {}
	_buttons.clear()
	var shown := rows.slice(0, MAX_SHOWN)
	var looks: Array = []
	for r: Dictionary in shown:
		var key := str(r["key"])
		var look := _row_look(r)
		looks.append(look)
		if old.has(key) and is_instance_valid(old[key][1]) and not _row_uis.has(key) and old[key][0] == look:
			_row_uis[key] = old[key]
	var keep := {}
	for key: String in _row_uis:
		keep[_row_uis[key][1]] = true
	for c: Node in _list.get_children():
		if not keep.has(c):
			_list.remove_child(c)
			c.queue_free()
	for i in shown.size():
		var r: Dictionary = shown[i]
		var key := str(r["key"])
		var ui: Control = _row_uis[key][1] if _row_uis.has(key) else null
		if ui == null or ui.get_index() < i:         # new (or the same key twice)
			ui = _row_ui(r)
			_row_uis[key] = [looks[i], ui]
			_list.add_child(ui)
		if ui.get_index() != i:
			_list.move_child(ui, i)
		_buttons[key] = ui.get_meta("add")
	if rows.is_empty():
		_list.add_child(UI.muted(I18n.t("No results.") if hidden_count == 0 else I18n.t("Nothing allowed here – “Show all” lists the rest."), true))
	_more.text = I18n.t("%d more – refine the search.") % (rows.size() - MAX_SHOWN) if rows.size() > MAX_SHOWN else ""
	_more.visible = not _more.text.is_empty()


## What a row shows and does: the row itself and what its button depends on.
func _row_look(r: Dictionary) -> Array:
	return [r, strict(), can_add(r), _add_tip(r), I18n.language]


func _row_ui(r: Dictionary) -> Control:
	var box := UI.vbox([], 1)
	box.set_meta("row", str(r["key"]))
	var line := UI.hbox([], 6)
	box.add_child(line)
	var rt := SheetGearUI.rich(SheetGearUI.link_bb(str(r["name"]), str(r["cmp_id"]), true))
	rt.name = "Name"
	line.add_child(rt)
	if not str(r["badge"]).is_empty():
		var b := SheetGearUI.badge(str(r["badge"]), "warn" if not bool(r["ok"]) else "")
		b.name = "Badge"
		line.add_child(b)
	var add := UI.button("", "plus", func() -> void: add_row(r), "Flat", _add_tip(r))
	add.name = "Add"
	add.disabled = not can_add(r)
	line.add_child(add)
	box.set_meta("add", add)
	if not bool(r["ok"]) and strict():
		rt.modulate = Color(1, 1, 1, 0.55)
	if not str(r["sub"]).is_empty():
		box.add_child(SheetGearUI.detail(str(r["sub"])))
	return box


func _add_tip(r: Dictionary) -> String:
	if not bool(r["ok"]) and strict():
		return I18n.t("Turn the rules helper off to deviate from this.")
	if limit_reached():
		return I18n.t("Enough picked.")
	if not (r["choice"] as Dictionary).is_empty():
		return I18n.t("Choose the variant first")
	return I18n.t("Add to the sheet") if not picker_mode() else I18n.t("Choose")


## May this row be added now (strict rules, picker limit, a session or picker to add to)?
func can_add(r: Dictionary) -> bool:
	if limit_reached():
		return false
	if session == null and not picker_mode():
		return false
	if session != null and session.is_closed():
		return false
	return bool(r["ok"]) or not strict()


func limit_reached() -> bool:
	return picker_mode() and Store.i(opts.get("limit", 0)) > 0 and picks >= Store.i(opts["limit"])


## The add button of a row (by key "spell:fireball", "cmp:<id>", or by slug / name), null if not shown.
func add_button(key_or_slug: String) -> Button:
	if _buttons.has(key_or_slug):
		return _buttons[key_or_slug]
	var r := find_row(key_or_slug)
	return _buttons.get(str(r.get("key", "")), null) if not r.is_empty() else null


## A shown row by key, slug or name ({} if not shown).
func find_row(key_or_slug: String) -> Dictionary:
	for r: Dictionary in rows:
		if str(r["key"]) == key_or_slug or str(r["slug"]) == key_or_slug or str(r["name"]) == key_or_slug:
			return r
	return {}

# ================================================================ adding

## Adds a row to the sheet (or hands it to the picker). Variant magic items need choice {plus, base, variant}: without it the
## variant box opens and {ok:false, needs_choice:true} comes back. -> the action result ({ok, error, …}).
func add_row(r: Dictionary, choice: Dictionary = {}) -> Dictionary:
	if not can_add(r):
		var err := I18n.t("Turn the rules helper off to deviate from this.") if not bool(r.get("ok", true)) and strict() else I18n.t("This cannot be added here.")
		return _done({"ok": false, "error": err})
	var ch: Dictionary = r.get("choice", {}) if r.get("choice") is Dictionary else {}
	if not ch.is_empty() and choice.is_empty():
		open_variant(r)
		return {"ok": false, "needs_choice": true, "error": ""}
	var spec := _action_of(r, choice)
	if not bool(spec.get("ok", true)):
		return _done(spec)
	if picker_mode():
		var pick := {"kind": str(r["kind"]), "ref": str(r["ref"]), "slug": str(r["slug"]), "name": str(r["name"]), "free": not bool(r["rules"]),
			"action": spec["action"], "args": spec["args"], "row": r.duplicate()}
		var cb: Variant = opts.get("on_pick")
		var res: Variant = (cb as Callable).call(pick) if cb is Callable and (cb as Callable).is_valid() else null
		if res is Dictionary and not bool((res as Dictionary).get("ok", true)):
			return _done(res)
		picks += 1
		picked.emit(pick)
		_close_variant()
		refresh_rows()
		return _done({"ok": true, "pick": pick})
	var out := session.act(str(spec["action"]), spec["args"])
	if bool(out.get("ok", false)):
		_close_variant()
		if _outdated:                        # _on_session_changed: the change concerns the rows
			refresh_rows()
	return _done(out)


## {action, args} of a row (+ the variant choice).
func _action_of(r: Dictionary, choice: Dictionary) -> Dictionary:
	var free := not bool(r["rules"])
	match str(r["kind"]):
		"spell":
			var a := {"class": class_filter}
			if free:
				a["ref"] = ""
				a["name"] = str(r["name"])
				a["src"] = "manual"
				a["state"] = "known" if Store.i(r.get("level", 0)) == 0 else "prepared"
			else:
				a["ref"] = str(r["slug"])
				var lv := Store.i(r.get("level", 0))
				if lv > 0 and _spellbook(class_filter) and not _full_prepared(class_filter):
					a["state"] = "prepared"
				elif lv > 0 and _spellbook(class_filter):
					a["state"] = "spellbook"
			return {"action": "add_spell", "args": a}
		"feat":
			if free:
				return {"action": "add_feat", "args": {"ref": str(r.get("cmp_slug", Store.slugify(str(r["name"]), 80))), "from": "manual"}}
			return {"action": "add_feat", "args": {"ref": str(r["slug"]), "from": "manual"}}
		"item", "weapon":
			if free:
				return {"action": "add_item", "args": {"name": str(r["name"]), "qty": 1}}
			return {"action": "add_item", "args": {"ref": str(r["ref"]), "qty": 1}}
		"magic_item":
			if free:
				return {"action": "add_item", "args": {"name": str(r["name"]), "qty": 1}}
			var a2 := {"ref": str(r["ref"]), "qty": 1}
			var ch: Dictionary = r.get("choice", {})
			if ch.has("plus"):
				var p := Store.i(choice.get("plus", 0))
				if not (p in (ch["plus"] as Array).map(func(x: Variant) -> int: return Store.i(x))):
					return {"ok": false, "error": I18n.t("Choose +N first.")}
				a2["plus"] = p
			if ch.has("variants"):
				var v := str(choice.get("variant", ""))
				if not (v in ch["variants"]):
					return {"ok": false, "error": I18n.t("Choose the variant first")}
				a2["ref"] = "magic_item:" + v
			if ch.has("base_table"):
				var b := str(choice.get("base", "")).trim_prefix("item:")
				if not (b in base_options(str(ch["base_table"])).map(func(x: Array) -> String: return str(x[1]))):
					return {"ok": false, "error": I18n.t("Choose the base item first.")}
				a2["base"] = "item:" + b
			return {"action": "add_item", "args": a2}
	return {"ok": false, "error": I18n.t("This cannot be added here.")}


func _spellbook(cls: String) -> bool:
	for row: Variant in derived().get("spellcasting", []):
		if row is Dictionary and str((row as Dictionary).get("class", "")) == cls:
			return bool((row as Dictionary).get("spellbook", false))
	return false


func _full_prepared(cls: String) -> bool:
	var sc: Dictionary = {}
	for row: Variant in derived().get("spellcasting", []):
		if row is Dictionary and str((row as Dictionary).get("class", "")) == cls:
			sc = row
	var limit := Store.i(sc.get("prepared_max", -1))
	if limit < 0:
		return false
	var n := 0
	var sh: Dictionary = doc().get("sheet", {}) if doc().get("sheet") is Dictionary else {}
	for s: Variant in sh.get("spells", []):
		if s is Dictionary and str((s as Dictionary).get("class", "")) == cls and str((s as Dictionary).get("state", "")) == "prepared" \
				and Store.i(rules().spell(str((s as Dictionary).get("ref", ""))).get("level", 0)) > 0:
			n += 1
	return n >= limit


## [label, slug] of the base items a generic magic item can be made of.
func base_options(table: String) -> Array:
	var rs := rules()
	var out: Array = []
	if rs == null:
		return out
	match table:
		"weapon":
			for s: Variant in rs.table("weapons"):
				out.append([_name("item", str(s)), str(s)])
		"armor":
			for s: Variant in rs.table("armor"):
				if str(rs.armor(str(s)).get("cat", "")) != "shield":
					out.append([_name("item", str(s)), str(s)])
		"ammunition":
			for s: Variant in rs.table("gear"):
				if str(rs.gear(str(s)).get("cat", "")) == "ammunition":
					out.append([_name("item", str(s)), str(s)])
	out.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]).naturalnocasecmp_to(str(b[0])) < 0)
	return out


## Shows the variant box of a magic item row: +N, base item and / or variant, then "Add".
func open_variant(r: Dictionary) -> Control:
	UI.clear(_variant_box)
	var ch: Dictionary = r.get("choice", {})
	_variant_box.add_child(UI.label(I18n.t("Choose for %s") % str(r["name"]), "Bold"))
	var flow := UI.flow([], 6)
	var pick := {}
	if ch.has("plus"):
		var items: Array = []
		for p: Variant in ch["plus"]:
			items.append(["+%d" % Store.i(p), Store.i(p)])
		pick["plus"] = Store.i((ch["plus"] as Array)[0])
		var o := UI.option(items, pick["plus"], func(v: Variant) -> void: pick["plus"] = int(v))
		o.name = "Plus"
		flow.add_child(o)
	if ch.has("base_table"):
		var bases := base_options(str(ch["base_table"]))
		if not bases.is_empty():
			pick["base"] = str(bases[0][1])
		var o2 := UI.option(bases, pick.get("base", ""), func(v: Variant) -> void: pick["base"] = str(v))
		o2.name = "Base"
		o2.tooltip_text = I18n.t("Base item")
		flow.add_child(o2)
	if ch.has("variants"):
		var vs: Array = []
		for v: Variant in ch["variants"]:
			vs.append([_name("magic_item", str(v)), str(v)])
		if not vs.is_empty():
			pick["variant"] = str(vs[0][1])
		var o3 := UI.option(vs, pick.get("variant", ""), func(v: Variant) -> void: pick["variant"] = str(v))
		o3.name = "Variants"
		flow.add_child(o3)
	var ok := UI.primary(I18n.t("Add"), "plus", func() -> void: add_row(r, pick))
	ok.name = "Confirm"
	flow.add_child(ok)
	flow.add_child(UI.button(I18n.t("Cancel"), "", _close_variant, "Flat"))
	_variant_box.add_child(flow)
	_variant_box.visible = true
	return _variant_box


func _close_variant() -> void:
	if _variant_box != null:
		UI.clear(_variant_box)
		_variant_box.visible = false


## The open variant box (hidden when none).
func variant_box() -> VBoxContainer:
	return _variant_box


func _done(res: Dictionary) -> Dictionary:
	if res.has("error") or not bool(res.get("ok", false)):
		SheetGearUI.report(_status, res)
	else:
		SheetGearUI.report(_status, {"ok": true})
	return res


## Refreshes the rows shortly after typing stops (a refresh checks every row of the tab).
func _refresh_soon() -> void:
	_gen += 1
	var g := _gen
	if not is_inside_tree():
		refresh_rows()
		return
	get_tree().create_timer(SEARCH_DELAY).timeout.connect(_on_search_timer.bind(g))


func _on_search_timer(g: int) -> void:
	if g == _gen:
		refresh_rows()


func _on_session_changed(_keys: Array) -> void:
	if not _outdated and _row_inputs() == _depends:
		return
	_outdated = true
	_refresh_when_seen()


func _on_compendium_changed() -> void:
	_names.clear()
	_outdated = true
	_refresh_when_seen()


## Several changes in one frame are one refresh; a hidden panel waits until it is shown.
func _refresh_when_seen() -> void:
	if _queued or not is_inside_tree() or not is_visible_in_tree():
		return
	_queued = true
	(func() -> void:
		_queued = false
		if _outdated and is_inside_tree() and is_visible_in_tree():
			refresh_rows()).call_deferred()
