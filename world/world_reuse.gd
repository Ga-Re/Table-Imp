class_name WorldReuse
extends RefCounted
## The settings of a world taken to another one: saved as a world template (workspace/world_templates/*.json), taken from
## a template or straight from another world, and single pages of the window put back to how they were at the start.
## Only settings travel, no wiki pages: what hangs on a page (festivals of one town, WorldLocal) stays behind.

## page of the world window -> {section of the world: [its keys, [] = all]}
const PARTS := {
	"calendar": {}, "feasts": {"feasts": []}, "currency": {"currency": []},
	"units": {"units": [], "measures": [], "travel": ["unit", "own"]}, "travel": {"travel": ["slow", "normal", "fast", "hours"]},
	"mapview": {"map_look": []}, "players": {"players": []}, "start": {"start": []}, "factions": {"factions": []},
	"compendium": {"compendium": ["sources"]}, "allowed": {"compendium": ["banned"]}, "languages": {"languages": []},
	"names": {"names": []}, "tables": {"tables": [], "generators": []}, "templates": {}}
const CALENDAR := ["def", "climate", "temp_unit", "sun"]
const DIR := "world_templates"


static func defaults(section: String) -> Dictionary:
	match section:
		"units": return CampaignUnits.defaults()
		"currency": return CampaignMoney.defaults()
	return (WorldPrefs.DEFAULTS[section] as Dictionary).duplicate(true)


## The settings of a world by page.
static func collect(wid: String) -> Dictionary:
	var out := {}
	var w := Wiki.get_world(wid)
	for part: String in PARTS:
		match part:
			"calendar":
				var st := CampaignCalendar.read_state(CampaignCalendar.for_world(wid))
				var cal := {}
				for k: String in CALENDAR:
					if st.has(k):
						cal[k] = st[k]
				out[part] = cal.duplicate(true)
				for e: Dictionary in ((out[part]["def"] as Dictionary).get("eras", []) if out[part].get("def") is Dictionary else []):
					e.erase("page")
			"templates":
				if not (w.get("templates", {}) as Dictionary).is_empty():
					out[part] = (w["templates"] as Dictionary).duplicate(true)
			_:
				var d := {}
				for sec: String in PARTS[part]:
					var s := Wiki.section(wid, sec, defaults(sec))
					d[sec] = {}
					for k: String in s:
						if (PARTS[part][sec] as Array).is_empty() or (PARTS[part][sec] as Array).has(k):
							d[sec][k] = s[k].duplicate(true) if s[k] is Dictionary or s[k] is Array else s[k]
				if part == "currency":
					for g: Variant in d["currency"].get("goods", []):
						if g is Dictionary:
							g["page"] = ""
				if part == "feasts":
					d["feasts"]["list"] = (d["feasts"]["list"] as Array).filter(func(f: Variant) -> bool: return f is Dictionary and WorldFeasts.places(f).is_empty())
					for f: Dictionary in d["feasts"]["list"]:
						f.merge({"where": [], "page": "", "god": ""}, true)
				out[part] = d
	return out


static func apply(wid: String, data: Dictionary, parts: Array) -> void:
	if WorldPrefs.refuse(wid):
		return
	for part: String in parts:
		if not data.get(part) is Dictionary or not PARTS.has(part):
			continue
		var d: Dictionary = (data[part] as Dictionary).duplicate(true)
		match part:
			"calendar":
				_calendar(wid, d)
			"templates":
				var w := Wiki.get_world(wid)
				w["templates"] = d
			"currency":
				var cur := defaults("currency")
				cur.merge(d.get("currency", {}), true)
				WorldOps.set_currency(wid, cur)
			_:
				for sec: String in d:
					if WorldPrefs.DEFAULTS.has(sec) or sec == "units":
						Wiki.section(wid, sec, defaults(sec)).merge(d[sec], true)
		if part == "feasts":
			for f: Dictionary in WorldFeasts.list(wid):
				if str(f.get("page", "")).is_empty():
					WorldEntries.write_feast(wid, f)
		elif part == "calendar":
			WorldEntries.ensure_eras(wid)
	Wiki.save_world(Wiki.get_world(wid))
	for c: Dictionary in Wiki.campaigns_of(wid):
		CampaignCalendar.bus().changed.emit(str(c["id"]))


static func _calendar(wid: String, d: Dictionary) -> void:
	var cid := CampaignCalendar.for_world(wid)
	if d.get("def") is Dictionary:
		CampaignCalendar.set_definition(cid, d["def"])
	if d.get("sun") is Dictionary:
		CampaignCalendar.set_sun(cid, d["sun"])
	for k: String in ["climate", "temp_unit"]:
		if d.has(k):
			CampaignCalendar.set_option(cid, k, str(d[k]))


## One page as it was when the world was new.
static func reset(wid: String, part: String) -> void:
	if not resettable(part):
		return
	var d := {}
	if part == "calendar":
		d = {"def": CalendarDef.template("gregorian"), "climate": "temperate", "sun": CalendarSun.defaults()}
	else:
		for sec: String in PARTS[part]:
			var all := defaults(sec)
			d[sec] = {}
			for k: String in all:
				if (PARTS[part][sec] as Array).is_empty() or (PARTS[part][sec] as Array).has(k):
					d[sec][k] = all[k]
	apply(wid, {part: d}, [part])


static func resettable(part: String) -> bool:
	return PARTS.has(part) and part != "templates"

# ================================================================ templates on disk

## [{file, name, data}] by name.
static func saved() -> Array:
	var out: Array = []
	if DirAccess.dir_exists_absolute(App.ws(DIR)):
		for f in DirAccess.get_files_at(App.ws(DIR)):
			if f.get_extension().to_lower() == "json" and not f.begins_with("."):
				var d: Variant = Store.read_json(App.ws(DIR, f), {})
				if d is Dictionary and (d as Dictionary).get("data") is Dictionary:
					out.append({"file": f, "name": str(d.get("name", f.get_basename())), "data": d["data"]})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func store(wid: String, name: String) -> bool:
	var base := Store.slugify(name)
	if base.is_empty():
		base = "world"
	var file := base + ".json"
	var n := 2
	while FileAccess.file_exists(App.ws(DIR, file)):
		file = "%s-%d.json" % [base, n]
		n += 1
	return Store.write_json(App.ws(DIR, file), {"dmc_world_template": 1, "name": name, "data": collect(wid)}, true, false)


static func forget(file: String) -> void:
	DirAccess.remove_absolute(App.ws(DIR, file.get_file()))

# ================================================================ packages

## After an import: what is said about wiki pages names the pages made here (remap "page:<old>" -> new).
static func remap(wid: String, map: Dictionary) -> void:
	var w := Wiki.get_world(wid)
	if w.is_empty() or not map.keys().any(func(k: Variant) -> bool: return str(k).begins_with("page:")):
		return
	var to := func(id: Variant) -> String: return str(map.get("page:" + str(id), id))
	var s: Dictionary = w["settings"]
	if s.get("local") is Dictionary:
		var local := {}
		for k: String in s["local"]:
			local[to.call(k)] = s["local"][k]
		s["local"] = local
	var pages: Dictionary = WorldPrefs.sec(wid, "entries")["currency"]
	for k: String in pages:
		pages[k] = to.call(pages[k])
	var def: Variant = (w["calendar"] as Dictionary).get("def") if w.get("calendar") is Dictionary else null
	for e: Variant in ((def as Dictionary).get("eras", []) if def is Dictionary else []):
		if e is Dictionary and not str(e.get("page", "")).is_empty():
			e["page"] = to.call(e["page"])
	for f: Dictionary in WorldFeasts.list(wid):
		if f.get("where") is Array:
			f["where"] = (f["where"] as Array).map(to)
		for k: String in ["page", "god"]:
			if not str(f.get(k, "")).is_empty():
				f[k] = to.call(f[k])
	Wiki.save_world(w)
