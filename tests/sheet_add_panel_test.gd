extends Node
## Tests for the compendium add panel (sheets/gear/sheet_add_panel.gd, P10, design 5.5) with the REAL 5E 2024 rules package:
## spell rows come from the rules package even without any compendium source; strict filtering through CharValidate (a
## level-1 wizard sees Fireball only at caster level 5, Healing Word is hidden and – with "Show all" – listed with the badge
## "not on your list" and a disabled add button; with the helper off it can be added); a paladin with a full list gets
## "Swap only after a long rest"; feats with prerequisites; variant magic items ask for +N and the base item; items and
## weapons; the picker API of the assistants (session and draft, limit); with the German compendium package and a homebrew
## package installed: German names and badges, no duplicate rows, a compendium-only spell added as a free row.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_add_panel_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG_DE := "res://official-packages/compendium-de-srd521-source.json"
const HB := "hb-test"

var failures := 0
var rs: RuleSet


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	I18n.setup("en")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	rs = RuleSets.get_set("dnd5e-2024")
	if rs == null:
		failures += 1
		print("TEST FAIL: no rule set")
		return
	for src: Dictionary in Compendium.sources():       # start without any compendium source (also after another test)
		Compendium.remove_source(str(src.get("id", "")))
	RulesRefs.reindex()
	check(Compendium.search("", ["spell"], 5).is_empty(), "no compendium source installed yet")
	test_rules_only_rows()
	test_strict_spells()
	test_helper_off()
	test_paladin_full()
	test_feats()
	test_variant_items()
	test_items_and_weapons()
	test_picker()
	var res: Dictionary = await Compendium.install_package(PKG_DE)
	check(bool(res.get("ok", false)), "German compendium package installs: %s" % res.get("error", ""))
	res = await Compendium.install_package(_homebrew())
	check(bool(res.get("ok", false)), "homebrew package installs: %s" % res.get("error", ""))
	I18n.setup("de")
	test_german_and_compendium_rows()
	I18n.setup("en")
	print("sheet_add_panel_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- builders

func _ok(r: Dictionary) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: build step refused: " + str(r.get("error", "")))
	return r["doc"]


func build(char_name: String, cls: String, level: int, bg: String, asi: Dictionary, base: Dictionary, save := true) -> Dictionary:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_species(doc, rs, {"ref": "dwarf"}))
	doc = _ok(CharBuild.set_background(doc, rs, {"ref": bg, "asi": asi}))
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": base}))
	for i in level:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": cls, "hp_how": "avg"}))
	if save:
		Campaigns.save_character(doc)
	return doc


func wizard(char_name: String, level: int) -> SheetSession:
	var d := build(char_name, "wizard", level, "criminal", {"int": 2, "con": 1}, {"str": 8, "dex": 13, "con": 14, "int": 15, "wis": 12, "cha": 10})
	return SheetSession.open(str(d["id"]))


func fighter(char_name: String, level: int) -> SheetSession:
	var d := build(char_name, "fighter", level, "soldier", {"str": 2, "con": 1}, {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12})
	return SheetSession.open(str(d["id"]))


func spells_of(s: SheetSession) -> Array:
	return SheetDoc.dig(s.doc, ["sheet", "spells"]) if SheetDoc.dig(s.doc, ["sheet", "spells"]) is Array else []


func has_spell(s: SheetSession, ref: String, cls: String) -> bool:
	return spells_of(s).any(func(x: Variant) -> bool: return str((x as Dictionary).get("ref", "")) == ref and str((x as Dictionary).get("class", "")) == cls)


## A small homebrew compendium package of the same system: one spell the rules package does not know, one it knows. English,
## so the German SRD package stays the preferred card of rules keys under a German UI (RulesRefs ranking).
func _homebrew() -> String:
	var path := App.ws("hb-test.json")
	Store.write_json(path, {"format": 1, "kind": "compendium_source",
		"manifest": {"id": HB, "name": "Homebrew Test", "system": "dnd5e-2024", "language": "en"},
		"entries": [
			{"id": HB + ":spell:glitzerfunke", "type": "spell", "name": "Glitzerfunke", "summary": "Zaubertrick · Hervorrufung", "num": 0,
				"tags": ["level:0", "class:wizard"], "data": {"level": 0, "school": "Evocation"}, "body_md": "Ein Funke [b]glitzert[/b]."},
			{"id": HB + ":spell:fireball", "type": "spell", "name": "Feuerball (Hausregel)", "name_en": "Fireball", "num": 3,
				"data": {"level": 3}, "body_md": "Anders."}]})
	return path

# ---------------------------------------------------------------- tests

func test_rules_only_rows() -> void:
	var s := wizard("Ilse", 1)
	var p := SheetAddPanel.make(s, "spell")
	add_child(p)
	check(p.rows.size() > 10, "spell rows from the rules package without any compendium source (%d)" % p.rows.size())
	var fb := p.find_row("fire-bolt")
	check(not fb.is_empty() and str(fb["cmp_id"]) == "" and bool(fb["rules"]), "Fire Bolt row: rules data, no card")
	eq(str(fb.get("name", "")), "Fire Bolt", "name from the rules data")
	check(p.strict() and p.class_filter == "wizard", "strict, class preselected")
	var r := p.add_row(fb)
	check(bool(r.get("ok", false)), "add Fire Bolt: %s" % r.get("error", ""))
	check(has_spell(s, "fire-bolt", "wizard"), "Fire Bolt on the sheet (class wizard)")
	var again := p.find_row("fire-bolt")
	check(again.is_empty(), "an added spell is hidden (already on the sheet)")
	p.queue_free()


func test_strict_spells() -> void:
	var s := wizard("Hedda", 1)
	var p := SheetAddPanel.make(s, "spell")
	add_child(p)
	check(p.find_row("fireball").is_empty(), "level-1 wizard: Fireball hidden")
	check(p.find_row("healing-word").is_empty(), "Healing Word hidden (not a wizard spell)")
	check(not p.find_row("magic-missile").is_empty(), "Magic Missile shown")
	check(p.hidden_count > 0, "rows hidden by the rules helper")
	p.show_all = true
	p.refresh_rows()
	var fb := p.find_row("fireball")
	check(not fb.is_empty() and str(fb["badge"]) == "Level too high", "Show all: Fireball with 'Level too high' (%s)" % fb.get("badge", ""))
	var hw := p.find_row("healing-word")
	check(not hw.is_empty() and str(hw["badge"]) == "Not on your list", "Show all: Healing Word 'Not on your list' (%s)" % hw.get("badge", ""))
	var b := p.add_button("healing-word")
	check(b != null and b.disabled, "add button disabled")
	check(b != null and b.tooltip_text == "Turn the rules helper off to deviate from this.", "tooltip names the rules helper")
	var r := p.add_row(hw)
	check(not bool(r["ok"]) and not has_spell(s, "healing-word", "wizard"), "add refused while strict")
	p.queue_free()
	var s5 := wizard("Kunigunde", 5)
	var p5 := SheetAddPanel.make(s5, "spell")
	add_child(p5)
	var fb5 := p5.find_row("fireball")
	check(not fb5.is_empty() and bool(fb5["ok"]), "level-5 wizard: Fireball offered")
	r = p5.add_row(fb5)
	check(bool(r["ok"]) and has_spell(s5, "fireball", "wizard"), "Fireball added for the level-5 wizard")
	# filters: level and ritual
	p5.level_filter = 3
	p5.refresh_rows()
	check(not p5.rows.is_empty() and p5.rows.all(func(x: Dictionary) -> bool: return int(x["level"]) == 3 or not bool(x["rules"])), "level filter")
	p5.level_filter = -1
	p5.ritual_only = true
	p5.refresh_rows()
	check(not p5.rows.is_empty() and p5.rows.all(func(x: Dictionary) -> bool: return bool(x.get("ritual", false)) or not bool(x["rules"])), "ritual filter")
	p5.queue_free()


func test_helper_off() -> void:
	var s := wizard("Walburga", 1)
	check(bool(s.act("set_helper", {"on": false})["ok"]), "helper off")
	var p := SheetAddPanel.make(s, "spell")
	add_child(p)
	check(not p.strict(), "free mode")
	var hw := p.find_row("healing-word")
	check(not hw.is_empty(), "free mode: Healing Word listed without 'Show all'")
	check(str(hw.get("badge", "")) == "Not on your list", "the reason stays as information")
	var b := p.add_button("healing-word")
	check(b != null and not b.disabled, "free mode: add enabled")
	var r := p.add_row(hw)
	check(bool(r["ok"]) and has_spell(s, "healing-word", "wizard"), "free mode: Healing Word added")
	check(not p.find_row("fireball").is_empty(), "free mode: Fireball listed")
	p.queue_free()


func test_paladin_full() -> void:
	var d := build("Aldo", "paladin", 1, "soldier", {"str": 2, "con": 1}, {"str": 15, "dex": 10, "con": 13, "int": 8, "wis": 12, "cha": 14})
	var s := SheetSession.open(str(d["id"]))
	s.act("add_spell", {"ref": "bless", "class": "paladin", "state": "prepared"})
	s.act("add_spell", {"ref": "cure-wounds", "class": "paladin", "state": "prepared"})
	var p := SheetAddPanel.make(s, "spell")
	add_child(p)
	check(p.find_row("divine-favor").is_empty(), "full paladin list: Divine Favor hidden")
	p.show_all = true
	p.refresh_rows()
	var df := p.find_row("divine-favor")
	check(str(df.get("badge", "")) == "Swap only after a long rest", "badge 'Swap only after a long rest' (%s)" % df.get("badge", ""))
	var b := p.add_button("divine-favor")
	check(b != null and b.disabled, "add disabled")
	p.queue_free()


func test_feats() -> void:
	var s := fighter("Gerlinde", 1)
	var p := SheetAddPanel.make(s, "feat")
	add_child(p)
	check(p.find_row("grappler").is_empty(), "level 1: Grappler (level 4) hidden")
	check(p.find_row("ability-score-improvement").is_empty(), "the ASI option is not a feat row")
	check(p.find_row("savage-attacker").is_empty(), "a taken feat is hidden")
	p.show_all = true
	p.refresh_rows()
	var g := p.find_row("grappler")
	check(str(g.get("badge", "")).begins_with("Prerequisite missing:") and str(g.get("badge", "")).contains("Level 4"), "Grappler badge (%s)" % g.get("badge", ""))
	var al := p.find_row("alert")
	check(not al.is_empty() and bool(al["ok"]), "Alert allowed")
	var r := p.add_row(al)
	check(bool(r["ok"]), "add Alert: %s" % r.get("error", ""))
	var feats: Array = SheetDoc.dig(s.doc, ["sheet", "feats"])
	check(feats.any(func(f: Variant) -> bool: return str((f as Dictionary).get("ref", "")) == "alert" and str((f as Dictionary).get("from", "")) == "manual"), "Alert on the sheet as a manual feat")
	p.category = "fighting_style"
	p.refresh_rows()
	check(not p.rows.is_empty() and p.rows.all(func(x: Dictionary) -> bool: return str(x["cat"]) == "fighting_style"), "category filter")
	p.queue_free()


func test_variant_items() -> void:
	var s := fighter("Bertolt", 1)
	var p := SheetAddPanel.make(s, "magic_item")
	add_child(p)
	check(p.find_row("longsword-2").is_empty(), "variant rows are chosen through their parent")
	var w := p.find_row("weapon-1-2-or-3")
	check(not w.is_empty() and (w["choice"] as Dictionary).has("plus") and str(w["choice"].get("base_table", "")) == "weapon", "Weapon +N asks for +N and the weapon")
	var n := (SheetDoc.dig(s.doc, ["sheet", "items"]) as Array).size()
	var r := p.add_row(w)
	check(bool(r.get("needs_choice", false)) and not bool(r["ok"]), "first click asks for the variant")
	eq((SheetDoc.dig(s.doc, ["sheet", "items"]) as Array).size(), n, "nothing added yet")
	var box := p.variant_box()
	check(box.visible, "variant box shown")
	var plus := box.find_child("Plus", true, false) as OptionButton
	check(plus != null and plus.item_count == 3 and plus.get_item_text(1) == "+2", "+N choice +1 / +2 / +3")
	var base := box.find_child("Base", true, false) as OptionButton
	check(base != null and base.item_count >= 30, "base weapon choice")
	r = p.add_row(w, {"plus": 4, "base": "longsword"})
	check(not bool(r["ok"]), "+4 is not offered")
	r = p.add_row(w, {"plus": 2, "base": "longsword"})
	check(bool(r["ok"]), "add Longsword +2: %s" % r.get("error", ""))
	var it: Dictionary = (SheetDoc.dig(s.doc, ["sheet", "items"]) as Array).back()
	eq(str(it.get("ref", "")), "magic_item:weapon-1-2-or-3", "magic item ref")
	eq(int(it.get("plus", 0)), 2, "plus 2")
	eq(str(it.get("base", "")), "item:longsword", "base longsword")
	check(not box.visible, "variant box closed after adding")
	# an item with named variants (no +N)
	var belt := p.find_row("belt-of-giant-strength")
	check(belt["choice"].has("variants"), "Belt of Giant Strength offers its variants")
	r = p.add_row(belt, {"variant": "belt-of-giant-strength-hill"})
	check(bool(r["ok"]) and str((SheetDoc.dig(s.doc, ["sheet", "items"]) as Array).back().get("ref", "")) == "magic_item:belt-of-giant-strength-hill", "variant added")
	# attunement filter
	p.attune_only = true
	p.refresh_rows()
	check(not p.rows.is_empty() and p.rows.all(func(x: Dictionary) -> bool: return bool(x["attune"]) or not bool(x["rules"])), "'needs attunement' filter")
	var ring := p.find_row("ring-of-protection")
	check(not ring.is_empty() and (ring["choice"] as Dictionary).is_empty(), "Ring of Protection: nothing to choose")
	r = p.add_row(ring)
	check(bool(r["ok"]), "ring added")
	p.queue_free()


func test_items_and_weapons() -> void:
	var s := fighter("Odo", 1)
	var p := SheetAddPanel.make(s, "item")
	add_child(p)
	var rope := p.find_row("rope")
	check(not rope.is_empty() and str(rope["ref"]) == "item:rope", "gear row Rope")
	check(p.find_row("longsword").is_empty(), "weapons are on their own tab")
	p.set_kind("weapon")
	var ls := p.find_row("longsword")
	check(not ls.is_empty() and str(ls["sub"]).contains("1d8"), "weapon row Longsword with its damage (%s)" % ls.get("sub", ""))
	check(not p.find_row("chain-mail").is_empty(), "armor on the weapons & armor tab")
	var r := p.add_row(ls)
	check(bool(r["ok"]), "add longsword")
	var it: Dictionary = (SheetDoc.dig(s.doc, ["sheet", "items"]) as Array).back()
	eq(str(it.get("ref", "")), "item:longsword", "item ref")
	p.category = "heavy"
	p.refresh_rows()
	check(not p.rows.is_empty() and p.rows.all(func(x: Dictionary) -> bool: return str(x["cat"]) == "heavy"), "armor category filter")
	p.queue_free()


func test_picker() -> void:
	var s := wizard("Picker", 1)
	var got: Array = []
	var before := spells_of(s).size()
	var p := SheetAddPanel.picker(s, "spell", {"class": "wizard", "max_level": 1, "limit": 1,
		"on_pick": func(pick: Dictionary) -> Dictionary:
			got.append(pick)
			return {"ok": true}})
	add_child(p)
	check(p.picker_mode() and not p.find_row("magic-missile").is_empty(), "picker lists wizard spells")
	check(p.find_row("fireball").is_empty(), "max_level 1: no Fireball")
	var r := p.add_row(p.find_row("magic-missile"))
	check(bool(r["ok"]) and got.size() == 1, "on_pick called")
	eq(str((got[0] as Dictionary).get("ref", "")), "magic-missile", "pick ref")
	eq(str((got[0] as Dictionary).get("action", "")), "add_spell", "pick action")
	eq(spells_of(s).size(), before, "the picker does not touch the sheet")
	check(p.limit_reached(), "limit 1 reached")
	var b := p.add_button("shield")
	check(b != null and b.disabled, "further picks disabled")
	p.queue_free()
	# draft (assistant) without a session: feat prerequisites at the given level
	var d := build("Draft", "fighter", 4, "soldier", {"str": 2, "con": 1}, {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}, false)
	var picked_feats: Array = []
	var p2 := SheetAddPanel.picker({"doc": d, "rs": rs}, "feat", {"at_level": 4, "on_pick": func(pick: Dictionary) -> void: picked_feats.append(pick)})
	add_child(p2)
	check(p2.strict(), "draft with the helper on is strict")
	var g := p2.find_row("grappler")
	check(not g.is_empty() and bool(g["ok"]), "draft level 4, STR 17: Grappler allowed")
	r = p2.add_row(g)
	check(bool(r["ok"]) and picked_feats.size() == 1, "draft pick")
	p2.queue_free()


func test_german_and_compendium_rows() -> void:
	var s := wizard("Gisela", 5)
	var p := SheetAddPanel.make(s, "spell")
	add_child(p)
	var fb := p.find_row("fireball")
	eq(str(fb.get("name", "")), "Feuerball", "German name from the compendium")
	check(str(fb.get("cmp_id", "")).begins_with("srd521-de:"), "row links to the German card")
	var t := (p.find_child("Rows", true, false) as Node)
	var names := t.find_children("Name", "RichTextLabel", true, false)
	check(names.any(func(n: Node) -> bool: return (n as RichTextLabel).text.contains("dmc:cmp/srd521-de%3Aspell%3Afireball") or (n as RichTextLabel).text.contains("dmc:cmp/srd521-de:spell:fireball")),
		"row name is a link to the info card")
	eq(p.rows.filter(func(x: Dictionary) -> bool: return str(x["slug"]) == "fireball").size(), 1, "Fireball once (compendium rows of rules spells are merged)")
	check(p.rows.filter(func(x: Dictionary) -> bool: return str(x["name"]) == "Feuerball (Hausregel)").is_empty(), "a homebrew entry of a rules spell is not a second row")
	p.show_all = true
	p.refresh_rows()
	var hw := p.find_row("healing-word")
	eq(str(hw.get("badge", "")), "nicht auf deiner Liste", "German badge")
	eq(str(hw.get("name", "")), "Heilendes Wort", "German name of Healing Word")
	var b := p.add_button("healing-word")
	check(b != null and b.disabled and b.tooltip_text == "Schalte die Regelhilfe aus, um davon abzuweichen.", "German tooltip")
	p.show_all = false
	p.query = "glitzer"
	p.refresh_rows()
	var gl := p.find_row("Glitzerfunke")
	check(not gl.is_empty() and not bool(gl["rules"]) and str(gl["badge"]) == "keine Regeldaten", "compendium-only row with 'keine Regeldaten'")
	var r := p.add_row(gl)
	check(bool(r["ok"]), "add the compendium-only spell: %s" % r.get("error", ""))
	var free := spells_of(s).filter(func(x: Variant) -> bool: return str((x as Dictionary).get("name", "")) == "Glitzerfunke")
	check(free.size() == 1 and str((free[0] as Dictionary).get("ref", "x")) == "" and str((free[0] as Dictionary).get("src", "")) == "manual", "added as a free row (no ref)")
	# its row in the spell list widget: name escaped, badge
	var w := SheetWidgets.make("spell_list", {"w": "spell_list"}, s, "edit")
	var txt := PackedStringArray()
	for n: Node in w.find_children("*", "", true, false):
		if n is Label:
			txt.append((n as Label).text)
		elif n is RichTextLabel:
			txt.append((n as RichTextLabel).text)
	check("\n".join(txt).contains("Glitzerfunke") and "\n".join(txt).contains("keine Regeldaten"), "the free spell shows in the spell list with 'keine Regeldaten'")
	# removing the free spell (CharBuild finds spells by ref + class)
	var res: Dictionary = (w as Object).call("remove", "", "wizard", "Glitzerfunke")
	check(bool(res["ok"]) and spells_of(s).filter(func(x: Variant) -> bool: return str((x as Dictionary).get("name", "")) == "Glitzerfunke").is_empty(), "free spell removed")
	w.free()
	# without a rule set: compendium rows only, free
	var keep := s.rs
	s.rs = null
	var p2 := SheetAddPanel.make(s, "spell")
	add_child(p2)
	check(not p2.strict(), "no rule set: free")
	check(not p2.rows.is_empty() and p2.rows.all(func(x: Dictionary) -> bool: return not bool(x["rules"]) and str(x["badge"]) == ""), "no rule set: compendium rows only, no badge")
	s.rs = keep
	p2.queue_free()
	p.queue_free()
