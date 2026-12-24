class_name LookPacks
extends RefCounted
## Designs as packages (.timp, area "look"): the app ships the standard design only; the others come from the
## repository's official-packages/ folder (or a file). An installed design is a folder in the settings folder (all
## workspaces): <user>/designs/<id>/ with design.json, its pictures, fonts and licence texts — the same format as the
## built-in ones (assets/designs/README.md). Checks and tests (DMC_WORKSPACE set) use <workspace>/designs instead.
## A package holds one design: look/<file> for every file of the folder; its manifest entry {area: "look", id, title}.

const KEEP := ["json", "svg", "png", "webp", "jpg", "jpeg", "ttf", "otf", "txt", "md"]


static func dir() -> String:
	var iso := OS.get_environment("DMC_WORKSPACE")
	var d := iso.path_join("designs") if not iso.is_empty() else OS.get_user_data_dir().path_join("designs")
	Store.ensure_dir(d)
	return d


static func folder_of(id: String) -> String:
	var f := dir().path_join(Store.safe_filename(id))
	return f if FileAccess.file_exists(f.path_join("design.json")) else ""


static func is_installed(id: String) -> bool:
	return not folder_of(id).is_empty()


## [{id, name, version}] of the installed designs.
static func installed() -> Array:
	var out: Array = []
	for d in DirAccess.get_directories_at(dir()):
		var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(dir().path_join(d).path_join("design.json")))
		if doc is Dictionary:
			out.append({"id": d, "name": AppLooks._name((doc as Dictionary).get("name"), d), "version": str((doc as Dictionary).get("version", "")),
				"origin": str((doc as Dictionary).get("origin", "file"))})
	return out


static func remove(id: String) -> void:
	var f := folder_of(id)
	if not f.is_empty():
		Store.remove_recursive(f)


## Install a design package file. origin: "official" (from the repository) or "file". -> {ok, id, name, error (English)}
static func install_file(path: String, origin: String = "file") -> Dictionary:
	var r := DmcPack.read(path)
	if not bool(r.get("ok", false)):
		return {"ok": false, "id": "", "name": "", "error": str(r.get("error", ""))}
	var entry: Dictionary = {}
	for e: Variant in (r["manifest"] as Dictionary).get("entries", []):
		if e is Dictionary and str((e as Dictionary).get("area", "")) == "look":
			entry = e
	var id := Store.slugify(str(entry.get("id", "")), 40)
	if entry.is_empty() or id.is_empty() or id == "standard" or not (r["files"] as Dictionary).has("look/design.json"):
		return {"ok": false, "id": "", "name": "", "error": "This is not a design package."}
	var doc: Variant = JSON.parse_string((r["files"]["look/design.json"] as PackedByteArray).get_string_from_utf8())
	if not (doc is Dictionary) or not (doc as Dictionary).has("dmc_theme") or not ((doc as Dictionary).get("colors") is Dictionary):
		return {"ok": false, "id": "", "name": "", "error": "This is not a design package."}
	var problem := AppLooks.check(doc["colors"])
	if problem.is_empty() and (doc as Dictionary).get("parts") is Dictionary:
		problem = AppLooks.check_parts(doc["parts"])
	if not problem.is_empty():
		return {"ok": false, "id": "", "name": "", "error": problem}
	# into a new folder first: a broken package never damages the design that is installed
	var tmp := dir().path_join("." + id + ".new")
	Store.remove_recursive(tmp)
	Store.ensure_dir(tmp)
	# the installed design remembers the package version (shown, compared with the offer) and where it came from
	doc["version"] = str((r["manifest"] as Dictionary).get("version", doc.get("version", "")))
	doc["origin"] = "official" if origin == "official" else "file"
	for rel: String in r["files"]:
		if rel.begins_with("look/") and rel.get_extension().to_lower() in KEEP:
			var bytes: PackedByteArray = JSON.stringify(doc, " ").to_utf8_buffer() if rel == "look/design.json" else r["files"][rel]
			if not Store.write_bytes(tmp.path_join(rel.get_file()), bytes):
				Store.remove_recursive(tmp)
				return {"ok": false, "id": "", "name": "", "error": "The file could not be written."}
	var target := dir().path_join(id)
	Store.remove_recursive(target)
	if DirAccess.rename_absolute(tmp, target) != OK:
		Store.remove_recursive(tmp)
		return {"ok": false, "id": "", "name": "", "error": "The file could not be written."}
	return {"ok": true, "id": id, "name": AppLooks._name((doc as Dictionary).get("name"), id), "error": ""}


## Write the design folder `src` as a package. meta: {id, title, version, author, license, description}. -> "" or error.
static func write_package(src: String, path: String, meta: Dictionary) -> String:
	var files := {}
	for f in DirAccess.get_files_at(src):
		if f.get_extension().to_lower() in KEEP and Store.safe_filename(f) == f and not f.begins_with("."):
			files["look/" + f] = FileAccess.get_file_as_bytes(src.path_join(f))
	if not files.has("look/design.json"):
		return "This is not a design package."
	var id := str(meta.get("id", src.get_file()))
	var manifest := {"format": DmcPack.FORMAT, "format_version": DmcPack.FORMAT_VERSION, "id": "look-" + id, "title": str(meta.get("title", id)),
		"author": str(meta.get("author", "Table Imp")), "version": str(meta.get("version", App.VERSION)), "description": str(meta.get("description", "")),
		"license": {"spdx": str(meta.get("license", "GPL-3.0-or-later")), "name": "", "url": ""}, "attribution": str(meta.get("attribution", "")),
		"created": Store.now_iso(), "cover": "look/preview.png" if files.has("look/preview.png") else "", "counts": {"look": 1},
		"entries": [{"area": "look", "id": id, "title": str(meta.get("title", id)), "file": "look/design.json"}], "media": {}, "refs": {}, "changes": ""}
	return DmcPack.write(path, manifest, files)


## [{id, name, version, download, size, sha256, image}] of the designs offered in the repository (await).
static func available() -> Array:
	var out: Array = []
	for e: Dictionary in await OfficialPacks.entries("look"):
		out.append({"id": str(e.get("id", "")), "name": AppLooks._name(e.get("names", e.get("title", "")), str(e.get("id", ""))), "version": str(e.get("version", "")),
			"download": str(e.get("download", "")), "size": int(e.get("size", 0)), "sha256": str(e.get("sha256", "")), "image": str(e.get("image", "")),
			"description": AppLooks._name(e.get("descriptions", e.get("description", "")), "")})
	return out


## Download and install a design from the repository (await). -> {ok, id, name, error}
static func download(entry: Dictionary) -> Dictionary:
	var d: Dictionary = await OfficialPacks.download(entry)
	if not bool(d["ok"]):
		return {"ok": false, "id": "", "name": "", "error": str(d["error"])}
	var r := install_file(str(d["path"]), "official")
	DirAccess.remove_absolute(str(d["path"]))
	return r
