extends Node
## Tests for sheets/print/sheet_print.gd (design 6.1): @page size A4 / Letter, every user text escaped, no http(s) URL except
## inside the attribution, exactly one <script> and only with auto_print, one .page per snapshot page, umlauts intact, empty
## sections left out, the sanitiser keeps MdHtml's tags without attributes and drops <img>, attributes and links (text
## kept), sheet_view_print "compact" prints the short sheet, write() for a real migrated character, attribution present
## with the rules package installed and absent without.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_print_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const FIXTURE := "res://tests/fixtures/sheets/snapshot_paper.json"
const BROM := "res://tests/fixtures/sheets/legacy_brom.json"

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	I18n.setup("en")
	var snap: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	check(not snap.is_empty(), "fixture loads")
	test_paper_size(snap)
	test_escaping(snap)
	test_urls(snap)
	test_script(snap)
	test_pages(snap)
	test_umlauts_and_empty(snap)
	test_sanitizer()
	test_safe_name()
	test_real_character()
	print("sheet_print_test: %d failure(s)" % failures)


func count(text: String, what: String) -> int:
	return text.count(what)

# ---------------------------------------------------------------- snapshot fixture

func test_paper_size(snap: Dictionary) -> void:
	var a4 := SheetPrint.html(snap, {"paper": "a4"})
	check(a4.begins_with("<!DOCTYPE html>"), "doctype first")
	check(a4.contains("<meta charset=\"utf-8\">"), "utf-8")
	check(a4.contains("@page { size: A4;"), "@page A4")
	check(SheetPrint.html(snap, {"paper": "letter"}).contains("@page { size: Letter;"), "@page Letter")
	check(SheetPrint.html(snap, {"paper": "tabloid"}).contains("@page { size: A4;"), "unknown paper → A4")
	check(SheetPrint.html(snap, {"lang": "de"}).contains("<html lang=\"de\">"), "lang attribute")
	check(SheetPrint.html(snap, {"lang": "\"><script>"}).contains("<html lang=\"en\">"), "a bad lang falls back to en")
	check(SheetPrint.html(snap, {"colour": "#123456"}).contains("#123456"), "accent colour used")
	check(not SheetPrint.html(snap, {"colour": "red;}</style><script>"}).contains("</style><script>"), "a bad colour is ignored")
	check(not a4.contains(" style=\""), "no style attributes – one inline <style> only")
	eq(count(a4, "<style>"), 1, "exactly one <style>")


func test_escaping(snap: Dictionary) -> void:
	var doc := SheetPrint.html(snap)
	check(not doc.contains("<script>alert"), "name with <script> is escaped")
	check(doc.contains("Br&#246;m") or doc.contains("Bröm &lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; &#39;Söhne&#39;"), "name escaped (& < > \" ')")
	check(doc.contains("<title>Bröm &lt;script&gt;"), "title escaped")
	check(doc.contains("Heimlichkeit &quot;leise&quot;"), "quotes in labels escaped")
	check(doc.contains("Wurfaxt &lt;b&gt;") and doc.contains("Wurfwaffe &amp; leicht"), "table cells escaped")
	check(not doc.contains("onerror=\"") and not doc.contains("onclick=\""), "no event attributes from Markdown")
	check(not doc.contains("<img src=\"pic.png\""), "raw <img> in Markdown stays text")
	check(doc.contains("<b>fett</b>") or doc.contains("&lt;b onclick"), "raw HTML in Markdown stays harmless")
	eq(SheetPrint.esc("<a href='x'>\"&\"</a>"), "&lt;a href=&#39;x&#39;&gt;&quot;&amp;&quot;&lt;/a&gt;", "esc() covers & < > \" '")


func test_urls(snap: Dictionary) -> void:
	var doc := SheetPrint.html(snap, {"auto_print": true})
	var attr := SheetPrint.esc(str(snap["attribution"]))
	check(doc.contains(attr), "attribution in the footer")
	var rest := doc.replace(attr, "")
	var re := RegEx.create_from_string("(?i)https?://|\\bsrc=\"(?!data:)|\\bhref=|url\\(|@import")
	var m := re.search(rest)
	check(m == null, "no URL / external resource except inside the attribution (found %s)" % (m.get_string() if m != null else ""))
	check(doc.contains("der Quelle") and doc.contains("Bild"), "link and image text kept")
	check(not doc.contains("<a"), "no link tags")


func test_script(snap: Dictionary) -> void:
	var plain := SheetPrint.html(snap)
	eq(count(plain.to_lower(), "<script"), 0, "no script without auto_print")
	var auto := SheetPrint.html(snap, {"auto_print": true})
	eq(count(auto.to_lower(), "<script"), 1, "exactly one script with auto_print")
	check(auto.contains(SheetPrint.AUTO_PRINT), "the script is the auto print")


func test_pages(snap: Dictionary) -> void:
	var doc := SheetPrint.html(snap)
	# page 3 only holds an empty section → left out; 2 pages remain
	eq(count(doc, "<section class=\"page\">"), 2, "one .page per non-empty snapshot page")
	eq(count(doc, "<footer class=\"foot\">"), 2, "a footer on every page")
	eq(count(doc, "<header class=\"head\">"), 1, "the header on the first page")
	check(doc.contains(".page { break-after: page;"), "page break after each .page")
	check(doc.contains("grid-template-columns: 2fr 1fr"), "column weights become the grid")
	eq(count(doc, "sec-vitals"), 1, "a section placed once")
	var boxes := doc.substr(doc.find("sec-spell_slots"), 600)
	check(boxes.contains("■☐☐☐") and boxes.contains("☐☐"), "slots: filled boxes for used, empty boxes for free (%s)" % boxes.left(200))
	var flow := snap.duplicate(true)
	flow.erase("pages")
	var fd := SheetPrint.html(flow)
	eq(count(fd, "<section class=\"page\">"), 1, "without a page layout: one flowing page")
	check(fd.contains("<div class=\"flow\">") and fd.contains("sec-attacks"), "flow holds the sections")


func test_umlauts_and_empty(snap: Dictionary) -> void:
	var doc := SheetPrint.html(snap)
	for w: String in ["Rüstungsklasse", "Zauberplätze", "STÄ", "Zähigkeit", "Würfel", "Kämpfer 3 / Magier 2"]:
		check(doc.contains(w), "umlauts intact: " + w)
	check(not doc.contains("sec-empty_text") and not doc.contains("Leere Texte"), "empty text section left out")
	check(not doc.contains("sec-empty_list") and not doc.contains("Leere Liste"), "empty list section left out")
	check(not doc.contains("missing_section"), "unknown page keys are skipped")
	check(doc.contains("<b>Ausdauer</b>") and doc.contains("<i>Zähigkeit</i>"), "Markdown bold / italic")
	check(doc.contains("<ul><li>erster Punkt"), "Markdown list")
	check(doc.contains("<table><tr><th>Stufe</th>"), "Markdown table")

# ---------------------------------------------------------------- sanitiser

func test_sanitizer() -> void:
	var src := "**bold** *it* ~~gone~~ `code`\n\n- one\n- two\n\n1. first\n\n> quote\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\n---\n\n# Head"
	var out := SheetPrint.md(src)
	for tag: String in ["<b>", "<i>", "<s>", "<code>", "<ul>", "<ol>", "<li>", "<blockquote>", "<table>", "<tr>", "<th>", "<td>", "<hr>", "<h1>", "<div>"]:
		check(out.contains(tag), "sanitiser keeps %s" % tag)
	check(not out.contains(" "+ "class=") and not RegEx.create_from_string("<[a-z0-9]+ ").search(out), "no attributes at all")
	eq(SheetPrint.sanitize("<img src=\"https://e.x/p.png\" onerror=\"x()\"><a href=\"https://e.x\">Text</a><div class=\"c\" style=\"color:red\">D</div><script>bad()</script><p>P</p>"),
		"Text<div>D</div>P", "drops img, links (text kept), attributes, scripts with their text and unknown tags")
	eq(SheetPrint.sanitize("a &amp; b &lt;i&gt; \"q\""), "a &amp; b &lt;i&gt; &quot;q&quot;", "text re-escaped")
	eq(SheetPrint.sanitize("<style>body{}</style><b>x</b>"), "<b>x</b>", "style element dropped with its text")
	eq(SheetPrint.md("[Seite](https://example.com) und ![Bild](x.png)"), "<div>Seite und Bild</div>", "Markdown link / image → text only")
	eq(SheetPrint.md("   "), "", "blank Markdown → nothing")


func test_safe_name() -> void:
	eq(SheetPrint.safe_name("Bröm der Große!"), "Broem-der-Grosse", "safe file name")
	eq(SheetPrint.safe_name("../../x"), "x", "no path parts")
	eq(SheetPrint.safe_name("  "), "sheet", "empty → sheet")

# ---------------------------------------------------------------- real characters

func test_real_character() -> void:
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	var brom: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(BROM))
	Campaigns.save_character(brom)
	var id := str(brom["id"])
	App.set_setting("sheet_view_print", "paper")
	App.set_setting("sheet_print_auto", true)
	var path := SheetPrint.write(id)
	check(not path.is_empty() and FileAccess.file_exists(path), "write() writes a file (%s)" % path)
	check(path.begins_with(App.cache_dir("print")) and path.get_file() == "Brom-legacy-brom.html", "file in the print cache (%s)" % path.get_file())
	var text := FileAccess.get_file_as_string(path)
	check(text.contains("<h1>Brom</h1>"), "the file names the character")
	var ch := Campaigns.get_character(id)
	check(SheetDoc.has_sheet(ch), "the legacy character was migrated")
	var rules := str((ch.get("sheet", {}) as Dictionary).get("rules", ""))
	var attr := RuleSets.attribution(rules) if not rules.is_empty() else ""
	check(rules == "dnd5e-2024" and not attr.is_empty(), "migrated onto the installed 2024 rules (%s)" % rules)
	check(not attr.is_empty() and text.contains(SheetPrint.esc(attr)), "attribution of the installed rules package in the footer")
	eq(count(text.to_lower(), "<script"), 1, "sheet_print_auto on → the auto print script")
	check(text.contains("class=\"kind-paper\"") and text.contains("sec-notes"), "paper kind with every section")
	check(text.contains("@page { size: A4;") or text.contains("@page { size: Letter;"), "paper size from the settings")
	App.set_setting("sheet_paper", "letter")
	check(SheetPrint.document(id).contains("@page { size: Letter;"), "sheet_paper letter")
	App.set_setting("sheet_print_auto", false)
	eq(count(SheetPrint.document(id).to_lower(), "<script"), 0, "sheet_print_auto off → no script")
	App.set_setting("sheet_view_print", "compact")
	var compact := SheetPrint.document(id)
	check(compact.contains("class=\"kind-compact\"") and compact.contains("<div class=\"flow\">"), "sheet_view_print compact → the short sheet in one flow")
	check(not compact.contains("sec-notes") and compact.contains("sec-abilities"), "the short sheet leaves out notes")
	App.set_setting("sheet_view_print", "full")
	var full := SheetPrint.document(id)
	check(full.contains("class=\"kind-full\"") and full.contains("sec-notes"), "full kind has every section")
	App.set_setting("sheet_view_print", "paper")
	check(SheetPrint.write("no-such-character").is_empty(), "unknown character → no file")
	# a character whose rules package is NOT installed: no attribution
	var other := CharBuild.new_doc("Ohne Paket", "dnd5e-2014", "dnd5e-2014", false)
	Campaigns.save_character(other)
	var no_attr := SheetPrint.document(str(other["id"]))
	check(not no_attr.is_empty() and no_attr.contains("Ohne Paket"), "sheet without its rules package prints")
	check(RuleSets.attribution("dnd5e-2014").is_empty() and not no_attr.contains("class=\"attr\"") and not no_attr.contains("CC BY"), "no attribution without the installed rules package")
	var free := CharBuild.new_doc("Free Hand", "", "free", false)
	Campaigns.save_character(free)
	var fdoc := SheetPrint.document(str(free["id"]))
	check(fdoc.contains("Free Hand") and not fdoc.contains("class=\"attr\""), "free sheet: no attribution")
