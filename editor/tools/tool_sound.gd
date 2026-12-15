extends EdTool
## Sound (S): positional ambient sounds from Library sound items. Click places, drag sets the
## radius; "Vorhören" makes the mouse the listener so falloff and wall muffling can be judged.

var template: Dictionary = {}
var preview := false
var _placing := ""
var _moving := false
var _center := Vector2.ZERO
var _radius := 0.0
var _form: EdForm
var _head: Label


func _init_tool() -> void:
	template = Model.sound()
	template.erase("id")
	template.erase("pos")


func hint() -> String:
	if str(template.get("asset_id", "")).is_empty() and ed.single("sound").is_empty():
		return I18n.t("Choose a sound first (options or Assets tab) – then click to place it, drag to set the radius")
	return I18n.t("Click to place the sound, drag to set its radius · click a sound to select / move it") + (I18n.t("  ·  Preview: the mouse is the listener") if preview else "")


func activate() -> void:
	_apply_preview()


func deactivate() -> void:
	cancel()
	view.clear_listener()
	view.audio_active = false


func _apply_preview() -> void:
	view.audio_active = preview
	if preview:
		view.set_listener(ed.mouse_map)
	else:
		view.clear_listener()


func _make(p: Vector2) -> Dictionary:
	var s := Model.sound()
	for k: String in template:
		s[k] = template[k]
	s["pos"] = Store.arr(p)
	if str(s.get("name", "")).is_empty():
		s["name"] = MapAssets.item_name(str(s.get("asset_id", "")))
	return s


func accept_asset(item: Dictionary) -> bool:
	if str(item.get("kind", "")) != "sound":
		return false
	template["asset_id"] = str(item.get("id", ""))
	template["name"] = ""
	if _form != null and is_instance_valid(_form):
		_form.refresh()
	return true


func place_at(p: Vector2) -> String:
	var s := _make(p)
	ed.add_items(I18n.t("Place sound"), [{"kind": "sound", "item": s}])
	return str(s["id"])


func on_press(p: Vector2, m: Dictionary) -> void:
	var hit := view.pick_first(p, ["sound"])
	if not hit.is_empty():
		ed.select([hit])
		_moving = ed.begin_move(p)
		return
	if str(template.get("asset_id", "")).is_empty():
		var at := ed.snap(p, m)
		AssetPicker.pick(ed, {"kind": "sound"}, func(item: Dictionary) -> void:
			if accept_asset(item):
				place_at(at)
				ed.refresh_hint(), I18n.t("Choose a sound"))
		return
	_center = ed.snap(p, m)
	var s := _make(_center)
	ed.hist.begin(I18n.t("Place sound"))
	ed.add_items(I18n.t("Place sound"), [{"kind": "sound", "item": s}])
	_placing = str(s["id"])
	_radius = 0.0


func on_move(p: Vector2, m: Dictionary) -> void:
	if preview:
		view.set_listener(p)
	if _moving:
		ed.update_move(p, m)
		return
	if _placing.is_empty():
		return
	var s := ed.find("sound", _placing)
	var r := MapGeo.ground_dist(_center, p, view.get_grid()) / cell()   # iso-fix: a floor radius
	if s.is_empty() or r < 0.4:
		return
	if ed.snap_on and not mod(m, "shift"):
		r = maxf(0.5, snappedf(r, 0.5))
	if is_equal_approx(r, _radius):
		return
	_radius = r
	s["radius"] = r
	view.update_item("sound", _placing)
	if _form != null and is_instance_valid(_form):
		_form.refresh()
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _moving:
		_moving = false
		ed.end_move(true)
	elif not _placing.is_empty():
		_placing = ""
		ed.hist.commit()


func cancel() -> bool:
	if _moving:
		_moving = false
		ed.end_move(false)
		return true
	if not _placing.is_empty():
		_placing = ""
		ed.hist.rollback()
		ed._sanitize_selection()
		ed._selection_updated()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	if not _placing.is_empty() and _radius > 0.0:
		# iso-fix: the radius is a floor circle (a 2:1 ellipse on iso)
		var ring := MapGeo.ground_circle(_center, _radius * cell(), view.get_grid(), 96)
		ring.append(ring[0])
		ci.draw_polyline(ring, Color(AppTheme.INFO, 0.9), 1.5 * px(), true)
		draw_label(ci, ring[0], I18n.t("%s cells") % EdOps.num(_radius, 0.1))
	if preview:
		ci.draw_arc(ed.mouse_map, 7.0 * px(), 0.0, TAU, 24, AppTheme.SUCCESS, 2.0 * px(), true)


func on_selection_changed() -> void:
	_refresh()


func on_doc_changed() -> void:
	_refresh()


func _refresh() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()
		_head.text = (I18n.t("Selected sound") if not ed.single("sound").is_empty() else I18n.t("New sound")).to_upper()


func build_options(box: VBoxContainer) -> void:
	box.add_child(UI.toggle(I18n.t("Preview (mouse = listener)"), preview, func(on: bool) -> void:
		preview = on
		_apply_preview()
		ed.refresh_hint()
		redraw()))
	opt_note(box, I18n.t("While previewing, all sounds of the map play as a token at the mouse position would hear them – including muffling by walls."))
	_form = bound_form("sound", template, I18n.t("Change sound"), func(_p: String) -> void: ed.refresh_hint())
	_head = _form.title(I18n.t("New sound"))
	EdForms.sound(_form)
	box.add_child(_form)
	_refresh()
