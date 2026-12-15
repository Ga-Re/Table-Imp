extends Node
## enemiestab (wave 9): the bestiary moved into the people view (tab "Enemies"), the random encounter
## generator and the encounter tables into Generators → "Encounters", the sidebar view "enemies" is gone.
##   * Views: no "enemies" in LIST, compatibility route + Views.resolve() for every old argument form
##   * the route control and a saved last_view "enemies" (app shell) land in the people view's Enemies tab
##   * people view: tab order, lazy bestiary, bestiary features (search, open, statblock, add to scene, groups)
##   * generators: Encounters tab hosts EncounterPanel + EncounterTablesPanel, {section, table_id, group_id}
##   * tab bars fit the minimum window in German; no caller still targets the removed view id (grep)
##   tools/godot.sh -s res://tools/test.gd -- res://tests/enemiestab_test.gd

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	I18n.setup("en")
	get_tree().root.theme = AppTheme.build()
	_t_registry()
	_t_resolve()
	await _t_route_control()
	await _t_people_tabs()
	await _t_bestiary()
	await _t_generators()
	await _t_fit_min_window()
	_t_grep()
	await _t_shell_last_view()
	I18n.setup("en")
	print("enemiestab_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- registry + routes

func _t_registry() -> void:
	var ids: Array = []
	for d: Dictionary in Views.LIST:
		ids.append(str(d["id"]))
	check(not ids.has("enemies"), "sidebar (Views.LIST) has no 'enemies' entry: %s" % [ids])
	check(ids.has("people") and ids.has("generators"), "people + generators stay in the sidebar")
	check(str(Views.get_def("people").get("title", "")) == "Players & characters", "sidebar entry keeps its name 'Players & characters'")
	var r := Views.get_def("enemies")
	check(not r.is_empty() and bool(r.get("route", false)) and Views.is_route("enemies"), "'enemies' still resolves as a hidden route")
	check(ResourceLoader.exists(str(r.get("script", ""))), "route script exists: %s" % r.get("script", ""))
	check(not ResourceLoader.exists("res://enemies/enemies_view.gd"), "old enemies_view.gd removed")
	check(ResourceLoader.exists("res://enemies/bestiary_panel.gd"), "bestiary panel exists")
	check(CompendiumView_enemies_available(), "compendium 'Open in Enemies' still offered (enemies_available)")


func CompendiumView_enemies_available() -> bool:
	var s: GDScript = load("res://compendium/compendium_view.gd")
	return bool(s.call("enemies_available"))


func _t_resolve() -> void:
	var cases := [
		[{}, "people", {"tab": "enemies"}],
		[{"item_id": "it1"}, "people", {"tab": "enemies", "item_id": "it1"}],
		[{"entry_id": "srd:goblin"}, "people", {"tab": "enemies", "entry_id": "srd:goblin"}],
		[{"ref": "lib:x"}, "people", {"tab": "enemies", "ref": "lib:x"}],
		[{"creature_id": "c1", "compendium_id": "srd:wolf"}, "people", {"tab": "enemies", "creature_id": "c1", "compendium_id": "srd:wolf"}],
		[{"group_id": "g1"}, "people", {"tab": "enemies", "group_id": "g1"}],
		[{"generator": true, "campaign_id": "c", "scene_id": "s"}, "generators", {"section": "encounter", "campaign_id": "c", "scene_id": "s"}],
		[{"generator": true, "party_level": 5, "party_size": 3, "group_id": "g"}, "generators", {"section": "encounter", "party_level": 5, "party_size": 3, "group_id": "g"}],
		[{"tables": true}, "generators", {"section": "tables"}],
		[{"tables": true, "table_id": "t1"}, "generators", {"section": "tables", "table_id": "t1"}],
		[{"table_id": "t2"}, "generators", {"section": "tables", "table_id": "t2"}],
	]
	for c: Array in cases:
		var r := Views.resolve("enemies", c[0])
		check(str(r["view"]) == str(c[1]) and (r["args"] as Dictionary) == (c[2] as Dictionary),
			"resolve(enemies, %s) -> %s %s, got %s" % [c[0], c[1], c[2], r])
	var same := Views.resolve("notes", {"note_id": "n"})
	check(str(same["view"]) == "notes" and (same["args"] as Dictionary).get("note_id") == "n", "other views pass through unchanged")
	# people view + bestiary understand every bestiary form
	check(BestiaryPanel.ref_from_args({"item_id": "a"}) == "lib:a" and BestiaryPanel.ref_from_args({"creature_id": "b"}) == "lib:b", "ref from item/creature id")
	check(BestiaryPanel.ref_from_args({"entry_id": "c"}) == "cmp:c" and BestiaryPanel.ref_from_args({"compendium_id": "d"}) == "cmp:d", "ref from entry/compendium id")
	check(BestiaryPanel.ref_from_args({"ref": "cmp:e"}) == "cmp:e" and BestiaryPanel.ref_from_args({"tab": "enemies"}) == "", "ref passthrough / none")


func _capture() -> Dictionary:
	var got := {"view": "", "args": {}, "n": 0}
	var cb := func(view: String, args: Dictionary) -> void:
		got["view"] = view
		got["args"] = args
		got["n"] = int(got["n"]) + 1
	App.navigate_requested.connect(cb)
	got["cb"] = cb
	return got


func _release(got: Dictionary) -> void:
	App.navigate_requested.disconnect(got["cb"] as Callable)


func _t_route_control() -> void:
	var route: Control = (load("res://enemies/enemies_route.gd") as GDScript).new()
	add_child(route)
	var got := _capture()
	route.call("open", {"entry_id": "srd:owlbear"})
	check(got["view"] == "people" and (got["args"] as Dictionary) == {"tab": "enemies", "entry_id": "srd:owlbear"}, "route control forwards a monster link: %s" % [got])
	route.call("open", {"generator": true, "campaign_id": "c9"})
	check(got["view"] == "generators" and str((got["args"] as Dictionary).get("section", "")) == "encounter", "route control forwards the generator link: %s" % [got])
	check(not route.visible, "route control shows nothing")
	_release(got)
	route.queue_free()
	await get_tree().process_frame

# ---------------------------------------------------------------- people view

func _people() -> Control:
	var host := Control.new()
	host.size = Vector2(1100, 680)
	add_child(host)
	var view: Control = (load("res://people/people_view.gd") as GDScript).new()
	host.add_child(view)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return view


func _t_people_tabs() -> void:
	var view := _people()
	await get_tree().process_frame
	var ids: Array = (view.get("TABS") as Array).map(func(t: Array) -> String: return str(t[0]))
	check(ids == ["players", "characters", "party", "npcs", "enemies"], "people tabs Players | Characters | Party | NPCs | Enemies: %s" % [ids])
	var en: Array = (view.get("TABS") as Array)[4]
	check(str(en[1]) == "Enemies" and UI.has_icon(str(en[2])), "Enemies tab label + icon (%s)" % en[2])
	check(view.call("bestiary") == null, "bestiary is not built before the Enemies tab is opened (lazy)")
	var buttons: Dictionary = view.get("_tab_buttons")
	(buttons["enemies"] as Button).pressed.emit()
	await get_tree().process_frame
	var b: Control = view.call("bestiary")
	check(b != null and b.is_visible_in_tree(), "pressing the Enemies tab builds and shows the bestiary")
	var hb: Dictionary = view.get("_header_buttons")
	check((hb["enemies"][0] as Button).visible and not (hb["npc"][0] as Button).visible and not (hb["people"][0] as Button).visible,
		"header shows only 'New enemy' on the Enemies tab")
	(buttons["npcs"] as Button).pressed.emit()
	await get_tree().process_frame
	check(not b.is_visible_in_tree() and (hb["npc"][0] as Button).visible and not (hb["enemies"][0] as Button).visible, "NPC tab hides the bestiary")
	view.get_parent().queue_free()
	await get_tree().process_frame

# ---------------------------------------------------------------- bestiary features inside the people view

func _t_bestiary() -> void:
	var gob := EnemyDB.create_custom("Test Goblin")
	var orc := EnemyDB.create_custom("Test Orc Captain")
	check(not gob.is_empty() and not orc.is_empty(), "custom enemies created")
	var gref := "lib:" + str(gob["id"])
	var oref := "lib:" + str(orc["id"])
	var c := Campaigns.create_campaign("Tab Campaign")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Ambush")
	var view := _people()
	await get_tree().process_frame
	# old link form through the route: item_id
	view.call("open", Views.resolve("enemies", {"item_id": str(orc["id"])})["args"])
	await get_tree().process_frame
	var b: BestiaryPanel = view.call("bestiary")
	check(b != null and str(view.get("_tab")) == "enemies", "open({tab: enemies, item_id}) opens the Enemies tab")
	if b == null:
		view.get_parent().queue_free()
		return
	check(b.selected_ref() == oref, "the linked enemy is selected: %s" % b.selected_ref())
	var detail: VBoxContainer = b.get("_detail")
	var txt := ""
	for rt: Node in detail.find_children("*", "RichTextLabel", true, false):
		txt += (rt as RichTextLabel).text
	check(txt.contains("Test Orc Captain") or not txt.is_empty(), "stat block rendered in the detail pane")
	# search
	b.set_search("goblin")
	check(b.shown_refs() == Array([gref], TYPE_STRING, "", null), "search filters the list: %s" % [b.shown_refs()])
	b.set_search("")
	check(b.shown_refs().has(gref) and b.shown_refs().has(oref), "clearing the search shows both")
	# ref form + compendium form through people.open
	view.call("open", {"ref": gref})
	check(b.selected_ref() == gref, "open({ref}) selects")
	# add to scene
	var e := b.add_to_scene_doc(gref, Campaigns.find_scene(str(sc["id"])))
	var saved := Campaigns.find_scene(str(sc["id"]))
	check(not e.is_empty() and (saved.get("encounter", []) as Array).size() == 1 and str(saved["encounter"][0].get("name", "")) == "Test Goblin",
		"Add to scene appends one encounter entry: %s" % [saved.get("encounter", [])])
	# the campaign shown in the people view preselects "Add to scene …"
	UI.option_set_items(view.get("_npc_campaign") as OptionButton, [["All", ""], ["Tab Campaign", str(c["id"])]], str(c["id"]))
	check(str(b.campaign_source.call()) == str(c["id"]), "bestiary takes the people view's campaign for the scene picker")
	# groups
	var g := b.add_to_enemy_group(gref, "Goblin tribe")
	check(not g.is_empty() and EnemyDB.groups_of(gref).has(str(g["id"])), "enemy added to a new group")
	view.call("open", Views.resolve("enemies", {"group_id": str(g["id"])})["args"])
	check(b.shown_refs() == Array([gref], TYPE_STRING, "", null), "group link filters the bestiary to the group: %s" % [b.shown_refs()])
	# drag data of a row is a dmc_enemy (drop targets in campaign/play unchanged)
	var dd := EnemyDB.drag_data(EnemyDB.record(gref))
	check(str(dd.get("type", "")) == "dmc_enemy" and str(dd.get("ref", "")) == gref, "rows drag dmc_enemy data")
	# new enemy from the header
	var hb: Dictionary = view.get("_header_buttons")
	var before := EnemyDB.records().size()
	(hb["enemies"][0] as Button).pressed.emit()
	await get_tree().process_frame
	check(EnemyDB.records().size() == before + 1 and b.get("_form") != null, "'New enemy' creates one and opens the stat block editor")
	b.flush()
	view.get_parent().queue_free()
	await get_tree().process_frame

# ---------------------------------------------------------------- generators

func _t_generators() -> void:
	var c := Campaigns.create_campaign("Gen Campaign")
	var ch := Model.character("Hero")
	ch["level"] = 7
	Campaigns.save_character(ch)
	var camp: Dictionary = Campaigns.get_campaign(str(c["id"]))
	PeopleUtil.set_membership(camp, str(ch["id"]), true)
	Campaigns.save_campaign(camp)
	var t := EncounterTables.create("Swamp by day", "Swamp")
	t["rows"] = [Model.encounter_table_row("nothing")]
	EncounterTables.save(t)
	var t2 := EncounterTables.create("City at night", "City")
	EncounterTables.save(t2)
	var g := EnemyDB.create_group("Bandits")

	var host := Control.new()
	host.size = Vector2(1100, 680)
	add_child(host)
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	host.add_child(v)
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	var ids: Array = (v.get("TABS") as Array).map(func(x: Array) -> String: return str(x[0]))
	check(ids.has("encounter") and ids.find("treasure") == 4 and ids.find("shop") == 5 and ids.find("tables") == 6, "Encounters tab appended, old tab indexes kept: %s" % [ids])
	var enc: GenEncounters = v.call("encounters")
	check(enc != null and enc.get("_gen") == null and enc.get("_tables") == null, "encounter panels are not built before the tab is shown")
	# old generator link through the route
	v.call("open", Views.resolve("enemies", {"generator": true, "campaign_id": str(c["id"])})["args"])
	await get_tree().process_frame
	var tabs: TabBar = v.get("_tabs")
	check(str(ids[tabs.current_tab]) == "encounter" and enc.current_section() == "encounter", "{section: encounter} shows the generator")
	var gen := enc.generator()
	check(gen.is_visible_in_tree() and gen.campaign_id() == str(c["id"]) and gen.party_levels() == [7], "party from the campaign: %s / %s" % [gen.campaign_id(), gen.party_levels()])
	v.call("open", {"section": "encounter", "group_id": str(g["id"])})
	var gopt: OptionButton = gen.get("_group_opt")
	check(str(gopt.get_item_metadata(gopt.selected)) == str(g["id"]), "{group_id} preselects the theme group")
	# generate + save as note (Notes go to: the view's campaign)
	gen.show_groups([{"ref": "", "name": "Bandit", "cr": "1/8", "xp": 25, "count": 4, "locked": false, "src": "", "type": "humanoid"}])
	check(not gen.entries().is_empty(), "generator shows a result")
	var note := gen.save_note(str(c["id"]))
	check(not note.is_empty() and str(note.get("body", "")).contains("4 × Bandit") and str(note.get("campaign", "")) == str(c["id"]), "Save as note writes the encounter: %s" % [note.get("body", "")])
	# encounter tables link with table_id
	v.call("open", Views.resolve("enemies", {"tables": true, "table_id": str(t2["id"])})["args"])
	await get_tree().process_frame
	var tp := enc.tables()
	check(enc.current_section() == "tables" and tp.is_visible_in_tree() and not gen.is_visible_in_tree(), "{section: tables} shows the encounter tables")
	check(str((tp.get("_table") as Dictionary).get("id", "")) == str(t2["id"]), "{table_id} selects the table")
	# a rolled table opens in the generator (signal wiring)
	tp.open_in_generator.emit([{"ref": "", "name": "Rat", "cr": "0", "xp": 10, "count": 2, "locked": false, "src": "", "type": "beast"}])
	check(enc.current_section() == "encounter" and str((gen.result["groups"] as Array)[0]["name"]) == "Rat", "'Open in generator' switches to the generator with the roll")
	# {tab = "tables"} still means the GM's own roll tables
	v.call("open", {"tab": "tables"})
	check(str(ids[tabs.current_tab]) == "tables", "{tab: tables} stays the roll tables")
	# the roll tables' "Edit in Encounters" link targets the Encounters tab with the table id
	var got := _capture()
	var gtp: Control = v.get("_tables")
	gtp.call("refresh")
	var entries: Array = gtp.get("_entries")
	var idx := -1
	for i in entries.size():
		if str(entries[i]["kind"]) == "encounter" and str(entries[i]["id"]) == str(t["id"]):
			idx = i
	if idx >= 0:
		gtp.call("_select", idx)
		await get_tree().process_frame
		for bt: Node in gtp.find_children("*", "Button", true, false):
			if (bt as Button).text == "Edit in Encounters":
				(bt as Button).pressed.emit()
	check(got["view"] == "generators" and (got["args"] as Dictionary) == {"section": "tables", "table_id": str(t["id"])}, "'Edit in Encounters' -> generators/tables/table_id: %s" % [got])
	_release(got)
	# enemy names in the generator open the bestiary in the people view
	got = _capture()
	gen.enemy_activated.emit("cmp:srd:goblin")
	check(got["view"] == "people" and (got["args"] as Dictionary) == {"tab": "enemies", "ref": "cmp:srd:goblin"}, "generator enemy link -> people/enemies: %s" % [got])
	_release(got)
	host.queue_free()
	await get_tree().process_frame

# ---------------------------------------------------------------- minimum window (German labels)

func _t_fit_min_window() -> void:
	I18n.setup("de")
	get_tree().root.theme = AppTheme.build()
	# content width at the minimum window: 1100 - collapsed sidebar (56) - 1 px line - page margins (2 × 20)
	var avail := 1100.0 - 56.0 - 1.0 - 40.0
	var view := _people()
	await get_tree().process_frame
	var buttons: Dictionary = view.get("_tab_buttons")
	var seg: Control = (buttons["enemies"] as Button).get_parent().get_parent()
	var w := seg.get_combined_minimum_size().x
	check(w <= avail, "people tab bar fits in German at 1100 px: %.0f <= %.0f" % [w, avail])
	check((buttons["enemies"] as Button).text == "Gegner", "German tab label 'Gegner': %s" % (buttons["enemies"] as Button).text)
	view.get_parent().queue_free()
	var host := Control.new()
	host.size = Vector2(1100, 680)
	add_child(host)
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	host.add_child(v)
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	var tabs: TabBar = v.get("_tabs")
	check(tabs.get_combined_minimum_size().x <= avail, "generators tab bar (8 tabs) fits in German: %.0f <= %.0f" % [tabs.get_combined_minimum_size().x, avail])
	check(tabs.get_tab_title(tabs.tab_count - 1) == "Begegnungen", "German tab 'Begegnungen'")
	host.queue_free()
	await get_tree().process_frame
	I18n.setup("en")
	get_tree().root.theme = AppTheme.build()

# ---------------------------------------------------------------- grep: no caller targets the removed view

func _t_grep() -> void:
	var allowed := ["res://app/views.gd", "res://enemies/enemies_route.gd", "res://tests/enemiestab_test.gd",
		"res://tests/enemiestabfix_test.gd",   # enemiestab-fix: tests the compatibility route on purpose
		"res://tests/integrate_w9_test.gd", "res://tests/integrate_w9_tour.gd"]   # integrate (wave 9): same, on purpose
	var bad: Array = []
	var files: Array = []
	_collect("res://", files)
	var rx := RegEx.create_from_string("navigate\\(\\s*\"enemies\"|enemies_view\\.gd|\"id\":\\s*\"enemies\"")
	for f: String in files:
		if f in allowed:
			continue
		var text := FileAccess.get_file_as_string(f)
		if rx.search(text) != null:
			bad.append(f)
	check(files.size() > 50, "grep scanned the project (%d scripts)" % files.size())
	check(bad.is_empty(), "no script still navigates to / loads the removed 'enemies' view: %s" % [bad])


func _collect(dir: String, out: Array) -> void:
	for d in DirAccess.get_directories_at(dir):
		if d.begins_with(".") or d == "build" or d == "addons":
			continue
		_collect(dir.path_join(d), out)
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))

# ---------------------------------------------------------------- app shell: saved last_view "enemies"

func _t_shell_last_view() -> void:
	App.set_setting("last_view", "enemies")
	var main: Control = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	for _i in 4:
		await get_tree().process_frame
	check(str(main.get("_current")) == "people", "a saved last_view 'enemies' opens the people view: %s" % main.get("_current"))
	check(str(App.get_setting("last_view", "")) == "people", "last_view migrated to 'people': %s" % App.get_setting("last_view", ""))
	var views: Dictionary = main.get("_views")
	var ppl: Control = views.get("people")
	check(ppl != null and str(ppl.get("_tab")) == "enemies", "... on its Enemies tab")
	var nav: Dictionary = main.get("_nav_buttons")
	check(not nav.has("enemies") and (nav["people"] as Button).button_pressed, "sidebar: no Enemies button, 'Players & characters' highlighted")
	# old link from anywhere: generator -> generators view
	App.navigate("enemies", {"generator": true})
	await get_tree().process_frame
	check(str(main.get("_current")) == "generators", "App.navigate('enemies', {generator}) lands in Generators: %s" % main.get("_current"))
	App.navigate("enemies", {"tables": true})
	await get_tree().process_frame
	var gv: Control = views.get("generators")
	check(str(main.get("_current")) == "generators" and (gv.call("encounters") as GenEncounters).current_section() == "tables", "App.navigate('enemies', {tables}) -> Encounters → tables")
	main.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
