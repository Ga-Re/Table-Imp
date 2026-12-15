extends Node
## Wave 7: Notion-flavored Markdown (API 2026-12-01, markdown v2) <-> clean Markdown, title repair.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sync_notion_md_test.gd

var failures := 0

## The note from the user's workspace after a Notion two-way sync (front matter left out).
const USER_BODY := "# Notiz 1\n\n# <b>Tolle sachen</b>\n\n- alles wichtige\n\n- [ ] asd"


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a).substr(0, 400), JSON.stringify(b).substr(0, 400)])


func run() -> void:
	_test_inline()
	_test_blocks()
	_test_user_sample()
	_test_to_notion()
	_test_roundtrip()
	_test_titles()
	print("sync_notion_md_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


func _test_inline() -> void:
	var cases := [
		["<b>fett</b>", "**fett**"],
		["<strong>fett</strong> und <em>kursiv</em>", "**fett** und *kursiv*"],
		["a <i>b</i> c", "a *b* c"],
		["<s>weg</s>", "~~weg~~"],
		["<del>weg</del> <strike>auch</strike>", "~~weg~~ ~~auch~~"],
		["<code>x < y</code>", "`x < y`"],
		["<code>a`b</code>", "``a`b``"],
		["<b>bold </b>next", "**bold** next"],
		["word<b> bold</b>", "word **bold**"],
		["<b></b>leer", "leer"],
		["<b> </b>x", " x"],
		["<b><i>beides</i></b>", "***beides***"],
		["<i>a</i><i>b</i>", "*ab*"],
		["<u>unter</u>", "<u>unter</u>"],
		["<span underline=\"true\">unter</span>", "<u>unter</u>"],
		["<span color=\"red\">rot</span> text", "rot text"],
		["<span color=\"yellow_bg\">markiert</span>", "<mark>markiert</mark>"],
		["<span color=\"blue\"><b>blau fett</b></span>", "**blau fett**"],
		["Tom &amp; Jerry &nbsp;x &quot;q&quot;", "Tom & Jerry  x \"q\""],
		["&lt;tag&gt;", "\\<tag>"],
		["&amp;amp;", "&amp;amp;"],
		["`<b>code</b>` bleibt", "`<b>code</b>` bleibt"],
		["Text mit <unbekannt>tag</unbekannt>", "Text mit <unbekannt>tag</unbekannt>"],
		["<b>offen", "<b>offen"],
		["zu</b>", "zu</b>"],
		["<mention url=\"https://www.notion.so/abc\">Seite</mention>", "[Seite](https://www.notion.so/abc)"],
		["<mention url=\"user://123\">Gabi</mention> sagt", "@Gabi sagt"],
		["<mention url=\"https://x.y/z\" />", "<https://x.y/z>"],
		["am <date start=\"2026-11-02\" /> um", "am 2026-11-02 um"],
		["<date start=\"2026-11-02\" start-time=\"09:30\" end=\"2026-11-03\" />", "2026-11-02 09:30 – 2026-11-03"],
		["Formel $E=mc^2$", "Formel $E=mc^2$"],
		["\\[\\[Tyr\\]\\] Link", "[[Tyr]] Link"],
		["\\<sup>2\\</sup>", "<sup>2</sup>"],
		["x<b>\"q\"</b>y", "x<b>\"q\"</b>y"],
	]
	for c: Array in cases:
		eq(NotionMd.from_notion(c[0]), c[1], "from_notion inline: %s" % c[0])
		eq(NotionMd.from_notion(NotionMd.from_notion(c[0])), c[1], "from_notion idempotent: %s" % c[0])


func _test_blocks() -> void:
	eq(NotionMd.from_notion("Zeile eins<br />Zeile zwei"), "Zeile eins\nZeile zwei", "<br /> -> line break")
	eq(NotionMd.from_notion("- Punkt<br />weiter"), "- Punkt\n  weiter", "<br /> in a list item keeps the item")
	eq(NotionMd.from_notion("- [ ] Aufgabe<br/>mehr"), "- [ ] Aufgabe\n  mehr", "<br> in a task")
	eq(NotionMd.from_notion("> Zitat<br>zwei"), "> Zitat\n> zwei", "<br> in a quote")
	eq(NotionMd.from_notion("## Kopf<br />zeile"), "## Kopf zeile", "a heading has no line break")
	eq(NotionMd.from_notion("| a<br>b | c |\n| --- | --- |"), "| a<br>b | c |\n| --- | --- |", "table cells keep <br>")
	eq(NotionMd.from_notion("Absatz\n\n<p />\n\n<p />\n\nWeiter"), "Absatz\n\nWeiter", "empty blocks dropped")
	eq(NotionMd.from_notion("- a\n\n- b\n\n\t- c\n\n- [x] d\n\nText"), "- a\n- b\n\t- c\n- [x] d\n\nText", "list items joined again")
	eq(NotionMd.from_notion("1. a\n\n2. b"), "1. a\n2. b", "ordered list joined")
	eq(NotionMd.from_notion("<h2 color=\"blue\">Blau</h2>"), "## Blau", "coloured heading")
	eq(NotionMd.from_notion("<p color=\"gray_bg\">Grau <b>fett</b></p>"), "Grau **fett**", "coloured paragraph")
	eq(NotionMd.from_notion("<todo checked=\"true\" color=\"green\">Fertig</todo>"), "- [x] Fertig", "coloured to-do")
	eq(NotionMd.from_notion("<quote color=\"purple_bg\">Weise</quote>"), "> Weise", "coloured quote")
	eq(NotionMd.from_notion("<ul>\n<li color=\"blue\">eins</li>\n<li>zwei</li>\n</ul>"), "- eins\n- zwei", "coloured list")
	eq(NotionMd.from_notion("<ol>\n<li>eins</li>\n<li>zwei</li>\n</ol>"), "1. eins\n2. zwei", "coloured ordered list")
	eq(NotionMd.from_notion("<h3 color=\"red\">\nRot\n</h3>\n\nText"), "### Rot\n\nText", "multi-line container tag")
	eq(NotionMd.from_notion("# Alt {color=\"blue\"}"), "# Alt", "v1 block colour stripped")
	eq(NotionMd.from_notion("Zeile mit Umbruch\\\nweiter"), "Zeile mit Umbruch\nweiter", "v2 hard break backslash")
	var toggle := "<toggle>\nGeheimnis\n\nDer <b>Wirt</b> lügt.\n</toggle>"
	eq(NotionMd.from_notion(toggle), "<toggle>\nGeheimnis\n\nDer **Wirt** lügt.\n</toggle>", "toggle kept, inline inside converted")
	var callout := "<callout icon=\"💡\" color=\"yellow_bg\">\nTipp\n</callout>"
	eq(NotionMd.from_notion(callout), callout, "callout kept")
	var code := "```py\nx = \"<b>no</b>\" &amp; 1\n\n\n- a\n\n- b\n```"
	eq(NotionMd.from_notion(code), code, "code blocks are never touched")
	eq(NotionMd.from_notion("~~~\n<b>x</b>\n~~~"), "~~~\n<b>x</b>\n~~~", "tilde fences too")
	eq(NotionMd.from_notion("$$\nE = mc^2\n$$"), "$$\nE = mc^2\n$$", "display math kept")
	# clean_html: only inline HTML, lists and Notion tags stay
	eq(NotionMd.clean_html("<b>a</b>\n\n- x\n\n- y"), "**a**\n\n- x\n\n- y", "clean_html leaves loose lists")
	check(NotionMd.has_html("x <b>y</b>"), "has_html detects tags")
	check(not NotionMd.has_html("x **y**\n\n- a"), "has_html: clean text")
	check(not NotionMd.has_html("`<b>` in code"), "has_html ignores code spans")


func _test_user_sample() -> void:
	var clean := NotionMd.from_notion(USER_BODY)
	eq(clean, "# Notiz 1\n\n# **Tolle sachen**\n\n- alles wichtige\n- [ ] asd", "user sample: clean Markdown")
	var fixed := NotionMd.repair_title("Unbenannt", clean)
	eq([fixed["title"], fixed["body"], fixed["changed"]], ["Notiz 1", "# **Tolle sachen**\n\n- alles wichtige\n- [ ] asd", true], "user sample: title recovered from the first heading")
	# the remote form after the fix survives many round trips unchanged
	var form := clean
	for k in 6:
		form = NotionMd.from_notion(_notion_echo(NotionMd.to_notion(form)))
	eq(form, clean, "user sample: stable over 6 round trips")


## What Notion's v2 output looks like for what we sent: inline marks as tags, a blank line between
## all blocks, <br /> for line breaks (a small simulation of the documented format).
func _notion_echo(md: String) -> String:
	var out := PackedStringArray()
	var fence := false
	for line in md.split("\n"):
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
		r.compile("~~([^~]+)~~")
		l = r.sub(l, "<s>$1</s>", true)
		r.compile("`([^`]+)`")
		l = r.sub(l, "<code>$1</code>", true)
		if not l.strip_edges().is_empty():
			if not out.is_empty() and not out[out.size() - 1].is_empty():
				out.append("")
			out.append(l)
	return "\n".join(out)


func _test_to_notion() -> void:
	eq(NotionMd.to_notion("Zeile eins\nZeile zwei"), "Zeile eins<br />Zeile zwei", "soft break -> <br />")
	eq(NotionMd.to_notion("- a\n  weiter\n- b"), "- a<br />weiter\n- b", "list continuation -> <br />")
	eq(NotionMd.to_notion("> a\n> b"), "> a<br />b", "quote lines -> <br />")
	eq(NotionMd.to_notion("hart  \nbruch"), "hart<br />bruch", "hard break -> <br />")
	eq(NotionMd.to_notion("# Titel\nText"), "# Titel\nText", "heading is not continued")
	eq(NotionMd.to_notion("<mark>gelb</mark>"), "<span color=\"yellow_bg\">gelb</span>", "<mark> -> yellow_bg span")
	eq(NotionMd.to_notion("```\na\nb\n```"), "```\na\nb\n```", "code untouched")
	eq(NotionMd.to_notion("| a | b |\n| - | - |\n| c | d |"), "| a | b |\n| - | - |\n| c | d |", "tables untouched")
	eq(NotionMd.to_notion("$$\na\nb\n$$"), "$$\na\nb\n$$", "math untouched")
	eq(NotionMd.to_notion("- a\n\t- b\n- c"), "- a\n\t- b\n- c", "nested lists untouched")


func _test_roundtrip() -> void:
	var samples: Array[String] = [
		"Erster Absatz.\n\nZweiter mit **fett**, *kursiv*, ~~weg~~ und `code`.",
		"## Beute\n\n- 30 GM\n- **Schwert +1**\n\t- verflucht\n- [x] erledigt\n\nDanach weiter.",
		"Zeile\nmit Umbruch\n\n> Vorlesetext\n> zweite Zeile",
		"1. eins\n2. zwei\n   weiter",
		"Ein [Link](https://example.com) und [[Wiki]] und <u>unter</u> und <mark>gelb</mark>.",
		"```gdscript\nvar x := \"<b>\"\n```\n\nNach dem Code.",
	]
	for md in samples:
		var form := md
		for k in 5:
			form = NotionMd.from_notion(_notion_echo(NotionMd.to_notion(form)))
		eq(form, md, "round trip x5 stable: %s" % md.substr(0, 40))
		eq(NotionMd.from_notion(md), md, "our Markdown is a fixed point: %s" % md.substr(0, 40))


func _test_titles() -> void:
	eq(NotionMd.repair_title("Notiz 1", "# Notiz 1\n\nText"), {"title": "Notiz 1", "body": "Text", "changed": true}, "duplicated H1 removed")
	eq(NotionMd.repair_title("Notiz 1", "# Anders\n\nText"), {"title": "Notiz 1", "body": "# Anders\n\nText", "changed": false}, "other H1 kept")
	eq(NotionMd.repair_title("", "\n# **Fett** Titel\nText")["title"], "Fett Titel", "plain title from a formatted heading")
	eq(NotionMd.repair_title("Untitled", "Kein Kopf"), {"title": "Untitled", "body": "Kein Kopf", "changed": false}, "no heading: unchanged")
	check(NotionMd.is_placeholder_title("Unbenannt") and NotionMd.is_placeholder_title("") and not NotionMd.is_placeholder_title("Taverne"), "placeholder titles")
