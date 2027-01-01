class_name EnemyDB
extends RefCounted
## The enemy data layer (the Compendium's Monster area, formerly the bestiary): ONE list of "enemy records" over
##   * library creatures (Library kind "creature", Model.creature() docs)       ref "lib:<item id>"
##   * compendium monsters (Compendium index rows of type "monster")           ref "cmp:<entry id>"
## plus local additions the compendium cannot store (token / portrait / environments of a compendium
## monster: <workspace>/enemies/overlay.json) and user enemy groups (<workspace>/enemies/groups.json).
##
## Record (read-only dictionary, rebuilt on every records() call):
##   {ref, src: "mine" | "compendium", id, name, cr: "1/4", cr_num: float (-1 unknown), xp: int,
##    type: creature type key ("humanoid", "" unknown), type_text: display text, size: "Medium" | "",
##    envs: Array[String] (ENVIRONMENTS keys), token_asset, portrait_asset, token_crop ({} = TokenArt default; a round
##    crop of the portrait when there is no token picture), source_name, summary, hp, ac,
##    name_en (compendium only: the English name of a packaged entry, e.g. the German SRD 5.2.1; searched too)}
## Pure static; headless-safe (works without any scene tree besides the autoloads).

static var _re_hp := RegEx.create_from_string("\\b(?:HP|TP) (\\d+)")
static var _re_ac := RegEx.create_from_string("\\b(?:AC|RK) (\\d+)")

## [key, English label] — keys are stored in files, labels translated at display (I18n.t).
const ENVIRONMENTS := [
	["arctic", "Arctic"], ["coastal", "Coastal"], ["desert", "Desert"], ["dungeon", "Dungeon"],
	["forest", "Forest"], ["grassland", "Grassland"], ["hill", "Hill"], ["mountain", "Mountain"],
	["planar", "Planar"], ["swamp", "Swamp"], ["underdark", "Underdark"], ["underwater", "Underwater"],
	["urban", "Urban"],
]
## Creature type key -> English label (translated at display).
const TYPES := [
	["aberration", "Aberration"], ["beast", "Beast"], ["celestial", "Celestial"], ["construct", "Construct"],
	["dragon", "Dragon"], ["elemental", "Elemental"], ["fey", "Fey"], ["fiend", "Fiend"], ["giant", "Giant"],
	["humanoid", "Humanoid"], ["monstrosity", "Monstrosity"], ["ooze", "Ooze"], ["plant", "Plant"], ["undead", "Undead"],
]
## Stored size value -> English label with context (translated at display).
const SIZES := [["Tiny", "Tiny##creature size"], ["Small", "Small##creature size"], ["Medium", "Medium##creature size"],
	["Large", "Large##creature size"], ["Huge", "Huge##creature size"], ["Gargantuan", "Gargantuan##creature size"]]
const SIZE_CELLS := {"Tiny": 0.5, "Small": 1.0, "Medium": 1.0, "Large": 2.0, "Huge": 3.0, "Gargantuan": 4.0}
const CR_STEPS := ["0", "1/8", "1/4", "1/2", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14",
	"15", "16", "17", "18", "19", "20", "21", "22", "23", "24", "25", "26", "27", "28", "29", "30"]
## XP by challenge rating (SRD 5.2 "Monsters" chapter; CR 0 creatures are worth 10 XP when they
## have an effective attack, 0 otherwise — the generator uses 10).
const CR_XP := {
	"0": 10, "1/8": 25, "1/4": 50, "1/2": 100, "1": 200, "2": 450, "3": 700, "4": 1100, "5": 1800, "6": 2300,
	"7": 2900, "8": 3900, "9": 5000, "10": 5900, "11": 7200, "12": 8400, "13": 10000, "14": 11500, "15": 13000,
	"16": 15000, "17": 18000, "18": 20000, "19": 22000, "20": 25000, "21": 33000, "22": 41000, "23": 50000,
	"24": 62000, "25": 75000, "26": 90000, "27": 105000, "28": 120000, "29": 135000, "30": 155000,
}

static var _doc_cache: Dictionary = {}       # library item id -> [updated, {envs, size, xp, portrait}]
static var _overlay: Dictionary = {}         # compendium entry id -> {environments, token_asset, portrait_asset, token_crop}
static var _overlay_path := ""
static var _groups: Array = []
static var _groups_path := ""

# ================================================================ helpers

static func dir() -> String:
	return App.ws("enemies")


static func env_label(key: String) -> String:
	for e: Array in ENVIRONMENTS:
		if e[0] == key:
			return I18n.t(str(e[1]))
	return key.capitalize()


static func type_label(key: String) -> String:
	for t: Array in TYPES:
		if t[0] == key:
			return I18n.t(str(t[1]))
	return key.capitalize()


static func size_label(size: String) -> String:
	for s: Array in SIZES:
		if s[0] == size:
			return I18n.t(str(s[1]))
	return size


## Canonical size value ("medium", "Mittel" -> "Medium"), "" if unknown.
static func size_key(text: String) -> String:
	var l := text.strip_edges().to_lower()
	if l.is_empty():
		return ""
	for s: Array in SIZES:
		if l == str(s[0]).to_lower() or l == I18n.t(str(s[1])).to_lower():
			return str(s[0])
	# "Medium or Small" -> first word
	var first := l.split(" ", false)[0]
	for s: Array in SIZES:
		if first == str(s[0]).to_lower():
			return str(s[0])
	return ""


## Creature type key from free text: "Humanoid (Goblinoid)", "humanoid", "Drache" -> "dragon". "" if unknown.
static func type_key(text: String) -> String:
	var l := text.strip_edges().to_lower()
	if l.is_empty():
		return ""
	var head := l.split("(", false)[0].strip_edges() if not l.begins_with("(") else l
	var words := head.split(" ", false)
	for cand: String in [head, words[words.size() - 1] if not words.is_empty() else head, words[0] if not words.is_empty() else head]:
		for t: Array in TYPES:
			if cand == t[0] or cand == I18n.t(str(t[1])).to_lower() or cand == str(t[0]) + "s":
				return str(t[0])
	return ""


## Canonical CR text: 0.25 / "0.25" / " 1/4 " -> "1/4", 3.0 -> "3". "" if empty.
static func normalize_cr(v: Variant) -> String:
	if v == null:
		return ""
	if v is String:
		var s := (v as String).strip_edges().replace(" ", "")
		if s.is_empty() or s.contains("/"):
			return s
		if not s.is_valid_float():
			return s
		v = s.to_float()
	if v is int or v is float:
		var f := float(v)
		if is_equal_approx(f, 0.125):
			return "1/8"
		if is_equal_approx(f, 0.25):
			return "1/4"
		if is_equal_approx(f, 0.5):
			return "1/2"
		if is_equal_approx(f, roundf(f)):
			return str(int(roundf(f)))
		return str(f)
	return str(v)


## Numeric CR, -1.0 if unknown.
static func cr_value(cr: Variant) -> float:
	var s := normalize_cr(cr)
	if s.is_empty():
		return -1.0
	if s.contains("/"):
		var p := s.split("/")
		if p.size() == 2 and p[0].is_valid_int() and p[1].is_valid_int() and p[1].to_int() != 0:
			return float(p[0].to_int()) / float(p[1].to_int())
		return -1.0
	return s.to_float() if s.is_valid_float() else -1.0


## XP of one creature of that CR (0 if unknown).
static func cr_xp(cr: Variant) -> int:
	return int(CR_XP.get(normalize_cr(cr), 0))


static func ref_src(ref: String) -> String:
	return "compendium" if ref.begins_with("cmp:") else ("mine" if ref.begins_with("lib:") else "")


static func ref_id(ref: String) -> String:
	return ref.substr(4) if ref.length() > 4 else ""

# ================================================================ overlay (compendium monsters)

static func _overlay_file() -> String:
	return dir().path_join("overlay.json")


static func _load_overlay() -> void:
	var p := _overlay_file()
	if p == _overlay_path:
		return
	_overlay_path = p
	var d: Variant = Store.read_json(p, {})
	_overlay = d if d is Dictionary else {}


## Pictures the overlay file still holds for a compendium monster (written before CompArt existed): {portrait_asset,
## token_asset, token_crop} with only the set fields. CompArt reads them last and takes them over with the first change.
static func legacy_art(entry_id: String) -> Dictionary:
	_load_overlay()
	var o: Variant = _overlay.get(entry_id, {})
	var out := {}
	if o is Dictionary:
		for k: String in ["token_asset", "portrait_asset"]:
			if not str(o.get(k, "")).is_empty():
				out[k] = str(o[k])
		if o.get("token_crop") is Dictionary and not (o["token_crop"] as Dictionary).is_empty():
			out["token_crop"] = (o["token_crop"] as Dictionary).duplicate()
	return out


## The overlay file forgets a monster's pictures (CompArt stores them now).
static func drop_legacy_art(entry_id: String) -> void:
	_load_overlay()
	var o: Variant = _overlay.get(entry_id)
	if not (o is Dictionary) or not (o.has("token_asset") or o.has("portrait_asset") or o.has("token_crop")):
		return
	for k: String in ["token_asset", "portrait_asset", "token_crop"]:
		(o as Dictionary).erase(k)
	if (o as Dictionary).is_empty() or ((o as Dictionary).get("environments", []) as Array).is_empty() and (o as Dictionary).size() == 1:
		_overlay.erase(entry_id)
	Store.write_json(_overlay_file(), _overlay)


## Local additions of a compendium monster: {environments: [], token_asset, portrait_asset, token_crop: {}}. The pictures
## come from CompArt (the active world's, else the global ones); the overlay file itself only keeps the environments.
static func overlay(entry_id: String) -> Dictionary:
	_load_overlay()
	var o: Variant = _overlay.get(entry_id, {})
	var out: Dictionary = (o as Dictionary).duplicate(true) if o is Dictionary else {}
	Model.fill(out, {"environments": [], "token_asset": "", "portrait_asset": "", "token_crop": {}})
	if not Compendium.get_row(entry_id).is_empty():      # an entry no source has (any more) keeps what the file says
		var art := CompArt.art(entry_id)
		out["token_asset"] = art["token_asset"]
		out["portrait_asset"] = art["portrait_asset"]
		out["token_crop"] = (art["token_crop"] as Dictionary).duplicate()
	if not (out["token_crop"] is Dictionary):
		out["token_crop"] = {}
	return out


## Environment keys of a compendium monster (the overlay file only; cheap for long lists — no picture lookup).
static func overlay_envs(entry_id: String) -> Array:
	_load_overlay()
	var o: Variant = _overlay.get(entry_id)
	return (o["environments"] as Array) if o is Dictionary and o.get("environments") is Array else []


static func set_overlay(entry_id: String, data: Dictionary) -> void:
	_load_overlay()
	var clean := {}
	var envs: Array = data.get("environments", []) if data.get("environments") is Array else []
	if not envs.is_empty():
		clean["environments"] = envs.duplicate()
	for k: String in ["token_asset", "portrait_asset"]:
		if not str(data.get(k, "")).is_empty():
			clean[k] = str(data[k])
	# token art (A3): the round crop of the portrait {x, y, zoom}; an empty one is not stored
	if data.get("token_crop") is Dictionary and not (data["token_crop"] as Dictionary).is_empty():
		clean["token_crop"] = TokenArt.normalize_crop(data["token_crop"])
	if clean.is_empty():
		_overlay.erase(entry_id)
	else:
		_overlay[entry_id] = clean
	Store.ensure_dir(dir())
	Store.write_json(_overlay_file(), _overlay)
	TokenArt.notify("enemy", "cmp:" + entry_id)

# ================================================================ groups

static func _groups_file() -> String:
	return dir().path_join("groups.json")


static func _load_groups() -> void:
	var p := _groups_file()
	if p == _groups_path:
		return
	_groups_path = p
	var d: Variant = Store.read_json(p, {})
	_groups = []
	if d is Dictionary and d.get("groups") is Array:
		for g: Variant in d["groups"]:
			if g is Dictionary:
				_groups.append(Model.fill(g, {"id": Store.new_id(), "name": "", "refs": [], "counts": {}}))


## Enemy groups (themes): [{id, name, refs: [ref], counts: {ref: n}}]. A ref without a count stands for one. Returns copies.
static func groups() -> Array[Dictionary]:
	_load_groups()
	var out: Array[Dictionary] = []
	for g: Dictionary in _groups:
		out.append(g.duplicate(true))
	return out


static func get_group(id: String) -> Dictionary:
	for g in groups():
		if g["id"] == id:
			return g
	return {}


static func _save_groups() -> void:
	Store.ensure_dir(dir())
	Store.write_json(_groups_file(), {"version": 1, "groups": _groups})


static func create_group(name: String) -> Dictionary:
	_load_groups()
	var g := {"id": Store.new_id(), "name": name, "refs": [], "counts": {}}
	_groups.append(g)
	_save_groups()
	return g.duplicate(true)


## Who belongs to a group and how many of each: [{ref, count}]; types that are gone are left out.
static func members_of(g: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var counts: Dictionary = g["counts"] if g.get("counts") is Dictionary else {}
	for r: Variant in g.get("refs", []):
		if not record(str(r)).is_empty():
			out.append({"ref": str(r), "count": maxi(1, Store.i(counts.get(str(r), 1), 1))})
	return out


## Stores a whole group: id "" = a new one. -> its id
static func save_group(id: String, name: String, members: Array) -> String:
	if get_group(id).is_empty():
		id = str(create_group(name)["id"])
	for g: Dictionary in _groups:
		if g["id"] == id:
			g["name"] = name
			g["refs"] = members.map(func(m: Dictionary) -> String: return str(m["ref"]))
			g["counts"] = {}
			for m: Dictionary in members:
				if int(m["count"]) > 1:
					g["counts"][str(m["ref"])] = int(m["count"])
	_save_groups()
	return id


static func rename_group(id: String, name: String) -> void:
	_load_groups()
	for g: Dictionary in _groups:
		if g["id"] == id:
			g["name"] = name
	_save_groups()


static func delete_group(id: String) -> void:
	_load_groups()
	_groups = _groups.filter(func(g: Dictionary) -> bool: return g["id"] != id)
	_save_groups()


static func set_in_group(group_id: String, ref: String, on: bool) -> void:
	_load_groups()
	for g: Dictionary in _groups:
		if g["id"] != group_id:
			continue
		var refs: Array = g["refs"]
		if on and not refs.has(ref):
			refs.append(ref)
		elif not on:
			refs.erase(ref)
			(g["counts"] as Dictionary).erase(ref)
	_save_groups()


## Ids of the groups containing ref.
static func groups_of(ref: String) -> PackedStringArray:
	var out := PackedStringArray()
	for g in groups():
		if (g["refs"] as Array).has(ref):
			out.append(str(g["id"]))
	return out


## Drop group references to enemies that no longer exist (deleted library creature).
static func forget(ref: String) -> void:
	_load_groups()
	var dirty := false
	for g: Dictionary in _groups:
		if (g["refs"] as Array).has(ref):
			(g["refs"] as Array).erase(ref)
			(g["counts"] as Dictionary).erase(ref)
			dirty = true
	if dirty:
		_save_groups()

# ================================================================ records

static var _all: Array[Dictionary] = []
static var _all_of := ""                 # what the list was made of (pictures, world, workspace); "" = read again
static var _hooked := false


## records() once for all lists: read again after a change of the library, the Compendium or of pictures. Read only.
static func all() -> Array[Dictionary]:
	if not _hooked:
		_hooked = true
		Library.changed.connect(invalidate)
		Library.item_changed.connect(func(_id: String) -> void: invalidate())
		Compendium.changed.connect(invalidate)
	var now := "%d|%s|%s" % [CompArt.rev, Conditions.active_world, App.workspace]
	if _all_of != now:
		EnemyArt.forget()
		_all = records()
		_all_of = now
	return _all


static func invalidate() -> void:
	_all_of = ""


## All enemy records (library creatures first, then compendium monsters), unsorted.
static func records() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for it in Library.query({"kind": "creature"}):
		out.append(_lib_record(it))
	_load_overlay()
	var sources := {}
	for s in Compendium.sources():
		sources[str(s["id"])] = str(s.get("name", s["id"]))
	var layers := CompArt.layers()
	for row in Compendium.search("", ["monster"], 0):
		out.append(_cmp_record(row, sources, layers))
	return out


## One record by ref ({} if unknown).
static func record(ref: String) -> Dictionary:
	var id := ref_id(ref)
	match ref_src(ref):
		"mine":
			var it := Library.get_item(id)
			return _lib_record(it) if not it.is_empty() and str(it["kind"]) == "creature" else {}
		"compendium":
			var row := Compendium.get_row(id)
			if row.is_empty():
				return {}
			_load_overlay()
			var src := Compendium.get_source(str(row["source"]))
			return _cmp_record(row, {str(row["source"]): str(src.get("name", row["source"]))})
	return {}


static func _lib_facts(it: Dictionary) -> Dictionary:
	var id := str(it["id"])
	var stamp := str(it.get("updated", ""))
	var c: Variant = _doc_cache.get(id)
	if c is Array and str(c[0]) == stamp:
		return c[1]
	var doc := Library.load_doc(id)
	var facts := {
		"envs": (doc.get("environments", []) as Array).duplicate() if doc.get("environments") is Array else [],
		"size": size_key(str(doc.get("size", ""))), "xp": Store.i(doc.get("xp", 0)),
		"portrait": str(doc.get("portrait_asset", "")), "token": str(doc.get("token_asset", "")),
		"token_crop": (doc["token_crop"] as Dictionary).duplicate() if doc.get("token_crop") is Dictionary else {},
		"type_text": str(doc.get("type", "")), "cr": normalize_cr(doc.get("cr", "")),
		"hp": Store.i(doc.get("hp", 0)), "ac": Store.i(doc.get("ac", 10)),
	}
	_doc_cache[id] = [stamp, facts]
	return facts


static func _lib_record(it: Dictionary) -> Dictionary:
	var f := _lib_facts(it)
	var cr: String = f["cr"]
	var xp: int = f["xp"] if int(f["xp"]) > 0 else cr_xp(cr)
	var type_text: String = f["type_text"]
	var col := str(it.get("collection", "local"))
	var r := {
		"ref": "lib:" + str(it["id"]), "src": "mine", "id": str(it["id"]), "name": str(it["name"]),
		"cr": cr, "cr_num": cr_value(cr), "xp": xp,
		"type": type_key(type_text), "type_text": type_text, "size": f["size"], "envs": f["envs"],
		"token_asset": f["token"], "portrait_asset": f["portrait"], "token_crop": (f.get("token_crop", {}) as Dictionary).duplicate(),
		"source_name": I18n.t("My enemies") if col == "local" else col,
		"hp": f["hp"], "ac": f["ac"],
	}
	r["summary"] = _summary(r)
	return r


static func _cmp_record(row: Dictionary, sources: Dictionary, layers: Array = []) -> Dictionary:
	var id := str(row["id"])
	var type := ""
	var size := ""
	var cr := ""
	for t: Variant in row.get("tags", []):
		var ts := str(t)
		if ts.begins_with("type:"):
			type = ts.substr(5)
		elif ts.begins_with("size:"):
			size = size_key(ts.substr(5))
		elif ts.begins_with("cr:"):
			cr = ts.substr(3)
	var o: Variant = _overlay.get(id, {})
	var od: Dictionary = o if o is Dictionary else {}
	var art := CompArt.art_of_row(row, "", true, layers)
	var r := {
		"ref": "cmp:" + id, "src": "compendium", "id": id, "name": str(row["name"]),
		"name_en": str(row.get("name_en", row["name"])),   # English name of a packaged (e.g. German) entry
		"cr": cr, "cr_num": cr_value(cr) if not cr.is_empty() else -1.0, "xp": cr_xp(cr),
		"type": type_key(type), "type_text": type.capitalize(), "size": size,
		"envs": (od.get("environments", []) as Array).duplicate() if od.get("environments") is Array else [],
		"token_asset": str(art["token_asset"]), "portrait_asset": str(art["portrait_asset"]),
		"token_crop": (art["token_crop"] as Dictionary).duplicate(),
		"source_name": str(sources.get(str(row["source"]), row["source"])),
		"hp": _number(_re_hp, row), "ac": _number(_re_ac, row), "row_summary": str(row.get("summary", "")),
	}
	r["summary"] = str(row.get("summary", "")) if not str(row.get("summary", "")).is_empty() else _summary(r)
	return r


## AC and HP as the one line of a row says them ("Small Fey · CR 1/4 · AC 15 · HP 10"), -1 = it does not.
static func _number(re: RegEx, row: Dictionary) -> int:
	var m := re.search(str(row.get("summary", "")))
	return m.get_string(1).to_int() if m != null else -1


static func _summary(r: Dictionary) -> String:
	var parts := PackedStringArray()
	var st := ""
	if not str(r["size"]).is_empty():
		st = size_label(str(r["size"]))
	var tt := type_label(str(r["type"])) if not str(r["type"]).is_empty() else str(r["type_text"])
	if not tt.is_empty():
		st = (st + " " + tt).strip_edges()
	if not st.is_empty():
		parts.append(st)
	if not str(r["cr"]).is_empty():
		parts.append(I18n.t("CR %s") % str(r["cr"]))
	if int(r.get("ac", -1)) >= 0:
		parts.append(I18n.t("AC %d") % int(r["ac"]))
	if int(r.get("hp", -1)) > 0:
		parts.append(I18n.t("HP %d") % int(r["hp"]))
	return " · ".join(parts)

# ================================================================ filtering / sorting

## filter keys (all optional): text, source ("all" | "mine" | "compendium"), cr_min / cr_max (float,
## < 0 = open), types (Array of keys), sizes (Array), envs (Array; a record matches if it has ANY of them),
## group_id (String), refs (Array: only these), exclude (Array of refs), xp_max (int), xp_min (int)
static func filter(recs: Array, f: Dictionary) -> Array[Dictionary]:
	var words := str(f.get("text", "")).strip_edges().to_lower().split(" ", false)
	var source := str(f.get("source", "all"))
	var cr_min := float(f.get("cr_min", -1.0))
	var cr_max := float(f.get("cr_max", -1.0))
	var types: Array = f.get("types", []) if f.get("types") is Array else []
	var sizes: Array = f.get("sizes", []) if f.get("sizes") is Array else []
	var envs: Array = f.get("envs", []) if f.get("envs") is Array else []
	var only := {}
	if f.get("refs") is Array:
		for r: Variant in f["refs"]:
			only[str(r)] = true
	var gid := str(f.get("group_id", ""))
	if not gid.is_empty():
		var g := get_group(gid)
		var gset := {}
		for r: Variant in g.get("refs", []):
			if only.is_empty() or only.has(str(r)):
				gset[str(r)] = true
		only = gset
		if only.is_empty():
			only = {"-": true}   # a group without members matches nothing
	var excl := {}
	for r: Variant in f.get("exclude", []):
		excl[str(r)] = true
	var xp_max := int(f.get("xp_max", -1))
	var xp_min := int(f.get("xp_min", -1))
	var out: Array[Dictionary] = []
	for r: Dictionary in recs:
		if source != "all" and source != "" and r["src"] != source:
			continue
		if not only.is_empty() and not only.has(r["ref"]):
			continue
		if excl.has(r["ref"]):
			continue
		var cn := float(r["cr_num"])
		if cr_min >= 0.0 and (cn < 0.0 or cn < cr_min - 0.0001):
			continue
		if cr_max >= 0.0 and (cn < 0.0 or cn > cr_max + 0.0001):
			continue
		if not types.is_empty() and not types.has(r["type"]):
			continue
		if not sizes.is_empty() and not sizes.has(r["size"]):
			continue
		if not envs.is_empty():
			var hit := false
			for e: Variant in r["envs"]:
				if envs.has(e):
					hit = true
					break
			if not hit:
				continue
		if xp_max >= 0 and int(r["xp"]) > xp_max:
			continue
		if xp_min >= 0 and int(r["xp"]) < xp_min:
			continue
		if not words.is_empty():
			var name := str(r["name"]).to_lower()
			var name_en := str(r.get("name_en", "")).to_lower()
			var ok := true
			for w in words:
				if not name.contains(w) and not name_en.contains(w) and not str(r["type_text"]).to_lower().contains(w):
					ok = false
					break
			if not ok:
				continue
		out.append(r)
	return out


## sort: "name" | "type" | "source" | a number ("cr", "ac", "hp", "xp", also "size"), "_desc" behind it = the other way round
static func sort(recs: Array[Dictionary], by: String = "name") -> void:
	var name_cmp := func(a: Dictionary, b: Dictionary) -> bool:
		var c := str(a["name"]).naturalnocasecmp_to(str(b["name"]))
		return c < 0 if c != 0 else str(a["ref"]) < str(b["ref"])
	var desc := by.ends_with("_desc")
	match by.trim_suffix("_desc"):
		"cr", "ac", "hp", "xp", "size":
			var key := "cr_num" if by.begins_with("cr") else by.trim_suffix("_desc")
			var worth := func(r: Dictionary) -> float: return float(r[key]) if key != "size" else float(SIZE_CELLS.get(str(r["size"]), 0.0))
			recs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				var x: float = worth.call(a)
				var y: float = worth.call(b)
				if x != y:
					return (x > y) if desc else (x < y)
				return name_cmp.call(a, b))
		"type":
			recs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				if a["type"] != b["type"]:
					return str(a["type"]) < str(b["type"]) if not str(a["type"]).is_empty() and not str(b["type"]).is_empty() else not str(a["type"]).is_empty()
				return name_cmp.call(a, b))
		"source":
			recs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
				if a["src"] != b["src"]:
					return a["src"] == "mine"
				return name_cmp.call(a, b))
		_:
			recs.sort_custom(name_cmp)
	if desc and by.trim_suffix("_desc") in ["name", "type", "source"]:
		recs.reverse()

# ================================================================ documents / conversion

## Model.creature() document of any enemy: the library doc, or the compendium monster converted
## (overlay token / portrait / environments applied). {} if unknown.
static func creature_doc(ref: String) -> Dictionary:
	var id := ref_id(ref)
	match ref_src(ref):
		"mine":
			if not Library.has_item(id):
				return {}
			var d := Library.load_doc(id)
			return Model.fill(d, Model.creature(str(Library.get_item(id).get("name", ""))))
		"compendium":
			# plain feet in the texts: the doc is stored (library copies, tokens), not shown for one campaign
			var e := Compendium.get_entry(id, {"cid": CompUnits.NO_CAMPAIGN})
			if e.is_empty():
				return {}
			var c := Compendium.to_creature(e)
			Model.fill(c, Model.creature(str(e.get("name", ""))))
			var o := overlay(id)
			c["environments"] = o["environments"]
			if not str(o["token_asset"]).is_empty():
				c["token_asset"] = o["token_asset"]
			c["portrait_asset"] = o["portrait_asset"]
			if not (o["token_crop"] as Dictionary).is_empty():
				c["token_crop"] = o["token_crop"]
			return c
	return {}


## A Model.encounter_entry() for `count` creatures of this enemy (stats from the doc / entry).
static func encounter_entry(ref: String, count: int = 1, fallback_name: String = "") -> Dictionary:
	var rec := record(ref)
	var name := str(rec.get("name", fallback_name if not fallback_name.is_empty() else I18n.t("Creature")))
	var e := Model.encounter_entry(name)
	e["count"] = maxi(1, count)
	var id := ref_id(ref)
	match ref_src(ref):
		"mine":
			if Library.has_item(id):
				e["creature_id"] = id
				var d := Library.load_doc(id)
				e["compendium_id"] = str(d.get("compendium_id", ""))
				_apply_stats(e, d)
		"compendium":
			e["compendium_id"] = id
			var full := Compendium.get_entry(id)
			var data: Variant = full.get("data", {})
			if data is Dictionary:
				_apply_stats(e, data)
			elif not str(rec.get("cr", "")).is_empty():
				e["cr"] = rec["cr"]
	return e


static func _num(v: Variant, default: int = 0) -> int:
	if v is Array:
		if (v as Array).is_empty():
			return default
		v = v[0]
	if v is Dictionary:
		v = (v as Dictionary).get("value", default)
	return Store.i(v, default)


static func _apply_stats(e: Dictionary, data: Dictionary) -> void:
	if data.has("hp"):
		e["hp"] = maxi(1, _num(data["hp"], 10))
	if data.has("ac"):
		e["ac"] = _num(data["ac"], 10)
	if data.has("cr"):
		e["cr"] = normalize_cr(data["cr"])
	if data.has("init_bonus"):
		e["init_bonus"] = Store.i(data["init_bonus"])
	elif data.get("abilities") is Dictionary and (data["abilities"] as Dictionary).has("dex"):
		e["init_bonus"] = int(floor((Store.f(data["abilities"]["dex"], 10.0) - 10.0) / 2.0))


## Drag data of an enemy (Compendium Monster list -> scene encounter / map):
## {type: "dmc_enemy", ref, src, id, name, cr, creature_id, compendium_id}
static func drag_data(rec: Dictionary) -> Dictionary:
	return {
		"type": "dmc_enemy", "ref": rec["ref"], "src": rec["src"], "id": rec["id"], "name": rec["name"],
		"cr": rec.get("cr", ""),
		"creature_id": rec["id"] if rec["src"] == "mine" else "",
		"compendium_id": rec["id"] if rec["src"] == "compendium" else "",
	}

# ================================================================ mutations

## New custom enemy in the local library collection. Returns the library item.
static func create_custom(name: String = "") -> Dictionary:
	var n := name if not name.is_empty() else I18n.t("New enemy")
	var doc := Model.creature(n)
	doc["xp"] = cr_xp(doc["cr"])
	return Library.create_item("creature", n, {"doc": doc, "tags": []})


## Copy any enemy into an editable custom enemy (library creature). Returns the new item ({} on failure).
static func duplicate_custom(ref: String) -> Dictionary:
	var doc := creature_doc(ref)
	if doc.is_empty():
		return {}
	var rec := record(ref)
	var name := str(rec.get("name", doc.get("name", "")))
	if ref_src(ref) == "mine":
		name = I18n.t("%s (copy)") % name
	doc["name"] = name
	if int(doc.get("xp", 0)) <= 0:
		doc["xp"] = cr_xp(doc.get("cr", ""))
	var it := Library.create_item("creature", name, {"doc": doc})
	_doc_cache.erase(str(it.get("id", "")))
	return it


## Save a custom enemy document (library creature). Keeps the item name in sync.
static func save_custom(item_id: String, doc: Dictionary) -> void:
	var it := Library.get_item(item_id)
	if it.is_empty():
		return
	Library.save_doc(item_id, doc)
	if str(it["name"]) != str(doc.get("name", it["name"])) and not str(doc.get("name", "")).is_empty():
		it["name"] = str(doc["name"])
		Library.save_item(it)
	_doc_cache.erase(item_id)


static func delete_custom(item_id: String) -> void:
	Library.delete_item(item_id)
	_doc_cache.erase(item_id)
	forget("lib:" + item_id)


## Token / portrait / environments of any enemy (library doc or compendium overlay).
## key: "token_asset" | "portrait_asset" | "token_crop" ({x, y, zoom}; {} = default) | "environments"
## Placed tokens of that type follow (TokenArt.hub().source_changed("enemy", ref)).
static func set_field(ref: String, key: String, value: Variant) -> void:
	var id := ref_id(ref)
	if ref_src(ref) == "mine":
		var doc := Library.load_doc(id)
		if doc.is_empty():
			return
		if key == "token_crop" and (not (value is Dictionary) or (value as Dictionary).is_empty()):
			doc.erase(key)
		else:
			doc[key] = TokenArt.normalize_crop(value) if key == "token_crop" else value
		save_custom(id, doc)
		TokenArt.notify("enemy", ref)
	elif ref_src(ref) == "compendium":
		if key in ["token_asset", "portrait_asset", "token_crop"]:
			# pictures of a compendium monster live in CompArt (global here; a world's own ones are set in the Compendium)
			if CompArt.set_art(id, {key: value}):
				return
			# an entry no active source has: the overlay file keeps its pictures
			var keep := legacy_art(id)
			keep["environments"] = overlay(id)["environments"]
			if key == "token_crop" and value is Dictionary and not (value as Dictionary).is_empty():
				keep[key] = value
			elif (key == "token_crop") or str(value).is_empty():
				keep.erase(key)
			else:
				keep[key] = value
			set_overlay(id, keep)
			return
		var o := {"environments": overlay(id)["environments"]}
		o.merge(legacy_art(id))               # pictures still in the file stay there until CompArt takes them over
		o[key] = value
		set_overlay(id, o)


## Forget cached overlay / group files (workspace switch, tests).
static func reset_cache() -> void:
	_doc_cache.clear()
	invalidate()
	_overlay_path = ""
	_groups_path = ""
