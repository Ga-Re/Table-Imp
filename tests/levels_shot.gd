extends Node
## Visual driver for multi-level maps (wave 7, KEY levels):
##   tools/shot.sh map_editor /tmp/dmc-shots-w7-levels/editor.png 120 '{"s": "editor"}' res://tests/levels_shot.gd
##   tools/shot.sh play /tmp/dmc-shots-w7-levels/play.png 120 '{"s": "play"}' res://tests/levels_shot.gd
## Scenarios ("s"): editor (tower level, ground floor dimmed below, Layers tab with the Levels section) |
## stairs (stairs tool on the ground floor, stairs gizmos) | inspector (a stair selected) | min (editor at the
## minimum window 1100 × 680) | play (GM view: level picker, token on stairs with "Go up" menu) |
## player (after the party went up: player preview of the tower level with its own fog).

const M := {}


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find(n: Node, cls: String) -> Node:
	if n.get_script() != null and (n.get_script() as Script).get_global_name() == cls:
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func _de() -> bool:
	return I18n.language == "de"


func _add(data: Dictionary, entries: Array) -> void:
	for e: Dictionary in entries:
		var key := str(MapView.ALL_ARRAYS[e["kind"]])
		if not (data.get(key) is Array):
			data[key] = []
		(data[key] as Array).append(e["data"])


func _room(data: Dictionary, a: Vector2, b: Vector2, floor_tex: String, wall_tex: String = "stone_wall") -> void:
	_add(data, MapBuild.building(PackedVector2Array([a, b]), {"floor": {"builtin": floor_tex}, "wall": {"builtin": wall_tex}}))


func _token(name: String, pos: Vector2, kind: String, color: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["color"] = color
	t["disposition"] = "hostile" if kind == "monster" else "friendly"
	return t


## Cellar · ground floor · tower (100 px cells, 24 × 16 cells), stairs between them.
func _map() -> Dictionary:
	var doc := Model.map(("Wachturm" if _de() else "Watchtower"), 2400, 1600)
	doc["terrain"]["enabled"] = false
	doc["environment"]["background"] = "#1d2b1f"
	MapLevels.migrate(doc)
	var ground := MapLevels.FIRST_ID
	MapLevels.find(doc, ground)["name"] = "Erdgeschoss" if _de() else "Ground floor"
	# ground floor: hall + guard room + tower base
	var g := MapLevels.data_of(doc, ground)
	_room(g, Vector2(300, 300), Vector2(1500, 1100), "wood_planks")
	_room(g, Vector2(1500, 500), Vector2(2100, 1100), "stone_tiles")
	_room(g, Vector2(1500, 300), Vector2(1900, 500), "stone_tiles")
	(g["tokens"] as Array).append(_token("Aria", Vector2(650, 650), "pc", "#e0a84a"))
	(g["tokens"] as Array).append(_token("Bram", Vector2(750, 750), "pc", "#5aa0e0"))
	(g["tokens"] as Array).append(_token("Cora", Vector2(650, 850), "pc", "#a06ae0"))
	var marker := _token(("Gruppe" if _de() else "Party"), Vector2(550, 750), "marker", "#ffffff")
	marker["vision"]["enabled"] = false
	var l := Model.light()
	l["pos"] = [900, 700]
	(g["lights"] as Array).append(l)
	# tower above
	var tower := MapLevels.add(doc, "Turm" if _de() else "Tower")
	var t := MapLevels.data_of(doc, str(tower["id"]))
	_room(t, Vector2(1500, 300), Vector2(2100, 900), "stone_tiles", "dark_wall")
	(t["tokens"] as Array).append(_token(("Wache" if _de() else "Guard"), Vector2(1950, 450), "monster", "#d04040"))
	# cellar below
	var cellar := MapLevels.add(doc, "Keller" if _de() else "Cellar", {"index": 0})
	var c := MapLevels.data_of(doc, str(cellar["id"]))
	_room(c, Vector2(300, 700), Vector2(1100, 1300), "cobblestone", "dark_wall")
	c["environment"]["darkness"] = 0.8
	c["environment"]["global_light"] = false
	MapLevels.add_stair_pair(doc, ground, Vector2(1650, 650), str(tower["id"]), Vector2(1650, 650), "stairs")
	MapLevels.add_stair_pair(doc, ground, Vector2(450, 950), str(cellar["id"]), Vector2(450, 950), "trapdoor")
	return doc


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var args: Dictionary = raw if raw is Dictionary else {}
	var scenario := str(args.get("s", "editor"))
	if scenario == "min":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		await _frames(8)
	await Library.wait_idle()
	MapTextures.synchronous = true
	var doc := _map()
	if scenario in ["play", "player"]:
		await _play(doc, scenario)
		return
	var ed: MapEditorView = _find(get_tree().root, "MapEditorView")
	if ed == null:
		print("ERROR: editor view not found")
		return
	var item := Library.create_item("map", str(doc["name"]), {"doc": doc})
	ed.open_map(str(item["id"]))
	await _frames(6)
	var tower := str(MapLevels.list(ed.doc)[2]["id"])
	match scenario:
		"stairs":
			ed.set_tool("stairs")
			ed.show_dock_tab("tool")
			ed.tool.on_move(Vector2(1000, 400), M)
		"inspector":
			var st: Array = ed.arr("stair")
			ed.select([{"kind": "stair", "id": str(st[0]["id"])}])
			ed.show_dock_tab("inspector")
		_:
			ed.levels.switch_level(tower)
			ed.view.show_level_below = true
			ed.show_dock_tab("layers")
	await _frames(4)
	ed.view.fit()
	await _frames(60)
	OS.low_processor_usage_mode = false   # shot.gd waits for a drawn frame


func _play(doc: Dictionary, scenario: String) -> void:
	var item := Library.create_item("map", str(doc["name"]), {"doc": doc})
	var camp := Campaigns.create_campaign("Levels")
	var s := Campaigns.create_session(str(camp["id"]), "Session 1")
	var sc := Campaigns.create_scene(str(camp["id"]), str(s["id"]), ("Der Wachturm" if _de() else "The watchtower"))
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	await _frames(20)
	var v := Play.get_view()
	var aria := ""
	for t in Play.tokens():
		if str((t as Dictionary).get("name", "")) == "Aria":
			aria = str(t["id"])
	Play.set_selected(aria)
	v.fit(false)
	await _frames(6)
	v.move_token(aria, Vector2(1650, 650))
	await _frames(20)
	if scenario == "player":
		var stair := v.stairs_under(Vector2(1650, 650))
		if not stair.is_empty():
			Play.run_item_action("token", aria, "level:" + stair[0])
		await _frames(10)
		v.set_player_preview(true)
		v.fit(false)
	await _frames(60)
	OS.low_processor_usage_mode = false   # shot.gd waits for a drawn frame
