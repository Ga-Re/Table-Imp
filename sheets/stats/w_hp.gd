extends SheetWidget
## Hit points (design 4.4 "hp"): HP bar, current / maximum / temporary hit points and the damage / heal field. Current HP
## and temporary HP are table state (always editable). The maximum is a rules value: read-only with the parts tooltip while
## the rules helper is on, an own value in free mode. Damage at 0 HP counts as a failed death save (SheetActions).
## params.compact: bar + quick field + the three numbers in one wrapping row (also in "play").
## Hooks: "hp_spins" -> this widget (its `hp_spins` {hp, hp_max, hp_temp: SpinBox}), "hp_spins.<key>" -> one SpinBox,
## "hp_amount" -> the amount SpinBox of the damage / heal field.

const H := preload("res://sheets/stats/stat_kit.gd")

var hp_spins: Dictionary = {}
var _bar: ProgressBar
var _bar_label: Label
var _amount: SpinBox
var _max_extra: HBoxContainer
var _quick: Control


func _build() -> void:
	add_theme_constant_override("separation", UI.s(6))
	_bar = ProgressBar.new()
	_bar.name = "HpBar"
	_bar.show_percentage = false
	_bar.custom_minimum_size.y = UI.s(22)
	_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bar.max_value = 1.0
	_bar.step = 0.001
	_bar_label = UI.label("")
	_bar_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_bar_label.clip_text = true
	_bar.add_child(UI.full_rect(_bar_label))
	add_child(_bar)
	for key: String in ["hp", "hp_max", "hp_temp"]:
		var sp := UI.spin(0, 9999, 1, 0)
		sp.name = "Spin_" + key
		sp.custom_minimum_size.x = UI.s(76)
		sp.value_changed.connect(_on_spin.bind(key))
		hp_spins[key] = sp
	_max_extra = UI.hbox([], 2)
	_amount = UI.spin(1, 999, 1, 1)
	_amount.name = "Amount"
	_amount.custom_minimum_size.x = UI.s(70)
	_amount.tooltip_text = I18n.t("Amount of damage / healing")
	var dmg := UI.button(I18n.t("Damage"), "minus", func() -> void: hp_change(-int(_amount.value)), "Danger", I18n.t("Deal damage (temporary HP first)"))
	dmg.name = "Damage"
	var heal := UI.button(I18n.t("Heal"), "plus", func() -> void: hp_change(int(_amount.value)), "", I18n.t("Restore hit points"))
	heal.name = "Heal"
	var full := UI.button(I18n.t("Full"), "heart-pulse", func() -> void: hp_change(99999), "Flat", I18n.t("Heal to maximum"))
	full.name = "Full"
	_quick = UI.flow([_amount, dmg, heal, full], 6)
	_quick.name = "Quick"
	var nums := UI.flow([
		H.field(I18n.t("Current"), hp_spins["hp"]),
		H.field(I18n.t("Maximum"), UI.hbox([hp_spins["hp_max"], _max_extra], 2)),
		H.field(I18n.t("Temporary"), hp_spins["hp_temp"]),
	], 10)
	nums.name = "Numbers"
	if _compact():
		add_child(UI.flow([nums, _quick], 10))
	else:
		add_child(nums)
		add_child(_quick)
	for b: Variant in [_amount, dmg, heal, full]:
		(b as Control).visible = editable()


func refresh() -> void:
	if session == null or _bar == null:
		return
	var doc := session.doc
	for key: String in hp_spins:
		var sp: SpinBox = hp_spins[key]
		var v := Store.i(doc.get(key, 0))
		if int(sp.value) != v:
			sp.set_value_no_signal(float(v))
		sp.editable = editable()
	var mx: SpinBox = hp_spins["hp_max"]
	mx.editable = H.free_edit(self)
	mx.tooltip_text = H.parts_text(session, I18n.t("Hit point maximum"), doc.get("hp_max", 0), SheetDoc.dig(session.derived, ["hp_max", "parts"]))
	UI.clear(_max_extra)
	if H.free_edit(self) and not H.override_of(session, "hp_max").is_empty():
		_max_extra.add_child(UI.icon_button("rotate-ccw", I18n.t("Back to the rule value"), func() -> void: H.report(session.set_value("hp_max", null)), 14))
	var m := H.marker(self, "hp_max")
	if m != null:
		_max_extra.add_child(m)
	var frac := PeopleUtil.hp_fraction(doc)
	HpMotion.glide(_bar, "ch:" + str(doc.get("id", "")), frac)
	_bar.add_theme_stylebox_override("fill", AppTheme.bar(PeopleUtil.hp_color(frac).darkened(0.15)))
	var txt := PeopleUtil.hp_text(doc)
	if Store.i(doc.get("hp", 0)) <= 0 and Store.i(doc.get("hp_max", 0)) > 0:
		txt = I18n.t("%s  ·  down") % txt
	_bar_label.text = txt
	var ink: Array = PeopleUtil.hp_text_colors(PeopleUtil.hp_track_color(), PeopleUtil.hp_color(frac).darkened(0.15))
	_bar_label.add_theme_color_override("font_color", ink[0])
	_bar_label.add_theme_color_override("font_outline_color", ink[1])
	_bar_label.add_theme_constant_override("outline_size", UI.s(3))


func hook(hook_name: String) -> Object:
	var n := hook_name.trim_prefix("_")
	if n == "hp_spins":
		return self
	if n.begins_with("hp_spins.") or n.begins_with("hp_spin."):
		return hp_spins.get(n.get_slice(".", 1))
	if n == "hp_amount":
		return _amount
	return null


## Damage (delta < 0) or healing (delta > 0) through the session (host hook _hp_change). 99999 = heal to the maximum.
func hp_change(delta: int) -> Dictionary:
	if delta == 0 or session == null:
		return {"ok": false}
	if delta < 0:
		return H.report(session.act("damage", {"amount": -delta}))
	var gap := Store.i(session.doc.get("hp_max", 0)) - Store.i(session.doc.get("hp", 0))
	var amount := mini(delta, gap) if delta >= 99999 else delta
	if amount <= 0:
		return {"ok": true}
	return H.report(session.act("heal", {"amount": amount}))


func _compact() -> bool:
	return bool(params.get("compact", false)) or place == "play"


func _on_spin(v: float, key: String) -> void:
	if session == null or int(v) == Store.i(session.doc.get(key, 0)):
		return
	match key:
		"hp_temp":
			H.report(session.act("set_temp", {"value": int(v)}))
		"hp":
			H.report(session.set_value("hp", int(v)))
		"hp_max":
			H.report(session.set_value("hp_max", int(v)))
