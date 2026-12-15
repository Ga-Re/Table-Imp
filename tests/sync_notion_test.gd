extends Node
## Wave 7: Notion sync end to end against an in-memory simulation of the Notion API (markdown v2 output:
## <b> tags, a blank line between all blocks). Covers the user's damaged note ("Unbenannt" + "# Notiz 1" +
## "# <b>Tolle sachen</b>"), the one-time repair with backup, the title mapping and long-run stability.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sync_notion_test.gd

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a).substr(0, 400), JSON.stringify(b).substr(0, 400)])


## NotionProvider with _call() answered by an in-memory workspace.
class FakeNotion:
	extends NotionProvider
	var pages := {}            # id -> {title, content (what we sent, Notion input), edited: int, trash, folder}
	var seq := 0
	var clock := 0
	var calls: Array[String] = []
	var honour_h1 := false     # Notion extracting the first h1 as title (off: reproduces the untitled pages)

	func _init() -> void:
		super({"token": "secret", "data_source_id": "1a2b3c4d00004000800000000000abcd"})

	func iso(t: int) -> String:
		return Time.get_datetime_string_from_unix_time(1767225600 + t * 120) + ".000Z"

	func page_obj(id: String) -> Dictionary:
		var p: Dictionary = pages[id]
		return {"object": "page", "id": id, "last_edited_time": iso(int(p["edited"])), "in_trash": p.get("trash", false),
			"properties": {"Name": {"id": "title", "type": "title", "title": [{"type": "text", "plain_text": p["title"], "text": {"content": p["title"]}}] if not str(p["title"]).is_empty() else []},
				"Folder": {"type": "rich_text", "rich_text": [{"plain_text": p.get("folder", "")}] if not str(p.get("folder", "")).is_empty() else []}}}

	func touch(id: String) -> void:
		clock += 1
		pages[id]["edited"] = clock

	## Notion's v2 output for stored content.
	func output(content: String) -> String:
		var out := PackedStringArray()
		var fence := false
		for line in content.split("\n"):
			if line.begins_with("```"):
				fence = not fence
				out.append(line)
				continue
			if fence:
				out.append(line)
				continue
			var l := line
			var r := RegEx.new()
			r.compile("\\*\\*([^*]+)\\*\\*")
			l = r.sub(l, "<b>$1</b>", true)
			r.compile("(?<![*\\w])\\*([^*]+)\\*(?![*\\w])")
			l = r.sub(l, "<i>$1</i>", true)
			r.compile("`([^`]+)`")
			l = r.sub(l, "<code>$1</code>", true)
			if not l.strip_edges().is_empty():
				if not out.is_empty() and not out[out.size() - 1].is_empty():
					out.append("")
				out.append(l)
		return "\n".join(out)

	func _call(req: Dictionary) -> Dictionary:
		var url := str(req["url"])
		var method := int(req["method"])
		var body: Variant = JSON.parse_string(str(req.get("body", ""))) if not str(req.get("body", "")).is_empty() else null
		calls.append("%d %s" % [method, url.trim_prefix(API)])
		var ok := func(data: Variant) -> Dictionary: return {"ok": true, "code": 200, "data": data, "error": ""}
		if url.ends_with("/query"):
			var res: Array = []
			for id in pages:
				res.append(page_obj(id))
			return ok.call({"object": "list", "results": res, "has_more": false, "next_cursor": null})
		if url.contains("/data_sources/"):
			return ok.call({"object": "data_source", "title": [{"plain_text": "Notizen"}], "properties": {"Name": {"type": "title"}, "Folder": {"type": "rich_text"}}})
		if url == API + "/pages" and method == HTTPClient.METHOD_POST:
			seq += 1
			var id := "page-%d" % seq
			var md := str(body["markdown"])
			var title := ""
			if body.has("properties"):
				title = str(body["properties"]["title"]["title"][0]["text"]["content"])
			elif honour_h1 and md.begins_with("# "):
				var sp := SyncProvider.split_title(md)
				title = str(sp["title"])
				md = str(sp["body"])
			pages[id] = {"title": title, "content": md, "edited": 0}
			touch(id)
			return ok.call(page_obj(id))
		var m := RegEx.create_from_string("/pages/([^/?]+)(/markdown)?").search(url)
		if m == null:
			return {"ok": false, "code": 400, "data": null, "error": "bad url"}
		var pid := m.get_string(1)
		if not pages.has(pid):
			return {"ok": false, "code": 404, "data": null, "error": "404"}
		if m.get_string(2) == "/markdown":
			if method == HTTPClient.METHOD_GET:
				return ok.call({"object": "page_markdown", "id": pid, "markdown": output(str(pages[pid]["content"])), "truncated": false, "unknown_block_ids": []})
			pages[pid]["content"] = str(body["replace_content"]["new_str"])
			touch(pid)
			return ok.call({"object": "page_markdown"})
		if body.has("in_trash"):
			pages[pid]["trash"] = true
		if body.has("properties"):
			var props: Dictionary = body["properties"]
			if props.has("title"):
				pages[pid]["title"] = str(props["title"]["title"][0]["text"]["content"]) if not (props["title"]["title"] as Array).is_empty() else ""
			if props.has("Folder"):
				pages[pid]["folder"] = str(props["Folder"]["rich_text"][0]["text"]["content"]) if not (props["Folder"]["rich_text"] as Array).is_empty() else ""
		touch(pid)
		return ok.call(page_obj(pid))


class Rig:
	var ws := ""
	var state := ""
	var last: Dictionary = {}

	func locals() -> Dictionary:
		var out := {}
		for path in Store.walk(ws.path_join("notes"), PackedStringArray(["md"])):
			var n := SyncEngine.parse_note(SyncEngine.read_file(path), path.get_file().get_basename())
			var folder := path.get_base_dir().trim_prefix(ws.path_join("notes")).trim_prefix("/")
			out[n["id"]] = {"id": n["id"], "path": path, "title": n["title"], "type": n["type"], "campaign": n["campaign"], "session": n["session"], "scene": n["scene"], "folder": folder}
		return out

	func note(id: String) -> Dictionary:
		var loc: Dictionary = locals().get(id, {})
		return SyncEngine.parse_note(SyncEngine.read_file(str(loc.get("path", "")))) if not loc.is_empty() else {}

	func sync(provider: FakeNotion) -> Dictionary:
		var e := SyncEngine.new()
		e.provider = provider
		e.layout = SyncLayout.new({})
		e.workspace = ws
		e.state_dir = state
		e.locals = locals()
		last = await e.run()
		return last


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-notiontest-%d" % (randi() % 100000000))
	await _test_user_note_repair()
	await _test_new_page_title()
	await _test_stability()
	OS.execute("rm", ["-rf", _tmp])
	print("sync_notion_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


func _rig(name: String) -> Rig:
	var r := Rig.new()
	r.ws = _tmp.path_join(name).path_join("ws")
	r.state = _tmp.path_join(name).path_join("state")
	Store.ensure_dir(r.ws.path_join("notes"))
	Store.ensure_dir(r.state)
	return r


## The exact note from the user's workspace, synced by the previous version (state without "form").
func _test_user_note_repair() -> void:
	var r := _rig("user")
	var api := FakeNotion.new()
	api.pages["p1"] = {"title": "", "content": "# Notiz 1\n\n# **Tolle sachen**\n\n- alles wichtige\n- [ ] asd", "edited": 0}
	var raw := "---\ndmc_id: m9cbz4dm2tqcs2fc\ndmc_type: location\ntitle: Unbenannt\ntags: []\n---\n\n# Notiz 1\n\n# <b>Tolle sachen</b>\n\n- alles wichtige\n\n- [ ] asd\n"
	var path := r.ws.path_join("notes/notiz-1-qcs2fc.md")
	Store.write_text(path, raw)
	# state written by the old version: base = old remote form, same on both sides
	var old_form := "# Unbenannt\n\n# Notiz 1\n\n# <b>Tolle sachen</b>\n\n- alles wichtige\n\n- [ ] asd"
	Store.write_text(r.state.path_join("base/m9cbz4dm2tqcs2fc.md"), old_form)
	Store.write_json(r.state.path_join("state.json"), {"version": 2, "notes": {"m9cbz4dm2tqcs2fc": {
		"remote_id": "p1", "remote_path": "Untitled.md", "canon": "Unbenannt.md", "title": "Unbenannt",
		"base_hash": SyncEngine.hash_text(old_form), "rbase_hash": SyncEngine.hash_text(old_form), "r_mtime": 0}}, "folders": {}})

	var res := await r.sync(api)
	check(res["ok"], "user note: sync ok " + str(res["errors"]))
	eq(res["repaired"], 1, "user note: repaired once")
	eq(res["conflicts"], 0, "user note: no conflict")
	var n := r.note("m9cbz4dm2tqcs2fc")
	eq(n.get("title"), "Notiz 1", "user note: title recovered from the first heading")
	eq(str(n.get("body", "")).strip_edges(), "# **Tolle sachen**\n\n- alles wichtige\n- [ ] asd", "user note: clean Markdown, no duplicated H1")
	eq(n.get("type"), "location", "user note: metadata kept")
	var backups := Store.walk(r.ws.path_join("notes/.backup"), PackedStringArray(["md"]))
	eq(backups.size(), 1, "user note: one backup copy")
	if backups.size() == 1:
		eq(SyncEngine.read_file(backups[0]), raw, "user note: backup holds the old file byte for byte")
	eq(api.pages["p1"]["title"], "Notiz 1", "user note: Notion page gets its title")
	eq(api.pages["p1"]["content"], "# **Tolle sachen**\n\n- alles wichtige\n- [ ] asd", "user note: Notion content without the title heading")
	check(r.locals().size() == 1, "user note: the backup is not a note")
	res = await r.sync(api)
	eq([res["pushed"], res["pulled"], res["repaired"], res["conflicts"]], [0, 0, 0, 0], "user note: second run is quiet")
	# an edit in Notion arrives clean
	api.pages["p1"]["content"] = str(api.pages["p1"]["content"]) + "\n\nNeu: **wichtig** und *leise*"
	api.touch("p1")
	res = await r.sync(api)
	eq(res["pulled"], 1, "user note: Notion edit pulled")
	check(str(r.note("m9cbz4dm2tqcs2fc").get("body", "")).contains("Neu: **wichtig** und *leise*"), "user note: pulled edit is clean Markdown")
	check(not str(r.note("m9cbz4dm2tqcs2fc").get("body", "")).contains("<"), "user note: no tags after pulling")


## New local notes: the title goes into the title property, never as an extra heading.
func _test_new_page_title() -> void:
	var r := _rig("create")
	var api := FakeNotion.new()
	Store.write_text(r.ws.path_join("notes/taverne-aaaa01.md"), "---\ndmc_id: aaaaaaaaaaaa01\ndmc_type: location\ntitle: Taverne zum Ochsen\ntags: []\n---\n\nDer **Wirt** heißt Bodo.\nEr lügt.\n\n- Bier\n- Met\n")
	Store.write_text(r.ws.path_join("notes/dup-aaaa02.md"), "---\ndmc_id: aaaaaaaaaaaa02\ndmc_type: note\ntitle: Doppelt\ntags: []\n---\n\n# Doppelt\n\nText\n")
	var res := await r.sync(api)
	check(res["ok"], "create: ok " + str(res["errors"]))
	var by_title := {}
	for id in api.pages:
		by_title[api.pages[id]["title"]] = api.pages[id]["content"]
	eq(by_title.get("Taverne zum Ochsen"), "Der **Wirt** heißt Bodo.<br />Er lügt.\n\n- Bier\n- Met", "create: title property + content, line break as <br />")
	eq(by_title.get("Doppelt"), "Text", "create: a heading repeating the title is not sent")
	res = await r.sync(api)
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "create: stable afterwards")
	# a page created in Notion without title but with a heading
	api.pages["px"] = {"title": "", "content": "# Idee unterwegs\n\nDrache im **Keller**", "edited": 0}
	api.touch("px")
	res = await r.sync(api)
	eq(res["adopted"], 1, "untitled Notion page adopted")
	var found := false
	for id in r.locals():
		var n := r.note(id)
		if n["title"] == "Idee unterwegs":
			found = true
			eq(str(n["body"]).strip_edges(), "Drache im **Keller**", "adopted page: heading became the title")
			eq(n["type"], "inbox", "adopted page lands in the inbox")
	check(found, "adopted page has the heading as title")
	# a page without any title keeps the local fallback, never a translated placeholder
	eq(NotionProvider.parse_query({"results": [{"object": "page", "id": "x", "properties": {"Name": {"type": "title", "title": []}}}], "has_more": false})["entries"][0]["title"], "", "empty Notion title stays empty")
	eq(NotionProvider.remote_to_form("", "Nur Text"), "# \n\nNur Text", "untitled page without heading: empty title in the remote form")


## Many syncs with edits on both sides: no growing tags, blank lines or headings.
func _test_stability() -> void:
	var r := _rig("stable")
	var api := FakeNotion.new()
	var body := "## Plan\n\nAbsatz mit **fett**, *kursiv* und `code`.\nZweite Zeile.\n\n- [ ] eins\n- [x] zwei\n\t- drei\n\n> Vorlesen\n> weiter\n\n```\n<b>bleibt</b>\n```\n"
	Store.write_text(r.ws.path_join("notes/plan-bbbb01.md"), "---\ndmc_id: bbbbbbbbbbbb01\ndmc_type: note\ntitle: Plan\ntags: []\n---\n\n" + body)
	var res := await r.sync(api)
	check(res["ok"], "stable: first push ok " + str(res["errors"]))
	var first := Store.read_text(r.ws.path_join("notes/plan-bbbb01.md"))
	for k in 8:
		res = await r.sync(api)
		eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "stable: run %d quiet" % k)
	eq(Store.read_text(r.ws.path_join("notes/plan-bbbb01.md")), first, "stable: local file unchanged after 8 runs")
	# edit in Notion, then locally, alternating
	for k in 4:
		var pid: String = api.pages.keys()[0]
		api.pages[pid]["content"] = str(api.pages[pid]["content"]) + "\n\nRemote %d **x**" % k
		api.touch(pid)
		res = await r.sync(api)
		eq(res["pulled"], 1, "stable: remote edit %d pulled" % k)
		var path := r.ws.path_join("notes/plan-bbbb01.md")
		Store.write_text(path, Store.read_text(path).strip_edges() + "\n\nLokal %d *y*\n" % k)
		res = await r.sync(api)
		eq(res["pushed"], 1, "stable: local edit %d pushed" % k)
	var final := str(r.note("bbbbbbbbbbbb01").get("body", ""))
	check(not final.contains("<b>") or final.count("<b>") == 1, "stable: only the code block holds <b>")
	eq(Array(final.split("\n")).count("# Plan"), 0, "stable: no title heading creeps into the body")
	eq(final.count("\n\n\n"), 0, "stable: no growing blank lines")
	check(final.contains("Remote 3 **x**") and final.contains("Lokal 3 *y*"), "stable: both edits present")
	eq(str(api.pages[api.pages.keys()[0]]["title"]), "Plan", "stable: Notion title unchanged")
