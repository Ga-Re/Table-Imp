extends Node
## Wave 5 screenshot driver (notes / people / compendium at the MINIMUM window size 1100x680):
##   DMC_SHOT_OUT=/tmp/dmc-shots-w5-notes/en/ tools/shot.sh notes /tmp/dmc-shots-w5-notes/en/zz.png 2 '{}' res://tests/notes_w5_shot.gd
## German: put {"language":"de"} into <dir>/settings.json and run with DMC_WORKSPACE=<dir>.
## Prints "DRIVER FAIL: …" for logic problems and "MINSIZE <view> <min width> / <available>".

var OUT := OS.get_environment("DMC_SHOT_OUT") if not OS.get_environment("DMC_SHOT_OUT").is_empty() else "/tmp/dmc-shots-w5-notes/"
var _comp: Node


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 12) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(OUT)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func view(id: String) -> Control:
	for c in get_tree().root.get_children():
		var views: Variant = c.get("_views")
		if views is Dictionary and (views as Dictionary).has(id):
			return views[id]
	return null


func minsize(id: String) -> void:
	var v := view(id)
	if v == null:
		print("DRIVER FAIL: no view ", id)
		return
	var ms := v.get_combined_minimum_size()
	for c in v.get_children():
		if c is Control and (c as Control).visible:
			ms = ms.max((c as Control).get_combined_minimum_size())
	print("MINSIZE %s %s / %s" % [id, ms, v.size])
	if ms.x > v.size.x + 1 or ms.y > v.size.y + 1:
		print("DRIVER FAIL: %s does not fit: min %s > %s" % [id, ms, v.size])


func run() -> void:
	var seed: Dictionary = (load("res://tests/campaign_shot_seed.gd") as GDScript).call("seed_all")
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	await frames(10)

	# ---- notes: wiki-link query (match + no match)
	App.navigate("notes", {"query": "NSC: Schiefzahn"})
	await frames(8)
	var nv := view("notes")
	if str((nv.get("_current") as Dictionary).get("title", "")) != "NSC: Schiefzahn":
		print("DRIVER FAIL: notes query did not open the note")
	minsize("notes")
	await snap("n1_notes_query_match")
	App.navigate("notes", {"query": "Grauenfels#Geschichte"})
	await snap("n2_notes_query_search")

	# ---- people
	var chars: Array = Campaigns.list_characters()
	App.navigate("people", {"character_id": str(chars[0]["id"]) if not chars.is_empty() else ""})
	await frames(10)
	minsize("people")
	await snap("p1_people_characters", 20)
	view("people").call("open", {"tab": "players"})
	await snap("p2_people_players", 20)

	# ---- compendium with offline fixture data
	_comp = (load("res://tests/compendium_test.gd") as GDScript).new()
	add_child(_comp)
	_comp.set("fx", JSON.parse_string(FileAccess.get_file_as_string("res://tests/compendium_fixtures.json")))
	Compendium.retry_base_sec = 0.0
	Compendium.set_fetcher(Callable(_comp, "_fake_fetch"))
	Compendium.add_source(_comp.call("_manifest"))
	Compendium.sync("t-srd")
	await Compendium.sync_finished
	Compendium.set_fetcher(Callable())
	App.navigate("compendium", {"entry_id": "t-srd:monster:srd-2024_goblin-boss"})
	await frames(10)
	minsize("compendium")
	await snap("c1_compendium_monster", 20)
	var item := Compendium.add_to_library("t-srd:monster:srd-2024_goblin-boss")
	if Library != null and item.is_empty():
		print("DRIVER FAIL: add_to_library returned nothing")
	view("compendium").call("_show_entry", "t-srd:monster:srd-2024_goblin-boss")
	await snap("c2_compendium_monster_in_library", 12)
	print("DRIVER DONE")
