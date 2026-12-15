extends "res://tests/atlas_land_shot.gd"
## Visual driver (links, slash menu, NPC actions, player display menu):
##   C1_OUT=<dir> C1_SIZE=1500x940 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/links_shot.gd


func type_into(rich: RichEditor, text: String) -> void:
	for chr in text:
		var e := InputEventKey.new()
		e.unicode = chr.unicode_at(0)
		e.pressed = true
		rich.call("_key", e)
	await get_tree().process_frame


func run() -> void:
	App.set_language("de")
	App.set_continuous("atlas_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	var cid := str(sc["campaign_id"])
	App.set_setting("campaigns_selection", {"campaign_id": cid})
	var mid := str(Atlas.add_map(cid, world_picture())["id"])
	var place := Atlas.add_place(cid, mid, Vector2(0.62, 0.55), "Alter Stollen")
	place["description"] = "Ein eingestürzter Stollen der Zwerge. Nachts brennt dort Licht."
	var npc := NpcStore.create("Mara Fährfrau", {"campaign_ids": [cid], "occupation": "Fährfrau", "appearance": "Wettergegerbt, eine Hand aus Holz.", "personality": "Wortkarg, ehrlich."})
	var a1 := NpcActions.blank("place")
	a1["place"] = cid + "/" + str(place["id"])
	var a2 := NpcActions.blank("give")
	a2["items"] = "Seil\nLaterne"
	a2["gold"] = 10.0
	var a3 := NpcActions.blank("quest")
	a3["title"] = "Die verlorene Fährglocke"
	npc["actions"] = [a1, a2, a3]
	NpcStore.save(npc)
	var note := Notes.create_note(cid, "Begegnung an der Fähre", {"body": "Die Gruppe trifft "})
	App.navigate("notes", {"note_id": str(note["id"])})
	await get_tree().create_timer(1.0).timeout
	var view: Node = get_tree().root.find_children("*", "MarkdownEditor", true, false).filter(func(n: Node) -> bool: return n.is_visible_in_tree())[0]
	var ed := view as MarkdownEditor
	ed.set_view("rich")
	var rich := ed.get_rich_editor()
	rich.grab_focus()
	rich.document.set_caret(rich.document.doc_end())
	await type_into(rich, " /mar")
	await snap("k1_slash")
	var e := InputEventKey.new()
	e.keycode = KEY_ENTER
	e.pressed = true
	rich.call("_key", e)
	await type_into(rich, "am Ufer. Sie erzählt vom /stoll")
	rich.call("_key", e)
	await type_into(rich, "und gibt ihnen ein Seil.")
	await snap("k2_links")
	var card := AppLinks.card(AppLinks.href("npc", str(npc["id"])))
	var pop := PanelContainer.new()
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.BORDER, 1.0, 10.0, 8.0))
	pop.add_child(card)
	pop.position = Vector2(500, 260)
	get_tree().root.add_child(pop)
	await snap("k3_card")
	pop.queue_free()
	var d := AppLinks.show(get_tree().root, AppLinks.href("npc", str(npc["id"])))
	await snap("k4_window", d)
	d.queue_free()
	App.navigate("people", {"npc_id": str(npc["id"])})
	await get_tree().create_timer(0.8).timeout
	var np: Node = get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("npc_panel.gd"))[0]
	(np as ScrollContainer).scroll_vertical = 1400
	await snap("k5_npc_page")
	Play.start_scene(sc)
	await get_tree().create_timer(0.8).timeout
	Play.open_player_preview(Vector2i(1280, 720))
	await get_tree().create_timer(0.5).timeout
	var pv: Node = get_tree().root.find_children("*", "PlayWorldMap", true, false)[0].get_parent().get_parent()
	while not pv.has_method("set_world"):
		pv = pv.get_parent()
	Play.set_blackout(false, "")
	var menu := PlayTvMenu.open(pv.get("_tv_open"))
	await snap("k6_tv_menu", menu)
	menu.hide()
	await snap("k7_topbar")
	var cal := PlayCalibrationQuick.open(pv)
	await snap("k8_calibrate", cal)
	await snap("k9_square", Play.window)
	cal.queue_free()
	Play.close_player_window()
	Play.stop()
	App.set_continuous("atlas_shot", false)
