class_name WorldContext
extends RefCounted
## The world and the campaign the GM works in now (world area, December 2026). The sidebar shows them under "World",
## "Campaign" and "Wiki"; the campaign view shows only the current campaign; the world view opens on the current world.
##
## The current campaign follows what the GM opens or plays: selecting a campaign, a session or a scene of it in the
## campaign view, "Open" in the world view, starting a scene. Each world remembers its own current campaign.
## Settings: current_world (world id), current_campaigns ({world id: campaign id}).
## A remembered id that is gone falls back to the best one: an active campaign changed last, else the newest.

const SETTING_WORLD := "current_world"
const SETTING_CAMPAIGNS := "current_campaigns"


class Bus extends RefCounted:
	signal changed


static var _bus: Bus


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


## Worlds shown in switchers: the "General" world (NPCs without a campaign) only when something is in it.
static func worlds() -> Array:
	var out: Array = []
	for w: Dictionary in Wiki.worlds():
		var wid := str(w["id"])
		if bool(w.get("general", false)) and Wiki.campaigns_of(wid).is_empty() and Wiki.pages(wid).is_empty():
			continue
		out.append(w)
	return out


## The current world id ("" = there is no world yet).
static func world_id() -> String:
	var saved := str(App.get_setting(SETTING_WORLD, ""))
	if not saved.is_empty() and not Wiki.get_world(saved).is_empty():
		return saved
	var best := _best(Campaigns.list_campaigns())
	if not best.is_empty() and not Wiki.get_world(str(best.get("world_id", ""))).is_empty():
		return str(best["world_id"])
	var list := worlds()
	return str((list[0] as Dictionary)["id"]) if not list.is_empty() else ""


static func world() -> Dictionary:
	return Wiki.get_world(world_id())


## The current campaign of a world ("" = the current world; "" result = the world has no campaign).
static func campaign_id(wid: String = "") -> String:
	var w := wid if not wid.is_empty() else world_id()
	if w.is_empty():
		return ""
	var map: Variant = App.get_setting(SETTING_CAMPAIGNS, {})
	var saved := str((map as Dictionary).get(w, "")) if map is Dictionary else ""
	var camps := Wiki.campaigns_of(w)
	for c: Dictionary in camps:
		if str(c["id"]) == saved:
			return saved
	var best := _best(camps)
	return str(best.get("id", ""))


static func campaign(wid: String = "") -> Dictionary:
	return Campaigns.get_campaign(campaign_id(wid))


## Make a world current (its own current campaign comes along).
static func set_world(wid: String) -> void:
	if Wiki.get_world(wid).is_empty() or str(App.get_setting(SETTING_WORLD, "")) == wid:
		return
	App.set_setting(SETTING_WORLD, wid)
	bus().changed.emit()


## Make a campaign current; its world becomes the current world.
static func set_campaign(cid: String) -> void:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty():
		return
	var wid := str(c.get("world_id", ""))
	if Wiki.get_world(wid).is_empty():
		wid = str(Wiki.world_of(cid).get("id", ""))
	var map: Variant = App.get_setting(SETTING_CAMPAIGNS, {})
	var m: Dictionary = (map as Dictionary).duplicate() if map is Dictionary else {}
	var same := str(m.get(wid, "")) == cid and str(App.get_setting(SETTING_WORLD, "")) == wid
	if same:
		return
	m[wid] = cid
	App.set_setting(SETTING_CAMPAIGNS, m)
	App.set_setting(SETTING_WORLD, wid)
	bus().changed.emit()


## Active campaigns first, then the one changed last.
static func _best(camps: Array) -> Dictionary:
	var best: Dictionary = {}
	for c: Dictionary in camps:
		if best.is_empty():
			best = c
			continue
		var a := str(c.get("status", "")) == "active"
		var b := str(best.get("status", "")) == "active"
		if a != b:
			if a:
				best = c
			continue
		if str(c.get("updated", "")) > str(best.get("updated", "")):
			best = c
	return best
