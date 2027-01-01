class_name GenPacks
extends RefCounted
## List packages: lists, own generators and a selection for one theme ("Sea and harbour"), from Marketplace → Lists or a file.
## One file per package, <workspace>/gen/packs/<id>.json (so it goes with the workspace, like what refers to it):
##   {"dmc_lists": 1, "id", "version", "name": {en, de}, "description": {en, de}, "author", "license", "icon",
##    "lists": [{id, name: [en, de], mode, target, row {gen, label, chance, gm}, species, learn, entries: [{text: [en, de], group, f, if, cp}]}],
##    "sets": [{id, name: [en, de], off: [supplied lists that are left out]}], "generators": [GenKit definition]}
## In the app every id stands with the id of its package in front ("sea.sailors"); inside a package they stand without it.
## A package is never changed: what the GM switches off or adds is kept in lists.json (GenLists) and outlives an update.
##
## The package file is a .timp (DmcPack) with lists/pack.json, manifest entry {"area": "lists", "id"}. The offer is
## <repository>/lists/index.json: {"lists_index": 1, "packs": [{id, version, name, description, icon, size, sha256, download, lists, entries,
## generators: [names], examples: [{en, de}]}]}.

const BASE := "https://raw.githubusercontent.com/Ga-Re/Table-Imp-Extensions/main/lists/"
const INDEX_VERSION := 1
const MAX_DOWNLOAD := 8 * 1024 * 1024
const MAX_LISTS := 60
const MAX_ENTRIES := 2000


class Hub extends RefCounted:
	signal changed


static var _hub: Hub
static var _packs: Dictionary = {}           # id -> document with full ids
static var _from := ""
static var _offers: Array = []
static var _offers_read := false
## Checks: func(url, opts) -> {ok, body} instead of the internet.
static var fetch_override: Callable = Callable()


static func hub() -> Hub:
	if _hub == null:
		_hub = Hub.new()
	return _hub


static func dir() -> String:
	return App.ws("gen", "packs")


static func _path(id: String) -> String:
	return dir().path_join(id + ".json")


static func _all() -> Dictionary:
	if _from != dir():
		_from = dir()
		_packs = {}
		for f in DirAccess.get_files_at(_from) if DirAccess.dir_exists_absolute(_from) else PackedStringArray():
			if f.ends_with(".json"):
				var d := _whole(Store.read_json(_from.path_join(f), {}))
				if not d.is_empty():
					_packs[d["id"]] = d
	return _packs


static func refresh() -> void:
	_from = ""
	GenLists.forget()
	GenKit.hub().changed.emit()
	hub().changed.emit()

# ================================================================ reading

static func _dicts(v: Variant, most: int) -> Array:
	return (v as Array).filter(func(e: Variant) -> bool: return e is Dictionary).slice(0, most) if v is Array else []


## A package document, checked and with full ids ({} = it is none).
static func _whole(raw: Variant) -> Dictionary:
	if not (raw is Dictionary) or not (raw as Dictionary).has("dmc_lists"):
		return {}
	var d: Dictionary = raw
	var id := Store.slugify(str(d.get("id", "")), 40)
	if id.is_empty():
		return {}
	var pre := id + "."
	var out := {"id": id, "version": str(d.get("version", "1.0.0")), "name": d.get("name", id), "description": d.get("description", ""), "author": str(d.get("author", "")),
		"license": str(d.get("license", "")), "icon": str(d.get("icon", "list")), "lists": [], "sets": [], "generators": [], "entries": {}}
	if not UI.has_icon(out["icon"]):
		out["icon"] = "list"
	var mine := {}
	for l: Dictionary in _dicts(d.get("lists"), MAX_LISTS):
		mine[str(l.get("id", ""))] = pre + str(l.get("id", ""))
	for g: Dictionary in _dicts(d.get("generators"), MAX_LISTS):
		mine["own:" + str(g.get("id", ""))] = "own:" + pre + str(g.get("id", ""))
	for l: Dictionary in _dicts(d.get("lists"), MAX_LISTS):
		var row: Dictionary = (l["row"] as Dictionary).duplicate() if l.get("row") is Dictionary else {}
		if mine.has(str(row.get("gen", ""))):
			row["gen"] = mine[str(row["gen"])]
		(out["lists"] as Array).append({"id": pre + str(l.get("id", "")), "name": l.get("name", ""), "pack": out["name"], "mode": str(l.get("mode", "free")), "target": str(l.get("target", "")),
			"row": row, "species": str(l.get("species", "")), "learn": bool(l.get("learn", true))})
		out["entries"][pre + str(l.get("id", ""))] = _dicts(l.get("entries"), MAX_ENTRIES)
	var every := (out["lists"] as Array).map(func(l: Dictionary) -> String: return l["id"])
	for s: Dictionary in _dicts(d.get("sets"), MAX_LISTS):
		(out["sets"] as Array).append({"id": pre + str(s.get("id", "")), "name": s.get("name", ""), "lists": every, "off": s.get("off", []) if s.get("off") is Array else []})
	for g: Dictionary in _dicts(d.get("generators"), MAX_LISTS):
		var def := GenKit.clean(g)
		def["id"] = pre + str(g.get("id", ""))
		def["from"] = "pack"
		def["pack"] = GenEngine.loc(out["name"])
		for r: Dictionary in def["rows"]:
			r["list"] = mine.get(r["list"], r["list"])
			r["gen"] = mine.get(r["gen"], r["gen"])
		(out["generators"] as Array).append(def)
	return out


static func installed() -> Array:
	var out := _all().keys()
	out.sort()
	return out


static func is_installed(id: String) -> bool:
	return _all().has(id)


static func pack(id: String) -> Dictionary:
	return _all().get(id, {})


static func title(id: String) -> String:
	return GenEngine.loc(pack(id).get("name", id.capitalize()))


static func version(id: String) -> String:
	return str(pack(id).get("version", ""))


static func _joined(key: String) -> Array:
	var out: Array = []
	for id: String in installed():
		out.append_array(_packs[id][key])
	return out


static func lists() -> Array:
	return _joined("lists")


static func sets() -> Array:
	return _joined("sets")


static func generators() -> Array:
	return _joined("generators")


static func entries(list_id: String) -> Array:
	return pack(list_id.get_slice(".", 0)).get("entries", {}).get(list_id, [])


## {lists, entries, generators: [names]} of an installed package.
static func facts(id: String) -> Dictionary:
	var p := pack(id)
	var n := 0
	for l: String in p.get("entries", {}):
		n += (p["entries"][l] as Array).size()
	return {"lists": (p.get("lists", []) as Array).size(), "entries": n, "generators": (p.get("generators", []) as Array).map(func(g: Dictionary) -> String: return GenEngine.loc(g["name"]))}

## Lists of a package that have a part in the results by themselves (the others are only named).
static func _working(id: String) -> Array:
	return (pack(id).get("lists", []) as Array).filter(func(l: Dictionary) -> bool: return l["mode"] != "free").map(func(l: Dictionary) -> String: return l["id"])


## Are its lists switched on in the selection that is in use?
static func used(id: String) -> bool:
	return _working(id).any(func(l: String) -> bool: return GenLists.is_on(l))


static func use(id: String, on: bool) -> void:
	GenLists.switch_all(_working(id), on)

# ================================================================ installing

static func is_package(path: String) -> bool:
	var r := DmcPack.open_pack(path)
	return bool(r.get("ok", false)) and ((r["manifest"] as Dictionary).get("entries", []) as Array).any(func(e: Variant) -> bool: return e is Dictionary and str(e.get("area", "")) == "lists")


## -> {ok, id, name, error (English)}
static func install_file(path: String) -> Dictionary:
	var bad := func(text: String) -> Dictionary: return {"ok": false, "id": "", "name": "", "error": text}
	var r := DmcPack.read(path)
	if not bool(r.get("ok", false)):
		return bad.call(str(r.get("error", "")))
	var d := DmcPack.json_of(r["files"], "lists/pack.json")
	var whole := _whole(d)
	if whole.is_empty():
		return bad.call("This is not a list package.")
	Store.ensure_dir(dir())
	if not Store.write_json(_path(str(whole["id"])), d):
		return bad.call("The file could not be written.")
	refresh()
	return {"ok": true, "id": whole["id"], "name": title(str(whole["id"])), "error": ""}


static func remove(id: String) -> void:
	if is_installed(id) and FileAccess.file_exists(_path(id)):
		Store.trash(_path(id))
		refresh()

# ================================================================ the offer

static func _fetch(url: String, opts: Dictionary) -> Dictionary:
	if fetch_override.is_valid():
		return await fetch_override.call(url, opts)
	if App.is_headless():
		return {"ok": false}
	return await (Engine.get_main_loop() as SceneTree).root.get_node("/root/Http").fetch(url, opts)


## The packages on offer (await); [] = none or not reachable. Read once in a run unless `fresh`.
static func available(fresh := false) -> Array:
	if not _offers_read or fresh:
		var res: Dictionary = await _fetch(BASE + "index.json", {"timeout": 20, "max_bytes": 1024 * 1024})
		var j := JSON.new()
		if bool(res.get("ok", false)) and j.parse((res["body"] as PackedByteArray).get_string_from_utf8()) == OK and j.data is Dictionary \
				and (j.data as Dictionary).get("packs") is Array and Store.i((j.data as Dictionary).get("lists_index", 1), 1) <= INDEX_VERSION:
			_offers = (j.data["packs"] as Array).filter(func(e: Variant) -> bool:
				return e is Dictionary and Store.slugify(str(e.get("id", "")), 40) == str(e.get("id", "")) and not str(e.get("id", "")).is_empty() and ArtPacks._is_file(str(e.get("download", ""))))
			_offers_read = true
	return _offers


static func known_offers() -> Array:
	return _offers


static func has_update(offer: Dictionary) -> bool:
	var id := str(offer.get("id", ""))
	return is_installed(id) and OfficialPacks.is_newer(str(offer.get("version", "")), version(id))


## Downloads and installs a package of the offer (await). -> as install_file()
static func download(offer: Dictionary) -> Dictionary:
	var res: Dictionary = await _fetch(BASE + str(offer.get("download", "")), {"timeout": 120, "max_bytes": MAX_DOWNLOAD})
	var bad := {"ok": false, "id": "", "name": "", "error": "The package could not be downloaded."}
	if not bool(res.get("ok", false)) or not (res.get("body") is PackedByteArray):
		return bad
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(res["body"])
	if ctx.finish().hex_encode() != str(offer.get("sha256", "")).to_lower():
		bad["error"] = "The downloaded package is damaged. Please try again."
		return bad
	var path := OfficialPacks.cache_dir().path_join("lists-%s.timp" % str(offer["id"]))
	if not Store.write_bytes(path, res["body"]):
		bad["error"] = "The file could not be written."
		return bad
	var r := install_file(path)
	DirAccess.remove_absolute(path)
	return r
