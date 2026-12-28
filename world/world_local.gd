class_name WorldLocal
extends RefCounted
## What applies in one part of a world: a region or a town, known by its wiki page. World settings "local":
##   {page id: {climate, money (id of a currency, "main" = the one of the world), price (percent), goods [{name, percent}], music, sounds [], weather,
##    wealth, safe_day, safe_night (steps of AtlasTown)}}
## What a page does not say comes from the region it lies in, then from the world. here() = where the party stands on the world map.

const EMPTY := {"climate": "", "money": "", "price": 0.0, "goods": [], "music": "", "sounds": [], "weather": "", "wealth": "", "safe_day": "", "safe_night": ""}

static var _here: Dictionary = {}        # cid -> [key, chain]


static func all(wid: String) -> Dictionary:
	return WorldPrefs.sec(wid, "local")


## The settings of one page (a copy, filled).
static func of(wid: String, page_id: String) -> Dictionary:
	var e: Variant = all(wid).get(page_id)
	return Model.fill((e as Dictionary).duplicate(true) if e is Dictionary else {}, EMPTY.duplicate(true))


static func put(wid: String, page_id: String, e: Dictionary) -> void:
	if WorldPrefs.refuse(wid) or page_id.is_empty():
		return
	var kept := {}
	for k: String in EMPTY:
		if e.get(k) != null and e[k] != EMPTY[k]:
			kept[k] = e[k]
	var s := all(wid)
	if kept.is_empty():
		s.erase(page_id)
	else:
		s[page_id] = kept
	Wiki.save_world(Wiki.get_world(wid))
	for c: Dictionary in Wiki.campaigns_of(wid):
		CampaignCalendar.moved(str(c["id"]))


## A page and what it lies in, the smallest first.
static func chain(wid: String, page_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	var at := page_id
	while not at.is_empty() and not out.has(at) and out.size() < 20:
		out.append(at)
		var n := Notes.get_note(at)
		var up := Wiki.parent_title(n) if not n.is_empty() else ""
		at = Wiki.find(wid, up) if not up.is_empty() else ""
	return out


## Where the party of a campaign stands: the place, its region, the larger one … ([] = not on a map).
static func here(cid: String) -> PackedStringArray:
	var wid := WorldPrefs.world_for(cid)
	if wid.is_empty() or Atlas.is_world(cid):
		return PackedStringArray()
	var party: Dictionary = Atlas.state(cid).get("party", {})
	if party.is_empty():
		return PackedStringArray()
	var key := "%s|%s|%d" % [App.workspace, party, Wiki.revision()]
	var old: Array = _here.get(cid, [])
	if not old.is_empty() and old[0] == key:
		return old[1]
	var out := chain(wid, _page_at(cid, str(party.get("map_id", "")), Store.v2(party.get("pos", [])), str(party.get("place_id", ""))))
	_here[cid] = [key, out]
	return out


static func _page_at(cid: String, map_id: String, pos: Vector2, place_id: String) -> String:
	var p := Atlas.get_place(cid, place_id) if not place_id.is_empty() else {}
	if not str(p.get("page_id", "")).is_empty():
		return str(p["page_id"])
	for r: Dictionary in AtlasLand.regions_around(cid, map_id, pos):
		if not str(r["page_id"]).is_empty():
			return str(r["page_id"])
	return str(AtlasNest.owner(cid, map_id).get("page_id", ""))      # the map of a town or region


## The first answer of the pages for a key; `fallback` when none says something. -> [value, page id]
static func find(wid: String, pages: PackedStringArray, key: String, fallback: Variant) -> Array:
	if not wid.is_empty():
		var s := all(wid)
		for pid in pages:
			var e: Variant = s.get(pid)
			if e is Dictionary and (e as Dictionary).has(key) and typeof(e[key]) == typeof(EMPTY[key]) and e[key] != EMPTY[key]:
				return [e[key], pid]
	return [fallback, ""]


static func value(cid: String, key: String, fallback: Variant) -> Variant:
	return find(WorldPrefs.world_for(cid), here(cid), key, fallback)[0]


static func title(page_id: String) -> String:
	return str(Notes.get_note(page_id).get("title", "")) if Notes.has_note(page_id) else ""


## "Climate: Arctic · prices 120 %" for lists.
static func summary(wid: String, page_id: String) -> String:
	var e := of(wid, page_id)
	var out := PackedStringArray()
	if not str(e["climate"]).is_empty():
		out.append(CalendarWeather.climate_label(str(e["climate"])))
	for s: Array in [[AtlasTown.WEALTH, "wealth", "%s"], [AtlasTown.SAFETY, "safe_day", "%s"], [AtlasTown.SAFETY, "safe_night", I18n.t("at night: %s")]]:
		var step := AtlasTown.step(s[0], str(e[s[1]]))
		if not step.is_empty():
			out.append(str(s[2]) % I18n.t(str(step[1])))
	if not str(e["money"]).is_empty():
		out.append(str(CampaignMoney.currency(wid, str(e["money"]))["name"]))
	if Store.f(e["price"]) > 0.0:
		out.append(I18n.t("prices %d %%") % roundi(Store.f(e["price"])))
	if not (e["goods"] as Array).is_empty():
		out.append(I18n.t("%d goods with their own price") % (e["goods"] as Array).size() if (e["goods"] as Array).size() > 1 else I18n.t("1 good with its own price"))
	if not str(e["music"]).is_empty() or not (e["sounds"] as Array).is_empty():
		out.append(I18n.t("music and sounds"))
	if not str(e["weather"]).is_empty():
		out.append(I18n.t("weather"))
	return " · ".join(out)


## Edits what applies in a region or town.
static func edit(owner: Node, wid: String, page_id: String) -> void:
	if WorldPrefs.refuse(wid):
		return
	var e := of(wid, page_id)
	var up := chain(wid, page_id).slice(1)
	var box := UI.vbox([], 10)
	box.name = "LocalForm"
	var rows := func(title_: String, c: Control, hint: String = "") -> void:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if not hint.is_empty():
			c.tooltip_text = hint
		box.add_child(UI.form_row(title_, c, 150))
	var around := func(key: String, shown: Callable) -> String:
		var f := find(wid, up, key, null)
		return I18n.t("As around it") if f[0] == null else I18n.t("As in %s: %s") % [title(str(f[1])), shown.call(f[0])]
	# ---- climate
	var climates: Array = [[around.call("climate", func(v: Variant) -> String: return CalendarWeather.climate_label(str(v))), ""]]
	for c: String in CalendarWeather.CLIMATES:
		climates.append([CalendarWeather.climate_label(c), c])
	var climate := UI.option(climates, str(e["climate"]), func(v: Variant) -> void: e["climate"] = str(v))
	climate.name = "LocalClimate"
	climate.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rows.call(I18n.t("Climate"), climate, I18n.t("The weather that develops while the party is here."))
	for v: Array in AtlasTownPages.value_options(wid, page_id, up):
		var o: OptionButton = v[2]
		o.item_selected.connect(func(_i: int) -> void: e[str(v[0])] = str(UI.option_value(o)))
		rows.call({"wealth": v[1], "safe_day": I18n.t("Safety by day"), "safe_night": I18n.t("Safety at night")}[v[0]], o)
	# ---- money
	var moneys: Array = [[around.call("money", func(v: Variant) -> String: return str(CampaignMoney.currency(wid, str(v))["name"])), ""]]
	for cur: Dictionary in CampaignMoney.currencies(wid):
		moneys.append([str(cur["name"]), "main" if str(cur["id"]).is_empty() else str(cur["id"])])
	var money := UI.option(moneys, str(e["money"]), func(v: Variant) -> void: e["money"] = str(v))
	money.name = "LocalMoney"
	money.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rows.call(I18n.t("Currency"), money, I18n.t("Shops and loot name this currency. You add currencies in the settings of the world."))
	# ---- prices
	var level := UI.spin(5, 1000, 5, Store.f(e["price"]) if Store.f(e["price"]) > 0.0 else Store.f(find(wid, up, "price", 100.0)[0]), func(v: float) -> void: e["price"] = v)
	level.name = "LocalPrice"
	level.suffix = "%"
	level.editable = Store.f(e["price"]) > 0.0
	var own := UI.check(I18n.t("Own price level"), level.editable, func(on: bool) -> void:
		level.editable = on
		e["price"] = level.value if on else 0.0)
	own.name = "OwnPrice"
	rows.call(I18n.t("Prices"), UI.hbox([own, UI.expand(level, true, false)], 8), I18n.t("100 % = the prices of the rules. Shops from the generator count with it."))
	var goods := UI.vbox([], 4)
	var refs := {}
	refs["fill"] = func() -> void:
		UI.clear(goods)
		for g: Dictionary in e["goods"]:
			var name := UI.line_edit(I18n.t("e.g. rope, sword, potion"), str(g.get("name", "")), func(t: String) -> void: g["name"] = t)
			name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var pc := UI.spin(5, 2000, 5, Store.f(g.get("percent", 200.0), 200.0), func(v: float) -> void: g["percent"] = v, "%")
			goods.add_child(UI.hbox([name, pc, UI.icon_button("trash-2", I18n.t("Remove"), func() -> void:
				(e["goods"] as Array).erase(g)
				(refs["fill"] as Callable).call_deferred(), 15)], 6))
		goods.add_child(UI.hbox([UI.button(I18n.t("Scarce or cheap good"), "plus", func() -> void:
			(e["goods"] as Array).append({"name": "", "percent": 200.0})
			(refs["fill"] as Callable).call_deferred(), "Flat")]))
	(refs["fill"] as Callable).call()
	rows.call(I18n.t("Goods"), goods, I18n.t("Every ware whose name contains the word costs this much of its usual price here."))
	WorldMood.rows(box, e, around)
	UI.dialog(owner, I18n.t("What applies in %s") % title(page_id), box, func() -> void:
		e["goods"] = (e["goods"] as Array).filter(func(g: Dictionary) -> bool: return not str(g["name"]).strip_edges().is_empty())
		put(wid, page_id, e), I18n.t("Save"), 520)


## The line on the card of a region or a place.
static func card_row(owner: Node, wid: String, page_id: String) -> Control:
	var text := summary(wid, page_id)
	var b := UI.button(I18n.t("Climate, money, mood …") if text.is_empty() else text, "sliders-horizontal", func() -> void: edit(owner, wid, page_id), "Flat",
		I18n.t("What applies here and not in the rest of the world: climate, currency, prices, music and sounds"))
	b.name = "LocalRow"
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return b
