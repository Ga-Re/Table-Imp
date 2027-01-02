class_name AssetInspector
extends VBoxContainer
## Right-hand inspector of the asset editor: properties of the selected component (or of the
## asset itself when nothing is selected). Every control writes through the AssetSession
## (undo/redo) and is refreshed in place when the document changes elsewhere (canvas drags,
## undo), so sliders never lose their grip.

signal test_figure_requested
signal map_editor_requested
signal library_requested
## Preview a switch on / off in the canvas (editor only, the document keeps its default).
signal switch_preview_requested(switch_id: String, on: bool)

const LABEL_W := 92.0
## Changing one of these by hand detaches the light from its preset.
const PRESET_PATHS := ["light.bright", "light.dim", "light.color", "light.intensity", "light.anim.type", "light.anim.speed", "light.anim.intensity", "light.angle"]
const NEW_SWITCH := "__new_switch__"

var session: AssetSession
## Returns the preview state of a switch (set by the view: AssetCanvas.get_preview_switch).
var preview_state: Callable

## Titles of the sections the user folded (kept while the app runs).
static var _folded: Dictionary = {}

var _id := ""
var _sig := ""
var _refreshers: Array[Callable] = []
var _player: AudioStreamPlayer
var _play_btn: Button
var _play_id := ""


func _init() -> void:
	add_theme_constant_override("separation", UI.s(12))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_player = AudioStreamPlayer.new()
	_player.finished.connect(_on_preview_finished)
	add_child(_player)
	visibility_changed.connect(_on_visibility)


func set_session(s: AssetSession) -> void:
	if session != null:
		session.changed.disconnect(_on_changed)
		session.selection_changed.disconnect(rebuild)
	session = s
	if session != null:
		session.changed.connect(_on_changed)
		session.selection_changed.connect(rebuild)
	rebuild()


func _on_visibility() -> void:
	if not is_visible_in_tree():
		stop_preview()


func _on_changed(_structural: bool, _ids: PackedStringArray) -> void:
	if _signature() != _sig:
		rebuild()
	else:
		refresh()


func _signature() -> String:
	if session == null:
		return "-"
	var parts := PackedStringArray()
	var sel := session.selected()
	for c in sel:
		var s := str(c["id"]) + ":" + str(c["type"])
		if AssetDoc.SHAPE_TYPES.has(str(c["type"])):
			s += ":%d" % (c[str(c["type"])].get("points", []) as Array).size()
		if c["type"] == "sound":
			s += ":%s:%s" % [str(c["sound"].get("trigger", "")), str(c["sound"].get("loop", true))]
		s += ":" + str(c.get("switch", ""))
		parts.append(s)
	# switch structure (ids + labels in the component view; ids only in the asset view, so typing a
	# label there never rebuilds the line edit)
	var sw := PackedStringArray()
	for d in AssetDoc.switch_defs(session.doc):
		sw.append(str(d["id"]) + ("=" + str(d["label"]) if not sel.is_empty() else ""))
	parts.append("sw:" + ",".join(sw))
	if sel.is_empty():
		var hints := AssetDoc.validate(session.doc, Library.has_item)
		parts.append("asset:%d:%d:%s" % [session.components().size(), hash(hints), str(session.doc.get("name", ""))])
	return "|".join(parts)


func refresh() -> void:
	for r in _refreshers:
		r.call()

# ================================================================ build

func rebuild() -> void:
	stop_preview()
	_refreshers.clear()
	for c in get_children():
		if c != _player:
			remove_child(c)
			c.queue_free()
	_id = ""
	_play_btn = null
	_sig = _signature()
	if session == null:
		return
	var sel := session.selected()
	if sel.is_empty():
		_build_asset()
	elif sel.size() > 1:
		_build_multi(sel)
	else:
		_build_component(sel[0])


func _comp() -> Dictionary:
	return session.find(_id)


func _val(path: String, fallback: Variant = null) -> Variant:
	var v: Variant = AssetDoc.value_at(_comp(), path)
	return fallback if v == null else v


func _put(path: String, value: Variant, label: String) -> void:
	if _id.is_empty():
		return
	if PRESET_PATHS.has(path) and not str(_val("light.preset_id", "")).is_empty():
		session.set_props(_id, {path: value, "light.preset_id": ""}, label, false, "%s:%s" % [path, _id])
	else:
		session.set_prop(_id, path, value, label)


## Foldable section (animated); the folded state is remembered per title while the app runs.
func _section(title: String, rows: Array) -> void:
	var content := UI.vbox(rows, 6)
	var fold := UI.fold(title.to_upper(), content, not _folded.has(title), func(open: bool) -> void:
		if open:
			_folded.erase(title)
		else:
			_folded[title] = true)
	var head: Button = fold.get_meta("header")
	var body: Collapsible = fold.get_meta("collapsible")
	head.add_theme_font_size_override("font_size", UI.s(12))
	head.add_theme_color_override("font_color", AppTheme.MUTED)
	head.tooltip_text = tr("Collapse / expand section")
	# Collapsible only animates while it is visible, and it hides itself when collapsed: make it
	# visible (at height 0) before the header's pressed handler expands it, so opening animates too.
	head.button_down.connect(func() -> void:
		if not body.is_expanded():
			body.visible = true)
	add_child(fold)


func _row(label: String, control: Control) -> HBoxContainer:
	return UI.form_row(label, control, LABEL_W)

# ---- bound controls

func _spin(path: String, label: String, min_v: float, max_v: float, step: float, suffix: String = "", fallback: float = 0.0) -> SpinBox:
	var sp := UI.spin(min_v, max_v, step, Store.f(_val(path, fallback), fallback), Callable(), suffix)
	sp.value_changed.connect(func(v: float) -> void: _put(path, v, label))
	_refreshers.append(func() -> void: sp.set_value_no_signal(Store.f(_val(path, fallback), fallback)))
	return sp


## "cells" + "ft" pair editing one distance stored in cells.
func _distance(path: String, label: String, max_cells: float = 60.0) -> Control:
	var cells := UI.spin(0.0, max_cells, 0.25, Store.f(_val(path, 0.0)), Callable(), tr(" cells"))
	var feet := UI.spin(0.0, AssetDoc.cells_to_feet(max_cells), 0.5, AssetDoc.cells_to_feet(Store.f(_val(path, 0.0))), Callable(), " ft")
	feet.custom_arrow_step = AssetDoc.FEET_PER_CELL
	cells.custom_minimum_size.x = UI.s(104)
	feet.custom_minimum_size.x = UI.s(84)
	cells.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	feet.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cells.tooltip_text = tr("Radius in grid cells")
	feet.tooltip_text = tr("The same radius in feet (1 cell = %s ft)") % AssetDoc.format_cells(AssetDoc.FEET_PER_CELL)
	cells.value_changed.connect(func(v: float) -> void:
		feet.set_value_no_signal(AssetDoc.cells_to_feet(v))
		_put(path, v, label))
	feet.value_changed.connect(func(v: float) -> void:
		var c := AssetDoc.feet_to_cells(v)
		cells.set_value_no_signal(c)
		_put(path, c, label))
	_refreshers.append(func() -> void:
		var v := Store.f(_val(path, 0.0))
		cells.set_value_no_signal(v)
		feet.set_value_no_signal(AssetDoc.cells_to_feet(v)))
	return UI.hbox([cells, feet], 6)


## Slider + value read-out. mode: "percent" | "x" (multiplier) | "deg" | "num"
func _slider(path: String, label: String, min_v: float, max_v: float, step: float, mode: String = "percent", fallback: float = 1.0) -> Control:
	var sl := UI.slider(min_v, max_v, step, Store.f(_val(path, fallback), fallback))
	var out := UI.label("", "Small")
	out.custom_minimum_size.x = UI.s(46)
	out.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var show := func(v: float) -> void:
		match mode:
			"percent": out.text = "%d %%" % int(round(v * 100.0))
			"x": out.text = AssetDoc.format_cells(v) + "×"
			"deg": out.text = I18n.t("Full##light cone") if v >= 359.5 else "%d°" % int(round(v))
			"deg2": out.text = "%d°" % int(round(v))
			_: out.text = AssetDoc.format_cells(v)
	show.call(sl.value)
	sl.value_changed.connect(func(v: float) -> void:
		show.call(v)
		_put(path, v, label))
	_refreshers.append(func() -> void:
		var v := Store.f(_val(path, fallback), fallback)
		sl.set_value_no_signal(v)
		show.call(v))
	return UI.hbox([sl, out], 6)


func _check(text: String, path: String, label: String, fallback: bool = true, tooltip: String = "") -> CheckBox:
	var cb := UI.check(text, bool(_val(path, fallback)))
	cb.tooltip_text = tooltip
	cb.toggled.connect(func(on: bool) -> void: _put(path, on, label))
	_refreshers.append(func() -> void: cb.set_pressed_no_signal(bool(_val(path, fallback))))
	return cb


func _option(path: String, label: String, items: Array, fallback: String) -> OptionButton:
	var o := UI.option(items, str(_val(path, fallback)), func(v: Variant) -> void: _put(path, v, label))
	_refreshers.append(func() -> void: UI.option_select(o, str(_val(path, fallback))))
	return o


func _color(path: String, label: String, fallback: String) -> ColorPickerButton:
	var b := UI.color_button(str(_val(path, fallback)), func(v: String) -> void: _put(path, v, label))
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_refreshers.append(func() -> void:
		var col := Store.color(_val(path, fallback))
		if not b.color.is_equal_approx(col) and not b.get_popup().visible:
			b.color = col)
	return b

# ================================================================ asset level

func _build_asset() -> void:
	var doc := session.doc
	add_child(UI.hbox([UI.icon_rect("component", 18, AppTheme.ACCENT), UI.h3(tr("Asset"))], 8))
	var size := Store.v2(doc.get("size", [1, 1]), Vector2.ONE)
	var w := UI.spin(0.25, 40.0, 0.25, size.x, Callable(), tr(" W"))
	var h := UI.spin(0.25, 40.0, 0.25, size.y, Callable(), tr(" H"))
	w.custom_arrow_step = 0.5
	h.custom_arrow_step = 0.5
	var apply := func(_v: float) -> void: session.set_size(Vector2(w.value, h.value))
	w.value_changed.connect(apply)
	h.value_changed.connect(apply)
	var feet := UI.muted("")
	var show_feet := func() -> void:
		var s := Store.v2(session.doc.get("size", [1, 1]), Vector2.ONE)
		feet.text = "= %s × %s ft" % [AssetDoc.format_cells(AssetDoc.cells_to_feet(s.x)), AssetDoc.format_cells(AssetDoc.cells_to_feet(s.y))]
	show_feet.call()
	_refreshers.append(func() -> void:
		var s := Store.v2(session.doc.get("size", [1, 1]), Vector2.ONE)
		w.set_value_no_signal(s.x)
		h.set_value_no_signal(s.y)
		show_feet.call())
	_section(tr("Footprint"), [
		_row(tr("Cells"), UI.hbox([w, h], 6)),
		_row("", feet),
		UI.muted(tr("The footprint determines how the asset snaps to the grid and is selected on the map. Light and sound may reach beyond it."), true),
	])

	_build_switches()

	var hints := AssetDoc.validate(doc, Library.has_item)
	var rows: Array = []
	if hints.is_empty():
		rows.append(UI.hbox([UI.icon_rect("circle-check", 16, AppTheme.SUCCESS), UI.muted(tr("Everything looks good – the asset is ready to use."), true)], 8))
	for hint in hints:
		var warn := str(hint["level"]) == "warning"
		var b := UI.button(str(hint["text"]), "triangle-alert" if warn else "info", Callable(), "Flat")
		b.icon = UI.icon("triangle-alert" if warn else "info", 16, AppTheme.WARNING if warn else AppTheme.INFO)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var hid := str(hint["id"])
		if hid.is_empty():
			b.mouse_default_cursor_shape = Control.CURSOR_ARROW
		else:
			b.tooltip_text = tr("Select component")
			b.pressed.connect(func() -> void: session.select([hid]))
		rows.append(b)
	_section(tr("Check"), rows)

	var counts := {}
	for c: Dictionary in session.components():
		counts[c["type"]] = int(counts.get(c["type"], 0)) + 1
	var chips: Array = []
	for t in AssetDoc.TYPES:
		if counts.has(t):
			var l := UI.label("%d × %s" % [counts[t], AssetDoc.type_label(t)], "Small")
			chips.append(UI.hbox([UI.icon_rect(str(AssetDoc.TYPE_ICONS[t]), 14, Store.color(AssetDoc.TYPE_COLORS[t])), l], 4))
	if not chips.is_empty():
		_section(tr("Contents"), [UI.flow(chips, 12)])

	var place := UI.vbox([
		UI.hbox([UI.icon_rect("map", 16, AppTheme.ACCENT), UI.label(tr("Place on a map"), "H3")], 8),
		UI.muted(tr("In the map editor, “%s” appears in the asset palette. Drag it onto the map from there – light, sound and particles run automatically there and during play.") % str(doc.get("name", "")), true),
		UI.hbox([
			UI.button(tr("Test in map editor"), "map", func() -> void: map_editor_requested.emit()),
			UI.button(tr("In library"), "library", func() -> void: library_requested.emit(), "Flat", tr("Show in library")),
		], 6),
	], 8)
	add_child(UI.panel(place, "Inset"))


# ================================================================ switches (ARCHITECTURE §6f)

## Asset level: the switchable part groups the GM toggles in the action menu during play.
func _build_switches() -> void:
	var doc := session.doc
	var rows: Array = []
	var declared := AssetDoc.switches(doc)
	if declared.is_empty():
		var implicit := AssetDoc.switch_parts(doc, MapComposite.IMPLICIT_SWITCH)
		if implicit.is_empty():
			rows.append(UI.muted(tr("Switches let the GM turn parts of the asset on and off during play, e.g. the flame of a torch."), true))
		else:
			rows.append(UI.muted(tr("No switches yet: during play all lights, particles and sounds go out together (“Extinguish”). Add a switch to give it a name such as “Flame” or to switch parts separately."), true))
	for sw: Dictionary in declared:
		rows.append(_switch_row(str(sw["id"])))
	var add := UI.button(tr("Add switch"), "plus", func() -> void: _add_switch([]), "", tr("New switch – the first one takes over all lights, particles and sounds"))
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	rows.append(add)
	_section(tr("Switches"), rows)


func _switch_row(id: String) -> Control:
	var sw := AssetDoc.find_switch(session.doc, id)
	var icon := OptionButton.new()
	icon.fit_to_longest_item = false
	icon.tooltip_text = tr("Icon in the action menu")
	icon.focus_mode = Control.FOCUS_NONE
	for i in AssetDoc.SWITCH_ICONS.size():
		icon.add_icon_item(UI.icon(str(AssetDoc.SWITCH_ICONS[i]), 16), "", i)
	var sel_icon := func() -> void:
		icon.select(maxi(0, AssetDoc.SWITCH_ICONS.find(str(AssetDoc.find_switch(session.doc, id).get("icon", "flame")))))
	sel_icon.call()
	icon.item_selected.connect(func(i: int) -> void: session.set_switch_value(id, "icon", str(AssetDoc.SWITCH_ICONS[i])))
	var name := UI.line_edit(tr("Switch name"), str(sw.get("label", "")))
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.tooltip_text = tr("Shown in the action menu during play: “Turn %s off”") % str(sw.get("label", ""))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.text_submitted.connect(func(t: String) -> void:
		session.set_switch_value(id, "label", t)
		name.release_focus())
	name.focus_exited.connect(func() -> void:
		if session != null:
			session.set_switch_value(id, "label", name.text))
	var del := UI.icon_button("trash-2", tr("Delete switch (its parts stay always on)"), func() -> void: session.remove_switch(id), 16)
	var start := UI.check(tr("On at start"), bool(sw.get("default_on", true)))
	start.tooltip_text = tr("Off: the parts stay dark / silent until the GM switches them on during play")
	start.toggled.connect(func(on: bool) -> void: session.set_switch_value(id, "default_on", on))
	var parts := UI.muted("")
	var preview := UI.tool_button("power", tr("Preview here: switch on / off (the asset keeps its start state)"))
	preview.toggled.connect(func(on: bool) -> void: switch_preview_requested.emit(id, on))
	var show := func() -> void:
		var d := AssetDoc.find_switch(session.doc, id)
		if d.is_empty():
			return
		if not name.has_focus():
			name.text = str(d.get("label", ""))
		start.set_pressed_no_signal(bool(d.get("default_on", true)))
		sel_icon.call()
		parts.text = tr("%d parts") % AssetDoc.switch_parts(session.doc, id).size()
		var on: bool = preview_state.call(id) if preview_state.is_valid() else bool(d.get("default_on", true))
		preview.set_pressed_no_signal(on)
		preview.text = tr("On") if on else tr("Off")
	show.call()
	_refreshers.append(show)
	var box := UI.vbox([
		UI.hbox([icon, name, del], 6),
		UI.hbox([start, UI.spacer(), parts, preview], 6),
	], 6)
	return UI.panel(box, "Inset")


func _add_switch(assign: Array) -> void:
	var first := AssetDoc.switches(session.doc).is_empty()
	var sw := session.add_switch("", assign)
	if sw.is_empty():
		return
	var adopted := AssetDoc.switch_parts(session.doc, str(sw["id"])).size()
	if first and adopted > assign.size():
		App.toast(tr("Switch “%s” created – lights, particles and sounds of the asset belong to it.") % str(sw["label"]), "info")


## "Switch" choice for one or several components (sprite / light / sound / particles / light blocker).
func _switch_option(ids: Array) -> Control:
	var doc := session.doc
	var comps: Array = []
	for id: Variant in ids:
		var c := session.find(str(id))
		if not c.is_empty() and AssetDoc.SWITCH_TYPES.has(str(c["type"])):
			comps.append(c)
	var declared := AssetDoc.switches(doc)
	var items: Array = []
	var current := ""
	if declared.is_empty():
		var auto := false
		for c: Dictionary in comps:
			if MapComposite.component_switch(doc, c) == MapComposite.IMPLICIT_SWITCH:
				auto = true
		items.append([tr("Automatic (goes out with “Extinguish”)") if auto else tr("Always on"), ""])
	else:
		items.append([tr("Always on"), ""])
		for sw: Dictionary in declared:
			items.append([str(sw.get("label", "")), str(sw["id"])])
		if not comps.is_empty():
			current = str(comps[0].get("switch", ""))
			for c: Dictionary in comps:
				if str(c.get("switch", "")) != current:
					current = ""
	items.append([tr("New switch …"), NEW_SWITCH])
	var cids: Array = []
	for c: Dictionary in comps:
		cids.append(str(c["id"]))
	var o := UI.option(items, current, func(v: Variant) -> void:
		if str(v) == NEW_SWITCH:
			_add_switch(cids)
		elif not AssetDoc.switches(session.doc).is_empty():
			session.assign_switch(cids, str(v)))
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.tooltip_text = tr("During play the GM turns the parts of a switch on and off together in the action menu")
	return o


## Hint below the switch choice of a single component.
func _switch_hint(c: Dictionary) -> String:
	var sid := MapComposite.component_switch(session.doc, c)
	if sid.is_empty():
		return tr("Always on – not affected by the action menu.")
	var label := AssetDoc.switch_label(session.doc, sid)
	var sw := AssetDoc.find_switch(session.doc, sid)
	if not sw.is_empty() and not bool(sw.get("default_on", true)):
		return tr("Starts off – on when the GM turns “%s” on during play.") % label
	return tr("On at start – goes out when the GM turns “%s” off during play.") % label


func _build_multi(sel: Array[Dictionary]) -> void:
	add_child(UI.hbox([UI.icon_rect("layers", 18, AppTheme.ACCENT), UI.h3(tr("%d components") % sel.size())], 8))
	var names := PackedStringArray()
	for c in sel:
		names.append(str(c.get("name", "")))
	add_child(UI.muted(", ".join(names), true))
	add_child(UI.muted(tr("Dragging moves them all together, the arrow keys nudge them by ¼ cell. Select a single component to edit its properties."), true))
	var ids: Array = []
	for c in sel:
		if AssetDoc.SWITCH_TYPES.has(str(c["type"])):
			ids.append(str(c["id"]))
	if not ids.is_empty():
		_section(tr("Switch"), [_row(tr("Switch"), _switch_option(ids)), UI.muted(tr("Puts all selected parts (except sound blockers) on the same switch."), true)])
	add_child(UI.hbox([
		UI.button(tr("Duplicate"), "copy", func() -> void: session.duplicate_selected()),
		UI.button(tr("Delete"), "trash-2", func() -> void: session.remove_selected(), "Danger"),
	], 6))

# ================================================================ component

func _build_component(c: Dictionary) -> void:
	_id = str(c["id"])
	var type := str(c["type"])
	var name := UI.line_edit(tr("Name"), str(c.get("name", "")))
	name.text_submitted.connect(func(t: String) -> void:
		session.rename_component(_id, t)
		name.release_focus())
	name.focus_exited.connect(func() -> void: session.rename_component(_id, name.text))
	_refreshers.append(func() -> void:
		if not name.has_focus():
			name.text = str(_val("name", "")))
	add_child(UI.hbox([UI.icon_rect(str(AssetDoc.TYPE_ICONS[type]), 18, Store.color(AssetDoc.TYPE_COLORS[type])), name], 8))
	if bool(c.get("locked", false)):
		add_child(UI.hbox([UI.icon_rect("lock", 14, AppTheme.WARNING), UI.muted(tr("Locked – cannot be clicked on the canvas."), true)], 6))

	match type:
		"sprite": _build_sprite(c)
		"light": _build_light(c)
		"sound": _build_sound(c)
		"particles": _build_particles()
		"occluder", "sound_blocker": _build_shape(c)

	if AssetDoc.SWITCH_TYPES.has(type):
		var hint := UI.muted(_switch_hint(c), true)
		_refreshers.append(func() -> void: hint.text = _switch_hint(_comp()))
		_section(tr("Switch"), [_row(tr("Switch"), _switch_option([_id])), hint])

	# ---- placement
	var x := _spin("pos.0", tr("Move"), -40.0, 40.0, 0.05, " X")
	var y := _spin("pos.1", tr("Move"), -40.0, 40.0, 0.05, " Y")
	x.custom_arrow_step = 0.25
	y.custom_arrow_step = 0.25
	var rows: Array = [_row(tr("Position"), UI.hbox([x, y], 6))]
	if type in ["sprite", "particles", "occluder", "sound_blocker"]:
		var rot := _spin("rotation", tr("Rotate"), -360.0, 360.0, 1.0, "°")
		rot.custom_arrow_step = 15.0
		rows.append(_row(tr("Rotation"), rot))
	if type in ["particles", "occluder", "sound_blocker"] or not is_equal_approx(Store.f(c.get("scale", 1.0), 1.0), 1.0):
		rows.append(_row(tr("Scale"), _slider("scale", I18n.t("Scale##verb"), 0.1, 4.0, 0.05, "x")))
	rows.append(_row(tr("Layer"), _order_row()))
	rows.append(UI.muted(tr("Position in cells relative to the origin (cross) of the asset."), true))
	_section(tr("Placement"), rows)


func _order_row() -> Control:
	var out := UI.label("", "Small")
	var show := func() -> void:
		out.text = tr("%d of %d") % [session.index_of(_id) + 1, session.components().size()]
	show.call()
	_refreshers.append(show)
	return UI.hbox([
		UI.icon_button("arrow-up", tr("Bring forward one layer"), func() -> void: session.shift_component(_id, 1), 16),
		UI.icon_button("arrow-down", tr("Send backward one layer"), func() -> void: session.shift_component(_id, -1), 16),
		out,
	], 4)


func _asset_name(id: String, none: String) -> String:
	if id.is_empty():
		return none
	var it := Library.get_item(id)
	return str(it.get("name", "")) if not it.is_empty() else tr("Missing from the library")

func _pick_asset(kind: String, path: String, label: String) -> void:
	var id := _id
	var on_pick := func(it: Dictionary) -> void:
		stop_preview()
		var c := session.find(id)
		var values := {path: str(it["id"])}
		# a part still called like its type ("Sound", "Sound 2") takes the name of the chosen file
		var cur := str(c.get("name", ""))
		var base := AssetDoc.type_label(str(c.get("type", "")))
		if cur == base or (cur.begins_with(base + " ") and cur.substr(base.length() + 1).is_valid_int()):
			values["name"] = AssetDoc.unique_name(session.doc, str(it.get("name", cur)))
		session.set_props(id, values, label, true)
	AssetPicker.pick(self, {"kind": kind}, on_pick, label)

# ---- sprite

func _build_sprite(_c: Dictionary) -> void:
	var thumb := TextureRect.new()
	thumb.custom_minimum_size = UI.sv(72, 72)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	LibHover.attach(thumb, func(_at: Vector2) -> Variant: return str(_val("sprite.asset_id", "")))
	var frame := UI.panel(thumb, "Inset")
	var title := UI.label("")
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var info := UI.muted("")
	var state := {"id": "?"}
	var show := func() -> void:
		var aid := str(_val("sprite.asset_id", ""))
		if aid == state["id"]:
			return
		state["id"] = aid
		title.text = _asset_name(aid, tr("No image selected"))
		var it := Library.get_item(aid)
		info.text = Library.describe(it) if not it.is_empty() else tr("Choose an image or drag one from the palette below.")
		thumb.texture = UI.icon("image", 28, AppTheme.FAINT)
		thumb.tooltip_text = title.text if not it.is_empty() else ""
		if not it.is_empty():
			var on_thumb := func(tex: Variant) -> void:
				if is_instance_valid(thumb) and tex is Texture2D and state["id"] == aid:
					thumb.texture = tex
			Library.request_thumbnail(aid, on_thumb, 128)
	show.call()
	_refreshers.append(show)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pick := UI.button(tr("Choose image …"), "image", _pick_asset.bind("image", "sprite.asset_id", tr("Choose image")))
	pick.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_child(UI.hbox([frame, UI.vbox([title, info, pick], 4)], 10))

	var width := _spin("sprite.width", tr("Width"), 0.05, 40.0, 0.05, tr(" cells"), 1.0)
	width.custom_arrow_step = 0.25
	width.custom_minimum_size.x = UI.s(116)
	var feet := UI.muted("")
	var show_feet := func() -> void:
		feet.text = "= %s ft" % AssetDoc.format_cells(AssetDoc.cells_to_feet(Store.f(_val("sprite.width", 1.0), 1.0)))
	show_feet.call()
	_refreshers.append(show_feet)
	var fh := UI.tool_button("flip-horizontal", tr("Flip horizontally"))
	var fv := UI.tool_button("flip-vertical", tr("Flip vertically"))
	fh.button_pressed = bool(_val("sprite.flip_h", false))
	fv.button_pressed = bool(_val("sprite.flip_v", false))
	fh.toggled.connect(func(on: bool) -> void: session.set_prop(_id, "sprite.flip_h", on, tr("Flip"), true))
	fv.toggled.connect(func(on: bool) -> void: session.set_prop(_id, "sprite.flip_v", on, tr("Flip"), true))
	_refreshers.append(func() -> void:
		fh.set_pressed_no_signal(bool(_val("sprite.flip_h", false)))
		fv.set_pressed_no_signal(bool(_val("sprite.flip_v", false))))
	_section(tr("Appearance"), [
		_row(tr("Width"), UI.hbox([width, feet], 6)),
		_row(tr("Tint"), _color("sprite.tint", tr("Tint"), "#ffffff")),
		_row(tr("Opacity"), _slider("sprite.opacity", tr("Opacity"), 0.0, 1.0, 0.01)),
		_row(tr("Flip"), UI.hbox([fh, fv, UI.spacer()], 4)),
	])
	_section(tr("Animation"), [
		_row(tr("Type"), _option("sprite.anim.type", tr("Animation"), AssetDoc.sprite_anims(), "none")),
		_row(tr("Speed"), _slider("sprite.anim.speed", tr("Animation speed"), 0.1, 5.0, 0.05, "x")),
		_row(tr("Strength"), _slider("sprite.anim.amount", tr("Animation strength"), 0.0, 1.0, 0.01, "percent", 0.2)),
	])

# ---- light

func _build_light(_c: Dictionary) -> void:
	var items: Array = [[tr("Custom settings"), ""]]
	for it in Library.query({"kind": "light"}):
		items.append([str(it["name"]), str(it["id"])])
	var cur := str(_val("light.preset_id", ""))
	if not cur.is_empty() and not Library.has_item(cur):
		items.append([tr("(preset missing)"), cur])
	var preset := UI.option(items, cur, func(v: Variant) -> void:
		var pid := str(v)
		if pid.is_empty():
			session.set_prop(_id, "light.preset_id", "", tr("Detach light preset"))
			return
		var pdoc := Library.load_doc(pid)
		if pdoc.is_empty():
			App.toast(tr("The light preset could not be loaded."), "warning")
			return
		var id := _id
		var c := session.find(id)
		var fn := func() -> void: AssetDoc.apply_light_preset(c, pdoc, pid)
		session.edit(tr("Apply light preset"), fn, false, PackedStringArray([id])))
	_refreshers.append(func() -> void: UI.option_select(preset, str(_val("light.preset_id", ""))))
	preset.tooltip_text = tr("Light presets from the library. Changing a value by hand detaches the light from its preset.")
	_section(tr("Light"), [
		_row(tr("Preset"), preset),
		_row(tr("Bright"), _distance("light.bright", tr("Bright radius"))),
		_row(tr("Dim"), _distance("light.dim", tr("Dim radius"))),
		_row(tr("Color"), _color("light.color", tr("Light color"), "#ffb561")),
		_row(tr("Intensity"), _slider("light.intensity", tr("Intensity"), 0.0, 3.0, 0.05, "percent")),
		_check(tr("Casts shadows at walls"), "light.shadows", tr("Shadows"), true, tr("Walls and light blockers stop the light. To try it out, switch on “Test wall” above.")),
		_check(tr("Enabled"), "light.enabled", tr("Toggle light")),
		UI.muted(tr("Bright = full light, dim = dim light up to the outer edge. Switch on “Darkness” to judge the light."), true),
	])
	_section(tr("Light cone"), [
		_row(tr("Angle"), _slider("light.angle", tr("Light cone"), 5.0, 360.0, 5.0, "deg", 360.0)),
		_row(tr("Direction"), _slider("light.rotation", tr("Light direction"), 0.0, 360.0, 5.0, "deg2", 0.0)),
	])
	var anims: Array = []
	for a: String in Model.LIGHT_ANIMS:
		anims.append([AssetDoc.light_anim_label(a), a])
	_section(tr("Animation"), [
		_row(tr("Type"), _option("light.anim.type", tr("Light animation"), anims, "none")),
		_row(tr("Speed"), _slider("light.anim.speed", tr("Animation speed"), 0.1, 5.0, 0.05, "x")),
		_row(tr("Strength"), _slider("light.anim.intensity", tr("Animation strength"), 0.0, 1.0, 0.01, "percent", 0.5)),
	])

# ---- sound

func _build_sound(c: Dictionary) -> void:
	var title := UI.label("")
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var info := UI.muted("")
	var show := func() -> void:
		var aid := str(_val("sound.asset_id", ""))
		title.text = _asset_name(aid, tr("No sound selected"))
		var it := Library.get_item(aid)
		info.text = Library.describe(it) if not it.is_empty() else tr("Choose a sound or drag one from the palette below.")
	show.call()
	_refreshers.append(show)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_play_btn = UI.button(I18n.t("Listen##sound"), "play", _toggle_preview, "", tr("Listen to the sound file here"))
	var pick := UI.button(tr("Choose sound …"), "music", _pick_asset.bind("sound", "sound.asset_id", tr("Choose sound")))
	add_child(UI.hbox([UI.panel(UI.min_size(UI.icon_rect("audio-lines", 26, Store.color(AssetDoc.TYPE_COLORS["sound"])), 44, 44), "Inset"), UI.vbox([title, info, UI.hbox([_play_btn, pick], 6)], 4)], 10))

	var trigger := str(c["sound"].get("trigger", "proximity"))
	var trig := _option("sound.trigger", tr("Trigger"), AssetDoc.triggers_for(trigger), "proximity")
	trig.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var rows: Array = [_row(tr("Trigger"), trig)]
	rows.append(UI.panel(UI.muted(AssetDoc.trigger_help(trigger), true), "Inset"))
	if trigger == "proximity":
		rows.append(_row(tr("Audible radius"), _distance("sound.radius", tr("Sound radius"))))
	rows.append(_row(tr("Volume"), _slider("sound.volume", tr("Volume"), 0.0, 1.0, 0.01)))
	if trigger == "proximity":
		rows.append(_check(tr("Fade with distance"), "sound.easing", tr("Distance falloff"), true, tr("Off: equally loud everywhere within the radius.")))
		rows.append(_check(tr("Walls and sound blockers muffle it"), "sound.walls", tr("Wall muffling"), true, tr("Behind walls and the asset's sound blockers the sound is quieter and muffled.")))
	rows.append(_check(tr("Loop endlessly"), "sound.loop", tr("Loop"), true, tr("Off: the sound plays once each time a character enters the radius – or each time its switch is turned on.")))
	rows.append(_check(tr("Enabled"), "sound.enabled", tr("Toggle sound")))
	if not bool(c["sound"].get("loop", true)):
		rows.append(UI.muted(tr("One-shot on demand: choose “Always”, put the sound on a switch that is off at the start – each time the GM turns it on during play, the sound plays once."), true))
	_section(tr("Playback"), rows)
	if trigger == "proximity":
		var tip := UI.vbox([
			UI.muted(tr("To try it out: switch on the test figure and drag it into the radius – you hear and see how loud the sound is at every spot."), true),
			UI.button(tr("Switch on test figure"), "person-standing", func() -> void: test_figure_requested.emit()),
		], 8)
		add_child(UI.panel(tip, "Inset"))


func _toggle_preview() -> void:
	if _player.playing:
		stop_preview()
		return
	var aid := str(_val("sound.asset_id", ""))
	if aid.is_empty() or not Library.has_item(aid):
		App.toast(tr("No sound selected."), "warning")
		return
	if App.is_headless():
		return
	_play_id = aid
	Library.request_audio(aid, func(stream: Variant) -> void:
		if not is_instance_valid(self) or _play_id != aid or not is_visible_in_tree():
			return
		if not (stream is AudioStream):
			App.toast(tr("The sound could not be loaded."), "error")
			return
		_player.stream = stream
		_player.volume_linear = clampf(Store.f(_val("sound.volume", 1.0), 1.0), 0.05, 1.0)
		_player.play()
		_update_play_btn())


func stop_preview() -> void:
	_play_id = ""
	if _player != null and _player.playing:
		_player.stop()
	_update_play_btn()


func _on_preview_finished() -> void:
	_update_play_btn()


func _update_play_btn() -> void:
	if _play_btn != null and is_instance_valid(_play_btn):
		var on := _player.playing
		_play_btn.text = tr("Stop") if on else I18n.t("Listen##sound")
		_play_btn.icon = UI.icon("circle-stop" if on else "play", 16)

# ---- particles

func _build_particles() -> void:
	var presets: Array = []
	for p: String in MapComposite.PARTICLE_PRESETS:
		presets.append([AssetDoc.particle_label(p), p])
	var preset := str(_val("particles.preset", "fire"))
	var opt := UI.option(presets, preset, func(v: Variant) -> void:
		# a new effect also brings its typical colour and settings
		_put_particles(str(v), AssetDoc.particle_values(str(v)), tr("Particle effect")))
	_refreshers.append(func() -> void: UI.option_select(opt, str(_val("particles.preset", "fire"))))
	var rows: Array = [_row(tr("Effect"), opt)]
	match preset:
		"fire": rows.append_array(_flame_rows())
		"smoke": rows.append_array(_smoke_rows())
		_:
			rows.append_array([
				_row(tr("Color"), _color("particles.color", tr("Particle color"), "#ffb561")),
				_row(tr("Amount"), _spin("particles.amount", tr("Particle amount"), 1.0, 400.0, 1.0, "", 24.0)),
				_row(tr("Size"), _slider("particles.size", tr("Particle size"), 0.02, 2.0, 0.01, "num", 0.25)),
				_row(tr("Speed"), _slider("particles.speed", tr("Particle speed"), 0.1, 4.0, 0.05, "x")),
			])
	rows.append(UI.muted(tr("A flame stands still while “Animation” is switched off above.") if preset == "fire" else tr("Particles are only visible while “Animation” is switched on above."), true))
	_section(tr("Particles"), rows)


func _put_particles(preset: String, values: Dictionary, label: String) -> void:
	var out := {"particles.preset": preset}
	for k: String in values:
		out["particles." + k] = values[k]
	session.set_props(_id, out, label, true)


## A flame seen from above: a ready-made fire as the start, then every part of its look.
func _flame_rows() -> Array:
	var data: Dictionary = _comp().get("particles", {})
	var styles: Array = [[tr("Own settings"), ""]]
	var now := ""
	for k: String in MapFlame.STYLES:
		var look: Dictionary = MapFlame.STYLES[k][1]
		styles.append([I18n.t(str(MapFlame.STYLES[k][0]) + "##flame"), k])
		if look.keys().all(func(key: String) -> bool: return is_equal_approx(MapFlame.value(data, key), MapFlame.value(look, key))):
			now = k
	var ready := UI.option(styles, now, func(v: Variant) -> void:
		if not str(v).is_empty():
			_put_particles("fire", MapFlame.STYLES[str(v)][1], tr("Kind of fire")))
	var views: Array = [[I18n.t("Like the map##fire"), ""]]
	for k: String in MapFlame.VIEWS:
		views.append([I18n.t(str(MapFlame.VIEW_LABELS[k]) + "##fire"), k])
	var from := UI.option(views, str(data.get("view", "")), func(v: Variant) -> void:
		session.set_props(_id, {"particles.view": str(v)}, tr("View of the flame"), true))
	from.tooltip_text = tr("Where the fire is looked at from. “Like the map” takes the view set in the map's properties.")
	var single := UI.check(tr("One flame, as on a candle"), MapFlame.value(data, "single") > 0.5, func(on: bool) -> void:
		session.set_props(_id, {"particles.single": on}, tr("One flame, as on a candle"), true))
	return [
		_row(tr("Kind of fire"), ready),
		_row(I18n.t("View##fire"), from),
		_row(tr("Color"), _color("particles.color", tr("Flame colour"), "#ffb561")),
		_row(tr("Width"), _slider("particles.width", tr("Width of the flame"), 0.03, 4.0, 0.01, "num", MapFlame.value(data, "width"))),
		_row(tr("Depth"), _slider("particles.depth", tr("Depth of the flame"), 0.03, 4.0, 0.01, "num", MapFlame.value(data, "depth"))),
		_row(tr("Restless"), _slider("particles.rough", tr("How restless the flame is"), 0.0, 1.0, 0.01, "percent", MapFlame.value(data, "rough"))),
		_row(tr("Wind"), _slider("particles.wind", tr("How much of the wind reaches the flame"), 0.0, 1.0, 0.01, "percent", MapFlame.value(data, "wind"))),
		_row(tr("Bend"), _slider("particles.lean", tr("How far the flame bends"), 0.0, 1.0, 0.01, "percent", MapFlame.value(data, "lean"))),
		_row(tr("Glow"), _slider("particles.glow", tr("Glow of the flame"), 0.0, 1.0, 0.01, "percent", MapFlame.value(data, "glow"))),
		_row(tr("Speed"), _slider("particles.speed", tr("Speed of the flame"), 0.0, 3.0, 0.05, "x")),
		single,
		UI.muted(tr("Width and depth in cells. The wind comes from the weather of the map; under a roof it is calm. Without wind the flame bends where “Rotation” below points: 0° = up."), true),
	]


func _smoke_rows() -> Array:
	var none := MapComposite.SMOKE
	return [
		_row(tr("Color"), _color("particles.color", tr("Colour of the smoke"), str(AssetDoc.PARTICLE_COLORS["smoke"]))),
		_row(tr("Intensity"), _slider("particles.intensity", tr("Intensity of the smoke"), 0.0, 1.0, 0.01, "percent", none["intensity"])),
		_row(tr("Reach"), _slider("particles.reach", tr("Reach of the smoke"), 0.1, 10.0, 0.05, "num", none["reach"])),
		_row(I18n.t("Source##smoke"), _slider("particles.size", tr("Size of the source"), 0.02, 3.0, 0.01, "num", none["size"])),
		_row(tr("Wind"), _slider("particles.drift", tr("How much the wind takes the smoke along"), 0.0, 1.0, 0.01, "percent", none["drift"])),
		_row(tr("Speed"), _slider("particles.speed", tr("Speed of the smoke"), 0.1, 4.0, 0.05, "x")),
		UI.muted(tr("Reach and source in cells. Without wind the smoke opens on all sides, with wind it moves where “Rotation” below points: 0° = up. For a fire that is out but still smokes, put the smoke on a switch of its own."), true),
	]

# ---- light blocker / sound blocker

func _build_shape(c: Dictionary) -> void:
	var type := str(c["type"])
	var sound := type == "sound_blocker"
	var rows: Array = [
		_check(tr("Closed shape"), type + ".closed", tr("Close shape"), true, tr("Off: open line, e.g. a wall or niche.")),
		UI.muted(tr("A sound blocker muffles the asset's sounds for anyone standing behind it – like a wall, e.g. the masonry behind a fireplace. Light passes through. Drag its points on the canvas; double-click an edge to insert a point.") if sound
			else tr("A light blocker casts shadows like a wall, e.g. a pillar or statue. Drag its points on the canvas; double-click an edge to insert a point."), true),
	]
	var pts: Array = c[type].get("points", [])
	for i in pts.size():
		var x := _spin("%s.points.%d.0" % [type, i], tr("Move point"), -40.0, 40.0, 0.05, " X")
		var y := _spin("%s.points.%d.1" % [type, i], tr("Move point"), -40.0, 40.0, 0.05, " Y")
		x.custom_arrow_step = 0.25
		y.custom_arrow_step = 0.25
		var del := UI.icon_button("x", tr("Delete point"), _remove_point.bind(i), 14)
		del.disabled = pts.size() <= 2
		var num := UI.label("%d" % (i + 1), "Small")
		num.custom_minimum_size.x = UI.s(18)
		rows.append(UI.hbox([num, x, y, del], 6))
	rows.append(UI.flow([
		UI.button(tr("Point"), "plus", _add_point, "", tr("Append a point")),
		UI.button(tr("Square"), "square", _set_shape.bind("square"), "", tr("Replace the shape with a square")),
		UI.button(tr("Circle"), "circle", _set_shape.bind("circle"), "", tr("Replace the shape with a circle (12 points)")),
	], 6))
	if sound and not AssetDoc.map_supports_sound_blockers():
		rows.append(UI.hbox([UI.icon_rect("info", 14, AppTheme.INFO), UI.muted(tr("Works in this preview. On maps and during play the map engine does not apply sound blockers yet – there the sound is heard unmuffled."), true)], 6))
	elif sound:
		rows.append(UI.hbox([UI.icon_rect("info", 14, AppTheme.INFO), UI.muted(tr("On maps every placed copy muffles all sounds behind this shape – its own and those of the map. It turns with the object."), true)], 6))
	_section(tr("Sound blocker") if sound else tr("Light blocker"), rows)
	if sound:
		var tip := UI.vbox([
			UI.muted(tr("To try it out: switch on the test figure and drag it behind the blocker – the read-out shows “muffled” and the volume drops."), true),
			UI.button(tr("Switch on test figure"), "person-standing", func() -> void: test_figure_requested.emit()),
		], 8)
		add_child(UI.panel(tip, "Inset"))


func _shape_key() -> String:
	return str(_val("type", "occluder"))


func _points() -> Array:
	return (_val(_shape_key() + ".points", []) as Array).duplicate(true)


func _remove_point(i: int) -> void:
	var pts := _points()
	if pts.size() > 2 and i < pts.size():
		pts.remove_at(i)
		session.set_prop(_id, _shape_key() + ".points", pts, tr("Delete point"), true)


func _add_point() -> void:
	var pts := _points()
	var last := Store.v2(pts[pts.size() - 1]) if not pts.is_empty() else Vector2.ZERO
	var first := Store.v2(pts[0]) if not pts.is_empty() else Vector2(0.5, 0)
	pts.append(Store.arr(AssetDoc.snap_cells((last + first) * 0.5 + Vector2(0.25, 0.25), 0.05)))
	session.set_prop(_id, _shape_key() + ".points", pts, tr("Add point"), true)


func _set_shape(shape: String) -> void:
	var pts: Array = []
	if shape == "circle":
		for i in 12:
			pts.append(Store.arr((Vector2.from_angle(TAU * i / 12.0) * 0.5).snapped(Vector2(0.01, 0.01))))
	else:
		pts = [[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [-0.5, 0.5]]
	var key := _shape_key()
	session.set_props(_id, {key + ".points": pts, key + ".closed": true}, tr("Replace shape"), true)
