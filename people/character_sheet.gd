extends ScrollContainer
## Compact character sheet form for one character. Autosaves with a debounce (no save button),
## updates derived values (modifiers, HP bar, cell hints) in place and never rebuilds itself while
## the user is typing in one of its fields.

## Another character should be shown (after "Duplicate").
signal character_requested(id: String)

const SAVE_DELAY := 0.6
## English source labels, translated where they are shown (suggestion menu / option items).
const ALIGNMENTS := ["Lawful good", "Neutral good", "Chaotic good", "Lawful neutral", "Neutral", "Chaotic neutral", "Lawful evil", "Neutral evil", "Chaotic evil", "Unaligned"]
const ANIM_LABELS := {"none": "Steady", "torch": "Torch", "flicker": "Flicker", "pulse": "Pulse", "candle": "Candle", "magic": "Magical", "lightning": "Lightning"}

var _id := ""
var _doc: Dictionary = {}
var _dirty := false
var _saving := false
var _stale := false
var _timer: Timer
var _stale_timer: Timer
var _body: VBoxContainer

var _notes: MarkdownEditor
var _mod_labels: Dictionary = {}         # ability -> Label
var _hp_bar: ProgressBar
var _hp_label: Label
var _death_box: Collapsible     # integrate (wave 8): death saves at 0 HP
var _death_label: Label
var _hp_spins: Dictionary = {}           # key -> SpinBox
var _hp_amount: SpinBox
var _pb_label: Label
var _save_hint: Label                    # gengap (wave 8)
var _exh_spin: SpinBox                   # gengap (wave 8)
var _dv_hint: Label
var _vr_hint: Label
var _player_opt: OptionButton
var _campaign_box: HFlowContainer
var _money_box: VBoxContainer
var _light_opt: OptionButton
var _light_box: HFlowContainer
var _thumb_refreshers: Array[Callable] = []
var _suggest_cache: Dictionary = {}      # compendium type -> PackedStringArray
var _suggest_buttons: Dictionary = {}    # compendium type -> Array[Button]


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body = UI.vbox([], 12)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var m := UI.margin(_body, 0, 14, 4)
	m.add_theme_constant_override("margin_top", 0)   # line up with the list on the left
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(m)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = SAVE_DELAY
	_timer.timeout.connect(flush)
	add_child(_timer)
	_stale_timer = Timer.new()
	_stale_timer.wait_time = 0.5
	_stale_timer.timeout.connect(_check_stale)
	add_child(_stale_timer)


func _ready() -> void:
	Compendium.changed.connect(_on_compendium_changed)


func current_id() -> String:
	return _id


## Show a character ("" or unknown id clears the sheet). Pending edits of the previous one are saved.
func edit(id: String) -> void:
	flush()
	_doc = Campaigns.get_character(id)
	_id = id if not _doc.is_empty() else ""
	_stale = false
	_stale_timer.stop()
	_rebuild()
	scroll_vertical = 0


## Drop the current character without saving (used after deletion).
func clear() -> void:
	_dirty = false
	_timer.stop()
	_stale = false
	_stale_timer.stop()
	_id = ""
	_doc = {}
	_notes = null
	_thumb_refreshers.clear()
	UI.clear(_body)


## Write pending changes now.
func flush() -> void:
	if _notes != null and is_instance_valid(_notes):
		_notes.flush()
	_timer.stop()
	if not _dirty:
		return
	_dirty = false
	if _id.is_empty() or Campaigns.get_character(_id).is_empty():
		return
	_saving = true
	Campaigns.save_character(_doc)
	_saving = false


## Called by the view for every Campaigns.changed.
func sync(kind: String, changed_id: String) -> void:
	if _id.is_empty() or _saving:
		return
	match kind:
		"character":
			if changed_id != _id and not changed_id.is_empty():
				return
			var fresh: Dictionary = Campaigns.get_character(_id)
			if fresh.is_empty():
				clear()
				return
			_doc = fresh
			if PeopleUtil.has_focus_inside(self):
				_stale = true
				_stale_timer.start()
			else:
				_rebuild()
		"player":
			_refresh_player_options()
		"campaign":
			_refresh_campaign_chips()
			_refresh_money()


## Called by the view when the Library index changed: reload thumbnails and light presets.
func library_changed() -> void:
	if _id.is_empty():
		return
	for cb in _thumb_refreshers:
		cb.call()
	if _light_opt != null and is_instance_valid(_light_opt):
		_refresh_light()


func _check_stale() -> void:
	if not _stale or _id.is_empty():
		_stale_timer.stop()
		return
	if not PeopleUtil.has_focus_inside(self):
		_stale = false
		_stale_timer.stop()
		_rebuild()


func _touch() -> void:
	_dirty = true
	_timer.start()


func _put(key: String, value: Variant) -> void:
	_doc[key] = value
	_touch()

# ================================================================ build

func _rebuild() -> void:
	var keep_scroll := scroll_vertical
	if _notes != null and is_instance_valid(_notes):
		_notes.flush()
	_notes = null
	_mod_labels.clear()
	_hp_spins.clear()
	_suggest_buttons.clear()
	_thumb_refreshers.clear()
	UI.clear(_body)
	if _doc.is_empty():
		return
	Model.fill(_doc, Model.character())
	if not (_doc["abilities"] is Dictionary):
		_doc["abilities"] = Model.character()["abilities"]
	if not (_doc["conditions"] is Array):
		_doc["conditions"] = []
	if not (_doc["light"] is Dictionary):
		_doc["light"] = {}

	_body.add_child(_build_identity())
	_body.add_child(_build_abilities())
	_body.add_child(_build_combat())
	_body.add_child(_build_senses())
	_body.add_child(_build_conditions())
	_body.add_child(_build_money())
	_body.add_child(_build_campaigns())
	_body.add_child(_build_notes())
	_body.add_child(_build_footer())
	set_deferred("scroll_vertical", keep_scroll)


func _card(title: String, content: Control) -> Control:
	return UI.card(title, content)


func _field(title: String, control: Control, min_w: float = 130.0, expand: bool = true) -> VBoxContainer:
	var v := UI.vbox([UI.label(title, "Small"), control], 3)
	v.custom_minimum_size.x = UI.s(min_w)
	if expand:
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return v


func _text(key: String, placeholder: String = "") -> LineEdit:
	return UI.line_edit(placeholder, str(_doc.get(key, "")), func(t: String) -> void: _put(key, t))


func _num(key: String, min_v: float, max_v: float, step: float = 1.0, suffix: String = "") -> SpinBox:
	var sp := UI.spin(min_v, max_v, step, float(Store.i(_doc.get(key, 0))), func(v: float) -> void: _put(key, int(v)), suffix)
	sp.custom_minimum_size.x = UI.s(84)
	return sp

# ---------------------------------------------------------------- identity

func _build_identity() -> Control:
	var images := UI.hbox([
		_image_slot("portrait_asset", [tr("Portrait"), tr("Choose a portrait from the library (right-click to remove)"), tr("Remove portrait"), tr("Choose portrait")], "portrait", 104, 132, "user"),
		_image_slot("token_asset", [tr("Token"), tr("Choose a token from the library (right-click to remove)"), tr("Remove token"), tr("Choose token")], "token", 76, 76, "circle-dot"),
	], 10)
	images.size_flags_vertical = Control.SIZE_SHRINK_BEGIN

	var name_edit := _text("name", tr("Character name"))
	name_edit.add_theme_font_size_override("font_size", UI.s(20))

	_player_opt = UI.option([])
	_player_opt.clip_text = true
	_player_opt.fit_to_longest_item = false
	_player_opt.item_selected.connect(func(_i: int) -> void:
		var old := str(_doc.get("player_id", ""))
		var value := str(UI.option_value(_player_opt))
		if value != old:
			_put("player_id", value)
			flush())                     # lists show the player right away
	_refresh_player_options()

	var status_items: Array = []
	for st in PeopleUtil.STATUSES:
		status_items.append([PeopleUtil.status_label(st), st])
	var status := UI.option(status_items, str(_doc.get("status", "active")), func(v: Variant) -> void:
		_put("status", str(v))
		flush())

	_pb_label = UI.muted("")
	_pb_label.tooltip_text = tr("Proficiency bonus at this level")
	var level := _num("level", 1, 20)
	level.value_changed.connect(func(_v: float) -> void: _update_pb())
	_update_pb()

	var fields := UI.flow([
		_field(tr("Player"), _player_opt, 150),
		_field(tr("Status"), status, 130),
		_field(tr("Species"), _suggest_field("species", tr("e.g. Dwarf"), "species"), 150),
		_field(tr("Class"), _suggest_field("class_name", tr("e.g. Fighter"), "class"), 150),
		_field(tr("Subclass"), _suggest_field("subclass", "", "subclass"), 150),
		_field(tr("Level"), UI.hbox([level, _pb_label], 6), 130, false),
		_field(tr("Background"), _suggest_field("background", "", "background"), 150),
		_field(tr("Alignment"), _suggest_field("alignment", "", "", ALIGNMENTS), 150),
	], 10)
	var right := UI.vbox([name_edit, fields], 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.panel(UI.hbox([images, right], 16), "Card")


func _update_pb() -> void:
	if _pb_label != null and is_instance_valid(_pb_label):
		_pb_label.text = tr("PB %s") % PeopleUtil.mod_text(PeopleUtil.proficiency_bonus(_doc.get("level", 1)))


func _refresh_player_options() -> void:
	if _player_opt == null or not is_instance_valid(_player_opt) or _doc.is_empty():
		return
	var items: Array = [[tr("— No player —"), ""]]
	for p in Campaigns.list_players():
		items.append([str(p["name"]) if bool(p.get("active", true)) else tr("%s (inactive)") % p["name"], str(p["id"])])
	PeopleUtil.set_options(_player_opt, items, str(_doc.get("player_id", "")))


## Clickable image well bound to a library asset id in `key`.
## texts = [caption, button tooltip, remove tooltip, picker title] (already translated)
func _image_slot(key: String, texts: Array, category: String, w: float, h: float, icon_name: String) -> Control:
	var btn := Button.new()
	btn.theme_type_variation = "Flat"
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = UI.sv(w, h)
	btn.clip_contents = true
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.tooltip_text = str(texts[1])
	LibHover.attach(btn, func(_at: Vector2) -> Variant: return str(_doc.get(key, "")))
	var frame := AppTheme.frame(AppTheme.BG, 8, AppTheme.BORDER, 1, 0, 0)
	btn.add_theme_stylebox_override("normal", frame)
	btn.add_theme_stylebox_override("pressed", frame)
	btn.add_theme_stylebox_override("hover", AppTheme.frame(AppTheme.BG, 8, AppTheme.ACCENT_DIM, 1, 0, 0))
	var placeholder := UI.icon_rect(icon_name, 30, AppTheme.FAINT)
	btn.add_child(UI.full_rect(placeholder))
	var tex := TextureRect.new()
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(UI.full_rect(tex))
	var k := UI.s(2)
	tex.offset_left = k
	tex.offset_top = k
	tex.offset_right = -k
	tex.offset_bottom = -k
	var remove := UI.icon_button("x", str(texts[2]), Callable(), 13)
	var refresh := func() -> void:
		if not is_instance_valid(tex):
			return
		var asset := str(_doc.get(key, ""))
		tex.texture = null
		placeholder.visible = true
		remove.visible = not asset.is_empty()
		if asset.is_empty():
			return
		# weak references: the sheet may be rebuilt (freed) before the thumbnail arrives
		var tex_ref: WeakRef = weakref(tex)
		var ph_ref: WeakRef = weakref(placeholder)
		var on_thumb := func(t: Texture2D) -> void:
			var target := tex_ref.get_ref() as TextureRect
			if t != null and target != null and str(_doc.get(key, "")) == asset:
				target.texture = t
				var ph := ph_ref.get_ref() as Control
				if ph != null:
					ph.visible = false
		Library.request_thumbnail(asset, on_thumb, 256)
	var assign := func(asset: String) -> void:
		_put(key, asset)
		flush()
		refresh.call()
	var owner_id := _id
	var pick := func() -> void:
		var on_pick := func(item: Dictionary) -> void:
			if _id == owner_id and item.has("id"):
				assign.call(str(item["id"]))
		AssetPicker.pick(self, {"kind": "image", "category": category}, on_pick, str(texts[3]))
	btn.pressed.connect(pick)
	btn.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT and not str(_doc.get(key, "")).is_empty():
			assign.call(""))
	remove.pressed.connect(func() -> void: assign.call(""))
	_thumb_refreshers.append(refresh)
	refresh.call()
	var caption := UI.hbox([UI.label(str(texts[0]), "Small"), UI.spacer(), remove], 2)
	caption.custom_minimum_size.y = UI.s(24)
	return UI.vbox([btn, caption], 2)


## Free-text field with an optional suggestion menu (Compendium entries of `type`, or a fixed list).
func _suggest_field(key: String, placeholder: String, type: String, fixed: Array = []) -> Control:
	var e := _text(key, placeholder)
	var b := UI.icon_button("chevron-down", tr("Suggestions") if type.is_empty() else tr("Suggestions from the compendium"), Callable(), 14)
	b.pressed.connect(func() -> void: _show_suggestions(e, key, type, fixed))
	if not type.is_empty():
		b.visible = not _suggestions(type).is_empty()
		if not _suggest_buttons.has(type):
			_suggest_buttons[type] = []
		(_suggest_buttons[type] as Array).append(b)
	return UI.hbox([e, b], 2)


func _suggestions(type: String) -> PackedStringArray:
	if _suggest_cache.has(type):
		return _suggest_cache[type]
	var seen := {}
	var names := PackedStringArray()
	for row in Compendium.search("", [type], 2000):
		var n := str(row.get("name", "")).strip_edges()
		if not n.is_empty() and not seen.has(n.to_lower()):
			seen[n.to_lower()] = true
			names.append(n)
	names.sort()
	_suggest_cache[type] = names
	return names


func _show_suggestions(e: LineEdit, key: String, type: String, fixed: Array) -> void:
	var names: Array = fixed.map(func(n: Variant) -> String: return tr(str(n))) if type.is_empty() else Array(_suggestions(type))
	var typed := e.text.strip_edges().to_lower()
	if not typed.is_empty():
		var hits: Array = names.filter(func(n: Variant) -> bool: return str(n).to_lower().contains(typed) and str(n).to_lower() != typed)
		if not hits.is_empty():
			names = hits
	if names.is_empty():
		return
	var items: Array = []
	for n: Variant in names.slice(0, 40):
		var value := str(n)
		items.append([value, "", _apply_suggestion.bind(e, key, value, _id)])
	UI.context_menu(self, items)


func _apply_suggestion(e: LineEdit, key: String, value: String, owner_id: String) -> void:
	if is_instance_valid(e) and _id == owner_id:
		e.text = value
		_put(key, value)


func _on_compendium_changed() -> void:
	_suggest_cache.clear()
	for type: String in _suggest_buttons:
		var has := not _suggestions(type).is_empty()
		for b: Variant in _suggest_buttons[type]:
			if is_instance_valid(b):
				(b as Button).visible = has

# ---------------------------------------------------------------- abilities

func _build_abilities() -> Control:
	var abilities: Dictionary = _doc["abilities"]
	var row := UI.flow([], 8)
	for a in PeopleUtil.ABILITIES:
		var score := Store.i(abilities.get(a, 10), 10)
		var title := UI.label(PeopleUtil.ability_label(a), "Small")
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var mod := UI.label(PeopleUtil.mod_text(PeopleUtil.ability_mod(score)), "H2")      # H1 may have a face whose 0 looks like an O
		mod.add_theme_font_size_override("font_size", UI.s(24))
		mod.add_theme_color_override("font_color", AppDesign.color("title") if AppDesign.active() else AppTheme.TEXT)
		mod.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_mod_labels[a] = mod
		var sp := UI.spin(1, 30, 1, score, func(v: float) -> void: _set_ability(a, int(v)))
		sp.alignment = HORIZONTAL_ALIGNMENT_CENTER
		sp.custom_minimum_size.x = UI.s(78)
		var box := UI.panel(UI.vbox([title, mod, sp], 2), "Inset")
		box.tooltip_text = PeopleUtil.ability_name(a)
		box.custom_minimum_size.x = UI.s(96)
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(box)
	return _card(tr("Ability scores"), UI.vbox([row, _build_save_profs()], 8))


# gengap (wave 8): saving throw proficiencies (`save_proficiencies: ["dex", "int"]`, read by dice/ SaveBonus).
# Empty = derived from the class (SRD 5.2 class table) — the hint says which ones.
func _build_save_profs() -> Control:
	if not (_doc.get("save_proficiencies") is Array):
		_doc["save_proficiencies"] = []
	var chips := UI.flow([], 6)
	for a: String in PeopleUtil.ABILITIES:
		var chip := UI.chip(PeopleUtil.ability_label(a), (_doc["save_proficiencies"] as Array).has(a), func(on: bool) -> void:
			var list: Array = _doc["save_proficiencies"]
			if on and not list.has(a):
				list.append(a)
			elif not on:
				list.erase(a)
			var ordered: Array = []
			for k: String in PeopleUtil.ABILITIES:
				if list.has(k):
					ordered.append(k)
			_doc["save_proficiencies"] = ordered
			_update_save_hint()
			_touch())
		chip.tooltip_text = PeopleUtil.ability_name(a)
		chips.add_child(chip)
	_save_hint = UI.muted("", true)
	_update_save_hint()
	return UI.vbox([UI.label(tr("Saving throw proficiencies"), "Small"), chips, _save_hint], 4)


func _update_save_hint() -> void:
	if _save_hint == null or not is_instance_valid(_save_hint):
		return
	if not (_doc.get("save_proficiencies", []) as Array).is_empty():
		_save_hint.text = tr("Set by hand: used for saving throws in the dice tray.")
		return
	var derived := PeopleUtil.class_save_proficiencies(str(_doc.get("class_name", "")))
	if derived.is_empty():
		_save_hint.text = tr("None chosen. The class is unknown, so saving throws get no proficiency bonus.")
	else:
		var names: Array[String] = []
		for a: String in derived:
			names.append(PeopleUtil.ability_label(a))
		_save_hint.text = tr("None chosen: taken from the class (%s). Choose them here for feats or multiclassing.") % ", ".join(names)


func _set_ability(a: String, score: int) -> void:
	(_doc["abilities"] as Dictionary)[a] = score
	var l: Label = _mod_labels.get(a)
	if l != null and is_instance_valid(l):
		l.text = PeopleUtil.mod_text(PeopleUtil.ability_mod(score))
	_touch()

# ---------------------------------------------------------------- combat

func _build_combat() -> Control:
	var pp := _num("passive_perception", 0, 40)
	pp.tooltip_text = tr("10 + Wisdom (Perception)")
	var dc := _num("spell_save_dc", 0, 40)
	dc.tooltip_text = tr("0 = not a spellcaster")
	var stats := UI.flow([
		_field(tr("Armor class"), _num("ac", 0, 40), 110),
		_field(tr("Initiative"), _num("init_bonus", -10, 30), 110),
		_field(tr("Speed"), _speed(), 110),
		_field(I18n.t("Passive perception##short"), pp, 110),
		_field(tr("Spell save DC"), dc, 110),
	], 10)

	_hp_bar = ProgressBar.new()
	_hp_bar.show_percentage = false
	_hp_bar.custom_minimum_size.y = UI.s(24)
	_hp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hp_label = UI.label("")
	_hp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hp_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hp_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	_hp_label.add_theme_constant_override("shadow_offset_y", UI.s(1))
	_hp_bar.add_child(UI.full_rect(_hp_label))

	for key: String in ["hp", "hp_max", "hp_temp"]:
		var sp := UI.spin(0, 9999, 1, float(Store.i(_doc.get(key, 0))), func(v: float) -> void: _set_hp(key, int(v)))
		sp.custom_minimum_size.x = UI.s(84)
		_hp_spins[key] = sp
	_hp_amount = UI.spin(1, 999, 1, 1)
	_hp_amount.custom_minimum_size.x = UI.s(78)
	_hp_amount.tooltip_text = tr("Amount of damage / healing")
	var dmg := UI.button(tr("Damage"), "minus", func() -> void: _hp_change(-int(_hp_amount.value)), "Danger", tr("Deal damage (temporary HP first)"))
	var heal := UI.button(tr("Heal"), "plus", func() -> void: _hp_change(int(_hp_amount.value)), "", tr("Restore hit points"))
	var full := UI.button(tr("Full"), "heart-pulse", func() -> void: _hp_change(99999), "Flat", tr("Heal to maximum"))
	# one unbreakable group: the outer flow wraps the whole field in narrow windows
	var quick := UI.hbox([_hp_amount, dmg, heal, full], 6)
	var hp_row := UI.flow([
		_field(tr("Current"), _hp_spins["hp"], 90, false),
		_field(tr("Maximum"), _hp_spins["hp_max"], 90, false),
		_field(tr("Temporary"), _hp_spins["hp_temp"], 90, false),
		_field(tr("Quick adjust"), quick, 200),
	], 10)
	var death := _build_death_saves()
	_update_hp()
	return _card(tr("Combat"), UI.vbox([stats, UI.sep(), UI.label(tr("Hit points"), "Small"), _hp_bar, hp_row, death], 8))


# integrate (wave 8, remotegap-fix request): death saves on the sheet — the same additive key the phones write
# (`death_saves: {success, fail}`, RemoteApi.DEATH_KEY). SRD 5.2 (CC-BY-4.0), own words: at 0 HP each failed save,
# and each hit taken, is one failure; three successes = stable, three failures = dead; any healing ends them.
const DEATH_KEY := "death_saves"


func _build_death_saves() -> Control:
	_death_label = UI.label("")
	_death_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var succ := UI.button(tr("Success"), "check", func() -> void: _death_step("success"), "Flat", tr("Add a successful death save"))
	var fail := UI.button(tr("Failure"), "x", func() -> void: _death_step("fail"), "Flat", tr("Add a failed death save"))
	var reset := UI.button("", "rotate-ccw", func() -> void: _death_step("reset"), "Flat", tr("Reset the death saves"))
	var row := UI.flow([_death_label, UI.hbox([succ, fail, reset], 6)], 10)
	_death_box = UI.collapsible(UI.vbox([UI.label(tr("Death saves"), "Small"), row], 6), _is_dying())
	return _death_box


func _is_dying() -> bool:
	return Store.i(_doc.get("hp", 0)) <= 0 and Store.i(_doc.get("hp_max", 0)) > 0 and str(_doc.get("status", "active")) != "dead"


static func death_counts(doc: Dictionary) -> Dictionary:
	var d: Variant = doc.get(DEATH_KEY, {})
	if Store.i(doc.get("hp", 0)) > 0 or not (d is Dictionary):
		return {"success": 0, "fail": 0}
	return {"success": clampi(Store.i((d as Dictionary).get("success", 0)), 0, 3), "fail": clampi(Store.i((d as Dictionary).get("fail", 0)), 0, 3)}


## op: success | fail | reset (one step; the sheet saves after its usual debounce).
func _death_step(op: String) -> void:
	if not _is_dying():
		return
	var d := death_counts(_doc)
	match op:
		"success":
			d["success"] = mini(3, int(d["success"]) + 1)
		"fail":
			d["fail"] = mini(3, int(d["fail"]) + 1)
		_:
			d = {"success": 0, "fail": 0}
	_doc[DEATH_KEY] = d
	_update_hp()
	_touch()


func _update_death() -> void:
	if _death_box == null or not is_instance_valid(_death_box):
		return
	var dying := _is_dying()
	_death_box.expanded = dying
	if not dying:
		return
	var d := death_counts(_doc)
	var s := int(d["success"])
	var f := int(d["fail"])
	var state := tr("dying")
	var col := AppTheme.WARNING
	if f >= 3:
		state = tr("dead – three failures")
		col = AppTheme.DANGER
	elif s >= 3:
		state = tr("stable – three successes")
		col = AppTheme.SUCCESS
	# "Successes ●○○   Failures ●●○  · dying" (no count grammar to get wrong)
	_death_label.text = "%s %s   %s %s  · %s" % [tr("Successes"), "●".repeat(s) + "○".repeat(3 - s), tr("Failures"), "●".repeat(f) + "○".repeat(3 - f), state]
	_death_label.tooltip_text = tr("%d of 3 successes, %d of 3 failures") % [s, f]
	_death_label.add_theme_color_override("font_color", col)


func _set_hp(key: String, value: int) -> void:
	_doc[key] = value
	if key == "hp_max" and Store.i(_doc.get("hp", 0)) > value:
		_doc["hp"] = value
	if Store.i(_doc.get("hp", 0)) > 0:
		_doc.erase(DEATH_KEY)       # integrate (wave 8): back on their feet → death saves end
	_update_hp()
	_touch()


func _hp_change(delta: int) -> void:
	var was_dying := _is_dying()
	if delta < 0:
		PeopleUtil.apply_damage(_doc, -delta)
		if was_dying:
			_death_step("fail")      # integrate (wave 8): a hit at 0 HP is a failed death save
	else:
		PeopleUtil.apply_heal(_doc, delta)
	if Store.i(_doc.get("hp", 0)) > 0:
		_doc.erase(DEATH_KEY)
	_update_hp()
	_touch()


func _update_hp() -> void:
	if _hp_bar == null or not is_instance_valid(_hp_bar):
		return
	for key: String in _hp_spins:
		var sp: SpinBox = _hp_spins[key]
		if is_instance_valid(sp) and int(sp.value) != Store.i(_doc.get(key, 0)):
			sp.set_value_no_signal(float(Store.i(_doc.get(key, 0))))
	var frac := PeopleUtil.hp_fraction(_doc)
	_hp_bar.max_value = 1.0
	_hp_bar.step = 0.001
	_hp_bar.value = frac
	_hp_bar.add_theme_stylebox_override("fill", AppTheme.bar(PeopleUtil.hp_color(frac).darkened(0.15)))
	var txt := PeopleUtil.hp_text(_doc)
	if Store.i(_doc.get("hp", 0)) <= 0 and Store.i(_doc.get("hp_max", 0)) > 0:
		txt = tr("%s  ·  down") % txt
	_hp_label.text = txt
	# the text runs over the filled part and the empty track: a colour + outline that read on both
	var ink: Array = PeopleUtil.hp_text_colors(PeopleUtil.hp_track_color(), PeopleUtil.hp_color(frac).darkened(0.15))
	_hp_label.add_theme_color_override("font_color", ink[0])
	_hp_label.add_theme_color_override("font_outline_color", ink[1])
	_hp_label.add_theme_constant_override("outline_size", UI.s(3))
	_hp_label.add_theme_color_override("font_shadow_color", Color.TRANSPARENT)
	_update_death()

# ---------------------------------------------------------------- senses / light

func _build_senses() -> Control:
	_dv_hint = UI.muted("")
	_vr_hint = UI.muted("")
	var on_dv := func(v: float) -> void:
		_put("darkvision", PeopleUtil.ft_to_cells(v))
		_update_sense_hints()
	var dv := UI.spin(0, 1000, 5, PeopleUtil.cells_to_ft(_doc.get("darkvision", 0.0)), on_dv, " ft")
	dv.tooltip_text = tr("Entered in feet, stored in cells (5 ft = 1 cell). 0 = no darkvision.")
	var on_vr := func(v: float) -> void:
		_put("vision_range", PeopleUtil.ft_to_cells(v))
		_update_sense_hints()
	var vr := UI.spin(0, 5000, 5, PeopleUtil.cells_to_ft(_doc.get("vision_range", 0.0)), on_vr, " ft")
	vr.tooltip_text = tr("Maximum sight range on the map. 0 = unlimited (limited only by light and walls).")
	var sizes: Array = PeopleUtil.token_sizes()
	var cur_size := Store.f(_doc.get("token_size", 1.0), 1.0)
	var known := false
	for s: Array in sizes:
		if is_equal_approx(float(s[1]), cur_size):
			cur_size = float(s[1])
			known = true
	if not known:
		sizes.append([tr("Custom size (%s)") % PeopleUtil.cells_text(cur_size), cur_size])
	var size_opt := UI.option(sizes, cur_size, func(v: Variant) -> void: _put("token_size", float(v)))
	var senses := UI.flow([
		_field(tr("Darkvision"), UI.hbox([dv, _dv_hint], 8), 220, false),
		_field(tr("Vision range"), UI.hbox([vr, _vr_hint], 8), 220, false),
		_field(tr("Token size"), size_opt, 200, false),
	], 14)
	_update_sense_hints()

	_light_opt = UI.option([])
	_light_opt.item_selected.connect(func(_i: int) -> void: _on_light_selected(str(UI.option_value(_light_opt))))
	_light_box = UI.flow([], 10)
	_light_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_refresh_light()
	var languages := _text("languages", tr("Common, Elvish, Dwarvish …"))
	return _card(tr("Senses & light"), UI.vbox([
		senses,
		UI.hbox([_field(tr("Carried light"), _light_opt, 230, false), _light_box], 14),
		_field(tr("Languages"), languages),
	], 10))


func _update_sense_hints() -> void:
	var dv := Store.f(_doc.get("darkvision", 0.0))
	var vr := Store.f(_doc.get("vision_range", 0.0))
	_dv_hint.text = ("= " + PeopleUtil.cells_text(dv)) if dv > 0.0 else tr("none")
	_vr_hint.text = ("= " + PeopleUtil.cells_text(vr)) if vr > 0.0 else tr("unlimited")


func _refresh_light() -> void:
	var items: Array = [[tr("No light"), "none"]]
	for p in PeopleUtil.light_presets():
		items.append([p["name"], p["value"]])
	items.append([tr("Custom light …"), "custom"])
	var value := PeopleUtil.light_value(_doc.get("light"))
	PeopleUtil.set_options(_light_opt, items, value)
	UI.clear(_light_box)
	var light: Dictionary = _doc["light"]
	if value == "none":
		return
	if value != "custom":
		var info := UI.muted(PeopleUtil.light_summary(light))
		var adjust := UI.button(tr("Customize"), "sliders-horizontal", func() -> void: _on_light_selected("custom"), "Flat", tr("Adjust this light's values freely"))
		var row := UI.hbox([_swatch(str(light.get("color", "#ffffff"))), info, adjust], 8)
		_light_box.add_child(_field(" ", row, 200, false))
		return
	var holder := {}
	var on_bright := func(v: float) -> void:
		var l: Dictionary = _doc["light"]
		l["bright"] = PeopleUtil.ft_to_cells(v)
		if Store.f(l.get("dim", 0.0)) < Store.f(l["bright"]):
			l["dim"] = l["bright"]
			(holder["dim"] as SpinBox).set_value_no_signal(v)
		_touch()
	var on_dim := func(v: float) -> void:
		var l: Dictionary = _doc["light"]
		l["dim"] = PeopleUtil.ft_to_cells(v)
		if Store.f(l.get("bright", 0.0)) > Store.f(l["dim"]):
			l["bright"] = l["dim"]
			(holder["bright"] as SpinBox).set_value_no_signal(v)
		_touch()
	var bright := UI.spin(0, 1000, 5, PeopleUtil.cells_to_ft(light.get("bright", 0)), on_bright, " ft")
	var dim := UI.spin(0, 1000, 5, PeopleUtil.cells_to_ft(light.get("dim", 0)), on_dim, " ft")
	holder["bright"] = bright
	holder["dim"] = dim
	dim.tooltip_text = tr("Total radius including the bright area")
	var color := UI.color_button(str(light.get("color", "#ffb561")), func(c: String) -> void:
		(_doc["light"] as Dictionary)["color"] = c
		_touch())
	var anim: Dictionary = light.get("anim", {}) if light.get("anim") is Dictionary else {}
	var anim_items: Array = []
	for a: String in Model.LIGHT_ANIMS:
		anim_items.append([tr(str(ANIM_LABELS.get(a, a))), a])
	var anim_opt := UI.option(anim_items, str(anim.get("type", "none")), func(v: Variant) -> void:
		var l: Dictionary = _doc["light"]
		if not (l.get("anim") is Dictionary):
			l["anim"] = {"type": "none", "speed": 1.0, "intensity": 0.5}
		(l["anim"] as Dictionary)["type"] = str(v)
		_touch())
	_light_box.add_child(_field(tr("Bright"), bright, 90, false))
	_light_box.add_child(_field(tr("Dim up to"), dim, 90, false))
	_light_box.add_child(_field(tr("Color"), color, 50, false))
	_light_box.add_child(_field(tr("Animation"), anim_opt, 120, false))


func _swatch(color: String) -> Control:
	var r := TextureRect.new()
	r.texture = UI.disc_texture(UI.s(14), Store.color(color))
	r.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	return r


func _on_light_selected(value: String) -> void:
	var current: Dictionary = _doc["light"]
	match value:
		"none":
			_doc["light"] = {}
		"custom":
			var l := PeopleUtil.normalize_light(current)
			l["preset_id"] = ""
			l["preset"] = ""
			l["name"] = ""
			_doc["light"] = l
		_:
			var l := PeopleUtil.light_from_preset(value)
			if l.is_empty():
				App.toast(tr("This light preset is no longer in the library."), "warning")
			else:
				_doc["light"] = l
	_touch()
	_refresh_light()

# ---------------------------------------------------------------- conditions / campaigns / notes

func _build_conditions() -> Control:
	var conditions: Array = _doc["conditions"]
	var chips := UI.flow([], 6)
	var exh_level := PeopleUtil.exhaustion_level(conditions)
	for cond: String in Model.CONDITIONS:
		if cond == "Exhaustion":
			continue                     # gengap (wave 8): own control with a level below
		var chip := UI.chip(PeopleUtil.condition_label(cond), conditions.has(cond), func(on: bool) -> void:
			var list: Array = _doc["conditions"]
			if on and not list.has(cond):
				list.append(cond)
			elif not on:
				list.erase(cond)
			_touch())
		PeopleUtil.style_chip(chip)
		chip.tooltip_text = cond
		chips.add_child(chip)
	# gengap (wave 8): Exhaustion with its level (SRD 5.2: −2 per level on every d20 test, level 6 = death).
	# Stored in `conditions` as "Exhaustion" (level 1) / "Exhaustion N" — the format dice/ SaveBonus reads.
	var effect := UI.muted("")
	var show_effect := func() -> void:
		var lv := PeopleUtil.exhaustion_level(_doc["conditions"])
		effect.text = tr("%d on every d20 test") % (-2 * lv) if lv > 0 else ""
	_exh_spin = UI.spin(1, 6, 1, maxi(1, exh_level), func(v: float) -> void:
		if PeopleUtil.exhaustion_level(_doc["conditions"]) > 0:
			PeopleUtil.set_exhaustion(_doc["conditions"], int(v))
			show_effect.call()
			_touch())
	_exh_spin.custom_minimum_size.x = UI.s(70)
	_exh_spin.editable = exh_level > 0
	_exh_spin.tooltip_text = tr("Exhaustion level (1–6): −2 per level on every d20 test")
	var exh_chip := UI.chip(PeopleUtil.condition_label("Exhaustion"), exh_level > 0, func(on: bool) -> void:
		PeopleUtil.set_exhaustion(_doc["conditions"], int(_exh_spin.value) if on else 0)
		_exh_spin.editable = on
		show_effect.call()
		_touch())
	PeopleUtil.style_chip(exh_chip)
	exh_chip.tooltip_text = "Exhaustion"
	show_effect.call()
	var exh_row := UI.hbox([exh_chip, UI.muted(I18n.t("Level##exhaustion")), _exh_spin, effect], 6)
	return _card(tr("Conditions"), UI.vbox([chips, exh_row], 8))


## Speed stays entered in feet; the campaign's own unit is in the tooltip.
func _speed() -> Control:
	var sp := _num("speed", 0, 300, 5, " ft")
	var tip := func(_v: float = 0.0) -> void:
		var t := CampaignUnits.feet(CampaignUnits.campaign_of(_id), sp.value)
		sp.tooltip_text = "" if t == "%d ft" % roundi(sp.value) else t
	sp.value_changed.connect(tip)
	tip.call()
	return sp


## Purses (one per unfinished campaign, because each can have its own coins) and the counters of the house rules.
func _build_money() -> Control:
	_money_box = UI.vbox([], 12)
	_refresh_money()
	return _card(tr("Money & supplies"), _money_box)


func _refresh_money() -> void:
	if _money_box == null or not is_instance_valid(_money_box) or CampaignUi.text_focus_inside(_money_box):
		return
	UI.clear(_money_box)
	var mine: Array = []
	for c in Campaigns.list_campaigns():
		if PeopleUtil.is_member(c, _id) and str(c.get("status", "")) != "finished":
			mine.append(c)
	var fields := {}
	for c: Dictionary in mine:
		for f: Array in CampaignRules.supplies(str(c["id"])):
			fields[str(f[0])] = str(f[1])
	if not fields.is_empty():
		var row := UI.flow([], 10)
		for key: String in fields:
			row.add_child(_field(str(fields[key]), _num(key, 0, 9999), 110))
		_money_box.add_child(row)
	var purses: Array = mine.map(func(c: Dictionary) -> Array: return [str(c["id"]), str(c["name"])])
	if purses.is_empty():
		purses = [["", ""]]
	for p: Array in purses:
		var ed := PurseEditor.new()
		ed.setup(str(p[0]), _doc, _touch)
		if purses.size() > 1:
			var l := UI.label(str(p[1]), "Muted")
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			_money_box.add_child(UI.vbox([l, ed], 4))
		else:
			_money_box.add_child(ed)


func _build_campaigns() -> Control:
	_campaign_box = UI.flow([], 6)
	_refresh_campaign_chips()
	return _card(tr("Campaigns"), _campaign_box)


func _refresh_campaign_chips() -> void:
	if _campaign_box == null or not is_instance_valid(_campaign_box) or _id.is_empty():
		return
	UI.clear(_campaign_box)
	var campaigns := Campaigns.list_campaigns()
	if campaigns.is_empty():
		_campaign_box.add_child(UI.muted(tr("No campaigns yet. You create campaigns under “Campaigns”.")))
		return
	for c in campaigns:
		var cid := str(c["id"])
		var chip := UI.chip(str(c["name"]), PeopleUtil.is_member(c, _id), func(on: bool) -> void: _set_campaign(cid, on))
		PeopleUtil.style_chip(chip)
		chip.tooltip_text = tr("Character takes part in this campaign")
		_campaign_box.add_child(chip)


func _set_campaign(campaign_id: String, on: bool) -> void:
	var c: Dictionary = Campaigns.get_campaign(campaign_id)
	if c.is_empty() or _id.is_empty():
		return
	flush()                                  # membership derives player_ids from the saved player
	if PeopleUtil.set_membership(c, _id, on):
		_saving = true
		Campaigns.save_campaign(c)
		_saving = false
		_refresh_money.call_deferred()


func _build_notes() -> Control:
	_notes = MarkdownEditor.new()
	_notes.term_place = "sheet"
	_notes.custom_minimum_size.y = UI.s(300)
	_notes.text = str(_doc.get("notes", ""))
	_notes.set_mode("edit" if str(_doc.get("notes", "")).is_empty() else "split")
	var owner_id := _id
	_notes.text_changed.connect(func(t: String) -> void:
		if _id == owner_id:
			_put("notes", t))
	return _card(tr("Notes"), _notes)


func _build_footer() -> Control:
	var info := UI.muted(tr("Last changed: %s") % PeopleUtil.datetime_text(str(_doc.get("updated", ""))))
	var dup := UI.button(tr("Duplicate"), "copy", _duplicate, "Flat", tr("Create a copy of this character"))
	var del := UI.button(tr("Delete character"), "trash-2", _delete, "Danger")
	var pack := UI.button(tr("Export as package …"), "package", func() -> void: PkgBuildDialog.open(self, [["characters", str(_doc["id"])]]), "Flat",
		tr("As a pregenerated character for others: without player, campaign and money"))   # wiki stage 6
	info.clip_text = true
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([info, pack, dup, del])


func _duplicate() -> void:
	if _id.is_empty():
		return
	flush()
	var copy: Dictionary = _doc.duplicate(true)
	copy["id"] = Store.new_id()
	copy["name"] = tr("%s (copy)") % str(_doc.get("name", ""))
	copy["created"] = Store.now_iso()
	Campaigns.save_character(copy)
	App.toast(tr("Character duplicated."), "success")
	character_requested.emit(str(copy["id"]))


func _delete() -> void:
	if _id.is_empty():
		return
	var id := _id
	var on_ok := func() -> void:
		if _id == id:
			clear()
		Campaigns.delete_character(id)
		App.toast(tr("Character deleted."), "info")
	UI.confirm(self, tr("Delete character"), tr("Delete “%s”? The character will be removed from all campaigns.") % _doc.get("name", ""), on_ok, tr("Delete"))
