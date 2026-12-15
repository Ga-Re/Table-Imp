extends Node
## Screenshot driver for tools/shot.sh (visual verification of the asset editor).
##   AE_SHOT=<scenario> [AE_MIN=1] tools/shot.sh asset_editor /tmp/dmc-shots-asset_editor/x.png 40 '{}' res://tests/asset_editor_shot.gd
## Scenarios: start | fackel (default) | sprite | light | sound | particles | occluder | multi | empty | bright
## wave 5: switches (torch template, asset level) | flame_off (torch, flame off in the preview)
##         | blocker (fireplace, sound blocker selected, test figure behind it) | soundw5 (new sound block)
## AE_MIN=1: window at the minimum size (1100x680 logical) with the sidebar collapsed.


func run() -> void:
	var scenario := OS.get_environment("AE_SHOT")
	if scenario.is_empty():
		scenario = "fackel"
	if OS.get_environment("AE_MIN") == "1":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		for i in 10:
			await get_tree().process_frame
	await Library.wait_idle()
	for i in 5:
		await get_tree().process_frame
	var view := _find_view()
	if view == null:
		print("SHOT DRIVER: asset editor view not found")
		return
	if scenario == "start":
		view.call("show_start")
		_keep_drawing()
		return
	if scenario == "empty":
		view.call("new_asset")
		_keep_drawing()
		return
	match scenario:
		"occluder":
			view.call("new_from_template", "kamin")
		"switches", "flame_off", "soundw5":
			view.call("new_from_template", "torch")
		"blocker":
			view.call("new_from_template", "fireplace")
		_:
			App.navigate("asset_editor", {"asset_id": "starter-asset-fackel"})
	for i in 6:
		await get_tree().process_frame
	var session: AssetSession = view.get("session")
	if session == null:
		print("SHOT DRIVER: no session")
		return
	var canvas: AssetCanvas = view.get("canvas")
	var pick := func(type: String) -> void:
		for c: Dictionary in session.components():
			if c["type"] == type:
				session.select([c["id"]])
				return
	match scenario:
		"sprite", "light", "particles":
			pick.call(scenario)
		"sound":
			pick.call("sound")
			view.call("_set_toggle", "figure", true)
			canvas.test_pos = Vector2(2.0, 1.0)
			canvas.set_test_figure(true)
		"occluder":
			pick.call("occluder")
			view.call("_set_toggle", "wall", true)
		"multi":
			session.select_all()
		"bright":
			view.call("_set_toggle", "dark", false)
		"switches":
			session.clear_selection()
		"flame_off":
			canvas.set_preview_switch(AssetDoc.FLAME_SWITCH, false)
			pick.call("light")
		"blocker":
			pick.call("sound_blocker")
			view.call("_set_toggle", "figure", true)
			canvas.test_pos = Vector2(0.5, -2.0)
			canvas.set_test_figure(true)
		"soundw5":
			var comps: AssetComponentList = view.get("components")
			(comps.blocks["sound"] as Button).pressed.emit()
			await get_tree().process_frame
			session.set_prop(str(session.primary()["id"]), "sound.asset_id", "starter-snd-wind", "", true)
			view.call("_set_toggle", "figure", true)
			canvas.test_pos = Vector2(2.0, 1.5)
			canvas.set_test_figure(true)
	for i in 4:
		await get_tree().process_frame
	canvas.fit_content(false)
	_keep_drawing()


## tools/shot.gd waits for RenderingServer.frame_post_draw, which never comes in low-processor mode
## when the view is idle (e.g. start screen, extinguished torch): keep redrawing for the shot.
func _keep_drawing() -> void:
	App.set_continuous("asset_editor_shot", true)


func _find_view() -> Node:
	return _search(get_tree().root)


func _search(n: Node) -> Node:
	if n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("asset_editor_view.gd"):
		return n
	for c in n.get_children():
		var r := _search(c)
		if r != null:
			return r
	return null
