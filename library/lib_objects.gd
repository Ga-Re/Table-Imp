class_name LibObjects
extends RefCounted
## The standard map objects: assets/objects/<group>/<id>_<n>.webp, four designs each, listed in assets/objects/objects.json:
##   {"id", "group", "en", "de", "ppc" (pixels per cell), "tags" [English], "random" (mixed placement makes sense),
##    "names" [[en, de]] (what the four designs are called, else they are numbered), "states" ["off"] | ["open", "broken", "burnt"],
##    "flames" for each design where it burns [[x, y]], shares of the picture's width from its middle: MapFlame burns there}
## A state is a further picture <id>_<n>_<state>.webp: "off" = the fire is out (cut like the burning one, so that they cover each
## other), the others are what can happen to a box.
##
## LibStarter copies them into the workspace (collection "starter") under fixed ids: item_id("oak", 2) = "starter-obj-oak-2".
## Afterwards finish() puts the designs into groups (LibOrganizer) and makes the ready objects with light, sound and flames.

const FOLDER := "objects"
## These had a picture before; their ids stay.
const OLD := {"walltorch_1": "starter-img-fackel", "campfire_1": "starter-img-lagerfeuer", "candle_1": "starter-img-kerze",
	"barrel_1": "starter-img-fass", "crate_1": "starter-img-kiste"}
const STATE_NAMES := {"open": "Open##state", "broken": "Destroyed", "burnt": "Burnt", "off": "Extinguished"}
## Objects with fire -> [template of AssetDoc, id of the first ready object]
const FIRES := {"walltorch": ["torch", "starter-asset-fackel"], "campfire": ["campfire", "starter-asset-lagerfeuer"], "candle": ["candle", "starter-asset-kerze"],
	"candelabra": ["candelabra", ""], "brazier": ["brazier", ""], "lantern": ["lantern", ""], "lamp": ["street_lamp", ""], "fireplace": ["fireplace", ""],
	"stove": ["stove", ""], "forge": ["forge", ""]}
const DESIGNS := 4

static var _list: Array = []


static func list() -> Array:
	if _list.is_empty():
		var raw: Variant = AppAssets.data(AppAssets.at(FOLDER).path_join("objects.json")).get("objects", [])
		_list = (raw as Array) if raw is Array else []
	return _list


static func find(id: String) -> Dictionary:
	for e: Dictionary in list():
		if str(e["id"]) == id:
			return e
	return {}


static func file(e: Dictionary, n: int, state := "") -> String:
	return AppAssets.at(FOLDER).path_join("%s/%s_%d%s.webp" % [e["group"], e["id"], n, "_" + state if not state.is_empty() else ""])


static func item_id(id: String, n: int, state := "") -> String:
	var key := "%s_%d" % [id, n]
	if state.is_empty() and OLD.has(key):
		return OLD[key]
	return "starter-obj-%s-%d%s" % [id, n, "-" + state if not state.is_empty() else ""]


static func ready_id(id: String, n: int) -> String:
	var old := str(FIRES[id][1])
	return old if n == 1 and not old.is_empty() else "starter-asset-%s-%d" % [id, n]


static func _word(e: Dictionary) -> String:
	return str(e.get(I18n.language, e.get("en", "")))


## "Oak 2", "Cauldron: Stew"
static func title(e: Dictionary, n: int) -> String:
	return "%s: %s" % [_word(e), design(e, n)] if e.has("names") else "%s %d" % [_word(e), n]


static func design(e: Dictionary, n: int) -> String:
	if not e.has("names"):
		return str(n)
	var pair: Array = e["names"][n - 1]
	return str(pair[1 if I18n.language == "de" else 0])


## Everything to copy into a workspace: [{id, name, tags, src, rel, ppc}]. Any thread.
static func pictures() -> Array:
	var out: Array = []
	for e: Dictionary in list():
		var tags: Array = ["Starter"]
		for t: String in e.get("tags", []):
			tags.append(LibImport.T(t))
		for n in range(1, DESIGNS + 1):
			for state: String in [""] + (e.get("states", []) as Array):
				var src := file(e, n, state)
				var name := title(e, n)
				if not state.is_empty():
					name += " · " + LibImport.T(str(STATE_NAMES[state]))
				out.append({"id": item_id(str(e["id"]), n, state), "name": name, "tags": tags, "src": src,
					"rel": "objects/%s/%s" % [e["group"], src.get_file()], "ppc": Store.f(e.get("ppc"), Model.ASSET_PPC)})
	return out


## Where the flames of a design burn, cells from the middle of the picture.
static func flames(id: String, n: int) -> PackedVector2Array:
	var all: Array = find(id).get("flames", [])
	var out := PackedVector2Array()
	if n <= all.size():
		var width := cells(item_id(id, n))
		for p in Store.points(all[n - 1]):
			out.append((p * width).snappedf(0.001))
	return out


## The picture of the burning object for the one whose fire is out; any other id stays as it is.
static func lit(id: String) -> String:
	for e: Dictionary in list() if id.begins_with("starter-obj-") and id.ends_with("-off") else []:
		for n in range(1, DESIGNS + 1):
			if id == item_id(str(e["id"]), n, "off"):
				return item_id(str(e["id"]), n)
	return id


## Width of an object in cells, from its library item.
static func cells(item: String) -> float:
	var meta: Dictionary = Library.get_item(item).get("meta", {})
	var ppc := Store.f(meta.get("ppc"))
	return snappedf(Store.f(meta.get("w")) / ppc, 0.01) if ppc > 0.0 else 1.0


## After the pictures are in the library (main thread): the ready objects and the groups that are not there yet.
static func finish() -> void:
	var groups := {}
	for e: Dictionary in list():
		var id := str(e["id"])
		var states: Array = e.get("states", [])
		var fire := FIRES.has(id)
		if fire:
			var members: Array = []
			for n in range(1, DESIGNS + 1):
				_make_ready(e, n)
				members.append([ready_id(id, n), design(e, n)])
			_group(groups, "starter-ready-" + id, _word(e), members)
		if states.is_empty() or fire:
			var members: Array = []
			for state: String in [""] + states:
				for n in range(1, DESIGNS + 1):
					members.append([item_id(id, n, state), design(e, n) + (" · " + I18n.t(str(STATE_NAMES[state])) if not state.is_empty() else "")])
			_group(groups, "starter-group-" + id, _word(e), members, bool(e.get("random", false)))
		else:
			for n in range(1, DESIGNS + 1):
				var members: Array = [[item_id(id, n), I18n.t("Closed")]]
				for state: String in states:
					members.append([item_id(id, n, state), I18n.t(str(STATE_NAMES[state]))])
				_group(groups, "starter-group-%s-%d" % [id, n], title(e, n), members)
	Library.organizer.add_groups(groups)


static func _group(out: Dictionary, gid: String, name: String, members: Array, random := false) -> void:
	var items: Array = []
	for m: Array in members:
		if Library.has_item(m[0]) and Library.organizer.group(m[0]).is_empty():
			items.append({"id": m[0], "name": m[1]})
	if items.size() > 1:
		out[gid] = {"id": gid, "name": name, "cover": items[0]["id"], "random": random, "items": items}


static func _make_ready(e: Dictionary, n: int) -> void:
	var id := ready_id(str(e["id"]), n)
	var doc := AssetDoc.build_template(str(FIRES[e["id"]][0]), Callable(), Callable(), n)
	if not Library.has_item(id):
		doc["name"] = title(e, n)
		var tags: Array = ["Starter"]
		for t: String in e.get("tags", []):
			tags.append(I18n.t(t))
		Library.create_item("composite", title(e, n), {"id": id, "collection": LibStarter.COL, "tags": tags, "doc": doc, "source": LibStarter.source()})
		return
	# one from before the new pictures: renewed as long as nobody changed it
	var old := Library.load_doc(id)
	var parts: Array = old.get("components", []) if old.get("components") is Array else []
	if n == 1 and (old.get("switches", []) as Array).is_empty() and parts.size() in [2, 4] and parts.all(func(c: Variant) -> bool: return c is Dictionary and str(c.get("type", "")) in ["sprite", "light", "sound", "particles"]):
		doc["name"] = old.get("name", doc["name"])
		Library.save_doc(id, doc)
