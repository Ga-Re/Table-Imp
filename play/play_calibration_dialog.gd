class_name PlayCalibrationDialog
extends RefCounted
## Calibration dialog of the player display: TV diagonal (inch) or visible width (mm) + native
## resolution → pixels per inch; desired physical cell size; fine-tune slider against the ruler
## screen shown on the TV. Changes are applied live (Play.save_profile).

static func open(owner: Node) -> void:
	var p: Dictionary = Play.profile()
	var size: Vector2i = Play.screen_size()
	var info := UI.muted("", true)
	var result := UI.label("", "H3")
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var by_width := Store.f(p.get("width_mm", 0.0)) > 0.0
	var diag := UI.spin(5, 150, 0.1, Store.f(p.get("diagonal_in", 0.0)) if Store.f(p.get("diagonal_in", 0.0)) > 0.0 else 43.0, Callable(), " " + I18n.t("inches"))
	var width := UI.spin(100, 4000, 1, Store.f(p.get("width_mm", 0.0)) if by_width else roundf(PlayCalibration.width_mm_from_diagonal(diag.value, size.x, size.y)), Callable(), " mm")
	var use_width := UI.check(I18n.t("Measure the visible width (more precise)"), by_width)
	var presets: Array = [[I18n.t("Preset …"), 0.0]]
	presets.append_array(PlayCalibration.PRESETS)
	var preset := UI.option(presets, 0.0)
	var res_w := UI.spin(320, 16384, 1, Store.i(p.get("res_w", size.x), size.x))
	var res_h := UI.spin(200, 16384, 1, Store.i(p.get("res_h", size.y), size.y))
	var cells: Array = PlayPanel.localized(PlayCalibration.CELL_PRESETS)
	cells.append([I18n.t("Custom size"), -1.0])
	var cell_mm := Store.f(p.get("cell_mm", 25.4), 25.4)
	var known := false
	for c in PlayCalibration.CELL_PRESETS:
		if is_equal_approx(float(c[1]), cell_mm):
			known = true
	var cell_opt := UI.option(cells, cell_mm if known else -1.0)
	var cell_spin := UI.spin(5, 200, 0.1, cell_mm, Callable(), " mm")
	# the custom size field slides in / out next to the preset picker
	var cell_fold := UI.collapsible(cell_spin, not known, false)
	var fine := UI.slider(0.9, 1.1, 0.001, clampf(Store.f(p.get("fine", 1.0), 1.0), 0.9, 1.1))
	var fine_label := UI.label("", "Small")
	fine_label.custom_minimum_size.x = UI.s(60)
	var fine_reset := UI.icon_button("rotate-ccw", I18n.t("Reset fine-tuning"), func() -> void: fine.value = 1.0, 15)
	var show := UI.toggle(I18n.t("Show the calibration screen on the player display"), Play.is_calibration_screen())
	show.disabled = not Play.is_player_window_open()

	var apply := func() -> void:
		var np := {
			"diagonal_in": 0.0 if use_width.button_pressed else diag.value,
			"width_mm": width.value if use_width.button_pressed else 0.0,
			"res_w": int(res_w.value), "res_h": int(res_h.value),
			"cell_mm": cell_spin.value, "fine": fine.value,
		}
		diag.editable = not use_width.button_pressed
		width.editable = use_width.button_pressed
		fine_label.text = "%+.1f %%" % ((fine.value - 1.0) * 100.0)
		var px_w := float(Play.screen_size().x)
		var ppi := PlayCalibration.profile_ppi(np, px_w)
		var text := I18n.t("%s ppi · visible width %d mm") % [PlayCalibration.fmt(ppi), int(round(PlayCalibration.profile_width_mm(np)))]
		if Play.has_map():
			var gp: float = Play.get_view().get_cell_px()
			text = I18n.t("%s\nZoom %s at %d px/cell → 1 cell = %s mm") % [text, PlayCalibration.fmt(PlayCalibration.profile_zoom(np, px_w, gp), 3), int(gp), PlayCalibration.fmt(cell_spin.value)]
		result.text = text
		Play.save_profile(np)

	diag.value_changed.connect(func(v: float) -> void:
		if not use_width.button_pressed:
			width.set_value_no_signal(roundf(PlayCalibration.width_mm_from_diagonal(v, res_w.value, res_h.value)))
		apply.call())
	width.value_changed.connect(func(v: float) -> void:
		if use_width.button_pressed:
			diag.set_value_no_signal(PlayCalibration.diagonal_from_width_mm(v, res_w.value, res_h.value))
		apply.call())
	use_width.toggled.connect(func(_on: bool) -> void: apply.call())
	res_w.value_changed.connect(func(_v: float) -> void: apply.call())
	res_h.value_changed.connect(func(_v: float) -> void: apply.call())
	preset.item_selected.connect(func(_i: int) -> void:
		var v := float(UI.option_value(preset))
		if v > 0.0:
			use_width.button_pressed = false
			diag.value = v)
	cell_opt.item_selected.connect(func(_i: int) -> void:
		var v := float(UI.option_value(cell_opt))
		cell_fold.expanded = v < 0.0
		if v > 0.0:
			cell_spin.value = v
		apply.call())
	cell_spin.value_changed.connect(func(_v: float) -> void: apply.call())
	fine.value_changed.connect(func(_v: float) -> void: apply.call())
	show.toggled.connect(func(on: bool) -> void: Play.set_calibration_screen(on))

	info.text = I18n.t("Display %d: %d × %d px. Enter the TV's screen diagonal (usually part of the model name) or measure the visible picture width. After that, one map cell measures exactly the desired size on the glass.") % [Play.chosen_screen() + 1, size.x, size.y]
	var form := UI.vbox([
		info,
		UI.form_row(I18n.t("Diagonal"), UI.hbox([diag, preset]), 150),
		UI.form_row("", use_width, 150),
		UI.form_row(I18n.t("Visible width"), width, 150),
		UI.form_row(I18n.t("Native resolution"), UI.hbox([res_w, UI.label("×"), res_h]), 150),
		UI.sep(),
		UI.form_row(I18n.t("Cell size"), UI.hbox([cell_opt, cell_fold]), 150),
		UI.form_row(I18n.t("Fine-tuning"), UI.hbox([fine, fine_label, fine_reset]), 150),
		UI.muted(I18n.t("Show the calibration screen, measure the test square and move the fine-tuning slider until its edge is 100 mm long."), true),
		show,
		UI.sep(),
		result,
	], 8)
	apply.call()
	var d := UI.dialog(owner, I18n.t("Calibrate player display"), form, Callable(), I18n.t("Done"), 560)
	d.tree_exiting.connect(func() -> void:
		if Play.is_calibration_screen():
			Play.set_calibration_screen(false))
