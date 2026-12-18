extends SeTool
## Start points (P) — where the party stands at the scene's first start (★1 … ★n, scene.start_points; party_order says
## which player character stands on which star, the rest of the party follows in its order).
## On the map: a click on free ground adds ★n+1, dragging a star moves it, a right click or Del on a hovered star
## removes it; the stars show who stands there (party preview). Panel: the list (show, up / down, remove) and the party
## order (up / down = swap stars).

var _drag := -1
var _drag_pos := Vector2.ZERO
var _moved := false
var _hot := -1
var _cur := Vector2.INF


func panel_info() -> String:
	return I18n.t("Where the party stands at the scene's first start.")


func hint() -> String:
	return I18n.t("Start points – click: add a star · drag: move · right click / Del: remove · Esc: done")


func chip() -> Dictionary:
	var n := ops().start_points().size()
	return {"title": I18n.t("Start points"), "color": COL_PC,
		"text": I18n.tf("Click: place ★%d · drag a star: move it · right click: remove", [n + 1])}


func ops() -> SeFigureOps:
	return se().figures


## The star being dragged (not drawn by the view while it moves), -1 = none.
func dragged_start() -> int:
	return _drag if _moved else -1


## The hovered star (drawn with a ring), -1 = none.
func hot_start() -> int:
	return _drag if _drag >= 0 else _hot


func _hit(p: Vector2) -> int:
	return SceneFigures.start_point_at(rec(), p, cell() * SceneFigures.STAR_GRAB, MapLevels.active_id(doc()), ops().first_level())


func _snap(p: Vector2, m: Dictionary) -> Vector2:
	if not ed.snap_on or mod(m, "alt") or (_drag >= 0 and mod(m, "shift")):   # ⇧ while dragging: no snapping
		return p
	return view.snap_center(p, 1.0)


func on_press(p: Vector2, m: Dictionary) -> void:
	var i := _hit(p)
	if i >= 0:
		_drag = i
		_drag_pos = Store.v2((ops().start_points()[i] as Dictionary).get("pos", [0, 0]))
		_moved = false
		return
	_hot = ops().add_start(_snap(p, m))
	ed.refresh_hint()


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = p
	if _drag >= 0:
		var q := _snap(p, m)
		if q.distance_to(_drag_pos) > 0.5:
			_moved = true
		_drag_pos = q
	else:
		_hot = _hit(p)
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _drag < 0:
		return
	var i := _drag
	_drag = -1
	if _moved:
		ops().move_start(i, _drag_pos)
	_moved = false
	_hot = i
	redraw()


func on_right_click(p: Vector2, _m: Dictionary) -> bool:
	var i := _hit(p)
	if i < 0:
		return false
	ops().remove_start(i)
	_hot = -1
	return true


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if (e.keycode == KEY_DELETE or e.keycode == KEY_BACKSPACE) and not mod(m, "cmd") and _hot >= 0 and _drag < 0:
		ops().remove_start(_hot)
		_hot = -1
		return true
	return false


func cancel() -> bool:
	if _drag >= 0:
		_drag = -1
		_moved = false
		redraw()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	var k := view.get_px_size() * UI.scale
	var party := SceneFigures.party(ops().campaign_id(), rec().get("party_order", []) if rec().get("party_order") is Array else [])
	if _drag >= 0 and _moved:
		var who := str((party[_drag] as Dictionary).get("name", "")) if _drag < party.size() else ""
		SeFigureCanvas.draw_star(ci, _drag_pos, cell(), k, _drag + 1, true, who)
		return
	if _cur != Vector2.INF and _hot < 0 and not view.is_player_preview():
		# where the next star would go (faint)
		var n := ops().start_points().size()
		var at := view.snap_center(_cur, 1.0) if ed.snap_on else _cur
		ci.draw_arc(at, cell() * SeFigureCanvas.STAR_R, 0.0, TAU, 32, Color(COL_PC, 0.6), 1.6 * px(), true)
		draw_label(ci, at, "★%d" % (n + 1), Color(COL_PC, 1.0).lightened(0.3))


func build_options(box: VBoxContainer) -> void:
	var sp: Array = ops().start_points()
	var party := SceneFigures.party(ops().campaign_id(), rec().get("party_order", []) if rec().get("party_order") is Array else [])
	var s := section(box, I18n.t("Start points"), str(sp.size()))
	s.name = "StartPoints"
	if sp.is_empty():
		note(s, I18n.t("No start points yet: click on the map to place ★1. Without start points the party stands at the party marker at the first start."))
	for i in sp.size():
		if not (sp[i] is Dictionary):
			continue
		var info := SePropsPc.start_point_info(se(), i)
		var c: Vector2i = info.get("cell", Vector2i.ZERO)
		var sub := I18n.tf("Cell %d · %d", [c.x, c.y])
		if not str(info.get("level_name", "")).is_empty():
			sub += " · " + str(info["level_name"])
		var who := str((party[i] as Dictionary).get("name", "")) if i < party.size() else I18n.t("free")
		var p := Store.v2((sp[i] as Dictionary).get("pos", [0, 0]))
		var lv := str((sp[i] as Dictionary).get("level", ""))
		var idx := i
		var show := UI.button(I18n.t("Show##map"), "", func() -> void:
			if not lv.is_empty() and lv != MapLevels.active_id(doc()) and ed.levels != null:
				ed.levels.switch_level(lv)
			view.center_on(p), "Flat")
		var up := UI.icon_button("chevron-up", I18n.t("Earlier"), func() -> void: ops().move_start_index(idx, -1), 14)
		up.disabled = i == 0
		var down := UI.icon_button("chevron-down", I18n.t("Later"), func() -> void: ops().move_start_index(idx, 1), 14)
		down.disabled = i == sp.size() - 1
		var rm := UI.icon_button("x", I18n.t("Remove start point"), func() -> void: ops().remove_start(idx), 14)
		rm.name = "RemoveStart_%d" % (i + 1)
		var r := row(s, "star", "★%d  %s" % [i + 1, who], sub, [show, up, down, rm], COL_PC)
		r.name = "Star_%d" % (i + 1)
	var party_box := section(box, I18n.t("Party##scene"), str(party.size()))
	party_box.name = "Party"
	if party.is_empty():
		note(party_box, I18n.t("The campaign has no active characters yet (campaign → party)."))
	else:
		note(party_box, I18n.t("Which character stands on which star – the order here is the order of the stars."))
	for j in party.size():
		var ch: Dictionary = party[j]
		var cid := str(ch.get("id", ""))
		var star := ("★%d" % (j + 1)) if j < sp.size() else I18n.t("no star – stands next to the others")
		var up2 := UI.icon_button("chevron-up", I18n.t("Earlier"), func() -> void: ops().move_party(cid, -1), 14)
		up2.disabled = j == 0
		var down2 := UI.icon_button("chevron-down", I18n.t("Later"), func() -> void: ops().move_party(cid, 1), 14)
		down2.disabled = j == party.size() - 1
		var r2 := row(party_box, "person-standing", str(ch.get("name", "")), star, [up2, down2], COL_PC)
		r2.name = "PartyRow_" + cid
	note(box, I18n.t("At the scene's first start in play the party lines up on the stars. Later starts keep where everyone stood."))
