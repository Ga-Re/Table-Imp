class_name RichDocument
extends RefCounted
## Document model of the rich-text editor: a list of immutable RichBlocks, a link table, the
## selection and an undo history. All editing operations live here (no UI), so they can be tested
## headless. Positions are Vector2i(block index, character offset).
##
##   var doc := RichDocument.new()
##   doc.set_markdown("# Title\n\nSome **text**.")
##   doc.set_caret(Vector2i(1, 4)); doc.insert_text("more ")
##   doc.undo()
##   var md := doc.get_markdown()

## Blocks [at, at + removed) were replaced by `added` new blocks.
signal changed(at: int, removed: int, added: int)
signal selection_changed

const COALESCE_MSEC := 1500
const MAX_UNDO := 400
const MAX_LIST_LEVEL := 8

var blocks: Array[RichBlock] = []
## Link table: index = link id used in RichBlock.lk (entry 0 is null).
var links: Array = [null]
var indent_unit := "\t"
var trailing := ""
var anchor := Vector2i.ZERO
var caret := Vector2i.ZERO
## True once the document was edited after set_markdown().
var modified := false
## Incremented with every change (cache key for get_markdown()).
var revision := 0
## Style bits for the next typed characters (-1 = inherit from the text before the caret).
var typing_style := -1

var _source := ""
var _undo: Array = []
var _redo: Array = []
var _numbers := PackedInt32Array()
var _numbers_rev := -1
var _md_cache := ""
var _md_rev := -1


func _init() -> void:
	blocks.append(RichBlock.make(RichBlock.P))

# ====================================================================== load / save

## Load a Markdown document (resets selection and undo history).
func set_markdown(md: String) -> void:
	var count := blocks.size()
	links = [null]
	var res := RichMarkdown.parse(md, links)
	blocks = res["blocks"]
	trailing = res["trailing"]
	indent_unit = res["indent"]
	if blocks.is_empty():
		blocks.append(RichBlock.make(RichBlock.P))
	_source = md
	modified = false
	revision += 1
	_undo.clear()
	_redo.clear()
	anchor = Vector2i.ZERO
	caret = Vector2i.ZERO
	typing_style = -1
	changed.emit(0, count, blocks.size())
	selection_changed.emit()


## Markdown of the document. Identical to the loaded text while nothing was edited.
func get_markdown() -> String:
	if not modified:
		return _source
	if _md_rev != revision:
		var body := RichMarkdown.serialize(blocks, links, indent_unit)
		_md_cache = body + (trailing if not body.is_empty() else "")
		_md_rev = revision
	return _md_cache


## Canonical Markdown (ignores the remembered source text of unedited blocks).
func get_canonical_markdown() -> String:
	return RichMarkdown.serialize(blocks, links, indent_unit, true)


## Display numbers of ordered list items (0 for other blocks).
func numbers() -> PackedInt32Array:
	if _numbers_rev != revision:
		_numbers = RichMarkdown.compute_numbers(blocks)
		_numbers_rev = revision
	return _numbers

# ====================================================================== source mapping

## First line (0-based) of every block in get_markdown(). Empty paragraphs (not serialized) get the
## line after the previous block.
func block_lines() -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(blocks.size())
	var nums := numbers()
	var cur := 0
	var prev: RichBlock = null
	for i in blocks.size():
		var b := blocks[i]
		if b.type == RichBlock.P and b.text.is_empty():
			out[i] = cur + (1 if prev != null else 0)
			continue
		var bmd := RichMarkdown.block_md(b, links, indent_unit, false, nums[i])
		var start := maxi(b.gap, 0) if prev == null else cur + RichMarkdown._gap(prev, b, nums[i], bmd) + 1
		out[i] = start
		cur = start + bmd.count("\n")
		prev = b
	return out


## Characters in front of the text on every source line of block `b` (list marker, "# ", "> ").
func _line_prefix(b: RichBlock, number: int) -> int:
	match b.type:
		RichBlock.H:
			return 0 if b.mark == "=" or b.mark == "-" else clampi(b.level, 1, 6) + 1
		RichBlock.QUOTE:
			return 2
		RichBlock.LI:
			var marker := b.mark if b.mark in ["-", "*", "+"] else "-"
			if b.list == RichBlock.NUMBER:
				marker = str(number) + (b.mark if b.mark in [".", ")"] else ".")
			return indent_unit.length() * b.level + marker.length() + 1 + (4 if b.list == RichBlock.TASK else 0)
	return 0


## Markdown source position (line, column) of the document position `p` in get_markdown().
func source_pos(p: Vector2i) -> Vector2i:
	p = clamp_pos(p)
	var starts := block_lines()
	var b := blocks[p.x]
	var md_lines := get_markdown().split("\n")
	if b.type == RichBlock.TABLE:
		return _table_source_pos(b, p.y, starts[p.x], md_lines)
	var before := b.text.substr(0, p.y)
	var k := before.count("\n")
	var line := starts[p.x] + k + (1 if b.type == RichBlock.CODE else 0)
	line = clampi(line, 0, maxi(md_lines.size() - 1, 0))
	var src_line: String = md_lines[line] if line < md_lines.size() else ""
	var seg := before.substr(before.rfind("\n") + 1)
	var col := seg.length()
	if b.is_inline():
		var seg_from := p.y - seg.length()
		col = _line_prefix(b, numbers()[p.x]) + RichMarkdown.inline_md(seg, b.st.slice(seg_from, p.y), b.lk.slice(seg_from, p.y), links).length()
		# refine: the plain text just before the caret, nearest occurrence in the source line
		var tail := seg.substr(maxi(0, seg.length() - 8))
		if not tail.is_empty():
			var best := -1
			var at := src_line.find(tail)
			while at >= 0:
				var end := at + tail.length()
				if best < 0 or absi(end - col) < absi(best - col):
					best = end
				at = src_line.find(tail, at + 1)
			if best >= 0:
				col = best
	return Vector2i(line, clampi(col, 0, src_line.length()))


## Document position for a Markdown source position (line, column) of get_markdown().
func pos_from_source(line: int, column: int) -> Vector2i:
	var starts := block_lines()
	var bi := 0
	for i in blocks.size():
		var b := blocks[i]
		if b.type == RichBlock.P and b.text.is_empty() and blocks.size() > 1:
			continue
		if starts[i] <= line:
			bi = i
		else:
			break
	var b := blocks[bi]
	var md_lines := get_markdown().split("\n")
	if b.type == RichBlock.TABLE:
		return clamp_pos(Vector2i(bi, _table_pos_from_source(b, line - starts[bi], md_lines[line] if line >= 0 and line < md_lines.size() else "", column)))
	var k := line - starts[bi] - (1 if b.type == RichBlock.CODE else 0)
	var sub := b.text.split("\n")
	k = clampi(k, 0, sub.size() - 1)
	var off := 0
	for j in k:
		off += sub[j].length() + 1
	var src_line: String = md_lines[line] if line >= 0 and line < md_lines.size() else ""
	column = clampi(column, 0, src_line.length())
	var inner := column
	if b.is_inline():
		var pre := mini(_line_prefix(b, numbers()[bi]), column)
		inner = RichMarkdown.parse_inline(src_line.substr(pre, column - pre), [null])[0].length() if column > pre else 0
	return clamp_pos(Vector2i(bi, off + mini(inner, sub[k].length())))


# Source position of offset `off` of TABLE block `b` whose first line is `first`.
func _table_source_pos(b: RichBlock, off: int, first: int, md_lines: PackedStringArray) -> Vector2i:
	var k := b.cell_at(off)
	var cols := maxi(b.cols, 1)
	var r := k / cols
	var line := clampi(first + (r if r == 0 else r + 1), 0, maxi(md_lines.size() - 1, 0))
	var src_line: String = md_lines[line] if line < md_lines.size() else ""
	var cells := RichTable._cells(src_line, 0)
	var c := k % cols
	if c >= cells.size():
		return Vector2i(line, src_line.length())
	return Vector2i(line, _table_source_col(b, k, off - b.cell_range(k).x, src_line, int((cells[c] as Dictionary)["off"])))


# Source column of in-cell offset `i` of cell `k` whose text starts at column `cell_off` of `src_line`.
func _table_source_col(b: RichBlock, k: int, i: int, src_line: String, cell_off: int) -> int:
	var cr := b.cell_range(k)
	var col := cell_off + RichTable.cell_md(b.text.substr(cr.x, i), b.st.slice(cr.x, cr.x + i), b.lk.slice(cr.x, cr.x + i), links).length()
	# refine: the plain text just before the offset, nearest occurrence in the source line (closing marks are not there yet)
	var tail := b.text.substr(cr.x + maxi(0, i - 8), mini(i, 8)).replace("\n", "<br>").replace("|", "\\|")
	if not tail.is_empty():
		var best := -1
		var at := src_line.find(tail, cell_off)
		while at >= 0:
			var end := at + tail.length()
			if best < 0 or absi(end - col) < absi(best - col):
				best = end
			at = src_line.find(tail, at + 1)
		if best >= 0:
			col = best
	return clampi(col, 0, src_line.length())


# Offset inside TABLE block `b` for column `column` of its source line number `rel` (0 = header, 1 = delimiter).
func _table_pos_from_source(b: RichBlock, rel: int, src_line: String, column: int) -> int:
	var cols := maxi(b.cols, 1)
	var r := clampi(rel - 1 if rel >= 2 else 0, 0, b.row_count() - 1)
	var cells := RichTable._cells(src_line, 0)
	var c := 0
	for i in cells.size():
		if int((cells[i] as Dictionary)["off"]) <= column:
			c = i
	c = clampi(c, 0, cols - 1)
	var k := r * cols + c
	var cr := b.cell_range(k)
	if rel == 1 or c >= cells.size():
		return cr.y
	# the in-cell offset whose source column is nearest to `column`
	var off := int((cells[c] as Dictionary)["off"])
	var best := 0
	var best_d := 1 << 30
	for i in cr.y - cr.x + 1:
		var d := absi(_table_source_col(b, k, i, src_line, off) - column)
		if d < best_d:
			best_d = d
			best = i
	return cr.x + best

# ====================================================================== positions / selection

func clamp_pos(p: Vector2i) -> Vector2i:
	var bi := clampi(p.x, 0, blocks.size() - 1)
	return Vector2i(bi, clampi(p.y, 0, blocks[bi].length()))


static func pos_less(a: Vector2i, b: Vector2i) -> bool:
	return a.x < b.x or (a.x == b.x and a.y < b.y)


func has_selection() -> bool:
	return anchor != caret


func sel_start() -> Vector2i:
	return anchor if pos_less(anchor, caret) else caret


func sel_end() -> Vector2i:
	return caret if pos_less(anchor, caret) else anchor


func set_caret(p: Vector2i, extend: bool = false) -> void:
	p = clamp_pos(p)
	var a := anchor if extend else p
	if p == caret and a == anchor:
		return
	caret = p
	anchor = a
	typing_style = -1
	selection_changed.emit()


func select(a: Vector2i, c: Vector2i) -> void:
	a = clamp_pos(a)
	c = clamp_pos(c)
	if a == anchor and c == caret:
		return
	anchor = a
	caret = c
	typing_style = -1
	selection_changed.emit()


func select_all() -> void:
	select(Vector2i.ZERO, doc_end())


func doc_end() -> Vector2i:
	return Vector2i(blocks.size() - 1, blocks[blocks.size() - 1].length())


## Position one grapheme to the left (crosses block borders).
func prev_pos(p: Vector2i) -> Vector2i:
	if p.y > 0:
		var t := blocks[p.x].text
		var breaks := TextServerManager.get_primary_interface().string_get_character_breaks(t.substr(maxi(0, p.y - 16), mini(16, p.y)))
		var base := maxi(0, p.y - 16)
		var best := p.y - 1
		for k in range(breaks.size() - 1, -1, -1):
			if base + breaks[k] < p.y:
				best = base + breaks[k]
				break
		return Vector2i(p.x, maxi(best, 0))
	if p.x > 0:
		return Vector2i(p.x - 1, blocks[p.x - 1].length())
	return p


## Position one grapheme to the right (crosses block borders).
func next_pos(p: Vector2i) -> Vector2i:
	var b := blocks[p.x]
	if p.y < b.length():
		var breaks := TextServerManager.get_primary_interface().string_get_character_breaks(b.text.substr(p.y, 16))
		for k in breaks.size():
			if breaks[k] > 0:
				return Vector2i(p.x, mini(p.y + breaks[k], b.length()))
		return Vector2i(p.x, p.y + 1)
	if p.x < blocks.size() - 1:
		return Vector2i(p.x + 1, 0)
	return p


static func _is_word_char(c: String) -> bool:
	return not RichMarkdown._is_space(c) and (not RichMarkdown._is_punct(c) or c == "_")


## Start of the word left of `p`.
func prev_word(p: Vector2i) -> Vector2i:
	if p.y == 0:
		return prev_pos(p)
	var b := blocks[p.x]
	var t := b.text
	var lo := 0
	if b.type == RichBlock.TABLE:
		lo = b.cell_range(b.cell_at(p.y)).x
		if p.y <= lo:
			return prev_pos(p)
	var i := p.y
	while i > lo and not _is_word_char(t[i - 1]):
		i -= 1
	while i > lo and _is_word_char(t[i - 1]):
		i -= 1
	return Vector2i(p.x, i)


## End of the word right of `p`.
func next_word(p: Vector2i) -> Vector2i:
	var b := blocks[p.x]
	var t := b.text
	if p.y >= t.length():
		return next_pos(p)
	var hi := t.length()
	if b.type == RichBlock.TABLE:
		hi = b.cell_range(b.cell_at(p.y)).y
		if p.y >= hi:
			return next_pos(p)
	var i := p.y
	while i < hi and not _is_word_char(t[i]):
		i += 1
	while i < hi and _is_word_char(t[i]):
		i += 1
	return Vector2i(p.x, i)


## [from, to) offsets of the word (or the run of spaces / punctuation) around `p`.
func word_range(p: Vector2i) -> Vector2i:
	var blk := blocks[p.x]
	if blk.type == RichBlock.TABLE:
		var cr := blk.cell_range(blk.cell_at(p.y))
		if cr.x == cr.y:
			return Vector2i(cr.x, cr.x)
		var sub := RichDocument.new()
		sub.blocks[0] = RichBlock.make(RichBlock.P, blk.text.substr(cr.x, cr.y - cr.x))
		var w := sub.word_range(Vector2i(0, p.y - cr.x))
		return Vector2i(cr.x + w.x, cr.x + w.y)
	var t := blk.text
	if t.is_empty():
		return Vector2i(0, 0)
	var i := clampi(p.y, 0, t.length() - 1)
	if p.y >= t.length() or (not _is_word_char(t[i]) and i > 0 and _is_word_char(t[i - 1])):
		i = maxi(p.y - 1, 0)
	var word := _is_word_char(t[i])
	var a := i
	var b := i + 1
	if not word:
		return Vector2i(a, b)
	while a > 0 and _is_word_char(t[a - 1]):
		a -= 1
	while b < t.length() and _is_word_char(t[b]):
		b += 1
	return Vector2i(a, b)


## Plain text between two positions (blocks separated by "\n").
func text_between(a: Vector2i, b: Vector2i) -> String:
	if pos_less(b, a):
		var tmp := a
		a = b
		b = tmp
	if a.x == b.x:
		var tb := blocks[a.x]
		if tb.type == RichBlock.TABLE and tb.cell_at(a.y) != tb.cell_at(b.y):
			# several cells of one table: the selected rectangle as tab-separated values
			var rect := table_rect(a.x, a.y, b.y)
			var sub := RichTable.sub_table(tb, rect.position.y, rect.position.x, rect.end.y - 1, rect.end.x - 1)
			return RichTable.plain(sub, 0, sub.length())
		return _plain_part(blocks[a.x], a.y, b.y)
	var parts := PackedStringArray([_plain_part(blocks[a.x], a.y, blocks[a.x].length())])
	for bi in range(a.x + 1, b.x):
		parts.append(_plain_part(blocks[bi], 0, blocks[bi].length()))
	parts.append(_plain_part(blocks[b.x], 0, b.y))
	return "\n".join(parts)


# Plain text of [from, to) of a block (table cells as tab-separated values).
func _plain_part(b: RichBlock, from: int, to: int) -> String:
	if b.type == RichBlock.TABLE:
		return RichTable.plain(b, from, to)
	return b.text.substr(from, to - from)


func selected_text() -> String:
	return text_between(anchor, caret)


## Markdown of the selection (inline Markdown when it lies inside one block).
func selection_markdown() -> String:
	if not has_selection():
		return ""
	var a := sel_start()
	var b := sel_end()
	if a.x == b.x:
		var blk := blocks[a.x]
		if blk.is_verbatim():
			return blk.text.substr(a.y, b.y - a.y)
		if blk.type == RichBlock.TABLE:
			var rect := table_rect(a.x, a.y, b.y)
			if rect.size != Vector2i.ONE:
				return RichTable.to_markdown(RichTable.sub_table(blk, rect.position.y, rect.position.x, rect.end.y - 1, rect.end.x - 1), links)
			var tp := blk.part(a.y, b.y)
			return RichMarkdown.inline_md(tp.text, tp.st, tp.lk, links)
		if a.y == 0 and b.y == blk.length() and blk.type != RichBlock.P:
			return RichMarkdown.serialize([blk] as Array[RichBlock], links, indent_unit)
		var p := blk.part(a.y, b.y)
		return RichMarkdown.inline_md(p.text, p.st, p.lk, links)
	var list: Array[RichBlock] = []
	var first := blocks[a.x]
	list.append(first if a.y == 0 or first.type == RichBlock.TABLE else first.part(a.y, first.length()))
	for bi in range(a.x + 1, b.x):
		list.append(blocks[bi])
	var last := blocks[b.x]
	if b.y > 0 or last.is_void():
		list.append(last if b.y == last.length() or last.type == RichBlock.TABLE else last.part(0, b.y))
	return RichMarkdown.serialize(list, links, indent_unit)

# ====================================================================== core mutation / undo

func _replace(at: int, count: int, new_blocks: Array[RichBlock], new_caret: Vector2i, kind: String = "", new_anchor: Variant = null, keep_typing: bool = false) -> void:
	var old: Array[RichBlock] = blocks.slice(at, at + count)
	var now := Time.get_ticks_msec()
	var merged := false
	if (kind == "type" or kind == "bksp") and not _undo.is_empty() and count == 1 and new_blocks.size() == 1:
		var last: Dictionary = _undo[_undo.size() - 1]
		if last["kind"] == kind and last["at"] == at and (last["new"] as Array).size() == 1 and (last["old"] as Array).size() == 1 \
				and last["c1"] == caret and anchor == caret and now - int(last["time"]) < COALESCE_MSEC:
			last["new"] = new_blocks
			last["c1"] = new_caret
			last["a1"] = new_caret
			last["time"] = now
			merged = true
	var a1: Vector2i = new_anchor if new_anchor is Vector2i else new_caret
	if not merged:
		_undo.append({"at": at, "old": old, "new": new_blocks, "a0": anchor, "c0": caret, "a1": a1, "c1": new_caret, "kind": kind, "time": now})
		if _undo.size() > MAX_UNDO:
			_undo.pop_front()
	_redo.clear()
	_splice(at, count, new_blocks)
	modified = true
	revision += 1
	anchor = clamp_pos(a1)
	caret = clamp_pos(new_caret)
	if not keep_typing:
		typing_style = -1
	changed.emit(at, count, new_blocks.size())
	selection_changed.emit()


func _splice(at: int, count: int, new_blocks: Array[RichBlock]) -> void:
	if count == new_blocks.size():
		for k in count:
			blocks[at + k] = new_blocks[k]
		return
	var out: Array[RichBlock] = blocks.slice(0, at)
	out.append_array(new_blocks)
	out.append_array(blocks.slice(at + count))
	blocks = out


## Stop merging the next typed character into the previous undo step.
func break_undo() -> void:
	if not _undo.is_empty():
		(_undo[_undo.size() - 1] as Dictionary)["time"] = 0


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func undo() -> bool:
	if _undo.is_empty():
		return false
	var e: Dictionary = _undo.pop_back()
	_redo.append(e)
	var old: Array[RichBlock] = e["old"]
	var cur: Array = e["new"]
	_splice(e["at"], cur.size(), old)
	revision += 1
	modified = true
	anchor = clamp_pos(e["a0"])
	caret = clamp_pos(e["c0"])
	typing_style = -1
	changed.emit(e["at"], cur.size(), old.size())
	selection_changed.emit()
	return true


func redo() -> bool:
	if _redo.is_empty():
		return false
	var e: Dictionary = _redo.pop_back()
	e["time"] = 0
	_undo.append(e)
	var old: Array = e["old"]
	var cur: Array[RichBlock] = e["new"]
	_splice(e["at"], old.size(), cur)
	revision += 1
	modified = true
	anchor = clamp_pos(e["a1"])
	caret = clamp_pos(e["c1"])
	typing_style = -1
	changed.emit(e["at"], old.size(), cur.size())
	selection_changed.emit()
	return true


# Result of removing [a, b): [at, count, new_blocks, caret]. Nothing is applied.
func _removed(a: Vector2i, b: Vector2i) -> Array:
	var out: Array[RichBlock] = []
	if a.x == b.x:
		var blk := blocks[a.x]
		if blk.type == RichBlock.TABLE and a.y != b.y and blk.cell_at(a.y) != blk.cell_at(b.y):
			# a selection over several cells clears the cells of its rectangle; the structure stays
			var res := _table_cleared(blk, table_rect(a.x, a.y, b.y))
			out.append(res[0])
			return [a.x, 1, out, Vector2i(a.x, int(res[1]))]
		out.append(blk.with_remove(a.y, b.y) if a.y != b.y else blk)
		return [a.x, 1, out, a]
	var first := blocks[a.x]
	var last := blocks[b.x]
	if first.type == RichBlock.TABLE or last.type == RichBlock.TABLE:
		# never merge text into / out of a table: partly covered tables lose the covered cell text only
		var head: RichBlock = null
		if first.type == RichBlock.TABLE:
			if a.y > 0:
				head = RichTable.clear_range(first, a.y, first.length())
		elif not first.is_void():
			head = first.part(0, a.y)
			if head.text.is_empty() and a.y == 0:
				head = null
		var tail: RichBlock = null
		if last.type == RichBlock.TABLE:
			if b.y < last.length():
				tail = RichTable.clear_range(last, 0, b.y)
		elif not last.is_void() and b.y < last.length():
			tail = last.part(b.y, last.length())
		if head != null:
			out.append(head)
		if tail != null:
			if head != null:
				tail.gap = -1
			else:
				tail.gap = first.gap
			out.append(tail)
		var p0 := a if head != null else Vector2i(a.x, 0)
		if out.is_empty():
			var empty := RichBlock.make(RichBlock.P)
			empty.gap = first.gap
			out.append(empty)
		return [a.x, b.x - a.x + 1, out, p0]
	var pos := a
	var merged: RichBlock
	if first.is_void():
		merged = last.part(b.y, last.length()) if not last.is_void() else RichBlock.make(RichBlock.P)
		merged.gap = first.gap
		pos = Vector2i(a.x, 0)
	else:
		merged = first.part(0, a.y).with_append(last.part(b.y, last.length()))
	out.append(merged)
	return [a.x, b.x - a.x + 1, out, pos]


func _removed_selection() -> Array:
	return _removed(sel_start(), sel_end())

# ====================================================================== text input

## Style bits the next typed character gets.
func current_style() -> int:
	if typing_style >= 0:
		return typing_style
	return _inherit_style(blocks[caret.x], caret.y)


func _inherit_style(b: RichBlock, off: int) -> int:
	if not b.is_inline() or off <= 0:
		return 0
	var prev := b.style_at(off - 1)
	if prev & RichBlock.RAW_SPAN:
		return 0
	var out := prev & (RichBlock.BOLD | RichBlock.ITALIC | RichBlock.STRIKE | RichBlock.HTML_MASK)
	if (prev & RichBlock.CODE_SPAN) and off < b.length() and (b.style_at(off) & RichBlock.CODE_SPAN):
		out |= RichBlock.CODE_SPAN
	return out


func _inherit_link(b: RichBlock, off: int) -> int:
	if not b.is_inline() or off <= 0 or off >= b.length():
		return 0
	var id := b.link_at(off - 1)
	return id if id != 0 and b.link_at(off) == id else 0


## Insert text at the caret (replaces the selection). `kind` "type" merges consecutive calls
## into one undo step.
func insert_text(s: String, kind: String = "type") -> void:
	if s.is_empty():
		return
	var had_sel := has_selection()
	var r := _removed_selection()
	var at: int = r[0]
	var list: Array[RichBlock] = r[2]
	var pos: Vector2i = r[3]
	var cur := list[0]
	if cur.is_void():
		var p := RichBlock.make(RichBlock.P, s.replace("\n", " "))
		list.append(p)
		_replace(at, r[1], list, Vector2i(at + 1, p.length()), "")
		return
	if cur.type == RichBlock.TABLE:
		# a cell holds one paragraph: "\n" = <br>; tabs / separators never enter the structure
		s = s.replace(RichBlock.CELL_SEP, "").replace("\t", " ").replace("\r", "")
		if s.is_empty():
			return
	elif not cur.is_verbatim() and cur.type != RichBlock.QUOTE and cur.type != RichBlock.P and cur.type != RichBlock.LI:
		s = s.replace("\n", " ")
	var style := typing_style if typing_style >= 0 and not had_sel else _inherit_style(cur, pos.y)
	var nb := cur.with_insert(pos.y, s, style, _inherit_link(cur, pos.y))
	list[0] = nb
	_replace(at, r[1], list, Vector2i(at, pos.y + s.length()), "" if had_sel else kind, null, true)


## Soft line break inside the current block (Shift+Enter).
func line_break() -> void:
	if blocks[caret.x].type == RichBlock.TABLE:
		insert_text("\n", "")
		return
	if blocks[caret.x].type == RichBlock.H or blocks[caret.x].is_void():
		enter()
		return
	insert_text("\n", "")


func delete_range(a: Vector2i, b: Vector2i, kind: String = "") -> void:
	a = clamp_pos(a)
	b = clamp_pos(b)
	if a == b:
		return
	if pos_less(b, a):
		var tmp := a
		a = b
		b = tmp
	var r := _removed(a, b)
	_replace(r[0], r[1], r[2], r[3], kind)


func delete_selection() -> bool:
	if not has_selection():
		return false
	delete_range(sel_start(), sel_end())
	return true


## Backspace. `word` removes the word before the caret.
func backspace(word: bool = false) -> void:
	if delete_selection():
		return
	var bi := caret.x
	var b := blocks[bi]
	if b.type == RichBlock.TABLE:
		# inside the cell only: at a cell start nothing happens (the structure is never eaten)
		var cs := b.cell_range(b.cell_at(caret.y)).x
		if caret.y > cs:
			var to := prev_word(caret) if word else prev_pos(caret)
			delete_range(Vector2i(bi, maxi(to.y, cs)) if to.x == bi else Vector2i(bi, cs), caret, "bksp")
		return
	if caret.y > 0:
		delete_range(prev_word(caret) if word else prev_pos(caret), caret, "bksp")
		return
	var one: Array[RichBlock] = []
	if b.is_void():
		if bi > 0:
			_replace(bi, 1, one, Vector2i(bi - 1, blocks[bi - 1].length()))
		else:
			one.append(RichBlock.make(RichBlock.P))
			_replace(bi, 1, one, Vector2i.ZERO)
		return
	if b.type == RichBlock.LI:
		if b.level > 0:
			var nb := b.dup()
			nb.level -= 1
			one.append(nb)
		else:
			one.append(b.with_type(RichBlock.P))
		_replace(bi, 1, one, caret)
		return
	if b.type == RichBlock.H or b.type == RichBlock.QUOTE or (b.is_verbatim() and b.text.is_empty()):
		one.append(b.with_type(RichBlock.P))
		_replace(bi, 1, one, caret)
		return
	if b.is_verbatim() or bi == 0:
		return
	var prev := blocks[bi - 1]
	if prev.type == RichBlock.TABLE:
		# never merge a paragraph into a table: an empty one goes, otherwise the caret moves into the last cell
		if b.type == RichBlock.P and b.text.is_empty():
			_replace(bi, 1, one, Vector2i(bi - 1, prev.length()))
		else:
			set_caret(Vector2i(bi - 1, prev.length()))
		return
	if prev.is_void():
		_replace(bi - 1, 1, one, Vector2i(bi - 1, 0))
		return
	one.append(prev.with_append(b))
	_replace(bi - 1, 2, one, Vector2i(bi - 1, prev.length()))


## Forward delete. `word` removes the word after the caret.
func delete_forward(word: bool = false) -> void:
	if delete_selection():
		return
	var bi := caret.x
	var b := blocks[bi]
	if b.type == RichBlock.TABLE:
		var ce := b.cell_range(b.cell_at(caret.y)).y
		if caret.y < ce:
			var to := next_word(caret) if word else next_pos(caret)
			delete_range(caret, Vector2i(bi, mini(to.y, ce)) if to.x == bi else Vector2i(bi, ce))
		return
	if caret.y < b.length():
		delete_range(caret, next_word(caret) if word else next_pos(caret))
		return
	var one: Array[RichBlock] = []
	if bi >= blocks.size() - 1:
		if b.is_void():
			one.append(RichBlock.make(RichBlock.P))
			_replace(bi, 1, one, Vector2i(bi, 0))
		return
	var next := blocks[bi + 1]
	if next.type == RichBlock.TABLE and not b.is_void():
		if b.type == RichBlock.P and b.text.is_empty():
			_replace(bi, 1, one, Vector2i(bi, 0))
		return
	if b.is_void():
		_replace(bi, 1, one, Vector2i(bi, 0))
	elif next.is_void():
		_replace(bi + 1, 1, one, caret)
	else:
		one.append(b.with_append(next))
		_replace(bi, 2, one, caret)


## Enter: split the block (continues lists; an empty list item ends the list).
func enter() -> void:
	if blocks[caret.x].type == RichBlock.TABLE and anchor.x == caret.x:
		table_enter()
		return
	var r := _removed_selection()
	var at: int = r[0]
	var pos: Vector2i = r[3]
	var cur: RichBlock = (r[2] as Array[RichBlock])[0]
	if cur.type == RichBlock.TABLE:
		# a selection from a table into the next block was cleared: Enter goes no further
		_replace(at, r[1], r[2], pos)
		return
	var off := pos.y
	var out: Array[RichBlock] = []
	var nc := Vector2i(at + 1, 0)
	match cur.type:
		RichBlock.CODE, RichBlock.RAW:
			var ins := "\n"
			if cur.type == RichBlock.CODE:
				var ls := cur.text.rfind("\n", maxi(off - 1, 0)) + 1 if off > 0 else 0
				var k := ls
				while k < off and (cur.text[k] == " " or cur.text[k] == "\t"):
					k += 1
				ins += cur.text.substr(ls, k - ls)
			out.append(cur.with_insert(off, ins))
			nc = Vector2i(at, off + ins.length())
		RichBlock.QUOTE:
			if cur.text.is_empty():
				out.append(cur.with_type(RichBlock.P))
				nc = Vector2i(at, 0)
			elif off == cur.length() and cur.text.ends_with("\n"):
				out.append(cur.with_remove(off - 1, off))
				out.append(RichBlock.make(RichBlock.P))
			else:
				out.append(cur.with_insert(off, "\n", _inherit_style(cur, off)))
				nc = Vector2i(at, off + 1)
		RichBlock.LI:
			if cur.text.is_empty():
				if cur.level > 0:
					var lower := cur.dup()
					lower.level -= 1
					out.append(lower)
				else:
					out.append(cur.with_type(RichBlock.P))
				nc = Vector2i(at, 0)
			else:
				var right := cur.part(off, cur.length())
				right.gap = -1
				right.checked = false
				out.append(cur.part(0, off))
				out.append(right)
		RichBlock.H:
			if off == 0 and not cur.text.is_empty():
				var empty := RichBlock.make(RichBlock.P)
				empty.gap = cur.gap
				var h := cur.dup()
				h.gap = -1
				out.append(empty)
				out.append(h)
			else:
				var rest := cur.part(off, cur.length()).with_type(RichBlock.P)
				rest.gap = -1
				out.append(cur.part(0, off))
				out.append(rest)
		RichBlock.HR, RichBlock.IMAGE:
			out.append(cur)
			out.append(RichBlock.make(RichBlock.P))
		_:
			var fm := RichMarkdown._rx("fence_line", "^(```|~~~)\\s*(\\S*)$").search(cur.text)
			if fm != null and off == cur.length():
				var code := RichBlock.make(RichBlock.CODE)
				code.info = fm.get_string(2)
				code.gap = cur.gap
				out.append(code)
				nc = Vector2i(at, 0)
			else:
				var right2 := cur.part(off, cur.length())
				right2.gap = -1
				out.append(cur.part(0, off))
				out.append(right2)
	out.append_array((r[2] as Array[RichBlock]).slice(1))
	_replace(at, r[1], out, nc)


## Append an empty paragraph after block `bi` and put the caret into it.
func add_paragraph_after(bi: int) -> void:
	bi = clampi(bi, 0, blocks.size() - 1)
	var out: Array[RichBlock] = [blocks[bi], RichBlock.make(RichBlock.P)]
	_replace(bi, 1, out, Vector2i(bi + 1, 0))

# ====================================================================== paste / blocks

## Insert Markdown at the caret (replaces the selection). Verbatim blocks take it as plain text.
func paste_markdown(md: String) -> void:
	md = md.replace("\r\n", "\n").replace("\r", "\n")
	if md.is_empty():
		return
	var start := sel_start()
	if blocks[start.x].is_verbatim() and sel_end().x == start.x:
		insert_text(md, "")
		return
	if blocks[start.x].type == RichBlock.TABLE and sel_end().x == start.x:
		table_paste(md)
		return
	var res := RichMarkdown.parse(md, links)
	var list: Array[RichBlock] = res["blocks"]
	if list.is_empty():
		insert_text(md.replace("\n", " "), "")
		return
	# spaces around the pasted text are part of it
	var lead := md.length() - md.strip_edges(true, false).length()
	var trail := md.length() - md.strip_edges(false, true).length()
	var ws := md.substr(0, lead)
	if list[0].type == RichBlock.P and not ws.contains("\n") and not ws.is_empty():
		list[0] = list[0].with_insert(0, ws)
	ws = md.substr(md.length() - trail)
	var li := list.size() - 1
	if list[li].type == RichBlock.P and not ws.contains("\n") and not ws.is_empty():
		list[li] = list[li].with_insert(list[li].length(), ws)
	insert_blocks(list)


## Insert blocks at the caret: a leading paragraph merges into the current block, the text after
## the caret is appended to the last inserted text block.
func insert_blocks(list: Array[RichBlock]) -> void:
	if list.is_empty():
		return
	var r := _removed_selection()
	var at: int = r[0]
	var pos: Vector2i = r[3]
	var cur: RichBlock = (r[2] as Array[RichBlock])[0]
	var nb: Array[RichBlock] = list.duplicate()
	nb[0] = nb[0].dup() if nb[0].type != RichBlock.LI else nb[0]
	nb[0].gap = -1
	var out: Array[RichBlock] = []
	if cur.is_void() or cur.is_verbatim() or cur.type == RichBlock.TABLE:
		out.append(cur)
		out.append_array(nb)
		var tail_n := out.size()
		out.append_array((r[2] as Array[RichBlock]).slice(1))
		_replace(at, r[1], out, Vector2i(at + tail_n - 1, out[tail_n - 1].length()))
		return
	var left := cur.part(0, pos.y)
	var right := cur.part(pos.y, cur.length())
	right.gap = -1
	if nb[0].type == RichBlock.P and (not left.text.is_empty() or nb.size() == 1):
		out.append(left.with_append(nb[0]))
		nb.remove_at(0)
	elif not left.text.is_empty():
		out.append(left)
	else:
		nb[0].gap = cur.gap
	out.append_array(nb)
	var li := out.size() - 1
	var nc := Vector2i(at + li, out[li].length())
	if not right.text.is_empty():
		if out[li].is_inline() and out[li].type != RichBlock.TABLE:
			out[li] = out[li].with_append(right)
		else:
			out.append(right)
	out.append_array((r[2] as Array[RichBlock]).slice(1))
	_replace(at, r[1], out, nc)


## Insert a horizontal rule after the current block.
func insert_rule() -> void:
	var bi := sel_end().x
	var cur := blocks[bi]
	var out: Array[RichBlock] = []
	if cur.type == RichBlock.P and cur.text.is_empty():
		var hr := RichBlock.make(RichBlock.HR)
		hr.gap = cur.gap
		out.append(hr)
		out.append(RichBlock.make(RichBlock.P))
		_replace(bi, 1, out, Vector2i(bi + 1, 0))
	else:
		out.append(cur)
		out.append(RichBlock.make(RichBlock.HR))
		out.append(RichBlock.make(RichBlock.P))
		_replace(bi, 1, out, Vector2i(bi + 2, 0))


## Insert a verbatim Markdown block (e.g. a table template) after the current block.
func insert_raw(text: String) -> void:
	var bi := sel_end().x
	var cur := blocks[bi]
	var raw := RichBlock.make(RichBlock.RAW, text.strip_edges())
	var out: Array[RichBlock] = []
	if cur.type == RichBlock.P and cur.text.is_empty():
		raw.gap = cur.gap
		out.append(raw)
		_replace(bi, 1, out, Vector2i(bi, raw.length()))
	else:
		out.append(cur)
		out.append(raw)
		_replace(bi, 1, out, Vector2i(bi + 1, raw.length()))

# ====================================================================== tables (wave 12, N10)

## Cell rectangle Rect2i(col, row, w, h) spanned by offsets `from` / `to` of TABLE block `bi`.
func table_rect(bi: int, from: int, to: int) -> Rect2i:
	var b := blocks[bi]
	var cols := maxi(b.cols, 1)
	var k1 := b.cell_at(from)
	var k2 := b.cell_at(to)
	var c0 := mini(k1 % cols, k2 % cols)
	var c1 := maxi(k1 % cols, k2 % cols)
	var r0 := mini(k1 / cols, k2 / cols)
	var r1 := maxi(k1 / cols, k2 / cols)
	return Rect2i(c0, r0, c1 - c0 + 1, r1 - r0 + 1)


## Cell indices of a rectangle of TABLE block `bi`.
func table_rect_cells(bi: int, rect: Rect2i) -> PackedInt32Array:
	var b := blocks[bi]
	var cols := maxi(b.cols, 1)
	var out := PackedInt32Array()
	for r in range(rect.position.y, rect.end.y):
		for c in range(rect.position.x, rect.end.x):
			var k := r * cols + c
			if k < b.cell_count():
				out.append(k)
	return out


## The selected cell rectangle when the selection covers several cells of one table, else Rect2i() (size 0).
func table_selection() -> Rect2i:
	if anchor.x != caret.x or anchor == caret or blocks[caret.x].type != RichBlock.TABLE:
		return Rect2i()
	var b := blocks[caret.x]
	if b.cell_at(anchor.y) == b.cell_at(caret.y):
		return Rect2i()
	return table_rect(caret.x, anchor.y, caret.y)


## (column, row) of the cell at `p` (-1, -1 when `p` is not in a table).
func table_cell(p: Vector2i) -> Vector2i:
	p = clamp_pos(p)
	var b := blocks[p.x]
	if b.type != RichBlock.TABLE:
		return Vector2i(-1, -1)
	var k := b.cell_at(p.y)
	return Vector2i(k % maxi(b.cols, 1), k / maxi(b.cols, 1))


## Offset range of cell (col, row) of TABLE block `bi`.
func table_cell_range(bi: int, col: int, row: int) -> Vector2i:
	var b := blocks[bi]
	return b.cell_range(row * maxi(b.cols, 1) + col)


# [cleared copy, offset of the rectangle's first cell] — every cell of `rect` emptied.
func _table_cleared(b: RichBlock, rect: Rect2i) -> Array:
	var cells := RichTable.cells_of(b)
	var cols := maxi(b.cols, 1)
	for r in range(rect.position.y, rect.end.y):
		for c in range(rect.position.x, rect.end.x):
			var k := r * cols + c
			if k < cells.size():
				cells[k] = RichTable.empty_cell()
	var nb := RichTable._rebuilt(b, cells, cols, b.aligns)
	return [nb, nb.cell_range(rect.position.y * cols + rect.position.x).x]


## Insert a table (`cols` columns, a header + `rows` body rows) after the caret's block — an empty paragraph there is
## replaced; a table at the end of the document gets an empty paragraph after it. The caret selects the first header
## cell. One undo step.
func insert_table(cols: int, rows: int, headers: Array = []) -> void:
	var tb := RichTable.to_block(RichTable.make(cols, rows, headers), links)
	var bi := sel_end().x
	var cur := blocks[bi]
	var out: Array[RichBlock] = []
	var at := bi
	if cur.type == RichBlock.P and cur.text.is_empty():
		tb.gap = cur.gap
		out.append(tb)
	else:
		out.append(cur)
		out.append(tb)
		at = bi + 1
	if bi == blocks.size() - 1:
		out.append(RichBlock.make(RichBlock.P))
	var c0 := tb.cell_range(0)
	_replace(bi, 1, out, Vector2i(at, c0.y), "", Vector2i(at, c0.x))


## Tab (dir 1) / Shift+Tab (dir -1) in a table: selects the text of the next / previous cell; Tab in the last cell
## appends a row (one undo step). -> false when the caret is not in a table.
func table_tab(dir: int) -> bool:
	var bi := caret.x
	var b := blocks[bi]
	if b.type != RichBlock.TABLE:
		return false
	var k := b.cell_at(caret.y) + (1 if dir >= 0 else -1)
	if k < 0:
		return true
	if k >= b.cell_count():
		var nb := RichTable.insert_row(b, b.row_count())
		var one: Array[RichBlock] = [nb]
		var r := nb.cell_range(k)
		_replace(bi, 1, one, Vector2i(bi, r.x))
		return true
	var cr := b.cell_range(k)
	select(Vector2i(bi, cr.x), Vector2i(bi, cr.y))
	return true


## Enter in a table: the same column of the next row (end of its text); in the last row a new row is appended
## (one undo step).
func table_enter() -> void:
	var bi := caret.x
	var b := blocks[bi]
	if b.type != RichBlock.TABLE:
		return
	var cell := table_cell(caret)
	var cols := maxi(b.cols, 1)
	if cell.y + 1 < b.row_count():
		set_caret(Vector2i(bi, b.cell_range((cell.y + 1) * cols + cell.x).y))
		return
	var nb := RichTable.insert_row(b, b.row_count())
	var one: Array[RichBlock] = [nb]
	_replace(bi, 1, one, Vector2i(bi, nb.cell_range((cell.y + 1) * cols + cell.x).x))


# Rows / columns the caret (or a cell selection) covers: Rect2i(col, row, w, h).
func _table_target() -> Rect2i:
	var rect := table_selection()
	if rect.size != Vector2i.ZERO:
		return rect
	var c := table_cell(caret)
	return Rect2i(c, Vector2i.ONE)


## Insert a row above (below = false) / below the caret's row (or the selected rows). One undo step.
func table_insert_row(below: bool) -> void:
	var bi := caret.x
	if blocks[bi].type != RichBlock.TABLE:
		return
	var t := _table_target()
	var at := t.end.y if below else t.position.y
	var nb := RichTable.insert_row(blocks[bi], at)
	var one: Array[RichBlock] = [nb]
	_replace(bi, 1, one, Vector2i(bi, nb.cell_range(at * maxi(nb.cols, 1) + t.position.x).x))


## Insert a column left (right = false) / right of the caret's column (or the selected columns). One undo step.
func table_insert_col(right: bool) -> void:
	var bi := caret.x
	if blocks[bi].type != RichBlock.TABLE:
		return
	var t := _table_target()
	var at := t.end.x if right else t.position.x
	var nb := RichTable.insert_col(blocks[bi], at)
	var one: Array[RichBlock] = [nb]
	_replace(bi, 1, one, Vector2i(bi, nb.cell_range(t.position.y * nb.cols + at).x))


## Delete the caret's row (or the selected rows); never the last one (-> false). One undo step.
func table_delete_rows() -> bool:
	var bi := caret.x
	var b := blocks[bi]
	if b.type != RichBlock.TABLE:
		return false
	var t := _table_target()
	if t.size.y >= b.row_count():
		return false
	var nb := b
	for i in t.size.y:
		nb = RichTable.delete_row(nb, t.position.y)
	var row := mini(t.position.y, nb.row_count() - 1)
	var one: Array[RichBlock] = [nb]
	_replace(bi, 1, one, Vector2i(bi, nb.cell_range(row * maxi(nb.cols, 1) + t.position.x).y))
	return true


## Delete the caret's column (or the selected columns); never the last one (-> false). One undo step.
func table_delete_cols() -> bool:
	var bi := caret.x
	var b := blocks[bi]
	if b.type != RichBlock.TABLE:
		return false
	var t := _table_target()
	if t.size.x >= maxi(b.cols, 1):
		return false
	var nb := b
	for i in t.size.x:
		nb = RichTable.delete_col(nb, t.position.x)
	var col := mini(t.position.x, nb.cols - 1)
	var one: Array[RichBlock] = [nb]
	_replace(bi, 1, one, Vector2i(bi, nb.cell_range(t.position.y * nb.cols + col).y))
	return true


## Alignment (RichTable.LEFT / CENTER / RIGHT / NONE) of the caret's column (or the selected columns). One undo step.
func table_set_align(a: int) -> void:
	var bi := caret.x
	var b := blocks[bi]
	if b.type != RichBlock.TABLE:
		return
	var t := _table_target()
	var nb := b
	for c in range(t.position.x, t.end.x):
		nb = RichTable.set_align(nb, c, a)
	if nb.aligns == b.aligns:
		return
	var one: Array[RichBlock] = [nb]
	_replace(bi, 1, one, caret, "", anchor)


## Alignment of the caret's column (RichTable.NONE outside a table).
func table_align() -> int:
	var b := blocks[caret.x]
	if b.type != RichBlock.TABLE:
		return RichTable.NONE
	var c := table_cell(caret).x
	return b.aligns[c] if c < b.aligns.size() else RichTable.NONE


## Remove table block `bi` (one undo step; the caret goes to the block after it).
func table_delete(bi: int) -> void:
	if bi < 0 or bi >= blocks.size() or blocks[bi].type != RichBlock.TABLE:
		return
	var none: Array[RichBlock] = []
	if blocks.size() == 1 or (bi == blocks.size() - 1):
		var p := RichBlock.make(RichBlock.P)
		p.gap = blocks[bi].gap
		none.append(p)
	_replace(bi, 1, none, Vector2i(bi, 0))


## "Edit as Markdown": table block `bi` becomes a verbatim Markdown block (its exact source while untouched), caret
## inside. When the caret leaves it, `restore_table` turns it back into a table. One undo step.
func table_to_markdown(bi: int) -> void:
	if bi < 0 or bi >= blocks.size() or blocks[bi].type != RichBlock.TABLE:
		return
	var b := blocks[bi]
	var raw := RichBlock.make(RichBlock.RAW, RichMarkdown.block_md(b, links, indent_unit))
	raw.gap = b.gap
	var one: Array[RichBlock] = [raw]
	_replace(bi, 1, one, Vector2i(bi, 0))


## A verbatim block `bi` that holds exactly one GFM table becomes a table block again — silently: no undo step, the
## Markdown stays byte-identical (the table keeps the text as its source). -> true when converted.
func restore_table(bi: int) -> bool:
	if bi < 0 or bi >= blocks.size() or blocks[bi].type != RichBlock.RAW:
		return false
	var raw := blocks[bi]
	if not RichTable.is_table(raw.text):
		return false
	var res := RichMarkdown.parse(raw.text, links)
	var list: Array[RichBlock] = res["blocks"]
	if list.size() != 1 or list[0].type != RichBlock.TABLE or maxi(list[0].gap, 0) != 0 or not str(res["trailing"]).is_empty():
		return false
	var tb := list[0]
	tb.src = raw.text
	tb.has_src = true
	tb.gap = raw.gap
	blocks[bi] = tb
	revision += 1
	anchor = clamp_pos(anchor)
	caret = clamp_pos(caret)
	changed.emit(bi, 1, 1)
	return true


## Paste into a table: a GFM table or tab-separated cells (spreadsheets) fill the cells from the caret's cell (or the
## selected rectangle's first cell) and grow the table; Markdown after a pasted table is inserted as blocks after this
## table; other text goes into the cell (line breaks become <br>). One undo step.
func table_paste(md: String) -> void:
	var bi := sel_start().x
	var b := blocks[bi]
	if b.type != RichBlock.TABLE:
		return
	md = md.replace("\r\n", "\n").replace("\r", "\n")
	var grid: Array = []
	var trimmed := md.strip_edges()
	# table-fix: Markdown that STARTS with a table fills the cells; whatever follows the table (paragraphs, headings,
	# more tables …) is inserted as blocks after this table, in the same undo step — nothing is dropped
	var after: Array[RichBlock] = []
	if RichTable.is_table(trimmed):
		var res0 := RichMarkdown.parse(trimmed, links)
		var parsed_blocks: Array[RichBlock] = res0["blocks"]
		if not parsed_blocks.is_empty() and parsed_blocks[0].type == RichBlock.TABLE:
			var pt := parsed_blocks[0]
			var pcells := RichTable.cells_of(pt)
			for r in pt.row_count():
				grid.append(pcells.slice(r * pt.cols, (r + 1) * pt.cols))
			after = parsed_blocks.slice(1)
			if not after.is_empty():
				# freshly parsed, not in the document yet: a blank line keeps the first one apart from the table
				after[0].gap = maxi(after[0].gap, 1)
	if grid.is_empty() and RichTable.is_tsv(md):
		for row: PackedStringArray in RichTable.parse_tsv(md):
			var cells: Array = []
			for v in row:
				var z := PackedInt32Array()
				z.resize(v.length())
				cells.append([v, z, z.duplicate()])
			grid.append(cells)
	if grid.is_empty():
		# plain / inline Markdown into the cell
		var r := _removed_selection()
		var cur: RichBlock = (r[2] as Array[RichBlock])[0]
		var pos: Vector2i = r[3]
		var src := trimmed if trimmed.contains("\n") else md
		var parsed := RichMarkdown.parse_inline(src.replace("\n", "<br>"), links)
		var nb := RichTable.splice(cur, pos.y, parsed[0], parsed[1], parsed[2])
		var one: Array[RichBlock] = [nb]
		_replace(bi, 1, one, Vector2i(bi, pos.y + (parsed[0] as String).length()))
		return
	var rect := table_selection()
	var at := table_cell(sel_start()) if rect.size == Vector2i.ZERO else rect.position
	var res := RichTable.put_grid(b, at.y, at.x, grid)
	var nb2: RichBlock = res[0]
	var one2: Array[RichBlock] = [nb2]
	var nc := Vector2i(bi, nb2.cell_range(int(res[1])).y)
	if not after.is_empty():
		# the rest of the clipboard lands after the table; the caret goes to its end (like any block paste)
		one2.append_array(after)
		var last := one2.size() - 1
		nc = Vector2i(bi + last, one2[last].length())
	_replace(bi, 1, one2, nc)

# ====================================================================== images (notesimg, wave 9)

## Insert an image block. target = link target as written into the Markdown (relative, URL-encoded) or, with
## wiki = true, the file of an Obsidian embed. at = insertion index (the block goes BEFORE block `at`;
## -1 = after the caret's block; an empty paragraph there is replaced). The caret lands on the image, so
## several inserts in a row keep their order. One undo step. -> index of the new block.
func insert_image(target: String, alt: String = "", at: int = -1, wiki: bool = false, width: int = 0) -> int:
	var img := RichBlock.make(RichBlock.IMAGE)
	img.info = target
	img.alt = alt
	img.mark = "w" if wiki else ""
	img.width = maxi(0, width)
	var out: Array[RichBlock] = []
	if at < 0:
		var bi := sel_end().x
		var cur := blocks[bi]
		if cur.type == RichBlock.P and cur.text.is_empty():
			img.gap = cur.gap
			out.append(img)
			if bi == blocks.size() - 1:
				out.append(RichBlock.make(RichBlock.P))
			_replace(bi, 1, out, Vector2i(bi, 0))
			return bi
		at = bi + 1
	at = clampi(at, 0, blocks.size())
	if at < blocks.size() and blocks[at].type == RichBlock.P and blocks[at].text.is_empty():
		img.gap = blocks[at].gap
		out.append(img)
		if at == blocks.size() - 1:
			out.append(RichBlock.make(RichBlock.P))
		_replace(at, 1, out, Vector2i(at, 0))
		return at
	out.append(img)
	if at == blocks.size():
		out.append(RichBlock.make(RichBlock.P))
		var prev := blocks[at - 1]
		var keep: Array[RichBlock] = [prev]
		keep.append_array(out)
		_replace(at - 1, 1, keep, Vector2i(at, 0))
		return at
	var nxt := blocks[at]
	var both: Array[RichBlock] = [img, nxt]
	_replace(at, 1, both, Vector2i(at, 0))
	return at


## Change an image block (target, caption, Obsidian width / height; -1 = keep). One undo step.
func set_image(bi: int, target: String, alt: String, width: int = -1, height: int = -1) -> void:
	if bi < 0 or bi >= blocks.size() or blocks[bi].type != RichBlock.IMAGE:
		return
	var b := blocks[bi].dup()
	b.info = target
	b.alt = alt.replace("\n", " ")
	if width >= 0:
		b.width = width
	if height >= 0:
		b.height = height
	if b.same_as(blocks[bi]):
		return
	var one: Array[RichBlock] = [b]
	_replace(bi, 1, one, Vector2i(bi, 0))


## Move block `from` so that it ends up before the block that is now at index `to` (0..blocks.size()).
## One undo step; the caret follows the block. -> false when nothing moves.
func move_block(from: int, to: int) -> bool:
	if from < 0 or from >= blocks.size():
		return false
	to = clampi(to, 0, blocks.size())
	if to == from or to == from + 1:
		return false
	var lo := mini(from, to)
	var hi := maxi(from + 1, to)
	var seg: Array[RichBlock] = blocks.slice(lo, hi)
	var moved := seg[from - lo].dup()
	moved.gap = -1
	seg.remove_at(from - lo)
	var dest := (to - lo - 1) if to > from else (to - lo)
	seg.insert(dest, moved)
	_replace(lo, hi - lo, seg, Vector2i(lo + dest, 0))
	return true


## Remove block `bi` (one undo step). An emptied document keeps one paragraph.
func remove_block(bi: int) -> void:
	if bi < 0 or bi >= blocks.size():
		return
	var none: Array[RichBlock] = []
	if blocks.size() == 1:
		none.append(RichBlock.make(RichBlock.P))
	_replace(bi, 1, none, Vector2i(maxi(0, mini(bi, blocks.size() - 2)), 0))

# ====================================================================== formatting

## Toggle an inline style (RichBlock.BOLD / ITALIC / STRIKE / CODE_SPAN) on the selection, or for
## the next typed characters when nothing is selected.
func toggle_style(bit: int) -> void:
	if not has_selection():
		if blocks[caret.x].is_inline():
			typing_style = current_style() ^ bit
			selection_changed.emit()
		return
	var a := sel_start()
	var b := sel_end()
	var all := true
	var any := false
	for bi in range(a.x, b.x + 1):
		var blk := blocks[bi]
		if not blk.is_inline():
			continue
		for rg: Vector2i in _sel_ranges(bi, a, b):
			for k in range(rg.x, rg.y):
				if blk.st[k] & RichBlock.RAW_SPAN or blk.text[k] == RichBlock.CELL_SEP:
					continue
				any = true
				if not (blk.st[k] & bit):
					all = false
					break
			if not all:
				break
		if not all:
			break
	if not any:
		return
	var out: Array[RichBlock] = []
	for bi in range(a.x, b.x + 1):
		var blk := blocks[bi]
		if not blk.is_inline():
			out.append(blk)
			continue
		var rgs := _sel_ranges(bi, a, b)
		var nb: RichBlock = null
		for rg: Vector2i in rgs:
			for k in range(rg.x, rg.y):
				if blk.st[k] & RichBlock.RAW_SPAN or blk.text[k] == RichBlock.CELL_SEP:
					continue
				if nb == null:
					nb = blk.dup()
				nb.st[k] = (nb.st[k] & ~bit) if all else (nb.st[k] | bit)
		out.append(nb if nb != null else blk)
	_replace(a.x, b.x - a.x + 1, out, caret, "", anchor)


# Character ranges of block `bi` covered by the selection [a, b): one range, or for a selection over several cells of
# ONE table the full text of every cell in its rectangle.
func _sel_ranges(bi: int, a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var blk := blocks[bi]
	var from := a.y if bi == a.x else 0
	var to := b.y if bi == b.x else blk.length()
	var out: Array[Vector2i] = []
	if blk.type == RichBlock.TABLE and a.x == b.x and blk.cell_at(from) != blk.cell_at(to):
		var rect := table_rect(bi, from, to)
		for k in table_rect_cells(bi, rect):
			out.append(blk.cell_range(k))
		return out
	out.append(Vector2i(from, to))
	return out


## [from, to, link id] of the link around / next to offset `p.y` (id 0 = none).
func link_range_at(p: Vector2i) -> Array:
	p = clamp_pos(p)
	var b := blocks[p.x]
	var id := b.link_at(p.y)
	if id == 0 and p.y > 0:
		id = b.link_at(p.y - 1)
	if id == 0 or not b.is_inline():
		return [p.y, p.y, 0]
	var from := mini(p.y, b.length() - 1)
	if b.link_at(from) != id:
		from = p.y - 1
	var to := from + 1
	var lo := 0
	var hi := b.length()
	if b.type == RichBlock.TABLE:
		var cr := b.cell_range(b.cell_at(from))
		lo = cr.x
		hi = cr.y
	while from > lo and b.lk[from - 1] == id:
		from -= 1
	while to < hi and b.lk[to] == id:
		to += 1
	return [from, to, id]


## Target of the link at `p` ("" = none): {href, title, wiki, alias}.
func link_info_at(p: Vector2i) -> Dictionary:
	var r := link_range_at(p)
	if int(r[2]) == 0:
		return {}
	return links[r[2]]


## A linked text at the caret, then a space without the link. "[[Title]]" = a wiki link.
func insert_link(shown: String, href: String) -> void:
	if not blocks[caret.x].is_inline() or shown.is_empty():
		return
	delete_selection()
	var info := {"href": href, "title": "", "wiki": false, "alias": false}
	if href.begins_with("note:"):
		info = {"href": href.substr(5), "title": "", "wiki": true, "alias": shown != href.substr(5)}
	links.append(info)
	var id := links.size() - 1
	var b := blocks[caret.x]
	var style := _inherit_style(b, caret.y)
	var one: Array[RichBlock] = [b.with_insert(caret.y, shown, style, id).with_insert(caret.y + shown.length(), " ", style, 0)]
	_replace(caret.x, 1, one, Vector2i(caret.x, caret.y + shown.length() + 1))


## Set (or with an empty href remove) the link on the selection / on the link under the caret.
## Without a selection and outside a link the href is inserted as linked text.
## "[[Title]]" creates a wiki-link.
func set_link(href: String, title: String = "") -> void:
	href = href.strip_edges()
	var id := 0
	var info := {"href": href, "title": title, "wiki": false, "alias": false}
	if href.begins_with("[[") and href.ends_with("]]") and href.length() > 4:
		info = {"href": href.substr(2, href.length() - 4), "title": "", "wiki": true, "alias": true}
	if not href.is_empty():
		links.append(info)
		id = links.size() - 1
	var a := sel_start()
	var b := sel_end()
	if not has_selection():
		var r := link_range_at(caret)
		if int(r[2]) != 0:
			a = Vector2i(caret.x, r[0])
			b = Vector2i(caret.x, r[1])
		elif id == 0 or not blocks[caret.x].is_inline():
			return
		else:
			var shown := str(info["href"])
			var one: Array[RichBlock] = [blocks[caret.x].with_insert(caret.y, shown, _inherit_style(blocks[caret.x], caret.y), id)]
			_replace(caret.x, 1, one, Vector2i(caret.x, caret.y + shown.length()))
			return
	var out: Array[RichBlock] = []
	for bi in range(a.x, b.x + 1):
		var blk := blocks[bi]
		if not blk.is_inline():
			out.append(blk)
			continue
		var nb: RichBlock = null
		for rg: Vector2i in _sel_ranges(bi, a, b):
			for k in range(rg.x, rg.y):
				if not (blk.st[k] & RichBlock.RAW_SPAN) and blk.text[k] != RichBlock.CELL_SEP:
					if nb == null:
						nb = blk.dup()
					nb.lk[k] = id
		out.append(nb if nb != null else blk)
	_replace(a.x, b.x - a.x + 1, out, caret, "", anchor)


## Convert the blocks touched by the selection. Applying the type they already have turns them
## back into paragraphs. `list` is a RichBlock list kind for LI.
func set_block(type: int, level: int = 0, list: int = RichBlock.BULLET) -> void:
	var a := sel_start()
	var b := sel_end()
	var same := true
	var has_table := false
	var only_tables := true
	for bi in range(a.x, b.x + 1):
		if blocks[bi].type == RichBlock.TABLE:
			has_table = true
		elif not blocks[bi].is_void():
			only_tables = false
	# a table is never turned into another block (and never merged into a code block / quote)
	if only_tables or (has_table and (type == RichBlock.CODE or type == RichBlock.QUOTE)):
		return
	for bi in range(a.x, b.x + 1):
		var blk := blocks[bi]
		if blk.is_void() or blk.type == RichBlock.TABLE:
			continue
		if blk.type != type or (type == RichBlock.H and blk.level != level) or (type == RichBlock.LI and blk.list != list):
			same = false
			break
	var target := RichBlock.P if same else type
	var out: Array[RichBlock] = []
	if target == RichBlock.CODE or target == RichBlock.QUOTE:
		# several blocks become ONE code block / quote with one line per block
		var merged: RichBlock = null
		var texts := 0
		for bi in range(a.x, b.x + 1):
			var blk := blocks[bi]
			if blk.is_void():
				continue
			texts += 1
			if merged == null:
				merged = blk.with_type(target)
			else:
				merged = merged.with_insert(merged.length(), "\n").with_append(blk)
		if merged == null:
			return
		merged.info = blocks[a.x].info if blocks[a.x].type == RichBlock.CODE else ""
		out.append(merged)
		var nc := Vector2i(a.x, merged.length()) if texts > 1 else Vector2i(a.x, caret.y)
		var na := nc if texts > 1 else Vector2i(a.x, anchor.y)
		_replace(a.x, b.x - a.x + 1, out, nc, "", na)
		return
	for bi in range(a.x, b.x + 1):
		var blk := blocks[bi]
		if blk.is_void() or blk.type == RichBlock.TABLE:
			out.append(blk)
			continue
		var lvl := level
		if target == RichBlock.LI:
			lvl = blk.level if blk.type == RichBlock.LI else 0
		elif target == RichBlock.P:
			lvl = 0
		var nb := blk.with_type(target, lvl, list)
		if target == RichBlock.LI and blk.type == RichBlock.LI and list == RichBlock.NUMBER:
			nb.num = 1
		if target == RichBlock.LI and bi > a.x:
			nb.gap = -1
		out.append(nb)
	_replace(a.x, b.x - a.x + 1, out, caret, "", anchor)


## Indent (+1) / outdent (-1) the list items in the selection. Returns false if nothing changed.
func indent(delta: int) -> bool:
	var a := sel_start()
	var b := sel_end()
	var out: Array[RichBlock] = []
	var any := false
	for bi in range(a.x, b.x + 1):
		var blk := blocks[bi]
		if blk.type != RichBlock.LI:
			out.append(blk)
			continue
		var max_level := 0
		var prev: RichBlock = out[out.size() - 1] if not out.is_empty() else (blocks[bi - 1] if bi > 0 else null)
		if prev != null and prev.type == RichBlock.LI:
			max_level = mini(prev.level + 1, MAX_LIST_LEVEL)
		var lvl := clampi(blk.level + delta, 0, max_level if delta > 0 else MAX_LIST_LEVEL)
		if lvl == blk.level:
			out.append(blk)
			continue
		var nb := blk.dup()
		nb.level = lvl
		out.append(nb)
		any = true
	if any:
		_replace(a.x, b.x - a.x + 1, out, caret, "", anchor)
	return any


## Toggle the checkbox of a task list item.
func toggle_check(bi: int) -> void:
	if bi < 0 or bi >= blocks.size():
		return
	var blk := blocks[bi]
	if blk.type != RichBlock.LI or blk.list != RichBlock.TASK:
		return
	var nb := blk.dup()
	nb.checked = not blk.checked
	if blk.has_src:
		nb.src = blk.src
		nb.has_src = true
	var one: Array[RichBlock] = [nb]
	_replace(bi, 1, one, caret, "", anchor)


## State for toolbars: {bold, italic, strike, code, link: bool, href: String, block: String}.
## block: "p" | "h1".."h6" | "bullet" | "number" | "task" | "quote" | "code" | "raw" | "hr" | "image".
func format_state() -> Dictionary:
	var style := 0
	var blk := blocks[caret.x]
	if has_selection():
		var a := sel_start()
		var b := sel_end()
		style = RichBlock.STYLE_MASK
		var any := false
		for bi in range(a.x, mini(b.x, a.x + 200) + 1):
			var sb := blocks[bi]
			if not sb.is_inline():
				continue
			for rg: Vector2i in _sel_ranges(bi, a, b):
				for k in range(rg.x, rg.y):
					if sb.text[k] == RichBlock.CELL_SEP:
						continue
					style &= sb.st[k]
					any = true
			if style == 0:
				break
		if not any:
			style = 0
		blk = blocks[a.x]
	else:
		style = current_style()
	var info := link_info_at(caret)
	var name := "p"
	match blk.type:
		RichBlock.H:
			name = "h%d" % blk.level
		RichBlock.LI:
			name = ["bullet", "number", "task"][blk.list]
		RichBlock.QUOTE:
			name = "quote"
		RichBlock.CODE:
			name = "code"
		RichBlock.RAW:
			name = "raw"
		RichBlock.HR:
			name = "hr"
		RichBlock.IMAGE:
			name = "image"
		RichBlock.TABLE:
			name = "table"
	return {
		"bold": (style & RichBlock.BOLD) != 0,
		"italic": (style & RichBlock.ITALIC) != 0,
		"strike": (style & RichBlock.STRIKE) != 0,
		"code": (style & RichBlock.CODE_SPAN) != 0,
		"link": not info.is_empty(),
		"href": str(info.get("href", "")),
		"block": name,
	}

# ====================================================================== autoformat

## Markdown shortcuts while typing. Call after insert_text() of the single character `ch`.
## Returns true when something was converted (its own undo step: undo gives the typed text back).
func autoformat(ch: String) -> bool:
	if has_selection():
		return false
	var bi := caret.x
	var off := caret.y
	var b := blocks[bi]
	var one: Array[RichBlock] = []
	if b.type != RichBlock.P and b.type != RichBlock.LI and b.type != RichBlock.H and b.type != RichBlock.QUOTE and b.type != RichBlock.TABLE:
		return false
	var before := b.text.substr(0, off)
	var cell_start := b.cell_range(b.cell_at(off)).x if b.type == RichBlock.TABLE else 0
	if ch == " " and (b.type == RichBlock.P or (b.type == RichBlock.LI and b.list == RichBlock.BULLET)) and off <= 10 and not before.contains("\n"):
		var nb: RichBlock = null
		var m: RegExMatch
		if b.type == RichBlock.P:
			m = RichMarkdown._rx("af_h", "^(#{1,6}) $").search(before)
			if m != null:
				nb = b.with_remove(0, off).with_type(RichBlock.H, m.get_string(1).length())
			elif before == "- " or before == "* " or before == "+ ":
				nb = b.with_remove(0, off).with_type(RichBlock.LI, 0, RichBlock.BULLET)
			elif before == "> ":
				nb = b.with_remove(0, off).with_type(RichBlock.QUOTE)
			else:
				m = RichMarkdown._rx("af_num", "^(\\d{1,9})([.)]) $").search(before)
				if m != null:
					nb = b.with_remove(0, off).with_type(RichBlock.LI, 0, RichBlock.NUMBER)
					nb.num = int(m.get_string(1))
					nb.mark = m.get_string(2)
		if nb == null:
			m = RichMarkdown._rx("af_task", "^\\[([ xX]?)\\] $").search(before)
			if m != null:
				nb = b.with_remove(0, off).with_type(RichBlock.LI, b.level if b.type == RichBlock.LI else 0, RichBlock.TASK)
				nb.checked = m.get_string(1).to_lower() == "x"
		if nb != null:
			break_undo()
			one.append(nb)
			_replace(bi, 1, one, Vector2i(bi, 0), "auto")
			return true
		return false
	if b.type == RichBlock.P and off == b.length():
		if ch == "`" and b.text == "```":
			break_undo()
			var code := RichBlock.make(RichBlock.CODE)
			code.gap = b.gap
			one.append(code)
			_replace(bi, 1, one, Vector2i(bi, 0), "auto")
			return true
		if ch == "-" and b.text == "---":
			break_undo()
			var hr := RichBlock.make(RichBlock.HR)
			hr.gap = b.gap
			one.append(hr)
			one.append(RichBlock.make(RichBlock.P))
			_replace(bi, 1, one, Vector2i(bi + 1, 0), "auto")
			return true
	# ---- inline
	var ls := maxi(before.rfind("\n") + 1, cell_start)
	var line := before.substr(ls)
	var patterns: Array = []
	match ch:
		"*":
			patterns = [["af_b", "\\*\\*([^*\\s](?:[^*]*[^*\\s])?)\\*\\*$", RichBlock.BOLD, 2], ["af_i", "(?<!\\*)\\*([^*\\s](?:[^*]*[^*\\s])?)\\*$", RichBlock.ITALIC, 1]]
		"_":
			patterns = [["af_b2", "(?<![\\w_])__([^_\\s](?:[^_]*[^_\\s])?)__$", RichBlock.BOLD, 2], ["af_i2", "(?<![\\w_])_([^_\\s](?:[^_]*[^_\\s])?)_$", RichBlock.ITALIC, 1]]
		"~":
			patterns = [["af_s", "~~([^~\\s](?:[^~]*[^~\\s])?)~~$", RichBlock.STRIKE, 2]]
		"`":
			patterns = [["af_c", "`([^`]+)`$", RichBlock.CODE_SPAN, 1]]
		")":
			var lm := RichMarkdown._rx("af_link", "(?<!!)\\[([^\\]\\[]+)\\]\\(([^)\\s]+)\\)$").search(line)
			if lm != null and _plain_range(b, ls + lm.get_start(), off):
				var s0 := ls + lm.get_start()
				var label := lm.get_string(1)
				links.append({"href": lm.get_string(2), "title": "", "wiki": false, "alias": false})
				var nb2 := b.with_remove(s0 + 1 + label.length(), off).with_remove(s0, s0 + 1)
				for k in range(s0, s0 + label.length()):
					nb2.lk[k] = links.size() - 1
				break_undo()
				one.append(nb2)
				_replace(bi, 1, one, Vector2i(bi, s0 + label.length()), "auto")
				typing_style = 0
				return true
		"]":
			var wm := RichMarkdown._rx("af_wiki", "(?<!!)\\[\\[([^\\]\\[|]+)(?:\\|([^\\]\\[]+))?\\]\\]$").search(line)
			if wm != null and _plain_range(b, ls + wm.get_start(), off):
				var s1 := ls + wm.get_start()
				var has_alias := not wm.get_string(2).is_empty()
				var shown := wm.get_string(2) if has_alias else wm.get_string(1)
				links.append({"href": wm.get_string(1), "title": "", "wiki": true, "alias": has_alias})
				var nb3 := b.with_remove(s1, off).with_insert(s1, shown, 0, links.size() - 1)
				break_undo()
				one.append(nb3)
				_replace(bi, 1, one, Vector2i(bi, s1 + shown.length()), "auto")
				typing_style = 0
				return true
	for p: Array in patterns:
		var m2 := RichMarkdown._rx(p[0], p[1]).search(line)
		if m2 == null:
			continue
		var s2 := ls + m2.get_start()
		if not _plain_range(b, s2, off):
			continue
		var mark: int = p[3]
		var inner := m2.get_string(1)
		var keep_style := b.style_at(s2 + mark)
		var nb4 := b.with_remove(off - mark, off).with_remove(s2, s2 + mark)
		for k in range(s2, s2 + inner.length()):
			nb4.st[k] |= int(p[2])
		break_undo()
		one.append(nb4)
		_replace(bi, 1, one, Vector2i(bi, s2 + inner.length()), "auto")
		typing_style = keep_style & ~int(p[2])
		return true
	return false


# No code / raw characters in [from, to) of the block?
func _plain_range(b: RichBlock, from: int, to: int) -> bool:
	for k in range(from, to):
		if b.st[k] & (RichBlock.CODE_SPAN | RichBlock.RAW_SPAN):
			return false
	return true
