class_name PurseEditor
extends VBoxContainer
## Coins of a purse with "Receive …" / "Pay …". Character: setup(cid, character), party purse: setup(cid).

var cid := ""
var character: Dictionary = {}           # {} = the party purse of the campaign
var on_change := Callable()              # character sheet: saves through its own path; else the purse saves itself

var _row: VBoxContainer
var _things: VBoxContainer
var _exchange: Button
var _total: Label
var _spins: Dictionary = {}


func setup(p_cid: String, p_character: Dictionary = {}, p_on_change: Callable = Callable()) -> void:
	cid = p_cid
	character = p_character
	on_change = p_on_change
	add_theme_constant_override("separation", UI.s(8))
	_row = UI.vbox([], 8)
	add_child(_row)
	_things = UI.vbox([], 4)
	add_child(_things)
	_total = UI.muted("")
	_total.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var buttons := UI.flow([UI.button(tr("Receive …"), "plus", _dialog.bind(true)), UI.button(tr("Pay …"), "minus", _dialog.bind(false), "", tr("Pays with the smallest coins first and gives change"))], 6)
	_exchange = UI.button(tr("Exchange …"), "refresh-cw", _exchange_dialog, "", tr("Changes coins into another currency of the world"))
	_exchange.name = "Exchange"
	buttons.add_child(_exchange)
	var add_thing := UI.button(tr("Valuable …"), "gem" if UI.has_icon("gem") else "plus", _thing_dialog, "", tr("Gems, art objects and other things of value"))
	add_thing.name = "AddThing"
	buttons.add_child(add_thing)
	if character.is_empty():
		buttons.add_child(UI.button(tr("Share out"), "users", share_out, "", tr("Every active character gets the same amount; the rest stays here")))
	buttons.add_child(_total)
	_total.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(buttons)
	refresh()


func purse() -> Dictionary:
	return CampaignMoney.party_purse(cid) if character.is_empty() else CampaignMoney.character_purse(character, cid)


func refresh() -> void:
	if _row == null:
		return
	if CampaignUi.text_focus_inside(_row):
		_show_total()
		return
	UI.clear(_row)
	_spins.clear()
	var list := CampaignMoney.currencies_of(cid)
	var here := str(CampaignMoney.local(cid)["id"])
	_exchange.visible = list.size() > 1
	for cur: Dictionary in list:
		var held := (cur["coins"] as Array).any(func(c: Dictionary) -> bool: return Store.i(purse().get(str(c["id"]), 0)) > 0)
		if not str(cur["id"]).is_empty() and not held and str(cur["id"]) != here:
			continue
		var flow := UI.flow([], 10)
		for c: Dictionary in cur["coins"]:
			flow.add_child(_coin(c))
		if list.size() > 1:
			var head := UI.muted(str(cur["name"]) + (" · " + tr("used here") if str(cur["id"]) == here and not here.is_empty() else ""))
			head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			_row.add_child(head)
		_row.add_child(flow)
	_fill_things()
	_show_total()


func _coin(c: Dictionary) -> Control:
	var id := str(c["id"])
	var sp := UI.spin(0, 9999999, 1, Store.f(purse().get(id, 0)), func(v: float) -> void:
		if int(v) > 0:
			purse()[id] = int(v)
		else:
			purse().erase(id)
		_show_total()
		_save())
	sp.custom_minimum_size.x = UI.s(92)
	_spins[id] = sp
	var l := UI.label(str(c["name"]), "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return UI.vbox([UI.hbox([CampaignMoney.icon(c, 14), l], 5), sp], 2)


func _fill_things() -> void:
	UI.clear(_things)
	for t: Dictionary in CampaignMoney.things(purse()):
		var id := str(t["id"])
		var name := UI.label("%s%s" % ["%d × " % Store.i(t["qty"]) if Store.i(t["qty"]) > 1 else "", t["name"]])
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		CampaignUi.ellipsis(name)
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var worth := UI.muted(CampaignMoney.text(CampaignMoney.coins(cid), Store.f(t["value"])))
		worth.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var linked := Notes.has_note(str(t.get("page", "")))
		var book := UI.icon_button("book-open", tr("Entry in the wiki") if linked else tr("No entry in the wiki yet"), Callable(), 14)
		book.name = "ThingPage"
		book.visible = not WorldPrefs.world_for(cid).is_empty()
		if not linked:
			book.modulate.a = 0.45
		book.pressed.connect(func() -> void: UI.context_menu(book, WorldEntries.good_menu(book, WorldPrefs.world_for(cid), t, func() -> void:
			_save()
			refresh.call_deferred())))
		_things.add_child(UI.hbox([name, worth, book, UI.button(tr("Sell …"), "", _sell_dialog.bind(id), "Flat"),
			UI.icon_button("x", tr("Remove one"), func() -> void:
				CampaignMoney.take_thing(purse(), id)
				_save()
				refresh.call_deferred(), 14)], 6))


func _sell_dialog(id: String) -> void:
	for t: Dictionary in CampaignMoney.things(purse()):
		if str(t["id"]) != id:
			continue
		var qty := UI.spin(1, Store.i(t["qty"]), 1, Store.i(t["qty"]))
		var percent := UI.spin(1, 500, 5, 100, Callable(), "%")
		UI.dialog(self, tr("Sell “%s”") % t["name"], UI.vbox([UI.form_row(tr("How many"), qty, 130), UI.form_row(tr("Of its worth"), percent, 130)], 8), func() -> void:
			sell(id, int(qty.value), percent.value), tr("Sell"), 340)


func sell(id: String, qty: int, percent: float = 100.0) -> void:
	for t: Dictionary in CampaignMoney.things(purse()).duplicate():
		if str(t["id"]) == id:
			var n := mini(qty, Store.i(t["qty"]))
			CampaignMoney.take_thing(purse(), id, n)
			CampaignMoney.give(CampaignMoney.local(cid)["coins"], purse(), Store.f(t["value"]) * n * percent / 100.0)
	_save()
	refresh()


func _thing_dialog() -> void:
	var name := UI.line_edit(tr("e.g. amber, silver bar, promissory note"), "")
	var value := UI.spin(0.01, 1000000, 0.01, 10.0, Callable(), " " + I18n.t("gp"))
	var qty := UI.spin(1, 9999, 1, 1)
	var box := UI.vbox([], 8)
	var wid := WorldPrefs.world_for(cid)
	var found := {"page": "", "name": ""}
	var goods: Array = CampaignSettings.section(cid, "currency", CampaignMoney.defaults())["goods"]
	if not goods.is_empty():
		var chips := UI.flow([], 4)
		for g: Dictionary in goods:
			var b := UI.button(str(g["name"]), "", func() -> void:
				name.text = str(g["name"])
				found.merge({"page": str(g.get("page", "")), "name": name.text}, true)
				value.value = Store.f(g["value"]) / 100.0, "Flat")
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			chips.add_child(b)
		box.add_child(chips)
	box.add_child(UI.form_row(tr("Name"), name, 130))
	box.add_child(UI.form_row(tr("Worth each"), value, 130))
	box.add_child(UI.form_row(tr("How many"), qty, 130))
	var make := UI.check(tr("Make an entry in the wiki"), false)
	make.name = "MakeEntry"
	make.tooltip_text = tr("If the wiki has an item of this name, it is linked.")
	if not wid.is_empty():
		var from := UI.button(tr("From the wiki …"), "book-open", Callable(), "Flat")
		from.name = "FromWiki"
		from.pressed.connect(func() -> void:
			LootEntryPicker.open(from, func(href: String, _name: String) -> void:
				var g := {"name": "", "value": value.value * 100.0, "page": WorldEntries.page_of_link(href)}
				WorldEntries.take_page(wid, g)
				name.text = str(g["name"])
				value.value = Store.f(g["value"]) / 100.0
				found.merge({"page": g["page"], "name": name.text}, true), wid))
		box.add_child(UI.hbox([make, UI.spacer(), from], 8))
	UI.dialog(self, tr("Add a valuable"), box, func() -> void:
		if not name.text.strip_edges().is_empty():
			var t := {"name": name.text.strip_edges(), "value": value.value * 100.0, "page": str(found["page"]) if str(found["name"]) == name.text else ""}
			if str(t["page"]).is_empty():
				t["page"] = WorldEntries.item_page(wid, str(t["name"]))
				if make.button_pressed and str(t["page"]).is_empty() and not WorldPrefs.refuse(wid):
					WorldEntries.make_good(wid, t)
			CampaignMoney.add_thing(purse(), str(t["name"]), Store.f(t["value"]), int(qty.value), str(t["page"]))
			_save()
			refresh(), tr("Add"), 420)


func _exchange_dialog() -> void:
	var list := CampaignMoney.currencies_of(cid)
	var held: Array = []
	for cur: Dictionary in list:
		for c: Dictionary in cur["coins"]:
			if Store.i(purse().get(str(c["id"]), 0)) > 0:
				held.append(["%s (%d)" % [c["name"], Store.i(purse()[str(c["id"])])], str(c["id"]), str(cur["id"])])
	if held.is_empty():
		App.toast(tr("There are no coins to exchange."), "info")
		return
	var here := str(CampaignMoney.local(cid)["id"])
	var now := {"coin": str(held[0][1]), "to": here if str(held[0][2]) != here else ("" if not here.is_empty() else str(list[1]["id"]))}
	var get_text := UI.muted("", true)
	get_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var count := UI.spin(1, 9999999, 1, Store.i(purse()[now["coin"]]))
	count.max_value = Store.i(purse()[now["coin"]])
	var tell := func(_v: Variant = null) -> void:
		var probe := {now["coin"]: int(count.value)}
		var got := CampaignMoney.change(cid, probe, now["coin"], int(count.value), now["to"])
		probe.erase(now["coin"])
		get_text.text = tr("You get: %s") % CampaignMoney.purse_text(CampaignMoney.all_coins(cid), probe) if got > 0.0 else tr("Too little to exchange.")
	count.value_changed.connect(tell)
	var from := UI.option(held.map(func(h: Array) -> Array: return [h[0], h[1]]), now["coin"], func(v: Variant) -> void:
		now["coin"] = str(v)
		count.max_value = Store.i(purse()[now["coin"]])
		count.value = count.max_value
		tell.call())
	var to := UI.option(list.map(func(c: Dictionary) -> Array: return [c["name"], c["id"]]), now["to"], func(v: Variant) -> void:
		now["to"] = str(v)
		tell.call())
	for o: OptionButton in [from, to]:
		o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	tell.call()
	UI.dialog(self, tr("Exchange money"), UI.vbox([UI.form_row(tr("From##exchange"), UI.hbox([count, from], 6), 130), UI.form_row(tr("Into"), to, 130), get_text], 10), func() -> void:
		if CampaignMoney.change(cid, purse(), now["coin"], int(count.value), now["to"]) > 0.0:
			_save()
			refresh(), tr("Exchange"), 440)


func _show_total() -> void:
	var list := CampaignMoney.coins(cid)
	_total.text = "= " + CampaignMoney.text(list, CampaignMoney.worth(CampaignMoney.all_coins(cid), purse()) + CampaignMoney.things_worth(purse()))


func _save() -> void:
	if on_change.is_valid():
		on_change.call()
	elif character.is_empty():
		Campaigns.save_campaign(Campaigns.get_campaign(cid))
	else:
		Campaigns.save_character(character)


func _dialog(receive: bool) -> void:
	var all := CampaignMoney.currencies_of(cid)
	var now := {"list": CampaignMoney.local(cid)["coins"]}
	var spins: Array = []
	var box := UI.vbox([], 8)
	var rows := UI.vbox([], 8)
	var fill := func() -> void:
		UI.clear(rows)
		spins.clear()
		for c: Dictionary in now["list"]:
			var sp := UI.spin(0, 9999999, 1, 0)
			spins.append(sp)
			rows.add_child(UI.form_row(str(c["name"]), sp, 130))
	if all.size() > 1:
		var pick := UI.option(all.map(func(c: Dictionary) -> Array: return [c["name"], c["id"]]), CampaignMoney.local(cid)["id"], func(v: Variant) -> void:
			now["list"] = CampaignMoney._pick(all, str(v))["coins"]
			fill.call())
		pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(UI.form_row(tr("Currency"), pick, 130))
	box.add_child(rows)
	fill.call()
	UI.dialog(self, tr("Receive money") if receive else tr("Pay"), box, func() -> void:
		var cp := 0.0
		for i in spins.size():
			cp += (spins[i] as SpinBox).value * Store.f(now["list"][i]["value"], 1.0)
		change(cp if receive else -cp, now["list"]), tr("Receive") if receive else tr("Pay"), 340)


## Receive (> 0) or pay (< 0) an amount in copper, in the coins of the world or of `coins`.
func change(cp: float, coins: Array = []) -> bool:
	var list := coins if not coins.is_empty() else CampaignMoney.coins(cid)
	if cp >= 0.0:
		CampaignMoney.give(list, purse(), cp)
	elif not CampaignMoney.pay(list, purse(), -cp):
		App.toast(tr("Not enough money: %s are missing.") % CampaignMoney.text(list, -cp - CampaignMoney.worth(list, purse())), "warning")
		return false
	_save()
	refresh()
	return true


func share_out() -> void:
	var each := CampaignMoney.share_out(cid)
	if each <= 0.0:
		App.toast(tr("There is nothing to share out, or the campaign has no active characters."), "info")
	else:
		App.toast(tr("Every character gets %s.") % CampaignMoney.text(CampaignMoney.coins(cid), each), "success")
	refresh()
