extends Node
## Tests for sheet templates (sheets/core/sheet_template.gd, sheet_templates.gd, templates/*.json): the three built-ins are
## valid with all five view kinds, the 2024 field checklist, the 2014 differences, the invalid fixtures
## (tests/fixtures/sheets/templates_bad/), unknown-but-well-formed rules ids, show_if errors → visible, missing view kinds,
## migrate_custom, and the registry with templates in the workspace.
##
##   DMC_WORKSPACE=<scratch> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_template_test.gd

const BAD := "res://tests/fixtures/sheets/templates_bad/"
## fixture -> part of the expected English error
const BAD_EXPECT := {
	"unknown_widget.json": "unknown widget “fireworks”",
	"url_label.json": "links (://) are not allowed",
	"newer_format.json": "needs a newer Table Imp",
	"calc_cycle.json": "refer to each other in a circle",
	"bad_roll.json": "the dice formula is not valid",
	"too_many_sections.json": "Too many sections (at most 64)",
}

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func read(path: String) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d if d is Dictionary else {}


func run() -> void:
	SheetTemplates.refresh()
	test_builtins()
	test_checklist_2024()
	test_2014()
	test_free()
	test_bad_fixtures()
	test_rules_id()
	test_visible()
	test_missing_view()
	test_params()
	test_migrate_custom()
	test_eval_calc()
	await test_registry()
	print("sheet_template_test: %d failure(s)" % failures)


func test_builtins() -> void:
	for id: String in SheetTemplates.BUILTIN:
		var d := SheetTemplates.builtin_data(id)
		check(not d.is_empty(), "%s: built-in JSON loads" % id)
		var full := SheetTemplate.check_full(d)
		eq(full["errors"], [], "%s: no errors" % id)
		eq(full["warnings"], [], "%s: no warnings" % id)
		var t := SheetTemplates.get_template(id)
		check(t != null, "%s: in the registry" % id)
		if t == null:
			continue
		eq(t.id, id, "%s: id" % id)
		for kind: String in SheetTemplate.VIEW_KINDS:
			check(not t.view(kind).is_empty(), "%s: view kind %s present in the file" % [id, kind])
			check(not (d["views"] as Dictionary).get(kind, {}).is_empty(), "%s: view %s in the JSON itself" % [id, kind])
			for ref: String in t.view_sections(kind):
				check(not t.section(ref).is_empty(), "%s: %s refers to a section that exists: %s" % [id, kind, ref])
		var text := FileAccess.get_file_as_string("res://sheets/core/templates/%s.json" % id).to_lower()
		for pi: String in ["d&d", "dungeons", "dragons", "wizards of the coast", "player's handbook", "beyond"]:
			check(not text.contains(pi), "%s: no product identity (%s)" % [id, pi])
		check(not t.title().is_empty(), "%s: title" % id)
	eq(SheetTemplates.get_template("dnd5e-2024").rules, "dnd5e-2024", "2024 rules")
	eq(SheetTemplates.get_template("dnd5e-2014").rules, "dnd5e-2014", "2014 rules")
	eq(SheetTemplates.get_template("free").rules, "", "free has no rules")
	check(SheetTemplates.get_template("nope") == null, "unknown template is null")


## Every widget (with its parameters) of a template, also those of virtual "<w>_only" refs of a view.
func widgets_of(t: SheetTemplate, kinds: Array) -> Array:
	var out: Array = []
	for kind: String in kinds:
		for ref: String in t.view_sections(kind):
			for w: Variant in t.section(ref).get("widgets", []):
				out.append(w)
	return out


func has_widget(ws: Array, wname: String, pred: Callable = Callable()) -> bool:
	for w: Dictionary in ws:
		if str(w.get("w", "")) == wname and (not pred.is_valid() or bool(pred.call(w))):
			return true
	return false


func test_checklist_2024() -> void:
	var t := SheetTemplates.get_template("dnd5e-2024")
	if t == null:
		check(false, "2024 template missing")
		return
	var all := widgets_of(t, SheetTemplate.VIEW_KINDS)
	var tabs := widgets_of(t, ["tabs"])
	var paper := widgets_of(t, ["paper"])
	var list_has := func(key: String, items: Array) -> Callable:
		return func(w: Dictionary) -> bool:
			var l: Variant = w.get(key)
			if not (l is Array):
				return false
			for x: String in items:
				if not (l as Array).has(x):
					return false
			return true
	var checklist := {
		"identity": list_has.call("fields", ["name", "species", "class", "subclass", "background", "level", "xp"]),
		"ability_block": func(w: Dictionary) -> bool: return w.get("saves") == true,
		"skills": Callable(),
		"combat_strip": list_has.call("show", ["ac", "shield", "init", "speed", "size", "passive", "pb"]),
		"hp": Callable(), "hit_dice": Callable(), "death_saves": Callable(), "inspiration": Callable(),
		"attacks": list_has.call("columns", ["name", "bonus", "damage", "mastery", "notes"]),
		"features": Callable(), "traits": Callable(), "feats": Callable(), "profs": Callable(),
		"spellcasting": Callable(), "spell_slots": Callable(), "spell_list": Callable(),
		"alignment": Callable(), "languages": Callable(), "equipment": Callable(), "attunement": Callable(), "coins": Callable(),
		"rests": Callable(),
	}
	for wname: String in checklist:
		check(has_widget(all, wname, checklist[wname]), "2024 checklist: %s" % wname)
		check(has_widget(tabs, wname, checklist[wname]), "2024 tabs view shows %s" % wname)
		if wname != "rests":
			check(has_widget(paper, wname, checklist[wname]), "2024 paper view shows %s" % wname)
	for key: String in ["appearance", "backstory", "personality"]:
		check(has_widget(all, "text", func(w: Dictionary) -> bool: return w.get("key") == key), "2024 checklist: text %s" % key)
	check(t.option("weapon_mastery") == true and t.option("heroic_inspiration") == true, "2024 options")
	I18n.setup("de")
	eq(t.label("inspiration", "x"), "Heldenhafte Inspiration", "2024 label in German")
	eq(t.label("species", "x"), "Spezies", "2024 species label in German")
	I18n.setup("en")
	eq(t.label("species", "x"), "Species", "2024 species label")
	eq(t.label("no_such_label", "Fallback"), "Fallback", "label fallback")
	eq(Array(t.calc_order()), ["carry", "push"], "calc order")


func test_2014() -> void:
	var t := SheetTemplates.get_template("dnd5e-2014")
	if t == null:
		check(false, "2014 template missing")
		return
	var all := widgets_of(t, SheetTemplate.VIEW_KINDS)
	check(has_widget(all, "attacks"), "2014 has attacks")
	check(not has_widget(all, "attacks", func(w: Dictionary) -> bool: return (w.get("columns", []) as Array).has("mastery")),
		"2014 attacks have no mastery column")
	eq(t.label("species", "Species"), "Race", "2014 Race label")
	eq(t.label("inspiration", ""), "Inspiration", "2014 inspiration label")
	eq(t.label("background_feature", ""), "Background feature", "2014 background feature label")
	I18n.setup("de")
	eq(t.label("species", "Spezies"), "Volk", "2014 Race label in German")
	I18n.setup("en")
	check(t.option("weapon_mastery") == false and t.option("origin_feat") == false, "2014 options")
	eq(t.option("exhaustion_model"), "2014", "2014 exhaustion model")
	for key: String in ["ideals", "bonds", "flaws"]:
		check(has_widget(all, "text", func(w: Dictionary) -> bool: return w.get("key") == key), "2014 text %s" % key)
	check(has_widget(all, "spell_list", func(w: Dictionary) -> bool: return w.get("group") == "class"), "2014 spells per class")


func test_free() -> void:
	var t := SheetTemplates.get_template("free")
	var all := widgets_of(t, SheetTemplate.VIEW_KINDS)
	for wname: String in ["identity", "ability_block", "combat_strip", "hp", "notes", "equipment", "coins", "custom_fields"]:
		check(has_widget(all, wname), "free has %s" % wname)
	check(not has_widget(all, "spell_list") and not has_widget(all, "features"), "free has no rules widgets")


func test_bad_fixtures() -> void:
	for fn: String in BAD_EXPECT:
		var d := read(BAD + fn)
		check(not d.is_empty(), "%s loads" % fn)
		var errs := SheetTemplate.check(d)
		var found := errs.any(func(e: String) -> bool: return e.contains(str(BAD_EXPECT[fn])))
		check(found, "%s gives “%s”, got %s" % [fn, BAD_EXPECT[fn], errs])
		check(SheetTemplate.load_data(d) == null, "%s: load_data refuses it" % fn)
	# the built-in-id fixture is a valid template: it is refused by the registry, not by check()
	eq(SheetTemplate.check(read(BAD + "builtin_id.json")), [] as Array[String], "builtin_id fixture itself is well-formed")
	var cat: Dictionary = (load("res://sheets/core/i18n_de.gd") as GDScript).get_script_constant_map()["DATA"]
	check(cat.has("This sheet template needs a newer Table Imp."), "error key in the German catalog")
	if I18n.MODULES.has("sheets/core"):      # registered by the doc-model package
		I18n.setup("de")
		var loc := SheetTemplate.check_localized(read(BAD + "newer_format.json"))
		check(loc.size() == 1 and loc[0] == "Diese Bogenvorlage braucht ein neueres Table Imp.", "localized error: %s" % [loc])
		I18n.setup("en")
	check(not SheetTemplate.check("not a dict").is_empty(), "non-dictionary refused")
	check(not SheetTemplate.check({"format": "something"}).is_empty(), "wrong format refused")


func free_copy(id: String) -> Dictionary:
	var d := SheetTemplates.builtin_data("free")
	d["id"] = id
	return d


func test_rules_id() -> void:
	var d := free_copy("homebrew-sheet")
	d["rules"] = "homebrew-5e"
	eq(SheetTemplate.check(d), [] as Array[String], "an unknown but well-formed rules id is valid (installation is not checked)")
	d["rules"] = "Bad Rules!"
	check(not SheetTemplate.check(d).is_empty(), "a malformed rules id is refused")
	d["rules"] = "dnd5e-2024"
	d["id"] = "x"
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("Invalid template id")), "short id refused")


func test_visible() -> void:
	var none := func(_ref: String) -> Variant: return null
	var res := func(ref: String) -> Variant:
		if ref == "spell.any":
			return false
		return 0.0
	check(SheetTemplate.visible({}, none), "no show_if → visible")
	check(SheetTemplate.visible({"show_if": "@res.nothing.max > 0"}, none), "show_if without a value → visible")
	check(SheetTemplate.visible({"show_if": "1 / 0"}, none), "show_if that fails → visible")
	check(SheetTemplate.visible({"show_if": "@nonsense"}, none), "show_if that does not compile → visible")
	check(not SheetTemplate.visible({"show_if": "@spell.any"}, res), "show_if false → hidden")
	check(SheetTemplate.visible({"show_if": "@spell.any or @helper == 0"}, res), "show_if true → visible")


func test_missing_view() -> void:
	var d := free_copy("no-compact")
	(d["views"] as Dictionary).erase("compact")
	(d["views"] as Dictionary).erase("table")
	(d["sections"] as Dictionary).erase("actions")
	var full := SheetTemplate.check_full(d)
	eq(full["errors"], [] as Array[String], "missing view kinds are no error")
	check((full["warnings"] as Array).any(func(w: String) -> bool: return w.contains("“compact” is missing")), "warning for the missing view")
	var t := SheetTemplate.load_data(d)
	check(t != null and not t.view("compact").is_empty() and not t.view("table").is_empty(), "missing views filled from the built-in")
	if t != null:
		check(not t.section("actions").is_empty(), "sections the filled view needs are copied too")
		check(t.warnings.size() >= 2, "warnings kept on the template")


func test_params() -> void:
	var d := free_copy("params")
	var secs: Dictionary = d["sections"]
	secs["extra"] = {"title": {"en": "Extra"}, "widgets": [{"w": "skills", "columns": 3}]}
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("value “3” is not allowed")), "int param range")
	secs["extra"] = {"title": {"en": "Extra"}, "widgets": [{"w": "hp", "compact": "yes"}]}
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("wrong type")), "bool param type")
	secs["extra"] = {"title": {"en": "Extra"}, "widgets": [{"w": "text"}]}
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("is required")), "required param")
	secs["extra"] = {"title": {"en": "Extra"}, "widgets": [{"w": "hp", "sparkle": true}]}
	var full := SheetTemplate.check_full(d)
	eq(full["errors"], [] as Array[String], "unknown param is no error")
	check((full["warnings"] as Array).any(func(w: String) -> bool: return w.contains("sparkle")), "unknown param warning")
	secs["extra"] = {"title": {"en": "Extra"}, "widgets": [{"w": "custom_fields", "keys": ["deity"]}]}
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("unknown field “deity”")), "custom_fields key must exist")
	d["fields"] = {"deity": {"type": "text", "label": {"en": "Deity", "de": "Gottheit"}, "max": 80},
		"renown": {"type": "int", "label": {"en": "Renown"}, "min": 0, "max": 99, "default": 0}}
	eq(SheetTemplate.check(d), [] as Array[String], "custom_fields with existing keys")
	secs["extra"] = {"title": {"en": "Extra"}, "widgets": [{"w": "stat", "label": {"en": "Renown x2"}, "value": "@custom.renown * 2",
		"roll": "1d20+{@custom.renown}"}]}
	eq(SheetTemplate.check(d), [] as Array[String], "stat with custom refs and a roll")
	secs["extra"] = {"title": {"en": "Extra"}, "widgets": [{"w": "stat", "label": {"en": "Deity"}, "value": "@custom.deity"}]}
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("is not a number or yes/no field")), "text field in a formula")
	secs["extra"] = {"title": {"en": "Extra"}, "widgets": [{"w": "stat", "label": {"en": "X"}, "value": "@calc.nope"}]}
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("“@calc.nope” does not exist")), "unknown calc ref")
	secs.erase("extra")
	(d["views"]["compact"]["sections"] as Array).append("nowhere")
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("unknown section “nowhere”")), "unknown section in a view")
	(d["views"]["compact"]["sections"] as Array).pop_back()
	(d["views"]["compact"]["sections"] as Array).append("fireworks_only")
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("unknown section “fireworks_only”")), "virtual section of an unknown widget")
	(d["views"]["compact"]["sections"] as Array).pop_back()
	d["title"] = {"en": "Bad\u0007title"}
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("control characters")), "control characters")
	d["title"] = {"en": "x".repeat(201)}
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("text too long")), "label too long")
	d["title"] = {"en": "Params"}
	d["license"] = "CC-BY-4.0 https://creativecommons.org/licenses/by/4.0/"
	d["preview"] = "media/preview.png"
	eq(SheetTemplate.check(d), [] as Array[String], "license may contain a link; media path ok")
	d["preview"] = "sheets/params/preview.png"
	check(SheetTemplate.check(d).any(func(e: String) -> bool: return e.contains("media/<file>")), "preview outside media/")
	check(SheetTemplate.media_path_ok("media/preview.webp") and not SheetTemplate.media_path_ok("media/../x.png")
		and not SheetTemplate.media_path_ok("media/a/b.png"), "media paths")
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	eq(SheetTemplate.check_media("media/p.png", img.save_png_to_buffer()), "", "a real PNG passes")
	check(not SheetTemplate.check_media("media/p.png", "nope".to_utf8_buffer()).is_empty(), "a broken PNG fails")
	check(not SheetTemplate.check_media("media/o.svg", "<svg><script>x</script></svg>".to_utf8_buffer()).is_empty(), "an SVG with a script fails")


func test_migrate_custom() -> void:
	var d := free_copy("migrating")
	d["version"] = "1.1.0"
	d["fields"] = {"new_key": {"type": "int"}, "kept": {"type": "int"}}
	d["migrate"] = {"old_key": "new_key", "gone": "kept"}
	var t := SheetTemplate.load_data(d)
	check(t != null, "migrating template loads")
	if t == null:
		return
	var doc := {"sheet": {"template": "migrating", "template_version": "1.0.0",
		"custom": {"old_key": 3, "unknown": "x", "gone": 1, "kept": 2}}}
	check(SheetTemplate.migrate_custom(doc, t), "migrate_custom reports a change")
	var c: Dictionary = doc["sheet"]["custom"]
	eq(c.get("new_key"), 3, "old key renamed")
	check(not c.has("old_key"), "old key gone")
	eq(c.get("unknown"), "x", "unknown keys are kept")
	eq(c.get("gone"), 1, "a rename onto an existing key keeps both")
	eq(c.get("kept"), 2, "existing value not overwritten")
	eq(doc["sheet"]["template_version"], "1.1.0", "template version remembered")
	check(not SheetTemplate.migrate_custom(doc, t), "second run changes nothing")


func test_eval_calc() -> void:
	var t := SheetTemplates.get_template("dnd5e-2024")
	var vals := t.eval_calc(func(ref: String) -> Variant:
		if ref == "ability.str":
			return 16.0
		return null)
	eq(vals.get("carry"), 240.0, "carry = STR × 15")
	eq(vals.get("push"), 480.0, "push uses @calc.carry")
	var broken := t.eval_calc(func(_ref: String) -> Variant: return null)
	check(broken.get("carry") == null and broken.get("push") == null, "unresolved values are null")


func test_registry() -> void:
	var dir := SheetTemplates.install_dir()
	Store.ensure_dir(dir)
	var hits := [0]
	var on_changed := func() -> void: hits[0] += 1
	SheetTemplates.bus().changed.connect(on_changed)
	var own := free_copy("my-sheet")
	own["title"] = {"en": "My sheet", "de": "Mein Bogen"}
	own["rules"] = "dnd5e-2024"
	Store.write_json(dir.path_join("my-sheet.json"), own)
	var packed := free_copy("pack-sheet")
	packed["title"] = {"en": "Packed sheet"}
	Store.write_json(dir.path_join("pack-sheet.json"), {"template": packed, "origin": "package", "package_id": "pkg-1", "preview": ""})
	Store.write_json(dir.path_join("fake-builtin.json"), read(BAD + "builtin_id.json"))
	Store.write_json(dir.path_join("broken.json"), read(BAD + "unknown_widget.json"))
	var dup := free_copy("my-sheet")
	Store.write_json(dir.path_join("zz-duplicate.json"), dup)
	check(SheetTemplates.get_template("my-sheet") == null, "not listed before reload")
	SheetTemplates.refresh()
	eq(hits[0], 1, "bus().changed emitted on reload")
	var ids := SheetTemplates.list().map(func(e: Dictionary) -> String: return str(e["id"]))
	check(ids.has("my-sheet") and ids.has("pack-sheet"), "workspace templates listed after reload: %s" % [ids])
	eq(ids.slice(0, 3), ["dnd5e-2024", "dnd5e-2014", "free"], "built-ins first")
	check(not ids.has("bad-unknown-widget"), "invalid workspace file ignored")
	eq(ids.count("my-sheet"), 1, "duplicate id listed once")
	var pk: Dictionary = SheetTemplates.list().filter(func(e: Dictionary) -> bool: return e["id"] == "pack-sheet")[0]
	eq(pk["origin"], "package", "wrapper origin")
	eq(pk["package_id"], "pkg-1", "wrapper package id")
	var mine: Dictionary = SheetTemplates.list().filter(func(e: Dictionary) -> bool: return e["id"] == "my-sheet")[0]
	eq(mine["origin"], "file", "bare file origin")
	# a workspace file with a built-in id is ignored with a warning; the built-in stays
	var b := SheetTemplates.get_template("dnd5e-2024")
	check(b != null and b.title() == "5E (2024)", "built-in not replaced by a workspace file")
	var warns := SheetTemplates.warnings()
	check(Array(warns).any(func(w: String) -> bool: return w.contains("fake-builtin.json") and w.contains("built-in")), "warning for the built-in id: %s" % [warns])
	check(Array(warns).any(func(w: String) -> bool: return w.contains("broken.json")), "warning for the invalid file")
	check(Array(warns).any(func(w: String) -> bool: return w.contains("zz-duplicate.json")), "warning for the duplicate id")
	# list by rules
	var r24 := SheetTemplates.list("dnd5e-2024").map(func(e: Dictionary) -> String: return str(e["id"]))
	eq(r24, ["dnd5e-2024", "my-sheet"], "list by rules")
	eq(SheetTemplates.list("").map(func(e: Dictionary) -> String: return str(e["id"])), ["free", "pack-sheet"], "list of free templates")
	# for_rules and the setting
	eq(SheetTemplates.for_rules("dnd5e-2024"), "dnd5e-2024", "default template for 2024")
	eq(SheetTemplates.for_rules("dnd5e-2014"), "dnd5e-2014", "default template for 2014")
	eq(SheetTemplates.for_rules(""), "free", "default template without rules")
	eq(SheetTemplates.for_rules("homebrew-5e"), "free", "package rule set without own template")
	App.set_setting("sheet_template_dnd5e-2024", "my-sheet")
	eq(SheetTemplates.for_rules("dnd5e-2024"), "my-sheet", "setting picks the template")
	App.set_setting("sheet_template_dnd5e-2024", "pack-sheet")
	eq(SheetTemplates.for_rules("dnd5e-2024"), "dnd5e-2024", "a template of other rules is not taken")
	App.set_setting("sheet_template_dnd5e-2024", "")
	# fallback_for
	eq(SheetTemplates.fallback_for({"sheet": {"template": "my-sheet", "rules": "dnd5e-2024"}}), "my-sheet", "own template")
	eq(SheetTemplates.fallback_for({"sheet": {"template": "gone", "rules": "dnd5e-2014"}}), "dnd5e-2014", "missing → built-in of the rules")
	eq(SheetTemplates.fallback_for({"sheet": {"template": "gone", "rules": "homebrew-5e"}}), "free", "missing, other rules → free")
	eq(SheetTemplates.fallback_for({}), "free", "no sheet → free")
	# remove the files: gone after reload
	for fn: String in ["my-sheet.json", "pack-sheet.json", "fake-builtin.json", "broken.json", "zz-duplicate.json"]:
		DirAccess.remove_absolute(dir.path_join(fn))
	SheetTemplates.refresh()
	check(SheetTemplates.get_template("my-sheet") == null, "removed template gone after reload")
	eq(SheetTemplates.list().size(), 3, "only the built-ins left")
	SheetTemplates.bus().changed.disconnect(on_changed)
	await get_tree().process_frame
