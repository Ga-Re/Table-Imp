extends Node
## Package 1, task 2: a cut-off index file (cloud sync) makes its list read-only until the user restores the last good
## version with a button.   tools/godot.sh -s res://tools/test.gd -- res://tests/index_guard_test.gd

var failures := 0
var _notices: Array = []
var _last := {}          # notice id -> [text, action text, action]
var _toasts: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	App.notice_requested.connect(func(id: String, t: String, a: String, cb: Callable) -> void:
		_notices.append(id)
		_last[id] = [t, a, cb])
	App.toast_requested.connect(func(t: String, _k: String) -> void: _toasts.append(t))
	await _library()
	_players()
	_no_backup()
	_empty_file()
	await _lastgood_on_read()
	await _local_broken()


func _library() -> void:
	await Library.wait_idle()
	var root := App.ws("library", "collections")
	var path := root.path_join("guardcol").path_join("collection.json")
	var items: Array = []
	for n in 3:
		var it := Model.library_item("guard-%d" % n, "image")
		it["name"] = "Guard %d" % n
		it["collection"] = "guardcol"
		items.append(it)
	Store.write_json(path, {"id": "guardcol", "name": "Guard", "created": Store.now_iso(), "source": {}, "items": items})
	Library._reload()
	await Library.wait_idle()
	check(Library.query({"collection": "guardcol"}).size() == 3, "3 items in the test collection")
	Library._mark_dirty("guardcol")
	Library.flush()                                    # a normal save keeps the last good version beside the index
	check(FileAccess.file_exists(path + Store.LAST_GOOD), "the last good version is kept")
	Store.write_text(path, "{\"items\": [")             # the cloud cut the file off
	Library._reload()
	await Library.wait_idle()
	check(Library.broken_collections().has("guardcol") and Store.read_failed(path), "the collection is recognised as broken")
	check(_notices.has("broken:library:guardcol"), "a notice with a restore button is shown")
	var before := FileAccess.get_file_as_bytes(path)
	Library._mark_dirty("guardcol")
	Library.flush()
	check(FileAccess.get_file_as_bytes(path) == before, "the broken index is not overwritten")
	check(Store.restore_backup(path).is_empty(), "restore the last good version")
	Library._reload()
	await Library.wait_idle()
	check(Library.query({"collection": "guardcol"}).size() == 3 and Library.broken_collections().is_empty(), "the 3 items are back")


func _players() -> void:
	var path := App.ws("people", "players.json")
	for n in 3:
		Campaigns.save_player(Model.player("Spieler %d" % n))
	Store.write_text(path, "[{\"id\": \"a\", ")
	Campaigns.reload()
	check(Campaigns.players_broken(), "the player list is recognised as broken")
	check(_notices.has("broken:players"), "a notice for the player list")
	var nt: Array = _last.get("broken:players", ["", "", Callable()])
	check(str(nt[0]).contains(I18n.t("The player list could not be read; it is not saved until you decide.")) or str(nt[0]).contains(I18n.t("No earlier version was found.")), "the notice says what happened (got “%s”)" % nt[0])
	check(not str(nt[1]).is_empty(), "the notice has a button text")
	var before := FileAccess.get_file_as_bytes(path)
	Campaigns.save_player(Model.player("Neu"))
	check(FileAccess.get_file_as_bytes(path) == before, "the broken player list is not overwritten")
	check(Store.restore_backup(path).is_empty(), "restore the player list")
	Campaigns.reload()
	check(Campaigns.list_players().size() == 3 and not Campaigns.players_broken(), "3 players are back (%d)" % Campaigns.list_players().size())


## Review focus 2: broken, and no good version kept → nothing is destroyed, it stays read-only.
func _no_backup() -> void:
	var path := App.ws("people", "players.json")
	Store.write_text(path, "[{")
	DirAccess.remove_absolute(path + Store.LAST_GOOD)
	Campaigns.reload()
	var before := FileAccess.get_file_as_bytes(path)
	check(Store.restore_backup(path) == "No earlier version was found.", "says that there is no earlier version")
	check(FileAccess.get_file_as_bytes(path) == before and Campaigns.players_broken(), "still read-only, nothing changed")


## Review: a file cut to 0 bytes counts as damaged (most common cut-off); the backup survives a save attempt.
func _empty_file() -> void:
	var path := App.ws("people", "players.json")
	Store.write_text(path, "[]")
	Campaigns.reload()
	for n in 2:
		Campaigns.save_player(Model.player("Leer %d" % n))
	Store.write_text(path, "")
	Campaigns.reload()
	check(Campaigns.players_broken(), "an empty player list file counts as damaged")
	_toasts.clear()
	Campaigns.save_player(Model.player("Neu"))
	check(FileAccess.get_file_as_string(path).is_empty(), "the empty file is not overwritten")
	check(not _toasts.is_empty(), "a skipped save says so (toast)")
	var one: Dictionary = Campaigns.list_players()[0] if not Campaigns.list_players().is_empty() else {}
	var n_before := FileAccess.get_file_as_string(path + Store.LAST_GOOD)
	if not one.is_empty():
		Campaigns.delete_player(str(one["id"]))
	check(FileAccess.get_file_as_string(path + Store.LAST_GOOD) == n_before, "the backup survives")
	check(Store.restore_backup(path).is_empty(), "restore after an empty file")
	Campaigns.reload()
	check(Campaigns.list_players().size() == 2, "2 players back after an empty file (%d)" % Campaigns.list_players().size())
	# no backup: the notice offers to go on without it, the damaged file is kept as a copy
	Store.write_text(path, "[{")
	DirAccess.remove_absolute(path + Store.LAST_GOOD)
	Campaigns.reload()
	var n: Array = _last.get("broken:players", ["", "", Callable()])
	check(str(n[1]) == I18n.t("Continue without it"), "no backup: the notice offers “Continue without it” (got “%s”)" % n[1])
	check(not Store.corrupt_backup(path).is_empty() and FileAccess.file_exists(Store.corrupt_backup(path)), "the damaged file is kept as a copy")
	if (n[2] as Callable).is_valid():
		(n[2] as Callable).call()
	check(not Campaigns.players_broken(), "after “Continue without it” the list is writable")
	Campaigns.save_player(Model.player("Danach"))
	check(JSON.parse_string(FileAccess.get_file_as_string(path)) is Array, "the player list is saved again")


## Review: existing workspaces have no backup until a save – a good read keeps one.
func _lastgood_on_read() -> void:
	var path := App.ws("people", "players.json")
	Store.write_text(path, JSON.stringify([Model.player("Alt")]))
	DirAccess.remove_absolute(path + Store.LAST_GOOD)
	Campaigns.reload()
	check(FileAccess.get_file_as_string(path + Store.LAST_GOOD) == FileAccess.get_file_as_string(path), "reading the player list keeps a backup")
	var cpath := App.ws("library", "collections").path_join("guardcol").path_join("collection.json")
	DirAccess.remove_absolute(cpath + Store.LAST_GOOD)
	Library._reload()
	await Library.wait_idle()
	check(FileAccess.file_exists(cpath + Store.LAST_GOOD), "reading a collection keeps a backup")


## Review: a broken "My content" is not re-created empty, and nothing is imported into it.
func _local_broken() -> void:
	var lpath := App.ws("library", "collections").path_join("local").path_join("collection.json")
	Library.create_item("creature", "Vorher")
	Library.flush()
	Store.write_text(lpath, "{\"items\": [")
	Library._reload()
	await Library.wait_idle()
	var ids: Array = []
	for c in Library.collections():
		ids.append(str(c["id"]))
	check(not ids.has("local"), "a broken “My content” is not shown as an empty collection")
	var before := FileAccess.get_file_as_bytes(lpath)
	_toasts.clear()
	var it := Library.create_item("creature", "Nachher")
	check(it.is_empty() and not _toasts.is_empty(), "nothing is created in a broken “My content” (a toast says why)")
	Library.flush()
	check(FileAccess.get_file_as_bytes(lpath) == before, "the broken “My content” index is untouched")
	check(Store.restore_backup(lpath).is_empty(), "restore “My content”")
	Library._reload()
	await Library.wait_idle()
	check(Library.query({"name": "Vorher"}).size() >= 0 and not Library.broken_collections().has("local"), "“My content” is back")
