extends Node
## Tests for the stats & identity widgets (sheets/stats, design 4.4, 5.2, 1.4, 3.6): ability block (score, modifier, save
## dots, roll keys, the dwarf's situational row next to the CON save), helper on = labels / free = SpinBoxes with own-value
## markers (offset tooltip), skills, combat strip, HP hooks and damage / heal, death saves only at 0 HP (optional top-level
## key), conditions with Exhaustion + exh_spin, coins (one PurseEditor per unfinished campaign, one "" purse without
## campaigns), supplies, senses & light presets, text / notes / stat / custom fields, identity, campaigns, languages, profs,
## alignment, the places edit / play / preview, a missing rules package (values from sheet.proj, read-only) and no overlaps
## at the widths 320 / 600 / 1000. Real 5E 2024 rules package installed into the scratch workspace.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_widgets_stats_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const H := preload("res://sheets/stats/stat_kit.gd")
const STD := {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}
const STATS_WIDGETS: Array[String] = ["identity", "ability_block", "skills", "combat_strip", "hp", "hit_dice", "death_saves",
	"inspiration", "conditions", "senses_light", "campaigns", "languages", "profs", "alignment", "coins", "supplies", "text",
	"notes", "stat", "custom_fields"]

var failures := 0
var rs: RuleSet
var host: VBoxContainer
var live: Array[SheetWidget] = []


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 1) -> void:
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
	host = VBoxContainer.new()
	host.size = Vector2(1000, 800)
	add_child(host)
	var s := _brom()
	s.changed.connect(_on_changed)
	check(s.helper_on(), "Brom has the rules helper on")
	await test_every_widget_builds(s)
	await test_ability_block_helper_on(s)
	await test_skills_and_strip(s)
	await test_hp_and_death(s)
	await test_conditions(s)
	await test_senses_light(s)
	await test_texts(s)
	await test_identity_campaigns_coins(s)
	await test_places(s)
	await test_free_mode(s)
	await test_overlap_checker()
	await test_overlap(s, "free")
	var on := s.act("set_helper", {"on": true, "manual": "drop"})
	check(bool(on.get("ok", false)) and s.helper_on(), "rules helper back on: %s" % str(on.get("error", "")))
	await test_overlap(s, "helper on")
	await test_rules_missing(s)
	await test_german(s)
	s.changed.disconnect(_on_changed)
	s.flush()
	print("sheet_widgets_stats_test: %d failure(s)" % failures)

# ================================================================ fixtures

## A 2024 dwarf soldier fighter 3 (helper on).
func _brom() -> SheetSession:
	var doc := CharBuild.new_doc("Brom", rs.id, rs.id, true)
	doc = _ok(CharBuild.set_species(doc, rs, {"ref": "dwarf"}))
	doc = _ok(CharBuild.set_background(doc, rs, {"ref": "soldier", "asi": {"str": 2, "con": 1}}))
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": STD}))
	for i in 3:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"}))
	Campaigns.save_character(doc)
	return SheetSession.open(str(doc["id"]))


func _ok(r: Dictionary) -> Dictionary:
	check(bool(r.get("ok", false)), "CharBuild: %s" % str(r.get("error", "")))
	return r.get("doc", {}) if bool(r.get("ok", false)) else {}


func make(s: SheetSession, w: String, p: Dictionary = {}, place: String = "edit") -> SheetWidget:
	var node := p.duplicate()
	node["w"] = w
	var wd := SheetWidgets.make(w, node, s, place)
	host.add_child(wd)
	live.append(wd)
	return wd


func drop(wd: SheetWidget) -> void:
	live.erase(wd)
	if is_instance_valid(wd):
		host.remove_child(wd)
		wd.queue_free()


func drop_all() -> void:
	for wd: SheetWidget in live.duplicate():
		drop(wd)


func _on_changed(_keys: Array) -> void:
	for wd: SheetWidget in live:
		if is_instance_valid(wd):
			wd.refresh_soon()


func find(root: Node, pattern: String, type: String = "") -> Node:
	var hits := root.find_children(pattern, type, true, false)
	return hits[0] if not hits.is_empty() else null


func button_with_key(root: Node, key: String) -> Button:
	for b: Node in root.find_children("*", "Button", true, false):
		if str(b.get_meta("roll_key", "")) == key:
			return b
	return null


func last_roll() -> Dictionary:
	var hist: Array = DiceTray.hub().history
	return hist[hist.size() - 1] if not hist.is_empty() else {}

# ================================================================ tests

func test_every_widget_builds(s: SheetSession) -> void:
	for w: String in STATS_WIDGETS:
		check(SheetWidgets.available(w), "widget script exists and loads: " + w)
		var p := {}
		if w == "text":
			p = {"key": "backstory"}
		elif w == "stat":
			p = {"label": {"en": "Carry"}, "value": "@calc.carry", "unit": "lb"}
		for place: String in ["edit", "play", "preview"]:
			var wd := make(s, w, p, place)
			check(not bool(wd.get_meta("sheet_missing", false)), "%s is a real widget (%s)" % [w, place])
			await frames()
			drop(wd)
	await frames()


func test_ability_block_helper_on(s: SheetSession) -> void:
	var w := make(s, "ability_block", {"saves": true, "layout": "column"})
	await frames()
	eq(w.find_children("Ability_*", "", true, false).size(), 6, "six abilities")
	var str_score := H.eff_int(s, "ability.str")
	eq(str_score, 17, "STR 15 + soldier 2 = 17")
	var check_btn := button_with_key(w, "check.str")
	check(check_btn != null and check_btn.text == "+3", "STR modifier button shows +3 (%s)" % (check_btn.text if check_btn else "none"))
	var val := find(w, "Value_ability_str")
	check(val != null and find(val, "*", "SpinBox") == null and find(val, "Label", "Label") != null, "helper on: the score is a label, no SpinBox")
	check(val != null and (find(val, "Label", "Label") as Label).text == "17", "the score label shows 17")
	check(val != null and (find(val, "Label", "Label") as Label).tooltip_text.contains("="), "the score tooltip shows its parts")
	var con_row := find(w, "Save_con")
	var str_row := find(w, "Save_str")
	var dex_row := find(w, "Save_dex")
	check(con_row != null and bool((find(con_row, "SaveDot") as Control).get_meta("prof", false)), "fighter: CON save proficient (dot)")
	check(str_row != null and bool((find(str_row, "SaveDot") as Control).get_meta("prof", false)), "fighter: STR save proficient (dot)")
	check(dex_row != null and not bool((find(dex_row, "SaveDot") as Control).get_meta("prof", false)), "fighter: DEX save not proficient")
	check(dex_row != null and find(dex_row, "SaveDot", "Label") != null, "helper on: the save dot is a label")
	# the dwarf's situational row (advantage against poison) next to the CON save, never added
	var sit := find(con_row, "Situational") as Control if con_row != null else null
	check(sit != null and sit.tooltip_text.contains("Poisoned"), "dwarf poison reminder next to the CON save (%s)" % (sit.tooltip_text if sit else "none"))
	var menu := H.roll_menu(s, "save.con")
	check(menu.any(func(it: Variant) -> bool: return it is Array and str(it[0]).contains("Poisoned") and str(it[0]).begins_with("Advantage")),
		"the CON save roll menu offers the reminder with advantage")
	check(menu.any(func(it: Variant) -> bool: return it is Array and str(it[0]) == "Hidden roll"), "roll menu: hidden roll")
	var save_btn := button_with_key(con_row, "save.con")
	eq(save_btn.text if save_btn else "", H.signed(Store.i(SheetDoc.dig(s.derived, ["saves", "con", "bonus"]))), "CON save button shows the save bonus")
	# roll buttons call session.roll with the right key
	var before: int = DiceTray.hub().history.size()
	if save_btn != null:
		save_btn.pressed.emit()
	var r := last_roll()
	check(DiceTray.hub().history.size() == before + 1 and str(r.get("who", "")) == "Brom" and str(r.get("kind", "")) == "save", "save button rolls a save for Brom (%s)" % str(r.get("kind", "")))
	check(str(r.get("label", "")).contains("Constitution"), "the roll is the CON save (%s)" % str(r.get("label", "")))
	if check_btn != null:
		check_btn.pressed.emit()
	eq(str(last_roll().get("kind", "")), "check", "modifier button rolls the ability check")
	var hint := w.hook("save_hint") as Label
	check(hint != null and hint == w.hook("_save_hint"), "hook save_hint (with and without underscore)")
	check(hint != null and hint.text.contains("STR") and hint.text.contains("CON"), "save hint names the fighter saves: %s" % (hint.text if hint else ""))
	var refused := (w as Object).call("set_ability", "str", 18) as Dictionary
	check(not bool(refused.get("ok", true)), "helper on: set_ability is refused")
	drop(w)
	var row := make(s, "ability_block", {"saves": false, "layout": "row"})
	await frames()
	check(row.hook("save_hint") == null and find(row, "Save_con") == null, "saves false: no save rows, no hint")
	drop(row)


func test_skills_and_strip(s: SheetSession) -> void:
	var w := make(s, "skills", {"columns": 2})
	await frames()
	eq(w.find_children("Skill_*", "", true, false).size(), 18, "18 skills")
	var ath := find(w, "Skill_athletics")
	check(ath != null and button_with_key(ath, "skill.athletics") != null, "athletics rolls skill.athletics")
	var mark := find(ath, "Mark") as Control if ath != null else null
	check(mark != null and mark is Label, "helper on: the proficiency mark is a label")
	var b := button_with_key(w, "skill.stealth")
	if b != null:
		b.pressed.emit()
	eq(str(last_roll().get("kind", "")), "skill", "stealth button rolls a skill check")
	drop(w)
	var strip := make(s, "combat_strip", {"show": ["ac", "shield", "init", "speed", "size", "passive", "pb", "inspiration"]})
	await frames()
	for t: String in ["ac", "shield", "init", "speed", "size", "passive", "pb", "inspiration"]:
		check(find(strip, "Tile_" + t) != null, "combat strip tile " + t)
	check(button_with_key(strip, "init") != null, "initiative tile rolls init")
	var ac_val := find(strip, "Value_ac")
	check(ac_val != null and find(ac_val, "*", "SpinBox") == null, "helper on: AC is a label")
	var speed_label := find(find(strip, "Value_speed"), "Label", "Label") as Label
	check(speed_label != null and speed_label.text.contains("30"), "dwarf speed 30 ft (%s)" % (speed_label.text if speed_label else ""))
	drop(strip)


func test_hp_and_death(s: SheetSession) -> void:
	var hp := make(s, "hp")
	var ds := make(s, "death_saves")
	await frames()
	var holder: Object = hp.hook("_hp_spins")
	check(holder == hp and (holder.get("hp_spins") as Dictionary).size() == 3, "hook hp_spins -> the widget with hp/hp_max/hp_temp")
	for k: String in ["hp", "hp_max", "hp_temp"]:
		check(hp.hook("hp_spins." + k) is SpinBox, "hook hp_spins.%s is a SpinBox" % k)
	check(hp.hook("hp_amount") is SpinBox, "hook hp_amount (damage / heal field)")
	var mx := hp.hook("hp_spins.hp_max") as SpinBox
	check(mx != null and not mx.editable, "helper on: hp_max is read-only")
	var max_hp := Store.i(s.doc.get("hp_max"))
	check(max_hp > 0, "hp_max projected")
	s.set_value("hp", max_hp)
	await frames()
	hp.call("hp_change", -4)
	eq(Store.i(s.doc.get("hp")), max_hp - 4, "damage 4")
	await frames()
	eq(int((hp.hook("hp_spins.hp") as SpinBox).value), max_hp - 4, "the hp spin follows")
	var box := ds.hook("_death_box") as Collapsible
	check(box != null and not box.expanded, "death saves folded while the character has HP")
	check(not s.doc.has("death_saves"), "no death_saves key while not dying")
	s.set_value("hp", 0)
	await frames()
	check(box != null and box.expanded, "death saves unfold at 0 HP")
	ds.call("death_step", "success")
	ds.call("death_step", "fail")
	hp.call("hp_change", -3)          # a hit at 0 HP = one more failure
	var d: Dictionary = s.doc.get("death_saves", {})
	check(Store.i(d.get("success")) == 1 and Store.i(d.get("fail")) == 2, "death saves written to the top-level key: %s" % str(d))
	var label := find(ds, "DeathState") as Label
	check(label != null and label.text.contains("●○○"), "death save state shown (%s)" % (label.text if label else ""))
	hp.call("hp_change", 5)
	await frames()
	check(not s.doc.has("death_saves") and box != null and not box.expanded, "healing ends the death saves")
	hp.call("hp_change", 99999)
	eq(Store.i(s.doc.get("hp")), max_hp, "Full heals to the maximum")
	(hp.hook("hp_spins.hp_temp") as SpinBox).value = 5
	eq(Store.i(s.doc.get("hp_temp")), 5, "temporary HP through the spin")
	# hit dice
	s.set_value("hp", 5)
	var hd := make(s, "hit_dice")
	await frames()
	check(find(hd, "Die_d10") != null, "fighter hit dice d10")
	hd.call("spend", "d10", 6)
	eq(Store.i(SheetDoc.dig(s.doc, ["sheet", "hit_dice_spent", "d10"])), 1, "one d10 spent")
	check(Store.i(s.doc.get("hp")) > 5, "spending a hit die heals")
	drop(hd)
	drop(hp)
	drop(ds)


func test_conditions(s: SheetSession) -> void:
	var w := make(s, "conditions")
	await frames()
	var spin := w.hook("exh_spin") as SpinBox
	check(spin != null and w.hook("_exh_spin") == spin, "hook exh_spin")
	check(spin != null and not spin.editable, "exhaustion level locked while not exhausted")
	var exh := find(w, "Cond_Exhaustion") as Button
	var poisoned := find(w, "Cond_Poisoned") as Button
	check(exh != null and exh.text == "Exhaustion" and poisoned != null, "chips incl. Exhaustion")
	poisoned.button_pressed = true
	check((s.doc.get("conditions", []) as Array).has("Poisoned"), "Poisoned chip writes the condition")
	exh.button_pressed = true
	await frames()
	check((s.doc.get("conditions", []) as Array).has("Exhaustion"), "Exhaustion chip writes level 1")
	check(spin.editable, "exhaustion level editable once exhausted")
	spin.value = 4
	check((s.doc.get("conditions", []) as Array).has("Exhaustion 4"), "exhaustion level 4 saved: %s" % str(s.doc.get("conditions")))
	await frames()
	var eff := find(w, "ExhaustionEffect") as Label
	check(eff != null and eff.text.contains("-8"), "2024 exhaustion effect −8 on d20 tests (%s)" % (eff.text if eff else ""))
	exh.button_pressed = false
	poisoned.button_pressed = false
	eq(PeopleUtil.exhaustion_level(s.doc.get("conditions", [])), 0, "exhaustion off")
	drop(w)


func test_senses_light(s: SheetSession) -> void:
	var w := make(s, "senses_light")
	await frames()
	var dv := find(w, "Value_darkvision_ft")
	check(dv != null and (find(dv, "Label", "Label") as Label).text.contains("120"), "dwarf darkvision 120 ft")
	w.call("light_selected", "builtin:torch")
	var l: Dictionary = s.doc.get("light", {})
	check(is_equal_approx(Store.f(l.get("bright")), 4.0) and is_equal_approx(Store.f(l.get("dim")), 8.0), "torch preset sets doc.light in cells: %s" % str(l))
	await frames()
	check(find(w, "Light", "OptionButton") != null, "light option")
	w.call("light_selected", "none")
	check((s.doc.get("light", {}) as Dictionary).is_empty(), "no light")
	(find(w, "VisionRange", "SpinBox") as SpinBox).value = 60
	check(is_equal_approx(Store.f(s.doc.get("vision_range")), 12.0), "vision range stored in cells")
	drop(w)


func test_texts(s: SheetSession) -> void:
	var t := make(s, "text", {"key": "backstory", "lines": 3})
	await frames()
	var e := find(t, "Text", "TextEdit") as TextEdit
	check(e != null, "text widget has a TextEdit")
	if e != null:
		e.text = "Born under the mountain."
		t.call("commit")
	eq(str(SheetDoc.dig(s.doc, ["sheet", "text", "backstory"])), "Born under the mountain.", "w_text writes sheet.text.backstory")
	drop(t)
	var n := make(s, "notes")
	await frames()
	var ed: Variant = n.get("editor")
	check(ed is MarkdownEditor and (ed as MarkdownEditor).term_place == "sheet", "notes use the MarkdownEditor with term place sheet")
	if ed is MarkdownEditor:
		(ed as MarkdownEditor).text_changed.emit("Owes the [[Guild]] 20 gp.")
	eq(str(s.doc.get("notes", "")), "Owes the [[Guild]] 20 gp.", "notes written")
	drop(n)
	var st := make(s, "stat", {"label": {"en": "Carrying capacity"}, "value": "@calc.carry", "unit": "lb"})
	await frames()
	var num := find(st, "Number", "Label") as Label
	check(num != null and num.text == "255 lb", "stat: carrying capacity 17 × 15 = 255 lb (%s)" % (num.text if num else ""))
	drop(st)
	var bad := make(s, "stat", {"label": {"en": "Broken"}, "value": "@nothing.here"})
	await frames()
	eq((find(bad, "Number", "Label") as Label).text, "—", "a formula that fails shows —")
	drop(bad)
	var roll := make(s, "stat", {"label": {"en": "Grip"}, "value": "@mod.str", "roll": "1d20+{@mod.str}"})
	await frames()
	check(button_with_key(roll, "formula:1d20+3") != null, "stat roll button with its formula")
	drop(roll)
	# custom fields of a template
	var data := SheetTemplates.builtin_data("free")
	data["id"] = "p9-fields"
	data["fields"] = {"deity": {"type": "text", "label": {"en": "Deity"}, "max": 40}, "renown": {"type": "int", "label": {"en": "Renown"}, "min": 0, "max": 99, "default": 2},
		"oath": {"type": "bool"}, "order": {"type": "choice", "options": ["a", {"value": "b", "label": {"en": "Bee"}}]}}
	var tpl := SheetTemplate.load_data(data)
	check(tpl != null, "test template with fields loads")
	var keep := s.template
	s.template = tpl
	var cf := make(s, "custom_fields", {"keys": ["renown", "deity", "oath", "order"]})
	await frames()
	var renown := find(cf, "Field_renown", "SpinBox") as SpinBox
	check(renown != null and int(renown.value) == 2, "int field with its default")
	if renown != null:
		renown.value = 7
	eq(Store.i(SheetDoc.dig(s.doc, ["sheet", "custom", "renown"])), 7, "custom int written to sheet.custom")
	check(find(cf, "Field_deity", "LineEdit") != null and find(cf, "Field_oath", "CheckBox") != null and find(cf, "Field_order", "OptionButton") != null,
		"text, bool and choice fields")
	drop(cf)
	s.template = keep


func test_identity_campaigns_coins(s: SheetSession) -> void:
	var w := make(s, "identity", {"fields": ["name", "player", "species", "class", "subclass", "background", "level", "xp", "alignment", "status", "portrait", "token"]})
	await frames()
	var sp := find(w, "Field_species")
	check(sp != null and find(sp, "Edit", "LineEdit") == null, "helper on: species read-only")
	var sp_text := find(sp, "Text") if sp != null else null
	check(sp_text != null and str(sp_text.get("text")).contains("Dwarf"), "species shows Dwarf (%s)" % (str(sp_text.get("text")) if sp_text else ""))
	var cls := find(w, "Field_class")
	check(cls != null and str(find(cls, "Text").get("text")) == "Fighter", "class Fighter")
	check(find(find(w, "Field_level"), "Level", "Label") != null, "helper on: level is a label")
	var xp := find(w, "Xp", "SpinBox") as SpinBox
	check(xp != null and xp.editable, "XP is always editable")
	if xp != null:
		xp.value = 900
	eq(Store.i(SheetDoc.dig(s.doc, ["sheet", "xp"])), 900, "XP written")
	var name_edit := find(w, "Name", "LineEdit") as LineEdit
	if name_edit != null:
		name_edit.text = "Brom Steinfaust"
		name_edit.text_submitted.emit(name_edit.text)
	eq(str(s.doc.get("name")), "Brom Steinfaust", "name written on Enter")
	check(find(w, "Image_portrait_asset") != null and find(w, "Image_token_asset") != null, "portrait and token wells")
	drop(w)
	# coins without campaigns: one "" purse
	var coins := make(s, "coins", {"campaign": "all"})
	await frames()
	var eds: Array = coins.call("editors")
	eq(eds.size(), 1, "no campaign: one purse")
	check(eds.size() == 1 and str((eds[0] as Node).get_meta("campaign_id", "?")) == "", "the purse without campaign")
	drop(coins)
	# campaigns: two unfinished, one finished
	var ids: Array[String] = []
	for n: String in ["Alpha", "Beta", "Gamma"]:
		var c := Model.campaign(n)
		if n == "Gamma":
			c["status"] = "finished"
		if n == "Alpha":
			c["settings"] = {"rules": {"on": {"ammo": true}, "own": []}}
		Campaigns.save_campaign(c)
		ids.append(str(c["id"]))
	var camps := make(s, "campaigns")
	await frames()
	eq(camps.find_children("Campaign_*", "", true, false).size(), 3, "a chip per campaign")
	for cid: String in ids:
		check(bool(camps.call("set_campaign", cid, true)), "joins campaign " + cid)
	check(PeopleUtil.is_member(Campaigns.get_campaign(ids[0]), s.id), "membership saved in the campaign")
	await frames()
	var coins2 := make(s, "coins", {"campaign": "all"})
	await frames()
	eq((coins2.call("editors") as Array).size(), 2, "one PurseEditor per unfinished campaign")
	var current := make(s, "coins", {"campaign": "current"})
	await frames()
	eq((current.call("editors") as Array).size(), 1, "campaign current: one purse")
	var sup := make(s, "supplies")
	await frames()
	check(find(sup, "Supply_ammo", "SpinBox") != null, "supplies: ammunition counter of the campaign house rule")
	(find(sup, "Supply_ammo", "SpinBox") as SpinBox).value = 20
	eq(Store.i(s.doc.get("ammo")), 20, "ammunition written")
	camps.call("set_campaign", ids[1], false)
	check(not PeopleUtil.is_member(Campaigns.get_campaign(ids[1]), s.id), "leaves campaign Beta")
	for wd: SheetWidget in [coins2, current, sup, camps]:
		drop(wd)
	var al := make(s, "alignment")
	await frames()
	var items: Array = al.call("suggestions")
	eq(items.size(), 10, "ten alignment suggestions")
	(items[0][2] as Callable).call()
	eq(str(s.doc.get("alignment")), "Lawful good", "suggestion writes the alignment")
	drop(al)
	var lang := make(s, "languages")
	await frames()
	var lt := find(lang, "LanguagesText", "Label") as Label
	check(lt != null and lt.text.contains("Common"), "languages from the rules (%s)" % (lt.text if lt else ""))
	drop(lang)
	var pr := make(s, "profs")
	await frames()
	var armor := find(find(pr, "Group_armor"), "Granted", "Label") as Label
	check(armor != null and armor.text.contains("Heavy"), "fighter armor training incl. heavy (%s)" % (armor.text if armor else ""))
	drop(pr)


func test_places(s: SheetSession) -> void:
	var pv := make(s, "ability_block", {"saves": true}, "preview")
	await frames()
	var b := button_with_key(pv, "check.str")
	check(b != null and b.disabled, "preview: roll buttons are disabled")
	drop(pv)
	var play := make(s, "skills", {}, "play")
	await frames()
	check(find(play, "Mark") == null and button_with_key(play, "skill.athletics") != null, "play: compact skills (name + bonus)")
	drop(play)
	var hp := make(s, "hp", {}, "preview")
	await frames()
	check(not (hp.hook("hp_spins.hp") as SpinBox).editable and not (hp.hook("hp_amount") as Control).visible, "preview: HP read-only, no damage field")
	drop(hp)


func test_free_mode(s: SheetSession) -> void:
	var r := s.act("set_helper", {"on": false})
	check(bool(r.get("ok", false)) and not s.strict(), "rules helper off: %s" % str(r.get("error", "")))
	var w := make(s, "ability_block", {"saves": true})
	await frames()
	var spin := find(find(w, "Value_ability_str"), "Spin", "SpinBox") as SpinBox
	check(spin != null, "free: the score is a SpinBox")
	if spin != null:
		spin.value = 18
	eq(H.eff_int(s, "ability.str"), 18, "free: STR 18")
	eq(Store.i((s.doc.get("abilities", {}) as Dictionary).get("str")), 18, "projected flat abilities.str 18")
	eq(Store.i(SheetDoc.dig(s.derived, ["saves", "str", "bonus"])), 4 + Store.i(s.derived.get("pb")), "the STR save follows the new score")
	await frames()
	var wis_dot := find(find(w, "Save_wis"), "SaveDot", "Button") as Button
	check(wis_dot != null, "free: the save dot is a button")
	if wis_dot != null:
		wis_dot.pressed.emit()
	check("wis" in H.arr(s.derived.get("save_proficiencies")), "free: WIS save proficiency added")
	await frames()
	var hint := w.hook("save_hint") as Label
	check(hint != null and hint.text.contains("WIS") and hint.text.contains("Click"), "free hint (%s)" % (hint.text if hint else ""))
	check(not H.own_value_menu(w, "save.dex").is_empty(), "free: the roll menu offers an own value")
	w.call("set_ability", "str", 17)
	eq(Store.i(SheetDoc.dig(s.doc, ["sheet", "abilities_base", "str"])), 15, "set_ability moves the base back (15 + 2 = 17)")
	drop(w)
	# an own value: marker with "typed in", reset back to the rule value
	var strip := make(s, "combat_strip", {"show": ["ac", "passive", "init"]})
	await frames()
	var ac_spin := find(find(strip, "Value_ac"), "Spin", "SpinBox") as SpinBox
	check(ac_spin != null, "free: AC is a SpinBox")
	var rule_ac := Store.i(SheetDoc.computed(s.derived, "ac"))
	if ac_spin != null:
		ac_spin.value = rule_ac + 3
	await frames()
	var marker := find(find(strip, "Value_ac"), "Marker", "Label") as Label
	check(marker != null and marker.tooltip_text.contains("Rule value %d" % rule_ac) and marker.tooltip_text.contains("Own value %d" % (rule_ac + 3))
		and marker.tooltip_text.contains("typed in"), "override marker after the edit (%s)" % (marker.tooltip_text if marker else "none"))
	var reset := find(find(strip, "Value_ac"), "Reset", "Button") as Button
	check(reset != null, "free: ↺ back to the rule value")
	if reset != null:
		reset.pressed.emit()
	check(H.override_of(s, "ac").is_empty(), "reset removes the override")
	# an imported offset: tooltip names the offset
	var rule_pp := Store.i(SheetDoc.computed(s.derived, "passive_perception"))
	SheetDoc.set_override(s.doc, "passive_perception", rule_pp + 2, rule_pp, "import", "offset")
	s.edited()
	await frames()
	var pm := find(find(strip, "Value_passive_perception"), "Marker", "Label") as Label
	check(pm != null and pm.tooltip_text.contains("imported, offset +2") and pm.tooltip_text.contains("Own value %d" % (rule_pp + 2)),
		"offset tooltip (%s)" % (pm.tooltip_text if pm else "none"))
	var items := H.marker_menu(strip, "passive_perception")
	check(not items.is_empty() and str(items[0][0]) == "Use the rule value", "marker menu: use the rule value")
	(items[0][2] as Callable).call()
	check(H.override_of(s, "passive_perception").is_empty(), "marker action removes the override")
	drop(strip)
	# free skills: the mark cycles the extra proficiency
	var sk := make(s, "skills")
	await frames()
	var mark := find(find(sk, "Skill_arcana"), "Mark", "Button") as Button
	check(mark != null, "free: the skill mark is a button")
	if mark != null:
		mark.pressed.emit()
	eq(Store.f(SheetDoc.dig(s.derived, ["skills", "arcana", "prof"])), 1.0, "free: arcana proficient")
	drop(sk)
	# free identity: own texts
	var idn := make(s, "identity", {"fields": ["species", "class", "level"]})
	await frames()
	var e := find(find(idn, "Field_species"), "Edit", "LineEdit") as LineEdit
	check(e != null, "free: species is a text field")
	if e != null:
		e.text = "Bergzwerg"
		e.text_submitted.emit(e.text)
	eq(str(s.doc.get("species")), "Bergzwerg", "free: own species text projected")
	check(find(find(idn, "Field_level"), "Level", "SpinBox") != null, "free: level SpinBox")
	drop(idn)
	s.set_value("species_text", null)
	var lang := make(s, "languages")
	await frames()
	var le := find(lang, "LanguagesEdit", "LineEdit") as LineEdit
	check(le != null, "free: languages text field")
	if le != null:
		le.text = "Common, Dwarvish, Giant"
		le.text_submitted.emit(le.text)
	eq(str(s.doc.get("languages")), "Common, Dwarvish, Giant", "free: own languages projected")
	s.set_value("languages_text", null)
	drop(lang)
	var pr := make(s, "profs")
	await frames()
	var extra := find(find(pr, "Group_tools"), "Extra", "LineEdit") as LineEdit
	check(extra != null, "free: extra tools field")
	if extra != null:
		extra.text = "Smith's tools, Dice set"
		extra.text_submitted.emit(extra.text)
	eq(H.arr(SheetDoc.dig(s.doc, ["sheet", "profs_extra", "tools"])), ["Smith's tools", "Dice set"], "free: extra tools stored")
	drop(pr)
	var hp := make(s, "hp")
	await frames()
	check((hp.hook("hp_spins.hp_max") as SpinBox).editable, "free: hp_max editable")
	drop(hp)


## Every widget at the widths 320 / 600 / 1000 in the places edit and play: nothing wider than the width, no sibling overlaps.
func test_overlap(s: SheetSession, mode: String) -> void:
	for width: int in [320, 600, 1000]:
		for place: String in ["edit", "play"]:
			var box := VBoxContainer.new()
			box.position = Vector2(0, 0)
			box.size = Vector2(width, 100)
			box.custom_minimum_size.x = width
			add_child(box)
			for w: String in STATS_WIDGETS:
				var p := {}
				if w == "text":
					p = {"key": "appearance", "lines": 2}
				elif w == "stat":
					p = {"label": {"en": "Carrying capacity"}, "value": "@calc.carry", "unit": "lb"}
				var wd := SheetWidgets.make(w, p.merged({"w": w}), s, place)
				box.add_child(wd)
			await frames(3)
			check(box.size.x <= width + 0.5, "%s %s %d: widgets fit the width (%.0f)" % [mode, place, width, box.size.x])
			var problems: Array[String] = []
			for wd: Node in box.get_children():
				_no_overlap(wd as Control, "%s %s %d %s" % [mode, place, width, str(wd.name)], width, problems)
			for p: String in problems:
				check(false, p)
			remove_child(box)
			box.queue_free()
			await frames()


## The overlap check catches a row that is too wide and overlapping siblings (so a pass above means something).
func test_overlap_checker() -> void:
	var box := VBoxContainer.new()
	box.size = Vector2(320, 100)
	add_child(box)
	var wide := HBoxContainer.new()
	for i in 2:
		var c := Control.new()
		c.custom_minimum_size = Vector2(200, 20)
		wide.add_child(c)
	box.add_child(wide)
	var free := Control.new()
	free.custom_minimum_size = Vector2(100, 40)
	box.add_child(free)
	var stacked := Container.new()
	stacked.custom_minimum_size = Vector2(300, 40)
	for i in 2:
		var c := Control.new()
		c.position = Vector2(10 * i, 0)
		c.size = Vector2(80, 30)
		stacked.add_child(c)
	box.add_child(stacked)
	await frames(2)
	var problems: Array[String] = []
	for c: Node in box.get_children():
		_no_overlap(c as Control, "self-test", 320, problems)
	check(problems.any(func(p: String) -> bool: return p.contains("wider than")), "checker finds a row wider than 320: %s" % str(problems))
	box.remove_child(wide)
	wide.free()
	await frames(2)
	problems.clear()
	for c: Node in box.get_children():
		_no_overlap(c as Control, "self-test", 320, problems)
	check(problems.any(func(p: String) -> bool: return p.contains("overlaps")), "checker finds overlapping siblings: %s" % str(problems))
	remove_child(box)
	box.queue_free()


func _no_overlap(c: Control, ctx: String, width: int, out: Array[String]) -> void:
	if c == null or not c.is_visible_in_tree():
		return
	if c.size.x > width + 0.5:
		out.append("%s: %s is wider than %d (%.0f)" % [ctx, c.get_path(), width, c.size.x])
		return
	if c is Collapsible and not (c as Collapsible).expanded:
		return
	if c is ScrollContainer or c is MarkdownEditor or not (c is Container):
		return
	var kids: Array[Control] = []
	for n: Node in c.get_children():
		if n is Control and (n as Control).visible and not (n as Control).top_level:
			kids.append(n)
	for i in kids.size():
		var a := kids[i].get_rect()
		if a.size.x > 0.5 and a.size.y > 0.5 and (a.position.x < -0.5 or a.end.x > c.size.x + 0.5):
			out.append("%s: %s sticks out of its parent" % [ctx, kids[i].get_path()])
		for j in range(i + 1, kids.size()):
			var b := kids[j].get_rect()
			if a.size.x <= 1 or b.size.x <= 1 or a.size.y <= 1 or b.size.y <= 1:
				continue
			if a.grow(-0.5).intersects(b.grow(-0.5)):
				out.append("%s: %s overlaps %s" % [ctx, kids[i].name, kids[j].name])
		_no_overlap(kids[i], ctx, width, out)


func test_german(s: SheetSession) -> void:
	I18n.setup("de")
	var w := make(s, "ability_block", {"saves": true})
	var sk := make(s, "skills")
	await frames()
	var hint := w.hook("save_hint") as Label
	check(hint != null and hint.text.begins_with("Übung in Rettungswürfen laut Regeln"), "German save hint (%s)" % (hint.text if hint else ""))
	var row := find(sk, "Skill_stealth")
	check(row != null and row.find_children("*", "Label", true, false).any(func(l: Node) -> bool: return (l as Label).text == "Heimlichkeit"),
		"German skill name from the rules data")
	drop(w)
	drop(sk)
	I18n.setup("en")


func test_rules_missing(s: SheetSession) -> void:
	var ac_before := Store.i(s.doc.get("ac"))
	check(RuleSets.remove("dnd5e-2024"), "rules package removed")
	await frames()
	check(s.rs == null and not s.helper_available() and s.strict(), "helper unavailable (strict, no rules)")
	var strip := make(s, "combat_strip", {"show": ["ac"]})
	var ab := make(s, "ability_block", {"saves": true})
	await frames()
	var ac_label := find(find(strip, "Value_ac"), "Label", "Label") as Label
	check(ac_label != null and ac_label.text == str(ac_before), "rules missing: AC from sheet.proj, read-only (%s)" % (ac_label.text if ac_label else "none"))
	check(find(ab, "*", "SpinBox") == null, "rules missing: abilities read-only")
	check(find(strip, "Marker") == null, "rules missing: no deviation markers")
	drop(strip)
	drop(ab)
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "rules package back")
	await frames()
