extends Node
## Package 2, tasks 2 + 3: every place with tabs uses the one tab strip (AppTabs / AppTabPages) and keeps what it
## remembered.   tools/godot.sh -s res://tools/test.gd -- res://tests/tab_sites_test.gd

var failures := 0
var main: Node


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	I18n.setup("en")
	var d: Dictionary = (load("res://tests/campaign_shot_seed.gd") as GDScript).call("seed_all")
	main = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	await _planning(d)
	await _settings()
	await _dialogs(d)
	if has_method("_views_task3"):
		await call("_views_task3", d)
	main.queue_free()
	await _frames(2)
	I18n.setup(I18n.DEFAULT)


func _no_old_tabs(n: Node, what: String) -> void:
	var old := n.find_children("*", "TabContainer", true, false)
	check(old.is_empty(), "%s: no TabContainer left (%d)" % [what, old.size()])
	for b: Node in n.find_children("*", "TabBar", true, false):
		check(b.get_parent() is AppTabs, "%s: every TabBar belongs to an AppTabs (%s)" % [what, str(b.get_path())])


func _planning(d: Dictionary) -> void:
	var cid := str(d["campaign"]["id"])
	var sc: Dictionary = d["scenes"]["entrance"]
	App.navigate("campaigns", {"campaign_id": cid})
	await _frames(8)
	var view: CampaignView = main.get("_views")["campaigns"]
	for what: String in ["campaign", "session", "scene"]:
		match what:
			"session": App.navigate("campaigns", {"campaign_id": cid, "session_id": str(d["sessions"][1]["id"])})
			"scene": App.navigate("campaigns", {"campaign_id": cid, "session_id": str(sc["session_id"]), "scene_id": str(sc["id"])})
		await _frames(8)
		var p := view.detail_panel()
		check(not p.find_children("*", "AppTabPages", true, false).is_empty(), "%s page has AppTabPages" % what)
		_no_old_tabs(p, what + " page")
	# the scene: states and counts as badges, not as text in the titles
	var panel := view.detail_panel() as SceneDetailPanel
	var tabs: AppTabPages = panel.get("_tabs")
	panel.doc["map_id"] = ""
	panel.doc["handouts"] = [{}, {}]
	panel.call("_refresh_counts")
	check(tabs.tabs.badge("map").is_empty(), "scene without a map: no map badge (%s)" % str(tabs.tabs.badge("map")))
	check(tabs.tabs.badge("handouts") == {"text": "2", "kind": "count"}, "2 handouts: count badge (%s)" % str(tabs.tabs.badge("handouts")))
	panel.doc["map_id"] = "gone-" + str(Time.get_ticks_usec())
	panel.call("_refresh_counts")
	check(str(tabs.tabs.badge("map").get("kind")) == "warn", "map missing from the library: warning badge")
	var a_map := ""
	for id in Library.query_ids({"kind": "map"}):
		a_map = str(id)
		break
	if not a_map.is_empty():
		panel.doc["map_id"] = a_map
		panel.call("_refresh_counts")
		check(str(tabs.tabs.badge("map").get("kind")) == "ok", "map linked: check badge")
	for i in tabs.tabs.bar.tab_count:
		var t := tabs.tabs.bar.get_tab_title(i)
		check(not (t.contains("✓") or t.contains("!") or t.contains("(")), "scene tab title without marks: “%s”" % t)
	# the scene tab is remembered across scenes
	tabs.select("encounter")
	await _frames(2)
	var other: Dictionary = d["scenes"].values().filter(func(s: Dictionary) -> bool: return str(s["id"]) != str(sc["id"]))[0]
	App.navigate("campaigns", {"campaign_id": cid, "session_id": str(other["session_id"]), "scene_id": str(other["id"])})
	await _frames(8)
	var tabs2: AppTabPages = view.detail_panel().get("_tabs")
	check(tabs2.current_key() == "encounter", "another scene opens on the same tab (%s)" % tabs2.current_key())
	view.scene_tab = 0


func _settings() -> void:
	App.navigate("settings", {"tab": "notes"})
	await _frames(6)
	var v: Node = main.get("_views")["settings"]
	_no_old_tabs(v, "settings")
	var tabs: AppTabPages = v.get("_tabs")
	check(tabs != null and tabs.current_key() == "notes", "settings open on the asked tab")
	# the sections stand at the left instead of a tab strip
	check(not tabs.tabs.is_visible_in_tree(), "settings have no tab strip")
	var nav: Dictionary = v.get("_nav")
	var on := func() -> Array: return nav.keys().filter(func(k: String) -> bool: return (nav[k] as Button).button_pressed)
	check(on.call() == ["notes"], "the open section is marked (%s)" % [on.call()])
	(nav["table"] as Button).pressed.emit()
	check(tabs.current_key() == "table" and on.call() == ["table"], "a click opens the section (%s)" % [on.call()])
	check((nav["table"] as Button).get_global_rect().end.x <= tabs.get_global_rect().position.x, "the list stands left of the page")
	(nav["notes"] as Button).pressed.emit()
	App.navigate("dashboard")
	await _frames(3)
	App.navigate("settings")
	await _frames(4)
	check(tabs.current_key() == "notes", "settings remember the tab (%s)" % tabs.current_key())


func _dialogs(d: Dictionary) -> void:
	var dlg := SyncPanel.open(main, "log")
	await _frames(3)
	_no_old_tabs(dlg, "sync dialog")
	var sp := dlg.find_children("*", "SyncPanel", true, false)
	check(not sp.is_empty() and (sp[0].get("_tabs") as AppTabPages).current_key() == "log", "sync dialog opens on the log tab")
	dlg.queue_free()
	var meet := AtlasMeetPanel.choose(main, str(d["campaign"]["id"]), "", Vector2.ZERO, func(_r: Dictionary) -> void: pass)
	await _frames(3)
	_no_old_tabs(meet, "world map encounter dialog")
	check(not meet.find_children("*", "AppTabPages", true, false).is_empty(), "world map encounter dialog has AppTabPages")
	meet.queue_free()
	await _frames(2)


## Task 3: generators, marketplace, compendium (the people view is gone: wiki merge).
func _views_task3(_d: Dictionary) -> void:
	for id: String in ["generators", "market", "compendium"]:
		App.navigate(id)
		await _frames(8)
		var v: Node = main.get("_views")[id]
		_no_old_tabs(v, id)
		var strips := v.find_children("*", "AppTabs", true, false)
		check(strips.size() >= 1, "%s has an AppTabs (%d)" % [id, strips.size()])
		check(v.get("_tabs") is AppTabs, "%s._tabs is the AppTabs" % id)
	# marketplace: the tabs stand below the header, the download count is a badge
	var mv: Node = main.get("_views")["market"]
	var mt: AppTabs = mv.get("_tabs")
	var in_header := false
	for h: Node in mv.find_children("*", "HBoxContainer", true, false):
		if h.is_ancestor_of(mt) and h.find_children("*", "Label", true, false).any(func(l: Label) -> bool: return l.text == tr("Marketplace")):
			in_header = true
	check(not in_header, "marketplace: the tabs are not in the header row")
	check(mt.badge("downloads").is_empty(), "marketplace: no downloads, no badge")
	var jobs: Array = Downloads.get("_jobs")
	var fake := {"id": "fake-job", "state": Downloads.ACTIVE_STATES[0]}
	jobs.append(fake)
	mv.call("_update_tab_titles")
	check(mt.badge("downloads") == {"text": "1", "kind": "count"}, "marketplace: one download = badge 1 (%s)" % str(mt.badge("downloads")))
	jobs.erase(fake)
	mv.call("_update_tab_titles")
	# compendium: sources are a tab, no back button
	App.navigate("compendium", {"tab": "sources"})
	await _frames(6)
	var cv: Node = main.get("_views")["compendium"]
	check((cv.get("_tabs") as AppTabs).current_key() == "sources", "compendium: {tab = sources} opens the sources tab")
	check((cv.get("_sources_panel") as Control).visible, "compendium: the sources are shown")
	for b: Node in cv.find_children("*", "Button", true, false):
		check((b as Button).text != tr("Back to compendium"), "compendium: no back button")
	# generators remember their tab
	var gv: Node = main.get("_views")["generators"]
	var gt: AppTabs = gv.get("_tabs")
	var last := str(gt.keys()[gt.keys().size() - 1])
	gt.select(last, true)
	App.navigate("dashboard")
	await _frames(3)
	App.navigate("generators")
	await _frames(4)
	check(gt.current_key() == last, "generators remember the tab (%s)" % gt.current_key())
