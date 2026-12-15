extends Node
## Visual driver of the audio mixer (Sound tab of the play view):
##   tools/shot.sh play /tmp/x.png 30 '{"min": true, "scroll": 0}' res://tests/audio_shot.gd
## Seeds a scene with a playlist, three ambience layers (one random), scene pads + favourites, starts it and
## opens the Sound tab. "min": window at the minimum size (1100x680 logical); "scroll": px of the mixer scroll.


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	var a := OS.get_cmdline_user_args()
	var raw: Variant = JSON.parse_string(a[3]) if a.size() > 3 else {}
	var args: Dictionary = raw if raw is Dictionary else {}
	if bool(args.get("min", false)):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(1100), UI.s(680))
		await _frames(10)
	await Library.wait_idle()
	var real: Array[String] = []
	for it in Library.query({"kind": "sound", "sort": "name"}):
		real.append(str(it["id"]))
	var mk := func(name: String, cat: String) -> String: return str(Library.create_item("sound", name, {"category": cat})["id"])
	var m1: String = mk.call("Tavern Song", "music")
	var m2: String = mk.call("Battle Drums", "music")
	var m3: String = mk.call("Sad Lute", "music")
	var rain: String = real[0] if real.size() > 0 else mk.call("Rain", "ambience")
	var fire: String = real[1] if real.size() > 1 else mk.call("Fire", "ambience")
	var drip: String = real[2] if real.size() > 2 else mk.call("Dripping", "ambience")
	var door: String = mk.call("Door Creak", "sfx")
	var sword: String = mk.call("Sword Clash", "sfx")
	var roar: String = mk.call("Dragon Roar", "sfx")
	var thunder: String = mk.call("Thunder", "sfx")
	var c := Campaigns.create_campaign("Audio Demo")
	var s := Campaigns.create_session(str(c["id"]), "Session 1")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "The Prancing Pony")
	sc["playlist"] = [m1, m2, m3]
	var l1 := Model.ambience_layer(rain)
	var l2 := Model.ambience_layer(fire)
	l2["volume"] = 0.45
	var l3 := Model.ambience_layer(drip)
	l3["random"] = true
	l3["interval_min"] = 20.0
	l3["interval_max"] = 60.0
	sc["ambience"] = [l1, l2, l3]
	sc["soundboard"] = [door, sword, roar, thunder]
	Campaigns.save_scene(sc)
	Play.audio.add_pad(thunder, true)
	Play.audio.add_pad(fire, true)
	var dock := _find_dock(get_tree().root)
	if dock != null:
		dock.current_tab = 3
	Play.start_scene(sc)
	await _frames(10)
	if real.size() > 0:
		Play.audio.play_music(real[real.size() - 1])
	Play.audio.board.set_loop(fire, true)
	await _frames(20)
	var sp := _find_scroll(get_tree().root)
	if sp != null:
		sp.scroll_vertical = int(args.get("scroll", 0))
	await _frames(5)


func _find_dock(n: Node) -> TabContainer:
	if n is TabContainer and n.get_node_or_null("sound") != null:
		return n
	for ch in n.get_children():
		var r := _find_dock(ch)
		if r != null:
			return r
	return null


func _find_scroll(n: Node) -> ScrollContainer:
	if n is PlaySoundPanel:
		for ch in n.get_children():
			if ch is ScrollContainer:
				return ch
	for ch in n.get_children():
		var r := _find_scroll(ch)
		if r != null:
			return r
	return null
