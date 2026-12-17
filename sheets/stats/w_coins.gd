extends SheetWidget
## Coins (design 4.4 "coins"): the character's purses, edited with the campaign's own coins (PurseEditor, as before).
## params.campaign "all" (default): one purse per unfinished campaign of the character (a "" purse without campaigns);
## "current": only the purse of the sheet's campaign (SheetSession.campaign_id(), else the "" purse).
## The purse editor changes the shared character dict in place; the session saves it (SheetSession.edited).

var _body: VBoxContainer


func _build() -> void:
	_body = UI.vbox([], 12)
	add_child(_body)


func refresh() -> void:
	if session == null or _body == null or CampaignUi.text_focus_inside(_body):
		return
	UI.clear(_body)
	var purses: Array = []          # [[campaign id, name]]
	if str(params.get("campaign", "all")) == "current":
		var cid := session.campaign_id()
		var c := Campaigns.get_campaign(cid) if not cid.is_empty() else {}
		purses.append([cid, str(c.get("name", ""))])
	else:
		for c: Dictionary in Campaigns.list_campaigns():
			if PeopleUtil.is_member(c, session.id) and str(c.get("status", "")) != "finished":
				purses.append([str(c["id"]), str(c.get("name", ""))])
		if purses.is_empty():
			purses = [["", ""]]
	for p: Array in purses:
		var ed := PurseEditor.new()
		ed.name = "Purse_" + (str(p[0]) if not str(p[0]).is_empty() else "none")
		ed.set_meta("campaign_id", str(p[0]))
		ed.setup(str(p[0]), session.doc, func() -> void: session.edited(["purses"]))
		if not editable():
			_lock(ed)
		if purses.size() > 1:
			var l := UI.label(str(p[1]), "Muted")
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			_body.add_child(UI.vbox([l, ed], 4))
		else:
			_body.add_child(ed)


## The purse editors shown (tests, host).
func editors() -> Array[PurseEditor]:
	var out: Array[PurseEditor] = []
	for n: Node in find_children("Purse_*", "", true, false):
		if n is PurseEditor:
			out.append(n)
	return out


func _lock(n: Node) -> void:
	for c: Node in n.get_children():
		if c is SpinBox:
			(c as SpinBox).editable = false
		elif c is BaseButton:
			(c as BaseButton).disabled = true
		_lock(c)
