extends Node
## World maps, fourth stage: how the party travels, prepared encounters, generator, the GM's decision.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/atlas_meet_test.gd

var failures := 0
var cid := ""
var mid := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func P(list: Array) -> PackedVector2Array:
	return PackedVector2Array(list.map(func(a: Array) -> Vector2: return Vector2(a[0], a[1])))


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	await Library.wait_idle()
	var c := Campaigns.create_campaign("World")
	cid = str(c["id"])
	CampaignOps.create_session(cid)
	var f := App.cache_dir("atlas_test").path_join("world.png")
	Image.create(800, 400, false, Image.FORMAT_RGB8).save_png(f)
	mid = str(Atlas.add_map(cid, str(Library.import_file(f).get("id", "")))["id"])
	Atlas.set_scale(cid, mid, P([[0, 0.5], [1, 0.5]]), 240.0, "miles")
	test_means()
	test_generator()
	test_prepared()
	test_decision()
	await test_pages()
	print("atlas_meet_test: %d failure(s)" % failures)


func days(points: Array) -> float:
	return snappedf(float(AtlasLand.plan(cid, mid, P(points))["days"]), 0.1)


func test_means() -> void:
	var travel: Dictionary = Atlas.state(cid)["travel"]
	var swamp := AtlasLand.add_region(cid, mid, P([[0, 0], [1, 0], [1, 0.3], [0, 0.3]]))
	AtlasLand.set_terrain(cid, str(swamp["id"]), "swamp")
	var road := AtlasLand.add_route(cid, mid, P([[0.1, 0.5], [0.7, 0.5]]))
	var land := [[0.1, 0.8], [0.7, 0.8]]
	var bog := [[0.1, 0.1], [0.7, 0.1]]
	var on_road := [[0.1, 0.5], [0.7, 0.5]]
	eq([days(land), days(bog), days(on_road)], [6.0, 12.0, 6.0], "on foot")
	travel["means"] = "horse"
	eq([days(land), days(bog), days(on_road)], [4.0, 8.0, 4.0], "on horseback")
	travel["means"] = "coach"
	eq([days(land), days(on_road)], [8.0, 4.0], "a coach is fast on the road and slow beside it")
	travel["means"] = "fly"
	eq([days(land), days(bog)], [3.0, 3.0], "flying over the swamp")
	travel["means"] = "horse"
	travel["factors"] = {"horse": 3.0}
	eq(days(land), 2.0, "own factor")
	road["kind"] = "sea"
	eq(days(on_road), 3.0, "a ship does not care about horses")
	road["kind"] = "road"
	travel["means"] = "dragon"
	eq(days(land), 6.0, "unknown means: on foot")
	travel["means"] = "foot"
	travel["factors"] = {}
	AtlasLand.remove(cid, str(swamp["id"]))
	AtlasLand.remove(cid, str(road["id"]))


func test_generator() -> void:
	var titles := {}
	for s in 60:
		var r := AtlasMeet.generate({"mood": "friendly", "seed": s})
		eq([r["mood"], r["kind"], (r["groups"] as Array).size()], ["friendly", "text", 0], "friendly: nobody to fight")
		check(not str(r["text"]).contains("{") and str(r["text"]).length() > 40, "no open slots: %s" % r["text"])
		titles[r["title"]] = true
	check(titles.size() >= 6 and titles.has("Travelling merchant") and titles.has("Travelling folk"), "merchants, travelling folk … (%s)" % [titles.keys()])
	check(not titles.has("Trading ship"), "no ships on land")
	eq(AtlasMeet.generate({"mood": "friendly", "seed": 3}), AtlasMeet.generate({"mood": "friendly", "seed": 3}), "the same seed gives the same")
	for s in 20:
		var w := AtlasMeet.generate({"mood": "neutral", "water": true, "seed": s})
		check(str(w["title"]) in ["Driftwood and a chest", "Calm"], "on the water")
	var merchant := {}
	for s in 60:
		merchant = AtlasMeet.generate({"mood": "friendly", "seed": s})
		if merchant["title"] == "Travelling merchant":
			break
	check(str(merchant["text"]).contains("**Goods**") and merchant["npc"]["kind"] == "npc", "a merchant has goods and a name")
	var pool := [{"ref": "x", "name": "Wolf", "cr": "1/4", "cr_num": 0.25, "xp": 50, "src": "", "type": "beast", "envs": ["forest"]}, {"ref": "y", "name": "Crab", "cr": "1/4", "cr_num": 0.25, "xp": 50, "src": "", "type": "beast", "envs": ["coastal"]}]
	var h := AtlasMeet.generate({"mood": "hostile", "terrain": "forest", "levels": [3, 3, 3], "pool": pool, "seed": 1})
	check((h["groups"] as Array).size() == 1 and h["groups"][0]["name"] == "Wolf" and not str(h["rating"]).is_empty(), "enemies that live in the forest (%s)" % [h["groups"]])
	h = AtlasMeet.generate({"mood": "hostile", "terrain": "desert", "levels": [3, 3, 3], "pool": pool, "seed": 1})
	check(not (h["groups"] as Array).is_empty(), "nobody is marked for the desert: anybody")
	h = AtlasMeet.generate({"mood": "hostile", "pool": [], "seed": 1})
	check(not str(h["text"]).is_empty() and (h["groups"] as Array).is_empty(), "empty bestiary: the text stays")


func test_prepared() -> void:
	var region := AtlasLand.add_region(cid, mid, P([[0, 0], [0.4, 0], [0.4, 1], [0, 1]]))
	var anywhere := AtlasMeet.prepare(cid, {"title": "Old friend"})
	var there := AtlasMeet.prepare(cid, {"title": "Forest spirit", "where": str(region["id"]), "mood": "neutral"})
	AtlasMeet.prepare(cid, {"title": "Toll", "where": "route"})
	var names := func(pos: Vector2) -> Array: return AtlasMeet.fitting(cid, mid, pos).map(func(e: Dictionary) -> String: return e["title"])
	eq(names.call(Vector2(0.2, 0.5)), ["Old friend", "Forest spirit"], "what fits in the region")
	eq(names.call(Vector2(0.8, 0.5)), ["Old friend"], "and outside of it")
	there["used"] = 1
	eq(names.call(Vector2(0.2, 0.5)), ["Old friend"], "it happened already")
	there["repeat"] = true
	eq(names.call(Vector2(0.2, 0.5)).size(), 2, "unless it may happen again")
	var seen := {}
	for s in 40:
		seen[AtlasMeet.suggest(cid, mid, Vector2(0.2, 0.5), {"friendly": 100.0}, {"seed": s})["source"]] = true
	check(seen.has("prepared") and seen.has("generator"), "suggestions are prepared ones and new ones")
	Atlas.reread()
	eq(AtlasMeet.list(cid).size(), 3, "saved")
	Store.write_text(Atlas.path(cid), FileAccess.get_file_as_string(Atlas.path(cid)).replace("\"mood\": \"neutral\"", "\"mood\": \"odd\""))
	Atlas.reread()
	eq(AtlasMeet.list(cid)[1]["mood"], "neutral", "odd mood")
	AtlasMeet.remove(cid, str(anywhere["id"]))
	eq(AtlasMeet.list(cid).size(), 2, "removed")
	Atlas.undo(cid)
	eq(AtlasMeet.list(cid).size(), 3, "undo")


func test_decision() -> void:
	for e: Dictionary in AtlasMeet.list(cid).duplicate():
		AtlasMeet.remove(cid, str(e["id"]))
	var mine := AtlasMeet.prepare(cid, {"title": "Old friend", "text": "She has news.", "mood": "friendly"})
	for r: Dictionary in AtlasLand.regions_of(cid, mid).duplicate():
		AtlasLand.remove(cid, str(r["id"]))
	Atlas.get_map(cid, mid)["wild"] = {"table_id": "", "chance": 50.0, "friendly": 100.0}
	Atlas.save(cid)
	AtlasTrip.set_out(cid, mid, P([[0.1, 0.8], [0.7, 0.8]]))
	var day: Dictionary = AtlasTrip.go(cid, 1.0, true, {"d100": [90, 10], "seed": 1})[-1]
	eq([(AtlasTrip.of(cid)["log"] as Array).size(), day["hit"], day["decided"], mine["used"]], [2, true, "", 0], "a hit is only a suggestion")
	AtlasTrip.decide(cid, day, false)
	check(AtlasTrip.encounter_text(day).begins_with("No encounter") and AtlasMeet.get_one(cid, str(mine["id"]))["used"] == 0, "the GM says no")
	AtlasTrip.go(cid, 1.0, false, {"d100": [10], "seed": 1})
	var log: Array = AtlasTrip.of(cid)["log"]
	AtlasTrip.go(cid, 1.0, false, {"d100": [90]})
	eq(log[2]["decided"], "no", "going on without a word: it did not happen")
	# put one on a quiet day
	day = log[3]
	AtlasTrip.set_encounter(cid, day, AtlasMeet.as_result(mine))
	eq([day["hit"], day["decided"], AtlasMeet.get_one(cid, str(mine["id"]))["used"], AtlasTrip.encounter_text(day)], [true, "yes", 1, "Old friend"], "the GM puts an encounter on a day")
	var sc := AtlasTrip.make_scene(cid, mid, day)
	eq([sc["title"], sc["kind"], sc["description"], (sc["encounter"] as Array).size()], ["Old friend", "social", "She has news.", 0], "its scene")
	eq(Atlas.get_place(cid, str(sc["place_id"]))["icon"], "tent", "on the map")
	# an own scene is used as it is, the second time a copy of it
	mine["repeat"] = true
	mine["scene_id"] = sc["id"]
	var own := AtlasTrip.make_scene(cid, mid, {"pos": [0.5, 0.5], "result": AtlasMeet.as_result(mine), "scene_id": ""})
	eq(own["id"], sc["id"], "own scene")
	mine["used"] = 2
	own = AtlasTrip.make_scene(cid, mid, {"pos": [0.5, 0.5], "result": AtlasMeet.as_result(mine), "scene_id": ""})
	check(own["id"] != sc["id"], "again: a copy")
	# no dice at all
	Atlas.state(cid)["travel"]["suggest"] = false
	eq(AtlasTrip.go(cid, 1.0, false, {"d100": [1]})[0]["hit"], false, "suggestions switched off")
	Atlas.state(cid)["travel"]["suggest"] = true
	# change the horse on the way
	var left := AtlasTrip.days_left(cid)
	Atlas.state(cid)["travel"]["means"] = "horse"
	check(AtlasTrip.days_left(cid) < left or left < 0.1, "on horseback the rest is shorter")
	Atlas.state(cid)["travel"]["means"] = "foot"
	AtlasTrip.stop_here(cid)


func _button(root: Node, text: String) -> Button:
	for b: Button in root.find_children("*", "Button", true, false):
		if b.text == text:
			return b
	failures += 1
	print("TEST FAIL: no button “%s”" % text)
	return Button.new()


func test_pages() -> void:
	var view := CampaignView.new()
	view.size = Vector2(1280, 780)
	add_child(view)
	await frames()
	view.open({"campaign_id": cid, "tab": "atlas"})
	await frames(6)
	var panel := (view.detail_panel() as CampaignDetailPanel).atlas
	panel.show_map(mid)
	panel.set_mode("meet")
	_button(panel._side, "New encounter").pressed.emit()
	var e := AtlasMeet.get_one(cid, panel.meet)
	check(not e.is_empty(), "a new one opens its page")
	_button(panel._side, "Hostile##encounter".get_slice("##", 0)).pressed.emit()
	eq(AtlasMeet.get_one(cid, panel.meet)["mood"], "hostile", "mood")
	_button(panel._side, "Create scene").pressed.emit()
	var sid := str(AtlasMeet.get_one(cid, panel.meet)["scene_id"])
	eq(Campaigns.find_scene(sid)["kind"], "combat", "own scene made")
	panel.set_mode("measure")
	eq(panel.meet, "", "back")
	# the dialog of a day
	AtlasTrip.set_out(cid, mid, P([[0.1, 0.8], [0.7, 0.8]]))
	AtlasTrip.go(cid, 1.0, false, {"d100": [99]})
	var day: Dictionary = AtlasTrip.of(cid)["log"][0]
	panel.set_mode("measure")
	_button(panel._side, "Add an encounter …")
	var got := {"r": {}}
	var dlg := AtlasMeetPanel.choose(panel, cid, mid, Vector2(0.2, 0.8), func(r: Dictionary) -> void: got["r"] = r)
	await frames()
	dlg.confirmed.emit()
	eq(got["r"]["source"], "prepared", "dialog: the first prepared one is chosen")
	AtlasTrip.set_encounter(cid, day, got["r"])
	await frames()
	_button(panel._side, "Play it now").pressed.emit()
	await frames(4)
	check(Play.is_running() and str(Play.active_scene()["id"]) == str(AtlasTrip.of(cid)["log"][0]["scene_id"]) and AtlasTrip.is_on(cid), "played at once, the journey waits")
	Play.stop()
	view.queue_free()
	await frames()
	# generators
	var enc := GenEncounters.new()
	enc.note_campaign = func() -> String: return cid
	enc.size = Vector2(1100, 700)
	add_child(enc)
	await frames()
	enc.open({"section": "travel"})
	eq(enc.current_section(), "travel", "Generators → Encounters → On the road")
	var n := AtlasMeet.list(cid).size()
	_button(enc, "Keep for a journey").pressed.emit()
	eq(AtlasMeet.list(cid).size(), n + 1, "kept for a journey")
	enc.queue_free()
	await frames()
