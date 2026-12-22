extends Node
## Integration screenshot tour (wave 5): every sidebar view with seeded data at the maximised window and
## at the minimum window (1100×680 logical). Language comes from <DMC_WORKSPACE>/settings.json.
##   DMC_WORKSPACE=/tmp/ws-de INT_OUT=/tmp/dmc-shots-w5-integrate/de/ \
##     tools/shot.sh dashboard /tmp/dmc-shots-w5-integrate/de/last.png 2 '{}' res://tests/integrate_tour.gd
## Env: INT_SIZES = "max,min" (default), INT_VIEWS = comma list (default all sidebar views)

var OUT := "/tmp/dmc-shots-w5-integrate/"


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await _frames(8)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("INT shot %s %s" % [name, img.get_size()])


func run() -> void:
	if not OS.get_environment("INT_OUT").is_empty():
		OUT = OS.get_environment("INT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var sizes := OS.get_environment("INT_SIZES")
	if sizes.is_empty():
		sizes = "max,min"
	var ids: Array = ["dashboard", "campaigns", "play", "map_editor", "asset_editor", "library", "people", "generators", "notes", "compendium", "market", "settings"]
	# ("people" and "notes" are retired ids: they land on the character's / the note's wiki page)
	if not OS.get_environment("INT_VIEWS").is_empty():
		ids = Array(OS.get_environment("INT_VIEWS").split(","))
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/campaign_shot_seed.gd") as GDScript).call("seed_all")
	await _seed_enemies()
	var n: Dictionary = Notes.create_note(str(d["campaign"]["id"]), "Rumours in Greyfall", {"folder": "Lore/Village", "body": "# Rumours\n\n- The miller found **silver dust** in the flour\n- Something sings in the third tunnel at night\n"})
	await _frames(5)
	var boss: Array = Library.query({"kind": "creature", "text": "Goblin Boss"})
	for size: String in sizes.split(","):
		var w := get_window()
		if size == "min":
			w.mode = Window.MODE_WINDOWED
			await _frames(3)
			w.size = Vector2i(UI.s(1100), UI.s(680))
		else:
			w.mode = Window.MODE_MAXIMIZED
		await _frames(10)
		for id: String in ids:
			var args := {}
			var sc: Dictionary = d["scenes"]["entrance"]
			match id:
				"campaigns": args = {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc["id"]}
				"play": args = {"scene_id": sc["id"]}
				"map_editor": args = {"map_id": d["map_id"]}
				"people": args = {"character_id": d["characters"][1]["id"]}
				"notes": args = {"note_id": n["id"]}
				"generators": args = {"section": "encounter"}   # enemiestab (wave 9): monsters are in the compendium now
			App.navigate(id, args)
			await _frames(20)
			await _shot("%s_%s" % [size, id])
	if Play.has_method("stop"):
		Play.stop()


## Own enemies and an enemy group for the shots (formerly tests/enemies_shot.gd, which went with the bestiary tab).
func _seed_enemies() -> void:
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
