extends Node
## Speed work on character sheets and world maps (audit packages 3-5): what is kept or put off must never show old values.
## - SheetAddPanel: rows are only computed again when something they depend on changed, row controls are reused; after every
##   step the panel shows the same as a new one.
## - A closed (hidden) sheet window does not follow the session, and catches up when it is shown or asked for a hook.
## - AtlasLand: the network of routes is the same as with the plain search over all pairs.
## - AtlasVeil: large brushes look like the exact ones. AtlasImage: one texture per map file for everybody.
## - Sliders of the world map write once, when they are let go.
## - The Obsidian snippet is written on a worker, after the notes, with every picture.
## Run: tools/godot.sh -s res://tools/test.gd -- res://tests/speed_atlas_sheets_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"

var failures := 0
var rs: RuleSet


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s — got %s, expected %s" % [msg, str(a).left(300), str(b).left(300)])


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	get_window().size = Vector2i(1600, 1000)
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the rules package installs")
	rs = RuleSets.get_set("dnd5e-2024")
	await test_add_panel()
	await test_hidden_window()
	test_only_text()
	test_network()
	test_brush()
	await test_shared_picture()
	await test_slider()
	await test_snippet()
	print("speed_atlas_sheets_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- sheets

func wizard(char_name: String, level: int) -> SheetSession:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	doc = CharBuild.set_abilities(doc, rs, {"method": "standard", "base": {"str": 8, "dex": 14, "con": 13, "int": 15, "wis": 12, "cha": 10}})["doc"]
	for i in level:
		doc = CharBuild.add_level(doc, rs, {"class": "wizard", "hp_how": "avg"})["doc"]
	Campaigns.save_character(doc)
	return SheetSession.open(str(doc["id"]))


## Everything a panel shows, row by row.
func shown(p: SheetAddPanel) -> Array:
	var out: Array = []
	for box: Node in p.find_child("Rows", true, false).get_children():
		if box.is_queued_for_deletion():
			continue
		var line := PackedStringArray([str(box.get_meta("row", ""))])
		for n: Node in box.find_children("*", "", true, false):
			if n is Label:
				line.append((n as Label).text)
			elif n is RichTextLabel:
				line.append("%s %s" % [(n as RichTextLabel).text, (n as RichTextLabel).modulate.a])
			elif n is Button:
				line.append("%s %s" % [(n as Button).disabled, (n as Button).tooltip_text])
		out.append("|".join(line))
	return out


func same_as_new(p: SheetAddPanel, what: String) -> void:
	var q := SheetAddPanel.make(p.session, p.kind)
	add_child(q)
	q.class_filter = p.class_filter
	q.show_all = p.show_all
	q.query = p.query
	q.category = p.category
	q.refresh_rows()
	eq(shown(p), shown(q), what + ": the kept rows are those of a new panel")
	for r: Dictionary in p.rows.slice(0, SheetAddPanel.MAX_SHOWN):
		var b := p.add_button(str(r["key"]))
		check(b != null and b.is_visible_in_tree() and b.disabled != p.can_add(r), what + ": button of " + str(r["key"]))
	q.free()


func test_add_panel() -> void:
	var s := wizard("Ilse", 3)
	var p := SheetAddPanel.make(s, "spell")
	add_child(p)
	await frames()
	var first: Node = p.find_child("Rows", true, false).get_child(0)
	var rows := p.rows
	s.set_value("hp", 3)
	s.set_value("notes", "abc")
	s.sync("character", s.id)
	await frames()
	check(is_same(rows, p.rows), "hit points and notes leave the rows alone")
	same_as_new(p, "hp")
	var r := p.add_row(p.rows[1])
	check(bool(r["ok"]), "spell added: %s" % r.get("error", ""))
	check(p.find_row(str(rows[1]["key"])).is_empty(), "it is gone from the list at once")
	check(is_instance_valid(first) and first.get_parent() != null and not first.is_queued_for_deletion(), "the other rows are the same controls")
	rows = p.rows
	await frames()
	check(is_same(rows, p.rows), "no second refresh after adding")
	same_as_new(p, "added")
	p.show_all = true
	p.refresh_rows()
	same_as_new(p, "show all")
	s.act("remove_spell", {"ref": str((s.doc["sheet"]["spells"] as Array)[0]["ref"]), "class": "wizard"})
	await frames()
	same_as_new(p, "removed elsewhere")
	s.undo()
	await frames()
	same_as_new(p, "undo")
	for i in 2:
		s.act("add_level", {"class": "wizard", "hp_how": "avg"})
	await frames()
	same_as_new(p, "level up")
	s.act("set_helper", {"on": false})
	await frames()
	same_as_new(p, "helper off")
	s.act("set_helper", {"on": true})
	await frames()
	p.show_all = false
	p.query = "fire"
	p.refresh_rows()
	same_as_new(p, "search")
	p.query = "no such spell"
	p.refresh_rows()
	same_as_new(p, "nothing found")
	p.query = ""
	p.refresh_rows()
	# hidden: nothing is done, but it is made up for
	p.hide()
	rows = p.rows
	var fresh := str(p.rows[3]["slug"])
	s.act("add_spell", {"ref": fresh, "class": "wizard", "state": "spellbook"})
	await frames()
	check(is_same(rows, p.rows), "a hidden panel waits")
	p.show()
	await frames()
	check(p.find_row(fresh).is_empty(), "it catches up when it is shown")
	same_as_new(p, "shown again")
	for k: String in ["feat", "item", "weapon", "magic_item"]:
		p.set_kind(k)
		same_as_new(p, "tab " + k)
	p.set_kind("feat")
	p.show_all = true
	p.refresh_rows()
	for r2: Dictionary in p.rows:
		if bool(r2["ok"]):
			p.add_row(r2)
			break
	await frames()
	same_as_new(p, "feat added")
	p.queue_free()
	await frames()
	s.close()


func texts(n: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for c: Node in n.find_children("*", "", true, false):
		if c.is_queued_for_deletion() or c.name == "More":         # how many sections fit depends on the size
			continue
		if c is Label or c is RichTextLabel or c is LineEdit or c is Button:
			out.append(str(c.get("text")))
		elif c is Range:
			out.append(str((c as Range).value))
	return out


func test_hidden_window() -> void:
	App.set_setting("sheet_view_play", "table")
	var s := wizard("Odo", 4)
	var w := SheetWindow.open(self, s.id, "play")
	await frames()
	s = w.session
	var before := texts(w.view)
	w.hide()
	s.set_value("hp", 5)
	s.set_value("sheet.text.bonds", "The old mill")
	await frames()
	eq(texts(w.view), before, "a closed window does no work")
	SheetWindow.open(self, s.id, "play")
	var other := SheetViews.make("table", s, "play")
	add_child(other)
	await frames()
	check(texts(w.view) != before, "it shows the change when it is opened again")
	var a := texts(w.view)
	var b := texts(other)
	for i in mini(a.size(), b.size()):
		eq(a[i], b[i], "text %d is up to date" % i)
	eq(a.size(), b.size(), "the same number of texts")
	other.queue_free()
	w.hide()
	s.set_value("hp", 7)
	var spins: Object = w.view.hook("_hp_spins")
	check(spins != null and not w.view._missed, "a hook of a closed window is up to date")
	SheetWindow.close_all()
	await frames()


func test_only_text() -> void:
	eq([SheetWidget.only_text([]), SheetWidget.only_text(["notes"]), SheetWidget.only_text(["sheet.text.bonds", "notes"]), SheetWidget.only_text(["notes", "hp"])],
		[false, true, true, false], "which changes are only text")

# ---------------------------------------------------------------- world maps

func test_network() -> void:
	seed(7)
	var c := Campaigns.create_campaign("Net")
	var cid := str(c["id"])
	var m := Atlas.add_map(cid, "pic")
	m["w"] = 1600
	m["h"] = 1000
	for round_no in 12:
		(Atlas.state(cid)["routes"] as Array).clear()
		for i in 2 + round_no:
			var r := AtlasLand.blank_route()
			r["id"] = Store.new_id()
			r["map_id"] = str(m["id"])
			r["kind"] = str(AtlasLand.KINDS[randi() % AtlasLand.KINDS.size()][0])
			var at := Vector2(randf(), randf())
			var points := PackedVector2Array()
			for k in 14:
				points.append((at * 50.0).round() / 50.0 if randf() < 0.5 else at)      # many points on the same spot or line
				at = (at + Vector2(randf() - 0.5, randf() - 0.5) * 0.3).clamp(Vector2.ZERO, Vector2.ONE)
			r["points"] = AtlasLand.pack(points)
			(Atlas.state(cid)["routes"] as Array).append(r)
		var net := AtlasLand._net(cid, m)
		var plain := _plain_net(cid, m)
		eq(net["nodes"], plain[0], "nodes of round %d" % round_no)
		eq(net["segs"], plain[1], "segments of round %d" % round_no)


## The search as it was: every segment with every other, every node with every segment.
func _plain_net(cid: String, m: Dictionary) -> Array:
	var tall := AtlasLand._tall(m)
	var nodes := PackedVector2Array()
	var segs: Array = []
	var node := func(p: Vector2) -> int:
		for i in nodes.size():
			if nodes[i].distance_to(p) <= AtlasLand.NEAR:
				return i
		nodes.append(p)
		return nodes.size() - 1
	for r: Dictionary in AtlasLand.routes_of(cid, str(m["id"])):
		var p := AtlasLand.unpack(r["points"])
		for i in range(1, p.size()):
			var a := AtlasLand._flat(p[i - 1], tall)
			var b := AtlasLand._flat(p[i], tall)
			if a.distance_to(b) > 0.00001:
				segs.append([a, b, AtlasLand.route_pace(cid, m, r), AtlasLand.is_water(r), {node.call(a): 0.0, node.call(b): 1.0}])
	for i in segs.size():
		for j in range(i + 1, segs.size()):
			if segs[i][3] == segs[j][3]:
				var x: Variant = Geometry2D.segment_intersects_segment(segs[i][0], segs[i][1], segs[j][0], segs[j][1])
				if x != null:
					var n: int = node.call(x)
					for s: Array in [segs[i], segs[j]]:
						if not (s[4] as Dictionary).has(n):
							s[4][n] = AtlasLand._along(s, nodes[n])
	for n in nodes.size():
		for s: Array in segs:
			if not (s[4] as Dictionary).has(n) and Geometry2D.get_closest_point_to_segment(nodes[n], s[0], s[1]).distance_to(nodes[n]) <= AtlasLand.NEAR:
				s[4][n] = AtlasLand._along(s, nodes[n])
	return [nodes, segs]


func test_brush() -> void:
	for r: int in [40, 97, 180, 256]:
		for cover: bool in [false, true]:
			var b := AtlasVeil._brush(r, cover)
			eq(b.get_size(), Vector2i.ONE * (r * 2 + 1), "size of brush %d" % r)
			var off := 0.0
			for i in 60:
				var p := Vector2i(roundi(i * r * 2 / 59.0), roundi(r + (i % 7) * r / 8.0))
				var want := 1.0 - smoothstep(0.45, 1.0, Vector2(p - Vector2i(r, r)).length() / r)
				var got := b.get_pixelv(p)
				off = maxf(off, absf(got.a - want))
				if got.a > 0.0:
					check(is_equal_approx(got.r, 0.0 if cover else 1.0), "colour of brush %d" % r)
			check(off < 0.02, "brush %d is off by %.3f" % [r, off])


func test_shared_picture() -> void:
	var it := Library.create_item("map", "World")
	var id := str(it.get("id", ""))
	check(not id.is_empty(), "a map file")
	var path := AtlasImage.cache_path(id)
	var img := Image.create(700, 400, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	img.save_webp(path)
	var got: Array = []
	for i in 3:
		AtlasImage.request(id, func(tex: Variant) -> void: got.append(tex))
	for i in 200:
		if got.size() >= 3:
			break
		await frames(1)
	check(got.size() == 3 and got[0] is Texture2D and got[0] == got[1] and got[1] == got[2], "three requests at once: one texture (%s)" % [got])
	AtlasImage.request(id, func(tex: Variant) -> void: got.append(tex))
	check(got.size() == 4 and got[3] == got[0], "the next one gets it at once")
	eq(AtlasImage._waiting.size(), 0, "nobody waits any more")
	# a canvas that is open while the map file changes
	var c := Campaigns.create_campaign("Atlas")
	var cid := str(c["id"])
	var mid := str(Atlas.add_map(cid, id)["id"])
	var cv := AtlasCanvas.new()
	cv.size = Vector2(700, 400)
	add_child(cv)
	cv.show_map(cid, mid)
	check(cv._tex == got[0] and cv.is_sharp(), "the canvas shares it")
	var ref: WeakRef = weakref(got[0])
	got.clear()
	await get_tree().create_timer(1.1).timeout                     # file times are in seconds
	Library.save_doc(id, Library.load_doc(id))
	var next := AtlasImage.cache_path(id)
	check(next != path, "a saved map file is another picture")
	img.fill(Color.BLUE)
	img.resize(600, 340)
	img.save_webp(next)
	Atlas.save(cid)
	check(cv._tex == ref.get_ref() and not cv.is_sharp(), "the old picture stays until the new one is there")
	for i in 200:
		if cv.is_sharp():
			break
		await frames(1)
	eq(cv.picture_size(), Vector2(600, 340), "the open canvas shows the changed map")
	await frames()
	check(ref.get_ref() == null, "the old texture is released")
	# nothing to show: every waiting view is told
	DirAccess.remove_absolute(next)
	AtlasImage._shown.clear()
	var nothing: Array = []
	for i in 2:
		AtlasImage.request(id, func(tex: Variant) -> void:
			if tex == null:
				nothing.append(tex))
	await frames(4)
	eq(nothing.size(), 2, "a picture that cannot be drawn: both are told")
	cv.queue_free()


func test_slider() -> void:
	var c := Campaigns.create_campaign("Slider")
	var cid := str(c["id"])
	var img := Image.create(400, 200, false, Image.FORMAT_RGB8)
	var f := App.cache_dir("atlas_test").path_join("slider.png")
	img.save_png(f)
	var mid := str(Atlas.add_map(cid, str(Library.import_file(f).get("id", "")))["id"])
	var panel := AtlasPanel.new()
	panel.setup(cid)
	panel.size = Vector2(1200, 700)
	add_child(panel)
	await frames()
	panel.show_map(mid)
	panel.set_mode("map")
	await frames()
	var on_disk := func() -> float:
		Atlas._written.clear()
		for path: String in [Atlas.path(cid), Atlas.world_path(str(Campaigns.get_campaign(cid)["world_id"]))]:
			for m: Variant in (Store.read_json(path, {}) as Dictionary).get("maps", []):
				if (m as Dictionary).has("pins"):
					return Store.f(m["pins"])
		for o: Variant in ((Store.read_json(Atlas.path(cid), {}) as Dictionary).get("own", {}) as Dictionary).get("maps", {}).values():
			if o is Dictionary and (o as Dictionary).has("pins"):
				return Store.f(o["pins"])
		return -1.0
	var sl := panel._side.find_children("*", "HSlider", true, false)[0] as HSlider
	var told := {"n": 0}
	var count := func(_c: String) -> void: told["n"] += 1
	Atlas.bus().changed.connect(count)
	var before: float = on_disk.call()
	var steps := (Atlas._history[cid]["undo"] as Array).size()
	sl.drag_started.emit()
	for v: float in [1.2, 1.5, 2.0]:
		sl.value = v
	eq([Atlas.get_map(cid, mid)["pins"], told["n"], on_disk.call()], [2.0, 3, before], "while dragging: shown at once, not written")
	sl.drag_ended.emit(true)
	eq([on_disk.call(), (Atlas._history[cid]["undo"] as Array).size()], [2.0, steps + 1], "let go: written, one undo step")
	sl.value = 1.0
	eq(on_disk.call(), 1.0, "without dragging (mouse wheel): written at once")
	sl.drag_started.emit()
	sl.value = 2.5
	panel.set_mode("select")
	await frames()
	eq(on_disk.call(), 2.5, "the card goes away while dragging: written")
	check(not panel._holding, "and saving is as usual again")
	Atlas.bus().changed.disconnect(count)
	panel.queue_free()
	await frames()

# ---------------------------------------------------------------- sync

func test_snippet() -> void:
	var vault := App.workspace.path_join("_vault_speed")
	var css := vault.path_join(".obsidian/snippets/%s.css" % ObsidianVault.SNIPPET)
	Store.write_text(css, "old")
	Store.ensure_dir(vault.path_join("Table Imp"))
	var pages := {}
	for i in 6:
		var img := Image.create(1500, 1500, false, Image.FORMAT_RGB8)
		img.fill(Color.from_hsv(i / 6.0, 0.7, 0.7))
		var pic := App.workspace.path_join("_speed_%d.png" % i)
		img.save_png(pic)
		pages["n%d" % i] = {"head": {"class": "ti-p-%d" % i, "picture": pic, "token": pic, "crop": {}}}
	var setup := {"vault": vault, "path": vault.path_join("Table Imp"), "snippet": true}
	var t0 := Time.get_ticks_usec()
	var job := ObsidianVault.refresh(setup, [], pages)
	var t1 := Time.get_ticks_usec()
	eq(FileAccess.get_file_as_string(css), "old", "refresh() leaves the pictures to the job")
	Store.set_quitting(true)
	await Store.run_async(job)
	Store.set_quitting(false)
	eq(FileAccess.get_file_as_string(css), "old", "quitting never leaves a half made snippet")
	var t2 := Time.get_ticks_usec()
	await Store.run_async(job)
	print("snippet: main thread %.1f ms, worker %.1f ms" % [(t1 - t0) / 1000.0, (Time.get_ticks_usec() - t2) / 1000.0])
	eq(FileAccess.get_file_as_string(css), ObsidianVault.snippet_css(ObsidianVault.labels()) + ObsidianVault.pictures_css(pages), "the snippet is complete")
	eq(FileAccess.get_file_as_string(css).count("data:image/jpeg;base64,/9j/"), 12, "with all pictures")
	check(not ObsidianVault.refresh({"vault": vault, "path": vault}, [], pages).is_valid(), "snippet switched off: no job")
	# a real sync renews it
	Store.write_text(css, "old")
	var target: Dictionary = NotesSync.add_target("obsidian", "Speed", setup)
	NotesSync.sync_now(str(target["id"]))
	var res: Dictionary = await NotesSync.sync_finished
	check(bool(res["ok"]), "the sync works: %s" % [res.get("errors")])
	check(FileAccess.get_file_as_string(css).begins_with(ObsidianVault.snippet_css(ObsidianVault.labels()).left(200)), "a sync renews the snippet")
	NotesSync.remove_target(str(target["id"]))
