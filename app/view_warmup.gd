class_name ViewWarmup
extends RefCounted
## Package 3: the code of the heavy views is translated the first time they open (Play ~0.7 s, map editor ~0.55 s,
## campaigns ~0.5 s). After the first frame the window asks for it in the background, so opening a view later does not
## wait. A view opened before that is ready waits at most as long as without warming up.
## One script after the other, what the start screen opens first (_first_first): asked for all at once, a click during the
## first seconds waited behind the whole queue (~2 s instead of the ~0.5 s its own view takes). At an app start it begins
## while the app icon is still shown; raise() moves the view the pointer is on to the front.
## If loading in the background fails, the remaining scripts are loaded one at a time on the main thread, and only while
## nobody is using the app (no input for a second).

const PATHS: PackedStringArray = [
	"res://play/play_view.gd",
	"res://editor/map_editor_view.gd",
	"res://scene_editor/scene_editor_view.gd",
	"res://campaign/campaign_view.gd",
	"res://market/market_view.gd",
	"res://wiki/wiki_view.gd",
	"res://people/character_sheet.gd",
	"res://compendium/compendium_view.gd",
	"res://app/views/settings_view.gd",
	"res://gen/gen_view.gd",
	"res://library/library_view.gd",
	"res://asset_editor/asset_editor_view.gd",
	"res://world/world_view.gd",
]
## Folders whose scripts a view builds itself from when it opens (the map editor: its tools and helpers, ~450 ms).
const DIRS: PackedStringArray = ["res://editor", "res://editor/tools", "res://scene_editor", "res://scene_editor/tools", "res://scene_editor/props",
	"res://sheets/ui", "res://sheets/play", "res://sheets/gear", "res://sheets/stats", "res://sheets/rest"]   # the character sheet: ~500 ms
const IDLE_MS := 1000
const STEP_S := 0.02                         # how soon the next script follows

static var _queue: Array[String] = []        # paths not asked for yet
static var _requested: Dictionary = {}      # path -> true (asked for in the background)
static var _ready: Dictionary = {}          # path -> GDScript
static var _fallback: Array[String] = []    # paths left for the main thread
static var _jobs: Array[Callable] = []       # work done once the scripts are there, one at a time while nobody uses the app
static var _job_scheduled := false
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
	for p in _first_first(paths):
		if _ready.has(p) or _requested.has(p) or _queue.has(p):
			continue
		if ResourceLoader.has_cached(p):
			_ready[p] = load(p)
			continue
		_queue.append(p)
	_next()
	_collect_step()


## With the start screen: what its tiles and buttons open (campaign, play, world). Then the view used last, the wiki and
## the character sheet, then the rest as listed.
static func _first_first(paths: PackedStringArray) -> Array[String]:
	var out: Array[String] = []
	var last := str(Views.get_def(str(App.get_setting("last_app_view", ""))).get("script", ""))
	var first: Array[String] = []
	if bool(App.get_setting("start_screen", true)):
		first.append_array(["res://campaign/campaign_view.gd", "res://play/play_view.gd", "res://world/world_view.gd"])
	first.append_array([last, "res://wiki/wiki_view.gd", "res://people/character_sheet.gd"])
	for p in first:
		if paths.has(p) and not out.has(p):
			out.append(p)
	for p in paths:
		if not out.has(p):
			out.append(p)
	return out


## The pointer is on something that opens this view: its script is the next one asked for (nothing to do when it is loaded
## or on its way).
static func raise(view_id: String) -> void:
	var p := str(Views.get_def(view_id).get("script", ""))
	var i := _queue.find(p)
	if i > 0:
		_queue.remove_at(i)
		_queue.push_front(p)


## Ask for the next script when none is on its way.
static func _next() -> void:
	while _requested.is_empty() and not _queue.is_empty():
		var p: String = _queue.pop_front()
		if _ready.has(p):
			continue
		if ResourceLoader.has_cached(p):
			_ready[p] = load(p)
		elif ResourceLoader.load_threaded_request(p) == OK:
			_requested[p] = true
		else:
			_fallback.append(p)
			if _fallback.size() == 1:
				_idle_step()


## Number of scripts asked for in the background (tests).
static func requests() -> int:
	return _queue.size() + _requested.size() + _ready.size() + _fallback.size()


## Every script is ready.
static func done() -> bool:
	collect()
	_next()
	if not _fallback.is_empty() or not _queue.is_empty():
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
	_queue.erase(path)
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


## Claims finished background loads and asks for the next until none is left (done() also moves failed ones to the
## main-thread fallback).
static func _collect_step() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or (_requested.is_empty() and _queue.is_empty()):
		return
	tree.create_timer(STEP_S).timeout.connect(func() -> void:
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


## Work for a quiet moment after the scripts are loaded (caches the first click would otherwise build).
## Quiet = no key, click, wheel, drag or gesture for IDLE_MS (note_input) and nothing moving at full rate (App.is_calm).
## One job costs one long frame (a hidden view built ahead: 45 to 145 ms on a large map's editor, measured in
## performance package 5), so it must not fall into a drag, a pan or a glide: it waits, however long that takes. A view
## that is opened before its job ran is simply built then, as without warming up.
## Decoration (ambient keys: flickering lights, weather) does not hold a job back, or the views would never be built
## ahead on such a map: about a second after the last input the jobs run, and the decoration misses a few frames once
## per job (measured: turns of 33 to 125 ms). A key that is not ambient holds them back for as long as it is on, so
## such a key must end when its movement ends (the start screen's tile under a resting pointer once did not).
static func when_idle(job: Callable) -> void:
	_jobs.append(job)
	_job_step()


## The shell can be replaced while its idle timer is still pending. Keep other owners' jobs and
## reuse that timer, otherwise replacing the shell can start two simultaneous prebuild loops.
static func cancel_owner(owner: Object) -> void:
	for i in range(_jobs.size() - 1, -1, -1):
		if _jobs[i].get_object_id() == owner.get_instance_id():
			_jobs.remove_at(i)


static func _job_step() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or _jobs.is_empty() or _job_scheduled:
		return
	_job_scheduled = true
	tree.create_timer(0.25).timeout.connect(_run_idle_job)


static func _run_idle_job() -> void:
	_job_scheduled = false
	if not _jobs.is_empty() and done() and Time.get_ticks_msec() - _last_input_ms >= IDLE_MS and App.is_calm():
		var job: Callable = _jobs.pop_front()
		if job.is_valid():
			job.call()
	_job_step()
