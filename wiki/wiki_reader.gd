class_name WikiReader
extends VBoxContainer
## A wiki page to read: title, what the players know, the text (sections only for the GM tinted; names of other pages
## are links), an info box (picture, fields, connections) and where else the page is mentioned.
## cid "" = the GM's view; a campaign id = what its players know (GM sections, unknown connections and notes hidden).

signal open_page(id: String)

const GM_TINT := Color("#d4a44c")
const INFO_W := 270.0

var note: Dictionary = {}
var cid := ""
var compact := false                     # a card in Play: smaller title, info box above the text, no "Mentioned in"
var known_cid := ""                      # GM view, but only this campaign's knowledge (the running one in Play)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(12))


## Show `n` (a full note with body) as the players of campaign `view_cid` know it ("" = everything, for the GM).
## opts: compact (bool), known_cid (String).
func show_page(n: Dictionary, view_cid: String, opts: Dictionary = {}) -> void:
	note = n
	cid = view_cid
	if opts.has("compact"):
		compact = bool(opts["compact"])
	if opts.has("known_cid"):
		known_cid = str(opts["known_cid"])
	UI.clear(self)
	if n.is_empty():
		return
	var wid := Wiki.world_id_of(n)
	var k := Wiki.kind(wid, Wiki.kind_of(n))
	# ---- title, kind, where it lies
	var title := UI.h2(str(n["title"])) if compact else UI.h1(str(n["title"]))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bd := Wiki.badge(n)
	var sub := UI.hbox([UI.icon_rect(str(k[2]), 15, AppTheme.ACCENT), _plain(UI.muted(str(bd[0])))], 6)
	var parent := Wiki.parent_title(n)
	if not parent.is_empty():
		sub.add_child(_plain(UI.muted("·  " + tr("in"))))
		sub.add_child(_chip(parent, Wiki.find(wid, parent)))
	add_child(UI.vbox([title, sub], 4))
	add_child(_knowledge())
	# ---- text | info box
	var article := UI.vbox([], 10)
	article.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fill_article(article, wid)
	var info := _info_box(wid, k)
	if compact:
		add_child(article)                       # in Play the text (and the GM part) first, the info box below
		if info != null:
			info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			info.custom_minimum_size.x = 0
			add_child(info)
		return
	var row := UI.hbox([article], 18)
	var side := UI.vbox([], 12)
	side.size_flags_horizontal = Control.SIZE_SHRINK_END
	if info != null:
		side.add_child(info)
	var near := _neighbours(wid)
	if near != null:
		side.add_child(near)
	if side.get_child_count() > 0:
		row.add_child(side)
	add_child(row)
	var m := _mentions(wid)
	if m != null:
		add_child(m)


func _plain(l: Label) -> Label:
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l

# ================================================================ what the players know

func _knowledge() -> Control:
	var wid := Wiki.world_id_of(note)
	var camps := Wiki.campaigns_of(wid)
	var only := cid if not cid.is_empty() else known_cid
	if not only.is_empty():
		camps = camps.filter(func(c: Dictionary) -> bool: return str(c["id"]) == only)
	var row := UI.flow([], 6)
	if camps.is_empty():
		row.visible = false
		return row
	if cid.is_empty():
		row.add_child(UI.muted(tr("Players know it:")))
	for c: Dictionary in camps:
		row.add_child(_known_button(str(c["id"]), str(c["name"]), cid.is_empty() and known_cid.is_empty()))
	if not cid.is_empty():
		var state := Wiki.known(cid, str(note["id"]))
		var hint := {"unknown": tr("The players of this campaign do not know this page: they would not see it."),
			"rumour": tr("The players only heard of it: they see the title and what is not only for you."),
			"known": tr("The players know it: they see everything that is not only for you.")}
		var l := UI.muted(str(hint[state]), true)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var box := UI.hbox([row, l], 10)
		row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var p := UI.panel(box, "")
		var c: Color = WikiPagePanel.STATE_COLORS[state]
		p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2.blend(Color(c, 0.10)), 8, Color(c, 0.45), 1, 12, 8))
		return p
	return row


func _known_button(c_id: String, cname: String, named: bool) -> Button:
	var state := Wiki.known(c_id, str(note["id"]))
	var text := I18n.t(WikiPagePanel.STATE_LABELS[state])
	var b := UI.button(("%s: %s" % [cname, text]) if named else text, WikiPagePanel.STATE_ICONS[state], func() -> void:
		var i := Wiki.STATES.find(state)
		Wiki.set_known(c_id, str(note["id"]), Wiki.STATES[(i + 1) % Wiki.STATES.size()])
		show_page(Notes.get_note(str(note["id"])), cid), "Chip", tr("Click: unknown → rumour → known. Players only see pages they know."))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.add_theme_color_override("font_color", WikiPagePanel.STATE_COLORS[state])
	b.add_theme_color_override("icon_normal_color", WikiPagePanel.STATE_COLORS[state])
	return b

# ================================================================ text

func _fill_article(box: VBoxContainer, wid: String) -> void:
	var titles: Array = []
	for p: Dictionary in Wiki.pages(wid):
		if cid.is_empty() or Wiki.known(cid, str(p["id"])) != "unknown":
			titles.append(str(p["title"]))
	var any := false
	for seg: Dictionary in WikiText.segments(str(note.get("body", ""))):
		if bool(seg["gm"]) and not cid.is_empty():
			continue
		var md := WikiText.autolink(str(seg["md"]), titles, str(note["title"]))
		var rt := _rich(md)
		any = true
		if bool(seg["gm"]):
			var head := UI.hbox([UI.icon_rect("lock", 13, GM_TINT), UI.label(tr("Only for you"), "Small")], 6)
			(head.get_child(1) as Label).add_theme_color_override("font_color", GM_TINT)
			var p := UI.panel(UI.vbox([head, rt], 4), "")
			p.add_theme_stylebox_override("panel", _gm_box())
			box.add_child(p)
		else:
			box.add_child(rt)
	if not any:
		box.add_child(UI.muted(tr("Nothing written yet. “Edit” opens the text.") if cid.is_empty() else tr("Nothing the players may read yet."), true))


func _gm_box() -> StyleBox:
	var sb := AppTheme.sb(AppTheme.SURFACE2.blend(Color(GM_TINT, 0.10)), 6, Color(GM_TINT, 0.0), 0, 14, 10)
	sb.border_width_left = UI.s(3)
	sb.border_color = GM_TINT
	return sb


func _rich(md: String) -> RichTextLabel:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.selection_enabled = true
	rt.context_menu_enabled = true
	rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.meta_underlined = true                  # links stand out in every design (silver accent ≈ text colour)
	# terms of the rules (compendium) get their hover card (Settings → Content: "… also in notes, wiki and scenes")
	rt.text = TermLinker.markdown_bb(md, {"place": "wiki"}, {"base_dir": Notes.note_dir(note)})
	rt.meta_clicked.connect(func(meta: Variant) -> void: _on_link(str(meta)))
	TermLinker.attach(rt, self)
	rt.tree_entered.connect(func() -> void: MarkdownEditor.ensure_styles(rt), CONNECT_ONE_SHOT)
	return rt


## A link in the text: a page of this world opens here, another note in the notes, links of the app their window.
func _on_link(meta: String) -> void:
	if meta.begins_with("note:"):
		var t := meta.trim_prefix("note:")
		var pid := Wiki.find(Wiki.world_id_of(note), t)
		if not pid.is_empty():
			open_page.emit(pid)
			return
		var nid := NotesOps.find_by_title(t)
		if not nid.is_empty():
			App.navigate("notes", {"note_id": nid})
		else:
			App.toast(tr("There is no page “%s” yet.") % NotesOps.link_title(t), "info")
		return
	if AppLinks.handle(self, meta):
		return
	if meta.begins_with("http://") or meta.begins_with("https://"):
		OS.shell_open(meta)

# ================================================================ info box

func _info_box(wid: String, k: Array) -> Control:
	var own := k.size() > 6
	var box := UI.vbox([], 8)
	var pic := _picture(wid)
	if pic != null:
		box.add_child(pic)
	# fields
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UI.s(10))
	grid.add_theme_constant_override("v_separation", UI.s(4))
	for f: Array in k[5]:
		var value := str(Wiki.field(note, str(f[0]))).strip_edges()
		if value.is_empty():
			continue
		if str(f[2]) == "choice":
			for o: Variant in f[3]:
				if o is Array and str(o[0]) == value:
					value = str(o[1]) if own else I18n.t(str(o[1]))
		grid.add_child(_plain(UI.muted(str(f[1]) if own else I18n.t(str(f[1])))))
		var v := _plain(UI.label(value))
		v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(v)
	if grid.get_child_count() > 0:
		box.add_child(grid)
	# connections it names, and the ones that point here
	var groups := {}
	var order: Array = []
	var add := func(label: String, title: String, id: String) -> void:
		if not cid.is_empty() and (id.is_empty() or Wiki.known(cid, id) == "unknown"):
			return
		if not groups.has(label):
			groups[label] = []
			order.append(label)
		(groups[label] as Array).append([title, id])
	for l: Dictionary in Wiki.links(note):
		add.call(I18n.t(str(Wiki.relation(str(l["rel"]))[1])), str(l["title"]), str(l["id"]))
	for b: Dictionary in Wiki.reverse(note):
		add.call(str(b["label"]), str(b["title"]), str(b["id"]))
	for label: String in order:
		var chips: Array = []
		for pair: Array in groups[label]:
			chips.append(_chip(str(pair[0]), str(pair[1])))
		box.add_child(UI.vbox([_plain(UI.label(label, "Small")), UI.flow(chips, 4)], 3))
	# NPC and map
	var npc := NpcStore.get_npc(str(Wiki.field(note, "dmc_npc"))) if Wiki.kind_of(note) == "npc" else {}
	if not npc.is_empty() and cid.is_empty():
		var nid := str(npc["id"])
		box.add_child(UI.button(tr("Open NPC"), "user", func() -> void: App.navigate("people", {"tab": "npcs", "npc_id": nid}), "",
			tr("Portrait, stat block and actions of the NPC")))
	var spot := WikiText.marker(note)
	if not spot.is_empty() and not str(spot["cid"]).is_empty():
		box.add_child(UI.button(tr("Show on the map"), "map", func() -> void:
			App.navigate("campaigns", {"campaign_id": spot["cid"] if cid.is_empty() else cid, "tab": "atlas", "place_id": spot["place_id"]})))
	if box.get_child_count() == 0:
		return null
	var p := UI.panel(UI.margin(box, 12), "Card")
	p.custom_minimum_size.x = UI.s(INFO_W)
	p.size_flags_horizontal = Control.SIZE_SHRINK_END
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	for b: Node in box.get_children():
		if b is Button:
			(b as Button).size_flags_horizontal = Control.SIZE_FILL
	return p


## Wiki stage 5: a small graph of the pages around this one (1 or 2 steps), null = it has no neighbours.
func _neighbours(wid: String) -> Control:
	var steps := clampi(int(App.get_setting("wiki_neighbours", 1)), 1, 2)
	var data := WikiGraphData.build(wid, {"cid": cid, "center": str(note["id"]), "radius": steps})
	if (data["edges"] as Array).is_empty():
		return null
	var g := WikiGraphPanel.new(true)
	g.custom_minimum_size = UI.sv(INFO_W, 230)
	g.open_page.connect(func(id: String) -> void: open_page.emit(id))
	g.selected.connect(func(id: String) -> void:
		if id != str(note["id"]):
			open_page.emit(id))
	g.show_world(wid, cid, str(note["id"]), steps)
	var pick := UI.option([[tr("1 step"), 1], [tr("2 steps"), 2]], steps, func(v: Variant) -> void:
		App.set_setting("wiki_neighbours", int(v))
		show_page(note, cid))
	pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var head := UI.hbox([UI.icon_rect("waypoints", 15, AppTheme.ACCENT), UI.label(tr("Around it"), "Bold"), UI.spacer(), pick], 6)
	var p := UI.panel(UI.margin(UI.vbox([head, g], 6), 10), "Card")
	p.custom_minimum_size.x = UI.s(INFO_W)
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return p


## The page's own picture, else the NPC's portrait, else (a place) the piece of the world map around its marker.
func _picture(wid: String) -> Control:
	var tr_ := TextureRect.new()
	tr_.custom_minimum_size = UI.sv(INFO_W - 24, 130 if compact else 170)
	tr_.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr_.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	var ref: WeakRef = weakref(tr_)
	var file := Wiki.image_path(note)
	if not file.is_empty():
		tr_.texture = RichImage.texture_async(file)
		tr_.custom_minimum_size.y = UI.s(150 if compact else 190)
		return _framed(tr_)
	if Wiki.kind_of(note) == "npc":
		var npc := NpcStore.get_npc(str(Wiki.field(note, "dmc_npc")))
		var asset := str(npc.get("portrait_asset", "")) if not npc.is_empty() else str(Wiki.field(note, "dmc_portrait"))
		if asset.is_empty():
			return null
		tr_.custom_minimum_size.y = UI.s(170 if compact else 220)
		Library.request_thumbnail(asset, func(t: Variant) -> void:
			var r := ref.get_ref() as TextureRect
			if r != null and t is Texture2D:
				r.texture = t, 512)
		return _framed(tr_)
	if Wiki.kind_of(note) != "place":
		return null
	var spot := WikiText.marker(note)
	if spot.is_empty():
		return null
	var asset := ""
	for m: Dictionary in Atlas.world_maps(wid):
		if str(m.get("id", "")) == str(spot["map_id"]):
			asset = str(m.get("asset_id", ""))
	if asset.is_empty():
		return null
	var pos: Vector2 = spot["pos"]
	AtlasImage.request(asset, func(t: Variant) -> void:
		var r := ref.get_ref() as TextureRect
		if r == null or not (t is Texture2D):
			return
		var tex := t as Texture2D
		var size := Vector2(tex.get_width(), tex.get_height())
		var side := minf(size.x, size.y) * 0.28
		var want := Vector2(side * 1.5, side)
		var at := (pos * size - want / 2).clamp(Vector2.ZERO, (size - want).max(Vector2.ZERO))
		var a := AtlasTexture.new()
		a.atlas = tex
		a.region = Rect2(at, want.min(size))
		r.texture = a
		var pin := r.get_node_or_null("Pin") as TextureRect
		if pin != null:
			var rel := (pos * size - at) / a.region.size
			pin.position = rel * r.size - pin.size * Vector2(0.5, 1.0)
			pin.visible = true)
	var pin := UI.icon_rect("map-pin", 22, AppTheme.ACCENT)
	pin.name = "Pin"
	pin.visible = false
	pin.size = UI.sv(22, 22)
	tr_.add_child(pin)
	var f := _framed(tr_)
	f.tooltip_text = tr("From the world map")
	return f


func _framed(c: Control) -> Control:
	c.clip_contents = true
	return c

# ================================================================ mentioned in

func _mentions(wid: String) -> Control:
	var list := WikiText.mentions(note, cid)
	# notes linked to the NPC or to the place on the map
	if cid.is_empty():
		var seen := {}
		for m: Dictionary in list:
			seen[str(m["id"])] = true
		var npc := NpcStore.get_npc(str(Wiki.field(note, "dmc_npc"))) if Wiki.kind_of(note) == "npc" else {}
		var spot := WikiText.marker(note)
		var ids: Array = npc.get("note_ids", []) if not npc.is_empty() else (spot.get("note_ids", []) as Array)
		for nid: Variant in ids:
			var e := Notes.get_note(str(nid))
			if not e.is_empty() and not seen.has(str(e["id"])):
				list.append({"kind": "note", "id": str(e["id"]), "title": str(e["title"]), "sub": tr("Linked note")})
	if list.is_empty():
		return null
	# P8 (spec decision 10): the scenes the NPC is PLACED in get their own block "Appears in" above "Mentioned in"
	var placed: Array = list.filter(func(m: Dictionary) -> bool: return str(m["kind"]) == "scene" and bool(m.get("placed", false)))
	var rest: Array = list.filter(func(m: Dictionary) -> bool: return not (str(m["kind"]) == "scene" and bool(m.get("placed", false))))
	var out := UI.vbox([UI.sep()], 6)
	if not placed.is_empty():
		var prows := UI.vbox([], 2)
		prows.name = "AppearsIn"
		for m: Dictionary in placed:
			prows.add_child(_mention_row(m, wid))
		out.add_child(UI.hbox([UI.icon_rect("film", 15, AppTheme.MUTED), UI.label(tr("Appears in").to_upper(), "Small"), _plain(UI.muted(str(placed.size())))], 6))
		out.add_child(prows)
	if not rest.is_empty():
		var rows := UI.vbox([], 2)
		rows.name = "MentionedIn"
		for m: Dictionary in rest:
			rows.add_child(_mention_row(m, wid))
		out.add_child(UI.hbox([UI.icon_rect("at-sign", 15, AppTheme.MUTED), UI.label(tr("Mentioned in").to_upper(), "Small"), _plain(UI.muted(str(rest.size())))], 6))
		out.add_child(rows)
	return out


func _mention_row(m: Dictionary, wid: String) -> Control:
	var icon := {"note": "notebook-pen", "log": "history", "scene": "film"}.get(str(m["kind"]), "file-text") as String
	if str(m["kind"]) == "page":
		icon = str(Wiki.kind(wid, Wiki.kind_of(Notes.get_note(str(m["id"]))))[2])
	var b := UI.button(str(m["title"]), icon, func() -> void: _go_to(m), "Flat")
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var s := _plain(UI.muted(str(m["sub"])))
	var row := UI.hbox([b, s], 8)
	# scene editor: an NPC placed in the scene ("Appears in") — straight into the scene editor
	if str(m["kind"]) == "scene" and bool(m.get("placed", false)):
		var sid := str((m.get("args", {}) as Dictionary).get("scene_id", m["id"]))
		var go := UI.button(tr("Set up scene"), "square-pen", func() -> void: App.navigate("scene_editor", {"scene_id": sid}), "Flat", tr("Appears in this scene – open it in the scene editor"))
		go.name = "SceneEditor_" + sid
		go.size_flags_horizontal = Control.SIZE_SHRINK_END
		row.add_child(go)
	return row


func _go_to(m: Dictionary) -> void:
	if str(m["kind"]) == "page":
		open_page.emit(str(m["id"]))
	elif str(m["kind"]) == "note":
		App.navigate("notes", {"note_id": str(m["id"])})
	else:
		App.navigate("campaigns", m["args"])


## A page as a chip: click opens it (no page with this title: dimmed).
func _chip(title: String, id: String) -> Control:
	var b := UI.button(title, "", func() -> void:
		if not id.is_empty():
			open_page.emit(id), "Chip", tr("Open “%s”") % title if not id.is_empty() else tr("No page with this title yet"))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if id.is_empty():
		b.modulate = Color(1, 1, 1, 0.55)
	elif not cid.is_empty() and Wiki.known(cid, id) == "rumour":
		b.add_theme_color_override("font_color", WikiPagePanel.STATE_COLORS["rumour"])
	return b
