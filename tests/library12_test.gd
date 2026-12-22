extends Node
## wave 12 (KEY library, lane maps step 1): map FILES vs map PICTURES (N6) and the reuse question (N7).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/library12_test.gd
## (A) Library.is_map_picture (D18: category never rewritten, defaults.frame "map" counts)
## (B) rail: "Maps" = map files only, "Map pictures" = pictures + video maps, chips, counts, cross-link rail switch
## (C) tile badges map vs map picture — grid AND compact mode, list mode none
## (D) meta.image_assets (every level's background) + maps_using / map_backgrounds; save_doc keeps it in sync
## (E) old index fixture: a pre-wave-12 map entry is reindexed on load (doc read once, map file unchanged, written back)
## (F) detail cross-links: "Background picture: X [Show]" / "Used in N maps [Open]"
## (G) reuse question: default "Use the existing map" (no new map), "Create another map", several maps, cancel
## (H) every picture→map path asks: library "New map from image", CampaignOps.map_for_asset, scene map picker chips
## (I) editor palette tab "Map pictures", German catalog
## (J) library-fix: picker double-click hides before the callback (no exclusive-child ERROR), the editor's "Create from
##     image" asks too (use → opens the existing map, create → a new map), editor "Map pictures" tab = is_map_picture

var failures := 0
var _tmp := ""
var _n := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func settle() -> void:
	await get_tree().create_timer(0.3).timeout
	await frames(3)


func _dialogs() -> Array:
	var out: Array = []
	for c in get_tree().root.get_children():
		if c is AcceptDialog and not c.is_queued_for_deletion():
			out.append(c)
	return out


## What the OK button does: hide, then "confirmed".
func _confirm(d: Variant) -> void:
	(d as AcceptDialog).hide()
	(d as AcceptDialog).confirmed.emit()


func _close_dialogs() -> void:
	for d in _dialogs():
		(d as AcceptDialog).hide()
		(d as Node).queue_free()
	await frames(2)


func _png(name: String, w: int, h: int, color: Color) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	var p := _tmp.path_join(name + ".png")
	img.save_png(p)
	return p


func _picture(name: String, cat: String = "map_image") -> Dictionary:
	_n += 1
	return Library.import_file(_png(name, 640 + _n, 480, Color(0.2, 0.3 + 0.01 * _n, 0.25)), {"category": cat})


## A map file whose (active level) background is `pid`; `upper_pid` = background of a second level.
func _map(name: String, pid: String, upper_pid: String = "") -> Dictionary:
	var doc := Model.map(name, 1400, 1000)
	var mi := Model.map_image(pid)
	mi["background"] = true
	(doc["images"] as Array).append(mi)
	if not upper_pid.is_empty():
		var l := MapLevels.add(doc, "Upper")
		var data := MapLevels.data_of(doc, str(l["id"]))
		var mi2 := Model.map_image(upper_pid)
		mi2["background"] = true
		(data["images"] as Array).append(mi2)
	return Library.create_item("map", name, {"doc": doc})


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	get_tree().root.size = Vector2i(1400, 900)
	_tmp = App.cache_dir("library12_src")
	Store.ensure_dir(_tmp)
	_test_a_is_map_picture()
	_test_d_image_assets()
	await _test_e_old_index()
	await _test_b_rail()
	await _test_c_badges()
	await _test_f_cross_links()
	await _test_g_reuse_question()
	await _test_h_paths()
	_test_i_editor_i18n()
	await _test_j_fix()

# ================================================================ (A)

func _test_a_is_map_picture() -> void:
	var pic := _picture("A camp")
	var obj := _picture("A barrel", "object")
	var framed := _picture("A framed", "object")
	framed["defaults"] = {"frame": "map"}
	Library.save_item(framed)
	var vid := Library.create_item("video", "A lava", {"category": "map_video", "meta": {"w": 1920, "h": 1080}})
	var hand := Library.create_item("handout", "A letter")
	check(Library.is_map_picture(pic), "(A) category map_image = map picture")
	check(Library.is_map_picture(vid), "(A) a video map is a map picture")
	check(Library.is_map_picture(Library.get_item(str(framed["id"]))), "(A) default layer Maps counts (D18)")
	check(not Library.is_map_picture(obj), "(A) a plain object is not")
	check(not Library.is_map_picture(hand), "(A) a handout is not")
	check(not Library.is_map_picture({}), "(A) empty = no")
	eq(str(Library.get_item(str(framed["id"]))["category"]), "object", "(A) the category is never rewritten (D18)")
	var lv: GDScript = load("res://library/library_view.gd")
	check(bool(lv.call("is_map_picture", Library.get_item(str(framed["id"])))), "(A) LibraryView.is_map_picture = the same rule")
	check(Library.matches(str(framed["id"]), {"map_picture": true}) and not Library.matches(str(obj["id"]), {"map_picture": true}),
		"(A) query key map_picture")
	check(Library.matches(str(obj["id"]), {"map_picture": false}), "(A) map_picture false = everything else")

# ================================================================ (D)

func _test_d_image_assets() -> void:
	var lower := _picture("D lower")
	var upper := _picture("D upper")
	var m := _map("D tower", str(lower["id"]), str(upper["id"]))
	var mid := str(m["id"])
	eq(Library.map_backgrounds(mid), PackedStringArray([str(lower["id"]), str(upper["id"])]), "(D) image_assets = every level's background")
	eq(Library.maps_using(str(upper["id"])), PackedStringArray([mid]), "(D) maps_using finds the upper level's picture")
	eq(Library.maps_using(str(lower["id"])), PackedStringArray([mid]), "(D) maps_using finds the active level's picture")
	# the picture on a HIGHER layer is an overlay, never the background
	var over := _picture("D overlay")
	var doc := Library.load_doc(mid)
	var oi := Model.map_image(str(over["id"]))
	oi["layer"] = "above"
	doc["layers"] = [{"id": "ground"}, {"id": "above"}]
	(doc["images"] as Array).append(oi)
	Library.save_doc(mid, doc)
	check(not Library.map_backgrounds(mid).has(str(over["id"])), "(D) an overlay picture is not a background")
	# save_doc keeps the index in sync (background replaced)
	var other := _picture("D other")
	doc = Library.load_doc(mid)
	(doc["images"][0] as Dictionary)["asset_id"] = str(other["id"])
	Library.save_doc(mid, doc)
	check(Library.map_backgrounds(mid).has(str(other["id"])) and not Library.map_backgrounds(mid).has(str(lower["id"])),
		"(D) save_doc re-indexes the backgrounds")
	check(Library.maps_using(str(lower["id"])).is_empty(), "(D) the replaced picture is no longer used")
	check(Library.map_backgrounds("nope").is_empty() and Library.maps_using("").is_empty(), "(D) unknown ids are empty")
	# pure helper: legacy single-level doc without levels / flags = the first picture on the first layer
	var legacy := {"images": [{"asset_id": "x1", "layer": "ground"}, {"asset_id": "x2", "layer": "ground"}]}
	eq(Library.map_background_assets(legacy), PackedStringArray(["x1"]), "(D) legacy doc: first picture of the first layer")
	eq(Library.map_background_assets({}), PackedStringArray(), "(D) empty doc")
	# a duplicated map keeps the index (same doc)
	var dup := Library.duplicate_item(mid)
	eq(Library.map_backgrounds(str(dup["id"])), Library.map_backgrounds(mid), "(D) a duplicated map keeps image_assets")

# ================================================================ (E) old index fixture

func _test_e_old_index() -> void:
	var root := App.ws("library", "collections")
	var dir := root.path_join("w11fixture")
	Store.ensure_dir(dir.path_join("docs"))
	var mp := {"id": "w11map", "kind": "map", "name": "Old camp map", "category": "", "tags": [], "favorite": false,
		"collection": "w11fixture", "file": "", "created": "2026-11-01T10:00:00", "updated": "2026-11-01T10:00:00",
		"source": {}, "meta": {"w": 1400, "h": 1000, "grid_px": 70.0, "thumb_asset": "w11pic"}}
	var gone := {"id": "w11gone", "kind": "map", "name": "Map without doc", "category": "", "tags": [], "favorite": false,
		"collection": "w11fixture", "file": "", "created": "2026-11-01T10:00:00", "updated": "2026-11-01T10:00:00",
		"source": {}, "meta": {"w": 100, "h": 100}}
	var pic := {"id": "w11pic", "kind": "image", "name": "Old camp", "category": "map_image", "tags": [], "favorite": false,
		"collection": "w11fixture", "file": "files/camp.png", "created": "2026-11-01T10:00:00", "updated": "2026-11-01T10:00:00",
		"source": {}, "meta": {"w": 1400, "h": 1000, "grid_px": 70.0, "hash": "w11hash"}}
	Store.write_json(dir.path_join("collection.json"), {"id": "w11fixture", "name": "Wave 11 fixture", "created": "2026-11-01T10:00:00", "items": [pic, mp, gone]})
	# an old-format multi-level doc (wave 7 levels, shared layers): the upper level's background is another picture
	var doc := Model.map("Old camp map", 1400, 1000)
	var img := Model.map_image("w11pic")
	img["background"] = true
	doc["images"] = [img]
	doc["active_level"] = "main"
	doc["levels"] = [{"id": "main", "name": "Ground", "elevation": 0, "outdoor": true, "data": {}},
		{"id": "roof", "name": "Roof", "elevation": 10, "outdoor": true, "data": {"images": [{"asset_id": "w11roofpic", "layer": "ground"}]}}]
	var doc_path := dir.path_join("docs").path_join("w11map.json")
	Store.write_json(doc_path, doc)
	var map_hash := FileAccess.get_sha256(doc_path)
	Library.call("_reload")
	while not Library.is_loaded():
		await get_tree().process_frame
	await Library.wait_idle()
	var it := Library.get_item("w11map")
	check(not it.is_empty(), "(E) the old map loads")
	eq(Library.map_backgrounds("w11map"), PackedStringArray(["w11pic", "w11roofpic"]), "(E) the old map is reindexed on load (both levels)")
	eq(Library.maps_using("w11pic"), PackedStringArray(["w11map"]), "(E) the old picture is found as used")
	eq(Library.map_backgrounds("w11gone"), PackedStringArray(), "(E) a map without its doc stays without backgrounds")
	check(not (Library.get_item("w11gone")["meta"] as Dictionary).has("image_assets"), "(E) …and is not stamped (missing key = not indexed)")
	eq(FileAccess.get_sha256(doc_path), map_hash, "(E) reindexing never writes the map file")
	eq(str(Library.get_item("w11pic")["category"]), "map_image", "(E) the picture's category is untouched")
	Library.flush()
	var raw: Variant = Store.read_json(dir.path_join("collection.json"))
	var stamped := false
	for e: Dictionary in (raw as Dictionary)["items"]:
		if str(e["id"]) == "w11map":
			stamped = (e["meta"] as Dictionary).get("image_assets") == ["w11pic", "w11roofpic"]
	check(stamped, "(E) the index entry is written back once (additive key)")
	# a second load reads the stamped key (the doc is not needed any more)
	DirAccess.remove_absolute(doc_path)
	Library.call("_reload")
	while not Library.is_loaded():
		await get_tree().process_frame
	await Library.wait_idle()
	eq(Library.map_backgrounds("w11map"), PackedStringArray(["w11pic", "w11roofpic"]), "(E) the stamped index survives a reload without a doc read")

# ================================================================ (B) rail

func _library_view() -> Control:
	var v: Control = (load("res://library/library_view.gd") as GDScript).new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(v)
	return v


func _test_b_rail() -> void:
	var pic := _picture("B ruins")
	var m := _map("B ruins map", str(pic["id"]))
	var vid := Library.create_item("video", "B waterfall", {"category": "map_video", "meta": {"w": 1920, "h": 1080}})
	var obj := _picture("B crate", "object")
	var view := _library_view()
	await settle()
	var browser: AssetBrowser = view.get("_browser")
	var kinds: ItemList = view.get("_kinds")
	eq(kinds.item_count, 13, "(B) rail entries: twelve + Effects (token art A1); conditions are in the compendium")
	var keys: Array = []
	for r: Dictionary in (load("res://library/library_view.gd") as GDScript).get_script_constant_map()["RAIL"]:
		keys.append(str(r["key"]))
	eq(keys.slice(0, 4), ["all", "map", "map_image", "video"], "(B) All, Maps, Map pictures, Videos")
	var n_maps := Library.query_ids({"kind": "map"}).size()
	var n_pics := Library.query_ids({"map_picture": true}).size()
	check(kinds.get_item_text(1).ends_with("·  %d" % n_maps), "(B) Maps count = map files (%s)" % kinds.get_item_text(1))
	check(kinds.get_item_text(2).ends_with("·  %d" % n_pics), "(B) Map pictures count (%s)" % kinds.get_item_text(2))
	view.call("open", {"kind": "map"})
	await settle()
	var ids := browser.listed_ids()
	check(ids.has(str(m["id"])) and not ids.has(str(pic["id"])) and not ids.has(str(vid["id"])), "(B) Maps = map files only")
	eq(ids.size(), n_maps, "(B) Maps lists every map file")
	check(not (view.get("_cat_bar") as Collapsible).expanded, "(B) Maps has no chip row")
	view.call("open", {"kind": "map_image"})
	await settle()
	ids = browser.listed_ids()
	check(ids.has(str(pic["id"])) and ids.has(str(vid["id"])) and not ids.has(str(m["id"])) and not ids.has(str(obj["id"])),
		"(B) Map pictures = pictures + video maps, no map files / objects")
	check((view.get("_cat_bar") as Collapsible).expanded, "(B) Map pictures has a chip row")
	var flow: HFlowContainer = view.get("_cat_flow")
	var chip_keys: Array = []
	for c in flow.get_children():
		chip_keys.append(str(c.get_meta("cat", "?")))
	eq(chip_keys, ["", "image", "video"], "(B) chips All | Pictures | Video maps")
	view.call("_on_cat_chip", "video")
	await settle()
	ids = browser.listed_ids()
	check(ids.has(str(vid["id"])) and not ids.has(str(pic["id"])), "(B) chip Video maps")
	view.call("_on_cat_chip", "image")
	await settle()
	ids = browser.listed_ids()
	check(ids.has(str(pic["id"])) and not ids.has(str(vid["id"])), "(B) chip Pictures")
	# the Videos entry stays
	view.call("open", {"kind": "video"})
	await settle()
	check(browser.listed_ids().has(str(vid["id"])), "(B) Videos entry stays")
	# a cross-link to a hidden item switches to ITS rail entry
	view.call("open", {"kind": "map"})
	await settle()
	view.call("_show_item", str(pic["id"]))
	await settle()
	eq(str(view.get("_rail_key")), "map_image", "(B) showing a picture from Maps switches to Map pictures")
	eq(browser.selected_ids(), PackedStringArray([str(pic["id"])]), "(B) …and selects it")
	view.queue_free()
	await frames(2)

# ================================================================ (C) badges

func _test_c_badges() -> void:
	var pic := _picture("C crypt")
	var m := _map("C crypt map", str(pic["id"]))
	var obj := _picture("C chair", "object")
	var vid := Library.create_item("video", "C river", {"category": "map_video", "meta": {"w": 1920, "h": 1080}})
	var ab := AssetBrowser.new()
	ab.size = Vector2(900, 600)
	add_child(ab)
	ab.filter = {"text": "C "}
	ab.icon_size = 128
	ab.refresh()
	await frames(4)
	var want := {str(pic["id"]): "map_picture", str(m["id"]): "map", str(obj["id"]): "", str(vid["id"]): "video"}
	var got := func() -> Dictionary:
		var out := {}
		var ids := ab.listed_ids()
		for i in ids.size():
			if want.has(ids[i]):
				out[ids[i]] = ab.kind_badge_at(i)
		return out
	eq(got.call(), want, "(C) grid: map file vs map picture vs plain picture vs video")
	ab.icon_size = 48
	await frames(3)
	check(ab.is_compact(), "(C) compact list mode")
	eq(got.call(), want, "(C) compact mode keeps the distinct badges")
	ab.queue_redraw()
	ab.list.queue_redraw()
	await frames(2)                  # drawing the compact badges must not error
	ab.view_mode = "list"
	await frames(2)
	eq(ab.kind_badge_at(0), "", "(C) list mode has a Kind column instead of badges")
	eq(AssetBrowser.badge_icon("map_picture", pic), "grid-3x3", "(C) map picture badge icon")
	eq(AssetBrowser.badge_icon("map", m), "map", "(C) map file badge icon")
	check(AssetBrowser.badge_color("map_picture", pic) != AssetBrowser.badge_color("map", m), "(C) distinct badge colours")
	ab.queue_free()
	await frames(2)

# ================================================================ (F) cross-links

func _button_in(n: Node) -> Button:
	for c in n.find_children("*", "Button", true, false):
		return c as Button
	return null


func _test_f_cross_links() -> void:
	var pic := _picture("F hall")
	var unused := _picture("F unused")
	var m1 := _map("F hall day", str(pic["id"]))
	var m2 := _map("F hall night", str(pic["id"]))
	var detail := LibDetail.new()
	add_child(detail)
	var got := {"a": "", "ids": PackedStringArray()}
	detail.action_requested.connect(func(a: String, ids: PackedStringArray) -> void:
		got["a"] = a
		got["ids"] = ids)
	# map → its background picture
	var links: Control = detail.cross_links(Library.get_item(str(m1["id"])))
	check(links != null and links.get_child_count() == 1, "(F) a map has one background link")
	if links != null and links.get_child_count() == 1:
		var row := links.get_child(0)
		eq(str(row.get_meta("link_id", "")), str(pic["id"]), "(F) the link names the background picture")
		var texts := ""
		for l in row.find_children("*", "Label", true, false):
			texts += (l as Label).text
		check(texts.contains("Background picture: F hall"), "(F) “Background picture: X” (%s)" % texts)
		var show := _button_in(row)
		check(show != null and not show.disabled, "(F) [Show] button")
		if show != null:
			show.pressed.emit()
			eq([got["a"], got["ids"]], ["select", PackedStringArray([str(pic["id"])])], "(F) Show selects the picture")
		links.free()
	# picture → the maps that use it
	links = detail.cross_links(Library.get_item(str(pic["id"])))
	check(links != null, "(F) a used picture has a link row")
	if links != null:
		var row := links.get_child(0)
		eq(PackedStringArray(row.get_meta("link_ids", [])), Library.maps_using(str(pic["id"])), "(F) the row lists the maps using it")
		eq(PackedStringArray(row.get_meta("link_ids", [])).size(), 2, "(F) two maps")
		var texts := ""
		for l in row.find_children("*", "Label", true, false):
			texts += (l as Label).text
		check(texts.contains("Used in 2 maps"), "(F) “Used in N maps” (%s)" % texts)
		check(_button_in(row) != null and _button_in(row).visible, "(F) [Open] shown")
		links.free()
	# one map: Open selects it directly
	Library.delete_item(str(m2["id"]))
	links = detail.cross_links(Library.get_item(str(pic["id"])))
	if links != null:
		var open := _button_in(links.get_child(0))
		if open != null:
			open.pressed.emit()
			eq([got["a"], got["ids"]], ["select", PackedStringArray([str(m1["id"])])], "(F) Open with one map selects it")
		links.free()
	# unused picture: says so, no Open
	links = detail.cross_links(Library.get_item(str(unused["id"])))
	if links != null:
		var texts := ""
		for l in links.find_children("*", "Label", true, false):
			texts += (l as Label).text
		check(texts.contains("Not used in a map yet"), "(F) an unused picture says so")
		check(not _button_in(links.get_child(0)).visible, "(F) …without Open")
		links.free()
	# other kinds: nothing
	var obj := _picture("F stool", "object")
	check(detail.cross_links(Library.get_item(str(obj["id"]))) == null, "(F) plain pictures have no cross-links")
	# the full detail pane builds the row
	detail.show_items(PackedStringArray([str(m1["id"])]))
	await frames(3)
	check(not detail.find_children("CrossLinks", "", true, false).is_empty(), "(F) the detail pane shows the cross-links")
	detail.queue_free()
	await frames(2)

# ================================================================ (G) reuse question

func _test_g_reuse_question() -> void:
	var pic := _picture("G camp")
	var p := LibMapReuse.new()
	check(not p.setup(str(pic["id"])), "(G) no map uses the picture → nothing to ask")
	p.free()
	var m := _map("G camp map", str(pic["id"]))
	p = LibMapReuse.new()
	add_child(p)
	check(p.setup(str(pic["id"])), "(G) a map uses it → ask")
	eq(p.choice, LibMapReuse.USE, "(G) default = use the existing map")
	check(p.use_box.button_pressed and not p.create_box.button_pressed, "(G) the default radio is pressed")
	check(p.use_box.text.contains("G camp map"), "(G) “Use the existing map 'X'” (%s)" % p.use_box.text)
	check(p.map_opt == null, "(G) one map: no list")
	eq(p.chosen_map_id(), str(m["id"]), "(G) chosen = the existing map")
	var res := {"use": "", "create": 0}
	p.resolve(func(mid: String) -> void: res["use"] = mid, func() -> void: res["create"] += 1)
	eq(res, {"use": str(m["id"]), "create": 0}, "(G) resolve(default) uses the existing map")
	p.create_box.button_pressed = true
	eq(p.choice, LibMapReuse.CREATE, "(G) the radio switches to create")
	eq(p.chosen_map_id(), "", "(G) nothing chosen while creating")
	res = {"use": "", "create": 0}
	p.resolve(func(mid: String) -> void: res["use"] = mid, func() -> void: res["create"] += 1)
	eq(res, {"use": "", "create": 1}, "(G) resolve(create) creates")
	p.queue_free()
	# several maps: a list, the chosen one is used
	var m2 := _map("G camp map 2", str(pic["id"]))
	p = LibMapReuse.new()
	add_child(p)
	p.setup(str(pic["id"]))
	check(p.map_opt != null and p.map_opt.item_count == 2, "(G) several maps: a list of them")
	if p.map_opt != null:
		UI.option_select(p.map_opt, str(m2["id"]))
		eq(p.chosen_map_id(), str(m2["id"]), "(G) the listed map is used")
	p.queue_free()
	Library.delete_item(str(m2["id"]))
	# ask(): unused → on_create at once, no dialog
	var other := _picture("G other")
	res = {"use": "", "create": 0}
	var panel := LibMapReuse.ask(self, str(other["id"]), func(mid: String) -> void: res["use"] = mid, func() -> void: res["create"] += 1)
	check(panel == null and int(res["create"]) == 1 and _dialogs().is_empty(), "(G) ask without users creates directly")
	# ask(): used → dialog; Cancel = nothing
	res = {"use": "", "create": 0}
	panel = LibMapReuse.ask(self, str(pic["id"]), func(mid: String) -> void: res["use"] = mid, func() -> void: res["create"] += 1)
	await frames(2)
	var dl := _dialogs()
	check(panel != null and dl.size() == 1, "(G) ask with a user opens the question")
	if dl.size() == 1:
		(dl[0] as ConfirmationDialog).canceled.emit()
		await frames(2)
	eq(res, {"use": "", "create": 0}, "(G) Cancel does neither")
	await _close_dialogs()

# ================================================================ (H) every picture → map path

func _test_h_paths() -> void:
	var pic := _picture("H keep")
	var m := _map("H keep map", str(pic["id"]))
	var maps_before := Library.query_ids({"kind": "map"}).size()
	# library "New map from image": default → the existing map is selected, NO new map
	var view := _library_view()
	await settle()
	view.call("_map_from_image", str(pic["id"]))
	await frames(3)
	var dl := _dialogs()
	check(dl.size() == 1 and not (dl[0] as Node).find_children("*", "LibMapReuse", true, false).is_empty(), "(H) library: the reuse question opens first")
	if dl.size() == 1:
		_confirm(dl[0])
	await settle()
	eq(Library.query_ids({"kind": "map"}).size(), maps_before, "(H) library default: no duplicate map created")
	eq((view.get("_browser") as AssetBrowser).selected_ids(), PackedStringArray([str(m["id"])]), "(H) library default: the existing map is selected")
	await _close_dialogs()
	# "Create another map" → the usual form → a second map
	view.call("_map_from_image", str(pic["id"]))
	await frames(3)
	dl = _dialogs()
	if dl.size() == 1:
		var reuse: LibMapReuse = (dl[0] as Node).find_children("*", "LibMapReuse", true, false)[0]
		reuse.set_choice(LibMapReuse.CREATE)
		_confirm(dl[0])
	await frames(3)
	dl = _dialogs()
	check(dl.size() == 1 and not (dl[0] as Node).find_children("*", "LibNewMapPanel", true, false).is_empty(), "(H) create another → the New map form")
	if dl.size() == 1:
		_confirm(dl[0])
	await settle()
	eq(Library.query_ids({"kind": "map"}).size(), maps_before + 1, "(H) create another → one new map")
	eq(Library.maps_using(str(pic["id"])).size(), 2, "(H) both maps use the picture")
	await _close_dialogs()
	view.queue_free()
	await frames(2)
	# CampaignOps.map_for_asset (scene picker path)
	var fresh := _picture("H fresh")
	var out := {"item": {}, "created": false, "calls": 0}
	var done := func(item: Dictionary, created: bool) -> void:
		out["item"] = item
		out["created"] = created
		out["calls"] += 1
	CampaignOps.map_for_asset(self, fresh, done)
	check(int(out["calls"]) == 1 and bool(out["created"]) and str(out["item"].get("kind", "")) == "map", "(H) unused picture → a map is created at once")
	var made := str(out["item"].get("id", ""))
	var count := Library.query_ids({"kind": "map"}).size()
	out.merge({"item": {}, "created": false, "calls": 0}, true)   # (the lambda holds this dictionary)
	CampaignOps.map_for_asset(self, Library.get_item(str(fresh["id"])), done)
	await frames(2)
	dl = _dialogs()
	check(dl.size() == 1, "(H) the scene path asks once the picture is used")
	if dl.size() == 1:
		_confirm(dl[0])
	await frames(2)
	check(int(out["calls"]) == 1 and not bool(out["created"]) and str(out["item"].get("id", "")) == made, "(H) scene default: the existing map (%s, made %s)" % [str(out), made])
	eq(Library.query_ids({"kind": "map"}).size(), count, "(H) scene default: no duplicate map")
	await _close_dialogs()
	# the scene's map picker: map files first, pictures under their own chip
	var picked := {"item": {}}
	AssetPicker.pick_map(self, func(it: Dictionary) -> void: picked["item"] = it, "Choose")
	await settle()
	dl = _dialogs()
	check(dl.size() == 1, "(H) picker opens")
	if dl.size() == 1:
		var chips: Array = (dl[0] as Node).find_children("PickerChips", "", true, false)
		var browsers: Array = (dl[0] as Node).find_children("*", "AssetBrowser", true, false)
		check(chips.size() == 1 and browsers.size() == 1, "(H) picker has a chip row")
		if chips.size() == 1 and browsers.size() == 1:
			var pb: AssetBrowser = browsers[0]
			var row: Node = chips[0]
			eq(row.get_child_count(), 2, "(H) two chips: Maps | Map pictures")
			check((row.get_child(0) as Button).button_pressed, "(H) Maps chip first")
			eq(pb.filter, {"kind": "map"}, "(H) map files first")
			check(not pb.listed_ids().has(str(pic["id"])), "(H) pictures are not mixed into the map list")
			(row.get_child(1) as Button).pressed.emit()
			await settle()
			eq(pb.filter, {"map_picture": true}, "(H) the second chip = map pictures + video maps")
			check(pb.listed_ids().has(str(pic["id"])) and not pb.listed_ids().has(str(m["id"])), "(H) pictures chip lists pictures only")
	await _close_dialogs()

# ================================================================ (I)

func _test_i_editor_i18n() -> void:
	eq(str(MapEditorView.ASSET_TABS[2][0]), "Map pictures", "(I) editor palette tab renamed")
	I18n.setup("de")
	eq(I18n.t("Map pictures"), "Kartenbilder", "(I) de: Map pictures")
	eq(I18n.t("Maps"), "Karten", "(I) de: Maps")
	eq(I18n.t("Create another map"), "Eine weitere Karte erstellen", "(I) de: create another")
	eq(I18n.t("Use the existing map “%s”") % "Lager", "Die vorhandene Karte „Lager“ verwenden", "(I) de: use existing")
	eq(I18n.t("Used in %d maps") % 3, "Verwendet in 3 Karten", "(I) de: used in")
	eq(I18n.t("Background picture: %s") % "X", "Hintergrundbild: X", "(I) de: background picture")
	I18n.setup("en")


# ================================================================ (J) library-fix

## Records engine errors (an exclusive-child conflict is an ERROR in the console, not a script failure).
class ErrLog extends Logger:
	var mutex := Mutex.new()
	var errors: PackedStringArray = []

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			_error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		mutex.lock()
		errors.append(code + " " + rationale)
		mutex.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass

	func exclusive_errors() -> int:
		mutex.lock()
		var n := 0
		for e in errors:
			if e.contains("exclusive"):
				n += 1
		mutex.unlock()
		return n


## The editor start screen's "Create from image": open the picker and double-click the picture.
func _editor_pick(start: EdStart, pid: String) -> void:
	start.from_image()
	await settle()
	var pdl := _dialogs()
	check(pdl.size() == 1, "(J) editor: the picture picker opens")
	if pdl.size() == 1:
		var eb: AssetBrowser = (pdl[0] as Node).find_children("*", "AssetBrowser", true, false)[0]
		eb.item_activated.emit(Library.get_item(pid))
		await frames(3)


func _test_j_fix() -> void:
	var elog := ErrLog.new()
	OS.add_logger(elog)
	# (J1) double-click a USED picture in the scene map picker: the picker hides BEFORE the callback, so the reuse
	# question (an exclusive dialog) does not collide with the still-exclusive picker
	var pic := _picture("J used")
	var m := _map("J used map", str(pic["id"]))
	var seen := {"calls": 0, "picker_visible": true, "dlg": null}
	AssetPicker.pick_map(self, func(it: Dictionary) -> void:
		seen["calls"] += 1
		var pd: Variant = seen["dlg"]
		seen["picker_visible"] = pd is Window and (pd as Window).visible
		CampaignOps.map_for_asset(self, it, func(_mi: Dictionary, _c: bool) -> void: pass), "Choose")
	await settle()
	var dl := _dialogs()
	check(dl.size() == 1, "(J) picker opens")
	if dl.size() == 1:
		seen["dlg"] = dl[0]
		var row: Node = (dl[0] as Node).find_children("PickerChips", "", true, false)[0]
		var pb: AssetBrowser = (dl[0] as Node).find_children("*", "AssetBrowser", true, false)[0]
		(row.get_child(1) as Button).pressed.emit()
		await settle()
		pb.item_activated.emit(Library.get_item(str(pic["id"])))
		await frames(3)
		eq(int(seen["calls"]), 1, "(J) double-click chooses once")
		check(not bool(seen["picker_visible"]), "(J) the picker is hidden before the callback runs")
		var reuse_up := false
		for d in _dialogs():
			if (d as Window).visible and not (d as Node).find_children("*", "LibMapReuse", true, false).is_empty():
				reuse_up = true
		check(reuse_up, "(J) double-click → the reuse question is shown")
		eq(elog.exclusive_errors(), 0, "(J) no 'exclusive child' engine error on double-click (%s)" % str(elog.errors))
	await _close_dialogs()
	# (J2) the map editor's "Create from image" asks too
	var ed := MapEditorView.new()
	add_child(ed)
	await frames(3)
	var start: EdStart = ed.get("_start")
	var maps_before := Library.query_ids({"kind": "map"}).size()
	await _editor_pick(start, str(pic["id"]))
	dl = _dialogs()
	check(dl.size() == 1 and not (dl[0] as Node).find_children("*", "LibMapReuse", true, false).is_empty(), "(J) editor: the reuse question opens")
	if dl.size() == 1:
		_confirm(dl[0])      # default = use the existing map
	await frames(3)
	eq(ed.map_id, str(m["id"]), "(J) editor default: the existing map is opened")
	eq(Library.query_ids({"kind": "map"}).size(), maps_before, "(J) editor default: no duplicate map created")
	await _close_dialogs()
	ed.close_map()
	await frames(2)
	await _editor_pick(start, str(pic["id"]))
	dl = _dialogs()
	if dl.size() == 1:
		var reuse: LibMapReuse = (dl[0] as Node).find_children("*", "LibMapReuse", true, false)[0]
		reuse.set_choice(LibMapReuse.CREATE)
		_confirm(dl[0])
	await frames(3)
	eq(Library.query_ids({"kind": "map"}).size(), maps_before + 1, "(J) editor create another → one new map")
	check(ed.map_id != str(m["id"]) and not ed.map_id.is_empty(), "(J) editor create another → the new map is open")
	eq(str(MapProps.background(ed.doc).get("asset_id", "")), str(pic["id"]), "(J) editor create another → the picture is its background")
	eq(Library.maps_using(str(pic["id"])).size(), 2, "(J) both maps use the picture")
	await _close_dialogs()
	ed.close_map()
	await frames(2)
	# a picture no map uses → no question, the map is created at once (as before)
	var fresh := _picture("J fresh")
	var count := Library.query_ids({"kind": "map"}).size()
	await _editor_pick(start, str(fresh["id"]))
	eq(_dialogs().size(), 0, "(J) editor: an unused picture asks nothing")
	eq(Library.query_ids({"kind": "map"}).size(), count + 1, "(J) editor: an unused picture → a new map at once")
	await _close_dialogs()
	ed.queue_free()
	await frames(2)
	# (J3) the editor palette's "Map pictures" tab uses the same rule as the library rail (D18: default layer Maps)
	var tab: Dictionary = MapEditorView.ASSET_TABS[2][1]
	var framed := _picture("J framed", "object")
	framed["defaults"] = {"frame": "map"}
	Library.save_item(framed)
	var plain := _picture("J barrel", "object")
	check(Library.matches(str(framed["id"]), tab), "(J) editor 'Map pictures' lists an object picture whose default layer is Maps")
	check(Library.matches(str(pic["id"]), tab), "(J) editor 'Map pictures' lists a map_image picture")
	check(not Library.matches(str(plain["id"]), tab), "(J) editor 'Map pictures' skips a plain object")
	check(not Library.matches(str(m["id"]), tab), "(J) editor 'Map pictures' skips map files")
	eq(elog.exclusive_errors(), 0, "(J) no exclusive-child engine errors at all (%s)" % str(elog.errors))
	# the picker's import options once compared an Array kind with a String (script error on "Create from image")
	check(elog.errors.is_empty(), "(J) no engine / script errors in the picker paths (%s)" % str(elog.errors))
	OS.remove_logger(elog)
