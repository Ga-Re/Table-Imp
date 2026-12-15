extends Node
## Reviewer driver (journey lens), windowed: scene's map is replaced after it was played → stale fog.png?
##   tools/shot.sh dashboard /tmp/dmc-review-journey/fogswap_last.png 10 '{}' res://tests/review_journey_fogswap.gd
const OUT := "/tmp/dmc-review-journey/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func _map(name: String, with_marker: bool) -> String:
	var doc := Model.map(name, 2000, 1400)
	var room := Model.wall("solid")
	room["points"] = [[200, 200], [1000, 200], [1000, 900], [200, 900]]
	room["closed"] = true
	(doc["walls"] as Array).append(room)
	if with_marker:
		var m := Model.token("Party")
		m["kind"] = "marker"
		m["pos"] = [550, 550]
		(doc["tokens"] as Array).append(m)
	return str(Library.create_item("map", name, {"doc": doc})["id"])


func _pshot(name: String) -> void:
	await frames(20)
	await RenderingServer.frame_post_draw
	Play.window.get_texture().get_image().save_png(OUT + name + ".png")


func run() -> void:
	await Library.wait_idle()
	for with_marker: bool in [false, true]:
		var tag := "marker" if with_marker else "nomarker"
		var camp := Campaigns.create_campaign("Fog " + tag)
		var s := Campaigns.create_session(str(camp["id"]), "S")
		var sc := Campaigns.create_scene(str(camp["id"]), str(s["id"]), "Sc")
		sc["map_id"] = _map("A " + tag, with_marker)
		Campaigns.save_scene(sc)
		CampaignOps.start_scene(sc)
		await frames(20)
		Play.fog_reveal_all()
		await frames(30)
		Play.stop()
		await frames(10)
		print("RJ info : [%s] fog.png after playing map A: %s" % [tag, str(FileAccess.file_exists(Campaigns.scene_dir(sc).path_join("fog.png")))])
		# DM replaces the map of the scene (scene detail → "Choose another map")
		sc["map_id"] = _map("B " + tag, with_marker)
		Campaigns.save_scene(sc)
		CampaignOps.start_scene(sc)
		await frames(40)
		var v: MapView = Play.get_view()
		var far := Vector2(1700, 1200)
		print("RJ info : [%s] map B first start: far corner revealed=%s" % [tag, str(v.fog.is_revealed(far))])
		Play.stop()
		await frames(10)
		CampaignOps.start_scene(sc)
		await frames(40)
		v = Play.get_view()
		var leaked: bool = v.fog.is_revealed(far)
		print("RJ %s: [%s] map B second start: never-revealed far corner is still hidden (revealed=%s, visible to players=%s)" % ["FAIL " if leaked else "ok   ", tag, str(leaked), str(v.is_position_visible_to_players(far))])
		Play.open_player_preview(Vector2i(960, 540))
		await _pshot("fogswap_" + tag)
		Play.close_player_window()
		Play.stop()
		await frames(6)
	print("RJ DONE")
