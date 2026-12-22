extends Node
## Smooth wiki (December 2026): opening entries leaves no nodes behind, the link words are kept and follow the world, the
## slow-reaction log writes only in developer mode.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_smooth_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	var cid := str(Campaigns.create_campaign("Smooth")["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	# ---- no nodes left behind
	var pages: Array = []
	for k: String in ["note", "location", "faction", "npc", "pc", "quest"]:
		pages.append(Wiki.new_entry(wid, k, "Entry " + k, cid if k == "pc" else ""))
	var page := WikiPage.new()
	add_child(page)
	for edit: bool in [false, true]:
		page.show_page(pages[0], "", cid, edit)
		for p: Dictionary in pages:                # warm: what is made once and kept
			page.show_page(p, "", cid, edit)
		await _frames(3)
		var before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
		for i in 3:
			for p: Dictionary in pages:
				page.show_page(p, "", cid, edit)
				await _frames(2)
		var left := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) - before
		check(left <= 0, "opening entries leaves no nodes behind (edit %s: %d)" % [edit, left])
	page.queue_free()
	# ---- link words: kept, and new after a change of the world
	var first := LinkWords.all(wid)
	check(is_same(first, LinkWords.all(wid)), "the link words are kept")
	WikiTpl.create(wid, "Luftschiff")
	check(not is_same(first, LinkWords.all(wid)), "a new template renews the link words")
	var rows := AppLinks.search("entry", cid, 40)
	check(rows.any(func(r: Dictionary) -> bool: return str(r["title"]) == "Entry faction" and str(r["icon"]) == str(WikiTpl.get_tpl(wid, "faction")["icon"])), "the search finds an entry with its icon")
	# ---- an installed language package (close to 1 MB) is read once, not for every heading and every "/"
	var big := {}
	for i in 9000:
		big["Smooth key %d" % i] = "Ein übersetzter Text mit etwas Länge, Nummer %d" % i
	check(LanguagePacks.install_data({"lang": "xx", "name": "Testisch", "version": "1", "modules": {"app": big}}).is_empty(), "a large language package")
	I18n.languages()
	var lt := Time.get_ticks_usec()
	for i in 200:
		I18n.languages()
	check(Time.get_ticks_usec() - lt < 200000, "200 questions for the languages take %d ms" % ((Time.get_ticks_usec() - lt) / 1000.0))
	LanguagePacks.remove("xx")
	check(not I18n.available("xx"), "a removed package is gone at once")
	# ---- the start screen lets go of its large map while another view is open
	var map := StartMap.new()
	add_child(map)
	map._layers.append(map._new_layer("map:x", "map"))
	map._layers[0]["tex"] = ImageTexture.create_from_image(Image.create_empty(8, 8, false, Image.FORMAT_RGBA8))
	map.rest()
	check(map._layers.size() == 1 and map._layers[0]["tex"] == null, "a resting start map keeps its layer without the picture")
	map.queue_free()
	# ---- the graph: a large one is laid out by a worker, with the same result as at once
	var data := {"nodes": [], "edges": []}
	for i in 80:
		(data["nodes"] as Array).append({"id": "n%d" % i, "title": str(i), "kind": "npc", "icon": "user"})
		if i > 0:
			(data["edges"] as Array).append({"a": "n%d" % i, "b": "n%d" % (i / 3)})
	var graph := WikiGraphView.new()
	graph.size = Vector2(600, 400)
	add_child(graph)
	graph.set_data(data)
	await _frames(30)
	check(graph._ticks > 3, "the worker moves the pages (%d steps)" % graph._ticks)
	var twin := WikiGraphView.new()
	twin.set_data(data)
	twin.settle(graph._ticks)
	check((graph.positions()["n7"] as Vector2).distance_to(twin.positions()["n7"]) < 0.5, "the same places as without a worker")
	graph.set_data({"nodes": (data["nodes"] as Array).slice(0, 70), "edges": []})      # while a step is being computed
	await _frames(5)
	check(graph.nodes.size() == 70, "other pages while a step runs")
	twin.free()
	graph.queue_free()
	# ---- coming back to the compendium builds nothing again
	var comp: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	add_child(comp)
	comp.call("open", {"type": "condition"})
	await _frames(3)
	var root: TreeItem = (comp.get("_tree") as Tree).get_root()
	check(root != null and root.get_child_count() > 0, "the compendium shows a list")
	comp.visible = false
	await _frames(2)
	comp.visible = true
	comp.call("open", {})
	await _frames(3)
	check((comp.get("_tree") as Tree).get_root() == root, "the list stands as it was")
	comp.call("open", {"type": "condition"})
	await _frames(3)
	check((comp.get("_tree") as Tree).get_root() != root, "a target builds it again")
	comp.queue_free()
	# ---- log of slow reactions
	App.set_setting("developer_mode", false)
	SlowLog.sync(self)
	await _frames(2)
	OS.delay_msec(200)
	await _frames(3)
	check(not FileAccess.file_exists(SlowLog.path()), "nothing is noted without developer mode")
	SlowLog.start_wait_ms = 0
	App.set_setting("developer_mode", true)
	SlowLog.sync(self)
	await _frames(3)
	SlowLog.mark("test step")
	OS.delay_msec(200)
	await _frames(3)
	var text := FileAccess.get_file_as_string(SlowLog.path()) if FileAccess.file_exists(SlowLog.path()) else ""
	check(text.contains("test step") and text.count("\n") == 1, "a slow frame is noted once with what the code did: " + text)
	check(SlowLog.path().begins_with(App.workspace), "an isolated run writes into its own folder")
	check(text.contains("nothing drawn") or text.contains("drawing"), "the time is split")
	if OS.get_name() == "macOS":                 # a long stall is looked at while it lasts
		OS.delay_msec(1500)
		var file := SlowLog.sample_path(SlowLog.path().get_base_dir(), 1)
		var until := Time.get_ticks_msec() + 15000
		while Time.get_ticks_msec() < until and not (FileAccess.file_exists(file) and FileAccess.get_file_as_string(file).contains("stall noticed")):
			await get_tree().process_frame
		var sample := FileAccess.get_file_as_string(file)
		print("wiki_smooth_test: the sample was ready after %d ms (%d characters)" % [Time.get_ticks_msec() - until + 15000, sample.length()])
		check(sample.contains("Call graph") and sample.contains("stall noticed"), "a long stall leaves a sample")
	App.set_setting("developer_mode", false)
	SlowLog.sync(self)
	print("wiki_smooth_test: %d failure(s)" % failures)
