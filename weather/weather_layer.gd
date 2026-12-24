class_name WeatherLayer
extends Node2D
## Draws the weather of one map level: colours the map picture (sun, cloud and object shadows, wetness, snow cover, mist),
## puddles, footprints, and in the air rain, snow, hail, dust and bolts. Rain outside, dry inside: WeatherMask.
## Knows no map view, calendar or scene; everything comes from a WeatherClock and the masks.
##
##   var layer := WeatherLayer.new(); layer.setup(size_px, cell_px); layer.set_masks(WeatherMask.build(…))
##   layer.set_state(clock, level_id)
##   always: clock.run(delta, layer.needs_frames() or sound is on)      the owner of the clock, once for all layers
##   layer.step(delta)      while needs_frames(), wanted_fps() times a second; after a change of a setting once: step(0)
##
## PLACE. The layer itself only holds buffers. The host puts three nodes where they belong (reparent; the layer frees them):
##   ground   over the map picture, below the grid      air   over tokens and roofs, below notes and fog of war
##   screen_copy   directly before the first node above that reads the screen (fog of war), else that node paints over
##                 everything drawn after the weather. Costs a copy per view: set `screen_readers` to the views where
##                 such a node is really visible, without fog of war 0.
##   Nothing below `ground` may read the screen: the weather would then see that older copy. If that is ever needed:
##   a BackBufferCopy directly before `ground` (it replaces Godot's own copy there, no measurable extra time).
## All of them in map pixels, z_index 0.
##
## VIEWS. GM and players see the same weather with their own strength; `set_view()` also tells which part of the map a view
## shows: rain, hail and dust only fill that part. visibility_layer bits: players 4 as in MapView, GM a bit of its own
## (MapView.LAYER_WEATHER), so that other pictures with the GM layer (loupe) stay without weather.
##
## BRIGHTNESS. The app owns it (CanvasModulate, calendar): pass its colour as `ambient`; the hour then only moves the sun.
## own_light = true: day, dusk and night come from the weather itself. Lamps of the app: layer_lamps.gd.
##
## Inside, lengths are weather pixels (WeatherKinds.CELL per grid cell); every public position is in map pixels.

const Light := preload("layer_light.gd")
const Snow := preload("layer_snow.gd")
const Tracks := preload("layer_tracks.gd")
const Lamps := preload("layer_lamps.gd")
const Rooms := preload("layer_rooms.gd")

const LAYER_GM := 16
const LAYER_PLAYERS := 4
const VIEWS: Array[String] = ["gm", "players"]
const FALLS: Array[String] = ["snow", "hail", "rain"]
## Particles per grid cell at full strength, and how many at most ("opening": all openings together, the densest kind).
const PER_CELL := {"snow": 7.75, "hail": 1.31, "rain": 2.51, "dust": 0.53, "sand": 0.69, "opening": 7.75}
const LIMITS := {"snow": 24000, "hail": 3000, "rain": 6000, "dust": 4000, "opening": 4000}
const CALM_SNOW := 0.255
## Fewest particles of a kind in an opening, so that a small hole shows something too.
const OPENING_LEAST := 14.0
## Motes of dust in the sunbeams of rooms: per cell, and how many at most.
const ROOM_DUST := 9.0
const ROOM_DUST_MAX := 2400
## Rain, hail and dust live in tiles of the map (weather px): a place has the same drops in every view and at every zoom.
## Drops differ from tile to tile; dust is the same in all, so that motes drift across their edges.
const DROP_TILE := 480.0
const DUST_TILE := 1440.0
## Above this many cells patterns get larger and lose their repeat.
const WIDE_CELLS := 50.0
## Open water in the picture carries snow below the first temperature, none above the second.
const LAKE_ICE := Vector2(-11.0, -7.0)
## From this brightness of the app on lamps make no difference.
const DAYLIGHT := 0.97
const ECONOMY := 0.63
## Margin around a view: longest streak.
const VIEW_MARGIN := 56.0
const SEED := 59491
## The travel of the blowing snow starts again after this many repeats of its pattern (scatter() in drifts.gdshaderinc).
const SHIFT_WRAP := 64.0
## Frames after the last change until everything stands (the maps of the light are one frame behind).
const SETTLE := 3


class View:
	extends RefCounted
	var strength := 1.0
	var shown := true
	var rect := Rect2()                # weather px, empty = whole map
	var ground := Node2D.new()
	var air := Node2D.new()
	var falls := {}                    # kind -> MultiMeshInstance2D
	var dust: MultiMeshInstance2D
	var motes: MultiMeshInstance2D     # in the sunbeams of rooms
	var bolts: Node2D

	func on() -> bool:
		return shown and strength > 0.001


## Colour the app darkens the map with (white = daylight).
var ambient := Color.WHITE
var own_light := false
var ground := Node2D.new()
var air := Node2D.new()
var screen_copy := BackBufferCopy.new()
var clock: WeatherClock
var level_id := ""
var openings: Array = []
## Views (visibility bits) with a visible node above the weather that reads the screen, see screen_copy.
var screen_readers := LAYER_GM | LAYER_PLAYERS:
	set(v):
		if v != screen_readers:
			screen_readers = v
			_refresh_shown()
## Footprints per level (level id -> prints). Layers that show levels of the same map share one: they then stay when the
## level changes and are the same in every view.
var track_store := {}
## Weather px of the level, and map px per weather px.
var world := Vector2(2048, 1325)
var unit := 1.0

var _views := {}
var _light: SubViewport = Light.new()
var _lamps: SubViewport = Lamps.new()
var _rooms: SubViewport = Rooms.new()
var _motes_mat := ShaderMaterial.new()
var _motes_count := 0
var _wind := SubViewport.new()
var _wind_mat := ShaderMaterial.new()
var _snow: Node = Snow.new()
var _tracks: RefCounted = Tracks.new()
var _snow_map: ImageTexture
var _covered: ImageTexture
var _tracks_mat := ShaderMaterial.new()
var _ground_mat := ShaderMaterial.new()
var _puddle_mat := ShaderMaterial.new()
var _puddle_mesh: MultiMesh
var _fall_mats := {}
var _open_mats := {}
var _open_mesh: MultiMesh
var _open_count := 0
var _snow_mesh: MultiMesh
var _dust_mat := ShaderMaterial.new()
var _bolt_mat := ShaderMaterial.new()
var _exposure: ImageTexture
var _relief: ImageTexture
var _relief_bytes := PackedByteArray()
var _puddles: Array[Vector4] = []
var _waves := [Vector3(0, 0, -10), Vector3(0, 0, -10), Vector3(0, 0, -10), Vector3(0, 0, -10)]
var _wave_at := {}
var _wave_next := 0
var _last_wave := -10.0
var _underground := false
## Weather comes in anywhere (open sky or opening) / open sky somewhere.
var _has_sky := false
var _open_sky := false
var _economy := false
var _spread := 1.0
var _heading := -500.0
var _put_values := {}
var _changed := false
var _settle := SETTLE
var _frame := 0
var _bolt_seen := Vector2.INF
var _ready_masks := false

static var _detail: Texture2D
static var _white: Texture2D
static var _seed_cache := PackedFloat32Array()


func _init() -> void:
	name = "Weather"
	ground.name = "WeatherGround"
	air.name = "WeatherAir"
	screen_copy.name = "WeatherScreenCopy"
	screen_copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	screen_copy.visible = false
	add_child(ground)
	add_child(air)
	add_child(screen_copy)
	add_child(_light)
	(_lamps.get("sheet") as Sprite2D).texture = _white_texture()
	add_child(_lamps)
	add_child(_lamps.get("sheet") as Sprite2D)
	add_child(_rooms)
	_wind.name = "Wind"
	_wind.disable_3d = true
	_wind.transparent_bg = true
	_wind.msaa_2d = Viewport.MSAA_DISABLED
	_wind.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_wind_mat.shader = preload("shaders/wind_map.gdshader")
	var r := ColorRect.new()
	r.material = _wind_mat
	_wind.add_child(r)
	add_child(_wind)
	add_child(_snow)
	_ground_mat.shader = preload("shaders/ground.gdshader")
	_puddle_mat.shader = preload("shaders/puddles.gdshader")
	_tracks_mat.shader = preload("shaders/tracks.gdshader")
	_dust_mat.shader = preload("shaders/dust.gdshader")
	_motes_mat.shader = preload("shaders/room_dust.gdshader")
	_bolt_mat.shader = preload("shaders/bolt.gdshader")
	for i in FALLS.size():
		var m := ShaderMaterial.new()
		m.shader = preload("shaders/fall.gdshader")
		m.set_shader_parameter("kind", i)
		_fall_mats[FALLS[i]] = m
		var o := ShaderMaterial.new()
		o.shader = preload("shaders/opening.gdshader")
		o.set_shader_parameter("kind", i)
		o.set_shader_parameter("most", PER_CELL["opening"])
		o.set_shader_parameter("fewest", OPENING_LEAST)
		_open_mats[FALLS[i]] = o
	for m: ShaderMaterial in [_ground_mat, _puddle_mat]:
		m.set_shader_parameter("detail", _detail_texture())
	_ground_mat.set_shader_parameter("vapour_map", Light.clouds())
	_ground_mat.set_shader_parameter("lamp_map", _lamps.get_texture())
	for m: ShaderMaterial in _fall_mats.values() + [_dust_mat]:
		m.set_shader_parameter("tile_px", DUST_TILE if m == _dust_mat else DROP_TILE)
	for m: ShaderMaterial in [_ground_mat, _motes_mat]:
		m.set_shader_parameter("room_map", _rooms.get_texture())
	for m: ShaderMaterial in [_ground_mat, _puddle_mat, _dust_mat, _motes_mat]:
		m.set_shader_parameter("sun_map", _light.get_texture())
	for m: ShaderMaterial in [_ground_mat] + _fall_mats.values() + _open_mats.values():
		m.set_shader_parameter("lee_map", _wind.get_texture())
	for id in VIEWS:
		_views[id] = _make_view(LAYER_GM if id == "gm" else LAYER_PLAYERS)
	setup(world, WeatherKinds.CELL)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for n: Variant in [ground, air, screen_copy]:
			if is_instance_valid(n) and (n as Node).get_parent() != self:
				n.queue_free()

# ================================================================ set up

## Size of the level and of a grid cell in map pixels. The masks have to be set again when the size changes.
func setup(size_px: Vector2, cell_px: float) -> void:
	var was := [world, unit]
	unit = maxf(0.001, cell_px) / WeatherKinds.CELL
	world = (size_px / unit).max(Vector2(8, 8))
	if was != [world, unit]:
		track_store.clear()
		clear_tracks()
	ground.scale = Vector2(unit, unit)
	air.scale = Vector2(unit, unit)
	_put_values.clear()
	var long := maxf(world.x, world.y)
	var cells := long / WeatherKinds.CELL
	_spread = clampf(sqrt(cells / WIDE_CELLS), 1.0, 1.7)
	_ground_mat.set_shader_parameter("wide", cells > WIDE_CELLS)
	_ground_mat.set_shader_parameter("spread", _spread)
	_light.set("spread", clampf(cells / WIDE_CELLS, 1.0, 2.0))
	_light.call("configure", world)
	_lamps.call("configure", size_px, world / WeatherKinds.CELL)
	_rooms.call("configure", size_px, world / WeatherKinds.CELL)
	_wind.size = Vector2i((world * (clampf(long / 6.4, 32.0, 1024.0) / long)).ceil())
	(_wind.get_child(0) as ColorRect).size = Vector2(_wind.size)
	_heading = -500.0
	for m in _all_mats():
		m.set_shader_parameter("map_px", world)
	_wind_mat.set_shader_parameter("map_px", world)
	_ready_masks = false
	_relief_bytes = PackedByteArray()
	_build_particles()
	for id in VIEWS:
		var v: View = _views[id]
		(v.ground.get_child(0) as Sprite2D).scale = world / 4.0
		v.rect = Rect2()
	_refresh_shown()


## Result of WeatherMask.build() for this level.
func set_masks(m: Dictionary) -> void:
	var expo: Image = m.get("exposure")
	var heights: Image = m.get("heights")
	if expo == null or heights == null or expo.is_empty() or heights.is_empty():
		_ready_masks = false
		_refresh_shown()
		return
	_exposure = _texture(_exposure, expo)
	var texel := world.x / expo.get_width()
	for mat in _all_mats():
		mat.set_shader_parameter("zones", _exposure)
		mat.set_shader_parameter("lod_shift", log(4.0 / texel) / log(2.0))
	var bytes := heights.get_data()
	if bytes != _relief_bytes or _relief == null:
		_relief_bytes = bytes
		_relief = _texture(_relief, heights)
		var shift := log(4.0 / (world.x / heights.get_width())) / log(2.0)
		for mat: ShaderMaterial in [_ground_mat, _wind_mat, _fall_mats["snow"]]:
			mat.set_shader_parameter("relief_map", _relief)
			mat.set_shader_parameter("relief_shift", shift)
		_light.call("set_relief", _relief, bytes.count(0) < bytes.size())
		_snow.call("reset")
		_snow.call("set_terrain", world, _relief, _wind.get_texture())
		_heading = -500.0
	openings = m.get("openings", [])
	_underground = not bool(m.get("has_outside", true))
	_ground_mat.set_shader_parameter("underground", _underground)
	_tracks_mat.set_shader_parameter("holes_open", not _underground)
	var open := WeatherMask.openness(expo)
	_has_sky = open[0]
	_open_sky = open[1]
	var snow: Image = m.get("snow")
	_ground_mat.set_shader_parameter("has_ground_look", snow != null)
	if snow != null:
		_snow_map = _texture(_snow_map, snow)
		_ground_mat.set_shader_parameter("ground_look", _snow_map)
	var covered: Image = m.get("covered")
	_ground_mat.set_shader_parameter("has_covered", covered != null)
	if covered != null:
		_covered = _texture(_covered, covered)
		_ground_mat.set_shader_parameter("covered_map", _covered)
	_set_puddles(m.get("puddles", []), m.get("puddle_tones", PackedFloat32Array()))
	_set_openings(m.get("shafts", []))
	_ready_masks = true
	_changed = true
	_settle = SETTLE
	_refresh_shown()


## Windows and open doors that let daylight into rooms (WeatherWindows.find() with the exposure of these masks).
func set_windows(list: Array[Dictionary]) -> void:
	if _rooms.call("set_windows", list):
		_changed = true
		_settle = SETTLE


## The clock that drives this layer; id: key of the level for the mist sources and the prints (track_store).
func set_state(c: WeatherClock, id: String = "") -> void:
	clock = c
	if id != level_id:
		_change_tracks(id)
	level_id = id
	_put_values.clear()
	_snow.call("reset")
	_settle = SETTLE
	_refresh_shown()
	if c != null:
		step(0.0)


## view: "gm" | "players". rect: the part of the map it shows (map px), empty = all. strength 0 or shown = false costs nothing.
func set_view(view: String, shown: bool, strength: float = 1.0, rect: Rect2 = Rect2()) -> void:
	var v: View = _views[view]
	var r := Rect2(rect.position / unit, rect.size / unit)
	if v.shown == shown and is_equal_approx(v.strength, strength) and v.rect == r:
		return
	v.shown = shown
	v.strength = clampf(strength, 0.0, 1.0)
	v.rect = r
	_changed = true
	_refresh_shown()


## Device setting. {"economy": bool}: coarser light every third frame and fewer particles.
func set_quality(q: Dictionary) -> void:
	var eco := bool(q.get("economy", false))
	if eco == _economy:
		return
	_economy = eco
	_light.set("economy", eco)
	_light.call("configure", world)
	_settle = SETTLE


## False: the picture stands, no frames are needed until something is changed (see also WeatherClock.next_event_in()).
func needs_frames() -> bool:
	return is_drawing() and (_settle > 0 or _is_live() or (_has_sky and clock.ground_moves()))


## How often a second step() is worth calling: 0 = at rest, 30 = rain, storm, a blend; 15 = only clouds, mist and dust
## drift; 10 = only the ground dries or thaws.
func wanted_fps() -> int:
	if not needs_frames():
		return 0
	if clock.frozen or clock.clock - _last_wave < 0.8:
		return 30
	match clock.pace() if _has_sky else WeatherClock.Pace.REST:
		WeatherClock.Pace.FULL: return 30
		WeatherClock.Pace.SLOW: return 15
		WeatherClock.Pace.GROUND: return 15 if _mist_count() > 0 else 10
	return 15 if _mist_count() > 0 else 30


## Something of the weather is on a screen.
func is_drawing() -> bool:
	return clock != null and _ready_masks and (_has_sky or _mist_count() > 0) and _views.values().any(func(v: View) -> bool: return v.on())


## The weather reaches this level somewhere (open sky or an opening).
func is_open() -> bool:
	return _ready_masks and _has_sky


## Rain, snow, clouds or mist move on the screens of a side ("gm" | "players").
func moves_for(who: String) -> bool:
	return is_drawing() and (_views[who] as View).on() and (_mist_count() > 0 or (_has_sky and clock.pace() in [WeatherClock.Pace.FULL, WeatherClock.Pace.SLOW]))


func _mist_count() -> int:
	return clock.climate.source_count(level_id) if clock != null else 0


# something moves by itself
func _is_live() -> bool:
	if clock.frozen:
		return false
	return (_has_sky and clock.is_moving()) or _mist_count() > 0 or clock.clock - _last_wave < 0.8

# ================================================================ footprints and puddles

## A token walked a piece (map px). Only for tokens the players can see: prints stay. size: in grid cells.
func token_step(id: String, from: Vector2, to: Vector2, size: float = 1.0) -> void:
	if clock == null or not _ready_masks or not (from.is_finite() and to.is_finite()):
		return
	var at := to / unit
	if clock.climate.pack > 0.03 or clock.climate.wetness > 0.15:
		_tracks.call("walk", id, from / unit, at, clampf(size, 0.6, 3.0))
		_changed = true
	if clock.climate.wetness > 0.015 and clock.climate.ice < 0.5 and at.distance_to(_wave_at.get(id, Vector2.INF)) > 26.0 and _pool_at(at):
		_wave_at[id] = at
		_waves[_wave_next] = Vector3(at.x, at.y, clock.clock)
		_wave_next = (_wave_next + 1) % _waves.size()
		_last_wave = clock.clock
	_settle = SETTLE


func _change_tracks(id: String) -> void:
	track_store[level_id] = _tracks
	_tracks = track_store.get(id, Tracks.new())
	track_store[id] = _tracks
	_wave_at.clear()
	for v: View in _views.values():
		(v.ground.get_child(2) as MultiMeshInstance2D).multimesh = _tracks.get("mesh")
	_changed = true


func clear_tracks() -> void:
	_tracks.call("clear")
	_wave_at.clear()


## Is this spot (map px) on a visible puddle? For WeatherClimate.movement_at().
func on_puddle(pos: Vector2) -> bool:
	return clock != null and _pool_at(pos / unit)


## Water of the puddles as it is drawn: heat and blowing sand take it away long before the ground itself is dry.
func water() -> float:
	var c := clock.climate
	return c.wetness * lerpf((1.0 - 0.75 * clock.level("hot")) * (1.0 - 0.7 * clock.level("sand")), 1.0, c.ice)


func _pool_at(at: Vector2) -> bool:
	var wet := water()
	for b in _puddles:
		if absf(at.x - b.x) > b.z * 1.5 or absf(at.y - b.y) > b.w * 1.5:
			continue
		var s := fposmod(b.x * 0.411 + b.y * 0.831, 1.0)
		var fill := smoothstep(0.04 + s * 0.26, 0.95, wet)
		if fill < 0.09:
			continue
		var q := (at - Vector2(b.x, b.y)) / Vector2(b.z, b.w)
		q.y = (q.y + q.x * (s - 0.5) * 0.83) * (1.0 + 0.49 * s)
		if (q * Vector2(1.09, 1.23)).length() < 0.14 + 0.79 * sqrt(fill):
			return true
	return false

# ================================================================ every frame

func step(delta: float) -> void:
	if not is_drawing():
		return
	_frame += 1
	_settle = maxi(0, _settle - 1)
	var w := clock
	var live := _is_live()
	var dt := 0.0 if w.frozen else maxf(0.0, delta)
	if _relief != null and not is_equal_approx(_heading, w.direction):
		_heading = w.direction
		_wind_mat.set_shader_parameter("wind_axis", w.wind_axis())
		_wind.render_target_update_mode = SubViewport.UPDATE_ONCE
		_changed = true
	# economy: while something moves every third time is enough; at rest update() only draws after a change
	if _has_sky and (not _economy or not live or _frame % 3 == 0) and _light.call("update", w) and not live:
		_changed = true
	_sync_rooms(w, live)
	var dim := minf(ambient.r, minf(ambient.g, ambient.b)) < DAYLIGHT
	_lamps.call("follow", self, dim)
	_put(_ground_mat, "lamps", dim)
	_sync_ground(w, live)
	_sync_puddles(w, live)
	_sync_air(w, live, minf(dt, WeatherClock.MAX_STEP))
	_sync_bolts(w)
	if _tracks.call("tick", dt * (0.009 + 0.029 * w.level("snow") + 0.286 * w.storm + 0.19 * w.level("rain"))):
		_put(_tracks_mat, "erosion", _tracks.get("erosion"), true)
	if _changed:
		_changed = false
		_settle = SETTLE


# set a shader value only when it changed; `quiet`: runs with the time, does not count as a change
func _put(mat: ShaderMaterial, key: String, value: Variant, quiet: bool = false) -> void:
	var seen: Dictionary = _put_values.get_or_add(mat, {})
	if seen.get(key) == value:
		return
	seen[key] = value
	mat.set_shader_parameter(key, value)
	if not quiet:
		_changed = true


# daylight in rooms: moves with the hour, gone at night and under thick clouds
func _sync_rooms(w: WeatherClock, live: bool) -> void:
	var height := sin((w.hour - 6.0) * PI / 12.0)
	var day := smoothstep(-0.12, 0.3, height)
	var sun := w.level("sun") * smoothstep(0.0, 0.2, height) * w.window_light
	var on: bool = _has_sky and w.window_light > 0.001 and bool(_rooms.call("has_windows")) and (day > 0.001 or w.flash > 0.002)
	_put(_ground_mat, "rooms", on)
	if on and _rooms.call("update", w.hour, Light.sun_vector):
		_changed = true
		_set_motes(_rooms.get("beams"))
	_put(_ground_mat, "room_sun", sun if on else 0.0)
	_put(_ground_mat, "room_day", day * w.window_light * (1.0 - 0.45 * w.level("cloud")) if on else 0.0)
	_put(_ground_mat, "sun_low", 1.0 - smoothstep(0.1, 0.6, height))
	var dusty := on and sun > 0.05 and _motes_count > 0
	for v: View in _views.values():
		v.motes.visible = dusty
	if dusty:
		_put(_motes_mat, "sun", minf(1.0, sun * 1.2))
		if live or not (_put_values[_motes_mat] as Dictionary).has("time_s"):
			_put(_motes_mat, "time_s", w.clock, true)


func _set_motes(beams: Array[Rect2]) -> void:
	var counts := PackedFloat32Array()
	var sum := 0.0
	for r in beams:
		counts.append(maxf(6.0, r.get_area() / (unit * unit * WeatherKinds.CELL * WeatherKinds.CELL) * ROOM_DUST))
		sum += counts[-1]
	var less := minf(1.0, ROOM_DUST_MAX / maxf(1.0, sum))
	var data := PackedFloat32Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 9
	_motes_count = 0
	for k in beams.size():
		var r := Rect2(beams[k].position / unit / world, beams[k].size / unit / world)
		for i in ceili(counts[k] * less):
			data.append_array([1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, r.position.x, r.position.y, r.size.x, r.size.y,
				rng.randf(), rng.randf(), rng.randf(), rng.randf()])
			_motes_count += 1
	var mesh := _mesh(_motes_count, true, data, world)
	for v: View in _views.values():
		v.motes.multimesh = mesh


func _sync_ground(w: WeatherClock, live: bool) -> void:
	var m := _ground_mat
	var c := w.climate
	var height := sin((w.hour - 6.0) * PI / 12.0)
	var up := smoothstep(0.0, 0.36, height)
	var sun := w.level("sun")
	_put(m, "ambient", Vector3(ambient.r, ambient.g, ambient.b))
	_put(m, "cave_tint", _underground and own_light)
	_put(m, "day", smoothstep(-0.17, 0.43, height) if own_light else 1.0)
	_put(m, "dusk", 1.0 - smoothstep(0.0, 0.45, absf(height - 0.13)) if own_light else 0.0)
	_put(m, "sun_tone", sun if own_light else sun * up)
	_put(m, "sunlight", sun * up)
	var axis: Vector2 = Light.sun_vector(w.hour)
	_put(m, "sun_axis", axis)
	_put(m, "sample_offset", axis * (0.316 / 24.0) / (world / Light.REF))
	_put(m, "shadow_strength", w.shadow_strength)
	_put(m, "cloud_opacity", w.cloud_opacity)
	for k: String in ["cloud", "rays", "mist", "sand", "hot"]:
		_put(m, k, w.level(k))
	_put(m, "frost", w.level("snow"))
	_put(m, "wet", maxf(w.level("rain"), w.level("hail")))
	_put(m, "saturation", c.wetness)
	_put(m, "storm", w.storm)
	_put(m, "snow_pack", c.pack)
	_put(m, "snow_depth", c.snow_depth)
	_put(m, "lake_ice", 1.0 - smoothstep(LAKE_ICE.x, LAKE_ICE.y, c.temperature))
	_put(m, "bank_axis", c.banks)
	_put(m, "front", c.front_vector())
	var clouds := c.front_mix()
	_put(m, "front_cloud", Vector2(clouds.x, clouds.y))
	_put(m, "source_count", _mist_count())
	_put(m, "springs", c.source_marks(level_id))
	_put(m, "mist_strength", c.density)
	_put(m, "flash", w.flash if w.flash > 0.002 else 0.0)
	_put(m, "strike", w.strike / world)
	if live or not (_put_values[m] as Dictionary).has("time_s"):
		_put(m, "time_s", w.clock, true)
		_put(m, "drift", w.drift, true)
		_put(m, "gust", w.gust, true)
		_put(m, "wind_axis", w.wind_axis(), true)
		_put(m, "snow_shift_broad", (w.snow_travel * 0.000414 / _spread).posmod(SHIFT_WRAP), true)
		_put(m, "snow_shift_fine", (w.snow_travel * 0.00245 / _spread).posmod(SHIFT_WRAP), true)


func _sync_puddles(w: WeatherClock, live: bool) -> void:
	var c := w.climate
	var wet := water()
	var on := wet > 0.015 and _has_sky and not _puddles.is_empty()
	for v: View in _views.values():
		(v.ground.get_child(1) as Node2D).visible = on
		(v.ground.get_child(2) as Node2D).visible = int(_tracks.get("count")) > 0 and (c.pack > 0.03 or c.wetness > 0.15)
	# blue prints with a rim only where the cover has closed (snowdrift in drifts.gdshaderinc), not on the last patches
	_put(_tracks_mat, "snow", smoothstep(0.2, 0.5, c.pack))
	_put(_tracks_mat, "mud", smoothstep(0.15, 0.5, c.wetness) * (1.0 - c.ice))
	if not on:
		return
	var m := _puddle_mat
	var height := sin((w.hour - 6.0) * PI / 12.0)
	_put(m, "phase", (w.hour - 6.0) * PI / 12.0)
	_put(m, "day", smoothstep(-0.17, 0.43, height) if own_light else 1.0)
	_put(m, "dusk", 1.0 - smoothstep(0.0, 0.45, absf(height - 0.13)) if own_light else 0.0)
	_put(m, "sun", w.level("sun") * smoothstep(-0.17, 0.43, height))
	_put(m, "frozen_water", c.ice)
	_put(m, "water", wet)
	_put(m, "hot", w.level("hot"))
	_put(m, "sand", w.level("sand"))
	_put(m, "wind", float(w.current["wind"]))
	_put(m, "rain", w.level("rain"))
	_put(m, "cloud", w.level("cloud"))
	_put(m, "veil", clampf(0.62 * w.level("snow") + 0.31 * w.storm + 0.5 * w.level("mist"), 0.0, 0.97))
	_put(m, "flash", w.flash if w.flash > 0.002 else 0.0)
	_put(m, "waves", PackedVector3Array(_waves))
	if live or not (_put_values[m] as Dictionary).has("time_s"):
		_put(m, "time_s", w.clock, true)


func _sync_air(w: WeatherClock, live: bool, dt: float) -> void:
	var blow := w.wind_axis() * float(w.current["wind"])
	var cells := world.x * world.y / (WeatherKinds.CELL * WeatherKinds.CELL)
	var less := ECONOMY if _economy else 1.0
	for i in FALLS.size():
		var id := FALLS[i]
		var amount := w.fall_amount(id) if _has_sky else 0.0
		var mat: ShaderMaterial = _fall_mats[id]
		var snow_count := 0
		if id == "snow" and amount > 0.0:
			snow_count = mini(_snow_mesh.instance_count, roundi(cells * _density(id, w) * amount * less))
			_snow_mesh.visible_instance_count = snow_count
		for v: View in _views.values():
			var node: MultiMeshInstance2D = v.falls[id]
			var n := snow_count
			if id != "snow":
				n = _fill(node, v, DROP_TILE, PER_CELL[id] * less * amount)
			node.visible = n > 0 and _open_sky
			(v.falls["open_" + id] as CanvasItem).visible = amount > 0.0 and _open_count > 0
		if id == "snow":
			if snow_count > 0 and _open_sky:
				_snow.call("step", dt, w, snow_count)
				_put(mat, "snow_state", _snow.get("texture"), true)
			else:
				_snow.call("reset")
		if amount <= 0.0:
			continue
		_put(mat, "front", w.climate.front_vector())
		_put(mat, "front_amount", w.fall_shares(id))
		var o: ShaderMaterial = _open_mats[id]
		_put(o, "amount", w.level(id) * less)
		_put(o, "per_cell", _density(id, w))
		if id == "snow":
			_put(mat, "blizzard", w.storm)
			var blown := 0.0 if _underground else w.storm
			_put(o, "blown", blown)
			_put(o, "travel", w.snow_travel if blown > 0.0 else Vector2.ZERO, true)
		if live or not (_put_values[mat] as Dictionary).has("time_s"):
			for x: ShaderMaterial in [mat, o]:
				_put(x, "time_s", w.clock, true)
				_put(x, "air", blow, true)
	# dust and sand
	var sand := w.level("sand")
	var per_cell := PER_CELL["dust"] * w.level("dust") + PER_CELL["sand"] * sand as float
	var dusty := _has_sky and (w.level("dust") > 0.005 or sand > 0.005)
	for v: View in _views.values():
		v.dust.visible = dusty
		if dusty:
			_fill(v.dust, v, DUST_TILE, per_cell * less)
	if dusty:
		_put(_dust_mat, "sand", sand)
		_put(_dust_mat, "daylight", w.level("sun") * smoothstep(0.0, 0.36, sin((w.hour - 6.0) * PI / 12.0)))
		_put(_dust_mat, "rays", w.level("rays"))
		if live or not (_put_values[_dust_mat] as Dictionary).has("time_s"):
			_put(_dust_mat, "time_s", w.clock, true)
			_put(_dust_mat, "drift", w.drift, true)
			_put(_dust_mat, "air", blow, true)


func _sync_bolts(w: WeatherClock) -> void:
	var on := w.bolt_age < 1.4 and not w.bolt_distant and not w.bolts.is_empty() and _has_sky
	for v: View in _views.values():
		v.bolts.visible = on
		if on:
			v.bolts.self_modulate.a = exp(-w.bolt_age * 3.8) * (0.28 if w.gentle else 1.0)
	if on and w.strike != _bolt_seen:
		_bolt_seen = w.strike
		for v: View in _views.values():
			v.bolts.queue_redraw()


func _draw_bolts(node: Node2D) -> void:
	if clock == null:
		return
	for i in clock.bolts.size():
		var k := 1.0 if i == 0 else 0.44
		node.draw_polyline(clock.bolts[i], Color(0.38, 0.53, 1.0, 0.20), k * 21.0, true)
		node.draw_polyline(clock.bolts[i], Color(0.51, 0.68, 1.0, 0.64), k * 8.0, true)
		node.draw_polyline(clock.bolts[i], Color(0.94, 0.98, 1.0), k * 3.0, true)


# particles per cell of a kind at full strength
func _density(id: String, w: WeatherClock) -> float:
	return float(PER_CELL[id]) * (lerpf(CALM_SNOW, 1.0, w.storm) if id == "snow" else 1.0)


# the tiles a view shows (index of the first, how many)
func _tiles(rect: Rect2, tile: float) -> Rect2i:
	var map := Rect2(Vector2.ZERO, world)
	var need := rect.grow(VIEW_MARGIN).intersection(map) if rect.has_area() else map
	if not need.has_area():
		return Rect2i()
	var from := Vector2i((need.position / tile).floor())
	return Rect2i(from, Vector2i((need.end / tile).ceil()) - from)


# so many particles that every tile in view has its share; fewer per tile when the mesh is too small. Returns the number.
func _fill(node: MultiMeshInstance2D, v: View, tile: float, per_cell: float) -> int:
	var t := _tiles(v.rect, tile)
	if t.size.x * t.size.y <= 0 or per_cell <= 0.0:
		return 0
	var tiles := t.size.x * t.size.y
	var each := clampi(roundi(per_cell * tile * tile / (WeatherKinds.CELL * WeatherKinds.CELL)), 1, maxi(1, node.multimesh.instance_count / tiles))
	var n := mini(node.multimesh.instance_count, each * tiles)
	if v.on():
		node.multimesh.visible_instance_count = n
		node.set_instance_shader_parameter("field", Vector4(t.position.x, t.position.y, t.size.x, each))
	return n


func _refresh_shown() -> void:
	var on := is_drawing()
	var bits := 0
	for id in VIEWS:
		var v: View = _views[id]
		var here := on and v.on()
		v.ground.visible = here
		v.air.visible = here
		for c: CanvasItem in v.ground.get_children() + v.air.get_children():
			c.set_instance_shader_parameter("strength", v.strength)
		if here:
			bits |= LAYER_GM if id == "gm" else LAYER_PLAYERS
	if not on:
		_lamps.call("follow", self, false)
	bits &= screen_readers
	screen_copy.visible = bits != 0
	if bits:
		screen_copy.visibility_layer = bits


## Call after mist sources were added or removed on a level without open sky (step() does nothing while hidden).
func refresh() -> void:
	_refresh_shown()
	_settle = SETTLE

# ================================================================ building

func _make_view(bit: int) -> View:
	var v := View.new()
	var quad := Sprite2D.new()
	quad.texture = _white_texture()
	quad.centered = false
	quad.material = _ground_mat
	v.ground.add_child(quad)
	v.ground.add_child(_instances(_puddle_mat, null))
	v.ground.add_child(_instances(_tracks_mat, _tracks.get("mesh")))
	for id in FALLS:
		v.falls[id] = _instances(_fall_mats[id], null)
		v.air.add_child(v.falls[id])
	for id in FALLS:
		v.falls["open_" + id] = _instances(_open_mats[id], null)
		v.air.add_child(v.falls["open_" + id])
	v.bolts = Node2D.new()
	v.bolts.material = _bolt_mat
	v.bolts.visible = false
	v.bolts.draw.connect(_draw_bolts.bind(v.bolts))
	v.air.add_child(v.bolts)
	v.dust = _instances(_dust_mat, null)
	v.air.add_child(v.dust)
	v.motes = _instances(_motes_mat, null)
	v.air.add_child(v.motes)
	for root: Node2D in [v.ground, v.air]:
		root.visibility_layer = bit
		for c: CanvasItem in root.get_children():
			c.visibility_layer = bit
	ground.add_child(v.ground)
	air.add_child(v.air)
	return v


func _instances(mat: ShaderMaterial, mesh: MultiMesh) -> MultiMeshInstance2D:
	var n := MultiMeshInstance2D.new()
	n.material = mat
	n.multimesh = mesh
	n.visible = false
	return n


func _all_mats() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = [_ground_mat, _puddle_mat, _tracks_mat, _dust_mat, _motes_mat, _bolt_mat]
	for m: ShaderMaterial in _fall_mats.values() + _open_mats.values():
		out.append(m)
	return out


func _build_particles() -> void:
	var cells := world.x * world.y / (WeatherKinds.CELL * WeatherKinds.CELL)
	var snow := clampi(ceili(cells * PER_CELL["snow"]), 16, LIMITS["snow"])
	_snow_mesh = _particle_mesh(snow)
	_snow.call("configure", snow, _seeds(snow))
	_snow.call("set_terrain", world, _relief, _wind.get_texture())
	for v: View in _views.values():
		(v.falls["snow"] as MultiMeshInstance2D).multimesh = _snow_mesh
		for id: String in ["hail", "rain"]:
			(v.falls[id] as MultiMeshInstance2D).multimesh = _tile_mesh(id, DROP_TILE, PER_CELL[id])
		v.dust.multimesh = _tile_mesh("dust", DUST_TILE, PER_CELL["dust"] + PER_CELL["sand"])


# bare quads: the shader places them by their number
func _tile_mesh(id: String, tile: float, per_cell: float) -> MultiMesh:
	var tiles := (world / tile).ceil()
	var m := MultiMesh.new()
	m.transform_format = MultiMesh.TRANSFORM_2D
	m.mesh = QuadMesh.new()
	m.instance_count = mini(ceili(tiles.x * tiles.y * per_cell * tile * tile / (WeatherKinds.CELL * WeatherKinds.CELL)), LIMITS[id])
	var data := PackedFloat32Array()
	data.resize(m.instance_count * 8)
	for i in m.instance_count:
		data[i * 8] = 1.0
		data[i * 8 + 5] = 1.0
	m.buffer = data
	m.custom_aabb = AABB(Vector3(-64, -64, -1), Vector3(world.x + 128, world.y + 128, 2))
	return m


static func _seeds(count: int) -> PackedFloat32Array:
	var have := _seed_cache
	if have.size() < count * 4:
		var rng := RandomNumberGenerator.new()
		rng.seed = SEED
		have = PackedFloat32Array()
		have.resize(count * 4)
		for i in have.size():
			have[i] = rng.randf()
		_seed_cache = have
	return have


func _particle_mesh(count: int) -> MultiMesh:
	var seeds := _seeds(count)
	var data := PackedFloat32Array()
	data.resize(count * 12)
	for i in count:
		var o := i * 12
		data[o] = 1.0
		data[o + 5] = 1.0
		for k in 4:
			data[o + 8 + k] = seeds[i * 4 + k]
	return _mesh(count, false, data, world)


static func _mesh(count: int, colours: bool, data: PackedFloat32Array, area: Vector2) -> MultiMesh:
	var m := MultiMesh.new()
	m.transform_format = MultiMesh.TRANSFORM_2D
	m.use_colors = colours
	m.use_custom_data = true
	m.mesh = QuadMesh.new()
	m.instance_count = count
	if count > 0:
		m.buffer = data
	m.custom_aabb = AABB(Vector3(-64, -64, -1), Vector3(area.x + 128, area.y + 128, 2))
	return m


func _set_puddles(list: Array, tones: PackedFloat32Array) -> void:
	_puddles.clear()
	var data := PackedFloat32Array()
	for q: Vector4 in list:
		# whole pixels: the shader makes the shape from the centre
		var b := Vector4(roundf(q.x / unit), roundf(q.y / unit), q.z / unit, q.w / unit)
		_puddles.append(b)
		data.append_array([1.0, 0.0, 0.0, b.x, 0.0, 1.0, 0.0, b.y,
			floorf(b.x / 64.0), floorf(b.y / 64.0), fmod(b.x, 64.0), fmod(b.y, 64.0), b.z, b.w,
			tones[_puddles.size() - 1] if tones.size() >= _puddles.size() else 1.0, 0.0])
	_puddle_mesh = _mesh(_puddles.size(), true, data, world)
	for v: View in _views.values():
		(v.ground.get_child(1) as MultiMeshInstance2D).multimesh = _puddle_mesh


# drops of their own for every open opening, and for every place lit through a hole in the level above (`shafts`)
func _set_openings(shafts: Array) -> void:
	var rows: Array = []
	var sum := 0.0
	var cell2 := WeatherKinds.CELL * WeatherKinds.CELL * unit * unit
	var lit := openings.filter(func(o: Dictionary) -> bool:
		return bool(o.get("open", true)) and float(o.get("sky", 0.0)) > 0.01 and str(o.get("role", "ceiling")) == "ceiling")
	for o: Dictionary in lit + shafts:
		var r: Rect2 = o["rect"]
		var n := maxf(OPENING_LEAST, r.size.x * r.size.y / cell2 * PER_CELL["opening"])
		rows.append([Rect2(r.position / unit / world, r.size / unit / world), n])
		sum += n
	var less := minf(1.0, float(LIMITS["opening"]) / maxf(1.0, sum))
	for m: ShaderMaterial in _open_mats.values():
		m.set_shader_parameter("thin", less)
	_ground_mat.set_shader_parameter("holes", not rows.is_empty())
	var data := PackedFloat32Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 4
	_open_count = 0
	for row: Array in rows:
		var r: Rect2 = row[0]
		for i in ceili(float(row[1]) * less):
			data.append_array([1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, r.position.x, r.position.y, r.size.x, r.size.y,
				rng.randf(), rng.randf(), rng.randf(), rng.randf()])
			_open_count += 1
	_open_mesh = _mesh(_open_count, true, data, world)
	for v: View in _views.values():
		for id in FALLS:
			(v.falls["open_" + id] as MultiMeshInstance2D).multimesh = _open_mesh


static func _texture(old: ImageTexture, img: Image) -> ImageTexture:
	if not img.has_mipmaps():
		img = img.duplicate()
		img.generate_mipmaps()
	if old != null and old.get_size() == Vector2(img.get_size()) and old.get_format() == img.get_format():
		old.update(img)
		return old
	return ImageTexture.create_from_image(img)


static func _white_texture() -> Texture2D:
	if _white == null:
		var img := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		_white = ImageTexture.create_from_image(img)
	return _white


# white noise, two channels
static func _detail_texture() -> Texture2D:
	if _detail == null:
		var rng := RandomNumberGenerator.new()
		rng.seed = 18773
		var ints := PackedInt32Array()
		ints.resize(32768)
		for i in ints.size():
			ints[i] = rng.randi()
		_detail = ImageTexture.create_from_image(Image.create_from_data(256, 256, false, Image.FORMAT_RG8, ints.to_byte_array()))
	return _detail
