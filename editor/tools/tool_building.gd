extends EdShapeTool
## Building (B): one stroke makes a whole room — a pattern floor, the visible wall art around it
## and the vision-blocking wall. Drag a rectangle / ellipse
## or click a polygon. The three parts share a group, so a click selects the building as a whole
## (⌥click in the select tool picks a single part — wave 10 D10, was ⌘click). In "Door" mode a click on a building wall
## cuts a door, secret door or window into it. Wave 5: a building drawn over / against another
## building MERGES with it (floors united, interior walls and wall art removed,
## doors on the outline kept); with ⌥ held the shape is CARVED out of the buildings it overlaps. The
## resulting outline is previewed while drawing; one gesture = one undo step.

var mode := "draw"               # draw | door
var with_floor := true
var with_wall := true
var vision := "solid"            # Model.WALL_PRESETS key of the blocking wall, "" = none
var wall_tpl := {"asset_id": "", "builtin": "stone_wall", "width": 0.0}
var door_preset := "door"        # door | secret | window
var door_width := 1.0            # cells
var floor_layer := "ground"
var wall_layer := "objects"
var merge := true                # merge with touching buildings
var _wall_pal: EdTexturePalette
var _hover_wall: Dictionary = {}
var _alt := false                # ⌥ held: subtract
var _rooms_cache: Array[Dictionary] = []
var _preview: Dictionary = {}


func _init_tool() -> void:
	kind = "shape"
	shape = "rect"
	super._init_tool()
	wall_tpl.merge(EdTexturePalette.recall(id + "_wall", wall_tpl), true)


func action() -> String:
	return I18n.t("Build room")


func _opts(shape_kind: String, rotation: float) -> Dictionary:
	var floor_opts: Dictionary = {}
	for k: String in template:
		if not k in ["kind", "layer", "rotation"]:
			floor_opts[k] = template[k]
	return {
		"kind": shape_kind, "rotation": rotation,
		"floor": floor_opts if with_floor else false,
		"wall": wall_tpl.duplicate(true) if with_wall else false,
		"wall_preset": vision,
		"floor_layer": floor_layer if not ed.layer(floor_layer).is_empty() and MapLayers.can_hold(ed.layer(floor_layer), "shape") else ed.layer_for("shape"),
		"wall_layer": wall_layer if not ed.layer(wall_layer).is_empty() and MapLayers.can_hold(ed.layer(wall_layer), "path") else ed.layer_for("path"),
		"merge": merge,
	}


## Outline polygon of a shape (rect / ellipse corners with rotation, or polygon corners).
func outline_of(shape_kind: String, points: PackedVector2Array, rotation: float = 0.0) -> PackedVector2Array:
	var sh := Model.pattern_shape("", shape_kind)
	sh["points"] = Store.points_arr(points)
	sh["rotation"] = rotation
	return MapItems.polygon("shape", sh, cell())


## All items of the given building groups as [{kind, id}].
func _group_entries(groups: Array) -> Array:
	var out: Array = []
	var want := {}
	for g: Variant in groups:
		want[str(g)] = true
	for k: String in ["shape", "path", "wall"]:
		for it: Variant in ed.arr(k):
			if it is Dictionary and want.has(str(it.get("group", ""))):
				out.append({"kind": k, "id": str(it.get("id", ""))})
	return out


## Create a building from a shape — merged with every building it overlaps or touches (unless
## `merge` is off or there is no floor), or carved out of the overlapped buildings (subtract).
## Returns the created entries [{kind, id}] (one undo step when called outside a gesture).
func build(shape_kind: String, points: PackedVector2Array, rotation: float = 0.0, subtract: bool = false) -> Array:
	var opts := _opts(shape_kind, rotation)
	if subtract:
		var poly := outline_of(shape_kind, points, rotation)
		var groups: Array = []
		for r in EdRooms.overlapping(MapBuild.rooms(doc(), cell()), poly):
			groups.append(str(r["group"]))
		var made: Array = []
		for g: String in groups:
			var e := MapBuild.subtract(doc(), g, poly, cell())
			if not e.is_empty():
				ed.apply_edit(I18n.t("Carve building"), e)
				made.append_array(e.get("rooms", []))
		if groups.is_empty():
			App.toast(I18n.t("Nothing to carve: draw over a building."))
		return _group_entries(made)
	if merge and with_floor:
		var edit := MapBuild.add_room(doc(), points, cell(), opts)
		if edit.is_empty():
			return []
		ed.apply_edit(action(), edit)
		return _group_entries(edit.get("rooms", []))
	var parts := MapBuild.building(points, opts)
	var list: Array = []
	for e: Dictionary in parts:
		list.append({"kind": e["kind"], "item": e["data"]})
	if list.is_empty():
		return []
	ed.add_items(action(), list, false)
	var out: Array = []
	for e: Dictionary in list:
		out.append({"kind": e["kind"], "id": str(e["item"]["id"])})
	return out


func finalize(d: Dictionary) -> void:
	var pts := MapItems.points(d)
	var sk := str(d.get("kind", "rect"))
	var rot := Store.f(d.get("rotation", 0.0))
	# the preview floor is replaced by the real parts inside the same undo step
	ed.remove_items(action(), [{"kind": "shape", "id": str(d["id"])}])
	var made := build(sk, pts, rot, _alt)
	ed.hist.commit()
	_preview = {}
	_alt = false
	ed.select(made)


func add_shape(shape_kind: String, points: PackedVector2Array, extra: Dictionary = {}) -> String:
	if not _valid(shape_kind, points):
		return ""
	cancel()
	if iso_box(shape_kind):   # iso-fix: a box on the floor (see EdShapeTool.iso_box)
		points = box_outline(shape_kind, points[0], points[1])
		shape_kind = "polygon"
	ed.hist.begin(action())
	var made := build(shape_kind, points, Store.f(extra.get("rotation", 0.0)), bool(extra.get("subtract", false)))
	ed.hist.commit()
	ed.select(made)
	return str(made[0]["id"]) if not made.is_empty() else ""


func select_entries(hit: Dictionary) -> Array:
	var g := ed.group_members(str(hit["kind"]), str(hit["id"]))
	return g if not g.is_empty() else [hit]


func edit_item() -> Dictionary:
	return {}      # parts are edited with the select tool / their own tools

# ---------------------------------------------------------------- doors

func _wall_at(p: Vector2) -> Dictionary:
	for h in view.pick(p, ["wall"], {"tolerance": 12.0}):
		var w := ed.find("wall", str(h["id"]))
		if int(w.get("door", 0)) == Model.DOOR_NONE and str(w.get("preset", "")) != "window":
			var ns := EdOps.nearest_segment(EdOps.pts(w), bool(w.get("closed", false)), p)
			return {"wall": str(h["id"]), "point": ns["point"]}
	return {}


## Cut a door / window (door_preset, door_width) into the wall under `p`. Returns the door id.
func add_door(p: Vector2) -> String:
	var hit := _wall_at(p)
	if hit.is_empty():
		return ""
	var dt: EdTool = ed.get_tool("door")
	var keep := [dt.get("preset"), dt.get("default_width")]
	dt.set("preset", door_preset)
	dt.set("default_width", door_width)
	var q: Vector2 = hit["point"]
	var did := str(dt.call("cut", str(hit["wall"]), q, q))
	dt.set("preset", keep[0])
	dt.set("default_width", keep[1])
	return did


func on_press(p: Vector2, m: Dictionary) -> void:
	if mode == "door" and _id.is_empty():
		if add_door(p).is_empty():
			App.toast(I18n.t("Click on a wall to place the door."))
		return
	if mod(m, "cmd") and _id.is_empty():
		var hit := view.pick_first(p, ["shape", "path", "wall"])
		if hit.is_empty():
			ed.clear_selection()
		else:
			ed.select(select_entries(hit))
			_moving = ed.begin_move(p)
		return
	if _id.is_empty():
		_rooms_cache = MapBuild.rooms(doc(), cell())
		_preview = {}
	_alt = mod(m, "alt")
	super.on_press(p, m)
	_sync_alt()


func on_move(p: Vector2, m: Dictionary) -> void:
	if mode == "door" and _id.is_empty():
		_hover_wall = _wall_at(p)
		redraw()
		return
	if _alt != mod(m, "alt") and not _id.is_empty():
		_alt = mod(m, "alt")
		ed.refresh_hint()
	super.on_move(p, m)
	_sync_alt()


func on_release(p: Vector2, m: Dictionary) -> void:
	if not _id.is_empty():
		_alt = mod(m, "alt")
	super.on_release(p, m)


## Live preview while drawing: the floor of the shape under construction is hidden in subtract mode
## (it is a real item in the document), the merged / carved outline is drawn on top.
func _sync_alt() -> void:
	if _id.is_empty():
		_preview = {}
		return
	var d := ed.find("shape", _id)
	if d.is_empty():
		return
	var want := 0.0 if _alt else Store.f(template.get("opacity", 1.0), 1.0)
	if not is_equal_approx(Store.f(d.get("opacity", 1.0), 1.0), want):
		_ensure_open()
		d["opacity"] = want
		view.update_item("shape", _id)
	var poly := MapItems.polygon("shape", d, cell())
	if poly.size() >= 3 and absf(MapGeo.polygon_area(poly)) > 4.0 and (merge or _alt):
		_preview = EdRooms.preview(_rooms_cache, poly, _alt)
	else:
		_preview = {}
	redraw()


func cancel() -> bool:
	_preview = {}
	_alt = false
	return super.cancel()


func hint() -> String:
	if mode == "door":
		return I18n.t("Click on a wall of a building to cut the door / window into it")
	if _alt and not _id.is_empty():
		return I18n.t("⌥ subtract: the shape is carved out of the buildings it overlaps · release ⌥ to add")
	if _id.is_empty():
		return I18n.t("Drag a room (or click the corners of a polygon) — floor, wall and vision wall are created together · touching buildings merge · ⌥ carves · ⌘click selects a building")
	return super.hint()


func draw(ci: MapDrawNode) -> void:
	if mode == "door":
		if not _hover_wall.is_empty():
			draw_handle(ci, _hover_wall["point"], Color("#c9854a"), 6.0, true)
		return
	super.draw(ci)
	if not _id.is_empty() and with_wall and not _alt:
		var d := ed.find("shape", _id)
		var poly := MapItems.polygon("shape", d, cell())
		if poly.size() >= 3:
			draw_path(ci, poly, Color(0.1, 0.08, 0.06, 0.85), 4.0, true)
			draw_path(ci, poly, Color(AppTheme.ACCENT, 0.9), 1.4, true)
	_draw_preview(ci)


## Merged outline (accent) / carved area (red) of the gesture in progress.
func _draw_preview(ci: MapDrawNode) -> void:
	if _preview.is_empty() or _id.is_empty():
		return
	var n := int(_preview.get("count", 0))
	var outs: Array = _preview.get("outlines", [])
	if _alt:
		var poly := MapItems.polygon("shape", ed.find("shape", _id), cell())
		fill_poly(ci, poly, Color(AppTheme.DANGER, 0.22))
		draw_path(ci, poly, AppTheme.DANGER, 2.0, true)
		for o: PackedVector2Array in outs:
			draw_path(ci, o, Color(0.07, 0.07, 0.09, 0.85), 6.0, true)
			draw_path(ci, o, AppTheme.ACCENT, 3.0, true)
		draw_label(ci, _cur + Vector2(0, 26) * px(), ((I18n.t("Carves %d buildings") % n) if n != 1 else I18n.t("Carves 1 building")) if n > 0 else I18n.t("Nothing to carve"), AppTheme.DANGER)
		return
	if n <= 0:
		return
	for old: PackedVector2Array in _preview.get("holes", []):
		for i in old.size():
			draw_dashed(ci, old[i], old[(i + 1) % old.size()], Color(AppTheme.DANGER, 0.85), 2.0, 8.0)
	for o: PackedVector2Array in outs:
		draw_path(ci, o, Color(0.07, 0.07, 0.09, 0.85), 6.0, true)
		draw_path(ci, o, AppTheme.ACCENT, 3.0, true)
	draw_label(ci, _cur + Vector2(0, 26) * px(), (I18n.t("Merges with %d buildings") % n) if n != 1 else I18n.t("Merges with 1 building"), AppTheme.ACCENT)

# ---------------------------------------------------------------- options

func build_options(box: VBoxContainer) -> void:
	opt_chips(box, "mode", [[I18n.t("Build"), "draw"], [I18n.t("Door / window"), "door"]], func() -> void:
		cancel()
		ed.rebuild_options())
	if mode == "door":
		opt_title(box, I18n.t("Opening"))
		opt_chips(box, "door_preset", [[I18n.t("Door"), "door"], [I18n.t("Secret door"), "secret"], [I18n.t("Window"), "window"]])
		var sp := UI.spin(0.25, 6.0, 0.25, door_width, func(v: float) -> void: door_width = v, I18n.t(" cells"))
		box.add_child(UI.form_row(I18n.t("Width"), sp, 92))
		opt_note(box, I18n.t("The vision wall is split into wall – door – wall. Doors can be opened and locked in play; the wall art stays continuous."))
		return
	opt_shapes(box, [[I18n.t("Rectangle"), "rect"], [I18n.t("Polygon"), "polygon"], [I18n.t("Ellipse"), "ellipse"]])
	var floor_box := UI.vbox([], 6)
	floor_box.add_child(UI.check(I18n.t("Create a floor"), with_floor, func(on: bool) -> void: with_floor = on))
	_form = EdForm.new()
	_form.bind_dict(template, _on_form_change)
	_form.texture(["pattern", "terrain", "texture"], ["pattern", "terrain"])
	_form.spin(I18n.t("Tile size"), "tile_cells", 0.0, 60.0, 0.25, I18n.t(" cells")).tooltip_text = I18n.t("0 = natural size of the texture")
	_form.slider(I18n.t("Tex. rotation"), "tex_rotation", 0.0, 360.0, 5.0)
	_form.color(I18n.t("Tint"), "tint")
	floor_box.add_child(_form)
	box.add_child(UI.fold(I18n.t("Floor"), floor_box, true))
	var wall_box := UI.vbox([], 6)
	wall_box.add_child(UI.check(I18n.t("Create visible walls"), with_wall, func(on: bool) -> void: with_wall = on))
	_wall_pal = EdTexturePalette.create(["wall", "path"], ["wall", "path"], wall_tpl, func(src: Dictionary) -> void:
		wall_tpl.merge(src, true)
		EdTexturePalette.remember(id + "_wall", wall_tpl))
	wall_box.add_child(_wall_pal)
	var wf := EdForm.new()
	wf.bind_dict(wall_tpl)
	wf.spin(I18n.t("Thickness"), "width", 0.0, 4.0, 0.05, I18n.t(" cells")).tooltip_text = I18n.t("0 = natural width of the texture")
	wall_box.add_child(wf)
	var vis := UI.option(EdForms.wall_preset_items(I18n.t("No vision wall")), vision, func(v: Variant) -> void: vision = str(v))
	wall_box.add_child(UI.form_row(I18n.t("Blocks like"), vis, 92))
	box.add_child(UI.fold(I18n.t("Walls"), wall_box, true))
	box.add_child(UI.check(I18n.t("Merge with touching buildings"), merge, func(on: bool) -> void: merge = on))
	opt_note(box, I18n.t("Drawn over or against another building, the floors join and the walls inside disappear (doors on the outline stay). Hold ⌥ while drawing to carve the shape out of the buildings below."))
	opt_note(box, I18n.t("Floor, wall art and vision wall form a group: one click selects the building, ⌥click a single part. Cut doors with the “Door / window” mode."))
