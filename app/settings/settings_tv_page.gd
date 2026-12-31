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


func _tv_toggle(key: String, title: String, hint: String) -> Control:
	return live_toggle(title, hint, func() -> bool: return bool(Play.tv.get(key, false)), func(on: bool) -> void: Play.set_tv_option(key, on))
