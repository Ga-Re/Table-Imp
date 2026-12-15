extends Node
## Screenshot driver for gengap-fix (wave 8). One windowed run saves several PNGs into $GG_OUT (default
## /tmp/dmc-shots-w8-gengap-fix/en/), with the SRD 5.2 (Open5e) magic item names installed as a compendium source
## (fixture tests/gengapfix_open5e_srd2024_magic_items.json):
##   GG_OUT=/tmp/dmc-shots-w8-gengap-fix/en/ tools/shot.sh people /tmp/dmc-shots-w8-gengap-fix/en/last.png 2 '{}' res://tests/gengapfix_shot.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.
## Shots: 1 NPCs after "Add to scene" of a generated NPC (no convert banner, list scrolled to it, tag),
##        2 treasure hoard from the compendium (weapon / armour variants), 3 item names editor (German only),
##        4 loot hoard "Goblin ×4, Hobgoblin Captain" seed 21 from the compendium (no repeats, SRD values),
##        5 magic shop from the compendium

const FIXTURE := "res://tests/gengapfix_open5e_srd2024_magic_items.json"
const SRC := "open5e-srd-2024-fixture"
var OUT := "/tmp/dmc-shots-w8-gengap-fix/en/"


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


func _overlay(view: Control, content: Control, w: float, h: float) -> PanelContainer:
	var host := PanelContainer.new()
	host.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 10, Color(AppTheme.ACCENT, 0.6), 1, 16, 16))
	host.custom_minimum_size = UI.sv(w, h)
	host.size = host.custom_minimum_size
	host.position = (view.size - host.custom_minimum_size) / 2.0
	host.add_child(content)
	view.add_child(host)
	return host


func _install_source() -> void:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	var items: Array = (d as Dictionary).get("items", [])
	var rank := {"common": 1, "uncommon": 2, "rare": 3, "very rare": 4, "legendary": 5, "artifact": 6}
	var root := App.ws("compendium")
	var cache := root.path_join("cache").path_join(SRC)
	Store.ensure_dir(cache)
	Store.ensure_dir(root.path_join("sources"))
	var rows: Array = []
	for i in items.size():
		var it: Array = items[i]
		rows.append(["%s-%d" % [SRC, i], "magic_item", str(it[0]), "", ["category:" + str(it[1]), "rarity:" + str(it[2])], float(rank.get(str(it[2]), 0)), 0])
	Store.write_json(cache.path_join("index.json"), {"v": Compendium.SCHEMA_VERSION, "source": SRC, "rows": rows})
	Store.write_json(cache.path_join("meta.json"), {"schema_version": Compendium.SCHEMA_VERSION, "count": 0, "lang": I18n.language})
	Store.write_json(root.path_join("sources").path_join(SRC + ".json"), {"id": SRC, "name": "SRD 5.2 (Open5e)", "system": "dnd5e-2024",
		"license": "CC-BY-4.0", "attribution": "This work includes material from the System Reference Document 5.2.1 (“SRD 5.2.1”) by Wizards of the Coast LLC, available at https://www.dndbeyond.com/srd. The SRD 5.2.1 is licensed under the Creative Commons Attribution 4.0 International License.",
		"type": "open5e_v2", "enabled": true, "collections": []})
	Compendium.reload()


## A hoard seed whose magic items include per-weapon / per-armour spellings (the review's examples).
func _variant_hoard_seed(tier: String) -> int:
	for s in range(1, 400):
		var r := GenEngine.treasure({"mode": "hoard", "tier": tier}, s)
		var rows: Array = (GenEngine.get_field(r, "magic").get("data", {}) as Dictionary).get("rows", [])
		var hits := 0
		for it: Dictionary in rows:
			var en := str(it.get("name_en", ""))
			if en.contains("(") or en.contains(" of ") or en.begins_with("Vicious") or en.begins_with("Flame Tongue"):
				hits += 1
		if rows.size() >= 3 and hits >= 3:
			return s
	return 5


func run() -> void:
	if not OS.get_environment("GG_OUT").is_empty():
		OUT = OS.get_environment("GG_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var de := I18n.language == "de"
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	await frames(10)
	_install_source()
	# ---- seed: a campaign with a scene, 30 NPCs
	var camp := Campaigns.create_campaign("Die Glocken von Aschenfurt" if de else "The Bells of Ashford")  # i18n-ok
	var cid := str(camp["id"])
	var sess := Campaigns.create_session(cid, "Sitzung 3" if de else "Session 3")  # i18n-ok
	var scene := Campaigns.create_scene(cid, str(sess["id"]), "Marktplatz" if de else "Market square")  # i18n-ok
	for i in 30:
		NpcStore.create("%s %02d" % ["Statist" if de else "Extra", i], {"occupation": "Händler" if de else "Trader", "campaign_ids": [cid]})  # i18n-ok
	# ---- 1 Add to scene of a generated NPC (the Play / Generators path) → NPC entity, list scrolled to it
	var g := GenEngine.npc({"species": "human", "gender": "f"}, 4242)
	var note := GenEngine.add_to_scene(g, scene)
	App.navigate("people", {"npc_id": str(note.get("npc_id", ""))})
	await frames(8)
	await snap("1_npc_added_to_scene")
	# ---- 2 treasure hoard from the compendium
	App.navigate("generators", {"tab": "treasure"})
	await frames(8)
	var gv := _view("res://gen/gen_view.gd")
	gv.call("_set_result", "treasure", GenEngine.treasure({"mode": "hoard", "tier": "t3"}, _variant_hoard_seed("t3")), true)
	await snap("2_treasure_compendium")
	# ---- 3 item names editor (German)
	if de:
		var ed := GenItemNames.new()
		var host := _overlay(gv, ed, 640, 520)
		await frames(4)
		var search: LineEdit = ed.get("_search")
		search.text = "Langschwert"  # i18n-ok
		ed.call("_fill")
		await snap("3_item_names_compendium")
		host.queue_free()
	# ---- 4 loot hoard of the review (seed 21)
	App.navigate("generators", {"section": "encounter", "campaign_id": cid})   # enemiestab (wave 9)
	await frames(8)
	var ev := _view("res://gen/gen_view.gd")
	var loot := GenLoot.new()
	var host2 := _overlay(ev, loot, 600, 520)
	var groups := [{"name": "Goblin", "cr": "1/4", "count": 4}, {"name": "Hobgoblin Captain", "cr": "3", "count": 1}]
	loot.setup(groups, {"mode": "hoard", "campaign_id": cid})
	loot.call("_show", GenEngine.treasure({"groups": groups, "mode": "hoard"}, 21))
	await snap("4_loot_compendium")
	host2.queue_free()
	# ---- 5 magic shop from the compendium
	App.navigate("generators", {"tab": "shop"})
	await frames(6)
	gv.call("_set_result", "shop", GenEngine.shop({"kind": "magic", "settlement": "city"}, 12), true)
	await snap("5_magic_shop_compendium")
	Compendium.remove_source(SRC)
