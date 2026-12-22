class_name SafeZip
extends RefCounted
## Writes a ZIP file that is known to be complete: it is written to `<target>.tmp`, opened again, compared (names, sizes,
## content readable) and only then renamed over the target. ZIPPacker returns OK for every call even on a full disk, so its
## return values say nothing. An existing target stays untouched when anything fails. Works on a worker thread.
##
##     var z := SafeZip.new()
##     if z.open(target) == OK:
##         for f in files:
##             if z.add_file(rel(f), f) != OK and z.error != OK:
##                 break                      # writing failed or the app quits; an unreadable file is only in z.skipped
##     var err := z.finish()                  # always call it; OK = the complete ZIP is at target

const BLOCK := 4 * 1024 * 1024
## At most this many entries are unpacked for the check, spread over the file: ZIPReader searches from the start for each.
const READ_BACK_COUNT := 200
## Entries up to this size are unpacked once for the check; larger ones are compared by their size only.
const READ_BACK_MAX := 64 * 1024 * 1024
const MAX_ENTRY := 0xffffffff

## First fatal error (OK = none). ERR_SKIP = stopped because the app is quitting (stop_on_quit).
var error: int = OK
## Entry names whose source file could not be read (they are not in the ZIP): tell the user.
var skipped := PackedStringArray()
## Number of entries written.
var count: int:
	get: return _sizes.size()
## Long jobs: stop with ERR_SKIP when the app quits (nothing is left behind).
var stop_on_quit := false

var _zip: ZIPPacker = null
var _target := ""
var _sizes: Dictionary = {}                # entry name -> bytes


func open(target: String) -> int:
	_target = target
	_zip = ZIPPacker.new()
	error = _zip.open(_tmp())
	if error != OK:
		_zip = null
	return error


func add_bytes(name: String, bytes: PackedByteArray) -> int:
	if not _start(name):
		return error
	_put(bytes)
	_zip.close_file()
	_sizes[name] = bytes.size()
	return error


## A file that cannot be read is noted in `skipped` (returns its error; `error` stays OK).
func add_file(name: String, path: String) -> int:
	if error != OK:
		return error
	var fa := FileAccess.open(path, FileAccess.READ)
	var size := fa.get_length() if fa != null else 0
	if fa == null or size > MAX_ENTRY:
		skipped.append(name)
		return ERR_FILE_CANT_OPEN
	# the first block is read before the entry is begun: most unreadable files (cloud files) show here
	var block := fa.get_buffer(mini(BLOCK, size))
	if block.size() != mini(BLOCK, size):
		skipped.append(name)
		return ERR_FILE_CANT_READ
	if not _start(name):
		return error
	var done := 0
	while error == OK:
		_put(block)
		done += block.size()
		if done >= size:
			break
		block = fa.get_buffer(mini(BLOCK, size - done))
		if block.is_empty():
			error = ERR_FILE_CANT_READ         # broke off in the middle: the entry cannot be taken back
		_check_quit()
	_zip.close_file()
	_sizes[name] = done
	return error


## Closes, checks and moves the ZIP to its target. -> OK or an error; then the target is as before and nothing is left over.
func finish() -> int:
	if _zip != null:
		_zip.close()
		_zip = null
		if error == OK:
			error = verify(_tmp(), _sizes, stop_on_quit)
		if error == OK and not Store._replace(_tmp(), _target):
			error = ERR_FILE_CANT_WRITE
		if error != OK:
			DirAccess.remove_absolute(_tmp())
	return error


## Is the ZIP at `path` complete? Names and sizes of all entries, the content of a sample (the last ones included, where a full
## disk shows). sizes: {entry name: bytes}. -> OK | ERR_FILE_CANT_WRITE | ERR_SKIP (quitting)
static func verify(path: String, sizes: Dictionary, stop_on_quit: bool = false) -> int:
	var zr := ZIPReader.new()
	if zr.open(path) != OK:
		return ERR_FILE_CANT_WRITE
	var names := Array(zr.get_files()).filter(func(n: String) -> bool: return not n.ends_with("/"))   # ZIPPacker adds the folders
	var listed := LibImport.zip_entry_sizes(path)          # {} for a ZIP above 4 GB (zip64)
	var ok := names.size() == sizes.size()
	var step := maxi(1, ceili(float(names.size()) / READ_BACK_COUNT))
	for i in names.size():
		if not ok:
			break
		var name := str(names[i])
		if stop_on_quit and Store.quitting():
			zr.close()
			return ERR_SKIP
		var want := int(sizes.get(name, -1))
		ok = want >= 0 and (listed.is_empty() or int(listed.get(name, -1)) == want)
		if ok and want > 0 and want <= READ_BACK_MAX and (names.size() - 1 - i) % step == 0:
			ok = zr.read_file(name).size() == want
	zr.close()
	return OK if ok else ERR_FILE_CANT_WRITE


func _tmp() -> String:
	return _target + ".tmp"


func _start(name: String) -> bool:
	_check_quit()
	if error == OK:
		if _zip == null:
			error = ERR_UNCONFIGURED
		elif _sizes.has(name):
			error = ERR_ALREADY_EXISTS
		else:
			error = _zip.start_file(name) as int
	return error == OK


func _put(bytes: PackedByteArray) -> void:
	var err := _zip.write_file(bytes)
	if err != OK and error == OK:
		error = err


func _check_quit() -> void:
	if stop_on_quit and error == OK and Store.quitting():
		error = ERR_SKIP
