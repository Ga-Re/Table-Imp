extends Node
## Package 1 (December 2026), sync: unreadable / empty note files are never sent or taken over, a run that is cut off does not
## double notes, a changed workspace stops the run, Obsidian changes do not bring an outdated NPC back.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sync_safety_test.gd

const N := 10

var failures := 0
var _tmp := ""
var _seq := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s — got %s, expected %s" % [msg, str(a).left(300), str(b).left(300)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-syncsafety-%d" % (randi() % 100000000))
	await _test_unreadable()
	await _test_emptied()
	await _test_incomplete()
	await _test_cut_off()
	await _test_quit()
	await _test_quit_webdav()
	await _test_state_unreadable()
	_test_obsidian_npc()
	await _test_blank_after_start()
	await _test_workspace()
	OS.execute("rm", ["-rf", _tmp])
	print("sync_safety_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


## A service without frontmatter (like Notion, Joplin): a note is only known by the id in the sync state.
class Service:
	extends SyncProvider
	signal never
	var pages: Dictionary = {}         # id -> {text, mtime}
	var hang_after := -1               # the connection hangs once that many pages were made (the app is closed then)
	var hang_inside := false           # … between making the page and the end of write()
	var made := 0

	func capabilities() -> Dictionary:
		return {"frontmatter": false, "folders": false, "note_folders": false, "delete": true, "rename": false, "two_way": true, "lossy": false, "threaded": false}

	func list_remote() -> Dictionary:
		var out: Array = []
		for id: String in pages:
			out.append({"remote_id": id, "path": id + ".md", "mtime": pages[id]["mtime"], "title": ""})
		return {"ok": true, "error": "", "entries": out, "warnings": []}

	func read(id: String) -> Dictionary:
		return {"ok": true, "error": "", "markdown": pages[id]["text"], "mtime": pages[id]["mtime"]}

	func write(id: String, _path: String, text: String, meta: Dictionary = {}) -> Dictionary:
		var rid := id
		if rid.is_empty():
			if made == hang_after and not hang_inside:
				await never
			made += 1
			rid = "page%d" % (pages.size() + 1)
			pages[rid] = {"text": text, "mtime": 1000}
			if meta.has("on_id"):
				(meta["on_id"] as Callable).call(rid)
			if made == hang_after and hang_inside:
				await never
		pages[rid] = {"text": text, "mtime": 1000}
		return {"ok": true, "error": "", "remote_id": rid, "path": rid + ".md", "mtime": 1000}

	func delete(id: String) -> Dictionary:
		pages.erase(id)
		return {"ok": true, "error": ""}


func _case() -> Dictionary:
	_seq += 1
	var base := _tmp.path_join("case%d" % _seq)
	var c := {"ws": base.path_join("ws"), "remote": base.path_join("remote"), "state": base.path_join("state")}
	for d: String in [c["ws"].path_join("notes"), c["remote"], c["state"]]:
		Store.ensure_dir(d)
	return c


func _add(c: Dictionary, id: String, body: String) -> String:
	var p := str(c["ws"]).path_join("notes").path_join(id + ".md")
	Store.write_text(p, SyncEngine.compose_note({"id": id, "title": "Note " + id, "type": "note", "tags": [], "body": body}))
	return p


func _locals(c: Dictionary) -> Dictionary:
	var out := {}
	for p in Store.walk(str(c["ws"]).path_join("notes"), PackedStringArray(["md"])):
		var n := SyncEngine.parse_note(SyncEngine.read_file(p), p.get_file().get_basename())
		var id := str(n["id"]) if not str(n["id"]).is_empty() else p.get_file().get_basename()
		out[id] = {"id": id, "path": p, "title": "Note " + id, "type": "note", "campaign": "", "session": "", "scene": "", "folder": ""}
	return out


func _engine(c: Dictionary, provider: SyncProvider = null) -> SyncEngine:
	var e := SyncEngine.new()
	e.provider = provider if provider != null else FolderProvider.new({"path": c["remote"]})
	e.workspace = c["ws"]
	e.state_dir = c["state"]
	e.locals = _locals(c)
	return e


func _remote(c: Dictionary, id: String) -> String:
	return str(c["remote"]).path_join("Notes/Note %s.md" % id)


func _test_unreadable() -> void:
	var c := _case()
	for id: String in ["a1", "a2", "a3"]:
		_add(c, id, "Text of " + id)
	await _engine(c).run()
	var sent := SyncEngine.read_file(_remote(c, "a1"))
	check(sent.contains("Text of a1"), "first run sends the note")
	var p := str(c["ws"]).path_join("notes/a1.md")
	OS.execute("touch", ["-t", "203001010000", p])
	OS.execute("chmod", ["000", p])
	var res := await _engine(c).run()
	eq([res["pushed"], res["deleted"], (res["errors"] as Array).size()], [0, 0, 1], "an unreadable local note is reported, not sent")
	eq(SyncEngine.read_file(_remote(c, "a1")), sent, "the target keeps its text")
	# also when the target changed meanwhile
	Store.write_text(_remote(c, "a1"), sent + "\nmore from there\n")
	await _engine(c).run()
	OS.execute("chmod", ["644", p])
	check(SyncEngine.read_file(p).contains("Text of a1") and not SyncEngine.read_file(p).contains("more from there"), "the unreadable note was not replaced")
	res = await _engine(c).run()
	check(bool(res["ok"]) and SyncEngine.read_file(p).contains("more from there"), "readable again: the change comes in")
	# cut off to 0 bytes
	FileAccess.open(p, FileAccess.WRITE).close()
	res = await _engine(c).run()
	eq([res["pushed"], res["deleted"]], [0, 0], "an empty note file is not sent")
	check(SyncEngine.read_file(_remote(c, "a1")).contains("more from there"), "the target keeps its text (empty file here)")


func _test_emptied() -> void:
	var c := _case()
	var p := _add(c, "b1", "Precious")
	_add(c, "b2", "Other")
	await _engine(c).run()
	var text := SyncEngine.read_file(_remote(c, "b1"))
	FileAccess.open(_remote(c, "b1"), FileAccess.WRITE).close()
	var res := await _engine(c).run()
	eq([res["pulled"], res["conflicts"]], [0, 1], "a file that is suddenly empty in the target is a conflict")
	check(SyncEngine.read_file(p).contains("Precious"), "the note keeps its text")
	Store.write_text(_remote(c, "b1"), text)
	res = await _engine(c).run()
	eq([res["conflicts"], (SyncEngine.read_state(c["state"])["notes"]["b1"] as Dictionary).has("conflict")], [0, false], "the conflict ends when the file is whole again")


func _test_incomplete() -> void:
	var c := _case()
	for id: String in ["c1", "c2", "c3", "c4", "c5", "c6"]:
		_add(c, id, "Text " + id)
	await _engine(c).run()
	var e := _engine(c)
	e.locals.erase("c1")
	e.locals_incomplete = true
	var res := await e.run()
	check(int(res["deleted"]) == 0 and FileAccess.file_exists(_remote(c, "c1")), "a note missing because files are unreadable is not deleted in the target")
	e = _engine(c)
	e.locals.erase("c1")
	res = await e.run()
	eq(res["deleted"], 1, "a note that is really gone is")


func _test_cut_off() -> void:
	for inside: bool in [false, true]:
		var c := _case()
		for i in N:
			_add(c, "d%02d" % i, "Text %d" % i)
		var s := Service.new()
		s.hang_after = 6
		s.hang_inside = inside
		_engine(c, s).run()                       # not awaited: it hangs for good, as when the app is closed
		await get_tree().process_frame
		eq(s.pages.size(), 6, "cut off after six pages")
		s.hang_after = -1
		var res := await _engine(c, s).run()
		eq([s.pages.size(), _locals(c).size(), res["adopted"]], [N, N, 0], "the next run doubles nothing (inside write: %s)" % inside)
		eq((SyncEngine.read_state(c["state"])["notes"] as Dictionary).size(), N, "all are tracked")
		check(not FileAccess.file_exists(str(c["state"]).path_join(SyncEngine.JOURNAL)), "the journal is gone after a whole run")
		s.never.emit()


func _test_quit() -> void:
	var c := _case()
	for i in N:
		_add(c, "e%02d" % i, "Text %d" % i)
	var e := _engine(c)
	e.cancelled = true
	await e.run()
	eq(Store.walk(c["remote"], PackedStringArray(["md"])).size(), 0, "a stopped run does nothing more")
	Store.set_quitting(true)
	await _engine(c).run()
	Store.set_quitting(false)
	eq(Store.walk(c["remote"], PackedStringArray(["md"])).size(), 0, "quitting stops the run")
	var res := await _engine(c).run()
	eq(res["pushed"], N, "the next run does the rest")
	check(int(await SyncAttach.off_main(func() -> int: return 7)) == 7 and Store.pending_tasks() == 0, "picture work runs as a joined task")


## A server that does not answer must not hold the app for the full 30 s when it quits.
func _test_quit_webdav() -> void:
	var server := TCPServer.new()
	var port := 0
	for p in range(47310, 47330):
		if server.listen(p, "127.0.0.1") == OK:
			port = p
			break
	var client := WebDavClient.new("http://127.0.0.1:%d/dav" % port, "", "")
	var t := Time.get_ticks_msec()
	get_tree().create_timer(0.2).timeout.connect(func() -> void: Store.set_quitting(true))
	var r: Dictionary = await Store.run_async(func() -> Dictionary: return client.request("GET", client.path_of("a.md")))
	Store.set_quitting(false)
	server.stop()
	var ms := Time.get_ticks_msec() - t
	check(not bool(r["ok"]) and ms > 1000 and ms < 8000, "quitting ends a hanging request soon (%d ms)" % ms)


func _test_state_unreadable() -> void:
	var c := _case()
	_add(c, "f1", "Text")
	var s := Service.new()
	await _engine(c, s).run()
	var p := str(c["state"]).path_join("state.json")
	OS.execute("chmod", ["000", p])
	var res := await _engine(c, s).run()
	OS.execute("chmod", ["644", p])
	eq([res["ok"], s.pages.size(), _locals(c).size()], [false, 1, 1], "no run without the state")


func _test_obsidian_npc() -> void:
	var w := Wiki.create_world("Safety world")
	var npc := NpcStore.create("Mira", {"world_id": str(w["id"]), "occupation": "Baker", "statblock": {"ref": "lib:x", "name": "X"}})
	var pid := str(npc["page_id"])
	var n := Notes.get_note(pid)
	Wiki.set_field(n, "occupation", "Smith", false)
	Notes.save_note(n)
	NpcStore._cache[npc["id"]]["occupation"] = "Baker"          # as it was loaded before the sync
	var ap := ObsidianPages.apply({pid: {"statblock": ""}}, {}, [], {})
	eq(ap["changed"], 1, "the stat block is taken off")
	eq(str(Wiki.field(Notes.get_note(pid), "occupation")), "Smith", "the synced page keeps its new text")


## A note file is cut off while the app is closed: after the start its id is unknown, the target keeps its copy all the same.
func _test_blank_after_start() -> void:
	var dir := _tmp.path_join("start")
	Store.ensure_dir(dir)
	var notes: Array = []
	for i in 6:
		notes.append(Notes.create_note("", "Start %d" % i, {"body": "Text %d" % i}))
	var t := NotesSync.add_target("folder", "start", {"path": dir})
	await _sync_now()
	var n := Store.walk(dir, PackedStringArray(["md"])).size()
	var path := str(notes[0]["path"])
	var text := FileAccess.get_file_as_string(path)
	FileAccess.open(path, FileAccess.WRITE).close()
	Notes._index.clear()
	Notes.rescan()
	var res := await _sync_now()
	eq([res["deleted"], Store.walk(dir, PackedStringArray(["md"])).size()], [0, n], "nothing is deleted in the target")
	check(str(res["errors"]).contains(I18n.t("The note file is empty. It is left alone on both sides.")), "the note is named (%s)" % str(res["errors"]))
	# an empty file with a name of its own: which note it is stays unknown
	var other := path.get_base_dir().path_join("Something.md")
	DirAccess.rename_absolute(path, other)
	Notes._index.clear()
	Notes.rescan()
	res = await _sync_now()
	eq([res["deleted"], Store.walk(dir, PackedStringArray(["md"])).size(), (res["warnings"] as Array).size()], [0, n, 1], "nor then")
	DirAccess.rename_absolute(other, path)
	Store.write_text(path, text)
	Notes.rescan()
	res = await _sync_now()
	eq([res["ok"], res["deleted"]], [true, 0], "whole again")
	Notes.delete_note(str(notes[1]["id"]))
	res = await _sync_now()
	eq(res["deleted"], 1, "a deleted note goes")
	NotesSync.remove_target(str(t["id"]))
	for e: Dictionary in notes:
		Notes.delete_note(str(e["id"]))


func _sync_now() -> Dictionary:
	var got: Array = []
	NotesSync.sync_finished.connect(func(r: Dictionary) -> void: got.append(r), CONNECT_ONE_SHOT)
	NotesSync.sync_now()
	while got.is_empty():
		await get_tree().process_frame
	return got[0]


func _test_workspace() -> void:
	var home := App.workspace
	check(not NotesSync.blocks_workspace_change(), "no sync: the workspace may change")
	for i in 40:
		Notes.create_note("", "Home %d" % i, {"body": "x"})
	var dirs: Array[String] = [_tmp.path_join("t1"), _tmp.path_join("t2")]
	for d in dirs:
		Store.ensure_dir(d)
		NotesSync.add_target("folder", d.get_file(), {"path": d})
	var got: Array = []
	NotesSync.sync_finished.connect(func(r: Dictionary) -> void: got.append(r), CONNECT_ONE_SHOT)
	NotesSync.sync_now()
	check(NotesSync.is_syncing() and NotesSync.blocks_workspace_change(), "a running sync blocks the change")
	App.set_workspace(home + "-safety-other")
	Notes.create_note("", "Stranger", {"body": "y"})
	for i in 300:
		if not got.is_empty():
			break
		await get_tree().process_frame
	check(got.size() == 1 and not bool(got[0]["ok"]) and not NotesSync.is_syncing(), "the run ends and says so")
	eq(Store.walk(dirs[1], PackedStringArray(["md"])).size(), 0, "the second target gets nothing from the new workspace")
	for p in Store.walk(dirs[0], PackedStringArray(["md"])):
		check(p.get_file().begins_with("Home") or not p.contains("Stranger"), "no note of the new workspace in the old target")
	eq(NotesSync.targets().size(), 0, "the new workspace has no targets of the old one")
	check(not FileAccess.file_exists(App.ws("notes", "sync_targets.json")), "and none were written into it")
	App.set_workspace(home)
	eq(NotesSync.targets().size(), 2, "back: the targets are there")
