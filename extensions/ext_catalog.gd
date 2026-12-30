class_name ExtCatalog
extends RefCounted
## The extensions Table Imp offers in the marketplace: index.json of the repository Table-Imp-Extensions. Belongs to the
## computer like the extensions themselves, so it is no source of the workspace. A download goes to ExtShelf.add(), which checks
## the signature; the index is only a list and can make nothing run.
##
## {"extensions_index": 1, "extensions": [{id, version, api, min_app, name / description / news: {en, de …}, size, sha256,
##   download, image (file names in the same folder), updated}]}

const BASE := "https://raw.githubusercontent.com/Ga-Re/Table-Imp-Extensions/main/"
const VERSION := 1
const MAX_AGE_MS := 3600 * 1000
const MAX_INDEX := 1024 * 1024

## Test seam: replaces the network. fetch.call(url, opts) -> an Http.fetch result (may be async).
static var fetch_override: Callable = Callable()

static var _entries: Array = []
static var _read := false                # the saved copy was read
static var _at := -MAX_AGE_MS            # ticks_msec of the last answer
static var _busy := {}                   # id -> true while it downloads
static var _bus: Bus
static var loading := false
## Why the last try failed (English), "" = the list is up to date.
static var error := ""


class Bus extends RefCounted:
	signal changed


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


## Forget everything read in this run (tests).
static func reset() -> void:
	_entries = []
	_read = false
	_at = -MAX_AGE_MS
	_busy.clear()
	loading = false
	error = ""


static func _cache() -> String:
	return App.settings_dir().path_join("extension-catalog.json")


static func _fetch(url: String, opts: Dictionary) -> Dictionary:
	if fetch_override.is_valid():
		return await fetch_override.call(url, opts)
	if App.is_headless():
		return {"ok": false, "code": 0}
	return await (Engine.get_main_loop() as SceneTree).root.get_node("/root/Http").fetch(url, opts)


## The usable entries of an index, null = not one this version understands.
static func parse(d: Variant) -> Variant:
	if not (d is Dictionary) or not ((d as Dictionary).get("extensions") is Array) or Store.i(d.get("extensions_index", 1), 1) > VERSION:
		return null
	var out: Array = []
	var seen := {}
	for e: Variant in d["extensions"]:
		if e is Dictionary and ExtFile.valid_id(str(e.get("id", ""))) and not seen.has(str(e["id"])) \
				and _is_file(str(e.get("download", ""))) and not str(e.get("version", "")).is_empty():
			seen[str(e["id"])] = true
			out.append(e)
	return out


## A plain file name: everything lies beside the index.
static func _is_file(name: String) -> bool:
	return RegEx.create_from_string("^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$").search(name) != null


static func entries() -> Array:
	if not _read:
		_read = true
		var saved: Variant = parse(Store.read_json(_cache(), null))
		if saved is Array:
			_entries = saved
	return _entries


## Reads the list again (await), at most once an hour unless `force`.
static func refresh(force: bool = false) -> void:
	if loading or (not force and Time.get_ticks_msec() - _at < MAX_AGE_MS):
		return
	entries()
	loading = true
	bus().changed.emit()
	var res: Dictionary = await _fetch(BASE + "index.json", {"timeout": 20, "max_bytes": MAX_INDEX})
	loading = false
	var j := JSON.new()
	if int(res.get("code", 0)) == 404:           # nothing is offered yet
		_entries = []
		error = ""
		_at = Time.get_ticks_msec()
	elif bool(res.get("ok", false)) and j.parse((res["body"] as PackedByteArray).get_string_from_utf8()) == OK:
		var got: Variant = parse(j.data)
		if got is Array:
			_entries = got
			error = ""
			_at = Time.get_ticks_msec()
			Store.write_json(_cache(), j.data)
		else:
			error = "The list of extensions needs a newer version of Table Imp."
	else:
		error = "The list of extensions could not be loaded."
	bus().changed.emit()


## [{id, entry, package (ExtShelf entry or {}), state}], state: "get" | "installed" | "off" | "update" | "restart" | "too_new" (needs a
## newer app) | "broken" | "busy"
static func list() -> Array[Dictionary]:
	var have := {}
	for p in ExtShelf.packages():
		have[str(p["id"])] = p
	var out: Array[Dictionary] = []
	for e: Dictionary in entries():
		var id := str(e["id"])
		var p: Dictionary = have.get(id, {})
		out.append({"id": id, "entry": e, "package": p, "state": _state(e, p)})
	return out


static func _state(e: Dictionary, p: Dictionary) -> String:
	if _busy.has(str(e["id"])):
		return "busy"
	var here := bool(p.get("installed", false))
	var newer := here and AppUpdate.compare(str(e["version"]), str((p["manifest"] as Dictionary).get("version", "0"))) > 0
	if here and not newer:
		if bool(p["restart"]):
			return "restart"
		if not str(p["error"]).is_empty():
			return "broken"
		return "installed" if bool(p["on"]) else "off"
	if not fits(e):
		return "too_new"
	return "update" if newer else "get"


static func fits(e: Dictionary) -> bool:
	return Store.i(e.get("api", ExtFile.API)) == ExtFile.API and AppUpdate.compare(App.VERSION, str(e.get("min_app", "0"))) >= 0


## The version offered here when it is newer than `version` and fits this app, else "".
static func newer(id: String, version: String) -> String:
	for e: Dictionary in entries():
		if str(e["id"]) == id and fits(e) and AppUpdate.compare(str(e["version"]), version) > 0:
			return str(e["version"])
	return ""


static func is_busy(id: String) -> bool:
	return _busy.has(id)


## The name of an offered extension.
static func title(id: String) -> String:
	for e: Dictionary in entries():
		if str(e["id"]) == id:
			return ExtFile.text(e.get("name", id))
	return id


## id -> version of what is installed, read from the manifests only (cheap; the signature is checked elsewhere).
static func installed_versions() -> Dictionary:
	var out := {}
	for id in Store.list_dirs(Extensions.dir()):
		if ExtFile.valid_id(id):
			var m: Variant = Store.read_json(Extensions.dir(id).path_join("manifest.json"), null)
			if m is Dictionary:
				out[id] = str(m.get("version", "0"))
	return out


## New versions of installed extensions: [{id, name, version, min_app, fits}]. fits = false: this Table Imp is too old for it.
static func news() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var have := installed_versions()
	for e: Dictionary in entries():
		var id := str(e["id"])
		if have.has(id) and AppUpdate.compare(str(e["version"]), str(have[id])) > 0:
			out.append({"id": id, "name": title(id), "version": str(e["version"]), "min_app": str(e.get("min_app", "")), "fits": fits(e)})
	return out


static func updates() -> int:
	return list().filter(func(x: Dictionary) -> bool: return x["state"] == "update").size()


## Downloads the extension (unless this version is on the shelf already), checks and installs it (await).
## -> {ok, error (English), restart}
static func install(id: String) -> Dictionary:
	var e: Dictionary = {}
	for x: Dictionary in entries():
		if str(x["id"]) == id:
			e = x
	if e.is_empty() or _busy.has(id):
		return {"ok": false, "error": "" if _busy.has(id) else "The package could not be downloaded.", "restart": false}
	_busy[id] = true
	bus().changed.emit()
	var err := await _to_shelf(e)
	var done := ExtShelf.install(id) if err.is_empty() else {"ok": false, "error": err, "restart": false}
	_busy.erase(id)
	bus().changed.emit()
	return done


static func _to_shelf(e: Dictionary) -> String:
	var id := str(e["id"])
	var version := str(e["version"])
	var r := ExtFile.verify(ExtFile.read(ExtShelf.path(id))) if FileAccess.file_exists(ExtShelf.path(id)) else {"ok": false}
	if bool(r["ok"]) and AppUpdate.compare(str(r["manifest"].get("version", "0")), version) >= 0:
		return ""
	var res: Dictionary = await _fetch(BASE + str(e["download"]), {"timeout": 600, "max_bytes": ExtFile.MAX_PCK})
	if not bool(res.get("ok", false)):
		return "The package could not be downloaded."
	var body: PackedByteArray = res["body"]
	if ExtFile.sha(body).hex_encode() != str(e.get("sha256", "")).to_lower():
		return "The downloaded package is damaged. Please try again."
	Store.ensure_dir(ExtShelf.dir())
	var tmp := ExtShelf.dir().path_join(id + ".download")
	if not Store.write_bytes(tmp, body):
		return "The file could not be written."
	r = ExtFile.verify(ExtFile.read(tmp))
	var err := str(r["error"])
	if err.is_empty() and (str(r["manifest"]["id"]) != id or str(r["manifest"].get("version", "")) != version):
		err = "The downloaded package is damaged. Please try again."       # the index names another package than the file is
	if err.is_empty():
		err = str(ExtShelf.add(tmp)["error"])
	DirAccess.remove_absolute(tmp)
	return err


## The picture of an entry (await), kept per version. null = none.
static func picture(e: Dictionary) -> Image:
	var name := str(e.get("image", ""))
	if not _is_file(name) or name.get_extension().to_lower() != "png":
		return null
	var path := App.settings_dir().path_join("extension-pictures").path_join("%s-%s.png" % [e["id"], Store.safe_filename(str(e["version"]))])
	var img := Image.new()
	if not FileAccess.file_exists(path):
		var res: Dictionary = await _fetch(BASE + name, {"timeout": 30, "max_bytes": ExtFile.MAX_PICTURE, "picture": true})
		if not bool(res.get("ok", false)) or img.load_png_from_buffer(res["body"]) != OK:
			return null
		Store.ensure_dir(path.get_base_dir())
		Store.write_bytes(path, res["body"])
		return img
	return img if img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) == OK else null
