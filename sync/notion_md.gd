class_name NotionMd
extends RefCounted
## Conversion between Notion-flavored Markdown (API 2026-12-01, `markdown_version: "v2"`) and the plain
## Markdown Table Imp stores (CommonMark + Obsidian wikilinks).
##
## Notion's v2 OUTPUT writes inline formatting as tags (<b> <i> <s> <u> <code>), line breaks as <br />, empty
## blocks as <p />, colours as <span color="…">, mentions as <mention url="…">Label</mention>, dates as
## <date start="…"/>, coloured blocks as container tags (<h1 color="…">, <p color>, <todo checked>, <li color>)
## and puts a blank line between all blocks (also list items). Its INPUT accepts ** * ~~ ` as well.
##
##   from_notion(md)  Notion v2 → clean Markdown (bold/italic/strike/code become ** * ~~ `, underline stays
##                    <u>, background colours become <mark>, text colours are dropped, mentions become links,
##                    dates become text, <br /> becomes a line break, list items are joined again)
##   to_notion(md)    our Markdown → Notion input (line breaks inside a paragraph / list item / quote become
##                    <br /> because Notion joins single-newline lines into one block; <mark> → yellow_bg span)
##   clean_html(md)   only the simple inline HTML (for any note, "Clean up formatting")
##
## Code blocks (``` / ~~~ fences) and inline code spans are never touched. All functions are pure and
## idempotent: from_notion(from_notion(x)) == from_notion(x), from_notion(to_notion(x)) == x for our Markdown.
##
## <sup>/<sub> (wave 8): Notion has neither and saves them as literal text, returned escaped (\<sup>). A literal
## tag the user TYPED (our Markdown: \<sup>) is therefore sent with an invisible WORD JOINER after the "<"
## (\<⁠sup>), so the two come back distinguishable: \<sup> = formatting, \<⁠sup> = literal text (joiner removed).
## Person mentions (wave 8): `users` maps Notion user ids (see user_key) to names. A self-closing person mention
## becomes "@Name" (or "@user" when the name is unknown); to_notion turns "@Name" of a known, unique name back
## into the mention, so a local edit does not flatten the mentions of a page.
## Lossless form (wave 8, notesgap-fix): whenever "@Name" would NOT come back as the same person (name unknown /
## user removed / capability missing → "@user", a name two users share, "@Anna" followed by " Schmidt" while a user
## "Anna Schmidt" exists, a name followed by a letter, a label that differs from the user's name) the mention is kept
## as the link [@Name](notion-user:<id>), which to_notion always turns back into exactly that person mention.
## "@Name" inside link destinations, autolinks and bare URLs is never turned into a mention.
## Round 2: the decision is made on the FINAL local line (_settle): every person mention is first written as a link,
## then, left to right, one becomes "@Name" only when to_notion of that line yields exactly the same mentions.
## So another mention / a letter / a digit / a date right next to it, a link label around it, a URL label on the
## line … keep the link form; everything else stays readable "@Name".

## Bumped whenever from_notion changes its output: the sync engine then re-baselines the notes of Notion
## targets once (see SyncEngine, provider.form_version()).
const VERSION := 2

## inline tag -> Markdown marker
const MARKS := {"b": "**", "strong": "**", "i": "*", "em": "*", "s": "~~", "del": "~~", "strike": "~~"}
## inline tags that have no Markdown form: kept as HTML (Table Imp renders them, so does Obsidian)
const KEEP_TAGS := ["u", "mark", "sup", "sub"]
## Notion container tags of v2 that wrap ONE block line
const BLOCK_TAGS := ["h1", "h2", "h3", "h4", "h5", "h6", "p", "quote", "todo", "li"]
## WORD JOINER: marks a literal (typed) <sup>/<sub> on the Notion side (see the header)
const WJ := "\u2060"
## Link scheme of the lossless local form of a person mention: [@Name](notion-user:<id>)
const USER_LINK := "notion-user:"

static var _re: Dictionary = {}
static var _names_key := 0                # _mention_names cache: hash of the users dictionary -> result
static var _names_val: Array = []


static func _rx(key: String, pattern: String) -> RegEx:
	if not _re.has(key):
		var r := RegEx.new()
		r.compile(pattern)
		_re[key] = r
	return _re[key]

# ================================================================ public

## Notion v2 Markdown -> clean Markdown.
## users: {user_key(id): name} for self-closing person mentions (see NotionProvider).
static func from_notion(md: String, users: Dictionary = {}) -> String:
	return _convert(md, true, users)


## Normalised key of a Notion user id or "user://…" mention url (lower case, no dashes).
static func user_key(id_or_url: String) -> String:
	return id_or_url.strip_edges().trim_prefix("user://").trim_prefix(USER_LINK).replace("-", "").to_lower()


## Local text of one person mention (user_key `key`, `label` = Notion's label or "") followed by the LOCAL text
## `rest`: "@Name" when to_notion maps "@Name" + rest back to exactly this person, else the lossless link form.
## (from_notion decides on the whole rendered line, see _settle; this is the same check for a single mention.)
static func mention_text(key: String, label: String, users: Dictionary, rest: String = "") -> String:
	var link := _mention_link(key, label, users)
	if not link.begins_with("["):
		return link                                   # not a Notion id: nothing to keep
	var plain := "@" + _mention_name(key, label, users)
	var names := _mention_names(users)
	var want := _mention_ids(_marks_to_notion(link + rest, names))
	if not want.is_empty() and want[0] == key and _mention_ids(_marks_to_notion(plain + rest, names)) == want:
		return plain
	return link


## Shown name of a person mention: its label, else the looked-up name, else "user".
static func _mention_name(key: String, label: String, users: Dictionary) -> String:
	var name := label.strip_edges().trim_prefix("@")
	if name.is_empty():
		name = str(users.get(key, "")).strip_edges().trim_prefix("@")
	return (name if not name.is_empty() else "user").replace("\n", " ")


## The lossless link form [@Name](notion-user:<id>) of a person mention ("@Name" when `key` is no Notion id).
static func _mention_link(key: String, label: String, users: Dictionary) -> String:
	var name := _mention_name(key, label, users)
	if key.length() != 32 or not key.is_valid_hex_number():
		return "@" + name
	return "[@%s](%s%s)" % [name.replace("\\", "\\\\").replace("[", "\\[").replace("]", "\\]"), USER_LINK, _dashed(key)]


## user_keys of the person mentions in a to_notion result, in order (duplicates kept).
static func _mention_ids(notion: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not notion.contains("user://"):
		return out
	for m in _rx("mids", "<mention url=\"user://([0-9a-fA-F-]+)\"/>").search_all(notion):
		out.append(user_key(m.get_string(1)))
	return out


## Ids (user_key form) of all person mentions in a Notion v2 text, in order, without duplicates.
static func user_mentions(md: String) -> PackedStringArray:
	var out := PackedStringArray()
	for m in _rx("umention", "<mention(?:-user)?\\s[^<>]*?url\\s*=\\s*\"user://([0-9a-fA-F-]{8,40})\"").search_all(md):
		var k := user_key(m.get_string(1))
		if not out.has(k):
			out.append(k)
	return out


## Only simple inline HTML (b strong i em s del strike code br span, entities, <p />) -> Markdown.
static func clean_html(md: String) -> String:
	return _convert(md, false)


## True when clean_html / from_notion would change the text.
static func has_html(md: String, notion: bool = false) -> bool:
	var t := md.replace("\r\n", "\n")
	return _convert(t, notion) != _trim(t)


## True when a text shows traces of Notion's v2 output outside code (inline tags like <b> <i> <span>, <br />, <p />,
## mentions, dates, container tags, HTML entities). Clean Markdown – also with <u> / <mark> / <sup> / <sub> or
## escaped tags (\<b>) – is not. Used to limit the one-time repair to really damaged notes.
static func has_notion_markup(md: String) -> bool:
	var fence := ""
	for line: String in md.replace("\r\n", "\n").split("\n"):
		if not fence.is_empty():
			if _closes_fence(line, fence):
				fence = ""
			continue
		var f := _fence_of(line)
		if not f.is_empty():
			fence = f
			continue
		if not line.contains("<") and not line.contains("&"):
			continue
		var t := _rx("nmcode", "(`+).*?\\1").sub(line, "", true)
		if _rx("nmtag", "(?<!\\\\)<(?:/?(?:b|strong|i|em|s|del|strike|code|span|mention[-a-z]*|date|h[1-6]|p|quote|todo|li|ul|ol|empty-block)(?:\\s[^<>]*)?|br\\s*/?)>").search(t) != null:
			return true
		if _rx("nment", "&(?:lt|gt|amp|quot|nbsp|#[0-9]{1,7}|#x[0-9a-fA-F]{1,6});").search(t) != null:
			return true
	return false


## Our Markdown -> what we send to Notion.
## users: {user_key(id): name} – "@Name" of a known, unique name becomes a person mention again.
static func to_notion(md: String, users: Dictionary = {}) -> String:
	var names := _mention_names(users)
	var lines := md.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var out := PackedStringArray()
	var fence := ""
	var prev_kind := ""                # "text" | "li" | "quote" | "" (a line that can be continued)
	var math := false
	for raw in lines:
		var line: String = raw
		if not fence.is_empty():
			out.append(line)
			if _closes_fence(line, fence):
				fence = ""
			continue
		if line.strip_edges() == "$$" or math:
			out.append(line)
			if line.strip_edges() == "$$":
				math = not math
			prev_kind = ""
			continue
		var f := _fence_of(line)
		if not f.is_empty():
			fence = f
			out.append(line)
			prev_kind = ""
			continue
		if line.strip_edges().is_empty():
			out.append(line)
			prev_kind = ""
			continue
		var starts := _starts_block(line)
		if not starts and not prev_kind.is_empty() and not out.is_empty():
			# a continuation line of the previous paragraph / list item / quote
			var last := out[out.size() - 1]
			var cont := line.strip_edges(true, false)
			out[out.size() - 1] = _strip_hard_break(last) + "<br />" + _marks_to_notion(cont, names)
			continue
		if prev_kind == "quote" and _rx("q", "^\\s*>\\s?").search(line) != null and not out.is_empty():
			var qm := _rx("q2", "^(\\s*>\\s?)(.*)$").search(line)
			var inner := qm.get_string(2)
			if not inner.strip_edges().is_empty() and not _starts_block(inner) and not out[out.size() - 1].strip_edges().trim_prefix(">").strip_edges().is_empty():
				out[out.size() - 1] = _strip_hard_break(out[out.size() - 1]) + "<br />" + _marks_to_notion(inner, names)
				continue
		out.append(_marks_to_notion(line, names))
		if _rx("li", "^\\s*(?:[-*+]|\\d{1,9}[.)])(?:\\s|$)").search(line) != null:
			prev_kind = "li"
		elif _rx("q3", "^\\s*>").search(line) != null:
			prev_kind = "quote"
		elif starts:
			prev_kind = ""
		else:
			prev_kind = "text"
	return "\n".join(out)

# ================================================================ from Notion: blocks

static func _convert(md: String, notion: bool, users: Dictionary = {}) -> String:
	var lines := md.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var out: Array[String] = []
	var fence := ""
	var list_stack: Array[Dictionary] = []          # <ul>/<ol> wrappers: {ordered, n}
	var open_block: Dictionary = {}                 # multi-line <h2 …> … </h2>: {tag, attrs}
	var i := 0
	while i < lines.size():
		var line: String = lines[i]
		i += 1
		if not fence.is_empty():
			out.append(line)
			if _closes_fence(line, fence):
				fence = ""
			continue
		var f := _fence_of(line)
		if not f.is_empty():
			fence = f
			out.append(line)
			continue
		var st := line.strip_edges()
		# empty blocks
		if st in ["<p />", "<p/>", "<p></p>", "<empty-block/>", "<empty-block />"]:
			out.append("")
			continue
		if notion:
			# v2 list wrappers
			if st in ["<ul>", "<ol>"] or _rx("ulopen", "^<(ul|ol)(\\s[^>]*)?>$").search(st) != null:
				list_stack.append({"ordered": st.begins_with("<ol"), "n": 0})
				continue
			if st in ["</ul>", "</ol>"]:
				if not list_stack.is_empty():
					list_stack.pop_back()
				continue
			# v1 block colour attribute at the end of the first line
			line = _rx("v1color", "\\s*\\{color=\"[a-z_]+\"\\}\\s*$").sub(line, "")
			# a container tag alone on its line: the content follows until the closing tag
			var om := _rx("bopen", "^\\s*<(h[1-6]|p|quote|todo|li)((?:\\s+[a-z-]+=\"[^\"]*\")*)\\s*>\\s*$").search(line)
			if om != null:
				open_block = {"tag": om.get_string(1), "attrs": _attrs(om.get_string(2)), "first": true}
				continue
			if not open_block.is_empty():
				if st == "</%s>" % open_block["tag"]:
					open_block = {}
					continue
				if st.is_empty():
					out.append("")
					continue
				if open_block["first"]:
					open_block["first"] = false
					line = _block_line(str(open_block["tag"]), open_block["attrs"], st, list_stack)
			else:
				var bm := _rx("bline", "^(\\s*)<(h[1-6]|p|quote|todo|li)((?:\\s+[a-z-]+=\"[^\"]*\")*)\\s*>(.*)</\\2>\\s*$").search(line)
				if bm != null:
					line = bm.get_string(1) + _block_line(bm.get_string(2), _attrs(bm.get_string(3)), bm.get_string(4), list_stack)
		out.append_array(_inline_line(line, notion, users))
	var result := out
	if notion:
		result = _join_lists(result)
	return _finish(result)


## Markdown line for one Notion container block.
static func _block_line(tag: String, attrs: Dictionary, text: String, list_stack: Array[Dictionary]) -> String:
	match tag:
		"p":
			return text
		"quote":
			return "> " + text
		"todo":
			return "- [%s] %s" % ["x" if str(attrs.get("checked", "false")) == "true" else " ", text]
		"li":
			var indent := "\t".repeat(maxi(list_stack.size() - 1, 0))
			if not list_stack.is_empty() and list_stack.back()["ordered"]:
				list_stack.back()["n"] = int(list_stack.back()["n"]) + 1
				return indent + "%d. %s" % [list_stack.back()["n"], text]
			return indent + "- " + text
	if tag.begins_with("h"):
		return "#".repeat(clampi(tag.substr(1).to_int(), 1, 6)) + " " + text
	return text


static func _attrs(s: String) -> Dictionary:
	var d := {}
	for m in _rx("attr", "([a-zA-Z_:][-a-zA-Z0-9_:.]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')").search_all(s):
		d[m.get_string(1).to_lower()] = m.get_string(2) if not m.get_string(2).is_empty() else m.get_string(3)
	return d


## Remove blank lines between list items of one list (Notion separates every block by a blank line).
static func _join_lists(lines: Array[String]) -> Array[String]:
	var out: Array[String] = []
	var fence := ""
	var in_list := false
	var pending := 0
	for line in lines:
		if not fence.is_empty():
			out.append(line)
			if _closes_fence(line, fence):
				fence = ""
			continue
		var f := _fence_of(line)
		if line.strip_edges().is_empty():
			pending += 1
			continue
		var is_item := _rx("li", "^\\s*(?:[-*+]|\\d{1,9}[.)])(?:\\s|$)").search(line) != null
		var is_cont := in_list and (line.begins_with("\t") or line.begins_with("  "))
		if pending > 0 and not (in_list and (is_item or is_cont)):
			for k in pending:
				out.append("")
		pending = 0
		out.append(line)
		if not f.is_empty():
			fence = f
			in_list = false
			continue
		in_list = is_item or is_cont
	for k in pending:
		out.append("")
	return out


static func _finish(lines: Array[String]) -> String:
	var out := PackedStringArray()
	var blank := 0
	var fence := ""
	for line in lines:
		if not fence.is_empty():
			out.append(line)
			if _closes_fence(line, fence):
				fence = ""
			continue
		var f := _fence_of(line)
		if not f.is_empty():
			fence = f
		if f.is_empty() and line.strip_edges().is_empty():
			blank += 1
			continue
		if blank > 0 and not out.is_empty():
			out.append("")
		blank = 0
		out.append(line)
	return "\n".join(out)


static func _trim(s: String) -> String:
	var a: Array[String] = []
	a.assign(s.split("\n"))
	return _finish(a)

# ================================================================ from Notion: inline

## One source line -> one or more lines (a <br /> splits the line, continuation keeps the list / quote prefix).
static func _inline_line(line: String, notion: bool, users: Dictionary = {}) -> Array[String]:
	if not line.contains("<") and not line.contains("&") and not (notion and line.contains("\\")):
		return [line]
	var table := line.strip_edges().begins_with("|")
	var ctx := {"links": 0, "plain": {}}
	var out := _split_inline(_inline(line, notion, table, users, ctx), notion)
	if int(ctx["links"]) == 0 or users.is_empty():
		return out
	# person mentions were written in the lossless link form; each one becomes "@Name" only where to_notion maps
	# the FINAL line back to exactly the same mentions (another mention / a letter / a date right next to it, a
	# link label around it, a longer name after it … keep the link form)
	var st := _settle(out, users, int(ctx["links"]))
	var plain: Dictionary = st["plain"]
	if plain.is_empty():
		return out
	if st["direct"]:
		return st["lines"]          # no emphasis marker touches a changed mention: rendering again gives the same lines
	var ctx2 := {"links": 0, "plain": plain}
	var out2 := _split_inline(_inline(line, notion, table, users, ctx2), notion)
	var names := _mention_names(users)
	if out2.size() != out.size():
		return out
	for k in out.size():
		if _mention_ids(_marks_to_notion(out2[k], names)) != _mention_ids(_marks_to_notion(out[k], names)):
			return out
	return out2


## Which of the `count` link-form mentions of the rendered lines (in order) may be written as plain "@Name":
## left to right, a mention stays plain only when to_notion yields exactly the same mentions as with the link.
## -> {plain: {ordinal: true}, lines: the lines with those mentions plain, direct: no emphasis marker next to a
## changed mention (then `lines` is exactly what _inline renders with `plain`)}. Nothing is made plain when the
## lines hold link-like text that _inline did not write (the ordinals would be unclear).
static func _settle(lines: Array[String], users: Dictionary, count: int) -> Dictionary:
	var names := _mention_names(users)
	var out := {}
	var res_lines: Array[String] = []
	var res := {"plain": out, "lines": res_lines, "direct": true}
	if names.is_empty():
		return res
	var rx := _rx("ulinks", "\\[@((?:[^\\]\\\\\\n]|\\\\.)*)\\]\\(" + USER_LINK + "([0-9a-fA-F-]{32,36})\\)")
	var total := 0
	for line in lines:
		total += rx.search_all(line).size()
	if total != count:
		return res
	var ord := 0
	for line in lines:
		var cur := line
		var pos := 0
		while true:
			var m := rx.search(cur, pos)
			if m == null:
				break
			var key := user_key(m.get_string(2))
			var s := m.get_start()
			var e := m.get_end()
			if ord >= 64:
				break                                   # pathological line: the rest stays in the (lossless) link form
			var nxt := rx.search(cur, e)
			var stop := nxt.get_end() if nxt != null else cur.length()
			var plain := "@" + _rx("unesc", "\\\\(.)").sub(m.get_string(1), "$1", true)
			var before := _mention_ids(_marks_to_notion(cur.substr(0, s), names))
			var with_link := _mention_ids(_marks_to_notion(cur.substr(0, stop), names))
			var cand := cur.substr(0, s) + plain + cur.substr(e)
			var with_plain := _mention_ids(_marks_to_notion(cand.substr(0, stop - (e - s) + plain.length()), names))
			if with_link == with_plain and with_link.size() > before.size() and with_link[before.size()] == key:
				out[ord] = true
				if (s > 0 and "*~>".contains(cur[s - 1])) or (e < cur.length() and "*~<".contains(cur[e])):
					res["direct"] = false
				cur = cand
				pos = s + plain.length()
			else:
				pos = e
			ord += 1
		res_lines.append(cur)
	return res


## Rendered inline text of one source line -> local lines (a <br /> splits it; continuation keeps the list / quote prefix).
static func _split_inline(text: String, notion: bool) -> Array[String]:
	if notion and text.ends_with("\\") and not text.ends_with("\\\\"):
		text = text.substr(0, text.length() - 1)          # v2 hard break at the end of a line
	if not text.contains("\n"):
		return [text]
	var parts := text.split("\n")
	var first := parts[0]
	var cont := ""
	var hm := _rx("h", "^\\s*#{1,6}\\s").search(first)
	if hm != null:
		return [" ".join(parts)]                           # a heading has no line breaks
	var lm := _rx("lim", "^(\\s*)((?:[-*+]|\\d{1,9}[.)]))(\\s+(?:\\[[ xX]\\]\\s+)?)").search(first)
	var qm := _rx("qm", "^(\\s*(?:>\\s?)+)").search(first)
	if lm != null:
		cont = lm.get_string(1) + " ".repeat(lm.get_string(2).length() + 1)
	elif qm != null:
		cont = qm.get_string(1)
		if not cont.ends_with(" "):
			cont += " "
	var out: Array[String] = [first.strip_edges(false, true)]
	for k in range(1, parts.size()):
		out.append(cont + parts[k].strip_edges(true, true) if not parts[k].strip_edges().is_empty() else cont.strip_edges(false, true))
	return out


## Token list -> Markdown. Tokens: {t: "x", v} text | {t: "o"/"c", k: kind, m: marker, raw: original tag}.
static func _inline(s: String, notion: bool, table: bool, users: Dictionary = {}, ctx: Dictionary = {}) -> String:
	var toks: Array[Dictionary] = []
	var n := s.length()
	var i := 0
	var buf := ""
	var stack: Array[Dictionary] = []      # open tags: {tag, kind, tok}
	var span_kinds: Array[String] = []      # per open <span>: kind it became ("" = dropped, "mark", "u")
	var mentions: Array[String] = []        # open <mention> hrefs
	var anchors: Array[String] = []         # open <a href> targets ("" = tag dropped)
	while i < n:
		var c := s[i]
		if c == "`":
			var run := _run_len(s, i)
			var close := _find_run(s, i + run, run)
			if close < 0:
				buf += s.substr(i, run)
				i += run
				continue
			buf += s.substr(i, close + run - i)
			i = close + run
			continue
		if c == "\\" and i + 1 < n:
			if notion and s.substr(i, 4) == "\\[\\[":
				var e := s.find("\\]\\]", i + 4)
				if e > 0 and not s.substr(i + 4, e - i - 4).contains("["):
					buf += "[[" + s.substr(i + 4, e - i - 4).replace("\\|", "|") + "]]"
					i = e + 4
					continue
			if notion and s[i + 1] == "<":
				# a literal <sup>/<sub> the user typed: sent with a word joiner after "<" -> literal again
				var lm := _rx("litsup", "^\\\\<\\x{2060}(/?)(sup|sub)>").search(s.substr(i, 12))
				if lm != null:
					buf += "\\<%s%s>" % [lm.get_string(1), lm.get_string(2)]
					i += lm.get_end()
					continue
				# Notion has no superscript / subscript and returns our <sup>/<sub> escaped. <u> is a Notion tag and
				# <mark> is sent as a span, so an escaped \<u> / \<mark> is literal text and stays escaped.
				var em := _rx("esctag", "^\\\\<(/?)(sup|sub)>").search(s.substr(i, 12))
				if em != null:
					buf += "<%s%s>" % [em.get_string(1), em.get_string(2)]
					i += em.get_end()
					continue
			buf += s.substr(i, 2)
			i += 2
			continue
		if c == "&":
			var am := _rx("ent", "^&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{2,8});").search(s.substr(i, 12))
			if am != null:
				var dec := MdHtml.unescape(am.get_string(0))
				if dec != am.get_string(0):
					if dec == "<":
						buf += "\\<"
						var jm := _rx("entsup", "^\\x{2060}(/?)(sup|sub)(?:>|&gt;)").search(s.substr(i + am.get_end(), 12)) if notion else null
						if jm != null:
							buf += "%s%s>" % [jm.get_string(1), jm.get_string(2)]
							i += jm.get_end()
					elif dec == "&" and _rx("entlike", "^(#x?[0-9a-fA-F]+|[a-zA-Z]+);").search(s.substr(i + am.get_end(), 12)) != null:
						buf += "&amp;"
					elif dec == char(0xA0):
						buf += " "
					else:
						buf += dec
					i += am.get_end()
					continue
			buf += c
			i += 1
			continue
		if c != "<":
			buf += c
			i += 1
			continue
		if notion and i + 1 < n and s[i + 1] == WJ:
			var um := _rx("rawsup", "^<\\x{2060}(/?)(sup|sub)>").search(s.substr(i, 8))
			if um != null:
				buf += "\\<%s%s>" % [um.get_string(1), um.get_string(2)]
				i += um.get_end()
				continue
		var tm := _rx("tag", "^<(/?)([a-zA-Z][a-zA-Z0-9-]*)((?:\\s+[a-zA-Z_:][-a-zA-Z0-9_:.]*(?:\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s\"'=<>`]+))?)*)\\s*(/?)>").search(s.substr(i, 600))
		if tm == null:
			buf += c
			i += 1
			continue
		var raw := tm.get_string(0)
		var closing := tm.get_string(1) == "/"
		var tag := tm.get_string(2).to_lower()
		var attrs := _attrs(tm.get_string(3))
		var self_close := tm.get_string(4) == "/"
		i += raw.length()
		# ---- line break
		if tag == "br":
			buf += raw if table else "\n"
			continue
		# ---- code span: literal content up to </code>
		if tag == "code" and not closing:
			var end := s.findn("</code>", i)
			if end >= 0:
				buf += _code_span(MdHtml.unescape(s.substr(i, end - i)))
				i = end + 7
				continue
			buf += raw
			continue
		# ---- emphasis
		if MARKS.has(tag):
			_flush(toks, buf)
			buf = ""
			if closing:
				_close(toks, stack, tag, raw)
			else:
				var tok := {"t": "o", "m": MARKS[tag], "raw": raw, "close_raw": "</%s>" % tag}
				toks.append(tok)
				stack.append({"tag": tag, "tok": tok})
			continue
		# ---- spans (colour / underline)
		if tag == "span":
			_flush(toks, buf)
			buf = ""
			if closing:
				var kind: String = span_kinds.pop_back() if not span_kinds.is_empty() else ""
				if kind == "mark":
					toks.append({"t": "x", "v": "</mark>"})
				elif kind == "u":
					toks.append({"t": "x", "v": "</u>"})
				continue
			var kind2 := ""
			var color := str(attrs.get("color", ""))
			if str(attrs.get("underline", "")) == "true":
				kind2 = "u"
			elif color.ends_with("_bg"):
				kind2 = "mark"
			span_kinds.append(kind2)
			if kind2 == "mark":
				toks.append({"t": "x", "v": "<mark>"})
			elif kind2 == "u":
				toks.append({"t": "x", "v": "<u>"})
			continue
		if not notion:
			buf += raw
			continue
		# ---- Notion only: <a href> (Notion writes links as [x](url); should it ever send the HTML form)
		if tag == "a":
			if closing:
				if not anchors.is_empty():
					var target: String = anchors.pop_back()
					if not target.is_empty():
						buf += "](%s)" % target
				else:
					buf += raw
				continue
			var a_href := str(attrs.get("href", "")).strip_edges()
			if self_close or s.findn("</a>", i) < 0:
				buf += raw                     # nothing to pair with: stays literal
				continue
			var safe := a_href.begins_with("http://") or a_href.begins_with("https://") or a_href.begins_with("mailto:")
			var url := a_href.replace(" ", "%20").replace("(", "%28").replace(")", "%29")
			anchors.append(url if safe else "")
			if safe:
				buf += "["
			continue
		# ---- Notion only: mentions, dates
		if tag == "date" or tag == "mention-date":
			buf += _date_text(attrs)
			continue
		if tag == "mention" or tag.begins_with("mention-"):
			var href := str(attrs.get("url", attrs.get("href", "")))
			if self_close:
				if href.begins_with("http"):
					buf += "<%s>" % href
				elif href.begins_with("user") or tag == "mention-user":
					# Notion gives no name for a self-closing person mention: the provider looks it up (GET /v1/users)
					buf += _emit_mention(user_key(href), "", users, ctx)
				else:
					buf += raw
				continue
			if closing:
				if not mentions.is_empty():
					var h: String = mentions.pop_back()
					buf += ("](%s)" % h) if h.begins_with("http") else ""
				continue
			if href.begins_with("user"):
				# a person mention with a label: one unit, kept losslessly (formatting inside the label is dropped)
				var mend := s.findn("</mention>", i)
				if mend >= 0 and not s.substr(i, mend - i).containsn("<mention"):
					var label := MdHtml.unescape(_rx("tags", "<[^<>]*>").sub(s.substr(i, mend - i), "", true))
					i = mend + 10
					buf += _emit_mention(user_key(href), label, users, ctx)
					continue
			mentions.append(href)
			if href.begins_with("http"):
				buf += "["
			elif href.begins_with("user"):
				if s.substr(i).begins_with("</"):
					# empty label: the looked-up name (or "user")
					var lname := str(users.get(user_key(href), "")).strip_edges().trim_prefix("@")
					buf += "@" + (lname if not lname.is_empty() else "user")
				elif i >= n or s[i] != "@":
					buf += "@"
			continue
		buf += raw
	_flush(toks, buf)
	# unmatched open tags stay literal
	for e in stack:
		e["tok"]["t"] = "x"
		e["tok"]["v"] = e["tok"]["raw"]
	return _render(toks)


## One person mention inside _inline: the link form, or "@Name" when _settle allowed it for this ordinal.
static func _emit_mention(key: String, label: String, users: Dictionary, ctx: Dictionary) -> String:
	var link := _mention_link(key, label, users)
	if not link.begins_with("[") or not ctx.has("links"):
		return link
	var ord := int(ctx["links"])
	ctx["links"] = ord + 1
	if (ctx["plain"] as Dictionary).has(ord):
		return "@" + _mention_name(key, label, users)
	return link


static func _flush(toks: Array[Dictionary], buf: String) -> void:
	if not buf.is_empty():
		toks.append({"t": "x", "v": buf})


static func _close(toks: Array[Dictionary], stack: Array[Dictionary], tag: String, raw: String) -> void:
	var want: String = MARKS[tag]
	for k in range(stack.size() - 1, -1, -1):
		var e: Dictionary = stack[k]
		if MARKS[e["tag"]] != want:
			continue
		# close everything opened after it as well (badly nested input): they stay literal text, escaped, so a
		# second pass cannot pair them with a later closing tag (from_notion stays a fixed point)
		for j in range(stack.size() - 1, k, -1):
			stack[j]["tok"]["t"] = "x"
			stack[j]["tok"]["v"] = "\\" + str(stack[j]["tok"]["raw"])
		stack.resize(k)
		var open: Dictionary = e["tok"]
		toks.append({"t": "c", "m": want, "raw": raw, "open": open})
		return
	toks.append({"t": "x", "v": raw})


## Render tokens: moves spaces out of markers, drops empty pairs, merges adjacent pairs of the same kind and
## falls back to the HTML tag where the Markdown marker would not be recognised (flanking rules).
static func _render(toks: Array[Dictionary]) -> String:
	# merge "</b><b>" (same marker, nothing in between)
	var k := 0
	while k + 1 < toks.size():
		var a: Dictionary = toks[k]
		var b: Dictionary = toks[k + 1]
		if a["t"] == "c" and b["t"] == "o" and a["m"] == b["m"]:
			# the closing tag's pair continues with the pair opened by b
			var opener: Dictionary = a["open"]
			for j in range(k + 2, toks.size()):
				if toks[j]["t"] == "c" and is_same(toks[j].get("open"), b):
					toks[j]["open"] = opener
					break
			toks.remove_at(k)
			toks.remove_at(k)
			continue
		k += 1
	# move whitespace out of pairs
	for idx in toks.size():
		var t: Dictionary = toks[idx]
		if t["t"] == "o" and idx + 1 < toks.size() and toks[idx + 1]["t"] == "x":
			var v: String = toks[idx + 1]["v"]
			var lead := v.length() - v.lstrip(" \t").length()
			if lead > 0 and lead < v.length():
				t["pre"] = v.substr(0, lead)
				toks[idx + 1]["v"] = v.substr(lead)
		if t["t"] == "c" and idx > 0 and toks[idx - 1]["t"] == "x":
			var v2: String = toks[idx - 1]["v"]
			var trail := v2.length() - v2.rstrip(" \t").length()
			if trail > 0 and trail < v2.length():
				t["post"] = v2.substr(v2.length() - trail)
				toks[idx - 1]["v"] = v2.substr(0, v2.length() - trail)
	# empty pairs and flanking
	for idx in toks.size():
		var t: Dictionary = toks[idx]
		if t["t"] != "c":
			continue
		var open: Dictionary = t["open"]
		var oi := _index_of(toks, open)
		if oi < 0:
			continue
		var inner := ""
		for j in range(oi + 1, idx):
			if toks[j]["t"] == "x":
				inner += str(toks[j]["v"])
			else:
				inner += "*"
		if inner.strip_edges().is_empty():
			open["drop"] = true
			t["drop"] = true
			continue
		var before := _char_before(toks, oi)
		var after := _char_after(toks, idx)
		var first := inner[0]
		var last := inner[inner.length() - 1]
		var ok_open := not _is_space(first) and (not _is_punct(first) or _is_space(before) or _is_punct(before))
		var ok_close := not _is_space(last) and (not _is_punct(last) or _is_space(after) or _is_punct(after))
		if not ok_open or not ok_close:
			open["html"] = true
			t["html"] = true
	# markers of the same character that touch each other (or touch a literal '*' / '~') form ONE delimiter run and
	# pair differently ("**a***b*", "*(***b***)*", "*****"): one of the pairs is written as its HTML tag instead
	for _i in 256:
		if not _fix_run(toks):
			break
	var out := ""
	for t in toks:
		match str(t["t"]):
			"x":
				out += str(t["v"])
			"o":
				out += str(t.get("pre", ""))
				if not t.get("drop", false):
					out += str(t["raw"]) if t.get("html", false) else str(t["m"])
			"c":
				if not t.get("drop", false):
					out += str(t["raw"]) if t.get("html", false) else str(t["m"])
				out += str(t.get("post", ""))
	return out


## Finds ONE marker that touches a marker or a literal of the same character and switches a pair to its HTML tag.
## Allowed is only the symmetric "***x***" (a '*' and a '**' pair opened together and closed together).
## Sequential pairs (close + open): the later pair becomes HTML; nested pairs: the inner one. -> true when changed.
static func _fix_run(toks: Array[Dictionary]) -> bool:
	for idx in toks.size():
		var t: Dictionary = toks[idx]
		if not _visible_marker(t):
			continue
		var ch := str(t["m"])[0]
		var p := _adjacent(toks, idx, -1)
		if p >= 0 and toks[p]["t"] == "x":
			var v := str(toks[p]["v"])
			if v.ends_with(ch) and not _escaped_end(v):
				_set_html(toks, t)
				return true
		var j := _adjacent(toks, idx, 1)
		if j < 0:
			continue
		var u: Dictionary = toks[j]
		if u["t"] == "x":
			if str(u["v"]).begins_with(ch):
				_set_html(toks, t)
				return true
			continue
		if not _visible_marker(u) or str(u["m"])[0] != ch:
			continue
		if _symmetric(toks, idx, j):
			continue
		_set_html(toks, u if u["t"] == "o" else t)
		return true
	return false


static func _visible_marker(t: Dictionary) -> bool:
	return (t["t"] == "o" or t["t"] == "c") and not t.get("drop", false) and not t.get("html", false)


## Index of the token whose output directly touches the marker of toks[idx] on side dir (-1 before, 1 after);
## -1 when whitespace or nothing is there. Empty text and dropped markers are skipped.
static func _adjacent(toks: Array[Dictionary], idx: int, dir: int) -> int:
	var t: Dictionary = toks[idx]
	if (dir < 0 and t.has("pre")) or (dir > 0 and t.has("post")):
		return -1
	var j := idx + dir
	while j >= 0 and j < toks.size():
		var u: Dictionary = toks[j]
		if u["t"] == "x":
			if not str(u["v"]).is_empty():
				return j
		else:
			var gap_near := u.has("post") if dir < 0 else u.has("pre")      # whitespace between u's marker and us
			var gap_far := u.has("pre") if dir < 0 else u.has("post")
			if gap_near:
				return -1
			if not u.get("drop", false):
				return j
			if gap_far:
				return -1
		j += dir
	return -1


## "***x***": a and b (adjacent, same kind) are a '*' and a '**' pair whose partners touch in mirrored order.
static func _symmetric(toks: Array[Dictionary], a: int, b: int) -> bool:
	var ta: Dictionary = toks[a]
	var tb: Dictionary = toks[b]
	if ta["t"] != tb["t"] or str(ta["m"])[0] != "*" or ta["m"] == tb["m"]:
		return false
	var pa := _index_of(toks, _partner(toks, ta))
	var pb := _index_of(toks, _partner(toks, tb))
	if pa < 0 or pb < 0:
		return false
	# o+o: the inner pair closes right before the outer one; c+c: the outer pair opened right before the inner one
	return _adjacent(toks, pb, 1) == pa


static func _partner(toks: Array[Dictionary], t: Dictionary) -> Dictionary:
	if t["t"] == "c":
		return t["open"]
	for u in toks:
		if u["t"] == "c" and is_same(u.get("open"), t):
			return u
	return {}


static func _set_html(toks: Array[Dictionary], t: Dictionary) -> void:
	t["html"] = true
	var p := _partner(toks, t)
	if not p.is_empty():
		p["html"] = true


## True when the last character of v is backslash-escaped (an odd number of backslashes before it).
static func _escaped_end(v: String) -> bool:
	var n := 0
	var k := v.length() - 2
	while k >= 0 and v[k] == "\\":
		n += 1
		k -= 1
	return n % 2 == 1


static func _char_before(toks: Array[Dictionary], idx: int) -> String:
	if toks[idx].has("pre"):
		return " "
	var j := idx - 1
	while j >= 0:
		var t: Dictionary = toks[j]
		if t["t"] == "c" and t.has("post"):
			return " "
		if t["t"] == "x":
			var v := str(t["v"])
			if not v.is_empty():
				return v[v.length() - 1]
		elif not t.get("drop", false):
			return "*"
		elif t.has("pre"):
			return " "
		j -= 1
	return " "


static func _char_after(toks: Array[Dictionary], idx: int) -> String:
	if toks[idx].has("post"):
		return " "
	var j := idx + 1
	while j < toks.size():
		var t: Dictionary = toks[j]
		if t["t"] == "o" and t.has("pre"):
			return " "
		if t["t"] == "x":
			var v := str(t["v"])
			if not v.is_empty():
				return v[0]
		elif not t.get("drop", false):
			return "*"
		elif t.has("post"):
			return " "
		j += 1
	return " "


static func _index_of(toks: Array[Dictionary], tok: Dictionary) -> int:
	for k in toks.size():
		if is_same(toks[k], tok):
			return k
	return -1


static func _date_text(attrs: Dictionary) -> String:
	var start := str(attrs.get("start", attrs.get("start-date", "")))
	var st := str(attrs.get("start-time", attrs.get("starttime", "")))
	var end := str(attrs.get("end", attrs.get("end-date", "")))
	var et := str(attrs.get("end-time", attrs.get("endtime", "")))
	var out := start + (" " + st if not st.is_empty() else "")
	if not end.is_empty() or not et.is_empty():
		out += " – " + end + (" " + et if not et.is_empty() else "")
	return out.strip_edges()


static func _code_span(code: String) -> String:
	var longest := 0
	var cur := 0
	for ch in code:
		if ch == "`":
			cur += 1
			longest = maxi(longest, cur)
		else:
			cur = 0
	var fence := "`".repeat(longest + 1)
	var pad := " " if code.begins_with("`") or code.ends_with("`") else ""
	return fence + pad + code + pad + fence

# ================================================================ to Notion: inline

## Names of `users` that can be turned back into mentions: [[name, id], …], longest first; a name that two
## users share is left out (it could not be told apart).
static func _mention_names(users: Dictionary) -> Array:
	if users.is_empty():
		return []
	var h := users.hash()
	if h == _names_key and not _names_val.is_empty():
		return _names_val
	var seen := {}
	for id in users:
		var name := str(users[id]).strip_edges().trim_prefix("@")
		if name.is_empty() or name.contains("\n") or name.contains("<") or name.contains(">"):
			continue
		seen[name] = "" if seen.has(name) else str(id)
	var out: Array = []
	for name: String in seen:
		if not str(seen[name]).is_empty():
			out.append([name, seen[name]])
	out.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]).length() > str(b[0]).length())
	_names_key = h
	_names_val = out
	return out


## Notion id with dashes (8-4-4-4-12) from a user_key.
static func _dashed(key: String) -> String:
	if key.length() != 32:
		return key
	return "%s-%s-%s-%s-%s" % [key.substr(0, 8), key.substr(8, 4), key.substr(12, 4), key.substr(16, 4), key.substr(20, 12)]


## Inline conversion of one line for Notion:
##   <mark> has no Notion form: send a yellow background span.
##   a typed literal \<sup> / \<sub> gets a word joiner after the "<" (see the header).
##   "@Name" of a known user (names from _mention_names) becomes <mention url="user://…"/>.
## Code spans are skipped, other backslash-escaped (literal) tags too.
static func _marks_to_notion(line: String, names: Array = []) -> String:
	if not line.contains("<mark>") and not line.contains("</mark>") and not line.contains("\\<") and not line.contains(USER_LINK) and (names.is_empty() or not line.contains("@")):
		return line
	var out := ""
	var i := 0
	var n := line.length()
	var depth := 0                        # open "[" of a link label (no mention inside a link)
	while i < n:
		var c := line[i]
		if c == "`":
			var run := _run_len(line, i)
			var close := _find_run(line, i + run, run)
			var end := i + run if close < 0 else close + run
			out += line.substr(i, end - i)
			i = end
			continue
		if c == "\\" and i + 1 < n:
			if depth > 0 and line.substr(i, 3) == "\\[@":
				# a link-form mention inside a link label, as the rich editor writes it (no nested links in Markdown:
				# it escapes the inner brackets) — only our own notion-user: ids look like this
				var em := _rx("ulinkesc", "^\\\\\\[@(.*?)\\\\\\]\\(" + USER_LINK + "([0-9a-fA-F-]{32,36})\\)").search(line.substr(i, 400))
				if em != null and user_key(em.get_string(2)).length() == 32:
					out += "<mention url=\"user://%s\"/>" % _dashed(user_key(em.get_string(2)))
					i += em.get_end()
					continue
			var lm := _rx("tolit", "^\\\\<(/?)(sup|sub)>").search(line.substr(i, 8)) if line[i + 1] == "<" else null
			if lm != null:
				out += "\\<" + WJ + lm.get_string(1) + lm.get_string(2) + ">"
				i += lm.get_end()
				continue
			out += line.substr(i, 2)
			i += 2
			continue
		if c == "[" and line.substr(i, 2) == "[@":
			# the lossless local form of a person mention: always exactly that person again (also inside a link label)
			var um := _rx("ulink", "^\\[@(?:[^\\]\\\\\\n]|\\\\.)*\\]\\(" + USER_LINK + "([0-9a-fA-F-]{32,36})\\)").search(line.substr(i, 400))
			if um != null and user_key(um.get_string(1)).length() == 32:
				out += "<mention url=\"user://%s\"/>" % _dashed(user_key(um.get_string(1)))
				i += um.get_end()
				continue
		if c == "]" and i + 1 < n and line[i + 1] == "(":
			# link / image destination: copied verbatim (a "…/@Name" handle URL is no mention)
			var dend := _dest_end(line, i + 1)
			depth = maxi(depth - 1, 0)
			out += line.substr(i, dend - i)
			i = dend
			continue
		if c == "<":
			var am := _rx("autolink", "^<[A-Za-z][A-Za-z0-9+.-]{1,31}:[^\\s<>]*>").search(line.substr(i, 2000))
			if am != null:
				out += am.get_string(0)              # autolink: verbatim
				i += am.get_end()
				continue
		if depth == 0 and (c == "h" or c == "w" or c == "H" or c == "W") and (i == 0 or not _is_word(line[i - 1])):
			# (not inside a link label: "[https://x](https://x)" must close its label; a "[" ends the URL, so a link-form
			# mention right after a URL stays a mention)
			var bm := _rx("bareurl", "^(?:[Hh][Tt][Tt][Pp][Ss]?://|[Ww][Ww][Ww]\\.)[^\\s<`\\\\\\[]*").search(line.substr(i, 2000))
			if bm != null:
				out += bm.get_string(0)              # bare URL (GFM autolink): verbatim
				i += bm.get_end()
				continue
		if c == "[":
			depth += 1
		elif c == "]":
			depth = maxi(depth - 1, 0)
		elif c == "@" and depth == 0 and not names.is_empty() and (i == 0 or not _is_word(line[i - 1])):
			var hit := false
			for pair: Array in names:
				var name := str(pair[0])
				if line.substr(i + 1, name.length()) == name and (i + 1 + name.length() >= n or not _is_word(line[i + 1 + name.length()])):
					out += "<mention url=\"user://%s\"/>" % _dashed(str(pair[1]))
					i += 1 + name.length()
					hit = true
					break
			if hit:
				continue
		if c == "<":
			if line.substr(i, 6) == "<mark>":
				out += "<span color=\"yellow_bg\">"
				i += 6
				continue
			if line.substr(i, 7) == "</mark>":
				out += "</span>"
				i += 7
				continue
		out += c
		i += 1
	return out


## Index after the ")" that closes the link destination opened at `open` (nested parentheses, escapes);
## `open` itself when it is not closed on this line.
static func _dest_end(line: String, open: int) -> int:
	var level := 0
	var k := open
	while k < line.length():
		var ch := line[k]
		if ch == "\\":
			k += 2
			continue
		if ch == "(":
			level += 1
		elif ch == ")":
			level -= 1
			if level == 0:
				return k + 1
		k += 1
	return open


static func _strip_hard_break(line: String) -> String:
	if line.ends_with("  "):
		return line.rstrip(" ")
	if line.ends_with("\\") and not line.ends_with("\\\\"):
		return line.substr(0, line.length() - 1)
	return line

# ================================================================ helpers

static func _starts_block(line: String) -> bool:
	return _rx("block", "^(?:\\s{0,3}#{1,6}(?:\\s|$)|\\s*(?:[-*+]|\\d{1,9}[.)])(?:\\s|$)|\\s*>|\\s*(?:```|~~~)|\\s{0,3}([-_*])(?:\\s*\\1){2,}\\s*$|\\s*\\||\\s*<|\\s*\\$\\$|\\s*!\\[)").search(line) != null


static func _fence_of(line: String) -> String:
	var m := _rx("fence", "^\\s{0,3}(`{3,}|~{3,})").search(line)
	return m.get_string(1) if m != null else ""


static func _closes_fence(line: String, fence: String) -> bool:
	var m := _rx("fclose", "^\\s{0,3}(`{3,}|~{3,})\\s*$").search(line)
	return m != null and m.get_string(1)[0] == fence[0] and m.get_string(1).length() >= fence.length()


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


static func _is_word(c: String) -> bool:
	if c == "_" or c == "@" or (c >= "0" and c <= "9") or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z"):
		return true
	return c.unicode_at(0) > 127 and not _is_punct(c) and not _is_space(c)


static func _is_space(c: String) -> bool:
	return c == " " or c == "\t" or c == "\n" or c == char(0xA0)


static func _is_punct(c: String) -> bool:
	var u := c.unicode_at(0)
	if u < 128:
		return (u >= 33 and u <= 47) or (u >= 58 and u <= 64) or (u >= 91 and u <= 96) or (u >= 123 and u <= 126)
	return (u >= 0x2010 and u <= 0x2027) or (u >= 0x2030 and u <= 0x205e) or u == 0xab or u == 0xbb

# ================================================================ titles

## Titles that mean "no title" (also the translated fallback an older version wrote into notes).
static func is_placeholder_title(title: String) -> bool:
	var t := title.strip_edges().to_lower()
	return t.is_empty() or t in ["untitled", "unbenannt", "ohne titel", "new page", "neue seite"]


## Plain text of a heading (markers removed) for use as a note / page title.
## Backslash escapes are resolved first (a literal "\*" stays a "*"), then emphasis runs of 1–3 markers, code
## ticks, the kept tags and link syntax are removed.
static func plain_title(text: String) -> String:
	var t := clean_html(text)
	# backslash escapes -> private-use placeholders, so their characters survive the marker removal
	var esc: Array[String] = []
	if t.contains("\\"):
		var acc := ""
		var k := 0
		while k < t.length():
			if t[k] == "\\" and k + 1 < t.length() and t.unicode_at(k + 1) < 128 and _is_punct(t[k + 1]):
				esc.append(t[k + 1])
				acc += char(0xE000 + esc.size() - 1)
				k += 2
				continue
			acc += t[k]
			k += 1
		t = acc
	t = t.replace("`", "")
	t = _rx("ttag", "</?(?:u|mark|sup|sub)>").sub(t, "", true)
	t = _rx("tlink", "\\[([^\\]]*)\\]\\([^)]*\\)").sub(t, "$1", true)
	t = t.replace("~~", "")
	# paired emphasis (innermost first), then any left-over flanking '*' runs
	var pair := _rx("tpair", "(?<![\\w*_])(\\*{1,3}|_{1,3})(?![\\s*_])(.+?)(?<![\\s*_])\\1(?![\\w*_])")
	for i in 4:
		var u := pair.sub(t, "$2", true)
		if u == t:
			break
		t = u
	t = _rx("tstar", "(?<![\\w*])\\*{1,3}(?=[^\\s*])|(?<=[^\\s*])\\*{1,3}(?![\\w*])").sub(t, "", true)
	for i in esc.size():
		t = t.replace(char(0xE000 + i), esc[i])
	return t.strip_edges()


## Repair the title / first heading of a note that went through the Notion sync:
##   * placeholder title ("Untitled"/"Unbenannt"/"") + body starting with "# X"  -> title X, heading removed
##   * body starting with "# <title>"                                               -> duplicated heading removed
## -> {title, body, changed}
static func repair_title(title: String, body: String) -> Dictionary:
	var lines := body.replace("\r\n", "\n").split("\n")
	var i := 0
	while i < lines.size() and lines[i].strip_edges().is_empty():
		i += 1
	if i >= lines.size():
		return {"title": title, "body": body, "changed": false}
	var hm := _rx("h1", "^#\\s+(.*?)\\s*#*\\s*$").search(lines[i])
	if hm == null:
		return {"title": title, "body": body, "changed": false}
	var heading := plain_title(hm.get_string(1))
	if heading.is_empty():
		return {"title": title, "body": body, "changed": false}
	if is_placeholder_title(title) or heading == plain_title(title) or heading == title.strip_edges():
		var rest := "\n".join(lines.slice(i + 1))
		while rest.begins_with("\n"):
			rest = rest.substr(1)
		return {"title": heading, "body": rest, "changed": true}
	return {"title": title, "body": body, "changed": false}
