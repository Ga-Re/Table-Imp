extends Node
## Design and icon packages (app shell step 5).   tools/godot.sh -s res://tools/test.gd -- res://tests/look_packs_test.gd
## Uses the packages in official-packages/ (made by tools/build_app_packs.gd); installs only into the isolated folders.

var failures := 0
const LUCIDE := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"#ffffff\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\" ><path d=\"M4 4h16\" /></svg>"


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	var iso := OS.get_environment("DMC_WORKSPACE")
	check(LookPacks.dir().begins_with(iso) and IconPacks.dir().begins_with(iso), "isolated folders")
	_styles()
	_icon_packs()
	_designs()
	_look_packs()
	_export_filter()
	check(MarketSourceFile.APP_ONLY.has("look") and MarketSourceFile.APP_ONLY.has("icons"), "design and icon packages are not offered in the marketplace")
	AppLooks.apply("standard")


func _styles() -> void:
	check(IconPacks.styled(LUCIDE, {}) == LUCIDE, "no style, no change")
	var s := IconPacks.styled(LUCIDE, {"stroke": 1.5, "cap": "square", "join": "miter"})
	check(s.contains("stroke-width=\"1.5\"") and s.contains("stroke-linecap=\"square\"") and s.contains("stroke-linejoin=\"miter\""), "stroke, cap, join (%s)" % s)
	var g := IconPacks.styled(LUCIDE, {"glow": 0.5})
	check(g.contains("<g stroke-width=\"5\"") and g.count("<path") == 2 and g.ends_with("</svg>"), "glow: a wide faint copy under the line (%s)" % g)
	check(IconPacks.styled(LUCIDE, {"stroke": 99, "cap": "nonsense"}).contains("stroke-width=\"4\"") and IconPacks.styled(LUCIDE, {"cap": "nonsense"}) == LUCIDE, "limits")
	var img := Image.new()
	check(img.load_svg_from_string(g, 1.0) == OK, "a glowing icon still draws")


func _icon_packs() -> void:
	var path := ProjectSettings.globalize_path("res://official-packages/icons-phosphor-bold.timp")
	check(FileAccess.file_exists(path), "the official icon package exists (tools/build_app_packs.gd)")
	var r := IconPacks.install_file(path)
	check(bool(r["ok"]) and r["id"] == "phosphor-bold", "installed (%s)" % str(r))
	check(IconPacks.installed().any(func(p: Dictionary) -> bool: return p["id"] == "phosphor-bold" and int(p["count"]) == 220), "all 220 icons")
	AppLooks.apply("scifi")
	check(IconPacks.design_has_icons() and IconPacks.svg("house").contains("stroke-linecap=\"square\""), "without a choice the design draws the icons")
	var before := IconPacks.signature()
	App.set_setting(IconPacks.SETTING, "phosphor-bold")
	IconPacks.refresh()
	check(IconPacks.signature() != before and IconPacks.svg("house").contains("viewBox=\"0 0 256 256\""), "the chosen package wins")
	check(UI.icon("house", 18) != null, "a package icon draws")
	App.set_setting(IconPacks.SETTING, IconPacks.PLAIN)
	IconPacks.refresh()
	check(IconPacks.svg("house") == str(IconData.DATA["house"]), "built-in icons as they are")
	App.set_setting(IconPacks.SETTING, "phosphor-bold")
	IconPacks.remove("phosphor-bold")
	check(IconPacks.chosen().is_empty() and not IconPacks.is_installed("phosphor-bold"), "removed: back to the design's icons")
	var huge := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"8000\" height=\"8000\" viewBox=\"0 0 24 24\"><path d=\"M4 4h16\"/></svg>"
	check(not bool(IconPacks.install_data({"id": "big", "icons": {"a": huge}})["ok"]), "icons that declare a huge size are refused")
	check(IconPacks.declared_width(LUCIDE) == 24.0 and IconPacks.declared_width("<svg viewBox=\"0 0 256 256\">") == 256.0, "declared widths")
	for bad: Dictionary in [{"id": "x", "icons": {}}, {"id": "", "icons": {"a": "<svg/>"}}, {"id": "y", "icons": {"a": "<svg><script>x</script></svg>"}}, {"id": "lucide", "icons": {"a": LUCIDE}}]:
		check(not bool(IconPacks.install_data(bad)["ok"]), "refused: %s" % str(bad).left(60))
	check(LookChoice.has_icons("scifi") and not LookChoice.has_icons("standard"), "which designs bring icons")


func _designs() -> void:
	for id: String in ["parchment", "scifi", "grove", "infernal", "nautical", "celestial", "crypt", "minimal", "cyberpunk"]:
		var r := AppLooks.read("res://ui/designs/%s/design.json" % id)
		check(not r.has("error") and (r["problems"] as Array).is_empty(), "%s: a usable design (%s)" % [id, str(r.get("error", r.get("problems", "")))])
		var doc: Dictionary = r.get("doc", {})
		check(doc.get("icons") is Dictionary, "%s: brings icons" % id)
		var font := str((doc.get("heading", {}) as Dictionary).get("file", ""))
		check(not font.is_empty() and FileAccess.file_exists("res://ui/designs/%s/%s" % [id, font]), "%s: its font is there" % id)
		check(Array(DirAccess.get_files_at("res://ui/designs/" + id)).any(func(f: String) -> bool: return f.ends_with("-OFL.txt")), "%s: with the font licence" % id)
		AppLooks.apply(id)
		var hf := AppDesign.heading_font(ThemeDB.fallback_font)
		check(AppLooks.current == id and (hf is FontFile or hf is FontVariation), "%s: applied, heading font from the design" % id)
		check(AppLooks.contrast(AppTheme.TEXT, AppTheme.BG) > 7.0, "%s: text reads well" % id)


func _look_packs() -> void:
	# a design package under an id the app does not know: it comes from the settings folder
	var src := App.cache_dir("look_test").path_join("src")
	Store.ensure_dir(src)
	for f in DirAccess.get_files_at("res://ui/designs/scifi"):
		if f.get_extension() in LookPacks.KEEP:
			Store.write_bytes(src.path_join(f), FileAccess.get_file_as_bytes("res://ui/designs/scifi/" + f))
	var path := App.cache_dir("look_test").path_join("t.timp")
	check(LookPacks.write_package(src, path, {"id": "testlook", "title": "Test look", "version": "2"}).is_empty(), "package written")
	check(PackDialog.is_app_package(Packages.inspect(path)), "recognised as an app package")
	var r := LookPacks.install_file(path)
	check(bool(r["ok"]) and r["id"] == "testlook" and LookPacks.is_installed("testlook"), "installed (%s)" % str(r))
	check(AppLooks._builtin("testlook").size() == 2 and AppLooks.choices().any(func(c: Array) -> bool: return c[1] == "testlook"), "can be chosen")
	AppLooks.apply("testlook")
	check(AppLooks.current == "testlook" and AppTheme.ACCENT == Color("#4fd1e8") and not AppDesign.parts.is_empty(), "in use: colours and pictures from the package")
	LookPacks.remove("testlook")
	AppLooks.apply("testlook")
	check(AppLooks.current == "standard" and not AppLooks.choices().any(func(c: Array) -> bool: return c[1] == "testlook"), "removed: standard again")
	# the official ones install too
	var off := LookPacks.install_file(ProjectSettings.globalize_path("res://official-packages/design-parchment.timp"))
	check(bool(off["ok"]) and FileAccess.file_exists(LookPacks.folder_of("parchment").path_join("preview.png")), "official design package with its picture")
	LookPacks.remove("parchment")
	check(not bool(LookPacks.install_file(ProjectSettings.globalize_path("res://official-packages/language-de.timp"))["ok"]), "a language package is no design")
	var v := LookPacks.install_file(ProjectSettings.globalize_path("res://official-packages/design-dwarf.timp"), "official")
	check(bool(v["ok"]) and LookPacks.installed().any(func(p: Dictionary) -> bool: return p["id"] == "dwarf" and p["version"] == "1.0" and p["origin"] == "official"), "the installed design knows its package version and origin")
	LookPacks.remove("dwarf")


## The design packages stay out of the app (export filter): only the standard design is built in.
func _export_filter() -> void:
	var cfg := FileAccess.get_file_as_string("res://export_presets.cfg")
	for d in DirAccess.get_directories_at("res://ui/designs"):
		if d != "standard":
			check(cfg.contains("ui/designs/%s/*" % d), "export leaves out ui/designs/%s" % d)
		check(AppLooks.BUILTIN.any(func(b: Array) -> bool: return b[0] == d), "%s is listed in AppLooks.BUILTIN" % d)
