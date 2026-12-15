extends Node
## Wave 7 remote (KEY remote): QR encoder (self-decode + RS syndromes + reference vectors + macOS CoreImage
## decode), HTTP parser (+ fuzz), WebSocket codec (+ fuzz), auth tokens, role separation (player never gets
## GM-only data), in-process server round trips (HTTP, WebSocket with Godot's WebSocketPeer as client, GM
## commands, player permissions, origin / host checks, rate limiting, malformed input, auth lock-out).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/remote_test.gd

var failures := 0
var checks := 0
var port := 0
var _rng := RandomNumberGenerator.new()


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	_rng.seed = 7
	await Library.wait_idle()
	_test_qr_reference()
	_test_qr_roundtrip()
	await _test_qr_coreimage()
	_test_http_parser()
	_test_http_fuzz()
	_test_ws_codec()
	_test_auth()
	_test_web_strings()
	var fx := _seed()
	_test_role_separation(fx)
	_test_commands(fx)
	await _test_server(fx)
	Remote.stop()
	Play.stop()
	RemoteApi.assume_tv_open_for_tests = false
	await frames(2)
	print("remote_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ QR

func _test_qr_reference() -> void:
	# thonky.com "HELLO WORLD" 1-M: data codewords → 10 EC codewords (ISO 18004 example)
	var data := PackedByteArray([32, 91, 11, 120, 209, 114, 220, 77, 67, 64, 236, 17, 236, 17, 236, 17])
	var ec := RemoteQr.rs_remainder(data, RemoteQr.rs_divisor(10))
	check(ec == PackedByteArray([196, 35, 39, 119, 235, 215, 231, 226, 93, 23]), "RS reference vector (HELLO WORLD 1-M), got %s" % [ec])
	# format information strings of level M (ISO 18004 table C.1)
	var expect := ["101010000010010", "101000100100101", "101111001111100", "101101101001011", "100010111111001", "100000011001110", "100111110010111", "100101010100000"]
	for m in 8:
		var bits := RemoteQr.format_bits(m)
		var s := ""
		for i in range(14, -1, -1):
			s += "1" if ((bits >> i) & 1) != 0 else "0"
		check(s == expect[m], "format bits M mask %d: %s" % [m, s])
	check(RemoteQr.byte_capacity(1) == 14 and RemoteQr.byte_capacity(4) == 62 and RemoteQr.byte_capacity(10) == 213, "byte capacities M (14 / 62 / 213)")
	check(RemoteQr.encode("x".repeat(214)).is_empty(), "too long → {}")


## Independent GF(256) arithmetic (log tables) for the syndrome check.
var _exp := PackedInt32Array()
var _log := PackedInt32Array()


func _gf_init() -> void:
	if not _exp.is_empty():
		return
	_exp.resize(512)
	_log.resize(256)
	var x := 1
	for i in 255:
		_exp[i] = x
		_log[x] = i
		x <<= 1
		if x & 0x100:
			x ^= 0x11D
	for i in range(255, 512):
		_exp[i] = _exp[i - 255]


func _gmul(a: int, b: int) -> int:
	if a == 0 or b == 0:
		return 0
	return _exp[_log[a] + _log[b]]


## Decode our own symbol structurally: format info, unmask, de-interleave, RS syndromes = 0, byte-mode payload.
func _self_decode(qr: Dictionary) -> Dictionary:
	_gf_init()
	var size: int = qr["size"]
	var version := (size - 17) / 4
	var mods: PackedByteArray = qr["modules"]
	var fbits := 0
	var coords := []
	for i in range(0, 6):
		coords.append(Vector2i(8, i))
	coords.append(Vector2i(8, 7))
	coords.append(Vector2i(8, 8))
	coords.append(Vector2i(7, 8))
	for i in range(9, 15):
		coords.append(Vector2i(14 - i, 8))
	for i in 15:
		var c: Vector2i = coords[i]
		if mods[c.y * size + c.x] != 0:
			fbits |= 1 << i
	var mask := -1
	for m in 8:
		if RemoteQr.format_bits(m) == fbits:
			mask = m
	if mask < 0:
		return {"error": "format"}
	# second copy must match too
	var f2 := 0
	for i in range(0, 8):
		if mods[8 * size + size - 1 - i] != 0:
			f2 |= 1 << i
	for i in range(8, 15):
		if mods[(size - 15 + i) * size + 8] != 0:
			f2 |= 1 << i
	if f2 != fbits:
		return {"error": "format copy"}
	var tmp := PackedByteArray()
	tmp.resize(size * size)
	var fn := PackedByteArray()
	fn.resize(size * size)
	RemoteQr._draw_function_patterns(tmp, fn, size, version)
	# finder patterns present
	for c: Vector2i in [Vector2i(0, 0), Vector2i(size - 7, 0), Vector2i(0, size - 7)]:
		if mods[c.y * size + c.x] != 1 or mods[(c.y + 1) * size + c.x + 1] != 0 or mods[(c.y + 3) * size + c.x + 3] != 1:
			return {"error": "finder"}
	var pos := RemoteQr.data_positions(fn, size)
	var bits := PackedByteArray()
	for p in pos:
		var x := p % size
		var y := p / size
		var v := mods[p]
		if RemoteQr.mask_bit(mask, x, y):
			v ^= 1
		bits.append(v)
	var total := 0
	var groups: Array = RemoteQr.BLOCKS_M[version][1]
	var ecn := int(RemoteQr.BLOCKS_M[version][0])
	var lens: Array[int] = []
	for g: Array in groups:
		for _n in int(g[0]):
			lens.append(int(g[1]))
			total += int(g[1]) + ecn
	var cw := PackedByteArray()
	for i in total:
		var b := 0
		for j in 8:
			b = (b << 1) | bits[i * 8 + j]
		cw.append(b)
	# de-interleave
	var blocks: Array[PackedByteArray] = []
	for l in lens:
		blocks.append(PackedByteArray())
	var k := 0
	var longest := 0
	for l in lens:
		longest = maxi(longest, l)
	for i in longest:
		for bi in lens.size():
			if i < lens[bi]:
				blocks[bi].append(cw[k])
				k += 1
	for i in ecn:
		for bi in lens.size():
			blocks[bi].append(cw[k])
			k += 1
	var data := PackedByteArray()
	for bi in lens.size():
		var blk := blocks[bi]
		for r in ecn:
			var a := _exp[r]
			var v := 0
			for c in blk:
				v = _gmul(v, a) ^ c
			if v != 0:
				return {"error": "syndrome block %d" % bi}
		data.append_array(blk.slice(0, lens[bi]))
	var stream := PackedByteArray()
	for b in data:
		for j in range(7, -1, -1):
			stream.append((b >> j) & 1)
	var p0 := 0
	var mode := 0
	for j in 4:
		mode = (mode << 1) | stream[p0 + j]
	p0 += 4
	if mode != 4:
		return {"error": "mode %d" % mode}
	var nbits := 8 if version < 10 else 16
	var count := 0
	for j in nbits:
		count = (count << 1) | stream[p0 + j]
	p0 += nbits
	var out := PackedByteArray()
	for i in count:
		var b := 0
		for j in 8:
			b = (b << 1) | stream[p0 + j]
		p0 += 8
		out.append(b)
	return {"bytes": out, "mask": mask, "version": version}


func _test_qr_roundtrip() -> void:
	var samples := ["a", "http://192.168.178.23:8787/#k=" + RemoteAuth.new_token(), "Grüße aus Phandalin – ⚔️", "x".repeat(84), "y".repeat(150), "z".repeat(213)]
	for i in 12:
		var n := _rng.randi_range(1, 213)
		var b := PackedByteArray()
		for j in n:
			b.append(_rng.randi_range(0, 255))
		samples.append(b)
	var versions := {}
	for smp: Variant in samples:
		var bytes: PackedByteArray = smp if smp is PackedByteArray else (smp as String).to_utf8_buffer()
		var qr := RemoteQr.encode_bytes(bytes)
		if qr.is_empty():
			check(false, "encode %d bytes" % bytes.size())
			continue
		versions[int(qr["version"])] = true
		check(int(qr["size"]) == int(qr["version"]) * 4 + 17, "size of version")
		var d := _self_decode(qr)
		check(not d.has("error"), "self-decode %d bytes v%d: %s" % [bytes.size(), int(qr["version"]), str(d.get("error", ""))])
		check(d.get("bytes", PackedByteArray()) == bytes, "payload round trip (%d bytes)" % bytes.size())
	check(versions.has(1) and versions.has(10) and versions.size() >= 5, "versions 1 … 10 covered: %s" % [versions.keys()])
	# every mask decodes
	for m in 8:
		var qr := RemoteQr.encode("mask test %d" % m, m)
		check(int(qr["mask"]) == m and _self_decode(qr).get("bytes", PackedByteArray()) == ("mask test %d" % m).to_utf8_buffer(), "forced mask %d" % m)
	var img := RemoteQr.to_image(RemoteQr.encode("hello"), 4, 4)
	check(img != null and img.get_width() == (21 + 8) * 4 and img.get_pixel(0, 0) == Color.WHITE and img.get_pixel(16, 16) == Color.BLACK, "image: quiet zone white, finder black")


## Decode with macOS CoreImage (independent implementation). Skipped where swift is unavailable.
func _test_qr_coreimage() -> void:
	if not FileAccess.file_exists("/usr/bin/swift") or OS.get_environment("DMC_SKIP_SWIFT") == "1":
		print("remote_test: CoreImage QR decode skipped (no /usr/bin/swift)")
		return
	var dir := App.cache_dir("remote_qr_test")
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	var texts := {
		"a_url": "http://192.168.178.23:8787/#k=" + RemoteAuth.new_token(),
		"b_umlaut": "Grüße – Zwerg & Elfe",
		"c_v7": "https://example.invalid/" + "abcdefghij".repeat(13),
		"d_v10": "Q".repeat(200),
		"e_short": "DM",
	}
	for k: String in texts:
		var qr := RemoteQr.encode(texts[k])
		RemoteQr.to_image(qr, 8, 4).save_png(dir.path_join(k + ".png"))
	var out: Array = []
	var code := OS.execute("/usr/bin/swift", [ProjectSettings.globalize_path("res://tests/remote_qr_decode.swift"), ProjectSettings.globalize_path(dir)], out, true)
	var lines := str(out[0] if not out.is_empty() else "").split("\n", false)
	var got := {}
	for l in lines:
		var parts := l.split("\t")
		if parts.size() == 2 and parts[0].ends_with(".png"):
			got[parts[0].get_basename()] = parts[1]
	if code != 0 or got.is_empty():
		print("remote_test: CoreImage decode unavailable (exit %d): %s" % [code, str(out).left(300)])
		return
	for k: String in texts:
		check(str(got.get(k, "")) == (texts[k] as String).to_utf8_buffer().hex_encode(), "CoreImage decodes %s (got %s)" % [k, str(got.get(k, "?")).left(40)])

# ================================================================ HTTP

func _req(s: String) -> Dictionary:
	return RemoteHttp.parse(s.to_utf8_buffer())


func _test_http_parser() -> void:
	var r := _req("GET /api/boot?x=1&y=a%20b+c HTTP/1.1\r\nHost: 10.0.0.2:8787\r\nAuthorization: Bearer abc\r\n\r\n")
	check(r["status"] == "ok" and r["method"] == "GET" and r["path"] == "/api/boot", "simple GET")
	check((r["query"] as Dictionary).get("y", "") == "a b c" and (r["headers"] as Dictionary)["authorization"] == "Bearer abc", "query + headers")
	check(_req("GET / HTTP/1.1\r\nHost: a\r\n")["status"] == "more", "incomplete head → more")
	var two := "GET /a HTTP/1.1\r\nHost: h\r\n\r\nGET /b HTTP/1.1\r\nHost: h\r\n\r\n".to_utf8_buffer()
	var first := RemoteHttp.parse(two)
	var second := RemoteHttp.parse(two.slice(int(first["consumed"])))
	check(first["path"] == "/a" and second["path"] == "/b", "pipelined requests")
	var post := _req("POST /x HTTP/1.1\r\nHost: h\r\nContent-Length: 5\r\n\r\nhel")
	check(post["status"] == "more", "body incomplete → more")
	post = _req("POST /x HTTP/1.1\r\nHost: h\r\nContent-Length: 5\r\n\r\nhello")
	check(post["status"] == "ok" and (post["body"] as PackedByteArray).get_string_from_utf8() == "hello", "body read")
	var bad := {
		"GARBAGE\r\n\r\n": 400, "GET /\r\n\r\n": 400, "GET / HTTP/2.0\r\nHost: h\r\n\r\n": 505,
		"GET / HTTP/1.1\r\n\r\n": 400, "BREW / HTTP/1.1\r\nHost: h\r\n\r\n": 501,
		"GET http://evil/ HTTP/1.1\r\nHost: h\r\n\r\n": 400, "GET /../etc/passwd HTTP/1.1\r\nHost: h\r\n\r\n": 400,
		"GET /%2e%2e/x HTTP/1.1\r\nHost: h\r\n\r\n": 400, "GET /%zz HTTP/1.1\r\nHost: h\r\n\r\n": 400, "GET /%c3 HTTP/1.1\r\nHost: h\r\n\r\n": 400,
		"GET /%00 HTTP/1.1\r\nHost: h\r\n\r\n": 400,
		"POST / HTTP/1.1\r\nHost: h\r\nTransfer-Encoding: chunked\r\n\r\n": 501,
		"POST / HTTP/1.1\r\nHost: h\r\nContent-Length: -1\r\n\r\n": 400, "POST / HTTP/1.1\r\nHost: h\r\nContent-Length: 99999999\r\n\r\n": 413,
		"POST / HTTP/1.1\r\nHost: h\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n": 400,
		"GET / HTTP/1.1\r\nHost: h\r\n folded\r\n\r\n": 400, "GET / HTTP/1.1\r\nHost h\r\n\r\n": 400, "GET / HTTP/1.1\r\nBad Name: x\r\nHost: h\r\n\r\n": 400,
	}
	for raw: String in bad:
		var res := _req(raw)
		check(res["status"] == "error" and int(res["code"]) == int(bad[raw]), "reject %s → %d (got %s %s)" % [raw.c_escape().left(50), bad[raw], res["status"], res.get("code", "")])
	var huge := "GET / HTTP/1.1\r\nHost: h\r\nX: " + "a".repeat(9000) + "\r\n\r\n"
	check(int(_req(huge).get("code", 0)) == 431, "huge head → 431")
	var nohead := PackedByteArray()
	nohead.resize(9000)
	nohead.fill(65)
	check(int(RemoteHttp.parse(nohead).get("code", 0)) == 431, "endless head without CRLFCRLF → 431")
	var binary := PackedByteArray([71, 69, 84, 32, 47, 255, 32, 72, 84, 84, 80, 47, 49, 46, 49, 13, 10, 72, 111, 115, 116, 58, 32, 104, 13, 10, 13, 10])
	check(int(RemoteHttp.parse(binary).get("code", 0)) == 400, "non-ASCII byte in head → 400")
	check(RemoteHttp.valid_utf8("Grüße ⚔️".to_utf8_buffer()) and not RemoteHttp.valid_utf8(PackedByteArray([0xC0, 0xAF])) and not RemoteHttp.valid_utf8(PackedByteArray([0xED, 0xA0, 0x80])), "UTF-8 validator (overlong, surrogate)")
	var resp := RemoteHttp.response(200, "text/plain", "hi".to_utf8_buffer()).get_string_from_utf8()
	check(resp.begins_with("HTTP/1.1 200 OK\r\n") and resp.contains("Server: " + Http.USER_AGENT) and resp.contains("Content-Length: 2") and resp.ends_with("\r\n\r\nhi"), "response honest Server header + length")


func _test_http_fuzz() -> void:
	var base := "GET /api/boot?k=v HTTP/1.1\r\nHost: 10.0.0.2:8787\r\nContent-Length: 3\r\nAuthorization: Bearer xyz\r\n\r\nabc".to_utf8_buffer()
	var bad_status := 0
	for i in 3000:
		var b: PackedByteArray
		if i % 3 == 0:
			b = PackedByteArray()
			var n := _rng.randi_range(0, 600)
			for j in n:
				b.append(_rng.randi_range(0, 255))
		else:
			b = base.duplicate()
			for m in _rng.randi_range(1, 8):
				var op := _rng.randi_range(0, 3)
				var at := _rng.randi_range(0, maxi(0, b.size() - 1))
				if op == 0 and b.size() > 0:
					b[at] = _rng.randi_range(0, 255)
				elif op == 1:
					b.insert(at, _rng.randi_range(0, 255))
				elif op == 2 and b.size() > 0:
					b.remove_at(at)
				else:
					b = b.slice(0, at)
		var r := RemoteHttp.parse(b)
		var st := str(r.get("status", ""))
		if not st in ["more", "ok", "error"] or int(r.get("consumed", 0)) > b.size() or (st == "error" and not RemoteHttp.REASONS.has(int(r.get("code", 0)))):
			bad_status += 1
	check(bad_status == 0, "HTTP fuzz: 3000 inputs, parser always answers more/ok/error (%d bad)" % bad_status)

# ================================================================ WebSocket codec

func _test_ws_codec() -> void:
	check(RemoteWs.accept_key("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", "RFC 6455 accept key example")
	var mask := PackedByteArray([1, 2, 3, 4])
	for n: int in [0, 5, 125, 126, 300, 65535]:
		var p := PackedByteArray()
		p.resize(n)
		for i in n:
			p[i] = i % 251
		var f := RemoteWs.frame(RemoteWs.OP_TEXT, p, mask)
		var r := RemoteWs.parse_frame(f)
		check(r["status"] == "ok" and r["payload"] == p and int(r["consumed"]) == f.size(), "masked frame round trip %d bytes" % n)
		check(RemoteWs.parse_frame(f.slice(0, f.size() - 1))["status"] == "more", "partial frame → more (%d)" % n)
	check(RemoteWs.parse_frame(RemoteWs.frame(RemoteWs.OP_TEXT, "x".to_utf8_buffer()))["status"] == "error", "unmasked client frame refused")
	check(RemoteWs.parse_frame(PackedByteArray([0xC1, 0x80, 0, 0, 0, 0]))["status"] == "error", "RSV bit refused")
	check(RemoteWs.parse_frame(PackedByteArray([0x09, 0x80, 0, 0, 0, 0]))["status"] == "error", "fragmented ping refused")
	check(RemoteWs.parse_frame(PackedByteArray([0x81, 0xFF, 0, 0, 0, 1, 0, 0, 0, 0]))["status"] == "error", "huge frame refused")
	check(RemoteWs.parse_frame(PackedByteArray([0x83, 0x80, 0, 0, 0, 0]))["status"] == "error", "unknown opcode refused")
	var bad := 0
	for i in 2000:
		var b := PackedByteArray()
		for j in _rng.randi_range(0, 40):
			b.append(_rng.randi_range(0, 255))
		var r := RemoteWs.parse_frame(b)
		if not str(r["status"]) in ["more", "ok", "error"] or int(r.get("consumed", 0)) > b.size():
			bad += 1
	check(bad == 0, "WebSocket frame fuzz (2000 inputs)")

# ================================================================ auth

func _test_auth() -> void:
	var a := RemoteAuth.new()
	a.volatile = true
	a.load_tokens()
	check(a.gm.length() >= 20 and a.party.length() >= 20 and a.gm != a.party, "tokens generated (128 bit)")
	var ct := a.character_token("ch1")
	check(a.resolve(a.gm)["role"] == "gm" and a.resolve(a.party)["role"] == "party", "roles resolve")
	check(a.resolve(ct)["role"] == "player" and a.resolve(ct)["character_id"] == "ch1", "character token → player + character")
	check(a.resolve("")["role"] == "" and a.resolve(a.gm + "x")["role"] == "" and a.resolve(a.gm.left(20))["role"] == "", "wrong / prefix tokens refused")
	var old := a.gm
	a.revoke_gm()
	check(a.resolve(old)["role"] == "" and a.gm != old, "revoked GM token refused")
	a.revoke_players()
	check(a.resolve(ct)["role"] == "", "revoked character token refused")
	check(RemoteAuth.compare("abcdefghijklmnop", "abcdefghijklmnop") and not RemoteAuth.compare("abcdefghijklmnop", "abcdefghijklmnoq"), "constant-time compare")

# ================================================================ web app texts

func _test_web_strings() -> void:
	var js := FileAccess.get_file_as_string("res://remote/web/app.js")
	check(js.length() > 1000, "app.js readable")
	var keys := RemoteStrings.keys()
	var re := RegEx.create_from_string("\\bt[f]?\\(\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
	var missing := PackedStringArray()
	for m in re.search_all(js):
		if not keys.has(m.get_string(1)):
			missing.append(m.get_string(1))
	check(missing.is_empty(), "every t(\"…\") key of app.js is served by RemoteStrings: missing %s" % [missing])
	for f: String in Remote.WEB_FILES:
		check(FileAccess.file_exists(Remote.WEB_DIR + f), "web file exists: " + f)
	for f: String in ["index.html", "app.css", "app.js"]:
		var txt := FileAccess.get_file_as_string(Remote.WEB_DIR + f)
		check(not txt.contains("https://") and not txt.contains("cdn") and not txt.contains("googleapis"), "no external resources in " + f)
	check(RemoteStrings.icons().size() == RemoteStrings.ICONS.size(), "all web icons exist in IconData")
	# LAN address detection (binding itself is not exercised here: it would raise the macOS firewall prompt)
	check(Remote.is_private_ipv4("192.168.1.20") and Remote.is_private_ipv4("10.0.0.5") and Remote.is_private_ipv4("172.20.1.1"), "private IPv4 ranges")
	check(not Remote.is_private_ipv4("8.8.8.8") and not Remote.is_private_ipv4("172.32.0.1") and not Remote.is_private_ipv4("fe80::1") and not Remote.is_private_ipv4("127.0.0.1"), "public / loopback / IPv6 are not LAN addresses")
	var lan := Remote.lan_address()
	check(lan.is_empty() or Remote.is_private_ipv4(lan), "lan_address() is a private IPv4 or empty: " + lan)

# ================================================================ role separation

func _seed() -> Dictionary:
	var c := Campaigns.create_campaign("Remote campaign")
	var ada := Model.character("Ada Lightfoot")
	ada["hp"] = 21
	ada["hp_max"] = 24
	ada["ac"] = 15
	Campaigns.save_character(ada)
	var bo := Model.character("Bo Brambletoe")
	Campaigns.save_character(bo)
	var outsider := Model.character("Zed Outsider")
	Campaigns.save_character(outsider)
	(c["character_ids"] as Array).append_array([ada["id"], bo["id"]])
	Campaigns.save_campaign(c)
	# the outsider plays in another campaign
	var c2 := Campaigns.create_campaign("Other campaign")
	(c2["character_ids"] as Array).append(outsider["id"])
	Campaigns.save_campaign(c2)
	var s := Campaigns.create_session(str(c["id"]), "Remote session")
	s["status"] = "running"
	Campaigns.save_session(s)
	var doc := Model.map("Remote map", 1500, 1000)
	var reg := Model.region("Secret Vault")
	reg["id"] = "reg1"
	reg["points"] = [[100, 100], [400, 100], [400, 400], [100, 400]]
	doc["regions"].append(reg)
	var item: Dictionary = Library.create_item("map", "Remote map", {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Ambush at the Bridge")
	sc["map_id"] = str(item["id"])
	var ho := Model.handout("Old letter")
	ho["id"] = "ho1"
	var note := Notes.create_note(str(c["id"]), "Letter text")
	if note is Dictionary and not (note as Dictionary).is_empty():
		note["body"] = "Meet me at **midnight**."
		Notes.save_note(note)
		ho["note_id"] = str(note.get("id", ""))
	sc["handouts"] = [ho]
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	var ini := Play.initiative
	var boss := PlayInitiative.combatant("Goblin Boss", "monster")
	boss["hp"] = 37
	boss["hp_max"] = 41
	boss["init"] = 15.0
	ini.add(boss)
	var hidden := PlayInitiative.combatant("Shadow Assassin", "monster")
	hidden["hidden"] = true
	hidden["hp"] = 33
	hidden["hp_max"] = 33
	hidden["init"] = 20.0
	ini.add(hidden)
	ini.add_character(Campaigns.get_character(str(ada["id"])), 12.0)
	return {"cid": str(c["id"]), "sid": str(s["id"]), "ada": str(ada["id"]), "bo": str(bo["id"]), "outsider": str(outsider["id"]), "scene": sc, "boss": str(boss["id"]), "hidden": str(hidden["id"])}


func _test_role_separation(fx: Dictionary) -> void:
	check(Play.is_running() and Play.has_map(), "fixture scene runs with a map")
	# headless: no player window → treat it as open (remote-fix: TV content needs an open, non-dark TV;
	# tests/remote_fix_test.gd covers closed / blackout)
	RemoteApi.assume_tv_open_for_tests = true
	var allow := {"hp": false, "dice": true}
	Play.set_tv_option("show_initiative", false)
	var ps := JSON.stringify(RemoteApi.player_state(fx["ada"], "player", allow))
	check(ps.contains("Ada Lightfoot") and ps.contains("\"hp\":21"), "player sees own character + HP")
	check(not ps.contains("Goblin Boss") and not ps.contains("Shadow Assassin"), "initiative strip off → no initiative for players")
	Play.set_tv_option("show_initiative", true)
	ps = JSON.stringify(RemoteApi.player_state(fx["ada"], "player", allow))
	check(ps.contains("Goblin Boss"), "initiative strip on → public order for players")
	for secret: String in ["Shadow Assassin", "Secret Vault", "Ambush at the Bridge", "37/41", "\"hp\":37", "\"hp_max\":41", "\"ac\":0", "reg1", "fog", "Remote map", Remote.auth.gm, Remote.auth.party]:
		check(not ps.contains(secret), "player state never contains GM-only data: %s" % secret.left(12))
	var party := JSON.stringify(RemoteApi.player_state("", "party", allow))
	check(party.contains("Ada Lightfoot") and party.contains("Bo Brambletoe") and not party.contains("Zed Outsider"), "party list = running campaign's characters only")
	var steal := RemoteApi.player_state(fx["outsider"], "party", allow)
	check((steal["character"] as Dictionary).is_empty(), "party link cannot open a character outside the party")
	Play.set_tv_option("show_banner", true)
	check(JSON.stringify(RemoteApi.player_state(fx["ada"], "player", allow)).contains("Ambush at the Bridge"), "scene title only while the TV shows the banner")
	Play.set_tv_option("show_banner", false)
	var gs := JSON.stringify(RemoteApi.gm_state(allow, 1, 1))
	check(gs.contains("Shadow Assassin") and gs.contains("Secret Vault") and gs.contains("\"hp\":37"), "GM state has everything")
	# handout only while shown
	check((RemoteApi.player_state(fx["ada"], "player", allow)["handout"] as Dictionary).is_empty(), "no handout before it is shown")
	Play.show_handout((fx["scene"]["handouts"] as Array)[0])
	var h: Dictionary = RemoteApi.player_state(fx["ada"], "player", allow)["handout"]
	check(str(h.get("title", "")) == "Old letter" and (str(h.get("text", "")).contains("midnight") or str(h.get("kind", "")) == "text"), "shown text handout reaches the players")
	Play.clear_handout()


func _test_commands(fx: Dictionary) -> void:
	var ini := Play.initiative
	check(RemoteApi.gm_command("init.next", {})["ok"] and ini.in_combat(), "GM: next turn starts combat")
	var before := Store.i(ini.find(fx["boss"])["hp"])
	check(RemoteApi.gm_command("init.hp", {"id": fx["boss"], "delta": -5})["ok"] and Store.i(ini.find(fx["boss"])["hp"]) == before - 5, "GM: damage")
	check(RemoteApi.gm_command("init.cond", {"id": fx["boss"], "cond": "Prone"})["ok"] and ini.has_condition(fx["boss"], "Prone"), "GM: condition")
	check(not RemoteApi.gm_command("init.cond", {"id": fx["boss"], "cond": "<script>"})["ok"], "GM: unknown condition refused")
	check(not RemoteApi.gm_command("init.hp", {"id": fx["boss"], "delta": "lots"})["ok"], "GM: bad delta type refused")
	var cell := Play.get_view().get_cell_px()
	check(RemoteApi.gm_command("fog.circle", {"x": 750.0, "y": 500.0, "r": 2, "reveal": true})["ok"] and Play.get_view().fog.is_revealed(Vector2(750, 500)), "GM: reveal circle")
	check(not Play.get_view().fog.is_revealed(Vector2(750 + cell * 4, 500)), "reveal radius limited")
	check(RemoteApi.gm_command("fog.region", {"id": "reg1", "reveal": true})["ok"] and bool(Play.get_view().find_item("region", "reg1")["revealed"]), "GM: reveal region")
	check(RemoteApi.gm_command("tv.pan", {"x": 300.0, "y": 200.0})["ok"] and Play.tv_center().distance_to(Vector2(300, 200)) < 1.0, "GM: pan TV view")
	check(RemoteApi.gm_command("tv.zoom", {"factor": 2.0})["ok"] and str(Play.tv["mode"]) == "free", "GM: TV zoom → free mode")
	check(RemoteApi.gm_command("tv.blackout", {"on": true})["ok"] and bool(Play.tv["blackout"]), "GM: blackout")
	RemoteApi.gm_command("tv.blackout", {"on": false})
	check(RemoteApi.gm_command("audio.bus", {"bus": "Music", "volume": 0.3})["ok"] and absf(Play.audio.bus_volume(&"Music") - 0.3) < 0.01, "GM: bus volume")
	check(not RemoteApi.gm_command("audio.bus", {"bus": "Nope", "volume": 0.3})["ok"], "GM: unknown bus refused")
	check(RemoteApi.gm_command("audio.stop_all", {})["ok"], "GM: stop all")
	var r := RemoteApi.gm_command("dice.roll", {"formula": "2d6+3", "hidden": true})
	check(r["ok"] and Store.i(r["roll"]["total"]) >= 5 and Store.i(r["roll"]["total"]) <= 15 and r["roll"]["visibility"] == "gm", "GM: hidden roll")
	check(not RemoteApi.gm_command("dice.roll", {"formula": "rm -rf"})["ok"], "GM: bad formula refused")
	check(RemoteApi.gm_command("log.add", {"text": "Bought a pony", "kind": "loot"})["ok"], "GM: log quick entry")
	var found := false
	for e in SessionLog.entries(fx["cid"], fx["sid"]):
		if str(e.get("text", "")).contains("Bought a pony") and str(e.get("kind", "")) == "loot":
			found = true
	check(found, "log entry written")
	check(RemoteApi.gm_command("handout.show", {"id": "ho1"})["ok"] and str(Play.current_handout().get("id", "")) == "ho1", "GM: show handout")
	RemoteApi.gm_command("handout.clear", {})
	check(not RemoteApi.gm_command("nope.nope", {})["ok"], "unknown command refused")
	# players
	var allow := {"hp": false, "dice": true}
	check(not RemoteApi.player_command(fx["ada"], "init.next", {}, allow)["ok"], "player cannot run GM commands")
	check(not RemoteApi.player_command(fx["ada"], "hp", {"delta": -3}, allow)["ok"], "player HP needs the GM's permission")
	allow["hp"] = true
	var hp0 := Store.i(Campaigns.get_character(fx["ada"])["hp"])
	check(RemoteApi.player_command(fx["ada"], "hp", {"delta": -3}, allow)["ok"] and Store.i(Campaigns.get_character(fx["ada"])["hp"]) == hp0 - 3, "player HP self-tracking when allowed")
	var hub := DiceHub.get_hub()
	var n0 := hub.history.size()
	var pr := RemoteApi.player_command(fx["ada"], "roll", {"formula": "1d20+5", "public": false}, allow)
	check(pr["ok"] and hub.history.size() == n0, "private player roll stays on the phone")
	pr = RemoteApi.player_command(fx["ada"], "roll", {"formula": "1d20+5", "public": true}, allow)
	check(pr["ok"] and hub.history.size() == n0 + 1 and str(hub.history[-1]["visibility"]) == "public" and str(hub.history[-1]["who"]) == "Ada Lightfoot", "public player roll → TV + log")
	allow["dice"] = false
	n0 = hub.history.size()
	pr = RemoteApi.player_command(fx["ada"], "roll", {"formula": "1d20", "public": true}, allow)
	check(pr["ok"] and hub.history.size() == n0 and pr["roll"]["visibility"] == "local", "dice on the TV not allowed → local roll")

# ================================================================ server (in-process)

func _pump(n: int = 1) -> void:
	for i in n:
		Remote.server.poll()
		await get_tree().process_frame


func _raw(bytes: PackedByteArray, max_frames: int = 120) -> String:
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
			if m != null and out.size() >= he + 4 + int(m.get_string(1)):
				break
		if p.get_status() != StreamPeerTCP.STATUS_CONNECTED and n == 0:
			break
	p.disconnect_from_host()
	return out.get_string_from_utf8() if RemoteHttp.valid_utf8(out) else out.get_string_from_ascii()


func _http_get(path: String, token: String = "", host: String = "") -> String:
	var h := host if not host.is_empty() else "127.0.0.1:%d" % port
	var req := "GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n" % [path, h]
	if not token.is_empty():
		req += "Authorization: Bearer %s\r\n" % token
	return await _raw((req + "\r\n").to_utf8_buffer())


func _ws(token: String, character: String = "") -> Dictionary:
	var ws := WebSocketPeer.new()
	var err := ws.connect_to_url("ws://127.0.0.1:%d/ws" % port)
	var box := {"ws": ws, "msgs": [], "ok": err == OK}
	for i in 120:
		ws.poll()
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			break
		await _pump()
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		box["ok"] = false
		return box
	ws.send_text(JSON.stringify({"type": "auth", "token": token, "character": character}))
	await _ws_wait(box, "state")
	return box


func _ws_read(box: Dictionary) -> void:
	var ws: WebSocketPeer = box["ws"]
	ws.poll()
	while ws.get_available_packet_count() > 0:
		var j: Variant = JSON.parse_string(ws.get_packet().get_string_from_utf8())
		if j is Dictionary:
			(box["msgs"] as Array).append(j)


func _ws_wait(box: Dictionary, type: String, max_frames: int = 120) -> Dictionary:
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


func _test_server(fx: Dictionary) -> void:
	check(Remote.start("127.0.0.1", 0), "server starts on 127.0.0.1: %s" % Remote.last_error)
	port = Remote.server.port
	check(port > 0 and Remote.is_running() and Remote.base_url() == "http://127.0.0.1:%d/" % port, "listening + base url")
	check(Remote.gm_link().contains("#k=" + Remote.auth.gm), "GM link carries the token in the fragment")
	var r := await _http_get("/api/ping")
	check(r.begins_with("HTTP/1.1 200") and r.contains("\"ok\":true"), "GET /api/ping")
	r = await _http_get("/")
	check(r.begins_with("HTTP/1.1 200") and r.contains("<title>Table Imp</title>") and r.contains("Content-Security-Policy"), "index.html served with CSP")
	r = await _http_get("/app.js")
	check(r.begins_with("HTTP/1.1 200") and r.contains("text/javascript") and r.contains("function boot"), "app.js served")
	r = await _http_get("/../project.godot")
	check(r.begins_with("HTTP/1.1 400"), "path traversal refused")
	r = await _http_get("/project.godot")
	check(r.begins_with("HTTP/1.1 404"), "only web app files are served")
	r = await _http_get("/", "", "evil.example:%d" % port)
	check(r.begins_with("HTTP/1.1 400"), "foreign Host header refused (DNS rebinding)")
	r = await _http_get("/api/boot")
	check(r.begins_with("HTTP/1.1 401"), "boot without token → 401")
	r = await _http_get("/api/boot", Remote.auth.gm)
	check(r.begins_with("HTTP/1.1 200") and r.contains("\"role\":\"gm\"") and r.contains("\"strings\"") and r.contains("currentColor"), "boot as GM: role, strings, icons")
	r = await _http_get("/api/boot", Remote.auth.character_token(fx["ada"]))
	check(r.contains("\"role\":\"player\"") and r.contains(fx["ada"]), "boot as player")
	r = await _http_get("/api/media/map", Remote.auth.character_token(fx["ada"]))
	check(r.begins_with("HTTP/1.1 403"), "player cannot fetch the map preview")
	r = await _http_get("/api/media/fog", Remote.auth.party)
	check(r.begins_with("HTTP/1.1 403"), "party cannot fetch the fog mask")
	r = await _http_get("/api/media/map", Remote.auth.gm)
	check(r.begins_with("HTTP/1.1 404") or r.begins_with("HTTP/1.1 200"), "GM map preview answers (404 headless)")
	r = await _http_get("/api/media/portrait/" + fx["outsider"], Remote.auth.party)
	check(r.begins_with("HTTP/1.1 403"), "party cannot fetch portraits of other campaigns")
	r = await _raw(("POST /api/boot HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" % port).to_utf8_buffer())
	check(r.begins_with("HTTP/1.1 405"), "POST → 405")
	# ---- WebSocket: GM
	var gm := await _ws(Remote.auth.gm)
	check(gm["ok"], "GM WebSocket open (Godot WebSocketPeer as client)")
	_ws_read(gm)
	check(Remote.clients().size() == 1 and str(Remote.clients()[0]["role"]) == "gm", "client list shows the GM remote")
	var ws: WebSocketPeer = gm["ws"]
	var round0 := Play.initiative.round_no
	ws.send_text(JSON.stringify({"type": "cmd", "id": 7, "cmd": "init.next", "args": {}}))
	var ack := await _ws_wait(gm, "ack")
	check(ack.get("ok", false) == true and int(ack.get("id", 0)) == 7, "GM cmd over WebSocket → ack")
	check(Play.initiative.round_no >= round0, "initiative advanced")
	var push := await _ws_wait(gm, "state", 60)
	check(not push.is_empty() and JSON.stringify(push).contains("Shadow Assassin"), "GM gets a state push after the change")
	# ---- WebSocket: player
	var pl := await _ws(Remote.auth.character_token(fx["ada"]))
	check(pl["ok"], "player WebSocket open")
	var pws: WebSocketPeer = pl["ws"]
	Play.initiative.damage(fx["hidden"], 1)
	var pstate := await _ws_wait(pl, "state", 60)
	pws.send_text(JSON.stringify({"type": "cmd", "id": 3, "cmd": "init.next", "args": {}}))
	var pack := await _ws_wait(pl, "ack")
	check(pack.get("ok", true) == false, "player WebSocket cannot run GM commands")
	var all_player := JSON.stringify(pl["msgs"]) + JSON.stringify(pstate)
	check(not all_player.contains("Shadow Assassin") and not all_player.contains("Secret Vault"), "player pushes carry no GM-only data")
	# party: pick
	var pa := await _ws(Remote.auth.party)
	(pa["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "pick", "character": fx["outsider"]}))
	var perr := await _ws_wait(pa, "error")
	check(str(perr.get("error", "")) == "pick", "party cannot pick a character outside the party")
	(pa["ws"] as WebSocketPeer).send_text(JSON.stringify({"type": "pick", "character": fx["bo"]}))
	var pst := await _ws_wait(pa, "state", 60)
	check(JSON.stringify(pst).contains("Bo Brambletoe"), "party pick → that character's state")
	# malformed messages keep the connection
	ws.send_text("{not json")
	var jerr := await _ws_wait(gm, "error")
	check(str(jerr.get("error", "")) == "json", "malformed JSON → error message, no crash")
	ws.send_text(JSON.stringify({"type": "cmd", "id": "x", "cmd": 12, "args": [1, 2]}))
	var ack2 := await _ws_wait(gm, "ack")
	check(ack2.get("ok", true) == false, "wrong field types → refused ack")
	# revoke GM → GM socket closed, player socket stays
	Remote.revoke_gm()
	for i in 30:
		await _pump()
		ws.poll()
	check(ws.get_ready_state() == WebSocketPeer.STATE_CLOSED or ws.get_ready_state() == WebSocketPeer.STATE_CLOSING, "revoked GM remote disconnected")
	pws.poll()
	check(pws.get_ready_state() == WebSocketPeer.STATE_OPEN, "player stays connected after GM revoke")
	pws.close()
	(pa["ws"] as WebSocketPeer).close()
	# ---- origin check on upgrade
	var up := "GET /ws HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nOrigin: http://evil.example\r\n\r\n" % port
	r = await _raw(up.to_utf8_buffer(), 40)
	check(r.begins_with("HTTP/1.1 403"), "WebSocket from a foreign web page (Origin) refused")
	up = up.replace("Origin: http://evil.example", "Origin: http://127.0.0.1:%d" % port)
	r = await _raw(up.to_utf8_buffer(), 20)
	check(r.begins_with("HTTP/1.1 101") and r.contains("s3pPLMBiTxaQ9kYGzzhZRbK+xOo="), "same-origin upgrade accepted")
	# ---- garbage + floods never break the server
	for i in 20:
		var g := PackedByteArray()
		for j in _rng.randi_range(1, 3000):
			g.append(_rng.randi_range(0, 255))
		await _raw(g, 6)
	var flood := ""
	for i in 80:
		flood += "GET /api/ping HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n\r\n" % port
	r = await _raw(flood.to_utf8_buffer(), 120)
	check(r.contains("429 Too Many Requests"), "request flood → 429")
	r = await _http_get("/api/ping")
	check(r.begins_with("HTTP/1.1 200") and Remote.is_running(), "server still answers after garbage + flood")
	# ---- pairing brute force → address blocked
	for i in RemoteServer.FAIL_LIMIT:
		await _http_get("/api/boot", "wrongtokenwrongtoken%02d" % i)
	check(Remote.server.is_blocked("127.0.0.1"), "failed pairing attempts block the address")
	r = await _http_get("/api/ping")
	check(r.is_empty() or not r.begins_with("HTTP/1.1 200"), "blocked address gets no answers")
	Remote.server._blocked.clear()
	r = await _http_get("/api/ping")
	check(r.begins_with("HTTP/1.1 200"), "unblocked again")
	# ---- off = nothing listens
	Remote.stop()
	check(not Remote.is_running() and Remote.server._timer.is_stopped(), "stop: no listener, no polling")
	var p := StreamPeerTCP.new()
	p.connect_to_host("127.0.0.1", port)
	for i in 20:
		p.poll()
		await frames(1)
	check(p.get_status() != StreamPeerTCP.STATUS_CONNECTED, "port closed after stop")
