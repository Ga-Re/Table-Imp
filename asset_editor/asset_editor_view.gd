extends Control
## View "asset_editor": compose assets from several parts (images, lights, sounds, particles,
## light blockers) — e.g. a torch that glows, flickers and crackles when a character comes near.
##
## Edits library items of kind "composite" (Model.composite documents).
##   App.navigate("asset_editor", {"asset_id": id})   open an existing composite
##   App.navigate("asset_editor", {"new": true})      create a new one and open it
##   App.navigate("asset_editor", {"template": "torch"})    create from a template (AssetDoc.TEMPLATES key)
##   App.navigate("asset_editor")                     start screen (or the asset being edited)
##
## Pieces: AssetSession (document, selection, undo/redo), AssetCanvas (live preview through the
## map engine + direct manipulation), AssetComponentList, AssetInspector, AssetStartScreen,
## AssetDoc (pure logic: templates, validation, units, proximity math).

const AUTOSAVE_SEC := 1.5
const AUTOSAVE_RETRY_SEC := 10.0   # after a failed save
const SETTINGS_KEY := "asset_editor"
## [English source label, library filter, English source hint] — label and hint are translated at display.
const PALETTES := [
	["Images", {"kind": "image"}, "Drag images onto the canvas – they become image components."],
	["Sounds", {"kind": "sound"}, "Drag sounds onto the canvas – they become sound components."],
	["Lights", {"kind": "light"}, "Drag light presets onto the canvas – they become light components."],
]

var session: AssetSession
var canvas: AssetCanvas
var components: AssetComponentList
var inspector: AssetInspector
var palette: AssetBrowser
var start: AssetStartScreen

var _item_id := ""
var _editor: Control
var _name: LineEdit
var _undo: Button
var _redo: Button
var _save_btn: Button
var _zoom: Button
var _dark_slider: HSlider
var _toggles: Dictionary = {}
var _palette_hint: Label
var _palette_chips: Array[Button] = []
var _switch_bar: HBoxContainer
var _switch_sig := "-"
var _autosave: Timer
var _opts := {"grid": true, "dark": true, "darkness": 0.85, "animate": true, "sound": true}
var _pending: Dictionary = {}
var _waiting := false


func _ready() -> void:
	var saved: Variant = App.get_setting(SETTINGS_KEY, {})
	if saved is Dictionary:
		for k: String in _opts:
			if typeof((saved as Dictionary).get(k)) == typeof(_opts[k]):
				_opts[k] = saved[k]

	start = AssetStartScreen.new()
	start.open_requested.connect(open_asset)
	start.new_requested.connect(new_asset)
	start.template_requested.connect(new_from_template)
	add_child(UI.full_rect(start))

	_build_editor()
	_editor.visible = false

	_autosave = Timer.new()
	_autosave.one_shot = true
	_autosave.wait_time = AUTOSAVE_SEC
	_autosave.timeout.connect(save)
	add_child(_autosave)

	visibility_changed.connect(_on_visibility)
	Library.changed.connect(_on_library_changed)
	tree_exiting.connect(save)

# ================================================================ navigation

func open(args: Dictionary) -> void:
	if not Library.is_loaded():
		_pending = args
		if not _waiting:
			_waiting = true
			await Library.loaded
			_waiting = false
			open(_pending)
		return
	if args.has("action_asset"):
		var aid := str(args.action_asset)
		if Library.get_item(aid).get("kind") == "composite":
			open_asset(aid)
		else:
			show_start()
		AssetActionEditor.edit(self, aid)
		return
	var id := str(args.get("asset_id", ""))
	if not id.is_empty():
		open_asset(id)
	elif bool(args.get("new", false)):
		new_asset()
	elif not str(args.get("template", "")).is_empty():
		new_from_template(str(args["template"]))
	elif _item_id.is_empty():
		show_start()


## Leave the editor (saving) and show the list of assets.
func show_start() -> void:
	save()
	_item_id = ""
	if session != null:
		canvas.set_session(null)
		components.set_session(null)
		inspector.set_session(null)
		session.close()
		session = null
	_editor.visible = false
	start.visible = true
	start.refresh()


## Open a composite library item for editing. Returns false if it does not exist.
func open_asset(id: String) -> bool:
	var item := Library.get_item(id)
	if item.is_empty() or str(item.get("kind", "")) != "composite":
		App.toast(tr("This asset no longer exists."), "warning")
		if _item_id.is_empty():
			show_start()
		return false
	if id == _item_id and session != null:
		return true
	save()
	var doc := Library.load_doc(id)
	if doc.is_empty():
		doc = Model.composite(str(item.get("name", tr("New asset"))))
	doc["name"] = str(item.get("name", doc.get("name", "")))
	_item_id = id
	var old := session
	session = AssetSession.new()
	session.load(doc)
	session.changed.connect(_on_session_changed)
	session.dirty_changed.connect(func(_d: bool) -> void: _update_save_state())
	session.history_changed.connect(_update_history)
	_switch_sig = "-"
	start.visible = false
	_editor.visible = true
	canvas.set_session(session)
	components.set_session(session)
	inspector.set_session(session)
	if old != null:
		old.close()
	_name.text = str(session.doc.get("name", ""))
	_update_history()
	_update_save_state()
	_apply_options()
	_update_switch_bar()
	canvas.view.grab_focus.call_deferred()
	return true


func new_asset() -> String:
	return _create(Model.composite(_unique_asset_name(tr("New asset"))))


func new_from_template(key: String) -> String:
	var doc := AssetDoc.build_template(key)
	doc["name"] = _unique_asset_name(AssetDoc.template_name(key))
	return _create(doc)


func _create(doc: Dictionary) -> String:
	var item := Library.create_item("composite", str(doc["name"]), {"doc": doc})
	if item.is_empty():
		App.toast(tr("The asset could not be created."), "error")
		return ""
	open_asset(str(item["id"]))
	return str(item["id"])


func _unique_asset_name(base: String) -> String:
	var names := {}
	for it in Library.query({"kind": "composite"}):
		names[str(it["name"])] = true
	if not names.has(base):
		return base
	var n := 2
	while names.has("%s %d" % [base, n]):
		n += 1
	return "%s %d" % [base, n]


func current_asset_id() -> String:
	return _item_id

# ================================================================ saving

## Write the document to the library now (no-op when nothing changed).
func save() -> void:
	if _autosave != null:
		_autosave.stop()
	if session == null or _item_id.is_empty() or not session.dirty:
		return
	if canvas.is_dragging():
		_autosave.start(AUTOSAVE_SEC)
		return
	var item := Library.get_item(_item_id)
	if item.is_empty():
		return
	var doc := session.snapshot()
	var ok := Library.save_doc(_item_id, doc)
	if str(item.get("name", "")) != str(doc.get("name", "")):
		item["name"] = str(doc["name"])
		Library.save_item(item)
	if ok:
		session.mark_saved()
	else:
		_autosave.start(AUTOSAVE_RETRY_SEC)   # still unsaved (Store shows the notice)
	_update_save_state()


func _on_session_changed(_structural: bool, _ids: PackedStringArray) -> void:
	_update_switch_bar()
	if session.dirty and not session.is_dragging():
		_autosave.start(AUTOSAVE_SEC)
	if not _name.has_focus():
		_name.text = str(session.doc.get("name", ""))


func _update_save_state() -> void:
	if session == null:
		return
	if session.dirty:
		_save_btn.text = tr("Unsaved")
		_save_btn.icon = UI.icon("circle-dot", 15, AppTheme.ACCENT)
		_save_btn.tooltip_text = tr("Saved automatically – save now (⌘S)")
	else:
		_save_btn.text = tr("Saved")
		_save_btn.icon = UI.icon("check", 15, AppTheme.SUCCESS)
		_save_btn.tooltip_text = tr("All changes are saved in the library")


func _update_history() -> void:
	if session == null:
		return
	_undo.disabled = not session.can_undo()
	_redo.disabled = not session.can_redo()
	_undo.tooltip_text = (tr("Undo: %s (⌘Z)") % session.undo_label()) if session.can_undo() else tr("Undo (⌘Z)")


func _on_visibility() -> void:
	if not is_visible_in_tree():
		if canvas != null:
			canvas.cancel_drag()
		save()


func _on_library_changed() -> void:
	if not _item_id.is_empty() and not Library.has_item(_item_id):
		# deleted elsewhere (library view): nothing left to save into
		_item_id = ""
		var old := session
		session = null
		canvas.set_session(null)
		components.set_session(null)
		inspector.set_session(null)
		if old != null:
			old.close()
		_editor.visible = false
		start.visible = true
		start.refresh()

# ================================================================ layout

func _build_editor() -> void:
	# ---- top bar
	_name = UI.line_edit(tr("Asset name"))
	_name.custom_minimum_size.x = UI.s(200)
	_name.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_name.tooltip_text = tr("Name of the asset in the library")
	_name.text_submitted.connect(func(t: String) -> void:
		_commit_name(t)
		_name.release_focus())
	_name.focus_exited.connect(func() -> void: _commit_name(_name.text))
	_undo = UI.icon_button("undo-2", tr("Undo (⌘Z)"), func() -> void: session.undo())
	_redo = UI.icon_button("redo-2", tr("Redo (⇧⌘Z)"), func() -> void: session.redo())
	_save_btn = UI.button(tr("Saved"), "check", save, "Flat")
	var top := UI.hbox([
		UI.icon_button("arrow-left", tr("Back to all assets"), show_start),
		UI.icon_rect("component", 18, AppTheme.ACCENT),
		_name, UI.sep(true), _undo, _redo, UI.sep(true), _save_btn,
		UI.spacer(),
		UI.icon_button("layers", I18n.t("Object variants"), func() -> void: LibVariants.edit(self, [_item_id])),
		UI.button(I18n.t("Actions"), "zap", func() -> void:
			save()
			AssetActionEditor.edit(self, _item_id)),
		UI.icon_button("copy", tr("Duplicate asset: create a copy and open it"), duplicate_asset),
		UI.icon_button("library", tr("Show in library"), show_in_library),
		UI.button(tr("Test in map editor"), "map", test_in_map_editor, "", tr("Saves and opens the map editor – drag the asset from the palette onto the map there")),
	], 6)

	# ---- canvas + its toolbar
	canvas = AssetCanvas.new()
	canvas.key_handler = handle_key
	canvas.zoom_changed.connect(_update_zoom)
	canvas.context_requested.connect(_on_canvas_context)
	canvas.items_dropped.connect(add_library_items)
	canvas.block_dropped.connect(func(type: String, cells: Vector2) -> void: add_component(type, cells))
	canvas.preview_switches_changed.connect(_on_preview_switches_changed)
	_zoom = UI.button("100 %", "", func() -> void: canvas.set_zoom_percent(100.0), "Flat", tr("Reset to 100 % (1 cell = 100 px)"))
	_zoom.custom_minimum_size.x = UI.s(58)
	_dark_slider = UI.slider(0.2, 1.0, 0.01, float(_opts["darkness"]), func(v: float) -> void:
		_opts["darkness"] = v
		canvas.set_darkness(bool(_opts["dark"]), v))
	_dark_slider.custom_minimum_size.x = UI.s(80)
	_dark_slider.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_dark_slider.tooltip_text = tr("How dark the surroundings are")
	_dark_slider.drag_ended.connect(func(_c: bool) -> void: _store_options())
	var wind := UI.slider(0.0, 1.0, 0.01, 0.0, func(v: float) -> void: canvas.set_wind(v))
	wind.name = "TryWind"
	wind.custom_minimum_size.x = UI.s(80)
	wind.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	wind.tooltip_text = tr("Try wind: how flames and smoke take it. On maps it comes from the weather.")
	var wind_icon := UI.icon_rect("wind", 18)
	wind_icon.tooltip_text = wind.tooltip_text
	# preview toggles of the composite switches (rebuilt when the switches change)
	_switch_bar = UI.hbox([], 4)
	var bar := UI.flow([
		UI.icon_button("zoom-out", tr("Zoom out"), func() -> void: canvas.zoom_by(1.0 / 1.25)),
		_zoom,
		UI.icon_button("zoom-in", tr("Zoom in"), func() -> void: canvas.zoom_by(1.25)),
		UI.icon_button("maximize", tr("Show everything (F)"), func() -> void: canvas.fit_content()),
		UI.sep(true),
		_toggle("grid", "grid-3x3", "", tr("Toggle grid")),
		_toggle("dark", "moon", tr("Darkness"), tr("Preview in the dark – the only way to judge light properly")),
		_dark_slider,
		UI.sep(true),
		_toggle("animate", "play", tr("Animation"), tr("Play flicker, particles and movement")),
		wind_icon,
		wind,
		_toggle("sound", "volume-2", tr("Audio"), tr("Play sounds in the preview")),
		UI.sep(true),
		_toggle("figure", "person-standing", tr("Test figure"), tr("Draggable character acting as the listener: shows and plays what a character hears at this spot")),
		_toggle("wall", "brick-wall", tr("Test wall"), tr("Draggable wall to check shadows and muffled sound")),
		_switch_bar,
	], 4)
	var canvas_col := UI.vbox([UI.panel(bar, "Toolbar"), canvas], 0)
	canvas_col.size_flags_vertical = Control.SIZE_EXPAND_FILL

	# ---- palette (embedded library browser)
	palette = AssetBrowser.new()
	palette.icon_size = 56.0
	palette.show_tags = false
	palette.filter = PALETTES[0][1]
	palette.item_activated.connect(func(it: Dictionary) -> void: add_library_items([str(it["id"])], Vector2.ZERO))
	_palette_hint = UI.muted(tr(str(PALETTES[0][2])))
	_palette_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_palette_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var group := ButtonGroup.new()
	var tabs := UI.hbox([UI.label(tr("PALETTE"), "Small")], 6)
	for i in PALETTES.size():
		var chip := UI.chip(tr(str(PALETTES[i][0])), i == 0)
		chip.button_group = group
		chip.toggled.connect(_on_palette_tab.bind(i))
		_palette_chips.append(chip)
		tabs.add_child(chip)
	tabs.add_child(_palette_hint)
	var palette_box := UI.panel(UI.vbox([tabs, palette], 6), "Toolbar")
	palette_box.custom_minimum_size.y = UI.s(210)

	var center := VSplitContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.add_child(canvas_col)
	center.add_child(palette_box)

	# ---- left: components, right: inspector
	components = AssetComponentList.new()
	components.add_requested.connect(add_component)
	components.preview_state = canvas.get_preview_switch
	components.switch_toggle_requested.connect(func(sid: String) -> void: canvas.set_preview_switch(sid, not canvas.get_preview_switch(sid)))
	components.context_requested.connect(func(id: String) -> void: _show_context(id, false))
	var left := UI.panel(components, "Sidebar")
	left.custom_minimum_size.x = UI.s(224)

	inspector = AssetInspector.new()
	inspector.test_figure_requested.connect(func() -> void: _set_toggle("figure", true))
	inspector.map_editor_requested.connect(test_in_map_editor)
	inspector.library_requested.connect(show_in_library)
	inspector.preview_state = canvas.get_preview_switch
	inspector.switch_preview_requested.connect(canvas.set_preview_switch)
	var right := UI.panel(UI.scroll(UI.margin(inspector, 0, 4, 2)), "Sidebar")
	right.custom_minimum_size.x = UI.s(352)

	var inner := HSplitContainer.new()
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inner.add_child(center)
	inner.add_child(right)
	var outer := HSplitContainer.new()
	outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(left)
	outer.add_child(inner)

	var line := ColorRect.new()
	line.color = AppTheme.BORDER
	line.custom_minimum_size.y = maxf(1.0, UI.scale * 0.5)
	_editor = UI.vbox([UI.panel(top, "Toolbar"), line, outer], 0)
	add_child(UI.full_rect(_editor))


## Toolbar toggles "preview: switch X on / off" — one per switch of the asset (declared or the
## implicit "Light" switch of the map runtime).
func _update_switch_bar() -> void:
	if _switch_bar == null:
		return
	var defs: Array[Dictionary] = AssetDoc.switch_defs(session.doc) if session != null else ([] as Array[Dictionary])
	var sig := ""
	for d in defs:
		sig += "%s=%s:%s;" % [d["id"], d["label"], d["icon"]]
	if sig != _switch_sig:
		_switch_sig = sig
		UI.clear(_switch_bar)
		if not defs.is_empty():
			_switch_bar.add_child(UI.sep(true))
		for d in defs:
			var sid := str(d["id"])
			var label := AssetDoc.switch_label(session.doc, sid)
			var b := UI.tool_button(str(d["icon"]), tr("Preview: turn “%s” on / off – during play the GM does this in the action menu") % label)
			b.text = label
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			b.set_meta("switch", sid)
			b.toggled.connect(func(on: bool) -> void: canvas.set_preview_switch(sid, on))
			_switch_bar.add_child(b)
	_on_preview_switches_changed()


func _on_preview_switches_changed() -> void:
	if _switch_bar != null and session != null:
		for b in _switch_bar.get_children():
			if b is Button and b.has_meta("switch"):
				(b as Button).set_pressed_no_signal(canvas.get_preview_switch(str(b.get_meta("switch"))))
	if inspector != null:
		inspector.refresh()
	if components != null:
		components.refresh()


## Buttons of the switch preview toggles: {switch id: Button} (tests, screenshots).
func switch_toggles() -> Dictionary:
	var out := {}
	if _switch_bar != null:
		for b in _switch_bar.get_children():
			if b is Button and b.has_meta("switch"):
				out[str(b.get_meta("switch"))] = b
	return out


func _toggle(key: String, icon: String, text: String, tooltip: String) -> Button:
	var b := UI.tool_button(icon, tooltip)
	b.text = text
	b.button_pressed = bool(_opts.get(key, false))
	b.toggled.connect(_on_toggle.bind(key))
	_toggles[key] = b
	return b


func _set_toggle(key: String, on: bool) -> void:
	(_toggles[key] as Button).button_pressed = on


func _on_toggle(on: bool, key: String) -> void:
	match key:
		"grid":
			_opts["grid"] = on
			canvas.set_grid_visible(on)
		"dark":
			_opts["dark"] = on
			_dark_slider.editable = on
			canvas.set_darkness(on, float(_opts["darkness"]))
		"animate":
			_opts["animate"] = on
			canvas.set_animate(on)
		"sound":
			_opts["sound"] = on
			(_toggles["sound"] as Button).icon = UI.icon("volume-2" if on else "volume-x", 20)
			canvas.set_sound_on(on)
		"figure":
			canvas.set_test_figure(on)
			if on and session != null:
				canvas.fit_content()
		"wall":
			canvas.set_wall_visible(on)
	if key in _opts:
		_store_options()


func _apply_options() -> void:
	canvas.set_grid_visible(bool(_opts["grid"]))
	canvas.set_darkness(bool(_opts["dark"]), float(_opts["darkness"]))
	canvas.set_animate(bool(_opts["animate"]))
	canvas.set_sound_on(bool(_opts["sound"]))
	_dark_slider.editable = bool(_opts["dark"])
	_update_zoom()


func _store_options() -> void:
	App.set_setting(SETTINGS_KEY, _opts.duplicate())


func _update_zoom() -> void:
	_zoom.text = "%d %%" % canvas.get_zoom_percent()


func _on_palette_tab(on: bool, index: int) -> void:
	if on:
		palette.filter = PALETTES[index][1]
		_palette_hint.text = tr(str(PALETTES[index][2]))


func _commit_name(text: String) -> void:
	if session == null:
		return
	text = text.strip_edges()
	if text.is_empty():
		_name.text = str(session.doc.get("name", ""))
	else:
		session.set_name(text)

# ================================================================ actions

## Add a component of the given type at the asset origin (or `at`, in cells).
func add_component(type: String, at: Vector2 = Vector2.ZERO) -> Dictionary:
	if session == null:
		return {}
	var opts := {"pos": at}
	if type == "light":
		# start from the torch preset when the library has one
		var presets := Library.query({"kind": "light"})
		var pid := "starter-light-fackel" if Library.has_item("starter-light-fackel") else (str(presets[0]["id"]) if not presets.is_empty() else "")
		if not pid.is_empty():
			opts["light"] = Library.load_doc(pid)
			opts["preset_id"] = pid
	var c := session.add_component(type, opts)
	# show the matching library items below, ready to be dragged onto the new part
	var tab := {"sprite": 0, "sound": 1, "light": 2}.get(type, -1) as int
	if tab >= 0 and tab < _palette_chips.size() and not _palette_chips[tab].button_pressed:
		_palette_chips[tab].button_pressed = true
	if type == "light" and not bool(_opts["dark"]):
		App.toast(tr("Tip: switch on “Darkness” to see the light."), "info")
	return c


## Turn library items into components: image -> sprite, sound -> sound, light preset -> light.
func add_library_items(ids: Array, cells: Vector2) -> int:
	if session == null:
		return 0
	var added := 0
	var new_ids: Array = []
	for raw: Variant in ids:
		var item := Library.get_item(str(raw))
		if item.is_empty():
			continue
		var pos := cells + Vector2(0.5, 0.5) * added
		var c := {}
		match str(item.get("kind", "")):
			"image":
				c = session.add_component("sprite", {"pos": pos, "asset_id": str(item["id"]), "name": str(item["name"]), "width": _natural_width(item)})
			"sound":
				c = session.add_component("sound", {"pos": pos, "asset_id": str(item["id"]), "name": str(item["name"])})
			"light":
				c = session.add_component("light", {"pos": pos, "light": Library.load_doc(str(item["id"])), "preset_id": str(item["id"]), "name": str(item["name"])})
			_:
				continue
		if not c.is_empty():
			added += 1
			new_ids.append(c["id"])
	if added == 0:
		App.toast(tr("Only images, sounds and light presets can be dropped here."), "warning")
	elif added > 1:
		session.select(new_ids)
	return added


func _natural_width(item: Dictionary) -> float:
	var meta: Variant = item.get("meta", {})
	if not (meta is Dictionary):
		return 1.0
	var w := Store.f((meta as Dictionary).get("w", 0.0))
	var ppc := Store.f((meta as Dictionary).get("ppc", 0.0))
	if ppc <= 0.0:
		ppc = Model.ASSET_PPC
	if w <= 0.0:
		return 1.0
	return clampf(snappedf(w / ppc, 0.25), 0.25, 8.0)


func duplicate_asset() -> void:
	if _item_id.is_empty():
		return
	save()
	var copy := Library.duplicate_item(_item_id)
	if copy.is_empty():
		App.toast(tr("The asset could not be duplicated."), "error")
		return
	open_asset(str(copy["id"]))
	App.toast(tr("Copy “%s” created and opened.") % str(copy["name"]), "success")


func show_in_library() -> void:
	if _item_id.is_empty():
		return
	save()
	App.navigate("library", {"kind": "composite", "item_id": _item_id})


func test_in_map_editor() -> void:
	if _item_id.is_empty():
		return
	save()
	App.toast(tr("Drag “%s” from the map editor's asset palette onto the map.") % str(session.doc.get("name", "")), "info")
	App.navigate("map_editor", {})

# ---- context menu

func _on_canvas_context(id: String) -> void:
	_show_context(id, true)


func _show_context(id: String, from_canvas: bool) -> void:
	if session == null:
		return
	var at := canvas.mouse_cells()
	var items: Array = []
	var sel := session.selected()
	if not id.is_empty() and not sel.is_empty():
		var single := sel.size() == 1
		if single:
			items.append([tr("Rename"), "pencil", components.begin_rename])
		items.append([tr("Duplicate"), "copy", func() -> void: session.duplicate_selected()])
		items.append([tr("Copy"), "clipboard", func() -> void: session.copy_selected()])
		if session.can_paste():
			items.append([tr("Paste"), "clipboard", func() -> void: session.paste()])
		items.append(null)
		if single:
			var cid := str(sel[0]["id"])
			items.append([tr("Bring to front"), "arrow-up", func() -> void: session.move_component(cid, session.components().size() - 1)])
			items.append([tr("Send to back"), "arrow-down", func() -> void: session.move_component(cid, 0)])
			var vis := bool(sel[0].get("visible", true))
			var locked := bool(sel[0].get("locked", false))
			items.append([tr("Hide") if vis else tr("Show"), "eye-off" if vis else "eye", func() -> void: session.set_visible(cid, not vis)])
			items.append([tr("Unlock") if locked else tr("Lock"), "lock-open" if locked else "lock", func() -> void: session.set_locked(cid, not locked)])
			items.append(null)
		items.append([tr("Delete"), "trash-2", func() -> void: session.remove_selected()])
	else:
		for t in AssetDoc.TYPES:
			items.append([AssetDoc.add_label(t), str(AssetDoc.TYPE_ICONS[t]), add_component.bind(t, AssetDoc.snap_cells(at) if from_canvas else Vector2.ZERO)])
		items.append(null)
		if session.can_paste():
			items.append([tr("Paste"), "clipboard", func() -> void: session.paste(AssetDoc.snap_cells(at))])
		items.append([tr("Select all"), "scan", func() -> void: session.select_all()])
	UI.context_menu(self, items)

# ================================================================ keyboard

func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or session == null or not _editor.visible:
		return
	if handle_key(event as InputEventKey):
		get_viewport().set_input_as_handled()


## Editor shortcuts. Returns true if the event was used.
func handle_key(e: InputEventKey) -> bool:
	if e == null or not e.pressed or session == null:
		return false
	var cmd := e.meta_pressed or e.ctrl_pressed
	if cmd:
		match e.keycode:
			KEY_Z:
				if e.shift_pressed:
					session.redo()
				else:
					session.undo()
				return true
			KEY_Y:
				session.redo()
				return true
			KEY_S:
				if not e.echo:
					save()
					_update_save_state()
				return true
			KEY_D:
				# integrate (wave 8): only plain ⌘D duplicates (⌘⇧D = dice tray, ⌥⌘D does nothing)
				if not UI.is_duplicate_key(e):
					return false
				if not e.echo:
					session.duplicate_selected()
				return true
			KEY_C:
				if not e.echo and session.copy_selected() > 0:
					App.toast(tr("%d component(s) copied.") % AssetSession.clipboard.size())
				return true
			KEY_X:
				if not e.echo and session.copy_selected() > 0:
					session.remove_selected()
				return true
			KEY_V:
				if not e.echo:
					session.paste()
				return true
			KEY_A:
				session.select_all()
				return true
		return false
	if e.alt_pressed:
		return false
	match e.keycode:
		KEY_DELETE, KEY_BACKSPACE:
			if not e.echo and not session.selection.is_empty():
				session.remove_selected()
				return true
		KEY_ESCAPE:
			if canvas.is_dragging():
				canvas.cancel_drag()
				return true
			if not session.selection.is_empty():
				session.clear_selection()
				return true
		KEY_F:
			canvas.fit_content()
			return true
		KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN:
			if session.selection.is_empty():
				return false
			var step := 1.0 if e.shift_pressed else AssetDoc.SNAP
			var dir := Vector2.ZERO
			match e.keycode:
				KEY_LEFT: dir = Vector2.LEFT
				KEY_RIGHT: dir = Vector2.RIGHT
				KEY_UP: dir = Vector2.UP
				KEY_DOWN: dir = Vector2.DOWN
			session.nudge(Array(session.selection), dir * step)
			return true
	return false
