extends Node
## Reviewer driver (pipeline lens, WINDOWED via tools/shot.sh): dd2vtt map + video map in editor / play / player window.
const IN := "/tmp/dmc-review-pipeline/in/"
const OUT := "/tmp/dmc-review-pipeline/"


func note(msg: String) -> void:
	print("R: " + msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_tree().root.get_texture().get_image().save_png(OUT + name)


func _wshot(name: String) -> void:
	await RenderingServer.frame_post_draw
	if Play.window != null:
		Play.window.get_texture().get_image().save_png(OUT + name)


func _import(p: String) -> Dictionary:
	Library.import_paths(PackedStringArray([p]), {})
	await frames(2)
	await Library.wait_idle()
	await frames(2)
	return Library.last_import_result()


func _video_state(v: MapView, label: String) -> void:
	for n: Variant in v.get("_images").values():
		var mi := n as MapImage
		if mi.is_video():
			var pb := mi.get_video()
			var f0 := pb.get_frame() if pb != null else -1
			await frames(30)
			var f1 := pb.get_frame() if pb != null else -1
			note("%s: video node=%s playing=%s frame %d -> %d (of %d) view.is_video_playing=%s bounds=%s" % [label, str(pb != null), str(mi.is_video_playing()), f0, f1, pb.get_frame_count() if pb != null else 0, str(v.is_video_playing()), str(mi.get_bounds())])
			return
	note("%s: NO video image node" % label)


func run() -> void:
	AudioServer.set_bus_mute(0, true)
	await Library.wait_idle()
	var r := await _import(IN + "Old Crypt.dd2vtt")
	var mid := str(r.get("primary_id", ""))
	note("uvtt map id=%s" % mid)
	App.navigate("map_editor", {"map_id": mid})
	await frames(40)
	await _shot("uvtt_editor.png")
	var camp := Campaigns.create_campaign("C")
	var sess := Campaigns.create_session(str(camp["id"]), "S")
	var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Crypt")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	App.navigate("play")
	await frames(20)
	var t := Model.token("Hero")
	t["kind"] = "pc"
	t["pos"] = [650.0, 350.0]
	Play.add_token(t)
	await frames(40)
	note("play env: darkness=%s fog=%s los=%s" % [str(Play.darkness()), str(Play.get("fog_enabled")), str(Play.get("los"))])
	await _shot("uvtt_play_gm.png")
	Play.open_player_preview(Vector2i(1200, 800))
	await frames(10)
	Play.set_tv_mode("fit") if Play.has_method("set_tv_mode") else null
	await frames(40)
	await _wshot("uvtt_play_tv_door_closed.png")
	# open the closed door (wall index 4)
	var door_id := ""
	for w: Dictionary in Play.active_map()["walls"]:
		if Store.i(w["door"]) == 1 and Store.i(w["door_state"]) == 0:
			door_id = str(w["id"])
	note("toggle door %s -> %s" % [door_id, str(Play.toggle_door(door_id))])
	await frames(40)
	await _wshot("uvtt_play_tv_door_open.png")
	Play.close_player_window()
	Play.stop()
	await frames(10)

	# ---------------- video
	r = await _import(IN + "cave 16x9.mp4")
	var vid := str(r.get("primary_id", ""))
	var vit := Library.get_item(vid)
	note("video item: %s kind=%s meta w/h=%s/%s" % [vid, vit.get("kind"), str(vit["meta"].get("w")), str(vit["meta"].get("h"))])
	# drive the real dialog of the library view
	App.navigate("library")
	await frames(20)
	var lv: Node = null
	for n in get_tree().root.find_children("*", "Control", true, false):
		if n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("library_view.gd"):
			lv = n
	lv.call("_map_from_image", vid)
	await frames(10)
	var dlg: ConfirmationDialog = null
	for c in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
		if (c as ConfirmationDialog).visible:
			dlg = c
	note("dialog: %s" % (dlg.title if dlg != null else "NONE"))
	await _shot("video_dialog.png")
	if dlg != null:
		dlg.get_ok_button().pressed.emit()
		dlg.confirmed.emit()
	await frames(10)
	var vmap := ""
	for it in Library.query({"kind": "map"}):
		if str(it["name"]).begins_with("cave"):
			vmap = str(it["id"])
	note("video map id=%s doc size=%s images=%s" % [vmap, str(Library.load_doc(vmap).get("size")), str(Library.load_doc(vmap).get("images"))])
	App.navigate("map_editor", {"map_id": vmap})
	await frames(30)
	var ed: Node = null
	for n in get_tree().root.find_children("*", "Control", true, false):
		if n is MapEditorView:
			ed = n
	await _video_state((ed as MapEditorView).view, "EDITOR")
	await _shot("video_editor.png")
	var sc2 := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Cave")
	sc2["map_id"] = vmap
	Campaigns.save_scene(sc2)
	Play.start_scene(sc2)
	App.navigate("play")
	await frames(30)
	await _video_state(Play.get_view(), "PLAY")
	await _video_state((ed as MapEditorView).view, "EDITOR while hidden")
	await _shot("video_play_gm.png")
	Play.open_player_preview(Vector2i(1200, 800))
	await frames(40)
	await _wshot("video_play_tv.png")
	# GM navigates away from play: the TV must keep playing
	App.navigate("dashboard")
	await frames(20)
	await _video_state(Play.get_view(), "PLAY (GM on dashboard, TV open)")
	Play.close_player_window()
	await frames(20)
	await _video_state(Play.get_view(), "PLAY (GM on dashboard, TV closed)")
	Play.stop()
	await frames(10)
	note("after stop: continuous=%s" % str(App.get("_continuous") if App.get("_continuous") != null else "?"))
	note("DONE")
