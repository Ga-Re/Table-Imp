class_name PlayCalibrationQuick
extends RefCounted
## Quick calibration: the TV shows a test square that should measure exactly SQUARE_MM; the GM measures one edge and
## enters the length, the scale follows at once (Play.save_profile). The full dialog (diagonal, resolution, fine-tuning)
## stays behind "More …".

const SQUARE_MM := 100.0


## Width in mm of the display that follows from a measurement: the square was drawn with the profile's scale.
static func width_from_measure(p: Dictionary, px_width: float, measured_mm: float) -> float:
	var shown_ppmm := PlayCalibration.profile_ppi(p, px_width) / PlayCalibration.MM_PER_INCH * clampf(Store.f(p.get("fine", 1.0), 1.0), 0.5, 2.0)
	var true_ppmm := shown_ppmm * SQUARE_MM / maxf(1.0, measured_mm)
	return px_width / true_ppmm


## Apply a measurement to the profile of the chosen display.
static func apply_measure(measured_mm: float) -> Dictionary:
	var p := Play.profile()
	var px := Play.physical_px_width()
	p["width_mm"] = snappedf(width_from_measure(p, px, measured_mm), 0.01)
	p["diagonal_in"] = 0.0
	p["fine"] = 1.0
	p["res_w"] = int(px)
	Play.save_profile(p)
	return p


static func open(owner: Node) -> AcceptDialog:
	var measured := UI.spin(10, 400, 0.5, SQUARE_MM, Callable(), " mm")
	var result := UI.muted("", true)
	var show := UI.toggle(I18n.t("Show the test square on the player display"), Play.is_calibration_screen(), func(on: bool) -> void:
		if on and not Play.is_player_window_open():
			App.toast(I18n.t("Open the player display first."), "info")
		Play.set_calibration_screen(on))
	var cells: Array = PlayPanel.localized(PlayCalibration.CELL_PRESETS)
	var p := Play.profile()
	var cell := UI.option(cells, _closest(Store.f(p.get("cell_mm", 25.4), 25.4)), func(v: Variant) -> void:
		var q := Play.profile()
		q["cell_mm"] = float(v)
		Play.save_profile(q))
	var tell := func() -> void:
		var q := Play.profile()
		result.text = I18n.t("Calibrated: the picture is %s mm wide.") % PlayCalibration.fmt(PlayCalibration.profile_width_mm(q)) if PlayCalibration.is_calibrated(q) else I18n.t("Not calibrated yet – until then a 43″ TV is assumed.")
	var take := UI.primary(I18n.t("Apply"), "check", func() -> void:
		apply_measure(measured.value)
		measured.value = SQUARE_MM                 # the square is redrawn: measure again to check
		tell.call()
		App.toast(I18n.t("Done. Measure once more: the square should now be 100 mm."), "success"))
	tell.call()
	var box := UI.vbox([
		UI.muted(I18n.t("The TV shows a square of 10 × 10 cm. Hold a ruler against one edge and enter what you measure."), true),
		show,
		UI.form_row(I18n.t("Measured edge"), UI.hbox([UI.expand(measured, true, false), take], 6), 120),
		UI.form_row(I18n.t("Cell size"), cell, 120),
		result,
		UI.button(I18n.t("More …"), "sliders-horizontal", func() -> void: PlayCalibrationDialog.open(owner), "Flat", I18n.t("Screen diagonal, resolution, fine-tuning")),
	], 10)
	box.custom_minimum_size.x = UI.s(420)
	if Play.is_player_window_open() and not Play.is_calibration_screen():
		Play.set_calibration_screen(true)
		show.set_pressed_no_signal(true)
	for l: Label in box.find_children("*", "Label", true, false):
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
			l.custom_minimum_size.x = UI.s(400)       # wrapping labels: their height is known before the window is sized
	var d := UI.dialog(owner, I18n.t("Calibrate player display"), box, Callable(), I18n.t("Done"), 440)
	d.reset_size.call_deferred()
	d.tree_exiting.connect(func() -> void:
		if Play.is_calibration_screen():
			Play.set_calibration_screen(false))
	return d


static func _closest(mm: float) -> float:
	var best := float(PlayCalibration.CELL_PRESETS[0][1])
	for c: Array in PlayCalibration.CELL_PRESETS:
		if absf(float(c[1]) - mm) < absf(best - mm):
			best = float(c[1])
	return best
