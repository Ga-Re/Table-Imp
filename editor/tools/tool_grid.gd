extends EdTool
## Raster (G): the map's PURE grid settings — type (squares, hex rows / columns, isometric, none), cell size, offset,
## look (colour, opacity), show / show on the TV, units, snapping, optional rescale of the content, reset. Arrow keys nudge
## the offset (⇧ 10 px, ⌥ ¼ px); ⌘ + arrows change the cell size (→ / ↑ bigger, ⇧ 1 px, ⌥ 0.01 px, else 0.1 px).
## wave 11 (KEY fiteditor, user decision M11): the picture calibration of wave 7 / 8 ("grid follows picture": box over
## N × M cells, two clicks K cells apart, picking a grid crossing, their live previews) is REMOVED — fitting a picture
## onto the grid is the 3-step "Align map …" tool now (EdFit; cross-linked here). Showing / hiding the grid (here, ⇧G,
## the top bar) never changes any picture's alignment.

var rescale := false
var _form: EdForm
var _info: Label
var _iso_fold: Collapsible   # wave 11 (KEY iso): what "cell" means on an isometric grid (shown only there)


func hint() -> String:
	return I18n.t("Arrow keys shift the grid by 1 px (⇧ 10 px, ⌥ ¼ px) · ⌘ + arrows change the cell size · ⇧G shows / hides it · fit the picture with “Align map …”")


## Change the cell size; with rescale_content everything placed on the map is scaled with it.
func set_cell_px(new_px: float, rescale_content: bool = false, merge: String = "grid:px") -> void:
	var g: Dictionary = doc()["grid"]
	var old := maxf(1.0, Store.f(g.get("px", 100.0), 100.0))
	new_px = clampf(new_px, 4.0, 4000.0)
	if is_equal_approx(old, new_px):
		return
	if rescale_content and not ed.scene.allow("size"):
		return   # overlay-fix (N3): scaling the content scales the map size, which belongs to the map file
	ed.hist.begin(I18n.t("Change cell size"), merge)
	ed.hist.touch_section("grid")
	if rescale_content:
		ed.hist.touch_section("size")
		for key: String in MapView.ARRAYS.values():
			ed.hist.touch_section(key)
		EdOps.rescale_content(doc(), new_px / old)
	g["px"] = new_px
	if rescale_content:
		view.rebuild()
	else:
		view.update_grid()
	EdMapPanel.follow_grid(ed)
	ed.hist.commit()


func is_hex() -> bool:
	return str(doc().get("grid", {}).get("type", "square")) in ["hex_h", "hex_v"] if not doc().is_empty() else false


func _gtype() -> String:
	return str(doc()["grid"].get("type", "square"))


func nudge_offset(delta: Vector2) -> void:
	var g: Dictionary = doc()["grid"]
	var px_cell := maxf(1.0, Store.f(g.get("px", 100.0), 100.0))
	var off := MapProps.wrap_offset(Store.v2(g.get("offset", [0, 0])) + delta, px_cell, _gtype())
	ed.edit_section(I18n.t("Shift grid"), "grid", func() -> void:
		g["offset"] = [snappedf(off.x, 0.01), snappedf(off.y, 0.01)], "grid:offset")


## Fine-tune the cell size by `delta` map px (keyboard); rapid steps merge into one undo step.
func nudge_cell(delta: float) -> void:
	var g: Dictionary = doc()["grid"]
	var px_cell := Store.f(g.get("px", 100.0), 100.0)
	set_cell_px(snappedf(px_cell + delta, 0.01), false, "grid:px-key")


## Reset: cell size from the background picture (px per cell × scale) or 100 px, offset at its corner / 0.
## fiteditor-fix: the grid goes through the picture's OWN lattice (grid_through): its per-axis cells (ppc / ppc_y), the
## iso axis factor and the hex type at its quarter turn, its lattice node (not the hex anchor), flips included — so a
## reset right after "Align map …" keeps the grid exactly on the picture.
func reset_grid() -> void:
	var bg := MapProps.background(doc())
	var px_cell := 100.0
	var off := Vector2.ZERO
	if not bg.is_empty():
		var item := Library.get_item(str(bg.get("asset_id", "")))
		var ppc := MapProps.image_ppc(bg, item)
		if ppc >= 1.0:
			var ppc_y := MapProps.image_ppc_y(bg, item)
			# wave 8: the picture's phase may come from the library's grid detection (no calibration on this map yet)
			var placed := bg.duplicate(true)
			placed["grid_origin"] = Store.arr(MapProps.image_origin(bg, item))
			var nat := EdMapPanel.natural_size(ed, bg)
			if str(bg.get("fit", "free")) == "image":
				# "image follows grid": the picture is scaled by the grid → reset to its native size (scale 1),
				# its corner stays (follow_grid below re-fits it the same way: MapProps.fit "image")
				var deg := Store.f(bg.get("rotation", 0.0))
				placed["scale"] = 1.0
				placed["stretch"] = [1.0, 1.0]
				placed["pos"] = Store.arr(MapProps.pos_for_offset(MapProps.offset_of(bg, nat), nat, deg))
				var im: Dictionary = MapProps.fit(doc(), placed, nat, "image", ppc, ppc_y)["image"]
				placed["stretch"] = im["stretch"]
				placed["pos"] = Store.arr(MapProps.pos_for_offset(MapProps.offset_of(bg, nat), nat * Store.v2(im["stretch"]), deg))
			var g := grid_through(_gtype(), placed, nat, ppc, ppc_y)
			px_cell = float(g["px"])
			off = g["offset"]
	ed.hist.begin(I18n.t("Reset grid"))
	ed.hist.touch_section("grid")
	doc()["grid"]["px"] = snappedf(px_cell, 0.0001)
	doc()["grid"]["offset"] = [snappedf(off.x, 0.0001), snappedf(off.y, 0.0001)]
	ed.notify_section("grid")
	EdMapPanel.follow_grid(ed)
	ed.hist.commit()


## fiteditor-fix: the map grid {px, offset} of type `gtype` through a placed picture's own lattice — the maths of
## MapProps.fit(…, "grid") applied to the picture's ACTUAL pose (its stretch is kept, nothing is re-fitted): cell =
## the picture's x cells on the map / MapFit.axis_k (iso at odd quarter turns), the picture's lattice NODE (hex: its
## first centre, type MapFit.scene_type_for at its quarter turn) through MapFit.xform (flips included). At a free angle
## no map axis follows the picture: the mean factor, the node as the offset.
static func grid_through(gtype: String, img: Dictionary, natural: Vector2, ppc: float, ppc_y: float) -> Dictionary:
	if ppc_y < 1.0:
		ppc_y = ppc
	var deg := Store.f(img.get("rotation", 0.0))
	var q := MapProps.quarter(deg)
	var f := MapProps.factor(img)
	var px := ppc * f.x / MapFit.axis_k(gtype, q).x
	if not MapProps.is_right_angle(deg):
		px = ppc * MapProps.map_axis_factor(img).x
	var lo := Store.v2(img.get("grid_origin", [0, 0]))
	if gtype == "square":
		lo = Vector2(fposmod(lo.x, ppc), fposmod(lo.y, ppc_y))
	var node := lo + MapFit.node0(MapFit.scene_type_for(gtype, q)) * Vector2(ppc, ppc_y)
	var o := MapFit.xform(img, natural) * node
	return {"px": px, "offset": MapProps.wrap_offset(o - MapFit.node0(gtype) * px, px, gtype)}


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	var dir := Vector2.ZERO
	match e.keycode:
		KEY_LEFT:
			dir = Vector2.LEFT
		KEY_RIGHT:
			dir = Vector2.RIGHT
		KEY_UP:
			dir = Vector2.UP
		KEY_DOWN:
			dir = Vector2.DOWN
		_:
			return false
	if mod(m, "cmd"):
		var sgn := 1.0 if (dir == Vector2.RIGHT or dir == Vector2.UP) else -1.0
		nudge_cell(sgn * (1.0 if mod(m, "shift") else (0.01 if mod(m, "alt") else 0.1)))
		return true
	nudge_offset(dir * (10.0 if mod(m, "shift") else (0.25 if mod(m, "alt") else 1.0)))
	return true


func on_doc_changed() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()
		_update_info()


func _update_info() -> void:
	if _info == null or not is_instance_valid(_info):
		return
	var g: Dictionary = doc()["grid"]
	var px_cell := maxf(1.0, Store.f(g.get("px", 100.0), 100.0))
	var size := Store.v2(doc().get("size", [0, 0]))
	var is_iso := _gtype() == "iso"
	if is_iso:
		# wave 11 (KEY iso): diamonds across × rows of half-diamond height
		_info.text = I18n.t("Map: %s diamonds wide × %s high  (%d × %d px)") % [EdOps.num(size.x / px_cell, 0.01), EdOps.num(size.y / (px_cell * MapGeo.ISO_H), 0.01), int(size.x), int(size.y)]
	else:
		_info.text = I18n.t("Map: %s × %s cells  (%d × %d px)") % [EdOps.num(size.x / px_cell, 0.01), EdOps.num(size.y / px_cell, 0.01), int(size.x), int(size.y)]
	if _iso_fold != null and is_instance_valid(_iso_fold) and _iso_fold.expanded != is_iso:
		_iso_fold.expanded = is_iso


func build_options(box: VBoxContainer) -> void:
	_form = EdForm.new()
	_form.getter = func(path: String) -> Variant: return EdForm.get_value(doc()["grid"], path)
	_form.setter = func(path: String, value: Variant) -> void:
		if path in EdMapPanel.GRID_LOOK or (path == "visible" and bool(value)):
			ed.reveal_view_grid()   # P8: the quick bar's view grid may hide what is being changed
		if path == "px":
			set_cell_px(float(value), rescale and not ed.scene.active())
		else:
			ed.edit_section(I18n.t("Change grid"), "grid", func() -> void: EdForm.set_value(doc()["grid"], path, value), "grid:" + path)
		if path == "visible" or path == "snap":
			ed._sync_topbar()
		_update_info()
	_form.option(I18n.t("Type##grid"), "type", [[I18n.t("Squares"), "square"], [I18n.t("Hex (rows)"), "hex_h"], [I18n.t("Hex (columns)"), "hex_v"], [I18n.t("Isometric"), "iso"], [I18n.t("No grid"), "none"]])
	_form.spin(I18n.t("Cell size"), "px", 4.0, 4000.0, 0.5, " px")
	_form.vec2(I18n.t("Offset"), "offset", -4000.0, 4000.0, 0.25)
	_form.color(I18n.t("Colour"), "color")
	_form.slider(I18n.t("Opacity"), "opacity", 0.0, 1.0, 0.05, true)
	_form.check(I18n.t("Show grid"), "visible")
	_form.check(I18n.t("Show the grid on the TV"), "tv_visible", I18n.t("Off: only you see the grid, the player display shows the map without it"))
	# step 0.01 (arrows 0.5): with min 0.1 and step 0.5 the Range snapped 5 ft to 5.1
	var units_sp := _form.spin(I18n.t("Units / cell"), "units_per_cell", 0.1, 1000.0, 0.01)
	units_sp.custom_arrow_step = 0.5
	_form.text(I18n.t("Unit"), "unit", "ft")
	_form.option(I18n.t("Snapping"), "snap", [[I18n.t("Whole cells"), "full"], [I18n.t("Half cells"), "half"], [I18n.t("Quarter cells"), "quarter"], [I18n.t("Off"), "none"]])
	box.add_child(_form)
	var rs := UI.check(I18n.t("Scale content when the cell size changes"), rescale and not ed.scene.active(), func(on: bool) -> void: rescale = on)
	rs.name = "RescaleContent"
	ed.scene.lock_control(rs, "size")   # overlay-fix (N3): a scene changes the grid, never the map size
	box.add_child(rs)
	_info = UI.label("", "Small")
	box.add_child(_info)
	# wave 11 (KEY iso): the iso metric in one sentence (MapGeo ground plane), shown while the type is Isometric
	var iso_note := UI.muted(I18n.t("Isometric: one cell = one 2:1 diamond, the cell size is its width (also on the TV at 1:1). Tokens, rulers, templates and arrow keys work on diamonds; doors are not snapped. Isometric grids are never detected automatically – fit the picture with “Align map …”."), true)
	iso_note.theme_type_variation = "Small"
	_iso_fold = UI.collapsible(iso_note, _gtype() == "iso")
	box.add_child(_iso_fold)
	_update_info()
	box.add_child(UI.button(I18n.t("Reset grid"), "rotate-ccw", reset_grid, "", I18n.t("Cell size from the background image (or 100 px), offset at its corner")))
	# wave 11 (fiteditor, M11): the picture is fitted onto the grid with the alignment tool (cross-link)
	opt_title(box, I18n.t("Map picture"))
	opt_note(box, I18n.t("To fit the background picture's own grid exactly onto this grid (offset, size, refine), use “Align map …”. The grid settings above stay as they are."))
	var align := UI.button(I18n.t("Align map …"), "crosshair", func() -> void: ed.align_background(), "", I18n.t("The 3-step alignment tool on the background picture"))
	align.disabled = MapProps.background(doc()).is_empty()
	box.add_child(align)
	opt_note(box, I18n.t("All map properties (map image, grid, TV size, background sounds) are in the “Map settings” window."))
