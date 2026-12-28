class_name RemoteTown
extends RefCounted
## What a phone can do on a released map (RemoteAtlas): go into the released maps of places and regions, look at a known
## place, buy where the GM opened the offer (AtlasOrders), and put own markers (AtlasMarks). Every command checks again what
## the device may see.


## Into the view of a map: places get "id", "opens" and "shop"; the map gets "areas" and "up".
static func add_ways(cid: String, p: Dictionary, place: Dictionary) -> void:
	place["id"] = str(p["id"])
	var opens := open_maps(cid, p)
	if not opens.is_empty():
		place["opens"] = opens
	if AtlasOrders.is_open(cid, str(p.get("page_id", ""))):
		place["shop"] = true


## [{id, name}] of the maps of a place or region that are released.
static func open_maps(cid: String, thing: Dictionary) -> Array:
	var free := {}
	for m: Dictionary in RemoteAtlas.released(cid):
		free[str(m["id"])] = str(m["name"])
	return AtlasNest.maps_of(cid, thing).filter(func(l: Dictionary) -> bool: return free.has(str(l["map_id"]))).map(func(l: Dictionary) -> Dictionary:
		return {"id": str(l["map_id"]), "name": str(l["name"]) if not str(l["name"]).is_empty() else free[str(l["map_id"])]})


## Regions the players see that have a released map of their own.
static func areas(cid: String, map_id: String) -> Array:
	var out: Array = []
	for r: Dictionary in AtlasLand.regions_of(cid, map_id):
		if bool(r["shown"]):
			var opens := open_maps(cid, r)
			if not opens.is_empty():
				out.append({"name": str(r["name"]), "points": r["points"], "opens": opens})
	return out


## The larger map, when it is released: {id, name} or {}.
static func up(cid: String, map_id: String) -> Dictionary:
	var o := AtlasNest.owner(cid, map_id)
	for m: Dictionary in RemoteAtlas.released(cid) if not o.is_empty() else []:
		if str(m["id"]) == str(o["map_id"]):
			return {"id": str(m["id"]), "name": str(m["name"])}
	return {}


## State and public notices of the town a map shows: {state, notices [{title, text, reward, job}]} or {}.
static func news(cid: String, map_id: String) -> Dictionary:
	var pid := str(AtlasNest.owner(cid, map_id).get("page_id", ""))
	if pid.is_empty():
		return {}
	var state := AtlasNews.at(cid, pid)
	var board := AtlasNews.notices(cid, pid).filter(func(n: Dictionary) -> bool: return bool(n["public"])).map(func(n: Dictionary) -> Dictionary:
		return {"title": str(n["title"]), "text": str(n["text"]), "reward": str(n["reward"]), "job": str(n["kind"]) == "job"})
	return {"state": I18n.t(str(AtlasNews.info(str(state["key"]))[1])) if not state.is_empty() else "", "notices": board} if not state.is_empty() or not board.is_empty() else {}


static func marks(cid: String, map_id: String, character_id: String) -> Array:
	return AtlasMarks.seen_by(cid, map_id, character_id).map(func(k: Dictionary) -> Dictionary:
		return {"id": str(k["id"]), "x": k["pos"][0], "y": k["pos"][1], "text": str(k["text"]), "by": AtlasMarks.author(k), "mine": str(k["by"]) == character_id, "color": AtlasMarks.color(k)})


static func orders(cid: String, character_id: String) -> Array:
	return AtlasOrders.of(cid, character_id).map(func(o: Dictionary) -> Dictionary:
		return {"id": o["id"], "item": o["item"], "qty": o["qty"], "state": o["state"], "text": o["text"]}) if not character_id.is_empty() else []

# ================================================================ commands

static func command(character_id: String, role: String, cmd: String, args: Dictionary) -> Dictionary:
	var cid := RemoteAtlas.campaign_for(character_id, role)
	if cid.is_empty():
		return RemoteApi._fail("not allowed")
	match cmd:
		"atlas.place":
			var p := _place(cid, RemoteApi._str(args, "id", 64))
			return RemoteApi._ok({"place": _card(cid, p, character_id, role)}) if not p.is_empty() else RemoteApi._fail("place")
		"atlas.buy":
			var p := _place(cid, RemoteApi._str(args, "id", 64))
			if p.is_empty() or character_id.is_empty():
				return RemoteApi._fail("place")
			var res := AtlasOrders.ask(cid, str(p["page_id"]), RemoteApi._str(args, "item", 200), int(RemoteApi._num(args, "qty", 1.0)), character_id)
			return RemoteApi._ok() if res["ok"] else RemoteApi._fail(str(res["error"]))
		"atlas.mark":
			var map_id := RemoteApi._str(args, "map", 64)
			if RemoteAtlas.allowed_map(map_id, character_id, role).is_empty() or character_id.is_empty():
				return RemoteApi._fail("not allowed")
			var made := AtlasMarks.add(cid, map_id, Vector2(RemoteApi._num(args, "x", 0.5), RemoteApi._num(args, "y", 0.5)), RemoteApi._str(args, "text", 400), character_id, bool(args.get("private", false)) if args.get("private", false) is bool else false)
			return RemoteApi._ok() if not made.is_empty() else RemoteApi._fail("mark")
		"atlas.unmark":
			return RemoteApi._ok() if not character_id.is_empty() and AtlasMarks.remove(cid, RemoteApi._str(args, "id", 64), character_id) else RemoteApi._fail("mark")
	return RemoteApi._fail("forbidden")


## A place the players know on a released map, else {}.
static func _place(cid: String, id: String) -> Dictionary:
	var p := Atlas.get_place(cid, id)
	if p.is_empty() or Atlas.status(p) != "known":
		return {}
	return p if RemoteAtlas.released(cid).any(func(m: Dictionary) -> bool: return str(m["id"]) == str(p["map_id"])) else {}


static func _card(cid: String, p: Dictionary, character_id: String, role: String) -> Dictionary:
	var n := AtlasTown.page_of(p)
	var k := AtlasTown.kind(AtlasTown.kind_of(p))
	var pid := str(p.get("page_id", ""))
	var out := {"id": str(p["id"]), "name": str(p["name"]), "kind": I18n.t(str(k[1])) if not k.is_empty() else "", "hours": AtlasTown.hours_text(cid, n) if not n.is_empty() else "",
		"page": pid if not RemoteWiki.page(character_id, role, pid).is_empty() else "", "goods": [], "purse": ""}
	if AtlasOrders.is_open(cid, pid):
		var level := CampaignMoney.prices(cid, pid)
		for r: Dictionary in AtlasShop.rows(n):
			var cp := AtlasShop.cost(cid, pid, r, 1.0, level)
			(out["goods"] as Array).append({"item": str(r["item"]), "qty": str(r["qty"]), "price": AtlasShop.price_text(cid, pid, cp) if cp >= 0.0 else str(r["price"]), "buy": cp >= 0.0 and str(r["qty"]) != "0"})
		var ch := Campaigns.get_character(character_id) if not character_id.is_empty() else {}
		if not ch.is_empty():
			out["purse"] = CampaignMoney.purse_text(CampaignMoney.all_coins(cid), CampaignMoney.character_purse(ch, cid))
	return out
