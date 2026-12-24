class_name Packages
extends RefCounted
## Building, reading and installing .timp packages (wiki stage 6) and the list of installed packages
## (<workspace>/packages/installed.json: [{id, title, author, version, license, attribution, imported, file,
## entries: [{area, entry, local, title}]}]).

## Import order: monsters and maps first (others point at them), the world before its pages, pages before NPCs (an NPC takes
## its page) and world maps (places point at pages), the campaign before its notes and travel encounters, sheet templates
## (and the rule sets they bring) before the characters that use them.
const ORDER := ["designs", "calendars", "conditions", "comp_art", "monsters", "maps", "world", "templates", "pages", "npcs", "world_maps", "sheets", "characters", "roll_tables", "encounter_tables",
	"campaign", "notes", "travel"]

static var _bus: Bus


class Bus extends RefCounted:
	signal changed


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


static func _installed_path() -> String:
	return App.ws("packages", "installed.json")


static func installed() -> Array:
	var d: Variant = Store.read_json(_installed_path(), [])
	return d if d is Array else []

# ================================================================ build

## Write a package. info: {title, author, version, description, license: {spdx, name, url}, attribution, cover (file)};
## picks: [[area, id]]. Entries other entries need come along (an NPC's own stat block …).
## -> {ok, error (English), path, entries: n}
static func build(path: String, info: Dictionary, picks: Array) -> Dictionary:
	var ex := PkgAreas.Export.new()
	ex.overrides = info.get("overrides", {}) if info.get("overrides") is Dictionary else {}
	ex.renders = info.get("renders", {}) if info.get("renders") is Dictionary else {}
	var files := {}
	var entries: Array = []
	var done := {}
	var queue: Array = picks.duplicate()
	var counts := {}
	while not queue.is_empty():
		var p: Array = queue.pop_front()
		var key := "%s|%s" % [p[0], p[1]]
		if done.has(key):
			continue
		done[key] = true
		var e := PkgAreas.export_entry(str(p[0]), str(p[1]), ex)
		if e.is_empty():
			continue
		var rel := "%s/%s.json" % [e["area"], Store.safe_filename(str(e["id"]))]
		files[rel] = JSON.stringify(e, "\t")
		for g: String in GroundKinds.own_in(e["data"]):
			ex.ground(g)
		entries.append({"area": e["area"], "id": e["id"], "title": e["title"], "file": rel})
		counts[e["area"]] = int(counts.get(e["area"], 0)) + 1
		if str(e["area"]) in ["monsters", "maps"]:
			ex.place("%s/%s" % [e["area"], e["id"]], str(p[1]))
		queue.append_array(ex.wanted)
		ex.wanted.clear()
	if entries.is_empty():
		return {"ok": false, "error": "Choose at least one entry.", "path": path, "entries": 0}
	var cover := ""
	var cover_file := str(info.get("cover", ""))
	if not cover_file.is_empty() and FileAccess.file_exists(cover_file):
		cover = "media/cover." + cover_file.get_extension().to_lower()
		files[cover] = FileAccess.get_file_as_bytes(cover_file)
	for src: String in ex.media:
		files[ex.media[src]] = FileAccess.get_file_as_bytes(src)
	for rel: String in ex.extra_files:
		files[rel] = ex.extra_files[rel]
	var lic: Dictionary = info.get("license", {}) if info.get("license") is Dictionary else {}
	var manifest := {
		"format": DmcPack.FORMAT, "format_version": DmcPack.FORMAT_VERSION, "id": str(info.get("id", "")) if not str(info.get("id", "")).is_empty() else Store.new_id() + Store.new_id(),
		"title": str(info.get("title", "")).strip_edges(), "author": str(info.get("author", "")).strip_edges(), "version": str(info.get("version", "1.0")).strip_edges(),
		"description": str(info.get("description", "")), "license": {"spdx": str(lic.get("spdx", "")), "name": str(lic.get("name", "")), "url": str(lic.get("url", ""))},
		"attribution": str(info.get("attribution", "")), "created": Store.now_iso(), "cover": cover, "counts": counts, "entries": entries, "media": ex.media_info, "refs": ex.refs,
		"changes": str(info.get("changes", "")),
	}
	if bool(info.get("folders", true)) and not ex.folders.is_empty():
		manifest["folders"] = ex.folders     # library folders of the items (optional, older versions skip it)
	if not ex.grounds.is_empty():
		manifest["grounds"] = ex.grounds.values()     # own grounds the entries and pictures name (optional, too)
	if not path.get_extension().to_lower() == DmcPack.EXT:
		path += "." + DmcPack.EXT
	var err := DmcPack.write(path, manifest, files)
	if err.is_empty() and not bool(info.get("no_record", false)):
		_remember_built(manifest, info, picks, path)
	return {"ok": err.is_empty(), "error": err, "path": path, "entries": entries.size(), "id": manifest["id"]}


static func _built_path() -> String:
	return App.ws("packages", "built.json")


## Packages the GM built here (to build a new version of): [{id, title, version, author, license, attribution, description,
## cover, picks, changes, built, path}].
static func built() -> Array:
	var d: Variant = Store.read_json(_built_path(), [])
	return d if d is Array else []


static func _remember_built(m: Dictionary, info: Dictionary, picks: Array, path: String) -> void:
	var list := built().filter(func(b: Dictionary) -> bool: return str(b.get("id", "")) != str(m["id"]))
	list.append({"id": m["id"], "title": m["title"], "version": m["version"], "author": m["author"], "license": m["license"], "attribution": m["attribution"],
		"description": m["description"], "cover": str(info.get("cover", "")), "folders": bool(info.get("folders", true)), "picks": picks, "changes": m["changes"], "built": Store.now_iso(), "path": path})
	Store.ensure_dir(App.ws("packages"))
	Store.write_json(_built_path(), list)
	bus().changed.emit()


## The next version: "1.0" → "1.1", "1.9" → "1.10", "2" → "2.1", "1.2.3" → "1.2.4".
static func next_version(v: String) -> String:
	var parts := v.strip_edges().split(".")
	if parts.is_empty() or not parts[parts.size() - 1].is_valid_int():
		return (v.strip_edges() if not v.strip_edges().is_empty() else "1") + ".1"
	if parts.size() == 1:
		return parts[0] + ".1"
	parts[parts.size() - 1] = str(int(parts[parts.size() - 1]) + 1)
	return ".".join(parts)

## What building would take along without writing anything: {foreign: {asset id: {name, source, kind}}, foreign_maps: {map id:
## name}, entries: n} – the build dialog asks about foreign pictures and renders the maps that need it.
static func scan(picks: Array, overrides: Dictionary = {}) -> Dictionary:
	var ex := PkgAreas.Export.new()
	ex.overrides = overrides
	var done := {}
	var queue: Array = picks.duplicate()
	var n := 0
	while not queue.is_empty():
		var p: Array = queue.pop_front()
		var key := "%s|%s" % [p[0], p[1]]
		if done.has(key):
			continue
		done[key] = true
		if not PkgAreas.export_entry(str(p[0]), str(p[1]), ex).is_empty():
			n += 1
		queue.append_array(ex.wanted)
		ex.wanted.clear()
	return {"foreign": ex.foreign, "foreign_maps": ex.foreign_maps, "entries": n}

# ================================================================ read

## What a package holds, for the import preview: {ok, error, manifest, files (DmcPack.Files), entries: [{area, id, title, file, existing,
## data, error, note}]} – `existing` = local id of the same entry from an earlier import ("" = new); `error` (translated, ""
## = none): the entry cannot be made (a broken sheet template); `note` (translated): an id taken by something else.
static func inspect(path: String) -> Dictionary:
	return _match_entries(_read_entries(path))


## inspect() for the dialogs: the package is read on a worker (await).
static func inspect_async(path: String) -> Dictionary:
	return _match_entries(await Store.run_async(_read_entries.bind(path), "Package"))


## Worker-safe part of inspect(): the package and the data of its entries.
static func _read_entries(path: String) -> Dictionary:
	var r := DmcPack.open_pack(path)
	if not bool(r["ok"]):
		return r
	var files: DmcPack.Files = r["files"]
	var out: Array = []
	for e: Variant in (r["manifest"] as Dictionary).get("entries", []):
		if not (e is Dictionary):
			continue
		var area := str((e as Dictionary).get("area", ""))
		if not ORDER.has(area):
			continue
		var full := files.json(str(e.get("file", "")))
		if full.is_empty() or str(full.get("area", "")) != area:
			continue
		out.append({"area": area, "id": str(full.get("id", "")), "title": str(full.get("title", e.get("title", ""))), "file": str(e.get("file", "")), "data": full})
	r["entries"] = out
	r["path"] = path
	return r


## Main-thread part of inspect(): what of it is here already.
static func _match_entries(r: Dictionary) -> Dictionary:
	if not bool(r.get("ok", false)):
		return r
	var pkg_id := str((r["manifest"] as Dictionary).get("id", ""))
	var known := {}                          # area -> {entry id: local id}: every area is looked through once
	for e: Dictionary in r["entries"]:
		var area := str(e["area"])
		if area == PkgConditions.AREA:
			e["title"] = PkgConditions.title_of(e["data"])   # review fix B: a rule condition in this app's language
		if PkgAreas.INDEXED_AREAS.has(area):
			if not known.has(area):
				known[area] = PkgAreas.existing_index(area, pkg_id)
			e["existing"] = str((known[area] as Dictionary).get(str(e["id"]), ""))
		else:
			e["existing"] = PkgAreas.existing(area, pkg_id, str(e["id"]))
		e["error"] = PkgAreas.entry_error(e["data"])
		e["note"] = PkgAreas.clash_note(e["data"], pkg_id)
	return r

# ================================================================ install

## Install the chosen entries of an inspected package. opts: {skip: {entry id: true} (not ticked), copy: {entry id: true}
## (already there, but make a copy), world_id, campaign_id}. An entry that is already there and not "copy" is skipped (its
## local id still serves the entries that point at it). Sheet templates keep their ids: one that is there is always skipped
## (a copy is refused), a broken one fails. -> {ok, made: n, skipped: n, failed: n, entries: [...], notes: [translated]}
static func install(pre: Dictionary, opts: Dictionary = {}) -> Dictionary:
	return install_job(pre, opts).run()


## install() in steps, one entry each (PkgJob: PkgProgress runs it over several frames with a progress window).
static func install_job(pre: Dictionary, opts: Dictionary = {}) -> PkgJob:
	var im := new_import(pre, opts)
	var job := PkgJob.new()
	job.files = im.files
	var res := {"ok": true, "made": 0, "skipped": 0, "failed": 0, "entries": [], "notes": []}
	job.result = res
	for area: String in ORDER:
		for e: Dictionary in pre.get("entries", []):
			if str(e["area"]) == area:
				job.steps.append(_install_entry.bind(pre, opts, e, im, res))
	var log: Array = res["entries"]
	job.closing.append(PkgWorld.finish.bind(im))
	for i in job.steps.size():
		job.closing.append(_hash_row.bind(log, i))
	job.closing.append(func() -> void:
		res["ok"] = int(res["failed"]) == 0
		if int(res["made"]) > 0 or int(res["skipped"]) > 0:
			record(pre, log, []))
	return job


static func _install_entry(pre: Dictionary, opts: Dictionary, e: Dictionary, im: PkgAreas.Import, res: Dictionary) -> void:
	var skip: Dictionary = opts.get("skip", {})
	var copy: Dictionary = opts.get("copy", {})
	var done_log: Array = res["entries"]
	var notes: Array = res["notes"]
	var area := str(e["area"])
	var eid := str(e["id"])
	var have := str(e.get("existing", ""))
	if area == PkgConditions.AREA:
		have = PkgConditions.existing_in(eid, im.cond_target)   # review fix B: "already there" in the chosen target
	elif area == PkgCompArt.AREA:
		have = PkgCompArt.existing_in(e.get("data", {}), im.cond_target)
	if PkgAreas.KEEP_ID_AREAS.has(area) and not skip.has(eid):
		if not str(e.get("error", "")).is_empty():
			res["failed"] += 1
			notes.append(str(e["error"]))
			return
		if not have.is_empty():
			res["skipped"] += 1
			if copy.has(eid):
				notes.append(I18n.t("Sheet templates cannot be copied (characters point at them by id). Remove the installed one first."))
			var note := PkgAreas.clash_note(e["data"], str((pre.get("manifest", {}) as Dictionary).get("id", "")))
			if not note.is_empty():
				notes.append(note)
			else:
				done_log.append(log_row(e, have))   # this package's own template: it stays this package's
			return
	if skip.has(eid):
		if not have.is_empty():
			_reuse(im, area, eid, have)
		return
	if not have.is_empty() and not copy.has(eid):
		res["skipped"] += 1
		_reuse(im, area, eid, have)
		done_log.append(log_row(e, have))
		return
	var id := PkgAreas.import_entry(e["data"], im)
	if id.is_empty():
		res["failed"] += 1
		return
	res["made"] += 1
	done_log.append(log_row(e, id))


## The hash of what row i of the log is here now. Taken at the end: an NPC still writes into its page after the page was made.
static func _hash_row(rows: Array, i: int) -> void:
	if i < rows.size() and not (rows[i] as Dictionary).has("hash_local"):
		rows[i]["hash_local"] = PkgAreas.fingerprint(str(rows[i]["area"]), str(rows[i]["local"]))


## The importer of a read package, with its target.
static func new_import(pre: Dictionary, opts: Dictionary) -> PkgAreas.Import:
	var m: Dictionary = pre.get("manifest", {})
	var im := PkgAreas.Import.new()
	im.files = pre.get("files")
	im.manifest = m
	im.world_id = str(opts.get("world_id", ""))
	im.campaign_id = str(opts.get("campaign_id", ""))
	im.use_folders = bool(opts.get("folders", true))
	im.cond_target = str(opts.get("conditions_target", ""))   # token art (B2): "" = global, else a world id
	im.tmp_dir = App.cache_dir("package_import").path_join(Store.safe_filename(str(m.get("id", "pkg"))).left(40))
	if im.world_id.is_empty() and not (pre.get("entries", []) as Array).any(func(e: Dictionary) -> bool: return str(e["area"]) in ["world", "templates", "pages", "campaign"]) \
			and not (pre.get("entries", []) as Array).all(func(e: Dictionary) -> bool: return str(e["area"]) in [PkgConditions.AREA, PkgCompArt.AREA]):   # B2: no world for a condition / picture set
		im.world_id = str(Wiki.general_world().get("id", ""))
	return im


## One row of the installed list: what the entry was in the package (hash_pkg) and what it was here right after the import
## (hash_local) – an update compares both with now (wiki stage 8).
static func log_row(e: Dictionary, local: String) -> Dictionary:
	return {"area": str(e["area"]), "entry": str(e["id"]), "local": local, "title": str(e["title"]), "hash_pkg": entry_hash(e["data"])}


## Hash of what an entry holds. full: the entry as in the package file ({area, id, title, data}).
static func entry_hash(full: Dictionary) -> String:
	return JSON.stringify(full.get("data", {}), "", true).md5_text()


## Remember the package as installed (its rows replace the rows of the same entries); drop: entry ids to forget.
static func record(pre: Dictionary, rows: Array, drop: Array) -> void:
	var m: Dictionary = pre.get("manifest", {})
	var list := installed().filter(func(p: Dictionary) -> bool: return str(p.get("id", "")) != str(m.get("id", "")))
	var before: Array = installed().filter(func(p: Dictionary) -> bool: return str(p.get("id", "")) == str(m.get("id", "")))
	var fresh := {}                              # "area|entry" -> row; a row that comes again takes the later place
	for i in rows.size():
		_hash_row(rows, i)
		var key := "%s|%s" % [rows[i]["area"], rows[i]["entry"]]
		fresh.erase(key)
		fresh[key] = rows[i]
	var entries: Array = (before[0].get("entries", []) as Array).filter(func(x: Dictionary) -> bool: return not fresh.has("%s|%s" % [x["area"], x["entry"]])) if not before.is_empty() else []
	entries.append_array(fresh.values())
	entries = entries.filter(func(x: Dictionary) -> bool: return not drop.has(str(x["entry"])))
	var lic: Dictionary = m.get("license", {}) if m.get("license") is Dictionary else {}
	var rec := {"id": str(m.get("id", "")), "title": str(m.get("title", "")), "author": str(m.get("author", "")), "version": str(m.get("version", "")),
		"license": str(lic.get("spdx", lic.get("name", ""))), "attribution": str(m.get("attribution", "")), "imported": Store.now_iso(),
		"file": str(pre.get("path", "")).get_file(), "entries": entries}
	if not before.is_empty():
		for k: String in ["source"]:
			if (before[0] as Dictionary).has(k):
				rec[k] = before[0][k]
	list.append(rec)
	Store.ensure_dir(App.ws("packages"))
	Store.write_json(_installed_path(), list)
	bus().changed.emit()


static func installed_of(pkg_id: String) -> Dictionary:
	for p: Dictionary in installed():
		if str(p.get("id", "")) == pkg_id:
			return p
	return {}


## An entry that is already there serves the others in its place (the NPC's monster, the scene's map, the world …).
static func _reuse(im: PkgAreas.Import, area: String, eid: String, have: String) -> void:
	match area:
		"monsters":
			im.remap["lib:" + eid] = "lib:" + have
		"maps":
			im.remap["doc:" + eid] = have
		"pages":
			im.remap["page:" + eid] = have
		"templates":
			im.remap["tpl:" + str(PkgTemplates.split(eid)[1])] = str(PkgTemplates.split(have)[1])
		"notes":
			im.remap["note:" + eid] = have
		"npcs":
			im.remap["npc:" + eid] = have
		"characters":
			im.remap["character:" + eid] = have
		"world":
			if im.world_id.is_empty() or im.world_id == "new":
				im.world_id = have
		"campaign":
			im.campaign_id = have


## Forget an installed package (what it made stays).
static func forget(pkg_id: String) -> void:
	Store.write_json(_installed_path(), installed().filter(func(p: Dictionary) -> bool: return str(p.get("id", "")) != pkg_id))
	bus().changed.emit()


## Licences offered when building: [spdx, English label, url].
const LICENSES := [
	["CC-BY-4.0", "CC BY 4.0 (credit the author)", "https://creativecommons.org/licenses/by/4.0/"],
	["CC-BY-SA-4.0", "CC BY-SA 4.0 (credit, share alike)", "https://creativecommons.org/licenses/by-sa/4.0/"],
	["CC-BY-NC-4.0", "CC BY-NC 4.0 (credit, not commercial)", "https://creativecommons.org/licenses/by-nc/4.0/"],
	["CC0-1.0", "CC0 (free for everything)", "https://creativecommons.org/publicdomain/zero/1.0/"],
	["", "All rights reserved (only for yourself / your group)", ""],
]
