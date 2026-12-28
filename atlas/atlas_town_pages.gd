class_name AtlasTownPages
extends RefCounted
## Cards and windows for towns: kind, opening hours, goods and battle map of a place; wealth, safety and rule of a district;
## the colours of the districts; which kinds of places are shown.


static func _plain(c: Control) -> Control:
	c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return c


static func _wide(b: Button) -> Button:
	AtlasTray._flat(b)
	return b

# ================================================================ card of a place

## Kind, opening hours, goods, battle map (null = the place has no page).
static func place(panel: AtlasPanel, p: Dictionary) -> Control:
	var cid := panel.cid
	var n := AtlasTown.page_of(p)
	if n.is_empty():
		return null
	var pid := str(n["id"])
	var locked := WorldPrefs.locked_for(cid)
	var key := AtlasTown.kind_of(p)
	var k := AtlasTown.kind(key)
	var rows := UI.vbox([], 2)
	rows.name = "TownRows"
	var items: Array = [[I18n.t("No kind"), ""]]
	for f: Array in (WikiTpl.find_field(WikiTpl.get_tpl(Atlas.world_of(cid), "location"), "category").get("sources", [{}])[0] as Dictionary).get("options", []):
		items.append([I18n.t(str(f[1])), str(f[0])])
	if not key.is_empty() and not items.any(func(i: Array) -> bool: return i[1] == key):
		items.append([key, key])
	var pick := UI.option(items, key, func(v: Variant) -> void: AtlasTown.set_kind(cid, Atlas.get_place(cid, str(p["id"])), str(v)))
	pick.name = "PlaceKind"
	pick.fit_to_longest_item = false
	pick.clip_text = true
	_plain(pick)
	pick.disabled = locked
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_child(UI.form_row(I18n.t("Kind##place"), pick, 84))
	var sells := not k.is_empty() and not str(k[5]).is_empty()
	var hours := AtlasTown.hours_text(cid, n)
	if not hours.is_empty() or not k.is_empty() and not locked:
		var b := _wide(UI.button(hours if not hours.is_empty() else I18n.t("Opening hours …"), "clock", hours_dialog.bind(panel, pid), "Flat",
			"%s\n%s" % [I18n.t("Opening hours"), Wiki.field(n, "hours")] if not hours.is_empty() else ""))
		b.name = "Hours"
		b.disabled = locked
		rows.add_child(b)
	var wares := AtlasShop.rows(n)
	if not wares.is_empty() or sells:
		var menu := not k.is_empty() and str(k[5]) == "menu"
		var text := I18n.t("Menu and prices") if menu else I18n.t("Goods and prices")
		var b := _wide(UI.button("%s (%d)" % [text, wares.size()] if not wares.is_empty() else text + " …", "coins", shop.bind(panel, pid), "Flat"))
		b.name = "Wares"
		rows.add_child(b)
	if not locked and not k.is_empty() and not AtlasBuild.has_staff(p):
		var b := _wide(UI.button(I18n.t("Find owner and staff …"), "users", AtlasBuildPages.people.bind(panel, str(p["id"])), "Flat", I18n.t("The app suggests people for this place.")))
		b.name = "FindStaff"
		rows.add_child(b)
	var map_item := AtlasTown.battle_map(cid, n)
	if not map_item.is_empty():
		var line: Array = []
		if panel.of_world():
			line.append(_wide(UI.button(str(Library.get_item(map_item).get("name", "")), "swords", func() -> void: App.navigate("map_editor", {"map_id": map_item}), "Flat", I18n.t("Battle map of this place"))))
		else:
			line.append(_wide(UI.button(I18n.t("Play on its battle map"), "swords", func() -> void: _play(panel, str(p["id"])), "Flat",
				"%s\n%s" % [Library.get_item(map_item).get("name", ""), I18n.t("Makes a scene here when there is none yet and starts it.")])))
		line[0].name = "BattleMap"
		if not locked:
			line.append(UI.icon_button("x", I18n.t("Take the battle map away from here (the map itself stays)"), func() -> void:
				AtlasTown.set_battle_map(cid, pid, "")
				panel.fill_card(), 14))
		rows.add_child(UI.hbox(line, 2))
	elif not locked and (not k.is_empty() or key in ["building", "dungeon"]):
		var chosen := func(it: Dictionary) -> void:
			if it.is_empty():
				return
			if str(it.get("kind", "")) == "map":
				AtlasTown.set_battle_map(cid, pid, str(it["id"]))
				panel.fill_card()
				return
			CampaignOps.map_for_asset(panel, it, func(m: Dictionary, _new: bool) -> void:
				if not m.is_empty() and is_instance_valid(panel):
					AtlasTown.set_battle_map(cid, pid, str(m["id"]))
					panel.fill_card(), str(p["name"]))
		var b := _wide(UI.button(I18n.t("Battle map …"), "swords", func() -> void: AssetPicker.pick_map(panel, chosen, I18n.t("Battle map")), "Flat",
			I18n.t("The map a fight here is played on. One click then makes the scene.")))
		b.name = "AddBattleMap"
		rows.add_child(b)
	return rows


static func _play(panel: AtlasPanel, place_id: String) -> void:
	var sc := AtlasTown.scene_at(panel.cid, Atlas.get_place(panel.cid, place_id))
	if not sc.is_empty():
		CampaignOps.start_scene(sc)
		App.navigate("play", {})


static func hours_dialog(panel: AtlasPanel, page_id: String) -> void:
	if panel._refused():
		return
	var cid := panel.cid
	var n := Notes.get_note(page_id)
	var def := CampaignCalendar.defn(cid) if not Atlas.is_world(cid) else CampaignCalendar.defn(CampaignCalendar.for_world(Atlas.world_of(cid)))
	var hours := UI.line_edit("08:00–12:00, 14:00–18:00", str(Wiki.field(n, "hours")))
	hours.name = "HoursField"
	hours.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := UI.vbox([UI.form_row(I18n.t("Open##hours"), hours, 110), UI.muted(I18n.t("Several times with commas. “22:00–04:00” goes past midnight. Empty = nobody minds the time."), true)], 10)
	var words := AtlasTown.closed_words(n)
	var closed := UI.flow([], 4)
	closed.name = "ClosedDays"
	var boxes: Array = []
	if not CalendarDef.is_counter(def):
		for d: Variant in def["weekdays"]:
			var c := UI.chip(str(d), words.has(str(d).to_lower()))
			_plain(c)
			c.set_meta("word", str(d))
			boxes.append(c)
			closed.add_child(c)
	var feast := UI.chip(I18n.t("Festivals"), AtlasTown.rests_on_feasts(n))
	feast.set_meta("word", I18n.t("Festivals"))
	boxes.append(feast)
	closed.add_child(feast)
	box.add_child(UI.form_row(I18n.t("Closed on"), UI.expand(closed, true, false), 110))
	UI.dialog(panel, I18n.t("Opening hours of %s") % n["title"], box, func() -> void:
		var now := Notes.get_note(page_id)
		if now.is_empty():
			return
		Wiki.set_field(now, "hours", hours.text.strip_edges(), false)
		Wiki.set_field(now, "closed", ", ".join(PackedStringArray(boxes.filter(func(c: Button) -> bool: return c.button_pressed).map(func(c: Button) -> String: return str(c.get_meta("word"))))), false)
		Notes.save_note(now)
		panel.canvas.forget_town()
		panel.fill_card(), I18n.t("Save"), 480)

# ================================================================ goods

## The window of a shop: the list with what things cost here, selling (campaign), editing and filling it.
static func shop(panel: AtlasPanel, page_id: String) -> AcceptDialog:
	var cid := panel.cid
	var n := Notes.get_note(page_id)
	if n.is_empty():
		return null
	var locked := WorldPrefs.locked_for(cid)
	var sale := not panel.of_world()
	var menu := AtlasShop.is_menu(page_id)
	var st := {"edit": AtlasShop.rows(n).is_empty() and not locked, "who": "", "party": false, "keep": not menu, "haggle": 100.0, "list": []}
	var box := UI.vbox([], 10)
	box.name = "ShopForm"
	var refs := {}
	var level := CampaignMoney.prices(cid, page_id)
	var percent := CampaignMoney.factor({"percent": level["percent"]}, "") * 100.0
	var head := UI.vbox([], 6)
	box.add_child(head)
	var status := AtlasTown.hours_text(cid, n)
	var info := PackedStringArray()
	if not status.is_empty():
		info.append(status)
	if not is_equal_approx(percent, 100.0):
		info.append(I18n.t("Prices here: %d %%") % roundi(percent))
	if not info.is_empty():
		head.add_child(_plain(UI.muted(" · ".join(info), true)))
	var pay := UI.vbox([], 6)
	box.add_child(pay)
	var list := UI.vbox([], 2)
	list.name = "ShopRows"
	var scroll := UI.scroll(UI.margin(list, 0, 0, 0))
	scroll.custom_minimum_size.y = UI.s(300)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	var foot := UI.flow([], 6)
	box.add_child(foot)
	var who_has := func() -> String:
		var ch := Campaigns.get_character(str(st["who"])) if not str(st["who"]).is_empty() else {}
		var purse := CampaignMoney.party_purse(cid) if bool(st["party"]) else (CampaignMoney.character_purse(ch, cid) if not ch.is_empty() else {})
		return CampaignMoney.purse_text(CampaignMoney.all_coins(cid), purse)
	refs["pay"] = func() -> void:
		UI.clear(pay)
		if not sale or bool(st["edit"]):
			return
		var people: Array = CampaignOps.party_of(cid).map(func(ch: Dictionary) -> Array: return [str(ch["name"]), str(ch["id"])])
		if str(st["who"]).is_empty() and not people.is_empty():
			st["who"] = people[0][1]
		var who := UI.option(people if not people.is_empty() else [[I18n.t("No characters yet"), ""]], st["who"], func(v: Variant) -> void:
			st["who"] = str(v)
			(refs["pay"] as Callable).call_deferred())
		who.name = "Buyer"
		_plain(who)
		var purse := UI.option([[I18n.t("From the own purse"), false], [I18n.t("From the party purse"), true]], st["party"], func(v: Variant) -> void:
			st["party"] = bool(v)
			(refs["pay"] as Callable).call_deferred())
		purse.name = "Purse"
		var haggle := UI.spin(10, 300, 5, float(st["haggle"]), func(v: float) -> void:
			st["haggle"] = v
			(refs["rows"] as Callable).call_deferred(), "%")
		haggle.tooltip_text = I18n.t("Haggling: 90 % = a tenth off the prices here")
		pay.add_child(UI.flow([UI.label(I18n.t("Buys:")), who, purse, haggle], 8))
		var has := _plain(UI.muted("%s: %s" % [I18n.t("In the purse"), who_has.call()]))
		has.name = "PurseText"
		var keep := UI.check(I18n.t("Goes on the sheet"), bool(st["keep"]), func(on: bool) -> void: st["keep"] = on)
		pay.add_child(UI.flow([has, keep], 16))
	refs["rows"] = func() -> void:
		UI.clear(list)
		if bool(st["edit"]):
			_edit_rows(list, st, refs)
			return
		var rows := AtlasShop.rows(Notes.get_note(page_id))
		if rows.is_empty():
			list.add_child(UI.muted(I18n.t("Nothing for sale yet."), true))
		for i in rows.size():
			var r: Dictionary = rows[i]
			var cp := AtlasShop.cost(cid, page_id, r, float(st["haggle"]) / 100.0, level)
			var name := _plain(UI.label(str(r["item"])))
			(name as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var price := _plain(UI.label(AtlasShop.price_text(cid, page_id, cp) if cp >= 0.0 else str(r["price"])))
			price.tooltip_text = I18n.t("Usual price: %s") % r["price"]
			price.mouse_filter = Control.MOUSE_FILTER_STOP
			var left := _plain(UI.min_size(UI.muted(("× " + str(r["qty"])) if not str(r["qty"]).is_empty() else ""), 40))
			var line: Array = [name, left, price]
			if sale:
				var gone := str(r["qty"]) == "0"
				var b := UI.button(I18n.t("Sold out") if gone else I18n.t("Sell"), "", func() -> void:
					var res := AtlasShop.sell(cid, page_id, i, 1, {"who": st["who"], "party": st["party"], "keep": st["keep"], "haggle": float(st["haggle"]) / 100.0})
					App.toast(str(res["text"]) if res["ok"] else str(res["error"]), "success" if res["ok"] else "warning")
					(refs["pay"] as Callable).call_deferred()
					(refs["rows"] as Callable).call_deferred())
				b.name = "Sell%d" % i
				b.disabled = gone or cp < 0.0
				line.append(b)
			list.add_child(UI.hbox(line, 10))
	refs["foot"] = func() -> void:
		UI.clear(foot)
		if sale:
			var phones := UI.check(I18n.t("Players see the offer on their phones"), AtlasOrders.is_open(cid, page_id), func(on: bool) -> void: AtlasOrders.set_open(cid, page_id, on))
			phones.name = "OnPhones"
			phones.tooltip_text = I18n.t("They have to know the place and its map must be released. Whoever wants to buy something asks you first.")
			foot.add_child(phones)
		if locked:
			return
		var fill := UI.button(I18n.t("Fill the shelves") if not menu else I18n.t("Write a menu"), "dices", func() -> void:
			var made := AtlasShop.generate(cid, page_id)
			if bool(st["edit"]):
				st["list"] = (st["list"] as Array).filter(func(r: Dictionary) -> bool: return not str(r["item"]).strip_edges().is_empty()) + made
			else:
				AtlasShop.save(page_id, AtlasShop.rows(Notes.get_note(page_id)) + made)
			(refs["rows"] as Callable).call(), "", I18n.t("Adds goods that fit the kind and the wealth of the place"))
		fill.name = "FillShelves"
		var edit := UI.button(I18n.t("Done##shop") if bool(st["edit"]) else I18n.t("Edit the list"), "check" if bool(st["edit"]) else "pencil", func() -> void:
			if bool(st["edit"]):
				AtlasShop.save(page_id, st["list"])
			st["edit"] = not bool(st["edit"])
			st["list"] = AtlasShop.rows(Notes.get_note(page_id))
			for k: String in ["pay", "rows", "foot"]:
				(refs[k] as Callable).call_deferred())
		edit.name = "EditGoods"
		foot.add_child(edit)
		foot.add_child(fill)
	st["list"] = AtlasShop.rows(n)
	for k: String in ["pay", "rows", "foot"]:
		(refs[k] as Callable).call()
	var dlg := UI.dialog(panel, str(n["title"]), box, Callable(), I18n.t("Close"), 560)
	dlg.visibility_changed.connect(func() -> void:
		if not dlg.visible:
			if bool(st["edit"]) and not locked:
				AtlasShop.save(page_id, st["list"])
			if is_instance_valid(panel):
				panel.fill_card.call_deferred())
	return dlg


static func _edit_rows(list: VBoxContainer, st: Dictionary, refs: Dictionary) -> void:
	list.add_child(UI.hbox([UI.expand(UI.label(I18n.t("Item##wares"), "Small"), true, false), UI.min_size(UI.label(I18n.t("Usual price"), "Small"), 120), UI.min_size(UI.label(I18n.t("Qty##wares"), "Small"), 60), UI.min_size(Control.new(), 24)], 6))
	for r: Dictionary in st["list"]:
		var item := UI.line_edit(I18n.t("Item##wares"), str(r["item"]), func(t: String) -> void:
			r["item"] = t
			r["ref"] = "")
		item.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var price := UI.line_edit(I18n.t("e.g. 2 gp"), str(r["price"]), func(t: String) -> void: r["price"] = t)
		var qty := UI.line_edit("∞", str(r["qty"]), func(t: String) -> void: r["qty"] = t)
		qty.tooltip_text = I18n.t("Empty = never runs out")
		for e: Array in [[price, 120], [qty, 60]]:
			(e[0] as Control).custom_minimum_size.x = UI.s(e[1])
			(e[0] as Control).size_flags_horizontal = Control.SIZE_FILL
		list.add_child(UI.hbox([item, price, qty, UI.icon_button("x", I18n.t("Remove"), func() -> void:
			(st["list"] as Array).erase(r)
			(refs["rows"] as Callable).call_deferred(), 14)], 6))
	var add := UI.button(I18n.t("Another ware"), "plus", func() -> void:
		(st["list"] as Array).append({"item": "", "ref": "", "price": "", "qty": ""})
		(refs["rows"] as Callable).call_deferred(), "Flat")
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	list.add_child(add)

# ================================================================ districts

## Wealth, safety and rule of a district.
static func district(panel: AtlasPanel, r: Dictionary) -> Control:
	var cid := panel.cid
	var wid := Atlas.world_of(cid)
	var pid := str(r["page_id"])
	var box := UI.vbox([], 6)
	box.name = "District"
	if pid.is_empty():
		return box
	var up := WorldLocal.chain(wid, pid).slice(1)
	for e: Array in value_options(wid, pid, up):
		var key := str(e[0])
		var o: OptionButton = e[2]
		o.item_selected.connect(func(_i: int) -> void:
			var now := WorldLocal.of(wid, pid)
			now[key] = str(UI.option_value(o))
			WorldLocal.put(wid, pid, now)
			panel.canvas.forget_town()
			panel.fill_card.call_deferred())
		box.add_child(UI.form_row(str(e[1]), o, 84))
	var who := AtlasTown.rulers(pid)
	var names := ", ".join(PackedStringArray(who.map(func(w: Dictionary) -> String: return str(w["title"]))))
	var b := UI.button(names if not names.is_empty() else I18n.t("Nobody yet …"), "crown", pick_ruler.bind(panel, pid), "Flat", I18n.t("Faction, house or person that has the say here"))
	b.name = "Ruler"
	_wide(b)
	var line: Array = [b]
	if not who.is_empty():
		line.append(UI.icon_button("x", I18n.t("Remove"), func() -> void:
			AtlasTown.set_ruler(pid, "")
			panel.canvas.forget_town()
			panel.fill_card(), 14))
	box.add_child(UI.form_row(I18n.t("Ruled by"), UI.expand(UI.hbox(line, 2), true, false), 84))
	return box


## [[key of WorldLocal, label, OptionButton]] for wealth and safety, with what applies around it as the first choice.
static func value_options(wid: String, page_id: String, up: PackedStringArray) -> Array:
	var e := WorldLocal.of(wid, page_id)
	var out: Array = []
	for v: Array in [["wealth", I18n.t("Wealth"), AtlasTown.WEALTH, I18n.t("Shops here take over its prices.")], ["safe_day", I18n.t("By day"), AtlasTown.SAFETY, I18n.t("How likely an encounter is while the party walks here")],
			["safe_night", I18n.t("At night"), AtlasTown.SAFETY, I18n.t("How likely an encounter is while the party walks here")]]:
		var key := str(v[0])
		var f := WorldLocal.find(wid, up, key, "")
		var around := AtlasTown.step(v[2], str(f[0]))
		var none := I18n.t("Not set") if key != "safe_night" else I18n.t("As by day")
		var items: Array = [[none if around.is_empty() else I18n.t("As in %s: %s") % [WorldLocal.title(str(f[1])), I18n.t(str(around[1]))], ""]]
		for s: Array in v[2]:
			items.append([I18n.t(str(s[1])) + (" (%d %%)" % roundi(s[2]) if key == "wealth" else ""), s[0]])
		var o := UI.option(items, str(e[key]))
		o.name = "Local_" + key
		_plain(o)
		o.tooltip_text = str(v[3])
		o.fit_to_longest_item = false
		o.clip_text = true
		o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		out.append([key, v[1], o])
	return out


static func pick_ruler(panel: AtlasPanel, page_id: String) -> void:
	if panel._refused():
		return
	var wid := Atlas.world_of(panel.cid)
	var rows: Array = []
	for k: String in ["faction", "house", "npc", "enemy"]:
		for n: Dictionary in Wiki.pages(wid, k):
			rows.append({"id": str(n["id"]), "name": str(n["title"]), "text": "%s · %s" % [n["title"], I18n.t(str(WikiTplStd.get_template(k)["label"]))]})
	NpcPicker._pick(panel, I18n.t("Who has the say here?"), I18n.t("Search …"), rows, I18n.t("There are no factions or people in the wiki yet."), func(row: Dictionary) -> void:
		AtlasTown.set_ruler(page_id, str(row["id"]))
		panel.canvas.forget_town()
		panel.fill_card())


## What the regions of the map are coloured by, with its legend.
static func paint_row(panel: AtlasPanel) -> Control:
	var cv := panel.canvas
	var o := UI.option(AtlasTown.PAINTS.map(func(p: Array) -> Array: return [I18n.t(str(p[1])), p[0]]), cv.paint, func(v: Variant) -> void:
		cv.paint = str(v)
		panel.fill_card.call_deferred())
	o.name = "Paint"
	o.fit_to_longest_item = false
	o.clip_text = true
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := UI.vbox([UI.form_row(I18n.t("Colours##atlas"), o, 84)], 6)
	if not cv.paint.is_empty():
		var legend := UI.flow([], 10)
		legend.name = "Legend"
		for l: Array in cv.painted_by()["legend"]:
			var dot := ColorRect.new()
			dot.color = l[1]
			dot.custom_minimum_size = UI.sv(12, 12)
			dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			legend.add_child(UI.hbox([dot, _plain(UI.label(str(l[0]), "Small"))], 5))
		if legend.get_child_count() == 0:
			legend.add_child(UI.muted(I18n.t("No region says anything about this yet."), true))
		box.add_child(legend)
	return box

# ================================================================ kinds shown

## Symbols of the kinds on this map; a click hides or shows them (null = fewer than two kinds).
static func kinds_row(cv: AtlasCanvas) -> Control:
	var count := {}
	for p: Dictionary in Atlas.places_of(cv.cid, cv.map_id):
		var k := AtlasTown.kind_of(p)
		if not AtlasTown.kind(k).is_empty():
			count[k] = int(count.get(k, 0)) + 1
	if count.size() < 2:
		return null
	var row := UI.flow([], 2)
	row.name = "Kinds"
	for k: Array in AtlasTown.KINDS:
		var key := str(k[0])
		if not count.has(key):
			continue
		var b := UI.tool_button(str(k[2]), "%s (%d)\n%s" % [I18n.t(str(k[1])), count[key], I18n.t("Click to show or hide them on the map")], null)
		b.name = "Kind_" + key
		b.set_pressed_no_signal(not cv.hidden_kinds.has(key))
		b.toggled.connect(func(on: bool) -> void: cv.hide_kind(key, not on))
		row.add_child(b)
	return row
