class_name RichTable
extends RefCounted
## GitHub-flavoured Markdown tables for the rich-text editor (wave 12, N10: a real TABLE block).
##
## Model: a table is ONE RichBlock of type TABLE. Its `text` holds every cell's text row-major, joined by
## RichBlock.CELL_SEP; `st` / `lk` carry inline formatting per character like a paragraph, `cols` the column count and
## `aligns` the alignment per column. Row 0 is the header. A "\n" inside a cell is a `<br>`.
##
## Storage stays GFM pipe text: a table that was never edited is written back from its source lines (byte-identical);
## an edited table is rewritten by `to_markdown` (outer pipes, `\|` for every pipe in a cell, `<br>` for line breaks,
## the delimiter row from `aligns`). Every function here is pure: blocks are immutable, the operations return copies.
##
## Cell splitting (`split_row`, also used by Markdown.to_bbcode and MdHtml) honours `\|` and pipes inside code spans.

const LEFT := 0
const CENTER := 1
const RIGHT := 2
## No colon in the delimiter row ("---"): rendered like LEFT, written back as "---".
const NONE := 3

const SEP := RichBlock.CELL_SEP

static var _sep_rx: RegEx


## Parses a Markdown table. Returns {} when `text` is not a table, else
## {rows: Array (row = Array of cells {text: String, off: int}), align: Array[int], cols: int}.
## Row 0 is the header; the delimiter row is not part of `rows`. `off` = offset of the cell's
## trimmed text inside `text`. A cell's `text` has `\|` already turned into `|`.
static func parse(text: String) -> Dictionary:
	var lines := text.split("\n")
	if lines.size() < 2 or not lines[0].contains("|"):
		return {}
	var sep := lines[1].strip_edges()
	if not is_delimiter_row(sep):
		return {}
	var align: Array[int] = []
	for c: Dictionary in _cells(lines[1], 0):
		var s := str(c["text"])
		if s.begins_with(":") and s.ends_with(":") and s.length() > 1:
			align.append(CENTER)
		elif s.ends_with(":"):
			align.append(RIGHT)
		elif s.begins_with(":"):
			align.append(LEFT)
		else:
			align.append(NONE)
	var rows: Array = []
	var off := 0
	for li in lines.size():
		var line: String = lines[li]
		if li != 1:
			# table-fix: the same extent as the block parser (blank line, no pipe, another block's start)
			if li > 1 and RichMarkdown.ends_table(line):
				break
			rows.append(_cells(line, off))
		off += line.length() + 1
	var cols := align.size()
	for r: Array in rows:
		cols = maxi(cols, r.size())
	while align.size() < cols:
		align.append(NONE)
	return {"rows": rows, "align": align, "cols": cols}


static func is_table(text: String) -> bool:
	return not parse(text).is_empty()


## "| --- | :-: |" (stripped line).
static func is_delimiter_row(line: String) -> bool:
	var sep := line.strip_edges()
	if not sep.contains("-") or not sep.contains("|"):
		return false
	if _sep_rx == null:
		_sep_rx = RegEx.create_from_string("^\\|?\\s*:?-+:?\\s*(\\|\\s*:?-+:?\\s*)*\\|?$")
	return _sep_rx.search(sep) != null


## Cell texts of one table row (trimmed; `\|` -> `|`; pipes inside code spans do not split).
static func split_row(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	for c: Dictionary in _cells(line, 0):
		out.append(str(c["text"]))
	return out


## Cells of one row: splits on "|" outside backtick code spans and not escaped with "\".
static func _cells(line: String, base: int) -> Array:
	var out: Array = []
	var n := line.length()
	var i := 0
	# skip leading whitespace and an optional leading pipe
	while i < n and (line[i] == " " or line[i] == "\t"):
		i += 1
	if i < n and line[i] == "|":
		i += 1
	var start := i
	var ticks := 0
	while i <= n:
		var at_end := i == n
		var ch := "" if at_end else line[i]
		# a backslash escapes the next character; inside a code span only `\|` (GFM's table-level escape) — a
		# backslash before anything else is literal there, so `` `C:\` `` still closes its span (table-fix)
		if not at_end and ch == "\\" and i + 1 < n and (ticks == 0 or line[i + 1] == "|"):
			i += 2
			continue
		if not at_end and ch == "`":
			var run := 0
			while i < n and line[i] == "`":
				run += 1
				i += 1
			if ticks == 0:
				# a code span only when a closing run of the same length follows
				if _closing_run(line, i, run) >= 0:
					ticks = run
			elif ticks == run:
				ticks = 0
			continue
		if at_end or (ch == "|" and ticks == 0):
			var raw := line.substr(start, i - start)
			var lead := raw.length() - raw.strip_edges(true, false).length()
			var cell := raw.strip_edges()
			# a trailing pipe ends the row: no empty cell after it
			if not (at_end and cell.is_empty() and not out.is_empty() and line.strip_edges().ends_with("|")):
				out.append({"text": cell.replace("\\|", "|"), "off": base + start + lead})
			start = i + 1
		i += 1
	return out


static func _closing_run(line: String, from: int, run: int) -> int:
	var j := from
	var n := line.length()
	while j < n:
		j = line.find("`", j)
		if j < 0:
			return -1
		var k := j
		while k < n and line[k] == "`":
			k += 1
		if k - j == run:
			return j
		j = k
	return -1


## Markdown for a new table with `cols` columns and `rows` body rows; header cells get `headers`.
static func make(cols: int, rows: int, headers: Array = []) -> String:
	cols = maxi(cols, 1)
	var head := PackedStringArray()
	var dash := PackedStringArray()
	var body := PackedStringArray()
	for c in cols:
		head.append(str(headers[c]) if c < headers.size() else "")
		dash.append("---")
		body.append("")
	var lines := PackedStringArray(["| " + " | ".join(head) + " |", "| " + " | ".join(dash) + " |"])
	for r in maxi(rows, 1):
		lines.append("| " + " | ".join(body) + " |")
	return "\n".join(lines)

# ====================================================================== block model

## TABLE block of a GFM table (`links` receives the links of the cells), null when `text` is not a table.
## The caller sets `src` / `has_src` (the parser does, so an untouched table is written back byte-identically).
static func to_block(text: String, links: Array) -> RichBlock:
	var t := parse(text)
	if t.is_empty():
		return null
	var cols := int(t["cols"])
	var cells: Array = []
	for row: Array in t["rows"]:
		for c in cols:
			var src := str((row[c] as Dictionary)["text"]) if c < row.size() else ""
			cells.append(RichMarkdown.parse_inline(src, links))
	var al := PackedInt32Array()
	for a: int in t["align"]:
		al.append(a)
	return build(cells, cols, al)


## TABLE block from cells [text, st, lk] (row-major; missing cells of the last row are added empty).
static func build(cells: Array, cols: int, aligns: PackedInt32Array) -> RichBlock:
	cols = maxi(cols, 1)
	var list := cells.duplicate()
	if list.is_empty():
		list.append(empty_cell())
	while list.size() % cols != 0:
		list.append(empty_cell())
	var parts := PackedStringArray()
	var st := PackedInt32Array()
	var lk := PackedInt32Array()
	for k in list.size():
		var c: Array = list[k]
		var t := (str(c[0]) as String).replace(SEP, "")
		parts.append(t)
		var cs: PackedInt32Array = c[1]
		var cl: PackedInt32Array = c[2]
		if cs.size() != t.length():
			cs = PackedInt32Array()
			cs.resize(t.length())
			cl = cs.duplicate()
		st.append_array(cs)
		lk.append_array(cl)
		if k < list.size() - 1:
			st.append(0)
			lk.append(0)
	var b := RichBlock.make_inline(RichBlock.TABLE, SEP.join(parts), st, lk)
	b.cols = cols
	var al := aligns.duplicate()
	al.resize(cols)
	for c in range(aligns.size(), cols):
		al[c] = NONE
	b.aligns = al
	return b


static func empty_cell() -> Array:
	return ["", PackedInt32Array(), PackedInt32Array()]


## [text, st, lk] of every cell of a TABLE block (row-major).
static func cells_of(b: RichBlock) -> Array:
	var out: Array = []
	for k in b.cell_count():
		var r := b.cell_range(k)
		out.append([b.text.substr(r.x, r.y - r.x), b.st.slice(r.x, r.y), b.lk.slice(r.x, r.y)])
	return out


## GFM pipe text of a TABLE block (no trailing newline).
static func to_markdown(b: RichBlock, links: Array) -> String:
	var cells := cells_of(b)
	var cols := maxi(b.cols, 1)
	var lines := PackedStringArray()
	var rows := int(ceil(float(cells.size()) / cols))
	for r in rows:
		var row := PackedStringArray()
		for c in cols:
			var k := r * cols + c
			var cell: Array = cells[k] if k < cells.size() else empty_cell()
			row.append(cell_md(cell[0], cell[1], cell[2], links))
		lines.append("| " + " | ".join(row) + " |")
		if r == 0:
			var dash := PackedStringArray()
			for c in cols:
				dash.append(delimiter(b.aligns[c] if c < b.aligns.size() else NONE))
			lines.append("| " + " | ".join(dash) + " |")
	return "\n".join(lines)


## Markdown of one cell: inline Markdown, line breaks as `<br>`, every pipe escaped.
static func cell_md(text: String, st: PackedInt32Array, lk: PackedInt32Array, links: Array) -> String:
	var md := RichMarkdown.inline_md(text, st, lk, links, true)
	return md.replace("\n", "<br>").replace("|", "\\|")


static func delimiter(a: int) -> String:
	match a:
		LEFT:
			return ":---"
		CENTER:
			return ":---:"
		RIGHT:
			return "---:"
	return "---"

# ====================================================================== structural operations (pure)

## Copy with an empty row inserted before row `at` (0..rows).
static func insert_row(b: RichBlock, at: int) -> RichBlock:
	var cells := cells_of(b)
	var cols := maxi(b.cols, 1)
	at = clampi(at, 0, b.row_count())
	for c in cols:
		cells.insert(at * cols, empty_cell())
	return _rebuilt(b, cells, cols, b.aligns)


## Copy without row `r` (the last remaining row is never removed).
static func delete_row(b: RichBlock, r: int) -> RichBlock:
	if b.row_count() <= 1:
		return b
	var cells := cells_of(b)
	var cols := maxi(b.cols, 1)
	r = clampi(r, 0, b.row_count() - 1)
	for c in cols:
		cells.remove_at(r * cols)
	return _rebuilt(b, cells, cols, b.aligns)


## Copy with an empty column inserted before column `at` (0..cols).
static func insert_col(b: RichBlock, at: int) -> RichBlock:
	var cells := cells_of(b)
	var cols := maxi(b.cols, 1)
	at = clampi(at, 0, cols)
	var out: Array = []
	for k in cells.size():
		if k % cols == at:
			out.append(empty_cell())
		out.append(cells[k])
		if at == cols and k % cols == cols - 1:
			out.append(empty_cell())
	var al := b.aligns.duplicate()
	al.resize(cols)
	al.insert(at, NONE)
	return _rebuilt(b, out, cols + 1, al)


## Copy without column `c` (the last remaining column is never removed).
static func delete_col(b: RichBlock, c: int) -> RichBlock:
	var cols := maxi(b.cols, 1)
	if cols <= 1:
		return b
	c = clampi(c, 0, cols - 1)
	var cells := cells_of(b)
	var out: Array = []
	for k in cells.size():
		if k % cols != c:
			out.append(cells[k])
	var al := b.aligns.duplicate()
	al.resize(cols)
	al.remove_at(c)
	return _rebuilt(b, out, cols - 1, al)


static func set_align(b: RichBlock, c: int, a: int) -> RichBlock:
	var nb := b.dup()
	nb.aligns.resize(maxi(nb.cols, 1))
	if c >= 0 and c < nb.aligns.size():
		nb.aligns[c] = a
	return nb


## Copy without the characters of [from, to) — cell separators stay (the structure is never touched).
static func clear_range(b: RichBlock, from: int, to: int) -> RichBlock:
	from = clampi(from, 0, b.length())
	to = clampi(to, from, b.length())
	if from == to:
		return b
	var keep := ""
	var z := PackedInt32Array()
	for k in range(from, to):
		if b.text[k] == SEP:
			keep += SEP
			z.append(0)
	var nb := b.dup()
	nb.text = b.text.substr(0, from) + keep + b.text.substr(to)
	nb.st = b.st.slice(0, from) + z + b.st.slice(to)
	nb.lk = b.lk.slice(0, from) + z + b.lk.slice(to)
	return nb


## Copy with styled text inserted at offset `at` (separators / tabs in `text` become spaces).
static func splice(b: RichBlock, at: int, text: String, st: PackedInt32Array, lk: PackedInt32Array) -> RichBlock:
	text = text.replace(SEP, " ").replace("\t", " ")
	if st.size() != text.length():
		st = PackedInt32Array()
		st.resize(text.length())
	if lk.size() != text.length():
		lk = PackedInt32Array()
		lk.resize(text.length())
	at = clampi(at, 0, b.length())
	var nb := b.dup()
	nb.text = b.text.substr(0, at) + text + b.text.substr(at)
	nb.st = b.st.slice(0, at) + st + b.st.slice(at)
	nb.lk = b.lk.slice(0, at) + lk + b.lk.slice(at)
	return nb


## Puts `grid` (rows of cells [text, st, lk]) into the table with its top-left cell at (r0, c0); the table grows
## by rows / columns where needed. -> [new block, index of the last cell written].
static func put_grid(b: RichBlock, r0: int, c0: int, grid: Array) -> Array:
	var cells := cells_of(b)
	var cols := maxi(b.cols, 1)
	var al := b.aligns.duplicate()
	al.resize(cols)
	var need_cols := cols
	for row: Array in grid:
		need_cols = maxi(need_cols, c0 + row.size())
	if need_cols > cols:
		var out: Array = []
		for k in cells.size():
			out.append(cells[k])
			if k % cols == cols - 1:
				for e in need_cols - cols:
					out.append(empty_cell())
		cells = out
		for e in need_cols - cols:
			al.append(NONE)
		cols = need_cols
	while cells.size() < (r0 + grid.size()) * cols:
		cells.append(empty_cell())
	var last := r0 * cols + c0
	for i in grid.size():
		var row: Array = grid[i]
		for j in row.size():
			var k := (r0 + i) * cols + c0 + j
			var c: Array = row[j]
			cells[k] = [(str(c[0]) as String).replace(SEP, " ").replace("\t", " "), c[1], c[2]]
			last = k
	return [_rebuilt(b, cells, cols, al), last]


## A TABLE block holding the cells of rows r0..r1 and columns c0..c1 (row r0 becomes its header).
static func sub_table(b: RichBlock, r0: int, c0: int, r1: int, c1: int) -> RichBlock:
	var cells := cells_of(b)
	var cols := maxi(b.cols, 1)
	var out: Array = []
	for r in range(r0, r1 + 1):
		for c in range(c0, c1 + 1):
			var k := r * cols + c
			out.append(cells[k] if k < cells.size() else empty_cell())
	var al := PackedInt32Array()
	for c in range(c0, c1 + 1):
		al.append(b.aligns[c] if c < b.aligns.size() else NONE)
	return build(out, c1 - c0 + 1, al)


## Plain text of [from, to) of a TABLE block: cells separated by tabs, rows by newlines (TSV).
static func plain(b: RichBlock, from: int, to: int) -> String:
	from = clampi(from, 0, b.length())
	to = clampi(to, from, b.length())
	var cols := maxi(b.cols, 1)
	var k := b.cell_at(from)
	var out := ""
	var chunk := from
	for i in range(from, to):
		if b.text[i] == SEP:
			out += b.text.substr(chunk, i - chunk).replace("\n", " ") + ("\n" if k % cols == cols - 1 else "\t")
			chunk = i + 1
			k += 1
	return out + b.text.substr(chunk, to - chunk).replace("\n", " ")


## Tab-separated values (spreadsheets) -> rows of cell strings. Quoted fields ("a""b", embedded tabs / newlines)
## are understood; a trailing line break does not add an empty row.
static func parse_tsv(s: String) -> Array:
	s = s.replace("\r\n", "\n").replace("\r", "\n")
	if s.ends_with("\n"):
		s = s.substr(0, s.length() - 1)
	var rows: Array = []
	var row := PackedStringArray()
	var field := ""
	var i := 0
	var n := s.length()
	var at_start := true
	while i < n:
		var c := s[i]
		if at_start and c == "\"":
			# quoted field
			i += 1
			while i < n:
				if s[i] == "\"":
					if i + 1 < n and s[i + 1] == "\"":
						field += "\""
						i += 2
						continue
					i += 1
					break
				field += s[i]
				i += 1
			at_start = false
			continue
		if c == "\t":
			row.append(field)
			field = ""
			at_start = true
		elif c == "\n":
			row.append(field)
			rows.append(row)
			row = PackedStringArray()
			field = ""
			at_start = true
		else:
			field += c
			at_start = false
		i += 1
	row.append(field)
	rows.append(row)
	return rows


## Does pasted text look like spreadsheet cells (tab-separated)?
static func is_tsv(s: String) -> bool:
	return s.contains("\t")


static func _rebuilt(b: RichBlock, cells: Array, cols: int, aligns: PackedInt32Array) -> RichBlock:
	var nb := build(cells, cols, aligns)
	nb.gap = b.gap
	return nb
