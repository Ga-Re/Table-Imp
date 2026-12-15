extends Node
## World maps on the phones: only released maps, only what the players know, the veil is inside of the picture.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/remote_atlas_test.gd

var failures := 0
var cid := ""
var mid := ""
var hero := ""
const ALLOW := {"hp": true, "dice": true}


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func picture(name: String, col: Color) -> String:
	var img := Image.create(800, 400, false, Image.FORMAT_RGB8)
	img.fill(col)
	var f := App.cache_dir("atlas_test").path_join(name + ".png")
	img.save_png(f)
	return str(Library.import_file(f).get("id", ""))


func maps(character: String = "", role: String = "party") -> Array:
	return RemoteApi.player_state(character, role, ALLOW)["atlas"]["maps"]


func code(kind: String, id: String, character: String, role: String) -> int:
	return Remote.media_request(kind, id, role, character, func(_b: PackedByteArray, _m: String) -> void: pass)


func run() -> void:
	await Library.wait_idle()
	var c := Campaigns.create_campaign("World")
	cid = str(c["id"])
	var ch := Model.character("Ada")
	Campaigns.save_character(ch)
	hero = str(ch["id"])
	c["character_ids"] = [hero]
	Campaigns.save_campaign(c)
	var stranger := Model.character("Zed")
	Campaigns.save_character(stranger)
	var other := Campaigns.create_campaign("Other")
	other["character_ids"] = [str(stranger["id"])]
	Campaigns.save_campaign(other)
	var s := CampaignOps.create_session(cid)
	var sc := CampaignOps.create_scene(cid, str(s["id"]), "Inn")
	mid = str(Atlas.add_map(cid, picture("world", Color.RED))["id"])
	var secret := str(Atlas.add_map(cid, picture("secret", Color.BLUE), "Secret lair")["id"])
	var known := Atlas.add_place(cid, mid, Vector2(0.2, 0.5), "Harbour")
	known["description"] = "GM: the mayor is a vampire"
	known["icon_asset"] = picture("badge", Color.GREEN)
	Atlas.set_status(cid, str(known["id"]), "known")
	var hidden_asset := picture("lair", Color.YELLOW)
	var hidden := Atlas.add_place(cid, mid, Vector2(0.8, 0.5), "Dragon lair")
	hidden["icon_asset"] = hidden_asset
	var rumour := Atlas.add_place(cid, mid, Vector2(0.6, 0.5), "Lost temple")
	Atlas.set_status(cid, str(rumour["id"]), "rumour")
	Atlas.party_to_place(cid, str(known["id"]))
	# released or not
	Play.start_scene(sc)
	await frames(3)
	eq([maps(), maps(hero, "player")], [[], []], "nothing before the GM releases a map")
	eq(code("atlas", mid, hero, "player"), 403, "and no picture")
	Atlas.get_map(cid, mid)["phones"] = true
	Atlas.save(cid)
	var list := maps(hero, "player")
	eq([list.size(), maps().size()], [1, 1], "released: one map, the other one stays secret")
	var text := JSON.stringify(RemoteApi.player_state(hero, "player", ALLOW))
	check(text.contains("Harbour"), "known place")
	for word: String in ["vampire", "Dragon lair", "Lost temple", "Secret lair", hidden_asset]:
		check(not text.contains(word), "never on a phone: " + word)
	eq((list[0]["places"] as Array).map(func(p: Dictionary) -> bool: return p.has("rumour")), [false, true], "a rumour is only a spot")
	eq(list[0]["party"]["at_place"], true, "the party")
	check(not Play.is_player_window_open(), "(all of this with the TV closed)")
	# who may ask for what
	eq([code("atlas", mid, hero, "player"), code("atlas", mid, "", "party"), code("atlas", secret, hero, "player"), code("atlas", mid, str(stranger["id"]), "player"), code("atlas", "../x", hero, "player")], [0, 0, 403, 403, 403], "picture: only released maps, only this campaign")
	eq([code("atlas_pic", str(known["icon_asset"]), hero, "player"), code("atlas_pic", hidden_asset, hero, "player"), code("atlas_pic", str(known["icon_asset"]), str(stranger["id"]), "player")], [0, 403, 403], "own pictures: only of visible places")
	eq(maps(str(stranger["id"]), "player"), [], "another campaign")
	# the veil is in the picture
	var m := Atlas.get_map(cid, mid)
	var rev := RemoteAtlas.revision(cid, m)
	AtlasVeil.of(m)["on"] = true
	AtlasVeil.stroke(cid, m, Vector2(0.2, 0.5), Vector2(0.2, 0.5), 0.1)
	AtlasVeil.keep(cid, m)
	Atlas.save(cid)
	check(RemoteAtlas.revision(cid, m) != rev, "a new revision when the veil changes")
	var got := {}
	Remote.media_request("atlas", mid, "player", hero, func(b: PackedByteArray, mime: String) -> void: got["b"] = b; got["m"] = mime)
	for i in 100:
		if got.has("b"):
			break
		await frames(2)
	var img := Image.new()
	check(got.get("m", "") == "image/webp" and img.load_webp_from_buffer(got["b"]) == OK, "picture arrives")
	var open := img.get_pixel(int(img.get_width() * 0.2), int(img.get_height() * 0.5))
	var covered := img.get_pixel(int(img.get_width() * 0.8), int(img.get_height() * 0.5))
	check(open.r > 0.8 and open.g < 0.2 and covered.g > 0.4, "explored land is there, covered land is not in the file (%s / %s)" % [open, covered])
	# during a journey the phones do not run ahead of the TV
	Atlas.set_scale(cid, mid, PackedVector2Array([Vector2(0, 0.5), Vector2(1, 0.5)]), 240.0, "miles")
	var before: Dictionary = maps(hero, "player")[0].duplicate(true)
	Atlas.journey(cid, mid, PackedVector2Array([Vector2(0.2, 0.5), Vector2(0.7, 0.5)]), 100, 5.0)
	eq(maps(hero, "player")[0]["party"], before["party"], "while the party walks on the TV it still stands at its start")
	AtlasWalk.stop(cid)
	check(absf(float(maps(hero, "player")[0]["party"]["x"]) - 0.7) < 0.001, "then it has arrived")
	# without a running game
	Play.stop()
	await frames(2)
	eq([maps(), maps(hero, "player").size()], [[], 1], "between the sessions: a character link still shows its map, a party link knows nobody")
	var camp := Campaigns.get_campaign(cid)
	CampaignSettings.set_module(camp, "atlas", false)
	Campaigns.save_campaign(camp)
	eq(maps(hero, "player"), [], "module off")
	CampaignSettings.set_module(camp, "atlas", true)
	Campaigns.save_campaign(camp)
	Atlas.get_map(cid, mid)["phones"] = false
	Atlas.save(cid)
	eq([maps(hero, "player"), code("atlas", mid, hero, "player")], [[], 403], "taken back")
	print("remote_atlas_test: %d failure(s)" % failures)
