class_name CalendarFiles
extends RefCounted
## Calendar files of the user: <workspace>/calendars/<id>.json. They appear next to the built-in templates (wizard,
## calendar setup), can be shared, and keep setting material (month names of published worlds) out of the app.
##
##   {"dmc_calendar": 1, "name": "…", "calendar": {months, weekdays, leap, era, moons, week_restarts, date_format …},
##    "start": {"year": 1492, "month": 1, "day": 1, "hour": 8, "minute": 0}}
##
## `calendar` is a CalendarDef definition. Names may be a text or {"en": "…", "de": "…"}; start is optional.
## Key of a file in pickers and in the definition's `template`: "file:<id>".

const PREFIX := "file:"
const MAX_BYTES := 1024 * 1024


static func dir() -> String:
	var d := App.ws("calendars")
	Store.ensure_dir(d)
	return d


## [[label, key]] of every calendar one can choose: the templates, then the files by name.
static func choices() -> Array:
	var out: Array = []
	for k: String in CalendarDef.TEMPLATES:
		out.append([I18n.t(CalendarDef.TEMPLATE_LABELS[k]), k])
	var files: Array = []
	for id in ids():
		var r := read(App.ws("calendars", id + ".json"))
		if not r.has("error"):
			files.append([str(r["name"]), PREFIX + id])
	files.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]).naturalnocasecmp_to(str(b[0])) < 0)
	return out + files


static func ids() -> Array[String]:
	var out: Array[String] = []
	if DirAccess.dir_exists_absolute(App.ws("calendars")):
		for f in DirAccess.get_files_at(App.ws("calendars")):
			if f.get_extension().to_lower() == "json" and not f.begins_with("."):
				out.append(f.get_basename())
	return out


## Definition for a picker key: {def, start (minute, only when the file proposes one), name} or {error}.
static func definition(key: String) -> Dictionary:
	if not key.begins_with(PREFIX):
		return {"def": CalendarDef.template(key), "name": I18n.t(str(CalendarDef.TEMPLATE_LABELS.get(key, key)))}
	var r := read(App.ws("calendars", key.trim_prefix(PREFIX) + ".json"))
	if not r.has("error"):
		(r["def"] as Dictionary)["template"] = key
	return r


## Reads and checks a calendar file. {name, def, start?} or {error}.
static func read(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() > MAX_BYTES:
		return {"error": I18n.t("The calendar file “%s” cannot be read.") % path.get_file()}
	var json := JSON.new()
	if json.parse(f.get_as_text()) != OK or not (json.data is Dictionary):
		return {"error": I18n.t("“%s” is not a valid calendar file.") % path.get_file()}
	var doc: Dictionary = json.data
	if not doc.has("dmc_calendar") or not (doc.get("calendar") is Dictionary):
		return {"error": I18n.t("“%s” is not a valid calendar file.") % path.get_file()}
	if Store.i(doc["dmc_calendar"]) > 1:
		return {"error": I18n.t("“%s” was made for a newer version of the app.") % path.get_file()}
	var def: Dictionary = _localized(doc["calendar"])
	var days := 0
	for m: Variant in (def.get("months", []) if def.get("months") is Array else []):
		if m is Dictionary:
			days += Store.i((m as Dictionary).get("days", 0))
	if days <= 0:
		return {"error": I18n.t("The calendar file “%s” contains no months.") % path.get_file()}
	def["template"] = "custom"
	def = CalendarDef.sanitize(def)
	var out := {"name": str(_localized(doc.get("name", path.get_file().get_basename()))), "def": def}
	if doc.get("start") is Dictionary:
		var s: Dictionary = doc["start"]
		out["start"] = CalendarDef.to_minute(def, Store.i(s.get("year", 1), 1), Store.i(s.get("month", 1), 1), Store.i(s.get("day", 1), 1),
			Store.i(s.get("hour", 8), 8), Store.i(s.get("minute", 0)))
	return out


## {"en": …, "de": …} → the text of the active language (recursively).
static func _localized(v: Variant) -> Variant:
	if v is Array:
		return (v as Array).map(_localized)
	if v is Dictionary:
		var d: Dictionary = v
		if d.has("en") and d.values().all(func(x: Variant) -> bool: return x is String):
			return str(d.get(TranslationServer.get_locale().left(2), d["en"]))
		var out := {}
		for k: Variant in d:
			out[k] = _localized(d[k])
		return out
	return v


## Copies a calendar file into the workspace. {id} or {error}.
static func import_file(path: String) -> Dictionary:
	var r := read(path)
	if r.has("error"):
		return r
	var id := _free_id(Store.slugify(str(r["name"])))
	if not Store.write_bytes(dir().path_join(id + ".json"), FileAccess.get_file_as_bytes(path)):
		return {"error": I18n.t("The calendar file could not be saved.")}
	return {"id": id, "name": r["name"]}


## Writes the calendar of a campaign as a file (current date = proposed start). {id} or {error}.
static func save_campaign(cid: String, name: String) -> Dictionary:
	var def := CampaignCalendar.defn(cid).duplicate(true)
	def.erase("template")
	var d := CalendarDef.split(def, CampaignCalendar.now(cid))
	var id := _free_id(Store.slugify(name))
	var ok := Store.write_json(dir().path_join(id + ".json"), {"dmc_calendar": 1, "name": name, "calendar": def,
		"start": {"year": d["year"], "month": d["month"], "day": d["day"], "hour": d["hour"], "minute": d["minute"]}}, true, false)
	return {"id": id, "name": name} if ok else {"error": I18n.t("The calendar file could not be saved.")}


static func _free_id(base: String) -> String:
	if base.is_empty():
		base = "calendar"
	var taken := ids()
	var id := base
	var n := 2
	while taken.has(id):
		id = "%s-%d" % [base, n]
		n += 1
	return id

# ================================================================ dialogs

static func import_dialog(owner: Node, done: Callable) -> void:
	UI.pick_file(owner, func(path: String) -> void: _report(import_file(path), I18n.t("Calendar “%s” added."), done),
		"open", ["*.json;" + I18n.t("Calendar files")], I18n.t("Import calendar file"))


static func save_dialog(owner: Node, cid: String, done: Callable) -> void:
	UI.prompt(owner, I18n.t("Save as calendar file"), I18n.t("Name of the calendar"), I18n.t("My calendar"), func(name: String) -> void:
		_report(save_campaign(cid, name), I18n.t("Calendar “%s” saved. It can now be chosen for every campaign."), done))


static func _report(r: Dictionary, ok_text: String, done: Callable) -> void:
	if r.has("error"):
		App.toast(str(r["error"]), "error")
		return
	App.toast(ok_text % str(r["name"]), "success")
	done.call(PREFIX + str(r["id"]))
