extends Node
## Saving the index of a big collection in the background (Library._begin_save …) —
##   tools/godot.sh -s res://tools/test.gd -- res://tests/library_save_test.gd
## (A) a change saves on its own, no frame waits for it, and the file is byte for byte what a direct save writes
## (B) changes, new and deleted items while it is being saved all end up in the file
## (C) flush() (quitting) at any point: the newest state is in the file at once and no late worker writes over it
## (D) a collection deleted meanwhile stays deleted
## (E) a failed write keeps the old file, is reported once and is made up for by the next change
## (F) switching the workspace in the middle loses nothing; small collections are written directly as before

const N := 12000
const COL := "big"

var failures := 0
var _worst := 0.0
var _last := 0
var _held := false


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _process(_d: float) -> void:
	var now := Time.get_ticks_usec()
	if _last > 0:
		_worst = maxf(_worst, (now - _last) / 1000.0)
	_last = now


func _job() -> Dictionary:
	return Library.get("_save_job")


## Wait until nothing is dirty and no background save runs.
func _settled() -> void:
	for i in 3000:
		if _job().is_empty() and (Library.get("_dirty") as Dictionary).is_empty():
			return
		await get_tree().process_frame
	check(false, "saving never finished")


## Wait for a phase of the background save: "ids" (collecting) or "seq" (a worker writes; it is held at the write lock
## until _go(), otherwise it would be done before the test could act).
func _phase(key: String) -> void:
	if key == "seq":
		(Library.get("_save_mutex") as Mutex).lock()
		_held = true
	for i in 3000:
		if _job().has(key):
			return
		await get_tree().process_frame
	check(false, "no background save in phase " + key)


func _go() -> void:
	if _held:
		_held = false
		(Library.get("_save_mutex") as Mutex).unlock()


func _path(col: String = COL) -> String:
	return App.ws("library", "collections").path_join(col).path_join("collection.json")


func _file(col: String = COL) -> Dictionary:
	var out := {}
	var data: Variant = Store.read_json(_path(col))
	if data is Dictionary:
		for it: Dictionary in data["items"]:
			out[it["id"]] = it
	return out


## What the file has to contain, word for word.
func _direct(col: String = COL) -> String:
	var data: Dictionary = (Library.get("_cols") as Dictionary)[col].duplicate()
	var arr: Array = []
	for id: String in (Library.get("_by_col") as Dictionary)[col]:
		arr.append(Library.get_item(id))
	data["items"] = arr
	return JSON.stringify(data, "", false)


func _add(col: String, n: int) -> void:
	var items: Array = []
	for i in n:
		var it := Model.library_item("image", "Öl „%d“ \"x\" \\ 😀" % i if i % 500 == 0 else "Item %d" % i)
		it["id"] = "%s-%05d" % [col, i]
		it["collection"] = col
		it["file"] = "files/%d.webp" % i
		it["tags"] = ["wood", "a, b"]
		it["meta"] = {"w": 512, "h": 300.5, "hash": "h%d" % i, "note": "line\nbreak"}
		items.append(it)
	Library.call("_job_batch", Library.get("_gen"), items, [{"id": col, "name": "Big „pack“", "source": {"author": "x"}}])


func run() -> void:
	await Library.wait_idle()
	_add(COL, N)
	await _settled()
	check(_file().size() == N, "(A) all items saved on their own (%d)" % _file().size())
	check(FileAccess.get_file_as_string(_path()) == _direct(), "(A) the same text as a direct save")
	var bg := FileAccess.get_file_as_bytes(_path())
	(Library.get("_dirty") as Dictionary)[COL] = true
	Library.flush()
	check(FileAccess.get_file_as_bytes(_path()) == bg, "(A) flush() writes the same bytes")

	await get_tree().process_frame
	_worst = 0.0                                       # (the comparisons above are slow themselves)
	_last = 0
	Library.set_favorite("big-00005", true)
	await _phase("ids")
	await _settled()
	var worst := _worst
	check(bool(_file()["big-00005"]["favorite"]), "(A) the star is in the file")
	check(worst < 45.0, "(A) no frame waits for the save (longest %.1f ms)" % worst)

	# (B) while the items are collected and while the worker writes
	for phase: String in ["ids", "seq"]:
		Library.add_tags(["big-00001"], ["start " + phase])
		await _phase(phase)
		Library.add_tags(["big-00000", "big-11999"], ["during " + phase])
		Library.delete_item("big-0010" + ("0" if phase == "ids" else "1"))
		Library.rename_collection(COL, "Named in " + phase)
		var made := Library.duplicate_item("big-00007")
		check(str(made["collection"]) == COL, "(B) copy stays in the collection")
		_go()
		await _settled()
		var f := _file()
		check((f["big-00000"]["tags"] as Array).has("during " + phase) and (f["big-11999"]["tags"] as Array).has("during " + phase), "(B) %s: edits" % phase)
		check(not f.has("big-0010" + ("0" if phase == "ids" else "1")) and f.has(made["id"]), "(B) %s: deleted and new items" % phase)
		check(FileAccess.get_file_as_string(_path()) == _direct(), "(B) %s: file = library" % phase)

	# (C)
	for phase: String in ["ids", "seq"]:
		Library.add_tags(["big-00002"], ["quit a " + phase])
		await _phase(phase)
		Library.add_tags(["big-00003"], ["quit b " + phase])
		Library.flush()
		_go()                                           # now the worker gets its turn — too late
		var want := _direct()
		check(FileAccess.get_file_as_string(_path()) == want, "(C) %s: flush() has written everything" % phase)
		check(_job().is_empty() and (Library.get("_dirty") as Dictionary).is_empty(), "(C) %s: nothing left to do" % phase)
		await get_tree().create_timer(0.4).timeout
		check(FileAccess.get_file_as_string(_path()) == want, "(C) %s: no late write" % phase)
	# a worker that starts after a newer save must not write
	Library.call("_save_thread", _path(), ["{}".to_utf8_buffer()], 1)
	check(_file().size() > 100, "(C) an outdated worker writes nothing")

	# (D)
	for phase: String in ["ids", "seq"]:
		_add("gone_" + phase, 3000)
		await _phase(phase)
		check(str(_job()["col"]) == "gone_" + phase, "(D) saving the right one")
		Library.delete_collection("gone_" + phase)
		_go()
		await get_tree().create_timer(0.4).timeout
		await _settled()
		check(not FileAccess.file_exists(_path("gone_" + phase)), "(D) %s: not written again" % phase)

	# (E) a folder in the way of the temporary file: the write fails
	var before := FileAccess.get_file_as_bytes(_path())
	var toasts: Array = []
	App.toast_requested.connect(func(t: String, kind: String) -> void: toasts.append([t, kind]))
	DirAccess.make_dir_absolute(_path() + ".tmp")
	for i in 2:
		Library.add_tags(["big-00004"], ["fail %d" % i])
		await _phase("ids")
		while not _job().is_empty():
			await get_tree().process_frame
	check(FileAccess.get_file_as_bytes(_path()) == before, "(E) the old file is untouched")
	check((Library.get("_dirty") as Dictionary).has(COL), "(E) still to be saved")
	check(toasts.size() == 1 and toasts[0][1] == "error", "(E) reported once: %s" % [toasts])
	DirAccess.remove_absolute(_path() + ".tmp")
	Library.add_tags(["big-00004"], ["works"])
	await _settled()
	check((_file()["big-00004"]["tags"] as Array).has("fail 0") and (_file()["big-00004"]["tags"] as Array).has("works"), "(E) made up for")

	# (F)
	Library.add_tags(["big-00006"], ["before switch"])
	await _phase("ids")
	var n := Library.count()
	Library.call("_reload")
	await Library.wait_idle()
	check(Library.count() == n and (Library.get_item("big-00006")["tags"] as Array).has("before switch"), "(F) everything is back after a reload (%d / %d)" % [Library.count(), n])
	await _settled()
	_add("small", 20)
	await get_tree().create_timer(1.6).timeout
	check(_file("small").size() == 20, "(F) a small collection is saved")
	print("library_save_test: ", "ok" if failures == 0 else "%d failure(s)" % failures)
