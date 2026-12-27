extends Control
## Shared map / scene workspace. The editor owns the tools and the map. Only
## their frames are rebuilt on a structural change, never the tools themselves.

signal layout_changed

const Layout = preload("res://editor/ed_dock_layout.gd")
const PRESET_NAMES := ["Studio", "Adaptive docks", "Asset workspace", "Free workspace"]
const ARROWS := {"left": "chevron-left", "right": "chevron-right", "top": "chevron-up", "bottom": "chevron-down"}
const EDGE_NAMES := ["Dock left", "Dock right", "Dock above", "Dock below"]
const QUICK_POSITIONS := ["Vertical · Left", "Vertical · Right", "Horizontal · Top", "Horizontal · Bottom"]
const RAIL := 40.0
const GAP := 6.0

var layout: Layout
var mode := "studio"
var editing := false
var focus_mode_on := false
var _maximized := ""
var _setting: String
var _default_width: float
var _profiles := {}
var _center: Control
var _quick: QuickBar
var _levels: EdLevels
var _panels := {}
var _pages := {}
var _hosts := {}
var _rails := {}
var _handles := {}
var _splits := {}
var _right_grip: DockResizer
var _right_pages: AppTabPages
var _shelf := Control.new()
var _chrome := Control.new()
var _menu: MenuButton
var _edit_button: Button
var _edit_controls: Array[Control] = []
var _context := PopupMenu.new()
var _context_key := ""
var _drawer := ""
var _slide := 0.0
var _tween: Tween
var _delay := Timer.new()
var _drag := {}
var _preview := Control.new()
var _drop := {}


func bind_toolbars(quick: QuickBar, levels: EdLevels) -> void:
	_quick = quick
	_levels = levels
	if _quick != null:
		_quick.enable_docking(_begin_drag.bind({"quick": true}))


func _sync_toolbars() -> void:
	if _levels != null:
		_levels.set_bar_vertical(layout.levels_vertical)
	if _quick != null:
		_quick.place_on(layout.quick_edge, editing)


func register(key: String, title: String, icon: String, content: Control) -> void:
	if content != null:
		_panels[key] = {"title": title, "icon": icon, "content": content}


func setup(center: Control, setting: String, default_width: float) -> void:
	name = "EditorWorkspace"
	size_flags_vertical = SIZE_EXPAND_FILL
	clip_contents = true
	_setting = setting
	_default_width = default_width
	_center = center
	add_child(center)
	_shelf.hide()
	add_child(_shelf)
	_chrome.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(UI.full_rect(_chrome))
	_preview.mouse_filter = MOUSE_FILTER_IGNORE
	_preview.draw.connect(_draw_preview)
	add_child(UI.full_rect(_preview))
	_delay.one_shot = true
	_delay.wait_time = 0.28
	_delay.timeout.connect(_check_leave)
	add_child(_delay)
	_context.id_pressed.connect(_context_action)
	add_child(_context)
	resized.connect(_arrange)
	visibility_changed.connect(_cancel_transient)
	visibility_changed.connect(_arrange)
	layout = Layout.new(_panels.keys())
	var saved: Variant = App.get_setting(_setting + "_layout_v1", {})
	if saved is Dictionary:
		if saved.get("profiles") is Dictionary:
			_profiles = saved.profiles.duplicate(true)
		# Keep the preference of workspaces saved with the previous lock switch.
		editing = saved.get("locked", true) == false
		if saved.get("mode") in Layout.PRESETS:
			mode = saved.mode
	_load_mode()


func menu_button() -> MenuButton:
	_menu = MenuButton.new()
	_menu.name = "DockLayout"
	_menu.icon = UI.icon("layout-dashboard", 18)
	_menu.tooltip_text = tr("Workspace layout")
	_menu.theme_type_variation = "Flat"
	_menu.about_to_popup.connect(_fill_menu)
	_menu.get_popup().id_pressed.connect(_menu_action)
	resized.connect(func() -> void: _menu.text = tr("Layout") if size.x >= UI.s(1100) else "")
	return _menu


func edit_button() -> Button:
	_edit_button = UI.tool_button("pencil", "", null, set_editing)
	_edit_button.name = "EditLayout"
	_sync_edit_button()
	return _edit_button


func _sync_edit_button() -> void:
	if _edit_button == null:
		return
	_edit_button.set_pressed_no_signal(editing)
	_edit_button.icon = UI.icon("check" if editing else "pencil", 18)
	_edit_button.tooltip_text = tr("Finish editing the layout") if editing else tr("Edit layout")


func set_editing(enabled: bool) -> void:
	if editing == enabled:
		return
	editing = enabled
	# Keep open drawers, active tabs and scroll positions intact.
	if _drag.has("key") or _drag.has("quick"):
		_drag.clear()
		_drop.clear()
		_preview.queue_redraw()
	_context.hide()
	_sync_edit_button()
	_sync_toolbars()
	_sync_headers()
	_save()


func _sync_headers() -> void:
	for control in _edit_controls:
		control.visible = editing
	var tip := tr("Drag to dock · Double-click to maximize · Right-click for options") if editing else tr("Double-click to maximize")
	for key: String in _pages:
		pages_for(key).tabs.set_tooltip(key, _panels[key].title + " · " + tip)


func _fill_menu() -> void:
	var p := _menu.get_popup()
	p.clear()
	for i in Layout.PRESETS.size():
		p.add_radio_check_item(tr(PRESET_NAMES[i]), i)
		p.set_item_checked(-1, Layout.PRESETS[i] == mode)
	p.add_separator()
	for key: String in _panels:
		var info: Dictionary = _panels[key]
		p.add_icon_item(UI.icon(info.icon, 16), info.title, 10 + _panels.keys().find(key))
	if _quick != null:
		p.add_separator(tr("Quick bar"))
		for i in Layout.EDGES.size():
			p.add_radio_check_item(tr(QUICK_POSITIONS[i]), 30 + i)
			p.set_item_checked(-1, Layout.EDGES[i] == layout.quick_edge)
			p.set_item_disabled(-1, not editing)
	p.add_separator()
	if _levels != null:
		p.add_check_item(tr("Vertical level bar"), 34)
		p.set_item_checked(-1, layout.levels_vertical)
		p.set_item_disabled(-1, not editing)
	p.add_check_item(tr("Edit layout"), 20)
	p.set_item_checked(-1, editing)
	p.add_check_item(tr("Hide docks") + "    F2", 21)
	p.set_item_checked(-1, focus_mode_on)
	p.add_icon_item(UI.icon("rotate-ccw", 16), tr("Reset this layout"), 22)
	p.set_item_disabled(-1, not editing)


func _menu_action(id: int) -> void:
	if id < Layout.PRESETS.size():
		mode = Layout.PRESETS[id]
		_load_mode()
	elif id < 20:
		reveal(_panels.keys()[id - 10])
		return
	elif id == 20:
		set_editing(not editing)
		return
	elif id == 21:
		_toggle_focus()
		return
	elif id == 22:
		if not editing:
			return
		_profiles.erase(mode)
		App.set_setting(_width_key(), _default_width)
		_load_mode()
	elif id >= 30 and id <= 34:
		if not editing:
			return
		if id == 34:
			layout.levels_vertical = not layout.levels_vertical
		else:
			layout.quick_edge = Layout.EDGES[id - 30]
		_sync_toolbars()
	_save()


func _width_key() -> String:
	return _setting if mode == "studio" else _setting + "_" + mode


func _load_mode() -> void:
	focus_mode_on = false
	if not layout.restore(_profiles.get(mode)):
		layout.preset(mode)
	_rebuild()


func _save() -> void:
	_profiles[mode] = layout.snapshot()
	App.set_setting(_setting + "_layout_v1", {"mode": mode, "locked": not editing, "profiles": _profiles})


func _context_menu(key: String) -> void:
	_context_key = key
	_context.clear()
	for i in Layout.EDGES.size():
		_context.add_icon_item(UI.icon(ARROWS[Layout.EDGES[i]], 16), tr(EDGE_NAMES[i]), i)
	_context.add_item(tr("Float panel"), 4)
	_context.add_item(tr("Hide panel"), 5)
	_context.add_separator()
	_context.add_item(tr("Maximize or restore"), 6)
	_context.reset_size()
	_context.position = DisplayServer.mouse_get_position()
	_context.popup()


func _context_action(id: int) -> void:
	var key := _context_key
	if id == 6:
		_maximize(key)
		return
	if not editing:
		return
	if id < 4:
		layout.dock(key, Layout.EDGES[id])
	elif id == 4:
		layout.detach(key, [80, 48, 360, 440])
	else:
		layout.remove(key)
	_commit()


func pages_for(key: String) -> AppTabPages:
	return _pages.get(key)


func reveal(key: String) -> void:
	if not _panels.has(key):
		return
	focus_mode_on = false
	_maximized = ""
	if not _pages.has(key):
		layout.dock(key, "left" if key == "tools" else "right")
		_commit()
	var root := layout.locate(key)
	if layout.folded.has(root):
		_open_drawer(root, key)
		return
	pages_for(key).select(key)
	_raise(root)
	_arrange()


func _commit() -> void:
	_rebuild()
	_save()


func _rebuild() -> void:
	_cancel_transient()
	_sync_toolbars()
	_maximized = ""
	for info: Dictionary in _panels.values():
		var c: Control = info.content
		if c.get_parent() != null:
			c.get_parent().remove_child(c)
	for c in _chrome.get_children():
		_chrome.remove_child(c)
		c.queue_free()
	_right_grip = null
	_right_pages = null
	_pages.clear()
	_edit_controls.clear()
	_hosts.clear()
	_rails.clear()
	_handles.clear()
	_splits.clear()
	for root: String in layout.roots:
		var host := Panel.new()
		host.name = "Dock_" + root
		host.clip_contents = true
		var floating := not root in Layout.EDGES
		var style := AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 1, 0, 0)
		if floating or root in layout.folded:
			style.shadow_size = UI.s(10)
			style.shadow_color = Color(0, 0, 0, 0.35)
		host.add_theme_stylebox_override("panel", style)
		_hosts[root] = host
		_chrome.add_child(host)
		var node: Dictionary = layout.roots[root]
		_build_node(root, node, host)
		if floating:
			_handles[root] = _handle(host, CURSOR_FDIAGSIZE, {"resize": root})
		elif root in layout.folded:
			_build_rail(root, node)
		elif root == "right" and node.has("tabs") and node.tabs != ["tools"]:
			var pages := pages_for(node.active)
			_right_pages = pages
			_right_grip = DockResizer.new().setup(pages, _width_key(), _default_width)
			_handles[root] = _right_grip
			_chrome.add_child(_right_grip)
			pages.minimum_size_changed.connect(_arrange)
		else:
			_handles[root] = _handle(_chrome, CURSOR_HSIZE if root in ["left", "right"] else CURSOR_VSIZE, {"edge": root})
	for key: String in _panels:
		if not _pages.has(key):
			_shelf.add_child(_panels[key].content)
	_sync_headers()
	_arrange()
	layout_changed.emit()


func _build_node(root: String, node: Dictionary, host: Control) -> void:
	if not node.has("tabs"):
		_build_node(root, node.a, host)
		_build_node(root, node.b, host)
		var h := _handle(host, CURSOR_HSIZE if node.axis == "x" else CURSOR_VSIZE, {"split": node})
		_splits[_first(node.b)] = h
		return
	var pages := AppTabPages.new()
	pages.fixed_width = true
	pages.size_flags_vertical = SIZE_EXPAND_FILL
	for key: String in node.tabs:
		var info: Dictionary = _panels[key]
		pages.add_page(key, info.title, info.icon, info.content)
		_pages[key] = pages
	pages.select(node.active)
	pages.page_changed.connect(func(key: String) -> void:
		node.active = key
		_save())
	var sc := UI.scroll(pages, true)
	host.add_child(sc)
	var tabs := pages.tabs
	pages.remove_child(tabs)
	var handle := UI.icon_button("grip-vertical", tr("Drag panel"), Callable(), 14)
	handle.name = "DockGrip"
	handle.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_edit_controls.append(handle)
	handle.mouse_default_cursor_shape = CURSOR_MOVE
	handle.gui_input.connect(_tab_input.bind(pages, false))
	tabs.bar.gui_input.connect(_tab_input.bind(pages, true))
	# In an icon-only rail there is room for the collapse button alone.
	var grip_slot := UI.hbox([handle], 0) if node.tabs == ["tools"] else null
	var head := UI.hbox([grip_slot if grip_slot != null else handle, tabs], 0)
	pages.add_child(head)
	pages.move_child(head, 0)
	if root in Layout.EDGES:
		var fold := UI.icon_button("lock-open" if root in layout.folded else ARROWS[root],
			tr("Pin dock") if root in layout.folded else tr("Collapse dock"), _fold.bind(root), 15)
		fold.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		head.add_child(fold)
	else:
		var close := UI.icon_button("x", tr("Hide panel"), func() -> void:
			layout.remove(pages.current_key())
			_commit.call_deferred(), 15)
		close.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_edit_controls.append(close)
		head.add_child(close)
	if node.tabs == ["tools"]:
		tabs.hide()
		var title := UI.label(_panels.tools.title)
		title.size_flags_horizontal = SIZE_EXPAND_FILL
		title.clip_text = true
		title.mouse_filter = MOUSE_FILTER_STOP
		title.gui_input.connect(_tab_input.bind(pages, false))
		head.add_child(title)
		head.move_child(title, 1)
		head.alignment = BoxContainer.ALIGNMENT_CENTER
		sc.resized.connect(func() -> void:
			title.visible = sc.size.x >= UI.s(150)
			grip_slot.visible = sc.size.x >= UI.s(80))
	pages.widest_changed.connect(_fit_page.bind(pages))
	_fit_page(pages)


func _fit_page(pages: AppTabPages) -> void:
	if pages != _right_pages:
		pages.custom_minimum_size.x = pages.widest_page()
	_arrange.call_deferred()


func _first(node: Dictionary) -> String:
	return node.tabs[0] if node.has("tabs") else _first(node.a)


func _handle(parent: Control, cursor: CursorShape, action: Dictionary) -> Control:
	var h := ColorRect.new()
	h.color = AppTheme.BORDER
	h.mouse_default_cursor_shape = cursor
	h.mouse_filter = MOUSE_FILTER_STOP
	h.mouse_entered.connect(func() -> void: h.color = AppTheme.ACCENT)
	h.mouse_exited.connect(func() -> void: h.color = AppTheme.BORDER)
	h.gui_input.connect(_begin_drag.bind(action))
	parent.add_child(h)
	return h

# Geometry is always derived from the available area. Shrinking a window does
# not replace saved dimensions. A small panel scrolls inside its own frame.
func _place(c: Control, r: Rect2) -> void:
	c.position = r.position.round()
	c.size = (r.end.round() - c.position).max(Vector2.ZERO)


func _minimum(node: Dictionary) -> Vector2:
	if node.has("tabs"):
		var pages := pages_for(node.active)
		return Vector2(maxf(pages.custom_minimum_size.x, UI.s(EdRail.COMPACT_W if node.tabs == ["tools"] else 280)), UI.s(120))
	var a := _minimum(node.a)
	var b := _minimum(node.b)
	var axis := 0 if node.axis == "x" else 1
	var total := a.max(b)
	total[axis] = a[axis] + b[axis] + UI.s(GAP)
	return total


func _arrange() -> void:
	if _center == null or size.x < 1 or size.y < 1:
		return
	var area := Rect2(Vector2.ZERO, size)
	var normal := not focus_mode_on and _maximized.is_empty()
	for c: Control in _handles.values():
		c.visible = normal
	for c: Control in _rails.values():
		c.visible = normal
	var full_root := layout.locate(_maximized) if not _maximized.is_empty() else ""
	for root: String in _hosts:
		_hosts[root].visible = root == full_root or (normal and (not root in layout.folded or root == _drawer))
	_center.visible = _maximized.is_empty()
	if not _maximized.is_empty():
		var host: Control = _hosts[full_root]
		_place(host, area)
		for c in host.get_children():
			c.visible = c == pages_for(_maximized).get_parent()
			if c.visible:
				_place(c, area)
		return
	if normal:
		for edge: String in ["top", "bottom", "right", "left"]:
			if _hosts.has(edge):
				area = _layout_edge(area, edge)
		for root: String in _hosts:
			if root in Layout.EDGES:
				continue
			var host: Control = _hosts[root]
			var r: Array = layout.windows[root]
			var extent := UI.sv(r[2], r[3]).max(UI.sv(188, 144)).min(size)
			var pos := UI.sv(r[0], r[1]).clamp(Vector2.ZERO, size - extent)
			_place(host, Rect2(pos, extent))
			_layout_node(layout.roots[root], Rect2(Vector2.ZERO, extent).grow(-1))
			var grip := UI.sv(14, 14)
			_place(_handles[root], Rect2(extent - grip, grip))
	_place(_center, area)


func _layout_edge(area: Rect2, edge: String) -> Rect2:
	var host: Control = _hosts[edge]
	var node: Dictionary = layout.roots[edge]
	var axis := 0 if edge in ["left", "right"] else 1
	var before := edge in ["left", "top"]
	var collapsed := edge in layout.folded
	var need := _minimum(node)[axis]
	var fallback := _default_width if axis == 0 else 284.0
	if node.get("tabs") == ["tools"] and axis == 0:
		fallback = need / UI.scale
	var want := maxf(need, UI.s(layout.sizes.get(edge, fallback)))
	if edge == "right" and _right_grip != null:
		want = need
	var reserve := UI.s(240 if axis == 0 else 160)
	var gap := UI.s(GAP)
	var extent := minf(want, maxf(UI.s(48), area.size[axis] - reserve - gap))
	var strip := area
	var taken: float = UI.s(RAIL) if collapsed else extent + gap
	strip.size[axis] = taken
	if not before:
		strip.position[axis] = area.end[axis] - taken
	area.size[axis] -= taken
	if before:
		area.position[axis] += taken
	var r := strip
	r.size[axis] = extent
	if collapsed:
		_place(_rails[edge], strip)
		if _drawer != edge:
			return area
		r.position[axis] = strip.end[axis] - extent * (1.0 - _slide) if before else strip.position[axis] - extent * _slide
	else:
		var divider := strip
		divider.size[axis] = gap
		if before:
			divider.position[axis] = r.end[axis]
		else:
			r.position[axis] += gap
		_place(_handles[edge], divider)
	_place(host, r)
	_layout_node(node, Rect2(Vector2.ZERO, host.size))
	return area


func _layout_node(node: Dictionary, area: Rect2) -> void:
	if node.has("tabs"):
		var sc := pages_for(node.active).get_parent() as Control
		sc.show()
		_place(sc, area)
		return
	var h: Control = _splits[_first(node.b)]
	h.show()
	var axis := 0 if node.axis == "x" else 1
	var span := maxf(0, area.size[axis] - UI.s(GAP))
	var lower := minf(_minimum(node.a)[axis], span * 0.35)
	var upper := span - minf(_minimum(node.b)[axis], span * 0.35)
	var a := area
	a.size[axis] = clampf(span * float(node.ratio), lower, upper)
	var bar := area
	bar.position[axis] = a.end[axis]
	bar.size[axis] = UI.s(GAP)
	_place(h, bar)
	h.set_meta("span", span)
	var b := area
	b.position[axis] = bar.end[axis]
	b.size[axis] = span - a.size[axis]
	_layout_node(node.a, a)
	_layout_node(node.b, b)


func _build_rail(edge: String, node: Dictionary) -> void:
	var col: BoxContainer = UI.vbox([], 2) if edge in ["left", "right"] else UI.hbox([], 2)
	for leaf: Dictionary in layout.leaves(node):
		for key: String in leaf.tabs:
			var info: Dictionary = _panels[key]
			var button := UI.icon_button(info.icon, info.title, _open_drawer.bind(edge, key))
			button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			button.custom_minimum_size = UI.sv(RAIL - 4, RAIL - 4)
			button.mouse_entered.connect(_open_drawer.bind(edge, key))
			col.add_child(button)
	var rail := UI.panel(col, "Sidebar")
	rail.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 1, 2, 2))
	_rails[edge] = rail
	_chrome.add_child(rail)
	rail.mouse_entered.connect(_open_drawer.bind(edge, node.get("active", _first(node))))
	rail.mouse_exited.connect(_delay.start.bind(-1))
	_hosts[edge].mouse_entered.connect(func() -> void:
		if _drawer == edge and _slide < 1:
			_slide_to(1.0))
	_hosts[edge].mouse_exited.connect(_delay.start.bind(-1))


func _fold(edge: String) -> void:
	if layout.folded.has(edge):
		layout.folded.erase(edge)
	else:
		layout.folded.append(edge)
	_commit.call_deferred()


func _open_drawer(edge: String, key: String) -> void:
	_delay.stop()
	pages_for(key).select(key)
	if _drawer != edge:
		_slide = 0.0
		_drawer = edge
		_raise(edge)
		_chrome.move_child(_rails[edge], -1)
	_arrange()
	if _slide < 1.0:
		_slide_to(1.0)


func _slide_to(value: float) -> void:
	if _tween != null:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_method(func(t: float) -> void:
		_slide = t
		if t == 0 and value == 0:
			_drawer = ""
		_arrange(), _slide, value, 0.19)


func _check_leave() -> void:
	if _drawer.is_empty():
		return
	var p := get_local_mouse_position()
	if _hosts[_drawer].get_rect().has_point(p) or _rails[_drawer].get_rect().has_point(p):
		return
	if not _drag.is_empty() or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or _context.visible:
		_delay.start()
		return
	_slide_to(0.0)


func _raise(root: String) -> void:
	if not root in Layout.EDGES or root in layout.folded:
		_chrome.move_child(_hosts[root], -1)


func _toggle_focus() -> void:
	_maximized = ""
	focus_mode_on = not focus_mode_on
	_cancel_transient()
	_arrange()


func _maximize(key: String) -> void:
	_cancel_transient()
	_maximized = "" if _maximized != "" else key
	_arrange()


func _cancel_transient() -> void:
	if _drag.has("quick"):
		_quick.place_on(layout.quick_edge, editing)
	_delay.stop()
	if _tween != null:
		_tween.kill()
	_drawer = ""
	_slide = 0.0
	_drag.clear()
	_drop.clear()
	_preview.queue_redraw()

# Dragging starts on the tab or grip, never on a page's contents. Use the
# workspace coordinates throughout, including when a floating host moves.
func _tab_input(event: InputEvent, pages: AppTabPages, on_bar: bool) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	var key := pages.current_key()
	if on_bar:
		var i := pages.tabs.bar.get_tab_idx_at_point(event.position)
		if i < 0:
			return
		key = pages.keys()[i]
	if event.button_index == MOUSE_BUTTON_RIGHT and editing:
		_context_menu(key)
	elif event.button_index == MOUSE_BUTTON_LEFT:
		if event.double_click:
			pages.select(key)
			_maximize(key)
		else:
			var root := layout.locate(key)
			_raise(root)
			_begin_drag(event, {"key": key, "window": not on_bar and not root in Layout.EDGES})


func _begin_drag(event: InputEvent, action: Dictionary) -> void:
	# Edge, split and window resizing stay available in normal use.
	if not editing and (action.has("key") or action.has("quick")):
		return
	if not _maximized.is_empty() or not event is InputEventMouseButton \
			or event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	_drag = action.duplicate()
	_drag.start = get_global_transform_with_canvas().affine_inverse() * event.global_position
	_drag.moving = false
	if action.has("key"):
		var root := layout.locate(action.key)
		_drag.root = root
		_drag.offset = _drag.start - _hosts[root].position
	elif action.has("resize"):
		_drag.extent = _hosts[action.resize].size
	elif action.has("edge"):
		_drag.extent = _hosts[action.edge].size
	elif action.has("split"):
		_drag.ratio = action.split.ratio


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and (not _drag.is_empty() or not _maximized.is_empty() or not _drawer.is_empty()):
			_maximized = ""
			_cancel_transient()
			_arrange()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_F2:
			var owner_control := get_viewport().gui_get_focus_owner()
			if not (owner_control is LineEdit or owner_control is TextEdit):
				_toggle_focus()
				get_viewport().set_input_as_handled()
		return
	if _drag.is_empty():
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			var under := get_viewport().gui_get_hovered_control()
			for root: String in layout.windows:
				if under != null and _hosts.has(root) and (_hosts[root] == under or _hosts[root].is_ancestor_of(under)):
					_raise(root)
					break
		return
	if event is InputEventMouseMotion:
		_drag_motion(get_global_transform_with_canvas().affine_inverse() * event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_end_drag()


func _drag_motion(p: Vector2) -> void:
	var delta: Vector2 = p - _drag.start
	if not _drag.moving and delta.length() < UI.s(5):
		return
	_drag.moving = true
	if _drag.has("quick"):
		var area := _center.get_rect()
		var offset := (p - area.get_center()) / area.size.max(Vector2.ONE)
		var edge := "left" if offset.x < 0 else "right"
		if absf(offset.y) >= absf(offset.x):
			edge = "top" if offset.y < 0 else "bottom"
		if _drag.get("preview") != edge:
			_drag.preview = edge
			_quick.place_on(edge, editing)
		return
	if _drag.has("key"):
		_drop = _target(p, _drag.key)
		_preview.queue_redraw()
		return
	if _drag.has("split"):
		var node: Dictionary = _drag.split
		var span := float(_splits[_first(node.b)].get_meta("span"))
		var d := delta.x if node.axis == "x" else delta.y
		node.ratio = clampf(_drag.ratio + d / maxf(1, span), 0.1, 0.9)
	elif _drag.has("edge"):
		var edge: String = _drag.edge
		var axis := 0 if edge in ["left", "right"] else 1
		var d := delta[axis] if edge in ["left", "top"] else -delta[axis]
		layout.sizes[edge] = clampf((_drag.extent[axis] + d) / UI.scale, 48, size[axis] / UI.scale)
	else:
		var host: Control = _hosts[_drag.resize]
		var extent: Vector2 = (_drag.extent + delta).min(size - host.position)
		var r: Array = layout.windows[_drag.resize]
		r[2] = maxf(188, extent.x / UI.scale)
		r[3] = maxf(144, extent.y / UI.scale)
	_arrange()


func _end_drag() -> void:
	var action := _drag
	var target := _drop
	_drag = {}
	_drop = {}
	_preview.queue_redraw()
	if action.has("quick"):
		if action.moving:
			layout.quick_edge = action.preview
		else:
			layout.quick_edge = "bottom" if layout.quick_edge in ["left", "right"] else "right"
		_sync_toolbars()
		_save()
		return
	if not action.moving:
		return
	if not action.has("key"):
		_save()
		return
	if target.is_empty():
		return
	var key: String = action.key
	var rect: Rect2 = target.rect
	if target.has("edge"):
		layout.dock(key, target.edge)
	elif target.has("target"):
		layout.move(key, target.target, target.zone, target.get("index", -1))
	else:
		var pos := rect.position / UI.scale
		var extent := rect.size / UI.scale
		var frame := [pos.x, pos.y, extent.x, extent.y]
		if action.window or (layout.windows.has(action.root) and layout.roots[action.root].get("tabs") == [key]):
			layout.windows[action.root] = frame
		else:
			layout.detach(key, frame)
	_commit.call_deferred()


func _target(p: Vector2, key: String) -> Dictionary:
	if not Rect2(Vector2.ZERO, size).has_point(p):
		return {}
	# At the perimeter a panel always has a way back onto a side, even
	# when that side is empty. The nearest visible panel wins elsewhere.
	var at_header := _hosts.values().any(func(host: Control) -> bool:
		return host.visible and host.get_rect().has_point(p) and p.y - host.position.y < UI.s(36))
	for edge: String in Layout.EDGES:
		var axis := 0 if edge in ["left", "right"] else 1
		var before := edge in ["left", "top"]
		var dist := p[axis] if before else size[axis] - p[axis]
		if dist < UI.s(5 if at_header else 18) or (_rails.has(edge) and _rails[edge].get_rect().has_point(p)):
			var preview := Rect2(Vector2.ZERO, size)
			preview.size[axis] = minf(size[axis] * 0.4, UI.s(320 if axis == 0 else 240))
			if not before:
				preview.position[axis] = size[axis] - preview.size[axis]
			return {"edge": edge, "rect": preview}
	for i in range(_chrome.get_child_count() - 1, -1, -1):
		var host := _chrome.get_child(i) as Control
		if not host.visible or not host.get_rect().has_point(p):
			continue
		var root: Variant = _hosts.find_key(host)
		if root == null:
			continue
		if root == _drag.root and _drag.window:
			continue
		for leaf: Dictionary in layout.leaves(layout.roots[root]):
			var pages := pages_for(leaf.active)
			var r := _local_rect(pages.get_parent())
			if not r.has_point(p):
				continue
			if leaf.tabs == [key]:
				if root in Layout.EDGES:
					return {}
				continue
			var bar := pages.tabs.bar
			if p.y < r.position.y + bar.size.y and bar.is_visible_in_tree():
				var br := _local_rect(bar)
				var index := 0
				var marker := br.position.x
				for j in bar.tab_count:
					if bar.is_tab_hidden(j):
						continue
					var t := bar.get_tab_rect(j)
					if p.x < br.position.x + t.get_center().x:
						break
					index = j + 1
					marker = br.position.x + t.end.x
				return {"target": leaf.active, "zone": "center", "index": index,
					"rect": Rect2(marker - UI.s(2), br.position.y, UI.s(4), br.size.y)}
			var zone := "center"
			var c := r.get_center()
			var offset := p - c
			if offset.abs().max_axis_index() == 0 and absf(offset.x) > UI.s(19):
				zone = "left" if offset.x < 0 else "right"
			elif absf(offset.y) > UI.s(19):
				zone = "top" if offset.y < 0 else "bottom"
			if zone != "center":
				var axis := 0 if zone in ["left", "right"] else 1
				r.size[axis] *= 0.5
				if zone in ["right", "bottom"]:
					r.position[axis] += r.size[axis]
			return {"target": leaf.active, "zone": zone, "cross": c, "rect": r}
	var source: Control = _hosts[_drag.root]
	var moving_window: bool = _drag.window or (layout.windows.has(_drag.root) and layout.roots[_drag.root].get("tabs") == [key])
	var extent := source.size if moving_window else UI.sv(210 if key == "tools" else 360, 420).min(size)
	var pos := p - Vector2(_drag.offset if moving_window else UI.sv(64, 18))
	return {"rect": Rect2(pos.clamp(Vector2.ZERO, size - extent), extent)}


func _local_rect(c: Control) -> Rect2:
	return Rect2(get_global_transform().affine_inverse() * c.global_position, c.size)


func _draw_preview() -> void:
	if _drag.has("key") and _drag.moving:
		for edge: String in Layout.EDGES:
			var horizontal := edge in ["top", "bottom"]
			var extent := UI.sv(82, 5) if horizontal else UI.sv(5, 82)
			var pos := (size - extent) * 0.5
			var axis := 1 if horizontal else 0
			pos[axis] = UI.s(3) if edge in ["top", "left"] else size[axis] - extent[axis] - UI.s(3)
			_preview.draw_rect(Rect2(pos, extent), Color(AppTheme.ACCENT, 0.9))
	if _drop.is_empty():
		return
	var rect: Rect2 = _drop.rect
	_preview.draw_rect(rect, Color(AppTheme.ACCENT, 0.24))
	_preview.draw_rect(rect, AppTheme.ACCENT, false, UI.s(2))
	if _drop.has("cross"):
		var directions := {"left": Vector2.LEFT, "right": Vector2.RIGHT, "top": Vector2.UP, "bottom": Vector2.DOWN, "center": Vector2.ZERO}
		for zone: String in directions:
			var center: Vector2 = _drop.cross + directions[zone] * UI.s(36)
			var active: bool = zone == _drop.zone
			var box := Rect2(center - UI.sv(16, 16), UI.sv(32, 32))
			_preview.draw_style_box(AppTheme.sb(AppTheme.ACCENT if active else AppTheme.SURFACE2, 5, AppTheme.ACCENT, 1), box)
			var icon := UI.icon(ARROWS.get(zone, "columns-3"), 18, AppTheme.ON_ACCENT if active else AppTheme.TEXT)
			_preview.draw_texture(icon, center - icon.get_size() * 0.5)
