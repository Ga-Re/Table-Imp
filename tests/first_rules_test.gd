extends Node
## Tests for app/first_rules.gd (first start: which rules package the character sheets get): the choices, sizes and
## attribution, remember() (rules for new characters, pending install, skipped offline), install_pending() through
## OfficialPacks.fetch_override (installs, skips what is there, damaged download, offline; the pending choice is
## cleared once), the section on the welcome page (four radio buttons, 2024 preselected, sizes, offline hint, German)
## and its place before "Get started".
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/first_rules_test.gd

const MINI24 := "res://tests/fixtures/sheets/rules_mini_2024.json"
const MINI14 := "res://tests/fixtures/sheets/rules_mini_2014.json"
const URL24 := "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/rules-dnd5e-2024.json"
const URL14 := "https://raw.githubusercontent.com/Ga-Re/Table-Imp/main/official-packages/rules-dnd5e-2014.json"

var failures := 0
var _served: Dictionary = {}       # url -> PackedByteArray
var _bytes24 := PackedByteArray()
var _bytes14 := PackedByteArray()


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
	_bytes24 = _package(MINI24, "dnd5e-2024")
	_bytes14 = _package(MINI14, "dnd5e-2014")
	test_choices()
	test_remember()
	await test_install_pending()
	await test_section()
	await test_welcome_page()
	OfficialPacks.fetch_override = Callable()
	OfficialPacks.reset()
	FirstRules.chosen = "2024"
	FirstRules.index_state = ""
	I18n.setup(I18n.DEFAULT)
	_clean()
	RuleSets.refresh()
	print("first_rules_test: %d failure(s)" % failures)


func _clean() -> void:
	var d := RuleSets.dir()
	if DirAccess.dir_exists_absolute(d):
		for f: String in DirAccess.get_files_at(d):
			DirAccess.remove_absolute(d.path_join(f))


func _package(path: String, id: String) -> PackedByteArray:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var data: Dictionary = d if d is Dictionary else {}
	data["id"] = id
	return JSON.stringify(data).to_utf8_buffer()


static func _sha(b: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(b)
	return ctx.finish().hex_encode()


## Serve an index with both official rules packages; `damaged14` gives the 2014 entry a wrong checksum.
func _serve(damaged14: bool = false) -> void:
	var index := {"entries": [
		{"type": "rules_data", "id": "dnd5e-2024", "version": "1.0.0", "title": "5E 2024 rules (SRD 5.2.1)", "download": URL24,
			"sha256": _sha(_bytes24), "size": 2048.0},
		{"type": "rules_data", "id": "dnd5e-2014", "version": "1.0.0", "title": "5E 2014 rules (SRD 5.1)", "download": URL14,
			"sha256": "00" if damaged14 else _sha(_bytes14), "size": 1024.0},
		{"type": "language", "lang": "de", "version": "1.0.0"}]}
	_served = {OfficialPacks.INDEX_URL: JSON.stringify(index).to_utf8_buffer(), URL24: _bytes24, URL14: _bytes14}
	OfficialPacks.fetch_override = _fake_fetch
	OfficialPacks.reset()


func _offline() -> void:
	OfficialPacks.fetch_override = func(_u: String, _o: Dictionary) -> Dictionary: return {"ok": false}
	OfficialPacks.reset()


func _fake_fetch(url: String, _opts: Dictionary) -> Dictionary:
	if _served.has(url):
		return {"ok": true, "code": 200, "body": _served[url]}
	return {"ok": false, "code": 404}

# ---------------------------------------------------------------- tests

func test_choices() -> void:
	eq(FirstRules.CHOICES, ["2024", "2014", "both", "none"], "four choices, 2024 first")
	eq(FirstRules.chosen, "2024", "2024 is preselected")
	eq(FirstRules.ids_for("2024"), ["dnd5e-2024"] as Array[String], "2024 → dnd5e-2024")
	eq(FirstRules.ids_for("2014"), ["dnd5e-2014"] as Array[String], "2014 → dnd5e-2014")
	eq(FirstRules.ids_for("both"), ["dnd5e-2024", "dnd5e-2014"] as Array[String], "both → both")
	eq(FirstRules.ids_for("none"), [] as Array[String], "not now → nothing")
	eq(FirstRules.default_rules_for("2014"), "dnd5e-2014", "2014: new characters get 2014")
	eq(FirstRules.default_rules_for("both"), "dnd5e-2024", "both: new characters get 2024")
	eq(FirstRules.default_rules_for("none"), "", "not now: the setting stays")
	var entries := [{"type": "rules_data", "id": "dnd5e-2024", "size": 2048.0}, {"type": "rules_data", "id": "dnd5e-2014", "size": 1024.0}]
	eq(FirstRules.size_of("both", entries), 3072, "size of both is the sum")
	eq(FirstRules.size_of("2014", []), 0, "unknown size without the index")
	eq(FirstRules.choice_label("2024"), "5E 2024 (SRD 5.2.1)", "label without size")
	eq(FirstRules.choice_label("2014", entries), "5E 2014 (SRD 5.1) · " + String.humanize_size(1024), "label with size")
	eq(FirstRules.choice_label("none", entries), "Not now", "not now has no size")
	check(FirstRules.attribution_text("2024").contains("5.2.1") and FirstRules.attribution_text("2024").contains("CC BY 4.0")
		and FirstRules.attribution_text("2024").contains("Wizards of the Coast LLC"), "SRD 5.2.1 attribution")
	check(FirstRules.attribution_text("2014").contains("Document 5.1 "), "SRD 5.1 attribution")
	eq(FirstRules.attribution_text("both").split("\n").size(), 2, "both: two attribution lines")
	eq(FirstRules.attribution_text("none"), "", "not now: no attribution")


func test_remember() -> void:
	App.set_setting(RuleSets.DEFAULT_SETTING, "dnd5e-2024")
	FirstRules.index_state = "ok"
	FirstRules.remember("2014")
	eq(str(App.get_setting(RuleSets.DEFAULT_SETTING, "")), "dnd5e-2014", "2014 becomes the rules of new characters")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "")), "2014", "2014 is to be installed")
	FirstRules.remember("none")
	eq(str(App.get_setting(RuleSets.DEFAULT_SETTING, "")), "dnd5e-2014", "not now leaves the rules of new characters")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "x")), "", "not now: nothing to install")
	FirstRules.remember("both")
	eq(str(App.get_setting(RuleSets.DEFAULT_SETTING, "")), "dnd5e-2024", "both: 2024 for new characters")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "")), "both", "both are to be installed")
	FirstRules.index_state = "offline"
	FirstRules.remember("2014")
	eq(str(App.get_setting(RuleSets.DEFAULT_SETTING, "")), "dnd5e-2014", "offline: the rules of new characters are still set")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "x")), "", "offline on the welcome page: the download is skipped")
	FirstRules.remember("bogus")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "x")), "", "an unknown choice counts as not now")
	FirstRules.index_state = ""
	App.set_setting(RuleSets.DEFAULT_SETTING, "dnd5e-2024")


func test_install_pending() -> void:
	App.set_setting(FirstRules.PENDING_SETTING, "")
	var none: Array[Dictionary] = await FirstRules.install_pending()
	eq(none.size(), 0, "nothing pending: nothing done")
	# 2024
	_serve()
	App.set_setting(FirstRules.PENDING_SETTING, "2024")
	var r: Array[Dictionary] = await FirstRules.install_pending()
	eq(r.size(), 1, "one package for 2024")
	check(r.size() == 1 and bool(r[0]["ok"]) and str(r[0]["id"]) == "dnd5e-2024", "2024 installed (%s)" % str(r))
	check(RuleSets.is_installed("dnd5e-2024"), "dnd5e-2024 is in the workspace")
	check(str(RuleSets.list()[0].get("origin", "")) == "official", "installed as the official package")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "x")), "", "pending cleared after the install")
	# both: 2024 is there already, 2014 comes with a damaged download
	_serve(true)
	App.set_setting(FirstRules.PENDING_SETTING, "both")
	var b: Array[Dictionary] = await FirstRules.install_pending()
	eq(b.size(), 1, "both: the installed 2024 package is skipped")
	check(b.size() == 1 and str(b[0]["id"]) == "dnd5e-2014" and not bool(b[0]["ok"]) and not str(b[0]["error"]).is_empty(),
		"a damaged 2014 download fails with an error (%s)" % str(b))
	check(not RuleSets.is_installed("dnd5e-2014"), "nothing installed from a damaged download")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "x")), "", "pending cleared also after a failure (asked once)")
	# everything there: nothing downloaded
	_serve()
	App.set_setting(FirstRules.PENDING_SETTING, "2014")
	var ok14: Array[Dictionary] = await FirstRules.install_pending()
	check(ok14.size() == 1 and bool(ok14[0]["ok"]), "2014 installed (%s)" % str(ok14))
	_offline()
	App.set_setting(FirstRules.PENDING_SETTING, "both")
	var all: Array[Dictionary] = await FirstRules.install_pending()
	eq(all.size(), 0, "both installed already: nothing to download, also offline")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "x")), "", "pending cleared")
	# offline with something missing
	RuleSets.remove("dnd5e-2014")
	App.set_setting(FirstRules.PENDING_SETTING, "2014")
	var off: Array[Dictionary] = await FirstRules.install_pending()
	check(off.size() == 1 and not bool(off[0]["ok"]), "offline: 2014 not installed (%s)" % str(off))
	check(not RuleSets.is_installed("dnd5e-2014"), "offline: nothing installed")
	eq(str(App.get_setting(FirstRules.PENDING_SETTING, "x")), "", "offline: pending cleared")
	check(FirstRules.later_hint().contains("Settings → Content"), "the hint points to Settings → Content")
	_clean()
	RuleSets.refresh()


func _choices(box: Node) -> Dictionary:
	var out := {}
	for b: Node in box.find_children("Choice_*", "CheckBox", true, false):
		out[str(b.name).trim_prefix("Choice_")] = b
	return out


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func test_section() -> void:
	_serve()
	FirstRules.chosen = "2024"
	var box := FirstRules.section()
	add_child(box)
	var c := _choices(box)
	eq(c.size(), 4, "four radio buttons")
	check(c.has("2024") and (c["2024"] as CheckBox).button_pressed, "2024 preselected")
	check(c.has("none") and (c["none"] as CheckBox).button_group == (c["2024"] as CheckBox).button_group, "one group: radio buttons")
	var attr := box.find_child("Attribution", true, false) as Label
	check(attr != null and attr.text.contains("5.2.1") and attr.visible, "SRD 5.2.1 attribution shown")
	(c["2014"] as CheckBox).button_pressed = true
	eq(FirstRules.chosen, "2014", "clicking 2014 chooses it")
	check(not (c["2024"] as CheckBox).button_pressed, "only one choice at a time")
	check(attr.text.contains("Document 5.1 "), "SRD 5.1 attribution after choosing 2014")
	(c["none"] as CheckBox).button_pressed = true
	check(not attr.visible, "not now: no attribution")
	await _frames(4)
	eq(FirstRules.index_state, "ok", "index read")
	check((c["2024"] as CheckBox).text.ends_with(String.humanize_size(2048)), "size of 2024 shown (%s)" % (c["2024"] as CheckBox).text)
	check((c["both"] as CheckBox).text.ends_with(String.humanize_size(3072)), "size of both shown (%s)" % (c["both"] as CheckBox).text)
	var status := box.find_child("Status", true, false) as Label
	check(not status.visible, "no status once the sizes are known")
	box.queue_free()
	# offline
	_offline()
	FirstRules.chosen = "2024"
	var off := FirstRules.section()
	add_child(off)
	await _frames(4)
	eq(FirstRules.index_state, "offline", "offline noticed")
	var st := off.find_child("Status", true, false) as Label
	check(st.visible and st.text.contains("Settings → Content"), "offline hint points to Settings → Content (%s)" % st.text)
	eq((_choices(off)["2024"] as CheckBox).text, "5E 2024 (SRD 5.2.1)", "offline: no size")
	off.queue_free()
	# German
	I18n.setup("de")
	_serve()
	var de := FirstRules.section()
	add_child(de)
	var dc := _choices(de)
	eq((dc["both"] as CheckBox).text.get_slice(" · ", 0), "Beide", "German: Both")
	eq((dc["none"] as CheckBox).text, "Jetzt nicht", "German: Not now")
	var h := de.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text)
	check(h.has("Regelwerk für Charakterbögen"), "German heading")
	check((de.find_child("Attribution", true, false) as Label).text.begins_with("Inhalte aus dem System Reference Document 5.2.1"), "German attribution")
	await _frames(4)
	de.queue_free()
	I18n.setup(I18n.DEFAULT)
	await _frames(1)


## Tree order (depth first): a comes before b.
func _before(a: Node, b: Node) -> bool:
	var all := a.get_tree().root.find_children("*", "", true, false)
	return all.find(a) < all.find(b)


func test_welcome_page() -> void:
	_serve()
	FirstRules.chosen = "2024"
	var host := Control.new()
	host.size = Vector2(1100, 680)
	host.theme = AppTheme.build()
	get_tree().root.add_child(host)
	var was := App.configured
	App.configured = false                         # the window then builds only the first-start page
	var main: Node = (load("res://app/main.gd") as GDScript).new()
	host.add_child(main)
	App.configured = was
	await _frames(3)
	var sec := main.find_child("FirstRules", true, false)
	check(sec != null, "the welcome page has the rules section")
	var start: Node = null
	for b in main.find_children("*", "Button", true, false):
		if (b as Button).text == I18n.t("Get started"):
			start = b
	check(sec != null and start != null and _before(sec, start), "the rules are chosen before “Get started”")
	host.queue_free()
	await _frames(2)
