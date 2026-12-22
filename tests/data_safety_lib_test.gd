extends Node
## Packages 1 and 2 (December 2026), library / settings / packages: imports across a workspace switch and quitting, closing
## previews without waiting, backup and package ZIPs, failed saves, no workspace switch during a sync.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/data_safety_lib_test.gd

const SETTINGS := preload("res://app/views/settings_view.gd")

## Stands in for the settings page as the receiver of the backup result.
class Page extends RefCounted:
	var got: Array = []
	func _backup_done(target: String, err: int, count: int, skipped: PackedStringArray) -> void:
		got = [target, err, count, skipped]

var failures := 0
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func until(cond: Callable, ms: int = 15000) -> bool:
	var t0 := Time.get_ticks_msec()
	while not cond.call():
		if Time.get_ticks_msec() - t0 > ms:
			return false
		await get_tree().process_frame
	return true


func run() -> void:
	await Library.wait_idle()
	_dir = App.workspace.trim_suffix("/") + "-safety"
	Store.ensure_dir(_dir)
	await _switch_during_import()
	_rest_on_quit()
	await _close_preview()
	await _quit_preview()
	await _drop_folder()
	await _backup()
	_packs()
	_failed_saves()
	_align_failed()
	_sync_blocks()
	Store.remove_recursive(_dir)


func _chmod(mode: String, path: String) -> void:
	OS.execute("chmod", [mode, path])


func _picture(path: String, c: Color, size: int = 32) -> String:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	img.fill(c)
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


## [files on disk, files named in the index] of a collection.
func _count(root: String, col: String) -> Array:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(root.path_join(col).path_join("collection.json")))
	var named := {}
	for it: Dictionary in (data as Dictionary).get("items", []) if data is Dictionary else []:
		if not str(it.get("file", "")).is_empty():
			named[str(it["file"])] = true
	return [Store.walk(root.path_join(col).path_join("files")).size(), named.size()]


func _switch_during_import() -> void:
	var src := _dir.path_join("many")
	for i in 400:
		_picture(src.path_join("p%03d.png" % i), Color8(i % 256, i / 256, 7))
	var home := App.workspace
	var root := str(Library.get("_root"))
	Library.import_paths(PackedStringArray([src]), {"silent": true})
	await until(func() -> bool: return Store.walk(root.path_join("local/files")).size() > 80)
	check(bool(Library.get("_job_active")), "the import still runs at the switch")
	App.set_workspace(_dir.path_join("other"))
	Library.import_paths(PackedStringArray([_picture(_dir.path_join("one.png"), Color.RED)]), {"silent": true})
	check(await until(func() -> bool: return not Library.is_busy()), "library-2: imports go on after a workspace switch")
	check(Library.query({"kind": "image", "collection": "local"}).size() == 1, "the new workspace has its one picture")
	Library.call("_join_tasks", true)
	var n := _count(root, "local")
	check(n[0] > 80 and n[0] < 400 and n[0] == n[1], "library-9: every copied file is in the old index (%s)" % str(n))
	App.set_workspace(home)
	check(await until(func() -> bool: return not Library.is_busy()), "back again")
	check(Library.query({"kind": "image", "collection": "local"}).size() == n[1], "they are there on return")


## What _exit_tree does with the files an import copied last (the deferred hand-over no longer runs then).
func _rest_on_quit() -> void:
	var ctx: LibImport.Ctx = Library.call("_make_ctx", {}, false)
	LibImport.import_path(ctx, _picture(_dir.path_join("late1.png"), Color.BLUE))
	ctx.flush()
	LibImport.import_path(ctx, _picture(_dir.path_join("late2.png"), Color.GREEN))
	check(ctx.item_ids.size() == 2 and not Library.has_item(ctx.item_ids[0]), "copied, not entered yet")
	Library.call("_take_rest", ctx)
	Library.flush()
	check(Library.has_item(ctx.item_ids[0]) and Library.has_item(ctx.item_ids[1]), "library-9: both are entered on quit")
	var n := _count(str(Library.get("_root")), "local")
	check(n[0] == n[1], "…and saved (%s)" % str(n))
	check((ctx.take()[0] as Array).is_empty(), "each item is handed out once")


func _close_preview() -> void:
	var big := _dir.path_join("big.png")
	_picture(big, Color.GRAY, 6000)
	var p := LibImportPanel.new()
	p.setup(PackedStringArray([big]), {})
	add_child(p)
	var mark: Dictionary = (p.get("_scans") as Array)[0]
	p.free()
	check(not bool(mark["done"]), "library-6: closing the import preview does not wait for the picture")
	check(await until(func() -> bool: return bool(mark["done"])), "the worker ends by itself")
	Store.join_tasks()
	var d := LibAlignDialog.new()
	d.path = big
	d.call("_load")
	check(Store.pending_tasks() == 1, "the picture is read by a tracked task")
	d.free()
	Store.join_tasks()
	await get_tree().process_frame


## Quitting with an open preview: the map editor joins the map tasks first, and the preview stops at its next picture.
func _quit_preview() -> void:
	var list := PackedStringArray()
	for i in 12:
		list.append(_picture(_dir.path_join("q/p%d.png" % i), Color.GRAY, 3000))
	var p := LibImportPanel.new()
	p.setup(list, {})
	add_child(p)
	MapTasks.join_all()
	var mark: Dictionary = (p.get("_scans") as Array)[0]
	check(not bool(mark["done"]), "library-6: the editor does not wait for the preview")
	Store.set_quitting()
	Store.join_tasks()
	Store.set_quitting(false)
	await get_tree().process_frame
	var read := (p.get("_rows") as Array).filter(func(r: Dictionary) -> bool: return bool(r.get("thumb", false))).size()
	check(bool(mark["done"]) and read < 6, "quitting stops the preview (%d of 12 read)" % read)
	p.free()


func _drop_folder() -> void:
	var got := {}
	LibDrop.collect_async(PackedStringArray([_dir.path_join("many")]), func(c: Dictionary) -> void: got["c"] = c)
	check(got.is_empty() and Store.pending_tasks() > 0, "leaks-1: the folder walk is a task that quitting waits for")
	check(await until(func() -> bool: return got.has("c")) and int(got["c"]["folders"]) == 1, "…and answers")


func _backup() -> void:
	var src := _dir.path_join("ws")
	Store.write_text(src.path_join("notes/a.md"), "a", false)
	Store.write_text(src.path_join("notes/secret.md"), "b", false)
	Store.write_text(src.path_join("cache/c.txt"), "c", false)
	_chmod("000", src.path_join("notes/secret.md"))
	var target := _dir.path_join("backup.zip")
	var page := Page.new()
	SETTINGS._zip_workspace(src, target, page)
	await get_tree().process_frame
	check(page.got.size() == 4 and page.got[1] == OK and page.got[2] == 1 and page.got[3] == PackedStringArray(["notes/secret.md"]), "shell-2: an unreadable file is named (%s)" % str(page.got))
	var old := FileAccess.get_file_as_bytes(target)
	Store.set_quitting()
	SETTINGS._zip_workspace(src, target, page)
	Store.set_quitting(false)
	await get_tree().process_frame
	check(page.got[1] != OK and FileAccess.get_file_as_bytes(target) == old and not FileAccess.file_exists(target + ".tmp"), "leaks-5: quitting cancels, the old backup stays")
	_chmod("644", src.path_join("notes/secret.md"))


func _packs() -> void:
	var path := _dir.path_join("p.timp")
	var manifest := {"format": DmcPack.FORMAT, "format_version": 1, "entries": []}
	check(DmcPack.write(path, manifest, {"npcs/a.json": "{}"}).is_empty() and bool(DmcPack.read(path)["ok"]), "a package is written")
	var old := FileAccess.get_file_as_bytes(path)
	check(not DmcPack.write(path, manifest, {"manifest.json": "x"}).is_empty() and FileAccess.get_file_as_bytes(path) == old, "a failed export is reported and keeps the old file")
	var design := AppLooks.dir().path_join("safety")
	Store.write_text(design.path_join("design.json"), "{}", false)
	Store.write_text(design.path_join("x.svg"), "<svg/>", false)
	var zip := _dir.path_join("d.zip")
	check(DesignFolder.pack("folder:safety", zip).is_empty() and FileAccess.file_exists(zip), "a design is packed")
	_chmod("000", design.path_join("x.svg"))
	var zip2 := _dir.path_join("d2.zip")
	check(not DesignFolder.pack("folder:safety", zip2).is_empty() and not FileAccess.file_exists(zip2), "a design with an unreadable file is not packed")
	_chmod("644", design.path_join("x.svg"))
	Store.remove_recursive(design)


func _failed_saves() -> void:
	var it := Library.create_item("creature", "Safe", {})
	var id := str(it["id"])
	var doc := Library.load_doc(id)
	check(Library.save_doc(id, doc), "save_doc: true when written")
	var docs := Library.doc_path(id).get_base_dir()
	_chmod("555", docs)
	doc["notes"] = "new"
	check(not Library.save_doc(id, doc), "gap-2: save_doc tells that nothing was written")
	check(str(Library.load_doc(id)["notes"]) == "new", "…and the content is kept")
	_chmod("755", docs)
	check(Store.retry_pending() == 0 and FileAccess.get_file_as_string(Library.doc_path(id)).contains("new"), "…and written later")
	check(not Library.save_doc("no-such-item", doc), "save_doc: no such entry")


## gap-3: a map whose scene file cannot be written is not counted as updated; everything follows once it can be.
func _align_failed() -> void:
	var pic := Library.create_item("image", "Ruins", {"category": "map_image", "meta": {"w": 1000, "h": 800}})
	var pid := str(pic["id"])
	MapFit.store(Library.get_item(pid), MapFit.make("square", Vector2(100, 100), Vector2.ZERO))
	var mid := str(CampaignOps.create_map_from_asset(Library.get_item(pid), "Ruins")["id"])
	var c := Campaigns.create_campaign("Safety")
	var se := Campaigns.create_session(str(c["id"]), "One")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "Night")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	var sdir := Campaigns.scene_dir(sc)
	var cc := MapOverlay.compose(Library.load_doc(mid), sdir, mid)
	var tk := Model.token("Ghost")
	tk["id"] = "ghost"
	tk["pos"] = [350.0, 250.0]
	(cc["doc"]["tokens"] as Array).append(tk)
	MapOverlay.save_file(sdir, MapOverlay.diff(cc["base"], cc["doc"], {"scene_dir": sdir, "base_id": mid}))
	# a fog file that cannot be written stays whole
	var fog := _picture(sdir.path_join("fog.png"), Color.WHITE, 40)
	var was := FileAccess.get_md5(fog)
	_chmod("555", sdir)
	var moved := LibAlignUpdate.resample_fog(fog, Transform2D(0.0, Vector2(8, 8)), Vector2.ZERO, Vector2(400, 400))
	_chmod("755", sdir)
	check(not moved and FileAccess.get_md5(fog) == was, "map-4: the explored fog is not lost")
	check(LibAlignUpdate.resample_fog(fog, Transform2D(0.0, Vector2(8, 8)), Vector2.ZERO, Vector2(400, 400)) and FileAccess.get_md5(fog) != was, "and follows when it can be written")
	DirAccess.remove_absolute(fog)
	var old := LibAlignUpdate.save_held(pid, MapFit.make("square", Vector2(80, 80), Vector2.ZERO))
	var docs := Library.doc_path(mid).get_base_dir()
	_chmod("555", sdir)
	_chmod("555", docs)
	var stats := LibAlignUpdate.apply(pid, old, LibAlignUpdate.pending_users(pid, old))
	_chmod("755", sdir)
	_chmod("755", docs)
	check(int(stats["maps"]) == 0 and str(stats["skipped"]).contains(I18n.t("it could not be saved")), "gap-3: named, not counted (%s)" % str(stats))
	Store.retry_pending()
	check(int(MapGeo.grid_px(Library.load_doc(mid)["grid"])) == 80 and FileAccess.get_file_as_string(Library.doc_path(mid)).length() > 10, "the map follows later")


func _sync_blocks() -> void:
	var page: Control = SETTINGS.new()
	check(not page.call("_workspace_busy"), "sync-3: free without a sync")
	NotesSync.set("_syncing", true)
	check(page.call("_workspace_busy"), "sync-3: no workspace change during a sync")
	NotesSync.set("_syncing", false)
	page.free()
