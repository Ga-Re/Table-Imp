class_name CampaignUi
extends RefCounted
## Small shared widgets of the campaign view (cards, badges, thumbnails, note lists).


static func status_color(status: String) -> Color:
	match status:
		"active", "running":
			return AppTheme.ACCENT
		"done", "finished":
			return AppTheme.SUCCESS
		"paused":
			return AppTheme.INFO
	return AppTheme.MUTED


static func status_icon(status: String) -> String:
	match status:
		"active", "running":
			return "circle-play"
		"done", "finished":
			return "circle-check"
		"paused":
			return "circle-pause"
	return "circle"


## Small colored pill.
static func badge(text: String, color: Color) -> PanelContainer:
	var l := UI.label(text, "Small")
	l.add_theme_color_override("font_color", color.lightened(0.15))
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.pill(Color(color, 0.16), 9, Color(color, 0.45), 1, 8, 1))
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return p


static func status_badge(pairs: Array, status: String) -> PanelContainer:
	return badge(CampaignOps.label_of(pairs, status), status_color(status))


## Card with a title row (icon, title, optional action controls on the right) above `body`.
static func card(title: String, body: Control, actions: Array = [], icon_name: String = "") -> PanelContainer:
	return UI.card(title, body, actions, icon_name)


## Whole-area clickable card (content does not receive mouse input itself).
static func click_card(content: Control, on_press: Callable, min_w: float = 0.0, min_h: float = 0.0, tooltip: String = "") -> PanelContainer:
	var b := Button.new()
	b.theme_type_variation = "Flat"
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = tooltip
	b.pressed.connect(on_press)
	_ignore_mouse(content)
	var m := UI.margin(content, 0, 12, 10)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(m))
	var p := UI.panel(b, "Card")
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE3.darkened(0.12), 10, AppTheme.BORDER, 1, 0, 0))
	var sync_size := func() -> void:
		if not is_instance_valid(m) or not is_instance_valid(b):
			return                       # the page was rebuilt before the deferred call arrived
		var need := m.get_combined_minimum_size()
		b.custom_minimum_size = Vector2(maxf(need.x, UI.s(min_w)), maxf(need.y, UI.s(min_h)))
	m.minimum_size_changed.connect(sync_size)
	sync_size.call_deferred()
	b.custom_minimum_size = UI.sv(min_w, min_h)
	return p


static func _ignore_mouse(node: Node) -> void:
	if node is Control:
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c in node.get_children():
		_ignore_mouse(c)


## Fixed-size thumbnail of a library item (lazy, via Library.request_thumbnail) with an icon
## fallback while loading / when the item has no picture.
static func thumb(item_id: String, w: float, h: float, fallback_icon: String = "image") -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.cell(AppTheme.BG, 6, AppTheme.BORDER, 1, 0, 0))
	p.custom_minimum_size = UI.sv(w, h)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	p.clip_contents = true
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := UI.icon_rect(fallback_icon, minf(w, h) * 0.45, AppTheme.FAINT)
	p.add_child(ic)
	if item_id.is_empty():
		return p
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.visible = false
	p.add_child(rect)
	# weak references: the row may be rebuilt (freed) before the thumbnail arrives
	var rect_ref: WeakRef = weakref(rect)
	var ic_ref: WeakRef = weakref(ic)
	var on_loaded := func(tex: Variant) -> void:
		var target := rect_ref.get_ref() as TextureRect
		if tex is Texture2D and target != null:
			target.texture = tex
			target.visible = true
			var icon := ic_ref.get_ref() as Control
			if icon != null:
				icon.visible = false
	Library.request_thumbnail(item_id, on_loaded, int(maxf(w, h) * UI.scale))
	# the enlarged picture next to the pointer; clicks still reach the row around it
	if maxf(w, h) < LibHover.SIDE * 0.6 and Library.has_item(item_id):
		p.mouse_filter = Control.MOUSE_FILTER_PASS
		p.tooltip_text = item_name(item_id)
		LibHover.attach(p, func(_at: Vector2) -> Variant: return item_id)
	return p


## Name of a library item, `fallback` if the item is unknown (deleted / library not loaded).
static func item_name(item_id: String, fallback: String = I18n.t("Not found in the library")) -> String:
	if item_id.is_empty():
		return ""
	var item := Library.get_item(item_id)
	return str(item.get("name", fallback)) if not item.is_empty() else fallback


## True if a text input inside `node` currently has keyboard focus (do not rebuild it then).
static func text_focus_inside(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return false
	var f := node.get_viewport().gui_get_focus_owner()
	return f != null and (f is LineEdit or f is TextEdit) and (node == f or node.is_ancestor_of(f))


static func open_note(note_id: String) -> void:
	App.navigate("notes", {"note_id": note_id})


## Rows for a list of light note entries: icon, title, type · context, open button.
## Shows `empty_text` when the list is empty.
static func note_list(entries: Array, empty_text: String, on_delete: Callable = Callable()) -> Control:
	if entries.is_empty():
		return UI.muted(empty_text, true)
	var box := UI.vbox([], 2)
	for e: Dictionary in entries:
		var id := str(e["id"])
		var title := UI.button(str(e["title"]), "file-text", open_note.bind(id), "Flat", I18n.t("Open in Notes"))
		title.alignment = HORIZONTAL_ALIGNMENT_LEFT
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		CampaignUi.ellipsis(title)
		var row := UI.hbox([title, UI.muted(Notes.type_label(str(e.get("type", "note"))))], 8)
		if on_delete.is_valid():
			row.add_child(UI.icon_button("trash-2", I18n.t("Delete note"), on_delete.bind(e), 15))
		box.add_child(row)
	return box


## Up / down arrow buttons for a reorderable row. on_shift.call(delta).
static func shift_buttons(index: int, count: int, on_shift: Callable) -> HBoxContainer:
	var up := UI.icon_button("arrow-up", I18n.t("Move up"), on_shift.bind(-1), 15)
	var down := UI.icon_button("arrow-down", I18n.t("Move down"), on_shift.bind(1), 15)
	up.disabled = index <= 0
	down.disabled = index >= count - 1
	return UI.hbox([up, down], 0)


## Thin horizontal progress bar (0..1) without percentage text.
static func progress(ratio: float) -> ProgressBar:
	var pb := ProgressBar.new()
	pb.min_value = 0.0
	pb.max_value = 1.0
	pb.value = clampf(ratio, 0.0, 1.0)
	pb.show_percentage = false
	pb.custom_minimum_size = UI.sv(120, 12 if AppDesign.has("progress") else 8)
	pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return pb


## Empty state with several action buttons: actions = [[text, icon, Callable, primary: bool], …]
static func empty_actions(icon_name: String, title: String, text: String, actions: Array) -> Control:
	var v := UI.vbox([], 10)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(UI.icon_rect(icon_name, 40, AppTheme.FAINT))
	var t := UI.h2(title)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	if not text.is_empty():
		var m := UI.label(text, "Muted")
		m.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		m.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		m.custom_minimum_size.x = UI.s(380)
		v.add_child(m)
	# wraps in narrow windows (an empty state may offer several actions)
	var row := UI.flow([], 8)
	row.alignment = FlowContainer.ALIGNMENT_CENTER
	for a: Array in actions:
		row.add_child(UI.button(str(a[0]), str(a[1]), a[2], "Primary" if a.size() > 3 and a[3] else ""))
	v.add_child(row)
	var c := CenterContainer.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.custom_minimum_size.y = UI.s(220)
	c.add_child(v)
	return c


## Trim overflowing text of a Label / Button with "…" instead of cutting letters in half.
static func ellipsis(c: Control) -> void:
	c.set("text_overrun_behavior", TextServer.OVERRUN_TRIM_ELLIPSIS)
	if c is Label:
		(c as Label).clip_text = true
	elif c is Button:
		(c as Button).clip_text = true


## Checkbox with clearly visible, HiDPI-scaled marks (the stock theme icons are 16 px dark squares).
static func check(text: String, value: bool, on_toggle: Callable, tooltip: String = "") -> CheckBox:
	var cb := UI.check(text, value, on_toggle)
	var off := UI.icon("circle", 18, AppTheme.MUTED)
	var on := UI.icon("circle-check", 18, AppTheme.SUCCESS)
	for n in ["unchecked", "unchecked_disabled"]:
		cb.add_theme_icon_override(n, off)
	for n in ["checked", "checked_disabled"]:
		cb.add_theme_icon_override(n, on)
	cb.tooltip_text = tooltip
	cb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return cb


## Toggle chip with an outline while unselected (the stock "Chip" has the same fill as a card and
## reads as plain text there).
static func chip(text: String, pressed: bool, on_toggle: Callable) -> Button:
	var b := UI.chip(text, pressed, on_toggle)
	b.add_theme_stylebox_override("normal", AppTheme.pill(AppTheme.SURFACE3, 10, AppTheme.BORDER, 1, 12, 2))
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b
