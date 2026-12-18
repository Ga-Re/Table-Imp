class_name ViewWarmup
extends RefCounted
## Package 3: the code of the heavy views is translated the first time they open (Play ~0.7 s, map editor ~0.55 s,
## campaigns ~0.5 s). After the first frame the window asks for it in the background, so opening a view later does not
## wait. A view opened before that is ready waits at most as long as without warming up.
## If loading in the background fails, the remaining scripts are loaded one at a time on the main thread, and only while
## nobody is using the app (no input for a second).

const PATHS: PackedStringArray = [
	"res://play/play_view.gd",
	"res://editor/map_editor_view.gd",
	"res://scene_editor/scene_editor_view.gd",
	"res://campaign/campaign_view.gd",
	"res://market/market_view.gd",
	"res://notes/notes_view.gd",
]
## Folders whose scripts a view builds itself from when it opens (the map editor: its tools and helpers, ~450 ms).
const DIRS: PackedStringArray = ["res://editor", "res://editor/tools", "res://scene_editor", "res://scene_editor/tools", "res://scene_editor/props"]
const IDLE_MS := 1000

static var _requested: Dictionary = {}      # path -> true (asked for in the background)
static var _ready: Dictionary = {}          # path -> GDScript
static var _fallback: Array[String] = []    # paths left for the main thread
static var _last_input_ms := 0
static var _started := false


## The view scripts and the scripts of DIRS (exported builds list "x.gd" as "x.gdc" / "x.gd.remap").
static func all_paths() -> PackedStringArray:
	var out := PATHS.duplicate()
	for d in DIRS:
		for f in ResourceLoader.list_directory(d):
			var name := f.trim_suffix(".remap").trim_suffix("c") if f.ends_with(".gdc") or f.ends_with(".remap") else f
			if name.ends_with(".gd") and not out.has(d.path_join(name)):
				out.append(d.path_join(name))
	return out


## Ask for every script in the background (once).
static func start(paths: PackedStringArray = PackedStringArray()) -> void:
	if _started:
		return
	_started = true
	if paths.is_empty():
		paths = all_paths()
	for p in paths:
		if _ready.has(p) or _requested.has(p):
			continue
		if ResourceLoader.has_cached(p):
			_ready[p] = load(p)
			continue
		if ResourceLoader.load_threaded_request(p, "", true) == OK:
			_requested[p] = true
		else:
			_fallback.append(p)
	if not _fallback.is_empty():
		_idle_step()
	_collect_step()


## Number of scripts asked for in the background (tests).
static func requests() -> int:
	return _requested.size() + _ready.size() + _fallback.size()


## Every script is ready.
static func done() -> bool:
	collect()
	if not _fallback.is_empty():
		return false
	for p: String in _requested:
		if _ready.has(p):
			continue
		var st := ResourceLoader.load_threaded_get_status(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
		if st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			_requested.erase(p)
			_fallback.append(p)
			_idle_step()
			return false
	return true


## The script of a view: at once when warmed up; while it is still loading it waits for it; never asked for → load().
static func script_for(path: String) -> GDScript:
	if _ready.has(path):
		return _ready[path]
	var sc: GDScript = null
	if _requested.has(path):
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_LOADED or st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			sc = ResourceLoader.load_threaded_get(path) as GDScript
		_requested.erase(path)
	if sc == null:
		sc = load(path) as GDScript
	_fallback.erase(path)
	if sc != null:
		_ready[path] = sc
	return sc


## Every background load that has finished is claimed (load_threaded_get) and kept in _ready. The loader keeps a
## token per request until it is claimed: an unclaimed one stays alive until exit (one "leaked" object per script).
static func collect() -> void:
	var claimed: Array[String] = []
	for p: String in _requested:
		if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_LOADED:
			claimed.append(p)
	for p in claimed:
		var sc := ResourceLoader.load_threaded_get(p) as GDScript
		_requested.erase(p)
		if sc != null:
			_ready[p] = sc


## Number of background requests not claimed yet (tests).
static func pending() -> int:
	return _requested.size()


## The window calls this on every input (the main-thread fallback only works while nobody uses the app).
static func note_input() -> void:
	_last_input_ms = Time.get_ticks_msec()


## Claims finished background loads every quarter second until none is left (done() also moves failed ones to the
## main-thread fallback).
static func _collect_step() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or _requested.is_empty():
		return
	tree.create_timer(0.25).timeout.connect(func() -> void:
		done()
		_collect_step())


static func _idle_step() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or _fallback.is_empty():
		return
	tree.create_timer(0.25).timeout.connect(func() -> void:
		if _fallback.is_empty():
			return
		if Time.get_ticks_msec() - _last_input_ms >= IDLE_MS:
			script_for(_fallback[0])
		_idle_step())
