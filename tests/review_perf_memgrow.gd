extends Node
## Reviewer driver (performance lens): which part of opening a map grows static memory?
## Variants: editor open_map cycles; standalone MapView.set_map cycles with/without background,
## fog, objects.  Args after driver: none.

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func smb() -> float:
	return OS.get_static_memory_usage() / 1048576.0


func rss() -> float:
	var out: Array = []
	OS.execute("ps", ["-o", "rss=", "-p", str(OS.get_process_id())], out)
	return float(str(out[0]).strip_edges()) / 1024.0


func line(label: String) -> void:
	print("MEMG %-44s static=%7.1f MB rss=%7.1f MB objs=%d nodes=%d res=%d" % [label, smb(), rss(), int(Performance.get_monitor(Performance.OBJECT_COUNT)), int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))])


func _png(path: String, w: int, h: int, seed_v: int) -> void:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	img.fill(Color.from_hsv(rng.randf(), 0.5, 0.7))
	for i in 60:
		img.fill_rect(Rect2i(rng.randi_range(0, w - 8), rng.randi_range(0, h - 8), rng.randi_range(4, w / 3), rng.randi_range(4, h / 3)), Color.from_hsv(rng.randf(), 0.5, 0.6))
	img.save_png(path)


func doc_of(name: String, bg: String, obj: String, fog: bool, n_obj: int) -> Dictionary:
	var doc := Model.map(name, 4000, 3000)
	doc["fog"]["enabled"] = fog
	if not bg.is_empty():
		doc["images"].append(Model.map_image(bg))
	for i in n_obj:
		var o := Model.map_object(obj)
		o["pos"] = [(i * 97) % 4000, (i * 53) % 3000]
		doc["objects"].append(o)
	var t := Model.token("PC")
	t["kind"] = "pc"
	t["pos"] = [1800, 1700]
	doc["tokens"].append(t)
	return doc


func cycle_view(label: String, docs: Array, n: int = 10) -> void:
	var view := MapView.new()
	view.size = Vector2(1200, 800)
	add_child(view)
	view.set_map(docs[0]); await _wait(0.8)
	view.set_map(docs[1]); await _wait(0.8)
	var s0 := smb()
	var r0 := rss()
	for i in n:
		view.set_map(docs[i % 2])
		await _wait(0.3)
	await _wait(1.0)
	print("MEMG %-44s static %+8.1f MB  rss %+8.1f MB  over %d set_map()  (%.1f MB/open)" % [label, smb() - s0, rss() - r0, n, (smb() - s0) / n])
	remove_child(view)
	view.queue_free()
	await _wait(0.5)


func run() -> void:
	await Library.wait_idle()
	var tmp := OS.get_environment("DMC_WORKSPACE").path_join("_perf_src")
	DirAccess.make_dir_recursive_absolute(tmp)
	_png(tmp.path_join("o.png"), 256, 256, 1)
	var obj := str(Library.import_file(tmp.path_join("o.png"), {"category": "object"}).get("id", ""))
	var bgs: Array = []
	for i in 2:
		_png(tmp.path_join("bg%d.png" % i), 4096, 3072, 50 + i)
		bgs.append(str(Library.import_file(tmp.path_join("bg%d.png" % i), {"category": "map"}).get("id", "")))
	await Library.wait_idle()
	App.set_continuous("review_memg", true)
	line("start")
	await cycle_view("MapView: no bg, no fog, 0 objects", [doc_of("a", "", obj, false, 0), doc_of("b", "", obj, false, 0)])
	await cycle_view("MapView: no bg, FOG, 0 objects", [doc_of("a", "", obj, true, 0), doc_of("b", "", obj, true, 0)])
	await cycle_view("MapView: no bg, no fog, 200 objects", [doc_of("a", "", obj, false, 200), doc_of("b", "", obj, false, 200)])
	await cycle_view("MapView: BG 4096x3072, no fog, 0 objects", [doc_of("a", bgs[0], obj, false, 0), doc_of("b", bgs[1], obj, false, 0)])
	await cycle_view("MapView: SAME BG both, no fog", [doc_of("a", bgs[0], obj, false, 0), doc_of("b", bgs[0], obj, false, 0)])
	line("after MapView variants")
	# real editor
	var ids: Array = []
	for i in 2:
		ids.append(str(Library.create_item("map", "M%d" % i, {"doc": doc_of("M%d" % i, bgs[i], obj, true, 200)})["id"]))
	App.navigate("map_editor", {"map_id": ids[0]}); await _wait(1.5)
	App.navigate("map_editor", {"map_id": ids[1]}); await _wait(1.5)
	line("editor warmed")
	for i in 10:
		App.navigate("map_editor", {"map_id": ids[i % 2]})
		await _wait(0.4)
		if i % 3 == 2:
			line("editor after %d opens" % (i + 1))
	await _wait(2.0)
	line("editor after 10 opens + 2 s")
	App.navigate("dashboard", {})
	await _wait(3.0)
	line("dashboard 3 s later")
	App.set_continuous("review_memg", false)
