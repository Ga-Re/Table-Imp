class_name EdLinks
extends RefCounted
## wave 10 (KEY linking): attachments, constraints and squads in the map editor (`ed.links`).
##   * D13 constraints: set_inherit / toggle_inherit (one undo step each); the inspector section "Attachment & squad"
##     shows one chip per constraint (position, rotation, size, mirroring, visibility, lock, deleting, copying).
##   * D14 squads: make_squad / set_squad / dissolve / rename / select_squad (undoable; `squad` on tokens + objects);
##     moving a member moves the whole squad (MapEditorView.begin_move asks squad_followers).
##   * D15 drop rule: during a move `update_plan` computes what releasing would do (MapLinkDrop.plan) and the overlay
##     draws it; `apply_drop` (inside the move's transaction, one undo step) detaches / rides / attaches.

var ed: MapEditorView
## The live plan of the dragged item {action, parent, target} + its entry ({} when nothing would change).
var plan: Dictionary = {}
var plan_entry: Dictionary = {}
## Performance package 2: the possible parents of the running move per fixed layer of a moved item
## (MapLinkDrop.parents_for), collected at its first step — the feedback is asked for in every frame of the drag.
var _among: Dictionary = {}


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed


func pool() -> Array:
	return ed.arr("token") + ed.arr("object")


func kind_of(id: String) -> String:
	if not ed.find("token", id).is_empty():
		return "token"
	if not ed.find("object", id).is_empty():
		return "object"
	return ""


func name_of(kind: String, id: String) -> String:
	return EdInspector.title_of(kind, ed.find(kind, id))

# ================================================================ constraints (D13)

## Set the constraint set of attached children (one undo step). Returns how many changed.
func set_inherit(entries: Array, keys: Array) -> int:
	var list: Array = entries.filter(func(e: Dictionary) -> bool: return str(e["kind"]) in ["token", "object"] and MapAttach.is_attached(ed.find(str(e["kind"]), str(e["id"]))))
	if list.is_empty():
		return 0
	var idx := MapAttach.index(pool())
	ed.edit(I18n.t("Attachment behaviour"), list, func(d: Dictionary) -> void:
		MapAttach.set_inherit(d, keys, idx.get(MapAttach.parent_id(d), {})))
	return list.size()


func toggle_inherit(kind: String, id: String, key: String, on: bool) -> void:
	var d := ed.find(kind, id)
	if d.is_empty() or not MapAttach.is_attached(d):
		return
	var keys: Array = MapAttach.inherit_of(d)
	if on and not keys.has(key):
		keys.append(key)
	elif not on:
		keys.erase(key)
	set_inherit([{"kind": kind, "id": id}], keys)

# ================================================================ squads (D14)

func squads() -> PackedStringArray:
	return MapAttach.squads(pool())


func squad_entries(squad: String) -> Array:
	var out: Array = []
	for m in MapAttach.squad_members(pool(), squad):
		var id := str(m.get("id", ""))
		out.append({"kind": kind_of(id), "id": id})
	return out


## Put tokens / objects into a squad ("" = out of it). One undo step. Returns how many changed.
func set_squad(entries: Array, squad: String) -> int:
	var list: Array = entries.filter(func(e: Dictionary) -> bool:
		return str(e["kind"]) in ["token", "object"] and str(ed.find(str(e["kind"]), str(e["id"])).get("squad", "")) != squad)
	if list.is_empty():
		return 0
	ed.edit(I18n.t("Squad"), list, func(d: Dictionary) -> void: d["squad"] = squad)
	return list.size()


## A new squad of the selected tokens / objects (two or more). Returns its name ("" = refused).
func make_squad(entries: Array) -> String:
	var list: Array = entries.filter(func(e: Dictionary) -> bool: return str(e["kind"]) in ["token", "object"])
	if list.size() < 2:
		App.toast(I18n.t("Select at least two tokens or pictures to form a squad."), "info")
		return ""
	var nm := MapAttach.free_squad_name(pool(), I18n.t("Squad"))
	set_squad(list, nm)
	return nm


func dissolve(squad: String) -> int:
	return set_squad(squad_entries(squad), "")


func rename(squad: String, new_name: String) -> bool:
	new_name = new_name.strip_edges()
	if new_name.is_empty() or new_name == squad or squads().has(new_name):
		return false
	return set_squad(squad_entries(squad), new_name) > 0


func select_squad(squad: String) -> void:
	var members := squad_entries(squad)
	if not members.is_empty():
		ed.select(members)


## Squad members that move with `entries` (unlocked, not selected already), without children that follow a moving
## parent anyway — [{kind, id}].
func squad_followers(entries: Array) -> Array:
	var ids: Array = entries.filter(func(e: Dictionary) -> bool: return str(e["kind"]) in ["token", "object"]).map(func(e: Dictionary) -> String: return str(e["id"]))
	var out: Array = []
	if ids.is_empty():
		return out
	var p := pool()
	var all := MapAttach.squad_expand(p, ids)
	if all.size() == ids.size():
		return out
	var selected := {}
	for id: String in ids:
		selected[id] = true
	for id: String in all:
		if selected.has(id):
			continue
		var k := kind_of(id)
		if not k.is_empty() and not ed.is_locked(k, ed.find(k, id)):
			out.append({"kind": k, "id": id})
	return out

# ================================================================ drop rule (D15)

## A move begins or ends: no feedback, and the possible parents are collected anew at its next step.
func reset_plan() -> void:
	plan = {}
	plan_entry = {}
	_among = {}


## During a move: what releasing would do for the dragged token / object (first moved item that can link).
func update_plan(moving: Array) -> void:
	plan = {}
	plan_entry = {}
	var ex := {}
	for e: Dictionary in moving:
		ex[str(e["id"])] = true
	for e: Dictionary in moving:
		var k := str(e["kind"])
		if not k in ["token", "object"]:
			continue
		var d := ed.find(k, str(e["id"]))
		if d.is_empty():
			continue
		var fr := MapLinkDrop.frame_of(ed.view, k, d)
		if not _among.has(fr):
			_among[fr] = MapLinkDrop.parents_for(ed.view, k, d)
		var pl := MapLinkDrop.plan(ed.view, k, d, Store.v2(d.get("pos")), ex, _among[fr])
		if str(pl["action"]) in ["detach", "ride", "attach", "refused"]:
			plan = pl
			plan_entry = {"kind": k, "id": str(e["id"])}
			return


## The move was released: apply the rule to the dragged items (inside the open transaction). Returns toasts shown.
## The possible parents are read from the whole map as it is NOW, once per fixed layer of the dragged items (not taken
## from the feedback of the drag, and not once per item: 34 figures put down together searched 4 000 objects 34 times,
## a quarter of a second). Nothing in this loop moves an item to another fixed layer — a mount that takes a rider
## already was one — so every item gets the answer it would get from its own search (tests/drag_follow_test.gd, E).
func apply_drop(moving: Array) -> int:
	var shown := 0
	var ex := {}
	for e: Dictionary in moving:
		ex[str(e["id"])] = true
	var among := {}
	for e: Dictionary in moving:
		var k := str(e["kind"])
		if not k in ["token", "object"]:
			continue
		var id := str(e["id"])
		var d := ed.find(k, id)
		if d.is_empty():
			continue
		var fr := MapLinkDrop.frame_of(ed.view, k, d)
		if not among.has(fr):
			among[fr] = MapLinkDrop.parents_for(ed.view, k, d)
		var pl := MapLinkDrop.plan(ed.view, k, d, Store.v2(d.get("pos")), ex, among[fr])
		var nm := name_of(k, id)
		if str(pl["action"]) == "detach":
			ed.hist.touch(k, id)
			var was_ride := str(d.get("attach_kind", "")) == MapAttach.RIDE
			MapAttach.detach(d)
			ed.view.update_item(k, id)
			App.toast((I18n.t("“%s” got off.") if was_ride else I18n.t("“%s” was detached.")) % nm, "info")
			shown += 1
		var rf: Dictionary = pl.get("refused", {})
		if not rf.is_empty():   # linking-fix: a refused auto-attach (ring / depth) says why
			App.toast(MapAttach.link_error_text(str(rf["error"]), name_of(str(rf["kind"]), str(rf["id"]))), "warning")
			shown += 1
		var t: Dictionary = pl.get("target", {})
		if t.is_empty() or not str(t["kind"]) in ["token", "object"]:
			continue
		var parent := ed.find(str(t["kind"]), str(t["id"]))
		var err := MapAttach.link_error(pool(), id, str(t["id"]))
		if not err.is_empty():
			App.toast(MapAttach.link_error_text(err, name_of(str(t["kind"]), str(t["id"]))), "warning")
			continue
		ed.hist.touch(k, id)
		ed.hist.touch(str(t["kind"]), str(t["id"]))
		var ride := str(t["link"]) == MapAttach.RIDE
		var ok := MapAttach.mount(pool(), d, parent) if ride else MapAttach.attach(pool(), d, parent)
		if ok:
			ed.view.update_item(str(t["kind"]), str(t["id"]))
			ed.view.update_item(k, id)
			var pn := name_of(str(t["kind"]), str(t["id"]))
			App.toast((I18n.t("“%s” rides “%s” now.") if ride else I18n.t("“%s” is attached to “%s” now.")) % [nm, pn], "success")
			shown += 1
	plan = {}
	plan_entry = {}
	return shown


func plan_text() -> String:
	var t := MapLinkDrop.plan_text(plan)
	if t.is_empty():
		return ""
	var e := MapLinkDrop.plan_entry(plan)
	return I18n.t(t) % name_of(str(e.get("kind", "")), str(e.get("id", "")))


## Overlay: the target / old parent outline + the text under the pointer.
func draw_plan(ci: MapDrawNode) -> void:
	if plan.is_empty():
		return
	var px := ed.view.get_px_size()
	MapLinkDrop.draw(ci, ed.view, plan, px)
	var txt := plan_text()
	var font := ed.view.get_theme_default_font()
	if txt.is_empty() or font == null:
		return
	var fs := UI.s(13)
	var sz := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var at := ed.mouse_map + Vector2(UI.s(14), UI.s(26)) * px
	var vr := ed.view.get_view_rect()   # linking-fix: a long text (German) stays inside the visible map
	if vr.size.x > 0.0 and at.x + (sz.x + UI.s(18)) * px > vr.end.x:
		at.x = maxf(vr.position.x + UI.s(8) * px, vr.end.x - (sz.x + UI.s(18)) * px)
	ci.draw_set_transform(at, 0.0, Vector2(px, px))
	ci.draw_rect(Rect2(Vector2(-UI.s(6), -sz.y + UI.s(2)), sz + Vector2(UI.s(12), UI.s(6))), Color(0, 0, 0, 0.75))
	ci.draw_string(font, Vector2.ZERO, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, MapLinkDrop.text_color(plan))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

# ================================================================ menus + inspector

## Right-click entries for a token / object: constraints (attached children), squads. [{text, icon, call, checked?}]
func context_entries(kind: String, id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not kind in ["token", "object"]:
		return out
	var d := ed.find(kind, id)
	if d.is_empty():
		return out
	if MapAttach.is_attached(d):
		var cur := MapAttach.inherit_of(d)
		for key in MapAttach.INHERIT:
			if key == "delete" and kind == "token":
				continue
			var kk := key
			var on := cur.has(key)
			out.append({"text": I18n.t("Takes from the parent: %s") % I18n.t(str(MapAttach.INHERIT_LABELS[key])), "icon": "link", "checked": on,
				"call": func() -> void: toggle_inherit(kind, id, kk, not on)})
	var sel_links: Array = ed.sel.filter(func(s: Dictionary) -> bool: return str(s["kind"]) in ["token", "object"])
	var sq := MapAttach.squad_of(d)
	if sel_links.size() > 1:
		out.append({"text": I18n.t("Form a squad of the %d selected") % sel_links.size(), "icon": "flag", "call": func() -> void: make_squad(sel_links)})
	if sq.is_empty():
		for other in squads().slice(0, 4):
			var o := other
			out.append({"text": I18n.t("Join squad “%s”") % o, "icon": "flag", "call": func() -> void: set_squad([{"kind": kind, "id": id}], o)})
	else:
		out.append({"text": I18n.t("Select squad “%s”") % sq, "icon": "flag", "call": func() -> void: select_squad(sq)})
		out.append({"text": I18n.t("Leave squad “%s”") % sq, "icon": "x", "call": func() -> void: set_squad([{"kind": kind, "id": id}], "")})
		out.append({"text": I18n.t("Dissolve squad “%s”") % sq, "icon": "x", "call": func() -> void: dissolve(sq)})
	return out


## Inspector section "Attachment & squad" of a token / object (folds animated; rebuilds itself on edits).
func inspector_section(kind: String, id: String) -> Control:
	var holder := UI.vbox([], 6)
	var fill := func() -> void:
		UI.clear(holder)
		_fill_section(holder, kind, id)
	fill.call()
	var on_doc := func() -> void:
		if is_instance_valid(holder) and holder.is_inside_tree():
			fill.call_deferred()
	ed.doc_changed.connect(on_doc)
	holder.tree_exiting.connect(func() -> void:
		if ed.doc_changed.is_connected(on_doc):
			ed.doc_changed.disconnect(on_doc))
	var d := ed.find(kind, id)
	var open := MapAttach.is_attached(d) or not MapAttach.squad_of(d).is_empty()
	return UI.fold(I18n.t("Attachment & squad"), holder, open)


static func _note(text: String) -> Label:
	var l := UI.label(text, "Small")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _fill_section(box: VBoxContainer, kind: String, id: String) -> void:
	var d := ed.find(kind, id)
	if d.is_empty():
		return
	if MapAttach.is_attached(d):
		var pk := kind_of(MapAttach.parent_id(d))
		var pn := name_of(pk, MapAttach.parent_id(d)) if not pk.is_empty() else "?"
		var ride := str(d.get("attach_kind", "")) == MapAttach.RIDE
		box.add_child(_note((I18n.t("Rides “%s”") if ride else I18n.t("Attached to “%s”")) % pn))
		box.add_child(UI.label(I18n.t("Takes from the parent:"), "Small"))
		var chips := UI.flow([], 4)
		var cur := MapAttach.inherit_of(d)
		for key in MapAttach.INHERIT:
			if key == "delete" and kind == "token":
				continue
			var kk := key
			chips.add_child(UI.chip(I18n.t(str(MapAttach.INHERIT_LABELS[key])), cur.has(key), func(on: bool) -> void: toggle_inherit(kind, id, kk, on)))
		box.add_child(chips)
		if MapAttach.is_legacy(d):
			box.add_child(_note(I18n.t("Made before constraints existed: position, rotation and visibility follow.")))
		var row := UI.hbox([
			UI.button(I18n.t("Detach"), "x", func() -> void: ed._layers.detach_items([{"kind": kind, "id": id}]), "Flat"),
			UI.button(I18n.t("Defaults"), "rotate-ccw", func() -> void:
				set_inherit([{"kind": kind, "id": id}], MapAttach.defaults_for(str(ed.find(kind, id).get("attach_kind", MapAttach.ATTACH)))), "Flat",
				I18n.t("The usual set of this link: attached = everything, riding = position, rotation and visibility")),
		], 6)
		box.add_child(row)
	else:
		box.add_child(_note(I18n.t("Not attached. Drag it onto a character (attachments) or a mount (characters) to link it.")))
	box.add_child(UI.sep())
	var sq := MapAttach.squad_of(d)
	if sq.is_empty():
		var items: Array = [[I18n.t("No squad"), ""]]
		for s in squads():
			items.append([s, s])
		var opt := UI.option(items, "", func(v: Variant) -> void:
			if not str(v).is_empty():
				set_squad([{"kind": kind, "id": id}], str(v)))
		opt.tooltip_text = I18n.t("Members of a squad move together (and their attachments with them).")
		box.add_child(UI.form_row(I18n.t("Squad"), opt))
		box.add_child(UI.button(I18n.t("New squad with this item"), "flag", func() -> void:
			set_squad([{"kind": kind, "id": id}], MapAttach.free_squad_name(pool(), I18n.t("Squad"))), "Flat"))
	else:
		var n := MapAttach.squad_members(pool(), sq).size()
		var name_edit := UI.line_edit(I18n.t("Squad name"), sq)
		name_edit.text_submitted.connect(func(t: String) -> void:
			if not rename(sq, t):
				name_edit.text = sq)
		box.add_child(UI.form_row(I18n.t("Squad"), name_edit))
		box.add_child(_note(I18n.t("%d members – moving one moves all.") % n))
		box.add_child(UI.hbox([
			UI.button(I18n.t("Select squad"), "flag", func() -> void: select_squad(sq), "Flat"),
			UI.button(I18n.t("Leave"), "x", func() -> void: set_squad([{"kind": kind, "id": id}], ""), "Flat"),
			UI.button(I18n.t("Dissolve"), "x", func() -> void: dissolve(sq), "Flat"),
		], 6))
