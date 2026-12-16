extends Node
## Package 2, task 1: the one tab strip of the app (AppTabs) and its pages (AppTabPages): the narrow-window rule
## (all titles → only the current one → "More ▾"), badges, hidden tabs, language change, design pictures.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/app_tabs_test.gd

var failures := 0
var _host: Control


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	AppLooks.apply("standard")
	_host = VBoxContainer.new()
	_host.theme = AppTheme.build()
	add_child(_host)
	await _rule()
	await _hidden()
	await _badges()
	await _language()
	await _design()
	await _pages()
	_host.queue_free()
	AppLooks.apply("standard")
	I18n.setup(I18n.DEFAULT)


func _strip() -> AppTabs:
	var t := AppTabs.new()
	var defs := [["a", "Overview", "house"], ["b", "Sessions", "calendar"], ["c", "Scenes", "flag"], ["d", "Notes", "notebook-pen"], ["e", "Settings", "settings"]]
	for d: Array in defs:
		t.add_tab(str(d[0]), str(d[1]), str(d[2]))
	return t


func _width(w: float) -> void:
	_host.custom_minimum_size.x = w
	_host.size = Vector2(w, 60)
	await _frames(3)


func _fits(t: AppTabs, what: String) -> void:
	check(t.get_combined_minimum_size().x <= t.size.x + 0.5, "%s: the strip fits (needs %d, has %d)" % [what, int(t.get_combined_minimum_size().x), int(t.size.x)])
	check(not t.overflow_keys().has(t.current_key()), "%s: the current tab is never in the More menu" % what)


func _rule() -> void:
	var t := _strip()
	_host.add_child(t)
	await _width(900)
	check(t.fit_level() == 0, "900 px: every tab with its title (level %d)" % t.fit_level())
	for i in t.bar.tab_count:
		check(not t.bar.get_tab_title(i).is_empty(), "900 px: tab %d shows its title" % i)
	check(not t.more.visible, "900 px: no More button")
	_fits(t, "900")
	# only icons + the current title fit
	await _width(330)
	check(t.fit_level() == 1, "330 px: only the current tab keeps its title (level %d)" % t.fit_level())
	for i in t.bar.tab_count:
		if i == t.bar.current_tab:
			check(not t.bar.get_tab_title(i).is_empty(), "330 px: the current tab keeps its title")
		else:
			check(t.bar.get_tab_title(i).is_empty(), "330 px: tab %d shows only its icon" % i)
			check(not t.bar.get_tab_tooltip(i).is_empty(), "330 px: tab %d has its title as tooltip" % i)
	_fits(t, "330")
	await _width(140)
	check(t.fit_level() == 2, "140 px: the More menu is used (level %d)" % t.fit_level())
	check(not t.overflow_keys().is_empty(), "140 px: some tabs are in the More menu")
	check(t.more.visible, "140 px: the More button is shown")
	_fits(t, "140")
	t.select("e")
	await _frames(3)
	check(t.current_key() == "e" and not t.overflow_keys().has("e"), "140 px: the selected tab comes out of the More menu")
	_fits(t, "140 after select")
	# picking from the More menu selects that tab
	var got: Array = []
	t.tab_selected.connect(func(k: String) -> void: got.append(k))
	var pick := str(t.overflow_keys()[0])
	t.pick_overflow(pick)
	await _frames(2)
	check(got == [pick] and t.current_key() == pick, "More menu: picking %s selects it (got %s)" % [pick, str(got)])
	# no scroll arrows, never a tab out of reach
	check(not t.bar.clip_tabs, "the bar never clips into scroll arrows")
	await _width(900)
	check(t.fit_level() == 0 and t.overflow_keys().is_empty(), "back to 900 px: everything is back in the bar")
	t.queue_free()
	await _frames(1)


func _hidden() -> void:
	var t := _strip()
	_host.add_child(t)
	await _width(140)
	t.select("a")
	var got: Array = []
	t.tab_selected.connect(func(k: String) -> void: got.append(k))
	t.set_tab_hidden("a", true)
	await _frames(3)
	check(t.current_key() == "b", "hiding the current tab selects the first visible one (got %s)" % t.current_key())
	check(got == ["b"], "hiding the current tab tells the owner (got %s)" % str(got))
	check(t.is_tab_hidden("a"), "a is hidden")
	check(not t.overflow_keys().has("a"), "a hidden tab is not offered in the More menu")
	check(t.bar.is_tab_hidden(0), "a hidden tab is not in the bar")
	_fits(t, "hidden")
	t.set_tab_hidden("a", false)
	await _frames(2)
	check(not t.is_tab_hidden("a") and t.current_key() == "b", "showing it again keeps the current tab")
	t.queue_free()
	await _frames(1)


func _badges() -> void:
	var t := _strip()
	_host.add_child(t)
	await _width(900)
	t.set_badge("c", "2")
	check(t.badge("c") == {"text": "2", "kind": "count"}, "count badge stored (%s)" % str(t.badge("c")))
	t.set_badge("d", "", "warn")
	check(str(t.badge("d").get("kind")) == "warn", "warn badge stored")
	t.set_badge("d")
	check(t.badge("d").is_empty() or str(t.badge("d").get("kind")) == "count" and str(t.badge("d").get("text")) == "", "an empty count badge means none")
	await _width(330)
	check(t.fit_level() == 1, "badges: level 1 at 330 px")
	check(t.bar.get_tab_button_icon(2) != null, "the badge stays at the icon when the title is hidden")
	_fits(t, "badges")
	# a tab with a badge inside "More": the More button shows a dot, the menu entry carries the badge
	t.set_badge("e", "", "dot")
	t.select("a")
	await _width(140)
	check(t.overflow_keys().has("e"), "e is in More at 140 px")
	check(t.more_badge(), "More shows that a tab inside it has a badge")
	t.more.about_to_popup.emit()
	var pm := t.more.get_popup()
	var entry := ""
	for i in pm.item_count:
		if pm.get_item_id(i) == t.keys().find("e"):
			entry = pm.get_item_text(i)
	check(entry.contains("•"), "the More entry carries the dot (%s)" % entry)
	t.set_badge("e")
	await _frames(2)
	check(not t.more_badge() or Array(t.overflow_keys()).any(func(k: String) -> bool: return not t.badge(k).is_empty()), "no badge in More: no dot")
	t.queue_free()
	await _frames(1)


func _language() -> void:
	var t := _strip()
	_host.add_child(t)
	await _width(560)
	var before := t.fit_level()
	for k: String in ["a", "b", "c", "d", "e"]:
		t.set_title(k, "Zusammenfassung der Kampagne " + k)
	App.language_changed.emit()
	await _frames(3)
	check(t.fit_level() > before, "longer titles: the rule steps down (level %d → %d)" % [before, t.fit_level()])
	_fits(t, "language")
	t.queue_free()
	await _frames(1)


func _design() -> void:
	AppLooks.apply("dwarf")
	_host.theme = AppTheme.build()
	var t := _strip()
	_host.add_child(t)
	await _width(900)
	var want: StyleBox = _host.theme.get_stylebox("tab_selected", "TabBar")
	check(t.bar.get_theme_stylebox("tab_selected") == want, "dwarf: the tab keeps the design's own tab picture")
	t.queue_free()
	# without design pictures (ornaments "None"): the app's own underline
	AppLooks.apply("standard")
	_host.theme = AppTheme.build("off")
	var s := _strip()
	_host.add_child(s)
	await _frames(2)
	var sel := s.bar.get_theme_stylebox("tab_selected")
	check(sel is StyleBoxFlat and (sel as StyleBoxFlat).border_width_bottom > 0, "no design pictures: the current tab is underlined")
	_host.theme = AppTheme.build()
	s.queue_free()
	await _frames(1)


func _pages() -> void:
	var p := AppTabPages.new()
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var pages := {}
	for k: String in ["a", "b", "c"]:
		var c := Label.new()
		c.text = k
		pages[k] = c
		p.add_page(k, "Page " + k, "house", c)
	_host.add_child(p)
	await _width(700)
	var got: Array = []
	p.page_changed.connect(func(k: String) -> void: got.append(k))
	p.select("b")
	await _frames(1)
	check((pages["b"] as Control).visible and not (pages["a"] as Control).visible and not (pages["c"] as Control).visible, "only page b is shown")
	check(got == ["b"], "page_changed once (got %s)" % str(got))
	p.select("b")
	check(got == ["b"], "selecting the shown page again says nothing")
	check(p.current_key() == "b" and p.page("c") == pages["c"], "current_key / page")
	p.set_page_hidden("b", true)
	await _frames(1)
	check(p.current_key() == "a" and (pages["a"] as Control).visible, "hiding the current page shows the first visible one")
	check(p.is_page_hidden("b"), "b hidden")
	# clicking a tab switches the page
	p.tabs.bar.current_tab = 2
	await _frames(1)
	check(p.current_key() == "c" and (pages["c"] as Control).visible, "clicking tab c shows page c")
	p.queue_free()
	await _frames(1)
