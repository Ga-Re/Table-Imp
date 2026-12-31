class_name EdMapPanel
extends ScrollContainer
## The content of the "Map settings" window (EdMapSettings, scene-editor package P1; the dock tab "Map" of wave 7 before):
## all properties of the map in headed sections, one scroll, the window's navigation jumps to them (reveal) —
##   background  "Map image"          map image / video map from the library (picker, import, drag & drop), fit mode,
##                                    image px per cell, offset, scale, rotation 0/90/180/270, opacity, lock, map size from
##                                    image, remove; wave 11 (fiteditor, M11): "Align map …" (the 3-step alignment tool,
##                                    EdFit) + "Apply the picture's alignment"; the colour behind the images
##   grid        "Grid"               type, cell size + unit, offset, look (colour, opacity, line width), the map's own
##                                    "Show grid", show on the TV, snapping, reset (arrow-key fine tuning: grid tool)
##   trace       "Trace image"        reference pictures to trace (GM only, never exported): add, opacity, above / below,
##                                    position, lock, fit, edit on the map (trace tool), remove
##   size        "Size & levels"      name, size (resize dialog with anchor), time of day, ground (footsteps), the levels (switch, add, manage)
##   tv          "TV"                 the physical cell size this map gets on the calibrated player display + calibration
##   sounds      "Background sounds"  sounds of the map (volume, loop, fades, random interval, on / off, preview)
## Every change is one undo step (rapid slider / spin edits merge). Values are read back from the document after
## undo / redo (rows look their entries up by id). Logic is public for tests: set_background, set_fit, set_bg,
## size_from_background, remove_background, add_sound, set_sound, remove_sound, add_trace, remove_trace.

## Section keys in their order, with title, icon and one line of explanation (English sources).
## P8: grid fields that change what the grid LOOKS like (editing one shows the quick bar's hidden view grid again).
const GRID_LOOK: PackedStringArray = ["type", "px", "offset", "color", "opacity", "line_width"]
const SECTIONS: Array = [
	["background", "Map image", "image", "The picture you build walls, terrain and assets on."],
	["grid", "Grid", "grid-3x3", "How the play grid lies over the map image."],
	["trace", "Trace image##section", "pencil", "A template to trace walls and paths. Only you see it; it is never exported."],
	["size", "Size & levels", "layers", "How big the map is and which floors it has."],
	["tv", "TV", "tv", "How big one cell is on the player display."],
	["sounds", "Background sounds", "volume-2", "Sounds of this map that play in every scene on it."],
]
## Section keys of earlier versions.
const ALIASES := {"general": "size"}

var ed: MapEditorView
var _box: VBoxContainer
var _sig := "-"
var _stale := true
var _forms: Array[EdForm] = []
var _refresh: Array[Callable] = []
var _tv_main: Label
var _tv_details: Label
var _tv_note: Label
var _tv_btn: Button
var _preview: AudioStreamPlayer
var _preview_entry := ""                 # map sound entry id being previewed
var _preview_token := 0
var _sections: Dictionary = {}           # section key -> fold (VBoxContainer from UI.fold)
var _name_edit: LineEdit
var _ppc_edit: LineEdit
var _detecting: Dictionary = {}           # asset id -> true while the library detects its grid (wave 8)


func setup(p_ed: MapEditorView) -> void:
	ed = p_ed
	ed.doc_changed.connect(_on_doc_changed)
	ed.map_opened.connect(func(_id: String) -> void: _queue_rebuild())
	ed.scene_opened.connect(func(_id: String) -> void: _queue_rebuild())   # wave 12 (overlay): scene mode locks
	visibility_changed.connect(_on_visibility)
	Play.tv_changed.connect(func() -> void:
		if is_visible_in_tree():
			_update_tv())


func _ready() -> void:
	SoftEdge.on(self)
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_box = UI.vbox([], 10)
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var m := UI.margin(_box, 12)
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(m)
	_preview = AudioStreamPlayer.new()
	_preview.finished.connect(func() -> void:
		_preview_entry = ""
		_run_refresh())
	add_child(_preview)


func _exit_tree() -> void:
	stop_preview()


func _on_visibility() -> void:
	if is_visible_in_tree():
		if _stale or _signature() != _sig:
			rebuild()
		else:
			refresh()
	else:
		stop_preview()


func _queue_rebuild() -> void:
	_stale = true
	if is_visible_in_tree():
		rebuild.call_deferred()


func _signature() -> String:
	if ed == null or ed.doc.is_empty():
		return ""
	var bg := MapProps.background(ed.doc)
	var ids := PackedStringArray()
	for e: Variant in ed.doc.get("map_sounds", []):
		if e is Dictionary:
			ids.append(str((e as Dictionary).get("id", "")))
	var traces := PackedStringArray()
	for t: Variant in ed.arr("trace"):
		if t is Dictionary:
			traces.append(str((t as Dictionary).get("id", "")))
	var lv := PackedStringArray()
	for l: Variant in MapLevels.list(ed.doc):
		if l is Dictionary:
			lv.append(str((l as Dictionary).get("id", "")) + ":" + str((l as Dictionary).get("name", "")))
	return "%s|%s:%s|%s|%s|%s@%s" % [ed.edited_map_id() + ("@" + ed.scene.scene_id() if ed.scene.active() else ""), str(bg.get("id", "")), str(bg.get("asset_id", "")), ",".join(ids),
		",".join(traces), ",".join(lv), MapLevels.active_id(ed.doc)]


func _on_doc_changed() -> void:
	if not is_visible_in_tree():
		_stale = true
		return
	if _signature() != _sig:
		_queue_rebuild()
	else:
		refresh()


## Re-read every value from the document (no rebuild).
func refresh() -> void:
	for f in _forms:
		if is_instance_valid(f):
			f.refresh()
	_run_refresh()
	_update_tv()


func _run_refresh() -> void:
	for c in _refresh:
		if c.is_valid():
			c.call()


## A headed section (icon + title, one muted line of explanation, the content).
func _section(key: String, content: Control) -> VBoxContainer:
	var def: Array = []
	for d: Array in SECTIONS:
		if str(d[0]) == key:
			def = d
	var title := UI.h3(I18n.t(str(def[1])) if not def.is_empty() else key)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([UI.icon_rect(str(def[2]) if not def.is_empty() else "circle", 18, AppTheme.ACCENT), title], 8)
	var col := UI.vbox([head], 6)
	if not def.is_empty():
		var sub := UI.muted(I18n.t(str(def[3])), true)
		sub.theme_type_variation = "Small"
		col.add_child(sub)
	col.add_child(UI.margin(content, 0, 0, 4))
	col.name = "Section_" + key
	_sections[key] = col
	return col


## The canonical key of a section ("general" of earlier versions = "size").
static func section_key(key: String) -> String:
	return str(ALIASES.get(key, key))


## Scroll section `key` to the top of the panel (after the layout settled).
func reveal(key: String) -> void:
	if not _sections.has(section_key(key)) or not is_inside_tree():
		return
	await get_tree().process_frame
	var c: Control = _sections.get(section_key(key))
	if c != null and is_instance_valid(c) and c.is_inside_tree():
		scroll_vertical = int(c.get_global_rect().position.y - _box.get_global_rect().position.y)


## Every section is shown (kept for callers of the folding dock tab of earlier versions).
func is_section_open(key: String) -> bool:
	return _sections.has(section_key(key))


## The section whose head is at (or just above) the top of the visible area — the window highlights it.
func section_in_view() -> String:
	var best := ""
	if _box == null:
		return best
	var top := float(scroll_vertical) + UI.s(24)
	for d: Array in SECTIONS:
		var c: Control = _sections.get(str(d[0]))
		if c == null:
			continue
		if best.is_empty() or c.position.y <= top:
			best = str(d[0])
	return best


## Rebuild when stale (the window was hidden while the document changed), else re-read the values.
func ensure_built() -> void:
	if _stale or _signature() != _sig:
		rebuild()
	else:
		refresh()


func rebuild() -> void:
	if _box == null or ed == null:
		return
	_stale = false
	_sig = _signature()
	stop_preview()
	UI.clear(_box)
	_forms.clear()
	_refresh.clear()
	_sections.clear()
	if ed.doc.is_empty():
		return
	_box.add_child(_section("background", UI.vbox([_build_background(), _build_colour()], 10)))
	_box.add_child(_section("grid", _build_grid()))
	_box.add_child(_section("trace", _build_trace()))
	_box.add_child(_section("size", _build_general()))
	_box.add_child(_section("tv", _build_tv()))
	_box.add_child(_section("sounds", _build_sounds()))
	refresh()


func _form(getter: Callable, setter: Callable) -> EdForm:
	var f := EdForm.new()
	f.getter = getter
	f.setter = setter
	f.label_width = 104.0
	_forms.append(f)
	return f

# ================================================================ general

func _build_general() -> Control:
	var v := UI.vbox([], 8)
	_name_edit = UI.line_edit(tr("Name of the map"), str(ed.doc.get("name", "")))
	_name_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_name_edit.text_submitted.connect(func(_t: String) -> void: rename(_name_edit.text))
	_name_edit.focus_exited.connect(func() -> void: rename(_name_edit.text))
	v.add_child(UI.form_row(tr("Name"), _name_edit, 104))
	var size_lbl := UI.label("", "Small")
	size_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	size_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var resize := UI.button(tr("Resize …"), "move", func() -> void: EdDialogs.map_properties(ed), "", tr("Change the map size and choose where the existing content stays"))
	v.add_child(UI.form_row(tr("Size"), UI.vbox([size_lbl, resize], 4), 104))
	# wave 12 (overlay, N3): in a scene the size and the name belong to the map file — greyed out with the reason
	if ed.scene.active():
		resize.disabled = true
		resize.tooltip_text = ed.scene.lock_reason("size")
		_name_edit.editable = false
		_name_edit.tooltip_text = ed.scene.lock_reason("name")
	# integrate (wave 7): map flag read by Play (PlaySky) — the shown level's lighting follows the campaign calendar
	var daylight := UI.check(tr("Follows the campaign calendar"), bool(ed.doc["environment"].get("daylight", false)), func(on: bool) -> void:
		ed.edit_section(tr("Change time of day"), "environment", func() -> void: ed.doc["environment"]["daylight"] = on, "map:daylight"))
	daylight.tooltip_text = tr("In Play, levels open to the sky get the light of the in-game time of day and the weather; the darkness set here stays the minimum")
	daylight.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	daylight.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(UI.form_row(tr("Time of day"), daylight, 104))
	_refresh.append(func() -> void:
		daylight.set_pressed_no_signal(bool(ed.doc["environment"].get("daylight", false))))
	v.add_child(UI.form_row(I18n.t("Ground##surface"), _build_ground(), 104))
	v.add_child(UI.form_row(I18n.t("Flames##map"), _build_fire_view(), 104))
	_refresh.append(func() -> void:
		var gp := maxf(1.0, Store.f(ed.doc["grid"].get("px", 100.0), 100.0))
		var s := Store.v2(ed.doc.get("size", [0, 0]))
		size_lbl.text = tr("%s × %s cells · %d × %d px") % [EdOps.num(s.x / gp, 0.1), EdOps.num(s.y / gp, 0.1), int(s.x), int(s.y)]
		if not _name_edit.has_focus() and _name_edit.text != str(ed.doc.get("name", "")):
			_name_edit.text = str(ed.doc.get("name", "")))
	v.add_child(_build_levels())
	return v


## Where the flames of this level are looked at from (MapFlame.VIEWS).
func _build_fire_view() -> Control:
	var list: Array = [[I18n.t("Like the grid##fire"), ""]] + MapFlame.VIEWS.keys().map(func(k: String) -> Array: return [I18n.t(str(MapFlame.VIEW_LABELS[k]) + "##fire"), k])
	var now := func() -> String:
		var v := str(ed.doc["environment"].get("fire_view", ""))
		return v if MapFlame.VIEWS.has(v) else ""
	var o := UI.option(list, now.call(), func(v: Variant) -> void:
		if str(v) != now.call():
			ed.edit_section(I18n.t("Change view of the flames"), "environment", func() -> void: ed.doc["environment"]["fire_view"] = str(v)))
	o.name = "MapFireView"
	o.clip_text = true
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.tooltip_text = I18n.t("Where fires, torches and candles are looked at from: straight from above, or with flames that rise towards the top of the picture – for tilted and isometric maps. “Like the grid”: from above, on an isometric grid isometric. An asset can have a view of its own.")
	_refresh.append(func() -> void: UI.option_select(o, now.call()))
	return o


## What figures walk on where neither a texture nor a prepared picture says it (GroundMap): the shown level's ground.
func _build_ground() -> Control:
	var o := UI.option(LibGroundsPanel.choices(I18n.t("Not set##ground"), GroundMap.map_ground(ed.doc)), GroundMap.map_ground(ed.doc), set_ground)
	o.name = "MapGround"
	o.clip_text = true
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.tooltip_text = I18n.t("Counts on this level wherever neither a floor texture nor the prepared map picture says what the ground is. It decides how steps sound in Play.")
	var fill := func() -> void:
		var now := GroundMap.map_ground(ed.doc)
		if str(UI.option_value(o)) != now:
			UI.option_set_items(o, LibGroundsPanel.choices(I18n.t("Not set##ground"), now), now)
	_refresh.append(fill)
	var edit := UI.icon_button("footprints", I18n.t("Grounds & footsteps …"), func() -> void:
		LibGroundsPanel.open_dialog(self, GroundMap.map_ground(ed.doc), func() -> void:
			if is_instance_valid(o) and ed != null and not ed.doc.is_empty():
				UI.option_set_items(o, LibGroundsPanel.choices(I18n.t("Not set##ground"), GroundMap.map_ground(ed.doc)), GroundMap.map_ground(ed.doc))), 16)
	edit.name = "OpenGrounds"
	return UI.hbox([o, edit], 4)


## The ground of the shown level ("" = not set), one undo step.
func set_ground(key: Variant) -> void:
	if str(key) != GroundMap.map_ground(ed.doc):
		ed.edit_section(I18n.t("Change ground of the map"), "environment", func() -> void: GroundMap.set_map_ground(ed.doc, str(key)))


## "Colour behind the map images" (Map image section).
func _build_colour() -> Control:
	var bg := UI.color_button(str(ed.doc["environment"].get("background", "#101114")), func(c: String) -> void:
		ed.edit_section(tr("Change background colour"), "environment", func() -> void: ed.doc["environment"]["background"] = c, "map:bgcolor"))
	var behind := UI.muted(tr("Behind the map images"), true)   # wraps: keeps the window narrow
	behind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_refresh.append(func() -> void: bg.color = Store.color(ed.doc["environment"].get("background", "#101114")))
	return UI.form_row(tr("Colour"), UI.hbox([bg, behind], 8), 104)


## The levels of the map: click = show and edit it, add one above, manage them (Layers tab of the dock).
func _build_levels() -> Control:
	var v := UI.vbox([], 4)
	v.name = "Levels"
	v.add_child(UI.label(tr("Levels").to_upper(), "Small"))
	var cur := MapLevels.active_id(ed.doc)
	var levels := MapLevels.list(ed.doc)
	for i in range(levels.size() - 1, -1, -1):
		var lid := str((levels[i] as Dictionary).get("id", ""))
		var b := UI.button(MapLevels.level_label(ed.doc, lid), "layers", func() -> void: ed.levels.switch_level(lid), "Flat", tr("Show and edit this level"))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := UI.hbox([b], 6)
		if lid == cur:
			b.add_theme_color_override("font_color", AppTheme.ACCENT)
			row.add_child(UI.label(tr("being edited"), "Small"))
		v.add_child(row)
	var add := UI.button(tr("Add level"), "plus", func() -> void: ed.levels.add_level("", true), "", tr("Add an empty level above the active one"))
	add.name = "AddLevel"
	var why := ed.scene.lock_reason("levels")
	if not why.is_empty():
		add.disabled = true
		add.tooltip_text = why
	v.add_child(UI.flow([add, UI.button(tr("Manage levels …"), "layers", func() -> void: ed.levels.show_manager(), "Flat", tr("Rename, order, duplicate and delete levels in the Layers tab"))], 6))
	return v

# ================================================================ trace images

func _trace_tool() -> EdTool:
	return ed.get_tool("trace")


## Adds a trace image (library image) fitted into the map. Returns its id ("" = refused).
func add_trace(asset_id: String) -> String:
	var t := _trace_tool()
	return str(t.call("add_trace", asset_id)) if t != null and not asset_id.is_empty() else ""


func remove_trace(trace_id: String) -> void:
	if not ed.find("trace", trace_id).is_empty():
		ed.remove_items(tr("Remove trace image"), [{"kind": "trace", "id": trace_id}])


func _build_trace() -> Control:
	var v := UI.vbox([], 8)
	var add := UI.button(tr("Choose image …"), "image-plus", func() -> void:
		AssetPicker.pick(ed, {"kind": "image"}, func(item: Dictionary) -> void:
			if not item.is_empty():
				add_trace(str(item.get("id", ""))), tr("Choose a trace image")), "", tr("Add a reference image from the library (import possible in the dialog)"))
	add.name = "AddTrace"
	var traces := ed.arr("trace")
	if traces.is_empty():
		v.add_child(UI.muted(tr("No trace image yet."), true))
	for t: Variant in traces:
		if not (t is Dictionary):
			continue
		var tid := str((t as Dictionary).get("id", ""))
		var f := _form(func(path: String) -> Variant: return EdForm.get_value(ed.find("trace", tid), path),
			func(path: String, value: Variant) -> void:
				ed.edit(tr("Change trace image"), [{"kind": "trace", "id": tid}], func(d: Dictionary) -> void: EdForm.set_value(d, path, value), "trace:%s:%s" % [tid, path]))
		EdForms.trace(f)
		var btns := UI.flow([
			UI.button(tr("Edit on the map"), "move", func() -> void:
				ed.select([{"kind": "trace", "id": tid}])
				ed.set_tool("trace"), "", tr("Move it with the mouse, scale it at its corners (trace tool)")),
			UI.button(tr("Fit to map"), "maximize", func() -> void:
				var tool := _trace_tool()
				if tool != null:
					ed.edit(tr("Fit trace image"), [{"kind": "trace", "id": tid}], func(d: Dictionary) -> void: tool.call("fit_item", d))),
			UI.button(tr("Remove"), "trash-2", func() -> void: remove_trace(tid)),
		], 6)
		var card := UI.panel(UI.margin(UI.vbox([f, btns], 6), 8), "Inset")
		card.name = "Trace_" + tid
		v.add_child(card)
	v.add_child(UI.flow([add], 6))
	return v


## "Map size from image" (wave 12, overlay: greyed out with the reason in a scene, N3).
func _size_btn() -> Button:
	var b := UI.button(tr("Map size from image"), "maximize", func() -> void: size_from_background(), "", tr("The map gets exactly the size of the (rotated, scaled) picture; content stays on the picture"))
	if ed.scene.active():
		b.disabled = true
		b.tooltip_text = ed.scene.lock_reason("size")
	return b


func rename(text: String) -> void:
	if ed.scene.active():
		return
	var t := text.strip_edges()
	if t.is_empty() or t == str(ed.doc.get("name", "")):
		return
	ed.edit_section(tr("Rename map"), "name", func() -> void: ed.doc["name"] = t)

# ================================================================ background image

## Natural size of a placed image in map px at scale 1 (loaded texture, else library meta, else a guess).
static func natural_size(p_ed: MapEditorView, img: Dictionary) -> Vector2:
	var n := p_ed.view.get_item_node("image", str(img.get("id", "")))
	if n is MapImage:
		return (n as MapImage).get_size()
	var s := MapAssets.image_size(str(img.get("asset_id", "")))
	return s if s.x > 0.0 and s.y > 0.0 else Vector2(1000, 700)


## Inside an open transaction: re-apply the background's fit mode (touches the image and, if needed, the grid).
static func refit(p_ed: MapEditorView, img: Dictionary, mode: String = "") -> bool:
	if img.is_empty():
		return false
	var m := mode if not mode.is_empty() else str(img.get("fit", "free"))
	var item := Library.get_item(str(img.get("asset_id", "")))
	var ppc := MapProps.image_ppc(img, item)
	if m in ["grid", "image"] and ppc < 1.0:
		return false
	# fitcore (wave 11): per-axis picture cells (alignment record / the image's own ppc_y) survive the fit
	var res := MapProps.fit(p_ed.doc, img, natural_size(p_ed, img), m, ppc, MapProps.image_ppc_y(img, item))
	p_ed.hist.touch("image", str(img["id"]))
	for k: String in res["image"]:
		img[k] = res["image"][k]
	var g: Dictionary = res["grid"]
	if not g.is_empty():
		p_ed.hist.touch_section("grid")
		for k: String in g:
			p_ed.doc["grid"][k] = g[k]
		p_ed.view.update_grid()
	p_ed.view.update_item("image", str(img["id"]))
	return true


## The grid changed (cell size / calibration, inside an open transaction): a background in "image follows
## grid" mode follows it.
static func follow_grid(p_ed: MapEditorView) -> void:
	var bg := MapProps.background(p_ed.doc)
	if not bg.is_empty() and str(bg.get("fit", "free")) == "image":
		refit(p_ed, bg, "image")


func background() -> Dictionary:
	return MapProps.background(ed.doc)


## Use a library image / video as the map's background (one undo step). Replaces the picture of an existing
## background (its settings stay) or adds a new one at the bottom of the first layer. An otherwise empty map
## takes the picture's size (and its grid, if the file declares one). Returns the image id ("" = not usable).
func set_background(asset_id: String) -> String:
	var item := Library.get_item(asset_id)
	if not str(item.get("kind", "")) in ["image", "video"]:
		return ""
	var bg := background()
	ed.hist.begin(tr("Set background image"))
	var id := ""
	var auto_grid := {}
	if not bg.is_empty():
		id = str(bg["id"])
		ed.hist.touch("image", id)
		bg["asset_id"] = asset_id
		bg["background"] = true
		bg["ppc"] = 0.0
		bg["grid_origin"] = [0.0, 0.0]
		bg.erase("ppc_y")   # fitcore (wave 11): per-axis cells belong to the old picture
		if MapFit.has_align(item):
			bg["grid_origin"] = Store.arr(MapFit.offset(MapFit.record(item)))
		if str(item.get("kind", "")) == "video" and not bg.has("video_audio"):
			bg["video_audio"] = false
		ed.view.update_item("image", id)
		if not refit(ed, bg) or str(bg.get("fit", "free")) == "free":
			_place_aligned(bg, item)
	else:
		# wave 12 (overlay, N3): a scene never resizes its map — a picture is placed, not wrapped
		var empty := ed.arr("wall").is_empty() and ed.arr("object").is_empty() and ed.arr("image").is_empty() and not ed.scene.active()
		var img := Model.map_image(asset_id)
		img["background"] = true
		var layers: Array = ed.doc.get("layers", [])
		if not layers.is_empty():
			img["layer"] = str((layers[0] as Dictionary).get("id", "ground"))
		if str(item.get("kind", "")) == "video":
			img["video_audio"] = false
		id = str(img["id"])
		ed.hist.touch("image", id)
		ed.arr("image").insert(0, img)
		if ed.arr("image").size() > 1:
			ed.view.rebuild()   # drawn below the other images of the layer
		else:
			ed.view.add_item("image", id)
		var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
		var size := Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
		if empty and size.x >= 64.0 and size.y >= 64.0 and MapFit.has_align(item):
			# fitcore (wave 11): the picture's alignment record makes the map (grid type, per-axis cells, offset)
			ed.hist.touch_section("size")
			ed.hist.touch_section("grid")
			ed.doc["size"] = [size.x, size.y]
			MapFit.wrap_doc(ed.doc, item, img, {"visible": bool(ed.doc["grid"].get("visible", true))})
			ed.view.update_size()
			ed.view.update_grid()
			ed.view.update_item("image", id)
		elif not empty and MapFit.has_align(item):
			_place_aligned(img, item)
		elif empty and size.x >= 64.0 and size.y >= 64.0:
			ed.hist.touch_section("size")
			ed.doc["size"] = [size.x, size.y]
			ed.view.update_size()
			var gp := MapProps.item_ppc(item)
			var est := MapProps.item_ppc_estimate(item)
			# integrate (wave 8): a recognised HEX picture whose detection finished before it became the background
			# must not get a square grid of the hex size (the toast says "no square grid is applied")
			var hex_only := gp < 8.0 and not MapProps.item_hex_type(item).is_empty()
			if hex_only:
				if not Library.needs_grid_detection(asset_id):
					App.toast(_estimate_text(item), "warning")
			elif gp >= 8.0 or est >= 8.0:
				# a known cell size (file name / pack / confident detection) is used as is; an estimate only as a
				# start value. wave 8: the grid goes through the picture's detected grid crossing.
				var use := gp if gp >= 8.0 else est
				var o := MapProps.wrap_offset(MapProps.item_grid_origin(item), use)
				ed.hist.touch_section("grid")
				ed.doc["grid"]["px"] = use
				ed.doc["grid"]["offset"] = [snappedf(o.x, 0.01), snappedf(o.y, 0.01)]
				ed.view.update_grid()
				auto_grid = {"px": use, "offset": ed.doc["grid"]["offset"].duplicate()}
				if gp < 8.0 and not Library.needs_grid_detection(asset_id):
					App.toast(_estimate_text(item), "warning")
			elif Library.needs_grid_detection(asset_id):
				auto_grid = {"px": Store.f(ed.doc["grid"].get("px", 100.0), 100.0), "offset": Store.arr(Store.v2(ed.doc["grid"].get("offset", [0, 0])))}
		if empty and size.x >= 64.0 and size.y >= 64.0:
			_add_prepared_walls(item, img)
	ed.hist.commit()
	_watch_detection(asset_id, auto_grid)
	ed.offer_align.call_deferred(id)   # wave 11 (fiteditor, M4): offer the alignment tool for the new background
	return id


## The walls and doors prepared on the picture (MapPrep), inside the open undo step: only for a map that was empty. Another
## level may show the same picture: its wall ids are not used twice.
func _add_prepared_walls(item: Dictionary, img: Dictionary) -> void:
	var taken := {}
	for lv: Dictionary in LibAlignUpdate.levels_of(ed.doc):
		for w: Variant in (lv["data"] as Dictionary).get("walls", []):
			if w is Dictionary:
				taken[str((w as Dictionary).get("id", ""))] = true
	var walls := MapPrep.build_walls(item, img, taken, str(ed.doc.get("active_level", "")))
	if walls.is_empty():
		return
	for w: Dictionary in walls:
		ed.hist.touch("wall", str(w["id"]))
	ed.arr("wall").append_array(walls)
	MapPrep.mark_seen(img, item)         # (the picture itself is new in this undo step)
	ed.view.add_items("wall", walls)


## fitcore (wave 11): a picture with an alignment record lands on the map lattice (per-axis cells, its offset) when the
## map's grid type fits it — inside the open transaction. Without a record / on another grid type nothing changes.
func _place_aligned(img: Dictionary, item: Dictionary) -> void:
	if not MapFit.has_align(item):
		return
	var rec := MapFit.record(item)
	if not MapFit.supported(ed.doc.get("grid", {}), rec, img):
		return
	ed.hist.touch("image", str(img["id"]))
	if MapFit.place(img, natural_size(ed, img), rec, ed.doc["grid"]):
		ed.view.update_item("image", str(img["id"]))


## Toast text for a cell size that is not known (estimate or "please check").
func _estimate_text(item: Dictionary) -> String:
	var st := MapProps.grid_status(item)
	var note := MapProps.grid_note_text(str(st.get("note", "")))   # mapgap-fix: tiles / small cells / floor pattern
	var tail := (" " + I18n.t(note)) if not note.is_empty() else ""
	if not MapProps.item_hex_type(item).is_empty():
		# mapgap-fix r2: the value is the hex size the detector measured, not a size guess
		return tr("A hex grid (%s px per hex) was found in the picture, so no square grid is applied. Click “Use hex grid” in Map settings › Map image or fit it with “Align map …”.") % EdOps.num(float(st["px"]), 0.1)
	if str(st["state"]) == "check":
		return tr("The grid (%s px per cell) was detected in the picture but is not certain – please check it once with “Align map …”.") % EdOps.num(float(st["px"]), 0.1) + tail
	return tr("The grid (%s px per cell) is only estimated from the image size – fit it with “Align map …”.") % EdOps.num(float(st["px"]), 0.1) + tail


## Wave 8 (mapgap): a picture chosen as background gets its grid detected (worker thread, cached in the
## library). While it runs the info line says "detecting the grid …". When the result is there and the user has
## not touched the grid that set_background put in (`auto_grid` {px, offset}; {} = none), the detected grid is
## applied as its own undo step; a background in "grid" / "image" fit mode is fitted with the now known cell size.
func _watch_detection(asset_id: String, auto_grid: Dictionary) -> void:
	if not Library.needs_grid_detection(asset_id):
		return
	_detecting[asset_id] = true
	_run_refresh()
	var map_id := ed.edited_map_id() + "@" + ed.scene.scene_id()
	Library.request_grid_detection(asset_id, func(_id: String, _meta: Dictionary) -> void:
		_detecting.erase(asset_id)
		if not is_instance_valid(self) or ed == null or ed.edited_map_id() + "@" + ed.scene.scene_id() != map_id:
			return
		apply_detection(asset_id, auto_grid)
		_run_refresh())


## Use a finished grid detection of the background picture (public for tests). Returns true if the map changed.
func apply_detection(asset_id: String, auto_grid: Dictionary = {}) -> bool:
	var bg := background()
	if bg.is_empty() or str(bg.get("asset_id", "")) != asset_id:
		return false
	var item := Library.get_item(asset_id)
	var st := MapProps.grid_status(item)
	var state := str(st["state"])
	var px := float(st["px"])
	if px < 8.0 or Store.f(bg.get("ppc", 0.0)) >= 1.0:
		return false
	var g: Dictionary = ed.doc["grid"]
	var untouched := not auto_grid.is_empty() and absf(Store.f(g.get("px", 0.0)) - Store.f(auto_grid["px"])) < 0.001 \
		and Store.v2(g.get("offset", [0, 0])).distance_to(Store.v2(auto_grid["offset"])) < 0.001 \
		and MapProps.is_right_angle(Store.f(bg.get("rotation", 0.0)))
	var fit := str(bg.get("fit", "free"))
	if untouched and state in ["detected", "check"]:
		ed.hist.begin(tr("Use the detected grid"))
		ed.hist.touch_section("grid")
		var placed := bg.duplicate()
		placed["grid_origin"] = Store.arr(MapProps.item_grid_origin(item))
		var cell := px * MapProps.map_axis_factor(bg).x
		var o := MapProps.wrap_offset(MapProps.origin_on_map(placed, px), cell)
		g["px"] = snappedf(cell, 0.01)
		g["offset"] = [snappedf(o.x, 0.01), snappedf(o.y, 0.01)]
		ed.view.update_grid()
		ed.notify_section("grid")
		ed.hist.commit()
		if state == "detected":
			App.toast(tr("Grid detected in the picture: %s px per cell.") % EdOps.num(px, 0.1), "success")
		else:
			App.toast(_estimate_text(item), "warning")
		return true
	if state == "detected" and fit in ["grid", "image"] and MapProps.fit_possible(bg, fit):
		ed.hist.begin(tr("Fit background image"))
		var ok := refit(ed, bg, fit)
		ed.hist.commit()
		return ok
	if state != "detected" and not auto_grid.is_empty():
		App.toast(_estimate_text(item), "warning")
	return false


## mapgap-fix r2: can the picture's recognised hex lattice be put on the map? Its offset is measured in picture px:
## only an unrotated picture with a uniform scale maps it 1:1 (otherwise: "Align map …").
static func hex_possible(img: Dictionary) -> bool:
	var f := MapProps.factor(img)
	return MapProps.norm_deg(Store.f(img.get("rotation", 0.0))) == 0.0 and absf(f.x - f.y) < 0.0001


## mapgap-fix r2: the library recognised a hex grid in the background picture (MapProps.item_hex_type; px = hex
## size, origin = lattice offset in picture px): switch the map grid to that hex type, size and position, and store
## the value as the picture's own (like a calibration) – one undo step. Returns true if the map changed.
func use_hex_grid() -> bool:
	var bg := background()
	if bg.is_empty() or not hex_possible(bg):
		return false
	var item := Library.get_item(str(bg.get("asset_id", "")))
	var type := MapProps.item_hex_type(item)
	var st := MapProps.grid_status(item)
	var px := float(st["px"])
	if type.is_empty() or px < 8.0:
		return false
	var anchor: Vector2 = st["origin"]
	var cell := px * MapProps.factor(bg).x
	var off := MapProps.wrap_offset(MapProps.image_xform(bg) * anchor, cell, type)
	ed.hist.begin(tr("Use the hex grid of the picture"))
	ed.hist.touch_section("grid")
	ed.hist.touch("image", str(bg["id"]))
	var g: Dictionary = ed.doc["grid"]
	g["type"] = type
	g["px"] = snappedf(cell, 0.01)
	g["offset"] = [snappedf(off.x, 0.01), snappedf(off.y, 0.01)]
	bg["ppc"] = snappedf(px, 0.01)
	bg["grid_origin"] = [snappedf(anchor.x, 0.01), snappedf(anchor.y, 0.01)]
	ed.view.update_grid()
	ed.view.update_item("image", str(bg["id"]))
	ed.notify_section("grid")
	ed.hist.commit()
	App.toast(tr("Hex grid of the picture applied (%s px per hex) – check it once with “Align map …”.") % EdOps.num(px, 0.1), "success")
	_run_refresh()
	return true


## Change one field of the background (one undo step; rapid edits of the same field merge).
## Paths: opacity, locked, ppc, scale, offset ([x, y] = top-left of the rotated picture), rotation (0/90/180/270),
## video_audio. Manual scale / offset leave the "stretch" / "image" fit modes (→ free); ppc / rotation re-fit.
func set_bg(path: String, value: Variant) -> void:
	var bg := background()
	if bg.is_empty():
		return
	var id := str(bg["id"])
	ed.hist.begin(tr("Change background image"), "mapbg:" + path)
	ed.hist.touch("image", id)
	var nat := natural_size(ed, bg)
	var fit := str(bg.get("fit", "free"))
	match path:
		"offset":
			var o := Store.v2(value)
			var p := MapProps.pos_for_offset(o, MapProps.shown_size(bg, nat), Store.f(bg.get("rotation", 0.0)))
			bg["pos"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
			if fit == "stretch":
				bg["fit"] = "free"
			elif fit == "grid":
				refit(ed, bg, "grid")
		"scale":
			var o := MapProps.offset_of(bg, nat)
			bg["scale"] = clampf(float(value), 0.01, 50.0)
			if fit in ["image", "stretch"]:
				bg["fit"] = "free"
				bg["stretch"] = [1.0, 1.0]
			var p := MapProps.pos_for_offset(o, MapProps.shown_size(bg, nat), Store.f(bg.get("rotation", 0.0)))
			bg["pos"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
			if fit == "grid":
				refit(ed, bg, "grid")
		"rotation":
			# wave 8 (mapgap): any angle. Quarter turns keep the offset (top-left of the bounds) as before; other
			# angles turn the picture around its centre. The grid-aligning fits only exist at right angles.
			var old_deg := Store.f(bg.get("rotation", 0.0))
			var deg := MapProps.norm_deg(float(value))
			var size := MapProps.shown_size(bg, nat)
			if MapProps.is_right_angle(old_deg) and MapProps.is_right_angle(deg):
				var o := MapProps.offset_of(bg, nat)
				deg = float(MapProps.quarter(deg) * 90)
				bg["rotation"] = deg
				var p := MapProps.pos_for_offset(o, size, deg)
				bg["pos"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
			else:
				var centre := MapProps.image_xform(bg) * (nat * 0.5)
				bg["rotation"] = deg
				var p2 := centre - (size * 0.5).rotated(deg_to_rad(deg))
				bg["pos"] = [snappedf(p2.x, 0.01), snappedf(p2.y, 0.01)]
			if fit != "free":
				if MapProps.is_right_angle(deg):
					refit(ed, bg, fit)
				else:
					bg["fit"] = "free"
					bg["stretch"] = Store.arr(Store.v2(bg.get("stretch", [1.0, 1.0]), Vector2.ONE))
		"ppc":
			var ppc_new := maxf(0.0, float(value))
			# mapgap-fix: a typed value keeps the picture's detected / declared grid crossing (image_origin() uses the
			# image's own origin once it has its own px per cell) – copied in the same undo step
			if ppc_new >= 1.0 and Store.f(bg.get("ppc", 0.0)) < 1.0 and Store.v2(bg.get("grid_origin", [0, 0])) == Vector2.ZERO:
				var io := MapProps.item_grid_origin(Library.get_item(str(bg.get("asset_id", ""))))
				if io != Vector2.ZERO:
					bg["grid_origin"] = [snappedf(io.x, 0.01), snappedf(io.y, 0.01)]
			elif ppc_new < 1.0:
				# back to the file's value: an origin that only mirrors the item's one goes with it
				var io2 := MapProps.item_grid_origin(Library.get_item(str(bg.get("asset_id", ""))))
				if Store.v2(bg.get("grid_origin", [0, 0])).distance_to(Vector2(snappedf(io2.x, 0.01), snappedf(io2.y, 0.01))) < 0.001:
					bg["grid_origin"] = [0.0, 0.0]
			bg["ppc"] = ppc_new
			if fit in ["grid", "image"]:
				refit(ed, bg, fit)
		"grid_origin":
			# wave 8: the picture's grid phase typed in (picture px); fits through it are applied again
			var go := Store.v2(value)
			bg["grid_origin"] = [snappedf(go.x, 0.01), snappedf(go.y, 0.01)]
			if fit in ["grid", "image"]:
				refit(ed, bg, fit)
		_:
			bg[path] = value
	ed.view.update_item("image", id)
	ed.hist.commit()


## Switch the fit mode and apply it (one undo step). Returns false (and changes nothing) if the mode needs
## the picture's px per cell and it is unknown.
func set_fit(mode: String) -> bool:
	var bg := background()
	if bg.is_empty() or not mode in MapProps.FIT_MODES:
		return false
	if not MapProps.fit_possible(bg, mode):
		App.toast(fit_refusal(bg), "warning")
		return false
	if mode in ["grid", "image"] and MapProps.image_ppc(bg, Library.get_item(str(bg.get("asset_id", "")))) < 1.0:
		App.toast(tr("The picture's cell size is unknown: enter “Image px per cell” or fit the picture with “Align map …” first."), "warning")
		return false
	ed.hist.begin(tr("Fit background image"))
	ed.hist.touch("image", str(bg["id"]))
	if mode == "free":
		bg["fit"] = "free"
	else:
		refit(ed, bg, mode)
	ed.view.update_item("image", str(bg["id"]))
	ed.hist.commit()
	return true


## Why a grid-aligning fit is not possible at the picture's rotation (wave 8; tooltip + toast).
static func fit_refusal(bg: Dictionary) -> String:
	return I18n.t("Only at 0°, 90°, 180° or 270°: the map grid is not tilted, so it cannot follow the lines of a picture rotated by %s°.") % EdOps.num(MapProps.norm_deg(Store.f(bg.get("rotation", 0.0))), 0.01)


## Set the map size to the (rotated, scaled) background; content keeps its place on the picture (one step).
func size_from_background() -> bool:
	if not ed.scene.allow("size"):
		return false
	var bg := background()
	if bg.is_empty():
		return false
	var nat := natural_size(ed, bg)
	var size := MapProps.map_size_for(bg, nat)
	var o := MapProps.offset_of(bg, nat)
	ed.hist.begin(tr("Map size from image"))
	ed.hist.touch_section("size")
	ed.hist.touch_section("grid")
	if o.round() != Vector2.ZERO:
		for kind: String in MapView.ALL_ARRAYS:
			for it: Variant in ed.arr(kind):
				if it is Dictionary:
					ed.hist.touch(kind, str(it.get("id", "")))
					EdOps.translate_item(kind, it, -o)
		var gp := maxf(1.0, Store.f(ed.doc["grid"].get("px", 100.0), 100.0))
		var go := Store.v2(ed.doc["grid"].get("offset", [0, 0])) - o
		ed.doc["grid"]["offset"] = [snappedf(fposmod(go.x, gp), 0.01), snappedf(fposmod(go.y, gp), 0.01)]
	ed.doc["size"] = [size.x, size.y]
	if str(bg.get("fit", "free")) == "stretch":
		bg["fit"] = "free"
	ed.hist.commit()
	ed.view.rebuild()
	ed.view.fit()
	App.toast(tr("The map is now %d × %d px.") % [int(size.x), int(size.y)], "success")
	return true


func remove_background() -> void:
	var bg := background()
	if bg.is_empty():
		return
	ed.remove_items(tr("Remove background image"), [{"kind": "image", "id": str(bg["id"])}])


func _pick_background() -> void:
	AssetPicker.pick(ed, {"kind": ["image", "video"]}, func(item: Dictionary) -> void:
		if not item.is_empty():
			set_background(str(item.get("id", ""))), tr("Choose a map image or video map"))


func _import_background() -> void:
	var tool_image: EdTool = ed.get_tool("image")
	UI.pick_file(ed, func(path: String) -> void: import_background(path), "open", tool_image.call("image_filters") if tool_image != null else [], tr("Import map image or video"))


## Import a picture / video file through the library and make it the background.
func import_background(path: String) -> void:
	var opts := {} if VideoTools.is_video(path) else {"category": "map_image"}
	ed.import_files(PackedStringArray([path]), func(ids: Array) -> void:
		for id: Variant in ids:
			if not set_background(str(id)).is_empty():
				App.toast(tr("Background image set."), "success")
				return
		App.toast(tr("The file did not contain an image or video."), "warning"), opts)


## Files dropped from Finder while the mouse is over this tab: first picture → background, sounds → map sounds.
func handle_files_dropped(files: PackedStringArray) -> bool:
	var pics: PackedStringArray = []
	var sounds: PackedStringArray = []
	for f in files:
		var ext := f.get_extension().to_lower()
		if ext in ["png", "jpg", "jpeg", "webp", "svg", "bmp", "tga"] or VideoTools.is_video(f):
			pics.append(f)
		elif ext in ["ogg", "mp3", "wav"]:
			sounds.append(f)
	if pics.is_empty() and sounds.is_empty():
		return false
	if not pics.is_empty():
		import_background(pics[0])
	if not sounds.is_empty():
		ed.import_files(sounds, func(ids: Array) -> void:
			for id: Variant in ids:
				add_sound(str(id)), {"kind": "sound", "category": "ambience"})
	return true


## Make `c` accept library items of `kinds` dragged from the asset browser / library.
func _drop_target(c: Control, kinds: Array, on_drop: Callable) -> void:
	c.set_drag_forwarding(Callable(),
		func(_at: Vector2, data: Variant) -> bool: return not _drop_ids(data, kinds).is_empty(),
		func(_at: Vector2, data: Variant) -> void:
			for id in _drop_ids(data, kinds):
				on_drop.call(id))


static func _drop_ids(data: Variant, kinds: Array) -> PackedStringArray:
	var out: PackedStringArray = []
	if not (data is Dictionary) or (data as Dictionary).get("type") != "library_item":
		return out
	var d: Dictionary = data
	var ids: Array = d.get("ids", []) if d.get("ids") is Array else []
	if ids.is_empty():
		ids = [d.get("id", "")]
	for id: Variant in ids:
		if str(Library.get_item(str(id)).get("kind", "")) in kinds:
			out.append(str(id))
	return out


func _drop_zone(text: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.sb(Color(AppTheme.SURFACE2, 0.5), 8.0, AppTheme.BORDER, 1.0, 10.0, 8.0))
	var l := UI.muted(text, true)
	l.theme_type_variation = "Small"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_child(l)
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	return p


func _build_background() -> Control:
	var v := UI.vbox([], 8)
	var bg := background()
	var pick := UI.primary(tr("From library …"), "library", _pick_background)
	var imp := UI.button(tr("Import file …"), "image-plus", _import_background, "", tr("Image (PNG, JPG, WebP) or video (MP4, WebM, MOV …)"))
	if bg.is_empty():
		v.add_child(UI.muted(tr("No background image yet. Choose a map image or video map – then fit its grid with “Align map …”."), true))
		v.add_child(UI.flow([pick, imp], 6))
		var zone := _drop_zone(tr("Drop a map image from the library or Finder here"))
		_drop_target(zone, ["image", "video"], func(id: String) -> void: set_background(id))
		v.add_child(zone)
		_drop_target(v, ["image", "video"], func(id: String) -> void: set_background(id))
		return v
	var id := str(bg["id"])
	var aid := str(bg.get("asset_id", ""))
	var item := Library.get_item(aid)
	var video := str(item.get("kind", "")) == "video" or MapAssets.kind(aid) == "video"
	# wave 8: an older library picture gets its grid detected lazily when it is shown here (worker, cached)
	if Library.needs_grid_detection(aid) and not _detecting.has(aid):
		_watch_detection.call_deferred(aid, {})
	# ---- picture
	var thumb := TextureRect.new()
	thumb.custom_minimum_size = UI.sv(72, 54)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	thumb.texture = UI.icon("film" if video else "image", 32, AppTheme.MUTED)
	if not item.is_empty():
		# a weak reference: the panel may be rebuilt (the thumbnail freed) before the picture arrives
		var thumb_ref: WeakRef = weakref(thumb)
		Library.request_thumbnail(aid, func(tex: Texture2D) -> void:
			var t: Variant = thumb_ref.get_ref()
			if tex != null and t is TextureRect:
				(t as TextureRect).texture = tex, 128)
	thumb.tooltip_text = str(item.get("name", ""))
	LibHover.attach(thumb, func(_at: Vector2) -> Variant: return aid)
	var name := UI.label(str(item.get("name", tr("(missing in the library)"))))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var info := UI.label("", "Small")
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([thumb, UI.expand(UI.vbox([name, info], 2), true, false)], 10)
	_drop_target(head, ["image", "video"], func(new_id: String) -> void: set_background(new_id))
	v.add_child(head)
	# mapgap-fix r2: the detector recognised a hex grid in the picture → one click switches the map grid to it
	var hex_btn := UI.primary(tr("Use hex grid"), "grid-3x3", func() -> void: use_hex_grid())
	hex_btn.name = "UseHexGrid"
	hex_btn.visible = false
	# wave 11 (fiteditor, M3 / M11): the 3-step alignment tool on this picture + the picture's saved alignment
	var align_btn := UI.primary(tr("Align map …"), "crosshair", func() -> void: ed.align_background())
	align_btn.name = "AlignMap"
	align_btn.tooltip_text = tr("Fit the picture's own grid exactly onto the map grid: offset, size, refine (3 steps). One undo step.")
	var apply_btn := UI.button(tr("Apply the picture's alignment"), "download", func() -> void: ed.fit.apply_picture_alignment())
	apply_btn.name = "ApplyPictureAlignment"
	v.add_child(UI.flow([align_btn, apply_btn], 6))
	v.add_child(UI.flow([
		hex_btn,
		UI.button(tr("Replace …"), "refresh-cw", _pick_background, "", tr("Another picture from the library (settings stay)")),
		UI.button(tr("File …"), "image-plus", _import_background, "", tr("Replace with a new file")),
		UI.button(tr("Remove"), "trash-2", remove_background),
	], 6))
	# ---- fit mode
	v.add_child(UI.label(tr("FIT"), "Small"))
	var group := ButtonGroup.new()
	var chips := UI.flow([], 4)
	var fit_btns: Dictionary = {}
	for mode: String in MapProps.FIT_MODES:
		var b := UI.chip(I18n.t(str(MapProps.FIT_LABELS[mode])))
		b.button_group = group
		b.tooltip_text = I18n.t(str(MapProps.FIT_TIPS[mode]))
		b.pressed.connect(func() -> void:
			if not set_fit(mode):
				_run_refresh.call_deferred())
		fit_btns[mode] = b
		chips.add_child(b)
	v.add_child(chips)
	# ---- values
	var getter := func(path: String) -> Variant:
		var b := background()
		if b.is_empty():
			return null
		if path == "offset":
			return Store.arr(MapProps.offset_of(b, natural_size(ed, b)))
		return EdForm.get_value(b, path)
	var f := _form(getter, func(path: String, value: Variant) -> void: set_bg(path, value))
	# wave 8 (mapgap): px per cell shows the EFFECTIVE value with its source; only a typed value is stored
	_build_ppc_row(f)
	f.vec2(tr("Offset"), "offset", -100000.0, 100000.0, 1.0)
	f.spin(tr("Scale"), "scale", 0.01, 50.0, 0.01, " ×")
	_build_rotation_row(f)
	_build_origin_row(f)
	f.slider(tr("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	f.check(tr("Locked (cannot be moved by accident)"), "locked")
	if video:
		f.check(tr("Play the sound of the video map"), "video_audio", tr("The audio track of the video plays during the game"))
	v.add_child(f)
	v.add_child(UI.flow([
		_size_btn(),
		UI.button(tr("Fit again"), "refresh-cw", func() -> void:
			var b := background()
			if not b.is_empty() and str(b.get("fit", "free")) != "free":
				set_fit(str(b["fit"])), "", tr("Apply the fit mode again (e.g. after resizing the map)")),
	], 6))
	_refresh.append(func() -> void:
		var b := background()
		if b.is_empty() or str(b.get("id", "")) != id:
			return
		var fit := str(b.get("fit", "free"))
		var right := MapProps.is_right_angle(Store.f(b.get("rotation", 0.0)))
		for mode: String in fit_btns:
			var fb := fit_btns[mode] as Button
			fb.set_pressed_no_signal(mode == fit)
			# wave 8: the grid-aligning fits only exist at right angles (an axis-aligned grid cannot follow a tilted picture)
			fb.disabled = not right and mode != "free"
			fb.tooltip_text = I18n.t(str(MapProps.FIT_TIPS[mode])) if not fb.disabled else fit_refusal(b)
		var nat := natural_size(ed, b)
		var it := Library.get_item(str(b.get("asset_id", "")))
		var hex_type := MapProps.item_hex_type(it)
		hex_btn.visible = not hex_type.is_empty() and Store.f(b.get("ppc", 0.0)) < 1.0
		hex_btn.disabled = not hex_possible(b)
		hex_btn.tooltip_text = tr("Switch the map grid to the hex grid found in the picture (%s) with its size and position.") % I18n.t("Hex (rows)" if hex_type == "hex_h" else "Hex (columns)") \
			if hex_possible(b) else tr("Only possible with the picture unrotated and not stretched – fit the hex grid with “Align map …” instead.")
		# wave 11 (fiteditor): the picture's saved alignment (library record) can be applied to this map
		var aligned := MapFit.has_align(it)
		apply_btn.disabled = not aligned or not right
		apply_btn.tooltip_text = tr("The map grid follows the picture's saved alignment (grid type, cell size, offset); the picture keeps its place. One undo step.") \
			if aligned and right else (I18n.t(MapFit.WHY_ROTATED) if aligned else tr("The picture has no saved alignment yet – align it in the library or tick “Also save on the picture” while aligning."))
		align_btn.disabled = not ed.align_possible("image", str(b.get("id", "")))
		var pi := MapProps.image_ppc_info(b, it)
		var p := float(pi["px"])
		var parts := PackedStringArray([tr("Video map") if video else tr("Map image"), "%d × %d px" % [int(nat.x), int(nat.y)]])
		if _detecting.has(str(b.get("asset_id", ""))) and Library.is_detecting_grid(str(b.get("asset_id", ""))):
			parts.append(tr("detecting the grid …"))
		elif p >= 1.0:
			match str(pi["state"]):
				"own":
					parts.append(tr("%s px per cell (%s)") % [EdOps.num(p, 0.1), tr("calibrated / entered")])
				"file":
					parts.append(tr("%s px per cell (%s)") % [EdOps.num(p, 0.1), tr("from the file")])
				"detected":
					parts.append(tr("%s px per cell (%s)") % [EdOps.num(p, 0.1), tr("detected in the picture")])
				"check":
					parts.append(tr("%s px per cell (detected – please check it once with “Align map …”)") % EdOps.num(p, 0.1))
				_:
					parts.append(tr("%s px per cell (estimated – fit it with “Align map …”)") % EdOps.num(p, 0.1))
			# mapgap-fix: why the detection is unsure (floor tiles, very small cells, a floor pattern)
			var note := MapProps.grid_note_text(str(MapProps.grid_status(it).get("note", ""))) if str(pi["state"]) in ["check", "estimated"] else ""
			if not note.is_empty():
				parts.append(I18n.t(note))
		else:
			parts.append(tr("cell size of the picture unknown"))
		info.text = " · ".join(parts))
	return v


## "Picture px / cell" (wave 8, KEY mapgap): never a misleading 0. The field shows the value that is USED – from
## the file, detected, estimated or entered – with its source next to it; typing a number stores an override on
## this map (bg.ppc), the reset button removes it again.
func _build_ppc_row(f: EdForm) -> void:
	var edit := UI.line_edit("", "")
	edit.custom_minimum_size.x = UI.s(64)
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.tooltip_text = tr("Pixels per grid cell in the picture file. Empty = the value from the file / detection; type a number to override it on this map. “Align map …” fills it in.")
	var src := UI.label("", "Small")
	src.mouse_filter = Control.MOUSE_FILTER_PASS     # full text as tooltip when the dock is narrow
	src.add_theme_color_override("font_color", AppTheme.MUTED)
	src.clip_text = true
	src.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	src.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var reset := UI.icon_button("rotate-ccw", tr("Use the value of the picture file again"), func() -> void: set_bg("ppc", 0.0), 12)
	var commit := func() -> void:
		var b := background()
		if b.is_empty():
			return
		var t := edit.text.strip_edges().replace(",", ".").trim_suffix("px").strip_edges()
		if t.is_empty():
			if Store.f(b.get("ppc", 0.0)) >= 1.0:
				set_bg("ppc", 0.0)
			return
		if not t.is_valid_float():
			_run_refresh()
			return
		var v := clampf(t.to_float(), 0.0, 4000.0)
		var info := MapProps.image_ppc_info(b, Library.get_item(str(b.get("asset_id", ""))))
		# unchanged KNOWN value: nothing is stored (the file's / detection's value stays in charge). mapgap-fix: an
		# estimate or a "please check" value typed in again is the user's confirmation → stored as this map's value
		if v >= 1.0 and absf(v - float(info["px"])) < 0.005 and str(info["state"]) in ["own", "file", "detected"]:
			_run_refresh()
			return
		set_bg("ppc", v if v >= 1.0 else 0.0)
	edit.text_submitted.connect(func(_t: String) -> void: commit.call())
	edit.focus_exited.connect(func() -> void: commit.call())
	_ppc_edit = edit
	f.row(tr("Image px / cell"), UI.hbox([edit, src, reset], 4))
	_refresh.append(func() -> void:
		var b := background()
		if b.is_empty() or not is_instance_valid(edit):
			return
		var it := Library.get_item(str(b.get("asset_id", "")))
		var info := MapProps.image_ppc_info(b, it)
		var p := float(info["px"])
		var state := str(info["state"])
		var own := state == "own"
		if not edit.has_focus():
			edit.text = EdOps.num(p, 0.01) if own else ""
		edit.placeholder_text = (EdOps.num(p, 0.01) + " px") if p >= 1.0 else tr("unknown")
		var label := tr("calibrated / entered") if own else (I18n.t(MapProps.grid_source_label(state)) if p >= 1.0 else tr("align or enter"))
		src.text = label
		src.tooltip_text = label
		src.add_theme_color_override("font_color", AppTheme.WARNING if state in ["check", "estimated"] else AppTheme.MUTED)
		reset.visible = own and MapProps.grid_status(it)["state"] != "unknown")


## Rotation (wave 8): any angle (numeric field, 0.1° steps) + quick chips for the right angles. One undo step per
## change; the select tool's round handle rotates it on the map (15° snapping, ⇧ free).
func _build_rotation_row(f: EdForm) -> void:
	var spin := UI.spin(-360.0, 360.0, 0.1, 0.0, func(x: float) -> void: set_bg("rotation", x), "°")
	spin.custom_minimum_size.x = UI.s(78)
	spin.tooltip_text = tr("Any angle. On the map: unlock the picture, select it and drag its round handle (snaps to 15°, ⇧ free).")
	var group := ButtonGroup.new()
	group.allow_unpress = true
	var chips: Array[Button] = []
	for deg: float in [0.0, 90.0, 180.0, 270.0]:
		var b := UI.chip("%d°" % int(deg))
		b.button_group = group
		b.pressed.connect(func() -> void: set_bg("rotation", deg))
		chips.append(b)
	var flow := UI.flow([spin], 4)
	for b in chips:
		flow.add_child(b)
	f.row(tr("Rotation"), flow)
	_refresh.append(func() -> void:
		var bg := background()
		if bg.is_empty() or not is_instance_valid(spin):
			return
		var d := MapProps.norm_deg(Store.f(bg.get("rotation", 0.0)))
		spin.set_value_no_signal(d)
		for i in chips.size():
			chips[i].set_pressed_no_signal(MapProps.is_right_angle(d) and MapProps.quarter(d) == i))


## The picture's grid phase (wave 8): a grid line crossing in picture px (hex: the lattice corner), editable. wave 11
## (fiteditor, M11): the "pick on the picture" button is gone — "Align map …" sets it (with the cell size).
func _build_origin_row(f: EdForm) -> void:
	var sx := UI.spin(-100000.0, 100000.0, 0.5, 0.0, Callable(), "")
	var sy := UI.spin(-100000.0, 100000.0, 0.5, 0.0, Callable(), "")
	for sp: SpinBox in [sx, sy]:
		sp.custom_minimum_size.x = UI.s(62)
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sp.tooltip_text = tr("A grid line crossing of the picture, in picture px (its grid phase). “Grid follows image”, “Image follows grid” and “Reset grid” put the map grid through it. “Align map …” sets it.")
		sp.value_changed.connect(func(_v: float) -> void: set_bg("grid_origin", [sx.value, sy.value]))
	f.row(tr("Grid crossing"), UI.hbox([sx, sy], 4))
	_refresh.append(func() -> void:
		var bg := background()
		if bg.is_empty() or not is_instance_valid(sx):
			return
		var o := MapProps.image_origin(bg, Library.get_item(str(bg.get("asset_id", ""))))
		sx.set_value_no_signal(o.x)
		sy.set_value_no_signal(o.y))

# ================================================================ grid

func _grid_tool() -> EdTool:
	return ed.get_tool("grid")


func _build_grid() -> Control:
	var v := UI.vbox([], 8)
	var f := _form(func(path: String) -> Variant: return EdForm.get_value(ed.doc["grid"], path),
		func(path: String, value: Variant) -> void: set_grid(path, value))
	f.option(I18n.t("Type##grid"), "type", [[tr("Squares"), "square"], [tr("Hex (rows)"), "hex_h"], [tr("Hex (columns)"), "hex_v"], [tr("Isometric"), "iso"], [tr("No grid"), "none"]])
	f.spin(tr("Cell size"), "px", 4.0, 4000.0, 0.1, " px")
	var units := UI.spin(0.5, 1000.0, 0.5, Store.f(ed.doc["grid"].get("units_per_cell", 5.0), 5.0), func(x: float) -> void: set_grid("units_per_cell", x))
	var unit := UI.line_edit("ft", str(ed.doc["grid"].get("unit", "ft")), func(t: String) -> void: set_grid("unit", t))
	unit.custom_minimum_size.x = UI.s(54)
	f.row(tr("1 cell ="), UI.hbox([units, unit], 4))
	f.vec2(tr("Offset"), "offset", -4000.0, 4000.0, 0.25)
	f.color(tr("Colour"), "color")
	f.slider(tr("Opacity"), "opacity", 0.0, 1.0, 0.05, true)
	var lw := f.spin(tr("Line width"), "line_width", 0.0, 40.0, 0.5, " px")
	lw.tooltip_text = tr("In map px; 0 = automatic")
	f.check(tr("Show grid"), "visible", tr("The map's own grid: Play and the TV follow it. “Grid” on the quick bar only hides it in this editor."))
	f.check(tr("Show the grid on the TV"), "tv_visible", tr("Off: only you see the grid, the player display shows the map without it"))
	f.option(tr("Snapping"), "snap", [[tr("Whole cells"), "full"], [tr("Half cells"), "half"], [tr("Quarter cells"), "quarter"], [tr("Off"), "none"]])
	v.add_child(f)
	_refresh.append(func() -> void:
		units.set_value_no_signal(Store.f(ed.doc["grid"].get("units_per_cell", 5.0), 5.0))
		if not unit.has_focus():
			unit.text = str(ed.doc["grid"].get("unit", "ft")))
	v.add_child(UI.flow([
		UI.button(tr("Reset grid"), "rotate-ccw", func() -> void:
			var t := _grid_tool()
			if t != null:
				t.call("reset_grid"), "", tr("Cell size from the background image (or 100 px), offset at its corner")),
	], 6))
	# wave 11 (fiteditor, M11): fitting the PICTURE to the grid is the alignment tool now (box / two clicks / crossing pick
	# of the old calibration are gone); the grid itself is fine-tuned here and with the grid tool
	var note := UI.muted(tr("To fit the picture onto the grid use “Align map …” (Map image section, or right-click the picture). “Fine-tune on the map” starts the grid tool: arrow keys move the grid (⇧ 10 px, ⌥ ¼ px), ⌘ + arrows change the cell size."), true)
	note.theme_type_variation = "Small"
	v.add_child(note)
	var tune := UI.button(tr("Fine-tune on the map"), "move", func() -> void: ed.set_tool("grid"), "", tr("Grid tool: arrow keys move the grid, ⌘ + arrows change the cell size"))
	tune.name = "GridFineTune"
	tune.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(tune)
	return v


## Change one grid value (one undo step; rapid edits merge). A changed cell size is followed by a background
## in "image follows grid" mode.
func set_grid(path: String, value: Variant) -> void:
	if path == "px":
		ed.reveal_view_grid()
		var t := _grid_tool()
		if t != null:
			t.call("set_cell_px", float(value), false, "grid:px")
		return
	if path in EdMapPanel.GRID_LOOK or (path == "visible" and bool(value)):
		ed.reveal_view_grid()   # P8: a grid change must be visible in the editor (the quick bar may hide the grid)
	ed.edit_section(tr("Change grid"), "grid", func() -> void: EdForm.set_value(ed.doc["grid"], path, value), "grid:" + path)
	if path in ["visible", "snap"]:
		ed._sync_topbar()


# ================================================================ on the TV

func _build_tv() -> Control:
	var v := UI.vbox([], 6)
	_tv_main = UI.label("", "H3")
	_tv_main.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tv_details = UI.label("", "Small")
	_tv_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tv_note = UI.muted("", true)
	_tv_note.theme_type_variation = "Small"
	v.add_child(_tv_main)
	v.add_child(_tv_details)
	var expl := UI.muted(tr("In “Physical 1:1” every map shows its cells at exactly this size – whatever its px per cell. It only depends on the TV calibration."), true)
	expl.theme_type_variation = "Small"
	v.add_child(expl)
	v.add_child(_tv_note)
	_tv_btn = UI.button(tr("Player display"), "cast", func() -> void: App.navigate("play", {"tab": "tv"}), "", tr("Open the panel “Display” in Play (needs a running scene)"))
	v.add_child(UI.flow([
		UI.button(tr("Calibrate TV …"), "ruler", func() -> void: PlayCalibrationDialog.open(ed), "", tr("TV size and cell size, so that one cell measures e.g. exactly 1 inch")),
		_tv_btn,
	], 6))
	return v


## The TV scale of this map (PlayTvScale) for the chosen display.
func tv_info() -> Dictionary:
	return PlayTvScale.for_map(ed.doc)


func _update_tv() -> void:
	if _tv_main == null or not is_instance_valid(_tv_main) or ed.doc.is_empty():
		return
	var info := tv_info()
	_tv_main.text = PlayTvScale.describe(info)
	_tv_main.add_theme_color_override("font_color", AppTheme.TEXT if bool(info["calibrated"]) else AppTheme.WARNING)
	_tv_details.text = PlayTvScale.details(info)
	var notes := PackedStringArray()
	var units := Store.f(ed.doc["grid"].get("units_per_cell", 5.0), 5.0)
	notes.append(tr("1 cell = %s %s in the game.") % [EdOps.num(units, 0.1), str(ed.doc["grid"].get("unit", "ft"))])
	if Play.is_running() and str(Play.active_scene().get("map_id", "")) == ed.edited_map_id() and not ed.edited_map_id().is_empty():
		var mode := str(Play.tv.get("mode", "physical"))
		if mode != "physical":
			notes.append(tr("The running scene shows this map in “%s” – switch the panel “Display” to “Physical 1:1” for the calibrated size.") % _tv_mode_label(mode))
		notes.append(tr("Changes in the editor reach the running scene when it is started again."))
	_tv_note.text = "\n".join(notes)
	_tv_btn.disabled = not Play.is_running()

static func _tv_mode_label(mode: String) -> String:
	for m: Array in Play.TV_MODES:
		if str(m[1]) == mode:
			return I18n.t(str(m[0]))
	return mode

# ================================================================ map sounds

func _sound(entry_id: String) -> Dictionary:
	for e: Variant in ed.doc.get("map_sounds", []):
		if e is Dictionary and str((e as Dictionary).get("id", "")) == entry_id:
			return e
	return {}


## Add a library sound as a background sound of the map (one undo step). Returns the entry id ("" = no sound).
func add_sound(asset_id: String) -> String:
	if str(Library.get_item(asset_id).get("kind", "")) != "sound":
		return ""
	var e := Model.map_sound_entry(asset_id)
	var it := Library.get_item(asset_id)
	if str(it.get("category", "")) == "sfx":
		# effects make little sense as a loop: random one-shots instead (birds, creaks …)
		e["random"] = true
	ed.edit_section(tr("Add map sound"), "map_sounds", func() -> void: (ed.doc["map_sounds"] as Array).append(e))
	return str(e["id"])


func remove_sound(entry_id: String) -> void:
	if entry_id == _preview_entry:
		stop_preview()
	ed.edit_section(tr("Remove map sound"), "map_sounds", func() -> void:
		var a: Array = ed.doc["map_sounds"]
		for i in range(a.size() - 1, -1, -1):
			if a[i] is Dictionary and str((a[i] as Dictionary).get("id", "")) == entry_id:
				a.remove_at(i))


## Change one field of a map sound (one undo step; rapid edits merge).
func set_sound(entry_id: String, path: String, value: Variant) -> void:
	ed.edit_section(tr("Change map sound"), "map_sounds", func() -> void:
		var e := _sound(entry_id)
		if e.is_empty():
			return
		e[path] = value
		if path == "interval_min":
			e["interval_max"] = maxf(float(value), Store.f(e.get("interval_max", 60.0), 60.0))
		elif path == "interval_max":
			e["interval_min"] = minf(float(value), Store.f(e.get("interval_min", 20.0), 20.0)), "mapsnd:%s:%s" % [entry_id, path])
	if entry_id == _preview_entry and path == "volume":
		_preview.volume_db = AudioBuses.gain_db(clampf(float(value), 0.0, 1.0))


func move_sound(entry_id: String, delta: int) -> void:
	var a: Array = ed.doc["map_sounds"]
	var i := -1
	for k in a.size():
		if a[k] is Dictionary and str((a[k] as Dictionary).get("id", "")) == entry_id:
			i = k
	var j := i + delta
	if i < 0 or j < 0 or j >= a.size():
		return
	ed.edit_section(tr("Move map sound"), "map_sounds", func() -> void:
		var arr: Array = ed.doc["map_sounds"]
		var e: Variant = arr[i]
		arr.remove_at(i)
		arr.insert(j, e))


## Preview a map sound in the editor (Master bus, its volume); a second press stops it.
func toggle_preview(entry_id: String) -> void:
	if _preview_entry == entry_id:
		stop_preview()
		return
	stop_preview()
	var e := _sound(entry_id)
	if e.is_empty():
		return
	_preview_entry = entry_id
	_preview_token += 1
	var token := _preview_token
	_run_refresh()
	if App.is_headless():
		return
	Library.request_audio(str(e.get("asset_id", "")), func(stream: Variant) -> void:
		if token != _preview_token or not is_instance_valid(self):
			return
		if not (stream is AudioStream):
			_preview_entry = ""
			_run_refresh()
			App.toast(tr("The sound could not be loaded."), "warning")
			return
		_preview.stream = stream
		_preview.volume_db = AudioBuses.gain_db(clampf(Store.f(e.get("volume", 0.8), 0.8), 0.0, 1.0))
		_preview.play())


func stop_preview() -> void:
	_preview_token += 1
	var was := not _preview_entry.is_empty()
	_preview_entry = ""
	if _preview != null and _preview.playing:
		_preview.stop()
	if was:
		_run_refresh()


func is_previewing(entry_id: String = "") -> bool:
	return not _preview_entry.is_empty() and (entry_id.is_empty() or entry_id == _preview_entry)


func _build_sounds() -> Control:
	var v := UI.vbox([], 8)
	var list: Array = ed.doc.get("map_sounds", [])
	if list.is_empty():
		v.add_child(UI.muted(tr("Background sounds of this map (a tavern, wind, a dripping cave …). In Play they start and stop with the map and appear in the mixer under “Map”."), true))
	var n := 0
	for e: Variant in list:
		if e is Dictionary:
			v.add_child(_sound_row(str((e as Dictionary).get("id", "")), n, list.size()))
			n += 1
	var add := UI.button(tr("Add sound …"), "plus", func() -> void:
		AssetPicker.pick(ed, {"kind": "sound"}, func(item: Dictionary) -> void:
			if not item.is_empty():
				add_sound(str(item.get("id", ""))), tr("Add a map sound")))
	v.add_child(add)
	var zone := _drop_zone(tr("Drop sounds from the library here"))
	_drop_target(zone, ["sound"], func(id: String) -> void: add_sound(id))
	v.add_child(zone)
	_drop_target(v, ["sound"], func(id: String) -> void: add_sound(id))
	return v


func _sound_row(entry_id: String, i: int, count: int) -> Control:
	var e := _sound(entry_id)
	var aid := str(e.get("asset_id", ""))
	var it := Library.get_item(aid)
	var getter := func(path: String) -> Variant:
		var d := _sound(entry_id)
		return d.get(path) if not d.is_empty() else null
	var f := _form(getter, func(path: String, value: Variant) -> void: set_sound(entry_id, path, value))
	f.label_width = 70.0
	var on := UI.check("", bool(e.get("enabled", true)), func(x: bool) -> void: set_sound(entry_id, "enabled", x))
	on.tooltip_text = tr("Plays when the map is shown in Play")
	var name := UI.label(str(it.get("name", tr("(missing in the library)"))))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var play := UI.icon_button("play", tr("Preview"), func() -> void: toggle_preview(entry_id), 14)
	play.disabled = it.is_empty()
	var up := UI.icon_button("chevron-up", tr("Move up"), func() -> void: move_sound(entry_id, -1), 12)
	up.disabled = i == 0
	var down := UI.icon_button("chevron-down", tr("Move down"), func() -> void: move_sound(entry_id, 1), 12)
	down.disabled = i == count - 1
	var rm := UI.icon_button("x", tr("Remove"), func() -> void: remove_sound(entry_id), 12)
	f.add(UI.hbox([on, play, name, up, down, rm], 2))
	f.slider(tr("Volume"), "volume", 0.0, 1.0, 0.01, true)
	var fin := UI.spin(0.0, 30.0, 0.5, Store.f(e.get("fade_in", 2.0), 2.0), func(x: float) -> void: set_sound(entry_id, "fade_in", x), " s")
	var fout := UI.spin(0.0, 30.0, 0.5, Store.f(e.get("fade_out", 2.0), 2.0), func(x: float) -> void: set_sound(entry_id, "fade_out", x), " s")
	fin.tooltip_text = tr("Fade in")
	fout.tooltip_text = tr("Fade out")
	f.row(tr("Fade"), UI.hbox([UI.icon_rect("arrow-up", 14, AppTheme.MUTED), fin, UI.icon_rect("arrow-down", 14, AppTheme.MUTED), fout], 4))
	var loop := UI.check(tr("Loop"), bool(e.get("loop", true)), func(x: bool) -> void: set_sound(entry_id, "loop", x))
	loop.tooltip_text = tr("Off: plays once when the map appears")
	var rnd := UI.check(tr("Random"), bool(e.get("random", false)), func(x: bool) -> void: set_sound(entry_id, "random", x))
	rnd.tooltip_text = tr("Plays once every few seconds instead of looping (thunder, birds, creaking)")
	f.add(UI.hbox([loop, rnd], 12))
	var mn := UI.spin(AudioLayer.MIN_INTERVAL, 3600, 1, Store.f(e.get("interval_min", 20.0), 20.0), func(x: float) -> void: set_sound(entry_id, "interval_min", x), " s")
	var mx := UI.spin(AudioLayer.MIN_INTERVAL, 3600, 1, Store.f(e.get("interval_max", 60.0), 60.0), func(x: float) -> void: set_sound(entry_id, "interval_max", x), " s")
	mn.custom_minimum_size.x = UI.s(72)
	mx.custom_minimum_size.x = UI.s(72)
	var interval := UI.collapsible(UI.hbox([UI.label(tr("Every"), "Small"), mn, UI.label("–", "Small"), mx], 4), bool(e.get("random", false)))
	f.add(interval)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.BORDER, 1.0, 8.0, 6.0))
	p.add_child(f)
	_refresh.append(func() -> void:
		var d := _sound(entry_id)
		if d.is_empty() or not is_instance_valid(p):
			return
		on.set_pressed_no_signal(bool(d.get("enabled", true)))
		loop.set_pressed_no_signal(bool(d.get("loop", true)))
		loop.disabled = bool(d.get("random", false))
		rnd.set_pressed_no_signal(bool(d.get("random", false)))
		fin.set_value_no_signal(Store.f(d.get("fade_in", 2.0), 2.0))
		fout.set_value_no_signal(Store.f(d.get("fade_out", 2.0), 2.0))
		mn.set_value_no_signal(Store.f(d.get("interval_min", 20.0), 20.0))
		mx.set_value_no_signal(Store.f(d.get("interval_max", 60.0), 60.0))
		if interval.is_expanded() != bool(d.get("random", false)):
			interval.expanded = bool(d.get("random", false))
		var playing := _preview_entry == entry_id
		play.icon = UI.icon("square" if playing else "play", 14)
		play.tooltip_text = tr("Stop preview") if playing else tr("Preview")
		name.add_theme_color_override("font_color", AppTheme.ACCENT if playing else (AppTheme.TEXT if bool(d.get("enabled", true)) else AppTheme.MUTED)))
	return p
