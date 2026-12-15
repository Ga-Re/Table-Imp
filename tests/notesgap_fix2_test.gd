extends Node
## Wave 8 (notesgap-fix, review round 2): regression tests for G1 / G2 (docs/reports/wave8-notesgap-fix.md).
##   G1  the lossless mention form must hold in EVERY context: next to another mention, after a letter / digit / "@",
##       before a date mention, inside a link label, on a line with a link whose label is a URL ([https://…](…), [www.…](…)).
##       Exactly the reviewer's cases (users Anna / Anna Schmidt / Bob) + 10 simulator round trips each.
##   G2  the user capability granted (or a /users lookup recovering after a 429) while the GM has an unsynced local edit on
##       the mention line: no conflict, the edit reaches Notion, the mention stays. Same for the upgrade of an old plain
##       "@user" note and of notes written with the older (form 2) rendering. A real edit in Notion still conflicts.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesgap_fix2_test.gd

const NG := preload("res://tests/notesgap_test.gd")
const A := "1a2b3c4d-0000-4000-8000-00000000aaaa"
const B := "1a2b3c4d-0000-4000-8000-00000000bbbb"
const C := "1a2b3c4d-0000-4000-8000-00000000cccc"
const X := "1a2b3c4d-0000-4000-8000-00000000dddd"       # unknown user

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a).substr(0, 600), JSON.stringify(b).substr(0, 600)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-notesgapfix2-%d" % (randi() % 100000000))
	_test_g1_cases()
	_test_g1_to_notion()
	_test_g1_api()
	_test_g1_pathological()
	await _test_g2("denied")
	await _test_g2("busy")
	await _test_g2_other_line()
	await _test_g2_remote_changed()
	await _test_g2_upgrade_plain_user()
	await _test_g2_upgrade_form2("users-0-f2")
	await _test_g2_upgrade_form2("")
	OS.execute("rm", ["-rf", _tmp])
	print("notesgap_fix2_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


static func m(id: String) -> String:
	return "<mention url=\"user://%s\"/>" % id


static func users3() -> Dictionary:
	return {NotionMd.user_key(A): "Anna", NotionMd.user_key(B): "Anna Schmidt", NotionMd.user_key(C): "Bob"}


static func ids(md: String) -> Array:
	var out := []
	for r in RegEx.create_from_string("user://([0-9a-fA-F-]{8,40})").search_all(md):
		out.append(NotionMd.user_key(r.get_string(1)))
	return out

# ================================================================ G1

## Notion page -> local -> Notion keeps every person mention (ids, order), also after 10 simulator round trips;
## the local text is a fixed point of from_notion and of the round trip.
func _keeps(src: String, users: Dictionary, label: String) -> String:
	var want := ids(src)
	var local := NotionMd.from_notion(src, users)
	eq(ids(NotionMd.to_notion(local, users)), want, "G1 %s: mentions kept on push (local %s)" % [label, JSON.stringify(local)])
	var cur := local
	for r in 10:
		cur = NotionMd.from_notion(NG.notion_sim(NotionMd.to_notion(cur, users)), users)
	eq(cur, local, "G1 %s: 10 round trips stable" % label)
	eq(ids(NotionMd.to_notion(cur, users)), want, "G1 %s: mentions after 10 round trips" % label)
	eq(NotionMd.from_notion(local, users), local, "G1 %s: from_notion idempotent" % label)
	return local


func _test_g1_cases() -> void:
	var u := users3()
	var cases := {
		"adjacent A+C": "Treffen %s%s morgen" % [m(A), m(C)],
		"adjacent C+A": "%s%s" % [m(C), m(A)],
		"labelled adjacent": "<mention url=\"user://%s\">Anna</mention><mention url=\"user://%s\">Bob</mention>" % [A, C],
		"adjacent unknown+A": "%s%s" % [m(X), m(A)],
		"adjacent A+unknown": "%s%s" % [m(A), m(X)],
		"word before": "Hallo%s da" % m(A),
		"digit before": "Runde 5%s" % m(C),
		"escaped underscore before": "snake\\_%s" % m(C),
		"at sign before": "@%s" % m(C),
		"A + date": "%s<mention-date start=\"2026-12-11\"/>" % m(A),
		"bold then letter": "<b>%s</b>s" % m(A),
		"inside a link label": "[Treffen %s](https://x.example)" % m(C),
		"URL label": "Siehe [https://x.example/karte](https://x.example/karte) – frag %s" % m(A),
		"www label": "Siehe [www.example.com](https://www.example.com) – frag %s" % m(A),
		"URL label, two mentions": "%s: [https://x.example/a](https://x.example/a) und %s" % [m(C), m(B)],
		"bare URL right before": "https://x.example/karte%s" % m(A),
		"formatted label": "<mention url=\"user://%s\"><b>Anna</b></mention> kam" % A,
		"table row": "| %s%s | Runde 5%s |" % [m(A), m(C), m(B)],
		"list item": "- %s%s bringen Karten" % [m(C), m(A)],
	}
	for k: String in cases:
		var local := _keeps(cases[k], u, k)
		# the rich editor rewrites the Markdown when the GM edits there: the mentions must survive that too
		var doc := RichDocument.new()
		doc.set_markdown(local)
		var canon := doc.get_canonical_markdown()
		eq(ids(NotionMd.to_notion(canon, u)), ids(cases[k]), "G1 %s: mentions survive the rich editor (%s)" % [k, JSON.stringify(canon)])
	# controls: where plain "@Name" is safe it stays plain (readable notes)
	eq(_keeps("%s %s" % [m(A), m(C)], u, "space separated"), "@Anna @Bob", "control: space separated stays plain")
	eq(_keeps("Siehe [Karte](https://x.example/karte) – frag %s" % m(A), u, "word label"), "Siehe [Karte](https://x.example/karte) – frag @Anna", "control: word label")
	eq(_keeps("Siehe [https://x.example/karte](https://x.example/karte) – frag %s" % m(A), u, "URL label"),
		"Siehe [https://x.example/karte](https://x.example/karte) – frag @Anna", "URL label: plain @Anna now maps back")
	# the reviewer's adjacent cases: only the mention that needs it is written as a link
	eq(NotionMd.from_notion("%s%s" % [m(A), m(C)], u), "@Anna[@Bob](notion-user:%s)" % C, "adjacent: second one as link")
	eq(NotionMd.from_notion("Hallo%s da" % m(A), u), "Hallo[@Anna](notion-user:%s) da" % A, "letter before: link")
	eq(NotionMd.from_notion("%s<mention-date start=\"2026-12-11\"/>" % m(A), u), "[@Anna](notion-user:%s)2026-12-11" % A, "date after: link")


func _test_g1_to_notion() -> void:
	var u := users3()
	# the bare-URL rule no longer runs inside a link label (it used to swallow "](…)" and keep the label open)
	eq(NotionMd.to_notion("Siehe [https://x.example/karte](https://x.example/karte) – frag @Anna", u),
		"Siehe [https://x.example/karte](https://x.example/karte) – frag " + m(A), "URL label closes: later @Anna is a mention")
	eq(NotionMd.to_notion("Siehe [www.example.com](https://www.example.com) – frag @Anna", u),
		"Siehe [www.example.com](https://www.example.com) – frag " + m(A), "www label closes")
	eq(NotionMd.to_notion("[https://m.example/@Anna](https://m.example/@Anna)", u), "[https://m.example/@Anna](https://m.example/@Anna)", "no mention inside the URL label")
	# a link-form mention right after a URL / inside a link label is still the person
	eq(NotionMd.to_notion("https://x.example/[@Anna](notion-user:%s)" % A, u), "https://x.example/" + m(A), "link form after a bare URL")
	eq(NotionMd.to_notion("[Treffen [@Bob](notion-user:%s)](https://x.example)" % C, u), "[Treffen %s](https://x.example)" % m(C), "link form inside a link label")
	# the earlier fixes stay
	for keep in ["[Mastodon](https://mastodon.example/@Anna)", "<https://x.example/@Anna>", "www.example.com/@Anna", "`@Anna`"]:
		eq(NotionMd.to_notion(keep, u), keep, "still no mention inside: " + keep)


func _test_g1_api() -> void:
	var u := users3()
	var ka := NotionMd.user_key(A)
	eq(NotionMd.mention_text(ka, "", u, " kam"), "@Anna", "mention_text: plain where safe")
	eq(NotionMd.mention_text(ka, "", u, " Schmidt kam"), "[@Anna](notion-user:%s)" % A, "mention_text: longer name follows")
	eq(NotionMd.mention_text(ka, "", u, "@Bob"), "[@Anna](notion-user:%s)" % A, "mention_text: rest starts with @")
	eq(NotionMd.mention_text(ka, "", u, "2026-12-11"), "[@Anna](notion-user:%s)" % A, "mention_text: digit follows")
	eq(NotionMd.mention_text(NotionMd.user_key(X), "", u, ""), "[@user](notion-user:%s)" % X, "mention_text: unknown")
	eq(NotionMd.mention_text("123", "", {"123": "Gabi"}, " da"), "@Gabi", "mention_text: no Notion id -> plain as before")


func _test_g1_pathological() -> void:
	# 100 adjacent mentions on one line: lossless (the check is capped, the rest stays in the link form) and fast
	var u := users3()
	var src := ""
	for k in 100:
		src += m([A, B, C][k % 3])
	var t0 := Time.get_ticks_msec()
	var local := NotionMd.from_notion(src, u)
	var dt := Time.get_ticks_msec() - t0
	eq(ids(NotionMd.to_notion(local, u)), ids(src), "100 adjacent mentions kept")
	check(dt < 2000, "100 adjacent mentions converted in %d ms" % dt)
	print("PERF 100 adjacent mentions on one line: %d ms" % dt)

# ================================================================ G2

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


func _edit(r: RefCounted, title: String, from: String, to: String) -> void:
	var path: String = r.path_of(title)
	var n := SyncEngine.parse_note(SyncEngine.read_file(path))
	check(str(n["body"]).contains(from), "edit target found: " + from)
	n["body"] = str(n["body"]).replace(from, to)
	Store.write_text(path, SyncEngine.compose_note(n))


## The reviewer's case: denied (or /users rate limited) -> local edit on the mention line -> grant -> next sync.
func _test_g2(mode: String) -> void:
	var r = _nrig("g2-" + mode)
	var api = NG.FakeNotion.new()
	api.names = {A: "Anna Schmidt"}
	api.user_mode = mode
	api.pages["p1"] = {"title": "Treffen", "content": "Mit %s heute am Brunnen\n\nZweite Zeile" % m(A), "edited": 0}
	await r.sync(api)
	eq(r.body_of("Treffen"), "Mit [@user](notion-user:%s) heute am Brunnen\n\nZweite Zeile" % A, "G2 %s: run 1 lossless @user" % mode)
	_edit(r, "Treffen", "heute", "morgen")
	var p2 = _next(api)
	p2.user_mode = "ok"
	var res: Dictionary = await r.sync(p2)
	eq([res["conflicts"], res["pushed"]], [0, 1], "G2 %s: no conflict, the local edit is pushed (errors %s)" % [mode, res["errors"]])
	eq(str(p2.pages["p1"]["content"]), "Mit %s morgen am Brunnen\n\nZweite Zeile" % m(A), "G2 %s: Notion has the edit and the mention" % mode)
	eq(r.body_of("Treffen"), "Mit @Anna Schmidt morgen am Brunnen\n\nZweite Zeile", "G2 %s: local shows the name and the edit" % mode)
	await _stable(r, p2, "G2 " + mode)


## The edit is on another line (lossy providers never line-merge, so this conflicted too).
func _test_g2_other_line() -> void:
	var r = _nrig("g2-other")
	var api = NG.FakeNotion.new()
	api.names = {A: "Anna"}
	api.user_mode = "denied"
	api.pages["p1"] = {"title": "Treffen", "content": "Mit %s heute\n\nZweite Zeile" % m(A), "edited": 0}
	await r.sync(api)
	_edit(r, "Treffen", "Zweite Zeile", "Zweite Zeile, ergänzt")
	var p2 = _next(api)
	p2.user_mode = "ok"
	var res: Dictionary = await r.sync(p2)
	eq([res["conflicts"], res["pushed"]], [0, 1], "G2 other line: no conflict")
	eq(str(p2.pages["p1"]["content"]), "Mit %s heute\n\nZweite Zeile, ergänzt" % m(A), "G2 other line: Notion")
	eq(r.body_of("Treffen"), "Mit @Anna heute\n\nZweite Zeile, ergänzt", "G2 other line: local")


## Somebody ALSO edited the page in Notion: that is a real conflict and stays one (no silent word merge).
func _test_g2_remote_changed() -> void:
	var r = _nrig("g2-remote")
	var api = NG.FakeNotion.new()
	api.names = {A: "Anna"}
	api.user_mode = "denied"
	api.pages["p1"] = {"title": "Treffen", "content": "Mit %s heute am Brunnen" % m(A), "edited": 0}
	await r.sync(api)
	_edit(r, "Treffen", "heute", "morgen")
	var p2 = _next(api)
	p2.user_mode = "ok"
	p2.touch("p1")
	p2.pages["p1"]["content"] = "Mit %s heute am Tor" % m(A)
	var res: Dictionary = await r.sync(p2)
	eq(res["conflicts"], 1, "G2 remote edited too: still a conflict")
	eq(str(p2.pages["p1"]["content"]), "Mit %s heute am Tor" % m(A), "G2 remote edited too: Notion untouched")
	check(r.body_of("Treffen").contains("morgen"), "G2 remote edited too: local edit kept")


## A note from the version before notesgap-fix: plain "@user" in note and base, then an edit on that line.
func _test_g2_upgrade_plain_user() -> void:
	var r = _nrig("g2-upgrade")
	var api = NG.FakeNotion.new()
	api.user_mode = "denied"
	api.names = {A: "Anna"}
	api.pages["p1"] = {"title": "Treffen", "content": "Mit %s heute" % m(A), "edited": 0}
	await r.sync(api)
	_to_old_state(r, "[@user](notion-user:%s)" % A, "@user", "denied")
	eq(r.body_of("Treffen"), "Mit @user heute", "old lossy form prepared")
	_edit(r, "Treffen", "heute", "morgen")
	var p2 = _next(api)
	var res: Dictionary = await r.sync(p2)
	eq([res["conflicts"], res["pushed"]], [0, 1], "G2 upgrade (still denied): no conflict, edit pushed (errors %s)" % [res["errors"]])
	eq(str(p2.pages["p1"]["content"]), "Mit %s morgen" % m(A), "G2 upgrade: the mention survives the old plain @user")
	eq(r.body_of("Treffen"), "Mit [@user](notion-user:%s) morgen" % A, "G2 upgrade: id back locally")


## Notes written with the form-2 rendering ("@Anna@Bob" lost the second mention), or by wave 7 (no token at all):
## read once more after the update, a local edit on that line keeps both mentions.
func _test_g2_upgrade_form2(rr: String) -> void:
	var r = _nrig("g2-form2" + rr)
	var api = NG.FakeNotion.new()
	api.names = {A: "Anna", C: "Bob"}
	api.pages["p1"] = {"title": "Treffen", "content": "Mit %s%s heute" % [m(A), m(C)], "edited": 0}
	await r.sync(api)
	_to_old_state(r, "@Anna[@Bob](notion-user:%s)" % C, "@Anna@Bob", rr)
	_edit(r, "Treffen", "heute", "morgen")
	var p2 = _next(api)
	var res: Dictionary = await r.sync(p2)
	eq([res["conflicts"], res["pushed"]], [0, 1], "G2 form 2 (%s): no conflict, edit pushed" % rr)
	eq(str(p2.pages["p1"]["content"]), "Mit %s%s morgen" % [m(A), m(C)], "G2 form 2 (%s): both mentions kept in Notion" % rr)
	await _stable(r, p2, "G2 form 2 (%s)" % rr)


## The two runs after a push: nothing to do (the first one reads the page once, as after every Notion push: the
## read-back carries no edit time), the second one reads nothing.
func _stable(r: RefCounted, api: Variant, label: String) -> void:
	var p3 = _next(api)
	var res: Dictionary = await r.sync(p3)
	eq([res["conflicts"], res["pushed"], res["pulled"]], [0, 0, 0], label + ": nothing to do afterwards")
	var p4 = _next(p3)
	res = await r.sync(p4)
	eq([res["conflicts"], res["pushed"], res["pulled"], p4.count("GET /pages/"), p4.count("GET /users/")], [0, 0, 0, 0, 0], label + ": stable, no reads")


## Rewrite note + base copy + state the way an older version left them (text `now` was `old`, read under token `rr`).
func _to_old_state(r: RefCounted, now: String, old: String, rr: String) -> void:
	var id := ""
	for k in r.locals():
		id = str(k)
	var lp: String = r.path_of("Treffen")
	check(SyncEngine.read_file(lp).contains(now), "state prep: local holds " + now)
	Store.write_text(lp, SyncEngine.read_file(lp).replace(now, old))
	var bp: String = r.state.path_join("base").path_join(id + ".md")
	Store.write_text(bp, SyncEngine.read_file(bp).replace(now, old))
	var stp: String = r.state.path_join("state.json")
	var st: Dictionary = Store.read_json(stp, {})
	var bh := SyncEngine.hash_text(SyncEngine.read_file(bp))
	if rr.is_empty():
		(st["notes"][id] as Dictionary).erase("rr")         # wave 7: no token stored at all
	else:
		st["notes"][id]["rr"] = rr
	for k in ["base_hash", "rbase_hash", "r_hash"]:
		st["notes"][id][k] = bh
	st["notes"][id]["l_hash"] = ""
	Store.write_json(stp, st)
