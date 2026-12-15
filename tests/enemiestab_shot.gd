extends Node
## Visual driver (enemiestab, wave 9): people → Enemies tab (bestiary) and Generators → Encounters.
##   DMC_SHOT_OUT=/tmp/dmc-shots-w9-enemiestab/en/ tools/shot.sh people /tmp/dmc-shots-w9-enemiestab/en/last.png 4 '{}' res://tests/enemiestab_shot.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>. DMC_SHOT_SIZE=min for the minimum window only.

var OUT := "/tmp/dmc-shots-w9-enemiestab/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, n: int = 14) -> void:
	OS.low_processor_usage_mode = false
	await frames(n)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func _find(cls: String) -> Control:
	for n in get_tree().root.find_children("*", "Control", true, false):
		var sc: Script = n.get_script()
		if sc != null and str(sc.resource_path).ends_with(cls):
			return n
	return null


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var es: Node = (load("res://tests/enemies_shot.gd") as GDScript).new()
	add_child(es)
	await es.call("seed_data")
	for n: Array in [["Cave Troll", "5", "giant", ["mountain", "underdark"]], ["Swamp Hag", "3", "fey", ["swamp"]],
			["Skeleton Archer", "1/4", "undead", ["dungeon"]], ["Wolf Rider", "1", "humanoid", ["forest", "grassland"]]]:
		var it := EnemyDB.create_custom(str(n[0]))
		var d := Library.load_doc(str(it["id"]))
		d["cr"] = n[1]
		d["type"] = EnemyDB.type_label(str(n[2]))
		d["environments"] = n[3]
		EnemyDB.save_custom(str(it["id"]), d)
	EnemyDB.reset_cache()
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	var sizes := ["max", "min"]
	if OS.get_environment("DMC_SHOT_SIZE") == "min":
		sizes = ["min"]
	var boss: Array = Library.query({"kind": "creature", "text": "Goblin Boss"})
	var cid := str(Campaigns.list_campaigns()[0]["id"])
	for size: String in sizes:
		win.size = Vector2i(UI.s(1100), UI.s(680)) if size == "min" else Vector2i(UI.s(1600), UI.s(980))
		await frames(6)
		App.navigate("people", {"tab": "enemies", "item_id": boss[0]["id"]})
		await snap(size + "_1_people_enemies", 24)
		App.navigate("generators", {"section": "encounter", "campaign_id": cid})
		await frames(4)
		var encs: GenEncounters = null
		for n in get_tree().root.find_children("*", "VBoxContainer", true, false):
			if n is GenEncounters:
				encs = n
		if encs != null:
			encs.generator().generate()
		await snap(size + "_2_gen_encounter", 20)
		App.navigate("generators", {"section": "tables"})
		await frames(4)
		if encs != null:
			encs.tables().call("_roll")
		await snap(size + "_3_gen_tables", 20)
