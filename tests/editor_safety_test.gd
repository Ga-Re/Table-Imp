extends Node
## Package 1 + 2 (December 2026), map / scene / asset editor: failed writes stay unsaved and are not reported as saved, one
## writer per painted mask, unreadable scene overlays, the scene migration stops, fog undo per level, autosave while
## editing goes on, the test figure while sight is computed.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/editor_safety_test.gd

var failures := 0
var _toasts: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## Writes of `path` fail while a folder stands where the temporary file goes.
func _block(path: String, on: bool = true) -> void:
	if on:
		DirAccess.make_dir_recursive_absolute(path + ".tmp")
	else:
		DirAccess.remove_absolute(path + ".tmp")


func _raw(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(text)
	fa.close()


func _token(id: String) -> Dictionary:
	var t := Model.token(id)
	t["id"] = id
	t["kind"] = "monster"
	t["pos"] = [500.0, 500.0]
	return t


func _map(name: String, tokens: Array = []) -> String:
	var d := Model.map(name, 2000, 1500)
	d["tokens"] = tokens
	return str(Library.create_item("map", name, {"doc": d})["id"])


func run() -> void:
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	App.toast_requested.connect(func(t: String, _k: String) -> void: _toasts.append(t))
	_png()
	_overlay()
	await _map_editor()
	var c := Campaigns.create_campaign("Curse")
	var se := Campaigns.create_session(str(c["id"]), "One")
	_migration(c, se)
	await _scene_editor(c, se)
	await _asset_editor()


func _png() -> void:
	var p := App.ws("market", "mask.png")
	var red := Image.create(4, 4, false, Image.FORMAT_RGB8)
	red.fill(Color.RED)
	var blue := Image.create(4, 4, false, Image.FORMAT_RGB8)
	blue.fill(Color.BLUE)
	var older := MapTasks.png_ticket(p)
	check(MapTasks.save_png(blue, p), "a PNG is written")
	check(MapTasks.write_png(red, p, older), "an older save that ends late is no failure")
	check(Image.load_from_file(p).get_pixel(0, 0) == Color.BLUE, "… and does not replace the newer image")
	_block(p)
	check(not MapTasks.save_png(red, p), "a failed write is reported")
	check(Image.load_from_file(p).get_pixel(0, 0) == Color.BLUE, "… and the old file stays")
	_block(p, false)


func _overlay() -> void:
	var dir := App.ws("market", "scene")
	var p := MapOverlay.path(dir)
	var ov := {"version": 1, "base_id": "m", "shared": {"fog": {"mode": "manual"}}}
	check(MapOverlay.save_file(dir, ov), "an overlay is written")
	var md5 := FileAccess.get_md5(p)
	_block(p)
	check(not MapOverlay.save_file(dir, {"shared": {"fog": {"mode": "both"}}}) and FileAccess.get_md5(p) == md5, "a failed overlay write is reported")
	_block(p, false)
	for text: String in ["", "{\"shared\": {"]:
		_raw(p, text)
		check(MapOverlay.load_file(dir).is_empty() and MapOverlay.unreadable(dir), "an empty or cut-off overlay is unreadable")
		check(not MapOverlay.save_file(dir, ov) and not MapOverlay.save_file(dir, {}), "… it is neither replaced nor removed")
		check(FileAccess.get_file_as_string(p) == text, "… it stays as it is")
	check(MapOverlay.set_aside(dir) and not MapOverlay.unreadable(dir) and MapOverlay.save_file(dir, ov), "set aside: a new overlay can be written")
	check(MapOverlay.load_file(dir).has("shared"), "… and read")


func _map_editor() -> void:
	var mid := _map("Crossing")
	var ed := MapEditorView.new()
	ed.size = Vector2(1600, 900)
	add_child(ed)
	await frames(3)
	ed.open_map(mid)
	await frames(3)
	# the document
	var file := Library.doc_path(mid)
	ed.edit_section("Name", "name", func() -> void: ed.doc["name"] = "Crossing 2")
	_toasts.clear()
	_block(file)
	ed.save_now()
	check(ed.dirty and not _toasts.has(tr("Map saved.")), "a failed map save stays unsaved and is not called saved")
	check(ed._autosave.time_left > 5.0, "… it is tried again")
	_block(file, false)
	ed.save_now()
	check(not ed.dirty and _toasts.has(tr("Map saved.")) and FileAccess.get_file_as_string(file).contains("Crossing 2"), "the next save works")
	# painted terrain
	ed.edit_section("Terrain", "terrain", func() -> void: ed.doc["terrain"]["enabled"] = true)
	ed.view.update_terrain()
	var mask := ed.painted_path("terrain")
	ed.view.terrain.paint(Vector2(500, 500), 1, 2.0)
	ed.mark_paint_dirty("terrain")
	_block(mask)
	ed.save_now()
	check(bool(ed.paint_dirty["terrain"]) and ed.dirty, "a painted mask that was not written stays unsaved")
	ed.save_sync()
	check(bool(ed.paint_dirty["terrain"]) and ed.dirty, "… also after a synchronous save")
	_block(mask, false)
	ed.save_now()
	check(not bool(ed.paint_dirty["terrain"]) and not ed.dirty and FileAccess.file_exists(mask), "… and is written later")
	# the same in the background
	_block(mask)
	ed.view.terrain_save(mask, true, ed._on_paint_saved.bind("terrain", MapLevels.active_id(ed.doc), ed.doc))
	MapTasks.join_all()
	await frames(2)
	check(bool(ed.paint_dirty["terrain"]) and ed.dirty, "a mask that failed in the background is unsaved again")
	_block(mask, false)
	ed.save_now()
	# autosave while editing goes on
	ed.mark_dirty()
	check(ed._autosave.time_left > 1.5, "autosave two seconds after a change")
	ed._unsaved_since = Time.get_ticks_msec() - 24500
	ed.mark_dirty()
	check(ed._autosave.time_left < 0.6, "… but not later than the maximum")
	ed._unsaved_since = Time.get_ticks_msec() - 60000
	await get_tree().create_timer(0.1).timeout
	var left := ed._autosave.time_left
	ed.mark_dirty()
	check(ed._autosave.time_left <= left, "… further changes no longer put it off")
	ed.hist.begin("Drag")
	ed._on_autosave()
	check(ed.dirty and ed.hist.is_open() and not ed._autosave.is_stopped(), "no autosave in the middle of a drag")
	ed.hist.commit()
	await get_tree().create_timer(0.6).timeout
	check(not ed.dirty, "… but right after it")
	# fog undo and levels
	ed.set_tool("fog")
	await frames(2)
	var fog := ed.get_tool("fog")
	var undo_img := EdFogShot.take(Image.create(8, 8, false, Image.FORMAT_RGB8))
	fog.set("_state", undo_img)
	ed.edit_section("Name", "name", func() -> void: ed.doc["name"] = "Crossing 3")
	check(fog.get("_state") == undo_img, "an edit keeps the fog tool's undo image")
	ed.levels.add_level("Cellar", false)
	check(fog.get("_state") == null, "the undo image of another level is dropped")
	ed.queue_free()
	await frames(2)


func _migration(c: Dictionary, se: Dictionary) -> void:
	var mid := _map("Camp", [_token("g1")])
	var scenes: Array = []
	for t: String in ["A", "B"]:
		var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), t)
		sc["map_id"] = mid
		Campaigns.save_scene(sc)
		scenes.append(sc)
	var file := Library.doc_path(mid)
	var md5 := FileAccess.get_md5(file)
	for sc: Dictionary in scenes:
		var p := MapOverlay.path(Campaigns.scene_dir(sc))
		_block(p)
		check(SceneMigration.migrate_map(mid).has("failed"), "an overlay that cannot be written stops the migration")
		_block(p, false)
		check(FileAccess.get_md5(file) == md5, "… the map keeps its tokens")
		for s: Dictionary in scenes:
			check(not FileAccess.file_exists(MapOverlay.path(Campaigns.scene_dir(s))), "… the overlays written before are taken back")
	_raw(MapOverlay.path(Campaigns.scene_dir(scenes[0])), "")
	check(SceneMigration.migrate_map(mid).has("failed") and FileAccess.get_md5(file) == md5, "an unreadable overlay stops it, too")
	DirAccess.remove_absolute(MapOverlay.path(Campaigns.scene_dir(scenes[0])))
	var blocked := App.ws("market", "no-folder")
	_raw(blocked, "x")
	check(SceneMigration.migrate_map(mid, [], {"dir": blocked, "dir_made": true}).has("failed") and FileAccess.get_md5(file) == md5, "without a backup nothing is changed")
	var r := SceneMigration.migrate_map(mid)
	check(int(r["tokens"]) == 1 and int(r["scenes"]) == 2 and not r.has("failed"), "afterwards it works")


func _scene_editor(c: Dictionary, se: Dictionary) -> void:
	var d := Model.map("Mill", 2000, 1500)
	d["environment"]["darkness"] = 0.8
	var mid := str(Library.create_item("map", "Mill", {"doc": d})["id"])
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Mill")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var p := MapOverlay.path(Campaigns.scene_dir(sc))
	var ed := SceneEditorView.new()
	add_child(ed)
	await frames(3)
	ed.open({"scene_id": str(sc["id"])})
	await frames(2)
	ed.add_items("Add", [{"kind": "token", "item": _token("guard")}], false)
	_toasts.clear()
	_block(p)
	ed.save_now(true)
	ed.save_now(true)
	check(ed.dirty and _toasts.count(tr("The scene's changes could not be saved.")) == 1, "a failed scene save stays unsaved and is said once")
	_block(p, false)
	ed.save_now(true)
	check(not ed.dirty and FileAccess.get_file_as_string(p).contains("guard"), "the next save works")
	# damaged while the scene is open: the editor has everything
	_raw(p, "")
	ed.mark_dirty()
	ed.save_now(true)
	check(not ed.dirty and FileAccess.get_file_as_string(p).contains("guard"), "an overlay damaged meanwhile is written again")
	# the test figure while sight is computed in the background
	var task := WorkerThreadPool.add_task(func() -> void: OS.delay_msec(300))
	ed.view.vision._jobs.append({"gen": -1, "id": "none", "key": "", "task": task, "out": {}})
	ed.view._watch_vision()
	ed.set_tool("testfig")
	await frames(3)
	check(SeSight.vision_busy(ed.view), "fixture: sight is being computed")
	await get_tree().create_timer(0.6).timeout
	await frames(2)
	var row := ed.panel.find_child("VisibleFigures", true, false)
	check(not SeSight.vision_busy(ed.view) and row != null, "the test figure does not block the app")
	var busy_text := false
	for l in (row.find_children("*", "Label", true, false) if row != null else []):
		busy_text = busy_text or (l as Label).text == tr("Sight is being computed …")
	check(not busy_text, "… and shows the result afterwards")
	# an unreadable overlay: asks first, nothing is overwritten
	ed.set_tool("select")
	ed.close_map()
	_raw(p, "{\"levels\": ")
	check(not ed.open_scene(str(sc["id"])) and not ed.scene.active(), "a scene with an unreadable overlay is not opened without asking")
	check(FileAccess.get_file_as_string(p) == "{\"levels\": ", "… the file stays")
	ed.queue_free()
	await frames(2)


func _asset_editor() -> void:
	var v: Control = load("res://asset_editor/asset_editor_view.gd").new()
	add_child(v)
	await frames(3)
	var id: String = v.call("new_asset")
	var file := Library.doc_path(id)
	v.call("add_component", "light")
	var session: AssetSession = v.get("session")
	check(session.dirty, "fixture: the asset has changes")
	_block(file)
	v.call("save")
	check(session.dirty, "a failed asset save stays unsaved")
	_block(file, false)
	v.call("save")
	check(not session.dirty, "the next save works")
	v.queue_free()
	await frames(2)
