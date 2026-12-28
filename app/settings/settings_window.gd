class_name SettingsWindow
extends PlainWindow
## The settings of the app as a window of their own (PlainWindow). There is one.
##   SettingsWindow.open({"tab": "tv"})       App.navigate("settings", …) does this (app/main.gd)

const VIEW := "res://app/views/settings_view.gd"
## App setting: {x, y, w, h} of the window as it was closed.
const PLACE := "settings_window"

static var _one: SettingsWindow


## The window, shown or hidden (null = not made yet).
static func current() -> SettingsWindow:
	return _one if is_instance_valid(_one) and not _one.is_queued_for_deletion() else null


## Made hidden in a quiet moment, so that opening it only has to show it.
static func prepare() -> SettingsWindow:
	if current() == null:
		_one = SettingsWindow.new()
		(Engine.get_main_loop() as SceneTree).root.add_child(_one)
	return _one


static func open(args: Dictionary = {}) -> SettingsWindow:
	var w := prepare()
	w.view.call("open", args)
	w.present()
	return w


## The app window was built anew (design, language, size of a screen): the same page in the new look.
static func after_rebuild() -> void:
	var w := current()
	if w != null:
		w.rebuild()


## Another view of the app was opened from here: the app window comes to the front.
static func step_back() -> void:
	if current() != null:
		current().give_way()


func _init() -> void:
	super()
	name = "SettingsWindow"


func _view_path() -> String:
	return VIEW


func _title() -> String:
	return I18n.t("Settings")


func _place_key() -> String:
	return PLACE
