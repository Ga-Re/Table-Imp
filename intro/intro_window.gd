class_name IntroWindow
extends Control
## The introduction over the app window: a moving picture at the left, title and two sentences at the right, below them the
## keys and "Show me". ← → leaf through, the name of the view at the top leads to the others, the search finds every page.

const WIDTH := 960.0
const PICTURE := Vector2(560, 350)

var view := ""
var pages: Array[Dictionary] = []
var at := 0

var _panel: PanelContainer
var _view_btn: MenuButton
var _search: LineEdit
var _body: HBoxContainer
var _picture: PanelContainer
var _stage: IntroStage
var _key_list: ScrollContainer
var _count: Label
var _title: Label
var _text: Label
var _keys: HFlowContainer
var _keys_box: Control
var _show: Button
var _change: Button
var _hits_scroll: ScrollContainer
var _hits: VBoxContainer
var _leaf: HBoxContainer
var _dots: HBoxContainer
var _back: Button
var _next: Button


func setup(to_view: String, page: String = "") -> void:
	view = to_view
	pages = IntroPages.pages(view)
	for i in pages.size():
		if pages[i]["id"] == page:
			at = i


func _init() -> void:
	name = "Intro"
	z_index = 205
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed:
			Intro.close())
	add_child(UI.full_rect(dim))
	_panel = UI.panel(null, "Card")
	_panel.name = "IntroCard"
	_panel.add_child(UI.margin(UI.vbox([_make_head(), _make_body(), _make_hits(), _make_foot()], 14), 18))
	add_child(_panel)
	resized.connect(_place)
	_panel.resized.connect(_place)
	_fill()
	_place()
	if not App.is_headless():
		modulate.a = 0.0
		create_tween().tween_property(self, "modulate:a", 1.0, 0.16)


func _place() -> void:
	_panel.custom_minimum_size.x = minf(UI.s(WIDTH), size.x - UI.s(32))
	var w := _panel.custom_minimum_size.x - UI.s(330 + 60)
	_picture.custom_minimum_size = Vector2(w, w * PICTURE.y / PICTURE.x).min(Vector2(UI.s(PICTURE.x), UI.s(PICTURE.y)))
	_panel.reset_size()
	_panel.position = ((size - _panel.size) * 0.5).floor()

# ---------------------------------------------------------------- parts

func _make_head() -> Control:
	_view_btn = MenuButton.new()
	_view_btn.name = "IntroView"
	_view_btn.theme_type_variation = "Flat"
	_view_btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_view_btn.tooltip_text = I18n.t("Introduction to another view")
	_view_btn.add_theme_font_size_override("font_size", UI.s(17))
	var pm := _view_btn.get_popup()
	for i in IntroPages.VIEWS.size():
		pm.add_icon_item(UI.icon(IntroPages.icon(IntroPages.VIEWS[i]), 16), IntroPages.title(IntroPages.VIEWS[i]), i)
	pm.id_pressed.connect(func(i: int) -> void: go(IntroPages.VIEWS[i]))
	_search = UI.search_box(I18n.t("Search all pages"), _find)
	_search.name = "IntroSearch"
	_search.custom_minimum_size.x = UI.s(230)
	_search.size_flags_horizontal = Control.SIZE_SHRINK_END
	_search.text_submitted.connect(func(_t: String) -> void:
		if _hits.get_child_count() > 0 and _hits.get_child(0) is Button:
			(_hits.get_child(0) as Button).pressed.emit())
	var shut := UI.icon_button("x", I18n.t("Close (Esc)"), Intro.close)
	shut.name = "IntroClose"
	return UI.hbox([_view_btn, UI.icon_rect("chevron-down", 14, AppTheme.MUTED), UI.spacer(), _search, shut], 6)


func _make_body() -> Control:
	_stage = IntroStage.new()
	_key_list = UI.scroll(UI.vbox([], 4))
	_key_list.name = "IntroKeys"
	_picture = PanelContainer.new()
	_picture.name = "IntroPicture"
	_picture.add_theme_stylebox_override("panel", SettingsKit.box(AppTheme.BG.lerp(AppTheme.SURFACE, 0.4), 8, AppTheme.BORDER, 1, 1, 1))
	_picture.clip_contents = true
	_picture.add_child(_stage)
	_picture.add_child(_key_list)
	_picture.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_count = UI.label("", "Small")
	_title = UI.label("", "H2")
	_title.name = "IntroTitle"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.add_theme_font_size_override("font_size", UI.s(20))
	_text = UI.label("")
	_text.name = "IntroText"
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.add_theme_constant_override("line_spacing", UI.s(5))
	for l: Label in [_count, _title, _text]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.custom_minimum_size.x = UI.s(290)
	_keys = UI.flow([], 12)
	_show = UI.button(I18n.t("Show me"), "target", func() -> void: Intro.show_place(pages[at]))
	_show.name = "IntroShow"
	_show.tooltip_text = I18n.t("The introduction steps aside and lights up the place in the app")
	_change = UI.button(I18n.t("Change keys …"), "keyboard", func() -> void:
		Intro.close()
		App.navigate("settings", {"tab": "keys"}))
	_change.name = "IntroChangeKeys"
	var act := UI.hbox([_show, _change], 8)
	_keys_box = UI.margin(_keys, 0, 0, 5)
	var side := UI.vbox([_count, _title, _text, _keys_box, UI.spacer(), act], 10)
	(side.get_child(4) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.custom_minimum_size.x = UI.s(300)
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body = UI.hbox([_picture, side], 24)
	return _body


func _make_hits() -> Control:
	_hits = UI.vbox([], 2)
	_hits.name = "IntroHits"
	_hits_scroll = UI.scroll(_hits)
	_hits_scroll.visible = false
	return _hits_scroll


func _make_foot() -> Control:
	var auto := UI.toggle(I18n.t("Open by itself in new views"), Intro.enabled(), func(on: bool) -> void: App.set_setting(Intro.AUTO, on))
	auto.name = "IntroAuto"
	auto.tooltip_text = I18n.t("Each view explains itself the first time you open it. ? always brings the introduction back.")
	_dots = UI.hbox([], 2)
	_dots.name = "IntroDots"
	_back = UI.button(I18n.t("Back"), "arrow-left", step.bind(-1))
	_back.name = "IntroBack"
	_next = UI.primary(I18n.t("Next"), "", step.bind(1))
	_next.name = "IntroNext"
	_next.custom_minimum_size.x = UI.s(96)
	_leaf = UI.hbox([UI.spacer(), _dots, UI.spacer(), _back, _next], 10)
	_leaf.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([auto, _leaf], 10)

# ---------------------------------------------------------------- pages

func go(to_view: String, page: String = "") -> void:
	at = 0
	setup(to_view, page)
	Intro.mark(view)
	_search.text = ""
	_find("")
	_fill()


## The next or previous page; after the last one the window closes.
func step(by: int) -> void:
	if at + by >= pages.size():
		Intro.close()
		return
	at = clampi(at + by, 0, pages.size() - 1)
	_fill()


func _fill() -> void:
	var p := pages[at]
	_view_btn.text = IntroPages.title(view)
	_view_btn.icon = UI.icon(IntroPages.icon(view), 18)
	_count.text = I18n.t("%d of %d") % [at + 1, pages.size()]
	_title.text = str(p["title"])
	_text.text = str(p["text"])
	var listing: bool = p["id"] == "all_keys"
	_stage.visible = not listing
	_key_list.visible = listing
	_stage.play(str(p["scene"]))
	if listing:
		_list_keys()
	UI.clear(_keys)
	for id: String in p["keys"]:
		if not KeyMap.text(id).is_empty():
			var what := UI.muted(str(KeyMap.action(id)["title"]))
			what.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			_keys.add_child(UI.hbox([cap(KeyMap.text(id)), what], 7))
	_keys_box.visible = _keys.get_child_count() > 0
	_show.visible = not str(p["spot"]).is_empty() and IntroSpot.can_show(p)
	_change.visible = listing or p["id"] == "keys"
	_back.disabled = at == 0
	_next.text = I18n.t("Next") if at < pages.size() - 1 else I18n.t("Done")
	UI.clear(_dots)
	for i in pages.size():
		var d := Dot.new()
		d.lit = i == at
		d.tooltip_text = str(pages[i]["title"])
		d.pressed.connect(func() -> void:
			at = i
			_fill())
		_dots.add_child(d)
	_place.call_deferred()


## Every key of the view, the user's own ones in the accent colour, below them the fixed ones.
func _list_keys() -> void:
	var box := _key_list.get_child(0) as VBoxContainer
	UI.clear(box)
	for scope: String in KeyMap.VIEWS[view]:
		if view.is_empty() == (scope == "app") or not view.is_empty():
			_key_group(box, KeyMap.scope_title(scope), KeyMap.actions(scope).filter(func(a: Dictionary) -> bool: return KeyMap.assigned(a["id"]) != 0).map(func(a: Dictionary) -> Array:
				return [a["title"], KeyMap.text(a["id"]), KeyMap.is_changed(a["id"])]))
	var fixed: Array = [[I18n.t("Introduction"), "?", false], [I18n.t("Cancel, deselect"), "Esc", false]]
	if view in ["play", "map_editor", "scene_editor", "asset_editor"]:
		fixed.append_array([[I18n.t("Remove the selection"), Platform.delete_key(), false], [I18n.t("Move the selection"), "← → ↑ ↓", false]])
	if view in ["play", "map_editor", "scene_editor"]:
		fixed.append([I18n.t("Hold to move the map"), I18n.t("Space"), false])
	_key_group(box, I18n.t("Fixed keys"), fixed)


func _key_group(box: VBoxContainer, title: String, rows: Array) -> void:
	if rows.is_empty():
		return
	var head := UI.label(title, "Small")
	head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	head.add_theme_color_override("font_color", AppTheme.MUTED)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UI.s(22))
	grid.add_theme_constant_override("v_separation", UI.s(4))
	for r: Array in rows:
		var l := UI.label(str(r[0]))
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.tooltip_text = l.text
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", UI.s(12))
		var line := UI.hbox([l, cap(str(r[1]), bool(r[2]))], 6)
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(line)
	var pad := UI.margin(UI.vbox([head, grid], 6), 0, 14, 0)
	pad.add_theme_constant_override("margin_top", UI.s(10))
	pad.add_theme_constant_override("margin_bottom", UI.s(6))
	box.add_child(pad)


## A key as it looks on a keyboard.
static func cap(text: String, own := false) -> PanelContainer:
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", UI.s(12))
	if own:
		l.add_theme_color_override("font_color", AppTheme.ACCENT)
	var p := PanelContainer.new()
	var sb := SettingsKit.box(AppTheme.SURFACE3, 6, Color(AppTheme.ACCENT, 0.8) if own else AppTheme.BORDER, 1, 8, 2)
	sb.border_width_bottom = roundi(UI.s(2.5))
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size.x = UI.s(28)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return p

# ---------------------------------------------------------------- search

func _find(query: String) -> void:
	var on := not query.strip_edges().is_empty()
	if on:
		_hits_scroll.custom_minimum_size.y = _body.size.y
	_body.visible = not on
	_hits_scroll.visible = on
	_leaf.modulate.a = 0.0 if on else 1.0          # nothing to leaf through; the row keeps its height
	_leaf.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
	for b: Button in [_back, _next]:
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE if on else Control.MOUSE_FILTER_STOP
	UI.clear(_hits)
	if not on:
		return
	for p in IntroPages.find(query).slice(0, 30):
		var b := Button.new()
		b.theme_type_variation = "Nav"
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.custom_minimum_size.y = UI.s(48)
		var title := UI.label(str(p["title"]))
		var text := UI.label(str(p["text"]), "Small")
		for l: Label in [title, text]:
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var where := UI.label(IntroPages.title(str(p["view"])), "Small")
		where.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		where.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var texts := UI.vbox([title, text], 0)
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.alignment = BoxContainer.ALIGNMENT_CENTER
		var row := UI.hbox([UI.icon_rect(IntroPages.icon(str(p["view"])), 17, AppTheme.MUTED), texts, where], 12)
		var pad := UI.margin(row, 0, 12, 4)
		for c: Control in [texts, row, pad]:
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(UI.full_rect(pad))
		b.pressed.connect(go.bind(str(p["view"]), str(p["id"])))
		_hits.add_child(b)
	if _hits.get_child_count() == 0:
		_hits.add_child(UI.margin(UI.muted(I18n.t("Nothing found."), true), 12))

# ---------------------------------------------------------------- keys

## Nothing reaches the view below: its keys rest while the introduction is open.
func _unhandled_key_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null:
		return
	get_viewport().set_input_as_handled()
	if not e.pressed or UI.cmd_pressed(e):
		return
	match e.keycode:
		KEY_LEFT, KEY_PAGEUP:
			step(-1)
		KEY_RIGHT, KEY_PAGEDOWN, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if not e.echo:
				step(1)
		KEY_ESCAPE:
			Intro.close()
		_:
			if e.unicode == 63:
				Intro.close()


func _input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.keycode != KEY_ESCAPE:
		return
	get_viewport().set_input_as_handled()
	if _search.has_focus() and not _search.text.is_empty():
		_search.text = ""
		_find("")
	else:
		Intro.close()


## A page: a dot, a bar for the one that is shown.
class Dot:
	extends Button

	var lit := false

	func _init() -> void:
		flat = true
		focus_mode = Control.FOCUS_NONE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		custom_minimum_size = UI.sv(14, 22)
		for st: String in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			add_theme_stylebox_override(st, StyleBoxEmpty.new())

	func _ready() -> void:
		if lit:
			custom_minimum_size.x = UI.s(26)
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)

	func _draw() -> void:
		var h := UI.s(7)
		var w: float = size.x - UI.s(6) if lit else float(h)
		var c: Color = AppTheme.ACCENT if lit else AppTheme.TEXT if is_hovered() else Color(AppTheme.MUTED, 0.6)
		draw_style_box(SettingsKit.box(c, 4), Rect2((size.x - w) * 0.5, (size.y - h) * 0.5, w, h))
