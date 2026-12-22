extends Node
## Reviewer (xmod): consumers must survive dangling ids after deletes in other modules.
var failures := 0

func note(msg: String) -> void:
	print("XMOD: " + msg)

func _view(path: String) -> Control:
	var v: Control = (load(path) as GDScript).new()
	get_tree().root.add_child(v)
	v.size = Vector2(1600, 1000)
	return v

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func run() -> void:
	await Library.wait_idle()
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var p := App.cache_dir().path_join("x.png")
	img.save_png(p)
	var img_item: Dictionary = Library.import_file(p, {})
	note("import result keys: %s" % str(img_item.keys()))
	var imgs := Library.query({"kind": "image", "text": "x"})
	var image_id := ""
	for it in imgs:
		if str(it["name"]) == "x":
			image_id = it["id"]
	note("image id: " + image_id)
	var comp := Model.composite("Torch")
	var sp := Model.component("sprite"); sp["sprite"]["asset_id"] = image_id
	var snd := Model.component("sound"); snd["sound"]["asset_id"] = "nonexistent-sound"
	comp["components"] = [sp, Model.component("light"), snd]
	var comp_item := Library.create_item("composite", "Torch", {"doc": comp})
	var cre_item := Library.create_item("creature", "Gob", {"doc": Model.creature("Gob")})
	var pl := Model.player("Anna"); Campaigns.save_player(pl)
	var ch := Model.character("Hero"); ch["player_id"] = pl["id"]; ch["token_asset"] = image_id; ch["portrait_asset"] = image_id
	Campaigns.save_character(ch)

	var doc := Model.map("M", 2000, 1000)
	var mi := Model.map_image(image_id); (doc["images"] as Array).append(mi)
	var o1 := Model.map_object(comp_item["id"]); o1["pos"] = [300.0, 300.0]; (doc["objects"] as Array).append(o1)
	var o2 := Model.map_object(image_id); o2["pos"] = [500.0, 300.0]; (doc["objects"] as Array).append(o2)
	var t := Model.token("Hero"); t["character_id"] = ch["id"]; t["asset_id"] = image_id; t["pos"] = [400.0, 400.0]
	(doc["tokens"] as Array).append(t)
	var t2 := Model.token("Gob"); t2["creature_id"] = cre_item["id"]; t2["kind"] = "monster"; t2["pos"] = [600.0, 400.0]
	(doc["tokens"] as Array).append(t2)
	var s0 := Model.sound("nonexistent"); s0["pos"] = [400.0, 400.0]; (doc["sounds"] as Array).append(s0)
	var map_item := Library.create_item("map", "M", {"doc": doc})

	var c := Campaigns.create_campaign("C")
	c["character_ids"] = [ch["id"]]; c["player_ids"] = [pl["id"]]; c["cover_asset"] = image_id
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(c["id"], "S")
	var sc := Campaigns.create_scene(c["id"], s["id"], "Scene")
	sc["map_id"] = map_item["id"]
	var h := Model.handout("H"); h["asset_id"] = image_id
	var h2 := Model.handout("H2"); h2["note_id"] = "missing-note"
	sc["handouts"] = [h, h2]
	var en := Model.encounter_entry("Gob"); en["creature_id"] = cre_item["id"]; en["compendium_id"] = "nope:1"
	sc["encounter"] = [en]
	sc["playlist"] = ["missing-sound"]
	Campaigns.save_scene(sc)

	# ---- now delete everything referenced
	Library.delete_items([image_id, comp_item["id"], cre_item["id"]])
	Campaigns.delete_character(ch["id"])
	Campaigns.delete_player(pl["id"])
	Library.flush()
	note("deleted referenced assets/character; opening consumers")

	var cv := _view("res://campaign/campaign_view.gd")
	cv.call("open", {"campaign_id": c["id"], "session_id": s["id"], "scene_id": sc["id"]})
	await _frames(10)
	note("campaign view opened")
	var ed := _view("res://editor/map_editor_view.gd")
	ed.call("open", {"map_id": map_item["id"]})
	await _frames(20)
	note("map editor opened")
	var pv := _view("res://play/play_view.gd")
	Play.start_scene(sc)
	pv.call("open", {"scene_id": sc["id"]})
	await _frames(20)
	note("play running=%s tokens=%d" % [Play.is_running(), Play.tokens().size()])
	for hh in sc["handouts"]:
		Play.show_handout(hh)
		await _frames(3)
	Play.clear_all_handouts()
	Play.spawn_entry(en, true, true)
	Play.add_party_to_initiative(true)
	Play.auto_place_pcs()
	Play.initiative.start()
	Play.initiative.next_turn()
	Play.play_sound("missing-sound")
	note("playlist: %s" % str(Play.playlist()))
	Play.open_player_preview()
	await _frames(5)
	Play.close_player_window()
	await _frames(5)
	Play.save_now()
	Play.stop()
	# the people view is gone (wiki merge): the character's and the party's wiki pages
	var wv := _view("res://wiki/wiki_view.gd")
	wv.call("open", Views.resolve("people", {"character_id": ch["id"]})["args"])
	await _frames(5)
	wv.call("open", Views.resolve("people", {"tab": "party", "campaign_id": c["id"]})["args"])
	await _frames(5)
	note("character and party pages opened")

	# ---- delete the map itself
	Library.delete_item(map_item["id"])
	await _frames(5)
	note("map deleted while open in editor")
	Play.start_scene(sc)
	await _frames(10)
	note("play on deleted map: running=%s active_map empty=%s" % [Play.is_running(), Play.active_map().is_empty()])
	Play.stop()
	cv.call("open", {"scene_id": sc["id"]})
	await _frames(10)
	var lv := _view("res://library/library_view.gd")
	lv.call("open", {"item_id": map_item["id"]})
	await _frames(5)
	var ae := _view("res://asset_editor/asset_editor_view.gd")
	ae.call("open", {"asset_id": comp_item["id"]})
	await _frames(5)
	note("done")
	for v in [cv, ed, pv, wv, lv, ae]:
		v.queue_free()
	await _frames(3)
