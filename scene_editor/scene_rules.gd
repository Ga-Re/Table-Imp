class_name SceneRules
extends RefCounted
## The states-only rule of a scene (scene editor, user decision 2): the map lies under the scene as a FIXED base. A scene
## may change map items only as STATES (doors, lights, sound sources, areas revealed, roofs hidden, object switches,
## environment / fog at the start) and may ADD its own things (tokens, objects, lights, sound sources, areas, note pins).
## It never moves, reshapes or removes map items and never paints terrain. Pure, static, headless-safe.
##
## Applied wherever a scene overlay is written: the scene editor's save path, Play's "Keep in this scene"
## (PlaySceneKeep) and the one-time SceneMigration. The overlay format itself (MapOverlay) is unchanged.
##
##   SceneRules.filter_overlay(ov) -> {overlay, dropped: {change, remove, order, add, sections, shared, rasters, total}}
##   SceneRules.allowed(base, edited, opts) -> {doc, overlay, dropped}   # diff + filter + apply (what the scene shows)
##   SceneRules.state_fields(kind) / is_state_field(kind, field) / can_add(key_or_kind)
##   SceneRules.can_edit(kind, origin, field) / can_move(kind, origin) / can_delete(kind, origin)
##   SceneRules.room_groups(level_data) / is_room_region(region, groups) / free_regions(level_data)   # room areas
##   SceneRules.scene_content(level_data) -> {tokens, regions} / scene_content_count(doc)            # what scenes own
##
## ROOM AREAS ARE MAP CONTENT (package F1): an area (region) that shares its non-empty `group` with at least one wall of
## the same level was made by the room / building tools (EdRooms) — it belongs to the map like its walls; a scene may
## only change its `revealed` state. Only FREE areas (no such wall group) and tokens are scene content (SceneMigration
## moves only those, the map editor's hint counts only those).

## Fields of MAP items a scene may change, per item kind (MapView kinds). Everything else of a map item is fixed.
const STATE_FIELDS := {
	"wall": ["door_state"],
	"light": ["enabled", "anim_off"],
	"sound": ["enabled"],
	"region": ["revealed"],
	"roof": ["hidden"],
	"object": ["switches"],
}
## Per-level arrays (MapLevels.LEVEL_KEYS) a scene may add its own items to.
const ADD_KINDS: Array[String] = ["tokens", "objects", "lights", "sounds", "regions", "notes"]
## Per-level dictionaries (overlay `sections`) a scene may change.
const SECTIONS: Array[String] = ["environment"]
## Document-wide dictionaries (overlay `shared`) a scene may change: the fog settings.
const SHARED: Array[String] = ["fog"]
## Keys of the dropped-counts dictionary.
const DROP_KEYS: Array[String] = ["change", "remove", "order", "add", "sections", "shared", "rasters"]


## The state fields of a kind ([] = no field of such a map item may change in a scene).
static func state_fields(kind: String) -> Array:
	return (STATE_FIELDS.get(kind, []) as Array).duplicate()


static func is_state_field(kind: String, field: String) -> bool:
	return (STATE_FIELDS.get(kind, []) as Array).has(field)


## May a scene add its own items of this array key ("tokens") or kind ("token")?
static func can_add(key_or_kind: String) -> bool:
	if ADD_KINDS.has(key_or_kind):
		return true
	return ADD_KINDS.has(MapOverlay.key_of(key_or_kind))


## May a scene change `field` of an item of `kind` whose origin is `origin` ("scene" = the scene's own item, "map" /
## "changed" = an item of the map file, see MapOverlay.origin / EdScene.origin)?
static func can_edit(kind: String, origin: String, field: String) -> bool:
	if origin == "scene":
		return can_add(kind)
	return is_state_field(kind, field)


## Move / rotate / resize: only the scene's own items.
static func can_move(kind: String, origin: String) -> bool:
	return origin == "scene" and can_add(kind)


## Delete: only the scene's own items (a map item stays; its state may change).
static func can_delete(kind: String, origin: String) -> bool:
	return origin == "scene" and can_add(kind)

# ================================================================ room areas (map content) vs. scene content

## The wall groups of one level's content (a dictionary holding that level's `walls`, e.g. MapLevels.data_of or a raw
## level holder): {group: true}. Only non-empty groups count.
static func room_groups(level_data: Dictionary) -> Dictionary:
	var out := {}
	for w: Variant in (level_data.get("walls", []) if level_data.get("walls") is Array else []):
		if w is Dictionary:
			var g := str((w as Dictionary).get("group", ""))
			if not g.is_empty():
				out[g] = true
	return out


## Is the area part of a room / building of the map (its non-empty group is shared with a wall of the same level;
## `groups` = room_groups() of that level)?
static func is_room_region(region: Dictionary, groups: Dictionary) -> bool:
	var g := str(region.get("group", ""))
	return not g.is_empty() and groups.has(g)


## The free areas of one level (no room / building wall shares their group) — scene content when a map file holds them.
static func free_regions(level_data: Dictionary) -> Array:
	var groups := room_groups(level_data)
	var out: Array = []
	for r: Variant in (level_data.get("regions", []) if level_data.get("regions") is Array else []):
		if r is Dictionary and not is_room_region(r, groups):
			out.append(r)
	return out


## What of one level's content belongs to a scene (not to the map): {tokens: [...], regions: [free areas]} (the
## arrays hold the level's own dictionaries, by reference).
static func scene_content(level_data: Dictionary) -> Dictionary:
	var toks: Array = []
	for t: Variant in (level_data.get("tokens", []) if level_data.get("tokens") is Array else []):
		if t is Dictionary:
			toks.append(t)
	return {"tokens": toks, "regions": free_regions(level_data)}


## Tokens + free areas on every level of a map document (raw file or normalized: the top level = the active level,
## every `levels[i].data` = another level).
static func scene_content_count(doc: Dictionary) -> int:
	var n := 0
	var holders: Array = [doc]
	for l: Variant in (doc.get("levels", []) if doc.get("levels") is Array else []):
		if l is Dictionary and (l as Dictionary).get("data") is Dictionary:
			holders.append((l as Dictionary)["data"])
	for h: Dictionary in holders:
		var sc := scene_content(h)
		n += (sc["tokens"] as Array).size() + (sc["regions"] as Array).size()
	return n

# ================================================================ overlays

## The overlay without what the rule forbids (a NEW dictionary; `ov` stays unchanged):
##   * changes of map items keep only the state fields of their kind (a null patch = "back to the map's value" stays)
##   * removals of map items and `order` hints are dropped
##   * adds keep only ADD_KINDS (tokens, objects, lights, sounds, regions, notes)
##   * sections keep only `environment`, shared only `fog`; `rasters` (painted terrain / cave masks) are dropped
##   * version, base_id, base_sig, prep_fog (the scene's initial fog) and setup_from (SceneMigration's marker) stay
## dropped = counts of what went: change (fields), remove (ids), order (arrays), add (items), sections (patches),
## shared (patches), rasters (files), total.
static func filter_overlay(ov: Dictionary) -> Dictionary:
	var out := {}
	var dropped := {}
	for k: String in DROP_KEYS:
		dropped[k] = 0
	for k: String in ["version", "base_id", "base_sig", "prep_fog", "setup_from"]:   # setup_from: SceneMigration.SETUP_KEY
		if ov.has(k):
			out[k] = ov[k]
	# per-level arrays
	var levels := {}
	var lv_all: Dictionary = ov.get("levels", {}) if ov.get("levels") is Dictionary else {}
	for lid: String in lv_all:
		if not (lv_all[lid] is Dictionary):
			continue
		var lv: Dictionary = lv_all[lid]
		var nlv := {}
		var add: Dictionary = lv.get("add", {}) if lv.get("add") is Dictionary else {}
		var nadd := {}
		for key: String in add:
			var items: Array = add[key] if add[key] is Array else []
			if ADD_KINDS.has(key):
				if not items.is_empty():
					nadd[key] = items.duplicate(true)
			else:
				dropped["add"] = int(dropped["add"]) + items.size()
		if not nadd.is_empty():
			nlv["add"] = nadd
		var change: Dictionary = lv.get("change", {}) if lv.get("change") is Dictionary else {}
		var nchange := {}
		for key: String in change:
			var per: Dictionary = change[key] if change[key] is Dictionary else {}
			var fields: Array = STATE_FIELDS.get(MapOverlay.kind_of(key), [])
			var nper := {}
			for id: String in per:
				var patch: Dictionary = per[id] if per[id] is Dictionary else {}
				var np := {}
				for f: String in patch:
					if fields.has(f):
						var v: Variant = patch[f]
						np[f] = v.duplicate(true) if (v is Dictionary or v is Array) else v
					else:
						dropped["change"] = int(dropped["change"]) + 1
				if not np.is_empty():
					nper[id] = np
			if not nper.is_empty():
				nchange[key] = nper
		if not nchange.is_empty():
			nlv["change"] = nchange
		var remove: Dictionary = lv.get("remove", {}) if lv.get("remove") is Dictionary else {}
		for key: String in remove:
			dropped["remove"] = int(dropped["remove"]) + ((remove[key] as Array).size() if remove[key] is Array else 0)
		var order: Dictionary = lv.get("order", {}) if lv.get("order") is Dictionary else {}
		dropped["order"] = int(dropped["order"]) + order.size()
		if not nlv.is_empty():
			levels[lid] = nlv
	if not levels.is_empty():
		out["levels"] = levels
	# per-level dictionaries
	var sections := {}
	var sec_all: Dictionary = ov.get("sections", {}) if ov.get("sections") is Dictionary else {}
	for lid: String in sec_all:
		if not (sec_all[lid] is Dictionary):
			continue
		var secs: Dictionary = sec_all[lid]
		var nsecs := {}
		for key: String in secs:
			if secs[key] is Dictionary and (secs[key] as Dictionary).is_empty():
				continue
			if SECTIONS.has(key) and secs[key] is Dictionary:
				nsecs[key] = (secs[key] as Dictionary).duplicate(true)
			else:
				dropped["sections"] = int(dropped["sections"]) + 1
		if not nsecs.is_empty():
			sections[lid] = nsecs
	if not sections.is_empty():
		out["sections"] = sections
	# document-wide dictionaries
	var shared := {}
	var sh_all: Dictionary = ov.get("shared", {}) if ov.get("shared") is Dictionary else {}
	for key: String in sh_all:
		if sh_all[key] is Dictionary and (sh_all[key] as Dictionary).is_empty():
			continue
		if SHARED.has(key) and sh_all[key] is Dictionary:
			shared[key] = (sh_all[key] as Dictionary).duplicate(true)
		else:
			dropped["shared"] = int(dropped["shared"]) + 1
	if not shared.is_empty():
		out["shared"] = shared
	if ov.get("rasters") is Dictionary:
		dropped["rasters"] = (ov["rasters"] as Dictionary).size()
	var total := 0
	for k: String in DROP_KEYS:
		total += int(dropped[k])
	dropped["total"] = total
	return {"overlay": out, "dropped": dropped}


## What a scene may keep of `edited` (a composed / edited document) on top of `base` (the normalized map file): the
## filtered overlay, the document it gives (MapOverlay.apply — what the scene editor and Play show after saving) and
## the dropped counts. opts = MapOverlay.diff opts (scene_dir, base_id, base_sig, prep_fog).
static func allowed(base: Dictionary, edited: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var f := filter_overlay(MapOverlay.diff(base, edited, opts))
	var ov: Dictionary = f["overlay"]
	return {"doc": MapOverlay.apply(base, ov, {"scene_dir": str(opts.get("scene_dir", ""))}), "overlay": ov,
		"dropped": f["dropped"]}


## Does the overlay only hold what the rule allows?
static func is_clean(ov: Dictionary) -> bool:
	return int((filter_overlay(ov)["dropped"] as Dictionary)["total"]) == 0
