extends Node
## enemiestab (wave 9): the random encounter generator and the encounter tables moved into Generators → "Encounters",
## the sidebar view "enemies" is gone. Bestiary merge (December 2026): the bestiary itself is the Compendium's Monster
## area now (its features: tests/comp_bestiary_test.gd); the people view's tab mechanics are no longer tested here.
##   * Views: no "enemies" in LIST, compatibility route + Views.resolve() for every old argument form
##   * the app shell forwards retired ids and a saved last_view "enemies" / "people" where Views.resolve() says
##   * bestiary features in the Compendium (search, open by every id form, statblock, add to scene, groups, new enemy)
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
	check(not ids.has("people") and not ids.has("notes") and ids.has("generators") and ids.has("wiki"), "wiki merge: people + notes left the sidebar, generators + wiki stay")
	check(Views.is_route("people") and Views.is_route("notes"), "…but stay reachable as retired ids (routes)")
	var r := Views.get_def("enemies")
	check(not r.is_empty() and bool(r.get("route", false)) and Views.is_route("enemies"), "'enemies' still resolves as a hidden route")
	check(ResourceLoader.exists(str(r.get("script", ""))), "route script exists: %s" % r.get("script", ""))
	check(not ResourceLoader.exists("res://enemies/enemies_view.gd"), "old enemies_view.gd removed")
	for gone: String in ["res://people/people_view.gd", "res://enemies/bestiary_panel.gd", "res://enemies/enemies_route.gd"]:
		check(not ResourceLoader.exists(gone), "removed: %s" % gone)
	# bestiary merge: the Compendium no longer sends monsters to the people view
	var cv := FileAccess.get_file_as_string("res://compendium/compendium_view.gd")
	check(not cv.contains("Open in Enemies") and not cv.contains("\"tab\": \"enemies\""), "compendium: no 'Open in Enemies' / people-view link")


func _t_resolve() -> void:
	var cases := [
		[{}, "compendium", {"type": "monster"}],
		[{"item_id": "it1"}, "compendium", {"type": "monster", "item_id": "it1"}],
		[{"entry_id": "srd:goblin"}, "compendium", {"type": "monster", "entry_id": "srd:goblin"}],
		[{"ref": "lib:x"}, "compendium", {"type": "monster", "ref": "lib:x"}],
		[{"creature_id": "c1", "compendium_id": "srd:wolf"}, "compendium", {"type": "monster", "creature_id": "c1", "compendium_id": "srd:wolf"}],
		[{"group_id": "g1"}, "compendium", {"type": "monster", "group_id": "g1"}],
		[{"new_enemy": true}, "compendium", {"type": "monster", "new_enemy": true}],
		[{"search": "orc"}, "compendium", {"type": "monster", "search": "orc"}],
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
	var same := Views.resolve("generators", {"tab": "npc"})
	check(str(same["view"]) == "generators" and (same["args"] as Dictionary).get("tab") == "npc", "other views pass through unchanged")
	var notes := Views.resolve("notes", {"note_id": "n"})
	check(str(notes["view"]) == "wiki" and (notes["args"] as Dictionary).get("page_id") == "n", "wiki merge: a note opens as a wiki entry")
	# the people view is gone: its Enemies tab links land in the compendium too
	for a: Dictionary in [{"tab": "enemies"}, {"tab": "enemies", "ref": "lib:x"}, {"ref": "cmp:srd:wolf"}, {"item_id": "it2"}, {"tab": "enemies", "group_id": "g2"}]:
		var p := Views.resolve("people", a)
		var want := a.duplicate()
		want.erase("tab")
		want["type"] = "monster"
		check(str(p["view"]) == "compendium" and (p["args"] as Dictionary) == want, "resolve(people, %s) -> compendium %s, got %s" % [a, want, p])
	# bestiary merge: the Compendium understands every bestiary form (list ids: own enemy "lib:<id>", monster entry id)
	check(CompEnemies.id_from_args({"item_id": "a"}) == "lib:a" and CompEnemies.id_from_args({"creature_id": "b"}) == "lib:b", "id from item/creature id")
	check(CompEnemies.id_from_args({"entry_id": "c"}) == "c" and CompEnemies.id_from_args({"compendium_id": "d"}) == "d", "id from entry/compendium id")
	check(CompEnemies.id_from_args({"ref": "cmp:e"}) == "e" and CompEnemies.id_from_args({"ref": "lib:f"}) == "lib:f" and CompEnemies.id_from_args({"tab": "enemies"}) == "", "ref -> id / none")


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


## The retired ids are forwarded by the app shell before a view is made (app/main.gd: Views.is_route → resolve); the old
## route control (enemies/enemies_route.gd) is gone. The shell's forwarding is checked in _t_shell_last_view.
func _t_route_control() -> void:
	var main_src := FileAccess.get_file_as_string("res://app/main.gd")
	check(main_src.contains("Views.is_route(view_id)") and main_src.contains("Views.resolve(view_id, Views.legacy_args(view_id, args))"),
		"main shell forwards every retired id through resolve + legacy_args")
	for id: String in ["enemies", "notes", "people"]:
		for a: Dictionary in [{}, {"tab": "x"}]:
			check(not Views.is_route(str(Views.resolve(id, a)["view"])), "resolve(%s, %s) never returns a retired id" % [id, a])
	await get_tree().process_frame

# ---------------------------------------------------------------- bestiary features in the Compendium (bestiary merge)

func _compendium() -> Control:
	var host := Control.new()
	host.size = Vector2(1100, 680)
	add_child(host)
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	host.add_child(view)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return view


func _t_bestiary() -> void:
	var gob := EnemyDB.create_custom("Test Goblin")
	var orc := EnemyDB.create_custom("Test Orc Captain")
	check(not gob.is_empty() and not orc.is_empty(), "custom enemies created")
	CompEnemies.invalidate()
	var gref := "lib:" + str(gob["id"])
	var oref := "lib:" + str(orc["id"])
	var c := Campaigns.create_campaign("Tab Campaign")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Ambush")
	var view := _compendium()
	await get_tree().process_frame
	# old link form: item_id
	view.call("open", {"type": "monster", "item_id": str(orc["id"])})
	await get_tree().process_frame
	await get_tree().process_frame
	check(str(view.call("selected_id")) == oref, "the linked enemy is selected: %s" % view.call("selected_id"))
	check((view.get("_stat_head") as Node).get_node_or_null("StatBlock") != null, "stat block rendered in the detail pane")
	# search
	view.set("_query", "test goblin")
	view.call("_refresh_list")
	check(view.call("shown_ids") == Array([gref], TYPE_STRING, "", null), "search filters the list: %s" % [view.call("shown_ids")])
	view.set("_query", "")
	view.call("_refresh_list")
	check((view.call("shown_ids") as Array).has(gref) and (view.call("shown_ids") as Array).has(oref), "clearing the search shows both")
	# ref form
	view.call("open", {"ref": gref})
	await get_tree().process_frame
	check(str(view.call("selected_id")) == gref, "open({ref}) selects")
	# add to scene
	var e := CompEnemies.add_to_scene_doc(gref, Campaigns.find_scene(str(sc["id"])))
	var saved := Campaigns.find_scene(str(sc["id"]))
	check(not e.is_empty() and (saved.get("encounter", []) as Array).size() == 1 and str(saved["encounter"][0].get("name", "")) == "Test Goblin",
		"Add to scene appends one encounter entry: %s" % [saved.get("encounter", [])])
	# groups
	var g := CompEnemyUi.add_to_group(gref, "Goblin tribe")
	check(not g.is_empty() and EnemyDB.groups_of(gref).has(str(g["id"])), "enemy added to a new group")
	view.call("open", {"group_id": str(g["id"])})
	await get_tree().process_frame
	check(view.call("shown_ids") == Array([gref], TYPE_STRING, "", null), "group link filters the Monster list to the group: %s" % [view.call("shown_ids")])
	# drag data of a row is a dmc_enemy (drop targets in campaign/play unchanged)
	var dd: Variant = view.call("drag_data_for", gref)
	check(dd is Dictionary and str(dd.get("type", "")) == "dmc_enemy" and str(dd.get("ref", "")) == gref, "rows drag dmc_enemy data")
	# new enemy
	var before := CompEnemies.count()
	view.call("open", {"new_enemy": true})
	await get_tree().process_frame
	await get_tree().process_frame
	check(CompEnemies.count() == before + 1 and view.get("_form") != null, "{new_enemy} creates one and opens the stat block editor")
	view.call("flush")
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
	var tabs: AppTabs = v.get("_tabs")
	check(tabs.current_key() == "encounter" and enc.current_section() == "encounter", "{section: encounter} shows the generator")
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
	check(tabs.current_key() == "tables", "{tab: tables} stays the roll tables")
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
	# enemy names in the generator open the bestiary (gen/gen_encounters.gd: the people view until it is switched to the
	# Compendium's Monster area — bestiary merge, December 2026)
	got = _capture()
	gen.enemy_activated.emit("cmp:srd:goblin")
	check(got["view"] == "compendium" and (got["args"] as Dictionary) == {"type": "monster", "ref": "cmp:srd:goblin"}, "generator enemy link -> the compendium's monsters: %s" % [got])
	_release(got)
	host.queue_free()
	await get_tree().process_frame

# ---------------------------------------------------------------- minimum window (German labels)

func _t_fit_min_window() -> void:
	I18n.setup("de")
	get_tree().root.theme = AppTheme.build()
	# content width at the minimum window: 1100 - collapsed sidebar (56) - 1 px line - page margins (2 × 20)
	var avail := 1100.0 - 56.0 - 1.0 - 40.0
	var host := Control.new()
	host.size = Vector2(1100, 680)
	add_child(host)
	var v: Control = (load("res://gen/gen_view.gd") as GDScript).new()
	host.add_child(v)
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	var tabs: AppTabs = v.get("_tabs")
	check(tabs.get_combined_minimum_size().x <= avail, "generators tab bar (8 tabs) fits in German: %.0f <= %.0f" % [tabs.get_combined_minimum_size().x, avail])
	check(tabs.bar.get_tab_tooltip(tabs.bar.tab_count - 1) == "Begegnungen", "German tab 'Begegnungen'")
	host.queue_free()
	await get_tree().process_frame
	I18n.setup("en")
	get_tree().root.theme = AppTheme.build()

# ---------------------------------------------------------------- grep: no caller targets the removed view

func _t_grep() -> void:
	var allowed := ["res://app/views.gd", "res://tests/enemiestab_test.gd",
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
	# wiki merge: nothing in the app navigates to the removed people view either (tests and dev drivers may, on purpose)
	var ppl := RegEx.create_from_string("navigate(\\.bind)?\\(\\s*\"(people|enemies)\"|res://(people/people_view|people/party_panel|enemies/bestiary_panel|enemies/enemies_route)\\.gd|\\bBestiaryPanel\\.")
	var hits: Array = []
	for f: String in files:
		if f.begins_with("res://tests/") or f == "res://app/views.gd":
			continue
		if ppl.search(FileAccess.get_file_as_string(f)) != null:
			hits.append(f)
	check(hits.is_empty(), "no app script navigates to / loads the removed people view or bestiary panel: %s" % [hits])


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
	App.set_setting("start_screen", false)           # the start screen (Dec 2026) would open first
	App.set_setting("last_view", "enemies")
	var main: Control = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	for _i in 4:
		await get_tree().process_frame
	check(str(main.get("_current")) == "compendium", "a saved last_view 'enemies' opens the compendium: %s" % main.get("_current"))
	check(str(App.get_setting("last_view", "")) == "compendium", "last_view migrated to 'compendium': %s" % App.get_setting("last_view", ""))
	var views: Dictionary = main.get("_views")
	check(not views.has("enemies") and not views.has("people"), "no view made for a retired id: %s" % [views.keys()])
	var nav: Dictionary = main.get("_nav_buttons")
	check(not nav.has("enemies") and nav.has("compendium") and (nav["compendium"] as Button).button_pressed, "sidebar: no Enemies button, 'Compendium' highlighted")
	# a saved last_view 'people' (the retired people view) lands in the wiki
	App.navigate("people", {})
	await get_tree().process_frame
	check(str(main.get("_current")) == "wiki" and not views.has("people") and str(App.get_setting("last_view", "")) == "wiki", "navigate('people') lands in the wiki: %s" % main.get("_current"))
	App.navigate("people", {"tab": "players"})
	await get_tree().process_frame
	check(str(main.get("_current")) == "dashboard", "navigate('people', {tab: players}) -> start screen: %s" % main.get("_current"))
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
