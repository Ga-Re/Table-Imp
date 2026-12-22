extends Node
## Tests for P14, the sheet views of the people view (design 5.1, 5.3 tabs + paper, 5.6, 5.8, 1.7): the thin host
## people/character_sheet.gd (same public API, every old test hook live in the current view), the tabs view (7 German tab
## titles, header + combat strip outside the pages, lazy refresh), the paper view (pages, page break, print button), the
## live switch of "sheet_view_edit", the issues bar (migration report, "Use the rule value", "Values never entered",
## restore of the backup, missing rules package → helper switch disabled + install offer, a blank character → "Choose the
## first level"), the toolbar (helper switch with the "keep as offset" question, undo / redo, rest menu, print, view menu)
## and what the people view added (its list is gone with the wiki merge: print from the toolbar, "New character" in the
## player form).
## Real 5E 2024 and 2014 rules packages are installed into the scratch workspace; the package index is faked offline.
## Run: DMC_WORKSPACE=<fresh folder> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_views_edit_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG14 := "res://official-packages/rules-dnd5e-2014.json"
const HOST := "res://people/character_sheet.gd"
const STD := {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}
const GERMAN_TABS := ["Attribute & Fertigkeiten", "Kampf", "Zauber", "Merkmale & Talente", "Ausrüstung", "Persönlichkeit", "Notizen"]   # i18n-ok
const HOOK_VARS := ["_save_hint", "_exh_spin", "_death_box"]
const HOOK_METHODS := ["set_ability", "hp_change", "death_step", "light_selected", "set_campaign"]

var failures := 0
var rs24: RuleSet
var rs14: RuleSet
var _printed: Array = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	OfficialPacks.fetch_override = func(_url: String, _opts: Dictionary) -> Dictionary: return {"ok": false, "code": 0, "body": PackedByteArray()}
	OfficialPacks.reset()
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	check(bool(RuleSets.install_file(PKG14, "official")["ok"]), "the real 2014 rules package installs")
	rs24 = RuleSets.get_set("dnd5e-2024")
	rs14 = RuleSets.get_set("dnd5e-2014")
	if rs24 == null or rs14 == null:
		failures += 1
		print("TEST FAIL: rule sets missing")
		return
	App.set_setting("sheet_view_edit", "tabs")
	await test_views()
	await test_german_tabs()
	await test_live_switch()
	await test_migration_report()
	await test_rules_removed()
	await test_helper_offset()
	await test_undo_redo_rest_print()
	await test_blank()
	await test_people_view()
	App.set_setting("sheet_view_edit", "tabs")
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	I18n.setup("en")
	print("sheet_views_edit_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- builders

## A saved character with the helper on; returns its id.
func character(rs: RuleSet, cls: String, level: int, char_name: String) -> String:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": STD}), "set_abilities")
	for i in level:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": cls, "hp_how": "avg"}), "add_level %s %d" % [cls, i + 1])
	Campaigns.save_character(doc)
	return str(doc["id"])


## A free sheet (no rules, template "free").
func free_character(char_name: String) -> String:
	var doc := CharBuild.new_doc(char_name, "", "free", false)
	Campaigns.save_character(doc)
	return str(doc["id"])


## A legacy fixture of P5 saved as an old character (no sheet yet).
func legacy(file: String) -> String:
	var d: Variant = Store.read_json("res://tests/fixtures/sheets/%s.json" % file)
	check(d is Dictionary, "fixture %s" % file)
	var doc: Dictionary = Model.fill((d as Dictionary).duplicate(true), Model.character())
	doc.erase("sheet")
	Campaigns.save_character(doc)
	return str(doc["id"])


func _ok(r: Dictionary, what: String) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: %s refused: %s" % [what, str(r.get("error", ""))])
	return r["doc"]


func host() -> ScrollContainer:
	var h: ScrollContainer = (load(HOST) as GDScript).new()
	h.size = Vector2(1180, 760)
	add_child(h)
	return h


func done(h: Node) -> void:
	if is_instance_valid(h):
		h.call("flush")
		h.queue_free()
	await frames(2)


func bar_of(h: Node) -> SheetIssuesBar:
	return h.call("issues_bar") as SheetIssuesBar


func bar_of_toolbar(h: Node) -> SheetToolbar:
	return h.call("toolbar") as SheetToolbar


## The group of the issues bar with this id ({} when not there).
func group(bar: SheetIssuesBar, id: String) -> Dictionary:
	for g: Dictionary in bar.entries():
		if str(g.get("id", "")) == id:
			return g
	return {}


## Buttons with exactly this text under a node.
func buttons(root: Node, text: String) -> Array[Button]:
	var out: Array[Button] = []
	for b: Node in root.find_children("*", "Button", true, false):
		if (b as Button).text == text:
			out.append(b as Button)
	return out


func overrides(id: String) -> Dictionary:
	return SheetDoc.sheet(Campaigns.get_character(id)).get("overrides", {})


## Every old test hook is live in the host's view.
func check_hooks(h: Node, what: String) -> void:
	var spins: Variant = h.get("_hp_spins")
	check(spins is Dictionary and (spins as Dictionary).size() == 3, "%s: _hp_spins has hp / hp_max / hp_temp" % what)
	if spins is Dictionary:
		for k: String in ["hp", "hp_max", "hp_temp"]:
			check((spins as Dictionary).get(k) is SpinBox, "%s: _hp_spins.%s is a SpinBox" % [what, k])
	for v: String in HOOK_VARS:
		check(h.get(v) != null, "%s: hook %s" % [what, v])
	check(h.get("_save_hint") is Label and h.get("_exh_spin") is SpinBox and h.get("_death_box") is Collapsible, "%s: hook types" % what)
	check(h.get("_body") is VBoxContainer, "%s: _body" % what)
	check(h.get("_dirty") is bool, "%s: _dirty" % what)
	for m: String in HOOK_METHODS:
		check(h.call("_widget_with", m) != null, "%s: a widget implements %s" % [what, m])
	for m: String in ["_put", "_set_ability", "_hp_change", "_death_step", "_on_light_selected", "_set_campaign", "edit", "flush", "sync",
			"current_id", "library_changed", "clear"]:
		check(h.has_method(m), "%s: host method %s" % [what, m])
	check(h.has_signal("character_requested"), "%s: signal character_requested" % what)

# ---------------------------------------------------------------- tabs + paper for 2024 / 2014 / free

func test_views() -> void:
	var ids := {"2024": character(rs24, "wizard", 3, "Ayla"), "2014": character(rs14, "fighter", 2, "Borin"), "free": free_character("Frei")}
	var tabs_n := {"2024": 7, "2014": 7, "free": 5}
	for kind: String in ["tabs", "paper"]:
		App.set_setting("sheet_view_edit", kind)
		for which: String in ids:
			var id: String = ids[which]
			var h := host()
			await frames(1)
			h.call("edit", id)
			await frames()
			var what := "%s/%s" % [kind, which]
			eq(h.call("current_id"), id, "%s: current_id" % what)
			eq(h.call("view_kind"), kind, "%s: view kind from the setting" % what)
			var v: SheetView = h.call("view")
			check(v != null and not v.has_meta("sheet_missing"), "%s: the real view script is used" % what)
			check(not v.widgets().is_empty(), "%s: widgets built" % what)
			check(v.find_children("Missing_*", "", true, false).is_empty(), "%s: no missing widget" % what)
			check_hooks(h, what)
			if kind == "tabs":
				check(v is SheetViewTabs, "%s: SheetViewTabs" % what)
				eq(h.get("vertical_scroll_mode"), ScrollContainer.SCROLL_MODE_DISABLED, "%s: the tabs view scrolls itself" % what)
				var tv := v as SheetViewTabs
				if tv != null:
					eq(tv.tab_keys().size(), tabs_n[which], "%s: tab count" % what)
					check(tv.top_box != null and not tv.pages.is_ancestor_of(tv.top_box), "%s: header + strip outside the pages" % what)
					check(tv.top_box != null and tv.top_box.find_child("W_identity", true, false) != null, "%s: identity in the header" % what)
					check(tv.top_box != null and tv.top_box.find_child("W_combat_strip", true, false) != null, "%s: combat strip on top" % what)
					check(tv.pages.find_child("W_identity", true, false) == null, "%s: identity not inside a tab page" % what)
					check(tv.pages.find_child("W_hp", true, false) != null, "%s: every page built at once (hp on the combat page)" % what)
			else:
				check(v is SheetViewPaper, "%s: SheetViewPaper" % what)
				eq(h.get("vertical_scroll_mode"), ScrollContainer.SCROLL_MODE_AUTO, "%s: the host scrolls the paper view" % what)
				var pv := v as SheetViewPaper
				if pv != null:
					eq(pv.page_panels.size(), 1 if which == "free" else 2, "%s: page count" % what)
					check(which == "free" or pv.find_child("PageBreak2", true, false) != null, "%s: page separator" % what)
					check(pv.print_btn != null, "%s: print button" % what)
			await done(h)
	App.set_setting("sheet_view_edit", "tabs")
	# lazy refresh: only the shown page refreshes, the others are stale until shown
	var h2 := host()
	await frames(1)
	h2.call("edit", ids["2024"])
	await frames()
	var tv2 := h2.call("view") as SheetViewTabs
	if tv2 != null:
		tv2.select_tab("abilities")
		await frames(1)
		(h2.call("session") as SheetSession).set_value("sheet.text.backstory", "Born in a library.")
		check(tv2.is_stale("combat") and tv2.is_stale("personality"), "hidden pages are stale after a change")
		check(not tv2.is_stale("abilities"), "the shown page refreshed")
		tv2.select_tab("personality")
		check(not tv2.is_stale("personality"), "a stale page refreshes when shown")
		eq(str((App.get_setting("sheet_tab", {}) as Dictionary).get(ids["2024"], "")), "personality", "last tab remembered per character")
	await done(h2)
	# the remembered tab is shown again
	var h3 := host()
	await frames(1)
	h3.call("edit", ids["2024"])
	await frames()
	var tv3 := h3.call("view") as SheetViewTabs
	eq(tv3.current_tab() if tv3 != null else "", "personality", "the remembered tab comes back")
	await done(h3)


func test_german_tabs() -> void:
	I18n.setup("de")
	var id := character(rs24, "cleric", 1, "Gerda")
	var h := host()
	await frames(1)
	h.call("edit", id)
	await frames()
	var tv := h.call("view") as SheetViewTabs
	check(tv != null, "de: tabs view")
	if tv != null:
		var titles: Array = []
		for k: String in tv.tab_keys():
			titles.append(tv.tab_title(k))
		eq(titles, GERMAN_TABS, "de: the seven German tab titles")
		check(not tv.pages.is_page_hidden("spells"), "de: a cleric shows the spells tab")
	var tb := bar_of_toolbar(h)
	eq(tb.helper_switch.text, "Regelhilfe", "de: the switch says Regelhilfe")
	await done(h)
	I18n.setup("en")


func test_live_switch() -> void:
	App.set_setting("sheet_view_edit", "tabs")
	var id := character(rs24, "rogue", 2, "Quick")
	var h := host()
	await frames(1)
	h.call("edit", id)
	await frames()
	check(h.call("view") is SheetViewTabs, "starts with tabs")
	App.set_setting("sheet_view_edit", "paper")
	await frames()
	check(h.call("view") is SheetViewPaper, "switching sheet_view_edit rebuilds live (paper)")
	check_hooks(h, "after the live switch")
	App.set_setting("sheet_view_edit", "tabs")
	await frames()
	check(h.call("view") is SheetViewTabs, "… and back to tabs")
	# toolbar: a temporary view for this session, the setting stays
	var tb := bar_of_toolbar(h)
	var items := tb.view_items()
	eq(items.size(), 4, "view menu: four kinds")
	(items[1][2] as Callable).call()
	await frames()
	check(h.call("view") is SheetViewPaper, "view menu shows the paper view")
	eq(App.get_setting("sheet_view_edit"), "tabs", "… the setting stays")
	await done(h)

# ---------------------------------------------------------------- issues bar

func test_migration_report() -> void:
	var id := legacy("legacy_brom")
	var h := host()
	await frames(1)
	h.call("edit", id)
	await frames()
	var s: SheetSession = h.call("session")
	check(SheetDoc.has_sheet(s.doc), "the legacy character got its sheet")
	var bar := bar_of(h)
	check(bar != null and bar.visible, "issues bar shown")
	var mig := group(bar, "migration")
	check(not mig.is_empty(), "migration report listed")
	if not mig.is_empty():
		var head := str((mig["rows"] as Array)[0]["text"])
		check(head.contains("Automatically mapped to") and head.contains("→"), "report names the mapping: %s" % head)
	check(not buttons(bar, "Restore the original state").is_empty(), "restore button")
	check(not buttons(bar, "Done").is_empty(), "done button")
	check(overrides(id).has("ac"), "the old AC is an imported own value")
	var dev := group(bar, "deviations")
	var ac_row: Dictionary = {}
	for r: Dictionary in dev.get("rows", []):
		if str(r.get("key", "")) == "ac":
			ac_row = r
	check(not ac_row.is_empty(), "AC deviation listed")
	check(not buttons(bar, "Use the rule value").is_empty(), "'Use the rule value' buttons")
	if not ac_row.is_empty():
		eq(str((ac_row["actions"] as Array)[0][0]), "Use the rule value", "first action of a deviation")
		((ac_row["actions"] as Array)[0][1] as Callable).call()
		await frames()
		check(not overrides(id).has("ac"), "'Use the rule value' removed the override")
		check(s.can_undo(), "… as one undo step")
	# restore: the backup comes back and the sheet is made again from it
	check(SheetMigrate.has_backup(id), "backup written")
	check(bar.restore_original(), "restore_original")
	await frames()
	var s2: SheetSession = h.call("session")
	check(s2 != null and s2 != s and not s2.is_closed(), "the host opened the character again")
	check(overrides(id).has("ac"), "after the restore the imported AC is back")
	eq(Store.i(Campaigns.get_character(id).get("ac")), 18, "flat AC as in the original")
	var bar2 := bar_of(h)
	check(bar2 != null and not group(bar2, "migration").is_empty(), "the new report is shown")
	# Done closes the report
	bar2.done()
	await frames()
	check(not bool((SheetDoc.sheet(Campaigns.get_character(id)).get("mapped", {}) as Dictionary).get("pending", true)), "Done: mapped.pending false")
	check(group(bar_of(h), "migration").is_empty(), "the report is gone")
	await done(h)
	# values never entered: the old factory defaults in one group with one button
	var id2 := legacy("legacy_defaults")
	var h2 := host()
	await frames(1)
	h2.call("edit", id2)
	await frames()
	var b2 := bar_of(h2)
	var defs := group(b2, "defaults")
	var had := overrides(id2).values().filter(func(o: Variant) -> bool: return o is Dictionary and bool((o as Dictionary).get("default", false))).size()
	if had > 0:
		check(not defs.is_empty(), "'Values never entered' group")
		check(not buttons(b2, "Use all rule values").is_empty(), "bulk button")
		b2.use_default_rules()
		await frames()
		eq(overrides(id2).values().filter(func(o: Variant) -> bool: return o is Dictionary and bool((o as Dictionary).get("default", false))).size(), 0,
			"bulk: every never-entered value follows the rules")
	else:
		print("  note: legacy_defaults has no default overrides")
	await done(h2)


func test_rules_removed() -> void:
	var id := character(rs24, "wizard", 2, "Pack")
	var h := host()
	await frames(1)
	h.call("edit", id)
	await frames()
	var tb := bar_of_toolbar(h)
	check(not tb.helper_switch.disabled and tb.helper_switch.button_pressed, "helper switch on and enabled")
	check(group(bar_of(h), "rules").is_empty(), "no rules hint while installed")
	check(RuleSets.remove("dnd5e-2024"), "remove the 2024 rules package")
	await frames()
	tb = bar_of_toolbar(h)
	check(tb.helper_switch.disabled, "package removed → helper switch disabled")
	var bar := bar_of(h)
	var g := group(bar, "rules")
	check(not g.is_empty(), "package removed → rules hint in the issues bar")
	check(not buttons(bar, "Install the rules package …").is_empty(), "install button (no automatic network request)")
	var offer := bar.show_offer()
	await frames()
	check(offer != null and is_instance_valid(offer) and bar.is_ancestor_of(offer), "the install offer (SheetRulesOffer) is shown")
	check(str(offer.rules_id) == "dnd5e-2024" if offer != null else false, "offer for the 2024 package")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "reinstall")
	rs24 = RuleSets.get_set("dnd5e-2024")
	await frames()
	check(not bar_of_toolbar(h).helper_switch.disabled, "reinstalled → switch enabled")
	check(group(bar_of(h), "rules").is_empty(), "reinstalled → hint gone")
	await done(h)


func test_helper_offset() -> void:
	var id := character(rs14, "fighter", 2, "Offset")
	var h := host()
	await frames(1)
	h.call("edit", id)
	await frames()
	var s: SheetSession = h.call("session")
	var tb := bar_of_toolbar(h)
	check(bool(tb.set_helper(false)["ok"]), "helper off")
	check(not s.strict(), "free mode")
	var ac := Store.i(s.doc.get("ac"))
	check(bool(s.set_value("ac", ac + 2)["ok"]), "own AC in free mode")
	eq(tb.manual_overrides(), ["ac"], "one own value")
	var r := tb.set_helper(true)
	check(bool(r.get("asked", false)) and not bool(r.get("ok", true)), "turning the helper on asks first")
	check(tb.last_dialog != null and is_instance_valid(tb.last_dialog), "the question dialog is open")
	check(not s.strict(), "… nothing changed yet")
	var r2 := tb.answer_helper("offset")
	check(bool(r2.get("ok", false)), "keep as offset: ok (%s)" % str(r2.get("error", "")))
	check(s.strict(), "helper on")
	var o: Dictionary = overrides(id).get("ac", {})
	eq(str(o.get("origin", "")), "import", "kept own AC is an import override")
	eq(str(o.get("mode", "")), "offset", "… in offset mode")
	eq(Store.i(s.doc.get("ac")), ac + 2, "the AC stays")
	check(tb.helper_switch.button_pressed, "switch shows on")
	# "Replace with the rule values"
	tb.set_helper(false)
	s.set_value("ac", ac + 3)
	var r3 := tb.set_helper(true, "drop")
	check(bool(r3.get("ok", false)) and s.strict(), "replace: helper on")
	check(not overrides(id).has("ac"), "replace: the own value is gone")
	eq(Store.i(s.doc.get("ac")), ac, "replace: the rule AC")
	await done(h)


func test_undo_redo_rest_print() -> void:
	var id := character(rs24, "fighter", 3, "Steps")
	var h := host()
	await frames(1)
	h.call("edit", id)
	await frames()
	var s: SheetSession = h.call("session")
	var tb := bar_of_toolbar(h)
	s.history.clear()
	tb.refresh()
	check(tb.undo_btn.disabled and tb.redo_btn.disabled, "nothing to undo yet")
	s.set_value("sheet.text.backstory", "First")
	await frames(1)
	check(not tb.undo_btn.disabled, "undo enabled after a change")
	tb.undo_btn.pressed.emit()
	await frames(1)
	eq(str(SheetDoc.sheet(s.doc)["text"].get("backstory", "")), "", "undo button")
	check(not tb.redo_btn.disabled, "redo enabled")
	tb.redo_btn.pressed.emit()
	await frames(1)
	eq(str(SheetDoc.sheet(s.doc)["text"].get("backstory", "")), "First", "redo button")
	# rest menu → the rest dialog
	var rests := tb.rest_items()
	eq(rests.size(), 2, "rest menu: short and long")
	(rests[0][2] as Callable).call()
	await frames(1)
	check(tb.last_rest is RestDialog and not tb.last_rest.long, "'Short rest …' opens the rest dialog")
	if tb.last_rest != null and tb.last_rest.dialog != null:
		tb.last_rest.dialog.queue_free()
	await frames(2)
	(rests[1][2] as Callable).call()
	await frames(1)
	check(tb.last_rest is RestDialog and tb.last_rest.long, "'Long rest …' opens the rest dialog")
	if tb.last_rest != null and tb.last_rest.dialog != null:
		tb.last_rest.dialog.queue_free()
	await frames(2)
	# print: toolbar and the paper view's button
	_printed.clear()
	tb.print_fn = func(cid: String) -> void: _printed.append(cid)
	tb.print_btn.pressed.emit()
	eq(_printed, [id], "Print / PDF … hands the character to the printer")
	h.call("set_view_kind", "paper")
	await frames()
	var pv := h.call("view") as SheetViewPaper
	var tb2 := bar_of_toolbar(h)
	tb2.print_fn = func(cid: String) -> void: _printed.append(cid)
	if pv != null:
		pv.print_btn.pressed.emit()
	eq(_printed, [id, id], "the paper view's print button goes through the toolbar")
	# more menu
	var labels: Array = []
	for it: Variant in tb2.more_items():
		if it is Array:
			labels.append(str(it[0]))
	for want: String in ["Export as package …", "Duplicate", "Switch rules …", "Switch template …", "Delete character", "Undo the last level"]:
		check(want in labels, "more menu: %s" % want)
	# level-up: disabled without the assistant script (P13 not there) or enabled with it
	var has_wizard := SheetToolbar.wizard(SheetToolbar.WIZARD_LEVEL) != null
	eq(tb2.level_btn.disabled, not has_wizard, "level-up button follows the assistant's presence")
	# switch rules: 2024 → 2014 as one step, the template follows
	var r := tb2.switch_rules("dnd5e-2014")
	check(bool(r.get("ok", false)), "switch rules (%s)" % str(r.get("error", "")))
	await frames()
	eq(str(SheetDoc.sheet(s.doc).get("rules", "")), "dnd5e-2014", "rules switched")
	eq((h.call("session") as SheetSession).template.id, "dnd5e-2014", "template of the new rules")
	await done(h)


func test_blank() -> void:
	var ch := Model.character("Blank")
	Campaigns.save_character(ch)
	var id := str(ch["id"])
	var h := host()
	await frames(1)
	h.call("edit", id)
	await frames()
	var bar := bar_of(h)
	check(not group(bar, "blank").is_empty(), "a blank character is a new character")
	check(not buttons(bar, "Choose the first level").is_empty(), "'Choose the first level'")
	check(not buttons(bar, "Build with the assistant").is_empty(), "'Build with the assistant'")
	check(group(bar, "migration").is_empty(), "no migration report for a blank character")
	I18n.setup("de")
	bar.refresh()
	check(not buttons(bar, "Erste Stufe wählen").is_empty(), "de: 'Erste Stufe wählen'")   # i18n-ok
	I18n.setup("en")
	await done(h)


## The people view is gone (wiki merge): the deviation badge and the row menu went with its list. The sheet itself (on the
## character's wiki page) prints from its toolbar and lists the deviations in its issues bar; "New character" (with the
## assistant / empty) lives in the player form (player window).
func test_people_view() -> void:
	var id := legacy("legacy_brom")
	var h := host()
	h.call("edit", id)
	await frames()
	var tb: SheetToolbar = h.call("toolbar")
	check(tb != null and not buttons(tb, "Print / PDF …").is_empty(), "the sheet's toolbar has 'Print / PDF …'")
	check(bar_of(h) != null, "the sheet has its issues bar (deviations of the imported values)")
	var p := Model.player("Sheet Player")
	Campaigns.save_player(p)
	var pp: Control = (load("res://people/player_panel.gd") as GDScript).new()
	add_child(pp)
	pp.call("edit", str(p["id"]))
	await frames()
	var nc: Array = pp.call("quick_create_items")
	eq(nc.size(), 2, "'New character': with the assistant / empty")
	pp.queue_free()
	Campaigns.delete_player(str(p["id"]))
	await done(h)
