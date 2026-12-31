class_name CampaignMoney
extends RefCounted
## Currency of a campaign and purses. campaign.settings.currency:
##   {preset: "standard" | "metals" | "gulden" | "custom", coins: [{id, name, short, value}]}
##   further keys: show "split" | "lead" (amounts in one coin: "12.5 gp"), lead (its id), per_lb (so many coins weigh 1 lb, 0 = nothing),
##   foreign [{id, name, coins, fee}] = other currencies of the world (WorldLocal says where), goods [{id, name, value, page}] = valuables to pick from
##   (page = their entry in the wiki, WorldEntries)
## A coin may have color and asset (its picture). Gems and other valuables lie in the purse under THINGS: [{id, name, value, qty, page}].
## value = worth in copper pieces of the rules (100 = one gold piece), so prices and loot can be converted.
## A purse is {coin id: amount}: the party purse is campaign.purse, a character has character.purses[campaign id]
## ("" = no campaign), because two campaigns can have different coins.

const PRESETS := [["Standard (copper, silver, electrum, gold, platinum)", "standard"], ["Copper, silver, gold", "metals"], ["Cents and guilders", "gulden"], ["Own currency", "custom"]]


const THINGS := "_things"
const COLORS := {"pp": "#cfd8dc", "gp": "#e2b13c", "g": "#e2b13c", "guilder": "#e2b13c", "ep": "#b9c7a0", "sp": "#b8bcc4", "s": "#b8bcc4", "cp": "#b87333", "c": "#b87333", "cent": "#b87333"}

static var at_page := ""                 # generators: the coins of this region or town instead of where the party is


static func defaults() -> Dictionary:
	return {"preset": "standard", "coins": [], "show": "split", "lead": "", "per_lb": 0.0, "foreign": [], "goods": []}


static func preset_coins(preset: String) -> Array:
	match preset:
		"metals":
			return [_coin("g", I18n.t("Gold"), I18n.t("gp"), 100), _coin("s", I18n.t("Silver"), I18n.t("sp"), 10), _coin("c", I18n.t("Copper"), I18n.t("cp"), 1)]
		"gulden":
			return [_coin("guilder", I18n.t("Guilder"), I18n.t("gl"), 100), _coin("cent", I18n.t("Cent"), I18n.t("ct"), 1)]
	return [_coin("pp", I18n.t("Platinum"), I18n.t("pp"), 1000), _coin("gp", I18n.t("Gold"), I18n.t("gp"), 100), _coin("ep", I18n.t("Electrum"), I18n.t("ep"), 50),
		_coin("sp", I18n.t("Silver"), I18n.t("sp"), 10), _coin("cp", I18n.t("Copper"), I18n.t("cp"), 1)]


static func _coin(id: String, name: String, short: String, value: float) -> Dictionary:
	return {"id": id, "name": name, "short": short, "value": value, "color": str(COLORS.get(id, "#e2b13c"))}


static func is_standard(cid: String) -> bool:
	var cur := CampaignSettings.section(cid, "currency", defaults())
	return str(cur["preset"]) == "standard" and str(cur["show"]) != "lead"


## Coins of a campaign, most valuable first.
static func coins(cid: String) -> Array:
	return coins_of(CampaignSettings.section(cid, "currency", defaults()))


static func coins_of(cur: Dictionary) -> Array:
	var list := _coins_of(cur)
	if str(cur.get("show", "")) != "lead":
		return list
	var lead := str(cur.get("lead", ""))
	if not list.any(func(c: Dictionary) -> bool: return str(c["id"]) == lead):
		lead = str((list[1] if list.size() > 2 else list[0])["id"])
	return list.map(func(c: Dictionary) -> Dictionary: return c.merged({"lead": true}) if str(c["id"]) == lead else c)


static func _coins_of(cur: Dictionary) -> Array:
	var preset := str(cur.get("preset", "standard"))
	if preset != "custom":
		return preset_coins(preset)
	var out: Array = []
	for c: Variant in (cur.get("coins", []) if cur.get("coins") is Array else []):
		if c is Dictionary and Store.f((c as Dictionary).get("value", 0.0)) > 0.0 and not str((c as Dictionary).get("id", "")).is_empty():
			out.append(c)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.f(a["value"]) > Store.f(b["value"]))
	return out if not out.is_empty() else preset_coins("standard")


## Coins the generators use: the running campaign or the one chosen there. [] = the standard coins.
static func generator_coins() -> Array:
	var cid := GenActions.default_campaign()
	if cid.is_empty():
		return []
	var here := local(cid, at_page)
	if not str(here["id"]).is_empty():
		return here["coins"]
	return [] if is_standard(cid) else coins(cid)

# ================================================================ several currencies

## The currencies of a world: [{id "" = the one of the world, name, coins, fee}].
static func currencies(wid: String) -> Array:
	return _currencies(Wiki.section(wid, "currency", defaults()))


static func currencies_of(cid: String) -> Array:
	return _currencies(CampaignSettings.section(cid, "currency", defaults()))


static func _currencies(cur: Dictionary) -> Array:
	var out: Array = [{"id": "", "name": I18n.t("Currency of the world"), "coins": coins_of(cur), "fee": 0.0}]
	for f: Variant in cur["foreign"]:
		if f is Dictionary and (f as Dictionary).get("coins") is Array:
			var list := ((f as Dictionary)["coins"] as Array).filter(func(c: Variant) -> bool: return c is Dictionary and Store.f((c as Dictionary).get("value")) > 0.0)
			list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.f(a["value"]) > Store.f(b["value"]))
			if not list.is_empty():
				out.append({"id": str(f.get("id", "")), "name": str(f.get("name", "")), "coins": list, "fee": Store.f(f.get("fee"))})
	return out


## One currency of a world ("main" or unknown = the one of the world).
static func currency(wid: String, id: String) -> Dictionary:
	return _pick(currencies(wid), id)


static func _pick(list: Array, id: String) -> Dictionary:
	for c: Dictionary in list:
		if str(c["id"]) == id:
			return c
	return list[0]


## What people pay with where the party is (page_id: in that region or town).
static func local(cid: String, page_id: String = "") -> Dictionary:
	var wid := WorldPrefs.world_for(cid)
	var pages := WorldLocal.here(cid) if page_id.is_empty() else WorldLocal.chain(wid, page_id)
	return _pick(currencies_of(cid), str(WorldLocal.find(wid, pages, "money", "main")[0]))


## The coins of every currency of a campaign.
static func all_coins(cid: String) -> Array:
	var out: Array = []
	for c: Dictionary in currencies_of(cid):
		out.append_array(c["coins"])
	return out


## Changes `count` coins `coin` of the purse into another currency. The fee is the higher one of both. Returns the worth received in copper.
static func change(cid: String, purse: Dictionary, coin: String, count: int, to: String) -> float:
	var from := {}
	var target := _pick(currencies_of(cid), to)
	var fee := Store.f(target["fee"])
	for cur: Dictionary in currencies_of(cid):
		for c: Dictionary in cur["coins"]:
			if str(c["id"]) == coin and from.is_empty():
				from = c
				fee = maxf(fee, Store.f(cur["fee"]))
	var n := mini(count, Store.i(purse.get(coin, 0)))
	if from.is_empty() or n <= 0:
		return 0.0
	var list: Array = target["coins"]
	var got := split(list, float(n) * Store.f(from["value"], 1.0) * (1.0 - clampf(fee, 0.0, 100.0) / 100.0))
	if got.is_empty():
		return 0.0
	purse[coin] = Store.i(purse[coin]) - n
	for id: String in got:
		purse[id] = Store.i(purse.get(id, 0)) + int(got[id])
	return worth(list, got)

# ================================================================ prices of a place

## What things cost in a region or town, or where the party is: {percent, goods [{name, percent}], place (its name)}.
static func prices(cid: String, page_id: String = "") -> Dictionary:
	var wid := WorldPrefs.world_for(cid)
	var pages := WorldLocal.here(cid) if page_id.is_empty() else WorldLocal.chain(wid, page_id)
	var level := WorldLocal.find(wid, pages, "price", 100.0)
	var goods := WorldLocal.find(wid, pages, "goods", [])
	var state := AtlasNews.of(cid, pages)
	return {"percent": Store.f(level[0], 100.0) * AtlasTown.wealth_factor(wid, pages) * (Store.f(state["price"], 100.0) / 100.0 if not state.is_empty() else 1.0), "goods": goods[0], "place": WorldLocal.title(pages[0]) if not pages.is_empty() else ""}


## The factor for one ware (prices()): the level of the place times the one of the first good its name contains.
static func factor(level: Dictionary, ware: Variant) -> float:
	var f := Store.f(level.get("percent", 100.0), 100.0) / 100.0
	var names := " ".join(PackedStringArray((ware if ware is Array else [ware]).map(func(x: Variant) -> String: return str(x)))).to_lower()
	for g: Variant in level.get("goods", []):
		var word := str((g as Dictionary).get("name", "")).strip_edges().to_lower() if g is Dictionary else ""
		if not word.is_empty() and names.contains(word):
			return f * Store.f(g.get("percent", 100.0), 100.0) / 100.0
	return f

# ================================================================ gems and valuables

static func things(purse: Dictionary) -> Array:
	return purse[THINGS] if purse.get(THINGS) is Array else []


## page: its entry in the wiki ("" = none).
static func add_thing(purse: Dictionary, name: String, value: float, qty: int = 1, page: String = "") -> void:
	if not purse.get(THINGS) is Array:
		purse[THINGS] = []
	for t: Dictionary in purse[THINGS]:
		if str(t["name"]) == name and is_equal_approx(Store.f(t["value"]), value) and (page.is_empty() or str(t.get("page", "")) in ["", page]):
			t["qty"] = Store.i(t["qty"]) + qty
			if not page.is_empty():
				t["page"] = page
			return
	(purse[THINGS] as Array).append({"id": Store.new_id(), "name": name, "value": value, "qty": qty, "page": page})


## Takes `qty` of a thing out; an empty list goes too.
static func take_thing(purse: Dictionary, id: String, qty: int = 1) -> void:
	for t: Dictionary in things(purse).duplicate():
		if str(t["id"]) == id:
			t["qty"] = Store.i(t["qty"]) - qty
			if Store.i(t["qty"]) <= 0:
				(purse[THINGS] as Array).erase(t)
	if things(purse).is_empty():
		purse.erase(THINGS)


static func things_worth(purse: Dictionary) -> float:
	var sum := 0.0
	for t: Dictionary in things(purse):
		sum += Store.f(t["value"]) * float(Store.i(t["qty"]))
	return sum


## What the coins of a character weigh in lb (0 = coins weigh nothing in this world).
static func weight(cid: String, ch: Dictionary) -> float:
	if cid.is_empty() or not ch.get("purses") is Dictionary or not (ch["purses"] as Dictionary).get(cid) is Dictionary:
		return 0.0
	var per := Store.f(CampaignSettings.section(cid, "currency", defaults())["per_lb"])
	if per <= 0.0:
		return 0.0
	var n := 0
	for c: Dictionary in all_coins(cid):
		n += Store.i((ch["purses"][cid] as Dictionary).get(str(c["id"]), 0))
	return snappedf(float(n) / per, 0.01)

# ================================================================ amounts

static func short_of(c: Dictionary) -> String:
	var s := str(c.get("short", "")).strip_edges()
	return s if not s.is_empty() else str(c.get("name", ""))


## Fewest coins for an amount in copper; what is smaller than the smallest coin is rounded.
static func split(list: Array, cp: float) -> Dictionary:
	var out := {}
	var rest := maxf(0.0, cp)
	for i in list.size():
		var v := Store.f(list[i]["value"], 1.0)
		var n := roundi(rest / v) if i == list.size() - 1 else floori(rest / v + 0.0001)
		if n > 0:
			out[str(list[i]["id"])] = n
			rest -= float(n) * v
	return out


static func worth(list: Array, purse: Dictionary) -> float:
	var sum := 0.0
	for c: Dictionary in list:
		sum += Store.f(purse.get(str(c["id"]), 0)) * Store.f(c["value"], 1.0)
	return sum


static func purse_text(list: Array, purse: Dictionary) -> String:
	var parts := PackedStringArray()
	for c: Dictionary in list:
		var n := Store.i(purse.get(str(c["id"]), 0))
		if n > 0:
			parts.append("%s %s" % [GenEngine.num(n), short_of(c)])
	return " ".join(parts) if not parts.is_empty() else "0 " + short_of(list[list.size() - 1])


static func text(list: Array, cp: float) -> String:
	for c: Dictionary in list:
		if bool(c.get("lead", false)):
			return "%s %s" % [CampaignUnits.decimal(snappedf(cp / Store.f(c["value"], 1.0), 0.01)), short_of(c)]
	return purse_text(list, split(list, cp))


static func give(list: Array, purse: Dictionary, cp: float) -> void:
	var add := split(list, cp)
	for id: String in add:
		purse[id] = Store.i(purse.get(id, 0)) + int(add[id])


## Pays `cp` out of the purse: small coins first, change comes back. False (nothing taken) when it is not enough.
static func pay(list: Array, purse: Dictionary, cp: float) -> bool:
	if cp <= 0.0:
		return true
	if worth(list, purse) + 0.0001 < cp:
		return false
	var rest := cp
	for i in range(list.size() - 1, -1, -1):
		var id := str(list[i]["id"])
		var v := Store.f(list[i]["value"], 1.0)
		var n := mini(Store.i(purse.get(id, 0)), ceili(rest / v - 0.0001))
		if n > 0:
			purse[id] = Store.i(purse[id]) - n
			rest -= float(n) * v
		if rest <= 0.0001:
			break
	if rest < -0.0001:
		give(list, purse, -rest)
	return true


## The purse after the currency changed: coins that still exist stay, the others are exchanged.
## others: coins that also still exist (other currencies of the world).
static func exchange(purse: Dictionary, old: Array, list: Array, others: Array = []) -> Dictionary:
	var out := {}
	if not things(purse).is_empty():
		out[THINGS] = purse[THINGS]
	var ids := {}
	for c: Dictionary in list + others:
		ids[str(c["id"])] = true
	var rest := 0.0
	for c: Dictionary in old:
		var n := Store.i(purse.get(str(c["id"]), 0))
		if n <= 0:
			continue
		if ids.has(str(c["id"])):
			out[str(c["id"])] = n
		else:
			rest += float(n) * Store.f(c["value"], 1.0)
	if rest > 0.0:
		give(list, out, rest)
	return out

# ================================================================ purses

static func party_purse(cid: String) -> Dictionary:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty():
		return {}
	if not (c.get("purse") is Dictionary):
		c["purse"] = {}
	return c["purse"]


static func character_purse(ch: Dictionary, cid: String) -> Dictionary:
	if not (ch.get("purses") is Dictionary):
		ch["purses"] = {}
	var all: Dictionary = ch["purses"]
	if not (all.get(cid) is Dictionary):
		all[cid] = {}
	return all[cid]


## New currency for the WORLD of a campaign: the party purses and the character purses of all its campaigns are exchanged.
static func set_currency(campaign: Dictionary, cur: Dictionary) -> void:
	var cid := str(campaign["id"])
	var old := all_coins(cid)
	var sec := CampaignSettings.section(cid, "currency", defaults())
	sec.merge(cur.duplicate(true), true)
	var list := coins_of(sec)
	var w := Wiki.world_of(cid)
	if not w.is_empty():
		Wiki.save_world(w)
	var all: Array = Wiki.campaigns_of(str(w.get("id", ""))) if not w.is_empty() else []
	if not all.any(func(c: Dictionary) -> bool: return str(c["id"]) == cid):
		all.append(campaign)
	for c: Dictionary in all:
		exchange_campaign(campaign if str(c["id"]) == cid else c, old, list)


## The party purse and the character purses of a campaign from coins `old` into coins `list` (saves).
static func exchange_campaign(campaign: Dictionary, old: Array, list: Array) -> void:
	var cid := str(campaign["id"])
	if campaign.get("purse") is Dictionary:
		campaign["purse"] = exchange(campaign["purse"], old, list, all_coins(cid))
	for ch in Campaigns.list_characters():
		if ch.get("purses") is Dictionary and (ch["purses"] as Dictionary).get(cid) is Dictionary:
			ch["purses"][cid] = exchange(ch["purses"][cid], old, list, all_coins(cid))
			Campaigns.save_character(ch)
	Campaigns.save_campaign(campaign)


## Every active character that is here tonight gets the same share; what cannot be shared stays in the party purse. Returns the share in
## copper (0 = nothing to share).
static func share_out(cid: String) -> float:
	var list := coins(cid)
	var purse := party_purse(cid)
	var who := CampaignOps.present_of(cid)
	if who.is_empty():
		return 0.0
	var small := Store.f(list[list.size() - 1]["value"], 1.0)
	var each := floorf(worth(list, purse) / float(who.size()) / small + 0.0001) * small
	if each <= 0.0 or not pay(list, purse, each * float(who.size())):
		return 0.0
	for ch: Dictionary in who:
		give(list, character_purse(ch, cid), each)
		Campaigns.save_character(ch)
	Campaigns.save_campaign(Campaigns.get_campaign(cid))
	return each

# ================================================================ form

## The coins of one currency as rows. refill: builds them again after one came or went.
static func coin_rows(rows: VBoxContainer, list: Array, update: Callable, refill: Callable) -> void:
	rows.add_child(UI.hbox([UI.min_size(UI.label("", "Small"), 74), UI.min_size(UI.label(I18n.t("Coin"), "Small"), 150), UI.min_size(UI.label(I18n.t("Short"), "Small"), 70), UI.label(I18n.t("Worth in copper pieces (100 = 1 gold)"), "Small")], 6))
	for c: Dictionary in list:
		var color := UI.color_button(str(c.get("color", "#e2b13c")), func(hex: String) -> void:
			c["color"] = hex
			update.call())
		color.custom_minimum_size = Vector2(UI.s(34), UI.s(30))
		color.tooltip_text = I18n.t("Colour of the coin")
		var chosen := func(item: Dictionary) -> void:
			if not item.is_empty():
				c["asset"] = str(item.get("id", ""))
				refill.call_deferred()
				update.call()
		var well := AnimThumb.well_button(22, I18n.t("Picture of the coin (right-click removes it)"), func() -> void: AssetPicker.pick(rows, {"kind": "image"}, chosen, I18n.t("Picture of the coin")), "image-plus")
		(well.get_meta("thumb") as AnimThumb).asset = str(c.get("asset", ""))
		AssetPicker.drop_on(well, {"kind": "image"}, chosen)
		well.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_RIGHT and c.has("asset"):
				c.erase("asset")
				refill.call_deferred()
				update.call())
		var name := UI.line_edit(I18n.t("Name"), str(c["name"]), func(t: String) -> void:
			c["name"] = t
			update.call())
		var short := UI.line_edit("", str(c["short"]), func(t: String) -> void:
			c["short"] = t
			update.call())
		name.custom_minimum_size.x = UI.s(150)
		name.size_flags_horizontal = Control.SIZE_FILL
		short.custom_minimum_size.x = UI.s(70)
		short.size_flags_horizontal = Control.SIZE_FILL
		var value := UI.spin(0.01, 1000000.0, 0.01, Store.f(c["value"], 1.0), func(v: float) -> void:
			c["value"] = v
			update.call())
		var del := UI.icon_button("trash-2", I18n.t("Remove coin"), func() -> void:
			list.erase(c)
			refill.call_deferred()
			update.call(), 15)
		del.disabled = list.size() <= 1
		for x: Control in [color, name, short, value, del]:
			x.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		rows.add_child(UI.hbox([color, well, name, short, value, del], 6))
	var more := UI.button(I18n.t("Add coin"), "plus", func() -> void:
		list.append(_coin(Store.new_id(), I18n.t("New coin"), "", 10.0))
		refill.call_deferred()
		update.call(), "Flat")
	more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	rows.add_child(more)


## A coin as a small picture: its own or a disc in its colour.
static func icon(c: Dictionary, px: float = 16.0) -> Control:
	if not str(c.get("asset", "")).is_empty():
		var t := AnimThumb.make(px)
		t.asset = str(c["asset"])
		return t
	var disc := Control.new()
	disc.custom_minimum_size = Vector2.ONE * UI.s(px)
	disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var col := Color.from_string(str(c.get("color", "")), Color("#e2b13c"))
	disc.draw.connect(func() -> void:
		var r := disc.size.y / 2.0
		disc.draw_circle(Vector2(r, r), r, col.darkened(0.35), true, -1.0, true)
		disc.draw_circle(Vector2(r, r), r * 0.8, col, true, -1.0, true)
		disc.draw_arc(Vector2(r, r), r * 0.52, 0, TAU, 24, col.lightened(0.35), maxf(1.0, r * 0.12), true))
	return disc


## Form that edits `cur` in place and calls changed() (wizard, settings tab).
static func form(cur: Dictionary, changed: Callable) -> Control:
	Model.fill(cur, defaults())
	var rows := UI.vbox([], 6)
	var sample := UI.muted("", true)
	sample.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var refs := {"fill": Callable()}
	var update := func() -> void:
		sample.text = I18n.t("Example: 12 gold, 5 silver = %s") % text(coins_of(cur), 1250.0)
		changed.call()
	var fill := func() -> void:
		UI.clear(rows)
		if str(cur["preset"]) == "custom":
			coin_rows(rows, cur["coins"], update, refs["fill"])
	refs["fill"] = fill
	var pick := UI.option(PRESETS.map(func(p: Array) -> Array: return [I18n.t(str(p[0])), p[1]]), str(cur["preset"]), func(v: Variant) -> void:
		if str(v) == "custom" and (cur["coins"] as Array).is_empty():
			cur["coins"] = preset_coins(str(cur["preset"]) if str(cur["preset"]) != "standard" else "metals")      # start from something usable
		cur["preset"] = str(v)
		fill.call()
		update.call())
	pick.name = "CurrencyPreset"
	fill.call()
	sample.text = I18n.t("Example: 12 gold, 5 silver = %s") % text(coins_of(cur), 1250.0)
	return UI.vbox([pick, rows, sample], 8)


## What goes beyond the coins of the world: display, weight, other currencies, valuables (world settings). Edits `cur` in place.
static func more_rows(cur: Dictionary, changed: Callable, again: Callable) -> Array:
	Model.fill(cur, defaults())
	var lead: Array = [[I18n.t("Split: %s") % text(_coins_of(cur), 1250.0), ""]]
	for c: Dictionary in _coins_of(cur):
		lead.append([I18n.t("Everything in %s: %s") % [c["name"], text([c.merged({"lead": true})], 1250.0)], str(c["id"])])
	var show := UI.option(lead, str(cur["lead"]) if str(cur["show"]) == "lead" else "", func(v: Variant) -> void:
		cur["show"] = "split" if str(v).is_empty() else "lead"
		cur["lead"] = str(v)
		changed.call())
	show.name = "MoneyShow"
	show.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	show.custom_minimum_size.x = UI.s(290)
	var per := UI.spin(1, 1000, 1, Store.f(cur["per_lb"]) if Store.f(cur["per_lb"]) > 0.0 else 50.0, func(v: float) -> void:
		cur["per_lb"] = v
		changed.call())
	per.name = "CoinWeight"
	per.editable = Store.f(cur["per_lb"]) > 0.0
	var heavy := UI.check(I18n.t("Coins weigh something"), per.editable, func(on: bool) -> void:
		per.editable = on
		cur["per_lb"] = per.value if on else 0.0
		changed.call())
	heavy.name = "CoinsWeigh"
	return [SettingsKit.row(I18n.t("Show amounts"), I18n.t("Prices, loot and the total of a purse."), show),
		SettingsKit.row(I18n.t("Weight"), I18n.t("Counts towards what a character carries. In the rules 50 coins weigh 1 lb."), UI.hbox([heavy, per, UI.label(I18n.t("coins = 1 lb"))], 8))]


## book(currency) -> a button for its wiki entry.
static func foreign_rows(cur: Dictionary, changed: Callable, again: Callable, book: Callable = Callable()) -> Array:
	var out: Array = []
	for f: Dictionary in cur["foreign"]:
		var name := UI.line_edit(I18n.t("Name of the currency"), str(f.get("name", "")), func(t: String) -> void:
			f["name"] = t
			changed.call())
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var fee := UI.spin(0, 90, 1, Store.f(f.get("fee")), func(v: float) -> void:
			f["fee"] = v
			changed.call(), "%")
		var rate := UI.muted("", true)
		rate.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var tell := func() -> void:
			var parts := PackedStringArray()
			for c: Dictionary in f["coins"]:
				parts.append("1 %s = %s" % [c["name"], text(coins_of(cur), Store.f(c["value"]))])
			rate.text = " · ".join(parts)
		var rows := UI.vbox([], 6)
		var refs := {}
		var update := func() -> void:
			tell.call()
			changed.call()
		refs["fill"] = func() -> void:
			UI.clear(rows)
			coin_rows(rows, f["coins"], update, refs["fill"])
		(refs["fill"] as Callable).call()
		tell.call()
		var line: Array = [name, UI.label(I18n.t("Exchange fee")), fee]
		if book.is_valid():
			line.append(book.call(f))
		line.append(UI.icon_button("trash-2", I18n.t("Remove currency"), func() -> void:
			(cur["foreign"] as Array).erase(f)
			changed.call()
			again.call(), 15))
		out.append(UI.margin(UI.vbox([UI.hbox(line, 8), rows, rate], 8), 14))
	var more := UI.button(I18n.t("Another currency"), "plus", func() -> void:
		(cur["foreign"] as Array).append({"id": Store.new_id(), "name": I18n.t("New currency"), "fee": 5.0, "coins": [_coin(Store.new_id(), I18n.t("Crown"), I18n.t("cr##coin"), 100.0), _coin(Store.new_id(), I18n.t("Penny"), I18n.t("p##coin"), 5.0)]})
		changed.call()
		again.call(), "Flat")
	more.name = "AddCurrency"
	more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	out.append(UI.margin(more, 10))
	return out


## wid: the world, for the entries in the wiki.
static func goods_rows(cur: Dictionary, changed: Callable, again: Callable, wid: String = "") -> Array:
	var out: Array = []
	for g: Dictionary in cur["goods"]:
		var name := UI.line_edit(I18n.t("e.g. amber, silver bar, promissory note"), str(g.get("name", "")), func(t: String) -> void:
			g["name"] = t
			changed.call())
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var value := UI.spin(0.01, 1000000, 0.01, Store.f(g.get("value")) / 100.0, func(v: float) -> void:
			g["value"] = v * 100.0
			changed.call(), " " + I18n.t("gp"))
		value.custom_minimum_size.x = UI.s(130)
		var line: Array = [name, value]
		if not wid.is_empty():
			var linked := Notes.has_note(str(g.get("page", "")))
			var book := UI.icon_button("book-open", I18n.t("Entry in the wiki: %s") % Notes.get_note(str(g["page"]))["title"] if linked else I18n.t("No entry in the wiki yet"), Callable(), 15)
			book.name = "GoodPage_%d" % (cur["goods"] as Array).find(g)
			if not linked:
				book.modulate.a = 0.45
			book.pressed.connect(func() -> void: UI.context_menu(book, WorldEntries.good_menu(book, wid, g, func() -> void:
				changed.call()
				again.call())))
			line.append(book)
		line.append(UI.icon_button("trash-2", I18n.t("Remove"), func() -> void:
			(cur["goods"] as Array).erase(g)
			changed.call()
			again.call(), 15))
		out.append(UI.margin(UI.hbox(line, 8), 10))
	var more := UI.button(I18n.t("Valuable"), "plus", func() -> void:
		(cur["goods"] as Array).append({"id": Store.new_id(), "name": "", "value": 1000.0, "page": ""})
		changed.call()
		again.call(), "Flat")
	more.name = "AddGood"
	var buttons := UI.flow([more], 6)
	if not wid.is_empty():
		var from := UI.button(I18n.t("From the wiki …"), "book-open", Callable(), "Flat", I18n.t("An item of the wiki becomes a valuable to pick from"))
		from.name = "GoodFromWiki"
		from.pressed.connect(func() -> void:
			LootEntryPicker.open(from, func(href: String, _name: String) -> void:
				var id := WorldEntries.page_of_link(href)
				if id.is_empty() or (cur["goods"] as Array).any(func(g: Dictionary) -> bool: return str(g.get("page", "")) == id):
					return
				var g := {"id": Store.new_id(), "name": "", "value": 1000.0, "page": id}
				WorldEntries.take_page(wid, g)
				(cur["goods"] as Array).append(g)
				changed.call()
				again.call(), wid))
		buttons.add_child(from)
		var bare := (cur["goods"] as Array).filter(func(g: Dictionary) -> bool: return not str(g.get("name", "")).strip_edges().is_empty() and not Notes.has_note(str(g.get("page", ""))))
		if bare.size() > 1:
			var every := UI.button(I18n.t("Entries for all (%d)") % bare.size(), "book", func() -> void:
				if WorldPrefs.refuse(wid):
					return
				for g: Dictionary in bare:
					WorldEntries.make_good(wid, g)
				changed.call()
				again.call(), "Flat", I18n.t("Every valuable without an entry gets one in the wiki"))
			every.name = "GoodPages"
			buttons.add_child(every)
	out.append(UI.margin(buttons, 10))
	return out
