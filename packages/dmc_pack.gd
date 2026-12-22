class_name DmcPack
extends RefCounted
## The package file (wiki stage 6): a zip with the extension .timp.
##   manifest.json   {format: "table-imp-package", format_version, id, title, author, version, description, license: {spdx, name,
##                   url}, attribution, created, cover ("media/…" or ""), counts: {area: n}, entries: [{area, id, title, file}],
##                   media: {"media/<file>": {name, kind}}}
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
	"world", "pages", "world_maps", "maps", "campaign", "notes", "designs", "calendars", "language", "look", "icons", "sheets", "conditions", "comp_art", "templates"]  # wiki stage 7; language, look, icons: app shell; sheets: templates; conditions: token art


## Write a package. files: {relative path: PackedByteArray | String}. -> "" or an English error.
static func write(path: String, manifest: Dictionary, files: Dictionary) -> String:
	var zp := ZIPPacker.new()
	if zp.open(path) != OK:
		return "The file could not be written."
	var err := _put(zp, "manifest.json", JSON.stringify(manifest, "\t").to_utf8_buffer())
	for rel: String in files:
		if not err.is_empty():
			break
		var v: Variant = files[rel]
		var bytes: PackedByteArray = v if v is PackedByteArray else str(v).to_utf8_buffer()
		err = _put(zp, rel, bytes)
	zp.close()
	return err


static func _put(zp: ZIPPacker, rel: String, bytes: PackedByteArray) -> String:
	if zp.start_file(rel) != OK or zp.write_file(bytes) != OK:
		return "The file could not be written."
	zp.close_file()
	return ""


## Read a package: {ok, error (English), manifest, files: {rel: PackedByteArray}} – only safe, known paths.
static func read(path: String) -> Dictionary:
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
		zr.close()
		return {"ok": false, "error": "The package holds too many files."}
	if not names.has("manifest.json"):
		zr.close()
		return {"ok": false, "error": "This is not a Table Imp package (manifest.json is missing)."}
	var files := {}
	var total := 0
	for n: String in names:
		if n.ends_with("/") or not safe_path(n):
			continue
		var bytes := zr.read_file(n)
		if bytes.size() > MAX_FILE_BYTES:
			zr.close()
			return {"ok": false, "error": "A file in the package is too big."}
		total += bytes.size()
		if total > MAX_TOTAL_BYTES:
			zr.close()
			return {"ok": false, "error": "The package is too big."}
		files[n] = bytes
	zr.close()
	var mb: PackedByteArray = files.get("manifest.json", PackedByteArray())
	var m: Variant = JSON.parse_string(mb.get_string_from_utf8()) if mb.size() <= MAX_JSON_BYTES else null
	if not (m is Dictionary) or str((m as Dictionary).get("format", "")) != FORMAT:
		return {"ok": false, "error": "This is not a Table Imp package (manifest.json is missing)."}
	if int((m as Dictionary).get("format_version", 0)) > FORMAT_VERSION:
		return {"ok": false, "error": "The package was made by a newer Table Imp. Update the app first."}
	return {"ok": true, "error": "", "manifest": m, "files": files}


## A relative path inside a package that may be read: manifest.json or <known folder>/<file name>, nothing else.
static func safe_path(rel: String) -> bool:
	if rel == "manifest.json":
		return true
	if rel.begins_with("/") or rel.contains("\\") or rel.contains("..") or rel.contains(":") or rel.length() > 200:
		return false
	var parts := rel.split("/")
	if parts.size() != 2 or not FOLDERS.has(parts[0]):
		return false
	var f := parts[1]
	return not f.is_empty() and not f.begins_with(".") and Store.safe_filename(f) == f


## JSON of one file of a read package ({} when missing / broken / too big).
static func json_of(files: Dictionary, rel: String) -> Dictionary:
	var b: Variant = files.get(rel)
	if not (b is PackedByteArray) or (b as PackedByteArray).size() > MAX_JSON_BYTES:
		return {}
	var v: Variant = JSON.parse_string((b as PackedByteArray).get_string_from_utf8())
	return v if v is Dictionary else {}
