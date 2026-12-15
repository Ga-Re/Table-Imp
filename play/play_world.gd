class_name PlayWorldMap
extends PanelContainer
## The world map in the middle of the Play view, instead of the battle map (globe in the top bar, key W). The same panel as on
## the campaign page (AtlasPanel): journeys, days on the road, places, veil. The running scene stays as it is below it.
## What the players see does not change until the GM shows the map (⇧W, the button, or the start of a journey).

var panel: AtlasPanel

var _cid := ""


func _init() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.BG, 0, Color.TRANSPARENT, 0, 8, 8))


## Is there something to open for this campaign?
static func available(cid: String) -> bool:
	return not cid.is_empty() and CampaignSettings.module_on(cid, "atlas")


## The map the party is on, else the first one ("" = the campaign has none).
static func home_map(cid: String) -> String:
	var id := str((Atlas.state(cid)["party"] as Dictionary).get("map_id", ""))
	if Atlas.get_map(cid, id).is_empty():
		id = str(Atlas.maps(cid)[0]["id"]) if not Atlas.maps(cid).is_empty() else ""
	return id


func open(cid: String) -> void:
	if not available(cid):
		return
	if panel == null or _cid != cid:
		if panel != null:
			panel.queue_free()
		_cid = cid
		panel = AtlasPanel.new()
		panel.setup(cid)
		add_child(panel)
	visible = true
	var party: Dictionary = Atlas.state(cid)["party"]
	var id := home_map(cid)
	if id.is_empty():
		return
	if AtlasTrip.is_on(cid):
		id = str(AtlasTrip.of(cid)["map_id"])
	if panel.canvas.map_id != id:
		panel.show_map(id)
	if str(party.get("map_id", "")) == id and panel.canvas.is_zoomed():
		panel.canvas.centre_on(Store.v2(party["pos"]))
	if AtlasTrip.is_on(cid, id):
		panel.set_mode("measure")


func close() -> void:
	visible = false


## A world map of the running campaign is on the player display.
static func on_tv() -> bool:
	return Play.current_handout().get("atlas") is Dictionary


## ⇧W: show the world map to the players, or go back to the battle map.
func toggle_tv(cid: String) -> void:
	if on_tv():
		Play.clear_handout()
	elif visible and panel != null:
		panel.show_to_players()
	elif not home_map(cid).is_empty():
		AtlasPanel.present(cid, home_map(cid))
	else:
		App.toast(I18n.t("This campaign has no world map yet"), "info")
