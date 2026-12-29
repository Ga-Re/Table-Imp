class_name ExtApi
extends RefCounted
## What a running extension gets from the app (`start(api)` of its entry script). It uses this, its docks (ExtDocks) and
## nothing else of the app, so that the app can change inside.
##
## The entry script `extends Node` and has  start(api: ExtApi) -> void  and optionally  stop() -> void  (before it is freed).

## A setting of this extension was changed (key).
signal setting_changed(key: String)

var id := ""
var manifest: Dictionary = {}
var _docks: Array = []                   # [name, object]


func _init(m: Dictionary) -> void:
	manifest = m
	id = str(m["id"])


## Join a fixed place of the app. false = taken by another extension.
func dock(name: String, o: Object) -> bool:
	if not (manifest.get("docks", []) as Array).has(name):
		return false
	_docks.append([name, o])             # first: who hears of the change asks whose dock it is (Extensions.manifest_at)
	if ExtDocks.dock(name, o):
		return true
	_docks.pop_back()
	return false


## The value of a setting from the manifest (the default when the user chose nothing).
func setting(key: String) -> Variant:
	return ExtSettings.value(manifest, key)


## GameEvents.bus().happened: what happens in the game.
func events() -> GameEvents.Bus:
	return GameEvents.bus()


## Folder for files of this extension on this computer (made when missing).
func data_dir() -> String:
	var d := App.settings_dir().path_join("extension-data").path_join(id)
	Store.ensure_dir(d)
	return d


func language() -> String:
	return I18n.language


## The world whose rules count now ("" = none), and what this extension keeps in it ({} = nothing). It lies in the world document and
## follows a synced workspace; what belongs to this computer goes to data_dir().
func world() -> String:
	return Extensions.world_in_use()


func world_name(wid: String) -> String:
	return str(Wiki.get_world(wid).get("name", ""))


func world_data(wid: String) -> Dictionary:
	var all: Variant = Wiki.get_world(wid).get("extension_data", {})
	var mine: Variant = (all as Dictionary).get(id, {}) if all is Dictionary else {}
	return (mine as Dictionary).duplicate(true) if mine is Dictionary else {}


func set_world_data(wid: String, d: Dictionary) -> void:
	var w := Wiki.get_world(wid)
	if w.is_empty():
		return
	var all: Dictionary = (w["extension_data"] as Dictionary).duplicate() if w.get("extension_data") is Dictionary else {}
	if d.is_empty():
		all.erase(id)
	else:
		all[id] = d.duplicate(true)
	if all.is_empty():
		w.erase("extension_data")
	else:
		w["extension_data"] = all
	Wiki.save_world(w)


## The player characters at the table: [{id, name, player, color, picture (library id)}] of the running game, else of the current campaign.
func party() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for ch: Dictionary in CampaignOps.party_of(campaign()):
		var p: Dictionary = Campaigns.get_player(str(ch.get("player_id", "")))
		out.append({"id": str(ch["id"]), "name": str(ch.get("name", "")), "player": str(p.get("name", "")),
			"color": Store.color(p.get("color", ""), Color("#7db7e8")), "picture": str(ch.get("portrait_asset", ""))})
	return out


func campaign() -> String:
	var cid := str(Play.active_campaign().get("id", ""))
	return cid if not cid.is_empty() else WorldContext.campaign_id()


## Asks for a sound of the library: cb(asset id, name).
func pick_sound(owner: Node, cb: Callable) -> void:
	AssetPicker.pick(owner, {"kind": "sound"}, func(it: Dictionary) -> void: cb.call(str(it.get("id", "")), str(it.get("name", ""))))


func sound_name(asset_id: String) -> String:
	return str(Library.get_item(asset_id).get("name", ""))


## A very small copy of what the players see (32 × 18): cb(image). Nothing is called while their display is closed or covered.
func player_colors(cb: Callable) -> void:
	PlayerColors.ask(cb)


func leave_docks() -> void:
	for d: Array in _docks:
		if is_instance_valid(d[1]):
			ExtDocks.undock(d[0], d[1])
	_docks.clear()
