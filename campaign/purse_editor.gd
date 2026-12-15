class_name PurseEditor
extends VBoxContainer
## Coins of a purse with "Receive …" / "Pay …". Character: setup(cid, character), party purse: setup(cid).

var cid := ""
var character: Dictionary = {}           # {} = the party purse of the campaign
var on_change := Callable()              # character sheet: saves through its own path; else the purse saves itself

var _row: HFlowContainer
var _total: Label
var _spins: Dictionary = {}


func setup(p_cid: String, p_character: Dictionary = {}, p_on_change: Callable = Callable()) -> void:
	cid = p_cid
	character = p_character
	on_change = p_on_change
	add_theme_constant_override("separation", UI.s(8))
	_row = UI.flow([], 10)
	add_child(_row)
	_total = UI.muted("")
	_total.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var buttons := UI.flow([UI.button(tr("Receive …"), "plus", _dialog.bind(true)), UI.button(tr("Pay …"), "minus", _dialog.bind(false), "", tr("Pays with the smallest coins first and gives change"))], 6)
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
	for c: Dictionary in CampaignMoney.coins(cid):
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
		_row.add_child(UI.vbox([l, sp], 2))
	_show_total()


func _show_total() -> void:
	var list := CampaignMoney.coins(cid)
	_total.text = "= " + CampaignMoney.text(list, CampaignMoney.worth(list, purse()))


func _save() -> void:
	if on_change.is_valid():
		on_change.call()
	elif character.is_empty():
		Campaigns.save_campaign(Campaigns.get_campaign(cid))
	else:
		Campaigns.save_character(character)


func _dialog(receive: bool) -> void:
	var list := CampaignMoney.coins(cid)
	var spins: Array = []
	var box := UI.vbox([], 8)
	for c: Dictionary in list:
		var sp := UI.spin(0, 9999999, 1, 0)
		spins.append(sp)
		box.add_child(UI.form_row(str(c["name"]), sp, 130))
	UI.dialog(self, tr("Receive money") if receive else tr("Pay"), box, func() -> void:
		var cp := 0.0
		for i in list.size():
			cp += (spins[i] as SpinBox).value * Store.f(list[i]["value"], 1.0)
		change(cp if receive else -cp), tr("Receive") if receive else tr("Pay"), 340)


## Receive (> 0) or pay (< 0) an amount in copper.
func change(cp: float) -> bool:
	var list := CampaignMoney.coins(cid)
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
