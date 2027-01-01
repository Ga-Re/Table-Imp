class_name IconPicker
extends PopupPanel
## All symbols of the app to choose from, with a search. Opens under the button; `picked` gets the name ("" = none).
##   IconPicker.open(btn, func(icon: String) -> void: …, "No symbol")

static func open(btn: Control, picked: Callable, none_text := "") -> IconPicker:
	var pop := IconPicker.new()
	var grid := GridContainer.new()
	grid.columns = 10
	var names: Array = IconData.names()
	names.sort()
	var take := func(n: String) -> void:
		pop.hide()
		picked.call(n)
	var fill := func(q: String) -> void:
		UI.clear(grid)
		if not none_text.is_empty():
			grid.add_child(UI.button("", "x", func() -> void: take.call(""), "Flat", none_text))
		for n: String in names:
			if q.is_empty() or n.contains(q.to_lower()):
				grid.add_child(UI.icon_button(n, n, func() -> void: take.call(n), 18))
	var search := UI.search_box(I18n.t("Search …"), func(q: String) -> void: fill.call(q))
	fill.call("")
	var sc := UI.scroll(grid)
	sc.custom_minimum_size = UI.sv(420, 300)
	pop.add_child(UI.margin(UI.vbox([search, sc], 6), 8))
	pop.popup_hide.connect(pop.queue_free)
	btn.add_child(pop)
	pop.popup(Rect2i(Vector2i(btn.get_screen_position() + Vector2(0, btn.size.y)), Vector2i(UI.s(440), UI.s(360))))
	search.grab_focus.call_deferred()
	return pop
