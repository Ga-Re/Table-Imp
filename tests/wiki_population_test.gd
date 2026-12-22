extends Node
## "Population" is a number field (WikiMigrate step 10): numbers in texts, the pages' values with the note next to them,
## changed and own place templates (only places), running again, the report (joined / of its own without undo / none),
## pages that come in later (adopt, after_sync, a start, a package), numbers as the language writes them (format_number:
## page, hover card, print, phones), the page editor (typed numbers, text with and without a note field, untouched values),
## a page made after the change.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_population_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s — got %s (%s), expected %s (%s)" % [msg, str(a), type_string(typeof(a)), str(b), type_string(typeof(b))])


## A page of a template with frontmatter values as an older app version or a sync target wrote them.
func page(wid: String, key: String, title: String, extra: Dictionary = {}) -> Dictionary:
	var n := Wiki.create_page(wid, "note", title)
	n["extra"]["dmc_kind"] = key
	n["extra"].merge(extra, true)
	Notes.save_note(n)
	return Notes.get_note(str(n["id"]))


func pop(n: Dictionary) -> Variant:
	return (Notes.get_note(str(n["id"]))["extra"] as Dictionary).get(WikiTplStd.POPULATION)


func note_of(n: Dictionary) -> Variant:
	return (Notes.get_note(str(n["id"]))["extra"] as Dictionary).get(WikiTplStd.POPULATION_NOTE)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func labels(node: Node) -> Array:
	var out: Array = []
	if node is Label:
		out.append((node as Label).text)
	for c: Node in node.get_children():
		out.append_array(labels(c))
	return out


func backups() -> Array:
	return Array(DirAccess.get_directories_at(App.ws("backups"))) if DirAccess.dir_exists_absolute(App.ws("backups")) else []


func run() -> void:
	WikiMigrate.set_step(9)                              # a workspace merged before this step
	WikiMerge.set_paused(false)
	test_parse()
	test_format()
	test_typed()
	test_standard()
	test_quiet_update()
	test_migration()
	test_own_report()
	test_later()
	test_display()
	await test_editor()
	test_new_page()
	print("wiki_population_test: %d failure(s)" % failures)


func test_parse() -> void:
	# [text, population, the text stays as a note]
	var table := [
		["12000", 12000, false], ["12.000", 12000, false], ["12,000", 12000, false], ["12 000", 12000, false],
		["12\u00a0000", 12000, false], ["12\u202f000", 12000, false], ["12'000", 12000, false], ["12\u2019000", 12000, false], ["1.200.000", 1200000, false],
		["1,200,000", 1200000, false], ["1.234", 1234, false], ["  4500 ", 4500, false],
		["ca. 12.000", 12000, true], ["etwa 12.000", 12000, true], ["~12000", 12000, true], ["about 12,000", 12000, true],
		["1,2 Mio.", 1200000, false], ["1.2 million", 1200000, false], ["1,5 Millionen", 1500000, false], ["3M", 3000000, false],
		["12k", 12000, false], ["12 Tsd.", 12000, false], ["1,5k", 1500, false], ["12.5k", 12500, false], ["2 Mrd.", 2000000000, false],
		["10.000–12.000", 10000, true], ["10.000 - 12.000", 10000, true], ["10.000 bis 12.000", 10000, true], ["1–2 Mio.", 1000000, true],
		["10-12k", 10000, true], ["zwischen 10 und 12 Tsd.", 10000, true], ["12 tons", 12, true], ["12.000 Einwohner", 12000, true], ["12 Krieger", 12, true], ["über 5.000", 5000, true],  # i18n-ok
		["2,5", 3, true], ["unbekannt", null, true], ["–", null, true], ["zwölftausend", null, true],
	]
	for row: Array in table:
		var n := {"extra": {"population": row[0]}}
		var res := WikiMigrate.convert_population(n)
		eq(res["number"], row[1], "number of “%s”" % row[0])
		eq((n["extra"] as Dictionary).get("population"), row[1], "stored population of “%s”" % row[0])
		eq(bool(res["note"]), row[2], "note of “%s”" % row[0])
		eq((n["extra"] as Dictionary).get("population_note"), str(row[0]).strip_edges() if row[2] else null, "the note keeps the text of “%s”" % row[0])
		check(bool(res["changed"]), "“%s” is converted" % row[0])
	# nothing to convert
	for v: Variant in ["", "   ", 800, 12.5, [], {"__yaml": " >\n  ca. 5"}]:
		var n := {"extra": {"population": v}}
		var before := JSON.stringify(n)
		check(not bool(WikiMigrate.convert_population(n)["changed"]) and JSON.stringify(n) == before, "%s stays as it is" % JSON.stringify(v))
	check(not bool(WikiMigrate.convert_population({"extra": {}})["changed"]), "no population: nothing")
	# a list typed in a sync target
	var ln := {"extra": {"population": ["ca. 300"]}}
	WikiMigrate.convert_population(ln)
	eq([ln["extra"]["population"], ln["extra"]["population_note"]], [300, "ca. 300"], "a list value")
	# an existing note is never overwritten
	var kept := {"extra": {"population": "ca. 500", "population_note": "harbour not counted"}}
	WikiMigrate.convert_population(kept)
	eq(kept["extra"]["population_note"], "harbour not counted · ca. 500", "the text joins an existing note")
	var same := {"extra": {"population": "ca. 500", "population_note": "ca. 500"}}
	WikiMigrate.convert_population(same)
	eq(same["extra"]["population_note"], "ca. 500", "a note that holds the text already stays")
	var num_note := {"extra": {"population": "etwa 70", "population_note": 12}}
	WikiMigrate.convert_population(num_note)
	eq(num_note["extra"]["population_note"], "12 · etwa 70", "a note that is a number is kept too")
	# reading numbers in general
	eq(WikiMigrate.parse_number("12,5"), {"value": 12.5, "exact": true}, "German decimal")
	eq(WikiMigrate.parse_number("1.234,5")["value"], 1234.5, "German thousands and decimal")
	eq(WikiMigrate.parse_number("1,234.5")["value"], 1234.5, "English thousands and decimal")
	eq(WikiMigrate.parse_number("-500"), {"value": -500.0, "exact": true}, "a sign")
	eq(WikiMigrate.parse_number("no number"), {"value": null, "exact": false}, "no number")
	eq(WikiMigrate.parse_number("0.250"), {"value": 0.25, "exact": true}, "a mark after a lone 0 is the decimal point")
	eq(WikiMigrate.parse_number("0,125")["value"], 0.125, "…with a comma too")
	eq(WikiMigrate.parse_number(WikiMigrate.format_number(0.125, "", "de"))["value"], 0.125, "0,125 as German writes it reads back")
	eq(WikiMigrate.parse_number(WikiMigrate.format_number(0.125, "", "en"))["value"], 0.125, "0.125 as English writes it reads back")
	eq(WikiMigrate.parse_number("3 m"), {"value": 3.0, "exact": false}, "“3 m” is three metres, not three million")
	eq(WikiMigrate.parse_number("9 m tief")["value"], 9.0, "…also inside text")
	eq(WikiMigrate.parse_number("3M"), {"value": 3000000.0, "exact": true}, "an upper-case M right after the number: a million")
	eq(WikiMigrate.parse_number("Temperatur -3"), {"value": -3.0, "exact": false}, "a minus right before the digits after a word")
	eq(WikiMigrate.parse_number("(-12)")["value"], -12.0, "…after a bracket")
	eq(WikiMigrate.parse_number("10-12")["value"], 10.0, "a range is no minus")
	eq(WikiMigrate.parse_number("Stufe 3-5")["value"], 3.0, "…nor inside one")
	# LegendKeeper: a number field reads numbers as the app does (not "12.000" as 12.0)
	eq(LkFields.text_value("12.000", {"type": "number"}), 12000, "LegendKeeper: German groups")
	eq(LkFields.text_value("2,5", {"type": "number"}), 2.5, "LegendKeeper: a decimal comma")
	eq(LkFields.text_value("42", {"type": "number"}), 42, "LegendKeeper: a plain number")
	eq(LkFields.text_value("ca. 800", {"type": "number"}), "ca. 800", "LegendKeeper: more than a number stays text (the upgrade after the pull converts it)")
	# a value typed into a number field
	eq(WikiMigrate.number_value("12.000"), 12000, "typed thousands -> int")
	eq(WikiMigrate.number_value(" 42 "), 42, "typed number -> int")
	eq(WikiMigrate.number_value("12,5"), 12.5, "typed decimal -> float")
	eq(WikiMigrate.number_value("1,2 Mio."), 1200000, "typed word -> int")
	eq(WikiMigrate.number_value("ca. 5"), "ca. 5", "a text stays a text")
	eq(WikiMigrate.number_value(""), "", "empty stays empty")
	eq(WikiMigrate.number_value(7), 7, "a number stays")


func test_standard() -> void:
	var std := WikiTplStd.get_template("location")
	var keys := WikiTpl.field_keys(std)
	var at := keys.find("population")
	eq(str(WikiTpl.find_field(std, "population")["type"]), "number", "the standard place template: population is a number")
	eq(keys[at + 1], "population_note", "the note follows it")
	eq(str(WikiTpl.find_field(std, "population_note")["type"]), "text", "the note is a text field")
	var w := Wiki.create_world("Fresh world")
	var t := WikiTpl.get_tpl(str(w["id"]), "location")
	eq(str(WikiTpl.find_field(t, "population")["type"]), "number", "a world with the standard template gets it")
	check(not bool(t["modified"]), "and the template counts as unchanged")


func test_migration() -> void:
	# ---- world 1: the standard template
	var w1 := Wiki.create_world("Population world")
	var wid := str(w1["id"])
	var town := page(wid, "location", "Grauenfels", {"population": "ca. 12.000"})
	var mill := page(wid, "location", "Mill", {"population": "2400"})
	var city := page(wid, "location", "Harbour city", {"population": "1,2 Mio."})
	var ruins := page(wid, "location", "Ruins", {"population": "unbekannt"})
	var port := page(wid, "location", "Port", {"population": "ca. 500", "population_note": "harbour not counted"})
	var done := page(wid, "location", "Done", {"population": 800})
	var old := page(wid, "place", "Old village", {"population": "300", "category": "village"})
	var region := page(wid, "region", "Hills", {"population": "ca. 5"})
	eq(pop(mill), "2400", "before: a text (quoted in the file)")
	# an earlier run stopped after this page
	var half := Notes.get_note(str(town["id"]))
	WikiMigrate.convert_population(half)
	Notes.save_note(half)
	# ---- world 2: a changed place template (stored before the change) and own templates
	var w2 := Wiki.create_world("Changed world")
	var wid2 := str(w2["id"])
	var std := WikiTplStd.get_template("location")
	var old_fields: Array = (std["fields"] as Array).filter(func(f: Dictionary) -> bool: return str(f["key"]) != "population_note")
	var popf: Dictionary = old_fields.filter(func(f: Dictionary) -> bool: return str(f["key"]) == "population")[0]
	popf["type"] = "text"
	popf["label"] = "Einwohnerzahl"
	old_fields.erase(popf)
	old_fields.insert(0, popf)                            # the GM moved it to the top
	var seen := {"fields": WikiTpl.field_keys({"fields": old_fields}), "tabs": (std["tabs"] as Array).map(func(x: Array) -> String: return str(x[0])),
		"sections": (std["sections"] as Array).map(func(x: Array) -> String: return str(x[0]))}
	var copy := std.duplicate(true)
	copy["key"] = "x_stadt"
	copy["label"] = "Stadt"
	copy["builtin"] = false
	copy["fields"] = (std["fields"] as Array).filter(func(f: Dictionary) -> bool: return str(f["key"]) != "population_note").map(
		func(f: Dictionary) -> Dictionary:
			var g := f.duplicate(true)
			if str(g["key"]) == "population":
				g["type"] = "text"
			return g)
	copy.erase("modified")
	copy.erase("retired")
	var chosen := copy.duplicate(true)
	chosen["key"] = "x_markt"
	chosen["label"] = "Markt"
	chosen["fields"] = [{"key": "population", "label": "Population", "type": "select", "sources": [{"kind": "options", "options": [["many", "Many"]]}]}]
	var gone := copy.duplicate(true)
	gone["key"] = "x_dorf"
	gone["label"] = "Dorf"
	var folk := copy.duplicate(true)                    # an own template of another category with a "population" text
	folk["key"] = "x_volk"
	folk["label"] = "Volk"
	var rec2 := Wiki.get_world(wid2)
	rec2["templates_v2"] = {"location": {"dev": {"fields": old_fields}, "seen": seen.duplicate(true), "retired": []},
		"x_stadt": {"own": copy, "retired": []}, "x_markt": {"own": chosen, "retired": []},
		"x_dorf": {"own": gone, "retired": ["population_note"]}, "x_volk": {"own": folk, "retired": []}}
	Wiki.save_world(rec2)
	for k: String in ["x_stadt", "x_markt", "x_dorf"]:
		WikiTpl.set_category(wid2, k, "places")          # copies of the place template land in "Places"
	WikiTpl.set_category(wid2, "x_volk", "people")
	var before := WikiTpl.get_tpl(wid2, "location")
	eq(WikiTpl.field_keys(before).back(), "population_note", "before: an app update alone puts the note at the end")
	var town2 := page(wid2, "location", "Brebisch", {"population": "ca. 300"})
	var stadt := page(wid2, "x_stadt", "Neuheim", {"population": "5.000"})
	var markt := page(wid2, "x_markt", "Kleinmarkt", {"population": "many"})
	var dorf := page(wid2, "x_dorf", "Tiefdorf", {"population": "etwa 40"})
	var volk := page(wid2, "x_volk", "Bergvolk", {"population": "verstreut, ca. 2 Mio."})
	# ---- world 3: a changed place template without population
	var w3 := Wiki.create_world("No population world")
	var wid3 := str(w3["id"])
	var rec3 := Wiki.get_world(wid3)
	rec3["templates_v2"] = {"location": {"dev": {"fields": (old_fields as Array).filter(func(f: Dictionary) -> bool: return str(f["key"]) != "population")},
		"seen": seen.duplicate(true), "retired": ["population"]}}
	Wiki.save_world(rec3)
	var town3 := page(wid3, "location", "Nowhere", {"population": "ca. 50"})
	# ---- a report of the merge before
	var dir := App.ws("backups", "wiki-merge-test")
	Store.ensure_dir(dir)
	WikiMerge.save_report(dir, [{"kind": "duplicate", "text": "earlier", "ids": []}])
	WikiMerge.mark_seen()
	# ---- run
	eq(WikiMigrate.run(), [10], "only the new step runs")
	eq(WikiMigrate.step(), 10, "the workspace is at step 10")
	check(WikiMerge.merged(), "and counts as merged")
	eq(WikiMigrate.run(), [], "a second start does nothing")
	# pages of world 1
	eq([pop(town), note_of(town)], [12000, "ca. 12.000"], "ca. -> number + note (once, also after a stop)")
	eq([pop(mill), note_of(mill)], [2400, null], "a plain number")
	eq([pop(city), note_of(city)], [1200000, null], "1,2 Mio.")
	eq([pop(ruins), note_of(ruins)], [null, "unbekannt"], "no number: empty, the text is the note")
	eq(note_of(port), "harbour not counted · ca. 500", "an existing note stays")
	eq(pop(done), 800, "a number stays")
	eq(pop(old), 300, "an old place page too")
	eq([pop(region), note_of(region)], ["ca. 5", null], "a template without the field: its pages stay")
	var raw := FileAccess.get_file_as_string(str(Notes.get_note(str(mill["id"]))["path"]))
	check(raw.contains("\npopulation: 2400\n"), "a number in the file, not quoted: %s" % raw)
	# templates of world 2
	var t2 := WikiTpl.get_tpl(wid2, "location")
	var k2 := WikiTpl.field_keys(t2)
	eq([k2[0], k2[1]], ["population", "population_note"], "changed template: order kept, the note right after")
	eq(k2.count("population_note"), 1, "the note once")
	eq([str(t2["fields"][0]["type"]), str(t2["fields"][0]["label"])], ["number", "Einwohnerzahl"], "a number, its label kept")
	var saved := WikiTpl.save_tpl(wid2, t2)
	eq(WikiTpl.field_keys(saved), k2, "saving the template again keeps it")
	var ts := WikiTpl.get_tpl(wid2, "x_stadt")
	var ks := WikiTpl.field_keys(ts)
	eq(str(WikiTpl.find_field(ts, "population")["type"]), "number", "own copy: a number")
	eq(ks[ks.find("population") + 1], "population_note", "own copy: the note right after")
	eq(str(WikiTpl.find_field(WikiTpl.get_tpl(wid2, "x_markt"), "population")["type"]), "select", "an own choice field stays")
	var td := WikiTpl.get_tpl(wid2, "x_dorf")
	check(str(WikiTpl.find_field(td, "population")["type"]) == "number" and not WikiTpl.field_keys(td).has("population_note"), "a removed note does not come back")
	var tv := WikiTpl.get_tpl(wid2, "x_volk")
	check(str(WikiTpl.find_field(tv, "population")["type"]) == "text" and not WikiTpl.field_keys(tv).has("population_note"),
		"an own template of another category keeps its text field")
	eq([pop(volk), note_of(volk)], ["verstreut, ca. 2 Mio.", null], "and its pages keep their text")
	eq([pop(town2), note_of(town2)], [300, "ca. 300"], "pages of the changed template")
	eq([pop(stadt), note_of(stadt)], [5000, null], "pages of the own copy")
	eq(pop(markt), "many", "pages of a choice field stay")
	eq([pop(dorf), note_of(dorf)], [40, "etwa 40"], "the text is kept even without the note field")
	# world 3
	var t3 := WikiTpl.get_tpl(wid3, "location")
	check(not WikiTpl.field_keys(t3).has("population") and not WikiTpl.field_keys(t3).has("population_note"), "removed population: no note either")
	eq(pop(town3), "ca. 50", "and its pages stay")
	# report
	var rep := WikiMerge.report()
	var entries: Array = rep.get("entries", [])
	check(not bool(rep.get("seen", true)), "the report shows once more")
	eq((rep.get("later_backups", []) as Array).size(), 1, "the backup of the step is named in it")
	check(DirAccess.dir_exists_absolute(str((rep.get("later_backups", [""]) as Array)[0])), "and exists")
	eq(str(entries.back()["kind"]), "duplicate", "the entries of the merge stay, after the new ones")
	var kinds: Array = entries.map(func(e: Dictionary) -> String: return str(e["kind"]))
	eq(kinds.count("template"), 3, "three templates became number fields (changed place template, two own copies, not the people template)")
	check(kinds.has("population"), "converted pages are reported")
	var ids: Array = []
	for e: Dictionary in entries:
		ids.append_array(e["ids"])
	check(ids.has(str(town2["id"])) and ids.has(str(ruins["id"])) and ids.has(str(city["id"])), "with their pages")
	check(not ids.has(str(mill["id"])) and not ids.has(str(done["id"])), "a plain number that looks the same is not")
	# running the step again changes nothing (safe after a stop)
	var snap := snapshot([wid, wid2, wid3])
	eq(WikiMigrate._step10(), [], "nothing left to convert")
	eq(snapshot([wid, wid2, wid3]), snap, "pages and templates unchanged")


## Frontmatter of every page and the templates of the worlds.
func snapshot(wids: Array) -> String:
	var out: Array = []
	for wid: String in wids:
		out.append(Wiki.get_world(wid).get("templates_v2", {}))
		for p: Dictionary in Wiki.pages(wid):
			out.append(Notes.get_note(str(p["id"]))["extra"])
	return JSON.stringify(out)


func test_new_page() -> void:
	var w := Wiki.create_world("New world")
	var wid := str(w["id"])
	var n := Wiki.new_entry(wid, "location", "Neustadt")
	check(not n.is_empty(), "a new place")
	Wiki.set_field(n, "population", WikiMigrate.number_value("12.000"))
	var back := Notes.get_note(str(n["id"]))
	eq(Wiki.field(back, "population"), 12000, "a page made after the change stores a number")
	check(FileAccess.get_file_as_string(str(back["path"])).contains("\npopulation: 12000\n"), "unquoted in the file")
	Notes.rescan()
	eq(Wiki.field(Notes.get_note(str(n["id"])), "population"), 12000, "and reads it back as a number")


func test_format() -> void:
	# [value, field key, language, shown]
	var table := [
		[12000, "", "de", "12.000"], [12000, "", "en", "12,000"], [2400, "", "de", "2400"], [2400, "", "en", "2400"],
		[1200000, "", "de", "1.200.000"], [1200000, "", "en", "1,200,000"], [12.5, "", "de", "12,5"], [12.5, "", "en", "12.5"],
		[-12000, "", "de", "-12.000"], [12000.0, "", "en", "12,000"], [12345.25, "", "de", "12.345,25"], [0, "", "de", "0"],
		[12000, "year", "de", "12000"], [12000, "founded_year", "en", "12000"], [12000, "gruendungsjahr", "de", "12000"], [12000, "start", "de", "12000"],  # i18n-ok
		[12000, "population", "fr", "12 000"], [12000, "", "xx", "12,000"], [12000, "", "de_CH", "12.000"],
		["ca. 5", "", "de", "ca. 5"], ["", "", "de", ""], [null, "", "de", ""], [[1, 20000], "", "de", "1, 20.000"],
	]
	for row: Array in table:
		eq(WikiMigrate.format_number(row[0], str(row[1]), str(row[2])), row[3], "format %s (%s, %s)" % [str(row[0]), row[1], row[2]])
	# every result reads back as the same number
	for v: Variant in [0, 7, 2400, 12000, 99999, 1200000, -12000, 12.5, 1234.75]:
		for lang: String in ["de", "en", "fr"]:
			var text := WikiMigrate.format_number(v, "", lang)
			eq(WikiMigrate.parse_number(text), {"value": float(v), "exact": true}, "“%s” (%s) reads back" % [text, lang])
	var old := I18n.language
	I18n.language = "de"
	eq(WikiMigrate.format_number(12000), "12.000", "the UI language by default")
	I18n.language = old


func test_typed() -> void:
	# [typed, kind, population afterwards, note afterwards] – population was 500, no note
	var table := [
		["", "clear", null, null], ["12.000", "number", 12000, null], ["12 000", "number", 12000, null], ["12,000", "number", 12000, null],
		["  4500 ", "number", 4500, null], ["12,5", "number", 12.5, null], ["1,2 Mio.", "number", 1200000, null],
		["ca. 13.000", "note", 13000, "ca. 13.000"], ["10–12k", "note", 10000, "10–12k"], ["unbekannt", "note", 500, "unbekannt"],
	]
	for row: Array in table:
		var n := {"extra": {"population": 500}}
		var res := WikiMigrate.typed_number(n, "population", str(row[0]), "population_note")
		eq(str(res["kind"]), row[1], "typed “%s”: kind" % row[0])
		eq((n["extra"] as Dictionary).get("population"), row[2], "typed “%s”: population" % row[0])
		eq((n["extra"] as Dictionary).get("population_note"), row[3], "typed “%s”: note" % row[0])
	# without a note field: a number in a text is read, no number keeps the value
	var dc := {"extra": {"dc": 12}}
	eq(str(WikiMigrate.typed_number(dc, "dc", "15 (hard)")["kind"]), "read", "more than a number, no note field: read")
	eq(dc["extra"]["dc"], 15, "the number it starts with")
	eq(str(WikiMigrate.typed_number(dc, "dc", "schwer")["kind"]), "kept", "no number, no note field: kept")
	eq(dc["extra"]["dc"], 15, "the value stays")
	# an existing note is kept, the text joins it
	var kept := {"extra": {"population": 500, "population_note": "harbour not counted"}}
	WikiMigrate.typed_number(kept, "population", "ca. 600", "population_note")
	eq([kept["extra"]["population"], kept["extra"]["population_note"]], [600, "harbour not counted · ca. 600"], "the note is never overwritten")
	# a correction replaces the text the field put into the note before (the page editor passes it as previous)
	var fix := {"extra": {"population": 500}}
	WikiMigrate.typed_number(fix, "population", "ca. 13.000", "population_note")
	var res2 := WikiMigrate.typed_number(fix, "population", "ca. 14.000", "population_note", "ca. 13.000")
	eq([fix["extra"]["population"], fix["extra"]["population_note"], res2["note"]], [14000, "ca. 14.000", "ca. 14.000"], "a correction replaces the field's own text")
	WikiMigrate.typed_number(kept, "population", "ca. 700", "population_note", "ca. 600")
	eq(kept["extra"]["population_note"], "harbour not counted · ca. 700", "…the GM's own note stays")
	var unknown := {"extra": {"population": 500}}
	WikiMigrate.typed_number(unknown, "population", "ca. 600", "population_note")
	WikiMigrate.typed_number(unknown, "population", "unbekannt", "population_note", "ca. 600")
	eq([unknown["extra"]["population"], unknown["extra"]["population_note"]], [600, "ca. 600 · unbekannt"], "a text without a number keeps the text of the number that stays")
	WikiMigrate.typed_number(unknown, "population", "ca. 650", "population_note", ["ca. 600", "unbekannt"])
	eq(unknown["extra"]["population_note"], "ca. 650", "a correction with a number replaces every text the field put there")
	var res3 := WikiMigrate.typed_number(kept, "population", "750", "population_note", "ca. 700")
	eq([kept["extra"]["population"], kept["extra"]["population_note"], res3["note"]], [750, "harbour not counted", "harbour not counted"], "a plain number takes it out again")
	WikiMigrate.typed_number(fix, "population", "", "population_note", "ca. 14.000")
	check(not (fix["extra"] as Dictionary).has("population_note"), "clearing the field takes it out too")
	var reopened := {"extra": {"population": 13000, "population_note": "ca. 13.000"}}
	WikiMigrate.typed_number(reopened, "population", "ca. 14.000", "population_note")
	eq(reopened["extra"]["population_note"], "ca. 13.000 · ca. 14.000", "without a previous text (the page opened again) the note is only added to")
	var metres := {"extra": {}}
	eq(str(WikiMigrate.typed_number(metres, "height", "3 m")["kind"]), "read", "“3 m” in a number field without a note: read")
	eq(metres["extra"]["height"], 3, "…as 3")


## A workspace merged before with nothing to convert: step 10 makes no backup and no report.
func test_quiet_update() -> void:
	WikiMigrate.set_step(9)
	WikiMerge.set_report_path("")
	check(not WikiMigrate.step10_needed(), "nothing to convert yet")
	var before := backups()
	eq(WikiMigrate.run(), [10], "the step runs")
	eq(backups(), before, "nothing to convert: no backup")
	check(WikiMerge.report().is_empty(), "and no report")
	WikiMigrate.set_step(9)


## No merge report (deleted, or an empty workspace merged): step 10 gets a report of its own, and "Undo the merge" there
## puts nothing back – the merge stays and is not paused.
func test_own_report() -> void:
	WikiMigrate.set_step(9)
	WikiMerge.set_report_path("")
	var w := Wiki.create_world("Report world")
	var p := page(str(w["id"]), "location", "Steinfurt", {"population": "ca. 70"})
	eq(WikiMigrate.run(), [10], "the step runs")
	eq([pop(p), note_of(p)], [70, "ca. 70"], "the page is converted")
	var rep := WikiMerge.report()
	check(not rep.is_empty() and not bool(rep.get("seen", true)), "a report of its own, shown once")
	eq(str(rep.get("backup", "x")), "", "with nothing for “Undo the merge” to put back")
	check(bool(rep.get("after_merge", false)) and DirAccess.dir_exists_absolute(str(rep.get("step10_backup", ""))), "its backup is named")
	check(not WikiMerge.undo(), "undo puts nothing back")
	check(WikiMerge.merged() and not WikiMerge.paused(), "the wiki stays merged, not paused")
	eq(pop(p), 70, "and the page stays converted")


## Pages that come in after step 10 get their number the same way.
func test_later() -> void:
	eq(WikiMigrate.step(), WikiMigrate.STEP, "at the newest step")
	var w := Wiki.create_world("Later world")
	var wid := str(w["id"])
	# a note made outside the wiki in the world's place folder joins it (WikiMerge.adopt)
	var loose := Notes.create_note("", "Furtheim", {"folder": "%s/%s" % [w["folder"], WikiTplStd.FOLDERS["location"]], "type": "note"})
	loose["extra"] = {"population": "ca. 900"}
	Notes.save_note(loose)
	check(WikiMerge.adopt(str(loose["id"])), "a loose note joins the wiki")
	eq(Wiki.kind_of(Notes.get_note(str(loose["id"]))), "location", "as a place (its folder)")
	eq([pop(loose), note_of(loose)], [900, "ca. 900"], "adopt: the text becomes the number, the text the note")
	# a page made in a sync target (it names its world and template itself)
	var synced := page(wid, "location", "Sync town", {"population": "12 000"})
	WikiMerge.after_sync([str(synced["id"])])
	eq([pop(synced), note_of(synced)], [12000, null], "after_sync: a page from the target gets its number")
	# a page whose text came back from a target, and a template with a text field
	var pulled := page(wid, "location", "Pulled town", {"population": "1.500"})
	var t := WikiTpl.create(wid, "Clan", "", "people")
	WikiTpl.add_field(t, "Population", "text")
	WikiTpl.save_tpl(wid, t)
	eq(str(WikiTpl.find_field(WikiTpl.get_tpl(wid, str(t["key"])), "population").get("type", "")), "text", "an own text field “population”")
	var clan := page(wid, str(t["key"]), "Clan of the hills", {"population": "ca. 300"})
	var hills := page(wid, "region", "Hills", {"population": "ca. 5"})
	eq(WikiMigrate.upgrade_all_pages(), 1, "every page with a text population: one to convert")
	eq(pop(pulled), 1500, "a pulled text becomes the number")
	eq(pop(clan), "ca. 300", "a template with a text field keeps its texts")
	eq(pop(hills), "ca. 5", "a template without the field too")
	eq(WikiMigrate.upgrade_all_pages(), 0, "again: nothing")
	# a start after the update converts what came in while the app was closed (or in another workspace)
	var late := page(wid, "location", "Late town", {"population": "3,2k"})
	eq(WikiMigrate.run(), [], "nothing to migrate")
	eq(pop(late), 3200, "run(): a page that came in since gets its number")
	# a package of an older app version: an old place page with a text population
	var old := page(wid, "place", "Package town", {"population": "ca. 4.000", "category": "town"})
	var im := PkgAreas.Import.new()
	im.remap = {"page:abc": str(old["id"])}
	PkgWorld._people_pages(im)
	eq(str(Notes.get_note(str(old["id"]))["extra"]["dmc_kind"]), "location", "package: an old place page gets its template")
	eq([pop(old), note_of(old)], [4000, "ca. 4.000"], "package: its population becomes the number")
	# a place template of an older package (population still a text field) comes in as a number field with the note
	var oldt := WikiTpl.get_tpl(wid, "location").duplicate(true)
	WikiTpl.find_field(oldt, "population")["type"] = "text"
	oldt["fields"] = (oldt["fields"] as Array).filter(func(f: Dictionary) -> bool: return str(f["key"]) != "population_note")  # before the note existed
	oldt["label"] = "Location"
	var im2 := PkgAreas.Import.new()
	im2.world_id = wid
	im2.manifest = {"id": "old-package"}
	var got := PkgTemplates.import_entry("x/location", {"template": oldt, "category": "Places##category", "on": true}, im2)
	eq(got, "%s/location" % wid, "package: the place template replaces the unchanged standard one")
	var lt := WikiTpl.get_tpl(wid, "location")
	eq(str(WikiTpl.find_field(lt, "population").get("type", "")), "number", "package: population stays a number field")
	check(not WikiTpl.find_field(lt, "population_note").is_empty(), "package: with the note field")
	check(PkgTemplates.update_entry("x/location", {"template": oldt, "category": "Places##category"}, im2, "%s/location" % wid), "package update")
	eq(str(WikiTpl.find_field(WikiTpl.get_tpl(wid, "location"), "population").get("type", "")), "number", "package update: population stays a number field")
	var own_old := oldt.duplicate(true)
	own_old["key"] = "own_hamlet"
	own_old["label"] = "Hamlet"
	var got2 := PkgTemplates.import_entry("x/own_hamlet", {"template": own_old, "category": "Places##category", "on": true}, im2)
	eq(str(WikiTpl.find_field(WikiTpl.get_tpl(wid, str(got2).get_slice("/", 1)), "population").get("type", "")), "number",
		"package: an own template of the places category too")


## Numbers as the language writes them: hover card (one line with the note), print, players' phones.
func test_display() -> void:
	var c := Campaigns.create_campaign("Display campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var p := page(wid, "location", "Grauenfels", {"population": 12000, "population_note": "ca. 12.000", "category": "town"})
	var ev := page(wid, "event", "Founding", {"year": 12000})
	var old := I18n.language
	I18n.language = "en"
	var t := WikiTpl.get_tpl(wid, "location")
	var facts := AppLinks.page_facts(p, t)
	check(facts.has("Population: 12,000 (ca. 12.000)"), "hover card: the number with its note in one line: %s" % str(facts))
	check(not facts.any(func(f: String) -> bool: return f.begins_with("Population note")), "the note has no line of its own")
	check(AppLinks.page_facts(ev, WikiTpl.get_tpl(wid, "event")).has("Year: 12000"), "a year has no group marks")
	check(WikiPrint.article(Notes.get_note(str(p["id"])), "").contains("<td>12,000</td>"), "print: 12,000")
	Wiki.set_known(cid, str(p["id"]), "known")
	check(RemoteWiki.fields(Notes.get_note(str(p["id"])), wid).any(func(r: Array) -> bool: return str(r[1]) == "12,000"), "phones: 12,000")
	I18n.language = "de"
	check(AppLinks.page_facts(p, t).any(func(f: String) -> bool: return f.ends_with(": 12.000 (ca. 12.000)")), "German: 12.000")
	check(WikiPrint.article(Notes.get_note(str(p["id"])), "").contains("<td>12.000</td>"), "print in German: 12.000")
	I18n.language = old


## The page editor: a number field shows the number as the language writes it and stores numbers.
func test_editor() -> void:
	var old := I18n.language
	I18n.language = "de"
	var w := Wiki.create_world("Editor world")
	var wid := str(w["id"])
	var p := page(wid, "location", "Brückwald", {"population": 12000})
	var id := str(p["id"])
	var ui := WikiPage.new()
	ui.size = Vector2(1100, 800)
	add_child(ui)
	ui.show_page(Notes.get_note(id), "", "", true)
	await frames(2)
	var le := ui.find_child("Field_population", true, false) as LineEdit
	var note_le := ui.find_child("Field_population_note", true, false) as LineEdit
	check(le != null and note_le != null, "number field and note field")
	if le == null or note_le == null:
		ui.queue_free()
		I18n.language = old
		return
	eq(le.text, "12.000", "the editor shows the number as the language writes it")
	# another field changes: the number stays a number (it was saved back as text before)
	(ui.find_child("SummaryEdit", true, false) as LineEdit).text = "A town by the bridge."
	ui.call("_mark")
	ui.save_now()
	eq(pop(p), 12000, "an untouched number field stays a number")
	check(FileAccess.get_file_as_string(str(Notes.get_note(id)["path"])).contains("\npopulation: 12000\n"), "unquoted in the file")
	# typed numbers
	for row: Array in [["13.500", 13500], ["14 000", 14000], ["15,000", 15000], ["2,5", 2.5], ["", null], ["12.000", 12000]]:
		le.text = str(row[0])
		ui.call("_mark")
		ui.save_now()
		eq(pop(p), row[1], "typed “%s”" % row[0])
	eq(note_of(p), null, "no note so far")
	# more than a number: waits while the GM is in the field, then the number and the text in the note
	le.grab_focus()
	le.text = "ca. 15.000"
	ui.set("_from_timer", true)
	ui.save_now()
	ui.set("_from_timer", false)
	eq(pop(p), 12000, "while typing: not read yet")
	ui.flush()
	eq([pop(p), note_of(p)], [15000, "ca. 15.000"], "left: the number and the text in the note")
	eq([le.text, note_le.text], ["15.000", "ca. 15.000"], "both fields show it")
	# no number at all: the value stays, the text joins the note
	le.text = "unbekannt"
	ui.flush()
	eq([pop(p), note_of(p)], [15000, "ca. 15.000 · unbekannt"], "no number: the value stays, the text joins the note")
	eq(le.text, "15.000", "the field shows the value again")
	# a correction with a number replaces what the field put into the note while the page is open
	le.text = "ca. 16.000"
	ui.flush()
	eq([pop(p), note_of(p)], [16000, "ca. 16.000"], "a correction replaces the field's texts in the note")
	eq(note_le.text, "ca. 16.000", "…the note field shows it")
	le.text = "16.500"
	ui.flush()
	eq([pop(p), note_of(p)], [16500, null], "a plain number takes the field's text out of the note")
	le.text = "ca. 15.000"
	ui.flush()
	eq([pop(p), note_of(p)], [15000, "ca. 15.000"], "the text again")
	le.text = "unbekannt"
	ui.flush()
	le.release_focus()
	# read view
	ui.show_page(Notes.get_note(id), "", "", false)
	await frames(2)
	check(labels(ui).has("15.000"), "the page shows 15.000")
	# a number field without a note field
	var hz := page(wid, "hazard", "Pit", {"dc": 12})
	ui.show_page(Notes.get_note(str(hz["id"])), "", "", true)
	await frames(2)
	var dc := ui.find_child("Field_dc", true, false) as LineEdit
	dc.text = "15 (hard)"
	ui.flush()
	eq(Wiki.field(Notes.get_note(str(hz["id"])), "dc"), 15, "no note field: the number is read from the text")
	eq(dc.text, "15", "and shown")
	dc.text = "schwer"
	ui.flush()
	eq(Wiki.field(Notes.get_note(str(hz["id"])), "dc"), 15, "no number: the value stays")
	eq(dc.text, "15", "the field shows it again")
	# a year keeps its digits
	var ev := page(wid, "event", "Founding", {"year": 12000})
	ui.show_page(Notes.get_note(str(ev["id"])), "", "", true)
	await frames(2)
	eq((ui.find_child("Field_year", true, false) as LineEdit).text, "12000", "a year without group marks")
	ui.show_page({}, "", "", false)
	ui.queue_free()
	I18n.language = old
