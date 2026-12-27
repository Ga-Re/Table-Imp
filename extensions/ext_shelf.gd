class_name ExtShelf
extends RefCounted
## The packages the user can choose from: one file <id>.timp each in App.settings_dir()/extension-packages. Being here means
## available, not installed. Today the files are added by hand; the marketplace will put its downloads here with add(), so
## choosing, installing, updating and removing stay the same.


static func dir() -> String:
	return App.settings_dir().path_join("extension-packages")


static func path(id: String) -> String:
	return dir().path_join(id + ".timp")


## Checks the file and keeps a copy. {ok, error (English), id}. An older version never replaces a newer one.
static func add(from: String) -> Dictionary:
	var parts := ExtFile.read(from)
	var r := ExtFile.verify(parts)
	if not bool(r["ok"]):
		return {"ok": false, "error": str(r["error"]), "id": ""}
	var id := str(r["manifest"]["id"])
	var have := _entry(id)
	if bool(have.get("ok", false)) and AppUpdate.compare(str(r["manifest"].get("version", "0")), str(have["manifest"].get("version", "0"))) < 0:
		return {"ok": false, "error": "A newer version of this package is already in the list.", "id": id}
	if not _keep(id, parts):
		return {"ok": false, "error": "The file could not be written.", "id": id}
	Extensions.bus().changed.emit()
	return {"ok": true, "error": "", "id": id}


## Written anew from the checked parts: nothing else that was in the file comes along.
static func _keep(id: String, parts: Dictionary) -> bool:
	Store.ensure_dir(dir())
	var tmp := dir().path_join(id + ".new")
	var z := ZIPPacker.new()
	if z.open(tmp) != OK:
		return false
	for n: String in parts:
		if z.start_file(n) != OK or z.write_file(parts[n]) != OK:
			z.close()
			DirAccess.remove_absolute(tmp)
			return false
		z.close_file()
	z.close()
	return DirAccess.rename_absolute(tmp, path(id)) == OK


static func _entry(id: String) -> Dictionary:
	if not FileAccess.file_exists(path(id)):
		return {}
	var parts := ExtFile.read(path(id))
	var r := ExtFile.verify(parts)
	if bool(r["ok"]) and str(r["manifest"]["id"]) != id:
		r = {"ok": false, "error": "The file is not an extension or damaged.", "manifest": {}}
	r["picture"] = ExtFile.picture(parts) if bool(r["ok"]) else null
	return r


## Everything to choose from, installed or not, sorted by name:
## [{id, manifest, picture (Image or null), installed, listed, update (version in the list that is newer, ""),
##   ok, error, on, running, restart}]
static func packages() -> Array[Dictionary]:
	var by := {}
	for e in Extensions.installed():
		var id := str(e["id"])
		var x := e.duplicate()
		x.merge({"installed": true, "listed": false, "update": "", "picture": ExtFile.picture(ExtFile.read_dir(Extensions.dir(id))) if bool(e["ok"]) else null})
		by[id] = x
	for f in DirAccess.get_files_at(dir()) if DirAccess.dir_exists_absolute(dir()) else PackedStringArray():
		var id := f.get_basename()
		if f.get_extension() != "timp" or not ExtFile.valid_id(id):
			continue
		var r := _entry(id)
		if by.has(id):
			by[id]["listed"] = true
			var mine := str((by[id]["manifest"] as Dictionary).get("version", "0"))
			if bool(r["ok"]) and AppUpdate.compare(str(r["manifest"].get("version", "0")), mine) > 0:
				by[id]["update"] = str(r["manifest"]["version"])
		else:
			by[id] = {"id": id, "manifest": r["manifest"], "picture": r["picture"], "installed": false, "listed": true, "update": "",
				"ok": bool(r["ok"]), "error": str(r["error"]), "on": false, "running": false, "restart": false}
	var out: Array[Dictionary] = []
	out.assign(by.values())
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return name_of(a).naturalnocasecmp_to(name_of(b)) < 0)
	return out


static func name_of(e: Dictionary) -> String:
	return ExtFile.text((e["manifest"] as Dictionary).get("name", e["id"]))


## Installs (or updates) the package from the list: Extensions.install.
static func install(id: String) -> Dictionary:
	return Extensions.install(path(id))


## Takes it off this computer; it stays in the list and can be installed again.
static func uninstall(id: String) -> void:
	if not ExtFile.valid_id(id):
		return
	if not FileAccess.file_exists(path(id)):
		var parts := ExtFile.read_dir(Extensions.dir(id))
		if bool(ExtFile.verify(parts)["ok"]):
			_keep(id, parts)
	Extensions.remove(id)


## Deletes a package that is not installed from the list.
static func forget(id: String) -> void:
	if ExtFile.valid_id(id) and FileAccess.file_exists(path(id)):
		DirAccess.remove_absolute(path(id))
	Extensions.bus().changed.emit()
