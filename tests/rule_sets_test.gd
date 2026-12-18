extends Node
## Tests for rules/rule_sets.gd in a scratch workspace: install_file / install_data (schema errors, newer format, files that
## are not JSON, reserved official ids refused for bundled rule sets), get_set / is_installed / list / known_title,
## for_system / default_for, the official offers of the index (installed / update / own) and install_official through
## OfficialPacks.fetch_override (sha256 checked), remove, about_text and the changed signal.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/rule_sets_test.gd

const MINI24 := "res://tests/fixtures/sheets/rules_mini_2024.json"
const MINI14 := "res://tests/fixtures/sheets/rules_mini_2014.json"
const DL_URL := "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/rules-dnd5e-2024.json"

var failures := 0
var changed := 0
var _served: Dictionary = {}       # url -> PackedByteArray


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s — got %s (%s), expected %s (%s)" % [msg, a, type_string(typeof(a)), b, type_string(typeof(b))])


func run() -> void:
	_clean()
	RuleSets.refresh()
	RuleSets.bus().changed.connect(_on_changed)
	test_install_file()
	test_refused()
	test_reserved_ids()
	test_lookup_helpers()
	await test_offers_and_official()
	test_remove_and_about()
	RuleSets.bus().changed.disconnect(_on_changed)
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	_clean()
	RuleSets.refresh()
	print("rule_sets_test: %d failure(s)" % failures)


func _on_changed() -> void:
	changed += 1


func _clean() -> void:
	var d := RuleSets.dir()
	if DirAccess.dir_exists_absolute(d):
		for f: String in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(f))


static func fixture(path: String) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d if d is Dictionary else {}


func scratch_file(fname: String, text: String) -> String:
	var p := App.ws("tmp-rules-test", fname)
	Store.write_text(p, text)
	return p

# ---------------------------------------------------------------- tests

func test_install_file() -> void:
	eq(RuleSets.list().size(), 0, "nothing installed in a fresh workspace")
	check(RuleSets.get_set("mini-2024") == null, "not installed: null")
	var n0 := changed
	var r := RuleSets.install_file(MINI24)
	check(bool(r["ok"]), "install_file mini 2024 (%s)" % str(r["error"]))
	eq(str(r["id"]), "mini-2024", "installed id")
	eq(str(r["version"]), "1.0.0", "installed version")
	check(changed > n0, "changed emitted")
	check(FileAccess.file_exists(RuleSets.dir().path_join("mini-2024.json")), "file in <ws>/rules")
	check(not FileAccess.file_exists(RuleSets.dir().path_join("mini-2024.json.tmp")), "no tmp file left")
	var rs := RuleSets.get_set("mini-2024")
	check(rs != null, "get_set after install")
	if rs != null:
		eq(rs.edition, "2024", "edition")
		eq(rs.origin, "file", "origin file")
		check(not rs.data.has(RuleSets.INSTALLED_KEY), "the install record is not part of the rules data")
		check(rs == RuleSets.get_set("mini-2024"), "cached instance")
	check(RuleSets.is_installed("mini-2024"), "is_installed")
	check(bool(RuleSets.install_file(MINI14)["ok"]), "install mini 2014")
	var lst := RuleSets.list()
	eq(lst.size(), 2, "two installed")
	check(lst.all(func(m: Dictionary) -> bool: return m.has("title") and m.has("attribution") and m.has("license") and not m.has("path")), "list fields")
	# a fresh read of the folder finds them again (other device / restart) and tells the listeners
	var n1 := changed
	RuleSets.refresh()
	check(changed == n1 + 1, "refresh emits changed once")
	check(RuleSets.get_set("mini-2014") != null and RuleSets.get_set("mini-2014").edition == "2014", "found again after reload")


func test_refused() -> void:
	var bad := fixture(MINI24)
	bad["id"] = "broken"
	bad["classes"]["fighter"]["hd"] = "ten"
	var r := RuleSets.install_data(bad, "file")
	check(not bool(r["ok"]) and str(r["error"]).contains("hd"), "invalid rules data refused with the reason (%s)" % str(r["error"]))
	check(not RuleSets.is_installed("broken"), "nothing installed")
	var newer := fixture(MINI24)
	newer["id"] = "future"
	newer["format_version"] = RulesSchema.FORMAT_VERSION + 1
	var r2 := RuleSets.install_data(newer)
	check(not bool(r2["ok"]) and str(r2["error"]).contains("newer"), "newer format refused (%s)" % str(r2["error"]))
	var r3 := RuleSets.install_file(scratch_file("notjson.json", "{ this is not json"))
	check(not bool(r3["ok"]) and not str(r3["error"]).is_empty(), "a file that is not JSON")
	var r4 := RuleSets.install_file(scratch_file("other.json", JSON.stringify({"format": "table-imp-sheet", "format_version": 1})))
	check(not bool(r4["ok"]), "a sheet template is not a rules package")
	check(not bool(RuleSets.install_file(App.ws("tmp-rules-test", "missing.json"))["ok"]), "missing file")
	check(not bool(RuleSets.install_data([1, 2, 3])["ok"]), "not an object")
	# a file whose name does not match its id is ignored
	Store.write_text(RuleSets.dir().path_join("wrong-name.json"), FileAccess.get_file_as_string(MINI24))
	RuleSets.refresh()
	check(not RuleSets.is_installed("wrong-name"), "file name ≠ id: ignored")
	DirAccess.remove_absolute(RuleSets.dir().path_join("wrong-name.json"))
	RuleSets.refresh()


func test_reserved_ids() -> void:
	var off := fixture(MINI24)
	off["id"] = "dnd5e-2024"
	var r := RuleSets.install_data(off, "package:homebrew-pack")
	check(not bool(r["ok"]) and str(r["error"]).contains("dnd5e-2024"), "reserved id refused for a bundled rule set")
	check(not RuleSets.is_installed("dnd5e-2024"), "not installed")
	var r2 := RuleSets.install_data(off, "official")
	check(bool(r2["ok"]), "official origin may use it")
	eq(RuleSets.get_set("dnd5e-2024").origin, "official", "origin official")
	var pkg := fixture(MINI24)
	pkg["id"] = "homebrew-rules"
	var r3 := RuleSets.install_data(pkg, "package:homebrew-pack")
	check(bool(r3["ok"]), "a bundled rule set with its own id")
	eq(RuleSets.get_set("homebrew-rules").origin, "package:homebrew-pack", "origin package:<id>")
	RuleSets.remove("homebrew-rules")


func test_lookup_helpers() -> void:
	eq(RuleSets.known_title("dnd5e-2014"), "5E 2014 (SRD 5.1)", "title of an official id that is not installed")
	eq(RuleSets.known_title("mini-2024"), "Mini 2024 (test)", "title of an installed id")
	eq(RuleSets.known_title("whatever"), "whatever", "unknown id: the id")
	eq(RuleSets.for_system("dnd5e-2024"), "dnd5e-2024", "system dnd5e-2024")
	eq(RuleSets.for_system("dnd5e"), "dnd5e-2024", "legacy system dnd5e")
	eq(RuleSets.for_system("dnd5e-2014"), "dnd5e-2014", "system dnd5e-2014")
	eq(RuleSets.for_system("pf2e"), "", "pf2e has no rules")
	eq(RuleSets.for_system(""), "", "empty system")
	var custom := fixture(MINI24)
	custom["id"] = "my-system-rules"
	custom["system"] = "my-system"
	RuleSets.install_data(custom, "file")
	eq(RuleSets.for_system("my-system"), "my-system-rules", "an installed rule set's own system")
	RuleSets.remove("my-system-rules")
	eq(RuleSets.default_for(Model.character("Nobody")), str(App.get_setting("sheet_default_rules", "dnd5e-2024")), "no campaign: the setting")


func test_offers_and_official() -> void:
	var data := fixture(MINI24)
	data["id"] = "dnd5e-2024"
	data["version"] = "1.1.0"
	var bytes := JSON.stringify(data).to_utf8_buffer()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var sha := ctx.finish().hex_encode()
	var index := {"entries": [
		{"type": "rules_data", "id": "dnd5e-2024", "version": "1.1.0", "title": "5E 2024 rules (SRD 5.2.1)", "download": DL_URL, "sha256": sha},
		{"type": "rules_data", "id": "dnd5e-2014", "version": "1.0.0", "title": "5E 2014 rules (SRD 5.1)",
			"download": DL_URL.replace("2024", "2014"), "sha256": "00"},
		{"type": "rules_data", "id": "mini-2024", "version": "9.0.0", "title": "Mini", "download": DL_URL.replace("2024", "mini"), "sha256": "00"},
		{"type": "language", "id": "de", "version": "1.0.0"}]}
	_served = {OfficialPacks.INDEX_URL: JSON.stringify(index).to_utf8_buffer(), DL_URL: bytes,
		DL_URL.replace("2024", "2014"): JSON.stringify({"broken": true}).to_utf8_buffer()}
	OfficialPacks.fetch_override = _fake_fetch
	OfficialPacks.reset()
	var offers: Array[Dictionary] = await RuleSets.offers()
	eq(offers.size(), 3, "three rules_data offers (language entries ignored)")
	var by := {}
	for o: Dictionary in offers:
		by[str(o["id"])] = o
	eq(str(by["dnd5e-2024"]["installed"]), "1.0.0", "installed version of the official package")
	check(bool(by["dnd5e-2024"]["update"]), "update offered (1.1.0 > 1.0.0)")
	check(not bool(by["dnd5e-2024"]["own"]), "official install is not own")
	eq(str(by["dnd5e-2014"]["installed"]), "", "2014 not installed")
	check(not bool(by["dnd5e-2014"]["update"]), "no update for a missing package")
	check(bool(by["mini-2024"]["own"]) and not bool(by["mini-2024"]["update"]), "a file install with that id: own, no update")
	var r: Dictionary = await RuleSets.install_official(by["dnd5e-2024"])
	check(bool(r["ok"]), "install_official (%s)" % str(r["error"]))
	eq(RuleSets.get_set("dnd5e-2024").version, "1.1.0", "updated to 1.1.0")
	var again: Array[Dictionary] = await RuleSets.offers()
	for o: Dictionary in again:
		if str(o["id"]) == "dnd5e-2024":
			check(not bool(o["update"]) and str(o["installed"]) == "1.1.0", "no update after installing")
	var bad: Dictionary = await RuleSets.install_official(by["dnd5e-2014"])
	check(not bool(bad["ok"]), "sha256 mismatch refused")
	check(not RuleSets.is_installed("dnd5e-2014"), "nothing installed on a damaged download")
	var wrong := (by["dnd5e-2024"] as Dictionary).duplicate()
	wrong["id"] = "dnd5e-2014"
	var w: Dictionary = await RuleSets.install_official(wrong)
	check(not bool(w["ok"]), "a download with another id is refused")
	OfficialPacks.fetch_override = func(_u: String, _o: Dictionary) -> Dictionary: return {"ok": false}
	OfficialPacks.reset()
	var offline: Array[Dictionary] = await RuleSets.offers()
	eq(offline.size(), 0, "offline: no offers")


func _fake_fetch(url: String, _opts: Dictionary) -> Dictionary:
	if _served.has(url):
		return {"ok": true, "code": 200, "body": _served[url]}
	return {"ok": false, "code": 404}


func test_remove_and_about() -> void:
	var about := RuleSets.about_text()
	check(about.contains("System Reference Document"), "about text has the attribution")
	check(about.contains("CC-BY-4.0"), "about text has the licence")
	check(about.contains("Mini 2024 (test)"), "about text names the package")
	eq(RuleSets.attribution("mini-2014").contains("SRD") or RuleSets.attribution("mini-2014").contains("5.1"), true, "attribution()")
	var n0 := changed
	check(RuleSets.remove("dnd5e-2024"), "remove")
	check(changed > n0, "changed on remove")
	check(RuleSets.get_set("dnd5e-2024") == null, "get_set null after remove")
	check(not RuleSets.is_installed("dnd5e-2024"), "not installed after remove")
	check(not FileAccess.file_exists(RuleSets.dir().path_join("dnd5e-2024.json")), "file removed")
	check(not RuleSets.remove("dnd5e-2024"), "second remove is false")
	RuleSets.remove("mini-2024")
	RuleSets.remove("mini-2014")
	eq(RuleSets.about_text(), "", "nothing installed: empty about text")
