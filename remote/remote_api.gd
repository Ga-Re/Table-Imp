class_name RemoteApi
extends RefCounted
## What the remote devices see and may do. Pure functions over the live session (Play, Campaigns, SessionLog,
## DiceEngine/DiceHub) — no networking here, so role separation is testable headless.
##
## ROLE SEPARATION (binding): player_state() is built ONLY from what the player display shows or what belongs
## to the player's own character — the public initiative order (Play.initiative.public_order(), only while the
## TV shows the initiative strip), the handout currently on the TV, the character sheet of the chosen
## character, the names of the party. Never combatant HP of enemies, hidden combatants, scene notes, regions,
## the GM token, map / fog data or GM-only log entries. tests/remote_test.gd checks this.
## remote-fix: TV content (handout, initiative, scene title) reaches phones only while the TV really shows it
## (player display open, no blackout, not dark during a level peek — tv_shows_content()) and only for
## characters of the running campaign; the party = the running campaign's characters, never anyone else.

## remotegap (wave 8): with the GM setting "Phones also without the player display" (remote_phones_without_tv, default
## off) phones get what the TV WOULD show while the player display is closed — blackout still hides everything,
## role separation is unchanged. TV content follows the TV's level (PlayLevels.tv_level(), the party's level during a
## GM peek — playgap), never the GM's peek level.

## Headless tests have no player window: they set this to treat the player display as open. Never set in the app.
static var assume_tv_open_for_tests := false

const SET_WITHOUT_TV := "remote_phones_without_tv"
## Device setting of the sheet settings card (design 5.4): compact | full.
const SET_SHEET_VIEW := "sheet_view_remote"
## Campaign table setting (CampaignRules, design 5.11 / Q2): players tick their own sheet on their phones. Default off.
const PHONE_SHEET := "phone_sheet"
## Player commands that tick the own sheet – each needs sheet_allowed() (sheet.hit_die also allow.hp).
const SHEET_TICKS := ["sheet.slot", "sheet.pact", "sheet.resource", "sheet.inspiration", "sheet.hit_die"]

const LOG_RECENT := 8
const MAX_FORMULA := 120
const QUICK_LOG_KINDS := ["note", "decision", "npc", "loot", "quest", "rule"]

# ================================================================ party / characters

## Characters a party link may pick: active characters of the running scene's campaign. Nothing runs (or the
## campaign has no characters) → empty: the phone says "No scene is running" (remote-fix: there is no fallback
## to every character of the workspace — that exposed other campaigns' characters).
static func party_characters() -> Array[Dictionary]:
	return active_characters(running_campaign_id())


## Id of the campaign whose scene runs ("" = nothing runs).
static func running_campaign_id() -> String:
	return str(Play.active_campaign().get("id", "")) if Play.is_running() else ""


## Active characters of one campaign ("" → none).
static func active_characters(campaign_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if campaign_id.is_empty():
		return out
	for ch in Campaigns.characters_of_campaign(campaign_id):
		if str(ch.get("status", "active")) == "active":
			out.append(ch)
	return out


## True if the character belongs to the running campaign (any status).
static func in_running_campaign(character_id: String) -> bool:
	var cid := running_campaign_id()
	return not cid.is_empty() and not character_id.is_empty() and (Campaigns.get_campaign(cid).get("character_ids", []) as Array).has(character_id)


## The TV shows content to the table right now: a scene runs, the player display is open (or the GM lets phones
## work without it — without_tv()), it is not blacked out, not covered by the Ready / calibration screen and not dark
## while the GM peeks at another level.
static func tv_shows_content() -> bool:
	if not Play.is_running():
		return false
	if not Play.is_player_window_open() and not assume_tv_open_for_tests and not without_tv():
		return false
	# remotegap-fix: the "Ready" screen (before the reveal) and the calibration screen cover everything on the TV, like
	# the blackout — also with "Phones also without the player display"
	if bool(Play.tv.get("ready", false)) or Play.is_calibration_screen():
		return false
	return not bool(Play.tv.get("blackout", false)) and not PlayLevels.is_blind()


## GM setting "Phones also without the player display" (remotegap).
static func without_tv() -> bool:
	return bool(App.get_setting(SET_WITHOUT_TV, false))


## May this device see what the TV shows? Party links (they only pick party members) and per-character links
## of the running campaign, while the TV shows content.
static func sees_tv(character_id: String, role: String) -> bool:
	if not tv_shows_content():
		return false
	return role == "party" or in_running_campaign(character_id)


## Title and initiative as the player display shows them, in the form of PlayWindow.public_hud(): the running scene while it
## is presented live, else what the players still see of the scene presented last ({} = nothing was presented yet) – never
## anything of a scene the GM only opened. Without a player display nothing is presented: the phones follow the running scene.
static func public_hud() -> Dictionary:
	var pres := Play.presentation
	if pres.enabled and (Play.is_player_window_open() or assume_tv_open_for_tests) and not pres.is_live():
		return pres.picture
	return {"banner": str(Play.active_scene().get("title", "")) if bool(Play.tv.get("show_banner", false)) else "",
		"rows": Play.initiative.public_order(), "round": Play.initiative.round_no,
		"initiative": bool(Play.tv.get("show_initiative", false)) and not Play.initiative.is_empty()}


## The handout a device may see right now ({} = none): the one the GM gave to this very player, else exactly the one on
## the TV, only while sees_tv().
static func public_handout(character_id: String, role: String) -> Dictionary:
	if role != "gm" and in_running_campaign(character_id):
		var own: Dictionary = Play.handout_for(character_id)
		if not own.is_empty():
			return own
	if not sees_tv(character_id, role):
		return {}
	return Play.current_handout()


static func is_party_member(character_id: String) -> bool:
	for ch in party_characters():
		if str(ch.get("id", "")) == character_id:
			return true
	return false


static func party_list() -> Array:
	var out: Array = []
	for ch in party_characters():
		out.append({"id": str(ch["id"]), "name": str(ch.get("name", "")), "class": _class_line(ch), "portrait": has_portrait(ch)})
	return out


static func portrait_asset(ch: Dictionary) -> String:
	for key in ["portrait_asset", "token_asset"]:
		var id := str(ch.get(key, ""))
		if not id.is_empty() and Library.has_item(id):
			return id
	return ""


static func has_portrait(ch: Dictionary) -> bool:
	return not portrait_asset(ch).is_empty()


static func _class_line(ch: Dictionary) -> String:
	var parts := PackedStringArray()
	for k in ["species", "class_name"]:
		var s := str(ch.get(k, "")).strip_edges()
		if not s.is_empty():
			parts.append(s)
	var lvl := Store.i(ch.get("level", 0))
	if lvl > 0:
		parts.append(I18n.t("Level %d") % lvl)
	return " · ".join(parts)


## Speed with the unit the players see (CampaignUnits); "" = the plain number is enough.
static func _speed_text(ch: Dictionary) -> String:
	var cid := CampaignUnits.campaign_of(str(ch.get("id", "")))
	return CampaignUnits.feet(cid, Store.f(ch.get("speed", 30)), true) if bool(CampaignUnits.of(cid)["on"]) or CampaignUnits.changes(cid, "sheet", true) else ""


## The world whose conditions a character's labels use: the world of its campaign (the running one first), "-" (global
## only) without one — so a world's own condition reads by its name on the phone even when no scene of it runs.
static func condition_world(character_id: String) -> String:
	var wid := Conditions.world_of_campaign(CampaignUnits.campaign_of(character_id))
	return wid if not wid.is_empty() else "-"


static func character_view(ch: Dictionary) -> Dictionary:
	if ch.is_empty():
		return {}
	var abil: Dictionary = {}
	var a: Variant = ch.get("abilities", {})
	for k in ["str", "dex", "con", "int", "wis", "cha"]:
		var v := Store.i((a as Dictionary).get(k, 10)) if a is Dictionary else 10
		abil[k] = v
	var conds: Array = []
	var raw: Array = ch.get("conditions", []) if ch.get("conditions") is Array else []
	var wid := condition_world(str(ch.get("id", "")))
	for c in raw:
		# remotegap (gengap / playgap request): "Exhaustion 3" of a sheet reads as its level, translated
		var key := str(c)
		var label := PlayPanel.condition_label(key, raw) if key.strip_edges().begins_with("Exhaustion") else Conditions.label(key, wid)
		conds.append({"key": key, "label": label})
	return {
		"id": str(ch["id"]), "name": str(ch.get("name", "")), "line": _class_line(ch),
		"subclass": str(ch.get("subclass", "")), "background": str(ch.get("background", "")),
		"player": str(Campaigns.get_player(str(ch.get("player_id", ""))).get("name", "")),
		"hp": Store.i(ch.get("hp", 0)), "hp_max": Store.i(ch.get("hp_max", 0)), "hp_temp": Store.i(ch.get("hp_temp", 0)),
		"ac": Store.i(ch.get("ac", 10)), "speed": Store.i(ch.get("speed", 30)), "speed_text": _speed_text(ch), "init_bonus": Store.i(ch.get("init_bonus", 0)),
		"passive_perception": Store.i(ch.get("passive_perception", 10)), "spell_save_dc": Store.i(ch.get("spell_save_dc", 0)),
		"abilities": abil, "conditions": conds, "portrait": has_portrait(ch),
		"rev": str(ch.get("portrait_asset", "")) + str(ch.get("token_asset", "")),
		"death": death_view(ch),       # remotegap-fix: death saves at 0 HP
		# character sheets (design 6.2): the phone fetches the sheet itself (sheet.get) when this revision changes, so the
		# pushed state stays small; sheet_view = the setting "Player phones" (compact: most sections folded)
		"sheet_rev": sheet_rev(ch), "sheet_view": sheet_view(),
	}


## Revision of the character's sheet (sheet.rev; 0 without a sheet of version 1).
static func sheet_rev(ch: Dictionary) -> int:
	var sh: Variant = ch.get("sheet")
	return Store.i((sh as Dictionary).get("rev", 0)) if sh is Dictionary else 0


## How phones show the sheet: "compact" (vitals, abilities and attacks open) or "full" (every section open).
static func sheet_view() -> String:
	return "full" if str(App.get_setting(SET_SHEET_VIEW, "compact")) == "full" else "compact"

# ================================================================ player state

## The day in the calendar of the campaign, when its world shows it on the phones.
static func game_date(character_id: String, role: String) -> String:
	var cid := running_campaign_id() if role == "party" or in_running_campaign(character_id) else CampaignUnits.campaign_of(character_id)
	if cid.is_empty() or not bool(WorldPrefs.of(cid, "players")["date"]) or not CampaignSettings.module_on(cid, "calendar"):
		return ""
	return CampaignCalendar.date_text(cid, CampaignCalendar.now(cid))


## Everything a player device may see. character_id "" = party link without a chosen character yet.
static func player_state(character_id: String, role: String, allow: Dictionary) -> Dictionary:
	var own := role == "party" or in_running_campaign(character_id)
	var st := {
		"role": role, "running": Play.is_running(),
		"allow": {"hp": bool(allow.get("hp", false)), "dice": bool(allow.get("dice", false)), "sheet": sheet_allowed(character_id)},
		"campaign": str(Play.active_campaign().get("name", "")) if Play.is_running() and own else "",
	}
	if role == "party":
		st["party"] = party_list()
	var ch: Dictionary = Campaigns.get_character(character_id) if not character_id.is_empty() else {}
	if role == "party" and not ch.is_empty() and not is_party_member(character_id):
		ch = {}
	st["character"] = character_view(ch)
	# initiative: exactly what the TV's initiative strip shows (nothing while the TV is closed / dark)
	var hud := public_hud() if sees_tv(character_id, role) else {}
	var ini := {"visible": false, "round": 0, "order": []}
	if bool(hud.get("initiative", false)) and not (hud["rows"] as Array).is_empty():
		ini["visible"] = true
		ini["round"] = int(hud["round"])
		var order: Array = []
		for e: Dictionary in hud["rows"]:
			var row := {"id": str(e["id"]), "name": str(e["name"]), "kind": str(e["kind"]), "current": bool(e["current"]), "dead": bool(e["dead"]), "hp": str(e["hp"])}
			order.append(row)
		ini["order"] = order
	st["initiative"] = ini
	# title only when the TV shows it as banner
	st["title"] = str(hud.get("banner", ""))
	st["date"] = game_date(character_id, role)
	st["handout"] = handout_view(public_handout(character_id, role))
	st["atlas"] = RemoteAtlas.state(character_id, role)      # world maps the GM released for the phones
	st["wiki"] = RemoteWiki.state(character_id, role)        # wiki stage 5: "What we know" (switch per campaign)
	return st


## The handout on the player display, as players may see it.
static func handout_view(h: Dictionary) -> Dictionary:
	if h.is_empty():
		return {}
	var asset := str(h.get("asset_id", ""))
	var title := str(h.get("caption", h.get("title", "")))
	var out := {"id": str(h.get("id", "")), "title": title, "kind": "text", "text": "", "rev": ""}
	if not asset.is_empty() and Library.has_item(asset):
		out["kind"] = "image"
		out["rev"] = asset.md5_text().left(12)
		return out
	var md := str(h.get("text", ""))
	var note_id := str(h.get("note_id", ""))
	if md.is_empty() and not note_id.is_empty():
		md = str(Notes.get_note(note_id).get("body", ""))
	# integrate (wave 9, notesimg request): local pictures of a note-text handout reach the phones too. Each picture the
	# app can resolve becomes a line "{{dmc-img:N}}" (the web app loads /api/media/note_img/N); web links stay text.
	var pics := handout_pictures(h, md)
	var count := 0
	for i in range(pics.size() - 1, -1, -1):
		var r: Dictionary = pics[i]
		md = md.substr(0, int(r["start"])) + "\n\n{{dmc-img:%d}}\n\n" % i + md.substr(int(r["end"]))
		count += 1
	out["text"] = md.left(20000)
	out["images"] = count
	var stamp := ""
	for r: Dictionary in pics:
		stamp += str(r["abs_path"]) + str(FileAccess.get_modified_time(str(r["abs_path"])))
	out["rev"] = (title + md + stamp).md5_text().left(12)
	return out


## Local pictures of a text / note handout in document order: refs of Notes.attachment_refs that resolve to an
## existing picture file (web links, missing files and non-pictures are left out).
static func handout_pictures(h: Dictionary, md := "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var note_id := str(h.get("note_id", ""))
	var note: Dictionary = Notes.get_note(note_id) if not note_id.is_empty() else {}
	if md.is_empty():
		md = str(h.get("text", ""))
		if md.is_empty():
			md = str(note.get("body", ""))
	if md.is_empty():
		return out
	for r: Dictionary in Notes.attachment_refs(md, note):
		var p := str(r.get("abs_path", ""))
		if bool(r.get("remote", false)) or p.is_empty() or not bool(r.get("exists", false)):
			continue
		if not Notes.IMAGE_EXTS.has(p.get_extension().to_lower()):
			continue
		out.append(r)
	return out


## Absolute path of picture `index` of the handout `h` ("" = none). Only pictures of the shown handout are served.
static func handout_picture_path(h: Dictionary, index: int) -> String:
	if h.is_empty() or not str(h.get("asset_id", "")).is_empty() and Library.has_item(str(h.get("asset_id", ""))):
		return ""
	var pics := handout_pictures(h)
	if index < 0 or index >= pics.size():
		return ""
	return str(pics[index]["abs_path"])

# ================================================================ GM state

static func gm_state(allow: Dictionary, fog_rev: int, map_rev: int) -> Dictionary:
	var running := Play.is_running()
	var st := {
		"role": "gm", "running": running, "allow": allow,
		"scene": {"id": str(Play.active_scene().get("id", "")), "title": str(Play.active_scene().get("title", ""))} if running else {},
		"campaign": str(Play.active_campaign().get("name", "")) if running else "",
	}
	st["initiative"] = _gm_initiative()
	st["conditions"] = _conditions()
	st["map"] = _gm_map(fog_rev, map_rev)
	st["tv"] = {
		"mode": str(Play.tv["mode"]), "blackout": bool(Play.tv["blackout"]), "freeze": bool(Play.tv["freeze"]),
		"open": Play.is_player_window_open(), "initiative": bool(Play.tv["show_initiative"]),
		"phones": without_tv(),        # remotegap: phones get TV content even while the player display is closed
		# remotegap-fix: the Ready / calibration screen covers the TV — phones get no TV content meanwhile
		"ready": bool(Play.tv.get("ready", false)), "calib": Play.is_calibration_screen(),
	}
	st["audio"] = _gm_audio()
	var scenes: Array = []
	for sc in Play.session_scenes():
		scenes.append({"id": str(sc["id"]), "title": str(sc.get("title", "")), "status": str(sc.get("status", "")), "active": str(sc["id"]) == str(Play.active_scene().get("id", ""))})
	st["scenes"] = scenes
	var levels: Array = []
	if running and PlayLevels.is_multi():
		var doc := Play.active_map()
		var party := PlayLevels.party_level()
		var tv_lid := PlayLevels.tv_level()
		for lid in MapLevels.ids(doc):
			# remotegap: "tv" = the level the player display shows (the party's level during a GM peek)
			levels.append({"id": lid, "label": MapLevels.level_label(doc, lid), "active": lid == PlayLevels.active(), "party": lid == party, "tv": lid == tv_lid})
	st["levels"] = levels
	var handouts: Array = []
	var cur := str(Play.current_handout().get("id", ""))
	if running:
		for h in Play.active_scene().get("handouts", []):
			if h is Dictionary:
				handouts.append({"id": str(h.get("id", "")), "title": str(h.get("title", "")), "shown": bool(h.get("shown", false)), "current": cur != "" and str(h.get("id", "")) == cur})
	st["handouts"] = handouts
	st["handout_on"] = not Play.current_handout().is_empty()
	st["log"] = _gm_log()
	return st


## Condition chips of the GM phone: the catalogue of the running world (rule conditions, then own ones; labels from
## Conditions — own names are never translated).
static func _conditions() -> Array:
	var out: Array = []
	for c: String in Conditions.menu_keys():
		out.append({"key": c, "label": Conditions.label(c)})
	return out


static func _gm_initiative() -> Dictionary:
	var ini := Play.initiative
	var rows: Array = []
	for i in ini.combatants.size():
		var c: Dictionary = ini.combatants[i]
		# remotegap (gengap / playgap request): chips use PlayPanel.condition_on ("Exhaustion 3" switches "Exhaustion"
		# on) and the text uses its label ("Exhaustion 3", translated)
		var list: Array = c["conditions"]
		var on: Array = []
		for k: String in Conditions.chip_keys(list):
			if k == "Concentration":
				if bool(c["concentration"]):
					on.append(k)
			elif PlayPanel.condition_on(list, k):
				on.append(k)
		if bool(c["concentration"]) and not on.has("Concentration"):
			on.append("Concentration")
		var labels: Array = []
		for k in list:
			labels.append(PlayPanel.condition_label(str(k), list))
		rows.append({
			"id": str(c["id"]), "name": str(c["name"]), "kind": str(c["kind"]), "init": Store.f(c["init"]),
			"hp": Store.i(c["hp"]), "hp_max": Store.i(c["hp_max"]), "hp_temp": Store.i(c["hp_temp"]), "ac": Store.i(c["ac"]),
			"conditions": (c["conditions"] as Array).duplicate(), "concentration": bool(c["concentration"]),
			"cond_on": on, "cond_labels": labels,
			"dead": bool(c["dead"]), "hidden": bool(c["hidden"]), "current": i == ini.turn and ini.in_combat(),
			# remotegap-fix: a dying player character's death saves (tracked on the phone)
			"death": death_view(Campaigns.get_character(str(c["character_id"]))) if str(c["kind"]) == "pc" and not str(c["character_id"]).is_empty() else {},
		})
	return {"round": ini.round_no, "in_combat": ini.in_combat(), "combatants": rows}


static func _gm_map(fog_rev: int, map_rev: int) -> Dictionary:
	if not Play.is_running() or not Play.has_map() or Play.get_view() == null:
		return {"has": false}
	var view := Play.get_view()
	var r := view.get_map_rect()
	var tvr := Play.tv_view_rect()
	var doc := Play.active_map()
	var regions: Array = []
	for reg in doc.get("regions", []):
		if reg is Dictionary and (reg.get("points", []) as Array).size() >= 3:
			regions.append({"id": str(reg.get("id", "")), "name": str(reg.get("name", "")), "revealed": bool(reg.get("revealed", false))})
	return {
		"has": true, "rect": [r.position.x, r.position.y, r.size.x, r.size.y], "cell": view.get_cell_px(),
		"iso": MapGeo.grid_type(view.get_grid()) == "iso",   # wave 11 (KEY iso): the fog circle preview is a floor ellipse
		"tv": [tvr.position.x, tvr.position.y, tvr.size.x, tvr.size.y],
		"fog": bool((doc.get("fog", {}) as Dictionary).get("enabled", true)), "regions": regions,
		"fog_rev": fog_rev, "map_rev": map_rev, "level": PlayLevels.active(),
		# remotegap: the TV frame belongs to the TV's level; during a GM peek that is not the previewed level
		"tv_level": PlayLevels.tv_level(), "tv_level_label": MapLevels.level_label(doc, PlayLevels.tv_level()) if PlayLevels.is_multi() else "",
		"fog_size": [view.fog.get_map_size().x, view.fog.get_map_size().y] if view.fog != null else [r.size.x, r.size.y],
		# remotegap-fix: what the party sees right now (live vision polygons, map px) — the preview shows the three fog
		# states like the TV: unexplored (dark), explored (dim), visible now (clear)
		"vision_on": view.fog != null and bool((doc.get("fog", {}) as Dictionary).get("enabled", true)) and view.fog.uses_vision(),
		"vision": vision_polys(view),
		"darkness": snappedf(clampf(Store.f((doc.get("environment", {}) as Dictionary).get("darkness", 0.0)), 0.0, 1.0), 0.01) if doc.get("environment") is Dictionary else 0.0,
	}


static func _gm_audio() -> Dictionary:
	var a := Play.audio
	var buses: Array = []
	for s: Array in AudioBuses.STRIPS:
		buses.append({"id": str(s[0]), "label": I18n.t(str(s[1])), "volume": snappedf(a.bus_volume(s[0]), 0.01), "muted": a.is_bus_muted(s[0])})
	var layers: Array = []
	for i in a.layer_count():
		var l := a.layer(i)
		layers.append({"i": i, "name": _item_name(l.asset_id()), "on": bool(l.doc.get("enabled", true)), "playing": l.is_active(), "volume": snappedf(l.volume(), 0.01)})
	var pads: Array = []
	for id in a.all_pads():
		pads.append({"id": id, "name": _item_name(id), "loop": a.board.is_loop_on(id), "sounding": a.board.is_sounding(id)})
	var map_sounds: Array = []
	for i in a.map_sound_count():
		var ms := a.map_sound(i)
		map_sounds.append({"i": i, "name": _item_name(ms.asset_id()), "on": bool(ms.live.get("on", true)), "playing": ms.is_active()})
	var music := a.current("music")
	return {
		"buses": buses, "layers": layers, "pads": pads, "map_sounds": map_sounds,
		"music": {"name": _item_name(music) if not music.is_empty() else "", "playing": a.is_playing("music")},
		"playing": a.is_anything_playing(),
	}


static func _item_name(id: String) -> String:
	var it := Library.get_item(id)
	return str(it.get("name", "")) if not it.is_empty() else I18n.t("(missing)")


static func log_target() -> Dictionary:
	var live := SessionLog.live()
	if not live.is_empty():
		return live
	if Play.is_running():
		var sc := Play.active_scene()
		return {"campaign_id": str(sc.get("campaign_id", "")), "session_id": str(sc.get("session_id", ""))}
	return {}


static func _gm_log() -> Dictionary:
	var t := log_target()
	if t.is_empty():
		return {"available": false, "recent": []}
	var entries: Array = SessionLog.entries(str(t["campaign_id"]), str(t["session_id"]))
	var recent: Array = []
	for i in range(maxi(0, entries.size() - LOG_RECENT), entries.size()):
		var e: Dictionary = entries[i]
		var tm := str(e.get("time", ""))
		recent.append({"id": str(e.get("id", "")), "kind": str(e.get("kind", "")), "text": str(e.get("text", "")), "time": tm.substr(11, 5) if tm.length() >= 16 else "", "gm_only": bool(e.get("gm_only", false))})
	recent.reverse()
	return {"available": true, "live": SessionLog.is_live(), "recent": recent}

# ================================================================ commands

static func _ok(extra: Dictionary = {}) -> Dictionary:
	var d := {"ok": true}
	d.merge(extra)
	return d


static func _fail(error: String) -> Dictionary:
	return {"ok": false, "error": error}


static func _num(args: Dictionary, key: String, dflt: float = 0.0) -> float:
	var v: Variant = args.get(key, dflt)
	if v is float or v is int:
		var f := float(v)
		return f if is_finite(f) else dflt
	return dflt


static func _str(args: Dictionary, key: String, max_len: int = 200) -> String:
	var v: Variant = args.get(key, "")
	return str(v).left(max_len) if (v is String or v is StringName) else ""


## GM remote command. cmd = "<area>.<action>", args = Dictionary from the client (untrusted values).
static func gm_command(cmd: String, args: Dictionary) -> Dictionary:
	var area := cmd.get_slice(".", 0)
	match area:
		"init":
			return _cmd_init(cmd, args)
		"fog", "tv":
			return _cmd_map(cmd, args)
		"audio":
			return _cmd_audio(cmd, args)
		"scene", "level", "handout":
			return _cmd_scene(cmd, args)
		"dice":
			return roll(_str(args, "formula", MAX_FORMULA), str(args.get("mode", "")), "gm" if bool(args.get("hidden", true)) else "public", "")
		"log":
			return _cmd_log(args)
		"sheet":
			# the GM reads any character's sheet (read-only; ticking stays with the players and the desktop app)
			if cmd != "sheet.get":
				return _fail("unknown command")
			var id := _str(args, "id", 64)
			if Campaigns.get_character(id).is_empty():
				return _fail("character")
			return _sheet_get(id, false)
	return _fail("unknown command")


static func _cmd_init(cmd: String, args: Dictionary) -> Dictionary:
	var ini := Play.initiative
	match cmd:
		"init.next":
			if ini.is_empty():
				return _fail("empty")
			ini.next_turn()
		"init.prev":
			if not ini.in_combat():
				return _fail("no combat")
			ini.prev_turn()
		"init.end":
			ini.stop()
		"init.hp":
			var id := _str(args, "id", 64)
			var delta := clampi(int(_num(args, "delta")), -9999, 9999)
			if ini.find(id).is_empty() or delta == 0:
				return _fail("combatant")
			if delta < 0:
				ini.damage(id, -delta)
			else:
				ini.heal(id, delta)
		"init.cond":
			var id := _str(args, "id", 64)
			var cond := _str(args, "cond", 40)
			# rule conditions and own "custom:<id>" keys; exhaustion levels only through the plain "Exhaustion" chip
			if ini.find(id).is_empty() or not Conditions.is_known(cond) or Conditions.base_key(cond) != cond:
				return _fail("condition")
			if cond == "Concentration":
				ini.set_concentration(id, not bool(ini.find(id)["concentration"]))
			else:
				ini.toggle_condition(id, cond)
		_:
			return _fail("unknown command")
	return _ok()


static func _cmd_map(cmd: String, args: Dictionary) -> Dictionary:
	if not Play.is_running():
		return _fail("not running")
	match cmd:
		"tv.blackout":
			Play.set_blackout(bool(args.get("on", false)), str(Play.tv.get("blackout_text", "")))
			return _ok()
		"tv.freeze":
			Play.set_freeze(bool(args.get("on", false)))
			return _ok()
		"tv.initiative":
			Play.set_tv_option("show_initiative", bool(args.get("on", false)))
			return _ok()
	if not Play.has_map():
		return _fail("no map")
	var view := Play.get_view()
	var r := view.get_map_rect()
	var pos := Vector2(clampf(_num(args, "x", r.get_center().x), r.position.x, r.end.x), clampf(_num(args, "y", r.get_center().y), r.position.y, r.end.y))
	match cmd:
		"fog.circle":
			var cells := clampf(_num(args, "r", 3.0), 0.5, 30.0)
			Play.remote_fog_circle(pos, cells, bool(args.get("reveal", true)))
		"fog.region":
			var id := _str(args, "id", 64)
			if view.find_item("region", id).is_empty():
				return _fail("region")
			Play.run_item_action("region", id, "reveal" if bool(args.get("reveal", true)) else "hide")
		"fog.all":
			Play.fog_reveal_all()
		"fog.reset":
			Play.fog_reset()
		"fog.enabled":
			Play.set_fog_enabled(bool(args.get("on", true)))
		"tv.pan":
			Play.send_tv_view(pos)
		"tv.zoom":
			var factor := clampf(_num(args, "factor", 1.0), 0.25, 4.0)
			var z := Play.tv_zoom() * factor
			if str(Play.tv["mode"]) != "free":
				Play.set_tv_mode("free")
			Play.set_tv_zoom(z)
		"tv.mode":
			var mode := _str(args, "mode", 16)
			if not mode in ["physical", "fit", "follow", "free"]:
				return _fail("mode")
			Play.set_tv_mode(mode)
		_:
			return _fail("unknown command")
	return _ok()


static func _cmd_audio(cmd: String, args: Dictionary) -> Dictionary:
	var a := Play.audio
	match cmd:
		"audio.bus":
			var bus := _str(args, "bus", 16)
			if not _bus_ok(bus):
				return _fail("bus")
			if args.has("volume"):
				a.set_bus_volume(StringName(bus), clampf(_num(args, "volume", 0.8), 0.0, 1.0))
			if args.has("muted"):
				a.set_bus_muted(StringName(bus), bool(args["muted"]))
		"audio.layer":
			var i := int(_num(args, "i", -1))
			if i < 0 or i >= a.layer_count():
				return _fail("layer")
			if args.has("on"):
				a.set_layer_enabled(i, bool(args["on"]))
			if args.has("volume"):
				a.set_layer_volume(i, clampf(_num(args, "volume", 0.8), 0.0, 1.0))
		"audio.map_sound":
			var i := int(_num(args, "i", -1))
			if i < 0 or i >= a.map_sound_count():
				return _fail("map sound")
			a.set_map_sound_on(i, bool(args.get("on", true)))
		"audio.pad":
			var id := _str(args, "id", 64)
			if not a.all_pads().has(id):
				return _fail("pad")
			a.trigger_pad(id)
		"audio.music_next":
			a.music_next()
		"audio.music_pause":
			a.set_paused("music", bool(args.get("on", true)))
		"audio.stop_all":
			a.panic()
		_:
			return _fail("unknown command")
	a.changed.emit()
	return _ok()


static func _bus_ok(bus: String) -> bool:
	for s: Array in AudioBuses.STRIPS:
		if str(s[0]) == bus:
			return true
	return false


static func _cmd_scene(cmd: String, args: Dictionary) -> Dictionary:
	if not Play.is_running():
		return _fail("not running")
	match cmd:
		"scene.switch":
			var id := _str(args, "id", 64)
			for sc in Play.session_scenes():
				if str(sc["id"]) == id:
					if id != str(Play.active_scene().get("id", "")):
						Play.switch_scene(sc)
					return _ok()
			return _fail("scene")
		"level.show":
			var lid := _str(args, "id", 64)
			if not PlayLevels.is_multi() or not MapLevels.has(Play.active_map(), lid):
				return _fail("level")
			PlayLevels.show(lid, true)
			return _ok()
		"handout.show":
			var id := _str(args, "id", 64)
			for h in Play.active_scene().get("handouts", []):
				if h is Dictionary and str(h.get("id", "")) == id:
					Play.show_handout(h)
					return _ok()
			return _fail("handout")
		"handout.clear":
			Play.clear_handout()
			return _ok()
	return _fail("unknown command")


static func _cmd_log(args: Dictionary) -> Dictionary:
	var text := _str(args, "text", 2000).strip_edges()
	var kind := _str(args, "kind", 20)
	if not QUICK_LOG_KINDS.has(kind):
		kind = "note"
	if text.is_empty():
		return _fail("empty")
	var t := log_target()
	if t.is_empty():
		return _fail("no session")
	if kind != "note" and str(JournalKinds.info(kind)["text"]).count("%s") == 1:
		text = JournalKinds.text_for(kind, [text])
	var e := SessionLog.add_to(str(t["campaign_id"]), str(t["session_id"]), kind, text, {"gm_only": bool(args.get("gm_only", false)), "auto": false})
	return _ok() if not e.is_empty() else _fail("log")


## Roll through the dice module. visibility "gm" | "public" | "local" (player roll that stays on the phone).
static func roll(formula: String, mode: String, visibility: String, who: String) -> Dictionary:
	var f := formula.strip_edges()
	if f.is_empty() or f.length() > MAX_FORMULA:
		return _fail("formula")
	var opts := {}
	if mode == "adv" or mode == "dis":
		opts["mode"] = mode
	var res := DiceEngine.roll(f, opts)
	if not bool(res.get("ok", false)):
		return _fail(str(res.get("error", "formula")))
	if visibility != "local":
		res["visibility"] = visibility
		res["who"] = who
		res["kind"] = "roll"
		res = DiceHub.get_hub().record(res)
	return _ok({"roll": {"total": Store.i(res["total"]), "text": str(res.get("breakdown", "")), "notation": str(res.get("notation", "")),
		"crit": bool(res.get("crit", false)), "fumble": bool(res.get("fumble", false)), "visibility": visibility}})


## Player command for the device's own character.
## remotegap-fix: besides "roll" and "hp": "temp_hp" {value} and "death_save" {op: roll | success | fail | reset} —
## like "hp" only while the GM allows HP tracking (remote_allow_hp) and only for the device's own character.
## Character sheets (design 6.2): "sheet.get" {id?} (own character; a party link also another party member), and the ticks
## "sheet.slot" {level, delta}, "sheet.pact" {delta}, "sheet.resource" {id, delta}, "sheet.inspiration" {on}, "sheet.hit_die"
## {die} – only with sheet_allowed() (campaign table setting phone_sheet, default off); sheet.hit_die heals, so it also needs
## allow.hp. "sheet.death_save" = "death_save". Phones never rest (the GM does, in the app).
static func player_command(character_id: String, cmd: String, args: Dictionary, allow: Dictionary, role: String = "player") -> Dictionary:
	var ch: Dictionary = Campaigns.get_character(character_id) if not character_id.is_empty() else {}
	match cmd:
		"wiki.page":
			# wiki stage 5: one page of "What we know" (only pages the campaign knows or heard of, no GM parts)
			var pg := RemoteWiki.page(character_id, role, _str(args, "id", 64))
			return _ok({"page": pg}) if not pg.is_empty() else _fail("page")
		"atlas.place", "atlas.buy", "atlas.mark", "atlas.unmark":
			return RemoteTown.command(character_id, role, cmd, args)
		"roll":
			var public := bool(args.get("public", false)) and bool(allow.get("dice", false))
			if ch.is_empty() and public:
				public = false
			return roll(_str(args, "formula", MAX_FORMULA), str(args.get("mode", "")), "public" if public else "local", str(ch.get("name", "")))
		"hp":
			if not bool(allow.get("hp", false)):
				return _fail("not allowed")
			if ch.is_empty():
				return _fail("character")
			var delta := clampi(int(_num(args, "delta")), -999, 999)
			if delta == 0:
				return _fail("delta")
			# remotegap-fix (SRD 5.2): damage while at 0 HP is a failed death save (HP cannot go lower)
			if delta < 0 and is_dying(ch):
				return _ok({"death": death_save(character_id, "fail")})
			apply_hp(character_id, delta)
			return _ok()
		"temp_hp":
			# remotegap-fix: temporary HP of the own character (SRD 5.2: they do not stack — the new value replaces them)
			if not bool(allow.get("hp", false)):
				return _fail("not allowed")
			if ch.is_empty():
				return _fail("character")
			var v := int(_num(args, "value", -1.0))
			if v < 0 or v > 999:
				return _fail("value")
			var c := Play.initiative.find_by_character(character_id)
			if not c.is_empty():
				Play.initiative.set_temp_hp(str(c["id"]), v)   # Play mirrors it to the sheet
			else:
				ch["hp_temp"] = v
				Campaigns.save_character(ch)
			return _ok()
		"sheet.get":
			# the own character; a party link also any party member (role rules above), never anyone else
			var want := _str(args, "id", 64)
			if want.is_empty() or want == character_id:
				if ch.is_empty():
					return _fail("character")
				return _sheet_get(character_id, sheet_allowed(character_id))
			if role == "party" and is_party_member(want):
				return _sheet_get(want, false)
			return _fail("not allowed")
		"sheet.slot", "sheet.pact", "sheet.resource", "sheet.inspiration", "sheet.hit_die":
			return _sheet_tick(character_id, cmd, args, allow)
		"death_save", "sheet.death_save":
			if not bool(allow.get("hp", false)):
				return _fail("not allowed")
			if ch.is_empty():
				return _fail("character")
			var op := _str(args, "op", 12)
			if not op in ["roll", "success", "fail", "reset"]:
				return _fail("op")
			if op != "reset" and not is_dying(ch):
				return _fail("not dying")
			return _ok({"death": death_save(character_id, op)})
	return _fail("forbidden")


# ================================================================ character sheets on the phones (design 6.2)

## May this device tick its own sheet (spell slots, pact slots, class resources, hit dice, inspiration)? Only for a
## character of the RUNNING campaign whose table setting "phone_sheet" is on (Q2: default off; nothing running → false).
static func sheet_allowed(character_id: String) -> bool:
	var cid := running_campaign_id()
	return not cid.is_empty() and in_running_campaign(character_id) and CampaignRules.is_on(cid, PHONE_SHEET)


## The phone snapshot of a sheet (≤ 64 KB; "view" tells the phone how much to unfold). The setting "All sections expanded"
## sends the full kind (personality, notes and senses included), shrunk to the same size limit.
static func _sheet_get(character_id: String, can_tick: bool) -> Dictionary:
	var view := sheet_view()
	var snap := SheetSnapshot.build(character_id, view if view == "full" else "compact", {"can_tick": can_tick})
	if snap.is_empty():
		return _fail("character")
	if view == "full":
		SheetSnapshot.fit(snap, SheetSnapshot.MAX_COMPACT)
	return _ok({"sheet": snap, "view": view})


## One tick on the own sheet through SheetService.apply (saved at once, rev + 1). Refused with "not allowed" unless
## sheet_allowed(); sheet.hit_die heals and therefore also needs allow.hp (HP tracking on phones).
static func _sheet_tick(character_id: String, cmd: String, args: Dictionary, allow: Dictionary) -> Dictionary:
	if character_id.is_empty() or Campaigns.get_character(character_id).is_empty():
		return _fail("character")
	if not sheet_allowed(character_id):
		return _fail("not allowed")
	var delta := clampi(int(_num(args, "delta", 1.0)), -1, 1)
	var r: Dictionary
	match cmd:
		"sheet.slot":
			var level := int(_num(args, "level", 0.0))
			if level < 1 or level > 9 or delta == 0:
				return _fail("level")
			r = SheetService.apply(character_id, "use_slot", {"level": level, "delta": delta})
		"sheet.pact":
			if delta == 0:
				return _fail("delta")
			r = SheetService.apply(character_id, "use_pact", {"delta": delta})
		"sheet.resource":
			var id := _str(args, "id", 64)
			if id.is_empty() or delta == 0:
				return _fail("resource")
			r = SheetService.apply(character_id, "use_resource", {"id": id, "delta": delta})
		"sheet.inspiration":
			if not (args.get("on") is bool):
				return _fail("on")
			r = SheetService.apply(character_id, "set_inspiration", {"on": bool(args["on"])})
		"sheet.hit_die":
			if not bool(allow.get("hp", false)):
				return _fail("not allowed")
			return _hit_die(character_id, _str(args, "die", 8))
		_:
			return _fail("unknown command")
	if not bool(r.get("ok", false)):
		return _fail(str(r.get("error", "sheet")))
	return _ok({"result": r.get("result", {})})


## Spend one hit die from the phone: the app rolls 1dN (dice module, GM-visible, logged as the character's roll), the sheet
## heals roll + CON modifier; a combatant of the character in the initiative heals by the same amount (it mirrors to the
## sheet, so both stay equal).
static func _hit_die(character_id: String, die: String) -> Dictionary:
	if not RegEx.create_from_string("^d\\d{1,3}$").search(die):
		return _fail("die")
	var d := SheetService.derived(character_id)
	var hd: Variant = (d.get("hit_dice", {}) as Dictionary).get(die) if d.get("hit_dice") is Dictionary else null
	if not (hd is Dictionary) or Store.i((hd as Dictionary).get("spent", 0)) >= Store.i((hd as Dictionary).get("max", 0)):
		return _fail("no hit dice left")
	var ch: Dictionary = Campaigns.get_character(character_id)
	var hp_before := Store.i(ch.get("hp", 0))
	var res := DiceTray.roll("1" + die, {"who": str(ch.get("name", "")), "kind": "hit_die", "visibility": "gm", "open": false,
		"label": I18n.t("Hit die %s") % die})
	if not bool(res.get("ok", false)):
		return _fail("roll")
	var n := Store.i(res["total"])
	var r := SheetService.apply(character_id, "spend_hit_die", {"die": die, "roll": n})
	if not bool(r.get("ok", false)):
		return _fail(str(r.get("error", "sheet")))
	var healed := Store.i((r.get("result", {}) as Dictionary).get("healed", 0)) if r.get("result") is Dictionary else 0
	var c := Play.initiative.find_by_character(character_id)
	if healed > 0 and not c.is_empty() and Store.i(c.get("hp", 0)) == hp_before:
		Play.initiative.heal(str(c["id"]), healed)
	return _ok({"roll": {"total": n, "text": str(res.get("breakdown", "")), "notation": str(res.get("notation", "")),
		"crit": false, "fumble": false, "visibility": "gm"}, "healed": healed, "die": die})


## HP +/- delta of a character the way the table sees it: through its token on the shown level (Play.token_add_hp →
## combatant / token / sheet), else its initiative combatant, else the sheet. remotegap-fix: temporary HP absorb damage
## first on every path (the initiative does that itself), and HP above 0 end the death saves.
static func apply_hp(character_id: String, delta: int) -> void:
	var ch: Dictionary = Campaigns.get_character(character_id)
	if ch.is_empty() or delta == 0:
		return
	var c := Play.initiative.find_by_character(character_id)
	if delta < 0 and c.is_empty():
		var temp := Store.i(ch.get("hp_temp", 0))
		var absorbed := mini(temp, -delta)
		if absorbed > 0:
			ch["hp_temp"] = temp - absorbed
			delta += absorbed
			Campaigns.save_character(ch)
			if delta == 0:
				return
	# remotegap: the character's token may stand on a level the GM does not look at (the TV's level during a
	# peek): only a token on the shown level goes through Play.token_add_hp(); otherwise the combatant / sheet path
	# below mirrors the HP to the token on every level (Play._on_initiative_changed / _sync_pc_tokens)
	var tid := ""
	for t in Play.tokens():
		if str((t as Dictionary).get("character_id", "")) == character_id:
			tid = str(t.get("id", ""))
			break
	if not tid.is_empty():
		Play.token_add_hp(tid, delta)
	elif not c.is_empty():
		if delta < 0:
			Play.initiative.damage(str(c["id"]), -delta)
		else:
			Play.initiative.heal(str(c["id"]), delta)
	else:
		ch["hp"] = clampi(Store.i(ch.get("hp", 0)) + delta, 0, maxi(1, Store.i(ch.get("hp_max", 1))))
		Campaigns.save_character(ch)
	if Store.i(Campaigns.get_character(character_id).get("hp", 0)) > 0:
		clear_death_saves(character_id)

# ================================================================ death saves (remotegap-fix)
# SRD 5.2 (CC-BY-4.0), in own words: at 0 HP a character rolls a d20 — 10 or higher is a success, lower a failure; a 1
# counts as two failures, a 20 brings the character back with 1 HP. Three successes: stable. Three failures: dead.
# Damage at 0 HP is one failure. Any healing ends the saves. Stored on the character sheet as
# `death_saves: {success, fail}` (additive key; cleared when the character has HP again).

const DEATH_KEY := "death_saves"


## A character at 0 HP that tracks HP (hp_max > 0) and is not marked dead.
static func is_dying(ch: Dictionary) -> bool:
	return not ch.is_empty() and Store.i(ch.get("hp_max", 0)) > 0 and Store.i(ch.get("hp", 0)) == 0 and str(ch.get("status", "active")) != "dead"


## {success, fail} of a character (0 while it has HP).
static func death_counts(ch: Dictionary) -> Dictionary:
	var d: Variant = ch.get(DEATH_KEY, {})
	if Store.i(ch.get("hp", 0)) > 0 or not (d is Dictionary):
		return {"success": 0, "fail": 0}
	return {"success": clampi(Store.i((d as Dictionary).get("success", 0)), 0, 3), "fail": clampi(Store.i((d as Dictionary).get("fail", 0)), 0, 3)}


## What the phone / tablet shows: {} while the character has HP, else {success, fail, state: dying | stable | dead}.
static func death_view(ch: Dictionary) -> Dictionary:
	if ch.is_empty() or Store.i(ch.get("hp_max", 0)) <= 0 or Store.i(ch.get("hp", 0)) > 0:
		return {}
	var d := death_counts(ch)
	var state := "dying"
	if int(d["fail"]) >= 3 or str(ch.get("status", "active")) == "dead":
		state = "dead"
	elif int(d["success"]) >= 3:
		state = "stable"
	d["state"] = state
	return d


## One death-save step for a character at 0 HP. op: roll (d20 through the dice module, GM-visible, logged) | success |
## fail | reset. Returns the new death_view() plus {roll} for a roll and {revived} after a natural 20.
## by_gm: made in the app, not on a phone.
static func death_save(character_id: String, op: String, by_gm := false) -> Dictionary:
	var ch: Dictionary = Campaigns.get_character(character_id)
	if ch.is_empty():
		return {}
	var d := death_counts(ch)
	var was := str(death_view(ch).get("state", ""))
	var out := {}
	var name := str(ch.get("name", ""))
	match op:
		"reset":
			d = {"success": 0, "fail": 0}
		"success":
			d["success"] = mini(3, int(d["success"]) + 1)
		"fail":
			d["fail"] = mini(3, int(d["fail"]) + 1)
		"roll":
			var res := DiceEngine.roll("1d20", {"label": I18n.t("Death save")})
			if not bool(res.get("ok", false)):
				return {}
			res["visibility"] = "gm"
			res["who"] = name
			res["kind"] = "roll"
			res = DiceHub.get_hub().record(res)
			var n := Store.i(res["total"])
			out["roll"] = {"total": n, "text": str(res.get("breakdown", "")), "notation": str(res.get("notation", "")),
				"crit": n == 20, "fumble": n == 1, "visibility": "gm"}
			if n == 20:
				ch[DEATH_KEY] = {"success": 0, "fail": 0}
				Campaigns.save_character(ch)
				apply_hp(character_id, 1)
				out["revived"] = true
				_death_notice(name, I18n.t("%s rolls a natural 20 on a death save and is back with 1 HP.") % name, false)
				out.merge(death_view(Campaigns.get_character(character_id)))
				return out
			if n == 1:
				d["fail"] = mini(3, int(d["fail"]) + 2)
			elif n >= 10:
				d["success"] = mini(3, int(d["success"]) + 1)
			else:
				d["fail"] = mini(3, int(d["fail"]) + 1)
	out.merge(_write_deaths(ch, d, was))
	if by_gm and op == "roll":
		var n := Store.i(out["roll"]["total"])
		App.toast(I18n.t("%s rolls %d: a successful death save.") % [name, n] if n >= 10
			else (I18n.t("%s rolls a 1: two failed death saves.") % name if n == 1 else I18n.t("%s rolls %d: a failed death save.") % [name, n]), "info")
	elif not by_gm and (op != "roll" or str(out.get("state", "")) == was):
		_death_toast(I18n.t("%s: death saves %d successes, %d failures (from the phone)") % [name, int(d["success"]), int(d["fail"])])
	return out


## The GM sets the circles by hand.
static func set_death_saves(character_id: String, success: int, fail: int) -> void:
	var ch: Dictionary = Campaigns.get_character(character_id)
	if is_dying(ch):
		_write_deaths(ch, {"success": clampi(success, 0, 3), "fail": clampi(fail, 0, 3)}, str(death_view(ch).get("state", "")))


static func _write_deaths(ch: Dictionary, d: Dictionary, was: String) -> Dictionary:
	var name := str(ch.get("name", ""))
	ch[DEATH_KEY] = d
	Campaigns.save_character(ch)
	var view := death_view(ch)
	var state := str(view.get("state", ""))
	if state != was:
		if state == "dead":
			_death_notice(name, I18n.t("%s failed three death saves.") % name, true)
		elif state == "stable":
			_death_notice(name, I18n.t("%s is stable (three successful death saves).") % name, true)
	return view


## Healing (or the GM) gave the character HP again: its death saves are over.
static func clear_death_saves(character_id: String) -> void:
	var ch: Dictionary = Campaigns.get_character(character_id)
	if ch.is_empty() or not ch.has(DEATH_KEY):
		return
	if Store.i(ch.get("hp", 0)) > 0:
		ch.erase(DEATH_KEY)
		Campaigns.save_character(ch)


static func _death_notice(_name: String, text: String, log_it: bool) -> void:
	_death_toast(text)
	if log_it:
		SessionLog.add("note", text, {"auto": true})


static func _death_toast(text: String) -> void:
	if not App.is_headless():
		App.toast(text, "info")

# ================================================================ map preview (remotegap-fix)

const VISION_MAX_POINTS := 3000


## The party's live vision polygons (map px, rounded) for the GM's map preview — at most VISION_MAX_POINTS points (long
## outlines are thinned out evenly). [] without vision fog.
static func vision_polys(view: MapView) -> Array:
	var out: Array = []
	if view == null or view.fog == null or not view.fog.uses_vision():
		return out
	var polys: Array[PackedVector2Array] = view.get_visible_polygons()
	var total := 0
	for p in polys:
		total += p.size()
	var step := maxi(1, ceili(float(total) / float(VISION_MAX_POINTS)))
	for p in polys:
		if p.size() < 3:
			continue
		var flat: Array = []
		var i := 0
		while i < p.size():
			flat.append(roundi(p[i].x))
			flat.append(roundi(p[i].y))
			i += step
		if flat.size() >= 6:
			out.append(flat)
	return out
