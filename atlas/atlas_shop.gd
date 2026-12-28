class_name AtlasShop
extends RefCounted
## The goods of a shop or the menu of a tavern: the wares list "stock" of its wiki page (| Item | Price | Qty |). The list
## holds the usual prices; what something costs here follows from the place (CampaignMoney.prices: its own price level, the
## wealth of the district, scarce goods). Selling takes the money from a purse, puts the ware on the sheet of a character and
## counts the stock down (an empty quantity never runs out).

const SECTION := "f:stock"


static func _tpl(wid: String) -> Dictionary:
	var t := WikiTpl.get_tpl(wid, "location")
	return t if not WikiTpl.find_field(t, "stock").is_empty() else WikiTplStd.get_template("location")


static func rows(n: Dictionary) -> Array:
	if n.is_empty():
		return []
	return WikiSections.wares(WikiSections.get_text(str(n.get("body", "")), SECTION, _tpl(Wiki.world_id_of(n))))


## Is it a menu (eaten and drunk on the spot, so nothing goes on the sheet)?
static func is_menu(page_id: String) -> bool:
	var k := AtlasTown.kind(str(Wiki.field(Notes.get_note(page_id), "category")))
	return not k.is_empty() and str(k[5]) == "menu"


static func save(page_id: String, list: Array) -> void:
	var n := Notes.get_note(page_id)
	if n.is_empty():
		return
	list = list.filter(func(r: Dictionary) -> bool: return not str(r.get("item", "")).strip_edges().is_empty())
	n["body"] = WikiSections.set_text(str(n["body"]), SECTION, WikiSections.wares_md(list) if not list.is_empty() else "", _tpl(Wiki.world_id_of(n)))
	Notes.save_note(n)

# ================================================================ prices

static func currencies(cid: String) -> Array:
	return CampaignMoney.currencies(WorldPrefs.world_for(cid)) if Atlas.is_world(cid) else CampaignMoney.currencies_of(cid)


## The currency people pay with at this page.
static func money(cid: String, page_id: String) -> Dictionary:
	var wid := WorldPrefs.world_for(cid)
	return CampaignMoney._pick(currencies(cid), str(WorldLocal.find(wid, WorldLocal.chain(wid, page_id), "money", "main")[0]))


## "12 gp 5 sp", "3 crowns", "7" (= gold pieces of the rules) -> copper pieces, -1 = no price.
static func parse_price(cid: String, text: String) -> float:
	var units := {}
	for c: Array in [["gp", 100.0], ["sp", 10.0], ["cp", 1.0], ["pp", 1000.0], ["ep", 50.0]]:
		units[c[0]] = c[1]
		units[I18n.t(str(c[0])).to_lower()] = c[1]
	for cur: Dictionary in currencies(cid):
		for c: Dictionary in cur["coins"]:
			for k: String in ["short", "name"]:
				var w := str(c.get(k, "")).strip_edges().to_lower()
				if not w.is_empty():
					units[w] = Store.f(c["value"], 1.0)
	var sum := 0.0
	var any := false
	for m in RegEx.create_from_string("(\\d[\\d.,]*)\\s*([^\\d\\s,;+]*)").search_all(text.to_lower()):
		var v := _number(m.get_string(1))
		var unit := m.get_string(2).strip_edges()
		if unit.is_empty():
			sum += v * 100.0
		elif units.has(unit):
			sum += v * float(units[unit])
		else:
			continue
		any = true
	return sum if any else -1.0


## "1.000" and "1,000" are a thousand, "2,5" and "2.5" two and a half.
static func _number(s: String) -> float:
	s = s.rstrip(".,")
	if RegEx.create_from_string("^\\d{1,3}([.,]\\d{3})+$").search(s) != null:
		return s.replace(".", "").replace(",", "").to_float()
	return s.replace(",", ".").to_float()


## What a row costs here in copper pieces (-1 = its price is no number). haggle: 1 = as asked.
static func cost(cid: String, page_id: String, row: Dictionary, haggle: float = 1.0, level: Dictionary = {}) -> float:
	var base := parse_price(cid, str(row.get("price", "")))
	if base < 0.0:
		return -1.0
	var f := CampaignMoney.factor(level if not level.is_empty() else CampaignMoney.prices(cid, page_id), str(row["item"])) * haggle
	return base if is_equal_approx(f, 1.0) else float(GenEngine.round_price(base * f))


static func price_text(cid: String, page_id: String, cp: float) -> String:
	return CampaignMoney.text(money(cid, page_id)["coins"], cp) if cp >= 0.0 else "–"

# ================================================================ selling

## Sells `qty` of row `index`. opts: {who (character id, "" = nobody takes it on a sheet), party (paid from the party purse),
## haggle}. -> {ok, error, text}
static func sell(cid: String, page_id: String, index: int, qty: int, opts: Dictionary) -> Dictionary:
	var n := Notes.get_note(page_id)
	var list := rows(n)
	if index < 0 or index >= list.size() or qty < 1:
		return {"ok": false, "error": I18n.t("This ware is gone.")}
	var row: Dictionary = list[index]
	var have := str(row["qty"]).strip_edges()
	if have.is_valid_int() and have.to_int() < qty:
		return {"ok": false, "error": I18n.t("There are not that many left.")}
	var one := cost(cid, page_id, row, Store.f(opts.get("haggle", 1.0), 1.0))
	if one < 0.0:
		return {"ok": false, "error": I18n.t("“%s” has no price yet.") % row["item"]}
	var ch := Campaigns.get_character(str(opts.get("who", ""))) if not str(opts.get("who", "")).is_empty() else {}
	var party := bool(opts.get("party", false))
	if not party and ch.is_empty():
		return {"ok": false, "error": I18n.t("Choose who pays.")}
	var sum := one * float(qty)
	var purse := CampaignMoney.party_purse(cid) if party else CampaignMoney.character_purse(ch, cid)
	if not _pay(cid, page_id, purse, sum):
		return {"ok": false, "error": I18n.t("Not enough money: %s is needed.") % price_text(cid, page_id, sum)}
	if party:
		Campaigns.save_campaign(Campaigns.get_campaign(cid))
	else:
		Campaigns.save_character(ch)
	if not ch.is_empty() and bool(opts.get("keep", true)):
		NpcActions.give_to(Campaigns.get_character(str(ch["id"])), {"gold": 0.0, "items": "%d %s" % [qty, row["item"]]}, cid)
	if have.is_valid_int():
		row["qty"] = str(have.to_int() - qty)
		save(page_id, list)
	var who := str(ch["name"]) if not ch.is_empty() else I18n.t("The party")
	var text := I18n.t("%s buys %s for %s") % [who, ("%d × %s" % [qty, row["item"]]) if qty > 1 else str(row["item"]), price_text(cid, page_id, sum)]
	NpcActions._log("loot", "%s ([[%s]])" % [text, n["title"]])
	return {"ok": true, "error": "", "text": text}


## First with the money of the place, then with that of the world, then with any other the purse holds enough of.
static func _pay(cid: String, page_id: String, purse: Dictionary, cp: float) -> bool:
	var all: Array = [money(cid, page_id)] + currencies(cid)
	for cur: Dictionary in all:
		if CampaignMoney.pay(cur["coins"], purse, cp):
			return true
	return false

# ================================================================ filling the shelves

## Goods or a menu that fit the kind and the wealth of the place, at the usual prices.
static func generate(cid: String, page_id: String, seed_v: int = -1) -> Array:
	var wid := WorldPrefs.world_for(cid)
	var pages := WorldLocal.chain(wid, page_id)
	var n := Notes.get_note(page_id)
	var kind := AtlasTown.kind(str(Wiki.field(n, "category")))
	var sells := str(kind[5]) if not kind.is_empty() and not str(kind[5]).is_empty() else "general"
	var coins := CampaignMoney.coins_of(Wiki.section(wid, "currency", CampaignMoney.defaults()))
	var out: Array = []
	if sells == "menu":
		var w := AtlasTown.wealth(wid, pages)
		var tier: String = {"poor": "poor", "modest": "modest", "middle": "modest", "rich": "comfortable", "noble": "wealthy"}.get(str(w[0]) if not w.is_empty() else "middle", "modest")
		var t := GenEngine.tavern({"tier": tier}, seed_v)
		for r: Dictionary in (GenEngine.get_field(t, "menu").get("data", {}) as Dictionary).get("rows", []):
			out.append({"item": str(r["name"]), "ref": "", "price": CampaignMoney.text(coins, float(r["cp"])), "qty": ""})
		out.append({"item": I18n.t("Room for the night"), "ref": "", "price": CampaignMoney.text(coins, Store.f((GenEngine.get_field(t, "quality").get("data", {}) as Dictionary).get("room", 50), 50.0)), "qty": ""})
		return out
	var people := 0
	for pid in pages:
		people = maxi(people, Store.i(Wiki.field(Notes.get_note(pid), "population")))
	var shop := GenEngine.shop({"kind": sells, "settlement": "city" if people >= 5000 else ("village" if people > 0 and people < 1000 else "town")}, seed_v)
	for r: Dictionary in (GenEngine.get_field(shop, "stock").get("data", {}) as Dictionary).get("rows", []):
		out.append({"item": str(r["name"]), "ref": "", "price": CampaignMoney.text(coins, float(r["cp"])), "qty": str(r["qty"])})
	for r: Dictionary in (GenEngine.get_field(shop, "magic").get("data", {}) as Dictionary).get("rows", []):
		out.append({"item": str(r["name"]), "ref": "", "price": CampaignMoney.text(coins, float(r["gp"]) * 100.0), "qty": "1"})
	return out
