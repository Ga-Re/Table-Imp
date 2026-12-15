class_name MdHtml
extends RefCounted
## Best-effort Markdown <-> HTML conversion for the Apple Notes path (Notes stores bodies as HTML).
##
##   MdHtml.to_html(md)        Markdown -> simple HTML (div/br, h1-h6, b/i/s/code, a, ul/ol, blockquote, pre, table, hr)
##   MdHtml.to_markdown(html)  HTML -> Markdown (unknown tags are dropped, their text is kept)
##
## The supported subset round-trips: to_markdown(to_html(md)) == md for normalized input.

static var _re: Dictionary = {}

const _ENTITIES := {"amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "hellip": "…", "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "euro": "€", "laquo": "«", "raquo": "»", "bdquo": "„", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’", "copy": "©", "deg": "°"}


static func _rx(key: String, pattern: String) -> RegEx:
	if not _re.has(key):
		var r := RegEx.new()
		r.compile(pattern)
		_re[key] = r
	return _re[key]

# ================================================================ Markdown -> HTML

static func to_html(md: String) -> String:
	var lines := md.replace("\r\n", "\n").split("\n")
	var out := PackedStringArray()
	var para := PackedStringArray()
	var lists: Array[String] = []
	var i := 0
	while i < lines.size():
		var line: String = lines[i]
		var st := line.strip_edges()
		# fenced code
		if st.begins_with("```"):
			_end_para(out, para)
			_end_lists(out, lists)
			var code := PackedStringArray()
			i += 1
			while i < lines.size() and not lines[i].strip_edges().begins_with("```"):
				code.append(esc(lines[i]))
				i += 1
			i += 1
			out.append("<pre>%s</pre>" % "\n".join(code))
			continue
		var lm := _rx("li", "^(\\s*)([-*+]|\\d+[.)])\\s+(.*)$").search(line)
		if lm == null and not lists.is_empty():
			_end_lists(out, lists)
		if st.is_empty():
			_end_para(out, para)
			out.append("<div><br></div>")
			i += 1
			continue
		# table
		if st.begins_with("|") and i + 1 < lines.size() and _is_table_sep(lines[i + 1]):
			_end_para(out, para)
			var rows: Array = [_cells(st)]
			i += 2
			while i < lines.size() and lines[i].strip_edges().begins_with("|"):
				rows.append(_cells(lines[i].strip_edges()))
				i += 1
			var tb := "<table>"
			for r in rows.size():
				tb += "<tr>"
				for cell in rows[r]:
					tb += ("<th>%s</th>" if r == 0 else "<td>%s</td>") % inline_html(cell, true)
				tb += "</tr>"
			out.append(tb + "</table>")
			continue
		var hm := _rx("h", "^(#{1,6})\\s+(.*)$").search(st)
		if hm:
			_end_para(out, para)
			var lvl := hm.get_string(1).length()
			out.append("<h%d>%s</h%d>" % [lvl, inline_html(hm.get_string(2)), lvl])
			i += 1
			continue
		if _rx("hr", "^(-{3,}|\\*{3,}|_{3,})$").search(st):
			_end_para(out, para)
			out.append("<hr>")
			i += 1
			continue
		if st.begins_with(">"):
			_end_para(out, para)
			var quote := PackedStringArray()
			while i < lines.size() and lines[i].strip_edges().begins_with(">"):
				quote.append(inline_html(lines[i].strip_edges().substr(1).strip_edges()))
				i += 1
			out.append("<blockquote>%s</blockquote>" % "<br>".join(quote))
			continue
		if lm:
			_end_para(out, para)
			var depth := 1 + lm.get_string(1).replace("\t", "  ").length() / 2
			var tag := "ol" if lm.get_string(2)[0].is_valid_int() else "ul"
			var body := lm.get_string(3)
			if body.begins_with("[ ] "):
				body = "☐ " + body.substr(4)
			elif body.begins_with("[x] ") or body.begins_with("[X] "):
				body = "☑ " + body.substr(4)
			depth = mini(depth, lists.size() + 1)
			var html := ""
			while lists.size() > depth:
				html += "</li></%s>" % lists.pop_back()
			if lists.size() == depth and lists.back() == tag:
				html += "</li><li>"
			else:
				if lists.size() == depth:
					html += "</li></%s>" % lists.pop_back()
				while lists.size() < depth:
					lists.append(tag)
					html += "<%s><li>" % tag
			out.append(html + inline_html(body))
			i += 1
			continue
		para.append(inline_html(line.strip_edges()))
		i += 1
	_end_para(out, para)
	_end_lists(out, lists)
	return "".join(out)


static func _end_para(out: PackedStringArray, para: PackedStringArray) -> void:
	if para.is_empty():
		return
	out.append("<div>%s</div>" % "<br>".join(para))
	para.clear()


static func _end_lists(out: PackedStringArray, lists: Array[String]) -> void:
	var html := ""
	while not lists.is_empty():
		html += "</li></%s>" % lists.pop_back()
	if not html.is_empty():
		out.append(html)


static func esc(s: String) -> String:
	return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


## Inline Markdown -> HTML for one line. `cell`: a table cell, where `<br>` is the line break (table-fix, wave 12:
## the rich editor writes ⇧Enter in a cell as `<br>`; it was exported as visible "&lt;br&gt;" text).
static func inline_html(text: String, cell: bool = false) -> String:
	var keep: Array[String] = []
	var s := text
	s = _stash(s, _rx("code", "`([^`]+)`"), keep, func(m: RegExMatch) -> String: return "<code>%s</code>" % esc(m.get_string(1)))
	if cell:
		s = _stash(s, _rx("cellbr", "<br\\s*/?>"), keep, func(_m: RegExMatch) -> String: return "<br>")
	s = _stash(s, _rx("img", "!\\[([^\\]]*)\\]\\(([^)]+)\\)"), keep, func(m: RegExMatch) -> String: return esc(m.get_string(1)))
	s = _stash(s, _rx("wiki", "\\[\\[([^\\]]+)\\]\\]"), keep, func(m: RegExMatch) -> String: return esc(m.get_string(0)))
	s = _stash(s, _rx("link", "\\[([^\\]]+)\\]\\(([^)\\s]+)[^)]*\\)"), keep, func(m: RegExMatch) -> String:
		return "<a href=\"%s\">%s</a>" % [m.get_string(2).replace("\"", "%22"), esc(m.get_string(1))])
	s = esc(s)
	s = _rx("b1", "\\*\\*(.+?)\\*\\*").sub(s, "<b>$1</b>", true)
	s = _rx("b2", "(?<!\\w)__(.+?)__(?!\\w)").sub(s, "<b>$1</b>", true)
	s = _rx("i1", "(?<![\\*\\w])\\*(?!\\s)(.+?)(?<!\\s)\\*(?!\\*)").sub(s, "<i>$1</i>", true)
	s = _rx("i2", "(?<!\\w)_(?!\\s)(.+?)(?<!\\s)_(?!\\w)").sub(s, "<i>$1</i>", true)
	s = _rx("s", "~~(.+?)~~").sub(s, "<s>$1</s>", true)
	for n in keep.size():
		s = s.replace(char(0xE000) + str(n) + char(0xE001), keep[n])
	return s


static func _stash(s: String, rx: RegEx, keep: Array[String], render: Callable) -> String:
	var matches := rx.search_all(s)
	if matches.is_empty():
		return s
	var out := ""
	var pos := 0
	for m in matches:
		out += s.substr(pos, m.get_start() - pos)
		out += char(0xE000) + str(keep.size()) + char(0xE001)
		keep.append(render.call(m))
		pos = m.get_end()
	return out + s.substr(pos)


static func _is_table_sep(line: String) -> bool:
	var st := line.strip_edges()
	return st.begins_with("|") and _rx("tsep", "^\\|?\\s*:?-{2,}:?\\s*(\\|\\s*:?-{2,}:?\\s*)*\\|?$").search(st) != null


## Cells of a table row (wave 12, table step: RichTable.split_row — `\|` is a pipe inside the cell, pipes inside code
## spans do not split). to_markdown escapes pipes in cells again, so a round trip keeps them.
static func _cells(row: String) -> Array:
	return Array(RichTable.split_row(row))

# ================================================================ HTML -> Markdown

## [{t: "text", v} | {t: "open"|"close", n: tag, a: {attr: value}}]
static func tokenize(html: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var pos := 0
	var n := html.length()
	while pos < n:
		var lt := html.find("<", pos)
		if lt < 0:
			out.append({"t": "text", "v": html.substr(pos)})
			break
		if lt > pos:
			out.append({"t": "text", "v": html.substr(pos, lt - pos)})
		if html.substr(lt, 4) == "<!--":
			var ce := html.find("-->", lt)
			pos = n if ce < 0 else ce + 3
			continue
		var gt := html.find(">", lt)
		if gt < 0:
			out.append({"t": "text", "v": html.substr(lt)})
			break
		var inner := html.substr(lt + 1, gt - lt - 1).strip_edges()
		pos = gt + 1
		if inner.is_empty() or inner.begins_with("!") or inner.begins_with("?"):
			continue
		var closing := inner.begins_with("/")
		if closing:
			inner = inner.substr(1)
		inner = inner.trim_suffix("/").strip_edges()
		var name_end := 0
		while name_end < inner.length() and not (inner[name_end] in [" ", "\t", "\n"]):
			name_end += 1
		var tag := inner.substr(0, name_end).to_lower()
		var attrs := {}
		if not closing:
			for m in _rx("attr", "([a-zA-Z_:][-a-zA-Z0-9_:.]*)\\s*=\\s*(\"([^\"]*)\"|'([^']*)'|([^\\s\"']+))").search_all(inner.substr(name_end)):
				var v := m.get_string(3)
				if v.is_empty():
					v = m.get_string(4)
				if v.is_empty():
					v = m.get_string(5)
				attrs[m.get_string(1).to_lower()] = unescape(v)
		out.append({"t": "close" if closing else "open", "n": tag, "a": attrs})
	return out


static func unescape(s: String) -> String:
	if not s.contains("&"):
		return s
	var out := ""
	var pos := 0
	for m in _rx("ent", "&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);").search_all(s):
		out += s.substr(pos, m.get_start() - pos)
		var e := m.get_string(1)
		if e.begins_with("#x") or e.begins_with("#X"):
			out += char(e.substr(2).hex_to_int())
		elif e.begins_with("#"):
			out += char(e.substr(1).to_int())
		elif _ENTITIES.has(e):
			out += _ENTITIES[e]
		else:
			out += m.get_string(0)
		pos = m.get_end()
	return out + s.substr(pos)


static func to_markdown(html: String) -> String:
	var lines: Array[String] = []
	var cur := ""
	var lists: Array[Dictionary] = []       # {tag, n}
	var quote := 0
	var in_pre := false
	var skip := 0                           # inside <style>/<script>/<head>/<title>
	var hrefs: Array[String] = []
	var in_table := false
	var rows: Array = []
	var row: Array = []
	var cell_save := ""

	for tok in tokenize(html):
		if tok["t"] == "text":
			if skip > 0:
				continue
			var txt := unescape(str(tok["v"]))
			if in_pre:
				var parts := txt.split("\n")
				for k in parts.size():
					cur += parts[k]
					if k < parts.size() - 1:
						_emit(lines, quote, cur)
						cur = ""
				continue
			txt = _rx("ws", "\\s+").sub(txt.replace(char(0xA0), " "), " ", true)
			if cur.is_empty() or _is_prefix_only(cur):
				txt = txt.lstrip(" ")
			cur += txt
			continue
		var tag: String = tok["n"]
		var open: bool = tok["t"] == "open"
		if tag in ["style", "script", "head", "title"]:
			skip += 1 if open else -1
			skip = maxi(skip, 0)
			continue
		if skip > 0:
			continue
		match tag:
			"div", "p":
				if in_table or (open and _is_prefix_only(cur)):
					continue
				if not cur.strip_edges().is_empty() and not _is_prefix_only(cur):
					_emit(lines, quote, cur.rstrip(" "))
				cur = ""
				if tag == "p" and not open:
					_emit(lines, quote, "")
			"br":
				if in_pre or in_table:
					# table-fix (wave 12): a line break inside a table cell stays `<br>` (GFM cells hold one line)
					cur += "\n" if in_pre else "<br>"
					if in_pre:
						_emit(lines, quote, cur.trim_suffix("\n"))
						cur = ""
				else:
					_emit(lines, quote, cur.rstrip(" "))
					cur = ""
			"h1", "h2", "h3", "h4", "h5", "h6":
				if not cur.strip_edges().is_empty():
					_emit(lines, quote, cur.rstrip(" "))
				cur = "#".repeat(tag.substr(1).to_int()) + " " if open else ""
			"b", "strong":
				# headings are bold already; Notes nests <b> inside <h1>
				if cur.begins_with("#"):
					continue
				cur = _mark(cur, "**", open)
			"i", "em":
				cur = _mark(cur, "*", open)
			"s", "strike", "del":
				cur = _mark(cur, "~~", open)
			"code", "tt":
				if not in_pre:
					cur += "`"
			"a":
				if open:
					hrefs.append(str(tok["a"].get("href", "")))
					cur += "["
				elif not hrefs.is_empty():
					var href: String = hrefs.pop_back()
					if href.is_empty():
						var lb := cur.rfind("[")
						if lb >= 0:
							cur = cur.substr(0, lb) + cur.substr(lb + 1)
					else:
						cur += "](%s)" % href
			"img":
				if open:
					var src := str(tok["a"].get("src", ""))
					if not src.is_empty() and not src.begins_with("data:"):
						cur += "![%s](%s)" % [str(tok["a"].get("alt", "")), src]
			"ul", "ol":
				if open:
					if lists.is_empty() and not cur.strip_edges().is_empty():
						_emit(lines, quote, cur.rstrip(" "))
						cur = ""
					lists.append({"tag": tag, "n": 0})
				elif not lists.is_empty():
					if not cur.strip_edges().is_empty():
						_emit(lines, quote, cur.rstrip(" "))
					cur = ""
					lists.pop_back()
			"li":
				if not cur.strip_edges().is_empty():
					_emit(lines, quote, cur.rstrip(" "))
				cur = ""
				if open:
					var depth := maxi(lists.size(), 1)
					var marker := "- "
					if not lists.is_empty() and lists.back()["tag"] == "ol":
						lists.back()["n"] = int(lists.back()["n"]) + 1
						marker = "%d. " % lists.back()["n"]
					cur = "  ".repeat(depth - 1) + marker
			"blockquote":
				if not cur.strip_edges().is_empty():
					_emit(lines, quote, cur.rstrip(" "))
				cur = ""
				quote = maxi(quote + (1 if open else -1), 0)
			"pre":
				if not cur.is_empty():
					_emit(lines, quote, cur.rstrip(" "))
				cur = ""
				_emit(lines, quote, "```")
				in_pre = open
			"hr":
				if not cur.strip_edges().is_empty():
					_emit(lines, quote, cur.rstrip(" "))
				cur = ""
				_emit(lines, quote, "---")
			"table":
				if open:
					if not cur.strip_edges().is_empty():
						_emit(lines, quote, cur.rstrip(" "))
					cur = ""
					in_table = true
					rows = []
				else:
					in_table = false
					_emit_table(rows, lines, quote)
					cur = ""
			"tr":
				if open:
					row = []
				elif in_table:
					rows.append(row)
			"td", "th":
				if open:
					cell_save = cur
					cur = ""
				else:
					row.append(cur.strip_edges().replace("|", "\\|"))
					cur = cell_save
			_:
				pass
	if not cur.strip_edges().is_empty():
		_emit(lines, quote, cur.rstrip(" "))
	return _finish(lines)


static func _is_prefix_only(cur: String) -> bool:
	return _rx("pfx", "^\\s*([-*+]|\\d+\\.|#{1,6})\\s$").search(cur) != null


## Open/close an inline marker, keeping spaces outside of it ("**fett** " instead of "**fett **").
static func _mark(cur: String, marker: String, open: bool) -> String:
	if open:
		return cur + marker
	var trimmed := cur.rstrip(" ")
	if trimmed.ends_with(marker):               # empty span: drop it again
		return trimmed.substr(0, trimmed.length() - marker.length())
	return trimmed + marker + " ".repeat(cur.length() - trimmed.length())


static func _emit(lines: Array[String], quote: int, text: String) -> void:
	lines.append(("> ".repeat(quote) + text) if quote > 0 else text)


static func _emit_table(rows: Array, lines: Array[String], quote: int) -> void:
	if rows.is_empty():
		return
	var cols := 0
	for r in rows:
		cols = maxi(cols, (r as Array).size())
	if cols == 0:
		return
	for ri in rows.size():
		var r: Array = rows[ri]
		while r.size() < cols:
			r.append("")
		_emit(lines, quote, "| " + " | ".join(PackedStringArray(r)) + " |")
		if ri == 0:
			var sep := PackedStringArray()
			for c in cols:
				sep.append("---")
			_emit(lines, quote, "| " + " | ".join(sep) + " |")


static func _finish(lines: Array[String]) -> String:
	var out := PackedStringArray()
	var blank := 0
	var in_code := false
	for l in lines:
		var line: String = l
		if line.strip_edges().begins_with("```"):
			in_code = not in_code
		if not in_code:
			# checklist glyphs written by to_html
			var tm := _rx("task", "^(\\s*(?:> )*)(- |\\d+\\. )?([☐☑])\\s+(.*)$").search(line)
			if tm:
				line = "%s- [%s] %s" % [tm.get_string(1), " " if tm.get_string(3) == "☐" else "x", tm.get_string(4)]
			if line.strip_edges().is_empty() or line.strip_edges() == ">":
				blank += 1
				if blank > 1 or out.is_empty():
					continue
				out.append("")
				continue
		blank = 0
		out.append(line)
	while not out.is_empty() and out[out.size() - 1].strip_edges().is_empty():
		out.remove_at(out.size() - 1)
	return "\n".join(out)
