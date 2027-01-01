class_name DmcPack
extends RefCounted
## The package file (wiki stage 6): a zip with the extension .timp.
##   manifest.json   {format: "table-imp-package", format_version, id, title, author, version, description, license: {spdx, name,
##                   url}, attribution, created, cover ("media/…" or ""), counts: {area: n}, entries: [{area, id, title, file}],
##                   media: {"media/<file>": {name, kind}},
##                   folders (optional): {"media/<file>" | "<area>/<entry id>": {cat, path: [names], looks}} – LibFolders,
##                   grounds (optional): [{id, key: "own-…", name, icon, color}] – own grounds the entries name (GroundKinds)}
##   <area>/<entry id>.json   one entry (PkgAreas.export_entry)
##   media/<file>             pictures the entries use (library pictures, portraits, tokens)
## Reading is careful: only known top folders, no "..", no absolute paths, limited sizes and counts.

const EXT := "timp"
const FORMAT := "table-imp-package"
const FORMAT_VERSION := 1
const MAX_FILES := 4000
const MAX_FILE_BYTES := 64 * 1024 * 1024
const MAX_TOTAL_BYTES := 768 * 1024 * 1024
const MAX_JSON_BYTES := 8 * 1024 * 1024
const FOLDERS := ["monsters", "npcs", "characters", "roll_tables", "encounter_tables", "travel", "media",
	"world", "pages", "world_maps", "maps", "campaign", "notes", "designs", "calendars", "language", "look", "icons", "sheets", "conditions", "comp_art", "templates", "art", "lists"]  # wiki stage 7; language, look, icons: app shell; sheets: templates; conditions: token art


## Write a package. files: {relative path: PackedByteArray | String}. -> "" or an English error.
static func write(path: String, manifest: Dictionary, files: Dictionary) -> String:
	var zp := SafeZip.new()
	if zp.open(path) == OK:
		zp.add_bytes("manifest.json", JSON.stringify(manifest, "\t").to_utf8_buffer())
		for rel: String in files:
			var v: Variant = files[rel]
			var bytes: PackedByteArray = v if v is PackedByteArray else str(v).to_utf8_buffer()
			if zp.add_bytes(rel, bytes) != OK:
				break
	return "" if zp.finish() == OK else "The file could not be written."


## The files of an opened package (open_pack). They stay in the zip and are unpacked one by one when they are asked for: a
## package with hundreds of pictures costs no memory while its preview is open. The zip stays open as long as this lives.
class Files extends RefCounted:
	## Files that could not be unpacked although the package lists them (it was changed or its disk is gone).
	var failed := PackedStringArray()
	var _zip: ZIPReader
	var _sizes: Dictionary = {}          # path -> size the zip declares (-1 = not known)
	var _last := ""                      # the file unpacked last (has_file() + bytes() read it once)
	var _last_bytes := PackedByteArray()

	func names() -> PackedStringArray:
		return PackedStringArray(_sizes.keys())

	## Listed in the package.
	func lists(rel: String) -> bool:
		return _sizes.has(rel)

	## Listed and readable: unpacks it (bytes() then has it at once).
	func has_file(rel: String) -> bool:
		if not _sizes.has(rel):
			return false
		if _last != rel:
			var b := _zip.read_file(rel)
			var size := int(_sizes[rel])
			if size >= 0 and b.size() != size:
				if not failed.has(rel):
					failed.append(rel)
				return false
			_last = rel
			_last_bytes = b
		return true

	func bytes(rel: String) -> PackedByteArray:
		return _last_bytes if has_file(rel) else PackedByteArray()

	## JSON of a file ({} when missing / broken / too big).
	func json(rel: String) -> Dictionary:
		if int(_sizes.get(rel, 0)) > MAX_JSON_BYTES:
			return {}
		return DmcPack.json_of({rel: bytes(rel)}, rel)


## Open a package without unpacking its pictures: {ok, error (English), manifest, files: Files} – only safe, known paths.
## Works on a worker thread.
static func open_pack(path: String) -> Dictionary:
	# the sizes the zip declares are checked BEFORE anything is unpacked: a tiny file must not unpack into gigabytes
	var sizes := LibImport.zip_entry_sizes(path)
	if sizes.is_empty() and FileAccess.file_exists(path):
		var zcheck := ZIPReader.new()
		if zcheck.open(path) == OK:
			zcheck.close()
			return {"ok": false, "error": "The package cannot be read safely (an unusual zip file)."}
	var declared := 0
	for n: Variant in sizes:
		declared += int(sizes[n])
		if int(sizes[n]) > MAX_FILE_BYTES:
			return {"ok": false, "error": "A file in the package is too big."}
	if declared > MAX_TOTAL_BYTES:
		return {"ok": false, "error": "The package is too big."}
	var zr := ZIPReader.new()
	if zr.open(path) != OK:
		return {"ok": false, "error": "This is not a package (not a readable zip file)."}
	var names := zr.get_files()
	if names.size() > MAX_FILES:
		return {"ok": false, "error": "The package holds too many files."}
	if not names.has("manifest.json"):
		return {"ok": false, "error": "This is not a Table Imp package (manifest.json is missing)."}
	var files := Files.new()
	files._zip = zr
	for n: String in names:
		if not n.ends_with("/") and safe_path(n):
			files._sizes[n] = int(sizes.get(n, -1))
	var mb := files.bytes("manifest.json")
	var m: Variant = JSON.parse_string(mb.get_string_from_utf8()) if mb.size() <= MAX_JSON_BYTES else null
	if not (m is Dictionary) or str((m as Dictionary).get("format", "")) != FORMAT:
		return {"ok": false, "error": "This is not a Table Imp package (manifest.json is missing)."}
	if int((m as Dictionary).get("format_version", 0)) > FORMAT_VERSION:
		return {"ok": false, "error": "The package was made by a newer Table Imp. Update the app first."}
	return {"ok": true, "error": "", "manifest": m, "files": files}


## Read a whole package into memory: {ok, error (English), manifest, files: {rel: PackedByteArray}} – only safe, known paths.
## For small packages (languages, designs, icons); others: open_pack().
static func read(path: String) -> Dictionary:
	var r := open_pack(path)
	if not bool(r["ok"]):
		return r
	var pack: Files = r["files"]
	var files := {}
	var total := 0
	for n in pack.names():
		var bytes := pack._zip.read_file(n)
		if bytes.size() > MAX_FILE_BYTES:
			return {"ok": false, "error": "A file in the package is too big."}
		total += bytes.size()
		if total > MAX_TOTAL_BYTES:
			return {"ok": false, "error": "The package is too big."}
		files[n] = bytes
	r["files"] = files
	return r


## A relative path inside a package that may be read: manifest.json or <known folder>/<file name>, nothing else (art: up to two folders more).
static func safe_path(rel: String) -> bool:
	if rel == "manifest.json":
		return true
	if rel.begins_with("/") or rel.contains("\\") or rel.contains("..") or rel.contains(":") or rel.length() > 200:
		return false
	var parts := rel.split("/")
	if parts.size() < 2 or parts.size() > (4 if parts[0] == "art" else 2) or not FOLDERS.has(parts[0]):
		return false                         # a picture style has folders of its own (art/compendium/monster/…)
	for f: String in parts.slice(1):
		if f.is_empty() or f.begins_with(".") or Store.safe_filename(f) != f:
			return false
	return true


## JSON of one file of a read package ({} when missing / broken / too big).
static func json_of(files: Dictionary, rel: String) -> Dictionary:
	var b: Variant = files.get(rel)
	if not (b is PackedByteArray) or (b as PackedByteArray).size() > MAX_JSON_BYTES:
		return {}
	var v: Variant = JSON.parse_string((b as PackedByteArray).get_string_from_utf8())
	return v if v is Dictionary else {}
