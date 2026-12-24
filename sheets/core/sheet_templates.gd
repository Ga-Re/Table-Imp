class_name SheetTemplates
extends RefCounted
## Registry of sheet templates: the built-ins (read-only, res://assets/data/sheets/<id>.json) and the templates installed
## in the workspace (<workspace>/sheets/*.json). The registry only READS the workspace folder; installing, updating and
## removing files is SheetPacks' job (sheets/packs).
##
## Workspace file (<workspace>/sheets/<id>.json), either
##   a bare template ({format: "table-imp-sheet", …}; origin "file"), or
##   a wrapper {template: {…}, origin: "package" | "file", package_id: "<installed package id>", preview: "<file name in the
##   same folder>" | ""}.
## A workspace template whose id is a built-in id is ignored with a warning (built-ins cannot be replaced); so is an invalid
## file and the second file of an id that is already taken.
##
## The registry notices a workspace switch by itself (it compares the folder). refresh() reads again (after SheetPacks
## changed the folder) and emits SheetTemplates.bus().changed.

const BUILTIN := ["dnd5e-2024", "dnd5e-2014", "free"]
const BUILTIN_DIR := "data/sheets"         # in assets/
## rules id -> built-in template of those rules (anything else -> "free")
const BUILTIN_FOR_RULES := {"dnd5e-2024": "dnd5e-2024", "dnd5e-2014": "dnd5e-2014", "": "free"}
const SETTING_PREFIX := "sheet_template_"


class Bus extends RefCounted:
	signal changed


static var _bus: Bus
static var _builtin: Dictionary = {}       # id -> SheetTemplate
static var _builtin_raw: Dictionary = {}   # id -> parsed JSON (unchanged)
static var _installed: Dictionary = {}     # id -> {t: SheetTemplate, origin, package_id, path, preview}
static var _warnings := PackedStringArray()
static var _loaded := false
static var _loaded_dir := ""


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


## Folder of the installed templates (read here, written by SheetPacks).
static func install_dir() -> String:
	return App.ws("sheets")


static func is_builtin(id: String) -> bool:
	return BUILTIN.has(id)


## Built-in or installed template; null if unknown.
static func get_template(id: String) -> SheetTemplate:
	_ensure()
	if _builtin.has(id):
		return _builtin[id]
	if _installed.has(id):
		return (_installed[id] as Dictionary)["t"]
	return null


## [{id, title, version, rules, origin: "builtin" | "package" | "file", package_id, path, preview (absolute path or "")}]
## – built-ins first, then the installed ones by title. rules_id "*" = all, else only templates of those rules.
static func list(rules_id := "*") -> Array[Dictionary]:
	_ensure()
	var out: Array[Dictionary] = []
	for id: String in BUILTIN:
		if _builtin.has(id):
			var t: SheetTemplate = _builtin[id]
			if rules_id == "*" or t.rules == rules_id:
				out.append({"id": id, "title": t.title(), "version": t.version, "rules": t.rules, "origin": "builtin",
					"package_id": "", "path": "", "preview": ""})
	var inst: Array[Dictionary] = []
	for id: String in _installed:
		var rec: Dictionary = _installed[id]
		var t: SheetTemplate = rec["t"]
		if rules_id == "*" or t.rules == rules_id:
			inst.append({"id": id, "title": t.title(), "version": t.version, "rules": t.rules, "origin": rec["origin"],
				"package_id": rec["package_id"], "path": rec["path"], "preview": rec["preview"]})
	inst.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var c := str(a["title"]).naturalnocasecmp_to(str(b["title"]))
		return c < 0 if c != 0 else str(a["id"]) < str(b["id"]))
	out.append_array(inst)
	return out


## The built-in template of a rule set ("free" for "" and for every rule set without its own built-in).
static func builtin_for(rules_id: String) -> String:
	var id := str(BUILTIN_FOR_RULES.get(rules_id, "free"))
	return id if get_template(id) != null else "free"        # its file is damaged


## Template for NEW characters of a rule set: setting "sheet_template_<rules>" ("sheet_template_free" for rules "") when
## that template exists and belongs to those rules, else the built-in of the rules, else the first installed template of
## the rules, else "free".
static func for_rules(rules_id: String) -> String:
	var key := SETTING_PREFIX + (rules_id if not rules_id.is_empty() else "free")
	var chosen := str(App.get_setting(key, ""))
	if not chosen.is_empty():
		var t := get_template(chosen)
		if t != null and t.rules == rules_id:
			return chosen
	if BUILTIN_FOR_RULES.has(rules_id):
		return builtin_for(rules_id)
	var own := list(rules_id)
	return str(own[0]["id"]) if not own.is_empty() else "free"


## Template to show for a character: its own (sheet.template) when known, else the built-in of the same rules, else "free".
## The character's sheet.template is NOT rewritten (the template comes back once its package is installed).
static func fallback_for(doc: Dictionary) -> String:
	var sheet: Dictionary = doc.get("sheet", {}) if doc.get("sheet") is Dictionary else {}
	var tid := str(sheet.get("template", ""))
	if not tid.is_empty() and get_template(tid) != null:
		return tid
	return builtin_for(str(sheet.get("rules", "")))


## A copy of a built-in template's JSON ({} if unknown) – also the source for view kinds a template lacks.
static func builtin_data(id: String) -> Dictionary:
	if not BUILTIN.has(id):
		return {}
	if not _builtin_raw.has(id):
		_builtin_raw[id] = AppAssets.data(AppAssets.at(BUILTIN_DIR).path_join(id + ".json"))
	return (_builtin_raw[id] as Dictionary).duplicate(true)


## English warnings of the last load (ignored or invalid workspace files).
static func warnings() -> PackedStringArray:
	_ensure()
	return _warnings


## Read everything again and emit bus().changed. (Not named reload(): SheetTemplates.reload() would call the native
## Script.reload() of the class instead.)
static func refresh() -> void:
	_loaded = false
	_ensure()
	bus().changed.emit()

# ================================================================ loading

static func _ensure() -> void:
	var dir := install_dir()
	if _loaded and dir == _loaded_dir:
		return
	_loaded = true
	_loaded_dir = dir
	_warnings = PackedStringArray()
	if _builtin.is_empty():
		for id: String in BUILTIN:
			var t := SheetTemplate.load_data(builtin_data(id))
			if t == null:
				push_error("SheetTemplates: built-in template %s is invalid: %s" % [id, "; ".join(SheetTemplate.check(builtin_data(id)))])
				continue
			_builtin[id] = t
	_installed = {}
	if dir.is_empty():
		return
	var files := Store.list_files(dir, "json")
	files.sort()
	for fn: String in files:
		_load_file(dir, fn)


static func _load_file(dir: String, fn: String) -> void:
	var path := dir.path_join(fn)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	if f.get_length() > SheetTemplate.MAX_BYTES + 4096:
		_warn("Sheet template %s ignored: the file is too large." % fn)
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		_warn("Sheet template %s ignored: not a JSON object." % fn)
		return
	var raw: Dictionary = parsed
	var tdata: Variant = raw
	var origin := "file"
	var package_id := ""
	var preview := ""
	if str(raw.get("format", "")) != SheetTemplate.FORMAT and raw.get("template") is Dictionary:
		tdata = raw["template"]
		origin = "package" if str(raw.get("origin", "")) == "package" else "file"
		package_id = str(raw.get("package_id", "")) if raw.get("package_id") is String else ""
		var pv := str(raw.get("preview", "")) if raw.get("preview") is String else ""
		if not pv.is_empty() and Store.safe_filename(pv) == pv and FileAccess.file_exists(dir.path_join(pv)):
			preview = dir.path_join(pv)
	var errs := SheetTemplate.check(tdata)
	if not errs.is_empty():
		_warn("Sheet template %s ignored: %s" % [fn, errs[0]])
		return
	var t := SheetTemplate.load_data(tdata)
	if t == null:
		return
	if BUILTIN.has(t.id):
		_warn("Sheet template %s ignored: “%s” is a built-in template id; built-in templates cannot be replaced." % [fn, t.id])
		return
	if _installed.has(t.id):
		_warn("Sheet template %s ignored: the id “%s” is already installed." % [fn, t.id])
		return
	_installed[t.id] = {"t": t, "origin": origin, "package_id": package_id, "path": path, "preview": preview}


static func _warn(msg: String) -> void:
	_warnings.append(msg)
	push_warning("SheetTemplates: " + msg)
