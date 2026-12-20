class_name ListPopup
extends RefCounted
## A small switcher below a button (world area): rows with a check mark on the current one, a search field once the list
## is long, and actions below a line. Used by the world switcher and the campaign switcher.
##   items:  [{label, sub, current: bool, on_pick: Callable}]
##   footer: [[label, icon, Callable]]

const SEARCH_FROM := 6


## The popup below `anchor`. content() builds the same box without a window (tests).
static func open(anchor: Control, items: Array, footer: Array = [], width: float = 340.0) -> PopupPanel:
	var pop := PopupPanel.new()
	pop.name = "ListPopup"
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10.0, AppTheme.BORDER, 1.0, 8.0, 8.0))
	pop.add_child(content(items, footer, width, pop.hide))
	pop.popup_hide.connect(pop.queue_free)
	UI._host(anchor).add_child(pop)
	var at := anchor.get_screen_position() + Vector2(0, anchor.size.y + UI.s(4))
	pop.popup(Rect2i(Vector2i(at), Vector2i.ZERO))
	var search := pop.find_child("Search", true, false) as LineEdit
	if search != null:
		search.grab_focus.call_deferred()
	return pop


static func content(items: Array, footer: Array, width: float, close: Callable) -> VBoxContainer:
	var box := UI.vbox([], 2)
	box.custom_minimum_size.x = UI.s(width)
	var rows := UI.vbox([], 2)
	var empty := UI.muted(I18n.t("Nothing found."))
	empty.visible = false
	if items.size() >= SEARCH_FROM:
		var search := UI.search_box(I18n.t("Search …"))
		search.name = "Search"
		search.text_changed.connect(func(t: String) -> void:
			var q := t.strip_edges().to_lower()
			var shown := 0
			for r: Node in rows.get_children():
				var hit := q.is_empty() or str(r.get_meta("label", "")).to_lower().contains(q)
				(r as Control).visible = hit
				shown += 1 if hit else 0
			empty.visible = shown == 0)
		box.add_child(UI.margin(search, 0, 2, 4))
	for it: Dictionary in items:
		rows.add_child(_row(it, close))
	box.add_child(rows)
	box.add_child(UI.margin(empty, 0, 10, 6))
	if not footer.is_empty():
		box.add_child(UI.sep())
		for f: Array in footer:
			var cb: Callable = f[2]
			var b := UI.button(str(f[0]), str(f[1]), func() -> void:
				close.call()
				cb.call(), "Flat")
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			box.add_child(b)
	return box


static func _row(it: Dictionary, close: Callable) -> Button:
	var b := Button.new()
	b.theme_type_variation = "Flat"
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.set_meta("label", str(it.get("label", "")))
	var name := UI.label(str(it.get("label", "")), "Bold")
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var texts := UI.vbox([name], 0)
	if not str(it.get("sub", "")).is_empty():
		var sub := UI.label(str(it["sub"]), "Small")
		sub.modulate = AppTheme.MUTED
		sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		texts.add_child(sub)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mark := UI.icon_rect("check", 16, AppTheme.ACCENT)
	mark.modulate.a = 1.0 if bool(it.get("current", false)) else 0.0
	var row := UI.hbox([mark, texts], 10)
	for c: Node in row.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := UI.margin(row, 0, 8, 6)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(m))
	b.custom_minimum_size.y = UI.s(44)
	m.minimum_size_changed.connect(func() -> void:
		if is_instance_valid(b) and is_instance_valid(m):
			b.custom_minimum_size.y = maxf(UI.s(44), m.get_combined_minimum_size().y))
	var cb: Callable = it.get("on_pick", Callable())
	b.pressed.connect(func() -> void:
		close.call()
		if cb.is_valid():
			cb.call())
	if bool(it.get("current", false)):
		b.add_theme_stylebox_override("normal", AppTheme.cell(AppTheme.SURFACE3, 6, Color(0, 0, 0, 0), 0, 0, 0))
	return b
