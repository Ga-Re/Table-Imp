extends Node
## Package 1 (December 2026): unreadable / empty files, failed writes and their retry, tasks that end with the app, safe ZIPs.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/data_safety_test.gd

var failures := 0
var _toasts: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	App.toast_requested.connect(func(t: String, _k: String) -> void: _toasts.append(t))
	await _reading()
	_notes_unreadable()
	_notes_empty()
	await _retry()
	_retry_limits()
	await _retry_worker()
	await _notes_unsaved()
	_move_scene()
	await _tasks()
	_zip()
	_reveal()


func _chmod(mode: String, path: String) -> void:
	OS.execute("chmod", [mode, path])


func _text(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _raw(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(text)
	fa.close()


func _dir(name: String) -> String:
	var d := App.ws("market", "safety-" + name)
	Store.ensure_dir(d)
	return d


func _reading() -> void:
	var d := _dir("read")
	var p := d.path_join("state.json")
	check(int(Store.read_json(p, 7)) == 7 and not Store.read_failed(p), "a missing file is no failure")
	check(int(Store.read_text_checked(p)["error"]) == ERR_FILE_NOT_FOUND, "read_text_checked: missing")
	_toasts.clear()
	for n in 12:
		_raw(d.path_join("e%d.json" % n), "")
		check(int(Store.read_json(d.path_join("e%d.json" % n), 7)) == 7 and Store.read_failed(d.path_join("e%d.json" % n)), "an empty file is a failed read")
		Store.read_json(d.path_join("e%d.json" % n), 7)
	await get_tree().create_timer(0.6).timeout
	check(_toasts.size() == 1, "one toast for many files (%s)" % str(_toasts))
	check(FileAccess.file_exists(Store.corrupt_backup(d.path_join("e0.json"))), "an empty file has a copy (the calendar relies on it)")
	check(bool(Store.read_text_checked(d.path_join("e0.json"))["ok"]), "read_text_checked: an empty file is readable")
	_raw(p, "{\"a\": 1}")
	_chmod("000", p)
	check(int(Store.read_json(p, 7)) == 7 and Store.read_failed(p), "an unreadable file is a failed read")
	check(not bool(Store.read_text_checked(p)["ok"]), "read_text_checked: unreadable")
	check(Store.write_json(p, {"b": 2}), "a new file can be written")
	var kept := Store.corrupt_backup(p)
	_chmod("644", kept)
	check(not kept.is_empty() and _text(kept) == "{\"a\": 1}", "the unreadable file is moved aside, not replaced")
	check(Store.read_json(p) is Dictionary and not Store.read_failed(p), "readable again")
	# the player list, unreadable
	var pl := App.ws("people", "players.json")
	Campaigns.save_player(Model.player("Ada"))
	_chmod("000", pl)
	Campaigns.reload()
	check(Campaigns.players_broken() and not Campaigns.save_player(Model.player("Bo")), "an unreadable player list is read-only")
	_chmod("644", pl)
	check(_text(pl).contains("Ada") and _text(pl + Store.LAST_GOOD).contains("Ada"), "player list and its backup are untouched")
	Campaigns.reload()
	check(not Campaigns.players_broken(), "readable again: no longer read-only")


func _notes_unreadable() -> void:
	var n := Notes.create_note("", "Tavern", {"body": "Long text\n"})
	var id := str(n["id"])
	var path := str(n["path"])
	var before := _text(path)
	_chmod("000", path)
	_toasts.clear()
	Notes.rescan()
	Notes.rescan()
	check(_toasts.size() == 1, "one message about unreadable notes (%d)" % _toasts.size())
	check(Notes.get_note(id).is_empty() and Notes.has_note(id), "unreadable: no content, but the entry stays")
	check(Notes._reassign_id(path).is_empty(), "no new id for an unreadable file")
	check(Notes.unreadable_files().has(path), "listed as unreadable")
	_chmod("644", path)
	check(_text(path) == before, "the unreadable note is not written")
	Notes.rescan()
	check(str(Notes.get_note(id).get("body", "")).contains("Long text") and Notes.unreadable_files().is_empty(), "back after the next rescan")
	# newer text from outside, then unreadable: a save moves it aside
	_raw(path, before + "newer")
	_chmod("000", path)
	n["body"] = "Mine"
	check(Notes.save_note(n) and _text(path).contains("Mine"), "the note is saved")
	var aside := Array(DirAccess.get_files_at(path.get_base_dir())).filter(func(f: String) -> bool: return f.begins_with(path.get_file() + ".corrupt-"))
	check(aside.size() == 1, "the unreadable file is kept beside it")
	if aside.size() == 1:
		_chmod("644", path.get_base_dir().path_join(aside[0]))
		check(_text(path.get_base_dir().path_join(aside[0])).ends_with("newer"), "with its text")
	check(not Store.read_failed(path), "the new file does not count as unreadable")


func _notes_empty() -> void:
	var n := Notes.create_note("", "Harbour", {"body": "Ships\n", "tags": ["sea"]})
	var id := str(n["id"])
	var path := str(n["path"])
	var before := _text(path)
	_raw(path, "")
	Notes.rescan()
	check(Notes.has_note(id) and str(Notes.get_note(id)["title"]) == "Harbour", "an emptied note keeps its entry")
	check(Notes._reassign_id(path).is_empty() and _text(path).is_empty(), "an empty file is not written")
	_raw(path, before)
	Notes.rescan()
	check(str(Notes.get_note(id).get("body", "")).contains("Ships"), "the note is back when the sync has written it")
	var fresh := App.ws("notes", "Fresh.md")
	_raw(fresh, "")
	Notes.rescan()
	var got := Notes.list_notes("").filter(func(e: Dictionary) -> bool: return str(e["path"]) == fresh)
	check(got.size() == 1 and _text(fresh).is_empty(), "a new empty file is listed, not written")
	_raw(fresh, "Hello")
	Notes.rescan()
	check(_text(fresh).contains("dmc_id"), "with text it is adopted")


func _retry() -> void:
	var d := _dir("retry")
	var p := d.path_join("doc.json")
	Store.write_json(p, {"v": 1})
	_chmod("555", d)
	_toasts.clear()
	check(not Store.write_json(p, {"v": 2}) and not Store.write_json(p, {"v": 3}), "failed writes say so")
	check(not Store.write_json(d.path_join("other.json"), {"v": 1}), "a second file")
	check(Store.pending_writes() == 2, "the newest content of each file waits (%d)" % Store.pending_writes())
	check(int(Store.read_json(p)["v"]) == 3, "reading gives the content that waits")
	await get_tree().process_frame
	check(App.notices.has(App.UNSAVED_NOTICE) and not App._retry_timer.is_stopped(), "one lasting notice, the timer runs")
	check(Store.retry_pending() == 2, "still failing")
	_chmod("755", d)
	App._retry_timer.start(0.05)
	await get_tree().create_timer(0.3).timeout
	App._retry_timer.wait_time = App.RETRY_SECONDS
	check(Store.pending_writes() == 0 and int(JSON.parse_string(_text(p))["v"]) == 3, "saved by the timer")
	check(not App.notices.has(App.UNSAVED_NOTICE) and App._retry_timer.is_stopped(), "the notice is gone")
	# a newer successful write wins
	_chmod("555", d)
	Store.write_json(p, {"v": 4})
	_chmod("755", d)
	Store.write_json(p, {"v": 5})
	Store.retry_pending()
	check(int(JSON.parse_string(_text(p))["v"]) == 5, "an old retry does not overwrite a newer write")
	# before quitting
	_chmod("555", d)
	Store.write_json(p, {"v": 6})
	_chmod("755", d)
	check(Store.retry_pending() == 0 and int(JSON.parse_string(_text(p))["v"]) == 6, "retry before quitting")


func _fail_write(p: String, v: int) -> void:
	_chmod("555", p.get_base_dir())
	Store.write_json(p, {"v": v})
	_chmod("755", p.get_base_dir())


func _retry_limits() -> void:
	var d := _dir("limits")
	var p := d.path_join("a.json")
	Store.write_json(p, {"v": 1})
	_fail_write(p, 2)
	DirAccess.remove_absolute(p)
	Store.retry_pending()
	check(not FileAccess.file_exists(p) and Store.pending_writes() == 0, "a deleted file does not come back")
	_fail_write(p, 2)                                   # never on disk
	Store.trash(p)
	Store.retry_pending()
	check(not FileAccess.file_exists(p), "a deleted new file does not come back")
	Store.write_json(p, {"v": 1})
	_fail_write(p, 2)
	_raw(p, "{\"v\": 1000}")
	Store.retry_pending()
	check(int(JSON.parse_string(_text(p))["v"]) == 1000, "a file changed by someone else is not overwritten")
	var copies := Array(DirAccess.get_files_at(d)).filter(func(f: String) -> bool: return f.contains(".unsaved-"))
	check(copies.size() == 1 and _text(d.path_join(str(copies[0]))).contains("2"), "the own version lies beside it")
	_fail_write(p, 3)
	DirAccess.rename_absolute(p, d.path_join("b.json"))
	Store.move_pending(p, d.path_join("b.json"))
	Store.retry_pending()
	check(not FileAccess.file_exists(p) and int(JSON.parse_string(_text(d.path_join("b.json")))["v"]) == 3, "a renamed file gets its content")
	# not kept: retry = false, outside the workspace, cache
	_chmod("555", d)
	Store.write_json(p, {"v": 1}, true, false)
	Store.write_bytes(p, PackedByteArray([1]))
	_chmod("755", d)
	var c := App.cache_dir("safety")
	_fail_write(c.path_join("x.json"), 1)
	check(Store.pending_writes() == 0, "not kept: retry = false, cache")
	# another workspace
	_fail_write(d.path_join("b.json"), 9)
	var ws := App.workspace
	check(Store.set_workspace(ws + "-other", App._settings_path) == 1 and Store.pending_writes() == 0, "another workspace: given up")
	Store.set_workspace(ws, App._settings_path)
	# the workspace itself is away (drive), then back
	_fail_write(d.path_join("b.json"), 10)
	DirAccess.rename_absolute(ws, ws + "-away")
	check(Store.retry_pending() == 1 and not DirAccess.dir_exists_absolute(ws), "drive away: keeps waiting, creates nothing")
	DirAccess.rename_absolute(ws + "-away", ws)
	check(Store.retry_pending() == 0 and int(JSON.parse_string(_text(d.path_join("b.json")))["v"]) == 10, "drive back: saved")


func _retry_worker() -> void:
	var d := _dir("worker")
	_chmod("555", d)
	for n in 24:
		Store.spawn(func() -> void: Store.write_json(d.path_join("w%d.json" % (n % 6)), {"v": n}))
	Store.join_tasks()
	check(Store.pending_writes() == 6, "failed writes of worker threads are kept (%d)" % Store.pending_writes())
	await get_tree().process_frame
	await get_tree().process_frame
	check(App.notices.has(App.UNSAVED_NOTICE), "the notice comes from a worker's failure, too")
	_chmod("755", d)
	for n in 40:
		Store.spawn(func() -> void: Store.write_json(d.path_join("same.json"), {"v": n, "x": "y".repeat(n * 500)}))
	check(Store.retry_pending() == 0, "retry while workers write")
	Store.join_tasks()
	check(JSON.parse_string(_text(d.path_join("same.json"))) is Dictionary, "many writers of one file: never mixed")
	await get_tree().process_frame


func _notes_unsaved() -> void:
	var n := Notes.create_note("", "Unsaved", {"body": "one\n", "folder": "UnsavedDir"})
	var dir := str(n["path"]).get_base_dir()
	n["body"] = "two\n"
	_chmod("555", dir)
	check(not Notes.save_note(n), "save_note reports the failure")
	var fresh := Notes.create_note("", "Brand new", {"body": "x\n", "folder": "UnsavedDir"})
	_chmod("755", dir)
	Notes.rescan()
	check(str(Notes.get_note(str(n["id"]))["body"]).contains("two"), "get_note gives the unsaved text")
	check(Notes.has_note(str(fresh["id"])), "an unsaved new note stays listed")
	check(Notes.rename_folder("", "UnsavedDir", "MovedDir") == "MovedDir", "rename the folder")
	Store.retry_pending()
	var moved := Notes.get_note(str(n["id"]))
	check(_text(str(moved["path"])).contains("two") and str(moved["path"]).contains("MovedDir"), "saved at the new place")
	check(not DirAccess.dir_exists_absolute(dir), "the old folder does not come back")
	check(Notes.save_note(moved), "save_note reports success")
	await get_tree().process_frame


func _move_scene() -> void:
	var c := Campaigns.create_campaign("Move")
	var a := Campaigns.create_session(c["id"], "A")
	var b := Campaigns.create_session(c["id"], "B")
	var sc := Campaigns.create_scene(c["id"], a["id"], "Cellar")
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), {"x": 1})
	var scenes := Campaigns.session_dir(c["id"], a["id"]).path_join("scenes")
	_chmod("555", scenes)
	check(not Campaigns.move_scene(sc, b["id"]), "a failed move is reported")
	_chmod("755", scenes)
	check(sc["session_id"] == a["id"] and Campaigns.list_scenes(c["id"], a["id"]).size() == 1 and Campaigns.list_scenes(c["id"], b["id"]).is_empty(), "the scene stays in its session")
	check(Campaigns.move_scene(sc, b["id"]) and FileAccess.file_exists(Campaigns.scene_dir(sc).path_join("state.json")), "the move works, with its files")
	check(Campaigns.list_scenes(c["id"], a["id"]).is_empty() and Campaigns.list_scenes(c["id"], b["id"]).size() == 1, "listed in the new session")


func _tasks() -> void:
	var r: Variant = await Store.run_async(func() -> int:
		OS.delay_msec(60)
		return 42)
	check(r is int and int(r) == 42 and Store.pending_tasks() == 0, "run_async returns the result")
	var got := {}
	var go := func() -> void: got["r"] = await Store.run_async(func() -> int:
		OS.delay_msec(150)
		return 5)
	go.call()
	check(Store.pending_tasks() == 1 and not got.has("r"), "it does not block")
	Store.join_tasks()                                  # what quitting does
	check(Store.pending_tasks() == 0, "joined")
	await get_tree().process_frame
	await get_tree().process_frame
	check(int(got.get("r", 0)) == 5, "after a join the waiting code goes on, without waiting for the id twice")
	var on_worker := {}
	Store.spawn(func() -> void: on_worker["r"] = await Store.run_async(func() -> int: return 3))
	Store.join_tasks()
	check(int(on_worker.get("r", 0)) == 3, "on a worker thread it runs directly")
	check(not Store.quitting(), "not quitting")


func _zip() -> void:
	var d := _dir("zip")
	var target := d.path_join("backup.zip")
	_raw(target, "older backup")
	var big := PackedByteArray()
	big.resize(5 * 1024 * 1024)
	for i in range(0, big.size(), 97):
		big[i] = randi() % 256
	Store.write_bytes(d.path_join("big.bin"), big)
	_raw(d.path_join("secret.txt"), "x")
	_raw(d.path_join("empty.txt"), "")
	_chmod("000", d.path_join("secret.txt"))
	var z := SafeZip.new()
	check(z.open(target) == OK and z.add_bytes("manifest.json", "{}".to_utf8_buffer()) == OK, "zip: open and add")
	check(z.add_file("Ordner/größe.bin", d.path_join("big.bin")) == OK and z.add_file("empty.txt", d.path_join("empty.txt")) == OK, "zip: files")
	check(z.add_file("secret.txt", d.path_join("secret.txt")) != OK and z.error == OK and z.skipped == PackedStringArray(["secret.txt"]), "zip: an unreadable file is named")
	check(_text(target) == "older backup", "zip: the old file stays until the new one is complete")
	check(z.finish() == OK and z.count == 3 and not FileAccess.file_exists(target + ".tmp"), "zip: finished (%d)" % z.error)
	var zr := ZIPReader.new()
	check(zr.open(target) == OK and zr.read_file("Ordner/größe.bin") == big, "zip: content")
	zr.close()
	# what a full disk leaves: cut off, although ZIPPacker said OK
	var sizes := {"manifest.json": 2, "Ordner/größe.bin": big.size(), "empty.txt": 0}
	check(SafeZip.verify(target, sizes) == OK, "zip: verify")
	var bytes := FileAccess.get_file_as_bytes(target)
	Store.write_bytes(d.path_join("cut.zip"), bytes.slice(0, bytes.size() / 2))
	check(SafeZip.verify(d.path_join("cut.zip"), sizes) != OK, "zip: a cut-off file is found")
	for i in range(3000, 3400):
		bytes[i] = 0
	Store.write_bytes(d.path_join("hole.zip"), bytes)
	check(SafeZip.verify(d.path_join("hole.zip"), sizes) != OK, "zip: a damaged entry is found")
	# many files: the check does not take longer with the square of their number
	var many := SafeZip.new()
	many.open(d.path_join("many.zip"))
	for i in 4000:
		many.add_bytes("f/%d.txt" % i, PackedByteArray([1, 2]))
	var t := Time.get_ticks_msec()
	check(many.finish() == OK and Time.get_ticks_msec() - t < 3000, "zip: 4000 files are checked quickly (%d ms)" % (Time.get_ticks_msec() - t))
	sizes["more.txt"] = 1
	check(SafeZip.verify(target, sizes) != OK, "zip: a missing entry is found")
	# quitting stops a long job and leaves the old file
	var q := SafeZip.new()
	q.stop_on_quit = true
	q.open(target)
	q.add_bytes("a", PackedByteArray([1]))
	Store.set_quitting()
	check(q.add_bytes("b", PackedByteArray([1])) == ERR_SKIP and q.finish() == ERR_SKIP, "zip: stops when the app quits")
	Store.set_quitting(false)
	check(SafeZip.verify(target, {"manifest.json": 2, "Ordner/größe.bin": big.size(), "empty.txt": 0}) == OK and not FileAccess.file_exists(target + ".tmp"), "zip: the old file is untouched")


func _reveal() -> void:
	_toasts.clear()
	check(not UI.reveal(App.ws("nothing-here.txt")) and _toasts.size() == 1, "reveal: a missing file gives a toast")
	check(not UI.reveal(""), "reveal: no path")
	check(UI.reveal_args(App.workspace) == PackedStringArray([App.workspace]), "reveal: a folder is opened")
	check(UI.reveal_args(App.ws("workspace.json")) == PackedStringArray(["-R", App.ws("workspace.json")]), "reveal: a file is selected")
