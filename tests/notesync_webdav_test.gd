extends Node
## Wave 7 (notesync): WebDAV target end to end against a local WebDAV server (tests/fixtures/notesync_webdav_server.py,
## started on 127.0.0.1 for the duration of the test): raw HTTP/1.1 client (keep-alive, chunked, multistatus),
## PROPFIND/MKCOL/MOVE/PUT/GET, ETags (cheap change detection + If-Match write guard), diff3 merge, conflicts,
## note folders, umlauts, Inbox, soft delete into .trash, auth errors, secrets never in the workspace file.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesync_webdav_test.gd

const ST := preload("res://tests/sync_test.gd")
const USER := "gm"
const PASS := "Geheim:pässwort 1"

var failures := 0
var _tmp := ""
var _pids: Array[int] = []
var _seq := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a).substr(0, 400), str(b).substr(0, 400)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-davtest-%d" % (randi() % 100000000))
	_test_static()
	var port := 20000 + randi() % 20000
	var root := _tmp.path_join("server")
	if not _start_server(port, root, []):
		check(false, "the local WebDAV test server could not be started (python3 missing?)")
	else:
		await _test_check(port, root)
		await _test_engine(port, root)
		_test_guard(port, root)
		_test_notes_sync(port)
		var port2 := port + 1
		var root2 := _tmp.path_join("server2")
		if _start_server(port2, root2, ["--finite", "--chunked", "--no-etag-on-put"]):
			await _test_finite(port2, root2)
		else:
			check(false, "second test server did not start")
	for pid in _pids:
		OS.kill(pid)
	OS.execute("rm", ["-rf", _tmp])
	print("notesync_webdav_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


func _start_server(port: int, root: String, flags: Array) -> bool:
	Store.ensure_dir(root)
	var script := ProjectSettings.globalize_path("res://tests/fixtures/notesync_webdav_server.py")
	var args := [script, str(port), root, USER, PASS]
	args.append_array(flags)
	var pid := OS.create_process("/usr/bin/python3", args)
	if pid <= 0:
		return false
	_pids.append(pid)
	var c := WebDavClient.new("http://127.0.0.1:%d/dav/" % port, USER, PASS)
	c.timeout_ms = 500
	for i in 60:
		var r := c.request("PROPFIND", "/dav/", {"Depth": "0"})
		if int(r["code"]) == 207:
			c.close()
			return true
		OS.delay_msec(100)
	return false


func _url(port: int) -> String:
	return "http://127.0.0.1:%d/dav/Ünterwegs Notizen" % port


func _provider(port: int, password: String = PASS) -> WebDavProvider:
	return WebDavProvider.new({"url": _url(port), "user": USER, "token": password})

# ================================================================ pure helpers

func _test_static() -> void:
	var u := WebDavClient.parse_url("https://cloud.example.com/remote.php/dav/files/gm/Table Imp/Ü")
	eq([u["ok"], u["scheme"], u["host"], u["port"], u["path"]], [true, "https", "cloud.example.com", 443,
		"/remote.php/dav/files/gm/Table%20Imp/%C3%9C/"], "parse_url encodes spaces and umlauts, adds the slash")
	u = WebDavClient.parse_url("http://anna@nas.local:5005/home/Notizen%20Ä/")
	eq([u["ok"], u["host"], u["port"], u["user"], u["path"]], [true, "nas.local", 5005, "anna", "/home/Notizen%20%C3%84/"], "parse_url: user, port, already encoded path")
	check(not WebDavClient.parse_url("cloud.example.com/dav")["ok"], "parse_url needs a scheme")
	check(not WebDavClient.parse_url("ftp://x/")["ok"], "parse_url refuses other schemes")
	check(WebDavClient.is_local_host("192.168.1.20") and WebDavClient.is_local_host("nas.local") and WebDavClient.is_local_host("172.20.0.3"), "private hosts")
	check(not WebDavClient.is_local_host("cloud.example.com") and not WebDavClient.is_local_host("172.32.0.1"), "public hosts")
	check(not WebDavProvider.new({"url": "http://cloud.example.com/dav", "user": "a", "token": "b"}).config_problem().is_empty(), "plain http to a public host is refused")
	check(WebDavProvider.new({"url": "https://cloud.example.com/dav", "user": "a", "token": "b"}).config_problem().is_empty(), "https is fine")
	eq(WebDavClient.parse_http_date("Tue, 09 Dec 2026 10:15:00 GMT"), int(Time.get_unix_time_from_datetime_string("2026-12-09T10:15:00")), "RFC 1123 date")
	eq(WebDavClient.parse_http_date("garbage"), 0, "bad date")
	var head := WebDavClient.parse_head("HTTP/1.1 207 Multi-Status\r\nContent-Type: application/xml\r\nDAV: 1\r\nDAV: 2")
	eq([head["code"], head["headers"]["content-type"], head["headers"]["dav"]], [207, "application/xml", "1, 2"], "status line + repeated headers")
	check(WebDavClient.parse_head("garbage").is_empty(), "invalid status line")
	var chunked := "4\r\nWiki\r\n6;ext=1\r\npedia \r\nE\r\nin \r\n\r\nchunks.\r\n0\r\n\r\n".to_utf8_buffer()
	var dec := WebDavClient.decode_chunked(chunked)
	eq([dec["done"], (dec["body"] as PackedByteArray).get_string_from_utf8()], [true, "Wikipedia in \r\n\r\nchunks."], "chunked body with extension and CRLF data")
	check(not WebDavClient.decode_chunked(chunked.slice(0, 20))["done"], "incomplete chunked body")
	# multistatus with another namespace prefix, absolute hrefs, entities and a 404 propstat
	var xml := """<?xml version="1.0"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>https://cloud.example.com/dav/Notizen/</D:href>
<D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
<D:response><D:href>/dav/Notizen/R%C3%A4tsel%20%26%20Co.md</D:href><D:propstat><D:prop><D:getetag>&quot;abc&quot;</D:getetag>
<D:getlastmodified>Tue, 09 Dec 2026 10:15:00 GMT</D:getlastmodified><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
<D:propstat><D:prop><D:getcontentlength/></D:prop><D:status>HTTP/1.1 404 Not Found</D:status></D:propstat></D:response></D:multistatus>"""
	var items := WebDavClient.parse_multistatus(xml.to_utf8_buffer())
	eq(items.size(), 2, "two responses")
	eq([items[0]["href"], items[0]["collection"]], ["/dav/Notizen/", true], "collection, absolute href made a path")
	eq([items[1]["href"], items[1]["etag"], items[1]["collection"], items[1]["mtime"] > 0], ["/dav/Notizen/Rätsel & Co.md", "\"abc\"", false, true], "file: decoded href, etag entity, date")
	# auth error texts
	var p := _provider(1)
	check(p.explain({"code": 401, "headers": {"www-authenticate": "Digest realm=x"}}).contains("Basic"), "digest-only server explained")
	check(p.explain({"code": 401, "headers": {"www-authenticate": "Basic realm=x"}}).contains("password"), "wrong password explained")
	check(p.explain({"code": 302, "headers": {"location": "https://x/y"}}).contains("https://x/y"), "redirect shows the new address")

# ================================================================ against the local server

func _test_check(port: int, root: String) -> void:
	var bad := _provider(port, "falsch")
	var r := bad.check()
	check(not r["ok"] and str(r["error"]).contains("Login failed"), "wrong password: " + str(r))
	var p := _provider(port)
	r = p.check()
	check(r["ok"], "check ok: " + str(r))
	check(str(r.get("info", "")).contains("write and read check"), "check reports the write/read test: " + str(r))
	check(DirAccess.dir_exists_absolute(root.path_join("Ünterwegs Notizen")), "missing target folder (with umlaut) was created")
	check(not FileAccess.file_exists(root.path_join("Ünterwegs Notizen/.dmc-write-test")), "probe file removed")


func _rig(root: String) -> RefCounted:
	_seq += 1
	var r = ST.Rig.new()
	var base := _tmp.path_join("case%d" % _seq)
	r.ws = base.path_join("ws")
	r.remote = root.path_join("Ünterwegs Notizen")
	r.state = base.path_join("state")
	for d in [r.ws.path_join("notes"), r.ws.path_join("campaigns/c1/notes"), r.remote, r.state]:
		Store.ensure_dir(d)
	return r


func _rewrite_body(path: String, new_body: String) -> void:
	var n := SyncEngine.parse_note(SyncEngine.read_file(path))
	n["body"] = new_body
	Store.write_text(path, SyncEngine.compose_note(n))


func _test_engine(port: int, root: String) -> void:
	var r = _rig(root)
	var p := _provider(port)
	var path: String = r.add("dav00001", "Goblin-Hinterhalt", "Zeile eins\nZeile zwei\nZeile drei\n")
	r.add("dav00002", "Gerüchte", "Im Dorf\n", {"campaign": "c1", "session": "s1", "scene": "sc1", "type": "scene"})
	r.add_in("Lore/Götter", "dav00003", "Tyr & Co", "Gott der Gerechtigkeit\n")
	var res: Dictionary = await r.sync(false, p)
	check(res["ok"], "push ok " + str(res["errors"]))
	eq(res["pushed"], 3, "three notes sent")
	eq(Array(r.remote_files()), ["Drachenküste/Sessions/S01 - Auftakt/Scenes/01 - Taverne/Gerüchte.md", "Notes/Goblin-Hinterhalt.md", "Notes/Lore/Götter/Tyr & Co.md"], "readable layout with umlauts, & and note folders")
	eq(r.rtext("Notes/Goblin-Hinterhalt.md"), SyncEngine.read_file(path), "remote file = local file (frontmatter kept)")

	# a second run reads nothing: the ETags are unchanged
	p = _provider(port)
	res = await r.sync(false, p)
	eq([res["pushed"], res["pulled"], res["conflicts"], res["deleted"]], [0, 0, 0, 0], "second run: nothing to do")
	eq(int(p.client.stats.get("GET", 0)), 0, "unchanged notes are not downloaded (ETag)")
	check(p.client.connections <= 2, "keep-alive: one connection for the whole run (%d)" % p.client.connections)

	# remote edit -> pull
	r.rwrite("Notes/Goblin-Hinterhalt.md", r.rtext("Notes/Goblin-Hinterhalt.md").replace("Zeile zwei", "Zeile zwei vom Handy"))
	res = await r.sync(false, _provider(port))
	eq([res["pushed"], res["pulled"]], [0, 1], "remote edit pulled")
	check(r.local_text("dav00001").contains("Zeile zwei vom Handy"), "local has the remote edit")

	# both sides, different lines -> diff3 merge
	_rewrite_body(r.local_path("dav00001"), "Zeile eins LOKAL\nZeile zwei vom Handy\nZeile drei\n")
	r.rwrite("Notes/Goblin-Hinterhalt.md", r.rtext("Notes/Goblin-Hinterhalt.md").replace("Zeile drei", "Zeile drei REMOTE"))
	res = await r.sync(false, _provider(port))
	eq([res["merged"], res["conflicts"]], [1, 0], "different lines merged")
	var merged: String = r.local_text("dav00001")
	check(merged.contains("Zeile eins LOKAL") and merged.contains("Zeile drei REMOTE"), "merged text has both changes: " + merged)
	check(r.rtext("Notes/Goblin-Hinterhalt.md").contains("Zeile eins LOKAL"), "merge written to the server")

	# same line -> conflict, nothing lost
	_rewrite_body(r.local_path("dav00001"), "Zeile eins MEINS\nZeile zwei vom Handy\nZeile drei REMOTE\n")
	r.rwrite("Notes/Goblin-Hinterhalt.md", r.rtext("Notes/Goblin-Hinterhalt.md").replace("Zeile eins LOKAL", "Zeile eins DEINS"))
	res = await r.sync(false, _provider(port))
	eq(res["conflicts"], 1, "same line changed on both sides is a conflict")
	check(r.local_text("dav00001").contains("MEINS") and r.rtext("Notes/Goblin-Hinterhalt.md").contains("DEINS"), "both versions kept")

	# a note written on the phone into the Inbox folder (no frontmatter) arrives in the inbox
	r.rwrite("Inbox/Idee unterwegs.md", "Ein Gedanke vom Handy\n")
	res = await r.sync(false, _provider(port))
	eq(res["adopted"], 1, "inbox file adopted")
	var news: Array = res.get("new_notes", [])
	eq(news.size(), 1, "new note reported")
	if news.size() == 1:
		eq([news[0]["type"], news[0]["title"]], ["inbox", "Idee unterwegs"], "new note is an inbox note")
		var loc: Dictionary = r.locals().get(str(news[0]["id"]), {})
		eq([loc.get("type", ""), loc.get("title", "")], ["inbox", "Idee unterwegs"], "local inbox note")
	check(r.rtext("Inbox/Idee unterwegs.md").contains("dmc_id:"), "the id was written back to the server")

	# local rename -> MOVE on the server
	var tyr: String = r.local_path("dav00003")
	var tn := SyncEngine.parse_note(SyncEngine.read_file(tyr))
	tn["title"] = "Tyr – Gott"
	Store.write_text(tyr, SyncEngine.compose_note(tn))
	res = await r.sync(false, _provider(port))
	check(res["ok"], "rename ok " + str(res["errors"]))
	check(FileAccess.file_exists(r.rpath("Notes/Lore/Götter/Tyr – Gott.md")) and not FileAccess.file_exists(r.rpath("Notes/Lore/Götter/Tyr & Co.md")), "renamed on the server: " + str(r.remote_files()))

	# local delete -> soft delete into .trash on the server
	DirAccess.remove_absolute(r.local_path("dav00002"))
	res = await r.sync(false, _provider(port))
	eq(res["deleted"], 1, "deletion sent")
	check(not FileAccess.file_exists(r.rpath("Drachenküste/Sessions/S01 - Auftakt/Scenes/01 - Taverne/Gerüchte.md")), "gone from the layout")
	check(FileAccess.file_exists(r.rpath(".trash/Drachenküste/Sessions/S01 - Auftakt/Scenes/01 - Taverne/Gerüchte.md")), "kept in the hidden .trash folder")

	# empty note folders are mirrored
	Store.ensure_dir(r.ws.path_join("notes/Leer Ö"))
	res = await r.sync(false, _provider(port))
	check(DirAccess.dir_exists_absolute(r.rpath("Notes/Leer Ö")), "empty local folder created on the server")
	res = await r.sync(false, _provider(port))
	eq([res["pushed"], res["pulled"], res["deleted"]], [0, 0, 0], "stable afterwards")


## If-Match: a file changed on the server after the listing is never overwritten.
func _test_guard(port: int, root: String) -> void:
	var p := _provider(port)
	var dir := root.path_join("Ünterwegs Notizen")
	Store.write_text(dir.path_join("Notes/Wächter.md"), "alt\n")
	var listing := p.list_remote()
	check(listing["ok"], "listing ok")
	Store.write_text(dir.path_join("Notes/Wächter.md"), "auf dem Handy geändert\n")
	var w := p.write("Notes/Wächter.md", "Notes/Wächter.md", "vom Mac\n")
	check(not w["ok"] and w.get("skip", false), "changed meanwhile: write refused as a notice: " + str(w))
	eq(Store.read_text(dir.path_join("Notes/Wächter.md")), "auf dem Handy geändert\n", "the phone's version is untouched")
	var n := p.write("", "Notes/Wächter.md", "neu\n")
	check(not n["ok"] and n.get("skip", false), "a new note never overwrites an existing file (If-None-Match)")
	var rd := p.read("Notes/Wächter.md")
	var ok := p.write("Notes/Wächter.md", "Notes/Wächter.md", "nach dem Lesen\n")
	check(rd["ok"] and ok["ok"] and not str(ok.get("rev", "")).is_empty(), "write after a fresh read works and returns the new ETag")
	p.client.close()


## Tokens / passwords of WebDAV targets go to SyncSecrets, never into the workspace file.
func _test_notes_sync(port: int) -> void:
	var t := NotesSync.add_target("webdav", "Nextcloud", {"url": _url(port), "user": USER, "token": PASS})
	var file := Store.read_text(App.ws("notes", "sync_targets.json"))
	check(not file.contains(PASS) and not file.contains("pässwort"), "password not in sync_targets.json")
	var prov := NotesSync.make_provider(NotesSync.get_target(str(t["id"])))
	check(prov is WebDavProvider and str(prov.config.get("token", "")) == PASS, "provider gets the password from the secret store")
	NotesSync.remove_target(str(t["id"]))
	eq(SyncSecrets.fetch(str(t["id"]), "token"), "", "secret removed with the target")


## A server that refuses Depth: infinity (Apache default), answers GET chunked and sends no ETag on PUT.
func _test_finite(port: int, root: String) -> void:
	var r = _rig(root)
	r.add("fin00001", "Endliche Tiefe", "Text\n")
	r.add_in("A/B", "fin00002", "Tief", "unten\n")
	var p := _provider(port)
	check(p.check()["ok"], "check against the finite server")
	var res: Dictionary = await r.sync(false, p)
	check(res["ok"], "sync with Depth-1 walk ok " + str(res["errors"]))
	eq(Array(r.remote_files()), ["Notes/A/B/Tief.md", "Notes/Endliche Tiefe.md"], "files written")
	check(p._finite, "fell back to Depth 1")
	r.rwrite("Notes/A/B/Tief.md", r.rtext("Notes/A/B/Tief.md").replace("unten", "ganz unten"))
	p = _provider(port)
	res = await r.sync(false, p)
	eq(res["pulled"], 1, "chunked GET pulled")
	check(r.local_text("fin00002").contains("ganz unten"), "chunked body decoded")
	p = _provider(port)
	res = await r.sync(false, p)
	eq([res["pushed"], res["pulled"]], [0, 0], "stable")
	eq(int(p.client.stats.get("GET", 0)), 0, "ETag from PROPFIND after PUT: nothing downloaded again")
