extends Node
## enemiestab-fix (wave 9): regression tests for the review findings of docs/reports/fix-input/w9-enemiestab.md
##   1. no user-visible text points to the removed "Enemies view" any more (EN + DE)
##   2. a plain navigate("people") from another view ("Set up your group", "Manage players & characters", the
##      dashboard's character count) does not land on the bestiary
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
	await _t_people_plain_open()
	_t_legacy_args()
	await _t_shell_plain_people()
	await _t_shell_legacy_tab(1.0, "encounter")
	await _t_shell_legacy_tab(2.0, "tables")
	await _t_shell_legacy_tab(0.0, "")
	I18n.setup("en")
	print("enemiestabfix_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- 1. texts

const NEW_TEXTS := {
	"Tip: drag enemies from Players & characters → Enemies onto this card.": "Tipp: Gegner aus Spieler & Charaktere → Gegner auf diese Karte ziehen.",
	"This table has no rows to roll on. Add rows in Generators → Encounters → Encounter tables.": "Diese Tabelle hat keine Zeilen zum Würfeln. Lege Zeilen unter Generatoren → Begegnungen → Begegnungstabellen an.",
	"Show this monster in the bestiary (Players & characters → Enemies)": "Dieses Monster im Bestiarium zeigen (Spieler & Charaktere → Gegner)",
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

# ---------------------------------------------------------------- 2. plain people navigation

func _people() -> Control:
	var host := Control.new()
	host.size = Vector2(1100, 680)
	add_child(host)
	var view: Control = (load("res://people/people_view.gd") as GDScript).new()
	host.add_child(view)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return view


## What app/main.gd does when another view is shown and then the people view again.
func _leave_and_return(view: Control, args: Dictionary) -> void:
	view.visible = false
	view.visible = true
	view.call("open", args)


func _t_people_plain_open() -> void:
	var view := _people()
	await get_tree().process_frame
	view.call("open", {})
	check(str(view.get("_tab")) == "players", "first plain open shows Players")
	view.call("open", {"tab": "enemies"})
	check(str(view.get("_tab")) == "enemies", "explicit {tab = enemies} opens the bestiary")
	view.call("open", {})
	check(str(view.get("_tab")) == "enemies", "plain open while the view is showing (sidebar click on the active entry) keeps the tab")
	_leave_and_return(view, {})
	check(str(view.get("_tab")) == "players", "plain navigate(people) from another view leaves the bestiary: %s" % view.get("_tab"))
	view.call("open", {"tab": "party"})
	view.call("open", {"tab": "enemies"})
	_leave_and_return(view, {})
	check(str(view.get("_tab")) == "party", "... for the last people tab (party): %s" % view.get("_tab"))
	(view.get("_tab_buttons")["enemies"] as Button).emit_signal("pressed")
	check(str(view.get("_tab")) == "enemies", "the Enemies tab button still works")
	_leave_and_return(view, {"tab": "enemies"})
	check(str(view.get("_tab")) == "enemies", "explicit {tab = enemies} from another view still lands on the bestiary")
	_leave_and_return(view, {"ref": "cmp:srd:owlbear"})
	check(str(view.get("_tab")) == "enemies", "an enemy ref from another view still lands on the bestiary")
	_leave_and_return(view, {"tab": "characters"})
	check(str(view.get("_tab")) == "characters", "explicit tab from another view wins")
	view.call("open", {"tab": "npcs"})
	_leave_and_return(view, {})
	check(str(view.get("_tab")) == "npcs", "plain navigate keeps a people tab as it was")
	view.get_parent().queue_free()
	await get_tree().process_frame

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


func _t_shell_plain_people() -> void:
	App.set_setting("last_view", "dashboard")
	App.set_setting("enemies_view", {"sort": "name"})
	var main := await _main()
	var views: Dictionary = main.get("_views")
	App.navigate("people", {"tab": "enemies"})
	await get_tree().process_frame
	var ppl: Control = views.get("people")
	check(ppl != null and str(ppl.get("_tab")) == "enemies", "shell: people/enemies shown")
	# reviewer's scenario: campaign page → "Set up your group" (App.navigate("people") without args)
	App.navigate("campaigns", {})
	await get_tree().process_frame
	App.navigate("people")
	await get_tree().process_frame
	check(str(main.get("_current")) == "people" and str(ppl.get("_tab")) != "enemies", "shell: plain navigate(people) from the campaign page does not show the bestiary: %s" % ppl.get("_tab"))
	# dashboard character count, same call
	App.navigate("people", {"tab": "enemies"})
	App.navigate("dashboard", {})
	App.navigate("people")
	await get_tree().process_frame
	check(str(ppl.get("_tab")) != "enemies", "shell: plain navigate(people) from the dashboard does not show the bestiary")
	# old links still reach the bestiary
	App.navigate("dashboard", {})
	App.navigate("enemies", {"entry_id": "srd:owlbear"})
	await get_tree().process_frame
	check(str(main.get("_current")) == "people" and str(ppl.get("_tab")) == "enemies", "shell: old enemies link still opens the bestiary")
	await _free_main(main)


func _t_shell_legacy_tab(tab: float, section: String) -> void:
	_old_settings(tab)
	var main := await _main()
	var views: Dictionary = main.get("_views")
	var cur := str(main.get("_current"))
	if section.is_empty():
		check(cur == "people" and str((views.get("people") as Control).get("_tab")) == "enemies", "shell: old tab %d -> people/enemies (%s)" % [int(tab), cur])
	else:
		var gv: Control = views.get("generators")
		var enc: GenEncounters = gv.call("encounters") if gv != null else null
		check(cur == "generators", "shell: saved last_view 'enemies' with old tab %d opens Generators: %s" % [int(tab), cur])
		check(enc != null and enc.current_section() == section, "shell: ... Encounters → %s: %s" % [section, enc.current_section() if enc != null else "-"])
		var tabs: TabBar = gv.get("_tabs") if gv != null else null
		check(tabs != null and tabs.get_tab_title(tabs.current_tab) == I18n.t("Encounters"), "shell: ... on the Encounters tab")
	check(str(App.get_setting("last_view", "")) == cur, "shell: last_view migrated to %s" % cur)
	check(not (App.get_setting("enemies_view", {}) as Dictionary).has("tab"), "shell: old tab key consumed")
	check(not (main.get("_nav_buttons") as Dictionary).has("enemies"), "shell: no Enemies sidebar entry")
	await _free_main(main)
