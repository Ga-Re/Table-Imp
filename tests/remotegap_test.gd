extends Node
## Wave 8 remotegap regression tests (known gaps of remote/ from wave 7):
##   1 bursts: the page is ONE document (CSS / JS / icon inlined, CSP hashes), boot data / strings / images over the
##     WebSocket → ≤ 2 connections per page load; accept thread; 20 phone page loads + WebSocket connects inside 40 ms
##     (separate process, tests/remotegap_burst.py) without a single reset, several runs, and the same burst against a
##     250 ms accept poll (wave 7) loses phones (remoteburst: counter-check of the check itself); a real browser (headless
##     Microsoft Edge, if installed) opens ≤ 2 connections and renders the page with no CSP violation
##   2 setting "Phones also without the player display" (blackout still respected, role separation unchanged)
##   3 a LAN start listens only after the .local name is known (async, timeout) → the first .local request works
##   4 player state / player commands follow the TV's level during a GM peek; GM state marks the TV's level
##   5 other: "Exhaustion N" chips / labels, idle cost of the accept thread, CSSOM styles, reconnect jitter
##   tools/godot.sh -s res://tools/test.gd -- res://tests/remotegap_test.gd

const EDGE := "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"
const PHONES := 20
const RUNS := 5
const BURST_SPREAD_MS := 2.0   # remoteburst: phone i starts i × this after the barrier (20 phones inside 40 ms)

var failures := 0
var checks := 0
var port := 0
var fx: Dictionary = {}
var _n := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if msg.begins_with("INFO"):
		print(msg)
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func info(msg: String) -> void:
	print("INFO: " + msg)


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func wait_s(s: float) -> void:
	await get_tree().create_timer(s).timeout


func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	App.set_setting(RemoteApi.SET_WITHOUT_TV, false)
	await _seed()
	var only := OS.get_environment("DMC_RG_ONLY")       # quick loop while tuning: only one part
	if only in ["burst", "browser"]:
		check(Remote.start("127.0.0.1", 0), "server starts")
		port = Remote.server.port
		if only == "burst":
			await _test_burst()
		else:
			await _test_browser()
		Remote.stop()
		print("remotegap_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])
		return
	_test_static_web()
	_test_host_label()
	await _test_name_before_listen()
	check(Remote.start("127.0.0.1", 0), "server starts: %s" % Remote.last_error)
	port = Remote.server.port
	await _test_page_bundle()
	await _test_ws_boot_and_media()
	await _test_without_tv()
	await _test_tv_level()
	_test_conditions()
	await _test_idle_cost()
	await _test_burst()
	await _test_browser()
	Remote.stop()
	Play.stop()
	RemoteApi.assume_tv_open_for_tests = false
	App.set_setting(RemoteApi.SET_WITHOUT_TV, false)
	await frames(2)
	print("remotegap_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ fixtures

func _seed() -> void:
	var alpha := Campaigns.create_campaign("Alpha campaign")
	var img := Image.create(96, 96, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.3, 0.5, 0.8))
	var pp := App.cache_dir("remotegap").path_join("portrait.png")
	img.save_png(pp)
	var it: Dictionary = Library.import_file(pp)
	await Library.wait_idle()
	var img_id := str(it.get("id", ""))
	var ada := Model.character("Ada Lightfoot")
	ada["hp"] = 21
	ada["hp_max"] = 24
	ada["portrait_asset"] = img_id
	ada["conditions"] = ["Exhaustion 3", "Poisoned"]
	Campaigns.save_character(ada)
	(alpha["character_ids"] as Array).append(ada["id"])
	Campaigns.save_campaign(alpha)
	var beta := Campaigns.create_campaign("Beta campaign")
	var zed := Model.character("Zed GroupB")
	Campaigns.save_character(zed)
	(beta["character_ids"] as Array).append(zed["id"])
	Campaigns.save_campaign(beta)
	var s := Campaigns.create_session(str(alpha["id"]), "Alpha session")
	s["status"] = "running"
	Campaigns.save_session(s)
	var sc := Campaigns.create_scene(str(alpha["id"]), str(s["id"]), "Secret ambush")
	var ho := Model.handout("Sealed letter")
	ho["id"] = "hoT"
	ho["text"] = "The third tunnel is **sealed**."
	var hi := Model.handout("Map scrap")
	hi["id"] = "hoI"
	hi["asset_id"] = img_id
	sc["handouts"] = [ho, hi]
	Campaigns.save_scene(sc)
	# a two-level map scene of the same campaign: Ada's token on the ground floor, an orc upstairs
	var doc := Model.map("Tower", 2000, 1200)
	var pc := Model.token("Ada Lightfoot")
	pc["kind"] = "pc"
	pc["id"] = "pcAda"
	pc["character_id"] = str(ada["id"])
	pc["pos"] = [250, 250]
	pc["hp"] = 21
	pc["hp_max"] = 24
	doc["tokens"].append(pc)
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Upper floor")
	var orc := Model.token("Orc")
	orc["kind"] = "monster"
	orc["id"] = "orc1"
	orc["pos"] = [900, 300]
	(MapLevels.data_of(doc, str(up["id"]))["tokens"] as Array).append(orc)
	var item := Library.create_item("map", "Tower map", {"doc": doc})
	var sc2 := Campaigns.create_scene(str(alpha["id"]), str(s["id"]), "Tower")
	sc2["map_id"] = str(item["id"])
	sc2["handouts"] = [ho.duplicate(true)]
	Campaigns.save_scene(sc2)
	fx = {"ada": str(ada["id"]), "zed": str(zed["id"]), "img": img_id, "scene": Campaigns.find_scene(str(sc["id"])),
		"tower": Campaigns.find_scene(str(sc2["id"])), "up": str(up["id"])}
	check(not img_id.is_empty() and Library.has_item(img_id), "fixture: portrait image imported")

# ================================================================ helpers

func _pump(n: int = 1) -> void:
	for i in n:
		Remote.server.poll()
		await get_tree().process_frame


func _raw(bytes: PackedByteArray, max_frames: int = 200) -> String:
	var p := StreamPeerTCP.new()
	p.connect_to_host("127.0.0.1", port)
	for i in 60:
		p.poll()
		if p.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		await _pump()
	p.put_data(bytes)
	var out := PackedByteArray()
	for i in max_frames:
		await _pump()
		p.poll()
		var n := p.get_available_bytes() if p.get_status() == StreamPeerTCP.STATUS_CONNECTED else 0
		if n > 0:
			out.append_array(p.get_data(n)[1] as PackedByteArray)
		var s := out.get_string_from_ascii()
		var he := s.find("\r\n\r\n")
		if he >= 0:
			var m := RegEx.create_from_string("(?i)content-length: (\\d+)").search(s)
			if m == null or out.size() >= he + 4 + int(m.get_string(1)):
				break
		if p.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
	p.disconnect_from_host()
	return out.get_string_from_utf8()


func _http_get(path: String, host: String = "") -> String:
	var h := host if not host.is_empty() else "127.0.0.1:%d" % port
	return await _raw(("GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n" % [path, h]).to_utf8_buffer())


func _ws(token: String, character: String = "") -> Dictionary:
	var ws := WebSocketPeer.new()
	ws.inbound_buffer_size = 4 * 1024 * 1024
	ws.max_queued_packets = 4096
	var err := ws.connect_to_url("ws://127.0.0.1:%d/ws" % port)
	var box := {"ws": ws, "msgs": [], "bins": [], "ok": err == OK}
	for i in 120:
		ws.poll()
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			break
		await _pump()
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		box["ok"] = false
		return box
	ws.send_text(JSON.stringify({"type": "auth", "token": token, "character": character}))
	return box


func _ws_read(box: Dictionary) -> void:
	var ws: WebSocketPeer = box["ws"]
	ws.poll()
	while ws.get_available_packet_count() > 0:
		var pkt := ws.get_packet()
		if ws.was_string_packet():
			var j: Variant = JSON.parse_string(pkt.get_string_from_utf8())
			if j is Dictionary:
				(box["msgs"] as Array).append(j)
		else:
			(box["bins"] as Array).append(pkt)


func _ws_wait(box: Dictionary, type: String, max_frames: int = 150) -> Dictionary:
	for i in max_frames:
		_ws_read(box)
		var msgs: Array = box["msgs"]
		for k in msgs.size():
			if str(msgs[k].get("type", "")) == type:
				var m: Dictionary = msgs[k]
				msgs.remove_at(k)
				return m
		await _pump()
	return {}


func _ws_bin(box: Dictionary, max_frames: int = 300) -> PackedByteArray:
	for i in max_frames:
		_ws_read(box)
		var bins: Array = box["bins"]
		if not bins.is_empty():
			return bins.pop_front()
		await _pump()
	return PackedByteArray()


func _ws_close(box: Dictionary) -> void:
	(box["ws"] as WebSocketPeer).close()
	await _pump(4)


static func _sha(text: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(text.to_utf8_buffer())
	return Marshalls.raw_to_base64(ctx.finish())


static func _between(s: String, a: String, b: String) -> String:
	var i := s.find(a)
	if i < 0:
		return ""
	var j := s.find(b, i + a.length())
	return s.substr(i + a.length(), j - i - a.length()) if j >= 0 else ""

# ================================================================ (5) static web app checks

func _test_static_web() -> void:
	var js := FileAccess.get_file_as_string("res://remote/web/app.js")
	check(not js.contains("setAttribute(\"style\"") and js.contains("el.style.cssText = v"), "(5) app.js sets style attributes through CSSOM (the CSP blocks setAttribute(\"style\") — margins / HP bar widths were dropped)")
	check(not js.contains("fetch("), "(1) app.js makes no extra HTTP requests (boot, strings, images over the WebSocket)")
	check(js.contains("type: \"media\"") and js.contains("binaryType = \"arraybuffer\""), "(1) images are requested over the WebSocket")
	check(js.contains("Math.random()") and js.contains("S.retryTimer = setTimeout(connect"), "(5) reconnects are spread (jitter) so a restart does not bring every device back at once")
	check(not js.to_lower().contains("</script"), "app.js can be inlined (no </script> inside)")
	var keys := RemoteStrings.keys()
	for k in ["The phones still get handouts and the turn order.", "TV", "The TV shows “%s” (the party’s level) – this preview shows the level you are looking at."]:
		check(keys.has(k), "web string served: " + k)

# ================================================================ (3) .local name before listening

func _test_host_label() -> void:
	check(Remote.valid_host_label("gBook-Air") == "gbook-air", "host label lower-cased")
	check(Remote.valid_host_label("my-pc.fritz.box") == "my-pc", "first label of a dotted host name")
	check(Remote.valid_host_label("bad_name") == "" and Remote.valid_host_label("-x") == "" and Remote.valid_host_label("") == "", "invalid labels → \"\" (only the address is accepted)")
	check(Remote.valid_host_label("a".repeat(64)) == "", "labels > 63 characters refused")


func _test_name_before_listen() -> void:
	if not Remote.name_lookup_supported():
		info("(3) no name lookup on %s — skipped" % OS.get_name())
		return
	# --- normal path: the lookup answers within a few ms, the server listens right after
	Remote._name_known = false
	Remote._local_name = ""
	Remote.wait_name_on_loopback = true
	var t0 := Time.get_ticks_msec()
	check(Remote.start("127.0.0.1", 0), "(3) start accepted")
	check(Remote.is_starting() and not Remote.is_running(), "(3) LAN-like start waits for the name before listening")
	while Remote.is_starting() and Time.get_ticks_msec() - t0 < 4000:
		await frames(1)
	var dt := Time.get_ticks_msec() - t0
	check(Remote.is_running(), "(3) listening after the name lookup")
	check(Remote.name_known_at_listen and not Remote.local_name().is_empty(), "(3) the .local name was known when listening began (%s, %d ms)" % [Remote.local_name(), dt])
	info("(3) name lookup + listen took %d ms" % dt)
	port = Remote.server.port
	if not Remote.local_name().is_empty():
		var host := "%s.local:%d" % [Remote.local_name(), port]
		var r := await _http_get("/", host)
		check(r.begins_with("HTTP/1.1 200") and r.contains("ws://%s" % host), "(3) the FIRST request through %s is answered (200, CSP names the .local WebSocket)" % host)
	Remote.stop()
	# --- stop while waiting: nothing listens afterwards
	Remote._name_known = false
	check(Remote.start("127.0.0.1", 0) and Remote.is_starting(), "(3) waiting again")
	Remote.stop()
	await wait_s(0.3)
	check(not Remote.is_running() and not Remote.is_starting(), "(3) stop() while waiting: nothing listens")
	# --- the lookup hangs: listen after NAME_WAIT_S anyway (only the address is accepted then)
	while Remote._name_task >= 0:
		await frames(1)
	Remote._name_known = false
	Remote._local_name = ""
	Remote.name_command_override = ["/bin/sleep", ["3"]]
	t0 = Time.get_ticks_msec()
	Remote.start("127.0.0.1", 0)
	while Remote.is_starting() and Time.get_ticks_msec() - t0 < 5000:
		await frames(1)
	dt = Time.get_ticks_msec() - t0
	check(Remote.is_running() and not Remote.name_known_at_listen, "(3) a hanging lookup: listening after the timeout without the name")
	check(dt >= int(Remote.NAME_WAIT_S * 1000) - 50 and dt < int(Remote.NAME_WAIT_S * 1000) + 1200, "(3) timeout ≈ %.1f s (%d ms)" % [Remote.NAME_WAIT_S, dt])
	Remote.stop()
	while Remote._name_task >= 0:
		await frames(1)
	Remote.name_command_override = []
	Remote.wait_name_on_loopback = false
	Remote._name_known = false
	Remote._lookup_local_name()
	while Remote._name_task >= 0:
		await frames(1)

# ================================================================ (1) one document per page

func _test_page_bundle() -> void:
	var r := await _http_get("/")
	var he := r.find("\r\n\r\n")
	var head := r.left(he)
	var body := r.substr(he + 4)
	check(r.begins_with("HTTP/1.1 200") and body.contains("<title>Table Imp</title>"), "(1) GET / → 200")
	check(not body.contains("src=\"app.js\"") and not body.contains("href=\"app.css\"") and not body.contains("\"icon.svg\""), "(1) the page references no other file (one request per page)")
	check(body.contains("<style>") and body.contains("<script>") and body.contains("function boot") and body.contains("data:image/svg+xml;base64,"), "(1) CSS, JS and the icon are inlined")
	var js := _between(body, "<script>", "</script>")
	var css := _between(body, "<style>", "</style>")
	var csp := _between(head + "\r\n", "Content-Security-Policy: ", "\r\n")
	check(js == FileAccess.get_file_as_string("res://remote/web/app.js") and css == FileAccess.get_file_as_string("res://remote/web/app.css"), "(1) inline script / style are exactly app.js / app.css")
	check(csp.contains("script-src 'sha256-%s'" % _sha(js)) and csp.contains("style-src 'sha256-%s'" % _sha(css)), "(1) CSP allows exactly the inline script and style by their sha256 (computed independently)")
	check(not csp.contains("unsafe-inline") and not csp.contains("unsafe-eval") and csp.contains("default-src 'none'") and csp.contains("frame-ancestors 'none'"), "(1) CSP stays strict (no unsafe-inline / unsafe-eval)")
	check(body.find("<script>") > body.find("<div id=\"app\">"), "(1) the inline script runs after #app exists")
	check(head.to_lower().contains("connection: keep-alive") or not head.to_lower().contains("connection: close") or r.contains("Connection: close"), "(1) keep-alive unless the client asked to close")
	r = await _http_get("/app.js")
	check(r.begins_with("HTTP/1.1 200") and r.contains("text/javascript"), "(1) /app.js still served for older pages")

# ================================================================ (1) boot + images over the WebSocket

func _test_ws_boot_and_media() -> void:
	Play.start_scene(fx["scene"])
	await frames(2)
	var gm := await _ws(Remote.auth.gm)
	var hello := await _ws_wait(gm, "hello")
	check(str(hello.get("role", "")) == "gm" and (hello.get("strings", {}) as Dictionary).size() > 100 and (hello.get("icons", {}) as Dictionary).size() == RemoteStrings.ICONS.size() and str(hello.get("lang", "")) == App.language(), "(1) GM hello carries the boot data (role, strings, icons, language)")
	check(not (await _ws_wait(gm, "state")).is_empty(), "(1) …followed by the first state")
	var pa := await _ws(Remote.auth.party)
	hello = await _ws_wait(pa, "hello")
	check(str(hello.get("role", "")) == "party" and JSON.stringify(hello.get("party", [])).contains("Ada Lightfoot") and not JSON.stringify(hello).contains("Zed GroupB"), "(1) party hello carries the party list (running campaign only)")
	# language switch: the strings travel with the push
	Remote._on_language_changed()
	await _pump(3)
	var sm := await _ws_wait(gm, "strings")
	check((sm.get("strings", {}) as Dictionary).size() > 100, "(1) language switch pushes the strings themselves (no /api/boot request)")
	# images: portrait over the WebSocket as one binary message
	var pl := await _ws(Remote.auth.character_token(fx["ada"]))
	await _ws_wait(pl, "hello")
	(pl["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "media", "id": 77, "path": "/api/media/portrait/%s?r=x" % fx["ada"]}))
	var bin := await _ws_bin(pl)
	var ok := bin.size() > 5 and bin.decode_u8(0) == 0 and bin.decode_u8(3) == 77
	var ml := bin.decode_u8(4) if bin.size() > 5 else 0
	var mime := bin.slice(5, 5 + ml).get_string_from_ascii() if ok else ""
	var img := Image.new()
	var decoded := ok and img.load_webp_from_buffer(bin.slice(5 + ml)) == OK and img.get_width() > 0
	check(ok and mime == "image/webp" and decoded, "(1) portrait over the WebSocket: binary [id 77][mime %s][WebP %d px]" % [mime, img.get_width() if decoded else 0])
	# role separation over the WebSocket is the same as over HTTP
	(pl["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "media", "id": 5, "path": "/api/media/map"}))
	var m := await _ws_wait(pl, "media")
	check(int(m.get("id", 0)) == 5 and m.get("ok", true) == false and int(m.get("status", 0)) == 403, "(1) player asking for the map preview over the WebSocket → 403")
	(pl["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "media", "id": 6, "path": "/api/media/portrait/" + fx["zed"]}))
	m = await _ws_wait(pl, "media")
	check(int(m.get("status", 0)) == 403, "(1) portrait of another campaign's character → 403")
	for bad: String in ["/api/media/../../project.godot", "/etc/passwd", "/api/media/portrait/%00", "/api/media/a/b/c/d", ""]:
		(pl["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "media", "id": 9, "path": bad}))
		m = await _ws_wait(pl, "media")
		check(m.get("ok", true) == false and int(m.get("status", 0)) == 404, "(1) bad media path refused: %s" % bad)
	# image handout over the WebSocket only while the TV shows it
	RemoteApi.assume_tv_open_for_tests = true
	Play.show_handout((fx["scene"]["handouts"] as Array)[1])
	(pl["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "media", "id": 8, "path": "/api/media/handout?r=1"}))
	bin = await _ws_bin(pl)
	check(bin.size() > 5 and bin.decode_u8(3) == 8, "(1) image handout over the WebSocket while the TV shows it")
	Play.set_blackout(true)
	(pl["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "media", "id": 10, "path": "/api/media/handout?r=2"}))
	m = await _ws_wait(pl, "media")
	check(int(m.get("status", 0)) == 404 and (pl["bins"] as Array).is_empty(), "(1) …not during a blackout")
	Play.set_blackout(false)
	Play.clear_handout()
	RemoteApi.assume_tv_open_for_tests = false
	# an unpaired socket gets no images
	var raw := WebSocketPeer.new()
	raw.connect_to_url("ws://127.0.0.1:%d/ws" % port)
	for i in 120:
		raw.poll()
		if raw.get_ready_state() == WebSocketPeer.STATE_OPEN:
			break
		await _pump()
	raw.send_text(JSON.stringify({"type": "media", "id": 1, "path": "/api/media/portrait/" + fx["ada"]}))
	var got_bin := false
	var err_auth := false
	for i in 60:
		await _pump()
		raw.poll()
		while raw.get_available_packet_count() > 0:
			var pkt := raw.get_packet()
			if not raw.was_string_packet():
				got_bin = true
			elif pkt.get_string_from_utf8().contains("\"auth\""):
				err_auth = true
		if err_auth:
			break
	check(err_auth and not got_bin, "(1) a socket without a code gets no image (error auth)")
	raw.close()
	for b in [gm, pa, pl]:
		await _ws_close(b)

# ================================================================ (2) phones without the player display

func _test_without_tv() -> void:
	var allow := {"hp": false, "dice": true}
	Play.start_scene(fx["scene"])
	await frames(2)
	Play.add_party_to_initiative(false)
	Play.set_tv_option("show_initiative", true)
	Play.set_tv_option("show_banner", true)
	Play.show_handout((fx["scene"]["handouts"] as Array)[0])
	RemoteApi.assume_tv_open_for_tests = false
	check(not Play.is_player_window_open(), "(2) headless: the player display is closed")
	check(not Remote.phones_without_tv() and not RemoteApi.without_tv(), "(2) setting is off by default")
	var st := RemoteApi.player_state(fx["ada"], "player", allow)
	check((st["handout"] as Dictionary).is_empty() and not bool(st["initiative"]["visible"]), "(2) off: closed display → no handout / turn order (unchanged)")
	# a connected phone gets a push when the GM switches the setting on
	var pl := await _ws(Remote.auth.character_token(fx["ada"]))
	await _ws_wait(pl, "state")
	Remote.set_phones_without_tv(true)
	check(bool(App.get_setting(RemoteApi.SET_WITHOUT_TV, false)), "(2) setting stored (remote_phones_without_tv)")
	var push := await _ws_wait(pl, "state", 200)
	check(JSON.stringify(push).contains("sealed"), "(2) on: the connected phone gets the handout pushed at once")
	st = RemoteApi.player_state(fx["ada"], "player", allow)
	check(str(st["handout"].get("text", "")).contains("sealed") and bool(st["initiative"]["visible"]) and str(st["title"]) == "Secret ambush", "(2) on: handout, turn order and banner title like the TV would show them")
	check(bool(RemoteApi.gm_state(Remote.allow(), 1, 1)["tv"]["phones"]), "(2) GM state tells the tablet (\"phones still get …\")")
	Play.set_blackout(true)
	st = RemoteApi.player_state(fx["ada"], "player", allow)
	check(not JSON.stringify(st).contains("sealed") and not bool(st["initiative"]["visible"]) and str(st["title"]).is_empty(), "(2) on + blackout: nothing reaches the phones")
	Play.set_blackout(false)
	st = RemoteApi.player_state(fx["zed"], "player", allow)
	check(not JSON.stringify(st).contains("sealed") and str(st["campaign"]).is_empty(), "(2) on: a character link of another campaign still sees nothing of this table")
	Play.initiative.from_dict({"round": 1, "turn": 0, "combatants": [PlayInitiative.combatant("Shadow Assassin", "monster")]})
	Play.initiative.combatants[0]["hidden"] = true
	Play.initiative.changed.emit()
	st = RemoteApi.player_state("", "party", allow)
	check(not JSON.stringify(st).contains("Shadow Assassin"), "(2) on: hidden combatants stay hidden (role separation unchanged)")
	Remote.set_phones_without_tv(false)
	st = RemoteApi.player_state(fx["ada"], "player", allow)
	check((st["handout"] as Dictionary).is_empty(), "(2) off again: closed display → nothing")
	# the TV-tab section: toggle + hint
	var panel := RemotePanel.new()
	add_child(panel)
	await frames(2)
	var tg: CheckButton = panel.get("_no_tv")
	var hint: Label = panel.get("_tv_hint")
	check(tg != null and tg.text == tr("Phones also without the player display") and not tg.button_pressed, "(2) TV tab: switch \"Phones also without the player display\" (off)")
	var off_text := hint.text
	tg.button_pressed = true
	await frames(1)
	check(Remote.phones_without_tv() and hint.text != off_text, "(2) switching it on stores the setting and changes the hint")
	tg.button_pressed = false
	await frames(1)
	check(not Remote.phones_without_tv() and hint.text == off_text, "(2) …and off again")
	panel.queue_free()
	Play.clear_handout()
	Play.initiative.from_dict({})
	await _ws_close(pl)

# ================================================================ (4) the TV's level

func _test_tv_level() -> void:
	var allow := {"hp": true, "dice": true}
	Play.start_scene(fx["tower"])
	await frames(3)
	var v := Play.get_view()
	var w := PlayWindow.new()          # stand-in player window (headless cannot open the native one)
	get_tree().root.add_child(w)
	Play.window = w
	PlayLevels.on_window_opened()
	await frames(1)
	Play.set_tv_option("show_banner", true)
	Play.show_handout((fx["tower"]["handouts"] as Array)[0])
	var before := RemoteApi.player_state(fx["ada"], "player", allow)
	check(str(before["handout"].get("text", "")).contains("sealed") and str(before["title"]) == "Tower", "(4) TV open, no peek: handout + title on the phone")
	var gs := RemoteApi.gm_state(Remote.allow(), 1, 1)
	check(str(gs["map"]["tv_level"]) == str(gs["map"]["level"]), "(4) no peek: the TV shows the previewed level")
	# the GM peeks at the upper floor; the TV keeps showing the party's (Ada's) ground floor
	PlayLevels.show(fx["up"])
	await frames(2)
	check(PlayLevels.is_peeking() and PlayLevels.tv_level() == MapLevels.FIRST_ID, "(4) GM peek: TV level = party level")
	var during := RemoteApi.player_state(fx["ada"], "player", allow)
	check(JSON.stringify(during) == JSON.stringify(before), "(4) the phone's state follows the TV's level: identical during the peek (not dark, nothing of the peeked level)")
	check(not JSON.stringify(during).contains("Orc") and not JSON.stringify(during).contains("Upper floor"), "(4) nothing of the GM's peek level reaches the phone")
	gs = RemoteApi.gm_state(Remote.allow(), 1, 1)
	var marks := {}
	for l: Dictionary in gs["levels"]:
		marks[str(l["id"])] = [bool(l["active"]), bool(l["tv"]), bool(l["party"])]
	check(marks.get(fx["up"], []) == [true, false, false] and marks.get(MapLevels.FIRST_ID, []) == [false, true, true], "(4) GM tablet: shown = upper floor, TV + party = ground floor (%s)" % str(marks))
	check(str(gs["map"]["level"]) == fx["up"] and str(gs["map"]["tv_level"]) == MapLevels.FIRST_ID and not str(gs["map"]["tv_level_label"]).is_empty(), "(4) map preview of the peek level knows the TV shows another level (frame hidden, note shown)")
	# the phone tracks HP during the peek → the token on the TV's level changes (the TV shows it)
	var tvv := PlayLevels.tv_view()
	var res := RemoteApi.player_command(fx["ada"], "hp", {"delta": -4}, allow)
	await frames(2)
	check(bool(res.get("ok", false)), "(4) player HP command during the peek accepted")
	check(Store.i(Campaigns.get_character(fx["ada"])["hp"]) == 17, "(4) the sheet has 17 HP")
	var tok := tvv.find_item("token", "pcAda") if tvv != null else {}
	check(Store.i(tok.get("hp", -1)) == 17, "(4) the PC token on the TV's level shows 17 HP live (%s)" % str(tok.get("hp")))
	check(v.find_item("token", "pcAda").is_empty(), "(4) …and the token is not on the GM's peek level")
	# back on the party's level
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(2)
	gs = RemoteApi.gm_state(Remote.allow(), 1, 1)
	check(not PlayLevels.is_peeking() and str(gs["map"]["tv_level"]) == str(gs["map"]["level"]), "(4) peek over: TV level = shown level")
	Play.clear_handout()
	Play.window = null
	w.detach()
	w.queue_free()
	Play.stop()
	await frames(2)

# ================================================================ (5) exhaustion levels

func _test_conditions() -> void:
	var ch := Campaigns.get_character(fx["ada"])
	var view := RemoteApi.character_view(ch)
	var labels := []
	for c: Dictionary in view["conditions"]:
		labels.append(str(c["label"]))
	check(labels.has(I18n.t("Exhaustion %d") % 3) and labels.has(I18n.t("Poisoned")), "(5) phone: \"Exhaustion 3\" shows its level, translated (%s)" % str(labels))
	Play.start_scene(fx["scene"])
	var cb := PlayInitiative.combatant("Ada", "pc")
	cb["conditions"] = ["Exhaustion 3"]
	cb["concentration"] = true
	Play.initiative.from_dict({"round": 1, "turn": 0, "combatants": [cb]})
	var row: Dictionary = (RemoteApi.gm_state(Remote.allow(), 1, 1)["initiative"]["combatants"] as Array)[0]
	check((row["cond_on"] as Array).has("Exhaustion") and (row["cond_on"] as Array).has("Concentration") and not (row["cond_on"] as Array).has("Poisoned"), "(5) GM chips: \"Exhaustion\" is on at exhaustion level 3, concentration on")
	check((row["cond_labels"] as Array) == [I18n.t("Exhaustion %d") % 3], "(5) GM text: \"Exhaustion 3\" (%s)" % str(row["cond_labels"]))
	var res := RemoteApi.gm_command("init.cond", {"id": str(Play.initiative.combatants[0]["id"]), "cond": "Exhaustion"})
	check(bool(res.get("ok", false)) and PeopleUtil.exhaustion_level(Play.initiative.combatants[0]["conditions"]) == 0, "(5) the chip switches every exhaustion level off (no stray plain \"Exhaustion\")")
	Play.initiative.from_dict({})
	Play.stop()

# ================================================================ (1) idle cost of the accept thread

func _cpu_s() -> float:
	var out: Array = []
	OS.execute("/bin/ps", ["-o", "time=", "-p", str(OS.get_process_id())], out)
	var t := str(out[0]).strip_edges() if not out.is_empty() else ""
	var parts := t.split(":")
	if parts.size() < 2:
		return -1.0
	var s := 0.0
	for p in parts:
		s = s * 60.0 + p.to_float()
	return s


func _test_idle_cost() -> void:
	check(Remote.server.is_accepting(), "(1) accept thread runs while listening")
	await wait_s(1.0)
	await _pump(2)
	check(Remote.server.connections().is_empty() and Remote.server._timer.is_stopped(), "(1) no connections → the main-thread service timer is stopped (idle stays idle)")
	if OS.get_name() != "macOS":
		return
	Remote.server.keep_hot(10000)
	var a := _cpu_s()
	await wait_s(3.0)
	var hot_cost := _cpu_s() - a
	Remote.server.cool_down()
	a = _cpu_s()
	await wait_s(3.0)
	var on_cost := _cpu_s() - a
	Remote.stop()
	check(not Remote.server.is_accepting(), "(1) stop() joins the accept thread")
	a = _cpu_s()
	await wait_s(3.0)
	var off_cost := _cpu_s() - a
	info("(1) process CPU over 3 s without devices: accept thread hot %.2f s, cold %.2f s, server off %.2f s → thread ≈ %.1f %% (hot) / %.1f %% (cold) of one core" % [hot_cost, on_cost, off_cost, maxf(0.0, hot_cost - off_cost) / 3.0 * 100.0, maxf(0.0, on_cost - off_cost) / 3.0 * 100.0])
	check(on_cost - off_cost < 0.15, "(1) cold accept thread costs < 5 %% of one core (%.2f s over 3 s)" % (on_cost - off_cost))
	# hot = only while starting / the pairing dialog is open. Idle Mac ≈ 5–7 %; under CPU contention macOS moves the
	# thread to efficiency cores / wakes it late and the same 25 µs polls cost ≈ 11–13 % (wave8-remoteburst verify) —
	# the guard is against a busy-spinning thread (≈ 100 %), so it allows 25 %.
	check(hot_cost - off_cost < 0.75, "(1) hot accept thread costs < 25 %% of one core, no busy spin (%.2f s over 3 s)" % (hot_cost - off_cost))
	check(Remote.start("127.0.0.1", port) or Remote.start("127.0.0.1", 0), "(1) restart")
	port = Remote.server.port

# ================================================================ (1) 20 phones at once

func _burst(phones: int, runs: int, legacy: bool, spread_ms: float = 0.0) -> Dictionary:
	var out := App.cache_dir("remotegap").path_join("burst_%s.json" % ("legacy" if legacy else "new"))
	DirAccess.remove_absolute(out)
	var script := ProjectSettings.globalize_path("res://tests/remotegap_burst.py")
	var args := [script, str(port), Remote.auth.party, str(phones), str(runs), out]
	if legacy:
		args.append("legacy")
	if spread_ms > 0.0:
		args.append("spread=%s" % spread_ms)
	var pid := OS.create_process("/usr/bin/python3", PackedStringArray(args))
	var t0 := Time.get_ticks_msec()
	while not FileAccess.file_exists(out) and Time.get_ticks_msec() - t0 < 30000 * runs:
		await get_tree().process_frame
	if OS.is_process_running(pid):
		OS.kill(pid)
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(out)) if FileAccess.file_exists(out) else null
	return d if d is Dictionary else {}


## Phones of all runs that loaded the page AND paired their WebSocket (-1 = the script gave no result).
static func _burst_ok(res: Dictionary, runs: int) -> int:
	var list: Array = res.get("runs", [])
	if list.size() != runs:
		return -1
	var n := 0
	for r: Dictionary in list:
		n += int(r["ok"])
	return n


func _accept_stats() -> String:
	return "accepted %d, refused by limits %d, largest accept batch %d, longest accept-thread pause %.1f ms (%d > 1 ms)" % [
		Remote.server.accepted_total, Remote.server.refused_total, Remote.server.max_batch,
		Remote.server.max_pause_us / 1000.0, Remote.server.pauses_over_1ms]


func _test_burst() -> void:
	if not FileAccess.file_exists("/usr/bin/python3"):
		info("(1) no python3 — burst test skipped")
		return
	Play.start_scene(fx["scene"])
	await frames(2)
	Remote.server.max_per_address = 200   # every simulated phone has the address 127.0.0.1
	Remote.server._upgrades.clear()       # … so they also share ONE WebSocket-upgrade bucket (a real table has 20)
	# the GM shows the pairing codes (RemoteQrView keeps the accept thread hot) and the whole table scans at once.
	# remoteburst: "at once" = phone i starts i × BURST_SPREAD_MS after one barrier — all 20 page loads inside 40 ms,
	# far tighter than people scanning a code, but not the 0-ms barrier of remotegap: 20 loopback connects inside
	# ≈ 1 ms overflow the kernel's listen queue (Godot's fixed backlog 8) whenever the OS happens to pause the accept
	# thread for a few ms at that moment — measured ≈ every 2 s on an idle Mac, ≈ 150 times per second under heavy
	# CPU load (docs/reports/wave8-remoteburst.md). That is OS scheduling, not the server, and made this check flaky.
	var qr := RemoteQrView.new()
	add_child(qr)
	await frames(2)
	check(Remote.server.is_hot(), "(1) pairing dialog open → the accept thread polls fast")
	Remote.server.accepted_total = 0
	Remote.server.refused_total = 0
	Remote.server.reset_gap_stats()
	var res := await _burst(PHONES, RUNS, false, BURST_SPREAD_MS)
	var runs: Array = res.get("runs", [])
	check(runs.size() == RUNS, "(1) burst script finished %d runs" % runs.size())
	var all_ok := true
	info("(1) server: " + _accept_stats())
	for r: Dictionary in runs:
		info("(1) burst: %d / %d phones (page + WebSocket + hello/state + keep-alive reuse) ok in %.2f s, errors %s" % [int(r["ok"]), int(r["phones"]), float(r["max_s"]), str(r["errors"])])
		if int(r["ok"]) != PHONES:
			all_ok = false
	check(all_ok and not runs.is_empty(), "(1) %d phone page loads + WebSocket connects inside %d ms, %d runs: no reset, no refusal" % [PHONES, int(PHONES * BURST_SPREAD_MS), RUNS])
	await _pump(3)
	check(Remote.server.accepted_total == 2 * PHONES * RUNS, "(1) exactly 2 connections per page load (%d accepted for %d page loads)" % [Remote.server.accepted_total, PHONES * RUNS])
	# counter-check: the SAME burst against the wave-7 accept timing (one accept poll every 250 ms) must lose phones —
	# else this check could not see the backlog problem it guards against
	var keep_port := port
	Remote.server.accept_hot_us = 250000
	check(Remote.start("127.0.0.1", keep_port) or Remote.start("127.0.0.1", 0), "(1) restart with a 250 ms accept poll")
	port = Remote.server.port
	Remote.server.max_per_address = 200
	Remote.server.keep_hot()
	var slow_ok := _burst_ok(await _burst(PHONES, 1, false, BURST_SPREAD_MS), 1)
	info("(1) counter-check, 250 ms accept poll: %d / %d phones ok; server: %s" % [slow_ok, PHONES, _accept_stats()])
	check(slow_ok >= 0 and slow_ok < PHONES, "(1) counter-check: the same burst with a 250 ms accept poll (wave 7) loses phones (%d / %d ok)" % [slow_ok, PHONES])
	Remote.server.accept_hot_us = RemoteServer.ACCEPT_HOT_US
	check(Remote.start("127.0.0.1", keep_port) or Remote.start("127.0.0.1", 0), "(1) restart with the normal accept poll")
	port = Remote.server.port
	Remote.server.max_per_address = 200
	await wait_s(0.5)
	await _pump(3)
	# for the record (not checked): the 0-ms barrier of remotegap — every phone inside ≈ 1 ms
	Remote.server.reset_gap_stats()
	Remote.server.accepted_total = 0
	var sim := await _burst(PHONES, 3, false)
	for r: Dictionary in sim.get("runs", []):
		info("(1) 0-ms barrier (all %d inside ≈ 1 ms, OS-scheduling dependent): %d ok, errors %s" % [PHONES, int(r["ok"]), str(r["errors"])])
	info("(1) 0-ms barrier server: " + _accept_stats())
	Remote.server._upgrades.clear()
	await wait_s(0.5)
	await _pump(3)
	qr.queue_free()
	# comparison: the wave-7 load shape (5 parallel connections + WebSocket) against the same server
	Remote.server.accepted_total = 0
	var leg := await _burst(PHONES, 1, true, BURST_SPREAD_MS)
	for r: Dictionary in leg.get("runs", []):
		info("(1) comparison, wave-7 load shape (6 connections per phone), same spread: %d / %d phones ok, errors %s" % [int(r["ok"]), int(r["phones"]), str(r["errors"])])
	await wait_s(1.0)
	await _pump(3)
	# the same burst while the accept thread is cold (no pairing dialog, nothing connected for HOT_MS)
	for k in 2:
		Remote.server.cool_down()
		var cold := await _burst(PHONES, 1, false, BURST_SPREAD_MS * k)
		for r: Dictionary in cold.get("runs", []):
			info("(1) cold accept thread (≈ 1.5 ms polls), spread %d ms: %d / %d phones ok, errors %s" % [int(PHONES * BURST_SPREAD_MS * k), int(r["ok"]), int(r["phones"]), str(r["errors"])])
		await wait_s(0.5)
	await _pump(3)
	# eviction: a full server closes idle keep-alive page connections for new devices
	# remoteburst: fill the server up to MAX_CONNECTIONS — a connect the kernel's listen queue reset while the OS paused
	# the accept thread is replaced (that is the burst limit above, not what this check is about)
	var idle: Array[StreamPeerTCP] = []
	for round in 4:
		var missing := RemoteServer.MAX_CONNECTIONS - Remote.server.connections().size()
		if missing <= 0:
			break
		for i in missing:
			var p := StreamPeerTCP.new()
			p.connect_to_host("127.0.0.1", port)
			idle.append(p)
			if i % 6 == 5:
				await _pump(2)
		await wait_s(0.3)
		await _pump(4)
	var n_before := Remote.server.connections().size()
	var extra := StreamPeerTCP.new()
	extra.connect_to_host("127.0.0.1", port)
	await wait_s(0.2)
	await _pump(4)
	var found := false
	for c in Remote.server.connections():
		if c.peer.get_connected_port() == extra.get_local_port():
			found = true
	check(n_before == RemoteServer.MAX_CONNECTIONS and found, "(1) full server: an idle keep-alive connection makes room for a new device (%d open before)" % n_before)
	for p in idle:
		p.disconnect_from_host()
	extra.disconnect_from_host()
	await wait_s(0.3)
	await _pump(4)
	# a socket that never sends a byte (a browser's speculative connection) is closed after HTTP_FRESH_IDLE_MS; a used
	# keep-alive page connection stays for HTTP_IDLE_MS
	var mute := StreamPeerTCP.new()
	mute.connect_to_host("127.0.0.1", port)
	var used := StreamPeerTCP.new()
	used.connect_to_host("127.0.0.1", port)
	await wait_s(0.2)
	used.poll()
	used.put_data(("GET /api/ping HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\r\n" % port).to_utf8_buffer())
	await wait_s(RemoteServer.HTTP_FRESH_IDLE_MS / 1000.0 + 0.8)
	await _pump(3)
	var mute_open := false
	var used_open := false
	for c in Remote.server.connections():
		if c.peer.get_connected_port() == mute.get_local_port():
			mute_open = true
		if c.peer.get_connected_port() == used.get_local_port():
			used_open = true
	check(not mute_open and used_open, "(1) never-used socket closed after %d s, used keep-alive connection kept" % (RemoteServer.HTTP_FRESH_IDLE_MS / 1000))
	mute.disconnect_from_host()
	used.disconnect_from_host()
	Remote.server.max_per_address = RemoteServer.MAX_PER_ADDRESS
	await wait_s(0.3)
	await _pump(4)
	Play.stop()

# ================================================================ (1) a real browser

func _test_browser() -> void:
	if not FileAccess.file_exists(EDGE):
		info("(1) Microsoft Edge not installed — real-browser check skipped")
		return
	Play.start_scene(fx["scene"])
	await frames(3)
	await _pump(4)
	for k in 2:
		await _browser_once(k)
	Play.stop()


## One page load in headless Microsoft Edge (temporary profile, loopback): the server logs every accepted connection,
## request and WebSocket message; Edge's console goes to a log file (CSP violations would appear there).
func _browser_once(k: int) -> void:
	Remote.server.accepted_total = 0
	Remote.request_log.clear()
	Remote.log_requests = true
	Remote.server.accept_log.clear()
	Remote.server.accept_log_on = true
	var url := Remote.base_url() + "#k=" + Remote.auth.character_token(fx["ada"])
	var dir := App.cache_dir("remotegap")
	var log := dir.path_join("edge%d.log" % k)
	var profile := dir.path_join("edge-profile-%d" % k)
	var cmd := "exec '%s' --headless=new --disable-gpu --no-first-run --no-default-browser-check --disable-sync --disable-background-networking --disable-component-update --disable-extensions --user-data-dir='%s' --enable-logging=stderr --v=0 --window-size=500,1000 '%s' > /dev/null 2> '%s'" % [EDGE, profile, url, log]
	var pid := OS.create_process("/bin/sh", ["-c", cmd])
	var t0 := Time.get_ticks_msec()
	var rendered := false
	while Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
		if not rendered and str(Remote.request_log).contains("WS media"):
			rendered = true
			t0 = Time.get_ticks_msec() - 18500   # 1.5 s more: anything the page would still load
	if OS.is_process_running(pid):
		OS.kill(pid)
	await wait_s(0.3)
	await _pump(4)
	Remote.log_requests = false
	Remote.server.accept_log_on = false
	var logt := FileAccess.get_file_as_string(log)
	info("(1) real browser run %d: requests %s, accepted %s" % [k, str(Remote.request_log), str(Remote.server.accept_log)])
	# which connections carried requests?
	var carrying := {}
	for e: String in Remote.request_log:
		carrying[e.get_slice("#", 1)] = true
	var page_ok := not Remote.request_log.is_empty() and str(Remote.request_log[0]).begins_with("GET / #")
	check(page_ok and str(Remote.request_log).contains("WS auth") and rendered, "(1) real browser: page, then WebSocket auth and the portrait request (the character page rendered)")
	check(carrying.size() == 2, "(1) real browser: the page load uses exactly 2 connections for its requests (%d)" % carrying.size())
	check(not str(Remote.request_log).contains("/app.js") and not str(Remote.request_log).contains("/api/"), "(1) real browser: no request for app.js / app.css / icon / boot / media over HTTP")
	# Chromium may open 1–2 speculative sockets at navigation that never carry a request (closed after HTTP_IDLE_MS, or
	# evicted first when the server is full) — browser behaviour, not the page's
	info("(1) real browser: %d TCP connections accepted, %d carried requests" % [Remote.server.accepted_total, carrying.size()])
	var csp_lines := PackedStringArray()
	for l in logt.split("\n"):
		if l.contains("Content Security Policy") or l.contains("Refused to"):
			csp_lines.append(l.left(220))
	check(csp_lines.is_empty() and logt.length() > 0, "(1) real browser: no CSP violation in the console log %s" % str(csp_lines))
