extends Node
## Review of the people view removal (December 2026): the Monster area of an empty compendium (no source, no own enemy)
## still offers a way to make an enemy; "/monster:" lists at once; a row clicked in the wiki list opens even when the wiki
## view refreshes in the same frame; the character sheet on a pc page is not rebuilt by its own autosave; "Duplicate" in
## the sheet and in the NPC dialog opens the copy's page.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/people_review_test.gd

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
	I18n.setup("en")
	get_window().size = Vector2i(1400, 900)
	get_tree().root.theme = AppTheme.build()
	await _t_empty_monsters()                    # first: the workspace has no source and no own enemy yet
	_t_slash_monster()
	var c := Campaigns.create_campaign("Review")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	await _t_list_click_during_refresh(wid, cid)
	await _t_sheet_autosave(wid, cid)
	await _t_sheet_duplicate(wid, cid)
	await _t_npc_duplicate(wid, cid)
	print("people_review_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- compendium without anything

func _t_empty_monsters() -> void:
	check(Compendium.sources().is_empty() and Compendium.count() == 0 and CompEnemies.count() == 0, "precondition: no source, no own enemy")
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	add_child(view)
	await frames(3)
	view.call("open", {"type": "monster"})
	await frames(4)
	eq(str(view.get("_type")), "monster", "empty workspace: a monster link opens the Monster area")
	check((view.get("_type_buttons") as Dictionary).has("monster"), "…its pill is there at 0")
	check((view.get("_own_btn") as Button).is_visible_in_tree(), "…with “+ Own entry”")
	var link := (view.get("_list_empty_box") as Node).find_child("NewEnemy", true, false) as Button
	check(link != null and link.is_visible_in_tree(), "…and “New enemy” in the empty list")
	view.call("open", {})
	await frames(3)
	eq(str(view.get("_type")), "monster", "a plain open keeps the Monster area")
	if link != null:
		link.pressed.emit()
		await frames(4)
		var ref := str(view.call("editing_ref"))
		check(ref.begins_with("lib:") and CompEnemies.count() == 1, "“New enemy” makes an own enemy with its editor open (%s)" % ref)
		view.call("flush")
		if ref.begins_with("lib:"):
			EnemyDB.delete_custom(EnemyDB.ref_id(ref))
			CompEnemies.invalidate()
	view.queue_free()
	await frames(2)

# ---------------------------------------------------------------- slash menu

func _t_slash_monster() -> void:
	var it := EnemyDB.create_custom("Review Gnoll")
	CompEnemies.invalidate()
	var titles := AppLinks.search("monster:").map(func(r: Dictionary) -> String: return str(r["title"]))
	check(titles.has("Review Gnoll"), "“/monster:” lists own enemies at once (got %s)" % str(titles))
	titles = AppLinks.search("monster:gn").map(func(r: Dictionary) -> String: return str(r["title"]))
	check(titles.has("Review Gnoll"), "“/monster:gn” finds it too")
	EnemyDB.delete_custom(str(it["id"]))
	CompEnemies.invalidate()

# ---------------------------------------------------------------- wiki list

func _t_list_click_during_refresh(wid: String, cid: String) -> void:
	var a := Wiki.new_entry(wid, "npc", "Alpha Person")
	var b := Wiki.new_entry(wid, "npc", "Beta Person")
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1360, 860)
	add_child(view)
	await frames()
	view.call("open", {"page_id": str(a["id"])})
	await frames(3)
	var list := view.find_children("*", "WikiList", true, false)[0] as WikiList
	var page := view.find_children("*", "WikiPage", true, false)[0] as WikiPage
	eq(str(page.note.get("id", "")), str(a["id"]), "Alpha is open")
	var tree := list.find_child("WikiTree", true, false) as Tree
	var row := _find(tree.get_root(), str(b["id"]))
	check(row != null, "Beta has a row")
	if row != null:
		# the click on Beta; a refresh that was queued before it (e.g. a field saved on focus exit) runs first
		row.select(0)
		list.call("_on_selected", row)
		view.call("_refresh_all", true)
		await frames(3)
		eq(str(page.note.get("id", "")), str(b["id"]), "the click opens Beta although the view refreshed in between")
		eq(list.page_id, str(b["id"]), "…and the list marks Beta")
	view.queue_free()
	await frames(2)


func _find(it: TreeItem, id: String) -> TreeItem:
	if it == null:
		return null
	if str(it.get_metadata(0)) == id:
		return it
	var c := it.get_first_child()
	while c != null:
		var f := _find(c, id)
		if f != null:
			return f
		c = c.get_next()
	return null

# ---------------------------------------------------------------- character sheet on the pc page

func _pc_view(wid: String, cid: String, title: String) -> Array:
	var pc := Wiki.new_entry(wid, "pc", title, cid)
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1360, 860)
	add_child(view)
	await frames()
	view.call("open", {"page_id": str(pc["id"])})
	await frames(3)
	var page := view.find_children("*", "WikiPage", true, false)[0] as WikiPage
	var tab := page.find_child("Tab_sheet", true, false) as Button
	check(tab != null, "the pc page has the tab “Character sheet”")
	if tab != null:
		tab.pressed.emit()
		await frames(3)
	return [view, page, pc]


func _t_sheet_autosave(wid: String, cid: String) -> void:
	var got := await _pc_view(wid, cid, "Ilka")
	var view: Control = got[0]
	var page: WikiPage = got[1]
	var sheet := page.shown_sheet()
	check(sheet != null, "the sheet is shown")
	if sheet == null:
		view.queue_free()
		return
	var cid_of := str(sheet.call("current_id"))
	var name_edit := (sheet.get("_body") as Node).find_children("*", "LineEdit", true, false)[0] as LineEdit
	name_edit.grab_focus()
	name_edit.text = "Ilka Sturmfeder"
	name_edit.text_changed.emit(name_edit.text)
	await get_tree().create_timer(1.5).timeout          # the session saves after 0.6 s
	await frames(3)
	eq(str(Campaigns.get_character(cid_of).get("name", "")), "Ilka Sturmfeder", "the sheet saved the name")
	check(is_instance_valid(name_edit) and name_edit.is_inside_tree() and name_edit.has_focus(), "the field stays with the cursor after the autosave")
	check(is_instance_valid(sheet) and page.shown_sheet() == sheet, "…the sheet is not built again")
	view.queue_free()
	await frames(2)


func _t_sheet_duplicate(wid: String, cid: String) -> void:
	var got := await _pc_view(wid, cid, "Bren")
	var view: Control = got[0]
	var page: WikiPage = got[1]
	var pc: Dictionary = got[2]
	var sheet := page.shown_sheet()
	if sheet == null:
		view.queue_free()
		return
	var ch_id := str(sheet.call("current_id"))
	check(PeopleUtil.is_member(Campaigns.get_campaign(cid), ch_id), "precondition: Bren plays in the campaign")
	var before := Campaigns.list_characters().size()
	sheet.call("_duplicate")
	await frames(4)
	eq(Campaigns.list_characters().size(), before + 1, "Duplicate makes one character")
	var shown := str(page.note.get("id", ""))
	check(shown != str(pc["id"]) and not shown.is_empty(), "the copy's page opens")
	var copy_ch := str(Wiki.field(Notes.get_note(shown), TypeLinks.CHARACTER_KEY))
	check(not copy_ch.is_empty() and copy_ch != ch_id, "…a page of a new character")
	check(PeopleUtil.is_member(Campaigns.get_campaign(cid), copy_ch), "…who plays in the same campaign")
	eq(str(Campaigns.get_character(copy_ch).get("player_id", "")), "", "…without a player")
	view.queue_free()
	await frames(2)

# ---------------------------------------------------------------- NPC dialog

func _t_npc_duplicate(wid: String, _cid: String) -> void:
	var npc_page := Wiki.new_entry(wid, "npc", "Mara Quell")
	var nid := str(Wiki.field(Notes.get_note(str(npc_page["id"])), "dmc_npc"))
	if nid.is_empty():
		var made := NpcStore.create("Mara Quell")
		nid = str(made["id"])
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1360, 860)
	add_child(view)
	await frames()
	view.call("open", {"page_id": str(npc_page["id"])})
	await frames(3)
	var page := view.find_children("*", "WikiPage", true, false)[0] as WikiPage
	page.call("_npc_dialog", nid)
	await frames(2)
	var panels := get_tree().root.find_children("*", "ScrollContainer", true, false).filter(func(n: Node) -> bool: return n.has_signal("npc_requested"))
	check(not panels.is_empty(), "the NPC dialog is open")
	if not panels.is_empty():
		var before := NpcStore.list().size()
		panels[0].call("_duplicate")
		await frames(4)
		eq(NpcStore.list().size(), before + 1, "Duplicate makes one NPC")
		var shown := str(page.note.get("id", ""))
		check(shown != str(npc_page["id"]) and not shown.is_empty(), "the copy's page opens")
		var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false).filter(func(d: Node) -> bool: return (d as Window).visible)
		eq(dlgs.size(), 0, "…and the dialog closes")
	view.queue_free()
	await frames(2)
