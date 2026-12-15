class_name PlayGenPanel
extends PlayPanel
## Dock tab "Generators" (wave 7, KEY playint, F5): the quick generators of gen/ (GenQuickPopup) — a name,
## an NPC, loot, a rumour or a tavern in two clicks (tab + button). Notes go to the running campaign,
## "Add to scene" targets the scene running in Play, loot and hooks follow the party's tier.

var quick: GenQuickPopup
var _hint: Label


func setup() -> void:
	Play.scene_changed.connect(invalidate)
	quick = GenQuickPopup.new()
	quick.setup(_opts())
	add_child(quick)
	_hint = UI.muted(tr("Results can be saved as notes of the campaign or added to the running scene."), true)
	add_child(_hint)


func rebuild() -> void:
	quick.setup(_opts())


func _opts() -> Dictionary:
	var cid := str(Play.active_campaign().get("id", ""))
	var o := {"tier": party_tier(cid)}
	if not cid.is_empty():
		o["campaign_id"] = cid
	return o


## Treasure tier of the campaign's party: average level of the active characters → t1 (1–4), t2 (5–10),
## t3 (11–16), t4 (17+). "t1" without characters.
static func party_tier(campaign_id: String) -> String:
	var sum := 0
	var n := 0
	if not campaign_id.is_empty():
		for ch in Campaigns.characters_of_campaign(campaign_id):
			if str(ch.get("status", "active")) == "active":
				sum += maxi(1, Store.i(ch.get("level", 1), 1))
				n += 1
	var lvl := float(sum) / n if n > 0 else 1.0
	if lvl >= 17.0:
		return "t4"
	if lvl >= 11.0:
		return "t3"
	if lvl >= 5.0:
		return "t2"
	return "t1"
