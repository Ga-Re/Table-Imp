class_name AtlasMarks
extends RefCounted
## Markers the players put on a released map with their phones: a short note at a spot, for everybody or only for themselves.
## atlas.json of the campaign: marks [{id, map_id, pos, text, by (character id), private}]. The GM sees all of them.

const MAX_EACH := 40
const MAX_TEXT := 140
const COLORS := ["#e07a5f", "#81b29a", "#f2cc8f", "#8fa3d8", "#d98cb3", "#9bc1bc", "#c9a66b", "#b48ead"]


static func clean(d: Dictionary, map_ids: Dictionary) -> void:
	var out: Array = []
	for m: Variant in (d["marks"] if d.get("marks") is Array else []):
		if m is Dictionary and map_ids.has(str((m as Dictionary).get("map_id", ""))):
			Model.fill(m, {"id": Store.new_id(), "pos": [0.5, 0.5], "text": "", "by": "", "private": false})
			out.append(m)
	d["marks"] = out


static func of(cid: String, map_id: String) -> Array:
	return (Atlas.state(cid)["marks"] as Array).filter(func(m: Dictionary) -> bool: return str(m["map_id"]) == map_id)


## What the player of a character sees: the own ones and those for everybody.
static func seen_by(cid: String, map_id: String, character_id: String) -> Array:
	return of(cid, map_id).filter(func(m: Dictionary) -> bool: return not bool(m["private"]) or not character_id.is_empty() and str(m["by"]) == character_id)


static func add(cid: String, map_id: String, pos: Vector2, text: String, by: String, private: bool) -> Dictionary:
	text = text.replace("\n", " ").strip_edges().left(MAX_TEXT)
	var all: Array = Atlas.state(cid)["marks"]
	if text.is_empty() or by.is_empty() or Atlas.get_map(cid, map_id).is_empty() or all.filter(func(m: Dictionary) -> bool: return str(m["by"]) == by).size() >= MAX_EACH:
		return {}
	var m := {"id": Store.new_id(), "map_id": map_id, "pos": Atlas._pos(pos.clamp(Vector2.ZERO, Vector2.ONE)), "text": text, "by": by, "private": private}
	all.append(m)
	Atlas.save(cid, "-")
	return m


## by: only a marker of this character ("" = the GM, any).
static func remove(cid: String, id: String, by: String = "") -> bool:
	var all: Array = Atlas.state(cid)["marks"]
	for m: Dictionary in all:
		if str(m["id"]) == id and (by.is_empty() or str(m["by"]) == by):
			all.erase(m)
			Atlas.save(cid, "-")
			return true
	return false


static func author(m: Dictionary) -> String:
	return str(Campaigns.get_character(str(m["by"])).get("name", ""))


static func color(m: Dictionary) -> String:
	return COLORS[absi(str(m["by"]).hash()) % COLORS.size()]


static func text(m: Dictionary) -> String:
	var who := author(m)
	return ("%s: %s" % [who, m["text"]] if not who.is_empty() else str(m["text"])) + (" (%s)" % I18n.t("only for themselves") if bool(m["private"]) else "")
