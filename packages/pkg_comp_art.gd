class_name PkgCompArt
extends RefCounted
## Picture sets for compendium entries in packages: the area "comp_art" ("Token pictures for the SRD monsters"). One
## entry per stored assignment of CompArt – for one entry (by id) or for every entry of a name – of the global set or of
## one world.
##
## Item and local ids: "<scope>/<i|n><hash of the key>", scope "-" = global, else a world id.
## Entry data: {by: "id" | "name", key (entry id / name key), name_key, type, name, art: {asset_id | portrait_asset |
## token_asset: "media/…", token_crop}} – the pictures go along as package files and are imported into the library.
## Import target (Packages.install opts.conditions_target, shared with the condition sets): "" = global, or a world id.
## An assignment by id whose entry the recipient does not have (another source of the same rules) is stored for the
## NAME instead, so the pictures still show.
## An assignment exists once per target: one that is there already is kept (an update takes the package's), never copied.

const AREA := "comp_art"


static func split(id: String) -> Array:
	var i := id.find("/")
	if i < 0:
		return ["-", id]
	return [id.left(i), id.substr(i + 1)]


static func local_id(scope: String, by: String, key: String) -> String:
	return "%s/%s%s" % [scope, "n" if by == "name" else "i", key.md5_text().left(16)]


static func _data(scope: String) -> Dictionary:
	return CompArt.global_data() if scope == "-" else CompArt.world_data(scope)


## [{id, by, key, rec}] of a scope.
static func _records(scope: String) -> Array:
	var out: Array = []
	var data := _data(scope)
	for by: String in ["id", "name"]:
		var table: Dictionary = data["ids"] if by == "id" else data["names"]
		for k: Variant in table:
			if table[k] is Dictionary:
				out.append({"id": local_id(scope, by, str(k)), "by": by, "key": str(k), "rec": table[k]})
	return out


static func _find(id: String) -> Dictionary:
	for r: Dictionary in _records(str(split(id)[0])):
		if str(r["id"]) == id:
			return r
	return {}


## {type, name} of a record: from the entry (by id) or from the name key ("monster|goblin").
static func _what(by: String, key: String) -> Dictionary:
	if by == "id":
		var row := Compendium.get_row(key)
		if not row.is_empty():
			return {"type": str(row["type"]), "name": str(row["name"]), "name_key": CompArt.name_key(row)}
		var parts := key.split(":", true, 2)
		var slug := (parts[2] if parts.size() > 2 else key).replace("-", " ").replace("_", " ")
		var type := parts[1] if parts.size() > 2 else ""
		return {"type": type, "name": slug.capitalize(), "name_key": "%s|%s" % [type, slug.to_lower()]}
	var i := key.find("|")
	return {"type": key.left(maxi(i, 0)), "name": key.substr(i + 1).capitalize(), "name_key": key}

# ================================================================ listing

## [{id, title, sub}]: the global set, then every world's own assignments.
static func items() -> Array:
	var out: Array = []
	_items_of("-", I18n.t("Global"), out)
	for w: Dictionary in Wiki.worlds():
		_items_of(str(w["id"]), str(w["name"]), out)
	return out


static func _items_of(scope: String, where: String, out: Array) -> void:
	for r: Dictionary in _records(scope):
		var what := _what(str(r["by"]), str(r["key"]))
		out.append({"id": str(r["id"]), "title": str(what["name"]),
			"sub": "%s · %s · %s" % [where, Compendium.type_label(str(what["type"])), I18n.t("every entry of the name") if str(r["by"]) == "name" else I18n.t("one entry")]})

# ================================================================ export

static func export_entry(id: String, ex: PkgAreas.Export) -> Dictionary:
	var scope := str(split(id)[0])
	if scope != "-" and Wiki.get_world(scope).is_empty():
		return {}
	var r := _find(id)
	if r.is_empty():
		return {}
	var what := _what(str(r["by"]), str(r["key"]))
	var art := {}
	for f: String in CompArt.FIELDS:
		var aid := str((r["rec"] as Dictionary).get(f, ""))
		if not aid.is_empty():
			var rel := ex.asset(aid)
			if not rel.is_empty():
				art[f] = rel
	if art.is_empty():
		return {}
	if (r["rec"] as Dictionary).get("token_crop") is Dictionary and art.has("portrait_asset"):
		art["token_crop"] = ((r["rec"] as Dictionary)["token_crop"] as Dictionary).duplicate()
	return {"area": AREA, "id": id, "title": str(what["name"]),
		"data": {"by": str(r["by"]), "key": str(r["key"]), "name_key": str(what["name_key"]), "type": str(what["type"]), "name": str(what["name"]), "art": art}}

# ================================================================ import

static func _target(im: PkgAreas.Import) -> String:
	return im.cond_target if im.cond_target.is_empty() or not Wiki.get_world(im.cond_target).is_empty() else ""


## Where the entry lands in a target: ["id" | "name", key] (by id only when the entry exists here).
static func _slot(d: Dictionary) -> Array:
	if str(d.get("by", "")) == "id" and not Compendium.get_row(str(d.get("key", ""))).is_empty():
		return ["id", str(d["key"])]
	return ["name", str(d.get("name_key", d.get("key", "")))]


## Local id of the same assignment in the target ("" = the target has none for it yet).
static func existing_in(full: Dictionary, target: String) -> String:
	var d: Dictionary = full.get("data", {}) if full.get("data") is Dictionary else {}
	var t := target if target.is_empty() or not Wiki.get_world(target).is_empty() else ""
	var slot := _slot(d)
	var data := CompArt.global_data() if t.is_empty() else CompArt.world_data(t)
	var table: Dictionary = data["ids"] if str(slot[0]) == "id" else data["names"]
	return local_id("-" if t.is_empty() else t, str(slot[0]), str(slot[1])) if table.has(str(slot[1])) else ""


static func is_entry(full: Dictionary) -> bool:
	return str(full.get("area", "")) == AREA


## Write the entry's pictures into the import's target. -> local id ("" = could not).
static func import_entry(d: Dictionary, im: PkgAreas.Import) -> String:
	return _write(d, im, _target(im))


## Put the package's version into the local assignment. false when its world is gone.
static func update_entry(d: Dictionary, im: PkgAreas.Import, p_local: String) -> bool:
	var scope := str(split(p_local)[0])
	var target := "" if scope == "-" else scope
	if not target.is_empty() and Wiki.get_world(target).is_empty():
		return false
	return not _write(d, im, target).is_empty()


static func _write(d: Dictionary, im: PkgAreas.Import, target: String) -> String:
	var slot := _slot(d)
	if str(slot[1]).is_empty() or not (d.get("art") is Dictionary):
		return ""
	var rec := {}
	for f: String in CompArt.FIELDS:
		var rel := str((d["art"] as Dictionary).get(f, ""))
		if not rel.is_empty():
			var aid := im.asset(rel)
			if not aid.is_empty():
				rec[f] = aid
	if rec.is_empty():
		return ""
	if (d["art"] as Dictionary).get("token_crop") is Dictionary and rec.has("portrait_asset"):
		rec["token_crop"] = TokenArt.normalize_crop((d["art"] as Dictionary)["token_crop"])
	var data := CompArt._edit(target)
	if data.is_empty():
		return ""
	var table: Dictionary = data["ids"] if str(slot[0]) == "id" else data["names"]
	table[str(slot[1])] = rec
	CompArt._save(target)
	CompArt.notify_foreign()
	return local_id("-" if target.is_empty() else target, str(slot[0]), str(slot[1]))
