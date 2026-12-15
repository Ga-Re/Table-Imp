extends Node
## Reviewer (xmod): library <-> map / asset editor / importer data safety.
var failures := 0


func note(msg: String) -> void:
	print("XMOD: " + msg)


func _png(w: int, h: int, c: Color) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return img.save_png_to_buffer()


func run() -> void:
	await Library.wait_idle()

	# ---- E1: composite edited in the asset editor while it is placed on an open map
	var comp := Model.composite("Torch")
	var light := Model.component("light")
	(comp["components"] as Array).append(light)
	var comp_item := Library.create_item("composite", "Torch", {"doc": comp})
	var map := Model.map("M", 2000, 1000)
	var obj := Model.map_object(str(comp_item["id"]))
	obj["pos"] = [500.0, 500.0]
	(map["objects"] as Array).append(obj)
	var view := MapView.new()
	view.size = Vector2(800, 600)
	add_child(view)
	view.set_map(map)
	view.flush_updates()
	var node := view.get_item_node("object", str(obj["id"])) as MapObject
	note("E1 lights of the placed composite before the edit: %d" % node.composite.lights.size())
	var changed := Library.load_doc(str(comp_item["id"]))
	(changed["components"] as Array).append(Model.component("light"))
	(changed["components"] as Array).append(Model.component("light"))
	Library.save_doc(str(comp_item["id"]), changed)          # what the asset editor's save() does
	await get_tree().process_frame
	await get_tree().process_frame
	view.flush_updates()
	node = view.get_item_node("object", str(obj["id"])) as MapObject
	note("E1 lights after Library.save_doc with 3 light components: %d (stale if still 1)" % node.composite.lights.size())
	view.update_item("object", str(obj["id"]))
	view.flush_updates()
	node = view.get_item_node("object", str(obj["id"])) as MapObject
	note("E1 lights after view.update_item(): %d" % node.composite.lights.size())
	view.queue_free()

	# ---- E2: pack manifest can plant meta.wall_end -> deleting the item trashes a path outside the library
	var victim_dir := App.workspace.path_join("victim-outside-library")
	Store.write_text(victim_dir.path_join("precious.txt"), "do not delete")
	var rel_escape := "../../../victim-outside-library"       # collections/<col>/ -> workspace
	var zip_path := App.cache_dir("xmod").path_join("evil.zip")
	var zp := ZIPPacker.new()
	zp.open(zip_path)
	zp.start_file("dmc_package.json")
	zp.write_file(JSON.stringify({"name": "Evil pack", "items": {"a.png": {"meta": {"wall_end": rel_escape}}}}).to_utf8_buffer())
	zp.close_file()
	zp.start_file("a.png")
	zp.write_file(_png(64, 64, Color.RED))
	zp.close_file()
	zp.close()
	var it := Library.import_file(zip_path)
	note("E2 imported item meta.wall_end = %s (collection %s)" % [str((it.get("meta", {}) as Dictionary).get("wall_end", "<none>")), str(it.get("collection", ""))])
	if not it.is_empty():
		note("E2 resolved delete path: %s" % Library.collection_dir(str(it["collection"])).path_join(rel_escape).simplify_path())
		Library.delete_item(str(it["id"]))
	note("E2 victim folder still exists after deleting the item: %s" % DirAccess.dir_exists_absolute(victim_dir))

	# ---- E3: unreadable collection.json -> next save overwrites the whole index
	for i in 5:
		Library.create_item("creature", "Creature %d" % i)
	Library.flush()
	var col_json := Library.collection_dir("local").path_join("collection.json")
	var full := FileAccess.get_file_as_string(col_json)
	var before: int = (JSON.parse_string(full) as Dictionary)["items"].size()
	var fa := FileAccess.open(col_json, FileAccess.WRITE)      # partial cloud sync: truncated file
	fa.store_string(full.substr(0, full.length() / 2))
	fa.close()
	App.workspace_changed.emit()                               # same as an app restart: autoloads reload
	await Library.wait_idle()
	note("E3 items in 'local' before: %d, after reload of the truncated index: %d" % [before, Library.query({"collection": "local"}).size()])
	Library.create_item("creature", "One more")
	Library.flush()
	var after: Variant = JSON.parse_string(FileAccess.get_file_as_string(col_json))
	note("E3 collection.json now holds %d item(s); backup of the damaged file exists: %s" % [(after as Dictionary)["items"].size() if after is Dictionary else -1, str(_has_backup(col_json.get_base_dir()))])

	# ---- E3b: same for players.json
	for i in 3:
		Campaigns.save_player(Model.player("P%d" % i))
	var pj := App.ws("people", "players.json")
	var ptxt := FileAccess.get_file_as_string(pj)
	fa = FileAccess.open(pj, FileAccess.WRITE)
	fa.store_string(ptxt.substr(0, ptxt.length() / 2))
	fa.close()
	Campaigns.reload()
	Campaigns.save_player(Model.player("New"))
	note("E3b players after truncated players.json + one save: %d (were 3)" % (JSON.parse_string(FileAccess.get_file_as_string(pj)) as Array).size())


func _has_backup(dir: String) -> bool:
	for f in DirAccess.get_files_at(dir):
		if f != "collection.json":
			return true
	return false
