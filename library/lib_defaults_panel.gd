class_name LibDefaultsPanel
extends VBoxContainer
## wave 10 (KEY assets): "Edit defaults" of library pictures (spec 3, user decision D3). Edits LibDefaults of one or
## several library items: default layer, visible, locked, rotation, size on the map (auto / px per cell / cells wide /
## cells high) and the label (none / file name / custom). Only the fields the GM touches are written.
## The SIZE is live: every placed copy everywhere follows at once. Layer, visibility, lock, rotation and label are
## copied into NEW copies; after saving, the dialog asks whether to update the copies in the current scene (Play) /
## map (editor) as well (ctx.count / ctx.apply).
##
##   LibDefaultsPanel.open_dialog(owner, [item ids], {scope: "scene" | "map" | "", count: func(ids) -> int,
##                                                     apply: func(ids, keys: PackedStringArray) -> void})

signal changed

var ids: Array = []
var touched := {}

var _frame: OptionButton
var _visible: CheckBox
var _locked: CheckBox
var _rot: SpinBox
var _mode: OptionButton
var _val: SpinBox
var _label: OptionButton
var _text: LineEdit
var _size_info: Label
var _quiet := false
# wave 11 (fitlibrary): section "Map grid" of a single map picture / video map — the picture's alignment record
var _gtype: OptionButton
var _gx: SpinBox
var _gy: SpinBox
var _grid_info: Label
var _grid_rec: Dictionary = {}      # an "Align …" result ({} = none; ORIGINAL picture px)
## After apply(): {id, old (the item before), changed} when the grid section wrote a record ({} = untouched).
var grid_update: Dictionary = {}


func setup(p_ids: Array) -> void:
	ids = p_ids.filter(func(id: Variant) -> bool: return Library.has_item(str(id)))
	add_theme_constant_override("separation", UI.s(8))
	var first: Dictionary = Library.get_item(str(ids[0])) if not ids.is_empty() else {}
	var d := LibDefaults.of(first)
	var title := str(first.get("name", "")) if ids.size() == 1 else tr("%d library entries") % ids.size()
	var h := UI.label(title, "H3")
	h.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	h.clip_text = true
	var sub := UI.muted(tr("For new copies on the map. The size applies to every copy at once (except map pictures calibrated or fitted on their map)."), true)
	sub.theme_type_variation = "Small"
	add_child(UI.vbox([h, sub], 2))
	var frames: Array = []
	for f: String in LibDefaults.FRAMES:
		frames.append([MapLayers.label(f), f])
	_frame = UI.option(frames, str(d["frame"]) if not str(d["frame"]).is_empty() else "prop", func(_v: Variant) -> void: _touch("frame"))
	for i in LibDefaults.FRAMES.size():
		_frame.set_item_icon(i, UI.icon(MapLayers.icon(LibDefaults.FRAMES[i]), 14))
	_visible = UI.check(tr("Visible to the players"), bool(d["visible"]), func(_on: bool) -> void: _touch("visible"))
	_locked = UI.check(tr("Locked (cannot be dragged by accident)"), bool(d["locked"]), func(_on: bool) -> void: _touch("locked"))
	_rot = UI.spin(-180.0, 180.0, 15.0, float(d["rotation"]), func(_v: float) -> void: _touch("rotation"), "°")
	var modes: Array = []
	for m: String in LibDefaults.SCALE_MODES:
		modes.append([tr(str(LibDefaults.SCALE_LABELS[m])) if m != "auto" else tr("Automatic (file name / picture)"), m])
	_mode = UI.option(modes, str(d["scale_mode"]), func(_v: Variant) -> void:
		_sync()
		_touch("scale_mode"))
	var m0 := str(d["scale_mode"])
	_val = UI.spin(0.5, 4000.0, 0.5, float(d[m0]) if m0 != "auto" and float(d[m0]) > 0.0 else 1.0, func(_v: float) -> void:
		_touch("value")
		_update_size_info())
	_val.custom_minimum_size.x = UI.s(100)
	var lms: Array = []
	for m: String in LibDefaults.LABEL_MODES:
		lms.append([tr(str(LibDefaults.LABEL_LABELS[m])), m])
	_label = UI.option(lms, str(d["label_mode"]), func(_v: Variant) -> void:
		_sync()
		_touch("label_mode"))
	_text = UI.line_edit(tr("Label text"), str(d["custom_label"]), func(_t: String) -> void: _touch("custom_label"))
	_size_info = UI.label("", "Small")
	_size_info.add_theme_color_override("font_color", AppTheme.MUTED)
	_size_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(UI.form_row(tr("Default layer"), _frame, 130))
	add_child(UI.form_row(tr("Size on the map"), UI.hbox([_mode, _val], 6), 130))
	add_child(UI.form_row("", _size_info, 130))
	add_child(UI.form_row(tr("Rotation"), _rot, 130))
	add_child(UI.form_row(tr("Label"), UI.hbox([_label, _text], 6), 130))
	add_child(UI.form_row("", UI.vbox([_visible, _locked], 4), 130))
	if ids.size() == 1 and _is_map_picture(first):
		_build_grid(first)
	_quiet = true
	_sync()
	_quiet = false


static func _is_map_picture(it: Dictionary) -> bool:
	return Library.is_map_picture(it)   # wave 12 (KEY library): one rule (D18)


## wave 11 (fitlibrary): "Map grid" — grid type, picture px per cell along x / y, "Align …" (the 3-step tool). Written
## on Save (library change, no undo); the maps / scenes that use the picture are offered the update (M6).
func _build_grid(it: Dictionary) -> void:
	var rec := MapFit.record(it)
	var p := MapFit.ppc(rec) if not rec.is_empty() else Vector2.ZERO
	var types: Array = []
	for t: String in MapFit.GRID_TYPES:
		types.append([I18n.t(str(MapFit.TYPE_LABELS[t])), t])
	_gtype = UI.option(types, MapFit.type_of(rec) if not rec.is_empty() else (MapProps.item_grid_type(it) if MapFit.GRID_TYPES.has(MapProps.item_grid_type(it)) else "square"),
		func(_v: Variant) -> void: _touch_grid())
	_gtype.name = "MapGridType"
	_gx = UI.spin(0.0, 4000.0, 0.01, snappedf(p.x, 0.01), func(_v: float) -> void: _touch_grid(), " px")
	_gx.name = "MapGridX"
	_gy = UI.spin(0.0, 4000.0, 0.01, snappedf(p.y, 0.01), func(_v: float) -> void: _touch_grid(), " px")
	_gy.name = "MapGridY"
	_gx.custom_minimum_size.x = UI.s(96)
	_gy.custom_minimum_size.x = UI.s(96)
	_gx.tooltip_text = tr("Picture pixels per grid cell along the picture's width")
	_gy.tooltip_text = tr("Picture pixels per grid cell along the picture's height (differs after Refine)")
	var align := UI.button(tr("Align …"), "crosshair", _open_align, "", tr("Fit the picture's own grid exactly: offset, size, refine (3 steps)."))
	align.name = "MapGridAlign"
	_grid_info = UI.label("", "Small")
	_grid_info.add_theme_color_override("font_color", AppTheme.MUTED)
	_grid_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var head := UI.label(tr("Map grid"), "H3")
	add_child(UI.vbox([HSeparator.new(), head], 4))
	add_child(UI.form_row(tr("Grid type"), UI.hbox([_gtype, align], 6), 130))
	add_child(UI.form_row(tr("Cell size X / Y"), UI.hbox([_gx, UI.muted("×"), _gy], 6), 130))
	add_child(UI.form_row("", _grid_info, 130))
	_update_grid_info()


func _touch_grid() -> void:
	if _quiet:
		return
	_grid_rec = {}
	touched["grid"] = true
	_update_grid_info()
	changed.emit()


func _update_grid_info() -> void:
	if _grid_info == null:
		return
	var it := Library.get_item(str(ids[0])) if not ids.is_empty() else {}
	var t := ""
	if touched.has("grid"):
		t = tr("Saved on the library picture with “Save” (no undo). Maps and scenes that use it are offered the update.")
	elif MapFit.has_align(it):
		t = tr("Aligned. “Align …” adjusts it.")
	else:
		t = tr("Not aligned yet – “Align …” fits the picture's own grid in 3 steps.")
	_grid_info.text = t


func _open_align() -> void:
	if ids.is_empty():
		return
	var rec := grid_record()
	LibAlignDialog.open(self, {"item_id": str(ids[0]), "record": rec, "grid_type": str(UI.option_value(_gtype)),
		"note": "Done fills the fields. “Save” writes them on the library picture (no undo)."}, set_grid_record)


## Use an alignment record (the dialog's Done; tests / drivers): fills the fields, written on Save.
func set_grid_record(rec: Dictionary) -> void:
	if rec.is_empty() or _gtype == null:
		return
	var r := MapFit.normalized(rec)
	var p := MapFit.ppc(r)
	_quiet = true
	UI.option_select(_gtype, MapFit.type_of(r))
	_gx.value = snappedf(p.x, 0.01)
	_gy.value = snappedf(p.y, 0.01)
	_quiet = false
	_grid_rec = r
	touched["grid"] = true
	_update_grid_info()
	changed.emit()


## The record the grid section would write ({} = nothing to write: untouched / no cell size).
func grid_record() -> Dictionary:
	if _gtype == null:
		return {}
	if not _grid_rec.is_empty():
		return _grid_rec
	var x := _gx.value
	var y := _gy.value if _gy.value > 0.0 else x
	if x < 2.0:
		return {}
	var it := Library.get_item(str(ids[0])) if not ids.is_empty() else {}
	var base := MapFit.record(it)
	var o := MapFit.offset(base) if not base.is_empty() else MapProps.item_grid_origin(it)
	return MapFit.make(str(UI.option_value(_gtype)), Vector2(x, y), o, absf(x - y) < 0.005 and bool(base.get("aspect_lock", true)))


func _touch(key: String) -> void:
	if _quiet:
		return
	touched[key] = true
	if key == "frame" and not touched.has("locked"):
		_quiet = true
		_locked.button_pressed = str(UI.option_value(_frame)) == "map"   # the derived lock follows the layer
		_quiet = false
	_update_size_info()
	changed.emit()


func _sync() -> void:
	var m := str(UI.option_value(_mode))
	_val.visible = m != "auto"
	_val.suffix = tr(" px") if m == "dpi" else tr(" cells")
	_val.step = 1.0 if m == "dpi" else 0.5
	var was := _quiet
	_quiet = true
	if m == "dpi" and _val.value < 8.0:
		_val.value = LibDefaults.auto_ppc(Library.get_item(str(ids[0]))) if not ids.is_empty() else 140.0
	elif m != "dpi" and m != "auto" and _val.value > 250.0:
		var c := LibDefaults.natural_cells(Library.get_item(str(ids[0]))) if not ids.is_empty() else Vector2.ONE
		_val.value = maxf(0.5, snappedf(c.x if m == "cols" else c.y, 0.5))
	_quiet = was
	_text.visible = str(UI.option_value(_label)) == "custom"
	_update_size_info()


func _update_size_info() -> void:
	if ids.is_empty():
		return
	var it: Dictionary = Library.get_item(str(ids[0])).duplicate(true)
	var rec := LibDefaults.raw(it).duplicate()
	rec.merge(changes(), true)
	it["defaults"] = LibDefaults.clean(rec)
	_size_info.text = LibDefaults.size_text(it) + ("" if ids.size() == 1 else "  " + tr("(first entry)"))


## The edited values (touched fields only).
func changes() -> Dictionary:
	var out := {}
	if touched.has("frame"):
		out["frame"] = str(UI.option_value(_frame))
	if touched.has("visible"):
		out["visible"] = _visible.button_pressed
	if touched.has("locked") or touched.has("frame"):
		out["locked"] = _locked.button_pressed
	if touched.has("rotation"):
		out["rotation"] = _rot.value
	if touched.has("scale_mode") or touched.has("value"):
		var m := str(UI.option_value(_mode))
		out["scale_mode"] = m
		if m != "auto":
			out[m] = _val.value
	if touched.has("label_mode") or touched.has("custom_label"):
		out["label_mode"] = str(UI.option_value(_label))
		out["custom_label"] = _text.text.strip_edges()
	return out


## Set a field as the GM would (tests / drivers).
func set_field(key: String, value: Variant) -> void:
	match key:
		"frame":
			UI.option_select(_frame, value)
		"visible":
			_visible.button_pressed = bool(value)
		"locked":
			_locked.button_pressed = bool(value)
		"rotation":
			_rot.value = float(value)
		"scale_mode":
			UI.option_select(_mode, value)
			_sync()
		"value":
			_val.value = float(value)
		"label_mode":
			UI.option_select(_label, value)
			_sync()
		"custom_label":
			_text.text = str(value)
	_quiet = false
	_touch(key)


## Save the touched fields on every item. Returns the COPIED keys whose value changed on any item.
func apply() -> PackedStringArray:
	var ch := changes()
	var copied := PackedStringArray()
	if ch.is_empty():
		return copied
	for id: Variant in ids:
		for k in LibDefaults.save(str(id), ch):
			if LibDefaults.COPIED.has(k) and not copied.has(k):
				copied.append(k)
	return copied


## wave 11 (fitlibrary): write the "Map grid" section (if touched) on the library picture — no undo. Sets grid_update.
func apply_grid() -> void:
	grid_update = {}
	if not touched.has("grid") or ids.is_empty():
		return
	var rec := grid_record()
	if rec.is_empty():
		return
	var id := str(ids[0])
	var was_same := LibAlignUpdate.same_record(Library.get_item(id), rec)
	var old := LibAlignUpdate.save_held(id, rec)   # fitlibrary-fix: picture scenes are held before the record changes
	if not old.is_empty():
		grid_update = {"id": id, "old": old, "changed": not was_same}


## The dialog. ctx: scope ("scene" | "map" | ""), count (Callable(ids) -> int: copies in the scope), apply
## (Callable(ids, keys) — push the copied keys to those copies, one undo step).
static func open_dialog(owner: Node, p_ids: Array, ctx: Dictionary = {}) -> LibDefaultsPanel:
	var panel := LibDefaultsPanel.new()
	panel.setup(p_ids)
	if panel.ids.is_empty():
		panel.queue_free()
		App.toast(I18n.t("The library entry is gone."), "warning")
		return null
	var ok := func() -> void:
		var keys := panel.apply()
		panel.apply_grid()   # wave 11 (fitlibrary): the "Map grid" section (library write, no undo)
		var scope := str(ctx.get("scope", ""))
		var count_fn: Callable = ctx.get("count", Callable())
		var apply_fn: Callable = ctx.get("apply", Callable())
		var copies := func(_stats: Variant = null) -> void:
			if keys.is_empty() or scope.is_empty() or not count_fn.is_valid() or not apply_fn.is_valid():
				return
			var n := int(count_fn.call(panel.ids))
			if n <= 0:
				return
			var q := (I18n.t("Also update the %d copies in this scene?") if scope == "scene" else I18n.t("Also update the %d copies on this map?")) % n
			if n == 1:
				q = I18n.t("Also update the copy in this scene?") if scope == "scene" else I18n.t("Also update the copy on this map?")
			var ids2: Array = panel.ids.duplicate()
			UI.confirm(owner, I18n.t("Update copies"), q + "\n" + I18n.t("Layer, visibility, lock, rotation and label. New copies get the defaults anyway."),
				func() -> void: apply_fn.call(ids2, keys), I18n.t("Update"))
		var gu := panel.grid_update
		if not gu.is_empty():
			# M6: the maps / scenes that use the picture first (one dialog at a time: the copies question opens after the
			# M6 question has closed), then the copies question
			LibAlignUpdate.after_change(owner, str(gu["id"]), gu["old"], copies)
		else:
			copies.call()
	UI.dialog(owner, I18n.t("Edit defaults"), panel, ok, I18n.t("Save"), 520, 0)
	return panel
