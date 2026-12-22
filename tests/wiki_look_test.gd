extends Node
## The look of the wiki (December 2026): symbol and colour of folders (WikiLook) following rename, move and delete, those of
## smart folders; the page: picture in its own format and as wide as the diagram, the diagram folds and is not worked out
## then, states in the head, tiles; a secret never shows inside another section.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_look_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	get_window().size = Vector2i(1500, 900)
	var cid := str(Campaigns.create_campaign("Looks")["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	test_folders(wid, cid)
	test_smart(wid)
	test_secret(wid)
	await test_dialog()
	await test_page(wid, cid)
	await test_side()
	print("wiki_look_test: %d failure(s)" % failures)


func test_folders(wid: String, cid: String) -> void:
	var cat := WikiTpl.category_of(wid, "npc")
	for rel: String in ["Guild", "Guild/Old", "Other"]:
		WikiFolders.create(wid, cat, rel, cid)
	WikiLook.set_folder(wid, cat, "Guild", "shield", "#93cf9d")
	WikiLook.set_folder(wid, cat, "Guild/Old", "skull", "")
	eq(WikiLook.of_folder(wid, cat, "guild"), {"icon": "shield", "color": "#93cf9d"}, "a folder keeps symbol and colour")
	check(WikiFolders.rename(wid, cat, "Guild", "Ferry", cid), "renamed")
	eq(str(WikiLook.of_folder(wid, cat, "Ferry")["icon"]), "shield", "…the look follows a rename")
	eq(str(WikiLook.of_folder(wid, cat, "Ferry/Old")["icon"]), "skull", "…of the folders inside too")
	eq(str(WikiLook.of_folder(wid, cat, "Guild")["icon"]), "", "…nothing stays at the old name")
	eq(WikiFolders.move_folder(wid, cat, "Ferry", "Other", cid), "Other/Ferry", "moved")
	eq(str(WikiLook.of_folder(wid, cat, "Other/Ferry/Old")["icon"]), "skull", "…the look follows a move")
	WikiFolders.delete(wid, cat, "Other/Ferry", cid)
	eq(str(WikiLook.of_folder(wid, cat, "Other/Ferry")["icon"]), "", "a dissolved folder: its look goes")
	eq(str(WikiLook.of_folder(wid, cat, "Other/Old")["icon"]), "skull", "…the folder inside moved up with its look")
	WikiLook.set_folder(wid, cat, "Other", "no-such-symbol", "blue-ish")
	eq(WikiLook.of_folder(wid, cat, "Other"), {"icon": "", "color": ""}, "nonsense is the standard")


func test_smart(wid: String) -> void:
	var f := WikiSmart.save_folder(wid, {"name": "All", "category": WikiTpl.category_of(wid, "npc")})
	check(not f.has("color"), "no colour: nothing stored")
	WikiSmart.set_look(wid, str(f["id"]), "castle", "#7db7e8")
	var g := WikiSmart.get_folder(wid, str(f["id"]))
	eq(WikiSmart.icon_of(g), "castle", "smart folder: symbol")
	eq(WikiSmart.color_of(g), Color("#7db7e8"), "smart folder: colour")


func test_secret(wid: String) -> void:
	var t := WikiTpl.get_tpl(wid, "npc")
	var b := WikiSections.set_text("Text.", "f:quirk", "Counts coins.", t)
	b = WikiSections.set_text(b, "secret", "Saw the crown.", t)
	eq(WikiSections.get_text(b, "f:quirk", t), "Counts coins.", "a new secret is not part of the last section")
	eq(WikiSections.get_text(b, "secret", t), "Saw the crown.", "…it is there")
	eq(WikiSections.get_text(b, "body", t), "Text.", "…and not in the description")


func test_dialog() -> void:
	var got: Array = []
	var d := WikiLook.pick(self, "Guild", "", "", "folder", AppTheme.MUTED, func(i: String, c: String) -> void: got.append_array([i, c]))
	await frames()
	(d.find_child("Symbol_crown", true, false) as Button).pressed.emit()
	(d.find_child("Colour_e2ad6b", true, false) as Button).pressed.emit()
	d.confirmed.emit()
	eq(got, ["crown", "#e2ad6b"], "the dialog gives symbol and colour")
	await frames()


func _page(n: Dictionary, view: String, cid: String, w: float) -> WikiPage:
	var p := WikiPage.new()
	add_child(p)
	p.size = Vector2(w, 800)
	p.show_page(n, view, cid)
	return p


func _text(p: Node) -> String:
	var out := ""
	for c: Node in p.find_children("*", "RichTextLabel", true, false):
		out += (c as RichTextLabel).get_parsed_text() + "\n"
	return out


func test_page(wid: String, cid: String) -> void:
	var town := Wiki.new_entry(wid, "location", "Grauenfels")
	var npc := Wiki.new_entry(wid, "npc", "Mara")
	var id := str(npc["id"])
	Wiki.add_link(Notes.get_note(id), "lives_in", str(town["id"]))
	var n := Notes.get_note(id)
	n["extra"]["attitude"] = "friendly"
	n["body"] = "Hello.\n\n## Appearance\n\nGrey.\n\n## Quirk\n\nCounts coins.\n\n> [!gm] Only for you\n> Saw the crown."   # as older notes have it
	Notes.save_note(n)
	var file := App.workspace.path_join("tall.png")
	Image.create(200, 400, false, Image.FORMAT_RGB8).save_png(file)
	WikiImages.add(Notes.get_note(id), file, "")
	Wiki.set_known(cid, id, "known")
	Wiki.set_known(cid, str(town["id"]), "known")
	App.set_setting(WikiPage.AROUND_OPEN, true)
	var p := _page(Notes.get_note(id), "", cid, 1200.0)
	await frames(8)
	var pic := p.find_child("Picture", true, false) as WikiPageParts.Picture
	var g: Control = p.find_child("Around", true, false).find_children("*", "WikiGraphView", true, false)[0]
	check(pic != null and absf(pic.size.y - pic.size.x * 2.0) <= 2.0, "a portrait picture is shown whole (%s)" % pic.size)
	eq(roundi(pic.size.x), roundi(g.size.x), "picture and diagram are equally wide")
	check(pic.size.x > UI.s(270), "…and wider than before (%s)" % pic.size.x)
	check(p.find_child("State_attitude", true, false) != null, "the attitude shows in the head")
	check(not _text(p).contains("crown"), "GM: an old note's secret does not show inside the last section")
	p.tab = "secrets"
	p._rebuild_tab()
	check(_text(p).contains("crown"), "…but in its own")
	(p.find_child("AroundFold", true, false) as Button).pressed.emit()
	await frames()
	check(p.find_children("*", "WikiGraphView", true, false).is_empty(), "folded: there is no diagram")
	p.show_page(Notes.get_note(str(town["id"])), "", cid)
	check(p.find_child("Around", true, false) != null and p.find_children("*", "WikiGraphView", true, false).is_empty(), "…on the next entry neither, its heading stays")
	(p.find_child("AroundFold", true, false) as Button).pressed.emit()
	await frames()
	check(not p.find_children("*", "WikiGraphView", true, false).is_empty(), "unfolded: it is back")
	p.tab = "residents"
	p._rebuild_tab()
	var tile := p.find_child("Entry_" + id, true, false) as Button
	check(tile != null, "an inhabitant is a tile")
	var opened: Array = []
	p.open_page.connect(func(x: String) -> void: opened.append(x))
	if tile != null:
		tile.pressed.emit()
	eq(opened, [id], "…that opens the entry")
	p.queue_free()
	var pl := _page(Notes.get_note(id), cid, cid, 560.0)
	await frames(8)
	check(not _text(pl).contains("crown"), "players: no secret inside a section")
	var cols := pl.find_children("*", "Container", true, false).filter(func(c: Node) -> bool: return c is WikiPageParts.Columns)
	check(cols.size() == 1 and (cols[0] as WikiPageParts.Columns).stacked, "a narrow page: the column goes under the text")
	pl.queue_free()


func test_side() -> void:
	var side := AppSidePane.new()
	add_child(side)
	side.size = Vector2(2200, 700)
	side.setup(Control.new(), Control.new())
	side.width = 1500.0
	await frames()
	check(side.panel_px() >= minf(UI.s(1500), 2200 - UI.s(320)) - 1.0, "the side panel can be much wider (%s)" % side.panel_px())
	side.width = 3900.0
	check(side.panel_px() <= 2200 - UI.s(320) + 1.0, "…the page keeps its room")
	side.queue_free()
