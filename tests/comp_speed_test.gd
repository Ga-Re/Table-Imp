extends Node
## The faster Compendium shows the same as before (December 2026): pictures assigned in one go, the bulk import in the
## background with Cancel, links that keep the list, the list after changes of own enemies, pictures only for the rows in
## sight, "Used in the wiki" after the entry, the item names after an edit.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/comp_speed_test.gd

const N := 400

var failures := 0
var view: Control
var _signals := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a).left(300), str(b).left(300)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _id(i: int) -> String:
	return "cspd:%s:e%04d" % ["monster" if i % 2 == 0 else "spell", i]


func _install() -> void:
	var entries: Array = []
	for i in N:
		entries.append({"id": _id(i), "type": "monster" if i % 2 == 0 else "spell", "name": "Entry %04d" % i, "summary": "s", "tags": [], "num": 1.0,
			"data": {"ac": 13, "hp": 11, "cr": "1"} if i % 2 == 0 else {}, "body_md": "Text", "license": "CC", "url": ""})
	var p := App.cache_dir("comp_speed_test").path_join("cspd.json")
	Store.write_json(p, {"format": 1, "kind": "compendium_source", "manifest": {"id": "cspd", "name": "Speed", "system": "dnd5e-2024", "language": "en",
		"license": "CC", "version": "1.0"}, "entries": entries})
	view.call("_install_picked", p)                    # the way of the file dialog: read once, on a worker
	check(bool(view.get("_pkg_busy")), "reading the package counts as busy")
	for i in 600:
		if Compendium.count() >= N:
			break
		await get_tree().process_frame
	await frames(3)
	eq(Compendium.count(["monster"], {"source": "cspd"}), N / 2, "the picked package is installed")
	eq(str(Compendium.get_entry(_id(3)).get("body_md", "")), "Text", "… and its entries open")


func _pictures(from: int, to: int, sub: String) -> String:
	var dir := App.cache_dir("comp_speed_test").path_join(sub)
	DirAccess.make_dir_recursive_absolute(dir)
	for i in range(from, to):
		var img := Image.create(64, 96, false, Image.FORMAT_RGB8)
		img.fill(Color(i / float(N), 0.3, 0.6))
		img.set_pixel(i % 64, i / 64, Color.WHITE)
		img.save_png(dir.path_join("Entry %04d.png" % i))
	return dir


func run() -> void:
	I18n.setup("en")
	get_tree().root.theme = AppTheme.build()
	await Library.wait_idle()
	view = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.size = Vector2(1200, 700)
	add_child(view)
	await frames(2)
	await _install()
	await _t_set_many()
	await _t_bulk()
	await _t_thumbs()
	await _t_links()
	await _t_own_enemies()
	await _t_used()
	_t_layers()
	await _t_item_names()
	view.queue_free()
	await frames(2)


func _art_file(target: String) -> String:
	return JSON.stringify(CompArt.world_data(target) if not target.is_empty() else CompArt.global_data())


func _t_set_many() -> void:
	var wid := str(Wiki.create_world("Speedland")["id"])
	for target: String in ["", wid]:
		for all: bool in [false, true]:
			var list := [[_id(0), {"portrait_asset": "p"}], [_id(0), {"token_asset": "t"}], [_id(1), {"asset_id": "x"}], ["nope:item:x", {"asset_id": "x"}]]
			for e: Array in list:
				CompArt.set_art(str(e[0]), e[1], target, all)
			var one := _art_file(target)
			CompArt.clear(_id(0), target, true)
			CompArt.clear(_id(1), target, true)
			var got: Array = []
			var cb := func(id: String) -> void: got.append(id)
			CompArt.hub().changed.connect(cb)
			eq(CompArt.set_many(list, target, all), 3, "three of four entries exist")
			CompArt.hub().changed.disconnect(cb)
			eq(_art_file(target), one, "set_many stores what set_art stores one by one")
			eq(got, [""], "… with one signal")
			CompArt.clear(_id(0), target, true)
			CompArt.clear(_id(1), target, true)
	eq(CompArt.set_many([[_id(0), {"token_asset": "t"}]], "no-world"), 0, "an unknown world takes nothing")
	# the old overlay's pictures come along
	EnemyDB.set_overlay(_id(2), {"environments": ["forest"], "portrait_asset": "old"})
	EnemyDB.reset_cache()
	CompArt.set_many([[_id(2), {"token_asset": "new"}], [_id(4), {"token_asset": "new"}]])
	eq([CompArt.art(_id(2))["portrait_asset"], CompArt.art(_id(2))["token_asset"]], ["old", "new"], "the old overlay's portrait moved over")
	check(EnemyDB.legacy_art(_id(2)).is_empty(), "… and left the overlay")
	CompArt.clear(_id(2))
	CompArt.clear(_id(4))
	await frames(2)


func _t_bulk() -> void:
	var dir := _pictures(0, 35, "a")
	var plan := CompArtBulk.plan(Array(CompArtBulk.files(dir)), [], "-", true)
	eq((plan["matches"] as Array).size(), 35, "35 pictures match")
	var box := {}
	var go := func() -> void: box["n"] = await CompArtBulk.run(self, plan["matches"], "", true)
	go.call()
	check(not box.has("n"), "the import does not block")
	await frames(1)
	var d: AcceptDialog = get_tree().root.find_child("ArtBulkProgress", true, false)
	check(d != null, "a window shows the progress")
	if d != null:
		var bar: ProgressBar = d.find_children("*", "ProgressBar", true, false)[0]
		eq(bar.max_value, 35.0, "… of all files")
		d.canceled.emit()
	for i in 2000:
		if box.has("n"):
			break
		await get_tree().process_frame
	var n := int(box.get("n", -5))
	check(n > 0 and n < 35, "Cancel stops between two parts (%d assigned)" % n)
	var have := 0
	for i in 35:
		if CompArt.has(_id(i), "-"):
			have += 1
			check(Library.has_item(CompArt.picture(_id(i), "-")), "the picture of entry %d is in the Library" % i)
	eq(have, n, "what was imported before is assigned")
	await frames(2)
	check(get_tree().root.find_child("ArtBulkProgress", true, false) == null, "the window is gone")
	# the rest; pictures that are in the Library already are found again
	eq(await CompArtBulk.run(self, plan["matches"], "", true), 35, "the whole folder")
	var wrong := 0
	for i in 35:
		wrong += int(str(Library.get_item(CompArt.picture(_id(i), "-")).get("name", "")).to_lower() != "entry %04d" % i)
	eq(wrong, 0, "every entry has its own picture")
	# no picture file: skipped, nothing hangs
	var bad := dir.path_join("broken.txt")
	Store.write_text(bad, "x")
	eq(await CompArtBulk.run(self, [{"path": bad, "id": _id(100), "field": "token_asset", "type": "monster"}], "", true), 0, "a file that is no picture is left out")


func _rows() -> Dictionary:
	var out := {}
	var it := (view.get("_tree") as Tree).get_root().get_first_child()
	while it != null:
		out[str(it.get_metadata(0))] = it
		it = it.get_next()
	return out


func _wait_thumbs() -> void:
	await get_tree().create_timer(0.12).timeout
	for i in 600:
		if (view.get("_thumbs_pending") as Dictionary).is_empty():
			break
		await get_tree().process_frame


func _t_thumbs() -> void:
	var dir := _pictures(35, 200, "b")
	await CompArtBulk.run(self, CompArtBulk.plan(Array(CompArtBulk.files(dir)), [], "-", true)["matches"], "", true)
	view.call("_select_type", "")
	await frames(3)
	view.set("_thumbs", {})
	view.call("_refresh_list")
	var tree: Tree = view.get("_tree")
	await frames(2)
	tree.scroll_to_item(tree.get_root().get_first_child())
	await _wait_thumbs()
	var thumbs: Dictionary = view.get("_thumbs")
	check(thumbs.size() > 10 and thumbs.size() < 120, "pictures only for the rows in sight (%d of 200)" % thumbs.size())
	var rows := _rows()
	check((rows[_id(0)] as TreeItem).get_icon(0) != null, "the first row has its picture")
	check((rows[_id(199)] as TreeItem).get_icon(0) == null, "a row far below has none yet")
	# heights do not depend on whether the picture is there
	eq(tree.get_item_area_rect(rows[_id(199)]).size.y, tree.get_item_area_rect(rows[_id(0)]).size.y, "a row is as high before its picture comes")
	tree.scroll_to_item(rows[_id(199)])
	await frames(2)
	await _wait_thumbs()
	check((rows[_id(199)] as TreeItem).get_icon(0) != null, "scrolled into sight: its picture comes")
	# only so many are kept; the rows get them again
	tree.scroll_to_item(rows[_id(0)])
	await frames(2)
	await _wait_thumbs()
	view.call("_trim_thumbs", 60)
	eq((view.get("_thumbs") as Dictionary).size(), 60, "pictures not seen for long are let go")
	check((rows[_id(0)] as TreeItem).get_icon(0) != null, "… not those in sight")
	check((rows[_id(199)] as TreeItem).get_icon(0) == null, "… and their rows show none")
	# another picture under the same item: the row follows
	var asset := CompArt.picture(_id(0), "-")
	var old: Texture2D = (rows[_id(0)] as TreeItem).get_icon(0)
	view.set("_thumbs_pending", {asset: 999999})
	Library.item_changed.emit(asset)
	view.call("_on_thumb", ImageTexture.create_from_image(Image.create(8, 8, false, Image.FORMAT_RGB8)), asset, 999999)
	check((rows[_id(0)] as TreeItem).get_icon(0) == old, "an answer from before the change is not shown")
	await _wait_thumbs()
	check((view.get("_thumbs") as Dictionary).has(asset), "the picture is asked for again")
	# the picture filter finds rows without looking at loaded pictures
	var all := (view.call("shown_ids") as Array).size()
	view.set("_pic_filter", "without")
	view.call("_refresh_list")
	eq((view.call("shown_ids") as Array).size(), all - 200, "filter: without picture")
	view.set("_pic_filter", "")
	view.call("_refresh_list")


func _chip() -> int:
	return ((view.get("_type_buttons") as Dictionary)["monster"] as Button).get_instance_id()


func _first() -> int:
	return (view.get("_tree") as Tree).get_root().get_first_child().get_instance_id()


func _t_links() -> void:
	view.call("open", {"entry_id": _id(10)})
	await frames(3)
	eq([view.call("selected_id"), view.get("_type")], [_id(10), "monster"], "the link opens the entry in its type")
	eq((view.call("shown_ids") as Array).size(), N / 2, "… whose list is shown")
	var chip := _chip()
	var first := _first()
	view.call("open", {"entry_id": _id(200)})
	await frames(3)
	eq([view.call("selected_id"), str((view.get("_entry") as Dictionary).get("id", ""))], [_id(200), _id(200)], "the next link shows its entry")
	eq((view.get("_title") as Label).text, "Entry 0200", "… with its text")
	eq(str((view.get("_tree") as Tree).get_selected().get_metadata(0)), _id(200), "… and selects its row")
	eq([_chip(), _first()], [chip, first], "… without building the list again")
	view.call("open", {"entry_id": _id(11)})
	await frames(3)
	eq([view.get("_type"), _chip()], ["spell", chip], "another type: another list, the same pills")
	check((view.call("shown_ids") as Array).has(_id(11)), "… with the entry")
	# a search that hides the entry is cleared, like a filter that hides it
	(view.get("_search") as LineEdit).text = "0013"
	view.call("_apply_search")
	eq((view.call("shown_ids") as Array).size(), 1, "searched")
	view.call("open", {"entry_id": _id(15)})
	await frames(3)
	eq([view.call("selected_id"), (view.call("shown_ids") as Array).size()], [_id(15), N / 2], "the link clears the search")
	view.call("open", {"entry_id": _id(12)})
	await frames(3)
	view.call("_set_f", "cr_min", 5.0)
	eq((view.call("shown_ids") as Array).size(), 0, "filtered")
	view.call("open", {"entry_id": _id(14)})
	await frames(3)
	eq([view.call("selected_id"), (view.call("shown_ids") as Array).size()], [_id(14), N / 2], "the link drops the filter that hides it")
	# a group made meanwhile is in the filters
	var g := EnemyDB.create_group("Band")
	if not g.is_empty():
		view.call("open", {"entry_id": _id(16)})
		await frames(3)
		var opt: OptionButton = view.find_child("GroupFilter", true, false)
		check(opt != null and opt.visible and opt.item_count == 2, "a new enemy group is offered after a link")


func _t_own_enemies() -> void:
	view.call("_select_type", "monster")
	await frames(2)
	var first := _first()
	Library.changed.emit()
	await frames(3)
	eq(_first(), first, "a change of the Library that is no own enemy leaves the list")
	var it := EnemyDB.create_custom("Aaa Orc")
	var ref := "lib:" + str(it["id"])
	await get_tree().create_timer(0.3).timeout
	check((view.call("shown_ids") as Array).has(ref), "a new own enemy appears")
	check(((view.get("_type_buttons") as Dictionary)["monster"] as Button).text.ends_with(str(N / 2 + 1)), "… and counts in the pill")
	var doc := EnemyDB.creature_doc(ref)
	doc["name"] = "Zzz Orc"
	EnemyDB.save_custom(str(it["id"]), doc)
	await get_tree().create_timer(0.3).timeout
	eq((view.call("shown_ids") as Array).back(), ref, "a new name moves it")
	# changed while the view is hidden
	view.visible = false
	doc["name"] = "Aab Orc"
	EnemyDB.save_custom(str(it["id"]), doc)
	await get_tree().create_timer(0.3).timeout
	view.visible = true
	await frames(3)
	eq((view.call("shown_ids") as Array).front(), ref, "changed while hidden: right when it is seen again")
	EnemyDB.delete_custom(str(it["id"]))
	await get_tree().create_timer(0.3).timeout
	check(not (view.call("shown_ids") as Array).has(ref), "deleted: gone")


func _t_used() -> void:
	var box: Control = view.get("_used_box")
	view.call("_show_entry", _id(20))
	check(not box.visible, "the entry comes first")
	view.call("_show_entry", _id(22))
	var wid := str(view.call("_wiki_world"))
	if wid.is_empty():
		wid = str(Wiki.worlds()[0]["id"])
		view.set("_world", wid)
	var e := WikiCmp.enemy_from_monster(wid, _id(22), "Entry 0022")
	check(not e.is_empty(), "an entry of the world uses the monster")
	view.call("_show_entry", _id(20))
	view.call("_show_entry", _id(22))                 # two in one frame: the last one counts
	await frames(5)
	eq(box.visible, not WikiCmp.used_in(wid, "monster", _id(22)).is_empty(), "used in the wiki: shown a moment later")
	check(box.visible and box.get_child_count() == 2, "… once, with its heading")
	view.call("_show_entry", _id(22))
	view.call("_show_entry", _id(20))
	await frames(5)
	check(not box.visible and box.get_child_count() == 0, "an entry that is used nowhere shows nothing of the one before")
	view.set("_world", "")


func _t_layers() -> void:
	var wid := str(Wiki.worlds()[0]["id"])
	CompArt.set_art(_id(6), {"token_asset": "w"}, wid)
	for w: String in ["-", wid]:
		var layers := CompArt.layers(w)
		for i in range(0, 40):
			var row := Compendium.get_row(_id(i))
			eq(CompArt.art_of_row(row, w, false, layers), CompArt.art_of_row(row, w), "layers read once give the same picture (%s)" % _id(i))
	for r: Dictionary in EnemyDB.records():
		if str(r["ref"]) == "cmp:" + _id(8):
			eq(r["portrait_asset"], EnemyDB.record("cmp:" + _id(8))["portrait_asset"], "the bestiary's list has the same pictures")


func _t_item_names() -> void:
	var names: Array[Dictionary] = GenItems.known_names()
	check(not names.is_empty(), "there are item names")
	if names.is_empty():
		return
	var en := str(names[0]["name"])
	check(not GenItems.has_own(en), "no own name yet")
	GenItems.set_override(en, "Testname")
	check(GenItems.has_own(en) and GenItems.german(en) == "Testname", "an own name is found")
	var box := GenItemNames.new()
	add_child(box)
	await frames(1)
	eq(_name_in(box, en), "Testname", "the list shows it")
	GenItems.set_override(en, "Zweitname")
	box.set("_edited", true)                   # as _on_edited leaves it
	box.call("_fill")
	eq(_name_in(box, en), "Zweitname", "after an edit the list shows the new name")
	GenItems.set_override(en, "")
	check(not GenItems.has_own(en), "… and gone again")
	box.queue_free()
	await frames(1)


func _name_in(box: Control, en: String) -> String:
	var it := (box.get("_tree") as Tree).get_root().get_first_child()
	while it != null:
		if it.get_text(0) == en:
			return it.get_text(1)
		it = it.get_next()
	return "(not listed)"
