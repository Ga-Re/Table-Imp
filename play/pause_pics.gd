class_name PausePics
extends RefCounted
## The pictures of the pause screen: which there are, which may come and what goes with them (the setting "play_pause").
##
## Pictures come from the picture style in use (ArtPacks area "breaks") and from the Library ("own"). Each belongs to one of
## GROUPS. By default a pause takes one of them at random (mode "random"); "fixed" always takes the same, "none" the design's
## backdrop. What a picture brings along – what flies through the air, what is heard – comes from its style (style.json
## "breaks"), else from its group; the GM's own word ("over") counts more.
##
## A world can have its own choice (PICK keys): world.settings.pause. How it looks and sounds is the same everywhere.
## world arguments as in ArtPacks: "" = the world that is open, "-" = none.

const SETTING := "play_pause"
const WORLD_KEY := "pause"
const PICK := ["mode", "picture", "off", "own"]
const STANDARD := {"mode": "random", "picture": "", "off": [], "own": [],
	"clock": "corner", "motion": true, "air": true, "sound": true, "volume": 0.5, "music": 0.3, "over": {}}
const MODES := [["random", "At random"], ["fixed", "Always the same##pause"], ["none", "Without a picture"]]
const CLOCKS := [["corner", "Corner"], ["strip", "Strip"], ["centre", "Middle##pause"]]
## [key, English label, icon, sound, air] – the last two for pictures that say nothing about it
const GROUPS := [["rest", "Rest", "tent", "fire", "dust"], ["victory", "After the fight", "swords", "birds", "dust"],
	["indoors", "Indoors##pause", "house", "fire", "dust"], ["travel", "On the road", "route", "wind", ""]]
const AIRS := [["sparks", "Sparks"], ["snow", "Snow##pause"], ["rain", "Rain##pause"], ["dust", "Dust in the light"], ["", "Nothing##pause"]]
## key: [file below assets/sounds, English label]
const SOUNDS := {"fire": ["breaks/fire", "Fire##sound"], "stream": ["ambience/birds_and_water", "Brook##sound"], "water": ["breaks/water", "Bubbling water"],
	"waves": ["breaks/waves", "Waves##sound"], "rain": ["ambience/night_rain", "Rain##pause"], "wind": ["weather/wind0", "Wind##sound"], "birds": ["ambience/outside", "Birds##sound"],
	"night": ["breaks/night", "Crickets at night"], "cave": ["breaks/cave", "Drops in a cave"]}


class Hub extends RefCounted:
	signal changed


static var _hub: Hub


static func hub() -> Hub:
	if _hub == null:
		_hub = Hub.new()
	return _hub

# ================================================================ settings

static func _stored() -> Dictionary:
	var v: Variant = App.get_setting(SETTING, null)
	if v is Dictionary:
		return v
	return {}


## Before 31 Dec 2026 there was one picture for all pauses, kept with the display's settings: it stays the one.
static func migrate() -> void:
	var old: Variant = App.get_setting("play_tv", {})
	var id := str((old as Dictionary).get("ready_image", "")) if old is Dictionary else ""
	if id.is_empty():
		return
	(old as Dictionary).erase("ready_image")
	App.set_setting("play_tv", old)
	if _stored().is_empty():
		App.set_setting(SETTING, {"mode": "fixed", "picture": id, "own": [{"id": id, "group": "rest"}]})


## A value of the setting; what cannot be right is the standard.
static func value(key: String) -> Variant:
	return _clean(key, _stored().get(key))


static func _clean(key: String, v: Variant) -> Variant:
	var std: Variant = STANDARD[key]
	if key in ["volume", "music"]:
		return clampf(Store.f(v, std), 0.0, 1.0)
	if v == null or typeof(v) != typeof(std):
		return std.duplicate() if std is Array or std is Dictionary else std
	if (key == "mode" and not MODES.any(func(m: Array) -> bool: return m[0] == v)) or (key == "clock" and not CLOCKS.any(func(m: Array) -> bool: return m[0] == v)):
		return std
	return v


static func put(key: String, v: Variant) -> void:
	var d := _stored().duplicate(true)
	d[key] = v
	App.set_setting(SETTING, d)
	hub().changed.emit()


static func _world(world: String) -> String:
	return Conditions.active_world if world.is_empty() else ("" if world == "-" else world)


## Does this world choose for itself?
static func has_own(world: String) -> bool:
	return not _world_pick(world).is_empty()


static func _world_pick(world: String) -> Dictionary:
	var id := _world(world)
	var w := Wiki.get_world(id) if not id.is_empty() else {}
	var v: Variant = (w["settings"] as Dictionary).get(WORLD_KEY) if not w.is_empty() else null
	return v if v is Dictionary else {}


## The choice in force: {mode, picture, off, own}.
static func pick(world := "") -> Dictionary:
	var mine := _world_pick(world)
	var out := {}
	for k: String in PICK:
		out[k] = _clean(k, mine.get(k)) if not mine.is_empty() else value(k)
	return out


## Writes the choice: for one world (its id), or everywhere (""). {} for a world = as everywhere again.
static func set_pick(d: Dictionary, world: String) -> void:
	if world.is_empty():
		var all := _stored().duplicate(true)
		all.merge(d, true)
		App.set_setting(SETTING, all)
	else:
		var w := Wiki.get_world(world)
		if w.is_empty():
			return
		if d.is_empty():
			(w["settings"] as Dictionary).erase(WORLD_KEY)
		else:
			w["settings"][WORLD_KEY] = d.duplicate(true)
		Wiki.save_world(w)
	hub().changed.emit()

# ================================================================ pictures

## How a picture is remembered: the same motif of another style counts as the same.
static func key_of(id: String) -> String:
	return "breaks/" + id.get_file().get_basename() if ArtPacks.is_art(id) else id


static func _group(g: Variant) -> String:
	return str(g) if GROUPS.any(func(e: Array) -> bool: return e[0] == str(g)) else str(GROUPS[0][0])


static func group_row(g: String) -> Array:
	for e: Array in GROUPS:
		if e[0] == g:
			return e
	return GROUPS[0]


## Every picture there is: {id, key, group, title, own, on}, in the order of the groups; own ones first.
static func pictures(world := "") -> Array[Dictionary]:
	var p := pick(world)
	var off: Array = p["off"]
	var all: Array[Dictionary] = []
	for e: Variant in p["own"]:
		if e is Dictionary and Library.has_item(str(e.get("id", ""))):
			var id := str(e["id"])
			all.append({"id": id, "key": id, "group": _group(e.get("group")), "title": ArtPacks.picture_title(id) if ArtPacks.is_art(id) else str(Library.get_item(id).get("name", "")), "own": true, "on": not off.has(id)})
	for id in ArtPacks.breaks("-" if world == "-" else _world(world)):
		all.append({"id": id, "key": key_of(id), "group": _group(ArtPacks.break_info(id).get("group")), "title": ArtPacks.picture_title(id), "own": false, "on": not off.has(key_of(id))})
	var out: Array[Dictionary] = []
	for g: Array in GROUPS:
		out.append_array(all.filter(func(e: Dictionary) -> bool: return e["group"] == g[0]))
	return out


## The picture for the next pause; avoid: keys that came lately (newest last). "" = the design's backdrop.
static func draw(world := "", avoid: Array = []) -> String:
	var p := pick(world)
	if p["mode"] == "none":
		return ""
	if p["mode"] == "fixed" and Library.has_item(str(p["picture"])):
		return str(p["picture"])
	return another(world, avoid)


## Any picture that may come, none of `avoid` while there are others.
static func another(world := "", avoid: Array = []) -> String:
	var list := pictures(world).filter(func(e: Dictionary) -> bool: return bool(e["on"]))
	if list.is_empty():
		return ""
	# at most half of them wait: otherwise few pictures would always come in the same order
	var wait := avoid.slice(maxi(0, avoid.size() - list.size() / 2))
	var last := str(avoid.back()) if not avoid.is_empty() and list.size() > 1 else ""
	var free := list.filter(func(e: Dictionary) -> bool: return not wait.has(e["key"]) and e["key"] != last)
	return str((free if not free.is_empty() else list).pick_random()["id"])


static func title(id: String) -> String:
	if id.is_empty():
		return ""
	return ArtPacks.picture_title(id) if ArtPacks.is_art(id) else str(Library.get_item(id).get("name", ""))


static func group_of(id: String, world := "") -> String:
	for e in pictures(world):
		if e["id"] == id:
			return e["group"]
	return _group(ArtPacks.break_info(id).get("group")) if ArtPacks.is_art(id) else str(GROUPS[0][0])


static func _word(id: String, what: String) -> Variant:
	var o: Variant = (value("over") as Dictionary).get(key_of(id))
	return (o as Dictionary).get(what) if o is Dictionary else null


## What the GM set for this picture, null = as it comes.
static func own_word(id: String, what: String) -> Variant:
	return _word(id, what)


static func set_word(id: String, what: String, v: Variant) -> void:
	var over: Dictionary = (value("over") as Dictionary).duplicate(true)
	var o: Dictionary = over.get(key_of(id), {})
	if v == null:
		o.erase(what)
	else:
		o[what] = v
	if o.is_empty():
		over.erase(key_of(id))
	else:
		over[key_of(id)] = o
	put("over", over)


## What a picture brings by itself: "air" or "sound".
static func standard(id: String, what: String) -> String:
	var info := ArtPacks.break_info(id) if ArtPacks.is_art(id) else {}
	return str(info[what]) if info.has(what) else str(group_row(group_of(id))[4 if what == "air" else 3])


## What flies through the air: a key of AIRS.
static func air_of(id: String) -> String:
	if id.is_empty() or not bool(value("air")):
		return ""
	var v: Variant = _word(id, "air")
	return str(v) if v != null else standard(id, "air")


## What is heard: a key of SOUNDS, the id of a sound of the Library, "" = nothing.
static func sound_of(id: String) -> String:
	if id.is_empty():
		return ""
	var v: Variant = _word(id, "sound")
	var s := str(v) if v != null else standard(id, "sound")
	return s if SOUNDS.has(s) or Library.has_item(s) else ""


static func sound_title(s: String) -> String:
	if s.is_empty():
		return I18n.t("No sound")
	return I18n.t(str(SOUNDS[s][1])) if SOUNDS.has(s) else str(Library.get_item(s).get("name", ""))


static func stream(s: String) -> AudioStream:
	var a: AudioStream = null
	if SOUNDS.has(s):
		for ext: String in AppAssets.AUDIO:
			var path := AppAssets.at("sounds/%s.%s" % [SOUNDS[s][0], ext])
			if not AppAssets.real(path).is_empty():
				a = AppAssets.audio(path)
				break
	elif Library.has_item(s):
		a = Library.get_audio(s)
	return WeatherAudio.looped(a) if a != null else null
