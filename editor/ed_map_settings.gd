class_name EdMapSettings
extends Window
## "Map settings" of the map editor (scene-editor package P1, approved preview "MapSettings"): a NON-modal window with
## the map's own properties — Map image, Grid, Trace image, Size & levels, TV, Background sounds. The navigation on the
## left jumps to a section; the content is the EdMapPanel (one scroll, every change is an undo step of the editor and
## shows on the map at once). Opened by the top bar button "Map settings …", MapEditorView.show_map_properties(section)
## and the map's context menu. Closing only hides it; it hides with its editor.
##
##   var w := EdMapSettings.new(); editor.add_child(w); w.setup(editor)
##   w.open_section("grid")           # shows the window at that section ("" = where it was)

var ed: MapEditorView
var panel: EdMapPanel
var _nav: Dictionary = {}           # section key -> Button
var _heading: Label
var _scope: Label
var _bg: PanelContainer
var _section := ""
var _look := ""


func _init() -> void:
	exclusive = false
	transient = true
	wrap_controls = false
	unresizable = false
	visible = false
	size = Vector2i(UI.sv(880, 640))
	min_size = Vector2i(UI.sv(620, 420))
	close_requested.connect(hide)
	window_input.connect(_on_window_input)
	set_meta(FileDrop.HOOK, true)
	files_dropped.connect(func(files: PackedStringArray) -> void:
		files = Platform.paths(files)
		if FileDrop.take(self, files):
			return
		if panel != null:
			panel.handle_files_dropped(files))


func setup(p_ed: MapEditorView) -> EdMapSettings:
	ed = p_ed
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_bg = PanelContainer.new()
	_bg.name = "Background"
	add_child(_bg)
	_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_apply_look()
	var group := ButtonGroup.new()
	var nav := UI.vbox([], 2)
	nav.name = "Nav"
	for d: Array in EdMapPanel.SECTIONS:
		var key := str(d[0])
		var b := Button.new()
		b.name = "Nav_" + key
		b.theme_type_variation = "Nav"
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.icon = UI.icon(str(d[2]), 16)
		b.text = I18n.t(str(d[1]))
		b.pressed.connect(func() -> void: open_section(key))
		_nav[key] = b
		nav.add_child(b)
	var side := UI.panel(UI.margin(nav, 8), "Sidebar")
	side.custom_minimum_size.x = UI.s(190)
	panel = EdMapPanel.new()
	panel.name = "MapPanel"
	panel.setup(ed)
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _on_scrolled())
	_heading = UI.h2("")
	_heading.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_heading.clip_text = true
	_heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scope = UI.muted("", true)
	_scope.theme_type_variation = "Small"
	var head := UI.margin(UI.vbox([_heading, _scope], 2), 12, 14, 10)
	var note := UI.muted(tr("Changes show on the map at once – undo them with ⌘Z."), true)
	note.theme_type_variation = "Small"
	var close := UI.button(tr("Close"), "", hide, "Primary")
	close.name = "CloseSettings"
	var foot := UI.margin(UI.hbox([note, close], 10), 12, 14, 8)
	var main := UI.vbox([head, UI.sep(), panel, UI.sep(), foot], 0)
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bg.add_child(UI.hbox([side, main], 0))
	ed.doc_changed.connect(_update_titles)
	ed.map_opened.connect(func(_id: String) -> void: _update_titles())
	ed.scene_opened.connect(func(_id: String) -> void: _update_titles())
	return self


## Shows the window (if needed) and scrolls to `key` ("" = keep the place).
func open_section(key: String = "") -> void:
	if ed == null or ed.doc.is_empty():
		return
	_update_titles()
	if not visible:
		if _look_changed():
			_apply_look()
		var want := _fitted(Vector2i(UI.sv(880, 640)) if size.x <= 0 else size)
		popup_centered(want)
		if size != want:
			size = want
			move_to_center()
	panel.ensure_built()
	key = EdMapPanel.section_key(key)
	if not key.is_empty():
		_section = key
		_sync_nav(key)
		panel.reveal(key)
	elif _section.is_empty():
		_sync_nav(str(EdMapPanel.SECTIONS[0][0]))
	grab_focus()


## The highlighted section of the navigation.
func current_section() -> String:
	return _section


## Scrolling highlights the section in view. P8: the last sections are too short to reach the top — at the end of the
## scroll a section chosen further down (nav click, show_map_properties) keeps its highlight.
func _on_scrolled() -> void:
	var key := panel.section_in_view()
	var bar := panel.get_v_scroll_bar()
	if bar.value >= bar.max_value - bar.page - 1.0 and _order(_section) > _order(key):
		return
	_sync_nav(key)


func _order(key: String) -> int:
	for i in EdMapPanel.SECTIONS.size():
		if str(EdMapPanel.SECTIONS[i][0]) == key:
			return i
	return -1


func _sync_nav(key: String) -> void:
	if key.is_empty():
		return
	_section = key
	for k: String in _nav:
		(_nav[k] as Button).set_pressed_no_signal(k == key)


func _update_titles() -> void:
	if ed == null or ed.doc.is_empty():
		return
	var nm := ed.scene.base_name() if ed.scene.active() else str(ed.doc.get("name", ""))
	title = tr("Map settings – %s") % nm
	_heading.text = title
	_scope.text = tr("Applies to this map in every scene.") if not ed.scene.active() else tr("Scene mode: changes are saved in the scene, the map file stays unchanged.")


## Esc closes; ⌘Z / ⇧⌘Z / ⌘S reach the editor (the window has its own keyboard focus — the footer promises ⌘Z).
func _on_window_input(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or not k.pressed:
		return
	var fo := gui_get_focus_owner()
	if fo is LineEdit or fo is TextEdit:
		return
	if k.keycode == KEY_ESCAPE:
		hide()
		set_input_as_handled()
		return
	k = KeyMap.read("map_editor", k)
	var m := MapEditorView.mods_of(k)
	if ed == null or ed.doc.is_empty() or not bool(m["cmd"]) or bool(m["alt"]):
		return
	match k.keycode:
		KEY_Z:
			if bool(m["shift"]):
				ed.redo()
			else:
				ed.undo()
			set_input_as_handled()
		KEY_S:
			if not bool(m["shift"]):
				ed.save_now()
				set_input_as_handled()


func _look_key() -> String:
	return "%s|%s|%s" % [AppTheme.BG.to_html(), AppTheme.SURFACE.to_html(), AppTheme.TEXT.to_html()]


func _look_changed() -> bool:
	return _look != _look_key()


## The window ground in the current design colours (the controls inside are dressed by the theme).
func _apply_look() -> void:
	_look = _look_key()
	if _bg != null:
		_bg.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.BG, 0.0))


## The size clamped to the space of the embedding window.
func _fitted(want: Vector2i) -> Vector2i:
	var out := want.max(min_size)
	var parent := get_parent()
	if is_embedded() and parent != null:
		var vp: Viewport = parent if parent is Viewport else parent.get_viewport()
		var room := Vector2i(vp.get_visible_rect().size) if vp != null else Vector2i.ZERO
		if room.x > 0 and room.y > 0:
			out = out.min(room).max(Vector2i(mini(min_size.x, room.x), mini(min_size.y, room.y)))
	return out
