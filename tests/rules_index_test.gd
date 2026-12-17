extends Node
## The two official rules packages in official-packages/index.json (type "rules_data", written by
## tools/rules/build_rules.py --index): exactly the entries dnd5e-2024 and dnd5e-2014, their size and sha256 match the
## package files, raw GitHub download URLs, CC BY 4.0, and the other entries of the index are left as they were.
## Reads JSON and files only (no engine classes).
##
##   DMC_WORKSPACE=<scratch> tools/godot.sh -s res://tools/test.gd -- res://tests/rules_index_test.gd

const INDEX_FILE := "res://official-packages/index.json"
const PACK_DIR := "res://official-packages/"
const DOWNLOAD_BASE := "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/"
const RULES := {"dnd5e-2024": {"file": "rules-dnd5e-2024.json", "edition": "2024"},
	"dnd5e-2014": {"file": "rules-dnd5e-2014.json", "edition": "2014"}}
## Entries of the other types when the rules packages were added (HEAD 8318718: 13 designs, 6 icon sets, the German
## compendium package, the German language package). The rules generator must leave them alone.
const OTHER_TYPES := {"look": 13, "icons": 6, "compendium_source": 1, "language": 1}

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	var f := FileAccess.open(INDEX_FILE, FileAccess.READ)
	check(f != null, "index.json opens")
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	check(parsed is Dictionary, "index.json parses")
	if not (parsed is Dictionary):
		return
	var idx: Dictionary = parsed
	var entries: Array = idx.get("entries", []) if idx.get("entries") is Array else []
	var rules: Dictionary = {}
	var others := {}
	for e: Variant in entries:
		if not (e is Dictionary):
			continue
		var d: Dictionary = e
		var type := str(d.get("type", ""))
		if type == "rules_data":
			check(not rules.has(str(d.get("id", ""))), "rules_data entry %s listed once" % d.get("id"))
			rules[str(d.get("id", ""))] = d
		else:
			others[type] = int(others.get(type, 0)) + 1
	eq(rules.size(), 2, "exactly two rules_data entries")
	eq(rules.keys().filter(func(k: Variant) -> bool: return RULES.has(k)).size(), 2, "the rules_data ids are dnd5e-2024 and dnd5e-2014")
	for id: String in RULES:
		_check_entry(id, rules.get(id, {}))
	eq(others, OTHER_TYPES, "the other entries of the index are unchanged")
	eq(entries.size(), 23, "21 other entries + 2 rules packages")
	print("rules_index_test: %d failure(s)" % failures)


func _check_entry(id: String, e: Dictionary) -> void:
	check(not e.is_empty(), "rules_data entry %s exists" % id)
	if e.is_empty():
		return
	var file := str(RULES[id]["file"])
	var path := PACK_DIR + file
	check(FileAccess.file_exists(path), "%s: package file %s exists" % [id, file])
	var bytes := FileAccess.get_file_as_bytes(path)
	eq(int(e.get("size", -1)), bytes.size(), "%s: size matches the file" % id)
	eq(str(e.get("sha256", "")), FileAccess.get_sha256(path), "%s: sha256 matches the file" % id)
	eq(str(e.get("download", "")), DOWNLOAD_BASE + file, "%s: raw GitHub download URL" % id)
	check(str(e.get("download", "")).begins_with("https://raw.githubusercontent.com/"), "%s: download from raw.githubusercontent.com" % id)
	eq(e.get("license"), "CC-BY-4.0", "%s: licence" % id)
	eq(e.get("license_url"), "https://creativecommons.org/licenses/by/4.0/legalcode", "%s: licence URL" % id)
	eq(e.get("system"), id, "%s: system" % id)
	eq(e.get("edition"), RULES[id]["edition"], "%s: edition" % id)
	check(not str(e.get("version", "")).is_empty(), "%s: version" % id)
	check(str(e.get("attribution", "")).contains("Creative Commons Attribution 4.0"), "%s: attribution" % id)
	var names: Variant = e.get("names", {})
	check(names is Dictionary and not str((names as Dictionary).get("de", "")).is_empty() and not str((names as Dictionary).get("en", "")).is_empty(), "%s: names en/de" % id)
	var desc: Variant = e.get("descriptions", {})
	check(desc is Dictionary and not str((desc as Dictionary).get("de", "")).is_empty(), "%s: German description" % id)
	check(not JSON.stringify(names).to_lower().contains("d&d"), "%s: no product identity in the names" % id)
	# the package itself agrees with its index entry
	var pkg: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(pkg is Dictionary, "%s: package parses" % id)
	if pkg is Dictionary:
		eq((pkg as Dictionary).get("id"), id, "%s: package id" % id)
		eq((pkg as Dictionary).get("version"), e.get("version"), "%s: package version equals the index version" % id)
		eq((pkg as Dictionary).get("edition"), RULES[id]["edition"], "%s: package edition" % id)
