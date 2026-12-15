class_name CampaignTableRoll
extends RefCounted
## "Roll on table" for the scene's Encounter tab: rolls one of the GM's random encounter tables
## (enemies/ EncounterTables + EncounterGen.roll_table) and shows the result in a small dialog.
## OK = "Add to encounter" (only for rows with enemies); "Roll again" re-rolls in place.


## Rows of the table menu: [[label, table id], …] (tables sorted by region, then name).
static func menu_rows() -> Array:
	var out: Array = []
	for t: Dictionary in EncounterTables.list():
		var label := str(t.get("name", ""))
		if not str(t.get("region", "")).strip_edges().is_empty():
			label = "%s · %s" % [t["region"], label]
		var die := EncounterGen.table_die(t)
		if die > 0:
			label += "  (d%d)" % die
		out.append([label, str(t["id"])])
	return out


## Entries of a roll result, ready to append to scene.encounter (empty for text / nothing rows).
static func entries(result: Dictionary) -> Array[Dictionary]:
	if not bool(result.get("ok", false)) or str(result.get("kind", "")) != "enemies":
		var none: Array[Dictionary] = []
		return none
	return EncounterGen.to_entries(result.get("groups", []))


## One-line summary of a result ("d20 → 14: 3 × Goblin, 1 × Wolf").
static func summary(result: Dictionary) -> String:
	if not bool(result.get("ok", false)):
		return I18n.t("This table has no rows to roll on.")
	var head := I18n.t("d%d → %d") % [int(result["die"]), int(result["roll"])]
	match str(result.get("kind", "")):
		"enemies":
			var parts := PackedStringArray()
			for g: Dictionary in result.get("groups", []):
				parts.append("%d × %s" % [int(g["count"]), g["name"]])
			if parts.is_empty():
				return head + ": " + I18n.t("no enemies (the dice rolled 0)")
			return head + ": " + ", ".join(parts)
		"text":
			return head + ": " + Markdown.summary(str(result.get("text", "")))
	return head + ": " + I18n.t("Nothing happens.")


## Roll `table` and show the dialog. on_add(entries: Array[Dictionary], result: Dictionary).
static func open(owner: Node, table: Dictionary, levels: Array, on_add: Callable) -> AcceptDialog:
	var holder := {"result": {}}
	var box := UI.vbox([], 10)
	box.custom_minimum_size = UI.sv(460, 220)
	var dlg := UI.dialog(owner, I18n.t("Roll on “%s”") % table.get("name", ""), box, func() -> void:
		var list := entries(holder["result"])
		if not list.is_empty() and on_add.is_valid():
			on_add.call(list, holder["result"]), I18n.t("Add to encounter"), 520, 300)
	var ok := dlg.get_ok_button()
	dlg.add_button(I18n.t("Roll again"), false, "reroll")
	var roll := func() -> void:
		holder["result"] = EncounterGen.roll_table(table, {"levels": levels})
		UI.clear(box)
		fill(box, holder["result"], table)
		ok.disabled = entries(holder["result"]).is_empty()
	dlg.custom_action.connect(func(action: StringName) -> void:
		if action == &"reroll":
			roll.call())
	roll.call()
	return dlg


## Result view (also used by tests / the screenshot driver).
static func fill(box: VBoxContainer, result: Dictionary, table: Dictionary) -> void:
	if not bool(result.get("ok", false)):
		box.add_child(UI.muted(I18n.t("This table has no rows to roll on. Add rows in Generators → Encounters → Encounter tables."), true))   # enemiestab-fix (wave 9)
		return
	var die := UI.h1("%d" % int(result["roll"]))
	die.add_theme_color_override("font_color", AppTheme.ACCENT)
	var info := UI.vbox([
		UI.label(I18n.t("Rolled on a d%d") % int(result["die"]), "Muted"),
		UI.label(str(table.get("name", ""))),
	], 0)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.hbox([UI.icon_rect("dices", 30, AppTheme.ACCENT), die, info], 12))
	box.add_child(UI.sep())
	match str(result.get("kind", "")):
		"enemies":
			var groups: Array = result.get("groups", [])
			if groups.is_empty():
				box.add_child(UI.muted(I18n.t("No enemies this time – every quantity rolled 0."), true))
			for g: Dictionary in groups:
				var name := UI.label("%d × %s" % [int(g["count"]), g["name"]])
				name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				CampaignUi.ellipsis(name)
				var meta := UI.muted("%s · %s" % [I18n.t("CR %s") % str(g.get("cr", "–")), I18n.t("%d XP") % (int(g.get("xp", 0)) * int(g["count"]))])
				var row := UI.hbox([UI.icon_rect("skull", 16, AppTheme.MUTED), name, meta], 8)
				if bool(g.get("missing", false)):
					row.add_child(CampaignUi.badge(I18n.t("not found"), AppTheme.WARNING))
				box.add_child(row)
			if not groups.is_empty():
				var line := I18n.t("Total: %d XP") % int(result.get("xp", 0))
				var rating := str(result.get("rating", ""))
				var foot := UI.hbox([UI.label(line)], 8)
				if not rating.is_empty():
					foot.add_child(CampaignUi.badge(EncounterGen.difficulty_label(rating), EncounterGen.rating_color(rating)))
				box.add_child(foot)
			var text := str(result.get("text", "")).strip_edges()
			if not text.is_empty():
				box.add_child(_rich(text))
		"text":
			box.add_child(_rich(str(result.get("text", ""))))
			box.add_child(UI.muted(I18n.t("An event without enemies – nothing is added to the encounter."), true))
		_:
			box.add_child(UI.label(I18n.t("Nothing happens.")))


static func _rich(md: String) -> RichTextLabel:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.text = Markdown.to_bbcode(md)
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return rt
