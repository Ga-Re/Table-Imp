class_name LkMd
extends RefCounted
## Conversion between LegendKeeper document blocks (API v3, the `blocks` of a text tab) and the Markdown Table Imp
## stores (CommonMark + GFM tables + Obsidian wikilinks and callouts).
##
##   from_blocks(blocks, ctx)  blocks -> {markdown, chunks}        ctx: {names: {resourceId: page title}}
##   to_blocks(md, ctx)        Markdown -> blocks                  ctx: {ids: {lower-case title: resourceId}, chunks}
##   split_chunks(md)          the top-level chunks of a Markdown text
##
## Every top-level block becomes ONE Markdown chunk. Chunks are joined by one blank line and never contain a blank
## line themselves (outside fenced code: quotes write ">" lines, lists are always tight, consecutive line breaks are
## merged), so split_chunks gives them back exactly. from_blocks returns each chunk with a deep copy of its block;
## to_blocks gets them back (ctx.chunks) and emits the ORIGINAL block (with its id) for every chunk whose text did
## not change. So colours, alignment, icons and ids survive for everything the user did not edit; edited chunks are
## converted fresh (without id).
##
## Blocks without a Markdown form (embed, meter, layout, infobox, map, …, also a convertible container that holds
## one) become the line `<!-- lk:block <id> -->`; to_blocks turns it back into the original block (found by id,
## wherever the line was moved to). Deleting the line deletes the block.
##
## Mapping of a fresh conversion:
##   paragraph ↔ text (break runs ↔ single line breaks)   heading ↔ # … ######      code ↔ ``` fence + language
##   rule ↔ ---       quote ↔ "> " lines                   bulletList / orderedList ↔ - / 1. (nested: one tab)
##   taskList ↔ - [ ] / - [x]                              table ↔ GFM table (the first row is the header)
##   secret ↔ "> [!gm] Only for you" (exactly as Wiki.with_gm_text writes it)
##   callout ↔ "> [!info|note|tip|warning|danger]"         expand ↔ "> [!note]- Title"
##   image ↔ ![alt](url "title") alone in its paragraph    mention ↔ [[Title]] / [[Title|Text]]
##   a mention of a page without a known title ↔ [Text](lk://resources/<id>[/docs/<documentId>])
##   marks: **bold** *italic* ~~strike~~ `code` [link](url) <u> <sub> <sup> (a marker that CommonMark would not
##   recognise there is written as its HTML tag <b> <i> <s>). Colour, highlight, icon runs, align and background are
##   dropped (kept through chunk reuse).
## A callout / secret whose first paragraph is entirely bold writes it as the title after the marker, and a title
## comes back as such a paragraph. Literal text that looks like a wikilink ([[X]]) or an image (![a](u)) is written
## unescaped, so a wikilink to a page that is not known yet stays a wikilink.

## Bumped whenever from_blocks changes the Markdown it produces (the sync engine then re-baselines once).
const VERSION := 1

## Callout of the text only for the GM (same as Wiki.GM_MARK) and the English title the app writes after it.
const GM_MARK := "[!gm]"
const GM_TITLE := "Only for you"
## Link scheme of a mention of a page without known title.
const RES_LINK := "lk://resources/"

const B := 1
const I := 2
const S := 4
const U := 8
const SUP := 16
const SUB := 32
const BIS := 7
## Opening order of the marks (a link is opened before all of them).
const ORDER: Array[int] = [1, 2, 4, 8, 16, 32]
const MARK_KEYS := {1: "bold", 2: "italic", 4: "strike", 8: "underline", 16: "sup", 32: "sub"}
const TAGS := {1: "b", 2: "i", 4: "s", 8: "u", 16: "sup", 32: "sub"}
## Inline HTML read as formatting; TRANSPARENT tags are dropped (their content stays).
const HTML_TAGS := {"b": 1, "strong": 1, "i": 2, "em": 2, "s": 4, "del": 4, "strike": 4, "u": 8, "ins": 8, "sup": 16, "sub": 32}
const TRANSPARENT := ["span", "mark", "font"]
## Callout tone -> Obsidian callout type, and back (any other type is a note).
const TONE_TO := {"info": "info", "note": "note", "success": "tip", "warning": "warning", "error": "danger", "custom": "note"}
const TONE_FROM := {"info": "info", "note": "note", "tip": "success", "success": "success", "hint": "success",
	"warning": "warning", "caution": "warning", "attention": "warning",
	"danger": "error", "error": "error", "failure": "error", "fail": "error", "missing": "error", "bug": "error"}
const LINK_BASE := 1000

const PH := "^<!--\\s*lk:block(?:\\s+([^\\s>]+))?\\s*-->$"
const HEAD := "^ {0,3}(#{1,6})(?:[ \\t]+(.*?))?[ \\t]*$"
const HR := "^ {0,3}([-*_])(?:[ \\t]*\\1){2,}[ \\t]*$"
const LI := "^([ \\t]*)([-*+]|[0-9]{1,9}[.)])(?:[ \\t]+(.*?))?[ \\t]*$"
const TASK := "^\\[([ xX])\\](?:[ \\t]+(.*))?$"
const DELIM := "^\\|?[ \\t]*:?-+:?[ \\t]*(?:\\|[ \\t]*:?-+:?[ \\t]*)*\\|?$"
const CALLOUT := "^\\[!([A-Za-z0-9_-]+)\\]([+-]?)[ \\t]*(.*)$"
const IMG := "^!\\[((?:[^\\[\\]\\\\\\n]|\\\\.)*)\\]\\((<[^<>\\n]*>|[^\\s()<>]*)(?:[ \\t]+\"((?:[^\"\\\\]|\\\\.)*)\")?\\)$"
## Literal text kept as it is (never escaped): wikilinks and images inside text.
const WIKI := "\\[\\[([^\\[\\]\\n|]+)(?:\\|([^\\[\\]\\n]+))?\\]\\]"
const IMG_INLINE := "!\\[[^\\[\\]\\n]*\\]\\([^()\\s]*\\)"

static var _re: Dictionary = {}


static func _rx(key: String, pattern: String) -> RegEx:
	var r: RegEx = _re.get(key)
	if r == null:
		r = RegEx.new()
		r.compile(pattern)
		_re[key] = r
	return r

# ================================================================ public

## Blocks -> Markdown. ctx: {names: {resourceId: page title}}.
## -> {markdown: String, chunks: [{md: the chunk of one top-level block, block: deep copy of that block}]}
static func from_blocks(blocks: Array, ctx: Dictionary = {}) -> Dictionary:
	var st := {"bad": false, "names": ctx.get("names") if ctx.get("names") is Dictionary else {}}
	var parts := PackedStringArray()
	var chunks: Array = []
	for v: Variant in blocks:
		if not v is Dictionary:
			continue
		var block: Dictionary = v
		if _blank_paragraph(block):
			continue
		st["bad"] = false
		var md := _block_md(block, st)
		if bool(st["bad"]) or md.is_empty():
			md = _placeholder(block)
		parts.append(md)
		chunks.append({"md": md, "block": block.duplicate(true)})
	return {"markdown": "\n\n".join(parts), "chunks": chunks}


## Markdown -> blocks. ctx: {ids: {lower-case page title: resourceId}, chunks: from_blocks(...).chunks of the last read}.
## Unchanged chunks give their original block back (each stored chunk once), the rest is converted fresh (no id).
static func to_blocks(md: String, ctx: Dictionary = {}) -> Array:
	var stored: Array = ctx.get("chunks") if ctx.get("chunks") is Array else []
	var st := {"stored": stored, "used": {}, "by_md": {}, "by_id": {}, "seen": {},
		"ids": ctx.get("ids") if ctx.get("ids") is Dictionary else {}}
	var by_md: Dictionary = st["by_md"]
	var by_id: Dictionary = st["by_id"]
	for k in stored.size():
		var c: Variant = stored[k]
		if not c is Dictionary or not (c as Dictionary).get("block") is Dictionary:
			continue
		var key := str((c as Dictionary).get("md", ""))
		if not by_md.has(key):
			by_md[key] = []
		(by_md[key] as Array).append(k)
		var id := str(((c as Dictionary)["block"] as Dictionary).get("id", ""))
		if not id.is_empty() and not by_id.has(id):
			by_id[id] = k
	var out: Array = []
	for chunk in split_chunks(md):
		var k := _take_md(st, chunk)
		if k >= 0:
			out.append(_stored_block(st, k))
			continue
		out.append_array(_parse(chunk.split("\n"), st))
	return out


## The top-level chunks of a Markdown text: split at blank lines outside fenced code (exactly how from_blocks joins).
static func split_chunks(md: String) -> PackedStringArray:
	var out := PackedStringArray()
	var cur := PackedStringArray()
	var fence := ""
	for line in md.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
		if not fence.is_empty():
			cur.append(line)
			if _closes_fence(line, fence):
				fence = ""
			continue
		if line.strip_edges().is_empty():
			if not cur.is_empty():
				out.append("\n".join(cur))
				cur = PackedStringArray()
			continue
		fence = _fence_open(line)
		cur.append(line)
	if not cur.is_empty():
		out.append("\n".join(cur))
	return out

# ================================================================ blocks -> Markdown

static func _placeholder(block: Dictionary) -> String:
	var id := str(block.get("id", "")).strip_edges()
	return "<!-- lk:block %s -->" % id if not id.is_empty() else "<!-- lk:block -->"


## Markdown of one block; sets st.bad when the block (or something inside) has no Markdown form.
static func _block_md(b: Dictionary, st: Dictionary) -> String:
	match str(b.get("kind", "")):
		"paragraph":
			return _inline_md(_arr(b, "content"), st, true)
		"heading":
			var text := _inline_md(_arr(b, "content"), st, false, false, true)
			return "#".repeat(clampi(int(b.get("level", 1)), 1, 6)) + (" " + text if not text.is_empty() else "")
		"quote":
			return _quoted("", _blocks_md(_arr(b, "children"), st))
		"code":
			return _code_md(b)
		"rule":
			return "---"
		"bulletList", "orderedList":
			return _list_md(b, "", st)
		"taskList":
			return _tasks_md(b, st)
		"table":
			return _table_md(b, st)
		"callout":
			var kids := _arr(b, "children")
			var head := "[!%s]" % str(TONE_TO.get(str(b.get("tone", "note")), "note"))
			if not kids.is_empty() and _title_para(kids[0]):
				head += " " + _title_md(kids[0], st)
				kids = kids.slice(1)
			return _quoted(head, _blocks_md(kids, st))
		"secret":
			var kids2 := _arr(b, "children")
			var label := ""
			if not kids2.is_empty() and _title_para(kids2[0]):
				label = _title_md(kids2[0], st)
				kids2 = kids2.slice(1)
			return _quoted(GM_MARK + " " + (label if not label.is_empty() else I18n.t(GM_TITLE)), _blocks_md(kids2, st))
		"expand":
			var title := _one_line(str(b.get("title", "")) if b.get("title") is String else "")
			return _quoted("[!note]-" + (" " + title if not title.is_empty() else ""), _blocks_md(_arr(b, "children"), st))
		"image":
			return _image_md(b)
	st["bad"] = true
	return ""


## Child blocks joined by a blank line (blank paragraphs left out).
static func _blocks_md(kids: Array, st: Dictionary) -> String:
	var parts := PackedStringArray()
	for v: Variant in kids:
		if not v is Dictionary:
			st["bad"] = true
			continue
		if _blank_paragraph(v):
			continue
		var md := _block_md(v, st)
		if md.is_empty():
			st["bad"] = true                # e.g. a paragraph of icons only: would get lost
			continue
		parts.append(md)
	return "\n\n".join(parts)


## "> " before every line (">" for an empty one), `head` as first line.
static func _quoted(head: String, inner: String) -> String:
	var lines := PackedStringArray()
	if not head.is_empty():
		lines.append("> " + head)
	if not inner.is_empty():
		for l in inner.split("\n"):
			lines.append("> " + l if not l.is_empty() else ">")
	if lines.is_empty():
		lines.append(">")
	return "\n".join(lines)


static func _code_md(b: Dictionary) -> String:
	var text := str(b.get("text", "")).replace("\r\n", "\n").replace("\r", "\n")
	var lang := str(b.get("language", "")).replace("`", "").replace("\n", " ").strip_edges() if b.get("language") is String else ""
	var fence := "```"
	while text.contains(fence):
		fence += "`"
	return fence + lang + "\n" + (text + "\n" if not text.is_empty() else "") + fence


static func _image_md(b: Dictionary) -> String:
	var url := _one_line(str(b.get("url", ""))) if b.get("url") is String else ""
	var alt := _one_line(str(b.get("alt", ""))) if b.get("alt") is String else ""
	var title := _one_line(str(b.get("title", ""))) if b.get("title") is String else ""
	return "![%s](%s%s)" % [alt.replace("\\", "\\\\").replace("[", "\\[").replace("]", "\\]"), _url(url),
		(" \"%s\"" % title.replace("\\", "\\\\").replace("\"", "\\\"")) if not title.is_empty() else ""]


## A bullet / ordered list; nested lists one tab deeper (as the app's editor writes them).
static func _list_md(b: Dictionary, indent: String, st: Dictionary) -> String:
	var ordered := str(b.get("kind", "")) == "orderedList"
	var num := int(b.get("start", 1)) if ordered else 0
	var lines := PackedStringArray()
	for v: Variant in _arr(b, "children"):
		if not v is Dictionary or str((v as Dictionary).get("kind", "")) != "listItem":
			st["bad"] = true
			return ""
		var kids := _arr(v, "children")
		if kids.is_empty() or not kids[0] is Dictionary or str((kids[0] as Dictionary).get("kind", "")) != "paragraph":
			st["bad"] = true
			return ""
		var marker := "%d." % num if ordered else "-"
		num += 1
		var text := _inline_md(_arr(kids[0], "content"), st, true)
		lines.append((indent + marker + " " + text.replace("\n", "\n" + indent + " ".repeat(marker.length() + 1))).rstrip(" "))
		for k in range(1, kids.size()):
			var sub: Variant = kids[k]
			if not sub is Dictionary or not str((sub as Dictionary).get("kind", "")) in ["bulletList", "orderedList"]:
				st["bad"] = true
				return ""
			var md := _list_md(sub, indent + "\t", st)
			if md.is_empty():
				st["bad"] = true
				return ""
			lines.append(md)
	return "\n".join(lines)


static func _tasks_md(b: Dictionary, st: Dictionary) -> String:
	var lines := PackedStringArray()
	for v: Variant in _arr(b, "children"):
		if not v is Dictionary or str((v as Dictionary).get("kind", "")) != "taskItem" or not _arr(v, "children").is_empty():
			st["bad"] = true
			return ""
		var text := _inline_md(_arr(v, "content"), st, true)
		lines.append(("- [%s] " % ("x" if _flag(v, "checked") else " ") + text.replace("\n", "\n  ")).rstrip(" "))
	return "\n".join(lines)


## GFM table; only rectangular tables of single-paragraph cells without spans.
static func _table_md(b: Dictionary, st: Dictionary) -> String:
	var rows := _arr(b, "children")
	var cols := -1
	var lines := PackedStringArray()
	for r in rows.size():
		var row: Variant = rows[r]
		if not row is Dictionary or str((row as Dictionary).get("kind", "")) != "tableRow":
			st["bad"] = true
			return ""
		var cells := _arr(row, "children")
		if cols < 0:
			cols = cells.size()
		if cells.size() != cols or cols == 0:
			st["bad"] = true
			return ""
		var texts := PackedStringArray()
		for cv: Variant in cells:
			if not cv is Dictionary:
				st["bad"] = true
				return ""
			var cell: Dictionary = cv
			if str(cell.get("kind", "")) != "tableCell" or int(cell.get("colspan", 1)) != 1 or int(cell.get("rowspan", 1)) != 1:
				st["bad"] = true
				return ""
			var runs: Array = []
			var paras := 0
			for p: Variant in _arr(cell, "children"):
				if not p is Dictionary or str((p as Dictionary).get("kind", "")) != "paragraph":
					st["bad"] = true
					return ""
				if _blank_paragraph(p):
					continue
				paras += 1
				runs = _arr(p, "content")
			if paras > 1:
				st["bad"] = true
				return ""
			texts.append(_inline_md(runs, st, false, true).replace("|", "\\|"))
		lines.append("| " + " | ".join(texts) + " |")
		if r == 0:
			lines.append("|" + " --- |".repeat(cols))
	if lines.is_empty():
		st["bad"] = true
	return "\n".join(lines)


## A paragraph that can be written as the title of a callout: only bold text (no code, no line break).
static func _title_para(v: Variant) -> bool:
	if not v is Dictionary or str((v as Dictionary).get("kind", "")) != "paragraph":
		return false
	var runs := _arr(v, "content")
	if runs.is_empty():
		return false
	var text := ""
	for r: Variant in runs:
		if not r is Dictionary or not (r as Dictionary).has("text") or not _flag(r, "bold") or _flag(r, "code"):
			return false
		var t := str((r as Dictionary)["text"])
		if t.contains("\n") or t.contains("\r"):
			return false
		text += t
	return not text.strip_edges().is_empty()


static func _title_md(p: Dictionary, st: Dictionary) -> String:
	var runs: Array = []
	for r: Variant in _arr(p, "content"):
		var c: Dictionary = (r as Dictionary).duplicate()
		c.erase("bold")
		runs.append(c)
	return _inline_md(runs, st, false)


static func _blank_paragraph(v: Variant) -> bool:
	if not v is Dictionary or str((v as Dictionary).get("kind", "")) != "paragraph":
		return false
	for r: Variant in _arr(v, "content"):
		if not r is Dictionary:
			return false
		var d: Dictionary = r
		if d.has("break"):
			continue
		if not d.has("text") or _flag(d, "code") or not str(d["text"]).strip_edges().is_empty():
			return false
	return true

# ================================================================ inline -> Markdown

## Markdown of a run list. bol: the text starts a line where block syntax counts (paragraph, list item);
## cell: table cell (line breaks as <br>); heading: line breaks become spaces.
static func _inline_md(runs: Array, st: Dictionary, bol: bool, cell: bool = false, heading: bool = false) -> String:
	# atoms: [kind, value, style, link]; kind 0 = one text character, 1 = finished Markdown (code, mention), 2 = break
	var atoms: Array = []
	for v: Variant in runs:
		if not v is Dictionary:
			st["bad"] = true
			continue
		var r: Dictionary = v
		if r.has("text"):
			var text := str(r["text"]).replace("\r\n", "\n").replace("\r", "\n")
			var link := str(r["link"]) if r.get("link") is String else ""
			if _flag(r, "code"):
				if text.is_empty():
					continue
				text = text.replace("\n", " ")
				var last: Array = atoms.back() if not atoms.is_empty() else []
				if last.size() > 4 and str(last[3]) == link:
					# adjacent code spans would touch ("`a``b`"): one span
					last[4] = str(last[4]) + text
					last[1] = _code_span(str(last[4]))
				else:
					atoms.append([1, _code_span(text), 0, link, text])
				continue
			var sty := 0
			for bit: int in ORDER:
				if _flag(r, MARK_KEYS[bit]):
					sty |= bit
			for ch in text:
				if ch == "\n":
					atoms.append([0, " ", sty, link] if heading else [2, "", 0, ""])
				else:
					atoms.append([0, ch, sty, link])
		elif r.has("mention"):
			atoms.append([1, _mention_md(r["mention"] if r["mention"] is Dictionary else {}, st), 0, ""])
		elif r.has("break"):
			atoms.append([0, " ", 0, ""] if heading else [2, "", 0, ""])
		elif not r.has("icon"):
			st["bad"] = true
	# lines: no white space at their start / end, no empty lines (a blank line would end the paragraph)
	var seq: Array = []
	var line: Array = []
	for k in atoms.size() + 1:
		if k < atoms.size() and int(atoms[k][0]) != 2:
			line.append(atoms[k])
			continue
		var a := 0
		var e := line.size()
		while a < e and _blank_atom(line[a]):
			a += 1
		while e > a and _blank_atom(line[e - 1]):
			e -= 1
		if e > a:
			if not seq.is_empty():
				seq.append([2, "", 0, ""])
			seq.append_array(line.slice(a, e))
		line = []
	# white space keeps bold / italic / strike only where both neighbours have it (markers must hug text)
	var k0 := 0
	while k0 < seq.size():
		if int(seq[k0][0]) != 0 or not _is_space(str(seq[k0][1])):
			k0 += 1
			continue
		var e0 := k0
		while e0 < seq.size() and int(seq[e0][0]) == 0 and _is_space(str(seq[e0][1])):
			e0 += 1
		var lft: int = int(seq[k0 - 1][2]) if k0 > 0 and int(seq[k0 - 1][0]) == 0 else 0
		var rgt: int = int(seq[e0][2]) if e0 < seq.size() and int(seq[e0][0]) == 0 else 0
		for q in range(k0, e0):
			var sty0 := int(seq[q][2])
			seq[q][2] = (sty0 & ~BIS) | (sty0 & lft & rgt)
		k0 = e0
	# tokens: {t: "x", v} text | {t: "o"/"c", m: mark, id: pair}
	var rs := {"toks": [], "stack": [], "links": [], "open": {}, "pid": 0}
	var toks: Array = rs["toks"]
	var stack: Array = rs["stack"]
	var links: Array = rs["links"]
	var at_bol := bol
	var k := 0
	while k < seq.size():
		var at: Array = seq[k]
		if int(at[0]) == 2:
			_close_to(rs, 0)
			toks.append({"t": "x", "v": "<br>" if cell else "\n"})
			at_bol = bol
			k += 1
			continue
		var e := k + 1
		if int(at[0]) == 0:
			while e < seq.size() and int(seq[e][0]) == 0 and int(seq[e][2]) == int(at[2]) and str(seq[e][3]) == str(at[3]):
				e += 1
		var want: Array[int] = []
		if not str(at[3]).is_empty():
			var li := links.find(str(at[3]))
			if li < 0:
				links.append(str(at[3]))
				li = links.size() - 1
			want.append(LINK_BASE + li)
		for bit: int in ORDER:
			if int(at[2]) & bit:
				want.append(bit)
		var keep := stack.size()
		for si in stack.size():
			if not want.has(int(stack[si])):
				keep = si
				break
		_close_to(rs, keep)
		for w in want:
			if stack.has(w):
				continue
			if w >= LINK_BASE:
				toks.append({"t": "x", "v": "["})
			else:
				rs["pid"] = int(rs["pid"]) + 1
				(rs["open"] as Dictionary)[w] = rs["pid"]
				toks.append({"t": "o", "m": w, "id": rs["pid"]})
			stack.append(w)
		var value := ""
		if int(at[0]) == 1:
			value = str(at[1])
		else:
			var s := ""
			for q in range(k, e):
				s += str(seq[q][1])
			var in_link := not links.is_empty() and stack.any(func(m: Variant) -> bool: return int(m) >= LINK_BASE)
			value = _esc(s, at_bol, heading, {} if in_link else _known(st))
		toks.append({"t": "x", "v": value})
		at_bol = false
		k = e
	_close_to(rs, 0)
	for _round in 1000:
		if not _fix_markers(toks):
			break
	var out := ""
	for t: Dictionary in toks:
		var piece := _tok_str(t)
		if piece.begins_with("[") and out.ends_with("!"):
			out = out.substr(0, out.length() - 1) + "\\!"      # "![" would start an image / embed
		out += piece
	return out


static func _blank_atom(a: Array) -> bool:
	return int(a[0]) == 0 and (str(a[1]) == " " or str(a[1]) == "\t")


## Close the open marks down to stack size `keep`.
static func _close_to(rs: Dictionary, keep: int) -> void:
	var stack: Array = rs["stack"]
	var toks: Array = rs["toks"]
	while stack.size() > keep:
		var m := int(stack.pop_back())
		if m >= LINK_BASE:
			toks.append({"t": "x", "v": "](" + _url(str((rs["links"] as Array)[m - LINK_BASE])) + ")"})
		else:
			toks.append({"t": "c", "m": m, "id": (rs["open"] as Dictionary).get(m, 0)})


static func _tok_str(t: Dictionary) -> String:
	if str(t["t"]) == "x":
		return str(t["v"])
	var m := int(t["m"])
	if not t.get("html", false) and m & BIS:
		return "**" if m == B else ("*" if m == I else "~~")
	return ("<%s>" if str(t["t"]) == "o" else "</%s>") % str(TAGS[m])


## Marker character of a token written as Markdown ("" = text / HTML tag).
static func _md_char(t: Dictionary) -> String:
	if str(t["t"]) == "x" or t.get("html", false):
		return ""
	var m := int(t["m"])
	return "*" if m == B or m == I else ("~" if m == S else "")


## Finds ONE delimiter run CommonMark would read differently and writes a pair of it as HTML. -> true when changed.
## A run (adjacent markers of the same character) must only open or only close, and must be left- / right-flanking.
static func _fix_markers(toks: Array) -> bool:
	var k := 0
	while k < toks.size():
		var ch := _md_char(toks[k])
		if ch.is_empty():
			k += 1
			continue
		var e := k
		while e + 1 < toks.size() and _md_char(toks[e + 1]) == ch:
			e += 1
		var prev := " "
		if k > 0:
			var ps := _tok_str(toks[k - 1])
			prev = ps[ps.length() - 1] if not ps.is_empty() else " "
		var next := " "
		if e + 1 < toks.size():
			var ns := _tok_str(toks[e + 1])
			next = ns[0] if not ns.is_empty() else " "
		var opens: Array = []
		var closes: Array = []
		for q in range(k, e + 1):
			(opens if str(toks[q]["t"]) == "o" else closes).append(toks[q])
		if not opens.is_empty() and not closes.is_empty():
			_set_html(toks, opens[0])
			return true
		# unambiguous only: an opener must not be able to close and a closer must not be able to open
		if not opens.is_empty() and (not _left_flank(prev, next) or _right_flank(prev, next)):
			for t: Dictionary in opens:
				_set_html(toks, t)
			return true
		if not closes.is_empty() and (not _right_flank(prev, next) or _left_flank(prev, next)):
			for t: Dictionary in closes:
				_set_html(toks, t)
			return true
		k = e + 1
	return false


static func _set_html(toks: Array, t: Dictionary) -> void:
	for u: Dictionary in toks:
		if str(u["t"]) != "x" and u.get("id") == t.get("id"):
			u["html"] = true


static func _left_flank(prev: String, next: String) -> bool:
	return not _is_space(next) and (not _is_punct(next) or _is_space(prev) or _is_punct(prev))


static func _right_flank(prev: String, next: String) -> bool:
	return not _is_space(prev) and (not _is_punct(prev) or _is_space(next) or _is_punct(next))


## Escapes plain text. bol: s starts a line (block syntax); heading: a trailing "#" run is escaped;
## protect: {lower-case known title: true} -> wikilink shapes of OTHER titles and image shapes stay unescaped
## (a known title would come back as a mention); null = escape everything (link labels).
static func _esc(s: String, bol: bool, heading: bool = false, protect: Variant = null) -> String:
	var n := s.length()
	var keep := PackedByteArray()
	keep.resize(n)
	if protect is Dictionary and s.contains("["):
		for pat: String in [WIKI, IMG_INLINE]:
			for m in _rx(pat, pat).search_all(s):
				if pat == WIKI and (protect as Dictionary).has(m.get_string(1).strip_edges().to_lower()):
					continue
				for q in range(m.get_start(), m.get_end()):
					keep[q] = 1
	var esc_at := -1
	if bol:
		if _rx("bol", "^(?:#{1,6}(?:[ \\t]|$)|>|[-+](?:[ \\t]|$)|-(?:[ \\t]*-){2,}[ \\t]*$|=+[ \\t]*$|\\|)").search(s) != null:
			esc_at = 0
		else:
			var om := _rx("bolnum", "^([0-9]{1,9})[.)](?:[ \\t]|$)").search(s)
			if om != null:
				esc_at = om.get_string(1).length()
	var hash_at := -1
	if heading:
		var hm := _rx("hhash", "(?:^|[ \\t])(#+)[ \\t]*$").search(s)
		if hm != null:
			hash_at = hm.get_start(1)
	var out := ""
	for j in n:
		var c := s[j]
		if keep[j] == 1:
			out += c
		elif j == esc_at or j == hash_at:
			out += "\\" + c
		elif c == "\\":
			out += "\\\\" if j + 1 >= n or _is_ascii_punct(s[j + 1]) else c
		elif c == "`" or c == "*" or c == "[" or c == "]" or c == "<":
			out += "\\" + c
		elif c == "_":
			out += c if j > 0 and j + 1 < n and _is_alnum(s[j - 1]) and _is_alnum(s[j + 1]) else "\\_"
		elif c == "~":
			out += "\\~" if j == 0 or j + 1 >= n or s[j - 1] == "~" or s[j + 1] == "~" else c
		else:
			out += c
	return out


static func _code_span(code: String) -> String:
	var longest := 0
	var cur := 0
	for ch in code:
		cur = cur + 1 if ch == "`" else 0
		longest = maxi(longest, cur)
	var fence := "`".repeat(longest + 1)
	var pad := code.begins_with("`") or code.ends_with("`") or (code.begins_with(" ") and code.ends_with(" ") and not code.strip_edges().is_empty())
	return fence + (" " if pad else "") + code + (" " if pad else "") + fence


static func _url(url: String) -> String:
	if not url.contains(" ") and not url.contains("(") and not url.contains(")") and not url.contains("<") and not url.contains(">"):
		return url
	if not url.contains("<") and not url.contains(">"):
		return "<" + url + ">"
	return url.replace(" ", "%20").replace("(", "%28").replace(")", "%29").replace("<", "%3C").replace(">", "%3E")


## [[Title]] / [[Title|Text]] when the page title is known (and fits a wikilink), else [Text](lk://resources/…).
static func _mention_md(m: Dictionary, st: Dictionary) -> String:
	var rid := str(m.get("resourceId", "")) if m.get("resourceId") != null else ""
	var doc := str(m.get("documentId", "")) if m.get("documentId") != null else ""
	var text := _one_line(str(m["text"])) if m.get("text") is String else ""
	var names: Dictionary = st.get("names", {})
	var name := _one_line(str(names.get(rid, ""))) if names.get(rid) != null else ""
	if name.is_empty() and m.get("name") is String:
		name = _one_line(str(m["name"]))
	if not name.is_empty() and _wiki_ok(name, false):
		if text.is_empty() or text == name:
			return "[[%s]]" % name
		if _wiki_ok(text, true):
			return "[[%s|%s]]" % [name, text]
	var label := text if not text.is_empty() else (name if not name.is_empty() else rid)
	return "[%s](%s)" % [_esc(label, false), RES_LINK + rid + ("/docs/" + doc if not doc.is_empty() else "")]


## Lower-case titles of the known pages (st.names), cached in st.
static func _known(st: Dictionary) -> Dictionary:
	if not st.has("known"):
		var known := {}
		var names: Dictionary = st.get("names", {})
		for id: Variant in names:
			known[str(names[id]).strip_edges().to_lower()] = true
		st["known"] = known
	return st["known"]


static func _wiki_ok(s: String, alias: bool) -> bool:
	return not s.contains("[") and not s.contains("]") and (alias or not s.contains("|"))

# ================================================================ Markdown -> blocks

static func _take_md(st: Dictionary, text: String) -> int:
	var used: Dictionary = st["used"]
	for k: int in (st["by_md"] as Dictionary).get(text, []):
		if not used.has(k):
			used[k] = true
			return k
	return -1


static func _stored_block(st: Dictionary, k: int) -> Dictionary:
	return (((st["stored"] as Array)[k] as Dictionary)["block"] as Dictionary).duplicate(true)


## A placeholder line: the stored block with this id (once), an unknown id -> an "unsupported" block.
static func _restore(out: Array, id: String, line: String, st: Dictionary) -> void:
	if id.is_empty():
		var k := _take_md(st, line)
		if k >= 0:
			out.append(_stored_block(st, k))
		return
	var by_id: Dictionary = st["by_id"]
	if by_id.has(id):
		var k2: int = by_id[id]
		if not (st["used"] as Dictionary).has(k2):
			(st["used"] as Dictionary)[k2] = true
			out.append(_stored_block(st, k2))
		return
	if not (st["seen"] as Dictionary).has(id):
		(st["seen"] as Dictionary)[id] = true
		out.append({"kind": "unsupported", "id": id})


## Blocks of some Markdown lines (a chunk, or the inside of a quote / callout).
static func _parse(lines: PackedStringArray, st: Dictionary) -> Array:
	var out: Array = []
	var n := lines.size()
	var i := 0
	while i < n:
		var line := lines[i]
		var t := line.strip_edges()
		if t.is_empty():
			i += 1
			continue
		var pm := _rx("ph", PH).search(t)
		if pm != null:
			_restore(out, pm.get_string(1), t, st)
			i += 1
			continue
		var fence := _fence_open(line)
		if not fence.is_empty():
			var info := _rx("fence", "^ {0,3}(`{3,}|~{3,})(.*)$").search(line).get_string(2).strip_edges()
			var body := PackedStringArray()
			var j := i + 1
			while j < n and not _closes_fence(lines[j], fence):
				body.append(lines[j])
				j += 1
			out.append({"kind": "code", "language": info, "text": "\n".join(body)})
			i = j + 1
			continue
		var hm := _rx("head", HEAD).search(line)
		if hm != null:
			out.append({"kind": "heading", "level": hm.get_string(1).length(), "content": _inline_runs(_heading_text(hm.get_string(2)), st, false)})
			i += 1
			continue
		if _rx("hr", HR).search(line) != null:
			out.append({"kind": "rule"})
			i += 1
			continue
		if t.begins_with(">"):
			var inner := PackedStringArray()
			var j2 := i
			while j2 < n and lines[j2].strip_edges(true, false).begins_with(">"):
				var q := lines[j2].strip_edges(true, false).substr(1)
				inner.append(q.substr(1) if q.begins_with(" ") else q)
				j2 += 1
			out.append(_quote_block(inner, st))
			i = j2
			continue
		if _table_start(lines, i):
			i = _table(lines, i, out, st)
			continue
		if _li(line) != null:
			i = _list(lines, i, out, st)
			continue
		# paragraph: consecutive lines, joined by line breaks
		var para := PackedStringArray([t])
		var j3 := i + 1
		while j3 < n and not lines[j3].strip_edges().is_empty() and not _interrupts(lines, j3, true):
			para.append(lines[j3].strip_edges())
			j3 += 1
		i = j3
		if para.size() == 1:
			var im := _rx("img", IMG).search(para[0])
			if im != null:
				out.append(_image_block(im))
				continue
		var runs := _inline_runs("\n".join(para), st, false)
		if not runs.is_empty():
			out.append({"kind": "paragraph", "content": runs})
	return out


## Heading text without a closing "#" sequence.
static func _heading_text(s: String) -> String:
	var t := s.strip_edges()
	var m := _rx("hclose", "(?:^|[ \\t]+)#+[ \\t]*$").search(t)
	return t.substr(0, m.get_start()).strip_edges() if m != null else t


## True when line j starts a block that ends a paragraph (lists: list items too, as CommonMark allows it).
static func _interrupts(lines: PackedStringArray, j: int, lists: bool) -> bool:
	var line := lines[j]
	var t := line.strip_edges()
	if _width_of(line) >= 4:
		return false
	if _rx("ph", PH).search(t) != null or not _fence_open(line).is_empty() or t.begins_with(">"):
		return true
	if _rx("head", HEAD).search(line) != null or _rx("hr", HR).search(line) != null or _table_start(lines, j):
		return true
	if lists:
		var m := _li(line)
		if m != null and not m.get_string(3).is_empty():
			var mk := m.get_string(2)
			return not mk[0].is_valid_int() or mk.substr(0, mk.length() - 1).to_int() == 1
	return false


static func _quote_block(inner: PackedStringArray, st: Dictionary) -> Dictionary:
	var cm: RegExMatch = null
	if not inner.is_empty():
		cm = _rx("callout", CALLOUT).search(inner[0].strip_edges())
	if cm == null:
		return {"kind": "quote", "children": _parse(inner, st)}
	var typ := cm.get_string(1).to_lower()
	var title := cm.get_string(3).strip_edges()
	var body := _parse(inner.slice(1), st)
	var kids: Array = []
	if typ == "gm":
		var tl := title.to_lower()
		if not title.is_empty() and tl != GM_TITLE.to_lower() and tl != I18n.t(GM_TITLE).to_lower():
			kids.append_array(_title_blocks(title, st))
		kids.append_array(body)
		return {"kind": "secret", "children": kids}
	if not cm.get_string(2).is_empty():
		return {"kind": "expand", "title": title, "children": body}
	if not title.is_empty():
		kids.append_array(_title_blocks(title, st))
	kids.append_array(body)
	return {"kind": "callout", "tone": str(TONE_FROM.get(typ, "note")), "children": kids}


## The title of a callout as its first, bold paragraph.
static func _title_blocks(title: String, st: Dictionary) -> Array:
	var line := _rx("brtag", "<br\\s*/?>").sub(title, " ", true).strip_edges()      # a title is one line
	var runs := _inline_runs(line, st, false, B)
	return [{"kind": "paragraph", "content": runs}] if not runs.is_empty() else []


static func _image_block(m: RegExMatch) -> Dictionary:
	var url := m.get_string(2)
	url = url.substr(1, url.length() - 2) if url.begins_with("<") else _unescape(url)
	var b := {"kind": "image", "url": url}
	var alt := _unescape(m.get_string(1))
	if not alt.is_empty():
		b["alt"] = alt
	var title := _unescape(m.get_string(3))
	if not title.is_empty():
		b["title"] = title
	return b


static func _li(line: String) -> RegExMatch:
	if _rx("hr", HR).search(line) != null:
		return null
	return _rx("li", LI).search(line)


## A list block (and the lists right after it with another marker type) starting at line i. -> next line.
static func _list(lines: PackedStringArray, i: int, out: Array, st: Dictionary) -> int:
	var n := lines.size()
	var stack: Array = []           # frames {indent, type, list, item}
	var items: Array = []           # [item, text lines, task]
	var roots: Array = []
	var j := i
	while j < n:
		var line := lines[j]
		if line.strip_edges().is_empty():
			break
		var m := _li(line)
		if m == null:
			if (_width_of(line) < 2 and _interrupts(lines, j, false)) or items.is_empty():
				break
			((items.back() as Array)[1] as Array).append(line.strip_edges())       # continuation of the last item
			j += 1
			continue
		var w := _width_of(m.get_string(1))
		var marker := m.get_string(2)
		var text := m.get_string(3)
		var type := "ordered" if marker[0].is_valid_int() else "bullet"
		var checked := false
		var tm: RegExMatch = null
		if type == "bullet":
			tm = _rx("task", TASK).search(text)
		if tm != null:
			type = "task"
			checked = tm.get_string(1) != " "
		# the level: pop frames that are deeper than this item
		while stack.size() > 1:
			var top: Dictionary = stack.back()
			if w >= int(top["indent"]) or w > int((stack[stack.size() - 2] as Dictionary)["indent"]):
				break
			stack.pop_back()
		var frame: Dictionary = stack.back() if not stack.is_empty() else {}
		if not frame.is_empty() and w > int(frame["indent"]):
			if str(frame["type"]) == "task":
				((items.back() as Array)[1] as Array).append(line.strip_edges())   # tasks do not nest
				j += 1
				continue
			if type == "task":
				type = "bullet"                                                    # nested: "[ ]" stays text
				tm = null
			var nested := _new_list(type, marker)
			((frame["item"] as Dictionary)["children"] as Array).append(nested)
			frame = {"indent": w, "type": type, "list": nested, "item": {}}
			stack.append(frame)
		elif frame.is_empty() or str(frame["type"]) != type:
			var list := _new_list(type, marker)
			if stack.size() <= 1:
				roots.append(list)
				stack.clear()
			else:
				stack.pop_back()
				(((stack.back() as Dictionary)["item"] as Dictionary)["children"] as Array).append(list)
			frame = {"indent": w if frame.is_empty() else int(frame["indent"]), "type": type, "list": list, "item": {}}
			stack.append(frame)
		var item: Dictionary
		if type == "task":
			item = {"kind": "taskItem", "checked": checked, "content": []}
			text = tm.get_string(2)
		else:
			item = {"kind": "listItem", "children": [{"kind": "paragraph", "content": []}]}
		((frame["list"] as Dictionary)["children"] as Array).append(item)
		frame["item"] = item
		items.append([item, [text], type == "task"])
		j += 1
	for entry: Array in items:
		var parts := PackedStringArray()
		for l: String in entry[1]:
			if not l.is_empty():
				parts.append(l)
		var runs := _inline_runs("\n".join(parts), st, false)
		var item2: Dictionary = entry[0]
		if entry[2]:
			item2["content"] = runs
		else:
			((item2["children"] as Array)[0] as Dictionary)["content"] = runs
	out.append_array(roots)
	return j


static func _new_list(type: String, marker: String) -> Dictionary:
	if type == "task":
		return {"kind": "taskList", "children": []}
	if type == "bullet":
		return {"kind": "bulletList", "children": []}
	var list := {"kind": "orderedList", "children": []}
	var start := marker.substr(0, marker.length() - 1).to_int()
	if start != 1:
		list["start"] = start
	return list


static func _table_start(lines: PackedStringArray, i: int) -> bool:
	if i + 1 >= lines.size() or not lines[i].strip_edges().begins_with("|"):
		return false
	var d := lines[i + 1].strip_edges()
	return _rx("delim", DELIM).search(d) != null and d.contains("-") and _cells(d).size() == _cells(lines[i]).size()


static func _table(lines: PackedStringArray, i: int, out: Array, st: Dictionary) -> int:
	var header := _cells(lines[i])
	var rows: Array = [_row(header, header.size(), true, st)]
	var j := i + 2
	while j < lines.size() and lines[j].strip_edges().begins_with("|"):
		rows.append(_row(_cells(lines[j]), header.size(), false, st))
		j += 1
	out.append({"kind": "table", "children": rows})
	return j


static func _row(cells: PackedStringArray, cols: int, header: bool, st: Dictionary) -> Dictionary:
	var kids: Array = []
	for c in cols:
		var text := cells[c] if c < cells.size() else ""
		kids.append({"kind": "tableCell", "header": header, "children": [{"kind": "paragraph", "content": _inline_runs(text, st, true)}]})
	return {"kind": "tableRow", "children": kids}


## Cells of a table row (outer pipes removed, split at unescaped pipes, trimmed).
static func _cells(line: String) -> PackedStringArray:
	var s := line.strip_edges()
	if s.begins_with("|"):
		s = s.substr(1)
	if s.ends_with("|") and not _escaped_at(s, s.length() - 1):
		s = s.substr(0, s.length() - 1)
	var out := PackedStringArray()
	var cur := ""
	var k := 0
	while k < s.length():
		var c := s[k]
		if c == "\\" and k + 1 < s.length():
			cur += s.substr(k, 2)
			k += 2
			continue
		if c == "|":
			out.append(cur.strip_edges())
			cur = ""
		else:
			cur += c
		k += 1
	out.append(cur.strip_edges())
	return out


static func _escaped_at(s: String, idx: int) -> bool:
	var n := 0
	var k := idx - 1
	while k >= 0 and s[k] == "\\":
		n += 1
		k -= 1
	return n % 2 == 1

# ================================================================ inline Markdown -> runs

## Runs of an inline text ("\n" = line break). cell: table cell ("\|" is a pipe); base: marks of all text.
static func _inline_runs(text: String, st: Dictionary, cell: bool, base: int = 0) -> Array:
	var toks := _tokens(text.replace("\\|", "|") if cell else text, st)
	var out := {"runs": [], "sigs": []}
	_flatten(toks, base, "", out)
	return out["runs"]


## Tokens: {t: "x", v} text | {t: "d", c, n, …} delimiter run | {t: "h", bit, on} HTML mark | {t: "br"} |
## {t: "code", v} | {t: "m", v: mention} | {t: "link", url, toks}.
static func _tokens(s: String, st: Dictionary) -> Array:
	var toks: Array = []
	var buf := ""
	var n := s.length()
	var i := 0
	while i < n:
		var c := s[i]
		if c == "\\" and i + 1 < n and _is_ascii_punct(s[i + 1]):
			buf += s[i + 1]
			i += 2
			continue
		if c == "\n":
			buf = _flush(toks, buf)
			toks.append({"t": "br"})
			i += 1
			continue
		if c == "`":
			var run := _run_len(s, i)
			var close := _find_run(s, i + run, run)
			if close < 0:
				buf += s.substr(i, run)
				i += run
				continue
			var code := s.substr(i + run, close - i - run).replace("\n", " ")
			if code.length() > 1 and code.begins_with(" ") and code.ends_with(" ") and not code.strip_edges().is_empty():
				code = code.substr(1, code.length() - 2)
			buf = _flush(toks, buf)
			if not code.is_empty():
				toks.append({"t": "code", "v": code})
			i = close + run
			continue
		if c == "!" and i + 1 < n and s[i + 1] == "[":
			var im := _rx(IMG_INLINE, IMG_INLINE).search(s, i)
			if im != null and im.get_start() == i:
				buf += im.get_string(0)                 # an image inside text stays literal text
				i = im.get_end()
				continue
		if c == "[":
			if i + 1 < n and s[i + 1] == "[":
				var wm := _rx(WIKI, WIKI).search(s, i)
				if wm != null and wm.get_start() == i:
					var title := wm.get_string(1).strip_edges()
					var ids: Dictionary = st.get("ids", {})
					var rid := str(ids.get(title.to_lower(), "")) if ids.get(title.to_lower()) != null else ""
					if rid.is_empty():
						buf += wm.get_string(0)             # unknown page: the wikilink stays text
					else:
						buf = _flush(toks, buf)
						var alias := wm.get_string(2)
						toks.append({"t": "m", "v": {"resourceId": rid, "text": alias if not alias.is_empty() else title}})
					i = wm.get_end()
					continue
			var e := _label_end(s, i)
			if e > 0 and e + 1 < n and s[e + 1] == "(":
				var d := _dest(s, e + 1)
				if not d.is_empty():
					var label := s.substr(i + 1, e - i - 1)
					var url := str(d["url"])
					buf = _flush(toks, buf)
					if url.begins_with(RES_LINK):
						var path := url.substr(RES_LINK.length())
						var mention := {"resourceId": path.get_slice("/docs/", 0), "text": _unescape(label)}
						if path.contains("/docs/"):
							mention["documentId"] = path.get_slice("/docs/", 1)
						toks.append({"t": "m", "v": mention})
					else:
						toks.append({"t": "link", "url": url, "toks": _tokens(label, st)})
					i = int(d["end"])
					continue
			buf += c
			i += 1
			continue
		if c == "<":
			var am := _rx("autolink", "^<([A-Za-z][A-Za-z0-9+.-]{1,31}:[^\\s<>]*)>").search(s.substr(i, 2000))
			if am != null:
				buf = _flush(toks, buf)
				toks.append({"t": "link", "url": am.get_string(1), "toks": [{"t": "x", "v": am.get_string(1)}]})
				i += am.get_end()
				continue
			var tm := _rx("tag", "^<(/?)([A-Za-z][A-Za-z0-9]*)(?:\\s[^<>]*?)?\\s*/?>").search(s.substr(i, 300))
			if tm != null:
				var tag := tm.get_string(2).to_lower()
				if tag == "br" or HTML_TAGS.has(tag) or tag in TRANSPARENT:
					buf = _flush(toks, buf)
					if tag == "br":
						toks.append({"t": "br"})
					elif HTML_TAGS.has(tag):
						toks.append({"t": "h", "bit": HTML_TAGS[tag], "on": tm.get_string(1).is_empty()})
					i += tm.get_end()
					continue
			buf += c
			i += 1
			continue
		if c == "*" or c == "_" or c == "~":
			var r := _run_len(s, i)
			var prev := s[i - 1] if i > 0 else " "
			var next := s[i + r] if i + r < n else " "
			var lf := _left_flank(prev, next)
			var rf := _right_flank(prev, next)
			var can_open := lf
			var can_close := rf
			if c == "_":
				can_open = lf and (not rf or _is_punct(prev))
				can_close = rf and (not lf or _is_punct(next))
			elif c == "~" and r != 2:
				can_open = false
				can_close = false
			buf = _flush(toks, buf)
			toks.append({"t": "d", "c": c, "n": r, "orig": r, "open": can_open, "close": can_close, "ops": [], "cls": []})
			i += r
			continue
		buf += c
		i += 1
	buf = _flush(toks, buf)
	_emphasis(toks)
	return toks


static func _flush(toks: Array, buf: String) -> String:
	if not buf.is_empty():
		toks.append({"t": "x", "v": buf})
	return ""


## Pairs delimiter runs (simplified CommonMark "process emphasis", incl. the rule of three).
static func _emphasis(toks: Array) -> void:
	for k in toks.size():
		var cl: Dictionary = toks[k]
		if str(cl["t"]) != "d" or not cl["close"]:
			continue
		while int(cl["n"]) > 0:
			var found := -1
			for o in range(k - 1, -1, -1):
				var op: Dictionary = toks[o]
				if str(op["t"]) != "d" or not op["open"] or int(op["n"]) <= 0 or op["c"] != cl["c"]:
					continue
				if str(cl["c"]) == "~":
					if int(op["n"]) != int(cl["n"]):
						continue
				elif (op["close"] or cl["open"]) and (int(op["orig"]) + int(cl["orig"])) % 3 == 0 and not (int(op["orig"]) % 3 == 0 and int(cl["orig"]) % 3 == 0):
					continue
				found = o
				break
			if found < 0:
				break
			var opener: Dictionary = toks[found]
			var use := 2 if int(opener["n"]) >= 2 and int(cl["n"]) >= 2 else 1
			var bit := S if str(cl["c"]) == "~" else (B if use == 2 else I)
			opener["n"] = int(opener["n"]) - use
			cl["n"] = int(cl["n"]) - use
			(opener["ops"] as Array).push_front(bit)
			(cl["cls"] as Array).append(bit)
			for q in range(found + 1, k):
				var between: Dictionary = toks[q]
				if str(between["t"]) == "d":
					between["open"] = false
					between["close"] = false


static func _flatten(toks: Array, base: int, link: String, out: Dictionary) -> void:
	var cnt := {}
	for t: Dictionary in toks:
		match str(t["t"]):
			"x":
				_put(out, str(t["v"]), base | _style(cnt), link)
			"d":
				for b: int in t["cls"]:
					cnt[b] = maxi(int(cnt.get(b, 0)) - 1, 0)
				if int(t["n"]) > 0:
					_put(out, str(t["c"]).repeat(int(t["n"])), base | _style(cnt), link)
				for b: int in t["ops"]:
					cnt[b] = int(cnt.get(b, 0)) + 1
			"h":
				var bit := int(t["bit"])
				cnt[bit] = int(cnt.get(bit, 0)) + 1 if t["on"] else maxi(int(cnt.get(bit, 0)) - 1, 0)
			"br":
				_special(out, {"break": true})
			"code":
				_special(out, {"text": str(t["v"]), "code": true})
			"m":
				_special(out, {"mention": t["v"]})
			"link":
				_flatten(t["toks"], base | _style(cnt), str(t["url"]), out)


static func _style(cnt: Dictionary) -> int:
	var s := 0
	for b: int in cnt:
		if int(cnt[b]) > 0:
			s |= b
	return s


## Appends text with marks (merged into the previous run when it has the same marks).
static func _put(out: Dictionary, text: String, style: int, link: String) -> void:
	if text.is_empty():
		return
	var runs: Array = out["runs"]
	var sigs: Array = out["sigs"]
	var sig := "%d|%s" % [style, link]
	if not sigs.is_empty() and sigs.back() == sig:
		var last: Dictionary = runs.back()
		last["text"] = str(last["text"]) + text
		return
	var run := {"text": text}
	for bit: int in ORDER:
		if style & bit:
			run[MARK_KEYS[bit]] = true
	if not link.is_empty():
		run["link"] = link
	runs.append(run)
	sigs.append(sig)


static func _special(out: Dictionary, run: Dictionary) -> void:
	(out["runs"] as Array).append(run)
	(out["sigs"] as Array).append("")


## Index of the "]" that closes the "[" at i (escapes, code spans, nested brackets), -1 = none.
static func _label_end(s: String, i: int) -> int:
	var depth := 0
	var k := i
	while k < s.length():
		var c := s[k]
		if c == "\\":
			k += 2
			continue
		if c == "`":
			var run := _run_len(s, k)
			var close := _find_run(s, k + run, run)
			k = close + run if close >= 0 else k + run
			continue
		if c == "[":
			depth += 1
		elif c == "]":
			depth -= 1
			if depth == 0:
				return k
		k += 1
	return -1


## The link destination "(url "title")" starting at `open`. -> {url, end} or {} when it is none.
static func _dest(s: String, open: int) -> Dictionary:
	var n := s.length()
	var k := open + 1
	while k < n and (s[k] == " " or s[k] == "\t"):
		k += 1
	var url := ""
	if k < n and s[k] == "<":
		var e := s.find(">", k)
		if e < 0 or s.substr(k, e - k).contains("\n"):
			return {}
		url = s.substr(k + 1, e - k - 1)
		k = e + 1
	else:
		var depth := 0
		var from := k
		while k < n:
			var c := s[k]
			if c == "\\" and k + 1 < n:
				k += 2
				continue
			if c == "(":
				depth += 1
			elif c == ")":
				if depth == 0:
					break
				depth -= 1
			elif c == " " or c == "\t" or c == "\n":
				break
			k += 1
		url = _unescape(s.substr(from, k - from))
	while k < n and (s[k] == " " or s[k] == "\t"):
		k += 1
	if k < n and (s[k] == "\"" or s[k] == "'"):
		var q := s[k]
		k += 1
		while k < n and s[k] != q:
			k += 2 if s[k] == "\\" else 1
		k += 1
		while k < n and (s[k] == " " or s[k] == "\t"):
			k += 1
	if k < n and s[k] == ")":
		return {"url": url, "end": k + 1}
	return {}

# ================================================================ helpers

static func _arr(v: Variant, key: String) -> Array:
	if v is Dictionary and (v as Dictionary).get(key) is Array:
		return (v as Dictionary)[key]
	return []


static func _flag(v: Variant, key: String) -> bool:
	return v is Dictionary and (v as Dictionary).get(key) is bool and bool((v as Dictionary)[key])


static func _one_line(s: String) -> String:
	return s.replace("\r", " ").replace("\n", " ").strip_edges()


static func _unescape(s: String) -> String:
	if not s.contains("\\"):
		return s
	var out := ""
	var k := 0
	while k < s.length():
		if s[k] == "\\" and k + 1 < s.length() and _is_ascii_punct(s[k + 1]):
			out += s[k + 1]
			k += 2
			continue
		out += s[k]
		k += 1
	return out


static func _fence_open(line: String) -> String:
	var m := _rx("fence", "^ {0,3}(`{3,}|~{3,})(.*)$").search(line)
	if m == null or (m.get_string(1)[0] == "`" and m.get_string(2).contains("`")):
		return ""
	return m.get_string(1)


static func _closes_fence(line: String, fence: String) -> bool:
	var m := _rx("fclose", "^ {0,3}(`{3,}|~{3,})[ \\t]*$").search(line)
	return m != null and m.get_string(1)[0] == fence[0] and m.get_string(1).length() >= fence.length()


## Columns of leading white space (a tab advances to the next multiple of 4).
static func _width_of(s: String) -> int:
	var w := 0
	for c in s:
		if c == " ":
			w += 1
		elif c == "\t":
			w += 4 - w % 4
		else:
			break
	return w


static func _run_len(s: String, i: int) -> int:
	var j := i + 1
	while j < s.length() and s[j] == s[i]:
		j += 1
	return j - i


static func _find_run(s: String, from: int, run: int) -> int:
	var j := from
	while j < s.length():
		j = s.find("`", j)
		if j < 0:
			return -1
		var l := _run_len(s, j)
		if l == run:
			return j
		j += l
	return -1


static func _is_space(c: String) -> bool:
	return c == " " or c == "\t" or c == "\n" or c == char(0xA0)


static func _is_ascii_punct(c: String) -> bool:
	var u := c.unicode_at(0)
	return (u >= 33 and u <= 47) or (u >= 58 and u <= 64) or (u >= 91 and u <= 96) or (u >= 123 and u <= 126)


static func _is_punct(c: String) -> bool:
	var u := c.unicode_at(0)
	if u < 128:
		return _is_ascii_punct(c)
	return (u >= 0x2010 and u <= 0x2027) or (u >= 0x2030 and u <= 0x205e) or u == 0xab or u == 0xbb


static func _is_alnum(c: String) -> bool:
	var u := c.unicode_at(0)
	if (u >= 48 and u <= 57) or (u >= 65 and u <= 90) or (u >= 97 and u <= 122):
		return true
	return u > 127 and not _is_punct(c) and not _is_space(c)
