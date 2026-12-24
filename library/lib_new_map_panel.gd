class_name LibNewMapPanel
extends VBoxContainer
## The "New map from image / video" form of the library (moved out of library_view.gd in wave 11, KEY fitlibrary, M4):
## name, GRID TYPE (squares / hex rows / hex columns / isometric), cell size / cells wide, "Align …" (the 3-step tool
## BEFORE the map is created), grid lines. The created map wraps the picture with its alignment record
## (MapFit.wrap_doc: grid type, per-axis cells, offset) — or, for a picture without a record and an unchanged square
## grid, exactly as before (wave 8: the grid through the picture's crossing).
## A record made here (Align …, a changed type, a typed size of an aligned picture) is SAVED ON THE PICTURE when the map
## is created (library change, no undo — the form says so); maps / scenes that already use the picture are then
## offered the update (M6, LibAlignUpdate).
##
##   LibNewMapPanel.open_dialog(owner, item_id, func(map_item: Dictionary): …) -> LibNewMapPanel

signal created(map_item: Dictionary)

var item_id := ""
var is_video := false
var w := 0
var h := 0
## The record of the "Align …" run ({} = none; ORIGINAL picture px).
var aligned: Dictionary = {}
var collection := "local"

var name_edit: LineEdit
var type_opt: OptionButton
var px: SpinBox
var cols: SpinBox
var info: Label
var show_grid: CheckBox
var align_btn: Button
var align_info: Label
var hint: Label
var _quiet := false


func setup(id: String, p_collection: String = "local") -> bool:
	item_id = id
	collection = p_collection
	var it := Library.get_item(id)
	if it.is_empty():
		return false
	is_video = str(it["kind"]) == "video"
	var meta: Dictionary = it["meta"]
	w = Store.i(meta.get("w", 0))
	h = Store.i(meta.get("h", 0))
	if w <= 0 or h <= 0:
		return false
	add_theme_constant_override("separation", UI.s(8))
	var rec := MapFit.record(it)
	var known := MapFit.ppc(rec).x if MapFit.has_align(it) else Store.f(meta.get("grid_px", 0.0))
	name_edit = UI.line_edit(tr("Name"), str(it["name"]))
	var types: Array = []
	for t: String in MapFit.GRID_TYPES:
		types.append([I18n.t(str(MapFit.TYPE_LABELS[t])), t])
	type_opt = UI.option(types, MapProps.item_grid_type(it) if MapFit.GRID_TYPES.has(MapProps.item_grid_type(it)) else "square", func(_v: Variant) -> void: _on_type())
	type_opt.name = "GridType"
	px = UI.spin(8, 2000, 0.01, known if known > 0.0 else 100.0, Callable(), " px")
	px.name = "CellPx"
	cols = UI.spin(1, 1000, 0.01, float(w) / (known if known > 0.0 else 100.0))
	info = UI.muted("")
	show_grid = UI.check(tr("Show grid lines (turn off if the video already has a grid)") if is_video else tr("Show grid lines (turn off if the image already has a grid)"), true)
	px.value_changed.connect(func(v: float) -> void:
		if _quiet:
			return
		cols.set_value_no_signal(float(w) / v)
		_typed())
	cols.value_changed.connect(func(v: float) -> void:
		if _quiet:
			return
		px.set_value_no_signal(float(w) / v)
		_typed())
	align_btn = UI.button(tr("Align …"), "crosshair", _open_align, "", tr("Fit the picture's own grid exactly: offset, size, refine (3 steps)."))
	align_btn.name = "AlignButton"
	align_info = UI.muted("", true)
	align_info.theme_type_variation = "Small"
	align_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# wave 8 (mapgap): say where the cell size comes from (file name, detection, estimate)
	var st := MapProps.grid_status(it)
	var state := str(st["state"])
	var text := tr("Grid size detected from the file name or the import.")
	if MapFit.has_align(it):
		text = tr("The picture is aligned – grid type, cell size and offset come from its alignment.")
	elif state == "detected":
		text = tr("Grid size detected in the picture (confidence %d %%).") % roundi(float(st["confidence"]) * 100.0)
	elif state == "check":
		text = tr("Grid size detected in the picture, but not certain – please check it (count the cells across or use “Align …”).")
	elif known <= 0.0 or state == "estimated":
		text = tr("Tip: count the cells across the video and enter them under “Cells wide”.") if is_video else tr("Tip: count the cells across the image and enter them under “Cells wide”.")
	hint = UI.muted(text, true)
	var lib_note := UI.muted(tr("A new alignment, grid type or cell size is saved on the library picture when the map is created (no undo)."), true)
	lib_note.theme_type_variation = "Small"
	add_child(UI.form_row(tr("Name"), name_edit, 110))
	add_child(UI.form_row(tr("Grid type"), UI.hbox([type_opt, UI.spacer()]), 110))
	add_child(UI.form_row(tr("Cell size"), UI.hbox([px, UI.muted(tr("Pixels per grid cell") if is_video else tr("Image pixels per grid cell"))]), 110))
	add_child(UI.form_row(tr("Cells wide"), UI.hbox([cols, UI.spacer()]), 110))
	add_child(UI.form_row(I18n.t("Alignment##grid"), UI.hbox([align_btn, align_info], 8), 110))
	add_child(info)
	add_child(show_grid)
	add_child(hint)
	add_child(lib_note)
	_update()
	return true


func _on_type() -> void:
	if not aligned.is_empty() and MapFit.type_of(aligned) != str(UI.option_value(type_opt)):
		# the aligned lattice belongs to the type it was aligned with: another type keeps the cells, the offset is redone
		aligned = MapFit.make(str(UI.option_value(type_opt)), MapFit.ppc(aligned), MapFit.offset(aligned), bool(aligned.get("aspect_lock", true)))
	_update()


func _typed() -> void:
	if not aligned.is_empty():
		var asp := MapFit.aspect(aligned)
		aligned = MapFit.make(MapFit.type_of(aligned), Vector2(px.value, px.value * asp), MapFit.offset(aligned), bool(aligned.get("aspect_lock", true)))
	_update()


func _update() -> void:
	var p := Vector2(px.value, px.value)
	var rec := current_record()
	if not rec.is_empty():
		p = MapFit.ppc(rec)
	info.text = (tr("Video %d × %d px  →  %s × %s cells") if is_video else tr("Image %d × %d px  →  %s × %s cells")) % [w, h, LibDetail._num(w / p.x), LibDetail._num(h / p.y)]
	if not aligned.is_empty():
		align_info.text = tr("Aligned: %s × %s px per cell") % [LibDetail._px_text(p.x), LibDetail._px_text(p.y)]
		align_info.add_theme_color_override("font_color", AppTheme.SUCCESS)
	elif MapFit.has_align(Library.get_item(item_id)):
		align_info.text = tr("The picture's alignment: %s × %s px per cell") % [LibDetail._px_text(p.x), LibDetail._px_text(p.y)]
		align_info.remove_theme_color_override("font_color")
	else:
		align_info.text = tr("Not aligned yet")
		if str(UI.option_value(type_opt)) == "iso":   # wave 11 (KEY iso): there is no iso detection
			align_info.text = tr("Not aligned yet – isometric grids are never detected automatically, use “Align …”.")
		align_info.remove_theme_color_override("font_color")


## The record the new map is made with ({} = the legacy path: a square grid through the picture's crossing).
func current_record() -> Dictionary:
	if not aligned.is_empty():
		return aligned
	var live := Library.get_item(item_id)
	var t := str(UI.option_value(type_opt))
	if MapFit.has_align(live):
		var r0 := MapFit.record(live)
		r0.erase("state")
		if absf(px.value - MapFit.ppc(r0).x) > 0.005 or t != MapFit.type_of(r0):
			return MapFit.make(t, Vector2(px.value, px.value * MapFit.aspect(r0)), MapFit.offset(r0), bool(r0.get("aspect_lock", true)))
		return r0
	if t != "square" or MapProps.item_grid_type(live) != "square":
		# only a record carries a grid type into the new map (MapFit.wrap_doc)
		return MapFit.make(t, Vector2(px.value, px.value), MapProps.item_grid_origin(live), true)
	return {}


## The 3-step tool on this picture (before the map exists); Done fills the form.
func _open_align() -> void:
	var start := current_record()
	if start.is_empty():
		start = MapFit.make(str(UI.option_value(type_opt)), Vector2(px.value, px.value), MapProps.item_grid_origin(Library.get_item(item_id)), true)
	LibAlignDialog.open(self, {"item_id": item_id, "record": start, "grid_type": MapFit.type_of(start),
		"note": "Done uses the alignment for the new map. It is saved on the picture when you create the map (no undo)."}, set_aligned)


## Use an alignment record (the dialog's Done; tests / drivers).
func set_aligned(rec: Dictionary) -> void:
	if rec.is_empty():
		return
	aligned = MapFit.normalized(rec)
	hint.text = tr("The picture is aligned – grid type, cell size and offset come from its alignment.")
	_quiet = true
	UI.option_select(type_opt, MapFit.type_of(aligned))
	px.value = snappedf(MapFit.ppc(aligned).x, 0.01)
	cols.value = float(w) / px.value
	_quiet = false
	_update()


## Create the map item (+ save a new record on the picture first). Returns the map item ({} on error).
func create(owner: Node = null) -> Dictionary:
	var live := Library.get_item(item_id)
	if live.is_empty():
		return {}
	var name := name_edit.text.strip_edges()
	if name.is_empty():
		name = str(live["name"])
	var doc := Model.map(name, w, h)
	doc["grid"]["px"] = snappedf(px.value, 0.01)
	doc["grid"]["visible"] = show_grid.button_pressed
	var mi := Model.map_image(item_id)
	mi["background"] = true
	doc["images"].append(mi)
	var rec := current_record()
	var old := live.duplicate(true)
	var users := {}
	var rec_changed := false
	if not rec.is_empty():
		rec_changed = not LibAlignUpdate.same_record(old, rec)
		if rec_changed:
			LibAlignUpdate.save_held(item_id, rec)   # library write, no undo (the form says so); picture scenes held first
			users = LibAlignUpdate.pending_users(item_id, old)   # before the new map exists: it is made with the record already
		live = Library.get_item(item_id)
		MapFit.wrap_doc(doc, live, mi, {"visible": show_grid.button_pressed})
	else:
		var st2 := MapProps.grid_status(live)
		var changed := absf(px.value - float(st2["px"])) > 0.005
		# the grid goes through the picture's detected / declared grid crossing (wave 8)
		if not changed:
			var o := MapProps.wrap_offset(MapProps.item_grid_origin(live), px.value)
			doc["grid"]["offset"] = [snappedf(o.x, 0.01), snappedf(o.y, 0.01)]
		if changed or str(st2["state"]) in ["check", "estimated"]:
			# confirmed or typed in this dialog: the user's own value from now on
			LibDetail.set_user_grid(live, doc["grid"]["px"])
	if str(live["kind"]) == "image" and str(live["category"]) in ["", "other", "object"]:
		live["category"] = "map_image"
	Library.save_item(live)
	MapPrep.add_to(doc, live, mi)   # the walls and doors prepared on the picture
	var map_item := Library.create_item("map", name, {"doc": doc, "tags": live["tags"], "collection": collection})
	if rec_changed and owner != null:
		LibAlignUpdate.queue_ask(owner, item_id, old, users)
	created.emit(map_item)
	return map_item


static func open_dialog(owner: Node, id: String, collection: String, on_created: Callable = Callable()) -> LibNewMapPanel:
	var panel := LibNewMapPanel.new()
	if not panel.setup(id, collection):
		var it := Library.get_item(id)
		panel.free()
		App.toast(I18n.t("The video size is unknown – the map cannot be created.") if str(it.get("kind", "")) == "video" else I18n.t("The image size is unknown – the map cannot be created."), "error")
		return null
	if on_created.is_valid():
		panel.created.connect(on_created)
	UI.dialog(owner, I18n.t("New map from video") if panel.is_video else I18n.t("New map from image"), panel, func() -> void: panel.create(owner), I18n.t("Create map"), 560)
	panel.name_edit.grab_focus.call_deferred()
	return panel
