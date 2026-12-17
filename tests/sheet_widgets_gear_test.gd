extends Node
## Tests for the gear, magic and feature widgets of sheets/gear (P10, design 4.4 / 5.2 / 1.3 / 2.8 (6) / 3.3) with the REAL
## 5E 2024 rules package installed into the scratch workspace (and, for the texts, the German SRD 5.2.1 compendium package):
## the attack table (equipped weapons, a +2 longsword, the mastery column only with the template option weapon_mastery),
## spell slot pips (use / regain through session.act), the spell list (grouped by level, C/R/M flags), the prepare toggle
## refused beyond prepared_max (helper on), a paladin's replacement refused without its long-rest budget (badge), equip /
## attune (Ring of Protection adds to AC only while attuned, a fourth attunement is refused), feature texts with term links
## and escaped user text, and that no widget overlaps its siblings at widths 320 / 600 / 1000.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_widgets_gear_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG_DE := "res://official-packages/compendium-de-srd521-source.json"
const GEAR := ["attacks", "spellcasting", "spell_slots", "spell_list", "features", "traits", "feats", "equipment", "attunement", "resources", "actions"]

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


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	rs = RuleSets.get_set("dnd5e-2024")
	if rs == null:
		failures += 1
		print("TEST FAIL: no rule set")
		return
	test_factory()
	test_attacks()
	test_slots()
	test_spell_prepare()
	test_paladin_swap()
	test_equipment()
	test_resources_actions()
	var res: Dictionary = await Compendium.install_package(PKG_DE)
	check(bool(res.get("ok", false)), "German compendium package installs: %s" % res.get("error", ""))
	I18n.setup("de")
	test_spell_list_de()
	test_feature_texts()
	await test_overlap()
	I18n.setup("en")
	print("sheet_widgets_gear_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- builders

func _ok(r: Dictionary) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: build step refused: " + str(r.get("error", "")))
	return r["doc"]


## A saved character of one class (dwarf, standard array, background with its ASI), helper on.
func make_char(char_name: String, cls: String, level: int, bg: String, asi: Dictionary, base: Dictionary) -> String:
	var doc := CharBuild.new_doc(char_name, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_species(doc, rs, {"ref": "dwarf"}))
	doc = _ok(CharBuild.set_background(doc, rs, {"ref": bg, "asi": asi}))
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": base}))
	for i in level:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": cls, "hp_how": "avg"}))
	Campaigns.save_character(doc)
	return str(doc["id"])


func fighter(char_name: String, level: int = 1) -> SheetSession:
	return SheetSession.open(make_char(char_name, "fighter", level, "soldier", {"str": 2, "con": 1},
		{"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}))


func wizard(char_name: String, level: int = 1) -> SheetSession:
	return SheetSession.open(make_char(char_name, "wizard", level, "criminal", {"int": 2, "con": 1},
		{"str": 8, "dex": 13, "con": 14, "int": 15, "wis": 12, "cha": 10}))


func paladin(char_name: String, level: int = 1) -> SheetSession:
	return SheetSession.open(make_char(char_name, "paladin", level, "soldier", {"str": 2, "con": 1},
		{"str": 15, "dex": 10, "con": 13, "int": 8, "wis": 12, "cha": 14}))


func widget(w: String, s: SheetSession, place: String = "edit", p: Dictionary = {}) -> SheetWidget:
	var params := p.duplicate()
	params["w"] = w
	var wd := SheetWidgets.make(w, params, s, place)
	check(not wd.has_meta("sheet_missing"), "widget %s is there" % w)
	return wd


func texts(root: Node) -> String:
	var out := PackedStringArray()
	for n: Node in root.find_children("*", "", true, false):
		if n is Label:
			out.append((n as Label).text)
		elif n is RichTextLabel:
			out.append((n as RichTextLabel).text)
		elif n is Button:
			out.append((n as Button).text)
	return "\n".join(out)


func find_named(root: Node, node_name: String) -> Array[Node]:
	return root.find_children(node_name, "", true, false)


func row_of(root: Node, meta: String, value: String) -> Control:
	for n: Node in root.find_children("*", "", true, false):
		if n.has_meta(meta) and str(n.get_meta(meta)) == value:
			return n as Control
	return null

# ---------------------------------------------------------------- tests

func test_factory() -> void:
	SheetWidgets.reset()
	for w: String in GEAR:
		check(SheetWidgets.available(w), "factory finds w_%s" % w)


func test_attacks() -> void:
	var s := fighter("Brom")
	var r := s.act("add_item", {"ref": "magic_item:weapon-1-2-or-3", "plus": 2, "base": "item:longsword", "equipped": true})
	check(bool(r["ok"]), "add a +2 longsword: %s" % r.get("error", ""))
	r = s.act("add_item", {"ref": "item:dagger", "equipped": true})
	check(bool(r["ok"]), "add a dagger")
	s.act("add_item", {"ref": "item:longbow", "equipped": false})
	var w := widget("attacks", s)
	var rows := w.find_children("*", "VBoxContainer", true, false).filter(func(n: Node) -> bool: return n.has_meta("attack"))
	eq(rows.size(), 2, "two equipped weapons (the longbow is not equipped)")
	var sword_uid := ""
	for a: Dictionary in s.derived["attacks"]:
		if str(a.get("ref", "")) == "magic_item:weapon-1-2-or-3":
			sword_uid = str(a["uid"])
			eq(int(a["bonus"]), 7, "+2 longsword: STR 3 + PB 2 + 2")
			eq(str(a["damage"]), "1d8+5", "+2 longsword damage")
	var row := row_of(w, "attack", sword_uid)
	check(row != null, "row of the +2 longsword")
	if row != null:
		var t := texts(row)
		check(t.contains("Longsword +2"), "name shows the base and +N: %s" % t)
		var bonus := row.find_child("Bonus", true, false) as Button
		check(bonus != null and bonus.text == "+7", "bonus button +7")
		check(bonus != null and str(bonus.get_meta("roll_key")) == "attack." + sword_uid, "bonus rolls attack.<uid>")
		var dmg := row.find_child("Damage", true, false) as Button
		check(dmg != null and dmg.text == "1d8+5" and str(dmg.get_meta("roll_key")) == "damage." + sword_uid, "damage button")
		check(t.contains("Mastery: Sap"), "mastery column with the 2024 template: %s" % t)
		var res := s.roll("attack." + sword_uid, {"open": false, "seed": 7})
		check(bool(res.get("ok", false)), "the attack roll parses")
	check((w as Object).call("columns").has("mastery"), "mastery column with options.weapon_mastery")
	# the roll menu: advantage / disadvantage / hidden
	var menu: Array = SheetGearUI.roll_menu(s, "attack." + sword_uid, ["attack"])
	check(menu.size() >= 4, "roll menu entries")
	# a template without weapon mastery (2014) → no mastery column
	var keep := s.template
	s.template = SheetTemplates.get_template("dnd5e-2014")
	if s.template != null:
		var w2 := widget("attacks", s)
		check(not (w2 as Object).call("columns").has("mastery"), "no mastery column without options.weapon_mastery")
		check(not texts(w2).contains("Mastery"), "no mastery text without the option")
		w2.free()
	s.template = keep
	w.free()


func test_slots() -> void:
	var s := wizard("Elmira", 1)
	var w := widget("spell_slots", s)
	var pips: Array = (w as Object).call("pips", "slot_1")
	eq(pips.size(), 2, "level 1 wizard: two level-1 pips")
	(pips[0] as Button).pressed.emit()
	eq(int(SheetDoc.dig(s.doc, ["sheet", "slots_used", "1"])), 1, "click a free pip → one slot used")
	w.refresh()        # views refresh their widgets after every session change
	pips = (w as Object).call("pips", "slot_1")
	(pips[1] as Button).pressed.emit()
	eq(int(SheetDoc.dig(s.doc, ["sheet", "slots_used", "1"])), 2, "second pip → two used")
	var r := s.act("use_slot", {"level": 1, "delta": 1})
	check(not bool(r["ok"]), "no third slot")
	w.refresh()
	pips = (w as Object).call("pips", "slot_1")
	(pips[0] as Button).pressed.emit()
	eq(int(SheetDoc.dig(s.doc, ["sheet", "slots_used", "1"])), 1, "click a used pip → regained")
	check(s.undo(), "undo the pip click")
	eq(int(SheetDoc.dig(s.doc, ["sheet", "slots_used", "1"])), 2, "undo restores")
	w.free()
	# spellcasting stats: INT 17 → DC 13, spell attack +5, counts against the maximums
	s.act("add_spell", {"ref": "fire-bolt", "class": "wizard"})
	var sc := widget("spellcasting", s)
	var t := texts(sc)
	check(t.contains("13") and t.contains("Cantrips 1/3") and t.contains("Prepared 0/4"), "spellcasting stats: %s" % t.replace("\n", " | "))
	var atk := sc.find_child("SpellAttack", true, false) as Button
	check(atk != null and atk.text == "+5" and str(atk.get_meta("roll_key")) == "spell_attack", "spell attack roll button +5")
	sc.free()
	var act := widget("actions", s, "play")
	check(act.find_child("Group_spell", true, false) != null and texts(act).contains("Fire Bolt"), "actions: spell group and the Fire Bolt attack")
	act.free()


func test_spell_prepare() -> void:
	var s := wizard("Morla", 1)
	for ref: String in ["fire-bolt", "light", "mage-hand"]:
		check(bool(s.act("add_spell", {"ref": ref, "class": "wizard"})["ok"]), "cantrip " + ref)
	for ref: String in ["detect-magic", "identify", "shield", "magic-missile"]:
		check(bool(s.act("add_spell", {"ref": ref, "class": "wizard", "state": "prepared"})["ok"]), "prepare " + ref)
	check(bool(s.act("add_spell", {"ref": "sleep", "class": "wizard", "state": "spellbook"})["ok"]), "sleep in the spellbook")
	var w := widget("spell_list", s)
	var t := texts(w)
	check(t.contains("Cantrips") and t.contains("Level 1"), "grouped by level: %s" % t.left(200))
	var groups := w.find_children("*", "Label", true, false).filter(func(n: Node) -> bool: return n.has_meta("group"))
	eq(groups.size(), 2, "two level groups")
	# flags (no compendium yet: C and R from the rules index)
	var dm := row_of(w, "spell", "detect-magic")
	check(dm != null and (dm.find_child("Flags", true, false) as Label).text == "C R", "Detect Magic flags C R")
	# prepare beyond the maximum (4) is refused with the helper on
	var res: Dictionary = (w as Object).call("set_prepared", "sleep", "wizard", true)
	check(not bool(res["ok"]), "fifth prepared spell refused")
	check(str(res.get("error", "")).contains("4"), "refusal names the maximum: %s" % res.get("error", ""))
	eq(str(_spell_state(s, "sleep")), "spellbook", "sleep stays in the spellbook")
	var status := w.find_children("*", "Label", true, false).filter(func(n: Node) -> bool: return n.has_meta("status"))
	check(not status.is_empty() and (status[0] as Label).visible, "the refusal is shown in the widget")
	# the toggle button itself does the same
	var row := row_of(w, "spell", "sleep")
	var tog := row.find_child("Prepared", true, false) as Button if row != null else null
	check(tog != null and not bool(tog.get_meta("prepared")), "sleep row has an unprepared toggle")
	# wizard: replacing is allowed any time (long_rest_any)
	res = (w as Object).call("set_prepared", "shield", "wizard", false)
	check(bool(res["ok"]), "unprepare shield (wizard: any time)")
	res = (w as Object).call("set_prepared", "sleep", "wizard", true)
	check(bool(res["ok"]), "now sleep can be prepared")
	# helper off: no limits
	check(bool(s.act("set_helper", {"on": false})["ok"]), "helper off")
	res = (w as Object).call("set_prepared", "shield", "wizard", true)
	check(bool(res["ok"]), "free mode: a fifth prepared spell is allowed")
	w.free()


func _spell_state(s: SheetSession, ref: String) -> String:
	for sp: Variant in SheetDoc.dig(s.doc, ["sheet", "spells"]):
		if sp is Dictionary and str((sp as Dictionary).get("ref", "")) == ref:
			return str((sp as Dictionary).get("state", ""))
	return ""


func test_paladin_swap() -> void:
	var s := paladin("Aldric", 1)
	check(bool(s.act("add_spell", {"ref": "bless", "class": "paladin", "state": "prepared"})["ok"]), "prepare bless")
	check(bool(s.act("add_spell", {"ref": "cure-wounds", "class": "paladin", "state": "prepared"})["ok"]), "prepare cure wounds")
	var w := widget("spell_list", s)
	var row := row_of(w, "spell", "bless")
	check(row != null and texts(row).contains("Swap only after a long rest"), "badge 'Swap only after a long rest'")
	var res: Dictionary = (w as Object).call("set_prepared", "bless", "paladin", false)
	check(not bool(res["ok"]), "paladin replacement refused without the long-rest budget")
	res = (w as Object).call("remove", "bless", "paladin")
	check(not bool(res["ok"]), "removing is a replacement too")
	eq(_spell_state(s, "bless"), "prepared", "bless still prepared")
	check(bool(s.act("long_rest", {})["ok"]), "long rest")
	w.refresh()
	row = row_of(w, "spell", "bless")
	check(row != null and not texts(row).contains("Swap only after a long rest"), "after a long rest: no badge")
	res = (w as Object).call("set_prepared", "bless", "paladin", false)
	check(bool(res["ok"]), "after a long rest one replacement is allowed: %s" % res.get("error", ""))
	w.free()


func test_equipment() -> void:
	var s := fighter("Tamsin")
	var ac0 := int(s.derived["ac"]["value"])
	var r := s.act("add_item", {"ref": "magic_item:ring-of-protection"})
	var ring := str(r["result"]["uid"])
	var w := widget("equipment", s)
	var res: Dictionary = (w as Object).call("set_equipped", ring, true)
	check(bool(res["ok"]), "equip the ring")
	eq(int(s.derived["ac"]["value"]), ac0, "ring equipped but not attuned: no AC")
	w.refresh()
	var row := row_of(w, "item", ring)
	check(row != null and texts(row).contains("not attuned – no effect"), "hint 'not attuned – no effect'")
	res = (w as Object).call("set_attuned", ring, true)
	check(bool(res["ok"]), "attune the ring")
	eq(int(s.derived["ac"]["value"]), ac0 + 1, "attuned ring: AC +1")
	eq(int(s.doc["ac"]), ac0 + 1, "projection: flat ac +1")
	res = (w as Object).call("set_equipped", ring, false)
	eq(int(s.derived["ac"]["value"]), ac0, "taken off: no AC")
	(w as Object).call("set_equipped", ring, true)
	# three more attunement items: the fourth attunement is refused
	var uids: Array = []
	for ref: String in ["magic_item:cloak-of-protection", "magic_item:amulet-of-health", "magic_item:bracers-of-defense"]:
		var rr := s.act("add_item", {"ref": ref, "equipped": true})
		check(bool(rr["ok"]), "add " + ref)
		uids.append(str(rr["result"]["uid"]))
	check(bool((w as Object).call("set_attuned", uids[0], true)["ok"]), "second attunement")
	check(bool((w as Object).call("set_attuned", uids[1], true)["ok"]), "third attunement")
	res = (w as Object).call("set_attuned", uids[2], true)
	check(not bool(res["ok"]), "fourth attunement refused (strict)")
	check(not bool(GearTestUtil.item(s, str(uids[2])).get("attuned", false)), "the fourth item stays unattuned")
	var att := widget("attunement", s)
	check(texts(att).contains("Attuned 3 / 3"), "attunement widget counts 3 / 3: %s" % texts(att).left(120))
	res = (att as Object).call("set_attuned", uids[2], true)
	check(not bool(res["ok"]), "the attunement widget is refused too")
	# a free item by name; user text escaped
	res = (w as Object).call("add_by_name", "[i]Seil[/i] mit Haken")
	check(bool(res["ok"]), "free item by name")
	w.refresh()
	var free_row: Control = null
	for it: Variant in SheetDoc.dig(s.doc, ["sheet", "items"]):
		if str((it as Dictionary).get("name", "")).begins_with("[i]"):
			free_row = row_of(w, "item", str((it as Dictionary)["uid"]))
	check(free_row != null, "free item row")
	if free_row != null:
		var nm := free_row.find_child("Name", true, false) as RichTextLabel
		check(nm != null and nm.text.contains("[lb]i]Seil"), "free item name escaped: %s" % (nm.text if nm != null else ""))
	res = (w as Object).call("add_by_name", "Chain Mail")
	w.refresh()
	check(bool(res["ok"]) and texts(w).contains("Chain Mail"), "add by name finds the rules item")
	var cm := ""
	for it: Variant in SheetDoc.dig(s.doc, ["sheet", "items"]):
		if str((it as Dictionary).get("ref", "")) == "item:chain-mail":
			cm = str((it as Dictionary)["uid"])
	check(not cm.is_empty(), "Chain Mail is the rules item item:chain-mail")
	w.free()
	att.free()


func test_resources_actions() -> void:
	var s := fighter("Rurik", 2)
	var w := widget("resources", s)
	var row := row_of(w, "resource", "second-wind")
	check(row != null, "Second Wind resource row")
	if row != null:
		var pips := row.find_children("*", "Button", true, false).filter(func(n: Node) -> bool: return n.has_meta("pip"))
		eq(pips.size(), 2, "two uses of Second Wind at level 2")
		(pips[0] as Button).pressed.emit()
		eq(int(SheetDoc.dig(s.doc, ["sheet", "resources", "second-wind", "used"])), 1, "pip uses Second Wind")
		w.refresh()
		eq(row_of(w, "resource", "second-wind").find_children("*", "Button", true, false).filter(func(n: Node) -> bool: return n.has_meta("pip")).size(), 2, "refresh keeps two pips")
	var a := widget("actions", s, "play", {"kinds": ["check", "save", "feature"]})
	var save := a.find_child("save_str", true, false) as Button
	check(save != null and str(save.get_meta("roll_key")) == "save.str", "save button rolls save.str")
	check(a.find_child("Use_second-wind", true, false) != null, "feature use button")
	check(a.find_child("Group_attack", true, false) == null, "kinds param limits the groups")
	var f := widget("features", s)
	row = row_of(f, "feature", "second-wind")
	check(row != null, "features list Second Wind")
	if row != null:
		var pips2 := row.find_children("*", "Button", true, false).filter(func(n: Node) -> bool: return n.has_meta("pip"))
		eq(pips2.size(), 2, "feature use pips")
		(pips2[1] as Button).pressed.emit()
		eq(int(SheetDoc.dig(s.doc, ["sheet", "resources", "second-wind", "used"])), 2, "feature pip uses the resource")
	w.free()
	a.free()
	f.free()


func test_spell_list_de() -> void:
	var s := wizard("Ysolde", 1)
	for ref: String in ["fire-bolt", "identify", "detect-magic"]:
		s.act("add_spell", {"ref": ref, "class": "wizard"})
	var w := widget("spell_list", s)
	var t := texts(w)
	check(t.contains("Zaubertricks") and t.contains("1. Grad"), "German group titles: %s" % t.left(160))
	var idr := row_of(w, "spell", "identify")
	var fl := idr.find_child("Flags", true, false) as Label if idr != null else null
	check(fl != null and fl.text == "R M", "Identify: ritual + material component from the German card: %s" % (fl.text if fl != null else ""))
	var dm := row_of(w, "spell", "detect-magic")
	fl = dm.find_child("Flags", true, false) as Label if dm != null else null
	check(fl != null and fl.text == "K R", "Detect Magic: K R (no material): %s" % (fl.text if fl != null else ""))
	var nm := idr.find_child("Name", true, false) as RichTextLabel if idr != null else null
	check(nm != null and nm.text.contains("Identifizieren") and nm.text.contains("dmc:cmp/"), "German name linked to its card: %s" % (nm.text if nm != null else ""))
	var det := idr.find_child("Details", true, false) as Label if idr != null else null
	check(det != null and not det.text.is_empty(), "casting time / range from the card: %s" % (det.text if det != null else ""))
	w.free()


func test_feature_texts() -> void:
	var s := fighter("Hagen", 2)
	var f := widget("features", s)
	var row := row_of(f, "feature", "second-wind")
	var body := row.find_child("Text", true, false) as RichTextLabel if row != null else null
	check(body != null and not body.text.is_empty(), "Second Wind text from the German compendium")
	if body != null:
		check(body.text.contains("[url=dmc:cmp/"), "feature text has term-link meta: %s" % body.text.left(200))
		check(body.text.contains("Bonusaktion"), "German feature text")
	check(texts(f).contains("Durchschnaufen"), "German feature name")
	# escaped user text: a free class
	var sh: Dictionary = s.doc["sheet"]
	(sh["classes_free"] as Array).append({"name": "[b]Hexer[/b]", "level": 1})
	s.edited(["sheet.classes_free"])
	f.refresh()
	var free := f.find_child("FreeClass", true, false) as RichTextLabel
	check(free != null and free.text.contains("[lb]b]Hexer"), "free class name escaped: %s" % (free.text if free != null else ""))
	var tr_w := widget("traits", s)
	check(texts(tr_w).contains("Zwerg"), "traits: species name")
	var tough := row_of(tr_w, "trait", "dwarven-toughness")
	check(tough != null, "trait Dwarven Toughness listed")
	var ft := widget("feats", s)
	check(row_of(ft, "feat", "savage-attacker") != null, "background feat listed")
	f.free()
	tr_w.free()
	ft.free()


## No widget overlaps its siblings (and none is wider than its place) at 320 / 600 / 1000 px.
func test_overlap() -> void:
	var s := fighter("Overlap", 3)
	s.act("add_item", {"ref": "magic_item:weapon-1-2-or-3", "plus": 1, "base": "item:longsword", "equipped": true})
	s.act("add_item", {"ref": "magic_item:ring-of-protection", "equipped": true})
	s.act("add_item", {"name": "Ein sehr langer Name eines selbst gemachten Gegenstands mit vielen Wörtern", "qty": 3})
	var wz := wizard("Overlap W", 3)
	for ref: String in ["fire-bolt", "identify", "detect-magic", "magic-missile"]:
		wz.act("add_spell", {"ref": ref, "class": "wizard"})
	# the check itself finds overlapping siblings
	var probe := Container.new()
	add_child(probe)
	var l1 := Label.new()
	var l2 := Label.new()
	probe.add_child(l1)
	probe.add_child(l2)
	l1.size = Vector2(50, 20)
	l2.position = Vector2(10, 5)
	l2.size = Vector2(50, 20)
	check(not GearTestUtil.overlaps(probe).is_empty(), "the overlap check detects overlapping siblings")
	probe.free()
	for width: int in [320, 600, 1000]:
		for w: String in GEAR:
			var sess := wz if w in ["spellcasting", "spell_slots", "spell_list"] else s
			for place: String in ["edit", "play"]:
				var host := VBoxContainer.new()
				add_child(host)
				host.position = Vector2.ZERO
				host.size = Vector2(width, 3000)
				var wd := widget(w, sess, place)
				host.add_child(wd)
				await frames(3)
				var bad := GearTestUtil.overlaps(wd)
				check(bad.is_empty(), "%s (%s) at %d px: overlaps %s" % [w, place, width, bad])
				check(wd.size.x <= width + 1.0, "%s (%s) fits %d px (is %d)" % [w, place, width, int(wd.size.x)])
				check(wd.size.x >= width - 1.0 and wd.size.y > 0.0, "%s (%s) is laid out at %d px (%s)" % [w, place, width, wd.size])
				host.queue_free()
		await frames(1)


class GearTestUtil:
	static func item(s: SheetSession, uid: String) -> Dictionary:
		for it: Variant in SheetDoc.dig(s.doc, ["sheet", "items"]):
			if it is Dictionary and str((it as Dictionary).get("uid", "")) == uid:
				return it
		return {}

	## "a | b" for every pair of visible siblings in a container whose rects intersect.
	static func overlaps(root: Control) -> Array[String]:
		var out: Array[String] = []
		var conts: Array = root.find_children("*", "Container", true, false)
		if root is Container:
			conts.append(root)
		for c: Variant in conts:
			if not (c as Control).is_visible_in_tree() or c is ScrollContainer:
				continue
			var kids: Array[Control] = []
			for k: Node in (c as Node).get_children():
				if k is Control and (k as Control).visible and not (k as Control).top_level:
					kids.append(k)
			for i in kids.size():
				for j in range(i + 1, kids.size()):
					var a := kids[i].get_rect()
					var b := kids[j].get_rect()
					if a.intersection(b).get_area() > 1.0:
						out.append("%s | %s in %s" % [kids[i].name, kids[j].name, (c as Node).name])
		return out
