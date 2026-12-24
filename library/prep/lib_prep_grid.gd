class_name LibPrepGrid
extends LibPrepStep
## Step 1 of "Prepare map": the grid of the picture, with the app's alignment tool (MapFitSession + MapFitHost, the same
## as LibAlignDialog). Its bar has no Back / Next / Done of its own here: the window's footer drives the session.
## The session lives while the step is shown. Leaving takes a CHANGED grid over as one undo step; an untouched one never
## becomes an alignment record. ⌘Z inside the session goes back gesture by gesture, then the shared history goes on.

var session: MapFitSession
var host: MapFitHost
var _before: Dictionary = {}


func label() -> String:
	return "Grid"


func has_panel() -> bool:
	return false


func enter() -> void:
	dlg.show_walls(false)
	dlg.show_zones(0.0)
	_start()


func _start() -> void:
	_before = dlg.grid_state()
	session = MapFitSession.new()
	if not session.begin({"kind": "image", "id": LibPrepareDialog.PICTURE}, dlg.img, dlg.natural, dlg.view.get_grid(),
			{"view_rect": dlg.view.get_view_rect(), "px": dlg.view.get_px_size()}):
		session = null
		return
	var skip := UI.button(I18n.t("No grid"), "skip-forward", skip_grid, "Flat", I18n.t("For pictures without a grid: go on, the grid stays as it was"))
	skip.name = "SkipGrid"
	skip.focus_mode = Control.FOCUS_NONE
	host = MapFitHost.open(dlg.view, session, dlg.canvas, {"on_grid_type": _on_grid_type, "embedded": true, "extra": skip})
	session.changed.connect(dlg.refresh)
	session.pose_changed.connect(_on_pose)
	# the record keeps 90° steps only (as in LibAlignDialog)
	session.two_free = false
	var free := host.bar.check_box("free")
	free.set_pressed_no_signal(false)
	free.disabled = true
	free.tooltip_text = I18n.t(LibAlignDialog.FREE_ROTATION_WHY)
	host.bar.resized.connect(dlg.refit)
	dlg.refit.call_deferred()


func _on_pose(_pose: Dictionary) -> void:
	dlg.refresh()


func _on_grid_type(t: String) -> void:
	if not MapFit.GRID_TYPES.has(t):
		return
	dlg.doc["grid"]["type"] = t
	dlg.view.update_grid()
	if session != null:
		session.set_grid(dlg.view.get_grid())
	dlg.refresh()


func dirty() -> bool:
	return session != null and (bool(session.result()["changed"]) or str(dlg.doc["grid"]["type"]) != str(_before["type"]))


## Ends the session without taking anything over (its pose stays in the document).
func _stop() -> void:
	if session == null:
		return
	if session.changed.is_connected(dlg.refresh):
		session.changed.disconnect(dlg.refresh)
	if session.pose_changed.is_connected(_on_pose):
		session.pose_changed.disconnect(_on_pose)
	if is_instance_valid(host):
		if host.bar != null and host.bar.resized.is_connected(dlg.refit):
			host.bar.resized.disconnect(dlg.refit)
		host.stop()
	MapLoupe.remember_zoom(session.loupe_zoom)
	session = null
	host = null


func leave() -> void:
	if session == null:
		return
	cancel_gesture()
	var changed := dirty()
	var rec_t: Dictionary = session.result()["record"]
	_stop()
	if not changed:
		return
	if rec_t.is_empty():
		App.toast(I18n.t(MapFit.WHY_ROTATED), "warning")
		dlg.set_grid_state(_before)
		return
	var after := dlg.grid_state()
	after["record"] = dlg.to_original_record(rec_t)
	dlg.set_grid_state(after)
	var before := _before
	dlg.commit("Align grid", _replay.bind(after), _replay.bind(before))


## Undo / redo while this step is shown: the session starts again on the grid that came back.
func _replay(state: Dictionary) -> void:
	_stop()
	dlg.set_grid_state(state)
	_start()


func skip_grid() -> void:
	if session != null:
		cancel_gesture()
		_stop()
		dlg.set_grid_state(_before)
	dlg.go_to(1)


func can_undo() -> bool:
	return session != null and not session._hist.is_empty()


func undo() -> bool:
	return session != null and session.step_back()


func can_back() -> bool:
	return session != null and session.can_back()


func back() -> bool:
	return session != null and session.back()


func next() -> bool:
	return session != null and session.next()


func cancel_gesture() -> bool:
	if session == null or (session.dragging == "" and not session.two_mode):
		return false
	var e := InputEventKey.new()
	e.keycode = KEY_ESCAPE
	e.pressed = true
	return session.key(e)


func key(e: InputEventKey) -> bool:
	return host != null and host.handle_key(e)


func filled() -> bool:
	if session != null and dirty():
		return true
	return not dlg.align_record().is_empty() or MapFit.has_align(Library.get_item(dlg.item_id))


func covered_top() -> float:
	if host == null or host.bar == null:
		return 0.0
	return (host.bar.offset_top + host.bar.size.y) / UI.scale if host.bar.size.y > 0.0 else 150.0


func hint() -> String:
	return I18n.t("Put the grid on the lines of the picture. Pictures without a grid can skip this step.")
