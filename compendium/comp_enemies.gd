class_name CompEnemies
extends RefCounted
## Own enemies in the Compendium (bestiary merge, December 2026): the GM's own enemies (library creatures, EnemyDB refs
## "lib:<item id>") are listed in the Monster area together with the compendium monsters, with what the old bestiary
## had on top (environments, enemy groups, "Add to scene …", drag onto a scene). Static, headless-safe.
##
## An own enemy has a PSEUDO row in the list whose id is its ref ("lib:<item id>"): the shape of a Compendium index row
## plus {own: true, ref, envs, picture}; source Compendium.OWN (the source filter "Own entries" finds it), no system.
## Tags as the sources write them ("type:humanoid", "size:medium", "cr:1/4") and num = CR, so the Monster filters work
## on both. Compendium monsters keep their entry id in the list; their enemy ref is "cmp:<entry id>" (ref_of()).
##
##   is_ref(id) / ref_of(id) / list_id(ref) / id_from_args(args)
##   rows(text, opts) / count(opts) / row(ref)      opts as Compendium.search: system, source, tags, num_min / num_max, favorites
##   merge(cmp_rows, own_rows, text, by_num)        one list in the Compendium's order
##   filter_extra(rows, env, group_id)              environment / enemy group (the bestiary's filters)
##   envs_of(row) / picture_of(row)
##   copy_monster(entry_id) -> {item, created}      "Copy as own enemy": a library creature made from the monster
##   add_to_scene_doc(ref, scene) -> Dictionary     one encounter entry appended to the scene and saved
##   invalidate()                                   forget the cached rows (the Library tells it by itself, see Watch)

const PREFIX := "lib:"
## Systems whose stat blocks own enemies (5E creatures) belong to: choosing another system hides them.
const SYSTEMS := ["dnd5e-2024", "dnd5e-2014", "black-flag", "a5e"]


## Counts Library changes: the cached rows are built again after one.
class Watch extends RefCounted:
	var rev := 0

	func bump(_a: Variant = null) -> void:
		rev += 1


static var _watch: Watch
static var _key := ""
static var _rows: Array[Dictionary] = []


static func is_ref(id: String) -> bool:
	return id.begins_with(PREFIX)


## The EnemyDB ref of a list id: own enemies keep theirs, a compendium entry id becomes "cmp:<id>". "" for "".
static func ref_of(id: String) -> String:
	if id.is_empty():
		return ""
	return id if is_ref(id) or id.begins_with("cmp:") else "cmp:" + id


## The list id of an enemy ref ("cmp:<id>" -> "<id>", "lib:<id>" stays).
static func list_id(ref: String) -> String:
	return ref.substr(4) if ref.begins_with("cmp:") else ref


## Navigation args -> the list ids they name, best first: ref ("lib:" | "cmp:"), item_id / creature_id (own enemy),
## entry_id / compendium_id (compendium entry). Several may be given (an encounter entry has both creature and entry).
static func ids_from_args(args: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var ref := str(args.get("ref", ""))
	if ref.begins_with(PREFIX) or ref.begins_with("cmp:"):
		out.append(list_id(ref))
	for k: String in ["item_id", "creature_id"]:
		if not str(args.get(k, "")).is_empty():
			out.append(PREFIX + str(args[k]))
	for k: String in ["entry_id", "compendium_id"]:
		if not str(args.get(k, "")).is_empty():
			out.append(str(args[k]))
	return out


## The first list id the navigation args name ("" = none).
static func id_from_args(args: Dictionary) -> String:
	var ids := ids_from_args(args)
	return ids[0] if not ids.is_empty() else ""

# ================================================================ rows

static func invalidate() -> void:
	_key = ""


static func _ensure_watch() -> void:
	if _watch != null:
		return
	_watch = Watch.new()
	Library.changed.connect(_watch.bump)
	Library.item_changed.connect(_watch.bump)


## Every own enemy as a list row, sorted by name (cached until the Library changes).
static func all_rows() -> Array[Dictionary]:
	_ensure_watch()
	var key := "%s|%s|%d" % [App.workspace, TranslationServer.get_locale(), _watch.rev]
	if key == _key:
		return _rows
	_key = key
	_rows.clear()
	for it: Dictionary in Library.query({"kind": "creature"}):
		var r := _row_of(EnemyDB.record(PREFIX + str(it["id"])))
		if not r.is_empty():
			_rows.append(r)
	_rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var x := str(a["name"]).to_lower()
		var y := str(b["name"]).to_lower()
		return x < y if x != y else str(a["id"]) < str(b["id"]))
	return _rows


## The list row of an own enemy ({} when it is none / gone).
static func row(ref: String) -> Dictionary:
	return _row_of(EnemyDB.record(ref)) if is_ref(ref) else {}


static func _row_of(rec: Dictionary) -> Dictionary:
	if rec.is_empty() or str(rec.get("src", "")) != "mine":
		return {}
	var tags: Array = []
	if not str(rec["type"]).is_empty():
		tags.append("type:" + str(rec["type"]))
	if not str(rec["size"]).is_empty():
		tags.append("size:" + str(rec["size"]).to_lower())
	if not str(rec["cr"]).is_empty():
		tags.append("cr:" + str(rec["cr"]))
	var pic := str(rec["portrait_asset"]) if not str(rec["portrait_asset"]).is_empty() else str(rec["token_asset"])
	return {
		"id": str(rec["ref"]), "ref": str(rec["ref"]), "source": Compendium.OWN, "system": "", "srd": false, "type": "monster",
		"name": str(rec["name"]), "name_en": str(rec["name"]), "summary": str(rec["summary"]), "tags": tags,
		"num": float(rec["cr_num"]), "license": "", "_b": 0, "own": true, "world": false,
		"envs": (rec["envs"] as Array).duplicate(), "picture": pic,
	}


## Are own enemies part of a scope (opts system / source of the Compendium view)?
static func in_scope(opts: Dictionary) -> bool:
	var system := str(opts.get("system", ""))
	var source := str(opts.get("source", ""))
	return (system.is_empty() or SYSTEMS.has(system)) and (source.is_empty() or source == Compendium.OWN)


## Own enemy rows matching text (every word in the name) and the Compendium search opts: system, source, tags (all must
## match), num_min / num_max (CR; an enemy without a CR never matches a bound), favorites.
static func rows(text: String = "", opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not in_scope(opts):
		return out
	var words := text.strip_edges().to_lower().split(" ", false)
	var tags: Array = []
	for t: Variant in opts.get("tags", []):
		tags.append(str(t).to_lower())
	var has_min := opts.has("num_min")
	var has_max := opts.has("num_max")
	var favs := bool(opts.get("favorites", false))
	for r: Dictionary in all_rows():
		var n := float(r["num"])
		if has_min and (n < 0.0 or n < float(opts["num_min"]) - 0.0001):
			continue
		if has_max and (n < 0.0 or n > float(opts["num_max"]) + 0.0001):
			continue
		if favs and not Compendium.is_favorite(str(r["id"])):
			continue
		var ok := true
		for t: String in tags:
			if not (r["tags"] as Array).has(t):
				ok = false
				break
		if ok and not words.is_empty():
			var name := str(r["name"]).to_lower()
			for w in words:
				if not name.contains(w):
					ok = false
					break
		if ok:
			out.append(r)
	return out


## How many own enemies a scope has (type pill counts). opts: system, source.
static func count(opts: Dictionary = {}) -> int:
	if not in_scope(opts):
		return 0
	return all_rows().size()


## Compendium rows and own enemy rows as one list in the Compendium's order: by name (names starting with the search's
## first word first), or by number (CR) then name. cmp_rows come in that order already (Compendium.search): the few own
## rows are sorted and put in between in one walk (no sort of the whole list).
static func merge(cmp_rows: Array[Dictionary], own_rows: Array[Dictionary], text: String = "", by_num: bool = false) -> Array[Dictionary]:
	if own_rows.is_empty():
		return cmp_rows
	var words := text.strip_edges().to_lower().split(" ", false)
	var first := words[0] if not words.is_empty() else ""
	var own: Array[Dictionary] = own_rows.duplicate()
	own.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _before(a, b, first, by_num))
	var out: Array[Dictionary] = []
	var j := 0
	for r: Dictionary in cmp_rows:
		while j < own.size() and _before(own[j], r, first, by_num):
			out.append(own[j])
			j += 1
		out.append(r)
	for k in range(j, own.size()):
		out.append(own[k])
	return out


## The merge order: by number (CR) then name; or names starting with the first word first, then name, then id.
static func _before(a: Dictionary, b: Dictionary, first: String, by_num: bool) -> bool:
	if by_num:
		var x := float(a["num"])
		var y := float(b["num"])
		return x < y if x != y else str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0
	var na := str(a["name"]).to_lower()
	var nb := str(b["name"]).to_lower()
	if not first.is_empty():
		var ra := na.begins_with(first) or str(a.get("name_en", "")).to_lower().begins_with(first)
		var rb := nb.begins_with(first) or str(b.get("name_en", "")).to_lower().begins_with(first)
		if ra != rb:
			return ra
	return na < nb if na != nb else str(a["id"]) < str(b["id"])


## Environment keys of a list row (own enemy: its stat block's; compendium monster: what the GM chose for it).
static func envs_of(r: Dictionary) -> Array:
	if is_ref(str(r.get("id", ""))):
		return r.get("envs", []) if r.get("envs") is Array else []
	return EnemyDB.overlay_envs(str(r.get("id", "")))


## The picture of an own enemy's row ("" = none).
static func picture_of(r: Dictionary) -> String:
	return str(r.get("picture", ""))


## Rows of an environment ("" = any) and of an enemy group ("" = any; a group without members matches nothing).
static func filter_extra(list: Array[Dictionary], env: String, group_id: String) -> Array[Dictionary]:
	if env.is_empty() and group_id.is_empty():
		return list
	var refs := {}
	if not group_id.is_empty():
		for r: Variant in EnemyDB.get_group(group_id).get("refs", []):
			refs[str(r)] = true
	var out: Array[Dictionary] = []
	for r: Dictionary in list:
		if str(r.get("type", "")) != "monster":
			continue
		if not group_id.is_empty() and not refs.has(ref_of(str(r["id"]))):
			continue
		if not env.is_empty() and not envs_of(r).has(env):
			continue
		out.append(r)
	return out

# ================================================================ actions

## "Copy as own enemy": the library creature made from a compendium monster (Compendium.add_to_library: licence and
## attribution go with it) with the monster's pictures and environments. An earlier copy is reused.
## Returns {item, created: bool} ({} when the monster is unknown).
static func copy_monster(entry_id: String) -> Dictionary:
	var known := Compendium.library_item_for(entry_id)
	if not known.is_empty() and Library.has_item(known):
		return {"item": Library.get_item(known), "created": false}
	var it := Compendium.add_to_library(entry_id)
	if it.is_empty():
		return {}
	var id := str(it["id"])
	var src := EnemyDB.creature_doc("cmp:" + entry_id)
	var doc := Library.load_doc(id)
	var dirty := false
	for k: String in ["portrait_asset", "token_asset"]:
		if not str(src.get(k, "")).is_empty():
			doc[k] = str(src[k])
			dirty = true
	if src.get("token_crop") is Dictionary and not (src["token_crop"] as Dictionary).is_empty():
		doc["token_crop"] = (src["token_crop"] as Dictionary).duplicate()
		dirty = true
	if src.get("environments") is Array and not (src["environments"] as Array).is_empty():
		doc["environments"] = (src["environments"] as Array).duplicate()
		dirty = true
	if dirty:
		EnemyDB.save_custom(id, doc)
	invalidate()
	return {"item": Library.get_item(id), "created": true}


## Appends one encounter entry of `ref` to the scene document and saves it. Returns the entry ({} if unknown).
static func add_to_scene_doc(ref: String, scene: Dictionary) -> Dictionary:
	if EnemyDB.record(ref).is_empty() or scene.is_empty():
		return {}
	var entry := EnemyDB.encounter_entry(ref, 1)
	var enc: Array = scene.get("encounter", []) if scene.get("encounter") is Array else []
	enc.append(entry)
	scene["encounter"] = enc
	Campaigns.save_scene(scene)
	App.toast(I18n.t("Added %d creatures to “%s”") % [1, str(scene.get("title", ""))], "success")
	return entry


## The campaign "Add to scene …" preselects: the running scene's, else the current one.
static func scene_campaign() -> String:
	if Play.is_running():
		var c := Play.active_campaign()
		if not c.is_empty():
			return str(c["id"])
	return WorldContext.campaign_id()
