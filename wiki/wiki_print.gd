class_name WikiPrint
extends RefCounted
## The print view of wiki entries (plan docs/PLAN-wiki-merge.md §7): one entry or the listed ones as a compact HTML sheet
## in the system browser, which prints it or saves it as PDF (like the character sheet, SheetPrint).
##   GM version: everything (the secrets in a framed box).
##   Players' version (players_cid): what the players of that campaign know – unknown entries out, rumours with their heard
##   text only, no GM parts, no held back sections or tabs, no GM-only fields.
## The profile fields are a box, the sections follow as headings, the main picture is small at the side.

const CSS := """
@page { size: A4; margin: 14mm; }
body { font-family: Georgia, 'Times New Roman', serif; font-size: 10.5pt; color: #1d1b18; line-height: 1.38; margin: 0; }
article { page-break-inside: auto; margin-bottom: 10mm; padding-bottom: 6mm; border-bottom: 1px solid #d8d2c6; }
article:last-child { border-bottom: none; }
h1 { font-size: 18pt; margin: 0 0 1mm; }
h2 { font-size: 12pt; margin: 4mm 0 1mm; color: %s; border-bottom: 1px solid #e3ddd1; }
h3 { font-size: 11pt; margin: 3mm 0 1mm; }
.kind { font: 8.5pt sans-serif; text-transform: uppercase; letter-spacing: .06em; color: %s; }
.summary { font-style: italic; color: #4a453d; margin: 1mm 0 2mm; }
.top { display: flex; gap: 5mm; align-items: flex-start; }
.top .main { flex: 1; }
.pic { width: 42mm; max-height: 55mm; object-fit: cover; border-radius: 2mm; }
table.profile { border-collapse: collapse; font: 9pt sans-serif; margin: 1mm 0 2mm; }
table.profile td { padding: .6mm 2.5mm .6mm 0; vertical-align: top; }
table.profile td:first-child { color: #6b6457; white-space: nowrap; }
.secret { border: 1.5px solid #b8912f; background: #fbf5e6; padding: 2mm 3mm; margin: 3mm 0; }
.secret b { color: #8a6a12; font: 8.5pt sans-serif; text-transform: uppercase; }
.rumour { font-style: italic; color: #4a453d; }
.rel { font: 9pt sans-serif; color: #4a453d; }
table { border-collapse: collapse; }
td, th { border: 1px solid #ddd6c8; padding: .8mm 2mm; }
"""


## The HTML of the entries (ids in order). players_cid "" = GM version.
static func html(ids: Array, players_cid: String = "", title: String = "", auto_print: bool = false) -> String:
	var accent := "#" + AppTheme.ACCENT.darkened(0.35).to_html(false)
	var out := PackedStringArray()
	out.append("<!DOCTYPE html>\n<html lang=\"%s\">\n<head>\n<meta charset=\"utf-8\">\n" % SheetPrint.esc(I18n.language))
	out.append("<title>%s</title>\n<style>%s</style>\n</head>\n<body>\n" % [SheetPrint.esc(title if not title.is_empty() else "Table Imp"), CSS % [accent, accent]])
	for id: Variant in ids:
		var n := Notes.get_note(str(id))
		if n.is_empty() or not Wiki.is_page(n):
			continue
		var a := article(n, players_cid)
		if not a.is_empty():
			out.append(a)
	if auto_print:
		out.append(SheetPrint.AUTO_PRINT + "\n")
	out.append("</body>\n</html>\n")
	return "".join(out)


static func article(n: Dictionary, players_cid: String) -> String:
	var id := str(n["id"])
	var state := Wiki.known(players_cid, id) if not players_cid.is_empty() else "known"
	if state == "unknown":
		return ""
	var wid := Wiki.world_id_of(n)
	var t := WikiTpl.get_tpl(wid, Wiki.kind_of(n))
	var out := PackedStringArray(["<article>\n"])
	out.append("<div class=\"kind\">%s</div>\n<h1>%s</h1>\n" % [SheetPrint.esc(I18n.t(str(t.get("label", "")))), SheetPrint.esc(str(n["title"]))])
	if state == "rumour":
		var heard := Wiki.rumour(players_cid, id)
		out.append("<p class=\"rumour\">%s</p>\n" % SheetPrint.esc(heard if not heard.is_empty() else I18n.t("You have only heard of it.")))
		out.append("</article>\n")
		return "".join(out)
	var top := PackedStringArray()
	var summary := str(Wiki.field(n, "summary")).strip_edges()
	if not summary.is_empty():
		top.append("<p class=\"summary\">%s</p>\n" % SheetPrint.esc(summary))
	var rows := PackedStringArray()
	for f: Dictionary in t.get("fields", []):
		var key := str(f["key"])
		if key == "summary" or WikiTplStd.SECTION_TYPES.has(str(f["type"])) or str(f["type"]) == "image":
			continue
		if not players_cid.is_empty() and (bool(f.get("gm", false)) or Wiki.is_held(players_cid, id, "f:" + key)):
			continue
		var v := WikiMigrate.format_number(Wiki.field(n, key), key) if str(f["type"]) == "number" else _value(Wiki.field(n, key))
		if not v.is_empty():
			rows.append("<tr><td>%s</td><td>%s</td></tr>" % [SheetPrint.esc(I18n.t(str(f["label"]))), SheetPrint.esc(v)])
	if not rows.is_empty():
		top.append("<table class=\"profile\">%s</table>\n" % "".join(rows))
	var rels := PackedStringArray()
	for l: Dictionary in Wiki.links(n):
		if not players_cid.is_empty() and Wiki.known(players_cid, str(l["id"])) == "unknown":
			continue
		rels.append("%s: %s" % [I18n.t(str(Wiki.relation(str(l["rel"]))[1])), str(l["title"])])
	if not rels.is_empty():
		top.append("<p class=\"rel\">%s</p>\n" % SheetPrint.esc(" · ".join(rels)))
	var pic := Wiki.image_path(n)
	out.append("<div class=\"top\"><div class=\"main\">%s</div>%s</div>\n" % ["".join(top),
		"<img class=\"pic\" src=\"%s\" alt=\"\">" % SheetPrint.esc(_file_url(pic)) if not pic.is_empty() else ""])
	var md := Wiki.players_md(players_cid, n) if not players_cid.is_empty() else _gm_md(n, t)
	out.append(SheetPrint.md(_plain_links(md)))
	if players_cid.is_empty():
		var secret := Wiki.gm_text(str(n.get("body", ""))).strip_edges()
		if not secret.is_empty():
			out.append("<div class=\"secret\"><b>%s</b>%s</div>\n" % [SheetPrint.esc(I18n.t(WikiTpl.section_label(t, "secret"))), SheetPrint.md(_plain_links(secret))])
	out.append("</article>\n")
	return "".join(out)


## Everything of the page for the GM (the secrets come in their own box).
static func _gm_md(n: Dictionary, t: Dictionary) -> String:
	var body := str(n.get("body", ""))
	var parts := PackedStringArray([WikiSections.get_text(body, "body", t)])
	for skey: String in WikiSections.text_keys(t):
		if skey.begins_with("f:"):
			var txt := Wiki.strip_gm(WikiSections.get_text(body, skey, t)).strip_edges()
			if not txt.is_empty():
				parts.append("## %s\n\n%s" % [WikiSections.heading_for(skey, t), txt])
	for name: String in WikiSections.tab_names(n):
		var txt := Wiki.strip_gm(WikiSections.tab_text(n, name)).strip_edges()
		if not txt.is_empty():
			parts.append("## %s\n\n%s" % [name, txt])
	return "\n\n".join(parts)


## Typed links and [[links]] read as their names on paper; pictures in the text go.
static func _plain_links(md: String) -> String:
	var s := md
	var found := TypeLinks.find_all(s)
	for i in range(found.size() - 1, -1, -1):
		var l: Dictionary = found[i]
		s = s.substr(0, int(l["start"])) + str(l["name"]) + s.substr(int(l["end"]))
	s = RegEx.create_from_string("!\\[\\[[^\\]]*\\]\\]|!\\[[^\\]]*\\]\\([^)]*\\)").sub(s, "", true)
	s = RegEx.create_from_string("\\[\\[([^\\]|]+)\\|([^\\]]+)\\]\\]").sub(s, "$2", true)
	s = RegEx.create_from_string("\\[\\[([^\\]|#]+)(#[^\\]]*)?\\]\\]").sub(s, "$1", true)
	return s


static func _value(v: Variant) -> String:
	var one := func(x: Variant) -> String:
		var s := str(x).strip_edges() if x != null else ""
		return NotesOps.link_title(s.trim_prefix("[[").trim_suffix("]]")) if s.begins_with("[[") else s
	if v is Array:
		return ", ".join(PackedStringArray((v as Array).map(one))).strip_edges()
	return str(one.call(v))


static func _file_url(path: String) -> String:
	var p := ProjectSettings.globalize_path(path)
	return "file://" + (p if p.begins_with("/") else "/" + p).uri_encode().replace("%2F", "/")


## Write the sheet and open it in the browser. -> the file ("" = nothing to print).
static func open(ids: Array, players_cid: String = "", title: String = "") -> String:
	var text := html(ids, players_cid, title, bool(SheetSettingsCard.setting("sheet_print_auto")))
	if not text.contains("<article>"):
		App.toast(I18n.t("Nothing to print."), "info")
		return ""
	var path := App.cache_dir("print").path_join("wiki-%s.html" % SheetPrint.safe_name(title if not title.is_empty() else "entries"))
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		App.toast(I18n.t("The sheet could not be prepared for printing."), "warning")
		return ""
	f.store_string(text)
	f.close()
	OS.shell_open(ProjectSettings.globalize_path(path))
	return path
