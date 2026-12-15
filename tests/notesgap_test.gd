extends Node
## Wave 8 (notesgap): regression tests for the closed notes-sync gaps.
##   1  <sup>/<sub>: formatting and a TYPED literal tag stay apart through Notion (10 round trips)
##   2  Notion person mentions: names via GET /v1/users/{id} (cached per target), "@user" + one target notice without
##      the capability, re-read once the capability is granted, "@Name" goes back as a mention
##   3  case-only folder renames: WebDAV (case-insensitive fixture server, rollback), cloud folder, Joplin, local
##      notes folder (NotesOps.rename_folder), remote case rename followed locally
##   4  WebDAV prunes directories emptied by moves, request statistics in the sync log, Notion <a href> → [x](url)
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesgap_test.gd

const ST := preload("res://tests/sync_test.gd")
const FakeGitHub := preload("res://tests/notesgap_github_fake.gd")
const USER := "gm"
const PASS := "Geheim 1"
const WJ := "⁠"
const UID1 := "1a2b3c4d-0000-4000-8000-00000000aaaa"
const UID2 := "1a2b3c4d-0000-4000-8000-00000000bbbb"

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
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a).substr(0, 500), JSON.stringify(b).substr(0, 500)])


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-notesgap-%d" % (randi() % 100000000))
	_test_sup_sub()
	_test_mentions_static()
	_test_anchor()
	_test_preview_emphasis()
	await _test_mentions_provider()
	await _test_mentions_denied()
	await _test_folder_case()
	_test_local_case()
	await _test_joplin_case()
	_test_stats_format()
	await _test_github_batch()
	await _test_github_rollback()
	await _test_github_empty_repo()
	var port := 21000 + randi() % 20000
	if not _start_server(port, _tmp.path_join("dav"), ["--ci"]):
		check(false, "the local WebDAV test server could not be started (python3 missing?)")
	else:
		await _test_webdav_case(port, _tmp.path_join("dav"))
		_test_webdav_prune(port, _tmp.path_join("dav"))
		if _start_server(port + 1, _tmp.path_join("dav2"), ["--ci", "--refuse-move-to", "Goblins"]):
			_test_webdav_rollback(port + 1, _tmp.path_join("dav2"))
		else:
			check(false, "second WebDAV test server did not start")
		_test_digest_static()
		for k in 2:
			var alg: String = ["SHA-256", "MD5-sess"][k]
			if _start_server(port + 2 + k, _tmp.path_join("dig%d" % k), ["--digest", alg, "--stale-after", "3"]):
				_test_digest(port + 2 + k, alg)
			else:
				check(false, "Digest WebDAV test server did not start (%s)" % alg)
		_test_tls(port + 4)
	for pid in _pids:
		OS.kill(pid)
	OS.execute("rm", ["-rf", _tmp])
	print("notesgap_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ 1: sup / sub

## What Notion stores and returns for our input (API v2): a backslash-escaped "<" and any tag Notion does not know
## (<sup>, <sub>, …) are saved as literal text; a literal "<" before a letter or "/" comes back escaped.
static func notion_sim(input: String) -> String:
	const LT := ""
	var known := RegEx.create_from_string("^</?(?:b|i|s|u|span|mention|date|br|code)(?:[\\s/>])")
	var stored := ""
	var i := 0
	while i < input.length():
		var c := input[i]
		if c == "`":
			var e := input.find("`", i + 1)
			if e > 0:
				stored += input.substr(i, e - i + 1)
				i = e + 1
				continue
		if c == "\\" and i + 1 < input.length() and input[i + 1] == "<":
			stored += LT
			i += 2
			continue
		if c == "<":
			stored += "<" if known.search(input.substr(i, 12)) != null else LT
			i += 1
			continue
		stored += c
		i += 1
	var out := ""
	for k in stored.length():
		if stored[k] == LT:
			var nx := stored[k + 1] if k + 1 < stored.length() else " "
			out += "\\<" if RegEx.create_from_string("[A-Za-z/]").search(nx) != null else "<"
		else:
			out += stored[k]
	return out


func _test_sup_sub() -> void:
	var md := "H<sub>2</sub>O und x<sup>2</sup> – getippt: \\<sup>wörtlich\\</sup> und \\<sub> sowie `<sup>` im Code"
	var sent := NotionMd.to_notion(md)
	check(sent.contains("\\<" + WJ + "sup>wörtlich\\<" + WJ + "/sup>"), "typed literal tags carry the word joiner: " + sent)
	check(sent.contains("<sub>2</sub>") and sent.contains("x<sup>2</sup>"), "formatting is sent as the tag: " + sent)
	check(sent.contains("`<sup>`"), "code span untouched: " + sent)
	var back := notion_sim(sent)
	check(back.contains("\\<sup>2\\</sup>") and back.contains("<" + WJ + "sup>wörtlich"), "Notion's answer differs for the two cases: " + back)
	var cur := md
	for round in 10:
		cur = NotionMd.from_notion(notion_sim(NotionMd.to_notion(cur)))
		eq(cur, md, "sup/sub round trip %d" % (round + 1))
	# the one-time repair of base copies / notes must not reinterpret a typed literal as Notion's escaped formatting
	var np := NotionProvider.new({})
	eq(np.repair_form("# T\n\n" + md), "# T\n\n" + md, "repair_form keeps typed literal tags")
	eq(np.repair_note("T", md)["changed"], false, "repair_note keeps typed literal tags")
	check(not NotionMd.has_notion_markup(md), "typed literal tags are clean Markdown")
	# other answer forms Notion might choose for the marked literal
	eq(NotionMd.from_notion("a <" + WJ + "sup>b<" + WJ + "/sup>"), "a \\<sup>b\\</sup>", "unescaped joiner form")
	eq(NotionMd.from_notion("a &lt;" + WJ + "sub&gt;b"), "a \\<sub>b", "entity joiner form")
	eq(NotionMd.from_notion("\\<sup>2\\</sup>"), "<sup>2</sup>", "the unmarked form is still formatting")
	# the preview shows the literal as text and the formatting as superscript
	var bb := Markdown.to_bbcode(md)
	check(bb.contains("&lt;sup&gt;wörtlich") or bb.contains("[lb]") or bb.contains("<sup>wörtlich"), "preview shows the typed tag as text: " + bb)

# ================================================================ 2: mentions (pure)

func _test_mentions_static() -> void:
	var users := {NotionMd.user_key(UID1): "Anna Schmidt"}
	var tag1 := "<mention url=\"user://%s\"/>" % UID1
	eq(NotionMd.user_key("user://" + UID1.to_upper()), UID1.replace("-", ""), "user_key: no dashes, lower case")
	eq(Array(NotionMd.user_mentions("x %s y <mention-user url=\"user://%s\"/> %s" % [tag1, UID2, tag1])), [NotionMd.user_key(UID1), NotionMd.user_key(UID2)], "user_mentions: ids once each")
	eq(NotionMd.from_notion(tag1 + " sagt hallo", users), "@Anna Schmidt sagt hallo", "self-closing mention with a known name")
	# notesgap-fix: unresolved / ambiguous mentions keep their id locally (lossless link form, see NotionMd.mention_text)
	eq(NotionMd.from_notion(tag1 + " sagt hallo"), "[@user](notion-user:%s) sagt hallo" % UID1, "unknown name -> @user, id kept")
	eq(NotionMd.from_notion("<mention url=\"user://%s\"></mention> x" % UID1, users), "@Anna Schmidt x", "empty label -> looked-up name")
	eq(NotionMd.from_notion("<mention url=\"user://%s\">@Anna</mention> x" % UID1), "[@Anna](notion-user:%s) x" % UID1, "label with @ is not doubled")
	eq(NotionMd.from_notion("<mention url=\"user://%s\">Gabi</mention> sagt" % UID1, users), "[@Gabi](notion-user:%s) sagt" % UID1, "label of Notion wins")
	eq(NotionMd.from_notion("Siehe <mention url=\"https://www.notion.so/abc123\">Burg</mention>", users), "Siehe [Burg](https://www.notion.so/abc123)", "page mention still a link")
	eq(NotionMd.from_notion("Am <mention-date start=\"2026-12-10\"/> und <date start=\"2026-12-11\" end=\"2026-12-12\"/>"), "Am 2026-12-10 und 2026-12-11 – 2026-12-12", "dates still text")
	# back to Notion
	eq(NotionMd.to_notion("@Anna Schmidt kommt", users), tag1 + " kommt", "@Name -> mention")
	eq(NotionMd.to_notion("Mit @Anna Schmidt.", users), "Mit " + tag1 + ".", "punctuation after the name")
	for keep in ["mail@Anna Schmidt", "`@Anna Schmidt`", "[@Anna Schmidt](https://x.example)", "@Anna Schmidtke", "\\@Anna Schmidt", "@user"]:
		eq(NotionMd.to_notion(keep, users), keep, "not turned into a mention: " + keep)
	var twins := {NotionMd.user_key(UID1): "Anna", NotionMd.user_key(UID2): "Anna"}
	eq(NotionMd.to_notion("@Anna", twins), "@Anna", "a name two users share stays text")
	var md := "Treffen mit @Anna Schmidt und @user.\n\n- @Anna Schmidt bringt Karten"
	var cur := md
	for round in 10:
		cur = NotionMd.from_notion(notion_sim(NotionMd.to_notion(cur, users)), users)
		eq(cur, md, "mention round trip %d" % (round + 1))


func _test_anchor() -> void:
	eq(NotionMd.from_notion("Siehe <a href=\"https://x.example/a b\">die <b>Karte</b></a>."), "Siehe [die **Karte**](https://x.example/a%20b).", "<a href> -> Markdown link")
	eq(NotionMd.from_notion("<a href=\"javascript:alert(1)\">Text</a>"), "Text", "unsafe href: only the text")
	eq(NotionMd.from_notion("offen <a href=\"https://x.example\">ohne Ende"), "offen <a href=\"https://x.example\">ohne Ende", "unpaired <a> stays literal")
	var once := NotionMd.from_notion("<a href=\"https://x.example\">x</a>")
	eq(NotionMd.from_notion(once), once, "idempotent")

# ================================================================ 4: preview emphasis (CommonMark pairing)

func _test_preview_emphasis() -> void:
	var cases := {
		"**a*b***": "[b]a[i]b[/i][/b]",
		"*a **b***": "[i]a [b]b[/b][/i]",
		"***x***": "[b][i]x[/i][/b]",
		"**Bold *and italic***": "[b]Bold [i]and italic[/i][/b]",
		"**a** und *b*": "[b]a[/b] und [i]b[/i]",
		"a ** b ** c": "a ** b ** c",
		"5 * 3 * 2 = 30": "5 * 3 * 2 = 30",
		"snake_case_name": "snake_case_name",
		"_kursiv_ und __fett__": "[i]kursiv[/i] und [b]fett[/b]",
		"**Achtung**<i>!</i>": "[b]Achtung[/b][i]![/i]",
		"~~weg~~ *x*": "[s]weg[/s] [i]x[/i]",
		"*(*<b>Hinweis</b>*)*": "[i]([/i][b]Hinweis[/b][i])[/i]",
	}
	for md: String in cases:
		eq(Markdown.inline(md), cases[md], "preview of " + md)
	eq(Markdown.inline("H<sub>2</sub>O, x<sup>2</sup>, 10<sup>-3</sup>"), "H₂O, x², 10⁻³", "simple sup/sub as raised / lowered characters")
	check(Markdown.inline("E<sup>Wort</sup>").contains("[font_size="), "other sup content shown smaller")
	eq(Markdown.plain_inline("H<sub>2</sub>O und E<sup>Wort</sup> und \\<sup>2\\</sup>"), "H₂O und EWort und <sup>2</sup>", "snippets: H₂O, literal tag stays")
	# the snippets strip exactly what the preview renders
	eq(Markdown.plain_inline("**a*b***"), "ab", "snippet of **a*b***")
	eq(Markdown.plain_inline("Preis: 5 € *"), "Preis: 5 € *", "literal star kept in snippets")

# ================================================================ 2: mentions (provider + engine)

class FakeNotion:
	extends NotionProvider
	var pages := {}             # id -> {title, content, edited}
	var clock := 0
	var calls: Array[String] = []
	var user_mode := "ok"       # ok | denied | busy (429)
	var names := {}             # dashed id -> name (others: 404)

	func _init() -> void:
		super({"token": "secret", "data_source_id": "1a2b3c4d00004000800000000000abcd"})

	func page_obj(id: String) -> Dictionary:
		var p: Dictionary = pages[id]
		return {"object": "page", "id": id, "last_edited_time": Time.get_datetime_string_from_unix_time(1767225600 + int(p["edited"]) * 120) + ".000Z",
			"properties": {"Name": {"type": "title", "title": [{"plain_text": p["title"]}]}, "Folder": {"type": "rich_text", "rich_text": []}}}

	func touch(id: String) -> void:
		clock += 1
		pages[id]["edited"] = clock

	func count(prefix: String) -> int:
		var n := 0
		for c in calls:
			if c.begins_with(prefix):
				n += 1
		return n

	func _call(req: Dictionary) -> Dictionary:
		var url := str(req["url"]).trim_prefix(API)
		var method := int(req["method"])
		var body: Variant = JSON.parse_string(str(req.get("body", ""))) if not str(req.get("body", "")).is_empty() else null
		calls.append("%s %s" % ["GET" if method == HTTPClient.METHOD_GET else "W", url])
		var ok := func(data: Variant) -> Dictionary: return {"ok": true, "code": 200, "data": data, "error": ""}
		if url.begins_with("/users/"):
			if user_mode == "denied":
				return {"ok": false, "code": 403, "data": {"object": "error", "code": "restricted_resource"}, "error": "403"}
			if user_mode == "busy":              # notesgap-fix: rate limited even after the retries
				return {"ok": false, "code": 429, "data": {"object": "error", "code": "rate_limited"}, "error": "429"}
			var uid := url.trim_prefix("/users/")
			if names.has(uid):
				return ok.call({"object": "user", "id": uid, "type": "person", "name": names[uid]})
			return {"ok": false, "code": 404, "data": {"object": "error", "code": "object_not_found"}, "error": "404"}
		if url.ends_with("/query"):
			var res: Array = []
			for id in pages:
				res.append(page_obj(id))
			return ok.call({"object": "list", "results": res, "has_more": false, "next_cursor": null})
		if url.begins_with("/data_sources/"):
			return ok.call({"object": "data_source", "title": [], "properties": {"Name": {"type": "title"}, "Folder": {"type": "rich_text"}}})
		var m := RegEx.create_from_string("^/pages/([^/?]+)(/markdown)?").search(url)
		if m == null or not pages.has(m.get_string(1)):
			return {"ok": false, "code": 404, "data": null, "error": "404"}
		var pid := m.get_string(1)
		if m.get_string(2) == "/markdown":
			if method == HTTPClient.METHOD_GET:
				return ok.call({"object": "page_markdown", "id": pid, "markdown": NotesGapSim.sim(str(pages[pid]["content"])), "truncated": false, "unknown_block_ids": []})
			pages[pid]["content"] = str(body["replace_content"]["new_str"])
			touch(pid)
			return ok.call({"object": "page_markdown"})
		return ok.call(page_obj(pid))


class NotesGapSim:
	static func sim(s: String) -> String:
		return (load("res://tests/notesgap_test.gd") as GDScript).call("notion_sim", s)


class NRig:
	var ws := ""
	var state := ""

	func locals() -> Dictionary:
		var out := {}
		for path in Store.walk(ws.path_join("notes"), PackedStringArray(["md"])):
			var n := SyncEngine.parse_note(SyncEngine.read_file(path), path.get_file().get_basename())
			out[n["id"]] = {"id": n["id"], "path": path, "title": n["title"], "type": n["type"], "campaign": "", "session": "", "scene": "", "folder": ""}
		return out

	func body_of(title: String) -> String:
		for id in locals():
			var loc: Dictionary = locals()[id]
			if loc["title"] == title:
				return str(SyncEngine.parse_note(SyncEngine.read_file(str(loc["path"])))["body"]).strip_edges()
		return "?"

	func path_of(title: String) -> String:
		for id in locals():
			if locals()[id]["title"] == title:
				return str(locals()[id]["path"])
		return ""

	func sync(p: FakeNotion) -> Dictionary:
		var e := SyncEngine.new()
		e.provider = p
		e.layout = SyncLayout.new({})
		e.workspace = ws
		e.state_dir = state
		e.locals = locals()
		return await e.run()


func _nrig(name: String) -> NRig:
	var r := NRig.new()
	r.ws = _tmp.path_join(name).path_join("ws")
	r.state = _tmp.path_join(name).path_join("state")
	Store.ensure_dir(r.ws.path_join("notes"))
	Store.ensure_dir(r.state)
	return r


## A fresh provider for each run (like NotesSync) sharing the fake workspace.
func _next(api: FakeNotion) -> FakeNotion:
	var p := FakeNotion.new()
	p.pages = api.pages
	p.clock = api.clock
	p.user_mode = api.user_mode
	p.names = api.names
	return p


func _test_mentions_provider() -> void:
	var r := _nrig("mentions")
	var api := FakeNotion.new()
	api.names = {UID1: "Anna Schmidt"}
	api.pages["p1"] = {"title": "Treffen", "content": "Treffen mit <mention url=\"user://%s\"/> heute" % UID1, "edited": 0}
	api.pages["p2"] = {"title": "Gäste", "content": "<mention url=\"user://%s\"/> und <mention url=\"user://%s\"/>" % [UID1, UID2], "edited": 0}
	var res := await r.sync(api)
	check(res["ok"], "first sync ok: " + str(res["errors"]))
	eq(r.body_of("Treffen"), "Treffen mit @Anna Schmidt heute", "name looked up")
	eq(r.body_of("Gäste"), "@Anna Schmidt und [@user](notion-user:%s)" % UID2, "unknown (removed) user stays @user (id kept)")
	eq(api.count("GET /users/"), 2, "each user looked up once (cached across pages)")
	eq((res.get("notices", []) as Array).size(), 0, "no notice when the capability is there")
	var cache: Variant = Store.read_json(r.state.path_join("notion_users.json"), {})
	check(cache is Dictionary and str(cache.get("users", {}).get(NotionMd.user_key(UID1), {}).get("name", "")) == "Anna Schmidt", "names cached per target: " + str(cache))
	# next run: the page changed in Notion, the name comes from the cache
	var p2 := _next(api)
	p2.touch("p1")
	p2.pages["p1"]["content"] = "Treffen mit <mention url=\"user://%s\"/> morgen" % UID1
	res = await r.sync(p2)
	eq(r.body_of("Treffen"), "Treffen mit @Anna Schmidt morgen", "pulled with the cached name")
	eq(p2.count("GET /users/"), 0, "no lookup for a cached name")
	# a local edit keeps the mention in Notion
	var path := r.path_of("Treffen")
	var n := SyncEngine.parse_note(SyncEngine.read_file(path))
	n["body"] = "Treffen mit @Anna Schmidt morgen\n\nNeu: Karten mitbringen\n"
	Store.write_text(path, SyncEngine.compose_note(n))
	var p3 := _next(p2)
	res = await r.sync(p3)
	eq(res["pushed"], 1, "local edit pushed")
	check(str(p3.pages["p1"]["content"]).contains("<mention url=\"user://%s\"/>" % UID1), "the mention is sent back, not plain text: " + str(p3.pages["p1"]["content"]))
	var p4 := _next(p3)
	res = await r.sync(p4)
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "stable afterwards")
	eq(r.body_of("Treffen"), "Treffen mit @Anna Schmidt morgen\n\nNeu: Karten mitbringen", "local text unchanged")


func _test_mentions_denied() -> void:
	var r := _nrig("denied")
	var api := FakeNotion.new()
	api.user_mode = "denied"
	api.names = {UID1: "Anna Schmidt"}
	api.pages["p1"] = {"title": "Treffen", "content": "Mit <mention url=\"user://%s\"/>" % UID1, "edited": 0}
	api.pages["p2"] = {"title": "Gäste", "content": "Auch <mention url=\"user://%s\"/>" % UID1, "edited": 0}
	var res := await r.sync(api)
	eq(r.body_of("Treffen"), "Mit [@user](notion-user:%s)" % UID1, "without the capability: @user (id kept)")
	eq(api.count("GET /users/"), 1, "one lookup; after the 403 no more")
	var notices: Array = res.get("notices", [])
	eq(notices.size(), 1, "the target status says it once (two pages)")
	check(notices.size() == 1 and str(notices[0]).contains("Read user information"), "notice names the capability: " + str(notices))
	eq((res["warnings"] as Array).count(NotionProvider.users_notice()), 1, "once in the log as well")
	# still denied: one probe, nothing read again
	var p2 := _next(api)
	res = await r.sync(p2)
	eq(p2.count("GET /users/"), 1, "one probe per run while denied")
	eq(p2.count("GET /pages/"), 0, "no page read again while denied")
	# the user granted the capability: the probe notices it, the pages with @user are read once more
	var p3 := _next(p2)
	p3.user_mode = "ok"
	res = await r.sync(p3)
	check(res["ok"], "sync ok after the grant: " + str(res["errors"]))
	eq(r.body_of("Treffen"), "Mit @Anna Schmidt", "name filled in after the grant")
	eq(r.body_of("Gäste"), "Auch @Anna Schmidt", "second page too")
	eq((res.get("notices", []) as Array).size(), 0, "notice gone")
	var p4 := _next(p3)
	p4.user_mode = "ok"
	res = await r.sync(p4)
	eq(p4.count("GET /pages/"), 0, "afterwards nothing is read again")
	eq([res["pushed"], res["pulled"]], [0, 0], "stable")

# ================================================================ 3: case-only folder renames

## Exact directory names below `dir` (the disk keeps the case even when lookups ignore it).
func _dirs_at(dir: String) -> Array:
	var out: Array = Array(DirAccess.get_directories_at(dir))
	out.sort()
	return out


func _all_names(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for d in DirAccess.get_directories_at(dir):
		out.append(d)
		out.append_array(_all_names(dir.path_join(d)))
	for f in DirAccess.get_files_at(dir):
		out.append(f)
	return out


func _rig(remote_root: String = "") -> RefCounted:
	_seq += 1
	var r = ST.Rig.new()
	var base := _tmp.path_join("case%d" % _seq)
	r.ws = base.path_join("ws")
	r.remote = remote_root if not remote_root.is_empty() else base.path_join("remote")
	r.state = base.path_join("state")
	for d in [r.ws.path_join("notes"), r.ws.path_join("campaigns/c1/notes"), r.remote, r.state]:
		Store.ensure_dir(d)
	return r


## Shared flow for the cloud folder and the WebDAV target.
func _case_flow(r: RefCounted, make: Callable, label: String) -> void:
	r.add_in("goblins", "gap00001", "Späher", "Eins\n")
	r.add_in("goblins", "gap00002", "Häuptling", "Zwei\n")
	r.add_in("goblins/orcs", "gap00003", "Ork", "Drei\n")
	var res: Dictionary = await r.sync(false, make.call())
	check(res["ok"], label + ": first sync " + str(res["errors"]))
	eq(_dirs_at(r.rpath("Notes")), ["goblins"], label + ": folder on the target")
	# local case-only rename (two steps, the app does it through NotesOps.rename_folder)
	var err := FolderProvider.rename_dir_case(r.ws.path_join("notes"), "goblins", "Goblins")
	eq(err, "", label + ": local rename")
	res = await r.sync(false, make.call())
	check(res["ok"], label + ": sync after the rename " + str(res["errors"]))
	eq(_dirs_at(r.rpath("Notes")), ["Goblins"], label + ": the TARGET folder has the new case")
	eq(_dirs_at(r.rpath("Notes/Goblins")), ["orcs"], label + ": sub-folder kept")
	eq(Array(r.remote_files()).size(), 3, label + ": all notes still there " + str(r.remote_files()))
	check(not "\n".join(_all_names(r.remote)).contains("dmc-rename"), label + ": no temporary name left: " + str(_all_names(r.remote)))
	eq([res["deleted"], res["conflicts"]], [0, 0], label + ": nothing deleted")
	res = await r.sync(false, make.call())
	eq([res["pushed"], res["pulled"], res["deleted"], res["moved"]], [0, 0, 0, 0], label + ": stable afterwards")
	# nested case rename
	FolderProvider.rename_dir_case(r.ws.path_join("notes"), "Goblins/orcs", "Goblins/Orcs")
	res = await r.sync(false, make.call())
	eq(_dirs_at(r.rpath("Notes/Goblins")), ["Orcs"], label + ": nested folder renamed")
	# the same rename made on the phone (in the target) is followed locally
	eq(FolderProvider.rename_dir_case(r.rpath("Notes"), "Goblins", "GOBLINS"), "", label + ": remote rename")
	res = await r.sync(false, make.call())
	check(res["ok"], label + ": sync after the remote rename " + str(res["errors"]))
	eq(_dirs_at(r.ws.path_join("notes")), ["GOBLINS"], label + ": the LOCAL folder follows the case")
	eq(r.folder_of("gap00003"), "GOBLINS/Orcs", label + ": notes inside follow")
	eq([res["deleted"], res["conflicts"]], [0, 0], label + ": nothing deleted")
	res = await r.sync(false, make.call())
	eq([res["pushed"], res["pulled"], res["deleted"], res["moved"]], [0, 0, 0, 0], label + ": stable after the remote rename")
	eq(_dirs_at(r.rpath("Notes")), ["GOBLINS"], label + ": target unchanged")
	# a case-only rename of a NOTE (title "Späher" -> "SPÄHER"): the file follows, two steps through a temporary name
	var lp: String = r.local_path("gap00001")
	var n := SyncEngine.parse_note(SyncEngine.read_file(lp))
	n["title"] = "SPÄHER"
	Store.write_text(lp, SyncEngine.compose_note(n))
	res = await r.sync(false, make.call())
	check(res["ok"], label + ": sync after the note case rename " + str(res["errors"]))
	var files := Array(DirAccess.get_files_at(r.rpath("Notes/GOBLINS")))
	check(files.has("SPÄHER.md") and not files.has("Späher.md"), label + ": the file has the new case: " + str(files))
	check(not "\n".join(_all_names(r.remote)).contains("dmc-rename"), label + ": no temporary file left")
	res = await r.sync(false, make.call())
	eq([res["pushed"], res["pulled"], res["deleted"], res["conflicts"]], [0, 0, 0, 0], label + ": stable after the note case rename")


func _test_folder_case() -> void:
	var r = _rig()
	await _case_flow(r, func() -> SyncProvider: return FolderProvider.new({"path": r.remote}), "folder")


func _test_local_case() -> void:
	Notes.create_folder("", "goblins")
	var note: Dictionary = Notes.create_note("", "Gap Späher", {"folder": "goblins"})
	var res := NotesOps.rename_folder("", "goblins", "Goblins")
	eq(res, "Goblins", "case-only rename of a local notes folder")
	check(_dirs_at(Notes.folder_path("")).has("Goblins") and not _dirs_at(Notes.folder_path("")).has("goblins"), "disk name has the new case: " + str(_dirs_at(Notes.folder_path(""))))
	var e: Dictionary = Notes.get_note(str(note.get("id", "")))
	eq(str(e.get("folder", "")), "Goblins", "the note follows")
	check(FileAccess.file_exists(str(e.get("path", ""))), "note file reachable")
	eq(NotesOps.rename_folder("", "Goblins", "Goblins"), "", "same name: nothing to do")
	Notes.create_folder("", "Andere")
	eq(NotesOps.rename_folder("", "Goblins", "andere"), "", "a different existing folder is still refused")


class FakeJoplin:
	extends JoplinProvider
	var calls: Array[String] = []

	func _call(req: Dictionary) -> Dictionary:
		calls.append("%d %s %s" % [int(req["method"]), str(req["url"]).get_slice("?", 0).get_slice("41184", 1), str(req.get("body", ""))])
		return {"ok": true, "code": 200, "data": {"id": "x"}, "error": ""}


func _test_joplin_case() -> void:
	var p := FakeJoplin.new({"token": "t"})
	p._port = 41184
	p._folder_id = "root"
	p._set_tree({"root": "", "f1": "goblins", "f2": "goblins/orcs"})
	p._parents = {"n1": "f2"}
	var r: Dictionary = await p.move("n1", "Goblins/Orcs/Ork.md")
	check(r["ok"], "joplin move ok: " + str(r))
	var renames := p.calls.filter(func(c: String) -> bool: return c.contains("/folders/"))
	eq(renames.size(), 2, "two notebooks renamed: " + str(p.calls))
	var joined := "\n".join(PackedStringArray(renames))
	check(joined.contains("/folders/f1 {\"title\":\"Goblins\"}"), "parent notebook renamed: " + joined)
	check(joined.contains("/folders/f2 {\"title\":\"Orcs\"}"), "sub-notebook renamed: " + joined)
	eq(p._paths["f2"], "Goblins/Orcs", "tree follows")
	eq(p.calls.filter(func(c: String) -> bool: return c.contains("/notes/")).size(), 0, "the note itself stays where it is")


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


func _dav(port: int, folder: String) -> WebDavProvider:
	return WebDavProvider.new({"url": "http://127.0.0.1:%d/dav/%s" % [port, folder], "user": USER, "token": PASS})


func _test_webdav_case(port: int, root: String) -> void:
	var r = _rig(root.path_join("Fall"))
	var last := {}
	await _case_flow(r, func() -> SyncProvider:
		var p := _dav(port, "Fall")
		last["p"] = p
		return p, "webdav")
	# the run log lists the requests
	var log: Array = r.last.get("log", [])
	check(log.any(func(l: Variant) -> bool: return str(l).begins_with("WebDAV requests: ") and str(l).contains("PROPFIND")), "request statistics in the sync log: " + str(log.slice(-3)))


func _test_webdav_prune(port: int, root: String) -> void:
	var base := root.path_join("Prune")
	Store.ensure_dir(base)
	var p := _dav(port, "Prune")
	var w: Dictionary = p.write("", "A/B/x.md", "x\n")
	check(w["ok"], "write ok " + str(w))
	p.write("", "D/y.md", "y\n")
	Store.write_text(base.path_join("D/.keep"), "")
	var m: Dictionary = p.move("A/B/x.md", "C/x.md")
	check(m["ok"], "move ok " + str(m))
	check(not DirAccess.dir_exists_absolute(base.path_join("A")), "emptied folders A/B and A removed: " + str(_all_names(base)))
	check(p.pruned.has("a/b") and p.pruned.has("a"), "pruned recorded for the engine: " + str(p.pruned))
	p.move("D/y.md", "C/y.md")
	check(DirAccess.dir_exists_absolute(base.path_join("D")), "a folder with a hidden file is kept")
	var d: Dictionary = p.delete("C/x.md")
	check(d["ok"], "delete ok")
	check(DirAccess.dir_exists_absolute(base.path_join("C")), "C still holds y.md")
	p.client.close()


func _test_webdav_rollback(port: int, root: String) -> void:
	var base := root.path_join("Roll")
	Store.ensure_dir(base.path_join("x/goblins"))
	Store.write_text(base.path_join("x/goblins/a.md"), "a\n")
	var p := _dav(port, "Roll")
	var m: Dictionary = p.move("x/goblins/a.md", "x/Goblins/a.md")
	check(not m["ok"], "refused second step reported: " + str(m))
	eq(_dirs_at(base.path_join("x")), ["goblins"], "rolled back to the old name")
	check(FileAccess.file_exists(base.path_join("x/goblins/a.md")), "note untouched")
	check(not "\n".join(_all_names(base)).contains("dmc-rename"), "no temporary name left")
	p.client.close()


# ================================================================ 4: GitHub — one commit per run, big files, empty folders

func _gh_rig() -> RefCounted:
	var r = _rig()
	return r


func _keys(gh) -> Array:
	var k: Array = gh.files.keys()
	k.sort()
	return k


func _test_github_batch() -> void:
	var r = _gh_rig()
	var gh = FakeGitHub.new()
	r.add("ghb00001", "Wirt", "Eins\n")
	r.add_in("Orte", "ghb00002", "Burg", "Zwei\n")
	r.add_in("Orte", "ghb00003", "Turm", "Drei\n")
	Store.ensure_dir(r.ws.path_join("notes/Orte/Leer"))          # an empty note folder
	var big := "# Großer Text\n\n" + "Zeile mit Text für eine sehr lange Notiz.\n".repeat(60000)        # ~2.6 MB
	r.add("ghb00004", "Riesig", big)
	var res: Dictionary = await r.sync(false, gh)
	check(res["ok"], "github batch: first run " + str(res["errors"]))
	eq(gh.our_commits, 1, "github: ONE commit for 4 notes and a folder")
	check(gh.messages.size() == 1 and str(gh.messages[0]).begins_with("Table Imp: ") and str(gh.messages[0]).contains("Burg") and str(gh.messages[0]).contains("Riesig"), "commit message lists the changes: " + str(gh.messages))
	check(_keys(gh).has("Kampagne/Notes/Orte/Leer/.gitkeep"), "empty folder kept with .gitkeep: " + str(_keys(gh)))
	var big_path := ""
	for k in gh.files:
		if str(k).ends_with("Riesig.md"):
			big_path = k
	check(not big_path.is_empty() and str(gh.files[big_path]).length() > 1_000_000 and str(gh.files[big_path]).contains("Zeile mit Text"), "a note above 1 MB is in the repository")
	check(res["log"].any(func(l: Variant) -> bool: return str(l).begins_with(I18n.t("✓ sent as one commit (%s)").get_slice("(", 0))), "log names the commit: " + str(res["log"]))
	res = await r.sync(false, gh)
	eq([res["pushed"], res["pulled"], res["deleted"], gh.our_commits], [0, 0, 0, 1], "github: stable, no empty commit")
	# a big note changed on the go is read through the blob API
	gh.files[big_path] = str(gh.files[big_path]).replace("# Großer Text", "# Großer Text (Handy)")
	res = await r.sync(false, gh)
	eq(res["pulled"], 1, "big note pulled")
	check(r.local_text("ghb00004").contains("(Handy)"), "big note local")
	check(gh.big_reads >= 1, "read through git/blobs (contents API stops at 1 MB)")
	# above 50 MB: an honest notice, nothing sent
	var huge_path: String = r.add("ghb00005", "Zu groß", "x".repeat(GitHubProvider.MAX_FILE + 10))
	res = await r.sync(false, gh)
	check((res["warnings"] as Array).any(func(w: Variant) -> bool: return str(w).contains(I18n.t("The note is larger than 50 MB and cannot be sent to GitHub."))), "50 MB notice: " + str(res["warnings"]))
	check(not _keys(gh).any(func(k: Variant) -> bool: return str(k).contains("Zu gro")), "huge note not sent")
	DirAccess.remove_absolute(huge_path)
	# moving the last note out of a folder: git drops the folder, the local (now empty) folder is kept and mirrored
	r.add_in("Kerker", "ghb00006", "Zelle", "Vier\n")
	res = await r.sync(false, gh)
	r.move_local("ghb00006", "Orte")
	var before: int = gh.our_commits
	res = await r.sync(false, gh)
	check(res["ok"], "move run ok " + str(res["errors"]))
	eq(gh.our_commits, before + 1, "move = one commit")
	check(_keys(gh).has("Kampagne/Notes/Orte/Zelle.md") and not _keys(gh).has("Kampagne/Notes/Kerker/Zelle.md"), "moved in the repository: " + str(_keys(gh)))
	check(DirAccess.dir_exists_absolute(r.ws.path_join("notes/Kerker")), "local empty folder not removed")
	check(_keys(gh).has("Kampagne/Notes/Kerker/.gitkeep"), "the emptied folder is kept in the repository with .gitkeep: " + str(_keys(gh)))
	# empty folder removed locally -> .gitkeep removed; created on the go -> created locally
	DirAccess.remove_absolute(r.ws.path_join("notes/Orte/Leer"))
	gh.files["Kampagne/Notes/Neu vom Handy/.gitkeep"] = ""
	res = await r.sync(false, gh)
	check(not _keys(gh).has("Kampagne/Notes/Orte/Leer/.gitkeep"), "folder removed in the repository")
	check(DirAccess.dir_exists_absolute(r.ws.path_join("notes/Neu vom Handy")), "folder from the phone created locally")
	res = await r.sync(false, gh)
	eq([res["pushed"], res["pulled"], res["deleted"]], [0, 0, 0], "github: stable after folders")
	# static helpers
	eq(GitHubProvider.blob_sha(PackedByteArray()), "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391", "git blob sha of an empty file")
	eq(GitHubProvider.blob_sha("hello\n".to_utf8_buffer()), "ce013625030ba8dba906f756967f9e9ca394464a", "git blob sha of hello")


## The branch moved between the listing and the commit: nothing is lost, nothing duplicated, the next run sends it.
func _test_github_rollback() -> void:
	var r = _gh_rig()
	var gh = FakeGitHub.new()
	r.add("ghr00001", "Wirt", "Eins\n")
	var res: Dictionary = await r.sync(false, gh)
	check(res["ok"], "rollback rig " + str(res["errors"]))
	var wirt := ""
	for k in gh.files:
		wirt = k
	# local edit + a new note + an inbox note from the phone (gets its dmc_id written back)
	var lp: String = r.local_path("ghr00001")
	var n := SyncEngine.parse_note(SyncEngine.read_file(lp))
	n["body"] = "Eins LOKAL\n"
	Store.write_text(lp, SyncEngine.compose_note(n))
	r.add("ghr00002", "Neu", "Zwei\n")
	gh.files["Kampagne/Inbox/Idee.md"] = "Drache im Brunnen\n"
	gh.fail_next_ref = true
	var before: int = gh.our_commits
	res = await r.sync(false, gh)
	check(not res["ok"], "refused commit reported")
	check(str(res["errors"]).contains(I18n.t("someone else changed the branch on GitHub during the sync")), "the reason is named: " + str(res["errors"]))
	eq(gh.our_commits, before, "nothing committed")
	eq(str(gh.files[wirt]).contains("LOKAL"), false, "remote untouched")
	eq(r.locals().size(), 3, "inbox note adopted locally once")
	res = await r.sync(false, gh)
	check(res["ok"], "next run ok " + str(res["errors"]))
	eq(gh.our_commits, before + 1, "sent in the next run as one commit")
	check(str(gh.files[wirt]).contains("LOKAL"), "local edit arrived")
	check(_keys(gh).any(func(k: Variant) -> bool: return str(k).ends_with("Neu.md")), "new note arrived")
	check(str(gh.files["Kampagne/Inbox/Idee.md"]).contains("dmc_id:"), "the inbox note got its id written back")
	eq(r.locals().size(), 3, "no duplicate of the inbox note")
	res = await r.sync(false, gh)
	eq([res["pushed"], res["pulled"], res["conflicts"], res["adopted"]], [0, 0, 0, 0], "stable after the rollback")


func _test_github_empty_repo() -> void:
	var r = _gh_rig()
	var gh = FakeGitHub.new()
	gh.empty_repo = true
	r.add("ghe00001", "Erste", "A\n")
	r.add("ghe00002", "Zweite", "B\n")
	r.add("ghe00003", "Dritte", "C\n")
	var res: Dictionary = await r.sync(false, gh)
	check(res["ok"], "empty repository: first run " + str(res["errors"]))
	eq(_keys(gh).size(), 3, "all three notes in the new repository: " + str(_keys(gh)))
	eq(gh.our_commits, 2, "first file through the contents API, the rest as one commit")
	res = await r.sync(false, gh)
	eq([res["pushed"], res["pulled"], gh.our_commits], [0, 0, 2], "stable")

# ================================================================ 4: WebDAV Digest login, trusted certificate

func _test_digest_static() -> void:
	# RFC 7616 §3.9.1 example
	var ch := {"realm": "http-auth@example.org", "nonce": "7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v", "qop": "auth",
		"opaque": "FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS", "algorithm": "MD5"}
	var cn := "f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ"
	var md5 := WebDavClient.digest_header(ch, "Mufasa", "Circle of Life", "GET", "/dir/index.html", 1, cn)
	check(md5.contains("response=\"8ca523f5e9506fed4657c9700eebdbec\""), "RFC 7616 MD5 response: " + md5)
	check(md5.contains("nc=00000001") and md5.contains("qop=auth") and md5.contains("opaque=\"FQhe"), "header fields: " + md5)
	ch["algorithm"] = "SHA-256"
	var sha := WebDavClient.digest_header(ch, "Mufasa", "Circle of Life", "GET", "/dir/index.html", 1, cn)
	check(sha.contains("response=\"753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1\""), "RFC 7616 SHA-256 response: " + sha)
	# two challenges in one (comma-joined) header; SHA-256 preferred, auth-int-only and unknown algorithms ignored
	var www := "Digest realm=\"a, b\", qop=\"auth,auth-int\", nonce=\"n1\", algorithm=MD5, Digest realm=\"x\", nonce=\"n2\", algorithm=SHA-256, qop=\"auth\", Basic realm=\"r\""
	var best := WebDavClient.digest_challenge(www)
	eq([best.get("nonce"), best.get("algorithm"), best.get("qop")], ["n2", "SHA-256", "auth"], "strongest challenge picked")
	eq(WebDavClient.parse_challenges(www).size(), 3, "three challenges parsed")
	eq(str(WebDavClient.parse_challenges(www)[0]["params"]["realm"]), "a, b", "quoted comma kept")
	check(WebDavClient.digest_challenge("Digest realm=\"r\", nonce=\"n\", qop=\"auth-int\"").is_empty(), "auth-int only: not usable")
	check(WebDavClient.digest_challenge("Digest realm=\"r\", nonce=\"n\", algorithm=SHA-512-256").is_empty(), "unknown algorithm: not usable")
	check(not WebDavClient.digest_challenge("Digest realm=\"r\", nonce=\"n\"").is_empty(), "RFC 2069 form (no qop) usable")


func _test_digest(port: int, alg: String) -> void:
	var p := _dav(port, "Dig")
	var c: Dictionary = p.check()
	check(c["ok"], alg + ": check over Digest: " + str(c))
	check(str(c.get("info", "")).contains(I18n.t("(Digest login)")), alg + ": the test names the Digest login: " + str(c))
	eq(p.client.auth_scheme, "digest", alg + ": Digest used")
	for i in 6:                                         # more requests than the nonce lives (stale after 3)
		var w: Dictionary = p.write("", "n%d.md" % i, "x%d\n" % i)
		check(w["ok"], alg + ": write %d after stale nonces: %s" % [i, str(w)])
	var l: Dictionary = p.list_remote()
	eq((l.get("entries", []) as Array).size(), 6, alg + ": all notes listed")
	p.client.close()
	var bad := WebDavProvider.new({"url": "http://127.0.0.1:%d/dav/Dig" % port, "user": USER, "token": "falsch"})
	var bc: Dictionary = bad.check()
	check(not bc["ok"] and str(bc["error"]) == I18n.t("Login failed: check the user name and the (app) password."), alg + ": wrong password reported: " + str(bc))
	check(int(bad.client.stats.get("PROPFIND", 0)) == 1, alg + ": a wrong password is tried once, no loop: " + str(bad.client.stats))
	bad.client.close()


## https with a self-signed certificate: refused by default, accepted only with exactly that certificate pinned.
func _test_tls(port: int) -> void:
	var dir := _tmp.path_join("tls")
	Store.ensure_dir(dir)
	var out: Array = []
	for pair in [["good", "localhost"], ["other", "otherhost"]]:
		var code := OS.execute("/usr/bin/openssl" if FileAccess.file_exists("/usr/bin/openssl") else "openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
			"-keyout", dir.path_join(pair[0] + ".key"), "-out", dir.path_join(pair[0] + ".pem"), "-subj", "/CN=" + pair[1],
			"-addext", "subjectAltName=DNS:" + pair[1]], out, true)
		if code != 0:
			check(false, "openssl could not create a test certificate: " + str(out))
			return
	var good := FileAccess.get_file_as_string(dir.path_join("good.pem"))
	var other := FileAccess.get_file_as_string(dir.path_join("other.pem"))
	check(WebDavProvider.cert_info(good).begins_with("SHA-256 ") and WebDavProvider.cert_info(good).length() == 8 + 95, "fingerprint: " + WebDavProvider.cert_info(good))
	eq(WebDavProvider.cert_info("kein Zertifikat"), "", "not a certificate")
	check(not WebDavProvider.new({"url": "https://localhost/dav", "tls_cert": "kaputt"}).config_problem().is_empty(), "unreadable certificate reported in the form")
	var pid := OS.create_process("/usr/bin/python3", [ProjectSettings.globalize_path("res://tests/fixtures/notesync_webdav_server.py"), str(port),
		dir.path_join("root"), USER, PASS, "--tls", dir.path_join("good.pem"), dir.path_join("good.key")])
	_pids.append(pid)
	var url := "https://localhost:%d/dav/" % port
	var ok := false
	for i in 60:
		var probe := WebDavClient.new(url, USER, PASS)
		probe.trusted_pem = good
		probe.timeout_ms = 1000
		if int(probe.request("PROPFIND", "/dav/", {"Depth": "0"})["code"]) == 207:
			ok = true
			probe.close()
			break
		probe.close()
		OS.delay_msec(100)
	if not ok:
		check(false, "TLS test server did not start")
		return
	var plain := WebDavProvider.new({"url": url + "Sicher", "user": USER, "token": PASS})
	var r1: Dictionary = plain.check()
	check(not r1["ok"] and str(r1["error"]).contains("localhost"), "self-signed refused without a trusted certificate: " + str(r1))
	check(str(r1["error"]) == I18n.t("Secure connection to %s failed – the certificate is not trusted. For a self-signed certificate, choose it under “Self-signed certificate” in the target settings.") % "localhost", "message points to the setting: " + str(r1))
	var pinned := WebDavProvider.new({"url": url + "Sicher", "user": USER, "token": PASS, "tls_cert": good})
	var r2: Dictionary = pinned.check()
	check(r2["ok"], "accepted with exactly this certificate: " + str(r2))
	check(str(r2.get("info", "")).contains(I18n.t("(own trusted certificate)")), "the test names the own certificate: " + str(r2))
	pinned.client.close()
	var wrong := WebDavProvider.new({"url": url + "Sicher", "user": USER, "token": PASS, "tls_cert": other})
	var r3: Dictionary = wrong.check()
	check(not r3["ok"], "another pinned certificate is refused: " + str(r3))
	# the pinned certificate does not switch off the name check
	var byip := WebDavProvider.new({"url": "https://127.0.0.1:%d/dav/Sicher" % port, "user": USER, "token": PASS, "tls_cert": good})
	var r4: Dictionary = byip.check()
	check(not r4["ok"], "host name still verified (certificate for localhost, address 127.0.0.1): " + str(r4))


func _test_stats_format() -> void:
	eq(WebDavProvider.format_stats({"GET": 2, "PROPFIND": 1, "PUT": 1}, 1), "WebDAV requests: 1 PROPFIND, 2 GET, 1 PUT · 1 connection", "stats line")
	eq(WebDavProvider.format_stats({}, 0), "", "no requests: no line")
