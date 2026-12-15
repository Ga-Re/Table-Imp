extends Node
## Sync logic tests: diff3, layout, FolderProvider + SyncEngine full matrix, Notion/Joplin fixtures,
## Markdown <-> HTML converter. Everything happens in temp folders next to the temp workspace.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sync_test.gd

var failures := 0
var _seq := 0
var _tmp := ""

const CAMPAIGNS := {
	"c1": {"name": "Drachenküste", "sessions": {
		"s1": {"number": 1, "title": "Auftakt", "scenes": {"sc1": {"order": 0, "title": "Taverne"}, "sc2": {"order": 1, "title": "Überfall"}}},
		"s3": {"number": 3, "title": "Die Gruft", "scenes": {}},
	}},
}


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a).substr(0, 300), str(b).substr(0, 300)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-synctest-%d" % (randi() % 100000000))
	_test_diff3()
	_test_layout()
	_test_notion()
	_test_joplin()
	_test_md_html()
	_test_i18n()
	_test_secrets()
	await _test_push_pull()
	await _test_identical_and_conflict()
	await _test_auto_merge()
	await _test_rename()
	await _test_deletes()
	await _test_adopt()
	await _test_guard()
	await _test_ignored()
	_test_folder_layout()
	_test_folder_providers()
	await _test_folder_roundtrip()
	await _test_folder_rename()
	await _test_empty_folders()
	await _test_notebook_folders()
	OS.execute("rm", ["-rf", _tmp])          # contains hidden files Store.remove_recursive skips
	print("sync_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

## Wave 5: tokens never land in the workspace file; legacy plain tokens are migrated on load.
func _test_secrets() -> void:
	eq(SyncSecrets.backend(), "settings", "isolated runs never touch the keychain")
	var path := App.ws("notes", "sync_targets.json")
	var t := NotesSync.add_target("notion", "N", {"token": "ntn_secret123", "data_source_id": "abc"})
	var id := str(t["id"])
	check(not Store.read_text(path).contains("ntn_secret123"), "token not written to the workspace")
	check(Store.read_text(path).contains("abc"), "other config is written")
	eq(SyncSecrets.fetch(id, "token"), "ntn_secret123", "token stored outside the workspace")
	eq(str(NotesSync.get_target(id)["config"]["token"]), "ntn_secret123", "get_target carries the token")
	# reload from disk: the token comes back from the secret store
	NotesSync.call("_reload")
	eq(str(NotesSync.get_target(id)["config"].get("token", "")), "ntn_secret123", "token restored after reload")
	var p: NotionProvider = NotesSync.make_provider({"id": id, "provider": "notion", "config": {"data_source_id": "abc"}}) as NotionProvider
	eq(str(p.config.get("token", "")), "ntn_secret123", "make_provider fills the token of a stripped copy")
	# a stored target saved again (e.g. after a sync run) keeps the token and does not re-write it
	var saved := NotesSync.get_target(id)
	saved["name"] = "N2"
	saved["config"].erase("token")
	NotesSync.save_target(saved)
	eq(str(NotesSync.get_target(id)["config"].get("token", "")), "ntn_secret123", "save_target without the token keeps it")
	# change + clear
	saved = NotesSync.get_target(id)
	saved["config"]["token"] = "ntn_new"
	NotesSync.save_target(saved)
	eq(SyncSecrets.fetch(id, "token"), "ntn_new", "changed token stored")
	# legacy file with a plain token: migrated on load
	var legacy_id := "legacytarget1"
	var data: Dictionary = Store.read_json(path, {})
	(data["targets"] as Array).append({"id": legacy_id, "provider": "joplin", "name": "J", "enabled": false,
		"config": {"token": "jop_plain", "notebook": "DM"}})
	Store.write_json(path, data)
	NotesSync.call("_reload")
	check(not Store.read_text(path).contains("jop_plain"), "legacy plain token removed from the workspace file")
	eq(SyncSecrets.fetch(legacy_id, "token"), "jop_plain", "legacy token migrated to the secret store")
	eq(str(NotesSync.get_target(legacy_id)["config"].get("token", "")), "jop_plain", "migrated target still has its token")
	# removal deletes the secrets
	NotesSync.remove_target(id)
	NotesSync.remove_target(legacy_id)
	eq([SyncSecrets.fetch(id, "token"), SyncSecrets.fetch(legacy_id, "token")], ["", ""], "secrets removed with the target")
	eq((App.get_setting(SyncSecrets.SETTING, {}) as Dictionary).size(), 0, "no secret left in the settings")
	eq(NotesSync.targets().size(), 0, "targets cleaned up")


## English is the source language; German comes from sync/i18n_de.gd.
func _test_i18n() -> void:
	eq(I18n.language, "en", "tests run in English")
	eq(NotesSync.provider_title("webdav"), "WebDAV (Nextcloud …)", "en: provider title")
	eq(NotesSync.provider_title("apple"), "Apple Notes", "en: retired provider keeps its title")
	eq(NotesSync.summarize({"ok": true, "pushed": 2, "conflicts": 1}), "2 sent, 1 conflict", "en: summary")
	eq(NotesSync.summarize({"ok": true}), "Everything up to date", "en: empty summary")
	I18n.setup("de")
	eq(NotesSync.provider_title("apple"), "Apple Notizen", "de: retired provider title (const table)")
	eq(NotesSync.provider_title("folder"), "Cloud-Ordner / Obsidian", "de: provider title (const table)")
	eq(NotesSync.summarize({"ok": true, "pushed": 2, "conflicts": 2}), "2 gesendet, 2 Konflikte", "de: summary, formatted after translating")
	eq(NotesSync.summarize({"ok": true}), "Alles aktuell", "de: empty summary")
	eq(I18n.t(JoplinProvider.NOT_RUNNING).begins_with("Joplin läuft nicht"), true, "de: const message")
	eq(I18n.t("Write and read check passed, %d Markdown files found.") % 3, "Schreib- und Lesetest bestanden, 3 Markdown-Dateien gefunden.", "de: plural key")
	eq(SyncLayout.NOTES, "Notes", "de: remote layout folders stay fixed English")
	var keys := PackedStringArray([JoplinProvider.NOT_RUNNING])
	for p in NotesSync.PROVIDERS:
		keys.append(str(p["title"]))
		keys.append(str(p["text"]))
	for k: String in NotesSync.RETIRED:
		keys.append(str(NotesSync.RETIRED[k]["title"]))
		keys.append(str(NotesSync.RETIRED[k]["text"]))
	for k: String in CloudFolders.HINTS:
		keys.append(str(CloudFolders.HINTS[k]))
	for k: String in NotesSync.FOLDER_INFO:
		keys.append(str(NotesSync.FOLDER_INFO[k]))
	# brand names are identical in both languages
	var missing := Array(I18n.missing("de", keys)).filter(func(k: String) -> bool: return k != "Notion" and k != "Joplin")
	eq(missing, [], "de: every const-table text has a German translation")
	I18n.setup("en")
	eq(NotesSync.summarize({"ok": true}), "Everything up to date", "back to English")

# ================================================================ harness

class Rig:
	var ws := ""
	var remote := ""
	var state := ""
	var last: Dictionary = {}
	var scopes: Array = ["", "c1"]

	func note_dir(campaign: String) -> String:
		return ws.path_join("notes") if campaign.is_empty() else ws.path_join("campaigns").path_join(campaign).path_join("notes")

	## Create a local note file; returns its path.
	func add(id: String, title: String, body: String, extra: Dictionary = {}) -> String:
		var n := {"id": id, "title": title, "type": "note", "campaign": "", "session": "", "scene": "", "tags": [], "player_visible": false, "body": body, "extra": {}}
		n.merge(extra, true)
		var path := note_dir(str(n["campaign"])).path_join("%s-%s.md" % [Store.slugify(title), id])
		Store.write_text(path, SyncEngine.compose_note(n))
		return path

	## Create a local note inside a note folder ("Lore/Gods").
	func add_in(folder: String, id: String, title: String, body: String, extra: Dictionary = {}) -> String:
		var path := add(id, title, body, extra)
		var target := path.get_base_dir().path_join(folder).path_join(path.get_file())
		Store.ensure_dir(target.get_base_dir())
		DirAccess.rename_absolute(path, target)
		return target

	## Move a local note file into another folder of its notes root (like Notes.move_note).
	func move_local(id: String, folder: String) -> void:
		var loc: Dictionary = locals()[id]
		var root := note_dir(str(loc["campaign"]))
		var target := (root.path_join(folder) if not folder.is_empty() else root).path_join(str(loc["path"]).get_file())
		Store.ensure_dir(target.get_base_dir())
		DirAccess.rename_absolute(str(loc["path"]), target)

	func folder_of(id: String) -> String:
		return str((locals().get(id, {}) as Dictionary).get("folder", "?"))

	func rmove(from: String, to: String) -> void:
		Store.ensure_dir(rpath(to).get_base_dir())
		DirAccess.rename_absolute(rpath(from), rpath(to))

	func locals() -> Dictionary:
		var out := {}
		var roots: Array[String] = [ws.path_join("notes")]
		for cid in Store.list_dirs(ws.path_join("campaigns")):
			roots.append(ws.path_join("campaigns").path_join(cid).path_join("notes"))
		for root in roots:
			for path in Store.walk(root, PackedStringArray(["md"])):
				var n := SyncEngine.parse_note(SyncEngine.read_file(path), path.get_file().get_basename())
				var folder := path.get_base_dir().trim_prefix(root).trim_prefix("/")
				out[n["id"]] = {"id": n["id"], "path": path, "title": n["title"], "type": n["type"], "campaign": n["campaign"], "session": n["session"], "scene": n["scene"], "folder": folder}
		return out

	func local_path(id: String) -> String:
		return str((locals().get(id, {}) as Dictionary).get("path", ""))

	func local_text(id: String) -> String:
		var p := local_path(id)
		return SyncEngine.read_file(p) if not p.is_empty() else ""

	func rpath(rel: String) -> String:
		return remote.path_join(rel)

	func rtext(rel: String) -> String:
		return SyncEngine.read_file(rpath(rel))

	func rwrite(rel: String, text: String) -> void:
		Store.ensure_dir(rpath(rel).get_base_dir())
		var fa := FileAccess.open(rpath(rel), FileAccess.WRITE)
		fa.store_string(text)
		fa.close()

	func remote_files() -> PackedStringArray:
		var out := PackedStringArray()
		for p in Store.walk(remote, PackedStringArray(["md"])):
			out.append(p.trim_prefix(remote + "/"))
		out.sort()
		return out

	func state_notes() -> Dictionary:
		var d: Variant = Store.read_json(state.path_join("state.json"), {})
		return d.get("notes", {}) if d is Dictionary else {}

	func sync(force: bool = false, provider: SyncProvider = null) -> Dictionary:
		var e := SyncEngine.new()
		e.provider = provider if provider != null else FolderProvider.new({"path": remote})
		e.layout = SyncLayout.new(CAMPAIGNS)
		e.workspace = ws
		e.state_dir = state
		e.force = force
		e.folder_scopes = scopes
		e.locals = locals()
		last = await e.run()
		return last


func rig() -> Rig:
	_seq += 1
	var r := Rig.new()
	var base := _tmp.path_join("case%d" % _seq)
	r.ws = base.path_join("ws")
	r.remote = base.path_join("remote")
	r.state = base.path_join("state")
	for d in [r.ws.path_join("notes"), r.ws.path_join("campaigns/c1/notes"), r.remote, r.state]:
		Store.ensure_dir(d)
	return r


func rewrite_body(path: String, new_body: String) -> void:
	var n := SyncEngine.parse_note(SyncEngine.read_file(path))
	n["body"] = new_body
	Store.write_text(path, SyncEngine.compose_note(n))

# ================================================================ diff3 / layout

func _test_diff3() -> void:
	var base := "eins\nzwei\ndrei\nvier\nfünf"
	var m := SyncDiff3.merge(base, "EINS\nzwei\ndrei\nvier\nfünf", "eins\nzwei\ndrei\nvier\nFÜNF")
	check(m["clean"], "diff3: disjoint changes merge cleanly")
	eq(m["text"], "EINS\nzwei\ndrei\nvier\nFÜNF", "diff3: merged text")
	m = SyncDiff3.merge(base, "eins\nzwei\nMINE\nvier\nfünf", "eins\nzwei\nTHEIRS\nvier\nfünf")
	check(not m["clean"], "diff3: same line changed differently is a conflict")
	eq(m["conflicts"], 1, "diff3: one conflict region")
	m = SyncDiff3.merge(base, "eins\nzwei\nX\nvier\nfünf", "eins\nzwei\nX\nvier\nfünf")
	check(m["clean"], "diff3: identical changes are clean")
	eq(m["text"], "eins\nzwei\nX\nvier\nfünf", "diff3: identical change text")
	m = SyncDiff3.merge(base, "null\n" + base, base + "\nsechs")
	check(m["clean"], "diff3: insert at start + append at end")
	eq(m["text"], "null\n" + base + "\nsechs", "diff3: insert/append text")
	m = SyncDiff3.merge(base, "eins\ndrei\nvier\nfünf", "eins\nzwei\ndrei\nvier\nfünf\nsechs")
	check(m["clean"], "diff3: delete on one side, append on the other")
	eq(m["text"], "eins\ndrei\nvier\nfünf\nsechs", "diff3: delete/append text")
	m = SyncDiff3.merge(base, base, "ganz\nanders")
	check(m["clean"], "diff3: only theirs changed")
	eq(m["text"], "ganz\nanders", "diff3: theirs wins when mine == base")
	m = SyncDiff3.merge(base, "eins\nzwei\ndrei\nvier", "eins\nzwei\ndrei\nvier\nFÜNF!")
	check(not m["clean"], "diff3: delete vs. edit of the same line conflicts")
	m = SyncDiff3.merge("", "a\nb", "a\nb")
	check(m["clean"], "diff3: empty base, same additions")
	var flags := SyncDiff3.changed_lines("a\nb\nc", "a\nX\nc\nd")
	eq(Array(flags["a"]), [0, 1, 0], "changed_lines: left flags")
	eq(Array(flags["b"]), [0, 1, 0, 1], "changed_lines: right flags")
	eq(SyncEngine.hash_text("a\r\nb\n\n"), SyncEngine.hash_text("a\nb"), "hash ignores line endings and trailing whitespace")


func _test_layout() -> void:
	var l := SyncLayout.new(CAMPAIGNS)
	eq(l.canonical_path({"title": "Einkauf", "type": "note", "campaign": ""}), "Notes/Einkauf.md", "layout: global note")
	eq(l.canonical_path({"title": "Idee", "type": "inbox", "campaign": ""}), "Inbox/Idee.md", "layout: global inbox")
	eq(l.canonical_path({"title": "Idee", "type": "inbox", "campaign": "c1"}), "Drachenküste/Inbox/Idee.md", "layout: campaign inbox")
	eq(l.canonical_path({"title": "Welt: Übersicht?", "type": "note", "campaign": "c1"}), "Drachenküste/Notes/Welt Übersicht.md", "layout: sanitized title")
	eq(l.canonical_path({"title": "Wirt", "type": "npc", "campaign": "c1"}), "Drachenküste/NPCs/Wirt.md", "layout: npc folder")
	eq(l.canonical_path({"title": "Plan", "type": "session", "campaign": "c1", "session": "s3"}), "Drachenküste/Sessions/S03 - Die Gruft/Plan.md", "layout: session note")
	eq(l.canonical_path({"title": "Gerüchte", "type": "scene", "campaign": "c1", "session": "s1", "scene": "sc2"}),
		"Drachenküste/Sessions/S01 - Auftakt/Scenes/02 - Überfall/Gerüchte.md", "layout: scene note")
	eq(l.canonical_path({"title": "Gerüchte", "type": "scene", "campaign": "c1", "session": "", "scene": "sc1"}),
		"Drachenküste/Sessions/S01 - Auftakt/Scenes/01 - Taverne/Gerüchte.md", "layout: scene found without session id")
	eq(l.canonical_path({"title": "X", "campaign": "c1", "session": "s1"}, false), "X.md", "layout: flat for providers without folders")
	var loc := l.locate("Drachenküste/Sessions/S01 - Auftakt/Scenes/02 - Überfall/Neu.md")
	eq([loc["campaign"], loc["session"], loc["scene"]], ["c1", "s1", "sc2"], "locate: scene folder")
	loc = l.locate("drachenküste/Sessions/S03 - umbenannt/Neu.md")
	eq([loc["campaign"], loc["session"], loc["scene"]], ["c1", "s3", ""], "locate: session by number")
	loc = l.locate("Drachenküste/Inbox/Neu.md")
	eq([loc["campaign"], loc["type"]], ["c1", "inbox"], "locate: campaign inbox")
	loc = l.locate("Drachenküste/NPCs/Neu.md")
	eq([loc["campaign"], loc["type"]], ["c1", "npc"], "locate: npc folder")
	loc = l.locate("Irgendwas.md")
	eq([loc["campaign"], loc["type"]], ["", "inbox"], "locate: root file goes to the inbox")
	loc = l.locate("Notes/Neu.md")
	eq([loc["campaign"], loc["type"]], ["", "note"], "locate: global notes folder")

# ================================================================ engine matrix

func _test_push_pull() -> void:
	var r := rig()
	var path := r.add("aaaa0001", "Erste Notiz", "Hallo Welt\n")
	r.add("aaaa0002", "Gerüchte", "Im Dorf\n", {"campaign": "c1", "session": "s1", "scene": "sc1", "type": "scene"})
	var res := await r.sync()
	check(res["ok"], "push: ok " + str(res["errors"]))
	eq(res["pushed"], 2, "push: two notes sent")
	eq(Array(r.remote_files()), ["Drachenküste/Sessions/S01 - Auftakt/Scenes/01 - Taverne/Gerüchte.md", "Notes/Erste Notiz.md"], "push: readable layout")
	eq(r.rtext("Notes/Erste Notiz.md"), SyncEngine.read_file(path), "push: remote file equals local file (frontmatter kept)")
	check(FileAccess.file_exists(r.state.path_join("base/aaaa0001.md")), "push: base copy stored")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["conflicts"], res["deleted"]], [0, 0, 0, 0], "second run: nothing to do")

	# local edit -> push
	rewrite_body(path, "Hallo Welt\nlokal ergänzt\n")
	res = await r.sync()
	eq([res["pushed"], res["pulled"]], [1, 0], "local edit is pushed")
	check(r.rtext("Notes/Erste Notiz.md").contains("lokal ergänzt"), "push: remote has the local edit")

	# remote edit -> pull (CRLF line endings from another editor)
	r.rwrite("Notes/Erste Notiz.md", r.rtext("Notes/Erste Notiz.md").replace("Hallo Welt", "Hallo vom Handy").replace("\n", "\r\n"))
	res = await r.sync()
	eq([res["pushed"], res["pulled"]], [0, 1], "remote edit is pulled")
	check(r.local_text("aaaa0001").contains("Hallo vom Handy"), "pull: local has the remote edit")
	check(not r.local_text("aaaa0001").contains("\r"), "pull: line endings normalized")
	eq(SyncEngine.parse_note(r.local_text("aaaa0001"))["id"], "aaaa0001", "pull: id kept")
	res = await r.sync()
	eq([res["pushed"], res["pulled"]], [0, 0], "after pull: in sync")

	# remote edit that strips the frontmatter (plain editor): metadata survives locally
	r.rwrite("Notes/Erste Notiz.md", "Nur noch Text\n")
	res = await r.sync()
	eq(res["pulled"], 1, "frontmatter-less remote edit is pulled")
	var n := SyncEngine.parse_note(r.local_text("aaaa0001"))
	eq([n["id"], n["title"], n["body"].strip_edges()], ["aaaa0001", "Erste Notiz", "Nur noch Text"], "pull without frontmatter keeps id/title")
	check(r.rtext("Notes/Erste Notiz.md").contains("dmc_id: aaaa0001"), "frontmatter is written back to the remote file")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "stable after frontmatter repair")


func _test_identical_and_conflict() -> void:
	var r := rig()
	var path := r.add("bbbb0001", "Plan", "Zeile A\nZeile B\n")
	r.add("bbbb0002", "Andere", "x\n")
	await r.sync()
	# both changed identically
	rewrite_body(path, "Zeile A\nZeile B geändert\n")
	r.rwrite("Notes/Plan.md", SyncEngine.read_file(path))
	var res := await r.sync()
	eq([res["pushed"], res["pulled"], res["conflicts"], res["merged"]], [0, 0, 0, 0], "both changed identically: only the base moves")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "identical: stable afterwards")

	# real conflict: same line changed differently
	rewrite_body(path, "Zeile A\nMEINE Zeile\n")
	var mine := SyncEngine.read_file(path)
	var theirs := mine.replace("MEINE Zeile", "DEREN Zeile")
	r.rwrite("Notes/Plan.md", theirs)
	res = await r.sync()
	eq(res["conflicts"], 1, "conflict detected")
	check(res["ok"], "a conflict is not an error")
	eq(SyncEngine.read_file(path), mine, "conflict: local file untouched")
	eq(r.rtext("Notes/Plan.md"), theirs, "conflict: remote file untouched (no conflict markers)")
	eq(SyncEngine.read_file(r.state.path_join("conflicts/bbbb0001.md")), theirs, "conflict: their version stored for the UI")
	check((r.state_notes()["bbbb0001"] as Dictionary).has("conflict"), "conflict recorded in state")
	res = await r.sync()
	eq(res["conflicts"], 1, "conflict stays until resolved")
	eq(SyncEngine.read_file(path), mine, "conflict: still untouched")

	# resolve: theirs
	var st: Dictionary = Store.read_json(r.state.path_join("state.json"))
	st["notes"]["bbbb0001"]["resolve"] = "theirs"
	Store.write_json(r.state.path_join("state.json"), st)
	res = await r.sync()
	eq(res["conflicts"], 0, "resolved (theirs): no conflict left")
	check(SyncEngine.read_file(path).contains("DEREN Zeile"), "resolved (theirs): local has their text")
	check(not (r.state_notes()["bbbb0001"] as Dictionary).has("conflict"), "conflict flag cleared")
	check(not FileAccess.file_exists(r.state.path_join("conflicts/bbbb0001.md")), "conflict copy removed")

	# new conflict, resolve: mine
	rewrite_body(path, "Zeile A\nMEINS 2\n")
	r.rwrite("Notes/Plan.md", r.rtext("Notes/Plan.md").replace("DEREN Zeile", "DERENS 2"))
	res = await r.sync()
	eq(res["conflicts"], 1, "second conflict detected")
	st = Store.read_json(r.state.path_join("state.json"))
	st["notes"]["bbbb0001"]["resolve"] = "mine"
	Store.write_json(r.state.path_join("state.json"), st)
	res = await r.sync()
	eq(res["conflicts"], 0, "resolved (mine): no conflict left")
	check(r.rtext("Notes/Plan.md").contains("MEINS 2"), "resolved (mine): remote has my text")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "stable after resolution")


func _test_auto_merge() -> void:
	var r := rig()
	var path := r.add("cccc0001", "Lang", "Absatz eins\n\nAbsatz zwei\n\nAbsatz drei\n\nAbsatz vier\n")
	await r.sync()
	rewrite_body(path, "Absatz eins (lokal)\n\nAbsatz zwei\n\nAbsatz drei\n\nAbsatz vier\n")
	r.rwrite("Notes/Lang.md", r.rtext("Notes/Lang.md").replace("Absatz vier", "Absatz vier (unterwegs)"))
	var res := await r.sync()
	eq([res["merged"], res["conflicts"]], [1, 0], "clean auto-merge")
	for side: String in [SyncEngine.read_file(path), r.rtext("Notes/Lang.md")]:
		check(side.contains("Absatz eins (lokal)") and side.contains("Absatz vier (unterwegs)"), "merge result on both sides")
		check(not side.contains("<<<<"), "no conflict markers")
	eq(SyncEngine.hash_text(SyncEngine.read_file(path)), SyncEngine.hash_text(r.rtext("Notes/Lang.md")), "both sides equal after merge")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["merged"], res["conflicts"]], [0, 0, 0, 0], "stable after merge")


func _test_rename() -> void:
	var r := rig()
	var path := r.add("dddd0001", "Alter Titel", "Text\n")
	await r.sync()
	# renamed/moved on the remote side: followed by dmc_id, no duplicate
	Store.ensure_dir(r.rpath("Archiv"))
	DirAccess.rename_absolute(r.rpath("Notes/Alter Titel.md"), r.rpath("Archiv/Umbenannt.md"))
	var res := await r.sync()
	eq(res["renamed"], 1, "remote rename followed")
	eq([res["pulled"], res["pushed"], res["deleted"], res["adopted"]], [0, 0, 0, 0], "rename: nothing else happens")
	eq(r.locals().size(), 1, "rename: no duplicate local note")
	eq((r.state_notes()["dddd0001"] as Dictionary)["remote_path"], "Archiv/Umbenannt.md", "rename: state follows the file")
	# edits keep flowing to the renamed file
	rewrite_body(path, "Text neu\n")
	res = await r.sync()
	eq(res["pushed"], 1, "push after rename")
	check(r.rtext("Archiv/Umbenannt.md").contains("Text neu"), "push goes to the renamed file")
	eq(Array(r.remote_files()), ["Archiv/Umbenannt.md"], "rename: single remote file")

	# local title/assignment change moves the remote file to its new canonical place
	var r2 := rig()
	var p2 := r2.add("dddd0002", "Notiz", "Text\n")
	await r2.sync()
	var n := SyncEngine.parse_note(SyncEngine.read_file(p2))
	n["title"] = "Neuer Name"
	n["campaign"] = "c1"
	n["session"] = "s3"
	Store.write_text(p2, SyncEngine.compose_note(n))
	res = await r2.sync()
	check(res["ok"], "local rename ok " + str(res["errors"]))
	eq(Array(r2.remote_files()), ["Drachenküste/Sessions/S03 - Die Gruft/Neuer Name.md"], "local rename/assignment moves the remote file")
	check(not DirAccess.dir_exists_absolute(r2.rpath("Notes")), "emptied remote folder removed")


func _test_deletes() -> void:
	var r := rig()
	var pa := r.add("eeee0001", "A", "a\n")
	var pb := r.add("eeee0002", "B", "b\n")
	var pc := r.add("eeee0003", "C", "c\n")
	r.add("eeee0004", "D", "d\n")
	await r.sync()
	# remote delete -> local soft delete
	DirAccess.remove_absolute(r.rpath("Notes/A.md"))
	var res := await r.sync()
	eq(res["deleted"], 1, "remote delete propagates")
	check(not FileAccess.file_exists(pa), "remote delete: local file gone")
	eq(Store.list_files(r.ws.path_join("notes/.trash")).size() + DirAccess.get_files_at(r.ws.path_join("notes/.trash")).size() > 0, true, "remote delete: local copy kept in notes/.trash")
	check(not r.state_notes().has("eeee0001"), "remote delete: state forgotten")
	# local delete -> remote soft delete
	DirAccess.remove_absolute(pb)
	res = await r.sync()
	eq(res["deleted"], 1, "local delete propagates")
	check(not FileAccess.file_exists(r.rpath("Notes/B.md")), "local delete: remote file gone")
	check(FileAccess.file_exists(r.rpath(".trash/Notes/B.md")), "local delete: remote copy in .trash")
	# remote delete but local changed -> restored on the remote side
	DirAccess.remove_absolute(r.rpath("Notes/C.md"))
	rewrite_body(pc, "c geändert\n")
	res = await r.sync()
	eq([res["deleted"], res["pushed"]], [0, 1], "deleted remotely + changed locally: restored")
	check(r.rtext("Notes/C.md").contains("c geändert"), "restored remote file has the local text")
	# local delete but remote changed -> restored locally
	DirAccess.remove_absolute(r.local_path("eeee0004"))
	r.rwrite("Notes/D.md", r.rtext("Notes/D.md").replace("d\n", "d unterwegs geändert\n"))
	res = await r.sync()
	eq(res["deleted"], 0, "deleted locally + changed remotely: not deleted")
	check(r.local_text("eeee0004").contains("d unterwegs geändert"), "restored local note has the remote text")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["deleted"]], [0, 0, 0], "stable after deletes")


func _test_adopt() -> void:
	var r := rig()
	r.add("ffff0001", "Vorhanden", "x\n")
	await r.sync()
	r.rwrite("Schnelle Idee.md", "Ein Drache im Keller?\n")
	r.rwrite("Drachenküste/Sessions/S01 - Auftakt/Scenes/02 - Überfall/Beute.md", "- 30 GM\n- Karte\n")
	r.rwrite("Drachenküste/NPCs/Wirt Bodo.md", "---\ntags: [nsc, taverne]\nstatus: lebt\n---\n\nFreundlich.\n")
	var res := await r.sync()
	check(res["ok"], "adopt ok " + str(res["errors"]))
	eq(res["adopted"], 3, "three remote files adopted")
	var by_title := {}
	for id in r.locals():
		var n := SyncEngine.parse_note(r.local_text(id))
		n["_path"] = r.local_path(id)
		by_title[n["title"]] = n
	check(by_title.has("Schnelle Idee") and by_title.has("Beute") and by_title.has("Wirt Bodo"), "adopted notes exist locally: " + str(by_title.keys()))
	if by_title.has("Schnelle Idee"):
		var a: Dictionary = by_title["Schnelle Idee"]
		eq([a["type"], a["campaign"]], ["inbox", ""], "root file lands in the global inbox")
		check(not str(a["id"]).is_empty(), "adopted note got an id")
		check(str(a["_path"]).begins_with(r.ws.path_join("notes")), "global note stored in notes/")
		check(r.rtext("Schnelle Idee.md").contains("dmc_id: " + str(a["id"])), "id written back to the remote file")
		check(r.rtext("Schnelle Idee.md").contains("Ein Drache im Keller?"), "remote body preserved")
	if by_title.has("Beute"):
		var b: Dictionary = by_title["Beute"]
		eq([b["campaign"], b["session"], b["scene"]], ["c1", "s1", "sc2"], "scene folder maps to campaign/session/scene")
		check(str(b["_path"]).begins_with(r.ws.path_join("campaigns/c1/notes")), "campaign note stored in the campaign folder")
	if by_title.has("Wirt Bodo"):
		var c: Dictionary = by_title["Wirt Bodo"]
		eq([c["campaign"], c["type"]], ["c1", "npc"], "type folder maps to the note type")
		eq(c["tags"], ["nsc", "taverne"], "foreign frontmatter tags kept")
		eq(c["extra"].get("status", ""), "lebt", "unknown frontmatter keys survive")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["adopted"], res["conflicts"]], [0, 0, 0, 0], "stable after adoption")
	eq(r.remote_files().size(), 4, "no duplicate remote files after adoption")

	# a copied file (same dmc_id twice) becomes its own note
	r.rwrite("Kopie.md", r.rtext("Notes/Vorhanden.md").replace("x\n", "kopiert\n"))
	res = await r.sync()
	eq(res["adopted"], 1, "duplicated file adopted as a new note")
	eq(r.locals().size(), 5, "copy has its own id")


func _test_guard() -> void:
	var r := rig()
	var paths: Array[String] = []
	for i in 6:
		paths.append(r.add("gggg000%d" % i, "Notiz %d" % i, "Inhalt %d\n" % i))
	await r.sync()
	for i in 3:
		DirAccess.remove_absolute(r.rpath("Notes/Notiz %d.md" % i))
	var res := await r.sync()
	check(not res["ok"] and res["guard"], "mass-delete guard trips at >20 % missing")
	eq(res["deleted"], 0, "guard: nothing deleted")
	for p in paths:
		check(FileAccess.file_exists(p), "guard: local note kept " + p.get_file())
	check(str(res["errors"][0]).contains("Safety stop"), "guard: message explains the stop")
	# confirmed by the user
	res = await r.sync(true)
	eq(res["deleted"], 3, "forced run applies the deletions")
	check(res["ok"], "forced run ok")

	# one missing out of many is a normal delete (below the threshold)
	eq(SyncEngine.guard_trips(10, 1, false), false, "guard: 1 of 10 is fine")
	eq(SyncEngine.guard_trips(10, 3, false), true, "guard: 3 of 10 trips")
	eq(SyncEngine.guard_trips(5, 5, true), true, "guard: everything missing trips")
	eq(SyncEngine.guard_trips(1, 1, true), false, "guard: a single note may be deleted")

	# root unreachable (unmounted drive): abort, nothing deleted locally
	var r2 := rig()
	var p2 := r2.add("gggg1001", "Eins", "1\n")
	r2.add("gggg1002", "Zwei", "2\n")
	await r2.sync()
	Store.remove_recursive(r2.remote)
	res = await r2.sync()
	check(not res["ok"], "unreachable root aborts")
	check(str(res["errors"][0]).contains("not reachable"), "unreachable root: honest message")
	check(FileAccess.file_exists(p2), "unreachable root: local notes untouched")
	# empty but reachable root: guard
	Store.ensure_dir(r2.remote)
	res = await r2.sync()
	check(res["guard"], "emptied root trips the guard")
	check(FileAccess.file_exists(p2), "emptied root: local notes untouched")

	# locally wiped workspace must not wipe the remote side
	var r3 := rig()
	for i in 4:
		r3.add("gggg200%d" % i, "L%d" % i, "x\n")
	await r3.sync()
	Store.remove_recursive(r3.ws.path_join("notes"))
	Store.ensure_dir(r3.ws.path_join("notes"))
	res = await r3.sync()
	check(res["guard"], "missing local notes trip the guard")
	eq(r3.remote_files().size(), 4, "guard: remote files kept")


func _test_ignored() -> void:
	var r := rig()
	r.add("hhhh0001", "Echt", "x\n")
	r.add("hhhh0002", "Wolke", "y\n")
	await r.sync()
	r.rwrite(".obsidian/workspace.md", "config")
	r.rwrite(".trash/Alt.md", "gelöscht")
	r.rwrite("Notes/Echt.sync-conflict-20261207-101010-ABCDEFG.md", "konflikt")
	r.rwrite("Notes/Echt (conflicted copy 2026-12-07).md", "konflikt")
	r.rwrite(".DS_Store", "x")
	r.rwrite("bild.png", "x")
	# iCloud placeholders: a new file and an evicted, already synced one
	r.rwrite("Notes/.Neu vom iPhone.md.icloud", "placeholder")
	DirAccess.rename_absolute(r.rpath("Notes/Wolke.md"), r.rpath("Notes/.Wolke.md.icloud"))
	var res := await r.sync()
	check(res["ok"], "ignored files: ok " + str(res["errors"]))
	eq([res["adopted"], res["pulled"], res["deleted"], res["pushed"]], [0, 0, 0, 0], "ignored files and placeholders cause no changes")
	eq(r.locals().size(), 2, "nothing adopted, evicted note kept locally")
	var warned := 0
	for w in res["warnings"]:
		if str(w).contains("iCloud"):
			warned += 1
	eq(warned, 2, "placeholders are reported")
	check(FolderProvider.is_conflict_copy("a.sync-conflict-1.md") and not FolderProvider.is_conflict_copy("Konflikt im Dorf.md"), "conflict copy detection")
	# provider basics
	var fp := FolderProvider.new({"path": r.remote + "/"})
	eq(fp.root, r.remote, "trailing slash stripped")
	check(fp.check()["ok"], "folder check ok")
	check(not FolderProvider.new({"path": r.remote.path_join("gibt-es-nicht")}).check()["ok"], "folder check fails for a missing folder")
	check(FolderProvider.atomic_write(r.rpath("neu/a.md"), "x") and r.rtext("neu/a.md") == "x", "atomic write creates folders")
	eq(DirAccess.get_files_at(r.rpath("neu")).size(), 1, "atomic write leaves no temp file")
	check(not fp.move("neu/a.md", "Notes/Echt.md")["ok"], "move refuses to overwrite")


# ================================================================ Notion / Joplin fixtures

const NOTION_QUERY := """{"object":"list","results":[
 {"object":"page","id":"1a2b3c4d-0000-4000-8000-000000000001","last_edited_time":"2026-12-07T10:15:00.000Z","in_trash":false,"url":"https://www.notion.so/Goblin-1a2b",
  "properties":{"Name":{"id":"title","type":"title","title":[{"type":"text","text":{"content":"Goblin "},"plain_text":"Goblin "},{"type":"text","text":{"content":"Hinterhalt"},"plain_text":"Hinterhalt"}]}}},
 {"object":"page","id":"1a2b3c4d-0000-4000-8000-000000000002","last_edited_time":"2026-12-06T08:00:00.000Z","in_trash":true,"properties":{"Name":{"type":"title","title":[{"plain_text":"Gelöscht"}]}}},
 {"object":"page","id":"1a2b3c4d-0000-4000-8000-000000000003","last_edited_time":"2026-12-05T08:00:00.000Z","in_trash":false,"properties":{"Name":{"type":"title","title":[]}}},
 {"object":"data_source","id":"zzz"}
],"has_more":true,"next_cursor":"cursor-2"}"""


func _test_notion() -> void:
	var q := NotionProvider.parse_query(JSON.parse_string(NOTION_QUERY))
	check(q["ok"], "notion: query parsed")
	eq((q["entries"] as Array).size(), 2, "notion: trashed pages and non-pages skipped")
	var e: Dictionary = q["entries"][0]
	eq([e["remote_id"], e["title"], e["path"]], ["1a2b3c4d-0000-4000-8000-000000000001", "Goblin Hinterhalt", "Goblin Hinterhalt.md"], "notion: entry fields")
	eq(e["mtime"], int(Time.get_unix_time_from_datetime_string("2026-12-07T10:15:00")), "notion: last_edited_time parsed")
	eq([q["entries"][1]["title"], q["entries"][1]["path"]], ["", "Untitled.md"], "notion: untitled page keeps an empty title (no translated placeholder), file name falls back")
	eq([q["has_more"], q["next_cursor"]], [true, "cursor-2"], "notion: pagination")
	check(not NotionProvider.parse_query({"object": "error"})["ok"], "notion: malformed list rejected")
	check(not NotionProvider.parse_query(null)["ok"], "notion: null rejected")
	var last := NotionProvider.parse_query({"results": [], "has_more": false, "next_cursor": null})
	eq([last["ok"], last["next_cursor"]], [true, ""], "notion: null cursor")

	var md := NotionProvider.parse_markdown({"object": "page_markdown", "id": "x", "markdown": "Text\r\n<toggle>\n\tGeheim\n</toggle>", "truncated": false, "unknown_block_ids": []})
	check(md["ok"], "notion: markdown parsed")
	eq(md["markdown"], "Text\n<toggle>\n\tGeheim\n</toggle>", "notion: unknown tags pass through untouched")
	var trunc := NotionProvider.parse_markdown({"object": "page_markdown", "markdown": "x", "truncated": true, "unknown_block_ids": []})
	check(not trunc["ok"] and trunc.get("skip", false), "notion: truncated page is skipped, not synced")
	var unk := NotionProvider.parse_markdown({"object": "page_markdown", "markdown": "x", "truncated": false, "unknown_block_ids": ["b1"]})
	check(not unk["ok"] and unk.get("skip", false), "notion: page with unknown blocks is skipped")
	check(not NotionProvider.parse_markdown({"object": "error", "status": 404})["ok"], "notion: error object is not markdown")

	eq(NotionProvider.normalize_id("https://www.notion.so/team/Notes-1a2b3c4d00004000800000000000abcd?v=99887766554433221100aabbccddeeff"), "1a2b3c4d-0000-4000-8000-00000000abcd", "notion: id from URL")
	eq(NotionProvider.normalize_id("1a2b3c4d00004000800000000000abcd"), "1a2b3c4d-0000-4000-8000-00000000abcd", "notion: bare id")
	eq(NotionProvider.normalize_id(" 1a2b3c4d-0000-4000-8000-00000000abcd "), "1a2b3c4d-0000-4000-8000-00000000abcd", "notion: dashed id")
	var h := NotionProvider.headers(" tok ")
	check(h.has("Authorization: Bearer tok") and h.has("Notion-Version: 2026-12-01"), "notion: headers")

	var rq := NotionProvider.req_query("1a2b3c4d00004000800000000000abcd", "cur")
	eq(rq["url"], "https://api.notion.com/v1/data_sources/1a2b3c4d-0000-4000-8000-00000000abcd/query", "notion: query url")
	eq(rq["method"], HTTPClient.METHOD_POST, "notion: query is POST")
	var body: Dictionary = JSON.parse_string(rq["body"])
	eq([int(body["page_size"]), body["start_cursor"]], [100, "cur"], "notion: query body")
	check(not (JSON.parse_string(NotionProvider.req_query("x")["body"]) as Dictionary).has("start_cursor"), "notion: first page has no cursor")
	eq(NotionProvider.req_read("pid")["url"], "https://api.notion.com/v1/pages/pid/markdown?markdown_version=v2", "notion: read url")
	var rc := NotionProvider.req_create("1a2b3c4d00004000800000000000abcd", "# Titel\n\nText")
	body = JSON.parse_string(rc["body"])
	eq([rc["url"], body["markdown"], body["markdown_version"], body["parent"]["data_source_id"]],
		["https://api.notion.com/v1/pages", "# Titel\n\nText", "v2", "1a2b3c4d-0000-4000-8000-00000000abcd"], "notion: create request")
	var rr := NotionProvider.req_replace("pid", "Neuer Text")
	body = JSON.parse_string(rr["body"])
	eq([rr["method"], body["type"], body["replace_content"]["new_str"], body["replace_content"]["allow_deleting_content"]],
		[HTTPClient.METHOD_PATCH, "replace_content", "Neuer Text", false], "notion: replace never deletes unknown content")
	body = JSON.parse_string(NotionProvider.req_trash("pid")["body"])
	eq(body["in_trash"], true, "notion: delete = move to trash")
	body = JSON.parse_string(NotionProvider.req_title("pid", "Neu")["body"])
	eq(body["properties"]["title"]["title"][0]["text"]["content"], "Neu", "notion: title update")
	eq(NotionProvider.parse_database_source({"object": "database", "data_sources": [{"id": "ds-1", "name": "Notizen"}]}), "ds-1", "notion: data source of a database")
	eq(NotionProvider.parse_database_source({"object": "error"}), "", "notion: no data source")
	eq(NotionProvider.req_database("1a2b3c4d00004000800000000000abcd")["url"], "https://api.notion.com/v1/databases/1a2b3c4d-0000-4000-8000-00000000abcd", "notion: database url")

	check(NotionProvider.error_message(401, null).contains("token"), "notion: 401 message")
	check(NotionProvider.error_message(403, null).contains("permission"), "notion: 403 message")
	check(NotionProvider.error_message(404, {"code": "object_not_found"}).contains("shared"), "notion: 404 message")
	check(NotionProvider.error_message(429, null).contains("rate-limiting"), "notion: 429 message")
	check(NotionProvider.error_message(0, null, "network error (2)").contains("not reachable"), "notion: offline message")
	check(NotionProvider.error_message(400, {"code": "validation_error", "message": "bad"}).contains("bad"), "notion: 400 carries the API detail")
	eq(NotionProvider.retry_after({"retry-after": "7"}), 7.0, "notion: Retry-After honoured")
	eq(NotionProvider.retry_after({}), 2.0, "notion: default retry delay")
	eq(NotionProvider.retry_after({"retry-after": "900"}), 30.0, "notion: retry delay capped")
	var caps := NotionProvider.new({}).capabilities()
	check(caps["two_way"] and caps["lossy"] and not caps["frontmatter"] and not caps["threaded"], "notion: capabilities")

	# remote form helpers shared by Notion / Joplin
	eq(SyncProvider.split_title("# Titel\n\nText\nmehr\n"), {"title": "Titel", "body": "Text\nmehr"}, "split_title")
	eq(SyncProvider.split_title("kein Titel"), {"title": "", "body": "kein Titel"}, "split_title without heading")
	eq(SyncProvider.join_title("Titel", "\nText\n\n"), "# Titel\n\nText", "join_title")
	eq(SyncEngine.remote_form("---\ndmc_id: a\ntitle: Mein Titel\ntags: []\n---\n\nKörper\n", false), "# Mein Titel\n\nKörper", "remote form without frontmatter")


func _test_joplin() -> void:
	var l := JoplinProvider.parse_list({"items": [{"id": "n1", "title": "Erste", "updated_time": 1765102500123.0}, {"id": "n2", "title": "", "updated_time": 0}], "has_more": true})
	check(l["ok"] and l["has_more"], "joplin: list parsed")
	eq([l["entries"][0]["remote_id"], l["entries"][0]["mtime"], l["entries"][1]["title"]], ["n1", 1765102500, "Untitled"], "joplin: entries (ms -> s)")
	check(not JoplinProvider.parse_list({"error": "x"})["ok"], "joplin: malformed list rejected")
	eq(JoplinProvider.url(41184, "/notes", "t k", {"page": 2}), "http://127.0.0.1:41184/notes?token=t%20k&page=2", "joplin: url with token")
	var rq := JoplinProvider.req_create(41184, "tok", "fid", "Titel", "Body")
	var body: Dictionary = JSON.parse_string(rq["body"])
	eq([rq["method"], body["title"], body["body"], body["parent_id"]], [HTTPClient.METHOD_POST, "Titel", "Body", "fid"], "joplin: create request")
	eq(JoplinProvider.req_update(41184, "tok", "n1", "T", "B")["method"], HTTPClient.METHOD_PUT, "joplin: update is PUT")
	check(JoplinProvider.error_message(0, null).contains("Joplin is not running"), "joplin: not running message")
	check(JoplinProvider.error_message(403, null).contains("token"), "joplin: token message")

# ================================================================ Markdown <-> HTML (helpers used by the Notion converter)

func _test_md_html() -> void:
	var samples: Array[String] = [
		"Einfacher Absatz.",
		"Erster Absatz.\n\nZweiter Absatz mit **fett**, *kursiv* und `code`.",
		"## Überschrift\n\nText darunter.",
		"- eins\n- zwei\n- drei",
		"1. erstens\n2. zweitens",
		"> Vorlesetext für die Spieler",
		"Ein [Link](https://example.com/a?b=1) im Text.",
		"Sonderzeichen: 5 < 6 & \"Zitat\" > 4",
		"## Beute\n\n- 30 GM\n- **Schwert +1**\n\nDanach weiter nach Norden.",
	]
	for md in samples:
		var html := MdHtml.to_html(md)
		eq(MdHtml.to_markdown(html), md, "md->html->md round trip (%s)" % html.substr(0, 60))
	var html2 := MdHtml.to_html("**fett** & <b>")
	check(html2.contains("<b>fett</b>") and html2.contains("&amp;") and html2.contains("&lt;b&gt;"), "to_html escapes and formats: " + html2)
	eq(MdHtml.to_markdown("<div>Hallo <b>Welt</b></div><div><br></div><div>Zeile&nbsp;zwei &amp; mehr</div>"), "Hallo **Welt**\n\nZeile zwei & mehr", "Apple Notes style HTML")
	eq(MdHtml.to_markdown("<ul><li>a</li><li>b</li></ul>"), "- a\n- b", "html list")
	eq(MdHtml.to_markdown("<h2>Titel</h2><p>Text <i>kursiv</i></p>"), "## Titel\nText *kursiv*", "html heading + paragraph")
	eq(MdHtml.to_markdown("<div><span style=\"x\">nur</span> <font>Text</font></div>"), "nur Text", "unknown tags dropped, text kept")
	eq(MdHtml.unescape("&auml;&#228;&#xE4;&lt;"), "äää<", "entities")

# ================================================================ note folders

## In-memory provider with nestable containers but without the layout and without frontmatter
## (the shape of Joplin notebooks / a Notion folder property).
class FakeNotebooks:
	extends SyncProvider
	var notes := {}              # remote id -> {dir, title, body}
	var seq := 0
	var moves := 0

	func capabilities() -> Dictionary:
		return {"frontmatter": false, "folders": false, "note_folders": true, "delete": true, "rename": true, "two_way": true, "lossy": false, "threaded": false}

	func _path(id: String) -> String:
		var n: Dictionary = notes[id]
		var file := SyncLayout.clean(str(n["title"])) + ".md"
		return file if str(n["dir"]).is_empty() else str(n["dir"]) + "/" + file

	func list_remote() -> Dictionary:
		var entries: Array[Dictionary] = []
		for id in notes:
			entries.append({"remote_id": id, "path": _path(id), "title": notes[id]["title"], "mtime": 0})
		return {"ok": true, "error": "", "entries": entries, "warnings": []}

	func read(remote_id: String) -> Dictionary:
		if not notes.has(remote_id):
			return fail("fehlt")
		return {"ok": true, "error": "", "markdown": join_title(str(notes[remote_id]["title"]), str(notes[remote_id]["body"])), "mtime": 0}

	func write(remote_id: String, path: String, markdown: String, _meta: Dictionary = {}) -> Dictionary:
		var sp := split_title(markdown)
		var id := remote_id
		if id.is_empty():
			seq += 1
			id = "r%d" % seq
			notes[id] = {"dir": path.get_base_dir(), "title": "", "body": ""}
		notes[id]["title"] = sp["title"]
		notes[id]["body"] = sp["body"]
		return {"ok": true, "error": "", "remote_id": id, "path": _path(id), "mtime": 0}

	func delete(remote_id: String) -> Dictionary:
		notes.erase(remote_id)
		return {"ok": true, "error": ""}

	func move(remote_id: String, new_path: String) -> Dictionary:
		if not notes.has(remote_id):
			return fail("fehlt")
		if str(notes[remote_id]["dir"]) != new_path.get_base_dir():
			moves += 1
		notes[remote_id]["dir"] = new_path.get_base_dir()
		return {"ok": true, "error": "", "remote_id": remote_id, "path": new_path}


func _test_folder_layout() -> void:
	var l := SyncLayout.new(CAMPAIGNS)
	eq(l.canonical_path({"title": "Tyr", "type": "note", "campaign": "", "folder": "Lore/Gods"}), "Notes/Lore/Gods/Tyr.md", "folder layout: global note in a nested folder")
	eq(l.canonical_path({"title": "Wirt", "type": "npc", "campaign": "c1", "folder": "Villains"}), "Drachenküste/NPCs/Villains/Wirt.md", "folder layout: below the type folder")
	eq(l.canonical_path({"title": "Plan", "type": "session", "campaign": "c1", "session": "s3", "folder": "Prep"}), "Drachenküste/Sessions/S03 - Die Gruft/Prep/Plan.md", "folder layout: below the session folder")
	eq(l.canonical_path({"title": "Tyr", "campaign": "c1", "folder": "Lore/Gods"}, false), "Lore/Gods/Tyr.md", "folder layout: notebooks only")
	eq(l.canonical_path({"title": "Tyr", "campaign": "c1", "folder": "Lore/Gods"}, false, false), "Tyr.md", "folder layout: flat")
	eq(l.canonical_path({"title": "Tyr", "folder": "../x/./ .hidden/ok"}), "Notes/x/ok/Tyr.md", "folder layout: unsafe folder parts dropped")
	var n := {"title": "Tyr", "type": "note", "campaign": ""}
	eq(l.folder_from_remote(n, "Notes/Tyr.md"), "", "folder from remote: layout dir itself")
	eq(l.folder_from_remote(n, "notes/Lore/Gods/Tyr.md"), "Lore/Gods", "folder from remote: nested, case-insensitive base")
	eq(l.folder_from_remote(n, "Drachenküste/NPCs/Tyr.md"), null, "folder from remote: outside the note's layout dir")
	eq(l.folder_from_remote(n, "A/B/Tyr.md", false), "A/B", "folder from remote: notebooks")
	eq(l.folder_from_remote({"type": "session", "campaign": "c1", "session": "s1"}, "Drachenküste/Sessions/S01 - Auftakt/Scenes/01 - Taverne/x.md"), null, "folder from remote: a scene folder is not a note folder")
	eq(l.folder_from_remote({"type": "session", "campaign": "c1", "session": "s1"}, "Drachenküste/Sessions/S01 - Auftakt/Prep/x.md"), "Prep", "folder from remote: below a session")
	eq(l.locate("Notes/Lore/Gods/Neu.md")["folder"], "Lore/Gods", "locate: folder below Notes")
	var loc := l.locate("Drachenküste/NPCs/Villains/Neu.md")
	eq([loc["campaign"], loc["type"], loc["folder"]], ["c1", "npc", "Villains"], "locate: folder below a type folder")
	loc = l.locate("Drachenküste/Sessions/S01 - Auftakt/Scenes/02 - Überfall/Loot/Neu.md")
	eq([loc["session"], loc["scene"], loc["folder"]], ["s1", "sc2", "Loot"], "locate: folder below a scene")
	loc = l.locate("Drachenküste/Sessions/S01 - Auftakt/Prep/Neu.md")
	eq([loc["session"], loc["scene"], loc["folder"]], ["s1", "", "Prep"], "locate: folder below a session")
	loc = l.locate("Eigenes/Unter/Neu.md")
	eq([loc["campaign"], loc["type"], loc["folder"]], ["", "inbox", "Eigenes/Unter"], "locate: unknown top-level folders are kept as folders")
	eq(l.locate("Drachenküste/Welt/Neu.md")["folder"], "Welt", "locate: unknown campaign sub-folder")
	eq(l.locate("Notes/Neu.md")["folder"], "", "locate: no folder")
	eq(l.locate_dir("Notes/Lore/Gods"), {"ok": true, "campaign": "", "folder": "Lore/Gods"}, "locate_dir: global")
	eq(l.locate_dir("Drachenküste/NPCs/Villains"), {"ok": true, "campaign": "c1", "folder": "Villains"}, "locate_dir: campaign type folder")
	check(not l.locate_dir("Drachenküste/Sessions/S01 - Auftakt")["ok"], "locate_dir: session folders are layout, not note folders")
	check(not l.locate_dir("Notes")["ok"], "locate_dir: the base itself is no folder")
	eq(l.folder_bases("")[0], "Notes", "folder_bases: global")
	eq(l.folder_bases("c1")[0], "Drachenküste/Notes", "folder_bases: campaign")
	eq(l.folder_bases("unknown").size(), 0, "folder_bases: unknown campaign")


func _test_folder_providers() -> void:
	# Joplin: nested notebooks
	var items := [{"id": "root", "title": "Table Imp", "parent_id": ""}, {"id": "a", "title": "Lore", "parent_id": "root"},
		{"id": "b", "title": "Gods", "parent_id": "a"}, {"id": "x", "title": "Privat", "parent_id": ""}, {"id": "y", "title": "Tief", "parent_id": "x"}]
	eq(JoplinProvider.folder_tree(items, "root"), {"root": "", "a": "Lore", "b": "Lore/Gods"}, "joplin: notebook tree below the target notebook")
	var l := JoplinProvider.parse_list({"items": [{"id": "n1", "title": "Tyr", "updated_time": 0}]}, "Lore/Gods")
	eq([l["entries"][0]["path"], l["entries"][0]["folder"]], ["Lore/Gods/Tyr.md", "Lore/Gods"], "joplin: entry path carries the notebook path")
	var mv := JoplinProvider.req_move(41184, "tok", "n1", "b")
	eq([mv["method"], JSON.parse_string(mv["body"])], [HTTPClient.METHOD_PUT, {"parent_id": "b"}], "joplin: move = new parent notebook")
	eq(JSON.parse_string(JoplinProvider.req_create_folder(41184, "tok", "Gods", "a")["body"]), {"title": "Gods", "parent_id": "a"}, "joplin: nested notebook request")
	check(JoplinProvider.req_folders(41184, "tok", 2)["url"].contains("parent_id"), "joplin: notebook listing asks for parent ids")
	check(JoplinProvider.new({}).capabilities()["note_folders"], "joplin: folders supported")

	# Notion: folder property
	var schema := {"object": "data_source", "properties": {"Name": {"type": "title", "title": {}}, "Ordner": {"type": "rich_text", "rich_text": {}}, "Folder ": {"type": "number"}}}
	eq(NotionProvider.folder_property(schema), {"name": "Ordner", "type": "rich_text"}, "notion: folder property found by name")
	eq(NotionProvider.folder_property({"properties": {"Name": {"type": "title"}}}), {}, "notion: no folder property")
	var prop := {"name": "Folder", "type": "rich_text"}
	var page := {"object": "page", "id": "p1", "properties": {"Name": {"type": "title", "title": [{"plain_text": "Tyr"}]},
		"Folder": {"type": "rich_text", "rich_text": [{"plain_text": "Lore/"}, {"plain_text": "Gods"}]}}}
	eq(NotionProvider.page_folder(page, prop), "Lore/Gods", "notion: folder read from rich text")
	eq(NotionProvider.page_folder({"properties": {"Folder": {"type": "select", "select": {"name": "NPCs"}}}}, {"name": "Folder", "type": "select"}), "NPCs", "notion: folder read from select")
	eq(NotionProvider.page_folder({"properties": {"Folder": {"type": "select", "select": null}}}, {"name": "Folder", "type": "select"}), "", "notion: empty select")
	var q := NotionProvider.parse_query({"results": [page]}, prop)
	eq([q["entries"][0]["path"], q["entries"][0]["folder"]], ["Lore/Gods/Tyr.md", "Lore/Gods"], "notion: entry path carries the folder")
	eq(NotionProvider.parse_query({"results": [page]})["entries"][0]["path"], "Tyr.md", "notion: flat without a folder property")
	var rf := NotionProvider.req_folder("p1", prop, "Lore/Gods")
	var body: Dictionary = JSON.parse_string(rf["body"])
	eq([rf["method"], body["properties"]["Folder"]["rich_text"][0]["text"]["content"]], [HTTPClient.METHOD_PATCH, "Lore/Gods"], "notion: folder update request")
	eq(JSON.parse_string(NotionProvider.req_folder("p1", prop, "")["body"])["properties"]["Folder"]["rich_text"], [], "notion: clearing the folder")
	eq(JSON.parse_string(NotionProvider.req_folder("p1", {"name": "Folder", "type": "select"}, "A")["body"])["properties"]["Folder"], {"select": {"name": "A"}}, "notion: select folder update")
	var add := NotionProvider.req_add_folder_property("0123456789abcdef0123456789abcdef")
	check(add["url"].ends_with("/data_sources/01234567-89ab-cdef-0123-456789abcdef") and JSON.parse_string(add["body"])["properties"].has("Folder"), "notion: add property request")
	check(not NotionProvider.new({}).capabilities()["note_folders"], "notion: folders only once the property is known")

	for key in NotesSync.FOLDER_INFO:
		check(not NotesSync.folder_info(key).is_empty(), "folder info text for " + key)


func _test_folder_roundtrip() -> void:
	var r := rig()
	r.add_in("Lore/Gods", "f0000001", "Tyr", "Gott des Krieges\n")
	r.add_in("Villains", "f0000002", "Wirt Bodo", "Finster\n", {"type": "npc", "campaign": "c1"})
	r.add("f0000003", "Lose Notiz", "ohne Ordner\n")
	var res := await r.sync()
	check(res["ok"], "folders: first sync ok " + str(res["errors"]))
	eq(r.remote_files(), PackedStringArray(["Drachenküste/NPCs/Villains/Wirt Bodo.md", "Notes/Lore/Gods/Tyr.md", "Notes/Lose Notiz.md"]), "folders: pushed into matching sub-folders")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["moved"], res["renamed"]], [0, 0, 0, 0], "folders: stable")

	# local move -> remote follows
	r.move_local("f0000001", "Lore/Old Gods")
	res = await r.sync()
	check(FileAccess.file_exists(r.rpath("Notes/Lore/Old Gods/Tyr.md")) and not FileAccess.file_exists(r.rpath("Notes/Lore/Gods/Tyr.md")), "folders: local move mirrored remotely: " + str(r.remote_files()))
	eq(res["moved"], 1, "folders: move counted")
	check(DirAccess.dir_exists_absolute(r.ws.path_join("notes/Lore/Gods")), "folders: the emptied local folder is kept")
	check(DirAccess.dir_exists_absolute(r.rpath("Notes/Lore/Gods")), "folders: the emptied folder still exists remotely")

	# local move out of all folders
	r.move_local("f0000002", "")
	res = await r.sync()
	check(FileAccess.file_exists(r.rpath("Drachenküste/NPCs/Wirt Bodo.md")), "folders: moved to the root remotely")

	# remote move -> local follows
	r.rmove("Notes/Lose Notiz.md", "Notes/Places/North/Lose Notiz.md")
	res = await r.sync()
	check(res["ok"], "folders: remote move ok " + str(res["errors"]))
	eq(r.folder_of("f0000003"), "Places/North", "folders: remote move moves the local file")
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "folders: a move transfers no content")
	check(r.local_text("f0000003").contains("ohne Ordner"), "folders: content intact after the move")
	res = await r.sync()
	eq([res["moved"], res["renamed"], res["pushed"]], [0, 0, 0], "folders: stable after remote move")
	check(FileAccess.file_exists(r.rpath("Notes/Places/North/Lose Notiz.md")), "folders: remote file stays where the user put it")

	# remote move back to the layout folder + edit at the same time
	r.rmove("Notes/Places/North/Lose Notiz.md", "Notes/Lose Notiz.md")
	rewrite_body(r.rpath("Notes/Lose Notiz.md"), "geändert\n")
	res = await r.sync()
	eq([r.folder_of("f0000003"), res["pulled"]], ["", 1], "folders: remote move + edit both applied")
	check(r.local_text("f0000003").contains("geändert"), "folders: edit pulled")

	# both sides moved: local wins
	r.move_local("f0000003", "Mine")
	r.rmove("Notes/Lose Notiz.md", "Notes/Theirs/Lose Notiz.md")
	res = await r.sync()
	eq(r.folder_of("f0000003"), "Mine", "folders: both moved -> local folder wins")
	check(FileAccess.file_exists(r.rpath("Notes/Mine/Lose Notiz.md")) and not FileAccess.file_exists(r.rpath("Notes/Theirs/Lose Notiz.md")), "folders: remote follows the local folder: " + str(r.remote_files()))

	# remote file moved outside the note's layout folder: followed by id, folder untouched
	r.rmove("Notes/Mine/Lose Notiz.md", "Drachenküste/Handouts/Lose Notiz.md")
	res = await r.sync()
	eq([r.folder_of("f0000003"), res["conflicts"], (res["errors"] as Array).size()], ["Mine", 0, 0], "folders: move outside the layout keeps the local folder")
	check(FileAccess.file_exists(r.rpath("Drachenküste/Handouts/Lose Notiz.md")), "folders: file left where it was put")

	# new remote notes in new folders appear locally
	r.rwrite("Notes/Brand/New/Frisch.md", "Neu angelegt\n")
	r.rwrite("Drachenküste/NPCs/Allies/Freund.md", "Hilft gern\n")
	r.rwrite("Sammelsurium/Zettel.md", "irgendwo\n")
	res = await r.sync()
	eq(res["adopted"], 3, "folders: remote notes adopted")
	var by_title := {}
	var locals := r.locals()
	for id in locals:
		by_title[locals[id]["title"]] = locals[id]
	eq([by_title["Frisch"]["folder"], by_title["Frisch"]["campaign"]], ["Brand/New", ""], "folders: new remote folder appears locally")
	eq([by_title["Freund"]["folder"], by_title["Freund"]["campaign"], by_title["Freund"]["type"]], ["Allies", "c1", "npc"], "folders: campaign type folder + note folder")
	eq(by_title["Zettel"]["folder"], "Sammelsurium", "folders: unknown top-level folder kept as note folder")
	res = await r.sync()
	eq([res["pushed"], res["pulled"], res["adopted"], res["moved"]], [0, 0, 0, 0], "folders: stable after adoption")
	check(FileAccess.file_exists(r.rpath("Sammelsurium/Zettel.md")), "folders: adopted file is not moved around remotely")

	# first pairing with an existing vault: same note in different folders -> remote location wins
	var r2 := rig()
	r2.add("f0000009", "Schon da", "gleich\n")
	await r2.sync()
	OS.execute("rm", ["-rf", r2.state])
	Store.ensure_dir(r2.state)
	r2.rmove("Notes/Schon da.md", "Notes/Archiv/Schon da.md")
	res = await r2.sync()
	res = await r2.sync()
	eq([r2.folder_of("f0000009"), res["conflicts"]], ["Archiv", 0], "folders: re-pairing adopts the remote folder")


func _test_folder_rename() -> void:
	var r := rig()
	r.add_in("Lore", "f1000001", "Eins", "1\n")
	r.add_in("Lore", "f1000002", "Zwei", "2\n")
	r.add_in("Lore/Deep", "f1000003", "Drei", "3\n")
	r.add_in("NSC", "f1000004", "Vier", "4\n", {"type": "npc", "campaign": "c1"})
	await r.sync()
	# rename the folder remotely (as Obsidian / Finder would)
	DirAccess.rename_absolute(r.rpath("Notes/Lore"), r.rpath("Notes/Wissen"))
	DirAccess.rename_absolute(r.rpath("Drachenküste/NPCs/NSC"), r.rpath("Drachenküste/NPCs/Figuren"))
	var res := await r.sync()
	check(res["ok"], "folder rename: ok " + str(res["errors"]))
	eq([r.folder_of("f1000001"), r.folder_of("f1000002"), r.folder_of("f1000003"), r.folder_of("f1000004")], ["Wissen", "Wissen", "Wissen/Deep", "Figuren"], "folder rename: remote rename moves all local notes")
	check(not DirAccess.dir_exists_absolute(r.ws.path_join("notes/Lore")), "folder rename: the old local folder is gone")
	check(not DirAccess.dir_exists_absolute(r.ws.path_join("campaigns/c1/notes/NSC")), "folder rename: the old campaign folder is gone")
	eq([res["pushed"], res["pulled"], res["deleted"], res["conflicts"]], [0, 0, 0, 0], "folder rename: nothing but moves")
	res = await r.sync()
	eq([res["moved"], res["renamed"]], [0, 0], "folder rename: stable")

	# rename locally (as Notes.rename_folder does: one directory rename)
	DirAccess.rename_absolute(r.ws.path_join("notes/Wissen"), r.ws.path_join("notes/Kunde"))
	res = await r.sync()
	check(res["ok"], "folder rename local: ok " + str(res["errors"]))
	eq(r.remote_files(), PackedStringArray(["Drachenküste/NPCs/Figuren/Vier.md", "Notes/Kunde/Deep/Drei.md", "Notes/Kunde/Eins.md", "Notes/Kunde/Zwei.md"]), "folder rename: local rename moves all remote files")
	check(not DirAccess.dir_exists_absolute(r.rpath("Notes/Wissen")), "folder rename: the old remote folder is gone")
	eq(res["deleted"], 0, "folder rename: no deletes")

	# delete a remote folder with its notes: unchanged local notes go to the trash, the folder goes too
	OS.execute("rm", ["-rf", r.rpath("Notes/Kunde/Deep")])
	res = await r.sync()
	eq(res["deleted"], 1, "folder delete: the note inside is deleted locally")
	check(not DirAccess.dir_exists_absolute(r.ws.path_join("notes/Kunde/Deep")), "folder delete: the emptied local folder is removed")
	check(DirAccess.dir_exists_absolute(r.ws.path_join("notes/Kunde")), "folder delete: the parent folder stays")


func _test_empty_folders() -> void:
	var r := rig()
	r.add("f2000001", "Anker", "x\n")
	Store.ensure_dir(r.ws.path_join("notes/Leer/Unter"))
	Store.ensure_dir(r.ws.path_join("campaigns/c1/notes/Ideen"))
	Store.ensure_dir(r.rpath("Notes/Von drüben"))
	Store.ensure_dir(r.rpath("Drachenküste/Notes/Auch leer"))
	Store.ensure_dir(r.rpath("Drachenküste/Sessions/S09 - Fremd"))          # layout folder, not a note folder
	var res := await r.sync()
	check(res["ok"], "empty folders: ok " + str(res["errors"]))
	check(DirAccess.dir_exists_absolute(r.rpath("Notes/Leer/Unter")), "empty folders: local folder created remotely")
	check(DirAccess.dir_exists_absolute(r.rpath("Drachenküste/Notes/Ideen")), "empty folders: campaign folder created remotely")
	check(DirAccess.dir_exists_absolute(r.ws.path_join("notes/Von drüben")), "empty folders: remote folder created locally")
	check(DirAccess.dir_exists_absolute(r.ws.path_join("campaigns/c1/notes/Auch leer")), "empty folders: remote campaign folder created locally")
	check(not DirAccess.dir_exists_absolute(r.ws.path_join("campaigns/c1/notes/Sessions")), "empty folders: layout folders are not mirrored")
	await r.sync()
	# deleting an empty folder travels too
	DirAccess.remove_absolute(r.ws.path_join("notes/Leer/Unter"))
	DirAccess.remove_absolute(r.rpath("Notes/Von drüben"))
	res = await r.sync()
	check(not DirAccess.dir_exists_absolute(r.rpath("Notes/Leer/Unter")), "empty folders: local delete removes the remote folder")
	check(DirAccess.dir_exists_absolute(r.rpath("Notes/Leer")), "empty folders: the parent stays remotely")
	check(not DirAccess.dir_exists_absolute(r.ws.path_join("notes/Von drüben")), "empty folders: remote delete removes the local folder")
	# a folder that holds a file is never removed
	Store.write_text(r.ws.path_join("notes/Leer/skizze.txt"), "kein Markdown")
	DirAccess.remove_absolute(r.rpath("Notes/Leer"))
	res = await r.sync()
	check(DirAccess.dir_exists_absolute(r.ws.path_join("notes/Leer")), "empty folders: a folder with other files survives a remote delete")
	# tag-scoped targets (no folder scopes) leave empty folders alone
	r.scopes = []
	Store.ensure_dir(r.ws.path_join("notes/Nur lokal"))
	await r.sync()
	check(not DirAccess.dir_exists_absolute(r.rpath("Notes/Nur lokal")), "empty folders: not mirrored without a folder scope")


func _test_notebook_folders() -> void:
	var r := rig()
	var fake := FakeNotebooks.new()
	r.add_in("Lore/Gods", "f3000001", "Tyr", "Krieg\n")
	r.add_in("Lore", "f3000002", "Welt", "Rund\n", {"campaign": "c1"})
	r.add("f3000003", "Lose", "ohne\n")
	var res := await r.sync(false, fake)
	check(res["ok"], "notebooks: ok " + str(res["errors"]))
	var dirs := {}
	for id in fake.notes:
		dirs[fake.notes[id]["title"]] = fake.notes[id]["dir"]
	eq(dirs, {"Tyr": "Lore/Gods", "Welt": "Lore", "Lose": ""}, "notebooks: notes created in nested notebooks")
	res = await r.sync(false, fake)
	eq([res["pushed"], res["pulled"], res["moved"], fake.moves], [0, 0, 0, 0], "notebooks: stable")
	# local move
	r.move_local("f3000003", "Lore/Gods")
	res = await r.sync(false, fake)
	var lose_id := ""
	for id in fake.notes:
		if fake.notes[id]["title"] == "Lose":
			lose_id = id
	eq([fake.notes[lose_id]["dir"], fake.moves], ["Lore/Gods", 1], "notebooks: local move changes the notebook")
	# remote move (notebook changed in the other app)
	fake.notes[lose_id]["dir"] = "Archiv"
	res = await r.sync(false, fake)
	eq([r.folder_of("f3000003"), res["pushed"], res["conflicts"]], ["Archiv", 0, 0], "notebooks: remote move moves the local file")
	# remote title change + move in one go
	fake.notes[lose_id]["dir"] = ""
	fake.notes[lose_id]["title"] = "Lose Blätter"
	res = await r.sync(false, fake)
	var n := SyncEngine.parse_note(r.local_text("f3000003"))
	eq([r.folder_of("f3000003"), n["title"]], ["", "Lose Blätter"], "notebooks: retitle + move")
	res = await r.sync(false, fake)
	eq([res["pushed"], res["pulled"], res["moved"]], [0, 0, 0], "notebooks: stable after remote changes")
	# local retitle keeps the notebook
	var path := r.local_path("f3000001")
	var note := SyncEngine.parse_note(SyncEngine.read_file(path))
	note["title"] = "Tyr der Gerechte"
	Store.write_text(path, SyncEngine.compose_note(note))
	var before := fake.moves
	res = await r.sync(false, fake)
	var tyr_dir := ""
	for id in fake.notes:
		if fake.notes[id]["title"] == "Tyr der Gerechte":
			tyr_dir = fake.notes[id]["dir"]
	eq([tyr_dir, fake.moves - before, res["pushed"]], ["Lore/Gods", 0, 1], "notebooks: retitle does not move the note")
