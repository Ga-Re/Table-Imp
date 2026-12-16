class_name Store
extends RefCounted
## Static file / JSON / id helpers. All persistence in Table Imp goes through here.
## NOTE: JSON numbers always come back as float. Use Store.i() / int() when you need ints.

const _ID_CHARS := "0123456789abcdefghjkmnpqrstvwxyz"

## path -> backup path of files whose last read failed to parse (see read_failed()).
static var _read_errors: Dictionary = {}
## Task ids of spawn()ed pool tasks that still have to be joined.
static var _tasks: Array[int] = []

# ---------------------------------------------------------------- JSON / text

static func read_json(path: String, default: Variant = null) -> Variant:
	if not FileAccess.file_exists(path):
		_read_errors.erase(path)
		return default
	var txt := FileAccess.get_file_as_string(path)
	if txt.strip_edges().is_empty():
		_read_errors.erase(path)
		return default
	var json := JSON.new()
	if json.parse(txt) != OK:
		push_warning("Store: JSON parse error in %s line %d: %s" % [path, json.get_error_line(), json.get_error_message()])
		_on_corrupt(path, txt)
		return default
	_read_errors.erase(path)
	return json.data


## True when the last read_json(path) found a non-empty file that could not be parsed. The broken file
## was copied to `<path>.corrupt-<timestamp>` (see corrupt_backup()); callers that keep an index
## should treat their data as read-only instead of overwriting the file with an empty index.
static func read_failed(path: String) -> bool:
	return _read_errors.has(path)


## Path of the backup copy made for a corrupt file in this session ("" if none).
static func corrupt_backup(path: String) -> String:
	return str(_read_errors.get(path, ""))


static func _on_corrupt(path: String, txt: String) -> void:
	if _read_errors.has(path) and FileAccess.file_exists(str(_read_errors[path])):
		return  # already backed up in this session
	var stamp := Time.get_datetime_string_from_system(false, false).replace(":", "").replace("-", "").replace("T", "-")
	var backup := "%s.corrupt-%s" % [path, stamp]
	var n := 1
	while FileAccess.file_exists(backup):
		n += 1
		backup = "%s.corrupt-%s-%d" % [path, stamp, n]
	var fa := FileAccess.open(backup, FileAccess.WRITE)
	if fa != null:
		fa.store_string(txt)
		fa.close()
	else:
		backup = ""
	_read_errors[path] = backup
	var msg := I18n.t("Damaged file kept as backup: %s") % (backup.get_file() if not backup.is_empty() else path.get_file())
	_toast_later(msg)


static func _toast_later(msg: String) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	var app := tree.root.get_node_or_null("App")
	if app != null and app.has_method("toast"):
		app.call_deferred("toast", msg, "error")


## Index files that a cloud sync may cut off (library collections, the player list) are written with a copy of the same
## content beside them: <path>.lastgood. If the index later cannot be read, restore_backup() brings that version back –
## only when the user asks for it.
const LAST_GOOD := ".lastgood"


static func write_guarded(path: String, bytes: PackedByteArray) -> bool:
	if not write_bytes(path, bytes):
		return false
	write_bytes(path + LAST_GOOD, bytes)
	return true


static func write_json_guarded(path: String, data: Variant, pretty: bool = true) -> bool:
	return write_guarded(path, JSON.stringify(data, "\t" if pretty else "", false).to_utf8_buffer())


## Read a guarded index: an existing but empty file counts as damaged (the most common cut-off), and every good read
## keeps <path>.lastgood up to date – so workspaces from before the guard, and files changed by a sync, have a backup.
static func read_json_guarded(path: String, default: Variant = null) -> Variant:
	if FileAccess.file_exists(path) and FileAccess.get_file_as_string(path).strip_edges().is_empty():
		_on_corrupt(path, "")
		return default
	var data: Variant = read_json(path, default)
	if FileAccess.file_exists(path) and not read_failed(path):
		var good := path + LAST_GOOD
		var bytes := FileAccess.get_file_as_bytes(path)
		if not FileAccess.file_exists(good) or FileAccess.get_file_as_bytes(good) != bytes:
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
	_read_errors.erase(path)
	return ""


## Atomic write (tmp file + rename). Creates parent folders.
static func write_json(path: String, data: Variant, pretty: bool = true) -> bool:
	return write_text(path, JSON.stringify(data, "\t" if pretty else "", false))


static func read_text(path: String, default: String = "") -> String:
	if not FileAccess.file_exists(path):
		return default
	return FileAccess.get_file_as_string(path)


static func write_text(path: String, text: String) -> bool:
	return write_bytes(path, text.to_utf8_buffer())


## Atomic binary write. Returns false (and keeps the existing file untouched) when the data could not
## be written completely, e.g. because the volume is full.
static func write_bytes(path: String, bytes: PackedByteArray) -> bool:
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
	return _replace(tmp, path)


## Moves tmp over path. rename() replaces the target atomically on macOS/Linux/Windows; only if that
## fails the old file is moved aside first and restored on failure.
static func _replace(tmp: String, path: String) -> bool:
	var err := DirAccess.rename_absolute(tmp, path)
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
	DirAccess.remove_absolute(tmp)
	return false

# ---------------------------------------------------------------- background tasks

## Runs `job` on the WorkerThreadPool and keeps its task id so it is always waited for: finished tasks
## are joined on the main thread right after they end (frees what the closure captured) and every
## open task is joined on quit (App calls join_tasks()). Never hand un-waited tasks to the pool directly:
## un-waited lambdas leak their captures and crash the engine on exit (perf review P3/P4).
## `job` runs on a worker thread: no scene tree access, hand results back with call_deferred.
static func spawn(job: Callable, description: String = "") -> int:
	var id := WorkerThreadPool.add_task(func() -> void:
		job.call()
		Store._reap.call_deferred(), false, description)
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
