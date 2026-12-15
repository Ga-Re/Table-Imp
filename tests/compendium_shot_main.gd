extends Node
## Screenshot driver for the compendium view with a REAL synced SRD 5.2 cache (run
## tests/compendium_shot_sync.gd once into the same workspace first):
##
##   DMC_WORKSPACE=/tmp/dmc-comp-ws tools/shot.sh compendium /tmp/dmc-shots-compendium/zz.png 5 '{}' res://tests/compendium_shot_main.gd
##
## DMC_SHOT_STEPS=spell,monster limits the run to some groups (default: all). Steps are saved to
## /tmp/dmc-shots-compendium/<step>.png. Also clicks through the main flows (favorites, search,
## filters, library hand-over) and prints "DRIVER FAIL: ..." lines for logic errors.

## Output folder: DMC_SHOT_OUT (default /tmp/dmc-shots-i18n-compendium). The language follows the
## workspace settings ({"language": "de"} in <DMC_WORKSPACE>/settings.json for German).
var OUT := OS.get_environment("DMC_SHOT_OUT") if not OS.get_environment("DMC_SHOT_OUT").is_empty() else "/tmp/dmc-shots-i18n-compendium"
const SRC := "open5e-srd-2024"

var v: Control
var steps: PackedStringArray


func view(id: String) -> Control:
	for c in get_tree().root.get_children():
		var views: Variant = c.get("_views")
		if views is Dictionary and (views as Dictionary).has(id):
			return views[id]
	return null


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func shot(step: String, wait: int = 8) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false      # another view may have switched it back on: no redraw, no frame_post_draw
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(OUT)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT.path_join(step + ".png"))
		print("SHOT step ", step)


func want(group: String) -> bool:
	return steps.is_empty() or steps.has(group)


func expect(cond: bool, msg: String) -> void:
	if not cond:
		print("DRIVER FAIL: " + msg)


func find_id(type: String, name: String) -> String:
	for r in Compendium.search(name, [type], 50):
		if str(r["name"]) == name:
			return str(r["id"])
	print("DRIVER FAIL: entry not found: %s %s" % [type, name])
	return ""


func open_entry(type: String, name: String) -> String:
	var id := find_id(type, name)
	v.call("open", {"entry_id": id})
	await frames(4)
	return id


func scroll_text(frac: float) -> void:
	var sc: ScrollContainer = v.get("_detail_scroll")
	await frames(4)
	var bar := sc.get_v_scroll_bar()
	sc.scroll_vertical = int((bar.max_value - bar.page) * frac)


func tab(type: String) -> void:
	((v.get("_type_buttons") as Dictionary)[type] as Button).button_pressed = true      # like a click
	await frames(3)


func search(text: String) -> void:
	var e: LineEdit = v.get("_search")
	e.text = text
	e.text_submitted.emit(text)
	await frames(3)


## Presses the first Button below `root` whose text matches.
func press(root: Node, text: String) -> bool:
	for b in root.find_children("*", "Button", true, false):
		if (b as Button).text == text and (b as Button).is_visible_in_tree():
			(b as Button).pressed.emit()
			return true
	print("DRIVER FAIL: button not found: " + text)
	return false


func run() -> void:
	var env := OS.get_environment("DMC_SHOT_STEPS")
	steps = env.split(",", false) if not env.is_empty() else PackedStringArray()
	v = view("compendium")
	if Compendium.count() < 1500:
		print("DRIVER FAIL: workspace has no synced SRD cache – run tests/compendium_shot_sync.gd first")
		return
	for id in Compendium.favorites():
		Compendium.set_favorite(id, false)
	await frames(6)

	if want("all"):
		await shot("10_browse_all")
		await search("dragon")
		await shot("11_search_dragon")
		await search("doesnotexist")
		await shot("12_search_no_hits")
		await search("")

	if want("spell"):
		await open_entry("spell", "Fireball")
		await shot("20_spell_fireball")
		await open_entry("spell", "Wish")
		await shot("21_spell_wish")
		v.call("_set_f", "level", "3")
		v.call("_set_f", "concentration", true)
		v.call("_rebuild_filters")
		await shot("22_spell_filters")
		expect(press(v.get("_filter_row"), tr("Reset filters")), "reset filters")
		await frames(3)

	if want("monster"):
		await open_entry("monster", "Adult Red Dragon")
		await shot("30_monster_dragon_top")
		await scroll_text(0.5)
		await shot("31_monster_dragon_mid")
		await scroll_text(1.0)
		await shot("32_monster_dragon_end")
		await open_entry("monster", "Lich")
		await shot("33_monster_lich")
		await scroll_text(1.0)
		await shot("34_monster_lich_end")
		await open_entry("monster", "Goblin Warrior")
		await shot("35_monster_goblin")
		v.call("_set_f", "cr_min", 5.0)
		v.call("_set_f", "cr_max", 10.0)
		v.call("_set_f", "type", "undead")
		v.set("_sort_num", true)
		v.call("_rebuild_filters")
		v.call("_refresh_list")
		await shot("36_monster_filters")
		expect(press(v.get("_filter_row"), tr("Reset filters")), "reset filters")

	if want("pages"):
		await open_entry("class", "Wizard")
		await shot("40_class_wizard")
		await scroll_text(0.12)
		await shot("41_class_wizard_table")
		await open_entry("subclass", "Champion")
		await shot("42_subclass")
		await open_entry("species", "Dragonborn")
		await shot("43_species")
		await open_entry("feat", "Alert")
		await shot("44_feat")
		await open_entry("background", "Acolyte")
		await shot("45_background")
		await open_entry("rule", "Travel")
		await shot("46_rule_table")
		await tab("rule")
		await open_entry("condition", "Exhaustion")
		await shot("47_condition")
		await open_entry("item", "Longsword")
		await shot("48_item")
		await open_entry("magic_item", "Staff of Power")
		await shot("49_magic_item")
		v.call("_set_f", "rarity", "legendary")
		v.call("_rebuild_filters")
		await shot("49b_magic_item_filter")
		expect(press(v.get("_filter_row"), tr("Reset filters")), "reset filters")

	if want("fav"):
		for n: Array in [["spell", "Fireball"], ["monster", "Lich"], ["monster", "Adult Red Dragon"], ["rule", "Cover"], ["magic_item", "Bag of Holding"]]:
			Compendium.set_favorite(find_id(n[0], n[1]), true)
		await open_entry("monster", "Lich")
		await tab("")
		var chip: Button = v.get("_fav_chip")
		chip.button_pressed = true
		await shot("50_favorites")
		v.call("_toggle_favorite")          # un-favorite the selected Lich while filtered
		await shot("51_favorites_removed")
		expect(Compendium.favorites().size() == 4, "favorite toggle: %d" % Compendium.favorites().size())
		chip.button_pressed = false
		await frames(3)

	if want("library"):
		var lib: Node = get_node("/root/Library")
		for it: Dictionary in lib.call("query", {"kind": "creature"}):
			if (it.get("tags", []) as Array).has(I18n.t("compendium##tag")):
				lib.call("delete_item", it["id"])
		var id := await open_entry("monster", "Adult Red Dragon")
		expect(press(v.get("_actions"), tr("Add to library as enemy")), "library button")
		await shot("60_monster_in_library")
		var lib_id := str((v.get("_lib_items") as Dictionary).get(id, ""))
		var item: Dictionary = lib.call("get_item", lib_id)
		expect(not item.is_empty(), "library item created")
		if not item.is_empty():
			var doc: Dictionary = lib.call("load_doc", lib_id)
			print("LIB item: kind=%s name=%s tags=%s source=%s" % [item.get("kind"), item.get("name"), item.get("tags"), item.get("source")])
			print("LIB meta: ", item.get("meta"))
			print("LIB doc: ", JSON.stringify(doc).left(2600))
			expect(str(item.get("kind")) == "creature", "kind creature")
			expect(int(doc.get("hp", 0)) > 200 and int(doc.get("ac", 0)) == 19, "hp/ac")
			expect(str(doc.get("compendium_id", "")) == id, "compendium_id")
			expect(not (doc.get("actions", []) as Array).is_empty(), "actions")
		expect(press(v.get("_actions"), tr("Open in library")), "open in library")
		await shot("61_library_detail", 30)
		App.navigate("compendium", {})
		await frames(4)

	if want("sources"):
		v.call("open", {"tab": "sources"})
		await shot("70_sources_installed")
		for key in ["license", "license_ogl", "custom"]:
			if v.has_method("_shot_dialog_content"):
				var c: Control = v.call("_shot_dialog_content", key)
				var holder := UI.panel(UI.margin(c, 16), "Card")
				holder.position = UI.sv(280, 40)
				v.add_child(holder)
				await shot("71_dialog_" + key)
				holder.queue_free()
		v.call("_toggle_sources")
		await frames(3)

	if want("narrow"):
		await open_entry("monster", "Lich")
		get_window().size = Vector2i(UI.s(1024), UI.s(680))
		await shot("80_narrow_monster", 12)
		await open_entry("spell", "Fireball")
		await shot("81_narrow_spell")
		v.call("open", {"tab": "sources"})
		await shot("82_narrow_sources")
	print("DRIVER main done")
