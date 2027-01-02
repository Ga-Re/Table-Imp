class_name Store
extends RefCounted
## Static file / JSON / id helpers. All persistence in Table Imp goes through here.
## NOTE: JSON numbers always come back as float. Use Store.i() / int() when you need ints.

const _ID_CHARS := "0123456789abcdefghjkmnpqrstvwxyz"

## path -> backup path of files whose last read failed ("" = no copy could be made; see read_failed()).
static var _read_errors: Dictionary = {}
## Damaged files not reported yet (one toast for all of them): [path, backup]
static var _damaged: Array = []
## Task ids of spawn()ed pool tasks that still have to be joined.
static var _tasks: Array[int] = []
static var _quitting := false
## Guards the static state below and _read_errors / _damaged: files are read and written on worker threads too.
static var _lock := Mutex.new()
## Writes that failed and are tried again: path -> {bytes, sig} – only the newest content of each path (see write_bytes()).
static var _pending: Dictionary = {}
## Paths being written right now: writes to one path run one after the other.
static var _writing: Dictionary = {}
static var _workspace := ""
static var _settings_file := ""

# ---------------------------------------------------------------- JSON / text

## A missing file gives `default`. An existing file that is empty, cannot be opened or cannot be parsed gives `default` too,
## but read_failed(path) is true then.
static func read_json(path: String, default: Variant = null, prepared: Dictionary = {}) -> Variant:
	var r := read_text_checked(path)
	var txt := str(r["text"])
	if int(r["error"]) == ERR_FILE_NOT_FOUND:
		_forget_read_error(path)
		return default
	if not bool(r["ok"]):
		_on_unreadable(path, int(r["error"]))
		return default
	# Prepared data is single-use. Always read first, including any pending write. Size and
	# modification time alone cannot detect an external edit within the same second.
	if not prepared.is_empty() and prepared.get("text") == txt:
		_forget_read_error(path)
		var data: Variant = prepared["data"]
		prepared.clear()
		return data
	if txt.strip_edges().is_empty():
		_on_corrupt(path, txt)
		return default
	var json := JSON.new()
	if json.parse(txt) != OK:
		push_warning("Store: JSON parse error in %s line %d: %s" % [path, json.get_error_line(), json.get_error_message()])
		_on_corrupt(path, txt)
		return default
	_forget_read_error(path)
	return json.data


static func _forget_read_error(path: String) -> void:
	_lock.lock()
	_read_errors.erase(path)
	_lock.unlock()


## Reads a text file and tells the cases apart -> {ok, text, error}:
##   read                         ok = true, text (an existing empty file: "")
##   missing                      ok = false, error = ERR_FILE_NOT_FOUND
##   exists but cannot be read    ok = false, error = the reason (permission, cloud file not on this Mac, cut-off read …)
## Never write a file back when ok is false. Content that still waits to be saved (write_bytes) counts as the file's content.
static func read_text_checked(path: String) -> Dictionary:
	var waiting: Variant = _pending_bytes(path)
	if waiting is PackedByteArray:
		return {"ok": true, "text": (waiting as PackedByteArray).get_string_from_utf8(), "error": OK}
	if not FileAccess.file_exists(path):
		_finish_replace(path)
	if not FileAccess.file_exists(path):
		return {"ok": false, "text": "", "error": ERR_FILE_NOT_FOUND}
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return {"ok": false, "text": "", "error": maxi(FileAccess.get_open_error(), FAILED)}
	var n := fa.get_length()
	var bytes := fa.get_buffer(n)
	fa.close()
	if bytes.size() != n:
		return {"ok": false, "text": "", "error": ERR_FILE_CANT_READ}
	return {"ok": true, "text": bytes.get_string_from_utf8(), "error": OK}


## True when the last read_json(path) found an existing file that is empty, cannot be opened or cannot be parsed. A broken
## file was copied to `<path>.corrupt-…` (see corrupt_backup()); a file that could not be opened stays as it is. Callers that
## keep an index should treat their data as read-only instead of overwriting the file with an empty index.
static func read_failed(path: String) -> bool:
	_lock.lock()
	var out := _read_errors.has(path)
	_lock.unlock()
	return out


## Path of the backup copy made for a corrupt file in this session ("" if none).
static func corrupt_backup(path: String) -> String:
	_lock.lock()
	var out := str(_read_errors.get(path, ""))
	_lock.unlock()
	return out


static func _on_corrupt(path: String, txt: String) -> void:
	var known := read_failed(path)
	if known and FileAccess.file_exists(corrupt_backup(path)):
		return  # already backed up in this session
	if _in_cache(path) and txt.strip_edges().is_empty():
		_set_read_error(path, "")         # an empty cache file: nothing to keep, nothing to say
		return
	# an empty file has no content to lose: one copy for all times, not one per start
	var backup := path + ".corrupt-empty" if txt.is_empty() else _corrupt_name(path)
	var fa := FileAccess.open(backup, FileAccess.WRITE)
	if fa != null:
		fa.store_string(txt)
		fa.close()
	else:
		backup = ""
	_set_read_error(path, backup)
	if not known:
		_report_damaged(path, backup)


static func _on_unreadable(path: String, err: int) -> void:
	if read_failed(path):
		return
	push_warning("Store: cannot read %s (%s)" % [path, error_string(err)])
	_set_read_error(path, "")
	if not _in_cache(path):
		_report_damaged(path, "")


static func _set_read_error(path: String, backup: String) -> void:
	_lock.lock()
	_read_errors[path] = backup
	_lock.unlock()


## A free name `<path>.corrupt-<timestamp>`.
static func _corrupt_name(path: String) -> String:
	var stamp := _stamp()
	var out := "%s.corrupt-%s" % [path, stamp]
	var n := 1
	while FileAccess.file_exists(out):
		n += 1
		out = "%s.corrupt-%s-%d" % [path, stamp, n]
	return out


static func _stamp() -> String:
	return Time.get_datetime_string_from_system(false, false).replace(":", "").replace("-", "").replace("T", "-")


## One toast for all files found damaged within a moment.
static func _report_damaged(path: String, backup: String) -> void:
	_lock.lock()
	_damaged.append([path, backup])
	var first := _damaged.size() == 1
	_lock.unlock()
	if first:
		Store._start_damage_report.call_deferred()


static func _start_damage_report() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null or _quitting:
		return
	tree.create_timer(0.3).timeout.connect(func() -> void: Store._show_damage_report())


static func _show_damage_report() -> void:
	_lock.lock()
	var list := _damaged.duplicate()
	_damaged.clear()
	_lock.unlock()
	if list.is_empty():
		return
	if list.size() > 1:
		_toast_later(I18n.t("%d files could not be read. Damaged files are kept as a copy.") % list.size())
	elif str(list[0][1]).is_empty():
		_toast_later(I18n.t("The file “%s” could not be read.") % str(list[0][0]).get_file())
	else:
		_toast_later(I18n.t("Damaged file kept as backup: %s") % str(list[0][1]).get_file())


static func _toast_later(msg: String, kind: String = "error") -> void:
	var app := _app()
	if app != null:
		app.call_deferred("toast", msg, kind)


## The App autoload (null in scripts without it).
static func _app() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return null
	var app := tree.root.get_node_or_null("App")
	return app if app != null and app.has_method("toast") else null


## Index files that a cloud sync may cut off (library collections, the player list) are written with a copy of the same
## content beside them: <path>.lastgood. If the index later cannot be read, restore_backup() brings that version back –
## only when the user asks for it.
const LAST_GOOD := ".lastgood"


## retry: see write_bytes().
static func write_guarded(path: String, bytes: PackedByteArray, retry: bool = false) -> bool:
	if not write_bytes(path, bytes, retry):
		return false
	write_bytes(path + LAST_GOOD, bytes)
	return true


static func write_json_guarded(path: String, data: Variant, pretty: bool = true, retry: bool = true) -> bool:
	return write_guarded(path, JSON.stringify(data, "\t" if pretty else "", false).to_utf8_buffer(), retry)


## Read a guarded index: every good read keeps <path>.lastgood up to date – so workspaces from before the guard, and files
## changed by a sync, have a backup. A damaged, empty or unreadable file: read_failed(path), like read_json().
static func read_json_guarded(path: String, default: Variant = null) -> Variant:
	var data: Variant = read_json(path, default)
	if FileAccess.file_exists(path) and not read_failed(path):
		var good := path + LAST_GOOD
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty() and (not FileAccess.file_exists(good) or FileAccess.get_file_as_bytes(good) != bytes):
			write_bytes(good, bytes)
	return data


## Is there a last good version to restore?
static func has_backup(path: String) -> bool:
	return FileAccess.file_exists(path + LAST_GOOD)


## Put the last good version of an index back (the user's choice). -> "" or an English error.
static func restore_backup(path: String) -> String:
	var good := path + LAST_GOOD
	if not FileAccess.file_exists(good):
		return "No earlier version was found."
	var text := FileAccess.get_file_as_string(good)
	if JSON.new().parse(text) != OK:
		return "The earlier version cannot be read either."
	if not write_bytes(path, text.to_utf8_buffer()):
		return "The file could not be written."
	_forget_read_error(path)
	return ""


## Atomic write (tmp file + rename). Creates parent folders. retry: see write_bytes().
static func write_json(path: String, data: Variant, pretty: bool = true, retry: bool = true) -> bool:
	return write_text(path, JSON.stringify(data, "\t" if pretty else "", false), retry)


## `default` when the file is missing. Before writing a changed text back use read_text_checked(): a read error gives "" here.
static func read_text(path: String, default: String = "") -> String:
	var r := read_text_checked(path)
	return default if int(r["error"]) == ERR_FILE_NOT_FOUND else str(r["text"])


static func write_text(path: String, text: String, retry: bool = true) -> bool:
	return write_bytes(path, text.to_utf8_buffer(), retry)


## Atomic binary write. Returns false (and keeps the existing file untouched) when the data could not
## be written completely, e.g. because the volume is full. Works on any thread.
## retry: a failed write is kept in memory, the user sees one lasting notice and App tries again every few seconds and
## before quitting (retry_pending()). Only for files of the open workspace (not cache/) and the settings file. The default is
## on for write_json / write_text (documents: the caller may ignore the result) and off for write_bytes / write_guarded.
## Pass retry = false where a failed write is taken back or reported by the caller, so the file does not appear later.
static func write_bytes(path: String, bytes: PackedByteArray, retry: bool = false) -> bool:
	_begin_write(path)
	var ok := _write_file(path, bytes)
	var news := false
	_lock.lock()
	if ok:
		news = _pending.erase(path)
	elif (retry or _pending.has(path)) and _keeps(path):
		_pending[path] = {"bytes": bytes, "sig": _signature(path)}
		news = true
	_writing.erase(path)
	_lock.unlock()
	if news:
		Store._pending_news.call_deferred()
	return ok


## Waits until no other thread writes `path` and claims it (release: _writing.erase(path) under _lock).
static func _begin_write(path: String) -> void:
	_lock.lock()
	while _writing.has(path):
		_lock.unlock()
		OS.delay_msec(1)
		_lock.lock()
	_writing[path] = true
	_lock.unlock()


static func _write_file(path: String, bytes: PackedByteArray) -> bool:
	ensure_dir(path.get_base_dir())
	var tmp := path + ".tmp"
	var fa := FileAccess.open(tmp, FileAccess.WRITE)
	if fa == null:
		push_warning("Store: cannot write %s (%s)" % [tmp, error_string(FileAccess.get_open_error())])
		return false
	var ok := fa.store_buffer(bytes)
	fa.flush()
	var err := fa.get_error()
	fa.close()
	if ok and err == OK:
		var check := FileAccess.open(tmp, FileAccess.READ)
		ok = check != null and check.get_length() == bytes.size()
		if check != null:
			check.close()
	else:
		ok = false
	if not ok:
		push_warning("Store: writing %s failed (%s) - existing file kept" % [path, error_string(err)])
		DirAccess.remove_absolute(tmp)
		return false
	# the file could not be read and there is no copy of it, or it cannot be read now (texts are read without a record in
	# _read_errors): it is moved aside, never replaced
	var failed := read_failed(path)
	if not _in_cache(path) and FileAccess.file_exists(path) and (failed and corrupt_backup(path).is_empty() or not can_read(path)):
		var aside := _corrupt_name(path)
		if DirAccess.rename_absolute(path, aside) != OK:
			DirAccess.remove_absolute(tmp)
			return false
		if not _replace(tmp, path):
			DirAccess.rename_absolute(aside, path)
			return false
		if failed:
			_set_read_error(path, aside)
		else:
			_report_damaged(path, aside)
		return true
	return _replace(tmp, path)


## Can the file be opened now? It is closed again at once: Windows renames and replaces no file that is open somewhere.
static func can_read(path: String) -> bool:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return false
	fa.close()
	return true


## Renames or moves a file or folder on the same disk, an existing file at `to` is replaced. Windows refuses it while anybody
## has the file open – a worker that reads it, a virus scanner, the sync of a cloud folder –, so it is tried again for a moment there.
static func move(from: String, to: String) -> Error:
	var err := DirAccess.rename_absolute(from, to)
	if err == OK or not Platform.windows():
		return err
	for wait: int in [1, 4, 15, 40, 90, 150]:
		if not (FileAccess.file_exists(from) or DirAccess.dir_exists_absolute(from)):
			break
		OS.delay_msec(wait)
		err = DirAccess.rename_absolute(from, to)
		if err == OK:
			break
	return err


## Moves tmp over path. rename() replaces the target atomically on macOS/Linux; only if that fails the old file is moved
## aside first and restored on failure. Windows takes the old file away first: tmp stays when nothing is left in its place.
static func _replace(tmp: String, path: String) -> bool:
	var err := move(tmp, path)
	if err == OK:
		return true
	if FileAccess.file_exists(path):
		var aside := path + ".old"
		if DirAccess.rename_absolute(path, aside) == OK:
			err = DirAccess.rename_absolute(tmp, path)
			if err == OK:
				DirAccess.remove_absolute(aside)
				return true
			DirAccess.rename_absolute(aside, path)
	push_warning("Store: rename %s -> %s failed: %s" % [tmp, path, error_string(err)])
	if FileAccess.file_exists(path) or not Platform.windows():
		DirAccess.remove_absolute(tmp)
	return false


## Windows: the app or the computer stopped between taking the old file away and putting the new one in its place.
static func _finish_replace(path: String) -> void:
	if not Platform.windows() or not FileAccess.file_exists(path + ".tmp"):
		return
	_lock.lock()
	var busy := _writing.has(path)
	_lock.unlock()
	if not busy:
		move(path + ".tmp", path)

# ---------------------------------------------------------------- writes that failed

## App tells which workspace is open and where the settings file is. Failed writes of another workspace are given up.
## -> number of files given up.
static func set_workspace(workspace: String, settings_file: String) -> int:
	_lock.lock()
	_workspace = workspace
	_settings_file = settings_file
	var lost := 0
	for path: String in _pending.keys():
		if not _keeps(path):
			_pending.erase(path)
			lost += 1
	_lock.unlock()
	return lost


## Number of files whose newest content could not be written yet.
static func pending_writes() -> int:
	_lock.lock()
	var n := _pending.size()
	_lock.unlock()
	return n


## Files below `dir` that exist only as a failed write so far (a scan of the folder does not find them).
static func pending_new_files(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	_lock.lock()
	for path: String in _pending:
		if path.begins_with(dir.path_join("")) and not FileAccess.file_exists(path):
			out.append(path)
	_lock.unlock()
	return out


## Tries the failed writes again (main thread). -> number of files that still wait.
## A file that was deleted or moved since then is not brought back; a file that was changed on disk by someone else since
## then is not overwritten: the waiting content is saved beside it as `<path>.unsaved-<timestamp>`.
static func retry_pending() -> int:
	_lock.lock()
	var paths := _pending.keys()
	_lock.unlock()
	for path: String in paths:
		_begin_write(path)
		_lock.lock()
		var e: Dictionary = _pending.get(path, {})
		_lock.unlock()
		if not e.is_empty() and _retry(path, e):
			_lock.lock()
			_pending.erase(path)
			_lock.unlock()
		_lock.lock()
		_writing.erase(path)
		_lock.unlock()
	if not paths.is_empty():
		_pending_news()
	return pending_writes()


## -> true when nothing is left to do for this entry.
static func _retry(path: String, e: Dictionary) -> bool:
	match _pending_state(path, e):
		"same":
			return _write_file(path, e["bytes"])
		"gone":
			return true
		"changed":
			if FileAccess.get_file_as_bytes(path) == e["bytes"]:
				return true
			var copy := "%s.unsaved-%s" % [path, _stamp()]
			if not _write_file(copy, e["bytes"]):
				return false
			_toast_later(I18n.t("“%s” was changed on disk in the meantime. Your version is kept as “%s”.") % [path.get_file(), copy.get_file()], "warning")
			return true
	return false


## The file on disk since the write failed: "same" | "gone" (deleted, moved) | "changed" (by someone else) | "away" (the
## workspace or the file cannot be reached now, e.g. the drive is disconnected).
static func _pending_state(path: String, e: Dictionary) -> String:
	if not DirAccess.dir_exists_absolute(_root_of(path)):
		return "away"
	var was: Array = e["sig"]
	var now := _signature(path)
	if was.is_empty() or was == now:
		return "same"
	if not bool(now[0]):
		return "gone"
	return "changed" if not str(now[1]).is_empty() else "away"


## [exists, md5 ("" = cannot be opened)] of a file; [] when the workspace cannot be reached.
static func _signature(path: String) -> Array:
	if not DirAccess.dir_exists_absolute(_root_of(path)):
		return []
	if not FileAccess.file_exists(path):
		return [false, ""]
	return [true, FileAccess.get_md5(path) if can_read(path) else ""]


static func _root_of(path: String) -> String:
	return path.get_base_dir() if path == _settings_file else _workspace


static func _in_cache(path: String) -> bool:
	return not _workspace.is_empty() and path.begins_with(_workspace.path_join("cache") + "/") \
		and not path.begins_with(_workspace.path_join("cache/sync") + "/")      # the sync state matters


static func _keeps(path: String) -> bool:
	return path == _settings_file or (not _workspace.is_empty() and path.begins_with(_workspace.path_join("")) and not _in_cache(path))


## Content of `path` that still waits to be written (null = none).
static func _pending_bytes(path: String) -> Variant:
	_lock.lock()
	var e: Dictionary = _pending.get(path, {})
	_lock.unlock()
	if e.is_empty() or _pending_state(path, e) in ["gone", "changed"]:
		return null
	return e["bytes"]


## Gives up failed writes of a file or of everything below a folder: call it when the file is deleted (trash() and
## remove_recursive() do).
static func forget_pending(path: String) -> void:
	_move_pending(path, "")


## The file or folder was renamed: its failed writes follow.
static func move_pending(from: String, to: String) -> void:
	_move_pending(from, to)


static func _move_pending(from: String, to: String) -> void:
	_lock.lock()
	var n := 0
	for path: String in _pending.keys():
		if path == from or path.begins_with(from.path_join("")):
			var e: Dictionary = _pending[path]
			_pending.erase(path)
			n += 1
			if not to.is_empty():
				_pending[to + path.substr(from.length())] = e
	_lock.unlock()
	if n > 0:
		Store._pending_news.call_deferred()


static func _pending_news() -> void:
	var app := _app() if not _quitting else null
	if app != null:
		app.call("on_pending_writes")

# ---------------------------------------------------------------- background tasks

## Runs `job` on the WorkerThreadPool and keeps its task id so it is always waited for: finished tasks
## are joined on the main thread right after they end (frees what the closure captured) and every
## open task is joined on quit (App calls join_tasks()). Never hand un-waited tasks to the pool directly:
## un-waited lambdas leak their captures and crash the engine on exit (perf review P3/P4).
## `job` runs on a worker thread: no scene tree access, hand results back with call_deferred.
## high_priority: only for short work somebody is waiting for at the table (sight, pictures of the visible map): it does not
## queue behind imports, syncs and thumbnails, which share the few low-priority threads (about 30 % of all).
static func spawn(job: Callable, description: String = "", high_priority: bool = false) -> int:
	var id := WorkerThreadPool.add_task(func() -> void:
		job.call()
		Store._reap.call_deferred(), high_priority, description)
	_tasks.append(id)
	return id


## Number of pool tasks started with spawn() that were not joined yet.
static func pending_tasks() -> int:
	return _tasks.size()


## Waits for every task started with spawn() (call on quit).
static func join_tasks() -> void:
	while not _tasks.is_empty():
		var id: int = _tasks.pop_back()
		WorkerThreadPool.wait_for_task_completion(id)


## Runs `job` on the WorkerThreadPool and waits for its result without blocking frames:
##     var r: Dictionary = await Store.run_async(func() -> Dictionary: return parse(path), "parse")
## The task is joined like every spawn()ed one; when the app quits meanwhile, the job is finished and the caller does not go
## on. high_priority: see spawn(). The job must not use nodes (they may be freed while it runs). Called on a worker thread it runs the job directly.
static func run_async(job: Callable, description: String = "", high_priority: bool = false) -> Variant:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or OS.get_thread_caller_id() != OS.get_main_thread_id():
		return job.call()
	var box := {}
	var id := spawn(func() -> void: box["r"] = job.call(), description, high_priority)
	while _tasks.has(id):
		_reap()
		if _tasks.has(id):
			await tree.process_frame
	return box.get("r")


## True once the app is closing: long jobs check it between steps and stop, because quitting waits for them.
static func quitting() -> bool:
	return _quitting


static func set_quitting(on: bool = true) -> void:
	_quitting = on


static func _reap() -> void:
	var i := _tasks.size() - 1
	while i >= 0:
		var id: int = _tasks[i]
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			_tasks.remove_at(i)
		i -= 1

# ---------------------------------------------------------------- directories

static func ensure_dir(path: String) -> void:
	if path.is_empty() or DirAccess.dir_exists_absolute(path):
		return
	DirAccess.make_dir_recursive_absolute(path)


static func list_dirs(path: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(path):
		return out
	for d in DirAccess.get_directories_at(path):
		if not d.begins_with("."):
			out.append(d)
	return out


## File names (not paths) in `path`; ext filter like "json" (no dot), "" = all.
static func list_files(path: String, ext: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	if not DirAccess.dir_exists_absolute(path):
		return out
	for fn in DirAccess.get_files_at(path):
		if fn.begins_with(".") or fn.ends_with(".tmp"):
			continue
		if ext.is_empty() or fn.get_extension().to_lower() == ext:
			out.append(fn)
	return out


## Recursive absolute file paths below `path`.
static func walk(path: String, exts: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var out := PackedStringArray()
	var stack: Array[String] = [path]
	while not stack.is_empty():
		var dir: String = stack.pop_back()
		if not DirAccess.dir_exists_absolute(dir):
			continue
		for d in DirAccess.get_directories_at(dir):
			if not d.begins_with("."):
				stack.append(dir.path_join(d))
		for fn in DirAccess.get_files_at(dir):
			if fn.begins_with(".") or fn.ends_with(".tmp"):
				continue
			if exts.is_empty() or exts.has(fn.get_extension().to_lower()):
				out.append(dir.path_join(fn))
	return out


## True if files can be created in `dir` (creates the folder if missing; writes and removes a probe file).
static func probe_writable(dir: String) -> bool:
	if dir.is_empty():
		return false
	ensure_dir(dir)
	if not DirAccess.dir_exists_absolute(dir):
		return false
	var probe := dir.path_join(".dmc-write-test-%d" % randi())
	var fa := FileAccess.open(probe, FileAccess.WRITE)
	if fa == null:
		return false
	var ok := fa.store_string("ok")
	fa.close()
	DirAccess.remove_absolute(probe)
	return ok


static func copy_file(from: String, to: String) -> bool:
	ensure_dir(to.get_base_dir())
	return DirAccess.copy_absolute(from, to) == OK


static func remove_recursive(path: String) -> void:
	forget_pending(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for fn in dir.get_files():
		dir.remove(fn)
	for d in dir.get_directories():
		if dir.is_link(d):
			dir.remove(d)                    # the link itself, never what it points to
		else:
			remove_recursive(path.path_join(d))
	DirAccess.remove_absolute(path)


## Soft delete: OS trash if possible, hard delete otherwise.
static func trash(path: String) -> void:
	forget_pending(path)
	if not (FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)):
		return
	if OS.move_to_trash(path) != OK:
		remove_recursive(path)

# ---------------------------------------------------------------- ids / names

## Sortable unique id: 8 chars time + 8 chars random (lowercase base32).
static func new_id() -> String:
	var t := int(Time.get_unix_time_from_system() * 1000.0)
	var s := ""
	for n in 8:
		s = _ID_CHARS[t % 32] + s
		t /= 32
	for n in 8:
		s += _ID_CHARS[randi() % 32]
	return s


static func slugify(text: String, max_len: int = 48) -> String:
	var s := text.to_lower().strip_edges()
	for pair in [["ä", "ae"], ["ö", "oe"], ["ü", "ue"], ["ß", "ss"]]:
		s = s.replace(pair[0], pair[1])
	var out := ""
	var dash := false
	for ch in s:
		var c := ch.unicode_at(0)
		if (c >= 97 and c <= 122) or (c >= 48 and c <= 57):
			out += ch
			dash = false
		elif not dash and not out.is_empty():
			out += "-"
			dash = true
	out = out.trim_suffix("-")
	if out.length() > max_len:
		out = out.substr(0, max_len).trim_suffix("-")
	return out if not out.is_empty() else "untitled"


## Safe human-readable file name (keeps spaces/umlauts, strips path-hostile chars).
static func safe_filename(text: String) -> String:
	var s := text.strip_edges()
	for ch in ["\\", "/", ":", "*", "?", "\"", "<", ">", "|", "#", "^", "[", "]"]:
		s = s.replace(ch, "")
	s = Platform.tidy_name(s, false)
	return s if not s.is_empty() else I18n.t("Untitled##file")


static func now_iso() -> String:
	return Time.get_datetime_string_from_system(false, false)


static func today() -> String:
	return Time.get_date_string_from_system()

# ---------------------------------------------------------------- conversions

static func i(v: Variant, default: int = 0) -> int:
	if v is int or v is float:
		return int(v)
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return default


static func f(v: Variant, default: float = 0.0) -> float:
	if v is int or v is float:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	return default


static func v2(a: Variant, default: Vector2 = Vector2.ZERO) -> Vector2:
	if a is Vector2:
		return a
	if a is Array and (a as Array).size() >= 2:
		return Vector2(float(a[0]), float(a[1]))
	return default


static func arr(v: Vector2) -> Array:
	return [snappedf(v.x, 0.01), snappedf(v.y, 0.01)]


## [[x,y],...] -> PackedVector2Array
static func points(a: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	if a is Array:
		for p in a:
			out.append(v2(p))
	return out


static func points_arr(pts: PackedVector2Array) -> Array:
	var out: Array = []
	for p in pts:
		out.append(arr(p))
	return out


static func color(v: Variant, default: Color = Color.WHITE) -> Color:
	if v is Color:
		return v
	if v is String and Color.html_is_valid(v):
		return Color.html(v)
	return default


static func color_str(c: Color) -> String:
	return "#" + c.to_html(c.a < 0.999)


static func human_size(bytes: float) -> String:
	if bytes < 1024.0:
		return "%d B" % int(bytes)
	if bytes < 1048576.0:
		return "%.1f KB" % (bytes / 1024.0)
	if bytes < 1073741824.0:
		return "%.1f MB" % (bytes / 1048576.0)
	return "%.2f GB" % (bytes / 1073741824.0)
