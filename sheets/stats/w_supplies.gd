extends SheetWidget
## Supplies (design 4.4 "supplies"): the counters the campaigns' house rules track (ammunition, rations – CampaignRules
## .supplies) for the unfinished campaigns of the character. Table state (flat keys `ammo`, `rations`).

const H := preload("res://sheets/stats/stat_kit.gd")

var _flow: HFlowContainer


func _build() -> void:
	_flow = UI.flow([], 10)
	_flow.name = "Supplies"
	add_child(_flow)


func refresh() -> void:
	if session == null or _flow == null or PeopleUtil.has_focus_inside(_flow):
		return
	UI.clear(_flow)
	var fields := {}
	for c: Dictionary in Campaigns.list_campaigns():
		if PeopleUtil.is_member(c, session.id) and str(c.get("status", "")) != "finished":
			for f: Array in CampaignRules.supplies(str(c["id"])):
				fields[str(f[0])] = str(f[1])
	if fields.is_empty():
		_flow.add_child(UI.muted(I18n.t("No supplies tracked: the campaign house rules for ammunition and rations are off."), true))
		return
	for key: String in fields:
		var sp := UI.spin(0, 9999, 1, float(Store.i(session.doc.get(key, 0))), func(v: float) -> void:
			if int(v) != Store.i(session.doc.get(key, 0)):
				H.report(session.set_value(key, int(v))))
		sp.name = "Supply_" + key
		sp.custom_minimum_size.x = UI.s(84)
		sp.editable = editable()
		_flow.add_child(H.field(str(fields[key]), sp))
