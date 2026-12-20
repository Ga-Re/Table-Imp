extends Node
## Picture sets of compendium entries in packages (area "comp_art", PkgCompArt): build, install into the global set or
## a world, an assignment by id falls back to the name when the recipient lacks the entry, existing ones are kept.
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/comp_art_pkg_test.gd

var failures := 0
var checks := 0
var out_dir := ""


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func _entry(src: String, type: String, key: String, name: String, en := "") -> Dictionary:
	var e := {"id": "%s:%s:%s" % [src, type, key], "source": src, "system": "dnd5e-2024", "type": type, "name": name, "summary": "", "tags": [],
		"num": 0.0, "data": {}, "body_md": "Text", "license": "CC-BY-4.0", "url": ""}
	if not en.is_empty():
		e["name_en"] = en
	return e


func _install(id: String, entries: Array) -> void:
	var p := out_dir.path_join(id + ".json")
	Store.write_json(p, {"format": 1, "kind": "compendium_source", "manifest": {"id": id, "name": "Pack " + id, "system": "dnd5e-2024", "language": "en",
		"license": "CC-BY-4.0", "version": "1.0"}, "entries": entries})
	var r: Dictionary = await Compendium.install_package(p)
	check(bool(r.get("ok", false)), "source %s installed" % id)


func _picture(name: String, color: Color) -> String:
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img.fill(color)
	var p := out_dir.path_join(name + ".png")
	img.save_png(p)
	return str(Library.import_file(p, {"category": "token"}).get("id", ""))


func run() -> void:
	I18n.setup("en")
	await Library.wait_idle()
	out_dir = App.cache_dir("comp_art_pkg_test")
	await _install("pka", [_entry("pka", "monster", "goblin", "Goblin"), _entry("pka", "item", "rope", "Rope")])
	await _install("pkb", [_entry("pkb", "item", "seil", "Seil", "Rope"), _entry("pkb", "spell", "licht", "Licht", "Light")])
	for s in Compendium.sources():
		Compendium.set_source_enabled(str(s["id"]), true)
	var red := _picture("red", Color.RED)
	var blue := _picture("blue", Color.BLUE)
	var green := _picture("green", Color.GREEN)
	CompArt.set_art("pka:monster:goblin", {"portrait_asset": red, "token_asset": blue, "token_crop": {"x": 0.3, "y": 0.4, "zoom": 2.0}}, "", true)
	CompArt.set_art("pkb:spell:licht", {"asset_id": green})
	check(PkgAreas.AREAS.any(func(a: Array) -> bool: return str(a[0]) == PkgCompArt.AREA) and Packages.ORDER.has(PkgCompArt.AREA) and DmcPack.FOLDERS.has(PkgCompArt.AREA), "area registered")
	var items := PkgAreas.items(PkgCompArt.AREA)
	eq(items.size(), 2, "two assignments listed")
	check(items.any(func(i: Dictionary) -> bool: return str(i["title"]) == "Goblin" and str(i["sub"]).contains("every entry of the name")), "the name record reads as such: %s" % str(items))
	var picks: Array = items.map(func(i: Dictionary) -> Array: return [PkgCompArt.AREA, str(i["id"])])
	var path := out_dir.path_join("art.timp")
	var b := Packages.build(path, {"title": "Token pictures", "author": "Tester", "version": "1.0", "license": {"spdx": "CC0-1.0"}, "id": "artpack00001"}, picks)
	check(bool(b["ok"]) and int(b["entries"]) == 2, "package built: %s" % str(b))
	var r := DmcPack.read(path)
	eq((r["manifest"]["media"] as Dictionary).size(), 3, "three pictures in the package")
	# ---- the recipient: no assignments, and the source of the spell is gone (another source has "Light")
	CompArt.clear("pka:monster:goblin", "", true)
	CompArt.clear("pkb:spell:licht", "")
	Compendium.remove_source("pkb")
	await _install("pkc", [_entry("pkc", "spell", "light", "Light")])
	check(not CompArt.has("pka:monster:goblin", "-") and not CompArt.has("pkc:spell:light", "-"), "nothing assigned before the import")
	var wid := str(Wiki.create_world("Pictureland")["id"])
	var pre := Packages.inspect(path)
	eq((pre.get("entries", []) as Array).size(), 2, "inspect lists both")
	var res := Packages.install(pre, {"conditions_target": wid})
	eq(int(res.get("made", 0)), 2, "both installed: %s" % str(res.get("notes", [])))
	var a := CompArt.art("pka:monster:goblin", wid)
	check(not str(a["portrait_asset"]).is_empty() and not str(a["token_asset"]).is_empty() and str(a["from"]) == "world", "the world got portrait and token picture")
	eq(a["token_crop"], {"x": 0.3, "y": 0.4, "zoom": 2.0}, "the crop came along")
	check(not CompArt.has("pka:monster:goblin", "-"), "the global set stays empty")
	check(CompArt.has("pkc:spell:light", wid) and str(CompArt.art("pkc:spell:light", wid)["by"]) == "name", "an unknown entry id falls back to the name")
	# a second install into the same target keeps what is there
	var res2 := Packages.install(Packages.inspect(path), {"conditions_target": wid})
	eq(int(res2.get("made", 0)), 0, "already there: nothing made again")
	# global target
	var res3 := Packages.install(Packages.inspect(path), {"conditions_target": ""})
	eq(int(res3.get("made", 0)), 2, "the global target is its own")
	check(CompArt.has("pka:monster:goblin", "-"), "global now too")
	eq(str(EnemyDB.record("cmp:pka:monster:goblin")["token_asset"]), str(CompArt.art("pka:monster:goblin", "-")["token_asset"]), "the bestiary shows the imported token picture")
	print("comp_art_pkg_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])
