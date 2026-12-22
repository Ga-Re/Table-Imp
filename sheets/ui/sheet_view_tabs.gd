class_name SheetViewTabs
extends SheetView
## View kind "tabs" (design 5.3, default for "edit"): the header (template views.tabs.header, e.g. identity) and the combat
## strip (views.tabs.strip) stay visible above the tab pages; the tabs come from views.tabs.tabs (built-in templates:
## Abilities & skills, Combat, Spells, Features & feats, Equipment, Personality, Notes). Each page scrolls on its own, so
## the host does not scroll this view.
##
## Every page is built at once (tests and hooks find every widget), but only the visible page refreshes after a change;
## the others are marked stale and refresh when they are shown. A tab with show_if (e.g. Spells: "@spell.any or
## @helper == 0") is hidden while it is false. The last tab is remembered per character (setting "sheet_tab").

const SETTING := "sheet_tab"
const MAX_REMEMBERED := 200
## Tab id -> icon.
const ICONS := {"abilities": "dices", "combat": "swords", "spells": "wand-sparkles", "features": "sparkles", "equipment": "package",
	"personality": "drama", "notes": "notebook-pen"}

var pages: AppTabPages
## The fixed part above the tabs (header + strip).
var top_box: VBoxContainer
var _page_widgets: Dictionary = {}       # tab key -> Array[SheetWidget]
var _stale: Dictionary = {}              # tab key -> true
var _fixed_widgets: Array[SheetWidget] = []
var _tabs: Array[Dictionary] = []        # tab nodes (id, title, sections, show_if)


func rebuild() -> void:
	clear_view()
	_page_widgets.clear()
	_stale.clear()
	_fixed_widgets.clear()
	_tabs.clear()
	pages = null
	top_box = null
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(10))
	if session == null:
		return
	var t := template()
	if t == null:
		return
	var v := t.view("tabs")
	if v.is_empty() or not (v.get("tabs") is Array):
		v = _fallback_view(t)
	top_box = UI.vbox([], 10)
	top_box.name = "Top"
	for part: String in ["header", "strip"]:
		var before := _widgets.size()
		for sid: Variant in v.get(part, []) if v.get(part) is Array else []:
			var box := section_box(str(sid))
			if box != null:
				top_box.add_child(box)
		_fixed_widgets.append_array(_widgets.slice(before))
	if top_box.get_child_count() > 0:
		add_child(top_box)
	pages = AppTabPages.new()
	pages.name = "Pages"
	pages.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(pages)
	for tab: Variant in v.get("tabs", []):
		if not (tab is Dictionary):
			continue
		var td: Dictionary = tab
		var key := str(td.get("id", "tab%d" % _tabs.size()))
		var col := UI.vbox([], 12)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var before := _widgets.size()
		for sid: Variant in td.get("sections", []) if td.get("sections") is Array else []:
			var box := section_box(str(sid))
			if box != null:
				col.add_child(box)
		var page_ws: Array[SheetWidget] = []
		page_ws.assign(_widgets.slice(before))
		_page_widgets[key] = page_ws
		var m := UI.margin(col, 0, 2, 10)
		m.add_theme_constant_override("margin_right", UI.s(12))
		var sc := UI.scroll(m)
		sc.name = "Page_" + key
		pages.add_page(key, SheetTemplate.text_of(td.get("title", ""), RuleSet.pretty(key)), str(ICONS.get(key, "file-text")), sc)
		_tabs.append(td)
	pages.page_changed.connect(_on_page_changed)
	_update_tabs()
	var want := _remembered()
	if not want.is_empty() and pages.page(want) != null and not pages.is_page_hidden(want):
		pages.select(want)


## Visibility of sections and tabs, the fixed widgets and the current page now; the other pages when they are shown.
func refresh(keys: Array = []) -> void:
	_update_visibility()
	_update_tabs()
	for w: SheetWidget in _fixed_widgets:
		if is_instance_valid(w) and (keys.is_empty() or w.wants(keys)):
			w.refresh_soon()
	var cur := current_tab()
	for key: Variant in _page_widgets:
		if str(key) == cur:
			_refresh_page(str(key), keys)
		else:
			_stale[key] = true


## A host test hook (5.1). A control on a stale page is refreshed first, so it always shows the current values.
func hook(hook_name: String) -> Object:
	catch_up()
	for w: SheetWidget in _fixed_widgets:
		if is_instance_valid(w):
			var o := w.hook(hook_name)
			if o != null:
				return o
	for key: Variant in _page_widgets:
		for w: SheetWidget in _page_widgets[key]:
			if not is_instance_valid(w):
				continue
			var o2 := w.hook(hook_name)
			if o2 != null:
				if _stale.has(key):
					_refresh_page(str(key), [])
				return o2
	return super.hook(hook_name)


## Shows the tab that holds `c` and scrolls its page to it (tours, screenshots, "go to" links). -> false when not here.
func reveal(c: Control) -> bool:
	if pages == null or c == null or not is_instance_valid(c):
		return false
	if top_box != null and top_box.is_ancestor_of(c):
		return true
	for key: String in pages.keys():
		var pg := pages.page(key)
		if pg != null and pg.is_ancestor_of(c):
			select_tab(key)
			if pg is ScrollContainer:
				(pg as ScrollContainer).ensure_control_visible.call_deferred(c)
			return true
	return false


## The key of the shown tab ("" without tabs).
func current_tab() -> String:
	return pages.current_key() if pages != null else ""


## Shows a tab (refreshes it when stale).
func select_tab(key: String) -> void:
	if pages != null:
		pages.select(key)


## Tab keys in order (hidden ones included).
func tab_keys() -> PackedStringArray:
	return pages.keys() if pages != null else PackedStringArray()


## The shown title of a tab.
func tab_title(key: String) -> String:
	for td: Dictionary in _tabs:
		if str(td.get("id", "")) == key:
			return SheetTemplate.text_of(td.get("title", ""), RuleSet.pretty(key))
	return ""


## Is a page waiting for its refresh (tests)?
func is_stale(key: String) -> bool:
	return _stale.has(key)


func _refresh_page(key: String, keys: Array) -> void:
	_stale.erase(key)
	for w: SheetWidget in _page_widgets.get(key, []):
		if is_instance_valid(w) and (keys.is_empty() or w.wants(keys)):
			w.refresh_soon()


func _on_page_changed(key: String) -> void:
	if _stale.has(key):
		_refresh_page(key, [])
	_remember(key)


func _update_tabs() -> void:
	if pages == null or session == null:
		return
	for td: Dictionary in _tabs:
		var key := str(td.get("id", ""))
		var off := not _shown(td)
		if pages.is_page_hidden(key) != off:
			pages.set_page_hidden(key, off)


func _remembered() -> String:
	var all: Variant = App.get_setting(SETTING, {})
	if all is Dictionary and session != null:
		return str((all as Dictionary).get(session.id, ""))
	return ""


func _remember(key: String) -> void:
	if session == null:
		return
	var cur: Variant = App.get_setting(SETTING, {})
	var all: Dictionary = (cur as Dictionary).duplicate() if cur is Dictionary else {}
	if str(all.get(session.id, "")) == key:
		return
	all.erase(session.id)
	all[session.id] = key
	while all.size() > MAX_REMEMBERED:
		all.erase(all.keys()[0])
	App.set_setting(SETTING, all)


## A template without a tabs view: one tab with every section of its paper view.
func _fallback_view(t: SheetTemplate) -> Dictionary:
	var secs: Array = []
	for sid: String in t.view_sections("paper"):
		secs.append(sid)
	if secs.is_empty():
		secs = (t.data.get("sections", {}) as Dictionary).keys()
	return {"header": [], "strip": [], "tabs": [{"id": "sheet", "title": {"en": "Sheet", "de": "Bogen"}, "sections": secs}]}
