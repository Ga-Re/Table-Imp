extends Node
## Visual driver for the campaign view (ARCHITECTURE §6b). One windowed run saves several PNGs:
##   DMC_SHOT_SET=a tools/shot.sh campaigns /tmp/dmc-shots-campaign/last.png 10 '{}' res://tests/campaign_shot_driver.gd
## Sets: a = welcome, campaign, session   b = scene tabs (filled)   c = scene tabs (empty) + states
##       d = click-through of the main flows (prints SCRIPT ERRORs if any)   e = narrow window
var OUT: String = OS.get_environment("DMC_SHOT_OUT") if OS.has_environment("DMC_SHOT_OUT") else "/tmp/dmc-shots-campaign/"

var view: CampaignView


func _find_view(node: Node) -> CampaignView:
	if node is CampaignView:
		return node
	for c in node.get_children():
		var v := _find_view(c)
		if v != null:
			return v
	return null


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 8) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png(OUT + name + ".png")
	print("SNAP ", name, " ", img.get_size())


func scroll_to(panel: Node, ratio: float) -> void:
	for sc in panel.find_children("*", "ScrollContainer", true, false):
		var s := sc as ScrollContainer
		if s.is_visible_in_tree() and s.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
			s.scroll_vertical = int(s.get_v_scroll_bar().max_value * ratio)


func tabs() -> TabContainer:
	return view.detail_panel().find_children("*", "TabContainer", true, false)[0]


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	var which := OS.get_environment("DMC_SHOT_SET")
	if which.is_empty():
		which = "a"
	view = _find_view(get_tree().root)
	await Library.wait_idle()
	await frames(4)
	if which == "a":
		await snap("a0_welcome")
	var seed: Dictionary = load("res://tests/campaign_shot_seed.gd").seed_all()
	var c: Dictionary = seed["campaign"]
	var sessions: Array = seed["sessions"]
	var scenes: Dictionary = seed["scenes"]
	await frames(10)
	match which:
		"a":
			view.select_campaign(str(c["id"]))
			await snap("a1_campaign_top", 30)
			scroll_to(view.detail_panel(), 0.5)
			await snap("a2_campaign_mid")
			scroll_to(view.detail_panel(), 1.0)
			await snap("a3_campaign_bottom")
			view.select_session(str(c["id"]), str(sessions[1]["id"]))
			await snap("a4_session_top", 30)
			scroll_to(view.detail_panel(), 0.55)
			await snap("a5_session_mid")
			scroll_to(view.detail_panel(), 1.0)
			await snap("a6_session_bottom")
			view.select_session(str(c["id"]), str(sessions[3]["id"]))
			await snap("a7_session_empty", 12)
			view.select_campaign(str(seed["campaign2"]["id"]))
			await snap("a8_campaign_small", 12)
		"b":
			view.select_scene(scenes["entrance"])
			for n in 6:
				tabs().current_tab = n
				await snap("b%d_scene_tab" % n, 40 if n == 1 else 14)
			tabs().current_tab = 0
			scroll_to(view.detail_panel(), 1.0)
			await snap("b6_scene_overview_bottom")
			tabs().current_tab = 5
			scroll_to(view.detail_panel(), 1.0)
			await snap("b7_scene_notes_bottom")
		"c":
			view.select_scene(scenes["empty"])
			for n in 6:
				tabs().current_tab = n
				await snap("c%d_scene_empty_tab" % n, 10)
			view.select_scene(scenes["shaft"])
			tabs().current_tab = 1
			await snap("c6_scene_map_missing", 10)
			view.select_scene(scenes["cult"])
			tabs().current_tab = 1
			await snap("c7_scene_map_video", 20)
		"d":
			await _click_through(c, sessions, scenes)
		"f":
			await _wave5(scenes)
		"g":
			get_window().mode = Window.MODE_WINDOWED
			get_window().size = Vector2i(UI.s(1100), UI.s(680))
			await frames(10)
			await _wave5(scenes, "g")
		"e":
			get_window().mode = Window.MODE_WINDOWED
			get_window().size = Vector2i(UI.s(1100), UI.s(680))
			await frames(10)
			view.select_campaign(str(c["id"]))
			await snap("e0_narrow_campaign", 20)
			view.select_session(str(c["id"]), str(sessions[1]["id"]))
			await snap("e1_narrow_session", 14)
			view.select_scene(scenes["entrance"])
			for n in [0, 2, 3, 4]:
				tabs().current_tab = n
				await snap("e%d_narrow_scene_tab" % (n + 2), 14)


## Wave 5: encounter tools, music & ambience editor, table roll result, tree folding.
func _wave5(scenes: Dictionary, prefix: String = "f") -> void:
	view.select_scene(scenes["entrance"])
	tabs().current_tab = SceneDetailPanel.TAB_ENCOUNTER
	await snap(prefix + "0_encounter", 20)
	tabs().current_tab = SceneDetailPanel.TAB_MUSIC
	await snap(prefix + "1_music_top", 20)
	scroll_to(view.detail_panel(), 0.5)
	await snap(prefix + "2_music_mid", 8)
	scroll_to(view.detail_panel(), 1.0)
	await snap(prefix + "3_music_bottom", 8)
	view.select_scene(scenes["empty"])
	tabs().current_tab = SceneDetailPanel.TAB_ENCOUNTER
	await snap(prefix + "4_encounter_empty", 12)
	tabs().current_tab = SceneDetailPanel.TAB_MUSIC
	await snap(prefix + "5_music_empty", 12)
	# roll result (a native dialog in the app: its content is shown inside the view here)
	var gob := EnemyDB.create_custom("Goblin-Späher")
	var t := EncounterTables.create("Stollen bei Nacht", "Mine")
	var r := Model.encounter_table_row("enemies")
	r["weight"] = 12
	r["text"] = "Die Goblins tragen erbeutete Grubenlampen."
	r["enemies"] = [{"ref": "lib:" + str(gob["id"]), "name": "Goblin-Späher", "qty": "1d4+1"}]
	var r2 := Model.encounter_table_row("text")
	r2["weight"] = 8
	r2["text"] = "Ein Steinschlag versperrt den Rückweg."
	t["rows"] = [r, r2]
	EncounterTables.save(t)
	var box := VBoxContainer.new()
	box.custom_minimum_size = UI.sv(460, 220)
	CampaignTableRoll.fill(box, EncounterGen.roll_table(t, {"face": 5, "levels": [3, 3, 3, 4]}), t)
	var pnl := UI.panel(UI.margin(box, 16), "Card")
	view.add_child(pnl)
	pnl.position = UI.sv(380, 140)
	await snap(prefix + "6_roll_result", 10)
	pnl.queue_free()
	# tree folding mid-animation
	var tree := view.tree()
	tree.animate_folds = true
	var s_item: TreeItem = null
	for it: TreeItem in tree.get("_items").values():
		if str(it.get_metadata(0).get("kind", "")) == "session" and it.get_child_count() >= 3:
			s_item = it
			break
	if s_item != null:
		s_item.collapsed = false
		await frames(4)
		s_item.collapsed = true
		await frames(3)
		await RenderingServer.frame_post_draw
		get_tree().root.get_texture().get_image().save_png(OUT + prefix + "7_tree_folding.png")
		await frames(30)
		s_item.collapsed = false
		await frames(30)


func _press_all(root: Node, skip: Array) -> int:
	var n := 0
	for b in root.find_children("*", "Button", true, false):
		var btn := b as Button
		if not is_instance_valid(btn) or not btn.is_visible_in_tree() or btn.disabled:
			continue
		var label := btn.text + "|" + btn.tooltip_text
		var skipped := false
		for s: String in skip:
			if label.contains(s):
				skipped = true
		if skipped or btn is OptionButton or btn is ColorPickerButton or btn is MenuButton:
			continue
		n += 1
	return n


func _click_through(c: Dictionary, sessions: Array, scenes: Dictionary) -> void:
	var cid := str(c["id"])
	# create / rename / duplicate / reorder / move / delete through the public handlers
	var nc := view.create_campaign("Testlauf")
	var ns := view.new_session(str(nc["id"]))
	var sc1 := view.create_scene(str(nc["id"]), str(ns["id"]), "Erste Szene", "combat")
	var sc2 := view.create_scene(str(nc["id"]), str(ns["id"]), "Zweite Szene")
	await frames()
	view.apply_rename(view.meta_for("scene", sc1), "Umbenannt")
	view.shift_scene(sc2, -1)
	var dup := view.duplicate_item(view.meta_for("scene", sc2))
	await frames()
	var ns2 := view.new_session(str(nc["id"]))
	view.move_scene_to(dup, str(ns2["id"]))
	view.drop(view.meta_for("scene", sc1), view.meta_for("session", ns2), 0)
	view.drop(view.meta_for("session", ns2), view.meta_for("session", ns), -1)
	await frames()
	view.start_session(ns2)
	await frames()
	view.finish_session(ns2)
	view.duplicate_item(view.meta_for("session", ns2))
	view.duplicate_item(view.meta_for("campaign", nc))
	await frames()
	view.apply_delete(view.meta_for("scene", sc2))
	view.apply_delete(view.meta_for("session", ns))
	view.apply_delete(view.meta_for("campaign", nc))
	await frames()
	for meta: Dictionary in [view.meta_for("campaign", c), view.meta_for("session", sessions[1]), view.meta_for("scene", scenes["entrance"])]:
		print("MENU ", meta["kind"], " ", view.menu_items(meta).size())
	# session panel handlers
	view.select_session(cid, str(sessions[1]["id"]))
	await frames()
	var sp: Object = view.detail_panel()
	sp.get("_check_add").text = "Snacks besorgen"
	sp.call("_add_check")
	sp.call("_shift_check", -1, 5)
	await frames()
	sp.call("_remove_check", sessions[1]["prep_checklist"][0])
	await frames()
	sp.call("_reopen")
	await frames()
	# scene panel handlers
	view.select_scene(scenes["entrance"])
	await frames()
	var p: Object = view.detail_panel()
	var scene: Dictionary = scenes["entrance"]
	p.call("_shift_list", 1, "handouts", 0, Callable(p, "_fill_handouts"))
	await frames()
	p.call("_show_handout", scene["handouts"][0])
	p.call("_remove_handout", scene["handouts"][3])
	await frames()
	p.call("_add_manual_entry")
	p.call("_duplicate_entry", scene["encounter"][0])
	await frames()
	p.call("_remove_entry", scene["encounter"][1])
	await frames()
	var au: SceneAudioEditor = p.call("audio_editor")
	au.toggle_preview(str(scene["playlist"][0]))
	await frames(10)
	au.call("_shift", 1, "playlist", 0)
	await frames()
	au.call("_remove", "playlist", 4)
	au.toggle_mix()
	await frames(10)
	au.set_layer_volume(0, 0.5)
	au.set_layer_random(0, true)
	await frames(10)
	p.call("_stop_audio")
	await frames()
	p.call("_set_map", "")
	await frames()
	p.call("_set_map", str(scenes["spider"]["map_id"]))
	await frames()
	p.get("_note_ed").text = "Neuer Text"
	p.call("_on_primary_note_changed", "Neuer Text")
	await frames()
	view.start_scene(scene)
	await frames(10)
	App.navigate("campaigns", {"scene_id": scene["id"]})
	await frames(10)
	# filter
	view.get("_search").text = "spinne"
	view.call("_apply_filter")
	await snap("d0_filter", 6)
	view.get("_search").text = "gibtsnicht"
	view.call("_apply_filter")
	await snap("d1_filter_none", 6)
	view.get("_search").text = ""
	view.get("_hide_done").button_pressed = true
	await snap("d2_hide_done", 6)
	view.get("_hide_done").button_pressed = false
	view.flush()
	print("CLICK THROUGH DONE")
