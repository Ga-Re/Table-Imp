extends "res://editor/tools/tool_region.gd"
## Area (R) — the scene's areas (regions, preview SeAblauf "Bereiche"): drawn as rectangle, polygon or circle (Tab
## switches; "Edit" moves an area and drags its corners), each with a name, a colour and "revealed at the start"; the
## map's rooms (areas of the room / building tools) are listed too — a scene only changes whether they are revealed.
## Triggers react when figures enter an area; after drawing one, the panel asks whether it gets a trigger ("Area
## entered" → the flow). Players never see areas. Built on the map editor's region tool (drawing, corners, moving).
##
## Public (tests): create_region(points, name) -> id (inherited, scene colours / names), rename(id, name),
## set_color(id, color), set_revealed(id, on) (start state + the scene's start fog, see the fog tool), delete_area(id),
## asked (the new area waiting for "give it a trigger?"), add_trigger(id) / dismiss_ask(), set_mode("rect" | "polygon" |
## "circle" | "edit").

var kit: SeTool
## Colour of the next area ("#rrggbb").
var color := "#3bb3a4"
## The area just drawn: the panel asks whether it gets a trigger ("" = no question).
var asked := ""


func _init_tool() -> void:
	mode = "polygon"
	kit = SeTool.new()
	kit.ed = ed
	kit.view = view
	kit.id = id


func se() -> SceneEditorView:
	return ed as SceneEditorView


func panel_info() -> String:
	return I18n.t("Areas are invisible to the players. Triggers react when figures enter them.")


func panel_follows_selection() -> bool:
	return true


## Document edits (rename, colour, revealed …): the panel is rebuilt unless a field in it has the focus.
func refresh_panel() -> void:
	se().rebuild_options.call_deferred()


func chip() -> Dictionary:
	var shape := {"rect": I18n.t("Rectangle"), "polygon": I18n.t("Polygon"), "circle": I18n.t("Circle"), "edit": I18n.t("Edit")}
	var text := ""
	match mode:
		"rect":
			text = I18n.t("Drag a rectangle · Esc: cancel")
		"circle":
			text = I18n.t("Drag from the centre · Esc: cancel")
		"edit":
			text = I18n.t("Click an area · drag corners: change its shape")
		_:
			text = I18n.t("Click: set a corner · double click: close · Esc: cancel")
	return {"title": I18n.tf("Draw an area (%s)", [str(shape.get(mode, ""))]), "text": text, "color": SeTool.COL_AREA}


func hint() -> String:
	match mode:
		"rect":
			return I18n.t("Area – drag a rectangle · ⇧ without snapping · Tab: next shape · Esc: cancel")
		"circle":
			return I18n.t("Area – drag a circle from its centre · ⇧ without snapping · Tab: next shape · Esc: cancel")
		"edit":
			return I18n.t("Area – click selects · drag moves · drag corners · ⌥ click a corner deletes it · Tab: next shape")
	if _pts.is_empty():
		return I18n.t("Area – click the first corner · Tab: next shape · Esc: cancel")
	return I18n.t("Area – click: next corner · Enter / double click / the first corner: close · ⌫ last corner · Esc: discard")

# ================================================================ operations

## A new area from an outline (the scene's own, in the colour of the tool). Returns its id ("" = too small).
func create_region(points: PackedVector2Array, region_name: String = "") -> String:
	var p := EdOps.dedupe(points, true)
	if p.size() < 3 or absf(MapGeo.polygon_area(p)) < 4.0:
		return ""
	var r := EdOps.make_region(p, region_name if not region_name.is_empty() else EdOps.next_name(ed.arr("region"), I18n.t("Area")))
	r["color"] = color
	ed.add_items(I18n.t("Draw an area"), [{"kind": "region", "item": r}])
	asked = str(r["id"])
	se().rebuild_options.call_deferred()
	return asked


func rename(region_id: String, new_name: String) -> void:
	ed.edit(I18n.t("Rename area"), [{"kind": "region", "id": region_id}], func(d: Dictionary) -> void: d["name"] = new_name, "area:name:" + region_id)


func set_color(region_id: String, col: String) -> void:
	ed.edit(I18n.t("Area colour"), [{"kind": "region", "id": region_id}], func(d: Dictionary) -> void: d["color"] = col, "area:color:" + region_id)


## Revealed at the start: the area's start state AND the scene's start fog over it (the fog tool does both).
func set_revealed(region_id: String, on: bool) -> void:
	var fog := ed.get_tool("fog")
	if fog != null and fog.has_method("reveal_area"):
		fog.call("reveal_area", region_id, on)
	else:
		se().set_item_state("region", region_id, "revealed", on)


func delete_area(region_id: String) -> void:
	if se().is_map_item("region", region_id):
		App.toast(I18n.t("This area is a room of the map – it stays. Only “revealed at the start” can change here."), "info")
		return
	ed.remove_items(I18n.t("Delete area"), [{"kind": "region", "id": region_id}])
	if asked == region_id:
		asked = ""


## "Yes, a trigger": a new "Area entered" trigger in the flow (opened there).
func add_trigger(region_id: String) -> String:
	asked = ""
	ed.set_tool("flow")
	var flow := ed.get_tool("flow")
	return str(flow.call("add_for_area", region_id)) if flow != null else ""


func dismiss_ask() -> void:
	asked = ""
	se().rebuild_options()


# ================================================================ input (circle on top of the region tool)

func on_press(p: Vector2, m: Dictionary) -> void:
	if mode == "circle":
		_a = ed.snap(p, m)
		_cur = _a
		_dragging = true
		return
	super.on_press(p, m)


## Edit mode: a room of the map can be selected (to reveal it) but never reshaped or moved here.
func _press_edit(p: Vector2, m: Dictionary) -> void:
	var cur := ed.single("region")
	var hit := _region_at(p)
	if (not cur.is_empty() and se().is_map_item("region", str(cur["id"]))) or (cur.is_empty() and not hit.is_empty() and se().is_map_item("region", hit)):
		if hit.is_empty():
			ed.clear_selection()
		else:
			ed.select([{"kind": "region", "id": hit}])
		return
	super._press_edit(p, m)


func on_move(p: Vector2, m: Dictionary) -> void:
	if mode == "circle":
		_cur = ed.snap(p, m)
		redraw()
		return
	super.on_move(p, m)


func on_release(p: Vector2, m: Dictionary) -> void:
	if mode == "circle":
		if _dragging:
			_dragging = false
			var r := _a.distance_to(_cur)
			if r >= cell() * 0.4:
				create_region(MapGeo.circle_polygon(_a, r, 24))
		return
	super.on_release(p, m)


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if e.keycode == KEY_TAB:
		set_mode({"polygon": "rect", "rect": "circle", "circle": "edit", "edit": "polygon"}.get(mode, "polygon"))
		return true
	return super.on_key(e, m)


func draw(ci: MapDrawNode) -> void:
	# every area in its colour (the selected one strong), lightning badges of areas with triggers
	var trig: Array = se().record().get("triggers", [])
	for r: Variant in ed.arr("region"):
		if r is Dictionary:
			SeFlowCanvas.draw_area(self, ci, r, ed.is_selected("region", str((r as Dictionary).get("id", ""))) or str((r as Dictionary).get("id", "")) == asked)
	SeFlowCanvas.draw_badges(self, ci, trig)
	if mode == "circle":
		var col := Store.color(color, SeTool.COL_AREA)
		if _dragging:
			var rad := _a.distance_to(_cur)
			var poly := MapGeo.circle_polygon(_a, rad, 48)
			fill_poly(ci, poly, Color(col, 0.15))
			poly.append(poly[0])
			ci.draw_polyline(poly, col, 2.0 * px(), true)
			draw_label(ci, _cur, I18n.tf("%s cells", [EdOps.num(rad / maxf(1.0, cell()), 0.5)]))
		else:
			draw_handle(ci, _cur, col, 3.5)
		return
	if mode == "edit" and se().is_map_item("region", str(ed.single("region").get("id", ""))):
		return   # a room of the map: no corner handles
	super.draw(ci)

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	# ---- draw
	var d := kit.section(box, I18n.t("Draw"))
	d.name = "Draw"
	d.add_child(kit.segmented([[I18n.t("Rectangle"), "rect"], [I18n.t("Polygon"), "polygon"], [I18n.t("Circle"), "circle"], [I18n.t("Edit"), "edit"]], mode,
		func(v: Variant) -> void: set_mode(str(v)), "Shape"))
	var cb := UI.color_button(color, func(c: String) -> void: color = c)
	cb.name = "NewColor"
	d.add_child(UI.form_row(I18n.t("Colour of new areas"), cb, 150.0))
	kit.note(d, I18n.t("Rectangle, polygon or circle – afterwards Table Imp asks whether the area gets a trigger."))
	# ---- the question after drawing
	var new_r := ed.find("region", asked) if not asked.is_empty() else {}
	if not new_r.is_empty():
		var q := kit.card(box, "AskTrigger")
		kit.row(q, "zap", I18n.tf("New area “%s”", [str(new_r.get("name", ""))]), I18n.t("Should something happen when a figure enters it?"), [], SeTool.COL_TRIGGER)
		var yes := UI.button(I18n.t("+ Trigger “Area entered”"), "zap", func() -> void: add_trigger(asked), "Primary")
		yes.name = "AskYes"
		var later := UI.button(I18n.t("Later"), "", dismiss_ask, "Flat")
		later.name = "AskLater"
		q.add_child(UI.flow([yes, later], 6))
	# ---- the selected area
	var cur := ed.single("region")
	if not cur.is_empty():
		_selected_card(box, cur)
	# ---- list
	var areas := kit.items_of("regions").filter(func(e: Dictionary) -> bool: return str(e["level"]) == MapLevels.active_id(doc()))
	var trig: Array = se().record().get("triggers", [])
	var s := kit.section(box, I18n.t("Areas"), str(areas.size()))
	s.name = "Areas"
	if areas.is_empty():
		kit.note(s, I18n.t("No areas yet."))
	for e in areas:
		var r: Dictionary = e["item"]
		var rid := str(r.get("id", ""))
		var fixed := se().is_map_item("region", rid)
		var n := SceneFlow.triggers_of_area(trig, rid).size()
		var sub := I18n.t("room of the map") if fixed else I18n.t("this scene")
		if n > 0:
			sub += " · " + (I18n.tf("%d triggers", [n]) if n != 1 else I18n.t("1 trigger"))
		if bool(r.get("revealed", false)):
			sub += " · " + I18n.t("revealed at the start")
		var eye := UI.icon_button("eye" if bool(r.get("revealed", false)) else "eye-off",
			I18n.t("Revealed at the start – click: hide") if bool(r.get("revealed", false)) else I18n.t("Hidden at the start – click: reveal"),
			func() -> void: set_revealed(rid, not bool(ed.find("region", rid).get("revealed", false))), 15)
		eye.name = "Reveal_" + rid
		var sel_b := UI.icon_button("mouse-pointer-2", I18n.t("Select"), func() -> void: ed.select([{"kind": "region", "id": rid}]), 15)
		sel_b.name = "SelectArea_" + rid
		var show := UI.icon_button("crosshair", I18n.t("Show##map"), func() -> void: kit.show_item("region", rid), 15)
		var rr := kit.row(s, "pentagon", str(r.get("name", "")), sub, [eye, sel_b, show], SeFlowCanvas.area_color(r))
		rr.name = "AreaRow_" + rid
	kit.note(box, I18n.t("“Revealed at the start” also lifts the start fog over the area. Players never see the areas themselves."))


## The selected area: name, colour, revealed at the start, note, its triggers (+ Trigger), delete. A room of the map:
## only revealed at the start.
func _selected_card(box: VBoxContainer, r: Dictionary) -> void:
	var rid := str(r.get("id", ""))
	var fixed := se().is_map_item("region", rid)
	var s := kit.section(box, I18n.t("Selected area"))
	s.name = "SelectedArea"
	if fixed:
		var badge := UI.panel(UI.margin(UI.hbox([UI.icon_rect("lock", 14, SeTool.COL_STATE), UI.label(I18n.t("Room of the map – only “revealed at the start” changes here"), "")], 6), 0, 10, 6), "Inset")
		(badge.get_child(0).get_child(0).get_child(1) as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		(badge.get_child(0).get_child(0).get_child(1) as Label).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.add_child(badge)
		kit.row(s, "pentagon", str(r.get("name", "")), "", [], SeFlowCanvas.area_color(r))
	else:
		var ne := UI.line_edit(I18n.t("Name"), str(r.get("name", "")), func(t: String) -> void: rename(rid, t))
		ne.name = "AreaName"
		s.add_child(UI.form_row(I18n.t("Name"), ne, 84.0))
		var cb := UI.color_button(str(r.get("color", "#3bb3a4")) if not str(r.get("color", "")).is_empty() else "#3bb3a4", func(c: String) -> void: set_color(rid, c))
		cb.name = "AreaColor"
		s.add_child(UI.form_row(I18n.t("Colour"), cb, 84.0))
	var rv := UI.check(I18n.t("Revealed at the start"), bool(r.get("revealed", false)), func(on: bool) -> void: set_revealed(rid, on))
	rv.name = "AreaRevealed"
	rv.tooltip_text = I18n.t("The fog over the area is lifted when the scene starts")
	s.add_child(rv)
	var trig := SceneFlow.triggers_of_area(se().record().get("triggers", []), rid)
	var tb := UI.flow([], 4)
	tb.name = "AreaTriggers"
	for t: Variant in trig:
		if t is Dictionary:
			var tid := str((t as Dictionary).get("id", ""))
			var b := UI.button(str((t as Dictionary).get("name", "")), "zap", func() -> void:
				ed.set_tool("flow")
				ed.get_tool("flow").call("pick_trigger", tid, true), "Chip")
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			tb.add_child(b)
	var add := UI.button(I18n.t("+ Trigger"), "zap", func() -> void: add_trigger(rid), "Flat", I18n.t("New trigger: a figure enters this area"))
	add.name = "AreaAddTrigger"
	tb.add_child(add)
	s.add_child(tb)
	if not fixed:
		var del := UI.button(I18n.t("Delete area"), "trash-2", func() -> void: delete_area(rid), "Danger")
		del.name = "DeleteArea"
		s.add_child(del)
