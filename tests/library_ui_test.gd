extends Node
## Headless UI tests of the library module: library view, AssetBrowser, detail pane, AssetPicker,
## creature editor, drag payload, file drop.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/library_ui_test.gd

var failures := 0
var _view: Control
var _browser: AssetBrowser
var _detail: LibDetail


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


func _png(path: String, w: int, h: int, color: Color) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	get_tree().root.size = Vector2i(1400, 900)
	var tmp := App.cache_dir("library_ui_src")
	var col := str(Library.create_collection("UI-Test")["id"])
	for i in 600:
		Library.create_item("handout", "Blatt %d" % i, {"collection": col, "tags": ["ui", "g%d" % (i % 4)]})
	var img_item := Library.import_file(_png(tmp.path_join("Halle_10x8.png"), 700, 560, Color(0.3, 0.3, 0.3)))
	var creature := Library.create_item("creature", "Testork", {"tags": ["ui"]})

	_view = (load("res://library/library_view.gd") as GDScript).new()
	_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(_view)
	await settle()
	_browser = _view.get("_browser")
	_detail = _view.get("_detail")
	check(_browser != null and _detail != null, "view built")
	if _browser == null:
		return
	eq(_browser.listed_ids().size(), Library.item_count(), "grid lists the whole library")
	# token art: + "Effects" (A1); the "Conditions" entry moved to the Compendium (compendium pictures, December 2026)
	check((_view.get("_kinds") as ItemList).item_count == 13, "thirteen kind filters (incl. Map pictures, Videos, Terrain & textures, Effects), no Conditions entry (got %d)" % (_view.get("_kinds") as ItemList).item_count)
	check((_view.get("_cols") as ItemList).item_count >= 4, "collections listed")
	check((_view.get("_tags") as ItemList).item_count >= 5, "tags listed")

	# ---- virtualisation: only a window of rows is asked for thumbnails
	var r := _browser.visible_range()
	var n := _browser.listed_ids().size()
	check(r.x == 0 and r.y >= 5 and r.y < n, "visible range is a window: %s of %d" % [str(r), n])
	check(r.y - r.x < 300, "visible window is small (%d rows)" % (r.y - r.x))
	var thumbed: Dictionary = _browser.get("_thumbed")
	check(thumbed.size() > 0 and thumbed.size() < 300, "thumbnails requested lazily (%d)" % thumbed.size())
	_browser.list.get_v_scroll_bar().value = _browser.list.get_v_scroll_bar().max_value
	await frames(4)
	var r2 := _browser.visible_range()
	check(r2.y == n - 1 and r2.x > r.x, "window follows scrolling: %s" % str(r2))

	# ---- navigation args
	_view.call("open", {"kind": "light"})
	await settle()
	eq(_browser.listed_ids().size(), 6, "open({kind=light}) filters")
	# wave 12 (KEY library, N6): "Maps" = map files only, "Map pictures" = map pictures + video maps
	_view.call("open", {"kind": "map"})
	await settle()
	check(not _browser.listed_ids().has(str(img_item["id"])), "Maps no longer lists map pictures")
	for lid in _browser.listed_ids():
		check(str(Library.get_item(lid)["kind"]) == "map", "Maps lists map files only (%s)" % lid)
	_view.call("open", {"kind": "map_image"})
	await settle()
	check(_browser.listed_ids().has(str(img_item["id"])), "Map pictures shows map images")
	_view.call("open", {"kind": "all", "text": "torch"})
	await settle()
	check(_browser.listed_ids().size() >= 3 and _browser.listed_ids().size() < 10, "open({text}) searches")
	_view.call("open", {"text": "", "item_id": "starter-asset-fackel"})
	await settle()
	eq(_browser.selected_ids(), PackedStringArray(["starter-asset-fackel"]), "open({item_id}) selects")
	eq(_detail.shown_ids(), PackedStringArray(["starter-asset-fackel"]), "detail follows selection")

	# ---- detail for every kind
	for id in ["starter-light-fackel", "starter-img-fass", "starter-snd-wind", "starter-token-held-blau", str(creature["id"]), str(img_item["id"])]:
		_view.call("_show_item", id)
		await frames(5)
		eq(_detail.shown_ids(), PackedStringArray([id]), "detail shows " + id)
		check((_detail.get("_body") as Control).get_child_count() >= 5, "detail built for " + id)
	# light preview animates only while shown
	_view.call("_show_item", "starter-light-fackel")
	await frames(5)
	check(not (App.get("_continuous") as Dictionary).is_empty(), "light preview requests continuous redraw")
	# edit the light through the form's doc + commit
	(_detail.get("_doc") as Dictionary)["bright"] = 5.0
	_detail.set("_doc_dirty", true)
	_browser.clear_selection()
	await frames(5)
	check((App.get("_continuous") as Dictionary).is_empty(), "continuous redraw released")
	eq(Store.f(Library.load_doc("starter-light-fackel").get("bright", 0)), 5.0, "pending light edit saved on deselect")
	eq(_detail.shown_ids().size(), 0, "detail cleared")

	# ---- rail: tag + collection filter
	_view.set("_collection", col)
	_view.set("_sel_tags", ["g1"])
	_view.call("_apply_filter")
	_view.call("_refresh_rail")
	await settle()
	eq(_browser.listed_ids().size(), 150, "collection + tag filter")
	# multi select -> batch pane
	_browser.list.select(0, true)
	_browser.list.select(1, false)
	_browser.list.select(2, false)
	_browser.list.multi_selected.emit(2, true)
	await frames(4)
	eq(_detail.shown_ids().size(), 3, "multi selection shown")
	var ids := Array(_browser.selected_ids())
	Library.add_tags(ids, ["Stapel"])
	await settle()
	eq(Library.query({"tags": ["Stapel"]}).size(), 3, "batch tag")

	# ---- drag payload
	var rect := _browser.list.get_item_rect(0)
	var data: Variant = _browser.call("_drag_from_list", rect.get_center() - Vector2(0, _browser.list.get_v_scroll_bar().value))
	check(data is Dictionary and data.get("type") == "library_item" and data.get("id") == _browser.listed_ids()[0], "drag data: " + str(data))
	if data is Dictionary:
		eq((data["ids"] as Array).size(), 3, "drag carries the multi selection")

	# ---- delete with confirmation
	_view.call("_delete", _browser.selected_ids())
	await frames(3)
	var dl := _dialogs()
	check(dl.size() == 1, "delete asks for confirmation")
	if dl.size() == 1:
		(dl[0] as AcceptDialog).confirmed.emit()
	await settle()
	eq(Library.query({"tags": ["Stapel"]}).size(), 0, "confirmed delete removes items")
	eq(_browser.listed_ids().size(), 147, "grid updated after delete")

	# ---- map from image
	_view.call("_map_from_image", str(img_item["id"]))
	await frames(3)
	dl = _dialogs()
	check(dl.size() == 1, "map-from-image dialog")
	if dl.size() == 1:
		(dl[0] as AcceptDialog).confirmed.emit()
	await settle()
	var maps := Library.query({"kind": "map", "text": "Halle"})
	eq(maps.size(), 1, "map created from image")
	if maps.size() == 1:
		var doc := Library.load_doc(maps[0]["id"])
		eq(Store.v2(doc["size"]), Vector2(700, 560), "map size = image size")
		eq(Store.f(doc["grid"]["px"]), 70.0, "grid from detected 10x8")
		eq(str(doc["images"][0]["asset_id"]), str(img_item["id"]), "map references the image")
		eq(_browser.selected_ids(), PackedStringArray([str(maps[0]["id"])]), "new map selected (filters reset)")

	# ---- creature editor
	LibCreatureEditor.open(_view, str(creature["id"]))
	await frames(3)
	dl = _dialogs()
	check(dl.size() == 1, "creature editor dialog")
	if dl.size() == 1:
		var edits := (dl[0] as Node).find_children("*", "LineEdit", true, false)
		check(edits.size() >= 12, "stat block form has its fields (%d)" % edits.size())
		(edits[0] as LineEdit).text = "Ork-Häuptling"
		(dl[0] as AcceptDialog).confirmed.emit()
	await settle()
	eq(str(Library.get_item(str(creature["id"]))["name"]), "Ork-Häuptling", "creature renamed through the editor")
	eq(str(Library.load_doc(str(creature["id"])).get("name", "")), "Ork-Häuptling", "creature doc saved")

	# ---- asset picker
	var picked := {"item": {}}
	AssetPicker.pick(_view, {"kind": "light"}, func(it: Dictionary) -> void: picked["item"] = it, "Licht wählen")
	await settle()
	dl = _dialogs()
	check(dl.size() == 1, "picker dialog")
	if dl.size() == 1:
		var found := (dl[0] as Node).find_children("*", "AssetBrowser", true, false)
		check(found.size() == 1, "picker embeds an AssetBrowser")
		if found.size() == 1:
			var pb: AssetBrowser = found[0]
			eq(pb.listed_ids().size(), 6, "picker respects the filter")
			check((dl[0] as AcceptDialog).get_ok_button().disabled, "OK disabled without selection")
			pb.set_text("candle")
			await settle()
			eq(pb.listed_ids().size(), 1, "picker search")
			pb.item_activated.emit(Library.get_item(pb.listed_ids()[0]))
	await frames(4)
	eq(str(picked["item"].get("name", "")), "Candle", "picker returns the activated item")
	eq(_dialogs().size(), 0, "picker closed")

	# ---- file drop
	var dropped := _png(tmp.path_join("Abwurf.png"), 64, 64, Color(0.9, 0.1, 0.4))
	check(_view.call("handle_files_dropped", PackedStringArray([dropped])) == true, "handle_files_dropped accepts files")
	await Library.wait_idle()
	await settle()
	var hits := Library.query({"text": "Abwurf"})
	eq(hits.size(), 1, "dropped file imported")
	if hits.size() == 1:
		eq(_browser.selected_ids(), PackedStringArray([str(hits[0]["id"])]), "imported item selected")

	# ---- standalone browser
	var b := AssetBrowser.new()
	b.filter = {"kind": "image", "category": "token", "collection": "starter"}
	b.size = Vector2(500, 400)
	add_child(b)
	await settle()
	eq(b.listed_ids().size(), 8, "embedded browser filter")
	b.set_tags(["Token"])
	b.set_favorites_only(true)
	await settle()
	eq(b.listed_ids().size(), 0, "favorites filter")
	Library.set_favorite("starter-token-held-blau", true)
	await settle()
	eq(b.listed_ids().size(), 1, "browser follows item changes")
	check(b.select_id("starter-token-held-blau"), "select_id")
	await frames(3)
	eq(str(b.selected_item().get("id", "")), "starter-token-held-blau", "selected_item")
	b.queue_free()

	_view.queue_free()
	Library.delete_collection(col)
	await frames(3)
	print("library ui tests finished, failures: ", failures)
