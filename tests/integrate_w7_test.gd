extends Node
## Wave-7 integration regressions (docs/reports/wave7-integrate.md): cross-module wiring of the new modules.
##  * map editor "Time of day follows the campaign calendar" (Map tab) → saved map → Play follows the calendar;
##    the calendar drives the light on outdoor levels only, levels switched from the tablet remote
##  * dice (tray, remote GM, player phone) → session log, GM-only rolls stay out of the player export
##  * calendar rests → session log; explicit session start takes the log; a duplicated session leaves the
##    summary note behind
##  * remote role separation smoke (hidden combatant / GM log never in a player snapshot, GM commands refused)
##  * static contracts: autoloads, view registry, export filter covers gen/data + remote/web, catalogs
##   tools/godot.sh -s res://tools/test.gd -- res://tests/integrate_w7_test.gd

var failures := 0
var checks := 0
var _n := 0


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
	App.set_setting(PlaySky.SET_WEATHER_TV, true)
	var follow_was := PlayLevels.follow()
	App.set_setting(PlayLevels.SETTING_FOLLOW, false)
	_test_static_contracts()
	var fx := await _test_editor_daylight_levels()
	await _test_dice_to_log(fx)
	_test_remote_roles(fx)
	await _test_rest_and_sessions(fx)
	Play.stop()
	await frames(2)
	RemoteApi.assume_tv_open_for_tests = false
	App.set_setting(PlayLevels.SETTING_FOLLOW, follow_was)
	I18n.setup("en")
	print("integrate_w7_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ---------------------------------------------------------------- fixtures

func _campaign(doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("W7 campaign %d" % _n)
	var ch := Model.character("Ada Quill")
	ch["hp"] = 12
	ch["hp_max"] = 12
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(str(c["id"]), "W7 S%d" % _n)
	s["status"] = "running"
	Campaigns.save_session(s)
	var item: Dictionary = Library.create_item("map", "W7 keep %d" % _n, {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Courtyard %d" % _n)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return {"cid": str(c["id"]), "sid": str(s["id"]), "session": s, "scene": sc, "ch": str(ch["id"]), "map_id": str(item["id"])}


func _entries(fx: Dictionary) -> Array:
	return SessionLog.entries(fx["cid"], fx["sid"])


func _find(fx: Dictionary, kind: String, contains: String = "") -> Dictionary:
	for e in _entries(fx):
		if str(e["kind"]) == kind and (contains.is_empty() or str(e["text"]).contains(contains)):
			return e
	return {}


func _count(fx: Dictionary, kind: String) -> int:
	var n := 0
	for e in _entries(fx):
		if str(e["kind"]) == kind:
			n += 1
	return n


func _find_check(root: Node, text: String) -> CheckBox:
	if root is CheckBox and (root as CheckBox).text == text:
		return root
	for c in root.get_children():
		var f := _find_check(c, text)
		if f != null:
			return f
	return null


func _at(cid: String, hour: int) -> void:
	var day := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
	CampaignCalendar.set_now(cid, day * CalendarDef.MIN_PER_DAY + hour * 60)

# ---------------------------------------------------------------- static contracts

func _test_static_contracts() -> void:
	for a: String in ["Remote", "SessionLog", "Play", "NotesSync"]:
		ok(get_node_or_null("/root/" + a) != null, "autoload %s registered" % a)
	var ids := []
	for v: Dictionary in Views.LIST:
		ids.append(str(v["id"]))
	ok("generators" in ids and ResourceLoader.exists("res://gen/gen_view.gd"), "Generators view registered")
	for m: String in ["dice", "gen", "calendar", "journal", "remote"]:
		ok(m in I18n.MODULES and ResourceLoader.exists("res://%s/i18n_de.gd" % m), "i18n module %s registered" % m)
	ok(not Remote.is_running(), "remote server off by default (no socket open)")
	# export filter: gen/data/*.json and the remote web app must ship in the Mac app
	var cfg := ConfigFile.new()
	ok(cfg.load("res://export_presets.cfg") == OK, "export_presets.cfg readable")
	var inc := str(cfg.get_value("preset.0", "include_filter", ""))
	var exc := str(cfg.get_value("preset.0", "exclude_filter", ""))
	var pats := []
	for p in inc.split(","):
		pats.append(p.strip_edges())
	for f: String in ["gen/data/names.json", "gen/data/srd_magic_items.json", "remote/web/index.html", "remote/web/app.js", "remote/web/app.css", "remote/web/icon.svg"]:
		var hit := false
		for p: String in pats:
			if not p.is_empty() and (f.matchn(p) or f.get_file().matchn(p)):
				hit = true
		var excluded := false
		for p in exc.split(","):
			var q := p.strip_edges()
			if not q.is_empty() and (f.matchn(q) or f.get_file().matchn(q)):
				excluded = true
		ok(hit and not excluded, "export include_filter ships %s" % f)
		ok(FileAccess.file_exists("res://" + f), "file exists: %s" % f)
	ok(Remote.web_files_ok(), "remote web files readable")
	# German catalogs: no German value is itself a DIFFERENT English key (Godot would translate twice),
	# and a key has the same German text in every catalog
	var all := {}
	var clash := []
	for m: String in I18n.MODULES:
		var path := "res://%s/i18n_de.gd" % m
		if not ResourceLoader.exists(path):
			continue
		var data: Variant = (load(path) as GDScript).get_script_constant_map().get("DATA")
		if not (data is Dictionary):
			continue
		for k: Variant in data:
			var key := str(k)
			if all.has(key) and str(all[key]) != str(data[k]):
				clash.append("%s: %s" % [m, key.left(40)])
			all[key] = str(data[k])
	var doubled := []
	for k: String in all:
		var v := str(all[k])
		if v != k and all.has(v) and str(all[v]) != v:
			doubled.append(k.left(40))
	ok(doubled.is_empty(), "no German value is itself an English key: %s" % str(doubled.slice(0, 5)))
	if not clash.is_empty():
		print("integrate_w7_test: note — keys with different German text in two catalogs (last one wins): %s" % str(clash.slice(0, 8)))

# ---------------------------------------------------------------- editor → play: daylight + levels

func _keep_doc() -> Dictionary:
	var doc := Model.map("W7 keep", 1600, 1000)
	doc["environment"]["darkness"] = 0.1
	var pc := Model.token("Party")
	pc["kind"] = "marker"
	pc["pos"] = [300, 300]
	doc["tokens"].append(pc)
	var hidden := Model.token("Lurking Wraith")
	hidden["kind"] = "monster"
	hidden["hidden"] = true
	hidden["pos"] = [1300, 700]
	doc["tokens"].append(hidden)
	MapLevels.migrate(doc)
	var cel := MapLevels.add(doc, "Cellar", {"index": 0, "elevation": -10.0, "outdoor": false})
	MapLevels.data_of(doc, str(cel["id"]))["environment"]["darkness"] = 0.0
	return doc


func _test_editor_daylight_levels() -> Dictionary:
	# the Map tab's checkbox writes environment.daylight (one undo step)
	var ed := MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1600, 1000)
	await frames(1)
	ed.load_doc(_keep_doc())
	await frames(1)
	ed.map_panel.rebuild()
	var box := _find_check(ed.map_panel, tr("Follows the campaign calendar"))
	ok(box != null, "Map tab has the time-of-day checkbox")
	var v0 := ed.hist.ur.get_version()
	if box != null:
		box.button_pressed = true
	ok(bool(ed.doc["environment"].get("daylight", false)), "checkbox sets environment.daylight")
	ok(ed.hist.ur.get_version() == v0 + 1, "one undo step")
	ed.hist.ur.undo()
	ok(not bool(ed.doc["environment"].get("daylight", false)), "undo clears it")
	ed.hist.ur.redo()
	var doc: Dictionary = ed.doc.duplicate(true)
	ed.queue_free()
	await frames(1)
	ok(MapLevels.count(doc) == 2 and MapLevels.active_id(doc) == MapLevels.FIRST_ID, "two levels, ground active")
	var fx := _campaign(doc)
	var cid: String = fx["cid"]
	CampaignCalendar.set_weather(cid, "clear", 0.0)
	_at(cid, 0)
	Play.start_scene(fx["scene"])
	await frames(2)
	var sky: PlaySky = Play.sky
	ok(sky.campaign_id == cid and sky.follows_daylight(), "flag from the editor → Play follows the calendar")
	var night := Play.darkness()
	ok(night > 0.4, "midnight is dark (%.2f)" % night)
	# the calendar changes → the light changes (event driven, no polling)
	CampaignCalendar.advance(cid, 12 * 60)
	await frames(1)
	var noon := Play.darkness()
	ok(noon < night - 0.3 and noon >= 0.1 - 0.001, "noon after advancing: bright, GM minimum kept (%.2f → %.2f)" % [night, noon])
	ok(not _find(fx, "time").is_empty() or not _find(fx, "rest").is_empty(), "calendar advance logged by the journal")
	# the GM's tablet switches the level: the cellar is indoors → its own light, no TV weather
	var cel_id := str(MapLevels.ids(Play.active_map())[0])
	ok(RemoteApi.gm_command("level.show", {"id": cel_id})["ok"], "remote: level.show")
	await frames(1)
	ok(Play.get_view().get_level() == cel_id and PlayLevels.active() == cel_id, "cellar shown")
	ok(not sky.level_outdoor() and not sky.follows_daylight() and is_equal_approx(Play.darkness(), 0.0), "indoor level ignores the time of day (%.2f)" % Play.darkness())
	ok(not sky.weather_on_tv(), "no TV weather indoors")
	ok(not _find(fx, "level", "Cellar").is_empty(), "level switch logged")
	ok(not RemoteApi.gm_command("level.show", {"id": "nope"})["ok"], "remote: unknown level refused")
	_at(cid, 0)
	await frames(1)
	ok(is_equal_approx(Play.darkness(), 0.0), "night on an indoor level does not darken it")
	RemoteApi.gm_command("level.show", {"id": MapLevels.FIRST_ID})
	await frames(1)
	ok(sky.follows_daylight() and Play.darkness() > 0.4, "back outdoors at night → dark again (%.2f)" % Play.darkness())
	return fx

# ---------------------------------------------------------------- dice → session log

func _dice_entry(fx: Dictionary, roll_id: String) -> Dictionary:
	for e in _entries(fx):
		if str(e["kind"]) == "dice" and str((e["refs"] as Dictionary).get("roll", "")) == roll_id:
			return e
	return {}


func _test_dice_to_log(fx: Dictionary) -> void:
	ok(SessionLog.is_live() and str(SessionLog.live().get("session_id", "")) == fx["sid"], "session log live for the running scene")
	var n0 := _count(fx, "dice")
	var pub := DiceTray.roll("1d20+4", {"visibility": "public", "open": false, "label": "Perception W7"})
	var hid := DiceTray.roll("1d20", {"visibility": "gm", "open": false, "label": "Secret check W7"})
	var ep := _dice_entry(fx, str(pub.get("id", "")))
	var eh := _dice_entry(fx, str(hid.get("id", "")))
	ok(not ep.is_empty() and not bool(ep["gm_only"]) and str(ep["text"]).contains("Perception W7"), "public tray roll → log")
	ok(not eh.is_empty() and bool(eh["gm_only"]), "hidden tray roll → GM-only log entry")
	# remote GM tablet: hidden roll; player phone: public roll with the character's name
	var hub := DiceHub.get_hub()
	var r := RemoteApi.gm_command("dice.roll", {"formula": "2d6+3", "hidden": true})
	ok(r["ok"] and str(r["roll"]["visibility"]) == "gm", "remote GM hidden roll")
	var er := _dice_entry(fx, str(hub.history[-1].get("id", "")))
	ok(not er.is_empty() and bool(er["gm_only"]), "remote hidden roll → GM-only log entry")
	var pr := RemoteApi.player_command(fx["ch"], "roll", {"formula": "1d20+1", "public": true}, {"hp": false, "dice": true})
	ok(pr["ok"] and str(hub.history[-1].get("who", "")) == "Ada Quill", "player phone public roll recorded with the character")
	var eph := _dice_entry(fx, str(hub.history[-1].get("id", "")))
	ok(not eph.is_empty() and not bool(eph["gm_only"]) and str(eph["text"]).contains("Ada Quill"), "phone roll → public log entry with the name")
	ok(_count(fx, "dice") == n0 + 4, "each roll logged once (%d)" % (_count(fx, "dice") - n0))
	var md_players := SessionLog.export_markdown(fx["cid"], fx["sid"], false)
	var md_gm := SessionLog.export_markdown(fx["cid"], fx["sid"], true)
	ok(md_gm.contains("Secret check W7") and not md_players.contains("Secret check W7"), "GM-only roll left out of the player export")
	ok(md_players.contains("Perception W7"), "public roll in the player export")

# ---------------------------------------------------------------- remote role separation smoke

func _test_remote_roles(fx: Dictionary) -> void:
	RemoteApi.assume_tv_open_for_tests = true   # headless: no player window
	var allow := {"hp": false, "dice": true}
	var ini: PlayInitiative = Play.initiative
	var boss := PlayInitiative.combatant("Hidden Lich W7", "monster")
	boss["hidden"] = true
	boss["hp"] = 77
	boss["hp_max"] = 77
	boss["init"] = 19.0
	ini.add(boss)
	ini.add_character(Campaigns.get_character(fx["ch"]), 11.0)
	Play.set_tv_option("show_initiative", true)
	SessionLog.add("note", "GM secret W7: the cook is the cultist", {"gm_only": true, "auto": false})
	var ps := JSON.stringify(RemoteApi.player_state(fx["ch"], "player", allow))
	ok(ps.contains("Ada Quill"), "player snapshot has the own character")
	for secret: String in ["Hidden Lich W7", "\"hp\":77", "Lurking Wraith", "GM secret W7", "Secret check W7", Remote.auth.gm]:
		ok(not ps.contains(secret), "player snapshot hides GM-only data: %s" % secret.left(16))
	var gs := JSON.stringify(RemoteApi.gm_state(allow, 1, 1))
	ok(gs.contains("Hidden Lich W7"), "GM snapshot has the hidden combatant")
	ok(not RemoteApi.player_command(fx["ch"], "init.next", {}, allow)["ok"], "player cannot run GM commands")
	ok(not RemoteApi.player_command(fx["ch"], "level.show", {"id": MapLevels.FIRST_ID}, allow)["ok"], "player cannot switch levels")
	ok(not RemoteApi.player_command(fx["ch"], "hp", {"delta": -3}, allow)["ok"], "player HP needs the GM's permission")
	ini.remove(str(boss["id"]))

# ---------------------------------------------------------------- calendar rests, session start, duplicate

func _test_rest_and_sessions(fx: Dictionary) -> void:
	var cid: String = fx["cid"]
	var n0 := _count(fx, "rest")
	CampaignCalendar.long_rest(cid)
	ok(_count(fx, "rest") == n0 + 1, "long rest → session log entry")
	# summary note: saved for this session, not copied by "Duplicate session"
	var note := SessionLog.save_summary_note(cid, fx["sid"])
	ok(not note.is_empty(), "summary note saved")
	Play.stop()
	await frames(2)
	var s := Campaigns.get_session(cid, fx["sid"])
	var copy := CampaignOps.duplicate_session(s)
	ok(not copy.is_empty(), "session duplicated")
	var copied_summary := false
	for e in Notes.notes_for_session(str(copy.get("id", ""))):
		var tags: Variant = Notes.get_note(str(e["id"])).get("tags", [])
		if tags is Array and JournalSummary.NOTE_TAG in tags:
			copied_summary = true
	ok(not copied_summary, "the copy has no session-log summary note")
	# an explicit start ("Resume") takes the log even when another session is live
	ok(SessionLog.start(cid, fx["sid"]) and str(SessionLog.live().get("session_id", "")) == fx["sid"], "first session live")
	var other := Campaigns.create_session(cid, "W7 other")
	CampaignOps.start_session(other)
	ok(str(SessionLog.live().get("session_id", "")) == str(other["id"]), "start_session takes the session log")
	SessionLog.stop()
