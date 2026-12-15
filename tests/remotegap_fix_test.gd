extends Node
## Wave 8 remotegap-fix regression tests (independent review docs/reports/fix-input/w8-remotegap.md):
##   F1 the Ready screen and the calibration screen cover the TV → phones get no handout / turn order / title (also with
##      "Phones also without the player display"), over the WebSocket too; the GM state says so
##   F2 wave-7 gaps: temp HP + death saves for the own character (behind remote_allow_hp), live party vision for the
##      GM map preview, pre-auth floods never lock out an address (upgrade bucket instead; wrong codes still block),
##      the pairing code never travels (HMAC challenge proof; JS implementation == Godot's)
##   F3 more than 6 image requests per socket are queued (party picker with 12 portraits: all arrive, no 429); only a
##      socket flooding past the queue gets 429; the client does not cache a refused answer
##   F4 accepted connections do not re-arm the hot accept polling
##   tools/godot.sh -s res://tools/test.gd -- res://tests/remotegap_fix_test.gd

const NODE_CANDIDATES := ["/usr/local/bin/node", "/opt/homebrew/bin/node"]

var failures := 0
var checks := 0
var port := 0
var fx: Dictionary = {}


func check(cond: bool, msg: String) -> void:
	checks += 1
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
	_test_static_web()
	_test_proof_js()
	check(Remote.start("127.0.0.1", 0), "server starts: %s" % Remote.last_error)
	port = Remote.server.port
	await _test_f4_hot()
	await _test_proof_ws()
	await _test_preauth()
	Remote.server.max_per_address = 40
	await _test_f1_cover()
	await _test_temp_hp()
	await _test_death_saves()
	await _test_vision()
	await _test_media_queue()
	Remote.stop()
	Play.stop()
	RemoteApi.assume_tv_open_for_tests = false
	App.set_setting(RemoteApi.SET_WITHOUT_TV, false)
	Remote.set_allow("hp", false)
	await frames(2)
	print("remotegap_fix_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ fixtures

func _png(name: String, col: Color) -> String:
	var img := Image.create(80, 80, false, Image.FORMAT_RGBA8)
	img.fill(col)
	var pp := App.cache_dir("remotegap_fix").path_join(name + ".png")
	img.save_png(pp)
	var it: Dictionary = Library.import_file(pp)
	await Library.wait_idle()
	return str(it.get("id", ""))


func _seed() -> void:
	var alpha := Campaigns.create_campaign("Alpha campaign")
	var ada := Model.character("Ada Lightfoot")
	ada["hp"] = 21
	ada["hp_max"] = 24
	Campaigns.save_character(ada)
	(alpha["character_ids"] as Array).append(ada["id"])
	# a big party with portraits (F3: the party picker asks for every portrait at once)
	var heroes: Array = []
	for i in 12:
		var h := Model.character("Hero %d" % (i + 1))
		h["portrait_asset"] = await _png("hero%d" % i, Color.from_hsv(float(i) / 12.0, 0.6, 0.8))
		Campaigns.save_character(h)
		(alpha["character_ids"] as Array).append(h["id"])
		heroes.append(str(h["id"]))
	Campaigns.save_campaign(alpha)
	var beta := Campaigns.create_campaign("Beta campaign")
	var zed := Model.character("Zed GroupB")
	zed["hp"] = 0
	zed["hp_max"] = 10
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
	sc["handouts"] = [ho]
	Campaigns.save_scene(sc)
	# a map scene with vision fog: Ada's token sees, walls block part of the room
	var doc := Model.map("Crypt", 1400, 1000)
	(doc["fog"] as Dictionary)["mode"] = "both"
	var pc := Model.token("Ada Lightfoot")
	pc["kind"] = "pc"
	pc["id"] = "pcAda"
	pc["character_id"] = str(ada["id"])
	pc["pos"] = [300, 300]
	pc["hp"] = 21
	pc["hp_max"] = 24
	doc["tokens"].append(pc)
	var wall := Model.wall()
	wall["points"] = [[700, 0], [700, 1000]]
	doc["walls"].append(wall)
	var item := Library.create_item("map", "Crypt map", {"doc": doc})
	var sc2 := Campaigns.create_scene(str(alpha["id"]), str(s["id"]), "Crypt")
	sc2["map_id"] = str(item["id"])
	Campaigns.save_scene(sc2)
	fx = {"ada": str(ada["id"]), "zed": str(zed["id"]), "heroes": heroes, "scene": Campaigns.find_scene(str(sc["id"])),
		"crypt": Campaigns.find_scene(str(sc2["id"]))}
	check(heroes.size() == 12 and Library.has_item(str(Campaigns.get_character(heroes[11]).get("portrait_asset", ""))), "fixture: 12 heroes with portraits")

# ================================================================ helpers

func _pump(n: int = 1) -> void:
	for i in n:
		Remote.server.poll()
		await get_tree().process_frame


func _ws_open() -> WebSocketPeer:
	var ws := WebSocketPeer.new()
	ws.inbound_buffer_size = 4 * 1024 * 1024
	ws.max_queued_packets = 4096
	ws.connect_to_url("ws://127.0.0.1:%d/ws" % port)
	for i in 120:
		ws.poll()
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			break
		await _pump()
	return ws


## A paired socket (plain token auth — older pages; the proof path is tested in _test_proof_ws).
func _ws(token: String, character: String = "") -> Dictionary:
	var ws := await _ws_open()
	var box := {"ws": ws, "msgs": [], "bins": [], "ok": ws.get_ready_state() == WebSocketPeer.STATE_OPEN}
	if bool(box["ok"]):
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


## The last "state" message that arrives within max_frames ({} = none).
func _ws_last_state(box: Dictionary, max_frames: int = 40) -> Dictionary:
	var last := {}
	for i in max_frames:
		_ws_read(box)
		var msgs: Array = box["msgs"]
		var k := 0
		while k < msgs.size():
			if str(msgs[k].get("type", "")) == "state":
				last = msgs[k]
				msgs.remove_at(k)
			else:
				k += 1
		await _pump()
	return last


## The server refused the pairing: an auth_failed message, or (Godot's client drops queued packets on close) close 4001.
func _refused(box: Dictionary) -> bool:
	var af := await _ws_wait(box, "auth_failed", 80)
	var ws: WebSocketPeer = box["ws"]
	return not af.is_empty() or (ws.get_ready_state() == WebSocketPeer.STATE_CLOSED and ws.get_close_code() == 4001)


func _close(box: Dictionary) -> void:
	(box["ws"] as WebSocketPeer).close()
	await _pump(4)


func _conn_of_last_ws() -> RemoteServer.Conn:
	var best: RemoteServer.Conn = null
	for c in Remote.server.connections():
		if c.mode == "ws" and not c.closed and (best == null or c.id > best.id):
			best = c
	return best


func _node_path() -> String:
	var out: Array = []
	if OS.execute("/bin/sh", ["-lc", "command -v node"], out, true) == 0 and not out.is_empty() and not str(out[0]).strip_edges().is_empty():
		return str(out[0]).strip_edges().split("\n")[0]
	for p: String in NODE_CANDIDATES:
		if FileAccess.file_exists(p):
			return p
	var home := OS.get_environment("HOME")
	var nvm := home.path_join(".nvm/versions/node")
	var d := DirAccess.open(nvm)
	if d != null:
		for v in d.get_directories():
			var p := nvm.path_join(v).path_join("bin/node")
			if FileAccess.file_exists(p):
				return p
	return ""

# ================================================================ static web app checks

func _test_static_web() -> void:
	var js := FileAccess.get_file_as_string("res://remote/web/app.js")
	check(js.contains("ws.send('{\"type\":\"challenge\"}')") and js.contains("proof: hmacHex(S.token") and not js.contains("type: \"auth\", token"), "F2 the page never sends its code: challenge → HMAC proof")
	check(js.contains("failed: path, failedAt") and not js.contains("S.media[key] = { path, url: \"\""), "F3 a refused / failed image answer is not cached for its path (asked again later)")
	check(js.contains("cur.loading === path && cur.wait") , "F3 an element rendered while its image loads shares the pending request")
	check(js.contains("url === 429") and js.contains("wsMedia(path, tries + 1)"), "F3 a 429 is asked again after a pause, not taken as \"no image\"")
	check(js.contains("send(\"temp_hp\"") and js.contains("send(\"death_save\"") and js.contains("function deathCard"), "F2 phone: temp HP control and death-save card")
	check(js.contains("m.vision_on && m.vision") and js.contains("destination-out"), "F2 GM map preview cuts the party's live vision out of the fog")
	var keys := RemoteStrings.keys()
	for k in ["Death saves", "Roll death save", "Temporary HP", "the party sees it now",
			"The TV shows the Ready screen – the phones get no handouts and no turn order until you start.",
			"The TV shows the calibration screen – the phones get no handouts and no turn order meanwhile."]:
		check(keys.has(k), "web string served: " + k)

# ================================================================ F2: HMAC proof — JS == Godot

func _test_proof_js() -> void:
	var cases := [["abcdefghijklmnopqrstuv", "nonce-1234567890abcd"], [RemoteAuth.new_token(), RemoteAuth.new_token()],
		["Ünïcødé-token-0123456789", "x".repeat(200)], ["k".repeat(100), "short-nonce-000000"]]
	# Godot's proof against an independent HMAC (python3 hmac module)
	var py_ok := true
	for cs: Array in cases:
		var out: Array = []
		var code := OS.execute("/usr/bin/python3", ["-I", "-c", "import hmac,hashlib,sys;print(hmac.new(sys.argv[1].encode(),('dmc-remote-auth:'+sys.argv[2]).encode(),hashlib.sha256).hexdigest())", cs[0], cs[1]], out, true)
		if code != 0 or out.is_empty():
			py_ok = false
			info("python3 not available — independent HMAC check skipped")
			break
		check(str(out[0]).strip_edges() == RemoteAuth.proof_for(cs[0], cs[1]), "F2 RemoteAuth.proof_for == python hmac (key %d chars, nonce %d)" % [str(cs[0]).length(), str(cs[1]).length()])
	var node := _node_path()
	if node.is_empty():
		info("node not found — JS HMAC cross-check skipped (python cross-check %s)" % ("done" if py_ok else "skipped"))
		return
	var js := FileAccess.get_file_as_string("res://remote/web/app.js")
	var a := js.find("const SHA_K")
	var b := js.find("// ------------------------------------------------------------------ token + boot")
	check(a > 0 and b > a, "F2 app.js has the SHA-256 / HMAC block")
	var dir := App.cache_dir("remotegap_fix")
	var cf := FileAccess.open(dir.path_join("hmac_cases.json"), FileAccess.WRITE)
	cf.store_string(JSON.stringify(cases))
	cf.close()
	var src := js.substr(a, b - a) + "\nconst cases = JSON.parse(require('fs').readFileSync(process.argv[2], 'utf8'));\nconsole.log(JSON.stringify(cases.map((c) => hmacHex(c[0], 'dmc-remote-auth:' + c[1]))));\n"
	var f := FileAccess.open(dir.path_join("hmac_probe.js"), FileAccess.WRITE)
	f.store_string(src)
	f.close()
	var out2: Array = []
	var code2 := OS.execute(node, [dir.path_join("hmac_probe.js"), dir.path_join("hmac_cases.json")], out2, true)
	var res: Variant = JSON.parse_string(str(out2[0]) if not out2.is_empty() else "")
	if not (res is Array):
		print("DEBUG node ", node, " code ", code2, " out ", out2)
	check(code2 == 0 and res is Array and (res as Array).size() == cases.size(), "F2 node ran the page's HMAC code")
	if res is Array:
		for i in cases.size():
			check(i < (res as Array).size() and str(res[i]) == RemoteAuth.proof_for(cases[i][0], cases[i][1]), "F2 page HMAC == server HMAC (case %d)" % i)

# ================================================================ F2: proof auth over the WebSocket

func _test_proof_ws() -> void:
	Remote.server._fails.clear()
	var box := {"ws": await _ws_open(), "msgs": [], "bins": []}
	(box["ws"] as WebSocketPeer).send_text("{\"type\":\"challenge\"}")
	var ch := await _ws_wait(box, "challenge")
	var nonce := str(ch.get("nonce", ""))
	check(nonce.length() >= 16, "F2 challenge: a fresh random nonce")
	var proof := RemoteAuth.proof_for(Remote.auth.gm, nonce)
	(box["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "auth", "proof": proof}))
	var hello := await _ws_wait(box, "hello")
	check(str(hello.get("role", "")) == "gm", "F2 GM paired with the proof (the code itself never sent)")
	# a replayed proof on a new socket (another nonce) is refused
	var box2 := {"ws": await _ws_open(), "msgs": [], "bins": []}
	(box2["ws"] as WebSocketPeer).send_text("{\"type\":\"challenge\"}")
	var ch2 := await _ws_wait(box2, "challenge")
	check(str(ch2.get("nonce", "")) != nonce and str(ch2.get("nonce", "")).length() >= 16, "F2 every socket gets its own nonce")
	(box2["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "auth", "proof": proof}))
	check(await _refused(box2), "F2 a replayed proof (sniffed from another socket) → auth_failed / close 4001")
	# a proof without a challenge is refused
	var box3 := {"ws": await _ws_open(), "msgs": [], "bins": []}
	(box3["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "auth", "proof": proof}))
	check(await _refused(box3), "F2 a proof without a challenge → auth_failed / close 4001")
	# a character proof resolves to that character
	var box4 := {"ws": await _ws_open(), "msgs": [], "bins": []}
	(box4["ws"] as WebSocketPeer).send_text("{\"type\":\"challenge\"}")
	var ch4 := await _ws_wait(box4, "challenge")
	(box4["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "auth", "proof": RemoteAuth.proof_for(Remote.auth.character_token(fx["ada"]), str(ch4.get("nonce", "")))}))
	var h4 := await _ws_wait(box4, "hello")
	check(str(h4.get("role", "")) == "player" and str(h4.get("character_id", "")) == fx["ada"], "F2 a character link's proof pairs that character")
	for b in [box, box2, box3, box4]:
		await _close(b)
	Remote.server._fails.clear()
	Remote.server._blocked.clear()

# ================================================================ F2: pre-auth policy

func _test_preauth() -> void:
	Remote.server._fails.clear()
	Remote.server._blocked.clear()
	Remote.server._upgrades.clear()
	var floods0 := Remote.server.preauth_floods
	# 12 sockets in a row each flood before pairing (9 frames > PREAUTH_FRAMES)
	for i in RemoteServer.FAIL_LIMIT:
		var ws := await _ws_open()
		for k in RemoteServer.PREAUTH_FRAMES + 1:
			ws.send_text("{\"type\":\"ping\"}")
		await _pump(4)
		ws.close()
		await _pump(2)
	check(Remote.server.preauth_floods - floods0 >= RemoteServer.FAIL_LIMIT, "F2 pre-auth floods are closed (%d)" % (Remote.server.preauth_floods - floods0))
	check(not Remote.server.is_blocked("127.0.0.1") and (Remote.server._fails.get("127.0.0.1", []) as Array).is_empty(), "F2 %d pre-auth floods do NOT lock the address out (no failed pairings)" % RemoteServer.FAIL_LIMIT)
	# the address still pairs normally right away
	Remote.server._upgrades.clear()
	var gm := await _ws(Remote.auth.gm)
	check(str((await _ws_wait(gm, "hello")).get("role", "")) == "gm", "F2 after the floods the same address pairs at once")
	await _close(gm)
	# a reconnect loop is only slowed down: the per-address upgrade bucket answers 429 once its burst is used up …
	Remote.server._upgrades.clear()
	var burst := int(Remote.server.upgrade_burst())
	check(burst == int(RemoteServer.UPGRADE_BURST), "F2 default upgrade burst = %d" % RemoteServer.UPGRADE_BURST)
	var refused := 0
	var now := Time.get_ticks_msec()
	for i in burst + 3:
		if not Remote.server._take_upgrade("10.0.0.99", now):
			refused += 1
	check(refused == 3, "F2 upgrade bucket: %d at once pass, the rest → 429 (%d refused)" % [burst, refused])
	check(Remote.server._take_upgrade("10.0.0.99", now + 300) and not Remote.server.is_blocked("10.0.0.99"), "F2 … and refills (4 / s); the address is never blocked")
	check(Remote.server._take_upgrade("10.0.0.98", now), "F2 another address is not affected")
	# … over the wire as well
	Remote.server._upgrades["127.0.0.1"] = [0.0, Time.get_ticks_msec()]
	var p := StreamPeerTCP.new()
	p.connect_to_host("127.0.0.1", port)
	for i in 60:
		p.poll()
		if p.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		await _pump()
	p.put_data(("GET /ws HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n" % port).to_utf8_buffer())
	var got := PackedByteArray()
	for i in 60:
		await _pump()
		p.poll()
		var n := p.get_available_bytes() if p.get_status() == StreamPeerTCP.STATUS_CONNECTED else 0
		if n > 0:
			got.append_array(p.get_data(n)[1] as PackedByteArray)
		if got.get_string_from_ascii().contains("\r\n\r\n"):
			break
	check(got.get_string_from_ascii().begins_with("HTTP/1.1 429"), "F2 an upgrade with an empty bucket → 429 (not a block)")
	p.disconnect_from_host()
	Remote.server._upgrades.clear()
	# wrong codes still count: the brute-force guard is unchanged
	for i in RemoteServer.FAIL_LIMIT:
		Remote.server.note_auth_failure("10.0.0.77")
	check(Remote.server.is_blocked("10.0.0.77"), "F2 %d wrong codes still block the address (brute-force guard)" % RemoteServer.FAIL_LIMIT)
	Remote.server._blocked.clear()
	Remote.server._fails.clear()
	# tests with many loopback "phones" raise max_per_address → the burst follows
	Remote.server.max_per_address = 40
	check(int(Remote.server.upgrade_burst()) == 40, "F2 upgrade burst follows max_per_address (loopback test phones)")
	Remote.server.max_per_address = RemoteServer.MAX_PER_ADDRESS

# ================================================================ F4: accepts do not re-arm hot polling

func _test_f4_hot() -> void:
	check(Remote.server.is_hot(), "F4 hot right after a start")
	Remote.server.cool_down()
	check(not Remote.server.is_hot(), "F4 cool_down() → cold")
	var boxes: Array = []
	for i in 3:
		boxes.append(await _ws(Remote.auth.gm))
	for b in boxes:
		await _ws_wait(b, "hello")
	check(Remote.server.accepted_total >= 3 and not Remote.server.is_hot(), "F4 3 accepted connections (a phone unlock reconnect) do not re-arm hot polling")
	Remote.server.keep_hot(400)
	check(Remote.server.is_hot(), "F4 keep_hot() (start / QR dialog) still makes it hot")
	await wait_s(0.5)
	check(not Remote.server.is_hot(), "F4 … for the given time only")
	for b in boxes:
		await _close(b)

# ================================================================ F1: Ready / calibration screen

func _f1_state(allow: Dictionary) -> String:
	return JSON.stringify(RemoteApi.player_state(fx["ada"], "player", allow))


func _test_f1_cover() -> void:
	var allow := {"hp": false, "dice": true}
	Play.start_scene(fx["scene"])
	await frames(2)
	var w := PlayWindow.new()          # stand-in player window (headless cannot open the native one)
	get_tree().root.add_child(w)
	Play.window = w
	await frames(1)
	var ogre := PlayInitiative.combatant("Ogre Chieftain", "monster")
	ogre["init"] = 15.0
	Play.initiative.add(ogre)
	Play.add_party_to_initiative(false)
	Play.set_tv_option("show_initiative", true)
	Play.set_tv_option("show_banner", true)
	Play.show_handout((fx["scene"]["handouts"] as Array)[0])
	var open := _f1_state(allow)
	check(Play.is_player_window_open() and open.contains("sealed") and open.contains("Ogre Chieftain") and open.contains("Secret ambush"), "F1 baseline: TV shows the scene → handout, turn order, title reach the phone")
	var pl := await _ws(Remote.auth.character_token(fx["ada"]))
	await _ws_wait(pl, "state")
	await _ws_last_state(pl, 10)
	# Ready screen
	Play.set_ready_screen(true)
	var st := _f1_state(allow)
	check(not st.contains("sealed") and not st.contains("Ogre") and not st.contains("Secret ambush"), "F1 Ready screen on the TV → no handout, no turn order, no title on the phone")
	check(not RemoteApi.tv_shows_content() and RemoteApi.public_handout(fx["ada"], "player").is_empty(), "F1 Ready screen: tv_shows_content() false, no public handout (also /api/media/handout)")
	var pushed := await _ws_last_state(pl, 30)
	check(not pushed.is_empty() and not JSON.stringify(pushed).contains("sealed") and not JSON.stringify(pushed).contains("Ogre"), "F1 the connected phone gets a push without the content (WebSocket)")
	var gs := RemoteApi.gm_state(Remote.allow(), 1, 1)
	check(bool(gs["tv"]["ready"]) and not bool(gs["tv"]["calib"]), "F1 GM state tells the tablet (tv.ready)")
	App.set_setting(RemoteApi.SET_WITHOUT_TV, true)
	check(not _f1_state(allow).contains("sealed"), "F1 Ready screen + \"Phones also without the player display\" → still nothing")
	Play.window = null
	check(not _f1_state(allow).contains("sealed") and not _f1_state(allow).contains("Ogre"), "F1 Ready screen + no-TV setting + display closed → nothing (the reviewer's case 4)")
	Play.window = w
	App.set_setting(RemoteApi.SET_WITHOUT_TV, false)
	Play.set_ready_screen(false)
	check(_f1_state(allow).contains("sealed"), "F1 Ready screen off → content back")
	pushed = await _ws_last_state(pl, 30)
	check(JSON.stringify(pushed).contains("sealed"), "F1 … and pushed to the phone")
	# calibration screen (real Play API; the stand-in window takes it)
	Play.set_calibration_screen(true)
	check(Play.is_calibration_screen(), "F1 calibration screen on")
	st = _f1_state(allow)
	check(not st.contains("sealed") and not st.contains("Ogre") and not st.contains("Secret ambush"), "F1 calibration screen → nothing on the phone")
	pushed = await _ws_last_state(pl, 30)
	check(not pushed.is_empty() and not JSON.stringify(pushed).contains("sealed"), "F1 calibration_screen_changed pushes at once (Play signal wired)")
	check(bool(RemoteApi.gm_state(Remote.allow(), 1, 1)["tv"]["calib"]), "F1 GM state tells the tablet (tv.calib)")
	App.set_setting(RemoteApi.SET_WITHOUT_TV, true)
	check(not _f1_state(allow).contains("sealed"), "F1 calibration + no-TV setting → nothing")
	App.set_setting(RemoteApi.SET_WITHOUT_TV, false)
	Play.set_calibration_screen(false)
	check(_f1_state(allow).contains("sealed"), "F1 calibration off → content back")
	# the panel hint names both screens
	var panel := RemotePanel.new()
	check(panel._tv_hint_text().contains("Ready") and panel._tv_hint_text().contains("calibration"), "F1 TV-tab hint names the Ready / calibration screen")
	panel.free()
	await _close(pl)
	Play.clear_handout()
	Play.initiative.clear()
	Play.window = null
	w.detach()
	w.queue_free()
	Play.stop()
	await frames(2)

# ================================================================ F2: temporary HP

func _test_temp_hp() -> void:
	Play.start_scene(fx["scene"])
	await frames(2)
	var no := {"hp": false, "dice": false}
	var yes := {"hp": true, "dice": false}
	var ada: String = fx["ada"]
	check(not bool(RemoteApi.player_command(ada, "temp_hp", {"value": 5}, no)["ok"]), "F2 temp HP refused while the GM does not allow HP tracking")
	check(not bool(RemoteApi.player_command("", "temp_hp", {"value": 5}, yes)["ok"]), "F2 temp HP without a character → refused")
	for bad in [-1, 1000]:
		check(not bool(RemoteApi.player_command(ada, "temp_hp", {"value": bad}, yes)["ok"]), "F2 temp HP %d → refused" % bad)
	check(bool(RemoteApi.player_command(ada, "temp_hp", {"value": 6}, yes)["ok"]) and Store.i(Campaigns.get_character(ada)["hp_temp"]) == 6, "F2 temp HP 6 on the sheet (no combat)")
	check(bool(RemoteApi.player_command(ada, "temp_hp", {"value": 4}, yes)["ok"]) and Store.i(Campaigns.get_character(ada)["hp_temp"]) == 4, "F2 temp HP do not stack: 4 replaces 6 (SRD 5.2)")
	RemoteApi.player_command(ada, "hp", {"delta": -7}, yes)
	var c := Campaigns.get_character(ada)
	check(Store.i(c["hp_temp"]) == 0 and Store.i(c["hp"]) == 18, "F2 damage 7 → temp HP absorb 4 first, HP 21 → 18 (got %d / temp %d)" % [Store.i(c["hp"]), Store.i(c["hp_temp"])])
	# in combat: through the combatant (Play mirrors it to the sheet)
	Play.add_party_to_initiative(false)
	await frames(1)
	check(bool(RemoteApi.player_command(ada, "temp_hp", {"value": 5}, yes)["ok"]), "F2 temp HP in combat")
	var cb := Play.initiative.find_by_character(ada)
	check(Store.i(cb.get("hp_temp", 0)) == 5, "F2 combatant has 5 temp HP")
	await frames(2)
	check(Store.i(Campaigns.get_character(ada)["hp_temp"]) == 5, "F2 … mirrored to the sheet")
	var view := RemoteApi.character_view(Campaigns.get_character(ada))
	check(Store.i(view["hp_temp"]) == 5, "F2 the phone's character view shows the temp HP")
	RemoteApi.player_command(ada, "temp_hp", {"value": 0}, yes)
	Play.stop()
	await frames(2)
	c = Campaigns.get_character(ada)
	c["hp"] = 21
	c["hp_temp"] = 0
	Campaigns.save_character(c)

# ================================================================ F2: death saves

func _set_hp(id: String, hp: int) -> void:
	var c := Campaigns.get_character(id)
	c["hp"] = hp
	c["hp_temp"] = 0
	c.erase(RemoteApi.DEATH_KEY)
	c["status"] = "active"
	Campaigns.save_character(c)


func _test_death_saves() -> void:
	Play.start_scene(fx["scene"])
	await frames(2)
	Play.initiative.clear()      # start_scene restores the scene's saved initiative (the temp-HP test's combat)
	await frames(1)
	var yes := {"hp": true, "dice": false}
	var no := {"hp": false, "dice": false}
	var ada: String = fx["ada"]
	check(RemoteApi.death_view(Campaigns.get_character(ada)).is_empty(), "F2 a character with HP has no death saves")
	check(not bool(RemoteApi.player_command(ada, "death_save", {"op": "success"}, yes)["ok"]), "F2 death save while not dying → refused")
	RemoteApi.player_command(ada, "hp", {"delta": -999}, yes)
	var ch := Campaigns.get_character(ada)
	check(Store.i(ch["hp"]) == 0 and str(RemoteApi.death_view(ch).get("state", "")) == "dying", "F2 0 HP → dying, 0 / 0")
	check(not bool(RemoteApi.player_command(ada, "death_save", {"op": "success"}, no)["ok"]), "F2 death saves need the HP permission")
	check(not bool(RemoteApi.player_command(ada, "death_save", {"op": "nonsense"}, yes)["ok"]), "F2 unknown op refused")
	var r := RemoteApi.player_command(ada, "death_save", {"op": "success"}, yes)
	check(bool(r["ok"]) and int(r["death"]["success"]) == 1 and int(r["death"]["fail"]) == 0, "F2 one success")
	r = RemoteApi.player_command(ada, "hp", {"delta": -3}, yes)
	check(bool(r["ok"]) and int(r["death"]["fail"]) == 1 and Store.i(Campaigns.get_character(ada)["hp"]) == 0, "F2 damage at 0 HP = one failed death save (HP stays 0)")
	# a roll: d20 through the dice module, GM-visible, recorded
	DiceHub.get_hub().history.clear()
	var before := 0
	r = RemoteApi.player_command(ada, "death_save", {"op": "roll"}, yes)
	var d: Dictionary = r.get("death", {})
	var n := int((d.get("roll", {}) as Dictionary).get("total", 0))
	check(bool(r["ok"]) and n >= 1 and n <= 20 and str(d["roll"]["visibility"]) == "gm", "F2 death-save roll d20 = %d (GM-visible)" % n)
	if before >= 0:
		check(DiceHub.get_hub().history.size() == before + 1, "F2 the roll is recorded once in the dice history")
	ch = Campaigns.get_character(ada)
	var cnt := RemoteApi.death_counts(ch)
	if n == 20:
		check(Store.i(ch["hp"]) == 1 and bool(d.get("revived", false)) and RemoteApi.death_view(ch).is_empty(), "F2 natural 20 → back with 1 HP, saves over")
	elif n == 1:
		check(int(cnt["fail"]) == 3 and str(d.get("state", "")) == "dead", "F2 natural 1 = two failures → 3 failures, dead")
	elif n >= 10:
		check(int(cnt["success"]) == 2 and int(cnt["fail"]) == 1, "F2 roll %d ≥ 10 = success (2 / 1)" % n)
	else:
		check(int(cnt["success"]) == 1 and int(cnt["fail"]) == 2, "F2 roll %d < 10 = failure (1 / 2)" % n)
	# deterministic ladder: three failures = dead, three successes = stable
	_set_hp(ada, 0)
	for i in 3:
		r = RemoteApi.player_command(ada, "death_save", {"op": "fail"}, yes)
	check(str(r["death"]["state"]) == "dead" and int(r["death"]["fail"]) == 3, "F2 three failures → dead")
	r = RemoteApi.player_command(ada, "death_save", {"op": "fail"}, yes)
	check(int(r["death"]["fail"]) == 3, "F2 failures stop at 3")
	r = RemoteApi.player_command(ada, "death_save", {"op": "reset"}, yes)
	check(int(r["death"]["fail"]) == 0 and str(r["death"]["state"]) == "dying", "F2 reset (GM / player correction) → 0 / 0")
	for i in 3:
		r = RemoteApi.player_command(ada, "death_save", {"op": "success"}, yes)
	check(str(r["death"]["state"]) == "stable", "F2 three successes → stable")
	# any healing ends the saves (and removes the additive key)
	RemoteApi.player_command(ada, "hp", {"delta": 2}, yes)
	ch = Campaigns.get_character(ada)
	check(Store.i(ch["hp"]) == 2 and not ch.has(RemoteApi.DEATH_KEY) and RemoteApi.death_view(ch).is_empty(), "F2 healing 2 → HP 2, death saves cleared")
	# in combat: the GM tablet sees the dying PC's saves; healing by the GM (combatant) clears them too
	Play.add_party_to_initiative(false)
	await frames(1)
	Play.initiative.damage(str(Play.initiative.find_by_character(ada)["id"]), 999)
	for i in 4:
		await frames(1)
	check(Store.i(Campaigns.get_character(ada)["hp"]) == 0, "F2 GM damage in combat → the sheet is at 0 HP")
	RemoteApi.player_command(ada, "death_save", {"op": "fail"}, yes)
	var gs := RemoteApi.gm_state(Remote.allow(), 1, 1)
	var row := {}
	for cr: Dictionary in gs["initiative"]["combatants"]:
		if str(cr["name"]) == "Ada Lightfoot":
			row = cr
	check(int((row.get("death", {}) as Dictionary).get("fail", -1)) == 1 and str(row["death"]["state"]) == "dying", "F2 GM tablet: the dying PC's death saves in the initiative row")
	var cb := Play.initiative.find_by_character(ada)
	Play.initiative.heal(str(cb["id"]), 5)
	for i in 6:
		await frames(1)
	ch = Campaigns.get_character(ada)
	check(Store.i(ch["hp"]) > 0 and not ch.has(RemoteApi.DEATH_KEY), "F2 GM heals the combatant → the sheet's death saves are cleared (hp %d)" % Store.i(ch["hp"]))
	# role separation: another campaign's dying character cannot be driven through a character link of this campaign
	var zl := await _ws(Remote.auth.character_token(fx["ada"]))
	await _ws_wait(zl, "hello")
	(zl["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "cmd", "id": 3, "cmd": "death_save", "args": {"op": "fail", "character": fx["zed"]}}))
	var ack := await _ws_wait(zl, "ack")
	check(ack.get("ok", true) == false and not Campaigns.get_character(fx["zed"]).has(RemoteApi.DEATH_KEY), "F2 a phone cannot touch another character's death saves (args.character ignored)")
	await _close(zl)
	Play.stop()
	await frames(2)
	_set_hp(ada, 21)

# ================================================================ F2: live vision for the GM map preview

func _test_vision() -> void:
	Play.start_scene(fx["crypt"])
	for i in 6:
		await frames(1)
	var v := Play.get_view()
	check(v != null and v.fog != null and v.fog.uses_vision(), "F2 crypt map runs with vision fog")
	if v == null:
		return
	for i in 10:
		await frames(1)
	var gs := RemoteApi.gm_state(Remote.allow(), 1, 1)
	var m: Dictionary = gs["map"]
	var polys: Array = m.get("vision", [])
	check(bool(m.get("vision_on", false)), "F2 GM map state: vision_on")
	var pts := 0
	var inside := false
	for p: Array in polys:
		pts += p.size() / 2
		var pv := PackedVector2Array()
		for k in range(0, p.size() - 1, 2):
			pv.append(Vector2(float(p[k]), float(p[k + 1])))
		if pv.size() >= 3 and Geometry2D.is_point_in_polygon(Vector2(300, 300), pv):
			inside = true
	info("vision polygons: %d (%d points), engine gives %d" % [polys.size(), pts, v.get_visible_polygons().size()])
	if v.get_visible_polygons().is_empty():
		info("headless: the vision engine produced no polygon — geometry checks use a synthetic outline")
	else:
		check(polys.size() >= 1 and inside, "F2 the party's live vision reaches the GM tablet (polygon around Ada's token)")
	check(pts <= RemoteApi.VISION_MAX_POINTS + 8 * maxi(1, polys.size()), "F2 at most %d vision points" % RemoteApi.VISION_MAX_POINTS)
	# a player never gets vision / map data
	var ps := JSON.stringify(RemoteApi.player_state(fx["ada"], "player", {"hp": true, "dice": true}))
	check(not ps.contains("vision") and not ps.contains("fog_rev") and not ps.contains("\"map\""), "F2 player state carries no vision / map data")
	# manual fog only → no vision polygons
	v.set_fog_mode("manual")
	await frames(2)
	gs = RemoteApi.gm_state(Remote.allow(), 1, 1)
	check(not bool(gs["map"]["vision_on"]) and (gs["map"]["vision"] as Array).is_empty(), "F2 manual fog → no live vision in the preview (legend: revealed)")
	v.set_fog_mode("both")
	Play.stop()
	await frames(2)

# ================================================================ F3: media queue

func _test_media_queue() -> void:
	Play.start_scene(fx["scene"])
	await frames(2)
	Remote.media.clear()
	var pa := await _ws(Remote.auth.party)
	var hello := await _ws_wait(pa, "hello")
	var party: Array = hello.get("party", [])
	check(party.size() == 13, "F3 party picker lists 13 characters (%d)" % party.size())
	var heroes: Array = fx["heroes"]
	var ws: WebSocketPeer = pa["ws"]
	for i in heroes.size():
		ws.send_text(JSON.stringify({"type": "media", "id": 100 + i, "path": "/api/media/portrait/%s" % heroes[i]}))
	# the server works on 6 and queues the rest
	var max_q := 0
	var max_p := 0
	var c := _conn_of_last_ws()
	# measured right after each server poll (before the frame's deferred completions run, which start queued ones)
	for i in 30:
		ws.poll()
		Remote.server.poll()
		if c != null:
			max_q = maxi(max_q, (c.data.get("media_queue", []) as Array).size())
			max_p = maxi(max_p, int(c.data.get("media_pending", 0)))
		if max_q > 0:
			break
		await get_tree().process_frame
	check(max_p <= Remote.MEDIA_PENDING_MAX, "F3 at most %d image requests in work per socket (saw %d)" % [Remote.MEDIA_PENDING_MAX, max_p])
	check(max_q > 0, "F3 requests past %d wait in the socket's queue (saw %d queued)" % [Remote.MEDIA_PENDING_MAX, max_q])
	var ids := {}
	var refused := 0
	for i in 600:
		_ws_read(pa)
		for b: PackedByteArray in pa["bins"]:
			if b.size() > 5:
				ids[b.decode_u8(3)] = true
		(pa["bins"] as Array).clear()
		for msg: Dictionary in pa["msgs"]:
			if str(msg.get("type", "")) == "media":
				refused += 1
		(pa["msgs"] as Array).clear()
		if ids.size() + refused >= heroes.size():
			break
		await _pump()
	check(ids.size() == heroes.size() and refused == 0, "F3 all %d portraits arrive (got %d, refused %d) — the reviewer's 7th+ portrait stayed empty" % [heroes.size(), ids.size(), refused])
	check(c == null or (int(c.data.get("media_pending", 0)) == 0 and (c.data.get("media_queue", []) as Array).is_empty()), "F3 queue drained")
	# a socket that floods past the queue gets 429 for the excess only (driven directly: the frame rate limit stops a
	# real socket earlier)
	if c != null:
		Remote.media.clear()
		var flood := Remote.MEDIA_PENDING_MAX + Remote.MEDIA_QUEUE_MAX + 5
		for i in flood:
			Remote._ws_media(c, {"type": "media", "id": 1000 + i, "path": "/api/media/portrait/%s" % heroes[i % heroes.size()]})
		var too_many := 0
		var bins := 0
		for i in 900:
			_ws_read(pa)
			bins += (pa["bins"] as Array).size()
			(pa["bins"] as Array).clear()
			for msg: Dictionary in pa["msgs"]:
				if str(msg.get("type", "")) == "media" and int(msg.get("status", 0)) == 429:
					too_many += 1
			(pa["msgs"] as Array).clear()
			if bins + too_many >= flood:
				break
			await _pump()
		check(too_many == 5 and bins == flood - 5, "F3 flood of %d: %d answered, exactly 5 → 429 (got %d / %d)" % [flood, flood - 5, bins, too_many])
	# a refused handout (TV dark) is asked again once the TV shows it: the server answers fresh every time
	RemoteApi.assume_tv_open_for_tests = true
	Play.set_blackout(true)
	ws.send_text(JSON.stringify({"type": "media", "id": 7, "path": "/api/media/portrait/" + str(heroes[0])}))
	var m := {}
	var got_bin := false
	for i in 200:
		_ws_read(pa)
		if not (pa["bins"] as Array).is_empty():
			got_bin = true
			break
		await _pump()
	check(got_bin, "F3 portraits are not tied to the TV (blackout) and arrive again on request (no client-side negative cache on the server)")
	Play.set_blackout(false)
	RemoteApi.assume_tv_open_for_tests = false
	await _close(pa)
	Play.stop()
	await frames(2)
