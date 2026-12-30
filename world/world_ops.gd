class_name WorldOps
extends RefCounted
## Data of the world area (December 2026): numbers, the title picture, the sync targets of a world, what a campaign
## card shows, "Play", "First steps" and new campaigns. No UI here except the dialogs a few actions open.

## Title picture (world.cover): {kind: "map" | "own", map_id ("" = the first world map), asset_id (own picture)}.
const COVER_DEFAULT := {"kind": "map", "map_id": "", "asset_id": ""}


## {campaigns, pages, maps} of a world.
static func stats(wid: String) -> Dictionary:
	return {"campaigns": Wiki.campaigns_of(wid).size(), "pages": Wiki.pages(wid).size(), "maps": Atlas.world_maps(wid).size()}


## "3 campaigns · 46 wiki pages · 2 world maps" (parts with 0 are left out; "" when all are 0).
static func stats_line(wid: String) -> String:
	var s := stats(wid)
	var parts := PackedStringArray()
	if int(s["campaigns"]) > 0:
		parts.append(CampaignOps.plural(int(s["campaigns"]), I18n.t("%d campaign"), I18n.t("%d campaigns")))
	if int(s["pages"]) > 0:
		parts.append(CampaignOps.plural(int(s["pages"]), I18n.t("%d wiki page"), I18n.t("%d wiki pages")))
	if int(s["maps"]) > 0:
		parts.append(CampaignOps.plural(int(s["maps"]), I18n.t("%d world map"), I18n.t("%d world maps")))
	return " · ".join(parts)

# ================================================================ title picture

static func cover(w: Dictionary) -> Dictionary:
	var c: Dictionary = COVER_DEFAULT.duplicate()
	if w.get("cover") is Dictionary:
		for k: String in c:
			c[k] = str((w["cover"] as Dictionary).get(k, c[k]))
	if c["kind"] != "own":
		c["kind"] = "map"
	return c


## The library item the title picture shows ("" = none): the chosen world map's picture, or the own picture.
static func cover_asset(w: Dictionary) -> String:
	var c := cover(w)
	if c["kind"] == "own":
		return str(c["asset_id"])
	var maps := Atlas.world_maps(str(w.get("id", "")))
	for m: Dictionary in maps:
		if str(m["id"]) == str(c["map_id"]):
			return str(m.get("asset_id", ""))
	return str((maps[0] as Dictionary).get("asset_id", "")) if not maps.is_empty() else ""


## cover_asset(), else the picture the chosen picture style has for worlds ("" = none).
static func cover_shown(w: Dictionary) -> String:
	var a := cover_asset(w)
	return a if not a.is_empty() else ArtPacks.find("app", "world", str(w.get("id", "")))


## The title picture over a whole width: sharp (AtlasImage), the thumbnail until it is read.
static func cover_picture(asset: String) -> TextureRect:
	var t := TextureRect.new()
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ref: WeakRef = weakref(t)
	var sharp := [false]
	Library.request_thumbnail(asset, func(tex: Variant) -> void:
		var r := ref.get_ref() as TextureRect
		if r != null and tex is Texture2D and not sharp[0]:
			r.texture = tex, 512)
	AtlasImage.request(asset, func(tex: Variant) -> void:
		var r := ref.get_ref() as TextureRect
		if r != null and tex is Texture2D:
			sharp[0] = true
			r.texture = tex)
	return t


static func set_cover(w: Dictionary, patch: Dictionary) -> void:
	var c := cover(w)
	c.merge(patch, true)
	w["cover"] = c
	Wiki.save_world(w)

## Asks and deletes a world without campaigns; its wiki pages stay as notes.
static func delete_world(owner: Node, wid: String) -> void:
	var w := Wiki.get_world(wid)
	if w.is_empty() or WorldPrefs.refuse(wid):
		return
	if not Wiki.campaigns_of(wid).is_empty():
		UI.alert(owner, I18n.t("Delete world"), I18n.t("Campaigns still play in “%s”. Move them to another world or delete them first.") % str(w["name"]))
		return
	UI.confirm(owner, I18n.t("Delete world"), I18n.t("Delete the world “%s”? Its wiki pages stay as notes.") % str(w["name"]), func() -> void:
		Wiki.delete_world(wid)
		if str(App.get_setting(WorldContext.SETTING_WORLD, "")) == wid:
			App.set_setting(WorldContext.SETTING_WORLD, "")
		WorldContext.bus().changed.emit(), I18n.t("Delete"))


## The measures of a world at one go: "metric" | "rules" | "own" (own units, where there are none yet examples).
static func set_measures(wid: String, key: String) -> void:
	if WorldPrefs.refuse(wid):
		return
	var metric := key == "metric"
	var own := key == "own"
	var u: Dictionary = Model.fill(Wiki.section(wid, "units", CampaignUnits.defaults()), CampaignUnits.defaults())
	u["base"] = "" if own else ("m" if metric else "ft")
	u["on"] = own
	if own and not CampaignUnits.has_own(u):
		var ex: Array = CampaignUnits.EXAMPLES[2]
		u.merge({"count": float(ex[1]), "one": I18n.t(str(ex[2])), "many": I18n.t(str(ex[3])), "short": ""}, true)
	for place: String in u["show"]:
		u["show"][place] = {"gm": "both" if own else "original", "players": "both" if own else "original"}
	for kind: String in Measures.KINDS:
		var m: Dictionary = Model.fill(WorldPrefs.sec(wid, "measures")[kind], Measures.defaults()[kind])
		m["base"] = "" if own else str(Measures.KINDS[kind]["metric" if metric else "rules"])
		m["on"] = own
		if own and not Measures.has_own(m):
			Measures.take_example(m, kind)
		m["gm"] = "both" if own else "original"
		m["players"] = m["gm"]
	var t := WorldPrefs.sec(wid, "travel")
	t["unit"] = "km" if metric else "mi"
	if own:
		if WorldPrefs.steps(t).is_empty():
			t["own"] = [{"one": I18n.t("league"), "many": I18n.t("leagues"), "km": 5.0}, {"one": I18n.t("day’s journey"), "many": I18n.t("days’ journey"), "km": 40.0}]
		t["unit"] = "own_km"
	else:
		CampaignCalendar.set_option(CampaignCalendar.for_world(wid), "temp_unit", "C" if metric else "F")
	Wiki.save_world(Wiki.get_world(wid))


## The coins of a world; the purses of its campaigns are exchanged.
static func set_currency(wid: String, cur: Dictionary) -> void:
	var camps := Wiki.campaigns_of(wid)
	if camps.is_empty():
		Wiki.section(wid, "currency", CampaignMoney.defaults()).merge(cur, true)
		Wiki.save_world(Wiki.get_world(wid))
	else:
		CampaignMoney.set_currency(camps[0], cur)
	WorldEntries.write_currencies(wid)

# ================================================================ sync

## The sync targets that carry this world's pages: enabled, and for all notes or for a campaign of this world.
static func sync_targets(wid: String) -> Array:
	var out: Array = []
	if wid.is_empty():
		return out
	for t: Dictionary in NotesSync.targets():
		if not bool(t.get("enabled", true)) or str(t.get("provider", "")) == "apple":
			continue
		var cid := str(t.get("campaign", ""))
		if cid.is_empty() or str(Campaigns.get_campaign(cid).get("world_id", "")) == wid:
			out.append(t)
	return out


## "Synced with LegendKeeper" / "Synced with Obsidian and Notion" ("" = not synced).
static func sync_line(wid: String) -> String:
	var names := PackedStringArray()
	for t: Dictionary in sync_targets(wid):
		var n := str(t.get("name", "")).strip_edges()
		if not n.is_empty() and not names.has(n):
			names.append(n)
	if names.is_empty():
		return ""
	if names.size() == 1:
		return I18n.t("Synced with %s") % names[0]
	return I18n.t("Synced with %s and %s") % [", ".join(names.slice(0, names.size() - 1)), names[names.size() - 1]]


## "Synced with …" for a campaign: the targets for all notes or for this campaign ("" = not synced).
static func campaign_sync_line(cid: String) -> String:
	var names := PackedStringArray()
	for t: Dictionary in NotesSync.targets():
		if not bool(t.get("enabled", true)) or str(t.get("provider", "")) == "apple":
			continue
		var c := str(t.get("campaign", ""))
		var n := str(t.get("name", "")).strip_edges()
		if (c.is_empty() or c == cid) and not n.is_empty() and not names.has(n):
			names.append(n)
	if names.is_empty():
		return ""
	return I18n.t("Synced with %s") % ", ".join(names)


## Last sync of the world's targets ("" = never).
static func last_sync(wid: String) -> String:
	var last := ""
	for t: Dictionary in sync_targets(wid):
		if str(t.get("last_sync", "")) > last:
			last = str(t["last_sync"])
	return last


static func sync_now(wid: String) -> void:
	var ts := sync_targets(wid)
	if ts.size() == NotesSync.targets().filter(func(t: Dictionary) -> bool: return bool(t.get("enabled", true))).size():
		NotesSync.sync_now()
		return
	for t: Dictionary in ts:
		NotesSync.sync_now(str(t["id"]))

# ================================================================ campaigns

## What a campaign card shows: {last: session ({} = none played), next: session ({} = none planned), last_text,
## next_date ("" = no date), date ("" = no calendar), players: [names]}.
static func campaign_info(c: Dictionary) -> Dictionary:
	var cid := str(c.get("id", ""))
	var last: Dictionary = {}
	var next: Dictionary = {}
	for s: Dictionary in Campaigns.list_sessions(cid):
		var st := str(s["status"])
		if st == "done":
			if last.is_empty() or int(s["number"]) > int(last["number"]):
				last = s
		elif next.is_empty() or st == "running" or (str(next["status"]) != "running" and int(s["number"]) < int(next["number"])):
			next = s
	var players := PackedStringArray()
	for pid: Variant in c.get("player_ids", []):
		var p := Campaigns.get_player(str(pid))
		if not p.is_empty():
			players.append(str(p.get("name", "")))
	var date := ""
	if CampaignCalendar.has_calendar(cid):
		date = CampaignCalendar.date_text(cid, CampaignCalendar.now(cid))
	var last_text := I18n.t("Not played yet")
	if not last.is_empty():
		var d := CampaignOps.format_date(str(last.get("date", "")))
		last_text = (I18n.t("Session %d · played on %s") % [int(last["number"]), d]) if not d.is_empty() else I18n.t("Session %d") % int(last["number"])
	return {"last": last, "next": next, "last_text": last_text, "date": date, "players": players,
		"next_date": CampaignOps.format_date(str(next.get("date", ""))) if not next.is_empty() else ""}


## Initials for an avatar ("Jana Albers" → "JA", "Tom" → "TO").
static func initials(name: String) -> String:
	var words := name.strip_edges().split(" ", false)
	if words.is_empty():
		return "?"
	if words.size() == 1:
		return words[0].left(2).to_upper()
	return (words[0].left(1) + words[words.size() - 1].left(1)).to_upper()


## "Play" of a campaign: the running or next session starts with its first unplayed scene. Without one the campaign
## opens on that session (or on its sessions) so a scene can be added.
static func play(cid: String) -> void:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty():
		return
	WorldContext.set_campaign(cid)
	var next: Dictionary = campaign_info(c)["next"]
	if next.is_empty():
		App.toast(I18n.t("Plan a session first: it starts with its first scene."), "info")
		App.navigate("campaigns", {"campaign_id": cid, "tab": "sessions"})
		return
	if CampaignOps.start_session(next).is_empty():
		App.toast(I18n.t("This session has no scene to play yet."), "info")
		App.navigate("campaigns", {"campaign_id": cid, "session_id": str(next["id"]), "tab": "scenes"})


## The wizard for a new campaign in this world; the new one becomes current and opens.
static func new_campaign(owner: Node, wid: String) -> void:
	CampaignWizard.open(owner, func(opts: Dictionary) -> void:
		var c := CampaignOps.create_campaign(str(opts["name"]), opts)
		WorldContext.set_campaign(str(c["id"]))
		App.navigate("campaigns", {"campaign_id": str(c["id"])}), wid)

# ================================================================ first steps

## The four first steps of a new world: [{key, done}] (campaign, map, page, cover).
static func steps(wid: String) -> Array:
	var w := Wiki.get_world(wid)
	return [
		{"key": "campaign", "done": not Wiki.campaigns_of(wid).is_empty()},
		{"key": "map", "done": not Atlas.world_maps(wid).is_empty()},
		{"key": "page", "done": not Wiki.pages(wid).is_empty()},
		{"key": "cover", "done": not cover_asset(w).is_empty()},
	]


static func steps_done(wid: String) -> bool:
	return steps(wid).all(func(s: Dictionary) -> bool: return bool(s["done"]))
