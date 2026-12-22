extends Node
## Wiki errors from the GM's run (Dec 2026): a click on a row of the list rebuilt the tree inside its own mouse selection
## ("The tree cannot be cleared during mouse selection events", set_text on null), the picker of a select field indexed
## an empty array (rows reassigned inside a lambda), the template editor rebuilt its tree inside item_selected, and a
## right click opened the page before the menu. Real mouse input goes through the viewport, so the tree's own
## "mouse selection" lock is active as in the app. Also: the caches of the wiki (pages, titles, knowledge, texts,
## templates, graph) give fresh data right after a change.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_bugs_test.gd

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
	var c := Campaigns.create_campaign("Bugs A")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var d := {"wid": wid, "cid": cid}
	var region := Wiki.new_entry(wid, "region", "Nordmark")
	var town := Wiki.new_entry(wid, "location", "Grauenfels")
	var tfull := Notes.get_note(str(town["id"]))
	tfull["extra"]["located_in"] = ["[[Nordmark]]"]
	Notes.save_note(tfull)
	d["region"] = str(region["id"])
	d["town"] = str(town["id"])
	for i in 6:
		var n := Wiki.new_entry(wid, "npc", "Person %d" % i)
		d["npc%d" % i] = str(n["id"])
	var guild := Wiki.new_entry(wid, "faction", "Ferry guild")
	d["guild"] = str(guild["id"])
	var note := Wiki.new_entry(wid, "note", "Loose note")
	d["note"] = str(note["id"])
	test_caches(d)
	await test_list_click(d)
	await test_select(d)
	await test_tpl_editor(d)
	print("wiki_bugs_test: %d failure(s)" % failures)

# ================================================================ caches

func test_caches(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid"]
	var before := Wiki.pages(wid).size()
	var made := Wiki.new_entry(wid, "item", "Silver bell")
	eq(Wiki.pages(wid).size(), before + 1, "a new page is in the list at once (same frame)")
	eq(Wiki.find(wid, "Silver bell"), str(made["id"]), "…and found by its title")
	var n := Notes.get_note(str(made["id"]))
	n["title"] = "Golden bell"
	Notes.save_note(n)
	eq(Wiki.find(wid, "Golden bell"), str(made["id"]), "a renamed page is found by its new title at once")
	eq(Wiki.find(wid, "Silver bell"), "", "…not by the old one")
	var list := Wiki.pages(wid)
	list.clear()
	eq(Wiki.pages(wid).size(), before + 1, "changing the array pages() gave does not change the wiki")
	# knowledge
	eq(Wiki.known(cid, d["town"]), "unknown", "unknown at first")
	Wiki.set_known(cid, d["town"], "rumour")
	eq(Wiki.known(cid, d["town"]), "rumour", "knowledge read fresh after set_known")
	var map := Wiki.known_map(cid)
	map[d["town"]] = "known"
	eq(Wiki.known(cid, d["town"]), "rumour", "changing known_map() does not change what the players know")
	Wiki.set_known(cid, d["town"], "unknown")
	eq(Wiki.known(cid, d["town"]), "unknown", "and back")
	# texts read again after a save (file times count in seconds)
	var e := Notes.list_notes("*").filter(func(x: Dictionary) -> bool: return str(x["id"]) == str(made["id"]))[0] as Dictionary
	var first := WikiText.body_of(e)
	n = Notes.get_note(str(made["id"]))
	n["body"] = first + "\nRings at midnight."
	Notes.save_note(n)
	var e2 := Notes.list_notes("*").filter(func(x: Dictionary) -> bool: return str(x["id"]) == str(made["id"]))[0] as Dictionary
	check(WikiText.body_of(e2).contains("Rings at midnight."), "a text saved twice within a second is read fresh")
	# templates
	var t := WikiTpl.get_tpl(wid, "item")
	t["label"] = "Changed only here"
	check(str(WikiTpl.get_tpl(wid, "item")["label"]) != "Changed only here", "changing a template from get_tpl() does not change the next one")
	var t2 := WikiTpl.get_tpl(wid, "item")
	t2["description"] = "Bells and other things"
	WikiTpl.save_tpl(wid, t2)
	eq(str(WikiTpl.get_tpl(wid, "item")["description"]), "Bells and other things", "a saved template is read fresh")
	# graph: a new relation shows at once; the radius graph is the full graph cut around the page
	var p0 := Notes.get_note(d["npc0"])
	p0["extra"]["lives_in"] = ["[[Grauenfels]]"]
	p0["body"] = "Knows [[Person 1]]."
	Notes.save_note(p0)
	var full := WikiGraphData.build(wid, {})
	check((full["edges"] as Array).any(func(ed: Dictionary) -> bool: return str(ed["a"]) == d["npc0"] and str(ed["b"]) == d["town"] and str(ed["rel"]) == "lives_in"), "a new relation is an edge at once")
	check((full["edges"] as Array).any(func(ed: Dictionary) -> bool: return str(ed["a"]) == d["npc0"] and str(ed["b"]) == d["npc1"] and bool(ed["link"])), "a new link in the text is an edge at once")
	for r: int in [1, 2]:
		var near := WikiGraphData.around(d["town"], full["edges"], r)
		var cut := WikiGraphData.build(wid, {"center": d["town"], "radius": r})
		var want_nodes: Array = (full["nodes"] as Array).filter(func(nd: Dictionary) -> bool: return near.has(str(nd["id"]))).map(func(nd: Dictionary) -> String: return str(nd["id"]))
		var want_edges: Array = (full["edges"] as Array).filter(func(ed: Dictionary) -> bool: return near.has(str(ed["a"])) and near.has(str(ed["b"]))).map(func(ed: Dictionary) -> String: return "%s>%s>%s" % [ed["a"], ed["b"], ed["rel"]])
		eq((cut["nodes"] as Array).map(func(nd: Dictionary) -> String: return str(nd["id"])), want_nodes, "radius %d: the same pages as the full graph around it" % r)
		var got_edges: Array = (cut["edges"] as Array).map(func(ed: Dictionary) -> String: return "%s>%s>%s" % [ed["a"], ed["b"], ed["rel"]])
		got_edges.sort()
		want_edges.sort()
		eq(got_edges, want_edges, "radius %d: the same connections" % r)

# ================================================================ the list: clicks

func test_list_click(d: Dictionary) -> void:
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1360, 860)
	add_child(view)
	await frames()
	view.call("open", {"world_id": d["wid"]})
	await frames(4)
	var list := view.find_children("*", "WikiList", true, false)[0] as WikiList
	var tree := list.find_child("WikiTree", true, false) as Tree
	var page := view.find_children("*", "WikiPage", true, false)[0] as WikiPage
	var rows := _count(tree.get_root())
	check(rows > 8, "the list has its rows")
	# left click (real mouse input: the tree's mouse selection lock is on while it emits)
	var before := list.refreshes
	var pos := await _row_pos(tree, d["npc2"])
	check(pos.x >= 0, "the row is on screen")
	_click(pos, MOUSE_BUTTON_LEFT)
	eq(list.refreshes, before, "a click does not build the list inside the tree's selection")
	await frames(2)
	eq(str(page.note.get("id", "")), d["npc2"], "a click opens the entry")
	eq(_count(tree.get_root()), rows, "the list keeps all its rows")
	eq(list.refreshes, before, "opening an entry of the same list does not build it again")
	eq(list.selected_ids(), [d["npc2"]], "the clicked row is marked")
	# a click on a place row (nested below its region)
	pos = await _row_pos(tree, d["town"])
	_click(pos, MOUSE_BUTTON_LEFT)
	await frames(2)
	eq(str(page.note.get("id", "")), d["town"], "a nested row opens too")
	eq(_count(tree.get_root()), rows, "rows still all there")
	# ctrl click: a second row joins the selection, the selection stays when the entry opens
	pos = await _row_pos(tree, d["npc3"])
	_click(pos, MOUSE_BUTTON_LEFT, true)
	await frames(2)
	var sel := list.selected_ids()
	check(sel.has(d["town"]) and sel.has(d["npc3"]), "ctrl click: two rows selected (got %s)" % str(sel))
	# right click on a row of the selection: the menu only, the selection stays, no page opens
	var shown := str(page.note.get("id", ""))
	pos = await _row_pos(tree, d["town"])
	before = list.refreshes
	_click(pos, MOUSE_BUTTON_RIGHT)
	await frames(2)
	eq(str(page.note.get("id", "")), shown, "a right click does not open the entry")
	eq(list.selected_ids().size(), 2, "a right click keeps the selection")
	eq(list.refreshes, before, "a right click does not build the list")
	var menu := _menu()
	check(menu != null and _menu_has(menu, I18n.t("Move to folder …")), "a right click shows the menu of the row")
	_close_menus()
	# right click on a row outside the selection: its own menu, selection untouched
	pos = await _row_pos(tree, d["npc4"])
	_click(pos, MOUSE_BUTTON_RIGHT)
	await frames(2)
	check(_menu() != null and _menu_has(_menu(), I18n.t("Open")), "the menu of another row")
	eq(str(page.note.get("id", "")), shown, "…still no page opened")
	check(list.selected_ids().has(d["town"]) and not list.selected_ids().has(d["npc4"]), "…and the selection stays as it was")
	_close_menus()
	# an unchanged list is not built again; a changed title is
	before = list.refreshes
	list.show_world(d["wid"], d["cid"], "", d["town"])
	eq(list.refreshes, before, "show_world with nothing changed: no rebuild")
	var n := Notes.get_note(d["npc5"])
	n["title"] = "Person five"
	Notes.save_note(n)
	await frames(3)
	check(list.refreshes > before, "a changed title builds the list again")
	check(_texts(tree.get_root()).has("Person five"), "…with the new title")
	# refresh() asked for inside a signal of the tree waits until the signal is over
	var cat := tree.get_root().get_first_child()
	var asked := [0]
	var hook := func() -> void:
		asked[0] = list.refreshes
		list.refresh()
	list.folded_changed.connect(hook)
	before = list.refreshes
	cat.collapsed = not cat.collapsed
	eq(list.refreshes, before, "refresh() inside the tree's signal is deferred")
	await frames(2)
	check(list.refreshes > before, "…and runs right after")
	list.folded_changed.disconnect(hook)
	# autosave of a field the list does not show: no rebuild
	view.call("open", {"page_id": d["npc1"]})
	await frames(3)
	view.call("_toggle_edit")
	await frames(2)
	var occ := page.find_child("Field_occupation", true, false) as LineEdit
	check(occ != null, "a field in edit mode")
	if occ != null:
		before = list.refreshes
		occ.text = "Ferryman"
		occ.text_changed.emit(occ.text)
		page.save_now()
		await frames(3)
		eq(str(Wiki.field(Notes.get_note(d["npc1"]), "occupation")), "Ferryman", "the field is saved")
		eq(list.refreshes, before, "saving a field the list does not show does not build the list")
	view.call("_toggle_edit")
	await frames(2)
	view.queue_free()
	await frames(2)

# ================================================================ select field picker

func test_select(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var page := Notes.get_note(d["npc0"])
	var tpl := WikiTpl.get_tpl(wid, "npc")
	var ctx := WikiSource.Ctx.new(wid, d["cid"], page, tpl)
	var field := {"key": "friends", "label": "Friends", "type": "select", "multi": false, "max": 0, "add_option": true, "create": false,
		"default": {}, "sources": [{"kind": "wiki", "templates": ["npc"], "categories": [], "where": []}], "rel": "", "reverse": false}
	var sel := WikiSelect.new().setup(ctx, field, [])
	sel.position = Vector2(20, 20)
	sel.size = Vector2(400, 40)
	add_child(sel)
	var got: Array = []
	sel.changed.connect(func(r: Array) -> void: got.append(r))
	await frames(2)
	sel.open_picker()
	await frames(2)
	var popup := sel.find_children("*", "PopupPanel", true, false)
	check(not popup.is_empty(), "the picker opens")
	var il := _item_list(sel)
	check(il != null and il.item_count > 2, "the picker lists the candidates")
	if il == null:
		return
	var label := il.get_item_text(1)
	il.item_clicked.emit(1, Vector2(10, 10), MOUSE_BUTTON_LEFT)
	await frames(2)
	eq(sel.refs.size(), 1, "a click on a candidate picks it (no out-of-bounds)")
	check(not sel.refs.is_empty() and WikiSource.label_of(ctx, str(sel.refs[0])) == label, "…the one clicked")
	eq(got.size(), 1, "changed emitted once")
	# several values: the picker stays open, a double click picks once
	field["multi"] = true
	var multi := WikiSelect.new().setup(ctx, field, [])
	multi.position = Vector2(20, 80)
	multi.size = Vector2(400, 40)
	add_child(multi)
	await frames(1)
	multi.open_picker()
	await frames(2)
	var il2 := _item_list(multi)
	il2.item_clicked.emit(0, Vector2(10, 10), MOUSE_BUTTON_LEFT)
	il2.item_activated.emit(0)                       # the second click of a double click
	await frames(2)
	eq(multi.refs.size(), 1, "a double click picks once")
	var still := _item_list(multi)
	check(still != null and is_instance_valid(still) and still.is_visible_in_tree(), "several values: the picker stays open after a pick")
	if still != null:
		still.item_clicked.emit(2, Vector2(10, 10), MOUSE_BUTTON_LEFT)
		await frames(2)
		eq(multi.refs.size(), 2, "…and picks a second value")
		still.item_activated.emit(3)                 # Enter on a row
		await frames(2)
		eq(multi.refs.size(), 3, "Enter picks too")
		# a double click in a multi field: both presses arrive as clicks (the second with item_activated) – one pick
		var dbl := _item_list(multi)
		if dbl != null and dbl.item_count > 4:
			dbl.item_clicked.emit(4, Vector2(10, 10), MOUSE_BUTTON_LEFT)
			await frames(1)
			var dbl2 := _item_list(multi)
			dbl2.item_clicked.emit(4, Vector2(10, 10), MOUSE_BUTTON_LEFT)
			dbl2.item_activated.emit(4)
			await frames(2)
			eq(multi.refs.size(), 4, "a double click in a multi field picks the row (it is not undone by the second press)")
	# search + Enter picks the first hit
	var one := WikiSelect.new().setup(ctx, {"key": "x", "label": "X", "type": "select", "multi": false, "max": 0, "add_option": false, "create": false,
		"default": {}, "sources": [{"kind": "wiki", "templates": ["location"], "categories": [], "where": []}], "rel": "", "reverse": false}, [])
	add_child(one)
	await frames(1)
	one.open_picker()
	await frames(1)
	var search := one.find_children("*", "LineEdit", true, false)[0] as LineEdit
	search.text = "grau"
	search.text_changed.emit("grau")
	search.text_submitted.emit("grau")
	await frames(1)
	eq(one.refs, ["wiki/" + str(d["town"])], "search + Enter picks the first hit")
	for n: Node in [sel, multi, one]:
		n.queue_free()
	await frames(2)

# ================================================================ template editor

func test_tpl_editor(d: Dictionary) -> void:
	var ed := WikiTplEditor.new()
	ed.wid = d["wid"]
	ed.position = Vector2(0, 0)
	ed.size = Vector2(1000, 620)
	add_child(ed)
	ed.select("npc")
	await frames(3)
	var tree := ed.find_child("Templates", true, false) as Tree
	var root := tree.get_root()
	var item := _find(root, "t:location")
	check(item != null, "the template row")
	var pos := await _row_pos(tree, "t:location")
	check(pos.x >= 0, "the template row is on screen")
	var was_on := WikiTpl.is_on(d["wid"], "location")
	_click(pos, MOUSE_BUTTON_LEFT)
	await frames(2)
	eq(ed.key, "location", "a click shows the template")
	eq(WikiTpl.is_on(d["wid"], "location"), was_on, "a click on the name does not switch the template on / off")
	check(_find(tree.get_root(), "t:location").is_checked(0) == was_on, "…and its box shows it")
	# a click on the box switches it
	var box_x: float = ed.call("_check_end", _find(tree.get_root(), "t:location")) - tree.get_theme_icon("checked").get_width() / 2.0 - 6.0
	var local := tree.get_global_transform().affine_inverse() * pos
	_click(tree.get_global_transform() * Vector2(box_x, local.y), MOUSE_BUTTON_LEFT)
	await frames(2)
	eq(WikiTpl.is_on(d["wid"], "location"), not was_on, "a click on the box switches the template")
	_click(tree.get_global_transform() * Vector2(box_x, local.y), MOUSE_BUTTON_LEFT)
	await frames(2)
	eq(WikiTpl.is_on(d["wid"], "location"), was_on, "…and back")
	check(tree.get_root() == root, "the tree is not rebuilt for it")
	check(_find(tree.get_root(), "t:location") != null and _find(tree.get_root(), "t:location").is_selected(0), "the row stays selected")
	# select by code (emits item_selected): the same
	_find(tree.get_root(), "t:faction").select(0)
	await frames(2)
	eq(ed.key, "faction", "selecting a row shows its template")
	check(tree.get_root() == root, "still the same tree")
	# a rebuild asked for inside the tree's signal waits
	ed.call("_guard", func() -> void: ed.call("_fill_tree"))
	check(tree.get_root() == root, "no rebuild inside a signal of the tree")
	await frames(2)
	check(tree.get_root() != root and _find(tree.get_root(), "t:faction") != null, "…the deferred rebuild came")
	ed.queue_free()
	await frames(2)

# ================================================================ helpers

func _row_pos(tree: Tree, meta: String) -> Vector2:
	var it := _find(tree.get_root(), meta)
	if it == null:
		return Vector2(-1, -1)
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


func _click(pos: Vector2, button: MouseButton, ctrl: bool = false) -> void:
	var move := InputEventMouseMotion.new()
	move.position = pos
	move.global_position = pos
	get_viewport().push_input(move)
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = pressed
		e.position = pos
		e.global_position = pos
		e.ctrl_pressed = ctrl
		e.meta_pressed = ctrl
		e.button_mask = (MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if pressed else 0
		get_viewport().push_input(e)


func _find(it: TreeItem, meta: String) -> TreeItem:
	if it == null:
		return null
	var c := it.get_first_child()
	while c != null:
		if str(c.get_metadata(0)) == meta:
			return c
		var f := _find(c, meta)
		if f != null:
			return f
		c = c.get_next()
	return null


func _count(it: TreeItem) -> int:
	if it == null:
		return 0
	var n := 0
	var c := it.get_first_child()
	while c != null:
		n += 1 + _count(c)
		c = c.get_next()
	return n


func _texts(it: TreeItem) -> Array:
	var out: Array = []
	if it == null:
		return out
	var c := it.get_first_child()
	while c != null:
		out.append(c.get_text(0))
		out.append_array(_texts(c))
		c = c.get_next()
	return out


func _menu() -> PopupMenu:
	for m: Node in get_tree().root.find_children("*", "PopupMenu", true, false):
		if (m as PopupMenu).visible:
			return m as PopupMenu
	return null


func _menu_has(m: PopupMenu, text: String) -> bool:
	for i in m.item_count:
		if m.get_item_text(i) == text:
			return true
	return false


func _close_menus() -> void:
	for m: Node in get_tree().root.find_children("*", "PopupMenu", true, false):
		(m as PopupMenu).hide()


func _item_list(n: Node) -> ItemList:
	var found := n.find_children("*", "ItemList", true, false)
	return found[0] as ItemList if not found.is_empty() else null
