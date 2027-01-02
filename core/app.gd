extends Node
## Autoload `App`: settings, workspace paths, navigation, toasts, redraw policy.

signal navigate_requested(view_id: String, args: Dictionary)
signal toast_requested(text: String, kind: String)
signal offer_requested(text: String, kind: String, action_text: String, action: Callable)
signal notice_requested(id: String, text: String, action_text: String, action: Callable)
signal notice_cleared(id: String)
signal workspace_leaving                   # before a switch: App.ws() still points to the old folder (save there now)
signal workspace_changed
signal setting_changed(key: String)
## Emitted before the main scene is rebuilt in the new language (close secondary windows here).
signal language_changed

const VERSION := "0.1.8"
const SETTINGS_PATH := "user://settings.json"

var settings: Dictionary = {}
## Absolute path of the workspace folder (all user data lives here as plain files).
var workspace: String = ""

## False until the user has confirmed a workspace folder on first start. While false, `workspace`
## points to a throw-away placeholder inside the user data dir and modules must not create
## user-visible content there (Library skips its starter content).
var configured := true

## Pictures per second while only ambient keys are active (set_continuous); Engine.max_fps is 0 (display rate) otherwise.
const AMBIENT_FPS := 30
## How long the full rate stays after an input event: long enough for the tweens and the momentum it starts.
const INPUT_SMOOTH := 0.6
var _continuous: Dictionary = {}         # key -> ambient (bool)
var _slow: Dictionary = {}               # the ambient keys that may run at ambient_slow (set_continuous, slow_ok)
## Settings → "Graphics & performance" (GfxSettings writes both, nothing else does; 0 = the rules as they were):
##   frame_cap     the most pictures a second the app draws at all ("Frame rate limit"). It takes the place of the 0
##                 of the rules below: a movement runs at the cap, decoration at the lower one of cap and ambient rate.
##   ambient_slow  pictures a second for decoration while EVERY active key is ambient and said it may run slower
##                 (slow_ok: flicker and water on a map; not weather, not a video). Half rate of "Map animations".
var frame_cap := 0: set = set_frame_cap
var ambient_slow := 0: set = set_ambient_slow
var _smooth_until := 0                   # ticks_msec, see keep_smooth
var _ambient_only := false
var _seen_windows := PackedInt32Array()  # native windows whose input is watched
var _settings_path := SETTINGS_PATH
const UNSAVED_NOTICE := "store:unsaved"
const RETRY_SECONDS := 5.0
var _retry_timer: Timer = null
var _unsaved := false                    # the notice about unsaved files was raised


func _init() -> void:
	var ws := str(Platform.paths([OS.get_environment("DMC_WORKSPACE")])[0])
	# Isolated runs (tests, tools) keep their settings inside the given workspace.
	if not ws.is_empty():
		_settings_path = ws.path_join("settings.json")
	var s: Variant = Store.read_json(_settings_path, {})
	settings = s if s is Dictionary else {}
	I18n.setup(str(settings.get("language", I18n.DEFAULT)))
	var forced_first_run := OS.get_environment("DMC_FIRST_RUN") == "1"
	if ws.is_empty():
		ws = str(settings.get("workspace", ""))
		if ws.is_empty() or forced_first_run:
			configured = false
			ws = OS.get_user_data_dir().path_join("pending-workspace")
	elif forced_first_run:
		configured = false
		ws = ws.path_join("pending-workspace")
	_set_workspace_path(ws)


func _ready() -> void:
	_retry_timer = Timer.new()
	_retry_timer.wait_time = RETRY_SECONDS
	_retry_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_retry_timer.timeout.connect(func() -> void: Store.retry_pending())
	add_child(_retry_timer)
	set_process(false)
	process_mode = Node.PROCESS_MODE_ALWAYS
	_watch_input(get_window())
	on_pending_writes()
	StartWindow.setup(get_window(), get_tree().get_script() != null)
	AppLooks.apply(str(settings.get("look", "standard")))      # before the main scene builds its theme
	SyncSecrets.warm_up()


## Suggested workspace location offered on first start.
func default_workspace() -> String:
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("Table Imp")


## First-run confirmation: make `path` the workspace and mark the app as configured.
## Returns false (and changes nothing) when the folder cannot be created or written.
func complete_setup(path: String) -> bool:
	if not Store.probe_writable(path):
		return false
	var placeholder := workspace
	configured = true
	_set_workspace_path(path)
	set_setting("workspace", path)
	workspace_changed.emit()
	if placeholder != path and placeholder.get_file() == "pending-workspace":
		Store.remove_recursive(placeholder)
	return true


## Current UI language code ("en", "de").
func language() -> String:
	return I18n.language


## Switch the UI language and rebuild the interface (main scene reload).
func set_language(lang: String) -> void:
	if lang == I18n.language:
		return
	set_setting("language", lang)
	I18n.setup(lang)
	language_changed.emit()
	if is_inside_tree() and get_tree().current_scene != null:
		get_tree().reload_current_scene.call_deferred()


func _set_workspace_path(path: String) -> void:
	workspace = path
	var lost := Store.set_workspace(path, _settings_path)
	if lost > 0:
		_unsaved = false
		clear_notice(UNSAVED_NOTICE)
		toast(I18n.t("%d files of the previous workspace could not be saved.") % lost, "error")
	for sub in ["campaigns", "people/characters", "library", "notes", "compendium", "market", "cache"]:
		Store.ensure_dir(workspace.path_join(sub))
	var meta := workspace.path_join("workspace.json")
	if not FileAccess.file_exists(meta):
		Store.write_json(meta, {"dmc_workspace": 1, "created": Store.now_iso()})


## Switch workspace at runtime. Autoloads listen to `workspace_changed` and reload.
func set_workspace(path: String) -> void:
	if path.is_empty() or path == workspace:
		return
	workspace_leaving.emit()
	Store.retry_pending()
	_set_workspace_path(path)
	set_setting("workspace", path)
	workspace_changed.emit()


## Absolute path inside the workspace: App.ws("campaigns", id, "campaign.json")
func ws(a: String = "", b: String = "", c: String = "", d: String = "", e: String = "") -> String:
	var p := workspace
	for part in [a, b, c, d, e]:
		if not part.is_empty():
			p = p.path_join(part)
	return p


## Cache dir (thumbnails, downloads in progress, http cache). Safe to delete.
func cache_dir(sub: String = "") -> String:
	var p := workspace.path_join("cache")
	if not sub.is_empty():
		p = p.path_join(sub)
	Store.ensure_dir(p)
	return p

# ---------------------------------------------------------------- settings

func get_setting(key: String, default: Variant = null) -> Variant:
	return settings.get(key, default)


## The folder of the settings file (isolated runs: their workspace).
func settings_dir() -> String:
	return _settings_path.get_base_dir()


## -> false when the settings file could not be written yet (tried again, see Store.write_bytes).
func set_setting(key: String, value: Variant) -> bool:
	settings[key] = value
	var ok := Store.write_json(_settings_path, settings)
	setting_changed.emit(key)
	return ok

# ---------------------------------------------------------------- navigation / feedback

## Open a main view. View ids: see app/views.gd. The view's `open(args)` is called if present.
func navigate(view_id: String, args: Dictionary = {}) -> void:
	navigate_requested.emit(view_id, args)


## A notice that stays until it is dealt with (unlike a toast), with an optional button. One per id; a new one with the same
## id replaces it. Kept here too, so the window shows notices raised before it was built.
## text / action_text: a String, or a Callable that returns it – asked again when the app language changes.
var notices: Dictionary = {}            # id -> [text, action_text, action]


func notice(id: String, text: Variant, action_text: Variant = "", action: Callable = Callable()) -> void:
	notices[id] = [text, action_text, action]
	var t := notice_texts(id)
	notice_requested.emit(id, t[0], t[1], action)


## [text, action text] of a notice as they read now.
func notice_texts(id: String) -> Array:
	var n: Array = notices.get(id, ["", "", Callable()])
	return [_text_of(n[0]), _text_of(n[1])]


static func _text_of(v: Variant) -> String:
	return str((v as Callable).call()) if v is Callable else str(v)


func clear_notice(id: String) -> void:
	if notices.erase(id):
		notice_cleared.emit(id)


## Store calls this when files could not be written, or when none of them waits any more: one lasting notice for all of them;
## they are tried again every few seconds.
func on_pending_writes() -> void:
	if Store.pending_writes() == 0:
		_retry_timer.stop()
		if _unsaved:
			_unsaved = false
			clear_notice(UNSAVED_NOTICE)
			toast(I18n.t("All changes are saved."), "success")
		return
	if _retry_timer.is_stopped():
		_retry_timer.start()
	if not _unsaved:
		_unsaved = true
		notice(UNSAVED_NOTICE, func() -> String: return I18n.t("Changes cannot be saved right now. Is the disk full or disconnected? They are tried again every few seconds – keep the app open until then."),
			func() -> String: return I18n.t("Try again"), func() -> void: Store.retry_pending())


## kind: "info" | "success" | "warning" | "error"
## A question that waits in the corner until the GM answers it (nothing is blocked meanwhile). answer.call(yes).
signal ask_requested(text: String, yes: String, no: String, answer: Callable)


func ask(text: String, yes: String, no: String, answer: Callable) -> void:
	ask_requested.emit(text, yes, no, answer)


func toast(text: String, kind: String = "info") -> void:
	toast_requested.emit(text, kind)
	if kind == "error":
		push_warning("Toast(error): " + text)


## A short message with a button, mostly "Undo". It goes away by itself like any other.
func offer(text: String, action_text: String, action: Callable, kind: String = "success") -> void:
	offer_requested.emit(text, kind, action_text, action)

# ---------------------------------------------------------------- redraw policy

## The app runs in low-processor mode (redraw only on change) to stay cool while idle.
## Anything that animates continuously (flicker shaders, particles, video) must call
## App.set_continuous("my_key", true) while visible and ...false when hidden/freed.
## ambient = true for decoration that may run at AMBIENT_FPS (flicker, water, weather, fog drift, animated tokens): while
## no other key is active the whole app draws at that rate. Any input in any window, keep_smooth() and every key without
## `ambient` (camera glides, drags, dice, 60 fps videos) lift the limit at once. The last call for a key counts.
## slow_ok = true for ambient decoration that may also run at ambient_slow (see there).
func set_continuous(key: String, on: bool, ambient: bool = false, slow_ok: bool = false) -> void:
	if on:
		_continuous[key] = ambient
	else:
		_continuous.erase(key)
	if on and ambient and slow_ok:
		_slow[key] = true
	else:
		_slow.erase(key)
	OS.low_processor_usage_mode = _continuous.is_empty()
	var only := not _continuous.is_empty() and not _continuous.values().has(false)
	if only == _ambient_only:
		if only and ambient_slow > 0:
			_limit_rate()                        # the same state, but another key may have changed the ambient rate
		return
	_ambient_only = only
	set_process(only)                        # watches the end of the full rate and new windows; off when idle
	if only:
		_watch_windows()
	_limit_rate()


## Full display rate for at least `seconds` from now although only ambient keys are active: call it when something starts
## to move without input (camera glide, tween, dice, ping). Cheap, may be called on every step.
func keep_smooth(seconds: float = INPUT_SMOOTH) -> void:
	_smooth_until = maxi(_smooth_until, Time.get_ticks_msec() + int(seconds * 1000.0))
	if _ambient_only and Engine.max_fps != frame_cap:
		Engine.max_fps = frame_cap


## Nothing moves at full rate right now: no smooth phase (keep_smooth: a glide, a tween, input in a watched window) and
## no key that is not ambient (a drag, a camera glide, dice, a fast video). Work that costs one long frame and can wait
## (ViewWarmup.when_idle: hidden views built ahead) asks this first, so it never lands in a movement (performance
## package 5: such frames of 45 to 106 ms were seen two to three seconds after an editor opened).
func is_calm() -> bool:
	return Time.get_ticks_msec() >= _smooth_until and not _continuous.values().has(false)


func _process(_delta: float) -> void:
	_watch_windows()
	_limit_rate()


func _limit_rate() -> void:
	var fps := frame_cap
	if _ambient_only and Time.get_ticks_msec() >= _smooth_until:
		fps = ambient_rate() if frame_cap <= 0 else mini(frame_cap, ambient_rate())
	if Engine.max_fps != fps:
		Engine.max_fps = fps


## Pictures per second while only decoration runs.
func ambient_rate() -> int:
	return ambient_slow if ambient_slow > 0 and _slow.size() == _continuous.size() else AMBIENT_FPS


func set_frame_cap(fps: int) -> void:
	frame_cap = maxi(0, fps)
	_limit_rate()


func set_ambient_slow(fps: int) -> void:
	ambient_slow = clampi(fps, 0, AMBIENT_FPS)
	_limit_rate()


## Each native window (player display, dialogs, menus) gets its input on its own: watch the ones that are open now.
func _watch_windows() -> void:
	var list := DisplayServer.get_window_list()
	if list == _seen_windows:
		return
	_seen_windows = list
	for w in list:
		_watch_input(instance_from_id(DisplayServer.window_get_attached_instance_id(w)) as Window)


func _watch_input(w: Window) -> void:
	if w != null and not w.window_input.is_connected(_on_window_input):
		w.window_input.connect(_on_window_input)


func _on_window_input(_event: InputEvent) -> void:
	keep_smooth()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		WindowState.save(get_window())             # remembered for the next start (app/window_state.gd)
		Store.set_quitting()
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		Store.join_tasks()


## Closes the app the way its window does – every view and the running game save first – and opens it again. Godot starts the new
## one as the very last thing, when files, cables and windows of this one are let go of.
func restart() -> void:
	get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	OS.set_restart_on_exit(true, PackedStringArray() if OS.has_feature("template") else PackedStringArray(["--path", ProjectSettings.globalize_path("res://")]))
	get_tree().quit()


func _exit_tree() -> void:
	Store.set_quitting()
	Store.join_tasks()
	if Store.retry_pending() > 0:                 # last: every module has saved by now
		push_warning("App: %d files could not be saved before quitting" % Store.pending_writes())
	_release_statics()


## At exit (App leaves the tree last): let go of the pictures, shaders and themes the classes keep in static variables
## while the renderer still runs. Otherwise Godot frees them after the renderer and reports them as leaked. Functions kept
## there have to go, too: a lambda that outlives the script language aborts the process ("recursive_mutex lock failed").
func _release_statics() -> void:
	for c: Dictionary in ProjectSettings.get_global_class_list():
		var path := str(c.get("path", ""))
		if path.is_empty() or not ResourceLoader.has_cached(path):
			continue
		var s := load(path) as GDScript
		if s == null:
			continue
		for p: Dictionary in s.get_property_list():
			if int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
				continue
			var n := str(p["name"])
			var v: Variant = s.get(n)
			if typeof(v) == TYPE_OBJECT and not is_instance_valid(v):      # a window that was open when the app was closed
				s.set(n, null)
			elif v is Callable:
				s.set(n, Callable())
			elif v is Resource or v is RefCounted and (v as RefCounted).get_script() != null:      # e.g. a bus: its signals hold lambdas
				s.set(n, null)
			elif (v is Dictionary or v is Array) and _holds_resources(v):
				v.clear()


static func _holds_resources(v: Variant, depth: int = 0) -> bool:
	for x: Variant in ((v as Dictionary).values() if v is Dictionary else v):
		if x is Resource or x is Callable or x is RefCounted and (x as RefCounted).get_script() != null or (depth < 1 and (x is Dictionary or x is Array) and _holds_resources(x, depth + 1)):
			return true
	return false


func is_headless() -> bool:
	return DisplayServer.get_name() == "headless"
