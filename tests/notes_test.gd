extends Node
## Notes module tests (the notes view is gone, wiki merge): NotesOps
## (relocation / inbox assignment / wikilinks / folders), NotesSync autoload end to end against a temp folder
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


func run() -> void:
	_remote = App.workspace.get_base_dir().path_join("dmc-notestest-%d" % (randi() % 100000000))
	Store.ensure_dir(_remote)
	var ctx := _seed()
	_test_ops(ctx)
	_test_folders(ctx)
	_test_i18n()
	await _test_sync(ctx)
	await _test_dialogs()
	OS.execute("rm", ["-rf", _remote])          # contains hidden files Store.remove_recursive skips
	print("notes_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ notes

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


# ================================================================ folders

func _test_folders(ctx: Dictionary) -> void:
	var cid := str(ctx["campaign"]["id"])
	var ids: Dictionary = ctx["ids"]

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

	# clean up: everything back to the root
	for f: String in Notes.list_folders(cid):
		if not f.contains("/"):
			Notes.delete_folder(cid, f, false)
	eq(Notes.list_folders(cid).size(), 0, "all test folders removed: " + str(Notes.list_folders(cid)))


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
	I18n.setup("de")
	eq(I18n.t("Sync all"), "Alle synchronisieren", "de: the sync panel")
	eq(I18n.t("%d notes") % 3, "3 Notizen", "de: count, formatted after translating")
	eq(SyncPanel.fmt_stamp("2020-03-04T05:06:07"), "04.03.2020 05:06", "de: date pattern")
	check(SyncPanel.fmt_stamp(Time.get_datetime_string_from_system()).begins_with("Heute "), "de: today's stamp")
	I18n.setup("en")
	eq(I18n.t("Sync all"), "Sync all", "back to English")
