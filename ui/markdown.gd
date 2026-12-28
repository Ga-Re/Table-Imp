class_name Markdown
extends RefCounted
## Markdown -> BBCode for RichTextLabel (bbcode_enabled = true). Covers the subset used by notes,
## handouts and compendium entries: headings, bold/italic/strike, inline + fenced code, links,
## [[wikilinks]] (emitted as url "note:<title>"), bullet / numbered / task lists (nested),
## blockquotes, horizontal rules and pipe tables.

static var _re: Dictionary = {}


static func _rx(key: String, pattern: String) -> RegEx:
	if not _re.has(key):
		var r := RegEx.new()
		r.compile(pattern)
		_re[key] = r
	return _re[key]


## opts (notesimg, wave 9 — pictures):
##   base_dir   folder of the note file: resolves relative image links and Obsidian embeds ("" = absolute paths
##              and pictures found by file name in the notes' attachment folders only)
##   images     "auto" (default: the cached texture, else a placeholder of the right size that the background
##              decode fills in — the label redraws by itself; never decodes on the main thread) | "async" (cached
##              ones now, a "Loading picture …" text for the rest — re-render on RichImage's `_rich_image_loaded`) |
##              "sync" (decode right away on this thread: tests / small one-off uses) | "off"
##   max_width  px a picture may take (default UI.s(560)); max_height (default UI.s(420))
## Pictures become [img] tags (decoded on the main thread only; elsewhere their caption is shown).
static func to_bbcode(md: String, opts: Dictionary = {}) -> String:
	var main := OS.get_thread_caller_id() == OS.get_main_thread_id()
	var prev: Dictionary = _img_opts
	_img_opts = opts.duplicate() if main else {}
	_img_opts["_on"] = main and str(opts.get("images", "auto")) != "off"
	var res := _to_bbcode(md)
	_img_opts = prev
	return res


static var _img_opts: Dictionary = {}


static func _to_bbcode(md: String) -> String:
	var k := UI.scale
	var sizes := [int(22 * k), int(18 * k), int(16 * k), int(14 * k)]
	var out := PackedStringArray()
	var lines := md.replace("\r\n", "\n").split("\n")
	var i := 0
	var in_code := false
	var muted := "#" + AppTheme.MUTED.to_html(false)
	var border := "#" + AppTheme.BORDER.to_html(false)
	while i < lines.size():
		var line: String = lines[i]
		var st := line.strip_edges()
		if st.begins_with("```"):
			in_code = not in_code
			out.append("[code][color=%s]" % muted if in_code else "[/color][/code]")
			i += 1
			continue
		if in_code:
			out.append(_esc(line))
			i += 1
			continue
		# table: header row followed by |---|---| separator (wave 12: cells split like the rich editor — `\|` and pipes
		# in code spans stay in the cell; rows without outer pipes; alignment from the delimiter row)
		if st.contains("|") and i + 1 < lines.size() and _is_table_sep(lines[i + 1]):
			var rows: Array = [_cells(st)]
			var aligns := RichTable.parse(st + "\n" + lines[i + 1].strip_edges())
			var al: Array = aligns.get("align", [])
			i += 2
			# table-fix: a heading / list item / quote … right after the table ends it (same rule as the rich editor)
			while i < lines.size() and not RichMarkdown.ends_table(lines[i]):
				rows.append(_cells(lines[i].strip_edges()))
				i += 1
			var cols := 0
			for row: Array in rows:
				cols = maxi(cols, row.size())
			var tb := "[table=%d]" % cols
			for r in rows.size():
				for c in cols:
					var cell: String = rows[r][c] if c < (rows[r] as Array).size() else ""
					var inner := inline(cell)
					if r == 0:
						inner = "[b]%s[/b]" % inner
					var a: int = al[c] if c < al.size() else RichTable.NONE
					if a == RichTable.CENTER:
						inner = "[center]%s[/center]" % inner
					elif a == RichTable.RIGHT:
						inner = "[right]%s[/right]" % inner
					tb += "[cell padding=%d,%d,%d,%d border=%s]%s[/cell]" % [int(6 * k), int(3 * k), int(6 * k), int(3 * k), border, inner]
			out.append(tb + "[/table]")
			continue
		if st.is_empty():
			out.append("")
			i += 1
			continue
		# heading
		var hm := _rx("h", "^(#{1,6})\\s+(.*)$").search(st)
		if hm:
			var level := mini(hm.get_string(1).length(), 4)
			var color := "#" + (AppTheme.ACCENT if level == 1 else AppTheme.TEXT).to_html(false)
			out.append("[font_size=%d][b][color=%s]%s[/color][/b][/font_size]" % [sizes[level - 1], color, inline(hm.get_string(2))])
			i += 1
			continue
		# horizontal rule
		if _rx("hr", "^(-{3,}|\\*{3,}|_{3,})$").search(st):
			out.append("[color=%s]────────────────────────────────[/color]" % border)
			i += 1
			continue
		# blockquote
		if st.begins_with(">"):
			out.append("[indent][color=%s][i]%s[/i][/color][/indent]" % [muted, inline(st.substr(1).strip_edges())])
			i += 1
			continue
		# lists
		var lm := _rx("li", "^(\\s*)([-*+]|\\d+[.)])\\s+(.*)$").search(line)
		if lm:
			var depth := 1 + lm.get_string(1).replace("\t", "  ").length() / 2
			var marker := lm.get_string(2)
			var body := lm.get_string(3)
			var bullet := "•"
			if marker[0].is_valid_int():
				bullet = marker
			if body.begins_with("[ ] "):
				bullet = "☐"
				body = body.substr(4)
			elif body.begins_with("[x] ") or body.begins_with("[X] "):
				bullet = "☑"
				body = "[color=%s][s]%s[/s][/color]" % [muted, inline(body.substr(4))]
				out.append("%s%s %s%s" % ["[indent]".repeat(depth), bullet, body, "[/indent]".repeat(depth)])
				i += 1
				continue
			out.append("%s%s %s%s" % ["[indent]".repeat(depth), bullet, inline(body), "[/indent]".repeat(depth)])
			i += 1
			continue
		out.append(inline(_strip_break(line)))
		i += 1
	if in_code:
		out.append("[/color][/code]")
	return "\n".join(out)


## Inline formatting of one line of text.
static func inline(text: String) -> String:
	var keep: Array[String] = []
	var s := text
	# protect code spans, backslash escapes, images, links and wikilinks with sentinels
	s = _stash(s, _rx("code", "`([^`]+)`"), keep, func(m: RegExMatch) -> String:
		return "[code][color=#%s]%s[/color][/code]" % [AppTheme.ink(AppTheme.ACCENT, 0.2).to_html(false), _esc(m.get_string(1))])
	s = _stash(s, _rx("hcode", "(?<!\\\\)<code>(.*?)</code>"), keep, func(m: RegExMatch) -> String:
		return "[code][color=#%s]%s[/color][/code]" % [AppTheme.ink(AppTheme.ACCENT, 0.2).to_html(false), _esc(_unescape(m.get_string(1)))])
	s = _stash(s, _rx("besc", ESCAPE), keep, func(m: RegExMatch) -> String:
		return _esc(m.get_string(1)))
	s = _stash(s, _rx("img", "!\\[((?:\\\\.|[^\\]\\\\])*)\\]\\(\\s*(<[^>]*>|(?:[^()\\s]|\\([^()\\s]*\\))+)[^)]*\\)"), keep, func(m: RegExMatch) -> String:
		return _image_bb(_restore(m.get_string(1), keep), _restore(m.get_string(2), keep), false))
	s = _stash(s, _rx("wimg", "!\\[\\[([^\\]|]+\\.(?i:png|jpe?g|webp|gif|svg|bmp|tga))((?:\\|[^\\]]*)?)\\]\\]"), keep, func(m: RegExMatch) -> String:
		return _image_bb(m.get_string(2).trim_prefix("|"), _restore(m.get_string(1), keep), true))
	s = _stash(s, _rx("wiki", "\\[\\[([^\\]|]+)(?:\\|([^\\]]+))?\\]\\]"), keep, func(m: RegExMatch) -> String:
		var raw := m.get_string(1).strip_edges()
		var shown := m.get_string(2) if not m.get_string(2).is_empty() else raw
		var target := _restore(raw, keep).replace("[lb]", "").replace("]", "")
		return "[url=note:%s][color=#%s]%s[/color][/url]" % [target, AppTheme.ACCENT.to_html(false), _restore(_esc(shown), keep)])
	s = _stash(s, _rx("link", "\\[([^\\]]+)\\]\\(((?:[^()\\s]|\\([^()\\s]*\\))+)[^)]*\\)"), keep, func(m: RegExMatch) -> String:
		return "[url=%s][color=#%s]%s[/color][/url]" % [_restore(m.get_string(2), keep).replace("[lb]", "%5B").replace("]", "%5D"), AppTheme.INFO.to_html(false), _restore(_label(m.get_string(1)), keep)])
	return _restore(_balance(_html_inline(_emphasis(_esc(s)))), keep)


## BBCode of one picture (see to_bbcode opts). Outside to_bbcode / off the main thread: the caption in italics.
static func _image_bb(alt_raw: String, target: String, wiki: bool) -> String:
	var parts := Array(alt_raw.split("|"))
	var want_w := 0
	var want_h := 0
	if not parts.is_empty():
		var sm := _rx("imgsize", "^\\s*(\\d{1,5})(?:x(\\d{1,5}))?\\s*$").search(str(parts[parts.size() - 1]))
		if sm != null:
			want_w = int(sm.get_string(1))
			want_h = int(sm.get_string(2)) if not sm.get_string(2).is_empty() else 0
			parts.pop_back()
	var alt := "|".join(PackedStringArray(parts)).replace("\\[", "[").replace("\\]", "]")
	var t := target.trim_prefix("<").trim_suffix(">")
	var label := alt if not alt.is_empty() else t.uri_file_decode().get_file()
	if not bool(_img_opts.get("_on", false)) or Notes.is_remote_target(t):
		return "[i]%s[/i]" % _esc(label)
	var base := str(_img_opts.get("base_dir", ""))
	var path := ""
	if not base.is_empty():
		path = Notes.resolve_attachment({"path": base.path_join("_.md")}, t, wiki)
	else:
		path = Notes.resolve_target("", "", t, wiki)
		# without a note: an attachment found by its (hash-carrying) file name
		if path.is_empty() and (wiki or not t.contains("/") or t.contains(Notes.ATTACH_DIR + "/")):
			path = Notes.find_image_by_name(t.uri_file_decode().get_file())
	var muted := "#" + AppTheme.MUTED.to_html(false)
	if path.is_empty():
		return "[color=%s][i]%s[/i][/color]" % [muted, _esc(I18n.t("Picture not found: %s") % label)]
	var mode := str(_img_opts.get("images", "auto"))
	var tex: Texture2D = null
	var e := RichImage.request(path) if mode == "async" else {}
	if mode == "async":
		tex = e.get("tex")
	elif mode == "sync":
		tex = RichImage.texture_now(path)
	else:
		# notesimg-fix: "auto" never decodes on the main thread (file size says nothing about decode cost:
		# a 333 KB 8000 px PNG took 229 ms). The [img] gets a placeholder that receives the picture when the
		# worker finished; the label redraws by itself, so callers (TV handouts, scene note) need no re-render.
		tex = RichImage.texture_async(path)
	if tex == null:
		if mode == "async" and str(e.get("state", "")) == "loading":
			return "[color=%s][i]%s[/i][/color]" % [muted, _esc(I18n.t("Loading picture …"))]
		return "[color=%s][i]%s[/i][/color]" % [muted, _esc(I18n.t("Picture cannot be shown: %s") % label)]
	var res_path := "res://.dmc_note_images/%s.tex" % (path + ":" + str(FileAccess.get_modified_time(path))).md5_text()
	if tex.resource_path != res_path:
		tex.take_over_path(res_path)
	var orig := RichImage.header_size(path)
	var max_w := float(_img_opts.get("max_width", UI.s(560)))
	var max_h := float(_img_opts.get("max_height", UI.s(420)))
	var nat := Vector2(orig) if orig.x > 0 and orig.y > 0 else tex.get_size()
	if nat.x <= 1.0 and nat.y <= 1.0:
		nat = Vector2(max_w, max_w * 0.75)           # size unknown until decoded (rare: damaged header)
	var w := float(UI.s(want_w)) if want_w > 0 else nat.x
	w = minf(w, max_w)
	var h := w * nat.y / maxf(nat.x, 1.0)
	if want_h > 0:
		h = minf(h, float(UI.s(want_h)))
		w = h * nat.x / maxf(nat.y, 1.0)
	if h > max_h:
		h = max_h
		w = h * nat.x / maxf(nat.y, 1.0)
	return "[img width=%d height=%d]%s[/img]" % [maxi(1, int(w)), maxi(1, int(h)), res_path]


## Label of a Markdown link: the same emphasis and inline tags as the text around it ([**bold link**](url)), balanced
## on its own because it is stashed and put back as one piece. A [[wikilink|alias]] stays plain text, as Markdown editors usually do
## and in the rich editor.
static func _label(text: String) -> String:
	return _balance(_html_inline(_emphasis(_esc(text))))


## Emphasis markers -> BBCode (input already escaped with _esc). `*` and `_` pair by the CommonMark delimiter rules
## (the same algorithm as the snippets, see _delims), so nested and odd forms like "**a*b***" or "*a **b***" render like
## in the rich editor; unpaired markers stay literal. "~~x~~" is strikethrough.
static func _emphasis(s: String) -> String:
	if not s.contains("*") and not s.contains("_") and not s.contains("~"):
		return s
	s = _delims(_delims(s, "*", true), "_", true)
	s = _rx("sf", "~~(?!\\s)(.+?)(?<!\\s)~~").sub(s, "[s]$1[/s]", true)
	return s


## Plain text of one line of inline Markdown (list snippets, summaries): code spans keep their text, backslash
## escapes become the character, paired inline HTML tags, emphasis markers and link / wikilink syntax are removed.
static func plain_inline(line: String) -> String:
	var keep: Array[String] = []
	var s := _stash(_strip_break(line), _rx("code", "`([^`]+)`"), keep, func(m: RegExMatch) -> String:
		return m.get_string(1))
	s = _stash(s, _rx("besc", ESCAPE), keep, func(m: RegExMatch) -> String:
		return m.get_string(1))
	s = _strip_tags(_supsub(s, true))
	s = _rx("pimg", "!\\[([^\\]]*)\\]\\((?:[^()]|\\([^()]*\\))*\\)").sub(s, "$1", true)
	s = _rx("pwiki2", "\\[\\[[^\\]|]+\\|([^\\]]+)\\]\\]").sub(s, "$1", true)
	s = _rx("pwiki", "\\[\\[([^\\]|]+)\\]\\]").sub(s, "$1", true)
	s = _rx("plink", "\\[([^\\]]+)\\]\\((?:[^()]|\\([^()]*\\))*\\)").sub(s, "$1", true)
	# only PAIRED emphasis delimiters are removed; a literal '*' ("5 * 3", "Preis: 5 € *", "a ** b") stays
	s = _rx("pstrike", "~~(?!\\s)(.+?)(?<!\\s)~~").sub(s, "$1", true)
	s = _strip_delims(_strip_delims(s, "*"), "_")
	return _restore(_unescape(s), keep)


## Removes the emphasis delimiters of character ch that pair up by the CommonMark rules (flanking runs, the "rule
## of 3", nesting like "**a *b***"); unpaired ones stay as literal text.
static func _strip_delims(s: String, ch: String) -> String:
	return _delims(s, ch, false)


## CommonMark delimiter-run algorithm for one emphasis character: pairs openers and closers (left/right flanking,
## intraword "_", the "rule of 3", nesting, delimiters inside a matched pair cannot pair outside it). tags = true
## replaces every matched pair by [i]…[/i] (one marker) or [b]…[/b] (two markers); false just removes it. Unpaired
## markers stay as literal text.
static func _delims(s: String, ch: String, tags: bool) -> String:
	if not s.contains(ch):
		return s
	var runs: Array[Dictionary] = []          # {pos, len, left (count kept), open, close, opens, closes}
	var i := 0
	while i < s.length():
		if s[i] != ch:
			i += 1
			continue
		var j := i
		while j < s.length() and s[j] == ch:
			j += 1
		var b := s[i - 1] if i > 0 else " "
		var a := s[j] if j < s.length() else " "
		var lf := not _ws(a) and (not _punct(a) or _ws(b) or _punct(b))
		var rf := not _ws(b) and (not _punct(b) or _ws(a) or _punct(a))
		var op := lf if ch == "*" else lf and (not rf or _punct(b))
		var cl := rf if ch == "*" else rf and (not lf or _punct(a))
		runs.append({"pos": i, "len": j - i, "left": j - i, "open": op, "close": cl, "opens": "", "closes": ""})
		i = j
	for ci in runs.size():
		var c: Dictionary = runs[ci]
		while c["close"] and int(c["left"]) > 0:
			var found := -1
			for oi in range(ci - 1, -1, -1):
				var o: Dictionary = runs[oi]
				if not o["open"] or int(o["left"]) <= 0:
					continue
				if (o["close"] or c["open"]) and (int(o["len"]) + int(c["len"])) % 3 == 0 and not (int(o["len"]) % 3 == 0 and int(c["len"]) % 3 == 0):
					continue
				found = oi
				break
			if found < 0:
				break
			var use := 2 if int(runs[found]["left"]) >= 2 and int(c["left"]) >= 2 else 1
			if int(runs[found]["left"]) == 3 and int(c["left"]) == 3:
				use = 1                              # "***x***" -> [b][i]x[/i][/b] (bold outside, as stat blocks expect)
			runs[found]["left"] = int(runs[found]["left"]) - use
			c["left"] = int(c["left"]) - use
			var tag := "b" if use == 2 else "i"
			# the opener gives up its markers next to the content first: a later (outer) pair opens before it
			runs[found]["opens"] = "[%s]" % tag + str(runs[found]["opens"])
			c["closes"] = str(c["closes"]) + "[/%s]" % tag
			for k in range(found + 1, ci):           # delimiters inside a matched pair can no longer pair outside it
				runs[k]["open"] = false
				runs[k]["close"] = false
	var out := ""
	var pos := 0
	for r in runs:
		out += s.substr(pos, int(r["pos"]) - pos)
		if tags:
			out += str(r["closes"])
		out += ch.repeat(int(r["left"]))
		if tags:
			out += str(r["opens"])
		pos = int(r["pos"]) + int(r["len"])
	return out + s.substr(pos)


static func _ws(c: String) -> bool:
	return c == " " or c == "\t" or c == "\n" or c == char(0xA0)


static func _punct(c: String) -> bool:
	var u := c.unicode_at(0)
	if u < 128:
		return (u >= 33 and u <= 47) or (u >= 58 and u <= 64) or (u >= 91 and u <= 96) or (u >= 123 and u <= 126)
	return (u >= 0x2010 and u <= 0x2027) or (u >= 0x2030 and u <= 0x205e) or u == 0xab or u == 0xbb or u == 0xa1 or u == 0xbf


## First non-empty text line without markup (for list summaries).
static func summary(md: String, max_len: int = 140) -> String:
	for line in md.split("\n"):
		var st := line.strip_edges()
		if st.is_empty() or st.begins_with("---") or st.begins_with("```") or st.begins_with("|"):
			continue
		st = _rx("sprefix", "^(?:#{1,6}\\s+|(?:>\\s*)+|[-*+]\\s+(?:\\[[ xX]\\]\\s+)?|\\d+[.)]\\s+)").sub(st, "")
		st = plain_inline(st).strip_edges()
		if st.is_empty():
			continue
		return st if st.length() <= max_len else st.substr(0, max_len - 1) + "…"
	return ""


## Plain text of one line for previews / snippets: PAIRED inline formatting tags (b strong i em u ins s del strike
## code mark sup sub span font) are dropped, <br> becomes a space, the common entities are decoded. Unpaired tags,
## backslash-escaped tags (\<b>) and code spans stay as they are.
static func strip_inline_html(line: String) -> String:
	if not line.contains("<") and not line.contains("&"):
		return line
	var keep: Array[String] = []
	var s := _stash(line, _rx("code", "`([^`]+)`"), keep, func(m: RegExMatch) -> String:
		return m.get_string(0))
	s = _stash(s, _rx("besc", ESCAPE), keep, func(m: RegExMatch) -> String:
		return m.get_string(0))
	return _restore(_unescape(_strip_tags(s)), keep)


## Backslash escape of an ASCII punctuation character (CommonMark): group 1 = the character.
const ESCAPE := "\\\\([!-/:-@\\[-`{-~])"


## Removes paired inline tags (innermost first) and <br>.
static func _strip_tags(s: String) -> String:
	if not s.contains("<"):
		return s
	s = _rx("brtag", "<br\\s*/?>").sub(s, " ", true)
	var rx := _rx("ptag", "<(b|strong|i|em|u|ins|s|del|strike|code|mark|sup|sub|span|font)(?:\\s[^<>]*)?>((?:(?!<\\1[\\s>]).)*?)</\\1>")
	for k in 8:
		var t := rx.sub(s, "$2", true)
		if t == s:
			break
		s = t
	return s


## Puts stashed pieces back (highest index first: a later piece may contain earlier sentinels).
static func _restore(s: String, keep: Array[String]) -> String:
	if not s.contains(char(0xE000)):
		return s
	for n in range(keep.size() - 1, -1, -1):
		s = s.replace(char(0xE000) + str(n) + char(0xE001), keep[n])
	return s


## A paragraph line ending in a single backslash is a hard line break in Markdown: the backslash is not shown.
static func _strip_break(line: String) -> String:
	var t := line.rstrip(" ")
	var n := 0
	while n < t.length() and t[t.length() - 1 - n] == "\\":
		n += 1
	if n % 2 == 1:                            # an odd count: the last backslash is not escaped
		return t.substr(0, t.length() - 1)
	return line


## Repairs crossed / unclosed inline BBCode tags ([b]a[i]b[/b]c[/i] -> [b]a[i]b[/i][/b][i]c[/i]) so a mistake in
## the Markdown can never break the formatting of the rest of the text (RichTextLabel does not recover from it).
static func _balance(s: String) -> String:
	if not s.contains("["):
		return s
	var rx := _rx("bbtag", "\\[(/?)(b|i|s|u|bgcolor|font_size)(=[^\\]]*)?\\]")
	var out := ""
	var pos := 0
	var stack: Array[Array] = []          # [name, opening tag]
	for m in rx.search_all(s):
		out += s.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var name := m.get_string(2)
		if m.get_string(1).is_empty():
			stack.append([name, m.get_string(0)])
			out += m.get_string(0)
			continue
		var k := stack.size() - 1
		while k >= 0 and stack[k][0] != name:
			k -= 1
		if k < 0:
			continue                          # a closing tag without an opening one is dropped
		for j in range(stack.size() - 1, k, -1):
			out += "[/%s]" % stack[j][0]
		out += "[/%s]" % name
		for j in range(k + 1, stack.size()):
			out += str(stack[j][1])
		stack.remove_at(k)
	out += s.substr(pos)
	for j in range(stack.size() - 1, -1, -1):
		out += "[/%s]" % stack[j][0]
	return out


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


## Common inline HTML (from Notion or pasted text) rendered as formatting instead of literal tags.
static func _html_inline(s: String) -> String:
	if not s.contains("<"):
		return s
	s = _rx("hb", "<(b|strong)>(.*?)</\\1>").sub(s, "[b]$2[/b]", true)
	s = _rx("hi", "<(i|em)>(.*?)</\\1>").sub(s, "[i]$2[/i]", true)
	s = _rx("hs", "<(s|del|strike)>(.*?)</\\1>").sub(s, "[s]$2[/s]", true)
	s = _rx("hu", "<(u|ins)>(.*?)</\\1>").sub(s, "[u]$2[/u]", true)
	s = _rx("hm", "<mark>(.*?)</mark>").sub(s, "[bgcolor=#%s]$1[/bgcolor]" % Color(AppTheme.WARNING, 0.3).to_html(true), true)
	s = _supsub(s)
	s = _rx("hbr", "<br\\s*/?>").sub(s, "\n", true)
	s = _rx("hspan", "</?span(?:\\s[^<>]*)?>").sub(s, "", true)
	return s


const SUP_CHARS := {"0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
	"+": "⁺", "-": "⁻", "−": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ"}
const SUB_CHARS := {"0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
	"+": "₊", "-": "₋", "−": "₋", "=": "₌", "(": "₍", ")": "₎"}


## <sup>/<sub>: digits and signs become real superscript / subscript characters (H₂O, x², 10⁻³), so they sit
## raised / lowered like in the rich editor; anything else is shown smaller.
static func _supsub(s: String, plain: bool = false) -> String:
	if not s.contains("<su"):
		return s
	var out := ""
	var pos := 0
	for m in _rx("hsup", "<(sup|sub)>(.*?)</\\1>").search_all(s):
		out += s.substr(pos, m.get_start() - pos)
		pos = m.get_end()
		var table: Dictionary = SUP_CHARS if m.get_string(1) == "sup" else SUB_CHARS
		var inner := m.get_string(2)
		var mapped := ""
		for ch in inner:
			if not table.has(ch):
				mapped = ""
				break
			mapped += str(table[ch])
		if not mapped.is_empty():
			out += mapped
		else:
			out += inner if plain else "[font_size=%d]%s[/font_size]" % [int(11 * UI.scale), inner]
	return out + s.substr(pos)


static func _unescape(s: String) -> String:
	return s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&nbsp;", " ").replace("&amp;", "&")


static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")


static func _is_table_sep(line: String) -> bool:
	return RichTable.is_delimiter_row(line)


## Cells of a table row (RichTable.split_row: `\|` is a pipe in the cell, pipes in code spans do not split).
static func _cells(row: String) -> Array:
	return Array(RichTable.split_row(row))
