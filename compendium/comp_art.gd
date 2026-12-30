class_name CompArt
extends RefCounted
## Pictures of compendium entries (monsters, items, spells, species, classes … – every type but conditions, whose
## picture is part of the condition catalogue, see CompConditions). Static, headless-safe. The Library only holds the
## picture files; which entry shows which picture is stored here.
##
## Storage (same shape in both places)
##   global:  <workspace>/compendium/art.json     {version: 1, ids: {entry id: art}, names: {name key: art}}
##   world:   world.settings.comp_art             (Wiki world json; written only when the world exists)
##   art:     {asset_id}                          one picture (may be animated)
##            monsters: {portrait_asset, token_asset, token_crop: {x, y, zoom}}
##   name key: "<type>|<English name, lower case>" – a picture assigned "for all entries of this name" applies to the
##            entry in every source and language ("Goblin" of SRD 5.1, SRD 5.2 and the German package).
##
## Lookup (art()): world ids → world names → global ids → global names, field by field for monsters (a world that sets
## only a token picture keeps the global portrait). Monsters end with the bestiary's old overlay file
## (EnemyDB.legacy_art), so pictures assigned before this store keep working.
##
## world arguments: "" = Conditions.active_world (the world Play / the editors have open; none = global only),
## "-" = global only, else a world id. target arguments: "" = global, else a world id.
##
##   art(id, world) -> {asset_id, portrait_asset, token_asset, token_crop, from: "world" | "global" | "", by: "id" | "name" | ""}
##   picture(id, world) -> String        the picture to show for the entry (monsters: portrait, else token picture)
##   has(id, world) -> bool
##   shown(id, world) -> String          picture(), else the one of the chosen picture style (ArtPacks), else a placeholder
##   set_art(id, patch, target, all_names)   patch fields "" / {} remove that field; an empty art removes the record
##   set_many([[id, patch], …], target, all_names) -> int     the same for many entries: one write, one signal
##   clear(id, target, all_names)
##   own(id, target) -> {art, by}        what the target itself stores for the entry (reset / origin display)
##   twins(id) -> int                    other active entries with the same name key
##   hub().changed(entry_id)             after every write ("" = many: an "all of this name" write, a foreign write)

const VERSION := 1
const FIELDS := ["asset_id", "portrait_asset", "token_asset"]


class Hub extends RefCounted:
	signal changed(entry_id: String)


static var _hub: Hub
static var _global: Dictionary = {}
static var _global_ws := "?"
## Bumped on every write (callers cache against it).
static var rev := 0


static func hub() -> Hub:
	if _hub == null:
		_hub = Hub.new()
	return _hub


static func blank() -> Dictionary:
	return {"version": VERSION, "ids": {}, "names": {}}


static func path() -> String:
	return App.ws("compendium", "art.json")

# ================================================================ reading

static func global_data() -> Dictionary:
	if _global_ws != App.workspace:
		_global_ws = App.workspace
		var d: Variant = Store.read_json(path(), {})
		_global = _normalised(d if d is Dictionary else {})
	return _global


## The world's part; a blank one (not attached) when the world or its section is missing.
static func world_data(world_id: String) -> Dictionary:
	if world_id.is_empty() or world_id == "-":
		return blank()
	var w := Wiki.get_world(world_id)
	if w.is_empty():
		return blank()
	var s: Variant = (w["settings"] as Dictionary).get("comp_art")
	if s is Dictionary and s.get("ids") is Dictionary and s.get("names") is Dictionary:
		return s
	return _normalised(s.duplicate(true) if s is Dictionary else {})


## "<type>|<english name lower case>" of an index row ("" for an unknown row).
static func name_key(row: Dictionary) -> String:
	if row.is_empty():
		return ""
	return "%s|%s" % [row.get("type", ""), str(row.get("name_en", row.get("name", ""))).strip_edges().to_lower()]


static func _world(world_id: String) -> String:
	if world_id == "-":
		return ""
	return world_id if not world_id.is_empty() else Conditions.active_world


## The pictures of an entry as they apply in `world` (see the header).
static func art(id: String, world := "") -> Dictionary:
	return art_of_row(Compendium.get_row(id), world)


## Where pictures are looked up for `world`, first to last: [[data, from]]. Lists read it once and hand it to art_of_row()
## for every row (each look at a world checks its file on disk). Only for the moment: never keep it.
static func layers(world := "") -> Array:
	var out: Array = []
	var wid := _world(world)
	if not wid.is_empty():
		out.append([world_data(wid), "world"])
	out.append([global_data(), "global"])
	return out


## art() for a row at hand (lists: no second index lookup). monster: the row is a monster's even if it says no type.
## at_hand: layers(world) of a list ([] = read here).
static func art_of_row(row: Dictionary, world := "", monster := false, at_hand: Array = []) -> Dictionary:
	var out := {"asset_id": "", "portrait_asset": "", "token_asset": "", "token_crop": {}, "from": "", "by": ""}
	if row.is_empty():
		return out
	var id := str(row["id"])
	var nk := name_key(row)
	for l: Array in (at_hand if not at_hand.is_empty() else layers(world)):
		var data: Dictionary = l[0]
		for by: String in ["id", "name"]:
			var rec: Variant = (data["ids"] as Dictionary).get(id) if by == "id" else (data["names"] as Dictionary).get(nk)
			if rec is Dictionary:
				_take(out, rec, str(l[1]), by)
	if monster or str(row.get("type", "")) == "monster":
		_take(out, EnemyDB.legacy_art(id), "global", "id")
	return out


static func _take(out: Dictionary, rec: Dictionary, from: String, by: String) -> void:
	var took := false
	for f: String in FIELDS:
		if str(out[f]).is_empty() and not str(rec.get(f, "")).is_empty():
			out[f] = str(rec[f])
			took = true
			if f == "portrait_asset" and (out["token_crop"] as Dictionary).is_empty() and rec.get("token_crop") is Dictionary:
				out["token_crop"] = (rec["token_crop"] as Dictionary).duplicate()
	if took and str(out["from"]).is_empty():
		out["from"] = from
		out["by"] = by


## The picture to show for an entry ("" = none).
static func picture(id: String, world := "") -> String:
	return picture_of(art(id, world))


static func picture_of(a: Dictionary) -> String:
	for f: String in ["asset_id", "portrait_asset", "token_asset"]:
		if not str(a.get(f, "")).is_empty():
			return str(a[f])
	return ""


## The picture to look at: picture(), else the one of the chosen style, else its placeholder (ArtPacks). Never stored anywhere.
static func shown(id: String, world := "") -> String:
	return shown_of_row(Compendium.get_row(id), world)


## at_hand, style: a list reads layers(world) and ArtPacks.style_of("compendium", world) once.
static func shown_of_row(row: Dictionary, world := "", at_hand: Array = [], style := "") -> String:
	var p := picture_of(art_of_row(row, world, false, at_hand))
	if not p.is_empty() or row.is_empty():
		return p
	return ArtPacks.of_row(row, "", false, style if not style.is_empty() else ArtPacks.style_of("compendium", world))


static func has(id: String, world := "") -> bool:
	return not picture(id, world).is_empty()


static func row_has(row: Dictionary, world := "") -> bool:
	return not picture_of(art_of_row(row, world)).is_empty()


## What the target itself stores for the entry: {art: {…}, by: "id" | "name" | ""} (the id record wins).
static func own(id: String, target := "") -> Dictionary:
	var data := global_data() if target.is_empty() else world_data(target)
	var rec: Variant = (data["ids"] as Dictionary).get(id)
	if rec is Dictionary:
		return {"art": (rec as Dictionary).duplicate(true), "by": "id"}
	rec = (data["names"] as Dictionary).get(name_key(Compendium.get_row(id)))
	if rec is Dictionary:
		return {"art": (rec as Dictionary).duplicate(true), "by": "name"}
	return {"art": {}, "by": ""}


## Other active entries that share the entry's name key (same type, same English name).
static func twins(id: String) -> int:
	var row := Compendium.get_row(id)
	if row.is_empty():
		return 0
	var nk := name_key(row)
	var n := 0
	for r in Compendium.search(str(row.get("name_en", row["name"])), [str(row["type"])], 0, {"all": true}):
		if str(r["id"]) != id and name_key(r) == nk:
			n += 1
	return n

# ================================================================ writing

## Changes pictures of an entry for the target ("" = global, else a world id). patch: asset_id / portrait_asset /
## token_asset (String, "" removes) and token_crop (Dictionary, {} removes). all_names = for every entry of this name
## (the name record; the entry's own id record of the target is dropped so the name record shows).
## Returns false when the entry or the target world does not exist.
static func set_art(id: String, patch: Dictionary, target := "", all_names := false) -> bool:
	return set_many([[id, patch]], target, all_names) == 1


## set_art() for many entries: [[entry id, patch]]. Written once at the end, one changed("") for all. Returns how many were
## set (unknown entries are skipped; 0 when the target world does not exist).
static func set_many(list: Array, target := "", all_names := false) -> int:
	var data := _edit(target)
	if data.is_empty():
		return 0
	var rows: Array[Dictionary] = []
	for e: Array in list:
		var row := Compendium.get_row(str(e[0]))
		if not row.is_empty():
			_put(data, row, e[1], target, all_names)
			rows.append(row)
	if rows.is_empty():
		return 0
	_save(target)
	if rows.size() == 1:
		_notify(rows[0], all_names)
	else:
		rev += 1
		hub().changed.emit("")
		if rows.any(func(row: Dictionary) -> bool: return str(row["type"]) == "monster"):
			TokenArt.notify("enemy", "")
	return rows.size()


static func _put(data: Dictionary, row: Dictionary, patch: Dictionary, target: String, all_names: bool) -> void:
	var id := str(row["id"])
	var table: Dictionary = data["names"] if all_names else data["ids"]
	var key := name_key(row) if all_names else id
	var rec: Dictionary = (table[key] as Dictionary).duplicate(true) if table.get(key) is Dictionary else {}
	if rec.is_empty() and target.is_empty() and str(row["type"]) == "monster":
		rec = EnemyDB.legacy_art(id)          # the old overlay moves here with its first change
	for f: String in patch:
		if f in FIELDS:
			if str(patch[f]).is_empty():
				rec.erase(f)
			else:
				rec[f] = str(patch[f])
		elif f == "token_crop":
			if patch[f] is Dictionary and not (patch[f] as Dictionary).is_empty():
				rec[f] = TokenArt.normalize_crop(patch[f])
			else:
				rec.erase(f)
	if not rec.has("portrait_asset"):
		rec.erase("token_crop")
	var empty := true
	for f: String in FIELDS:
		if rec.has(f):
			empty = false
	if empty:
		table.erase(key)
	else:
		table[key] = rec
	if all_names:
		(data["ids"] as Dictionary).erase(id)
	if target.is_empty() and str(row["type"]) == "monster":
		EnemyDB.drop_legacy_art(id)


## Removes what the target stores for the entry (all_names: the name record too).
static func clear(id: String, target := "", all_names := false) -> void:
	var row := Compendium.get_row(id)
	var data := _edit(target)
	if row.is_empty() or data.is_empty():
		return
	(data["ids"] as Dictionary).erase(id)
	if all_names:
		(data["names"] as Dictionary).erase(name_key(row))
	if target.is_empty() and str(row["type"]) == "monster":
		EnemyDB.drop_legacy_art(id)
	_save(target)
	_notify(row, all_names)


## Someone else wrote picture data (a package import, a sync): read again and tell everyone.
static func notify_foreign() -> void:
	rev += 1
	hub().changed.emit("")
	TokenArt.notify("enemy", "")


static func _notify(row: Dictionary, many: bool) -> void:
	rev += 1
	hub().changed.emit("" if many else str(row["id"]))
	if str(row["type"]) == "monster":
		TokenArt.notify("enemy", "" if many else "cmp:" + str(row["id"]))


static func _edit(target: String) -> Dictionary:
	if target.is_empty():
		return global_data()
	if Wiki.get_world(target).is_empty():
		return {}
	var s := Wiki.section(target, "comp_art", blank())
	if not (s.get("ids") is Dictionary):
		s["ids"] = {}
	if not (s.get("names") is Dictionary):
		s["names"] = {}
	return s


static func _save(target: String) -> void:
	if target.is_empty():
		Store.write_json(path(), _global)
	else:
		var w := Wiki.get_world(target)
		if not w.is_empty():
			Wiki.save_world(w)


static func _normalised(d: Dictionary) -> Dictionary:
	var out := blank()
	for t: String in ["ids", "names"]:
		if d.get(t) is Dictionary:
			for k: Variant in d[t]:
				if d[t][k] is Dictionary:
					(out[t] as Dictionary)[str(k)] = d[t][k]
	return out
