extends Node
## Autoload `App`: settings, workspace paths, navigation, toasts, redraw policy.

signal navigate_requested(view_id: String, args: Dictionary)
signal toast_requested(text: String, kind: String)
signal notice_requested(id: String, text: String, action_text: String, action: Callable)
signal notice_cleared(id: String)
signal workspace_leaving                   # before a switch: App.ws() still points to the old folder (save there now)
signal workspace_changed
signal setting_changed(key: String)
## Emitted before the main scene is rebuilt in the new language (close secondary windows here).
signal language_changed

const VERSION := "0.1.4"
const SETTINGS_PATH := "user://settings.json"

var settings: Dictionary = {}
## Absolute path of the workspace folder (all user data lives here as plain files).
var workspace: String = ""

## False until the user has confirmed a workspace folder on first start. While false, `workspace`
## points to a throw-away placeholder inside the user data dir and modules must not create
## user-visible content there (Library skips its starter content).
var configured := true

var _continuous: Dictionary = {}
var _settings_path := SETTINGS_PATH
const UNSAVED_NOTICE := "store:unsaved"
const RETRY_SECONDS := 5.0
var _retry_timer: Timer = null
var _unsaved := false                    # the notice about unsaved files was raised


func _init() -> void:
	var ws := OS.get_environment("DMC_WORKSPACE")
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
	on_pending_writes()
	StartWindow.setup(get_window(), get_tree().get_script() != null)
	AppLooks.apply(str(settings.get("look", "standard")))      # before the main scene builds its theme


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
	if is_inside_tree():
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
func toast(text: String, kind: String = "info") -> void:
	toast_requested.emit(text, kind)
	if kind == "error":
		push_warning("Toast(error): " + text)

# ---------------------------------------------------------------- redraw policy

## The app runs in low-processor mode (redraw only on change) to stay cool while idle.
## Anything that animates continuously (flicker shaders, particles, video) must call
## App.set_continuous("my_key", true) while visible and ...false when hidden/freed.
func set_continuous(key: String, on: bool) -> void:
	if on:
		_continuous[key] = true
	else:
		_continuous.erase(key)
	OS.low_processor_usage_mode = _continuous.is_empty()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		WindowState.save(get_window())             # remembered for the next start (app/window_state.gd)
		Store.set_quitting()
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		Store.join_tasks()


func _exit_tree() -> void:
	Store.set_quitting()
	Store.join_tasks()
	if Store.retry_pending() > 0:                 # last: every module has saved by now
		push_warning("App: %d files could not be saved before quitting" % Store.pending_writes())
	_release_statics()


## At exit (App leaves the tree last): let go of the pictures, shaders and themes the classes keep in static variables
## while the renderer still runs. Otherwise Godot frees them after the renderer and reports them as leaked.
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
			if v is Resource:
				s.set(n, null)
			elif (v is Dictionary or v is Array) and _holds_resources(v):
				v.clear()


static func _holds_resources(v: Variant, depth: int = 0) -> bool:
	for x: Variant in ((v as Dictionary).values() if v is Dictionary else v):
		if x is Resource or (depth < 1 and (x is Dictionary or x is Array) and _holds_resources(x, depth + 1)):
			return true
	return false


func is_headless() -> bool:
	return DisplayServer.get_name() == "headless"
