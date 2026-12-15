extends EdTool
## Licht (L): click places a light, dragging sets its radius. The options edit the selected
## light live (or the template for the next one); presets come from Library "light" items.
## Also hosts the environment controls (Tag / Dämmerung / Nacht / Dunkel, darkness, ambient).

var template: Dictionary = {}
var _placing := ""
var _moving := false
var _center := Vector2.ZERO
var _radius := 0.0
var _form: EdForm
var _env: EdForm
var _head: Label


func _init_tool() -> void:
	template = Model.light()
	template.erase("id")
	template.erase("pos")
	template["name"] = ""


func hint() -> String:
	if not _placing.is_empty():
		return I18n.t("Drag to set the radius · ⇧ without snapping · ESC cancels")
	return I18n.t("Click to place a light, drag to set its radius · click a light to select / move it · Del deletes")


func _make(p: Vector2) -> Dictionary:
	var l := Model.light()
	for k: String in template:
		var v: Variant = template[k]
		l[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	l["pos"] = Store.arr(p)
	return l


func place_at(p: Vector2) -> String:
	var l := _make(p)
	ed.add_items(I18n.t("Place light"), [{"kind": "light", "item": l}])
	return str(l["id"])


func accept_asset(item: Dictionary) -> bool:
	if str(item.get("kind", "")) != "light":
		return false
	apply_preset(str(item.get("id", "")))
	return true


## Copy a library light preset into the template (and the selected light).
func apply_preset(preset_id: String) -> void:
	var d := Library.load_doc(preset_id)
	if d.is_empty():
		return
	var keys := ["bright", "dim", "color", "intensity", "angle", "shadows", "anim"]
	var apply := func(t: Dictionary) -> void:
		for k: String in keys:
			if d.has(k):
				var v: Variant = d[k]
				t[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
		t["preset_id"] = preset_id
	apply.call(template)
	var cur := ed.single("light")
	if not cur.is_empty():
		ed.edit(I18n.t("Apply light preset"), [{"kind": "light", "id": str(cur["id"])}], apply)
	if _form != null and is_instance_valid(_form):
		_form.refresh()


func on_press(p: Vector2, m: Dictionary) -> void:
	var hit := view.pick_first(p, ["light"])
	if not hit.is_empty():
		ed.select([hit])
		_moving = ed.begin_move(p)
		return
	_center = ed.snap(p, m)
	var l := _make(_center)
	ed.hist.begin(I18n.t("Place light"))
	ed.add_items(I18n.t("Place light"), [{"kind": "light", "item": l}])
	_placing = str(l["id"])
	_radius = 0.0
	ed.refresh_hint()


func on_move(p: Vector2, m: Dictionary) -> void:
	if _moving:
		ed.update_move(p, m)
		return
	if _placing.is_empty():
		return
	var l := ed.find("light", _placing)
	var r := MapGeo.ground_dist(_center, p, view.get_grid()) / cell()   # iso-fix: a floor radius
	if l.is_empty() or r < 0.4:
		return
	if ed.snap_on and not mod(m, "shift"):
		r = maxf(0.5, snappedf(r, 0.5))
	if is_equal_approx(r, _radius):
		return
	_radius = r
	var ratio := clampf(Store.f(template.get("bright", 4.0)) / maxf(0.01, Store.f(template.get("dim", 8.0))), 0.0, 1.0)
	l["dim"] = r
	l["bright"] = snappedf(r * ratio, 0.25)
	view.update_item("light", _placing)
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
		ed.refresh_hint()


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
		ed.refresh_hint()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	if not _placing.is_empty() and _radius > 0.0:
		var l := ed.find("light", _placing)
		# iso-fix: the radius is a floor circle (a 2:1 ellipse on iso)
		var ring := MapGeo.ground_circle(_center, _radius * cell(), view.get_grid(), 96)
		ring.append(ring[0])
		ci.draw_polyline(ring, Color(Store.color(l.get("color", "#ffffff")), 0.9), 1.5 * px(), true)
		draw_label(ci, ring[0], I18n.t("%s cells") % EdOps.num(_radius, 0.1))


func on_selection_changed() -> void:
	_refresh()


func on_doc_changed() -> void:
	_refresh()


func _refresh() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()
		_head.text = (I18n.t("Selected light") if not ed.single("light").is_empty() else I18n.t("New light")).to_upper()
	if _env != null and is_instance_valid(_env):
		_env.refresh()


func build_options(box: VBoxContainer) -> void:
	var presets := Library.query({"kind": "light"})
	if not presets.is_empty():
		opt_title(box, I18n.t("Presets"))
		var flow := UI.flow([], 4)
		for it in presets:
			var pid := str(it.get("id", ""))
			var b := UI.button(str(it.get("name", "")), "", func() -> void: apply_preset(pid), "Chip")
			var col := Store.color((it.get("meta", {}) as Dictionary).get("color", "#ffd9a0"))
			b.icon = UI.disc_texture(UI.s(12), col)
			flow.add_child(b)
		box.add_child(flow)
	_form = bound_form("light", template, I18n.t("Change light"))
	_head = _form.title(I18n.t("New light"))
	EdForms.light(_form)
	box.add_child(_form)
	_env = EdForm.new()
	_env.getter = func(path: String) -> Variant: return EdForm.get_value(doc()["environment"], path)
	_env.setter = func(path: String, value: Variant) -> void:
		ed.edit_section(I18n.t("Change environment"), "environment", func() -> void: EdForm.set_value(doc()["environment"], path, value), "env:" + path)
	_env.title(I18n.t("Environment"))
	var chips := UI.flow([], 4)
	for pr in EdOps.env_presets():
		var preset: Dictionary = pr
		chips.add_child(UI.button(str(pr["label"]), "", func() -> void:
			ed.edit_section(I18n.t("Environment: %s") % str(preset["label"]), "environment", func() -> void:
				for k: String in ["darkness", "ambient", "global_light"]:
					doc()["environment"][k] = preset[k])
			_env.refresh(), "Chip"))
	_env.add(chips)
	_env.slider(I18n.t("Darkness"), "darkness", 0.0, 1.0, 0.05, true)
	_env.color(I18n.t("Ambient light"), "ambient")
	_env.check(I18n.t("Global light (vision without light sources)"), "global_light", I18n.t("Off: in darkness characters only see what is lit or within their darkvision"))
	_env.color(I18n.t("Background"), "background")
	box.add_child(_env)
	_refresh()
