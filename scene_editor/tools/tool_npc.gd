extends SeFigureTool
## NPC (N) — preview SeNsc: HOW WIKI NPCs ARE PLACED. "From the wiki | New NPC"; search; the NPCs of the scene's place
## first ("At this place": Atlas place NPCs + wiki "lives in" the place or a place inside it), then the world's other
## NPCs; each row: initials, name, role, attitude, "Place" or "✓ in the scene" + "Show". The selected NPC shows its wiki
## excerpt (appearance, stat block + "View stat block", faction, place) and its options in this scene: attitude (as in
## the wiki | different …), group (an enemy group lets it fight along and count for the challenge; "replace" a nameless
## figure of its stat block), visible at the start, "Place <name>". Every NPC stands at most once in a scene.
## "New NPC …" makes a wiki page in the world (name, role, attitude, stat block, place of this scene) and arms placing.

const SEARCH_MAX := 40               # rows of "more of the world" while searching
const ATT_KEYS := ["friendly", "neutral", "hostile"]

var mode := "wiki"                   # wiki | new
var search := ""
var sel_id := ""
var armed := false
var att_mode := "wiki"               # wiki | other
var att_other := "neutral"
var group := SeFigureOps.NPC_GROUP   # target group (SeFigureOps.NPC_GROUP = the scene's NPC group)
var visible := true
var replace := false
var show_all := false
var new_doc := {"name": "", "occupation": "", "attitude": "", "ref": "", "ref_name": ""}
var _npcs: Array[Dictionary] = []
var _npcs_ok := false


func panel_info() -> String:
	return I18n.t("Choose an NPC, then click on the map. Stats and attitude come from its wiki page.")


func panel_head() -> Dictionary:
	return {"badge": I18n.t("from the world's wiki")}


func hint() -> String:
	return I18n.t("NPC – choose an NPC from the wiki and click on the map · Esc: cancel")


func chip() -> Dictionary:
	var n := selected()
	if mode == "new":
		return {"title": I18n.t("New NPC"), "text": I18n.t("Make it first, then click on the map"), "color": COL_NPC}
	if armed and not n.is_empty():
		return {"title": I18n.tf("Place NPC: %s", [str(n.get("name", ""))]), "text": I18n.tf("Click: place %s · Esc: cancel", [str(n.get("name", ""))]), "color": COL_NPC}
	if not n.is_empty() and not ops().npc_token(sel_id).is_empty():
		return {"title": I18n.tf("%s · in the scene", [str(n.get("name", ""))]), "text": I18n.t("Drag: move · double click: properties"), "color": COL_NPC}
	return {"title": I18n.t("NPC##tool"), "text": I18n.t("Choose an NPC on the right, then click on the map"), "color": COL_NPC}


## NPC tokens of the scene ([{level, item}]).
func placed() -> Array[Dictionary]:
	return scene_items_of("tokens").filter(func(e: Dictionary) -> bool: return SceneFigures.is_npc(e["item"]))


## The NPCs of the campaign's world (read again whenever the panel is built; typing in the search reuses them).
func npcs() -> Array[Dictionary]:
	if not _npcs_ok:
		_npcs = SceneFigures.world_npcs(ops().campaign_id())
		_npcs_ok = true
	return _npcs


func selected() -> Dictionary:
	for n in npcs():
		if str(n.get("id", "")) == sel_id:
			return n
	return NpcStore.get_npc(sel_id) if not sel_id.is_empty() else {}


func place() -> Dictionary:
	return SceneFigures.scene_place(se().scene.scene) if se().scene.active() else {}

# ================================================================ state

## Pick an NPC in the list (its excerpt + options show; placing is not armed yet).
func pick(id: String) -> void:
	if id != sel_id:
		att_mode = "wiki"
		replace = false
		var t := ops().npc_token(id)
		visible = t.is_empty() or not bool(t.get("hidden", false))
	sel_id = id
	armed = false
	_changed()


## "Place": pick it and arm placing (a click on the map places it). An NPC already in the scene is shown instead.
func arm_npc(id: String) -> void:
	pick(id)
	if not ops().npc_token(id).is_empty():
		show_npc(id)
		return
	armed = true
	_changed()


func disarm() -> void:
	if not armed:
		return
	armed = false
	_changed()


func show_npc(id: String) -> void:
	var t := ops().npc_token(id)
	if not t.is_empty():
		show_item("token", str(t["id"]))


func set_mode(m: String) -> void:
	mode = m
	armed = false
	_changed()


func _changed() -> void:
	if ed.tool == self:
		ed.rebuild_options()
	ed.refresh_hint()
	redraw()


## The options of the selected NPC for placing.
func _opts() -> Dictionary:
	var o := {"attitude": att_other if att_mode == "other" else "", "group_id": group, "hidden": not visible}
	if replace:
		var r := replaceable()
		if not r.is_empty():
			o["replace_id"] = str(r["id"])
	return o


## A nameless figure of the NPC's stat block in the target group (the NPC can replace it).
func replaceable() -> Dictionary:
	var n := selected()
	var sb: Dictionary = n.get("statblock", {}) if n.get("statblock") is Dictionary else {}
	var ref := str(sb.get("ref", ""))
	if ref.is_empty() or group == SeFigureOps.NPC_GROUP or group.is_empty():
		return {}
	for t: Variant in ops().members(group):
		if SceneFigures.is_enemy(t) and SceneFigures.ref_of(t) == ref and ed.find("token", str((t as Dictionary)["id"])).size() > 0:
			return t
	return {}

# ================================================================ map

func on_press(p: Vector2, m: Dictionary) -> void:
	if armed and not sel_id.is_empty():
		place_selected(p, m)
		return
	press_figure(p, m)


## Place the selected NPC at a map position (snapped). Returns the token id.
func place_selected(p: Vector2, m: Dictionary = {}) -> String:
	var n := selected()
	if n.is_empty():
		return ""
	var size := SceneFigures.cells_of(EnemyDB.creature_doc(str((n.get("statblock", {}) as Dictionary).get("ref", "")))) if n.get("statblock") is Dictionary else 1.0
	var id := ops().place_npc(sel_id, snapped_pos(p, m, size), _opts())
	armed = false
	replace = false
	_changed()
	return id


## An NPC dropped on the map (dmc_npc): the selected one with its options, others as in the wiki into the NPC group.
func drop_npc(id: String, p: Vector2) -> String:
	if id == sel_id:
		return place_selected(p)
	var nid := ops().place_npc(id, view.snap_center(p, 1.0) if ed.snap_on else p, {"group_id": SeFigureOps.NPC_GROUP})
	sel_id = id
	armed = false
	_changed()
	return nid


func cancel() -> bool:
	if cancel_drag():
		return true
	if armed:
		disarm()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	if not sel_id.is_empty() and not armed:
		var t := ops().npc_token(sel_id)
		if not t.is_empty():
			draw_rings(ci, [str(t["id"])], COL_NPC)
	if armed and has_cursor() and not dragging():
		var n := selected()
		var at := view.snap_center(_cur, 1.0) if ed.snap_on else _cur
		draw_ghost(ci, at, 1.0, COL_NPC, SceneFigures.initials(str(n.get("name", "?"))))
		if replace:
			var r := replaceable()
			if not r.is_empty():
				draw_rings(ci, [str(r["id"])], AppTheme.DANGER)

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	_npcs_ok = false
	var seg := segmented([[I18n.t("From the wiki"), "wiki"], [I18n.t("New NPC"), "new"]], mode, func(v: Variant) -> void: set_mode(str(v)), "NpcMode")
	box.add_child(seg)
	if mode == "new":
		_build_new(box)
		return
	var s := UI.search_box(I18n.t("Search NPCs …"), func(t: String) -> void:
		search = t
		_fill_lists())
	s.name = "NpcSearch"
	s.text = search
	box.add_child(s)
	var here_box := section(box, I18n.t("At this place"))
	here_box.name = "AtThisPlace"
	var more_box := section(box, I18n.t("More NPCs of the world"))
	more_box.name = "MoreOfWorld"
	set_meta("lists", [here_box, more_box])
	_fill_lists()
	_build_detail(box)
	var nb := UI.button(I18n.t("+ New NPC …"), "user-plus", func() -> void: set_mode("new"), "Flat", I18n.t("Makes a wiki page for the NPC in the campaign's world"))
	nb.name = "NewNpcButton"
	nb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(nb)
	note(box, I18n.t("NPCs can also be dragged onto the map – from this list or from the atlas."))
	note(box, I18n.t("Nameless enemies like “Bandit” come from the bestiary: tool Enemies (G)."))


## The two lists (at this place · more of the world), refilled while typing in the search.
func _fill_lists() -> void:
	var lists: Array = get_meta("lists", [])
	if lists.size() < 2 or not is_instance_valid(lists[0]):
		return
	var here_box: VBoxContainer = lists[0]
	var more_box: VBoxContainer = lists[1]
	for b: VBoxContainer in [here_box, more_box]:
		while b.get_child_count() > 1:
			var c := b.get_child(1)
			b.remove_child(c)
			c.queue_free()
	var pl := place()
	var ord := SceneFigures.order_npcs(npcs(), pl, search)
	var here: Array = ord["here"]
	var more: Array = ord["more"]
	_set_count(here_box, here.size())
	_set_count(more_box, more.size())
	var head := here_box.get_child(0) as HBoxContainer
	if head != null and head.get_child_count() > 0 and head.get_child(0) is Label:
		(head.get_child(0) as Label).text = (I18n.tf("At this place (%s)", [str(pl["name"])]) if not pl.is_empty() else I18n.t("At this place")).to_upper()
		(head.get_child(0) as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if pl.is_empty():
		note(here_box, I18n.t("The scene has no place yet (scene page → place on a world map). NPCs of that place would come first."))
	elif here.is_empty():
		note(here_box, I18n.t("No NPC lives at this place (wiki: “Lives in”)."))
	for n: Dictionary in here:
		_npc_row(here_box, n)
	if npcs().is_empty():
		note(more_box, I18n.t("The world has no NPCs yet – “New NPC …” makes one."))
	var limit := more.size() if show_all else mini(more.size(), 12 if search.is_empty() else SEARCH_MAX)
	for i in limit:
		_npc_row(more_box, more[i])
	if limit < more.size() and not search.is_empty():
		note(more_box, I18n.tf("%d more – search or filter to narrow them down.", [more.size() - limit]))
	elif limit < more.size():
		var all := UI.button(I18n.tf("Show all %d NPCs of the world", [more.size()]), "", func() -> void:
			show_all = true
			_fill_lists(), "Flat")
		all.name = "ShowAllNpcs"
		more_box.add_child(all)


func _set_count(sec: VBoxContainer, n: int) -> void:
	var head := sec.get_child(0) as HBoxContainer
	if head == null:
		return
	var lbl: Label = head.get_node_or_null("Count") as Label
	if lbl == null:
		lbl = UI.label("", "Small")
		lbl.name = "Count"
		lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		lbl.add_theme_color_override("font_color", AppTheme.FAINT)
		head.add_child(lbl)
	lbl.text = str(n)


func _att_color(a: String) -> Color:
	return SePropsNpc.att_color(a)


func _npc_row(box: VBoxContainer, n: Dictionary) -> void:
	var id := str(n.get("id", ""))
	var in_scene := not ops().npc_token(id).is_empty()
	var on := id == sel_id
	var b := Button.new()
	b.name = "Npc_" + id
	b.theme_type_variation = "Nav"
	b.toggle_mode = true
	b.button_pressed = on
	b.focus_mode = Control.FOCUS_NONE
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.clip_text = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.text = str(n.get("name", ""))
	b.pressed.connect(func() -> void: pick(id))
	var nm := str(n.get("name", ""))
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		b.set_drag_preview(UI.panel(UI.margin(UI.label(nm, ""), 0, 8, 4), "Overlay"))
		return {"type": "dmc_npc", "id": id, "title": nm}, Callable(), Callable())
	var att := str(n.get("attitude", ""))
	var sub := UI.hbox([], 6)
	var role := SceneFigures.role_of(n)
	if not role.is_empty():
		var rl := UI.label(role, "Small")
		rl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rl.add_theme_color_override("font_color", AppTheme.MUTED)
		rl.clip_text = true
		rl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		sub.add_child(rl)
	sub.add_child(EdScene.badge(NpcStore.attitude_label(att), _att_color(att)))
	var col := UI.vbox([b, sub], 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var parts: Array = [tag(SceneFigures.initials(nm), COL_NPC), col]
	if in_scene:
		var ok := UI.label(I18n.t("✓ in the scene"), "Small")
		ok.add_theme_color_override("font_color", AppTheme.SUCCESS)
		var sh := UI.button(I18n.t("Show##map"), "", func() -> void: show_npc(id), "Flat", I18n.t("Show on the map"))
		sh.name = "ShowNpc_" + id
		parts.append(UI.vbox([ok, sh], 0))
	else:
		var armed_here := armed and on
		var pb := UI.button(I18n.t("Click on the map") if armed_here else I18n.t("Place##figures"), "", func() -> void:
			if armed and sel_id == id:
				disarm()
			else:
				arm_npc(id), "Primary" if armed_here else "")
		pb.name = "PlaceNpc_" + id
		parts.append(pb)
	var r := UI.hbox(parts, 8)
	box.add_child(r)


## The selected NPC: wiki excerpt + its options in this scene (or where it stands already).
func _build_detail(box: VBoxContainer) -> void:
	var n := selected()
	if n.is_empty():
		return
	var s := section(box, I18n.t("Selected"))
	s.name = "SelectedNpc"
	var c := card(s, "NpcDetail")
	var nm := str(n.get("name", ""))
	var t := ops().npc_token(sel_id)
	var in_scene := not t.is_empty()
	var eff_att := att_other if att_mode == "other" else str(n.get("attitude", ""))
	var name_l := UI.label(nm, "")
	name_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var role_row := UI.flow([], 6)   # role and attitude wrap in a narrow panel
	name_l.clip_text = true
	var role := SceneFigures.role_of(n)
	if not role.is_empty():
		var rl := UI.label(role, "Small")
		rl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rl.add_theme_color_override("font_color", AppTheme.MUTED)
		role_row.add_child(rl)
	role_row.add_child(EdScene.badge(NpcStore.attitude_label(eff_att) + (("  " + I18n.t("(only here)")) if att_mode == "other" and not in_scene else ""), _att_color(eff_att)))
	var head_col := UI.vbox([name_l, role_row], 2)
	head_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pid := str(n.get("page_id", ""))
	var nid := sel_id
	var wiki := UI.button(I18n.t("Wiki ↗"), "", func() -> void:
		if not pid.is_empty():
			App.navigate("wiki", {"page_id": pid})
		else:
			App.navigate("wiki", {"npc_id": nid}), "Flat", I18n.t("Open the wiki page"))     # the wiki makes the page
	c.add_child(UI.hbox([tag(SceneFigures.initials(nm), COL_NPC), head_col, wiki], 8))
	# wiki excerpt
	var sb: Dictionary = n.get("statblock", {}) if n.get("statblock") is Dictionary else {}
	var ref := str(sb.get("ref", ""))
	var look := str(n.get("appearance", "")).strip_edges().get_slice("\n", 0)
	if not look.is_empty():
		SePropsBase.ro_row(c, I18n.t("Appearance##npc"), look, 96.0)
	var sb_box := UI.hbox([], 6)
	var sb_l := UI.label(str(sb.get("name", "")) if not ref.is_empty() else I18n.t("none"), "")
	sb_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	sb_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sb_l.clip_text = true
	sb_box.add_child(sb_l)
	if not ref.is_empty():
		var rec_b := EnemyDB.record(ref)
		if not rec_b.is_empty():
			sb_l.tooltip_text = I18n.tf("CR %s · from the bestiary", [str(rec_b.get("cr", "?"))])
		var sbn := str(sb.get("name", ""))
		sb_box.add_child(UI.button(I18n.t("View stat block"), "scroll", func() -> void: SePropsBase.show_stat_block(ed, sbn, ref), "Flat"))
	c.add_child(UI.form_row(I18n.t("Stat block"), sb_box, 96.0))
	if not str(n.get("faction", "")).is_empty():
		SePropsBase.ro_row(c, I18n.t("Faction"), str(n["faction"]), 96.0)
	if not str(n.get("location", "")).is_empty():
		SePropsBase.ro_row(c, I18n.t("Place (wiki)"), str(n["location"]), 96.0)
	note(c, I18n.t("From the wiki page. Changes there apply in every scene."))
	if in_scene:
		var cell_t := ""
		var tt := ed.find("token", str(t["id"]))
		if not tt.is_empty():
			var cc := MapGeo.cell_of(Store.v2(tt.get("pos", [0, 0])), doc().get("grid", {}))
			cell_t = I18n.tf("Cell %d · %d", [cc.x, cc.y])
		else:
			cell_t = I18n.t("on another level")
		note(c, I18n.tf("Stands in this scene already: %s. Every NPC stands only once in a scene.", [cell_t]))
		var tid := str(t["id"])
		var showb := UI.button(I18n.t("Show on the map"), "", func() -> void: show_npc(nid))
		showb.name = "ShowSelectedNpc"
		var props := UI.button(I18n.t("Properties →"), "", func() -> void:
			ed.set_tool("select")
			ed.select([{"kind": "token", "id": tid}]), "Flat")
		c.add_child(UI.flow([showb, props], 6))
		return
	# ---- in this scene
	var sub := UI.label(I18n.t("In this scene").to_upper(), "Small")
	sub.add_theme_color_override("font_color", AppTheme.MUTED)
	c.add_child(sub)
	var att_seg := segmented([[I18n.tf("As in the wiki: %s", [NpcStore.attitude_label(str(n.get("attitude", "")))]), "wiki"], [I18n.t("Different …"), "other"]], att_mode,
		func(v: Variant) -> void:
			att_mode = str(v)
			_changed(), "AttitudeMode")
	c.add_child(UI.form_row(I18n.t("Attitude"), att_seg, 96.0))
	if att_mode == "other":
		var items: Array = []
		for k: String in ATT_KEYS:
			items.append([NpcStore.attitude_label(k), k])
		var ao := segmented(items, att_other, func(v: Variant) -> void:
			att_other = str(v)
			_changed(), "AttitudeOther")
		c.add_child(UI.form_row("", ao, 96.0))
		note(c, I18n.t("Applies only in this scene. The wiki stays as it is."))
	# group
	var gitems: Array = []
	var has_npc_group := false
	for g: Variant in SceneFigures.groups(rec()):
		if g is Dictionary:
			gitems.append([str((g as Dictionary).get("name", "")), str((g as Dictionary)["id"])])
			has_npc_group = has_npc_group or str((g as Dictionary).get("kind", "")) == "npcs"
	if not has_npc_group:
		gitems.append([I18n.t("NPCs##group"), SeFigureOps.NPC_GROUP])
	gitems.append([I18n.t("— no group —"), ""])
	if group == SeFigureOps.NPC_GROUP and has_npc_group:
		for g: Variant in SceneFigures.groups(rec()):
			if g is Dictionary and str((g as Dictionary).get("kind", "")) == "npcs":
				group = str((g as Dictionary)["id"])
				break
	var go := UI.option(gitems, group, func(v: Variant) -> void:
		group = str(v)
		replace = false
		if ops().group_hidden(group):
			visible = false
		_changed())
	go.name = "NpcGroup"
	go.fit_to_longest_item = false
	go.clip_text = true
	go.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	go.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.add_child(UI.form_row(I18n.t("Group##noun"), go, 96.0))
	var g_now := SceneFigures.group(rec(), group)
	if g_now.is_empty() or str(g_now.get("kind", "")) == "npcs":
		note(c, I18n.tf("Does not fight along on its own and does not count for the challenge. In combat you put %s on a side.", [nm]))
	else:
		var extra: Array = []
		if not ref.is_empty() and not EnemyDB.record(ref).is_empty():
			extra.append(EnemyDB.encounter_entry(ref, 1))
		var appears := SceneFigures.appear_triggers(rec(), group)
		var line := I18n.tf("Fights with “%s”.", [str(g_now.get("name", ""))])
		if not bool(g_now.get("visible", true)) and not appears.is_empty():
			line = I18n.tf("Appears with “%s” through the trigger “%s”.", [str(g_now.get("name", "")), str(appears[0].get("name", ""))])
		if not ref.is_empty():
			line += " " + I18n.tf("Stats from the stat block “%s”.", [str(sb.get("name", ""))])
		note(c, line)
		var rp := replaceable()
		var before := ops().group_challenge(group)
		var after := ops().group_challenge(group, [] if (replace and not rp.is_empty()) else extra)
		var bt := ""
		if bool(before.get("rateable", false)) and str(before.get("label_text", "")) != str(after.get("label_text", "")):
			bt = I18n.tf("before: %s – %s", [str(before.get("label_text", "")), str(before.get("xp_text", ""))])
		challenge_box(c, after, I18n.t("Challenge"), "", bt)
		if not rp.is_empty():
			note(c, I18n.tf("The group already has a nameless %s (%s).", [str(sb.get("name", "")), str(rp.get("name", ""))]))
			c.add_child(segmented([[I18n.t("In addition"), false], [I18n.tf("Replace %s", [SceneFigures.initials(str(rp.get("name", "")))]), true]], replace,
				func(v: Variant) -> void:
					replace = bool(v)
					_changed(), "ReplaceMode"))
	# visible at the start
	var hidden_group := ops().group_hidden(group)
	var vis := UI.toggle(I18n.t("Visible at the start"), visible and not hidden_group, func(on: bool) -> void:
		visible = on
		_changed())
	vis.name = "NpcVisible"
	vis.disabled = hidden_group
	c.add_child(vis)
	note(c, I18n.t("Hidden until its group appears") if hidden_group else (I18n.tf("The players see %s at once", [nm]) if visible else I18n.t("Hidden – you reveal it")))
	var pb := UI.button(I18n.t("Now click on the map …") if armed else I18n.tf("Place %s", [nm]), "map-pin", func() -> void:
		if armed:
			disarm()
		else:
			arm_npc(nid), "" if armed else "Primary")
	pb.name = "PlaceSelectedNpc"
	c.add_child(pb)


## "New NPC": name, role, attitude, stat block (bestiary), place of this scene → a wiki page in the world, then placing
## is armed for it.
func _build_new(box: VBoxContainer) -> void:
	var c := card(box, "NewNpcForm")
	var ne := UI.line_edit(I18n.t("e.g. Fisher Bram"), str(new_doc["name"]), func(t: String) -> void: new_doc["name"] = t)
	ne.name = "NewNpcName"
	c.add_child(UI.form_row(I18n.t("Name"), ne, 96.0))
	var re := UI.line_edit(I18n.t("e.g. Fisher"), str(new_doc["occupation"]), func(t: String) -> void: new_doc["occupation"] = t)
	re.name = "NewNpcRole"
	c.add_child(UI.form_row(I18n.t("Occupation / role"), re, 96.0))
	var items: Array = []
	for k: String in NpcStore.ATTITUDES:
		items.append([NpcStore.attitude_label(k), k])
	c.add_child(UI.form_row(I18n.t("Attitude"), segmented(items, str(new_doc["attitude"]), func(v: Variant) -> void: new_doc["attitude"] = str(v), "NewNpcAttitude"), 96.0))
	if str(new_doc["ref"]).is_empty():
		var d := default_statblock()
		new_doc["ref"] = str(d.get("ref", ""))
		new_doc["ref_name"] = str(d.get("name", ""))
	var sbl := str(new_doc["ref_name"]) if not str(new_doc["ref"]).is_empty() else I18n.t("none")
	var rec_b := EnemyDB.record(str(new_doc["ref"]))
	if not rec_b.is_empty():
		sbl += "  · " + I18n.tf("CR %s · from the bestiary", [str(rec_b.get("cr", "?"))])
	var sbb := UI.button(sbl, "scroll", func() -> void:
		SeBestiary.pick_dialog(ed, I18n.t("Stat block"), func(r: String) -> void:
			new_doc["ref"] = r
			new_doc["ref_name"] = str(EnemyDB.record(r).get("name", ""))
			_changed(), {"ref": str(new_doc["ref"])}), "")
	sbb.name = "NewNpcStatBlock"
	sbb.alignment = HORIZONTAL_ALIGNMENT_LEFT
	sbb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	sbb.clip_text = true
	sbb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.add_child(UI.form_row(I18n.t("Stat block"), sbb, 96.0))
	note(c, I18n.t("Sets its stats when it comes to a fight."))
	var pl := place()
	SePropsBase.ro_row(c, I18n.t("Place##location"), str(pl.get("name", "")) if not pl.is_empty() else I18n.t("none"), 96.0)
	note(c, I18n.t("Makes an NPC page in the wiki of the world. Appearance, voice and secret are added there later."))
	var mk := UI.primary(I18n.t("Create and place"), "user-plus", func() -> void: create_npc())
	mk.name = "CreateNpc"
	c.add_child(mk)
	var back := UI.button(I18n.t("← Back to the list"), "", func() -> void: set_mode("wiki"), "Flat")
	back.name = "BackToList"
	box.add_child(back)


## The stat block a new NPC starts with: the compendium's "Commoner" when there is one.
func default_statblock() -> Dictionary:
	for r: Dictionary in SeBestiary.records():
		if str(r.get("src", "")) == "compendium" and (str(r.get("name_en", "")).to_lower() == "commoner" or str(r.get("name", "")).to_lower() == "commoner"):
			return {"ref": str(r["ref"]), "name": str(r["name"])}
	return {}


## "Create and place": the NPC page in the campaign's world (with this scene's place), selected and armed for placing.
## Returns the new NPC id ("" = no name).
func create_npc() -> String:
	var name := str(new_doc["name"]).strip_edges()
	if name.is_empty():
		App.toast(I18n.t("Give the NPC a name first."), "warning")
		return ""
	var cid := ops().campaign_id()
	var w := Wiki.world_of(cid) if not cid.is_empty() else {}
	var fields := {"campaign_ids": [cid] if not cid.is_empty() else [], "occupation": str(new_doc["occupation"]).strip_edges(),
		"attitude": str(new_doc["attitude"])}
	if not w.is_empty():
		fields["world_id"] = str(w["id"])
	if not str(new_doc["ref"]).is_empty():
		fields["statblock"] = {"ref": str(new_doc["ref"]), "name": str(new_doc["ref_name"])}
	var pl := place()
	if not pl.is_empty():
		fields["location"] = str(pl["name"])
	var npc := NpcStore.create(name, fields)
	_npcs_ok = false
	new_doc = {"name": "", "occupation": "", "attitude": "", "ref": "", "ref_name": ""}
	mode = "wiki"
	search = ""
	App.toast(I18n.tf("%s is in the wiki now – click on the map to place it.", [str(npc.get("name", name))]), "success")
	arm_npc(str(npc.get("id", "")))
	return str(npc.get("id", ""))
