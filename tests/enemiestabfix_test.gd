extends Node
## enemiestab-fix (wave 9): regression tests for the review findings of docs/reports/fix-input/w9-enemiestab.md
##   1. no user-visible text points to the removed "Enemies view" any more (EN + DE); bestiary merge (December 2026): the
##      Compendium and enemies/ no longer point to the people view's Enemies tab either
##   2. (removed with the bestiary merge: the people view's tab mechanics — the bestiary is the Compendium's Monster area)
##   3. a saved last_view "enemies" whose old "enemies_view.tab" was Random encounter / Encounter tables opens
##      Generators → Encounters (once), not the bestiary — old settings file format as fixture
##   tools/godot.sh -s res://tools/test.gd -- res://tests/enemiestabfix_test.gd

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	I18n.setup("en")
	get_tree().root.theme = AppTheme.build()
	_t_texts()
	_t_no_people_links()
	_t_legacy_args()
	await _t_shell_legacy_tab(1.0, "encounter")
	await _t_shell_legacy_tab(2.0, "tables")
	await _t_shell_legacy_tab(0.0, "")
	I18n.setup("en")
	print("enemiestabfix_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- 1. texts

## (bestiary merge: the Compendium's "Show this monster in the bestiary …" is gone; the scene card's drag tip names the
## Compendium once campaign/scene_detail.gd is switched — neither is checked here any more)
const NEW_TEXTS := {
	"This table has no rows to roll on. Add rows in Generators → Encounters → Encounter tables.": "Diese Tabelle hat keine Zeilen zum Würfeln. Lege Zeilen unter Generatoren → Begegnungen → Begegnungstabellen an.",
}
const STALE := ["Enemies view", "Enemies area", "in Enemies → Encounter", "Ansicht „Gegner“", "Bereich Gegner", "unter Gegner → Begegnungstabellen"]
const SCAN_DIRS := ["res://campaign", "res://compendium", "res://people", "res://enemies", "res://gen", "res://app"]


func _t_texts() -> void:
	var src := FileAccess.get_file_as_string("res://campaign/scene_detail.gd") + FileAccess.get_file_as_string("res://campaign/encounter_roll.gd") \
		+ FileAccess.get_file_as_string("res://compendium/compendium_view.gd")
	for en: String in NEW_TEXTS:
		check(src.contains("\"" + en + "\""), "source uses the new text: %s" % en)
	I18n.setup("de")
	for en: String in NEW_TEXTS:
		check(I18n.t(en) == NEW_TEXTS[en], "German: %s -> %s" % [en, I18n.t(en)])
	I18n.setup("en")
	# no string literal (EN source or DE catalog value) in the touched modules still names the removed view
	var hits: Array = []
	for dir: String in SCAN_DIRS:
		for f: String in DirAccess.get_files_at(dir):
			if not f.ends_with(".gd"):
				continue
			var lines := FileAccess.get_file_as_string(dir.path_join(f)).split("\n")
			for i in lines.size():
				var line := lines[i].strip_edges()
				if line.begins_with("#"):
					continue
				var code := line.get_slice("   #", 0)
				for s: String in STALE:
					if code.contains("\"") and code.contains(s):
						hits.append("%s:%d %s" % [dir.path_join(f), i + 1, s])
	check(hits.is_empty(), "no user-visible text names the removed Enemies view: %s" % [hits])


## Bestiary merge (December 2026): monsters and own enemies live in the Compendium; nothing in compendium/ or enemies/ sends
## the GM to the (removed) people view's Enemies tab or names it.
func _t_no_people_links() -> void:
	var hits: Array = []
	for dir: String in ["res://compendium", "res://enemies"]:
		for f: String in DirAccess.get_files_at(dir):
			if not f.ends_with(".gd") or f.begins_with("i18n_"):
				continue
			var text := FileAccess.get_file_as_string(dir.path_join(f))
			for s: String in ["\"tab\": \"enemies\"", "Players & characters → Enemies", "in the bestiary"]:
				if text.contains(s):
					hits.append("%s: %s" % [f, s])
	check(hits.is_empty(), "no link or text to the people view's Enemies tab in compendium/ and enemies/: %s" % [hits])

# ---------------------------------------------------------------- 3. legacy last_view migration

## Old settings file format (wave 5–8): the retired Enemies view stored its tab index; JSON numbers are floats.
func _old_settings(tab: float) -> void:
	var txt := '{"last_view": "enemies", "enemies_view": {"tab": %s, "sort": "cr", "filters_open": false, "source": "all", "type": "", "size": "", "env": "", "cr_min": "", "cr_max": "", "group": "", "split": 400.0}}' % str(tab)
	var old: Dictionary = JSON.parse_string(txt)
	for k: String in old:
		App.set_setting(k, old[k])


func _t_legacy_args() -> void:
	_old_settings(1.0)
	check(Views.legacy_args("enemies", {}) == {"generator": true}, "old tab 1 (Random encounter) -> generator args")
	var st: Dictionary = App.get_setting("enemies_view", {})
	check(not st.has("tab") and str(st.get("sort", "")) == "cr" and float(st.get("split", 0)) == 400.0, "tab key consumed, bestiary keys kept: %s" % [st])
	check(Views.legacy_args("enemies", {}) == {}, "... only once")
	_old_settings(2.0)
	check(Views.legacy_args("enemies", {}) == {"tables": true}, "old tab 2 (Encounter tables) -> tables args")
	_old_settings(0.0)
	check(Views.legacy_args("enemies", {}) == {}, "old tab 0 (Bestiary) -> bestiary")
	_old_settings(2.0)
	check(Views.legacy_args("enemies", {"entry_id": "srd:owlbear"}) == {"entry_id": "srd:owlbear"}, "explicit args win")
	check((App.get_setting("enemies_view", {}) as Dictionary).has("tab"), "... and leave the old key alone")
	check(Views.legacy_args("people", {}) == {}, "other ids pass through")
	check(Views.resolve("enemies", Views.legacy_args("enemies", {}))["view"] == "generators", "route target for old tab 2 = generators")
	App.set_setting("enemies_view", {"sort": "cr"})
	check(Views.legacy_args("enemies", {}) == {}, "no tab key -> bestiary")
	check(Views.resolve("enemies", Views.legacy_args("enemies", {}))["view"] == "compendium", "route target without an old tab key = the compendium's monsters")

# ---------------------------------------------------------------- app shell

func _main() -> Control:
	var main: Control = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	for _i in 4:
		await get_tree().process_frame
	return main


func _free_main(main: Control) -> void:
	main.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


func _t_shell_legacy_tab(tab: float, section: String) -> void:
	App.set_setting("start_screen", false)           # the start screen (Dec 2026) would open first
	_old_settings(tab)
	var main := await _main()
	var views: Dictionary = main.get("_views")
	var cur := str(main.get("_current"))
	if section.is_empty():
		var comp: Control = views.get("compendium")
		check(cur == "compendium" and comp != null and not views.has("people") and not views.has("enemies"), "shell: old tab %d -> the compendium (%s)" % [int(tab), cur])
	else:
		var gv: Control = views.get("generators")
		var enc: GenEncounters = gv.call("encounters") if gv != null else null
		check(cur == "generators", "shell: saved last_view 'enemies' with old tab %d opens Generators: %s" % [int(tab), cur])
		check(enc != null and enc.current_section() == section, "shell: ... Encounters → %s: %s" % [section, enc.current_section() if enc != null else "-"])
		var tabs: AppTabs = gv.get("_tabs") if gv != null else null
		check(tabs != null and tabs.current_key() == "encounter", "shell: ... on the Encounters tab")
	check(str(App.get_setting("last_view", "")) == cur, "shell: last_view migrated to %s" % cur)
	check(not (App.get_setting("enemies_view", {}) as Dictionary).has("tab"), "shell: old tab key consumed")
	check(not (main.get("_nav_buttons") as Dictionary).has("enemies"), "shell: no Enemies sidebar entry")
	await _free_main(main)
