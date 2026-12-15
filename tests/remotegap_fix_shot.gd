extends Node
## Visual driver for wave-8 remotegap-fix. Sets (each run stays inside shot.sh's 60 s):
##   DMC_SHOT_OUT=/tmp/dmc-shots-w8-remotegap-fix/en/ DMC_SHOT_SET=app \
##     tools/shot.sh play /tmp/dmc-shots-w8-remotegap-fix/en/last.png 2 '{}' res://tests/remotegap_fix_shot.gd
## app : TV tab → REMOTE & PLAYER DEVICES: hint names the Ready / calibration screen, the encryption note.
## web1: (headless Edge, tests/remotegap_cdp_shot.py) player phone at 0 HP: death-save card + temp HP control;
##       party picker with 12 portraits (all load — the 7th+ stayed empty before).
## web2: GM map tab with vision fog: explored dim, the party's live view clear + outlined; GM map tab while the TV
##       shows the Ready screen (warning line).

const EDGE := "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
var OUT := "/tmp/dmc-shots-w8-remotegap-fix/en/"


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


func web(name: String, url: String, w: int, h: int, wait := "2.0") -> void:
	if not FileAccess.file_exists(EDGE):
		print("SNAP web skipped (no Edge)")
		return
	var path := OUT + "web_" + name + ".png"
	DirAccess.remove_absolute(path)
	var script := ProjectSettings.globalize_path("res://tests/remotegap_cdp_shot.py")
	var pid := OS.create_process("/usr/bin/python3", [script, url, path, str(w), str(h), wait])
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 15000 and not FileAccess.file_exists(path):
		await frames(2)
	await frames(4)
	if OS.is_process_running(pid):
		await get_tree().create_timer(1.0).timeout
	if OS.is_process_running(pid):
		OS.kill(pid)
	print("SNAP web ", name, " ", FileAccess.file_exists(path))


func _img(name: String, w: int, h: int, painter: Callable) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	painter.call(img)
	var pp := App.cache_dir("remotegap_fix_shot").path_join(name + ".png")
	img.save_png(pp)
	var it: Dictionary = Library.import_file(pp)
	await Library.wait_idle()
	return str(it.get("id", ""))


func _seed() -> Dictionary:
	var c := Campaigns.create_campaign("The Shadows of Greyfell")
	var names := ["Ada Lightfoot", "Borin Ironfist", "Cyra Vale", "Dorn", "Elia Brook", "Fenn", "Garrick", "Hesper", "Ilsa Moor",
		"Joss", "Kael", "Lyra"]
	var ids: Array = []
	for i in names.size():
		var col := Color.from_hsv(float(i) / names.size(), 0.45, 0.75)
		var pid := await _img("p%d" % i, 128, 128, func(img: Image) -> void:
			img.fill(col.darkened(0.35))
			for y in 128:
				for x in 128:
					if (Vector2(x, y) - Vector2(64, 52)).length() < 28 or (y > 88 and abs(x - 64) < 46 - (y - 88) / 2):
						img.set_pixel(x, y, col.lightened(0.3)))
		var ch := Model.character(names[i])
		ch["hp"] = 18 + i
		ch["hp_max"] = 24 + i
		ch["ac"] = 12 + i % 5
		ch["level"] = 4
		ch["class_name"] = ["Rogue", "Fighter", "Wizard", "Cleric"][i % 4]
		ch["portrait_asset"] = pid
		Campaigns.save_character(ch)
		ids.append(str(ch["id"]))
	(c["character_ids"] as Array).append_array(ids)
	Campaigns.save_campaign(c)
	var s := Campaigns.create_session(str(c["id"]), "The third tunnel")
	s["status"] = "running"
	Campaigns.save_session(s)
	# a lit map picture: stone floor tiles, a corridor and two rooms
	var map_img := await _img("crypt", 1400, 900, func(img: Image) -> void:
		img.fill(Color(0.18, 0.17, 0.16))
		for y in 900:
			for x in 1400:
				var room := (x > 80 and x < 640 and y > 80 and y < 620) or (x > 760 and x < 1320 and y > 260 and y < 820) or (x >= 640 and x <= 760 and y > 330 and y < 430)
				if room:
					var tile := ((x / 50) + (y / 50)) % 2 == 0
					img.set_pixel(x, y, Color(0.62, 0.58, 0.5) if tile else Color(0.55, 0.52, 0.45)))
	var doc := Model.map("Crypt", 1400, 900)
	(doc["fog"] as Dictionary)["mode"] = "both"
	var mi := Model.map_image(map_img)
	mi["background"] = true
	doc["images"].append(mi)
	for wl: Array in [[[80, 80], [640, 80], [640, 330]], [[640, 430], [640, 620], [80, 620], [80, 80]],
			[[760, 330], [760, 260], [1320, 260], [1320, 820], [760, 820], [760, 430]], [[640, 330], [760, 330]], [[640, 430], [760, 430]]]:
		var w := Model.wall()
		w["points"] = wl
		doc["walls"].append(w)
	for k in 2:
		var t := Model.token(names[k])
		t["kind"] = "pc"
		t["character_id"] = ids[k]
		t["pos"] = [300 + k * 90, 330]
		doc["tokens"].append(t)
	var item := Library.create_item("map", "Crypt", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Crypt")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return {"scene": Campaigns.find_scene(str(sc["id"])), "ada": ids[0], "ids": ids}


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
	var d: Dictionary = await _seed()
	Play.stop()
	await frames(6)
	if not Remote.start("127.0.0.1", 8787):
		Remote.start("127.0.0.1", 0)
	await frames(10)
	var base := Remote.base_url()
	Play.start_scene(d["scene"])
	await frames(20)
	var gk := "#k=" + Remote.auth.gm
	match which:
		"app":
			var pv := find_view(get_tree().root)
			var dock: TabContainer = pv.get("_dock") if pv != null else null
			if dock != null:
				for i in dock.get_tab_count():
					if str(dock.get_tab_control(i).name) == "tv":
						dock.current_tab = i
				await frames(8)
				for sc in dock.get_current_tab_control().find_children("*", "ScrollContainer", true, false):
					(sc as ScrollContainer).scroll_vertical = 100000
			await snap("1_tv_tab_hint_and_encryption", 20)
		"web1":
			Remote.set_allow("hp", true)
			var ch := Campaigns.get_character(d["ada"])
			ch["hp"] = 0
			ch["hp_temp"] = 0
			ch[RemoteApi.DEATH_KEY] = {"success": 1, "fail": 2}
			Campaigns.save_character(ch)
			await frames(4)
			var ck := "#k=" + Remote.character_link(d["ada"]).get_slice("#k=", 1)
			await web("player_dying_phone", base + ck, 500, 1100)
			var c2 := Campaigns.get_character(str(d["ids"][1]))
			c2["hp_temp"] = 5
			Campaigns.save_character(c2)
			var bk := "#k=" + Remote.character_link(str(d["ids"][1])).get_slice("#k=", 1)
			await web("player_temp_hp_phone", base + bk, 500, 1100)
			var pk := "#k=" + Remote.auth.party
			await web("party_picker_12_portraits_phone", base + pk, 500, 1300, "3.0")
			Remote.set_allow("hp", false)
		"web2":
			await frames(30)
			await web("gm_map_vision_ipad", base + gk + "&t=map", 1024, 900, "3.0")
			Play.set_ready_screen(true)
			await frames(6)
			await web("gm_map_ready_screen_phone", base + gk + "&t=map", 500, 900)
			Play.set_ready_screen(false)
	Remote.stop()
