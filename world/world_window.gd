class_name WorldWindow
extends PlainWindow
## The settings of a world as a window of their own (PlainWindow), like the settings of the app. There is one; the world it
## shows is chosen in its head and is not tied to the current world of the app.
##   WorldWindow.open({"world_id": …, "group": "maps", "place_id": …})     args: see WorldSettings.open; without world_id the
##   current world of the app
##   App.navigate("world", {"tab": "settings", …}) does this (app/main.gd)

## App setting: {x, y, w, h} of the window as it was closed.
const PLACE := "world_window"

static var _one: WorldWindow


## The window, shown or hidden (null = not made yet).
static func current() -> WorldWindow:
	return _one if is_instance_valid(_one) and not _one.is_queued_for_deletion() else null


static func open(args: Dictionary = {}) -> WorldWindow:
	if current() == null:
		_one = WorldWindow.new()
		(Engine.get_main_loop() as SceneTree).root.add_child(_one)
	_one.view.call("open", {"world_id": WorldContext.world_id()}.merged(args, true))
	_one.present()
	return _one


## The app window was built anew (design, language, size of a screen): the same page of the same world in the new look.
static func after_rebuild() -> void:
	if current() != null:
		current().rebuild()


static func step_back() -> void:
	if current() != null:
		current().give_way()


func _init() -> void:
	super()
	name = "WorldWindow"


func _view_path() -> String:
	return "res://world/world_settings.gd"


func _title() -> String:
	return I18n.t("World settings")


func _place_key() -> String:
	return PLACE


func _first_size() -> Vector2:
	return Vector2(1120, 840)


func _least() -> Vector2:
	return Vector2(860, 560)


func _kept() -> Dictionary:
	return {"world_id": view.call("world_id")} if view != null else {}
