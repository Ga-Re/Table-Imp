extends Node
## Wave 7 remote-fix regression tests (findings of docs/reports/fix-input/w7-remote.md):
##   1 WebSocket frame floods (pre-auth allowance, every frame charged, offset parsing, poll cost bounded)
##   2 party links never reach characters of other campaigns (no fallback to the whole workspace)
##   3 bursts of connections are accepted quickly (accept poll 10 ms; Godot's listen backlog is 8)
##   4 phones get handout / initiative / title only while the TV really shows them
##   5 WebSocket upgrade runs the Host check; only THIS computer's .local name passes
##   6 bare CR / LF in the request head → 400; CSP built from the server's own address
##   tools/godot.sh -s res://tools/test.gd -- res://tests/remote_fix_test.gd

var failures := 0
var checks := 0
var port := 0
var _rng := RandomNumberGenerator.new()
var fx: Dictionary = {}


func check(cond: bool, msg: String) -> void:
	checks += 1
	if msg.contains("worst poll") or msg.contains("answered in"):
		print("INFO: " + msg)          # measured values, also when the check passes
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	_rng.seed = 11
	await Library.wait_idle()
	_test_ws_codec_offset()
	_test_http_bare_lf()
	await _seed()
	_test_party_scope()
	await _test_qr_view_scope()
	_test_tv_gate()
	await _test_server()
	Remote.stop()
	Play.stop()
	RemoteApi.assume_tv_open_for_tests = false
	await frames(2)
	print("remote_fix_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ codec / parser units

func _test_ws_codec_offset() -> void:
	var key := PackedByteArray([0x37, 0xfa, 0x21, 0x3d])
	var buf := PackedByteArray()
	var payloads: Array[PackedByteArray] = []
	for n: int in [0, 1, 3, 4, 5, 15, 16, 17, 125, 126, 127, 300, 4099, 65535]:
		var p := PackedByteArray()
		for i in n:
			p.append(_rng.randi_range(0, 255))
		payloads.append(p)
		buf.append_array(RemoteWs.frame(RemoteWs.OP_BINARY, p, key))
	var pos := 0
	var ok := true
	for p in payloads:
		var f := RemoteWs.parse_frame(buf, true, pos)
		if str(f["status"]) != "ok" or f["payload"] != p:
			ok = false
			break
		pos += int(f["consumed"])
	check(ok and pos == buf.size(), "parse_frame with a moving offset decodes back-to-back frames (0…65535 bytes, 32-bit unmask)")
	# the last frame (65535 bytes: 2 + 2 length + 4 mask header bytes) cut short → "more", never a crash
	var cut := buf.slice(0, buf.size() - 3)
	var tail_start := buf.size() - (65535 + 8)
	check(str(RemoteWs.parse_frame(cut, true, tail_start)["status"]) == "more", "truncated last frame at an offset → more")
	for k in 40:
		var f := RemoteWs.parse_frame(cut, true, _rng.randi_range(0, cut.size()))
		if not str(f["status"]) in ["more", "error", "ok"]:
			check(false, "offset parse at a random position")
	for n in 200:
		var p := PackedByteArray()
		for i in _rng.randi_range(0, 70):
			p.append(_rng.randi_range(0, 255))
		var k := PackedByteArray([_rng.randi_range(0, 255), _rng.randi_range(0, 255), _rng.randi_range(0, 255), _rng.randi_range(0, 255)])
		var slow := p.duplicate()
		for i in slow.size():
			slow[i] ^= k[i & 3]
		if RemoteWs.unmask(p, k) != slow:
			check(false, "32-bit unmask == byte-wise unmask (len %d)" % p.size())
			return
	check(true, "32-bit unmask == byte-wise unmask (200 random lengths)")


func _req(s: String) -> Dictionary:
	return RemoteHttp.parse(s.to_utf8_buffer())


func _test_http_bare_lf() -> void:
	var r := _req("GET / HTTP/1.1\r\nHost: 127.0.0.1:8798\nSet-Cookie: injected=1; a.local:8798\r\n\r\n")
	check(str(r["status"]) == "error" and int(r["code"]) == 400, "bare LF inside a header line → 400")
	r = _req("GET / HTTP/1.1\r\nHost: 127.0.0.1:8798\rX: y\r\n\r\n")
	check(str(r["status"]) == "error" and int(r["code"]) == 400, "bare CR inside a header line → 400")
	r = _req("GET / HTTP/1.1\nHost: 127.0.0.1:8798\r\n\r\n")
	check(str(r["status"]) == "error" and int(r["code"]) == 400, "bare LF after the request line → 400")
	r = _req("GET / HTTP/1.1\r\nHost: 127.0.0.1:8798\r\nX-Tab: a\tb\r\n\r\n")
	check(str(r["status"]) == "ok" and str(r["headers"]["x-tab"]) == "a\tb", "HTAB inside a value stays valid")
	r = _req("\r\nGET / HTTP/1.1\r\nHost: 127.0.0.1:8798\r\n\r\n")
	check(str(r["status"]) == "ok", "leading empty line still tolerated")

# ================================================================ fixtures

func _seed() -> void:
	var alpha := Campaigns.create_campaign("Alpha campaign")
	var ada := Model.character("Ada Lightfoot")
	ada["hp"] = 21
	ada["hp_max"] = 24
	Campaigns.save_character(ada)
	var bo := Model.character("Bo Brambletoe")
	Campaigns.save_character(bo)
	(alpha["character_ids"] as Array).append_array([ada["id"], bo["id"]])
	Campaigns.save_campaign(alpha)
	var beta := Campaigns.create_campaign("Beta campaign")
	var zed := Model.character("Zed GroupB")
	zed["hp"] = 7
	zed["hp_max"] = 12
	Campaigns.save_character(zed)
	(beta["character_ids"] as Array).append(zed["id"])
	Campaigns.save_campaign(beta)
	var empty := Campaigns.create_campaign("Empty campaign")
	# an image handout (procedural PNG imported into the library)
	var img := Image.create(64, 48, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.6, 0.4, 0.2))
	var pp := App.cache_dir("remote_fix").path_join("letter.png")
	img.save_png(pp)
	var it: Dictionary = Library.import_file(pp)
	await Library.wait_idle()
	var img_id := str(it.get("id", ""))
	# scene of Alpha
	var s := Campaigns.create_session(str(alpha["id"]), "Alpha session")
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
	# scene of the campaign without characters
	var s2 := Campaigns.create_session(str(empty["id"]), "Empty session")
	Campaigns.save_session(s2)
	var sc2 := Campaigns.create_scene(str(empty["id"]), str(s2["id"]), "Nobody here")
	Campaigns.save_scene(sc2)
	fx = {"alpha": str(alpha["id"]), "beta": str(beta["id"]), "ada": str(ada["id"]), "bo": str(bo["id"]), "zed": str(zed["id"]),
		"scene": Campaigns.find_scene(str(sc["id"])), "scene_empty": Campaigns.find_scene(str(sc2["id"])), "img": img_id}
	check(not img_id.is_empty() and Library.has_item(img_id), "fixture: image handout imported")

# ================================================================ finding 2: party scope

func _names(list: Array) -> String:
	return JSON.stringify(list)


func _test_party_scope() -> void:
	Play.stop()
	var allow := {"hp": true, "dice": true}
	check(not Play.is_running(), "nothing runs")
	check(RemoteApi.party_characters().is_empty(), "no running scene → party list empty (no fallback to every character)")
	check(not RemoteApi.is_party_member(fx["zed"]) and not RemoteApi.is_party_member(fx["ada"]), "no running scene → nobody is a party member")
	var st := RemoteApi.player_state(fx["zed"], "party", allow)
	check((st["character"] as Dictionary).is_empty() and (st["party"] as Array).is_empty(), "party link cannot open a character while nothing runs")
	# a running scene of a campaign WITHOUT characters: still no fallback
	Play.start_scene(fx["scene_empty"])
	check(Play.is_running(), "scene of the empty campaign runs")
	check(RemoteApi.party_characters().is_empty(), "running campaign without characters → party empty (no fallback)")
	st = RemoteApi.player_state(fx["zed"], "party", allow)
	check((st["character"] as Dictionary).is_empty() and not _names(st["party"]).contains("Zed"), "…and the other campaign's character stays closed")
	# Alpha runs: only Alpha's characters
	Play.start_scene(fx["scene"])
	var pl := _names(RemoteApi.party_list())
	check(pl.contains("Ada Lightfoot") and pl.contains("Bo Brambletoe") and not pl.contains("Zed GroupB"), "party = the running campaign's characters only")
	check(RemoteApi.in_running_campaign(fx["ada"]) and not RemoteApi.in_running_campaign(fx["zed"]), "in_running_campaign")
	# a party pick drops out when the campaign changes and comes back afterwards
	var c := RemoteServer.Conn.new()
	c.role = "party"
	c.character_id = fx["ada"]
	c.data["want"] = fx["ada"]
	Remote._check_party_pick(c)
	check(c.character_id == fx["ada"], "pick of a party member stays")
	Play.start_scene(fx["scene_empty"])
	Remote._check_party_pick(c)
	check(c.character_id.is_empty(), "pick dropped when a scene of another campaign runs")
	Play.start_scene(fx["scene"])
	Remote._check_party_pick(c)
	check(c.character_id == fx["ada"], "remembered pick returns once the character is in the party again")
	c.data["want"] = fx["zed"]
	c.character_id = ""
	Remote._check_party_pick(c)
	check(c.character_id.is_empty(), "a remembered pick of another campaign's character is never applied")


func _labels(n: Node, out: PackedStringArray) -> void:
	if n is Label:
		out.append((n as Label).text)
	for ch in n.get_children():
		_labels(ch, out)


func _test_qr_view_scope() -> void:
	check(Remote.start("127.0.0.1", 0), "server starts")
	# nothing runs → campaign picker, first active campaign (Alpha), never Beta's characters
	Play.stop()
	var v := RemoteQrView.new()
	add_child(v)
	await frames(3)
	var txt := PackedStringArray()
	_labels(v, txt)
	var all := " | ".join(txt)
	check(v._campaign_pick != null, "QR dialog without a running scene offers a campaign picker")
	check(all.contains("Ada Lightfoot") and all.contains("Bo Brambletoe") and not all.contains("Zed GroupB"), "QR dialog lists ONE campaign's characters (no Zed): " + all.left(200))
	UI.option_select(v._campaign_pick, fx["beta"])
	v._fill_characters()
	await frames(2)
	txt = PackedStringArray()
	_labels(v, txt)
	all = " | ".join(txt)
	check(all.contains("Zed GroupB") and not all.contains("Ada Lightfoot"), "picking the other campaign shows only its characters")
	v.queue_free()
	# Alpha runs → exactly Alpha's characters, no picker
	Play.start_scene(fx["scene"])
	v = RemoteQrView.new()
	add_child(v)
	await frames(3)
	txt = PackedStringArray()
	_labels(v, txt)
	all = " | ".join(txt)
	check(v._campaign_pick == null and all.contains("Ada Lightfoot") and not all.contains("Zed GroupB"), "QR dialog with a running scene: the running campaign's characters only")
	v.queue_free()
	Remote.stop()

# ================================================================ finding 4: TV gate

func _test_tv_gate() -> void:
	var allow := {"hp": false, "dice": true}
	Play.start_scene(fx["scene"])
	Play.add_party_to_initiative(false)
	Play.set_tv_option("show_initiative", true)
	Play.set_tv_option("show_banner", true)
	Play.show_handout((fx["scene"]["handouts"] as Array)[0])
	# headless: no player window → TV closed
	RemoteApi.assume_tv_open_for_tests = false
	var st := RemoteApi.player_state(fx["ada"], "player", allow)
	var js := JSON.stringify(st)
	check(not Play.is_player_window_open(), "headless: player window closed")
	check((st["handout"] as Dictionary).is_empty() and not js.contains("sealed"), "TV closed → no handout on the phones")
	check(not bool(st["initiative"]["visible"]) and str(st["title"]).is_empty(), "TV closed → no turn order, no title")
	check(str(st["character"].get("name", "")) == "Ada Lightfoot", "own character stays visible")
	RemoteApi.assume_tv_open_for_tests = true
	st = RemoteApi.player_state(fx["ada"], "player", allow)
	check(str(st["handout"].get("text", "")).contains("sealed") and bool(st["initiative"]["visible"]) and str(st["title"]) == "Secret ambush", "TV open → handout, turn order, banner title")
	Play.set_blackout(true)
	st = RemoteApi.player_state(fx["ada"], "player", allow)
	js = JSON.stringify(st)
	check(not js.contains("sealed") and not bool(st["initiative"]["visible"]) and str(st["title"]).is_empty(), "blackout → nothing of the TV reaches the phones (prepared reveals stay secret)")
	st = RemoteApi.player_state("", "party", allow)
	check(not JSON.stringify(st).contains("sealed"), "blackout → party link gets no handout either")
	Play.set_blackout(false)
	# a per-character link of ANOTHER campaign sees nothing of this table
	st = RemoteApi.player_state(fx["zed"], "player", allow)
	js = JSON.stringify(st)
	check(not js.contains("sealed") and not bool(st["initiative"]["visible"]) and str(st["title"]).is_empty() and str(st["campaign"]).is_empty(), "character link of another campaign gets no TV content")
	check(str(st["character"].get("name", "")) == "Zed GroupB", "…but still its own character")
	Play.set_tv_option("show_banner", false)
	Play.clear_handout()

# ================================================================ server

func _pump(n: int = 1) -> void:
	for i in n:
		Remote.server.poll()
		await get_tree().process_frame


func _connect() -> StreamPeerTCP:
	var p := StreamPeerTCP.new()
	p.connect_to_host("127.0.0.1", port)
	for i in 60:
		p.poll()
		if p.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		await _pump()
	return p


func _read(p: StreamPeerTCP, out: PackedByteArray) -> void:
	p.poll()
	var n := p.get_available_bytes() if p.get_status() == StreamPeerTCP.STATUS_CONNECTED else 0
	if n > 0:
		out.append_array(p.get_data(n)[1] as PackedByteArray)


func _raw(bytes: PackedByteArray, max_frames: int = 120) -> String:
	var p := await _connect()
	p.put_data(bytes)
	var out := PackedByteArray()
	for i in max_frames:
		await _pump()
		_read(p, out)
		var s := out.get_string_from_ascii()
		var he := s.find("\r\n\r\n")
		if he >= 0:
			var m := RegEx.create_from_string("(?i)content-length: (\\d+)").search(s)
			if m == null or out.size() >= he + 4 + int(m.get_string(1)):
				break
		p.poll()
		if p.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
	p.disconnect_from_host()
	return out.get_string_from_utf8() if RemoteHttp.valid_utf8(out) else out.get_string_from_ascii()


func _http(path: String, token: String = "", host: String = "") -> String:
	var h := host if not host.is_empty() else "127.0.0.1:%d" % port
	var req := "GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n" % [path, h]
	if not token.is_empty():
		req += "Authorization: Bearer %s\r\n" % token
	return await _raw((req + "\r\n").to_utf8_buffer())


func _upgrade_text(host: String, origin: String = "") -> String:
	var up := "GET /ws HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n" % host
	if not origin.is_empty():
		up += "Origin: %s\r\n" % origin
	return up + "\r\n"


## Raw WebSocket (the test plays the attacker): returns {peer, head, rest}.
func _ws_open(host: String = "") -> Dictionary:
	var p := await _connect()
	p.put_data(_upgrade_text(host if not host.is_empty() else "127.0.0.1:%d" % port).to_utf8_buffer())
	var out := PackedByteArray()
	for i in 60:
		await _pump()
		_read(p, out)
		if out.get_string_from_ascii().contains("\r\n\r\n"):
			break
	var s := out.get_string_from_ascii()
	var he := s.find("\r\n\r\n")
	return {"peer": p, "head": s.left(he) if he >= 0 else s, "rest": out.slice(he + 4) if he >= 0 else PackedByteArray()}


const KEY := [0x11, 0x22, 0x33, 0x44]


func _f(op: int, payload: PackedByteArray = PackedByteArray()) -> PackedByteArray:
	return RemoteWs.frame(op, payload, PackedByteArray(KEY))


## Timed manual polls (the server's own timer is paused so every poll is measured). Returns the worst in ms.
func _timed_polls(n: int) -> float:
	var worst := 0
	for i in n:
		var t0 := Time.get_ticks_usec()
		Remote.server.poll()
		worst = maxi(worst, Time.get_ticks_usec() - t0)
		await get_tree().process_frame
	return worst / 1000.0


func _closed_with(p: StreamPeerTCP, buf: PackedByteArray, code: int) -> bool:
	_read(p, buf)
	var pat := PackedByteArray([0x88, 0x02, (code >> 8) & 0xFF, code & 0xFF])
	for i in range(0, buf.size() - 3):
		if buf[i] == pat[0] and buf[i + 1] == pat[1] and buf[i + 2] == pat[2] and buf[i + 3] == pat[3]:
			return true
	p.poll()
	return p.get_status() != StreamPeerTCP.STATUS_CONNECTED


func _test_server() -> void:
	RemoteApi.assume_tv_open_for_tests = true
	Play.start_scene(fx["scene"])
	check(Remote.start("127.0.0.1", 0), "server starts on 127.0.0.1: %s" % Remote.last_error)
	port = Remote.server.port
	# ---- finding 3: connection bursts
	# remotegap (wave 8): accepting moved from the 10 ms main-thread timer to a dedicated accept thread (the old check
	# asserted the timer workaround of this gap); the service timer now runs only while connections exist
	check(Remote.server.is_accepting(), "accept thread runs while listening")
	await get_tree().create_timer(0.4).timeout
	var peers: Array[StreamPeerTCP] = []
	var t_burst := Time.get_ticks_msec()
	for g in 2:
		for i in 5:
			var p := StreamPeerTCP.new()
			p.connect_to_host("127.0.0.1", port)
			peers.append(p)
		await get_tree().create_timer(0.03).timeout
	var bufs: Array[PackedByteArray] = []
	for p in peers:
		bufs.append(PackedByteArray())
	var sent: Array[bool] = []
	sent.resize(peers.size())
	var done := 0
	while Time.get_ticks_msec() - t_burst < 900 and done < peers.size():
		await get_tree().process_frame
		done = 0
		for i in peers.size():
			var p := peers[i]
			p.poll()
			if p.get_status() == StreamPeerTCP.STATUS_CONNECTED and not sent[i]:
				sent[i] = true
				p.put_data(("GET /api/ping HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nConnection: close\r\n\r\n" % port).to_utf8_buffer())
			if sent[i]:
				_read(p, bufs[i])
			if bufs[i].get_string_from_ascii().begins_with("HTTP/1.1 200"):
				done += 1
	check(done == peers.size(), "10 connections within 30 ms all answered in < 0.9 s (got %d)" % done)
	for p in peers:
		p.disconnect_from_host()
	await _pump(5)
	# ---- finding 6: CSP from the server's own address, never from the Host header
	var r := await _http("/", "", "localhost:%d" % port)
	check(r.begins_with("HTTP/1.1 200") and r.contains("connect-src 'self' ws://127.0.0.1:%d" % port) and not r.contains("ws://localhost"), "CSP names the server address, not the request's Host")
	r = await _raw(("GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\nSet-Cookie: injected=1; a.local:%d\r\nConnection: close\r\n\r\n" % [port, port]).to_utf8_buffer())
	check(r.begins_with("HTTP/1.1 400") and not r.contains("injected"), "bare LF header injection → 400, nothing reflected")
	# ---- finding 5: Host check on the WebSocket upgrade
	r = await _raw(_upgrade_text("evil.example:%d" % port, "http://evil.example:%d" % port).to_utf8_buffer(), 30)
	check(r.begins_with("HTTP/1.1 400"), "rebound foreign Host on /ws (same-origin Origin) → 400, no 101")
	r = await _raw(_upgrade_text("evil.local:%d" % port).to_utf8_buffer(), 30)
	check(r.begins_with("HTTP/1.1 400"), "foreign .local name on /ws → 400")
	r = await _http("/", "", "evil.local:%d" % port)
	check(r.begins_with("HTTP/1.1 400"), "foreign .local name on / → 400")
	check(not Remote.host_ok("127.0.0.1"), "Host without port is refused")
	for i in 100:
		if not Remote.local_name().is_empty():
			break
		await frames(2)
	if OS.get_name() == "macOS":
		var ln := Remote.local_name()
		check(not ln.is_empty(), "this Mac's Bonjour name was looked up (scutil)")
		if not ln.is_empty():
			check(Remote.host_ok("%s.local:%d" % [ln, port]) and Remote.host_ok("%s.LOCAL:%d" % [ln.to_upper(), port]), "this Mac's own .local name passes")
			r = await _raw(_upgrade_text("%s.local:%d" % [ln, port], "http://%s.local:%d" % [ln, port]).to_utf8_buffer(), 30)
			check(r.begins_with("HTTP/1.1 101"), "upgrade via this Mac's .local name → 101")
			r = await _http("/", "", "%s.local:%d" % [ln, port])
			check(r.contains("ws://%s.local:%d" % [ln, port]), "CSP also allows the .local WebSocket")
	r = await _raw(_upgrade_text("127.0.0.1:%d" % port, "http://127.0.0.1:%d" % port).to_utf8_buffer(), 30)
	check(r.begins_with("HTTP/1.1 101"), "same-origin upgrade on the address still accepted")
	await _pump(5)
	# ---- finding 1: floods
	Remote.server.auto_timer = false      # remotegap: the accept thread would restart the service timer
	Remote.server._timer.stop()           # every poll below is measured
	Remote.server._fails.clear()
	var unit := _f(RemoteWs.OP_PONG)
	var blob := PackedByteArray()
	for i in 20000:
		blob.append_array(unit)           # 160 KB of empty masked PONG frames
	var socks: Array[Dictionary] = []
	for i in 6:
		var w := await _ws_open()
		check(str(w["head"]).begins_with("HTTP/1.1 101"), "flood socket %d upgraded (no code)" % i)
		socks.append(w)
	for w in socks:
		(w["peer"] as StreamPeerTCP).put_partial_data(blob)
	var worst := await _timed_polls(40)
	check(worst < 40.0, "6 unauthenticated PONG floods: worst poll %.1f ms (< 40 ms; was ~195 ms per socket)" % worst)
	var closed := 0
	for w in socks:
		if _closed_with(w["peer"], PackedByteArray(), 1008):
			closed += 1
	check(closed == socks.size(), "every flooding socket without a code is closed with 1008 (%d/%d)" % [closed, socks.size()])
	# remotegap-fix (wave 8): a flood tests no code — it is no failed pairing attempt any more (old expectation: it was;
	# that let one misbehaving device lock its own address out for 2 minutes)
	check((Remote.server._fails.get("127.0.0.1", []) as Array).is_empty() and Remote.server.preauth_floods >= socks.size(), "pre-auth floods are closed but not counted as failed pairing attempts")
	for w in socks:
		(w["peer"] as StreamPeerTCP).disconnect_from_host()
	await _timed_polls(3)
	# a big frame before pairing (more than the allowance) is refused too
	var big := await _ws_open()
	var payload := PackedByteArray()
	payload.resize(6000)
	(big["peer"] as StreamPeerTCP).put_data(_f(RemoteWs.OP_TEXT, payload))
	await _timed_polls(6)
	check(_closed_with(big["peer"], PackedByteArray(), 1008), "6 KB frame before pairing → closed")
	(big["peer"] as StreamPeerTCP).disconnect_from_host()
	# a fragmented-message flood (empty continuation frames) before pairing
	var frag := await _ws_open()
	var fb := RemoteWs.frame(RemoteWs.OP_TEXT, PackedByteArray(), PackedByteArray(KEY))
	fb[0] = 0x01                          # TEXT without FIN
	for i in 3000:
		fb.append_array(RemoteWs.frame(RemoteWs.OP_CONT, PackedByteArray(), PackedByteArray(KEY)))
		fb[fb.size() - 6] = 0x00          # CONT without FIN
	(frag["peer"] as StreamPeerTCP).put_partial_data(fb)
	worst = await _timed_polls(10)
	check(_closed_with(frag["peer"], PackedByteArray(), 1008) and worst < 40.0, "continuation-frame flood before pairing → closed (worst poll %.1f ms)" % worst)
	(frag["peer"] as StreamPeerTCP).disconnect_from_host()
	await _timed_polls(3)
	Remote.server._fails.clear()
	# a PAIRED device that floods control frames is closed as well (every frame costs a token)
	var gm := await _ws_open()
	var gp: StreamPeerTCP = gm["peer"]
	gp.put_data(_f(RemoteWs.OP_TEXT, JSON.stringify({"type": "auth", "token": Remote.auth.gm}).to_utf8_buffer()))
	var gbuf := PackedByteArray()
	await _timed_polls(5)
	_read(gp, gbuf)
	check(gbuf.get_string_from_utf8().contains("\"hello\"") or gbuf.get_string_from_ascii().contains("hello"), "GM socket paired")
	gp.put_data(_f(RemoteWs.OP_TEXT, JSON.stringify({"type": "cmd", "id": 5, "cmd": "init.next", "args": {}}).to_utf8_buffer()))
	await _timed_polls(4)
	_read(gp, gbuf)
	check(gbuf.get_string_from_ascii().contains("\"ack\""), "paired GM socket: normal command → ack")
	var ping_blob := PackedByteArray()
	for i in 5000:
		ping_blob.append_array(_f(RemoteWs.OP_PING))
	gp.put_partial_data(ping_blob)
	worst = await _timed_polls(30)
	check(_closed_with(gp, gbuf, 1008), "paired socket flooding PING frames → closed with 1008")
	check(worst < 40.0, "paired PING flood: worst poll %.1f ms" % worst)
	gp.disconnect_from_host()
	# remotegap-fix (wave 8): repeated floods without a code no longer block the address (old expectation: blocked);
	# the per-address upgrade bucket slows a reconnect loop down instead
	Remote.server._fails.clear()
	Remote.server._upgrades.clear()
	for i in RemoteServer.FAIL_LIMIT:
		var w := await _ws_open()
		if str(w["head"]).begins_with("HTTP/1.1 101"):
			(w["peer"] as StreamPeerTCP).put_partial_data(blob.slice(0, 400))
			await _timed_polls(3)
		(w["peer"] as StreamPeerTCP).disconnect_from_host()
		await _timed_polls(2)
	check(not Remote.server.is_blocked("127.0.0.1"), "%d floods without a code → address NOT blocked" % RemoteServer.FAIL_LIMIT)
	Remote.server._blocked.clear()
	Remote.server._fails.clear()
	Remote.server._upgrades.clear()     # the loopback "devices" of the next sections share one address
	Remote.server.auto_timer = true
	Remote.server._timer.start(RemoteServer.ACCEPT_S)
	r = await _http("/api/ping")
	check(r.begins_with("HTTP/1.1 200"), "server answers normally after all floods")
	# ---- finding 4 over HTTP: the image handout endpoint follows the TV
	var ada_tok := Remote.auth.character_token(fx["ada"])
	Play.show_handout((fx["scene"]["handouts"] as Array)[1])
	RemoteApi.assume_tv_open_for_tests = false
	r = await _http("/api/media/handout", ada_tok)
	check(r.begins_with("HTTP/1.1 404"), "image handout endpoint: TV closed → 404")
	RemoteApi.assume_tv_open_for_tests = true
	Play.set_blackout(true)
	r = await _http("/api/media/handout", Remote.auth.party)
	check(r.begins_with("HTTP/1.1 404"), "image handout endpoint: blackout → 404")
	Play.set_blackout(false)
	r = await _raw(("GET /api/media/handout HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nAuthorization: Bearer %s\r\nConnection: close\r\n\r\n" % [port, ada_tok]).to_utf8_buffer(), 240)
	check(r.begins_with("HTTP/1.1 200") and r.contains("image/webp"), "image handout endpoint: TV shows it → 200 WebP")
	r = await _http("/api/media/handout", Remote.auth.character_token(fx["zed"]))
	check(r.begins_with("HTTP/1.1 404"), "image handout endpoint: character link of another campaign → 404")
	Play.clear_handout()
	# ---- finding 2 over the WebSocket: party link while nothing runs
	Play.stop()
	await _pump(3)
	var pa := WebSocketPeer.new()
	pa.connect_to_url("ws://127.0.0.1:%d/ws" % port)
	for i in 120:
		pa.poll()
		if pa.get_ready_state() == WebSocketPeer.STATE_OPEN:
			break
		await _pump()
	pa.send_text(JSON.stringify({"type": "auth", "token": Remote.auth.party, "character": fx["zed"]}))
	var msgs: Array = []
	for i in 80:
		await _pump()
		pa.poll()
		while pa.get_available_packet_count() > 0:
			var j: Variant = JSON.parse_string(pa.get_packet().get_string_from_utf8())
			if j is Dictionary:
				msgs.append(j)
		if msgs.size() >= 2:
			break
	var all_party := JSON.stringify(msgs)
	check(all_party.contains("\"state\"") and not all_party.contains("Zed GroupB") and not all_party.contains("Ada Lightfoot"), "party socket while nothing runs: no characters at all")
	Remote.set_allow("hp", true)
	pa.send_text(JSON.stringify({"type": "pick", "character": fx["zed"]}))
	pa.send_text(JSON.stringify({"type": "cmd", "id": 9, "cmd": "hp", "args": {"delta": -5}}))
	var zhp := Store.i(Campaigns.get_character(fx["zed"])["hp"])
	var ack := {}
	for i in 80:
		await _pump()
		pa.poll()
		while pa.get_available_packet_count() > 0:
			var j: Variant = JSON.parse_string(pa.get_packet().get_string_from_utf8())
			if j is Dictionary and str(j.get("type", "")) == "ack":
				ack = j
		if not ack.is_empty():
			break
	Remote.set_allow("hp", false)
	check(ack.get("ok", true) == false and Store.i(Campaigns.get_character(fx["zed"])["hp"]) == zhp, "party socket cannot change another campaign's HP (7 stays 7)")
	pa.close()
	await _pump(3)
