extends Node
## Visual driver for wave-8 remotegap. Two sets (each run stays well inside shot.sh's 60 s):
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-remotegap/en/ DMC_SHOT_SET=app \
##     tools/shot.sh play /tmp/dmc-shots-w8-remotegap/en/last.png 2 '{}' res://tests/remotegap_shot.gd
## app: TV tab → REMOTE & PLAYER DEVICES with the new switch "Phones also without the player display" (off / on, the
##      hint changes), and the status while a LAN-like start waits for the .local name ("Starting …").
## web: (headless Microsoft Edge against the app on 127.0.0.1; the page boots over the WebSocket) player character
##      (CSS widths through CSSOM, "Exhaustion 3"), player handout with the player display CLOSED and the setting on,
##      GM initiative ("Exhaustion 3"), GM scene tab + GM map tab during a level peek (TV badge, "The TV shows …").

const EDGE := "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
var OUT := "/tmp/dmc-shots-w8-remotegap/en/"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait: int = 10) -> void:
	await frames(wait)
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + name + ".png")
		print("SNAP ", name, " ", img.get_size())


func find_view(node: Node) -> Control:
	if node is Control and node.get_script() != null and str((node.get_script() as Script).resource_path).ends_with("play/play_view.gd"):
		return node
	for c in node.get_children():
		var r := find_view(c)
		if r != null:
			return r
	return null


## Headless Edge screenshot in REAL time through the DevTools protocol (tests/remotegap_cdp_shot.py): the page boots
## over its WebSocket, which Edge's --virtual-time-budget screenshots do not wait for.
func web(name: String, url: String, w: int, h: int) -> void:
	if not FileAccess.file_exists(EDGE):
		print("SNAP web skipped (no Edge)")
		return
	var path := OUT + "web_" + name + ".png"
	DirAccess.remove_absolute(path)
	var script := ProjectSettings.globalize_path("res://tests/remotegap_cdp_shot.py")
	var pid := OS.create_process("/usr/bin/python3", [script, url, path, str(w), str(h), "2.0"])
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 15000 and not FileAccess.file_exists(path):
		await frames(2)
	await frames(4)
	if OS.is_process_running(pid):
		await get_tree().create_timer(1.0).timeout
	if OS.is_process_running(pid):
		OS.kill(pid)
	print("SNAP web ", name, " ", FileAccess.file_exists(path))


## The splash is nearly uniform: a rendered page has many distinct bright pixels.
func _busy(img: Image) -> bool:
	var n := 0
	for y in range(0, img.get_height(), 16):
		for x in range(0, img.get_width(), 16):
			if img.get_pixel(x, y).get_luminance() > 0.35:
				n += 1
	return n > 60


func _seed() -> Dictionary:
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.28, 0.36, 0.55))
	for y in 256:
		for x in 256:
			if (Vector2(x, y) - Vector2(128, 110)).length() < 60 or (y > 180 and abs(x - 128) < 90 - (y - 180) / 2):
				img.set_pixel(x, y, Color(0.85, 0.7, 0.5))
	var pp := App.cache_dir("remotegap_shot").path_join("ada.png")
	img.save_png(pp)
	var it: Dictionary = Library.import_file(pp)
	await Library.wait_idle()
	var pl := Model.player("Lena")
	Campaigns.save_player(pl)
	var ada := Model.character("Ada Lightfoot")
	ada["player_id"] = str(pl["id"])
	ada["hp"] = 17
	ada["hp_max"] = 24
	ada["ac"] = 15
	ada["species"] = "Halfling"
	ada["class_name"] = "Rogue"
	ada["level"] = 4
	ada["portrait_asset"] = str(it.get("id", ""))
	ada["conditions"] = ["Exhaustion 3", "Poisoned"]
	Campaigns.save_character(ada)
	var bo := Model.character("Borin Ironfist")
	bo["hp"] = 30
	bo["hp_max"] = 44
	Campaigns.save_character(bo)
	var c := Campaigns.create_campaign("The Shadows of Greyfell")
	(c["character_ids"] as Array).append_array([ada["id"], bo["id"]])
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(str(c["id"]), "The third tunnel")
	s["status"] = "running"
	Campaigns.save_session(s)
	var doc := Model.map("Watchtower", 1400, 900)
	for def: Array in [["Ada Lightfoot", ada, Vector2(300, 300)], ["Borin Ironfist", bo, Vector2(380, 320)]]:
		var t := Model.token(str(def[0]))
		t["kind"] = "pc"
		t["character_id"] = str((def[1] as Dictionary)["id"])
		t["pos"] = Store.arr(def[2])
		doc["tokens"].append(t)
	MapLevels.migrate(doc)
	MapLevels.find(doc, MapLevels.FIRST_ID)["name"] = I18n.t("Ground floor")
	var cellar := MapLevels.add(doc, I18n.t("Cellar"))
	var orc := Model.token("Orc")
	orc["kind"] = "monster"
	orc["pos"] = [800, 400]
	(MapLevels.data_of(doc, str(cellar["id"]))["tokens"] as Array).append(orc)
	var item := Library.create_item("map", "Watchtower", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Watchtower")
	sc["map_id"] = str(item["id"])
	var ho := Model.handout("Sealed letter")
	ho["id"] = "hoT"
	ho["text"] = "# The sealed letter\n\nThe third tunnel is **sealed**. Ask for *Marek* at the ferry.\n\n- the key is under the bell\n- trust nobody in grey"
	sc["handouts"] = [ho]
	Campaigns.save_scene(sc)
	return {"scene": Campaigns.find_scene(str(sc["id"])), "ada": str(ada["id"]), "cellar": str(cellar["id"])}


func run() -> void:
	if not OS.get_environment("DMC_SHOT_OUT").is_empty():
		OUT = OS.get_environment("DMC_SHOT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	var which := OS.get_environment("DMC_SHOT_SET")
	if which.is_empty():
		which = "app"
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(UI.s(1100), UI.s(680))
	await Library.wait_idle()
	App.set_setting(RemoteApi.SET_WITHOUT_TV, false)
	var d: Dictionary = await _seed()
	Play.stop()
	await frames(6)
	if not Remote.start("127.0.0.1", 8787):
		Remote.start("127.0.0.1", 0)
	await frames(10)
	var base := Remote.base_url()
	Play.start_scene(d["scene"])
	await frames(20)
	if which == "app":
		var pv := find_view(get_tree().root)
		var dock: TabContainer = pv.get("_dock") if pv != null else null
		if dock != null:
			for i in dock.get_tab_count():
				if str(dock.get_tab_control(i).name) == "tv":
					dock.current_tab = i
			await frames(8)
			for sc in dock.get_current_tab_control().find_children("*", "ScrollContainer", true, false):
				(sc as ScrollContainer).scroll_vertical = 100000
		await snap("1_tv_tab_phones_switch_off", 20)
		Remote.set_phones_without_tv(true)
		await snap("2_tv_tab_phones_switch_on", 12)
		# status while a LAN-like start waits for the .local name
		Remote.stop()
		Remote._name_known = false
		Remote.wait_name_on_loopback = true
		Remote.name_command_override = ["/bin/sleep", ["2"]]
		Remote.start("127.0.0.1", 8787)
		await frames(4)
		if dock != null:
			for sc in dock.get_current_tab_control().find_children("*", "ScrollContainer", true, false):
				(sc as ScrollContainer).scroll_vertical = 100000
		await snap("3_tv_tab_starting", 6)
		Remote.name_command_override = []
		Remote.wait_name_on_loopback = false
		await get_tree().create_timer(2.6).timeout
		await snap("4_tv_tab_running_again", 10)
		Remote.set_phones_without_tv(false)
	else:
		var ck := "#k=" + Remote.character_link(d["ada"]).get_slice("#k=", 1)
		var gk := "#k=" + Remote.auth.gm
		await web("player_character_phone", base + ck, 500, 1000)
		# the player display stays CLOSED; with the setting on the phones still get the handout
		Remote.set_phones_without_tv(true)
		Play.show_handout((d["scene"]["handouts"] as Array)[0])
		await frames(6)
		await web("player_handout_tv_closed_setting_on_phone", base + ck + "&t=handout", 500, 1000)
		Remote.set_phones_without_tv(false)
		await frames(4)
		await web("player_handout_tv_closed_setting_off_phone", base + ck + "&t=handout", 500, 1000)
		Play.clear_handout()
		# GM: initiative with the exhaustion level
		Play.add_party_to_initiative(false)
		await frames(4)
		await web("gm_initiative_exhaustion_ipad", base + gk + "&t=init", 1024, 768)
		# GM peeks at the cellar: the TV keeps the party's ground floor
		PlayLevels.show(d["cellar"])
		await frames(10)
		print("SNAP peek ", PlayLevels.is_peeking(), " tv ", PlayLevels.tv_level())
		await web("gm_scene_levels_peek_phone", base + gk + "&t=scene", 500, 1000)
		await web("gm_map_peek_ipad", base + gk + "&t=map", 1024, 768)
		PlayLevels.show(MapLevels.FIRST_ID)
	Remote.stop()
