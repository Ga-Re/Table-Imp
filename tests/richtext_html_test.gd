extends Node
## Wave 7: the rich editor and the Markdown preview render common inline HTML (b strong i em u s del code br
## mark sup sub span) as formatting instead of literal tags, without breaking the lossless round trip.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/richtext_html_test.gd

var failures := 0


func eq(a: Variant, b: Variant, what: String) -> void:
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s\n    got:      %s\n    expected: %s" % [what, var_to_str(a), var_to_str(b)])


func check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + what)


func doc_of(md: String) -> RichDocument:
	var d := RichDocument.new()
	d.set_markdown(md)
	return d


func styles(b: RichBlock) -> Array:
	return Array(b.st)


func run() -> void:
	# the user's sample: a heading with literal tags
	var sample := "# Notiz 1\n\n# <b>Tolle sachen</b>\n\n- alles wichtige\n\n- [ ] asd"
	var d := doc_of(sample)
	var h := d.blocks[1]
	eq([h.type, h.text], [RichBlock.H, "Tolle sachen"], "heading text without tags")
	check(styles(h).all(func(v: int) -> bool: return v & RichBlock.BOLD), "heading text is bold")
	eq(d.get_markdown(), sample, "unedited document stays byte-identical")
	# editing the block writes canonical Markdown
	d.set_caret(Vector2i(1, h.length()))
	d.insert_text("!")
	check(d.get_markdown().contains("# **Tolle sachen!**"), "edited heading -> Markdown bold: " + d.get_markdown())

	var cases := [
		["<b>a</b><strong>b</strong>", "ab", RichBlock.BOLD],
		["<i>kursiv</i>", "kursiv", RichBlock.ITALIC],
		["<em>kursiv</em>", "kursiv", RichBlock.ITALIC],
		["<s>weg</s>", "weg", RichBlock.STRIKE],
		["<del>weg</del>", "weg", RichBlock.STRIKE],
		["<u>unter</u>", "unter", RichBlock.UNDERLINE],
		["<mark>gelb</mark>", "gelb", RichBlock.MARK],
		["<sup>2</sup>", "2", RichBlock.SUP],
		["<sub>2</sub>", "2", RichBlock.SUB],
		["<code>a &lt; b</code>", "a < b", RichBlock.CODE_SPAN],
		["<span color=\"red\">rot</span>", "rot", 0],
	]
	for c: Array in cases:
		var b := doc_of(c[0]).blocks[0]
		eq(b.text, c[1], "text of " + c[0])
		check(styles(b).all(func(v: int) -> bool: return v == c[2]), "style of %s: %s" % [c[0], str(styles(b))])
		eq(doc_of(c[0]).get_markdown(), c[0], "lossless: " + c[0])
	# nesting with Markdown inside HTML and HTML inside Markdown
	var n := doc_of("<b>fett *und kursiv*</b> **<u>beides</u>**").blocks[0]
	eq(n.text, "fett und kursiv beides", "nested text")
	check(n.st[9] & RichBlock.BOLD and n.st[9] & RichBlock.ITALIC, "italic inside <b>")
	check(n.st[n.length() - 1] & RichBlock.BOLD and n.st[n.length() - 1] & RichBlock.UNDERLINE, "<u> inside **")
	# line break
	var br := doc_of("eins<br />zwei").blocks[0]
	eq(br.text, "eins\nzwei", "<br /> is a line break")
	# unknown / unclosed tags stay visible (verbatim) and lossless
	var unk := doc_of("Text <foo>x</foo> und <b>offen")
	check(unk.blocks[0].text.contains("<foo>") and unk.blocks[0].text.contains("<b>offen"), "unknown and unclosed tags stay literal")
	eq(unk.get_markdown(), "Text <foo>x</foo> und <b>offen", "unknown tags lossless")
	# code is never interpreted
	var code := doc_of("`<b>x</b>`\n\n```\n<b>y</b>\n```")
	eq(code.blocks[0].text, "<b>x</b>", "code span keeps tags")
	eq(code.blocks[1].text, "<b>y</b>", "code block keeps tags")
	# serializer writes HTML-only styles back as tags, spaces stay inside
	var u := doc_of("<u>a b</u> c")
	u.set_caret(Vector2i(0, 5))
	u.insert_text("!")
	eq(u.get_markdown(), "<u>a b</u> c!", "underline over a space written back as one tag")
	var mk := doc_of("x <mark>gelb</mark>")
	mk.set_caret(Vector2i(0, 3))
	mk.insert_text("X")
	eq(mk.get_markdown(), "x <mark>gXelb</mark>", "typing inside <mark> continues the highlight")

	# Markdown preview (RichTextLabel BBCode)
	var bb := Markdown.to_bbcode("# <b>Tolle sachen</b>\n\nA <i>b</i> <u>c</u> <mark>d</mark> <s>e</s> <code>f &lt;</code> g<br>h <span color=\"red\">i</span>")
	check(not bb.contains("<b>") and not bb.contains("<i>") and not bb.contains("<u>") and not bb.contains("<span"), "preview: no literal tags: " + bb)
	check(bb.contains("[u]c[/u]") and bb.contains("[i]b[/i]") and bb.contains("[s]e[/s]") and bb.contains("[bgcolor="), "preview: tags become BBCode: " + bb)
	check(bb.contains("f <"), "preview: code entities decoded")
	check(Markdown.to_bbcode("`<b>x</b>`").contains("<b>x</b>"), "preview: code span keeps tags")
	print("richtext_html_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))
