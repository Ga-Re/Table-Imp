extends Node
## Speed of the wiki on a big world (~400 entries: NPCs with their NPC documents, places nested with "lies in", notes in
## folders, factions, quests, items, events, a few campaigns). Prints the times in ms of what the GM does:
## open the wiki, click a row of the list, right-click a row, the list refresh, an NPC page and a place page, a field edit
## with its autosave, switching edit mode — and of the helpers behind them. Fails only on very slow paths (headless
## numbers vary with the machine).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_speed_test.gd

const LIMIT_MS := 250.0                  # a click / right-click / page must stay well below this (aim: < 100 ms)

var failures := 0
var _times: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	get_window().size = Vector2i(1400, 900)
	var t0 := Time.get_ticks_msec()
	var d := _seed()
	print("wiki_speed: seeded %d entries in %d ms" % [Wiki.pages(d["wid"]).size(), Time.get_ticks_msec() - t0])
	_helpers(d)
	# once per run (not the wiki's): the section names of all languages (I18n catalogs); the first page would pay it
	_ms("language catalogs (once per run)", func() -> Variant: return WikiSections._names("Relations##tab"))
	await _view(d)
	print("wiki_speed: ---- times (ms)")
	for row: Array in _times:
		print("wiki_speed: %-38s %8.1f" % [row[0], row[1]])
	print("wiki_speed_test: %d failure(s)" % failures)


func _ms(label: String, fn: Callable) -> Variant:
	var t := Time.get_ticks_usec()
	var r: Variant = fn.call()
	var ms := (Time.get_ticks_usec() - t) / 1000.0
	_times.append([label, ms])
	return r


func _record(label: String, ms: float) -> void:
	_times.append([label, ms])

# ================================================================ seeding

func _seed() -> Dictionary:
	var c := Campaigns.create_campaign("Speed A")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var c2 := Campaigns.create_campaign("Speed B")
	Wiki.set_world(str(c2["id"]), wid)
	var c3 := Campaigns.create_campaign("Speed C")
	Wiki.set_world(str(c3["id"]), wid)
	var regions: Array = []
	for i in 8:
		regions.append(_page(wid, "region", "Region %d" % i, "A wide land number %d." % i))
	var places: Array = []
	for i in 60:
		var parent: Dictionary = regions[i % regions.size()] if i < 30 else places[i - 30]
		var p := _page(wid, "location", "Place %d" % i, "A place. It lies in [[%s]]." % parent["title"], {"located_in": ["[[%s]]" % parent["title"]]})
		places.append(p)
	var factions: Array = []
	for i in 20:
		factions.append(_page(wid, "faction", "Faction %d" % i, "A faction with a seat in [[Place %d]]." % i, {"seat": ["[[Place %d]]" % i]}))
	var npcs: Array = []
	for i in 120:
		var n := Wiki.new_entry(wid, "npc", "Person %d" % i)
		var full := Notes.get_note(str(n["id"]))
		full["extra"]["lives_in"] = ["[[Place %d]]" % (i % 60)]
		full["extra"]["member_of"] = ["[[Faction %d]]" % (i % 20)]
		full["extra"]["occupation"] = "Trader"
		full["extra"]["summary"] = "Person number %d of the speed test." % i
		full["body"] = "Person %d knows [[Person %d]] and travels to Place %d.\n\n## Relations\n- **Allied with** [[Person %d]]\n" % [i, (i + 1) % 120, (i + 7) % 60, (i + 3) % 120]
		full["tags"] = ["speed", "t%d" % (i % 5)]
		Notes.save_note(full)
		npcs.append(full)
	for i in 30:
		_page(wid, "quest", "Quest %d" % i, "Find [[Person %d]] in [[Place %d]]." % [i, i], {"giver": ["[[Person %d]]" % i], "quest_place": ["[[Place %d]]" % i]})
	for i in 30:
		_page(wid, "item", "Item %d" % i, "An item.", {"owner": ["[[Person %d]]" % i], "located_in": ["[[Place %d]]" % (i % 60)]})
	for i in 20:
		_page(wid, "event", "Event %d" % i, "Something happened to [[Person %d]].", {"involved": ["[[Person %d]]" % i, "[[Faction %d]]" % (i % 20)]})
	var world_folder := str(Wiki.get_world(wid).get("folder", ""))
	var notes_dir := world_folder + "/" + str(WikiTplStd.FOLDERS["note"])
	for i in 110:
		var n := Wiki.new_entry(wid, "note", "Note %d" % i)
		var full := Notes.get_note(str(n["id"]))
		full["body"] = "A note about Person %d and [[Place %d]]." % [i % 120, i % 60]
		Notes.save_note(full)
		if i % 3 != 0:
			Notes.move_note(str(n["id"]), notes_dir + "/Folder %d" % (i % 6) + ("/Sub %d" % (i % 2) if i % 4 == 0 else ""))
	for i in 12:
		Wiki.new_entry(wid, "note", "Campaign note %d" % i, cid)
	for i in 30:
		Wiki.set_known(cid, str(npcs[i]["id"]), "known" if i % 2 == 0 else "rumour")
	for i in 20:
		Wiki.set_known(cid, str(places[i]["id"]), "known")
	return {"wid": wid, "cid": cid, "npc": str(npcs[5]["id"]), "place": str(places[3]["id"]), "region": str(regions[1]["id"]),
		"npc2": str(npcs[17]["id"]), "npc3": str(npcs[40]["id"])}


func _page(wid: String, kind: String, title: String, body: String, extra: Dictionary = {}) -> Dictionary:
	var n := Wiki.create_page(wid, kind, title, body)
	if not extra.is_empty():
		var full := Notes.get_note(str(n["id"]))
		for k: String in extra:
			full["extra"][k] = extra[k]
		Notes.save_note(full)
		return full
	return n

# ================================================================ helpers alone

func _helpers(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var cid: String = d["cid"]
	var npc := Notes.get_note(d["npc"])
	var place := Notes.get_note(d["place"])
	_ms("Notes.list_notes", func() -> Variant: return Notes.list_notes("*"))
	_ms("Wiki.pages", func() -> Variant: return Wiki.pages(wid))
	_ms("Wiki.pages (2nd)", func() -> Variant: return Wiki.pages(wid))
	_ms("Wiki.known x400", func() -> Variant:
		for p: Dictionary in Wiki.pages(wid):
			Wiki.known(cid, str(p["id"]))
		return null)
	_ms("WikiTpl.get_tpl x50", func() -> Variant:
		for i in 50:
			WikiTpl.get_tpl(wid, "npc")
		return null)
	_ms("WikiTpl.categories x50", func() -> Variant:
		for i in 50:
			WikiTpl.categories(wid)
		return null)
	_ms("Wiki.find x50", func() -> Variant:
		for i in 50:
			Wiki.find(wid, "Place %d" % i)
		return null)
	_ms("Wiki.reverse (npc)", func() -> Variant: return Wiki.reverse(npc))
	_ms("WikiRelations.reverse (npc)", func() -> Variant: return WikiRelations.reverse(npc))
	_ms("WikiText.mentions (npc)", func() -> Variant: return WikiText.mentions(npc))
	_ms("WikiText.mentions (place)", func() -> Variant: return WikiText.mentions(place))
	_ms("WikiGraphData.build (r1)", func() -> Variant: return WikiGraphData.build(wid, {"center": d["npc"], "radius": 1}))
	_ms("WikiGraphData.build (r1, 2nd)", func() -> Variant: return WikiGraphData.build(wid, {"center": d["place"], "radius": 1}))
	_ms("WikiGraphData.build (whole world)", func() -> Variant: return WikiGraphData.build(wid, {}))
	_ms("WikiGraphData.build (players)", func() -> Variant: return WikiGraphData.build(wid, {"cid": cid}))
	var ctx := WikiSource.Ctx.new(wid, cid, place, WikiTpl.get_tpl(wid, "location"))
	_ms("WikiComputed residents", func() -> Variant: return WikiComputed.rows(ctx, place, "residents"))
	_ms("WikiComputed region_places", func() -> Variant: return WikiComputed.rows(ctx, Notes.get_note(d["region"]), "region_places"))

# ================================================================ the view

func _view(d: Dictionary) -> void:
	var wid: String = d["wid"]
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1360, 860)
	var t := Time.get_ticks_usec()
	add_child(view)
	view.call("open", {"world_id": wid})
	_record("WikiView open (sync)", (Time.get_ticks_usec() - t) / 1000.0)
	await frames(2)
	_record("WikiView open (+2 frames)", (Time.get_ticks_usec() - t) / 1000.0)
	await frames(3)
	var list := view.find_children("*", "WikiList", true, false)[0] as WikiList
	var tree := list.find_child("WikiTree", true, false) as Tree
	var page := view.find_children("*", "WikiPage", true, false)[0] as WikiPage
	_ms("WikiList.refresh", func() -> Variant:
		list.refresh()
		return null)
	_ms("  list: filter chips", func() -> Variant: return list.call("_fill_chips"))
	_ms("  list: signature (skip check)", func() -> Variant: return list.call("_signature"))
	var home := view.find_children("*", "WikiHome", true, false)[0] as WikiHome
	_ms("WikiHome.show_world", func() -> Variant:
		home.show_world(wid, "")
		return null)
	await frames(2)
	# a left click on a row (real mouse input through the viewport)
	for id: String in [d["npc"], d["place"], d["npc2"]]:
		var pos := await _row_pos(tree, id)
		check(pos.x >= 0, "the row of %s is on screen" % id)
		if pos.x < 0:
			continue
		var tc := Time.get_ticks_usec()
		_click(pos, MOUSE_BUTTON_LEFT)
		var sync_ms := (Time.get_ticks_usec() - tc) / 1000.0
		await get_tree().process_frame
		var full_ms := (Time.get_ticks_usec() - tc) / 1000.0
		_record("click row %s (sync)" % Wiki.kind_of(Notes.get_note(id)), sync_ms)
		_record("click row %s (+1 frame)" % Wiki.kind_of(Notes.get_note(id)), full_ms)
		check(str(page.note.get("id", "")) == id, "a click opens the entry")
		check(full_ms < LIMIT_MS, "a click on a row is quick (%.1f ms)" % full_ms)
		await frames(2)
	# a right click on another row: the menu only
	var rpos := await _row_pos(tree, d["npc3"])
	if rpos.x >= 0:
		var shown := str(page.note.get("id", ""))
		var tr0 := Time.get_ticks_usec()
		_click(rpos, MOUSE_BUTTON_RIGHT)
		_record("right-click row (sync)", (Time.get_ticks_usec() - tr0) / 1000.0)
		await get_tree().process_frame
		var r_ms := (Time.get_ticks_usec() - tr0) / 1000.0
		_record("right-click row (+1 frame, menu)", r_ms)
		check(r_ms < LIMIT_MS, "a right click is quick (%.1f ms)" % r_ms)
		check(str(page.note.get("id", "")) == shown, "a right click does not open the entry")
		for m: Node in get_tree().root.find_children("*", "PopupMenu", true, false):
			(m as PopupMenu).hide()
	await frames(2)
	# pages directly
	var npc := Notes.get_note(d["npc"])
	var place := Notes.get_note(d["place"])
	_ms("WikiPage.show_page npc", func() -> Variant:
		page.show_page(npc, "", d["cid"], false)
		return null)
	_ms("WikiPage.show_page place", func() -> Variant:
		page.show_page(place, "", d["cid"], false)
		return null)
	_ms("WikiPage.show_page npc (players)", func() -> Variant:
		page.show_page(npc, d["cid"], d["cid"], false)
		return null)
	await _parts(page, npc)
	await _parts(page, place)
	view.call("open", {"page_id": d["npc"]})
	await frames(3)
	# edit mode and a field with its autosave
	_ms("toggle edit on", func() -> Variant:
		view.call("_toggle_edit")
		return null)
	await frames(2)
	var occ := page.find_child("Field_occupation", true, false) as LineEdit
	check(occ != null, "the occupation field in edit mode")
	if occ != null:
		var rows_before := _count(tree.get_root())
		var marker := tree.get_root().get_first_child()
		_ms("field keystroke", func() -> Variant:
			occ.text = "Smith"
			occ.text_changed.emit(occ.text)
			return null)
		var ts := Time.get_ticks_usec()
		page.save_now()
		var save_ms := (Time.get_ticks_usec() - ts) / 1000.0
		await get_tree().process_frame
		_record("autosave (sync)", save_ms)
		_record("autosave (+1 frame)", (Time.get_ticks_usec() - ts) / 1000.0)
		check(str(Wiki.field(Notes.get_note(d["npc"]), "occupation")) == "Smith", "the field is saved")
		check(_count(tree.get_root()) == rows_before, "the list keeps its rows")
		check(tree.get_root().get_first_child() == marker, "a field that does not show in the list does not rebuild the list")
	_ms("toggle edit off", func() -> Variant:
		view.call("_toggle_edit")
		return null)
	await frames(2)
	view.queue_free()
	await frames(2)


## The parts of a page (header, tab bar with its counts, profile box, the graph around it, links & mentions).
func _parts(page: WikiPage, n: Dictionary) -> void:
	page.show_page(n, "", page.cid, false)
	await frames(1)
	var k := Wiki.kind_of(n)
	var tabs: Array = page.call("_tabs")
	_ms("  %s: tab bar with counts" % k, func() -> Variant: return page.call("_tab_bar", tabs))
	_ms("  %s: profile box" % k, func() -> Variant: return page.call("_profile"))
	_ms("  %s: graph around it" % k, func() -> Variant: return page.call("_neighbours"))
	_ms("  %s: links & mentions tab" % k, func() -> Variant: return page.call("_section", "refs"))


## Where a row is on screen (global position), x = -1: not found.
func _row_pos(tree: Tree, id: String) -> Vector2:
	var it := _find(tree.get_root(), id)
	if it == null:
		return Vector2(-1, -1)
	var up := it.get_parent()
	while up != null:
		up.collapsed = false
		up = up.get_parent()
	tree.scroll_to_item(it)
	await get_tree().process_frame
	await get_tree().process_frame
	var x := 60.0
	var y := 2.0
	while y < tree.size.y:
		if tree.get_item_at_position(Vector2(x, y)) == it:
			return tree.get_global_transform() * Vector2(x, y + 2)
		y += 3.0
	return Vector2(-1, -1)


func _click(pos: Vector2, button: MouseButton) -> void:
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
		e.button_mask = (MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if pressed else 0
		get_viewport().push_input(e)


func _find(it: TreeItem, id: String) -> TreeItem:
	if it == null:
		return null
	var c := it.get_first_child()
	while c != null:
		if str(c.get_metadata(0)) == id:
			return c
		var f := _find(c, id)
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
