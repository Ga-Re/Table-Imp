extends EdTool
## Trace image (Z): a semi-transparent reference picture (a scan, a sketch, the level below) to
## draw over. Only the GM sees it; it is never shown to players and never exported. Drag moves
## it, the corner handles scale it, the options set opacity and whether it lies above or below
## the map content.

var template: Dictionary = {}
var _form: EdForm
var _moving := false
var _scale: Dictionary = {}      # {id, orig, pivot, d0}
var _box: VBoxContainer
var _had := false


func _init_tool() -> void:
	template = Model.trace_image()
	for k in ["id", "asset_id", "pos", "scale", "rotation"]:
		template.erase(k)


func hint() -> String:
	if ed.arr("trace").is_empty():
		return I18n.t("Choose an image to trace: “Choose image …” or click one in the Assets tab")
	return I18n.t("Drag moves the trace image · corner handles scale it · double-click / ⌘click selects a locked one · only the GM sees it, it is never exported")


func _image_size(asset_id: String) -> Vector2:
	var s := MapAssets.image_size(asset_id)
	if s.x <= 0.0 or s.y <= 0.0:
		var meta: Dictionary = Library.get_item(asset_id).get("meta", {})
		s = Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
	return s


## Add a trace image fitted into the map. Returns its id.
func add_trace(asset_id: String) -> String:
	if asset_id.is_empty():
		return ""
	var d := Model.trace_image(asset_id)
	for k: String in template:
		d[k] = template[k]
	d["locked"] = false
	fit_item(d)
	ed.add_items(I18n.t("Add trace image"), [{"kind": "trace", "item": d}])
	ed.rebuild_options()
	ed.refresh_hint()
	return str(d["id"])


## Scale and centre a trace image so that it fills the map.
func fit_item(d: Dictionary) -> void:
	var size := _image_size(str(d.get("asset_id", "")))
	var map := Store.v2(doc().get("size", [3000, 2000]))
	if size.x <= 0.0 or size.y <= 0.0:
		d["pos"] = [0.0, 0.0]
		return
	var sc := minf(map.x / size.x, map.y / size.y)
	d["scale"] = snappedf(sc, 0.0001)
	d["rotation"] = 0.0
	d["pos"] = Store.arr((map - size * sc) * 0.5)


func fit_selected() -> void:
	var it := ed.single("trace")
	if not it.is_empty():
		ed.edit(I18n.t("Fit trace image"), [{"kind": "trace", "id": str(it["id"])}], func(d: Dictionary) -> void: fit_item(d))


func accept_asset(item: Dictionary) -> bool:
	if str(item.get("kind", "")) != "image":
		return false
	var it := ed.single("trace")
	if it.is_empty():
		add_trace(str(item.get("id", "")))
	else:
		ed.edit(I18n.t("Change trace image"), [{"kind": "trace", "id": str(it["id"])}], func(d: Dictionary) -> void: d["asset_id"] = str(item.get("id", "")))
	return true


func _corners(it: Dictionary) -> PackedVector2Array:
	return MapItems.polygon("trace", it, cell())


func _corner_at(it: Dictionary, p: Vector2) -> int:
	var c := _corners(it)
	for i in c.size():
		if c[i].distance_to(p) <= 9.0 * px():
			return i
	return -1


func on_press(p: Vector2, m: Dictionary) -> void:
	var it := ed.single("trace")
	if not it.is_empty() and not bool(it.get("locked", false)):
		var n := _corner_at(it, p)
		if n >= 0:
			var c := _corners(it)
			var pivot := c[(n + 2) % 4]
			_scale = {"id": str(it["id"]), "orig": it.duplicate(true), "pivot": pivot, "d0": maxf(1.0, c[n].distance_to(pivot))}
			ed.hist.begin(I18n.t("Scale trace image"))
			ed.hist.touch("trace", str(it["id"]))
			return
	# interact-fix (D10): double-click / ⌘click reach a locked trace image, the same as the select tool (was ⌥click)
	var hit := view.pick_first(p, ["trace"], {"include_locked": mod(m, "double") or mod(m, "cmd")})
	if hit.is_empty():
		ed.clear_selection()
		return
	ed.select([hit])
	_moving = ed.begin_move(p)


func on_move(p: Vector2, m: Dictionary) -> void:
	if _moving:
		ed.update_move(p, m)
	elif not _scale.is_empty():
		var it := ed.find("trace", str(_scale["id"]))
		var orig: Dictionary = _scale["orig"]
		var pivot: Vector2 = _scale["pivot"]
		for k: String in ["pos", "scale"]:
			var v: Variant = orig[k]
			it[k] = v.duplicate(true) if v is Array else v
		MapItems.scale("trace", it, pivot, clampf(p.distance_to(pivot) / float(_scale["d0"]), 0.02, 50.0))
		view.update_item("trace", str(_scale["id"]))
		redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _moving:
		_moving = false
		ed.end_move(true)
	elif not _scale.is_empty():
		_scale = {}
		ed.hist.commit()


func cancel() -> bool:
	if _moving:
		_moving = false
		ed.end_move(false)
		return true
	if not _scale.is_empty():
		_scale = {}
		ed.hist.rollback()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	var it := ed.single("trace")
	if it.is_empty() or bool(it.get("locked", false)):
		return
	for q in _corners(it):
		draw_handle(ci, q, Color.WHITE, 4.5, true)


func on_selection_changed() -> void:
	var has := not ed.single("trace").is_empty()
	if has != _had:
		_had = has
		ed.rebuild_options.call_deferred()
	elif _form != null and is_instance_valid(_form):
		_form.refresh()


func on_doc_changed() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()


func _pick_image() -> void:
	AssetPicker.pick(ed, {"kind": "image"}, func(item: Dictionary) -> void:
		if not item.is_empty():
			add_trace(str(item.get("id", ""))), I18n.t("Choose a trace image"))


func build_options(box: VBoxContainer) -> void:
	_box = box
	_had = not ed.single("trace").is_empty()
	box.add_child(UI.flow([
		UI.button(I18n.t("Choose image …"), "image-plus", _pick_image, "", I18n.t("Add a reference image from the library (import possible in the dialog)")),
		UI.button(I18n.t("Fit to map"), "maximize", fit_selected),
	], 6))
	var traces := ed.arr("trace")
	if traces.size() > 1:
		opt_title(box, I18n.t("Trace images"))
		for t: Variant in traces:
			if t is Dictionary:
				var tid := str(t.get("id", ""))
				var b := UI.button(MapAssets.item_name(str(t.get("asset_id", ""))), "image", func() -> void: ed.select([{"kind": "trace", "id": tid}]), "Flat")
				b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				b.alignment = HORIZONTAL_ALIGNMENT_LEFT
				b.clip_text = true
				box.add_child(b)
	opt_title(box, I18n.t("Selected trace image") if not ed.single("trace").is_empty() else I18n.t("Settings for new items"))
	_form = bound_form("trace", template, I18n.t("Change %s") % EdOps.kind_inline("trace"))
	if ed.single("trace").is_empty():
		_form.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
		_form.check(I18n.t("Above the map content"), "above")
	else:
		EdForms.trace(_form)
	box.add_child(_form)
	box.add_child(UI.flow([UI.button(I18n.t("Delete"), "trash-2", ed.delete_selection, "", "⌫")], 6))
	opt_note(box, I18n.t("Trace images are a drawing aid: visible to the GM only, never shown to players and never part of an export. Tip: export the level below as an image and trace it to line up a second floor."))
