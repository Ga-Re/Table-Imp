class_name WorldFactions
extends RefCounted
## Reputation of the party with the factions of a world: steps with names of their own (WorldPrefs "factions".steps
## [{key, name}], [] = the usual ones) and the standing of every campaign (campaign.standing {wiki page: step key}). The
## field "reputation" of the wiki page is where a campaign begins that has no standing of its own.

const FIELD := "reputation"


## [[key, label]] from the worst to the best.
static func steps(wid: String) -> Array:
	var out: Array = []
	for s: Variant in (WorldPrefs.sec(wid, "factions")["steps"] if not wid.is_empty() else []):
		if s is Dictionary and not str((s as Dictionary).get("name", "")).strip_edges().is_empty():
			out.append([str(s["key"]), str(s["name"]).strip_edges()])
	return out if not out.is_empty() else usual()


static func usual() -> Array:
	var out: Array = []
	for i in WikiTplStd.SCALE.size():
		out.append([WikiTplStd.SCALE[i], I18n.t(WikiTplStd.SCALE_LABELS[i])])
	return out


static func index(wid: String, key: String) -> int:
	var l := steps(wid)
	for i in l.size():
		if l[i][0] == key:
			return i
	return -1


## The name of a step ("" = none; a step that no longer exists keeps its usual name).
static func label(wid: String, key: String) -> String:
	for s: Array in steps(wid) + usual():
		if s[0] == key:
			return str(s[1])
	return ""


static func standing(cid: String, page: Dictionary) -> String:
	var own: Variant = Campaigns.get_campaign(cid).get("standing") if not cid.is_empty() else null
	var pid := str(page.get("id", ""))
	return str(own[pid]) if own is Dictionary and (own as Dictionary).has(pid) else str(Wiki.field(page, FIELD)).strip_edges()


static func put(cid: String, page_id: String, key: String) -> void:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty():
		return
	if not c.get("standing") is Dictionary:
		c["standing"] = {}
	c["standing"][page_id] = key
	Campaigns.save_campaign(c)
