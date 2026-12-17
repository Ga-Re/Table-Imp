extends Node
## Tests for RulesRefs (sheets/core/rules_refs.gd) with the German SRD 5.2.1 compendium package installed in a scratch
## workspace: slug styles, entry ids, display names in the UI language, spell and item cards, feature texts (German and
## English headings), unknown keys, a system without a source and the reindex after Compendium.changed.
##
##   DMC_WORKSPACE=<scratch> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_refs_test.gd

const PKG_FILE := "res://official-packages/compendium-de-srd521-source.json"
const SYS := "dnd5e-2024"

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	test_slugs()
	test_empty()
	var res: Dictionary = await Compendium.install_package(PKG_FILE)
	check(bool(res.get("ok", false)), "German package installs: %s" % res.get("error", ""))
	if not bool(res.get("ok", false)):
		return
	test_entries()
	test_names()
	test_cards()
	test_features()
	test_section_of()
	test_unknown()
	test_reindex()
	I18n.setup("en")
	print("rules_refs_test: %d failure(s)" % failures)


func test_slugs() -> void:
	eq(RulesRefs.slug_of("srd521-de:class:fighter"), "fighter", "German package id")
	eq(RulesRefs.slug_of("open5e-srd-2024:class:srd-2024_cleric"), "cleric", "Open5e 2024 key prefix")
	eq(RulesRefs.slug_of("srd_cleric"), "cleric", "bare srd_ key")
	eq(RulesRefs.slug_of("5e-bits-2024:class:cleric"), "cleric", "5e-bits id")
	eq(RulesRefs.slug_of("open5e-srd-2014:spell:srd_acid-arrow"), "acid-arrow", "Open5e 2014 key")
	eq(RulesRefs.slug_of({"id": "srd521-de:spell:fireball"}), "fireball", "index row")
	eq(RulesRefs.slug_of("item:longsword"), "longsword", "item ref")
	eq(RulesRefs.slug_of("fighter"), "fighter", "plain slug")


## Before any source is installed.
func test_empty() -> void:
	eq(RulesRefs.entry_id(SYS, "class", "fighter"), "", "no source → no entry")
	eq(RulesRefs.display_name(SYS, "class", "fighter"), "", "no source → no name")
	check(not RulesRefs.has_source(SYS), "no source yet")
	check(not RulesRefs.no_source_hint().is_empty(), "hint text")


func test_entries() -> void:
	check(RulesRefs.has_source(SYS), "source installed (index rebuilt after Compendium.changed)")
	var id := RulesRefs.entry_id(SYS, "class", "fighter")
	check(id.begins_with("srd521-de:"), "entry_id of the fighter: %s" % id)
	check(RulesRefs.entry_id(SYS, "subclass", "life-domain").begins_with("srd521-de:"), "subclass entry")
	check(RulesRefs.entry_id(SYS, "spell", "acid_splash") == RulesRefs.entry_id(SYS, "spell", "acid-splash")
		and not RulesRefs.entry_id(SYS, "spell", "acid-splash").is_empty(), "underscore slugs find hyphen keys")
	check(not RulesRefs.entry_md(SYS, "spell", "fireball").is_empty(), "entry_md of fireball")


func test_names() -> void:
	I18n.setup("de")
	eq(RulesRefs.display_name(SYS, "class", "fighter"), "Kämpfer", "German name with a German UI")
	eq(RulesRefs.display_name(SYS, "spell", "fireball"), "Feuerball", "German spell name")
	I18n.setup("en")
	eq(RulesRefs.display_name(SYS, "class", "fighter"), "Fighter", "English name of a German source with an English UI")
	I18n.setup("de")


func test_cards() -> void:
	var fb := RulesRefs.spell_card(SYS, "fireball")
	eq(fb.get("level"), 3, "fireball level 3")
	eq(fb.get("name"), "Feuerball", "card name in German")
	check(not str(fb.get("casting_time", "")).is_empty() and not str(fb.get("body_md", "")).is_empty(), "card fields")
	check(fb.get("attr") is Dictionary and str((fb["attr"] as Dictionary).get("license", "")) == "CC-BY-4.0", "card carries the attribution")
	var sword := RulesRefs.item_card(SYS, "item:longsword")
	eq(sword.get("type"), "item", "longsword is an item")
	eq(sword.get("cost"), "15 GM", "item cost")
	var ring := RulesRefs.item_card(SYS, "magic_item:ring-of-protection")
	eq(ring.get("attunement"), true, "ring needs attunement")
	eq(RulesRefs.item_card(SYS, "ring-of-protection").get("type"), "magic_item", "bare slug falls back to magic items")


func test_features() -> void:
	var sw := RulesRefs.feature_text(SYS, "class", "fighter", {"en": "Second Wind", "de": "Durchschnaufen"}, 1)
	check(sw.contains("Bonusaktion"), "second wind text found: %s" % sw.left(80))
	check(not sw.contains("###"), "only the section, not the next heading")
	var crit := RulesRefs.feature_text(SYS, "subclass", "champion", {"en": "Improved Critical", "de": "Verbesserter kritischer Treffer"}, 3)
	check(not crit.is_empty(), "subclass feature text")
	var dv := RulesRefs.feature_text(SYS, "species", "elf", {"en": "Darkvision", "de": "Dunkelsicht"}, 0)
	check(dv.begins_with("Du hast Dunkelsicht"), "species trait (heading without level): %s" % dv.left(80))
	eq(RulesRefs.feature_text(SYS, "class", "fighter", {"en": "No Such Feature"}, 1), "", "unknown feature name")


func test_section_of() -> void:
	var md := "Intro\n\n## Features\n\n### Stufe 1: Second Wind\n\nYou have a limited well.\n\nMore text.\n\n### Stufe 2: Action Surge\n\nPush.\n\n## Other\n\nx"
	eq(RulesRefs.section_of(md, {"en": "Second Wind", "de": "Durchschnaufen"}, 1), "You have a limited well.\n\nMore text.",
		"English name under a German heading word")
	eq(RulesRefs.section_of(md, {"en": "Action Surge"}, 2), "Push.", "section ends at the next heading of the same level")
	var en := "### Level 3: Improved Critical\n\nCrit on 19.\n#### Note\nsub\n### Level 7: Remarkable Athlete\n\ny"
	eq(RulesRefs.section_of(en, {"en": "Improved Critical", "de": "Verbesserter kritischer Treffer"}, 3), "Crit on 19.\n#### Note\nsub",
		"English heading; deeper headings belong to the section")
	eq(RulesRefs.section_of(en, {"en": "Improved Critical"}, 5), "Crit on 19.\n#### Note\nsub", "other level: found by name")
	eq(RulesRefs.section_of(en, {}, 3), "", "no names")
	eq(RulesRefs.section_of("", {"en": "x"}, 1), "", "empty text")


func test_unknown() -> void:
	eq(RulesRefs.entry_id(SYS, "class", "space-pirate"), "", "unknown slug → ''")
	eq(RulesRefs.display_name(SYS, "class", "space-pirate"), "", "unknown name → ''")
	eq(RulesRefs.spell_card(SYS, "no-such-spell"), {}, "unknown spell → {}")
	eq(RulesRefs.item_card(SYS, "item:no-such-item"), {}, "unknown item → {}")
	eq(RulesRefs.entry_md(SYS, "feat", "no-such-feat"), "", "unknown md → ''")
	eq(RulesRefs.feature_text(SYS, "class", "space-pirate", {"en": "Second Wind"}, 1), "", "unknown owner → ''")
	eq(RulesRefs.entry_id(SYS, "class", ""), "", "empty slug")
	# a system without any source
	eq(RulesRefs.entry_id("dnd5e-2014", "class", "fighter"), "", "2014 has no source")
	eq(RulesRefs.display_name("dnd5e-2014", "class", "fighter"), "", "2014 has no name")
	eq(RulesRefs.spell_card("dnd5e-2014", "fireball"), {}, "2014 has no card")
	check(not RulesRefs.has_source("dnd5e-2014"), "has_source 2014 false")


func test_reindex() -> void:
	Compendium.set_source_enabled("srd521-de", false)
	eq(RulesRefs.entry_id(SYS, "class", "fighter"), "", "disabled source is gone after Compendium.changed")
	Compendium.set_source_enabled("srd521-de", true)
	check(RulesRefs.entry_id(SYS, "class", "fighter").begins_with("srd521-de:"), "back after enabling")
	Compendium.remove_source("srd521-de")
	eq(RulesRefs.entry_id(SYS, "class", "fighter"), "", "removed source is gone")
	RulesRefs.reindex()
	eq(RulesRefs.entry_id(SYS, "class", "fighter"), "", "explicit reindex")
