class_name EnemyFilters
extends VBoxContainer
## The filters of an enemies list as a form: beside a wide list, else in a popup (EnemyFilters.open).
##   values {source: "all" | "compendium" | "mine", cr_min, cr_max (-1 = open), types: [], sizes: [], envs: []}
## chips(values) says the active ones: [[text, field, value], …]; without(values, field, value) lifts one.

signal changed(values: Dictionary)

const NONE := {"source": "all", "cr_min": -1.0, "cr_max": -1.0, "types": [], "sizes": [], "envs": []}

var values := {}
var party_cr := -1.0
var _boxes := {}


static func clean(v: Variant) -> Dictionary:
	var out := NONE.duplicate(true)
	if v is Dictionary:
		for k: String in out:
			if typeof((v as Dictionary).get(k)) == typeof(out[k]):
				out[k] = (v as Dictionary)[k]
	return out


static func cr_text(v: Dictionary) -> String:
	var a := float(v["cr_min"])
	var b := float(v["cr_max"])
	if a >= 0.0 and b >= 0.0:
		return I18n.t("CR %s") % (EnemyDB.normalize_cr(a) if is_equal_approx(a, b) else "%s–%s" % [EnemyDB.normalize_cr(a), EnemyDB.normalize_cr(b)])
	if b >= 0.0:
		return I18n.t("CR %s") % ("0–" + EnemyDB.normalize_cr(b))
	return I18n.t("from CR %s") % EnemyDB.normalize_cr(a) if a >= 0.0 else ""


static func chips(v: Dictionary) -> Array:
	var out: Array = []
	if not cr_text(v).is_empty():
		out.append([cr_text(v), "cr", ""])
	for t: String in v["types"]:
		out.append([EnemyDB.type_label(t), "types", t])
	for s: String in v["sizes"]:
		out.append([EnemyDB.size_label(s), "sizes", s])
	for e: String in v["envs"]:
		out.append([EnemyDB.env_label(e), "envs", e])
	if str(v["source"]) != "all":
		out.append([I18n.t("Compendium") if str(v["source"]) == "compendium" else I18n.t("Own enemies"), "source", ""])
	return out


static func without(v: Dictionary, field: String, value: String) -> Dictionary:
	var out := v.duplicate(true)
	match field:
		"cr":
			out["cr_min"] = -1.0
			out["cr_max"] = -1.0
		"source":
			out["source"] = "all"
		_:
			(out[field] as Array).erase(value)
	return out


func setup(v: Dictionary, cr := -1.0) -> EnemyFilters:
	values = v.duplicate(true)
	party_cr = cr
	name = "EnemyFilters"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(12))
	_build()
	return self


func _build() -> void:
	UI.clear(self)
	var steps: Array = EnemyDB.CR_STEPS.map(func(s: String) -> Array: return [s, EnemyDB.cr_value(s)])
	var from := UI.option([[I18n.t("from##range"), -1.0]] + steps, float(values["cr_min"]), func(x: Variant) -> void:
		values["cr_min"] = float(x)
		if float(values["cr_max"]) >= 0.0 and float(values["cr_max"]) < float(x):
			values["cr_max"] = float(x)
			_build()
		_tell())
	var to := UI.option([[I18n.t("up to##range"), -1.0]] + steps, float(values["cr_max"]), func(x: Variant) -> void:
		values["cr_max"] = float(x)
		if float(x) >= 0.0 and float(values["cr_min"]) > float(x):
			values["cr_min"] = -1.0
			_build()
		_tell())
	for o: OptionButton in [from, to]:
		o.fit_to_longest_item = false
		o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	from.name = "CrFrom"
	to.name = "CrTo"
	var cr := UI.vbox([UI.hbox([from, UI.muted("–"), to], 6)], 6)
	if party_cr >= 0.0:
		var fit := UI.button(I18n.t("Fits the party (up to CR %s)") % EnemyDB.normalize_cr(party_cr), "users", func() -> void:
			values["cr_min"] = -1.0
			values["cr_max"] = party_cr
			_build()
			_tell(), "Flat")
		fit.name = "FitsParty"
		fit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		fit.alignment = HORIZONTAL_ALIGNMENT_LEFT
		cr.add_child(fit)
	_group(I18n.t("Challenge rating"), cr)
	_group(I18n.t("Creature type"), _choices("types", EnemyDB.TYPES))
	_group(I18n.t("Size"), _choices("sizes", EnemyDB.SIZES))
	_group(I18n.t("Environment"), _choices("envs", EnemyDB.ENVIRONMENTS))
	_group(I18n.t("Source"), _sources())
	var all := UI.button(I18n.t("Reset"), "x", func() -> void:
		values = NONE.duplicate(true)
		_build()
		_tell(), "Flat")
	all.name = "ResetFilters"
	all.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	all.disabled = chips(values).is_empty()
	add_child(all)


func _group(title: String, content: Control) -> void:
	var l := UI.label(title, "Small")
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(UI.vbox([l, content], 5))


func _choices(field: String, list: Array) -> Control:
	var box := UI.flow([], 4)
	for it: Array in list:
		var key := str(it[0])
		var c := UI.chip(I18n.t(str(it[1])), (values[field] as Array).has(key), func(on: bool) -> void:
			(values[field] as Array).erase(key)
			if on:
				(values[field] as Array).append(key)
			_tell())
		c.name = "%s_%s" % [field, key]
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(c)
	return box


func _sources() -> Control:
	var box := UI.flow([], 4)
	var group := ButtonGroup.new()
	for it: Array in [["All##source", "all"], ["Compendium", "compendium"], ["Own enemies", "mine"]]:
		var key := str(it[1])
		var c := UI.chip(I18n.t(str(it[0])), str(values["source"]) == key)
		c.button_group = group
		c.name = "source_" + key
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		c.pressed.connect(func() -> void:
			values["source"] = key
			_tell())
		box.add_child(c)
	return box


func _tell() -> void:
	(find_child("ResetFilters", true, false) as Button).disabled = chips(values).is_empty()
	changed.emit(values.duplicate(true))


## The form below a button.
static func open(anchor: Control, v: Dictionary, cr: float, on_change: Callable) -> PopupPanel:
	var form := EnemyFilters.new().setup(v, cr)
	form.changed.connect(func(x: Dictionary) -> void: on_change.call(x))
	var sc := UI.scroll(form)
	sc.custom_minimum_size = UI.sv(330, 420)
	var pop := PopupPanel.new()
	pop.name = "FilterPopup"
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10.0, AppTheme.BORDER, 1.0, 12.0, 12.0))
	pop.add_child(sc)
	pop.popup_hide.connect(pop.queue_free)
	UI._host(anchor).add_child(pop)
	beside(pop, anchor.get_screen_position() + Vector2(0, anchor.size.y + UI.s(4)))
	return pop


## Opens a popup at a place of the screen and keeps all of it on the screen.
static func beside(pop: PopupPanel, at: Vector2) -> void:
	pop.popup(Rect2i(Vector2i(at), Vector2i.ZERO))
	var fit := func() -> void:
		if not is_instance_valid(pop) or not pop.visible:
			return
		pop.reset_size()
		var room := DisplayServer.screen_get_usable_rect(pop.current_screen)
		var gap := UI.s(8)
		pop.position = Vector2i(clampi(int(at.x), room.position.x + gap, maxi(room.position.x + gap, room.end.x - pop.size.x - gap)),
			clampi(int(at.y), room.position.y + gap, maxi(room.position.y + gap, room.end.y - pop.size.y - gap)))
	fit.call_deferred()
