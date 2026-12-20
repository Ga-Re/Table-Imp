class_name TermLinker
extends RefCounted
## Terms in texts become links by themselves: rules & glossary, conditions, spells, monsters, items, damage types and
## weapon masteries of the enabled compendium sources (TermIndex). Each link carries the colour of its kind and shows a
## hover card (TermCard, through attach()); "Pin" keeps the card open (TermPins), "Open" opens the entry in the compendium.
##
##   bb = TermLinker.linkify_bbcode(bb, {"self_id": entry_id, "place": "compendium"})
##   TermLinker.attach(rich_text_label)               # hover cards for the links of the label
##
## A link is "dmc:cmp/<entry id>" (AppLinks.href) – damage types add "#dmg:<english type>", they open the damage types rule.
## Linking skips existing links ([url]), code, headings ([font_size]) and pictures, never crosses a tag, never links the
## entry's own name (opts.self_id) and links a term once per paragraph (opts.once).
## Settings: "term_links" (everywhere) and "term_links_notes" (notes, wiki, scene texts) – see enabled_for().

const SETTING := "term_links"
const SETTING_NOTES := "term_links_notes"
## Places that follow the notes setting too.
const NOTE_PLACES := ["notes", "wiki", "scenes"]
## Colour per kind (variant B of the preview); "" = the accent of the design. Made readable on the design's surface by kind_color().
const KIND_COLORS := {"rule": "#5cc8c0", "condition": "#f08a7e", "spell": "#b9a3f5", "damage": "", "monster": "#9ccc65",
	"item": "#64b5f6", "mastery": "#f48fb1"}
const KIND_ICONS := {"rule": "scroll", "condition": "heart-pulse", "spell": "wand-sparkles", "damage": "flame", "monster": "skull",
	"item": "package", "mastery": "swords"}
## English catalog keys (I18n.t).
const KIND_LABELS := {"rule": "Rule", "condition": "Condition##rules", "spell": "Spell", "damage": "Damage type", "monster": "Monster",
	"item": "Item##rules", "mastery": "Weapon mastery"}
## BBCode tags whose text is never linked.
const SKIP_TAGS := {"url": true, "code": true, "font_size": true, "img": true, "hint": true}
## BBCode tags that start a new paragraph (for "once per paragraph").
const BLOCK_TAGS := {"cell": true, "p": true, "br": true, "table": true}
## Minimum contrast of a kind colour on the design's surface.
const MIN_CONTRAST := 3.6
const DAMAGE_FRAG := "dmg:"

static var _color_cache: Dictionary = {}
static var _md_rx: RegEx = null

# ================================================================ settings / looks

## Should texts of this place get term links? place: "compendium", "bestiary", "play", "sheet", "notes", "wiki", "scenes" …
static func enabled_for(place: String = "") -> bool:
	if not bool(App.get_setting(SETTING, true)):
		return false
	if NOTE_PLACES.has(place):
		return bool(App.get_setting(SETTING_NOTES, true))
	return true


## Colour of a kind, readable on the surface of the design in use (light designs get darker shades).
static func kind_color(kind: String) -> Color:
	var bg := AppTheme.SURFACE
	var key := "%s|%s|%s" % [kind, bg.to_html(), AppTheme.ACCENT.to_html()]
	if _color_cache.has(key):
		return _color_cache[key]
	var hex := str(KIND_COLORS.get(kind, ""))
	var c := AppTheme.ACCENT if hex.is_empty() else Color(hex)
	c = readable(c, bg)
	_color_cache[key] = c
	return c


## `c` darkened (light background) or lightened (dark background) until it reads on `bg`.
static func readable(c: Color, bg: Color) -> Color:
	var light_bg := bg.get_luminance() > 0.5
	var out := c
	for i in 12:
		if contrast(out, bg) >= MIN_CONTRAST:
			break
		out = out.darkened(0.12) if light_bg else out.lightened(0.12)
	return out


## WCAG contrast ratio of two colours.
static func contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func _lum(c: Color) -> float:
	var ch := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * float(ch.call(c.r)) + 0.7152 * float(ch.call(c.g)) + 0.0722 * float(ch.call(c.b))


static func kind_icon(kind: String) -> String:
	return str(KIND_ICONS.get(kind, "book-open"))


static func kind_label(kind: String) -> String:
	return I18n.t(str(KIND_LABELS.get(kind, "Compendium")))

# ================================================================ links

## Link of a term target {id, frag}.
static func meta_for(target: Dictionary) -> String:
	var h := AppLinks.href("cmp", str(target.get("id", "")))
	var frag := str(target.get("frag", ""))
	return h + "#" + frag if not frag.is_empty() else h


## True for links this module styles (compendium links).
static func is_term_meta(meta: String) -> bool:
	return meta.begins_with(AppLinks.SCHEME + "cmp/")


static func _index(opts: Dictionary) -> TermIndex:
	var i: Variant = opts.get("index")
	return i if i is TermIndex else TermIndex.shared()


## The matches of a plain text that become links: [{start, end, meta, kind}] (filters of opts applied).
## opts: self_id, system (preferred game system), once ("paragraph" default | "text" | "all"), damage_words, kinds (Array),
##       lang (language of the text; default: text_lang()), index (TermIndex, tests), place (enabled_for).
static func matches(text: String, opts: Dictionary = {}, para_breaks: bool = true) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if opts.has("place") and not enabled_for(str(opts["place"])):
		return out
	var idx := _index(opts)
	var once := str(opts.get("once", "paragraph"))
	var self_id := str(opts.get("self_id", ""))
	var system := str(opts.get("system", ""))
	var kinds: Array = opts.get("kinds", [])
	var seen := {}
	var next_nl := text.find("\n") if para_breaks else -1
	var fopts := opts
	if not opts.has("lang"):
		fopts = opts.duplicate()
		fopts["lang"] = text_lang(idx, self_id)
	for m: Dictionary in idx.find(text, fopts):
		var start := int(m["start"])
		while next_nl >= 0 and next_nl < start:
			if once == "paragraph":
				seen.clear()
			next_nl = text.find("\n", next_nl + 1)
		var t := TermIndex.pick(m["term"], system, self_id)
		if t.is_empty():
			continue
		if not kinds.is_empty() and not kinds.has(str(t["kind"])):
			continue
		var key := "%s#%s" % [t["id"], t["frag"]]
		if once != "all" and seen.has(key):
			continue
		seen[key] = true
		out.append({"start": start, "end": int(m["end"]), "meta": meta_for(t), "kind": str(t["kind"])})
	return out


## Language of a text for matching: the language of the entry it belongs to (self_id), else – when the terms come in
## several languages – the app's language, else "" (no preference).
static func text_lang(idx: TermIndex, self_id: String = "") -> String:
	if not self_id.is_empty():
		var row := Compendium.get_row(self_id)
		if not row.is_empty():
			var l := str(Compendium.get_source(str(row.get("source", ""))).get("language", ""))
			if not l.is_empty():
				return l.get_slice("-", 0)
	if idx.languages().size() > 1:
		return I18n.language.get_slice("-", 0).get_slice("_", 0)
	return ""


static func _open(meta: String, kind: String) -> String:
	return "[url=%s][color=#%s]" % [meta, kind_color(kind).to_html(false)]


const _CLOSE := "[/color][/url]"


## Terms of a BBCode text become coloured links. Existing markup stays intact: no link inside [url], [code], [font_size]
## (headings), [img] or [hint], none across a tag. opts: see matches().
static func linkify_bbcode(bb: String, opts: Dictionary = {}) -> String:
	if bb.is_empty() or (opts.has("place") and not enabled_for(str(opts["place"]))):
		return bb
	if _index(opts).is_empty():
		return bb
	# the text between the tags; chunk = [plain start, bb start, length, skipped]
	var plain := PackedStringArray()
	var chunks: Array = []
	var pos := 0
	var i := 0
	var n := bb.length()
	var skip := 0
	while i < n:
		var lb := bb.find("[", i)
		var stop := n if lb < 0 else lb
		var rb := bb.find("]", lb) if lb >= 0 else -1
		if stop > i:
			chunks.append([pos, i, stop - i, skip > 0])
			plain.append(bb.substr(i, stop - i))
			pos += stop - i
		if lb >= 0 and rb < 0:
			# an unclosed "[": the rest is text that is not linked
			chunks.append([pos, lb, n - lb, true])
			plain.append(bb.substr(lb))
			pos += n - lb
		if lb < 0 or rb < 0:
			break
		var tag := bb.substr(lb + 1, rb - lb - 1)
		var closing := tag.begins_with("/")
		var name := tag.trim_prefix("/").get_slice("=", 0).get_slice(" ", 0).to_lower()
		if SKIP_TAGS.has(name):
			skip = maxi(0, skip + (-1 if closing else 1))
		if BLOCK_TAGS.has(name):
			plain.append("\n")
			pos += 1
		i = rb + 1
	var text := "".join(plain)
	# every match first; "once" is applied below to the matches that are linked (one in a skipped tag uses up nothing)
	var once := str(opts.get("once", "paragraph"))
	var all_opts := opts.duplicate()
	all_opts["once"] = "all"
	var found := matches(text, all_opts)
	if found.is_empty():
		return bb
	var out := PackedStringArray()
	var last := 0
	var ci := 0
	var seen := {}
	var next_nl := text.find("\n")
	for m: Dictionary in found:
		var s := int(m["start"])
		var e := int(m["end"])
		while next_nl >= 0 and next_nl < s:
			if once == "paragraph":
				seen.clear()
			next_nl = text.find("\n", next_nl + 1)
		while ci < chunks.size() and int(chunks[ci][0]) + int(chunks[ci][2]) <= s:
			ci += 1
		if ci >= chunks.size():
			break
		var ch: Array = chunks[ci]
		if bool(ch[3]) or s < int(ch[0]) or e > int(ch[0]) + int(ch[2]):
			continue
		if once != "all" and seen.has(str(m["meta"])):
			continue
		seen[str(m["meta"])] = true
		var bs := int(ch[1]) + s - int(ch[0])
		var be := int(ch[1]) + e - int(ch[0])
		out.append(bb.substr(last, bs - last))
		out.append(_open(str(m["meta"]), str(m["kind"])) + bb.substr(bs, be - bs) + _CLOSE)
		last = be
	out.append(bb.substr(last))
	return "".join(out)


## Terms of a Markdown text become links "[term](dmc:cmp/…)". Skips fenced code, headings, tables' delimiter rows, code
## spans, links, wiki links, pictures, HTML tags and web addresses. opts: see matches().
static func linkify_markdown(md: String, opts: Dictionary = {}) -> String:
	if md.is_empty() or (opts.has("place") and not enabled_for(str(opts["place"]))):
		return md
	if _index(opts).is_empty():
		return md
	if _md_rx == null:
		_md_rx = RegEx.create_from_string("`[^`]*`|!?\\[\\[[^\\]]*\\]\\]|!?\\[[^\\]]*\\]\\([^)]*\\)|<[^>]+>|https?://\\S+|\\[[^\\]]*\\]")
	var lines := md.split("\n")
	var in_code := false
	var once := str(opts.get("once", "paragraph"))
	var seen_opts := opts.duplicate()
	seen_opts["once"] = "all"             # per line; paragraphs are tracked here
	var seen := {}
	for li in lines.size():
		var line := lines[li]
		var st := line.strip_edges()
		if st.begins_with("```") or st.begins_with("~~~"):
			in_code = not in_code
			continue
		if in_code or st.begins_with("#") or RichTable.is_delimiter_row(st):
			continue
		if st.is_empty() or st.begins_with("|") or st.begins_with("- ") or st.begins_with("* ") or st.begins_with("+ ") \
				or (st.length() > 1 and st[0].is_valid_int() and (st.contains(". ") or st.contains(") "))):
			if once == "paragraph":
				seen.clear()
		if st.is_empty():
			continue
		var guard: Array = []
		for g in _md_rx.search_all(line):
			guard.append([g.get_start(), g.get_end()])
		var found := matches(line, seen_opts, false)
		if found.is_empty():
			continue
		var out := ""
		var last := 0
		for m: Dictionary in found:
			var s := int(m["start"])
			var e := int(m["end"])
			var blocked := false
			for g: Array in guard:
				if s < int(g[1]) and e > int(g[0]):
					blocked = true
					break
			var key := str(m["meta"])
			if blocked or (once != "all" and seen.has(key)):
				continue
			seen[key] = true
			out += line.substr(last, s - last) + "[%s](%s)" % [line.substr(s, e - s), key]
			last = e
		lines[li] = out + line.substr(last)
	return "\n".join(lines)

## A Callable for the linkify option of the stat blocks (StatBlockD / StatBlockG opts.linkify): BBCode -> BBCode with the
## term links of `opts` (see matches(); place, self_id, system …).
static func linker(opts: Dictionary = {}) -> Callable:
	var o := opts.duplicate()
	return func(bb: String) -> String: return TermLinker.linkify_bbcode(bb, o)


## The linkify options of a stat block: opts.linkify (texts) and opts.linkify_damage (resistance / immunity /
## vulnerability lines: bare damage types link as damage types, "Blitz" is the damage type, not the spell).
static func statblock_opts(opts: Dictionary = {}) -> Dictionary:
	var d := opts.duplicate()
	d["damage_words"] = true
	return {"linkify": linker(opts), "linkify_damage": linker(d)}


## Hover cards for several labels at once (e.g. a stat block's text_labels()).
static func attach_all(labels: Array, owner: Node = null) -> void:
	for l: Variant in labels:
		if l is RichTextLabel:
			attach(l, owner)


## Markdown -> BBCode with the term links of a place (reader views: notes, wiki, scenes, link windows …). md_opts go to
## Markdown.to_bbcode, opts to linkify_bbcode (place, self_id …). Linking happens after the Markdown so links keep the
## colour of their kind.
static func markdown_bb(md: String, opts: Dictionary = {}, md_opts: Dictionary = {}) -> String:
	return linkify_bbcode(Markdown.to_bbcode(md, md_opts), opts)

# ================================================================ cards

## Hover cards for the compendium links of a RichTextLabel (the label's own click handling stays as it is).
## owner: the view (unused for now; kept so callers can pass it like AppLinks.wire).
static func attach(rt: RichTextLabel, _owner: Node = null) -> void:
	if rt == null or rt.get_node_or_null("TermHover") != null:
		return
	var h := TermHover.new()
	h.name = "TermHover"
	rt.add_child(h, false, Node.INTERNAL_MODE_BACK)


## What a card shows: {exists, id, meta, kind, title, title_en, text_md (Markdown, short), licence, source}.
static func describe(meta: String) -> Dictionary:
	var l := AppLinks.parse(meta)
	var out := {"exists": false, "id": str(l.get("id", "")), "meta": meta, "kind": "rule", "title": "", "title_en": "", "text_md": "",
		"licence": "", "source": "", "picture": ""}
	if str(l.get("kind", "")) != "cmp":
		return out
	var id := str(l["id"])
	var row := Compendium.get_row(id)
	if row.is_empty():
		return out
	var e := Compendium.get_entry(id)
	var src := Compendium.get_source(str(row.get("source", "")))
	var kind := TermIndex.kind_of_row(row)
	var title := str(e.get("name", row.get("name", "")))
	var en := str(row.get("name_en", e.get("name_en", "")))
	if en.is_empty() and e.has("name_en"):
		en = str(e["name_en"])
	var text := short_text(e, row, kind)
	var frag := str(l.get("frag", ""))
	if frag.begins_with(DAMAGE_FRAG):
		var d := TermIndex.damage_type(frag.substr(DAMAGE_FRAG.length()))
		if not d.is_empty():
			kind = "damage"
			var de := str(src.get("language", "en")) == "de"
			title = str(d[0]) if de else str(d[1])
			en = str(d[1])
			var own := damage_text(str(e.get("body_md", "")), title)
			if not own.is_empty():
				text = own
	out.merge({"exists": true, "id": id, "kind": kind if not kind.is_empty() else "rule", "title": title,
		"title_en": en if en != title else "", "text_md": text, "licence": licence_label(row, src), "source": str(row.get("source", "")),
		"picture": entry_picture(row)}, true)
	return out


## The picture assigned to a compendium entry in the Compendium (library item id, "" = none): a condition's picture on
## tokens, else the entry's picture (CompArt; monsters their portrait). The active world's assignment wins.
static func entry_picture(row: Dictionary) -> String:
	if str(row.get("type", "")) == "condition":
		var key := CompConditions.key_for_row(row)
		return Conditions.picture_of(key) if not key.is_empty() else ""     # its Compendium picture, not the token effect
	return CompArt.picture_of(CompArt.art_of_row(row))


## Short text of a card (Markdown): conditions their effects, monsters type + values, spells and items their line + the
## first paragraph, rules the first paragraph.
static func short_text(e: Dictionary, row: Dictionary, kind: String) -> String:
	var body := str(e.get("body_md", ""))
	var summary := (Compendium.row_summary(row) if row.has("summary") else str(e.get("summary", ""))).strip_edges()
	match kind:
		"condition":
			return _cut(body.strip_edges(), 900) if not body.strip_edges().is_empty() else summary
		"monster":
			var d: Dictionary = e.get("data", {}) if e.get("data") is Dictionary else {}
			var vals := I18n.t("AC %s · %s HP · CR %s") % [str(d.get("ac", "–")), str(d.get("hp", "–")), str(d.get("cr", "–"))]
			return ("*%s*\n\n" % summary if not summary.is_empty() else "") + vals
		"spell", "item":
			var p := first_paragraph(body)
			return ("*%s*" % summary if not summary.is_empty() else "") + ("\n\n" + p if not p.is_empty() else "")
	var fp := first_paragraph(body)
	return fp if not fp.is_empty() else summary


## First paragraph of Markdown that is text (no heading, table, rule line), at most max_len characters.
static func first_paragraph(md: String, max_len: int = 420) -> String:
	for block in md.replace("\r\n", "\n").split("\n\n", false):
		var b := block.strip_edges()
		if b.is_empty() or b.begins_with("#") or b.begins_with("|") or b.begins_with("---") or b.begins_with("!["):
			continue
		return _cut(b.trim_prefix("> "), max_len)
	return ""


static func _cut(s: String, max_len: int) -> String:
	if s.length() <= max_len:
		return s
	var head := s.substr(0, max_len)
	var at := maxi(head.rfind(". "), head.rfind("\n"))
	if at > max_len / 2:
		return head.substr(0, at + 1).strip_edges() + " …"
	return head.strip_edges() + " …"


## The line of one damage type in the damage types rule ("***Feuer:*** Flammen, unerträgliche Hitze."), "" if none.
static func damage_text(body: String, type_name: String) -> String:
	var rx := RegEx.create_from_string("\\*{2,3}\\s*" + _rx_escape(type_name) + "\\s*[:.]\\s*\\*{2,3}\\s*([^*\\n]+)")
	var m := rx.search(body)
	return m.get_string(1).strip_edges() if m != null else ""


static func _rx_escape(s: String) -> String:
	var out := ""
	for c in s:
		out += "\\" + c if "\\^$.|?*+()[]{}".contains(c) else c
	return out


## "SRD 5.2.1 · CC BY 4.0": the document (from the source's attribution or name) and the licence of an entry.
static func licence_label(row: Dictionary, src: Dictionary) -> String:
	var lic := str(row.get("license", "")) if not str(row.get("license", "")).is_empty() else str(src.get("license", ""))
	if lic.begins_with("CC-") or lic.begins_with("OGL-"):
		lic = lic.replace("-", " ")
	var doc := ""
	var m := RegEx.create_from_string("(?:System Reference Document|SRD)\\s*(\\d+(?:\\.\\d+)*)").search(
		str(src.get("attribution", "")) + " " + str(src.get("name", "")))
	if m != null:
		doc = "SRD " + m.get_string(1)
	elif not str(src.get("name", "")).is_empty():
		doc = str(src["name"])
	return " · ".join(PackedStringArray([doc, lic].filter(func(x: String) -> bool: return not x.is_empty())))
