extends Node
## Monster stat block widgets: StatBlockD (compendium / bestiary) and StatBlockG (narrow Play card).
## Builds both from fake entries (traits, every action kind, legendary intro, recharge, spellcasting, several speeds,
## a packaged German entry with facts) and checks structure, values, the narrow layout, the linkify / convert
## callables, the recharge chips, roll signals and that the old Markdown / BBCode renderer still works.

const Render := preload("res://compendium/compendium_render.gd")

var failures := 0
var _linkify_calls := 0
var _rolls: Array = []          # [expr, label]
var _payloads: Array = []
var _recharge_events: Array = []


func ok(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	await _d_structure()
	await _d_narrow()
	await _d_recharge_and_signals()
	await _d_german_package()
	await _d_very_narrow()
	await _damage_rows()
	await _g_card()
	await _g_description()
	_renderer_still_works()
	print("statblock_test: %d failure(s)" % failures)


func _frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame

# ---------------------------------------------------------------- fixtures

static func dragon() -> Dictionary:
	return {
		"id": "test:monster:red-dragon", "source": "test", "system": "dnd5e-2024", "type": "monster", "name": "Young Red Dragon",
		"license": "CC-BY-4.0", "url": "https://example.org/red-dragon",
		"body_md": "**Legendary Actions.** Legendary Action Uses: 3. Immediately after another creature's turn, the dragon can expend a use.\n\nRed dragons are the most covetous of all dragons.",
		"data": {
			"size": "Large", "type": "Dragon", "alignment": "chaotic evil", "cr": "10", "cr_num": 10.0, "xp": 5900, "pb": 4,
			"ac": 18, "ac_detail": "natural armor", "hp": 178, "hit_dice": "17d10+85",
			"speed": {"walk": 40, "climb": 40, "fly": 80, "hover": true},
			"abilities": {"str": 23, "dex": 10, "con": 21, "int": 14, "wis": 11, "cha": 19},
			"saves": {"dex": 4, "wis": 4},
			"skills": {"perception": 8, "stealth": 4},
			"senses": {"blindsight_ft": 30, "darkvision_ft": 120, "passive_perception": 18},
			"languages": "Common, Draconic", "immunities": "fire", "condition_immunities": "", "resistances": "", "vulnerabilities": "",
			"init_bonus": 4, "habitat": ["Hill", "Mountain"],
			"traits": [
				{"name": "Blurred Form", "desc": "Attack rolls against the dragon have Disadvantage unless it is Incapacitated."},
				{"name": "Long Lore", "desc": "The dragon remembers everything. It remembers the names of every creature it has met, the paths of every cave it has crawled through and the taste of every treasure it has hoarded. Nothing escapes it, ever, not even in its sleep.\nSecond paragraph of lore."},
			],
			"actions": [
				{"name": "Multiattack", "desc": "The dragon makes three Rend attacks.", "kind": "action"},
				{"name": "Rend", "desc": "Melee Attack Roll: +10, reach 10 ft. Hit: 17 (2d10 + 6) Slashing damage plus 3 (1d6) Fire damage.", "kind": "action"},
				{"name": "Fire Breath (Recharge 5–6)", "desc": "Dexterity Saving Throw: DC 17, each creature in a 30-foot Cone. Failure: 56 (16d6) Fire damage. Success: Half damage.", "kind": "action"},
				{"name": "Spellcasting", "desc": "The dragon casts one of the following spells, using Charisma (spell save DC 16):\n\n**At Will:** Command, Detect Magic\n\n**1/Day:** Fireball", "kind": "action"},
				{"name": "Swift Claw", "desc": "Melee Attack Roll: +10, reach 5 ft. Hit: 9 (1d6 + 6) Slashing damage.", "kind": "bonus"},
				{"name": "Tail Swipe", "desc": "When a creature hits the dragon, it lashes out: +10 to hit, 8 (1d8 + 4) Bludgeoning damage.", "kind": "reaction"},
				{"name": "Pounce", "desc": "The dragon moves up to half its Speed and makes one Rend attack.", "kind": "legendary"},
			],
		},
	}


static func mephit_de() -> Dictionary:
	return {
		"id": "srd521-de:monster:steam-mephit", "source": "srd521-de", "system": "dnd5e-2024", "type": "monster", "name": "Dampf-Mephit",  # i18n-ok
		"name_en": "Steam Mephit", "license": "CC-BY-4.0", "url": "https://bugbearlamp.com/monster/steam-mephit", "body_md": "",
		"attr": {"source": "srd521-de", "name": "SRD 5.2.1 (Deutsch)", "license": "CC-BY-4.0", "attribution": "Deutsche Fassung: Bugbear Lamp (https://bugbearlamp.com).", "url": ""},  # i18n-ok
		"data": {
			"size": "Small", "type": "Elemental", "alignment": "neutral evil", "cr": "1/4", "xp": 50, "pb": 2, "ac": 10, "ac_detail": "", "hp": 17,
			"hit_dice": "5d6", "speed": {"walk": 30, "fly": 30}, "init_bonus": 0,
			"abilities": {"str": 5, "dex": 11, "con": 10, "int": 11, "wis": 10, "cha": 12},
			"saves": {"str": -3, "dex": 0, "con": 0, "int": 0, "wis": 0, "cha": 1}, "skills": {"stealth": 2},
			"senses": {"darkvision_ft": 60, "passive_perception": 10}, "languages": "Urtümlich (Aqual, Ignal)",  # i18n-ok
			"kind_line": "Kleiner Elementar, neutral böse",  # i18n-ok
			"facts": [["RK", "10"], ["Initiative", "+0 (10)"], ["TP", "17 (5W6)"], ["Bewegungsrate", "9 m, Fliegen 9 m"], ["Fertigkeiten", "Heimlichkeit +2"],  # i18n-ok
				["Immunitäten", "Feuer, Gift; Erschöpft, Vergiftet"], ["Sinne", "Dunkelsicht 18 m; Passive Wahrnehmung 10"], ["Sprachen", "Urtümlich (Aqual, Ignal)"],  # i18n-ok
				["HG", "1/4 (EP 50; ÜB +2)"]],  # i18n-ok
			"speed_text": "9 m, Fliegen 9 m", "skills_text": "Heimlichkeit +2", "senses_text": "Dunkelsicht 18 m; Passive Wahrnehmung 10", "cr_text": "1/4 (EP 50; ÜB +2)",  # i18n-ok
			"traits": [{"name": "Verschwommene Gestalt", "desc": "Angriffswürfe gegen den Mephiten sind im Nachteil."}],  # i18n-ok
			"actions": [
				{"name": "Klauen", "desc": "Nahkampfangriffswurf: +2, Reichweite 1,5 m. Treffer: 2 (1W4) Hiebschaden plus 2 (1W4) Feuerschaden.", "kind": "action"},  # i18n-ok
				{"name": "Dampfodem (Aufladung 6)", "desc": "Konstitutionsrettungswurf: SG 10; jede Kreatur in einem Kegel von 4,5 Metern. Misserfolg: 5 (2W4) Feuerschaden. Erfolg: Nur halber Schaden.", "kind": "action"},  # i18n-ok
			],
		},
	}


func _linkify(bb: String) -> String:
	_linkify_calls += 1
	return bb.replace("Disadvantage", "[url=term:disadvantage]Disadvantage[/url]")


static func _convert(t: String) -> String:
	return t.replace(" ft.", " FT")


func _opts(extra: Dictionary = {}) -> Dictionary:
	var o := {"linkify": _linkify, "convert": _convert}
	o.merge(extra, true)
	return o


static func _find(root: Node, node_name: String) -> Node:
	return root.find_child(node_name, true, false)


static func _labels_text(root: Node) -> String:
	var parts := PackedStringArray()
	for l in root.find_children("*", "Label", true, false):
		parts.append((l as Label).text)
	return " | ".join(parts)


func _on_roll(expr: String, label: String) -> void:
	_rolls.append([expr, label])


func _on_payload(p: Dictionary) -> void:
	_payloads.append(p)


func _on_recharge(action: String, ready: bool) -> void:
	_recharge_events.append([action, ready])

# ---------------------------------------------------------------- D

func _d_structure() -> void:
	_linkify_calls = 0
	var sb := StatBlockD.create(dragon(), {"name": "Test SRD", "license": "CC-BY-4.0", "attribution": "Test attribution https://example.org/attr"}, _opts())
	add_child(sb)
	sb.size = Vector2(UI.s(1200), 0)
	await _frames()
	ok(not sb.is_narrow(), "D: wide at 1200 px")
	ok(sb.auto_translate_mode == Node.AUTO_TRANSLATE_MODE_DISABLED, "D: no auto translation of rules text")
	var tiles := _find(sb, "Tiles") as GridContainer
	ok(tiles != null and tiles.columns == 4 and tiles.get_child_count() == 4, "D: four value tiles in one row")
	for t: String in ["TileAC", "TileHP", "TileInit", "TileSpeed"]:
		ok(_find(sb, t) != null, "D: tile %s" % t)
	var ac_text := _labels_text(_find(sb, "TileAC"))
	ok(ac_text.contains("18") and ac_text.contains(I18n.t("Armor Class").to_upper()), "D: armour class tile (%s)" % ac_text)
	ok(ac_text.contains("natural armor"), "D: armour detail shown")
	var hd := _find(sb, "HitDice")
	ok(hd != null and _labels_text(hd) == StatBlockD.dice_label("17d10+85"), "D: hit dice chip")
	ok(_labels_text(_find(sb, "TileHP")).contains("178"), "D: hit points")
	var init_text := _labels_text(_find(sb, "TileInit"))
	ok(init_text.contains("+4") and init_text.contains(I18n.t("fixed %s") % "14"), "D: initiative + fixed value (%s)" % init_text)
	var sp := _labels_text(_find(sb, "TileSpeed"))
	ok(sp.contains("40 FT"), "D: walking speed converted through opts.convert (%s)" % sp)
	var other := _find(sb, "OtherSpeeds") as Label
	ok(other != null and other.text.contains("80 FT") and other.text.contains(I18n.t("hover")), "D: other speeds (%s)" % (other.text if other else "none"))
	# header
	ok((_find(sb, "Name") as Label).text == "Young Red Dragon", "D: name")
	var chips := _find(sb, "Chips")
	ok(chips != null and chips.get_child_count() == 3 and _labels_text(chips).contains(I18n.t("CR %s") % "10"), "D: CR / XP / PB chips (%s)" % _labels_text(chips))
	var kind := _find(sb, "KindLine") as RichTextLabel
	ok(kind != null and kind.text.contains("chaotic evil"), "D: kind line")
	# abilities
	var ab := _find(sb, "Abilities") as GridContainer
	ok(ab != null and ab.columns == 1 and ab.get_child_count() == 6, "D: ability column with six tiles")
	var dex := _find(sb, "Ability_dex")
	ok(dex != null and _labels_text(dex).contains("10") and _labels_text(dex).contains("+4"), "D: dex save +4 (%s)" % (_labels_text(dex) if dex else ""))
	var str_t := _find(sb, "Ability_str")
	ok(str_t != null and _labels_text(str_t).contains("23") and _labels_text(str_t).contains("+6"), "D: strength 23 (+6)")
	var skills := _find(sb, "Skills") as RichTextLabel
	ok(skills != null and skills.text.contains("dice:"), "D: skills are check roll links")
	# details + sections
	var det := _find(sb, "Details") as GridContainer
	ok(det != null and det.get_child_count() >= 2, "D: details grid (immunities, senses)")
	for k: String in ["Section_trait", "Section_action", "Section_bonus", "Section_reaction", "Section_legendary", "Section_description"]:
		ok(_find(sb, k) != null, "D: section %s" % k)
	var intro := _find(_find(sb, "Section_legendary"), "Intro") as RichTextLabel
	ok(intro != null and intro.text.contains("Legendary Action Uses: 3"), "D: legendary intro under the legendary actions")
	var desc_sec := _find(sb, "Section_description")
	ok(desc_sec != null and _rich_text(desc_sec).contains("covetous") and not _rich_text(desc_sec).contains("Legendary Action Uses"), "D: description without the legendary intro")
	ok(_rich_text(_find(sb, "Section_action")).contains("At Will"), "D: spellcasting text kept")
	# dice links + linkify
	var texts := sb.text_labels()
	ok(texts.size() >= 10, "D: text labels exposed (%d)" % texts.size())
	ok(_linkify_calls >= texts.size() - 2, "D: linkify applied to every text (%d calls, %d labels)" % [_linkify_calls, texts.size()])
	var all := ""
	for r in texts:
		all += r.text
	ok(all.contains("[url=term:disadvantage]"), "D: linkify output in the text")
	ok(not all.contains("[b][i][url=term"), "D: names are not linkified")
	ok(all.contains("[url=dice:"), "D: dice values are links")
	var foot := _find(sb, "Footer") as RichTextLabel
	ok(foot != null and foot.text.contains("Test attribution") and foot.text.contains("[url=https://example.org/attr]"), "D: footer attribution with link")
	ok(foot.text.contains(I18n.t("Habitat: %s") % "Hill, Mountain"), "D: habitat in the footer")
	sb.queue_free()


func _rich_text(root: Node) -> String:
	var s := ""
	if root == null:
		return s
	for r in root.find_children("*", "RichTextLabel", true, false):
		s += (r as RichTextLabel).text + "\n"
	return s


func _d_narrow() -> void:
	var sb := StatBlockD.create(dragon(), {}, _opts())
	add_child(sb)
	sb.size = Vector2(UI.s(1000), 0)
	await _frames()
	ok(not sb.is_narrow(), "D narrow: wide first")
	sb.size = Vector2(UI.s(620), 0)
	await _frames()
	ok(sb.is_narrow(), "D narrow: 620 px is narrow")
	var ab := _find(sb, "Abilities") as GridContainer
	ok(ab != null and ab.columns == 3, "D narrow: abilities as a 3 x 2 grid")
	var tiles := _find(sb, "Tiles") as GridContainer
	ok(tiles.columns == 2, "D narrow: tiles in two rows")
	var col := _find(sb, "AbilityColumn") as Control
	ok(col != null and col.custom_minimum_size.x == 0.0, "D narrow: ability column full width")
	var min_w := sb.get_combined_minimum_size().x
	ok(min_w <= UI.s(620), "D narrow: fits 620 px (min %d)" % int(min_w))
	sb.size = Vector2(UI.s(1400), 0)
	await _frames()
	ok(not sb.is_narrow() and ab.columns == 1 and tiles.columns == 4, "D narrow: back to wide at 1400 px")
	sb.queue_free()


func _d_recharge_and_signals() -> void:
	_rolls.clear()
	_payloads.clear()
	_recharge_events.clear()
	var dice := [6]
	var roller := func(min_v: int, label: String, who: String) -> int:
		return int(dice[0])
	var sb := StatBlockD.create(dragon(), {}, _opts({"dice": "signal", "roller": roller}))
	add_child(sb)
	sb.recharge_changed.connect(_on_recharge)
	sb.roll_requested.connect(_on_roll)
	sb.dice_requested.connect(_on_payload)
	await _frames()
	ok(sb.recharge_state() == {"Fire Breath": true}, "D recharge: one ready chip (%s)" % [sb.recharge_state()])
	var chip := _find(sb, "RechargeChip") as Button
	var roll := _find(sb, "RechargeRoll") as Button
	ok(chip != null and chip.text == I18n.t("Recharge %s · ready") % "5–6", "D recharge: chip text (%s)" % (chip.text if chip else ""))
	ok(roll != null and not roll.visible, "D recharge: no d6 while ready")
	chip.pressed.emit()
	ok(not bool(sb.recharge_state()["Fire Breath"]) and chip.text == I18n.t("Recharge %s · used") % "5–6", "D recharge: click marks used")
	ok(roll.visible, "D recharge: d6 button while used")
	dice[0] = 2
	ok(sb.roll_recharge("Fire Breath") == 2 and not bool(sb.recharge_state()["Fire Breath"]), "D recharge: 2 stays used")
	dice[0] = 5
	roll.pressed.emit()
	ok(bool(sb.recharge_state()["Fire Breath"]), "D recharge: 5 recharges")
	ok(_recharge_events == [["Fire Breath", false], ["Fire Breath", true]], "D recharge: events %s" % [_recharge_events])
	# initial state from opts
	var sb2 := StatBlockD.create(dragon(), {}, {"recharge": {"Fire Breath": false}})
	ok(sb2.recharge_state() == {"Fire Breath": false}, "D recharge: opts.recharge initial state")
	sb2.free()
	# signal mode: initiative tile and a dice link
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	(_find(sb, "TileInit") as Control).gui_input.emit(ev)
	ok(not _rolls.is_empty() and _rolls[-1][0] == "1d20+4", "D signal: initiative roll (%s)" % [_rolls])
	var texts := sb.text_labels()
	var rend: RichTextLabel = null
	for r in texts:
		if r.get_meta("action", "") == "Rend":
			rend = r
	ok(rend != null, "D signal: Rend text label")
	if rend != null:
		var rolls := DiceText.find_rolls("Melee Attack Roll: +10, reach 10 ft. Hit: 17 (2d10 + 6) Slashing damage plus 3 (1d6) Fire damage.", "Rend", "Young Red Dragon")
		rend.meta_clicked.emit(DiceText.meta_for(rolls[0]["payload"]))
		ok(not _payloads.is_empty() and str(_payloads[-1].get("k")) == "attack" and (_payloads[-1].get("d") as Array).size() == 2, "D signal: attack link -> dice_requested with damage")
		ok(_rolls[-1][0] == "1d20+10", "D signal: attack expr (%s)" % [_rolls[-1]])
	var links: Array = []
	sb.link_clicked.connect(func(m: Variant) -> void: links.append(m))
	texts[0].meta_clicked.emit("term:disadvantage")
	ok(links == ["term:disadvantage"], "D: other links -> link_clicked")
	sb.queue_free()


func _d_german_package() -> void:
	var sb := StatBlockD.create(mephit_de(), {"name": "ignored", "license": "x"}, {})
	add_child(sb)
	await _frames()
	var m := sb.get_model()
	ok(str(m["kind_line"]) == "Kleiner Elementar, neutral böse", "DE: kind line from data.kind_line")  # i18n-ok
	ok(Array(m["chips"]) == ["HG 1/4", "EP 50", "ÜB +2"], "DE: chips from the facts (%s)" % [m["chips"]])  # i18n-ok
	ok(str(m["hp"]["dice"]) == "5W6" and str(m["hp"]["formula"]) == "5d6", "DE: hit dice from the facts (%s)" % [m["hp"]])
	ok(str(m["init"]["fixed"]) == "10", "DE: fixed initiative")
	ok(str(m["speed"]["main"]) == "9 m" and str(m["speed"]["other"]) == "Fliegen 9 m", "DE: speeds from the facts (%s)" % [m["speed"]])  # i18n-ok
	ok(str(m["skills"]) == "Heimlichkeit +2" and str(m["languages"]).begins_with("Urtümlich"), "DE: skills + languages")  # i18n-ok
	var labels: Array = []
	for d: Array in m["details"]:
		labels.append(d[0])
	ok(labels == ["Immunitäten", "Sinne"], "DE: details only from the facts, in order (%s)" % [labels])  # i18n-ok
	ok(sb.recharge_state() == {"Dampfodem": true}, "DE: Aufladung parsed (%s)" % [sb.recharge_state()])  # i18n-ok
	var foot := _find(sb, "Footer") as RichTextLabel
	ok(foot != null and foot.text.contains("Bugbear Lamp") and foot.text.contains("SRD 5.2.1 (Deutsch)"), "DE: footer uses entry.attr")
	var all := ""
	for r in sb.text_labels():
		all += r.text
	ok(all.contains("[url=dice:"), "DE: German dice links")
	sb.queue_free()

## The narrow layout fits the compendium detail pane (360 px) even with a long XP chip ("EP 15.000 oder 18.000 im Hort").
func _d_very_narrow() -> void:
	var e := mephit_de()
	var d: Dictionary = e["data"]
	for f: Array in d["facts"]:
		if f[0] == "HG":
			f[1] = "17 (EP 18.000 oder 20.000 im Hort; ÜB +6)"  # i18n-ok
	d["cr_text"] = "17 (EP 18.000 oder 20.000 im Hort; ÜB +6)"  # i18n-ok
	d["hit_dice"] = "18d12+126"
	for f: Array in d["facts"]:
		if f[0] == "TP":
			f[1] = "243 (18W12+126)"  # i18n-ok
	var sb := StatBlockD.create(e, {}, {})
	add_child(sb)
	sb.size = Vector2(UI.s(360), 0)
	await _frames(3)
	sb.size = Vector2(UI.s(360), 0)
	await _frames(2)
	ok(sb.is_narrow(), "D 360: narrow")
	var ab := _find(sb, "Abilities") as GridContainer
	ok(ab != null and ab.columns == 2, "D 360: abilities in two columns")
	ok(_find(sb, "Chips") is HFlowContainer, "D 360: chips wrap")
	var min_w := sb.get_combined_minimum_size().x
	ok(min_w <= UI.s(360), "D 360: fits 360 px (min %d)" % int(min_w))
	sb.size = Vector2(UI.s(1200), 0)
	await _frames(2)
	var chips := _find(sb, "Chips") as Control
	ok(not sb.is_narrow() and chips.custom_minimum_size.x > 0.0, "D wide: chips in one row again")
	sb.queue_free()


## Resistance / immunity / vulnerability lines use opts.linkify_damage (bare damage types), other texts opts.linkify.
func _damage_rows() -> void:
	var calls := {"text": 0, "damage": 0}
	var o := {"linkify": func(bb: String) -> String:
			calls["text"] += 1
			return bb,
		"linkify_damage": func(bb: String) -> String:
			calls["damage"] += 1
			return bb.replace("Feuer", "[url=dmg]Feuer[/url]")}  # i18n-ok
	var sb := StatBlockD.create(mephit_de(), {}, o)
	add_child(sb)
	await _frames()
	ok(int(calls["damage"]) == 1, "D: one damage row through linkify_damage (%d)" % int(calls["damage"]))
	ok(int(calls["text"]) > 3, "D: other texts through linkify")
	var found := false
	for r in sb.text_labels():
		if str(r.get_meta("label", "")) == "Immunitäten":  # i18n-ok
			found = r.text.contains("[url=dmg]Feuer")  # i18n-ok
	ok(found, "D: immunities line linked as damage types")
	sb.queue_free()
	calls["damage"] = 0
	var g := StatBlockG.create(mephit_de(), {}, o)
	add_child(g)
	await _frames()
	ok(int(calls["damage"]) == 1, "G: damage row through linkify_damage")
	g.queue_free()


## G shows the description (notes of a library creature) and the attribution of set_attr in its footer.
func _g_description() -> void:
	var doc := Model.creature("Wolf")
	doc["notes"] = "**Gear.** Nothing.\n\nAn old grey wolf.\n\n*Deutsche Fassung: Bugbear Lamp (https://bugbearlamp.com).*"  # i18n-ok
	var e := StatBlockD.from_creature(doc)
	StatBlockD.set_attr(e, {"source": "srd521-de", "name": "SRD 5.2.1 (Deutsch)", "license": "CC-BY-4.0",  # i18n-ok
		"attribution": "Deutsche Fassung: Bugbear Lamp (https://bugbearlamp.com).", "url": ""})  # i18n-ok
	ok(not str(e["body_md"]).contains("Bugbear"), "set_attr: attribution paragraph leaves the notes")
	var g := StatBlockG.create(e, {}, {})
	add_child(g)
	await _frames()
	var desc := _find(g, "Section_description")
	ok(desc != null and _rich_text(desc).contains("Gear"), "G: description shown")
	var foot := _find(g, "Footer") as RichTextLabel
	ok(foot != null and foot.text.contains("Bugbear Lamp") and foot.text.contains("SRD 5.2.1 (Deutsch)"), "G: footer with the package attribution")  # i18n-ok
	g.queue_free()

# ---------------------------------------------------------------- G

func _g_card() -> void:
	_rolls.clear()
	_payloads.clear()
	_linkify_calls = 0
	var g := StatBlockG.create(dragon(), {"name": "Test SRD", "license": "CC-BY-4.0"}, _opts({"roller": func(_m: int, _l: String, _w: String) -> int: return 6}))
	g.roll_requested.connect(_on_roll)
	g.dice_requested.connect(_on_payload)
	add_child(g)
	g.size = Vector2(UI.s(380), 0)
	await _frames()
	var min_w := g.get_combined_minimum_size().x
	ok(min_w <= UI.s(360), "G: fits 360 px (min %d)" % int(min_w))
	var stats := _find(g, "Stats") as GridContainer
	ok(stats != null and stats.columns == 4 and stats.get_child_count() == 4, "G: AC / HP / Init / Speed row")
	ok(_labels_text(_find(g, "AC")).contains("18") and _labels_text(_find(g, "HP")).contains("178"), "G: AC and HP values")
	ok(_labels_text(_find(g, "Speed")).contains("40 FT"), "G: speed converted")
	var ab := _find(g, "Abilities") as GridContainer
	ok(ab != null and ab.columns == 6 and ab.get_child_count() == 6, "G: six abilities in one row")
	ok(_labels_text(_find(g, "Ability_str")).contains("+6"), "G: STR modifier")
	ok(_find(g, "Lines") != null and _find(g, "Skills") != null and _find(g, "Languages") != null, "G: info lines")
	var cards: Array[Node] = []
	for c in g.find_children("*", "PanelContainer", true, false):
		if c.has_meta("action"):
			cards.append(c)
	ok(cards.size() == 7, "G: one card per action of every kind (%d)" % cards.size())
	for k: String in ["Section_trait", "Section_action", "Section_bonus", "Section_reaction", "Section_legendary"]:
		ok(_find(g, k) != null, "G: section %s" % k)
	# roll buttons of Rend: +10, 2d10+6+1d6
	var rend_card: Node = null
	var breath_card: Node = null
	for c in cards:
		if c.get_meta("action") == "Rend":
			rend_card = c
		elif c.get_meta("action") == "Fire Breath":
			breath_card = c
	ok(rend_card != null and breath_card != null, "G: Rend and Fire Breath cards")
	if rend_card != null:
		var btns: Array[String] = []
		for b in rend_card.find_children("*", "Button", true, false):
			if b.has_meta("payload"):
				btns.append((b as Button).text)
		ok(btns == ["+10", StatBlockD.dice_label("2d10+6+1d6")], "G: Rend buttons %s" % [btns])
		var atk: Button = null
		for b in rend_card.find_children("*", "Button", true, false):
			if b.has_meta("payload") and atk == null:
				atk = b as Button
		atk.pressed.emit()
		ok(not _rolls.is_empty() and _rolls[-1][0] == "1d20+10", "G: attack button -> roll_requested (%s)" % [_rolls])
		ok(not _payloads.is_empty() and str(_payloads[-1]["k"]) == "attack", "G: attack button -> dice_requested")
	if breath_card != null:
		var btns2: Array[String] = []
		for b in breath_card.find_children("*", "Button", true, false):
			if b.has_meta("payload"):
				btns2.append((b as Button).text)
		ok(btns2 == [I18n.t("DC %d##save") % 17, StatBlockD.dice_label("16d6")], "G: save action buttons %s" % [btns2])
		var chip := breath_card.find_child("RechargeChip", true, false) as Button
		ok(chip != null and chip.text == I18n.t("Rch. %s · ready") % "5–6", "G: compact recharge chip")
		chip.pressed.emit()
		ok(not bool(g.recharge_state()["Fire Breath"]), "G: chip marks used")
		ok(g.roll_recharge("Fire Breath") == 6 and bool(g.recharge_state()["Fire Breath"]), "G: d6 recharges")
	# short texts: the long trait has a "more" link that shows the whole text
	var lore: RichTextLabel = null
	for r in g.text_labels():
		if r.get_meta("action", "") == "Long Lore":
			lore = r
	ok(lore != null and lore.text.contains(StatBlockG.MORE) and not lore.text.contains("Second paragraph"), "G: long trait cut with 'more'")
	if lore != null:
		var short_len := lore.text.length()
		lore.meta_clicked.emit(StatBlockG.MORE + str(lore.get_instance_id()))
		ok(lore.text.contains("Second paragraph") and lore.text.length() > short_len and lore.text.contains(I18n.t("less##text")), "G: 'more' shows the whole text")
	ok(_linkify_calls >= g.text_labels().size() - 1, "G: linkify applied (%d)" % _linkify_calls)
	var all := ""
	for r in g.text_labels():
		all += r.text
	ok(all.contains("[url=term:disadvantage]"), "G: term links in the short texts")
	ok(_find(g, "Footer") != null, "G: source footer")
	# init click emits
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	(_find(g, "Init") as Control).gui_input.emit(ev)
	ok(_rolls[-1][0] == "1d20+4", "G: initiative click -> roll_requested")
	# static helpers
	var st := StatBlockG.short_text("Short.")
	ok(str(st["text"]) == "Short." and not bool(st["cut"]), "G: short text unchanged")
	var gde := StatBlockG.create(mephit_de(), {}, {})
	add_child(gde)
	await _frames()
	ok(_labels_text(gde).contains("HG 1/4") and gde.recharge_state().has("Dampfodem"), "G DE: German chip and recharge")  # i18n-ok
	var klauen := StatBlockG.roll_buttons("Nahkampfangriffswurf: +2, Reichweite 1,5 m. Treffer: 2 (1W4) Hiebschaden plus 2 (1W4) Feuerschaden.", "Klauen", "Mephit")  # i18n-ok
	ok(klauen.size() == 2 and str(klauen[0]["text"]) == "+2" and str(klauen[1]["payload"]["f"]) == "1d4+1d4", "G DE: Klauen buttons %s" % [klauen])
	gde.queue_free()
	g.queue_free()

# ---------------------------------------------------------------- old renderer

func _renderer_still_works() -> void:
	var md := Render.markdown(dragon(), {}, true)
	ok(md.contains("# Young Red Dragon") and md.contains("Fire Breath"), "Render: Markdown copy")
	var bb := Render.bbcode(dragon(), {})
	ok(bb.contains("Fire Breath") and bb.contains("dice:"), "Render: BBCode block")
	var de := Render.markdown(mephit_de(), {}, true)
	ok(de.contains("Dunkelsicht 18 m") and de.contains("9 m, Fliegen 9 m") and de.contains("Kleiner Elementar"), "Render: packaged texts in the Markdown copy")  # i18n-ok
	ok(Render.bbcode(mephit_de(), {}).contains("Heimlichkeit +2"), "Render: packaged skills in the BBCode block")  # i18n-ok
