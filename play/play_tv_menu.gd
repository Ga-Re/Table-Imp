class_name PlayTvMenu
extends RefCounted
## Everything about the player display behind one button of the Play view: open / close, screen, view, rotation, pause
## screen, blackout, freeze and calibration. content() builds the menu (tests use it without a popup).

## The menu as a popup below `anchor`.
static func open(anchor: Control) -> PopupPanel:
	var pop := PopupPanel.new()
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10.0, AppTheme.BORDER, 1.0, 14.0, 12.0))
	var box := VBoxContainer.new()
	pop.add_child(box)
	var fill := func() -> void:
		if not is_instance_valid(box):
			return
		UI.clear(box)
		box.add_child(content(pop))
		pop.reset_size()
	fill.call()
	var refill := func() -> void: fill.call_deferred()
	Play.tv_changed.connect(refill)
	Play.state_changed.connect(refill)
	pop.popup_hide.connect(func() -> void:
		Play.tv_changed.disconnect(refill)
		Play.state_changed.disconnect(refill)
		pop.queue_free())
	UI._host(anchor).add_child(pop)
	var at := anchor.get_screen_position() + Vector2(0, anchor.size.y + UI.s(4))
	pop.popup(Rect2i(Vector2i(at), Vector2i.ZERO))
	return pop


static func content(owner: Node) -> Control:
	var open := Play.is_player_window_open()
	var l := Play.tv_logical_size()
	var status := UI.muted(I18n.t("Open · %d × %d px") % [int(l.x), int(l.y)] if open else I18n.t("Closed"), true)
	var toggle := UI.button(I18n.t("Close player display") if open else I18n.t("Open player display"), "x" if open else "cast", func() -> void: toggle_window(), "" if open else "Primary")
	toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var preview := UI.icon_button("monitor", I18n.t("Preview window on this screen (for testing or a single monitor)"), func() -> void:
		if Play.is_player_window_open():
			Play.close_player_window()
		Play.open_player_preview(Vector2i(UI.s(800), UI.s(450))), 16)
	var screens: Array = []
	for s in Play.screens():
		screens.append([s["label"], s["index"]])
	var screen := UI.option(screens, Play.chosen_screen(), func(v: Variant) -> void: Play.set_chosen_screen(int(v)))
	screen.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	screen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mode := UI.option(PlayPanel.localized(Play.TV_MODES), Play.tv["mode"], func(v: Variant) -> void: Play.set_tv_mode(str(v)))
	mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode.tooltip_text = I18n.t("What the players see: physical 1:1 (one cell = e.g. 1 inch), the whole map, the GM view, or free")
	var rot := UI.hbox([], 4)
	var group := ButtonGroup.new()
	for deg: int in [0, 90, 180, 270]:
		var b := UI.chip("%d°" % deg, deg == Store.i(Play.tv["rotation"]))
		b.button_group = group
		b.pressed.connect(func() -> void: Play.set_tv_rotation(deg))
		rot.add_child(b)
	var w := 108
	var box := UI.vbox([
		UI.hbox([UI.icon_rect("cast", 18, AppTheme.ACCENT), UI.h3(I18n.t("Player display"))], 8), status,
		UI.hbox([toggle, preview], 6),
		UI.form_row(I18n.t("Screen##display"), screen, w),
		UI.form_row(I18n.t("View##tv"), mode, w),
		UI.form_row(I18n.t("Rotation##display"), rot, w),
		UI.sep(),
		_switch("hourglass", I18n.t("Pause screen"), I18n.t("Shows the campaign and scene title until you start"), bool(Play.tv["ready"]), func(on: bool) -> void: Play.set_ready_screen(on)),
		_switch("eclipse", I18n.t("Black screen (B)"), I18n.t("The players see nothing"), bool(Play.tv["blackout"]), func(on: bool) -> void: Play.set_blackout(on, str(Play.tv["blackout_text"]))),
		_switch("snowflake", I18n.t("Freeze picture (F)"), I18n.t("The players keep the last picture while you set things up"), bool(Play.tv["freeze"]), func(on: bool) -> void:
			if on and not Play.is_player_window_open():
				App.toast(I18n.t("The player display is not open."), "info")
			Play.set_freeze(on)),
		UI.sep(),
		UI.button(I18n.t("Calibrate …"), "ruler", func() -> void: PlayCalibrationQuick.open(owner), "Flat", I18n.t("One map cell gets its real size on the TV")),
	], 8)
	box.custom_minimum_size.x = UI.s(340)
	return box


static func _switch(icon_name: String, text: String, tip: String, on: bool, cb: Callable) -> Control:
	var t := UI.toggle(text, on, cb)
	t.tooltip_text = tip
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([UI.icon_rect(icon_name, 16, AppTheme.MUTED), t], 8)


## Open the display on the chosen screen, or close it (one screen only: as a preview window).
static func toggle_window() -> void:
	if Play.is_player_window_open():
		Play.close_player_window()
	elif Play.screen_count() < 2 and Play.window_mode() != "window":
		Play.open_player_preview(Vector2i(UI.s(800), UI.s(450)))
		App.toast(I18n.t("Only one screen detected – the player display runs as a preview window."), "info")
	else:
		Play.open_player_window()
