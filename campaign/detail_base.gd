class_name CampaignDetailBase
extends VBoxContainer
## Base of the three detail panels (campaign / session / scene). Provides two-way bound form
## controls: edits write straight into `doc` and are autosaved (debounced) through the view;
## `sync()` pushes external changes back into the controls without disturbing a focused input.

var view: CampaignView
var doc: Dictionary
var kind := ""

var _syncers: Array[Callable] = []
var _body: VBoxContainer
var _scroll: ScrollContainer
var _tabs: TabContainer
var _tab_names: Array[String] = []
var _tab_keys: Array[String] = []        # keys of the tabs made with add_tab() (campaign / session page)


func setup(p_view: CampaignView, p_doc: Dictionary) -> void:
	view = p_view
	doc = p_doc
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)
	build()


## Override: create the UI.
func build() -> void:
	pass


## Refresh from the data layer after an external change. Returns false when a part could not be
## refreshed yet because the user is typing in it (the view retries shortly after).
func sync() -> bool:
	for s in _syncers:
		s.call()
	return true


## True if the panel shows the library item (so Library.item_changed must refresh it).
func uses_item(_id: String) -> bool:
	return false


## Called after any bound field changed (override to update titles etc.).
func field_changed(_key: String) -> void:
	pass


## Mark the document dirty (debounced autosave; immediate for discrete actions).
func changed(immediate: bool = false) -> void:
	view.touch(kind, doc, immediate)

# ---------------------------------------------------------------- page scaffold

## Fixed header above a scrolling column of sections. Returns the column.
func page(header: Control) -> VBoxContainer:
	add_child(UI.margin(header, 0, 22, 14))
	add_child(UI.sep())
	_body = UI.vbox([], 14)
	_scroll = UI.scroll(UI.margin(_body, 0, 22, 16))
	add_child(_scroll)
	return _body

## Fixed header above tabs (add_tab), like the scene page.
func tab_page(header: Control) -> void:
	add_child(UI.margin(header, 0, 22, 14))
	_tabs = TabContainer.new()
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.add_theme_constant_override("icon_separation", UI.s(6))
	add_child(_tabs)


## A scrolling tab; returns its column.
func add_tab(key: String, title: String, icon_name: String) -> VBoxContainer:
	var box := UI.vbox([], 14)
	_tabs.add_child(UI.scroll(UI.margin(box, 0, 22, 16)))
	var i := _tabs.get_tab_count() - 1
	_tabs.set_tab_title(i, title)
	_tabs.set_tab_tooltip(i, title)
	_tabs.set_tab_icon(i, UI.icon(icon_name, 16))
	_tab_keys.append(key)
	_tab_names.append(title)
	return box


## A tab whose content fills the page instead of scrolling (maps).
func add_fill_tab(key: String, title: String, icon_name: String, content: Control) -> void:
	_tabs.add_child(UI.margin(content, 0, 16, 12))
	var i := _tabs.get_tab_count() - 1
	_tabs.set_tab_title(i, title)
	_tabs.set_tab_tooltip(i, title)
	_tabs.set_tab_icon(i, UI.icon(icon_name, 16))
	_tab_keys.append(key)
	_tab_names.append(title)


## After the last add_tab(): open the tab this kind of page showed last and remember later changes.
func tabs_done() -> void:
	show_tab(str(view.page_tabs.get(kind, "")))
	_tabs.tab_changed.connect(func(i: int) -> void:
		if i >= 0 and i < _tab_keys.size():
			view.page_tabs[kind] = _tab_keys[i]
			_fit_tabs()
			tab_shown(_tab_keys[i]))
	_tabs.resized.connect(_fit_tabs)


## Every tab stays visible (no scroll arrows): in a narrow window only the current one keeps its title, the others
## show their icon and a tooltip.
func _fit_tabs() -> void:
	if _tab_keys.is_empty() or _tabs.size.x < 1.0:
		return
	for i in _tab_keys.size():
		_tabs.set_tab_title(i, _tab_names[i])
	_tabs.clip_tabs = false                # the real width of all tabs
	var all_fit := _tabs.get_tab_bar().get_combined_minimum_size().x <= _tabs.size.x
	if not all_fit:
		for i in _tab_keys.size():
			_tabs.set_tab_title(i, _tab_names[i] if i == _tabs.current_tab else "")
	_tabs.clip_tabs = true


func show_tab(key: String) -> bool:
	var i := _tab_keys.find(key)
	if i < 0 or _tabs == null or _tabs.is_tab_hidden(i):
		return false
	_tabs.current_tab = i
	return true


func current_tab_key() -> String:
	return _tab_keys[_tabs.current_tab] if _tabs != null and _tabs.current_tab >= 0 and _tabs.current_tab < _tab_keys.size() else ""


## Hides the tabs of switched-off modules ({tab index: module key}); a hidden current tab gives way to the first one.
func hide_module_tabs(cid: String, by_tab: Dictionary) -> void:
	for i: int in by_tab:
		var off := not CampaignSettings.module_on(cid, str(by_tab[i]))
		if off and _tabs.current_tab == i:
			_tabs.current_tab = 0
		_tabs.set_tab_hidden(i, off)
	_fit_tabs()


## Override: the user switched to this tab.
func tab_shown(_key: String) -> void:
	pass

# ---------------------------------------------------------------- bound controls

func bind_line(key: String, placeholder: String = "") -> LineEdit:
	var e := UI.line_edit(placeholder, str(doc.get(key, "")))
	e.text_changed.connect(func(t: String) -> void:
		doc[key] = t
		changed()
		field_changed(key))
	_syncers.append(func() -> void:
		if is_instance_valid(e) and not e.has_focus() and e.text != str(doc.get(key, "")):
			e.text = str(doc.get(key, "")))
	return e


func bind_option(key: String, pairs: Array) -> OptionButton:
	var o := UI.option(pairs, doc.get(key, ""), func(v: Variant) -> void:
		doc[key] = v
		changed(true)
		field_changed(key))
	_syncers.append(func() -> void:
		if is_instance_valid(o) and UI.option_value(o) != doc.get(key, ""):
			UI.option_select(o, doc.get(key, "")))
	return o


func bind_spin(key: String, min_v: float, max_v: float) -> SpinBox:
	var sp := UI.spin(min_v, max_v, 1, Store.f(doc.get(key, 0)))
	sp.value_changed.connect(func(v: float) -> void:
		doc[key] = int(v)
		changed()
		field_changed(key))
	_syncers.append(func() -> void:
		if is_instance_valid(sp) and not sp.get_line_edit().has_focus() and int(sp.value) != Store.i(doc.get(key, 0)):
			sp.set_value_no_signal(Store.f(doc.get(key, 0))))
	return sp


func bind_markdown(key: String, min_height: float = 240.0, mode: String = "split") -> MarkdownEditor:
	var ed := MarkdownEditor.new()
	ed.text = str(doc.get(key, ""))
	ed.custom_minimum_size.y = UI.s(min_height)
	ed.set_mode(mode)
	ed.text_changed.connect(func(t: String) -> void:
		doc[key] = t
		changed()
		field_changed(key))
	ed.link_clicked.connect(open_link)
	_syncers.append(func() -> void:
		if is_instance_valid(ed) and not CampaignUi.text_focus_inside(ed) and ed.text != str(doc.get(key, "")):
			ed.text = str(doc.get(key, "")))
	return ed


## Markdown link handler: [[wikilinks]] open the note with that title, URLs open in the browser.
func open_link(meta: String) -> void:
	if meta.begins_with("note:"):
		var title := meta.trim_prefix("note:").to_lower()
		for e in Notes.list_notes():
			if str(e["title"]).to_lower() == title:
				CampaignUi.open_note(str(e["id"]))
				return
		App.toast(tr("No note titled “%s” found.") % meta.trim_prefix("note:"), "warning")
	elif meta.begins_with("http://") or meta.begins_with("https://"):
		OS.shell_open(meta)


## Replace the children of `box` unless the user is typing inside it. Returns false if skipped.
func rebuild_box(box: Container, fill: Callable) -> bool:
	if CampaignUi.text_focus_inside(box):
		return false
	UI.clear(box)
	fill.call()
	return true
