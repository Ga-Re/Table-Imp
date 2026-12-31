class_name SettingsKeysPage
extends SettingsPage
## Every key of the app, group by group (KeyMap.SCOPES). A click on a key waits for the new one; a key that is taken in
## the same view asks which action keeps it.

const TWO_COLUMNS := 640.0               # from this width on (logical px) the actions stand in two columns

var _rows: Dictionary = {}               # action id -> KeyRow
var _all: Button


func build() -> void:
	_rows.clear()
	_all = UI.button(tr("Restore all"), "rotate-ccw", func() -> void:
		UI.confirm(self, tr("Restore all keys?"), tr("Every key goes back to the standard."), KeyMap.reset_all, tr("Restore all")))
	_all.name = "RestoreAll"
	var top := SettingsKit.row(tr("Your own keys"), " ", _all)
	add_child(SettingsKit.section("", [top]))
	_live.append(func() -> void:
		var n := KeyMap.own().size()
		_all.disabled = n == 0
		SettingsKit.set_hint(top, tr("Nothing changed – all keys are the standard ones.") if n == 0 else tr("1 key changed.") if n == 1 else tr("%d keys changed.") % n))
	for s: Array in KeyMap.SCOPES:
		add_child(_group(str(s[0]), I18n.t(str(s[1])), I18n.t(str(s[2])) if not str(s[2]).is_empty() else ""))
	sync()


func _group(scope: String, title: String, about: String) -> VBoxContainer:
	var grid := GridContainer.new()
	grid.add_theme_constant_override("h_separation", UI.s(28))
	grid.add_theme_constant_override("v_separation", UI.s(2))
	for a: Dictionary in KeyMap.actions(scope):
		var r := KeyRow.new()
		r.setup(self, a, title)
		_rows[a["id"]] = r
		_live.append(r.sync)
		grid.add_child(r)
	grid.resized.connect(func() -> void: grid.columns = 2 if grid.size.x > UI.s(TWO_COLUMNS) else 1)
	var box := SettingsKit.section(title, [UI.margin(grid, 0, 14, 8)])
	if not about.is_empty():
		var l := UI.muted(about, true)
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var pad := UI.margin(l, 0, 4, 0)
		box.add_child(pad)
		box.move_child(pad, 1)
		box.add_theme_constant_override("separation", UI.s(5))
	return box


func row_of(id: String) -> KeyRow:
	return _rows.get(id)


## Only one key waits at a time.
func stop_waiting(but: KeyRow = null) -> void:
	for r: KeyRow in _rows.values():
		if r != but:
			r.stop()


## One action: symbol, name, a way back to the standard, the key.
class KeyRow:
	extends VBoxContainer

	var id := ""
	var cap: Button
	var warning: Collapsible
	var _page: SettingsKeysPage
	var _back: Button
	var _text: Label
	var _take: Button
	var _waiting := false
	var _wanted := 0

	func setup(page: SettingsKeysPage, action: Dictionary, group: String) -> void:
		_page = page
		id = str(action["id"])
		name = "Key_" + id.replace("/", "_")
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_theme_constant_override("separation", 0)
		set_meta("find", {"title": str(action["title"]), "text": group + " " + I18n.t("Keys##settings")})
		var title := UI.label(str(action["title"]))
		title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.tooltip_text = title.text
		title.mouse_filter = Control.MOUSE_FILTER_PASS
		cap = Button.new()
		cap.name = "Cap"
		cap.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		cap.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		cap.custom_minimum_size = UI.sv(58, 30)
		cap.pressed.connect(func() -> void: stop() if _waiting else wait())
		set_meta("control", cap)
		_back = UI.icon_button("rotate-ccw", "", func() -> void: _page.stop_waiting(); KeyMap.reset(id), 14)
		_back.name = "Back"
		_back.modulate.a = 0.7
		var line := UI.hbox([UI.icon_rect(str(action["icon"]), 16, AppTheme.MUTED), title, _back, cap], 8)
		line.custom_minimum_size.y = UI.s(38)
		add_child(line)
		_text = UI.muted("", true)
		_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_text.add_theme_color_override("font_color", AppTheme.TEXT)
		_take = UI.primary(I18n.t("Take it over##keys"), "check", func() -> void:
			var key := _wanted
			stop()
			KeyMap.take(id, key))
		_take.name = "Take"
		var no := UI.button(I18n.t("Cancel"), "", stop)
		var p := PanelContainer.new()
		p.add_theme_stylebox_override("panel", SettingsKit.box(Color(AppTheme.WARNING, 0.13), 8, Color(AppTheme.WARNING, 0.45), 1, 12, 9))
		p.add_child(UI.vbox([_text, UI.flow([_take, no], 8)], 8))
		warning = UI.collapsible(UI.margin(p, 0, 0, 4), false)
		add_child(warning)
		set_process_input(false)
		sync()

	func sync() -> void:
		if _waiting:
			return
		var changed := KeyMap.is_changed(id)
		var now := KeyMap.text(id)
		cap.text = now if not now.is_empty() else "–"
		cap.tooltip_text = I18n.t("Click and press another key")
		_look(changed, now.is_empty())
		var std := KeyMap.label(KeyMap.standard(id))
		_back.tooltip_text = I18n.t("Back to %s") % (std if not std.is_empty() else "–")
		_back.visible = changed

	func _look(changed: bool, empty: bool) -> void:
		var ink := AppTheme.ACCENT if changed or _waiting else AppTheme.TEXT
		var line := Color(AppTheme.ACCENT, 0.85) if changed or _waiting else AppTheme.BORDER
		for st: String in ["normal", "hover", "pressed", "focus"]:
			var ground := Color(AppTheme.ACCENT, 0.16) if _waiting else AppTheme.SURFACE3.lightened(0.06) if st == "hover" else AppTheme.SURFACE3
			var sb := SettingsKit.box(ground, 7, line, 1, 10, 3)
			sb.border_width_bottom = roundi(UI.s(2.5))       # the edge of a real key
			cap.add_theme_stylebox_override(st, sb if st != "focus" else SettingsKit.box(Color.TRANSPARENT, 7, Color(AppTheme.ACCENT, 0.7), 1.5))
		for c: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			cap.add_theme_color_override(c, AppTheme.FAINT if empty and not _waiting else ink)

	func wait() -> void:
		_page.stop_waiting(self)
		_waiting = true
		cap.text = I18n.t("Press a key …")
		cap.tooltip_text = I18n.t("Esc: cancel · ⌫: no key")
		_look(true, false)
		set_process_input(true)

	func stop() -> void:
		set_process_input(false)
		warning.expanded = false
		_wanted = 0
		if _waiting:
			_waiting = false
			sync()

	func is_waiting() -> bool:
		return _waiting

	func _input(event: InputEvent) -> void:
		if not is_visible_in_tree():
			stop()
			return
		var mb := event as InputEventMouseButton
		if mb != null and mb.pressed and not get_global_rect().has_point(mb.global_position):
			stop()
			return
		var e := event as InputEventKey
		if e == null:
			return
		get_viewport().set_input_as_handled()
		if e.pressed and not e.echo:
			take_key(e)

	## The pressed key becomes the key of the action, or the reason why not is shown below.
	func take_key(e: InputEventKey) -> void:
		var key := KeyMap.key_of(e)
		if key == 0:
			return                                     # only ⇧, ⌘ … so far
		if key == KEY_ESCAPE:
			stop()
			return
		if key == KEY_BACKSPACE or key == KEY_DELETE:
			stop()
			KeyMap.assign(id, 0)
			return
		var why := KeyMap.refused(id, key) if e.unicode != 63 else I18n.t("? opens the introduction.")
		var others := KeyMap.clashes(id, key) if why.is_empty() else ([] as Array[String])
		if why.is_empty() and others.is_empty():
			stop()
			KeyMap.assign(id, key)
			return
		_wanted = key
		_take.visible = why.is_empty()
		if why.is_empty():
			why = I18n.t("%s already belongs to “%s” (%s).") % [KeyMap.label(key), KeyMap.action(others[0])["title"], KeyMap.scope_title(others[0].get_slice("/", 0))]
		_text.text = why
		warning.expanded = true
