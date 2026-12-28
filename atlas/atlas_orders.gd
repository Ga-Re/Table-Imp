class_name AtlasOrders
extends RefCounted
## What the players want to buy with their phones. The GM opens the offer of a shop for them (atlas.json: offers [page ids]);
## a wish waits until the GM agrees (App.ask), only then AtlasShop.sell() takes the money and hands over the ware.
## Wishes live only while the app runs.

const MAX_WAITING := 5                   # for each character
const KEEP_MS := 90000                   # an answered wish stays on the phone this long

static var _list: Array = []             # [{id, cid, page, item, qty, who, price (copper pieces when asked), state "wait" | "yes" | "no", text, at}]
static var _next := 0


static func is_open(cid: String, page_id: String) -> bool:
	return (Atlas.state(cid)["offers"] as Array).has(page_id)


static func set_open(cid: String, page_id: String, on: bool) -> void:
	var list: Array = Atlas.state(cid)["offers"]
	list.erase(page_id)
	if on:
		list.append(page_id)
	Atlas.save(cid, "-")


static func of(cid: String, character_id: String) -> Array:
	var now := Time.get_ticks_msec()
	_list = _list.filter(func(o: Dictionary) -> bool: return o["state"] == "wait" or now - int(o["at"]) < KEEP_MS)
	return _list.filter(func(o: Dictionary) -> bool: return o["cid"] == cid and o["who"] == character_id)


## -> {ok, error}
static func ask(cid: String, page_id: String, item: String, qty: int, character_id: String) -> Dictionary:
	var ch := Campaigns.get_character(character_id)
	if ch.is_empty() or not is_open(cid, page_id) or qty < 1 or qty > 99:
		return {"ok": false, "error": "shop"}
	if of(cid, character_id).filter(func(o: Dictionary) -> bool: return o["state"] == "wait").size() >= MAX_WAITING:
		return {"ok": false, "error": "many"}
	var row := _row(page_id, item)
	var one := AtlasShop.cost(cid, page_id, row[1]) if not row.is_empty() else -1.0
	if one < 0.0:
		return {"ok": false, "error": "item"}
	_next += 1
	var o := {"id": _next, "cid": cid, "page": page_id, "item": item, "qty": qty, "who": character_id, "price": one * qty, "state": "wait", "text": "", "at": Time.get_ticks_msec()}
	_list.append(o)
	var text := I18n.t("%s would like to buy %s for %s (%s).") % [ch["name"], "%d × %s" % [qty, item] if qty > 1 else item, AtlasShop.price_text(cid, page_id, one * qty), WorldLocal.title(page_id)]
	App.ask(text, I18n.t("Sell"), I18n.t("Decline"), func(yes: bool) -> void: answer(int(o["id"]), yes))
	return {"ok": true, "error": ""}


static func _row(page_id: String, item: String) -> Array:
	var rows := AtlasShop.rows(Notes.get_note(page_id))
	for i in rows.size():
		if str(rows[i]["item"]) == item:
			return [i, rows[i]]
	return []


static func answer(id: int, yes: bool) -> void:
	for o: Dictionary in _list:
		if o["id"] != id or o["state"] != "wait":
			continue
		o["at"] = Time.get_ticks_msec()
		o["state"] = "no"
		if yes:
			var row := _row(str(o["page"]), str(o["item"]))
			var res := AtlasShop.sell(str(o["cid"]), str(o["page"]), int(row[0]) if not row.is_empty() else -1, int(o["qty"]), {"who": o["who"], "keep": not AtlasShop.is_menu(str(o["page"]))})
			o["state"] = "yes" if res["ok"] else "no"
			o["text"] = "" if res["ok"] else str(res["error"])
			App.toast(str(res["text"]) if res["ok"] else str(res["error"]), "success" if res["ok"] else "warning")
		Atlas.bus().changed.emit(str(o["cid"]))
		return
