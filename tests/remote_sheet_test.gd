extends Node
## Character sheets on the phones (design 6.2, Q2): character_view keeps every old key and adds sheet_rev / sheet_view;
## sheet.get for the own character, another player's refused, a party link may read party members, the GM reads any;
## ticks (slot / pact / resource / inspiration / hit die) refused unless the RUNNING campaign's table setting phone_sheet is on
## (default off), never for a character of another campaign; sheet.hit_die also needs allow.hp, rolls through the dice module
## (DiceHub) and heals; no rest command; snapshot rows carry no "cmd" while ticking is not allowed; every t() key of app.js is
## served by RemoteStrings; Remote.page() still builds.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/remote_sheet_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const OLD_VIEW_KEYS := ["id", "name", "line", "subclass", "background", "player", "hp", "hp_max", "hp_temp", "ac", "speed", "speed_text",
	"init_bonus", "passive_perception", "spell_save_dc", "abilities", "conditions", "portrait", "rev", "death"]

var failures := 0
var rs: RuleSet


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	rs = RuleSets.get_set("dnd5e-2024")
	if rs == null:
		failures += 1
		return
	var fx := await setup_fixture()
	test_character_view(fx)
	test_get(fx)
	test_ticks(fx)
	test_hit_die(fx)
	test_no_rest(fx)
	test_web()
	Play.stop()
	App.set_setting(RemoteApi.SET_SHEET_VIEW, "compact")
	await frames(2)
	print("remote_sheet_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- fixture

func make(name: String, cls: String, levels: int) -> Dictionary:
	var doc := CharBuild.new_doc(name, rs.id, rs.id, true)
	doc = CharBuild.set_abilities(doc, rs, {"method": "manual", "base": {"str": 10, "dex": 14, "con": 14, "int": 16, "wis": 12, "cha": 8}})["doc"]
	for i in levels:
		doc = CharBuild.add_level(doc, rs, {"class": cls, "hp_how": "avg"})["doc"]
	Campaigns.save_character(doc)
	return doc


func setup_fixture() -> Dictionary:
	var ada := make("Ada Sheet", "wizard", 3)
	var bo := make("Bo Sheet", "fighter", 3)
	var zed := make("Zed Elsewhere", "wizard", 3)
	var c := Campaigns.create_campaign("Phones run")
	PeopleUtil.set_membership(c, str(ada["id"]), true)
	PeopleUtil.set_membership(c, str(bo["id"]), true)
	Campaigns.save_campaign(c)
	var other := Campaigns.create_campaign("Phones other")
	PeopleUtil.set_membership(other, str(zed["id"]), true)
	Campaigns.save_campaign(other)
	var sess := Campaigns.create_session(str(c["id"]))
	var sc := Campaigns.create_scene(str(c["id"]), str(sess["id"]))
	Play.start_scene(sc)
	await frames(2)
	check(Play.is_running() and RemoteApi.running_campaign_id() == str(c["id"]), "the campaign runs")
	return {"cid": str(c["id"]), "other": str(other["id"]), "ada": str(ada["id"]), "bo": str(bo["id"]), "zed": str(zed["id"])}


func set_phone_sheet(cid: String, on: bool) -> void:
	var camp := Campaigns.get_campaign(cid)
	(CampaignRules.of(cid)["on"] as Dictionary)[RemoteApi.PHONE_SHEET] = on
	Campaigns.save_campaign(camp)


func sheet_of(id: String) -> Dictionary:
	var sh: Variant = Campaigns.get_character(id).get("sheet")
	return sh if sh is Dictionary else {}


func rows_with_cmd(snap: Dictionary) -> int:
	var n := 0
	for sec: Dictionary in snap.get("sections", []):
		for row: Variant in sec.get("rows", []):
			if row is Dictionary and (row as Dictionary).has("cmd"):
				n += 1
	return n

# ---------------------------------------------------------------- tests

func test_character_view(fx: Dictionary) -> void:
	var v := RemoteApi.character_view(Campaigns.get_character(fx["ada"]))
	for k: String in OLD_VIEW_KEYS:
		check(v.has(k), "character_view keeps %s" % k)
	check(v.has("sheet_rev"), "character_view has sheet_rev")
	eq(v.get("sheet_rev"), Store.i(sheet_of(fx["ada"]).get("rev", 0)), "sheet_rev = sheet.rev")
	eq(str(v.get("sheet_view", "")), "compact", "sheet_view default compact")
	eq(RemoteApi.character_view({"id": "x", "name": "No sheet"})["sheet_rev"], 0, "no sheet → sheet_rev 0")
	App.set_setting(RemoteApi.SET_SHEET_VIEW, "full")
	eq(str(RemoteApi.character_view(Campaigns.get_character(fx["ada"]))["sheet_view"]), "full", "sheet_view follows the setting")
	App.set_setting(RemoteApi.SET_SHEET_VIEW, "compact")
	var st := RemoteApi.player_state(fx["ada"], "player", {"hp": false, "dice": true})
	check((st["allow"] as Dictionary).has("sheet") and not bool(st["allow"]["sheet"]), "allow.sheet off by default (Q2)")


func test_get(fx: Dictionary) -> void:
	var allow := {"hp": false, "dice": true}
	var r := RemoteApi.player_command(fx["ada"], "sheet.get", {}, allow, "player")
	check(bool(r["ok"]) and str((r["sheet"] as Dictionary).get("name", "")) == "Ada Sheet", "sheet.get: own character")
	check(not bool(r["sheet"]["can_tick"]) and rows_with_cmd(r["sheet"]) == 0, "no cmd rows while ticking is not allowed")
	check(str(r.get("view", "")) in ["compact", "full"], "sheet.get tells the view")
	check(SheetSnapshot.size_of(r["sheet"]) <= SheetSnapshot.MAX_COMPACT, "the phone snapshot is the compact kind")
	r = RemoteApi.player_command(fx["ada"], "sheet.get", {"id": fx["bo"]}, allow, "player")
	check(not bool(r["ok"]) and str(r.get("error", "")) == "not allowed", "sheet.get: another player's character refused")
	r = RemoteApi.player_command(fx["ada"], "sheet.get", {"id": fx["ada"]}, allow, "player")
	check(bool(r["ok"]), "sheet.get with the own id")
	r = RemoteApi.player_command(fx["ada"], "sheet.get", {"id": fx["bo"]}, allow, "party")
	check(bool(r["ok"]) and str(r["sheet"]["name"]) == "Bo Sheet" and rows_with_cmd(r["sheet"]) == 0, "party link: a party member's sheet, read-only")
	r = RemoteApi.player_command(fx["ada"], "sheet.get", {"id": fx["zed"]}, allow, "party")
	check(not bool(r["ok"]), "party link: a character outside the party refused")
	r = RemoteApi.player_command("", "sheet.get", {}, allow, "party")
	check(not bool(r["ok"]), "party link without a pick: no sheet")
	r = RemoteApi.gm_command("sheet.get", {"id": fx["zed"]})
	check(bool(r["ok"]) and str(r["sheet"]["name"]) == "Zed Elsewhere" and rows_with_cmd(r["sheet"]) == 0, "GM reads any sheet (read-only)")
	check(not bool(RemoteApi.gm_command("sheet.get", {"id": "nope"})["ok"]), "GM: unknown character refused")
	check(not bool(RemoteApi.gm_command("sheet.slot", {"level": 1})["ok"]), "GM remote does not tick sheets")


func test_ticks(fx: Dictionary) -> void:
	var allow := {"hp": false, "dice": true}
	var r := RemoteApi.player_command(fx["ada"], "sheet.slot", {"level": 1, "delta": 1}, allow)
	check(not bool(r["ok"]) and str(r["error"]) == "not allowed", "sheet.slot refused by default")
	for cmd: String in ["sheet.pact", "sheet.resource", "sheet.inspiration", "sheet.hit_die"]:
		check(str(RemoteApi.player_command(fx["ada"], cmd, {"on": true, "id": "x", "die": "d6"}, {"hp": true, "dice": true})["error"]) == "not allowed", "%s refused by default" % cmd)
	set_phone_sheet(fx["other"], true)
	check(not RemoteApi.sheet_allowed(fx["zed"]), "phone_sheet of a campaign that does not run does not count")
	check(str(RemoteApi.player_command(fx["zed"], "sheet.slot", {"level": 1, "delta": 1}, allow)["error"]) == "not allowed", "character of a non-running campaign refused")
	set_phone_sheet(fx["cid"], true)
	check(RemoteApi.sheet_allowed(fx["ada"]), "phone_sheet on in the running campaign")
	check(bool(RemoteApi.player_state(fx["ada"], "player", allow)["allow"]["sheet"]), "allow.sheet on")
	check(str(RemoteApi.player_command(fx["zed"], "sheet.slot", {"level": 1, "delta": 1}, allow)["error"]) == "not allowed", "still refused for a character outside the running campaign")
	var rev0 := Store.i(sheet_of(fx["ada"]).get("rev", 0))
	r = RemoteApi.player_command(fx["ada"], "sheet.slot", {"level": 1, "delta": 1}, allow)
	check(bool(r["ok"]), "sheet.slot allowed with phone_sheet (%s)" % r.get("error", ""))
	eq(Store.i((sheet_of(fx["ada"]).get("slots_used", {}) as Dictionary).get("1", 0)), 1, "slot used and saved")
	check(Store.i(sheet_of(fx["ada"]).get("rev", 0)) > rev0, "sheet revision grows")
	check(int(RemoteApi.character_view(Campaigns.get_character(fx["ada"]))["sheet_rev"]) > rev0, "character_view shows the new revision")
	r = RemoteApi.player_command(fx["ada"], "sheet.slot", {"level": 1, "delta": -1}, allow)
	check(bool(r["ok"]) and Store.i((sheet_of(fx["ada"]).get("slots_used", {}) as Dictionary).get("1", 0)) == 0, "slot regained")
	check(not bool(RemoteApi.player_command(fx["ada"], "sheet.slot", {"level": 1, "delta": -1}, allow)["ok"]), "no slot above the maximum")
	check(not bool(RemoteApi.player_command(fx["ada"], "sheet.slot", {"level": 12, "delta": 1}, allow)["ok"]), "bad slot level refused")
	check(not bool(RemoteApi.player_command(fx["ada"], "sheet.slot", {"level": "1; rm", "delta": 1}, allow)["ok"]), "bad argument type refused")
	check(not bool(RemoteApi.player_command(fx["ada"], "sheet.pact", {"delta": 1}, allow)["ok"]), "a wizard has no pact slots")
	r = RemoteApi.player_command(fx["ada"], "sheet.inspiration", {"on": true}, allow)
	check(bool(r["ok"]) and bool(sheet_of(fx["ada"]).get("inspiration", false)), "inspiration on")
	check(not bool(RemoteApi.player_command(fx["ada"], "sheet.inspiration", {"on": "yes"}, allow)["ok"]), "inspiration needs a bool")
	r = RemoteApi.player_command(fx["bo"], "sheet.resource", {"id": "second-wind", "delta": 1}, allow)
	check(bool(r["ok"]), "fighter: Second Wind used (%s)" % r.get("error", ""))
	var res: Dictionary = sheet_of(fx["bo"]).get("resources", {})
	eq(Store.i((res.get("second-wind", {}) as Dictionary).get("used", 0)), 1, "resource use saved")
	check(not bool(RemoteApi.player_command(fx["bo"], "sheet.resource", {"id": "nope", "delta": 1}, allow)["ok"]), "unknown resource refused")
	var snap: Dictionary = RemoteApi.player_command(fx["ada"], "sheet.get", {}, allow)["sheet"]
	check(bool(snap["can_tick"]) and rows_with_cmd(snap) > 0, "with phone_sheet the own sheet has cmd rows")
	snap = RemoteApi.player_command(fx["ada"], "sheet.get", {"id": fx["bo"]}, allow, "party")["sheet"]
	eq(rows_with_cmd(snap), 0, "another party member's sheet stays read-only")
	set_phone_sheet(fx["cid"], false)
	snap = RemoteApi.player_command(fx["ada"], "sheet.get", {}, allow)["sheet"]
	eq(rows_with_cmd(snap), 0, "phone_sheet off again: no cmd rows")


func test_hit_die(fx: Dictionary) -> void:
	set_phone_sheet(fx["cid"], true)
	var r := RemoteApi.player_command(fx["ada"], "sheet.hit_die", {"die": "d6"}, {"hp": false, "dice": true})
	check(not bool(r["ok"]) and str(r["error"]) == "not allowed", "sheet.hit_die needs allow.hp even with phone_sheet on")
	set_phone_sheet(fx["cid"], false)
	r = RemoteApi.player_command(fx["ada"], "sheet.hit_die", {"die": "d6"}, {"hp": true, "dice": true})
	check(not bool(r["ok"]) and str(r["error"]) == "not allowed", "sheet.hit_die needs phone_sheet even with allow.hp")
	set_phone_sheet(fx["cid"], true)
	var ch := Campaigns.get_character(fx["ada"])
	ch["hp"] = 1
	Campaigns.save_character(ch)
	SheetService.forget(fx["ada"])
	var hub := DiceHub.get_hub()
	var n0 := hub.history.size()
	var con := SheetActions.ability_mod(SheetService.derived(fx["ada"]), "con")
	r = RemoteApi.player_command(fx["ada"], "sheet.hit_die", {"die": "d6"}, {"hp": true, "dice": true})
	check(bool(r["ok"]), "sheet.hit_die with both permissions (%s)" % r.get("error", ""))
	if bool(r["ok"]):
		var roll := Store.i(r["roll"]["total"])
		check(roll >= 1 and roll <= 6, "rolled 1d6 (%d)" % roll)
		eq(Store.i(r["healed"]), maxi(0, roll + con), "heals roll + CON")
		eq(Store.i(Campaigns.get_character(fx["ada"])["hp"]), mini(1 + maxi(0, roll + con), Store.i(Campaigns.get_character(fx["ada"])["hp_max"])), "HP raised")
		eq(Store.i((sheet_of(fx["ada"]).get("hit_dice_spent", {}) as Dictionary).get("d6", 0)), 1, "hit die spent and saved")
		check(hub.history.size() == n0 + 1, "the roll is recorded in the dice history")
		if hub.history.size() > n0:
			var last: Dictionary = hub.history[-1]
			check(str(last.get("who", "")) == "Ada Sheet" and str(last.get("kind", "")) == "hit_die" and str(last.get("visibility", "")) == "gm", "recorded as the character's hit die roll (%s)" % last)
	check(not bool(RemoteApi.player_command(fx["ada"], "sheet.hit_die", {"die": "d12"}, {"hp": true, "dice": true})["ok"]), "a die the character does not have is refused")
	check(not bool(RemoteApi.player_command(fx["ada"], "sheet.hit_die", {"die": "1d6+99"}, {"hp": true, "dice": true})["ok"]), "a formula instead of a die is refused")
	for i in 2:
		RemoteApi.player_command(fx["ada"], "sheet.hit_die", {"die": "d6"}, {"hp": true, "dice": true})
	var n1 := hub.history.size()
	r = RemoteApi.player_command(fx["ada"], "sheet.hit_die", {"die": "d6"}, {"hp": true, "dice": true})
	check(not bool(r["ok"]) and hub.history.size() == n1, "no hit die left → refused without a roll")
	check(str(RemoteApi.player_command(fx["ada"], "sheet.death_save", {"op": "roll"}, {"hp": false, "dice": true})["error"]) == "not allowed", "sheet.death_save stays on allow.hp")
	set_phone_sheet(fx["cid"], false)


func test_no_rest(fx: Dictionary) -> void:
	set_phone_sheet(fx["cid"], true)
	for cmd: String in ["sheet.short_rest", "sheet.long_rest", "sheet.rest", "rest", "short_rest", "long_rest"]:
		check(not bool(RemoteApi.player_command(fx["ada"], cmd, {}, {"hp": true, "dice": true})["ok"]), "no rest from the phone: " + cmd)
	set_phone_sheet(fx["cid"], false)


func test_web() -> void:
	var js := FileAccess.get_file_as_string("res://remote/web/app.js")
	var keys := RemoteStrings.keys()
	var re := RegEx.create_from_string("\\bt[f]?\\(\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
	var missing := PackedStringArray()
	for m in re.search_all(js):
		if not keys.has(m.get_string(1)):
			missing.append(m.get_string(1))
	check(missing.is_empty(), "every t() key of app.js is in RemoteStrings.table(): missing %s" % [missing])
	for k: String in ["Character sheet", "The GM has not allowed ticking off on the phones."]:
		check(keys.has(k), "new web key " + k)
	I18n.setup("de")
	eq(str(RemoteStrings.table()["The GM has not allowed ticking off on the phones."]), "Die Spielleitung hat das Abhaken nicht freigegeben.", "German hint")
	I18n.setup("en")
	check(js.contains("function sheetSection(") and js.contains("\"sheet.get\""), "the web app renders sheet sections")
	check(not js.contains("innerHTML = r.") and not js.contains("html: r."), "no HTML from sheet data")
	check(not js.to_lower().contains("</script"), "app.js can be inlined")
	var page := Remote.page()
	check(not page.is_empty() and (page["bytes"] as PackedByteArray).size() > 10000, "Remote.page() builds")
	check(str(page.get("script", "")).contains("playerSheet"), "the page carries the sheet code")
	var panel := RemotePanel.new()
	add_child(panel)
	check(panel.find_child("SheetPermissionHint", true, false) != null, "the remote panel points to the campaign permission")
	panel.queue_free()
