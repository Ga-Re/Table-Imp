class_name RichMarkdown
extends RefCounted
## Markdown <-> RichBlock model for the rich-text editor.
##
##   var links: Array = [null]                       # link table, index = link id (0 = none)
##   var res := RichMarkdown.parse(md, links)        # {blocks: Array[RichBlock], trailing, indent}
##   var md2 := RichMarkdown.serialize(res.blocks, links, res.indent) + res.trailing
##
## Round trip contract:
##  * Every parsed block remembers its source text. `serialize()` emits that source verbatim for
##    blocks that were not edited, so an untouched document serializes byte-identically (apart from
##    CRLF -> LF) and an edit only rewrites the blocks it touched.
##  * Edited blocks (and `canonical = true`) are written in a canonical form: ATX headings, "-"
##    bullets, "**bold**", "*italic*", "~~strike~~", backslash escapes only where needed.
##  * GFM pipe tables become TABLE blocks (RichTable; wave 12) — untouched ones are written back from their source.
##  * Anything the model does not understand (HTML, footnote / reference definitions,
##    frontmatter, math blocks, indented code, nested content inside quotes or list items) becomes
##    a RAW block that is shown and edited as plain text and written back unchanged.
##
## Link table entries: {href: String, title: String, wiki: bool, alias: bool}.

const B := RichBlock.BOLD
const I := RichBlock.ITALIC
const S := RichBlock.STRIKE
const C := RichBlock.CODE_SPAN
const R := RichBlock.RAW_SPAN
const BIS := B | I | S
const U := RichBlock.UNDERLINE
const MK := RichBlock.MARK
const SUP := RichBlock.SUP
const SUB := RichBlock.SUB
## Inline HTML formatting tags rendered as formatting (tag -> style bit; 0 = transparent, e.g. <span>).
const HTML_STYLE := {"b": B, "strong": B, "i": I, "em": I, "s": S, "del": S, "strike": S, "u": U, "ins": U,
	"mark": MK, "sup": SUP, "sub": SUB, "span": 0, "code": C}
const _LINK_MARK := 1000

static var _re: Dictionary = {}


static func _rx(key: String, pattern: String) -> RegEx:
	var r: RegEx = _re.get(key)
	if r == null:
		r = RegEx.new()
		r.compile(pattern)
		_re[key] = r
	return r


static func _fence_rx() -> RegEx:
	return _rx("fence", "^( {0,3})(`{3,}|~{3,})(.*)$")


static func _heading_rx() -> RegEx:
	return _rx("atx", "^ {0,3}(#{1,6})(?:[ \\t]+(.*?))??(?:[ \\t]+#+)?[ \\t]*$")


static func _hr_rx() -> RegEx:
	return _rx("hr", "^ {0,3}([-*_])(?:[ \\t]*\\1){2,}[ \\t]*$")


static func _li_rx() -> RegEx:
	return _rx("li", "^([ \\t]*)([-*+]|\\d{1,9}[.)])(?:[ \\t]+(.*))?$")


static func _html_rx() -> RegEx:
	return _rx("html", "^ {0,3}<(?:/?[A-Za-z][A-Za-z0-9-]*(?:[\\s/>]|$)|!--|\\?|![A-Z])")


## HTML block start. A line that begins with an inline formatting tag (<b>, <u>, <mark>, <span …> …) and has
## more content is a paragraph (CommonMark: only a lone complete tag starts such an HTML block).
static func _is_html_block(line: String) -> bool:
	if _html_rx().search(line) == null:
		return false
	var fm := _fmt_tag_rx().search(line.strip_edges(true, false))
	if fm == null:
		var cm := _rx("fmtclose", "^</(b|strong|i|em|s|del|strike|u|ins|mark|sup|sub|span|code)>").search(line.strip_edges(true, false))
		if cm == null:
			return true
		return line.strip_edges() == cm.get_string(0)
	return line.strip_edges() == fm.get_string(0)


static func _def_rx() -> RegEx:
	return _rx("def", "^ {0,3}\\[[^\\]]+\\]:")


static func _image_rx() -> RegEx:
	return _rx("img", "^ {0,3}!\\[((?:\\\\.|[^\\]\\\\])*)\\]\\(\\s*(<[^>]*>|(?:[^()\\s]|\\([^()\\s]*\\))+)(?:\\s+(?:\"([^\"]*)\"|'([^']*)'))?\\s*\\)[ \\t]*$")


static func _embed_rx() -> RegEx:
	return _rx("embed", "^ {0,3}!\\[\\[([^\\]\\n]+)\\]\\][ \\t]*$")


static func _fmt_tag_rx() -> RegEx:
	return _rx("fmttag", "^<(b|strong|i|em|s|del|strike|u|ins|mark|sup|sub|span|code)(?:\\s+[^<>]*)?>|^<br\\s*/?>")


static func _inline_html_rx() -> RegEx:
	return _rx("ihtml", "^<(?:[A-Za-z][A-Za-z0-9+.-]*:[^\\s<>]*|[A-Za-z0-9._%+-]+@[^\\s<>]+|/?[A-Za-z][A-Za-z0-9-]*(?:\\s[^<>]*)?/?|!--.*?--)>")

# ====================================================================== parsing: blocks

## Parse a Markdown document. New links are appended to `links` (index 0 must exist and be null).
static func parse(md: String, links: Array) -> Dictionary:
	if links.is_empty():
		links.append(null)
	var norm := md.replace("\r\n", "\n").replace("\r", "\n")
	var lines := norm.split("\n")
	var blocks: Array[RichBlock] = []
	var n := lines.size()
	# trailing blank lines
	var end := n
	while end > 0 and lines[end - 1].strip_edges().is_empty():
		end -= 1
	var trailing := ""
	if end == 0:
		trailing = norm
	else:
		trailing = "\n".repeat(n - end)
	var indent_unit := ""
	var i := 0
	var gap := 0
	var stack: Array[int] = []      # indent widths of the open list levels
	var in_list := false
	while i < end:
		var line: String = lines[i]
		if line.strip_edges().is_empty():
			gap += 1
			i += 1
			continue
		var b: RichBlock = null
		var j := i + 1
		var m: RegExMatch
		var ind := _indent_width(line)
		var lm := _li_rx().search(line)
		if lm != null and _hr_rx().search(line) != null:
			lm = null
		# ---- frontmatter-like block at the very top
		if i == 0 and line == "---":
			var close := -1
			for k in range(1, end):
				if lines[k] == "---" or lines[k] == "...":
					close = k
					break
				if lines[k].strip_edges().is_empty() and k == 1:
					break
			if close > 0:
				b = _raw(lines, i, close + 1)
				j = close + 1
		if b == null and lm == null and ind >= 4 and not in_list:
			# indented code -> raw
			j = _take_indented(lines, i, end, 4)
			b = _raw(lines, i, j)
		if b == null and lm == null and in_list and ind >= 2:
			# further content of a list item (second paragraph, nested code ...) -> raw, list goes on
			j = _take_indented(lines, i, end, 2)
			b = _raw(lines, i, j)
			b.gap = gap
			blocks.append(b)
			gap = 0
			i = j
			continue
		if b == null:
			m = _fence_rx().search(line)
			if m != null and not (m.get_string(2)[0] == "`" and m.get_string(3).contains("`")):
				var fence := m.get_string(2)
				var pad := m.get_string(1).length()
				var body := PackedStringArray()
				var closer := _rx("fclose", "^ {0,3}([`~]{3,})[ \\t]*$")
				j = i + 1
				while j < end:
					var cm := closer.search(lines[j])
					if cm != null and cm.get_string(1)[0] == fence[0] and cm.get_string(1).length() >= fence.length():
						break
					body.append(_strip_indent(lines[j], pad))
					j += 1
				if j < end:
					j += 1
				b = RichBlock.make(RichBlock.CODE, "\n".join(body))
				b.info = m.get_string(3).strip_edges()
				_set_src(b, lines, i, j)
		if b == null:
			m = _heading_rx().search(line)
			if m != null:
				b = _inline_block(RichBlock.H, m.get_string(2), links)
				b.level = m.get_string(1).length()
				_set_src(b, lines, i, j)
		if b == null and _hr_rx().search(line) != null:
			b = RichBlock.make(RichBlock.HR)
			_set_src(b, lines, i, j)
		if b == null and line.strip_edges(true, false).begins_with(">") and ind < 4:
			var inner := PackedStringArray()
			j = i
			while j < end:
				var ql: String = lines[j]
				var qs := ql.strip_edges(true, false)
				if qs.begins_with(">"):
					qs = qs.substr(1)
					if qs.begins_with(" "):
						qs = qs.substr(1)
					inner.append(qs)
				elif not ql.strip_edges().is_empty() and not inner[inner.size() - 1].strip_edges().is_empty() and not _starts_block(lines, j, end, true):
					inner.append(qs)        # lazy continuation
				else:
					break
				j += 1
			var plain_quote := true
			for k in inner.size():
				if _quote_line_is_block(inner, k):
					plain_quote = false
					break
			if plain_quote:
				b = _inline_block(RichBlock.QUOTE, "\n".join(inner), links)
				_set_src(b, lines, i, j)
			else:
				b = _raw(lines, i, j)
		if b == null and lm != null:
			# ---- list item
			while not stack.is_empty() and stack[stack.size() - 1] > ind:
				stack.pop_back()
			if stack.is_empty() or stack[stack.size() - 1] < ind:
				if not stack.is_empty() and indent_unit.is_empty():
					var ws := lm.get_string(1)
					indent_unit = "\t" if ws.contains("\t") else " ".repeat(clampi(ind - stack[stack.size() - 1], 2, 4))
				stack.append(ind)
			var content := lm.get_string(3)
			var marker := lm.get_string(2)
			var parts := PackedStringArray([content])
			while j < end:
				var nl: String = lines[j]
				if nl.strip_edges().is_empty() or _starts_block(lines, j, end, true):
					break
				parts.append(nl.strip_edges(true, false))
				j += 1
			var body_src := "\n".join(parts)
			var kind := RichBlock.BULLET
			var checked := false
			var item_src := body_src
			if marker[0].is_valid_int():
				kind = RichBlock.NUMBER
			else:
				var tm := _rx("task", "^\\[([ xX])\\](?:[ \\t]+|$)").search(body_src)
				if tm != null:
					kind = RichBlock.TASK
					checked = tm.get_string(1) != " "
					item_src = body_src.substr(tm.get_end())
			b = _inline_block(RichBlock.LI, item_src, links)
			b.list = kind
			b.checked = checked
			if checked and body_src.begins_with("[X]"):
				b.info = "X"
			b.level = stack.size() - 1
			if kind == RichBlock.NUMBER:
				b.num = int(marker.substr(0, marker.length() - 1))
				b.mark = marker[marker.length() - 1]
			else:
				b.mark = marker
			b.src = item_src
			b.has_src = true
			b.gap = gap
			blocks.append(b)
			in_list = true
			gap = 0
			i = j
			continue
		if b == null and _is_html_block(line):
			j = _take_until_blank(lines, i, end)
			b = _raw(lines, i, j)
		if b == null and _is_table_at(lines, i, end):
			j = _take_table(lines, i, end)
			# wave 12 (N10): a real table block; written back from its source lines while untouched
			b = RichTable.to_block("\n".join(lines.slice(i, j)), links)
			if b != null:
				_set_src(b, lines, i, j)
			else:
				b = _raw(lines, i, j)
		if b == null and _def_rx().search(line) != null:
			j = _take_until_blank(lines, i, end)
			b = _raw(lines, i, j)
		if b == null and line.strip_edges().begins_with("$$"):
			j = i + 1
			if not (line.strip_edges().length() > 4 and line.strip_edges().ends_with("$$")):
				while j < end and not lines[j].strip_edges().ends_with("$$"):
					j += 1
				j = mini(j + 1, end)
			b = _raw(lines, i, j)
		if b == null:
			var single := i + 1 >= end or lines[i + 1].strip_edges().is_empty() or _starts_block(lines, i + 1, end, false)
			if single:
				m = _image_rx().search(line)
				if m != null:
					b = RichBlock.make(RichBlock.IMAGE)
					b.mark = ""
					_image_size(b, m.get_string(1).split("|"))
					b.alt = b.alt.replace("\\[", "[").replace("\\]", "]")
					b.info = m.get_string(2).trim_prefix("<").trim_suffix(">")
					b.title = m.get_string(3) if not m.get_string(3).is_empty() else m.get_string(4)
					_set_src(b, lines, i, j)
				else:
					m = _embed_rx().search(line)
					if m != null and _looks_like_image(m.get_string(1)):
						b = RichBlock.make(RichBlock.IMAGE)
						b.mark = "w"
						var parts := m.get_string(1).split("|")
						b.info = parts[0].strip_edges()
						_image_size(b, parts.slice(1))
						_set_src(b, lines, i, j)
		if b == null:
			# ---- paragraph (or setext heading)
			var plines := PackedStringArray([line.strip_edges(true, false)])
			var setext := 0
			while j < end:
				var pl: String = lines[j]
				if pl.strip_edges().is_empty():
					break
				var sm := _rx("setext", "^ {0,3}(=+|-+)[ \\t]*$").search(pl)
				if sm != null:
					setext = 1 if sm.get_string(1)[0] == "=" else 2
					j += 1
					break
				if _starts_block(lines, j, end, false):
					break
				plines.append(pl.strip_edges(true, false))
				j += 1
			if setext > 0:
				b = _inline_block(RichBlock.H, " ".join(plines).strip_edges(), links)
				b.level = setext
				b.mark = "="
				_set_src(b, lines, i, j)
			else:
				plines[plines.size() - 1] = plines[plines.size() - 1].strip_edges(false, true)
				b = _inline_block(RichBlock.P, "\n".join(plines), links)
				_set_src(b, lines, i, j)
		b.gap = gap
		blocks.append(b)
		gap = 0
		in_list = false
		stack.clear()
		i = j
	return {"blocks": blocks, "trailing": trailing, "indent": indent_unit if not indent_unit.is_empty() else "\t"}


static func _set_src(b: RichBlock, lines: PackedStringArray, from: int, to: int) -> void:
	b.src = "\n".join(lines.slice(from, to))
	b.has_src = true


static func _raw(lines: PackedStringArray, from: int, to: int) -> RichBlock:
	var b := RichBlock.make(RichBlock.RAW, "\n".join(lines.slice(from, to)))
	b.src = b.text
	b.has_src = true
	return b


static func _inline_block(type: int, src: String, links: Array) -> RichBlock:
	var r := parse_inline(src, links)
	return RichBlock.make_inline(type, r[0], r[1], r[2])


static func _indent_width(line: String) -> int:
	var w := 0
	for k in line.length():
		var c := line[k]
		if c == " ":
			w += 1
		elif c == "\t":
			w += 4 - (w % 4)
		else:
			break
	return w


static func _strip_indent(line: String, width: int) -> String:
	var k := 0
	while k < width and k < line.length() and line[k] == " ":
		k += 1
	return line.substr(k)


## End (exclusive) of a table whose header is line `from` (the delimiter row follows it). See `ends_table`.
static func _take_table(lines: PackedStringArray, from: int, end: int) -> int:
	var j := mini(from + 2, end)
	while j < end and not ends_table(lines[j]):
		j += 1
	return j


## Does `line` end a table that is open above it (table-fix, wave 12)? A blank line, a line without a pipe (what
## Markdown.to_bbcode always did) or the start of another block — heading, list item, quote, fence, horizontal rule,
## HTML block, `$$` (GFM: "the table is broken at the first empty line, or beginning of another block-level
## structure"). The rich parser, RichTable.parse (paste) and Markdown.to_bbcode use it, so they agree on the extent.
static func ends_table(line: String) -> bool:
	if line.strip_edges().is_empty() or not line.contains("|"):
		return true
	return _starts_block(PackedStringArray([line]), 0, 1, true) or _is_html_block(line)


static func _take_until_blank(lines: PackedStringArray, from: int, end: int) -> int:
	var j := from + 1
	while j < end and not lines[j].strip_edges().is_empty():
		j += 1
	return j


## Lines indented by >= `min_indent` (blank lines in between belong to the run).
static func _take_indented(lines: PackedStringArray, from: int, end: int, min_indent: int) -> int:
	var j := from + 1
	var last := j
	while j < end:
		if lines[j].strip_edges().is_empty():
			j += 1
			continue
		if _indent_width(lines[j]) < min_indent or (min_indent < 4 and _li_rx().search(lines[j]) != null):
			break
		j += 1
		last = j
	return last


static func _is_table_at(lines: PackedStringArray, i: int, end: int) -> bool:
	if i + 1 >= end or not lines[i].contains("|"):
		return false
	var sep := lines[i + 1].strip_edges()
	return sep.contains("|") and sep.contains("-") and _rx("tsep", "^\\|?\\s*:?-+:?\\s*(\\|\\s*:?-+:?\\s*)*\\|?$").search(sep) != null


## Caption and Obsidian size of an image from its pipe parts ("Caption|300" / "300x200" as the last part).
static func _image_size(b: RichBlock, parts: PackedStringArray) -> void:
	var list := Array(parts)
	b.width = 0
	b.height = 0
	if not list.is_empty():
		var sm := _rx("imgsize", "^\\s*(\\d{1,5})(?:x(\\d{1,5}))?\\s*$").search(str(list[list.size() - 1]))
		if sm != null:
			b.width = int(sm.get_string(1))
			b.height = int(sm.get_string(2)) if not sm.get_string(2).is_empty() else 0
			list.pop_back()
	b.alt = "|".join(PackedStringArray(list))


## Size suffix of an image block ("|300", "|300x200", "").
static func image_size_suffix(b: RichBlock) -> String:
	if b.width <= 0:
		return ""
	return "|%d" % b.width + ("x%d" % b.height if b.height > 0 else "")


static func _looks_like_image(target: String) -> bool:
	var ext := target.get_slice("|", 0).strip_edges().get_extension().to_lower()
	return ext in ["png", "jpg", "jpeg", "webp", "gif", "svg", "bmp", "tga", "avif"]


## Would line `i` start a new block (and so end a paragraph / list item text)?
## `in_list`: any list marker counts; otherwise CommonMark's rule (bullets with content, "1.").
static func _starts_block(lines: PackedStringArray, i: int, end: int, in_list: bool) -> bool:
	var line: String = lines[i]
	var st := line.strip_edges(true, false)
	if st.is_empty():
		return false
	var c := st[0]
	if c == ">":
		return true
	if c == "#" and _heading_rx().search(line) != null:
		return true
	if (c == "`" or c == "~") and _fence_rx().search(line) != null:
		return true
	if (c == "-" or c == "*" or c == "_") and _hr_rx().search(line) != null:
		return true
	if c == "-" or c == "*" or c == "+" or c.is_valid_int():
		var lm := _li_rx().search(line)
		if lm != null:
			if in_list:
				return true
			var marker := lm.get_string(2)
			if not lm.get_string(3).strip_edges().is_empty() and (not marker[0].is_valid_int() or marker.substr(0, marker.length() - 1) == "1"):
				return true
	if c == "$" and st.begins_with("$$"):
		return true
	if line.contains("|") and _is_table_at(lines, i, end):
		return true
	return false


static func _quote_line_is_block(inner: PackedStringArray, k: int) -> bool:
	var l: String = inner[k]
	if l.strip_edges().is_empty():
		return false
	if _indent_width(l) >= 4:
		return true
	if _li_rx().search(l) != null and not (l.strip_edges(true, false)[0].is_valid_int() and k > 0 and not inner[k - 1].strip_edges().is_empty() and not l.strip_edges().begins_with("1")):
		return true
	return _starts_block(inner, k, inner.size(), true)

# ====================================================================== parsing: inline

## Parse inline Markdown. Returns [text: String, st: PackedInt32Array, lk: PackedInt32Array].
static func parse_inline(src: String, links: Array) -> Array:
	var n := src.length()
	if n == 0 or _rx("special", "[\\\\`*_~\\[<]").search(src) == null:
		var z := PackedInt32Array()
		z.resize(n)
		return [src, z, z.duplicate()]
	var pieces := _scan(src, links, 0)
	_emphasis(pieces)
	return _flatten(pieces)


# piece = [text, style, link, delim_char, count, can_open, can_close, original_count]
static func _piece(text: String, style: int, link: int) -> Array:
	return [text, style, link, "", 0, false, false, 0]


static func _flatten(pieces: Array) -> Array:
	var parts := PackedStringArray()
	var st := PackedInt32Array()
	var lk := PackedInt32Array()
	for p: Array in pieces:
		var t: String = p[0]
		if p[3] != "":
			t = (p[3] as String).repeat(p[4])
		if t.is_empty():
			continue
		parts.append(t)
		var from := st.size()
		st.resize(from + t.length())
		lk.resize(from + t.length())
		if p[1] != 0 or p[2] != 0:
			for k in range(from, st.size()):
				st[k] = p[1]
				lk[k] = p[2]
	return ["".join(parts), st, lk]


static func _scan(s: String, links: Array, link_id: int) -> Array:
	var out: Array = []
	var special := _rx("special", "[\\\\`*_~\\[<]")
	var n := s.length()
	var i := 0
	var buf := ""
	while i < n:
		var sm := special.search(s, i)
		if sm == null:
			buf += s.substr(i)
			break
		var at := sm.get_start()
		if at > i:
			buf += s.substr(i, at - i)
			i = at
		var c := s[i]
		if c == "\\":
			if i + 1 < n and _is_punct(s[i + 1]):
				buf += s[i + 1]
				i += 2
			else:
				buf += c
				i += 1
			continue
		if c == "`":
			var run := _run_len(s, i)
			var close := _find_backticks(s, i + run, run)
			if close < 0:
				buf += s.substr(i, run)
				i += run
				continue
			var code := s.substr(i + run, close - i - run)
			if code.length() >= 2 and code.begins_with(" ") and code.ends_with(" ") and not code.strip_edges().is_empty():
				code = code.substr(1, code.length() - 2)
			if not buf.is_empty():
				out.append(_piece(buf, 0, link_id))
				buf = ""
			out.append(_piece(code, C, link_id))
			i = close + run
			continue
		if c == "[":
			var bang := buf.ends_with("!") and i > 0 and s[i - 1] == "!"
			if bang:
				var e := _image_end(s, i)
				if e > 0:
					buf = buf.substr(0, buf.length() - 1)
					if not buf.is_empty():
						out.append(_piece(buf, 0, link_id))
						buf = ""
					out.append(_piece(s.substr(i - 1, e - i + 1), R, link_id))
					i = e
					continue
			if link_id == 0 and i + 1 < n and s[i + 1] == "[":
				var e2 := s.find("]]", i + 2)
				var inner := s.substr(i + 2, e2 - i - 2) if e2 > 0 else ""
				if e2 > 0 and not inner.is_empty() and not inner.contains("\n") and not inner.contains("["):
					var target := inner
					var shown := inner
					var alias := false
					var bar := inner.find("|")
					if bar >= 0:
						target = inner.substr(0, bar)
						shown = inner.substr(bar + 1)
						alias = true
					if not shown.is_empty():
						if not buf.is_empty():
							out.append(_piece(buf, 0, link_id))
							buf = ""
						links.append({"href": target, "title": "", "wiki": true, "alias": alias})
						out.append(_piece(shown, 0, links.size() - 1))
						i = e2 + 2
						continue
			if link_id == 0:
				var j := _match_bracket(s, i)
				if j > i + 1 and j + 1 < n and s[j + 1] == "(":
					var k := _match_paren(s, j + 1)
					if k > 0:
						var dest := _split_dest(s.substr(j + 2, k - j - 2))
						if not buf.is_empty():
							out.append(_piece(buf, 0, link_id))
							buf = ""
						links.append({"href": dest[0], "title": dest[1], "wiki": false, "alias": false})
						var id := links.size() - 1
						var sub := _scan(s.substr(i + 1, j - i - 1), links, id)
						_emphasis(sub)
						for p: Array in sub:
							var t: String = p[0] if p[3] == "" else (p[3] as String).repeat(p[4])
							if not t.is_empty():
								out.append(_piece(t, p[1], id))
						i = k + 1
						continue
			buf += c
			i += 1
			continue
		if c == "<":
			# formatting tags (<b>, <i>, <u>, <mark>, <br> …): rendered as formatting, not as literal tags
			var fm := _fmt_tag_rx().search(s.substr(i, 200))
			if fm != null:
				var raw := fm.get_string(0)
				if fm.get_string(1).is_empty():                  # <br>
					if not buf.is_empty():
						out.append(_piece(buf, 0, link_id))
						buf = ""
					out.append(_piece("\n", 0, link_id))
					i += raw.length()
					continue
				var tag := fm.get_string(1).to_lower()
				var close := _find_close_tag(s, i + raw.length(), tag)
				if close >= 0:
					if not buf.is_empty():
						out.append(_piece(buf, 0, link_id))
						buf = ""
					var inner := s.substr(i + raw.length(), close - i - raw.length())
					if tag == "code":
						if not inner.is_empty():
							out.append(_piece(_unescape(inner), C, link_id))
					else:
						var bit: int = HTML_STYLE[tag]
						var sub := _scan(inner, links, link_id)
						_emphasis(sub)
						for p: Array in sub:
							var t: String = p[0] if p[3] == "" else (p[3] as String).repeat(p[4])
							if not t.is_empty():
								out.append(_piece(t, int(p[1]) | bit, p[2]))
					i = close + tag.length() + 3
					continue
			var hm := _inline_html_rx().search(s.substr(i, 400))
			if hm != null:
				if not buf.is_empty():
					out.append(_piece(buf, 0, link_id))
					buf = ""
				out.append(_piece(hm.get_string(), R, link_id))
				i += hm.get_end()
			else:
				buf += c
				i += 1
			continue
		# emphasis delimiters * _ ~
		var len := _run_len(s, i)
		if c == "~" and len != 2:
			buf += s.substr(i, len)
			i += len
			continue
		var prev := s[i - 1] if i > 0 else " "
		var next := s[i + len] if i + len < n else " "
		var prev_ws := _is_space(prev)
		var next_ws := _is_space(next)
		var prev_p := _is_punct(prev)
		var next_p := _is_punct(next)
		var left := not next_ws and (not next_p or prev_ws or prev_p)
		var right := not prev_ws and (not prev_p or next_ws or next_p)
		var can_open := left
		var can_close := right
		if c == "_":
			can_open = left and (not right or prev_p)
			can_close = right and (not left or next_p)
		if can_open or can_close:
			if not buf.is_empty():
				out.append(_piece(buf, 0, link_id))
				buf = ""
			out.append(["", 0, link_id, c, len, can_open, can_close, len])
		else:
			buf += s.substr(i, len)
		i += len
	if not buf.is_empty():
		out.append(_piece(buf, 0, link_id))
	return out


static func _emphasis(p: Array) -> void:
	var ci := 0
	while ci < p.size():
		var c: Array = p[ci]
		if c[3] != "" and c[6] and c[4] > 0:
			var found := -1
			var oi := ci - 1
			while oi >= 0:
				var o: Array = p[oi]
				if o[3] == c[3] and o[5] and o[4] > 0:
					var odd: bool = (o[6] or c[5]) and (int(o[7]) + int(c[7])) % 3 == 0 and not (int(o[7]) % 3 == 0 and int(c[7]) % 3 == 0)
					if not odd:
						found = oi
						break
				oi -= 1
			if found >= 0:
				var op: Array = p[found]
				var use := 2 if (op[4] >= 2 and c[4] >= 2) else 1
				var bit := B if use == 2 else I
				if c[3] == "~":
					use = 2
					bit = S
				for k in range(found + 1, ci):
					var mid: Array = p[k]
					mid[1] = int(mid[1]) | bit
					if mid[3] != "":
						mid[5] = false
						mid[6] = false
				op[4] = int(op[4]) - use
				c[4] = int(c[4]) - use
				if c[4] > 0:
					continue
		ci += 1


static func _run_len(s: String, i: int) -> int:
	var c := s[i]
	var j := i + 1
	while j < s.length() and s[j] == c:
		j += 1
	return j - i


## Index of the "</tag>" closing the tag opened before `from` (same-tag nesting aware), or -1.
static func _find_close_tag(s: String, from: int, tag: String) -> int:
	var depth := 0
	var j := from
	var open_rx := _rx("open_" + tag, "^<" + tag + "(?:\\s+[^<>]*)?>")
	while j < s.length():
		j = s.find("<", j)
		if j < 0:
			return -1
		if s.substr(j, tag.length() + 3).to_lower() == "</" + tag + ">":
			if depth == 0:
				return j
			depth -= 1
		elif open_rx.search(s.substr(j, 200)) != null:
			depth += 1
		j += 1
	return -1


static func _unescape(s: String) -> String:
	if not s.contains("&"):
		return s
	return s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&#39;", "'").replace("&nbsp;", " ").replace("&amp;", "&")


static func _find_backticks(s: String, from: int, run: int) -> int:
	var j := from
	var n := s.length()
	while j < n:
		j = s.find("`", j)
		if j < 0:
			return -1
		var l := _run_len(s, j)
		if l == run:
			return j
		j += l
	return -1


## Index of the "]" matching the "[" at `i` (or -1).
static func _match_bracket(s: String, i: int) -> int:
	var depth := 0
	var j := i
	var n := s.length()
	while j < n:
		var c := s[j]
		if c == "\\":
			j += 2
			continue
		if c == "`":
			var run := _run_len(s, j)
			var close := _find_backticks(s, j + run, run)
			j = close + run if close > 0 else j + run
			continue
		if c == "[":
			depth += 1
		elif c == "]":
			depth -= 1
			if depth == 0:
				return j
		j += 1
	return -1


## Index of the ")" matching the "(" at `i` (same line, or -1).
static func _match_paren(s: String, i: int) -> int:
	var depth := 0
	var j := i
	var n := s.length()
	var in_angle := false
	while j < n:
		var c := s[j]
		if c == "\n":
			return -1
		if c == "\\":
			j += 2
			continue
		if c == "<" and j == i + 1:
			in_angle = true
		elif c == ">" and in_angle:
			in_angle = false
		elif not in_angle:
			if c == "(":
				depth += 1
			elif c == ")":
				depth -= 1
				if depth == 0:
					return j
		j += 1
	return -1


## End index (exclusive) of an inline image / embed whose "[" is at `i` ("!" at i-1), or -1.
static func _image_end(s: String, i: int) -> int:
	if i + 1 < s.length() and s[i + 1] == "[":
		var e := s.find("]]", i + 2)
		return e + 2 if e > 0 and not s.substr(i, e - i).contains("\n") else -1
	var j := _match_bracket(s, i)
	if j > 0 and j + 1 < s.length() and s[j + 1] == "(":
		var k := _match_paren(s, j + 1)
		if k > 0:
			return k + 1
	return -1


static func _split_dest(dest: String) -> Array:
	var d := dest.strip_edges()
	var url := d
	var title := ""
	if d.begins_with("<"):
		var e := d.find(">")
		if e > 0:
			url = d.substr(1, e - 1)
			title = d.substr(e + 1).strip_edges()
	else:
		var sp := _rx("ws", "\\s").search(d)
		if sp != null:
			url = d.substr(0, sp.get_start())
			title = d.substr(sp.get_end()).strip_edges()
	if title.length() >= 2 and title[0] in ["\"", "'", "("]:
		title = title.substr(1, title.length() - 2)
	return [url, title]


static func _is_space(c: String) -> bool:
	return c == " " or c == "\n" or c == "\t" or c == " "


static func _is_punct(c: String) -> bool:
	var u := c.unicode_at(0)
	if u < 128:
		return (u >= 33 and u <= 47) or (u >= 58 and u <= 64) or (u >= 91 and u <= 96) or (u >= 123 and u <= 126)
	return (u >= 0x2010 and u <= 0x2027) or (u >= 0x2030 and u <= 0x205e) or u == 0xab or u == 0xbb or u == 0xa1 or u == 0xbf


static func _is_alnum(c: String) -> bool:
	return not _is_space(c) and not _is_punct(c)

# ====================================================================== serializing

## Display numbers of ordered list items (0 for everything else), one entry per block.
static func compute_numbers(blocks: Array[RichBlock]) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(blocks.size())
	var counters: Array[int] = []
	for i in blocks.size():
		var b := blocks[i]
		if b.type != RichBlock.LI:
			if not (b.type == RichBlock.P and b.text.is_empty()):
				counters.clear()
			continue
		var d := b.level
		while counters.size() > d + 1:
			counters.pop_back()
		while counters.size() < d + 1:
			counters.append(-1)
		if b.list == RichBlock.NUMBER:
			var v := counters[d] + 1 if counters[d] >= 0 else maxi(b.num, 0)
			counters[d] = v
			out[i] = v
		else:
			counters[d] = -1
	return out


## Markdown of the blocks (without trailing newline). `canonical` ignores the remembered source.
static func serialize(blocks: Array[RichBlock], links: Array, indent_unit: String = "\t", canonical: bool = false) -> String:
	var out := PackedStringArray()
	var nums := compute_numbers(blocks)
	var prev: RichBlock = null
	for i in blocks.size():
		var b := blocks[i]
		if b.type == RichBlock.P and b.text.is_empty():
			continue
		var chunk := block_md(b, links, indent_unit, canonical, nums[i])
		if prev == null:
			out.append("\n".repeat(maxi(b.gap, 0)) + chunk)
		else:
			out.append("\n".repeat(_gap(prev, b, nums[i], chunk) + 1) + chunk)
		prev = b
	return "".join(out)


## Blank lines between `prev` and `b`. `md` = b's Markdown (needed after a table).
static func _gap(prev: RichBlock, b: RichBlock, number: int, md: String = "") -> int:
	if prev.type == RichBlock.TABLE and b.gap == 0:
		# table-fix: a block that directly followed a table (it ended the table: heading, list, quote, a line without
		# a pipe …) stays directly after it, so an untouched note keeps its bytes — unless its first line would now
		# continue the table; then a blank line keeps it a block of its own
		return 0 if ends_table(md.get_slice("\n", 0)) else 1
	var both_li := prev.type == RichBlock.LI and b.type == RichBlock.LI
	var need := 1
	var setext := b.type == RichBlock.H and b.mark == "="
	if both_li or prev.type == RichBlock.H or prev.type == RichBlock.HR or prev.type == RichBlock.CODE or (b.type == RichBlock.H and not setext) or b.type == RichBlock.CODE:
		need = 0
	elif b.type == RichBlock.LI and prev.type == RichBlock.P and not b.text.is_empty() and (b.list != RichBlock.NUMBER or number == 1):
		need = 0        # a list item may directly follow a paragraph
	if b.gap >= 0:
		return maxi(b.gap, need)
	return 0 if both_li else 1


## Markdown of one block. `number` = display number for ordered list items.
static func block_md(b: RichBlock, links: Array, indent_unit: String = "\t", canonical: bool = false, number: int = 1) -> String:
	var keep := b.has_src and not canonical
	match b.type:
		RichBlock.RAW:
			return b.text
		RichBlock.LI:
			var marker := b.mark if b.mark in ["-", "*", "+"] else "-"
			if b.list == RichBlock.NUMBER:
				marker = str(number) + (b.mark if b.mark in [".", ")"] else ".")
			var pre := indent_unit.repeat(b.level)
			var body := b.src if keep else inline_md(b.text, b.st, b.lk, links)
			if not keep and b.list != RichBlock.TASK and _rx("task", "^\\[([ xX])\\](?:[ \\t]+|$)").search(body) != null:
				body = "\\" + body
			if b.list == RichBlock.TASK:
				body = (("[X] " if b.info == "X" else "[x] ") if b.checked else "[ ] ") + body
			if body.contains("\n"):
				body = body.replace("\n", "\n" + pre + " ".repeat(marker.length() + 1))
			return (pre + marker + " " + body).strip_edges(false, true)
	if keep:
		return b.src
	match b.type:
		RichBlock.TABLE:
			return RichTable.to_markdown(b, links)
		RichBlock.H:
			return "#".repeat(clampi(b.level, 1, 6)) + " " + inline_md(b.text, b.st, b.lk, links).replace("\n", " ")
		RichBlock.QUOTE:
			var ql := inline_md(b.text, b.st, b.lk, links).split("\n")
			for k in ql.size():
				ql[k] = ("> " + ql[k]) if not ql[k].is_empty() else ">"
			return "\n".join(ql)
		RichBlock.CODE:
			var fence := "```"
			while b.text.contains(fence):
				fence += "`"
			return fence + b.info + "\n" + b.text + "\n" + fence
		RichBlock.HR:
			return "---"
		RichBlock.IMAGE:
			if b.mark == "w":
				var inner := b.info
				if not b.alt.is_empty():
					inner += "|" + b.alt.replace("]", "").replace("\n", " ")
				return "![[%s]]" % (inner + image_size_suffix(b))
			var url := b.info
			if url.contains(" ") or url.contains("(") or url.contains(")"):
				url = "<" + url + ">"
			var title := ""
			if not b.title.is_empty():
				title = (" '%s'" % b.title) if b.title.contains("\"") else (" \"%s\"" % b.title)
			var alt := b.alt.replace("\n", " ").replace("[", "\\[").replace("]", "\\]")
			return "![%s](%s%s)" % [alt + image_size_suffix(b), url, title]
	return inline_md(b.text, b.st, b.lk, links)


## Inline Markdown of styled text (character range [from, to) of the arrays). `cell`: the text is a table cell
## (never at the start of a block: no escapes for "#", "-", "1." … at line starts).
static func inline_md(text: String, st: PackedInt32Array, lk: PackedInt32Array, links: Array, cell: bool = false) -> String:
	var n := text.length()
	if n == 0:
		return ""
	var plain := true
	for k in n:
		if st[k] != 0 or lk[k] != 0:
			plain = false
			break
	if plain:
		return _esc_plain(text, 0, n, not cell, cell)
	# --- normalise marks
	var m := st.duplicate()
	var l := lk.duplicate()
	for k in n:
		if m[k] & R:
			m[k] = R
		if l[k] >= links.size() or l[k] < 0 or (l[k] > 0 and links[l[k]] == null):
			l[k] = 0
	var k0 := 0
	while k0 < n:                      # wiki links: uniform style, no code
		var id := l[k0]
		if id > 0 and bool((links[id] as Dictionary).get("wiki", false)):
			var e := k0
			var common := BIS
			while e < n and l[e] == id:
				common &= m[e]
				e += 1
			for q in range(k0, e):
				m[q] = common
			k0 = e
		else:
			k0 += 1
	k0 = 0
	while k0 < n:                      # markers must hug non-space characters
		if _is_space(text[k0]) and not (m[k0] & (C | R)):
			var e := k0
			while e < n and _is_space(text[e]) and not (m[e] & (C | R)):
				e += 1
			var lft := (m[k0 - 1] & BIS) if k0 > 0 else 0
			var rgt := (m[e] & BIS) if e < n else 0
			for q in range(k0, e):
				m[q] = (m[q] & ~BIS) | (m[q] & lft & rgt)
			k0 = e
		else:
			k0 += 1
	# --- runs
	var runs: Array = []               # [start, end, style, link]
	var rs := 0
	for k in range(1, n + 1):
		if k == n or m[k] != m[rs] or l[k] != l[rs]:
			runs.append([rs, k, m[rs], l[rs]])
			rs = k
	# --- emit
	var out := ""
	var stack: Array[int] = []
	for ri in runs.size():
		var r: Array = runs[ri]
		var style: int = r[2]
		var link: int = r[3]
		var wiki := link > 0 and bool((links[link] as Dictionary).get("wiki", false))
		var want: Array[int] = []
		for bit: int in [B, I, S, U, MK, SUP, SUB]:
			if style & bit:
				want.append(bit)
		if link > 0 and not wiki:
			want.append(_LINK_MARK + link)
		var keep := stack.size()
		for si in stack.size():
			if not want.has(stack[si]):
				keep = si
				break
		while stack.size() > keep:
			out += _close_mark(stack.pop_back(), links)
		var to_open: Array = []
		for mk in want:
			if not stack.has(mk):
				to_open.append([_extent(runs, ri, mk), mk])
		to_open.sort_custom(func(a: Array, b: Array) -> bool:
			return a[0] > b[0] if a[0] != b[0] else a[1] < b[1])
		for o: Array in to_open:
			stack.append(o[1])
			out += _open_mark(o[1])
		var seg := text.substr(r[0], int(r[1]) - int(r[0]))
		if wiki:
			var info: Dictionary = links[link]
			var target := str(info.get("href", ""))
			if not bool(info.get("alias", false)) or target == seg or target.is_empty():
				out += "[[" + (seg if not bool(info.get("alias", false)) else target) + "]]"
			else:
				out += "[[" + target + "|" + seg + "]]"
		elif style & R:
			out += seg
		elif style & C:
			out += _code_span(seg)
		else:
			var bol: bool = not cell and (r[0] == 0 or text[int(r[0]) - 1] == "\n") and (out.is_empty() or out.ends_with("\n"))
			var esc_seg := _esc_plain(text, r[0], r[1], bol, cell)
			# notesgap-fix: inside a link label a bracket must be escaped, or the label ends early ("[a]b](url)")
			out += _esc_brackets(esc_seg) if link > 0 and not wiki else esc_seg
	while not stack.is_empty():
		out += _close_mark(stack.pop_back(), links)
	return out


## Escapes "[" / "]" that are not escaped yet (an even number of backslashes before them).
static func _esc_brackets(seg: String) -> String:
	if not seg.contains("[") and not seg.contains("]"):
		return seg
	var out := ""
	var bs := 0
	for c in seg:
		if (c == "[" or c == "]") and bs % 2 == 0:
			out += "\\"
		out += c
		bs = bs + 1 if c == "\\" else 0
	return out


static func _extent(runs: Array, from: int, mark: int) -> int:
	var c := 0
	for k in range(from, runs.size()):
		var r: Array = runs[k]
		var has := (int(r[3]) == mark - _LINK_MARK) if mark >= _LINK_MARK else (int(r[2]) & mark) != 0
		if not has:
			break
		c += 1
	return c


static func _open_mark(mark: int) -> String:
	match mark:
		B:
			return "**"
		I:
			return "*"
		S:
			return "~~"
		U:
			return "<u>"
		MK:
			return "<mark>"
		SUP:
			return "<sup>"
		SUB:
			return "<sub>"
	return "["


static func _close_mark(mark: int, links: Array) -> String:
	match mark:
		B:
			return "**"
		I:
			return "*"
		S:
			return "~~"
		U:
			return "</u>"
		MK:
			return "</mark>"
		SUP:
			return "</sup>"
		SUB:
			return "</sub>"
	var info: Dictionary = links[mark - _LINK_MARK]
	var href := str(info.get("href", ""))
	if href.contains(" ") or href.contains("(") or href.contains(")"):
		href = "<" + href + ">"
	var title := str(info.get("title", ""))
	if title.is_empty():
		return "](%s)" % href
	return "](%s \"%s\")" % [href, title.replace("\"", "'")]


static func _code_span(code: String) -> String:
	var longest := 0
	var cur := 0
	for k in code.length():
		if code[k] == "`":
			cur += 1
			longest = maxi(longest, cur)
		else:
			cur = 0
	var fence := "`".repeat(longest + 1)
	var pad := ""
	if code.begins_with("`") or code.ends_with("`") or (code.begins_with(" ") and code.ends_with(" ") and not code.strip_edges().is_empty()):
		pad = " "
	return fence + pad + code + pad + fence


## Escape plain text [a, b) of `full` so it reads back as literal text. `bol`: the output is at
## the start of a line when this run begins.
static func _esc_plain(full: String, a: int, b: int, bol: bool, cell: bool = false) -> String:
	var seg := full.substr(a, b - a)
	if _rx("escany", "[\\\\`*_~\\[<#>+\\-=0-9\\n]").search(seg) == null:
		return seg
	var n := full.length()
	var out := ""
	var esc_at := -1
	var chunk_from := a
	for j in range(a, b):
		var c := full[j]
		var rep := ""
		var at_bol := not cell and ((j == a and bol) or (j > a and full[j - 1] == "\n"))
		var forced := false
		if at_bol and c != "\n":
			var eol := full.find("\n", j)
			var rest := full.substr(j, (eol if eol >= 0 else n) - j)
			if _rx("bol", "^(#{1,6}(?=[ \\t]|$)|[-+*](?=[ \\t]|$)|>|`{3,}|~{3,}|=+[ \\t]*$|([-_*])(?:[ \\t]*\\2){2,}[ \\t]*$)").search(rest) != null:
				forced = true
			else:
				var om := _rx("bolnum", "^(\\d{1,9})[.)](?=[ \\t]|$)").search(rest)
				if om != null:
					esc_at = j + om.get_string(1).length()
		if forced or j == esc_at:
			rep = "\\" + c
		elif c == "\\":
			if j + 1 < n and _is_punct(full[j + 1]):
				rep = "\\\\"
		elif c == "`":
			rep = "\\`"
		elif c == "*" or c == "_":
			var prev := full[j - 1] if j > 0 else " "
			var next := full[j + 1] if j + 1 < n else " "
			var both_ws := _is_space(prev) and _is_space(next)
			var intraword := c == "_" and _is_alnum(prev) and _is_alnum(next)
			if not both_ws and not intraword:
				rep = "\\" + c
		elif c == "~":
			if (j + 1 < n and full[j + 1] == "~") or (j > 0 and full[j - 1] == "~"):
				rep = "\\~"
		elif c == "[":
			if j + 1 < n and full[j + 1] == "[":
				rep = "\\["
			elif _rx("linklike", "^\\[[^\\]\\n]*\\]\\(").search(full.substr(j, 300)) != null:
				rep = "\\["
		elif c == "<":
			if _inline_html_rx().search(full.substr(j, 400)) != null:
				rep = "\\<"
		if not rep.is_empty():
			out += full.substr(chunk_from, j - chunk_from) + rep
			chunk_from = j + 1
	return out + full.substr(chunk_from, b - chunk_from)
