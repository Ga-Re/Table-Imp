extends Node
## Reviewer (seven): note folders, display modes, Finder-made folders, folder <-> sync mapping. Headless.
var failures := 0

func _f(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame

func note(m: String) -> void:
	print("RV: " + m)

func check(ok: bool, m: String) -> void:
	note(("ok   " if ok else "FAIL ") + m)

func files(dir: String) -> PackedStringArray:
	var out := RvSeven.tree_files(dir)
	out.sort()
	return out

func sync(t: Dictionary) -> Dictionary:
	NotesSync.sync_now(str(t["id"]))
	var res: Dictionary = await NotesSync.sync_finished
	await _f(3)
	return res

func run() -> void:
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _f(5)
	var c := Campaigns.create_campaign("Grauenfels")
	var cid := str(c["id"])
	# ---------- A: API
	check(Notes.create_folder("", "NPCs/Villains") == "NPCs/Villains", "nested create")
	check(Notes.create_folder(cid, "Lore") == "Lore", "campaign folder")
	var a := Notes.create_note("", "Baron Vex", {"folder": "NPCs/Villains", "body": "evil"})
	var b := Notes.create_note("", "Baron Vex", {"folder": "NPCs", "body": "duplicate title in parent"})
	var l := Notes.create_note(cid, "Mine history", {"folder": "Lore", "body": "old"})
	note("files: %s" % str(files(App.ws("notes"))))
	check(Notes.rename_folder("", "NPCs/Villains", "NPCs") == "", "rename onto existing parent refused")
	Notes.create_folder("", "Other")
	check(Notes.rename_folder("", "NPCs", "Other") == "", "rename onto existing folder refused")
	# delete folder keeping notes: both "Baron Vex" files have distinct id suffixes -> ok
	Notes.delete_folder("", "NPCs/Villains", false)
	check(str(Notes.get_note(str(a["id"])).get("folder")) == "NPCs", "delete folder keeps note in parent: %s" % str(Notes.get_note(str(a["id"])).get("folder")))
	check(not DirAccess.dir_exists_absolute(App.ws("notes", "NPCs", "Villains")), "deleted folder gone")

	# ---------- B: Finder-made content
	var fdir := App.ws("notes", "From Finder", "Deep")
	DirAccess.make_dir_recursive_absolute(fdir)
	DirAccess.make_dir_recursive_absolute(App.ws("notes", "Empty Finder"))
	Store.write_text(fdir.path_join("Idea.md"), "# Idea\n\nplain file without frontmatter\n")
	Store.write_text(fdir.path_join("photo.png"), "not really a png")
	DirAccess.make_dir_recursive_absolute(App.ws("campaigns", cid, "notes", "Finder Camp"))
	Store.write_text(App.ws("campaigns", cid, "notes", "Finder Camp", "Camp idea.md"), "camp text\n")
	Notes.rescan()
	await _f(3)
	note("folders global: %s" % str(Notes.list_folders("")))
	note("folders campaign: %s" % str(Notes.list_folders(cid)))
	var idea := {}
	var camp := {}
	for e: Dictionary in Notes.list_notes("*"):
		if str(e["title"]) == "Idea":
			idea = e
		if str(e["title"]).begins_with("Camp idea"):
			camp = e
	check(not idea.is_empty() and str(idea.get("folder")) == "From Finder/Deep", "Finder note listed in its folder: %s" % str(idea).left(200))
	check(not camp.is_empty() and str(camp.get("campaign")) == cid and str(camp.get("folder")) == "Finder Camp", "Finder note in campaign root belongs to campaign: %s" % str(camp).left(220))
	if not idea.is_empty():
		var id1 := str(idea["id"])
		Notes.rescan()
		var again := false
		for e: Dictionary in Notes.list_notes("*"):
			if str(e["id"]) == id1:
				again = true
		check(again, "Finder note keeps a stable id across rescans (id=%s)" % id1)
		note("Idea.md on disk after rescans: %s" % FileAccess.get_file_as_string(fdir.path_join("Idea.md")).left(120).replace("\n", "\\n"))
		# delete Finder folder with "keep notes": non-note file inside
		Notes.delete_folder("", "From Finder/Deep", false)
		note("after delete(keep) of From Finder/Deep: %s" % str(files(App.ws("notes", "From Finder"))))
		check(FileAccess.file_exists(fdir.path_join("photo.png")) or FileAccess.file_exists(App.ws("notes", "From Finder", "photo.png")), "non-note file in a deleted folder is not destroyed")

	# ---------- C: view: rename folder while its note is open with unsaved text
	App.navigate("notes", {"note_id": l["id"]})
	await _f(10)
	var nv: Node = RvSeven.find_script(main, "notes_view.gd")[0]
	var md: MarkdownEditor = nv.get("_md")
	md.focus_editor()
	await _f(2)
	for ch in "XY":
		var e := InputEventKey.new()
		e.unicode = ch.unicode_at(0)
		e.pressed = true
		get_viewport().push_input(e)
	await _f(1)
	nv.call("_apply_rename", cid, "Lore", "World lore")
	await _f(2)
	for ch in "ZW":
		var e := InputEventKey.new()
		e.unicode = ch.unicode_at(0)
		e.pressed = true
		get_viewport().push_input(e)
	await get_tree().create_timer(1.5).timeout
	nv.call("_flush")
	var cf := files(App.ws("campaigns", cid, "notes"))
	note("campaign notes after rename while typing: %s" % str(cf))
	var ln: Dictionary = Notes.get_note(str(l["id"]))
	check(str(ln.get("folder")) == "World lore" and str(ln.get("body")).contains("XY") and str(ln.get("body")).contains("ZW"), "note followed the renamed folder with all typed text: folder=%s body=%s" % [ln.get("folder"), str(ln.get("body")).replace("\n", "\\n")])
	check(not DirAccess.dir_exists_absolute(App.ws("campaigns", cid, "notes", "Lore")), "old folder not resurrected")

	# ---------- F: sync with a FolderProvider target
	var vault := App.workspace.path_join("_vault")
	DirAccess.make_dir_recursive_absolute(vault)
	var t := NotesSync.add_target("folder", "Vault", {"path": vault})
	var res := await sync(t)
	note("sync 1: %s" % NotesSync.summarize(res))
	note("vault: %s" % str(files(vault)))
	# remote: move a note into a new folder on the remote side
	var remote_a := ""
	for f in files(vault):
		if f.get_file() == "Mine history.md":
			remote_a = f
	check(not remote_a.is_empty(), "campaign note mirrored into its folder: %s" % remote_a)
	if not remote_a.is_empty():
		var new_rel := remote_a.get_base_dir().get_base_dir().path_join("Phone folder").path_join("Mine history.md")
		DirAccess.make_dir_recursive_absolute(vault.path_join(new_rel).get_base_dir())
		DirAccess.rename_absolute(vault.path_join(remote_a), vault.path_join(new_rel))
		res = await sync(t)
		note("sync 2 (remote move %s -> %s): %s" % [remote_a, new_rel, NotesSync.summarize(res)])
		check(str(Notes.get_note(str(l["id"])).get("folder")) == "Phone folder", "remote move arrives locally: folder=%s" % str(Notes.get_note(str(l["id"])).get("folder")))
		note("campaign notes local: %s" % str(files(App.ws("campaigns", cid, "notes"))))
	# local: rename a folder, sync
	var before_v := files(vault)
	check(Notes.rename_folder("", "NPCs", "People") == "People", "local rename NPCs -> People")
	res = await sync(t)
	note("sync 3 (local folder rename): %s" % NotesSync.summarize(res))
	var after_v := files(vault)
	note("vault after: %s" % str(after_v))
	var stale := 0
	for f in after_v:
		if f.contains("/NPCs/") and f.begins_with("Notes/"):
			stale += 1
	check(stale == 0 and after_v.size() == before_v.size(), "remote folder renamed without leftovers/duplicates (%d -> %d files, stale %d)" % [before_v.size(), after_v.size(), stale])
	check(not DirAccess.dir_exists_absolute(vault.path_join("Notes/NPCs")), "old remote dir Notes/NPCs removed")
	# conflict: both sides edit the same note + remote moves it while local renames folder
	var ra := ""
	for f in after_v:
		if f.begins_with("Notes/People/") and f.get_file() == "Baron Vex.md":
			ra = f
	note("remote Baron Vex files: %s" % str(Array(after_v).filter(func(f: String) -> bool: return f.get_file().begins_with("Baron Vex"))))
	if not ra.is_empty():
		var txt := FileAccess.get_file_as_string(vault.path_join(ra))
		Store.write_text(vault.path_join(ra), txt + "\nremote line\n")
		var na: Dictionary = Notes.get_note(str(a["id"]))
		var nb: Dictionary = Notes.get_note(str(b["id"]))
		for n: Dictionary in [na, nb]:
			n["body"] = str(n["body"]) + "\nlocal line"
			Notes.save_note(n)
		Notes.rename_folder("", "People", "Cast")
		res = await sync(t)
		note("sync 4 (edit both sides + local folder rename): %s  conflicts=%d" % [NotesSync.summarize(res), NotesSync.conflicts().size()])
		note("vault: %s" % str(files(vault)))
		for n: Dictionary in [Notes.get_note(str(a["id"])), Notes.get_note(str(b["id"]))]:
			note("  local %s folder=%s body=%s" % [n["title"], n["folder"], str(n["body"]).replace("\n", "\\n")])
		res = await sync(t)
		note("sync 5 (idle): %s" % NotesSync.summarize(res))
	# Finder-made empty folder mirrored? and remote-made empty folder
	DirAccess.make_dir_recursive_absolute(vault.path_join("Notes/Made on phone"))
	res = await sync(t)
	note("sync 6: %s; local folders: %s" % [NotesSync.summarize(res), str(Notes.list_folders(""))])

	# ---------- D: 2,000 notes, display modes
	var t0 := Time.get_ticks_msec()
	for i in 2000:
		Notes.create_note("" if i % 2 == 0 else cid, "Note %04d about %s" % [i, ["dragons", "taverns", "mines", "kings"][i % 4]], {"folder": "Bulk/F%02d" % (i % 40), "body": "Body %d\n\n- item\n- [[Baron Vex]]\n" % i, "tags": ["t%d" % (i % 7)]})
	note("created 2000 notes in %d ms" % (Time.get_ticks_msec() - t0))
	await _f(30)
	await get_tree().create_timer(1.0).timeout
	nv.call("_on_tree_selected", "all") if false else null
	for mode: String in NotesList.MODES:
		t0 = Time.get_ticks_usec()
		nv.call("_set_mode", mode)
		var t1 := Time.get_ticks_usec()
		await _f(1)
		var t2 := Time.get_ticks_usec()
		nv.call("_refresh_list")
		var t3 := Time.get_ticks_usec()
		note("mode %-7s set %.1f ms, next frame %.1f ms, full _refresh_list %.1f ms (rows=%s)" % [mode, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0, str((nv.get("_list") as Object).call("row_count") if (nv.get("_list") as Object).has_method("row_count") else "?")])
	var search: LineEdit = nv.get("_search")
	t0 = Time.get_ticks_usec()
	search.text = "dragons"
	search.text_changed.emit("dragons")
	nv.call("_do_refresh")
	note("search 'dragons' refresh: %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	search.text = ""
	search.text_changed.emit("")
	t0 = Time.get_ticks_usec()
	Notes.rescan()
	note("Notes.rescan with 2000+: %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	# ---------- E: persistence of mode
	nv.call("_set_mode", "cards")
	nv.call("_write_prefs")
	main.queue_free()
	await _f(5)
	var main2: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main2)
	await _f(5)
	App.navigate("notes")
	await _f(5)
	var nv2: Node = RvSeven.find_script(main2, "notes_view.gd")[0]
	check(str(nv2.get("_mode")) == "cards", "display mode persisted across rebuild: %s" % str(nv2.get("_mode")))
