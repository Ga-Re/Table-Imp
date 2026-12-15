extends Node
## Wave 12 (N10): real TABLE blocks in the rich editor — model, GFM round trips, typing, navigation, structural ops +
## undo, escaping, TSV paste, renderers (Markdown.to_bbcode, MdHtml, NotionMd), old notes unchanged, the editor control.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/table_test.gd

var failures := 0
var checks := 0

const SEP := RichBlock.CELL_SEP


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


func cell(d: RichDocument, bi: int, c: int, r: int) -> String:
	var rg := d.table_cell_range(bi, c, r)
	return d.blocks[bi].text.substr(rg.x, rg.y - rg.x)


func at_cell(d: RichDocument, bi: int, c: int, r: int, end := true) -> Vector2i:
	var rg := d.table_cell_range(bi, c, r)
	return Vector2i(bi, rg.y if end else rg.x)


## Old-format notes (written before wave 12): must open and save byte-identically.
const OLD_NOTES := [
	"| A | B |\n| --- | :-: |\n| 1 | 2 |\n| **x** | [[y]] |\n\nafter table\n",
	"# Loot\n\nName | Value\n---|---:\nSword | 15 gp\nShield|10 gp\n\nEnd.\n",
	"|a|b|\n|-|-|\n|`x|y`|z \\| w|\n",
	"| Left | Center | Right |\n|:-----|:------:|------:|\n| l | c | r |\n|   spaced   |  c2  |r2|\n\n- list after\n",
	"Intro\n\n| H1 | H2 |\n|----|----|\n| a<br>b | [link](https://x.y) |\n| ![pic](a.png) | <span>raw</span> |\n",
	"| only header |\n| --- |\n",
	"| x | y |\n| --- | --- |\n| 1 | 2 | 3 |\n| 4 |\n",
	"> quote with table\n> | a | b |\n> |---|---|\n\ntext\n",
	"| [[Note\\|Alias]] | `a | b` |\n| --- | --- |\n| ~~s~~ | *i* |\n",
	"| [[Note|Alias]] | x |\n| --- | --- |\n",
	# table-fix: code spans ending in a backslash; blocks directly after a table (no blank line)
	"| Path | Use |\n| --- | --- |\n| `C:\\` | drive |\n| `\\\\srv\\share` | net |\n\nafter\n",
	"| A | B |\n| --- | --- |\n| 1 | 2 |\n## Next\n- item\n",
	"| A | B |\n|---|---|\n| 1 | 2 |\nplain line after\n",
	"| A | B |\n|---|---|\n| 1 | 2 |\n> quote\n\n---\n\nend\n",
]


func run() -> void:
	_model()
	_old_notes()
	_serialize()
	_typing()
	_navigation()
	_structure()
	_selection()
	_paste()
	_markdown_mode()
	_mapping()
	_renderers()
	_review_fixes()
	await _editor()
	print("table: %d checks, %d failures" % [checks, failures])


# ---------------------------------------------------------------- A model
func _model() -> void:
	var d := doc_of("| A | B |\n| --- | :-: |\n| 1 | **2** |\n| x \\| y | `p|q` |\n")
	var b := d.blocks[0]
	eq(b.type, RichBlock.TABLE, "a GFM table is a TABLE block")
	eq(b.cols, 2, "columns")
	eq(b.row_count(), 3, "rows (header + 2)")
	eq(b.aligns, PackedInt32Array([RichTable.NONE, RichTable.CENTER]), "alignments (none / center)")
	eq(b.text, "A" + SEP + "B" + SEP + "1" + SEP + "2" + SEP + "x | y" + SEP + "p|q", "cell texts joined by the separator")
	eq(cell(d, 0, 1, 1), "2", "cell (1,1)")
	var r := d.table_cell_range(0, 1, 1)
	eq(b.st[r.x], RichBlock.BOLD, "bold inside a cell")
	eq(cell(d, 0, 0, 2), "x | y", "escaped pipe is a pipe in the cell")
	r = d.table_cell_range(0, 1, 2)
	eq(b.st[r.x], RichBlock.CODE_SPAN, "pipe inside a code span stays in the cell")
	eq(b.cell_at(r.x), 5, "cell_at")
	eq(d.format_state()["block"], "table", "format_state block name")
	# separators never carry style / link bits
	var seps_plain := true
	for k in b.length():
		if b.text[k] == SEP and (b.st[k] != 0 or b.lk[k] != 0):
			seps_plain = false
	check(seps_plain, "separators carry no style")


# ---------------------------------------------------------------- B old notes unchanged
func _old_notes() -> void:
	for md: String in OLD_NOTES:
		var d := doc_of(md)
		eq(d.get_markdown(), md, "old note opens unchanged")
		eq(RichMarkdown.serialize(d.blocks, d.links, d.indent_unit) + d.trailing, md, "source-preserving serialize")
		# an edit somewhere else keeps every table byte-identical
		var last := d.blocks.size() - 1
		var lb := d.blocks[last]
		if lb.type == RichBlock.P:
			d.set_caret(Vector2i(last, lb.length()))
			d.insert_text("!")
			eq(d.get_markdown(), md.substr(0, md.length() - 1) + "!\n" if md.ends_with("\n") else md + "!", "edit elsewhere keeps the table bytes")
		# canonical form parses back to the same model and is a fixed point
		var canon := d.get_canonical_markdown()
		var d2 := doc_of(canon)
		var same := d.blocks.size() == d2.blocks.size()
		if same:
			for i in d.blocks.size():
				same = same and d.blocks[i].same_as(d2.blocks[i])
		check(same, "canonical form keeps the model:\n%s\n--- canonical:\n%s" % [md, canon])
		eq(d2.get_canonical_markdown(), canon, "canonical form is a fixed point")
	var q := doc_of(OLD_NOTES[7])
	eq(q.blocks[0].type, RichBlock.RAW, "a table inside a quote stays a verbatim block")
	# notes with no table at all are untouched by the new parser
	var plain := "# Title\n\nText | with a pipe\n\n- a | b\n"
	eq(doc_of(plain).get_markdown(), plain, "pipes outside tables untouched")
	check(doc_of(plain).blocks[1].type == RichBlock.P, "a pipe in a paragraph is no table")


# ---------------------------------------------------------------- C serialization / escaping
func _serialize() -> void:
	var src := "Before\n\n| A | B |\n|---|---:|\n| 1 | 2 |\n\nAfter\n"
	var d := doc_of(src)
	d.set_caret(at_cell(d, 1, 0, 1))
	d.insert_text("x|y")
	eq(d.get_markdown(), "Before\n\n| A | B |\n| --- | ---: |\n| 1x\\|y | 2 |\n\nAfter\n", "only the edited table is rewritten; typed pipe escaped; alignment kept")
	# <br> for a line break, code span pipe escaped, wiki alias pipe escaped, no block escapes at a cell start
	var e := doc_of("| a | b | c |\n| --- | --- | --- |\n| x | y | z |\n")
	e.set_caret(at_cell(e, 0, 0, 1))
	e.line_break()
	e.insert_text("2nd")
	e.set_caret(at_cell(e, 0, 1, 1, false))
	e.insert_text("- ")
	e.set_caret(at_cell(e, 0, 2, 1, false))
	e.insert_text("# ")
	var md := e.get_markdown()
	eq(md, "| a | b | c |\n| --- | --- | --- |\n| x<br>2nd | - y | # z |\n", "<br> + no block escapes in cells")
	var back := doc_of(md)
	eq(cell(back, 0, 0, 1), "x\n2nd", "<br> reads back as a line break")
	eq(cell(back, 0, 1, 1), "- y", "dash at a cell start reads back")
	var w := doc_of("| [[Note\\|Alias]] | `a | b` |\n| --- | --- |\n")
	w.set_caret(at_cell(w, 0, 1, 0))
	w.insert_text(" ")
	w.set_caret(at_cell(w, 0, 0, 0))
	w.insert_text("!")
	var wmd := w.get_markdown()
	eq(wmd, "| [[Note\\|Alias]]! | `a \\| b`  |\n| --- | --- |\n", "wiki alias + code span pipes escaped (typed trailing space kept): " + wmd)
	var w2 := doc_of(wmd)
	eq(w2.blocks[0].cols, 2, "escaped table reads back with 2 columns")
	eq(cell(w2, 0, 1, 0), "a | b", "code span with pipe reads back")
	eq(str(w2.links[w2.blocks[0].lk[0]]["href"]), "Note", "wiki alias reads back")
	# a new table at the end of a document gets a paragraph after it
	var n := doc_of("Text\n")
	n.set_caret(Vector2i(0, 4))
	n.insert_table(3, 2, ["Column", "Column", "Column"])
	eq(n.blocks.size(), 3, "insert_table: paragraph + table + empty paragraph")
	eq(n.blocks[1].type, RichBlock.TABLE, "inserted block is a table")
	eq(n.blocks[1].row_count(), 3, "3 rows (header + 2)")
	eq(n.selected_text(), "Column", "first header cell's text selected")
	eq(n.get_markdown(), "Text\n\n| Column | Column | Column |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |\n", "inserted table Markdown")
	n.undo()
	eq(n.get_markdown(), "Text\n", "insert_table is one undo step")


# ---------------------------------------------------------------- D typing formatted
func _typing() -> void:
	var d := doc_of("| A | B |\n| --- | --- |\n| 1 | 2 |\n")
	d.set_caret(at_cell(d, 0, 1, 1))
	for ch in " **bold**":
		d.insert_text(ch)
		d.autoformat(ch)
	var r := d.table_cell_range(0, 1, 1)
	eq(cell(d, 0, 1, 1), "2 bold", "autoformat inside a cell removes the markers")
	eq(d.blocks[0].st[r.x + 2], RichBlock.BOLD, "bold while typing")
	eq(d.get_markdown(), "| A | B |\n| --- | --- |\n| 1 | 2 **bold** |\n", "bold cell serialised")
	d.toggle_style(RichBlock.ITALIC)
	for ch in "it":
		d.insert_text(ch)
	r = d.table_cell_range(0, 1, 1)
	eq(d.blocks[0].st[r.y - 1] & RichBlock.ITALIC, RichBlock.ITALIC, "typing style inside a cell")
	for ch in " [l](u)":
		d.insert_text(ch)
		d.autoformat(ch)
	check(d.get_markdown().contains("[l](u)"), "link autoformat in a cell: " + d.get_markdown())
	# a typing burst is one undo step
	var t := doc_of("| A |\n| --- |\n| 1 |\n")
	t.set_caret(at_cell(t, 0, 0, 1))
	for ch in "hello":
		t.insert_text(ch)
	t.undo()
	eq(cell(t, 0, 0, 1), "1", "typing burst = one undo step")
	t.redo()
	eq(cell(t, 0, 0, 1), "1hello", "redo")
	# separators / tabs typed into a cell never become structure
	t.insert_text("a\tb" + SEP + "c", "")
	eq(t.blocks[0].cell_count(), 2, "tab / separator characters do not add cells")
	eq(cell(t, 0, 0, 1), "1helloa bc", "tab became a space")


# ---------------------------------------------------------------- E navigation
func _navigation() -> void:
	var d := doc_of("Para\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nAfter\n")
	d.set_caret(at_cell(d, 1, 0, 0))
	d.table_tab(1)
	eq(d.table_cell(d.caret), Vector2i(1, 0), "Tab -> next cell")
	eq(d.selected_text(), "B", "Tab selects the next cell's text")
	d.table_tab(1)
	eq(d.table_cell(d.caret), Vector2i(0, 1), "Tab wraps to the next row")
	d.table_tab(-1)
	eq(d.table_cell(d.caret), Vector2i(1, 0), "Shift+Tab -> previous cell")
	d.set_caret(at_cell(d, 1, 1, 1))
	var before := d.get_markdown()
	d.table_tab(1)
	eq(d.blocks[1].row_count(), 3, "Tab in the last cell appends a row")
	eq(d.table_cell(d.caret), Vector2i(0, 2), "caret in the new row")
	d.undo()
	eq(d.get_markdown(), before, "appended row is one undo step")
	# Enter: next row same column; at the end a new row
	d.set_caret(at_cell(d, 1, 1, 0))
	d.enter()
	eq(d.table_cell(d.caret), Vector2i(1, 1), "Enter -> same column, next row")
	d.enter()
	eq(d.blocks[1].row_count(), 3, "Enter in the last row appends a row")
	eq(d.table_cell(d.caret), Vector2i(1, 2), "caret in the new row, same column")
	d.undo()
	# Backspace / Delete never eat structure
	d.set_caret(at_cell(d, 1, 1, 1, false))
	var md := d.get_markdown()
	d.backspace()
	eq(d.get_markdown(), md, "Backspace at a cell start does nothing")
	d.set_caret(at_cell(d, 1, 0, 1))
	d.delete_forward()
	eq(d.get_markdown(), md, "Delete at a cell end does nothing")
	d.set_caret(at_cell(d, 1, 0, 0, false))
	d.backspace(true)
	eq(d.get_markdown(), md, "Alt+Backspace at the first cell does nothing")
	d.set_caret(at_cell(d, 1, 1, 1))
	d.backspace(true)
	eq(cell(d, 1, 1, 1), "", "Alt+Backspace removes the word inside the cell only")
	eq(d.blocks[1].cell_count(), 4, "cells kept")
	# word moves stop at cell borders
	var w := doc_of("| one two | three |\n| --- | --- |\n")
	w.set_caret(Vector2i(0, 3))
	eq(w.next_word(Vector2i(0, 4)), Vector2i(0, 7), "next_word inside the cell")
	eq(w.next_word(Vector2i(0, 7)), Vector2i(0, 8), "next_word at the cell end crosses the border")
	eq(w.prev_word(Vector2i(0, 8)), Vector2i(0, 7), "prev_word at a cell start crosses the border")
	eq(w.next_pos(Vector2i(0, 7)), Vector2i(0, 8), "Right from a cell end -> next cell start")
	# Backspace in the paragraph after a table: never merges into it
	var a := doc_of("| A |\n| --- |\n\nText\n")
	a.set_caret(Vector2i(1, 0))
	a.backspace()
	eq(a.get_markdown(), "| A |\n| --- |\n\nText\n", "Backspace after a table keeps both")
	eq(a.caret, Vector2i(0, 1), "caret moved into the last cell")
	var e := doc_of("| A |\n| --- |\n\n\n")
	e.blocks.append(RichBlock.make(RichBlock.P))
	e.set_caret(Vector2i(1, 0))
	e.backspace()
	eq(e.blocks.size(), 1, "Backspace in an empty paragraph after a table removes it")
	var f := doc_of("Text\n\n| A |\n| --- |\n")
	f.set_caret(Vector2i(0, 4))
	f.delete_forward()
	eq(f.get_markdown(), "Text\n\n| A |\n| --- |\n", "Delete before a table does not merge")
	# Shift+Enter = <br>, Cmd+Enter = paragraph after the table
	var g := doc_of("| A |\n| --- |\n")
	g.set_caret(Vector2i(0, 1))
	g.line_break()
	eq(g.blocks[0].text, "A\n", "Shift+Enter inserts a line break in the cell")
	g.add_paragraph_after(0)
	eq(g.caret, Vector2i(1, 0), "Cmd+Enter -> paragraph after the table")


# ---------------------------------------------------------------- F structural operations + undo
func _structure() -> void:
	var src := "| A | B |\n| :-- | --- |\n| 1 | 2 |\n| 3 | 4 |\n"
	var d := doc_of(src)
	d.set_caret(at_cell(d, 0, 0, 1))
	d.table_insert_row(false)
	eq(d.blocks[0].row_count(), 4, "insert row above")
	eq(cell(d, 0, 0, 2), "1", "old row moved down")
	eq(d.table_cell(d.caret), Vector2i(0, 1), "caret in the new row")
	d.undo()
	eq(d.get_markdown(), src, "insert row undone in one step")
	d.set_caret(at_cell(d, 0, 0, 1))
	d.table_insert_row(true)
	eq(cell(d, 0, 0, 2), "", "insert row below")
	d.undo()
	d.set_caret(at_cell(d, 0, 0, 1))
	d.table_insert_col(true)
	eq(d.blocks[0].cols, 3, "insert column right")
	eq(d.get_markdown(), "| A |  | B |\n| :--- | --- | --- |\n| 1 |  | 2 |\n| 3 |  | 4 |\n", "column inserted, alignment kept")
	d.undo()
	d.set_caret(at_cell(d, 0, 1, 1))
	d.table_insert_col(false)
	eq(cell(d, 0, 1, 0), "", "insert column left")
	eq(cell(d, 0, 2, 0), "B", "old column moved right")
	d.undo()
	eq(d.get_markdown(), src, "column insert undone")
	d.set_caret(at_cell(d, 0, 0, 1))
	check(d.table_delete_rows(), "delete row")
	eq(d.get_markdown(), "| A | B |\n| :--- | --- |\n| 3 | 4 |\n", "row deleted")
	d.undo()
	d.set_caret(at_cell(d, 0, 0, 1))
	check(d.table_delete_cols(), "delete column")
	eq(d.get_markdown(), "| B |\n| --- |\n| 2 |\n| 4 |\n", "column deleted")
	check(not d.table_delete_cols(), "the last column is never deleted")
	d.undo()
	d.set_caret(at_cell(d, 0, 1, 2))
	d.table_set_align(RichTable.RIGHT)
	eq(d.get_markdown(), "| A | B |\n| :--- | ---: |\n| 1 | 2 |\n| 3 | 4 |\n", "align right")
	eq(d.table_align(), RichTable.RIGHT, "table_align")
	d.table_set_align(RichTable.CENTER)
	check(d.get_markdown().contains(":---:"), "align center")
	d.undo()
	d.undo()
	eq(d.get_markdown(), src, "alignment undone step by step")
	# deleting the header row: the next row becomes the header
	d.set_caret(at_cell(d, 0, 1, 0))
	d.table_delete_rows()
	eq(cell(d, 0, 0, 0), "1", "next row became the header")
	d.undo()
	# selected rows / columns
	d.select(at_cell(d, 0, 0, 1, false), at_cell(d, 0, 0, 2))
	check(d.table_delete_rows(), "delete the selected rows")
	eq(d.blocks[0].row_count(), 1, "two rows deleted at once")
	check(not d.table_delete_rows(), "the last row is never deleted")
	d.undo()
	eq(d.get_markdown(), src, "multi-row delete = one undo step")
	# delete table
	var t := doc_of("Before\n\n" + src + "\nAfter\n")
	t.table_delete(1)
	eq(t.get_markdown(), "Before\n\nAfter\n", "delete table")
	t.undo()
	eq(t.get_markdown(), "Before\n\n" + src + "\nAfter\n", "delete table undone")
	# a table is never converted into another block type
	t.set_caret(at_cell(t, 1, 0, 1))
	t.set_block(RichBlock.H, 1)
	eq(t.blocks[1].type, RichBlock.TABLE, "heading on a table: no-op")
	t.select(Vector2i(0, 2), at_cell(t, 1, 0, 1))
	t.set_block(RichBlock.QUOTE)
	eq(t.blocks[1].type, RichBlock.TABLE, "quote over a table: table kept")


# ---------------------------------------------------------------- G selection across cells
func _selection() -> void:
	var src := "| A | B | C |\n| --- | --- | --- |\n| 1 | 2 | 3 |\n| 4 | 5 | 6 |\n"
	var d := doc_of(src)
	d.select(at_cell(d, 0, 1, 1, false), at_cell(d, 0, 2, 2))
	eq(d.table_selection(), Rect2i(1, 1, 2, 2), "selection over cells = rectangle")
	eq(d.selection_markdown(), "| 2 | 3 |\n| --- | --- |\n| 5 | 6 |", "copy = the sub-table")
	eq(d.selected_text(), "2\t3\n5\t6", "plain text of a cell selection = the rectangle as TSV")
	d.toggle_style(RichBlock.BOLD)
	eq(d.get_markdown(), "| A | B | C |\n| --- | --- | --- |\n| 1 | **2** | **3** |\n| 4 | **5** | **6** |\n", "Cmd+B on the rectangle")
	d.undo()
	d.select(at_cell(d, 0, 1, 1, false), at_cell(d, 0, 2, 2))
	d.delete_selection()
	eq(d.get_markdown(), "| A | B | C |\n| --- | --- | --- |\n| 1 |  |  |\n| 4 |  |  |\n", "Delete clears the rectangle, structure stays")
	eq(d.table_cell(d.caret), Vector2i(1, 1), "caret in the first cleared cell")
	d.undo()
	eq(d.get_markdown(), src, "clear undone in one step")
	d.select(at_cell(d, 0, 1, 1, false), at_cell(d, 0, 2, 2))
	d.insert_text("x")
	eq(cell(d, 0, 1, 1), "x", "typing over a cell selection clears it and types into the first cell")
	eq(cell(d, 0, 2, 2), "", "other cells cleared")
	# selection from a paragraph into a table and out of it
	var m := doc_of("Hello\n\n" + src + "\nWorld\n")
	m.select(Vector2i(0, 2), at_cell(m, 1, 0, 1))
	m.delete_selection()
	eq(m.get_markdown(), "He\n\n|  |  |  |\n| --- | --- | --- |\n|  | 2 | 3 |\n| 4 | 5 | 6 |\n\nWorld\n", "paragraph -> table: covered cells (row-major) cleared, nothing merged")
	var o := doc_of("Hello\n\n" + src + "\nWorld\n")
	o.select(at_cell(o, 1, 1, 2), Vector2i(2, 2))
	o.delete_selection()
	eq(o.get_markdown(), "Hello\n\n| A | B | C |\n| --- | --- | --- |\n| 1 | 2 | 3 |\n| 4 | 5 |  |\n\nrld\n", "table -> paragraph: rest of the cells cleared, paragraph kept")
	var all := doc_of("Hello\n\n" + src + "\nWorld\n")
	all.select(Vector2i(0, 0), Vector2i(2, 5))
	check(all.selection_markdown().contains("| A | B | C |"), "copy across blocks keeps the whole table")
	all.delete_selection()
	eq(all.get_markdown(), "", "deleting everything removes the table")


# ---------------------------------------------------------------- H paste
func _paste() -> void:
	var src := "| A | B |\n| --- | --- |\n| 1 | 2 |\n"
	var d := doc_of(src)
	d.set_caret(at_cell(d, 0, 1, 1))
	d.paste_markdown("x\ty\tz\np\tq\tr\n")
	eq(d.blocks[0].cols, 4, "TSV paste grows columns (3 values from column 2)")
	eq(d.blocks[0].row_count(), 3, "TSV paste grows rows")
	eq(cell(d, 0, 1, 1), "x", "TSV fills from the caret cell")
	eq(cell(d, 0, 3, 2), "r", "last TSV cell")
	eq(d.get_markdown(), "| A | B |  |  |\n| --- | --- | --- | --- |\n| 1 | x | y | z |\n|  | p | q | r |\n", "TSV paste Markdown")
	eq(cell(d, 0, 0, 1), "1", "cells left of the paste untouched")
	d.undo()
	eq(d.get_markdown(), src, "TSV paste = one undo step")
	# quoted spreadsheet cells
	var rows := RichTable.parse_tsv("\"a\tb\"\t\"say \"\"hi\"\"\"\nc\t\"multi\nline\"\n")
	eq(rows.size(), 2, "quoted TSV rows")
	eq((rows[0] as PackedStringArray)[0], "a\tb", "quoted tab")
	eq((rows[0] as PackedStringArray)[1], "say \"hi\"", "doubled quotes")
	eq((rows[1] as PackedStringArray)[1], "multi\nline", "quoted newline")
	# a GFM table pasted into a cell fills cells (header included)
	d.set_caret(at_cell(d, 0, 0, 0))
	d.paste_markdown("| p | q |\n| --- | --- |\n| **r** | s |\n")
	eq(cell(d, 0, 0, 0), "p", "Markdown table paste fills cells")
	eq(cell(d, 0, 0, 1), "r", "second pasted row")
	check(d.blocks[0].st[d.table_cell_range(0, 0, 1).x] & RichBlock.BOLD, "pasted cell keeps formatting")
	d.undo()
	# plain text with a newline -> <br>, inline Markdown parsed
	d.set_caret(at_cell(d, 0, 1, 1))
	d.paste_markdown("**b**\nnext")
	eq(cell(d, 0, 1, 1), "2b\nnext", "plain paste into a cell")
	eq(d.get_markdown(), "| A | B |\n| --- | --- |\n| 1 | 2**b**<br>next |\n", "pasted newline written as <br>")
	d.undo()
	eq(d.get_markdown(), src, "cell paste = one undo step")
	# a table pasted into a paragraph becomes a table block
	var p := doc_of("Text\n")
	p.set_caret(Vector2i(0, 4))
	p.paste_markdown("\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n")
	check(p.blocks.size() >= 2 and p.blocks[1].type == RichBlock.TABLE, "table pasted into a paragraph")
	eq(p.get_markdown(), "Text\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n", "pasted table Markdown")


# ---------------------------------------------------------------- I Edit as Markdown
func _markdown_mode() -> void:
	var src := "Before\n\n| A | B |\n|--|--|\n| 1 | 2 |\n\nAfter\n"
	var d := doc_of(src)
	d.table_to_markdown(1)
	eq(d.blocks[1].type, RichBlock.RAW, "Edit as Markdown -> verbatim block")
	eq(d.blocks[1].text, "| A | B |\n|--|--|\n| 1 | 2 |", "the untouched source is shown")
	eq(d.get_markdown(), src, "Markdown unchanged")
	d.set_caret(Vector2i(1, 21))
	d.insert_text("x")
	eq(d.blocks[1].text, "| A | B |\n|--|--|\n| 1x | 2 |", "edited as text")
	d.set_caret(Vector2i(2, 0))
	var md := d.get_markdown()
	var undo_before := d.can_undo()
	check(d.restore_table(1), "restore_table converts it back")
	eq(d.blocks[1].type, RichBlock.TABLE, "a table again")
	eq(d.get_markdown(), md, "restore keeps the Markdown byte-identical")
	eq(d.can_undo(), undo_before, "restore adds no undo step")
	d.undo()
	d.undo()
	eq(d.get_markdown(), src, "undo goes back through the Markdown edit and the switch")
	eq(d.blocks[1].type, RichBlock.TABLE, "undo of Edit as Markdown gives the table back")
	var broken := doc_of("| a |\n| - |\n")
	broken.table_to_markdown(0)
	broken.set_caret(Vector2i(0, 7))
	broken.insert_text("\n\nloose", "")
	check(not broken.restore_table(0), "a broken table stays Markdown")


# ---------------------------------------------------------------- J source mapping (rich <-> Markdown view)
func _mapping() -> void:
	var d := doc_of("Text\n\n| Alpha | **Beta** |\n| --- | --- |\n| one | two |\n")
	var p := Vector2i(1, d.table_cell_range(1, 1, 1).x + 2)
	var sp := d.source_pos(p)
	eq(sp.x, 4, "source line of a body cell")
	eq(d.get_markdown().split("\n")[sp.x].substr(sp.y - 2, 2), "tw", "source column inside the cell")
	eq(d.pos_from_source(sp.x, sp.y), p, "pos_from_source round trip")
	var h := Vector2i(1, d.table_cell_range(1, 1, 0).x + 3)
	var hs := d.source_pos(h)
	eq(hs.x, 2, "header line")
	eq(d.pos_from_source(hs.x, hs.y), h, "header cell with bold maps back")


# ---------------------------------------------------------------- K renderers / sync
func _renderers() -> void:
	var md := "| A | B |\n| --- | :-: |\n| x \\| y | `p|q` |\n| a<br>b | c |\n"
	var bb := Markdown.to_bbcode(md, {"images": "off"})
	check(bb.contains("[table=2]"), "to_bbcode: 2 columns (escaped pipe / code span do not split)")
	check(bb.contains("x | y"), "to_bbcode: escaped pipe shown as a pipe")
	check(bb.contains("p|q"), "to_bbcode: code span keeps its pipe")
	check(bb.contains("[center]"), "to_bbcode: centred column")
	var nb := Markdown.to_bbcode("Name | Value\n---|---\nSword | 15\n", {"images": "off"})
	check(nb.contains("[table=2]") and nb.contains("Sword"), "to_bbcode: table without outer pipes")
	eq(Markdown._cells("| a \\| b | `c|d` | e |"), ["a | b", "`c|d`", "e"], "Markdown._cells")
	eq(MdHtml._cells("| a \\| b | `c|d` | e |"), ["a | b", "`c|d`", "e"], "MdHtml._cells")
	var html := MdHtml.to_html(md.replace(":-:", ":--:"))
	check(html.contains("<td>x | y</td>"), "MdHtml: escaped pipe in one cell: " + html)
	check(html.count("<td>") == 4 and html.count("<th>") == 2, "MdHtml: 2 columns")
	var back := MdHtml.to_markdown(html)
	check(back.contains("x \\| y"), "MdHtml round trip escapes the pipe again: " + back)
	# Notion: table rows with escaped pipes / <br> survive the conversion both ways
	var nmd := "| A | B |\n| --- | --- |\n| x \\| y | a<br>b |"
	var to_n := NotionMd.to_notion(nmd)
	check(to_n.contains("x \\| y"), "to_notion keeps the escaped pipe: " + to_n)
	var from_n := NotionMd.from_notion(to_n)
	eq(from_n, nmd, "Notion round trip of a table row")
	var rd := doc_of(from_n + "\n")
	eq(rd.blocks[0].cols, 2, "the editor reads the synced table with 2 columns")
	eq(cell(rd, 0, 0, 1), "x | y", "synced escaped pipe")
	eq(cell(rd, 0, 1, 1), "a\nb", "synced <br>")


# ---------------------------------------------------------------- M review fixes (table-fix)
func _review_fixes() -> void:
	# 1. a code span that ends in a backslash closes; only `\|` is an escape inside a code span
	eq(RichTable.split_row("| `C:\\` | drive |"), PackedStringArray(["`C:\\`", "drive"]), "fix1: code span ending in \\ closes")
	eq(RichTable.split_row("| `a\\|b` | c |"), PackedStringArray(["`a|b`", "c"]), "fix1: \\| inside a code span stays in the cell")
	eq(RichTable.split_row("| `a\\\\|b` | c |"), PackedStringArray(["`a\\|b`", "c"]), "fix1: \\\\| inside a code span: the pipe is escaped")
	eq(RichTable.split_row("| \\` | x |"), PackedStringArray(["\\`", "x"]), "fix1: an escaped backtick outside a span opens nothing")
	var p1 := "| Path | Use |\n| --- | --- |\n| `C:\\` | drive |\n"
	var d := doc_of(p1)
	eq(d.blocks[0].cols, 2, "fix1: two columns")
	eq(cell(d, 0, 0, 1), "C:\\", "fix1: the code cell")
	eq(d.blocks[0].st[d.table_cell_range(0, 0, 1).x], RichBlock.CODE_SPAN, "fix1: rendered as code")
	eq(cell(d, 0, 1, 1), "drive", "fix1: the next cell keeps its text")
	d.set_caret(at_cell(d, 0, 1, 0))
	d.insert_text("x")
	eq(d.get_markdown(), "| Path | Usex |\n| --- | --- |\n| `C:\\` | drive |\n", "fix1: editing another cell keeps the row")
	eq(doc_of(d.get_markdown()).blocks[0].cols, 2, "fix1: still two columns after the edit")
	var bb := Markdown.to_bbcode(p1, {"images": "off"})
	eq(bb.count("[cell"), 4, "fix1: to_bbcode renders four cells: " + bb)
	check(bb.contains("drive"), "fix1: to_bbcode shows the second cell")
	var html := MdHtml.to_html(p1)
	check(html.contains("<td><code>C:\\</code></td><td>drive</td>"), "fix1: MdHtml cells: " + html)

	# 2. a heading / list / quote right after a table ends it (no data change on a cell edit)
	var p2 := "| A | B |\n| --- | --- |\n| 1 | 2 |\n## Next\n- item\n"
	var d2 := doc_of(p2)
	eq(d2.blocks.size(), 3, "fix2: table, heading, list item")
	eq(d2.blocks[0].row_count(), 2, "fix2: the table has two rows")
	eq(d2.blocks[1].type, RichBlock.H, "fix2: the heading stays a heading")
	eq(d2.blocks[2].type, RichBlock.LI, "fix2: the list item stays a list item")
	d2.set_caret(at_cell(d2, 0, 1, 1))
	d2.insert_text("x")
	eq(d2.get_markdown(), "| A | B |\n| --- | --- |\n| 1 | 2x |\n## Next\n- item\n", "fix2: a cell edit keeps heading + list")
	d2.undo()
	eq(d2.get_markdown(), p2, "fix2: undo")
	eq((RichTable.parse(p2.strip_edges())["rows"] as Array).size(), 2, "fix2: RichTable.parse stops at the heading")
	# a block start WITH a pipe ends the table too (editor and renderer agree)
	var p2b := "| A | B |\n|---|---|\n| 1 | 2 |\n## H | x\n> q | r\n"
	var d2b := doc_of(p2b)
	eq(d2b.blocks.map(func(b: RichBlock) -> int: return b.type), [RichBlock.TABLE, RichBlock.H, RichBlock.QUOTE], "fix2: heading / quote with a pipe")
	eq(d2b.get_markdown(), p2b, "fix2: opens unchanged")
	var bb2 := Markdown.to_bbcode(p2b, {"images": "off"})
	eq(bb2.count("[cell"), 4, "fix2: to_bbcode ends the table at the heading: " + bb2)
	# a pipe-less line directly under a table: a paragraph in editor and renderer, kept directly under the table
	var p2c := "| A |\n|---|\n| 1 |\nplain\n"
	var d2c := doc_of(p2c)
	eq(d2c.blocks[1].type, RichBlock.P, "fix2: a pipe-less line is a paragraph")
	d2c.set_caret(at_cell(d2c, 0, 0, 1))
	d2c.insert_text("2")
	eq(d2c.get_markdown(), "| A |\n| --- |\n| 12 |\nplain\n", "fix2: the paragraph stays directly under the edited table")
	# … but a paragraph that now has a pipe gets a blank line (else it would become a row when read back)
	d2c.set_caret(Vector2i(1, 5))
	d2c.insert_text(" | x")
	eq(d2c.get_markdown(), "| A |\n| --- |\n| 12 |\n\nplain | x\n", "fix2: blank line before a paragraph with a pipe")
	eq(doc_of(d2c.get_markdown()).blocks[1].type, RichBlock.P, "fix2: read back as a paragraph")
	var lines := d2c.block_lines()
	eq(lines[1], 4, "fix2: block_lines agrees with the written gap")

	# 3. pasting a table followed by more Markdown into a cell keeps the rest (after the table, one undo step)
	var p3 := "| A | B |\n| --- | --- |\n| 1 | 2 |\n\nEnd\n"
	var d3 := doc_of(p3)
	d3.set_caret(at_cell(d3, 0, 0, 1))
	d3.paste_markdown("| x | y |\n|---|---|\n| 3 | 4 |\n\nImportant paragraph that was copied too\n\n## Also\n")
	eq(d3.get_markdown(), "| A | B |\n| --- | --- |\n| x | y |\n| 3 | 4 |\n\nImportant paragraph that was copied too\n\n## Also\n\nEnd\n", "fix3: the rest lands after the table")
	eq(d3.caret, Vector2i(2, 4), "fix3: caret at the end of the pasted blocks")
	d3.undo()
	eq(d3.get_markdown(), p3, "fix3: one undo step")
	d3.set_caret(at_cell(d3, 0, 1, 1))
	d3.paste_markdown("| x |\n|---|\n| 3 |\nno blank line")
	eq(d3.get_markdown(), "| A | B |\n| --- | --- |\n| 1 | x |\n|  | 3 |\n\nno blank line\n\nEnd\n", "fix3: a blank line separates the pasted rest")
	d3.undo()
	d3.set_caret(at_cell(d3, 0, 1, 1))
	d3.paste_markdown("| p | q |\n|---|---|\n| 5 | 6 |\n")
	eq(d3.blocks.size(), 2, "fix3: a table alone adds no blocks")

	# 4. MdHtml: <br> in a table cell is a real line break both ways (code spans keep it literal)
	var p4 := "| a | b |\n| --- | --- |\n| p<br>q | `x<br>y` |"
	var h4 := MdHtml.to_html(p4)
	check(h4.contains("<td>p<br>q</td>"), "fix4: <br> in a cell is a line break: " + h4)
	check(h4.contains("<code>x&lt;br&gt;y</code>"), "fix4: <br> inside a code span stays text: " + h4)
	eq(MdHtml.to_markdown(h4), p4, "fix4: round trip keeps <br>")
	check(MdHtml.to_html("| a |\n| --- |\n| p<br/>q |").contains("<td>p<br>q</td>"), "fix4: <br/> too")
	eq(MdHtml.to_markdown("<table><tr><th>h</th></tr><tr><td>one<br>two</td></tr></table>"), "| h |\n| --- |\n| one<br>two |", "fix4: an HTML cell with <br>")
	check(MdHtml.to_html("a<br>b").contains("a&lt;br&gt;b"), "fix4: outside tables unchanged")


# ---------------------------------------------------------------- L the editor control
func _key(ed: Control, keycode: Key, unicode: int = 0, cmd: bool = false, shift: bool = false, alt: bool = false) -> void:
	var e := InputEventKey.new()
	e.keycode = keycode
	e.unicode = unicode
	e.pressed = true
	e.meta_pressed = cmd
	e.shift_pressed = shift
	e.alt_pressed = alt
	ed.call("_gui_input", e)


func _click(ed: Control, pos: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.position = pos
	e.pressed = true
	ed.call("_gui_input", e)
	var u := InputEventMouseButton.new()
	u.button_index = button
	u.position = pos
	u.pressed = false
	ed.call("_gui_input", u)


func _editor() -> void:
	var holder := Control.new()
	holder.size = Vector2(900, 600)
	get_tree().root.add_child(holder)
	var ed := RichEditor.new()
	ed.size = Vector2(800, 500)
	holder.add_child(ed)
	var src := "Intro\n\n| Name | Notes |\n| --- | :-: |\n| Goblin | **sneaky** and [fast](https://x.y) |\n| Orc | `big` |\n\nOutro\n"
	ed.set_markdown(src)
	await get_tree().process_frame
	await get_tree().process_frame
	eq(ed.get_markdown(), src, "editor: loaded text unchanged")
	var doc := ed.document
	eq(doc.blocks[1].type, RichBlock.TABLE, "editor: table block")
	ed.grab_focus()
	# caret rect inside a formatted cell and hit test back
	var p := Vector2i(1, doc.table_cell_range(1, 1, 1).x + 3)
	var r: Rect2 = ed.call("_caret_rect", p)
	check(r.size.y > 4.0, "caret rect has a height")
	var back: Vector2i = ed.call("_pos_at", r.position + Vector2(1, r.size.y * 0.5))
	eq(back, p, "hit test inside a formatted cell returns the same offset")
	var r2: Rect2 = ed.call("_caret_rect", Vector2i(1, doc.table_cell_range(1, 1, 1).x + 4))
	check(r2.position.x > r.position.x, "caret moves right through bold text")
	var rh: Rect2 = ed.call("_caret_rect", Vector2i(1, doc.table_cell_range(1, 0, 0).x))
	check(rh.position.y < r.position.y, "header row above the body rows")
	# click into a cell
	_click(ed, Vector2(r.position.x, r.position.y + r.size.y * 0.5 - ed.get("_scroll")))
	eq(doc.caret, p, "click puts the caret into the cell")
	# typing through key events in a cell, one undo step
	for ch in "XY":
		_key(ed, KEY_NONE, ch.unicode_at(0))
	check(cell(doc, 1, 1, 1).begins_with("sneXYaky"), "typed into the cell: " + cell(doc, 1, 1, 1))
	eq(doc.blocks[1].st[doc.table_cell_range(1, 1, 1).x + 3], RichBlock.BOLD, "typed text inherits bold")
	_key(ed, KEY_Z, 0, true)
	eq(ed.get_markdown(), src, "Cmd+Z undoes the typing burst")
	# Tab / Shift+Tab
	doc.set_caret(at_cell(doc, 1, 0, 1))
	_key(ed, KEY_TAB)
	eq(doc.table_cell(doc.caret), Vector2i(1, 1), "Tab key -> next cell")
	_key(ed, KEY_TAB, 0, false, true)
	eq(doc.table_cell(doc.caret), Vector2i(0, 1), "Shift+Tab key -> previous cell")
	# Down / Up across rows and out of the table
	doc.set_caret(at_cell(doc, 1, 0, 0))
	_key(ed, KEY_DOWN)
	eq(doc.table_cell(doc.caret), Vector2i(0, 1), "Down -> row below, same column")
	_key(ed, KEY_DOWN)
	eq(doc.table_cell(doc.caret), Vector2i(0, 2), "Down -> last row")
	_key(ed, KEY_DOWN)
	eq(doc.caret.x, 2, "Down at the last row leaves the table")
	_key(ed, KEY_UP)
	eq(doc.caret.x, 1, "Up enters the table from below")
	eq(doc.table_cell(doc.caret).y, 2, "into the last row")
	doc.set_caret(at_cell(doc, 1, 0, 0, false))
	_key(ed, KEY_UP)
	eq(doc.caret.x, 0, "Up at the header leaves the table")
	_key(ed, KEY_DOWN)
	eq(doc.table_cell(doc.caret).y, 0, "Down enters the table at the header")
	# Left / Right across cells
	doc.set_caret(at_cell(doc, 1, 0, 1))
	_key(ed, KEY_RIGHT)
	eq(doc.table_cell(doc.caret), Vector2i(1, 1), "Right at a cell end -> next cell")
	_key(ed, KEY_LEFT)
	eq(doc.table_cell(doc.caret), Vector2i(0, 1), "Left at a cell start -> previous cell")
	# Home / End inside the cell
	doc.set_caret(Vector2i(1, doc.table_cell_range(1, 1, 1).x + 2))
	_key(ed, KEY_END)
	eq(doc.caret, at_cell(doc, 1, 1, 1), "End -> end of the cell")
	_key(ed, KEY_HOME)
	eq(doc.caret, at_cell(doc, 1, 1, 1, false), "Home -> start of the cell")
	# Enter / Shift+Enter
	doc.set_caret(at_cell(doc, 1, 1, 1))
	_key(ed, KEY_ENTER)
	eq(doc.table_cell(doc.caret), Vector2i(1, 2), "Enter key -> next row")
	_key(ed, KEY_ENTER, 0, false, true)
	check(cell(doc, 1, 1, 2).ends_with("\n"), "Shift+Enter -> line break in the cell")
	_key(ed, KEY_Z, 0, true)
	# Cmd+Enter -> paragraph after the table
	_key(ed, KEY_ENTER, 0, true)
	eq(doc.caret, Vector2i(2, 0), "Cmd+Enter -> new paragraph after the table")
	_key(ed, KEY_Z, 0, true)
	eq(ed.get_markdown(), src, "back to the source")
	# Backspace key at a cell start does nothing
	doc.set_caret(at_cell(doc, 1, 1, 1, false))
	_key(ed, KEY_BACKSPACE)
	eq(ed.get_markdown(), src, "Backspace key at a cell start keeps the table")
	# typed pipe
	doc.set_caret(at_cell(doc, 1, 0, 2))
	_key(ed, KEY_NONE, "|".unicode_at(0))
	check(ed.get_markdown().contains("| Orc\\| |"), "typed | is escaped: " + ed.get_markdown())
	_key(ed, KEY_Z, 0, true)
	# context menu rows (built, not shown)
	var m := ed.build_table_menu(at_cell(doc, 1, 0, 1))
	var labels := PackedStringArray()
	for i in m.item_count:
		labels.append(m.get_item_text(i))
	for want in ["Insert row above", "Insert row below", "Insert column left", "Insert column right", "Delete row", "Delete column", "Align left", "Align center", "Align right", "Edit as Markdown", "Delete table"]:
		check(labels.has(want), "context menu has " + want)
	var ci := labels.find("Align center")
	check(m.is_item_radio_checkable(ci), "alignment rows are radio items")
	check(not m.is_item_checked(ci), "column 0 not centred")
	m.free()
	doc.set_caret(at_cell(doc, 1, 1, 1))
	var m2 := ed.build_table_menu(at_cell(doc, 1, 1, 1))
	var labels2 := PackedStringArray()
	for i in m2.item_count:
		labels2.append(m2.get_item_text(i))
	check(m2.is_item_checked(labels2.find("Align center")), "column 1 is centred")
	m2.free()
	var one := doc_of("| A |\n| --- |\n")
	ed.set_markdown("| A |\n| --- |\n")
	await get_tree().process_frame
	var m3 := ed.build_table_menu(Vector2i(0, 0))
	var labels3 := PackedStringArray()
	for i in m3.item_count:
		labels3.append(m3.get_item_text(i))
	check(not labels3.has("Delete row") and not labels3.has("Delete column"), "1x1 table: no delete row / column")
	m3.free()
	one = null
	# toolbar action
	ed.set_markdown("Text\n")
	await get_tree().process_frame
	ed.document.set_caret(Vector2i(0, 4))
	ed.apply("table")
	eq(ed.document.blocks[1].type, RichBlock.TABLE, "toolbar Table inserts a table block")
	eq(ed.document.table_cell(ed.document.caret), Vector2i(0, 0), "caret in the first header cell")
	for ch in "Name":
		_key(ed, KEY_NONE, ch.unicode_at(0))
	check(ed.get_markdown().begins_with("Text\n\n| Name | Column |"), "typing replaces the header text: " + ed.get_markdown())
	# Edit as Markdown in the editor: leaving the block restores the table
	ed.document.table_to_markdown(1)
	await get_tree().process_frame
	eq(ed.document.blocks[1].type, RichBlock.RAW, "Markdown block while the caret is inside")
	ed.document.set_caret(Vector2i(0, 0))
	await get_tree().process_frame
	await get_tree().process_frame
	eq(ed.document.blocks[1].type, RichBlock.TABLE, "caret left the Markdown -> table again")
	# a wide table at a narrow width still fits and wraps
	ed.size = Vector2(320, 400)
	ed.set_markdown("| a | b | c | d | e | f | g | h |\n|---|---|---|---|---|---|---|---|\n| some longer text | 2 | 3 | 4 | 5 | 6 | 7 | averyveryverylongwordwithoutspaces |\n")
	await get_tree().process_frame
	await get_tree().process_frame
	var lay: RefCounted = ed.document.blocks[0].lay
	var cw: PackedFloat32Array = lay.get("col_w")
	var total := 0.0
	for x in cw:
		total += x
	check(total <= 320.0 + 1.0, "wide table fits the narrow editor (%.0f px)" % total)
	holder.queue_free()
	await get_tree().process_frame
