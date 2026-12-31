class_name LibRecentStrip
extends HBoxContainer
## The entries used last (LibOrganizer.recent), as small pictures above the grid of an AssetBrowser: click = select,
## double click = use, drag like from the grid, right click = the entry's menu. Only what fits the browser's filter, and
## only while the list below is long enough to look for something and nothing is searched.

const TILE := 42.0
const MANY := 12                         # shorter lists need no shortcut
const MOST := 14

var _browser: AssetBrowser
var _tiles := UI.hbox([], 4)
var _shown: Array = []


func setup(browser: AssetBrowser) -> LibRecentStrip:
	_browser = browser
	name = "Recent"
	add_theme_constant_override("separation", UI.s(6))
	var mark := UI.icon_button("history", I18n.t("Recently used"), _menu, 15)
	mark.custom_minimum_size = Vector2.ZERO
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(mark)
	var clip := Control.new()                # as many as fit, no scroll bar
	clip.clip_contents = true
	clip.custom_minimum_size.y = UI.s(TILE)
	clip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clip.add_child(_tiles)
	clip.resized.connect(_fit.bind(clip))
	_tiles.minimum_size_changed.connect(_fit.bind(clip))
	add_child(clip)
	visible = false
	Library.organizer.changed.connect(func(section: String) -> void:
		if section == "recent" and is_instance_valid(_browser):
			refresh())
	return self


## Whole tiles only: one that would be cut in the middle stays away.
func _fit(clip: Control) -> void:
	_tiles.size = Vector2(_tiles.get_combined_minimum_size().x, clip.size.y)
	var x := 0.0
	for t: Control in _tiles.get_children():
		x += t.get_combined_minimum_size().x
		t.modulate.a = 1.0 if x <= clip.size.x else 0.0
		t.mouse_filter = Control.MOUSE_FILTER_STOP if x <= clip.size.x else Control.MOUSE_FILTER_IGNORE
		x += UI.s(4)


## After every fill of the list, and when something was used.
func refresh() -> void:
	var ids: Array = []
	if _browser.show_recent and not _browser.recent_order and _browser.listed_ids().size() > MANY and not _browser.is_narrowed():
		var f := _browser.effective_filter()
		for id: String in Library.organizer.recent():
			if ids.size() < MOST and Library.matches(id, f):
				ids.append(id)
	visible = not ids.is_empty()
	if ids == _shown:
		return
	_shown = ids
	UI.clear(_tiles)
	for id: String in ids:
		_tiles.add_child(_tile(id))


func _tile(id: String) -> Button:
	var it := Library.get_item(id)
	var b := Button.new()
	b.name = "Recent_" + id
	b.theme_type_variation = "Flat"
	b.focus_mode = Control.FOCUS_NONE
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.tooltip_text = str(it["name"])
	b.custom_minimum_size = UI.sv(TILE, TILE)
	b.icon = Library.kind_icon(it)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.expand_icon = true
	for state: String in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(state, AppTheme.sb(Color(AppTheme.SURFACE2, 1.0 if state == "normal" else 0.6), 5, AppTheme.ACCENT if state != "normal" else Color.TRANSPARENT, 1, 2, 2))
	if str(it["kind"]) in ["sound", "handout", "light"]:      # nothing to see: the name tells them apart
		b.text = str(it["name"])
		b.clip_text = true
		b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.expand_icon = false
		b.add_theme_constant_override("icon_max_width", UI.s(16))
		b.custom_minimum_size.x = UI.s(116)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	else:
		var me := weakref(b) as WeakRef
		Library.request_thumbnail(id, func(tex: Texture2D) -> void:
			var t := me.get_ref() as Button
			if t != null and tex != null:
				t.icon = tex, 96)
	b.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb == null or not mb.pressed:
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_browser.show_entry(id)
			_browser.context_requested.emit(Library.get_item(id))
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.double_click:
			_browser.item_activated.emit(Library.get_item(id)))
	b.pressed.connect(_browser.show_entry.bind(id))
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		DragCard.put(b, str(it["name"]), b.icon)
		return {"type": "library_item", "id": id, "ids": [id], "kind": str(it["kind"]), "category": str(it["category"])}, Callable(), Callable())
	return b


func _menu() -> void:
	UI.context_menu(self, [[I18n.t("Clear history"), "trash-2", Library.organizer.remember.bind("")]])
