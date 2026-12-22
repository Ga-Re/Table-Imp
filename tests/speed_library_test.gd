extends Node
## Speed packages 3-5, library and packages: packages read without unpacking their pictures, import over several frames (same
## result as at once), what is there already, handouts, thumbnail order, trash on a worker, thumbnail folder, tag chips, build
## dialog.   tools/godot.sh -s res://tools/test.gd -- res://tests/speed_library_test.gd

var failures := 0
var _dir := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s: %s instead of %s" % [msg, str(a), str(b)])


func _until(cond: Callable, sec: float = 15.0) -> bool:
	var end := Time.get_ticks_msec() + int(sec * 1000.0)
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return cond.call()


func _png(name: String, seed_: int, size: int = 64) -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var b := PackedByteArray()
	b.resize(size * size * 3)
	for i in range(0, b.size() - 4, 4):
		b.encode_u32(i, rng.randi())
	var p := _dir.path_join(name + ".png")
	Image.create_from_data(size, size, false, Image.FORMAT_RGB8, b).save_png(p)
	return p


func run() -> void:
	await Library.wait_idle()
	_dir = App.workspace + "-files"
	DirAccess.make_dir_recursive_absolute(_dir)
	await _packages()
	await _handouts()
	await _thumb_order()
	await _trash()
	_prune()
	_tags()


# ---------------------------------------------------------------- packages

func _packages() -> void:
	var home := App.workspace
	var w := str(Wiki.create_world("Source")["id"])
	var picks: Array = []
	for i in 30:
		picks.append(["pages", str(Wiki.create_page(w, "page", "Page %d" % i, "Text %d" % i)["id"])])
	for i in 6:
		var a := Library.import_file(_png("tok%d" % i, i, 900), {"category": "token"})
		var c := Model.creature("Beast %d" % i)
		c["token_asset"] = a["id"]
		picks.append(["monsters", str(Library.create_item("creature", str(c["name"]), {"doc": c})["id"])])
	picks.append(["roll_tables", str(GenTables.create("Weather", [{"from": 1, "to": 1, "text": "Rain"}])["id"])])
	var built := Packages.build(_dir.path_join("big.timp"), {"title": "Big", "cover": _png("cover", 99)}, picks)
	check(bool(built["ok"]), "package built")
	var path := str(built["path"])
	# ---- reading: the same as the whole package in memory
	var all := DmcPack.read(path)
	var pre := Packages.inspect(path)
	var files: DmcPack.Files = pre["files"]
	eq(files.names().size(), (all["files"] as Dictionary).size(), "same files")
	for rel: String in all["files"]:
		check(files.has_file(rel) and files.bytes(rel) == all["files"][rel], "same content: " + rel)
	check(not files.has_file("media/none.png") and files.bytes("media/none.png").is_empty() and files.failed.is_empty(), "a file that is not there is no failure")
	var later: Dictionary = await Packages.inspect_async(path)
	eq(str(later["entries"]), str(pre["entries"]), "read on a worker: the same entries")
	# ---- import at once and over frames: the same
	var got: Array = []
	for how: String in ["at once", "frames"]:
		App.set_workspace(home + "-" + how.left(2))
		await Library.wait_idle()
		var tw := str(Wiki.create_world("Target")["id"])
		var p := Packages.inspect(path)
		check((p["entries"] as Array).all(func(e: Dictionary) -> bool: return str(e["existing"]).is_empty()), "%s: nothing there yet" % how)
		var r: Dictionary
		if how == "at once":
			r = Packages.install(p, {"world_id": tw})
		else:
			var longest := [0, Time.get_ticks_usec()]
			var tick := func() -> void:
				longest[0] = maxi(longest[0], Time.get_ticks_usec() - int(longest[1]))
				longest[1] = Time.get_ticks_usec()
			get_tree().process_frame.connect(tick)
			var job := Packages.install_job(p, {"world_id": tw})
			var steps := job.steps.size()
			r = await PkgProgress.run(self, "Import", "…", job)
			get_tree().process_frame.disconnect(tick)
			eq(steps, picks.size(), "one step per entry")
			check(job.finished and job.steps.is_empty() and not PkgProgress._busy, "the job is done and lets go of the package")
			print("  import over frames: longest frame %.0f ms" % (int(longest[0]) / 1000.0))
		eq([r["ok"], r["made"], r["skipped"], r["failed"]], [true, picks.size(), 0, 0], how)
		var titles := Wiki.pages(tw).map(func(n: Dictionary) -> String: return str(n["title"]))
		titles.sort()
		var toks := 0
		for it: Dictionary in Library.query({"kind": "creature"}):
			var tid := str(Library.load_doc(str(it["id"])).get("token_asset", ""))
			toks += int(not tid.is_empty() and FileAccess.file_exists(Library.file_path(tid)))
		var rec := Packages.installed_of(str(p["manifest"]["id"]))
		var hashes := (rec["entries"] as Array).map(func(x: Dictionary) -> String: return "%s %s" % [x["entry"], x["hash_pkg"]])
		check((rec["entries"] as Array).all(func(x: Dictionary) -> bool: return not str(x["hash_local"]).is_empty()), "%s: every row has its local hash" % how)
		got.append([titles, toks, hashes])
		# ---- what is there already: every entry by its own local id
		var again := Packages.inspect(path)
		var local := {}
		for x: Dictionary in rec["entries"]:
			local["%s|%s" % [x["area"], x["entry"]]] = str(x["local"])
		for e: Dictionary in again["entries"]:
			eq(str(e["existing"]), local["%s|%s" % [e["area"], e["id"]]], "%s: already there: %s" % [how, e["title"]])
			eq(str(e["existing"]), PkgAreas.existing(str(e["area"]), str(p["manifest"]["id"]), str(e["id"])), "existing() says the same")
		check(PkgUpdate.plan(again).all(func(x: Dictionary) -> bool: return str(x["status"]) == "same"), "%s: nothing to update" % how)
	eq(str(got[0]), str(got[1]), "both ways give the same")
	# ---- recording a part again keeps the others, once each
	var pre2 := Packages.inspect(path)
	var rows: Array = (Packages.installed_of(str(pre2["manifest"]["id"]))["entries"] as Array).slice(3, 6).duplicate(true)
	Packages.record(pre2, rows + rows.duplicate(true), [str(rows[0]["entry"])])
	eq((Packages.installed_of(str(pre2["manifest"]["id"]))["entries"] as Array).size(), picks.size() - 1, "record: replaced, not doubled; one dropped")
	# ---- quitting in the middle: what was made is recorded
	App.set_workspace(home + "-stop")
	await Library.wait_idle()
	var sp := Packages.inspect(path)
	var sj := Packages.install_job(sp, {"world_id": str(Wiki.create_world("Stop")["id"])})
	for i in 5:
		sj.step()
	sj.stop()
	sj.stop()
	eq((Packages.installed_of(str(sp["manifest"]["id"]))["entries"] as Array).size(), 5, "stopped: five entries are known")
	eq((Packages.inspect(path)["entries"] as Array).filter(func(e: Dictionary) -> bool: return not str(e["existing"]).is_empty()).size(), 5, "… and there")
	# ---- the package file goes away or is damaged while the preview is open
	var copy := _dir.path_join("copy.timp")
	DirAccess.copy_absolute(path, copy)
	var cp := Packages.inspect(copy)
	var fa := FileAccess.open(copy, FileAccess.READ_WRITE)
	fa.store_buffer(PackedByteArray([0, 0, 0, 0]))
	fa.resize(4)
	fa.close()
	var cf: DmcPack.Files = cp["files"]
	var media := Array(cf.names()).filter(func(n: String) -> bool: return n.begins_with("media/"))
	check(not media.is_empty() and not cf.has_file(str(media[0])) and cf.failed.size() == 1, "a file that can no longer be read is noted")
	# ---- the dialogs
	App.set_workspace(home + "-dlg")
	await Library.wait_idle()
	PkgImportDialog.open(self, path)
	var find := func() -> AcceptDialog:
		for n: Node in get_tree().root.get_children():
			if n is AcceptDialog and not n.is_queued_for_deletion() and not n.find_children("*", "PkgImportDialog", true, false).is_empty():
				return n
		return null
	check(await _until(func() -> bool: return find.call() != null), "the preview of a big package opens")
	var dlg: AcceptDialog = find.call()
	if dlg != null:
		dlg.get_ok_button().pressed.emit()
		check(await _until(func() -> bool: return not Packages.installed().is_empty() and not PkgProgress._busy), "Import works")
		eq((Packages.installed()[0]["entries"] as Array).size(), picks.size(), "Import makes everything")
	await get_tree().process_frame
	await get_tree().process_frame
	check(get_tree().root.find_children("*", "LibBusy", true, false).is_empty(), "no progress window is left")
	# ---- build dialog: search hides rows, the area tick takes only the visible ones, ticks stay
	var bd := PkgBuildDialog.new()
	add_child(bd)
	bd._fill()
	bd._search.text = "beast"
	bd._filter()
	var seen := {}
	var g := bd._tree.get_root().get_first_child()
	while g != null:
		if g.visible:
			seen[str(g.get_metadata(0))] = g
		g = g.get_next()
	eq(seen.keys(), ["area:monsters"], "only the area with hits")
	check(str((seen["area:monsters"] as TreeItem).get_text(0)).ends_with("(6)"), "counted")
	bd._search.text = "beast 3"
	bd._filter()
	var mg: TreeItem = seen["area:monsters"]
	mg.set_checked(0, true)
	bd._tick(mg)
	eq(bd.picks().size(), 1, "the area tick takes only what is shown")
	bd._search.text = ""
	bd._filter()
	check(not mg.is_checked(0) and not mg.collapsed, "the whole area: not all ticked, open because one is")
	eq(bd.picks().size(), 1, "the tick stays")
	bd.queue_free()
	App.set_workspace(home)
	await Library.wait_idle()


# ---------------------------------------------------------------- handouts

func _handouts() -> void:
	var c := Campaigns.create_campaign("Handouts")
	var s := Campaigns.create_session(str(c["id"]), "One")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Scene")
	var paths := PackedStringArray()
	for i in 12:
		paths.append(_png("hand%02d" % i, 1000 + i, 700))
	paths.insert(5, _dir.path_join("missing.png"))
	var view := CampaignView.new()
	add_child(view)
	await get_tree().process_frame
	# the page is gone before the import ends: everything still arrives, in order
	SceneDetailPanel._import_handout_files(paths, sc, view, weakref(RefCounted.new()))
	check(await _until(func() -> bool: return (sc["handouts"] as Array).size() == 12), "all pictures become handouts")
	eq((sc["handouts"] as Array).map(func(h: Dictionary) -> String: return Library.file_path(str(h["asset_id"])).get_file().left(6)), range(12).map(func(i: int) -> String: return "hand%02d" % i), "in order")
	await get_tree().process_frame
	var saved: Dictionary = Store.read_json(Campaigns.scene_dir(sc).path_join("scene.json"), {})
	eq((saved["handouts"] as Array).size(), 12, "saved")
	# the view itself is freed between two slices (design or language switch)
	var freed := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Freed")
	var view2 := CampaignView.new()
	add_child(view2)
	var many := PackedStringArray()
	for i in 24:
		many.append(_png("free%02d" % i, 3000 + i, 1000))
	SceneDetailPanel._import_handout_files(many, freed, view2, weakref(RefCounted.new()))
	check((freed["handouts"] as Array).size() < 24, "freed between two slices")
	view2.free()
	check(await _until(func() -> bool: return (freed["handouts"] as Array).size() == 24), "a freed view: all pictures arrive")
	await get_tree().process_frame
	eq((Store.read_json(Campaigns.scene_dir(freed).path_join("scene.json"), {})["handouts"] as Array).size(), 24, "…and are saved")
	# a progress window whose owner is gone
	var owner := Node.new()
	owner.free()
	LibBusy.open(owner, "T", "x").close()
	# deleted meanwhile: it does not come back
	var gone := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Gone")
	var more := PackedStringArray()
	for i in 12:
		more.append(_png("more%02d" % i, 2000 + i, 900))
	SceneDetailPanel._import_handout_files(more, gone, view, weakref(RefCounted.new()))
	var midway := (gone["handouts"] as Array).size() < 12
	Campaigns.delete_scene(gone)
	for i in 30:
		await get_tree().process_frame
	check(not midway or Campaigns.find_scene(str(gone["id"])).is_empty(), "a deleted scene stays deleted")
	view.queue_free()


# ---------------------------------------------------------------- thumbnails

func _thumb_order() -> void:
	await _until(func() -> bool: return int(Library._thumb_running) == 0 and Library._thumb_jobs.is_empty())
	var ids: Array = []
	for i in 12:
		ids.append(str(Library.import_file(_png("th%02d" % i, 3000 + i, 200))["id"]))
	Library._thumb_running = Library._THUMB_WORKERS            # nothing starts: the order is looked at
	var calls := {}
	var ask := func(from: int, to: int) -> void:
		for i in range(from, to):
			Library.request_thumbnail(ids[i], func(_t: Variant) -> void: calls[i] = int(calls.get(i, 0)) + 1)
	ask.call(0, 4)
	await get_tree().process_frame
	ask.call(4, 10)
	await get_tree().process_frame
	ask.call(10, 12)
	ask.call(1, 2)                                            # asked again: moves up
	eq(Library._thumb_jobs.size(), 12, "each waits once")
	var order: Array = []
	for i in 3:
		order.append(Library._thumb_take())
	eq(order.map(func(j: Dictionary) -> int: return _index_of(ids, j)), [10, 11, 1], "the newest frame first, in the order of the calls")
	eq(_index_of(ids, Library._thumb_drop()), 3, "too many: the last of the oldest goes")
	var rest: Array = []
	while not Library._thumb_jobs.is_empty():
		rest.append(Library._thumb_take())
	eq(rest.map(func(j: Dictionary) -> int: return _index_of(ids, j)), [4, 5, 6, 7, 8, 9, 0, 2], "then the older ones")
	check(Library._thumb_take().is_empty() and Library._thumb_queue.is_empty(), "empty")
	for j: Dictionary in order + rest:
		j.erase("at")
		Library._thumb_enqueue(j)
	Library._thumb_running = 0
	Library._thumb_pump()
	check(await _until(func() -> bool: return calls.size() == 11), "every waiting request is answered (%d)" % calls.size())
	eq(int(calls.get(1, 0)), 2, "both callers of the same picture")
	Library._thumb_wait.clear()


func _index_of(ids: Array, job: Dictionary) -> int:
	for i in ids.size():
		if Library._thumb_key(Library.get_item(ids[i]), 128) == str(job.get("key", "")):
			return i
	return -1


func _prune() -> void:
	var dir := _dir.path_join("thumbs/ab")
	DirAccess.make_dir_recursive_absolute(dir)
	for i in 10:
		var b := PackedByteArray()
		b.resize(1000)
		FileAccess.open(dir.path_join("%d.webp" % i), FileAccess.WRITE).store_buffer(b)
	Library._prune_thumbs(_dir.path_join("thumbs"), 10000, 5000)
	eq(DirAccess.get_files_at(dir).size(), 10, "below the limit nothing goes")
	Library._prune_thumbs(_dir.path_join("thumbs"), 9999, 5000)
	eq(DirAccess.get_files_at(dir).size(), 5, "above it the folder shrinks")


# ---------------------------------------------------------------- trash

func _trash() -> void:
	Library._trash_on_worker = true
	var ids: Array = []
	var files: Array = []
	for i in 12:
		var it := Library.import_file(_png("del%02d" % i, 4000 + i))
		ids.append(str(it["id"]))
		files.append(Library.file_path(str(it["id"])))
	var twin := Library.duplicate_item(ids[0])               # shares the file of the first
	Library.delete_items(ids)
	check(ids.all(func(id: String) -> bool: return not Library.has_item(id)), "the entries are gone at once")
	var back := Library.import_file(_dir.path_join("del05.png"))   # the same picture again while its old file is being deleted
	check(await _until(func() -> bool: return files.slice(1).all(func(f: String) -> bool: return not FileAccess.file_exists(f) or f == Library.file_path(str(back["id"])))), "the files follow")
	check(FileAccess.file_exists(files[0]) and Library.has_item(str(twin["id"])), "a shared file stays")
	await get_tree().process_frame
	check(FileAccess.file_exists(Library.file_path(str(back["id"]))), "a picture imported again keeps its file")
	# a collection deleted right after its files: nothing of it is taken later
	var many: Array = []
	for i in 12:
		many.append(str(Library.import_file(_png("col%02d" % i, 5000 + i))["id"]))
	Library.delete_items(many)
	Library.delete_collection("local")
	var fresh := Library.import_file(_dir.path_join("col03.png"))
	for i in 20:
		await get_tree().process_frame
	check(FileAccess.file_exists(Library.file_path(str(fresh["id"]))), "a new file in the emptied collection stays")
	Library._trash_on_worker = false


# ---------------------------------------------------------------- tags

func _tags() -> void:
	var ed := LibTagEditor.new()
	add_child(ed)
	var tags: Array = []
	var weights := {}
	for i in 300:
		tags.append("tag%03d" % i)
		weights[tags[i]] = i
	ed.set_tags(tags, {}, weights)
	eq(ed.get_tags().size(), 300, "all tags are known")
	eq(ed._chips.get_child_count(), LibTagEditor.CHIPS_MAX + 1, "40 and the button")
	check((ed._chips.get_child(0) as Button).text.begins_with("tag260"), "the most frequent ones, in their order")
	var added := [0]
	ed.tag_added.connect(func(_t: String) -> void: added[0] += 1)
	ed._add("TAG001")
	eq([added[0], ed.get_tags().size()], [0, 300], "a hidden tag is not added twice")
	ed._add("brand new")
	eq([added[0], ed.get_tags().size()], [1, 301], "a new one is")
	check(ed._chips.get_children().any(func(b: Node) -> bool: return (b as Button).text.begins_with("brand new")), "… and is shown")
	ed.set_tags(tags.slice(0, 45))
	eq(ed._chips.get_children().filter(func(b: Node) -> bool: return not b.is_queued_for_deletion()).size(), 45, "a few more than 40 are simply shown")
	ed.queue_free()
