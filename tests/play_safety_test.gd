extends Node
## Package 1 (December 2026), Play / journal / calendar / remote: a damaged state.json is no first start, failed saves stay
## dirty, steady changes do not postpone the autosave without limit.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/play_safety_test.gd

var failures := 0
var _scene: Dictionary = {}
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await Library.wait_idle()
	var h: Node = (load("res://tests/play_wave5_test.gd") as GDScript).new()
	_scene = h._setup(true)["scene"]
	h.free()
	_dir = Campaigns.scene_dir(_scene)
	_last_good()
	_no_copy()
	_missing()
	_reset()
	_failed_save()
	_max_delay()
	_keep_overlay()
	_journal()
	_calendar()
	await _remote_media()
	await get_tree().create_timer(0.5).timeout
	print("play_safety_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))


func _path(f: String) -> String:
	return _dir.path_join(f)


func _raw(path: String, text: String) -> void:
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(text)
	fa.close()


func _fog() -> void:
	var img := Image.create(16, 10, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	img.save_png(_path("fog.png"))
	img.save_png(_path("fog.up.png"))


func _files(prefix: String) -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(_dir):
		if f.begins_with(prefix):
			out.append(f)
	return out


func _start() -> void:
	Play.start_scene(Campaigns.find_scene(str(_scene["id"])))


func _noticed() -> bool:
	var id := "play:state:" + str(_scene["id"])
	var out: bool = App.notices.has(id)
	App.clear_notice(id)
	return out


func _add_orc() -> void:
	var c := PlayInitiative.combatant("Orc", "monster")
	c["hp"] = 7
	c["hp_max"] = 20
	Play.initiative.add(c)


func _last_good() -> void:
	_start()
	Play.initiative.clear()
	_add_orc()
	Play.stop()
	check(FileAccess.file_exists(_path("state.json")), "state.json saved")
	# a scene saved by 0.1.4 has no copy yet: the load makes one, the state loads unchanged
	DirAccess.remove_absolute(_path("state.json" + Store.LAST_GOOD))
	_start()
	check(Play.initiative.combatants.size() == 1, "a state without a copy loads")
	check(FileAccess.file_exists(_path("state.json" + Store.LAST_GOOD)), "the load makes the last good copy")
	check(not _noticed(), "no notice for a good state")
	Play.stop()
	for broken: String in ["", "{\"map\": [1, 2", "null"]:
		_fog()
		_raw(_path("state.json"), broken)
		_start()
		check(Play.initiative.combatants.size() == 1 and int(Play.initiative.combatants[0]["hp"]) == 7, "initiative and HP come from the last good state (%s)" % broken)
		check(FileAccess.file_exists(_path("fog.png")) and FileAccess.file_exists(_path("fog.up.png")), "the explored fog stays (%s)" % broken)
		check(_noticed(), "the GM is told (%s)" % broken)
		check(not _files("state.json.corrupt").is_empty(), "the damaged file is kept (%s)" % broken)
		check(Play.has_unsaved_changes(), "the restored state is saved again (%s)" % broken)
		Play.stop()
		check(Store.read_json(_path("state.json")) is Dictionary, "state.json is good again (%s)" % broken)


func _no_copy() -> void:
	_fog()
	DirAccess.remove_absolute(_path("state.json" + Store.LAST_GOOD))
	_raw(_path("state.json"), "{\"cut")
	_start()
	check(Play.initiative.combatants.is_empty() and Play.has_map(), "without a copy the scene starts fresh")
	check(_files("fog.png.corrupt").size() == 1 and _files("fog.up.png.corrupt").size() == 1, "the fog is moved aside, not deleted: %s" % str(_files("fog")))
	check(not FileAccess.file_exists(_path("fog.png")), "the old fog is not used for the fresh start")
	check(_noticed(), "the GM is told about the fresh start")
	Play.stop()


func _missing() -> void:
	_fog()
	DirAccess.remove_absolute(_path("state.json"))
	_start()
	check(not FileAccess.file_exists(_path("fog.up.png")) and not _noticed(), "a missing state.json still is a normal first start")
	Play.stop()


func _reset() -> void:
	_start()
	_add_orc()
	Play.save_now()
	Play.reset_scene()
	check(not FileAccess.file_exists(_path("state.json" + Store.LAST_GOOD)), "reset forgets the last good state too")
	Play.stop()


func _failed_save() -> void:
	_start()
	Play.save_now()
	check(not Play.has_unsaved_changes(), "saved")
	DirAccess.make_dir_absolute(_path("state.json.tmp"))   # blocks the write
	Play.mark_dirty()
	Play.save_now()
	check(Play.has_unsaved_changes(), "a failed save_now stays dirty")
	Play._autosave()
	check(Play.has_unsaved_changes() and not Play._save_timer.is_stopped(), "a failed autosave stays dirty and is tried again")
	DirAccess.remove_absolute(_path("state.json.tmp"))
	_add_orc()
	Play._autosave()
	check(not Play.has_unsaved_changes() and Store.pending_writes() == 0, "saved once the file can be written")
	check(FileAccess.get_file_as_string(_path("state.json")).contains("Orc"), "with the newest content")
	Play.stop()


func _max_delay() -> void:
	_start()
	Play.save_now()
	Play.mark_dirty()
	Play._save_timer.start(0.7)
	Play.mark_dirty()
	check(Play._save_timer.time_left > 1.0, "a new change postpones the save")
	Play._dirty_since -= 4000
	Play._save_timer.start(0.7)
	Play.mark_dirty()
	check(Play._save_timer.time_left <= 0.7, "but not beyond 5 s after the first change")
	Play.stop()


func _keep_overlay() -> void:
	_start()
	var ov := {"base_id": "a", "levels": {"main": {"changed": {"object": {"x": {"pos": [1, 2]}}}}}}
	check(MapOverlay.save_file(_dir, ov), "the overlay is written")
	Play.items.map_over = {"torch1": {"kind": "object", "visible": false}}
	var before := FileAccess.get_file_as_string(_path("map_overlay.json"))
	DirAccess.make_dir_absolute(_path("map_overlay.json.tmp"))
	var ov2 := ov.duplicate(true)
	ov2["base_id"] = "b"
	check(not PlaySceneKeep._forward({"dir": _dir, "after": ov2}), "a failed overlay write is no success")
	check(Play.items.map_over.has("torch1"), "Keep clears nothing when the overlay was not written")
	DirAccess.remove_absolute(_path("map_overlay.json.tmp"))
	Store.retry_pending()
	check(FileAccess.get_file_as_string(_path("map_overlay.json")) == before, "and does not appear later")
	Play.stop()
	DirAccess.remove_absolute(_path("map_overlay.json"))


func _journal() -> void:
	var sid := str(_scene["session_id"])
	SessionLog.flush()
	SessionLog._mark(sid)
	SessionLog._save_timer.start(0.4)
	SessionLog._save_timer.wait_time = 1.5
	SessionLog._mark(sid)
	check(SessionLog._save_timer.time_left <= 0.4, "a new log event does not postpone the save")
	SessionLog.flush()


func _calendar() -> void:
	var cid := str(_scene["campaign_id"])
	CampaignCalendar.get_state(cid)
	check(CampaignCalendar.save(cid), "calendar saved")
	var p := CampaignCalendar.path(cid)
	DirAccess.make_dir_absolute(p + ".tmp")
	check(not CampaignCalendar.save(cid), "a failed calendar save says so")
	DirAccess.remove_absolute(p + ".tmp")
	check(CampaignCalendar.save(cid) and Store.pending_writes() == 0, "calendar saved again")


func _remote_media() -> void:
	var m := RemoteMedia.new()
	add_child(m)
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.save_png(_path("pic.png"))
	var got := [0]
	var n := Store.pending_tasks()
	m.get_file_image(_path("pic.png"), 32, func(b: PackedByteArray, _mime: String) -> void: got[0] = b.size())
	check(Store.pending_tasks() == n + 1, "phone pictures are tasks that are waited for")
	for i in 120:
		if int(got[0]) > 0:
			break
		await get_tree().process_frame
	check(int(got[0]) > 0, "and still arrive")
	m.queue_free()
