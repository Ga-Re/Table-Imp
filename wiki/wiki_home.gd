class_name WikiHome
extends VBoxContainer
## Start page of a world's wiki: recently changed pages, open quests, what the players discovered lately (per campaign)
## and every kind with its number of pages and "New".

signal open_page(id: String)
signal new_page(kind_key: String)

const RECENT := 8


var _stamp: Array = []                   # WikiStamp of what is shown


func show_world(wid: String, cid: String) -> void:
	var stamp: Array = [cid, WikiStamp.of(wid, Wiki.campaigns_of(wid).map(func(c: Dictionary) -> String: return str(c["id"])))]
	if stamp == _stamp and get_child_count() > 0:
		return
	_stamp = stamp
	UI.clear(self)
	add_theme_constant_override("separation", UI.s(14))
	var w := Wiki.get_world(wid)
	if w.is_empty():
		return
	var pages := Wiki.pages(wid)
	var title := UI.h1(str(w["name"]))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(UI.vbox([title, UI.muted(tr("Wiki · %d pages") % pages.size() if pages.size() != 1 else tr("Wiki · 1 page"))], 2))
	if pages.is_empty():
		add_child(UI.muted(tr("No pages yet. Make the first one with “New page” or in the list on the left (+ next to a kind)."), true))
	# ---- recently changed | open quests
	var recent := pages.duplicate()
	recent.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("mtime", 0)) > int(b.get("mtime", 0)))
	var rbox := UI.vbox([], 2)
	for p: Dictionary in recent.slice(0, RECENT):
		rbox.add_child(_row(p, wid, NotesOps.fmt_time(int(p.get("mtime", 0)))))
	if recent.is_empty():
		rbox.add_child(UI.muted(tr("Nothing yet.")))
	var qbox := UI.vbox([], 2)
	for p: Dictionary in pages:
		var k := Wiki.kind_of(p)
		var st := str(Wiki.field(p, "status"))
		if (k == "quest" or k == "questline") and (st.is_empty() or st == "open" or st == "active"):
			if cid.is_empty() or Wiki.known(cid, str(p["id"])) != "unknown":
				qbox.add_child(_row(p, wid, I18n.t("Active##quest") if st == "active" else I18n.t("Open##quest")))
	if qbox.get_child_count() == 0:
		qbox.add_child(UI.muted(tr("No open quests.")))
	var cols := UI.hbox([UI.card(tr("Recently changed"), rbox, [], "history"), UI.card(tr("Open quests"), qbox, [], "flag")], 14)
	for c: Node in cols.get_children():
		(c as Control).size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	add_child(cols)
	# ---- recently discovered, per campaign
	var camps := Wiki.campaigns_of(wid)
	if not cid.is_empty():
		camps = camps.filter(func(c: Dictionary) -> bool: return str(c["id"]) == cid)
	var dbox := UI.vbox([], 8)
	var by_id := {}
	for p: Dictionary in pages:
		by_id[str(p["id"])] = p
	for c: Dictionary in camps:
		var when := Wiki.known_when(str(c["id"]))
		var ids: Array = when.keys().filter(func(id: Variant) -> bool: return by_id.has(str(id)) and Wiki.known(str(c["id"]), str(id)) != "unknown")
		ids.sort_custom(func(a: Variant, b: Variant) -> bool: return int(when[a]) > int(when[b]))
		var list := UI.vbox([], 2)
		for id: Variant in ids.slice(0, 6):
			var state := Wiki.known(str(c["id"]), str(id))
			list.add_child(_row(by_id[str(id)], wid, "%s · %s" % [I18n.t(WikiPagePanel.STATE_LABELS[state]), NotesOps.fmt_time(int(when[id]))]))
		if ids.is_empty():
			list.add_child(UI.muted(tr("Nothing discovered yet.")))
		if camps.size() > 1 or cid.is_empty():
			var name := UI.label(str(c["name"]), "Bold")
			name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			dbox.add_child(UI.vbox([name, list], 4))
		else:
			dbox.add_child(list)
	if not camps.is_empty():
		add_child(UI.card(tr("Recently discovered"), dbox, [], "eye"))
	# ---- kinds
	var kinds := UI.flow([], 8)
	for k: Array in Wiki.kinds(wid):
		var key := str(k[0])
		var n := pages.filter(func(p: Dictionary) -> bool: return Wiki.kind_of(p) == key).size()
		var l := UI.label("%s · %d" % [Wiki.kind_label(wid, key), n])
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var plus := UI.icon_button("plus", tr("New page of this kind"), func() -> void: new_page.emit(key), 14)
		var tile := UI.panel(UI.hbox([UI.icon_rect(str(k[2]), 16, AppTheme.ACCENT), l, plus], 8), "")
		tile.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.BORDER, 1, 12, 6))
		kinds.add_child(tile)
	add_child(UI.card(tr("Kinds of pages"), kinds, [], "layers"))


func _row(p: Dictionary, wid: String, sub: String) -> Control:
	var id := str(p["id"])
	var b := UI.button(str(p["title"]), str(Wiki.kind(wid, Wiki.kind_of(p))[2]), func() -> void: open_page.emit(id), "Flat")
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var s := UI.muted(sub)
	s.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return UI.hbox([b, s], 8)
