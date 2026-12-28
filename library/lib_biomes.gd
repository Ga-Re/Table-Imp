class_name LibBiomes
extends RefCounted
## Workspace palettes reference the library; generated maps get their own copy.
const GROUND := [["grass", "dirt", "stone", "mud"], ["snow", "rock", "stone", "dirt"],
	["sand", "dirt", "rock", "stone"], ["dirt", "grass", "mud", "stone"]]
const ROLES := ["ground", "road", "brush_a", "brush_b", "floor", "wall", "rock", "water"]
const DEFAULTS := {"floor": "stone_tiles", "wall": "stone_wall", "rock": "rock", "water": ""}


static func styles() -> Array:
	return [I18n.t("Forest"), I18n.t("Snow"), I18n.t("Desert"), I18n.t("Autumn")]


static func role_names() -> Array:
	return [I18n.t("Ground"), I18n.t("Road"), I18n.t("Brush 3"), I18n.t("Brush 4"),
		I18n.t("Dungeon floor"), I18n.t("Masonry"), I18n.t("Rock walls"), I18n.t("Water")]


static func make() -> Dictionary:
	return {"id": Store.new_id(), "name": "", "style": 0, "sources": {}, "variants": []}


static func source(biome: Dictionary, role: String, fallback: String = "") -> Dictionary:
	var src: Dictionary = biome.get("sources", {}).get(role, {})
	if fallback.is_empty():
		var style := clampi(Store.i(biome.get("style")), 0, GROUND.size() - 1)
		fallback = DEFAULTS[role] if DEFAULTS.has(role) else GROUND[style][ROLES.find(role)]
	var key := str(src.get("builtin", ""))
	var id := str(src.get("asset_id", ""))
	if not id.is_empty() and not FileAccess.file_exists(Library.file_path(id)):
		id = ""
	return Model.terrain_slot(key if MapTextures.has_builtin(key) else fallback, id)


static func _path() -> String:
	return App.ws("library", "biomes.json")


static func _read() -> Dictionary:
	var data: Variant = Store.read_json_guarded(_path(), {})
	if not data is Dictionary or Store.read_failed(_path()):
		return {"error": true}
	for id: Variant in data:
		var b: Variant = data[id]
		if not b is Dictionary or b.get("id") != id or not b.get("name") is String or not b.get("sources") is Dictionary:
			return {"error": true}
		if not b.get("variants", []) is Array or not b.get("members", []) is Array:
			return {"error": true}
		for src: Variant in b.sources.values():
			if not src is Dictionary:
				return {"error": true}
	return data


static func list_all() -> Array:
	var data := _read()
	if data.has("error"):
		return []
	var entries := data.values()
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.name.naturalnocasecmp_to(b.name) < 0)
	return entries


static func save(biome: Dictionary) -> bool:
	var data := _read()
	if data.has("error") or biome.name.strip_edges().is_empty():
		return false
	data[biome.id] = biome
	return _write(data)


static func remove(id: String) -> bool:
	var data := _read()
	return not data.has("error") and data.erase(id) and _write(data)


## A texture may belong to any number of biomes, without moving the library file.
static func subset(biome: Dictionary) -> Dictionary:
	var builtins := []
	var ids: Array = biome.get("variants", []).duplicate()
	for role: String in ROLES:
		if role == "water" and not biome.sources.has(role):
			continue
		var src := source(biome, role)
		if src.asset_id.is_empty():
			builtins.append(src.builtin)
		elif not ids.has(src.asset_id):
			ids.append(src.asset_id)
	return {"ids": ids, "builtins": builtins}


static func _write(data: Dictionary) -> bool:
	if not Store.write_json_guarded(_path(), data):
		return false
	Library.organizer.changed.emit("biomes")
	return true
