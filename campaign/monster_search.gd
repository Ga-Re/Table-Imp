class_name CampaignMonsterSearch
extends RefCounted
## "Creatures from the compendium" search dialog. Stays open so several monsters can be added in a
## row. Degrades gracefully when the compendium has no data: explains why and still offers to
## add the typed name as a manual entry.


## on_pick.call(entry: Model.encounter_entry()) for every monster the user adds.
static func open(owner: Node, on_pick: Callable) -> AcceptDialog:
	var search := UI.search_box(I18n.t("Search monsters …"))
	var list := ItemList.new()
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.custom_minimum_size = UI.sv(520, 320)
	var empty_title := UI.h3("")
	empty_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var empty_text := UI.muted("", true)
	empty_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var open_comp := UI.button(I18n.t("Open compendium"), "book-open")
	var manual := UI.button("", "plus")
	var empty_actions := UI.hbox([open_comp, manual], 8)
	empty_actions.alignment = BoxContainer.ALIGNMENT_CENTER
	var empty_box := UI.vbox([UI.icon_rect("book-open", 36, AppTheme.FAINT), empty_title, empty_text, empty_actions], 10)
	empty_box.alignment = BoxContainer.ALIGNMENT_CENTER
	empty_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	empty_box.custom_minimum_size = UI.sv(520, 320)
	var count := UI.spin(1, 99, 1, 1)
	var add := UI.primary(I18n.t("Add"), "plus")
	add.disabled = true
	var info := UI.muted("")
	var footer := UI.hbox([UI.muted(I18n.t("Count")), count, info, UI.spacer(), add], 8)
	var debounce := Timer.new()
	debounce.one_shot = true
	debounce.wait_time = 0.2
	var content := UI.vbox([search, list, empty_box, footer, debounce], 10)
	var dlg := UI.dialog(owner, I18n.t("Creatures from the compendium"), content, Callable(), I18n.t("Close"), 580, 480)

	var refresh := func() -> void:
		if not is_instance_valid(list):
			return
		var text := search.text.strip_edges()
		var rows := Compendium.search(text, ["monster"], 200)
		list.clear()
		for row in rows:
			var label := str(row.get("name", "?"))
			var summary := str(row.get("summary", ""))
			if not summary.is_empty():
				label += "   —   " + summary.left(70)
			var idx := list.add_item(label, UI.icon("skull", 15, AppTheme.MUTED))
			list.set_item_metadata(idx, row)
			list.set_item_tooltip(idx, I18n.t("%s\nSource: %s") % [summary, row.get("source", "?")])
		list.visible = not rows.is_empty()
		empty_box.visible = rows.is_empty()
		add.disabled = true
		info.text = CampaignOps.plural(rows.size(), I18n.t("%d match"), I18n.t("%d matches")) if not rows.is_empty() else ""
		if rows.is_empty():
			var has_sources := not Compendium.sources().is_empty()
			manual.visible = not text.is_empty()
			manual.text = I18n.t("Add “%s” manually") % text
			if text.is_empty():
				empty_title.text = I18n.t("No monsters in the compendium yet") if not has_sources else I18n.t("No monsters loaded")
				empty_text.text = I18n.t("Set up a source in the compendium to add monsters with their stats. You can always add creatures manually, too: just type a name here.")
			else:
				empty_title.text = I18n.t("No matches for “%s”") % text
				empty_text.text = I18n.t("No monster in the compendium matches.") if has_sources else I18n.t("The compendium has no data yet.")
	var add_row := func() -> void:
		var sel := list.get_selected_items()
		if sel.is_empty():
			return
		var row: Dictionary = list.get_item_metadata(sel[0])
		var full := Compendium.get_entry(str(row.get("id", "")))
		var entry := EncounterMath.entry_from_compendium(full if not full.is_empty() else row)
		entry["count"] = int(count.value)
		on_pick.call(entry)
		App.toast(I18n.t("Added %d × %s") % [int(count.value), entry["name"]], "success")

	search.text_changed.connect(func(_t: String) -> void: debounce.start())
	debounce.timeout.connect(refresh)
	list.item_selected.connect(func(_i: int) -> void: add.disabled = false)
	list.item_activated.connect(func(_i: int) -> void: add_row.call())
	add.pressed.connect(add_row)
	manual.pressed.connect(func() -> void:
		var name := search.text.strip_edges()
		if name.is_empty():
			return
		var entry := Model.encounter_entry(name)
		entry["count"] = int(count.value)
		on_pick.call(entry)
		App.toast(I18n.t("Added %d × %s") % [int(count.value), name], "success")
		search.clear()
		refresh.call())
	open_comp.pressed.connect(func() -> void:
		dlg.queue_free()
		App.navigate("compendium", {"type": "monster"}))
	Compendium.changed.connect(refresh)
	dlg.tree_exited.connect(func() -> void:
		if Compendium.changed.is_connected(refresh):
			Compendium.changed.disconnect(refresh))
	refresh.call()
	search.grab_focus.call_deferred()
	return dlg
