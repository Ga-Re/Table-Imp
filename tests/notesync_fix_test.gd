extends Node
## Wave 7 notesync-fix: regression tests for the independent review (docs/reports/fix-input/w7-notesync.md).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesync_fix_test.gd
## Pure parts (Markdown preview, NotionMd, WebDAV helpers, target config) + a local WebDAV server
## (tests/fixtures/notesync_webdav_server.py, also with --plus-raw = '+' left unencoded in hrefs).

const ST := preload("res://tests/sync_test.gd")
const USER := "gm"
const PASS := "pw"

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
	_tmp = App.workspace.get_base_dir().path_join("dmc-nsfix-%d" % (randi() % 100000000))
	_test_preview_bold_italic()          # finding 2
	_test_preview_escapes()              # finding 3
	_test_strip_inline_html()            # finding 14
	_test_marks_to_notion()              # finding 5
	_test_titles()                       # finding 6
	_test_literal_tags()                 # finding 7
	_test_user_mention()                 # finding 8
	_test_misnested_fixed_point()        # finding 9
	_test_repair_note()                  # finding 10
	_test_local_host()                   # finding 12
	_test_userinfo()                     # finding 13
	_test_url_plus()                     # finding 1 (pure part)
	# round 2 (re-review)
	_test_r2_adjacent_runs()             # R2-1
	_test_r2_link_labels()               # R2-2
	_test_r2_userinfo()                  # R2-3
	_test_r2_plain_inline()              # R2-4
	_test_r2_lone_marker()               # R2-5
	var port := 20000 + randi() % 20000
	if _start_server(port, _tmp.path_join("srv"), ["--plus-raw"]):
		await _test_plus_server(port)        # finding 1
		await _test_first_sync_creates_folder(port)    # finding 4
		await _test_case_rename(port)        # finding 11
	else:
		check(false, "local WebDAV test server did not start (python3 missing?)")
	for pid in _pids:
		OS.kill(pid)
	OS.execute("rm", ["-rf", _tmp])
	print("notesync_fix_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ Markdown preview (ui/markdown.gd)

## Tags of the BBCode output must be properly nested (RichTextLabel does not recover from crossed tags).
func _balanced(bb: String) -> bool:
	var rx := RegEx.new()
	rx.compile("\\[(/?)(b|i|s|u|code|color|font_size|bgcolor|url|indent|table|cell)(=[^\\]]*)?(?: [^\\]]*)?\\]")
	var stack: Array[String] = []
	for m in rx.search_all(bb):
		if m.get_string(1).is_empty():
			stack.append(m.get_string(2))
		elif stack.is_empty() or stack.pop_back() != m.get_string(2):
			return false
	return stack.is_empty()


func _plain(bb: String) -> String:
	var rx := RegEx.new()
	rx.compile("\\[/?[a-z_]+(=[^\\]]*)?(?: [^\\]]*)?\\]")
	return rx.sub(bb.replace("[lb]", "\u0001"), "", true).replace("\u0001", "[")


func _test_preview_bold_italic() -> void:
	var md := NotionMd.from_notion("# <b><i>A</i></b>")
	eq(md, "# ***A***", "from_notion writes bold+italic as ***")
	var bb := Markdown.to_bbcode(md + "\n\nnext line")
	check(_balanced(bb), "***A*** heading gives balanced BBCode: " + bb)
	check(bb.contains("[b][i]A[/i][/b]"), "bold+italic nested correctly: " + bb)
	eq(_plain(Markdown.inline("***Bold Italic*** `x`")), "Bold Italic x", "no BBCode leaks as text")
	for s in ["***a** b*", "**a *b***", "*a **b***", "___x___", "**a <i>b</b> c</i>", "<b>a<i>b</b>c</i>", "~~**a~~**"]:
		check(_balanced(Markdown.inline(s)), "balanced inline for %s -> %s" % [s, Markdown.inline(s)])
	check(_balanced(Markdown.to_bbcode("# ***Bold Italic*** `x`\n\n- **a *b***\n\n> <b>x<i>y</b>")), "whole document balanced")


func _test_preview_escapes() -> void:
	eq(_plain(Markdown.inline("HP \\< 10")), "HP < 10", "\\< shows as <")
	var bb := Markdown.inline("\\<b>x\\</b>")
	eq(_plain(bb), "<b>x</b>", "escaped tags stay literal text")
	check(not bb.contains("[b]"), "escaped tags are not formatting: " + bb)
	eq(_plain(Markdown.inline("\\*not italic\\* and \\[x\\]")), "*not italic* and [x]", "escaped markers")
	eq(_plain(Markdown.inline("C:\\path")), "C:\\path", "a backslash before a letter stays")
	eq(_plain(Markdown.inline("`a\\<b`")), "a\\<b", "code spans keep backslashes")
	eq(_plain(Markdown.to_bbcode("Ends with break\\")), "Ends with break", "hard-break backslash hidden")
	eq(Markdown.summary("Gegner mit HP \\< 10 und \\*literal\\*"), "Gegner mit HP < 10 und *literal*", "summary unescapes")
	eq(Markdown.plain_inline("Gegner mit HP \\< 10 und **fett** [[Ort|Hafen]] [Link](https://x.y)"), "Gegner mit HP < 10 und fett Hafen Link", "plain_inline")
	eq(Markdown.plain_inline("snake_case_name and _it_"), "snake_case_name and it", "plain_inline keeps intraword underscores")
	var nv: GDScript = load("res://notes/notes_view.gd")
	eq(nv.call("_make_snippet", "Gegner mit HP \\< 10 und \\*literal\\*\n"), "Gegner mit HP < 10 und *literal*", "list snippet unescapes")


func _test_strip_inline_html() -> void:
	eq(Markdown.strip_inline_html("a <b> tag"), "a <b> tag", "unpaired tag kept")
	eq(Markdown.strip_inline_html("a <b>bold</b> and <i>it <u>u</u></i><br>x"), "a bold and it u x", "paired tags stripped")
	eq(Markdown.strip_inline_html("\\<b>lit\\</b>"), "\\<b>lit\\</b>", "escaped tags untouched")
	eq(Markdown.strip_inline_html("`<b>x</b>` y"), "`<b>x</b>` y", "code span untouched")

# ================================================================ NotionMd

func _test_marks_to_notion() -> void:
	eq(NotionMd.to_notion("Use `<mark>` to highlight"), "Use `<mark>` to highlight", "code span not touched")
	eq(NotionMd.to_notion("\\<mark>m\\</mark>"), "\\<mark>m\\</mark>", "escaped literal mark not touched")
	eq(NotionMd.to_notion("| `<mark>` | <mark>x</mark> |\n| - | - |"), "| `<mark>` | <span color=\"yellow_bg\">x</span> |\n| - | - |", "table cell: code kept, real mark converted")
	eq(NotionMd.to_notion("a <mark>b</mark> ``x <mark> y``"), "a <span color=\"yellow_bg\">b</span> ``x <mark> y``", "double-tick code span")
	var md := "Use `<mark>` to highlight"
	eq(NotionMd.from_notion(NotionMd.to_notion(md)), md, "round trip keeps the code span")


func _test_titles() -> void:
	eq(NotionMd.plain_title("***Bold Italic*** `x`"), "Bold Italic x", "plain_title bold italic")
	eq(NotionMd.plain_title("Tav\\*erne"), "Tav*erne", "escaped * kept as literal")
	eq(NotionMd.plain_title("**Fett** Titel"), "Fett Titel", "plain_title bold")
	eq(NotionMd.plain_title("_kursiv_ und snake_case"), "kursiv und snake_case", "underscores")
	eq(NotionMd.plain_title("a * b"), "a * b", "lone star between spaces stays")
	eq(NotionProvider.remote_to_form("", "# <b><i>Bold Italic</i></b>\n\nText"), "# Bold Italic\n\nText", "untitled page: clean title from a b+i heading")
	eq(NotionProvider.remote_to_form("Bold Italic", "# <b><i>Bold Italic</i></b>\n\nText"), "# Bold Italic\n\nText", "duplicate b+i heading dropped")
	eq(NotionMd.repair_title("Tav*erne", "# Tav\\*erne\n\nText"), {"title": "Tav*erne", "body": "Text", "changed": true}, "title with literal * matches its escaped heading")


func _test_literal_tags() -> void:
	var md := "use \\<u>under\\</u> and \\<mark>m\\</mark>"
	eq(NotionMd.from_notion(NotionMd.to_notion(md)), md, "typed literal u/mark stay literal after a round trip")
	eq(NotionMd.from_notion("<u>unter</u>"), "<u>unter</u>", "real underline from Notion")
	eq(NotionMd.from_notion("\\<sup>2\\</sup>"), "<sup>2</sup>", "our sup comes back escaped from Notion -> sup")


func _test_user_mention() -> void:
	eq(NotionMd.from_notion("<mention-user url=\"user://123\"/> said"), "@user said", "self-closing user mention")
	eq(NotionMd.from_notion("<mention-user url=\"user://123\"/> said"), NotionMd.from_notion(NotionMd.from_notion("<mention-user url=\"user://123\"/> said")), "idempotent")
	eq(NotionMd.from_notion("<mention url=\"user://123\">Gabi</mention> sagt"), "@Gabi sagt", "paired form unchanged")


func _test_misnested_fixed_point() -> void:
	for s in ["<b>a<i>b</b>c</i>", "<i>x<b>y</i>z</b>", "<b>a<s>b<i>c</b>d</i>e</s>"]:
		var once := NotionMd.from_notion(s)
		eq(NotionMd.from_notion(once), once, "from_notion fixed point for " + s)
		eq(NotionMd.clean_html(NotionMd.clean_html(s)), NotionMd.clean_html(s), "clean_html fixed point for " + s)
		var c1 := NotesOps.cleaned("T", s)
		var c2 := NotesOps.cleaned("T", str(c1["body"]))
		check(not c2["changed"], "Clean up formatting reports no change the second time: %s -> %s" % [s, c2["body"]])
	check(_balanced(Markdown.inline(NotionMd.from_notion("<b>a<i>b</b>c</i>"))), "preview of the repaired text balanced")


func _test_repair_note() -> void:
	var p := NotionProvider.new({})
	for body in ["Ends with backslash \\", "- a\n\n  second paragraph\n\n- b", "Line one\\\nline two", "Plain **md** with <u>u</u> and \\<b>"]:
		var r: Dictionary = p.repair_note("Title", body)
		check(not r["changed"], "clean Markdown is not rewritten: %s -> %s" % [body.c_escape(), str(r["body"]).c_escape()])
	var dmg: Dictionary = p.repair_note("Unbenannt", "# Notiz 1\n\n# <b>Tolle sachen</b>\n\n- alles wichtige\n\n- [ ] asd")
	eq([dmg["title"], dmg["body"], dmg["changed"]], ["Notiz 1", "# **Tolle sachen**\n\n- alles wichtige\n- [ ] asd", true], "damaged note still repaired")
	var dup: Dictionary = p.repair_note("Taverne", "# Taverne\n\nText")
	eq([dup["body"], dup["changed"]], ["Text", true], "duplicate title heading still removed")
	check(NotionMd.has_notion_markup("a <b>b</b>") and NotionMd.has_notion_markup("x<br />y") and NotionMd.has_notion_markup("<p />") and NotionMd.has_notion_markup("Tom &amp; Jerry"), "notion markup detected")
	check(not NotionMd.has_notion_markup("`<b>` code") and not NotionMd.has_notion_markup("<u>u</u> <mark>m</mark>") and not NotionMd.has_notion_markup("\\<b> lit") and not NotionMd.has_notion_markup("```\n<b>\n```"), "clean text not flagged")

# ================================================================ WebDAV helpers / config

func _test_local_host() -> void:
	for h in ["localhost", "127.0.0.1", "10.0.0.5", "192.168.1.20", "172.16.0.1", "172.31.255.255", "nas.local", "::1", "169.254.3.4"]:
		check(WebDavClient.is_local_host(h), "local: " + h)
	for h in ["10.example.com", "192.168.1.20.evil.tld", "127.x.evil.tld", "172.20.example.com", "cloud.example.com", "172.32.0.1", "11.0.0.1", "10.0.0", "10.0.0.256", ".local"]:
		check(not WebDavClient.is_local_host(h), "public: " + h)
	check(not WebDavProvider.new({"url": "http://10.example.com/dav", "user": "a", "token": "b"}).config_problem().is_empty(), "plain http to 10.example.com refused")
	check(WebDavProvider.new({"url": "http://192.168.1.2:8080/dav", "user": "a", "token": "b"}).config_problem().is_empty(), "plain http in the home network ok")


func _test_userinfo() -> void:
	var sp := WebDavClient.split_userinfo("http://gm:s3cr%3At@127.0.0.1:8080/dav/Notizen")
	eq([sp["url"], sp["user"], sp["password"]], ["http://127.0.0.1:8080/dav/Notizen", "gm", "s3cr:t"], "split_userinfo")
	eq(WebDavClient.split_userinfo("https://host/dav/a@b")["url"], "https://host/dav/a@b", "@ in the path is not user info")
	var cfg := {"url": "http://gm:topsecret@127.0.0.1:9/dav/N", "user": "", "token": ""}
	check(NotesSync.clean_webdav_config(cfg, true), "config cleaned")
	eq([cfg["url"], cfg["user"], cfg["token"]], ["http://127.0.0.1:9/dav/N", "gm", "topsecret"], "user + password moved out of the address")
	var t := NotesSync.add_target("webdav", "Nas", {"url": "http://gm:topsecret@127.0.0.1:9/dav/N", "user": "gm", "token": "pw"})
	var file := Store.read_text(App.ws("notes", "sync_targets.json"))
	check(not file.contains("topsecret"), "password in the address is not stored in sync_targets.json")
	eq(str(NotesSync.get_target(str(t["id"]))["config"]["url"]), "http://127.0.0.1:9/dav/N", "stored address without user info")
	var t2: Dictionary = NotesSync.get_target(str(t["id"]))
	t2["config"]["url"] = "http://gm:other@127.0.0.1:9/dav/N"
	NotesSync.save_target(t2)
	check(not Store.read_text(App.ws("notes", "sync_targets.json")).contains("other@"), "save_target strips it too")
	NotesSync.remove_target(str(t["id"]))


func _test_url_plus() -> void:
	eq(WebDavClient.parse_url("https://h/dav/D+D Notes")["path"], "/dav/D%2BD%20Notes/", "'+' in the configured address stays a '+'")
	eq(WebDavClient.parse_url("https://h/dav/D%2BD")["path"], "/dav/D%2BD/", "encoded '+' kept")
	var xml := "<?xml version=\"1.0\"?><d:multistatus xmlns:d=\"DAV:\"><d:response><d:href>/dav/Notes/C++ Tricks.md</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"
	eq(WebDavClient.parse_multistatus(xml.to_utf8_buffer())[0]["href"], "/dav/Notes/C++ Tricks.md", "raw '+' in an href is a '+'")

# ================================================================ round 2

## Style bits per visible character of simple Notion inline HTML (<b> <i> <s> only): the reference for R2-1.
func _notion_styles(html: String) -> Array:
	var out: Array = []
	var cur := {"b": 0, "i": 0, "s": 0}
	var i := 0
	while i < html.length():
		if html[i] == "<":
			var e := html.find(">", i)
			var tag := html.substr(i + 1, e - i - 1)
			var closing := tag.begins_with("/")
			cur[tag.trim_prefix("/")] += -1 if closing else 1
			i = e + 1
			continue
		out.append((RichBlock.BOLD if cur["b"] > 0 else 0) | (RichBlock.ITALIC if cur["i"] > 0 else 0) | (RichBlock.STRIKE if cur["s"] > 0 else 0))
		i += 1
	return out


## Styles of the non-space characters (from_notion moves spaces at the edge of a run out of the markers).
func _no_space_styles(text: String, st: Array) -> Array:
	var out: Array = []
	for k in mini(text.length(), st.size()):
		if text[k] != " ":
			out.append(st[k])
	return out if text.length() == st.size() else ["length mismatch", st]


func _notion_text(html: String) -> String:
	var rx := RegEx.new()
	rx.compile("</?[bis]>")
	return rx.sub(html, "", true)


func _test_r2_adjacent_runs() -> void:
	var fx := [
		"<b><i>Achtung</i></b><i>!</i>", "<b>Achtung</b><i>!</i>", "<b>Achtung</b><b><i>!</i></b>", "<i>Achtung</i><b>!</b>",
		"<b>Feuer</b><i>ball</i>", "<i>Feuer</i><b><i>ball</i></b>", "<b>Gold</b><i>:</i> 50", "<i>(</i><b>Hinweis</b><i>)</i>",
		"<b>„Zitat“</b><i>.</i>", "<s>alt</s><b>neu</b>", "<b>x</b><s>y</s>", "<b><i>a</i></b><i>b</i>", "<b>a</b><b><i>b</i></b>",
		"<s>a</s><s><b>b</b></s>", "<i>a</i><i><b>b</b></i>c", "<b>a<i>b</i></b>", "<b><i>a</i>b</b>", "x <b><i>y</i></b> z",
		"<b>Warnung:</b><i> Falle</i>", "<i>kursiv</i> <b>fett</b>", "<s>a</s><s>b</s>", "<b>A</b><i>B</i><b>C</b><i>D</i>",
	]
	for f: String in fx:
		var md := NotionMd.from_notion(f)
		var d := RichDocument.new()
		d.set_markdown(md)
		var b: RichBlock = d.blocks[0]
		eq(b.text, _notion_text(f), "R2-1 editor text without stray markers: %s -> %s" % [f, md])
		eq(_no_space_styles(b.text, Array(b.st)), _no_space_styles(b.text, _notion_styles(f)), "R2-1 styles equal the Notion runs: %s -> %s" % [f, md])
		eq(NotionMd.from_notion(md), md, "R2-1 idempotent: " + f)
		eq(NotionMd.from_notion(NotionMd.to_notion(md)), md, "R2-1 stable after push + pull: " + f)
		var bb := Markdown.inline(md)
		check(_balanced(bb), "R2-1 preview balanced: %s -> %s" % [md, bb])
		eq(_plain(bb), _notion_text(f), "R2-1 preview shows no markers: %s -> %s" % [md, bb])
	# the symmetric b+i form keeps its short Markdown
	eq(NotionMd.from_notion("<b><i>Achtung</i></b>!"), "***Achtung***!", "***x*** kept")
	eq(NotionMd.from_notion("<b>Achtung</b><i>!</i>"), "**Achtung**<i>!</i>", "the later pair becomes the tag")
	# a literal '*' next to a marker (Notion escapes it, so only an unescaped one in the text counts)
	eq(NotionMd.from_notion("<b>\\*</b>"), "**\\***", "escaped literal star inside bold keeps the marker")


func _test_r2_link_labels() -> void:
	for pair in [["[**Burg Rabenstein**](https://example.com)", "Burg Rabenstein", "[b]Burg Rabenstein[/b]"],
			["[*it*](https://u.example)", "it", "[i]it[/i]"], ["[[Wiki|**bold**]]", "**bold**", ""],
["[~~alt~~ *neu*](https://u.example)", "alt neu", "[s]alt[/s] [i]neu[/i]"],
			["[a <b>b</b>](https://u.example)", "a b", "[b]b[/b]"]]:
		var bb := Markdown.to_bbcode(pair[0])
		check(_balanced(bb), "R2-2 balanced: " + bb)
		eq(_plain(bb), pair[1], "R2-2 label text for " + pair[0])
		if not str(pair[2]).is_empty():
			check(bb.contains(pair[2]), "R2-2 label formatted: %s -> %s" % [pair[0], bb])
	var md := NotionMd.from_notion("Link: <mention url=\"https://example.com\"><b>Burg</b></mention> und <b>[x](https://y.example)</b>")
	eq(_plain(Markdown.to_bbcode(md)), "Link: Burg und x", "R2-2 from_notion bold link in the preview: " + md)
	check(Markdown.to_bbcode("[[Ziel]]").contains("[url=note:Ziel]"), "R2-2 wikilink target unchanged")
	# a wikilink alias is plain text in Obsidian and in the rich editor: the preview agrees with both
	var d := RichDocument.new()
	d.set_markdown("[[Wiki|**bold**]]")
	eq(d.blocks[0].text, _plain(Markdown.to_bbcode("[[Wiki|**bold**]]")), "R2-2 wikilink alias: preview = rich editor")


func _test_r2_userinfo() -> void:
	for pw in ["Dr4gon#2026", "Wer?Wie", "pa/ss", "a@b", "x:y"]:
		var url := "https://anna:%s@cloud.example/dav/Notizen" % pw
		var sp := WebDavClient.split_userinfo(url)
		eq([sp["url"], sp["user"], sp["password"]], ["https://cloud.example/dav/Notizen", "anna", pw], "R2-3 split_userinfo with " + pw)
		var u := WebDavClient.parse_url(url)
		eq([u["ok"], u["host"], u["path"], u["user"]], [true, "cloud.example", "/dav/Notizen/", "anna"], "R2-3 parse_url with " + pw)
		var t := NotesSync.add_target("webdav", "Cloud", {"url": url, "user": "", "token": ""})
		var file := Store.read_text(App.ws("notes", "sync_targets.json"))
		check(not file.contains(pw), "R2-3 password %s not in sync_targets.json" % pw)
		eq(str(NotesSync.get_target(str(t["id"]))["config"]["url"]), "https://cloud.example/dav/Notizen", "R2-3 stored address clean (%s)" % pw)
		eq(WebDavProvider.new(NotesSync.get_target(str(t["id"]))["config"]).config_problem(), "", "R2-3 cleaned target is valid")
		NotesSync.remove_target(str(t["id"]))
	# '@' in the path (Nextcloud user = e-mail) is not user info, also with a port
	for url in ["https://cloud.example/remote.php/dav/files/anna@mail.example/DM", "https://cloud.example:8443/remote.php/dav/files/anna@mail.example/DM"]:
		eq(WebDavClient.split_userinfo(url)["url"], url, "R2-3 @ in the path kept: " + url)
		eq(WebDavClient.parse_url(url)["user"], "", "R2-3 no user from the path: " + url)
	eq(WebDavClient.parse_url("https://cloud.example/dav?x=1#f")["path"], "/dav/", "R2-3 query + fragment dropped")
	eq(WebDavClient.parse_url("https://cloud.example#f")["host"], "cloud.example", "R2-3 fragment without a path")
	eq(WebDavClient.parse_url("https://[::1]:8443/dav")["port"], 8443, "R2-3 IPv6 literal")


func _test_r2_plain_inline() -> void:
	for pair in [["5 * 3 * 2 = 30", "5 * 3 * 2 = 30"], ["Preis: 5 € *", "Preis: 5 € *"], ["a ** b ** c", "a ** b ** c"],
			["**fett** und *kursiv* und ***beides***", "fett und kursiv und beides"], ["**a *b* c**", "a b c"],
			["~~alt~~ neu", "alt neu"], ["a ~ b ~~ c", "a ~ b ~~ c"], ["Zeile\\", "Zeile"], ["Pfad C:\\\\", "Pfad C:\\"],
			["\\*literal\\*", "*literal*"], ["**Gold**: 50", "Gold: 50"], ["**Bold *and italic***", "Bold and italic"],
			["**a***b*", "ab"], ["*a **b***", "a b"], ["_a **b** c_", "a b c"], ["snake_case_name", "snake_case_name"],
			["**unclosed bold", "**unclosed bold"], ["Note*", "Note*"], ["***x*** y", "x y"], ["**`code`**", "code"]]:
		eq(Markdown.plain_inline(pair[0]), pair[1], "R2-4 plain_inline " + pair[0])
	eq(Markdown.summary("5 * 3 * 2 = 30\nmehr"), "5 * 3 * 2 = 30", "R2-4 summary keeps literal stars")
	var nv: GDScript = load("res://notes/notes_view.gd")
	eq(nv.call("_make_snippet", "Zeile\\\nZwei"), "Zeile · Zwei", "R2-4 snippet without the hard-break backslash")
	eq(nv.call("_make_snippet", "Preis: 5 € *\n"), "Preis: 5 € *", "R2-4 snippet keeps a literal star")
	# the preview agrees: spaces around ** are no emphasis
	eq(_plain(Markdown.inline("a ** b ** c")), "a ** b ** c", "R2-4 preview keeps ' ** '")


func _test_r2_lone_marker() -> void:
	for pair in [["<b>*</b>", RichBlock.BOLD], ["<i>**</i>", RichBlock.ITALIC], ["<b><i>*</i></b>", RichBlock.BOLD | RichBlock.ITALIC], ["<s>~</s>", RichBlock.STRIKE]]:
		var md := NotionMd.from_notion(pair[0])
		check(not md.begins_with("***") and not md.begins_with("~~~"), "R2-5 no marker-only run: %s -> %s" % [pair[0], md])
		check(not Markdown.to_bbcode(md).contains("────"), "R2-5 no divider in the preview: " + md)
		var d := RichDocument.new()
		d.set_markdown(md)
		eq(d.blocks[0].type, RichBlock.P, "R2-5 a paragraph, not a divider: " + md)
		eq(d.blocks[0].text, _notion_text(pair[0]), "R2-5 text kept: " + md)
		eq(Array(d.blocks[0].st), _notion_styles(pair[0]), "R2-5 style kept: " + md)
		eq(NotionMd.from_notion(md), md, "R2-5 idempotent: " + md)
		var pushed := NotionMd.to_notion(md)
		check(_rx_hr(pushed) == false, "R2-5 push sends no thematic break: " + pushed)
		eq(NotionMd.from_notion(pushed), md, "R2-5 round trip: " + md)


func _rx_hr(line: String) -> bool:
	var rx := RegEx.new()
	rx.compile("^\\s*(?:(?:\\*\\s*){3,}|(?:-\\s*){3,}|(?:_\\s*){3,})$")
	return rx.search(line) != null

# ================================================================ against the local server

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


func _rig(folder: String) -> RefCounted:
	_seq += 1
	var r = ST.Rig.new()
	var base := _tmp.path_join("case%d" % _seq)
	r.ws = base.path_join("ws")
	r.remote = _tmp.path_join("srv").path_join(folder)
	r.state = base.path_join("state")
	for d in [r.ws.path_join("notes"), r.ws.path_join("campaigns/c1/notes"), r.state]:
		Store.ensure_dir(d)
	return r


func _prov(port: int, folder: String) -> WebDavProvider:
	return WebDavProvider.new({"url": "http://127.0.0.1:%d/dav/%s" % [port, folder], "user": USER, "token": PASS})


func _test_plus_server(port: int) -> void:
	var r = _rig("D+D Notizen")
	Store.ensure_dir(r.remote)
	r.add("plus0001", "C++ Tricks", "Zeile\n")
	r.add("plus0002", "Normal", "Text\n")
	var res: Dictionary = await r.sync(false, _prov(port, "D+D Notizen"))
	check(res["ok"], "push into a folder with '+' ok: " + str(res["errors"]))
	check(FileAccess.file_exists(r.rpath("Notes/C++ Tricks.md")), "file with '+' on the server: " + str(r.remote_files()))
	for k in 2:
		res = await r.sync(false, _prov(port, "D+D Notizen"))
		eq([res["ok"], res["deleted"], res["errors"].size(), res["pulled"], res["pushed"]], [true, 0, 0, 0, 0], "run %d after the push: nothing deleted, no error" % (k + 2))
	check(not r.local_path("plus0001").is_empty(), "the local note C++ Tricks still exists")
	check(not DirAccess.dir_exists_absolute(_tmp.path_join("srv/D D Notizen")), "no folder 'D D Notizen' was created")


func _test_first_sync_creates_folder(port: int) -> void:
	var r = _rig("Neu Notizen")
	r.add("first001", "Erste", "Text\n")
	check(not DirAccess.dir_exists_absolute(r.remote), "target folder does not exist yet")
	var res: Dictionary = await r.sync(false, _prov(port, "Neu Notizen"))
	check(res["ok"], "first sync without a test creates the folder: " + str(res["errors"]))
	check(FileAccess.file_exists(r.rpath("Notes/Erste.md")), "note pushed into the new folder")
	# later the folder disappears (renamed on the server): reported, NOT re-created empty, nothing deleted locally
	OS.execute("rm", ["-rf", r.remote])
	res = await r.sync(false, _prov(port, "Neu Notizen"))
	check(not res["ok"], "a vanished folder is an error")
	check(" ".join(res["errors"]).contains("no longer exists"), "explained: " + str(res["errors"]))
	check(not DirAccess.dir_exists_absolute(r.remote), "the folder was not re-created")
	check(not r.local_path("first001").is_empty(), "local note untouched")


func _test_case_rename(port: int) -> void:
	var r = _rig("Fall")
	Store.ensure_dir(r.remote)
	var path: String = r.add("case0001", "goblin", "Text\n")
	var res: Dictionary = await r.sync(false, _prov(port, "Fall"))
	check(res["ok"] and FileAccess.file_exists(r.rpath("Notes/goblin.md")), "pushed goblin.md")
	var n := SyncEngine.parse_note(SyncEngine.read_file(path))
	n["title"] = "Goblin"
	Store.write_text(path, SyncEngine.compose_note(n))
	res = await r.sync(false, _prov(port, "Fall"))
	check(res["ok"] and res["warnings"].is_empty(), "case-only rename without warning: %s %s" % [res["errors"], res["warnings"]])
	var names := Array(DirAccess.get_files_at(r.rpath("Notes")))
	check(names.has("Goblin.md") and not names.has("goblin.md"), "server file renamed with the new case: " + str(names))
	res = await r.sync(false, _prov(port, "Fall"))
	eq([res["ok"], res["pushed"], res["pulled"], res["deleted"], res["warnings"].size()], [true, 0, 0, 0, 0], "stable afterwards")
	eq(Array(DirAccess.get_files_at(r.rpath("Notes"))), ["Goblin.md"], "no temporary file left")
