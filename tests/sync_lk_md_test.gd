extends Node
## LegendKeeper sync: document blocks (API v3) <-> Markdown (sync/lk_md.gd).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sync_lk_md_test.gd

var failures := 0

const NAMES := {"r1": "Tyr", "r2": "Eldoria"}
const IDS := {"tyr": "r1", "eldoria": "r2"}


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a).substr(0, 600), JSON.stringify(b).substr(0, 600)])


func run() -> void:
	_test_md_round_trip()
	_test_block_round_trip()
	_test_forms()
	_test_escaping()
	_test_marks()
	_test_mentions()
	_test_gm()
	_test_callouts()
	_test_tables()
	_test_lists()
	_test_chunk_reuse()
	_test_placeholders()
	_test_split()
	_test_fuzz()
	_test_fuzz_md()
	print("sync_lk_md_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


func md_of(blocks: Array, names: Dictionary = NAMES) -> String:
	return str(LkMd.from_blocks(blocks, {"names": names})["markdown"])


func blocks_of(md: String) -> Array:
	return LkMd.to_blocks(md, {"ids": IDS})


func strip_ids(v: Variant) -> Variant:
	if v is Dictionary:
		var d := {}
		for k: Variant in v:
			if k != "id":
				d[k] = strip_ids(v[k])
		return d
	if v is Array:
		var a: Array = []
		for x: Variant in v:
			a.append(strip_ids(x))
		return a
	return v


func p(text: String) -> Dictionary:
	return {"kind": "paragraph", "content": [{"text": text}]}


func pr(runs: Array) -> Dictionary:
	return {"kind": "paragraph", "content": runs}


func li(text: String, sub: Array = []) -> Dictionary:
	var kids: Array = [p(text)]
	kids.append_array(sub)
	return {"kind": "listItem", "children": kids}


func cell(text: String, header: bool) -> Dictionary:
	var runs: Array = [{"text": text}] if not text.is_empty() else []
	return {"kind": "tableCell", "header": header, "children": [{"kind": "paragraph", "content": runs}]}


## Canonical Markdown survives md -> blocks -> md unchanged.
func _test_md_round_trip() -> void:
	var samples: Array[String] = [
		"Erster Absatz.\n\nZweiter mit **fett**, *kursiv*, ~~weg~~, `code`, <u>unter</u>, H<sub>2</sub>O und x<sup>3</sup>.",
		"Zeile eins\nZeile zwei\nZeile drei",
		"# Titel\n\n## Zwei\n\n###### Sechs",
		"> Zitat\n> zweite Zeile\n>\n> Absatz zwei",
		"> Außen\n>\n> > Innen",
		"```gdscript\nvar x := 1\n\nprint(x)\n```",
		"````\na ``` b\n```\n````",
		"```\n```",
		"Vorher\n\n---\n\nNachher",
		"- a\n- b\n\t- c\n\t\t1. d\n\t\t2. e\n- f",
		"3. drei\n4. vier",
		"0. null",
		"- [ ] offen\n- [x] erledigt\n- [ ]",
		"- Punkt\n  mit Umbruch\n- zwei",
		"| Name | Wert |\n| --- | --- |\n| a \\| b | `x\\|y` |\n| **f** |  |",
		"> [!info] Titel\n> Inhalt",
		"> [!tip]\n> Tipp",
		"> [!warning]\n> Achtung\n>\n> - Liste\n> - zwei",
		"> [!danger] Gefahr",
		"> [!note]- Aufklappen\n> Verborgener Inhalt",
		"> [!note]-\n> ohne Titel",
		"![Karte](https://example.com/karte.png)",
		"![Karte](<https://example.com/a b.png> \"Titel\")",
		"Ein [Link](https://example.com) und [[Tyr]] und [[Tyr|der Gott]] und [[Unbekannt]].",
		"Bild im Text ![x](u.png) bleibt Text.",
		"[Seite](lk://resources/r9) und [Teil](lk://resources/r9/docs/d4)",
		"2\\. kein Punkt\n\\# keine Überschrift\n\\- kein Strich\n\\> kein Zitat\n\\+ kein Plus\n\\===",
		"a\\*b\\*c und \\[x\\] und snake_case_name und \\_x und a\\~\\~b und \\<tag> und \\`",
		"Pfad C:\\Temp\\ und \\\\",
		"# Überschrift mit C# und \\#",
		"a<b>(x)</b>b und **a**<i>b</i>",
	]
	for md in samples:
		eq(md_of(blocks_of(md)), md, "md -> blocks -> md: %s" % md.substr(0, 50).c_escape())
		# stable: a second round changes nothing either
		eq(md_of(blocks_of(md_of(blocks_of(md)))), md, "two rounds: %s" % md.substr(0, 50).c_escape())


## Convertible blocks survive blocks -> md -> blocks (ids aside).
func _test_block_round_trip() -> void:
	var samples: Array = [
		[p("Hallo Welt")],
		[pr([{"text": "a "}, {"text": "fett", "bold": true}, {"text": " b "}, {"text": "kursiv", "italic": true}, {"text": " "}, {"text": "weg", "strike": true}])],
		[pr([{"text": "u", "underline": true}, {"text": " H"}, {"text": "2", "sub": true}, {"text": "O x"}, {"text": "3", "sup": true}])],
		[pr([{"text": "Code "}, {"text": "a`b", "code": true}, {"text": " und "}, {"text": "`x`", "code": true}])],
		[pr([{"text": "Ein "}, {"text": "Link", "link": "https://example.com/a_(b)"}, {"text": " hier"}])],
		[pr([{"text": "beides", "bold": true, "italic": true}])],
		[pr([{"text": "fett ", "bold": true}, {"text": "beides", "bold": true, "italic": true}, {"text": " weiter", "bold": true}])],
		[pr([{"text": "a"}, {"text": "(x)", "bold": true}, {"text": "b"}])],
		[pr([{"text": "a", "bold": true}, {"text": "b", "italic": true}])],
		[pr([{"text": "Zeile"}, {"break": true}, {"text": "zwei"}])],
		[pr([{"text": "2. not a list"}, {"break": true}, {"text": "# not heading"}, {"break": true}, {"text": "a*b*c [x] - y"}])],
		[pr([{"text": "Text ~5 km_weit_ <b> & \\ \\* | ok"}])],
		[{"kind": "heading", "level": 2, "content": [{"text": "Kapitel "}, {"text": "eins", "italic": true}]}],
		[{"kind": "heading", "level": 1, "content": [{"text": "C# #"}]}],
		[{"kind": "quote", "children": [p("eins"), p("zwei")]}],
		[{"kind": "code", "language": "python", "text": "x = 1\n\n```\ny"}],
		[{"kind": "code", "language": "", "text": ""}],
		[{"kind": "rule"}],
		[{"kind": "bulletList", "children": [li("a"), li("b", [{"kind": "orderedList", "start": 5, "children": [li("c"), li("d")]}])]}],
		[{"kind": "orderedList", "children": [li("eins"), li("zwei", [{"kind": "bulletList", "children": [li("x")]}])]}],
		[{"kind": "taskList", "children": [{"kind": "taskItem", "checked": false, "content": [{"text": "offen"}]}, {"kind": "taskItem", "checked": true, "content": [{"text": "fertig", "bold": true}]}]}],
		[{"kind": "table", "children": [
			{"kind": "tableRow", "children": [cell("A", true), cell("B|C", true)]},
			{"kind": "tableRow", "children": [cell("1", false), cell("", false)]}]}],
		[{"kind": "callout", "tone": "info", "children": [pr([{"text": "Titel", "bold": true}]), p("Inhalt")]}],
		[{"kind": "callout", "tone": "success", "children": [p("ok")]}],
		[{"kind": "callout", "tone": "warning", "children": [p("w")]}],
		[{"kind": "callout", "tone": "error", "children": [p("e")]}],
		[{"kind": "callout", "tone": "note", "children": [p("n")]}],
		[{"kind": "expand", "title": "Mehr", "children": [p("drin"), {"kind": "bulletList", "children": [li("x")]}]}],
		[{"kind": "secret", "children": [p("Der Wirt lügt.")]}],
		[{"kind": "secret", "children": [pr([{"text": "Plan", "bold": true}]), p("geheim")]}],
		[{"kind": "image", "url": "https://x/y.png", "alt": "Bild"}],
		[{"kind": "image", "url": "https://x/a b.png", "alt": "a [b]", "title": "Der \"Titel\""}],
		[pr([{"text": "Gott "}, {"mention": {"resourceId": "r1", "text": "Tyr"}}, {"text": " und "}, {"mention": {"resourceId": "r2", "text": "das Land"}}])],
		[pr([{"mention": {"resourceId": "r9", "text": "Fremd", "documentId": "d4"}}])],
		[p("eins"), {"kind": "heading", "level": 3, "content": [{"text": "drei"}]}, p("zwei"), {"kind": "rule"}],
	]
	for blocks: Array in samples:
		var md := md_of(blocks)
		eq(strip_ids(blocks_of(md)), strip_ids(blocks), "blocks -> md -> blocks: %s" % md.substr(0, 60).c_escape())


## Exact Markdown forms.
func _test_forms() -> void:
	eq(md_of([]), "", "empty document")
	eq(LkMd.to_blocks(""), [], "empty Markdown")
	eq(md_of([p(""), {"kind": "paragraph", "content": []}, p("x"), pr([{"text": "  "}, {"break": true}])]), "x", "empty paragraphs skipped")
	eq(md_of([p("a"), p("b")]), "a\n\nb", "blocks joined by a blank line")
	eq(md_of([pr([{"text": "a"}, {"break": true}, {"break": true}, {"text": "  b"}, {"break": true}])]), "a\nb", "breaks merged, no blank line, no white space at line starts")
	eq(md_of([{"kind": "heading", "level": 9, "content": [{"text": "x"}]}]), "###### x", "heading level clamped")
	eq(md_of([{"kind": "heading", "level": 2, "content": [{"text": "a"}, {"break": true}, {"text": "b"}]}]), "## a b", "break in a heading -> space")
	eq(md_of([{"kind": "code", "language": "js", "text": "a ``` b"}]), "````js\na ``` b\n````", "longer fence for code with ```")
	eq(md_of([{"kind": "rule"}]), "---", "rule")
	eq(md_of([{"kind": "orderedList", "start": 3, "children": [li("a"), li("b")]}]), "3. a\n4. b", "ordered list start")
	eq(md_of([{"kind": "bulletList", "children": [li("a", [{"kind": "bulletList", "children": [li("b", [{"kind": "orderedList", "children": [li("c")]}])]}])]}]), "- a\n\t- b\n\t\t1. c", "nested lists: tabs")
	eq(md_of([{"kind": "bulletList", "children": [{"kind": "listItem", "children": [pr([{"text": "a"}, {"break": true}, {"text": "b"}])]}]}]), "- a\n  b", "line break in a list item")
	eq(md_of([{"kind": "image", "url": "u.png", "alt": "", "fill": true, "width": 300}]), "![](u.png)", "image")
	eq(blocks_of("![a](u.png)"), [{"kind": "image", "url": "u.png", "alt": "a"}], "image alone -> image block")
	eq(blocks_of("x ![a](u.png)"), [p("x ![a](u.png)")], "image with text stays text")
	eq(blocks_of("- ![a](u.png)")[0]["children"][0]["children"][0], p("![a](u.png)"), "image in a list item stays text")
	eq(blocks_of("Zeile eins\nZeile zwei"), [pr([{"text": "Zeile eins"}, {"break": true}, {"text": "Zeile zwei"}])], "lines -> one paragraph with break runs")
	eq(blocks_of("# T #"), [{"kind": "heading", "level": 1, "content": [{"text": "T"}]}], "closing # sequence")
	eq(blocks_of("text\n# H\nmehr"), [p("text"), {"kind": "heading", "level": 1, "content": [{"text": "H"}]}, p("mehr")], "heading interrupts a paragraph")
	eq(blocks_of("**fett\nweiter**"), [pr([{"text": "fett", "bold": true}, {"break": true}, {"text": "weiter", "bold": true}])], "bold across a line break")
	eq(blocks_of("_kursiv_ und __fett__"), [pr([{"text": "kursiv", "italic": true}, {"text": " und "}, {"text": "fett", "bold": true}])], "underscore emphasis read")
	eq(blocks_of("<b>a</b> <strong>b</strong> <em>c</em> <del>d</del> <span>e</span><br>f"), [pr([{"text": "a", "bold": true}, {"text": " "}, {"text": "b", "bold": true}, {"text": " "}, {"text": "c", "italic": true}, {"text": " "}, {"text": "d", "strike": true}, {"text": " e"}, {"break": true}, {"text": "f"}])], "inline HTML read")
	eq(blocks_of("<https://x.y>"), [pr([{"text": "https://x.y", "link": "https://x.y"}])], "autolink")
	eq(blocks_of("~einzeln~ ~~weg~~"), [pr([{"text": "~einzeln~ "}, {"text": "weg", "strike": true}])], "only ~~ is strike")
	eq(blocks_of("[`c`](https://x)"), [pr([{"text": "c", "code": true}])], "code carries no other mark")


func _test_escaping() -> void:
	eq(md_of([p("2. not a list")]), "2\\. not a list", "ordered marker escaped")
	eq(md_of([p("# not heading")]), "\\# not heading", "heading marker escaped")
	eq(md_of([p("#hashtag")]), "#hashtag", "# without space stays")
	eq(md_of([p("a*b*c")]), "a\\*b\\*c", "asterisks escaped")
	eq(md_of([p("[x]")]), "\\[x\\]", "brackets escaped")
	eq(md_of([p("- x")]), "\\- x", "bullet escaped")
	eq(md_of([p("> x")]), "\\> x", "quote escaped")
	eq(md_of([p("---")]), "\\---", "rule escaped")
	eq(md_of([p("snake_case")]), "snake_case", "intraword underscore stays")
	eq(md_of([p("<!-- lk:block x -->")]), "\\<!-- lk:block x -->", "comment text is no placeholder")
	eq(md_of([p("[[Fremd]]")]), "[[Fremd]]", "wikilink-shaped text stays a wikilink")
	eq(blocks_of("[[Fremd]]"), [p("[[Fremd]]")], "unknown wikilink -> literal text")
	eq(md_of([pr([{"text": "Zeile"}, {"break": true}, {"text": "1. nicht"}])]), "Zeile\n1\\. nicht", "line starts after a break are escaped too")
	eq(md_of([{"kind": "heading", "level": 1, "content": [{"text": "Ende #"}]}]), "# Ende \\#", "trailing # in a heading")
	var tricky: Array[String] = ["2. not a list", "# not heading", "a*b*c", "[x]", "* x", "+ x", "1) x", "===", "|x|", "a\\b\\", "\\*", "**", "~~~", "`x`", "<u>x</u>", "a_ b _c", "ä_ö", "x~", "[[a|b]]", "[a](b)", "&amp;"]
	for t in tricky:
		var md := md_of([p(t)])
		eq(strip_ids(blocks_of(md)), [p(t)], "escape round trip: %s -> %s" % [t, md])
		eq(md_of(blocks_of(md)), md, "escape stable: %s" % t)


func _test_marks() -> void:
	eq(md_of([pr([{"text": "fett ", "bold": true}, {"text": "x"}])]), "**fett** x", "white space moved out of the marker")
	eq(md_of([pr([{"text": "a", "bold": true}, {"text": " ", "bold": true}, {"text": "b", "bold": true}])]), "**a b**", "space between bold parts stays bold")
	eq(md_of([pr([{"text": "a"}, {"text": "(x)", "bold": true}, {"text": "b"}])]), "a<b>(x)</b>b", "non-flanking marker -> HTML")
	eq(md_of([pr([{"text": "a", "bold": true}, {"text": "b", "italic": true}])]), "**a**<i>b</i>", "touching markers -> HTML")
	eq(md_of([pr([{"text": "fett ", "bold": true}, {"text": "beides", "bold": true, "italic": true}])]), "**fett *beides***", "nested emphasis")
	eq(md_of([pr([{"text": "rot", "color": "#FF0000", "highlight": "#00FF00"}, {"icon": {"name": "fas fa-heart"}}, {"text": " x"}])]), "rot x", "colour, highlight, icons dropped")
	eq(md_of([pr([{"text": "Link ", "link": "https://a.b"}, {"text": "fett", "link": "https://a.b", "bold": true}])]), "[Link **fett**](https://a.b)", "formatting inside a link")
	eq(md_of([pr([{"text": "x", "link": "https://a.b/c d"}])]), "[x](<https://a.b/c d>)", "link with a space")


func _test_mentions() -> void:
	eq(md_of([pr([{"mention": {"resourceId": "r1"}}])]), "[[Tyr]]", "mention -> [[Name]]")
	eq(md_of([pr([{"mention": {"resourceId": "r1", "text": "Tyr"}}])]), "[[Tyr]]", "same text -> [[Name]]")
	eq(md_of([pr([{"mention": {"resourceId": "r1", "text": "der Gott"}}])]), "[[Tyr|der Gott]]", "other text -> [[Name|Text]]")
	eq(md_of([pr([{"mention": {"resourceId": "r7", "name": "Moor", "text": "Moor"}}])]), "[[Moor]]", "mention.name used when the page is not in names")
	eq(md_of([pr([{"mention": {"resourceId": "r9", "text": "Fremd"}}])]), "[Fremd](lk://resources/r9)", "no name -> lk:// link")
	eq(md_of([pr([{"mention": {"resourceId": "r9", "documentId": "d4"}}])]), "[r9](lk://resources/r9/docs/d4)", "no name, no text -> id as label, document kept")
	eq(blocks_of("[[Tyr]]"), [pr([{"mention": {"resourceId": "r1", "text": "Tyr"}}])], "[[Title]] -> mention")
	eq(blocks_of("[[tyr|Gott]]"), [pr([{"mention": {"resourceId": "r1", "text": "Gott"}}])], "[[title|Text]] -> mention (case-insensitive)")
	eq(blocks_of("[Fremd](lk://resources/r9/docs/d4)"), [pr([{"mention": {"resourceId": "r9", "documentId": "d4", "text": "Fremd"}}])], "lk:// link -> mention")
	eq(md_of([pr([{"mention": {"resourceId": "r3", "name": "A|B"}}])]), "[A|B](lk://resources/r3)", "name unfit for a wikilink -> link form")


func _test_gm() -> void:
	var md := Wiki.with_gm_text("Text davor.", "Der Wirt lügt.\nEr ist ein Spion.\n\nZweiter Absatz.")
	var blocks := blocks_of(md)
	eq(blocks.size(), 2, "GM: two blocks")
	eq(str(blocks[1].get("kind", "")), "secret", "GM callout -> secret")
	eq(blocks[1].get("children", []), [pr([{"text": "Der Wirt lügt."}, {"break": true}, {"text": "Er ist ein Spion."}]), p("Zweiter Absatz.")], "GM: no title paragraph")
	eq(md_of(blocks), md, "GM: exactly the form the app writes")
	eq(Wiki.gm_text(md_of(blocks)), "Der Wirt lügt.\nEr ist ein Spion.\n\nZweiter Absatz.", "GM text readable by Wiki")
	var labelled := Wiki.with_gm_text("", "Er lügt.", "Secret")
	eq(md_of(blocks_of(labelled)), labelled, "GM with a label line round-trips")
	eq(Wiki.gm_text(md_of(blocks_of(labelled)), "Secret"), "Er lügt.", "GM label still found by Wiki")
	eq(md_of([{"kind": "secret", "children": [p("x")]}]), "> %s %s\n> x" % [LkMd.GM_MARK, I18n.t("Only for you")], "secret -> > [!gm]")
	eq(md_of([{"kind": "secret", "children": [pr([{"text": "Plan", "bold": true}]), p("x")]}]), "> [!gm] Plan\n> x", "secret with a bold first paragraph -> title")
	eq(strip_ids(blocks_of("> [!GM] Plan\n> x")), [{"kind": "secret", "children": [pr([{"text": "Plan", "bold": true}]), p("x")]}], "GM title -> bold paragraph")
	eq(Wiki.strip_gm(md_of([p("offen"), {"kind": "secret", "children": [p("geheim")]}])), "offen", "players do not see it")


func _test_callouts() -> void:
	var tones := {"info": "info", "note": "note", "success": "tip", "warning": "warning", "error": "danger", "custom": "note"}
	for tone: String in tones:
		eq(md_of([{"kind": "callout", "tone": tone, "icon": "x", "color": "#123456", "children": [p("t")]}]), "> [!%s]\n> t" % tones[tone], "callout tone %s" % tone)
	var back := {"info": "info", "note": "note", "tip": "success", "success": "success", "warning": "warning", "danger": "error", "error": "error", "example": "note", "quote": "note", "abstract": "note"}
	for typ: String in back:
		eq(blocks_of("> [!%s]\n> t" % typ), [{"kind": "callout", "tone": back[typ], "children": [p("t")]}], "callout type %s" % typ)
	eq(blocks_of("> [!info] Titel *x*\n> t"), [{"kind": "callout", "tone": "info", "children": [pr([{"text": "Titel ", "bold": true}, {"text": "x", "bold": true, "italic": true}]), p("t")]}], "callout title -> bold paragraph")
	eq(blocks_of("> [!tip]+ Offen\n> t"), [{"kind": "expand", "title": "Offen", "children": [p("t")]}], "+ fold -> expand")
	eq(blocks_of("> [!warning]- Zu\n> t"), [{"kind": "expand", "title": "Zu", "children": [p("t")]}], "- fold -> expand")
	eq(md_of([{"kind": "expand", "title": "Mehr\nZeilen", "children": [p("t")]}]), "> [!note]- Mehr Zeilen\n> t", "expand title on one line")
	eq(blocks_of("> [!x] a\n\n> b"), [{"kind": "callout", "tone": "note", "children": [pr([{"text": "a", "bold": true}])]}, {"kind": "quote", "children": [p("b")]}], "blank line ends a quote")


func _test_tables() -> void:
	var t := {"kind": "table", "children": [
		{"kind": "tableRow", "children": [cell("Name", true), cell("a|b", true)]},
		{"kind": "tableRow", "children": [cell("x", false), cell("", false)]}]}
	eq(md_of([t]), "| Name | a\\|b |\n| --- | --- |\n| x |  |", "table with pipe")
	var t2 := {"kind": "table", "children": [
		{"kind": "tableRow", "children": [cell("a", false), cell("b", false)]},
		{"kind": "tableRow", "children": [cell("c", false), cell("d", false)]}]}
	var back := blocks_of(md_of([t2]))
	eq(back[0]["children"][0]["children"][0]["header"], true, "first row becomes the header")
	eq(back[0]["children"][1]["children"][0]["header"], false, "body rows are no header")
	var br := {"kind": "table", "children": [{"kind": "tableRow", "children": [{"kind": "tableCell", "header": true, "children": [pr([{"text": "a"}, {"break": true}, {"text": "b"}])]}]}]}
	eq(md_of([br]), "| a<br>b |\n| --- |", "line break in a cell")
	eq(strip_ids(blocks_of(md_of([br]))), [br], "cell line break round trip")
	var span := {"kind": "table", "id": "t1", "children": [{"kind": "tableRow", "children": [{"kind": "tableCell", "header": true, "colspan": 2, "children": [p("a")]}]}]}
	eq(md_of([span]), "<!-- lk:block t1 -->", "colspan -> placeholder")
	var two := {"kind": "table", "id": "t2", "children": [{"kind": "tableRow", "children": [{"kind": "tableCell", "header": true, "children": [p("a"), p("b")]}]}]}
	eq(md_of([two]), "<!-- lk:block t2 -->", "two paragraphs in a cell -> placeholder")
	eq(blocks_of("| a | b |\n|:--|--:|\n| 1 |\n| 1 | 2 | 3 |").size(), 1, "ragged rows read")
	eq(blocks_of("| a | b |\n|:--|--:|\n| 1 |")[0]["children"][1]["children"].size(), 2, "short row padded")


func _test_lists() -> void:
	var nested := blocks_of("- a\n  - b\n    1. c\n- d")
	eq(md_of(nested), "- a\n\t- b\n\t\t1. c\n- d", "2-space nesting read, written with tabs")
	eq(strip_ids(blocks_of("- a\n1. b")), [{"kind": "bulletList", "children": [li("a")]}, {"kind": "orderedList", "children": [li("b")]}], "marker type change -> next list")
	eq(strip_ids(blocks_of("- a\n- [ ] b")), [{"kind": "bulletList", "children": [li("a")]}, {"kind": "taskList", "children": [{"kind": "taskItem", "checked": false, "content": [{"text": "b"}]}]}], "task after bullet -> task list")
	eq(strip_ids(blocks_of("- a\nweiter")), [{"kind": "bulletList", "children": [{"kind": "listItem", "children": [pr([{"text": "a"}, {"break": true}, {"text": "weiter"}])]}]}], "lazy continuation")
	eq(strip_ids(blocks_of("- a\n# H")), [{"kind": "bulletList", "children": [li("a")]}, {"kind": "heading", "level": 1, "content": [{"text": "H"}]}], "heading ends a list")
	var bad := {"kind": "bulletList", "id": "l1", "children": [{"kind": "listItem", "children": [p("a"), {"kind": "quote", "children": [p("q")]}]}]}
	eq(md_of([bad]), "<!-- lk:block l1 -->", "list item with a quote -> placeholder")
	var nested_task := {"kind": "taskList", "id": "tl", "children": [{"kind": "taskItem", "checked": false, "content": [{"text": "a"}], "children": [p("x")]}]}
	eq(md_of([nested_task]), "<!-- lk:block tl -->", "task item with children -> placeholder")


func _test_chunk_reuse() -> void:
	var blocks: Array = [
		{"kind": "heading", "id": "h1", "level": 1, "align": "center", "content": [{"text": "Titel", "color": "#FF0000"}]},
		{"kind": "paragraph", "id": "p1", "align": "right", "background": "#EEEEEE", "content": [{"text": "Eins"}]},
		{"kind": "paragraph", "id": "p2", "content": [{"text": "Zwei", "highlight": "#FFFF00"}, {"icon": {"name": "fas fa-heart"}}]},
		{"kind": "callout", "id": "c1", "tone": "custom", "icon": "fas fa-star", "color": "#00AA00", "children": [{"kind": "paragraph", "id": "c1p", "content": [{"text": "Kasten"}]}]},
	]
	var res := LkMd.from_blocks(blocks, {"names": NAMES})
	var md := str(res["markdown"])
	var chunks: Array = res["chunks"]
	eq(chunks.size(), 4, "one chunk per block")
	eq(LkMd.to_blocks(md, {"ids": IDS, "chunks": chunks}), blocks, "unchanged text -> the original blocks verbatim")
	var edited := md.replace("Zwei", "Zwei geändert")
	var back := LkMd.to_blocks(edited, {"ids": IDS, "chunks": chunks})
	eq(back.size(), 4, "edit: still four blocks")
	eq(back[0], blocks[0], "edit: heading kept with colour and align")
	eq(back[1], blocks[1], "edit: paragraph kept with background")
	eq(back[2], p("Zwei geändert"), "edit: only the edited block is new (no id, no highlight)")
	eq(back[3], blocks[3], "edit: custom callout kept")
	# a new block in between, an identical copy, reordering
	var more := LkMd.to_blocks("Neu\n\n" + md.replace("Eins", "Eins\n\nEins"), {"ids": IDS, "chunks": chunks})
	eq(more.size(), 6, "insert: six blocks")
	eq(more[0], p("Neu"), "insert: new block first")
	eq(more[2], blocks[1], "insert: first copy keeps the original")
	eq(more[3], p("Eins"), "insert: a stored chunk is reused once")
	var swapped := LkMd.to_blocks("\n\n".join(PackedStringArray([chunks[3]["md"], chunks[0]["md"]])), {"ids": IDS, "chunks": chunks})
	eq(swapped, [blocks[3], blocks[0]], "moved / deleted chunks")
	# the reused blocks are copies
	(more[2] as Dictionary)["align"] = "left"
	eq(blocks[1]["align"], "right", "reused blocks are deep copies")


func _test_placeholders() -> void:
	var embed := {"kind": "embed", "id": "e1", "url": "https://youtube.com/x"}
	var blocks: Array = [p("vorher"), embed, p("nachher"), {"kind": "meter", "content": []}]
	var res := LkMd.from_blocks(blocks)
	var md := str(res["markdown"])
	eq(md, "vorher\n\n<!-- lk:block e1 -->\n\nnachher\n\n<!-- lk:block -->", "non-convertible -> placeholder")
	var ctx := {"chunks": res["chunks"], "ids": IDS}
	eq(LkMd.to_blocks(md, ctx), blocks, "placeholders restored")
	var moved := LkMd.to_blocks("vorher geändert\n\nnachher\n<!-- lk:block e1 -->", ctx)
	eq(moved, [p("vorher geändert"), p("nachher"), embed], "moved placeholder (also inside a chunk) restored by id")
	eq(LkMd.to_blocks("vorher\n\nnachher", ctx), [p("vorher"), p("nachher")], "deleted placeholder -> block deleted")
	eq(LkMd.to_blocks("<!-- lk:block zz -->", ctx), [{"kind": "unsupported", "id": "zz"}], "unknown id -> unsupported")
	eq(LkMd.to_blocks("<!-- lk:block e1 -->\n\n<!-- lk:block e1 -->", ctx), [embed], "duplicated placeholder restored once")
	eq(LkMd.to_blocks("<!--lk:block   e1-->", ctx), [embed], "placeholder spacing tolerated")
	var nested := {"kind": "callout", "id": "c9", "tone": "info", "children": [p("x"), {"kind": "embed", "id": "e2"}]}
	eq(md_of([nested]), "<!-- lk:block c9 -->", "nested non-convertible -> placeholder for the top-level block")
	var deep := {"kind": "quote", "id": "q9", "children": [{"kind": "bulletList", "children": [li("a", [{"kind": "bulletList", "children": [{"kind": "listItem", "children": [p("b"), {"kind": "infobox"}]}]}])]}]}
	eq(md_of([deep]), "<!-- lk:block q9 -->", "deeply nested non-convertible -> placeholder")
	var icons := {"kind": "paragraph", "id": "pi", "content": [{"icon": {"name": "fas fa-heart"}}]}
	eq(md_of([icons]), "<!-- lk:block pi -->", "paragraph of icons only -> placeholder (not lost)")
	var unknown_run := {"kind": "paragraph", "id": "pu", "content": [{"text": "a"}, {"widget": {}}]}
	eq(md_of([unknown_run]), "<!-- lk:block pu -->", "unknown run -> placeholder")
	for kind: String in ["embed", "meter", "layout", "layoutColumn", "infobox", "keyValue", "resourceCollection", "resourceLink", "map", "textField", "unsupported", "somethingNew"]:
		eq(md_of([{"kind": kind, "id": "x"}]), "<!-- lk:block x -->", "%s -> placeholder" % kind)


func _test_split() -> void:
	var blocks: Array = [
		p("a"),
		{"kind": "code", "language": "", "text": "x\n\n\ny"},
		{"kind": "quote", "children": [p("q1"), p("q2")]},
		{"kind": "bulletList", "children": [li("l1"), li("l2", [{"kind": "bulletList", "children": [li("l3")]}])]},
		{"kind": "callout", "tone": "info", "children": [p("c1"), {"kind": "code", "language": "", "text": "k\n\nk"}]},
		{"kind": "table", "children": [{"kind": "tableRow", "children": [cell("h", true)]}, {"kind": "tableRow", "children": [cell("v", false)]}]},
		{"kind": "embed", "id": "e"},
	]
	var res := LkMd.from_blocks(blocks)
	var mds := PackedStringArray()
	for c: Dictionary in res["chunks"]:
		mds.append(str(c["md"]))
	eq(LkMd.split_chunks(str(res["markdown"])), mds, "split_chunks gives the chunks of from_blocks back")
	eq(LkMd.split_chunks("a\n\n\n\nb\r\n\r\nc\n"), PackedStringArray(["a", "b", "c"]), "several blank lines, CRLF")
	eq(LkMd.split_chunks("```\na\n\nb\n```\nc\n\nd"), PackedStringArray(["```\na\n\nb\n```\nc", "d"]), "fenced code keeps its blank lines")
	eq(LkMd.split_chunks("````\n```\n\n````"), PackedStringArray(["````\n```\n\n````"]), "longer fence")
	eq(LkMd.split_chunks(""), PackedStringArray(), "empty")


## Random formatted runs: every non-space character keeps its marks and link, and the Markdown is a fixed point.
func _test_fuzz() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4711
	var alphabet := ["a", "b", "Ä", " ", "*", "_", "~", "[", "]", "(", ")", "!", "#", "-", "1", ".", "\\", "`", "<", ">", "|", ":"]
	var keys := ["bold", "italic", "strike", "underline", "sup", "sub"]
	for round in 600:
		var runs: Array = []
		for r in rng.randi_range(1, 5):
			var text := ""
			for c in rng.randi_range(1, 4):
				text += alphabet[rng.randi_range(0, alphabet.size() - 1)]
			var run := {"text": text}
			if rng.randf() < 0.15:
				run = {"text": text, "code": true}
			else:
				for k: String in keys:
					if rng.randf() < 0.3:
						run[k] = true
				if rng.randf() < 0.15:
					run["link"] = "https://x.y/" + str(rng.randi_range(1, 2))
			runs.append(run)
			if rng.randf() < 0.1:
				runs.append({"break": true})
		var md := md_of([pr(runs)])
		var back := blocks_of(md)
		eq(md_of(back), md, "fuzz %d: Markdown is a fixed point (%s)" % [round, md.c_escape()])
		eq(_styled(back[0]["content"] if not back.is_empty() and back[0].get("kind") == "paragraph" else []), _styled(runs), "fuzz %d: marks kept (%s)" % [round, md.c_escape()])


## "char:marks" for every non-space character (white space may lose marks, line ends are trimmed).
func _styled(runs: Array) -> Array:
	var out: Array = []
	for r: Dictionary in runs:
		if not r.has("text"):
			continue
		var marks := ""
		for k: String in ["bold", "italic", "strike", "underline", "sup", "sub", "code"]:
			if r.get(k, false):
				marks += k[0] + k[1]
		if not r.get("code", false):
			marks += str(r.get("link", ""))
		for ch in str(r["text"]):
			if ch != " " and not (r.get("code", false) and ch == " "):
				out.append(ch + ":" + marks)
	return out


## Random Markdown: after one conversion the Markdown is stable (to_blocks / from_blocks are a fixed point).
func _test_fuzz_md() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 815
	var parts := ["a", "b c", " ", "\n", "\n\n", "*", "**", "_", "~~", "`", "[", "]", "(u)", "[[Tyr]]", "[[X|y]]", "<u>", "</u>", "<b>",
		"# ", "- ", "1. ", "> ", "> [!info] ", "> [!gm] ", "| a | b |\n| --- | --- |\n", "```\n", "---", "\t- ", "- [ ] ", "\\", "!", "<br>", "#", "Ä", "  ", "\n- a", "\n\t- b", "\n> ", "\n| x |", "![a](u)", "[x](lk://resources/r1)", "\n```", "~~~\n", "<sup>", "***", "\\*", "+ ", "2) ", "> [!note]- "]
	for round in 800:
		var md := ""
		for k in rng.randi_range(1, 12):
			md += parts[rng.randi_range(0, parts.size() - 1)]
		var once := md_of(blocks_of(md))
		eq(md_of(blocks_of(once)), once, "md fuzz %d: stable after one round (%s -> %s)" % [round, md.c_escape(), once.c_escape()])
