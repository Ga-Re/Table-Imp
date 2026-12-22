extends SeFigureTool
## Line-up (U) — preview SeAufstellung: who stands where at the start and who joins later.
##   header: figures in total + the challenge of every enemy (party "4 × level 3")
##   GROUPS: a card per group (fold, name = highlight its figures on the map, count, eye = visible at the start); open:
##     its figures (tags, click = show), "+ Enemies" / "+ NPC from the wiki", settings: visible at the start, appears
##     through (the triggers that let it appear · "In the flow"), roll initiative together, when it appears: start
##     combat, the challenge (+ together with the other enemy groups); NPC groups: they do not count for the challenge;
##     a menu: rename, remove
##   PARTY: start points ★1–★n with who stands there (up / down = swap), "+ Start point (P)"
##   NOT PLACED YET: encounter figures without a token (drag onto the map, or click = place with the Enemies tool)
##   "+ Group", "Enemies", "NPC", "Load a saved group …" · ALSO AT THE START: fog at the start, note pins
## On the map: figures can be dragged (moved), double click = properties; the chosen group's figures get rings.

var sel_group := ""                 # the highlighted group ("party" = the party)
var _open := {}                     # group id -> folded open (the selected group opens)


func panel_info() -> String:
	return I18n.t("Who stands where at the start – and who joins later.")


func panel_head() -> Dictionary:
	return {"badge": I18n.t("Click = show on the map")}


func hint() -> String:
	return I18n.t("Line-up – set groups, move figures, swap start points · Esc: clear the selection")


func chip() -> Dictionary:
	if sel_group == "party":
		var n := ops().start_points().size()
		return {"title": I18n.tf("Party · start points ★1–★%d", [n]) if n > 0 else I18n.t("Party##scene"), "color": COL_PC,
			"text": I18n.t("Click a group: show its figures · drag a figure: move it · double click: properties")}
	var g := SceneFigures.group(rec(), sel_group)
	if not g.is_empty():
		var n2 := ops().members(sel_group).size()
		var vis := I18n.t("visible at the start") if bool(g.get("visible", true)) else I18n.t("hidden until a trigger")
		return {"title": (I18n.tf("%s · 1 figure · %s", [str(g.get("name", "")), vis]) if n2 == 1 else I18n.tf("%s · %d figures · %s", [str(g.get("name", "")), n2, vis])), "color": COL_NPC if str(g.get("kind", "")) == "npcs" else COL_ENEMY,
			"text": I18n.t("Click a group: show its figures · drag a figure: move it · double click: properties")}
	return {"title": I18n.t("Line-up"), "text": I18n.t("Click a group: show its figures · drag a figure: move it · double click: properties"), "color": AppTheme.ACCENT}


## Placed tokens of a group ("" = without group), scene items only.
func members(group_id: String) -> Array[Dictionary]:
	return scene_items_of("tokens").filter(func(e: Dictionary) -> bool:
		var t: Dictionary = e["item"]
		return str(t.get("group_id", "")) == group_id and (SceneFigures.is_enemy(t) or SceneFigures.is_npc(t)))


## Encounter entries with more creatures than placed tokens: [{entry, missing}].
func not_placed() -> Array[Dictionary]:
	return SceneFigures.not_placed(rec(), ops().tokens())


## Highlight a group (its figures get rings, the view shows them) — "" = none, "party" = the start points.
func select_group(gid: String) -> void:
	sel_group = gid
	if not gid.is_empty():
		_open[gid] = true
	var rect := Rect2()
	var any := false
	if gid == "party":
		for sp: Variant in ops().start_points():
			if sp is Dictionary:
				var p := Store.v2((sp as Dictionary).get("pos", [0, 0]))
				rect = Rect2(p, Vector2.ZERO) if not any else rect.expand(p)
				any = true
	else:
		for t: Variant in ops().members(gid):
			if not ed.find("token", str((t as Dictionary)["id"])).is_empty():
				var p2 := Store.v2((t as Dictionary).get("pos", [0, 0]))
				rect = Rect2(p2, Vector2.ZERO) if not any else rect.expand(p2)
				any = true
	if any and ed.is_inside_tree():
		view.fit_rect(rect.grow(cell() * 3.0))
	if ed.tool == self:
		ed.rebuild_options()
	ed.refresh_hint()
	redraw()


func on_press(p: Vector2, m: Dictionary) -> void:
	press_figure(p, m)


func cancel() -> bool:
	if cancel_drag():
		return true
	if not sel_group.is_empty():
		sel_group = ""
		ed.refresh_hint()
		redraw()
		return ed.sel.is_empty()
	return false


func draw(ci: MapDrawNode) -> void:
	if sel_group.is_empty() or sel_group == "party":
		return
	draw_rings(ci, ops().members(sel_group).map(func(t: Dictionary) -> String: return str(t["id"])))

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	var all := ops().tokens().filter(func(t: Dictionary) -> bool: return SceneFigures.is_enemy(t) or SceneFigures.is_npc(t))
	var ch := ops().scene_challenge()
	var head := UI.flow([], 6)
	head.name = "LineupTotal"
	var tl := UI.label(I18n.t("1 figure · in total") if all.size() == 1 else I18n.tf("%d figures · in total", [all.size()]), "")
	tl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	head.add_child(tl)
	if bool(ch.get("rateable", false)):
		head.add_child(EdScene.badge(str(ch.get("label_text", "")), SceneFigures.tone_color(int(ch.get("tone", 0)))))
		var pt := UI.label("(%s)" % str(ch.get("party_text", "")), "Small")
		pt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		pt.add_theme_color_override("font_color", AppTheme.MUTED)
		head.add_child(pt)
	box.add_child(head)
	_build_groups(box)
	_build_party(box)
	_build_not_placed(box)
	var add_group := UI.button(I18n.t("Group##noun"), "plus", func() -> void: _new_group(), "")
	add_group.name = "AddGroup"
	add_group.tooltip_text = I18n.t("A new group of figures")
	var to_enemy := UI.button(I18n.t("Enemies##tool"), "swords", func() -> void: ed.set_tool("enemy"), "")
	var to_npc := UI.button(I18n.t("NPC##tool"), "user", func() -> void: ed.set_tool("npc"), "")
	box.add_child(UI.flow([add_group, to_enemy, to_npc], 6))
	var saved := UI.button(I18n.t("Load a saved group …"), "folder-open", func() -> void: _saved_menu(), "Flat")
	saved.name = "LoadSavedGroup"
	saved.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(saved)
	_build_also(box)
	note(box, I18n.t("Tip: dragging figures on the map moves them. A double click on a figure shows its properties in Select."))


func _build_groups(box: VBoxContainer) -> void:
	var groups := SceneFigures.groups(rec())
	var g := section(box, I18n.t("Groups"), str(groups.size()))
	g.name = "Groups"
	if groups.is_empty():
		note(g, I18n.t("No groups yet. Groups keep figures together – e.g. “Bandits at the bank” at the start and “Reinforcements” that appear through a trigger."))
	var enemy_groups := groups.filter(func(x: Variant) -> bool: return x is Dictionary and str((x as Dictionary).get("kind", "")) != "npcs")
	for gr: Variant in groups:
		if gr is Dictionary:
			_group_card(g, gr, enemy_groups)
	var loose := members("")
	if not loose.is_empty():
		var c2 := card(g, "Group_none")
		row(c2, "users", I18n.t("Without group"), SceneFigures.figures_text(loose.size()))
		var chips := UI.flow([], 4)
		for e in loose:
			chips.add_child(_figure_chip(e["item"]))
		c2.add_child(chips)


func _group_card(box: VBoxContainer, gd: Dictionary, enemy_groups: Array) -> void:
	var gid := str(gd.get("id", ""))
	var npcs := str(gd.get("kind", "")) == "npcs"
	var col := COL_NPC if npcs else COL_ENEMY
	var list := members(gid)
	var vis := bool(gd.get("visible", true))
	var open := bool(_open.get(gid, sel_group == gid))
	var c := card(box, "Group_" + gid)
	# head: fold · name (+ sub) · count · eye
	var fold := UI.icon_button("chevron-down" if open else "chevron-right", I18n.t("Show / hide the settings"), func() -> void:
		_open[gid] = not open
		ed.rebuild_options(), 14)
	fold.name = "Fold"
	var appear := SceneFigures.appear_triggers(rec(), gid)
	var sub := I18n.t("visible at the start") if vis else I18n.t("hidden at the start")
	if not appear.is_empty():
		sub += " · " + I18n.tf("appears through “%s”", [str(appear[0].get("name", ""))])
	var nb := Button.new()
	nb.name = "SelectGroup"
	nb.theme_type_variation = "Flat"
	nb.focus_mode = Control.FOCUS_NONE
	nb.alignment = HORIZONTAL_ALIGNMENT_LEFT
	nb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	nb.text = str(gd.get("name", ""))
	nb.tooltip_text = I18n.t("Show its figures on the map")
	nb.clip_text = true
	nb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nb.icon = UI.icon("users", 16, col)
	nb.pressed.connect(func() -> void: select_group(gid))
	var count := UI.label(str(list.size()), "Small")
	count.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var eye := UI.icon_button("eye" if vis else "eye-off", I18n.t("Visible at the start – click to hide") if vis else I18n.t("Hidden at the start – click to show"),
		func() -> void: ops().set_group_visible(gid, not vis), 16)
	eye.name = "Eye"
	var menu := UI.icon_button("ellipsis", I18n.t("Group"), func() -> void: _group_menu(gid), 16)
	c.add_child(UI.hbox([fold, nb, count, eye, menu], 4))
	var subl := UI.label(sub, "Small")
	subl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	subl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	subl.add_theme_color_override("font_color", AppTheme.MUTED)
	c.add_child(subl)
	if sel_group == gid:
		(c.get_parent().get_parent() as PanelContainer).theme_type_variation = "Card"   # the highlighted group stands out
	if not open:
		return
	# figures
	var chips := UI.flow([], 4)
	chips.name = "Figures"
	for e in list:
		chips.add_child(_figure_chip(e["item"]))
	var add := UI.button(I18n.t("+ NPC from the wiki") if npcs else I18n.t("+ Enemies"), "", func() -> void:
		if npcs:
			ed.set_tool("npc")
			var nt: Variant = ed.tools.get("npc")
			if nt != null:
				nt.set("group", gid)
		else:
			var et: Variant = ed.tools.get("enemy")
			if et != null:
				et.set("target", gid)
			ed.set_tool("enemy"), "Flat")
	chips.add_child(add)
	c.add_child(chips)
	# settings
	var vt := UI.toggle(I18n.t("Visible at the start"), vis, func(on: bool) -> void: ops().set_group_visible(gid, on))
	vt.name = "VisibleAtStart"
	c.add_child(vt)
	var how := I18n.t("At the start of the scene") if vis else I18n.t("No trigger yet")
	if not appear.is_empty():
		how = ", ".join(PackedStringArray(appear.map(func(t: Dictionary) -> String: return I18n.tf("Trigger “%s”", [str(t.get("name", ""))]))))
	var how_l := UI.label(how, "")
	how_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	how_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	how_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var flow_b := UI.button(I18n.t("In the flow"), "zap", func() -> void: ed.set_tool("flow"), "Flat", I18n.t("Triggers are made in the flow (A): “Group appears”"))
	var at_l := UI.label(I18n.t("Appears through"), "Small")
	at_l.add_theme_color_override("font_color", AppTheme.MUTED)
	c.add_child(UI.vbox([at_l, UI.hbox([how_l, flow_b], 6)], 2))   # label above: fits the smallest window
	if npcs:
		note(c, I18n.t("NPCs do not count for the challenge. Put an NPC into an enemy group when it should fight along."))
		var first_npc: Dictionary = {}
		for e in list:
			if SceneFigures.is_npc(e["item"]) and not ed.find("token", str((e["item"] as Dictionary).get("id", ""))).is_empty():
				first_npc = e["item"]
				break
		if not first_npc.is_empty():
			var fid := str(first_npc.get("id", ""))
			var fnm := str(NpcStore.get_npc(str(first_npc.get("npc_id", ""))).get("name", first_npc.get("name", "")))
			var pl := UI.button(I18n.tf("Properties of %s", [fnm]), "", func() -> void:
				ed.set_tool("select")
				ed.select([{"kind": "token", "id": fid}]), "Flat")
			pl.name = "NpcProperties"
			pl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			pl.clip_text = true
			pl.alignment = HORIZONTAL_ALIGNMENT_LEFT
			pl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			c.add_child(pl)
		return
	var it := UI.toggle(I18n.t("Roll initiative together"), bool(gd.get("init_together", true)), func(on: bool) -> void: ops().set_group_flag(gid, "init_together", on))
	it.name = "InitTogether"
	c.add_child(it)
	var cb := UI.check(I18n.t("When it appears: start combat"), bool(gd.get("combat_on_appear", false)), func(on: bool) -> void: ops().set_group_flag(gid, "combat_on_appear", on))
	cb.name = "CombatOnAppear"
	c.add_child(cb)
	var r := ops().group_challenge(gid)
	var together := ""
	var others := enemy_groups.filter(func(x: Dictionary) -> bool: return str(x["id"]) != gid)
	if not others.is_empty():
		var entries := SceneFigures.group_entries(rec(), ops().tokens(), gid)
		for o: Dictionary in others:
			entries.append_array(SceneFigures.group_entries(rec(), ops().tokens(), str(o["id"])))
		var both := SceneFigures.challenge(entries, ops().campaign_id())
		if bool(both.get("rateable", false)):
			var names := PackedStringArray(others.map(func(x: Dictionary) -> String: return "“%s”" % str(x.get("name", ""))))
			together = I18n.tf("Together with %s: %s", [", ".join(names), str(both.get("label_text", ""))])
	challenge_box(c, r, I18n.t("Challenge"), together)


## A figure tag (initials + name) — click = select it and show it on the map.
func _figure_chip(t: Dictionary) -> Button:
	var nm := str(t.get("name", ""))
	var npc := SceneFigures.is_npc(t)
	if npc and not str(t.get("npc_id", "")).is_empty():
		nm = str(NpcStore.get_npc(str(t["npc_id"])).get("name", nm))
	var b := UI.button("%s  %s" % [SceneFigures.initials(nm), nm], "", Callable(), "Chip")
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.toggle_mode = false
	b.icon = UI.icon("eye-off" if bool(t.get("hidden", false)) else "circle", 10, COL_NPC if npc else (Color(SceneFigures.UNKNOWN_COLOR) if bool(t.get("unknown", false)) else COL_ENEMY))
	b.tooltip_text = I18n.t("hidden at the start") if bool(t.get("hidden", false)) else ""
	var tid := str(t.get("id", ""))
	b.pressed.connect(func() -> void:
		if not ed.find("token", tid).is_empty():
			show_item("token", tid))
	return b


func _group_menu(gid: String) -> void:
	var g := SceneFigures.group(rec(), gid)
	if g.is_empty():
		return
	UI.context_menu(ed, [
		[I18n.t("Rename …"), "pencil", func() -> void:
			UI.prompt(ed, I18n.t("Rename group"), I18n.t("Name"), str(g.get("name", "")), func(t: String) -> void: ops().rename_group(gid, t))],
		[I18n.t("Enemy group") if str(g.get("kind", "")) == "npcs" else I18n.t("NPC group"), "repeat", func() -> void:
			ops().set_group_flag(gid, "kind", "enemies" if str(g.get("kind", "")) == "npcs" else "npcs")],
		null,
		[I18n.t("Remove group (the figures stay)"), "trash-2", func() -> void: ops().delete_group(gid)],
	])


func _new_group() -> void:
	UI.prompt(ed, I18n.t("New group"), I18n.t("Name"), SceneFigures.unique_group_name(rec(), I18n.t("New group")), func(t: String) -> void:
		var gid := ops().add_group(t if not t.strip_edges().is_empty() else I18n.t("New group"))
		select_group(gid))


## Saved groups of the bestiary: pick one, the Enemies tool places it as a whole.
func _saved_menu() -> void:
	var gs := EnemyDB.groups()
	if gs.is_empty():
		App.toast(I18n.t("No saved groups yet – make them in the compendium under Monsters (e.g. “Bandit gang”)."), "info")
		return
	var items: Array = []
	for g: Dictionary in gs:
		var gid := str(g["id"])
		items.append([I18n.tf("%s (%d)", [str(g.get("name", "")), (g.get("refs", []) as Array).size()]), "users", func() -> void:
			ed.set_tool("enemy")
			var et: Variant = ed.tools.get("enemy")
			if et != null:
				et.call("arm_pack", gid)])
	UI.context_menu(ed, items)


func _build_party(box: VBoxContainer) -> void:
	var pc := section(box, I18n.t("Party##scene"))
	pc.name = "Party"
	var sp: Array = ops().start_points()
	var party := SceneFigures.party(ops().campaign_id(), rec().get("party_order", []) if rec().get("party_order") is Array else [])
	var c := card(pc, "PartyCard")
	var nb := UI.button(I18n.t("Party##scene"), "users", func() -> void: select_group("party"), "Flat")
	nb.alignment = HORIZONTAL_ALIGNMENT_LEFT
	nb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nb.icon = UI.icon("users", 16, COL_PC)
	var cnt := UI.label(str(party.size()), "Small")
	cnt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	c.add_child(UI.hbox([nb, cnt], 4))
	if sp.is_empty():
		note(c, I18n.t("No start points yet: the party stands at the party marker at the first start."))
	else:
		note(c, I18n.tf("Start points ★1–★%d · up / down swaps", [sp.size()]))
	var n := maxi(sp.size(), party.size())
	for i in n:
		var who := str((party[i] as Dictionary).get("name", "")) if i < party.size() else I18n.t("free")
		var star := ("★%d" % (i + 1)) if i < sp.size() else "–"
		var right: Array = []
		if i < party.size():
			var cid := str((party[i] as Dictionary).get("id", ""))
			var up := UI.icon_button("chevron-up", I18n.t("Earlier"), func() -> void: ops().move_party(cid, -1), 14)
			up.disabled = i == 0
			var down := UI.icon_button("chevron-down", I18n.t("Later"), func() -> void: ops().move_party(cid, 1), 14)
			down.disabled = i == party.size() - 1
			right = [up, down]
		row(c, "star" if i < sp.size() else "person-standing", "%s  %s" % [star, who], "", right, COL_PC)
	var add := UI.button(I18n.t("+ Start point (P)"), "", func() -> void: ed.set_tool("start"), "Flat")
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	c.add_child(add)


func _build_not_placed(box: VBoxContainer) -> void:
	var np := section(box, I18n.t("Not placed yet"))
	np.name = "NotPlaced"
	var miss := not_placed()
	if miss.is_empty():
		note(np, I18n.t("Every enemy of the encounter stands on the map."))
		return
	var flow := UI.flow([], 4)
	for m in miss:
		var en: Dictionary = m["entry"]
		var eid := str(en.get("id", ""))
		var nm := str(en.get("name", ""))
		var b := UI.button("%s  %s ×%d" % [SceneFigures.initials(nm), nm, int(m["missing"])], "", func() -> void:
			ed.set_tool("enemy")
			var et: Variant = ed.tools.get("enemy")
			if et != null:
				et.call("arm_entry", eid), "Chip", I18n.t("Click: place it with the Enemies tool · or drag it onto the map"))
		b.name = "NotPlaced_" + eid
		b.toggle_mode = false
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var payload := {"type": "dmc_enemy", "entry_id": eid, "ref": SceneFigures.entry_ref(en), "name": nm}
		b.set_drag_forwarding(func(_at: Vector2) -> Variant:
			b.set_drag_preview(UI.panel(UI.margin(UI.label(nm, ""), 0, 8, 4), "Overlay"))
			return payload, Callable(), Callable())
		flow.add_child(b)
	np.add_child(flow)
	var hint_l := UI.label(I18n.t("drag onto the map"), "Small")
	hint_l.add_theme_color_override("font_color", AppTheme.MUTED)
	np.add_child(hint_l)


func _build_also(box: VBoxContainer) -> void:
	var more := section(box, I18n.t("Also at the start"))
	more.name = "AlsoAtStart"
	var revealed := items_of("regions").filter(func(e: Dictionary) -> bool: return bool((e["item"] as Dictionary).get("revealed", false)))
	var fog_sub := I18n.tf("%d areas revealed", [revealed.size()]) if not revealed.is_empty() else I18n.t("everything hidden – reveal with the fog tool")
	if revealed.size() == 1:
		fog_sub = I18n.tf("“%s” revealed", [str((revealed[0]["item"] as Dictionary).get("name", ""))])
	var fog_right: Array = []
	if not revealed.is_empty():
		var rid := str((revealed[0]["item"] as Dictionary).get("id", ""))
		fog_right.append(UI.button(I18n.t("Show##map"), "", func() -> void: show_item("region", rid), "Flat", I18n.t("Show the revealed area on the map")))
	fog_right.append(UI.button(I18n.t("Edit"), "", func() -> void: ed.set_tool("fog"), "Flat", I18n.t("Edit the fog (F)")))
	row(more, "cloud-fog", I18n.t("Fog at the start"), fog_sub, fog_right)
	var pins := scene_items_of("notes")
	var pin_sub := I18n.t("only for you")
	if not pins.is_empty():
		pin_sub = "“%s” · %s" % [str((pins[0]["item"] as Dictionary).get("title", "")), I18n.t("only for you")]
	var right: Array = []
	if not pins.is_empty():
		var pid := str((pins[0]["item"] as Dictionary).get("id", ""))
		right.append(UI.button(I18n.t("Show##map"), "", func() -> void: show_item("note", pid), "Flat", I18n.t("Show the note pin on the map")))
	right.append(UI.button(I18n.t("Edit"), "", func() -> void: ed.set_tool("note"), "Flat"))
	row(more, "map-pin", I18n.tf("Note pins (%d)", [pins.size()]), pin_sub, right, COL_NOTE)
