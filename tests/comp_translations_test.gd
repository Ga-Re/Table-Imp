extends Node
## Tests of the compendium translation layer (CompTranslations): match keys, pack files (save / validate /
## reload / remove / enable), lookup by system and type aliases, apply() with traits and actions, and the
## metre → feet conversion with and without an own campaign unit, installing pack files (install_file, the real
## official pack), the licence text for Settings → About and OfficialPacks.is_newer. Offline, no UI.
##
##   tools/godot.sh -s res://tools/test.gd -- res://tests/comp_translations_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(typeof(a) == typeof(b) and a == b, "%s: got %s, expected %s" % [msg, a, b])


func run() -> void:
	_clean()
	_test_keys()
	_test_validate()
	_test_save_reload()
	_test_lookup()
	_test_apply_spell()
	_test_apply_monster()
	_test_overlay_exact_first()
	_test_find_stages()
	_test_srd_only()
	_test_distances()
	_test_campaign_units()
	_clean()
	_test_install_file()
	_test_official_file()
	_test_versions()
	_clean()
	print("comp_translations_test: %d failures" % failures)


func _clean() -> void:
	var d := CompTranslations.dir()
	if DirAccess.dir_exists_absolute(d):
		for f in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(f))
	App.set_setting(CompTranslations.SETTING, true)
	CompTranslations.reload_packs()


func _pack(id: String, systems: Array, entries: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var p := {"format": 1, "id": id, "name": "Pack " + id, "provider": "official", "language": "de",
		"systems": systems, "license": "CC-BY-4.0", "attribution": "Test attribution", "entries": entries}
	p.merge(extra, true)
	return p


func _spell_pack() -> Dictionary:
	return _pack("test-official-de", ["dnd5e-2014"], {
		"spell": {
			"acid-arrow": {"name": "Säurepfeil", "en": "Acid Arrow", "url": "https://example.test/saeurepfeil",
				"subtitle": "Grad 2, Hervorrufung", "facts": [["Zeitaufwand", "1 Aktion"], ["Reichweite", "27 m"]],
				"body_md": "Ein Pfeil schießt auf ein Ziel in bis zu 27 m Entfernung."},
			"WRONG-KEY": {"name": "Tashas fürchterliches Gelächter", "en": "Tasha's Hideous Laughter"},
		},
		"item": {"bag-of-holding": {"name": "Nimmervoller Beutel", "en": "Bag of Holding"}},
		"monster": {"aboleth": {"name": "Aboleth", "en": "Aboleth",
			"traits": [{"name": "Amphibisch", "desc": "Kann Luft und Wasser atmen.", "en": "Amphibious"},
				{"name": "Schleimige Membran", "desc": "Bleibt feucht."}],
			"actions": [
				{"name": "Mehrfachangriff", "desc": "Drei Tentakelangriffe.", "kind": "action", "en": "Multiattack"},
				{"name": "Tentakel", "desc": "Nahkampf, Reichweite 3 m.", "kind": "action"},
				{"name": "Schwanz", "desc": "Nahkampf, Reichweite 3 m.", "kind": "action"},
				{"name": "Feuerodem", "desc": "Kegel von 18 m.", "kind": "action", "en": "Fire Breath"},
				{"name": "Entdecken", "desc": "Wahrnehmungswurf.", "kind": "legendary"},
			]},
			"red-dragon-adult": {"name": "Ausgewachsener roter Drache", "en": "Red Dragon, Adult"}},
	})


func _test_keys() -> void:
	eq(CompTranslations.key_of("Acid Arrow"), "acid-arrow", "plain name")
	eq(CompTranslations.key_of("Tasha's Hideous Laughter"), "tashas-hideous-laughter", "apostrophe removed")
	eq(CompTranslations.key_of("Tasha’s  Hideous—Laughter!"), "tashas-hideous-laughter", "curly apostrophe, dash runs")
	eq(CompTranslations.key_of("Größere Unsichtbarkeit"), "grossere-unsichtbarkeit", "ß and umlaut")
	eq(CompTranslations.key_of("ÄÖÜ äöü"), "aou-aou", "upper case umlauts")
	eq(CompTranslations.key_of("Crème Brûlée (Recharge 5–6)"), "creme-brulee-recharge-5-6", "diacritics and brackets")
	eq(CompTranslations.key_of("  --Mage Hand--  "), "mage-hand", "trimmed")
	eq(CompTranslations.key_of("Potion of Healing +1"), "potion-of-healing-1", "digits kept")
	eq(CompTranslations.key_of(""), "", "empty")
	eq(CompTranslations.base_key("Fire Breath (Recharge 5–6)"), "fire-breath", "base key drops brackets")
	eq(CompTranslations.sorted_key("Red Dragon, Adult"), CompTranslations.sorted_key("Adult Red Dragon"), "sorted key")


func _test_validate() -> void:
	eq(CompTranslations.validate(_spell_pack()), "", "valid pack")
	eq(CompTranslations.validate("x"), CompTranslations.ERROR_TEXTS[0], "not a dictionary")
	eq(CompTranslations.validate({"id": "a"}), CompTranslations.ERROR_TEXTS[0], "no entries")
	var p := _spell_pack()
	p["format"] = 2
	eq(CompTranslations.validate(p), CompTranslations.ERROR_TEXTS[1], "format")
	for bad: String in ["", "../evil", "a/b", ".hidden", "has space"]:
		p = _spell_pack()
		p["id"] = bad
		eq(CompTranslations.validate(p), CompTranslations.ERROR_TEXTS[2], "bad id '%s'" % bad)
	p = _spell_pack()
	p["name"] = "  "
	eq(CompTranslations.validate(p), CompTranslations.ERROR_TEXTS[3], "no name")
	p = _spell_pack()
	p["systems"] = []
	eq(CompTranslations.validate(p), CompTranslations.ERROR_TEXTS[4], "no system")
	p = _pack("empty", ["dnd5e-2014"], {"spell": {}})
	eq(CompTranslations.validate(p), CompTranslations.ERROR_TEXTS[5], "no translations")
	p = _pack("weird", ["dnd5e-2014"], {"vehicle": {"x": {"name": "X", "en": "X"}}})
	eq(CompTranslations.validate(p), CompTranslations.ERROR_TEXTS[6], "unknown type")
	for e: Variant in [{"en": "X"}, {"name": "X"}, {"name": "X", "en": "!!"}, {"name": "X", "en": "X", "facts": "no"},
			{"name": "X", "en": "X", "actions": [{"desc": "no name"}]}, "text"]:
		p = _pack("bad", ["dnd5e-2014"], {"spell": {"x": e}})
		eq(CompTranslations.validate(p), CompTranslations.ERROR_TEXTS[7], "invalid entry %s" % str(e))


func _test_save_reload() -> void:
	eq(CompTranslations.packs().size(), 0, "no packs at the start")
	eq(CompTranslations.save_pack({"format": 1}), CompTranslations.ERROR_TEXTS[0], "save refuses an invalid pack")
	eq(CompTranslations.save_pack(_spell_pack()), "", "save")
	check(FileAccess.file_exists(CompTranslations.dir().path_join("test-official-de.json")), "file written")
	var hs := CompTranslations.packs()
	eq(hs.size(), 1, "one pack")
	var h: Dictionary = hs[0]
	eq(str(h["id"]), "test-official-de", "header id")
	check(not h.has("entries"), "header without entries")
	eq(h["counts"], {"spell": 2, "item": 1, "monster": 2}, "counts filled")
	eq(bool(h["enabled"]), true, "enabled by default")
	eq(int(h["unmatched_count"]), 0, "unmatched count")
	check(not str(h["updated"]).is_empty(), "updated stamped")
	var full := CompTranslations.get_pack("test-official-de")
	check(((full["entries"] as Dictionary)["spell"] as Dictionary).has("tashas-hideous-laughter"), "entries re-keyed by key_of(en)")
	check(not ((full["entries"] as Dictionary)["spell"] as Dictionary).has("WRONG-KEY"), "wrong key dropped")
	eq(CompTranslations.get_pack("nope"), {}, "unknown pack")
	# a second pack, own file first in the order
	eq(CompTranslations.save_pack(_pack("my-own", ["dnd5e-2014"], {"spell": {"x": {"name": "Eigener Pfeil", "en": "Acid Arrow"}}}, {"provider": "file"})), "", "save own")
	eq(str(CompTranslations.packs()[0]["id"]), "my-own", "own file first")
	# a broken file and a file whose name does not fit its id are skipped
	Store.write_text(CompTranslations.dir().path_join("broken.json"), "{\"format\": 1}")
	Store.write_json(CompTranslations.dir().path_join("other-name.json"), _pack("real-name", ["x"], {"spell": {"a": {"name": "A", "en": "A"}}}))
	CompTranslations.reload_packs()
	eq(CompTranslations.packs().size(), 2, "reload keeps the two valid packs")
	eq(CompTranslations.load_errors().size(), 2, "two load errors")
	DirAccess.remove_absolute(CompTranslations.dir().path_join("broken.json"))
	DirAccess.remove_absolute(CompTranslations.dir().path_join("other-name.json"))
	# enable / disable survives a reload
	eq(CompTranslations.set_enabled("my-own", false), "", "disable")
	CompTranslations.reload_packs()
	eq(bool(CompTranslations.get_pack("my-own")["enabled"]), false, "disabled after reload")
	eq(CompTranslations.set_enabled("nope", true), CompTranslations.ERROR_TEXTS[10], "enable unknown")
	eq(CompTranslations.remove_pack("my-own"), "", "remove")
	check(not FileAccess.file_exists(CompTranslations.dir().path_join("my-own.json")), "file removed")
	eq(CompTranslations.packs().size(), 1, "one pack left")
	eq(CompTranslations.remove_pack("my-own"), CompTranslations.ERROR_TEXTS[10], "remove twice")


func _test_lookup() -> void:
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Acid Arrow"), "Säurepfeil", "name by system")
	eq(CompTranslations.translated_name("dnd5e-2024", "spell", "Acid Arrow"), "", "other system: none")
	eq(CompTranslations.translated_name("", "spell", "Acid Arrow"), "", "no system: none")
	eq(CompTranslations.translated_name("dnd5e-2014", "monster", "Acid Arrow"), "", "other type: none")
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Tasha’s Hideous Laughter"), "Tashas fürchterliches Gelächter", "curly apostrophe")
	eq(CompTranslations.translated_name("dnd5e-2014", "magic_item", "Bag of Holding"), "Nimmervoller Beutel", "alias magic_item -> item")
	eq(CompTranslations.translated_name("dnd5e-2014", "monster", "Adult Red Dragon"), "Ausgewachsener roter Drache", "sorted words")
	var l := CompTranslations.lookup("dnd5e-2014", "spell", "acid arrow")
	eq(str(l.get("name", "")), "Säurepfeil", "lookup is case-insensitive")
	eq(str(l.get("pack", "")), "test-official-de", "lookup names the pack")
	l["name"] = "changed"
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Acid Arrow"), "Säurepfeil", "lookup returns a copy")
	eq(CompTranslations.lookup("dnd5e-2014", "spell", "Fireball"), {}, "unknown name")
	# an item pack also serves magic items and the other way round
	eq(CompTranslations.save_pack(_pack("magic", ["dnd5e-2024"], {"magic_item": {"r": {"name": "Ring", "en": "Ring of Warmth"}}})), "", "save magic")
	eq(CompTranslations.translated_name("dnd5e-2024", "item", "Ring of Warmth"), "Ring", "alias item -> magic_item")
	eq(CompTranslations.translated_name("dnd5e-2014", "item", "Ring of Warmth"), "", "magic pack only for 2024")
	# switches
	App.set_setting(CompTranslations.SETTING, false)
	eq(CompTranslations.enabled(), false, "global switch off")
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Acid Arrow"), "", "global switch off: none")
	App.set_setting(CompTranslations.SETTING, true)
	CompTranslations.set_enabled("test-official-de", false)
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Acid Arrow"), "", "pack off: none")
	CompTranslations.set_enabled("test-official-de", true)
	CompTranslations.remove_pack("magic")


func _spell_entry() -> Dictionary:
	return {"id": "srd:spell:acid-arrow", "source": "srd", "system": "dnd5e-2014", "type": "spell", "name": "Acid Arrow",
		"name_local": null, "summary": "Level 2 evocation", "tags": ["level:2"], "num": 2.0,
		"data": {"level": 2, "range": "90 feet"}, "body_md": "A shimmering green arrow streaks toward a target.", "license": "CC-BY-4.0"}


func _test_apply_spell() -> void:
	var e := _spell_entry()
	var before := e.duplicate(true)
	var t := CompTranslations.apply(e, "", CompTranslations.NO_CAMPAIGN)
	eq(e, before, "the entry itself is not changed")
	eq(str(t["name"]), "Säurepfeil", "name translated")
	eq(str(t["name_en"]), "Acid Arrow", "original name kept")
	eq(str(t["body_md"]), "Ein Pfeil schießt auf ein Ziel in bis zu 90 ft Entfernung.", "body translated, metres converted")
	eq(t["data"], e["data"], "values stay")
	eq(t["num"], 2.0, "num stays")
	var tr: Dictionary = t["tr"]
	eq(str(tr["pack"]), "test-official-de", "tr.pack")
	eq(str(tr["pack_name"]), "Pack test-official-de", "tr.pack_name")
	eq(str(tr["license"]), "CC-BY-4.0", "tr.license")
	eq(str(tr["attribution"]), "Test attribution", "tr.attribution")
	eq(str(tr["url"]), "https://example.test/saeurepfeil", "tr.url")
	eq(str(tr["subtitle"]), "Grad 2, Hervorrufung", "tr.subtitle")
	eq(tr["facts"], [["Zeitaufwand", "1 Aktion"], ["Reichweite", "90 ft"]], "facts converted")
	eq(str((tr["original"] as Dictionary)["body_md"]), str(e["body_md"]), "original body kept")
	eq(str((tr["original"] as Dictionary)["name"]), "Acid Arrow", "original name in tr")
	# system given explicitly wins over the entry's
	check(not CompTranslations.apply(e, "dnd5e-2024").has("tr"), "explicit other system: unchanged")
	# no translation: the entry unchanged
	var fb := _spell_entry()
	fb["name"] = "Fireball"
	var u := CompTranslations.apply(fb)
	check(not u.has("tr") and str(u["name"]) == "Fireball", "no counterpart: unchanged")
	var e24 := _spell_entry()
	e24["system"] = "dnd5e-2024"
	check(not CompTranslations.apply(e24).has("tr"), "2024 entry not touched by a 2014 pack")
	# a translation without body keeps the English body
	var tl := _spell_entry()
	tl["name"] = "Tasha's Hideous Laughter"
	tl["body_md"] = "English body"
	eq(str(CompTranslations.apply(tl)["body_md"]), "English body", "no German body: English kept")


func _monster_entry(name: String = "Aboleth") -> Dictionary:
	return {"id": "srd:monster:aboleth", "source": "srd", "system": "dnd5e-2014", "type": "monster", "name": name,
		"body_md": "", "data": {"cr": "10", "hp": 135,
			"traits": [{"name": "Amphibious", "desc": "Breathes air and water."},
				{"name": "Mucous Cloud", "desc": "While underwater ..."},
				{"name": "Probing Telepathy", "desc": "..."}],
			"actions": [
				{"name": "Tentacle", "desc": "Melee, reach 10 ft.", "kind": "action"},
				{"name": "Multiattack", "desc": "Three tentacle attacks.", "kind": "action"},
				{"name": "Tail", "desc": "Melee, reach 10 ft.", "kind": "action"},
				{"name": "Fire Breath (Recharge 5–6)", "desc": "60-foot cone.", "kind": "action"},
				{"name": "Detect", "desc": "Perception check.", "kind": "legendary"},
				{"name": "Lash", "desc": "Bonus.", "kind": "bonus"},
			]}}


func _test_apply_monster() -> void:
	var e := _monster_entry()
	var t := CompTranslations.apply(e, "", CompTranslations.NO_CAMPAIGN)
	var tr_traits: Array = t["data"]["traits"]
	eq(str(tr_traits[0]["name"]), "Amphibisch", "trait by en name")
	eq(str(tr_traits[0]["desc"]), "Kann Luft und Wasser atmen.", "trait desc")
	eq(str(tr_traits[1]["name"]), "Mucous Cloud", "traits: counts differ, no position match")
	var acts: Array = t["data"]["actions"]
	eq(str(acts[1]["name"]), "Mehrfachangriff", "action by en name, other position")
	eq(str(acts[0]["name"]), "Tentakel", "action by position within kind")
	eq(str(acts[0]["desc"]), "Nahkampf, Reichweite 10 ft.", "action desc distance converted")
	eq(str(acts[2]["name"]), "Schwanz", "second by position")
	eq(str(acts[3]["name"]), "Feuerodem", "en name matches without the recharge part")
	eq(str(acts[3]["desc"]), "Kegel von 60 ft.", "18 m -> 60 ft")
	eq(str(acts[3]["kind"]), "action", "kind kept")
	eq(str(acts[4]["name"]), "Entdecken", "legendary by position")
	eq(str(acts[5]["name"]), "Lash", "bonus without counterpart stays English")
	eq((t["tr"] as Dictionary)["matched"], {"traits": [1, 3], "actions": [5, 6]}, "matched counts")
	var orig: Dictionary = (t["tr"] as Dictionary)["original"]
	eq(str((orig["actions"] as Array)[0]["name"]), "Tentacle", "original actions kept")
	eq(str((orig["traits"] as Array)[0]["name"]), "Amphibious", "original traits kept")
	eq(str(e["data"]["actions"][0]["name"]), "Tentacle", "source entry untouched")
	eq(int(t["data"]["hp"]), 135, "values stay")
	# equal trait counts: by position
	var e2 := _monster_entry()
	(e2["data"]["traits"] as Array).remove_at(2)
	var t2 := CompTranslations.apply(e2, "", CompTranslations.NO_CAMPAIGN)
	eq(str(t2["data"]["traits"][1]["name"]), "Schleimige Membran", "trait by position when counts are equal")
	# actions without any kind in the pack: position over the whole list when counts are equal
	CompTranslations.save_pack(_pack("nokind", ["x-sys"], {"monster": {"g": {"name": "Goblin DE", "en": "Goblin",
		"actions": [{"name": "Krummsäbel", "desc": "a"}, {"name": "Rückzug", "desc": "b"}]}}}))
	var g := {"system": "x-sys", "type": "monster", "name": "Goblin", "data": {"actions": [
		{"name": "Scimitar", "desc": "x", "kind": "action"}, {"name": "Nimble Escape", "desc": "y", "kind": "bonus"}]}}
	var tg := CompTranslations.apply(g)
	eq([str(tg["data"]["actions"][0]["name"]), str(tg["data"]["actions"][1]["name"])], ["Krummsäbel", "Rückzug"], "no kinds: whole list by position")
	eq(str(tg["data"]["actions"][1]["kind"]), "bonus", "English kind kept")
	CompTranslations.remove_pack("nokind")


## An earlier variant ("Bite (Bat Form)") never takes the slot of a later exact counterpart ("Bite").
func _test_overlay_exact_first() -> void:
	CompTranslations.save_pack(_pack("ov", ["x-sys"], {"monster": {"v": {"name": "Vampir", "en": "Vampire",
		"actions": [{"name": "Biss (Fledermausgestalt)", "desc": "f", "kind": "action", "en": "Bite (Bat Form)"},
			{"name": "Biss", "desc": "b", "kind": "action", "en": "Bite"},
			{"name": "Klaue", "desc": "c", "kind": "action", "en": "Claw"}]}}}))
	var m := {"system": "x-sys", "type": "monster", "name": "Vampire", "data": {"actions": [
		{"name": "Bite", "desc": "x", "kind": "action"}, {"name": "Claw (Recharge 5–6)", "desc": "y", "kind": "action"},
		{"name": "Bite (Bat Form)", "desc": "z", "kind": "action"}]}}
	var acts: Array = CompTranslations.apply(m, "", CompTranslations.NO_CAMPAIGN)["data"]["actions"]
	eq(acts.map(func(a: Dictionary) -> String: return str(a["name"])), ["Biss", "Klaue", "Biss (Fledermausgestalt)"], "exact names first, then without (…)")
	CompTranslations.remove_pack("ov")


## An exact key in any pack beats a looser key in an earlier pack (own files come first).
func _test_find_stages() -> void:
	CompTranslations.save_pack(_pack("aaa-own", ["x-sys"], {"magic_item": {"d": {"name": "Flammenzunge (Dolch)", "en": "Flame Tongue (Dagger)"}}}, {"provider": "file"}))  # i18n-ok
	CompTranslations.save_pack(_pack("zzz-prov", ["x-sys"], {"magic_item": {"f": {"name": "Flammenzunge", "en": "Flame Tongue"}}}))  # i18n-ok
	eq(CompTranslations.packs()[0]["id"], "aaa-own", "own file first in the order")
	eq(CompTranslations.translated_name("x-sys", "magic_item", "Flame Tongue"), "Flammenzunge", "exact key of a later pack wins over a fuzzy key of an earlier one")  # i18n-ok
	eq(CompTranslations.translated_name("x-sys", "magic_item", "Flame Tongue (Dagger)"), "Flammenzunge (Dolch)", "exact variant from the own pack")  # i18n-ok
	CompTranslations.remove_pack("aaa-own")
	CompTranslations.remove_pack("zzz-prov")


## Provider packs are srd_only (entries of non-SRD sources keep their own text); own files are not.
func _test_srd_only() -> void:
	eq(bool(CompTranslations.packs()[0]["srd_only"]), true, "provider pack header: srd_only")
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Acid Arrow", false), "", "non-SRD source: provider pack left out")
	check(not CompTranslations.apply(_spell_entry(), "", CompTranslations.NO_CAMPAIGN, false).has("tr"), "apply on a non-SRD entry: unchanged")
	CompTranslations.save_pack(_pack("own-file", ["dnd5e-2014"], {"spell": {"a": {"name": "Eigener Pfeil", "en": "Acid Arrow"}}}, {"provider": "file"}))
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Acid Arrow", false), "Eigener Pfeil", "own file pack applies to every source")
	CompTranslations.remove_pack("own-file")


func _test_distances() -> void:
	var c := func(s: String) -> String: return CompTranslations.convert_distances(s)
	eq(c.call("9 m"), "30 ft", "9 m")
	eq(c.call("1,5 m"), "5 ft", "1,5 m")
	eq(c.call("18 Meter"), "60 ft", "18 Meter")
	eq(c.call("in 36 Metern Entfernung"), "in 120 ft Entfernung", "Metern")
	eq(c.call("Radius von 6 m."), "Radius von 20 ft.", "sentence end")
	eq(c.call("ein 4,5-m-Kegel"), "ein 15-ft-Kegel", "compound")
	eq(c.call("eine 9-Meter-Linie"), "eine 30-ft-Linie", "compound with Meter")
	eq(c.call("9 m"), "30 ft", "non-breaking space")
	eq(c.call("9m weit"), "30 ft weit", "no space")
	eq(c.call("9 bis 18 m"), "30 bis 60 ft", "range with bis")
	eq(c.call("9–18 m"), "30–60 ft", "range with dash")
	eq(c.call("1.500 m"), "5000 ft", "thousands")
	eq(c.call("1 m"), "5 ft", "rounded to 5 ft")
	eq(c.call("100 m"), "335 ft", "nearest 5 ft")
	eq(c.call("Reichweite 3 m. Bonus +4"), "Reichweite 10 ft. Bonus +4", "m. at a sentence end counts as metres")
	for same: String in ["3 Minuten", "10 Min.", "5 mal", "2 km", "10 mm", "3 magische Geschosse", "9 m²", "2W6 m", "Stufe 3", "Treffer: 7 (1W8 + 3)", "3 Meteore"]:
		eq(c.call(same), same, "untouched: " + same)
	eq(c.call("Treffer +4, Reichweite 1,5 m, ein Ziel. 5 (1W6 + 2) Schaden."), "Treffer +4, Reichweite 5 ft, ein Ziel. 5 (1W6 + 2) Schaden.", "attack line")


func _test_campaign_units() -> void:
	var camp := Campaigns.create_campaign("Goblin units")
	camp["settings"]["units"] = {"on": true, "count": 0.5, "one": "goblin", "many": "goblins", "show": {"map": {"gm": "both", "players": "own"}, "sheet": {"gm": "both", "players": "own"}}}
	Campaigns.save_campaign(camp)
	var cid := str(camp["id"])
	eq(CompTranslations.convert_distances("9 m", cid), "3 goblins (30 ft)", "own unit")
	eq(CompTranslations.convert_distances("ein 6-m-Würfel", cid), "ein Würfel (2 goblins (20 ft))", "compound with own unit")
	eq(CompTranslations.convert_distances("9 bis 18 m", cid), "3 goblins (30 ft) bis 6 goblins (60 ft)", "range with own unit")
	var plain := Campaigns.create_campaign("Plain")
	eq(CompTranslations.convert_distances("9 m", str(plain["id"])), "30 ft", "campaign without own unit")
	# current campaign: the one selected in the app
	var old: Variant = App.get_setting("campaigns_selection", {})
	App.set_setting("campaigns_selection", {"campaign_id": cid})
	eq(CompTranslations.current_campaign(), cid, "selected campaign")
	eq(str(CompTranslations.apply(_spell_entry())["body_md"]), "Ein Pfeil schießt auf ein Ziel in bis zu 9 goblins (90 ft) Entfernung.", "apply uses the current campaign")
	eq(str(CompTranslations.apply(_spell_entry(), "", CompTranslations.NO_CAMPAIGN)["body_md"]), "Ein Pfeil schießt auf ein Ziel in bis zu 90 ft Entfernung.", "NO_CAMPAIGN: plain feet")
	App.set_setting("campaigns_selection", {"campaign_id": "gone"})
	eq(CompTranslations.current_campaign(), "", "unknown selected campaign")
	App.set_setting("campaigns_selection", old)
	Campaigns.delete_campaign(cid)
	Campaigns.delete_campaign(str(plain["id"]))


func _test_install_file() -> void:
	# leftovers of the former website loaders are no packs and go away on reload
	Store.write_json(CompTranslations.dir().path_join("old-loader-de.partial.json"), {"format": 1, "resume": {}})
	CompTranslations.reload_packs()
	check(not FileAccess.file_exists(CompTranslations.dir().path_join("old-loader-de.partial.json")), "leftover .partial.json removed on reload")
	eq(CompTranslations.load_errors(), {}, "a leftover is no load error")
	var path := App.ws("install-me.json")
	var p := _spell_pack()
	p.erase("provider")
	p["version"] = "2.0.0"
	p["attribution"] = "Text: Example (CC BY 4.0), https://example.test/a."
	p["license"] = "CC-BY-4.0"
	Store.write_json(path, p)
	var r := CompTranslations.install_file(path)
	check(bool(r["ok"]) and str(r["id"]) == "test-official-de" and not bool(r["replaced"]), "install_file: %s" % r)
	var h: Dictionary = CompTranslations.packs()[0]
	eq([h["provider"], h["version"]], ["file", "2.0.0"], "own file: provider file, version kept")
	eq(bool(h["srd_only"]), false, "own file: not srd_only by default")
	eq(CompTranslations.set_enabled("test-official-de", false), "", "switch off")
	r = CompTranslations.install_file(path, "official")
	check(bool(r["ok"]) and bool(r["replaced"]), "install again replaces")
	h = CompTranslations.packs()[0]
	eq([h["provider"], h["enabled"]], ["official", false], "origin official; the switch is kept")
	var about := CompTranslations.about_text()
	check(about.contains("Pack test-official-de") and about.contains("CC-BY-4.0") and about.contains("Text: Example (CC BY 4.0)"), "about_text: %s" % about)
	# broken files
	Store.write_text(App.ws("broken-pack.json"), "{ not json")
	r = CompTranslations.install_file(App.ws("broken-pack.json"))
	eq([r["ok"], r["error"]], [false, CompTranslations.ERROR_TEXTS[11]], "broken JSON")
	r = CompTranslations.install_file(App.ws("missing-pack.json"))
	eq([r["ok"], r["error"]], [false, CompTranslations.ERROR_TEXTS[11]], "missing file")
	Store.write_json(App.ws("broken-pack.json"), {"format": 1, "id": "x y", "name": "X", "systems": ["a"], "entries": {}})
	r = CompTranslations.install_file(App.ws("broken-pack.json"))
	eq([r["ok"], r["error"]], [false, CompTranslations.ERROR_TEXTS[2]], "invalid id")
	eq(CompTranslations.packs().size(), 1, "broken files install nothing")
	for f: String in ["install-me.json", "broken-pack.json"]:
		DirAccess.remove_absolute(App.ws(f))
	CompTranslations.remove_pack("test-official-de")
	eq(CompTranslations.about_text(), "", "about_text without packs")


## The official pack of the repository validates and installs with its header.
func _test_official_file() -> void:
	var path := ProjectSettings.globalize_path("res://official-packages/compendium-de-srd521.json")
	eq(CompTranslations.validate(CompTranslations.read_file(path)), "", "official pack validates")
	var r := CompTranslations.install_file(path, "official")
	check(bool(r["ok"]) and str(r["id"]) == "de-srd521", "official pack installs: %s" % r)
	var p := CompTranslations.get_pack("de-srd521")
	eq([p.get("provider"), p.get("version"), p.get("language"), p.get("systems"), p.get("srd_only"), p.get("license")],
		["official", "1.0.0", "de", ["dnd5e-2024"], true, "CC-BY-4.0"], "official header")
	eq(p.get("counts"), {"item": 194, "species": 9, "feat": 17, "background": 4, "spell": 339, "monster": 331, "magic_item": 258, "class": 12, "subclass": 12}, "official counts")
	eq(CompTranslations.translated_name("dnd5e-2024", "spell", "Fireball"), "Feuerball", "official: spell")
	eq(CompTranslations.translated_name("dnd5e-2024", "spell", "Fireball", false), "", "official: srd_only")
	eq(CompTranslations.translated_name("dnd5e-2014", "spell", "Fireball"), "", "official: SRD 5.2 only")
	check(CompTranslations.about_text().contains("Wizards of the Coast LLC") and CompTranslations.about_text().contains("Bugbear Lamp"), "official attribution in about_text")
	eq(CompTranslations.remove_pack("de-srd521"), "", "official pack removed")


func _test_versions() -> void:
	for t: Array in [["1.0.1", "1.0.0", true], ["1.10.0", "1.9.2", true], ["1.0.0", "1.0.0", false], ["1.0", "1.0.0", false],
			["0.9.9", "1.0.0", false], ["1.0.0", "", true], ["", "1.0.0", false], ["v2", "1.9", true]]:
		eq(OfficialPacks.is_newer(str(t[0]), str(t[1])), t[2], "is_newer(%s, %s)" % [t[0], t[1]])
