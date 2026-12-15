extends "res://tests/atlas_land_shot.gd"
## Visual driver (world map on a phone, headless Edge): C1_OUT=<dir> tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/remote_atlas_shot.gd

const EDGE := "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"


func web(name: String, url: String, w: int, h: int, wait: String = "3.0", js: String = "") -> void:
	if not FileAccess.file_exists(EDGE):
		return
	var path := out.path_join(name + ".png")
	var pid := OS.create_process("/usr/bin/python3", [ProjectSettings.globalize_path("res://tests/remotegap_cdp_shot.py"), url, path, str(w), str(h), wait] + ([js] if not js.is_empty() else []))
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 16000 and not FileAccess.file_exists(path):
		await get_tree().process_frame
	await get_tree().create_timer(0.6).timeout
	if OS.is_process_running(pid):
		OS.kill(pid)


func run() -> void:
	App.set_language("de")
	App.set_continuous("atlas_shot", true)
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var data: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var sc: Dictionary = (data["scenes"] as Array)[0]
	var cid := str(sc["campaign_id"])
	var m := Atlas.add_map(cid, world_picture())
	var mid := str(m["id"])
	var first := ""
	for d: Array in [["Grauenfels", 0.42, 0.42, "castle", "#e0a84a", "known"], ["Alter Stollen", 0.62, 0.55, "skull", "#e06c5c", "rumour"], ["Hafen Nebelbucht", 0.5, 0.7, "tent", "#5fa8d3", "known"], ["Geheim", 0.7, 0.3, "star", "#5fa8d3", "unknown"]]:
		var p := Atlas.add_place(cid, mid, Vector2(d[1], d[2]), str(d[0]))
		p["icon"] = d[3]; p["color"] = d[4]; p["revealed"] = d[5] == "known"; p["rumour"] = d[5] == "rumour"
		if first.is_empty():
			first = str(p["id"])
	Atlas.set_scale(cid, mid, PackedVector2Array([Vector2(0, 0), Vector2(1, 0)]), 400, "Meilen")
	var pts := func(a: Array) -> PackedVector2Array: return PackedVector2Array(a.map(func(q: Array) -> Vector2: return Vector2(q[0], q[1])))
	var wood := AtlasLand.add_region(cid, mid, pts.call([[0.36, 0.34], [0.44, 0.33], [0.5, 0.4], [0.5, 0.6], [0.44, 0.66], [0.34, 0.64], [0.31, 0.5]]))
	wood["name"] = "Finsterhain"; wood["shown"] = true
	var hills := AtlasLand.add_region(cid, mid, pts.call([[0.6, 0.2], [0.8, 0.2], [0.8, 0.4], [0.6, 0.4]]))
	hills["name"] = "Verborgenes Reich"; hills["shown"] = true
	AtlasLand.add_route(cid, mid, pts.call([[0.42, 0.42], [0.47, 0.5], [0.49, 0.62], [0.5, 0.7]]))["name"] = "Küstenstraße"
	AtlasVeil.of(m)["on"] = true
	AtlasVeil.of(m)["sight"] = 0.1
	m["phones"] = true
	Atlas.party_to_place(cid, first)
	Play.start_scene(sc)
	AtlasTrip.set_out(cid, mid, pts.call([[0.42, 0.42], [0.47, 0.5], [0.49, 0.62], [0.5, 0.7]]))
	AtlasTrip.go(cid, 1.0, false, {"d100": [99]})
	AtlasWalk.stop(cid)
	var img: Image = await RemoteAtlas.picture(self, cid, m)
	img.save_png(out.path_join("r0_picture.png"))
	var hero := str((Campaigns.get_campaign(cid)["character_ids"] as Array)[0])
	Remote.start("127.0.0.1", 8791)
	var url := Remote.base_url() + "#k=" + Remote.character_link(hero).get_slice("#k=", 1) + "&t=atlas"
	await web("r1_phone", url, 420, 860)
	var pinch := """(async () => {
	  const b = document.querySelector('.wm'); const r = b.getBoundingClientRect(); const log = [WM.k, WM.x];
	  const ev = (t, id, x, y) => b.dispatchEvent(new PointerEvent(t, { pointerId: id, clientX: r.left + x, clientY: r.top + y, bubbles: true }));
	  ev('pointerdown', 1, 150, 300); ev('pointerdown', 2, 250, 300); ev('pointermove', 2, 350, 300); ev('pointerup', 2, 350, 300); ev('pointerup', 1, 150, 300);
	  log.push(WM.k); ev('pointerdown', 3, 200, 300); ev('pointermove', 3, 120, 300); const x = WM.x; ev('pointermove', 3, 60, 300); ev('pointerup', 3, 60, 300); log.push(WM.x - x, WM.ptr.size);
	  render(); await new Promise((f) => requestAnimationFrame(() => requestAnimationFrame(f))); log.push(WM.k, S.dragging); return log; })()"""
	await web("r3_pinched", url, 420, 860, "3.0", pinch)
	await web("r2_tablet", url, 1100, 760)
	Remote.stop()
	Play.stop()
	App.set_continuous("atlas_shot", false)
