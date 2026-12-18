class_name EdDialogs
extends RefCounted
## Dialogs of the map editor: new map, map properties (name, size, background, resize anchor).

const ANCHORS := [
	Vector2(0, 0), Vector2(0.5, 0), Vector2(1, 0),
	Vector2(0, 0.5), Vector2(0.5, 0.5), Vector2(1, 0.5),
	Vector2(0, 1), Vector2(0.5, 1), Vector2(1, 1),
]
## English sources, translated in the tooltip of the anchor buttons.
const ANCHOR_TIPS := ["top left", "top", "top right", "left", "centre", "right", "bottom left", "bottom", "bottom right"]


## Content of the "new map" dialog + a callable that creates the map. Split so that the visual
## test can show the content inside the main window.
static func new_map_content(ed: MapEditorView) -> Dictionary:
	var name_edit := UI.line_edit(I18n.t("Name of the map"), I18n.t("New map"))
	var cols := UI.spin(4, 400, 1, 30)
	var rows := UI.spin(4, 400, 1, 20)
	var px := UI.spin(16, 512, 1, 100, Callable(), " px")
	var info := UI.muted("")
	var upd := func(_v: float = 0.0) -> void:
		info.text = I18n.t("%d × %d px  ·  %d × %d cells of 5 ft = %d × %d ft") % [int(cols.value * px.value), int(rows.value * px.value), int(cols.value), int(rows.value), int(cols.value * 5), int(rows.value * 5)]
	for sp: SpinBox in [cols, rows, px]:
		sp.value_changed.connect(upd)
	upd.call()
	var presets := UI.flow([], 4)
	for pr: Array in [[I18n.t("Small 20×15"), 20, 15], [I18n.t("Medium 30×20"), 30, 20], [I18n.t("Large 50×40"), 50, 40], ["TV 16:9 32×18", 32, 18]]:
		var c: int = pr[1]
		var r: int = pr[2]
		presets.add_child(UI.button(str(pr[0]), "", func() -> void:
			cols.value = c
			rows.value = r, "Chip"))
	var box := UI.vbox([
		UI.form_row(I18n.t("Name"), name_edit),
		UI.form_row(I18n.t("Size"), UI.hbox([cols, UI.label("×"), rows, UI.label(I18n.t("cells"), "Muted")], 6)),
		UI.form_row("", presets),
		UI.form_row(I18n.t("Cell size"), UI.hbox([px, UI.muted(I18n.t("Pixels per cell"))], 6)),
		info,
		UI.muted(I18n.t("Size, grid and background can be changed at any time later."), true),
	], 10)
	var create := func() -> void:
		var nm := name_edit.text.strip_edges()
		ed.create_map(nm if not nm.is_empty() else I18n.t("New map"), int(cols.value), int(rows.value), px.value)
	return {"content": box, "create": create, "name": name_edit}


static func new_map(ed: MapEditorView) -> void:
	if App.is_headless():
		return
	var c := new_map_content(ed)
	UI.dialog(ed, I18n.t("New map"), UI.margin(c["content"], 8), c["create"], I18n.t("Create"), 480)
	(c["name"] as LineEdit).grab_focus.call_deferred()
	(c["name"] as LineEdit).select_all.call_deferred()


## Apply map properties as ONE undo step. props: {name, size: Vector2 (px), background, anchor: Vector2}.
static func apply_map_properties(ed: MapEditorView, props: Dictionary) -> void:
	if ed.scene.active():
		# wave 12 (overlay, N3): size and name belong to the map file — a scene keeps them
		props = props.duplicate()
		for k: String in ["size", "anchor", "name"]:
			props.erase(k)
	var doc := ed.doc
	var old := Store.v2(doc.get("size", [3000, 2000]))
	var size: Vector2 = props.get("size", old)
	size = Vector2(clampf(roundf(size.x), 64.0, 65536.0), clampf(roundf(size.y), 64.0, 65536.0))
	var anchor: Vector2 = props.get("anchor", Vector2.ZERO)
	var shift := ((size - old) * anchor).round() != Vector2.ZERO
	if shift and MapLevels.is_multi(doc):
		# wave 7 (levels): the content of EVERY level moves with the canvas -> one level snapshot undo step
		ed.levels.level_edit(I18n.t("Map properties"), func() -> bool:
			if props.has("name") and not str(props["name"]).strip_edges().is_empty():
				doc["name"] = str(props["name"]).strip_edges()
			if props.has("background"):
				doc["environment"]["background"] = str(props["background"])
			var delta := EdOps.resize_map(doc, size, anchor)
			for lid in MapLevels.ids(doc):
				if lid != MapLevels.active_id(doc):
					EdOps.shift_level_data(MapLevels.data_of(doc, lid), delta)
			return true, true)
		ed.notify_section("name")
		return
	ed.hist.begin(I18n.t("Map properties"))
	for key in ["name", "size", "environment", "grid"]:
		ed.hist.touch_section(key)
	if shift:
		for key: String in MapView.ARRAYS.values():
			ed.hist.touch_section(key)
	if props.has("name") and not str(props["name"]).strip_edges().is_empty():
		doc["name"] = str(props["name"]).strip_edges()
	if props.has("background"):
		doc["environment"]["background"] = str(props["background"])
	if size != old:
		EdOps.resize_map(doc, size, anchor)
	ed.notify_section("name")
	if shift:
		ed.view.rebuild()
	else:
		ed.view.update_size()
		ed.view.update_environment()
		ed.view.update_grid()
	ed.hist.commit()


static func properties_content(ed: MapEditorView) -> Dictionary:
	var doc := ed.doc
	var gp := maxf(1.0, Store.f(doc["grid"].get("px", 100.0), 100.0))
	var size := Store.v2(doc.get("size", [3000, 2000]))
	var st := {"anchor": Vector2.ZERO, "lock": false}
	var name_edit := UI.line_edit(I18n.t("Name"), str(doc.get("name", "")))
	var w_cells := UI.spin(1, 2000, 0.5, snappedf(size.x / gp, 0.01))
	var h_cells := UI.spin(1, 2000, 0.5, snappedf(size.y / gp, 0.01))
	var w_px := UI.spin(64, 65536, 1, size.x, Callable(), " px")
	var h_px := UI.spin(64, 65536, 1, size.y, Callable(), " px")
	for sp: SpinBox in [w_cells, h_cells]:
		sp.custom_arrow_step = 1.0
	var sync := func(from_cells: bool) -> void:
		if st["lock"]:
			return
		st["lock"] = true
		if from_cells:
			w_px.value = roundf(w_cells.value * gp)
			h_px.value = roundf(h_cells.value * gp)
		else:
			w_cells.value = snappedf(w_px.value / gp, 0.01)
			h_cells.value = snappedf(h_px.value / gp, 0.01)
		st["lock"] = false
	w_cells.value_changed.connect(func(_v: float) -> void: sync.call(true))
	h_cells.value_changed.connect(func(_v: float) -> void: sync.call(true))
	w_px.value_changed.connect(func(_v: float) -> void: sync.call(false))
	h_px.value_changed.connect(func(_v: float) -> void: sync.call(false))
	var bg := UI.color_button(str(doc["environment"].get("background", "#101114")))
	var group := ButtonGroup.new()
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UI.s(2))
	grid.add_theme_constant_override("v_separation", UI.s(2))
	for i in ANCHORS.size():
		var b := UI.tool_button("circle-dot", I18n.t("Existing content stays: %s") % I18n.t(str(ANCHOR_TIPS[i])), group)
		b.custom_minimum_size = UI.sv(30, 30)
		b.button_pressed = i == 0
		var a: Vector2 = ANCHORS[i]
		b.pressed.connect(func() -> void: st["anchor"] = a)
		grid.add_child(b)
	var counts: PackedStringArray = []
	for kind: String in MapView.KINDS:
		var n := ed.arr(kind).size()
		if n > 0:
			counts.append(EdOps.count_label(n, kind))
	var box := UI.vbox([
		UI.form_row(I18n.t("Name"), name_edit),
		UI.form_row(I18n.t("Size (cells)"), UI.hbox([w_cells, UI.label("×"), h_cells], 6)),
		UI.form_row(I18n.t("Size (pixels)"), UI.hbox([w_px, UI.label("×"), h_px], 6)),
		UI.form_row(I18n.t("Anchor content"), UI.hbox([grid, UI.muted(I18n.t("Where the existing content stays when the size changes. Top left = extend to the right and downwards."), true)], 12)),
		UI.form_row(I18n.t("Background"), UI.hbox([bg, UI.muted(I18n.t("Colour behind map images"))], 8)),
		UI.muted(I18n.t("Content: %s. Grid and cell size: Map settings › Grid.") % (", ".join(counts) if not counts.is_empty() else I18n.t("still empty")), true),
	], 10)
	var apply := func() -> void:
		apply_map_properties(ed, {"name": name_edit.text, "size": Vector2(w_px.value, h_px.value), "background": Store.color_str(bg.color), "anchor": st["anchor"]})
	return {"content": box, "apply": apply}


static func map_properties(ed: MapEditorView) -> void:
	if ed.doc.is_empty() or App.is_headless() or not ed.scene.allow("size"):
		return
	var c := properties_content(ed)
	UI.dialog(ed, I18n.t("Map properties"), UI.margin(c["content"], 8), c["apply"], I18n.t("Apply"), 560)
