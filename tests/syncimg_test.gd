extends Node
## Wave 9 (syncimg): pictures in notes for every sync target.
##   cloud folder / Obsidian: upload, unchanged skip, vault pictures elsewhere (relative + ![[embed]]), campaign layout,
##   local rename = remote move, local change = re-send, remote change = re-fetch, delete keeps pictures, diff3 merge
##   with pictures on both sides, real conflict, old-format state (wave 8) without picture index, oversized picture
##   tools/godot.sh -s res://tools/test.gd -- res://tests/syncimg_test.gd

const ST := preload("res://tests/sync_test.gd")

const FakeGitHub := preload("res://tests/syncimg_github_fake.gd")
const FakeNotionPics := preload("res://tests/syncimg_notion_fake.gd")
const DAV_USER := "gm"
const DAV_PASS := "Geheim 1"

var failures := 0
var _tmp := ""
var _seq := 0
var _dav_port := 0                  # > 0: the path flows run against the local WebDAV fixture server
var _dav_root := ""
var _label := "folder"
var _pids: Array[int] = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: [%s] %s" % [_label, msg])


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: [%s] %s — got %s, expected %s" % [_label, msg, JSON.stringify(a).substr(0, 600), JSON.stringify(b).substr(0, 600)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-syncimg-%d" % (randi() % 100000000))
	_test_static()
	_test_status()
	await _test_folder_upload()
	await _test_folder_vault_pictures()
	await _test_folder_campaign()
	await _test_folder_rename_change_delete()
	await _test_folder_remote_change()
	await _test_folder_merge_conflict()
	await _test_folder_old_state()
	# the same flows against a real (local) WebDAV server
	var port := 21000 + randi() % 20000
	_dav_root = _tmp.path_join("dav")
	if not _start_server(port, _dav_root, []):
		check(false, "the local WebDAV test server could not be started (python3 missing?)")
	else:
		_dav_port = port
		_label = "webdav"
		await _test_folder_upload()
		await _test_folder_vault_pictures()
		await _test_folder_campaign()
		await _test_folder_rename_change_delete()
		await _test_folder_remote_change()
		await _test_folder_merge_conflict()
		await _test_webdav_requests()
		print("syncimg: WebDAV flows done against the fixture server (%d dirs)" % DirAccess.get_directories_at(_dav_root).size())
		_dav_port = 0
		_label = "folder"
	await _test_github()
	await _test_joplin()
	_test_notion_static()
	await _test_notion()
	for pid in _pids:
		OS.kill(pid)
	OS.execute("rm", ["-rf", _tmp])
	print("syncimg_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ helpers

## A picture that does not compress (random pixels): about w*h*4 bytes.
static func noise_png(w: int, h: int, seed_v: int = 1) -> PackedByteArray:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			img.set_pixel(x, y, Color(rng.randf(), rng.randf(), rng.randf(), 1.0))
	return img.save_png_to_buffer()


static func png(c: Color, w: int = 8, h: int = 6) -> PackedByteArray:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return img.save_png_to_buffer()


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


## One sync run with the provider of the current flow (cloud folder or WebDAV).
func _s(r: RefCounted) -> Dictionary:
	var res: Dictionary = await r.sync(false, _provider(r))
	if not res.get("ok", false):
		print("  [%s] errors: %s" % [_label, str(res.get("errors", []))])
	return res


func _provider(r: RefCounted) -> SyncProvider:
	if _dav_port > 0:
		return WebDavProvider.new({"url": "http://127.0.0.1:%d/dav/%s" % [_dav_port, str(r.remote).get_file()], "user": DAV_USER, "token": DAV_PASS})
	return FolderProvider.new({"path": r.remote})


func _start_server(port: int, root: String, flags: Array) -> bool:
	Store.ensure_dir(root)
	var script := ProjectSettings.globalize_path("res://tests/fixtures/notesync_webdav_server.py")
	var args := [script, str(port), root, DAV_USER, DAV_PASS]
	args.append_array(flags)
	var pid := OS.create_process("/usr/bin/python3", args)
	if pid <= 0:
		return false
	_pids.append(pid)
	var c := WebDavClient.new("http://127.0.0.1:%d/dav/" % port, DAV_USER, DAV_PASS)
	c.timeout_ms = 500
	for i in 60:
		var r := c.request("PROPFIND", "/dav/", {"Depth": "0"})
		if int(r["code"]) == 207:
			c.close()
			return true
		OS.delay_msec(100)
	return false


static func put(path: String, bytes: PackedByteArray) -> void:
	Store.ensure_dir(path.get_base_dir())
	Store.write_bytes(path, bytes)


static func body(text: String) -> String:
	return str(SyncEngine.parse_note(text)["body"]).strip_edges()


func _index(r: RefCounted) -> Dictionary:
	var d: Variant = Store.read_json(r.state.path_join(SyncAttach.INDEX_FILE), {})
	return d if d is Dictionary else {}

# ================================================================ pure

func _test_static() -> void:
	var a := SyncAttach.new(null, "/ws", "", SyncLayout.new(ST.CAMPAIGNS))
	eq(a.local_root("/ws/notes/Orte/x.md"), "/ws/notes", "global notes root")
	eq(a.local_root("/ws/campaigns/c1/notes/x.md"), "/ws/campaigns/c1/notes", "campaign notes root")
	eq(a.remote_base("/ws/notes"), "attachments", "remote attachment folder of global notes")
	eq(a.remote_base("/ws/campaigns/c1/notes"), "Drachenküste/attachments", "remote attachment folder of a campaign")
	eq(a.remote_path_for("/ws/campaigns/c1/notes/attachments/sub/k.png", "/ws/campaigns/c1/notes"), "Drachenküste/attachments/sub/k.png", "same sub-path")
	eq(a.remote_path_for("/ws/notes/Orte/k.png", "/ws/notes"), "attachments/k.png", "picture outside attachments/: file name")
	# import keeps names, reuses identical content, adds the hash for another file of that name
	var dir := _tmp.path_join("imp")
	var p1 := png(Color.RED)
	var r1 := SyncAttach.import_bytes(dir, p1, "Karte%20eins.png")
	check(r1["ok"] and str(r1["path"]).get_file() == "Karte eins.png", "import keeps the decoded name: " + str(r1))
	var r2 := SyncAttach.import_bytes(dir, p1, "anders.png")
	check(r2["reused"] and r2["path"] == r1["path"], "identical content reused")
	var r3 := SyncAttach.import_bytes(dir, png(Color.BLUE), "Karte eins.png")
	check(r3["ok"] and str(r3["path"]).get_file().begins_with("Karte eins-") and r3["path"] != r1["path"], "other content, same name -> hash suffix: " + str(r3))
	var r4 := SyncAttach.import_bytes(dir, "kein bild".to_utf8_buffer(), "x.png")
	check(not r4["ok"], "non-picture bytes refused")

func _test_status() -> void:
	eq(NotesSync.summarize({"ok": true, "pushed": 1, "img_sent": 2, "img_received": 1, "img_problems": [{"title": "A", "name": "b.png", "error": "x"}], "errors": []}),
		"1 sent, 2 pictures sent, 1 picture received, 1 picture not synced", "summary counts pictures")
	eq(NotesSync.summarize({"ok": true, "errors": []}), "Everything up to date", "no pictures: summary unchanged")
	var f := SyncPanel.picture_problems([{"title": "Burg", "name": "panorama.png", "error": "too large"}])
	var texts := PackedStringArray()
	for l in f.find_children("*", "Label", true, false):
		texts.append((l as Label).text)
	var head: Button = f.get_meta("header")
	check(head.text == I18n.t("%d picture not synced") % 1, "fold title: " + head.text)
	check("\n".join(texts).contains("Burg · panorama.png") and "\n".join(texts).contains("too large"), "fold lists note, picture, reason: " + str(texts))
	check(not (f.get_meta("collapsible") as Collapsible).is_expanded(), "fold starts closed")
	f.free()


# ================================================================ cloud folder

func _test_folder_upload() -> void:
	var r = rig()
	var att: String = r.ws.path_join("notes/attachments")
	put(att.path_join("karte-1a2b3c4d5e.png"), png(Color.RED))
	put(att.path_join("wappen.png"), png(Color.GREEN))
	r.add_in("Orte", "img00001", "Hafen", "Die Karte:\n\n![Hafen|300](../attachments/karte-1a2b3c4d5e.png)\n\nUnd ![[wappen.png]] im Text.\n")
	r.add("img00002", "Ohne", "Nur Text.\n")
	var res: Dictionary = await _s(r)
	check(res["ok"], "first sync ok: " + str(res["errors"]))
	eq(res["img_sent"], 2, "two pictures sent")
	var rt: String = r.rtext("Notes/Orte/Hafen.md")
	check(rt.contains("![Hafen|300](../../attachments/karte-1a2b3c4d5e.png)"), "remote link relative to the remote note: " + rt)
	check(rt.contains("![[wappen.png]]"), "embed stays an embed: " + rt)
	eq(FileAccess.get_file_as_bytes(r.rpath("attachments/karte-1a2b3c4d5e.png")), png(Color.RED), "picture copied into the vault's attachments/")
	check(FileAccess.file_exists(r.rpath("attachments/wappen.png")), "embedded picture copied too")
	check(r.local_text("img00001").contains("](../attachments/karte-1a2b3c4d5e.png)"), "local link unchanged")
	var idx := _index(r)
	eq((idx.get("files", {}) as Dictionary).size(), 2, "index has both pictures")
	var mt := FileAccess.get_modified_time(r.rpath("attachments/karte-1a2b3c4d5e.png"))
	# second run: nothing transferred
	res = await _s(r)
	eq([res["pushed"], res["pulled"], res["img_sent"], res["img_received"], res["img_bytes"]], [0, 0, 0, 0, 0], "second sync transfers nothing")
	eq(FileAccess.get_modified_time(r.rpath("attachments/karte-1a2b3c4d5e.png")), mt, "picture not written again")
	# only pictures: a link to another file type is never copied
	var other: String = r.ws.path_join("notes/attachments/geheim.pdf")
	put(other, "%PDF-1.4".to_utf8_buffer())
	r.add("img00003", "Pdf", "![doc](attachments/geheim.pdf)\n")
	res = await _s(r)
	check(not FileAccess.file_exists(r.rpath("attachments/geheim.pdf")), "non-picture file never synced")
	check(r.rtext("Notes/Pdf.md").contains("](attachments/geheim.pdf)"), "its link stays as written")
	res = await _s(r)
	eq([res["pushed"], res["pulled"], res["img_sent"]], [0, 0, 0], "stable with a non-picture link")


func _test_folder_vault_pictures() -> void:
	var r = rig()
	# an Obsidian user keeps pictures in other folders and links relatively / embeds by name
	put(r.rpath("Bilder/drache.png"), png(Color.ORANGE))
	put(r.rpath("Sonstiges/Tief/wappen.png"), png(Color.PURPLE))
	r.rwrite("Notes/Lore/Drache.md", "# Drache\n\n![Der Drache](../../Bilder/drache.png)\n\n![[wappen.png|200]]\n\n![web](https://example.com/x.png)\n")
	var res: Dictionary = await _s(r)
	check(res["ok"], "vault sync ok: " + str(res["errors"]))
	eq(res["img_received"], 2, "two pictures fetched")
	var ids: Array = r.locals().keys()
	eq(ids.size(), 1, "note adopted")
	var text: String = r.local_text(ids[0])
	check(text.contains("![Der Drache](../attachments/drache.png)"), "relative link re-pointed to the local attachments/: " + text)
	check(text.contains("![[wappen.png|200]]"), "embed kept as it was (same name): " + text)
	check(text.contains("![web](https://example.com/x.png)"), "web picture stays a link")
	eq(FileAccess.get_file_as_bytes(r.ws.path_join("notes/attachments/drache.png")), png(Color.ORANGE), "picture imported locally")
	check(FileAccess.file_exists(r.ws.path_join("notes/attachments/wappen.png")), "embedded picture imported locally")
	var rt: String = r.rtext("Notes/Lore/Drache.md")
	check(rt.contains("](../../Bilder/drache.png)") and rt.contains("![[wappen.png|200]]"), "vault links untouched by the write-back: " + rt)
	check(not FileAccess.file_exists(r.rpath("attachments/drache.png")), "picture not duplicated into the vault")
	res = await _s(r)
	eq([res["pushed"], res["pulled"], res["img_sent"], res["img_received"]], [0, 0, 0, 0], "stable afterwards")


func _test_folder_campaign() -> void:
	var r = rig()
	put(r.ws.path_join("campaigns/c1/notes/attachments/karte.png"), png(Color.CYAN))
	r.add("img00010", "Gruft", "![Karte](attachments/karte.png)\n", {"campaign": "c1", "session": "s3"})
	var res: Dictionary = await _s(r)
	check(res["ok"], "campaign sync ok: " + str(res["errors"]))
	var rt: String = r.rtext("Drachenküste/Sessions/S03 - Die Gruft/Gruft.md")
	check(rt.contains("![Karte](../../attachments/karte.png)"), "session note links to <Campaign>/attachments: " + rt)
	check(FileAccess.file_exists(r.rpath("Drachenküste/attachments/karte.png")), "picture in the campaign's attachments/")
	# a picture added on the phone next to the campaign's pictures
	put(r.rpath("Drachenküste/attachments/neu.png"), png(Color.YELLOW))
	r.rwrite("Drachenküste/Sessions/S03 - Die Gruft/Gruft.md", rt.replace("![Karte]", "![Neu](../../attachments/neu.png)\n\n![Karte]"))
	res = await _s(r)
	eq(res["img_received"], 1, "new remote picture fetched")
	check(r.local_text("img00010").contains("![Neu](attachments/neu.png)"), "into the campaign's local attachments/: " + r.local_text("img00010"))
	check(FileAccess.file_exists(r.ws.path_join("campaigns/c1/notes/attachments/neu.png")), "file there")
	res = await _s(r)
	eq([res["pushed"], res["pulled"], res["img_sent"], res["img_received"]], [0, 0, 0, 0], "stable")


func _test_folder_rename_change_delete() -> void:
	var r = rig()
	var att: String = r.ws.path_join("notes/attachments")
	put(att.path_join("alt.png"), png(Color.RED))
	var path: String = r.add("img00020", "Bild", "![a](attachments/alt.png)\n")
	await _s(r)
	# local rename (the notes view rewrites the link)
	DirAccess.rename_absolute(att.path_join("alt.png"), att.path_join("neu.png"))
	Store.write_text(path, r.local_text("img00020").replace("attachments/alt.png", "attachments/neu.png"))
	var res: Dictionary = await _s(r)
	eq(res["img_sent"], 0, "renamed picture not sent again")
	check(FileAccess.file_exists(r.rpath("attachments/neu.png")) and not FileAccess.file_exists(r.rpath("attachments/alt.png")), "renamed in the target")
	check(r.rtext("Notes/Bild.md").contains("](../attachments/neu.png)"), "remote link follows")
	# changed in place locally -> sent again to the same place
	put(att.path_join("neu.png"), png(Color.BLUE, 10, 10))
	res = await _s(r)
	eq(res["img_sent"], 1, "changed picture sent again")
	eq(FileAccess.get_file_as_bytes(r.rpath("attachments/neu.png")), png(Color.BLUE, 10, 10), "target has the new content")
	res = await _s(r)
	eq([res["pushed"], res["img_sent"]], [0, 0], "stable after the change")
	# deleting the note keeps the pictures on both sides
	DirAccess.remove_absolute(path)
	res = await _s(r)
	eq(res["deleted"], 1, "note deleted in the target")
	check(FileAccess.file_exists(r.rpath("attachments/neu.png")), "remote picture kept")
	check(FileAccess.file_exists(att.path_join("neu.png")), "local picture kept")


func _test_folder_remote_change() -> void:
	var r = rig()
	var att: String = r.ws.path_join("notes/attachments")
	put(att.path_join("k.png"), png(Color.RED))
	r.add("img00030", "Karte", "![k](attachments/k.png)\n")
	await _s(r)
	OS.delay_msec(1100)
	put(r.rpath("attachments/k.png"), png(Color.GREEN, 12, 12))      # edited on the phone, link unchanged
	var res: Dictionary = await _s(r)
	eq(FileAccess.get_file_as_bytes(att.path_join("k.png")), png(Color.GREEN, 12, 12), "local picture follows the target")
	eq(res["img_received"], 1, "one picture fetched")
	res = await _s(r)
	eq([res["pushed"], res["pulled"], res["img_sent"], res["img_received"]], [0, 0, 0, 0], "stable")


func _test_folder_merge_conflict() -> void:
	var r = rig()
	var att: String = r.ws.path_join("notes/attachments")
	put(att.path_join("a.png"), png(Color.RED))
	var path: String = r.add("img00040", "Merge", "Zeile 1\n\nZeile 2\n\nZeile 3\n\nZeile 4\n")
	await _s(r)
	# local: picture A at the top; remote: picture B at the bottom
	Store.write_text(path, r.local_text("img00040").replace("Zeile 1", "![A](attachments/a.png)\n\nZeile 1"))
	put(r.rpath("attachments/b.png"), png(Color.BLUE))
	r.rwrite("Notes/Merge.md", r.rtext("Notes/Merge.md").replace("Zeile 4", "Zeile 4\n\n![B](../attachments/b.png)"))
	var res: Dictionary = await _s(r)
	eq([res["merged"], res["conflicts"]], [1, 0], "merged automatically")
	var lt: String = r.local_text("img00040")
	check(lt.contains("![A](attachments/a.png)") and lt.contains("![B](attachments/b.png)"), "both pictures in the local note: " + lt)
	check(FileAccess.file_exists(att.path_join("b.png")), "remote picture fetched")
	var rt: String = r.rtext("Notes/Merge.md")
	check(rt.contains("![A](../attachments/a.png)") and rt.contains("![B](../attachments/b.png)"), "both in the target: " + rt)
	check(FileAccess.file_exists(r.rpath("attachments/a.png")), "local picture sent")
	res = await _s(r)
	eq([res["pushed"], res["pulled"], res["conflicts"], res["img_sent"], res["img_received"]], [0, 0, 0, 0, 0], "stable after the merge")
	# the same line changed on both sides with different pictures -> conflict, nothing lost
	put(att.path_join("c.png"), png(Color.WHITE))
	put(r.rpath("attachments/d.png"), png(Color.BLACK))
	Store.write_text(path, r.local_text("img00040").replace("Zeile 2", "Zeile 2 ![C](attachments/c.png)"))
	r.rwrite("Notes/Merge.md", r.rtext("Notes/Merge.md").replace("Zeile 2", "Zeile 2 ![D](../attachments/d.png)"))
	res = await _s(r)
	eq(res["conflicts"], 1, "real conflict recorded")
	check(r.local_text("img00040").contains("![C](attachments/c.png)"), "local version kept")
	check(r.rtext("Notes/Merge.md").contains("![D](../attachments/d.png)"), "remote version kept")
	check(FileAccess.file_exists(att.path_join("c.png")) and FileAccess.file_exists(r.rpath("attachments/d.png")), "both pictures still there")


## A target synced by wave 8 (state without picture index): notes with pictures must not cause conflicts, duplicates
## or mass transfers beyond sending the missing pictures once.
func _test_folder_old_state() -> void:
	var r = rig()
	var att: String = r.ws.path_join("notes/attachments")
	put(att.path_join("k.png"), png(Color.RED))
	r.add("img00050", "Alt", "![k](attachments/k.png)\n")
	# wave-8 run: a provider without picture support (text only)
	var res: Dictionary = await r.sync(false, OldFolder.new({"path": r.remote}))
	check(res["ok"], "old-style sync ok")
	check(r.rtext("Notes/Alt.md").contains("](attachments/k.png)"), "old version wrote the local link as it was")
	check(not FileAccess.file_exists(r.state.path_join(SyncAttach.INDEX_FILE)), "no picture index yet")
	# now with picture support
	res = await _s(r)
	check(res["ok"], "first sync with pictures ok: " + str(res["errors"]))
	eq(res["conflicts"], 0, "no conflict after the update")
	eq(res["img_sent"], 1, "the picture is sent once")
	check(r.rtext("Notes/Alt.md").contains("](../attachments/k.png)"), "remote link now points at the copied picture")
	res = await _s(r)
	eq([res["pushed"], res["pulled"], res["conflicts"], res["img_sent"]], [0, 0, 0, 0], "stable")


# ================================================================ WebDAV request counts

func _test_webdav_requests() -> void:
	var r = rig()
	put(r.ws.path_join("notes/attachments/k.png"), png(Color.RED, 16, 16))
	r.add("img00060", "Dav", "![k](attachments/k.png)\n")
	var p1: WebDavProvider = _provider(r)
	var res: Dictionary = await r.sync(false, p1)
	check(res["ok"], "first run ok " + str(res["errors"]))
	eq(int(p1.client.stats.get("PUT", 0)), 2, "one PUT for the note, one for the picture: " + str(p1.client.stats))
	var p2: WebDavProvider = _provider(r)
	res = await r.sync(false, p2)
	eq([int(p2.client.stats.get("PUT", 0)), int(p2.client.stats.get("GET", 0))], [0, 0], "second run: no PUT, no GET: " + str(p2.client.stats))
	eq(res["img_bytes"], 0, "second run: 0 picture bytes")

# ================================================================ GitHub

func _test_github() -> void:
	_label = "github"
	var r = rig()
	var gh = FakeGitHub.new()
	var big: String = r.ws.path_join("notes/attachments/riesig.png")
	put(r.ws.path_join("notes/attachments/k.png"), png(Color.RED))
	var path: String = r.add("img00070", "Bild", "![k](attachments/k.png)\n")
	var res: Dictionary = await r.sync(false, gh)
	check(res["ok"], "first run ok " + str(res["errors"]))
	eq(gh.files.get("Kampagne/attachments/k.png"), png(Color.RED), "picture committed as a binary blob")
	check(gh.text_of("Kampagne/Notes/Bild.md").contains("![k](../attachments/k.png)"), "note links the committed picture: " + gh.text_of("Kampagne/Notes/Bild.md"))
	eq(gh.our_commits, 1, "note + picture in ONE commit")
	check(gh.messages.size() > 0 and str(gh.messages[-1]).contains("add picture k.png"), "honest commit message: " + str(gh.messages))
	var posts: int = gh.blob_posts
	res = await r.sync(false, gh)
	eq([res["pushed"], res["img_sent"], gh.blob_posts - posts, gh.our_commits], [0, 0, 0, 1], "second run: nothing sent, no commit")
	# a picture added on github.dev
	gh.files["Kampagne/attachments/neu.png"] = png(Color.GREEN)
	gh.set_text("Kampagne/Notes/Bild.md", gh.text_of("Kampagne/Notes/Bild.md").replace("![k]", "![neu](../attachments/neu.png)\n\n![k]"))
	res = await r.sync(false, gh)
	eq(res["img_received"], 1, "picture fetched from GitHub")
	eq(FileAccess.get_file_as_bytes(r.ws.path_join("notes/attachments/neu.png")), png(Color.GREEN), "binary intact")
	var reads: int = gh.blob_reads
	res = await r.sync(false, gh)
	eq([res["pushed"], res["pulled"], gh.blob_reads - reads], [0, 0, 0], "stable, nothing read")
	# local rename -> moved in the commit, not uploaded again
	posts = gh.blob_posts
	var att: String = r.ws.path_join("notes/attachments")
	DirAccess.rename_absolute(att.path_join("k.png"), att.path_join("karte.png"))
	Store.write_text(path, r.local_text("img00070").replace("attachments/k.png", "attachments/karte.png"))
	res = await r.sync(false, gh)
	check(gh.files.has("Kampagne/attachments/karte.png") and not gh.files.has("Kampagne/attachments/k.png"), "renamed in the repository")
	eq(gh.blob_posts - posts, 1, "only the note blob was sent (the picture blob is reused)")
	# oversized picture: the note text is synced, the picture is reported, nothing retried endlessly
	var data := png(Color.RED)
	data.resize(GitHubProvider.MAX_FILE + 10)
	put(big, data)
	Store.write_text(path, r.local_text("img00070") + "\n![riesig](attachments/riesig.png)\n")
	res = await r.sync(false, gh)
	check(res["ok"], "text synced despite the large picture " + str(res["errors"]))
	check(not gh.files.has("Kampagne/attachments/riesig.png"), "large picture not sent")
	var probs: Array = res["img_problems"]
	check(probs.size() == 1 and str(probs[0]["error"]).contains("50 MB") and str(probs[0]["title"]) == "Bild", "problem names note, picture and reason: " + str(probs))
	check(gh.text_of("Kampagne/Notes/Bild.md").contains("riesig"), "note text with the link reached GitHub")
	res = await r.sync(false, gh)
	eq([res["pushed"], res["img_sent"]], [0, 0], "no endless retry")
	eq((res["img_problems"] as Array).size(), 1, "problem still shown")
	DirAccess.remove_absolute(big)
	# a refused commit rolls the picture index back: the picture is sent in the next run, once
	put(att.path_join("drei.png"), png(Color.BLUE))
	Store.write_text(path, r.local_text("img00070").replace("![riesig](attachments/riesig.png)", "![drei](attachments/drei.png)"))
	gh.fail_next_ref = true
	res = await r.sync(false, gh)
	check(not res["ok"], "commit refused")
	check(not gh.files.has("Kampagne/attachments/drei.png"), "nothing in the repository")
	res = await r.sync(false, gh)
	check(res["ok"], "next run ok " + str(res["errors"]))
	eq(gh.files.get("Kampagne/attachments/drei.png"), png(Color.BLUE), "picture sent in the next run")
	res = await r.sync(false, gh)
	eq([res["pushed"], res["img_sent"], (res["img_problems"] as Array).size()], [0, 0, 0], "stable, problem gone with the picture")
	_label = "folder"


# ================================================================ Joplin

## Joplin's Web Clipper API in memory: notebooks, notes, resources (multipart upload, file download).
class FakeJoplin:
	extends JoplinProvider
	var folders := {"0000000000000000000000000000f000": {"title": "Table Imp", "parent_id": ""}}
	var notes := {}             # id -> {title, body, parent_id, updated_time}
	var resources := {}         # id -> {title, filename, file_extension, bytes, updated_time}
	var clock := 1000
	var posts := 0              # POST /resources
	var file_gets := 0          # GET /resources/:id/file

	func _init() -> void:
		super({"token": "t"})

	func _find_port() -> int:
		_port = 41184
		return _port

	static func new_id(n: int, kind: String) -> String:
		return ("%s%d" % [kind, n]).md5_text()

	func tick() -> int:
		clock += 1000
		return clock

	func _ok(data: Variant) -> Dictionary:
		return {"ok": true, "code": 200, "data": data, "error": ""}

	func _call(req: Dictionary) -> Dictionary:
		var u := str(req["url"]).get_slice("41184", 1).get_slice("?", 0)
		var method := int(req["method"])
		var body: Variant = JSON.parse_string(str(req.get("body", ""))) if not str(req.get("body", "")).is_empty() else null
		if u == "/folders" and method == HTTPClient.METHOD_GET:
			var items: Array = []
			for id in folders:
				items.append({"id": id, "title": folders[id]["title"], "parent_id": folders[id]["parent_id"]})
			return _ok({"items": items, "has_more": false})
		if u == "/folders" and method == HTTPClient.METHOD_POST:
			var fid := new_id(folders.size(), "f")
			folders[fid] = {"title": str(body["title"]), "parent_id": str(body.get("parent_id", ""))}
			return _ok({"id": fid})
		var m := RegEx.create_from_string("^/folders/([0-9a-f]+)/notes$").search(u)
		if m != null:
			var items2: Array = []
			for id in notes:
				if notes[id]["parent_id"] == m.get_string(1):
					items2.append({"id": id, "title": notes[id]["title"], "updated_time": notes[id]["updated_time"]})
			return _ok({"items": items2, "has_more": false})
		if u == "/notes" and method == HTTPClient.METHOD_POST:
			var nid := new_id(notes.size() + 100, "n")
			notes[nid] = {"title": str(body["title"]), "body": str(body["body"]), "parent_id": str(body["parent_id"]), "updated_time": tick()}
			return _ok({"id": nid, "updated_time": notes[nid]["updated_time"]})
		m = RegEx.create_from_string("^/notes/([0-9a-f]+)$").search(u)
		if m != null:
			var id2 := m.get_string(1)
			if not notes.has(id2):
				return {"ok": false, "code": 404, "data": null, "error": "404"}
			if method == HTTPClient.METHOD_GET:
				var n: Dictionary = notes[id2]
				return _ok({"id": id2, "title": n["title"], "body": n["body"], "updated_time": n["updated_time"]})
			if method == HTTPClient.METHOD_PUT:
				for k in body:
					notes[id2][k] = body[k]
				notes[id2]["updated_time"] = tick()
				return _ok({"id": id2, "updated_time": notes[id2]["updated_time"]})
			if method == HTTPClient.METHOD_DELETE:
				notes.erase(id2)
				return _ok({})
		m = RegEx.create_from_string("^/resources/([0-9a-f]+)$").search(u)
		if m != null:
			var rid := m.get_string(1)
			if not resources.has(rid):
				return {"ok": false, "code": 404, "data": null, "error": "404"}
			var rs: Dictionary = resources[rid]
			return _ok({"id": rid, "title": rs["title"], "filename": rs["filename"], "file_extension": rs["file_extension"], "size": (rs["bytes"] as PackedByteArray).size(), "updated_time": rs["updated_time"]})
		return {"ok": false, "code": 404, "data": null, "error": "404 " + u}

	func _raw(method: int, full_url: String, headers: Array = [], body: PackedByteArray = PackedByteArray()) -> Dictionary:
		var u := full_url.get_slice("41184", 1).get_slice("?", 0)
		if u == "/resources" and method == HTTPClient.METHOD_POST:
			posts += 1
			var ct := ""
			for h in headers:
				if str(h).to_lower().begins_with("content-type:"):
					ct = str(h)
			var boundary := ct.get_slice("boundary=", 1)
			var parts := parse_multipart(body, boundary)
			if not parts.has("data"):
				return {"ok": false, "code": 400, "body": "{\"error\":\"no data\"}".to_utf8_buffer(), "headers": {}, "error": "400"}
			var props: Dictionary = JSON.parse_string((parts["props"] as PackedByteArray).get_string_from_utf8())
			var rid := new_id(resources.size() + 500, "r")
			var fname := str(props.get("filename", ""))
			resources[rid] = {"title": str(props.get("title", "")), "filename": fname, "file_extension": fname.get_extension(), "bytes": parts["data"], "updated_time": tick()}
			return {"ok": true, "code": 200, "body": JSON.stringify({"id": rid, "updated_time": resources[rid]["updated_time"]}).to_utf8_buffer(), "headers": {}, "error": ""}
		var m := RegEx.create_from_string("^/resources/([0-9a-f]+)/file$").search(u)
		if m != null and resources.has(m.get_string(1)):
			file_gets += 1
			return {"ok": true, "code": 200, "body": resources[m.get_string(1)]["bytes"], "headers": {}, "error": ""}
		return {"ok": false, "code": 404, "body": PackedByteArray(), "headers": {}, "error": "404"}

	## {part name: bytes} of a multipart/form-data body.
	static func parse_multipart(body: PackedByteArray, boundary: String) -> Dictionary:
		var out := {}
		var delim := ("--" + boundary).to_utf8_buffer()
		var starts: Array[int] = []
		var i := 0
		while i <= body.size() - delim.size():
			if body[i] == delim[0] and body.slice(i, i + delim.size()) == delim:
				starts.append(i)
				i += delim.size()
			else:
				i += 1
		for k in starts.size() - 1:
			var seg := body.slice(starts[k] + delim.size() + 2, starts[k + 1] - 2)
			var j := 0
			while j < seg.size() - 3 and not (seg[j] == 13 and seg[j + 1] == 10 and seg[j + 2] == 13 and seg[j + 3] == 10):
				j += 1
			var head := seg.slice(0, j).get_string_from_utf8()
			var name := head.get_slice("name=\"", 1).get_slice("\"", 0)
			out[name] = seg.slice(j + 4)
		return out


func _next_joplin(api: FakeJoplin) -> FakeJoplin:
	var p := FakeJoplin.new()
	p.folders = api.folders
	p.notes = api.notes
	p.resources = api.resources
	p.clock = api.clock
	return p


func _test_joplin() -> void:
	_label = "joplin"
	var r = rig()
	var api := FakeJoplin.new()
	var att: String = r.ws.path_join("notes/attachments")
	put(att.path_join("karte.png"), png(Color.RED))
	r.add("img00080", "Karte", "Hier:\n\n![Die Karte|300](attachments/karte.png)\n")
	r.add("img00081", "Zweite", "Auch: ![[karte.png]]\n")
	var res: Dictionary = await r.sync(false, api)
	check(res["ok"], "first run ok " + str(res["errors"]))
	eq(api.resources.size(), 1, "one resource for the picture both notes show")
	var rid: String = api.resources.keys()[0] if not api.resources.is_empty() else "?"
	eq(api.resources.get(rid, {}).get("bytes"), png(Color.RED), "resource holds the picture")
	var bodies := {}
	for nid in api.notes:
		bodies[api.notes[nid]["title"]] = str(api.notes[nid]["body"])
	check(str(bodies.get("Karte", "")).contains("![Die Karte|300](:/%s)" % rid), "Joplin note references the resource: " + str(bodies))
	check(str(bodies.get("Zweite", "")).contains("](:/%s)" % rid), "embed becomes a resource link: " + str(bodies))
	var p2 := _next_joplin(api)
	res = await r.sync(false, p2)
	eq([res["pushed"], res["pulled"], p2.posts, p2.file_gets], [0, 0, 0, 0], "second run: no upload, no download")
	# a picture added in Joplin (phone): resource + link
	var p3 := _next_joplin(p2)
	var nrid := FakeJoplin.new_id(900, "r")
	p3.resources[nrid] = {"title": "Foto vom Handy.jpg", "filename": "", "file_extension": "png", "bytes": png(Color.GREEN), "updated_time": p3.tick()}
	for nid in p3.notes:
		if p3.notes[nid]["title"] == "Karte":
			p3.notes[nid]["body"] = str(p3.notes[nid]["body"]) + "\n![Foto](:/%s)\n" % nrid
			p3.notes[nid]["updated_time"] = p3.tick()
	res = await r.sync(false, p3)
	eq(res["img_received"], 1, "resource fetched")
	var lt: String = r.local_text("img00080")
	check(lt.contains("![Foto](attachments/Foto%20vom%20Handy.png)"), "local link to the imported picture (extension from the content): " + lt)
	check(lt.contains("![Die Karte|300](attachments/karte.png)"), "the other picture keeps its local link")
	check(r.local_text("img00081").contains("![[karte.png]]"), "untouched note keeps its embed")
	var p4 := _next_joplin(p3)
	res = await r.sync(false, p4)
	eq([res["pushed"], res["pulled"], p4.posts, p4.file_gets], [0, 0, 0, 0], "stable")
	# both sides edited with pictures -> diff3 merge (Joplin is not lossy)
	put(att.path_join("neu.png"), png(Color.BLUE))
	Store.write_text(r.local_path("img00080"), r.local_text("img00080").replace("Hier:", "![Neu](attachments/neu.png)\n\nHier:"))
	var p5 := _next_joplin(p4)
	for nid in p5.notes:
		if p5.notes[nid]["title"] == "Karte":
			p5.notes[nid]["body"] = str(p5.notes[nid]["body"]) + "\nEnde vom Handy.\n"
			p5.notes[nid]["updated_time"] = p5.tick()
	res = await r.sync(false, p5)
	eq([res["merged"], res["conflicts"], res["img_sent"]], [1, 0, 1], "merged, new picture sent")
	lt = r.local_text("img00080")
	check(lt.contains("![Neu](attachments/neu.png)") and lt.contains("Ende vom Handy.") and lt.contains("![Foto](attachments/"), "merge kept everything: " + lt)
	var p6 := _next_joplin(p5)
	res = await r.sync(false, p6)
	eq([res["pushed"], res["pulled"], p6.posts, p6.file_gets], [0, 0, 0, 0], "stable after the merge")
	# deleting a note keeps its resources (another note still shows the picture)
	DirAccess.remove_absolute(r.local_path("img00081"))
	var p7 := _next_joplin(p6)
	res = await r.sync(false, p7)
	eq(res["deleted"], 1, "note deleted in Joplin")
	check(p7.resources.has(rid), "resource kept")
	_label = "folder"


# ================================================================ Notion

func _test_notion_static() -> void:
	_label = "notion"
	var u1 := "https://prod-files-secure.s3.us-west-2.amazonaws.com/9f3e1a2b-0000-4000-8000-00000000abcd/1b2c3d4e-0000-4000-8000-0000000000ff/Karte%20Hafen.png?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Signature=aaa"
	var u2 := u1.replace("Signature=aaa", "Signature=bbb").replace("AWS4", "AWS4&amp;x=1")
	check(NotionProvider.is_hosted(u1), "S3 link is hosted")
	check(not NotionProvider.is_hosted("https://example.com/a.png"), "web picture is external")
	eq(NotionProvider.file_key(u1), "1b2c3d4e-0000-4000-8000-0000000000ff/Karte%20Hafen.png", "key = file id + name")
	eq(NotionProvider.file_key(u1), NotionProvider.file_key(u2), "key ignores the signature")
	var p := NotionProvider.new({})
	var md := "Text\n\n![Karte](%s)\n\n<image source=\"%s\">Zweite</image>\n\n![web](https://example.com/a.png)\n\n`dmc-image: ![x|300](../attachments/x.png)`" % [u1, u2]
	var n1 := p.normalize_images(md)
	check(n1.contains("![Karte](notion-file:1b2c3d4e-0000-4000-8000-0000000000ff/Karte%20Hafen.png)"), "signed link -> stable reference: " + n1)
	check(n1.contains("![Zweite](notion-file:"), "<image> tag -> Markdown picture: " + n1)
	check(n1.contains("![web](https://example.com/a.png)"), "external picture unchanged")
	check(n1.contains("![x|300](../attachments/x.png)") and not n1.contains("dmc-image"), "stand-in turned back: " + n1)
	eq(p.normalize_images(md.replace("aaa", "ccc")), n1, "another signature, same text")
	# from_notion keeps the references intact
	eq(NotionMd.from_notion(n1), n1, "NotionMd.from_notion leaves picture references alone")
	check(NotionMd.to_notion("![a|300](notion-upload:abc)").contains("](notion-upload:abc)"), "to_notion leaves picture references alone")
	eq(NotionProvider._caption_of("Karte|300"), "Karte", "caption without the size")
	_label = "folder"


func _page_of(api: Dictionary, title: String) -> String:
	for pid in api["pages"]:
		if str(api["pages"][pid]["title"]) == title:
			return pid
	return ""


func _kinds(api: Dictionary, pid: String) -> Array:
	var out: Array = []
	for b: Dictionary in api["pages"][pid]["blocks"]:
		out.append("%s:%s" % [b["kind"], str(b.get("text", b.get("caption", "")))])
	return out


func _test_notion() -> void:
	_label = "notion"
	var r = rig()
	var api := {}
	var att: String = r.ws.path_join("notes/attachments")
	put(att.path_join("karte.png"), png(Color.RED))
	var kpath: String = r.add("img00090", "Karte", "Vorher\n\n![Die Karte|300](attachments/karte.png)\n\nNachher\n")
	var res: Dictionary = await r.sync(false, FakeNotionPics.new(api))
	check(res["ok"], "first run ok " + str(res["errors"]))
	eq(res["img_sent"], 1, "picture uploaded")
	var pid := _page_of(api, "Karte")
	eq(_kinds(api, pid), ["text:Vorher", "image:Die Karte", "text:Nachher"], "picture block at its place, placeholder removed")
	var blk: Dictionary = api["pages"][pid]["blocks"][1] if pid != "" else {}
	check(not str(blk.get("file", "")).is_empty() and api["files"][blk["file"]]["bytes"] == png(Color.RED), "hosted file block with the picture's bytes")
	eq(int(api["upload_posts"]), 1, "one file upload")
	check(r.local_text("img00090").contains("![Die Karte|300](attachments/karte.png)"), "local note unchanged")
	# signed links change on every read: 5 syncs with the page read each time -> nothing happens
	var posts := int(api["upload_posts"])
	for i in 5:
		var p := FakeNotionPics.new(api)
		p.touch(pid)                                    # someone opened / edited a property: the page is read again
		var reads := int(api["reads"])
		res = await r.sync(false, p)
		eq([res["pushed"], res["pulled"], res["conflicts"], res["img_sent"], res["img_received"]], [0, 0, 0, 0, 0], "URL churn run %d: nothing to do" % (i + 1))
		check(int(api["reads"]) > reads, "URL churn run %d: the page really was read" % (i + 1))
	eq([int(api["downloads"]), int(api["upload_posts"]) - posts], [0, 0], "URL churn: 0 downloads, 0 uploads")
	# text edited in Notion: pulled, the picture stays the local file, nothing downloaded
	var p2 := FakeNotionPics.new(api)
	api["pages"][pid]["blocks"][0]["text"] = "Vorher (in Notion geändert)"
	p2.touch(pid)
	res = await r.sync(false, p2)
	eq(res["pulled"], 1, "remote edit pulled")
	var lt: String = r.local_text("img00090")
	check(lt.contains("Vorher (in Notion geändert)") and lt.contains("](attachments/karte.png)"), "picture keeps its local link: " + lt)
	eq(int(api["downloads"]), 0, "known picture not downloaded")
	# a picture added in Notion (phone)
	var p3 := FakeNotionPics.new(api)
	p3.add_hosted(pid, "Foto vom Handy.png", png(Color.GREEN), "Vom Handy")
	res = await r.sync(false, p3)
	eq(res["img_received"], 1, "new Notion picture downloaded once")
	lt = r.local_text("img00090")
	check(lt.contains("![Vom Handy](attachments/Foto%20vom%20Handy.png)"), "local link to the downloaded picture: " + lt)
	eq(FileAccess.get_file_as_bytes(att.path_join("Foto vom Handy.png")), png(Color.GREEN), "bytes intact")
	for i in 2:
		var p4 := FakeNotionPics.new(api)
		p4.touch(pid)
		var dl := int(api["downloads"])
		res = await r.sync(false, p4)
		eq([res["pushed"], res["pulled"], res["conflicts"], int(api["downloads"]) - dl], [0, 0, 0, 0], "stable after the download %d" % (i + 1))
	# local rename of the picture: same page, same content -> nothing sent
	DirAccess.rename_absolute(att.path_join("karte.png"), att.path_join("hafenkarte.png"))
	Store.write_text(kpath, r.local_text("img00090").replace("attachments/karte.png", "attachments/hafenkarte.png"))
	posts = int(api["upload_posts"])
	res = await r.sync(false, FakeNotionPics.new(api))
	eq([res["conflicts"], int(api["upload_posts"]) - posts], [0, 0], "renamed picture not uploaded again")
	# an external picture stays a web link
	var p5 := FakeNotionPics.new(api)
	p5.add_page("Extern", "Siehe\n\n![Web](https://example.com/a.png)")
	var dl2 := int(api["downloads"])
	res = await r.sync(false, p5)
	var ext_id := ""
	for id in r.locals():
		if r.locals()[id]["title"] == "Extern":
			ext_id = id
	check(r.local_text(ext_id).contains("![Web](https://example.com/a.png)"), "external picture stays a link: " + r.local_text(ext_id))
	eq(int(api["downloads"]), dl2, "external picture not downloaded")
	# a picture above the workspace limit: the text is synced, the picture reported, no endless retry
	api["limit"] = 2000
	var big := noise_png(48, 48)
	check(big.size() > 2000, "test picture larger than the limit")
	put(att.path_join("riesig.png"), big)
	r.add("img00091", "Gross", "Text davor\n\n![Riesig](attachments/riesig.png)\n")
	posts = int(api["upload_posts"])
	res = await r.sync(false, FakeNotionPics.new(api))
	check(res["ok"], "too large picture does not fail the sync " + str(res["errors"]))
	var gid := _page_of(api, "Gross")
	check(gid != "", "the note's text reached Notion")
	var probs: Array = res["img_problems"]
	check(probs.size() == 1 and str(probs[0]["title"]) == "Gross" and str(probs[0]["name"]) == "riesig.png" and str(probs[0]["error"]).contains("Notion"), "clear problem per note / picture: " + str(probs))
	check(gid != "" and str(_kinds(api, gid)).contains("dmc-image: ![Riesig](attachments/riesig.png)"), "lossless stand-in in the page: " + str(_kinds(api, gid) if gid != "" else []))
	eq(int(api["upload_posts"]), posts, "nothing sent (limit known before)")
	for i in 2:
		var p6 := FakeNotionPics.new(api)
		p6.touch(gid)
		res = await r.sync(false, p6)
		eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "no retry loop %d" % (i + 1))
	eq((res["img_problems"] as Array).size(), 1, "problem still in the status")
	check(r.local_text("img00091").contains("![Riesig](attachments/riesig.png)"), "local note keeps its picture")
	api["limit"] = 5 * 1024 * 1024
	# 429 while sending a picture: retried after Retry-After
	put(att.path_join("d.png"), png(Color.MAGENTA))
	r.add("img00092", "Drossel", "![d](attachments/d.png)\n")
	api["throttle_send"] = 2
	var thr := int(api["throttled"])
	res = await r.sync(false, FakeNotionPics.new(api))
	check(res["ok"], "sync ok despite 429 " + str(res["errors"]))
	# syncimg-fix: the limit was raised above (5 MiB) -> the formerly too-large picture follows in this run as well
	eq([res["img_sent"], int(api["throttled"]) - thr], [2, 2], "picture sent after two 429 answers (+ the formerly too-large one)")
	check(str(_kinds(api, gid)).contains("image:Riesig") and not str(_kinds(api, gid)).contains("dmc-image"), "raised limit: the stand-in became the picture: " + str(_kinds(api, gid)))
	# the same note edited on both sides (with pictures): Notion is lossy -> conflict, nothing lost
	put(att.path_join("neu.png"), png(Color.BLUE))
	Store.write_text(kpath, r.local_text("img00090").replace("Nachher", "Nachher lokal\n\n![Neu](attachments/neu.png)"))
	var p7 := FakeNotionPics.new(api)
	for b: Dictionary in api["pages"][pid]["blocks"]:
		if str(b.get("text", "")) == "Nachher":
			b["text"] = "Nachher in Notion"
	p7.touch(pid)
	res = await r.sync(false, p7)
	eq(res["conflicts"], 1, "conflict recorded")
	check(r.local_text("img00090").contains("![Neu](attachments/neu.png)"), "local version with the new picture kept")
	check(str(_kinds(api, pid)).contains("Nachher in Notion") and str(_kinds(api, pid)).contains("image:Vom Handy"), "Notion version kept with its pictures: " + str(_kinds(api, pid)))
	var conflict_text := SyncEngine.read_file(r.state.path_join("conflicts/img00090.md"))
	check(conflict_text.contains("Nachher in Notion") and conflict_text.contains("notion-file:"), "conflict copy uses stable picture references: " + conflict_text)
	# Notion stores a re-sent signed link as an EXTERNAL picture: detected through the blocks, uploaded again, replaced
	put(att.path_join("s.png"), png(Color.ORANGE))
	var spath: String = r.add("img00093", "Strikt", "Oben\n\n![S](attachments/s.png)\n")
	res = await r.sync(false, FakeNotionPics.new(api))
	var sid := _page_of(api, "Strikt")
	api["recognise"] = false
	Store.write_text(spath, r.local_text("img00093").replace("Oben", "Oben geändert"))
	res = await r.sync(false, FakeNotionPics.new(api))
	eq(res["pushed"], 1, "edit pushed")
	var kinds := _kinds(api, sid)
	var hosted := 0
	for b: Dictionary in api["pages"][sid]["blocks"]:
		if str(b["kind"]) == "image":
			check(not str(b.get("file", "")).is_empty(), "no external picture pointing at an expiring link: " + str(b))
			hosted += 1
	eq(hosted, 1, "exactly one picture block: " + str(kinds))
	var p8 := FakeNotionPics.new(api)
	p8.touch(sid)
	res = await r.sync(false, p8)
	eq([res["pushed"], res["pulled"]], [0, 0], "stable after the replacement")
	check(not (r.state_notes().get("img00093", {}) as Dictionary).has("conflict"), "no conflict for the replaced picture (the other conflict is still open)")
	api["recognise"] = true
	# multi-part upload above 20 MB
	api["limit"] = 100 * 1024 * 1024
	var bigdata := PackedByteArray()
	bigdata.resize(NotionProvider.SINGLE_PART_MAX + 1024)
	var mp: Dictionary = await FakeNotionPics.new(api).put_attachment("", bigdata, "gross.png", {"mime": "image/png"})
	check(mp["ok"], "multi-part upload ok " + str(mp))
	var up: Dictionary = api["uploads"].get(str(mp.get("ref", "")).trim_prefix(NotionProvider.UPLOAD_PREFIX), {})
	eq([int(up.get("parts", 0)), str(up.get("status", "")), (up.get("bytes", PackedByteArray()) as PackedByteArray).size()], [3, "uploaded", bigdata.size()], "3 parts sent and completed")
	print("syncimg: Notion flows done (uploads %d, sends %d, appends %d, deletes %d, downloads %d, reads %d, 429 %d)" % [int(api["upload_posts"]), int(api["sends"]), int(api["appends"]), int(api["deletes"]), int(api["downloads"]), int(api["reads"]), int(api["throttled"])])
	_label = "folder"


class OldFolder:
	extends FolderProvider
	func attachment_caps() -> Dictionary:
		return {"kind": ""}                 # behaves like the wave-8 provider: text only
