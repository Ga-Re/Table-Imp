class_name SheetPrint
extends RefCounted
## Print / PDF of a character sheet (design 6.1): a self-contained HTML document built from a SheetSnapshot and opened in
## the system browser. Its print dialog does "Save as PDF" – "PDF" means the browser's save-as-PDF; Table Imp writes no PDF
## file itself (Godot has no print or PDF API).
##
## The document: <!DOCTYPE html>, utf-8, lang, one inline <style> (@page A4 / Letter, one .page per snapshot page, system
## fonts, black on white with the design's accent colour for rules and headings), no external URL, no web fonts. Every text
## is HTML-escaped; Markdown goes through MdHtml.to_html and is then sanitised to MdHtml's own tags WITHOUT attributes (links
## lose their tag, their text stays). Slots and counters are boxes for pencil use. The only script ever is the optional
## auto print. The snapshot kind comes from the setting sheet_view_print (paper / full / compact).

## Tags MdHtml.to_html writes (sync/md_html.gd) and the sanitiser keeps – without any attribute. "a" is not among them.
const TAGS: Array[String] = ["div", "br", "h1", "h2", "h3", "h4", "h5", "h6", "b", "i", "s", "code", "ul", "ol", "li", "blockquote",
	"pre", "table", "tr", "td", "th", "hr"]
const VOID_TAGS: Array[String] = ["br", "hr"]
## Elements whose text is dropped together with the tag.
const DROP_WITH_TEXT: Array[String] = ["script", "style", "iframe", "object", "noscript", "template", "svg", "math"]
const AUTO_PRINT := "<script>window.addEventListener('load',()=>window.print())</script>"
const PAPERS := {"a4": "A4", "letter": "Letter"}
const DEFAULT_COLOUR := "#8a5a12"
const BOX_FREE := "☐"
const BOX_USED := "■"


## The HTML document of a snapshot. opts: paper "a4" | "letter" (default: the snapshot's, else A4), auto_print (bool, default
## false), lang (default: the app language), colour ("#rrggbb", default a dark gold), date (text, default today),
## template_title (default: the title of the snapshot's template).
static func html(snap: Dictionary, opts: Dictionary = {}) -> String:
	var paper := str(opts.get("paper", snap.get("paper", "a4"))).to_lower()
	if not PAPERS.has(paper):
		paper = "a4"
	var lang := str(opts.get("lang", I18n.language))
	if not RegEx.create_from_string("^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})?$").search(lang):
		lang = "en"
	var colour := _colour(opts.get("colour", ""))
	var secs := {}
	for sec: Variant in snap.get("sections", []) if snap.get("sections") is Array else []:
		if sec is Dictionary and _has_content(sec):
			secs[str((sec as Dictionary).get("key", ""))] = sec
	var rows_css := {}
	var pages := PackedStringArray()
	var layout: Array = snap.get("pages", []) if snap.get("pages") is Array else []
	if not layout.is_empty():
		for pg: Variant in layout:
			var body := _page_rows(pg, secs, rows_css)
			if not body.is_empty():
				pages.append(body)
	if pages.is_empty():
		var flow := PackedStringArray()
		for sec: Variant in snap.get("sections", []) if snap.get("sections") is Array else []:
			if sec is Dictionary and secs.has(str((sec as Dictionary).get("key", ""))):
				flow.append(_section(sec))
		pages.append("<div class=\"flow\">%s</div>" % "".join(flow))
	var foot := _footer(snap, opts)
	var out := PackedStringArray()
	out.append("<!DOCTYPE html>\n<html lang=\"%s\">\n<head>\n<meta charset=\"utf-8\">\n" % esc(lang))
	out.append("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n")
	out.append("<title>%s</title>\n" % esc(str(snap.get("name", "")).strip_edges() + " – Table Imp"))
	out.append("<style>\n%s</style>\n</head>\n" % _css(PAPERS[paper], colour, rows_css))
	out.append("<body class=\"kind-%s\">\n" % esc(_kind(snap)))
	for i in pages.size():
		out.append("<section class=\"page\">\n")
		if i == 0:
			out.append(_header(snap))
		out.append(pages[i])
		out.append(foot)
		out.append("</section>\n")
	if bool(opts.get("auto_print", false)):
		out.append(AUTO_PRINT + "\n")
	out.append("</body>\n</html>\n")
	return "".join(out)


## Builds the snapshot of a character (kind from opts.kind, else the setting sheet_view_print) and writes its HTML to
## App.cache_dir("print")/<safe name>-<id>.html. opts: kind, paper, auto_print (default: setting sheet_print_auto), colour,
## lang. -> the absolute path, "" when the character is unknown or the file could not be written.
static func write(character_id: String, opts: Dictionary = {}) -> String:
	var text := document(character_id, opts)
	if text.is_empty():
		return ""
	var snap_name := str(Campaigns.get_character(character_id).get("name", ""))
	var path := App.cache_dir("print").path_join("%s-%s.html" % [safe_name(snap_name), safe_name(character_id)])
	return path if _save(path, text) else ""


## The HTML of a character with the print settings applied ("" when unknown). Used by write() and save_as().
static func document(character_id: String, opts: Dictionary = {}) -> String:
	var kind := str(opts.get("kind", SheetSettingsCard.setting("sheet_view_print")))
	if not (kind in ["paper", "full", "compact"]):
		kind = "paper"
	var snap := SheetSnapshot.build(character_id, kind, {"can_tick": false})
	if snap.is_empty():
		return ""
	snap["kind"] = kind
	var o := opts.duplicate()
	if not o.has("paper"):
		o["paper"] = str(SheetSettingsCard.setting("sheet_paper"))
	if not o.has("auto_print"):
		o["auto_print"] = bool(SheetSettingsCard.setting("sheet_print_auto"))
	if not o.has("colour"):
		o["colour"] = "#" + AppTheme.ACCENT.darkened(0.35).to_html(false)
	return html(snap, o)


## write() + open the file in the system browser (UI.open_link refuses file paths, so OS.shell_open).
static func open(character_id: String, opts: Dictionary = {}) -> void:
	var path := write(character_id, opts)
	if path.is_empty():
		App.toast(I18n.t("The sheet could not be prepared for printing."), "warning")
		return
	OS.shell_open(ProjectSettings.globalize_path(path))


## Save dialog → a copy of the HTML (without the automatic print dialog).
static func save_as(owner: Node, character_id: String) -> void:
	var char_name := str(Campaigns.get_character(character_id).get("name", ""))
	var done := func(path: String) -> void:
		var p := path if path.get_extension().to_lower() in ["html", "htm"] else path + ".html"
		var text := document(character_id, {"auto_print": false})
		if text.is_empty() or not _save(p, text):
			App.toast(I18n.t("The file could not be saved."), "warning")
		else:
			App.toast(I18n.t("Saved: %s") % p.get_file(), "info")
	UI.pick_file(owner, done, "save", ["*.html ; HTML"], I18n.t("Save the sheet as HTML"), safe_name(char_name) + ".html")


## Sanitises HTML (MdHtml output, but also anything else) to TAGS without attributes: other tags are dropped with their text
## kept, script-like elements with their text, every text is escaped again.
static func sanitize(html_in: String) -> String:
	var out := PackedStringArray()
	var skip := 0
	var skip_tag := ""
	for tok: Dictionary in MdHtml.tokenize(html_in):
		var t := str(tok.get("t", ""))
		var n := str(tok.get("n", ""))
		if skip > 0:
			if n == skip_tag:
				skip += 1 if t == "open" else -1
			continue
		match t:
			"text":
				out.append(esc(MdHtml.unescape(str(tok.get("v", "")))))
			"open":
				if n in DROP_WITH_TEXT:
					skip = 1
					skip_tag = n
				elif n in TAGS:
					out.append("<%s>" % n)
			"close":
				if n in TAGS and not (n in VOID_TAGS):
					out.append("</%s>" % n)
	return "".join(out)


## Markdown → sanitised HTML.
static func md(text: String) -> String:
	if text.strip_edges().is_empty():
		return ""
	return sanitize(MdHtml.to_html(text))


## HTML-escapes & < > " '.
static func esc(s: String) -> String:
	return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&#39;")


## A file-name part: ASCII letters, digits, "-" and "_" (umlauts become ae/oe/ue/ss), at most 48 characters; "sheet" when empty.
static func safe_name(s: String) -> String:
	var t := s.strip_edges()
	for pair: Array in [["ä", "ae"], ["ö", "oe"], ["ü", "ue"], ["Ä", "Ae"], ["Ö", "Oe"], ["Ü", "Ue"], ["ß", "ss"]]:
		t = t.replace(str(pair[0]), str(pair[1]))
	t = RegEx.create_from_string("[^A-Za-z0-9_-]+").sub(t, "-", true).strip_edges()
	while t.begins_with("-"):
		t = t.substr(1)
	while t.ends_with("-"):
		t = t.left(t.length() - 1)
	t = t.left(48)
	return t if not t.is_empty() else "sheet"

# ================================================================ parts

static func _kind(snap: Dictionary) -> String:
	var k := str(snap.get("kind", ""))
	if k in ["paper", "full", "compact"]:
		return k
	return "paper" if snap.get("pages") is Array and not (snap["pages"] as Array).is_empty() else "full"


static func _header(snap: Dictionary) -> String:
	var pic := ""
	var uri := str(snap.get("portrait", ""))
	if RegEx.create_from_string("^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$").search(uri):
		pic = "<img class=\"portrait\" alt=\"\" src=\"%s\">" % uri
	var line := str(snap.get("line", "")).strip_edges()
	return "<header class=\"head\">%s<div class=\"who\"><h1>%s</h1>%s</div></header>\n" % [pic, esc(str(snap.get("name", "")).strip_edges()),
		"<div class=\"line\">%s</div>" % esc(line) if not line.is_empty() else ""]


static func _footer(snap: Dictionary, opts: Dictionary) -> String:
	var bits := PackedStringArray(["Table Imp", esc(str(opts.get("date", Time.get_date_string_from_system())))])
	var tt := str(opts.get("template_title", ""))
	if tt.is_empty() and not str(snap.get("template", "")).is_empty():
		var t := SheetTemplates.get_template(str(snap["template"]))
		tt = t.title() if t != null else ""
	if not tt.strip_edges().is_empty():
		bits.append(esc(tt.strip_edges()))
	var attr := str(snap.get("attribution", "")).strip_edges()
	if not attr.is_empty():
		bits.append("<span class=\"attr\">%s</span>" % esc(attr))
	return "<footer class=\"foot\">%s</footer>\n" % " · ".join(bits)


static func _page_rows(pg: Variant, secs: Dictionary, rows_css: Dictionary) -> String:
	if not (pg is Dictionary):
		return ""
	var out := PackedStringArray()
	for row: Variant in (pg as Dictionary).get("rows", []) if (pg as Dictionary).get("rows") is Array else []:
		if not (row is Dictionary):
			continue
		var cols := PackedStringArray()
		var weights := PackedStringArray()
		var src_w: Array = (row as Dictionary).get("weights", []) if (row as Dictionary).get("weights") is Array else []
		var ci := 0
		for col: Variant in (row as Dictionary).get("cols", []) if (row as Dictionary).get("cols") is Array else []:
			var parts := PackedStringArray()
			for k: Variant in col if col is Array else []:
				if secs.has(str(k)):
					parts.append(_section(secs[str(k)]))
			if not parts.is_empty():
				cols.append("<div class=\"col\">%s</div>" % "".join(parts))
				weights.append("%dfr" % clampi(Store.i(src_w[ci], 1) if ci < src_w.size() else 1, 1, 12))
			ci += 1
		if cols.is_empty():
			continue
		var tmpl := " ".join(weights)
		if not rows_css.has(tmpl):
			rows_css[tmpl] = "r%d" % rows_css.size()
		out.append("<div class=\"row %s\">%s</div>\n" % [rows_css[tmpl], "".join(cols)])
	return "".join(out)


## True when a section has something to print (empty sections are left out).
static func _has_content(sec: Dictionary) -> bool:
	for row: Variant in sec.get("rows", []) if sec.get("rows") is Array else []:
		if not (row is Dictionary):
			continue
		var r: Dictionary = row
		if str(sec.get("kind", "")) == "text":
			if not str(r.get("label", "")).strip_edges().is_empty() or not str(r.get("md", "")).strip_edges().is_empty():
				return true
		else:
			return true
	return false


static func _section(sec: Dictionary) -> String:
	var kind := str(sec.get("kind", ""))
	var body := ""
	match kind:
		"grid":
			body = _grid(sec)
		"list":
			body = _list(sec)
		"table":
			body = _table(sec)
		"slots", "counters":
			body = _boxes(sec)
		_:
			body = _texts(sec)
	var more := Store.i(sec.get("more", 0))
	if more > 0:
		body += "<div class=\"more\">%s</div>" % esc(I18n.t("… and %d more") % more)
	var title := str(sec.get("title", "")).strip_edges()
	return "<div class=\"sec sec-%s k-%s\">%s%s</div>" % [esc(_ident(str(sec.get("key", "")))), esc(_ident(kind)),
		"<h2>%s</h2>" % esc(title) if not title.is_empty() else "", body]


static func _grid(sec: Dictionary) -> String:
	var cells := PackedStringArray()
	for row: Dictionary in _rows(sec):
		var sub := str(row.get("sub", ""))
		var mark := str(row.get("mark", ""))
		cells.append("<div class=\"cell\"><div class=\"lbl\">%s</div><div class=\"val\">%s%s</div>%s</div>" % [esc(str(row.get("label", ""))),
			esc(str(row.get("value", ""))), "<span class=\"mark\">%s</span>" % esc(mark) if not mark.is_empty() else "",
			"<div class=\"sub\">%s</div>" % esc(sub) if not sub.is_empty() else ""])
	return "<div class=\"grid\">%s</div>" % "".join(cells)


static func _list(sec: Dictionary) -> String:
	var items := PackedStringArray()
	for row: Dictionary in _rows(sec):
		var sub := str(row.get("sub", ""))
		var text := md(str(row.get("md", "")))
		items.append("<li>%s<span class=\"name\">%s</span><b class=\"num\">%s</b>%s%s</li>" % [_prof(row.get("prof")),
			esc(str(row.get("label", ""))), esc(str(row.get("value", ""))),
			"<span class=\"sub\">%s</span>" % esc(sub) if not sub.is_empty() else "",
			"<div class=\"md small\">%s</div>" % text if not text.is_empty() else ""])
	return "<ul class=\"list\">%s</ul>" % "".join(items)


static func _table(sec: Dictionary) -> String:
	var head := PackedStringArray()
	for c: Variant in sec.get("cols", []) if sec.get("cols") is Array else []:
		head.append("<th>%s</th>" % esc(str(c)))
	var rows := PackedStringArray()
	for row: Dictionary in _rows(sec):
		var cells := PackedStringArray()
		for c: Variant in row.get("cells", []) if row.get("cells") is Array else []:
			cells.append("<td>%s</td>" % esc(str(c)))
		rows.append("<tr>%s</tr>" % "".join(cells))
	return "<table class=\"tbl\">%s%s</table>" % ["<tr>%s</tr>" % "".join(head) if not head.is_empty() else "", "".join(rows)]


static func _boxes(sec: Dictionary) -> String:
	var rows := PackedStringArray()
	for row: Dictionary in _rows(sec):
		var mx := clampi(Store.i(row.get("max", 0)), 0, 60)
		var used := clampi(Store.i(row.get("used", 0)), 0, mx)
		var sub := str(row.get("sub", ""))
		rows.append("<div class=\"boxrow\"><span class=\"lbl\">%s</span><span class=\"boxes\">%s%s</span>%s</div>" % [esc(str(row.get("label", ""))),
			BOX_USED.repeat(used), BOX_FREE.repeat(mx - used), "<span class=\"sub\">%s</span>" % esc(sub) if not sub.is_empty() else ""])
	return "<div class=\"boxlist\">%s</div>" % "".join(rows)


static func _texts(sec: Dictionary) -> String:
	var out := PackedStringArray()
	for row: Dictionary in _rows(sec):
		var label := str(row.get("label", "")).strip_edges()
		var text := md(str(row.get("md", "")))
		if label.is_empty() and text.is_empty():
			continue
		var sub := str(row.get("sub", "")).strip_edges()
		out.append("<div class=\"entry\">%s%s</div>" % ["<h3>%s%s</h3>" % [esc(label), " <small>%s</small>" % esc(sub) if not sub.is_empty() else ""] if not label.is_empty() else "",
			"<div class=\"md\">%s</div>" % text if not text.is_empty() else ""])
	return "".join(out)


static func _rows(sec: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: Variant in sec.get("rows", []) if sec.get("rows") is Array else []:
		if row is Dictionary:
			out.append(row)
	return out


## Proficiency mark: ○ none, ◐ half, ● proficient, ◉ expertise.
static func _prof(v: Variant) -> String:
	if v == null:
		return ""
	var f := Store.f(v, 0.0)
	var m := "○"
	if f >= 2.0:
		m = "◉"
	elif f >= 1.0:
		m = "●"
	elif f > 0.0:
		m = "◐"
	return "<span class=\"prof\">%s</span>" % m


static func _ident(s: String) -> String:
	return RegEx.create_from_string("[^a-z0-9_-]").sub(s.to_lower(), "", true)


static func _colour(v: Variant) -> String:
	var s := str(v).strip_edges()
	if not s.begins_with("#"):
		s = "#" + s
	return s if RegEx.create_from_string("^#[0-9a-fA-F]{6}$").search(s) != null else DEFAULT_COLOUR


static func _save(path: String, text: String) -> bool:
	Store.ensure_dir(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.close()
	return true


static func _css(size: String, accent: String, rows_css: Dictionary) -> String:
	var c := """@page { size: PAPER; margin: 12mm; }
* { box-sizing: border-box; }
html, body { margin: 0; padding: 0; background: #fff; color: #111; }
body { font: 9.5pt/1.35 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
	-webkit-print-color-adjust: exact; print-color-adjust: exact; }
.page { break-after: page; page-break-after: always; display: flex; flex-direction: column; gap: 3mm; padding: 0; }
.page:last-of-type { break-after: auto; page-break-after: auto; }
@media screen { body { background: #e8e8e8; } .page { background: #fff; max-width: 210mm; margin: 6mm auto; padding: 10mm; box-shadow: 0 1px 6px rgba(0,0,0,.25); } }
.head { display: flex; gap: 4mm; align-items: center; border-bottom: 2px solid ACCENT; padding-bottom: 2mm; }
.head h1 { margin: 0; font-size: 20pt; }
.head .line { color: #444; font-size: 11pt; }
.portrait { width: 26mm; height: 26mm; object-fit: cover; border-radius: 2mm; border: 1px solid #999; }
.row { display: grid; gap: 3mm; align-items: start; }
.col { display: flex; flex-direction: column; gap: 3mm; min-width: 0; }
.flow { columns: 2; column-gap: 5mm; }
.flow .sec { margin-bottom: 3mm; }
.kind-compact .flow { columns: 3; }
.sec { break-inside: avoid; page-break-inside: avoid; border: 1px solid #bbb; border-radius: 1.5mm; padding: 2mm 2.5mm; }
.k-text { break-inside: auto; page-break-inside: auto; }
.sec h2 { margin: 0 0 1.5mm; font-size: 8pt; letter-spacing: .08em; text-transform: uppercase; color: ACCENT; border-bottom: 1px solid ACCENT; padding-bottom: .5mm; }
.grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(22mm, 1fr)); gap: 1.5mm; }
.cell { border: 1px solid #ccc; border-radius: 1mm; text-align: center; padding: 1mm; }
.cell .lbl { font-size: 7pt; text-transform: uppercase; color: #555; }
.cell .val { font-size: 13pt; font-weight: 700; }
.cell .sub { font-size: 9pt; }
.mark { color: ACCENT; font-size: 8pt; margin-left: 1mm; }
.list { list-style: none; margin: 0; padding: 0; }
.list li { display: flex; flex-wrap: wrap; gap: 1.5mm; align-items: baseline; border-bottom: 1px dotted #ccc; padding: .4mm 0; }
.list .name { flex: 1; }
.list .sub { color: #555; font-size: 8pt; }
.list .md { flex-basis: 100%; color: #333; }
.prof { width: 3mm; color: ACCENT; }
.tbl { width: 100%; border-collapse: collapse; }
.tbl th { text-align: left; font-size: 7.5pt; color: #555; border-bottom: 1px solid #999; }
.tbl td { border-bottom: 1px dotted #ccc; padding: .5mm 1mm .5mm 0; vertical-align: top; }
.boxrow { display: flex; gap: 2mm; align-items: baseline; padding: .4mm 0; }
.boxrow .lbl { min-width: 14mm; }
.boxes { font-size: 12pt; letter-spacing: .5mm; }
.boxrow .sub, .more, small { color: #555; font-size: 8pt; }
.entry { margin-bottom: 1.5mm; }
.entry h3 { margin: 0; font-size: 9.5pt; }
.md div { min-height: .6em; }
.md table { border-collapse: collapse; margin: 1mm 0; }
.md td, .md th { border: 1px solid #bbb; padding: .3mm 1.2mm; }
.md ul, .md ol { margin: .5mm 0; padding-left: 5mm; }
.md blockquote { margin: 1mm 0; padding-left: 2mm; border-left: 2px solid ACCENT; color: #333; }
.md pre { white-space: pre-wrap; font-size: 8pt; }
.small { font-size: 8pt; }
.foot { margin-top: auto; padding-top: 2mm; border-top: 1px solid ACCENT; color: #555; font-size: 7pt; }
"""
	c = c.replace("PAPER", size).replace("ACCENT", accent)
	for tmpl: Variant in rows_css:
		c += ".%s { grid-template-columns: %s; }\n" % [rows_css[tmpl], str(tmpl)]
	return c
