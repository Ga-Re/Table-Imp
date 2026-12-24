class_name GroundKinds
extends RefCounted
## Grounds a figure walks on (stone, grass, wood …) and how its steps sound there. Static, main thread, headless-safe.
##
## A ground = {key, name (translated), label (English source; own ones: the name), icon, color: Color, own: bool,
##   volume 0..1, steps (per cell, STEPS_MIN … STEPS_MAX), off: [built-in file names switched off], sounds: [library ids]}
## `key` is stable and never shown: BUILTIN keys, own ones "own-<id>". "" = not known.
##
## FILE  App.ws("library", "grounds.json") {"v": 1, "grounds": {key: only what the GM changed}} (guarded: .lastgood)
## BUILT-IN STEP SOUNDS  assets/sounds/steps/<key>/*.ogg|wav|mp3: every file in there is a variant of that ground.
## A sound is named by a REF: a "res://…" path or "lib:<library id>" (sounds_of, load_sound).
## TEXTURES (painted maps): built-in ones have a fixed ground (TEXTURES), further ones in assets/textures the "ground" of their
##   .json file or a guess from the name; a library picture has meta.ground (a key, NONE =
##   "no ground"), without it a guess from name, tags and own folder counts (texture_ground → {key, guess}).
##
##   for g in GroundKinds.all(): …        GroundKinds.get_ground(key)        GroundKinds.change(key, {"volume": 0.5})
##   var key := GroundKinds.create("Bones", {"color": "#d8d2c0"})            GroundKinds.remove(key)    GroundKinds.reset(key)
##   GroundKinds.rev goes up with every change (caches, open panels)

const FILE := "grounds.json"
const STEP_DIR := "sounds/steps"
const NONE := "-"
const STEPS_MIN := 0.5
const STEPS_MAX := 3.0
const DEFAULT_VOLUME := 0.8
const DEFAULT_STEPS := 1.5
const DEFAULT_ICON := "footprints"
const DEFAULT_COLOR := "#b9a7d6"
const MAX_NAME := 60
const MAX_SOUNDS := 64
const MAX_OWN := 100

## Order = order in lists. label = English source, translate at display. The colours keep a distance also with
## red-green weakness, but over a picture they are close: whoever shows them says the name or symbol too (LibPrepGround).
const BUILTIN: Array[Dictionary] = [
	{"key": "stone", "label": "Stone", "icon": "mountain", "color": "#7da5d3"},
	{"key": "earth", "label": "Earth", "icon": "layers", "color": "#8f5914"},
	{"key": "grass", "label": "Grass", "icon": "trees", "color": "#a3d48b"},
	{"key": "leaves", "label": "Leaves", "icon": "wind", "color": "#e89e14"},
	{"key": "wood", "label": "Wood", "icon": "axe", "color": "#bd8b52"},
	{"key": "sand", "label": "Sand", "icon": "sun", "color": "#ffef6b"},
	{"key": "gravel", "label": "Gravel", "icon": "circle-dot", "color": "#a2a6a5"},
	{"key": "snow", "label": "Snow", "icon": "snowflake", "color": "#ffffff"},
	{"key": "water", "label": "Water", "icon": "droplets", "color": "#4684ff"},
	{"key": "metal", "label": "Metal", "icon": "shield", "color": "#3159a6"},
	{"key": "carpet", "label": "Carpet", "icon": "scissors", "color": "#9e4d70"},
	{"key": "mud", "label": "Mud", "icon": "cloud-fog", "color": "#432e1a"},
]

## Built-in textures (MapTextures.BUILTIN) → ground. Walls and roofs are no ground.
const TEXTURES := {
	"grass": "grass", "dirt": "earth", "stone": "stone", "sand": "sand", "snow": "snow", "mud": "mud", "cave_floor": "stone", "rock": "stone",
	"stone_tiles": "stone", "wood_planks": "wood", "cobblestone": "stone", "bricks": "stone", "marble": "stone",
	"dirt_road": "earth", "cobble_road": "stone", "gravel_path": "gravel", "hedge": "leaves",
}
## Water looks (Model.WATER_PRESETS) → ground.
const WATERS := {"water": "water", "sea": "water", "swamp": "water", "acid": "water", "lava": "stone", "ice": "stone"}
## Library surfaces: groups of LibFolderSuggest ("surface") → ground.
const SURFACES := {
	"snow": "snow", "water": "water", "swamp": "mud", "lava": "stone", "cobble": "stone", "brick": "stone", "tiles": "stone", "wood": "wood",
	"metal": "metal", "fabric": "carpet", "leaves": "leaves", "grass": "grass", "gravel": "gravel", "sand": "sand", "earth": "earth",
	"cave": "stone", "stone": "stone", "roads": "earth",
}
const MUD_WORDS: Array[String] = ["mud", "schlamm", "matsch", "sumpf", "swamp"]
const BRIDGE_WORDS: Array[String] = ["bridge", "brücke", "steg", "jetty", "pier"]
## Words that only say "it is a way": what else the name says decides ("cobble road", "Kiesweg").
const WAY_WORDS: Array[String] = ["road", "roads", "path", "street", "track", "trail", "straße", "strasse", "weg", "wege", "pfad"]
const TEXTURE_CATEGORIES: Array[String] = ["terrain", "texture", "pattern", "path"]

static var rev := 0
static var _path := ""                   # the file _data was read from
static var _data: Dictionary = {}        # key -> what the GM changed
static var _files: Dictionary = {}       # key -> PackedStringArray of built-in step sounds
static var _tex_grounds: Dictionary = {} # texture key -> ground
static var _guesses: Dictionary = {}     # item id -> [signature, key]

# ================================================================ read

static func _file() -> String:
	return App.ws("library", FILE)


static func _sync() -> void:
	var p := _file()
	if p == _path:
		return
	_path = p
	_data = {}
	_guesses.clear()
	rev += 1
	var raw: Variant = Store.read_json_guarded(p, {})
	if Store.read_failed(p) and Store.has_backup(p):
		raw = Store.read_json(p + Store.LAST_GOOD, {})
	if raw is Dictionary and (raw as Dictionary).get("grounds") is Dictionary:
		var list: Dictionary = raw["grounds"]
		for k: Variant in list:
			if valid_key(str(k)) and list[k] is Dictionary and (_builtin(str(k)).size() > 0 or bool((list[k] as Dictionary).get("own", false))):
				_data[str(k)] = _clean(list[k], str(k))


## Read the file again (tests, a restored backup).
static func forget() -> void:
	_path = ""
	_files.clear()
	_tex_grounds.clear()


static func _builtin(key: String) -> Dictionary:
	for b in BUILTIN:
		if b["key"] == key:
			return b
	return {}


## a-z, 0-9, "-", "_"; at most 64 characters.
static func valid_key(key: String) -> bool:
	if key.is_empty() or key == NONE or key.length() > 64:
		return false
	for i in key.length():
		var c := key.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 45 or c == 95):
			return false
	return true


static func has(key: String) -> bool:
	_sync()
	return _data.has(key) or not _builtin(key).is_empty()


## The ground of a key (a copy), {} = unknown.
static func get_ground(key: String) -> Dictionary:
	_sync()
	var b := _builtin(key)
	var d: Dictionary = _data.get(key, {})
	if b.is_empty() and d.is_empty():
		return {}
	var label := str(d.get("name", b.get("label", "")))
	return {"key": key, "label": label, "name": I18n.t(label) if not d.has("name") else label, "icon": str(d.get("icon", b.get("icon", DEFAULT_ICON))),
		"color": Color(str(d.get("color", b.get("color", DEFAULT_COLOR)))), "own": b.is_empty(),
		"volume": float(d.get("volume", DEFAULT_VOLUME)), "steps": float(d.get("steps", DEFAULT_STEPS)),
		"off": (d.get("off", []) as Array).duplicate(), "sounds": (d.get("sounds", []) as Array).duplicate()}


## All grounds: the built-in ones in their order, then the own ones by name.
static func all() -> Array[Dictionary]:
	_sync()
	var out: Array[Dictionary] = []
	for b in BUILTIN:
		out.append(get_ground(b["key"]))
	var own: Array[Dictionary] = []
	for k: String in _data:
		if _builtin(k).is_empty():
			own.append(get_ground(k))
	own.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	out.append_array(own)
	return out


## Did the GM change this ground (or make it)?
static func is_changed(key: String) -> bool:
	_sync()
	return _data.has(key)


static func name_of(key: String) -> String:
	return str(get_ground(key).get("name", ""))

# ================================================================ change

static func _clean(raw: Dictionary, key: String) -> Dictionary:
	var out := {}
	if _builtin(key).is_empty():
		out["own"] = true
		out["name"] = str(raw.get("name", "")).strip_edges().left(MAX_NAME)
		if str(out["name"]).is_empty():
			out["name"] = I18n.t("Own ground")
	if raw.get("icon") is String and not str(raw["icon"]).is_empty():
		out["icon"] = str(raw["icon"]).left(40)
	if raw.get("color") is String and Color.html_is_valid(raw["color"]):
		out["color"] = str(raw["color"])
	if raw.has("volume"):
		out["volume"] = snappedf(clampf(Store.f(raw["volume"], DEFAULT_VOLUME), 0.0, 1.0), 0.01)
	if raw.has("steps"):
		out["steps"] = snappedf(clampf(Store.f(raw["steps"], DEFAULT_STEPS), STEPS_MIN, STEPS_MAX), 0.05)
	for k: String in ["off", "sounds"]:
		var list: Array = []
		for v: Variant in raw[k] if raw.get(k) is Array else []:
			if v is String and not str(v).is_empty() and not list.has(v) and list.size() < MAX_SOUNDS:
				list.append(v)
		if not list.is_empty():
			out[k] = list
	return out


## Change some values: volume, steps, off, sounds, icon, color (Color or html); name only for own grounds. false = unknown
## ground or not saved.
static func change(key: String, values: Dictionary) -> bool:
	if not has(key):
		return false
	var d: Dictionary = (_data.get(key, {}) as Dictionary).duplicate(true)
	for k: String in values:
		d[k] = "#" + (values[k] as Color).to_html(false) if values[k] is Color else values[k]
	return _put(key, _clean(d, key))


## A new own ground; returns its key ("" = not made).
static func create(name: String, values: Dictionary = {}) -> String:
	_sync()
	if name.strip_edges().is_empty() or _data.values().filter(func(d: Dictionary) -> bool: return bool(d.get("own", false))).size() >= MAX_OWN:
		return ""
	var d := values.duplicate(true)
	if d.get("color") is Color:
		d["color"] = "#" + (d["color"] as Color).to_html(false)
	d["name"] = name
	var key := "own-" + Store.new_id()
	return key if _put(key, _clean(d, key)) else ""


## Delete an own ground. Pictures and textures that name it keep the key: silent, shown with the name they remember.
static func remove(key: String) -> bool:
	_sync()
	if not _data.has(key) or not _builtin(key).is_empty():
		return false
	return _put(key, {})


## A built-in ground as delivered.
static func reset(key: String) -> bool:
	_sync()
	return _data.has(key) and not _builtin(key).is_empty() and _put(key, {})


static func _put(key: String, d: Dictionary) -> bool:
	var next := _data.duplicate()
	if d.is_empty():
		next.erase(key)
	else:
		next[key] = d
	Store.ensure_dir(_path.get_base_dir())
	if not Store.write_json_guarded(_path, {"v": 1, "grounds": next}):
		return false
	_data = next
	rev += 1
	return true

# ================================================================ sounds

## All built-in step sounds of a ground (res:// paths), also those switched off.
static func step_files(key: String) -> PackedStringArray:
	if not _files.has(key):
		var out := PackedStringArray()
		if not _builtin(key).is_empty():
			out = AppAssets.files(AppAssets.at(STEP_DIR).path_join(key), AppAssets.AUDIO)
		_files[key] = out
	return _files[key]


## Refs of the step sounds that count: built-in files not switched off, then library sounds that still exist.
static func sounds_of(key: String) -> PackedStringArray:
	_sync()
	var d: Dictionary = _data.get(key, {})
	var off: Array = d.get("off", [])
	var out := PackedStringArray()
	for f in step_files(key):
		if not off.has(f.get_file()):
			out.append(f)
	for id: String in d.get("sounds", []):
		if str(Library.get_item(id).get("kind", "")) == "sound":
			out.append("lib:" + id)
	return out


## false = "No sounds yet".
static func has_sounds(key: String) -> bool:
	return not sounds_of(key).is_empty()


## Are there step sounds at all, also ones that are switched off?
static func knows_sounds(key: String) -> bool:
	return has_sounds(key) or not step_files(key).is_empty()


## cb.call(AudioStream or null); built-in files at once, library sounds when they are read.
static func load_sound(ref: String, cb: Callable) -> void:
	if ref.begins_with("lib:"):
		Library.request_audio(ref.trim_prefix("lib:"), cb)
	else:
		cb.call(AppAssets.audio(ref))

# ================================================================ textures

static func is_texture(item: Dictionary) -> bool:
	return str(item.get("kind", "")) == "image" and TEXTURE_CATEGORIES.has(str(item.get("category", "")))


## Ground of a library picture used as a floor: {"key" ("" = none), "guess": bool}.
static func texture_ground(item: Dictionary) -> Dictionary:
	var meta: Variant = item.get("meta")
	var set_key := str((meta as Dictionary).get("ground", "")) if meta is Dictionary else ""
	if set_key == NONE:
		return {"key": "", "guess": false}
	if valid_key(set_key):
		return {"key": set_key, "guess": false}
	return {"key": guess(item), "guess": true}


## The GM's choice: a key, NONE = no ground, "" = the guess again.
static func set_texture_ground(id: String, key: String) -> void:
	var item := Library.get_item(id)
	if item.is_empty() or not (key.is_empty() or key == NONE or has(key)):
		return
	if not (item.get("meta") is Dictionary):
		item["meta"] = {}
	var meta: Dictionary = item["meta"]
	if str(meta.get("ground", "")) == key:
		return
	if key.is_empty():
		meta.erase("ground")
	else:
		meta["ground"] = key
	Library.save_item(item)


## What name, tags and own folder say about a surface ("" = nothing).
static func guess(item: Dictionary) -> String:
	if not is_texture(item):
		return ""
	var id := str(item.get("id", ""))
	var folder := Library.folders.path_text(Library.folders.folder_of(id))
	var sig := hash([item.get("name"), item.get("tags"), item.get("category"), item.get("file"), folder])
	var c: Array = _guesses.get(id, [])
	if c.is_empty() or c[0] != sig:
		c = [sig, guess_from(str(item.get("name", "")), item.get("tags", []) if item.get("tags") is Array else [], folder, str(item.get("file", "")))]
		_guesses[id] = c
	return c[1]


static func guess_from(name: String, tags: Array = [], folder: String = "", file: String = "") -> String:
	var words := LibFolderSuggest.words_of(name)
	var more: Array = tags.duplicate()
	if not folder.is_empty():
		more.append(folder)
	var hit := LibFolderSuggest.key_for("surface", {"id": "", "name": name, "tags": more, "file": file})
	if hit == "roads":
		# what the way is made of
		var left := PackedStringArray()
		var bridge := false
		for w in words:
			var way := w
			for x in WAY_WORDS + BRIDGE_WORDS:
				if w.begins_with(x) or w.ends_with(x):
					way = w.trim_prefix(x) if w.begins_with(x) else w.trim_suffix(x)
					bridge = bridge or BRIDGE_WORDS.has(x)
					break
			if way.length() > 1:
				left.append(way)
		var of := LibFolderSuggest.key_for("surface", {"id": "", "name": " ".join(left), "tags": more, "file": file})
		if of.is_empty() or of == "roads":
			return "wood" if bridge else "earth"
		hit = of
	elif hit == "tiles":
		# "tile_04" with the tag "wood": what it is made of counts
		var of := LibFolderSuggest.key_for("surface", {"id": "", "name": "", "tags": more, "file": file})
		hit = of if not of in ["", "roads"] else hit
	var key := str(SURFACES.get(hit, ""))
	if key == "earth":
		for w in words:
			for m in MUD_WORDS:
				if w.begins_with(m) or w.ends_with(m):
					return "mud"
	return key


## Ground of a drawn surface {asset_id, builtin} (terrain slot, cave floor, shape, path); "" = none.
static func of_source(src: Dictionary) -> String:
	var id := str(src.get("asset_id", ""))
	if not id.is_empty() and MapAssets.kind(id) == "image":
		return str(texture_ground(Library.get_item(id))["key"])
	return _of_builtin(str(src.get("builtin", "")))


static func _of_builtin(key: String) -> String:
	if not _tex_grounds.has(key):
		var own := MapTextures.ground(key)
		if not own.is_empty() and has(own):
			return own                       # not kept: an own ground can go
		var out := str(TEXTURES.get(key, ""))
		if out.is_empty() and key.get_slice("/", 0) in ["terrain", "pattern", "path"] and MapTextures.has_builtin(key):
			out = guess_from(key.get_file().replace("_", " ").replace("-", " "), [MapTextures.label(key)])
		_tex_grounds[key] = out
	return _tex_grounds[key]

# ================================================================ tables (a ground mask names its grounds by number)

## Highest number in a ground mask (ZoneOps keeps the "unsure" flag in bit 7).
const TABLE_MAX := 127

## A clean table [{"id": 1 … TABLE_MAX, "key"} + own grounds: "name", "icon", "color"], numbers and keys once each.
static func clean_table(raw: Variant) -> Array:
	var out: Array = []
	var ids := {}
	var keys := {}
	for v: Variant in raw if raw is Array else []:
		if not (v is Dictionary):
			continue
		var id := Store.i((v as Dictionary).get("id", 0))
		var key := str((v as Dictionary).get("key", ""))
		if id < 1 or id > TABLE_MAX or ids.has(id) or keys.has(key) or not valid_key(key):
			continue
		ids[id] = true
		keys[key] = true
		out.append(_row(id, key, v))
	return out


static func _row(id: int, key: String, seen: Dictionary = {}) -> Dictionary:
	var row := {"id": id, "key": key}
	if _builtin(key).is_empty():
		var g := get_ground(key)
		var c: Dictionary = _clean(seen, key)
		row["name"] = str(g.get("name", c["name"]))
		row["icon"] = str(g.get("icon", c.get("icon", DEFAULT_ICON)))
		row["color"] = "#" + (g["color"] as Color).to_html(false) if not g.is_empty() else str(c.get("color", DEFAULT_COLOR))
	return row


## Number of a ground in a table; a new row is added to it. 0 = no room or no such ground.
static func number_in(table: Array, key: String) -> int:
	var used := {}
	for r: Dictionary in table:
		if r["key"] == key:
			return int(r["id"])
		used[int(r["id"])] = true
	if not has(key):
		return 0
	for n in range(1, TABLE_MAX + 1):
		if not used.has(n):
			table.append(_row(n, key))
			return n
	return 0


static func key_in(table: Array, number: int) -> String:
	for r: Dictionary in table:
		if int(r["id"]) == number:
			return str(r["key"])
	return ""


## How a table row is shown: the ground, else (deleted, foreign) what the row remembers. {key, name, icon, color, known}
static func shown(row: Dictionary) -> Dictionary:
	var g := get_ground(str(row.get("key", "")))
	if not g.is_empty():
		return {"key": g["key"], "name": g["name"], "icon": g["icon"], "color": g["color"], "known": true}
	return {"key": str(row.get("key", "")), "name": str(row.get("name", I18n.t("Own ground"))), "icon": str(row.get("icon", DEFAULT_ICON)),
		"color": Color(str(row.get("color", DEFAULT_COLOR))), "known": false}


## The own grounds named anywhere in a document (the ground of a map or level: "environment" → "ground"), as {key: true}.
static func own_in(v: Variant, out: Dictionary = {}) -> Dictionary:
	if v is Dictionary:
		var env: Variant = (v as Dictionary).get("environment")
		if env is Dictionary and str((env as Dictionary).get("ground", "")).begins_with("own-"):
			out[str(env["ground"])] = true
	if v is Dictionary or v is Array:
		for x: Variant in (v as Dictionary).values() if v is Dictionary else v:
			if x is Dictionary or x is Array:
				own_in(x, out)
	return out


## A row for number `id`, as in a table; seen: what is known of a ground that does not exist here.
static func row_of(id: int, key: String, seen: Dictionary = {}) -> Dictionary:
	return _row(id, key, seen)


## Own grounds of a package that do not exist here are made (without sounds). Returns how many.
static func adopt(table: Array) -> int:
	var n := 0
	for r: Dictionary in clean_table(table):
		var key := str(r["key"])
		if has(key) or not key.begins_with("own-") or _data.size() >= MAX_OWN + BUILTIN.size():
			continue
		if _put(key, _clean(r, key)):
			n += 1
	return n
