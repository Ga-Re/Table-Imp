extends Node
## Start screen (December 2026): StartData (tiles, tours over the world map, party on a submap), StartMap, the view with
## its animated row of tiles (StartRow) and the guided setup (StartSetup).
var failures := 0


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: ", what)


func run() -> void:
	_order_and_time()
	_campaign_and_tour()
	await _view()
	await _campaign_background()
	_map_layers()
	await _setup()
	_check(MainShell().first_view() == "dashboard", "the app starts with the start screen by default")
	App.set_setting("start_screen", false)
	App.set_setting("last_view", "library")
	_check(MainShell().first_view() == "library", "start screen off: the view used last")
	App.set_setting("start_screen", true)


func MainShell() -> GDScript:
	return load("res://app/main.gd")


func _order_and_time() -> void:
	var stops := [{"name": "A", "pos": Vector2(0.1, 0.1)}, {"name": "far", "pos": Vector2(0.9, 0.9)}, {"name": "near", "pos": Vector2(0.15, 0.12)},
		{"name": "mid", "pos": Vector2(0.5, 0.5)}]
	var names := StartData.order(stops).map(func(s: Dictionary) -> String: return str(s["name"]))
	_check(names == ["A", "near", "mid", "far"], "round trip goes to the nearest place each time: %s" % [names])
	_check(StartData.nearest(stops, Vector2(0.52, 0.48)) == 3, "nearest stop")
	_check(StartData.nearest([], Vector2.ZERO) == -1, "no stops")
	_check(StartData.ago_text("2026-12-19", "2026-12-19") == I18n.t("Played today"), "played today")
	_check(StartData.ago_text("2026-12-18", "2026-12-19") == I18n.t("Played yesterday"), "yesterday")
	_check(StartData.ago_text("2026-12-13", "2026-12-19") == I18n.t("Played %d days ago") % 6, "6 days")
	_check(StartData.ago_text("2026-11-19", "2026-12-19") == I18n.t("Played %d weeks ago") % 4, "4 weeks")
	_check(StartData.ago_text("", "2026-12-19") == "", "no date")


func _campaign_and_tour() -> void:
	var w := Wiki.create_world("Ardmoor")
	var wid := str(w["id"])
	var c := Campaigns.create_campaign("Die Asche von Grauenfels", wid)
	var cid := str(c["id"])
	var c2 := Campaigns.create_campaign("Salz und Silber", wid)
	var s1 := Campaigns.create_session(cid, "Ankunft")
	s1["status"] = "done"
	s1["date"] = "2026-12-13"
	s1["summary"] = "Die Gruppe erreicht den Rabenfels."
	Campaigns.save_session(s1)
	var s2 := Campaigns.create_session(cid, "Der Turm")
	s2["date"] = "2026-12-24"
	Campaigns.save_session(s2)
	var info := StartData.campaign(Campaigns.get_campaign(cid))
	_check(str(info["recap"]) == "Die Gruppe erreicht den Rabenfels." and bool(info["recap_is_session"]), "recap from the last played session")
	_check(str((info["next_session"] as Dictionary).get("id", "")) == str(s2["id"]), "next session")
	_check(int(info["session_number"]) == Store.i(s2["number"]), "session number = the next one")
	_check(str(info["world_name"]) == "Ardmoor", "world name")
	_check(str(info["played"]) == "2026-12-13", "last played date")
	# world map with places; the party of c stands on the map of a place, the one of c2 on the world map
	Store.write_json(Atlas.world_path(wid), {"version": 2, "maps": [{"id": "wm", "name": "Ardmoor", "asset_id": "pic-1", "w": 1600, "h": 1000},
		{"id": "city", "name": "Grauenfels", "asset_id": "pic-2", "w": 800, "h": 800}],
		"places": [{"id": "p1", "map_id": "wm", "name": "Grauenfels", "pos": [0.26, 0.42], "submap_id": "city"},
			{"id": "p2", "map_id": "wm", "name": "Kalthafen", "pos": [0.48, 0.48]},
			{"id": "p3", "map_id": "wm", "name": "Silbermark", "pos": [0.76, 0.38]},
			{"id": "p4", "map_id": "city", "name": "Tavern", "pos": [0.5, 0.5]}]})
	Store.write_json(Atlas.path(cid), {"version": 2, "world_id": wid, "party": {"map_id": "city", "pos": [0.9, 0.1], "place_id": ""}})
	Store.write_json(Atlas.path(str(c2["id"])), {"version": 2, "world_id": wid, "party": {"map_id": "wm", "pos": [0.48, 0.48], "place_id": "p2"}})
	var t := StartData.tour(wid)
	_check(str(t.get("asset_id", "")) == "pic-1", "the world map is the tour's picture")
	_check((t["stops"] as Array).size() == 3, "only the places of the world map are stops")
	var pins := {}
	for p: Dictionary in t["pins"]:
		pins[str(p["cid"])] = p
	_check(pins.has(cid) and (pins[cid]["pos"] as Vector2).is_equal_approx(Vector2(0.26, 0.42)) and str(pins[cid]["label"]) == "Grauenfels",
		"a party on the map of a place stands at that place on the world map")
	_check(pins.has(str(c2["id"])) and str(pins[str(c2["id"])]["label"]) == "Kalthafen", "a party at a place of the world map")
	_check(StartData.tour("").is_empty(), "no world, no tour")
	var w2 := Wiki.create_world("Leer")
	_check(StartData.tour(str(w2["id"])).is_empty(), "a world without world map has no tour")
	var ws := StartData.worlds()
	var mine := ws.filter(func(x: Dictionary) -> bool: return str(x["id"]) == wid)
	_check(mine.size() == 1 and (mine[0]["campaign_names"] as Array).size() == 2, "world tile lists its campaigns")
	# finished campaigns only on demand
	var c3 := Campaigns.create_campaign("Alt", wid)
	c3["status"] = "finished"
	Campaigns.save_campaign(c3)
	_check(not StartData.campaigns().any(func(x: Dictionary) -> bool: return str(x["id"]) == str(c3["id"])), "finished campaigns hidden")
	var all := StartData.campaigns(true)
	_check(str(all[all.size() - 1]["id"]) == str(c3["id"]), "finished campaigns at the end when shown")
	_check(StartData.finished_count() >= 1, "finished count")
	var resume := StartData.resume_session(cid)
	_check(resume.is_empty(), "no scenes: nothing to continue")
	Campaigns.create_scene(cid, str(s2["id"]), "Szene 1")
	_check(str(StartData.resume_session(cid).get("id", "")) == str(s2["id"]), "continue in the next session")


func _view() -> void:
	var view: Control = (load("res://app/views/dashboard_view.gd") as GDScript).new()
	view.size = Vector2(1440, 900)
	add_child(view)
	view.call("open", {})
	await get_tree().process_frame
	await get_tree().process_frame
	var cards: Array = view.get("_cards")
	_check(cards.size() >= 2, "campaign tiles shown (%d)" % cards.size())
	_check(not str(view.get("_hero_key")).is_empty(), "the title area shows a campaign")
	# hover a tile: the title area follows
	var card: StartCard = cards[1]
	view.call("_on_hover", card.key)
	_check(str(view.get("_hero_key")) == card.key, "hovering a tile shows it in the title area")
	# worlds tab
	view.set("_tab", "w")
	view.call("_rebuild_header")
	view.call("_rebuild_cards")
	view.set("_hero_key", "")
	view.call("_show_default")
	_check(str(view.get("_hero_key")).begins_with("w:"), "worlds tab shows a world")
	_check((view.get("_cards") as Array).size() >= 1, "world tiles shown")
	# search filters the tiles
	var search: LineEdit = view.get("_search")
	var row: StartRow = view.get("_cards_box")
	var before := row.shown_keys().size()
	search.text = "zzz-nothing"
	view.call("_apply_filter")
	_check(row.shown_keys() == ["none", "new"], "search hides tiles that do not match, says so (%s)" % [row.shown_keys()])
	search.text = ""
	view.call("_apply_filter")
	_check(row.shown_keys().size() == before, "clearing the search shows the tiles again")
	# switching the tabs swaps the row (at once without motion)
	row.motion = false
	view.set("_tab", "c")
	row.replace(Callable(view, "_build_cards"))
	_check(row.keys().any(func(k: String) -> bool: return k.begins_with("c:")), "tab switch puts the campaign tiles in")
	view.queue_free()
	await get_tree().process_frame
	_check(not App.get("_continuous").has("start_screen"), "nothing draws continuously once the start screen is gone")


## The background a campaign chooses for itself (campaign settings).
func _campaign_background() -> void:
	var img := Image.create(64, 40, false, Image.FORMAT_RGB8)
	img.fill(Color("#35608a"))
	var path := App.cache_dir("start_test").path_join("bg.png")
	img.save_png(path)
	var pic := str(Library.import_file(path).get("id", ""))
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Eigener Hintergrund")
	var cid := str(c["id"])
	c["start_bg"] = "image"
	c["start_bg_asset"] = pic
	c["start_bg_blur"] = false
	Campaigns.save_campaign(c)
	var d := StartData.campaign(Campaigns.get_campaign(cid))
	_check(str(d["bg"]) == "image" and str(d["bg_asset"]) == pic and not bool(d["bg_blur"]), "the campaign's background choice is read")
	var view: Control = (load("res://app/views/dashboard_view.gd") as GDScript).new()
	view.size = Vector2(1440, 900)
	add_child(view)
	view.call("open", {})
	await get_tree().process_frame
	var m: StartMap = view.get("_map")
	var top := func() -> String:
		var live: Array = (m.get("_layers") as Array).filter(func(l: Dictionary) -> bool: return float(l["fade"]) > 0.0)
		return str((live.back() as Dictionary)["key"]) if not live.is_empty() else ""
	view.call("_show", "c:" + cid)
	for i in 30:
		if top.call() != "":
			break
		await get_tree().process_frame
	_check(top.call() == "pic:%s:sharp" % pic, "own picture, not blurred: the sharp picture is the background (%s)" % top.call())
	c["start_bg_blur"] = true
	Campaigns.save_campaign(c)
	await get_tree().process_frame
	view.call("_show", "c:" + cid)
	for i in 30:
		if top.call() == "pic:" + pic:
			break
		await get_tree().process_frame
	_check(top.call() == "pic:" + pic, "blur on: the blurred picture (%s)" % top.call())
	c["start_bg"] = "design"
	Campaigns.save_campaign(c)
	await get_tree().process_frame
	view.call("_show", "c:" + cid)
	_check(top.call() == "", "design only: no picture stays")
	c["start_bg"] = "cover"
	Campaigns.save_campaign(c)
	await get_tree().process_frame
	view.call("_show", "c:" + cid)
	_check(top.call() == "", "cover chosen without a cover image: the design's background")
	view.queue_free()
	Campaigns.delete_campaign(cid)
	await get_tree().process_frame


func _map_layers() -> void:
	var m := StartMap.new()
	m.size = Vector2(800, 500)
	add_child(m)
	var img := Image.create(64, 40, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var tex := ImageTexture.create_from_image(img)
	var b := StartMap.blurred(tex)
	_check(b != null and b.get_width() > 64, "blurred copy is drawn from a small picture")
	m.show_picture("x", b)
	_check((m.get("_layers") as Array).size() == 1, "a picture layer")
	m.show_none()
	_check(float(((m.get("_layers") as Array)[0] as Dictionary)["fade"]) < 0.0, "show_none fades the layers out")
	m.queue_free()


func _setup() -> void:
	App.set_setting("setup_draft", {})
	var st := StartSetup.new()
	st.size = Vector2(1440, 900)
	add_child(st)
	await get_tree().process_frame
	_check(str(st.state()["screen"]) == "path", "the setup begins with how to begin")
	st.call("_go_step", 2)
	_check(str(st.state()["screen"]) == "world", "no world name: the later steps stay closed")
	st.call("_next")
	_check(str(st.state()["screen"]) == "world", "Next without a name stays on the world step")
	st.state()["world"] = "Eldmark"
	st.state()["mood"] = "sea"
	st.call("_next")
	_check(str(st.state()["screen"]) == "rules", "a name opens the next step")
	st.state()["calendar"] = "lunar"
	st.call("_go_step", 2)
	st.state()["camp"] = "Der Schwur"
	st.state()["players"] = ["Kael", "Mira"]
	st.state()["session"] = "24.12.2026"
	st.call("_go_step", 3)
	var n := Campaigns.list_campaigns().size()
	var c: Dictionary = st.create()
	_check(Campaigns.list_campaigns().size() == n + 1, "the setup makes one campaign")
	var cid := str(c["id"])
	var w := Wiki.get_world(str(Campaigns.get_campaign(cid).get("world_id", "")))
	_check(str(w.get("name", "")) == "Eldmark", "the world has the typed name (%s)" % w.get("name", ""))
	_check(StartData.accent_of(w, str(w.get("id", ""))) == Color("#7fcadb"), "the mood colours the world")
	var info := StartData.campaign(Campaigns.get_campaign(cid))
	_check(info["color"] == Color("#7fcadb"), "the mood colours the campaign tile")
	_check((info["party"] as Array).size() == 2, "the players form the party until there are characters")
	_check(not (info["next_session"] as Dictionary).is_empty(), "the date makes the first session")
	_check(CampaignCalendar.has_calendar(cid), "the campaign has the chosen calendar")
	_check(str(st.state()["screen"]) == "done", "the done screen follows")
	_check(bool(App.get_setting("setup_done", false)) and not StartSetup.should_open(), "the setup does not open by itself again")
	var items := StartData.checklist(cid)
	_check(items.size() == 4 and bool(items[0]["done"]) and not bool(items[1]["done"]), "next steps: created, the world map is missing")
	st.queue_free()
	# continue later keeps what was typed
	var st2 := StartSetup.new()
	add_child(st2)
	st2.state()["world"] = "Halbfertig"
	st2.call("_later")
	_check(StartSetup.has_draft(), "continue later keeps a draft")
	st2.queue_free()
	var st3 := StartSetup.new()
	add_child(st3)
	_check(str(st3.state()["world"]) == "Halbfertig", "the draft comes back")
	st3.queue_free()
	App.set_setting("setup_draft", {})
	await get_tree().process_frame
