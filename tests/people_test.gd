extends Node
## Tests for people/: 5e maths, unit conversion, HP handling, campaign membership, filter/sort,
## carried light, the old people links (Views.resolve), the player window and the character sheet (wiki merge: the
## people view is gone).

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	test_modifiers()
	test_units()
	test_hp()
	test_light()
	test_i18n()
	await test_old_links_empty()
	test_membership()
	test_filter_sort()
	await test_player_window()
	await test_sheet()
	test_delete_player()
	print("people_test: %d failure(s)" % failures)


func test_modifiers() -> void:
	var expected := {1: -5, 3: -4, 8: -1, 9: -1, 10: 0, 11: 0, 12: 1, 15: 2, 18: 4, 20: 5, 30: 10}
	for score: int in expected:
		eq(PeopleUtil.ability_mod(score), expected[score], "ability_mod(%d)" % score)
	eq(PeopleUtil.ability_mod(14.0), 2, "ability_mod accepts JSON floats")
	eq(PeopleUtil.ability_mod(null), 0, "ability_mod(null) falls back to 10")
	eq(PeopleUtil.mod_text(3), "+3", "mod_text positive")
	eq(PeopleUtil.mod_text(0), "+0", "mod_text zero")
	eq(PeopleUtil.mod_text(-2), "−2", "mod_text negative")
	eq(PeopleUtil.proficiency_bonus(1), 2, "PB level 1")
	eq(PeopleUtil.proficiency_bonus(4), 2, "PB level 4")
	eq(PeopleUtil.proficiency_bonus(5), 3, "PB level 5")
	eq(PeopleUtil.proficiency_bonus(17), 6, "PB level 17")
	eq(PeopleUtil.proficiency_bonus(20), 6, "PB level 20")


func test_units() -> void:
	eq(PeopleUtil.ft_to_cells(60), 12.0, "60 ft -> 12 cells")
	eq(PeopleUtil.ft_to_cells(5), 1.0, "5 ft -> 1 cell")
	eq(PeopleUtil.ft_to_cells(0), 0.0, "0 ft")
	eq(PeopleUtil.ft_to_cells(-30), 0.0, "negative ft clamps to 0")
	eq(PeopleUtil.ft_to_cells(30, 10.0), 3.0, "custom ft per cell")
	eq(PeopleUtil.ft_to_cells(30, 0.0), 0.0, "zero ft per cell is safe")
	eq(PeopleUtil.cells_to_ft(12.0), 60, "12 cells -> 60 ft")
	eq(PeopleUtil.cells_to_ft(2.5), 13, "2.5 cells -> 13 ft (rounded)")
	eq(PeopleUtil.cells_to_ft(null), 0, "null cells")
	for ft in [0, 5, 10, 30, 60, 120, 300]:
		eq(PeopleUtil.cells_to_ft(PeopleUtil.ft_to_cells(ft)), ft, "round trip %d ft" % ft)
	eq(PeopleUtil.cells_text(12.0), "12 cells", "cells_text plural")
	eq(PeopleUtil.cells_text(1.0), "1 cell", "cells_text singular")
	eq(PeopleUtil.cells_text(2.5), "2.5 cells", "cells_text fraction")


func test_hp() -> void:
	var ch := Model.character("HP")
	ch["hp_max"] = 30; ch["hp"] = 30; ch["hp_temp"] = 5
	PeopleUtil.apply_damage(ch, 3)
	eq([ch["hp"], ch["hp_temp"]], [30, 2], "damage hits temp HP first")
	PeopleUtil.apply_damage(ch, 10)
	eq([ch["hp"], ch["hp_temp"]], [22, 0], "damage overflows from temp to HP")
	PeopleUtil.apply_damage(ch, 100)
	eq(ch["hp"], 0, "HP never below 0")
	PeopleUtil.apply_heal(ch, 12)
	eq(ch["hp"], 12, "heal")
	PeopleUtil.apply_heal(ch, 500)
	eq(ch["hp"], 30, "heal capped at max")
	PeopleUtil.apply_damage(ch, -4)
	eq(ch["hp"], 30, "negative damage ignored")
	ch["hp"] = 15
	eq(PeopleUtil.hp_fraction(ch), 0.5, "hp_fraction")
	ch["hp_max"] = 0
	eq(PeopleUtil.hp_fraction(ch), 0.0, "hp_fraction with max 0")
	ch["hp_max"] = 30; ch["hp_temp"] = 4
	eq(PeopleUtil.hp_text(ch), "15 / 30  (+4)", "hp_text")
	eq(PeopleUtil.class_line({"class_name": "Kämpfer", "subclass": "Champion", "level": 5.0}), "Kämpfer (Champion) 5", "class_line")
	eq(PeopleUtil.class_line({"level": 3}), "Level 3", "class_line without class")


## German catalog of people/: representative keys, const tables translated at display.
## Tests otherwise run in English (the default).
func test_i18n() -> void:
	eq(PeopleUtil.status_label("retired"), "Retired", "en: status label")
	eq(PeopleUtil.condition_label("Prone"), "Prone", "en: condition label = stored key")
	eq(PeopleUtil.date_text("2026-12-07T21:15:00"), "2026-12-07", "en: date")
	eq(PeopleUtil.light_summary({}), "No light", "en: no light")
	I18n.setup("de")
	eq(I18n.t("New character"), "Neuer Charakter", "de: button")
	eq(I18n.t("Characters (%d)") % 5, "Charaktere (5)", "de: format after translating")
	eq(PeopleUtil.status_label("retired"), "Im Ruhestand", "de: status label (const table)")
	eq(PeopleUtil.ability_label("str"), "STÄ", "de: ability short label")
	eq(PeopleUtil.ability_name("wis"), "Weisheit", "de: ability name")
	eq(PeopleUtil.condition_label("Prone"), "Liegend", "de: condition from Model.CONDITIONS")
	eq(str(PeopleUtil.token_sizes()[2][0]), "Groß (2 × 2)", "de: token size (const table)")
	eq(PeopleUtil.token_sizes()[2][1], 2.0, "token size value untouched")
	eq(PeopleUtil.cells_text(2.5), "2,5 Felder", "de: cells with decimal comma")
	eq(PeopleUtil.cells_text(1.0), "1 Feld", "de: singular")
	eq(PeopleUtil.class_line({"level": 3}), "Stufe 3", "de: class_line without class")
	eq(PeopleUtil.date_text("2026-12-07T21:15:00"), "07.12.2026", "de: date")
	var torch := PeopleUtil.light_from_preset("builtin:torch")
	eq(str(torch.get("name")), "Fackel", "de: carried light is created in the active language")
	eq(str(torch.get("preset")), "torch", "preset key stays stable")
	eq(PeopleUtil.light_value(torch), "builtin:torch", "preset found by key, not by name")
	check(PeopleUtil.light_summary(torch).begins_with("Fackel · hell 20 ft"), "de: light summary")
	var keys := PackedStringArray(Model.CONDITIONS)
	for table: Array in [PeopleUtil.ABILITY_LABELS.values(), PeopleUtil.ABILITY_NAMES.values(), PeopleUtil.STATUS_LABELS.values()]:
		for v: Variant in table:
			keys.append(str(v))
	for size: Array in PeopleUtil.TOKEN_SIZES:
		keys.append(str(size[0]))
	for b: Dictionary in PeopleUtil.BUILTIN_LIGHTS:
		keys.append(str(b["name"]))
	eq(Array(I18n.missing("de", keys)), [], "every const-table label has a German translation")
	I18n.setup("en")
	eq(PeopleUtil.status_label("retired"), "Retired", "back to English")
	check(PeopleUtil.light_summary(torch).begins_with("Torch · bright 20 ft"), "built-in light shown in the active language")


func test_light() -> void:
	eq(PeopleUtil.light_value({}), "none", "empty light = none")
	var presets := PeopleUtil.light_presets()
	check(presets.size() >= PeopleUtil.BUILTIN_LIGHTS.size(), "built-in light presets listed")
	var torch := PeopleUtil.light_from_preset("builtin:torch")
	eq([torch.get("bright"), torch.get("dim")], [4.0, 8.0], "torch = 20/40 ft = 4/8 cells")
	eq(PeopleUtil.light_value(torch), "builtin:torch", "torch recognised as preset")
	var custom := PeopleUtil.normalize_light({"bright": 6, "dim": 2, "color": "#ff0000"})
	eq([custom["bright"], custom["dim"], custom["color"]], [6.0, 6.0, "#ff0000"], "normalize_light keeps dim >= bright")
	eq(PeopleUtil.light_value(custom), "custom", "custom light")
	check(PeopleUtil.light_from_preset("lib:does-not-exist").is_empty(), "unknown library preset -> {}")
	check(PeopleUtil.light_summary(torch).contains("20 ft"), "light_summary in feet")


## The people view is gone (wiki merge): its old links resolve to the new places, never to "people".
func test_old_links_empty() -> void:
	eq(Campaigns.list_players().size(), 0, "workspace starts without players")
	eq(Campaigns.list_characters().size(), 0, "workspace starts without characters")
	check(not ResourceLoader.exists("res://people/people_view.gd") and not ResourceLoader.exists("res://people/party_panel.gd"), "people view and party panel removed")
	for args: Dictionary in [{}, {"tab": "characters"}, {"tab": "party"}, {"tab": "players"}, {"tab": "npcs"}, {"character_id": "nope"},
			{"player_id": "nope"}, {"npc_id": "nope"}, {"campaign_id": "nope"}, {"tab": "party", "campaign_id": "nope"}]:
		var r := Views.resolve("people", args)
		check(str(r["view"]) in ["wiki", "dashboard"], "people %s -> %s" % [args, r])
	check(PlayerWindow.open(self, "nope") == null, "no window for an unknown player")
	await frames(2)


func test_membership() -> void:
	var camp := Campaigns.create_campaign("Testkampagne")
	var p := Model.player("Anna")
	Campaigns.save_player(p)
	var a := Model.character("Thorin")
	a["player_id"] = p["id"]
	Campaigns.save_character(a)
	var b := Model.character("Lia")
	b["player_id"] = p["id"]
	Campaigns.save_character(b)
	var cid := str(camp["id"])

	check(not PeopleUtil.is_member(camp, a["id"]), "not a member initially")
	eq(PeopleUtil.toggle_membership(cid, a["id"]), true, "toggle on returns true")
	check((Campaigns.get_campaign(cid)["character_ids"] as Array).has(a["id"]), "character id added")
	check((Campaigns.get_campaign(cid)["player_ids"] as Array).has(p["id"]), "player id added with character")
	var disk: Variant = Store.read_json(App.ws("campaigns", cid, "campaign.json"))
	check(disk is Dictionary and (disk["character_ids"] as Array).has(a["id"]), "membership persisted to campaign.json")
	eq(PeopleUtil.set_membership(camp, a["id"], true), false, "adding twice changes nothing")
	eq((camp["character_ids"] as Array).count(a["id"]), 1, "no duplicate ids")
	eq(Campaigns.characters_of_campaign(cid).size(), 1, "characters_of_campaign sees it")
	eq(PeopleUtil.campaigns_of_character(a["id"]).size(), 1, "campaigns_of_character")

	PeopleUtil.toggle_membership(cid, b["id"])
	eq(PeopleUtil.toggle_membership(cid, a["id"]), false, "toggle off returns false")
	check(not (camp["character_ids"] as Array).has(a["id"]), "character id removed")
	check((camp["player_ids"] as Array).has(p["id"]), "player stays while another of their characters is in")
	PeopleUtil.toggle_membership(cid, b["id"])
	check(not (camp["player_ids"] as Array).has(p["id"]), "player removed with their last character")
	eq((camp["character_ids"] as Array).size(), 0, "campaign empty again")
	eq(PeopleUtil.toggle_membership("unknown", a["id"]), false, "unknown campaign is safe")
	eq(PeopleUtil.set_membership({}, a["id"], true), false, "empty campaign doc is safe")
	PeopleUtil.toggle_membership(cid, a["id"])


func test_filter_sort() -> void:
	var all := Campaigns.list_characters()
	var thorin: Dictionary = PeopleUtil.filter_characters(all, {"text": "thor"})[0]
	thorin["class_name"] = "Kämpfer"; thorin["level"] = 5
	var lia: Dictionary = PeopleUtil.filter_characters(all, {"text": "lia"})[0]
	lia["class_name"] = "Barde"; lia["level"] = 2; lia["status"] = "retired"
	var solo := Model.character("Zed")
	Campaigns.save_character(solo)
	all = Campaigns.list_characters()
	var cid := str(Campaigns.list_campaigns()[0]["id"])
	var pid := str(Campaigns.list_players()[0]["id"])

	eq(PeopleUtil.filter_characters(all, {}).size(), 3, "no filter = all")
	eq(PeopleUtil.filter_characters(all, {"text": "KÄMPF"}).size(), 1, "text matches class, case-insensitive")
	eq(PeopleUtil.filter_characters(all, {"text": "anna"}).size(), 2, "text matches player name")
	eq(PeopleUtil.filter_characters(all, {"text": "anna barde"}).size(), 1, "all words must match")
	eq(PeopleUtil.filter_characters(all, {"campaign_id": cid}).size(), 1, "campaign filter")
	eq(PeopleUtil.filter_characters(all, {"campaign_id": "-"}).size(), 2, "without campaign")
	eq(PeopleUtil.filter_characters(all, {"player_id": pid}).size(), 2, "player filter")
	eq(PeopleUtil.filter_characters(all, {"player_id": "-"}).size(), 1, "without player")
	eq(PeopleUtil.filter_characters(all, {"status": "retired"}).size(), 1, "status filter")
	eq(PeopleUtil.filter_characters(all, {"status": "active", "player_id": pid, "campaign_id": cid}).size(), 1, "combined filters")

	var names := func(rows: Array[Dictionary]) -> Array:
		return rows.map(func(r: Dictionary) -> String: return str(r["name"]))
	eq(names.call(PeopleUtil.sort_characters(all, "name")), ["Lia", "Thorin", "Zed"], "sort by name")
	eq(names.call(PeopleUtil.sort_characters(all, "name", false)), ["Zed", "Thorin", "Lia"], "sort by name desc")
	eq(names.call(PeopleUtil.sort_characters(all, "level", false)), ["Thorin", "Lia", "Zed"], "sort by level desc")
	eq(names.call(PeopleUtil.sort_characters(all, "player")), ["Lia", "Thorin", "Zed"], "sort by player, unassigned last")
	eq(names.call(PeopleUtil.sort_characters(all, "status")), ["Thorin", "Zed", "Lia"], "sort by status, ties by name")
	eq(all.size(), 3, "sort does not mutate the input size")


## The player form lives in the player window now (start screen → Players, party tab): autosave and character cards.
func test_player_window() -> void:
	get_tree().root.theme = AppTheme.build()
	var pid := str(Campaigns.list_players()[0]["id"])
	var win := PlayerWindow.open(self, pid)
	check(win != null, "player window opens")
	if win == null:
		return
	await frames(3)
	var content: PlayerWindow = null
	for c: Node in win.find_children("*", "", true, false):
		if c is PlayerWindow:
			content = c
	check(content != null and content.player_id() == pid, "the window shows the player")
	if content == null:
		win.queue_free()
		return
	var panel: Object = content.panel()
	eq(panel.call("current_id"), pid, "player panel shows the player")
	(panel.get("_doc") as Dictionary)["contact"] = "anna@example.org"
	panel.call("_touch")
	panel.call("flush")
	var pdisk: Variant = Store.read_json(App.ws("people", "players.json"))
	check(pdisk is Array and str((pdisk as Array)[0].get("contact", "")) == "anna@example.org", "player autosave persisted to players.json")
	eq((panel.get("_cards") as Control).get_child_count(), Campaigns.characters_of_player(pid).size(), "one card per character of the player")
	content.close()
	await frames(3)
	# old links of the people view land on the start screen's Players tab / the campaign's party page
	var r := Views.resolve("people", {"player_id": pid})
	check(str(r["view"]) == "dashboard" and r["args"] == {"tab": "players", "player_id": pid}, "people {player_id} -> start screen players: %s" % [r])
	var cid := str(Campaigns.list_campaigns()[0]["id"])
	r = Views.resolve("people", {"tab": "party", "campaign_id": cid})
	var party := WikiMerge.party_page(cid)
	check(str(r["view"]) == "wiki" and not party.is_empty() and str((r["args"] as Dictionary).get("page_id", "")) == str(party["id"]), "people party tab -> the party page: %s" % [r])


## The character sheet (hosted by the pc page of the wiki): autosave, campaign membership, external changes, delete.
func test_sheet() -> void:
	get_tree().root.theme = AppTheme.build()
	var thorin: Dictionary = PeopleUtil.filter_characters(Campaigns.list_characters(), {"text": "thorin"})[0]
	var tid := str(thorin["id"])
	# an old character link opens the character's wiki page (made when missing)
	var r := Views.resolve("people", {"character_id": tid})
	check(str(r["view"]) == "wiki" and str((r["args"] as Dictionary).get("page_id", "")) == TypeLinks.page_of_character(tid) and not TypeLinks.page_of_character(tid).is_empty(),
		"people {character_id} -> its wiki page: %s" % [r])
	var host := Control.new()
	host.size = Vector2(1100, 760)
	get_tree().root.add_child(host)
	var sheet: Control = (load("res://people/character_sheet.gd") as GDScript).new()
	host.add_child(sheet)
	sheet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheet.call("edit", tid)
	await frames(3)
	eq(sheet.call("current_id"), tid, "sheet shows the character")

	# autosave: edit through the sheet, flush, read back from disk
	sheet.call("_put", "darkvision", PeopleUtil.ft_to_cells(60))
	sheet.call("_set_ability", "str", 18)
	sheet.call("_hp_change", -4)
	sheet.call("_on_light_selected", "builtin:torch")
	check(bool(sheet.get("_dirty")), "sheet is dirty after edits")
	sheet.call("flush")
	var disk: Variant = Store.read_json(App.ws("people", "characters", tid + ".json"))
	check(disk is Dictionary, "character file exists")
	if disk is Dictionary:
		eq(disk["darkvision"], 12.0, "darkvision stored in cells")
		eq(int(disk["abilities"]["str"]), 18, "ability saved")
		eq(int(disk["hp"]), 6, "hp saved after damage")
		eq(float(disk["light"]["bright"]), 4.0, "carried light stored in cells")

	# debounced autosave fires on its own
	sheet.call("_put", "languages", "Zwergisch")
	await get_tree().create_timer(1.0).timeout
	disk = Store.read_json(App.ws("people", "characters", tid + ".json"))
	eq(str((disk as Dictionary).get("languages", "")), "Zwergisch", "debounced autosave wrote the change")

	# membership through the sheet
	var camp: Dictionary = Campaigns.list_campaigns()[0]
	sheet.call("_set_campaign", str(camp["id"]), false)
	check(not PeopleUtil.is_member(camp, tid), "sheet removes campaign membership")
	sheet.call("_set_campaign", str(camp["id"]), true)
	check(PeopleUtil.is_member(camp, tid), "sheet adds campaign membership")

	# external change (e.g. from Play) is picked up
	thorin = Campaigns.get_character(tid)
	thorin["hp"] = 1
	Campaigns.save_character(thorin)
	await frames(3)
	eq(int((sheet.get("_hp_spins")["hp"] as SpinBox).value), 1, "sheet follows external changes")

	# external change while typing must not rebuild the form
	var body: Node = sheet.get("_body")
	var name_edit: LineEdit = body.find_children("*", "LineEdit", true, false)[0]
	name_edit.grab_focus()
	thorin["hp"] = 2
	Campaigns.save_character(thorin)
	await frames(3)
	check(is_instance_valid(name_edit) and name_edit.is_inside_tree(), "form is not rebuilt while a field has focus")
	name_edit.release_focus()

	# deleting the open character clears the sheet
	Campaigns.delete_character(tid)
	await frames(3)
	eq(sheet.call("current_id"), "", "sheet cleared after delete")
	check(not FileAccess.file_exists(App.ws("people", "characters", tid + ".json")), "deleted character is not re-saved")
	host.queue_free()
	await frames(2)


func test_delete_player() -> void:
	var pid := str(Campaigns.list_players()[0]["id"])
	var before := Campaigns.characters_of_player(pid).size()
	check(before > 0, "player has characters before delete")
	var total := Campaigns.list_characters().size()
	Campaigns.delete_player(pid)
	eq(Campaigns.list_characters().size(), total, "characters survive deleting their player")
	eq(PeopleUtil.filter_characters(Campaigns.list_characters(), {"player_id": "-"}).size(), total, "all characters unassigned")
