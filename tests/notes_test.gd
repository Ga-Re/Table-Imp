extends Node
## Notes module tests: headless smoke of the notes view (empty + seeded workspace), NotesOps
## (relocation / inbox assignment / wikilinks), NotesSync autoload end to end against a temp folder
## target (push, pull, conflict + resolution, persistence) and the sync dialogs.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notes_test.gd

var failures := 0
var _remote := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a).substr(0, 300), str(b).substr(0, 300)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func new_view() -> Control:
	var view: Control = (load("res://notes/notes_view.gd") as GDScript).new()
	view.size = Vector2(1400, 900)
	get_tree().root.add_child(view)
	return view


func run() -> void:
	_remote = App.workspace.get_base_dir().path_join("dmc-notestest-%d" % (randi() % 100000000))
	Store.ensure_dir(_remote)
	await _test_empty_view()
	var ctx := _seed()
	_test_ops(ctx)
	await _test_view(ctx)
	await _test_folders(ctx)
	await _test_display_modes(ctx)
	await _test_widgets()
	_test_i18n()
	await _test_sync(ctx)
	await _test_dialogs()
	await _test_many_notes()
	OS.execute("rm", ["-rf", _remote])          # contains hidden files Store.remove_recursive skips
	print("notes_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ view

func _test_empty_view() -> void:
	eq(Notes.list_notes().size(), 0, "fresh workspace has no notes")
	var view := new_view()
	await frames(6)
	view.call("open", {})
	view.call("open", {"note_id": "gibtsnicht"})
	view.call("open", {"campaign_id": "gibtsnicht"})
	await frames(4)
	check((view.get("_current") as Dictionary).is_empty(), "empty workspace: no note open")
	check((view.get("_empty_box") as Control).visible and not (view.get("_editor_box") as Control).visible, "empty workspace: empty state shown")
	check((view.get("_list_empty") as Control).visible, "empty workspace: empty list state")
	# quick create (Cmd+N path)
	view.call("_new_note")
	await frames(3)
	eq(Notes.list_notes().size(), 1, "quick create adds a note")
	check(not (view.get("_current") as Dictionary).is_empty(), "quick create opens the note")
	var id := str(view.get("_current")["id"])
	(view.get("_title_edit") as LineEdit).text = "Erste Idee"
	view.call("_mark_dirty")
	(view.get("_md") as MarkdownEditor).text = "Ein **Text**"
	view.call("_flush")
	var n := Notes.get_note(id)
	eq([n["title"], n["body"].strip_edges()], ["Erste Idee", "Ein **Text**"], "autosave writes title and body")
	view.queue_free()
	await frames(2)
	Notes.delete_note(id)
	eq(Notes.list_notes().size(), 0, "note deleted")


func _seed() -> Dictionary:
	var c := Campaigns.create_campaign("Drachenküste")
	var s := Campaigns.create_session(c["id"], "Auftakt")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Taverne")
	var ids := {}
	ids["world"] = Notes.create_note(c["id"], "Weltübersicht", {"body": "Die Küste.\n\nSiehe [[Wirt Bodo]] und [[Gibt es noch nicht]].", "tags": ["welt"]})["id"]
	ids["npc"] = Notes.create_note(c["id"], "Wirt Bodo", {"type": "npc", "body": "Freundlicher Wirt mit Geheimnis.", "tags": ["nsc", "taverne"]})["id"]
	ids["scene"] = Notes.create_note(c["id"], "Gerüchte", {"type": "scene", "session": s["id"], "scene": sc["id"], "body": "- Goblins im Wald\n- [[Wirt Bodo|Bodo]] weiß mehr"})["id"]
	ids["global"] = Notes.create_note("", "Regelfragen", {"body": "Sichtlinien nachschlagen."})["id"]
	ids["inbox"] = Notes.create_note("", "Idee vom Handy", {"type": "inbox", "body": "Ein Drache im Keller?"})["id"]
	for i in 14:
		Notes.create_note(c["id"], "Füllnotiz %02d" % i, {"body": "Inhalt Nummer %d mit Schlüsselwort%d." % [i, i]})
	return {"campaign": c, "session": s, "scene": sc, "ids": ids}


func _test_ops(ctx: Dictionary) -> void:
	var cid := str(ctx["campaign"]["id"])
	var ids: Dictionary = ctx["ids"]
	eq(NotesOps.find_by_title("wirt bodo"), ids["npc"], "wikilink lookup is case-insensitive")
	eq(NotesOps.find_by_title("Wirt Bodo#Geheimnis"), ids["npc"], "wikilink with heading")
	eq(NotesOps.find_by_title("Wirt Bodo|Bodo"), ids["npc"], "wikilink with alias")
	eq(NotesOps.find_by_title("Unbekannt"), "", "unknown wikilink target")
	check(NotesOps.links_to("siehe [[wirt bodo|Bodo]]", "Wirt Bodo"), "links_to with alias")
	check(not NotesOps.links_to("siehe [[Wirt Bodos Bruder]]", "Wirt Bodo"), "links_to needs the exact title")
	check(not NotesOps.fmt_time(int(Time.get_unix_time_from_system())).contains("."), "fmt_time: today shows the time")
	eq(NotesOps.fmt_time(0), "", "fmt_time: unknown")

	# inbox assignment moves the file into the campaign folder
	var before := Notes.get_note(str(ids["inbox"]))
	var old_path := str(before["path"])
	check(old_path.begins_with(App.ws("notes")), "inbox note starts in the global notes folder")
	var moved := NotesOps.assign(str(ids["inbox"]), cid, str(ctx["session"]["id"]), str(ctx["scene"]["id"]))
	eq([moved["campaign"], moved["session"], moved["scene"], moved["type"]], [cid, ctx["session"]["id"], ctx["scene"]["id"], "scene"], "assign sets links and type")
	check(str(moved["path"]).begins_with(App.ws("campaigns", cid, "notes")), "assign moves the file to the campaign")
	check(not FileAccess.file_exists(old_path), "assign removes the old file")
	check(FileAccess.file_exists(str(moved["path"])), "assigned file exists")
	var after := Notes.get_note(str(ids["inbox"]))
	eq([after["path"], after["body"].strip_edges(), after["campaign"]], [moved["path"], "Ein Drache im Keller?", cid], "Notes index follows the move")
	eq(Notes.notes_for_scene(str(ctx["scene"]["id"])).size(), 2, "scene now has two notes")
	# and back to a global note
	var back := NotesOps.assign(str(ids["inbox"]), "", "", "", "inbox")
	check(str(back["path"]).begins_with(App.ws("notes")), "assign back to global moves the file back")
	eq([back["session"], back["scene"], back["type"]], ["", "", "inbox"], "global note has no session/scene")
	var copy := NotesOps.duplicate_note(str(ids["npc"]))
	eq([copy["title"], copy["type"], copy["tags"]], ["Wirt Bodo (copy)", "npc", ["nsc", "taverne"]], "duplicate keeps meta")
	Notes.delete_note(str(copy["id"]))


func _test_view(ctx: Dictionary) -> void:
	var cid := str(ctx["campaign"]["id"])
	var ids: Dictionary = ctx["ids"]
	var total := Notes.list_notes().size()
	var view := new_view()
	await frames(10)                                  # threaded body index
	var list: NotesList = view.get("_list")
	eq(list.row_count(), total, "seeded: all notes listed")
	check(not (view.get("_current") as Dictionary).is_empty(), "seeded: first note opened automatically")
	check((view.get("_bodies") as Dictionary).size() >= total, "body index built")

	view.call("open", {"note_id": ids["world"]})
	eq(view.get("_current")["id"], ids["world"], "open(note_id) selects the note")
	eq((view.get("_md") as MarkdownEditor).text.contains("Die Küste."), true, "editor shows the body")
	eq((view.get("_title_edit") as LineEdit).text, "Weltübersicht", "editor shows the title")

	# backlinks
	view.call("open", {"note_id": ids["npc"]})
	eq((view.get("_backlinks_flow") as Control).get_child_count(), 2, "backlinks list both linking notes")
	check((view.get("_backlinks_box") as Control).visible, "backlinks visible")

	# filters
	view.call("open", {"campaign_id": cid})
	eq(list.row_count(), total - 2, "campaign filter")
	var filter: Dictionary = view.get("_filter")
	filter["type"] = "npc"
	view.call("_refresh_list")
	eq(list.row_count(), 1, "type filter")
	filter["type"] = ""
	filter["session"] = str(ctx["session"]["id"])
	filter["scene"] = str(ctx["scene"]["id"])
	view.call("_refresh_list")
	eq(list.row_count(), 1, "session/scene filter")
	view.call("_reset_filters")
	filter = view.get("_filter")
	filter["tags"] = ["taverne"]
	view.call("_refresh_list")
	eq(list.row_count(), 1, "tag filter")
	view.call("_reset_filters")
	filter = view.get("_filter")
	filter["view"] = "inbox"
	view.call("_refresh_list")
	eq(list.row_count(), 1, "inbox filter")
	view.call("_reset_filters")
	(view.get("_search") as LineEdit).text = "schlüsselwort7"
	view.call("_apply_search")
	eq(list.row_count(), 1, "full-text search in bodies")
	(view.get("_search") as LineEdit).text = "wirt geheimnis"
	view.call("_apply_search")
	eq(list.row_count(), 1, "search: all words must match (title + body)")
	(view.get("_search") as LineEdit).text = "#welt"
	view.call("_apply_search")
	eq(list.row_count(), 1, "search matches tags")
	view.call("_reset_filters")
	eq(list.row_count(), total, "reset filters")
	check(not str(view.call("_snippet", ids["npc"])).is_empty(), "snippet available")
	# polish pass: snippets without Markdown markers, collapsible filter pane, stamps
	var vs: GDScript = load("res://notes/notes_view.gd")
	eq(vs.call("_make_snippet", "## Titel\n\n- [ ] **Stimme** üben\n> Zitat [[Ort]]\n"), "Stimme üben · Zitat Ort", "snippet strips markers")
	eq(vs.call("_make_snippet", "| A | B |\n| --- | --- |\n| 1 | 2 |\n"), "A · B · 1 · 2", "snippet reads tables")
	eq(vs.call("_make_snippet", ""), "", "snippet of empty body")
	# folder sidebar: unpinned -> narrow bar, the sidebar moves into the slide-in layer; pinned again -> docked
	var sidebar: Control = view.get("_sidebar")
	view.call("_set_pinned", false)
	check(not (view.get("_filter_pane") as Collapsible).is_expanded(), "unpinned: docked sidebar folds")
	check((view.get("_rail_pane") as Collapsible).is_expanded(), "unpinned: narrow bar shows")
	check(not (view.get("_filter_toggle") as Button).button_pressed, "pin button follows")
	eq(sidebar.get_parent(), view.get("_fly"), "unpinned: sidebar sits in the slide-in layer")
	view.call("_open_fly", true)
	check(bool(view.get("_fly_open")) and (view.get("_fly") as Control).visible, "slide-in opens")
	check((view.get("_search") as LineEdit).has_focus(), "slide-in with search focuses the search field")
	view.call("_close_fly", false)
	check(not (view.get("_fly") as Control).visible, "slide-in closes")
	view.call("_set_pinned", true)
	check((view.get("_filter_pane") as Collapsible).is_expanded(), "pinned again: docked")
	eq(sidebar.get_parent(), view.get("_dock_box"), "pinned again: sidebar back in the dock")
	view.call("_set_side_w", 300.0, false)
	eq(sidebar.custom_minimum_size.x, float(UI.s(300)), "sidebar width set")
	view.call("_set_side_w", 9999.0, false)
	eq(sidebar.custom_minimum_size.x, float(UI.s(view.get("SIDEBAR_MAX_W"))), "sidebar width clamped")
	view.call("_set_side_w", 228.0, false)
	eq(SyncPanel.fmt_stamp("2020-03-04T05:06:07"), "2020-03-04 05:06", "old stamp formatted")
	check(SyncPanel.fmt_stamp(Time.get_datetime_string_from_system()).begins_with("Today "), "today's stamp")

	# editing: tags, visibility, campaign change relocates the file
	view.call("open", {"note_id": ids["global"]})
	view.call("_add_tags", "#regeln, Kampf", false)
	(view.get("_visible_check") as CheckBox).button_pressed = true
	var cur: Dictionary = view.get("_current")
	var old_path := str(cur["path"])
	cur["campaign"] = cid
	view.call("_mark_dirty")
	view.call("_flush")
	var saved := Notes.get_note(str(ids["global"]))
	eq([saved["tags"], saved["player_visible"], saved["campaign"]], [["regeln", "Kampf"], true, cid], "meta edits saved")
	check(str(saved["path"]).begins_with(App.ws("campaigns", cid, "notes")) and not FileAccess.file_exists(old_path), "campaign change moves the file")
	await frames(3)
	eq(view.get("_current")["id"], ids["global"], "note stays open after the move")

	# wikilinks: existing target opens, missing target is created in the same campaign
	view.call("open", {"note_id": ids["world"]})
	view.call("_on_link", "note:Wirt Bodo")
	eq(view.get("_current")["id"], ids["npc"], "wikilink opens the note")
	view.call("open", {"note_id": ids["world"]})
	view.call("_on_link", "note:Gibt es noch nicht")
	var created: Dictionary = view.get("_current")
	eq([created["title"], created["campaign"]], ["Gibt es noch nicht", cid], "wikilink to a missing note creates it")
	eq(Notes.list_notes().size(), total + 1, "one note created by the wikilink")
	Notes.delete_note(str(created["id"]))
	await frames(3)
	check((view.get("_current") as Dictionary).is_empty() or view.get("_current")["id"] != created["id"], "deleted note is closed")

	# wave 5: open({query}) from other views (compendium wiki links) — opens by title, never creates
	view.call("open", {"note_id": ids["world"]})
	view.call("open", {"campaign_id": cid})                         # a filter that would hide the target is reset
	view.call("open", {"query": "wirt bodo|der Wirt"})
	eq(view.get("_current")["id"], ids["npc"], "open(query) selects the note with that title")
	var before := Notes.list_notes().size()
	view.call("open", {"query": "Schlüsselwort7#Abschnitt"})
	eq(Notes.list_notes().size(), before, "open(query) without a match creates no note")
	eq((view.get("_search") as LineEdit).text, "Schlüsselwort7", "open(query) without a match fills the search field")
	eq(list.row_count(), 1, "open(query) without a match shows the search results")
	view.call("_reset_filters")

	# external change (e.g. sync) reloads the open note
	view.call("open", {"note_id": ids["npc"]})
	var ext := Notes.get_note(str(ids["npc"]))
	ext["body"] = "Von außen geändert."
	Notes.save_note(ext)
	await frames(3)
	eq((view.get("_md") as MarkdownEditor).text.strip_edges(), "Von außen geändert.", "external change is reloaded")
	ext["body"] = "Freundlicher Wirt mit Geheimnis."
	Notes.save_note(ext)
	await frames(3)

	# new note inherits the filters
	view.call("open", {"new": true, "campaign_id": cid, "session_id": ctx["session"]["id"], "title": "Session-Protokoll"})
	var fresh: Dictionary = view.get("_current")
	eq([fresh["title"], fresh["campaign"], fresh["session"], fresh["type"]], ["Session-Protokoll", cid, ctx["session"]["id"], "session"], "open(new) creates a linked note")
	Notes.delete_note(str(fresh["id"]))
	view.call("_reset_filters")
	await frames(3)
	view.visible = false                               # hiding flushes
	await frames(2)
	view.queue_free()
	await frames(2)

# ================================================================ folders

func _tree_keys(view: Control) -> Array:
	var tree: NotesTree = view.get("_tree")
	var out: Array = []
	for n: Dictionary in tree.get("_nodes"):
		out.append(n["key"])
	return out


func _test_folders(ctx: Dictionary) -> void:
	var cid := str(ctx["campaign"]["id"])
	var ids: Dictionary = ctx["ids"]
	var vs: GDScript = load("res://notes/notes_view.gd")
	eq(vs.call("key_parts", vs.call("folder_key", cid, "A/B")), {"kind": "folder", "campaign": cid, "folder": "A/B"}, "tree keys round trip")
	eq(vs.call("key_parts", vs.call("scope_key", ""))["kind"], "scope", "scope key")

	# ---- NotesOps
	eq(NotesOps.move_notes([ids["npc"], ids["world"]], cid, "People/Tavern"), 2, "move_notes into a new nested folder")
	eq(Notes.get_note(str(ids["npc"]))["folder"], "People/Tavern", "note carries its folder")
	eq(NotesOps.move_notes([ids["npc"]], cid, "People/Tavern"), 0, "moving to the same folder is a no-op")
	var n := Notes.get_note(str(ids["npc"]))
	n["body"] = "Freundlicher Wirt mit Geheimnis. Bearbeitet."
	check(not NotesOps.save(n), "saving a note inside a folder does not relocate it")
	eq(Notes.get_note(str(ids["npc"]))["folder"], "People/Tavern", "save keeps the folder")
	var before := str(Notes.get_note(str(ids["world"]))["path"])
	eq(NotesOps.move_notes([ids["world"]], "", "Imported"), 1, "move_notes to another notes root")
	var moved := Notes.get_note(str(ids["world"]))
	eq([moved["campaign"], moved["folder"]], ["", "Imported"], "cross-root move changes campaign and folder")
	check(not FileAccess.file_exists(before) and str(moved["path"]).begins_with(App.ws("notes", "Imported")), "cross-root move relocates the file")
	eq(NotesOps.move_notes([ids["world"]], cid, ""), 1, "and back to the campaign root")
	eq(NotesOps.unique_folder(cid, "", "People"), "People 2", "unique_folder avoids existing names")
	eq(NotesOps.unique_folder(cid, "People", "New"), "People/New", "unique_folder below a parent")
	eq(NotesOps.move_folder(cid, "People/Tavern", cid, ""), "Tavern", "move_folder to the top level")
	eq(Notes.get_note(str(ids["npc"]))["folder"], "Tavern", "notes follow the moved folder")
	eq(NotesOps.move_folder(cid, "Tavern", cid, "Tavern"), "", "a folder cannot be moved into itself")
	eq(NotesOps.move_folder(cid, "Tavern", "", "Imported"), "Imported/Tavern", "move_folder into another notes root")
	var gone := Notes.get_note(str(ids["npc"]))
	eq([gone["campaign"], gone["folder"]], ["", "Imported/Tavern"], "notes follow across roots")
	check(not Notes.list_folders(cid).has("Tavern"), "source folder removed after the cross-root move")
	eq(NotesOps.move_folder("", "Imported/Tavern", cid, "People"), "People/Tavern", "and back")
	var dup := NotesOps.duplicate_note(str(ids["npc"]))
	eq(dup["folder"], "People/Tavern", "duplicate stays in the folder")
	Notes.delete_note(str(dup["id"]))
	Notes.delete_folder("", "Imported", false)

	# ---- view
	var view := new_view()
	await frames(10)
	var list: NotesList = view.get("_list")
	var tree: NotesTree = view.get("_tree")
	var total := Notes.list_notes().size()
	check(_tree_keys(view).has("f:%s:People/Tavern" % cid) and _tree_keys(view).has("f:%s:People" % cid), "tree lists nested folders: " + str(_tree_keys(view)))
	eq(tree.get_node_data("f:%s:People" % cid)["count"], 1, "folder count includes sub-folders")
	eq(tree.get_node_data("all")["count"], total, "all notes count")
	eq(tree.get_node_data("s:" + cid)["count"], Notes.list_notes(cid).size(), "campaign scope count")
	check(tree.get_node_data("f:%s:People" % cid)["droppable"] and tree.get_node_data("f:%s:People" % cid)["draggable"], "folders accept drops and can be dragged")

	# select a folder through the tree
	tree.selected.emit("f:%s:People" % cid)
	eq([view.get("_filter")["campaign"], view.get("_filter")["folder"], list.row_count()], [cid, "People", 1], "folder selection filters the list (recursive)")
	eq((view.get("_crumbs") as Control).get_child_count(), 3, "breadcrumb: scope › folder (with separator)")
	tree.selected.emit("f:%s:People/Tavern" % cid)
	eq((view.get("_crumbs") as Control).get_child_count(), 5, "breadcrumb: scope › folder › sub-folder")

	# new note lands in the selected folder
	view.call("_new_note")
	var fresh: Dictionary = view.get("_current")
	eq([fresh["campaign"], fresh["folder"]], [cid, "People/Tavern"], "new note is created inside the selected folder")
	check(str(fresh["path"]).begins_with(Notes.folder_path(cid, "People/Tavern")), "its file lies in the folder directory")
	(view.get("_md") as MarkdownEditor).text = "Im Ordner geschrieben"
	view.call("_flush")
	eq(Notes.get_note(str(fresh["id"]))["folder"], "People/Tavern", "autosave keeps the folder")

	# create / rename folder
	eq(view.call("_create_folder", cid, "People", "Guards"), "People/Guards", "create a sub-folder")
	eq(view.get("_filter")["folder"], "People/Guards", "new folder gets selected")
	eq(tree.get_selected(), "f:%s:People/Guards" % cid, "tree selection follows")
	check((view.get("_list_empty") as Control).visible, "empty folder shows the empty state")
	eq(view.call("_create_folder", cid, "People", "Guards"), "", "duplicate folder name refused")
	eq(view.call("_create_folder", cid, "", "///"), "", "unusable folder name refused")

	# drag & drop: notes onto a folder (multi), folder onto folder
	view.call("_on_notes_dropped", [ids["scene"], ids["world"]], "f:%s:People/Guards" % cid)
	eq([Notes.get_note(str(ids["scene"]))["folder"], Notes.get_note(str(ids["world"]))["folder"]], ["People/Guards", "People/Guards"], "notes dropped onto a folder move there")
	eq(tree.get_node_data("f:%s:People/Guards" % cid)["count"], 2, "counts refresh after the drop")
	view.call("_on_notes_dropped", [ids["world"]], "s:" + cid)
	eq(Notes.get_note(str(ids["world"]))["folder"], "", "dropping onto the scope moves to its root")
	view.call("_on_notes_dropped", [ids["world"]], "all")
	eq(Notes.get_note(str(ids["world"]))["campaign"], cid, "dropping onto 'All notes' does nothing")
	eq(view.call("_create_folder", cid, "", "Archive"), "Archive", "second top-level folder")
	view.call("_on_folder_dropped", "f:%s:People" % cid, "f:%s:Archive" % cid)
	check(Notes.list_folders(cid).has("Archive/People/Tavern"), "folder dropped onto a folder nests with its sub-folders: " + str(Notes.list_folders(cid)))
	eq(Notes.get_note(str(ids["npc"]))["folder"], "Archive/People/Tavern", "notes follow the nested folder")
	# the open note was inside the moved folder: the editor follows the file
	eq(str(view.get("_current").get("folder", "")).begins_with("Archive/People"), true, "open note follows its moved folder")
	view.call("_apply_rename", cid, "Archive/People", "Folk")
	check(Notes.list_folders(cid).has("Archive/Folk/Guards") and not Notes.list_folders(cid).has("Archive/People"), "rename keeps sub-folders")
	tree.selected.emit("f:%s:Archive/Folk/Tavern" % cid)
	view.call("_apply_rename", cid, "Archive/Folk", "Leute")
	eq(view.get("_filter")["folder"], "Archive/Leute/Tavern", "selection follows a renamed parent folder")
	view.call("_move_folder", cid, "Archive/Leute", cid, "")
	check(Notes.list_folders(cid).has("Leute/Tavern"), "move to the top level")

	# typing in a note whose file was moved meanwhile must not create a second file
	view.call("open", {"note_id": ids["npc"]})
	Notes.move_note(str(ids["npc"]), "Leute")
	(view.get("_md") as MarkdownEditor).text = "Nach dem Verschieben bearbeitet"
	view.call("_flush")
	var after := Notes.get_note(str(ids["npc"]))
	eq([after["folder"], after["body"].strip_edges()], ["Leute", "Nach dem Verschieben bearbeitet"], "edits follow a moved file")
	eq(Store.walk(Notes.folder_path(cid, "Leute/Tavern"), PackedStringArray(["md"])).size(), 1, "no stray copy at the old place")
	after["body"] = "Freundlicher Wirt mit Geheimnis."
	Notes.save_note(after)

	# delete folder: keep notes (move to parent) / delete notes
	view.call("_apply_delete_folder", cid, "Leute/Guards", false)
	eq(Notes.get_note(str(ids["scene"]))["folder"], "Leute", "deleting a folder moves its notes to the parent")
	check(not Notes.list_folders(cid).has("Leute/Guards"), "folder gone")
	var doomed := str(Notes.create_note(cid, "Wegwerfnotiz", {"folder": "Leute/Tavern"})["id"])
	view.call("open", {"note_id": doomed})
	view.call("_apply_delete_folder", cid, "Leute/Tavern", true)
	check(not Notes.has_note(doomed) and not Notes.has_note(str(fresh["id"])), "deleting with notes removes them")
	check((view.get("_current") as Dictionary).is_empty() or view.get("_current")["id"] != doomed, "the open note of a deleted folder is closed")
	await frames(3)
	check(not _tree_keys(view).has("f:%s:Leute/Tavern" % cid), "tree drops the deleted folder")
	# open(args) with a folder + new note via args
	view.call("open", {"campaign_id": cid, "folder": "Leute"})
	eq([view.get("_filter")["folder"], tree.get_selected()], ["Leute", "f:%s:Leute" % cid], "open(folder) selects the folder")
	view.call("open", {"new": true, "campaign_id": cid, "folder": "Leute/Neu", "title": "Per Argument"})
	eq(view.get("_current")["folder"], "Leute/Neu", "open(new, folder) creates the folder on the fly")
	Notes.delete_note(str(view.get("_current")["id"]))
	# clean up: everything back to the root
	for f in ["Leute", "Archive"]:
		Notes.delete_folder(cid, f, false)
	view.call("_reset_filters")
	await frames(3)
	eq(Notes.list_folders(cid).size(), 0, "all test folders removed: " + str(Notes.list_folders(cid)))
	view.queue_free()
	await frames(2)


func _test_display_modes(ctx: Dictionary) -> void:
	var cid := str(ctx["campaign"]["id"])
	var ids: Dictionary = ctx["ids"]
	var view := new_view()
	await frames(10)
	var list: NotesList = view.get("_list")
	eq([list.get_mode(), view.get("_sort"), view.get("_sort_asc")], ["list", "mtime", false], "defaults: list, newest first")
	var split: HSplitContainer = view.get("_split")
	var w_list := split.split_offset
	for mode: String in NotesList.MODES:
		view.call("_set_mode", mode)
		list.size = Vector2(700, 500)
		eq(list.get_mode(), mode, "mode switch: " + mode)
		check(((view.get("_mode_buttons") as Dictionary)[mode] as Button).button_pressed, "mode button pressed: " + mode)
		list.queue_redraw()
		await frames(2)
	check(split.split_offset > w_list, "the table gets a wider list pane")
	check((view.get("_card_fold") as Collapsible).is_expanded() == false, "card size slider folded outside the cards mode")
	view.call("_set_mode", "cards")
	check((view.get("_card_fold") as Collapsible).is_expanded(), "card size slider shown in the cards mode")
	(view.get("_card_slider") as HSlider).value = 300.0
	eq(list.get_card_size(), 300.0, "card size slider resizes the cards")

	# sorting
	view.call("_set_sort", "title", true)
	var rows: Array = view.get("_rows_cache")
	var titles: Array = []
	for r: Dictionary in rows:
		titles.append(str(r["title"]))
	var sorted := titles.duplicate()
	sorted.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	eq(titles, sorted, "sort by title ascending")
	view.call("_set_sort", "title", false)
	eq(str((view.get("_rows_cache") as Array)[0]["title"]), str(sorted[sorted.size() - 1]), "sort by title descending")
	view.call("_set_sort", "type", true)
	rows = view.get("_rows_cache")
	var labels: Array = []
	for r: Dictionary in rows:
		labels.append(Notes.type_label(str(r["type"])).to_lower())
	var sorted_labels := labels.duplicate()
	sorted_labels.sort()
	eq(labels, sorted_labels, "sort by type")
	# table header click: same column toggles the direction, another column switches
	view.call("_set_mode", "table")
	list.sort_requested.emit("type")
	eq([view.get("_sort"), view.get("_sort_asc")], ["type", false], "header click toggles the direction")
	Notes.move_note(str(ids["npc"]), "Zeta")
	Notes.move_note(str(ids["scene"]), "Alpha")
	list.sort_requested.emit("folder")
	eq([view.get("_sort"), view.get("_sort_asc"), list.sort_column], ["folder", true, "folder"], "header click sorts by folder")
	rows = view.get("_rows_cache")
	check(str(rows[rows.size() - 1]["folder"]).is_empty(), "notes without folder sort last")
	check(str(rows[0]["folder_label"]).contains("Alpha"), "folder column shows scope and folder: " + str(rows[0]["folder_label"]))
	list.sort_requested.emit("tags")
	eq(str((view.get("_rows_cache") as Array)[0]["id"]), ids["npc"], "sort by tags: tagged notes first (nsc < welt)")
	list.sort_requested.emit("mtime")
	eq([view.get("_sort"), view.get("_sort_asc")], ["mtime", false], "modified sorts newest first")
	Notes.move_note(str(ids["npc"]), "")
	Notes.move_note(str(ids["scene"]), "")
	Notes.delete_folder(cid, "Zeta", false)
	Notes.delete_folder(cid, "Alpha", false)

	# multi-selection drives the count label and bulk actions
	view.call("_set_mode", "compact")
	view.call("_reset_filters")
	rows = view.get("_rows_cache")
	list.set_selected(str(rows[0]["id"]), false)
	(list.get("_sel") as Dictionary)[rows[1]["id"]] = true
	(list.get("_sel") as Dictionary)[rows[2]["id"]] = true
	list.selection_changed.emit(list.get_selection())
	eq(list.get_selection().size(), 3, "three rows selected")
	check((view.get("_count_label") as Label).text.begins_with("3 "), "count label shows the selection: " + (view.get("_count_label") as Label).text)

	# preferences survive a new view instance (stored per workspace)
	view.call("_set_mode", "cards")
	view.call("_set_sort", "title", true)
	(view.get("_tree") as NotesTree).set_expanded("s:" + cid, false)
	(view.get("_tree") as NotesTree).toggled.emit("s:" + cid, false)
	view.call("_write_prefs")
	var stored: Variant = App.get_setting("notes_view", {})
	check(stored is Dictionary and (stored as Dictionary).has(App.workspace), "preferences stored under the workspace path")
	view.queue_free()
	await frames(2)
	var again := new_view()
	await frames(6)
	eq([(again.get("_list") as NotesList).get_mode(), again.get("_sort"), again.get("_sort_asc")], ["cards", "title", true], "mode and sorting restored")
	eq((again.get("_list") as NotesList).get_card_size(), 300.0, "card size restored")
	check(not (again.get("_tree") as NotesTree).is_expanded("s:" + cid), "folded tree rows restored")
	(again.get("_tree") as NotesTree).set_expanded("s:" + cid, true)
	again.call("_set_mode", "list")
	again.call("_set_sort", "mtime", false)
	again.call("_write_prefs")
	again.queue_free()
	await frames(2)


func _test_widgets() -> void:
	# NotesTree: layout, folding, reveal
	var tree := NotesTree.new()
	tree.size = Vector2(240, 400)
	get_tree().root.add_child(tree)
	var nodes: Array[Dictionary] = [
		{"key": "all", "parent": "", "depth": 0, "label": "All", "kind": "all", "count": 3},
		{"key": "s:", "parent": "", "depth": 0, "label": "Scope", "kind": "scope", "droppable": true},
		{"key": "f::A", "parent": "s:", "depth": 1, "label": "A", "kind": "folder", "droppable": true, "draggable": true},
		{"key": "f::A/B", "parent": "f::A", "depth": 2, "label": "B", "kind": "folder", "droppable": true, "draggable": true},
		{"key": "f::C", "parent": "s:", "depth": 1, "label": "C", "kind": "folder", "droppable": true, "draggable": true},
	]
	tree.set_nodes(nodes)
	var full := tree.content_height()
	eq(full, 5.0 * UI.s(NotesTree.ROW_H), "tree: all rows laid out")
	tree.set_expanded("f::A", false)
	eq(tree.content_height(), 4.0 * UI.s(NotesTree.ROW_H), "tree: collapsing hides the children")
	tree.set_expanded("s:", false)
	eq(tree.content_height(), 2.0 * UI.s(NotesTree.ROW_H), "tree: collapsing a scope hides its whole subtree")
	eq(tree.collapsed_keys().size(), 2, "tree: collapsed keys reported")
	tree.set_selected("f::A/B")
	check(tree.is_expanded("s:") and tree.is_expanded("f::A"), "tree: selecting a hidden row reveals it")
	eq(tree.content_height(), full, "tree: fully expanded again")
	eq(tree.call("_index_at", UI.s(NotesTree.ROW_H) * 2.5), 2, "tree: hit test")
	# long names: middle / end / wrap, tooltip only when shortened
	var font := tree.get_theme_font("font", "Label")
	var fs := tree.get_theme_font_size("font_size", "Label")
	var long_name := "A2.S2.Taverne zum Kupferkessel und Umgebung"
	var short := NotesTree.middle_ellipsis(long_name, font, fs, 120.0)
	check(short.begins_with("A2.") and short.contains("…") and short.ends_with(long_name.right(3)), "tree: middle ellipsis keeps both ends: " + short)
	check(font.get_string_size(short, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= 120.0, "tree: middle ellipsis fits")
	eq(NotesTree.middle_ellipsis("Akt 1", font, fs, 120.0), "Akt 1", "tree: short names stay whole")
	nodes[4]["label"] = long_name
	tree.set_nodes(nodes)
	tree.queue_redraw()
	await get_tree().process_frame
	await get_tree().process_frame
	eq(tree.call("_get_tooltip", Vector2(10, UI.s(NotesTree.ROW_H) * 4.5)), long_name, "tree: a shortened name shows in full as tooltip")
	eq(tree.call("_get_tooltip", Vector2(10, UI.s(NotesTree.ROW_H) * 2.5)), "", "tree: no tooltip for a whole name")
	check(tree.ideal_width() > tree.size.x, "tree: ideal width covers the long name")
	tree.set_label_mode("wrap")
	check(tree.content_height() > full, "tree: wrapping makes the long row taller")
	tree.set_label_mode("middle")
	eq(tree.content_height(), full, "tree: back to one line per row")
	# drop rules: notes onto folders/scopes only; a folder not onto itself, its parent or its children
	eq(tree.call("_drop_target", Vector2(10, UI.s(NotesTree.ROW_H) * 0.5), {"type": "dmc_notes", "ids": ["x"]}), -1, "tree: 'All' takes no drops")
	eq(tree.call("_drop_target", Vector2(10, UI.s(NotesTree.ROW_H) * 2.5), {"type": "dmc_notes", "ids": ["x"]}), 2, "tree: folder takes notes")
	eq(tree.call("_drop_target", Vector2(10, UI.s(NotesTree.ROW_H) * 3.5), {"type": "dmc_note_folder", "key": "f::A"}), -1, "tree: no drop into the own sub-folder")
	eq(tree.call("_drop_target", Vector2(10, UI.s(NotesTree.ROW_H) * 1.5), {"type": "dmc_note_folder", "key": "f::A"}), -1, "tree: no drop onto the current parent")
	eq(tree.call("_drop_target", Vector2(10, UI.s(NotesTree.ROW_H) * 4.5), {"type": "dmc_note_folder", "key": "f::A"}), 4, "tree: folder onto a sibling")
	eq(tree.call("_drop_target", Vector2(10, UI.s(NotesTree.ROW_H) * 1.5), {"type": "dmc_note_folder", "key": "f::A/B"}), 1, "tree: nested folder onto the scope")
	eq(tree.call("_drop_target", Vector2(10, 10), {"type": "other"}), -1, "tree: foreign drag data ignored")
	var got: Array = []
	tree.notes_dropped.connect(func(dropped: Array, key: String) -> void: got.append([dropped, key]))
	tree.call("_drop_data", Vector2(10, UI.s(NotesTree.ROW_H) * 4.5), {"type": "dmc_notes", "ids": ["n1", "n2"]})
	eq(got, [[["n1", "n2"], "f::C"]], "tree: drop emits the ids and the target row")
	tree.queue_free()

	# NotesList: geometry of the modes, selection, drag data
	var list := NotesList.new()
	list.size = Vector2(640, 400)
	get_tree().root.add_child(list)
	var rows: Array[Dictionary] = []
	for i in 40:
		rows.append({"id": "n%02d" % i, "title": "Note %d" % i, "type": "note", "mtime": i, "tags": ["a", "b"], "folder": "F"})
	list.set_rows(rows)
	eq(list.call("_index_at", Vector2(20, UI.s(NotesList.ROW_H) * 1.5)), 1, "list: hit test in list mode")
	list.set_mode("compact")
	eq(list.call("_index_at", Vector2(20, UI.s(NotesList.COMPACT_H) * 3.5)), 3, "list: hit test in compact mode")
	list.set_mode("table")
	eq(list.call("_index_at", Vector2(20, UI.s(NotesList.HEADER_H) * 0.5)), -1, "list: the table header is no row")
	eq(list.call("_index_at", Vector2(20, UI.s(NotesList.HEADER_H) + UI.s(NotesList.TABLE_H) * 2.5)), 2, "list: hit test below the table header")
	eq(list.call("_column_at", 10.0), "title", "list: first column is the title")
	var heard: Array = []
	list.sort_requested.connect(func(c: String) -> void: heard.append(c))
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = Vector2(list.size.x - UI.s(40), UI.s(8))
	list.call("_gui_input", click)
	eq(heard, ["mtime"], "list: clicking the last header sorts by modified")
	list.set_mode("cards")
	list.set_card_size(200.0)
	var cols: int = list.call("_cols")
	check(cols >= 2, "list: several cards per row (%d)" % cols)
	var r1: Rect2 = list.call("_rect_of", 1)
	var rn: Rect2 = list.call("_rect_of", cols)
	check(r1.position.x > 0.0 and is_equal_approx(rn.position.y, r1.position.y + r1.size.y + UI.s(NotesList.CARD_GAP)), "list: card grid wraps into rows")
	eq(list.call("_index_at", r1.get_center()), 1, "list: hit test on a card")
	list.set_card_size(340.0)
	check(int(list.call("_cols")) < cols, "list: bigger cards -> fewer columns")
	# selection: click, Cmd+click, Shift+click, drag data of the whole selection
	list.set_mode("compact")
	var h := float(UI.s(NotesList.COMPACT_H))
	var press := func(row: int, shift: bool, meta: bool) -> void:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = true
		e.position = Vector2(30, h * (row + 0.5))
		e.shift_pressed = shift
		e.meta_pressed = meta
		list.call("_gui_input", e)
	press.call(2, false, false)
	eq(list.get_selection(), ["n02"], "list: click selects one row")
	press.call(5, true, false)
	eq(list.get_selection(), ["n02", "n03", "n04", "n05"], "list: Shift+click selects a range")
	press.call(9, false, true)
	eq(list.get_selection().size(), 5, "list: Cmd+click adds a row")
	press.call(3, false, true)
	eq(list.get_selection().has("n03"), false, "list: Cmd+click removes a row")
	var data: Variant = list.call("_get_drag_data", Vector2(30, h * 4.5))
	eq([data["type"], (data["ids"] as Array).size()], ["dmc_notes", 4], "list: dragging a selected row drags the selection")
	data = list.call("_get_drag_data", Vector2(30, h * 20.5))
	eq(data["ids"], ["n20"], "list: dragging an unselected row drags only that row")
	list.set_selected("n39")
	check(float((list.get("_bar") as VScrollBar).value) > 0.0, "list: selecting scrolls the row into view")
	list.queue_free()


## Thousands of notes: refreshing the list must stay cheap in every display mode.
func _test_many_notes() -> void:
	var c := Campaigns.create_campaign("Massentest")
	var cid := str(c["id"])
	var t0 := Time.get_ticks_msec()
	for i in 3000:
		var folder := "Band %02d/Kapitel %d" % [i % 12, i % 7] if i % 3 != 0 else ""
		var path := Notes.folder_path(cid, folder).path_join("massennotiz-%04d.md" % i)
		Store.ensure_dir(path.get_base_dir())
		var fa := FileAccess.open(path, FileAccess.WRITE)
		fa.store_string("---\ndmc_id: mass%04d\ndmc_type: %s\ndmc_campaign: %s\ntitle: Massennotiz %04d\ntags: [t%d, alle]\n---\n\nInhalt der Notiz Nummer %d.\n\n- Punkt eins\n- Punkt zwei\n" % [i, Notes.TYPES[i % 9], cid, i, i % 25, i])
		fa.close()
	Notes.rescan()
	print("notes_test: 3000 notes written + scanned in %d ms" % (Time.get_ticks_msec() - t0))
	eq(Notes.list_notes(cid).size(), 3000, "mass: all notes indexed")
	var view := new_view()
	await frames(4)
	var waited := 0
	while bool(view.get("_indexing")) and waited < 600:
		await frames(1)
		waited += 1
	var list: NotesList = view.get("_list")
	check(list.row_count() >= 3000, "mass: all rows listed")
	check((view.get("_tree") as NotesTree).node_count() >= 8 * 7 + 8, "mass: folder tree built (%d rows)" % (view.get("_tree") as NotesTree).node_count())
	var worst := 0
	for mode: String in NotesList.MODES:
		view.call("_set_mode", mode)
		for sort: String in ["mtime", "title", "type", "folder", "tags"]:
			t0 = Time.get_ticks_usec()
			view.call("_set_sort", sort, true)
			worst = maxi(worst, Time.get_ticks_usec() - t0)
	print("notes_test: slowest list refresh with 3000 notes: %.1f ms" % (worst / 1000.0))
	check(worst < 400000, "mass: list refresh stays fast (%.1f ms)" % (worst / 1000.0))
	(view.get("_search") as LineEdit).text = "Nummer 2999"
	t0 = Time.get_ticks_usec()
	view.call("_apply_search")
	print("notes_test: full-text search over 3000 notes: %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	eq(list.row_count(), 1, "mass: full-text search finds the one note")
	view.call("_reset_filters")
	(view.get("_tree") as NotesTree).selected.emit("f:%s:Band 04" % cid)
	check(list.row_count() > 0 and list.row_count() < 400, "mass: folder shows only its notes (%d)" % list.row_count())
	# snippets / previews are made lazily: only what was asked for is cached
	var bodies: Dictionary = view.get("_bodies")
	var made := 0
	for id in bodies:
		if (bodies[id] as Dictionary).has("snippet") or (bodies[id] as Dictionary).has("preview"):
			made += 1
	check(made < 200, "mass: snippets are built lazily (%d of %d)" % [made, bodies.size()])
	check(not str(view.call("_preview", "mass0001")).is_empty() and str(view.call("_preview", "mass0001")).contains("\n"), "mass: card preview keeps line breaks")
	view.call("_set_mode", "list")
	view.call("_set_sort", "mtime", false)
	view.call("_write_prefs")
	view.queue_free()
	await frames(2)
	Campaigns.delete_campaign(cid)
	Notes.rescan()

# ================================================================ NotesSync autoload

func _sync(target_id: String = "") -> Dictionary:
	NotesSync.sync_now(target_id)
	check(NotesSync.is_syncing(), "sync is running in the background")
	var res: Dictionary = await NotesSync.sync_finished
	return res


func _test_sync(ctx: Dictionary) -> void:
	var cid := str(ctx["campaign"]["id"])
	var ids: Dictionary = ctx["ids"]
	eq(NotesSync.targets().size(), 0, "no targets yet")
	check(not NotesSync.has_folder_target(), "no folder target yet")
	var folder := _remote.path_join("vault/Table Imp")
	Store.ensure_dir(_remote.path_join("vault/.obsidian"))
	Store.ensure_dir(folder)
	var test: Dictionary = await NotesSync.test_config("folder", {"path": folder})
	check(test["ok"], "folder connection test ok: " + str(test))
	test = await NotesSync.test_config("folder", {"path": _remote.path_join("fehlt")})
	check(not test["ok"], "connection test fails for a missing folder")
	var t := NotesSync.add_target("folder", "", {"path": folder})
	eq([t["name"], t["enabled"], t["provider"]], ["Cloud folder / Obsidian", true, "folder"], "target defaults")
	check(FileAccess.file_exists(App.ws("notes", "sync_targets.json")), "targets persisted in the workspace")
	check(NotesSync.has_folder_target(), "folder target known")

	var total := Notes.list_notes().size()
	var res := await _sync()
	check(res["ok"], "first sync ok: " + str(res["errors"]))
	eq(res["pushed"], total, "first sync pushes every note")
	check(FileAccess.file_exists(folder.path_join("Drachenküste/NPCs/Wirt Bodo.md")), "npc note in the readable layout")
	check(FileAccess.file_exists(folder.path_join("Drachenküste/Sessions/S01 - Auftakt/Scenes/01 - Taverne/Gerüchte.md")), "scene note in the session/scene folder")
	check(FileAccess.file_exists(folder.path_join("Inbox/Idee vom Handy.md")), "inbox note in the global inbox")
	eq(NotesSync.remote_file_path(str(ids["npc"])), folder.path_join("Drachenküste/NPCs/Wirt Bodo.md"), "remote_file_path")
	check(NotesSync.in_obsidian_vault(NotesSync.remote_file_path(str(ids["npc"]))), "vault detection")
	check(NotesSync.obsidian_uri("/a b/c.md") == "obsidian://open?path=%2Fa%20b%2Fc.md", "obsidian uri is percent-encoded")
	var saved := NotesSync.get_target(str(t["id"]))
	check(not str(saved["last_sync"]).is_empty() and saved["last_result"]["ok"], "target status recorded")
	check(NotesSync.log_lines().size() > 0, "sync log written")

	# pull + adopt a file written on the phone
	var npc_file := folder.path_join("Drachenküste/NPCs/Wirt Bodo.md")
	Store.write_text(npc_file, Store.read_text(npc_file).replace("Freundlicher Wirt", "Mürrischer Wirt"))
	Store.write_text(folder.path_join("Drachenküste/Inbox/Unterwegs notiert.md"), "Die Brücke ist eingestürzt.\n")
	res = await _sync(str(t["id"]))
	check(res["ok"], "second sync ok: " + str(res["errors"]))
	eq([res["pulled"], res["adopted"], res["pushed"]], [2, 1, 0], "pull + adoption")
	check(str(Notes.get_note(str(ids["npc"]))["body"]).contains("Mürrischer Wirt"), "Notes rescanned after sync")
	var adopted := NotesOps.find_by_title("Unterwegs notiert")
	check(not adopted.is_empty(), "adopted note is in Notes")
	if not adopted.is_empty():
		var an := Notes.get_note(adopted)
		eq([an["type"], an["campaign"]], ["inbox", cid], "adopted note sits in the campaign inbox")

	# conflict -> UI data -> keep both
	var mine := Notes.get_note(str(ids["npc"]))
	mine["body"] = "Meine Fassung vom Wirt."
	Notes.save_note(mine)
	Store.write_text(npc_file, Store.read_text(npc_file).replace("Mürrischer Wirt mit Geheimnis.", "Deren Fassung vom Wirt."))
	res = await _sync()
	eq(res["conflicts"], 1, "conflict reported")
	var conflicts := NotesSync.conflicts()
	eq(conflicts.size(), 1, "one open conflict")
	check(NotesSync.has_conflict(str(ids["npc"])), "has_conflict")
	var texts := NotesSync.conflict_texts(str(t["id"]), str(ids["npc"]))
	check(str(texts.get("mine", "")).contains("Meine Fassung") and str(texts.get("theirs", "")).contains("Deren Fassung"), "conflict texts for the dialog")
	var dlg := SyncConflictDialog.open(self, str(t["id"]), str(ids["npc"]))
	check(dlg != null, "conflict dialog opens")
	await frames(2)
	if dlg != null:
		dlg.queue_free()
	var before := Notes.list_notes().size()
	var ok: bool = await NotesSync.resolve_conflict(str(t["id"]), str(ids["npc"]), "both")
	check(ok, "resolve_conflict(both)")
	eq(NotesSync.conflicts().size(), 0, "conflict no longer open")
	eq(Notes.list_notes().size(), before + 1, "their version kept as an extra note")
	res = await NotesSync.sync_finished                  # automatic follow-up sync
	check(res["ok"], "follow-up sync ok: " + str(res["errors"]))
	check(Store.read_text(npc_file).contains("Meine Fassung"), "my version won in the target")
	var copy_id := ""
	for e in Notes.list_notes():
		if str(e["title"]).begins_with("Wirt Bodo (conflict"):
			copy_id = str(e["id"])
	check(not copy_id.is_empty() and str(Notes.get_note(copy_id)["body"]).contains("Deren Fassung"), "conflict copy holds their text")
	res = await _sync()
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "stable after conflict resolution")

	# second conflict -> theirs
	mine = Notes.get_note(str(ids["npc"]))
	mine["body"] = "Lokal A"
	Notes.save_note(mine)
	Store.write_text(npc_file, Store.read_text(npc_file).replace("Meine Fassung vom Wirt.", "Remote B"))
	res = await _sync()
	eq(res["conflicts"], 1, "second conflict")
	await NotesSync.resolve_conflict(str(t["id"]), str(ids["npc"]), "theirs")
	await NotesSync.sync_finished
	check(str(Notes.get_note(str(ids["npc"]))["body"]).contains("Remote B"), "theirs applied locally")

	# mass-delete guard through the autoload, then forced
	var kept := Notes.list_notes().size()
	Store.remove_recursive(folder.path_join("Drachenküste"))
	res = await _sync()
	check(res["guard"] and not res["ok"], "guard result reaches sync_finished")
	eq(Notes.list_notes().size(), kept, "guard: no local note deleted")
	check(NotesSync.get_target(str(t["id"]))["last_result"]["guard"], "guard stored for the UI")

	# scope + disabled targets + persistence
	var export_dir := _remote.path_join("tag-folder")
	Store.ensure_dir(export_dir)
	var t2 := NotesSync.add_target("folder", "Unterwegs", {"path": export_dir}, {"tag": "welt", "enabled": false})
	NotesSync.set_enabled(str(t["id"]), false)
	check(not NotesSync.has_folder_target(), "disabled folder target is not offered for Obsidian")
	NotesSync.set_enabled(str(t2["id"]), true)
	res = await _sync()
	eq(res["targets"].keys(), [t2["id"]], "only enabled targets run")
	var sent := Array(Store.walk(export_dir, PackedStringArray(["md"]))).map(func(x: String) -> String: return x.get_file())
	eq(sent, ["Weltübersicht.md"], "tag scope limits what is sent")
	eq(NotesSync.export_markdown([ids["scene"], ids["world"], "unbekannt"], _remote.path_join("manual")), 2, "export_markdown writes the selected notes")
	check(FileAccess.file_exists(_remote.path_join("manual/Gerüchte.md")), "exported file exists")
	NotesSync.call("_reload")
	eq(NotesSync.targets().size(), 2, "targets reloaded from disk")
	eq(NotesSync.get_target(str(t2["id"]))["tag"], "welt", "target scope persisted")
	var edit := NotesSync.get_target(str(t2["id"]))
	edit["name"] = "Unterwegs (Welt)"
	NotesSync.save_target(edit)
	eq(NotesSync.get_target(str(t2["id"]))["name"], "Unterwegs (Welt)", "save_target")
	NotesSync.remove_target(str(t2["id"]))
	eq(NotesSync.targets().size(), 1, "remove_target")
	check(not DirAccess.dir_exists_absolute(NotesSync.state_dir(str(t2["id"]))), "state of the removed target deleted")
	eq(NotesSync.summarize({"ok": true, "pushed": 2, "pulled": 1, "conflicts": 1, "errors": []}), "2 sent, 1 received, 1 conflict", "summarize")
	eq(NotesSync.summarize({"ok": true, "errors": []}), "Everything up to date", "summarize: nothing to do")
	var layout := NotesSync.layout_snapshot()
	eq(layout[cid]["sessions"][ctx["session"]["id"]]["scenes"][ctx["scene"]["id"]]["title"], "Taverne", "layout snapshot from Campaigns")


func _test_dialogs() -> void:
	var panel := SyncPanel.open(self)
	await frames(3)
	check(panel != null and panel.visible, "sync panel opens")
	var t := NotesSync.targets()[0]
	var seen := 0
	for variant: Array in [[{}, ""], [t, ""], [{}, "notion"], [{}, "joplin"], [{}, "webdav"], [{}, "github"]]:
		var d := SyncTargetDialog.open(self, variant[0], variant[1])     # opened on top of the panel
		await frames(2)
		for c in d.get_children():
			if not (c is SyncTargetDialog):
				continue
			seen += 1
			if (variant[0] as Dictionary).is_empty() and str(variant[1]).is_empty():
				check(d.get_ok_button().disabled, "provider picker cannot be saved")
				c.call("_show_form", "folder")
				(c.get("_fields")["path"] as LineEdit).text = _remote.path_join("vault")
				c.call("_on_path_changed")
				check(not d.get_ok_button().disabled, "form with name + path can be saved")
				eq((c.get("_name") as LineEdit).text, "Obsidian", "name suggested from the folder")
				check((c.get("_hint") as Control).get_child_count() >= 1, "vault root warning shown")
				(c.get("_fields")["path"] as LineEdit).text = ""
				c.call("_on_path_changed")
				check(d.get_ok_button().disabled, "form without path cannot be saved")
			elif str(variant[1]) == "webdav" or str(variant[1]) == "github":
				check(d.get_ok_button().disabled, "%s needs its settings" % variant[1])
			elif not (variant[0] as Dictionary).is_empty():
				check(not d.get_ok_button().disabled, "existing target is valid")
				eq((c.get("_fields")["path"] as LineEdit).text, str(t["config"]["path"]), "edit form shows the stored path")
		await frames(2)
		d.queue_free()
		await frames(2)
	eq(seen, 6, "all target forms built")
	panel.queue_free()
	await frames(2)


## English is the source language; German comes from notes/i18n_de.gd (and sync/i18n_de.gd).
func _test_i18n() -> void:
	eq(I18n.language, "en", "tests run in English")
	var vs: GDScript = load("res://notes/notes_view.gd")
	var ls: GDScript = load("res://notes/notes_list.gd")
	I18n.setup("de")
	eq(I18n.t("Sync targets"), "Sync-Ziele", "de: toolbar button")
	eq(I18n.t("%d notes") % 3, "3 Notizen", "de: count, formatted after translating")
	eq(SyncPanel.fmt_stamp("2020-03-04T05:06:07"), "04.03.2020 05:06", "de: date pattern")
	check(SyncPanel.fmt_stamp(Time.get_datetime_string_from_system()).begins_with("Heute "), "de: today's stamp")
	var keys := PackedStringArray()
	for d: Array in vs.get_script_constant_map()["MODE_DEFS"]:
		keys.append(str(d[2]))
	for d: Array in vs.get_script_constant_map()["SORTS"]:
		keys.append(str(d[0]))
	for d: Array in ls.get_script_constant_map()["COLUMNS"]:
		keys.append(str(d[1]))
	# identical in both languages
	var missing := Array(I18n.missing("de", keys)).filter(func(k: String) -> bool: return k != "Tags")
	eq(missing, [], "de: every const-table label has a German translation")
	I18n.setup("en")
	eq(I18n.t("Sync targets"), "Sync targets", "back to English")
