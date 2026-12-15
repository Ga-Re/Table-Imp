class_name LibArchive
extends RefCounted
## One reader for ZIP, 7z and RAR archives. ZIP files are read directly. Godot cannot read 7z / RAR, so these are unpacked
## into a scratch folder first, by a program that is already there: bsdtar (part of macOS and Windows 10+; reads 7z, RAR 4
## and RAR 5), else 7-Zip when it is installed. BLOCKING for 7z / RAR: call open() on a worker, or check is_ready() first.
##
## Archives are foreign data: links are deleted right after unpacking (nothing is ever followed), size and number of files
## are watched while the program runs, and it never asks for a password on the terminal.

const EXTS: Array[String] = ["zip", "7z", "rar"]
const STALL_MS := 180000                 # no new data for this long: give up
const KEEP_DAYS := 7

var error := ""
var folder := ""                         # scratch folder ("" = a ZIP)
var _zip: ZIPReader
var _path := ""


static func is_archive(path: String) -> bool:
	return EXTS.has(path.get_extension().to_lower())


## base: scratch folder of the app (cache/import_tmp). cancelled: Callable() -> bool, optional.
static func open(path: String, base: String, cancelled: Callable = Callable()) -> LibArchive:
	var a := LibArchive.new()
	a._path = path
	if path.get_extension().to_lower() == "zip":
		a._zip = ZIPReader.new()
		if a._zip.open(path) != OK:
			a.error = LibImport.T("the archive cannot be opened")
		return a
	a.error = unpack(path, base, cancelled)
	if a.error.is_empty():
		a.folder = folder_for(path, base)
	return a


func get_files() -> PackedStringArray:
	if _zip != null:
		return _zip.get_files()
	var out := PackedStringArray()
	if not folder.is_empty():
		_walk(folder, "", out)
	return out


func read_file(name: String) -> PackedByteArray:
	if _zip != null:
		return _zip.read_file(name)
	return FileAccess.get_file_as_bytes(folder.path_join(name))


func sizes() -> Dictionary:
	if _zip != null:
		return LibImport.zip_entry_sizes(_path)
	var out := {}
	for n in get_files():
		var f := FileAccess.open(folder.path_join(n), FileAccess.READ)
		out[n] = f.get_length() if f != null else 0
	return out


## discard = the scratch folder is not needed again (the import is done).
func close(discard: bool = false) -> void:
	if _zip != null:
		_zip.close()
	elif discard and not folder.is_empty():
		_remove(folder)


static func _walk(root: String, rel: String, out: PackedStringArray) -> void:
	var d := DirAccess.open(root.path_join(rel))
	if d == null:
		return
	d.include_hidden = true
	for f in d.get_files():
		if not d.is_link(f):
			out.append(rel.path_join(f))
	for s in d.get_directories():
		if not d.is_link(s):
			_walk(root, rel.path_join(s), out)

# ================================================================ unpacking

static var _mutex := Mutex.new()


## The scratch folder belongs to exactly this version of the file.
static func folder_for(path: String, base: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	var size := f.get_length() if f != null else 0
	return base.path_join("unpacked").path_join(("%s|%d|%d" % [path, size, FileAccess.get_modified_time(path)]).md5_text())


## Written next to the folder when everything is unpacked.
static func _mark(dir: String) -> String:
	return dir + ".done"


## True when open() returns at once.
static func is_ready(path: String, base: String) -> bool:
	return path.get_extension().to_lower() == "zip" or FileAccess.file_exists(_mark(folder_for(path, base)))


## BLOCKING. Unpacks a 7z / RAR file into its scratch folder. Returns "" or what went wrong (translated).
static func unpack(path: String, base: String, cancelled: Callable = Callable()) -> String:
	_mutex.lock()
	var err := _unpack(path, base, cancelled)
	_mutex.unlock()
	return err


static func _unpack(path: String, base: String, cancelled: Callable) -> String:
	if is_ready(path, base):
		return ""
	if not FileAccess.file_exists(path):
		return LibImport.T("the file cannot be read")
	_purge(base)
	var info := rar_info(path) if path.get_extension().to_lower() == "rar" else {}
	if bool(info.get("encrypted", false)):
		return LibImport.T("the archive is protected with a password. Please unpack it yourself and import the folder.")
	var split := bool(info.get("split", false))
	var progs := programs()
	if split:                                # bsdtar would silently leave out what is in the other parts
		progs = progs.filter(func(p: Array) -> bool: return p[0] == "7z")
		if progs.is_empty():
			return LibImport.T("the archive is split into several parts. Please unpack it yourself and import the folder, or install 7-Zip.")
	if progs.is_empty():
		return LibImport.T("no program for 7z and RAR archives was found. Please install 7-Zip, or unpack the archive yourself.")
	var dir := folder_for(path, base)
	var err := ""
	for p: Array in progs:
		_remove(dir)
		Store.ensure_dir(dir)
		err = _run(p, path, dir, cancelled)
		if err.is_empty() or err == LibImport.T("cancelled"):
			break
	if not err.is_empty():
		_remove(dir)
		return err
	_drop_links(dir)
	var done := FileAccess.open(_mark(dir), FileAccess.WRITE)
	if done == null:
		_remove(dir)
		return LibImport.T("the archive could not be unpacked")
	done.close()
	return ""


## [["tar" | "7z", path of the program]], best first.
static func programs() -> Array:
	var out: Array = []
	var tars: Array = ["/usr/bin/bsdtar"]
	var sevens: Array = ["/opt/homebrew/bin/7zz", "/usr/local/bin/7zz", "/opt/homebrew/bin/7z", "/usr/local/bin/7z", "/usr/bin/7zz", "/usr/bin/7z"]
	if OS.get_name() == "macOS":
		tars.append("/usr/bin/tar")
	elif OS.get_name() == "Windows":
		tars = [OS.get_environment("SystemRoot").replace("\\", "/").path_join("System32/tar.exe")]
		sevens = [OS.get_environment("ProgramFiles").replace("\\", "/").path_join("7-Zip/7z.exe")]
	for t: String in tars:
		if FileAccess.file_exists(t):
			out.append(["tar", t])
			break
	for s: String in sevens:
		if FileAccess.file_exists(s):
			out.append(["7z", s])
			break
	return out


static func _run(prog: Array, path: String, dir: String, cancelled: Callable) -> String:
	var args := PackedStringArray()
	if prog[0] == "tar":
		# the password option only keeps it from asking on the terminal
		args = PackedStringArray(["-x", "-m", "--no-same-owner", "--no-same-permissions", "--no-acls", "--no-xattrs", "--no-fflags", "--passphrase", "x", "-f", path, "-C", dir])
	else:
		args = PackedStringArray(["x", "-y", "-px", "-bso0", "-bsp0", "-o" + dir, path])
	var cmd := str(prog[1])
	if OS.get_name() != "Windows":
		# an app started from the Finder has no locale: names with umlauts need one
		args = PackedStringArray(["LC_ALL=en_US.UTF-8" if OS.get_name() == "macOS" else "LC_ALL=C.UTF-8", cmd]) + args
		cmd = "/usr/bin/env"
	var proc := OS.execute_with_pipe(cmd, args, false)
	if proc.is_empty():
		return LibImport.T("the archive could not be unpacked")
	var pid := int(proc["pid"])
	var text := ""
	var wait := 20
	var last := -1
	var last_change := Time.get_ticks_msec()
	var next_look := last_change + 400
	while OS.is_process_running(pid):
		text = (text + VideoTools._drain(proc["stderr"])).right(4000)
		VideoTools._drain(proc["stdio"])
		if cancelled.is_valid() and bool(cancelled.call()):
			OS.kill(pid)
			return LibImport.T("cancelled")
		var now := Time.get_ticks_msec()
		if now >= next_look:
			var use := _usage(dir)
			if int(use["files"]) > LibImport.MAX_ARCHIVE_FILES or int(use["bytes"]) > LibImport.MAX_ARCHIVE_BYTES:
				OS.kill(pid)
				return LibImport.T("the archive is too large")
			if int(use["bytes"]) != last:
				last = int(use["bytes"])
				last_change = now
			elif now - last_change > STALL_MS:
				OS.kill(pid)
				return LibImport.T("the archive could not be unpacked")
			# looking costs time itself when there are many files
			next_look = Time.get_ticks_msec() + maxi(400, (Time.get_ticks_msec() - now) * 10)
		OS.delay_msec(wait)
		wait = mini(wait + 10, 100)
	text += VideoTools._drain(proc["stderr"])
	if OS.get_process_exit_code(pid) == 0:
		var end := _usage(dir)
		if int(end["files"]) > LibImport.MAX_ARCHIVE_FILES or int(end["bytes"]) > LibImport.MAX_ARCHIVE_BYTES:
			return LibImport.T("the archive is too large")
		return ""
	var low := text.to_lower()
	if low.contains("encrypt") or low.contains("password") or low.contains("passphrase"):
		return LibImport.T("the archive is protected with a password. Please unpack it yourself and import the folder.")
	if low.contains("no space"):
		return LibImport.T("not enough free disk space to unpack the archive")
	return LibImport.T("the archive is damaged or uses a method the app cannot read")


static func _usage(dir: String) -> Dictionary:
	var out := {"files": 0, "bytes": 0}
	var names := PackedStringArray()
	_walk(dir, "", names)
	for n in names:
		var f := FileAccess.open(dir.path_join(n), FileAccess.READ)
		if f != null:
			out["bytes"] += f.get_length()
	out["files"] = names.size()
	return out


## What the header of a RAR file says: {split, encrypted} (encrypted = not even the names can be read).
static func rar_info(path: String) -> Dictionary:
	var out := {"split": false, "encrypted": false}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	var b := f.get_buffer(64)
	if b.size() >= 12 and b.slice(0, 7) == PackedByteArray([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00]):
		if b[9] == 0x73:                     # RAR 4 main header: crc 2, type 1, flags 2
			var flags := b.decode_u16(10)
			out["split"] = (flags & 1) != 0
			out["encrypted"] = (flags & 0x80) != 0
	elif b.size() >= 20 and b.slice(0, 8) == PackedByteArray([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x01, 0x00]):
		var pos := [12]                      # RAR 5: crc 4, then variable-length numbers: size, type, flags …
		_vint(b, pos)
		var type := _vint(b, pos)
		var flags := _vint(b, pos)
		if type == 4:
			out["encrypted"] = true
		elif type == 1:
			if flags & 1:
				_vint(b, pos)
			out["split"] = (_vint(b, pos) & 1) != 0
	return out


static func _vint(b: PackedByteArray, pos: Array) -> int:
	var v := 0
	var shift := 0
	while int(pos[0]) < b.size() and shift < 63:
		var x := b[int(pos[0])]
		pos[0] = int(pos[0]) + 1
		v |= (x & 0x7f) << shift
		shift += 7
		if x < 0x80:
			break
	return v

# ================================================================ scratch folders

## Links inside an archive may point anywhere on this computer: they go before anything else happens.
static func _drop_links(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	d.include_hidden = true
	for f in d.get_files() + d.get_directories():
		if d.is_link(f):
			d.remove(f)
	for s in d.get_directories():
		_drop_links(dir.path_join(s))


static func _remove(dir: String) -> void:
	if dir.get_base_dir().get_file() != "unpacked":
		return                               # only ever our own scratch folders
	_drop_links(dir)
	Store.remove_recursive(dir)
	if FileAccess.file_exists(_mark(dir)):
		DirAccess.remove_absolute(_mark(dir))


## Folders of archives that were never imported (the app was closed, the question never answered) and unfinished ones.
## Only called inside unpack(): nobody else is unpacking then.
static func _purge(base: String) -> void:
	var root := base.path_join("unpacked")
	if not DirAccess.dir_exists_absolute(root):
		return
	for d in DirAccess.get_directories_at(root):
		var mark := _mark(root.path_join(d))
		if not FileAccess.file_exists(mark) or Time.get_unix_time_from_system() - float(FileAccess.get_modified_time(mark)) > KEEP_DAYS * 86400.0:
			_remove(root.path_join(d))
