extends Node
## Package 1 (December 2026): NPCs follow their pages after a sync, titles are saved only when the field is left, a page that
## is open for editing keeps what a sync brought, failed atlas writes.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/title_commit_test.gd

var failures := 0
var cid := ""
var wid := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


## A sync: the file changes, then the notes are read again.
func outside(id: String, change: Callable, rescan: bool = true) -> void:
	var n := Notes.get_note(id)
	change.call(n)
	var fa := FileAccess.open(str(n["path"]), FileAccess.WRITE)
	fa.store_string(Notes.compose(n))
	fa.close()
	if rescan:
		Notes.rescan()


func type(le: LineEdit, text: String) -> void:
	le.grab_focus()
	le.text = text
	le.text_changed.emit(text)


func titles() -> Array:
	return Wiki.pages(wid).map(func(p: Dictionary) -> String: return str(p["title"]))


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	cid = str(Campaigns.create_campaign("Sync")["id"])
	wid = str(Wiki.world_of(cid)["id"])
	Wiki.watch(wid)
	npc_refresh()
	await npc_panel()
	await page_title()
	await page_outside()
	await page_blank()
	npc_blank()
	await page_leave()
	await place_name()
	atlas_failed()


func npc_refresh() -> void:
	var npc := NpcStore.create("Alrik", {"occupation": "Baker", "motivation": "Bread", "campaign_ids": [cid]})
	var id := str(npc["id"])
	var pid := str(npc["page_id"])
	outside(pid, func(n: Dictionary) -> void:
		n["extra"]["occupation"] = "Smith"
		n["body"] = str(n["body"]).replace("Bread", "Iron"))
	eq(str(NpcStore.get_npc(id)["occupation"]), "Smith", "the NPC follows its page after a sync")
	NpcActions._used(id, "x")
	eq(str(Notes.get_note(pid)["extra"].get("occupation", "")), "Smith", "using an action keeps the synced field")
	check(str(Notes.get_note(pid)["body"]).contains("Iron"), "using an action keeps the synced text")
	# the page changed and nobody told the store: only what was edited is written
	var doc := NpcStore.get_npc(id)
	outside(pid, func(n: Dictionary) -> void: n["extra"]["occupation"] = "Miller", false)
	doc["species"] = "Dwarf"
	NpcStore.save(doc)
	var e: Dictionary = Notes.get_note(pid)["extra"]
	eq([str(e.get("occupation", "")), str(e.get("species", ""))], ["Miller", "Dwarf"], "save() writes only what was edited")


func npc_panel() -> void:
	var npc := NpcStore.create("Berta", {"occupation": "Innkeeper", "campaign_ids": [cid]})
	var id := str(npc["id"])
	var pid := str(npc["page_id"])
	var panel: Control = (load("res://people/npc_panel.gd") as GDScript).new()
	add_child(panel)
	panel.call("edit", id)
	await frames()
	var place := panel.find_child("Npc_location", true, false) as LineEdit
	type(place, "Iron")
	await get_tree().create_timer(0.8).timeout
	check(not titles().has("Iron"), "a half-typed place makes no page")
	type(place, "Ironford")
	place.text_submitted.emit(place.text)
	check(titles().has("Ironford"), "Enter saves the place")
	var name := panel.find_child("Npc_name", true, false) as LineEdit
	type(name, "Bertil")
	type(panel.find_child("Npc_species", true, false) as LineEdit, "Elf")
	eq(str(NpcStore.get_npc(id)["name"]), "Bertil", "leaving the field saves the name")
	# a sync while an edit waits: both stay
	outside(pid, func(n: Dictionary) -> void: n["extra"]["occupation"] = "Queen")
	panel.call("flush")
	var now := NpcStore.get_npc(id)
	eq([str(now["occupation"]), str(now["species"])], ["Queen", "Elf"], "a sync does not lose the edit in the form")
	type(panel.find_child("Npc_name", true, false) as LineEdit, "Bertha")
	panel.queue_free()
	await frames()
	eq(str(NpcStore.get_npc(id)["name"]), "Bertha", "closing the form saves the name")


func open_page(id: String) -> WikiPage:
	var page := WikiPage.new()
	page.size = Vector2(1100, 800)
	add_child(page)
	page.show_page(Notes.get_note(id), "", cid, true)
	return page


func page_title() -> void:
	var town := Wiki.new_entry(wid, "location", "Tessa", "")
	var other := Wiki.new_entry(wid, "note", "Links", "")
	other["body"] = "See [[Tessa]]."
	Notes.save_note(other)
	var tid := str(town["id"])
	var page := open_page(tid)
	await frames()
	var title := page.find_child("TitleEdit", true, false) as LineEdit
	type(title, "Bet")
	page.call("_mark")
	await get_tree().create_timer(0.8).timeout
	eq(str(Notes.get_note(tid)["title"]), "Tessa", "a typing pause does not rename the page")
	check(title.has_focus() and title.text == "Bet", "the field goes on")
	type(title, "Betra")
	(page.find_child("SummaryEdit", true, false) as LineEdit).grab_focus()
	eq(str(Notes.get_note(tid)["title"]), "Betra", "leaving the field renames")
	check(str(Notes.get_note(str(other["id"]))["body"]).contains("[[Betra]]"), "the links follow")
	type(title, "Betrag")
	title.text_submitted.emit(title.text)
	eq(str(Notes.get_note(tid)["title"]), "Betrag", "Enter renames")
	type(title, "Betragen")
	page.show_page(other, "", cid, true)
	eq([str(Notes.get_note(tid)["title"]), str(Notes.get_note(str(other["id"]))["title"])], ["Betragen", "Links"], "another page: the title goes to its own page")
	page.queue_free()
	await frames()


func page_outside() -> void:
	var n := Wiki.new_entry(wid, "location", "Quay", "")
	var id := str(n["id"])
	n["body"] = "First line\n\nMiddle\n\nLast line"
	n["tags"] = ["old"]
	Notes.save_note(n)
	var page := open_page(id)
	await frames()
	var texts: Dictionary = page.get("_texts")
	check(texts.has("body"), "the tab has the text (%s)" % str(texts.keys()))
	# only the sync changed something: the editors take it over
	outside(id, func(x: Dictionary) -> void: x["extra"]["summary"] = "Wet")
	page.follow_outside()
	eq((page.find_child("SummaryEdit", true, false) as LineEdit).text, "Wet", "the editors follow a sync")
	# both changed different things
	texts = page.get("_texts")
	(texts["body"] as MarkdownEditor).load_text("First line, mine\n\nMiddle\n\nLast line")
	type(page.find_child("TitleEdit", true, false) as LineEdit, "Qua")
	page.call("_mark")
	outside(id, func(x: Dictionary) -> void:
		x["tags"] = ["new"]
		x["body"] = str(x["body"]).replace("Last line", "Last line, theirs"))
	page.follow_outside()
	await frames()
	var now := Notes.get_note(id)
	check(str(now["body"]).contains("First line, mine") and str(now["body"]).contains("Last line, theirs"), "both texts are kept (%s)" % str(now["body"]))
	eq([now["tags"], str(now["title"])], [["new"], "Quay"], "the synced tags stay, the half-typed title waits")
	var title := page.find_child("TitleEdit", true, false) as LineEdit
	check(title.text == "Qua" and title.has_focus(), "what is being typed stays in the field")
	page.flush()
	eq([Notes.get_note(id)["tags"], str(Notes.get_note(id)["title"])], [["new"], "Qua"], "flush saves the title and nothing old")
	# both changed the same thing
	var before := titles().size()
	texts = page.get("_texts")
	(texts["body"] as MarkdownEditor).load_text("Mine")
	page.call("_mark")
	outside(id, func(x: Dictionary) -> void: x["body"] = "Theirs")
	page.flush()
	page.flush()
	await frames()
	eq(str(Notes.get_note(id)["body"]).strip_edges(), "Mine", "the GM's version stays")
	var copies := Notes.list_notes("*").filter(func(e: Dictionary) -> bool: return str(e["id"]) != id and str(Notes.get_note(str(e["id"]))["body"]).strip_edges() == "Theirs")
	eq([copies.size(), titles().size()], [1, before + 1], "the other version is an entry of its own, once")
	page.queue_free()
	await frames()


func cut(id: String) -> String:
	var path := str(Notes.get_note(id)["path"])
	FileAccess.open(path, FileAccess.WRITE).close()
	return path


## A sync leaves the file of the open page at 0 bytes: the editors have the whole page and write it back.
func page_blank() -> void:
	var n := Wiki.new_entry(wid, "npc", "Cut off", "")
	var id := str(n["id"])
	n["body"] = "## Appearance\n\nLong looks\n\n## Motivation\n\nLong motivation\n"
	Notes.save_note(n)
	var page := open_page(id)
	await frames()
	var path := cut(id)
	Notes.rescan()
	page.follow_outside()
	await frames()
	type(page.find_child("SummaryEdit", true, false) as LineEdit, "short")
	page.call("_mark")
	page.flush()
	var text := FileAccess.get_file_as_string(path)
	check(text.contains("Long looks") and text.contains("Long motivation") and text.contains("short"), "a file cut off to nothing gets the whole page back (%s)" % text)
	check(not Notes.get_note(id).has("blank"), "it is no empty file any more")
	page.queue_free()
	await frames()


## The same for an NPC: its page file says nothing now, what the store knows stays.
func npc_blank() -> void:
	var npc := NpcStore.create("Runa", {"motivation": "Bread", "secret": "Spy", "campaign_ids": [cid]})
	var id := str(npc["id"])
	var pid := str(npc["page_id"])
	var path := cut(pid)
	Notes.rescan()
	NpcStore._on_note(pid)
	var doc := NpcStore.get_npc(id)
	eq([doc["motivation"], doc["secret"], doc["page_id"]], ["Bread", "Spy", pid], "an empty page file wipes nothing")
	var ap := ObsidianPages.apply({pid: {"statblock": ""}}, {}, [pid], {})
	eq([ap["created"], NpcStore.get_npc(id)["secret"]], [0, "Spy"], "nor through the Obsidian step")
	doc["portrait_asset"] = "p"
	NpcStore.save(doc)
	var text := FileAccess.get_file_as_string(path)
	check(text.contains("Bread") and text.contains("Spy"), "saving writes the known texts back (%s)" % text)
	# loaded while the page is empty: nobody knows the texts, so the file is left as it is
	cut(pid)
	NpcStore.reload()
	doc = NpcStore.get_npc(id)
	eq([doc["page_id"], doc["motivation"]], [pid, ""], "loaded beside an empty page")
	doc["portrait_asset"] = "q"
	NpcStore.save(doc)
	eq([FileAccess.get_file_as_string(path), NpcStore.get_npc(id)["portrait_asset"]], ["", "q"], "an empty page is not turned into a valid one without texts")


func page_leave() -> void:
	var id := str(Wiki.new_entry(wid, "location", "Harbour", "")["id"])
	var page := open_page(id)
	await frames()
	type(page.find_child("TitleEdit", true, false) as LineEdit, "Haven")
	page.notification(NOTIFICATION_WM_CLOSE_REQUEST)
	eq(str(Notes.get_note(id)["title"]), "Haven", "quitting saves the title")
	type(page.find_child("TitleEdit", true, false) as LineEdit, "Haven Mill")
	App.workspace_leaving.emit()
	eq(str(Notes.get_note(id)["title"]), "Haven Mill", "a workspace change saves the title")
	type(page.find_child("SummaryEdit", true, false) as LineEdit, "By the sea")
	page.call("_mark")
	page.queue_free()
	await frames()
	eq(str(Wiki.field(Notes.get_note(id), "summary")), "By the sea", "closing saves the other fields")


func place_name() -> void:
	var img := Image.create(80, 40, false, Image.FORMAT_RGB8)
	var file := App.cache_dir("title_commit").path_join("w.png")
	img.save_png(file)
	var m := Atlas.add_map(cid, str(Library.import_file(file).get("id", "")), "World")
	var p := Atlas.add_place(cid, str(m["id"]), Vector2(0.5, 0.5), "Tarn")
	var id := str(p["id"])
	var pid := str(Atlas.get_place(cid, id)["page_id"])
	Atlas.reread()                           # as after a start: no undo steps yet
	var open := Wiki.new_entry(wid, "note", "Open links", "")
	open["body"] = "[[Rivertown]]"
	Notes.save_note(open)
	var panel := AtlasPanel.new()
	panel.size = Vector2(1000, 700)
	add_child(panel)
	panel.setup(cid)
	panel.show_place(id)
	await frames()
	var field := func() -> LineEdit: return panel._side.find_children("*", "LineEdit", true, false)[0]
	for t: String in ["River", "Rivertown", "Rivertown M", "Rivertown Mill"]:
		type(field.call(), t)
	eq(str(Notes.get_note(pid)["title"]), "Tarn", "typing does not rename the page")
	(field.call() as LineEdit).release_focus()
	eq(str(Notes.get_note(pid)["title"]), "Rivertown Mill", "leaving the field renames")
	check(str(Notes.get_note(str(open["id"]))["body"]).contains("[[Rivertown]]"), "links to a half-typed name are not taken over")
	type(field.call(), "Weir")
	panel.show_place("")
	panel.canvas.selected = ""
	panel.fill_card()
	eq(str(Atlas.get_place(cid, id)["name"]), "Weir", "another selection saves the name")
	panel.show_place(id)
	type(field.call(), "Weir II")
	panel.undo()
	eq(str(Notes.get_note(pid)["title"]), "Weir", "undo takes the typed name back")
	panel.show_place(id)
	type(field.call(), "Lock")
	panel.queue_free()
	await frames()
	eq(str(Notes.get_note(pid)["title"]), "Lock", "closing saves the name")


func atlas_failed() -> void:
	var dir := Atlas.world_path(wid).get_base_dir()
	var m: Dictionary = Atlas.maps(cid)[0]
	OS.execute("chmod", ["555", dir])
	m["name"] = "Changed"
	check(not Atlas.save(cid), "a failed write is reported")
	OS.execute("chmod", ["755", dir])
	check(Atlas.save(cid), "and written again by the next save")
	check(FileAccess.get_file_as_string(Atlas.world_path(wid)).contains("Changed"), "the world file has the change")
	Store.retry_pending()
	eq(Store.pending_writes(), 0, "nothing waits any more")
