extends Node
## Conditions in the Compendium: pseudo rows (own conditions, rule conditions without a source entry), the world switch,
## the embedded token settings and "+ Own condition". No rules source is needed.
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/comp_conditions_test.gd

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	await Library.wait_idle()
	var wid := str(Wiki.create_world("Testland")["id"])
	# ---- rows
	var rows := CompConditions.rows("-")
	eq(rows.size(), Model.CONDITIONS.size(), "without a source every rule condition has a pseudo row")
	check(rows.all(func(r: Dictionary) -> bool: return not bool(r["own"]) and str(r["source"]) == CompConditions.APP_SOURCE), "rule conditions are not own entries")
	var burn := ConditionStore.add_custom("", "Burning")
	var frost := ConditionStore.add_custom(wid, "Frostbitten")
	eq(CompConditions.rows("-").size(), Model.CONDITIONS.size() + 1, "a global own condition is listed")
	eq(CompConditions.rows(wid).size(), Model.CONDITIONS.size() + 2, "the world lists its own condition too")
	var own := CompConditions.rows(wid, "", {"source": CompConditions.OWN_SOURCE})
	eq(own.size(), 2, "source filter Own entries: only own conditions")
	check(own.all(func(r: Dictionary) -> bool: return bool(r["own"])), "own rows are marked")
	eq(CompConditions.rows(wid, "frost").size(), 1, "search by name")
	eq(CompConditions.rows(wid, "", {"system": "dnd5e-2024"}).size(), 0, "a system filter lists no pseudo rows")
	eq(CompConditions.key_of(CompConditions.pseudo_id(burn)), burn, "pseudo id round trip")
	eq(CompConditions.key_for_row({"type": "condition", "name": "Liegend", "name_en": "prone"}), "Prone", "a source entry maps to its rule condition")
	eq(CompConditions.key_for_row({"type": "spell", "name": "Prone"}), "", "other types never map")
	check(CompConditions.row_for(frost, "-").is_empty() and not CompConditions.row_for(frost, wid).is_empty(), "a world's condition exists only in its world")
	# ---- view
	var view: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	view.size = Vector2(1044, 680)
	add_child(view)
	await frames(2)
	check(not (view.get("_browse") as Control).visible, "no source: the first-run page")
	view.call("open", {"type": "condition"})
	await frames(3)
	check((view.get("_browse") as Control).visible, "conditions open without any source")
	eq(view.get("_type"), "condition", "type Conditions")
	var tree := view.get("_tree") as Tree
	eq(tree.get_root().get_child_count(), Model.CONDITIONS.size() + 1, "list: rule conditions and the global own one")
	check((view.get("_own_btn") as Button).visible, "+ Own condition is offered")
	view.call("_show_entry", CompConditions.pseudo_id("Prone"))
	await frames(2)
	var panel := view.get("_cond_panel") as ConditionsPanel
	check(panel != null and panel.embedded and panel.selected == "Prone" and panel.target == "", "entry: the token settings of Prone (global)")
	check((view.get("_cond_box") as Control).visible and (view.get("_detail") as Control).visible, "On tokens is shown")
	panel.edit({"art": {"placement": "under"}}, true)
	eq(str(Conditions.def("Prone", "-")["art"]["placement"]), "under", "an edit lands in the global catalogue")
	# world switch
	view.call("_set_world", wid)
	await frames(3)
	eq(panel.target, wid, "world switch: the panel edits the world")
	eq(tree.get_root().get_child_count(), Model.CONDITIONS.size() + 2, "world switch: its own condition is listed")
	panel.edit({"art": {"placement": "over"}}, true)
	eq(str(Conditions.def("Prone", "-")["art"]["placement"]), "under", "the global value stays")
	eq(str(Conditions.def("Prone", wid)["art"]["placement"]), "over", "the world overrides")
	view.call("_set_world", "")
	await frames(3)
	# own entries filter
	view.set("_source", CompConditions.OWN_SOURCE)
	view.call("_refresh_list")
	eq(tree.get_root().get_child_count(), 1, "Own entries: only the own condition")
	check(tree.get_root().get_child(0).get_text(1).begins_with("Own"), "own rows read Own")
	view.set("_source", "")
	# a deleted own condition leaves the list and the detail
	view.call("_show_entry", CompConditions.pseudo_id(burn))
	await frames(2)
	eq(panel.selected, burn, "own condition shown")
	ConditionStore.remove_custom("", burn)
	await frames(3)
	check(not (view.get("_detail") as Control).visible, "deleted: the detail closes")
	eq(tree.get_root().get_child_count(), Model.CONDITIONS.size(), "deleted: gone from the list")
	view.queue_free()
	await frames(2)
	print("comp_conditions_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])
