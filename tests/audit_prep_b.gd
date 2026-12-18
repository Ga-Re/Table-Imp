extends "res://tests/atlas_land_shot.gd"
## UI audit driver B: play view (empty state, running scene, every dock tab, TV preview, no-map scene, scene editor).
##   AUDIT_TAG=x C1_OUT=<dir> C1_SIZE=1100x680 tools/shot.sh play <dir>/end.png 5 '{}' res://tests/audit_prep_b.gd

var tag := OS.get_environment("AUDIT_TAG")


func sh(n: String, vp: Viewport = null) -> void:
	await snap(tag + "_" + n, vp)


func _dock(node: Node) -> AppTabPages:
	if node is AppTabPages and (node as AppTabPages).page("initiative") != null and (node as AppTabPages).page("tv") != null:
		return node as AppTabPages
	for c in node.get_children():
		var f := _dock(c)
		if f != null:
			return f
	return null


func run() -> void:
	App.set_continuous("audit_b", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(int(sz.get_slice("x", 0))), UI.s(int(sz.get_slice("x", 1))))
	await get_tree().create_timer(0.6).timeout
	await Library.wait_idle()
	await sh("b01_play_empty")
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	Play.start_scene(d["scenes"][0])
	App.navigate("play")
	await get_tree().create_timer(0.8).timeout
	await sh("b02_play_started")
	var view: MapView = Play.get_view()
	var pcs: Array = []
	for t in Play.tokens():
		if str(t["kind"]) == "pc":
			pcs.append(t)
	if pcs.size() > 0:
		view.move_token(str(pcs[0]["id"]), Vector2(750, 950))
	view.fog_reveal_rect(Rect2(1900, 350, 450, 350))
	Play.mark_fog_dirty()
	Play.add_party_to_initiative()
	for e in Play.active_scene()["encounter"]:
		Play.spawn_entry(e, true, true, Vector2(2100, 800) if str(e["name"]) == "Oger" else Vector2(900, 1500), str(e["name"]) != "Oger")
	Play.initiative.start()
	Play.initiative.next_turn()
	var cs := Play.initiative.combatants
	if cs.size() > 2:
		Play.initiative.damage(str(cs[2]["id"]), 9)
		Play.initiative.toggle_condition(str(cs[2]["id"]), "Poisoned")
	var dock := _dock(get_tree().root)
	for i in dock.keys().size():
		var k: String = dock.keys()[i]
		if dock.is_page_hidden(k):
			continue
		dock.select(k)
		await get_tree().create_timer(0.25).timeout
		await sh("b03_dock_%d_%s" % [i, k])
	dock.select(dock.keys()[0])
	var pv: Node = get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.has_method("set_outliner_open") and n.has_method("open_calendar"))[0]
	pv.call("set_outliner_open", true)
	await get_tree().create_timer(0.3).timeout
	await sh("b04_outliner")
	pv.call("set_outliner_open", false)
	pv.get("tools").call("set_tool", "fog")
	await get_tree().create_timer(0.3).timeout
	await sh("b05_fog_tool")
	pv.get("tools").call("set_tool", "measure")
	await get_tree().create_timer(0.2).timeout
	await sh("b05_measure_tool")
	Play.set_tv_option("show_initiative", true)
	Play.open_player_preview(Vector2i(1280, 720))
	await get_tree().create_timer(1.0).timeout
	await sh("b06_tv", Play.window)
	await sh("b06_gm_with_tv")
	var pop: PopupPanel = PlayTvMenu.open(pv.get("_tv_open"))
	await get_tree().create_timer(0.3).timeout
	await sh("b07_tv_menu", pop)
	await sh("b07_tv_menu_main")
	pop.hide()
	Play.close_player_window()
	pv.call("set_world", true)
	await get_tree().create_timer(0.6).timeout
	await sh("b08_world")
	pv.call("set_world", false)
	Play.start_scene(d["scenes"][1])
	await get_tree().create_timer(0.6).timeout
	await sh("b09_nomap")
	App.navigate(MapEditorView.SCENE_EDITOR_VIEW, {"scene_id": str(d["scenes"][0]["id"])})
	await get_tree().create_timer(1.2).timeout
	await sh("b10_scene_editor")
	App.set_continuous("audit_b", false)
