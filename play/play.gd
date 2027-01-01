extends Node
## Autoload `Play`: the live session — active scene, the persistent live MapView, runtime state
## (tokens, doors, fog, initiative …) with autosave, the player display window (TV table),
## handouts, pings, soundboard. The "play" view (play/play_view.gd) is the GM control surface.
## UI language switch (App.language_changed): the session keeps running — the live MapView is parked
## in the hidden holder before the main scene is rebuilt, the rebuilt play view re-claims it, and the
## player window (a child of this autoload) stays open and only redraws its texts.
##
## Per scene (Campaigns.scene_dir(scene)):  state.json (runtime state)  +  fog.png (explored mask).
## wave 12 (KEY scene, N1 / N2 / N4): a scene whose map is a map FILE shows the map file + the scene's overlay
## (map_overlay.json, MapOverlay; scene_map_doc) — composed right after loading, so `_lib_doc` (the base of D2's "Back to
## the map's version" and of the live-reload merge) is the scene's PREPARED version; the runtime layer (state.json:
## tokens, doors, map_over, grid_over, scene items) lies on top. An overlay save of the scene editor reloads a running
## scene live (on_scene_overlay_saved); a first start seeds fog.png from the scene's prep fog (else the map file's
## initial fog). "Keep in this scene" (PlaySceneKeep) moves runtime changes into the overlay.
## Global settings: play_screen, play_window_mode, play_tv (rotation, overlays), play_displays
## (calibration profiles, see PlayCalibration), play_vol_* (PlayAudio).

## Emitted when the active scene / running state / player window state changed.
signal state_changed
signal handout_shown(handout: Dictionary)
signal handout_cleared
## The live map was (re)loaded: scene started, switched, reset or stopped.
signal scene_changed
## The player display's status changed: open / closed, mode, rotation, size, resolution, blackout / freeze / pause,
## overlays. Also told when the players' view moved together with one of these, but not for a move alone: tv_view_changed.
signal tv_changed
## Only the players' part of the map moved (their camera): everything tv_changed tells is as it was. Told INSTEAD of
## tv_changed for every step of "Follow GM view" and for a view sent in the same mode, so the bars, menus and panels
## that show the status do not rebuild many times a second. Who draws or sends the players' rect (tv_view_rect) listens
## to both signals.
signal tv_view_changed
signal initiative_changed
signal selection_changed(token_id: String)
## wave 12 (multiselect): the SET of selected tokens changed (selected_tokens; ⇧click, box, group actions).
signal selection_set_changed
signal tokens_changed
signal pinged(map_pos: Vector2)
signal lightning_flashed
## A map item's runtime state changed through the action menu / MapView.run_action (token, object,
## light, sound, wall, region). Persisted in state.json ("map" = MapView.get_runtime_state()).
signal item_state_changed(kind: String, id: String)
## remote (wave 7): the fog mask was edited through remote_fog_circle() (other fog edits: state_changed /
## item_state_changed / the MapView's vision_changed).
signal fog_edited
## playgap (wave 8): the map editor saved the running scene's map and Play reloaded it in place (reload_map_live).
signal map_reloaded
## playgap (wave 8): a save link was rolled for targeted tokens (PlaySaves.roll result) — the play view shows the card.
signal saves_rolled(result: Dictionary)
## remotegap-fix (wave 8): the TV calibration screen was switched on / off (it covers everything on the TV — the remote
## stops sending TV content to the phones meanwhile).
signal calibration_screen_changed(on: bool)
## fitplay (wave 11): what the map preview of the remote shows changed in play — an alignment ("Align map …") was
## committed / undone, a map picture's scene override or the scene's grid switches changed (Remote bumps map_rev).
signal map_picture_changed

const STATE_VERSION := 1
## [English label, key] — labels are translated where they are displayed (PlayPanel.localized()).
const TV_MODES: Array = [["Physical 1:1 (locked)", "physical"], ["Fit map", "fit"], ["Follow GM view", "follow"], ["Free##view", "free"]]
const WINDOW_MODES: Array = [["Fullscreen (exclusive, recommended for the TV)", "exclusive"], ["Fullscreen (borderless)", "fullscreen"], ["Window (preview)", "window"]]
## key -> [English label (translated at display), darkness, ambient, global_light]
const ENV_PRESETS := {
	"day": ["Day", 0.0, "#ffffff", true],
	"dusk": ["Dusk", 0.35, "#ff8a52", true],
	"night": ["Night", 0.7, "#9db4ff", true],
	"dark": ["Darkness (light sources only)", 1.0, "#ffffff", false],
}

## The persistent live map view (created on first use; the play view re-parents it into its layout).
var view: MapView
var initiative := PlayInitiative.new()
var audio: PlayAudio
var window: PlayWindow
var presentation := PlayPresentation.new()
## playint (wave 7): automatic session log entries (PlayJournal) + calendar time of day / weather (PlaySky).
var journal: PlayJournal
var sky: PlaySky
## playgap (wave 8): the player display's own level while the GM looks at another level (PlayLevels / PlayTvLevel).
var tv_level: PlayTvLevel
## layersplay (wave 9): pictures placed during play (scene items), scene-only layer switches, attachments + undo.
var items: PlayItems
var pins := PlayPins.new()                 # sounds and link markers dropped on the running map
## scene editor (package P7): the scene's triggers at runtime (SceneFlowRunner host), first-start setup, combat music
var flow: PlayFlow
var recess: PlayBreak            # a break with a clock
var pause: PlayPause             # the picture and the sound of the pause screen
var history: PlayHistory         # undo for everything that happens on the map
var weather: PlayWeather         # map weather: one clock for every view

## Player display state. mode/center/zoom are saved per scene, the rest globally.
var tv := {
	"mode": "physical", "center": [0.0, 0.0], "zoom": 0.5,
	"rotation": 0, "smooth": true, "ping_pan": false,
	"show_initiative": false, "show_banner": false,
	"blackout": false, "blackout_text": "", "freeze": false, "ready": false,
}
## The players' pairing codes are shown on the player display (set_qr_screen; never saved, off when the display closes).
var tv_qr := false
var _tv_quiet := 0             # > 0: apply_tv() pushes the camera without telling (the caller tells once at its end)
var _resize_queued := false
var fx: Dictionary = PlayFx.default_state()
## Line of sight on: walls block the party's vision. Off: the party sees through walls.
var los := true
## The PRIMARY selected token (the last one clicked) — every single-token reader keeps using it.
var selected_token := ""
## wave 12 (multiselect, N8): every selected token (selected_token is always one of them while it is not empty). The
## selection may mix tokens and scene pictures (items.selected); see select_tokens / selection_entries.
var selected_tokens := PackedStringArray()
var check_walls := false         # refuse token moves through walls

var _scene: Dictionary = {}
var _running := false
var _map: Dictionary = {}        # live map document ({} = scene without map)
var _holder: Control
var _shared: Node2D              # world-space layer visible to everyone (pings)
var _save_timer: Timer
var _fog_timer: Timer
var _handout_timer: Timer
var _watch_timer: Timer
## Autosave of state.json: SAVE_DELAY s after the last change, SAVE_MAX s after the first one at the latest; after a failed
## write SAVE_RETRY s later.
const SAVE_DELAY := 1.5
const SAVE_MAX := 5.0
const SAVE_RETRY := 10.0
## state.json.lastgood (the state to go back to when state.json is damaged) is written at most this often.
const GOOD_EVERY_MS := 20000
var _dirty := false
var _dirty_since := 0        # ms ticks of the first change that is not saved yet
var _good_ms := -GOOD_EVERY_MS   # ms ticks when state.json.lastgood was written last
var _fog_dirty := false
var _dirty_chars: Dictionary = {}
var _handout: Dictionary = {}    # {handout, seconds} currently shown ({} = none)
var _handout_queue: Array[Dictionary] = []
var _given: Dictionary = {}              # character id -> {handout, after}: handouts for one player only
var _handout_token := 0
var _los_backup: Dictionary = {} # level id -> {wall id -> original sight level} (LOS off; every level)
var _gm_view: Dictionary = {}    # pending GM camera restore {center, zoom}
var _win_screen := 0
var _win_mode := "window"
var _view_visible := false
var _calibrating := false
var _map_id := ""                # map id the live map was loaded from ("" = none)
var _saved_st: Dictionary = {}   # state.json as read at the last scene load (carried over while the map is missing)
var _map_token_ids: Dictionary = {}   # ids of tokens the library map had (merge of tokens added later in the editor)
var _loading := false
var _restored := false           # the last load used state.json.lastgood because state.json was damaged
var _fog_generation := 0         # includes resets of the same scene
var _fog_saving := 0             # async fog saves in flight
# playgap (wave 8): live reload of the running map when the editor saves it
## The play view sets this: true while a drag / stroke / measuring runs — a live reload waits until it ends.
var interaction_busy: Callable = Callable()
## The play view sets this next to interaction_busy: true while something moves on the live map that tells nobody (a drag
## or a stroke with a held button, a figure that walks) — the player display renders every frame meanwhile (_wire_window).
var picture_moves: Callable = Callable()
## The play view sets these too: the ids of the figures that walk right now, and "stop where you are" (PlayHistory).
var walkers := Callable()
var stop_walkers := Callable()
## playgap-fix: Callable -> PackedStringArray, the tokens the next save link in Play rolls for (PlaySaves.target_tokens;
## the play view sets the bound method PlayTools.save_targets). A member of the autoload, never a static var (see
## play_saves.gd: a lambda in a static var aborted the process at exit).
var save_target_source: Callable = Callable()
## interact (wave 10): Callable(kind, id) -> bool — start "Align map …" in the play view (wave 11 fitplay: the 3-step
## tool, PlayFit; the view sets its bound method start_align; menus of the outliner / popover call Play.start_align()).
var align_starter: Callable = Callable()
var _follow_hold: Dictionary = {}   # playgap-fix: TV "follow" camera held during a GM peek {center, zoom}
var _lib_doc: Dictionary = {}    # the library map as last loaded (base of the three-way merge of a live reload)
## What a live reload compares the library with (Library.item_changed without a content change reloads nothing).
## Performance package 5: a private copy compared with "==" instead of the JSON text, see PlayReloadBase. NOT made from
## _lib_doc: readers of _lib_doc fill missing defaults into it in place (MapLevels.data_of).
var _lib_base: PlayReloadBase = PlayReloadBase.new()
var _reload_timer: Timer
const RELOAD_DEBOUNCE := 0.6
## Live reloads done since the app started (tests / status).
var live_reloads := 0
## fitlibrary-fix (wave 11): a running PICTURE scene held on an older alignment of its picture (LibAlignUpdate.hold_of:
## the picture's wrap-relevant metadata) — the scene keeps showing the picture where its explored fog / tokens are until
## the GM updates it ({} = follows the picture live). Saved as state.json "picture_hold" (a missing key = follows).
var picture_hold: Dictionary = {}
## fitplay (wave 11, M7): holds that keep the player display frozen WITHOUT touching the GM's own Freeze (tv.freeze) —
## key -> true (e.g. "fit" while "Align map …" runs). The window is frozen while tv.freeze OR any hold is on, so ending a
## hold restores exactly the GM's own state (a GM freeze that was on stays on with its picture).
var _tv_holds: Dictionary = {}
var _hold_base: Dictionary = {}   # the hold of what is shown now (a record change moving the picture holds on it)
## wave 12 (KEY scene): the folder of the overlay the running map is composed with ("" = the map file as it is).
var overlay_dir := ""
## wave 12 (KEY scene, N2): changes of the scene the map file could no longer take at the last load (listed once by a
## toast, then dropped from the overlay) — tests / status.
var last_orphans: Array = []


func _ready() -> void:
	audio = PlayAudio.new()
	audio.name = "Audio"
	add_child(audio)
	audio.state_dirty.connect(mark_dirty)   # audio: live mixer state -> state.json
	# playint (wave 7): session log + calendar; connected before the SessionLog autoload's own handlers
	journal = PlayJournal.new()
	journal.name = "Journal"
	add_child(journal)
	sky = PlaySky.new()
	sky.name = "Sky"
	add_child(sky)
	tv_level = PlayTvLevel.new()   # playgap (wave 8)
	tv_level.name = "TvLevel"
	add_child(tv_level)
	items = PlayItems.new()        # layersplay (wave 9)
	items.name = "Items"
	add_child(items)
	flow = PlayFlow.new()          # scene editor P7: triggers of the running scene
	flow.name = "Flow"
	add_child(flow)
	weather = PlayWeather.new()
	add_child(weather)
	history = PlayHistory.new()
	history.name = "History"
	add_child(history)
	pause = PlayPause.new()
	pause.name = "Pause"
	add_child(pause)
	recess = PlayBreak.new()
	recess.name = "Break"
	add_child(recess)
	recess.changed.connect(func() -> void:
		if window != null:
			window.set_break(recess.ends_at, recess.length, recess.until()))
	scene_changed.connect(presentation.scene_changed)
	scene_changed.connect(journal.on_scene_changed)
	WikiDiscover.watch.call_deferred()       # wiki stage 4: questions of the automatic discovery (also before Play is opened)
	scene_changed.connect(sky.bind)
	scene_changed.connect(func() -> void:
		if _running:
			Atlas.scene_started(_scene))    # the party marker follows the scenes
	CampaignCalendar.bus().time_advanced.connect(CampaignRules.on_time)
	scene_changed.connect(PlayLevels.on_scene_changed)   # levels-fix: a peek never outlives its scene
	handout_shown.connect(journal.on_handout)
	get_tree().root.focus_entered.connect(_on_main_focus)
	get_tree().root.focus_exited.connect(_on_main_focus)
	_holder = Control.new()
	_holder.name = "ViewHolder"
	_holder.visible = false
	_holder.size = Vector2(1280, 720)
	add_child(_holder)
	_save_timer = _timer(SAVE_DELAY, _autosave)
	_fog_timer = _timer(4.0, _autosave_fog)
	_handout_timer = _timer(1.0, _on_handout_timeout)
	_watch_timer = _timer(2.0, _watch_window)
	_watch_timer.one_shot = false
	_reload_timer = _timer(RELOAD_DEBOUNCE, _try_live_reload)   # playgap: editor saves come in bursts (autosave)
	var saved: Variant = App.get_setting("play_tv", {})
	if saved is Dictionary:
		for key in ["rotation", "smooth", "ping_pan", "show_initiative", "show_banner"]:
			if (saved as Dictionary).has(key):
				tv[key] = saved[key]
		tv["rotation"] = posmod(Store.i(tv["rotation"]), 360) / 90 * 90
	check_walls = bool(App.get_setting("play_check_walls", false))
	initiative.changed.connect(_on_initiative_changed)
	Campaigns.changed.connect(_on_campaigns_changed)
	App.workspace_leaving.connect(_on_workspace_leaving)
	App.workspace_changed.connect(_on_workspace_changed)
	App.language_changed.connect(_on_language_changed)
	Library.loaded.connect(_on_library_changed_map)
	Library.changed.connect(_on_library_changed_map)
	Library.item_changed.connect(_on_library_item_changed)
	TokenArt.hub().source_changed.connect(_on_token_art_source)   # token art (A3): placed tokens follow their source
	get_tree().node_added.connect(_on_node_added)   # scene (wave 12): map editors' overlay saves → live reload


## wave 12 (KEY scene): every map editor's scene-mode save reaches Play (MapEditorView.scene_saved).
func _on_node_added(n: Node) -> void:
	if n is MapEditorView and not n.is_connected("scene_saved", on_scene_overlay_saved):
		n.connect("scene_saved", on_scene_overlay_saved)


## wave 12 (KEY scene): the scene editor saved a scene's overlay — the running scene reloads its map live (debounced,
## the same three-way merge as an editor save of the map file: runtime state wins unless the scene's version changed).
func on_scene_overlay_saved(scene_id: String) -> void:
	if has_map() and str(_scene.get("id", "")) == scene_id and _reload_timer != null and _reload_timer.is_inside_tree():
		_reload_timer.start(RELOAD_DEBOUNCE)


func _timer(seconds: float, fn: Callable) -> Timer:
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = seconds
	t.timeout.connect(fn)
	add_child(t)
	return t


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_now()


func _exit_tree() -> void:
	save_now()
	App.set_continuous("play_video", false)

# ================================================================ public: session

func is_running() -> bool:
	return _running


## The scene doc currently being played ({} if none).
func active_scene() -> Dictionary:
	return _scene if _running else {}


## The live map document ({} if the scene has no map / nothing runs). Do not save it to the library.
func active_map() -> Dictionary:
	return _map


func has_map() -> bool:
	return _running and not _map.is_empty()


func active_campaign() -> Dictionary:
	return Campaigns.get_campaign(str(_scene.get("campaign_id", ""))) if _running else {}


## The persistent live MapView (created lazily, parked in a hidden holder until a view claims it).
func get_view() -> MapView:
	_ensure_view()
	return view


## Load a scene for live play (its map, saved fog + runtime state) and navigate to the play view.
func start_scene(scene: Dictionary) -> void:
	if scene.is_empty() or not scene.has("id"):
		return
	if _running and str(_scene.get("id", "")) == str(scene["id"]):
		App.navigate("play", {"scene_id": scene["id"]})
		return
	if _running:
		_close_scene()
	_scene = scene
	_running = true
	_loading = true   # _mark_status() saves the scene → Campaigns.changed must not react yet
	_mark_status()
	_load_scene(true)
	state_changed.emit()
	scene_changed.emit()
	App.navigate("play", {"scene_id": scene["id"]})


## keep_picture: the players keep the picture of another scene they are looking at.
func stop(keep_picture := false) -> void:
	if not _running:
		return
	presentation.outlives = keep_picture and presentation.picture.get("id", "") != str(_scene.get("id", ""))
	_close_scene()
	_running = false
	Library.prepare_maps(PackedStringArray())
	_save_timer.stop()     # a state that could not be written is kept and tried again by Store
	_dirty = false
	_fog_dirty = false
	_scene = {}
	_map = {}
	_map_id = ""
	_saved_st = {}
	audio.unload_scene()   # audio
	flow.unload()          # scene editor P7
	weather.unload()
	_ensure_view()
	items.unload()   # layersplay
	view.audio_active = false
	view.set_map(_blank_map())
	Library.drop_unused_textures_soon()     # package 3: the scene's pictures are not kept in memory
	if window != null:
		window.attach(view, false)
		window.set_backdrop_title("")
		window.set_banner("")
	_refresh_video()
	_push_overlays()
	state_changed.emit()
	scene_changed.emit()
	presentation.outlives = false


## playgap (wave 8): the explicit end of the running SESSION from Play ("End session …"). Play stops (the scene
## state is saved; the log pauses softly), then the session log writes "Session ended" (SessionLog.end, journal
## lifecycle) and — mark_completed — the session is marked completed (CampaignOps.finish_session). "End scene"
## (stop()) only pauses the log, so the same game night continues quietly. Returns false when nothing could be ended.
func end_session(mark_completed: bool = true) -> bool:
	if not _running:
		return false
	var cid := str(_scene.get("campaign_id", ""))
	var sid := str(_scene.get("session_id", ""))
	stop()
	var ended := false
	var log := get_node_or_null("/root/SessionLog")
	if log != null and log.has_method("end"):
		ended = bool(log.call("end", cid, sid))
	var session: Dictionary = Campaigns.get_session(cid, sid)
	if mark_completed and not session.is_empty() and str(session.get("status", "")) != "done":
		CampaignOps.finish_session(session)
		ended = true
	return ended


## Throw away the runtime state + explored fog of the active scene and reload it from its map.
func reset_scene() -> void:
	if not _running:
		return
	_save_timer.stop()
	_fog_timer.stop()
	_dirty = false
	_fog_dirty = false
	flow.begin_load()   # scene editor P7: clearing the initiative below is no "combat ends" of the scene's flow
	var dir: String = Campaigns.scene_dir(_scene)
	for f: String in ["state.json", "state.json" + Store.LAST_GOOD]:
		Store.forget_pending(dir.path_join(f))
		if FileAccess.file_exists(dir.path_join(f)):
			DirAccess.remove_absolute(dir.path_join(f))
	PlayLevels.remove_fog_files(fog_path())   # levels-fix: fog.png + the explored fog of every other level
	initiative.clear()
	clear_all_handouts()
	_load_scene(false)
	state_changed.emit()
	scene_changed.emit()
	App.toast(tr("Scene reset."), "success")


## Scenes of the running session in play order.
func session_scenes() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _running:
		out = Campaigns.list_scenes(str(_scene["campaign_id"]), str(_scene["session_id"]))
	return out


## Scene before (-1) / after (+1) the active one in its session ({} at the ends).
func neighbour_scene(delta: int) -> Dictionary:
	var list := session_scenes()
	for i in list.size():
		if list[i]["id"] == _scene.get("id", ""):
			var j := i + delta
			return list[j] if j >= 0 and j < list.size() else {}
	return {}


## Switch to another scene of the session (the previous one becomes "done").
func switch_scene(scene: Dictionary) -> void:
	if scene.is_empty():
		return
	var prev := _scene
	var was_running := _running
	start_scene(scene)
	if was_running and not prev.is_empty() and prev.get("id", "") != scene.get("id", "") and str(prev.get("status", "")) == "active":
		prev["status"] = "done"
		Campaigns.save_scene(prev)

# ================================================================ scene loading / persistence

func _ensure_view() -> void:
	if view != null and is_instance_valid(view):
		return
	view = MapView.new()
	view.name = "LiveMap"
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.set_gizmo_visible("lights", true)
	view.token_fx = true        # hits, healing and conditions as a movement (Settings → Play)
	view.dim_gm_layers = true   # interact (wave 10, D12): hidden layers / GM-only sub-layers semi-transparent for the GM
	GfxSettings.adopt(view, GfxSettings.ROLE_PLAY)   # Settings → Graphics & performance (gfx/README.md)
	_holder.add_child(view)
	view.token_moved.connect(_on_token_moved)
	view.door_changed.connect(func(_id: String, _st: int) -> void: mark_dirty())
	view.object_state_changed.connect(_on_object_state_changed)
	view.vision_changed.connect(mark_fog_dirty)
	view.view_changed.connect(_on_gm_view_changed)
	# levels (wave 7): level switches + tokens taking stairs (PlayLevels: follow the party, TV peek freeze)
	view.level_changed.connect(PlayLevels.on_level_changed)
	view.level_changed.connect(history.on_level_changed)
	view.token_level_changed.connect(PlayLevels.on_token_level_changed)
	view.token_level_changed.connect(flow.on_token_level_changed)   # P8: a figure taking stairs enters the areas under it
	# playint (wave 7): doors / levels → session log; level → time of day + TV weather of that level
	journal.bind_view(view)
	view.level_changed.connect(sky.on_level_changed)
	_shared = Node2D.new()
	_shared.name = "PlayShared"
	_shared.visibility_layer = MapView.LAYER_ALL
	# layersplay (wave 9): pings live on the fixed layer "Pointers" (above the fog, below the GM gizmos)
	var pointer := view.frame_node("pointer")
	(pointer if pointer != null else view.overlay.get_parent()).add_child(_shared)
	_shared.child_entered_tree.connect(_watch_shared)
	items.bind_view(view)
	weather.bind_view(view)


## Hand the live MapView to a container of the play view (or back to the hidden holder with null).
func claim_view(parent: Control) -> MapView:
	_ensure_view()
	var target: Node = parent if parent != null else _holder
	if view.get_parent() != target:
		if view.get_parent() != null:
			view.get_parent().remove_child(view)
		target.add_child(view)
		view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return view


## Hidden container of the live MapView while no view shows it (and of the TV level's own MapView, playgap).
func view_holder() -> Control:
	return _holder


## The play view tells Play whether the GM map is on screen (drives continuous redraw of videos).
func set_view_visible(on: bool) -> void:
	_view_visible = on
	_refresh_video()


func state_path() -> String:
	return Campaigns.scene_dir(_scene).path_join("state.json") if _running else ""


func fog_path() -> String:
	return Campaigns.scene_dir(_scene).path_join("fog.png") if _running else ""


static func _blank_map() -> Dictionary:
	var doc := Model.map("", 1920, 1080)
	doc["fog"]["enabled"] = false
	doc["grid"]["visible"] = false
	return doc


## playgap (wave 8, mapgap request): grid status of a scene whose map is a picture / video wrapped on the fly
## (MapProps.grid_status: {state file|detected|check|estimated|unknown, px, note, …}); {} for real maps / no map.
func map_grid_status() -> Dictionary:
	if not has_map():
		return {}
	var it: Dictionary = Library.get_item(_map_id)
	if not (str(it.get("kind", "")) in ["image", "video"]):
		return {}
	return MapProps.grid_status(_shown_picture_item())   # fitlibrary-fix: a held scene shows its held grid


## Live map document for a library item: a map doc (deep copy), or an image / video item wrapped
## into a map on the fly ({} if the item does not exist).
static func map_doc_for(item_id: String) -> Dictionary:
	if item_id.is_empty():
		return {}
	var item: Dictionary = Library.get_item(item_id)
	if item.is_empty():
		return {}
	var kind := str(item.get("kind", ""))
	if kind == "map":
		var doc: Dictionary = Library.load_doc(item_id)
		return doc.duplicate(true) if not doc.is_empty() else {}
	if kind == "image" or kind == "video":
		return picture_doc(item)
	return {}


## fitlibrary-fix: the map doc a SCENE shows — map_doc_for, but a picture scene held on an older alignment
## (`hold`, state.json "picture_hold") is wrapped with its held grid metadata.
static func scene_doc_for(item_id: String, hold: Dictionary) -> Dictionary:
	if hold.is_empty():
		return map_doc_for(item_id)
	var item: Dictionary = Library.get_item(item_id)
	if not str(item.get("kind", "")) in ["image", "video"]:
		return map_doc_for(item_id)
	return picture_doc(LibAlignUpdate.held_item(item, hold))


## wave 12 (KEY scene, N1 / N2): the map document SCENE `scene` shows for `item_id`: a map FILE with the scene's
## overlay made for that file (SceneMapOps.compose: normalized + applied; out gets {dir, orphans, base, overlay}), else
## scene_doc_for (pictures, maps without an overlay — every scene before wave 12 loads exactly as before).
## `raw` (performance package 5) = the map file's document when the caller read it a moment ago in the same call
## (SceneMigration's check at a scene load): used instead of a second read of the same file, never kept.
static func scene_map_doc(scene: Dictionary, item_id: String, hold: Dictionary, out: Dictionary = {}, raw: Dictionary = {}) -> Dictionary:
	var c := SceneMapOps.compose(scene, item_id, raw) if not scene.is_empty() else {}
	if c.is_empty():
		if not raw.is_empty() and str(Library.get_item(item_id).get("kind", "")) == "map":
			return raw   # a map file without an overlay: what map_doc_for() would read and copy again
		return scene_doc_for(item_id, hold)
	out.merge(c, true)
	return c["doc"]


## The running scene's composition (load / live reload): the overlay folder is remembered for the signature; changes
## the map file can no longer take are listed ONCE (toast) and dropped from the overlay (N2).
func _compose_running(map_id: String, raw: Dictionary = {}) -> Dictionary:
	var comp := {}
	var doc := scene_map_doc(_scene, map_id, picture_hold, comp, raw)
	overlay_dir = str(comp.get("dir", ""))
	last_orphans = (comp.get("orphans", []) as Array).duplicate()
	if not last_orphans.is_empty():
		SceneMapOps.drop_orphans(comp)   # before anything changes the composed document
		App.toast(SceneMapOps.orphan_text(last_orphans, true), "warning")
	return doc


## wave 12 (KEY scene): the running scene switches to another map FILE showing the same map space (N5: the map file
## made for its picture; N1: its fork) — the saved play state follows (state.json map_id, a picture hold is dropped),
## so tokens, explored fog, scene items and initiative stay.
func adopt_map_file(new_id: String) -> void:
	if not _running or new_id.is_empty() or new_id == _map_id:
		return
	var old := _map_id
	save_now()
	var sp := state_path()
	var st: Variant = Store.read_json(sp, {})
	if st is Dictionary and str((st as Dictionary).get("map_id", "")) == old:
		(st as Dictionary)["map_id"] = new_id
		(st as Dictionary).erase("picture_hold")
		_good_ms = -GOOD_EVERY_MS   # the last good copy follows to the new map file too
		_write_state(st)
	_loading = true   # our own scene save must not reload as a first start (_on_campaigns_changed)
	_scene["map_id"] = new_id
	Campaigns.save_scene(_scene)
	_loading = false
	_load_scene(true)
	state_changed.emit()
	scene_changed.emit()


## wave 12 (KEY scene, N4): after "Keep in this scene" (or its undo / redo) changed the overlay — the running map is
## composed again in place (the runtime state stays, like a live reload; no "Map updated" toast) and saved.
func reload_kept() -> void:
	if not has_map():
		return
	_reload_toast_ms = Time.get_ticks_msec()
	reload_map_live(true)
	save_now()


## wave 12 (KEY scene): a first start (new scene, reset, duplicate) begins with the scene's PREPARED fog — the scene
## editor's initial fog (prep_fog[.<level>].png of the overlay), else the map file's own initial fog
## (<doc>.fog[.<level>].png of the map editor; Play never read it before). Copied to fog[.<level>].png. Returns true
## when a fog was seeded.
func _seed_prep_fog() -> bool:
	if not _running or _map_id.is_empty() or str(Library.get_item(_map_id).get("kind", "")) != "map":
		return false
	var src := ""
	if not overlay_dir.is_empty() and not MapLevels.level_files(overlay_dir.path_join(MapOverlay.PREP_FOG)).is_empty() \
			and not str(MapOverlay.load_file(overlay_dir).get("prep_fog", "")).is_empty():
		src = overlay_dir.path_join(MapOverlay.PREP_FOG)
	else:
		var dp := Library.doc_path(_map_id)
		if not dp.is_empty():
			src = dp.get_basename() + ".fog.png"
	var files := MapLevels.level_files(src)
	if files.is_empty():
		return false
	var dst := fog_path()
	var stem := src.get_file().get_basename()
	for f in files:
		Store.copy_file(f, dst.get_basename() + f.get_file().trim_prefix(stem))
	return true


## fitplay-fix: public form of _shown_picture_item() (the TV level view wraps its MapView from the same item).
func shown_picture_item() -> Dictionary:
	return _shown_picture_item() if has_map() else {}


## The library item a scene's picture is wrapped from right now (a held scene: with its hold) — {} for real maps.
func _shown_picture_item() -> Dictionary:
	var it: Dictionary = Library.get_item(_map_id)
	if not str(it.get("kind", "")) in ["image", "video"]:
		return {}
	return LibAlignUpdate.held_item(it, picture_hold) if not picture_hold.is_empty() else it


## wave 11 (fitlibrary): the map document a library picture / video item is wrapped into (what map_doc_for returns
## for it) — for ANY item dictionary, so the library can compare the wrap before and after an alignment change and
## move a picture scene's tokens / fog along (LibAlignUpdate). {} for other kinds.
static func picture_doc(item: Dictionary) -> Dictionary:
	var item_id := str(item.get("id", ""))
	var kind := str(item.get("kind", ""))
	if item_id.is_empty() or not (kind == "image" or kind == "video"):
		return {}
	var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
	var w := maxi(256, Store.i(meta.get("w", 1920), 1920))
	var h := maxi(256, Store.i(meta.get("h", 1080), 1080))
	var doc2 := Model.map(str(item.get("name", I18n.t("Map"))), w, h)
	var gp := MapProps.item_ppc(item)   # mapprops: meta.grid_px, else width / cols (TV scale chain)
	var img0 := Model.map_image(item_id)
	img0["id"] = "picture-" + item_id
	if MapFit.wrap_doc(doc2, item, img0):
		# wave 11 (fitcore): the picture's alignment record (grid type, per-axis cells, offset) — read LIVE at every load
		(doc2["images"] as Array).append(img0)
		MapPrep.add_to(doc2, item, img0)   # the walls and doors prepared on the picture (a held item: those of its hold)
		return doc2
	if gp >= 8.0:
		doc2["grid"]["px"] = gp
	else:
		# mapprops-fix: an importer guess (meta.grid_guess) is only a start value: scale with it, but never
		# draw a possibly wrong grid over the picture
		var est := MapProps.item_ppc_estimate(item)
		if est >= 8.0:
			doc2["grid"]["px"] = est
		doc2["grid"]["visible"] = false
	var img := Model.map_image(item_id)
	# playgap-fix: a stable id (derived from the item) — Model.map_image() draws a new random id every call, so the
	# wrapper of an unchanged picture never had the same signature and any Library.item_changed (a tag …) reloaded it
	img["id"] = "picture-" + item_id
	(doc2["images"] as Array).append(img)
	MapPrep.add_to(doc2, item, img)
	return doc2


func _load_scene(use_saved: bool) -> void:
	_fog_generation += 1
	_ensure_view()
	_loading = true
	_los_backup.clear()
	los = true
	selected_token = ""
	selected_tokens = PackedStringArray()   # multiselect
	fx = PlayFx.default_state()
	tv["mode"] = "physical"
	_gm_view = {}
	_follow_hold = {}
	items.unload()   # layersplay: nothing of the previous scene stays on the live map
	pins.clear()
	flow.begin_load()   # scene editor P7: no trigger fires while the scene loads
	# scene editor F1: a map FILE that still holds scene content (tokens / free areas: an imported map …) hands it to the
	# scenes that use it first — their start setup (SceneMigration; backup first; a start point lands in _scene)
	var seen := {}   # performance package 5: the map file this check read, when it is clean (not read a second time)
	SceneMigration.on_open(_scene, seen)
	var map_id := str(_scene.get("map_id", ""))
	_map_id = map_id
	# fitlibrary-fix: a picture scene held on an older alignment (saved with this map) is wrapped with its hold
	picture_hold = {}
	_restored = false
	var st: Dictionary = _read_state() if use_saved else {}
	if str(st.get("map_id", "")) == map_id and st.get("picture_hold") is Dictionary:
		picture_hold = (st["picture_hold"] as Dictionary).duplicate(true)
	# scene (wave 12): map file + the scene's overlay (else as before)
	_map = _compose_running(map_id, seen["doc"] if str(seen.get("map_id", "")) == map_id and seen.get("doc") is Dictionary else {})
	var shown_it := _shown_picture_item()
	_hold_base = LibAlignUpdate.hold_of(shown_it) if not shown_it.is_empty() else {}
	_lib_doc = _map.duplicate(true)
	# playgap: the base of a live reload (its own copy, taken before anything below changes _map)
	_lib_base = PlayReloadBase.of(map_id, _map, overlay_dir)
	_loaded_ms = Time.get_ticks_msec()
	_saved_st = st
	var same_map := str(st.get("map_id", "")) == map_id
	# a state without a "map" section was written while the map could not be resolved: first start
	var first_start := st.is_empty() or not same_map or (not map_id.is_empty() and not (st.get("map") is Dictionary))
	var unresolved := _map.is_empty() and not map_id.is_empty()
	if _map.is_empty():
		view.audio_active = false
		view.set_map(_blank_map())
		if not map_id.is_empty() and Library.is_loaded():
			App.toast(tr("The scene's map was not found in the library."), "warning")
		if map_id.is_empty() and st.get("fx") is Dictionary:   # a scene without a map keeps its rain, snow, embers too
			fx = Model.fill((st["fx"] as Dictionary).duplicate(), PlayFx.default_state())
	else:
		# trace images are a drawing aid of the map editor: hidden in play unless switched on
		var traces_on := show_traces()
		# levels (wave 7): traces + token ids of EVERY level of the map (MapLevels)
		MapLevels.migrate(_map)
		var fresh_ids: Dictionary = {}
		var fresh_by_level: Array = []
		for lid in MapLevels.ids(_map):
			var ldata := MapLevels.data_of(_map, lid)
			for tr_d in ldata.get("traces", []):
				if tr_d is Dictionary:
					(tr_d as Dictionary)["visible"] = traces_on
			for t in ldata.get("tokens", []):
				if t is Dictionary:
					fresh_ids[str((t as Dictionary).get("id", ""))] = true
					fresh_by_level.append({"level": lid, "token": (t as Dictionary).duplicate(true)})
		_map_token_ids = fresh_ids.duplicate()
		view.wrap_item = shown_it   # fitplay-fix: a held picture scene keeps the grid crossing of its held wrap
		if not first_start:
			pins.load_state(st.get("pins"))
			pins.inject(_map)
		view.set_map(_map)
		view.audio_active = bool(App.get_setting("play_map_sounds", true))
		tv["center"] = Store.arr(view.get_map_rect().get_center())
		if not first_start:
			if st.get("environment") is Dictionary:
				var env: Dictionary = st["environment"]
				for key in ["darkness", "ambient", "global_light", "daylight", "base_darkness", "base_ambient"]:   # playint: + time of day
					if env.has(key):
						_map["environment"][key] = env[key]
				view.update_environment()
			var fresh_tokens: Array = fresh_by_level   # levels: [{level, token}]
			view.import_state(st["map"])
			_merge_new_tokens(fresh_tokens, st)
			# interact (wave 10, D2): the per-scene visibility of map objects ("object_gm" of earlier builds) is part of
			# Play.items' map overrides now — items.load_state() below reads it
			view.fog_load(fog_path(), Store.v2(st.get("fog_size"), Vector2.ZERO) if st.get("fog_size") is Array else Vector2.ZERO)
			if st.get("tv") is Dictionary:
				var t: Dictionary = st["tv"]
				tv["mode"] = str(t.get("mode", "physical"))
				tv["center"] = Store.arr(Store.v2(t.get("center"), view.get_map_rect().get_center()))
				tv["zoom"] = clampf(Store.f(t.get("zoom", 0.5), 0.5), 0.01, 16.0)
			if st.get("gm_view") is Dictionary:
				_gm_view = st["gm_view"]
			if st.get("fx") is Dictionary:
				fx = Model.fill((st["fx"] as Dictionary).duplicate(), PlayFx.default_state())
			if not bool(st.get("los", true)):
				set_los(false)
			items.load_state(st)   # layersplay: scene items + scene-only layer switches (after the tokens are back)
		else:
			# a fog mask of another map (the scene's map was changed) must not be applied later
			if use_saved:
				PlayLevels.remove_fog_files(fog_path())   # levels-fix: per-level fog files too (also of a duplicated scene)
			if _seed_prep_fog():   # scene (wave 12): the prepared initial fog (scene editor / map editor)
				view.fog_load(fog_path())
			# scene editor P7: the party on the scene's start points (★1 … in party_order), else around the party marker
			var placed := PlayFlowStart.place_party(_scene)
			PlayLevels.show_start_level()   # levels: start on the party marker's level
			if placed.is_empty():
				placed = auto_place_pcs()
			PlayFlowStart.prepare_figures(_scene)   # hidden groups hidden, rolled hit points
			var focus := _party_center()
			if not placed.is_empty() or focus != Vector2.INF:
				tv["center"] = Store.arr(focus if focus != Vector2.INF else view.get_map_rect().get_center())
			elif _missing_party_count() > 0:
				App.toast(tr("This map has no party marker – place the party from the Tokens tab or with the party marker tool (K)."), "info")
	weather.load_state(st.get("weather"), fx, first_start)
	if window != null:
		window.fx.set_state(weather.old_fx(fx))
	# map not resolvable (yet): keep the saved initiative, export_state() carries the rest over
	if (not first_start or (unresolved and same_map)) and st.get("initiative") is Dictionary:
		initiative.from_dict(st["initiative"])
	else:
		initiative.clear()
	# audio: mixer bound to the scene (ambience layers + pads from the scene doc, live state from state.json)
	sky.prepare_scene(_scene)   # playint-fix: weather sounds follow the weather across scenes (before the mixer binds)
	audio.load_scene(_scene, st.get("audio", {}) if st.get("audio") is Dictionary else {})
	PlayAttendance.clear_away()   # who is away tonight has no figure in a scene that goes on either
	refresh_token_art()   # token art (A3): figures without a hand-picked picture show their source's art as it is now
	_sync_pc_tokens()
	if window != null:
		window.attach(view, not _map.is_empty())
	_refresh_video()
	apply_tv()
	_push_overlays()
	if window != null:
		window.clear_dice()   # playint: a roll of the previous scene does not linger on the TV
	_dirty = false
	_fog_dirty = false
	if first_start:
		_good_ms = -GOOD_EVERY_MS   # an older copy belongs to another map or run: the first save replaces it
	if (first_start and not unresolved) or _restored:
		mark_dirty()
	_loading = false
	# scene editor P7: the flow's fired state (state.json "flow"); a first start fires "the scene starts"
	var flow_st: Dictionary = st.get("flow", {}) if same_map and st.get("flow") is Dictionary else {}
	flow.end_load(flow_st, first_start and not unresolved)
	tokens_changed.emit()


## The saved state of the active scene ({} = first start). A state.json that exists but cannot be read is NO first start:
## the last good copy is used instead; without one the scene starts fresh and its explored fog is moved aside, not deleted.
func _read_state() -> Dictionary:
	var p := state_path()
	var good := p + Store.LAST_GOOD
	var raw: Variant = Store.read_json(p)
	if raw is Dictionary:
		# the copy at the load is older than the first save of this run: a power loss during that save cannot hit both
		var text := Store.read_text(p)
		if not (raw as Dictionary).is_empty() and not text.is_empty() and text != Store.read_text(good) and Store.write_text(good, text, false):
			_good_ms = Time.get_ticks_msec()
		return raw
	if not FileAccess.file_exists(p):
		return {}
	if not Store.read_failed(p):
		_set_aside(p)   # readable JSON that is no state (Store keeps a copy of everything it cannot read)
	var title := str(_scene.get("title", ""))
	var last: Variant = Store.read_json(good)
	if last is Dictionary and str((last as Dictionary).get("map_id", "")) == _map_id and (_map_id.is_empty() or (last as Dictionary).get("map") is Dictionary):
		_restored = true
		var at := str((last as Dictionary).get("saved", "")).replace("T", " ")
		_state_notice(func() -> String: return I18n.t("The saved game of the scene “%s” was damaged. The last good state (%s) is used. The damaged file is kept.") % [title, at])
		return last
	for f in MapLevels.level_files(fog_path()):
		_set_aside(f)
	_state_notice(func() -> String: return I18n.t("The saved game of the scene “%s” was damaged and there is no earlier state. The scene starts fresh. The damaged file and the explored fog are kept in the scene's folder.") % title)
	return {}


func _state_notice(text: Callable) -> void:
	var id := "play:state:" + str(_scene.get("id", ""))
	App.notice(id, text, func() -> String: return I18n.t("OK"), func() -> void: App.clear_notice(id))


## Renames a file of the scene's folder to `<file>.corrupt-<time>`: Play does not use it any more, but it is not lost.
static func _set_aside(path: String) -> void:
	var stamp := Time.get_datetime_string_from_system(false, false).replace(":", "").replace("-", "").replace("T", "-")
	var to := "%s.corrupt-%s" % [path, stamp]
	var n := 1
	while FileAccess.file_exists(to):
		n += 1
		to = "%s.corrupt-%s-%d" % [path, stamp, n]
	DirAccess.rename_absolute(path, to)


## Tokens added to the library map after the scene's first start (not in the saved state and not
## known from an earlier load) are added to the live map — saved tokens are kept as they were.
func _merge_new_tokens(fresh_tokens: Array, st: Dictionary) -> void:
	if not (st.get("map_token_ids") is Array):
		return    # older state: tokens deleted during play cannot be told apart from new ones
	var known: Dictionary = {}
	for id in st["map_token_ids"]:
		known[str(id)] = true
	# levels (wave 7): fresh_tokens = [{level, token}]; tokens are looked up / added on their own level
	var present: Dictionary = {}
	for e in MapLevels.all_tokens(_map):
		present[str((e["token"] as Dictionary).get("id", ""))] = true
	for e in fresh_tokens:
		var t: Dictionary = (e as Dictionary).get("token", e)
		var lvl := str((e as Dictionary).get("level", MapLevels.active_id(_map)))
		var id := str(t.get("id", ""))
		if not known.has(id) and not present.has(id):
			if lvl == MapLevels.active_id(_map) or not MapLevels.has(_map, lvl):
				view.add_token(t.duplicate(true))
			else:
				(MapLevels.data_of(_map, lvl)["tokens"] as Array).append(t.duplicate(true))
	for id: String in known:
		_map_token_ids[id] = true


func _close_scene() -> void:
	presentation.hold()     # first: nothing of what follows is for the players
	save_now()
	clear_all_handouts()
	# audio: no stop here — the next scene's audio.load_scene() keeps shared sounds playing, stop() unloads


func _mark_status() -> void:
	if str(_scene.get("status", "")) != "active":
		_scene["status"] = "active"
		Campaigns.save_scene(_scene)
	var session: Dictionary = Campaigns.get_session(str(_scene.get("campaign_id", "")), str(_scene.get("session_id", "")))
	if not session.is_empty() and str(session.get("status", "")) != "running":
		session["status"] = "running"
		if str(session.get("date", "")).is_empty():
			session["date"] = Store.today()
		Campaigns.save_session(session)


## Runtime state of the active scene as a JSON-safe dictionary.
func export_state() -> Dictionary:
	var st := {
		"version": STATE_VERSION, "saved": Store.now_iso(), "map_id": _map_id,
		"initiative": initiative.to_dict(),
		"tv": {"mode": tv["mode"], "center": tv["center"], "zoom": tv["zoom"]},
		"fx": fx.duplicate(), "los": los,
		"audio": audio.export_state(),
		"flow": flow.export_state(),   # scene editor P7: fired / never-again triggers
		"weather": weather.export_state(),
	}
	if not _map.is_empty() and view != null:
		# walls keep their real sight values in the saved state (LOS off only patches the live doc)
		st["map"] = view.get_runtime_state()
		var env: Dictionary = _map.get("environment", {})
		st["environment"] = {"darkness": env.get("darkness", 0.0), "ambient": env.get("ambient", "#ffffff"), "global_light": env.get("global_light", true)}
		# playint (wave 7): time of day switch + the GM's own values under it (PlaySky)
		for key in ["daylight", "base_darkness", "base_ambient"]:
			if env.has(key):
				st["environment"][key] = env[key]
		st["gm_view"] = {"center": Store.arr(view.get_center()), "zoom": view.get_zoom()}
		st["fog_size"] = Store.arr(view.get_map_size())
		st["map_token_ids"] = _map_token_ids.keys()
		if not picture_hold.is_empty():
			st["picture_hold"] = picture_hold.duplicate(true)   # fitlibrary-fix
		st["items"] = items.export_state()   # layersplay (wave 9); interact: + map_over (map objects' visibility …)
		if not pins.is_empty():
			st["pins"] = pins.export_state()
	elif not _map_id.is_empty() and str(_saved_st.get("map_id", "")) == _map_id:
		# the map cannot be resolved right now (deleted, library still loading): keep what was saved
		for key in ["map", "environment", "gm_view", "fog_size", "map_token_ids", "object_gm", "tv", "fx", "los", "items", "pins", "picture_hold", "weather"]:
			if _saved_st.has(key):
				st[key] = _saved_st[key]
	return st


## Write state.json (+ fog.png and changed character sheets) of the active scene right now.
func save_now() -> void:
	if not _running or _scene.is_empty():
		return
	_save_state()
	_save_fog(false)


## state.json + changed character sheets. What could not be written stays dirty and is tried again (the notice comes from
## Store, which keeps the content too).
func _save_state() -> void:
	_save_timer.stop()
	var ok := _write_state(export_state())
	if ok:
		_dirty = false
	for id: String in _dirty_chars.keys():
		var ch: Dictionary = Campaigns.get_character(id)
		if ch.is_empty() or Campaigns.save_character(ch):
			_dirty_chars.erase(id)
		else:
			ok = false
	if not ok:
		if not _dirty:
			_dirty = true
			_dirty_since = Time.get_ticks_msec()
		if _save_timer.is_inside_tree():
			_save_timer.start(SAVE_RETRY)


func _write_state(st: Dictionary) -> bool:
	var text := JSON.stringify(st, "\t", false)
	if not Store.write_text(state_path(), text):
		return false
	if Time.get_ticks_msec() - _good_ms >= GOOD_EVERY_MS and Store.write_text(state_path() + Store.LAST_GOOD, text, false):
		_good_ms = Time.get_ticks_msec()
	return true


## Write fog.png. Autosave encodes the PNG on a worker (review-perf P5: only the GPU readback stays
## on the main thread); stop / scene switch / quit save synchronously after pending async saves.
func _save_fog(async_save: bool = true) -> void:
	_fog_timer.stop()
	if not async_save and _fog_saving > 0:
		MapTasks.join_all()        # also when nothing is new: the next scene may read these very files
	if not _fog_dirty or _map.is_empty() or view == null or App.is_headless():
		return
	PlayLevels.sync_tv_fog()   # playgap: the party level's fog explored on the TV during a GM peek is saved too
	if not async_save:
		if view.fog_save(fog_path()):
			_fog_dirty = false
		return
	_fog_dirty = false
	if view.fog_save(fog_path(), true, _on_fog_saved.bind(_fog_generation)):
		_fog_saving += 1
	else:
		_fog_dirty = true


func _on_fog_saved(ok: bool, generation: int) -> void:
	_fog_saving = maxi(0, _fog_saving - 1)
	if not ok and _running and generation == _fog_generation:
		mark_fog_dirty()


## Number of asynchronous fog saves still running (tests).
func pending_fog_saves() -> int:
	return _fog_saving


## Something of the runtime state changed → debounced autosave (steady changes postpone it up to SAVE_MAX only).
func mark_dirty() -> void:
	if not _running:
		return
	presentation.mark_edit()
	if not _loading:
		history.touch()
	var now := Time.get_ticks_msec()
	if not _dirty:
		_dirty = true
		_dirty_since = now
	if _save_timer.is_inside_tree() and (_save_timer.is_stopped() or now - _dirty_since < (SAVE_MAX - SAVE_DELAY) * 1000.0):
		_save_timer.start(SAVE_DELAY)


func mark_fog_dirty() -> void:
	if not _running:
		return
	_fog_dirty = true
	if _fog_timer.is_inside_tree() and _fog_timer.is_stopped():
		_fog_timer.start()
	mark_dirty()


func has_unsaved_changes() -> bool:
	return _dirty or _fog_dirty


func _autosave() -> void:
	if _dirty and _running:
		_save_state()


func _autosave_fog() -> void:
	if not _running or not _fog_dirty or view == null:
		return
	if view.fog.is_pending():
		_fog_timer.start(0.5)
		return
	_save_fog(true)


func _on_campaigns_changed(kind: String, id: String) -> void:
	if not _running or _loading:
		return
	var sid := str(_scene.get("id", ""))
	if kind in ["session", "campaign"] or (kind == "scene" and id == sid):
		var fresh: Dictionary = Campaigns.find_scene(sid)
		if fresh.is_empty():
			# the scene (or its session / campaign) was deleted while playing: stop without saving,
			# so nothing is written back into the trashed folders
			_abort_scene()
			return
		if kind == "scene" and str(fresh.get("map_id", "")) != _map_id:
			# the scene got another map: save the old state, then load the new map (first start)
			save_now()
			clear_all_handouts()
			_scene = fresh
			_load_scene(true)
			scene_changed.emit()
		_push_overlays()
		state_changed.emit()
	elif kind == "character":
		_sync_pc_combatants()
		_sync_pc_tokens()
		history.touch()


## A2 (conditions): a character sheet changed while its character fights — the sheet's conditions go into the
## combatant, else the next initiative change would write the combatant's old list back into the sheet.
## Review fix C: HP (current, temporary, maximum) come along too — the initiative mirror writes the combatant's HP into
## the sheet, so a sheet HP edit followed by a condition tick must not be undone. The sheet's "Concentration" entry is
## the combatant's concentration flag (PlayInitiative.take_concentration).
func _sync_pc_combatants() -> void:
	var any := false
	for c: Dictionary in initiative.combatants:
		var ch: Dictionary = Campaigns.get_character(str(c["character_id"]))
		if ch.is_empty():
			continue
		var conds: Array = []
		var conc := false
		for k: Variant in (ch.get("conditions", []) if ch.get("conditions") is Array else []):
			if str(k) == "Concentration":
				conc = true
			else:
				conds.append(str(k))
		if conds != c["conditions"]:
			c["conditions"] = conds
			any = true
		if conc != bool(c["concentration"]):
			c["concentration"] = conc
			any = true
		for k: String in ["hp", "hp_temp", "hp_max"]:
			var v := Store.i(ch.get(k, 0))
			if v != Store.i(c[k]):
				c[k] = v
				any = true
	if any:
		initiative.changed.emit()


## Review fix C: same conditions, ignoring where "Concentration" stands (the combatant keeps it as a flag, appended
## last; a sheet may list it anywhere).
static func _same_conditions(a: Variant, b: Array) -> bool:
	if not (a is Array):
		return b.is_empty()
	if a == b:
		return true
	var x := (a as Array).duplicate()
	var y := b.duplicate()
	var cx := x.has("Concentration")
	var cy := y.has("Concentration")
	x.erase("Concentration")
	y.erase("Concentration")
	return cx == cy and x == y


func _abort_scene() -> void:
	_save_timer.stop()
	_fog_timer.stop()
	_dirty = false
	_fog_dirty = false
	_dirty_chars.clear()
	_running = false
	_scene = {}
	_map = {}
	_map_id = ""
	_saved_st = {}
	clear_all_handouts()
	audio.unload_scene()   # audio
	flow.unload()          # scene editor P7
	weather.unload()
	_ensure_view()
	items.unload()   # layersplay
	view.set_map(_blank_map())
	if window != null:
		window.attach(view, false)
		window.set_backdrop_title("")
		window.set_banner("")
	_refresh_video()
	state_changed.emit()
	scene_changed.emit()


## The library finished loading / an item changed: a running scene whose map could not be resolved
## (library index still loading at start, map restored from the trash) loads it now.
func _on_library_changed_map() -> void:
	if _running and _map.is_empty() and not _map_id.is_empty() and Library.has_item(_map_id):
		_reload_missing_map()


func _on_library_item_changed(item_id: String) -> void:
	if item_id == _map_id and not item_id.is_empty():
		var had := has_map()
		_on_library_changed_map()
		if had and has_map() and _reload_timer != null and _reload_timer.is_inside_tree():
			_reload_timer.start(RELOAD_DEBOUNCE)   # playgap: the editor saved the running map → live reload (debounced; explicit
			# time: start(t) keeps t as the timer's wait_time, so the busy retry / late check must not stretch the debounce)


## True while the GM is in the middle of an interaction on the live map (token / rotation drag, fog stroke, measuring,
## TV frame drag …): a live reload waits for it.
func is_interaction_busy() -> bool:
	return interaction_busy.is_valid() and bool(interaction_busy.call())


## Does something move on the live map right now without telling (PlayWindow.moves)? Narrower than is_interaction_busy:
## an interaction that only waits for the GM's next click (an open fog polygon) moves nothing, and its end is told.
## Without a play view that answers, every running interaction counts.
func is_picture_moving() -> bool:
	if picture_moves.is_valid():
		return bool(picture_moves.call())
	return is_interaction_busy()


var _late_check := false
var _reload_toast_ms := -100000
var _loaded_ms := -100000


func _try_live_reload() -> void:
	if not has_map():
		return
	if is_interaction_busy() or _loading:
		_reload_timer.start(0.4)   # never during an active drag: try again shortly
		return
	var done := reload_map_live()
	# the editor writes painted terrain / cave PNGs on a worker: one more look a little later catches a late file
	if done and not _late_check:
		_late_check = true
		_reload_timer.start(2.0)
	else:
		_late_check = false


## playgap (wave 8): the map editor saved the running scene's map — reload it IN PLACE and keep everything that
## happened in play: token positions / HP / conditions / hidden / rotation (tokens that were added in the editor
## appear, deleted ones go), doors, lights, switches, regions, roofs, the explored fog of every level, the shown
## level, a GM peek (the TV keeps showing the party's level), the GM camera, the TV view, initiative, mixer, LOS.
## What the GM changed in the EDITOR wins over the running state wherever the library value itself changed since
## the last load (three-way merge: e.g. a token moved / renamed in the editor, a door set to locked, the darkness).
## Returns false when nothing changed in the library (Library.item_changed without new content) or nothing runs.
## force: reload even when the content is the same and while an interaction runs (tests).
func reload_map_live(force: bool = false) -> bool:
	if not has_map() or _map_id.is_empty() or (_loading and not force):
		return false
	if not force and is_interaction_busy():
		_reload_timer.start(0.4)
		return false
	var fresh := _compose_running(_map_id)   # scene (wave 12): the map file + the scene's overlay (as at the load)
	if fresh.is_empty():
		return false
	# fitlibrary-fix: the picture of a running picture scene would move (its alignment changed by a path that did not
	# hold the scene first): hold it on what it shows — its explored fog / tokens stay on the same picture area; the GM
	# updates it through the library's question (LibAlignUpdate)
	if picture_hold.is_empty() and not _hold_base.is_empty() and LibAlignUpdate.wrap_moves(_lib_doc, fresh, _map_id):
		picture_hold = _hold_base.duplicate(true)
		fresh = scene_doc_for(_map_id, picture_hold)
		mark_dirty()
	if not force and _lib_base.same(_map_id, fresh, overlay_dir):
		return false
	var base := PlayReloadBase.of(_map_id, fresh, overlay_dir)   # as read: before the level migration below
	var old_lib := _lib_doc
	MapLevels.migrate(fresh)
	# the level to fall back to when the editor deleted the shown one: the party's (playgap-fix), read before the peek ends
	var prefer := PlayLevels.party_level()
	# the TV's own level view (GM peek) shares the old document: end it, its fog goes into the live view first
	var tv_lid := PlayLevels.before_reload()
	if not tv_lid.is_empty():
		prefer = tv_lid
	history.settle()
	var st := export_state()
	merge_library_edits(st, old_lib, fresh.duplicate(true), prefer)
	var shown := MapLevels.active_id(_map)
	var fog_snap := view.fog.snapshot()
	# the live view forgets the hidden levels on set_map: their explored fog is kept here and handed back below. The
	# files are written beside it on a worker.
	var level_fog := {}
	for lid0 in MapLevels.ids(_map):
		if lid0 != shown:
			level_fog[lid0] = view.level_fog_snapshot(lid0)
	if not App.is_headless():
		_fog_dirty = true
		_save_fog(true)
	var cam_c := view.get_center()
	var cam_z := view.get_zoom()
	var los_was := los
	_loading = true
	_lib_base = base
	_lib_doc = fresh.duplicate(true)
	_map = fresh
	var shown_it := _shown_picture_item()
	_hold_base = LibAlignUpdate.hold_of(shown_it) if not shown_it.is_empty() else {}
	_los_backup.clear()
	los = true
	var traces_on := show_traces()
	var fresh_ids: Dictionary = {}
	var fresh_by_level: Array = []
	for lid in MapLevels.ids(_map):
		var ldata := MapLevels.data_of(_map, lid)
		for tr_d in ldata.get("traces", []):
			if tr_d is Dictionary:
				(tr_d as Dictionary)["visible"] = traces_on
		for t in ldata.get("tokens", []):
			if t is Dictionary:
				fresh_ids[str((t as Dictionary).get("id", ""))] = true
				fresh_by_level.append({"level": lid, "token": (t as Dictionary).duplicate(true)})
	_map_token_ids = fresh_ids.duplicate()
	view.wrap_item = shown_it   # fitplay-fix: see _load_scene
	pins.inject(_map)
	view.set_map(_map, true)
	view.audio_active = bool(App.get_setting("play_map_sounds", true))
	if st.get("environment") is Dictionary:
		var env: Dictionary = st["environment"]
		for key in ["darkness", "ambient", "global_light", "daylight", "base_darkness", "base_ambient"]:
			if env.has(key):
				_map["environment"][key] = env[key]
		view.update_environment()
	if st.get("map") is Dictionary:
		view.import_state(st["map"])
	_merge_new_tokens(fresh_by_level, st)
	items.after_reload()   # interact: also re-applies the scene's map overrides (layer, lock, visibility, picture, align)   # layersplay: scene switches onto the new document, items follow their reloaded parents
	view.fog_load(fog_path(), Store.v2(st.get("fog_size"), Vector2.ZERO) if st.get("fog_size") is Array else Vector2.ZERO)
	if MapLevels.active_id(_map) == shown and not fog_snap.is_empty():
		view.fog.restore(fog_snap)   # the live mask (also in headless runs, where no file is written)
	for lid0: String in level_fog:
		view.set_level_fog(lid0, level_fog[lid0])   # nothing for a level that was never shown: it still has its file
	if not los_was:
		set_los(false)
	view.set_view(cam_c, cam_z)
	_sync_pc_tokens()
	if audio != null and audio.has_method("reload_map_sounds"):
		audio.reload_map_sounds()
	_refresh_video()
	_loading = false
	weather.drop_levels()
	PlayLevels.after_reload()
	sky.apply_light()
	sky.push_window()
	# playgap-fix: the editor may have changed "Time of day follows the calendar" or a level's outdoor flag — the weather
	# sounds follow whether the weather is still heard on the players' level
	sky.recheck_heard()
	apply_tv()
	_push_overlays()
	live_reloads += 1
	mark_dirty()
	map_reloaded.emit()
	tokens_changed.emit()
	state_changed.emit()
	# one toast per burst (editor autosave); none right after the scene started (a picture's thumbnail / grid detection
	# finishing then is no edit of the GM's)
	if Time.get_ticks_msec() - _reload_toast_ms > 2500 and Time.get_ticks_msec() - _loaded_ms > 4000:
		_reload_toast_ms = Time.get_ticks_msec()
		App.toast(tr("Map updated"), "info")
	return true


## Content signature of a library map for the live reload: its JSON plus the modification times of the painted
## terrain / cave files of every level (the editor writes those PNGs next to the doc; a brush stroke does not change
## the JSON). Public for tests.
## playgap-fix: a picture / video map (wrapped on the fly, map_doc_for) is signed by what the wrapper is made of (size,
## grid, the picture's asset) — not by its name: renaming or tagging the picture does not reload (or restart a video).
## wave 12 (KEY scene): `overlay_dir` (the folder of the scene's overlay the doc is composed with, "" = none) adds the
## overlay JSON (MD5) and the modification times of the scene's own painted masks (map_terrain* / map_cave* — the scene
## editor writes them without changing the JSON).
static func map_signature(item_id: String, doc: Dictionary, overlay_dir: String = "") -> String:
	var kind := str(Library.get_item(item_id).get("kind", "")) if not item_id.is_empty() else ""
	if kind == "image" or kind == "video":
		var d := doc.duplicate()
		d.erase("name")
		return kind + ":" + JSON.stringify(d)
	return JSON.stringify(doc) + signature_files(item_id, overlay_dir)


## The part of map_signature() that comes from files, for a map file: "" when the library has no file for it, else "|"
## and the stamps of the painted masks, the overlay's MD5 and the stamps of the scene's own masks.
static func signature_files(item_id: String, overlay_dir: String = "") -> String:
	var p := Library.doc_path(item_id) if not item_id.is_empty() and Library.has_method("doc_path") else ""
	if p.is_empty():
		return ""
	var parts := PackedStringArray()
	for key: String in ["terrain", "cave"]:
		for f in MapLevels.level_files(p.get_basename() + "." + key + ".png"):
			parts.append(_file_stamp(f))
	if not overlay_dir.is_empty():
		parts.append("ov=" + MapOverlay.file_sig(MapOverlay.path(overlay_dir)))
		if DirAccess.dir_exists_absolute(overlay_dir):
			for f in DirAccess.get_files_at(overlay_dir):
				if MapOverlay.is_overlay_file(f) and f.begins_with(MapOverlay.RASTER_STEM):
					parts.append(_file_stamp(overlay_dir.path_join(f)))
	return "|" + ",".join(parts)


static func _file_stamp(f: String) -> String:
	var fa := FileAccess.open(f, FileAccess.READ)
	return "%s=%d:%d" % [f.get_file(), FileAccess.get_modified_time(f), fa.get_length() if fa != null else -1]


## Three-way merge for a live reload: `st` (export_state() of the running scene) takes every value the GM changed in
## the EDITOR since the last load (`old_lib` → `new_lib`); everything else keeps its running value. Tokens deleted in
## the editor leave the running state (tokens added in the editor are merged by _merge_new_tokens). Public for tests.
## prefer_level (playgap-fix): the level to show when the editor deleted the level the running state shows (the party's
## / TV's level; "" = the library's active level).
static func merge_library_edits(st: Dictionary, old_lib: Dictionary, new_lib: Dictionary, prefer_level: String = "") -> void:
	if old_lib.is_empty() or new_lib.is_empty() or not (st.get("map") is Dictionary):
		return
	var old_c := old_lib.duplicate(true)
	MapLevels.migrate(old_c)
	MapLevels.migrate(new_lib)
	var rt: Dictionary = st["map"]
	_drop_deleted_levels(st, new_lib, prefer_level)
	var multi := MapLevels.is_multi(new_lib)
	# the level the top-level running state belongs to (a state without "level" belongs to the first level, the same
	# rule as MapView.import_state)
	var shown := str(rt.get("level", ""))
	if shown.is_empty():
		shown = MapLevels.FIRST_ID if MapLevels.has(new_lib, MapLevels.FIRST_ID) else MapLevels.active_id(new_lib)
	var states: Dictionary = {}   # level id -> its running state (the top level or st.map.levels[lid])
	for lid in MapLevels.ids(new_lib):
		if not multi or lid == shown:
			states[lid] = rt
		elif rt.get("levels") is Dictionary and (rt["levels"] as Dictionary).get(lid) is Dictionary:
			states[lid] = rt["levels"][lid]
	_merge_tokens(states, old_c, new_lib)
	for lid in MapLevels.ids(new_lib):
		if not MapLevels.has(old_c, lid):
			continue
		var od := MapLevels.data_of(old_c, lid)
		var nd := MapLevels.data_of(new_lib, lid)
		var lst: Dictionary = states.get(lid, {})
		if not lst.is_empty():
			_merge_level_state(lst, od, nd)
		# environment of the level: the editor's change wins (a minimum darkness under the time of day too)
		var env: Dictionary = {}
		if (not multi or lid == shown) and st.get("environment") is Dictionary:
			env = st["environment"]
		if multi and rt.get("level_env") is Dictionary and (rt["level_env"] as Dictionary).get(lid) is Dictionary:
			_merge_env(rt["level_env"][lid], od.get("environment", {}), nd.get("environment", {}))
		if not env.is_empty():
			_merge_env(env, od.get("environment", {}), nd.get("environment", {}))
	# shared fog settings
	var of: Dictionary = old_c.get("fog", {}) if old_c.get("fog") is Dictionary else {}
	var nf: Dictionary = new_lib.get("fog", {}) if new_lib.get("fog") is Dictionary else {}
	if rt.get("fog") is Dictionary:
		for key in ["enabled", "mode"]:
			if of.get(key) != nf.get(key) and nf.has(key):
				rt["fog"][key] = nf[key]


static func _by_id(list: Variant) -> Dictionary:
	var out := {}
	if list is Array:
		for d in list:
			if d is Dictionary:
				out[str((d as Dictionary).get("id", ""))] = d
	return out


## Keys of a level's running state (MapView.export_state / state_of_data) — everything but the shared fog settings.
const LEVEL_STATE_KEYS: Array[String] = ["tokens", "doors", "door_types", "lights", "light_anim_off", "sounds",
	"sounds_playing", "regions", "roofs", "switches"]


## playgap-fix: the editor deleted levels. Their running state goes; when the state SHOWS a deleted level (the GM was
## looking at it), the state of `prefer` (else the library's active level) is promoted to the top level, so
## MapView.import_state applies the right tokens to the right level (before: the deleted level's tokens replaced the
## remaining level's ones — PCs and enemies lost, then autosaved).
static func _drop_deleted_levels(st: Dictionary, new_lib: Dictionary, prefer: String) -> void:
	var rt: Dictionary = st["map"]
	for key in ["levels", "level_env"]:
		if rt.get(key) is Dictionary:
			for lid: String in (rt[key] as Dictionary).keys():
				if not MapLevels.has(new_lib, lid):
					(rt[key] as Dictionary).erase(lid)
	var shown := str(rt.get("level", ""))
	if shown.is_empty() or MapLevels.has(new_lib, shown):
		return
	var target := prefer if not prefer.is_empty() and MapLevels.has(new_lib, prefer) else MapLevels.active_id(new_lib)
	var promoted: Dictionary = {}
	if rt.get("levels") is Dictionary and (rt["levels"] as Dictionary).get(target) is Dictionary:
		promoted = rt["levels"][target]
		(rt["levels"] as Dictionary).erase(target)
	for key in LEVEL_STATE_KEYS:
		rt.erase(key)   # without a promoted state the library's content of the level stays (import_state skips it)
	for key: String in promoted:
		if key != "version":
			rt[key] = promoted[key]
	rt["level"] = target
	# the top-level environment of the state belongs to the shown level too
	if st.get("environment") is Dictionary and rt.get("level_env") is Dictionary and (rt["level_env"] as Dictionary).get(target) is Dictionary:
		var le: Dictionary = rt["level_env"][target]
		var env: Dictionary = st["environment"]
		for key in ["darkness", "ambient", "global_light", "daylight", "base_darkness", "base_ambient"]:
			if le.has(key):
				env[key] = le[key]
			elif not (key in ["darkness", "ambient", "global_light"]):
				env.erase(key)


## Tokens of a live reload, decided MAP-WIDE (playgap-fix): a token the editor deleted goes from whatever level it
## stands on in play (it may have taken the stairs since the last load); a token the editor changed takes the changed
## keys; a token the editor moved to another level follows it there unless play moved it to another level already.
## states: level id -> running state of that level.
static func _merge_tokens(states: Dictionary, old_c: Dictionary, new_lib: Dictionary) -> void:
	var old_tok: Dictionary = {}
	for e in MapLevels.all_tokens(old_c):
		old_tok[str((e["token"] as Dictionary).get("id", ""))] = e
	var new_tok: Dictionary = {}
	for e in MapLevels.all_tokens(new_lib):
		new_tok[str((e["token"] as Dictionary).get("id", ""))] = e
	var moved: Array = []   # [token, level id]
	for lid: String in states:
		var lst: Dictionary = states[lid]
		if not (lst.get("tokens") is Array):
			continue
		var keep: Array = []
		for t in lst["tokens"]:
			if not (t is Dictionary):
				continue
			var id := str((t as Dictionary).get("id", ""))
			if old_tok.has(id) and not new_tok.has(id):
				continue   # deleted in the editor (on any level)
			if old_tok.has(id) and new_tok.has(id):
				var o: Dictionary = old_tok[id]["token"]
				var n: Dictionary = new_tok[id]["token"]
				for key: String in n:
					if o.get(key) != n[key]:
						var v: Variant = n[key]
						(t as Dictionary)[key] = v.duplicate(true) if (v is Dictionary or v is Array) else v
				var ol := str(old_tok[id]["level"])
				var nl := str(new_tok[id]["level"])
				if ol != nl and lid == ol:
					# moved to another level in the editor (and not in play): it goes there. A level without a running
					# state (new in the editor) keeps the library's copy, so the token only leaves this one.
					if states.has(nl):
						moved.append([t, nl])
					continue
			keep.append(t)
		lst["tokens"] = keep
	for m: Array in moved:
		var dst: Dictionary = states[m[1]]
		if not (dst.get("tokens") is Array):
			dst["tokens"] = []
		(dst["tokens"] as Array).append(m[0])


static func _merge_level_state(lst: Dictionary, od: Dictionary, nd: Dictionary) -> void:
	var ow := _by_id(od.get("walls", []))
	for nw: Dictionary in _by_id(nd.get("walls", [])).values():
		var id := str(nw.get("id", ""))
		if not ow.has(id) or int(nw.get("door", 0)) == Model.DOOR_NONE:
			continue
		var o: Dictionary = ow[id]
		if int(o.get("door_state", 0)) != int(nw.get("door_state", 0)) and lst.get("doors") is Dictionary:
			lst["doors"][id] = int(nw.get("door_state", 0))
		if int(o.get("door", 0)) != int(nw.get("door", 0)) and lst.get("door_types") is Dictionary:
			lst["door_types"][id] = int(nw.get("door", 0))
	for spec: Array in [["lights", "lights", "enabled", true], ["lights", "light_anim_off", "anim_off", false],
			["sounds", "sounds", "enabled", true], ["regions", "regions", "revealed", false], ["roofs", "roofs", "hidden", false]]:
		var olist := _by_id(od.get(spec[0], []))
		if not (lst.get(spec[1]) is Dictionary):
			continue
		for n: Dictionary in _by_id(nd.get(spec[0], [])).values():
			var id := str(n.get("id", ""))
			if olist.has(id) and bool((olist[id] as Dictionary).get(spec[2], spec[3])) != bool(n.get(spec[2], spec[3])):
				lst[spec[1]][id] = bool(n.get(spec[2], spec[3]))
	var oo := _by_id(od.get("objects", []))
	if lst.get("switches") is Dictionary:
		for n: Dictionary in _by_id(nd.get("objects", [])).values():
			var id := str(n.get("id", ""))
			if oo.has(id) and (oo[id] as Dictionary).get("switches", {}) != n.get("switches", {}):
				var sw: Variant = n.get("switches", {})
				lst["switches"][id] = (sw as Dictionary).duplicate() if sw is Dictionary else {}


static func _merge_env(env: Dictionary, old_env: Variant, new_env: Variant) -> void:
	if not (old_env is Dictionary) or not (new_env is Dictionary):
		return
	for key: String in (new_env as Dictionary):
		var nv: Variant = new_env[key]
		if (old_env as Dictionary).get(key) == nv:
			continue
		env[key] = nv
		# under the time of day the GM's own value is the minimum (PlaySky recomputes the light from it)
		if key == "darkness" and env.has("base_darkness"):
			env["base_darkness"] = nv
		elif key == "ambient" and env.has("base_ambient"):
			env["base_ambient"] = nv
	if (old_env as Dictionary).has("ground") and not (new_env as Dictionary).has("ground"):
		env.erase("ground")              # "Not set" again (GroundMap.set_map_ground)


func _reload_missing_map() -> void:
	save_now()
	_load_scene(true)
	state_changed.emit()
	scene_changed.emit()


## Before the workspace is switched: the running scene is saved into the folder it belongs to.
func _on_workspace_leaving() -> void:
	if _running:
		save_now()


func _on_workspace_changed() -> void:
	presentation.clear()
	if _running:
		_running = false
		flow.unload()   # P8: no question / card / fight request of the old workspace's scene survives
		_scene = {}
		_map = {}
		_map_id = ""
		_saved_st = {}
		audio.unload_scene(0.0)   # audio
		if view != null:
			items.unload()   # layersplay
			weather.unload()
			view.set_map(_blank_map())
		state_changed.emit()
		scene_changed.emit()


## The UI is rebuilt in another language or design (main scene reload; AppLooks.choose() calls this too). Keep the session
## alive: save, park the live MapView outside the scene that is about to be freed and re-label the player window.
func before_rebuild() -> void:
	_on_language_changed()


func _on_language_changed() -> void:
	save_now()
	if view != null and is_instance_valid(view):
		claim_view(null)
	_view_visible = false
	_refresh_video()
	if window != null:
		window.refresh_texts()


func _refresh_video() -> void:
	var has_video := false
	var ambient := true                       # up to 30 pictures per second the app may draw at that rate
	if _running and not _map.is_empty() and (_view_visible or window != null):
		for img in _map.get("images", []):
			var it: Dictionary = Library.get_item(str((img as Dictionary).get("asset_id", "")))
			if str(it.get("kind", "")) == "video":
				has_video = true
				var fps := Store.f((it.get("meta", {}) as Dictionary).get("fps", 0.0))
				ambient = ambient and fps > 0.0 and fps <= App.AMBIENT_FPS + 0.5
	App.set_continuous("play_video", has_video, ambient)

# ================================================================ tokens

## Grid positions around `anchor` for `count` tokens: nearest free cell centres first, cells not
## reachable in a straight line (blocked.call(anchor, pos) == true) are used last.
## `spacing` = token size in cells (large creatures get a wider grid so they do not overlap).
static func placement_positions(anchor: Vector2, count: int, grid: Dictionary, occupied: Array = [], blocked: Callable = Callable(), bounds: Rect2 = Rect2(), spacing: float = 1.0) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var fallback: Array[Vector2] = []
	var cell := maxf(8.0, MapGeo.grid_px(grid)) * maxf(1.0, spacing)
	var taken: Array[Vector2] = []
	for o in occupied:
		taken.append(o)
	var ring := 0
	# wave 11 (KEY iso): rings and distances on the GROUND plane (iso: diamonds around the anchor; identity elsewhere)
	var ga := MapGeo.to_ground(anchor, grid)
	while out.size() < count and ring < 12:
		var cands: Array[Vector2] = []
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring:
					continue
				cands.append(MapGeo.snap_center(MapGeo.from_ground(ga + Vector2(dx, dy) * cell, grid), grid, maxf(1.0, spacing)))
		cands.sort_custom(func(a: Vector2, b: Vector2) -> bool: return MapGeo.ground_dist(a, anchor, grid) < MapGeo.ground_dist(b, anchor, grid))
		for p in cands:
			if out.size() >= count:
				break
			if bounds.size.x > 0.0 and not bounds.has_point(p):
				continue
			var free := true
			for t in taken:
				if MapGeo.ground_dist(t, p, grid) < cell * 0.6:
					free = false
					break
			if not free:
				continue
			taken.append(p)
			if blocked.is_valid() and ring > 0 and bool(blocked.call(anchor, p)):
				fallback.append(p)
			else:
				out.append(p)
		ring += 1
	for p in fallback:
		if out.size() < count:
			out.append(p)
	while out.size() < count:
		out.append(anchor)
	return out


## Token for a character sheet (vision / darkvision / carried light / image from the sheet).
static func token_from_character(ch: Dictionary) -> Dictionary:
	var t := Model.token(str(ch.get("name", I18n.t("Character"))))
	t["kind"] = "pc"
	t["character_id"] = str(ch.get("id", ""))
	TokenArt.apply(t, TokenArt.of_character(ch))   # token art (A3): token picture, else the portrait's round crop
	t["size"] = maxf(0.25, Store.f(ch.get("token_size", 1.0), 1.0))
	var player: Dictionary = Campaigns.get_player(str(ch.get("player_id", "")))
	if not player.is_empty():
		t["color"] = str(player.get("color", t["color"]))
	t["vision"] = {"enabled": true, "range": maxf(0.0, Store.f(ch.get("vision_range", 0.0))), "darkvision": maxf(0.0, Store.f(ch.get("darkvision", 0.0)))}
	var light: Variant = ch.get("light", {})
	if light is Dictionary and not (light as Dictionary).is_empty() and (Store.f(light.get("bright", 0.0)) > 0.0 or Store.f(light.get("dim", 0.0)) > 0.0):
		t["light"] = (light as Dictionary).duplicate(true)
	t["hp"] = Store.i(ch.get("hp", 0))
	t["hp_max"] = Store.i(ch.get("hp_max", 0))
	t["ac"] = Store.i(ch.get("ac", 0))
	var conds: Array = []
	for c in ch.get("conditions", []):
		conds.append(str(c))
	t["conditions"] = conds
	return t


## First start of a scene: place a token for every active character of the campaign around the
## map's party marker (kind "marker") — only if the map has one and no PC token yet. Without a party
## marker nothing is placed automatically (never next to a monster or a GM note: that would reveal
## them on the TV); the GM places the party (place_party()) or the marker.
func auto_place_pcs() -> Array[Dictionary]:
	var added: Array[Dictionary] = []
	if _map.is_empty():
		return added
	for e in MapLevels.all_tokens(_map):   # levels: PCs on any level count
		if str((e["token"] as Dictionary).get("kind", "")) == "pc":
			return added
	var marker := party_marker()
	if marker.is_empty():
		return added
	return place_party(Store.v2(marker.get("pos")))


## Active characters of the campaign that have no token on the live map yet.
func _missing_party() -> Array[Dictionary]:
	var have := {}
	# levels (wave 7): a character whose token stands on another level is not missing
	if not _map.is_empty():
		for e in MapLevels.all_tokens(_map):
			have[str((e["token"] as Dictionary).get("character_id", ""))] = true
	var out: Array[Dictionary] = []
	for ch: Dictionary in CampaignOps.present_of(str(_scene.get("campaign_id", ""))):
		if not have.has(str(ch["id"])):
			out.append(ch)
	return out


func _missing_party_count() -> int:
	return _missing_party().size() if _running else 0


## Place a token for every active character that is not on the map yet around `anchor` (nearest
## free cells reachable in a straight line first). Returns the new tokens.
func place_party(anchor: Vector2) -> Array[Dictionary]:
	var added: Array[Dictionary] = []
	if not has_map():
		return added
	var chars := _missing_party()
	if chars.is_empty():
		return added
	var occupied: Array = []
	for t in tokens():
		occupied.append(Store.v2((t as Dictionary).get("pos")))
	var segs := MapGeo.wall_segments(_map.get("walls", []), "move", MapGeo.grid_px(_map["grid"]))
	var blocked := func(a: Vector2, b: Vector2) -> bool: return not MapGeo.has_line_of_sight(a, b, segs)
	var spots := placement_positions(anchor, chars.size(), _map["grid"], occupied, blocked, view.get_map_rect())
	for i in chars.size():
		var t := token_from_character(chars[i])
		t["pos"] = Store.arr(spots[i])
		view.add_token(t)
		added.append(t)
		_link_combatant(t)
	mark_dirty()
	tokens_changed.emit()
	return added


## playgap (wave 8, journalgap-fix request): a PC token placed after the character joined the initiative is linked to
## its combatant (same character_id, no live token yet) — HP / conditions of token, sheet and combatant stay one.
func _link_combatant(t: Dictionary) -> void:
	var chid := str(t.get("character_id", ""))
	if chid.is_empty():
		return
	for c in initiative.combatants:
		if str((c as Dictionary).get("character_id", "")) != chid:
			continue
		var tid := str(c.get("token_id", ""))
		if tid.is_empty() or find_token_any(tid).is_empty():
			c["token_id"] = str(t["id"])
			initiative.changed.emit()
		return


## Centre of the party (pc / marker tokens); Vector2.INF if there is none.
func _party_center() -> Vector2:
	var sum := Vector2.ZERO
	var n := 0
	for t in _map.get("tokens", []):
		if str((t as Dictionary).get("kind", "")) in ["pc", "marker"]:
			sum += Store.v2(t.get("pos"))
			n += 1
	return sum / n if n > 0 else Vector2.INF


func tokens() -> Array:
	return _map.get("tokens", []) if not _map.is_empty() else []


func find_token(id: String) -> Dictionary:
	for t in tokens():
		if str((t as Dictionary).get("id", "")) == id:
			return t
	return {}


## levels-fix: a token on ANY level of the live map (find_token() = shown level only); {} if it exists nowhere.
func find_token_any(id: String) -> Dictionary:
	if _map.is_empty() or id.is_empty():
		return {}
	for e in MapLevels.all_tokens(_map):
		if str((e["token"] as Dictionary).get("id", "")) == id:
			return e["token"]
	return {}


## Select ONE token ("" = no token): the token selection becomes just this token; a token clears the selected scene
## pictures (a fresh single selection). wave 12: with a multi-selection the same id collapses it to this one token.
func set_selected(token_id: String) -> void:
	var want := PackedStringArray([token_id]) if not token_id.is_empty() else PackedStringArray()
	if not token_id.is_empty() and items != null:
		items.clear_selection()
	if token_id == selected_token and want == selected_tokens:
		return
	var set_changed := want != selected_tokens
	selected_tokens = want
	if token_id != selected_token:
		selected_token = token_id
		selection_changed.emit(token_id)
	if set_changed:
		selection_set_changed.emit()

# ================================================================ wave 12 (multiselect, N8): the selection set

## Select several tokens. additive: add to the current set (the scene pictures stay selected too); otherwise the
## token set is replaced (pictures stay — clear them yourself for a fresh selection). primary: the token the single-token
## readers see (default: the last id given, else the current primary when it stays selected).
func select_tokens(ids: Array, additive: bool = false, primary: String = "") -> void:
	var out := selected_tokens.duplicate() if additive else PackedStringArray()
	for id: Variant in ids:
		var sid := str(id)
		if not sid.is_empty() and not out.has(sid) and not find_token(sid).is_empty():
			out.append(sid)
	_set_token_set(out, primary)


## ⇧click: a token joins the selection or leaves it. Returns true when it is selected afterwards.
func toggle_token_selected(id: String) -> bool:
	if find_token(id).is_empty():
		return false
	var out := selected_tokens.duplicate()
	var i := out.find(id)
	if i >= 0:
		out.remove_at(i)
		_set_token_set(out, "")
		return false
	out.append(id)
	_set_token_set(out, id)
	return true


func is_token_selected(id: String) -> bool:
	return not id.is_empty() and selected_tokens.has(id)


## Drop tokens from the selection that are not on the shown level any more (level switch, removed, undo).
func prune_token_selection() -> void:
	var out := PackedStringArray()
	for id in selected_tokens:
		if not find_token(id).is_empty():
			out.append(id)
	if out != selected_tokens:
		_set_token_set(out, selected_token if out.has(selected_token) else "")


func _set_token_set(out: PackedStringArray, primary: String) -> void:
	var p := primary
	if p.is_empty() or not out.has(p):
		p = selected_token if out.has(selected_token) else (out[out.size() - 1] if not out.is_empty() else "")
	var set_changed := out != selected_tokens
	selected_tokens = out
	if p != selected_token:
		selected_token = p
		selection_changed.emit(p)
	if set_changed:
		selection_set_changed.emit()


## Nothing selected any more (tokens and scene pictures) — Esc.
func clear_selection() -> void:
	if items != null:
		items.clear_selection()
	_set_token_set(PackedStringArray(), "")


## The whole selection as entries [{kind runtime | token, id}] — scene pictures first, then the tokens (the primary token
## first among them). Only entries that exist on the shown level.
func selection_entries() -> Array:
	var out: Array = []
	if items != null:
		for id in items.selected:
			if not items.find(id).is_empty():
				out.append({"kind": "runtime", "id": id})
	if not selected_token.is_empty() and not find_token(selected_token).is_empty():
		out.append({"kind": "token", "id": selected_token})
	for id in selected_tokens:
		if id != selected_token and not find_token(id).is_empty():
			out.append({"kind": "token", "id": id})
	return out


## How many things are selected (tokens + scene pictures).
func selection_size() -> int:
	return selected_tokens.size() + (items.selected.size() if items != null else 0)


## Is the entry part of a selection of two or more things (a press on it keeps the selection; its menu is the group's)?
func in_multi_selection(kind: String, id: String) -> bool:
	if selection_size() < 2:
		return false
	return is_token_selected(id) if kind == "token" else (kind == "runtime" and items != null and items.is_selected(id))


## Replace the whole selection by entries [{kind runtime | token, id}] (additive: add them). Box select, outliner, squads.
func set_selection(entries: Array, additive: bool = false) -> void:
	var rids: Array = []
	var tids: Array = []
	for e: Variant in entries:
		if not (e is Dictionary):
			continue
		match str((e as Dictionary).get("kind", "")):
			"runtime":
				rids.append(str(e["id"]))
			"token":
				tids.append(str(e["id"]))
	if items != null:
		if additive:
			items.select(rids, true)
		elif rids.is_empty():
			items.clear_selection()
		else:
			items.select(rids)   # (a fresh picture selection clears the tokens; they are set right below)
	select_tokens(tids, additive, str(tids[0]) if not tids.is_empty() and not additive else "")


## Add a token dictionary to the live map.
func add_token(t: Dictionary) -> void:
	if not has_map():
		return
	view.add_token(t)
	mark_dirty()
	tokens_changed.emit()


func remove_token(id: String) -> void:
	if not has_map():
		return
	journal.token_removed(find_token(id))   # playint: session log
	# wave 10 (linking, D13): scene pictures attached to it that inherit "delete" go with it (one undo step for them)
	var doomed: Array = MapAttach.delete_plan(view.attach_pool(), [id]).filter(func(x: String) -> bool: return not items.find(x).is_empty())
	if not doomed.is_empty():
		items.delete(doomed)
	view.remove_token(id)
	var c := initiative.find_by_token(id)
	if not c.is_empty():
		c["token_id"] = ""
	if selected_tokens.has(id):   # multiselect: the removed token leaves the selection set (the primary moves on)
		var rest := selected_tokens.duplicate()
		rest.remove_at(rest.find(id))
		_set_token_set(rest, "")
	mark_dirty()
	tokens_changed.emit()


## Call after mutating a token dictionary (hp, hidden, conditions, size …).
func token_updated(id: String) -> void:
	if not has_map():
		return
	view.update_token(id)
	mark_dirty()
	tokens_changed.emit()


func set_token_hidden(id: String, hidden: bool) -> void:
	var t := find_token(id)
	if t.is_empty():
		return
	t["hidden"] = hidden
	var c := initiative.find_by_token(id)
	if not c.is_empty() and str(c["kind"]) != "pc":
		c["hidden"] = hidden
		_push_overlays()
	token_updated(id)


## Hit points of a token +/- `delta`: through its initiative combatant (mirrors to the token and the
## character sheet), otherwise the linked character sheet and the token directly.
func token_add_hp(id: String, delta: int) -> void:
	var t := find_token(id)
	if t.is_empty() or delta == 0:
		return
	if delta < 0 and PlayDeathRow.hit_while_down(str(t.get("character_id", "")), str(t.get("name", ""))):
		return
	var c := initiative.find_by_token(id)
	if not c.is_empty():
		if delta < 0:
			initiative.damage(str(c["id"]), -delta)
		else:
			initiative.heal(str(c["id"]), delta)
		return
	var before := Store.i(t.get("hp", 0))
	var hp := maxi(0, before + delta)
	if Store.i(t.get("hp_max", 0)) > 0:
		hp = mini(hp, Store.i(t["hp_max"]))
	t["hp"] = hp
	initiative.log_token_hp(id, str(t.get("name", "")), hp - before)
	if hp != before and not _undoing_hp:
		initiative.note_blow({"id": id, "name": str(t.get("name", "")), "hidden": bool(t.get("hidden", false)),
			"kind": "pc" if not str(t.get("character_id", "")).is_empty() else "monster"}, absi(delta) if delta < 0 else hp - before, delta > 0, hp == 0)
	if hp != before and not _undoing_hp:
		initiative.struck.emit({"id": "", "token_id": id, "name": str(t.get("name", "")), "kind": "pc" if not str(t.get("character_id", "")).is_empty() else "monster",
			"hidden": bool(t.get("hidden", false)), "change": hp - before, "down": hp == 0, "dead": hp == 0 and str(t.get("character_id", "")).is_empty()})
	if hp == 0 and before > 0:
		journal.token_dropped(t)   # playint: session log
	var ch: Dictionary = Campaigns.get_character(str(t.get("character_id", "")))
	if not ch.is_empty():
		ch["hp"] = hp
		if hp > 0:
			ch.erase(RemoteApi.DEATH_KEY)
		_dirty_chars[str(ch["id"])] = true
	token_updated(id)


var _undoing_hp := false                 # taking back is no event (GameEvents)


## Take back entry `i` of the changes of hit points (PlayInitiative.hp_log, 0 = the last one).
func undo_hp(i: int = 0) -> bool:
	if i < 0 or i >= initiative.hp_log.size():
		return false
	var e: Dictionary = initiative.hp_log[i]
	if not e.has("token"):
		return initiative.undo_hp(i)
	initiative.hp_log.remove_at(i)
	initiative.record.drop(int(e.get("blow", 0)))
	var id := str(e["token"])
	if find_token(id).is_empty():
		return false
	var kept := initiative.hp_log.duplicate()     # taking back is no change of its own
	_undoing_hp = true
	token_add_hp(id, -int(e["dhp"]))
	_undoing_hp = false
	initiative.hp_log = kept
	tokens_changed.emit()
	return true


## Conditions shown on a token (stable English keys of Model.CONDITIONS).
func token_conditions(id: String) -> Array:
	var c := initiative.find_by_token(id)
	if not c.is_empty():
		var list: Array = (c["conditions"] as Array).duplicate()
		list.erase("Concentration")   # review fix C: the flag is the one truth (PlayInitiative.take_concentration)
		if bool(c["concentration"]):
			list.append("Concentration")
		return list
	var t := find_token(id)
	return (t.get("conditions", []) as Array).duplicate() if t.get("conditions") is Array else []


## Toggle a condition of a token (combatant → token + sheet, else sheet + token). Returns the new state.
func token_toggle_condition(id: String, cond: String) -> bool:
	var t := find_token(id)
	if t.is_empty():
		return false
	var c := initiative.find_by_token(id)
	if not c.is_empty():
		return initiative.toggle_condition(str(c["id"]), cond)
	var list: Array = (t.get("conditions", []) as Array).duplicate() if t.get("conditions") is Array else []
	var on := PlayPanel.toggle_condition_in(list, cond)   # playgap: "Exhaustion" = every level
	t["conditions"] = list
	var ch: Dictionary = Campaigns.get_character(str(t.get("character_id", "")))
	if not ch.is_empty():
		ch["conditions"] = list.duplicate()
		_dirty_chars[str(ch["id"])] = true
	token_updated(id)
	return on


## interact (wave 10): start "Align image" on a scene item ("runtime") or a map object / image (this scene only).
func start_align(kind: String, id: String) -> bool:
	return align_starter.is_valid() and bool(align_starter.call(kind, id))


## Hide a placed object from the players (GM layer) or show it again — runtime state of the scene.
func set_object_hidden(id: String, hidden: bool) -> void:
	if not has_map():
		return
	if view.find_item("object", id).is_empty():
		return
	# interact (wave 10, D2): a per-scene override of the map object (undoable, saved in state.json items.map_over)
	items.set_map_override("object", id, {"gm_only": hidden})
	mark_dirty()
	item_state_changed.emit("object", id)


## Actions of the action menu for a map item (MapView.get_actions; kinds token, object, light,
## sound, wall/door, region, note). Empty while no map runs.
func item_actions(kind: String, id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if has_map():
		out = view.get_actions(kind, id)
	return out


## Run an action of the action menu. Token / object visibility goes through Play (initiative +
## persistence), everything else through MapView.run_action(); the change is saved with the scene
## (state.json "map" = MapView.get_runtime_state()).
func run_item_action(kind: String, id: String, action_id: String, args: Dictionary = {}) -> bool:
	if not has_map():
		return false
	if kind == "token" and action_id in ["hide", "show"]:
		set_token_hidden(id, action_id == "hide")
		item_state_changed.emit(kind, id)
		return true
	if kind == "object" and action_id in ["hide", "show"]:
		set_object_hidden(id, action_id == "hide")
		return true
	return view.run_action(kind, id, action_id, args)


func _on_object_state_changed(kind: String, id: String) -> void:
	if not has_map() or _loading:
		return
	# doors, lights, switches, regions and carried lights change what the party sees
	if kind in ["wall", "door", "light", "object", "region", "token"]:
		mark_fog_dirty()
	else:
		mark_dirty()
	if kind == "token":
		tokens_changed.emit()
	item_state_changed.emit(kind, id)


## Trace images (editor drawing aid) on the GM play map: off by default (setting play_show_traces).
func show_traces() -> bool:
	return bool(App.get_setting("play_show_traces", false))


func set_show_traces(on: bool) -> void:
	App.set_setting("play_show_traces", on)
	if not has_map():
		return
	for t in _map.get("traces", []):
		if t is Dictionary:
			(t as Dictionary)["visible"] = on
			view.update_item("trace", str(t.get("id", "")))


func has_traces() -> bool:
	return has_map() and not (_map.get("traces", []) as Array).is_empty()


## Move a token by whole cells (arrow keys). Respects `check_walls`. Returns false if blocked.
func nudge_token(id: String, cells: Vector2i) -> bool:
	var t := find_token(id)
	if t.is_empty() or bool(t.get("locked", false)):
		return false
	var from := Store.v2(t.get("pos"))
	var to := MapGeo.step_cell(from, cells, view.get_grid())   # interact (D17): hex grids step to the neighbouring hex, iso grids to a neighbouring diamond (wave 11)
	if check_walls and view.is_move_blocked(from, to):
		return false
	view.move_token(id, to, true)
	return true


## Party marker: one vision source for groups that play with physical minis. Creates it if missing.
func place_party_marker(pos: Vector2) -> Dictionary:
	if not has_map():
		return {}
	for t in tokens():
		if str((t as Dictionary).get("kind", "")) == "marker":
			view.move_token(str(t["id"]), pos, true)
			return t
	var m := Model.token(tr("Party"))
	m["kind"] = "marker"
	m["color"] = "#e0a84a"
	m["size"] = 1.0
	m["pos"] = Store.arr(pos)
	m["vision"] = {"enabled": true, "range": maxf(0.0, float(App.get_setting("play_marker_range", 0.0))), "darkvision": maxf(0.0, float(App.get_setting("play_marker_darkvision", 0.0)))}
	var light_r := float(App.get_setting("play_marker_light", 0.0))
	if light_r > 0.0:
		m["light"] = {"bright": light_r, "dim": light_r * 2.0, "color": "#ffd9a0", "anim": {"type": "torch", "speed": 1.0, "intensity": 0.3}}
	add_token(m)
	return m


func party_marker() -> Dictionary:
	for t in tokens():
		if str((t as Dictionary).get("kind", "")) == "marker":
			return t
	return {}


## Spawn the creatures of a scene encounter entry: tokens on the map (hidden until revealed, placed
## around `pos` or on `places`; entry.hp_roll: everyone with rolled hit points) and / or initiative combatants, linked to
## each other. Returns the new combatants.
func spawn_entry(entry: Dictionary, with_tokens: bool, with_initiative: bool, pos: Vector2 = Vector2.INF, hidden: bool = true, places: Array = []) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var count := maxi(1, Store.i(entry.get("count", 1), 1))
	var entry_id := str(entry.get("id", ""))
	var base := str(entry.get("name", tr("Enemy")))
	var new_tokens: Array[Dictionary] = []
	if with_tokens and has_map():
		if pos == Vector2.INF:
			pos = view.get_center()
		var occupied: Array = []
		for t in tokens():
			occupied.append(Store.v2((t as Dictionary).get("pos")))
		var creature: Dictionary = Library.load_doc(str(entry.get("creature_id", ""))) if not str(entry.get("creature_id", "")).is_empty() else {}
		if creature.is_empty() and not str(entry.get("compendium_id", "")).is_empty():
			creature = EnemyDB.creature_doc("cmp:" + str(entry["compendium_id"]))
		var size := maxf(0.5, Store.f(creature.get("token_size", 1.0), 1.0))
		var cref := ("lib:" + str(entry["creature_id"])) if Library.has_item(str(entry.get("creature_id", ""))) \
			else (("cmp:" + str(entry["compendium_id"])) if not str(entry.get("compendium_id", "")).is_empty() else "")
		var art := TokenArt.of_ref(cref)   # token art (A3): the type's token, else its portrait's round crop
		var spots: Array = places if places.size() >= count else placement_positions(pos, count, _map["grid"], occupied, Callable(), view.get_map_rect(), size)
		for i in count:
			var t := Model.token(_unique_token_name(base, count > 1))
			t["kind"] = "monster"
			t["disposition"] = "hostile"
			t["color"] = "#b3423a"
			t["creature_id"] = str(entry.get("creature_id", ""))
			TokenArt.apply(t, art)
			t["size"] = size
			t["hidden"] = hidden
			t["vision"] = {"enabled": false, "range": 0.0, "darkvision": Store.f(creature.get("darkvision", 0.0))}
			t["hp"] = Store.i(entry.get("hp", 0))
			t["hp_max"] = Store.i(entry.get("hp", 0))
			t["ac"] = Store.i(entry.get("ac", 0))
			t["pos"] = Store.arr(spots[i])
			t["entry_id"] = entry_id
			t["compendium_id"] = str(entry.get("compendium_id", ""))   # playgap: save bonus of compendium monsters
			if bool(entry.get("hp_roll", false)):
				var rolled := PlayFlowStart.roll_hp(t)
				if rolled > 0:
					t["hp"] = rolled
					t["hp_max"] = rolled
			view.add_token(t)
			new_tokens.append(t)
		PlayRecentFigures.note_entry(entry)
	if with_initiative:
		# link to tokens of this entry that have no combatant yet (new ones or placed earlier)
		var free_tokens: Array[Dictionary] = []
		for t in tokens():
			if str((t as Dictionary).get("entry_id", "")) == entry_id and not entry_id.is_empty() and initiative.find_by_token(str(t["id"])).is_empty():
				free_tokens.append(t)
		var need := free_tokens.size() if not free_tokens.is_empty() else count
		if need > 0:
			var e2 := entry.duplicate()
			e2["count"] = need
			out = initiative.add_encounter_entry(e2, true, bool(App.get_setting("play_group_init", false)))
			for i in out.size():
				if i < free_tokens.size():
					var tk := free_tokens[i]
					out[i]["token_id"] = str(tk["id"])
					out[i]["name"] = str(tk["name"])
					out[i]["hidden"] = bool(tk.get("hidden", false))
					if Store.i(tk.get("hp_max", 0)) > 0:       # the figure's own (rolled, or hurt before the fight)
						out[i]["hp"] = Store.i(tk.get("hp", 0))
						out[i]["hp_max"] = Store.i(tk["hp_max"])
			initiative.changed.emit()
	mark_dirty()
	tokens_changed.emit()
	return out


## Where a random encounter appears by default: the party marker, else the party's centre, else the
## centre of the GM view.
func encounter_anchor() -> Vector2:
	var m := party_marker()
	if not m.is_empty():
		return Store.v2(m.get("pos"))
	var c := _party_center()
	if c != Vector2.INF:
		return c
	return view.get_center() if view != null else Vector2.ZERO


## A spot a few cells away from the party (reachable in a straight line, inside the map), so a
## random encounter "near the party" does not land on top of it.
func _encounter_spot(party: Vector2) -> Vector2:
	var cell := view.get_cell_px()
	var segs := view.wall_segments("move")
	var rect := view.get_map_rect().grow(-cell)
	var grid := view.get_grid()
	for dist in [4.0, 3.0, 5.0, 2.0]:
		for i in 8:
			# wave 11 (KEY iso): the ring lies on the floor (ground plane; identity off iso)
			var p := view.snap_center(MapGeo.from_ground(MapGeo.to_ground(party, grid) + Vector2.RIGHT.rotated(TAU * i / 8.0) * cell * dist, grid))
			if rect.has_point(p) and MapGeo.has_line_of_sight(party, p, segs):
				return p
	return party


## Spawn a generated encounter (EncounterDialog result: Model.encounter_entry() dictionaries):
## tokens around `pos` (Vector2.INF = encounter_anchor()), hidden from the players unless
## `hidden` is false, and optionally added to the initiative. Returns the number of creatures.
func spawn_encounter(entries: Array, pos: Vector2 = Vector2.INF, with_initiative: bool = true, hidden: bool = true) -> int:
	var n := 0
	if entries.is_empty() or not _running:
		return 0
	if pos == Vector2.INF and has_map():
		pos = _encounter_spot(encounter_anchor())
	journal.encounter(entries, true, hidden and has_map())   # playint(-fix): session log "Encounter rolled: …", GM only when placed hidden
	for e in entries:
		if not (e is Dictionary):
			continue
		var entry: Dictionary = (e as Dictionary).duplicate(true)
		if str(entry.get("id", "")).is_empty():
			entry["id"] = Store.new_id()
		var before := tokens().size()
		var cs := spawn_entry(entry, has_map(), with_initiative, pos, hidden)
		n += maxi(cs.size(), tokens().size() - before)
	return n


func _unique_token_name(base: String, numbered: bool) -> String:
	var names := {}
	for t in tokens():
		names[str((t as Dictionary).get("name", ""))] = true
	for c in initiative.combatants:
		names[str(c["name"])] = true
	if not numbered and not names.has(base):
		return base
	var n := 1
	while names.has("%s %d" % [base, n]):
		n += 1
	return "%s %d" % [base, n]


## The id of a character's token on any level of the running map ("" = none).
func token_of_character(character_id: String) -> String:
	if character_id.is_empty():
		return ""
	for e in MapLevels.all_tokens(_map):   # levels-fix: the PC's token may stand on another level
		var t: Dictionary = e["token"]
		if str(t.get("character_id", "")) == character_id:
			return str(t["id"])
	return ""


## Add the campaign's active characters to the initiative (linked to their tokens).
func add_party_to_initiative(roll: bool = true) -> void:
	for ch: Dictionary in CampaignOps.present_of(str(_scene.get("campaign_id", ""))):
		var c := initiative.add_character(ch, -100.0 if roll else 0.0)
		if not roll:
			c["rolled"] = false
		for e in MapLevels.all_tokens(_map):   # levels-fix: the PC's token may stand on another level
			var t: Dictionary = e["token"]
			if str(t.get("character_id", "")) == str(ch["id"]):
				c["token_id"] = str(t["id"])
	initiative.changed.emit()


func _on_token_moved(id: String, from: Vector2, to: Vector2) -> void:
	mark_dirty()
	flow.on_token_moved(id, from, to)   # scene editor P7: a figure entering an area of the scene's triggers


## Token art (A3): tokens without a hand-picked picture (art_own) take their character's / NPC's / enemy type's art again
## (TokenArt). kind / id = only the tokens that follow that source ("" = every token). Returns the ids that changed.
func refresh_token_art(kind: String = "", id: String = "") -> Array:
	var out: Array = []
	if _map.is_empty() or view == null:
		return out
	var shown := MapLevels.active_id(_map)
	for e in MapLevels.all_tokens(_map):
		var t: Dictionary = e["token"]
		if not kind.is_empty() and not TokenArt.follows(t, kind, id):
			continue
		if TokenArt.resolve_token(t):
			out.append(str(t.get("id", "")))
			if str(e["level"]) == shown:
				view.update_token(str(t["id"]))
			else:
				tv_level.token_changed(str(t["id"]))   # the TV may show that level right now
	return out


## A character's / NPC's / enemy type's art changed (TokenArt.hub()): the running scene's tokens follow live.
func _on_token_art_source(kind: String, id: String) -> void:
	if not _running or _loading:
		return
	history.settle()
	if not refresh_token_art(kind, id).is_empty():
		mark_dirty()
		history.rebase()


## PC tokens mirror hp / conditions of their character sheets.
func _sync_pc_tokens() -> void:
	if _map.is_empty() or view == null:
		return
	var shown := MapLevels.active_id(_map)
	for e in MapLevels.all_tokens(_map):   # levels-fix: PC tokens on every level mirror their sheets
		var t: Dictionary = e["token"]
		var cid := str(t.get("character_id", ""))
		if cid.is_empty():
			continue
		var ch: Dictionary = Campaigns.get_character(cid)
		if ch.is_empty():
			continue
		var conds: Array = []
		for c in ch.get("conditions", []):
			conds.append(str(c))
		if Store.i(t.get("hp", 0)) != Store.i(ch.get("hp", 0)) or Store.i(t.get("hp_max", 0)) != Store.i(ch.get("hp_max", 0)) or t.get("conditions", []) != conds:
			t["hp"] = Store.i(ch.get("hp", 0))
			t["hp_max"] = Store.i(ch.get("hp_max", 0))
			t["conditions"] = conds
			if str(e["level"]) == shown:
				view.update_token(str(t["id"]))
			else:
				tv_level.token_changed(str(t["id"]))   # playgap: the TV may show that level right now


func _on_initiative_changed() -> void:
	# mirror hp / conditions to linked tokens and character sheets
	for c in initiative.combatants:
		var conds: Array = (c["conditions"] as Array).duplicate()
		conds.erase("Concentration")   # review fix C: the flag is the one truth (PlayInitiative.take_concentration)
		if bool(c["concentration"]):
			conds.append("Concentration")
		var tid := str(c["token_id"])
		if not tid.is_empty() and not _map.is_empty():
			# levels-fix: the token may stand on a level that is not shown (peek, stairs, follow party): write into
			# that level's data; the link is cleared only when the token exists on no level
			var t := find_token(tid)
			var on_shown := not t.is_empty()
			if not on_shown:
				t = find_token_any(tid)
			if t.is_empty():
				c["token_id"] = ""
			elif Store.i(t.get("hp", 0)) != Store.i(c["hp"]) or Store.i(t.get("hp_max", 0)) != Store.i(c["hp_max"]) or not _same_conditions(t.get("conditions", []), conds):
				t["hp"] = Store.i(c["hp"])
				t["hp_max"] = Store.i(c["hp_max"])
				t["conditions"] = conds
				if on_shown:
					view.update_token(tid)
				else:
					tv_level.token_changed(tid)   # playgap: the TV may show the token's level during a GM peek
		var chid := str(c["character_id"])
		if not chid.is_empty():
			var ch: Dictionary = Campaigns.get_character(chid)
			if not ch.is_empty():
				# review fix C: the sheet's Concentration chip mirrors the flag (it was left out before, so a sheet entry
				# could never be switched off in Play)
				if Store.i(ch.get("hp", 0)) != Store.i(c["hp"]) or Store.i(ch.get("hp_temp", 0)) != Store.i(c["hp_temp"]) or not _same_conditions(ch.get("conditions", []), conds):
					ch["hp"] = Store.i(c["hp"])
					ch["hp_temp"] = Store.i(c["hp_temp"])
					ch["conditions"] = conds.duplicate()
					if Store.i(ch["hp"]) > 0:
						ch.erase(RemoteApi.DEATH_KEY)      # back on its feet: the death saves are over
					_dirty_chars[chid] = true
	mark_dirty()
	_push_overlays()
	journal.on_initiative_changed()   # playint: combat start / end, defeated, down → session log
	flow.on_initiative_changed()      # scene editor P7: combat starts / ends, rounds → the scene's triggers
	initiative_changed.emit()

# ================================================================ fog / light / environment

func set_fog_enabled(on: bool) -> void:
	if has_map():
		view.set_fog_enabled(on)
		tv_level.fog_settings_changed()   # playgap: the fog settings are shared by every level
		mark_fog_dirty()
		state_changed.emit()


func set_fog_mode(mode: String) -> void:
	if has_map():
		view.set_fog_mode(mode)
		tv_level.fog_settings_changed()
		mark_fog_dirty()
		state_changed.emit()


func fog_reveal_all() -> void:
	if has_map():
		view.fog_reveal_all()
		mark_fog_dirty()


func fog_reset() -> void:
	if has_map():
		view.fog_reset()
		mark_fog_dirty()


## remote (wave 7, additive API for the tablet remote): reveal / hide a circle of `radius_cells` grid cells
## around a map position (same as one dab of the fog brush tool). Emits fog_edited.
func remote_fog_circle(map_pos: Vector2, radius_cells: float, reveal: bool = true) -> void:
	if not has_map():
		return
	reveal_cells(map_pos, radius_cells, reveal)
	fog_edited.emit()


## wave 11 (KEY iso): reveal / hide `radius_cells` grid cells around a map position — one fog brush dab on square / hex
## maps (as before), the same circle ON THE FLOOR on iso maps (MapGeo.ground_circle: a 2:1 ellipse). Map menu
## "Reveal here (3 cells)" and the phones' fog circle use it.
func reveal_cells(map_pos: Vector2, radius_cells: float, reveal: bool = true) -> void:
	if not has_map():
		return
	var r := maxf(0.25, radius_cells) * view.get_cell_px()
	var grid := view.get_grid()
	if MapGeo.grid_type(grid) == "iso":
		var poly := MapGeo.ground_circle(map_pos, r, grid, 48)
		if reveal:
			view.fog_reveal_polygon(poly)
		else:
			view.fog_hide_polygon(poly)
	else:
		view.fog_brush(map_pos, map_pos, r, reveal)
	mark_fog_dirty()


## Line of sight on/off. Off: walls stop blocking the party's sight (light shadows stay).
func set_los(on: bool) -> void:
	if on == los or _map.is_empty():
		los = on
		return
	los = on
	# playgap-fix: the walls of EVERY level (a level switch / the TV's own level during a GM peek render the other
	# levels' walls; before, only the shown level was patched and restored, so the party's level stayed see-through on
	# the TV after LOS came back on during a peek). Backup per level: {level id: {wall id: sight}}; the wall
	# dictionaries are shared with the TV level's view (PlayTvLevel.build_doc), so patching them in place reaches it.
	var active := MapLevels.active_id(_map)
	var ids_by_level: Dictionary = {}
	for lid in MapLevels.ids(_map):
		var walls: Variant = MapLevels.data_of(_map, lid).get("walls", [])
		if not (walls is Array):
			continue
		var backup: Dictionary = _los_backup.get(lid, {})
		var ids: Array = []
		for w in walls:
			if not (w is Dictionary):
				continue
			var id := str((w as Dictionary).get("id", ""))
			if on:
				if backup.has(id):
					w["sight"] = backup[id]
					ids.append(id)
			else:
				backup[id] = w.get("sight", Model.SENSE_NORMAL)
				w["sight"] = Model.SENSE_NONE
				ids.append(id)
		if not on:
			_los_backup[lid] = backup
		ids_by_level[lid] = ids
	if on:
		_los_backup.clear()
	view.update_items("wall", ids_by_level.get(active, []))
	if tv_level != null and tv_level.is_active() and ids_by_level.has(tv_level.level_id):
		tv_level.view.update_items("wall", ids_by_level[tv_level.level_id])
	mark_fog_dirty()
	state_changed.emit()


func darkness() -> float:
	return Store.f((_map.get("environment", {}) as Dictionary).get("darkness", 0.0)) if not _map.is_empty() else 0.0


func set_darkness(v: float) -> void:
	if not has_map():
		return
	if sky.follows_daylight():
		# playint: the time of day sets the light; the slider is the level's minimum darkness
		sky.set_base_darkness(v)
		mark_dirty()
		return
	_map["environment"]["darkness"] = clampf(v, 0.0, 1.0)
	view.update_environment()
	mark_dirty()


func set_global_light(on: bool) -> void:
	if not has_map():
		return
	_map["environment"]["global_light"] = on
	view.update_environment()
	mark_fog_dirty()
	state_changed.emit()


func apply_env_preset(key: String) -> void:
	if not has_map() or not ENV_PRESETS.has(key):
		return
	var p: Array = ENV_PRESETS[key]
	sky.clear_daylight_for_preset()   # playint: a preset replaces the calendar's time of day
	_map["environment"]["darkness"] = p[1]
	_map["environment"]["ambient"] = p[2]
	_map["environment"]["global_light"] = p[3]
	view.update_environment()
	mark_fog_dirty()
	state_changed.emit()


func toggle_light(light_id: String) -> bool:
	if not has_map():
		return false
	var l := view.find_item("light", light_id)
	if l.is_empty():
		return false
	var on := not bool(l.get("enabled", true))
	view.set_light_enabled(light_id, on)
	mark_fog_dirty()
	return on


func toggle_door(wall_id: String, lock: bool = false) -> int:
	if not has_map():
		return 0
	if lock:
		var st := view.get_door_state(wall_id)
		view.set_door_state(wall_id, Model.DOOR_CLOSED if st == Model.DOOR_LOCKED else Model.DOOR_LOCKED)
	else:
		view.toggle_door(wall_id, true)
	mark_fog_dirty()
	return view.get_door_state(wall_id)


## Positional map sounds master toggle.
func set_map_sounds(on: bool) -> void:
	App.set_setting("play_map_sounds", on)
	if view != null and has_map():
		# playgap: during a GM peek the room hears the party level (the TV level's view), not the GM's level
		view.audio_active = on and not PlayLevels.is_peeking()
		tv_level.set_audio_active(on)


func set_fx(key: String, value: Variant) -> void:
	fx[key] = value
	if window != null:
		window.fx.set_state(weather.old_fx(fx))
	mark_dirty()
	tv_changed.emit()


## Called by PlayWeather when the map weather begins or ends: the old screen effects and the calendar's light follow.
func weather_changed() -> void:
	if window != null:
		window.fx.set_state(weather.old_fx(fx))
	sky.apply_light()
	sky.push_window()
	sky._recheck_heard_deferred()
	sky.changed.emit()
	tv_changed.emit()


func flash_lightning() -> void:
	if weather.covers():
		weather.flash()
	elif window != null:
		window.fx.flash_now()
	lightning_flashed.emit()

# ================================================================ player display

func screen_count() -> int:
	return 1 if App.is_headless() else DisplayServer.get_screen_count()


## [{index, size: Vector2i, label, main: bool}]
func screens() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if App.is_headless():
		out.append({"index": 0, "size": Vector2i(1920, 1080), "label": tr("Display %d · %d × %d") % [1, 1920, 1080], "main": true})
		return out
	var main := DisplayServer.window_get_current_screen()
	for i in DisplayServer.get_screen_count():
		var s := DisplayServer.screen_get_size(i)
		var label := tr("Display %d · %d × %d") % [i + 1, s.x, s.y]
		var hz := DisplayServer.screen_get_refresh_rate(i)
		if hz > 1.0:
			label += " · %d Hz" % int(round(hz))
		if i == main:
			label = tr("%s (this screen)") % label
		out.append({"index": i, "size": s, "label": label, "main": i == main})
	return out


## Chosen display index (remembered). Default: the first display that is not the app's own.
func chosen_screen() -> int:
	var n := screen_count()
	var saved := int(App.get_setting("play_screen", -1))
	if saved >= 0 and saved < n:
		return saved
	if not App.is_headless():
		var main := DisplayServer.window_get_current_screen()
		for i in n:
			if i != main:
				return i
	return 0


func set_chosen_screen(index: int) -> void:
	App.set_setting("play_screen", index)
	if window != null and not _win_mode == "preview":
		reopen_player_window()
	tv_changed.emit()


## "exclusive" | "fullscreen" | "window". Default: exclusive on a second display, window otherwise.
func window_mode() -> String:
	var m := str(App.get_setting("play_window_mode", ""))
	if m in ["exclusive", "fullscreen", "window"]:
		return m
	if App.is_headless():
		return "window"
	return "exclusive" if chosen_screen() != DisplayServer.window_get_current_screen() else "window"


func set_window_mode(mode: String) -> void:
	App.set_setting("play_window_mode", mode)
	if window != null:
		reopen_player_window()


func screen_size(index: int = -1) -> Vector2i:
	if App.is_headless():
		return Vector2i(1920, 1080)
	if index < 0:
		index = chosen_screen()
	return DisplayServer.screen_get_size(clampi(index, 0, DisplayServer.get_screen_count() - 1))


func profile_key() -> String:
	var i := chosen_screen()
	return PlayCalibration.profile_key(i, screen_size(i))


func profile() -> Dictionary:
	var s := screen_size()
	return PlayCalibration.load_profile(profile_key(), s)


func save_profile(p: Dictionary) -> void:
	PlayCalibration.save_profile(profile_key(), p)
	apply_tv()
	if _calibrating:
		set_calibration_screen(true)


## Inner resolution of the players' map on the chosen display, as the GM chose it: 0 = automatic (the panel's own
## pixels), else the factor per axis (PlayRenderScale). Kept per display, like the calibration.
func tv_render_choice() -> float:
	return PlayRenderScale.load_choice(profile_key())


func set_tv_render_choice(choice: float) -> void:
	choice = PlayRenderScale.clean(choice)
	if is_equal_approx(choice, tv_render_choice()):
		return
	PlayRenderScale.save_choice(profile_key(), choice)
	_apply_render_scale()
	tv_changed.emit()


## The factor that choice means: on the screen the open window stands on, else on the chosen display.
func tv_render_scale() -> float:
	return PlayRenderScale.resolve(tv_render_choice(), PlayRenderScale.panel_ratio(_render_screen()))


## Pixels the players' map is rendered in (the open window's, else what the chosen display would get).
func tv_render_size() -> Vector2i:
	if window != null:
		return window.rest_render_size()      # at rest: never the coarse size of a movement ("coarser while moving")
	return PlayRenderScale.size_for(tv_logical_size(), tv_render_scale())


func _render_screen() -> int:
	if window != null and not App.is_headless():
		return window.current_screen
	return chosen_screen()


## Hand the display's factor to the window. Only the picture's pixels change: what the players see of the map, the
## physical scale and the saved scene stay as they are.
func _apply_render_scale(w: PlayWindow = null, screen: int = -1) -> void:
	if w == null:
		w = window
	if w == null:
		return
	var choice := tv_render_choice()
	var ratio := PlayRenderScale.panel_ratio(screen if screen >= 0 else _render_screen())
	w.set_display_scale(PlayRenderScale.resolve(choice, ratio), choice == PlayRenderScale.AUTO and ratio < 1.0)


## Open / close the player window, filling the configured display.
func open_player_window() -> void:
	_open_window(Vector2i.ZERO)


## Windowed preview of the player display (single-monitor setups, tests). size in pixels.
func open_player_preview(size: Vector2i = Vector2i(1280, 720)) -> void:
	_open_window(size)


func _open_window(preview_size: Vector2i) -> void:
	if App.is_headless() or window != null:
		return
	_ensure_view()
	var n := DisplayServer.get_screen_count()
	_win_screen = clampi(chosen_screen(), 0, n - 1)
	_win_mode = "preview" if preview_size != Vector2i.ZERO else window_mode()
	var w := PlayWindow.new()
	w.visible = false
	var spos := DisplayServer.screen_get_position(_win_screen)
	var ssize := DisplayServer.screen_get_size(_win_screen)
	if _win_mode == "preview" or _win_mode == "window":
		var sz := preview_size if preview_size != Vector2i.ZERO else Vector2i(mini(ssize.x - 80, UI.s(960)), mini(ssize.y - 120, UI.s(540)))
		if _win_mode == "preview":
			_win_screen = DisplayServer.window_get_current_screen()
			spos = DisplayServer.screen_get_position(_win_screen)
			ssize = DisplayServer.screen_get_size(_win_screen)
		w.size = sz
		w.position = spos + (ssize - sz) / 2
		w.borderless = false
	else:
		# not borderless: macOS hides a borderless window that covers its screen as soon as the app loses the focus,
		# and the players would look at a black screen (tests/tv_focus_drive.gd)
		w.borderless = false
		w.position = spos
		w.size = ssize
	w.initial_position = Window.WINDOW_INITIAL_POSITION_ABSOLUTE
	w.rotation_deg = posmod(Store.i(tv["rotation"]), 360) / 90 * 90   # known before the first layout: the picture is sized once
	_apply_render_scale(w, _win_screen)                               # and in the pixels of this display
	GfxSettings.adopt_window(w)                                       # the display's values of Settings → Graphics & performance
	_tv_quiet += 1        # everything below tells the listeners once, at the end
	add_child(w)
	window = w
	w.current_screen = _win_screen
	# fullscreen from the start: shown as a window first and switched afterwards, the system resizes it a second time
	if _win_mode == "exclusive":
		w.mode = Window.MODE_EXCLUSIVE_FULLSCREEN
	elif _win_mode == "fullscreen":
		w.mode = Window.MODE_FULLSCREEN
	presentation.attach(w)
	w.show()
	_pace_window(w)
	_wire_window(w)
	w.close_requested.connect(_on_window_close_requested)
	w.size_changed.connect(_on_window_resized)
	w.attach(PlayLevels.tv_view(), has_map())   # playgap: during a GM peek the party's level (live)
	w.fx.set_state(weather.old_fx(fx))
	weather.bind_window(w)
	apply_tv()
	_push_overlays()
	_push_handout()
	sky.push_window()   # playint: calendar weather of an outdoor level
	w.set_frozen(false)
	tv["freeze"] = false
	tv_qr = false
	if not _tv_holds.is_empty():
		# fitplay (wave 11, M7): a tool holds the TV (an alignment runs): freeze it once its first picture is drawn
		if App.is_headless():
			_apply_window_frozen()
		elif not RenderingServer.frame_post_draw.is_connected(_apply_window_frozen):
			RenderingServer.frame_post_draw.connect(_apply_window_frozen, CONNECT_ONE_SHOT)
	PlayLevels.on_window_opened()   # levels-fix / playgap: attached to the level the players see
	_watch_timer.start()
	_refresh_video()
	# keep the keyboard on the GM window
	get_tree().root.grab_focus.call_deferred()
	PlayMonitor.follow_display()
	_tv_quiet -= 1
	state_changed.emit()
	tv_changed.emit()


func close_player_window() -> void:
	if window == null:
		return
	_watch_timer.stop()
	var w := window
	window = null
	if _calibrating:
		calibration_screen_changed.emit.call_deferred(false)   # remotegap-fix
	_calibrating = false
	tv["freeze"] = false
	tv_qr = false
	w.detach()
	w.hide()
	w.queue_free()
	weather.refresh()
	_refresh_video()
	state_changed.emit()
	tv_changed.emit()


func reopen_player_window() -> void:
	if window == null:
		return
	var preview := _win_mode == "preview"
	var sz := window.size
	close_player_window()
	if preview:
		open_player_preview(sz)
	else:
		open_player_window()


func is_player_window_open() -> bool:
	return window != null


func is_preview_window() -> bool:
	return window != null and (_win_mode == "preview" or _win_mode == "window")


func _on_window_close_requested() -> void:
	if window == null:
		return
	close_player_window()
	App.toast(tr("The player window was closed."), "info")


## The system resizes a window in many small steps (going fullscreen above all): the camera follows once per frame.
func _on_window_resized() -> void:
	if _resize_queued:
		return
	_resize_queued = true
	(func() -> void:
		_resize_queued = false
		if window == null:
			return
		apply_tv()
		if _calibrating:
			set_calibration_screen(true)).call_deferred()


## With the signals of the map itself (PlayWindow.attach): after these the players' map picture is drawn anew. The
## display asks is_picture_moving for every frame: a drag, a stroke or a walking figure moves nodes without telling.
## (Moves of the players' camera need no signal from here: the camera tells the window itself.)
func _wire_window(w: PlayWindow) -> void:
	for s: Signal in [state_changed, scene_changed, tokens_changed, item_state_changed, fog_edited, map_reloaded, map_picture_changed,
			tv_changed, items.changed, Library.item_changed]:
		s.connect(w.world_changed)
	w.moves = is_picture_moving


## Pings, the pointer and the players' measurement live on the shared layer and tell nobody when they draw themselves
## anew, hide or end: each of these is a new picture for the player display.
func _watch_shared(n: Node) -> void:
	var item := n as CanvasItem
	if item == null:
		return
	for s: Signal in [item.draw, item.visibility_changed, item.tree_exited]:
		if not s.is_connected(_shared_changed):
			s.connect(_shared_changed)
	_shared_changed()


func _shared_changed() -> void:
	if window != null:
		window.world_changed()


## The main window alone waits for its screen's refresh: a slower TV would hold up the GM's view as well. While the main
## window is not drawn (minimized, fully covered, on another Space) nothing else sets the pace, so the player display does.
func _pace_window(w: PlayWindow) -> void:
	var mode := pace_mode(get_tree().root.mode == Window.MODE_MINIMIZED, DisplayServer.window_can_draw(DisplayServer.MAIN_WINDOW_ID))
	if DisplayServer.window_get_vsync_mode(w.get_window_id()) != mode:
		DisplayServer.window_set_vsync_mode(mode, w.get_window_id())


static func pace_mode(main_minimized: bool, main_draws: bool) -> DisplayServer.VSyncMode:
	return DisplayServer.VSYNC_ENABLED if main_minimized or not main_draws else DisplayServer.VSYNC_DISABLED


## The main window came to the front or lost the focus: sooner than the watch timer.
func _on_main_focus() -> void:
	if window != null:
		_pace_window(window)


func _watch_window() -> void:
	if window == null:
		_watch_timer.stop()
		return
	_pace_window(window)
	_apply_render_scale()         # a window moved to another screen has that panel's pixels
	if _win_mode == "preview":
		return
	if DisplayServer.get_screen_count() <= _win_screen or not window.visible:
		close_player_window()
		App.toast(tr("The players' display is no longer connected – the player window was closed."), "warning")


## Size of the (rotated) player screen in px — the open window, or the chosen display.
func tv_logical_size() -> Vector2:
	var s := Vector2(screen_size())
	if window != null:
		return window.logical_size()
	return Vector2(s.y, s.x) if Store.i(tv["rotation"]) % 180 != 0 else s


## Framebuffer width used for the physical scale: the display's width (fullscreen fills it).
func _physical_px_width() -> float:
	if window != null and _win_mode in ["exclusive", "fullscreen"]:
		return float(window.size.x)
	return float(screen_size(_win_screen if window != null else -1).x)


## mapprops (wave 7): framebuffer width the physical scale is computed for (public, see PlayTvScale).
func physical_px_width() -> float:
	return _physical_px_width()


## Locked zoom of the "Physical 1:1" mode for the current display profile and map grid.
func physical_zoom() -> float:
	# playgap: the grid of the level the TV shows (a GM peek may show another level with its own cell size)
	var gp: float = MapGeo.grid_px(_tv_grid()) if not _map.is_empty() else 100.0
	return PlayCalibration.profile_zoom(profile(), _physical_px_width(), gp)


func _tv_grid() -> Dictionary:
	var lid := PlayLevels.tv_level()
	if lid.is_empty() or lid == MapLevels.active_id(_map):
		return _map["grid"]
	var g: Variant = MapLevels.data_of(_map, lid).get("grid")
	return g if g is Dictionary else _map["grid"]


## Zoom of the player camera for the current mode.
func tv_zoom() -> float:
	var l := tv_logical_size()
	match str(tv["mode"]):
		"fit":
			var ms := view.get_map_size() if view != null else Vector2(1920, 1080)
			return minf(l.x / maxf(1.0, ms.x), l.y / maxf(1.0, ms.y))
		"follow":
			if is_follow_held():
				return clampf(Store.f(_follow_hold.get("zoom", 0.5), 0.5), 0.01, 16.0)
			return _follow_zoom()
		"free":
			return clampf(Store.f(tv["zoom"], 0.5), 0.01, 16.0)
	return physical_zoom()


func tv_center() -> Vector2:
	match str(tv["mode"]):
		"fit":
			return view.get_map_rect().get_center() if view != null else Vector2.ZERO
		"follow":
			if is_follow_held():
				return Store.v2(_follow_hold.get("center"), Vector2.ZERO)
			return view.get_center() if view != null else Vector2.ZERO
	return Store.v2(tv["center"])


## Zoom that shows the players what the GM view shows ("Follow GM view").
func _follow_zoom() -> float:
	var l := tv_logical_size()
	var r := view.get_view_rect() if view != null else Rect2(0, 0, 1920, 1080)
	return minf(l.x / maxf(1.0, r.size.x), l.y / maxf(1.0, r.size.y))


## playgap-fix: "Follow GM view" does not follow the GM while the GM peeks at another level — the TV shows the party's
## level (PlayTvLevel), so following the GM's camera there panned the players' picture away from the party. The TV
## holds the view it had when the peek began (or when "Follow" was chosen during the peek) until the peek ends.
func is_follow_held() -> bool:
	return str(tv["mode"]) == "follow" and not _follow_hold.is_empty() and PlayLevels.is_peeking()


## PlayLevels: a peek begins — remember what the players see now (kept when already held, e.g. across a live reload).
func hold_follow_view() -> void:
	if not _follow_hold.is_empty() or not has_map():
		return
	_follow_hold = {"center": Store.arr(tv_center()), "zoom": tv_zoom()}


## PlayLevels: the peek ended — "Follow GM view" follows the GM again.
func release_follow_view() -> void:
	if _follow_hold.is_empty():
		return
	_follow_hold = {}
	if str(tv["mode"]) == "follow":
		apply_tv(true)


## Map rect the players see (also valid while the window is closed — planned view).
func tv_view_rect() -> Rect2:
	if not has_map():
		return Rect2()
	var s := tv_logical_size() / tv_zoom()
	return Rect2(tv_center() - s * 0.5, s)


## Push mode / center / zoom to the player camera. status false: nothing but the players' view changed (a step of
## "Follow GM view", a view sent in the same mode): tv_view_changed is told instead of tv_changed.
func apply_tv(smooth: bool = false, status: bool = true) -> void:
	if window != null and has_map() and not _calibrating:
		window.set_view(tv_center(), tv_zoom(), smooth and bool(tv["smooth"]))
	if _tv_quiet == 0:
		if status:
			tv_changed.emit()
		else:
			tv_view_changed.emit()


func set_tv_mode(mode: String) -> void:
	if mode == tv["mode"]:
		return
	if mode == "follow" and PlayLevels.is_peeking():
		# playgap-fix: chosen during a GM peek — the TV keeps what the players see now until the peek ends
		_follow_hold = {"center": Store.arr(tv_center()), "zoom": tv_zoom()}
	if mode == "free" or mode == "physical":
		# start from what the players currently see
		var c := tv_center()
		var z := tv_zoom()
		tv["center"] = Store.arr(c)
		if mode == "free":
			tv["zoom"] = z
	tv["mode"] = mode
	apply_tv(true)
	mark_dirty()


## "Send TV view here": centre the players' view on a map position (physical / free modes;
## other modes switch to physical first).
func send_tv_view(center: Vector2, smooth: bool = true) -> void:
	if not has_map():
		return
	var switched := str(tv["mode"]) in ["fit", "follow"]
	if switched:
		tv["mode"] = "physical"
	tv["center"] = Store.arr(center)
	apply_tv(smooth, switched)
	mark_dirty()


func set_tv_zoom(zoom: float) -> void:
	tv["zoom"] = clampf(zoom, 0.01, 16.0)
	if str(tv["mode"]) == "free":
		apply_tv()
		mark_dirty()


func set_tv_rotation(deg: int) -> void:
	tv["rotation"] = posmod(deg, 360) / 90 * 90
	if window != null:
		window.set_rotation_deg(Store.i(tv["rotation"]))
	_save_tv_settings()
	apply_tv()


func set_tv_option(key: String, on: bool) -> void:
	tv[key] = on
	_save_tv_settings()
	_push_overlays()
	tv_changed.emit()


func _save_tv_settings() -> void:
	App.set_setting("play_tv", {"rotation": tv["rotation"], "smooth": tv["smooth"], "ping_pan": tv["ping_pan"], "show_initiative": tv["show_initiative"], "show_banner": tv["show_banner"]})


func set_blackout(on: bool, text: String = "") -> void:
	tv["blackout"] = on
	tv["blackout_text"] = text
	_push_overlays()
	tv_changed.emit()


func set_freeze(on: bool) -> void:
	tv["freeze"] = on and window != null
	# playgap (wave 8): a GM peek no longer holds the TV (it shows the party's level live, PlayTvLevel) — only the
	# GM's own Freeze does (fitplay: and a tool's hold, set_tv_hold)
	_apply_window_frozen()
	tv_changed.emit()


## fitplay (wave 11, M7): hold the player display frozen for a tool (key, e.g. "fit") — the GM's own Freeze (tv.freeze,
## the F key / button / remote) is not touched: the TV is frozen while either is on. Ending the last hold restores the
## GM's state exactly (frozen with the GM's picture, or live again).
func set_tv_hold(key: String, on: bool) -> void:
	var was := not _tv_holds.is_empty()
	if on:
		_tv_holds[key] = true
	else:
		_tv_holds.erase(key)
	if was != (not _tv_holds.is_empty()):
		_apply_window_frozen()


func is_tv_held(key: String = "") -> bool:
	return not _tv_holds.is_empty() if key.is_empty() else _tv_holds.has(key)


## Is the players' picture frozen right now (the GM's Freeze or a tool's hold)?
func is_tv_frozen() -> bool:
	return window != null and window.is_frozen()


func _apply_window_frozen() -> void:
	if window == null:
		return
	var on := bool(tv["freeze"]) or not _tv_holds.is_empty()
	var was := window.is_frozen()
	window.set_frozen(on, not bool(tv["freeze"]))    # a tool's hold alone keeps the picture exactly as it stands
	if was and not on:
		apply_tv()


## "Ready" screen (campaign + scene title) before the reveal.
func set_ready_screen(on: bool) -> void:
	tv["ready"] = on
	_push_overlays()
	tv_changed.emit()


## Show the players' pairing codes on the player display (the party code and one per character of the running
## campaign – never the GM's). Only while the remote runs; off again when the display closes.
func set_qr_screen(on: bool) -> void:
	tv_qr = on and window != null and not player_codes().is_empty()
	_push_overlays()
	tv_changed.emit()


## The codes the players may scan: [{label, link}] – the party code first, then the characters of the running campaign.
## [] while the remote is off.
func player_codes() -> Array:
	var out: Array = []
	var remote := get_node_or_null("/root/Remote")
	if remote == null or not bool(remote.call("is_running")):
		return out
	out.append({"label": tr("Party"), "link": str(remote.call("party_link")), "party": true})
	for ch: Dictionary in RemoteApi.active_characters(RemoteApi.running_campaign_id()):
		out.append({"label": str(ch.get("name", "")), "link": str(remote.call("character_link", str(ch["id"]))), "party": false})
	return out


func set_calibration_screen(on: bool) -> void:
	var was := _calibrating   # remotegap-fix
	_calibrating = on and window != null
	if was != _calibrating:
		calibration_screen_changed.emit(_calibrating)   # remotegap-fix: phones follow the TV's cover
	if window == null:
		return
	if on:
		var p := profile()
		var ppmm := PlayCalibration.profile_ppi(p, _physical_px_width()) / PlayCalibration.MM_PER_INCH * clampf(Store.f(p.get("fine", 1.0), 1.0), 0.5, 2.0)
		window.set_calibration(true, ppmm, Store.f(p.get("cell_mm", 25.4), 25.4))
	else:
		window.set_calibration(false)
		apply_tv()


func is_calibration_screen() -> bool:
	return _calibrating


## The GM's camera moved: in "Follow GM view" the players' camera goes with it. That is a move of their view, not a
## change of the display's status; while the view is held (a GM peek) nothing moves for the players at all.
func _on_gm_view_changed() -> void:
	if str(tv["mode"]) == "follow" and _running and not is_follow_held():
		apply_tv(false, false)


## Restore the GM camera saved with the scene (call once the MapView has its real size).
func apply_gm_view() -> void:
	if _gm_view.is_empty() or view == null or _map.is_empty():
		return
	var z := Store.f(_gm_view.get("zoom", 0.0))
	if z > 0.0:
		# saved in a smaller window: never smaller than the whole map in this one – and when it had to be raised, the whole
		# map is centred (the saved centre could leave part of it outside)
		var fit := view.fit_zoom()
		var center := Store.v2(_gm_view.get("center"), view.get_map_rect().get_center()) if z >= fit else view.get_map_rect().get_center()
		view.set_view(center, maxf(z, fit))
	_gm_view = {}


func _push_overlays() -> void:
	if window == null:
		return
	var title := str(_scene.get("title", "")) if _running else ""
	var camp := str(active_campaign().get("name", "")) if _running else ""
	window.set_backdrop_title(title)
	window.set_banner(title if bool(tv["show_banner"]) and _running else "")
	window.set_initiative(initiative.public_order(), initiative.round_no, bool(tv["show_initiative"]) and _running)
	window.set_break(recess.ends_at, recess.length, recess.until())
	window.set_ready_look(str(PausePics.value("clock")), bool(PausePics.value("motion")), PausePics.air_of(pause.picture()))
	window.set_ready_screen(bool(tv["ready"]), title, camp, pause.picture())
	window.set_qr_screen(tv_qr, player_codes() if tv_qr else [])
	window.set_blackout(bool(tv["blackout"]), str(tv["blackout_text"]) if bool(tv["blackout"]) else "")

# ================================================================ pings

## Animated ring at a map position on the GM view and the player display.
func ping(map_pos: Vector2) -> void:
	if not has_map():
		return
	if not App.is_headless():
		var p := PlayPing.new()
		p.position = map_pos
		p.radius = view.get_cell_px() * 1.3
		_shared.add_child(p)
	# playgap: during a GM peek the ping lies on the GM's level, not on the players' one: the TV does not pan to it
	if bool(tv["ping_pan"]) and not PlayLevels.is_peeking() and str(tv["mode"]) in ["physical", "free"] and not tv_view_rect().grow(-view.get_cell_px()).has_point(map_pos):
		send_tv_view(map_pos)
	pinged.emit(map_pos)

# ================================================================ pointer

var _pointer: PlayPointer

## Laser pointer of the GM (tool "Pointer"): a red dot with a fading trail on the GM view and the player display.
## Call for every pointer position while the mouse button is held, then pointer_end().
func pointer_move(map_pos: Vector2) -> void:
	if not has_map() or App.is_headless():
		return
	if _pointer == null or not is_instance_valid(_pointer) or not _pointer.is_held():
		_pointer = PlayPointer.new()
		_pointer.cell_px = view.get_cell_px()
		_shared.add_child(_pointer)
	_pointer.move_to(map_pos)


func pointer_end() -> void:
	if _pointer != null and is_instance_valid(_pointer):
		_pointer.release()
	_pointer = null

# ================================================================ handouts

## Show an image (library item id) or markdown note on the player display. seconds 0 = until cleared.
## Replaces what is currently shown (queued handouts stay queued).
func show_handout(handout: Dictionary, seconds: float = 0.0) -> void:
	if handout.is_empty():
		return
	_handout = {"handout": handout, "seconds": maxf(0.0, seconds)}
	_handout_token += 1
	_handout_timer.stop()
	if seconds > 0.0 and _handout_timer.is_inside_tree():
		_handout_timer.start(seconds)
	if window != null and _running and handout.has("id"):
		for h in _scene.get("handouts", []):
			if h is Dictionary and h.get("id", "") == handout["id"] and not bool(h.get("shown", false)):
				h["shown"] = true
				Campaigns.save_scene(_scene)
				break
	_push_handout()
	handout_shown.emit(handout)
	state_changed.emit()


## Show after the current handout (immediately if nothing is shown).
func queue_handout(handout: Dictionary, seconds: float = 0.0) -> void:
	if handout.is_empty():
		return
	if _handout.is_empty():
		show_handout(handout, seconds)
	else:
		_handout_queue.append({"handout": handout, "seconds": maxf(0.0, seconds)})
		state_changed.emit()


## Hide the current handout; the next queued one (if any) is shown.
func clear_handout() -> void:
	if _handout.is_empty():
		return
	_handout = {}
	_handout_token += 1
	_handout_timer.stop()
	if window != null:
		window.clear_handout()
	handout_cleared.emit()
	if not _handout_queue.is_empty():
		var next: Dictionary = _handout_queue.pop_front()
		show_handout(next["handout"], float(next["seconds"]))
	else:
		state_changed.emit()


func clear_all_handouts() -> void:
	_handout_queue.clear()
	clear_handout()


## Handout currently on the player display ({} if none).
func current_handout() -> Dictionary:
	return _handout.get("handout", {})


## A handout only for the player of one character: it is shown on that phone, not on the player display. It stays until the
## GM takes it back or gives another one; a handout shown to everybody later covers it meanwhile.
func give_handout(character_id: String, handout: Dictionary) -> void:
	if character_id.is_empty() or handout.is_empty():
		return
	_given[character_id] = {"handout": handout.duplicate(true), "after": _handout_token}
	state_changed.emit()


func take_handout(character_id: String) -> void:
	if _given.erase(character_id):
		state_changed.emit()


## character id -> handout, for everybody who was given one.
func given_handouts() -> Dictionary:
	var out := {}
	for id: String in _given:
		out[id] = _given[id]["handout"]
	return out


## What was given to this player and is not covered by a handout for everybody ({} = nothing).
func handout_for(character_id: String) -> Dictionary:
	if not _given.has(character_id):
		return {}
	if not _handout.is_empty() and _handout_token > int(_given[character_id]["after"]):
		return {}
	return _given[character_id]["handout"]


## Move a world map that is being shown to another section (0..1 of its picture, empty = the whole picture).
func move_atlas(section: Rect2) -> void:
	var atlas: Variant = current_handout().get("atlas")
	if atlas is Dictionary:
		(atlas as Dictionary)["section"] = section
		if window != null:
			window.glide_atlas(section)


## Shape of the world map area on the player display (a common screen while none is open).
func atlas_aspect() -> float:
	return window.atlas_aspect() if window != null else 1824.0 / 924.0


func queued_handouts() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for q in _handout_queue:
		out.append(q["handout"])
	return out


func handout_seconds_left() -> float:
	return _handout_timer.time_left if not _handout_timer.is_stopped() else 0.0


func _on_handout_timeout() -> void:
	clear_handout()


func _push_handout() -> void:
	if window == null:
		return
	if _handout.is_empty():
		window.clear_handout()
		return
	var h: Dictionary = _handout["handout"]
	var caption := str(h.get("caption", h.get("title", "")))
	if h.get("atlas") is Dictionary:
		window.show_handout({"atlas": h["atlas"], "caption": caption})
		return
	var asset := str(h.get("asset_id", ""))
	var note_id := str(h.get("note_id", ""))
	var token := _handout_token
	if not asset.is_empty() and Library.has_item(asset):
		Library.request_texture(asset, func(tex: Variant) -> void:
			if window == null or token != _handout_token:
				return
			if tex is Texture2D:
				window.show_handout({"texture": tex, "caption": caption})
			else:
				window.show_handout({"bbcode": "[center][b]%s[/b][/center]" % caption, "caption": ""}))
		return
	var md := str(h.get("text", ""))
	# integrate (wave 9, notesimg request): pictures of a note handout resolve against the note's own folder
	var md_opts := {}
	if not note_id.is_empty():
		var note: Dictionary = Notes.get_note(note_id)
		if md.is_empty():
			md = str(note.get("body", ""))
		if not note.is_empty():
			md_opts["base_dir"] = Notes.note_dir(note)
	var bb := Markdown.to_bbcode(md, md_opts) if not md.is_empty() else "[center][b]%s[/b][/center]" % caption
	window.show_handout({"bbcode": bb, "caption": caption if not md.is_empty() else ""})

# ================================================================ sound (owned by the audio agent — see play/play_audio.gd)

## Playlist entries of the active scene: [{id, name, channel, missing}]
func playlist() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in _scene.get("playlist", []):
		var it: Dictionary = Library.get_item(str(id))
		out.append({"id": str(id), "name": str(it.get("name", tr("(missing)"))), "channel": PlayAudio.channel_for(it), "missing": it.is_empty()})
	return out


## Play a library sound through the mixer: music → deck, ambience → layer of the scene, sfx → one-shot.
## channel "" = by the item's category.
func play_sound(item_id: String, channel: String = "") -> void:
	if not Library.has_item(item_id):
		App.toast(tr("The sound could not be loaded."), "warning")
		return
	audio.play_item(item_id, channel)
