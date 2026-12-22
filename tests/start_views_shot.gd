extends "res://tests/atlas_land_shot.gd"
## Visual driver: the start screen in every view and place, a hovered (tilted) tile, and Settings → Start screen.
##   C1_OUT=<dir> C1_SIZE=2880x1800 [SHOT_PLACE=half] tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/start_views_shot.gd


func run() -> void:
	App.set_continuous("start_views_shot", true)
	if not OS.get_environment("TT_LANG").is_empty():
		App.set_language(OS.get_environment("TT_LANG"))
	if not OS.get_environment("SHOT_LOOK").is_empty():
		AppLooks.apply(OS.get_environment("SHOT_LOOK"))
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	App.set_setting("setup_done", true)
	var pics: Array = []
	for f: String in ["world-map", "wiki-page", "play-wiki-cards", "wiki-graph"]:
		pics.append(str(Library.import_file(ProjectSettings.globalize_path("res://docs/screenshots/%s.png" % f)).get("id", "")))
	await Library.wait_idle()
	var worlds: Array = [str(Wiki.create_world("Ardmoor")["id"]), str(Wiki.create_world("Eldmark")["id"])]
	var names := ["Die Asche von Grauenfels", "Salz und Silber", "Fluch des Rabenturms", "Eisiger Norden", "Sturmkönigs Donner", "Tiefwasser",
		"Die verlorene Mine", "Grüne Mark", "Der Schwur"]
	for i in names.size():
		var c := Campaigns.create_campaign(names[i], worlds[i % 2])
		c["cover_asset"] = pics[i % 5] if i % 5 < 4 else ""
		c["pitch"] = "Die Gruppe erreicht den Rabenfels und findet im alten Turm die Karte des Alchemisten, der seit zwanzig Jahren als tot gilt."
		if i == 5:
			c["status"] = "paused"
		Campaigns.save_campaign(c)
		var s := Campaigns.create_session(str(c["id"]), "Ankunft")
		s["status"] = "done"
		s["date"] = "2026-12-%02d" % (20 - i)
		Campaigns.save_session(s)
	for n: String in ["Anna", "Bert", "Carla"]:
		Campaigns.save_player(Model.player(n))
	App.set_setting("start_favs", ["c:" + str(Campaigns.list_campaigns()[4]["id"])])
	App.navigate("dashboard")
	await get_tree().create_timer(1.5).timeout
	var only := OS.get_environment("SHOT_PLACE")          # one place only (several runs at once)
	var row: Node = get_tree().root.find_children("*", "StartRow", true, false)[0]
	while row != null and not row.has_method("open_setup"):
		row = row.get_parent()
	row.call("_on_setup_closed", "")                # the guided setup of an empty workspace
	for place: String in StartViews.PLACES:
		if not only.is_empty() and only != place:
			continue
		App.set_setting("start_place", place)
		for v: Array in StartViews.VIEWS:
			if place == "strip" and v[0] in ["large", "poster"]:
				continue
			App.set_setting("start_group", place == "side" and v[0] == "small")
			StartViews.set_view("c", str(v[0]))
			await get_tree().create_timer(0.9).timeout
			await _hover(1)
			await snap("%s_%s" % [place, v[0]])
	if only in ["strip", "side"]:
		return
	StartViews.set_view("p", "poster")
	App.set_setting("start_place", "half")
	App.navigate("dashboard", {"tab": "players"})
	await get_tree().create_timer(0.9).timeout
	await snap("players_poster")
	App.navigate("settings", {"tab": "start"})
	await get_tree().create_timer(1.5).timeout
	await snap("settings")


## The pointer near the lower right corner of the n-th tile shown.
func _hover(n: int) -> void:
	var view: Node = get_tree().root.find_children("*", "StartRow", true, false)[0]
	var cards := view.find_children("*", "StartCard", true, false)
	var card := cards[n] as Control
	var at := card.global_position + card.size * Vector2(0.86, 0.8)
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	Input.parse_input_event(e)
	await get_tree().create_timer(0.8).timeout
