extends Node
## Wave 7 (notesync): "Clean up formatting" with the user's damaged note, Apple Notes retirement / migration,
## cloud-folder detection, the inbox (new notes from on the go, badge API of the main shell) and session-log
## summary notes (journal module) travelling through a sync target like any other note.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesync_test.gd

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a).substr(0, 400), str(b).substr(0, 400)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-notesync-%d" % (randi() % 100000000))
	_test_cleanup()
	_test_retired()
	_test_cloud_folders()
	_test_badge_api()
	await _test_inbox_and_journal()
	OS.execute("rm", ["-rf", _tmp])
	print("notesync_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


## The user's sample: front-matter title "Unbenannt", body with a duplicated H1 and literal <b> tags.
func _test_cleanup() -> void:
	var sample := "# Notiz 1\n\n# <b>Tolle sachen</b>\n\n- alles wichtige\n\n- [ ] asd"
	var n := Notes.create_note("", "Unbenannt", {"body": sample})
	var code := Notes.create_note("", "Code", {"body": "Inline `<b>x</b>` bleibt.\n\n```html\n<b>y</b><br>\n```\n"})
	var fine := Notes.create_note("", "Sauber", {"body": "**fett** und *kursiv*\n"})
	eq(NotesOps.formatting_candidates([n["id"], code["id"], fine["id"]]), [n["id"]], "only the damaged note needs a clean-up (code is never touched)")
	var res := NotesOps.clean_formatting([n["id"], code["id"], fine["id"]])
	eq(res["changed"], 1, "one note cleaned")
	var after := Notes.get_note(str(n["id"]))
	eq(after["title"], "Notiz 1", "placeholder title replaced by the first heading")
	eq(str(after["body"]).strip_edges(), "# **Tolle sachen**\n\n- alles wichtige\n\n- [ ] asd", "tags became Markdown, the title heading moved into the title")
	eq((res["backups"] as Array).size(), 1, "backup written")
	if (res["backups"] as Array).size() == 1:
		var backup := str(res["backups"][0])
		check(backup.contains("/notes/.backup/") and Store.read_text(backup).contains("<b>Tolle sachen</b>"), "backup holds the old text: " + backup)
	eq(NotesOps.formatting_candidates([n["id"]]), [], "idempotent: nothing left to clean")
	check(not Notes.list_notes().any(func(e: Dictionary) -> bool: return str(e["path"]).contains("/.backup/")), "backups are never listed as notes")
	# rendering of the same text (without cleaning) shows no literal tags
	var bb := Markdown.to_bbcode(sample)
	check(not bb.contains("<b>"), "preview renders <b> as formatting: " + bb)
	for id in [n["id"], code["id"], fine["id"]]:
		Notes.delete_note(str(id))


## Apple Notes targets: switched off once, explained, never synced, only removable.
func _test_retired() -> void:
	check(NotesSync.is_retired("apple") and not NotesSync.is_retired("folder"), "apple is retired")
	check(NotesSync.PROVIDERS.all(func(p: Dictionary) -> bool: return p["id"] != "apple"), "apple is no longer offered")
	check(not ResourceLoader.exists("res://sync/apple_notes_provider.gd"), "provider file removed")
	var info := NotesSync.provider_info("apple")
	check(info.get("retired", false) and not str(info.get("text", "")).is_empty(), "retired info for the card")
	var path := App.ws("notes", "sync_targets.json")
	Store.write_json(path, {"version": 2, "targets": [
		{"id": "old-apple", "provider": "apple", "name": "Apple Notizen", "enabled": true, "config": {"mode": "export", "path": _tmp.path_join("x")}},
		{"id": "fold", "provider": "folder", "name": "Ordner", "enabled": true, "config": {"path": _tmp.path_join("remote")}}]})
	NotesSync.call("_reload")
	var t := NotesSync.get_target("old-apple")
	eq([t.get("enabled"), t.get("retired_notice")], [false, true], "apple target switched off and marked")
	eq(NotesSync.enabled_count(), 1, "only the folder target counts")
	NotesSync.set_enabled("old-apple", true)
	eq(NotesSync.get_target("old-apple")["enabled"], false, "a retired target cannot be switched on")
	check(NotesSync.make_provider(t) == null, "no provider for a retired target")
	var saved: Variant = Store.read_json(path, {})
	check(JSON.stringify(saved).contains("retired_notice"), "migration persisted (the notice shows once)")
	NotesSync.call("_reload")
	eq(NotesSync.call("_retire_targets"), 0, "second load: nothing new to announce")
	NotesSync.remove_target("old-apple")
	NotesSync.remove_target("fold")
	eq(NotesSync.targets().size(), 0, "cleaned up")


func _test_cloud_folders() -> void:
	var home := _tmp.path_join("home")
	for d in ["Library/Mobile Documents/iCloud~md~obsidian/Documents/Abenteuer", "Library/Mobile Documents/iCloud~md~obsidian/Documents/.trash",
			"Library/Mobile Documents/com~apple~CloudDocs", "Library/CloudStorage/OneDrive-Persönlich", "Library/CloudStorage/GoogleDrive-gm@example.com/Meine Ablage",
			"Library/CloudStorage/Dropbox", "Library/CloudStorage/Box-Box", "Nextcloud", "Sync/Notizen", "Library/Application Support/Syncthing"]:
		Store.ensure_dir(home.path_join(d))
	Store.write_text(home.path_join("Library/Application Support/Syncthing/config.xml"),
		"<configuration><folder id=\"a\" label=\"Handy-Notizen\" path=\"~/Sync/Notizen\" type=\"sendreceive\"></folder><folder id=\"b\" label=\"\" path=\"/gibt/es/nicht\"></folder></configuration>")
	var found := CloudFolders.detect(home)
	var kinds := found.map(func(e: Dictionary) -> String: return e["kind"])
	eq(kinds, ["obsidian", "icloud", "box", "dropbox", "gdrive", "onedrive", "nextcloud", "syncthing"], "all cloud folders detected")
	var by := {}
	for e in found:
		by[e["kind"]] = e
	eq(by["obsidian"]["label"], "Obsidian: Abenteuer", "vault name")
	eq(by["gdrive"]["path"], home.path_join("Library/CloudStorage/GoogleDrive-gm@example.com/Meine Ablage/Table Imp"), "Google Drive: My Drive sub-folder + Table Imp")
	eq(by["onedrive"]["label"], "OneDrive (Persönlich)", "OneDrive account label")
	eq([by["syncthing"]["label"], by["syncthing"]["root"]], ["Syncthing: Handy-Notizen", home.path_join("Sync/Notizen")], "Syncthing folder from config.xml")
	for e in found:
		check(not CloudFolders.hint(str(e["kind"])).is_empty(), "mobile hint for " + str(e["kind"]))
	eq(CloudFolders.detect(_tmp.path_join("leer")).size(), 0, "nothing found in an empty home")
	# write / read check of a folder target
	var fp := FolderProvider.new({"path": home.path_join("Library/CloudStorage/Dropbox")})
	var r := fp.check()
	check(r["ok"] and str(r["info"]).contains("Write and read check passed"), "folder check writes and reads back: " + str(r))


func _test_badge_api() -> void:
	var main: Control = load("res://app/main.gd").new()
	main.call("set_nav_badge", "notes", "3")
	eq(main.call("get_nav_badge", "notes"), "3", "badge text stored")
	var b := Button.new()
	(main.get("_nav_buttons") as Dictionary)["notes"] = b
	main.call("set_nav_badge", "notes", "4")
	var labels := b.get_children().filter(func(c: Node) -> bool: return c is Label)
	eq(labels.size(), 1, "badge label on the nav button")
	if labels.size() == 1:
		eq((labels[0] as Label).text, "4", "badge text shown")
	main.call("set_nav_badge", "notes", "")
	eq(main.call("get_nav_badge", "notes"), "", "badge removed")
	await_free(b)
	main.free()


func await_free(n: Node) -> void:
	for c in n.get_children():
		c.free()
	n.free()


## A file dropped into "Inbox/" of a folder target on the go arrives as a NEW inbox note (counted until opened
## or assigned); a session summary note of the journal module syncs like any other note.
func _test_inbox_and_journal() -> void:
	var remote := _tmp.path_join("handy")
	Store.ensure_dir(remote)
	var c := Campaigns.create_campaign("Nebelküste")
	var s := Campaigns.create_session(c["id"], "Ankunft")
	var summary := Notes.create_note(c["id"], "Summary – S1", {"type": "session", "session": s["id"], "folder": "Sessions", "tags": ["session-log"], "body": "- 20:15 Tür geöffnet\n- 20:40 Goblin besiegt\n"})
	var t := NotesSync.add_target("folder", "Handy", {"path": remote})
	NotesSync.sync_now(str(t["id"]))
	var res: Dictionary = await NotesSync.sync_finished
	check(res["ok"], "first sync ok " + str(res["errors"]))
	var files := Array(Store.walk(remote, PackedStringArray(["md"]))).map(func(p: String) -> String: return p.trim_prefix(remote + "/"))
	check(files.has("Nebelküste/Sessions/S01 - Ankunft/Sessions/Summary – S1.md"), "session summary note synced into its session folder: " + str(files))
	eq(NotesSync.inbox_new_count(), 0, "no new inbox notes yet")

	Store.write_text(remote.path_join("Inbox/Idee aus der Bahn.md"), "Der Fährmann erkennt die Gruppe wieder.\n")
	var rel := "Nebelküste/Sessions/S01 - Ankunft/Sessions/Summary – S1.md"
	Store.write_text(remote.path_join(rel), Store.read_text(remote.path_join(rel)).replace("Goblin besiegt", "Goblin besiegt (unterwegs ergänzt)"))
	NotesSync.sync_now(str(t["id"]))
	res = await NotesSync.sync_finished
	eq(NotesSync.inbox_new_count(), 1, "one new inbox note")
	var nid := ""
	for id in NotesSync.inbox_new():
		nid = id
	var n := Notes.get_note(nid)
	eq([n.get("title"), n.get("type")], ["Idee aus der Bahn", "inbox"], "the phone note is in the inbox")
	check(Notes.get_note(str(summary["id"]))["body"].contains("unterwegs ergänzt"), "session summary edited on the go came back")
	eq(Notes.get_note(str(summary["id"]))["folder"], "Sessions", "summary note keeps its folder")
	check(FileAccess.file_exists(App.cache_dir("sync").path_join("inbox_new.json")), "new inbox notes persisted")
	# a reload keeps the list, opening marks it seen
	NotesSync.call("_load_inbox")
	eq(NotesSync.inbox_new_count(), 1, "kept after a reload")
	NotesSync.mark_inbox_seen(nid)
	eq(NotesSync.inbox_new_count(), 0, "seen")
	# assigning a new inbox note removes it from the list, too
	Store.write_text(remote.path_join("Inbox/Zweite Idee.md"), "Noch eine.\n")
	NotesSync.sync_now(str(t["id"]))
	res = await NotesSync.sync_finished
	eq(NotesSync.inbox_new_count(), 1, "second inbox note")
	var nid2 := str(NotesSync.inbox_new()[0])
	NotesOps.assign(nid2, c["id"], "", "", "note")
	eq(NotesSync.inbox_new_count(), 0, "assigned notes are no longer new")
	NotesSync.remove_target(str(t["id"]))
