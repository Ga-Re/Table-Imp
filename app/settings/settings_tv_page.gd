class_name SettingsTvPage
extends SettingsPage
## Player display: which screen lies on the table, the size of a grid cell on it, and what the players see by default.

var _screens: VBoxContainer
var _shown := []                         # the screens the pictures were made for


func build() -> void:
	_screens = UI.vbox([])
	_shown = []
	var preview := UI.button(tr("Preview"), "monitor", func() -> void:
		if Play.is_player_window_open():
			Play.close_player_window()
		Play.open_player_preview(Vector2i(UI.s(800), UI.s(450))), "", tr("Player display as a normal window on this screen (for testing / a single monitor)"))
	add_child(SettingsKit.section(tr("Screen"), [
		SettingsKit.wide(tr("Which screen lies on the table?"), "", _screens, tr("Connect the TV as a second screen. Play opens the player display there; “Preview” shows it as a window on this screen.")),
		live_option(tr("Window"), "", PlayPanel.localized(Play.WINDOW_MODES), Play.window_mode, func(v: Variant) -> void: Play.set_window_mode(str(v))),
		_size_row(),
		SettingsKit.buttons(I18n.t("Try it##tv"), tr("Shows the player display as a window on this screen."), [preview]),
	]))
	var views := {"physical": tr("Physical 1:1"), "fit": tr("Whole map"), "follow": tr("Follow GM view"), "free": I18n.t("Free##view")}
	var items: Array = Play.TV_MODES.map(func(m: Array) -> Array: return [m[1], str(views.get(m[1], I18n.t(str(m[0])))), SettingsArt.tv_view(str(m[1]))])
	var pics := live_pictures(items, func() -> Variant: return Play.tv["mode"], func(v: Variant) -> void: Play.set_tv_mode(str(v)), 142, 84)
	pics.name = "TvViews"
	add_child(SettingsKit.section(tr("Players' view"), [
		SettingsKit.wide(tr("Standard view"), "", pics, tr("Physical 1:1: a grid cell is as big as a miniature's base. These are the defaults; during a game the panel “Display” in Play changes them on the fly.")),
		_tv_toggle("smooth", tr("Smooth panning"), tr("The view glides to the new position instead of jumping")),
		_tv_toggle("ping_pan", tr("Pan to pings"), tr("If a ping lies outside the TV view, the view pans there")),
		_tv_toggle("show_initiative", tr("Initiative strip"), tr("Turn order with names and the current turn; monster HP stays hidden")),
		_tv_toggle("show_banner", tr("Scene title"), tr("The scene's title as a banner at the top")),
	]))
	var choose := UI.button(I18n.t("Choose pause pictures …"), "image", func() -> void: PauseDialog.open(self))
	choose.name = "PausePictures"
	add_child(SettingsKit.section(I18n.t("Pause screen"), [
		SettingsKit.buttons(I18n.t("Pictures##pause"), I18n.t("Which ones come, what flies through the air and what is heard with each. Your own pictures, too; a world can have its own choice."), [choose]),
		live_option(I18n.t("Clock and titles"), I18n.t("The corner and the strip leave the picture free, in the middle it is darker."),
			PausePics.CLOCKS.map(func(c: Array) -> Array: return [I18n.t(str(c[1])), c[0]]), func() -> Variant: return PausePics.value("clock"), func(v: Variant) -> void: PausePics.put("clock", v)),
		_pause_toggle("motion", I18n.t("The picture moves very gently"), ""),
		_pause_toggle("air", I18n.t("Sparks, snow, rain and dust"), ""),
		_pause_toggle("sound", I18n.t("A quiet sound that fits the picture"), I18n.t("Fire, brook, waves … Music, ambience and map sounds are quieter meanwhile.")),
	]))
	_live.append(_fill_screens)
	_fill_screens()
	if not Play.tv_changed.is_connected(sync_later):
		Play.tv_changed.connect(sync_later)


## The connected screens as pictures, made again when one was plugged in or pulled out.
func _fill_screens() -> void:
	var list := Play.screens()
	if str(list) == str(_shown):
		if _screens.get_child_count() > 0:
			SettingsKit.choose(_screens.get_child(0), Play.chosen_screen())
		return
	_shown = list
	UI.clear(_screens)
	var items: Array = list.map(func(s: Dictionary) -> Array: return [int(s["index"]), str(s["label"]), SettingsArt.screen(Vector2(s["size"]), bool(s["main"]))])
	var f := SettingsKit.pictures(items, Play.chosen_screen(), func(v: Variant) -> void: Play.set_chosen_screen(int(v)), 276, 124)
	f.name = "Screens"
	_screens.add_child(f)


func _size_row() -> Control:
	var r := SettingsKit.buttons(tr("Size of a grid cell"), "", [UI.button(tr("Calibrate …"), "ruler", func() -> void: PlayCalibrationDialog.open(self), "",
		tr("Set the TV size and cell size so that one cell measures e.g. exactly 1 inch"))],
		tr("So that one grid cell on the TV is as big as a miniature's base (e.g. 1 inch), tell the app the size of your TV once. A test square to measure helps."))
	var fill := func() -> void:
		var p := Play.profile()
		var text := PlayCalibration.describe(p, float(Play.screen_size().x))
		SettingsKit.set_hint(r, text if PlayCalibration.is_calibrated(p) else tr("%s – until then “Physical 1:1” assumes a 43″ TV.") % text)
	fill.call()
	_live.append(fill)
	return r


func _pause_toggle(key: String, title: String, hint: String) -> Control:
	return live_toggle(title, hint, func() -> bool: return bool(PausePics.value(key)), func(on: bool) -> void: PausePics.put(key, on))


func _tv_toggle(key: String, title: String, hint: String) -> Control:
	return live_toggle(title, hint, func() -> bool: return bool(Play.tv.get(key, false)), func(on: bool) -> void: Play.set_tv_option(key, on))
