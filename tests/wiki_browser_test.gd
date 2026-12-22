extends Node
## The folder views of the wiki list (WikiBrowser): icons, folder list, columns.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_browser_test.gd

var failures := 0
var list: WikiList
var b: WikiBrowser
var opened: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, x: Variant, msg: String) -> void:
	check(a == x, "%s — got %s, expected %s" % [msg, str(a), str(x)])


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func tiles(level: int = -1) -> Array:
	var l: WikiBrowser.Level = (b.get("_levels") as Array)[level]
	return l.box.get_children().filter(func(c: Node) -> bool: return c is Button).map(func(c: Node) -> String: return str(c.get_meta("meta")))


func tile(meta: String) -> Button:
	for l: WikiBrowser.Level in b.get("_levels"):
		for c: Node in l.box.get_children():
			if c is Button and str(c.get_meta("meta")) == meta:
				return c as Button
	check(false, "no tile " + meta)
	return Button.new()


func press(meta: String) -> void:
	tile(meta).pressed.emit()
	await frames()


func run() -> void:
	get_window().size = Vector2i(1400, 900)
	var cid := str(Campaigns.create_campaign("Browser")["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var id := {}
	for e: Array in [["mara", "npc"], ["bram", "npc"], ["town", "location"], ["inn", "location"], ["room", "location"], ["memo", "note"]]:
		id[e[0]] = str(Wiki.new_entry(wid, str(e[1]), str(e[0]))["id"])
	for l: Array in [["inn", "town"], ["room", "inn"]]:
		var n := Notes.get_note(id[l[0]])
		Wiki.add_link(n, "located_in", id[l[1]])
	WikiFolders.create(wid, "people", "Archive", cid)
	WikiFolders.create(wid, "people", "Archive/Old", cid)
	WikiFolders.move_pages(wid, [id["mara"]], "Archive", "people")
	list = WikiList.new()
	list.size = Vector2(340, 760)
	add_child(list)
	list.open_page.connect(func(p: String) -> void: opened.append(p))
	list.show_world(wid, cid, "", "")
	await frames()
	b = list.find_child("WikiBrowser", true, false) as WikiBrowser
	check(not b.visible, "the tree is the default")
	var people := "cat:people"
	var archive := "folder:people|Archive"
	for mode: String in ["icons", "rows", "columns"]:
		list.set_current("")
		list.set_view(mode)
		await frames()
		b.go_to([])
		await frames()
		check(b.visible and not (list.get("_tree") as Tree).visible, mode + ": the folders in place of the tree")
		check(tiles().has(people) and tiles().has("cat:places"), mode + ": it starts with the categories")
		await press(people)
		eq(tiles(), [archive, id["bram"]], mode + ": a click opens a category: folders, then entries")
		await press(archive)
		eq(b.path, [people, archive], mode + ": …and a folder")
		check(tiles().has("folder:people|Archive/Old") and tiles().has(id["mara"]), mode + ": what it holds")
		opened.clear()
		await press(id["mara"])
		eq(opened, [id["mara"]], mode + ": a click on an entry opens it")
		b.go_up()
		eq(b.path, [people], mode + ": up")
		# a place that holds others: the click shows it, the arrow goes in
		b.go_to(["cat:places"])
		await frames()
		opened.clear()
		await press(id["town"])
		eq(opened, [id["town"]], mode + ": a click on a town shows it")
		eq(b.path, ["cat:places"], mode + ": …and stays in the folder")
		(tile(id["town"]).find_child("Into", true, false) as Button).pressed.emit()
		await frames()
		eq(tiles(), [id["inn"]], mode + ": the arrow goes into it")
		if mode == "columns":
			eq((b.get("_levels") as Array).size(), 3, "a column for each level")
		# the entry shown elsewhere: its folder opens
		list.set_current(id["mara"])
		await frames()
		eq(b.path, [people, archive], mode + ": follows the entry shown on the right")
		list.refresh()
		eq(b.path, [people, archive], mode + ": a refresh stays there")
		# a search: all hits at once, with their place, then the folder again
		var search := list.find_child("Filter", true, false) as LineEdit
		search.text = "m"
		list.refresh()
		eq(tiles().size(), 4, mode + ": every hit (mara, bram, memo, room)")
		search.text = ""
		list.refresh()
		eq(b.path, [people, archive], mode + ": then the folder again")
		list.prefs["tag"] = ["none"]
		list.refresh()
		check(not b.visible, mode + ": no hit: the hint instead")
		list.prefs.erase("tag")
		list.refresh()
		# the size: nothing is wider than the panel
		check(list.get_combined_minimum_size().x <= 340.0, "%s: fits (%s)" % [mode, list.get_combined_minimum_size()])
	eq(b.place_of(Notes.get_note(id["inn"])).get_slice(" / ", 1), "town", "a hit tells its place")
	# several entries, menus and drops
	list.set_view("rows")
	await frames()
	b.go_to([people])
	await frames()
	b._pick(id["bram"], false)
	eq(list.selected_ids(), [id["bram"]], "⌘ click selects")
	check(list.menu_items(id["bram"]).size() > 1, "the menu of an entry")
	var data: Variant = tile(id["bram"]).get_meta("meta")
	check(list.can_drop_on(archive, WikiDrop.page_data([data])), "an entry can be dropped on a folder")
	list.move_to([id["bram"]], "people", "Archive")
	b.go_to([people, archive])
	await frames()
	check(tiles().has(id["bram"]), "…and is there")
	list.delete_folder("people", "Archive")
	await frames()
	eq(b.path, [people], "the open folder is deleted: its parent shows")
	# many entries: made as they are seen
	for i in 150:
		Wiki.new_entry(wid, "note", "Note %03d" % i)
	list.refresh()
	b.go_to(["cat:" + WikiTpl.category_of(wid, "note")])
	await frames()
	check(tiles().size() < 151, "a long folder: not all at once (%d)" % tiles().size())
	var last := str(list.shown_pages().filter(func(p: Dictionary) -> bool: return str(p["title"]) == "Note 149")[0]["id"])
	list.set_current(last)
	await frames()
	check(tiles().has(last), "…but the shown entry is there")
	list.set_view("tree")
	await frames()
	check((list.get("_tree") as Tree).visible and not b.visible, "back to the tree")
	print("wiki_browser_test: %d failure(s)" % failures)
