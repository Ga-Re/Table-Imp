extends SheetWidget
## Campaign membership (design 4.4 "campaigns"): a chip per campaign; switching one adds or removes the character. The
## membership lives in the campaign (Campaigns.save_campaign); coins and supplies of the sheet follow through the session's
## campaign change.

const H := preload("res://sheets/stats/stat_kit.gd")

var _flow: HFlowContainer


func _build() -> void:
	_flow = UI.flow([], 6)
	_flow.name = "Campaigns"
	add_child(_flow)


func refresh() -> void:
	if session == null or _flow == null:
		return
	UI.clear(_flow)
	var campaigns := Campaigns.list_campaigns()
	if campaigns.is_empty():
		_flow.add_child(UI.muted(I18n.t("No campaigns yet. You create campaigns under “Campaigns”."), true))
		return
	for c: Dictionary in campaigns:
		var cid := str(c["id"])
		var chip := UI.chip(str(c.get("name", "")), PeopleUtil.is_member(c, session.id), func(on: bool) -> void: set_campaign(cid, on))
		PeopleUtil.style_chip(chip)
		chip.name = "Campaign_" + cid
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		chip.tooltip_text = I18n.t("Character takes part in this campaign")
		chip.disabled = not editable()
		_flow.add_child(chip)


## Adds (on) or removes the character from a campaign (host hook _set_campaign). -> true when the membership changed.
func set_campaign(campaign_id: String, on: bool) -> bool:
	var c: Dictionary = Campaigns.get_campaign(campaign_id)
	if c.is_empty() or session == null:
		return false
	session.flush()                       # the membership derives player_ids from the saved player
	if not PeopleUtil.set_membership(c, session.id, on):
		return false
	Campaigns.save_campaign(c)
	return true
