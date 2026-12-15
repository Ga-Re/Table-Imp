extends Node
## Visual driver for the bestiary (people → Enemies tab) and Generators → Encounters (ARCHITECTURE §6b; retargeted
## by enemiestab, wave 9). Saves several PNGs per run:
##   DMC_WORKSPACE=/tmp/dmc-enemies-ws-en DMC_SHOT_OUT=/tmp/dmc-shots-w5-enemies/en/ \
##     tools/shot.sh people /tmp/dmc-shots-w5-enemies/en/last.png 4 '{}' res://tests/enemies_shot.gd
## DMC_SHOT_SET: a = regular window (bestiary, compendium monster, editor, filters, generator, tables)
##               b = minimum window 1100×680 (same pages)
## The workspace may contain a synced compendium cache (copy of tests/compendium_shot_sync.gd output).

var OUT := "/tmp/dmc-shots-w5-enemies/"
var v: Control


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func find_view(node: Node) -> Control:
	if node is Control and node.get_script() != null and str((node.get_script() as Script).resource_path).ends_with("enemies/bestiary_panel.gd"):
		return node
	for c in node.get_children():
		var r := find_view(c)
		if r != null:
			return r
	return null


func seed_data() -> void:
	await Library.wait_idle()
	if not Library.query({"kind": "creature", "text": "Goblin Boss"}).is_empty():
		return
	var boss := EnemyDB.create_custom("Goblin Boss")
	var d := Library.load_doc(str(boss["id"]))
	d["size"] = "Small"
	d["type"] = EnemyDB.type_label("humanoid") + " (Goblinoid)"
	d["alignment"] = "chaotic neutral"
	d["cr"] = "1"
	d["xp"] = 200
	d["ac"] = 17
	d["hp"] = 21
	d["hit_dice"] = "6d6"
	d["speed"] = "30 ft."
	d["init_bonus"] = 2
	d["abilities"] = {"str": 10, "dex": 15, "con": 10, "int": 10, "wis": 8, "cha": 10}
	d["skills"] = "Stealth +6"
	d["senses"] = "Darkvision 60 ft., Passive Perception 9"
	d["languages"] = "Common, Goblin"
	d["environments"] = ["forest", "hill", "dungeon"]
	d["token_asset"] = "starter-token-monster-rot"
	d["traits"] = [{"name": "Nimble Escape", "desc": "The boss can take the **Disengage** or **Hide** action as a bonus action."}]
	d["actions"] = [
		{"name": "Multiattack", "desc": "The boss makes two attacks with its Scimitar.", "kind": "action"},
		{"name": "Scimitar", "desc": "*Melee Attack Roll:* +4, reach 5 ft. *Hit:* 5 (1d6 + 2) Slashing damage.", "kind": "action"},
		{"name": "Redirect Attack", "desc": "When a creature the boss can see targets it with an attack, the boss chooses a goblin within 5 feet; they swap places and the goblin becomes the target.", "kind": "reaction"},
	]
	EnemyDB.save_custom(str(boss["id"]), d)
	var shaman := EnemyDB.create_custom("Bog Shaman")
	var s := Library.load_doc(str(shaman["id"]))
	s["cr"] = "2"
	s["xp"] = 450
	s["type"] = EnemyDB.type_label("humanoid")
	s["environments"] = ["swamp"]
	s["token_asset"] = "starter-token-monster-dunkel"
	EnemyDB.save_custom(str(shaman["id"]), s)
	var g := EnemyDB.create_group("Goblin tribe")
	EnemyDB.set_in_group(str(g["id"]), "lib:" + str(boss["id"]), true)
	for r in Compendium.search("goblin", ["monster"], 10):
		EnemyDB.set_in_group(str(g["id"]), "cmp:" + str(r["id"]), true)
		EnemyDB.set_overlay(str(r["id"]), {"environments": ["forest", "hill"]})
	for n: String in ["Wolf", "Brown Bear", "Owlbear", "Dire Wolf", "Bandit", "Bugbear Warrior", "Worg"]:
		for r in Compendium.search(n, ["monster"], 3):
			if str(r["name"]) == n:
				EnemyDB.set_overlay(str(r["id"]), {"environments": ["forest"]})
	var c := Campaigns.create_campaign("The Sunless Citadel")
	for p: Array in [["Ilva", 3], ["Brann", 3], ["Mira", 4], ["Tok", 3]]:
		var ch := Model.character(p[0])
		ch["level"] = p[1]
		Campaigns.save_character(ch)
		(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	var ses := Campaigns.create_session(str(c["id"]), "Into the ravine")
	Campaigns.create_scene(str(c["id"]), str(ses["id"]), "Ravine ambush")
	EncounterTables.create_example(EnemyDB.records())
	EnemyDB.reset_cache()


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var which := OS.get_environment("DMC_SHOT_SET")
	if which.is_empty():
		which = "a"
	await seed_data()
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	if which == "b":
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.size = Vector2i(UI.s(1440), UI.s(900))
	App.navigate("people", {"tab": "enemies"})
	await frames(10)
	v = find_view(get_tree().root)
	if v == null:
		print("DRIVER FAIL: no view")
		return
	v.call("_refresh_list")
	var boss: Array = Library.query({"kind": "creature", "text": "Goblin Boss"})
	App.navigate("people", {"tab": "enemies", "item_id": boss[0]["id"]})
	await snap(which + "1_bestiary_custom")
	var owl := Compendium.search("Owlbear", ["monster"], 3)
	if not owl.is_empty():
		App.navigate("people", {"tab": "enemies", "entry_id": owl[0]["id"]})
		await snap(which + "2_bestiary_compendium")
	App.navigate("people", {"tab": "enemies", "item_id": boss[0]["id"]})
	v.call("_edit", "lib:" + str(boss[0]["id"]))
	await snap(which + "3_editor")
	var sc: ScrollContainer = v.get("_detail_scroll")
	sc.scroll_vertical = int(sc.get_v_scroll_bar().max_value * 0.6)
	await snap(which + "3b_editor_scrolled")
	v.call("_flush_form")
	v.set("_editing_ref", "")
	v.call("_show_detail")
	var filters: Collapsible = v.get("_filters")
	filters.expanded = true
	UI.option_select(v.get("_f_env"), "forest")
	v.call("_apply_filter")
	await snap(which + "4_filters", 20)
	UI.option_select(v.get("_f_env"), "")
	filters.expanded = false
	v.call("_apply_filter")
	var cid := str(Campaigns.list_campaigns()[0]["id"])
	App.navigate("generators", {"section": "encounter", "campaign_id": cid})
	await frames(4)
	var encs: GenEncounters = null
	for n in get_tree().root.find_children("*", "VBoxContainer", true, false):
		if n is GenEncounters:
			encs = n
	var gen: EncounterPanel = encs.generator()
	gen.generate()
	await snap(which + "5_generator")
	App.navigate("generators", {"section": "tables"})
	await frames(4)
	var tables: EncounterTablesPanel = encs.tables()
	tables.call("_roll")
	await snap(which + "6_tables")
	App.navigate("people", {"tab": "enemies"})
	await frames(4)
