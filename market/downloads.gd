extends Node
## Autoload `Downloads`: persistent, resumable download queue (used by marketplace + compendium).
##
## Job: {id, url, filename, dest (absolute path), state, bytes, total, speed, eta, error, info,
##       sha256, title, package: Dictionary, auto_import: bool, created, finished, host, headers,
##       provenance: Dictionary,
##       group (package id of a multi-file download, "" = single), group_title, file_key, label,
##       file_type, collection (library collection to import into, "" = default), item_name}
## Jobs of one package share `group`: the panel shows them as one entry with overall progress,
## each file keeps its own pause / resume / retry.
##
## Installed record (<workspace>/market/installed.json): package_id -> {title, version, date,
##   files: [paths], items: {file_key: {filename, url, size, date, version}}, collection}
## state: queued | downloading | paused | verifying | importing | done | failed | canceled
##        | browser (the site only allows browser downloads: the URL was opened in the user's
##          browser and the Downloads folder is watched for the file, see _browser_poll)
##   total = -1 while unknown; speed in bytes/s; eta in seconds (-1 unknown);
##   info = transient hint (e.g. "neuer Versuch in 4 s"); sha256 = expected checksum if known,
##   after completion the actual checksum is stored in `sha256_actual`.
##
## Queue file: <workspace>/market/downloads.json (survives restarts: queued and interrupted jobs
## continue automatically, paused jobs stay paused until resumed).
## Transfer: MarketDlEngine on one thread per running job (max 3 total, 2 per host), written to
## <dest>.part with Range / If-Range resume, manual redirects, retry with backoff, SHA-256 check.

signal job_added(job: Dictionary)
## Progress / state change of one job (throttled).
signal job_updated(job: Dictionary)
signal job_finished(job: Dictionary)
## The job list itself changed (jobs removed / reloaded).
signal jobs_changed
## A package was marked as installed (see is_installed()).
signal installed_changed(package_id: String)

const MAX_PARALLEL := 3
const MAX_PER_HOST := 2
const TICK_SECONDS := 0.25
const ACTIVE_STATES := ["queued", "downloading", "verifying", "importing", "browser", "review"]
const FINAL_STATES := ["done", "failed", "canceled"]

## Factory for the HTTP transport (tests replace it with a fake). Called on worker threads.
var transport_factory: Callable = func() -> Variant: return MarketHttpTransport.new()
## Engine tuning (tests shorten the backoff).
var engine_options: Dictionary = {}
## When false, queued jobs are not started automatically (tests / manual stepping).
var autostart := true
## Opens a URL in the user's browser (tests replace it).
var open_url: Callable = func(u: String) -> void: OS.shell_open(u)
## Folders watched for browser downloads; empty = the system Downloads folder + the inbox folder
## of the marketplace settings (tests set a temp folder).
var browser_watch_dirs: PackedStringArray = PackedStringArray()

var _jobs: Array[Dictionary] = []
var _running: Dictionary = {}        # id -> {thread: Thread, ctl: _Control, last_bytes, last_ms}
var _installed: Dictionary = {}      # package_id -> {title, version, date, files: [], items: {}, collection}
var _timer: Timer
var _browser_timer: Timer
var _browser_watch: Dictionary = {}  # folder -> MarketFolderWatch (while browser jobs wait)
## Hosts that refused the app with bot / hotlink protection: host -> unix time it was seen.
## Further files from them go straight to the browser (no repeated requests against the
## protection). Remembered for BROWSER_HOST_DAYS in the queue file.
var _browser_hosts: Dictionary = {}
var _save_pending := false

const BROWSER_HOST_DAYS := 7
## Hosts the app never sends a request to (robots.txt disallows the file paths, access is decided
## by the user's sign-in): their files always go to the browser, without a probe.
const NEVER_PROBE_HOSTS := ["www.patreon.com", "patreon.com"]
## Several links of these hosts are opened one by one (as the website itself does) so that the
## browser's pop-up blocker does not swallow them.
const SPACED_OPEN_HOSTS := ["www.patreon.com", "patreon.com"]
## The same browser page (e.g. one page for several tracks) is opened only once within this time.
const OPEN_DEDUP_MS := 20000

## Emitted when a host turned out to allow only browser downloads (download or preview).
signal browser_host_added(host: String)
## A finished browser download could belong to several waiting jobs (file name unknown in
## advance): the view asks the user which one (assign_browser_file).
## A downloaded archive has no unpack rules: the user is asked what is in it (state "review", finish_review()).
signal review_requested(job: Dictionary)
signal browser_file_ambiguous(path: String, job_ids: PackedStringArray)
## A probe found out that a browser-only website allows downloads in the app again.
signal browser_host_allowed(host: String)
var _quitting := false
## Probes of flagged ("download_via_browser") hosts: host -> {at: unix, ok: bool}. A flagged
## source is browser-only unless its host allowed the app's own request within BROWSER_HOST_DAYS;
## at most one request per host and period, only when the user starts a download.
var _probes: Dictionary = {}
var _probing: Dictionary = {}        # host -> job id of the running probe
## Probing can be switched off (tests of the plain browser hand-off).
var probe_enabled := true
## Spacing between two opened links of SPACED_OPEN_HOSTS (tests set 0).
var open_spacing_ms := 3000
var _open_queue: Array[String] = []
var _open_timer: Timer
var _last_spaced_open := -100000
var _recent_opens: Dictionary = {}   # url -> ticks_msec it was opened
var _ambiguous: Dictionary = {}      # path -> PackedStringArray of job ids (waiting for the user)
## Lookup indexes over _jobs (big gallery selections queue thousands of files: no linear scans).
var _by_id: Dictionary = {}          # job id -> job
var _by_url: Dictionary = {}         # url -> [jobs]
var _by_dest: Dictionary = {}        # dest path -> [jobs]
var _by_group: Dictionary = {}       # group id -> [jobs] (also jobs that serve the group as a shared file)
var _bulk := 0                       # > 0 while enqueue_package(s) queues many files
var _bulk_last: Dictionary = {}
var _attached: Array = []            # [job, package title] attached to a waiting job in this call
var _last_attached := 0
## installed.json is written debounced (one write per burst of finished files).
var _inst_timer: Timer
var _inst_path := ""                 # path of the pending write ("" = nothing pending)
## The queue file is written the same way: at once only on quit and before a workspace switch. A crash in between loses at
## most this much of the list; the .part files resume anyway.
const SAVE_SECONDS := 1.5
var _save_timer: Timer
## Finished and canceled entries leave the list when the queue is loaded: after this many days, or the oldest beyond this
## many (a multi-file download only as a whole). Failed ones stay until the user removes them.
const KEEP_DAYS := 7
const KEEP_JOBS := 200
## Free bytes on the workspace volume (tests replace it); -1 = unknown.
var space_left_fn: Callable = func() -> int:
	var d := DirAccess.open(App.workspace)
	return int(d.get_space_left()) if d != null else -1
## Files at least this big are only imported when the workspace volume has room for them.
const SPACE_CHECK_BYTES := 256 * 1024 * 1024
const SPACE_HEADROOM := 256 * 1024 * 1024
var space_check_min := SPACE_CHECK_BYTES


## Shared between the main thread and one worker thread.
class _Control:
	extends RefCounted
	var _mutex := Mutex.new()
	var _stop := ""
	var _bytes := 0
	var _total := -1
	var _phase := ""
	var _info := ""
	var _result: Dictionary = {}

	func request_stop(reason: String) -> void:
		_mutex.lock()
		_stop = reason
		_mutex.unlock()

	func stop_reason() -> String:
		_mutex.lock()
		var s := _stop
		_mutex.unlock()
		return s

	func set_progress(bytes: int, total: int) -> void:
		_mutex.lock()
		_bytes = bytes
		_total = total
		_mutex.unlock()

	func set_phase(phase: String, info: String) -> void:
		_mutex.lock()
		_phase = phase
		_info = info
		_mutex.unlock()

	func set_result(result: Dictionary) -> void:
		_mutex.lock()
		_result = result
		_mutex.unlock()

	## What the engine returned ({} = still running).
	func result() -> Dictionary:
		_mutex.lock()
		var r := _result
		_mutex.unlock()
		return r

	func snapshot() -> Dictionary:
		_mutex.lock()
		var s := {"bytes": _bytes, "total": _total, "phase": _phase, "info": _info}
		_mutex.unlock()
		return s


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = TICK_SECONDS
	_timer.one_shot = false
	_timer.timeout.connect(_tick)
	add_child(_timer)
	_browser_timer = Timer.new()
	_browser_timer.wait_time = MarketFolderWatch.POLL_SECONDS
	_browser_timer.timeout.connect(_browser_poll_soon)
	add_child(_browser_timer)
	_open_timer = Timer.new()
	_open_timer.one_shot = true
	_open_timer.timeout.connect(_open_next)
	add_child(_open_timer)
	_inst_timer = Timer.new()
	_inst_timer.one_shot = true
	_inst_timer.wait_time = 0.5
	_inst_timer.timeout.connect(flush_installed)
	add_child(_inst_timer)
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = SAVE_SECONDS
	_save_timer.timeout.connect(_save_now)
	add_child(_save_timer)
	App.workspace_changed.connect(_on_workspace_changed)
	_load()
	_pump.call_deferred()


func _exit_tree() -> void:
	_quitting = true
	_stop_all_threads()
	_save_now()
	flush_installed()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and not _quitting:
		_quitting = true
		_stop_all_threads()
		_save_now()
		flush_installed()

# ================================================================ public API

## Queue a download. opts: filename, dest_dir (default <workspace>/market/downloads), sha256, title,
## package (normalized package dict for provenance), auto_import (bool: hand the finished file to
## Library.import_paths with provenance), headers (Array). Returns the job id.
## Wave 6 options: browser (hand to the browser now), flagged (browser-only source: browser unless
## a probe of the host succeeds, see probe_state), no_probe, browser_page (page opened instead of
## the file URL), import ({category, meta, tags} for Library.import_paths), batch (several packages
## in one group: no package collection), alias_package (package id that is recorded as installed
## too), version, name_unknown + match_tokens + expect_exts (browser file whose name is not known
## in advance, see unknown_score).
## An identical URL that is still queued / running is not queued twice (its id is returned); when
## it is requested for another package (the same Patreon file in two FA packs), that package is
## attached to the job: the file is recorded as installed for both (see last_attached()).
func enqueue(url: String, opts: Dictionary = {}) -> String:
	if _bulk == 0:
		_attached.clear()
	var u := url.strip_edges()
	if not MarketDlProto.parse_url(u)["ok"]:
		App.toast(tr("Download not possible: invalid URL."), "error")
		return ""
	var pkg: Dictionary = opts.get("package", {}) if opts.get("package") is Dictionary else {}
	for j: Dictionary in _by_url.get(u, []):
		if str(j["state"]) in ACTIVE_STATES or j["state"] == "paused":
			if j["state"] == "paused":
				resume(str(j["id"]))
			_attach(j, pkg, opts)
			if _bulk == 0:
				_report_attached()
			return str(j["id"])
	var filename := MarketDlProto.sanitize_filename(str(opts.get("filename", "")))
	var name_fixed := not filename.is_empty()
	if filename.is_empty():
		filename = MarketDlProto.filename_from_url(u)
	if filename.is_empty():
		filename = "download-" + Store.new_id().substr(0, 8)
	var dir := str(opts.get("dest_dir", ""))
	if dir.is_empty():
		dir = default_dir()
	Store.ensure_dir(dir)
	var dest := _unique_dest(dir, filename)
	var title := str(opts.get("title", ""))
	if title.is_empty():
		title = str(pkg.get("title", "")) if not str(pkg.get("title", "")).is_empty() else filename
	var headers: Array = []
	for h in opts.get("headers", []):
		headers.append(str(h))
	var job := {
		"id": Store.new_id(), "url": u, "filename": dest.get_file(), "dest": dest,
		"state": "queued", "bytes": 0, "total": int(opts.get("size", -1)) if int(opts.get("size", 0)) > 0 else -1,
		"speed": 0.0, "eta": -1.0, "error": "", "info": "",
		"sha256": str(opts.get("sha256", "")).strip_edges().to_lower().trim_prefix("sha256:"), "sha256_actual": "",
		"title": title, "package": pkg.duplicate(true), "auto_import": bool(opts.get("auto_import", false)),
		"created": Store.now_iso(), "finished": "", "host": MarketDlProto.host_of(u), "headers": headers,
		"provenance": opts.get("provenance", MarketPkg.provenance(pkg, u)),
		"name_fixed": name_fixed,
		"group": str(opts.get("group", "")), "group_title": str(opts.get("group_title", "")),
		"file_key": str(opts.get("file_key", "")), "label": str(opts.get("label", "")),
		"file_type": str(opts.get("file_type", "")) if not str(opts.get("file_type", "")).is_empty() else MarketPkg.file_type_of(filename),
		"collection": str(opts.get("collection", "")), "item_name": str(opts.get("item_name", "")),
		"import": (opts.get("import", {}) as Dictionary).duplicate(true) if opts.get("import") is Dictionary else {},
		"batch": bool(opts.get("batch", false)), "browser_page": str(opts.get("browser_page", "")),
		"alias_package": str(opts.get("alias_package", "")), "version": str(opts.get("version", "")),
		"flagged": bool(opts.get("flagged", false)), "no_probe": bool(opts.get("no_probe", false)),
		"name_unknown": bool(opts.get("name_unknown", false)),
		"match_tokens": (opts.get("match_tokens", []) as Array).duplicate() if opts.get("match_tokens") is Array else [],
		"expect_exts": (opts.get("expect_exts", []) as Array).duplicate() if opts.get("expect_exts") is Array else [],
	}
	_jobs.append(job)
	_index_add(job)
	var to_browser := bool(opts.get("browser", false)) or is_browser_only_url(u)
	if bool(job["flagged"]) and not to_browser:
		# browser-only source: straight to the browser unless the host may be probed / allowed us
		to_browser = bool(job["no_probe"]) or not probe_enabled or str(job["host"]) in NEVER_PROBE_HOSTS or probe_state(str(job["host"])) == "blocked"
	if to_browser:
		job["state"] = "browser"
		job["browser_only"] = true
		_arm_browser(job)
	_save_soon()
	if _bulk > 0:
		_bulk_last = job                 # one job_added + jobs_changed at the end of the batch
	else:
		job_added.emit(job)
		_pump()
	return str(job["id"])


## Another package asks for a file that a job already fetches / waits for: record that package
## on the job (installed for both when it arrives, listed in both groups).
func _attach(job: Dictionary, pkg: Dictionary, opts: Dictionary) -> void:
	var pid := str(pkg.get("id", ""))
	if pid.is_empty() or pid == str((job.get("package", {}) as Dictionary).get("id", "")):
		return
	var also: Array = job.get("also", []) if job.get("also") is Array else []
	for a: Dictionary in also:
		if str((a.get("package", {}) as Dictionary).get("id", "")) == pid:
			return
	var entry := {"package": _light_package(pkg), "file_key": str(opts.get("file_key", "")),
		"alias_package": str(opts.get("alias_package", "")), "version": str(opts.get("version", "")),
		"label": str(opts.get("label", "")), "group": str(opts.get("group", "")), "group_title": str(opts.get("group_title", ""))}
	also.append(entry)
	job["also"] = also
	_idx_push(_by_group, str(entry["group"]), job)
	_attached.append([job, str(pkg.get("title", ""))])
	_last_attached += 1
	_save_soon()
	job_updated.emit(job)


## Tell the user once per call that requested files were already on their way for another package.
func _report_attached() -> void:
	if _attached.is_empty():
		return
	if _attached.size() == 1:
		var job: Dictionary = _attached[0][0]
		if job["state"] == "browser":
			App.toast(tr("“%s” is already awaited from the browser for another package – it will count for “%s” too. Use the Downloads tab to open the website again.") % [job["title"], _attached[0][1]], "info")
		else:
			App.toast(tr("“%s” is already being downloaded for another package – it will count for “%s” too.") % [job["title"], _attached[0][1]], "info")
	else:
		App.toast(tr("%d files are already being downloaded or awaited from the browser for another package – they will count for this one too.") % _attached.size(), "info")
	_attached.clear()


## Number of requested files of the last enqueue / enqueue_package(s) call that were already
## queued for another package (no new job, no new browser tab).
func last_attached() -> int:
	return _last_attached


func _bulk_begin() -> void:
	if _bulk == 0:
		_bulk_last = {}
		_attached.clear()
		_last_attached = 0
	_bulk += 1


func _bulk_end() -> void:
	_bulk -= 1
	if _bulk > 0:
		return
	if not _bulk_last.is_empty():
		job_added.emit(_bulk_last)
		_bulk_last = {}
		jobs_changed.emit()
	_report_attached()
	_pump()

# ---- indexes

func _idx_push(index: Dictionary, key: String, job: Dictionary) -> void:
	if key.is_empty():
		return
	if not index.has(key):
		index[key] = []
	var arr: Array = index[key]
	for j: Dictionary in arr:
		if is_same(j, job):
			return
	arr.append(job)


func _idx_erase(index: Dictionary, key: String, job: Dictionary) -> void:
	var arr: Variant = index.get(key)
	if not (arr is Array):
		return
	for i in range((arr as Array).size() - 1, -1, -1):
		if is_same((arr as Array)[i], job):
			(arr as Array).remove_at(i)
	if (arr as Array).is_empty():
		index.erase(key)


func _index_add(job: Dictionary) -> void:
	_by_id[str(job["id"])] = job
	_idx_push(_by_url, str(job["url"]), job)
	_idx_push(_by_dest, str(job["dest"]), job)
	_idx_push(_by_group, str(job.get("group", "")), job)
	for a: Variant in job.get("also", []):
		if a is Dictionary:
			_idx_push(_by_group, str((a as Dictionary).get("group", "")), job)


func _index_remove(job: Dictionary) -> void:
	_by_id.erase(str(job["id"]))
	_idx_erase(_by_url, str(job["url"]), job)
	_idx_erase(_by_dest, str(job["dest"]), job)
	_idx_erase(_by_group, str(job.get("group", "")), job)
	for a: Variant in job.get("also", []):
		if a is Dictionary:
			_idx_erase(_by_group, str((a as Dictionary).get("group", "")), job)


func _reindex() -> void:
	_by_id.clear()
	_by_url.clear()
	_by_dest.clear()
	_by_group.clear()
	for j in _jobs:
		_index_add(j)


func _set_dest(job: Dictionary, path: String) -> void:
	_idx_erase(_by_dest, str(job["dest"]), job)
	job["dest"] = path
	_idx_push(_by_dest, path, job)


## Removes jobs from the list by id in one pass (group removal of thousands of files).
func _drop_jobs(ids: Dictionary) -> void:
	var keep: Array[Dictionary] = []
	for j in _jobs:
		if ids.has(str(j["id"])):
			_index_remove(j)
		else:
			keep.append(j)
	_jobs = keep


func jobs() -> Array[Dictionary]:
	return _jobs.duplicate()


func get_job(id: String) -> Dictionary:
	return _by_id.get(id, {})


func pause(id: String) -> void:
	var job := get_job(id)
	if job.is_empty():
		return
	if _running.has(id):
		(_running[id]["ctl"] as _Control).request_stop("pause")
		_running[id]["pausing"] = true
		job["info"] = tr("Pausing …")
		job_updated.emit(job)
	elif job["state"] == "queued":
		_set_state(job, "paused")


func resume(id: String) -> void:
	var job := get_job(id)
	if job.is_empty() or job["state"] != "paused":
		return
	job["error"] = ""
	_set_state(job, "queued")
	_pump()


func cancel(id: String) -> void:
	var job := get_job(id)
	if job.is_empty() or str(job["state"]) in FINAL_STATES:
		return
	if _running.has(id):
		(_running[id]["ctl"] as _Control).request_stop("cancel")
		return
	_stop_unpacker(id)
	if job["state"] != "browser":
		MarketDlEngine._discard(str(job["dest"]))
	job["bytes"] = 0
	_finish(job, "canceled", "")
	_update_browser_watch()


## Restart a failed / canceled job (a partial file is resumed when possible).
func retry(id: String, force_open: bool = true) -> void:
	var job := get_job(id)
	if job.is_empty() or not (job["state"] == "failed" or job["state"] == "canceled"):
		return
	job["error"] = ""
	job["info"] = ""
	job["finished"] = ""
	if (bool(job.get("import_pending", false)) or bool(job.get("unpack_failed", false))) and FileAccess.file_exists(str(job["dest"])):
		# the file is here, its import waited for disk space (or unpacking failed): check again and import
		job["unpack_failed"] = false
		_complete(job)
		return
	if bool(job.get("browser_only", false)):
		job["state"] = "browser"
		_arm_browser(job, force_open)
		_set_state(job, "browser")
		return
	_set_state(job, "queued")
	_pump()


## Open the file (or the website's page) of a job that waits for a browser download again.
func open_in_browser(id: String) -> void:
	var job := get_job(id)
	if not job.is_empty():
		_open(browser_target(job), true)


## What the browser opens for a job: the source's page (e.g. the track on tabletopaudio.com,
## where the site's own "Save" button produces the file) or else the file itself.
static func browser_target(job: Dictionary) -> String:
	var page := str(job.get("browser_page", ""))
	return page if page.begins_with("https://") or page.begins_with("http://") else str(job.get("url", ""))


## Remove finished / failed / canceled jobs from the list (files stay).
func clear_finished() -> void:
	var drop := {}
	for j in _jobs:
		if str(j["state"]) in FINAL_STATES:
			drop[str(j["id"])] = true
	if drop.is_empty():
		return
	_drop_jobs(drop)
	_save_soon()
	jobs_changed.emit()


## Queued + running jobs (what the sidebar badge shows).
func active_count() -> int:
	var n := 0
	for j in _jobs:
		if str(j["state"]) in ACTIVE_STATES:
			n += 1
	return n

# ---- additions to the stub API

## Remove one job from the list. Running jobs are canceled first; the downloaded file stays.
func remove(id: String) -> void:
	var job := get_job(id)
	if job.is_empty():
		return
	if _running.has(id):
		job["remove_when_done"] = true
		(_running[id]["ctl"] as _Control).request_stop("cancel")
		return
	_stop_unpacker(id)
	if not (str(job["state"]) in FINAL_STATES):
		MarketDlEngine._discard(str(job["dest"]))
	_drop_jobs({id: true})
	_save_soon()
	jobs_changed.emit()


func pause_all() -> void:
	for j in _jobs.duplicate():
		if j["state"] == "queued" or j["state"] == "downloading":
			pause(str(j["id"]))


func resume_all() -> void:
	for j in _jobs.duplicate():
		if j["state"] == "paused":
			resume(str(j["id"]))


## Show the downloaded (or partial) file in Finder.
func reveal(id: String) -> void:
	var job := get_job(id)
	if job.is_empty():
		return
	var p := str(job["dest"])
	if not FileAccess.file_exists(p):
		p = MarketDlEngine.part_path(p) if FileAccess.file_exists(MarketDlEngine.part_path(p)) else p.get_base_dir()
	UI.reveal(p)


func default_dir() -> String:
	return App.ws("market", "downloads")


## Queue every direct download of a normalized package (or only `only_urls`). Returns job ids.
## A package with several files gets one named job per file, grouped by the package id: each
## file keeps its name, is imported into the package's own library collection and is recorded
## as installed on its own (see installed_files / missing_files).
func enqueue_package(pkg: Dictionary, only_urls: Array = [], auto_import: bool = true) -> PackedStringArray:
	_bulk_begin()
	var ids := _enqueue_package(pkg, only_urls, auto_import)
	_bulk_end()
	return ids


func _enqueue_package(pkg: Dictionary, only_urls: Array, auto_import: bool) -> PackedStringArray:
	var ids := PackedStringArray()
	var files := MarketPkg.selectable_files(pkg)
	# `group_always`: even a single file goes into the package's collection (gallery albums)
	var multi := files.size() > 1 or bool(pkg.get("group_always", false))
	var light := _light_package(pkg)
	var only := {}
	for u: Variant in only_urls:
		only[str(u)] = true
	for d: Dictionary in files:
		if not only.is_empty() and not only.has(str(d["url"])):
			continue
		var opts := _file_opts(pkg, d, light, auto_import)
		if multi:
			opts["title"] = MarketPkg.file_name(d)
			opts["group"] = str(pkg.get("id", ""))
			opts["group_title"] = str(pkg.get("title", ""))
			if not str(d.get("label", "")).strip_edges().is_empty():
				opts["item_name"] = str(d["label"]).strip_edges()
		var id := enqueue(str(d["url"]), opts)
		if not id.is_empty():
			ids.append(id)
	return ids


## Job options for one file of a package (browser hand-off, import hints, versions).
func _file_opts(pkg: Dictionary, d: Dictionary, light: Dictionary, auto_import: bool) -> Dictionary:
	var via_browser := MarketPkg.file_via_browser(pkg, d)
	var opts := {
		"flagged": via_browser,
		"no_probe": bool(pkg.get("no_probe", false)) or bool(d.get("requires_login", false)) or bool(d.get("name_unknown", false)),
		"filename": str(d.get("filename", "")), "sha256": str(d.get("sha256", "")), "size": int(d.get("size", 0)),
		"title": str(pkg.get("title", "")), "package": light, "auto_import": auto_import,
		"file_key": MarketPkg.file_key(d), "label": str(d.get("label", "")),
		"file_type": str(d.get("type", "")), "version": str(d.get("version", "")),
		"alias_package": str(d.get("alias_package", "")),
		"name_unknown": bool(d.get("name_unknown", false)),
		"match_tokens": d.get("match_tokens", []), "expect_exts": d.get("expect_exts", []),
	}
	if d.get("import") is Dictionary:
		opts["import"] = d["import"]
	if d.get("provenance") is Dictionary:
		opts["provenance"] = d["provenance"]
	if via_browser:
		opts["browser_page"] = MarketPkg.browser_page_for(pkg, [d])
	return opts


## Download several packages at once (multi-selection of the grid). Packages with exactly one
## selected file share one group in the Downloads tab; a browser-only source with a page template
## (Tabletop Audio) opens ONE page for all of them. Packages with several files are queued as their
## own groups. Returns the job ids.
func enqueue_packages(pkgs: Array, auto_import: bool = true) -> PackedStringArray:
	_bulk_begin()
	var ids := _enqueue_packages(pkgs, auto_import)
	_bulk_end()
	return ids


func _enqueue_packages(pkgs: Array, auto_import: bool) -> PackedStringArray:
	var ids := PackedStringArray()
	var singles: Array = []               # [[pkg, file]]
	for p: Variant in pkgs:
		if not (p is Dictionary):
			continue
		var pkg: Dictionary = p
		var sel := MarketPkg.default_selection(pkg, installed_files(str(pkg.get("id", ""))))
		var urls: Array = []
		for u: String in sel:
			if bool(sel[u]):
				urls.append(u)
		if urls.size() == 1 and not bool(pkg.get("group_always", false)):
			for d: Dictionary in MarketPkg.selectable_files(pkg):
				if str(d["url"]) == str(urls[0]):
					singles.append([pkg, d])
					break
		elif not urls.is_empty():
			ids.append_array(_enqueue_package(pkg, urls, auto_import))
	if singles.size() == 1:
		ids.append_array(_enqueue_package(singles[0][0], [str((singles[0][1] as Dictionary)["url"])], auto_import))
		return ids
	if singles.is_empty():
		return ids
	# one shared browser page per page template (all tracks of one source in one tab)
	var by_tmpl: Dictionary = {}
	for e: Array in singles:
		var tmpl := str((e[0] as Dictionary).get("browser_page_url", ""))
		if not tmpl.is_empty():
			if not by_tmpl.has(tmpl):
				by_tmpl[tmpl] = []
			(by_tmpl[tmpl] as Array).append(e[1])
	var pages := {}
	for tmpl: String in by_tmpl:
		pages[tmpl] = MarketPkg.render_browser_page(tmpl, by_tmpl[tmpl])
	var gid := "batch:" + Store.new_id().substr(0, 10)
	var names := {}
	for e: Array in singles:
		names[str((e[0] as Dictionary).get("source_name", ""))] = true
	var gtitle := I18n.t("%d packages") % singles.size()
	if names.size() == 1 and not str(names.keys()[0]).is_empty():
		gtitle = I18n.t("%s – %d packages") % [str(names.keys()[0]), singles.size()]
	for e: Array in singles:
		var pkg: Dictionary = e[0]
		var d: Dictionary = e[1]
		var opts := _file_opts(pkg, d, _light_package(pkg), auto_import)
		opts["group"] = gid
		opts["group_title"] = gtitle
		opts["batch"] = true
		var tmpl := str(pkg.get("browser_page_url", ""))
		if pages.has(tmpl) and str(opts.get("browser_page", "")).begins_with("http"):
			opts["browser_page"] = pages[tmpl]
		var id := enqueue(str(d["url"]), opts)
		if not id.is_empty():
			ids.append(id)
	return ids


## Package without the bulky parts (description, previews, the file list of multi-file packages:
## an album package lists thousands of images) – stored on every job of the queue.
static func _light_package(pkg: Dictionary) -> Dictionary:
	var p := {}
	for k: Variant in pkg:
		var ks := str(k)
		if ks.begins_with("_") or ks == "preview_urls" or ks == "download_urls" or ks == "mixed_files":
			continue
		p[k] = pkg[k].duplicate(true) if (pkg[k] is Dictionary or pkg[k] is Array) else pkg[k]
	p["description"] = str(p.get("description", "")).substr(0, 300)
	var files: Array = pkg.get("download_urls", []) if pkg.get("download_urls") is Array else []
	p["files_count"] = int(pkg.get("files_count", files.size())) if files.is_empty() else files.size()
	p["download_urls"] = files.duplicate(true) if files.size() <= 1 else []
	return p


## Jobs of one package (group), oldest first.
func package_jobs(package_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for j in _jobs:
		if str(j.get("group", "")) == package_id or (str(j.get("group", "")).is_empty() and str((j.get("package", {}) as Dictionary).get("id", "")) == package_id and not package_id.is_empty()):
			out.append(j)
		elif not package_id.is_empty() and j.get("also") is Array:
			for a: Dictionary in j["also"]:
				if str((a.get("package", {}) as Dictionary).get("id", "")) == package_id:
					out.append(j)
					break
	return out


## Jobs of a group (exactly `group == group_id`, multi-file downloads only).
func group_jobs(group_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if group_id.is_empty():
		return out
	out.assign(_by_group.get(group_id, []))
	return out


## Overall progress of several jobs:
## {files, done, failed, canceled, active, paused, bytes, total (-1 unknown), fraction, speed}
static func summarize(jobs: Array) -> Dictionary:
	var r := {"files": jobs.size(), "done": 0, "failed": 0, "canceled": 0, "active": 0, "paused": 0, "browser": 0, "bytes": 0, "total": 0, "fraction": 0.0, "speed": 0.0}
	var unknown := false
	for j: Dictionary in jobs:
		var st := str(j.get("state", ""))
		match st:
			"browser":
				r["browser"] += 1
			"done":
				r["done"] += 1
			"failed":
				r["failed"] += 1
			"canceled":
				r["canceled"] += 1
			"paused":
				r["paused"] += 1
		if st in ACTIVE_STATES:
			r["active"] += 1
		if st == "canceled":
			continue
		var total := int(j.get("total", -1))
		var bytes := int(j.get("bytes", 0))
		if st == "done":
			total = maxi(total, bytes)
			bytes = total
		if total <= 0:
			unknown = true
		else:
			r["total"] += total
			r["bytes"] += mini(bytes, total)
		r["speed"] += float(j.get("speed", 0.0)) if st == "downloading" else 0.0
	var counted: int = int(r["files"]) - int(r["canceled"])
	if not unknown and int(r["total"]) > 0:
		r["fraction"] = float(r["bytes"]) / float(r["total"])
	elif counted > 0:
		r["fraction"] = float(r["done"]) / float(counted)
	if unknown:
		r["total"] = -1
	return r


func pause_group(group_id: String) -> void:
	for j in group_jobs(group_id):
		if j["state"] == "queued" or j["state"] == "downloading":
			pause(str(j["id"]))


func resume_group(group_id: String) -> void:
	for j in group_jobs(group_id):
		if j["state"] == "paused":
			resume(str(j["id"]))


func retry_group(group_id: String) -> void:
	for j in group_jobs(group_id):
		if j["state"] == "failed" or j["state"] == "canceled":
			retry(str(j["id"]), false)      # a shared browser page opens once for the group


func cancel_group(group_id: String) -> void:
	for j in group_jobs(group_id):
		cancel(str(j["id"]))


## Remove every job of a group from the list (running ones are canceled; files stay).
func remove_group(group_id: String) -> void:
	var drop := {}
	for j in group_jobs(group_id):
		var id := str(j["id"])
		if _running.has(id) or str(j.get("group", "")) != group_id:
			if str(j.get("group", "")) == group_id:
				remove(id)          # running: canceled first, removed when its thread ends
			else:
				_detach(j, group_id)   # a shared file stays for its own package
			continue
		_stop_unpacker(id)
		if not (str(j["state"]) in FINAL_STATES):
			MarketDlEngine._discard(str(j["dest"]))
		drop[id] = true
	if not drop.is_empty():
		_drop_jobs(drop)
		_save_soon()
		jobs_changed.emit()


func _detach(job: Dictionary, group_id: String) -> void:
	var also: Array = job.get("also", [])
	for i in range(also.size() - 1, -1, -1):
		if str((also[i] as Dictionary).get("group", "")) == group_id:
			also.remove_at(i)
	_idx_erase(_by_group, group_id, job)
	_save_soon()
	jobs_changed.emit()


## Installed files of a package: file_key -> {filename, url, size, date, version}.
## Older records (only `files` paths) are mapped by their file names.
func installed_files(package_id: String) -> Dictionary:
	var rec: Dictionary = _installed.get(package_id, {})
	var out: Dictionary = (rec.get("items", {}) as Dictionary).duplicate() if rec.get("items") is Dictionary else {}
	for f in rec.get("files", []):
		var key := str(f).get_file().to_lower()
		if not key.is_empty() and not out.has(key):
			out[key] = {"filename": str(f).get_file(), "url": "", "size": 0, "date": str(rec.get("date", "")), "version": str(rec.get("version", ""))}
	return out


func is_file_installed(package_id: String, file: Dictionary) -> bool:
	return installed_files(package_id).has(MarketPkg.file_key(file))


## Direct files of `pkg` that are not installed yet (to fetch the rest later).
func missing_files(pkg: Dictionary) -> Array:
	var inst := installed_files(str(pkg.get("id", "")))
	var out: Array = []
	for d: Dictionary in MarketPkg.selectable_files(pkg):
		if not inst.has(MarketPkg.file_key(d)):
			out.append(d)
	return out


## Installed version of one file when a newer one is offered ("" = no update): compares the file's
## `version` (FA "v1.14") or, for unversioned files, the id in its URL (a new upload changes it).
func file_update(package_id: String, file: Dictionary) -> String:
	return file_update_in(installed_files(package_id), file)


## file_update() with the package's installed_files() at hand (lists: they are put together once, not per file).
static func file_update_in(installed: Dictionary, file: Dictionary) -> String:
	var rec: Variant = installed.get(MarketPkg.file_key(file))
	if not (rec is Dictionary):
		return ""
	var v := str(file.get("version", ""))
	var iv := str((rec as Dictionary).get("version", ""))
	if not v.is_empty():
		if not iv.is_empty() and iv != v:
			return iv
		return ""
	var uid := MarketPkg.url_id(str(file.get("url", "")))
	var iuid := str((rec as Dictionary).get("url_id", ""))
	if not uid.is_empty() and not iuid.is_empty() and uid != iuid:
		return iuid if not iv.is_empty() else "?"
	return ""


## Files of `pkg` that are installed in an older version (see file_update).
func updated_files(pkg: Dictionary) -> Array:
	var out: Array = []
	var inst := installed_files(str(pkg.get("id", "")))
	if inst.is_empty():
		return out
	for d: Dictionary in MarketPkg.selectable_files(pkg):
		if not file_update_in(inst, d).is_empty():
			out.append(d)
	return out


## file_key -> package id of every installed file of a source (gallery images are installed
## through album packages; the gallery marks them whatever package fetched them).
func installed_file_keys(source_id: String) -> Dictionary:
	var out := {}
	var pre := source_id + ":"
	for pid: String in _installed:
		if not pid.begins_with(pre):
			continue
		var items: Variant = (_installed[pid] as Dictionary).get("items")
		if items is Dictionary:
			for k: String in items:
				if not out.has(k):
					out[k] = pid
	return out


## Older Tabletop Audio package ids were the track's `key`, which the site reused for two tracks.
## Packages that carry `legacy_id` take over an installed record stored under that id when the
## record's file belongs to them (same numeric file prefix). Returns the number of moved records.
func migrate_legacy_ids(pkgs: Array) -> int:
	var moved := 0
	for p: Variant in pkgs:
		if not (p is Dictionary):
			continue
		var pkg: Dictionary = p
		var old := str(pkg.get("legacy_id", ""))
		var pid := str(pkg.get("id", ""))
		if old.is_empty() or old == pid or _installed.has(pid) or not _installed.has(old):
			continue
		var prefix := ""
		for d: Dictionary in MarketPkg.files(pkg):
			prefix = str(d.get("filename", "")).get_slice("_", 0) + "_"
			break
		var rec: Dictionary = _installed[old]
		var mine := false
		for f in rec.get("files", []):
			if str(f).get_file().begins_with(prefix):
				mine = true
		var items: Variant = rec.get("items")
		if items is Dictionary:
			for k: String in items:
				if str((items[k] as Dictionary).get("filename", k)).begins_with(prefix):
					mine = true
		if not mine:
			continue
		_installed[pid] = rec
		_installed.erase(old)
		moved += 1
	if moved > 0:
		_save_installed_soon()
	return moved


## Library collection of a package ("" if none was created yet).
func package_collection(package_id: String) -> String:
	return str((_installed.get(package_id, {}) as Dictionary).get("collection", ""))


## Record one finished file of a package (file_key / filename / url / size) as installed.
func mark_file_installed(pkg: Dictionary, file: Dictionary, path: String = "", collection: String = "") -> void:
	var pid := str(pkg.get("id", ""))
	if pid.is_empty():
		return
	var rec := _record(pkg)
	var key := str(file.get("file_key", ""))
	if key.is_empty():
		key = MarketPkg.file_key(file)
	if key.is_empty():
		key = path.get_file().to_lower()
	var items: Dictionary = rec["items"]
	var version := str(file.get("version", ""))
	var entry := {
		"filename": str(file.get("filename", path.get_file())), "url": str(file.get("url", "")),
		"size": int(file.get("size", 0)), "date": Store.now_iso(),
		"version": version if not version.is_empty() else str(pkg.get("version", "")),
	}
	var uid := MarketPkg.url_id(str(file.get("url", "")))
	if not uid.is_empty():
		entry["url_id"] = uid
	items[key] = entry
	if not path.is_empty() and not rec["files"].has(path):
		rec["files"].append(path)
	if not collection.is_empty():
		rec["collection"] = collection
	_installed[pid] = rec
	# a gallery image fetched through its album package also counts as installed on its own
	var alias := str(file.get("alias_package", ""))
	if not alias.is_empty() and alias != pid:
		var arec: Dictionary = _installed.get(alias, {})
		if not (arec.get("items") is Dictionary):
			arec["items"] = {}
		if not (arec.get("files") is Array):
			arec["files"] = []
		arec["title"] = str(file.get("label", file.get("filename", "")))
		arec["date"] = Store.now_iso()
		arec["version"] = ""
		arec["via"] = pid
		(arec["items"] as Dictionary)[key] = entry.duplicate()
		if not path.is_empty() and not (arec["files"] as Array).has(path):
			(arec["files"] as Array).append(path)
		_installed[alias] = arec
	_save_installed_soon()
	installed_changed.emit(pid)
	if not alias.is_empty() and alias != pid:
		installed_changed.emit(alias)


## installed.json is written at most every half second (a big album finishes many files per second).
func _save_installed_soon() -> void:
	_inst_path = App.ws("market", "installed.json")
	if _inst_timer != null and is_inside_tree():
		if _inst_timer.is_stopped():
			_inst_timer.start()
	else:
		flush_installed()


## Write a pending installed.json now (also on exit and before a workspace switch).
func flush_installed() -> void:
	if _inst_path.is_empty():
		return
	var path := _inst_path
	_inst_path = ""
	if _inst_timer != null:
		_inst_timer.stop()
	Store.write_json(path, _installed)


func _record(pkg: Dictionary) -> Dictionary:
	var rec: Dictionary = _installed.get(str(pkg.get("id", "")), {})
	if not (rec.get("files") is Array):
		rec["files"] = []
	if not (rec.get("items") is Dictionary):
		rec["items"] = {}
	rec["title"] = str(pkg.get("title", ""))
	rec["version"] = str(pkg.get("version", ""))
	rec["date"] = Store.now_iso()
	return rec


func is_installed(package_id: String) -> bool:
	return _installed.has(package_id)


## Version string recorded when the package was installed ("" if not installed or unversioned).
func installed_version(package_id: String) -> String:
	return str((_installed.get(package_id, {}) as Dictionary).get("version", ""))


## Record a package as installed (called automatically for finished jobs with a package; the
## marketplace also calls it for watched-folder imports).
func mark_installed(pkg: Dictionary, files: Array = []) -> void:
	var pid := str(pkg.get("id", ""))
	if pid.is_empty():
		return
	var rec := _record(pkg)
	for f in files:
		if not rec["files"].has(str(f)):
			rec["files"].append(str(f))
		# a file named like one of the package's files counts as that file (browser downloads)
		var key := str(f).get_file().to_lower()
		if not key.is_empty() and not (rec["items"] as Dictionary).has(key):
			rec["items"][key] = {"filename": str(f).get_file(), "url": "", "size": 0, "date": Store.now_iso(), "version": str(pkg.get("version", ""))}
	_installed[pid] = rec
	_save_installed_soon()
	installed_changed.emit(pid)

# ================================================================ scheduling

func _pump() -> void:
	if _quitting or not autostart:
		return
	var per_host := {}
	for id in _running:
		var rj := get_job(id)
		var h := str(rj.get("host", ""))
		per_host[h] = int(per_host.get(h, 0)) + 1
	for job in _jobs.duplicate():
		if job["state"] != "queued":
			continue
		if bool(job.get("fetched", false)):
			job.erase("fetched")
			if FileAccess.file_exists(str(job["dest"])):
				_complete(job)        # it was finished while the app closed: only the import is missing
				continue
		if is_browser_only_url(str(job["url"])):
			_to_browser(job)      # the host refused another file of the queue: no new request
			continue
		var host := str(job["host"])
		var probe := false
		if bool(job.get("flagged", false)):
			# browser-only source: one probe per host and period decides for all of its files
			match probe_state(host):
				"blocked":
					_to_browser(job)
					continue
				"due":
					if _probing.has(host):
						continue          # wait for the running probe
					probe = true
		if _running.size() >= MAX_PARALLEL:
			continue
		if int(per_host.get(host, 0)) >= MAX_PER_HOST:
			continue
		per_host[host] = int(per_host.get(host, 0)) + 1
		if probe:
			_probing[host] = str(job["id"])
			job["probe"] = true
		_start(job)
	if _running.is_empty():
		_timer.stop()
	elif _timer.is_stopped():
		_timer.start()


func _start(job: Dictionary) -> void:
	var ctl := _Control.new()
	var thread := Thread.new()
	var id := str(job["id"])
	ctl.set_progress(int(job["bytes"]), int(job["total"]))
	_running[id] = {"thread": thread, "ctl": ctl, "last_bytes": -1, "last_ms": Time.get_ticks_msec()}
	job["error"] = ""
	job["info"] = ""
	job["speed"] = 0.0
	job["eta"] = -1.0
	_set_state(job, "downloading")
	var spec := {"url": job["url"], "dest": job["dest"], "sha256": job["sha256"], "headers": (job["headers"] as Array).duplicate()}
	var env := engine_options.duplicate()
	env["make_transport"] = transport_factory
	env["stop"] = ctl.stop_reason
	env["progress"] = ctl.set_progress
	env["phase"] = ctl.set_phase
	thread.start(_thread_main.bind(id, spec, env, ctl))


func _thread_main(id: String, spec: Dictionary, env: Dictionary, ctl: _Control) -> void:
	ctl.set_result(MarketDlEngine.run(spec, env))     # kept there: _stop_all_threads() reads it when this call comes too late
	_on_thread_done.call_deferred(id, ctl)


func _on_thread_done(id: String, ctl: _Control) -> void:
	if not _running.has(id) or _running[id]["ctl"] != ctl:
		return
	var entry: Dictionary = _running[id]
	var result := ctl.result()
	(entry["thread"] as Thread).wait_to_finish()
	_running.erase(id)
	var job := get_job(id)
	if job.is_empty():
		_pump()
		return
	job["bytes"] = int(result.get("bytes", 0))
	if int(result.get("total", -1)) >= 0:
		job["total"] = int(result["total"])
	job["speed"] = 0.0
	job["eta"] = -1.0
	job["info"] = ""
	if bool(job.get("probe", false)):
		job.erase("probe")
		var host := str(job["host"])
		_probing.erase(host)
		if bool(result.get("browser_only", false)):
			_record_probe(host, false)
		elif str(result.get("state", "")) == "done":
			_record_probe(host, true)
	match str(result.get("state", "failed")):
		"done":
			job["sha256_actual"] = str(result.get("sha256", ""))
			_adopt_server_filename(job, str(result.get("suggested_filename", "")))
			_complete(job)
		"paused":
			if _quitting:
				job["state"] = "queued"      # interrupted by app exit: continue on next start
			else:
				_set_state(job, "paused")
		"canceled":
			if bool(job.get("remove_when_done", false)):
				_drop_jobs({id: true})
				_save_soon()
				jobs_changed.emit()
			else:
				_finish(job, "canceled", "")
		_:
			if bool(result.get("browser_only", false)) and not _quitting:
				# bot / hotlink protection: hand the file to the user's browser and pick it up
				# from the Downloads folder (never work around the site's access control)
				note_browser_host(str(job["url"]))
				_to_browser(job)
				App.toast(tr("“%s”: the website only allows downloads in a browser – it was opened there; the file is imported automatically as soon as it is in your Downloads folder.") % job["title"], "info")
			else:
				_finish(job, "failed", str(result.get("error", I18n.t("Unknown error"))))
				App.toast(tr("Download failed: %s – %s") % [job["title"], job["error"]], "error")
	_pump()


## If the caller did not fix a file name and the server supplied one (Content-Disposition),
## rename the finished file accordingly.
func _adopt_server_filename(job: Dictionary, suggested: String) -> void:
	if bool(job.get("name_fixed", false)) or suggested.is_empty() or suggested == job["filename"]:
		return
	var dest := str(job["dest"])
	var target := _unique_dest(dest.get_base_dir(), suggested)
	if DirAccess.rename_absolute(dest, target) == OK:
		_set_dest(job, target)
		job["filename"] = target.get_file()


## Ask before archives without rules are imported (off in headless runs; tests switch it on).
var ask_unpack := DisplayServer.get_name() != "headless"


## Unpack rules for a job: the user's answer, else those of the package / source. `ask` = nobody has said anything that
## fits this archive. sources: MarketSources.load_all() at hand (several jobs in a row).
func unpack_rules(job: Dictionary, sources: Array[Dictionary] = []) -> Dictionary:
	if job.get("unpack") is Array:
		return {"rules": job["unpack"], "ask": false}
	var pkg: Dictionary = job.get("package", {})
	var rules: Array = pkg.get("unpack", []) if pkg.get("unpack") is Array else []
	var dest := str(job["dest"])
	if not LibArchive.is_archive(dest):
		return {"rules": [], "ask": false}
	# rules remembered since the package was listed
	var src := MarketSources.find(sources if not sources.is_empty() else MarketSources.load_all(), str(pkg.get("source_id", ""))) if rules.is_empty() and not pkg.is_empty() else {}
	if not src.is_empty():
		rules = src.get("unpack", [])
	if not ask_unpack or pkg.is_empty() or not str((job.get("import", {}) as Dictionary).get("category", "")).is_empty():
		return {"rules": rules, "ask": false}
	var a := analysis(job)
	var ask: bool = str(a["error"]).is_empty() and not bool(a["known"]) and not (a["groups"] as Array).is_empty() and not LibUnpack.covers(rules, a)
	return {"rules": rules, "ask": ask}


## What is in the job's archive (LibUnpack.analyze), kept with the job until it is finished; never saved.
func analysis(job: Dictionary) -> Dictionary:
	if not (job.get("analysis") is Dictionary):
		job["analysis"] = LibUnpack.analyze(str(job["dest"]))
	return job["analysis"]


## 7z / RAR archives have to be unpacked before the app can look inside (LibArchive, seconds to minutes), a big ZIP takes a
## moment too: that happens on a thread, then _complete() goes on. The importer uses the same unpacked folder.
var _unpackers: Dictionary = {}          # job id -> {thread: Thread, ctl: _Control}


func _needs_unpacking(job: Dictionary) -> bool:
	return ask_unpack and not (job.get("unpack") is Array) and not (job.get("package", {}) as Dictionary).is_empty() \
		and LibArchive.is_archive(str(job["dest"])) and not LibArchive.is_ready(str(job["dest"]), App.cache_dir("import_tmp"))


## unpack_rules() has to look into the archive, and nobody has done it yet.
func _needs_analysis(job: Dictionary) -> bool:
	return ask_unpack and not (job.get("analysis") is Dictionary) and not (job.get("unpack") is Array) and not (job.get("package", {}) as Dictionary).is_empty() \
		and LibArchive.is_archive(str(job["dest"])) and str((job.get("import", {}) as Dictionary).get("category", "")).is_empty()


func _unpack(job: Dictionary) -> void:
	var id := str(job["id"])
	if _unpackers.has(id):
		return
	var look := _needs_analysis(job)
	var unpack := _needs_unpacking(job)
	if unpack:
		job["info"] = tr("unpacking …")
	job["looking"] = true                    # closed meanwhile: _load() goes on with it
	_set_state(job, "importing")
	var path := str(job["dest"])
	var base := App.cache_dir("import_tmp")
	var t := Thread.new()
	var ctl := _Control.new()
	_unpackers[id] = {"thread": t, "ctl": ctl}
	t.start(func() -> void:
		var err := LibArchive.unpack(path, base, func() -> bool: return not ctl.stop_reason().is_empty()) if unpack else ""
		var found := LibUnpack.analyze(path) if look and err.is_empty() and ctl.stop_reason().is_empty() else {}
		_unpacked.call_deferred(id, err, found))


func _stop_unpacker(id: String) -> void:
	if _unpackers.has(id):
		(_unpackers[id]["ctl"] as _Control).request_stop("cancel")


func _unpacked(id: String, err: String, found: Dictionary = {}) -> void:
	if _unpackers.has(id):
		(_unpackers[id]["thread"] as Thread).wait_to_finish()
		_unpackers.erase(id)
	var job := get_job(id)
	if job.is_empty() or _quitting or job["state"] != "importing":
		return
	job["info"] = ""
	job.erase("looking")
	if err.is_empty():
		if not found.is_empty():
			job["analysis"] = found
		_complete(job)
		return
	job["unpack_failed"] = true              # "Try again" works with the file that is here
	_finish(job, "failed", err)
	App.toast("“%s”: %s" % [job["title"], err], "error")


## Ask (again) what is in an archive that waits for the answer.
func request_review(id: String) -> void:
	var job := get_job(id)
	if job.is_empty() or job["state"] != "review":
		return
	if _needs_unpacking(job) or _needs_analysis(job):      # after a restart, or its scratch folder is gone (cache emptied)
		_unpack(job)
	else:
		review_requested.emit(job)


## The user said what is in the archive. remember: keep the rules in the source's file. Other waiting files of the same
## source that the rules fit are imported too.
func finish_review(id: String, rules: Array, remember: bool = false) -> void:
	var job := get_job(id)
	if job.is_empty() or job["state"] != "review":
		return
	var sid := str((job.get("package", {}) as Dictionary).get("source_id", ""))
	if remember and not rules.is_empty():
		var list := MarketSources.load_all()
		var src := MarketSources.find(list, sid)
		if not src.is_empty() and str(src.get("repo", "")).is_empty():
			var new_files := rules.map(func(x: Dictionary) -> String: return str(x["files"]))
			var kept: Array = (src["unpack"] as Array).filter(func(x: Variant) -> bool: return x is Dictionary and not new_files.has(str((x as Dictionary).get("files", ""))))
			var all: Array = rules.duplicate(true) + kept
			# "*" means every file: it only counts where nothing else fits
			src["unpack"] = all.filter(func(x: Dictionary) -> bool: return str(x["files"]) != "*") + all.filter(func(x: Dictionary) -> bool: return str(x["files"]) == "*")
			MarketSources.save_all(list)
	job["unpack"] = rules
	_complete(job)
	if remember:
		var sources := MarketSources.load_all()
		for j in _jobs.duplicate():
			if j["state"] == "review" and not _needs_unpacking(j) and str((j.get("package", {}) as Dictionary).get("source_id", "")) == sid and not bool(unpack_rules(j, sources)["ask"]):
				_complete(j)


func _complete(job: Dictionary) -> void:
	var pkg: Dictionary = job.get("package", {})
	var group := str(job.get("group", ""))
	var dest := str(job["dest"])
	if dest.get_extension().to_lower() == DmcPack.EXT and bool(job.get("auto_import", false)) and is_inside_tree():
		# a Table Imp package: its import preview (or the language install) shows what it brings
		PkgImportDialog.open.call_deferred(get_tree().root, dest)
	var col := ""
	# documents (PDF …) and unknown formats stay in the downloads folder
	var importable := MarketPkg.importable(dest)
	if bool(job["auto_import"]) and (dest.get_extension().to_lower() == "json" or LibArchive.is_archive(dest)) and (pkg.get("content_types", []) as Array).has("theme"):
		var look := AppLooks.install(dest)
		if not look.has("error"):
			importable = false              # a packed design: its pictures are not for the library
		if look.has("error") and importable:
			pass                             # an archive of something else
		elif look.has("error"):
			App.toast("“%s”: %s" % [job["title"], look["error"]], "warning")
		else:
			App.toast(tr("Design “%s” installed. Choose it in the settings under “Language & appearance”.") % look["name"], "success")
	if bool(job["auto_import"]) and not importable:
		job["kept"] = true
	if bool(job["auto_import"]) and importable:
		# multi-GB archives: the import copies their contents into the library (the archive stays)
		var need := import_space_needed(dest, space_check_min)
		var free := int(space_left_fn.call()) if need > 0 else -1
		if need > 0 and free >= 0 and free < need:
			job["import_pending"] = true
			_finish(job, "failed", tr("Not enough free disk space to import it: about %s are needed, %s are free. Free up space, then press “Try again”.") % [Store.human_size(need), Store.human_size(free)])
			if group.is_empty():
				App.toast(tr("“%s” was not imported: not enough free disk space (about %s needed, %s free). The file is kept – free up space and press “Try again” in the Downloads tab.") % [job["title"], Store.human_size(need), Store.human_size(free)], "warning")
			else:
				_group_toast(group)          # one toast for the package, not one per file
			return
		job["import_pending"] = false
		if _needs_unpacking(job) or _needs_analysis(job):
			_unpack(job)
			return
		var unpack := unpack_rules(job)
		if bool(unpack["ask"]):
			job["bytes"] = maxi(int(job.get("bytes", 0)), int(job.get("total", 0)))
			_set_state(job, "review")
			review_requested.emit(job)
			return
		_set_state(job, "importing")
		var prov: Dictionary = job.get("provenance", {})
		var opts := {"source": prov}
		if not (unpack["rules"] as Array).is_empty():
			opts["unpack"] = unpack["rules"]
		# import hints of the source (gallery: category, px per cell, footprint, album tags)
		var imp: Variant = job.get("import", {})
		if imp is Dictionary:
			for k: String in ["category", "meta", "tags"]:
				if (imp as Dictionary).has(k):
					opts[k] = (imp as Dictionary)[k]
		# what the marketplace knows about the package: its biome as a tag, the kind of a single picture
		var tags: Array = (opts.get("tags", []) as Array).duplicate() if opts.get("tags") is Array else []
		for b: Variant in (pkg.get("biome", []) if pkg.get("biome") is Array else []):
			var label := MarketRules.biome_text([b])
			if not label.is_empty() and not tags.has(label):
				tags.append(label)
		if not tags.is_empty():
			opts["tags"] = tags
		if bool(pkg.get("types_given", false)) and not opts.has("category") and dest.get_extension().to_lower() in MarketPkg.IMAGE_EXTS:
			for t: Variant in pkg.get("content_types", []):
				var as_key := LibUnpack.target(t)
				if not as_key.is_empty() and not str(LibUnpack.TARGETS[as_key][0]).is_empty():
					opts["category"] = str(LibUnpack.TARGETS[as_key][0])
					break
		var ext := dest.get_extension().to_lower()
		var plain := ext in MarketPkg.AUDIO_EXTS or ext in MarketPkg.IMAGE_EXTS or ext in MarketPkg.VIDEO_EXTS
		if not group.is_empty() and not pkg.is_empty() and not bool(job.get("batch", false)):
			# multi-file package: every file goes into the package's collection; plain media keep
			# the file's own name (or the name the source gives it)
			col = _package_collection_for(pkg)
			if not col.is_empty():
				opts["collection"] = col
			if plain and not str(job.get("item_name", "")).is_empty():
				opts["name"] = str(job["item_name"])
			# one summary toast per package (_group_toast) instead of one per file; import
			# problems are still reported
			opts["errors_only"] = true
		elif plain and not pkg.is_empty() and MarketPkg.direct_downloads(pkg).size() <= 1 and int(pkg.get("files_count", 1)) <= 1 and not str(pkg.get("title", "")).strip_edges().is_empty():
			# a package that is one plain media file (track, picture, video map) keeps its title;
			# archives are named by their contents
			opts["name"] = str(pkg["title"]).strip_edges()
		Library.import_paths(PackedStringArray([dest]), opts)
	if not pkg.is_empty():
		var file := {"file_key": str(job.get("file_key", "")), "filename": dest.get_file(), "url": str(job["url"]), "size": maxi(int(job.get("total", 0)), int(job.get("bytes", 0))),
			"version": str(job.get("version", "")), "alias_package": str(job.get("alias_package", "")), "label": str(job.get("label", ""))}
		if str(file["file_key"]).is_empty():
			file["file_key"] = MarketPkg.file_key({"filename": str(job.get("filename", "")), "url": str(job["url"])})
		mark_file_installed(pkg, file, dest, col)
	# the same file was requested by other packages too (shared Patreon parts): installed for them
	var also_groups: Array = []
	for a: Variant in job.get("also", []):
		if not (a is Dictionary):
			continue
		var ad: Dictionary = a
		var apkg: Dictionary = ad.get("package", {}) if ad.get("package") is Dictionary else {}
		if apkg.is_empty():
			continue
		var af := {"file_key": str(ad.get("file_key", "")), "filename": dest.get_file(), "url": str(job["url"]), "size": maxi(int(job.get("total", 0)), int(job.get("bytes", 0))),
			"version": str(ad.get("version", "")), "alias_package": str(ad.get("alias_package", "")), "label": str(ad.get("label", ""))}
		if str(af["file_key"]).is_empty():
			af["file_key"] = MarketPkg.file_key({"filename": str(job.get("filename", "")), "url": str(job["url"])})
		mark_file_installed(apkg, af, dest, "")
		if not str(ad.get("group", "")).is_empty() and str(ad["group"]) != group:
			also_groups.append(str(ad["group"]))
	_finish(job, "done", "")
	for g: String in also_groups:
		_group_toast(g)
	if not group.is_empty():
		_group_toast(group)
	elif bool(job.get("kept", false)):
		App.toast(tr("“%s” downloaded – kept in the downloads folder (the library cannot import this file type).") % job["title"], "success")
	elif bool(job["auto_import"]):
		App.toast(tr("“%s” downloaded – importing it into the library.") % job["title"], "success")
	else:
		App.toast(tr("“%s” downloaded.") % job["title"], "success")


## Free bytes an import of `path` needs on the workspace volume (0 = small file, not checked): the
## unpacked size of a ZIP (+10 %) or twice the file size when that is unknown, plus headroom.
static func import_space_needed(path: String, min_bytes: int = SPACE_CHECK_BYTES) -> int:
	var size := MarketFolderWatch.file_size(path)
	if size < min_bytes or size <= 0:
		return 0
	var need := size * (2 if path.get_extension().to_lower() in ["zip", "dungeondraft_pack"] or not LibArchive.is_archive(path) else 3)      # 7z / RAR: + the scratch folder
	if path.get_extension().to_lower() == "zip":
		var sizes := LibImport.zip_entry_sizes(path)
		if not sizes.is_empty():
			var sum := 0
			for k: Variant in sizes:
				sum += int(sizes[k])
			need = int(float(sum) * 1.1)
	return need + SPACE_HEADROOM


## One toast per package once none of its files is queued / running any more.
func _group_toast(group: String) -> void:
	var jobs := group_jobs(group)
	var sum := summarize(jobs)
	if int(sum["active"]) > 0 or jobs.is_empty():
		return
	var title := str(jobs[0].get("group_title", jobs[0].get("title", "")))
	var counted: int = int(sum["files"]) - int(sum["canceled"])
	var no_space := 0
	for j in jobs:
		if j["state"] == "failed" and bool(j.get("import_pending", false)):
			no_space += 1
	if no_space > 0:
		App.toast(tr("“%s”: %d of %d files imported, %d wait for free disk space (the files are kept) – free up space and press “Try again” in the Downloads tab.") % [title, int(sum["done"]), counted, no_space], "warning")
	elif int(sum["failed"]) > 0:
		App.toast(tr("“%s”: %d of %d files downloaded, %d failed – retry them in the “Downloads” tab.") % [title, sum["done"], counted, sum["failed"]], "warning")
	elif int(sum["paused"]) == 0:
		App.toast(tr("“%s”: %d files downloaded and imported into the library.") % [title, sum["done"]], "success")


## Library collection that receives the files of a multi-file package (created on first use,
## reused for later files – also when the rest is fetched later).
func _package_collection_for(pkg: Dictionary) -> String:
	var pid := str(pkg.get("id", ""))
	var known := package_collection(pid)
	if not known.is_empty():
		for c: Dictionary in Library.collections():
			if str(c.get("id", "")) == known:
				return known
	var title := str(pkg.get("collection_title", "")).strip_edges()
	if title.is_empty():
		title = str(pkg.get("title", "")).strip_edges()
	if title.is_empty():
		return ""
	# another package of the same source may already have created this collection
	for c: Dictionary in Library.collections():
		if str(c.get("name", "")) == title and str((c.get("source", {}) as Dictionary).get("source_id", "")) == str(pkg.get("source_id", "")) and not str(pkg.get("source_id", "")).is_empty():
			var rec0 := _record(pkg)
			rec0["collection"] = str(c.get("id", ""))
			_installed[pid] = rec0
			_save_installed_soon()
			return str(c.get("id", ""))
	var meta: Dictionary = Library.create_collection(title, {"id": title, "source": MarketPkg.provenance(pkg, ""),
		"description": str(pkg.get("description", "")).substr(0, 300)})
	var cid := str(meta.get("id", ""))
	if not cid.is_empty() and not pid.is_empty():
		var rec := _record(pkg)
		rec["collection"] = cid
		_installed[pid] = rec
		_save_installed_soon()
	return cid


func _finish(job: Dictionary, state: String, error: String) -> void:
	job["state"] = state
	job["error"] = error
	job["finished"] = Store.now_iso()
	job["speed"] = 0.0
	job["eta"] = -1.0
	job.erase("analysis")
	job.erase("looking")
	_save_soon()
	job_updated.emit(job)
	job_finished.emit(job)


func _set_state(job: Dictionary, state: String) -> void:
	job["state"] = state
	_save_soon()
	job_updated.emit(job)


## Main-thread poll of the worker controls: progress, speed (smoothed), ETA. 4 Hz.
func _tick() -> void:
	var now := Time.get_ticks_msec()
	for id in _running:
		var entry: Dictionary = _running[id]
		var job := get_job(id)
		if job.is_empty():
			continue
		var snap: Dictionary = (entry["ctl"] as _Control).snapshot()
		var bytes := int(snap["bytes"])
		var changed := false
		var last_bytes := int(entry["last_bytes"])
		var dt := (now - int(entry["last_ms"])) / 1000.0
		if last_bytes < 0:
			entry["last_bytes"] = bytes
			entry["last_ms"] = now
		elif dt >= 0.5:
			var inst := maxf(0.0, float(bytes - last_bytes) / dt)
			var prev := float(job["speed"])
			job["speed"] = inst if prev <= 0.0 else lerpf(prev, inst, 0.35)
			if bytes == last_bytes and inst <= 0.0 and prev < 1.0:
				job["speed"] = 0.0
			entry["last_bytes"] = bytes
			entry["last_ms"] = now
			changed = true
		if bytes != int(job["bytes"]) or int(snap["total"]) != int(job["total"]):
			job["bytes"] = bytes
			if int(snap["total"]) >= 0:
				job["total"] = int(snap["total"])
			changed = true
		var total := int(job["total"])
		job["eta"] = float(total - bytes) / float(job["speed"]) if total > 0 and float(job["speed"]) > 1.0 else -1.0
		var phase := str(snap["phase"])
		var info := str(snap["info"]) if phase == "waiting" else ""
		if phase == "verifying" and job["state"] == "downloading":
			job["state"] = "verifying"
			changed = true
		elif phase == "downloading" and job["state"] == "verifying":
			job["state"] = "downloading"
			changed = true
		if info != str(job["info"]) and not bool(entry.get("pausing", false)):
			job["info"] = info
			changed = true
		if changed:
			job_updated.emit(job)

# ================================================================ persistence

var _loaded_path := ""               # queue file the current jobs came from


func _queue_path() -> String:
	return App.ws("market", "downloads.json")


func _load() -> void:
	flush_installed()
	_loaded_path = _queue_path()
	_jobs.clear()
	_reindex()
	var inst: Variant = Store.read_json(App.ws("market", "installed.json"), {})
	_installed = inst if inst is Dictionary else {}
	var raw: Variant = Store.read_json(_queue_path(), {})
	_browser_hosts.clear()
	var hosts: Variant = raw.get("browser_hosts", {}) if raw is Dictionary else {}
	if hosts is Dictionary:
		var now := Time.get_unix_time_from_system()
		for h in hosts:
			if now - float(hosts[h]) <= BROWSER_HOST_DAYS * 86400.0:
				_browser_hosts[str(h)] = float(hosts[h])
	_probes.clear()
	_probing.clear()
	var probes: Variant = raw.get("browser_probes", {}) if raw is Dictionary else {}
	if probes is Dictionary:
		for h in probes:
			if probes[h] is Dictionary:
				_probes[str(h)] = {"at": float(probes[h].get("at", 0.0)), "ok": bool(probes[h].get("ok", false))}
	var list: Variant = raw.get("jobs", []) if raw is Dictionary else []
	if not (list is Array):
		return
	for r in list:
		if not (r is Dictionary) or str(r.get("id", "")).is_empty() or str(r.get("url", "")).is_empty():
			continue
		var job := _normalize_job(r)
		# jobs that were mid-flight when the app closed continue from their .part file
		if job["state"] == "downloading" or job["state"] == "verifying":
			job["state"] = "queued"
		elif job["state"] == "importing" and str(job["dest"]).get_extension().to_lower() in ["7z", "rar"] and FileAccess.file_exists(str(job["dest"])):
			job["state"] = "review"      # closed while it was being unpacked: "Sort …" goes on
		elif job["state"] == "importing" and bool(r.get("looking", false)) and FileAccess.file_exists(str(job["dest"])):
			job["state"] = "queued"      # closed while the app looked into it: only the import is missing (_pump)
			job["fetched"] = true
		elif job["state"] == "importing":
			job["state"] = "done" if FileAccess.file_exists(str(job["dest"])) else "queued"
		_jobs.append(job)
		_index_add(job)
	_prune_finished()
	_resume_browser()      # keep waiting for files downloaded in the browser


## Drops old finished entries (KEEP_DAYS, KEEP_JOBS). A download of several files goes as a whole or not at all, so its
## progress line stays right; files that other packages wait for too stay with them.
func _prune_finished() -> void:
	var units := {}                      # group, or the job's own id -> [jobs]
	for j in _jobs:
		var key := str(j.get("group", ""))
		(units.get_or_add(key if not key.is_empty() else str(j["id"]), []) as Array).append(j)
	var old: Array = []                  # [newest "finished", [jobs]]
	for key: String in units:
		var last := ""
		for j: Dictionary in units[key]:
			if not (j["state"] == "done" or j["state"] == "canceled") or str(j["finished"]).is_empty() or not (j["also"] as Array).is_empty() \
					or (_by_group.get(key, []) as Array).size() > (units[key] as Array).size():
				last = ""
				break
			last = str(j["finished"]) if str(j["finished"]) > last else last
		if not last.is_empty():
			old.append([last, units[key]])
	old.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]) > str(b[0]))
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60          # "finished" is local time
	var limit := Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) + bias - KEEP_DAYS * 86400)
	var drop := {}
	var kept := 0
	for u: Array in old:
		kept += (u[1] as Array).size()
		if str(u[0]) < limit or (kept > KEEP_JOBS and kept > (u[1] as Array).size()):
			for j: Dictionary in u[1]:
				drop[str(j["id"])] = true
	if not drop.is_empty():
		_drop_jobs(drop)
		_save_soon()


func _normalize_job(r: Dictionary) -> Dictionary:
	var job := {
		"id": str(r["id"]), "url": str(r["url"]), "filename": str(r.get("filename", "")), "dest": str(r.get("dest", "")),
		"state": str(r.get("state", "queued")), "bytes": int(r.get("bytes", 0)), "total": int(r.get("total", -1)),
		"speed": 0.0, "eta": -1.0, "error": str(r.get("error", "")), "info": "",
		"sha256": str(r.get("sha256", "")), "sha256_actual": str(r.get("sha256_actual", "")),
		"title": str(r.get("title", "")), "package": r.get("package", {}) if r.get("package") is Dictionary else {},
		"auto_import": bool(r.get("auto_import", false)), "created": str(r.get("created", "")),
		"finished": str(r.get("finished", "")), "host": MarketDlProto.host_of(str(r["url"])),
		"headers": r.get("headers", []) if r.get("headers") is Array else [],
		"provenance": r.get("provenance", {}) if r.get("provenance") is Dictionary else {},
		"name_fixed": bool(r.get("name_fixed", false)),
		"group": str(r.get("group", "")), "group_title": str(r.get("group_title", "")),
		"file_key": str(r.get("file_key", "")), "label": str(r.get("label", "")),
		"file_type": str(r.get("file_type", "")), "collection": str(r.get("collection", "")),
		"item_name": str(r.get("item_name", "")), "kept": bool(r.get("kept", false)),
		"browser_only": bool(r.get("browser_only", false)), "browser_since": float(r.get("browser_since", 0.0)),
		"browser_file": bool(r.get("browser_file", false)),
		"import": r.get("import", {}) if r.get("import") is Dictionary else {},
		"batch": bool(r.get("batch", false)), "browser_page": str(r.get("browser_page", "")),
		"alias_package": str(r.get("alias_package", "")), "version": str(r.get("version", "")),
		"flagged": bool(r.get("flagged", false)), "no_probe": bool(r.get("no_probe", false)),
		"name_unknown": bool(r.get("name_unknown", false)),
		"match_tokens": r.get("match_tokens", []) if r.get("match_tokens") is Array else [],
		"expect_exts": r.get("expect_exts", []) if r.get("expect_exts") is Array else [],
		"also": r.get("also", []) if r.get("also") is Array else [],
		"import_pending": bool(r.get("import_pending", false)),
	}
	if bool(r.get("fetched", false)):
		job["fetched"] = true
	# older queues stored the whole file list of album packages on every job
	if ((job["package"] as Dictionary).get("download_urls", []) as Array).size() > 1:
		job["package"] = _light_package(job["package"])
	if str(job["dest"]).is_empty():
		job["dest"] = _unique_dest(default_dir(), str(job["filename"]) if not str(job["filename"]).is_empty() else "download")
	if not (str(job["state"]) in ACTIVE_STATES or str(job["state"]) in FINAL_STATES or job["state"] == "paused"):
		job["state"] = "queued"
	return job


func _save_soon() -> void:
	if _save_pending:
		return
	_save_pending = true
	if _save_timer != null and is_inside_tree():
		_save_timer.start()
	else:
		_save_now.call_deferred()


## path: "" = the queue file of the open workspace.
func _save_now(path: String = "") -> void:
	_save_pending = false
	if _save_timer != null:
		_save_timer.stop()
	var list: Array = []
	for j in _jobs:
		var c := j.duplicate()               # only read below: the nested parts need no copy
		for k in ["speed", "eta", "info", "remove_when_done", "probe", "analysis"]:
			c.erase(k)
		list.append(c)
	Store.write_json(path if not path.is_empty() else _queue_path(), {"version": 1, "jobs": list, "browser_hosts": _browser_hosts, "browser_probes": _probes})


func _on_workspace_changed() -> void:
	var finished := _stop_all_threads()
	if (finished or _save_pending) and DirAccess.dir_exists_absolute(_loaded_path.get_base_dir()):
		_save_now(_loaded_path)      # a pending write, or a file finished just now: the previous workspace must know
	flush_installed()        # the pending write keeps the path of the previous workspace
	_load()
	jobs_changed.emit()
	_pump()


## Ask every worker to stop (keeping partial files) and wait for the threads. -> true when one of them had just finished its
## file: the job is marked "fetched" and _pump() goes on with the import the next time.
func _stop_all_threads() -> bool:
	var finished := false
	for id: String in _unpackers:
		_stop_unpacker(id)
	for id in _running:
		(_running[id]["ctl"] as _Control).request_stop("pause")
	for id: String in _unpackers:
		(_unpackers[id]["thread"] as Thread).wait_to_finish()
	_unpackers.clear()
	for id in _running.keys():
		var entry: Dictionary = _running[id]
		(entry["thread"] as Thread).wait_to_finish()
		var job := get_job(id)
		if not job.is_empty() and (job["state"] == "downloading" or job["state"] == "verifying"):
			var snap: Dictionary = (entry["ctl"] as _Control).snapshot()
			job["bytes"] = int(snap["bytes"])
			job["state"] = "queued"
			var result := (entry["ctl"] as _Control).result()
			if str(result.get("state", "")) == "done":
				job["total"] = int(result.get("total", job["total"]))
				job["sha256_actual"] = str(result.get("sha256", ""))
				_adopt_server_filename(job, str(result.get("suggested_filename", "")))
				job["fetched"] = true
				finished = true
		if not job.is_empty():
			job.erase("probe")
	_running.clear()
	_probing.clear()
	if _timer != null:
		_timer.stop()
	return finished


# ================================================================ browser downloads

## Open `url` in the user's browser. The same page is not opened twice within OPEN_DEDUP_MS (one tab
## for several tracks of a group) unless `force` (the user asked again). Links of
## SPACED_OPEN_HOSTS are opened one after another, open_spacing_ms apart.
func _open(url: String, force: bool = false) -> void:
	if not (url.begins_with("https://") or url.begins_with("http://")):
		return
	var now := Time.get_ticks_msec()
	if not force and _recent_opens.has(url) and now - int(_recent_opens[url]) < OPEN_DEDUP_MS:
		return
	_recent_opens[url] = now
	if MarketDlProto.host_of(url) in SPACED_OPEN_HOSTS and open_spacing_ms > 0:
		if not _open_queue.is_empty() or now - _last_spaced_open < open_spacing_ms:
			if not _open_queue.has(url):
				_open_queue.append(url)
			if _open_timer != null and _open_timer.is_stopped() and is_inside_tree():
				_open_timer.start(maxf(0.05, float(open_spacing_ms - (now - _last_spaced_open)) / 1000.0))
			return
		_last_spaced_open = now
	open_url.call(url)


func _open_next() -> void:
	if _open_queue.is_empty():
		return
	var url: String = _open_queue.pop_front()
	_last_spaced_open = Time.get_ticks_msec()
	open_url.call(url)
	if not _open_queue.is_empty() and is_inside_tree():
		_open_timer.start(float(open_spacing_ms) / 1000.0)


## Links still waiting to be opened (spaced Patreon links).
func pending_opens() -> int:
	return _open_queue.size()


## State of a flagged host: "ok" (allowed the app's request lately), "blocked" (refused it lately
## or is a known browser-only host) or "due" (unknown / older than BROWSER_HOST_DAYS: the next
## download that the user starts is the probe).
func probe_state(host: String) -> String:
	if host in NEVER_PROBE_HOSTS:
		return "blocked"
	if _probes.has(host):
		var rec: Dictionary = _probes[host]
		if Time.get_unix_time_from_system() - float(rec.get("at", 0.0)) <= BROWSER_HOST_DAYS * 86400.0:
			return "ok" if bool(rec.get("ok", false)) else "blocked"
	if is_browser_only_url("https://%s/" % host):
		return "blocked"
	return "due"


func _record_probe(host: String, ok: bool) -> void:
	if host.is_empty():
		return
	_probes[host] = {"at": Time.get_unix_time_from_system(), "ok": ok}
	if ok:
		if _browser_hosts.has(host):
			_browser_hosts.erase(host)
		browser_host_allowed.emit(host)
		App.toast(tr("%s allows downloads in the app again – the files are downloaded directly.") % host, "success")
	_save_soon()


## Set / clear the probe record of a host (tests, "check again").
func set_probe(host: String, ok: Variant) -> void:
	if ok == null:
		_probes.erase(host)
	else:
		_probes[host] = {"at": Time.get_unix_time_from_system(), "ok": bool(ok)}
	_save_soon()


func probe_record(host: String) -> Dictionary:
	return (_probes.get(host, {}) as Dictionary).duplicate()


## Remember that the host of `url` (or a bare host name) refuses non-browser clients – seen on a
## download or an audio preview. Its files then go straight to the browser.
func note_browser_host(url: String) -> void:
	var host := MarketDlProto.host_of(url) if url.contains("://") else url.strip_edges().to_lower()
	if host.is_empty():
		return
	var known := _browser_hosts.has(host)
	_browser_hosts[host] = Time.get_unix_time_from_system()
	_save_soon()
	if not known:
		browser_host_added.emit(host)


## True when the host of `url` is known to allow downloads only in a browser.
func is_browser_only_url(url: String) -> bool:
	if _browser_hosts.is_empty():
		return false
	var host := MarketDlProto.host_of(url)
	if host.is_empty() or not _browser_hosts.has(host):
		return false
	if Time.get_unix_time_from_system() - float(_browser_hosts[host]) > BROWSER_HOST_DAYS * 86400.0:
		_browser_hosts.erase(host)
		_save_soon()
		return false
	return true


## True when the files of `pkg` can only be fetched in the browser: the source says so
## ("download_via_browser") or one of its download hosts refused the app before.
func needs_browser(pkg: Dictionary) -> bool:
	if bool(pkg.get("download_via_browser", false)):
		var files := MarketPkg.selectable_files(pkg)
		if files.is_empty():
			return true
		for d: Dictionary in files:
			if file_needs_browser(pkg, d):
				return true
		return false
	if _browser_hosts.is_empty():
		return false
	for d: Dictionary in MarketPkg.direct_downloads(pkg):
		if is_browser_only_url(str(d.get("url", ""))):
			return true
	return false


## True when this file of `pkg` is fetched in the browser: Patreon / login files, files of a
## flagged source unless its host allowed the app lately, files of a host that refused the app.
func file_needs_browser(pkg: Dictionary, d: Dictionary) -> bool:
	var url := str(d.get("url", ""))
	if is_browser_only_url(url):
		return true
	if not MarketPkg.file_via_browser(pkg, d):
		return false
	if bool(d.get("requires_login", false)) or bool(d.get("name_unknown", false)) or bool(pkg.get("no_probe", false)):
		return true
	return probe_state(MarketDlProto.host_of(url)) != "ok"


func browser_hosts() -> PackedStringArray:
	return PackedStringArray(_browser_hosts.keys())


## Forget the remembered browser-only hosts (tests; a site may lift its protection).
func forget_browser_hosts() -> void:
	_browser_hosts.clear()
	_save_soon()


## Hand a queued / refused job to the browser: open its URL there and wait for the file.
func _to_browser(job: Dictionary) -> void:
	job["browser_only"] = true
	MarketDlEngine._discard(str(job["dest"]))
	job["bytes"] = 0
	job["state"] = "browser"
	_arm_browser(job)
	_set_state(job, "browser")


## True when `path` is a file a browser-only job already took over (the marketplace's own
## folder watcher must not offer it a second time).
func took_browser_file(path: String) -> bool:
	for j in _jobs:
		if bool(j.get("browser_file", false)) and str(j["dest"]) == path:
			return true
	return false


## Folders where browser downloads land.
func browser_dirs() -> PackedStringArray:
	if not browser_watch_dirs.is_empty():
		return browser_watch_dirs
	var out := PackedStringArray()
	var dl := MarketFolderWatch.default_downloads_dir()
	if not dl.is_empty() and DirAccess.dir_exists_absolute(dl):
		out.append(dl)
	var inbox := str(App.get_setting("market_inbox_dir", ""))
	if not inbox.is_empty() and DirAccess.dir_exists_absolute(inbox) and not out.has(inbox):
		out.append(inbox)
	return out


## Start waiting for `job`'s file: open the URL in the browser, start the folder watch.
func _arm_browser(job: Dictionary, force: bool = false) -> void:
	job["browser_since"] = Time.get_unix_time_from_system()
	_open(browser_target(job), force)
	_update_browser_watch()


## After loading the queue: go on waiting for browser downloads. A file with the expected name that appeared after its job
## started waiting (while the app was closed) is taken right away. Every folder is listed once, and the names are looked
## up in sorted order (matches_expected() needs the expected name at the start).
func _resume_browser() -> void:
	var open_jobs: Array = _jobs.filter(func(j: Dictionary) -> bool: return j["state"] == "browser")
	var listed := {}
	if not open_jobs.is_empty():
		for dir in browser_dirs():
			listed[dir] = MarketFolderWatch.list_dir(dir)
	_update_browser_watch(listed)
	open_jobs = open_jobs.filter(func(j: Dictionary) -> bool: return float(j.get("browser_since", 0.0)) > 0.0 and not bool(j.get("name_unknown", false)) and not str(j["filename"]).is_empty())
	if open_jobs.is_empty():
		return
	for dir: String in listed:
		var names := {}                    # lower case -> [names]
		for n: String in listed[dir]:
			(names.get_or_add(n.to_lower(), []) as Array).append(n)
		var sorted := PackedStringArray(names.keys())
		sorted.sort()
		for i in range(open_jobs.size() - 1, -1, -1):
			var job: Dictionary = open_jobs[i]
			var p := _find_expected(dir, names, sorted, job)
			if not p.is_empty():
				_take_browser_file.call_deferred(str(job["id"]), p)
				open_jobs.remove_at(i)


func _find_expected(dir: String, names: Dictionary, sorted: PackedStringArray, job: Dictionary) -> String:
	var base := str(job["filename"]).to_lower().get_basename()
	var at := sorted.bsearch(base)
	while at < sorted.size() and sorted[at].begins_with(base):
		for n: String in names[sorted[at]]:
			var p := dir.path_join(n)
			if matches_expected(n, str(job["filename"])) and float(FileAccess.get_modified_time(p)) >= floor(float(job["browser_since"])) and MarketFolderWatch.file_size(p) > 0:
				return p
		at += 1
	return ""


## listed: folder -> names just read (else the folder is listed here when its watch begins).
func _update_browser_watch(listed: Dictionary = {}) -> void:
	var waiting := false
	for j in _jobs:
		if j["state"] == "browser":
			waiting = true
			break
	if not waiting:
		_browser_watch.clear()
		if _browser_timer != null:
			_browser_timer.stop()
		return
	var dirs := browser_dirs()
	for d in _browser_watch.keys():
		if not dirs.has(d):
			_browser_watch.erase(d)
	for d in dirs:
		if not _browser_watch.has(d):
			var w := MarketFolderWatch.new()
			w.begin(listed[d] if listed.has(d) else MarketFolderWatch.list_dir(d))
			_browser_watch[d] = w
	if _browser_timer != null and _browser_timer.is_stopped() and is_inside_tree():
		_browser_timer.start()


## True when a job waits for a browser download with this file name (it is imported automatically).
func waits_for(file_name: String) -> bool:
	for j in _jobs:
		if j["state"] != "browser":
			continue
		if bool(j.get("name_unknown", false)):
			if _ext_expected(file_name, j):
				return true
		elif matches_expected(file_name, str(j["filename"])):
			return true
	return false


static func _ext_expected(file_name: String, job: Dictionary) -> bool:
	var exts: Array = job.get("expect_exts", [])
	if exts.is_empty():
		exts = [str(job.get("filename", "")).get_extension().to_lower()]
	return file_name.get_extension().to_lower() in exts


## Words of a file name for matching ("FA_Core_Assets_Part1_v1.14.zip" -> "fa core assets part1 v1 14 zip").
static func norm_name(text: String) -> String:
	var s := text.to_lower()
	for ch in ["_", "-", ".", "(", ")", "[", "]", "–", "—", ",", "!", "&", "+"]:
		s = s.replace(ch, " ")
	while s.contains("  "):
		s = s.replace("  ", " ")
	return s.strip_edges()


## How well a browser file name fits the match tokens of a job whose file name was unknown in
## advance: number of tokens found in the name, version tokens (with a dot / digits after "v")
## count double. Short tokens (≤ 2 characters) must be whole words.
static func unknown_score(file_name: String, tokens: Array) -> int:
	var hay := " " + norm_name(file_name.get_basename()) + " "
	var score := 0
	for t: Variant in tokens:
		var raw := str(t).to_lower().strip_edges()
		if raw.is_empty():
			continue
		var n := norm_name(raw)
		if n.is_empty():
			continue
		var is_version := raw.contains(".") and raw.replace(".", "").is_valid_int()
		var hit := hay.contains(" " + n + " ") if n.length() <= 2 else hay.contains(n)
		if hit:
			score += 2 if is_version else 1
	return score


## Which waiting name-unknown job a new browser file belongs to. `jobs` = waiting jobs with
## name_unknown; `mtime` = modification time of the file.
## -> {job: id or "", ambiguous: PackedStringArray (ids to ask the user about)}
static func pick_unknown_job(file_name: String, mtime: float, jobs: Array) -> Dictionary:
	var cands: Array = []
	for j: Dictionary in jobs:
		if not _ext_expected(file_name, j):
			continue
		if mtime + 1.0 < float(j.get("browser_since", 0.0)):
			continue
		cands.append(j)
	var out := {"job": "", "ambiguous": PackedStringArray()}
	if cands.is_empty():
		return out
	if cands.size() == 1:
		var only: Dictionary = cands[0]
		# the only job waiting for an archive takes it when at least one word fits; an unrelated
		# archive (no common word) is offered for assignment instead of being imported silently
		if unknown_score(file_name, only.get("match_tokens", [])) >= 1:
			out["job"] = str(only["id"])
		else:
			out["ambiguous"] = PackedStringArray([str(only["id"])])
		return out
	var best := -1
	var best_ids: Array = []
	for j: Dictionary in cands:
		var s := unknown_score(file_name, j.get("match_tokens", []))
		if s > best:
			best = s
			best_ids = [str(j["id"])]
		elif s == best:
			best_ids.append(str(j["id"]))
	if best >= 2 and best_ids.size() == 1:
		out["job"] = str(best_ids[0])
		return out
	# no clear winner: do not guess, ask
	var ids := PackedStringArray()
	for j: Dictionary in cands:
		if best <= 0 or best_ids.has(str(j["id"])):
			ids.append(str(j["id"]))
	out["ambiguous"] = ids
	return out


## The user assigned a finished browser download to a waiting job.
func assign_browser_file(job_id: String, path: String) -> void:
	_ambiguous.erase(path)
	_take_browser_file(job_id, path)


## Browser downloads that could belong to several waiting jobs: path -> job ids.
func ambiguous_files() -> Dictionary:
	return _ambiguous.duplicate()


## Browser file names: "track.mp3", "track (1).mp3", "track-1.mp3", "track(2).mp3".
static func matches_expected(name: String, expected: String) -> bool:
	if expected.is_empty():
		return false
	var n := name.to_lower()
	var e := expected.to_lower()
	if n == e:
		return true
	if n.get_extension() != e.get_extension():
		return false
	var base := n.get_basename()
	var eb := e.get_basename()
	if not base.begins_with(eb):
		return false
	var rest := base.substr(eb.length()).strip_edges()
	for pre in ["(", "-", "_"]:
		if rest.begins_with(pre):
			var num := rest.trim_prefix(pre).trim_suffix(")").strip_edges()
			return num.is_valid_int()
	return false


var _listing := false                  # a worker reads the watched folders

## The timer's poll: the folders are listed on a worker (a full or networked Downloads folder takes its time).
func _browser_poll_soon() -> void:
	_update_browser_watch()
	if _listing or _browser_watch.is_empty():
		return
	_listing = true
	var listed: Dictionary = await MarketFolderWatch.list_dirs(_browser_watch.keys())
	_listing = false
	if not _quitting:
		_browser_poll(listed)


## One poll of the watched folders: finished files that match a waiting job complete it. listed: folder -> names (missing
## ones are listed here).
func _browser_poll(listed: Dictionary = {}) -> void:
	_update_browser_watch()
	for dir: String in _browser_watch.keys():
		var w: MarketFolderWatch = _browser_watch[dir]
		var ready := w.update(listed[dir] if listed.has(dir) else MarketFolderWatch.list_dir(dir), func(n: String) -> int: return MarketFolderWatch.file_size(dir.path_join(n)))
		for n in ready:
			var taken := false
			for j in _jobs:
				if j["state"] == "browser" and not bool(j.get("name_unknown", false)) and matches_expected(n, str(j["filename"])):
					_take_browser_file(str(j["id"]), dir.path_join(n))
					taken = true
					break
			if not taken:
				_take_unknown(dir.path_join(n))


## A new file in a watched folder that no exact name matched: maybe the file of a job whose name
## was unknown in advance (Patreon archives).
func _take_unknown(path: String) -> void:
	var waiting: Array = []
	for j in _jobs:
		if j["state"] == "browser" and bool(j.get("name_unknown", false)):
			waiting.append(j)
	if waiting.is_empty():
		return
	var pick := pick_unknown_job(path.get_file(), float(FileAccess.get_modified_time(path)), waiting)
	if not str(pick["job"]).is_empty():
		_take_browser_file(str(pick["job"]), path)
	elif not (pick["ambiguous"] as PackedStringArray).is_empty():
		_ambiguous[path] = pick["ambiguous"]
		browser_file_ambiguous.emit(path, pick["ambiguous"])


## A browser download arrived: import it like an in-app download (provenance, collection, installed).
func _take_browser_file(id: String, path: String) -> void:
	var job := get_job(id)
	if job.is_empty() or job["state"] != "browser" or not FileAccess.file_exists(path):
		return
	_set_dest(job, path)
	if bool(job.get("name_unknown", false)):
		job["filename"] = path.get_file()     # the real name (Patreon names its files itself)
	var size := MarketFolderWatch.file_size(path)
	job["bytes"] = size
	job["total"] = size
	job["browser_file"] = true
	_ambiguous.erase(path)
	_complete(job)
	_update_browser_watch()


## Path in `dir` that collides neither with an existing file nor with another job.
func _unique_dest(dir: String, filename: String) -> String:
	var base := filename.get_basename()
	var ext := filename.get_extension()
	# keep double extensions such as .svg.zip / .tar.gz together
	var candidate := dir.path_join(filename)
	var n := 2
	while _dest_taken(candidate):
		candidate = dir.path_join("%s (%d)%s" % [base, n, ("." + ext) if not ext.is_empty() else ""])
		n += 1
	return candidate


func _dest_taken(path: String) -> bool:
	for j: Dictionary in _by_dest.get(path, []):
		if not (str(j["state"]) in FINAL_STATES):
			return true
	return FileAccess.file_exists(path)
