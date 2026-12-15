extends Node
## Screenshot driver for gengap (wave 8). One windowed run saves several PNGs into $GG_OUT (default
## /tmp/dmc-shots-w8-gengap/en/):
##   GG_OUT=/tmp/dmc-shots-w8-gengap/en/ tools/shot.sh people /tmp/dmc-shots-w8-gengap/en/last.png 2 '{}' res://tests/gengap_shot.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.
## GG_SIZE=min (1100 × 680 logical, default) | max.
## Shots: 1 NPC list + form (top), 2 form (bottom: stat block, links, notes), 3 convert dialog content,
##        4 enemies encounter with "Roll loot", 5 loot panel (dialog content, embedded), 6 German treasure hoard,
##        7 German item names editor (dialog content, embedded; German only), 8 magic shop,
##        9 character sheet: saving throw proficiencies + exhaustion level (run 2), 10 roll tables after a 3-table
##        Markdown import, 11 encounter tables tab with the link to the roll tables, 12 restored recent NPC

var OUT := "/tmp/dmc-shots-w8-gengap/en/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 12) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png(OUT + name + ".png")
	print("SNAP ", name, " ", img.get_size())


func _view(path: String) -> Control:
	for n in get_tree().root.find_children("*", "Control", true, false):
		var sc: Script = n.get_script()
		if sc != null and sc.resource_path == path:
			return n
	return null


## Shows `content` (a dialog's content control) over the current view, like the dialog would.
func _overlay(view: Control, content: Control, w: float, h: float) -> PanelContainer:
	var host := PanelContainer.new()
	host.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 10, Color(AppTheme.ACCENT, 0.6), 1, 16, 16))
	host.custom_minimum_size = UI.sv(w, h)
	host.size = host.custom_minimum_size
	host.position = (view.size - host.custom_minimum_size) / 2.0
	host.add_child(content)
	view.add_child(host)
	return host


func run() -> void:
	if not OS.get_environment("GG_OUT").is_empty():
		OUT = OS.get_environment("GG_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var de := I18n.language == "de"
	if OS.get_environment("GG_SIZE") != "max":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
	await frames(10)
	# ---- seed
	var camp := Campaigns.create_campaign("Die Glocken von Aschenfurt" if de else "The Bells of Ashford")  # i18n-ok
	var cid := str(camp["id"])
	var g1 := GenEngine.npc({"species": "dwarf", "gender": "f", "occupation_tag": "tavern"}, 4711)
	var berta := NpcStore.create_from_result(g1, cid)
	berta["location"] = "Aschenfurt, Fährhaus" if de else "Ashford, ferry house"  # i18n-ok
	berta["faction"] = "Flussgilde" if de else "River Guild"  # i18n-ok
	berta["attitude"] = "friendly"
	berta["tags"] = ["generated", "verbündet" if de else "ally"]  # i18n-ok
	berta["notes"] = ("Schuldet der Gruppe einen Gefallen. Kennt den Weg durch das Moor." if de else "Owes the party a favour. Knows the way through the moor.")  # i18n-ok
	NpcStore.save(berta)
	var corwin := NpcStore.create("Corwin Vehl", {"occupation": "Küster" if de else "Sexton", "location": "Aschenfurt" if de else "Ashford",  # i18n-ok
		"faction": "Stille Schwestern" if de else "Silent Sisters", "attitude": "hostile", "campaign_ids": [cid],  # i18n-ok
		"statblock": {"ref": "cmp:none", "name": "Mage"}, "secret": "Läutet die siebte Glocke." if de else "Rings the seventh bell."})  # i18n-ok
	NpcStore.create("Hinnerk", {"occupation": "Fährmann" if de else "Ferryman", "location": "Aschenfurt" if de else "Ashford", "status": "missing"})  # i18n-ok
	var note: Dictionary = Notes.create_note(cid, "Mutter Elster" if de else "Mother Magpie", {"type": "npc", "body":  # i18n-ok
		"**Rolle:** Anführerin der Stillen Schwestern\n\n**Geheimnis:** Gießt die siebte Glocke." if de else "**Role:** Leader of the Silent Sisters\n\n**Secret:** Casts the seventh bell."})  # i18n-ok
	NpcStore.link_note(str(corwin["id"]), str(note["id"]))
	Notes.create_note(cid, "Kessa Dreifinger" if de else "Kessa Three-Fingers", {"type": "npc", "body": "**Beruf:** Räuberin" if de else "**Occupation:** Bandit"})  # i18n-ok
	# ---- 1/2 people → NPCs
	App.navigate("people", {"npc_id": str(berta["id"])})
	await frames(8)
	var pv := _view("res://people/people_view.gd")
	await snap("1_npcs")
	var panel: ScrollContainer = pv.get("_npc_panel")
	panel.scroll_vertical = int(panel.get_v_scroll_bar().max_value)
	await snap("2_npc_form_bottom")
	# ---- 3 convert dialog content
	var notes := NpcStore.convertible_notes("*")
	var txt := UI.muted(I18n.t("Fields like “Occupation:”, “Personality:” or “Secret:” are recognised (English or German); everything else goes to the NPC's notes. Tags and the campaign are kept.") + "\n\n• " + str(notes[0].get("title", "")), true)
	var host := _overlay(pv, UI.vbox([UI.label(I18n.t("Convert NPC notes"), "H3"), txt, UI.check(I18n.t("Move the notes to the trash afterwards"), false)], 10), 480, 220)
	await snap("3_convert_dialog")
	host.queue_free()
	# ---- 4 enemies → encounter with Roll loot
	App.navigate("generators", {"section": "encounter", "campaign_id": cid})   # enemiestab (wave 9)
	await frames(8)
	var ev := _view("res://gen/gen_view.gd")
	var ep: EncounterPanel = null
	for n in ev.find_children("*", "Control", true, false):
		if n is EncounterPanel:
			ep = n
	if ep != null:
		ep.show_groups([{"ref": "", "name": "Goblin Warrior", "cr": "1/4", "xp": 50, "count": 4, "locked": false, "src": "", "type": ""},
			{"ref": "", "name": "Bugbear Warrior", "cr": "1", "xp": 200, "count": 1, "locked": false, "src": "", "type": ""}])
	await snap("4_enemies_roll_loot")
	# ---- 5 loot panel (the dialog's content)
	var loot := GenLoot.new()
	host = _overlay(ev, loot, 600, 520)
	loot.setup([{"name": "Goblin Warrior", "cr": "1/4", "count": 4}, {"name": "Bugbear Warrior", "cr": "1", "count": 1}], {"mode": "individual", "campaign_id": cid})
	await snap("5_loot_individual")
	var mode: OptionButton = loot.get("_mode")
	UI.option_select(mode, "hoard")
	mode.item_selected.emit(mode.selected)
	await snap("5b_loot_hoard")
	host.queue_free()
	# ---- 6 treasure hoard in the Generators (German names)
	App.navigate("generators", {"tab": "treasure"})
	await frames(8)
	var gv := _view("res://gen/gen_view.gd")
	gv.call("_set_result", "treasure", GenEngine.treasure({"mode": "hoard", "tier": "t3", "magic_source": "srd"}, 31), true)
	await snap("6_treasure_hoard")
	# ---- 7 German item names editor
	if de:
		var ed := GenItemNames.new()
		host = _overlay(gv, ed, 640, 520)
		await frames(4)
		var search: LineEdit = ed.get("_search")
		search.text = "Trank"  # i18n-ok
		ed.call("_fill")
		await snap("7_item_names")
		host.queue_free()
	# ---- 8 magic shop
	App.navigate("generators", {"tab": "shop"})
	await frames(6)
	gv.call("_set_result", "shop", GenEngine.shop({"kind": "magic", "settlement": "city", "magic_source": "srd"}, 12), true)
	await snap("8_magic_shop")
	# ---- 9 character sheet: save proficiencies + exhaustion level
	var ch := Model.character("Thalia")
	ch["class_name"] = "Kämpferin" if de else "Fighter"  # i18n-ok
	ch["level"] = 5
	ch["save_proficiencies"] = ["str", "con", "wis"]
	ch["conditions"] = ["Poisoned", "Exhaustion 2"]
	Campaigns.save_character(ch)
	App.navigate("people", {"character_id": str(ch["id"])})
	await frames(8)
	pv = _view("res://people/people_view.gd")
	var sheet: ScrollContainer = null
	for n in pv.find_children("*", "ScrollContainer", true, false):
		if n.get_script() != null and (n.get_script() as Script).resource_path == "res://people/character_sheet.gd":
			sheet = n
	if sheet != null:
		await frames(4)
		var target: Control = sheet.get("_save_hint")
		if target != null:
			sheet.scroll_vertical = maxi(0, int(target.get_global_rect().position.y - sheet.get_global_rect().position.y) - UI.s(260))
	await snap("9_sheet_saves")
	if sheet != null:
		var exh: SpinBox = sheet.get("_exh_spin")
		if exh != null:
			sheet.scroll_vertical = maxi(0, sheet.scroll_vertical + int(exh.get_global_rect().position.y - sheet.get_global_rect().position.y) - UI.s(200))
	await snap("9b_sheet_exhaustion")
	# ---- 10 roll tables after importing a Markdown file with three tables
	var md := ("## Wetter im Moor\n\n| W4 | Wetter |\n|---|---|\n| 1 | Nieselregen |\n| 2-3 | Nebel |\n| 4 | Klare Nacht |\n\n## Gerüchte\n\n| W6 | Gerücht |\n|---|---|\n| 1-3 | Die Mühle spukt |\n| 4-6 | Der Vogt lügt |\n\n## Fundstücke\n\n| W4 | Fund |\n|---|---|\n| 1-2 | Ein rostiger Schlüssel |\n| 3 | [[4d6kh3]] Kupfermünzen |\n| 4 | Ein Brief ohne Siegel |\n" if de  # i18n-ok
		else "## Moor weather\n\n| d4 | Weather |\n|---|---|\n| 1 | Drizzle |\n| 2-3 | Fog |\n| 4 | Clear night |\n\n## Rumours\n\n| d6 | Rumour |\n|---|---|\n| 1-3 | The mill is haunted |\n| 4-6 | The reeve lies |\n\n## Finds\n\n| d4 | Find |\n|---|---|\n| 1-2 | A rusty key |\n| 3 | [[4d6kh3]] copper pieces |\n| 4 | A letter without a seal |\n")
	var mdp := OUT.path_join("moor.md")
	Store.write_text(mdp, md)
	var imp := GenTables.import_file(mdp)
	App.navigate("generators", {"tab": "tables"})
	await frames(6)
	gv = _view("res://gen/gen_view.gd")
	var tp: Node = gv.get("_tables")
	var tabs: Array = imp.get("tables", [])
	if tp != null and tabs.size() >= 3:
		tp.set("_cur", tabs[2])
		tp.call("refresh")
		await frames(4)
		for b: Node in tp.find_children("*", "Button", true, false):
			if (b as Button).text == I18n.t("Roll"):
				(b as Button).pressed.emit()
				break
	await snap("10_tables_imported")
	# ---- 11 encounter tables tab: link to the roll tables
	App.navigate("generators", {"section": "tables"})   # enemiestab (wave 9)
	await frames(8)
	await snap("11_encounter_tables_link")
	# ---- 12 recent results restored (in the current language)
	App.navigate("generators", {"tab": "npc"})
	await frames(6)
	await snap("12_npc_recent")
