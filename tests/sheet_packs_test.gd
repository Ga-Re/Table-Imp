extends Node
## Sheet template packages (design 4.7, P7): the content area "sheets" in .timp packages, SheetPacks (install, atomic
## update, remove, export), bundled rule sets, ids kept (clash → skipped, no copies), character export / import / update
## with the sheet, and the marketplace category "Character sheets".
##   DMC_WORKSPACE=<fresh folder> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_packs_test.gd

const FIX := "res://tests/fixtures/sheets/template_pkg/"
const MINI := "res://tests/fixtures/sheets/rules_mini_2024.json"

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func run() -> void:
	SheetTemplates.refresh()
	RuleSets.refresh()
	_test_paths_and_areas()
	_test_market()
	_test_install_data()
	_test_packages()
	_test_character_export_import()
	_test_clash()
	_test_character_update()
	SheetPacks.fail_before_rename = false
	print("sheet_packs_test: %d failures" % failures)

# ================================================================ helpers

func _json(path: String) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return (d as Dictionary).duplicate(true) if d is Dictionary else {}


func _template(id: String, version: String = "1.0.0", rules: String = "mini-2024") -> Dictionary:
	var t := _json(FIX + "hero-lite.json")
	t["id"] = id
	t["version"] = version
	t["rules"] = rules
	return t


func _png() -> PackedByteArray:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.4, 0.7))
	return img.save_png_to_buffer()


func _tmp(name: String) -> String:
	return App.cache_dir("sheet_packs_test").path_join(name)


## A .timp written by hand: entries [[area, id, title, data]], extra files {rel: bytes}.
func _make_pkg(path: String, pkg_id: String, title: String, entries: Array, extra: Dictionary = {}, version: String = "1.0") -> void:
	var files := {}
	var list: Array = []
	var counts := {}
	for e: Array in entries:
		var rel := "%s/%s.json" % [e[0], e[1]]
		files[rel] = JSON.stringify({"area": e[0], "id": e[1], "title": e[2], "data": e[3]})
		list.append({"area": e[0], "id": e[1], "title": e[2], "file": rel})
		counts[e[0]] = int(counts.get(e[0], 0)) + 1
	for rel: String in extra:
		files[rel] = extra[rel]
	var m := {"format": DmcPack.FORMAT, "format_version": DmcPack.FORMAT_VERSION, "id": pkg_id, "title": title, "author": "Tests",
		"version": version, "description": "", "license": {"spdx": "CC-BY-4.0", "name": "", "url": ""}, "attribution": "", "created": Store.now_iso(),
		"cover": "", "counts": counts, "entries": list, "media": {}, "refs": {}}
	eq(DmcPack.write(path, m, files), "", "package %s written" % pkg_id)

# ================================================================ paths, areas

func _test_paths_and_areas() -> void:
	check(DmcPack.safe_path("sheets/x.json"), "safe_path: sheets/x.json")
	check(DmcPack.safe_path("media/x.png"), "safe_path: media/x.png")
	check(not DmcPack.safe_path("sheets/../x"), "safe_path: sheets/../x refused")
	check(not DmcPack.safe_path("sheets/id/preview.png"), "safe_path: sheets/id/preview.png refused")
	check(PkgAreas.AREAS.any(func(a: Array) -> bool: return str(a[0]) == "sheets"), "area sheets")
	check(Packages.ORDER.find("sheets") >= 0 and Packages.ORDER.find("sheets") < Packages.ORDER.find("characters"), "sheets before characters")
	eq(PkgAreas.label("sheets"), "Character sheet templates", "area label")

# ================================================================ marketplace

func _test_market() -> void:
	eq(MarketRules.type_of("bogen"), "", "'bogen' (also: bow) is not a sheet")
	eq(MarketRules.type_of("Charakterbögen"), "sheet", "Charakterbögen")
	eq(MarketRules.type_of("charakterbogen"), "sheet", "charakterbogen")
	eq(MarketRules.type_of("Character Sheets"), "sheet", "character sheets")
	eq(MarketRules.type_of("sheet templates"), "sheet", "sheet templates")
	eq(MarketRules.type_of("character"), "token", "'character' stays a token")
	check(not MarketRules.category("sheets").is_empty(), "category sheets")
	check(_cats_order_ok(), "category sheets before packages")
	var tagged := {"content_types": ["timp"], "tags": ["sheets", "characters"]}
	var cats := MarketRules.categories_of(tagged)
	check(cats.has("sheets") and cats.has("packages"), "a timp tagged sheets: Character sheets AND Table Imp packages (%s)" % str(cats))
	check(not MarketRules.categories_of({"content_types": ["timp"], "tags": ["monsters"]}).has("sheets"), "a timp without sheets is no sheet")
	check(MarketPkg.content_types_of(tagged).has("sheet") and not (tagged["content_types"] as Array).has("sheet"), "content_types_of does not change the package")
	check(MarketRules.categories_of({"content_types": MarketRules.types_of("charakterbögen")}).has("sheets"), "content type sheet → category sheets")
	check(MarketSourceFile.APP_ONLY.has("rules_data") and not MarketSourceFile.APP_ONLY.has("sheet"), "APP_ONLY: rules_data yes, sheet no")
	var src := {"id": "official-test", "name": "Official", "entries": [
		{"title": "5E 2024 rules", "type": "rules_data", "id": "dnd5e-2024", "download": "https://example.invalid/rules.json"},
		{"title": "Sheet pack", "type": "timp", "tags": ["sheets"], "download": "https://example.invalid/sheets.timp"}]}
	var pk := MarketSourceFile.entry_packages(src)
	eq(pk.map(func(p: Dictionary) -> String: return str(p["title"])), ["Sheet pack"], "a rules_data entry is not in the marketplace")
	if pk.size() == 1:
		check(MarketRules.categories_of(pk[0]).has("sheets"), "the official sheet pack shows under Character sheets")


func _cats_order_ok() -> bool:
	var keys: Array = MarketRules.CATEGORIES.map(func(c: Array) -> String: return str(c[0]))
	return keys.find("sheets") >= 0 and keys.find("sheets") < keys.find("packages")

# ================================================================ SheetPacks

func _test_install_data() -> void:
	# built-in ids are refused, broken templates too
	var b := SheetPacks.install_data(_template("free", "1.0.0", ""))
	check(not bool(b["ok"]) and str(b["error"]).contains("Built-in"), "built-in id refused (%s)" % str(b["error"]))
	check(not FileAccess.file_exists(SheetTemplates.install_dir().path_join("free.json")), "nothing written for a built-in id")
	var broken := SheetPacks.install_data(_json(FIX + "broken.json"))
	check(not bool(broken["ok"]) and not str(broken["error"]).is_empty(), "broken template refused")
	# plain .json (origin file)
	var plain := _template("plain-one")
	plain.erase("preview")
	var pf := _tmp("plain-one.json")
	Store.write_json(pf, plain)
	var r := SheetPacks.install_json(pf)
	check(bool(r["ok"]), "plain .json installed (%s)" % str(r.get("error", "")))
	check(SheetTemplates.get_template("plain-one") != null, "registry knows it")
	eq(str(SheetPacks.record("plain-one").get("origin", "")), "file", "origin file")
	# atomic update: a crash before the rename leaves the old file
	check(bool(SheetPacks.install_data(_template("atomic-t", "1.0.0"))["ok"]), "atomic-t 1.0.0")
	SheetPacks.fail_before_rename = true
	var bad := SheetPacks.install_data(_template("atomic-t", "1.1.0"))
	SheetPacks.fail_before_rename = false
	check(not bool(bad["ok"]), "simulated crash: no success")
	var on_disk := _json(SheetPacks.path_of("atomic-t"))
	eq(str((on_disk.get("template", {}) as Dictionary).get("version", "")), "1.0.0", "simulated crash: the old file is intact")
	SheetTemplates.refresh()
	eq(SheetTemplates.get_template("atomic-t").version, "1.0.0", "registry still reads 1.0.0")
	check(bool(SheetPacks.install_data(_template("atomic-t", "1.1.0"))["ok"]), "update to 1.1.0")
	eq(SheetTemplates.get_template("atomic-t").version, "1.1.0", "updated in place, same id")
	check(not FileAccess.file_exists(SheetPacks.path_of("atomic-t") + ".part"), "no temporary file left")
	# duplicate a built-in as a starting point
	var cp := SheetPacks.duplicate_template("dnd5e-2024")
	check(bool(cp["ok"]) and str(cp["id"]) == "dnd5e-2024-copy", "Edit a copy → dnd5e-2024-copy (%s)" % str(cp))
	var cp2 := SheetPacks.duplicate_template("dnd5e-2024")
	eq(str(cp2.get("id", "")), "dnd5e-2024-copy-2", "second copy gets its own id")
	# remove
	check(SheetPacks.remove("atomic-t") and SheetTemplates.get_template("atomic-t") == null, "remove")
	check(not SheetPacks.remove("dnd5e-2024"), "built-ins cannot be removed")

# ================================================================ packages

func _test_packages() -> void:
	var mini := _json(MINI)
	check(not mini.is_empty(), "mini rules fixture")
	var tmpl := _json(FIX + "hero-lite.json")
	var path := _tmp("hero.timp")
	_make_pkg(path, "pkg-hero", "Hero sheets", [["sheets", "hero-lite", "Hero lite", {"template": tmpl, "rules": mini, "preview": "media/hero-lite.png"}]],
		{"media/hero-lite.png": _png()})
	var pre := Packages.inspect(path)
	check(bool(pre.get("ok", false)), "inspect the template package (%s)" % str(pre.get("error", "")))
	var entries: Array = pre.get("entries", [])
	eq(entries.size(), 1, "one entry")
	if entries.size() == 1:
		eq([entries[0]["area"], entries[0]["id"], entries[0]["existing"], entries[0]["error"]], ["sheets", "hero-lite", "", ""], "entry preview")
	var res := Packages.install(pre)
	eq([int(res["made"]), int(res["failed"])], [1, 0], "installed")
	check(FileAccess.file_exists(SheetTemplates.install_dir().path_join("hero-lite.json")), "<ws>/sheets/hero-lite.json written")
	var t := SheetTemplates.get_template("hero-lite")
	check(t != null and t.rules == "mini-2024", "SheetTemplates.get_template works")
	var rec := SheetPacks.record("hero-lite")
	eq([rec.get("origin"), rec.get("package_id")], ["package", "pkg-hero"], "origin package")
	check(not str(rec.get("preview", "")).is_empty() and FileAccess.file_exists(str(rec.get("preview", ""))), "preview next to the template")
	check(RuleSets.is_installed("mini-2024"), "the bundled (non-official) rule set is installed")
	var meta := RuleSets.list().filter(func(m: Dictionary) -> bool: return str(m["id"]) == "mini-2024")
	eq(str(meta[0]["origin"]) if not meta.is_empty() else "", "package:pkg-hero", "rule set origin package:<id>")
	check(not Packages.installed_of("pkg-hero").is_empty(), "recorded as installed package")
	# a bundled rule set with a reserved official id is refused (the template still comes)
	var fake := mini.duplicate(true)
	fake["id"] = "dnd5e-2024"
	var t2 := _template("hero-two", "1.0.0", "dnd5e-2024")
	t2.erase("preview")
	var p2 := _tmp("fake.timp")
	_make_pkg(p2, "pkg-fake", "Fake rules", [["sheets", "hero-two", "Hero two", {"template": t2, "rules": fake, "preview": ""}]])
	var r2 := Packages.install(Packages.inspect(p2))
	eq(int(r2["made"]), 1, "template of the fake package installed")
	check(not RuleSets.is_installed("dnd5e-2024"), "bundled rule set with id dnd5e-2024 refused")
	var direct := SheetPacks.install_entry({"template": t2, "rules": fake}, {}, "pkg-fake")
	check(not str(direct["rules_error"]).is_empty(), "install_entry reports the refused rule set (%s)" % str(direct["rules_error"]))
	# a broken template: the error is in the preview data, nothing is written
	var p3 := _tmp("broken.timp")
	_make_pkg(p3, "pkg-broken", "Broken", [["sheets", "broken-sheet", "Broken", {"template": _json(FIX + "broken.json"), "preview": ""}]])
	var pre3 := Packages.inspect(p3)
	var e3: Array = pre3.get("entries", [])
	check(e3.size() == 1 and not str(e3[0]["error"]).is_empty(), "broken template: error in the preview (%s)" % (str(e3[0]["error"]) if e3.size() == 1 else ""))
	var r3 := Packages.install(pre3)
	eq([int(r3["made"]), int(r3["failed"])], [0, 1], "broken template refused")
	check(not FileAccess.file_exists(SheetTemplates.install_dir().path_join("broken-sheet.json")), "no file for the broken template")
	check((r3["notes"] as Array).size() == 1, "a note says why")
	# a package entry with a built-in id
	var p4 := _tmp("builtin.timp")
	var t4 := _template("dnd5e-2014", "9.0.0", "dnd5e-2014")
	t4.erase("preview")
	_make_pkg(p4, "pkg-builtin", "Builtin", [["sheets", "dnd5e-2014", "Fake built-in", {"template": t4, "preview": ""}]])
	var pre4 := Packages.inspect(p4)
	check(str((pre4["entries"] as Array)[0]["error"]).contains("Built-in"), "built-in id: error in the preview")
	eq(int(Packages.install(pre4)["failed"]), 1, "built-in id refused on import")
	eq(SheetTemplates.get_template("dnd5e-2014").version, SheetTemplates.builtin_data("dnd5e-2014")["version"], "built-in untouched")
	# a template package update replaces in place (same id)
	var tmpl_new := tmpl.duplicate(true)
	tmpl_new["version"] = "1.1.0"
	var im := Packages.new_import(pre, {})
	check(PkgAreas.update_entry({"area": "sheets", "id": "hero-lite", "title": "Hero lite", "data": {"template": tmpl_new, "preview": "media/hero-lite.png"}}, im, "hero-lite"), "update_entry sheets")
	eq(SheetTemplates.get_template("hero-lite").version, "1.1.0", "template updated, same id")
	eq(str(SheetPacks.record("hero-lite").get("package_id", "")), "pkg-hero", "update keeps the package")
	check(not str(SheetPacks.record("hero-lite").get("preview", "")).is_empty(), "update keeps the preview it brings")

# ================================================================ characters

var _ch_pkg := ""
var _ch_id := ""


func _test_character_export_import() -> void:
	var c := Model.character("Brom")
	var sh := SheetDoc.empty("mini-2024", "hero-lite", false)
	sh["rev"] = 5
	sh["slots_used"] = {"1": 2}
	sh["pact_used"] = 1
	sh["hit_dice_spent"] = {"d10": 1}
	sh["resources"] = {"second_wind": 1}
	sh["swaps"] = {"wizard": {"long_rest_one": 1}}
	sh["mapped"] = {"at": 1, "pending": true}
	sh["custom"] = {"motto": "Stone stands"}
	c["sheet"] = sh
	c["death_saves"] = {"success": 1, "fail": 2}
	c["ac"] = 16
	c["notes"] = "Old notes"
	Campaigns.save_character(c)
	_ch_id = str(c["id"])
	var c2 := Model.character("Ada")
	c2["sheet"] = SheetDoc.empty("dnd5e-2024", "dnd5e-2024", true)
	Campaigns.save_character(c2)
	# export
	var path := _tmp("brom.timp")
	var b := Packages.build(path, {"title": "Brom", "author": "Tests", "version": "1.0", "no_record": true}, [["characters", _ch_id]])
	check(bool(b["ok"]), "character package built (%s)" % str(b.get("error", "")))
	eq(int(b["entries"]), 2, "the own template comes along")
	_ch_pkg = path
	var r := DmcPack.read(path)
	var files: Dictionary = r.get("files", {})
	var ce := DmcPack.json_of(files, "characters/%s.json" % _ch_id)
	var d: Dictionary = ce.get("data", {})
	check(not d.has("death_saves"), "export erases the top-level death_saves")
	var dsh: Dictionary = d.get("sheet", {})
	eq([Store.i(dsh.get("rev"), -1), dsh.get("slots_used"), Store.i(dsh.get("pact_used"), -1), dsh.get("hit_dice_spent"), dsh.get("resources"), dsh.get("swaps"), dsh.get("mapped")],
		[0, {}, 0, {}, {}, {}, {}], "runtime sheet keys cleared, rev 0")
	eq(dsh.get("custom"), {"motto": "Stone stands"}, "the rest of the sheet stays")
	eq(int(c["sheet"]["rev"]), 5, "the local character is untouched by the export")
	var se := DmcPack.json_of(files, "sheets/hero-lite.json")
	check(not se.is_empty(), "sheets entry in the package")
	var sdata: Dictionary = se.get("data", {})
	check(sdata.get("rules") is Dictionary and str(sdata["rules"].get("id", "")) == "mini-2024", "the non-official rule set is bundled")
	check(not (sdata.get("rules", {}) as Dictionary).has(RuleSets.INSTALLED_KEY), "without the local install record")
	check(not str(sdata.get("preview", "")).is_empty() and files.has(str(sdata["preview"])), "preview as media/<file>")
	check(SheetTemplate.media_path_ok(str(sdata.get("preview", ""))), "preview path is media/<file>")
	var b2 := Packages.build(_tmp("ada.timp"), {"title": "Ada", "no_record": true}, [["characters", str(c2["id"])]])
	eq(int(b2["entries"]), 1, "built-in template and official rules: nothing else bundled")
	var r2 := DmcPack.read(_tmp("ada.timp"))
	check(not (r2["files"] as Dictionary).keys().any(func(k: String) -> bool: return k.begins_with("sheets/")), "official rules / built-ins never bundled")
	# import into a workspace without the template and its rules
	check(SheetPacks.remove("hero-lite"), "template removed before the import")
	check(RuleSets.remove("mini-2024"), "rules removed before the import")
	var pre := Packages.inspect(path)
	var areas: Array = (pre["entries"] as Array).map(func(e: Dictionary) -> String: return str(e["area"]))
	areas.sort()
	eq(areas, ["characters", "sheets"], "inspect lists the template and the character")
	var res := Packages.install(pre)
	eq([int(res["made"]), int(res["failed"])], [2, 0], "template + character imported")
	check(SheetTemplates.get_template("hero-lite") != null and RuleSets.is_installed("mini-2024"), "template and its rules are back")
	var imported: Dictionary = {}
	for ch: Dictionary in Campaigns.list_characters():
		if ch.get("package") is Dictionary and str(ch["package"].get("entry", "")) == _ch_id:
			imported = ch
	check(not imported.is_empty(), "the character was imported")
	var ish: Dictionary = imported.get("sheet", {}) if imported.get("sheet") is Dictionary else {}
	eq([ish.get("template"), ish.get("rules"), ish.get("custom")], ["hero-lite", "mini-2024", {"motto": "Stone stands"}], "import keeps the sheet")
	check(not imported.has("death_saves"), "imported character is not dying")
	eq(SheetPacks.users_of("hero-lite").size(), 2, "both Brom characters use the template")


func _test_clash() -> void:
	# a second package with the same template id: skipped with a note; a copy is refused
	var t := _json(FIX + "hero-lite.json")
	t["version"] = "2.0.0"
	t.erase("preview")
	var p := _tmp("other.timp")
	_make_pkg(p, "pkg-other", "Other sheets", [["sheets", "hero-lite", "Hero lite (other)", {"template": t, "preview": ""}]])
	var before := str(SheetPacks.record("hero-lite").get("package_id", ""))
	var before_version := SheetTemplates.get_template("hero-lite").version
	var pre := Packages.inspect(p)
	var e: Array = pre.get("entries", [])
	check(e.size() == 1 and str(e[0]["existing"]) == "hero-lite" and not str(e[0]["note"]).is_empty(), "clash shown in the preview")
	var res := Packages.install(pre, {"copy": {"hero-lite": true}})
	eq([int(res["made"]), int(res["skipped"])], [0, 1], "same id from another package: skipped, copy refused")
	eq((res["notes"] as Array).size(), 2, "notes: copy refused + already installed")
	eq(SheetTemplates.get_template("hero-lite").version, before_version, "the installed template stays")
	eq(str(SheetPacks.record("hero-lite").get("package_id", "")), before, "still from its own package")
	var im := Packages.new_import(pre, {})
	eq(PkgAreas.import_copy(e[0]["data"], im, "copy"), "", "import_copy refused for sheets")
	var rec := Packages.installed_of("pkg-other")
	check(rec.is_empty() or not (rec.get("entries", []) as Array).any(func(x: Dictionary) -> bool: return str(x["area"]) == "sheets"),
		"the other package does not take over the template")


func _test_character_update() -> void:
	var pre := Packages.inspect(_ch_pkg)
	var entry: Dictionary = {}
	for e: Dictionary in pre.get("entries", []):
		if str(e["area"]) == "characters":
			entry = (e["data"] as Dictionary).duplicate(true)
	check(not entry.is_empty(), "character entry for the update")
	var local := ""
	for ch: Dictionary in Campaigns.list_characters():
		if ch.get("package") is Dictionary and str(ch["package"].get("entry", "")) == _ch_id:
			local = str(ch["id"])
	if entry.is_empty() or local.is_empty():
		return
	var d: Dictionary = entry["data"]
	d["notes"] = "New notes"
	d["ac"] = 12
	(d["sheet"] as Dictionary)["custom"] = {"motto": "From the update"}
	var im := Packages.new_import(pre, {})
	# played (rev 3): the sheet and every projected value stay
	var c := Campaigns.get_character(local)
	c["sheet"]["rev"] = 3
	c["ac"] = 17
	Campaigns.save_character(c)
	check(PkgAreas.update_entry(entry, im, local), "update a played character")
	c = Campaigns.get_character(local)
	eq([int(c["sheet"]["rev"]), c["sheet"]["custom"], int(c["ac"]), c["notes"]], [3, {"motto": "Stone stands"}, 17, "New notes"],
		"played sheet kept with its projection, notes updated")
	# not played (rev 0): the package's sheet replaces it
	c["sheet"]["rev"] = 0
	Campaigns.save_character(c)
	check(PkgAreas.update_entry(entry, im, local), "update an unplayed character")
	c = Campaigns.get_character(local)
	eq([c["sheet"]["custom"], int(c["ac"])], [{"motto": "From the update"}, 12], "unplayed sheet replaced")
