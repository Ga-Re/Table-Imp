extends Node
## Tests for the identity names on the character sheet (species, class + level, subclass, background) and the captions of
## the stat tiles:
## - characters of the old model migrated WITHOUT the rules package keep their names as free text (editable), and no
##   empty own text hides a name chosen later (rules package installed, class / background / species / subclass picked
##   through the rules, rules helper off and on), in English and German;
## - sheets of the older migration that still carry empty name pins are repaired on open;
## - with the rules package installed the rule set's names show (German names in the German UI): migration with rules,
##   remap ("map now"), new characters of the wizard;
## - every view (tabs, paper, table, sidebar), the phone snapshot line and print show species, class with level, subclass
##   and background;
## - the captions of the combat tiles, identity fields and ability names never cut a word ("Rüstungskl…") in English and
##   German at the widths 320 / 600 / 1000.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_identity_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const H := preload("res://sheets/stats/stat_kit.gd")
const NAMES: Array[String] = ["species", "class", "subclass", "background"]

var failures := 0
var host: VBoxContainer


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	I18n.setup("en")
	_clean_rules()
	host = VBoxContainer.new()
	host.size = Vector2(1000, 800)
	add_child(host)
	await test_without_rules_then_picked()
	await test_old_empty_pins_repaired()
	await test_legacy_texts_with_rules()
	await test_wizard_character()
	await test_views_snapshot_print()
	await test_captions()
	I18n.setup("en")
	print("sheet_identity_test: %d failure(s)" % failures)

# ================================================================ helpers

func _clean_rules() -> void:
	var d := RuleSets.dir()
	if DirAccess.dir_exists_absolute(d):
		for f: String in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(f))
	RuleSets.refresh()


func _install() -> RuleSet:
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	return RuleSets.get_set("dnd5e-2024")


## A character of the old model (Model.character(), no sheet) with the given texts.
func legacy(n: String, species: String, cls: String, sub: String, bg: String, level: int) -> String:
	var d := Model.character(n)
	d["species"] = species
	d["class_name"] = cls
	d["subclass"] = sub
	d["background"] = bg
	d["level"] = level
	d["ac"] = 15
	d.erase("sheet")
	Campaigns.save_character(d)
	return str(d["id"])


## A fresh session (closes an open one first: the rules may have changed).
func reopen(id: String) -> SheetSession:
	var old := SheetSession.live(id)
	if old != null:
		old.close()
	return SheetSession.open(id)


## {species, class, subclass, background} as the identity widget shows them (LineEdit in free mode, label / link with the
## helper on; "" for "—"), plus "_edit": true when the names are editable.
func shown(s: SheetSession, place: String = "edit") -> Dictionary:
	var w := SheetWidgets.make("identity", {"w": "identity"}, s, place)
	host.add_child(w)
	await frames(1)
	var out := read_identity(w)
	host.remove_child(w)
	w.queue_free()
	return out


func read_identity(root: Node) -> Dictionary:
	var out := {"_edit": false}
	for f: String in NAMES:
		var hits := root.find_children("Field_" + f, "", true, false)
		if hits.is_empty():
			out[f] = null
			continue
		var e := hits[0].find_children("Edit", "LineEdit", true, false)
		if not e.is_empty():
			out[f] = (e[0] as LineEdit).text
			out["_edit"] = true
			continue
		var t := hits[0].find_children("Text", "", true, false)
		var txt := str(t[0].get("text")) if not t.is_empty() else ""
		out[f] = "" if txt == "—" else txt
	return out


func name_overrides(s: SheetSession) -> Dictionary:
	var out := {}
	var ov: Variant = SheetDoc.dig(s.doc, ["sheet", "overrides"])
	if ov is Dictionary:
		for k: String in SheetDoc.NAME_KEYS:
			if (ov as Dictionary).has(k):
				out[k] = ov[k].get("value")
	return out


func act_ok(s: SheetSession, action: String, a: Dictionary) -> void:
	var r := s.act(action, a)
	check(bool(r.get("ok", false)), "%s: %s" % [action, str(r.get("error", ""))])

# ================================================================ tests

## "Gnarf": old model with species, subclass and level but no class and no background; migrated while the rules package
## is missing; later the package is installed and the names are picked through the rules (free mode, then helper on).
func test_without_rules_then_picked() -> void:
	var id := legacy("Gnarf", "Dwarf", "", "Champion", "", 5)
	var s := reopen(id)
	check(s.rs == null and not s.strict(), "Gnarf: free sheet without the rules package")
	eq(name_overrides(s).get("class_text", "none"), "none", "Gnarf: no empty class pin")
	eq(name_overrides(s).get("background_text", "none"), "none", "Gnarf: no empty background pin")
	eq(name_overrides(s).get("species_text", "none"), "none", "Gnarf: the free species name needs no pin")
	var v := await shown(s)
	check(bool(v["_edit"]), "Gnarf without rules: names editable")
	eq([v["species"], v["class"], v["subclass"], v["background"]], ["Dwarf", "", "Champion", ""], "Gnarf without rules: free texts")
	eq([s.doc.get("species"), s.doc.get("class_name"), s.doc.get("subclass"), s.doc.get("background")], ["Dwarf", "", "Champion", ""],
		"Gnarf: flat names kept")
	# a free text typed in free mode shows and stays
	check(bool(s.set_value("background_text", "Wanderer").get("ok", false)), "own background text")
	eq((await shown(s))["background"], "Wanderer", "own background text shows")
	check(bool(s.set_value("background_text", null).get("ok", false)), "own background text cleared")
	# the rules package arrives; the names are picked through the rules in free mode
	var rs := _install()
	s = reopen(id)
	check(s.rs != null and not s.strict(), "Gnarf: rules there, helper still off")
	for i in 5:
		act_ok(s, "add_level", {"class": "fighter", "hp_how": "avg"})
	act_ok(s, "set_background", {"ref": "soldier", "asi": {"str": 2, "con": 1}})
	act_ok(s, "set_species", {"ref": "dwarf"})
	act_ok(s, "set_subclass", {"class": "fighter", "ref": "champion"})
	v = await shown(s)
	eq([v["species"], v["class"], v["subclass"], v["background"]], ["Dwarf", "Fighter", "Champion", "Soldier"], "Gnarf free mode: picked names")
	eq(s.doc.get("class_name"), "Fighter", "Gnarf: flat class projected")
	eq(s.doc.get("background"), "Soldier", "Gnarf: flat background projected")
	# helper on: read-only names from the rules
	act_ok(s, "set_helper", {"on": true})
	v = await shown(s)
	check(not bool(v["_edit"]), "Gnarf helper on: names read-only")
	eq([v["species"], v["class"], v["subclass"], v["background"]], ["Dwarf", "Fighter", "Champion", "Soldier"], "Gnarf helper on: names")
	eq(Store.i(s.derived.get("level")), 5, "Gnarf: level 5")
	# German UI: the rule set's German names
	I18n.setup("de")
	s = reopen(id)
	v = await shown(s)
	eq([v["species"], v["class"], v["background"]], ["Zwerg", "Kämpfer", "Soldat"], "Gnarf German: German rules names")
	check(not str(v["subclass"]).is_empty(), "Gnarf German: subclass shown")
	I18n.setup("en")
	_clean_rules()
	s.close()


## Sheets of the older migration: empty name pins (and a pin "Dwarf" in a German UI) – repaired on open / by the pick.
func test_old_empty_pins_repaired() -> void:
	var rs := _install()
	var doc := CharBuild.new_doc("Alt", rs.id, rs.id, false)
	for i in 3:
		doc = CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"})["doc"]
	doc = CharBuild.set_background(doc, rs, {"ref": "soldier", "asi": {"str": 2, "con": 1}})["doc"]
	for k: String in ["class_text", "background_text", "subclass_text"]:
		SheetDoc.set_override(doc, k, "", null, "manual", "pin")
	SheetDoc.set_override(doc, "species_text", "Dwarf", "Dwarf", "manual", "pin")
	(doc["sheet"] as Dictionary)["species"]["name"] = "Dwarf"
	Campaigns.save_character(doc)
	var id := str(doc["id"])
	I18n.setup("de")
	var s := reopen(id)
	eq(name_overrides(s), {"species_text": "Dwarf"}, "old sheet: empty name pins dropped on open")
	var v := await shown(s)
	eq([v["class"], v["background"]], ["Kämpfer", "Soldat"], "old sheet: names show again")
	eq(v["species"], "Dwarf", "old sheet: an own species text stays until a species is picked")
	act_ok(s, "set_species", {"ref": "dwarf"})
	eq(name_overrides(s), {}, "picking the species through the rules replaces the own text")
	eq((await shown(s))["species"], "Zwerg", "picked species in German")
	check(s.undo(), "undo the pick")
	eq(name_overrides(s), {"species_text": "Dwarf"}, "undo brings the own text back")
	# a level in the same class keeps an own wording ("Kämpferin"); a second class replaces it
	check(bool(s.set_value("class_text", "Kämpferin").get("ok", false)), "own class wording")
	act_ok(s, "add_level", {"class": "fighter", "hp_how": "avg"})
	eq((await shown(s))["class"], "Kämpferin", "a level in the same class keeps the own wording")
	act_ok(s, "add_level", {"class": "wizard", "hp_how": "avg"})
	var cls := str((await shown(s))["class"])
	check(cls.contains("Kämpfer 4") and cls.contains("1"), "a second class shows both with levels (%s)" % cls)
	# multiclass: a level in a class the character already has keeps an own wording too (the levels are no pick)
	check(bool(s.set_value("class_text", "Kämpferin / Magierin").get("ok", false)), "own multiclass wording")
	act_ok(s, "add_level", {"class": "fighter", "hp_how": "avg"})
	eq((await shown(s))["class"], "Kämpferin / Magierin", "multiclass: a fighter level keeps the own wording")
	act_ok(s, "remove_last_level", {})
	eq((await shown(s))["class"], "Kämpferin / Magierin", "multiclass: removing a fighter level keeps it")
	act_ok(s, "remove_last_level", {})
	eq((await shown(s))["class"], "Kämpfer", "removing the only wizard level changes the classes: the own wording goes")
	act_ok(s, "add_level", {"class": "wizard", "hp_how": "avg"})
	var before := {"classes": [{"slug": "fighter", "name": "Fighter", "level": 3}, {"slug": "wizard", "name": "Wizard", "level": 2}],
		"class_text": "Fighter 3 / Wizard 2"}
	var after := {"classes": [{"slug": "fighter", "name": "Fighter", "level": 4}, {"slug": "wizard", "name": "Wizard", "level": 2}],
		"class_text": "Fighter 4 / Wizard 2"}
	var pinned := {"sheet": {"overrides": {"class_text": {"value": "Kämpferin / Magierin"}}}}
	eq(SheetSession.drop_picked_names(pinned, before, after), [] as Array[String], "drop_picked_names: levels alone drop nothing")
	var third := after.duplicate(true)
	(third["classes"] as Array).append({"slug": "rogue", "name": "Rogue", "level": 1})
	third["class_text"] = "Fighter 4 / Wizard 2 / Rogue 1"
	eq(SheetSession.drop_picked_names(pinned, after, third), ["class_text"] as Array[String], "drop_picked_names: a new class drops it")
	# a foreign writer empties a name: the sheet's name comes back
	s.doc["background"] = ""
	s.sync("character", id)
	eq(str(s.doc.get("background")), "Soldat", "an emptied flat name is filled from the sheet again")
	eq(name_overrides(s).get("background_text", "none"), "none", "no empty background pin from a foreign edit")
	I18n.setup("en")
	s.close()
	_clean_rules()


## Old-model texts in German, migrated without and with the rules package, remapped later.
func test_legacy_texts_with_rules() -> void:
	var id := legacy("Brom", "Zwerg", "Kämpfer", "Champion", "Soldat", 5)
	var s := reopen(id)
	var v := await shown(s)
	eq([v["species"], v["class"], v["subclass"], v["background"]], ["Zwerg", "Kämpfer", "Champion", "Soldat"], "Brom without rules")
	# a template without the subclass field (the free template) still shows the subclass the character has
	var fw := SheetWidgets.make("identity", {"w": "identity", "fields": ["name", "species", "class", "background"]}, s, "edit")
	host.add_child(fw)
	await frames(1)
	eq(read_identity(fw)["subclass"], "Champion", "identity without a subclass field: the subclass is shown anyway")
	fw.queue_free()
	var rs := _install()
	s = reopen(id)
	v = await shown(s)
	eq([v["species"], v["class"], v["subclass"], v["background"]], ["Zwerg", "Kämpfer", "Champion", "Soldat"], "Brom, rules installed later")
	var rep := SheetMigrate.remap(s.doc, rs)
	check(bool(rep.get("ok", false)), "Brom remap")
	Campaigns.save_character(s.doc)
	I18n.setup("de")
	s = reopen(id)
	check(s.helper_on(), "Brom remapped: helper on")
	v = await shown(s)
	eq([v["species"], v["class"], v["background"]], ["Zwerg", "Kämpfer", "Soldat"], "Brom remapped (German)")
	check(not str(v["subclass"]).is_empty(), "Brom remapped: subclass shown")
	# migrated with the rules package installed, German and English UI
	var id2 := legacy("Hilda", "Zwerg", "Kämpfer", "", "Soldat", 3)
	s = reopen(id2)
	check(s.helper_on(), "Hilda: helper on")
	v = await shown(s)
	eq([v["species"], v["class"], v["background"]], ["Zwerg", "Kämpfer", "Soldat"], "Hilda migrated with rules (German)")
	I18n.setup("en")
	s = reopen(id2)
	v = await shown(s)
	for f: String in ["species", "class", "background"]:
		check(not str(v[f]).is_empty(), "Hilda (English UI): %s shown (%s)" % [f, v[f]])
	var id3 := legacy("Gnarf2", "Dwarf", "Fighter", "", "Soldier", 2)
	I18n.setup("de")
	s = reopen(id3)
	v = await shown(s)
	eq([v["species"], v["class"], v["background"]], ["Zwerg", "Kämpfer", "Soldat"], "English old texts, German UI: German rules names")
	I18n.setup("en")
	s.close()
	_clean_rules()


func test_wizard_character() -> void:
	var rs := _install()
	var doc := CharBuild.new_doc("Neu", rs.id, rs.id, true)
	doc = CharBuild.set_species(doc, rs, {"ref": "dwarf"})["doc"]
	doc = CharBuild.set_background(doc, rs, {"ref": "soldier", "asi": {"str": 2, "con": 1}})["doc"]
	for i in 3:
		doc = CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"})["doc"]
	doc = CharBuild.set_subclass(doc, rs, {"class": "fighter", "ref": "champion"})["doc"]
	Campaigns.save_character(doc)
	var id := str(doc["id"])
	for lang: String in ["en", "de"]:
		I18n.setup(lang)
		var s := reopen(id)
		var v := await shown(s)
		var want: Array = ["Dwarf", "Fighter", "Soldier"] if lang == "en" else ["Zwerg", "Kämpfer", "Soldat"]
		eq([v["species"], v["class"], v["background"]], want, "wizard character [%s]" % lang)
		check(not str(v["subclass"]).is_empty(), "wizard character [%s]: subclass" % lang)
	I18n.setup("en")
	_clean_rules()


## Every view and the snapshot / print show the names – for a sheet with rules and for a free sheet.
func test_views_snapshot_print() -> void:
	var free_id := legacy("Freia", "Elfe", "Hexenjägerin", "Nachtpfad", "Wanderin", 4)
	var rs := _install()
	var doc := CharBuild.new_doc("Tamsin", rs.id, rs.id, true)
	doc = CharBuild.set_species(doc, rs, {"ref": "dwarf"})["doc"]
	doc = CharBuild.set_background(doc, rs, {"ref": "soldier", "asi": {"str": 2, "con": 1}})["doc"]
	for i in 3:
		doc = CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"})["doc"]
	doc = CharBuild.set_subclass(doc, rs, {"class": "fighter", "ref": "champion"})["doc"]
	Campaigns.save_character(doc)
	var rules_id := str(doc["id"])
	var cases := {rules_id: ["Dwarf", "Fighter", "Champion", "Soldier"], free_id: ["Elfe", "Hexenjägerin", "Nachtpfad", "Wanderin"]}
	for id: String in cases:
		var want: Array = cases[id]
		var s := reopen(id)
		for vk: Array in [["tabs", "edit"], ["paper", "edit"], ["table", "play"], ["sidebar", "play"]]:
			var view := SheetViews.make(str(vk[0]), s, str(vk[1]))
			var box := Control.new()
			box.size = Vector2(1280, 900)
			get_tree().root.add_child(box)
			box.add_child(view)
			view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			await frames(3)
			var ids := view.find_children("*", "SheetWidget", true, false).filter(func(n: Node) -> bool:
				return not n.find_children("Field_species", "", true, false).is_empty())
			# the table view has no identity section: the sheet window's title carries the names (below)
			check(not ids.is_empty() or vk[0] == "table", "%s %s: an identity widget" % [want[0], vk[0]])
			for w: Node in ids:
				var v := read_identity(w)
				eq([v["species"], v["class"], v["subclass"], v["background"]], want, "%s view %s" % [want[0], vk[0]])
			box.queue_free()
			await frames(1)
		var win := SheetWindow.open(host, id, "play")
		await frames(3)
		check(win != null and win.view is SheetViewTable, "%s: the sheet window shows the table" % want[0])
		if win != null:
			for t: Variant in want:
				check(win.title.contains(str(t)), "window title has %s (%s)" % [t, win.title])
		SheetWindow.close_all()
		await frames(1)
		var snap := SheetSnapshot.build(id, "paper")
		var line := str(snap.get("line", ""))
		for t: Variant in want:
			check(line.contains(str(t)), "snapshot line has %s (%s)" % [t, line])
		check(line.contains(str(want[1]) + " "), "snapshot line has the class with its level (%s)" % line)
		var html := SheetPrint.html(snap)
		for t: Variant in want:
			check(html.contains(SheetPrint.esc(str(t))), "print has %s" % t)
		s.close()
	_clean_rules()


## Captions of the combat tiles, identity fields and ability names: never cut inside a word, at most two lines in a tile.
func test_captions() -> void:
	var rs := _install()
	var doc := CharBuild.new_doc("Wortlang", rs.id, rs.id, true)
	doc = CharBuild.set_species(doc, rs, {"ref": "dwarf"})["doc"]
	doc = CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"})["doc"]
	Campaigns.save_character(doc)
	var id := str(doc["id"])
	for lang: String in ["en", "de"]:
		I18n.setup(lang)
		var s := reopen(id)
		for helper: bool in [true, false]:
			if s.helper_on() != helper:
				act_ok(s, "set_helper", {"on": helper, "manual": "drop"})
			for width: int in [320, 600, 1000]:
				var box := VBoxContainer.new()
				box.size = Vector2(width, 900)
				get_tree().root.add_child(box)
				var widgets: Array[SheetWidget] = []
				for spec: Array in [["combat_strip", {"show": ["ac", "shield", "init", "speed", "size", "passive", "pb", "inspiration"]}],
						["identity", {}], ["ability_block", {"layout": "row"}], ["hp", {}]]:
					var node: Dictionary = (spec[1] as Dictionary).duplicate()
					node["w"] = spec[0]
					var w := SheetWidgets.make(str(spec[0]), node, s, "edit")
					box.add_child(w)
					widgets.append(w)
				await frames(3)
				var tag := "[%s, helper %s, %d px]" % [lang, "on" if helper else "off", width]
				var caps := box.find_children("Caption", "Label", true, false)
				check(caps.size() >= 8, "%s captions found (%d)" % [tag, caps.size()])
				for c: Node in caps:
					var l := c as Label
					if not l.is_visible_in_tree() or l.text.is_empty():
						continue
					check(l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING, "%s '%s' is not trimmed" % [tag, l.text])
					check(l.size.x + 0.5 >= H.word_width(l), "%s '%s' fits its longest word (%.0f < %.0f)" % [tag, l.text, l.size.x, H.word_width(l)])
					check(l.get_global_rect().end.x <= width + 0.5, "%s '%s' inside the width" % [tag, l.text])
				var strip := widgets[0]
				for t: Node in strip.find_children("Tile_*", "", true, false):
					var tc := t.find_children("Caption", "Label", true, false)
					if not tc.is_empty():
						check((tc[0] as Label).get_line_count() <= 2, "%s tile '%s' at most two lines" % [tag, (tc[0] as Label).text])
					check((t as Control).get_global_rect().end.x <= width + 0.5, "%s %s inside the width" % [tag, t.name])
				box.queue_free()
				await frames(1)
		s.close()
	# the German combat captions that were cut before
	I18n.setup("de")
	var s2 := reopen(id)
	var strip2 := SheetWidgets.make("combat_strip", {"w": "combat_strip"}, s2, "edit")
	host.add_child(strip2)
	await frames(2)
	var texts: Array = strip2.find_children("Caption", "Label", true, false).map(func(n: Node) -> String: return (n as Label).text)
	for want: String in ["Rüstungsklasse", "Bewegungsrate", "Übungsbonus"]:
		check(want in texts, "German tile caption '%s' (%s)" % [want, texts])
	strip2.queue_free()
	s2.close()
	I18n.setup("en")
	_clean_rules()
