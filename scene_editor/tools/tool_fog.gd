extends "res://editor/tools/tool_fog.gd"
## Fog at the start (F) — what the players see of the map when the scene starts: the scene's OWN initial fog
## (prep_fog[.<level>].png in the scene folder, written by the editor's save path — never the map's fog). The map
## editor's fog tool (brush / rectangle / polygon, reveal / hide, ⌥ inverts, [ ] brush size, undo by mask snapshots)
## plus whole areas: "Revealed at the start" per area stamps the area into the fog and sets its `revealed` start state
## (map rooms: a state field; the scene's own areas: theirs), and the whole map at once. The GM veil shows while the
## tool is active (MapEditorView._apply_fog_visibility).
##
## Public (tests / the area tool): reveal_area(id, on), reveal_all(), hide_all(), brush_stroke / rect_op / polygon_op
## (inherited), area_revealed(id) -> bool.

var kit: SeTool


func _init_tool() -> void:
	kit = SeTool.new()
	kit.ed = ed
	kit.view = view
	kit.id = id


func se() -> SceneEditorView:
	return ed as SceneEditorView


func panel_info() -> String:
	return I18n.t("What the players see of the map when the scene starts.")


func panel_follows_doc() -> bool:
	return true


func chip() -> Dictionary:
	var verb := I18n.t("reveal") if reveal else I18n.t("hide##fog")
	var how := ""
	match shape:
		"rect":
			how = I18n.tf("Drag a rectangle: %s", [verb])
		"polygon":
			how = I18n.tf("Click corners, Enter: %s", [verb])
		_:
			how = I18n.tf("Paint: %s · [ ] size", [verb])
	return {"title": I18n.t("Fog at the start"), "text": how + " · " + I18n.t("the dark veil = hidden from the players"), "color": AppTheme.ACCENT}


func hint() -> String:
	var fog: Dictionary = doc()["fog"]
	if not bool(fog.get("enabled", true)):
		return I18n.t("Fog is switched off in this scene – switch it on in the settings below")
	match shape:
		"rect":
			return I18n.t("Fog at the start – drag a rectangle · ⌥ inverts · saved as the start fog of this scene · Esc: done")
		"polygon":
			return I18n.t("Fog at the start – click corners, Enter / double click closes · ⌥ inverts · Esc: discard")
	return I18n.t("Fog at the start – paint with the brush · [ ] size · ⌥ inverts · saved as the start fog of this scene · Esc: done")

# ================================================================ areas

## Is the area revealed at the start (its `revealed` state)?
func area_revealed(area_id: String) -> bool:
	return bool(ed.find("region", area_id).get("revealed", false))


## Reveal (on) or hide an area at the start: its `revealed` start state AND the fog over it (the scene's start fog) —
## ONE undo step (the area tool asks this too): undo puts the fog back as it was before, redo stamps the area again.
func reveal_area(area_id: String, on: bool) -> void:
	var r := ed.find("region", area_id)
	if r.is_empty():
		return
	var poly := SceneFlow.polygon_of(r)
	var fog_snap: Dictionary = view.fog.snapshot() if poly.size() >= 3 and view.fog != null else {}
	var shot := EdFogShot.take(fog_snap.get("img"))   # the history keeps the mask as PNG, not as raw picture
	fog_snap.erase("img")
	var action := I18n.t("Reveal area") if on else I18n.t("Hide area")
	var v0 := ed.hist.ur.get_version()
	var flag := false
	if bool(r.get("revealed", false)) != on:
		flag = se().set_item_state("region", area_id, "revealed", on)
	if poly.size() < 3:
		return
	_stamp(poly, on)
	var redo_fn := func() -> void: _stamp(poly, on)
	var undo_fn := func() -> void: _put_back(fog_snap, shot)
	var bytes := shot.weight() if shot != null else 0
	if flag and not ed.hist.is_open() and ed.hist.ur.get_version() != v0:
		# the fog joins the step of the start state just made
		ed.hist.join_custom(ed.hist.ur.get_current_action_name(), v0, redo_fn, undo_fn, true, bytes)
	else:
		ed.hist.add_custom(action, redo_fn, undo_fn, true, bytes)
	redraw()


## Stamp an area into the start fog (reveal / hide) and mark the fog unsaved.
func _stamp(poly: PackedVector2Array, on: bool) -> void:
	if on:
		view.fog_reveal_polygon(poly)
	else:
		view.fog_hide_polygon(poly)
	_fog_touched()


func _put_back(snap: Dictionary, shot: EdFogShot = null) -> void:
	if not snap.is_empty():
		var s := snap.duplicate()
		if shot != null:
			s["img"] = shot.image()
		view.fog.restore(s)
	_fog_touched()


## The fog changed outside a brush operation: unsaved; this tool's undo "before" image is taken again.
func _fog_touched() -> void:
	ed.mark_fog_dirty()
	_state = null
	if ed.tool == self:
		_capture_state.call_deferred()


## The whole map revealed / hidden at the start: the fog mask + every area's `revealed` start state (one undoable
## step for the areas; MapView's own reveal_all / reset flip the flags without history, so they are put back first).
func reveal_all() -> void:
	_all(true)


func hide_all() -> void:
	_all(false)


func _all(on: bool) -> void:
	var before := {}
	for r: Variant in ed.arr("region"):
		if r is Dictionary:
			before[str((r as Dictionary).get("id", ""))] = bool((r as Dictionary).get("revealed", false))
	if on:
		view.fog_reveal_all()
	else:
		view.fog_reset()
	var entries: Array = []
	for r: Variant in ed.arr("region"):
		if r is Dictionary:
			var rid := str((r as Dictionary).get("id", ""))
			(r as Dictionary)["revealed"] = before.get(rid, false)
			if bool(before.get(rid, false)) != on:
				entries.append({"kind": "region", "id": rid})
	if not entries.is_empty():
		ed.edit(I18n.t("Reveal all") if on else I18n.t("Reset fog"), entries, func(d: Dictionary) -> void: d["revealed"] = on)
	_committed(I18n.t("Reveal all") if on else I18n.t("Reset fog"))
	redraw()

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	# ---- paint
	var p := kit.section(box, I18n.t("Paint"))
	p.name = "Paint"
	p.add_child(kit.segmented([[I18n.t("Brush"), "brush"], [I18n.t("Rectangle"), "rect"], [I18n.t("Polygon"), "polygon"]], shape, func(v: Variant) -> void:
		shape = str(v)
		_pts = PackedVector2Array()
		_down = false
		ed.refresh_hint()
		redraw(), "Shape"))
	p.add_child(kit.segmented([[I18n.t("Reveal"), true], [I18n.t("Hide##fog"), false]], reveal, func(v: Variant) -> void:
		reveal = bool(v)
		ed.refresh_hint()
		redraw(), "RevealMode"))
	_form = EdForm.new()
	_form.getter = func(path: String) -> Variant: return get(path)
	_form.setter = func(path: String, v: Variant) -> void:
		set(path, v)
		redraw()
	_form.slider(I18n.t("Brush size"), "brush", 0.25, 30.0, 0.25)
	p.add_child(_form)
	kit.note(p, I18n.t("⌥ inverts while you paint. [ ] changes the brush size."))
	# ---- areas
	var areas := kit.items_of("regions").filter(func(e: Dictionary) -> bool: return str(e["level"]) == MapLevels.active_id(doc()))
	var a := kit.section(box, I18n.t("Areas"), str(areas.size()))
	a.name = "Areas"
	if areas.is_empty():
		kit.note(a, I18n.t("No areas on this level yet – draw them with the area tool (R)."))
	for e in areas:
		var r: Dictionary = e["item"]
		var rid := str(r.get("id", ""))
		var on := bool(r.get("revealed", false))
		var t := UI.check(I18n.t("Revealed"), on, func(v: bool) -> void: reveal_area(rid, v))
		t.name = "RevealArea_" + rid
		t.tooltip_text = I18n.t("Revealed at the start: the players see this area from the beginning")
		var fixed := se().is_map_item("region", rid)
		kit.row(a, "pentagon", str(r.get("name", "")), I18n.t("room of the map") if fixed else I18n.t("this scene"), [t], SeFlowCanvas.area_color(r))
	kit.note(a, I18n.t("Reveal a whole area at once – for rooms the players already know."))
	# ---- whole map
	var all := kit.section(box, I18n.t("Whole map"))
	all.name = "All"
	var ra := UI.button(I18n.t("Reveal all"), "eye", reveal_all)
	ra.name = "RevealAll"
	var ha := UI.button(I18n.t("Hide all"), "eye-off", func() -> void:
		UI.confirm(ed, I18n.t("Reset fog"), I18n.t("Hide the whole map again at the start of this scene? Revealed areas are hidden, too."), hide_all, I18n.t("Hide##fog")))
	ha.name = "HideAll"
	all.add_child(UI.flow([ra, ha], 6))
	# ---- fog settings of the scene (shared fog settings)
	var sf := EdForm.new()
	sf.getter = func(path: String) -> Variant: return EdForm.get_value(doc()["fog"], path)
	sf.setter = func(path: String, value: Variant) -> void:
		ed.edit_section(I18n.t("Change fog"), "fog", func() -> void: EdForm.set_value(doc()["fog"], path, value), "fog:" + path)
		ed.refresh_hint()
	sf.check(I18n.t("Fog of war enabled"), "enabled")
	sf.option(I18n.t("Mode"), "mode", [[I18n.t("Both (vision + manual)"), "both"], [I18n.t("Token vision only"), "vision"], [I18n.t("Manual only (for minis)"), "manual"]])
	var fs := kit.section(box, I18n.t("Fog in this scene"))
	fs.name = "FogSettings"
	fs.add_child(sf)
	SeTool.narrow_options(sf)   # "Both (vision + manual)" never widens the panel
	kit.note(box, I18n.t("What is revealed here is the start fog of THIS scene (saved in the scene). The map's own fog and other scenes stay as they are. Play shows it at the scene's first start."))
