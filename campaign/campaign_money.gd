class_name CampaignMoney
extends RefCounted
## Currency of a campaign and purses. campaign.settings.currency:
##   {preset: "standard" | "metals" | "gulden" | "custom", coins: [{id, name, short, value}]}
## value = worth in copper pieces of the rules (100 = one gold piece), so prices and loot can be converted.
## A purse is {coin id: amount}: the party purse is campaign.purse, a character has character.purses[campaign id]
## ("" = no campaign), because two campaigns can have different coins.

const PRESETS := [["Standard (copper, silver, electrum, gold, platinum)", "standard"], ["Copper, silver, gold", "metals"], ["Cents and guilders", "gulden"], ["Own currency", "custom"]]


static func defaults() -> Dictionary:
	return {"preset": "standard", "coins": []}


static func preset_coins(preset: String) -> Array:
	match preset:
		"metals":
			return [_coin("g", I18n.t("Gold"), I18n.t("gp"), 100), _coin("s", I18n.t("Silver"), I18n.t("sp"), 10), _coin("c", I18n.t("Copper"), I18n.t("cp"), 1)]
		"gulden":
			return [_coin("guilder", I18n.t("Guilder"), I18n.t("gl"), 100), _coin("cent", I18n.t("Cent"), I18n.t("ct"), 1)]
	return [_coin("pp", I18n.t("Platinum"), I18n.t("pp"), 1000), _coin("gp", I18n.t("Gold"), I18n.t("gp"), 100), _coin("ep", I18n.t("Electrum"), I18n.t("ep"), 50),
		_coin("sp", I18n.t("Silver"), I18n.t("sp"), 10), _coin("cp", I18n.t("Copper"), I18n.t("cp"), 1)]


static func _coin(id: String, name: String, short: String, value: float) -> Dictionary:
	return {"id": id, "name": name, "short": short, "value": value}


static func is_standard(cid: String) -> bool:
	return str(CampaignSettings.section(cid, "currency", defaults())["preset"]) == "standard"


## Coins of a campaign, most valuable first.
static func coins(cid: String) -> Array:
	return coins_of(CampaignSettings.section(cid, "currency", defaults()))


static func coins_of(cur: Dictionary) -> Array:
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
	return [] if cid.is_empty() or is_standard(cid) else coins(cid)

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
static func exchange(purse: Dictionary, old: Array, list: Array) -> Dictionary:
	var out := {}
	var ids := {}
	for c: Dictionary in list:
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
	var old := coins(cid)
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
		campaign["purse"] = exchange(campaign["purse"], old, list)
	for ch in Campaigns.list_characters():
		if ch.get("purses") is Dictionary and (ch["purses"] as Dictionary).get(cid) is Dictionary:
			ch["purses"][cid] = exchange(ch["purses"][cid], old, list)
			Campaigns.save_character(ch)
	Campaigns.save_campaign(campaign)


## Every active character gets the same share; what cannot be shared stays in the party purse. Returns the share in
## copper (0 = nothing to share).
static func share_out(cid: String) -> float:
	var list := coins(cid)
	var purse := party_purse(cid)
	var who := Campaigns.characters_of_campaign(cid).filter(func(ch: Dictionary) -> bool: return str(ch.get("status", "active")) == "active")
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
		if str(cur["preset"]) != "custom":
			return
		rows.add_child(UI.hbox([UI.min_size(UI.label(I18n.t("Coin"), "Small"), 150), UI.min_size(UI.label(I18n.t("Short"), "Small"), 70), UI.label(I18n.t("Worth in copper pieces (100 = 1 gold)"), "Small")], 6))
		for c: Dictionary in (cur["coins"] as Array):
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
				(cur["coins"] as Array).erase(c)
				(refs["fill"] as Callable).call_deferred()
				update.call(), 15)
			del.disabled = (cur["coins"] as Array).size() <= 1
			rows.add_child(UI.hbox([name, short, value, del], 6))
		rows.add_child(UI.button(I18n.t("Add coin"), "plus", func() -> void:
			(cur["coins"] as Array).append(_coin(Store.new_id(), I18n.t("New coin"), "", 10.0))
			(refs["fill"] as Callable).call_deferred()
			update.call(), "Flat"))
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
