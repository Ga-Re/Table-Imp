extends Node
## Wave-5 integration regressions:
##  * one German translation per English key across ALL module catalogs (they are merged at runtime,
##    so a conflicting duplicate silently loses depending on the load order), and no chained
##    translations (German value = another English key)
##  * glossary: token kind "monster" is shown as "Enemy" / "Gegner" (Monster only as compendium type),
##    STR = STÄ, "Extinguish" unambiguous (German "Löschen" also means "Delete")
##  * settings deep links: play {tab = "tv"} selects the TV dock tab, notes {panel = "sync"} opens the sync panel

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	_test_catalogs()
	_test_glossary()
	await _test_play_tab()
	await _test_notes_sync_panel()
	I18n.setup("en")
	print("integrate_w5_test: %d failures" % failures)


func _test_catalogs() -> void:
	var seen := {}
	for m: String in I18n.MODULES:
		var path := "res://%s/i18n_de.gd" % m
		if not ResourceLoader.exists(path):
			continue
		var data: Variant = (load(path) as GDScript).get_script_constant_map().get("DATA")
		if not (data is Dictionary):
			continue
		for k: Variant in data:
			var v := str(data[k])
			if seen.has(k) and str(seen[k][1]) != v:
				check(false, "conflicting German for %s: %s=%s vs %s=%s" % [k, seen[k][0], seen[k][1], m, v])
			else:
				seen[k] = [m, v]
	# Godot auto-translates control texts a second time: a German value that is itself an English key
	# with a different translation shows the wrong word (was: "Kind" -> "Art" -> "Bilder",
	# "Wall" -> "Wand" -> "Zauberstab")
	for k: Variant in seen:
		var v2 := str(seen[k][1])
		if seen.has(v2) and str(seen[v2][1]) != v2:
			check(false, "chained translation %s -> %s -> %s (%s)" % [k, v2, seen[v2][1], seen[v2][0]])


func _test_glossary() -> void:
	I18n.setup("de")
	check(I18n.t("Enemy") == "Gegner", "Enemy -> Gegner")
	check(I18n.t("STR") == "STÄ", "STR -> STÄ, got " + I18n.t("STR"))
	check(I18n.t("Extinguish") != I18n.t("Delete"), "Extinguish must differ from Delete in German")
	check(I18n.t("Original file") == "Originaldatei", "Original file")
	var kinds: Array = EdForms.TOKEN_KINDS
	var labels := []
	for k: Array in kinds:
		labels.append(str(k[0]))
	check(labels.has("Enemy") and not labels.has("Monster"), "editor token kinds use Enemy: %s" % [labels])
	var t: Dictionary = (load("res://editor/tools/tool_token.gd") as GDScript).call("blank_template", "monster")
	check(str(t.get("name", "")) == "Gegner", "blank enemy token named Gegner in German, got " + str(t.get("name", "")))
	I18n.setup("en")


func _test_play_tab() -> void:
	App.set_setting("play_dock_tab", 0)
	var v: Control = (load("res://play/play_view.gd") as GDScript).new()
	add_child(v)
	await get_tree().process_frame
	v.call("open", {"tab": "tv"})
	var tabs: Array = v.get("TABS")
	var tv := -1
	for i in tabs.size():
		if str(tabs[i][0]) == "tv":
			tv = i
	check(tv >= 0 and str(App.get_setting("play_dock_tab", "")) == "tv", "play open({tab:tv}) stores the TV tab")
	var dock: AppTabPages = v.get("_dock")
	if dock != null:
		check(dock.current_key() == "tv", "play dock shows the TV tab")
	v.queue_free()
	await get_tree().process_frame


func _test_notes_sync_panel() -> void:
	var v: Control = (load("res://wiki/wiki_view.gd") as GDScript).new()       # the notes view is gone (wiki merge)
	add_child(v)
	await get_tree().process_frame
	var before := _windows()
	v.call("open", {"panel": "sync"})
	await get_tree().process_frame
	await get_tree().process_frame
	check(_windows() > before, "wiki open({panel:sync}) opens the sync panel")
	for c in get_tree().root.find_children("*", "Window", true, false):
		if c != get_tree().root:
			c.queue_free()
	v.queue_free()
	await get_tree().process_frame


func _windows() -> int:
	return get_tree().root.find_children("*", "Window", true, false).size()
