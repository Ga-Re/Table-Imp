extends Node
## Folders in the wiki list and view (I1): normal folders (WikiFolders) as rows in every category but places, smart
## folders (WikiSmart) at the top of their category, menus, drag rules, the players' view, "+" with switched-off
## templates, "save the current filter as a smart folder", the undo of a deleted smart folder, and the view's navigate
## arguments {smart_folder} / {folder} showing a folder's entries as the gallery.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_folders_ui_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	get_window().size = Vector2i(1400, 900)
	var c := Campaigns.create_campaign("Folders UI")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var d := _seed(wid, cid)
	var list := WikiList.new()
	list.size = Vector2(320, 760)
	add_child(list)
	list.show_world(wid, cid, "", "")
	await frames(2)
	test_rows(list, d)
	await test_click(list, d)
	test_menus(list, d)
	test_drops(list, d)
	test_plus(list, wid)
	test_filter_draft(list, wid)
	await test_smart_ops(list, wid, d)
	await test_review(list, wid, cid, d)
	test_players(list, wid, cid, d)
	list.queue_free()
	await frames(2)
	await test_view(wid, cid, d)
	await test_report()
	print("wiki_folders_ui_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- seed

func _seed(wid: String, cid: String) -> Dictionary:
	var d := {"wid": wid, "cid": cid}
	for pair: Array in [["mara", "npc", "Mara Ferrywoman"], ["bram", "npc", "Bram Hollow"], ["ork", "enemy", "Ork Chief"],
			["town", "location", "Grauenfels"], ["memo", "note", "Memo"], ["quest", "quest", "Lost bell"]]:
		d[pair[0]] = str(Wiki.new_entry(wid, str(pair[1]), str(pair[2]))["id"])
	check(WikiFolders.create(wid, "people", "Archive", cid), "seed: folder Archive")
	check(WikiFolders.create(wid, "people", "Archive/Old", cid), "seed: folder Archive/Old")
	check(WikiFolders.create(wid, "adventure", "Empty", cid), "seed: an empty folder of quests")
	eq(WikiFolders.move_pages(wid, [d["mara"]], "Archive", "people"), 1, "seed: Mara into Archive")
	eq(WikiFolders.move_pages(wid, [d["ork"]], "Archive/Old", "people"), 1, "seed: the ork into Archive/Old")
	var ferry := WikiSmart.save_folder(wid, {"name": "Ferry folk", "category": "people",
		"rules": {"mode": "and", "items": [{"field": "title", "op": "contains", "value": "Ferry"}]}})
	d["ferry"] = str(ferry["id"])
	var places := WikiSmart.save_folder(wid, {"name": "All places", "category": "places", "rules": {}})
	d["places"] = str(places["id"])
	return d

# ---------------------------------------------------------------- helpers

func _tree(list: WikiList) -> Tree:
	return list.find_child("WikiTree", true, false) as Tree


func _item(it: TreeItem, meta: String) -> TreeItem:
	if it == null:
		return null
	var c := it.get_first_child()
	while c != null:
		if str(c.get_metadata(0)) == meta:
			return c
		var f := _item(c, meta)
		if f != null:
			return f
		c = c.get_next()
	return null


## Every row of meta (an entry can show twice: in a smart folder and at its own place).
func _all(it: TreeItem, meta: String, out: Array = []) -> Array:
	if it == null:
		return out
	var c := it.get_first_child()
	while c != null:
		if str(c.get_metadata(0)) == meta:
			out.append(c)
		_all(c, meta, out)
		c = c.get_next()
	return out


func _own(list: WikiList, id: String) -> TreeItem:
	for it: TreeItem in _all(_tree(list).get_root(), id):
		if not it.has_meta("smart"):
			return it
	return null


func _children(it: TreeItem) -> Array:
	var out: Array = []
	var c := it.get_first_child() if it != null else null
	while c != null:
		out.append(str(c.get_metadata(0)))
		c = c.get_next()
	return out


func _labels(items: Array) -> Array:
	return items.filter(func(i: Variant) -> bool: return i != null).map(func(i: Array) -> String: return str(i[0]))


func _call(items: Array, label: String) -> bool:
	for i: Variant in items:
		if i != null and str((i as Array)[0]) == label:
			((i as Array)[2] as Callable).call()
			return true
	return false


func _row_pos(tree: Tree, it: TreeItem) -> Vector2:
	var up := it.get_parent()
	while up != null:
		up.collapsed = false
		up = up.get_parent()
	tree.scroll_to_item(it)
	await frames(2)
	var y := 2.0
	while y < tree.size.y:
		if tree.get_item_at_position(Vector2(70, y)) == it:
			return tree.get_global_transform() * Vector2(70, y + 2)
		y += 3.0
	return Vector2(-1, -1)


func _click(pos: Vector2) -> void:
	var move := InputEventMouseMotion.new()
	move.position = pos
	move.global_position = pos
	get_viewport().push_input(move)
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = pos
		e.global_position = pos
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		get_viewport().push_input(e)


func _meta(cat: String, rel: String) -> String:
	return WikiList.META_FOLDER + cat + "|" + rel

# ---------------------------------------------------------------- the rows

func test_rows(list: WikiList, d: Dictionary) -> void:
	var root := _tree(list).get_root()
	var people := _item(root, WikiList.META_CAT + "people")
	var archive := _item(root, _meta("people", "Archive"))
	var old := _item(root, _meta("people", "Archive/Old"))
	check(people != null and archive != null and archive.get_parent() == people, "a folder row in its category")
	check(old != null and old.get_parent() == archive, "a sub-folder below its folder")
	check(archive != null and archive.get_text(0) == "Archive  2", "folder: name and count, sub-folders included (got %s)" % (archive.get_text(0) if archive != null else "-"))
	check(_own(list, d["mara"]) != null and _own(list, d["mara"]).get_parent() == archive, "an entry inside its folder")
	check(_own(list, d["ork"]) != null and _own(list, d["ork"]).get_parent() == old, "an entry of another template of the category in the same merged folder")
	check(_own(list, d["bram"]) != null and _own(list, d["bram"]).get_parent() == people, "an entry without a folder at the top of the category")
	var order := _children(people)
	var smart_at := order.find(WikiList.META_SMART + d["ferry"])
	var folder_at := order.find(_meta("people", "Archive"))
	var entry_at := order.find(d["bram"])
	check(smart_at == 0 and folder_at > smart_at and entry_at > folder_at, "smart folders first, then folders, then entries (got %s)" % str(order))
	var places := _item(root, WikiList.META_CAT + "places")
	check(places != null and not _children(places).any(func(m: String) -> bool: return m.begins_with(WikiList.META_FOLDER)), "no folder rows for places")
	check(not WikiFolders.allowed(d["wid"], "places"), "places cannot have folders")
	check(_item(root, _meta("adventure", "Empty")) != null, "an empty folder shows for the GM")
	check(_item(root, _meta("notes", "")) == null, "no row for the top of a category")
	# smart folders: own symbol, name and live count; folded; the entries flat
	var ferry := _item(root, WikiList.META_SMART + d["ferry"])
	check(ferry != null and ferry.get_text(0) == "Ferry folk  1", "a smart folder with its count (got %s)" % (ferry.get_text(0) if ferry != null else "-"))
	check(ferry != null and ferry.collapsed, "a smart folder starts folded")
	check(ferry != null and _children(ferry) == [d["mara"]], "its matching entries")
	eq(_all(root, d["mara"]).size(), 2, "the entry shows in the smart folder and at its own place")
	var all_places := _item(root, WikiList.META_SMART + d["places"])
	check(all_places != null and all_places.get_parent() == places, "smart folders in places too")
	# the own row is marked, not the copy in the smart folder
	list.set_current(d["mara"])
	var sel := _tree(list).get_next_selected(null)
	check(sel != null and not sel.has_meta("smart") and sel.get_parent() == archive, "the entry's own row is marked")
	check(ferry != null and ferry.collapsed, "…and the smart folder stays folded")
	# searching: flat, no folders
	var filt := list.find_child("Filter", true, false) as LineEdit
	filt.text = "o"
	list.refresh()
	root = _tree(list).get_root()
	check(_item(root, _meta("people", "Archive")) == null and _item(root, WikiList.META_SMART + d["ferry"]) == null, "searching: no folder rows")
	check(_own(list, d["mara"]) != null and str(_own(list, d["mara"]).get_parent().get_metadata(0)) == WikiList.META_CAT + "people", "searching: flat")
	filt.text = ""
	# a template chip: folders without a matching entry go
	list.prefs["tpl"] = "npc"
	list.refresh()
	root = _tree(list).get_root()
	check(_item(root, _meta("people", "Archive")) != null and _item(root, _meta("people", "Archive/Old")) == null, "template chip: only folders with matching entries")
	list.prefs.erase("tpl")
	# the category chip: only that category (its folders and smart folders too)
	list.prefs["cat"] = "people"
	list.refresh()
	root = _tree(list).get_root()
	check(_item(root, WikiList.META_CAT + "places") == null and _item(root, WikiList.META_SMART + d["places"]) == null, "category chip: other categories go")
	check(_item(root, _meta("people", "Archive")) != null and _item(root, WikiList.META_SMART + d["ferry"]) != null, "…its own folders stay")
	list.prefs.erase("cat")
	list.refresh()


func test_click(list: WikiList, d: Dictionary) -> void:
	var tree := _tree(list)
	var meta := _meta("people", "Archive")
	var it := _item(tree.get_root(), meta)
	var pos := await _row_pos(tree, it)
	check(pos.x >= 0, "the folder row is on screen")
	var opened: Array = []
	var hook := func(id: String) -> void: opened.append(id)
	list.open_page.connect(hook)
	var before := it.collapsed
	_click(pos)
	await frames(2)
	it = _item(tree.get_root(), meta)
	check(it != null and it.collapsed != before, "a click on a folder row folds / unfolds it")
	check(list.folded.has(meta) == it.collapsed, "…and the list remembers it")
	_click(pos)
	await frames(2)
	it = _item(tree.get_root(), meta)
	check(it != null and it.collapsed == before, "a second click: back")
	var smart := _item(tree.get_root(), WikiList.META_SMART + d["ferry"])
	pos = await _row_pos(tree, smart)
	smart.collapsed = true
	await frames(1)
	_click(pos)
	await frames(2)
	smart = _item(tree.get_root(), WikiList.META_SMART + d["ferry"])
	check(smart != null and not smart.collapsed, "a click unfolds a smart folder")
	check(list.folded.has(WikiList.OPEN_KEY + WikiList.META_SMART + d["ferry"]), "…remembered as unfolded")
	check(opened.is_empty(), "a click on a folder row opens no entry")
	list.open_page.disconnect(hook)
	list.toggle_folder(WikiList.META_SMART + d["ferry"])
	check(not list.folded.has(WikiList.OPEN_KEY + WikiList.META_SMART + d["ferry"]), "toggle_folder folds it again")

# ---------------------------------------------------------------- menus

func test_menus(list: WikiList, d: Dictionary) -> void:
	var cat := _labels(list.menu_items(WikiList.META_CAT + "people"))
	for l: String in ["New entry …", "New folder …", "New smart folder …"]:
		check(cat.has(I18n.t(l)), "category menu: %s" % l)
	var places := _labels(list.menu_items(WikiList.META_CAT + "places"))
	check(not places.has(I18n.t("New folder …")) and places.has(I18n.t("New smart folder …")), "places: smart folders only")
	var folder := _labels(list.menu_items(_meta("people", "Archive")))
	for l: String in ["New entry here …", "New subfolder …", "Rename …", "Show in Finder", "Delete folder …", "Show as gallery", "Print …", "Export as Markdown …"]:
		check(folder.has(I18n.t(l)), "folder menu: %s" % l)
	var smart := _labels(list.menu_items(WikiList.META_SMART + d["ferry"]))
	for l: String in ["Edit …", "Rename …", "Duplicate", "Delete", "Show as gallery", "Print …", "Export as Markdown …"]:
		check(smart.has(I18n.t(l)), "smart folder menu: %s" % l)
	check(_labels(list.menu_items(d["mara"])).has(I18n.t("Move to folder …")), "entry menu: move to folder")
	check(not _labels(list.menu_items(d["town"])).has(I18n.t("Move to folder …")), "a place: no folders to move to")
	# "Show as gallery" asks the view
	var shown: Array = []
	var hook := func(m: String) -> void: shown.append(m)
	list.show_folder.connect(hook)
	_call(list.menu_items(_meta("people", "Archive")), I18n.t("Show as gallery"))
	eq(shown, [_meta("people", "Archive")], "show as gallery: the folder goes to the view")
	list.show_folder.disconnect(hook)
	# the entries of a folder (sub-folders too) and of a smart folder
	var ids := list.folder_pages(_meta("people", "Archive")).map(func(p: Dictionary) -> String: return str(p["id"]))
	check(ids.has(d["mara"]) and ids.has(d["ork"]) and ids.size() == 2, "a folder's entries, sub-folders included")
	eq(list.folder_pages(WikiList.META_SMART + d["ferry"]).map(func(p: Dictionary) -> String: return str(p["id"])), [d["mara"]], "a smart folder's entries")
	eq(list.folder_title(_meta("people", "Archive/Old")), "Old", "a folder's title")

# ---------------------------------------------------------------- folder operations and drag & drop

func test_drops(list: WikiList, d: Dictionary) -> void:
	var wid: String = d["wid"]
	check(list.make_folder("people", "", "Villains"), "a new folder")
	check(not list.make_folder("people", "", "archive"), "a name that is taken (case ignored) is refused")
	check(_item(_tree(list).get_root(), _meta("people", "Villains")) != null, "the new folder has its row")
	check(list.rename_folder("people", "Villains", "Rogues"), "rename")
	check(_item(_tree(list).get_root(), _meta("people", "Rogues")) != null and _item(_tree(list).get_root(), _meta("people", "Villains")) == null, "the row follows the name")
	eq(list.move_to([d["bram"]], "people", "Rogues"), 1, "move to folder")
	check(_own(list, d["bram"]).get_parent() == _item(_tree(list).get_root(), _meta("people", "Rogues")), "…its row is in the folder")
	var page := func(ids: Array) -> Dictionary:
		var x := WikiDrop.page_data(ids)
		x["world_id"] = wid
		return x
	check(list.can_drop_on(_meta("people", "Archive"), page.call([d["bram"]])), "an entry onto a folder of its category")
	check(list.can_drop_on(WikiList.META_CAT + "people", page.call([d["bram"]])), "…and onto its category row (the top)")
	check(not list.can_drop_on(_meta("people", "Archive"), page.call([d["quest"]])), "an entry of another category is refused")
	check(not list.can_drop_on(_meta("people", "Archive"), page.call([d["bram"], d["quest"]])), "a selection with an entry of another category too")
	check(not list.can_drop_on(WikiList.META_CAT + "places", page.call([d["town"]])), "places take no drops")
	check(not list.can_drop_on(WikiList.META_SMART + d["ferry"], page.call([d["bram"]])), "a smart folder takes no drops")
	eq(list.drop_on(WikiList.META_CAT + "people", page.call([d["bram"]])), 1, "dropped onto the category: to the top")
	eq(WikiFolders.rel_of(Notes.get_note(d["bram"])), "", "…out of the folder")
	# a multi-selection
	var root := _tree(list).get_root()
	_own(list, d["bram"]).select(0)
	_own(list, d["mara"]).select(0)
	var sel := list.selected_ids()
	check(sel.has(d["bram"]) and sel.has(d["mara"]), "two rows selected (got %s)" % str(sel))
	eq(list.drop_on(_meta("people", "Rogues"), page.call(sel)), 2, "a multi-selection dropped onto a folder")
	eq(WikiFolders.rel_of(Notes.get_note(d["mara"])), "Rogues", "…both moved")
	# folders onto folders
	var drag := {"type": WikiList.DRAG_FOLDER, "world_id": wid, "cat": "people", "rel": "Rogues", "locked": false}
	check(list.can_drop_on(_meta("people", "Archive"), drag), "a folder onto another folder")
	check(not list.can_drop_on(WikiList.META_CAT + "people", drag), "…not where it is")
	check(not list.can_drop_on(_meta("people", "Rogues"), drag), "…not onto itself")
	check(not list.can_drop_on(_meta("adventure", "Empty"), drag), "…not into another category")
	eq(list.drop_on(_meta("people", "Archive"), drag), 1, "folder moved")
	root = _tree(list).get_root()
	check(_item(root, _meta("people", "Archive/Rogues")) != null, "…its row below the other folder")
	eq(WikiFolders.rel_of(Notes.get_note(d["mara"])), "Archive/Rogues", "…with its entries")
	var into := {"type": WikiList.DRAG_FOLDER, "world_id": wid, "cat": "people", "rel": "Archive", "locked": false}
	check(not list.can_drop_on(_meta("people", "Archive/Rogues"), into), "a folder not into its own sub-folder")
	check(not list.can_drop_on(_meta("people", "Archive"), {"type": WikiList.DRAG_FOLDER, "world_id": wid, "cat": "people", "rel": "Archive/Old", "locked": true}), "a locked folder does not move")
	# delete: entries one level up
	check(list.delete_folder("people", "Archive/Rogues") >= 2, "delete a folder")
	eq(WikiFolders.rel_of(Notes.get_note(d["mara"])), "Archive", "…its entries moved one level up")
	eq(WikiFolders.rel_of(Notes.get_note(d["bram"])), "Archive", "…all of them")
	check(_item(_tree(list).get_root(), _meta("people", "Archive/Rogues")) == null, "…the row is gone")
	list.move_to([d["bram"]], "people", "")
	# the players' view takes no drops
	list.view_cid = d["cid"]
	check(not list.can_drop_on(_meta("people", "Archive"), page.call([d["bram"]])), "players' view: no drops")
	list.view_cid = ""

# ---------------------------------------------------------------- "+"

func test_plus(list: WikiList, wid: String) -> void:
	eq(list.new_direct("notes"), "note", "one template, none switched off: no choice")
	check(list.new_direct("people").is_empty(), "several templates: a choice")
	var made: Array = []
	var hook := func(k: String) -> void: made.append(k)
	list.new_page.connect(hook)
	WikiTpl.set_on(wid, "location", false)
	check(list.new_direct("places").is_empty(), "a switched-off template: a choice even with one switched on")
	var items := list.new_items("places")
	var region_label := I18n.t(str(WikiTpl.get_tpl(wid, "region")["label"]))
	var off_label := I18n.t("%s (off) – switch on and create") % I18n.t(str(WikiTpl.get_tpl(wid, "location")["label"]))
	eq(_labels(items), [region_label, off_label], "switched-on first, then the switched-off ones")
	check(items.has(null), "…with a separator")
	check(_call(items, off_label), "the switched-off item")
	check(WikiTpl.is_on(wid, "location"), "…switches the template on")
	eq(made, ["location"], "…and makes the entry")
	WikiTpl.set_on(wid, "note", false)
	var only_off := list.new_items("notes")
	eq(_labels(only_off), [I18n.t("%s (off) – switch on and create") % I18n.t(str(WikiTpl.get_tpl(wid, "note")["label"]))], "a category with only a switched-off template")
	WikiTpl.set_on(wid, "note", true)
	list.new_page.disconnect(hook)
	# "New entry here …" of a folder: the template, then into the folder
	var into: Array = []
	var hook2 := func(k: String, rel: String) -> void: into.append([k, rel])
	list.new_page_in.connect(hook2)
	var fitems := list.new_items("people", "Archive")
	check(_call(fitems, I18n.t(str(WikiTpl.get_tpl(wid, "npc")["label"]))), "a template of the folder's category")
	eq(into, [["npc", "Archive"]], "new entry here: made for the folder")
	list.new_page_in.disconnect(hook2)
	eq(list.new_direct("notes", "Ideas"), "note", "a notes folder: no choice")

# ---------------------------------------------------------------- save the filter

func test_filter_draft(list: WikiList, wid: String) -> void:
	list.prefs = {"cat": "people", "tag": "villain"}
	(list.find_child("Filter", true, false) as LineEdit).text = "ferry"
	var draft := list.filter_draft()
	eq(str(draft.get("category", "")), "people", "the filter as a smart folder: its category")
	var fields: Array = (draft.get("rules", {}).get("items", []) as Array).map(func(r: Dictionary) -> String: return str(r["field"]))
	check(fields.has("tag") and fields.has("words"), "…tag and words as rules (got %s)" % str(fields))
	check(_labels(list.more_items()).has(I18n.t("Save the current filter as a smart folder …")), "the sort menu offers it")
	list.save_filter()
	var eds := get_tree().root.find_children("*", "WikiSmartEditor", true, false)
	check(not eds.is_empty() and str((eds[0] as WikiSmartEditor).draft["category"]) == "people", "…the rule dialog opens filled in")
	for e: Node in eds:
		var dlg := e.get_parent()
		while dlg != null and not (dlg is AcceptDialog):
			dlg = dlg.get_parent()
		if dlg != null:
			dlg.queue_free()
	list.prefs = {}
	(list.find_child("Filter", true, false) as LineEdit).text = ""
	check(list.filter_draft().is_empty(), "without a category or template: nothing to save")
	list.refresh()
	check(wid != "", "")

# ---------------------------------------------------------------- smart folder operations

func test_smart_ops(list: WikiList, wid: String, d: Dictionary) -> void:
	var copy := list.duplicate_smart(d["ferry"])
	check(not copy.is_empty(), "duplicate")
	await frames(2)
	check(_item(_tree(list).get_root(), WikiList.META_SMART + str(copy["id"])) != null, "…its row (the list follows the world file)")
	check(list.rename_smart(str(copy["id"]), "Boat people"), "rename")
	await frames(2)
	var row := _item(_tree(list).get_root(), WikiList.META_SMART + str(copy["id"]))
	check(row != null and row.get_text(0).begins_with("Boat people"), "…the row shows the new name")
	var before := WikiSmart.list(wid).map(func(f: Dictionary) -> String: return str(f["id"]))
	var gone := list.delete_smart(d["ferry"])
	check(not gone.is_empty() and WikiSmart.get_folder(wid, d["ferry"]).is_empty(), "delete")
	await frames(2)
	check(_item(_tree(list).get_root(), WikiList.META_SMART + d["ferry"]) == null, "…the row goes")
	var bar := list.find_child("UndoBar", true, false) as Control
	var undo := list.find_child("UndoButton", true, false) as Button
	check(bar != null and bar.visible and undo != null, "an undo bar")
	if undo != null:
		undo.pressed.emit()
	await frames(2)
	eq(WikiSmart.list(wid).map(func(f: Dictionary) -> String: return str(f["id"])), before, "undo: back at its place")
	check(_item(_tree(list).get_root(), WikiList.META_SMART + d["ferry"]) != null, "…with its row")
	check(not bar.visible, "…the bar goes")
	WikiSmart.delete_folder(wid, str(copy["id"]))
	list.refresh()

# ---------------------------------------------------------------- review fixes (GM view)

func test_review(list: WikiList, wid: String, cid: String, d: Dictionary) -> void:
	list.show_world(wid, cid, "", "")
	# the GM's "What the players know" print of a smart folder: the players' own evaluation (a held field decides nothing)
	var mara := Notes.get_note(d["mara"])
	mara["extra"]["attitude"] = "friendly"
	Notes.save_note(mara)
	Wiki.set_known(cid, d["mara"], "known")
	Wiki.set_held(cid, d["mara"], "f:attitude", true)
	var friends := WikiSmart.save_folder(wid, {"name": "Friends", "category": "people",
		"rules": {"mode": "and", "items": [{"field": "f:attitude", "op": "is", "value": ["opt/friendly"]}]}})
	var meta := WikiList.META_SMART + str(friends["id"])
	eq(WikiList._ids(list.folder_pages(meta)), [d["mara"]], "print: the GM's evaluation has Mara")
	eq(WikiList._ids(list.folder_pages(meta, cid)), [], "print for the players: their evaluation (the held field) has nobody")
	eq(WikiList._ids(list.folder_pages(_meta("people", "Archive"), cid)), [d["mara"]], "…a normal folder: the entries they know")
	check(_labels(list.menu_items(meta)).has(I18n.t("Export as Markdown …")), "the GM can export a smart folder")
	Wiki.set_held(cid, d["mara"], "f:attitude", false)
	WikiSmart.delete_folder(wid, str(friends["id"]))
	Wiki.set_known(cid, d["mara"], "unknown")
	# navigating to a folder while the list is filtered: the filter that hides it is cleared, the row is marked
	list.refresh()
	list.prefs["cat"] = "places"
	list.refresh()
	check(_item(_tree(list).get_root(), WikiList.META_SMART + d["ferry"]) == null, "filtered: the people's smart folder is not listed")
	list.mark_folder(WikiList.META_SMART + d["ferry"])
	await frames(2)
	check(str(list.prefs.get("cat", "")).is_empty(), "mark_folder: the category chip of another category is cleared")
	var row := _item(_tree(list).get_root(), WikiList.META_SMART + d["ferry"])
	check(row != null and row.is_selected(0) and not row.collapsed, "…the folder row is there, marked and unfolded")
	var search := list.find_child("Filter", true, false) as LineEdit
	search.text = "bram"
	list.refresh()
	check(_item(_tree(list).get_root(), _meta("people", "Archive")) == null, "searching: no folder rows")
	list.mark_folder(_meta("people", "Archive"))
	await frames(2)
	eq(search.text, "", "mark_folder: the filter text is cleared")
	row = _item(_tree(list).get_root(), _meta("people", "Archive"))
	check(row != null and row.is_selected(0), "…the folder row is marked")
	list.prefs["tag"] = "nothing-has-this"
	list.refresh()
	list.mark_folder(_meta("people", "Archive"))
	await frames(2)
	check(not list.prefs.has("tag"), "a tag chip that leaves the folder without an entry is cleared")
	list.set_current("")
	# "Move to folder …" preselects the entry's folder also when its own copy is spelled otherwise
	var npc_dir := WikiScope.folder_for(wid, "npc", "campaign")
	Notes.create_folder(cid, npc_dir + "/archive")
	var camp := Wiki.new_entry(wid, "npc", "Camp Keeper")
	check(WikiScope.move(str(camp["id"]), cid), "move dialog: a campaign entry")
	camp = Notes.get_note(str(camp["id"]))
	Notes.move_note(str(camp["id"]), npc_dir + "/archive")
	eq(WikiFolders.rel_of(Notes.get_note(str(camp["id"]))), "archive", "…in the campaign's copy spelled in lower case")
	list.refresh()
	list.call("_move_dialog", [str(camp["id"])], "people")
	await frames(2)
	var opt: OptionButton = null
	for w: Node in get_tree().root.find_children("*", "AcceptDialog", true, false):
		if (w as AcceptDialog).visible and (w as AcceptDialog).title == I18n.t("Move to folder"):
			opt = w.find_children("*", "OptionButton", true, false)[0] as OptionButton
			eq(str(UI.option_value(opt)), "Archive", "…the dialog preselects the merged folder, not the top")
			w.queue_free()
	check(opt != null, "…the dialog opened")
	Notes.delete_note(str(camp["id"]))
	Notes.delete_folder(cid, npc_dir + "/archive", false)
	list.refresh()

# ---------------------------------------------------------------- the players' view

func test_players(list: WikiList, wid: String, cid: String, d: Dictionary) -> void:
	for id: String in [d["mara"], d["ork"], d["town"], d["bram"]]:
		Wiki.set_known(cid, id, "unknown")
	Wiki.set_known(cid, d["mara"], "known")
	list.show_world(wid, cid, cid, "")
	var root := _tree(list).get_root()
	check(_item(root, _meta("people", "Archive")) != null, "players' view: a folder with an entry they know")
	check(_item(root, _meta("people", "Archive/Old")) == null, "…not one of only entries they do not know")
	check(_item(root, _meta("adventure", "Empty")) == null, "…no empty folder")
	var ferry := _item(root, WikiList.META_SMART + d["ferry"])
	check(ferry != null and ferry.get_text(0) == "Ferry folk  1", "…a smart folder with what they know")
	check(_item(root, WikiList.META_SMART + d["places"]) == null, "…a smart folder of only unknown entries is left out")
	eq(_labels(list.menu_items(_meta("people", "Archive"))), [I18n.t("Show as gallery"), I18n.t("Print …")], "…a folder's menu: only gallery and print (no export of the raw files)")
	check(not _labels(list.menu_items(WikiList.META_SMART + d["ferry"])).has(I18n.t("Delete")), "…no changes to smart folders")
	check(not _labels(list.menu_items(WikiList.META_SMART + d["ferry"])).has(I18n.t("Export as Markdown …")), "…no export of a smart folder")
	eq(ferry.get_tooltip_text(0) if ferry != null else "", "Ferry folk", "…a smart folder's tooltip is its name, not its rules")
	check(list.has_folder(_meta("people", "Archive")) and list.has_folder(WikiList.META_SMART + d["ferry"]), "…has_folder: the folders they see")
	check(not list.has_folder(_meta("people", "Archive/Old")) and not list.has_folder(_meta("adventure", "Empty")), "…has_folder: not a folder hidden from them")
	check(not list.has_folder(WikiList.META_SMART + d["places"]), "…has_folder: not a smart folder hidden from them")
	eq(list.folder_pages(_meta("people", "Archive")).map(func(p: Dictionary) -> String: return str(p["id"])), [d["mara"]], "…a folder's gallery: only what they know")
	Wiki.set_known(cid, d["town"], "rumour")
	list.show_world(wid, cid, cid, "")
	root = _tree(list).get_root()
	check(_item(root, WikiList.META_SMART + d["places"]) != null, "…shown once they heard of a place")
	list.show_world(wid, cid, "", "")

# ---------------------------------------------------------------- the view: navigate to a folder

func test_view(wid: String, cid: String, d: Dictionary) -> void:
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1360, 860)
	add_child(view)
	await frames()
	view.call("open", {"world_id": wid})
	await frames(3)
	var list := view.find_children("*", "WikiList", true, false)[0] as WikiList
	var tree := _tree(list)
	var gallery := view.find_children("*", "WikiGallery", true, false)[0] as WikiGallery
	view.call("open", {"smart_folder": d["ferry"]})
	await frames(3)
	check(gallery.is_visible_in_tree(), "{smart_folder}: the gallery shows")
	eq(gallery.title, "Ferry folk", "…with the folder's name")
	eq(gallery.cards().size(), 1, "…and its entries")
	eq(str(view.call("gallery_folder")), WikiList.META_SMART + d["ferry"], "…of that folder")
	var row := _item(tree.get_root(), WikiList.META_SMART + d["ferry"])
	check(row != null and row.is_selected(0) and not row.collapsed, "…the list marks and unfolds it")
	view.call("open", {"folder": "people|Archive", "world_id": wid})
	await frames(3)
	eq(gallery.title, "Archive", "{folder}: the folder's name")
	var ids := gallery.cards().map(func(b: Button) -> String: return str(b.name).trim_prefix("Card_"))
	check(ids.has(d["mara"]) and ids.has(d["ork"]), "…its entries, sub-folders included (got %s)" % str(ids))
	row = _item(tree.get_root(), _meta("people", "Archive"))
	check(row != null and row.is_selected(0), "…the folder row is marked")
	# the players' view hides a folder of only entries they do not know: its gallery ends, opening it there does not show it
	view.call("open", {"folder": "people|Archive/Old", "world_id": wid})
	await frames(3)
	eq(str(view.call("gallery_folder")), _meta("people", "Archive/Old"), "GM: the gallery of a folder of unknown entries")
	view.call("_set_view", cid)
	await frames(3)
	eq(str(view.call("gallery_folder")), "", "players' view: the gallery of a folder hidden from them ends")
	view.call("open", {"folder": "people|Archive/Old", "world_id": wid})
	await frames(3)
	eq(str(view.call("gallery_folder")), "", "players' view: a hidden folder does not open")
	check(not gallery.is_visible_in_tree(), "…no gallery with its name")
	view.call("open", {"folder": "people|Archive", "world_id": wid})
	await frames(3)
	eq(str(view.call("gallery_folder")), _meta("people", "Archive"), "players' view: a folder they see opens")
	view.call("_set_view", "")
	await frames(2)
	view.call("open", {"folder": "people|Archive", "world_id": wid})
	await frames(3)
	# a refresh keeps the folder's gallery
	view.call("_refresh_all", true)
	await frames(2)
	eq(gallery.title, "Archive", "a refresh keeps the folder's gallery")
	# the list's "Show as gallery" goes the same way
	list.show_folder.emit(WikiList.META_SMART + d["places"])
	await frames(2)
	eq(gallery.title, "All places", "show as gallery from the list")
	# the folder goes while its gallery shows: the gallery ends
	WikiSmart.delete_folder(wid, d["places"])
	await frames(4)
	eq(str(view.call("gallery_folder")), "", "a deleted smart folder: its gallery ends")
	# the gallery button: the listed entries again
	view.call("set_gallery", true)
	await frames(2)
	eq(gallery.title, "", "the gallery button shows the listed entries")
	check(gallery.cards().size() >= 5, "…all of them")
	view.call("set_gallery", false)
	# unknown folders
	view.call("open", {"smart_folder": "nope"})
	await frames(2)
	check(str(view.call("gallery_folder")) != WikiList.META_SMART + "nope", "an unknown smart folder is not shown")
	# opening an entry ends it
	view.call("open", {"folder": "people|Archive"})
	await frames(2)
	view.call("_open_page", d["mara"])
	await frames(2)
	eq(str(view.call("gallery_folder")), "", "opening an entry ends the folder's gallery")
	# a click on the row of the entry that is already open, while a folder's gallery shows: the entry again
	view.call("open", {"folder": "people|Archive"})
	await frames(2)
	var page := view.find_children("*", "WikiPage", true, false)[0] as WikiPage
	list.call("_on_selected", _own(list, d["mara"]))
	await frames(3)
	check(str(view.call("gallery_folder")).is_empty() and page.is_visible_in_tree() and str(page.note.get("id", "")) == d["mara"], "the current entry's row opens it again from a folder's gallery")
	# a new entry inside a folder
	var n: Dictionary = view.call("make_entry", "npc", "Fresh Face", "", "Archive")
	check(not n.is_empty() and WikiFolders.rel_of(Notes.get_note(str(n["id"]))) == "Archive", "a new entry made inside the folder")
	var n2: Dictionary = view.call("make_entry", "npc", "Campaign Face", cid, "Archive")
	check(not n2.is_empty() and str(n2.get("campaign", "")) == cid and WikiFolders.rel_of(Notes.get_note(str(n2["id"]))) == "Archive", "…also for the campaign only")
	view.queue_free()
	await frames(2)

# ---------------------------------------------------------------- the report of a later update

func test_report() -> void:
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	add_child(view)
	await frames(2)
	var old: Variant = WikiMigrate.state().get("report", null)
	var path := App.ws("report-test.json")
	Store.write_json(path, {"version": 1, "backup": "", "after_merge": true, "step10_backup": "x", "seen": true,
		"entries": [{"kind": "population", "text": "“Grauenfels”: population “ca. 12.000” became 12.000", "ids": []}]})
	WikiMerge.set_report_path(path)
	view.call("show_report", true)
	await frames(2)
	var dlg: AcceptDialog = null
	for w: Node in get_tree().root.find_children("*", "AcceptDialog", true, false):
		if (w as AcceptDialog).visible and (w as AcceptDialog).title == I18n.t("What the update changed"):
			dlg = w
	check(dlg != null, "a numbers-only update: its own title")
	if dlg != null:
		var texts: Array = dlg.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)
		check(not texts.has(I18n.t("Undo the merge …")), "…no undo of a merge")
		check(dlg.find_child("NumbersOnly", true, false) != null, "…a line instead")
		dlg.queue_free()
	WikiMerge.set_report_path(str(old) if old != null else "")
	view.queue_free()
	await frames(2)
