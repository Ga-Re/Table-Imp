extends Node
## Tests for the sheet UI base classes and factories (design 5.2, 5.3, 7.0): SheetWidgets / SheetViews load scripts by path
## and render the placeholder "(widget missing)" (or the generic view) when a script is missing, SheetView.section_box
## honours show_if (also after a change; a broken show_if shows the section), virtual "<w>_only" sections have no frame,
## hook() finds a widget's hook, refresh() reaches the widgets, and the generic view lays out a template's sections.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_ui_base_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"

var failures := 0


class ProbeWidget extends SheetWidget:
	var refreshed := 0
	var probe := Label.new()

	func _build() -> void:
		add_child(probe)

	func refresh() -> void:
		refreshed += 1

	func hook(n: String) -> Object:
		return probe if n == "_probe" else null

	func wants(keys: Array) -> bool:
		return keys.is_empty() or "hp" in keys


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "rules package installs")
	var rs := RuleSets.get_set("dnd5e-2024")
	var doc := CharBuild.new_doc("UI", "dnd5e-2024", "dnd5e-2024", true)
	for i in 3:
		doc = CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"})["doc"]
	Campaigns.save_character(doc)
	var s := SheetSession.open(str(doc["id"]))
	check(s != null, "session")
	test_widget_factory(s)
	await test_view_factory(s)
	await test_section_box(s)
	s.flush()
	print("sheet_ui_base_test: %d failure(s)" % failures)


func test_widget_factory(s: SheetSession) -> void:
	var w := SheetWidgets.make("no_such_widget", {"w": "no_such_widget"}, s, "edit")
	check(w is SheetWidget and bool(w.get_meta("sheet_missing", false)), "unknown widget → placeholder")
	check(w.find_children("*", "Label", true, false).any(func(l: Node) -> bool: return (l as Label).text == I18n.t("(widget missing)")),
		"placeholder says (widget missing)")
	w.free()
	var w2 := SheetWidgets.make_from("res://sheets/stats/w_does_not_exist.gd", "hp", {"w": "hp"}, s, "play")
	check(bool(w2.get_meta("sheet_missing", false)) and w2.place == "play", "missing script path → placeholder (place kept)")
	w2.free()
	var w3 := SheetWidgets.make_from("res://sheets/model/sheet_history.gd", "hp", {}, s)
	check(bool(w3.get_meta("sheet_missing", false)), "a script that is no SheetWidget → placeholder")
	w3.free()
	for key: Variant in SheetTemplate.WIDGETS:
		check(not SheetWidgets.path_of(str(key)).is_empty(), "factory path for every whitelisted widget (%s)" % key)
		var wd := SheetWidgets.make(str(key), {"w": key}, s, "preview")
		check(wd is SheetWidget, "make(%s) gives a SheetWidget (real or placeholder)" % key)
		wd.free()
	check(SheetWidgets.path_of("rests") == "res://sheets/rest/w_rests.gd", "rests widget lives in sheets/rest")
	var probe := ProbeWidget.new()
	probe.setup(s, {}, "nowhere")
	eq(probe.place, "edit", "unknown place → edit")
	eq(probe.refreshed, 1, "setup refreshes once")
	check(probe.editable(), "edit place is editable")
	probe.place = "preview"
	check(not probe.editable(), "preview is read-only")
	eq(SheetWidget.esc("[b]x"), "[lb]b]x", "esc() escapes BBCode")
	probe.free()


func test_view_factory(s: SheetSession) -> void:
	for kind: String in SheetViews.KINDS:
		var v := SheetViews.make(kind, s, "edit")
		check(v is SheetView, "SheetViews.make(%s) gives a SheetView" % kind)
		add_child(v)
		await frames(1)
		if bool(v.get_meta("sheet_missing", false)):
			check(v.get_child_count() > 0, "generic fallback view for %s shows sections" % kind)
			check(v.find_children("Section_*", "", true, false).size() >= 4, "generic view: several sections (%s)" % kind)
		v.queue_free()
		await frames(1)
	check(SheetViews.path_of("table") == "res://sheets/play/sheet_view_table.gd", "table view lives in sheets/play")
	var g := SheetViews.make_from("res://nope.gd", "tabs", s, "edit")
	check(bool(g.get_meta("sheet_missing", false)) and g.kind == "paper", "missing view → generic paper layout")
	g.free()
	App.set_setting("sheet_view_play", "nonsense")
	eq(SheetViews.kind_for("sheet_view_play"), "table", "invalid setting → default view of the place")
	App.set_setting("sheet_view_play", "sidebar")
	eq(SheetViews.kind_for("sheet_view_play"), "sidebar", "view kind from the setting")


func test_section_box(s: SheetSession) -> void:
	var data := SheetTemplates.builtin_data("free")
	data["id"] = "p6-test"
	data["sections"]["gated"] = {"title": {"en": "Gated"}, "show_if": "@hp > 5", "widgets": [{"w": "notes"}, {"w": "text", "key": "bonds", "show_if": "@level >= 10"}]}
	data["sections"]["broken"] = {"title": {"en": "Broken"}, "show_if": "@hp / 0 > 1", "widgets": [{"w": "notes"}]}
	(data["views"]["paper"]["pages"][0]["rows"] as Array).append({"cols": [["gated", "broken", "hp_only"]]})
	var t := SheetTemplate.load_data(data)
	check(t != null, "test template loads (%s)" % "; ".join(SheetTemplate.check(data)))
	if t == null:
		return
	s.template = t
	var v := SheetView.new()
	v.setup(s, "edit")
	add_child(v)
	await frames(1)
	s.set_value("hp", 3)
	var gated := v.section_box("gated")
	v.add_child(gated)
	check(gated is PanelContainer, "a section has a frame")
	check(not gated.visible, "show_if false (hp 3) → hidden")
	s.set_value("hp", 9)
	check(gated.visible, "show_if true after the change (hp 9) → visible")
	var inner: Array = gated.find_children("W_text", "", true, false) + gated.find_children("Missing_text", "", true, false)
	check(not inner.is_empty() and not (inner[0] as Control).visible, "widget show_if (@level >= 10) hides the widget at level 3")
	var broken := v.section_box("broken")
	check(broken.visible, "a show_if that fails to evaluate shows the section")
	broken.free()
	var only := v.section_box("hp_only")
	check(only != null and not (only is PanelContainer), "virtual <w>_only section has no frame")
	check(only.get_child_count() == 1, "virtual section = one widget")
	only.free()
	check(v.section_box("no_such_section") == null, "unknown section → null")
	# hooks and refresh reach the widgets
	var probe := ProbeWidget.new()
	probe.setup(s, {}, "edit")
	v.add_child(probe)
	v.widgets().append(probe)
	check(v.hook("_probe") == probe.probe, "hook() finds the widget's hook")
	check(v.hook("_nothing") == null, "unknown hook → null")
	var before := probe.refreshed
	s.set_value("hp", 8)
	check(probe.refreshed > before, "a session change refreshes the widgets that want it")
	before = probe.refreshed
	v.refresh(["sheet.text"])
	eq(probe.refreshed, before, "widgets that do not want the keys are skipped")
	v.queue_free()
	await frames(1)
	s.template = SheetTemplates.get_template("dnd5e-2024")
