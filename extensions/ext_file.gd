class_name ExtFile
extends RefCounted
## The file of an extension (.timp): a zip with
##   manifest.json   {format: "table-imp-extension", id, version, api, min_app, entry, sha256 (of module.pck), size,
##                   name / description: {en, de …}, docks: [names], settings: [see ExtSettings]}
##   manifest.sig    signature (RSA, SHA-256) over manifest.json
##   module.pck      code and media, everything below res://modules/<id>/
##   picture.png     optional, for the list of packages (its hash is picture_sha256 in the manifest)
## Only files signed by the author of Table Imp are accepted; an extension may do whatever the app may do.

const FORMAT := "table-imp-extension"
## Number of the interface extensions work with (ExtApi, docks, GameEvents). Raise it when an old extension would break.
const API := 1
const PARTS := ["manifest.json", "manifest.sig", "module.pck"]
const PICTURE := "picture.png"
const MAX_MANIFEST := 1024 * 1024
const MAX_PICTURE := 2 * 1024 * 1024
const MAX_PCK := 512 * 1024 * 1024

## Tests sign with a key of their own (public part, PEM); "" = the key of the app.
static var test_key := ""


static func sha(b: PackedByteArray) -> PackedByteArray:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(b)
	return h.finish()


## Is the .timp at `path` an extension (else: a content package, DmcPack)? Reads its manifest only.
static func is_extension(path: String) -> bool:
	var sizes := LibImport.zip_entry_sizes(path)
	if int(sizes.get("manifest.json", 0)) > DmcPack.MAX_JSON_BYTES or not sizes.has("manifest.json"):
		return false
	var z := ZIPReader.new()
	if z.open(path) != OK:
		return false
	var m: Variant = JSON.parse_string(z.read_file("manifest.json").get_string_from_utf8())
	z.close()
	return m is Dictionary and str((m as Dictionary).get("format", "")) == FORMAT


## The parts of the file {name: bytes}; {} when it is no extension or too big.
static func read(path: String) -> Dictionary:
	var sizes := LibImport.zip_entry_sizes(path)
	for n: String in PARTS:
		if not sizes.has(n) or int(sizes[n]) > (MAX_PCK if n == "module.pck" else MAX_MANIFEST):
			return {}
	var z := ZIPReader.new()
	if z.open(path) != OK:
		return {}
	var out := {}
	for n: String in PARTS:
		out[n] = z.read_file(n)
	if sizes.has(PICTURE) and int(sizes[PICTURE]) <= MAX_PICTURE:
		out[PICTURE] = z.read_file(PICTURE)
	z.close()
	return out


## The parts of an installed extension.
static func read_dir(dir: String) -> Dictionary:
	var out := {}
	for n: String in PARTS:
		if not FileAccess.file_exists(dir.path_join(n)):
			return {}
		out[n] = FileAccess.get_file_as_bytes(dir.path_join(n))
	if FileAccess.file_exists(dir.path_join(PICTURE)):
		out[PICTURE] = FileAccess.get_file_as_bytes(dir.path_join(PICTURE))
	return out


## The picture of checked parts (verify), null = none.
static func picture(parts: Dictionary) -> Image:
	if not parts.has(PICTURE):
		return null
	var i := Image.new()
	return i if i.load_png_from_buffer(parts[PICTURE]) == OK else null


## Everything that must be right before a single line of the extension runs: {ok, error (English), manifest}
static func verify(parts: Dictionary) -> Dictionary:
	if parts.is_empty():
		return _no("The file is not an extension or damaged.")
	var mb: PackedByteArray = parts["manifest.json"]
	var key := CryptoKey.new()
	if key.load_from_string(test_key if not test_key.is_empty() else ExtKey.PEM, true) != OK:
		return _no("The signature cannot be checked.")
	var sig: PackedByteArray = parts["manifest.sig"]
	if sig.is_empty() or not Crypto.new().verify(HashingContext.HASH_SHA256, sha(mb), sig, key):
		return _no("The signature is not valid. Only extensions made by the author of Table Imp are accepted.")
	var m: Variant = JSON.parse_string(mb.get_string_from_utf8())
	if not (m is Dictionary) or str((m as Dictionary).get("format", "")) != FORMAT or not valid_id(str(m.get("id", ""))):
		return _no("The file is not an extension or damaged.")
	if sha(parts["module.pck"]).hex_encode() != str(m.get("sha256", "")):
		return _no("The content was changed after it was signed.")
	if parts.has(PICTURE) != m.has("picture_sha256") or (parts.has(PICTURE) and sha(parts[PICTURE]).hex_encode() != str(m["picture_sha256"])):
		return _no("The content was changed after it was signed.")
	var entry := str(m.get("entry", ""))
	if not entry.begins_with("res://modules/%s/" % m["id"]) or entry.contains("..") or entry.get_extension() != "gd":
		return _no("The file is not an extension or damaged.")
	if int(m.get("api", 0)) != API:
		return _no("The extension does not fit this version of Table Imp. Update both.", m)
	if AppUpdate.compare(App.VERSION, str(m.get("min_app", "0"))) < 0:
		return _no("The extension needs a newer version of Table Imp.", m)
	return {"ok": true, "error": "", "manifest": m}


static func _no(error: String, m: Dictionary = {}) -> Dictionary:
	return {"ok": false, "error": error, "manifest": m}


## Lower-case letters, digits and "-": the id is a folder name.
static func valid_id(id: String) -> bool:
	return RegEx.create_from_string("^[a-z0-9][a-z0-9-]{0,63}$").search(id) != null


## A text of the manifest ({en, de …} or a plain text) in the language of the app.
static func text(v: Variant) -> String:
	if v is Dictionary:
		return str((v as Dictionary).get(I18n.language, (v as Dictionary).get("en", "")))
	return str(v) if v != null else ""
