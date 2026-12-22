extends Node
## Wiki stage 3: the wiki view – templates of new pages, page pictures, text in parts, names turned into links,
## "Mentioned in", discovery times, the tree, reading / editing in the view and the players' view of a campaign.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_view_test.gd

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
	var c := Campaigns.create_campaign("Wiki view A")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	test_templates(wid)
	test_text()
	var town := Wiki.create_page(wid, "place", "Grauenfels", "A grey town on the river.\n\n" + Wiki.with_gm_text("", "The council takes bribes."))
	var mara := Wiki.new_page(wid, "npc", "Mara Ferrywoman")
	var mfull := Notes.get_note(str(mara["id"]))
	Wiki.add_link(mfull, "lives_in", str(town["id"]))
	mfull["body"] = str(mfull["body"]) + "\nShe rows people across to Grauenfels every day."
	Notes.save_note(mfull)
	test_mentions(cid, wid, town)
	test_known_when(cid, town)
	await test_view(cid, wid, town, mfull)
	print("wiki_view_test: %d failure(s)" % failures)


func test_templates(wid: String) -> void:
	var q := Wiki.new_page(wid, "quest", "Lost bell")
	check(str(q["body"]).contains("## " + I18n.t("Task##wiki template")), "a new quest starts with its headings")
	Wiki.set_template(wid, "quest", "## Hook\n\n## Twist\n")
	eq(str(Wiki.new_page(wid, "quest", "Second")["body"]), "## Hook\n\n## Twist\n", "the world's own template")
	Wiki.set_template(wid, "quest", null)
	check(Wiki.template(wid, "quest") == Wiki.default_template("quest"), "back to the built-in template")
	eq(Wiki.template(wid, "npc"), "", "NPC pages have no template")
	var npc_page := Wiki.new_page(wid, "npc", "Bruder Halm")
	var npc := NpcStore.get_npc(str(Wiki.field(npc_page, "dmc_npc")))
	check(not npc.is_empty() and npc["page_id"] == npc_page["id"], "a new NPC page comes with its NPC")
	var own := Wiki.add_kind(wid, "Ship", "bookmark")
	check(Wiki.template(wid, str(own["key"])).contains("## " + I18n.t("Description##wiki template")), "own kinds: a description heading")


func test_text() -> void:
	var md := "Intro line.\n\n> [!gm] Only for you\n> Secret one.\n> Secret two.\n\nAfter."
	var segs := WikiText.segments(md)
	eq(segs.map(func(s: Dictionary) -> bool: return s["gm"]), [false, true, false], "text in parts")
	eq(str(segs[1]["md"]), "Secret one.\nSecret two.", "a GM part without its quote marks and title")
	var titles := ["Grauenfels", "Mara Ferrywoman", "Fer"]
	var out := WikiText.autolink("Mara Ferrywoman lives in grauenfels. Grauenfels again. `Grauenfels`", titles)
	eq(out, "[[Mara Ferrywoman|Mara Ferrywoman]] lives in [[Grauenfels|grauenfels]]. Grauenfels again. `Grauenfels`", "first mention of each page linked, code untouched")
	eq(WikiText.autolink("See [[Grauenfels]] and Grauenfels.", titles), "See [[Grauenfels]] and Grauenfels.", "a page linked by hand is not linked again")
	eq(WikiText.autolink("# Grauenfels\nFerrymen", titles), "# Grauenfels\nFerrymen", "headings stay, no links inside words")
	eq(WikiText.autolink("Grauenfels", titles, "Grauenfels"), "Grauenfels", "a page does not link itself")
	eq(WikiText.autolink("**Secret:** in Grauenfels", titles), "**Secret:** in [[Grauenfels|Grauenfels]]", "labels stay")


func test_mentions(cid: String, wid: String, town: Dictionary) -> void:
	var n := Notes.create_note(cid, "Session prep", {"body": "The party reaches Grauenfels at dusk."})
	var other := Notes.create_note(cid, "Unrelated", {"body": "Nothing here."})
	var s := Campaigns.create_session(cid, "Arrival")
	var sc := Campaigns.create_scene(cid, str(s["id"]), "At the gate")
	sc["description"] = "Rain. The gate of grauenfels is shut."
	Campaigns.save_scene(sc)
	SessionLog.add_to(cid, str(s["id"]), "note", "The party asked about [[Grauenfels]].")
	var m := WikiText.mentions(Notes.get_note(str(town["id"])))
	var kinds := {}
	for e: Dictionary in m:
		kinds[str(e["kind"]) + ":" + str(e["title"])] = true
	check(kinds.has("note:Session prep"), "a note naming the page")
	check(not kinds.has("note:Unrelated"), "not a note that does not")
	check(kinds.has("scene:At the gate"), "a scene naming it")
	check(kinds.has("log:Arrival"), "a session log naming it")
	check(not kinds.has("page:Mara Ferrywoman"), "a page connected to it is shown with the connections, not again")
	check(WikiText.mentions(Notes.get_note(str(town["id"])), cid).all(func(e: Dictionary) -> bool: return e["kind"] != "note"), "the players' view: no notes")
	Notes.delete_note(str(other["id"]))
	check(n.size() > 0 and wid != "", "")


func test_known_when(cid: String, town: Dictionary) -> void:
	var before := int(Time.get_unix_time_from_system())
	Wiki.set_known(cid, str(town["id"]), "rumour")
	check(int(Wiki.known_when(cid).get(str(town["id"]), 0)) >= before, "the time the players heard of it")
	Wiki.set_known(cid, str(town["id"]), "unknown")
	check(not Wiki.known_when(cid).has(str(town["id"])), "forgotten again: no time")
	Wiki.set_known(cid, str(town["id"]), "known")


func test_view(cid: String, wid: String, town: Dictionary, mara: Dictionary) -> void:
	var view: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()
	view.size = Vector2(1360, 860)
	add_child(view)
	await frames()
	view.call("open", {"world_id": wid})
	await frames(4)
	var home := view.find_children("*", "WikiHome", true, false)[0] as WikiHome
	check(home.is_visible_in_tree(), "the start page of the world")
	check(_texts(home).has(I18n.t("Recently discovered")), "start page: recently discovered")
	var tree := view.find_child("WikiTree", true, false) as Tree
	var rows := _rows(tree.get_root())
	check(rows.has("Grauenfels") and rows.has("Mara Ferrywoman"), "entries in the list")
	# notes in their folders (WikiFolders: a real folder inside the template folder)
	var memo := Wiki.new_entry(wid, "note", "Folder memo")
	check(WikiFolders.create(wid, "notes", "Ideas", cid), "a notes folder")
	WikiFolders.move_pages(wid, [str(memo["id"])], "Ideas", "notes")
	view.call("_refresh_all")
	await frames(2)
	var memo_row := _item(tree.get_root(), str(memo["id"]))
	check(memo_row != null and str(memo_row.get_parent().get_metadata(0)) == WikiList.META_FOLDER + "notes|Ideas", "a note in its folder row")
	# P8: a scene the NPC is placed in (scene.npc_ids)
	var ses := Campaigns.create_session(cid, "Ambush")
	var placed := Campaigns.create_scene(cid, str(ses["id"]), "Ambush at the bridge")
	placed["npc_ids"] = [str(Wiki.field(mara, "dmc_npc"))]
	Campaigns.save_scene(placed)
	view.call("open", {"page_id": str(mara["id"])})
	await frames(4)
	var page := view.find_children("*", "WikiPage", true, false)[0] as WikiPage
	check(page.is_visible_in_tree() and str(page.note["id"]) == str(mara["id"]), "an entry to read")
	check(_rich(page).contains("[url=note:Grauenfels]"), "the name of another entry is a link")
	check(_texts(page).has(I18n.t("Lives in")), "the profile box lists its fields")
	page.tab = "refs"
	page.call("_rebuild_tab")
	await frames(2)
	var appears := page.find_child("AppearsIn", true, false)
	check(appears != null and _texts(page).has(I18n.t("Appears in").to_upper()), "an NPC: its own block 'Appears in'")
	var jump := page.find_child("SceneEditor_" + str(placed["id"]), true, false) as Button
	check(jump != null and appears != null and appears.is_ancestor_of(jump) and jump.text == I18n.t("Set up scene"), "…with a labelled jump into the scene editor")
	page.open_page.emit(str(town["id"]))
	await frames(4)
	eq(str(page.note["id"]), str(town["id"]), "a link opens the other entry")
	page.tab = "secrets"
	page.call("_rebuild_tab")
	await frames(2)
	check(_rich(page).contains("The council takes bribes."), "the GM sees the secrets")
	page.tab = "refs"
	page.call("_rebuild_tab")
	await frames(2)
	check(_texts(page).has(I18n.t("Mentioned in").to_upper()), "mentioned in")
	view.call("_go", -1)
	await frames(4)
	eq(str(page.note["id"]), str(mara["id"]), "back")
	view.call("_go", 1)
	await frames(4)
	eq(str(page.note["id"]), str(town["id"]), "forward")
	# the players' view
	view.call("_set_view", cid)
	await frames(4)
	check(page.find_child("Tab_secrets", true, false) == null and not _rich(page).contains("The council takes bribes."), "players' view: no secrets")
	Wiki.set_known(cid, str(mara["id"]), "unknown")
	await frames(4)
	check(_item(tree.get_root(), str(mara["id"])) == null, "an unknown entry is not listed in the players' view")
	# edit in the wiki
	view.call("_toggle_edit")
	await frames(4)
	check(page.editing and page.is_visible_in_tree(), "Edit: the entry in edit mode")
	eq(str(view.get("_players")), "", "editing shows everything")
	page.tab = "general"
	page.call("_rebuild_tab")
	await frames(2)
	var md := page.find_child("Editor_body", true, false) as MarkdownEditor
	check(md != null, "an editor for the description")
	if md != null:
		md.load_text("A grey town on the river. New line.")
	page.flush()
	check(str(Notes.get_note(str(town["id"]))["body"]).contains("New line."), "edits are saved")
	check(str(Notes.get_note(str(town["id"]))["body"]).contains("The council takes bribes."), "the secrets stay")
	view.call("_toggle_edit")
	await frames(4)
	check(not page.editing and _rich(page).contains("New line."), "Done: back to reading")
	# a picture of the entry
	var img := Image.create(40, 30, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var file := App.ws("pic-test.png")
	img.save_png(file)
	check(Wiki.set_image(Notes.get_note(str(town["id"])), file), "a picture for the entry")
	check(FileAccess.file_exists(Wiki.image_path(Notes.get_note(str(town["id"])))), "stored next to the notes")
	view.call("_show_current")
	await frames(4)
	check(page.find_children("*", "TextureRect", true, false).any(func(t: TextureRect) -> bool: return t.texture != null and t.custom_minimum_size.y > 150), "the picture in the profile box")
	view.queue_free()


func _texts(n: Node) -> Array:
	var out: Array = []
	for l: Node in n.find_children("*", "Label", true, false):
		out.append((l as Label).text)
	for b: Node in n.find_children("*", "Button", true, false):
		out.append((b as Button).text)
	return out


func _rich(n: Node) -> String:
	var s := ""
	for r: Node in n.find_children("*", "RichTextLabel", true, false):
		s += (r as RichTextLabel).text + "\n"
	return s


func _rows(it: TreeItem) -> Array:
	var out: Array = []
	if it == null:
		return out
	var c := it.get_first_child()
	while c != null:
		out.append(c.get_text(0))
		out.append_array(_rows(c))
		c = c.get_next()
	return out


func _item(it: TreeItem, id: String) -> TreeItem:
	if it == null:
		return null
	var c := it.get_first_child()
	while c != null:
		if str(c.get_metadata(0)) == id:
			return c
		var f := _item(c, id)
		if f != null:
			return f
		c = c.get_next()
	return null
