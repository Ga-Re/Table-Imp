extends Node
## Package 2, task 4: the one page header (AppHeader): buttons stay visible while there is room and move into "⋯"
## from the back when there is not (the main action last); every view uses it.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/app_header_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	I18n.setup("en")
	await _rule()
	await _views()
	I18n.setup(I18n.DEFAULT)


func _rule() -> void:
	var host := VBoxContainer.new()
	host.theme = AppTheme.build()
	add_child(host)
	var pressed := [0]
	var imp := UI.button("Import a lot of things", "download", func() -> void: pressed[0] += 1)
	var new := UI.primary("New item", "plus")
	var icon := UI.icon_button("ellipsis", "More actions")
	var h: AppHeader = UI.header("A rather long page title", [imp, new, icon], "A subtitle that is quite long and explains the page in many words")
	host.add_child(h)
	host.size = Vector2(1000, 80)
	await _frames(3)
	check(h is AppHeader, "UI.header gives an AppHeader")
	check(h.overflowed().is_empty() and not h.overflow_menu.visible, "1000 px: nothing in ⋯")
	var sub: Label = h.get_child(0).get_child(1)
	# narrower: the subtitle gives way first
	var cut_at := 0
	for w: int in range(1000, 400, -20):
		host.size = Vector2(w, 80)
		await _frames(3)
		if not sub.tooltip_text.is_empty():
			cut_at = w
			break
	check(cut_at > 0, "the subtitle gets cut at some width")
	check(h.overflowed().is_empty(), "%d px: the subtitle is cut while all buttons are still visible (%d moved)" % [cut_at, h.overflowed().size()])
	# then the last plain button, the main action last of all
	var moved_order: Array = []
	for w: int in [700, 600, 520, 440, 380, 320, 260]:
		host.size = Vector2(w, 80)
		await _frames(3)
		for b: Button in h.overflowed():
			if not moved_order.has(b):
				moved_order.append(b)
		check(h.get_combined_minimum_size().x <= h.size.x + 0.5, "%d px: the header fits (needs %d)" % [w, int(h.get_combined_minimum_size().x)])
	check(moved_order.size() == 2 and moved_order[0] == imp and moved_order[1] == new, "order: Import first, the main action last (%s)" % str(moved_order.map(func(b: Button) -> String: return b.text)))
	check(icon.is_visible_in_tree(), "icon buttons never move")
	check(h.overflow_menu.visible, "⋯ shown while buttons are in it")
	# the menu shows the current text and state and presses the button once
	imp.text = "Import now"
	imp.disabled = true
	h.overflow_menu.about_to_popup.emit()
	var pm := h.overflow_menu.get_popup()
	var idx := -1
	for i in pm.item_count:
		if pm.get_item_text(i) == "Import now":
			idx = i
	check(idx >= 0, "menu shows the button's current text")
	check(idx >= 0 and pm.is_item_disabled(idx), "menu shows the button disabled")
	imp.disabled = false
	h.overflow_menu.about_to_popup.emit()
	pm.id_pressed.emit(pm.get_item_id(idx))
	check(pressed[0] == 1, "choosing it presses the button once (%d)" % pressed[0])
	# a button the owner hides is not offered
	imp.visible = false
	h.overflow_menu.about_to_popup.emit()
	var listed := false
	for i in pm.item_count:
		listed = listed or pm.get_item_text(i) == "Import now"
	check(not listed, "a hidden button is not in the menu")
	imp.visible = true
	host.size = Vector2(1000, 80)
	await _frames(3)
	check(h.overflowed().is_empty() and imp.is_visible_in_tree() and new.is_visible_in_tree(), "back to 1000 px: all buttons visible again")
	host.queue_free()
	await _frames(1)


func _views() -> void:
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/campaign_shot_seed.gd") as GDScript).call("seed_all")
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	var cid := str(d["campaign"]["id"])
	var sc: Dictionary = d["scenes"]["entrance"]
	for def: Array in [["notes", {}], ["wiki", {}], ["campaigns", {"campaign_id": cid}], ["campaigns", {"campaign_id": cid, "session_id": str(sc["session_id"])}],
			["campaigns", {"campaign_id": cid, "session_id": str(sc["session_id"]), "scene_id": str(sc["id"])}], ["market", {}], ["library", {}], ["people", {}]]:
		App.navigate(str(def[0]), def[1])
		await _frames(8)
		var v: Node = main.get("_views")[str(def[0])]
		var heads := v.find_children("*", "AppHeader", true, false).filter(func(n: Node) -> bool: return (n as Control).is_visible_in_tree())
		check(not heads.is_empty(), "%s %s: the page header is an AppHeader" % [def[0], str(def[1].keys())])
	# dashboard: "Sync notes" only with a sync target
	App.navigate("dashboard")
	await _frames(6)
	var dv: Node = main.get("_views")["dashboard"]
	var sync_btn := _button(dv, tr("Sync notes"))
	check(sync_btn == null or not sync_btn.is_visible_in_tree(), "dashboard without a sync target: no Sync notes button")
	NotesSync.add_target("folder", "Test", {"path": OS.get_environment("DMC_WORKSPACE").path_join("sync-target")})
	dv.set("_dirty", true)
	App.navigate("notes")
	await _frames(2)
	App.navigate("dashboard")
	await _frames(6)
	sync_btn = _button(dv, tr("Sync notes"))
	check(sync_btn != null and sync_btn.is_visible_in_tree(), "dashboard with a sync target: Sync notes is there")
	main.queue_free()
	await _frames(2)


func _button(root: Node, text: String) -> Button:
	for b: Node in root.find_children("*", "Button", true, false):
		if (b as Button).text == text:
			return b
	return null
