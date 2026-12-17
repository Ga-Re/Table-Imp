extends Node
## Wave-8 integration regressions (docs/reports/wave8-integrate.md): cross-module wiring of the gap-closing wave.
##  A  REAL map editor saves the running map → Play reloads live, runtime state kept (PC position, HP, condition, door)
##  B  GM peek while the TV renders the party's level (own MapView, window attached to it, not frozen)
##  C  blackout lies over the dice overlay: a public roll during the blackout is not shown on the TV, logged once
##  D  save rolls from a Play stat-block link: real character bonus (Rogue 3, Dex 16 → +5), logged once
##  E  HP threshold events from Play → session log (enemy bloodied GM-only, PC down public, once each)
##  F  calendar sun model → light_state → Play darkness on outdoor levels (solar-noon offset, polar-night table)
##  G  generators NPC → people NpcStore entity + linked scene note → notes view NPC banner → people view
##  H  remote "phones without the player display" respects blackout and the Ready screen
##  I  closed requests: ⌘D call sites, webdav cert_info (no NUL warning), journal crit words, map from picture
##     (estimate → hidden grid), death saves on the sheet, neutral keychain service, shot.gd low-processor guard
##   tools/godot.sh -s res://tools/test.gd -- res://tests/integrate_w8_test.gd

var failures := 0
var checks := 0
var fx: Dictionary = {}


func ok(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)
	var follow_was := PlayLevels.follow()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	_fixture()
	Play.start_scene(fx["scene"])
	await frames(3)
	ok(Play.is_running() and SessionLog.live().get("session_id", "") == fx["sid"], "fixture: scene running, session log live")
	await _test_editor_reload_and_peek()
	await _test_blackout_over_dice()
	await _test_saves_logged_once()
	await _test_hp_thresholds()
	await _test_sun_model_light()
	await _test_npc_from_generators()
	await _test_remote_without_tv()
	Play.stop()
	await frames(2)
	await _test_closed_requests()
	RemoteApi.assume_tv_open_for_tests = false
	Remote.set_phones_without_tv(false)
	App.set_setting(PlayLevels.SETTING_FOLLOW, follow_was)
	print("integrate_w8_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ---------------------------------------------------------------- fixture

func _token(name: String, pos: Vector2, kind: String, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["id"] = id
	return t


## Campaign with a Rogue 3 (Dex 16), a running session, a scene with a text handout and a two-level map: ground floor
## (outdoor, time of day follows the calendar) with the rogue's token, a goblin (7 HP) and a door; "Upper" with an orc.
func _fixture() -> void:
	var c := Campaigns.create_campaign("W8 campaign")
	var cid := str(c["id"])
	var ch := Model.character("Rin")
	ch["class_name"] = "Rogue"
	ch["level"] = 3
	ch["abilities"]["dex"] = 16
	ch["hp"] = 20
	ch["hp_max"] = 20
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(cid, "W8 night")
	s["status"] = "running"
	Campaigns.save_session(s)
	var doc := Model.map("W8 tower", 2000, 1200)
	doc["environment"]["daylight"] = true
	doc["environment"]["darkness"] = 0.0
	var pc := _token("Rin", Vector2(250, 250), "pc", "pc1")
	pc["character_id"] = str(ch["id"])
	pc["hp"] = 20
	pc["hp_max"] = 20
	doc["tokens"].append(pc)
	var gob := _token("Goblin", Vector2(600, 600), "monster", "gob1")
	gob["hp"] = 7
	gob["hp_max"] = 7
	doc["tokens"].append(gob)
	var door := Model.wall("door")
	door["id"] = "door1"
	door["points"] = [[1000, 500], [1000, 600]]
	door["door"] = Model.DOOR_DOOR
	doc["walls"].append(door)
	MapLevels.migrate(doc)
	MapLevels.list(doc)[0]["outdoor"] = true
	var up := MapLevels.add(doc, "Upper", {"outdoor": false})
	(MapLevels.data_of(doc, str(up["id"]))["tokens"] as Array).append(_token("Orc", Vector2(900, 300), "monster", "orc1"))
	var item := Library.create_item("map", "W8 tower", {"doc": doc})
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Gatehouse")
	sc["map_id"] = str(item["id"])
	var ho := Model.handout("Sealed letter")
	ho["id"] = "w8ho"
	ho["text"] = "The north gate is **barred**."
	sc["handouts"] = [ho]
	Campaigns.save_scene(sc)
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	fx = {"cid": cid, "sid": str(s["id"]), "ch": str(ch["id"]), "map_id": str(item["id"]), "up": str(up["id"]),
		"scene": Campaigns.find_scene(str(sc["id"])), "ho": ho}


func _entries_with(needle: String) -> Array:
	var out: Array = []
	for e: Dictionary in SessionLog.entries(fx["cid"], fx["sid"]):
		if str(e["text"]).contains(needle):
			out.append(e)
	return out


func _entries_for_roll(roll_id: String) -> Array:
	var out: Array = []
	for e: Dictionary in SessionLog.entries(fx["cid"], fx["sid"]):
		if str((e.get("refs", {}) as Dictionary).get("roll", "")) == roll_id:
			out.append(e)
	return out

# ---------------------------------------------------------------- A + B: editor save → live reload, GM peek

func _test_editor_reload_and_peek() -> void:
	var v := Play.get_view()
	v.move_token("pc1", Vector2(420, 380))
	Play.token_add_hp("gob1", -1)                       # 7 → 6: no threshold yet
	Play.token_toggle_condition("gob1", "Poisoned")
	Play.toggle_door("door1")
	# a stand-in player window (headless cannot open the native one)
	var w := PlayWindow.new()
	get_tree().root.add_child(w)
	Play.window = w
	PlayLevels.on_window_opened()
	await frames(1)
	PlayLevels.show(fx["up"])                          # B: the GM peeks upstairs
	await frames(1)
	var tvv := PlayLevels.tv_view()
	ok(PlayLevels.is_peeking() and tvv != null and tvv != v, "B: peek → the TV gets its own MapView")
	ok(w.view == tvv and not w.is_frozen(), "B: the player window renders the party's level live (not frozen)")
	ok(tvv != null and not tvv.find_item("token", "pc1").is_empty() and tvv.find_item("token", "orc1").is_empty(), "B: the TV world holds the party's level only")
	ok(MapLevels.active_id(Play.active_map()) == fx["up"], "B: the GM view shows the upper floor")
	# A: the REAL map editor opens the running map, adds a wall on the ground floor, saves
	var host := Control.new()
	host.size = Vector2(1400, 900)
	get_tree().root.add_child(host)
	var ed: MapEditorView = MapEditorView.new()
	host.add_child(ed)
	ed.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(3)
	ok(bool(ed.open_map(fx["map_id"])), "A: editor opened the running map")
	await frames(3)
	var reloads := Play.live_reloads
	var w2 := Model.wall("solid")
	w2["id"] = "w8wall"
	w2["points"] = [[100, 900], [600, 900]]
	(ed.doc["walls"] as Array).append(w2)
	ed.mark_dirty()
	ed.save_now(true)
	await get_tree().create_timer(1.3).timeout
	await frames(2)
	ok(Play.live_reloads == reloads + 1, "A: the editor's save reloads the running map once (%d)" % (Play.live_reloads - reloads))
	ok(Play.is_running() and str(Play.active_scene().get("id", "")) == str(fx["scene"]["id"]), "A: the scene keeps running")
	var pc := Play.find_token_any("pc1")
	var g := Play.find_token_any("gob1")
	ok(Store.v2(pc.get("pos")).distance_to(Vector2(420, 380)) < 0.5, "A: PC running position kept (%s)" % str(pc.get("pos")))
	ok(Store.i(g.get("hp", -1)) == 6 and (g.get("conditions", []) as Array).has("Poisoned"), "A: goblin HP + condition kept (%s, %s)" % [g.get("hp"), g.get("conditions")])
	var has_wall := false
	for wl in MapLevels.data_of(Play.active_map(), MapLevels.FIRST_ID)["walls"]:
		has_wall = has_wall or str(wl.get("id", "")) == "w8wall"
	ok(has_wall, "A: the editor's new wall is in the running map")
	ok(PlayLevels.is_peeking() and PlayLevels.tv_level() == MapLevels.FIRST_ID, "A+B: the peek survives the live reload (TV on the party's level)")
	host.queue_free()
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)
	ok(not PlayLevels.is_peeking() and w.view == v, "B: back on the party's level: one world again")
	ok(v.get_door_state("door1") == Model.DOOR_OPEN, "A: the opened door stays open through the reload (%d)" % v.get_door_state("door1"))
	fx["window"] = w

# ---------------------------------------------------------------- C: blackout over the dice overlay

func _test_blackout_over_dice() -> void:
	var w: PlayWindow = fx["window"]
	ok(w.dice != null, "C: the player window hosts the dice overlay")
	Play.set_blackout(true)
	await frames(1)
	var r1 := DiceTray.roll("1d20+3", {"visibility": "public", "label": "Blackout roll"})
	await frames(1)
	ok(bool(r1.get("ok", false)) and not w.dice.is_showing(), "C: a public roll under the blackout is NOT drawn on the TV")
	ok(_entries_for_roll(str(r1.get("id", ""))).size() == 1, "C: …but it is logged exactly once (%d)" % _entries_for_roll(str(r1.get("id", ""))).size())
	Play.set_blackout(false)
	await frames(1)
	var r2 := DiceTray.roll("1d20+3", {"visibility": "public", "label": "Visible roll"})
	await frames(1)
	ok(w.dice.is_showing(), "C: without the blackout the public roll is shown on the TV")
	Play.set_ready_screen(true)
	await frames(1)
	ok(not w.dice.is_showing() and w.dice.is_covered(), "C: the Ready screen also covers (and clears) the dice card")
	Play.set_ready_screen(false)
	ok(_entries_for_roll(str(r2.get("id", ""))).size() == 1, "C: the visible roll is logged once")

# ---------------------------------------------------------------- D: saves with real bonuses, logged once

func _test_saves_logged_once() -> void:
	var payload := {"k": "save", "dc": 13, "ab": "dex", "l": "Fire breath", "w": "Dragon", "d": ["4d6"], "h": true}
	var n0 := SessionLog.entries(fx["cid"], fx["sid"]).size()
	var res := PlaySaves.roll(payload, PackedStringArray(["pc1", "gob1"]))
	await frames(1)
	ok(bool(res.get("ok", false)) and (res.get("saves", []) as Array).size() == 2, "D: one save per target")
	var by := {}
	for e in res.get("saves", []):
		by[PlaySaves.token_of(e)] = e
	ok(int((by.get("pc1", {}) as Dictionary).get("bonus", -99)) == 5, "D: the rogue's real Dex save bonus +5 (got %s)" % str((by.get("pc1", {}) as Dictionary).get("bonus")))
	ok(int((by.get("gob1", {}) as Dictionary).get("bonus", -99)) == 0, "D: a bare token saves at +0")
	for e: Dictionary in res.get("saves", []):
		var rid := str(e.get("record_id", ""))
		ok(not rid.is_empty() and _entries_for_roll(rid).size() == 1, "D: %s's save is logged exactly once (%d)" % [e.get("name", ""), _entries_for_roll(rid).size()])
	var news: Array = SessionLog.entries(fx["cid"], fx["sid"]).slice(n0)
	var dice_n := 0
	for e: Dictionary in news:
		if str(e["kind"]) == "dice":
			dice_n += 1
	# one damage roll (shared by the group, SRD: same damage for every target) + one entry per save, nothing twice
	ok(dice_n == 3 and news.size() == 3, "D: damage roll + two saves, no duplicates from another path (%s)" % str(news.map(func(x: Dictionary) -> String: return "%s: %s" % [x["kind"], x["text"]])))
	var n := PlaySaves.apply_damage(res)
	ok(PlaySaves.apply_damage(res) == 0 and n >= 0, "D: damage is applied once")
	# put HP back for the threshold test
	Play.token_add_hp("pc1", 999)
	var g := Play.find_token_any("gob1")
	Play.token_add_hp("gob1", 6 - Store.i(g.get("hp", 6)))

# ---------------------------------------------------------------- E: HP threshold events

func _test_hp_thresholds() -> void:
	SessionLog._clock_skew = 50000.0
	ok(Store.i(Play.find_token_any("gob1").get("hp", -1)) == 6, "E: goblin back at 6/7 HP")
	Play.token_add_hp("gob1", -3)        # 6 → 3 of 7: bloodied
	var bl := _entries_with("Goblin is bloodied")
	ok(bl.size() == 1 and bool((bl[0] as Dictionary).get("gm_only", false)), "E: enemy bloodied logged once, GM only (%d)" % bl.size())
	SessionLog._clock_skew += 200.0
	Play.token_add_hp("pc1", -999)       # PC to 0
	var dn := _entries_with("Rin is down")
	ok(dn.size() == 1 and not bool((dn[0] as Dictionary).get("gm_only", true)), "E: PC down logged once, public (%d)" % dn.size())
	ok(not SessionLog.export_markdown(fx["cid"], fx["sid"], false).contains("Goblin is bloodied"), "E: the GM-only enemy event stays out of the player export")
	SessionLog._clock_skew += 200.0
	Play.token_add_hp("pc1", 20)
	ok(_entries_with("Rin is back on their feet").size() <= 1, "E: healing from 0 logs at most one 'back on their feet'")
	SessionLog._clock_skew = 0.0

# ---------------------------------------------------------------- F: sun model → light in Play

func _set_hour(hour: int) -> void:
	var cid: String = fx["cid"]
	var day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + hour * 60)


func _test_sun_model_light() -> void:
	var cid: String = fx["cid"]
	var sky: PlaySky = Play.sky
	ok(sky.follows_daylight(), "F: the outdoor ground floor follows the calendar")
	CampaignCalendar.set_sun(cid, {"mode": "latitude", "latitude": 45.0, "noon_offset": 0})
	_set_hour(12)
	await frames(1)
	var noon := Play.darkness()
	var ls := CampaignCalendar.light_state(cid)
	ok(noon < 0.2 and absf(noon - float(ls["darkness"])) < 0.05, "F: noon at 45° is bright in Play and equals light_state (%.2f vs %.2f)" % [noon, ls["darkness"]])
	# the GM moves solar noon by 12 h: the same clock time is now the middle of the night — event driven
	CampaignCalendar.set_sun(cid, {"noon_offset": 720})
	await frames(1)
	var shifted := Play.darkness()
	ok(shifted > 0.4 and absf(shifted - float(CampaignCalendar.light_state(cid)["darkness"])) < 0.05, "F: solar noon moved by 12 h → Play darkens at once (%.2f)" % shifted)
	# a table with polar night in every month: dark at noon
	var months := (CampaignCalendar.defn(cid).get("months", []) as Array).size()
	var rows: Array = []
	for i in months:
		rows.append({"polar": "night", "sunrise": 600, "sunset": 840})
	CampaignCalendar.set_sun(cid, {"mode": "table", "noon_offset": 0, "table": rows})
	await frames(1)
	ok(str(CampaignCalendar.light_state(cid).get("polar", "")) == "night" and Play.darkness() > 0.4, "F: polar-night table → dark at noon in Play (%.2f)" % Play.darkness())
	# indoor level: the sun model does not reach it
	PlayLevels.show(fx["up"])
	await frames(1)
	ok(not sky.follows_daylight() and Play.darkness() < 0.05, "F: an indoor level ignores the sun model (%.2f)" % Play.darkness())
	PlayLevels.show(MapLevels.FIRST_ID)
	CampaignCalendar.set_sun(cid, {"mode": "climate", "table": []})
	await frames(1)

# ---------------------------------------------------------------- G: NPC entity from the generators

func _test_npc_from_generators() -> void:
	var r := GenEngine.npc({"species": "dwarf", "gender": "f"}, 4242)
	var before := NpcStore.count()
	GenActions.add_to_scene(self, r)     # Play runs: goes straight into the running scene
	await frames(1)
	ok(NpcStore.count() == before + 1, "G: 'Add to scene' creates a real NPC entity")
	var npc: Dictionary = {}
	for d: Dictionary in NpcStore.list():
		if str(d.get("name", "")) == GenEngine.field_text(r, "name"):
			npc = d
	ok(not npc.is_empty() and (npc.get("campaign_ids", []) as Array).has(fx["cid"]), "G: the NPC belongs to the running campaign")
	var nids: Array = npc.get("note_ids", [])
	ok(nids.size() == 1, "G: the NPC has its scene note")
	var note: Dictionary = Notes.get_note(str(nids[0])) if nids.size() == 1 else {}
	ok(str(note.get("scene", "")) == str(fx["scene"]["id"]) and str((note.get("extra", {}) as Dictionary).get("dmc_npc", "")) == str(npc.get("id", "")), "G: the note is linked to the scene and to the NPC (dmc_npc)")
	# notes view: the note names its NPC and opens it
	var nv: Control = (load("res://notes/notes_view.gd") as GDScript).new()
	nv.size = Vector2(1100, 680)
	add_child(nv)
	await frames(2)
	nv.call("open", {"note_id": str(note.get("id", ""))})
	await frames(2)
	var banner: Collapsible = nv.get("_banner_npc")
	var lbl: Label = nv.get("_banner_npc_label")
	ok(banner != null and banner.expanded and lbl != null and lbl.text.contains(str(npc.get("name", ""))), "G: notes view shows the linked-NPC banner with the NPC's name")
	var nav := {"view": "", "args": {}}
	var cb := func(view: String, args: Dictionary) -> void:
		nav["view"] = view
		nav["args"] = args
	var connected := App.has_signal("navigate_requested")
	if connected:
		App.navigate_requested.connect(cb)
	for b in banner.find_children("*", "Button", true, false):
		if (b as Button).text == tr("Open NPC"):
			(b as Button).pressed.emit()
	if connected:
		App.navigate_requested.disconnect(cb)
		ok(nav["view"] == "people" and str((nav["args"] as Dictionary).get("npc_id", "")) == str(npc.get("id", "")), "G: 'Open NPC' navigates to people/{npc_id}")
	# a note without an NPC hides the banner
	var plain := Notes.create_note(fx["cid"], "Plain note", {})
	nv.call("open", {"note_id": str(plain["id"])})
	await frames(2)
	ok(not banner.expanded, "G: a note without a linked NPC shows no banner")
	nv.queue_free()
	await frames(1)

# ---------------------------------------------------------------- H: remote without the TV respects blackout

func _test_remote_without_tv() -> void:
	var w: PlayWindow = fx["window"]
	Play.window = null                      # the player display is closed
	w.detach()
	w.queue_free()
	await frames(1)
	RemoteApi.assume_tv_open_for_tests = false
	var allow := {"hp": false, "dice": true}
	Play.show_handout(fx["ho"])
	var st := RemoteApi.player_state(fx["ch"], "player", allow)
	ok((st["handout"] as Dictionary).is_empty(), "H: setting off + display closed → no handout on the phones")
	Remote.set_phones_without_tv(true)
	st = RemoteApi.player_state(fx["ch"], "player", allow)
	ok(str((st["handout"] as Dictionary).get("text", "")).contains("barred"), "H: setting on → the handout reaches the phones without the TV")
	Play.set_blackout(true)
	st = RemoteApi.player_state(fx["ch"], "player", allow)
	ok(not JSON.stringify(st).contains("barred") and str(st.get("title", "")).is_empty(), "H: setting on + blackout → nothing reaches the phones")
	Play.set_blackout(false)
	Play.set_ready_screen(true)
	st = RemoteApi.player_state(fx["ch"], "player", allow)
	ok(not JSON.stringify(st).contains("barred"), "H: the Ready screen hides it from the phones too")
	Play.set_ready_screen(false)
	st = RemoteApi.player_state(fx["ch"], "player", allow)
	ok(str((st["handout"] as Dictionary).get("text", "")).contains("barred"), "H: cover lifted → back on the phones")
	Remote.set_phones_without_tv(false)

# ---------------------------------------------------------------- I: closed requests of this wave

func _test_closed_requests() -> void:
	# ⌘D call sites use the exact-modifier helper (⌘⇧D = dice tray never duplicates)
	for p: String in ["res://asset_editor/asset_editor_view.gd", "res://campaign/campaign_view.gd", "res://editor/map_editor_view.gd"]:
		ok(FileAccess.get_file_as_string(p).contains("UI.is_duplicate_key("), "I: %s uses UI.is_duplicate_key" % p.get_file())
	ok(not FileAccess.get_file_as_string("res://campaign/campaign_view.gd").contains("KEY_D and (e.meta_pressed"), "I: campaign tree no longer tests KEY_D by hand")
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = KEY_D
	ev.meta_pressed = true
	ev.shift_pressed = true
	ok(not UI.is_duplicate_key(ev), "I: ⌘⇧D is not a duplicate")
	# webdav: cert_info reads the PEM text (no X509Certificate.save_to_string → no NUL warning)
	var src := FileAccess.get_file_as_string("res://sync/webdav_provider.gd")
	ok(not src.contains("save_to_string()"), "I: webdav_provider.gd never calls save_to_string()")
	var crypto := Crypto.new()
	var key := crypto.generate_rsa(2048)
	var cert := crypto.generate_self_signed_certificate(key, "CN=dmc-w8.local,O=DMC,C=DE")
	var path := App.cache_dir().path_join("w8_cert.crt")
	cert.save(path)
	var pem := FileAccess.get_file_as_string(path)
	var fp := WebDavProvider.cert_info(pem)
	ok(fp.begins_with("SHA-256 ") and fp.length() == "SHA-256 ".length() + 32 * 3 - 1, "I: cert_info gives a SHA-256 fingerprint (%s)" % fp.left(30))
	var b64 := ""
	var inside := false
	for raw in pem.split("\n"):
		var line := raw.strip_edges()
		if line.begins_with("-----BEGIN"):
			inside = true
		elif line.begins_with("-----END"):
			break
		elif inside:
			b64 += line
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(Marshalls.base64_to_raw(b64))
	ok(fp.replace("SHA-256 ", "").replace(":", "") == hc.finish().hex_encode().to_upper(), "I: fingerprint = SHA-256 of the DER")
	ok(WebDavProvider.cert_info("-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----").is_empty(), "I: a non-certificate gives no fingerprint")
	ok(_log_nul_lines() == 0, "I: this run's log has no 'Unexpected NUL character' line (%d)" % _log_nul_lines())
	# journal: cs crit words in the static log text
	var crit := {"ok": true, "notation": "1d20cs>=19+5", "total": 24, "crit": true, "crit_raw": 19, "crit_sides": 20}
	ok(SessionLog.dice_text(crit).contains(I18n.t("critical, natural %d##dicelog") % 19), "I: session log words a cs crit from the face (%s)" % SessionLog.dice_text(crit))
	var nat := {"ok": true, "notation": "1d20+5", "total": 25, "crit": true, "crit_raw": 20, "crit_sides": 20}
	ok(SessionLog.dice_text(nat).contains("(" + I18n.t("natural 20##dicelog") + ")"), "I: a natural 20 stays 'natural 20'")
	# map from a picture: estimate → hidden grid; known → visible, through the picture's crossing
	var est := Library.create_item("image", "Cave estimate", {"category": "map_image", "meta": {"w": 2000, "h": 1400, "grid_px": 83.0, "grid_source": "estimated", "grid_guess": true}})
	var m1 := CampaignOps.create_map_from_asset(est)
	var d1: Dictionary = Library.load_doc(str(m1.get("id", "")))
	ok(not d1.is_empty() and not bool(d1["grid"].get("visible", true)), "I: map from an estimated picture keeps the grid hidden")
	var known := Library.create_item("image", "Crypt 70px", {"category": "map_image", "meta": {"w": 1750, "h": 1190, "grid_px": 70.0, "grid_source": "detected", "grid_confidence": 0.95, "grid_origin": [23, 41]}})
	var m2 := CampaignOps.create_map_from_asset(known)
	var d2: Dictionary = Library.load_doc(str(m2.get("id", "")))
	ok(bool(d2["grid"].get("visible", false)) and is_equal_approx(Store.f(d2["grid"]["px"]), 70.0), "I: a detected picture gives a visible 70 px grid")
	var off := Store.v2(d2["grid"].get("offset", [0, 0]))
	ok(off.distance_to(Vector2(23, 41)) < 0.05, "I: …through the detected crossing (%s)" % str(off))
	# editor: a hex picture whose detection already finished gets NO square grid of the hex size (tour finding)
	var hexp := Library.create_item("image", "Overland hexes", {"category": "map_image", "meta": {"w": 1600, "h": 1100,
		"grid_px": 90.0, "grid_source": "detected", "grid_confidence": 0.3, "grid_note": "hex_h", "grid_origin": [20.5, 10.0],
		"grid_detect_v": LibGridDetect.VERSION}})
	ok(MapProps.item_hex_type(hexp) == "hex_h", "I: fixture is a recognised hex picture")
	var ed := MapEditorView.new()
	ed.size = Vector2(1400, 900)
	add_child(ed)
	await frames(2)
	ed.load_doc(Model.map("Hex test", 1000, 800))
	await frames(1)
	ed.map_panel.set_background(str(hexp["id"]))
	ok(is_equal_approx(Store.f(ed.doc["grid"]["px"]), 100.0) and str(ed.doc["grid"]["type"]) == "square", "I: hex picture as background leaves the square grid alone (%s px)" % str(ed.doc["grid"]["px"]))
	ok(ed.map_panel.use_hex_grid() and str(ed.doc["grid"]["type"]) == "hex_h" and is_equal_approx(Store.f(ed.doc["grid"]["px"]), 90.0), "I: …and 'Use hex grid' applies the hex lattice")
	ed.queue_free()
	await frames(1)
	# death saves on the character sheet (same key the phones write)
	var ch := Campaigns.get_character(fx["ch"])
	ch["hp"] = 0
	ch.erase("death_saves")
	Campaigns.save_character(ch)
	var sheet: ScrollContainer = (load("res://people/character_sheet.gd") as GDScript).new()
	sheet.size = Vector2(900, 680)
	add_child(sheet)
	await frames(1)
	sheet.call("edit", fx["ch"])
	await frames(2)
	var box: Collapsible = sheet.get("_death_box")
	ok(box != null and box.expanded, "I: the sheet shows death saves at 0 HP")
	sheet.call("_death_step", "success")
	sheet.call("_death_step", "fail")
	sheet.call("_hp_change", -3)       # a hit at 0 HP = one more failure
	sheet.call("flush")
	var saved := Campaigns.get_character(fx["ch"])
	var dv := RemoteApi.death_view(saved)
	ok(int(dv.get("success", -1)) == 1 and int(dv.get("fail", -1)) == 2 and str(dv.get("state", "")) == "dying", "I: sheet writes death_saves the phones read (%s)" % str(dv))
	sheet.call("_hp_change", 5)
	sheet.call("flush")
	box = sheet.get("_death_box")      # sheet v1: hidden tab pages refresh lazily – reading the hook refreshes its page
	ok(not Campaigns.get_character(fx["ch"]).has("death_saves") and not box.expanded, "I: healing ends the death saves")
	sheet.queue_free()
	# keychain store: neutral service name, legacy name kept for migration; tests use the settings backend
	ok(SyncSecrets.SERVICE == "Table Imp", "I: neutral keychain service name")
	ok(SyncSecrets.backend() == "settings", "I: isolated runs never touch the keychain")
	ok(SyncSecrets.put("w8t", "token", "abc") == "settings" and SyncSecrets.fetch("w8t", "token") == "abc", "I: secret round trip")
	SyncSecrets.remove("w8t", "token")
	ok(SyncSecrets.fetch("w8t", "token").is_empty(), "I: secret removed")
	# tools/shot.gd keeps drawing after a driver returns (idle views stayed undrawn)
	var shot := FileAccess.get_file_as_string("res://tools/shot.gd")
	var drv := shot.find("await drv.call(\"run\")")
	ok(drv > 0 and shot.find("OS.low_processor_usage_mode = false", drv) > drv, "I: shot.gd switches low-processor mode off after the driver")
	# map view: a freed player camera is checked untyped (no per-frame error)
	ok(not FileAccess.get_file_as_string("res://map/map_view.gd").contains("var cam: MapCamera = p[\"cam\"]"), "I: MapView reads player cameras untyped before the validity check")


## "Unexpected NUL character" lines in this process's log (only if the log really is this run's).
func _log_nul_lines() -> int:
	var path := "user://logs/godot.log"
	if not FileAccess.file_exists(path):
		return 0
	var text := FileAccess.get_file_as_string(path)
	if not text.contains("TEST RUN: res://tests/integrate_w8_test.gd"):
		return 0
	return text.count("Unexpected NUL character")
