class_name RuleSets
extends RefCounted
## Registry and installer of the rules packages (design 2.2, 3.1, Q1). Nothing is built in: the official packages
## (index type "rules_data" in official-packages/index.json), rules packages picked as a file and rule sets bundled in
## .timp packages are installed into the WORKSPACE, <workspace>/rules/<id>.json, so synced workspaces share them.
##
## Installed file: the package data ("table-imp-rules") plus one key "installed": {origin, at} that this registry adds
## (origin "official" | "file" | "package:<pkg id>"). RulesSchema ignores it.
##
## The reserved ids OFFICIAL may only come from an official package (the index or a picked file); a rule set bundled in
## a .timp package (origin "package:*") with such an id is refused. Removing a rules package never touches characters:
## they keep their rules id and their helper becomes "unavailable" (3.6).
##
## Loaded rule sets are cached per workspace; a workspace switch is noticed by comparing the folder. Every change
## (install, remove, refresh) emits RuleSets.bus().changed.

const OFFICIAL := ["dnd5e-2024", "dnd5e-2014"]
const INDEX_TYPE := "rules_data"
const INSTALLED_KEY := "installed"
## Titles of the official rule sets while they are not installed (product names, no translation).
const OFFICIAL_TITLES := {"dnd5e-2024": "5E 2024 (SRD 5.2.1)", "dnd5e-2014": "5E 2014 (SRD 5.1)"}
## Campaign system -> rules id of the official rule sets.
const SYSTEM_RULES := {"dnd5e-2024": "dnd5e-2024", "dnd5e": "dnd5e-2024", "dnd5e-2014": "dnd5e-2014"}
const DEFAULT_SETTING := "sheet_default_rules"


class Bus extends RefCounted:
	signal changed


static var _bus: Bus
static var _sets: Dictionary = {}        # id -> RuleSet (loaded)
static var _meta: Dictionary = {}        # id -> {id, title, edition, version, origin, system, license, license_url, attribution, path}
static var _bad: Dictionary = {}         # id -> true: a file that does not load (not retried until refresh)
static var _scanned := false
static var _dir := ""


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


## The folder of the installed rules packages.
static func dir() -> String:
	return App.ws("rules")


## An installed rule set (loaded once and cached); null when it is not installed or does not load.
static func get_set(id: String) -> RuleSet:
	if id.is_empty():
		return null
	_ensure()
	if _sets.has(id):
		return _sets[id]
	if _bad.has(id) or not _meta.has(id):
		return null
	var d := _read(str((_meta[id] as Dictionary)["path"]))
	var origin := _origin_of(d)
	d.erase(INSTALLED_KEY)
	var rs := RuleSet.from_data(d, origin)
	if rs == null:
		_bad[id] = true
		return null
	_sets[id] = rs
	return rs


static func is_installed(id: String) -> bool:
	_ensure()
	return _meta.has(id) and not _bad.has(id)


## The installed rules packages: [{id, title, edition, version, origin, system, license, license_url, attribution}], by title.
static func list() -> Array[Dictionary]:
	_ensure()
	var out: Array[Dictionary] = []
	for id: Variant in _meta:
		if _bad.has(id):
			continue
		var m: Dictionary = (_meta[id] as Dictionary).duplicate()
		m.erase("path")
		out.append(m)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out


## The title of a rules id, also when it is not installed (official ids: their names; others: the id).
static func known_title(id: String) -> String:
	_ensure()
	if _meta.has(id):
		return str((_meta[id] as Dictionary)["title"])
	if OFFICIAL_TITLES.has(id):
		return str(OFFICIAL_TITLES[id])
	return id


## Campaign system -> rules id ("" when no rule set belongs to it). Official systems map to the official ids, other
## systems to an installed rule set with that system.
static func for_system(system: String) -> String:
	if SYSTEM_RULES.has(system):
		return str(SYSTEM_RULES[system])
	if system.is_empty():
		return ""
	_ensure()
	var ids: Array = _meta.keys()
	ids.sort()
	for id: Variant in ids:
		if str((_meta[id] as Dictionary).get("system", "")) == system and not _bad.has(id):
			return str(id)
	return ""


## Rules id for a new character: the system of its first campaign that has rules; a character whose campaigns all play
## a system without rules (pf2e, other) gets "" (free sheet); else the setting sheet_default_rules ("dnd5e-2024").
static func default_for(doc: Dictionary) -> String:
	var cid := str(doc.get("id", ""))
	var without := false
	if not cid.is_empty():
		for c: Dictionary in PeopleUtil.campaigns_of_character(cid):
			var sys := str(c.get("system", ""))
			var r := for_system(sys)
			if not r.is_empty():
				return r
			if not sys.is_empty():
				without = true
	if without:
		return ""
	return str(App.get_setting(DEFAULT_SETTING, "dnd5e-2024"))


## Install rules package data. origin: "official" | "file" | "package:<pkg id>".
## -> {ok, id, version, error (translated text)}
static func install_data(d: Variant, origin: String = "file") -> Dictionary:
	var errs := RulesSchema.check(d)
	if not errs.is_empty():
		if errs[0] == "This rules package needs a newer Table Imp.":
			return _fail(I18n.t("This rules package needs a newer Table Imp."))
		return _fail(I18n.t("The rules package is invalid: %s") % I18n.t(str(errs[0])))     # the detail translated when it is a fixed text
	var data: Dictionary = (d as Dictionary).duplicate(true)
	var id := str(data["id"])
	if origin.begins_with("package:") and id in OFFICIAL:
		return _fail(I18n.t("The rules id %s is reserved for the official rules packages.") % id)
	data[INSTALLED_KEY] = {"origin": origin, "at": int(Time.get_unix_time_from_system())}
	var path := dir().path_join(id + ".json")
	if not Store.write_bytes(path, JSON.stringify(data, "", false).to_utf8_buffer()):
		return _fail(I18n.t("The file could not be written."))
	_drop(id)
	_ensure()
	_scan_one(path)
	bus().changed.emit()
	return {"ok": true, "id": id, "version": str(data.get("version", "")), "error": ""}


## Install a rules package file (.json). -> install_data result
static func install_file(path: String, origin: String = "file") -> Dictionary:
	if not FileAccess.file_exists(path):
		return _fail(I18n.t("The file could not be read."))
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _fail(I18n.t("The file could not be read."))
	var size := int(f.get_length())
	f.close()
	if size > RulesSchema.MAX_BYTES:
		return _fail(I18n.t("The rules package is larger than 2 MB."))
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK:
		return _fail(I18n.t("The file is not valid JSON."))
	return install_data(j.data, origin)


## Download an official rules package of the index (sha256 checked by OfficialPacks.download) and install it (await).
## -> install_data result
static func install_official(entry: Dictionary) -> Dictionary:
	var dl: Dictionary = await OfficialPacks.download(entry)
	if not bool(dl.get("ok", false)):
		return _fail(I18n.t(str(dl.get("error", "The package could not be downloaded."))))
	var path := str(dl["path"])
	var want := str(entry.get("id", ""))
	var j := JSON.new()
	var r: Dictionary = {}
	if j.parse(FileAccess.get_file_as_string(path)) != OK:
		r = _fail(I18n.t("The file is not valid JSON."))
	elif not want.is_empty() and j.data is Dictionary and str((j.data as Dictionary).get("id", "")) != want:
		r = _fail(I18n.t("The downloaded package is not the rules package %s.") % want)
	else:
		r = install_data(j.data, "official")
	DirAccess.remove_absolute(path)
	return r


## The official rules packages of the index (await), each a copy of its entry with
## installed (installed version, "?" without one, "" = not installed), update (newer than the installed official one)
## and own (a rule set with that id is installed that did not come from the official package).
## [] = the index could not be read or it has no rules packages.
static func offers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Variant in await OfficialPacks.entries(INDEX_TYPE):
		if not (e is Dictionary) or str((e as Dictionary).get("id", "")).is_empty():
			continue
		var o: Dictionary = (e as Dictionary).duplicate(true)
		mark_offer(o)
		out.append(o)
	return out


## Fill installed / update / own of an offer (like Compendium.mark_package_offer).
static func mark_offer(o: Dictionary) -> void:
	_ensure()
	var id := str(o.get("id", ""))
	var have: Dictionary = _meta.get(id, {}) if not _bad.has(id) else {}
	var ver := str(have.get("version", ""))
	var official := not have.is_empty() and str(have.get("origin", "")) == "official"
	o["installed"] = ("?" if ver.is_empty() else ver) if not have.is_empty() else ""
	o["own"] = not have.is_empty() and not official
	o["update"] = official and OfficialPacks.is_newer(str(o.get("version", "")), ver)


## Remove an installed rules package. Characters keep their rules id (helper "unavailable").
static func remove(id: String) -> bool:
	_ensure()
	if not _meta.has(id):
		return false
	var path := str((_meta[id] as Dictionary)["path"])
	Store.forget_pending(path)
	var ok := DirAccess.remove_absolute(path) == OK or not FileAccess.file_exists(path)
	_drop(id)
	_meta.erase(id)
	bus().changed.emit()
	return ok


## Markdown for Settings → About: name, licence and attribution of every installed rules package. "" without any.
## Labels are translated; titles and attributions are package data.
static func about_text() -> String:
	var parts := PackedStringArray()
	for m: Dictionary in list():
		var head := I18n.t("**Rules package “%s”**") % str(m["title"]).replace("*", "")
		if not str(m.get("license", "")).is_empty():
			head += " – " + I18n.t("License: %s") % str(m["license"])
		parts.append(head)
		var attr := str(m.get("attribution", "")).strip_edges()
		if not attr.is_empty():
			parts.append("> " + attr.replace("\n", " "))
	return "\n\n".join(parts)


## The attribution line of an installed rules package ("" when not installed).
static func attribution(id: String) -> String:
	_ensure()
	return str((_meta.get(id, {}) as Dictionary).get("attribution", ""))


## Read the folder again (open sessions re-derive on the signal). Named refresh, not reload: RuleSets.reload() would call the
## native Script.reload() of the class itself, which resets every static (cache, bus and its connections).
static func refresh() -> void:
	_scanned = false
	_sets.clear()
	_meta.clear()
	_bad.clear()
	_ensure()
	bus().changed.emit()

# ---------------------------------------------------------------- internals

static func _ensure() -> void:
	var d := dir()
	if _scanned and d == _dir:
		return
	_sets.clear()
	_meta.clear()
	_bad.clear()
	_dir = d
	_scanned = true
	if not DirAccess.dir_exists_absolute(d):
		return
	var files := DirAccess.get_files_at(d)
	for fn: String in files:
		if fn.get_extension().to_lower() == "json":
			_scan_one(d.path_join(fn))


## Read the header of one installed file into _meta (the full rule set is built on first use).
static func _scan_one(path: String) -> void:
	var d := _read(path)
	if d.is_empty():
		return
	var id := str(d.get("id", ""))
	if id.is_empty() or id != path.get_file().get_basename():
		push_warning("RuleSets: %s does not hold the rules package of its file name" % path)
		return
	if str(d.get("format", "")) != RulesSchema.FORMAT:
		return
	_bad.erase(id)
	_meta[id] = {"id": id, "title": RuleSet.localized(d.get("title", id), id), "edition": str(d.get("edition", "")),
		"version": str(d.get("version", "")), "origin": _origin_of(d), "system": str(d.get("system", "dnd5e-" + str(d.get("edition", "2024")))),
		"license": str(d.get("license", "")), "license_url": str(d.get("license_url", "")), "attribution": str(d.get("attribution", "")),
		"path": path}


static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK or not (j.data is Dictionary):
		push_warning("RuleSets: %s is not valid JSON" % path)
		return {}
	return j.data


static func _origin_of(d: Dictionary) -> String:
	var inst: Variant = d.get(INSTALLED_KEY, {})
	if inst is Dictionary and not str((inst as Dictionary).get("origin", "")).is_empty():
		return str(inst["origin"])
	return "official" if bool(d.get("official", false)) else "file"


static func _drop(id: String) -> void:
	_sets.erase(id)
	_bad.erase(id)


## A failure result (msg: translated text).
static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "id": "", "version": "", "error": msg}
