class_name WikiPagePanel
extends VBoxContainer
## The wiki part of a note that is a wiki page (Wiki.is_page): kind and world, what the players of each campaign
## know, the fields of the kind, the relations the page names and the ones that point at it.
## It edits the note dict it was given IN PLACE and emits `edited`; the owner (notes view) saves it.

signal edited
signal open_page(id: String)
signal insert_text(text: String)

const STATE_COLORS := {"unknown": Color("#7d8590"), "rumour": Color("#d4a44c"), "known": Color("#5cb85c")}
const STATE_LABELS := {"unknown": "Unknown##wiki", "rumour": "Rumour", "known": "Known##wiki"}
const STATE_ICONS := {"unknown": "eye-off", "rumour": "message-square", "known": "eye"}

var note: Dictionary = {}
var in_wiki := false                     # shown in the wiki itself (else: in the notes, with "Open in wiki")
var _head: HFlowContainer             # kind · world, then the buttons (they wrap to a second line when narrow)
var _known: HFlowContainer
var _fields: GridContainer
var _links: VBoxContainer
var _back: VBoxContainer


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	_head = UI.flow([], 8)
	_known = UI.flow([], 6)
	_fields = GridContainer.new()
	_fields.columns = 4
	_fields.add_theme_constant_override("h_separation", UI.s(10))
	_fields.add_theme_constant_override("v_separation", UI.s(6))
	_links = UI.vbox([], 4)
	_back = UI.vbox([], 4)
	var box := UI.vbox([_head, _known, _fields, _links, _back], 8)
	add_child(UI.panel(UI.margin(box, 10), "Card"))
	visible = false


func _ready() -> void:
	Wiki.bus().changed.connect(func(_w: String) -> void:
		# another page changed (connections point here …): show it, but never while the user types in a field
		var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
		if visible and is_inside_tree() and not (f != null and is_ancestor_of(f)):
			_rebuild_soon())


## Show the wiki part of `n` (hidden if it is no wiki page). Keeps a reference: edits change `n`.
func show_note(n: Dictionary) -> void:
	note = n
	visible = not n.is_empty() and Wiki.is_page(n)
	if visible:
		_rebuild()


var _pending := false


func _rebuild_soon() -> void:
	if _pending:
		return
	_pending = true
	(func() -> void:
		_pending = false
		if visible:
			_rebuild()).call_deferred()


func _rebuild() -> void:
	var wid := Wiki.world_id_of(note)
	var kind_key := Wiki.kind_of(note)
	var k := Wiki.kind(wid, kind_key)
	var own := k.size() > 6
	var world := Wiki.get_world(wid)
	# ---- head: kind · world, text only for the GM
	UI.clear(_head)
	var info := UI.hbox([], 8)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_head.add_child(info)
	var npc := NpcStore.get_npc(str(Wiki.field(note, "dmc_npc"))) if kind_key == "npc" else {}
	var portrait := str(npc.get("portrait_asset", "")) if not npc.is_empty() else str(Wiki.field(note, "dmc_portrait"))
	if not portrait.is_empty():
		var pic := TextureRect.new()
		pic.custom_minimum_size = UI.sv(44, 44)
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		var ref: WeakRef = weakref(pic)
		Library.request_thumbnail(portrait, func(t: Texture2D) -> void:
			var r := ref.get_ref() as TextureRect
			if r != null and t != null:
				r.texture = t, 128)
		info.add_child(pic)
	var ki := UI.icon_rect(str(k[2]), 18, AppTheme.ACCENT)
	ki.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.add_child(ki)
	var kl := UI.label(Wiki.kind_label(wid, kind_key), "Bold")
	kl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	info.add_child(kl)
	var wl := UI.muted("· " + (str(world.get("name", "")) if not world.is_empty() else tr("World not found")))
	wl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	info.add_child(wl)
	if not npc.is_empty():
		var nid := str(npc["id"])
		_head.add_child(UI.button(tr("Open NPC"), "user", func() -> void: App.navigate("people", {"tab": "npcs", "npc_id": nid}), "",
			tr("Portrait, stat block and actions of the NPC")))
	var spot := _marker(wid)
	if not spot.is_empty():
		_head.add_child(UI.button(tr("Show on the map"), "map", func() -> void:
			App.navigate("campaigns", {"campaign_id": spot["cid"], "tab": "atlas", "place_id": spot["place_id"]})))
	if not in_wiki:
		var pid := str(note["id"])
		_head.add_child(UI.button(tr("Open in wiki"), "book", func() -> void: App.navigate("wiki", {"page_id": pid}), "",
			tr("Read the page in the wiki, with its info box and where it is mentioned")))
	var gm := UI.button(tr("Only for you"), "lock", func() -> void: insert_text.emit("\n" + Wiki.gm_block()), "",
		tr("Adds a section only you see: players never get it"))
	_head.add_child(gm)
	# ---- what the players know, per campaign of the world
	UI.clear(_known)
	var camps := Wiki.campaigns_of(wid)
	if not camps.is_empty():
		_known.add_child(UI.muted(tr("Players know it:")))
	for c: Dictionary in camps:
		_known.add_child(_known_button(str(c["id"]), str(c["name"]), camps.size() > 1))
	_known.visible = not camps.is_empty()
	# ---- fields of the kind
	UI.clear(_fields)
	for f: Array in k[5]:
		var fl := UI.muted(str(f[1]) if own else I18n.t(str(f[1])))
		fl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_fields.add_child(fl)
		_fields.add_child(_field_control(f, own))
	_fields.visible = _fields.get_child_count() > 0
	# ---- relations this page names
	UI.clear(_links)
	var by_rel := {}
	for l: Dictionary in Wiki.links(note):
		if not by_rel.has(l["rel"]):
			by_rel[l["rel"]] = []
		by_rel[l["rel"]].append(l)
	for r: Array in Wiki.RELATIONS:
		if by_rel.has(r[0]):
			var chips: Array = []
			for l: Dictionary in by_rel[r[0]]:
				chips.append(_page_chip(str(l["title"]), str(l["id"]), str(r[0])))
			_links.add_child(_rel_row(I18n.t(str(r[1])), chips))
	var add := UI.button(tr("Connect …"), "link", func() -> void: pick_relation(), "", tr("Connect this page with another one (lives in, member of …)"))
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_links.add_child(add)
	# ---- relations that point here
	UI.clear(_back)
	var groups := {}
	var order: Array = []
	for b: Dictionary in Wiki.reverse(note):
		if not groups.has(b["label"]):
			groups[b["label"]] = []
			order.append(b["label"])
		groups[b["label"]].append(b)
	for label: String in order:
		var chips: Array = []
		for b: Dictionary in groups[label]:
			chips.append(_page_chip(str(b["title"]), str(b["id"]), ""))
		_back.add_child(_rel_row(label, chips))
	# ---- notes about it (linked to the NPC or to the place on the map)
	var note_ids: Array = npc.get("note_ids", []) if not npc.is_empty() else (spot.get("note_ids", []) as Array)
	var about: Array = []
	for nid: Variant in note_ids:
		var e := Notes.get_note(str(nid))
		if not e.is_empty():
			about.append(_page_chip(str(e["title"]), str(e["id"]), ""))
	if not about.is_empty():
		_back.add_child(_rel_row(tr("Notes about it"), about))
	_back.visible = _back.get_child_count() > 0


## {cid, place_id, note_ids} of the map marker of this place page ({} = none, or no campaign of the world to show it in).
func _marker(_wid: String) -> Dictionary:
	var m := WikiText.marker(note)
	return m if not m.is_empty() and not str(m["cid"]).is_empty() else {}


func _rel_row(label: String, chips: Array) -> Control:
	var l := UI.muted(label)
	l.custom_minimum_size.x = UI.s(120)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var row := UI.hbox([l, UI.flow(chips, 5)], 8)
	(row.get_child(1) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return row


## A page in a relation row: click opens it, × (rel != "") removes the relation.
func _page_chip(title: String, id: String, rel: String) -> Control:
	var b := UI.button(title, "", func() -> void:
		if not id.is_empty():
			open_page.emit(id), "Chip", tr("Open “%s”") % title if not id.is_empty() else tr("No page with this title yet"))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if id.is_empty():
		b.modulate = Color(1, 1, 1, 0.55)
	if rel.is_empty():
		return b
	var x := UI.icon_button("x", tr("Remove connection"), func() -> void:
		Wiki.remove_link(note, rel, title, false)
		edited.emit()
		_rebuild(), 12)
	return UI.hbox([b, x], 0)


func _known_button(cid: String, cname: String, named: bool) -> Button:
	var state := Wiki.known(cid, str(note["id"]))
	var text := I18n.t(STATE_LABELS[state])
	var b := UI.button(("%s: %s" % [cname, text]) if named else text, STATE_ICONS[state], func() -> void:
		var i := Wiki.STATES.find(state)
		Wiki.set_known(cid, str(note["id"]), Wiki.STATES[(i + 1) % Wiki.STATES.size()])
		_rebuild(), "Chip", tr("Click: unknown → rumour → known. Players only see pages they know."))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.add_theme_color_override("font_color", STATE_COLORS[state])
	b.add_theme_color_override("icon_normal_color", STATE_COLORS[state])
	return b


func _field_control(f: Array, own: bool) -> Control:
	var key := str(f[0])
	var value := str(Wiki.field(note, key))
	var c: Control
	if str(f[2]) == "choice":
		var items: Array = []
		var found := false
		for o: Variant in f[3]:
			var pair: Array = o if o is Array else [str(o), str(o)]
			items.append([str(pair[1]) if own else I18n.t(str(pair[1])), str(pair[0])])
			found = found or str(pair[0]) == value
		if not found and not value.is_empty():
			items.append([value, value])           # a value typed in Obsidian stays
		if not items.any(func(it: Array) -> bool: return str(it[1]).is_empty()):
			items.push_front(["–", ""])
		c = UI.option(items, value, func(v: Variant) -> void:
			Wiki.set_field(note, key, str(v), false)
			edited.emit())
	else:
		var e := UI.line_edit("", value)
		e.text_changed.connect(func(t: String) -> void:
			Wiki.set_field(note, key, t.strip_edges(), false)
			edited.emit())
		c = e
	c.custom_minimum_size.x = UI.s(96)           # four columns must fit next to the notes list
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c

# ================================================================ connect with another page

## Dialog: choose the relation and the page (or make a new page with the typed title).
func pick_relation() -> void:
	var wid := Wiki.world_id_of(note)
	var rels := Wiki.relations_from(Wiki.kind_of(note))
	if rels.is_empty():
		return
	var rel_opt := UI.option(rels.map(func(r: Array) -> Array: return [I18n.t(str(r[1])), str(r[0])]), str(rels[0][0]))
	var search := UI.search_box(tr("Search pages …"))
	var list := ItemList.new()
	list.custom_minimum_size = UI.sv(380, 260)
	list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var create := UI.button("", "plus")
	create.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var refill := func() -> void:
		list.clear()
		var r := Wiki.relation(str(UI.option_value(rel_opt)))
		var to: Array = r[4]
		var q := search.text.strip_edges().to_lower()
		for p: Dictionary in Wiki.pages(wid):
			if str(p["id"]) == str(note["id"]):
				continue
			if not (to.has("*") or to.has(Wiki.kind_of(p))):
				continue
			if not q.is_empty() and not str(p["title"]).to_lower().contains(q):
				continue
			var i := list.add_item("%s  ·  %s" % [p["title"], Wiki.kind_label(wid, Wiki.kind_of(p))], UI.icon(str(Wiki.kind(wid, Wiki.kind_of(p))[2]), 16, AppTheme.MUTED))
			list.set_item_metadata(i, str(p["id"]))
		var t := search.text.strip_edges()
		create.visible = not t.is_empty() and Wiki.find(wid, t).is_empty()
		var target: String = str(to[0]) if not to.has("*") else "place"
		create.text = tr("New %s “%s”") % [Wiki.kind_label(wid, target), t]
		create.set_meta("kind", target)
	rel_opt.item_selected.connect(func(_i: int) -> void: refill.call())
	search.text_changed.connect(func(_t: String) -> void: refill.call())
	refill.call()
	var box := UI.vbox([UI.form_row(tr("Connection"), rel_opt), search, list, create], 8)
	var holder: Array = [null]               # the dialog (lambdas capture locals by value)
	var take := func(target_id: String) -> void:
		if target_id.is_empty():
			return
		Wiki.add_link(note, str(UI.option_value(rel_opt)), target_id, false)
		edited.emit()
		_rebuild()
		var d: Variant = holder[0]
		if d != null and is_instance_valid(d):
			(d as AcceptDialog).hide()
			(d as AcceptDialog).queue_free()
	list.item_activated.connect(func(i: int) -> void: take.call(str(list.get_item_metadata(i))))
	create.pressed.connect(func() -> void:
		var p := Wiki.create_page(wid, str(create.get_meta("kind")), search.text.strip_edges())
		take.call(str(p.get("id", ""))))
	search.text_submitted.connect(func(_t: String) -> void:
		if list.item_count > 0:
			take.call(str(list.get_item_metadata(0)))
		elif create.visible:
			create.pressed.emit())
	holder[0] = UI.dialog(self, tr("Connect “%s”") % note["title"], box, func() -> void:
		var sel := list.get_selected_items()
		if not sel.is_empty():
			take.call(str(list.get_item_metadata(sel[0]))), tr("Connect"), 440)
	search.grab_focus.call_deferred()
