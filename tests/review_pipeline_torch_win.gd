extends Node
## Reviewer driver (pipeline lens, WINDOWED via tools/shot.sh): torch in live play — flicker, particles, audio.
const IN := "/tmp/dmc-review-pipeline/in/"
const OUT := "/tmp/dmc-review-pipeline/"


func note(msg: String) -> void:
	print("R: " + msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func _composite(v: MapView) -> MapComposite:
	for o: Variant in v.get("_objects").values():
		if (o as MapObject).composite != null:
			return (o as MapObject).composite
	return null


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_tree().root.get_texture().get_image().save_png(OUT + name)


func run() -> void:
	AudioServer.set_bus_mute(0, true)
	await Library.wait_idle()
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.8, 0.5, 0.1, 1))
	img.save_png(IN + "torch_sprite.png")
	var spr := Library.import_file(IN + "torch_sprite.png")
	var snd := Library.import_file(IN + "fire.mp3")
	var doc := Model.composite("My torch")
	var c1 := Model.component("sprite")
	c1["sprite"]["asset_id"] = spr["id"]
	c1["sprite"]["width"] = 0.5
	var c2 := Model.component("light")
	var c3 := Model.component("sound")
	c3["sound"]["asset_id"] = snd["id"]
	var c4 := Model.component("particles")
	doc["components"] = [c1, c2, c3, c4]
	var item := Library.create_item("composite", "My torch", {"doc": doc})
	var aid := str(item["id"])
	var map := Model.map("Torch map", 3000, 2000)
	map["environment"]["darkness"] = 0.9
	var o := Model.map_object(aid)
	o["pos"] = [1000.0, 1000.0]
	(map["objects"] as Array).append(o)
	var w := Model.wall("solid")
	w["points"] = [[1300.0, 500.0], [1300.0, 1500.0]]
	(map["walls"] as Array).append(w)
	var mitem := Library.create_item("map", "Torch map", {"doc": map})
	var camp := Campaigns.create_campaign("C")
	var sess := Campaigns.create_session(str(camp["id"]), "S")
	var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Scene")
	sc["map_id"] = mitem["id"]
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	await frames(10)
	var pv := Play.get_view()
	var t := Model.token("Hero")
	t["pos"] = [800.0, 1000.0]
	Play.add_token(t)
	await frames(30)
	var comp := _composite(pv)
	var s := comp.sounds[0]
	var l := comp.lights[0]
	var pl: PointLight2D = null
	for ch in l.get_children():
		if ch is PointLight2D:
			pl = ch
	var es := []
	for i in 8:
		await frames(4)
		es.append(snappedf(pl.energy, 0.001) if pl != null else -1.0)
	note("PLAY VIEW: light energies=%s scale=%s view_processing=%s" % [str(es), str(pl.texture_scale if pl != null else 0), str(pv.is_processing())])
	note("PLAY VIEW: sound gain=%.3f playing=%s; particles emitting=%s" % [s.current_gain(), str(s.is_playing()), str(comp.particles[0].emitting)])
	await _shot("torch_play.png")
	# move away
	pv.move_token(str(t["id"]), Vector2(100, 100))
	await frames(50)
	note("PC far away: gain=%.3f playing=%s" % [s.current_gain(), str(s.is_playing())])
	pv.move_token(str(t["id"]), Vector2(900, 1000))
	await frames(50)
	note("PC back: gain=%.3f playing=%s" % [s.current_gain(), str(s.is_playing())])
	# leave the play view while the scene runs (no player window)
	App.navigate("library")
	await frames(60)
	note("LEFT PLAY VIEW (scene running, no player window): gain=%.3f playing=%s view_processing=%s low_cpu_continuous=%s" % [s.current_gain(), str(s.is_playing()), str(pv.is_processing()), str(App.get("_continuous") if App.get("_continuous") != null else "?")])
	App.navigate("play")
	await frames(30)
	note("BACK IN PLAY VIEW: gain=%.3f playing=%s" % [s.current_gain(), str(s.is_playing())])
	Play.stop()
	await frames(60)
	var players := 0
	for n in get_tree().root.find_children("*", "AudioStreamPlayer", true, false):
		if (n as AudioStreamPlayer).playing:
			players += 1
	note("AFTER STOP: running=%s playing AudioStreamPlayers=%d view_processing=%s continuous=%s" % [str(Play.is_running()), players, str(pv.is_processing()), str(App.get("_continuous"))])
