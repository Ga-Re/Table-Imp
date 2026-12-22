extends Node
## Bestiary merge (December 2026): the bestiary moved into the Compendium's Monster area.
##   * own enemies (library creatures) are listed with the compendium monsters, marked "Own"; source filter "Own entries"
##   * environment and enemy group filters next to CR, type and size
##   * own enemy detail: stat block, Edit (stat block editor, autosave), Duplicate, Delete (asks first), Groups, chips
##   * compendium monster detail: "Copy as own enemy" → shows the own copy; "Show own copy"; no "Open in Enemies"
##   * navigation args: entry_id / compendium_id / ref / item_id / creature_id / group_id / new_enemy
##   * "Add to scene …" path, drag data of a row (dmc_enemy), the encounter dialog's enemy link, pictures of own enemies
##   tools/godot.sh -s res://tools/test.gd -- res://tests/comp_bestiary_test.gd

var failures := 0
var checks := 0

const SRC := "cbt"
const GOB := "cbt:monster:goblin"
const WOLF := "cbt:monster:wolf"
const OGRE := "cbt:monster:ogre"
const ROPE := "cbt:item:rope"


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func _monster(key: String, name: String, cr: String, num: float, type: String, size: String) -> Dictionary:
	return {"id": "%s:monster:%s" % [SRC, key], "type": "monster", "name": name, "summary": "%s %s" % [size, type],
		"tags": ["type:" + type, "size:" + size, "cr:" + cr], "num": num, "body_md": "", "license": "CC-BY-4.0", "url": "",
		"data": {"ac": 13, "hp": 11, "hit_dice": "2d8+2", "cr": cr, "xp": EnemyDB.cr_xp(cr), "size": size, "type": type,
			"abilities": {"str": 12, "dex": 14, "con": 12, "int": 8, "wis": 10, "cha": 8},
			"actions": [{"name": "Bite", "kind": "action", "desc": "*Melee Attack Roll:* +4, reach 5 ft. *Hit:* 5 (1d6 + 2) Piercing damage."}]}}


func _install() -> void:
	var entries := [_monster("goblin", "Goblin", "1/4", 0.25, "humanoid", "small"), _monster("wolf", "Wolf", "1/4", 0.25, "beast", "medium"),
		_monster("ogre", "Ogre", "2", 2.0, "giant", "large"),
		{"id": ROPE, "type": "item", "name": "Rope", "summary": "", "tags": [], "num": 0.0, "data": {}, "body_md": "A rope.", "license": "CC-BY-4.0", "url": ""}]
	var p := App.cache_dir("comp_bestiary_test").path_join(SRC + ".json")
	Store.write_json(p, {"format": 1, "kind": "compendium_source", "manifest": {"id": SRC, "name": "Bestiary Pack", "system": "dnd5e-2024",
		"language": "en", "license": "CC-BY-4.0", "version": "1.0"}, "entries": entries})
	var r: Dictionary = await Compendium.install_package(p)
	check(bool(r.get("ok", false)), "package installed (%s)" % str(r.get("error", "")))


func _picture(name: String, color: Color) -> String:
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(color)
	var p := App.cache_dir("comp_bestiary_test").path_join(name + ".png")
	img.save_png(p)
	return str(Library.import_file(p, {"category": "portrait"}).get("id", ""))


## A custom enemy with a stat block: CR, type, size, environments.
func _own(name: String, cr: String, type: String, size: String, envs: Array) -> String:
	var it := EnemyDB.create_custom(name)
	var id := str(it["id"])
	var doc := EnemyDB.creature_doc("lib:" + id)
	doc["cr"] = cr
	doc["type"] = type
	doc["size"] = size
	doc["environments"] = envs
	EnemyDB.save_custom(id, doc)
	CompEnemies.invalidate()
	return "lib:" + id


func _labels(box: Node) -> Array:
	var out: Array = []
	for b: Node in box.find_children("*", "Button", true, false):
		if not (b as Button).text.is_empty():
			out.append((b as Button).text)
	return out


func run() -> void:
	I18n.setup("en")
	get_tree().root.theme = AppTheme.build()
	await Library.wait_idle()
	await _install()
	EnemyDB.reset_cache()
	CompEnemies.invalidate()
	var orc := _own("Test Orc Boss", "2", "humanoid", "Medium", ["forest"])
	var rat := _own("Test Rat King", "", "beast", "Small", [])
	_t_data(orc, rat)
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	add_child(view)
	await frames(3)
	await _t_list(view, orc, rat)
	await _t_filters(view, orc)
	await _t_navigation(view, orc)
	await _t_detail(view, orc)
	await _t_edit(view, orc)
	await _t_copy_monster(view)
	await _t_new_enemy(view)
	await _t_scene_and_drag(view, orc)
	await _t_pictures(orc)
	await _t_pictures_while_editing(view, orc)
	await _t_encounter_dialog()
	view.queue_free()
	await frames(2)
	print("comp_bestiary_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- data (CompEnemies)

func _t_data(orc: String, rat: String) -> void:
	var r := CompEnemies.row(orc)
	eq([r["id"], r["source"], r["type"], bool(r["own"])], [orc, Compendium.OWN, "monster", true], "own enemy row: id = ref, source own, monster")
	check((r["tags"] as Array).has("type:humanoid") and (r["tags"] as Array).has("size:medium") and (r["tags"] as Array).has("cr:2"), "row tags like the sources': %s" % [r["tags"]])
	eq(float(r["num"]), 2.0, "num = CR")
	var all := CompEnemies.rows()
	check(all.any(func(x: Dictionary) -> bool: return x["id"] == orc) and all.any(func(x: Dictionary) -> bool: return x["id"] == rat), "both own enemies listed")
	eq(CompEnemies.rows("", {"source": SRC}).size(), 0, "a source filter hides own enemies")
	eq(CompEnemies.rows("", {"source": Compendium.OWN}).size(), all.size(), "source 'Own entries' shows them")
	eq(CompEnemies.rows("", {"system": "pf2e"}).size(), 0, "another system hides them")
	eq(CompEnemies.rows("", {"system": "dnd5e-2024"}).size(), all.size(), "a 5E system keeps them")
	eq(CompEnemies.rows("orc boss").map(func(x: Dictionary) -> String: return x["id"]), [orc], "search by name")
	eq(CompEnemies.rows("", {"num_min": 1.0, "num_max": 3.0}).map(func(x: Dictionary) -> String: return x["id"]), [orc], "CR range (no CR never matches)")
	eq(CompEnemies.rows("", {"tags": ["type:beast"]}).map(func(x: Dictionary) -> String: return x["id"]), [rat], "type tag")
	# navigation contract
	eq(CompEnemies.id_from_args({"ref": "lib:a"}), "lib:a", "args: ref lib")
	eq(CompEnemies.id_from_args({"ref": "cmp:" + GOB}), GOB, "args: ref cmp -> entry id")
	eq(CompEnemies.id_from_args({"item_id": "b"}), "lib:b", "args: item_id")
	eq(CompEnemies.id_from_args({"creature_id": "c"}), "lib:c", "args: creature_id")
	eq(CompEnemies.id_from_args({"entry_id": WOLF}), WOLF, "args: entry_id")
	eq(CompEnemies.id_from_args({"compendium_id": OGRE}), OGRE, "args: compendium_id")
	eq(CompEnemies.ids_from_args({"creature_id": "c", "compendium_id": OGRE}), Array(["lib:c", OGRE], TYPE_STRING, "", null), "args: creature first, then the entry")
	eq(CompEnemies.id_from_args({"type": "monster"}), "", "args: none")
	eq([CompEnemies.ref_of(GOB), CompEnemies.ref_of(orc), CompEnemies.list_id("cmp:" + GOB)], ["cmp:" + GOB, orc, GOB], "ref <-> list id")
	# merge keeps the compendium's name order
	var cmp := Compendium.search("", ["monster"], 0, {"source": SRC})
	var merged := CompEnemies.merge(cmp, CompEnemies.rows(), "", false)
	eq(merged.map(func(x: Dictionary) -> String: return x["name"]), ["Goblin", "Ogre", "Test Orc Boss", "Test Rat King", "Wolf"], "merged by name")
	var by_cr := CompEnemies.merge(cmp, CompEnemies.rows(), "", true)
	eq(str(by_cr[0]["id"]), rat, "by CR: the enemy without a CR first")
	eq(str(by_cr[by_cr.size() - 1]["id"]), orc, "by CR: CR 2 last (name after Ogre)")
	# with a search: names starting with it first, in both lists (merged in one walk, as a full sort would)
	var hits := CompEnemies.merge(Compendium.search("o", ["monster"], 0, {"source": SRC}), CompEnemies.rows("o"), "o", false)
	eq(hits.map(func(x: Dictionary) -> String: return x["name"]), ["Ogre", "Goblin", "Test Orc Boss", "Wolf"], "merged with a search: prefix first, then by name")
	var own_first := CompEnemies.merge(Compendium.search("t", ["monster"], 0, {"source": SRC}), CompEnemies.rows("t"), "t", false)
	eq(own_first.map(func(x: Dictionary) -> String: return x["name"]), ["Test Orc Boss", "Test Rat King"], "own enemies starting with the search come first")

# ---------------------------------------------------------------- list

func _t_list(view: Control, orc: String, rat: String) -> void:
	view.call("open", {"type": "monster"})
	await frames(3)
	eq(str(view.get("_type")), "monster", "Monster area shown")
	var ids: Array = view.call("shown_ids")
	check(ids.has(orc) and ids.has(rat) and ids.has(GOB) and ids.has(WOLF) and ids.has(OGRE), "own enemies listed with the compendium monsters: %s" % [ids])
	eq(ids.find(orc) < ids.find(WOLF) and ids.find(OGRE) < ids.find(orc), true, "in name order")
	var tree: Tree = view.get("_tree")
	var it := tree.get_root().get_first_child()
	var own_text := ""
	while it != null:
		if str(it.get_metadata(0)) == orc:
			own_text = it.get_text(1)
		it = it.get_next()
	check(own_text.begins_with("Own"), "own enemy marked 'Own': %s" % own_text)
	var pill: Button = (view.get("_type_buttons") as Dictionary).get("monster")
	check(pill != null and pill.text.ends_with(str(3 + CompEnemies.count())), "the Monster pill counts own enemies: %s" % (pill.text if pill != null else "-"))
	check((view.get("_own_btn") as Button).visible, "+ Own entry for monsters")
	# source filter: the source option offers "Own entries"
	var src_items: Array = []
	for o: Node in (view.get("_system_opt_box") as Node).get_children():
		if o is OptionButton:
			for i in (o as OptionButton).item_count:
				src_items.append((o as OptionButton).get_item_text(i))
	check(src_items.has("Own entries"), "source filter offers 'Own entries': %s" % [src_items])
	view.set("_source", Compendium.OWN)
	view.call("_refresh_list")
	ids = view.call("shown_ids")
	check(ids.has(orc) and not ids.has(GOB), "source 'Own entries': only own enemies: %s" % [ids])
	view.set("_source", SRC)
	view.call("_refresh_list")
	ids = view.call("shown_ids")
	check(not ids.has(orc) and ids.has(GOB), "source of the package: no own enemies")
	view.set("_source", "")
	view.call("_refresh_list")
	# search finds own enemies too
	view.set("_query", "rat king")
	view.call("_refresh_list")
	eq(view.call("shown_ids"), Array([rat], TYPE_STRING, "", null), "search finds the own enemy")
	view.set("_query", "")
	view.call("_refresh_list")
	# CR range filter applies to own enemies
	view.call("_set_f", "cr_min", 1.0)
	ids = view.call("shown_ids")
	check(ids.has(orc) and ids.has(OGRE) and not ids.has(rat) and not ids.has(GOB), "CR from 1: %s" % [ids])
	view.call("_set_f", "cr_min", -1.0)
	view.call("_set_f", "type", "beast")
	ids = view.call("shown_ids")
	check(ids.has(rat) and ids.has(WOLF) and not ids.has(orc), "type filter on own enemies: %s" % [ids])
	(view.get("_filters") as Dictionary).erase("monster")
	view.call("_rebuild_filters")
	view.call("_refresh_list")
	# a library change shows up in the list
	var late := _own("Test Late Kobold", "1/8", "humanoid", "Small", [])
	await frames(3)
	check((view.call("shown_ids") as Array).has(late), "a new library creature appears in the list")

# ---------------------------------------------------------------- environment + group filters

func _t_filters(view: Control, orc: String) -> void:
	view.call("open", {"type": "monster"})
	await frames(2)
	var row: Node = view.get("_filter_row")
	check(row.find_child("EnvFilter", true, false) != null, "environment filter in the Monster filter row")
	view.call("_set_f", "env", "forest")
	var ids: Array = view.call("shown_ids")
	eq(ids, Array([orc], TYPE_STRING, "", null), "environment filter: the forest enemy")
	EnemyDB.set_field("cmp:" + GOB, "environments", ["forest", "hill"])
	view.call("_refresh_list")
	ids = view.call("shown_ids")
	check(ids.has(GOB) and ids.has(orc) and not ids.has(WOLF), "a compendium monster's environments count: %s" % [ids])
	view.call("_set_f", "env", "")
	# groups
	var g := CompEnemyUi.add_to_group(orc, "Raiders")
	check(not g.is_empty() and EnemyDB.groups_of(orc).has(str(g["id"])), "enemy put into a new group")
	EnemyDB.set_in_group(str(g["id"]), "cmp:" + WOLF, true)
	view.call("open", {"group_id": str(g["id"])})
	await frames(3)
	ids = view.call("shown_ids")
	eq(ids, Array([orc, WOLF], TYPE_STRING, "", null), "group link filters the Monster list to the group")
	var gopt := row.find_child("GroupFilter", true, false) as OptionButton
	check(gopt != null and gopt.visible and str(UI.option_value(gopt)) == str(g["id"]), "the group filter shows the group")
	view.call("_set_f", "group", "")
	check((view.call("shown_ids") as Array).size() > 2, "group filter off")
	EnemyDB.delete_group(str(g["id"]))
	view.call("_rebuild_filters")
	check(str((view.get("_filters") as Dictionary).get("monster", {}).get("group", "")) == "", "a deleted group leaves the filter")

# ---------------------------------------------------------------- navigation args

func _t_navigation(view: Control, orc: String) -> void:
	var item := EnemyDB.ref_id(orc)
	view.call("open", {"ref": orc})
	await frames(3)
	eq(view.call("selected_id"), orc, "{ref: lib:…} selects the own enemy")
	eq((view.get("_title") as Label).text, "Test Orc Boss", "… and shows it")
	view.call("open", {"ref": "cmp:" + OGRE})
	await frames(3)
	eq(view.call("selected_id"), OGRE, "{ref: cmp:…} selects the monster")
	view.call("open", {"item_id": item})
	await frames(3)
	eq(view.call("selected_id"), orc, "{item_id}")
	view.call("open", {"compendium_id": WOLF})
	await frames(3)
	eq(view.call("selected_id"), WOLF, "{compendium_id}")
	view.call("open", {"creature_id": item, "compendium_id": OGRE})
	await frames(3)
	eq(view.call("selected_id"), orc, "{creature_id, compendium_id}: the own enemy first")
	view.call("open", {"creature_id": "gone", "compendium_id": OGRE})
	await frames(3)
	eq(view.call("selected_id"), OGRE, "{creature_id (gone), compendium_id}: falls back to the monster")
	view.call("open", {"entry_id": GOB})
	await frames(3)
	eq(view.call("selected_id"), GOB, "{entry_id}")
	# a hidden entry clears the filters that hide it
	view.call("_set_f", "cr_min", 5.0)
	view.call("open", {"ref": orc})
	await frames(3)
	check((view.call("shown_ids") as Array).has(orc), "navigating to a filtered-out enemy clears the filters")

# ---------------------------------------------------------------- detail

func _t_detail(view: Control, orc: String) -> void:
	view.call("open", {"ref": orc})
	await frames(3)
	var labels := _labels(view.get("_actions"))
	for want: String in ["Edit", "Duplicate", "Add to scene …", "Groups", "Delete"]:
		check(labels.has(want), "own enemy action '%s': %s" % [want, labels])
	var head: Node = view.get("_stat_head")
	check(head.get_node_or_null("StatBlock") is StatBlockD, "own enemy stat block (layout D)")
	var chips: Node = (view.get("_enemy_box") as Node).find_child("EnemyChips", true, false)
	check(chips != null and _labels(chips).has("Forest"), "environment chips of the own enemy")
	eq((view.get("_art_bar") as CompArtBar).entry_id, orc, "picture row of the own enemy")
	# a compendium monster
	view.call("open", {"entry_id": GOB})
	await frames(3)
	labels = _labels(view.get("_actions"))
	check(labels.has("Copy as own enemy") and labels.has("Add to scene …") and labels.has("Groups"), "monster actions: %s" % [labels])
	check(not labels.has("Open in Enemies") and not labels.has("Add to library as enemy"), "no 'Open in Enemies' any more: %s" % [labels])
	check((view.get("_enemy_box") as Node).find_child("Environments", true, false) != null, "the monster's environment chooser")
	check((view.get("_stat_head") as Node).get_node_or_null("StatBlock") != null, "monster stat block")
	# a non-monster has none of it
	view.call("open", {"entry_id": ROPE})
	await frames(3)
	check(not (view.get("_enemy_box") as Control).visible, "no enemy extras on an item")
	eq(view.call("drag_data_for", ROPE), null, "an item does not drag as an enemy")

# ---------------------------------------------------------------- edit / duplicate / delete

func _t_edit(view: Control, orc: String) -> void:
	view.call("open", {"ref": orc})
	await frames(3)
	view.call("_edit_enemy", orc)
	await frames(2)
	eq(view.call("editing_ref"), orc, "Edit opens the stat block editor")
	var form: EnemyForm = view.get("_form")
	check(form != null and (view.get("_stat_head") as Node).get_node_or_null("EnemyForm") == form, "editor in the stat block's place")
	check(_labels(view.get("_actions")).has("Done"), "'Done' while editing")
	var d := form.get_doc()
	d["name"] = "Test Orc Warlord"
	d["cr"] = "5"
	form.load_doc(d)
	form.changed_doc.emit()
	view.call("flush")
	var rec := EnemyDB.record(orc)
	eq([rec["name"], rec["cr"]], ["Test Orc Warlord", "5"], "edits are saved")
	await frames(3)
	eq(view.call("editing_ref"), orc, "the editor stays open while the list follows the save")
	var tree: Tree = view.get("_tree")
	var names: Array = []
	var it := tree.get_root().get_first_child()
	while it != null:
		names.append(it.get_text(0))
		it = it.get_next()
	check(names.has("Test Orc Warlord"), "the list shows the new name")
	view.call("_finish_edit")
	await frames(1)
	eq(view.call("editing_ref"), "", "Done closes the editor")
	eq((view.get("_title") as Label).text, "Test Orc Warlord", "the stat block shows the change")
	# duplicate
	view.call("_duplicate_enemy", orc)
	await frames(3)
	var dup := str(view.call("selected_id"))
	check(dup.begins_with("lib:") and dup != orc, "Duplicate selects the copy: %s" % dup)
	eq(view.call("editing_ref"), dup, "… with its editor open")
	eq(str(EnemyDB.record(dup).get("name", "")), "Test Orc Warlord (copy)", "copy name")
	check((view.call("shown_ids") as Array).has(dup), "the copy is listed")
	# delete asks first
	view.call("delete_enemy", dup)
	var dlg: ConfirmationDialog = null
	for n: Node in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
		if (n as ConfirmationDialog).dialog_text.contains("Test Orc Warlord (copy)"):
			dlg = n
	check(dlg != null and not EnemyDB.record(dup).is_empty(), "Delete asks first")
	if dlg != null:
		dlg.confirmed.emit()
	await frames(3)
	check(EnemyDB.record(dup).is_empty() and not (view.call("shown_ids") as Array).has(dup), "the copy is deleted and gone from the list")
	eq(view.call("selected_id"), "", "nothing selected after deleting")
	view.call("delete_enemy", GOB, false)
	check(not Compendium.get_row(GOB).is_empty(), "a compendium monster cannot be deleted")

# ---------------------------------------------------------------- copy a monster as own enemy

func _t_copy_monster(view: Control) -> void:
	var red := _picture("ogre", Color.RED)
	CompArt.set_art(OGRE, {"portrait_asset": red})
	EnemyDB.set_field("cmp:" + OGRE, "environments", ["mountain"])
	view.call("open", {"entry_id": OGRE})
	await frames(3)
	view.call("_add_to_library", OGRE)
	await frames(3)
	var sel := str(view.call("selected_id"))
	check(sel.begins_with("lib:"), "'Copy as own enemy' shows the own copy: %s" % sel)
	eq(Compendium.library_item_for(OGRE), EnemyDB.ref_id(sel), "the copy knows its monster")
	var doc := EnemyDB.creature_doc(sel)
	eq([str(doc.get("portrait_asset", "")), doc.get("environments", [])], [red, ["mountain"]], "picture and environments came along")
	view.call("open", {"entry_id": OGRE})
	await frames(3)
	var labels := _labels(view.get("_actions"))
	check(labels.has("Show own copy") and not labels.has("Copy as own enemy"), "monster with a copy: 'Show own copy': %s" % [labels])
	view.call("_add_to_library", OGRE)
	await frames(2)
	eq(view.call("selected_id"), sel, "copying again shows the same copy (no second one)")

# ---------------------------------------------------------------- new enemy

func _t_new_enemy(view: Control) -> void:
	var before := CompEnemies.count()
	view.call("open", {"new_enemy": true})
	await frames(3)
	eq(CompEnemies.count(), before + 1, "{new_enemy: true} creates an own enemy")
	var sel := str(view.call("selected_id"))
	check(sel.begins_with("lib:") and str(view.call("editing_ref")) == sel, "… shown with its editor open")
	check((view.call("shown_ids") as Array).has(sel), "… and listed")
	view.call("open", {"type": "monster"})
	await frames(2)
	(view.get("_own_btn") as Button).pressed.emit()
	await frames(3)
	eq(CompEnemies.count(), before + 2, "+ Own entry in the Monster area creates an own enemy here (no navigation)")
	check(str(view.call("editing_ref")) == str(view.call("selected_id")), "… with its editor open")
	view.call("flush")

# ---------------------------------------------------------------- add to scene + drag

func _t_scene_and_drag(view: Control, orc: String) -> void:
	var c := Campaigns.create_campaign("Bestiary Campaign")
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Ambush")
	var e := CompEnemies.add_to_scene_doc(orc, Campaigns.find_scene(str(sc["id"])))
	var e2 := CompEnemies.add_to_scene_doc("cmp:" + WOLF, Campaigns.find_scene(str(sc["id"])))
	var saved := Campaigns.find_scene(str(sc["id"]))
	var enc: Array = saved.get("encounter", [])
	eq(enc.size(), 2, "Add to scene appends encounter entries")
	if enc.size() == 2:
		eq([str(enc[0]["creature_id"]), str(enc[1]["compendium_id"]), str(enc[1]["name"])], [EnemyDB.ref_id(orc), WOLF, "Wolf"], "… of the own enemy and the monster")
	check(not e.is_empty() and not e2.is_empty(), "entries returned")
	check(CompEnemies.add_to_scene_doc("lib:gone", saved).is_empty(), "an unknown enemy adds nothing")
	# the scene chooser opens from the view
	var n := get_tree().root.find_children("*", "AcceptDialog", true, false).size()
	view.call("add_to_scene", orc)
	await frames(1)
	check(get_tree().root.find_children("*", "AcceptDialog", true, false).size() > n, "'Add to scene …' opens the scene chooser")
	for d: Node in get_tree().root.find_children("*", "AcceptDialog", true, false):
		d.queue_free()
	# drag data: what the bestiary dragged (scene encounter, Play, scene editor)
	var dd: Variant = view.call("drag_data_for", orc)
	check(dd is Dictionary and str(dd["type"]) == "dmc_enemy" and str(dd["ref"]) == orc and str(dd["creature_id"]) == EnemyDB.ref_id(orc), "own enemy drags as dmc_enemy: %s" % [dd])
	var dm: Variant = view.call("drag_data_for", WOLF)
	check(dm is Dictionary and str(dm["ref"]) == "cmp:" + WOLF and str(dm["compendium_id"]) == WOLF and str(dm["name"]) == "Wolf", "monster drags as dmc_enemy: %s" % [dm])
	check(SceneDetailPanel.can_drop_enemy(dd) and SceneDetailPanel.can_drop_enemy(dm), "a scene's encounter card accepts both")
	eq(dd, EnemyDB.drag_data(EnemyDB.record(orc)), "same drag data as the bestiary's")

# ---------------------------------------------------------------- pictures of own enemies

func _t_pictures(orc: String) -> void:
	var blue := _picture("blue", Color.BLUE)
	var bar := CompArtBar.new()
	add_child(bar)
	bar.show_entry(orc, "")
	check(bar.visible and bar.ctl.has("Well_portrait_asset") and bar.ctl.has("Well_token_asset"), "own enemy: portrait and token picture wells")
	bar.assign("portrait_asset", blue)
	eq(str(EnemyDB.record(orc)["portrait_asset"]), blue, "a portrait is saved with the own enemy")
	check((bar.ctl["Area_portrait_asset"] as Control).visible and (bar.ctl["Area_crop"] as Control).visible, "portrait shown, the token as its crop")
	bar.save_crop({"x": 0.3, "y": 0.4, "zoom": 2.0})
	eq(EnemyDB.record(orc)["token_crop"], {"x": 0.3, "y": 0.4, "zoom": 2.0}, "token crop saved with the own enemy")
	bar.assign("token_asset", blue)
	check(not (bar.ctl["Area_crop"] as Control).visible, "a token picture replaces the crop")
	bar.remove_picture("token_asset")
	bar.remove_picture("portrait_asset")
	eq(str(EnemyDB.record(orc)["portrait_asset"]), "", "portrait removed")
	# a compendium monster's crop goes with the record of its portrait
	CompArt.set_art(WOLF, {"portrait_asset": blue}, "", true)
	bar.show_entry(WOLF, "")
	check((bar.ctl["Area_crop"] as Control).visible, "monster: crop shown")
	bar.save_crop({"x": 0.6, "y": 0.5, "zoom": 1.5})
	eq(CompArt.art(WOLF, "-")["token_crop"], {"x": 0.6, "y": 0.5, "zoom": 1.5}, "monster crop stored with its (name) portrait record")
	bar.queue_free()
	await frames(1)

## The picture row stays next to the stat block editor: pictures set there survive the editor's autosave.
func _t_pictures_while_editing(view: Control, orc: String) -> void:
	var red := _picture("red", Color.RED)
	view.call("open", {"ref": orc})
	await frames(3)
	view.call("_edit_enemy", orc)
	await frames(2)
	var bar := view.get("_art_bar") as CompArtBar
	check(str(view.call("editing_ref")) == orc and bar != null and bar.entry_id == orc and bar.add_row.is_visible_in_tree(), "the picture row is there while editing")
	var form: EnemyForm = view.get("_form")
	bar.assign("portrait_asset", red)
	bar.save_crop({"x": 0.2, "y": 0.3, "zoom": 1.5})
	var d := form.get_doc()
	d["languages"] = "Orc, Goblin"
	form.load_doc(d)
	form.changed_doc.emit()
	view.call("flush")
	var rec := EnemyDB.record(orc)
	eq(str(rec["portrait_asset"]), red, "a portrait chosen while editing survives the autosave")
	eq(rec["token_crop"], {"x": 0.2, "y": 0.3, "zoom": 1.5}, "…and the token crop")
	eq(str(EnemyDB.creature_doc(orc).get("languages", "")), "Orc, Goblin", "…while the stat block edit is saved")
	bar.remove_picture("portrait_asset")
	d = form.get_doc()
	d["languages"] = "Orc"
	form.load_doc(d)
	form.changed_doc.emit()
	view.call("flush")
	eq(str(EnemyDB.record(orc)["portrait_asset"]), "", "a picture removed while editing stays removed")
	view.call("_finish_edit")
	await frames(1)

# ---------------------------------------------------------------- encounter dialog link

func _t_encounter_dialog() -> void:
	var got := {"view": "", "args": {}}
	var cb := func(view: String, args: Dictionary) -> void:
		got["view"] = view
		got["args"] = args
	App.navigate_requested.connect(cb)
	var dlg := EncounterDialog.open(self, {"party_level": 1, "party_size": 4}, Callable())
	var panel: EncounterPanel = null
	for n: Node in dlg.find_children("*", "", true, false):
		if n is EncounterPanel:
			panel = n
	check(panel != null, "encounter dialog has its panel")
	if panel != null:
		panel.enemy_activated.emit("cmp:" + GOB)
	eq([got["view"], got["args"]], ["compendium", {"type": "monster", "ref": "cmp:" + GOB}], "an enemy in the encounter dialog opens in the Compendium")
	App.navigate_requested.disconnect(cb)
	if is_instance_valid(dlg):
		dlg.queue_free()
	await frames(1)
