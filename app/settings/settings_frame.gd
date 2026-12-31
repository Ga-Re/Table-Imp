class_name SettingsFrame
extends Control
## What the settings window and the world window have in common: groups of pages at the left with a search field, the chosen
## page at the right, messages at the bottom. Subclasses set `groups`, `pages` and `helps` in _init(), make the pages and
## put the parts together (_make_side, _make_tabs, _make_toasts).
##
## Only the colours of the design are used, no drawn frames (AppDesign.plainly).

## Width of the list of pages (logical px).
const NAV_W := 226.0

var groups: Array = []                   # [title, [page keys]]
var pages: Dictionary = {}               # key -> [title, icon, one line about it]
var helps: Dictionary = {}               # key -> the longer explanation

var _tabs: AppTabPages                   # the pages; its own tab strip is hidden, _nav takes its place
var _nav: Dictionary = {}                # page key -> Button in the list at the left
var _bodies: Dictionary = {}             # page key -> the page (SettingsPage or an embedded panel)
var _scrolls: Dictionary = {}            # page key -> its ScrollContainer
var _nav_group := ButtonGroup.new()
var _search: LineEdit
var _nav_list: VBoxContainer
var _hits: VBoxContainer
var _toasts: VBoxContainer


func _init() -> void:
	theme = AppDesign.plainly(AppTheme.build)


func scroll_of(key: String) -> int:
	return (_scrolls[key] as ScrollContainer).scroll_vertical if is_instance_valid(_scrolls.get(key)) else 0


func scroll_to(key: String, y: int) -> void:
	for i in 3:                                  # the page knows its height after its first layouts
		await get_tree().process_frame
	if is_instance_valid(_scrolls.get(key)):
		(_scrolls[key] as ScrollContainer).scroll_vertical = y


func _show_tab(_key: String) -> void:
	pass


func _make_tabs() -> void:
	_tabs = AppTabPages.new()
	_tabs.plain = true
	_tabs.fixed_width = true
	_tabs.tabs.visible = false
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL


## The list of pages with its search field.
func _make_side() -> Control:
	_nav_list = UI.vbox([], 2)
	for g: Array in groups:
		var title := UI.label(I18n.t(str(g[0])), "Small")
		title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		title.add_theme_color_override("font_color", AppTheme.MUTED)
		var pad := UI.margin(title, 0, 12, 0)
		pad.add_theme_constant_override("margin_top", UI.s(12 if _nav_list.get_child_count() > 0 else 2))
		pad.add_theme_constant_override("margin_bottom", UI.s(3))
		_nav_list.add_child(pad)
		for key: String in g[1]:
			_nav_list.add_child(_nav_button(key))
	_hits = UI.vbox([], 2)
	_hits.name = "Hits"
	_hits.visible = false
	var lists := UI.vbox([_nav_list, _hits], 0)
	var scroll := UI.scroll(lists)                # a low window: the list scrolls by itself
	scroll.name = "SettingsNav"
	scroll.follow_focus = true
	_search = UI.search_box(tr("Search"), _find)
	_search.name = "Search"
	_search.text_submitted.connect(func(_t: String) -> void:
		if _hits.get_child_count() > 0 and _hits.get_child(0) is Button:
			(_hits.get_child(0) as Button).pressed.emit())
	var side := PanelContainer.new()
	var side_color := AppTheme.BG.lerp(AppTheme.SURFACE, 0.35)
	side.add_theme_stylebox_override("panel", SettingsKit.box(side_color, 0, Color.TRANSPARENT, 0, 12, 14))
	side.add_child(UI.vbox([_search, scroll], 10))
	side.custom_minimum_size.x = UI.s(NAV_W)
	return side


static func _side_line() -> Control:
	var line := ColorRect.new()
	line.color = AppTheme.BORDER
	line.custom_minimum_size.x = maxf(1.0, UI.scale * 0.5)
	return line


func _make_toasts() -> void:
	_toasts = UI.vbox([], 8)
	_toasts.alignment = BoxContainer.ALIGNMENT_END
	_toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toasts.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_toasts.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_toasts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toasts.offset_right = -UI.s(18)
	_toasts.offset_bottom = -UI.s(18)
	add_child(_toasts)


func _title(key: String) -> String:
	return I18n.t(str(pages[key][0]))


## An entry of the list at the left: opens its page.
func _nav_button(key: String) -> Button:
	var b := Button.new()
	b.name = "Nav_" + key
	b.theme_type_variation = "Nav"
	b.text = _title(key)
	b.icon = UI.icon(str(pages[key][1]), 17)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.toggle_mode = true
	b.button_group = _nav_group
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.pressed.connect(func() -> void: _show_tab(key))
	_nav[key] = b
	return b


func _mark_nav(key: String) -> void:
	for k: String in _nav:
		(_nav[k] as Button).set_pressed_no_signal(k == key)


# ---------------------------------------------------------------- search

## Everything that can be found: pages, sections and single settings. -> [{page, title, text, node}]
func _all_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g: Array in groups:
		for key: String in g[1]:
			if _tabs.is_page_hidden(key):
				continue
			out.append({"page": key, "title": _title(key), "text": "%s %s" % [I18n.t(str(pages[key][2])), I18n.t(str(helps.get(key, "")))], "node": null})
			_collect(_bodies[key], key, "", out)
	return out


func _collect(n: Node, key: String, section: String, out: Array[Dictionary]) -> void:
	if n.has_meta("section"):
		section = str(n.get_meta("section"))
		if not section.is_empty():
			out.append({"page": key, "title": section, "text": "", "node": n})
	if n.has_meta("find"):
		var f: Dictionary = n.get_meta("find")
		var text := "%s %s" % [section, f["text"]]
		var c := n.get_meta("control") as Control
		if c is OptionButton:
			for i in (c as OptionButton).item_count:
				text += " " + (c as OptionButton).get_item_text(i)
		elif c != null and c.has_meta("tiles"):
			for t: Control in (c.get_meta("tiles") as Dictionary).values():
				text += " " + t.tooltip_text
		out.append({"page": key, "title": str(f["title"]), "text": text, "node": n})
	elif n is CheckButton and not (n as CheckButton).text.is_empty():      # a switch of an embedded panel
		out.append({"page": key, "title": (n as CheckButton).text, "text": (n as CheckButton).tooltip_text, "node": n})
	for c: Node in n.get_children():
		_collect(c, key, section, out)


## The settings that fit: all words are in it; a title that fits comes before a text that does.
func hits(query: String) -> Array[Dictionary]:
	var words := query.to_lower().split(" ", false)
	var first: Array[Dictionary] = []
	var rest: Array[Dictionary] = []
	var seen := {}
	for e in _all_entries():
		var title := str(e["title"]).to_lower()
		var all := title + " " + str(e["text"]).to_lower() + " " + _title(str(e["page"])).to_lower()
		var id := "%s|%s" % [e["page"], title]
		if seen.has(id) or not Array(words).all(func(w: String) -> bool: return all.contains(w)):
			continue
		seen[id] = true
		if Array(words).any(func(w: String) -> bool: return title.contains(w)):
			first.append(e)
		else:
			rest.append(e)
	first.append_array(rest)
	return first


func _find(query: String) -> void:
	var on := not query.strip_edges().is_empty()
	_nav_list.visible = not on
	_hits.visible = on
	UI.clear(_hits)
	if not on:
		return
	var found := hits(query)
	for e in found.slice(0, 14):
		var b := Button.new()
		b.theme_type_variation = "Nav"
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.custom_minimum_size.y = UI.s(46)
		b.tooltip_text = str(e["title"])
		var title := UI.label(str(e["title"]))
		var where := UI.label(_title(str(e["page"])), "Small")
		for l: Label in [title, where]:
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var texts := UI.vbox([title, where], 0)
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := UI.hbox([UI.icon_rect(str(pages[e["page"]][1]), 16, AppTheme.MUTED), texts], 10)
		var pad := UI.margin(row, 0, 12, 4)
		for c: Control in [texts, row, pad]:
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(UI.full_rect(pad))
		b.pressed.connect(_go.bind(str(e["page"]), e["node"]))
		_hits.add_child(b)
	if found.is_empty():
		_hits.add_child(UI.margin(UI.muted(tr("Nothing found."), true), 12))


## Shows the page of a hit, scrolls to it and lights it up for a moment.
func _go(key: String, node: Variant) -> void:
	_show_tab(key)
	if not is_instance_valid(node) or not (node is Control):
		return
	for i in 2:
		await get_tree().process_frame
	if not is_instance_valid(node):
		return
	var c := node as Control
	var scroll: ScrollContainer = _scrolls[key]
	if not scroll.is_ancestor_of(c):
		return                                   # a design in its own list
	var inner := scroll.get_child(0) as Control
	var y := c.get_global_rect().position.y - inner.get_global_rect().position.y
	scroll.scroll_vertical = maxi(0, roundi(y - scroll.size.y * 0.3))
	if App.is_headless():
		return
	var light := Panel.new()
	light.add_theme_stylebox_override("panel", SettingsKit.box(Color(AppTheme.ACCENT, 0.22), 8))
	light.mouse_filter = Control.MOUSE_FILTER_IGNORE
	light.top_level = true
	c.add_child(light)
	await get_tree().process_frame
	if not is_instance_valid(c) or not is_instance_valid(light):
		return
	light.global_position = c.global_position
	light.size = c.size
	var tw := light.create_tween()
	tw.tween_interval(0.5)
	tw.tween_property(light, "modulate:a", 0.0, 0.7)
	tw.tween_callback(light.queue_free)


func _unhandled_key_input(event: InputEvent) -> void:
	if UI.is_cmd_key(KeyMap.read("", event), KEY_F):
		_search.grab_focus()
		_search.select_all()
		accept_event()

# ---------------------------------------------------------------- messages

## The app shows its messages in the main window, which may lie behind this one: they are shown here too while this window
## is in use.
func _on_toast(text: String, kind: String) -> void:
	var w := get_window()
	if w == get_tree().root or not w.visible or not w.has_focus():
		return
	var color: Color = {"success": AppTheme.SUCCESS, "warning": AppTheme.WARNING, "error": AppTheme.DANGER}.get(kind, AppTheme.INFO)
	var l := UI.label(text)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(280)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", SettingsKit.box(AppTheme.SURFACE3, 10, AppTheme.BORDER, 1, 14, 10))
	p.add_child(UI.hbox([UI.icon_rect({"success": "circle-check", "warning": "triangle-alert", "error": "circle-alert"}.get(kind, "info"), 18, color), l], 10))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toasts.add_child(p)
	var tw := p.create_tween()
	tw.tween_interval(6.0 if kind == "error" else 3.5)
	tw.tween_property(p, "modulate:a", 0.0, 0.3)
	tw.tween_callback(p.queue_free)
