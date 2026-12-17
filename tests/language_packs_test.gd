extends Node
## Language packages (app shell step 2).   tools/godot.sh -s res://tools/test.gd -- res://tests/language_packs_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	var before := I18n.language
	check(not OS.get_environment("DMC_WORKSPACE").is_empty() and LanguagePacks.dir().begins_with(OS.get_environment("DMC_WORKSPACE")), "tests use the isolated languages folder")
	_install_and_switch()
	_refused()
	_package_round_trip()
	_template()
	_keys_file()
	check((await LanguagePacks.refresh_outdated()).is_empty(), "nothing outdated, nothing fetched")
	_review_fixes()
	I18n.setup(before)


func _install_and_switch() -> void:
	var err := LanguagePacks.install_data({"lang": "xx", "name": "Testisch", "version": "1", "app_version": App.VERSION,
		"modules": {"app": {"Settings": "Einstellungen-xx", "Kind##place": "Art-xx", "Empty": "  "}}})
	check(err.is_empty(), "installed (%s)" % err)
	check(LanguagePacks.is_installed("xx") and LanguagePacks.installed().any(func(l: Dictionary) -> bool: return l["lang"] == "xx" and l["name"] == "Testisch"), "listed as installed")
	check(I18n.languages().any(func(l: Array) -> bool: return l[1] == "xx" and l[0] == "Testisch"), "can be chosen")
	check(not LanguagePacks.messages("xx").has("Empty"), "empty translations are left out")
	I18n.setup("xx")
	check(I18n.language == "xx" and tr("Settings") == "Einstellungen-xx", "switched: %s" % tr("Settings"))
	check(I18n.t("Kind##place") == "Art-xx", "context keys")
	# an update of the package applies after forget (install_data does that)
	LanguagePacks.install_data({"lang": "xx", "name": "Testisch", "version": "2", "modules": {"app": {"Settings": "Neu-xx"}}})
	I18n.setup("xx")
	check(tr("Settings") == "Neu-xx", "updated package is used")
	I18n.setup(I18n.DEFAULT)
	LanguagePacks.remove("xx")
	check(not LanguagePacks.is_installed("xx") and not I18n.available("xx"), "removed")
	I18n.setup("xx")
	check(I18n.language == I18n.DEFAULT, "a missing language falls back to English")


func _refused() -> void:
	for bad: Dictionary in [{"lang": "en", "modules": {"app": {"A": "B"}}}, {"lang": "../x", "modules": {"app": {"A": "B"}}},
			{"lang": "zz", "modules": {}}, {"lang": "zz"}, {"lang": "zz", "modules": {"app": {"A": ""}}}, {"lang": "", "modules": {"app": {"A": "B"}}}]:
		check(not LanguagePacks.install_data(bad).is_empty(), "refused: %s" % str(bad))
	check(not LanguagePacks.is_installed("zz"), "nothing written for refused data")


func _package_round_trip() -> void:
	var data := LanguagePacks.data_from_source("de")
	var unique := {}
	for m: Variant in data["modules"]:
		unique.merge(data["modules"][m] as Dictionary, true)
	var count := unique.size()    # a key can be in several modules
	check(count > 5000 and data["name"] == "Deutsch", "German from the source catalogs (%d)" % count)
	var path := App.cache_dir("lang_test").path_join("language-de.timp")
	check(LanguagePacks.write_package(data, path).is_empty(), "package written")
	var p := Packages.inspect(path)
	check(bool(p.get("ok", false)) and LanguageDialog.is_language_package(p), "a package, and a language package")
	var r := LanguagePacks.install_file(path)
	check(bool(r["ok"]) and r["lang"] == "de", "installed from the file (%s)" % str(r))
	check(LanguagePacks.messages("de").size() == count, "all translations installed (%d)" % LanguagePacks.messages("de").size())
	check(I18n.catalog("de").get("Settings", "") == "Einstellungen", "catalog: package + source")
	LanguagePacks.remove("de")
	# a normal package is not a language package
	check(not LanguageDialog.is_language_package({"manifest": {"entries": [{"area": "npc"}]}}), "an NPC package is no language package")
	check(not bool(LanguagePacks.install_file(App.cache_dir("lang_test").path_join("missing.timp"))["ok"]), "a missing file is refused")


func _template() -> void:
	var t := LanguagePacks.template()
	check(t["format"] == LanguagePacks.TEMPLATE_FORMAT and (t["modules"] as Dictionary).has("app"), "template has the modules")
	check((t["modules"]["app"] as Dictionary).has("Settings") and str(t["modules"]["app"]["Settings"]).is_empty(), "template: English keys, empty translations")
	var dir := App.cache_dir("lang_test")
	t["modules"]["app"]["Settings"] = "Paramètres"
	Store.write_json(dir.path_join("t.json"), t)
	var r := LanguagePacks.data_from_template(dir.path_join("t.json"))
	check(not bool(r["ok"]), "a template without language code is refused")
	t["lang"] = "fr"
	t["name"] = "Français"
	Store.write_json(dir.path_join("t.json"), t)
	r = LanguagePacks.data_from_template(dir.path_join("t.json"))
	check(bool(r["ok"]) and r["data"]["lang"] == "fr", "filled template (%s)" % str(r.get("error", "")))
	check(LanguagePacks.install_data(r["data"]).is_empty() and LanguagePacks.messages("fr") == {"Settings": "Paramètres"}, "installed from the template, only the filled key")
	check(LanguagePacks.write_package(r["data"], dir.path_join("fr.timp")).is_empty(), "package from the template")
	LanguagePacks.remove("fr")
	check(bool(LanguagePacks.install_file(dir.path_join("fr.timp"))["ok"]) and LanguagePacks.is_installed("fr"), "its package installs")
	LanguagePacks.remove("fr")
	Store.write_json(dir.path_join("bad.json"), {"format": "other"})
	check(not bool(LanguagePacks.data_from_template(dir.path_join("bad.json"))["ok"]), "other JSON is no template")


## core/i18n_keys.json (the English keys for the template) must know every key the source catalogs translate.
func _keys_file() -> void:
	var keys := LanguagePacks.english_keys()
	var missing := 0
	for m: String in I18n.MODULES:
		var path := "res://%s/i18n_de.gd" % m
		if not ResourceLoader.exists(path):
			continue
		var de: Dictionary = (load(path) as GDScript).get_script_constant_map().get("DATA", {})
		var known: Dictionary = {}
		for k: Variant in keys.get(m, []):
			known[str(k)] = true
		for k: Variant in de:
			if not known.has(str(k)):
				missing += 1
	check(missing == 0, "core/i18n_keys.json is up to date (%d keys missing: run tools/build_languages.gd)" % missing)


## Fixes after the review: placeholders must match, origin, the language in use is loaded again after an update.
func _review_fixes() -> void:
	check(LanguagePacks.placeholders("Version %s of %d (%.1f) 100%%") == PackedStringArray(["s", "d", ".1f"]), "placeholders found (%s)" % str(LanguagePacks.placeholders("Version %s of %d (%.1f) 100%%")))
	check(LanguagePacks.install_data({"lang": "xx", "name": "X", "modules": {"app": {"Version %s": "Fassung", "Settings": "Einst-xx", "Use %s": "%s nutzen"}}}).is_empty(), "installed")
	var msgs := LanguagePacks.messages("xx")
	check(not msgs.has("Version %s") and msgs.get("Use %s", "") == "%s nutzen" and msgs.has("Settings"), "a translation without its %%s is left out (%s)" % str(msgs.keys()))
	check(LanguagePacks.installed().any(func(l: Dictionary) -> bool: return l["lang"] == "xx" and l["origin"] == "file"), "from a file: origin file")
	I18n.setup("xx")
	LanguagePacks.install_data({"lang": "xx", "name": "X", "version": "2", "modules": {"app": {"Settings": "Neu-xx"}}}, "official")
	check(I18n.language == "xx" and tr("Settings") == "Neu-xx", "the language in use is loaded again at once (%s)" % tr("Settings"))
	check(LanguagePacks.installed().any(func(l: Dictionary) -> bool: return l["lang"] == "xx" and l["origin"] == "official"), "official origin kept")
	I18n.setup(I18n.DEFAULT)
	LanguagePacks.remove("xx")
