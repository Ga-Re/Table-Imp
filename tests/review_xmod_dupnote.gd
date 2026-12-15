extends Node
## Reviewer (xmod): a note file duplicated outside the app (Obsidian "Make a copy", Finder duplicate, iCloud
## conflict copy "Note 2.md") carries the same dmc_id as its original.
var failures := 0

func note(msg: String) -> void:
	print("XMOD: " + msg)

func _vault_dump(vault: String) -> void:
	for f in Store.walk(vault, PackedStringArray(["md"])):
		var txt := FileAccess.get_file_as_string(f)
		note("   vault %s  | body: %s" % [f.trim_prefix(vault), txt.substr(txt.find("\n---\n", 4) + 5).strip_edges().replace("\n", " / ").left(70)])

func run() -> void:
	# ---- D1: duplicate inside the workspace notes folder
	var n := Notes.create_note("", "Tavern", {"body": "Original tavern text."})
	var path := str(n["path"])
	var copy := path.get_base_dir().path_join("Tavern copy.md")
	var txt := FileAccess.get_file_as_string(path).replace("Original tavern text.", "COPY: a different inn, written later.").replace("title: Tavern", "title: Second Inn")
	var fa := FileAccess.open(copy, FileAccess.WRITE)
	fa.store_string(txt)
	fa.close()
	Notes.rescan()
	var titles: Array = []
	for e in Notes.list_notes():
		titles.append("%s (%s)" % [e["title"], str(e["path"]).get_file()])
	note("D1 files on disk: %s" % str(Store.list_files(path.get_base_dir(), "md")))
	note("D1 notes listed by the app: %s" % str(titles))

	# ---- D2: duplicate made in the synced vault (phone / Obsidian)
	DirAccess.remove_absolute(copy)
	Notes.rescan()
	var vault := App.cache_dir("xmod-vault-dup")
	var t := NotesSync.add_target("folder", "Vault", {"path": vault})
	NotesSync.sync_now(str(t["id"]))
	var res: Dictionary = await NotesSync.sync_finished
	note("D2 first sync: %s" % NotesSync.summarize(res))
	_vault_dump(vault)
	var remote := ""
	for f in Store.walk(vault, PackedStringArray(["md"])):
		remote = f
	var rtxt := FileAccess.get_file_as_string(remote)
	var rcopy := remote.get_base_dir().path_join("Tavern 1.md")
	fa = FileAccess.open(rcopy, FileAccess.WRITE)
	fa.store_string(rtxt.replace("Original tavern text.", "PHONE COPY: notes for a new inn."))
	fa.close()
	for round in 3:
		await get_tree().create_timer(1.1).timeout
		NotesSync.sync_now(str(t["id"]))
		res = await NotesSync.sync_finished
		note("D2 sync #%d after duplicating in the vault: %s errors=%s warnings=%s" % [round + 2, NotesSync.summarize(res), str(res.get("errors", [])), str(res.get("warnings", []))])
		_vault_dump(vault)
		var loc: Array = []
		for e in Notes.list_notes():
			loc.append("%s: %s" % [e["title"], str(Notes.get_note(str(e["id"]))["body"]).strip_edges().left(50)])
		note("   local notes: %s" % str(loc))
