class_name AppTabPages
extends VBoxContainer
## Tabs (AppTabs) above a set of pages: only the page of the current tab is shown. Used wherever the app switches
## whole pages by tabs (campaign pages, settings, the side panels of Play and the map editor, dialogs).

signal page_changed(key: String)
## A page needs more (or less) width than before (side panels follow it: DockResizer).
signal widest_changed

var tabs: AppTabs
## true = no page ground: the pages stand on the window ground (settings).
var plain := false:
	set(v):
		plain = v
		_ground()
## true = the width comes from the owner only (side panels): a wider page never widens the panel.
var fixed_width := false:
	set(v):
		fixed_width = v
		if _clip != null:
			_clip.fixed = v
var _body: PanelContainer
var _clip: _Pages
var _pages := {}           # key -> Control
var _shown := ""


func _init() -> void:
	add_theme_constant_override("separation", 0)
	tabs = AppTabs.new()
	tabs.tab_selected.connect(_show)
	add_child(tabs)
	_body = PanelContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_body)
	_clip = _Pages.new()
	_body.add_child(_clip)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_ground()


## The page ground of the app theme (empty when a design shows its pattern behind everything, or when plain).
func _ground() -> void:
	if _body != null:
		_body.add_theme_stylebox_override("panel", StyleBoxEmpty.new() if plain else get_theme_stylebox("panel", "TabContainer"))


func add_page(key: String, title: String, icon_name: String, content: Control, tooltip: String = "") -> void:
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pages[key] = content
	_clip.add_child(content)
	content.minimum_size_changed.connect(func() -> void: widest_changed.emit())
	tabs.add_tab(key, title, icon_name, tooltip)
	if _shown.is_empty():
		_shown = key
	content.visible = key == _shown


## The width the widest page needs (also hidden ones): side panels never get narrower than this.
func widest_page() -> float:
	var w := 0.0
	for k: String in _pages:
		w = maxf(w, (_pages[k] as Control).get_combined_minimum_size().x)
	return w


func select(key: String) -> void:
	if not _pages.has(key) or tabs.is_tab_hidden(key):
		return
	tabs.select(key)
	_show(key)


func current_key() -> String:
	return _shown


func page(key: String) -> Control:
	return _pages.get(key) as Control


func keys() -> PackedStringArray:
	return tabs.keys()


## Another content for a page that is there.
func replace_page(key: String, content: Control) -> void:
	var old := page(key)
	if old == null:
		return
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.visible = old.visible
	_pages[key] = content
	_clip.add_child(content)
	_clip.remove_child(old)
	old.queue_free()


func set_page_hidden(key: String, hidden: bool) -> void:
	tabs.set_tab_hidden(key, hidden)      # hiding the current page → tab_selected → _show


func is_page_hidden(key: String) -> bool:
	return tabs.is_tab_hidden(key)


func _show(key: String) -> void:
	if key == _shown or not _pages.has(key):
		return
	_shown = key
	for k: String in _pages:
		(_pages[k] as Control).visible = k == key
	page_changed.emit(key)


## The page area: every page fills it; with `fixed` the pages' widths do not count for the panel width.
class _Pages:
	extends Container
	var fixed := false:
		set(v):
			fixed = v
			update_minimum_size()

	func _init() -> void:
		clip_contents = true
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

	func _get_minimum_size() -> Vector2:
		var m := Vector2.ZERO
		for c: Node in get_children():
			if c is Control and (c as Control).visible:
				m = m.max((c as Control).get_combined_minimum_size())
		if fixed:
			m.x = 0.0
		return m

	func _notification(what: int) -> void:
		if what == NOTIFICATION_SORT_CHILDREN:
			for c: Node in get_children():
				if c is Control and (c as Control).visible:
					fit_child_in_rect(c as Control, Rect2(Vector2.ZERO, size))
