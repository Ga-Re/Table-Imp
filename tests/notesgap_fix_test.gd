extends Node
## Wave 8 (notesgap-fix): regression tests for the reviewer findings on the notes-sync gaps (docs/reports/wave8-notesgap-fix.md).
##   F1  denied -> granted recovers although the first pending user left the workspace (404 proves the capability)
##   F2  while denied / for an unresolved user a local edit keeps the person mention in Notion (lossless local form)
##   F3  a transient user lookup failure (429) is retried and the page is read again once the name resolves
##   F4  "@Name" inside link destinations, autolinks, image URLs and bare URLs is never turned into a mention
##   F5  mention(Anna) + " Schmidt" is not pushed back as mention(Anna Schmidt)
##   F6  an interrupted NOTE case rename on WebDAV: rollback failure reported with the temporary name, the next run
##       restores the note / moves a stale copy into .trash — no hidden copy stays behind
##   F7  a lost answer on the first rename step (MOVE re-sent on a reused connection) is recognised as done
##   F8  the WebDAV target form is capped to the minimum window (scrolls), certificate / help folds as accordion
##   F9  the Notion setup help explains the user capability and the <sup>/<sub> limit (EN + DE)
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesgap_fix_test.gd

const NG := preload("res://tests/notesgap_test.gd")
const ST := preload("res://tests/sync_test.gd")
const USER := "gm"
const PASS := "Geheim 1"
const UID1 := "1a2b3c4d-0000-4000-8000-00000000aaaa"
const UID2 := "1a2b3c4d-0000-4000-8000-00000000bbbb"
const UID3 := "1a2b3c4d-0000-4000-8000-00000000cccc"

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
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a).substr(0, 600), JSON.stringify(b).substr(0, 600)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-notesgapfix-%d" % (randi() % 100000000))
	_test_urls()
	_test_lossless_static()
	_test_rich_labels()
	await _test_probe_404()
	await _test_denied_edit()
	await _test_transient()
	await _test_upgrade_old_form()
	_test_perf()
	await _test_dialog()
	_test_notion_help()
	var port := 22000 + randi() % 20000
	var ctrl := _tmp.path_join("ctrl")
	if not _start_server(port, _tmp.path_join("dav"), ["--ci", "--ctrl", ctrl]):
		check(false, "the local WebDAV test server could not be started (python3 missing?)")
	else:
		await _test_file_rename_refused(port, ctrl)
		await _test_file_rename_lost(port, ctrl)
		await _test_folder_rename_lost(port, ctrl)
		_test_moved_anyway(port)
	for pid in _pids:
		OS.kill(pid)
	OS.execute("rm", ["-rf", _tmp])
	print("notesgap_fix_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ F4: no mentions inside URLs

func _test_urls() -> void:
	var users := {NotionMd.user_key(UID1): "Anna"}
	var tag := "<mention url=\"user://%s\"/>" % UID1
	for keep in ["[Mastodon](https://mastodon.example/@Anna)", "<https://x.example/@Anna>", "![x](https://x.example/@Anna.png)",
			"www.example.com/@Anna", "Profil https://mastodon.example/@Anna.", "[ref]: https://mastodon.example/@Anna",
			"[a](https://x.example/(b)/@Anna \"Titel @Anna\")", "<mailto:a@Anna>", "`@Anna`"]:
		eq(NotionMd.to_notion(keep, users), keep, "no mention inside a URL: " + keep)
	eq(NotionMd.to_notion("Siehe https://mastodon.example/@Anna und frag @Anna", users), "Siehe https://mastodon.example/@Anna und frag " + tag, "a mention after a bare URL still works")
	eq(NotionMd.to_notion("[Profil](https://m.example/@Anna) von @Anna", users), "[Profil](https://m.example/@Anna) von " + tag, "a mention after a link still works")
	eq(NotionMd.to_notion("@Anna: ![x](https://x.example/@Anna.png)", users), tag + ": ![x](https://x.example/@Anna.png)", "mention before an image")
	# 10 round trips through the Notion simulator
	for md: String in ["[Mastodon](https://mastodon.example/@Anna) und @Anna", "Bild ![x](https://x.example/@Anna.png)", "Profil https://mastodon.example/@Anna ok"]:
		var cur := md
		for round in 10:
			cur = NotionMd.from_notion(NG.notion_sim(NotionMd.to_notion(cur, users)), users)
		eq(cur, md, "URL round trip x10: " + md)
		check(not NotionMd.to_notion(md, users).contains("user://%s\"/>." % UID1) and not NotionMd.to_notion(md, users).contains("/<mention"), "no mention tag inside the URL: " + NotionMd.to_notion(md, users))
	# the autolink itself is sent unchanged; the simulator escapes ANY unknown "<letter" (also without a mention), so its
	# round trip is a property of the simulator, not of the mention handling
	eq(NotionMd.from_notion(NG.notion_sim(NotionMd.to_notion("<https://x.example/@Anna>", users)), users), NotionMd.from_notion(NG.notion_sim("<https://x.example/@Anna>")), "autolink: same result as without any user")

# ================================================================ F2/F5: lossless local form

func _test_lossless_static() -> void:
	var t1 := "<mention url=\"user://%s\"/>" % UID1
	var t2 := "<mention url=\"user://%s\"/>" % UID2
	var t3 := "<mention url=\"user://%s\"/>" % UID3
	var two := {NotionMd.user_key(UID1): "Anna", NotionMd.user_key(UID2): "Anna Schmidt"}
	# F5: Anna + " Schmidt" while "Anna Schmidt" exists
	var local := NotionMd.from_notion(t1 + " Schmidt kam", two)
	eq(local, "[@Anna](notion-user:%s) Schmidt kam" % UID1, "ambiguous: lossless form")
	eq(NotionMd.to_notion(local, two), t1 + " Schmidt kam", "ambiguous: the same person goes back")
	eq(NotionMd.from_notion(t2 + " kam", two), "@Anna Schmidt kam", "unambiguous longer name: plain @Name")
	eq(NotionMd.from_notion(t1 + " kam", two), "@Anna kam", "unambiguous short name: plain @Name")
	eq(NotionMd.from_notion(t1 + "s Buch", two), "[@Anna](notion-user:%s)s Buch" % UID1, "a letter after the name: lossless form")
	eq(NotionMd.to_notion(NotionMd.from_notion(t1 + "s Buch", two), two), t1 + "s Buch", "… and back")
	var twins := {NotionMd.user_key(UID1): "Anna", NotionMd.user_key(UID2): "Anna"}
	eq(NotionMd.to_notion(NotionMd.from_notion(t1 + " und " + t2, twins), twins), t1 + " und " + t2, "two users with the same name stay apart")
	# F2: unresolved (denied / removed / not yet looked up)
	local = NotionMd.from_notion("Mit " + t3 + " heute")
	eq(local, "Mit [@user](notion-user:%s) heute" % UID3, "unresolved: lossless @user")
	eq(NotionMd.to_notion(local + "\n\nNeu: Karten mitbringen"), "Mit " + t3 + " heute\n\nNeu: Karten mitbringen", "unresolved: a local edit keeps the mention")
	# labels with brackets are escaped and still map back
	var lab := NotionMd.from_notion("<mention url=\"user://%s\">A]b [x]</mention> da" % UID1)
	eq(NotionMd.to_notion(lab), t1 + " da", "escaped label maps back: " + lab)
	# typed / edited lossless forms
	eq(NotionMd.to_notion("[@wer auch immer](notion-user:%s)" % UID1.replace("-", "")), t1, "undashed id accepted")
	eq(NotionMd.to_notion("`[@user](notion-user:%s)`" % UID1), "`[@user](notion-user:%s)`" % UID1, "inside code: untouched")
	eq(NotionMd.to_notion("[@user](notion-user:xyz)"), "[@user](notion-user:xyz)", "invalid id: stays a link")
	# 10 round trips of a Notion page with all kinds (simulator), Notion side keeps every mention with its id
	var page := "Treffen: " + t1 + " Schmidt, " + t2 + ", " + t3 + " und " + t1 + "s Hund.\n\n- " + t1 + " bringt Karten"
	var users3 := two.duplicate()
	var md := NotionMd.from_notion(page, users3)
	var cur := md
	var sent := ""
	for round in 10:
		sent = NotionMd.to_notion(cur, users3)
		cur = NotionMd.from_notion(NG.notion_sim(sent), users3)
	eq(cur, md, "mixed mentions: 10 round trips")
	eq(Array(NotionMd.user_mentions(sent)), [NotionMd.user_key(UID1), NotionMd.user_key(UID2), NotionMd.user_key(UID3)], "all three people still mentioned")
	eq(sent.count(t1), 3, "Anna mentioned three times, as in the page")
	# idempotent
	eq(NotionMd.from_notion(md, users3), md, "from_notion is idempotent on the lossless form")

## The rich editor writes link labels with brackets escaped (found while checking the lossless mention form).
func _test_rich_labels() -> void:
	for md: String in ["Von [@user\\]x](notion-user:%s) da." % UID3, "[a \\[b\\] c](https://x.example) und [@Anna](notion-user:%s)" % UID1,
			"[a\\*b und \\[c\\]](https://x.example)"]:
		var doc := RichDocument.new()
		doc.set_markdown(md)
		var canon := doc.get_canonical_markdown()
		eq(canon, md, "rich editor keeps the link label: " + md)
		var doc2 := RichDocument.new()
		doc2.set_markdown(canon)
		eq(doc2.get_canonical_markdown(), canon, "… and is stable")
	eq(NotionMd.to_notion("Von [@user\\]x](notion-user:%s) da." % UID3), "Von <mention url=\"user://%s\"/> da." % UID3, "escaped label still maps back")

# ================================================================ F1/F2/F3: provider + engine

func _nrig(name: String) -> RefCounted:
	var r = NG.NRig.new()
	r.ws = _tmp.path_join(name).path_join("ws")
	r.state = _tmp.path_join(name).path_join("state")
	Store.ensure_dir(r.ws.path_join("notes"))
	Store.ensure_dir(r.state)
	return r


func _next(api: Variant) -> Variant:
	var p = NG.FakeNotion.new()
	p.pages = api.pages
	p.clock = api.clock
	p.user_mode = api.user_mode
	p.names = api.names
	return p


func _user_gets(api: Variant) -> Array:
	return (api.calls as Array).filter(func(c: String) -> bool: return c.begins_with("GET /users/"))


func _test_probe_404() -> void:
	var r = _nrig("probe404")
	var api = NG.FakeNotion.new()
	api.user_mode = "denied"
	api.names = {UID1: "Anna Schmidt"}           # UID3 is not (any more) in the workspace -> 404 once allowed
	api.pages["p1"] = {"title": "Alt", "content": "Von <mention url=\"user://%s\"/>" % UID3, "edited": 0}
	api.pages["p2"] = {"title": "Neu", "content": "Mit <mention url=\"user://%s\"/>" % UID1, "edited": 0}
	var res: Dictionary = await r.sync(api)
	var cache: Variant = Store.read_json(r.state.path_join("notion_users.json"), {})
	check(cache is Dictionary and bool(cache.get("denied", false)), "denied after the 403")
	eq(str((cache.get("pending", [""]) as Array)[0]) if cache is Dictionary else "", NotionMd.user_key(UID3), "the removed user is first in pending (the reviewer's case)")
	# still denied: the target status keeps the notice although no page is read again
	var p2 = _next(api)
	res = await r.sync(p2)
	eq((res.get("notices", []) as Array).size(), 1, "the notice stays while denied (no page read)")
	eq(p2.count("GET /pages/"), 0, "no page read while denied")
	# granted: the probe gets 404 for the removed user — that proves the capability
	var p3 = _next(p2)
	p3.user_mode = "ok"
	res = await r.sync(p3)
	check(res["ok"], "sync ok after the grant: " + str(res["errors"]))
	eq(r.body_of("Neu"), "Mit @Anna Schmidt", "F1: the name fills in although the first pending user answers 404")
	eq(r.body_of("Alt"), "Von [@user](notion-user:%s)" % UID3, "the removed user stays @user (id kept)")
	eq((res.get("notices", []) as Array).size(), 0, "notice gone after the grant")
	cache = Store.read_json(r.state.path_join("notion_users.json"), {})
	check(cache is Dictionary and not bool(cache.get("denied", true)), "denied cleared")
	var p4 = _next(p3)
	res = await r.sync(p4)
	eq([res["pushed"], res["pulled"], p4.count("GET /pages/"), _user_gets(p4).size()], [0, 0, 0, 0], "stable afterwards")


func _test_denied_edit() -> void:
	var r = _nrig("deniededit")
	var api = NG.FakeNotion.new()
	api.user_mode = "denied"
	api.names = {UID1: "Anna Schmidt"}
	var tag := "<mention url=\"user://%s\"/>" % UID1
	api.pages["p1"] = {"title": "Treffen", "content": "Mit %s heute" % tag, "edited": 0}
	await r.sync(api)
	eq(r.body_of("Treffen"), "Mit [@user](notion-user:%s) heute" % UID1, "denied: @user with the id kept")
	var path: String = r.path_of("Treffen")
	var n := SyncEngine.parse_note(SyncEngine.read_file(path))
	n["body"] = str(n["body"]).strip_edges() + "\n\nNeu: Karten mitbringen\n"
	Store.write_text(path, SyncEngine.compose_note(n))
	var p2 = _next(api)
	var res: Dictionary = await r.sync(p2)
	eq(res["pushed"], 1, "local edit pushed while denied")
	eq(str(p2.pages["p1"]["content"]), "Mit %s heute\n\nNeu: Karten mitbringen" % tag, "F2: the mention stays a mention in Notion")
	var p3 = _next(p2)
	p3.user_mode = "ok"
	res = await r.sync(p3)
	check(res["ok"], "sync ok after the grant: " + str(res["errors"]))
	eq(r.body_of("Treffen"), "Mit @Anna Schmidt heute\n\nNeu: Karten mitbringen", "after the grant: name locally")
	check(str(p3.pages["p1"]["content"]).contains(tag), "after the grant: still the mention in Notion: " + str(p3.pages["p1"]["content"]))
	var p4 = _next(p3)
	res = await r.sync(p4)
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "stable")


func _test_transient() -> void:
	var r = _nrig("transient")
	var api = NG.FakeNotion.new()
	api.names = {UID1: "Anna Schmidt"}
	api.pages["p1"] = {"title": "Treffen", "content": "Mit niemandem", "edited": 0}
	await r.sync(api)
	# run 2: a mention appears in Notion while /users answers 429 (after the retries)
	var p2 = _next(api)
	p2.user_mode = "busy"
	p2.touch("p1")
	p2.pages["p1"]["content"] = "Mit <mention url=\"user://%s\"/>" % UID1
	var res: Dictionary = await r.sync(p2)
	eq(r.body_of("Treffen"), "Mit [@user](notion-user:%s)" % UID1, "lookup failed: @user, id kept")
	var cache: Variant = Store.read_json(r.state.path_join("notion_users.json"), {})
	check(cache is Dictionary and (cache.get("retry", []) as Array).has(NotionMd.user_key(UID1)), "failed lookup remembered for a retry: " + str(cache))
	# run 3: lookups work again -> the name resolves and the page is read once more
	var p3 = _next(p2)
	p3.user_mode = "ok"
	res = await r.sync(p3)
	check(res["ok"], "run 3 ok: " + str(res["errors"]))
	eq(r.body_of("Treffen"), "Mit @Anna Schmidt", "F3: the name arrives in the next run")
	eq(_user_gets(p3).size(), 1, "one retry lookup")
	var p4 = _next(p3)
	res = await r.sync(p4)
	eq([res["pushed"], res["pulled"], p4.count("GET /pages/"), _user_gets(p4).size()], [0, 0, 0, 0], "stable afterwards")

## Notes synced by the previous version hold the lossy plain "@user": their pages are read once more (also while the
## capability is still missing), so the id comes back before a local edit could flatten the mention in Notion.
func _test_upgrade_old_form() -> void:
	var r = _nrig("upgrade")
	var api = NG.FakeNotion.new()
	api.user_mode = "denied"
	var tag := "<mention url=\"user://%s\"/>" % UID1
	api.pages["p1"] = {"title": "Treffen", "content": "Mit %s heute" % tag, "edited": 0}
	await r.sync(api)
	# turn the state into what the previous version left behind
	var lossless := "[@user](notion-user:%s)" % UID1
	var id := ""
	for k in r.locals():
		id = str(k)
	var lp: String = r.path_of("Treffen")
	Store.write_text(lp, SyncEngine.read_file(lp).replace(lossless, "@user"))
	var bp: String = r.state.path_join("base").path_join(id + ".md")
	Store.write_text(bp, SyncEngine.read_file(bp).replace(lossless, "@user"))
	var stp: String = r.state.path_join("state.json")
	var st: Dictionary = Store.read_json(stp, {})
	var bh := SyncEngine.hash_text(SyncEngine.read_file(bp))
	st["notes"][id]["rr"] = "denied"
	for k in ["base_hash", "rbase_hash", "r_hash"]:
		st["notes"][id][k] = bh
	st["notes"][id]["l_hash"] = ""
	Store.write_json(stp, st)
	eq(r.body_of("Treffen"), "Mit @user heute", "old lossy local form prepared")
	var p2 = _next(api)
	var res: Dictionary = await r.sync(p2)
	check(res["ok"], "upgrade run ok: " + str(res["errors"]))
	eq(p2.count("GET /pages/"), 1, "the page with the old form is read once more (while denied)")
	eq(r.body_of("Treffen"), "Mit %s heute" % lossless, "the id is back locally")
	var p3 = _next(p2)
	res = await r.sync(p3)
	eq(p3.count("GET /pages/"), 0, "only once")
	var n := SyncEngine.parse_note(SyncEngine.read_file(lp))
	n["body"] = str(n["body"]).strip_edges() + "\n\nNeu\n"
	Store.write_text(lp, SyncEngine.compose_note(n))
	var p4 = _next(p3)
	res = await r.sync(p4)
	eq(str(p4.pages["p1"]["content"]), "Mit %s heute\n\nNeu" % tag, "a local edit after the upgrade keeps the mention")


func _test_perf() -> void:
	var users := {}
	for k in 200:
		users["%032x" % (k + 1)] = "Spieler %d" % k
	var parts := PackedStringArray()
	for k in 4000:
		parts.append("Text <mention url=\"user://%032x\"/> sagt" % (k % 220 + 1))
	var md := "\n\n".join(parts)
	var t0 := Time.get_ticks_msec()
	var local := NotionMd.from_notion(md, users)
	var t1 := Time.get_ticks_msec()
	var back := NotionMd.to_notion(local, users)
	var t2 := Time.get_ticks_msec()
	print("PERF from_notion %d ms, to_notion %d ms (200 users, 4000 mentions, %d KB)" % [t1 - t0, t2 - t1, md.length() / 1024])
	eq(NotionMd.user_mentions(back).size(), 220, "all 220 people still mentioned")
	check(t1 - t0 < 3000 and t2 - t1 < 3000, "pathological page stays fast enough")

# ================================================================ F8/F9: dialog

func _press(w: Control, text: String) -> void:
	for b in w.find_children("*", "Button", true, false):
		if (b as Button).text == text:
			(b as Button).pressed.emit()


func _test_dialog() -> void:
	for lang in ["en", "de"]:
		I18n.setup(lang)
		var w := SyncTargetDialog.new()
		w.custom_minimum_size.x = UI.s(620)
		add_child(w)
		w.call("_start", "webdav")
		for k in 3:
			await get_tree().process_frame
		var cert: Control = w.get("_cert_fold")
		var help: Control = w.get("_help_fold")
		var sc: ScrollContainer = w.get("_scroll")
		check(sc != null and sc.get_child(0) == w.get("_form"), lang + ": the form sits in a scroll container")
		check(help.get_meta("collapsible").is_expanded() and not cert.get_meta("collapsible").is_expanded(), lang + ": new target: help open, certificate closed")
		_press(w, I18n.t("Self-signed certificate"))
		for k in 20:
			await get_tree().process_frame
		check(cert.get_meta("collapsible").is_expanded(), lang + ": certificate fold opened")
		check(not help.get_meta("collapsible").is_expanded(), lang + ": accordion: the help folded away")
		_press(w, I18n.t("Where do I find the address?"))
		for k in 20:
			await get_tree().process_frame
		check(help.get_meta("collapsible").is_expanded() and not cert.get_meta("collapsible").is_expanded(), lang + ": accordion: help open -> certificate closed")
		# force the long state (both open, a long certificate error) and check the cap
		cert.get_meta("collapsible").expanded = true
		for k in 20:
			await get_tree().process_frame
		var cap := float(UI.s(SyncTargetDialog.MAX_H))
		var h := w.get_combined_minimum_size().y
		check(h <= cap + 1.0, lang + ": the whole dialog content is capped (%.0f <= %.0f)" % [h, cap])
		check(sc.custom_minimum_size.y >= UI.s(160) - 0.5, lang + ": the form keeps a usable height (%.0f)" % sc.custom_minimum_size.y)
		check(sc.custom_minimum_size.y <= w.get("_form").get_combined_minimum_size().y + 0.5, lang + ": never higher than the form")
		w.queue_free()
		await get_tree().process_frame
	I18n.setup("en")


func _test_notion_help() -> void:
	for lang in ["en", "de"]:
		I18n.setup(lang)
		var w := SyncTargetDialog.new()
		add_child(w)
		w.call("_start", "notion")
		var texts := ""
		for l in w.find_children("*", "Label", true, false):
			texts += (l as Label).text + "\n"
		check(texts.contains("Read user information without email addresses"), lang + ": F9 help names the user capability")
		check(texts.contains("<sup>") and texts.contains("@user"), lang + ": F9 help explains <sup>/<sub> and @user")
		w.queue_free()
	I18n.setup("en")

# ================================================================ F6/F7: WebDAV renames with faults

func _start_server(port: int, root: String, flags: Array) -> bool:
	Store.ensure_dir(root)
	var args := [ProjectSettings.globalize_path("res://tests/fixtures/notesync_webdav_server.py"), str(port), root, USER, PASS]
	args.append_array(flags)
	var pid := OS.create_process("/usr/bin/python3", args)
	if pid <= 0:
		return false
	_pids.append(pid)
	var c := WebDavClient.new("http://127.0.0.1:%d/dav/" % port, USER, PASS)
	c.timeout_ms = 500
	for i in 60:
		if int(c.request("PROPFIND", "/dav/", {"Depth": "0"})["code"]) == 207:
			c.close()
			return true
		OS.delay_msec(100)
	return false


func _rig(remote: String) -> RefCounted:
	_seq += 1
	var r = ST.Rig.new()
	var base := _tmp.path_join("rig%d" % _seq)
	r.ws = base.path_join("ws")
	r.remote = remote
	r.state = base.path_join("state")
	for d in [r.ws.path_join("notes"), r.ws.path_join("campaigns/c1/notes"), r.remote, r.state]:
		Store.ensure_dir(d)
	return r


## Every name below `dir`, hidden ones included ("d/" for directories).
func _all(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	var da := DirAccess.open(dir)
	if da == null:
		return out
	da.include_hidden = true
	for d in da.get_directories():
		out.append(d + "/")
		for x in _all(dir.path_join(d)):
			out.append(d + "/" + x)
	for f in da.get_files():
		out.append(f)
	return out


func _outside_trash(names: PackedStringArray) -> String:
	var keep := PackedStringArray()
	for n in names:
		if not n.begins_with(".trash"):
			keep.append(n)
	return "\n".join(keep)


func _dav(port: int, folder: String) -> WebDavProvider:
	# default leftover_age (120 s): what THIS target stranded is recovered at once (recorded in its state folder)
	return WebDavProvider.new({"url": "http://127.0.0.1:%d/dav/%s" % [port, folder], "user": USER, "token": PASS})


func _retitle(r: RefCounted, id: String, title: String) -> void:
	var lp: String = r.local_path(id)
	var n := SyncEngine.parse_note(SyncEngine.read_file(lp))
	n["title"] = title
	Store.write_text(lp, SyncEngine.compose_note(n))


func _test_file_rename_refused(port: int, ctrl: String) -> void:
	var remote := _tmp.path_join("dav/F6")
	var r = _rig(remote)
	r.add_in("goblins", "fx000001", "Späher", "Eins\n")
	r.add_in("goblins", "fx000002", "Andere", "Zwei\n")
	var res: Dictionary = await r.sync(false, _dav(port, "F6"))
	check(res["ok"], "F6 first sync: " + str(res["errors"]))
	_retitle(r, "fx000001", "SPÄHER")
	Store.write_text(ctrl + ".refuse", "")          # second step AND rollback refused
	res = await r.sync(false, _dav(port, "F6"))
	DirAccess.remove_absolute(ctrl + ".refuse")
	var msgs := "\n".join(PackedStringArray(res["errors"] + res["warnings"]))
	check(msgs.contains(".dmc-rename-") and msgs.contains("restores"), "F6: the failure names the temporary name: " + msgs)
	check(not msgs.contains("Changed on the server"), "F6: no misleading 412 line after the failed rename: " + msgs)
	check(FileAccess.file_exists(r.state.path_join(WebDavProvider.STRANDED_FILE)), "F6: the stranded temporary name is recorded")
	# next run: the note comes back under its new name, nothing hidden is left outside .trash
	res = await r.sync(false, _dav(port, "F6"))
	check(res["ok"], "F6 recovery run ok: " + str(res["errors"]))
	check("\n".join(PackedStringArray(res["warnings"])).contains("restored"), "F6: the restore is said in the log: " + str(res["warnings"]))
	check(not FileAccess.file_exists(r.state.path_join(WebDavProvider.STRANDED_FILE)), "F6: record cleared after the restore")
	var names := _all(remote)
	check(not _outside_trash(names).contains("dmc-rename"), "F6: no temporary copy left: " + str(names))
	var files := Array(DirAccess.get_files_at(remote.path_join("Notes/goblins")))
	files.sort()
	eq(files, ["Andere.md", "SPÄHER.md"], "F6: the note has its new name, nothing lost")
	eq(r.locals().size(), 2, "F6: both notes still local")
	check(SyncEngine.read_file(remote.path_join("Notes/goblins/SPÄHER.md")).contains("Eins"), "F6: content intact")
	res = await r.sync(false, _dav(port, "F6"))
	eq([res["pushed"], res["pulled"], res["deleted"], res["moved"], res["conflicts"]], [0, 0, 0, 0, 0], "F6: stable afterwards")
	# a stale hidden copy NEXT TO the visible note (old version's left-over) goes into .trash
	Store.write_text(remote.path_join("Notes/goblins/.dmc-rename-1380487-ANDERE.md"), "alt\n")
	res = await r.sync(false, _dav(port, "F6"))
	check(res["ok"], "F6 stale copy run ok: " + str(res["errors"]))
	names = _all(remote)
	check(not _outside_trash(names).contains("dmc-rename") and "\n".join(names).contains(".trash/Notes/goblins/.dmc-rename-1380487-ANDERE.md"), "F6: stale copy moved into .trash: " + str(names))
	check("\n".join(PackedStringArray(res["warnings"])).contains(".trash"), "F6: the cleanup is said in the log")
	# a temporary name younger than leftover_age is left alone (a rename running on another device)
	var young := ".dmc-rename-%d.000001-NEU.md" % int(Time.get_unix_time_from_system())
	Store.write_text(remote.path_join("Notes/goblins/" + young), "x\n")
	var p := _dav(port, "F6")
	p.leftover_age = 120
	var lr: Dictionary = p.list_remote()
	check(FileAccess.file_exists(remote.path_join("Notes/goblins/" + young)) and (lr["warnings"] as Array).is_empty(), "F6: a young temporary name is not touched")
	p.client.close()
	DirAccess.remove_absolute(remote.path_join("Notes/goblins/" + young))


func _test_file_rename_lost(port: int, ctrl: String) -> void:
	var remote := _tmp.path_join("dav/F6b")
	var r = _rig(remote)
	r.add_in("goblins", "fx000011", "Späher", "Eins\n")
	r.add_in("goblins", "fx000012", "Andere", "Zwei\n")
	await r.sync(false, _dav(port, "F6b"))
	_retitle(r, "fx000011", "SPÄHER")
	Store.write_text(ctrl + ".die", "")             # step 1 done, answer lost
	var res: Dictionary = await r.sync(false, _dav(port, "F6b"))
	DirAccess.remove_absolute(ctrl + ".die")
	check(res["ok"], "F6b: a lost answer of step 1 is recognised, the rename completes: " + str(res["errors"]) + str(res["warnings"]))
	var files := Array(DirAccess.get_files_at(remote.path_join("Notes/goblins")))
	files.sort()
	eq(files, ["Andere.md", "SPÄHER.md"], "F6b: renamed in the same run")
	check(not _outside_trash(_all(remote)).contains("dmc-rename"), "F6b: no temporary copy left: " + str(_all(remote)))
	res = await r.sync(false, _dav(port, "F6b"))
	eq([res["pushed"], res["pulled"], res["deleted"], res["moved"], res["conflicts"]], [0, 0, 0, 0, 0], "F6b: stable")


func _test_folder_rename_lost(port: int, ctrl: String) -> void:
	var remote := _tmp.path_join("dav/F7")
	var r = _rig(remote)
	r.add_in("goblins", "fx000021", "Späher", "Eins\n")
	r.add_in("goblins", "fx000022", "Häuptling", "Zwei\n")
	await r.sync(false, _dav(port, "F7"))
	FolderProvider.rename_dir_case(r.ws.path_join("notes"), "goblins", "Goblins")
	Store.write_text(ctrl + ".die", "")
	var res: Dictionary = await r.sync(false, _dav(port, "F7"))
	DirAccess.remove_absolute(ctrl + ".die")
	check(res["ok"] and (res["warnings"] as Array).is_empty(), "F7: no HTTP 404 warnings after a lost answer: " + str(res["errors"]) + str(res["warnings"]))
	eq(Array(DirAccess.get_directories_at(remote.path_join("Notes"))), ["Goblins"], "F7: the folder has the new case in the same run")
	check(not "\n".join(_all(remote)).contains("dmc-rename"), "F7: no temporary folder left: " + str(_all(remote)))
	eq(Array(DirAccess.get_files_at(remote.path_join("Notes/Goblins"))).size(), 2, "F7: both notes inside")
	res = await r.sync(false, _dav(port, "F7"))
	eq([res["pushed"], res["pulled"], res["deleted"], res["moved"], res["conflicts"]], [0, 0, 0, 0, 0], "F7: stable")


## The provider-side check for an answer lost on a FRESH connection (code 0, nothing re-sent).
func _test_moved_anyway(port: int) -> void:
	var base := _tmp.path_join("dav/F7b")
	Store.ensure_dir(base.path_join("a"))
	Store.write_text(base.path_join("a/x.md"), "x\n")
	var p := _dav(port, "F7b")
	DirAccess.rename_absolute(base.path_join("a/x.md"), base.path_join("a/.tmp-x.md"))      # the server did it, the answer got lost
	check(p._moved_anyway({"code": 0}, "a/x.md", "a/.tmp-x.md"), "a lost answer of a MOVE that happened counts as done")
	check(not p._moved_anyway({"code": 0}, "a/.tmp-x.md", "a/y.md"), "… but not when the source is still there")
	check(not p._moved_anyway({"code": 403}, "a/x.md", "a/.tmp-x.md"), "… and only for lost answers (code 0)")
	p.client.close()
