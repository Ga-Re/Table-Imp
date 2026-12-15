class_name MarketUnpackDialog
extends VBoxContainer
## "How should this package be sorted?" – shown after a download whose source has no unpack rules: one row per folder of
## the archive with a suggestion. The answer can be kept as a rule of the source.

var _rows: Array = []                    # [{folder, option, grid}]
var _remember: CheckBox


## done(rules: Array, remember: bool); later() when the dialog is closed without an answer.
static func open(owner: Node, title: String, analysis: Dictionary, source_name: String, done: Callable, later: Callable = Callable()) -> AcceptDialog:
	var form := MarketUnpackDialog.new()
	form.build(title, analysis, source_name)
	var sc := UI.scroll(UI.margin(form, 0, 6, 4))
	sc.custom_minimum_size = UI.sv(660, 380)
	var answered := [false]
	var d := UI.dialog(owner, I18n.t("Sort package"), sc, func() -> void:
		answered[0] = true
		done.call(form.rules(), form.remember()), I18n.t("Import"), 720, 460)
	if later.is_valid():
		d.canceled.connect(func() -> void:
			if not answered[0]:
				later.call())
	return d


func build(title: String, analysis: Dictionary, source_name: String) -> void:
	add_theme_constant_override("separation", UI.s(10))
	var h := UI.h3(title)
	h.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(h)
	add_child(UI.muted(tr("What is in which folder? The app has made a suggestion – change what does not fit."), true))
	for g: Dictionary in analysis["groups"]:
		add_child(_row(g))
	_remember = UI.check(tr("Remember this for “%s”") % source_name, not source_name.is_empty())
	_remember.visible = not source_name.is_empty()
	_remember.tooltip_text = tr("The rules are written into the file of the source. Other packages with the same folders are then sorted without asking.")
	add_child(_remember)


func _row(g: Dictionary) -> Control:
	var folder := str(g["folder"])
	var name := UI.label(folder if not folder.is_empty() else tr("(main folder)"))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(name)
	name.tooltip_text = folder
	var parts := PackedStringArray()
	if int(g["images"]) > 0:
		parts.append(tr("%d pictures") % int(g["images"]) if int(g["images"]) != 1 else tr("1 picture"))
	if int(g["sounds"]) > 0:
		parts.append(tr("%d sounds") % int(g["sounds"]) if int(g["sounds"]) != 1 else tr("1 sound"))
	var info := UI.muted("%s · %s" % [", ".join(parts), ", ".join(PackedStringArray(g["samples"]))])
	info.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(info)
	var texts := UI.vbox([name, info], 0)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var only_sound := int(g["images"]) == 0
	var items: Array = []
	for k: String in LibUnpack.TARGETS:
		var t: Array = LibUnpack.TARGETS[k]
		if k in ["auto", "skip"] or (only_sound and not str(t[1]).is_empty()) or (not only_sound and not str(t[0]).is_empty()) or (int(g["sounds"]) > 0 and not str(t[1]).is_empty()):
			items.append([I18n.t(str(t[3])), k])
	var grid := UI.spin(0, 1000, 1, 0)
	grid.suffix = "px"
	grid.tooltip_text = tr("Size of one grid square in the picture; 0 = the app finds it")
	grid.custom_minimum_size.x = UI.s(96)
	var opt := UI.option(items, str(g["as"]), func(v: Variant) -> void: grid.visible = str(v) == "map")
	opt.custom_minimum_size.x = UI.s(180)
	grid.visible = str(g["as"]) == "map"
	_rows.append({"folder": folder, "option": opt, "grid": grid, "root": folder.is_empty(), "samples": g["samples"]})
	return UI.panel(UI.hbox([UI.icon_rect("folder", 18, AppTheme.MUTED), texts, grid, opt], 10), "Inset")


func remember() -> bool:
	return _remember.visible and _remember.button_pressed


func rules() -> Array:
	var out: Array = []
	var root := {}
	for r: Dictionary in _rows:
		var as_key := str(UI.option_value(r["option"]))
		if as_key == "auto":
			continue
		var rule := {"files": str(r["folder"]) + "/*" if not str(r["folder"]).is_empty() else "*", "as": as_key}
		if as_key == "map" and (r["grid"] as SpinBox).value >= 8:
			rule["grid_px"] = int((r["grid"] as SpinBox).value)
		if bool(r["root"]):
			root = rule
		else:
			out.append(rule)
	# a folder inside another one first, the files of the main folder ("*" matches everything) last
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["files"]).count("/") > str(b["files"]).count("/"))
	if not root.is_empty():
		out.append(root)
	return out
