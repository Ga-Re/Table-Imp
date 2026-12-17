extends Node
## Packaged compendium sources (no network): a standalone package (the German SRD 5.2.1 of the repository,
## official-packages/compendium-de-srd521-source.json) installed from a file and over a faked OfficialPacks network –
## index entry, validation, install, the English SRD 5.2 source switched off, search with German and English names,
## get_entry (rules and conditions, attribution, distances in the campaign's unit), Markdown copy, creature notes,
## library items, link window, Play stat block, Settings → About, the sources tab (offer card, Install / Update to /
## Installed, offline), update by version, sha256 check, sync / rebuild refused, removal. Plus CompUnits on its own.
##
##   tools/godot.sh -s res://tools/test.gd -- res://tests/comp_packaged_source_test.gd

const Render := preload("res://compendium/compendium_render.gd")
const SRC_EN := "pkg-test-en"
const PKG := "srd521-de"
const PKG_FILE := "res://official-packages/compendium-de-srd521-source.json"
const DL_URL := "https://example.test/official/compendium-de-srd521-source.json"
## Entries of the small package written for the file install (ids of the real package).
const SUBSET := ["srd521-de:spell:fireball", "srd521-de:monster:goblin-warrior", "srd521-de:condition:prone",
	"srd521-de:condition:exhaustion", "srd521-de:rule:opportunity-attack", "srd521-de:rule:saving-throw",
	"srd521-de:item:longbow", "srd521-de:species:dragonborn"]

var failures := 0
var fx: Dictionary = {}
var _real: Dictionary = {}                                              # the parsed package of the repository
var _net := {"online": true, "index": {}, "files": {}, "calls": []}   # faked OfficialPacks network


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s: got %s, expected %s" % [msg, a, b])


func run() -> void:
	var f: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://tests/compendium_fixtures.json"))
	var p: Variant = JSON.parse_string(FileAccess.get_file_as_string(PKG_FILE))
	check(f is Dictionary and p is Dictionary, "fixtures and package load")
	if not (f is Dictionary and p is Dictionary):
		return
	fx = f
	_real = p
	Compendium.retry_base_sec = 0.0
	_test_units()
	_test_index_entry()
	await _english_source()
	await _test_invalid_files()
	await _test_install_file()
	_test_entries()
	_test_render_and_links()
	_test_distances_in_campaign()
	_test_creature_and_library()
	await _test_guards()
	await _test_official()
	_test_remove()
	_cleanup()
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	print("comp_packaged_source_test: %d failures" % failures)

# ================================================================ CompUnits

func _test_units() -> void:
	var nc := CompUnits.NO_CAMPAIGN
	eq(CompUnits.convert_distances("Reichweite 1,5 m.", nc), "Reichweite 5 ft.", "units: 1,5 m")
	eq(CompUnits.convert_distances("in einer Kugel mit 6 m Radius", nc), "in einer Kugel mit 20 ft Radius", "units: 6 m")
	eq(CompUnits.convert_distances("ein 9-m-Radius", nc), "ein 30-ft-Radius", "units: compound")
	eq(CompUnits.convert_distances("9 bis 18 m", nc), "30 bis 60 ft", "units: range with bis")
	eq(CompUnits.convert_distances("im Abstand von bis zu neun Metern", nc), "im Abstand von bis zu 30 ft", "units: number word")
	eq(CompUnits.convert_distances("Drei Meter hoch", nc), "10 ft hoch", "units: number word at the start")
	eq(CompUnits.convert_distances("Wurfwaffe (Reichweite 6/18), Leicht", nc), "Wurfwaffe (Reichweite 20/60 ft), Leicht", "units: weapon range without unit")
	eq(CompUnits.convert_distances("Fernkampfangriffswurf: +4, Reichweite 24/96 m. Treffer", nc), "Fernkampfangriffswurf: +4, Reichweite 80/320 ft. Treffer", "units: weapon range in m")
	eq(CompUnits.convert_distances("Reichweite 7,5/30", nc), "Reichweite 25/100 ft", "units: decimal weapon range")
	eq(CompUnits.convert_distances("um das 1,5-Fache deiner Erschöpfungsstufe (in Metern) verringert", nc),
		"um das 5-Fache deiner Erschöpfungsstufe (in ft) verringert", "units: exhaustion factor")
	eq(CompUnits.convert_distances("1,6 Kilometer weit, 3 mal, 5 km", nc), "1,6 Kilometer weit, 3 mal, 5 km", "units: km and other numbers stay")
	eq(CompUnits.convert_distances("jeder zusätzliche Meter", nc), "jeder zusätzliche Meter", "units: words without a number stay")  # i18n-ok
	# a second pass changes nothing (the stat block may convert texts get_entry converted already)
	for t: String in ["Reichweite 1,5 m.", "Reichweite 24/96 m", "Wurfwaffe (Reichweite 6/18)", "neun Metern", "ein 9-m-Radius", "9 bis 18 m"]:
		var once := CompUnits.convert_distances(t, nc)
		eq(CompUnits.convert_distances(once, nc), once, "units: idempotent for " + t)
	eq(CompUnits.convert_distances("2 m (5 ft)", nc), "2 m (5 ft)", "units: an own unit in metres with its feet stays")
	check(CompUnits.applies({"distance_unit": "m"}) and not CompUnits.applies({}) and not CompUnits.applies({"distance_unit": "ft"}), "units: applies()")
	var e := {"type": "species", "body_md": "6 m", "data": {"speed": "9 m", "facts": [["Bewegungsrate", "9 m"]],
		"actions": [{"name": "A", "desc": "Reichweite 1,5 m"}], "effects": [{"name": "E", "desc": "1,5 Meter"}], "languages": "Telepathie 36 m"}}
	var c := CompUnits.convert_entry(e, nc)
	eq([c["body_md"], c["data"]["speed"], c["data"]["facts"][0][1], c["data"]["actions"][0]["desc"], c["data"]["effects"][0]["desc"], c["data"]["languages"]],
		["20 ft", "30 ft", "30 ft", "Reichweite 5 ft", "5 ft", "Telepathie 120 ft"], "units: convert_entry fields")
	eq(e["data"]["speed"], "9 m", "units: convert_entry leaves the entry alone")


## The repository's index lists the package (type "compendium_source") with the file's size and sha256; the
## translation pack of before is gone.
func _test_index_entry() -> void:
	var idx: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://official-packages/index.json"))
	var ie: Array = (idx["entries"] as Array).filter(func(e: Dictionary) -> bool: return str(e.get("type", "")) == Compendium.PACKAGE_KIND)
	var bytes := FileAccess.get_file_as_bytes(PKG_FILE)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var sha := ctx.finish().hex_encode()
	check(ie.size() == 1 and str(ie[0]["id"]) == PKG and str(ie[0]["sha256"]) == sha and int(ie[0]["size"]) == bytes.size(),
		"index entry: id, sha256 and size match the file")
	if ie.size() == 1:
		eq([ie[0]["title"], ie[0]["version"], ie[0]["system"], ie[0]["lang"], ie[0]["license"]],
			["SRD 5.2.1 (Deutsch)", str(_real["manifest"]["version"]), "dnd5e-2024", "de", "CC-BY-4.0"], "index entry fields")
		check(str(ie[0]["download"]).ends_with("/official-packages/compendium-de-srd521-source.json"), "download URL")
		check(str(ie[0]["attribution"]) == str(_real["manifest"]["attribution"]), "index attribution = package attribution")
	check(not (idx["entries"] as Array).any(func(e: Dictionary) -> bool: return str(e.get("type", "")) == "compendium_translation"), "no translation pack in the index")
	check(not FileAccess.file_exists("res://official-packages/compendium-de-srd521.json"), "old translation pack file removed")
	var attr := str(_real["manifest"]["attribution"])
	check(attr.contains("„System Reference Document 5.2.1“") and attr.contains("Wizards of the Coast LLC") and attr.contains("CC BY 4.0")
		and attr.contains("Bugbear Lamp (https://bugbearlamp.com)") and attr.contains("Für Table Imp zusammengestellt."), "attribution text")  # i18n-ok
	eq(Compendium.validate_package(_real), "", "the repository's package validates")
	eq((_real["entries"] as Array).size(), 1898, "1898 entries in the package")

# ================================================================ sources

## A small English SRD 5.2 source (Goblin Warrior, Fireball) – switched off when the German package comes.
func _english_source() -> void:
	Store.write_json(App.ws("pkg-monsters.json"), fx["bits_monsters"])
	Store.write_json(App.ws("pkg-spells.json"), fx["bits_spells"])
	var r := Compendium.add_source({"id": SRC_EN, "name": "English SRD test", "system": "dnd5e-2024", "srd": true, "language": "en",
		"license": "CC-BY-4.0", "type": "json_file", "map_preset": "5e_bits", "collections": [
			{"type": "monster", "path": App.ws("pkg-monsters.json")}, {"type": "spell", "path": App.ws("pkg-spells.json")}]})
	check(bool(r["ok"]), "English source added: %s" % r)
	check(await Compendium.sync(SRC_EN), "English source synced")
	eq(_names(Compendium.search("", ["spell"])), ["Fireball"], "English entries before the package")


## A package file with some entries of the real one (same manifest).
func _subset_package(path: String, version: String = "") -> void:
	var p := _real.duplicate()
	p["manifest"] = (_real["manifest"] as Dictionary).duplicate(true)
	if not version.is_empty():
		p["manifest"]["version"] = version
	p["entries"] = (_real["entries"] as Array).filter(func(e: Dictionary) -> bool: return SUBSET.has(str(e["id"])))
	Store.write_json(path, p)


func _test_invalid_files() -> void:
	var bad := App.ws("pkg-bad.json")
	Store.write_text(bad, "{ broken")
	var r: Dictionary = await Compendium.install_package(bad)
	check(not bool(r["ok"]) and str(r["error"]) == I18n.t("The file could not be read."), "broken file refused: %s" % r)
	var cases := [
		[{"format": 1, "kind": "something", "manifest": {"id": "x", "name": "X"}, "entries": [{"type": "spell", "name": "A"}]}, "Not a compendium package."],
		[{"format": 2, "kind": "compendium_source", "manifest": {"id": "x", "name": "X"}, "entries": [{"type": "spell", "name": "A"}]}, "Unsupported compendium package format."],
		[{"format": 1, "kind": "compendium_source", "manifest": {"id": "Bad Id", "name": "X"}, "entries": [{"type": "spell", "name": "A"}]}, "The compendium package has no valid id."],
		[{"format": 1, "kind": "compendium_source", "manifest": {"id": "x", "name": " "}, "entries": [{"type": "spell", "name": "A"}]}, "The compendium package has no name."],
		[{"format": 1, "kind": "compendium_source", "manifest": {"id": "x", "name": "X"}, "entries": []}, "The compendium package contains no entries."],
		[{"format": 1, "kind": "compendium_source", "manifest": {"id": "x", "name": "X"}, "entries": [{"type": "potion", "name": "A"}]}, "The compendium package contains an invalid entry."],
	]
	for c: Array in cases:
		eq(Compendium.validate_package(c[0]), str(c[1]), "validate: " + str(c[1]))
	Store.write_json(bad, cases[5][0])
	r = await Compendium.install_package(bad)
	check(not bool(r["ok"]) and str(r["error"]) == I18n.t("The compendium package contains an invalid entry."), "invalid entry refused")
	# a package must not replace a source that is not a package
	Store.write_json(bad, {"format": 1, "kind": "compendium_source", "manifest": {"id": SRC_EN, "name": "X"}, "entries": [{"type": "spell", "name": "A"}]})
	r = await Compendium.install_package(bad)
	check(not bool(r["ok"]) and str(r["error"]) == I18n.t("A source with the id “%s” that is not a package is installed already.") % SRC_EN, "id of a normal source refused")
	check(not Compendium.is_packaged(SRC_EN) and Compendium.get_source(PKG).is_empty(), "nothing installed")
	DirAccess.remove_absolute(bad)


func _test_install_file() -> void:
	var path := App.ws("pkg-subset.json")
	_subset_package(path)
	var changed := {"n": 0}
	var on_changed := func() -> void: changed["n"] += 1
	Compendium.changed.connect(on_changed)
	var r: Dictionary = await Compendium.install_package(path)
	Compendium.changed.disconnect(on_changed)
	check(bool(r["ok"]) and str(r["id"]) == PKG and not bool(r["replaced"]), "package installed from a file: %s" % r)
	check(int(changed["n"]) >= 1, "changed emitted")
	eq(r.get("twins", []).map(func(t: Dictionary) -> String: return str(t["name"])), ["English SRD test"], "the English SRD 5.2 source is offered as the other choice")
	check(bool(Compendium.get_source(SRC_EN)["enabled"]), "installing alone switches nothing off – the user decides")
	Compendium.choose_active(PKG, "both")
	check(bool(Compendium.get_source(SRC_EN)["enabled"]) and bool(Compendium.get_source(PKG)["enabled"]), "choice 'both': both stay on")
	Compendium.choose_active(PKG, "other")
	check(bool(Compendium.get_source(SRC_EN)["enabled"]) and not bool(Compendium.get_source(PKG)["enabled"]), "choice 'other': the package is off")
	Compendium.set_source_enabled(PKG, true)
	Compendium.choose_active(PKG, "package")
	check(not bool(Compendium.get_source(SRC_EN)["enabled"]) and not Compendium.get_source(SRC_EN)["counts"].is_empty(), "choice 'package': English source switched off, not deleted")
	var s := Compendium.get_source(PKG)
	eq([s["type"], s["provider"], s["package_version"], s["language"], s["system"], s["enabled"], s["packaged"], s["stale"]],
		["packaged", "file", "1.0.0", "de", "dnd5e-2024", true, true, false], "installed source")
	eq(int(s["count"]), SUBSET.size(), "all subset entries in the index")
	check(FileAccess.file_exists(App.ws("compendium", "sources", PKG + ".json")) and FileAccess.file_exists(App.ws("compendium", "cache", PKG, "index.json")),
		"manifest and cache written")
	check(Compendium.is_srd_source(PKG) and Compendium.is_packaged(PKG), "SRD + packaged")
	eq(Compendium.source_description(s), str(_real["manifest"]["description"].get(I18n.language, _real["manifest"]["description"]["en"])), "description in the interface language")
	# re-enable stays possible; an update does not switch it off again
	Compendium.set_source_enabled(SRC_EN, true)
	r = await Compendium.install_package(path)
	check(bool(r["ok"]) and bool(r["replaced"]) and (r["twins"] as Array).is_empty(), "an update asks nothing and switches nothing off")
	check(bool(Compendium.get_source(SRC_EN)["enabled"]), "English source stays on after the update")
	eq(_names(Compendium.search("fireball", ["spell"])), ["Feuerball", "Fireball"], "both sources on: German and English entry")
	Compendium.set_source_enabled(SRC_EN, false)
	# reload from disk keeps everything
	Compendium.reload()
	eq(Compendium.count([], {"source": PKG}), SUBSET.size(), "index after a reload")


func _test_entries() -> void:
	eq(_names(Compendium.search("feuerb")), ["Feuerball"], "German search")
	eq(_names(Compendium.search("fireball")), ["Feuerball"], "English name search")
	eq(_names(Compendium.search("goblin war")), ["Goblinkrieger"], "English monster name")
	var row := Compendium.get_row("srd521-de:spell:fireball")
	eq([row.get("name"), row.get("name_en"), row.get("srd"), row.get("system")], ["Feuerball", "Fireball", true, "dnd5e-2024"], "row fields")
	check(not row.has("translated"), "no translation flag any more")
	eq(Compendium.type_counts({"source": PKG}).get("rule", 0), 2, "rules present")
	eq(Compendium.type_counts({"source": PKG}).get("condition", 0), 2, "conditions present")
	var prone := Compendium.get_entry("srd521-de:condition:prone")
	eq(prone.get("name"), "Liegend", "condition name")
	var eff: Array = prone["data"].get("effects", [])
	check(eff.size() == 2 and str(eff[1]["desc"]).contains("5 ft"), "condition effects, distance converted: %s" % [eff])
	eq(Compendium.get_entry("srd521-de:rule:opportunity-attack").get("name"), "Gelegenheitsangriff", "rule entry")
	var ex := Compendium.get_entry("srd521-de:condition:exhaustion")
	check(str((ex["data"]["effects"] as Array)[2]["desc"]).contains("5-Fache") and str(ex["body_md"]).contains("(in ft)"), "exhaustion factor converted")
	var fb := Compendium.get_entry("srd521-de:spell:fireball")
	var at: Dictionary = fb.get("attr", {})
	eq([at.get("source"), at.get("name"), at.get("license"), at.get("url")], [PKG, "SRD 5.2.1 (Deutsch)", "CC-BY-4.0", "https://bugbearlamp.com/spell/fireball"], "entry attr")
	check(str(at.get("attribution", "")).contains("Bugbear Lamp"), "attr attribution")
	check(str(fb["body_md"]).contains("20 ft") and not str(fb["body_md"]).contains("sechs Metern"), "body: number word converted")
	var facts: Array = fb["data"]["facts"]
	check(facts.any(func(f: Array) -> bool: return str(f[1]) == "150 ft"), "facts converted: %s" % [facts])
	var raw := Compendium.get_entry("srd521-de:spell:fireball", {"raw": true})
	check(not raw.has("attr") and str(raw["body_md"]).contains("sechs Metern"), "raw: as cached")
	var bow := Compendium.get_entry("srd521-de:item:longbow")
	check(str(bow["data"]["properties"]).contains("Reichweite 150/600 ft"), "weapon range converted: %s" % bow["data"]["properties"])
	var db := Compendium.get_entry("srd521-de:species:dragonborn")
	eq(db["data"]["speed"], "30 ft", "species speed converted")
	check(Compendium.uses_units("srd521-de:spell:fireball") and not Compendium.uses_units(_en_id("Fireball")), "uses_units")
	check(not Compendium.get_entry(_en_id("Fireball")).has("attr"), "no attr for the English source")


func _test_render_and_links() -> void:
	var fb := Compendium.get_entry("srd521-de:spell:fireball")
	var src := Compendium.get_source(PKG)
	var md := Render.markdown(fb, src, true)
	check(md.contains("# Feuerball") and md.contains("*Grad 3 Hervorrufung*") and md.contains("**Wirkzeit:** Aktion"), "Markdown: German type line and facts")
	check(md.contains("Wizards of the Coast LLC") and md.contains("Bugbear Lamp") and md.contains("CC-BY-4.0"), "Markdown copy carries the attribution")
	check(not md.contains("**Classes:**") and not md.contains("Sorcerer"), "Markdown: no English code values")
	var amd := Render.attribution_md(fb)
	check(amd.contains("SRD 5.2.1 (Deutsch)") and amd.contains("CC-BY-4.0") and amd.contains("https://bugbearlamp.com/spell/fireball") and amd.contains("Bugbear Lamp"), "attribution_md")
	var abb := Render.attribution_bb(fb)
	check(abb.contains("[url=https://bugbearlamp.com]") and abb.contains("[url=https://creativecommons.org/licenses/by/4.0/legalcode]"), "attribution_bb with links")
	eq(Render.attribution_md(Compendium.get_entry(_en_id("Fireball"))), "", "no attribution footer for the English source")
	var rule_md := Render.markdown(Compendium.get_entry("srd521-de:rule:saving-throw"), src)
	check(rule_md.contains("Glossar") and not rule_md.contains("glossary"), "rule page without the chapter key: %s" % rule_md.left(120))
	var link := AppLinks.resolve(AppLinks.href("cmp", "srd521-de:spell:fireball"))
	check(str(link.get("md", "")).contains("Bugbear Lamp"), "link window: attribution")
	var sb := PlayPanel.stat_block_md("", "srd521-de:monster:goblin-warrior", "")
	check(sb.contains("Bugbear Lamp") and sb.contains("CC-BY-4.0"), "Play stat block: attribution")


## Texts shown for a campaign use its units; what is stored (library creatures, docs for tokens) keeps feet.
func _test_distances_in_campaign() -> void:
	var c := Campaigns.create_campaign("Goblin units")
	c["settings"]["units"] = {"on": true, "count": 0.5, "one": "goblin", "many": "goblins", "show": {"map": {"gm": "both", "players": "both"}, "sheet": {"gm": "both", "players": "both"}}}
	Campaigns.save_campaign(c)
	var cid := str(c["id"])
	var old_sel: Variant = App.get_setting("campaigns_selection", {})
	App.set_setting("campaigns_selection", {"campaign_id": cid})
	eq(CompUnits.current_campaign(), cid, "units: selected campaign is the current one")
	var gid := "srd521-de:monster:goblin-warrior"
	var acts: Array = Compendium.get_entry(gid)["data"]["actions"]
	check(str(acts[0]["desc"]).contains("goblin") and str(acts[0]["desc"]).contains("5 ft"), "shown entry uses the campaign unit: %s" % acts[0]["desc"])
	check(str(acts[1]["desc"]).contains("goblins (80 ft)/"), "weapon range in the campaign unit: %s" % acts[1]["desc"])
	var plain: Array = Compendium.get_entry(gid, {"cid": CompUnits.NO_CAMPAIGN})["data"]["actions"]
	check(str(plain[0]["desc"]).contains("Reichweite 5 ft") and not str(plain[0]["desc"]).contains("goblin"), "NO_CAMPAIGN: plain feet")
	eq(CompUnits.convert_distances("9 m"), "3 goblins (30 ft)", "convert_distances with cid \"\" = current campaign")
	# list rows: the summary in the campaign unit too; casting time and higher levels converted
	var fb := Compendium.get_row("srd521-de:spell:fireball")
	check(str(fb.get("summary", "")).contains("45 m"), "package summary in metres: %s" % fb.get("summary", ""))
	check(Compendium.row_summary(fb).contains("goblins (150 ft)") and not Compendium.row_summary(fb).contains("45 m"), "row_summary in the campaign unit: %s" % Compendium.row_summary(fb))
	var ff := CompUnits.convert_entry({"type": "spell", "data": {"casting_time": "Reaktion, im Abstand von bis zu 18 Metern", "higher_level": "Der Radius wächst um 3 m."}}, CompUnits.NO_CAMPAIGN)   # i18n-ok
	eq([ff["data"]["casting_time"], ff["data"]["higher_level"]], ["Reaktion, im Abstand von bis zu 60 ft", "Der Radius wächst um 10 ft."], "casting time and higher levels converted")   # i18n-ok
	var en_row := {"id": "x:spell:y", "summary": "Level 1 · 9 m"}
	eq(Compendium.row_summary(en_row), "Level 1 · 9 m", "row_summary leaves other sources alone")
	var cd := EnemyDB.creature_doc("cmp:" + gid)
	check(str((cd.get("actions", [{}]) as Array)[0].get("desc", "")).contains("5 ft") and not str(cd["actions"][0]["desc"]).contains("goblin"),
		"EnemyDB.creature_doc keeps plain feet")
	var lib := get_node_or_null("/root/Library")
	if lib != null:
		var item := Compendium.add_to_library(gid)
		var doc: Dictionary = lib.call("load_doc", str(item.get("id", "")))
		var da: Array = doc.get("actions", [])
		check(not da.is_empty() and str(da[0]["desc"]).contains("5 ft") and not str(da[0]["desc"]).contains("goblin"), "library creature keeps plain feet")
		lib.call("delete_item", str(item.get("id", "")))
	App.set_setting("campaigns_selection", old_sel)
	Campaigns.delete_campaign(cid)


func _test_creature_and_library() -> void:
	var gid := "srd521-de:monster:goblin-warrior"
	var c := Compendium.to_creature(Compendium.get_entry(gid, {"cid": CompUnits.NO_CAMPAIGN}))
	eq([c["name"], c["ac"], c["hp"]], ["Goblinkrieger", 15, 10], "creature: German name, values")
	eq((c["actions"] as Array)[0]["name"], "Krummsäbel", "creature: German action")  # i18n-ok
	check(str(c["notes"]).contains("Bugbear Lamp") and str(c["notes"]).contains("Wizards of the Coast LLC"), "creature notes carry the attribution")
	var lib := get_node_or_null("/root/Library")
	if lib == null:
		check(false, "Library autoload missing")
		return
	var item := Compendium.add_to_library(gid)
	eq(str(item.get("name", "")), "Goblinkrieger", "library item: German name")
	var src: Dictionary = item.get("source", {})
	check(str(src.get("attribution", "")).contains("Bugbear Lamp") and str(src.get("license", "")) == "CC-BY-4.0", "library item: attribution + licence: %s" % src)
	check(str(lib.call("load_doc", str(item.get("id", ""))).get("notes", "")).contains("Bugbear Lamp"), "stored creature notes carry the attribution")
	eq(Compendium.library_item_for(gid), str(item.get("id", "?")), "library_item_for")
	lib.call("delete_item", str(item["id"]))
	var recs := EnemyDB.filter(EnemyDB.records(), {"text": "goblin war", "source": "compendium"})
	eq(recs.map(func(r: Dictionary) -> String: return str(r["name"])), ["Goblinkrieger"], "enemies filter: English name")


## Nothing to download or rebuild for a package; the language rebuild leaves it alone.
func _test_guards() -> void:
	var finished := {"ok": true}
	var on_fin := func(id: String, ok: bool, _m: String) -> void:
		if id == PKG:
			finished["ok"] = ok
	Compendium.sync_finished.connect(on_fin)
	check(not await Compendium.sync(PKG), "sync refused")
	Compendium.sync_finished.disconnect(on_fin)
	check(not bool(finished["ok"]) and str(Compendium.last_sync_result(PKG).get("message", "")) == tr("This source comes from a package. Install the package again to update or repair it."), "sync result explains")
	check(not await Compendium.renormalize(PKG), "rebuild refused")
	Compendium.call("_rebuild_outdated")
	check(not Compendium.is_syncing(PKG), "language rebuild skips the package")
	eq(Compendium.count([], {"source": PKG}), SUBSET.size(), "entries untouched")

# ================================================================ official package (faked repository)

func _fake_net(url: String, _opts: Dictionary) -> Dictionary:
	await get_tree().process_frame
	(_net["calls"] as Array).append(url)
	if not bool(_net["online"]):
		return {"ok": false, "code": 0, "body": PackedByteArray(), "error": "offline"}
	if url == OfficialPacks.INDEX_URL:
		return {"ok": true, "code": 200, "body": JSON.stringify(_net["index"]).to_utf8_buffer()}
	if (_net["files"] as Dictionary).has(url):
		return {"ok": true, "code": 200, "body": _net["files"][url]}
	return {"ok": false, "code": 404, "body": PackedByteArray()}


## The repository's index entry of the package pointing at the fake URL, serving `bytes` (with their sha256).
func _serve(version: String, bytes: PackedByteArray) -> Dictionary:
	var idx: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://official-packages/index.json"))
	var entry: Dictionary = {}
	for e: Variant in (idx as Dictionary)["entries"]:
		if str((e as Dictionary).get("type", "")) == Compendium.PACKAGE_KIND:
			entry = (e as Dictionary).duplicate(true)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	entry["version"] = version
	entry["download"] = DL_URL
	entry["sha256"] = ctx.finish().hex_encode()
	entry["size"] = bytes.size()
	_net["index"] = {"format": 1, "entries": [{"type": "look", "id": "x", "title": "X"}, entry]}
	_net["files"] = {DL_URL: bytes}
	OfficialPacks.reset()
	return entry


func _bytes(version: String) -> PackedByteArray:
	if version == str(_real["manifest"]["version"]):
		return FileAccess.get_file_as_bytes(PKG_FILE)
	var p := _real.duplicate()
	p["manifest"] = (_real["manifest"] as Dictionary).duplicate(true)
	p["manifest"]["version"] = version
	return JSON.stringify(p).to_utf8_buffer()


func _test_official() -> void:
	OfficialPacks.fetch_override = _fake_net
	# offline: no offers, the sources tab says so
	_net["online"] = false
	OfficialPacks.reset()
	eq(await Compendium.official_packages(), [], "offline: no offers")
	var view := await _view({"tab": "sources"})
	check(_labels(view.get("_sources_box")).has(tr("The list of compendium packages could not be loaded. Check the internet connection; you can still install a package file.")), "offline message")
	check(_buttons(view.get("_sources_box")).has(tr("Try again")) and _buttons(view.get("_sources_box")).has(tr("Install from file …")), "Try again + Install from file")
	_net["online"] = true
	var entry := _serve("1.0.0", _bytes("1.0.0"))
	# the file-installed package of the same id: the offer asks before it replaces it
	var offers: Array = await Compendium.official_packages()
	check(offers.size() == 1 and bool(offers[0]["own"]) and str(offers[0]["installed"]) == "1.0.0" and not bool(offers[0]["update"]), "offer over a file package: own")
	# Settings → About lives all run: it must follow installs
	var sv: Control = (load("res://app/views/settings_view.gd") as GDScript).new()
	get_tree().root.add_child(sv)
	await _frames(2)
	var about_rt: RichTextLabel = sv.get("_licenses_rt")
	check(about_rt != null and about_rt.text.contains("Bugbear Lamp") and about_rt.text.contains("SRD 5.2.1 (Deutsch)"), "About names the installed package")
	check(not sv.find_children("*", "CheckButton", true, false).any(func(b: Node) -> bool: return (b as CheckButton).text.contains("compendium")), "no translation switch in the settings")
	Compendium.remove_source(PKG)
	await _frames(1)
	check(not about_rt.text.contains("Bugbear Lamp"), "About: package paragraph gone after the removal")
	# the sources tab: offer card with Install
	Compendium.set_source_enabled(SRC_EN, true)
	view.call("open", {"tab": "sources"})
	view.set("_pkg_state", "")
	view.set("_sources_dirty", true)
	view.call("_refresh_if_needed")
	for i in 30:
		await get_tree().process_frame
		if _buttons(view.get("_sources_box")).has(tr("Install")):
			break
	var box: Node = view.get("_sources_box")
	check(_buttons(box).has(tr("Install")), "offer card: Install: %s" % [_buttons(box)])
	check(_labels(box).has("SRD 5.2.1 (Deutsch)") and _labels(box).any(func(t: String) -> bool: return t.contains(Compendium.type_label("rule", true))), "offer card: title and counts")
	check(box.find_children("*", "RichTextLabel", true, false).any(func(r: Node) -> bool:
		return (r as RichTextLabel).text.contains("[url=https://creativecommons.org/licenses/by/4.0/legalcode]")), "offer card: full attribution with links")
	# a damaged download is refused
	_net["files"] = {DL_URL: "garbage".to_utf8_buffer()}
	var bad: Dictionary = await Compendium.install_official_package(entry)
	check(not bool(bad["ok"]) and str(bad["error"]) == I18n.t("The downloaded package is damaged. Please try again."), "sha256 checked: %s" % bad)
	check(Compendium.get_source(PKG).is_empty(), "nothing installed from a damaged download")
	_net["files"] = {DL_URL: _bytes("1.0.0")}
	# install through the card
	var t0 := Time.get_ticks_msec()
	await view.call("_install_offer", (view.get("_pkg_offers") as Array)[0])
	print("  full package installed in %d ms" % (Time.get_ticks_msec() - t0))
	var s := Compendium.get_source(PKG)
	eq([s.get("provider"), s.get("package_version"), s.get("count")], ["official", "1.0.0", 1898], "official package installed with all entries")
	check(bool(Compendium.get_source(SRC_EN)["enabled"]), "installing through the card switches nothing off by itself")
	var ask: AcceptDialog = null
	for w in view.get_window().get_children():
		if w is AcceptDialog and (w as AcceptDialog).title == tr("Which compendium should be active?"):
			ask = w
	check(ask != null, "the user is asked which compendium should be active")
	if ask != null:
		ask.confirmed.emit()             # "Only SRD 5.2.1 (Deutsch)"
	check(not bool(Compendium.get_source(SRC_EN)["enabled"]), "choosing the German package switches the English source off")
	check(not FileAccess.file_exists(OfficialPacks.cache_dir().path_join(DL_URL.get_file())), "downloaded file removed")
	var counts: Dictionary = s.get("counts", {})
	eq([counts.get("rule"), counts.get("condition"), counts.get("spell"), counts.get("monster")], [166, 15, 339, 331], "counts per type")
	eq(_names(Compendium.search("säurepf", ["spell"])), ["Säurepfeil"], "full package: German search")  # i18n-ok
	eq(_names(Compendium.search("acid arrow", ["spell"])), ["Säurepfeil"], "full package: English search")  # i18n-ok
	eq(Compendium.get_entry("srd521-de:condition:stunned").get("name"), "Betäubt", "full package: condition")  # i18n-ok
	await _frames(3)
	check(_buttons(view.get("_sources_box")).has(tr("Installed")), "offer card: Installed after the install")
	# every entry renders
	var broken := 0
	for r: Dictionary in Compendium.search("", [], 0, {"source": PKG}):
		var e := Compendium.get_entry(str(r["id"]))
		if e.is_empty() or Render.markdown(e, s, true).is_empty() or Render.attribution_md(e).is_empty():
			broken += 1
	eq(broken, 0, "all 1898 entries render with their attribution")
	# a newer version: "Update to 1.1.0" on the installed card; the update keeps the switch
	Compendium.set_source_enabled(PKG, false)
	entry = _serve("1.1.0", _bytes("1.1.0"))
	view.set("_pkg_state", "")
	view.set("_sources_dirty", true)
	view.call("_refresh_if_needed")
	for i in 30:
		await get_tree().process_frame
		if _buttons(view.get("_sources_box")).has(tr("Update to %s") % "1.1.0"):
			break
	check(_buttons(view.get("_sources_box")).count(tr("Update to %s") % "1.1.0") == 2, "Update to 1.1.0 on the offer and the installed card: %s" % [_buttons(view.get("_sources_box"))])
	var r2: Dictionary = await Compendium.install_official_package(entry)
	check(bool(r2["ok"]) and bool(r2["replaced"]), "updated")
	eq([Compendium.get_source(PKG).get("package_version"), Compendium.get_source(PKG).get("enabled")], ["1.1.0", false], "version 1.1.0, still switched off")
	Compendium.set_source_enabled(PKG, true)
	# the detail pane: package + licence line, never cut off, attribution below
	view.call("open", {"entry_id": "srd521-de:spell:fireball"})
	await _frames(4)
	var sl := view.get("_src_line") as Label
	var al := view.get("_attribution") as Label
	check(sl.visible and sl.text.contains("SRD 5.2.1 (Deutsch)") and sl.text.contains("CC-BY-4.0") and sl.max_lines_visible < 0, "detail pane: source line: %s" % sl.text)
	check(al.visible and al.text.contains("Bugbear Lamp") and sl.tooltip_text.contains("legalcode"), "detail pane: attribution, whole text in the tooltip")
	check(not _buttons(view.get("_actions")).has(tr("Original")), "no Original button")
	view.queue_free()
	sv.queue_free()
	await _frames(1)


func _test_remove() -> void:
	check(not bool(Compendium.get_source(SRC_EN)["enabled"]) and Compendium.switched_off_by(PKG) == [SRC_EN], "the package remembers what it switched off")
	Compendium.remove_source(PKG)
	check(bool(Compendium.get_source(SRC_EN)["enabled"]), "removing the package switches the English source on again")
	check(Compendium.get_source(PKG).is_empty() and Compendium.get_row("srd521-de:spell:fireball").is_empty(), "package removed")
	check(not DirAccess.dir_exists_absolute(App.ws("compendium", "cache", PKG)), "its cache removed")
	eq(Compendium.about_text(), "", "About: no package paragraph")

# ================================================================ helpers

func _view(args: Dictionary) -> Control:
	var v: Control = (load("res://compendium/compendium_view.gd") as GDScript).new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(v)
	v.call("open", args)
	for i in 20:
		await get_tree().process_frame
		if str(v.get("_pkg_state")) in ["ok", "offline"]:
			break
	await _frames(2)
	return v


func _names(rows: Array) -> Array:
	return rows.map(func(r: Dictionary) -> String: return str(r["name"]))


func _en_id(name: String) -> String:
	for r in Compendium.search("", [], 0, {"source": SRC_EN}):
		if str(r["name"]) == name:
			return str(r["id"])
	return ""


func _buttons(n: Node) -> Array:
	return n.find_children("*", "Button", true, false).map(func(b: Node) -> String: return (b as Button).text)


func _labels(n: Node) -> Array:
	return n.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


## The runner shares one workspace between test scripts: leave nothing behind.
func _cleanup() -> void:
	Compendium.remove_source(PKG)
	Compendium.remove_source(SRC_EN)
	for fn: String in ["pkg-monsters.json", "pkg-spells.json", "pkg-subset.json", "pkg-bad.json"]:
		if FileAccess.file_exists(App.ws(fn)):
			DirAccess.remove_absolute(App.ws(fn))
	check(Compendium.sources().is_empty(), "clean workspace after the test")
