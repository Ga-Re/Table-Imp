extends Node
## Packages 3–5 (December 2026), map / scene / asset editor: the fast paths give the same result as the slow ones — many
## items added or moved at once, throttled live transforms, small merged level steps, limited history, start fogs written
## in the background, cached lists of the scene editor — and closed maps leave memory.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/speed_editor_test.gd

var failures := 0
var rng := RandomNumberGenerator.new()
var ed: MapEditorView


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	rng.seed = 5
	await Library.wait_idle()
	get_tree().root.theme = AppTheme.build()
	_history_limits()
	ed = MapEditorView.new()
	ed.size = Vector2(1600, 900)
	add_child(ed)
	await frames(2)
	await _batches()
	await _random_undo()
	await _level_values()
	await _masks()
	await _shots()
	_fog_jobs()
	await _background_fog()
	await _close()
	ed.queue_free()
	await _scene()
	await _assets()
	print("speed_editor_test: %d failure(s)" % failures)


func _obj(id: String, z: int) -> Dictionary:
	var o := Model.map_object()
	o["id"] = id
	o["z"] = z
	o["pos"] = [rng.randf_range(100, 2900), rng.randf_range(100, 1900)]
	o["rotation"] = float(rng.randi_range(0, 23) * 15)
	return o


func _doc() -> Dictionary:
	var d := Model.map("Speed", 3000, 2000)
	for i in 30:
		d["objects"].append(_obj("o%d" % i, rng.randi_range(-1, 2)))
	for i in 6:
		var w := Model.wall()
		w["id"] = "w%d" % i
		w["points"] = [[100.0 * i, 50.0], [100.0 * i, 400.0]]
		d["walls"].append(w)
		var l := Model.light()
		l["id"] = "l%d" % i
		l["pos"] = [100.0 * i + 50.0, 600.0]
		d["lights"].append(l)
		var t := Model.token("T%d" % i)
		t["id"] = "t%d" % i
		t["pos"] = [100.0 * i + 50.0, 900.0]
		d["tokens"].append(t)
	return d


func _nodes(v: MapView, order: bool) -> String:
	v.flush_updates()
	var out := PackedStringArray()
	for kind: String in ["object", "token", "light"]:
		for d: Dictionary in ed.arr(kind):
			var n := v.get_item_node(kind, str(d["id"])) as Node2D
			out.append(str([kind, d["id"], n.position.snappedf(0.01), snappedf(n.rotation, 0.001), n.scale.snappedf(0.001), n.get_index() if order else 0] if n != null else [kind, d["id"]]))
	return "\n".join(out)


## The nodes are what a full rebuild makes of the document. order = false: a deleted item that undo brings back lies above
## its neighbours of the same z until the next rebuild (it always did).
func _same_as_rebuilt(what: String, order: bool = true) -> void:
	var now := _nodes(ed.view, order)
	ed.view.rebuild()
	var full := _nodes(ed.view, order)
	var a := now.split("\n")
	var b := full.split("\n")
	var diff := ""
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			diff += " " + a[i] + " <> " + b[i]
	check(now == full, what + ": the picture is the one of a full rebuild" + diff.left(400))


# ================================================================ history

func _history_limits() -> void:
	var h := EdHistory.new()
	h.reset({"n": 0}, null)
	var box := {"v": 0}
	for i in 260:
		var from := i
		box["v"] = i + 1
		h.add_custom("s", func() -> void: box["v"] = from + 1, func() -> void: box["v"] = from, false, 100)
	check(h.ur.get_history_count() == EdHistory.MAX_STEPS, "at most 200 steps are kept")
	check(h.used_bytes() == EdHistory.MAX_STEPS * 100, "… and their sizes")
	var n := 0
	while h.undo():
		n += 1
		check(box["v"] == 260 - n, "undo %d is exact" % n)
	check(n == 200 and box["v"] == 60, "the newest 200 can be undone")
	while h.redo():
		pass
	check(box["v"] == 260, "all of them can be redone")
	for i in 5:
		h.undo()
	h.add_custom("s", func() -> void: box["v"] = -1, func() -> void: box["v"] = 255, false, 7)
	check(h.used_bytes() == 195 * 100 + 7 and h.ur.get_history_count() == 196, "a new step drops the redo steps and their sizes")
	h.undo()
	check(box["v"] == 255 and h.undo() and box["v"] == 254, "undo after it is exact")
	# memory
	h.reset({}, null)
	var part := EdHistory.MAX_BYTES / 10
	for i in 30:
		h.add_custom("big", func() -> void: pass, func() -> void: pass, false, part)
	check(h.used_bytes() <= EdHistory.MAX_BYTES and h.ur.get_history_count() == 10, "big steps stay within the memory limit (%d)" % h.ur.get_history_count())
	for i in 8:
		h.add_custom("huge", func() -> void: pass, func() -> void: pass, false, EdHistory.MAX_BYTES * 2)
	check(h.ur.get_history_count() == EdHistory.MIN_STEPS, "the newest five stay in any case")
	# a joined part belongs to the last step
	h.reset({}, null)
	var log: Array = []
	var v0 := h.ur.get_version()
	h.add_custom("a", func() -> void: log.append("a+"), func() -> void: log.append("a-"), false, 10)
	h.join_custom("a", v0, func() -> void: log.append("b+"), func() -> void: log.append("b-"), false, 5)
	check(h.ur.get_history_count() == 1 and h.used_bytes() == 15, "joined: one step")
	h.undo()
	h.redo()
	check(log.has("a-") and log.has("b-") and log.slice(2) == ["a+", "b+"], "… undone and redone together")
	h.join_custom("a", h.ur.get_version(), func() -> void: pass, func() -> void: pass, false, 5)
	check(h.ur.get_history_count() == 2, "without a step just made: a step of its own")
	h.reset({}, null)
	check(h.used_bytes() == 0 and not h.can_undo(), "reset empties it")


# ================================================================ many items at once

func _batches() -> void:
	ed.load_doc(_doc())
	await frames(1)
	var start := ed.doc.duplicate(true)
	var list: Array = []
	for i in 25:
		list.append({"kind": "object", "item": _obj("n%d" % i, rng.randi_range(-1, 2))})
	var tok := Model.token("New")
	tok["id"] = "tn"
	tok["pos"] = [400.0, 400.0]
	list.append({"kind": "token", "item": tok})
	ed.add_items("Paste", list)
	check(ed.sel.size() == 26 and (ed.doc["objects"] as Array).size() == 55, "26 items are added and selected")
	_same_as_rebuilt("added")
	var added := ed.doc.duplicate(true)
	ed.undo()
	check(ed.doc["objects"] == start["objects"] and ed.doc["tokens"] == start["tokens"], "one undo takes all of them away")
	_same_as_rebuilt("undone")
	ed.hist.redo()
	check(ed.doc["objects"] == added["objects"] and ed.doc["tokens"] == added["tokens"], "redo brings them back in the same order")
	_same_as_rebuilt("redone")
	# moving
	ed.select([{"kind": "object", "id": "o1"}, {"kind": "object", "id": "n3"}, {"kind": "token", "id": "t2"}, {"kind": "light", "id": "l1"}, {"kind": "wall", "id": "w1"}])
	var before := ed.doc.duplicate(true)
	ed.nudge_selection(Vector2.RIGHT, true)
	check(ed.find("wall", "w1")["points"] != before["walls"][1]["points"], "nudged")
	_same_as_rebuilt("nudged")
	ed.undo()
	check(ed.doc["objects"] == before["objects"] and ed.doc["walls"] == before["walls"] and ed.doc["lights"] == before["lights"] and ed.doc["tokens"] == before["tokens"], "nudge undone exactly")
	_same_as_rebuilt("nudge undone")
	ed.begin_move(Vector2(500, 500))
	for i in 8:
		ed.update_move(Vector2(500 + 90 * (i + 1), 500 + 40 * i))
	ed.end_move(true)
	check(ed.doc["objects"] != before["objects"], "dragged")
	_same_as_rebuilt("dragged")
	ed.undo()
	check(ed.doc["objects"] == before["objects"], "drag undone exactly")
	# rotating and scaling with updates left out
	ed.set_tool("select")
	var tool := ed.get_tool("select")
	for mode: String in ["rotate", "scale"]:
		check(tool.call("begin_transform", mode, Vector2(700, 700)), mode + " starts")
		for i in 6:
			ed._live_next = 0 if i == 0 else Time.get_ticks_msec() + 60000   # only the first is shown at once
			tool.call("_live_transform", 30.0 * (i + 1) if mode == "rotate" else 1.0 + 0.2 * (i + 1), Vector2i(-1, 1) if mode == "scale" and i > 2 else Vector2i.ONE)
		tool.call("end_transform")
		ed._live_next = 0
		var got := ed.doc["objects"].duplicate(true) as Array
		_same_as_rebuilt(mode)
		ed.undo()
		check(ed.doc["objects"] == before["objects"] and ed.doc["tokens"] == before["tokens"] and ed.doc["walls"] == before["walls"], mode + " undone exactly")
		tool.call("begin_transform", mode, Vector2(700, 700))
		tool.call("apply_transform", 180.0 if mode == "rotate" else 2.2, Vector2i(-1, 1) if mode == "scale" else Vector2i.ONE)
		tool.call("end_transform")
		check(ed.doc["objects"] == got, mode + ": the last value counts, also when it was not shown yet")
		ed.undo()


# ================================================================ exact undo and redo

func _content() -> Dictionary:
	return MapLevels.snapshot(ed.doc).duplicate(true)


func _random_undo() -> void:
	ed.load_doc(_doc())
	await frames(1)
	var states: Array = [_content()]
	var serial := 0
	for i in 70:
		var v := ed.hist.ur.get_version()
		var ids: Array = ed.arr("object").map(func(o: Dictionary) -> String: return str(o["id"]))
		match rng.randi_range(0, 7):
			0, 1:
				var list: Array = []
				for k in rng.randi_range(1, 5):
					serial += 1
					list.append({"kind": "object", "item": _obj("r%d" % serial, rng.randi_range(-1, 2))})
				ed.add_items("Add", list)
			2, 3:
				if ids.is_empty():
					continue
				ed.select([{"kind": "object", "id": ids.pick_random()}, {"kind": "object", "id": ids.pick_random()}])
				ed.hist._last_merge = ""
				ed.nudge_selection(Vector2(rng.randi_range(-3, 3), 1), false)
			4:
				if ids.is_empty():
					continue
				ed.select([{"kind": "object", "id": ids.pick_random()}])
				ed.delete_selection()
			5:
				ed.levels.add_level("L%d" % i, rng.randf() < 0.5)
			6:
				ed.hist._last_merge = ""
				ed.levels.set_level_prop(MapLevels.ids(ed.doc)[0], "elevation", float(i))
			7:
				var all := MapLevels.ids(ed.doc)
				ed.levels.move_level(all[rng.randi_range(0, all.size() - 1)], 1)
		if ed.hist.ur.get_version() != v:
			states.append(_content())
	check(states.size() > 40, "enough steps (%d)" % states.size())
	for round in 2:
		var bad := 0
		for i in range(states.size() - 2, -1, -1):
			ed.hist.undo()
			if not _same_content(states[i]):
				bad += 1
		check(bad == 0 and not ed.hist.can_undo(), "undo gives every earlier state exactly (%d wrong)" % bad)
		_same_as_rebuilt("all undone", false)
		bad = 0
		for i in range(1, states.size()):
			ed.hist.redo()
			if not _same_content(states[i]):
				bad += 1
		check(bad == 0 and not ed.hist.can_redo(), "redo gives every later state exactly (%d wrong)" % bad)
		_same_as_rebuilt("all redone", false)


## Same levels with the same content (which one is shown is not part of a value step).
func _same_content(want: Dictionary) -> bool:
	var a := _content()
	return _norm(a) == _norm(want)


func _norm(snap: Dictionary) -> Dictionary:
	var d := {}
	MapLevels.restore(d, snap)
	var ids: Array = []
	for lid in MapLevels.ids(d):
		ids.append([lid, MapLevels.find(d, lid).get("name"), MapLevels.find(d, lid).get("elevation"), MapLevels.data_of(d, lid).get("objects", [])])
	return {"levels": ids}


func _level_values() -> void:
	ed.load_doc(_doc())
	await frames(1)
	var lid := ed.levels.add_level("Upper")
	var steps := ed.hist.ur.get_history_count()
	var bytes := ed.hist.used_bytes()
	var was: Variant = MapLevels.find(ed.doc, lid).get("elevation")
	for i in 20:
		ed.levels.set_level_prop(lid, "elevation", float(100 + i))
	check(ed.hist.ur.get_history_count() == steps + 1 and ed.hist.used_bytes() - bytes < 2000, "typing an elevation is one small step")
	ed.levels.rename_level(lid, "Tower")
	check(ed.hist.ur.get_history_count() == steps + 2, "renaming is a step of its own")
	ed.undo()
	check(MapLevels.find(ed.doc, lid)["name"] == "Upper" and MapLevels.find(ed.doc, lid)["elevation"] == 119.0, "the name goes back first")
	ed.undo()
	check(MapLevels.find(ed.doc, lid).get("elevation") == was, "then the elevation, to the value before the typing")
	ed.hist.redo()
	check(MapLevels.find(ed.doc, lid)["elevation"] == 119.0, "redo: the last value")
	ed.levels.set_level_prop(lid, "elevation", 5.0)
	check(ed.hist.ur.get_history_count() == steps + 2, "after a redo a change is a new step")
	ed.undo()
	check(MapLevels.find(ed.doc, lid)["elevation"] == 119.0, "… undone by itself")


# ================================================================ painted masks

func _masks() -> void:
	var d := Model.map("Paint", 3000, 2000)
	d["terrain"]["enabled"] = true
	ed.load_doc(d)
	await frames(1)
	var t := ed.view.terrain
	var a := _planes(t)
	var u := EdMaskUndo.new()
	u.begin(ed, "terrain")
	u.cover_all()
	for p in t.plane_count:
		t.planes[p].fill(Color(0, 1, 0, 0))
	check(u.commit("Fill"), "a fill is a step")
	var b := _planes(t)
	check(ed.hist.used_bytes() < 200000, "plain tiles are kept as a colour (%d bytes)" % ed.hist.used_bytes())
	u.begin(ed, "terrain")
	u.cover_segment(Vector2(300, 300), Vector2(900, 700), 300.0)
	t.paint_stroke(Vector2(300, 300), Vector2(900, 700), 1, 2.0)
	u.commit("Stroke")
	var c := _planes(t)
	check(b != c, "painted over it")
	ed.undo()
	check(_planes(t) == b, "stroke undone: every byte")
	ed.undo()
	check(_planes(t) == a, "fill undone: every byte")
	ed.hist.redo()
	check(_planes(t) == b, "fill redone: every byte")
	ed.hist.redo()
	check(_planes(t) == c, "stroke redone: every byte")


func _planes(t: MapMaskLayer) -> Array:
	var out: Array = []
	for p in t.plane_count:
		out.append(t.planes[p].get_data())
	return out


# ================================================================ start fog

func _fog(reveal: Rect2i, explored: bool = true) -> Image:
	var img := Image.create(900, 600, false, Image.FORMAT_RGB8)
	if explored:
		img.fill_rect(Rect2i(100, 100, 300, 200), Color(1, 0, 0))
	if reveal.has_area():
		img.fill_rect(reveal, Color(0, 1, 0))
	return img


func _shots() -> void:
	check(EdFogShot.take(null) == null, "no picture: no shot")
	var img := _fog(Rect2i(10, 10, 50, 50))
	var s := EdFogShot.take(img)
	var early := s.image().get_data()
	MapTasks.join_all()
	await frames(1)
	check(s.is_encoded(), "a worker encodes it")
	check(early == img.get_data() and s.image().get_data() == early, "the picture is the same before and after")


func _fog_jobs() -> void:
	var p := App.ws("market", "speed_fog.png")
	var img := _fog(Rect2i(431, 377, 2, 2))
	check(EdOps.write_start_fog(img, p) and FileAccess.file_exists(p), "a tiny revealed spot is kept")
	var back := Image.load_from_file(p)
	back.convert(Image.FORMAT_RGB8)
	check(back.get_data() == _fog(Rect2i(431, 377, 2, 2), false).get_data(), "only what was explored is taken out")
	check(img.get_data() == _fog(Rect2i(431, 377, 2, 2)).get_data(), "the mask itself is not changed")
	check(not EdOps.write_start_fog(null, p) and FileAccess.file_exists(p), "no mask: the file stays and the save has failed")
	check(EdOps.write_start_fog(_fog(Rect2i()), p) and not FileAccess.file_exists(p), "nothing revealed: no file")


func _background_fog() -> void:
	var mid := str(Library.create_item("map", "Fog", {"doc": _doc()})["id"])
	ed.open_map(mid)
	await frames(2)
	var first := ed.levels.active()
	var second := ed.levels.add_level("Upper")
	ed.levels.switch_level(first)
	await frames(1)
	var cache: Dictionary = ed.view.get("_level_cache")
	(cache.get_or_add(second, {}) as Dictionary)["fog"] = {"img": _fog(Rect2i(20, 20, 40, 40))}
	var fp := ed.fog_file()
	var path := MapLevels.level_file(fp, second)
	var jobs := ed.levels.hidden_fog_jobs(fp)
	check(jobs.size() == 1 and str(jobs[0]["path"]) == path, "the hidden level's fog is to be written")
	check(EdOps.write_fog_jobs(jobs), "written")
	ed.levels.fog_jobs_written(jobs)
	check(ed.levels.hidden_fog_jobs(fp).is_empty(), "the same mask is not written again")
	DirAccess.remove_absolute(path)
	check(ed.levels.hidden_fog_jobs(fp).size() == 1, "its file is gone: written again")
	EdOps.write_fog_jobs(jobs)
	(cache[second] as Dictionary)["fog"] = {"img": _fog(Rect2i(50, 50, 40, 40))}
	check(ed.levels.hidden_fog_jobs(fp).size() == 1, "another mask: written again")
	# in the background, as autosave does it (the shown level has no picture without a graphics card)
	for fail: bool in [false, true]:
		var job := MapEditorView.FogJob.new()
		job.doc = ed.doc
		job.hidden = ed.levels.hidden_fog_jobs(fp)
		if fail:
			DirAccess.make_dir_recursive_absolute(path + ".tmp")
		ed.fog_dirty = false
		ed.set("_fog_job", job)
		var list: Array = []
		for j in job.hidden:
			list.append(EdOps.fog_job(j["img"], str(j["path"])))
		MapTasks.spawn(MapEditorView._fog_task.bind(job, list, ed._on_fog_written), "test")
		MapTasks.join_all()
		await frames(2)
		check(ed.get("_fog_job") == null and ed.fog_dirty == fail, "written in the background: " + ("a failure stays unsaved" if fail else "saved"))
		if fail:
			DirAccess.remove_absolute(path + ".tmp")
			check(ed._autosave.time_left > 0.0, "… and is tried again")
		else:
			var got := Image.load_from_file(path)
			check(got.get_pixel(60, 60).g > 0.9 and got.get_pixel(30, 30).g < 0.1, "the new mask is in the file")
		(cache[second] as Dictionary)["fog"] = {"img": _fog(Rect2i(80, 80, 40, 40))}
	# saving at once waits for a running one
	var run_job := MapEditorView.FogJob.new()
	run_job.doc = ed.doc
	ed.set("_fog_job", run_job)
	MapTasks.spawn(MapEditorView._fog_task.bind(run_job, [EdOps.fog_job(_fog(Rect2i(5, 5, 9, 9)), path)], ed._on_fog_written), "test")
	ed.save_now()
	check(run_job.done and ed.get("_fog_job") == null and FileAccess.file_exists(path), "a save by hand finishes the running one first")
	ed.fog_dirty = false
	ed.dirty = false
	await frames(2)


# ================================================================ closing

func _close() -> void:
	ed.load_doc(_doc())
	ed.add_items("Add", [{"kind": "object", "item": _obj("x", 0)}])
	ed.dirty = false
	await frames(2)
	var held : Variant = weakref(ed.view.get_item_node("object", "x"))
	var rev := ed.doc_rev
	ed.close_map()
	await frames(3)
	check(held.get_ref() == null, "closing a map frees its nodes")
	check(not ed.hist.can_undo() and ed.hist.used_bytes() == 0 and ed.doc.is_empty() and ed.doc_rev != rev, "… and its undo steps")
	ed.load_doc(_doc())
	await frames(1)
	check(ed.view.get_item_node("object", "o3") != null and not ed.hist.can_undo(), "the next map opens as usual")
	_same_as_rebuilt("opened after closing")
	ed.dirty = false


func _assets() -> void:
	var s := AssetSession.new()
	s.load(Model.composite("X"))
	for i in 220:
		s.add_component("light")
	var n := s.components().size()
	var undone := 0
	while s.undo():
		undone += 1
	check(undone == EdHistory.MAX_STEPS and s.components().size() == n - undone, "the asset editor keeps 200 steps")
	var w : Variant = weakref(s)
	s.close()
	s = null
	await frames(1)
	check(w.get_ref() == null, "a closed asset session is freed")


# ================================================================ scene editor

func _find_text(n: Node, part: String) -> bool:
	if (n is Label or n is Button) and str(n.get("text")).contains(part):
		return true
	for c in n.get_children():
		if _find_text(c, part):
			return true
	return false


func _ids(list: Array) -> String:
	return str(list.map(func(e: Dictionary) -> String: return str(e.get("kind", "")) + str(e.get("id", ""))))


func _lists_fresh(sv: SceneEditorView, what: String) -> void:
	var st: Variant = sv.get_tool("states")
	var fresh: Dictionary = st.call("_find_stateful")
	var kept: Dictionary = st.call("stateful")
	for key: String in fresh:
		check(_ids(fresh[key]) == _ids(kept[key]), "%s: %s are up to date" % [what, key])
		for i in mini((fresh[key] as Array).size(), (kept[key] as Array).size()):
			check(is_same(fresh[key][i], kept[key][i]), "%s: %s are the map's own" % [what, key])
	var scene := sv.scene as SeSceneState
	var want := scene.changed_items().filter(func(e: Dictionary) -> bool: return str(e["origin"]) == "changed")
	check(_ids(want) == _ids(scene.changed_states()), "%s: the changed states are up to date" % what)


func _scene() -> void:
	var d := _doc()
	d["walls"][0]["door"] = Model.DOOR_DOOR
	var mid := str(Library.create_item("map", "Scene", {"doc": d})["id"])
	var c := Campaigns.create_campaign("C")
	var se := Campaigns.create_session(str(c["id"]), "S")
	var sc := Campaigns.create_scene(str(c["id"]), str(se["id"]), "X")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	for i in 60:
		NpcStore.create("Guard %02d" % i, {"attitude": "neutral", "world_id": str(c.get("world_id", "")), "campaign_ids": [str(c["id"])]})
	App.set_setting("campaigns_selection", {"campaign_id": str(c["id"])})
	var sv := SceneEditorView.new()
	sv.size = Vector2(1600, 900)
	add_child(sv)
	await frames(2)
	sv.open_scene(str(sc["id"]))
	await frames(3)
	sv.set_tool("states")
	await frames(2)
	_lists_fresh(sv, "opened")
	check(sv.set_item_state("wall", "w0", "door_state", Model.DOOR_OPEN), "a door is opened")
	_lists_fresh(sv, "after a change")
	check((sv.scene as SeSceneState).changed_states().size() == 1, "one changed state")
	sv.undo()
	_lists_fresh(sv, "after undo")
	check((sv.scene as SeSceneState).changed_states().is_empty(), "none after undo")
	sv.hist.redo()
	_lists_fresh(sv, "after redo")
	sv.set_item_state("light", "l2", "enabled", false)
	_lists_fresh(sv, "after a second change")
	sv.save_sync()
	_lists_fresh(sv, "after saving")
	# NPC search
	sv.set_tool("npc")
	await frames(2)
	var npc: Variant = sv.get_tool("npc")
	npc.search = "Guard"
	npc.call("_fill_lists")
	var box: Node = (npc.get_meta("lists") as Array)[1]
	check(_find_text(box, I18n.tf("%d more – search or filter to narrow them down.", [20])), "the search shows 40 of 60 and says how many are left")
	npc.search = "Guard 57"
	npc.call("_fill_lists")
	check(_find_text(box, "Guard 57") and not _find_text(box, "Guard 12"), "a narrower search finds the rest")
	# test figure
	sv.set_tool("testfig")
	await frames(3)
	var fig: Variant = sv.get_tool("testfig")
	fig.call("_fill_readouts")
	var at: int = fig.get("_readouts_at")
	for i in 10:
		fig.move_to(Vector2(300 + i * 20, 500), true)
	await frames(1)
	check(fig.get("_readouts_at") == at or Time.get_ticks_msec() - at >= 100, "while it is dragged the readout waits")
	await get_tree().create_timer(0.25).timeout
	check(fig.get("_readouts_at") > at and sv.find("token", str(fig.FIG_ID))["pos"][0] == 480.0, "the last place is read in any case")
	at = fig.get("_readouts_at")
	await get_tree().create_timer(0.01).timeout
	fig.move_to(Vector2(700, 500))
	await frames(2)
	check(fig.get("_readouts_at") > at, "a single move is read at once")
	sv.set_tool("select")
	sv.queue_free()
	await frames(3)
