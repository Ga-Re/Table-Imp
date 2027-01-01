class_name EncounterPanel
extends HBoxContainer
## Random encounter generator UI (used by Generators → Encounters and by EncounterDialog):
## party (from a campaign or custom), difficulty, filters on the left; the generated encounter with
## XP total vs. budget, lock / reroll / remove per entry and count editing on the right.
##
##   var p := EncounterPanel.new()
##   p.setup({campaign_id = "...", scene_id = "...", party_level = 3, party_size = 4})
##   p.result_changed.connect(...); p.entries() -> Array[Dictionary] (Model.encounter_entry())

signal result_changed
signal enemy_activated(ref: String)

const SETTING := "enemies_generator"

var show_scene_actions := true          # "Add to scene …" footer (view); the dialog has its own OK button
## enemiestab (wave 9): returns the campaign id that "Save as note" writes to (Generators: "Notes go to");
## the button is shown only when this is set.
var note_campaign: Callable = Callable()
var result: Dictionary = {}

var _opts: Dictionary = {}
var _campaign_opt: OptionButton
var _party_info: Label
var _custom_box: Control
var _size_spin: SpinBox
var _level_spin: SpinBox
var _diff_buttons: Dictionary = {}
var _difficulty := "moderate"
var _source_opt: OptionButton
var _env_menu: Button
var _type_menu: Button
var _envs: Array = []
var _types: Array = []
var _crmin_opt: OptionButton
var _crmax_opt: OptionButton
var _maxc_spin: SpinBox
var _maxk_spin: SpinBox
var _group_opt: OptionButton
var _same_type: Button
var _rows: VBoxContainer
var _empty: Control
var _result_box: Control
var _summary: Label
var _bar: BudgetBar
var _rating: Label
var _warn: Label
var _seed_label: Label
var _footer: Control
var _open_scene: Button
var _last_scene: Dictionary = {}
var _scene_id := ""
var _reroll_n := 0
var _building := false


## Horizontal budget bar: fill = XP total, markers at the Low / Moderate / High budgets.
class BudgetBar:
	extends Control
	var xp := 0
	var budgets := {"low": 0, "moderate": 0, "high": 0}
	var color := AppTheme.ACCENT

	func _init() -> void:
		custom_minimum_size.y = UI.s(30)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

	func set_values(p_xp: int, p_budgets: Dictionary, p_color: Color) -> void:
		xp = p_xp
		budgets = p_budgets
		color = p_color
		queue_redraw()

	func _draw() -> void:
		var high := float(budgets.get("high", 0))
		var h := float(UI.s(8))
		var top := float(UI.s(4))
		var w := size.x
		draw_rect(Rect2(0, top, w, h), AppTheme.SURFACE3)
		if high <= 0.0:
			return
		var full := maxf(high * 1.15, float(xp))
		var fx := clampf(float(xp) / full, 0.0, 1.0) * w
		draw_rect(Rect2(0, top, fx, h), color)
		var font := get_theme_default_font()
		var fs := UI.s(10)
		for k: String in ["low", "moderate", "high"]:
			var x := float(budgets[k]) / full * w
			draw_rect(Rect2(x - UI.s(1), top - UI.s(2), UI.s(2), h + UI.s(4)), AppTheme.TEXT)
			var label := EncounterGen.difficulty_label(k)
			var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(font, Vector2(clampf(x - tw / 2.0, 0.0, w - tw), top + h + UI.s(14)), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AppTheme.MUTED)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(16))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	if get_child_count() == 0:
		_build()


## opts: campaign_id, scene_id, party_level, party_size (all optional).
func setup(opts: Dictionary) -> void:
	_opts = opts.duplicate()
	if get_child_count() == 0:
		_build()
	_scene_id = str(opts.get("scene_id", ""))
	var cid := str(opts.get("campaign_id", ""))
	if cid.is_empty() and not _scene_id.is_empty():
		cid = str(Campaigns.find_scene(_scene_id).get("campaign_id", ""))
	_fill_campaigns(cid)
	if opts.has("party_level"):
		_level_spin.value = clampi(Store.i(opts["party_level"], 1), 1, 20)
	if opts.has("party_size"):
		_size_spin.value = clampi(Store.i(opts["party_size"], 4), 1, 12)
	_update_party()


func _saved() -> Dictionary:
	var s: Variant = App.get_setting(SETTING, {})
	return s if s is Dictionary else {}


func _save_settings() -> void:
	if _building:
		return
	App.set_setting(SETTING, {
		"difficulty": _difficulty, "source": UI.option_value(_source_opt), "envs": _envs, "types": _types,
		"cr_min": UI.option_value(_crmin_opt), "cr_max": UI.option_value(_crmax_opt),
		"max_creatures": int(_maxc_spin.value), "max_kinds": int(_maxk_spin.value), "same_type": _same_type.button_pressed,
		"party_level": int(_level_spin.value), "party_size": int(_size_spin.value),
	})

# ================================================================ build

func _build() -> void:
	_building = true
	var st := _saved()
	_difficulty = str(st.get("difficulty", "moderate"))
	_envs = (st.get("envs", []) as Array).duplicate() if st.get("envs") is Array else []
	_types = (st.get("types", []) as Array).duplicate() if st.get("types") is Array else []

	# ---------------- left: settings
	var left := UI.vbox([], 14)
	_campaign_opt = OptionButton.new()
	_campaign_opt.focus_mode = Control.FOCUS_NONE
	_campaign_opt.fit_to_longest_item = false
	_campaign_opt.clip_text = true
	_campaign_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_campaign_opt.item_selected.connect(func(_i: int) -> void: _update_party())
	_party_info = UI.muted("", true)
	_size_spin = UI.spin(1, 12, 1, Store.f(st.get("party_size", 4), 4.0), func(_v: float) -> void: _update_party())
	_level_spin = UI.spin(1, 20, 1, Store.f(st.get("party_level", 1), 1.0), func(_v: float) -> void: _update_party())
	_size_spin.custom_minimum_size.x = UI.s(80)
	_level_spin.custom_minimum_size.x = UI.s(80)
	_custom_box = UI.flow([UI.muted(I18n.t("Characters")), _size_spin, UI.muted(I18n.t("Level##character")), _level_spin], 6)
	left.add_child(UI.section(I18n.t("Party"), UI.vbox([_campaign_opt, _custom_box, _party_info], 6)))

	var group := ButtonGroup.new()
	var diff_box := UI.vbox([], 4)
	for k: String in EncounterGen.DIFFICULTIES:
		var b := Button.new()
		b.toggle_mode = true
		b.button_group = group
		b.theme_type_variation = "Chip"
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.button_pressed = k == _difficulty
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.toggled.connect(func(on: bool) -> void:
			if on:
				_difficulty = k
				_save_settings()
				_update_party())
		_diff_buttons[k] = b
		diff_box.add_child(b)
	left.add_child(UI.section(I18n.t("Difficulty"), diff_box))

	var filters := UI.vbox([], 8)
	_source_opt = UI.option([[I18n.t("All enemies"), "all"], [I18n.t("My enemies"), "mine"], [I18n.t("Compendium"), "compendium"]], str(st.get("source", "all")), func(_v: Variant) -> void: _save_settings())
	_source_opt.fit_to_longest_item = false
	filters.add_child(UI.form_row(I18n.t("Source"), _source_opt, 96))
	_env_menu = _multi_menu(EnemyDB.ENVIRONMENTS, _envs, I18n.t("Any environment"))
	filters.add_child(UI.form_row(I18n.t("Environment"), _env_menu, 96))
	_type_menu = _multi_menu(EnemyDB.TYPES, _types, I18n.t("Any type"))
	filters.add_child(UI.form_row(I18n.t("Creature type"), _type_menu, 96))
	var cr_items: Array = [[I18n.t("Any"), ""]]
	for c: String in EnemyDB.CR_STEPS:
		cr_items.append([c, c])
	_crmin_opt = UI.option(cr_items, str(st.get("cr_min", "")), func(_v: Variant) -> void: _save_settings())
	_crmax_opt = UI.option(cr_items, str(st.get("cr_max", "")), func(_v: Variant) -> void: _save_settings())
	for o: OptionButton in [_crmin_opt, _crmax_opt]:
		o.fit_to_longest_item = false
		o.custom_minimum_size.x = UI.s(72)
	filters.add_child(UI.form_row(I18n.t("CR from / to"), UI.hbox([_crmin_opt, UI.muted("–"), _crmax_opt], 4), 96))
	_maxc_spin = UI.spin(1, 30, 1, Store.f(st.get("max_creatures", 8), 8.0), func(_v: float) -> void: _save_settings())
	_maxc_spin.tooltip_text = I18n.t("SRD guidance: more than two creatures per character get hard to run.")
	_maxk_spin = UI.spin(1, 6, 1, Store.f(st.get("max_kinds", 3), 3.0), func(_v: float) -> void: _save_settings())
	_maxk_spin.tooltip_text = I18n.t("How many different stat blocks at most")
	filters.add_child(UI.form_row(I18n.t("Max. creatures"), UI.hbox([_maxc_spin, UI.spacer()]), 96))
	filters.add_child(UI.form_row(I18n.t("Stat blocks"), UI.hbox([_maxk_spin, UI.spacer()]), 96))
	_group_opt = OptionButton.new()
	_group_opt.focus_mode = Control.FOCUS_NONE
	_group_opt.fit_to_longest_item = false
	_group_opt.clip_text = true
	_group_opt.tooltip_text = I18n.t("Theme: only enemies of this group")
	filters.add_child(UI.form_row(I18n.t("Theme"), _group_opt, 96))
	_same_type = UI.chip(I18n.t("All of one creature type"), bool(st.get("same_type", false)), func(_on: bool) -> void: _save_settings())
	_same_type.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	filters.add_child(_same_type)
	left.add_child(UI.fold(I18n.t("Filters"), filters, true))
	var left_scroll := UI.scroll(UI.margin(left, 0, 0, 2))
	left_scroll.size_flags_horizontal = Control.SIZE_FILL
	left_scroll.custom_minimum_size.x = UI.s(300)
	add_child(left_scroll)

	# ---------------- right: result
	var right := UI.vbox([], 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var gen := UI.primary(I18n.t("Generate"), "dices", generate)
	var reroll := UI.button(I18n.t("Reroll unlocked"), "refresh-cw", _reroll_unlocked, "", I18n.t("New enemies for every entry that is not locked"))
	var copy := UI.icon_button("copy", I18n.t("Copy as text"), func() -> void:
		if not result.is_empty():
			DisplayServer.clipboard_set(EncounterGen.as_text(result))
			App.toast(I18n.t("Copied to the clipboard"), "success"))
	right.add_child(UI.flow([gen, reroll, copy], 8))
	_summary = UI.label("", "H2")
	_rating = UI.label("", "H3")
	_bar = BudgetBar.new()
	_rows = UI.vbox([], 2)
	_warn = UI.muted("", true)
	_warn.add_theme_color_override("font_color", AppTheme.WARNING)
	_seed_label = UI.label("", "Small")
	var rows_card := UI.panel(_rows, "Card")
	_result_box = UI.vbox([UI.hbox([_summary, UI.spacer(), _rating]), _bar, rows_card, _warn, _seed_label], 10)
	_result_box.visible = false
	_empty = UI.empty_state("dices", I18n.t("No encounter yet"), I18n.t("Choose the party and the difficulty, then press Generate. The XP budget follows the SRD 5.2 rules for building combat encounters."))
	_open_scene = UI.button(I18n.t("Open scene"), "scroll", func() -> void:
		if not _last_scene.is_empty():
			App.navigate("campaigns", {"campaign_id": _last_scene.get("campaign_id", ""), "session_id": _last_scene.get("session_id", ""), "scene_id": _last_scene.get("id", "")}), "Flat")
	_open_scene.visible = false
	var add_scene := UI.primary(I18n.t("Add to scene …"), "plus", _add_to_scene)
	# gengap (wave 8): "Roll loot" for the generated encounter (GenLoot / GenEngine.treasure, CR-based)
	var loot := UI.button(I18n.t("Roll loot"), "crown", func() -> void:
		if not result.is_empty() and not (result["groups"] as Array).is_empty():
			GenLoot.open(self, result["groups"], {"campaign_id": campaign_id(), "scene_id": _scene_id}), "Flat",
		I18n.t("Treasure for these creatures: individual treasure per creature by challenge rating, or a hoard"))
	# enemiestab (wave 9): like every other generator result, the encounter can be saved as a note
	var save := UI.button(I18n.t("Save as note"), "notebook-pen", func() -> void:
		var n := save_note(str(note_campaign.call()) if note_campaign.is_valid() else campaign_id())
		if n.is_empty():
			App.toast(I18n.t("Could not save the note."), "error")
		else:
			App.toast(I18n.t("Saved as note “%s”.") % str(n.get("title", "")), "success"), "Flat")
	save.visible = note_campaign.is_valid()
	_footer = UI.flow([add_scene, _open_scene, loot, save], 8)
	_footer.visible = false
	right.add_child(UI.scroll(UI.vbox([_empty, _result_box], 0)))
	right.add_child(_footer)
	add_child(right)
	_fill_campaigns("")
	_fill_groups("")
	_building = false
	_update_party()


func _multi_menu(pairs: Array, selected: Array, none_text: String) -> Button:
	var mb := EnemyRender.popup_button(none_text, "")
	mb.clip_text = true
	mb.alignment = HORIZONTAL_ALIGNMENT_LEFT
	mb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mb.custom_minimum_size.x = UI.s(60)
	# reads as a dropdown like the OptionButtons next to it
	mb.icon = UI.icon("chevron-down", 14, AppTheme.MUTED)
	mb.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var pm: PopupMenu = mb.get_meta("popup")
	pm.hide_on_checkable_item_selection = false
	for i in pairs.size():
		pm.add_check_item(I18n.t(str(pairs[i][1])), i)
		pm.set_item_checked(i, selected.has(pairs[i][0]))
	var refresh := func() -> void:
		var names := PackedStringArray()
		for i in pairs.size():
			if selected.has(pairs[i][0]):
				names.append(I18n.t(str(pairs[i][1])))
		mb.text = none_text if names.is_empty() else ", ".join(names)
	pm.id_pressed.connect(func(id: int) -> void:
		var key: String = pairs[id][0]
		if selected.has(key):
			selected.erase(key)
		else:
			selected.append(key)
		pm.set_item_checked(id, selected.has(key))
		refresh.call()
		_save_settings())
	refresh.call()
	return mb


func _fill_campaigns(select_id: String) -> void:
	_campaign_opt.clear()
	_campaign_opt.add_item(I18n.t("Custom party"))
	_campaign_opt.set_item_metadata(0, "")
	var sel := 0
	for c in Campaigns.list_campaigns():
		_campaign_opt.add_item(str(c.get("name", "?")))
		var idx := _campaign_opt.item_count - 1
		_campaign_opt.set_item_metadata(idx, str(c["id"]))
		if str(c["id"]) == select_id:
			sel = idx
	_campaign_opt.select(sel)


func _fill_groups(select_id: String) -> void:
	_group_opt.clear()
	_group_opt.add_item(I18n.t("Any enemies"))
	_group_opt.set_item_metadata(0, "")
	for g in EnemyDB.groups():
		_group_opt.add_item(str(g["name"]))
		_group_opt.set_item_metadata(_group_opt.item_count - 1, str(g["id"]))
		if str(g["id"]) == select_id:
			_group_opt.select(_group_opt.item_count - 1)


## Preselect a theme group (Compendium → Monsters → Groups → Manage groups: "Random encounter with this group").
func set_group(group_id: String) -> void:
	_fill_groups(group_id)


func refresh_groups() -> void:
	var cur := str(_group_opt.get_item_metadata(_group_opt.selected)) if _group_opt.selected >= 0 else ""
	_fill_groups(cur)


func campaign_id() -> String:
	return str(_campaign_opt.get_item_metadata(_campaign_opt.selected)) if _campaign_opt.selected >= 0 else ""


## Character levels of the party (campaign characters if any, else the custom party).
func party_levels() -> Array:
	var cid := campaign_id()
	if not cid.is_empty():
		var out: Array = EncounterMath.party_levels(cid)
		if not out.is_empty():
			return out
	return EncounterGen.party({"party_level": int(_level_spin.value), "party_size": int(_size_spin.value)})


func _update_party() -> void:
	if _campaign_opt == null:
		return
	var cid := campaign_id()
	var from_campaign := false
	if not cid.is_empty():
		var lv: Array = EncounterMath.party_levels(cid)
		if lv.is_empty():
			_party_info.text = I18n.t("This campaign has no active characters yet: using the custom party below.")
		else:
			from_campaign = true
			var parts := PackedStringArray()
			for l: Variant in lv:
				parts.append(str(l))
			_party_info.text = I18n.t("%d characters, levels %s") % [lv.size(), ", ".join(parts)]
	else:
		_party_info.text = ""
	_party_info.visible = not _party_info.text.is_empty()
	_custom_box.visible = not from_campaign
	var bs := EncounterGen.budgets(party_levels())
	for k: String in _diff_buttons:
		(_diff_buttons[k] as Button).text = "%s  ·  %s" % [EncounterGen.difficulty_label(k), I18n.t("%s XP") % _thousands(int(bs[k]))]
	_save_settings()
	if not result.is_empty():
		result["levels"] = party_levels()
		result["difficulty"] = _difficulty
		result = EncounterGen.recompute(result)
		_show_result()


static func _thousands(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	var sep := "." if I18n.language == "de" else ","
	while s.length() > 3:
		out = sep + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out


## generate() opts from the current settings.
func gen_opts() -> Dictionary:
	var o := {
		"levels": party_levels(), "difficulty": _difficulty, "source": UI.option_value(_source_opt),
		"envs": _envs.duplicate(), "types": _types.duplicate(),
		"max_creatures": int(_maxc_spin.value), "max_kinds": int(_maxk_spin.value), "same_type": _same_type.button_pressed,
	}
	var cmin := str(UI.option_value(_crmin_opt))
	var cmax := str(UI.option_value(_crmax_opt))
	if not cmin.is_empty():
		o["cr_min"] = EnemyDB.cr_value(cmin)
	if not cmax.is_empty():
		o["cr_max"] = EnemyDB.cr_value(cmax)
	var gid := str(_group_opt.get_item_metadata(_group_opt.selected)) if _group_opt.selected >= 0 else ""
	if not gid.is_empty():
		o["group_id"] = gid
	return o


var _hid := ""                         # its entry in the history of the generators


func generate() -> void:
	var o := gen_opts()
	o["seed"] = randi()
	result = EncounterGen.generate(o)
	_hid = GenHistory.add(GenEngine.encounter_result(result))
	_show_result()


func _reroll_unlocked() -> void:
	if result.is_empty():
		generate()
		return
	var o := gen_opts()
	o["seed"] = randi()
	result = EncounterGen.reroll_unlocked(result, o)
	_hid = GenHistory.add(GenEngine.encounter_result(result))
	_show_result()


func _reroll_one(i: int) -> void:
	var o := gen_opts()
	_reroll_n += 1
	o["seed"] = randi() + _reroll_n
	result = EncounterGen.reroll_one(result, i, o)
	GenHistory.update(_hid, GenEngine.encounter_result(result))
	_show_result()


## Saves the current encounter as a Markdown note in `campaign` ("" = general notes). Returns the note
## ({} if there is nothing to save).
func save_note(campaign: String) -> Dictionary:
	if result.is_empty() or (result["groups"] as Array).is_empty():
		return {}
	var lines := PackedStringArray()
	for g: Dictionary in result["groups"]:
		lines.append("- %d × %s (%s, %s)" % [int(g["count"]), g["name"], I18n.t("CR %s") % str(g["cr"]), I18n.t("%s XP") % _thousands(int(g["xp"]) * int(g["count"]))])
	var rating := str(result.get("rating", ""))
	var body := "\n".join(lines) + "\n\n" + I18n.t("%s XP of %s XP") % [_thousands(int(result["xp"])), _thousands(int(result["budget"]))]
	if not rating.is_empty():
		body += " · " + EncounterGen.difficulty_label(rating)
	var title := I18n.t("Random encounter")
	if not rating.is_empty():
		title += " · " + EncounterGen.difficulty_label(rating)
	return Notes.create_note(campaign, title, {"type": "note", "body": body + "\n", "tags": [GenEngine.generated_tag()]})


## Encounter entries of the current result (Model.encounter_entry()).
func entries() -> Array[Dictionary]:
	return EncounterGen.to_entries(result) if not result.is_empty() else ([] as Array[Dictionary])


## Show an externally produced result (e.g. a rolled table) in the panel.
func show_groups(groups: Array) -> void:
	result = EncounterGen.recompute({"groups": groups.duplicate(true), "levels": party_levels(), "difficulty": _difficulty, "seed": 0, "pool": 0})
	_show_result()


## An encounter out of the history of the generators (GenEngine.encounter_result).
func open_result(r: Dictionary) -> void:
	show_groups((GenEngine.get_field(r, "enemies").get("data", {}) as Dictionary).get("groups", []))
	_hid = str(r.get(GenHistory.ID, ""))


func _show_result() -> void:
	UI.clear(_rows)
	var has := not result.is_empty()
	_empty.visible = not has or (result["groups"] as Array).is_empty() and (result["warnings"] as Array).is_empty()
	_result_box.visible = has and not _empty.visible
	_footer.visible = show_scene_actions and has and not (result["groups"] as Array).is_empty()
	if not has:
		result_changed.emit()
		return
	var groups: Array = result["groups"]
	_summary.text = I18n.t("%s XP of %s XP") % [_thousands(int(result["xp"])), _thousands(int(result["budget"]))]
	var rating := str(result["rating"])
	_rating.text = EncounterGen.difficulty_label(rating) if not rating.is_empty() else ""
	_rating.add_theme_color_override("font_color", EncounterGen.rating_color(rating))
	_bar.set_values(int(result["xp"]), result["budgets"], EncounterGen.rating_color(rating))
	for i in groups.size():
		if i > 0:
			_rows.add_child(UI.sep())
		_rows.add_child(_group_row(i, groups[i]))
	if groups.is_empty():
		_rows.add_child(UI.muted(I18n.t("Nothing generated."), true))
	var w := PackedStringArray()
	for s: Variant in result["warnings"]:
		w.append(I18n.t(str(s)))
	if int(result.get("pool", 0)) > 0:
		_seed_label.text = I18n.t("%d matching enemies · seed %d") % [int(result["pool"]), int(result["seed"])]
	else:
		_seed_label.text = ""
	_warn.text = "\n".join(w)
	_warn.visible = not w.is_empty()
	result_changed.emit()


func _group_row(i: int, g: Dictionary) -> Control:
	var locked := bool(g.get("locked", false))
	var lock := UI.icon_button("lock" if locked else "lock-open", I18n.t("Unlock") if locked else I18n.t("Lock: keep this entry when rerolling"), func() -> void:
		result["groups"][i]["locked"] = not bool(result["groups"][i].get("locked", false))
		_show_result(), 16)
	if locked:
		lock.modulate = AppTheme.ACCENT
	var count := UI.spin(1, 99, 1, int(g["count"]), func(v: float) -> void:
		result["groups"][i]["count"] = int(v)
		result = EncounterGen.recompute(result)
		_show_result.call_deferred())
	count.custom_minimum_size.x = UI.s(64)
	count.prefix = "×"
	var name := Button.new()
	name.theme_type_variation = "Flat"
	name.text = str(g["name"])
	name.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.focus_mode = Control.FOCUS_NONE
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.tooltip_text = I18n.t("Open in compendium")
	name.disabled = str(g.get("ref", "")).is_empty()
	name.pressed.connect(func() -> void: enemy_activated.emit(str(g.get("ref", ""))))
	var cr := UI.muted(I18n.t("CR %s") % str(g["cr"]))
	cr.custom_minimum_size.x = UI.s(54)
	var xp := UI.muted(I18n.t("%s XP") % _thousands(int(g["xp"]) * int(g["count"])))
	xp.custom_minimum_size.x = UI.s(76)
	xp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var re := UI.icon_button("shuffle", I18n.t("Reroll this entry"), func() -> void: _reroll_one(i), 16)
	re.disabled = locked
	var del := UI.icon_button("x", I18n.t("Remove"), func() -> void:
		(result["groups"] as Array).remove_at(i)
		result = EncounterGen.recompute(result)
		_show_result(), 16)
	return UI.hbox([lock, count, name, cr, xp, re, del], 4)

# ================================================================ add to scene

func _add_to_scene() -> void:
	var list := entries()
	if list.is_empty():
		return
	pick_scene(self, {"campaign_id": campaign_id(), "scene_id": _scene_id}, func(scene: Dictionary) -> void:
		var enc: Array = scene.get("encounter", []) if scene.get("encounter") is Array else []
		for e: Dictionary in list:
			enc.append(e)
		scene["encounter"] = enc
		Campaigns.save_scene(scene)
		_last_scene = scene
		_scene_id = str(scene["id"])
		_open_scene.visible = true
		App.toast(I18n.t("Added %d creatures to “%s”") % [EncounterGen.total_count(result["groups"]), str(scene.get("title", ""))], "success"))


## Dialog: choose campaign → session → scene. cb.call(scene dictionary).
static func pick_scene(owner: Node, pre: Dictionary, cb: Callable) -> void:
	var camp := OptionButton.new()
	var sess := OptionButton.new()
	var scn := OptionButton.new()
	for o: OptionButton in [camp, sess, scn]:
		o.fit_to_longest_item = false
		o.clip_text = true
		o.focus_mode = Control.FOCUS_NONE
		o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var info := UI.muted("", true)
	var pre_scene: Dictionary = Campaigns.find_scene(str(pre.get("scene_id", ""))) if not str(pre.get("scene_id", "")).is_empty() else {}
	var pre_c := str(pre_scene.get("campaign_id", pre.get("campaign_id", "")))
	var fill_scenes := func() -> void:
		scn.clear()
		var cid := str(camp.get_item_metadata(camp.selected)) if camp.selected >= 0 else ""
		var sid := str(sess.get_item_metadata(sess.selected)) if sess.selected >= 0 else ""
		if cid.is_empty() or sid.is_empty():
			return
		for s in Campaigns.list_scenes(cid, sid):
			scn.add_item(str(s.get("title", "?")))
			scn.set_item_metadata(scn.item_count - 1, str(s["id"]))
			if str(s["id"]) == str(pre_scene.get("id", "")):
				scn.select(scn.item_count - 1)
	var fill_sessions := func() -> void:
		sess.clear()
		var cid := str(camp.get_item_metadata(camp.selected)) if camp.selected >= 0 else ""
		if not cid.is_empty():
			for s in Campaigns.list_sessions(cid):
				sess.add_item(str(s.get("title", "?")))
				sess.set_item_metadata(sess.item_count - 1, str(s["id"]))
				if str(s["id"]) == str(pre_scene.get("session_id", "")):
					sess.select(sess.item_count - 1)
		fill_scenes.call()
	for c in Campaigns.list_campaigns():
		camp.add_item(str(c.get("name", "?")))
		camp.set_item_metadata(camp.item_count - 1, str(c["id"]))
		if str(c["id"]) == pre_c:
			camp.select(camp.item_count - 1)
	fill_sessions.call()
	camp.item_selected.connect(func(_i: int) -> void: fill_sessions.call())
	sess.item_selected.connect(func(_i: int) -> void: fill_scenes.call())
	if camp.item_count == 0:
		info.text = I18n.t("There are no campaigns yet. Create a campaign with a session and a scene first.")
	var content := UI.vbox([
		UI.form_row(I18n.t("Campaign"), camp, 100), UI.form_row(I18n.t("Session"), sess, 100),
		UI.form_row(I18n.t("Scene"), scn, 100), info], 10)
	var dlg := UI.dialog(owner, I18n.t("Add to scene"), content, func() -> void:
		if scn.selected < 0:
			return
		var sc := Campaigns.find_scene(str(scn.get_item_metadata(scn.selected)))
		if not sc.is_empty():
			cb.call(sc), I18n.t("Add"), 440)
	var ok := dlg.get_ok_button()
	ok.disabled = scn.item_count == 0
	scn.item_selected.connect(func(_i: int) -> void: ok.disabled = false)
	sess.item_selected.connect(func(_i: int) -> void: ok.disabled = scn.item_count == 0)
	camp.item_selected.connect(func(_i: int) -> void: ok.disabled = scn.item_count == 0)
	if scn.item_count > 0 and scn.selected < 0:
		scn.select(0)
