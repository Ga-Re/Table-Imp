class_name MapWeather
extends RefCounted
## The map weather of one MapView (optional: MapView.set_weather_on). Puts the parts of a WeatherLayer where they belong
## in the map's layers and tells it which part of the map each view shows. It decides nothing about the weather itself:
## clock, masks, strengths and the frames come from the owner (PlayWeather). Without it a MapView has no weather nodes.
##
##   view.set_weather_on(true); var w := view.weather
##   w.layer.set_state(clock, level_id); w.set_masks(level_id, WeatherMask result)
##   w.set_shown("gm", true, 0.6); w.set_shown("players", true)
##
## Order: map pictures, terrain, floor · weather on the ground · grid · objects, figures, roofs · weather in the air ·
## notes · fog of war. The loupe, exports and phone pictures have no bit for the weather.

## A view or the size changed: a still picture has to be brought up to date (WeatherLayer.step).
signal changed

var layer := WeatherLayer.new()
## Level the masks belong to; "" = none, nothing is drawn.
var masks_of := ""

var _view: MapView
var _size := Vector2.ZERO
var _cell := 0.0
var _wanted := {"gm": 0.0, "players": 0.0}
var _exposure: Image                # of the masks: tells which windows face the sky
var _looking := false
var _open := {}                    # place -> how open to the wind it is, see wind_at()
static var _gusts: FastNoiseLite


func _init(view: MapView) -> void:
	_view = view
	view._world.add_child(layer)
	place()


## Takes the weather out of the map again.
func remove() -> void:
	if is_instance_valid(layer):
		layer.queue_free()


## After MapView._build_layers(): the ground lies directly below the grid.
func place() -> void:
	var world := _view._world
	var map: Node = _view._bands["map"]
	_into(layer.ground, map)
	map.move_child(_view._grid, -1)
	map.move_child(layer.ground, _view._grid.get_index())
	_into(layer.air, world)
	_after(layer.air, _view._tok_gm_top)
	_into(layer.screen_copy, world)
	_after(layer.screen_copy, _view._bands["fog"])
	world.move_child(layer.screen_copy, (_view._bands["fog"] as Node).get_index())
	fit()
	fog_changed()
	ambient_changed()
	sync_views()


static func _into(node: Node, parent: Node) -> void:
	if node.get_parent() != parent:
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		parent.add_child(node)


static func _after(node: Node, other: Node) -> void:
	node.get_parent().move_child(node, -1)
	node.get_parent().move_child(node, other.get_index() + 1)


## The map's size or grid may be another one. The masks are for the old size then.
func fit() -> void:
	var size := _view.get_map_size()
	var cell := _view.get_cell_px()
	if size == _size and is_equal_approx(cell, _cell):
		return
	_size = size
	_cell = cell
	layer.setup(size, cell)
	masks_of = ""
	changed.emit()


func set_masks(level_id: String, m: Dictionary) -> void:
	masks_of = level_id if not m.is_empty() else ""
	layer.set_masks(m)
	_exposure = m.get("exposure")
	_open.clear()
	_find_windows()
	changed.emit()


## Walls or doors are other ones (MapView, after its own walls are up to date): daylight comes in elsewhere.
func walls_changed() -> void:
	if _looking or _exposure == null:
		return
	_looking = true
	(func() -> void:
		_looking = false
		if is_instance_valid(layer) and is_instance_valid(_view):
			_find_windows()
			changed.emit()).call_deferred()


func _find_windows() -> void:
	var list: Array[Dictionary] = []
	if not masks_of.is_empty() and _exposure != null and not _view.get_map().is_empty():
		list = WeatherWindows.find(_view.get_map().get("walls", []), _view._segs["light"], _exposure, _size, _cell)
	layer.set_windows(list)


## The fog of war reads the screen: only then the finished picture is copied for it.
func fog_changed() -> void:
	layer.screen_readers = (WeatherLayer.LAYER_GM | WeatherLayer.LAYER_PLAYERS) if _view.fog.enabled else 0


func ambient_changed() -> void:
	var c := _view._modulate.color
	if c != layer.ambient:
		layer.ambient = c
		changed.emit()


## who: "gm" | "players". strength 0 … 1; not shown costs nothing.
func set_shown(who: String, on: bool, strength: float = 1.0) -> void:
	var v := clampf(strength, 0.0, 1.0) if on else 0.0
	if _wanted[who] != v:
		_wanted[who] = v
		sync_views()


## Which part of the map is on which screen. Called by the MapView's culling (cameras, players' displays).
func sync_views() -> void:
	var rects := _view._view_rects()
	var here := MapLayers.frame_visible(_view.get_map(), "map") if not _view.get_map().is_empty() else false
	var gm := here and _view.is_inside_tree() and _view.is_visible_in_tree()
	var players := Rect2()
	for i in range(1, rects.size()):
		players = rects[i] if not players.has_area() else players.merge(rects[i])
	var seen := here and not _view.is_frame_gm("map")
	if gm and _view.is_player_preview():
		players = rects[0] if not players.has_area() else players.merge(rects[0])
		gm = false
	layer.set_view("gm", gm and _wanted["gm"] > 0.0, _wanted["gm"], rects[0])
	layer.set_view("players", seen and players.has_area() and _wanted["players"] > 0.0, _wanted["players"], players)
	changed.emit()


## The wind at a place of the map for flames and smoke: direction × strength, 0 calm … 1.7 storm. None where the sky is shut out.
## Gusts travel over the map with the wind.
func wind_at(map_pos: Vector2) -> Vector2:
	var clock := layer.clock
	if clock == null or _exposure == null or masks_of.is_empty() or _size.x <= 0.0 or _size.y <= 0.0:
		return Vector2.ZERO
	var place := Vector2i((map_pos / _size * Vector2(_exposure.get_size())).floor()).clamp(Vector2i.ZERO, _exposure.get_size() - Vector2i.ONE)
	if not _open.has(place):
		var e := _exposure.get_pixelv(place)
		_open[place] = maxf(e.r, e.g)
	var force := 1.9 * (1.0 - exp(-maxf(0.0, float(clock.current.get("wind", 0.0))) / 55.0)) * float(_open[place])
	if force < 0.01:
		return Vector2.ZERO
	if _gusts == null:
		_gusts = FastNoiseLite.new()
		_gusts.frequency = 1.0
	var axis := clock.wind_axis()
	var at := clock.clock * 1.1 - map_pos.dot(axis) / maxf(1.0, _cell) * 0.15
	return axis.rotated(0.25 * _gusts.get_noise_1d(at * 0.7 + 50.0)) * minf(force * (0.9 + 0.6 * _gusts.get_noise_1d(at)), MapComposite.MAX_WIND)


func is_seen() -> bool:
	return layer.is_drawing()
