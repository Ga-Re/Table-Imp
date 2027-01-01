class_name PlayAudio
extends Node
## The GM's audio mixer of the live session (child "Audio" of the Play autoload):
##   * buses created in code (AudioBuses): Master <- Music | Ambience | Effects | Map, each with volume + mute
##     (+ cheap peak meters), persisted globally in the setting "audio_buses"
##   * music deck (AudioMusic): scene playlist with crossfade, shuffle, repeat, next / previous
##   * ANY number of simultaneous ambience layers (AudioLayer) with own volume, fade in / out, on / off and an
##     optional random-interval one-shot mode (thunder every 20–60 s)
##   * soundboard (AudioBoard): pads of the scene + global favourites, one-shots or loops on demand
##   * map emitters are played by map/ on AudioBuses.map_bus() ("Map")
##
## Persistence: ambience layers (Model.ambience_layer(): asset_id, volume, enabled, random, interval) and the
## scene's pads (asset ids) live in the SCENE DOCUMENT (scene.ambience / scene.soundboard, saved debounced via
## Campaigns.save_scene); the live state (music track + position, loops on) lives in the play state file
## (Play.export_state()["audio"]); favourites, bus volumes, crossfade, shuffle / repeat are App settings.
## Headless-safe: every state is tracked, nothing is played.

## Anything visible changed (play state, volumes, …) → light refresh of the panel.
signal changed
## The list of ambience layers of the scene changed (added / removed / reloaded) → rebuild of the rows.
signal layers_changed
## Scene pads or favourites changed → rebuild of the pad grid.
signal pads_changed
## The scene playlist changed → rebuild of the music list.
signal playlist_changed
## Live state for the play state file changed (music track, loops) → Play.mark_dirty().
signal state_dirty
## The music deck ran out of tracks (repeat off). channel is always "music" (kept for compatibility).
signal track_finished(channel: String)
## mapprops (wave 7): the background sounds of the live map were (re)loaded → rebuild of the "Map sounds" rows.
signal map_sounds_changed

## Legacy channel keys (play_item / current / stop …): music deck and ambience layers.
const CHANNELS: Array[String] = ["music", "ambience"]
## English labels, translated at display: PlayAudio.channel_label().
const CHANNEL_LABELS := {"music": "Music", "ambience": "Ambience", "sfx": "Effect"}
const BUS_SETTING := "audio_buses"
const FAV_SETTING := "audio_favourites"
const MAX_PADS := 48

var music: AudioMusic
var board: AudioBoard
## Fade in / out of ambience layers in seconds.
var layer_fade := 2.0

var crossfade: float:
	get:
		return music.crossfade
	set(v):
		music.crossfade = clampf(v, 0.0, 10.0)

## Master volume 0..1 (Master bus).
var master: float:
	get:
		return bus_volume(AudioBuses.MASTER)
	set(v):
		set_bus_volume(AudioBuses.MASTER, v)

var _bus: Dictionary = {}                # bus -> {volume, mute}
var _duck := 1.0                         # set_duck()
var _duck_to := 1.0
var _duck_tween: Tween
var _layers: Array[AudioLayer] = []
var _scene: Dictionary = {}              # scene doc being played ({} = none)
var _favs: Array[String] = []
var _scene_timer: Timer
var _settings_timer: Timer
var _settings_dirty: Dictionary = {}     # setting key -> true
var _scene_pending := false              # scene doc edited, save pending
# mapprops (wave 7): background sounds of the live map (Model.map_sound_entry) on the Map bus
var _map_sounds: Array[AudioMapSound] = []
# levels-fix (wave 7): map sounds are stored per level — the GM's live mixer state of every level of the live map
# ({level id: {entry id: live}}, state.json "audio.map_sounds_levels") and the level the bound sounds belong to
var _map_live_levels: Dictionary = {}
var _map_level := ""


func _init() -> void:
	AudioBuses.ensure()
	music = AudioMusic.new()
	music.name = "Music"
	add_child(music)
	board = AudioBoard.new()
	board.name = "Board"
	add_child(board)
	music.changed.connect(_on_music_changed)
	music.finished.connect(func() -> void: track_finished.emit("music"))
	board.changed.connect(func() -> void:
		changed.emit()
		state_dirty.emit())
	_scene_timer = _timer(0.6, _save_scene_now)
	_settings_timer = _timer(0.5, _flush_settings)


func _timer(seconds: float, fn: Callable) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = seconds
	t.timeout.connect(fn)
	add_child(t)
	return t


func _ready() -> void:
	_load_settings()
	Campaigns.changed.connect(_on_campaigns_changed)
	App.workspace_changed.connect(_load_settings)


func _exit_tree() -> void:
	_flush_settings()
	_save_scene_now()


func _load_settings() -> void:
	var raw: Variant = App.get_setting(BUS_SETTING, {})
	_bus = {}
	for s: Array in AudioBuses.STRIPS:
		var b: StringName = s[0]
		var d: Dictionary = (raw as Dictionary).get(str(b), {}) if raw is Dictionary and (raw as Dictionary).get(str(b)) is Dictionary else {}
		var fallback := AudioBuses.DEFAULT_VOLUME
		# migrate the volumes of the old two-channel soundboard
		match b:
			AudioBuses.MASTER: fallback = float(App.get_setting("play_vol_master", 1.0))
			AudioBuses.MUSIC: fallback = float(App.get_setting("play_vol_music", AudioBuses.DEFAULT_VOLUME))
			AudioBuses.AMBIENCE: fallback = float(App.get_setting("play_vol_ambience", AudioBuses.DEFAULT_VOLUME))
			AudioBuses.EFFECTS: fallback = float(App.get_setting("play_vol_sfx", 1.0))
			AudioBuses.MAP: fallback = 1.0
		_bus[b] = {"volume": clampf(Store.f(d.get("volume", fallback), fallback), 0.0, 1.0), "mute": bool(d.get("mute", false))}
	crossfade = clampf(float(App.get_setting("play_crossfade", 1.5)), 0.0, 10.0)
	layer_fade = clampf(float(App.get_setting("audio_layer_fade", 2.0)), 0.0, 10.0)
	music.shuffle = bool(App.get_setting("audio_music_shuffle", false))
	music.set_repeat(str(App.get_setting("audio_music_repeat", "all")))
	_favs = []
	var favs: Variant = App.get_setting(FAV_SETTING, [])
	if favs is Array:
		for id in favs:
			if not str(id).is_empty() and not _favs.has(str(id)):
				_favs.append(str(id))
	apply_buses()

# ================================================================ buses

## Push every bus volume / mute to the AudioServer (also after map/ created its bus).
## The campaign switched its "Audio & ambience" module off: whatever the scene, the map or the weather starts stays
## silent (the mixer's own mute buttons are not touched).
var module_off := false

func _sync_module() -> void:
	var off := not _scene.is_empty() and not CampaignSettings.module_on(str(_scene.get("campaign_id", "")), "audio")
	if off != module_off:
		module_off = off
		apply_buses()


func apply_buses() -> void:
	AudioBuses.ensure()
	for b: StringName in _bus:
		_apply(b)


func _apply(b: StringName) -> void:
	var f := _duck if b in [AudioBuses.MUSIC, AudioBuses.AMBIENCE, AudioBuses.MAP] else 1.0
	AudioBuses.apply(b, float(_bus[b]["volume"]) * f, bool(_bus[b]["mute"]) or (module_off and b != AudioBuses.MASTER))


## Music, ambience and map sounds are this much quieter for a while (the pause screen); their sliders stay where they are.
func set_duck(f: float, seconds := 1.5) -> void:
	if is_equal_approx(f, _duck_to):
		return
	_duck_to = f
	if _duck_tween != null:
		_duck_tween.kill()
	var go := func(v: float) -> void:
		_duck = v
		apply_buses()
	if App.is_headless():
		go.call(f)
		return
	_duck_tween = create_tween()
	_duck_tween.tween_method(go, _duck, f, seconds)


func duck() -> float:
	return _duck_to


func bus_volume(bus: StringName) -> float:
	return float((_bus.get(bus, {}) as Dictionary).get("volume", AudioBuses.DEFAULT_VOLUME))


func set_bus_volume(bus: StringName, v: float) -> void:
	if not _bus.has(bus):
		_bus[bus] = {"volume": AudioBuses.DEFAULT_VOLUME, "mute": false}
	_bus[bus]["volume"] = clampf(v, 0.0, 1.0)
	_apply(bus)
	_queue_setting(BUS_SETTING)


func is_bus_muted(bus: StringName) -> bool:
	return bool((_bus.get(bus, {}) as Dictionary).get("mute", false))


func set_bus_muted(bus: StringName, on: bool) -> void:
	if not _bus.has(bus):
		_bus[bus] = {"volume": AudioBuses.DEFAULT_VOLUME, "mute": false}
	_bus[bus]["mute"] = on
	_apply(bus)
	_queue_setting(BUS_SETTING)
	changed.emit()


## Output level of a bus 0..1 (meters).
func bus_peak(bus: StringName) -> float:
	return AudioBuses.peak(bus)

# ================================================================ scene binding

## Bind the mixer to a scene (Play._load_scene): music queue = playlist, ambience layers from scene.ambience
## (enabled ones fade in; layers shared with the previous scene keep playing), live state restored from
## `saved` (Play state file section "audio": {music: {id, playing, position}, loops: [ids]}).
func load_scene(scene: Dictionary, saved: Dictionary = {}) -> void:
	_save_scene_now()
	_scene = scene
	_sync_module()
	_normalise(scene)
	_sync_scene()
	_load_map_sounds(_bind_map_levels(saved))   # mapprops (+ levels-fix: live state of the shown level)
	var m: Dictionary = saved.get("music", {}) if saved.get("music") is Dictionary else {}
	var mid := str(m.get("id", ""))
	if not mid.is_empty() and bool(m.get("playing", false)) and Library.has_item(mid):
		if music.current() != mid:
			music.play(mid, maxf(0.0, Store.f(m.get("position", 0.0))))
	elif not music.current().is_empty() and not music.queue().has(music.current()):
		music.stop()
	var loops: Array = saved.get("loops", []) if saved.get("loops") is Array else []
	for id: String in board.active_loops():
		if not loops.has(id):
			board.set_loop(id, false, 0.6)
	for id in loops:
		if Library.has_item(str(id)):
			board.set_loop(str(id), true, 0.6)
	apply_buses()
	pads_changed.emit()
	playlist_changed.emit()
	changed.emit()


## The scene ends (Play.stop / workspace switch / scene deleted): fade everything out and forget the scene.
func unload_scene(fade: float = 0.6) -> void:
	if module_off:
		fade = 0.0                       # the buses are opened again below: nothing silent may fade out audibly
	_save_scene_now()
	stop_all(fade)
	for l in _layers:
		_free_layer(l, fade)
	_layers.clear()
	_unload_map_sounds(fade)   # mapprops
	_map_live_levels = {}      # levels-fix
	_map_level = ""
	_scene = {}
	_sync_module()
	music.set_queue([])
	layers_changed.emit()
	pads_changed.emit()
	playlist_changed.emit()
	changed.emit()


func has_scene() -> bool:
	return not _scene.is_empty()


## Live state for the play state file.
func export_state() -> Dictionary:
	return {
		"music": {"id": music.current(), "playing": music.is_playing(), "position": snappedf(music.position(), 0.1)},
		"loops": board.active_loops(),
		"map_sounds": export_map_sounds(),   # mapprops
		"map_sounds_levels": export_map_sounds_levels(),   # levels-fix
	}


## Silence everything without changing the scene's configuration (layers stay "enabled" in the scene doc).
func stop_all(fade: float = 0.4) -> void:
	music.stop(fade)
	for l in _layers:
		if l.is_active():
			l.stop(fade)
	board.stop_all(fade)
	for ms in _map_sounds:   # mapprops
		if ms.is_active():
			ms.stop(fade)
	changed.emit()
	state_dirty.emit()


## Panic / "fade all" button: fade out music, every ambience layer (switched off in the scene) and all pads.
func panic(fade: float = 1.5) -> void:
	for l in _layers:
		l.doc["enabled"] = false
	for ms in _map_sounds:   # mapprops-fix: stay off when the scene is entered again (state.json audio.map_sounds)
		ms.live["on"] = false
	stop_all(fade)
	_save_scene_soon()


func is_anything_playing() -> bool:
	if not music.current().is_empty() or board.is_anything_playing():
		return true
	for l in _layers:
		if l.is_active():
			return true
	for ms in _map_sounds:   # mapprops
		if ms.is_active():
			return true
	return false

# ================================================================ music

func play_music(item_id: String) -> void:
	music.play(item_id)


func music_next() -> void:
	music.next()


func music_prev() -> void:
	music.prev()


func set_shuffle(on: bool) -> void:
	music.set_shuffle(on)
	App.set_setting("audio_music_shuffle", on)


func cycle_repeat() -> String:
	var r := music.cycle_repeat()
	App.set_setting("audio_music_repeat", r)
	return r


func set_crossfade(seconds: float) -> void:
	crossfade = seconds
	_queue_setting("play_crossfade")


## Scene playlist ids (all entries, any category).
func playlist_ids() -> Array[String]:
	var out: Array[String] = []
	for id in _scene.get("playlist", []):
		out.append(str(id))
	return out


## Add a sound to the scene playlist (saved). at = insert position (-1 = append; an existing entry moves).
func add_to_playlist(asset_id: String, at: int = -1) -> bool:
	if asset_id.is_empty() or _scene.is_empty():
		return false
	var arr: Array = _scene["playlist"]
	var j := arr.find(asset_id)
	if j >= 0:
		arr.remove_at(j)
		if at > j:
			at -= 1
	arr.insert(clampi(at, 0, arr.size()) if at >= 0 else arr.size(), asset_id)
	music.set_queue(music_ids(arr))
	_save_scene_soon()
	playlist_changed.emit()
	return true


func remove_from_playlist(asset_id: String) -> void:
	if _scene.is_empty():
		return
	(_scene["playlist"] as Array).erase(asset_id)
	music.set_queue(music_ids(_scene["playlist"]))
	_save_scene_soon()
	playlist_changed.emit()


func move_in_playlist(asset_id: String, delta: int) -> void:
	var arr: Array = _scene.get("playlist", [])
	var i := arr.find(asset_id)
	var j := i + delta
	if i < 0 or j < 0 or j >= arr.size():
		return
	arr.remove_at(i)
	arr.insert(j, asset_id)
	music.set_queue(music_ids(arr))
	_save_scene_soon()
	playlist_changed.emit()

# ================================================================ ambience layers

func layer_count() -> int:
	return _layers.size()


func layer(i: int) -> AudioLayer:
	return _layers[i] if i >= 0 and i < _layers.size() else null


func layers() -> Array[AudioLayer]:
	return _layers.duplicate()


## Index of the first layer playing `asset_id` (-1 if none).
func find_layer(asset_id: String) -> int:
	for i in _layers.size():
		if _layers[i].asset_id() == asset_id:
			return i
	return -1


## Add an ambience layer to the running scene (saved in scene.ambience). Returns its index.
func add_layer(asset_id: String, enabled: bool = true) -> int:
	if asset_id.is_empty() or _scene.is_empty():
		return -1
	var d := Model.ambience_layer(asset_id)
	d["enabled"] = enabled
	(_scene["ambience"] as Array).append(d)
	var l := _new_layer(d)
	_layers.append(l)
	if enabled:
		l.start()
	_save_scene_soon()
	layers_changed.emit()
	changed.emit()
	return _layers.size() - 1


func remove_layer(i: int) -> void:
	var l := layer(i)
	if l == null:
		return
	(_scene["ambience"] as Array).erase(l.doc)
	_layers.remove_at(i)
	_free_layer(l, minf(layer_fade, 1.0))
	_save_scene_soon()
	layers_changed.emit()
	changed.emit()


## Move a layer up / down in the list.
func move_layer(i: int, delta: int) -> void:
	var j := i + delta
	if layer(i) == null or j < 0 or j >= _layers.size():
		return
	var l := _layers[i]
	_layers.remove_at(i)
	_layers.insert(j, l)
	var arr: Array = _scene["ambience"]
	arr.erase(l.doc)
	arr.insert(j, l.doc)
	_save_scene_soon()
	layers_changed.emit()


## Switch a layer on (fade in) / off (fade out); remembered in the scene.
func set_layer_enabled(i: int, on: bool) -> void:
	var l := layer(i)
	if l == null:
		return
	l.doc["enabled"] = on
	if on:
		l.start(layer_fade)
	else:
		l.stop(layer_fade)
	_save_scene_soon()
	changed.emit()


func set_layer_volume(i: int, v: float) -> void:
	var l := layer(i)
	if l == null:
		return
	l.set_volume(v)
	_save_scene_soon()


func set_layer_random(i: int, on: bool, min_s: float = -1.0, max_s: float = -1.0) -> void:
	var l := layer(i)
	if l == null:
		return
	l.set_random(on, min_s, max_s)
	_save_scene_soon()
	changed.emit()


## Fade every layer of the scene in (on) or out (off).
func set_all_layers(on: bool) -> void:
	for i in _layers.size():
		if _layers[i].is_active() != on:
			set_layer_enabled(i, on)


func set_layer_fade(seconds: float) -> void:
	layer_fade = clampf(seconds, 0.0, 10.0)
	for l in _layers:
		l.fade_time = layer_fade
	_queue_setting("audio_layer_fade")

# ================================================================ soundboard

## Pads of the running scene (asset ids).
func scene_pads() -> Array[String]:
	var out: Array[String] = []
	for id in _scene.get("soundboard", []):
		out.append(str(id))
	return out


## Global favourite pads (asset ids, App setting).
func favourites() -> Array[String]:
	return _favs.duplicate()


## Pads in keyboard order (scene pads, then favourites not already on the scene board).
func all_pads() -> Array[String]:
	var out := scene_pads()
	for id in _favs:
		if not out.has(id):
			out.append(id)
	return out


## Pad for keyboard shortcut n (1-based) ("" if none).
func pad_for_key(n: int) -> String:
	var pads := all_pads()
	return pads[n - 1] if n >= 1 and n <= pads.size() else ""


## Add a pad (scene board or favourites). at = insert position (-1 = append). Returns false if nothing changed.
func add_pad(asset_id: String, favourite: bool, at: int = -1) -> bool:
	if asset_id.is_empty():
		return false
	if favourite:
		var i := _favs.find(asset_id)
		if i >= 0:
			_favs.remove_at(i)
			if at > i:
				at -= 1
		elif _favs.size() >= MAX_PADS:
			return false
		_favs.insert(clampi(at, 0, _favs.size()) if at >= 0 else _favs.size(), asset_id)
		App.set_setting(FAV_SETTING, _favs.duplicate())
	else:
		if _scene.is_empty():
			return false
		var arr: Array = _scene["soundboard"]
		var j := arr.find(asset_id)
		if j >= 0:
			arr.remove_at(j)
			if at > j:
				at -= 1
		elif arr.size() >= MAX_PADS:
			return false
		arr.insert(clampi(at, 0, arr.size()) if at >= 0 else arr.size(), asset_id)
		_save_scene_soon()
	pads_changed.emit()
	return true


func remove_pad(asset_id: String, favourite: bool) -> void:
	if favourite:
		_favs.erase(asset_id)
		App.set_setting(FAV_SETTING, _favs.duplicate())
	elif not _scene.is_empty():
		(_scene["soundboard"] as Array).erase(asset_id)
		_save_scene_soon()
	if board.is_loop_on(asset_id) and not all_pads().has(asset_id):
		board.set_loop(asset_id, false)
	pads_changed.emit()


func is_favourite(asset_id: String) -> bool:
	return _favs.has(asset_id)


func trigger_pad(asset_id: String) -> void:
	board.trigger(asset_id)


func set_pad_mode(asset_id: String, mode: String) -> void:
	if board.is_loop_on(asset_id) and mode != "loop":
		board.set_loop(asset_id, false)
	AudioBoard.set_pad_mode(asset_id, mode)
	pads_changed.emit()

# ================================================================ legacy channel API (kept for callers)

## Translated display name of a channel key (music | ambience | sfx).
static func channel_label(channel: String) -> String:
	return I18n.t(str(CHANNEL_LABELS[channel])) if CHANNEL_LABELS.has(channel) else channel


## Channel a library sound item belongs to: its category (music | ambience | sfx).
static func channel_for(item: Dictionary) -> String:
	var cat := str(item.get("category", ""))
	if cat == "music" or cat == "ambience" or cat == "sfx":
		return cat
	var dur := float((item.get("meta", {}) as Dictionary).get("duration", 0.0)) if item.get("meta") is Dictionary else 0.0
	return "sfx" if dur > 0.0 and dur < 12.0 else "ambience"


## Library item id playing on a channel: music = current track, ambience = first active layer.
func current(channel: String) -> String:
	if channel == "music":
		return music.current()
	if channel == "ambience":
		for l in _layers:
			if l.is_active():
				return l.asset_id()
	return ""


func is_playing(channel: String) -> bool:
	return music.is_playing() if channel == "music" else not current(channel).is_empty()


func is_paused(channel: String) -> bool:
	return channel == "music" and music.is_paused()


## Start a library sound: music → deck, ambience → (new or existing) layer switched on, sfx → one-shot.
## channel "" = by category.
func play_item(item_id: String, channel: String = "") -> void:
	if channel.is_empty():
		channel = channel_for(Library.get_item(item_id))
	match channel:
		"music":
			music.play(item_id)
		"ambience":
			var i := find_layer(item_id)
			if i >= 0:
				set_layer_enabled(i, true)
			elif add_layer(item_id) < 0:
				# no scene bound: play as an unsaved temporary layer is not possible → one-shot preview
				board.play_oneshot(item_id)
		_:
			board.play_oneshot(item_id)


func play_sfx(item_id: String) -> void:
	board.play_oneshot(item_id)


func stop(channel: String, fade: float = -1.0) -> void:
	if channel == "music":
		music.stop(fade)
	elif channel == "ambience":
		for i in _layers.size():
			if _layers[i].is_active():
				set_layer_enabled(i, false)


func set_paused(channel: String, paused: bool) -> void:
	if channel == "music":
		music.set_paused(paused)


func get_volume(channel: String) -> float:
	return bus_volume(_channel_bus(channel))


func set_volume(channel: String, v: float) -> void:
	set_bus_volume(_channel_bus(channel), v)


func set_master(v: float) -> void:
	set_bus_volume(AudioBuses.MASTER, v)


## Legacy loop flag of a channel: music → repeat one track.
func get_loop(channel: String) -> bool:
	return channel != "music" or music.repeat == "one"


func set_loop(channel: String, on: bool) -> void:
	if channel == "music":
		music.set_repeat("one" if on else "all")
		App.set_setting("audio_music_repeat", music.repeat)


static func _channel_bus(channel: String) -> StringName:
	match channel:
		"music": return AudioBuses.MUSIC
		"ambience": return AudioBuses.AMBIENCE
	return AudioBuses.EFFECTS

# ================================================================ internals

## The scene doc in place: Model fields filled, ambience entries as full layer dictionaries.
static func _normalise(scene: Dictionary) -> void:
	for key in ["playlist", "ambience", "soundboard"]:
		if not (scene.get(key) is Array):
			scene[key] = []
	var arr: Array = scene["ambience"]
	for i in range(arr.size() - 1, -1, -1):
		if arr[i] is String:
			arr[i] = Model.ambience_layer(str(arr[i]))
		elif arr[i] is Dictionary:
			Model.fill(arr[i], Model.ambience_layer())
		else:
			arr.remove_at(i)


## Music ids of a playlist (the deck's queue). Ambience / sfx entries of older playlists are played through
## their own sections (layer / one-shot) when the GM clicks them.
static func music_ids(playlist: Array) -> Array[String]:
	var out: Array[String] = []
	for id in playlist:
		var it: Dictionary = Library.get_item(str(id))
		if not it.is_empty() and channel_for(it) == "music" and not out.has(str(id)):
			out.append(str(id))
	return out


## Reconcile the live layers with scene.ambience: nodes are kept by dictionary identity, then by asset id
## (so a scene switch or a doc reloaded by another view never restarts a sound that keeps playing).
func _sync_scene() -> void:
	if _scene.is_empty():
		return
	music.set_queue(music_ids(_scene["playlist"]))
	var docs: Array = _scene["ambience"]
	var pool: Array[AudioLayer] = _layers.duplicate()
	var out: Array[AudioLayer] = []
	var structural := false
	for d in docs:
		if not (d is Dictionary):
			continue
		var node: AudioLayer = null
		for l in pool:
			if is_same(l.doc, d):
				node = l
				break
		if node == null:
			for l in pool:
				if l.asset_id() == str(d.get("asset_id", "")):
					node = l
					break
		if node == null:
			node = _new_layer(d)
			structural = true
		else:
			pool.erase(node)
			if not is_same(node.doc, d):
				node.doc = d
		out.append(node)
		node.set_volume(Store.f(d.get("volume", 0.8), 0.8))
		var want := bool(d.get("enabled", true))
		if want and not node.is_active():
			node.start(layer_fade)
		elif not want and node.is_active():
			node.stop(layer_fade)
	for l in pool:
		_free_layer(l, layer_fade)
		structural = true
	if out.size() != _layers.size():
		structural = true
	else:
		for i in out.size():
			if out[i] != _layers[i]:
				structural = true
	_layers = out
	if structural:
		layers_changed.emit()
	changed.emit()


func _new_layer(d: Dictionary) -> AudioLayer:
	var l := AudioLayer.new(d)
	l.fade_time = layer_fade
	l.changed.connect(func() -> void: changed.emit())
	add_child(l)
	return l


func _free_layer(l: AudioLayer, fade: float) -> void:
	if l.is_active():
		l.stop(fade)
	if fade <= 0.01 or not is_inside_tree():
		l.queue_free()
		return
	get_tree().create_timer(fade + 0.1).timeout.connect(func() -> void:
		if is_instance_valid(l):
			l.queue_free())


func _on_music_changed() -> void:
	changed.emit()
	state_dirty.emit()


## Another view saved the running scene (playlist / ambience / pads edited in the campaign view).
func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind == "campaign":
		_sync_module()
	if kind != "scene" or _scene.is_empty() or id != str(_scene.get("id", "")):
		return
	var fresh: Dictionary = Campaigns.get_scene(str(_scene.get("campaign_id", "")), str(_scene.get("session_id", "")), id)
	if fresh.is_empty():
		return
	if not is_same(fresh, _scene):
		_scene = fresh
	_normalise(_scene)
	_sync_scene()
	pads_changed.emit()
	playlist_changed.emit()


## playint-fix: the scene doc's mixer configuration was changed from outside (PlaySky weather sounds carried into a
## scene before it was bound): save it like a mixer edit.
func mark_scene_dirty() -> void:
	_save_scene_soon()


func _save_scene_soon() -> void:
	if _scene.is_empty():
		return
	_scene_pending = true
	if _scene_timer.is_inside_tree():
		_scene_timer.start()
	else:
		_save_scene_now()


## Write a pending scene edit now (also before switching / unloading the scene).
func _save_scene_now() -> void:
	_scene_timer.stop()
	if not _scene_pending or _scene.is_empty():
		_scene_pending = false
		return
	_scene_pending = false
	if not Campaigns.get_scene(str(_scene.get("campaign_id", "")), str(_scene.get("session_id", "")), str(_scene.get("id", ""))).is_empty():
		Campaigns.save_scene(_scene)


func _queue_setting(key: String) -> void:
	_settings_dirty[key] = true
	if _settings_timer.is_inside_tree():
		_settings_timer.start()
	else:
		_flush_settings()


func _flush_settings() -> void:
	_settings_timer.stop()
	for key: String in _settings_dirty:
		match key:
			BUS_SETTING:
				var out := {}
				for b: StringName in _bus:
					out[str(b)] = (_bus[b] as Dictionary).duplicate()
				App.set_setting(BUS_SETTING, out)
			"play_crossfade":
				App.set_setting("play_crossfade", crossfade)
			"audio_layer_fade":
				App.set_setting("audio_layer_fade", layer_fade)
	_settings_dirty.clear()

# ================================================================ map sounds (mapprops, wave 7)
# Background sounds stored in the MAP document (doc.map_sounds, edited in the map editor's "Map" tab) start and
# stop with the map: load_scene() reads the live map of the Play autoload (parent). On a map / scene switch
# entries with the same sound keep playing, the others fade out with their own fade-out time while the new ones
# fade in (crossfade). The GM's live changes (volume, mute, on / off) are stored in the play state file
# (state.json "audio.map_sounds": {entry id: {volume, muted, on}}), never in the library map.

## The live map document the mixer plays the sounds of (Play.active_map(); {} without a map).
func _live_map() -> Dictionary:
	var p := get_parent()
	if p != null and p.has_method("active_map"):
		var m: Variant = p.call("active_map")
		if m is Dictionary:
			return m
	return {}


func map_sound_count() -> int:
	return _map_sounds.size()


func map_sound(i: int) -> AudioMapSound:
	return _map_sounds[i] if i >= 0 and i < _map_sounds.size() else null


func map_sounds() -> Array[AudioMapSound]:
	return _map_sounds.duplicate()


## Index of the map sound with this entry id (-1 if none).
func find_map_sound(entry_id: String) -> int:
	for i in _map_sounds.size():
		if _map_sounds[i].entry_id() == entry_id:
			return i
	return -1


## Live mixer volume of a map sound (the map document is not changed).
func set_map_sound_volume(i: int, v: float) -> void:
	var ms := map_sound(i)
	if ms == null:
		return
	ms.set_volume(v)
	state_dirty.emit()


func set_map_sound_muted(i: int, on: bool) -> void:
	var ms := map_sound(i)
	if ms == null:
		return
	ms.set_muted(on)
	state_dirty.emit()
	changed.emit()


## Start (fade in) / stop (fade out) one map sound for this scene.
func set_map_sound_on(i: int, on: bool) -> void:
	var ms := map_sound(i)
	if ms == null:
		return
	ms.live["on"] = on
	if on and not ms.is_active():
		ms.start_map()
	elif not on and ms.is_active():
		ms.stop_map()
	state_dirty.emit()
	changed.emit()


## Live state for the play state file: {entry id: {volume?, muted?, on?}} (only entries the GM touched).
func export_map_sounds() -> Dictionary:
	var out := {}
	for ms in _map_sounds:
		if not ms.live.is_empty():
			out[ms.entry_id()] = ms.live.duplicate()
	return out


## Re-read the background sounds of the live map without a scene switch (e.g. after the live map document
## changed, or a later per-level switch): entries that stay keep playing, the GM's live state is kept,
## removed ones fade out, new ones fade in.
## levels-fix: after a level switch the sounds of the entered level get THAT level's live state (cached per level),
## the left level's state is kept for its return (a level switch never resets the GM's volume / mute / off).
func reload_map_sounds() -> void:
	var lvl := _live_level()
	if lvl == _map_level:
		_load_map_sounds(export_map_sounds())
		return
	_store_map_level()
	_map_level = lvl
	_load_map_sounds((_map_live_levels.get(lvl, {}) as Dictionary).duplicate(true) if _map_live_levels.get(lvl) is Dictionary else {})


## levels-fix: live state of every level of the live map for the play state file: {level id: {entry id: live}}.
func export_map_sounds_levels() -> Dictionary:
	_store_map_level()
	return _map_live_levels.duplicate(true)


## levels-fix: the level the bound map sounds belong to (the live map's shown level; "" without a map).
func map_sound_level() -> String:
	return _map_level


func _live_level() -> String:
	return MapLevels.active_id(_live_map())


## levels-fix: remember the live state of the bound level (entries the GM did not touch are not stored).
func _store_map_level() -> void:
	if _map_level.is_empty() and _map_sounds.is_empty():
		return
	var cur := export_map_sounds()
	if cur.is_empty():
		_map_live_levels.erase(_map_level)
	else:
		_map_live_levels[_map_level] = cur


## levels-fix: scene start — per-level cache from state.json; returns the saved live state of the shown level
## (older state files only have "map_sounds" = the level shown when they were written).
func _bind_map_levels(saved: Dictionary) -> Dictionary:
	_map_live_levels = {}
	if saved.get("map_sounds_levels") is Dictionary:
		for lid: Variant in saved["map_sounds_levels"]:
			if saved["map_sounds_levels"][lid] is Dictionary:
				_map_live_levels[str(lid)] = (saved["map_sounds_levels"][lid] as Dictionary).duplicate(true)
	_map_level = _live_level()
	if _map_live_levels.has(_map_level):
		return (_map_live_levels[_map_level] as Dictionary).duplicate(true)
	return (saved["map_sounds"] as Dictionary).duplicate(true) if saved.get("map_sounds") is Dictionary else {}


## (Re)bind the background sounds of the live map. `saved` = state.json audio.map_sounds of the scene.
func _load_map_sounds(saved: Dictionary) -> void:
	var map := _live_map()
	var entries: Array = map.get("map_sounds", []) if map.get("map_sounds") is Array else []
	var pool: Array[AudioMapSound] = _map_sounds.duplicate()
	var out: Array[AudioMapSound] = []
	for e: Variant in entries:
		if not (e is Dictionary) or str((e as Dictionary).get("asset_id", "")).is_empty():
			continue
		var d: Dictionary = e
		var node: AudioMapSound = null
		for ms in pool:
			if ms.entry_id() == str(d.get("id", "")) and ms.asset_id() == str(d.get("asset_id", "")):
				node = ms
				break
		if node == null:
			for ms in pool:
				if ms.asset_id() == str(d.get("asset_id", "")):
					node = ms
					break
		var live: Dictionary = {}
		if saved.get(str(d.get("id", ""))) is Dictionary:
			live = (saved[str(d.get("id", ""))] as Dictionary).duplicate()
		# the GM's live on / off (mixer, "Fade all") overrides the map's default
		var want := bool(live.get("on", bool(d.get("enabled", true))))
		if node == null:
			node = AudioMapSound.new(d)
			node.name = "MapSound_" + str(d.get("id", ""))
			node.changed.connect(func() -> void: changed.emit())
			add_child(node)
		else:
			pool.erase(node)
			node.doc = d
		node.live = live
		node._apply()
		if want and not node.is_active():
			node.start_map()
		elif not want and node.is_active():
			node.stop_map()
		out.append(node)
	for ms in pool:
		_free_map_sound(ms, -1.0)
	_map_sounds = out
	map_sounds_changed.emit()


func _unload_map_sounds(fade: float) -> void:
	for ms in _map_sounds:
		_free_map_sound(ms, fade)
	_map_sounds.clear()
	map_sounds_changed.emit()


## Fade a map sound out (its own fade-out time unless `fade` >= 0) and free it afterwards.
func _free_map_sound(ms: AudioMapSound, fade: float) -> void:
	var f := ms.fade_out() if fade < 0.0 else fade
	if ms.is_active():
		ms.stop(f)
	if f <= 0.01 or not is_inside_tree():
		ms.queue_free()
		return
	get_tree().create_timer(f + 0.1).timeout.connect(func() -> void:
		if is_instance_valid(ms):
			ms.queue_free())
