extends Node
## Wave 9 (syncimg-fix): regression tests for the review findings of the picture sync (docs/reports/fix-input/w9-syncimg.md).
##   1 path targets: a picture changed on BOTH sides keeps the target's version (cloud folder, WebDAV, GitHub);
##     FolderProvider honours opts.rev
##   2 lasting problems are retried once the cause is fixed (smaller file, raised Notion limit), not when only touched
##   3 Notion: pictures in a table cell / list item never break the block (round trip keeps the user's table)
##   4 migration: pictures of notes synced by the text-only version (vault paths, Joplin :/id, Notion signed links)
##   5 Joplin <img src=":/id" width=…> (resized in Joplin) is synced, shown with its size, written back unchanged
##   6 Notion: a failed replacement of an external copy is reported and retried, never left silently
##   7 Notion: file uploads are re-attached (upload once, attach many times); replacements are counted
##   8 heavy picture work runs off the main thread (SyncAttach.off_main)
##   tools/godot.sh -s res://tools/test.gd -- res://tests/syncimg_fix_test.gd

const ST := preload("res://tests/sync_test.gd")
const SI := preload("res://tests/syncimg_test.gd")
const FakeGitHub := preload("res://tests/syncimg_github_fake.gd")
const FakeNotionPics := preload("res://tests/syncimg_notion_fake.gd")

var failures := 0
var _tmp := ""
var _seq := 0
var _label := "fix"
var _dav_port := 0
var _dav_root := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: [%s] %s" % [_label, msg])


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: [%s] %s — got %s, expected %s" % [_label, msg, JSON.stringify(a).substr(0, 600), JSON.stringify(b).substr(0, 600)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-syncimgfix-%d" % (randi() % 100000000))
	_label = "1 folder"
	await _test_both_sides_path()
	_test_folder_rev()
	var si = SI.new()
	var port := 21000 + randi() % 20000
	_dav_root = _tmp.path_join("dav")
	if si._start_server(port, _dav_root, []):
		_dav_port = port
		_label = "1 webdav"
		await _test_both_sides_path()
		_dav_port = 0
	else:
		check(false, "the local WebDAV test server could not be started")
	_label = "1 github"
	await _test_both_sides_github()
	_label = "2 perm"
	await _test_perm_retry_notion()
	await _test_perm_retry_github()
	_label = "3 table"
	_test_placeable()
	await _test_notion_table_list()
	_label = "4 migration"
	await _test_migrate_vault()
	await _test_migrate_joplin()
	await _test_migrate_notion()
	_label = "5 html"
	await _test_joplin_html()
	_label = "6 reupload"
	await _test_notion_failed_replacement()
	_label = "7 reuse"
	await _test_notion_reuse()
	_label = "8 thread"
	await _test_off_main()
	for pid in si._pids:
		OS.kill(pid)
	si.free()
	OS.execute("rm", ["-rf", _tmp])
	print("syncimg_fix_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ helpers

func rig() -> RefCounted:
	_seq += 1
	var r = ST.Rig.new()
	var base := _tmp.path_join("case%d" % _seq)
	r.ws = base.path_join("ws")
	r.remote = base.path_join("remote") if _dav_port == 0 else _dav_root.path_join("case%d" % _seq)
	r.state = base.path_join("state")
	for d in [r.ws.path_join("notes"), r.ws.path_join("campaigns/c1/notes"), r.remote, r.state]:
		Store.ensure_dir(d)
	return r


func _provider(r: RefCounted) -> SyncProvider:
	if _dav_port > 0:
		return WebDavProvider.new({"url": "http://127.0.0.1:%d/dav/%s" % [_dav_port, str(r.remote).get_file()], "user": SI.DAV_USER, "token": SI.DAV_PASS})
	return FolderProvider.new({"path": r.remote})


func _s(r: RefCounted) -> Dictionary:
	return await r.sync(false, _provider(r))


func _found(roots: Array, bytes: PackedByteArray) -> Array:
	var out: Array = []
	for root in roots:
		for p in Store.walk(str(root), PackedStringArray(["png"])):
			if FileAccess.get_file_as_bytes(p) == bytes:
				out.append(p)
	return out


func body_of(r: RefCounted, id: String) -> String:
	return str(SyncEngine.parse_note(r.local_text(id))["body"]).strip_edges()


func _page_of(api: Dictionary, title: String) -> String:
	for pid in api["pages"]:
		if str(api["pages"][pid]["title"]) == title:
			return pid
	return ""


func _kinds(api: Dictionary, pid: String) -> Array:
	var out: Array = []
	if pid.is_empty():
		return out
	for b: Dictionary in api["pages"][pid]["blocks"]:
		var k := str(b["kind"])
		if k == "image":
			k += "(file)" if not str(b.get("file", "")).is_empty() else "(EXTERNAL)"
		out.append("%s:%s" % [k, str(b.get("text", b.get("caption", "")))])
	return out


func _next_joplin(api) -> RefCounted:
	var p = SI.FakeJoplin.new()
	p.folders = api.folders
	p.notes = api.notes
	p.resources = api.resources
	p.clock = api.clock
	return p

# ================================================================ 1 both sides changed (path targets)

func _test_both_sides_path() -> void:
	var r = rig()
	var att: String = r.ws.path_join("notes/attachments")
	SI.put(att.path_join("k.png"), SI.png(Color.RED))
	r.add("fx000001", "Karte", "![k](attachments/k.png)\n")
	var res: Dictionary = await _s(r)
	check(res["ok"], "first sync ok " + str(res["errors"]))
	OS.delay_msec(1100)
	var blue := SI.png(Color.BLUE, 10, 10)
	var green := SI.png(Color.GREEN, 12, 12)
	SI.put(att.path_join("k.png"), blue)                           # edited in the app
	if _dav_port > 0:
		var c := WebDavClient.new("http://127.0.0.1:%d/dav/" % _dav_port, SI.DAV_USER, SI.DAV_PASS)
		var put: Dictionary = c.request("PUT", "/dav/%s/attachments/k.png" % str(r.remote).get_file(), {"Content-Type": "image/png"}, green)
		c.close()
		check(put["ok"], "phone edit on the WebDAV server")
	else:
		SI.put(r.rpath("attachments/k.png"), green)                 # edited on the phone / in Obsidian
	res = await _s(r)
	check(res["ok"], "run with both sides changed ok " + str(res["errors"]))
	var local_green := _found([r.ws], green)
	eq(local_green.size(), 1, "the target's version is kept next to the local picture: " + str(local_green))
	check(local_green.size() == 1 and str(local_green[0]).get_base_dir() == att and str(local_green[0]).get_file() != "k.png", "saved in the note's attachments folder under its own name")
	eq(FileAccess.get_file_as_bytes(att.path_join("k.png")), blue, "the local picture stays")
	if _dav_port == 0:
		eq(FileAccess.get_file_as_bytes(r.rpath("attachments/k.png")), blue, "the target gets the local version (local wins, nothing lost)")
	var warned := false
	for w in res["warnings"]:
		warned = warned or str(w).contains(I18n.t("Picture changed on both sides – the target's version was saved as “%s”.") % str(local_green[0] if not local_green.is_empty() else "?").get_file())
	check(warned, "a notice names the saved copy: " + str(res["warnings"]))
	# within at most one more run everything is in step, then stable
	res = await _s(r)
	res = await _s(r)
	eq([res["pushed"], res["pulled"], res["img_sent"], res["img_received"]], [0, 0, 0, 0], "stable afterwards")
	if _dav_port > 0:
		var c2 := WebDavClient.new("http://127.0.0.1:%d/dav/" % _dav_port, SI.DAV_USER, SI.DAV_PASS)
		var g: Dictionary = c2.request("GET", "/dav/%s/attachments/k.png" % str(r.remote).get_file())
		c2.close()
		eq(g.get("body"), blue, "WebDAV target has the local version in the end")


func _test_folder_rev() -> void:
	var root := _tmp.path_join("revtest")
	Store.ensure_dir(root.path_join("attachments"))
	var p := FolderProvider.new({"path": root})
	var a: Dictionary = p.put_attachment("attachments/x.png", SI.png(Color.RED), "x.png")
	check(a["ok"], "new picture written")
	var stale := "1:1"
	var b: Dictionary = p.put_attachment("attachments/x.png", SI.png(Color.BLUE), "x.png", {"overwrite": true, "rev": stale})
	check(not b["ok"] and not bool(b.get("skip", false)), "a stale revision is refused (transient): " + str(b))
	eq(FileAccess.get_file_as_bytes(root.path_join("attachments/x.png")), SI.png(Color.RED), "the file was not replaced")
	var c: Dictionary = p.put_attachment("attachments/x.png", SI.png(Color.BLUE), "x.png", {"overwrite": true, "rev": str(a["rev"])})
	check(c["ok"], "the known revision is replaced")


func _test_both_sides_github() -> void:
	var r = rig()
	var gh = FakeGitHub.new()
	var att: String = r.ws.path_join("notes/attachments")
	SI.put(att.path_join("k.png"), SI.png(Color.RED))
	r.add("fx000002", "Karte", "![k](attachments/k.png)\n")
	var res: Dictionary = await r.sync(false, gh)
	check(res["ok"], "first run ok")
	OS.delay_msec(1100)
	var blue := SI.png(Color.BLUE, 10, 10)
	var green := SI.png(Color.GREEN, 12, 12)
	SI.put(att.path_join("k.png"), blue)
	gh.files["Kampagne/attachments/k.png"] = green                     # edited on github.dev
	res = await r.sync(false, gh)
	check(res["ok"], "run ok " + str(res["errors"]))
	eq(_found([r.ws], green).size(), 1, "GitHub's version kept locally next to the picture")
	eq(gh.files.get("Kampagne/attachments/k.png"), blue, "repository has the local version")
	res = await r.sync(false, gh)
	eq([res["pushed"], res["img_sent"], res["img_received"]], [0, 0, 0], "stable")

# ================================================================ 2 lasting problems are retried after the cause changed

func _test_perm_retry_notion() -> void:
	var r = rig()
	var api := {"limit": 2000}
	var att: String = r.ws.path_join("notes/attachments")
	SI.put(att.path_join("gross.png"), SI.noise_png(48, 48))
	r.add("fx000010", "Gross", "Text\n\n![G](attachments/gross.png)\n")
	var res: Dictionary = await r.sync(false, FakeNotionPics.new(api))
	eq((res["img_problems"] as Array).size(), 1, "too large: problem")
	var pid := _page_of(api, "Gross")
	# only touched (same content, new mtime): still the same picture -> no retry
	OS.delay_msec(1100)
	SI.put(att.path_join("gross.png"), SI.noise_png(48, 48))
	var posts := int(api["upload_posts"])
	res = await r.sync(false, FakeNotionPics.new(api))
	eq([res["pushed"], int(api["upload_posts"]) - posts], [0, 0], "touched only: no retry")
	eq((res["img_problems"] as Array).size(), 1, "problem still shown")
	# shrunk by the user (same name): sent in the next run, the stand-in becomes the picture
	OS.delay_msec(1100)
	SI.put(att.path_join("gross.png"), SI.png(Color.RED))
	res = await r.sync(false, FakeNotionPics.new(api))
	check(res["ok"], "run ok " + str(res["errors"]))
	eq(res["img_sent"], 1, "the smaller picture is sent")
	eq((res["img_problems"] as Array).size(), 0, "the stale problem is gone")
	check(str(_kinds(api, pid)).contains("image(file):G") and not str(_kinds(api, pid)).contains("dmc-image"), "picture block instead of the stand-in: " + str(_kinds(api, pid)))
	res = await r.sync(false, FakeNotionPics.new(api))
	eq([res["pushed"], res["img_sent"]], [0, 0], "stable")
	# a lasting problem recorded by the older version (no size): re-checked after a day
	var a := SyncAttach.new(null, r.ws, "", null)
	a.problems["notes/attachments/x.png"] = {"perm": true, "at": int(Time.get_unix_time_from_system()) - 2 * 86400}
	check(not a.blocked("notes/attachments/x.png"), "a lasting problem older than a day is tried again")
	a.problems["notes/attachments/x.png"]["at"] = int(Time.get_unix_time_from_system())
	check(a.blocked("notes/attachments/x.png"), "a fresh one without file info holds")
	a.problems["notes/attachments/x.png"]["limit"] = 2000
	a.limit_now = 5000
	check(not a.blocked("notes/attachments/x.png"), "a raised limit releases it")


func _test_perm_retry_github() -> void:
	var r = rig()
	var gh = FakeGitHub.new()
	var big: String = r.ws.path_join("notes/attachments/riesig.png")
	var data := SI.png(Color.RED)
	data.resize(GitHubProvider.MAX_FILE + 10)
	SI.put(big, data)
	r.add("fx000011", "Bild", "![riesig](attachments/riesig.png)\n")
	var res: Dictionary = await r.sync(false, gh)
	eq((res["img_problems"] as Array).size(), 1, "over 50 MB: problem")
	OS.delay_msec(1100)
	SI.put(big, SI.png(Color.BLUE))
	res = await r.sync(false, gh)
	check(res["ok"], "run ok " + str(res["errors"]))
	eq(gh.files.get("Kampagne/attachments/riesig.png"), SI.png(Color.BLUE), "the shrunk picture is in the repository")
	check(gh.text_of("Kampagne/Notes/Bild.md").contains("](../attachments/riesig.png)"), "the note links it")
	eq((res["img_problems"] as Array).size(), 0, "problem gone")

# ================================================================ 3 Notion: pictures inside tables / list items

func _test_placeable() -> void:
	eq(NotionProvider.placeable("A\n\n![k](x.png)\n\nB", 3, 14), true, "alone in a paragraph")
	var t := "| Ort | Bild |\n| --- | --- |\n| Hafen | ![K](x.png) |\n"
	var s := t.find("![K]")
	eq(NotionProvider.placeable(t, s, s + 11), false, "table cell")
	var l := "- Punkt ![L](y.png) Ende\n"
	eq(NotionProvider.placeable(l, 8, 19), false, "list item")
	var q := "> Zitat\n> ![Q](z.png)\n"
	eq(NotionProvider.placeable(q, q.find("!["), q.find("!") + 12), false, "quote")
	var lazy := "- Punkt\n![L](y.png)\n"
	eq(NotionProvider.placeable(lazy, 8, 19), false, "lazy continuation of a list item")
	var ind := "1. Eins\n   ![L](y.png)\n"
	eq(NotionProvider.placeable(ind, ind.find("!["), ind.find("![") + 11), false, "indented in a list item")
	var inl := "Text ![I](i.png) mehr"
	eq(NotionProvider.placeable(inl, 5, 16), true, "inside a plain paragraph (split into its own block)")


func _test_notion_table_list() -> void:
	var r = rig()
	var api := {}
	var att: String = r.ws.path_join("notes/attachments")
	SI.put(att.path_join("k.png"), SI.png(Color.RED))
	SI.put(att.path_join("l.png"), SI.png(Color.BLUE))
	var table := "| Ort | Bild |\n| --- | --- |\n| Hafen | ![K](attachments/k.png) |\n| Burg | x |"
	var list := "- Punkt eins ![L](attachments/l.png) Ende\n- Punkt zwei"
	r.add("fx000020", "Tabelle", "Einleitung\n\n%s\n\n%s\n" % [table, list])
	var res: Dictionary = await r.sync(false, FakeNotionPics.new(api))
	check(res["ok"], "first run ok " + str(res["errors"]))
	var pid := _page_of(api, "Tabelle")
	var kinds := _kinds(api, pid)
	eq(kinds.size(), 3, "three blocks: text, table, list — nothing split: " + str(kinds))
	check(str(kinds).contains("| Hafen | `dmc-image: ![K](attachments/k.png)` |"), "table row intact with the stand-in in its cell: " + str(kinds))
	check(str(kinds).contains("- Punkt eins `dmc-image: ![L](attachments/l.png)` Ende"), "list item intact: " + str(kinds))
	eq([int(api["upload_posts"]), (res["img_problems"] as Array).size()], [0, 0], "nothing uploaded for pictures that stay stand-ins, no problem")
	# a text edit in Notion: the local table and list come back unchanged
	var p := FakeNotionPics.new(api)
	api["pages"][pid]["blocks"][0]["text"] = "Einleitung (in Notion ergänzt)"
	p.touch(pid)
	res = await r.sync(false, p)
	eq(res["pulled"], 1, "Notion edit pulled")
	var b := body_of(r, "fx000020")
	check(b.contains(table) and b.contains(list) and b.contains("Einleitung (in Notion ergänzt)"), "local table and list intact: " + b)
	for i in 2:
		var p2 := FakeNotionPics.new(api)
		p2.touch(pid)
		res = await r.sync(false, p2)
		eq([res["pushed"], res["pulled"], res["conflicts"], int(api["upload_posts"])], [0, 0, 0, 0], "stable %d" % (i + 1))

# ================================================================ 4 migration of notes synced before wave 9

class OldFolder:
	extends FolderProvider
	func attachment_caps() -> Dictionary:
		return {"kind": ""}                 # the wave-8 provider: text only


class OldNotion:
	extends "res://tests/syncimg_notion_fake.gd"
	func normalize_images(md: String) -> String:
		return md                           # wave 8 kept Notion's signed links as they were
	func attachment_caps() -> Dictionary:
		return {"kind": ""}


func _test_migrate_vault() -> void:
	var r = rig()
	SI.put(r.rpath("attachments/drache.png"), SI.png(Color.ORANGE))
	SI.put(r.rpath("Bilder/wappen.png"), SI.png(Color.PURPLE))
	r.rwrite("Notes/Lore/Drache.md", "# Drache\n\n![Der Drache](../../attachments/drache.png)\n\n![[wappen.png]]\n")
	var res: Dictionary = await r.sync(false, OldFolder.new({"path": r.remote}))
	check(res["ok"], "wave-8 run ok")
	var id: String = r.locals().keys()[0]
	check(body_of(r, id).contains("](../../attachments/drache.png)"), "fixture: the old version copied the vault link")
	check(not FileAccess.file_exists(r.state.path_join(SyncAttach.INDEX_FILE)), "fixture: no picture index")
	res = await r.sync(false, FolderProvider.new({"path": r.remote}))
	check(res["ok"], "first run with pictures ok " + str(res["errors"]))
	eq([res["conflicts"], res["img_received"]], [0, 2], "both vault pictures fetched, no conflict")
	var b := body_of(r, id)
	check(b.contains("![Der Drache](../attachments/drache.png)") and b.contains("![[wappen.png]]"), "local links point at the local files: " + b)
	eq(FileAccess.get_file_as_bytes(r.ws.path_join("notes/attachments/drache.png")), SI.png(Color.ORANGE), "picture imported")
	check(FileAccess.file_exists(r.ws.path_join("notes/attachments/wappen.png")), "embedded picture imported")
	check(r.rtext("Notes/Lore/Drache.md").contains("](../../attachments/drache.png)"), "the vault note is unchanged")
	res = await r.sync(false, FolderProvider.new({"path": r.remote}))
	eq([res["pushed"], res["pulled"], res["conflicts"], res["img_sent"], res["img_received"]], [0, 0, 0, 0, 0], "stable")


func _test_migrate_joplin() -> void:
	var r = rig()
	var api = SI.FakeJoplin.new()
	var rid: String = SI.FakeJoplin.new_id(911, "r")
	api.resources[rid] = {"title": "karte.png", "filename": "karte.png", "file_extension": "png", "bytes": SI.png(Color.GREEN), "updated_time": api.tick()}
	var nid: String = SI.FakeJoplin.new_id(951, "n")
	api.notes[nid] = {"title": "Alt", "body": "Oben\n\n![Karte](:/%s)\n" % rid, "parent_id": "0000000000000000000000000000f000", "updated_time": api.tick()}
	# wave 8: text only
	var old = OldJoplin.new()
	old.folders = api.folders
	old.notes = api.notes
	old.resources = api.resources
	old.clock = api.clock
	var res: Dictionary = await r.sync(false, old)
	check(res["ok"], "wave-8 run ok")
	var id: String = r.locals().keys()[0]
	check(body_of(r, id).contains("](:/%s)" % rid), "fixture: the resource link was copied")
	var p = _next_joplin(old)
	res = await r.sync(false, p)
	check(res["ok"], "first run with pictures ok " + str(res["errors"]))
	eq([res["conflicts"], res["img_received"], res["pushed"]], [0, 1, 0], "resource fetched, nothing sent, no conflict")
	check(body_of(r, id).contains("![Karte](attachments/karte.png)"), "local link: " + body_of(r, id))
	var p2 = _next_joplin(p)
	res = await r.sync(false, p2)
	eq([res["pushed"], res["pulled"], p2.posts, p2.file_gets], [0, 0, 0, 0], "stable")


class OldJoplin:
	extends "res://tests/syncimg_test.gd".FakeJoplin
	func attachment_caps() -> Dictionary:
		return {"kind": ""}


func _test_migrate_notion() -> void:
	# (a) a wave-8 note edited locally after the update; (b) an untouched one
	var r = rig()
	var api := {}
	var p0 := FakeNotionPics.new(api)
	var pid := p0.add_page("Alt", "Oben")
	p0.add_hosted(pid, "karte.png", SI.png(Color.RED), "Karte")
	var pid2 := p0.add_page("Ruhig", "Text")
	p0.add_hosted(pid2, "ruhig.png", SI.png(Color.CYAN), "Ruhig")
	var res: Dictionary = await r.sync(false, OldNotion.new(api))
	check(res["ok"], "wave-8 run ok")
	var ids := {}
	for k in r.locals():
		ids[str(r.locals()[k]["title"])] = k
	var a := str(ids.get("Alt", ""))
	var b := str(ids.get("Ruhig", ""))
	check(body_of(r, a).contains("X-Amz-Signature"), "fixture: the signed link was copied into the local note")
	Store.write_text(r.local_path(a), r.local_text(a).replace("Oben", "Oben lokal geändert"))
	res = await r.sync(false, FakeNotionPics.new(api))
	check(res["ok"], "first run with pictures ok " + str(res["errors"]))
	eq([res["conflicts"], res["img_received"]], [0, 2], "both pictures fetched, no conflict")
	check(body_of(r, a).contains("![Karte](attachments/karte.png)") and not body_of(r, a).contains("X-Amz"), "edited note: local picture: " + body_of(r, a))
	check(body_of(r, b).contains("![Ruhig](attachments/ruhig.png)"), "untouched note: local picture: " + body_of(r, b))
	var ka := _kinds(api, pid)
	check(str(ka).contains("Oben lokal geändert") and str(ka).contains("image(file):Karte") and not str(ka).contains("EXTERNAL"), "the edit reached Notion, the picture stays Notion's file: " + str(ka))
	for i in 2:
		var p := FakeNotionPics.new(api)
		p.touch(pid)
		p.touch(pid2)
		res = await r.sync(false, p)
		eq([res["pushed"], res["pulled"], res["conflicts"], res["img_received"]], [0, 0, 0, 0], "stable %d" % (i + 1))
	# the same with a Notion that would turn a re-sent signed link into an external picture: the upload replaces it
	var r2 = rig()
	var api2 := {}
	var q0 := FakeNotionPics.new(api2)
	var qid := q0.add_page("Streng", "Oben")
	q0.add_hosted(qid, "s.png", SI.png(Color.ORANGE), "S")
	await r2.sync(false, OldNotion.new(api2))
	var sid: String = r2.locals().keys()[0]
	api2["recognise"] = false
	Store.write_text(r2.local_path(sid), r2.local_text(sid).replace("Oben", "Oben neu"))
	res = await r2.sync(false, FakeNotionPics.new(api2))
	check(res["ok"], "strict Notion run ok " + str(res["errors"]))
	var ks := _kinds(api2, qid)
	check(str(ks).contains("image(file):S") and not str(ks).contains("EXTERNAL"), "never an external picture with an expiring link: " + str(ks))

# ================================================================ 5 Joplin <img> tags

func _test_joplin_html() -> void:
	var r = rig()
	var api = SI.FakeJoplin.new()
	var rid: String = SI.FakeJoplin.new_id(901, "r")
	api.resources[rid] = {"title": "foto.png", "filename": "foto.png", "file_extension": "png", "bytes": SI.png(Color.GREEN), "updated_time": api.tick()}
	var nid: String = SI.FakeJoplin.new_id(950, "n")
	var tag := "<img src=\":/%s\" alt=\"Foto\" width=\"321\" height=\"200\" class=\"jop-noMdConv\">" % rid
	api.notes[nid] = {"title": "Html", "body": "Vorher\n\n%s\n\nNachher" % tag, "parent_id": "0000000000000000000000000000f000", "updated_time": api.tick()}
	var res: Dictionary = await r.sync(false, api)
	check(res["ok"], "run ok " + str(res["errors"]))
	eq(res["img_received"], 1, "resized picture fetched")
	var id: String = r.locals().keys()[0]
	check(body_of(r, id).contains("![Foto|321x200](attachments/foto.png)"), "shown in the app with its size: " + body_of(r, id))
	eq(FileAccess.get_file_as_bytes(r.ws.path_join("notes/attachments/foto.png")), SI.png(Color.GREEN), "bytes intact")
	var p2 = _next_joplin(api)
	res = await r.sync(false, p2)
	eq([res["pushed"], res["pulled"], p2.posts, p2.file_gets], [0, 0, 0, 0], "stable")
	# a text edit in the app: Joplin keeps its own tag (class, size) unchanged
	Store.write_text(r.local_path(id), r.local_text(id).replace("Nachher", "Nachher lokal"))
	var p3 = _next_joplin(p2)
	res = await r.sync(false, p3)
	eq(res["pushed"], 1, "edit sent")
	check(str(p3.notes[nid]["body"]).contains(tag) and str(p3.notes[nid]["body"]).contains("Nachher lokal"), "original tag kept: " + str(p3.notes[nid]["body"]))
	# the size changed in the app: a tag with the new size (still a resource link)
	Store.write_text(r.local_path(id), r.local_text(id).replace("|321x200]", "|400]"))
	var p4 = _next_joplin(p3)
	res = await r.sync(false, p4)
	check(str(p4.notes[nid]["body"]).contains("<img src=\":/%s\" alt=\"Foto\" width=\"400\" class=\"jop-noMdConv\">" % rid), "new size in the tag: " + str(p4.notes[nid]["body"]))
	var p5 = _next_joplin(p4)
	res = await r.sync(false, p5)
	eq([res["pushed"], res["pulled"], p5.posts], [0, 0, 0], "stable after the size change")
	# path targets: an <img> tag in a vault note
	var r2 = rig()
	SI.put(r2.rpath("Bilder/turm.png"), SI.png(Color.BLUE))
	r2.rwrite("Notes/Turm.md", "# Turm\n\n<img src=\"../Bilder/turm.png\" width=\"250\">\n")
	res = await r2.sync(false, FolderProvider.new({"path": r2.remote}))
	var id2: String = r2.locals().keys()[0]
	check(body_of(r2, id2).contains("![|250](attachments/turm.png)"), "vault <img> imported with its size: " + body_of(r2, id2))
	res = await r2.sync(false, FolderProvider.new({"path": r2.remote}))
	eq([res["pushed"], res["pulled"]], [0, 0], "vault <img>: stable")
	check(r2.rtext("Notes/Turm.md").contains("<img src=\"../Bilder/turm.png\" width=\"250\">"), "vault tag untouched")
	# static: tags in code are no pictures
	eq(SyncAttach.html_refs("`<img src=\"a.png\">`\n\n```\n<img src=\"b.png\">\n```\n<img src='c.png' alt=\"C &amp; D\">").size(), 1, "only the tag outside code")
	var hr := SyncAttach.html_refs("x <img src='c.png' alt=\"C &amp; D\" width=12>")
	check(hr.size() == 1 and str(hr[0]["target"]) == "c.png" and str(hr[0]["alt"]) == "C & D" and int(hr[0]["width"]) == 12, "attributes parsed: " + str(hr))

# ================================================================ 6 Notion: failed replacement of an external copy

func _test_notion_failed_replacement() -> void:
	var r = rig()
	var api := {}
	var att: String = r.ws.path_join("notes/attachments")
	SI.put(att.path_join("s.png"), SI.png(Color.ORANGE))
	var path: String = r.add("fx000060", "Strikt", "Oben\n\n![S](attachments/s.png)\n")
	await r.sync(false, FakeNotionPics.new(api))
	var pid := _page_of(api, "Strikt")
	# Notion keeps re-sent signed links as external pictures and every append fails now
	api["recognise"] = false
	var fp := FailAppend.new(api)
	api["fail_append"] = 99
	Store.write_text(path, r.local_text("fx000060").replace("Oben", "Oben geändert"))
	var res: Dictionary = await r.sync(false, fp)
	eq(res["pushed"], 1, "text sent")
	var probs: Array = res["img_problems"]
	check(probs.size() == 1 and str(probs[0]["title"]) == "Strikt" and str(probs[0]["name"]) == "s.png", "problem names note and picture: " + str(probs))
	check(bool(r.state_notes().get("fx000060", {}).get("att_push", false)), "the note is sent again next run")
	check(str(_kinds(api, pid)).contains("EXTERNAL"), "fixture: the external copy is still there")
	api["fail_append"] = 0
	var p2 := FailAppend.new(api)
	p2.touch(pid)
	res = await r.sync(false, p2)
	check(res["ok"], "retry ok " + str(res["errors"]))
	var k := str(_kinds(api, pid))
	check(k.contains("image(file):S") and not k.contains("EXTERNAL"), "replaced by Notion's own file: " + k)
	eq((res["img_problems"] as Array).size(), 0, "problem gone")
	check(not bool(r.state_notes().get("fx000060", {}).get("att_push", false)), "no further retry")


class FailAppend:
	extends "res://tests/syncimg_notion_fake.gd"
	func _blocks(id: String, children: bool, method: int, body: Variant) -> Dictionary:
		if children and method == HTTPClient.METHOD_PATCH and int(api.get("fail_append", 0)) > 0:
			api["fail_append"] = int(api["fail_append"]) - 1
			return _err(500, "internal_server_error", "boom")
		return super(id, children, method, body)

# ================================================================ 7 Notion: upload once, attach many times

func _test_notion_reuse() -> void:
	var r = rig()
	var api := {}
	var att: String = r.ws.path_join("notes/attachments")
	SI.put(att.path_join("a.png"), SI.png(Color.RED))
	SI.put(att.path_join("b.png"), SI.png(Color.BLUE))
	var path: String = r.add("fx000070", "Zwei", "Text 0\n\n![A](attachments/a.png)\n\n![B](attachments/b.png)\n")
	r.add("fx000071", "Auch A", "![A](attachments/a.png)\n")
	var res: Dictionary = await r.sync(false, FakeNotionPics.new(api))
	check(res["ok"], "first run ok")
	eq(int(api["upload_posts"]), 2, "the picture two pages show is uploaded once (re-attached)")
	eq(res["img_sent"], 2, "two pictures counted")
	check(FileAccess.file_exists(r.state.path_join(NotionProvider.UPLOADS_FILE)), "upload ids kept in the target's state")
	# a Notion that turns re-sent signed links into external pictures: text edits re-attach, never re-upload
	api["recognise"] = false
	var pid := _page_of(api, "Zwei")
	for i in 3:
		var before := int(api["upload_posts"])
		Store.write_text(path, r.local_text("fx000070").replace("Text %d" % i, "Text %d" % (i + 1)))
		res = await r.sync(false, FakeNotionPics.new(api))
		eq([res["pushed"], int(api["upload_posts"]) - before, res["img_sent"]], [1, 0, 0], "edit %d: re-attached, nothing uploaded or counted" % (i + 1))
		check(not str(_kinds(api, pid)).contains("EXTERNAL"), "edit %d: no external picture: %s" % [i + 1, str(_kinds(api, pid))])
	# a kept upload Notion no longer accepts: forgotten and uploaded once more, counted
	for uid in api["uploads"]:
		api["uploads"][uid]["status"] = "expired"
	var before2 := int(api["upload_posts"])
	Store.write_text(path, r.local_text("fx000070").replace("Text 3", "Text 4"))
	res = await r.sync(false, FakeNotionPics.new(api))
	check(res["ok"], "run ok " + str(res["errors"]))
	eq(int(api["upload_posts"]) - before2, 2, "both pictures uploaded once more")
	eq(res["img_sent"], 2, "re-uploads are counted")
	check(int(res["img_bytes"]) >= SI.png(Color.RED).size() + SI.png(Color.BLUE).size(), "and their bytes")
	check(not str(_kinds(api, pid)).contains("EXTERNAL"), "pictures are Notion's files")
	api["recognise"] = true

# ================================================================ 8 off the main thread

func _test_off_main() -> void:
	var main := OS.get_thread_caller_id()
	var seen := {}
	var r: Variant = await SyncAttach.off_main(func() -> int:
		seen["id"] = OS.get_thread_caller_id()
		return 41 + 1)
	eq(r, 42, "result handed back")
	check(int(seen.get("id", main)) != main, "ran on a worker thread")
	var data := PackedByteArray()
	data.resize(3 * 1024 * 1024)
	var h: Dictionary = await SyncAttach.off_main(func() -> Dictionary: return {"sha": GitHubProvider.blob_sha(data), "b64": GitHubProvider._b64(data).length()})
	eq(h["sha"], GitHubProvider.blob_sha(data), "same hash as on the main thread")
	check(int(h["b64"]) > data.size(), "base64 built")
	# the providers' heavy calls go through it (source check: no hashing / base64 / multipart on the coroutine path)
	var gh := FileAccess.get_file_as_string("res://sync/github_provider.gd")
	check(gh.contains("SyncAttach.off_main(func() -> String: return blob_sha(bytes))") and gh.contains("off_main(func() -> String: return _b64(data))"), "GitHub: blob SHA + base64 off the main thread")
	var no := FileAccess.get_file_as_string("res://sync/notion_provider.gd")
	check(no.contains("off_main(func() -> Dictionary: return SyncHttp.multipart(fields))"), "Notion: multipart off the main thread")
	var jo := FileAccess.get_file_as_string("res://sync/joplin_provider.gd")
	check(jo.contains("off_main(func() -> Dictionary: return SyncHttp.multipart(parts))"), "Joplin: multipart off the main thread")
	var sa := FileAccess.get_file_as_string("res://sync/sync_attach.gd")
	check(sa.contains("await off_main(func() -> Dictionary: return read_hashed(abs))"), "SyncAttach: upload read + hash off the main thread")
