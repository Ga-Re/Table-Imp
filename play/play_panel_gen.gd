class_name PlayGenPanel
extends PlayPanel
## Dock tab "Generators" (wave 7, KEY playint, F5): the quick generators of gen/ (GenQuickPopup) — a name,
## an NPC, loot, a rumour or a tavern in two clicks (tab + button). Notes go to the running campaign,
## "Add to scene" targets the scene running in Play, loot and hooks follow the party's tier.

var quick: GenQuickPopup
var _hint: Label
var _loot_all: Button
var _scene_loot: Button


func setup() -> void:
	Play.scene_changed.connect(invalidate)
	# loot (December 2026): the defeated of this fight and the scene's treasure, one click each
	_loot_all = UI.button(tr("Loot the defeated"), "package", func() -> void: PlayLoot.loot_defeated(self), "",
		tr("Rolls the loot tables of every defeated creature that was not looted yet"))
	_scene_loot = UI.button(tr("Scene treasure"), "crown", func() -> void: PlayLoot.scene_treasure(self), "",
		tr("Rolls the loot table chosen for this scene"))
	add_child(UI.flow([_loot_all, _scene_loot], 6))
	Play.initiative.changed.connect(_sync_loot)
	Play.state_changed.connect(_sync_loot)
	quick = GenQuickPopup.new()
	quick.setup(_opts())
	add_child(quick)
	_sync_loot()
	_hint = UI.muted(tr("Results can be saved as notes of the campaign or added to the running scene."), true)
	add_child(_hint)


func rebuild() -> void:
	quick.setup(_opts())
	_sync_loot()


func _sync_loot() -> void:
	if _loot_all == null or not is_visible_in_tree():
		return
	var n := PlayLoot.defeated().size()
	_loot_all.text = tr("Loot the defeated (%d)") % n if n > 0 else tr("Loot the defeated")
	_loot_all.disabled = n == 0
	_scene_loot.visible = not PlayLoot.scene_table().is_empty()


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
		for ch: Dictionary in CampaignOps.party_of(campaign_id):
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
