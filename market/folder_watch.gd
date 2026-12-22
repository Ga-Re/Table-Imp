class_name MarketFolderWatch
extends RefCounted
## Watched-folder logic for the login / paywall fallback: the user downloads a pack in the
## browser, the app notices the finished file in ~/Downloads (or an inbox folder) and offers
## to import it with the right provenance.
##
## Pure state machine: feed it directory snapshots via update(); it reports files that are new
## since begin(), have an importable extension, a stable non-zero size for STABLE_POLLS
## consecutive polls and no browser temp sibling (.crdownload / .part / .download).

const EXTS := ["zip", "7z", "rar", "dungeondraft_pack", "dd2vtt", "uvtt", "df2vtt", "png", "webp", "jpg", "jpeg", "ogg", "mp3", "wav",
	"mp4", "m4v", "mov", "webm", "mkv", "avi", "ogv"]
const TEMP_EXTS := ["crdownload", "part", "download", "partial", "tmp"]
const STABLE_POLLS := 2
const POLL_SECONDS := 2.0

var _baseline: Dictionary = {}      # name -> true (present when watching started)
var _candidates: Dictionary = {}    # name -> {size, stable}
var _reported: Dictionary = {}      # name -> true
var _last := PackedStringArray()     # names of the last poll
var _started := false


func is_started() -> bool:
	return _started


## Remember what is already there; only files appearing later are offered.
func begin(names: PackedStringArray) -> void:
	_baseline.clear()
	_candidates.clear()
	_reported.clear()
	for n in names:
		_baseline[n] = true
	_last = names
	_started = true


func reset() -> void:
	_baseline.clear()
	_candidates.clear()
	_reported.clear()
	_last = PackedStringArray()
	_started = false


static func is_temp(name: String) -> bool:
	return name.get_extension().to_lower() in TEMP_EXTS


static func is_importable(name: String) -> bool:
	return not name.begins_with(".") and name.get_extension().to_lower() in EXTS


## One poll. `names` = current entries of the folder (files, plus directories such as Safari's
## "x.zip.download" bundles); `size_of` = Callable(name) -> int (only called for candidates).
## Returns the names that became ready with this poll (each name is reported once).
func update(names: PackedStringArray, size_of: Callable) -> PackedStringArray:
	var ready := PackedStringArray()
	if not _started:
		begin(names)
		return ready
	if _candidates.is_empty() and names == _last:
		return ready                       # nothing came or went, and no file is still growing
	_last = names
	var present := {}
	var temps: Array[String] = []
	var new_temp := false
	for n in names:
		present[n] = true
		if is_temp(n):
			temps.append(n)
			if not _baseline.has(n):
				new_temp = true
	for n in _candidates.keys():
		if not present.has(n):
			_candidates.erase(n)
	for n in names:
		if _baseline.has(n) or _reported.has(n) or not is_importable(n):
			continue
		var size := int(size_of.call(n))
		var c: Dictionary = _candidates.get(n, {"size": -1, "stable": 0})
		if size > 0 and size == int(c["size"]):
			c["stable"] = int(c["stable"]) + 1
		else:
			c["stable"] = 0
		c["size"] = size
		_candidates[n] = c
		if int(c["stable"]) < STABLE_POLLS:
			continue
		if new_temp or _has_temp_sibling(n, temps):
			continue
		_reported[n] = true
		_candidates.erase(n)
		ready.append(n)
	return ready


## A temp file belongs to `name` when it starts with the full name or its base name
## ("pack.zip.part", "pack.zip.download", "pack.crdownload").
func _has_temp_sibling(name: String, temps: Array[String]) -> bool:
	var base := name.get_basename()
	for t in temps:
		if t.begins_with(name + ".") or t.get_basename() == base or t.get_basename() == name:
			return true
	return false


## Entries of a folder for update(): visible files + directories that look like browser temp bundles.
static func list_dir(path: String) -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(path) if not path.is_empty() and DirAccess.dir_exists_absolute(path) else null
	if d == null:
		return out
	d.list_dir_begin()
	var n := d.get_next()
	while not n.is_empty():
		if is_temp(n) if d.current_is_dir() else not n.begins_with("."):
			out.append(n)
		n = d.get_next()
	return out


## list_dir() of several folders on a worker: folder -> names.
static func list_dirs(paths: Array) -> Dictionary:
	return await Store.run_async(func() -> Dictionary:
		var out := {}
		for p: String in paths:
			out[p] = list_dir(p)
		return out, "Watched folders")


static func file_size(path: String) -> int:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return -1
	var n := fa.get_length()
	fa.close()
	return n


static func default_downloads_dir() -> String:
	return OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
