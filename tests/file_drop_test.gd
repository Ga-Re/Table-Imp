extends Node
## Files from the Finder dropped onto picture fields, the picker, the import preview, the wiki and a collection (FileDrop).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/file_drop_test.gd

var failures := 0
var _n := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


## Waits until ok is true (at most 8 s).
func until(ok: Callable) -> bool:
	var end := Time.get_ticks_msec() + 8000
	while not bool(ok.call()):
		if Time.get_ticks_msec() > end:
			return false
		await get_tree().process_frame
	return true


func png() -> String:
	_n += 1
	var img := Image.create(40, 30, false, Image.FORMAT_RGB8)
	img.fill(Color.from_hsv(_n * 0.07, 0.8, 0.9))
	var p := App.cache_dir("file_drop").path_join("Bild %d.png" % _n)
	img.save_png(p)
	return p


func drop(c: Control, files: Array) -> bool:
	FileDrop.test_pos = c.get_global_rect().get_center()
	return FileDrop.take(c.get_window(), PackedStringArray(files))


func run() -> void:
	get_window().size = Vector2i(1500, 1000)
	await Library.wait_idle()
	await _fields()
	await _dialogs()
	await _wiki()
	await _library()
	FileDrop.test_pos = null
	print("file_drop_test: %d failure(s)" % failures)


func _fields() -> void:
	var got: Array = []
	var a := Button.new()
	a.position = Vector2(20, 20)
	a.size = Vector2(100, 80)
	add_child(a)
	AssetPicker.drop_on(a, {"kind": "image", "category": "portrait"}, func(it: Dictionary) -> void: got.append(it))
	check(a.tooltip_text.contains(I18n.t("You can also drag a file from the Finder here.")), "the field says so")
	var one := png()
	check(drop(a, [one, png()]), "a picture field takes a picture")
	check(await until(func() -> bool: return not got.is_empty()), "…it is imported and handed over")
	if not got.is_empty():
		eq(str(got[0]["category"]), "portrait", "…with the category of the field")
	drop(a, [one])
	check(await until(func() -> bool: return got.size() == 2), "the same file again")
	if got.size() == 2:
		eq(got[1]["id"], got[0]["id"], "…is the item the Library has already")
	check(drop(a, ["/tmp/x.txt"]), "another file: a word, not the Library")
	await frames()
	eq(got.size(), 2, "…and nothing is set")
	FileDrop.test_pos = Vector2(600, 600)
	check(not FileDrop.take(get_window(), PackedStringArray([one])), "beside a field: nobody takes it (the view, then the Library)")
	var over := Panel.new()                     # something lies over the field
	over.size = Vector2(300, 300)
	add_child(over)
	check(not drop(a, [one]), "a covered field takes nothing")
	over.free()
	a.disabled = true
	check(not drop(a, [one]), "a switched-off field takes nothing")
	a.queue_free()
	check(AssetPicker.accepts({"kind": "map"}, "a.jpg") and AssetPicker.accepts({"kind": "map"}, "a.dd2vtt") and AssetPicker.accepts({"kind": "map"}, "a.mp4"), "a map field: pictures, videos, map files")
	check(not AssetPicker.accepts({"kind": "image"}, "a.mp4") and AssetPicker.accepts({"kind": "sound"}, "a.mp3"), "by kind")


func _dialogs() -> void:
	AssetPicker.pick(self, {"kind": "image", "category": "portrait"}, func(_it: Dictionary) -> void: pass)
	await frames()
	var b := get_tree().root.find_children("*", "AssetBrowser", true, false).back() as AssetBrowser
	var w := b.get_window()
	check(w != get_window(), "the picker is a window of its own")
	FileDrop.test_pos = Vector2(3, 3)
	w.files_dropped.emit(PackedStringArray([png()]))
	var name := "Bild %d" % _n
	check(await until(func() -> bool: return str(b.selected_item().get("name", "")) == name), "dropped anywhere on the picker: imported and selected")
	w.queue_free()
	await frames()
	var panel := LibImportPanel.open_dialog(self, PackedStringArray([png(), png()]), {}, func(_r: Dictionary) -> void: pass)
	await frames()
	var more := png()
	panel.get_window().files_dropped.emit(PackedStringArray([more, panel.files[0]]))
	await frames()
	eq(panel.files.size(), 3, "the import preview takes more files, each once")
	check((panel.result()["opts"]["only"] as Dictionary).has(more), "…and imports them")
	check(await until(panel.scan_done), "…and reads them")
	panel.get_window().queue_free()
	await frames()


func _wiki() -> void:
	var cid := str(Campaigns.create_campaign("Drop")["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var town := str(Wiki.new_entry(wid, "location", "Town")["id"])
	var inn := str(Wiki.new_entry(wid, "location", "Inn")["id"])
	var v: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	v.size = Vector2(1500, 1000)
	add_child(v)
	await frames()
	v.call("_open_page", town)
	await frames(8)
	check(drop(v.get("_scroll"), [png(), png()]), "a wiki page takes pictures")
	await until(func() -> bool: return WikiImages.list(Notes.get_note(town)).size() == 2)      # read in the background
	eq(WikiImages.list(Notes.get_note(town)).size(), 2, "…all of them")
	check(not drop(v.get("_scroll"), ["/tmp/x.pdf"]), "…other files not")
	var list: WikiList = v.get("_list")
	list.set_view("icons")
	await frames(8)
	var tile: Button = null
	for l: WikiBrowser.Level in list.find_child("WikiBrowser", true, false).get("_levels"):
		for c: Node in l.box.get_children():
			if c is Button and str(c.get_meta("meta")) == inn:
				tile = c
	check(tile != null, "the tile of the inn")
	if tile != null:
		check(drop(tile, [png()]), "a tile takes a picture")
		await until(func() -> bool: return not WikiImages.list(Notes.get_note(inn)).is_empty())
		eq(WikiImages.list(Notes.get_note(inn)).size(), 1, "…for its entry")
	v.queue_free()
	await frames()


func _library() -> void:
	var v: Control = (load("res://library/library_view.gd") as GDScript).new()
	v.size = Vector2(1500, 1000)
	add_child(v)
	await frames()
	check(not v.call("drop_on_collection", "", PackedStringArray([png()])), "no collection: the usual import")
	check(bool(v.call("drop_on_collection", "local", PackedStringArray([png()]))), "onto a collection")
	var name := "Bild %d" % _n
	check(await until(func() -> bool: return Library.query({}).any(func(i: Dictionary) -> bool: return str(i["name"]) == name)), "…imported")
	await Library.wait_idle()
	v.queue_free()
	await frames()
