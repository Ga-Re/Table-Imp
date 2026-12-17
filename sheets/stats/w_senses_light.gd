extends SheetWidget
## Senses, token and carried light (design 4.4 "senses_light"): darkvision (a rules value – read-only with the helper on,
## an own value in free mode; entered in feet), other senses of the rules, the vision range on the map, the token size and
## the carried light (built-in and library presets or a custom light). Vision range, token size and light are table state.
## Distances are entered in feet; the campaign's own unit is shown next to them.

const H := preload("res://sheets/stats/stat_kit.gd")
const ANIM_LABELS := {"none": "Steady", "torch": "Torch", "flicker": "Flicker", "pulse": "Pulse", "candle": "Candle", "magic": "Magical",
	"lightning": "Lightning"}

var _body: VBoxContainer


func _build() -> void:
	_body = UI.vbox([], 10)
	add_child(_body)


func refresh() -> void:
	if session == null or _body == null:
		return
	UI.clear(_body)
	var cid := session.campaign_id()
	var senses := UI.flow([], 14)
	senses.name = "Senses"
	var dv_title := I18n.t("Darkvision")
	var dv := H.value_field(self, "darkvision_ft", dv_title, [], {"min": 0, "max": 1000, "step": 5, "suffix": " ft", "width": 96,
		"shown": func(v: Variant) -> String: return CampaignUnits.feet(cid, Store.f(v)) if Store.i(v) > 0 else I18n.t("none"),
		"tip": I18n.t("Entered in feet, stored in cells (5 ft = 1 cell). 0 = no darkvision.")})
	senses.add_child(H.field(dv_title, dv))
	var other := H.dict(session.derived.get("senses"))
	for k: Variant in other:
		var ft := Store.i(other[k])
		if ft > 0:
			senses.add_child(H.field(_sense_name(str(k)), UI.label(CampaignUnits.feet(cid, float(ft)))))
	var vr_hint := UI.muted(_cells_hint(Store.f(session.doc.get("vision_range", 0.0)), I18n.t("unlimited")))
	var vr := UI.spin(0, 5000, 5, PeopleUtil.cells_to_ft(session.doc.get("vision_range", 0.0)), func(v: float) -> void:
		H.report(session.set_value("vision_range", PeopleUtil.ft_to_cells(v))), " ft")
	vr.name = "VisionRange"
	vr.custom_minimum_size.x = UI.s(96)
	vr.editable = editable()
	vr.tooltip_text = I18n.t("Maximum sight range on the map. 0 = unlimited (limited only by light and walls).")
	senses.add_child(H.field(I18n.t("Vision range"), UI.hbox([vr, vr_hint], 6)))
	senses.add_child(H.field(I18n.t("Token size"), _token_size()))
	_body.add_child(senses)
	_body.add_child(_light())


## Picks a light preset (host hook _on_light_selected): "none" | "custom" | "builtin:<key>" | "lib:<id>".
func light_selected(value: String) -> Dictionary:
	var current: Dictionary = session.doc.get("light") if session.doc.get("light") is Dictionary else {}
	var l: Dictionary = {}
	match value:
		"none":
			l = {}
		"custom":
			l = PeopleUtil.normalize_light(current)
			l["preset_id"] = ""
			l["preset"] = ""
			l["name"] = ""
		_:
			l = PeopleUtil.light_from_preset(value)
			if l.is_empty():
				App.toast(I18n.t("This light preset is no longer in the library."), "warning")
				return {"ok": false}
	return H.report(session.set_value("light", l))


func _sense_name(k: String) -> String:
	match k:
		"blindsight":
			return I18n.t("Blindsight")
		"tremorsense":
			return I18n.t("Tremorsense")
		"truesight":
			return I18n.t("Truesight")
	return RuleSet.pretty(k)


func _cells_hint(cells: float, zero: String) -> String:
	return ("= " + PeopleUtil.cells_text(cells)) if cells > 0.0 else zero


func _token_size() -> Control:
	var sizes: Array = PeopleUtil.token_sizes()
	var cur := Store.f(session.doc.get("token_size", 1.0), 1.0)
	var known := false
	for s: Array in sizes:
		if is_equal_approx(float(s[1]), cur):
			cur = float(s[1])
			known = true
	if not known:
		sizes.append([I18n.t("Custom size (%s)") % PeopleUtil.cells_text(cur), cur])
	var o := UI.option(sizes, cur, func(v: Variant) -> void: H.report(session.set_value("token_size", float(v))))
	o.name = "TokenSize"
	o.disabled = not editable()
	return o


func _light() -> Control:
	var light: Dictionary = session.doc.get("light") if session.doc.get("light") is Dictionary else {}
	var value := PeopleUtil.light_value(light)
	var items: Array = [[I18n.t("No light"), "none"]]
	for p: Dictionary in PeopleUtil.light_presets():
		items.append([p["name"], p["value"]])
	items.append([I18n.t("Custom light …"), "custom"])
	var opt := UI.option([])
	opt.name = "Light"
	opt.clip_text = true
	opt.fit_to_longest_item = false
	opt.custom_minimum_size.x = UI.s(150)
	PeopleUtil.set_options(opt, items, value)
	opt.item_selected.connect(func(_i: int) -> void: light_selected(str(UI.option_value(opt))))
	opt.disabled = not editable()
	var box := UI.flow([H.field(I18n.t("Carried light"), opt)], 10)
	box.name = "LightBox"
	if value == "none":
		return box
	if value != "custom":
		var info := UI.muted(PeopleUtil.light_summary(light), true)
		info.custom_minimum_size.x = UI.s(120)
		var row := UI.flow([_swatch(str(light.get("color", "#ffffff"))), info], 8)
		if editable():
			row.add_child(UI.button(I18n.t("Customize"), "sliders-horizontal", func() -> void: light_selected("custom"), "Flat",
				I18n.t("Adjust this light's values freely")))
		box.add_child(row)
		return box
	var bright := UI.spin(0, 1000, 5, PeopleUtil.cells_to_ft(light.get("bright", 0)), Callable(), " ft")
	var dim := UI.spin(0, 1000, 5, PeopleUtil.cells_to_ft(light.get("dim", 0)), Callable(), " ft")
	bright.value_changed.connect(func(v: float) -> void:
		var l := PeopleUtil.normalize_light(light)
		l["bright"] = PeopleUtil.ft_to_cells(v)
		l["dim"] = maxf(Store.f(l["dim"]), Store.f(l["bright"]))
		H.report(session.set_value("light", l)))
	dim.value_changed.connect(func(v: float) -> void:
		var l := PeopleUtil.normalize_light(light)
		l["dim"] = PeopleUtil.ft_to_cells(v)
		l["bright"] = minf(Store.f(l["bright"]), Store.f(l["dim"]))
		H.report(session.set_value("light", l)))
	dim.tooltip_text = I18n.t("Total radius including the bright area")
	var color := UI.color_button(str(light.get("color", "#ffb561")), func(c: String) -> void:
		var l := PeopleUtil.normalize_light(light)
		l["color"] = c
		H.report(session.set_value("light", l)))
	var anim: Dictionary = light.get("anim", {}) if light.get("anim") is Dictionary else {}
	var anim_items: Array = []
	for a: String in Model.LIGHT_ANIMS:
		anim_items.append([I18n.t(str(ANIM_LABELS.get(a, a))), a])
	var anim_opt := UI.option(anim_items, str(anim.get("type", "none")), func(v: Variant) -> void:
		var l := PeopleUtil.normalize_light(light)
		(l["anim"] as Dictionary)["type"] = str(v)
		H.report(session.set_value("light", l)))
	for c: Control in [bright, dim, color, anim_opt]:
		if c is Range:
			(c as Range).custom_minimum_size.x = UI.s(84)
		if c is BaseButton:
			(c as BaseButton).disabled = not editable()
		if c is SpinBox:
			(c as SpinBox).editable = editable()
	box.add_child(H.field(I18n.t("Bright"), bright))
	box.add_child(H.field(I18n.t("Dim up to"), dim))
	box.add_child(H.field(I18n.t("Color"), color))
	box.add_child(H.field(I18n.t("Animation"), anim_opt))
	return box


func _swatch(color: String) -> Control:
	var r := TextureRect.new()
	r.texture = UI.disc_texture(UI.s(14), Store.color(color))
	r.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	return r
