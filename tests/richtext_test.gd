extends Node
## Rich-text editor: Markdown round trip, document editing operations, autoformat, MarkdownEditor API.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/richtext_test.gd

var failures := 0
var checks := 0


func eq(a: Variant, b: Variant, what: String) -> void:
	checks += 1
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s\n    got:      %s\n    expected: %s" % [what, var_to_str(a), var_to_str(b)])


func check(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + what)


func doc_of(md: String) -> RichDocument:
	var d := RichDocument.new()
	d.set_markdown(md)
	return d


func same_model(a: RichDocument, b: RichDocument) -> bool:
	if a.blocks.size() != b.blocks.size():
		return false
	for i in a.blocks.size():
		var x := a.blocks[i]
		var y := b.blocks[i]
		if not x.same_as(y):
			return false
		for k in x.lk.size():
			var lx: Variant = a.links[x.lk[k]]
			var ly: Variant = b.links[y.lk[k]]
			if (lx == null) != (ly == null):
				return false
			if lx != null and (lx["href"] != ly["href"] or lx["wiki"] != ly["wiki"] or lx["title"] != ly["title"]):
				return false
	return true


func describe(d: RichDocument) -> String:
	var out := PackedStringArray()
	for b in d.blocks:
		out.append("%d/%d/%d:%s" % [b.type, b.level, b.list, b.text])
	return " | ".join(out)


const CORPUS := [
	"",
	"Just one line",
	"Just one line\n",
	"# Heading 1\n\n## Heading 2\n\n### Heading 3\n\n#### Heading 4\n\nText\n",
	"# Title\nDirectly below\n## Next\n- item\n",
	"Setext title\n============\n\nSetext two\n----------\n\nText\n",
	"Paragraph one\nwith a soft break\n\nParagraph two  \nhard break\n",
	"- one\n- two\n  - nested a\n  - nested b\n    - deep\n- three\n",
	"* star\n* list\n\n+ plus\n+ list\n",
	"1. first\n2. second\n   1. inner\n   2. inner two\n3. third\n",
	"- one\n\t- tab nested\n\t\t- tab deep\n- two\n",
	"- [ ] open task\n- [x] done task\n  - [ ] nested task\n- [X] upper\n",
	"- item one\n  continued line\n- item two\n",
	"- loose one\n\n- loose two\n\n- loose three\n",
	"> A quote\n> over two lines\n\n> [!note] Callout\n> Body\n",
	"> quote with list\n> - a\n> - b\n\nafter\n",
	"```gdscript\nfunc a() -> void:\n\tpass\n```\n\n~~~\ntilde fence\n~~~\n",
	"```\nunclosed fence\nstill code",
	"Text\n\n---\n\nMore\n\n***\n\n___\n",
	"A [link](https://example.com) and [titled](https://example.com \"Title\") and <https://auto.link>.\n",
	"Wiki [[Target]] and [[Target|Alias]] and [[Note#Heading]] and ![[embed.md]].\n",
	"| A | B |\n| --- | :-: |\n| 1 | 2 |\n| **x** | [[y]] |\n\nafter table\n",
	"<div class=\"box\">\n<b>html</b> *not parsed*\n</div>\n\nInline <span style=\"color:red\">html</span> stays.\n",
	"Footnote here[^1] and again[^note].\n\n[^1]: The first footnote.\n[^note]: Another one.\n",
	"[ref]: https://example.com \"Ref\"\n\nUse [the ref][ref] here.\n",
	"---\ntitle: Frontmatter\ntags: [a, b]\n---\n\n# After frontmatter\n",
	"**bold** *italic* ***both*** ~~strike~~ `code` **bold with *nested italic* inside** and _under_ __score__\n",
	"Mixed **bold [link](https://x.y) end** and *`code in italic`* and ~~**bold strike**~~.\n",
	"Escapes: \\*not italic\\* and \\# not heading, 2 \\* 3, snake_case_word, a\\_b, \\[x\\](y), back\\\\slash\n",
	"\\# literal hash\n\n\\- literal dash\n\n1\\. literal number\n\n\\> literal quote\n",
	"Image inline ![alt](pic.png) text.\n\n![Standalone](maps/cave.png)\n\n![[embedded.jpg]]\n",
	"    indented code\n    second line\n\nnormal\n",
	"1. item\n\n   second paragraph of the item\n\n2. next\n",
	"$$\nx^2 + y^2\n$$\n\ntext with $inline$ math\n",
	"\n\nLeading blank lines\n\n\n\nMany blanks between\n\n\n",
	"Line with trailing spaces   \n\tTabbed line\n",
	"Umlaute äöü ß — „Zitat“ … 🐉 emoji\n",
	"- a\n- b\n\nParagraph right after list\n- c\n",
	"Text with `` double `tick` code `` and ``` ` ```.\n",
	"Auto 2 * 3 * 4 and * loose star and a*b*c and __init__ and file_name.txt\n",
]


func run() -> void:
	_round_trip()
	_parse_details()
	_editing()
	_styles()
	_lists()
	_undo()
	_autoformat()
	_copy_paste()
	_serialize_edits()
	await _editor_controls()
	print("richtext: %d checks, %d failures" % [checks, failures])


func _round_trip() -> void:
	for md: String in CORPUS:
		var d := doc_of(md)
		# 1. untouched document: identical
		eq(d.get_markdown(), md, "unedited get_markdown() is identical")
		# 2. block sources alone reproduce the text (no reliance on the 'unmodified' shortcut)
		var body := RichMarkdown.serialize(d.blocks, d.links, d.indent_unit)
		var expect := md
		if not body.is_empty():
			eq(body + d.trailing, expect, "source-preserving serialize is identical")
		# 3. canonical form parses back to the same model and is a fixed point
		var canon := d.get_canonical_markdown()
		var d2 := doc_of(canon)
		check(same_model(d, d2), "canonical form keeps the model for:\n%s\n--- canonical:\n%s\n--- a: %s\n--- b: %s" % [md, canon, describe(d), describe(d2)])
		eq(d2.get_canonical_markdown(), canon, "canonical form is a fixed point")
	# CRLF input is normalised only when edited
	var crlf := "# A\r\n\r\ntext\r\n"
	var dc := doc_of(crlf)
	eq(dc.get_markdown(), crlf, "CRLF document untouched")
	dc.set_caret(Vector2i(1, 4))
	dc.insert_text("!")
	eq(dc.get_markdown(), "# A\n\ntext!\n", "edited CRLF document becomes LF")


func _parse_details() -> void:
	var d := doc_of("# Title\n\nSome **bold** and *it* [l](u) [[W|a]]\n\n- [x] done\n  - sub\n\n> q\n\n```js\ncode\n```\n\n---\n\n| a |\n|---|\n")
	eq(d.blocks.size(), 8, "block count")
	eq(d.blocks[0].type, RichBlock.H, "heading type")
	eq(d.blocks[0].level, 1, "heading level")
	eq(d.blocks[0].text, "Title", "heading text")
	var p := d.blocks[1]
	eq(p.text, "Some bold and it l a", "inline markers removed from text")
	eq(p.st[5], RichBlock.BOLD, "bold bit")
	eq(p.st[4], 0, "space before bold is plain")
	eq(p.st[14], RichBlock.ITALIC, "italic bit")
	check(p.lk[17] != 0 and d.links[p.lk[17]]["href"] == "u", "link target")
	check(p.lk[19] != 0 and d.links[p.lk[19]]["wiki"] == true and d.links[p.lk[19]]["href"] == "W", "wiki link target + alias")
	eq(d.blocks[2].list, RichBlock.TASK, "task item")
	eq(d.blocks[2].checked, true, "task checked")
	eq(d.blocks[3].level, 1, "nested list level")
	eq(d.blocks[4].type, RichBlock.QUOTE, "quote")
	eq(d.blocks[5].type, RichBlock.CODE, "code")
	eq(d.blocks[5].info, "js", "code language")
	eq(d.blocks[5].text, "code", "code text")
	eq(d.blocks[6].type, RichBlock.HR, "rule")
	eq(d.blocks[7].type, RichBlock.TABLE, "table is a TABLE block (wave 12)")
	eq(d.blocks[7].text, "a", "table cell text")
	eq(d.blocks[7].src, "| a |\n|---|", "table source kept verbatim")
	var e := doc_of("***both*** and **a*b*c** and _x_ and snake_case and 2 * 3")
	var b := e.blocks[0]
	eq(b.text, "both and abc and x and snake_case and 2 * 3", "emphasis text")
	eq(b.st[0], RichBlock.BOLD | RichBlock.ITALIC, "bold italic")
	eq(b.st[9], RichBlock.BOLD, "bold a")
	eq(b.st[10], RichBlock.BOLD | RichBlock.ITALIC, "nested italic b")
	eq(b.st[17], RichBlock.ITALIC, "underscore italic")
	eq(b.st[25], 0, "intraword underscore is plain")
	var img := doc_of("![Map](maps/a.png)\n\n![[b.jpg]]\n")
	eq(img.blocks[0].type, RichBlock.IMAGE, "image block")
	eq(img.blocks[0].info, "maps/a.png", "image path")
	eq(img.blocks[0].alt, "Map", "image alt")
	eq(img.blocks[1].info, "b.jpg", "embed path")
	var nums := doc_of("3. a\n4. b\n   1. x\n5. c\n\ntext\n\n1. z\n")
	eq(Array(nums.numbers()), [3, 4, 1, 5, 0, 1], "display numbers")


func _editing() -> void:
	var d := doc_of("# Title\n\nHello world\n\nSecond paragraph\n")
	d.set_caret(Vector2i(1, 5))
	d.insert_text(",")
	eq(d.blocks[1].text, "Hello, world", "insert text")
	eq(d.caret, Vector2i(1, 6), "caret after insert")
	check(d.modified, "modified flag")
	eq(d.get_markdown(), "# Title\n\nHello, world\n\nSecond paragraph\n", "only the edited block is rewritten")
	# replace a selection by typing
	d.select(Vector2i(1, 7), Vector2i(1, 12))
	d.insert_text("W")
	eq(d.blocks[1].text, "Hello, W", "typing replaces the selection")
	# delete across blocks
	d.select(Vector2i(0, 2), Vector2i(2, 7))
	d.delete_selection()
	eq(d.blocks.size(), 1, "blocks merged by delete")
	eq(d.blocks[0].text, "Tiparagraph", "merged text")
	eq(d.blocks[0].type, RichBlock.H, "first block type wins")
	eq(d.caret, Vector2i(0, 2), "caret at the join")
	# enter splits, backspace joins
	var e := doc_of("One two\n\nThree\n")
	e.set_caret(Vector2i(0, 3))
	e.enter()
	eq(describe(e), "0/0/0:One | 0/0/0: two | 0/0/0:Three", "enter splits the paragraph")
	eq(e.caret, Vector2i(1, 0), "caret in the new block")
	e.backspace()
	eq(describe(e), "0/0/0:One two | 0/0/0:Three", "backspace joins")
	eq(e.caret, Vector2i(0, 3), "caret at the join after backspace")
	e.set_caret(Vector2i(0, 7))
	e.delete_forward()
	eq(describe(e), "0/0/0:One twoThree", "delete joins with the next block")
	e.backspace(true)
	eq(e.blocks[0].text, "One Three", "word backspace")
	# heading: enter at the end gives a paragraph, backspace at start turns into paragraph
	var h := doc_of("## Head\n")
	h.set_caret(Vector2i(0, 4))
	h.enter()
	eq(h.blocks[1].type, RichBlock.P, "enter after heading -> paragraph")
	h.set_caret(Vector2i(0, 0))
	h.backspace()
	eq(h.blocks[0].type, RichBlock.P, "backspace at heading start -> paragraph")
	# rule / image are atomic
	var r := doc_of("a\n\n---\n\nb\n")
	r.set_caret(Vector2i(2, 0))
	r.backspace()
	eq(describe(r), "0/0/0:a | 0/0/0:b", "backspace after a rule removes the rule")
	r.select_all()
	r.insert_text("x")
	eq(describe(r), "0/0/0:x", "select all + type")
	# code block: enter keeps indentation, stays one block
	var c := doc_of("```\n\tif a:\n```\n")
	c.set_caret(Vector2i(0, 6))
	c.enter()
	eq(c.blocks.size(), 1, "enter inside code stays in the block")
	eq(c.blocks[0].text, "\tif a:\n\t", "auto indent in code")
	# quote: enter adds a line, enter on an empty last line leaves the quote
	var q := doc_of("> quote\n")
	q.set_caret(Vector2i(0, 5))
	q.enter()
	eq(q.blocks[0].text, "quote\n", "enter inside quote adds a line")
	q.enter()
	eq(describe(q), "3/0/0:quote | 0/0/0:", "second enter leaves the quote")
	# words
	var w := doc_of("Hello brave new-world")
	eq(w.word_range(Vector2i(0, 7)), Vector2i(6, 11), "word range")
	eq(w.next_word(Vector2i(0, 0)), Vector2i(0, 5), "next word")
	eq(w.prev_word(Vector2i(0, 11)), Vector2i(0, 6), "prev word")
	eq(w.next_pos(Vector2i(0, 21)), Vector2i(0, 21), "next_pos clamps at the end")


func _styles() -> void:
	var d := doc_of("Hello brave world\n")
	d.select(Vector2i(0, 6), Vector2i(0, 11))
	d.toggle_style(RichBlock.BOLD)
	eq(d.get_markdown(), "Hello **brave** world\n", "bold over selection")
	check(d.format_state()["bold"], "format state bold")
	d.toggle_style(RichBlock.ITALIC)
	eq(d.get_markdown(), "Hello ***brave*** world\n", "bold + italic")
	d.toggle_style(RichBlock.BOLD)
	eq(d.get_markdown(), "Hello *brave* world\n", "bold removed again")
	d.select(Vector2i(0, 0), Vector2i(0, 17))
	d.toggle_style(RichBlock.STRIKE)
	eq(d.get_markdown(), "~~Hello *brave* world~~\n", "strike around italic")
	d.toggle_style(RichBlock.STRIKE)
	d.select(Vector2i(0, 4), Vector2i(0, 8))
	d.toggle_style(RichBlock.CODE_SPAN)
	eq(d.get_markdown(), "Hell`o `*`br`ave* world\n", "code span across an italic border")
	# selection with surrounding spaces: markers hug the words
	var s := doc_of("one two three\n")
	s.select(Vector2i(0, 3), Vector2i(0, 8))
	s.toggle_style(RichBlock.BOLD)
	eq(s.get_markdown(), "one **two** three\n", "bold markers do not wrap spaces")
	# across blocks
	var m := doc_of("first line\n\n- item text\n")
	m.select(Vector2i(0, 6), Vector2i(1, 4))
	m.toggle_style(RichBlock.BOLD)
	eq(m.get_markdown(), "first **line**\n\n- **item** text\n", "bold across blocks")
	# typing style without selection
	var t := doc_of("ab\n")
	t.set_caret(Vector2i(0, 2))
	t.toggle_style(RichBlock.BOLD)
	t.insert_text("c")
	t.insert_text("d")
	t.toggle_style(RichBlock.BOLD)
	t.insert_text("e")
	eq(t.get_markdown(), "ab**cd**e\n", "pending style for typed text")
	# links
	var l := doc_of("see the docs here\n")
	l.select(Vector2i(0, 8), Vector2i(0, 12))
	l.set_link("https://docs.example")
	eq(l.get_markdown(), "see the [docs](https://docs.example) here\n", "link over selection")
	l.set_caret(Vector2i(0, 10))
	eq(l.format_state()["href"], "https://docs.example", "link state at caret")
	l.set_link("[[Docs Note]]")
	eq(l.get_markdown(), "see the [[Docs Note|docs]] here\n", "link changed to wiki link")
	l.set_link("")
	eq(l.get_markdown(), "see the docs here\n", "link removed")
	# editing the text of a plain wiki link renames its target
	var wl := doc_of("go to [[Tavern]] now\n")
	wl.set_caret(Vector2i(0, 11))
	wl.insert_text("e")
	eq(wl.get_markdown(), "go to [[Taveren]] now\n", "typing inside a wiki link")
	wl.set_caret(Vector2i(0, 13))
	wl.insert_text("s")
	eq(wl.get_markdown(), "go to [[Tavern]]s now\n".replace("Tavern", "Taveren"), "typing after a wiki link is plain text")
	# block types
	var b := doc_of("alpha\n\nbeta\n")
	b.select(Vector2i(0, 1), Vector2i(1, 2))
	b.set_block(RichBlock.LI, 0, RichBlock.NUMBER)
	eq(b.get_markdown(), "1. alpha\n2. beta\n", "numbered list from paragraphs")
	b.set_block(RichBlock.LI, 0, RichBlock.TASK)
	eq(b.get_markdown(), "- [ ] alpha\n- [ ] beta\n", "task list")
	b.toggle_check(1)
	eq(b.get_markdown(), "- [ ] alpha\n- [x] beta\n", "checkbox toggled")
	b.set_block(RichBlock.LI, 0, RichBlock.TASK)
	eq(b.get_markdown(), "alpha\n\nbeta\n", "same type again -> paragraphs")
	b.set_caret(Vector2i(0, 0))
	b.set_block(RichBlock.H, 2)
	eq(b.get_markdown(), "## alpha\n\nbeta\n", "heading")
	eq(b.format_state()["block"], "h2", "block state")
	b.select(Vector2i(0, 0), Vector2i(1, 4))
	b.set_block(RichBlock.CODE)
	eq(b.get_markdown(), "```\nalpha\nbeta\n```\n", "code block from two blocks")
	b.set_block(RichBlock.QUOTE)
	eq(b.get_markdown(), "> alpha\n> beta\n", "quote")
	b.insert_rule()
	eq(b.get_markdown(), "> alpha\n> beta\n\n---\n", "rule inserted")


func _lists() -> void:
	var d := doc_of("- one\n- two\n")
	d.set_caret(Vector2i(1, 3))
	d.enter()
	eq(describe(d), "2/0/0:one | 2/0/0:two | 2/0/0:", "enter continues the list")
	d.insert_text("x")
	check(d.indent(1), "indent works")
	eq(d.get_markdown(), "- one\n- two\n\t- x\n", "nested item serialised")
	check(not d.indent(1), "cannot indent deeper than parent + 1")
	d.enter()
	d.enter()
	eq(d.blocks[3].level, 0, "enter on an empty nested item outdents")
	eq(d.blocks[3].type, RichBlock.LI, "still a list item")
	d.enter()
	eq(d.blocks[3].type, RichBlock.P, "enter on an empty top level item ends the list")
	eq(d.get_markdown(), "- one\n- two\n\t- x\n", "empty paragraph is not written")
	# numbered list continues and renumbers
	var n := doc_of("1. a\n2. b\n3. c\n")
	n.set_caret(Vector2i(0, 1))
	n.enter()
	n.insert_text("new")
	eq(n.get_markdown(), "1. a\n2. new\n3. b\n4. c\n", "numbers follow after an insert")
	# task list continues unchecked
	var t := doc_of("- [x] done\n")
	t.set_caret(Vector2i(0, 4))
	t.enter()
	eq(t.blocks[1].list, RichBlock.TASK, "task continues")
	eq(t.blocks[1].checked, false, "new task is unchecked")
	# keeps the 2-space indent style of the source
	var s := doc_of("- a\n  - b\n")
	s.set_caret(Vector2i(1, 1))
	s.insert_text("!")
	eq(s.get_markdown(), "- a\n  - b!\n", "indent unit of the document is kept")
	s.set_caret(Vector2i(1, 0))
	s.backspace()
	eq(s.blocks[1].level, 0, "backspace at item start outdents")
	s.backspace()
	eq(s.blocks[1].type, RichBlock.P, "backspace at top level item start -> paragraph")
	# indent a selection of items
	var m := doc_of("- a\n- b\n- c\n")
	m.select(Vector2i(1, 0), Vector2i(2, 1))
	m.indent(1)
	eq(m.get_markdown(), "- a\n\t- b\n\t- c\n", "indent several items")
	m.indent(-1)
	eq(m.get_markdown(), "- a\n- b\n- c\n", "outdent several items")


func _undo() -> void:
	var src := "# Title\n\nHello\n"
	var d := doc_of(src)
	d.set_caret(Vector2i(1, 5))
	for ch in " world":
		d.insert_text(ch)
	eq(d.blocks[1].text, "Hello world", "typed")
	check(d.undo(), "undo available")
	eq(d.blocks[1].text, "Hello", "typing is undone as one step")
	eq(d.caret, Vector2i(1, 5), "caret restored")
	eq(d.get_markdown(), src, "back to the original text")
	check(not d.can_undo(), "nothing left to undo")
	check(d.redo(), "redo")
	eq(d.blocks[1].text, "Hello world", "redo restores")
	d.select(Vector2i(0, 0), Vector2i(1, 5))
	d.delete_selection()
	d.enter()
	d.set_block(RichBlock.LI, 0, RichBlock.BULLET)
	eq(d.blocks.size(), 2, "after structural edits")
	d.undo()
	d.undo()
	d.undo()
	eq(d.blocks[1].text, "Hello world", "structural edits undone")
	eq(d.blocks[0].text, "Title", "heading back")
	d.undo()
	eq(d.get_markdown(), src, "all undone")
	d.redo()
	d.redo()
	eq(d.blocks.size(), 1, "redo twice")
	d.insert_text("z")
	check(not d.can_redo(), "new edit clears redo")


func _type(d: RichDocument, s: String) -> void:
	for ch in s:
		d.insert_text(ch)
		d.autoformat(ch)


func _autoformat() -> void:
	var d := RichDocument.new()
	_type(d, "# Title")
	eq(describe(d), "1/1/0:Title", "'# ' -> heading 1")
	d.undo()
	d.undo()
	eq(describe(d), "0/0/0:# ", "undo gives the typed characters back")
	d = RichDocument.new()
	_type(d, "## Sub")
	eq(describe(d), "1/2/0:Sub", "'## ' -> heading 2")
	d = RichDocument.new()
	_type(d, "- item")
	eq(describe(d), "2/0/0:item", "'- ' -> bullet")
	d.enter()
	_type(d, "[] task")
	eq(d.blocks[1].list, RichBlock.TASK, "'[] ' in a bullet -> task")
	eq(d.blocks[1].text, "task", "task text")
	d = RichDocument.new()
	_type(d, "1. first")
	eq(d.blocks[0].list, RichBlock.NUMBER, "'1. ' -> numbered")
	eq(d.blocks[0].type, RichBlock.LI, "numbered is a list item")
	d = RichDocument.new()
	_type(d, "[ ] todo")
	eq(d.blocks[0].list, RichBlock.TASK, "'[ ] ' -> task")
	d = RichDocument.new()
	_type(d, "> quote")
	eq(describe(d), "3/0/0:quote", "'> ' -> quote")
	d = RichDocument.new()
	_type(d, "```")
	eq(d.blocks[0].type, RichBlock.CODE, "``` -> code block")
	_type(d, "a = 1")
	eq(d.blocks[0].text, "a = 1", "typing in the code block (no autoformat)")
	d = RichDocument.new()
	_type(d, "---")
	eq(describe(d), "5/0/0: | 0/0/0:", "--- -> rule + paragraph")
	eq(d.caret, Vector2i(1, 0), "caret after the rule")
	d = RichDocument.new()
	_type(d, "a **bold** b *it* c `code` d ~~gone~~ e")
	eq(d.blocks[0].text, "a bold b it c code d gone e", "inline markers consumed")
	eq(d.get_markdown(), "a **bold** b *it* c `code` d ~~gone~~ e", "inline autoformat result")
	d = RichDocument.new()
	_type(d, "see [[Some Note]] and [site](https://x.org) ok")
	eq(d.blocks[0].text, "see Some Note and site ok", "links autoformatted")
	eq(d.get_markdown(), "see [[Some Note]] and [site](https://x.org) ok", "link markdown")
	d = RichDocument.new()
	_type(d, "2 * 3 * 4 and a_b_c")
	eq(d.blocks[0].text, "2 * 3 * 4 and a_b_c", "loose stars / intraword underscores untouched")
	# enter on "```lang"
	d = RichDocument.new()
	_type(d, "~~~py")
	d.enter()
	eq(d.blocks[0].type, RichBlock.CODE, "fence + enter -> code block")
	eq(d.blocks[0].info, "py", "language kept")


func _copy_paste() -> void:
	var d := doc_of("# Title\n\nSome **bold** text\n\n- a\n- b\n")
	d.select(Vector2i(1, 5), Vector2i(1, 14))
	eq(d.selection_markdown(), "**bold** text", "inline copy is Markdown")
	d.select(Vector2i(0, 0), Vector2i(3, 1))
	eq(d.selection_markdown(), "# Title\n\nSome **bold** text\n\n- a\n- b", "block copy is Markdown")
	eq(d.selected_text(), "Title\nSome bold text\na\nb", "plain text of the selection")
	# paste inline
	var p := doc_of("Hello world\n")
	p.set_caret(Vector2i(0, 6))
	p.paste_markdown("*big* ")
	eq(p.get_markdown(), "Hello *big* world\n", "inline paste parses Markdown")
	# paste blocks in the middle of a paragraph
	p.set_caret(Vector2i(0, 5))
	p.paste_markdown("\n\n## Head\n\n- x\n- y")
	eq(p.get_markdown(), "Hello\n\n## Head\n\n- x\n- y *big* world\n", "block paste splits and merges")
	p.undo()
	eq(p.get_markdown(), "Hello *big* world\n", "paste undone in one step")
	# paste into a code block stays verbatim
	var c := doc_of("```\nx\n```\n")
	c.set_caret(Vector2i(0, 1))
	c.paste_markdown("\n# not a heading\n**raw**")
	eq(c.blocks.size(), 1, "paste into code keeps one block")
	eq(c.blocks[0].text, "x\n# not a heading\n**raw**", "verbatim paste")
	# paste over a selection across blocks
	var s := doc_of("one\n\ntwo\n\nthree\n")
	s.select(Vector2i(0, 1), Vector2i(2, 2))
	s.paste_markdown("X")
	eq(s.get_markdown(), "oXree\n", "paste replaces a multi-block selection")
	# tables and raw blocks survive edits elsewhere; a table cell is edited in place (wave 12: only that table is
	# rewritten), a raw block as text
	var t := doc_of("| a | b |\n|---|---|\n| 1 | 2 |\n\ntext\n\n<div>\nhtml\n</div>\n")
	t.set_caret(Vector2i(1, 4))
	t.insert_text("!")
	eq(t.get_markdown(), "| a | b |\n|---|---|\n| 1 | 2 |\n\ntext!\n\n<div>\nhtml\n</div>\n", "table + raw blocks untouched")
	t.set_caret(Vector2i(0, t.blocks[0].length()))
	t.insert_text("3")
	eq(t.get_markdown(), "| a | b |\n| --- | --- |\n| 1 | 23 |\n\ntext!\n\n<div>\nhtml\n</div>\n", "table cell edited in place")
	t.set_caret(Vector2i(2, 10))
	t.insert_text("x")
	eq(t.get_markdown(), "| a | b |\n| --- | --- |\n| 1 | 23 |\n\ntext!\n\n<div>\nhtmlx\n</div>\n", "raw block edited as text")


func _serialize_edits() -> void:
	# literal Markdown characters typed in rich mode are escaped, so they stay literal
	var d := RichDocument.new()
	d.insert_text("# not a heading", "")
	eq(d.get_markdown(), "\\# not a heading", "leading # escaped")
	check(same_model(d, doc_of(d.get_markdown())), "escaped text parses back")
	for txt: String in ["*stars* and _under_ and `tick`", "- dash", "1. number", "> quote", "[text](url) and [[wiki]]", "a <b>tag</b>", "back\\*slash", "~~tilde~~", "---", "[ ] box", "+ plus", "line\n# two\n- three\n===", "100. Jahre", "**"]:
		var e := RichDocument.new()
		e.insert_text(txt, "")
		var md := e.get_markdown()
		var back := doc_of(md)
		check(back.blocks.size() == 1 and back.blocks[0].type == RichBlock.P and back.blocks[0].text == txt and same_model(e, back), "literal text survives: %s -> %s -> %s" % [txt, md, describe(back)])
	# list item text that looks like a task
	var l := doc_of("- item\n")
	l.set_caret(Vector2i(0, 0))
	l.insert_text("[x] ", "")
	check(same_model(l, doc_of(l.get_markdown())), "bullet text starting with [x] stays a bullet")
	# editing one block leaves the formatting quirks of the others alone
	var q := doc_of("Title\n=====\n\n* star item\n* __bold__ item\n\n_text_\n")
	q.set_caret(Vector2i(3, 4))
	eq(q.blocks.size(), 4, "four blocks")
	q.insert_text("!")
	eq(q.get_markdown(), "Title\n=====\n\n* star item\n* __bold__ item\n\n*text!*\n", "only the edited block is canonicalised")
	# trailing newline handling for new documents
	var n := RichDocument.new()
	n.insert_text("abc")
	n.enter()
	n.insert_text("def")
	eq(n.get_markdown(), "abc\n\ndef", "new document")
	# big document: parse + serialize speed
	var big := PackedStringArray()
	for i in 2500:
		big.append("## Section %d\n\nParagraph %d with **bold**, *italic*, `code` and a [[Link %d]] plus some more words to wrap.\n\n- item one\n- item two\n" % [i, i, i])
	var src := "\n".join(big)
	var t0 := Time.get_ticks_msec()
	var bd := doc_of(src)
	var t1 := Time.get_ticks_msec()
	eq(bd.get_markdown(), src, "big document identical")
	bd.set_caret(Vector2i(5000, 3))
	var t2 := Time.get_ticks_msec()
	bd.insert_text("x")
	var md := bd.get_markdown()
	var t3 := Time.get_ticks_msec()
	check(md.length() == src.length() + 1, "big document: one character more after the edit")
	print("richtext perf: parse %d blocks in %d ms, edit+serialize in %d ms" % [bd.blocks.size(), t1 - t0, t3 - t2])
	check(t1 - t0 < 3000, "parse of a 17k line document stays under 3 s (was %d ms)" % (t1 - t0))
	check(t3 - t2 < 500, "edit + serialize stays under 0.5 s (was %d ms)" % (t3 - t2))


func _key(ed: Control, keycode: Key, unicode: int = 0, cmd: bool = false, shift: bool = false, alt: bool = false) -> void:
	var e := InputEventKey.new()
	e.keycode = keycode
	e.unicode = unicode
	e.pressed = true
	e.meta_pressed = cmd
	e.shift_pressed = shift
	e.alt_pressed = alt
	ed.call("_gui_input", e)


func _editor_controls() -> void:
	var holder := Control.new()
	holder.size = Vector2(900, 600)
	get_tree().root.add_child(holder)
	# ---- RichEditor control
	var ed := RichEditor.new()
	ed.size = Vector2(800, 400)
	holder.add_child(ed)
	var changes := [0]
	ed.text_changed.connect(func() -> void: changes[0] += 1)
	var src := "# Title\n\nFirst paragraph with enough text to wrap around when the editor is narrow, so that there are several lines to move through.\n\n- [ ] task\n- item\n\nLast\n"
	ed.set_markdown(src)
	await get_tree().process_frame
	await get_tree().process_frame
	eq(ed.get_markdown(), src, "editor returns the loaded text")
	eq(changes[0], 0, "loading does not emit text_changed")
	check(ed.get_content_height() > 100.0, "layout has a height")
	ed.grab_focus()
	# typing through key events
	ed.document.set_caret(Vector2i(4, 4))
	for ch in "!?":
		_key(ed, KEY_NONE, ch.unicode_at(0))
	eq(ed.document.blocks[4].text, "Last!?", "typed through key events")
	check(changes[0] > 0, "text_changed emitted")
	_key(ed, KEY_Z, 0, true)
	eq(ed.document.blocks[4].text, "Last", "Cmd+Z")
	_key(ed, KEY_Z, 0, true, true)
	eq(ed.document.blocks[4].text, "Last!?", "Shift+Cmd+Z")
	# navigation
	_key(ed, KEY_UP, 0, true)
	eq(ed.document.caret, Vector2i(0, 0), "Cmd+Up -> document start")
	_key(ed, KEY_RIGHT)
	_key(ed, KEY_RIGHT, 0, false, true)
	eq(ed.document.selected_text(), "i", "Shift+Right selects")
	_key(ed, KEY_RIGHT, 0, true)
	eq(ed.document.caret, Vector2i(0, 5), "Cmd+Right -> line end")
	_key(ed, KEY_DOWN)
	eq(ed.document.caret.x, 1, "Down moves into the next block")
	var first_line := ed.document.caret
	_key(ed, KEY_DOWN)
	check(ed.document.caret.x == 1 and ed.document.caret.y > first_line.y, "Down moves to the next wrapped line (%s -> %s)" % [first_line, ed.document.caret])
	_key(ed, KEY_LEFT, 0, true)
	var ls := ed.document.caret.y
	check(ls > 0, "Cmd+Left -> start of the wrapped line")
	_key(ed, KEY_RIGHT, 0, false, false, true)
	check(ed.document.caret.y > ls, "Alt+Right jumps a word")
	_key(ed, KEY_UP)
	_key(ed, KEY_UP)
	eq(ed.document.caret.x, 0, "Up returns to the heading")
	_key(ed, KEY_A, 0, true)
	eq(ed.document.sel_end(), ed.document.doc_end(), "Cmd+A selects everything")
	_key(ed, KEY_DOWN, 0, true)
	eq(ed.document.caret, ed.document.doc_end(), "Cmd+Down -> end")
	# formatting shortcut + state
	ed.document.select(Vector2i(4, 0), Vector2i(4, 4))
	_key(ed, KEY_B, 0, true)
	check(ed.get_format_state()["bold"], "Cmd+B makes the selection bold")
	check(ed.get_markdown().ends_with("**Last**!?\n"), "bold serialised: " + ed.get_markdown().right(14))
	# enter / tab in lists
	ed.document.set_caret(Vector2i(3, 4))
	_key(ed, KEY_ENTER)
	_key(ed, KEY_NONE, "x".unicode_at(0))
	_key(ed, KEY_TAB)
	eq(ed.document.blocks[4].level, 1, "Tab indents the list item")
	_key(ed, KEY_TAB, 0, false, true)
	eq(ed.document.blocks[4].level, 0, "Shift+Tab outdents")
	# autoformat through key events
	_key(ed, KEY_ENTER)
	_key(ed, KEY_ENTER)
	for ch in "## Neu":
		_key(ed, KEY_NONE, ch.unicode_at(0))
	eq(ed.document.blocks[5].type, RichBlock.H, "typed '## ' becomes a heading")
	# mouse: click positions the caret, double click selects a word, checkbox toggles
	var rect: Rect2 = ed.call("_caret_rect", Vector2i(1, 8))
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = rect.position + Vector2(1, rect.size.y * 0.5)
	ed.call("_gui_input", click)
	eq(ed.document.caret, Vector2i(1, 8), "click places the caret")
	click.pressed = false
	ed.call("_gui_input", click)
	click.pressed = true
	ed.call("_gui_input", click)
	eq(ed.document.selected_text(), "paragraph", "double click selects the word")
	click.pressed = false
	ed.call("_gui_input", click)
	var task_y: float = (ed.call("_caret_rect", Vector2i(2, 0)) as Rect2).get_center().y
	var task_x: float = (ed.call("_caret_rect", Vector2i(2, 0)) as Rect2).position.x - UI.s(14)
	await get_tree().create_timer(0.5).timeout
	click.pressed = true
	click.position = Vector2(task_x, task_y)
	ed.call("_gui_input", click)
	eq(ed.document.blocks[2].checked, true, "click on the checkbox toggles the task")
	click.pressed = false
	ed.call("_gui_input", click)
	# Cmd+click on a link
	ed.set_markdown("Go to [[The Tavern]] or [web](https://example.com) now\n")
	await get_tree().process_frame
	var got := [""]
	ed.link_clicked.connect(func(meta: String) -> void: got[0] = meta)
	var a: Rect2 = ed.call("_caret_rect", Vector2i(0, 9))
	click.pressed = true
	click.meta_pressed = true
	click.position = a.position + Vector2(2, a.size.y * 0.5)
	ed.call("_gui_input", click)
	eq(got[0], "note:The Tavern", "Cmd+click on a wiki link")
	var w: Rect2 = ed.call("_caret_rect", Vector2i(0, 21))
	click.position = w.position + Vector2(2, w.size.y * 0.5)
	ed.call("_gui_input", click)
	eq(got[0], "https://example.com", "Cmd+click on a web link")
	click.meta_pressed = false
	click.pressed = false
	ed.call("_gui_input", click)
	# big document: lazy layout, scrolling keeps the caret visible
	var big := PackedStringArray()
	for i in 700:
		big.append("## Section %d\n\nParagraph %d with **bold** and *italic* text and a [[Link %d]].\n\n- item one\n- item two\n" % [i, i, i])
	var t0 := Time.get_ticks_msec()
	ed.set_markdown("\n".join(big))
	var t1 := Time.get_ticks_msec()
	check(t1 - t0 < 1500, "loading a 4,900 line note into the editor is fast (%d ms)" % (t1 - t0))
	for i in 5:
		await get_tree().process_frame
	_key(ed, KEY_DOWN, 0, true)
	var scroll: float = ed.get("_scroll")
	check(scroll > 1000.0, "Cmd+Down scrolls to the end (scroll = %.0f)" % scroll)
	t0 = Time.get_ticks_msec()
	for ch in "typing at the end":
		_key(ed, KEY_NONE, ch.unicode_at(0))
	t1 = Time.get_ticks_msec()
	check(t1 - t0 < 400, "17 keystrokes in a big document are fast (%d ms)" % (t1 - t0))
	check(ed.get_markdown().ends_with("typing at the end\n"), "typed at the end of the big document")
	print("richtext perf: 17 keystrokes in %d ms" % (t1 - t0))
	ed.queue_free()

	# ---- MarkdownEditor
	var md := MarkdownEditor.new()
	md.size = Vector2(800, 400)
	holder.add_child(md)
	eq(md.get_view(), "rich", "rich text is the default view")
	var emitted: Array = []
	md.text_changed.connect(func(t: String) -> void: emitted.append(t))
	var note := "# Note\n\nBody with **bold**\n\n| a |\n|---|\n"
	md.text = note
	eq(md.text, note, "text property round trip")
	md.set_mode("split")
	eq(md.get_mode(), "split", "legacy layout mode is stored")
	eq(md.get_view(), "rich", "layout mode does not leave the rich view")
	md.set_view("markdown")
	eq(md.text, note, "switching to Markdown keeps the text")
	eq((md.get("_edit") as CodeEdit).text, note, "source editor shows the Markdown")
	check((md.get("_split") as Control).visible and not md.get_rich_editor().visible, "Markdown view visible")
	(md.get("_edit") as CodeEdit).text = note + "\nmore\n"
	(md.get("_edit") as CodeEdit).text_changed.emit()
	md.set_view("rich")
	eq(md.text, note + "\nmore\n", "switching back carries the edit")
	eq(md.get_rich_editor().document.blocks.size(), 4, "rich view parsed the new text")
	md.flush()
	eq(emitted, [note + "\nmore\n"], "flush emits text_changed once")
	# editing in the rich view
	var rich := md.get_rich_editor()
	rich.document.set_caret(Vector2i(0, 4))
	rich.grab_focus()
	_key(rich, KEY_NONE, "s".unicode_at(0))
	eq(md.text, "# Notes\n\nBody with **bold**\n\n| a |\n|---|\n\nmore\n", "rich edit visible through text")
	# a host writing back the last emitted text while typing must not reset the editor
	md.text = note + "\nmore\n"
	check(md.text.begins_with("# Notes"), "stale write-back is ignored while editing")
	md.flush()
	eq(emitted.size(), 2, "second change emitted")
	md.text = "fresh"
	eq(md.text, "fresh", "a different text is applied")
	md.load_text("# Loaded\n")
	eq(md.text, "# Loaded\n", "load_text")
	md.flush()
	eq(emitted.size(), 2, "load_text emits nothing")
	# toolbar
	var buttons: Dictionary = md.get("_format_buttons")
	rich.document.select(Vector2i(0, 0), Vector2i(0, 6))
	(buttons["bold"] as Button).pressed.emit()
	eq(md.text, "# **Loaded**\n", "toolbar bold")
	await get_tree().process_frame
	check((buttons["bold"] as Button).button_pressed, "bold button reflects the state")
	check((buttons["h1"] as Button).button_pressed, "H1 button reflects the state")
	(buttons["h2"] as Button).pressed.emit()
	eq(md.text, "## **Loaded**\n", "toolbar H2")
	(buttons["bullet"] as Button).pressed.emit()
	eq(md.text, "- **Loaded**\n", "toolbar bullet list")
	# the switch remembers the view
	(md.get("_view_buttons")["markdown"] as Button).pressed.emit()
	eq(md.get_view(), "markdown", "switch to Markdown")
	eq(str(App.get_setting("md_editor_mode", "")), "markdown", "view remembered in the settings")
	var md2 := MarkdownEditor.new()
	eq(md2.get_view(), "markdown", "new editors start in the remembered view")
	md2.text = "abc"
	eq(md2.text, "abc", "text in Markdown view")
	holder.add_child(md2)
	(md.get("_view_buttons")["rich"] as Button).pressed.emit()
	eq(md2.get_view(), "rich", "other editors follow the switch")
	check((md.get("_view_buttons")["rich"] as Button).button_pressed and not (md.get("_view_buttons")["markdown"] as Button).button_pressed, "view switch shows exactly one active button")
	check((md2.get("_view_buttons")["rich"] as Button).button_pressed and not (md2.get("_view_buttons")["markdown"] as Button).button_pressed, "view switch of the other editor follows")
	eq(md2.text, "abc", "and keep their text")
	md.set_editable(false)
	check(not rich.editable and not (md.get("_edit") as CodeEdit).editable, "set_editable(false)")
	md.set_editable(true)
	# German translations exist for every string of the module
	var keys := PackedStringArray()
	for path in ["res://ui/markdown_editor.gd", "res://ui/richtext/rich_editor.gd"]:
		var code := FileAccess.get_file_as_string(path)
		var rx := RegEx.new()
		rx.compile("\\btr\\(\"((?:[^\"\\\\]|\\\\.)*)\"\\)")
		for m in rx.search_all(code):
			keys.append(m.get_string(1))
	var de: Dictionary = (load("res://ui/i18n_de.gd") as GDScript).get_script_constant_map()["DATA"]
	for k in keys:
		check(de.has(k), "German translation for: " + k)
	holder.queue_free()
	await get_tree().process_frame
