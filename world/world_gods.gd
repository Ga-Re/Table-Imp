class_name WorldGods
extends RefCounted
## The gods of a world are its wiki pages of the kind "deity": domains, symbol, holidays (WorldFeasts.god). A character
## names one on its sheet (doc.deity); its wiki page follows (field "worships", like that of an NPC).

const KIND := "deity"
const FIELD := "worships"


static func list(wid: String) -> Array:
	return Wiki.pages(wid, KIND) if not wid.is_empty() else []


## "Life, Light · a rising sun".
static func about(wid: String, n: Dictionary) -> String:
	var ctx := WikiSource.Ctx.new(wid)
	var domains := PackedStringArray()
	for r: String in WikiSource.raw_refs(ctx, n, "domains"):
		domains.append(I18n.t(r.substr(4)) if r.begins_with("opt/") else WikiSource.label_of(ctx, r))
	var out := PackedStringArray()
	if not domains.is_empty():
		out.append(", ".join(domains))
	if not str(Wiki.field(n, "symbol")).strip_edges().is_empty():
		out.append(str(Wiki.field(n, "symbol")).strip_edges())
	return " · ".join(out)


static func feasts(wid: String, page_id: String) -> Array:
	return WorldFeasts.list(wid).filter(func(f: Dictionary) -> bool: return str(f.get("god", "")) == page_id)


## The world a character lives in ("" = none).
static func world_of(doc: Dictionary) -> String:
	return WorldPrefs.world_for(CampaignUnits.campaign_of(str(doc.get("id", ""))))


## [[label, value]] to choose from on a sheet; `keep` = what is written there already.
static func choices(wid: String, keep: String) -> Array:
	var out: Array = [[I18n.t("(none)"), ""]]
	for n: Dictionary in list(wid):
		out.append([str(n["title"]), str(n["title"])])
	if not keep.is_empty() and not out.any(func(o: Array) -> bool: return o[1] == keep):
		out.append([keep, keep])
	return out


## The wiki page of the character names the same deity.
static func follow(doc: Dictionary, title: String) -> void:
	var n := Notes.get_note(TypeLinks.page_of_character(str(doc.get("id", ""))))
	if n.is_empty() or WorldPrefs.locked(Wiki.world_id_of(n)):
		return
	var wid := Wiki.world_id_of(n)
	var id := Wiki.find(wid, title) if not title.is_empty() else ""
	WikiSource.write(WikiSource.Ctx.new(wid), n, {"key": FIELD, "rel": FIELD}, ["wiki/" + id] if not id.is_empty() else [])
	NotesOps.save(n)


static func edit(owner: Node, wid: String, page_id: String = "") -> void:
	if WorldPrefs.refuse(wid):
		return
	var n := Notes.get_note(page_id) if not page_id.is_empty() else {}
	var tpl := WikiTpl.get_tpl(wid, KIND)
	var v := {"title": str(n.get("title", "")), "symbol": str(Wiki.field(n, "symbol")) if not n.is_empty() else "", "alignment": str(Wiki.field(n, "alignment")) if not n.is_empty() else ""}
	var ctx := WikiSource.Ctx.new(wid)
	var domains := {"refs": WikiSource.raw_refs(ctx, n, "domains")}
	var box := UI.vbox([], 10)
	for k: Array in [["title", I18n.t("Name"), I18n.t("e.g. The Lady of Dawn")], ["symbol", I18n.t("Holy symbol"), I18n.t("e.g. a rising sun")], ["alignment", I18n.t("Alignment"), ""]]:
		var e := UI.line_edit(str(k[2]), str(v[k[0]]), func(t: String) -> void: v[k[0]] = t)
		e.name = "God_" + str(k[0])
		e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(UI.form_row(str(k[1]), UI.expand(e, true, false), 130))
	var f := WikiTpl.find_field(tpl, "domains")
	if not f.is_empty():
		var sel := WikiSelect.new().setup(ctx, f, domains["refs"])
		sel.changed.connect(func(r: Array) -> void: domains["refs"] = r)
		box.add_child(UI.form_row(I18n.t("Domains"), sel, 130))
	UI.dialog(owner, I18n.t("Deity"), box, func() -> void:
		var title := str(v["title"]).strip_edges()
		if title.is_empty():
			return
		var p := n
		if p.is_empty():
			p = Wiki.create_page(wid, KIND, title, "")
			if p.is_empty():
				return
		elif title != str(p["title"]):
			p["title"] = title
		for k: String in ["symbol", "alignment"]:
			Wiki.set_field(p, k, str(v[k]).strip_edges(), false)
		if not f.is_empty():
			WikiSource.write(ctx, p, f, domains["refs"])
		NotesOps.save(p), I18n.t("Save"), 520)
