extends "res://tests/combat_start_test.gd"
## Package 4, "Start a fight": the window (CombatStartDialog), its keyboard flow and its entry points (initiative tab,
## key I).   tools/godot.sh -s res://tools/test.gd -- res://tests/combat_start_dialog_test.gd

var _host: Control
var _pv: Control


func run() -> void:
	await Library.wait_idle()
	var cr: Dictionary = Library.create_item("creature", "Goblin", {"doc": {"name": "Goblin", "abilities": {"dex": 14}, "init_bonus": 2}})
	_creature_id = str(cr["id"])
	I18n.setup("en")
	get_tree().root.size = Vector2i(1100, 680)
	get_tree().root.theme = AppTheme.build()
	_host = Control.new()
	_host.theme = AppTheme.build()
	_host.size = Vector2(1100, 680)
	add_child(_host)
	await _start()
	_pv = (load("res://play/play_view.gd") as GDScript).new()
	_pv.size = Vector2(1100, 680)
	_host.add_child(_pv)
	await _frames(6)
	await _opens_from_button_and_key()
	await _keyboard_flow()
	await _cancel_changes_nothing()
	await _more_folded()
	await _invalid_stays_open()
	await _fits_every_design()
	await _german_texts()
	_pv.queue_free()
	get_tree().root.theme = null
	I18n.setup(I18n.DEFAULT)
	Play.stop()
	await _frames(2)


func _dialogs() -> Array:
	return get_tree().root.find_children("*", "ConfirmationDialog", true, false).filter(
		func(n: Node) -> bool: return (n as Window).visible and not n.is_queued_for_deletion())


func _close_all() -> void:
	for d: Window in _dialogs():
		d.hide()
		d.queue_free()
	await _frames(2)


func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	get_tree().root.push_input(ev)
	var up := ev.duplicate() as InputEventKey
	up.pressed = false
	get_tree().root.push_input(up)


func _panel() -> Node:
	var found := _pv.find_children("*", "PlayInitiativePanel", true, false)
	return found[0] if not found.is_empty() else null


func _fields(d: Window) -> Array:
	return d.find_children("*", "LineEdit", true, false)


func _opens_from_button_and_key() -> void:
	var panel := _panel()
	check(panel != null, "the initiative panel exists")
	if panel == null:
		return
	panel.call("rebuild")
	var start: Button = panel.get("_start")
	check(start.text == "Start a fight" and not start.disabled, "the primary button is “Start a fight” (%s)" % start.text)
	start.pressed.emit()
	await _frames(2)
	var ds := _dialogs()
	check(ds.size() == 1 and (ds[0] as Window).title == "Start a fight", "the button opens the window (%d)" % ds.size())
	await _close_all()
	_key(KEY_I)
	await _frames(2)
	check(_dialogs().size() == 1, "the key I opens the window")
	await _close_all()
	Play.initiative.add(PlayInitiative.combatant("X", "monster"))
	Play.initiative.start()
	panel.call("rebuild")
	_key(KEY_I)
	await _frames(2)
	check(_dialogs().is_empty(), "during a fight I opens nothing")
	check(start.text != "Start a fight", "during a fight the button is “Next turn” (%s)" % start.text)
	Play.initiative.clear()


func _keyboard_flow() -> void:
	await _start()
	var d := CombatStartDialog.open(_pv, func() -> void: _pv.call("open", {"tab": "initiative"}))
	await _frames(3)
	var fs := _fields(d)
	check(fs.size() == 2, "one field per character (%d)" % fs.size())
	if fs.size() < 2:
		return
	check(d.gui_get_focus_owner() == fs[0], "the first field has the focus")
	check((fs[0] as LineEdit).select_all_on_focus, "a field is selected whole when it gets the focus (typing replaces it)")
	check(d.size.y <= 420, "the window is as tall as its rows (%d px for 2 characters and 1 enemy)" % d.size.y)
	(fs[0] as LineEdit).insert_text_at_caret("15")
	var tab := InputEventKey.new()
	tab.keycode = KEY_TAB
	tab.pressed = true
	d.push_input(tab)
	await _frames(1)
	check(d.gui_get_focus_owner() == fs[1], "Tab goes to the next field")
	(fs[1] as LineEdit).insert_text_at_caret("9")
	(fs[1] as LineEdit).text_submitted.emit((fs[1] as LineEdit).text)
	await _frames(3)
	check(Play.initiative.round_no == 1, "Enter starts round 1")
	check(is_equal_approx(float(_pc("Ada").get("init", 0.0)), 15.0) and is_equal_approx(float(_pc("Bo").get("init", 0.0)), 9.0), "the typed values count")
	check(_dialogs().is_empty(), "the window closed")
	var pages: AppTabPages = _pv.get("_dock")
	check(pages != null and pages.current_key() == "initiative", "the side panel shows the initiative")
	Play.initiative.clear()


func _cancel_changes_nothing() -> void:
	await _start()
	Play.initiative.add(PlayInitiative.combatant("Ghost", "monster"))
	var before := JSON.stringify(Play.initiative.to_dict())
	var d := CombatStartDialog.open(_pv)
	await _frames(2)
	(_fields(d)[0] as LineEdit).insert_text_at_caret("18")
	d.get_cancel_button().pressed.emit()
	await _frames(2)
	check(JSON.stringify(Play.initiative.to_dict()) == before, "Cancel changes nothing")
	Play.initiative.clear()


func _more_folded() -> void:
	await _start()
	var d := CombatStartDialog.open(_pv)
	await _frames(2)
	var heads := d.find_children("*", "Button", true, false).filter(func(b: Node) -> bool: return (b as Button).text.begins_with("More on the map"))
	check(heads.size() == 1, "a fold “More on the map”")
	var boxes: Array = d.find_children("*", "CheckBox", true, false)
	var ogre: Array = boxes.filter(func(b: Node) -> bool: return (b as CheckBox).text.begins_with("Ogre"))
	check(ogre.size() == 1 and not (ogre[0] as CheckBox).is_visible_in_tree(), "the ogre is folded away")
	check(ogre.size() == 1 and not (ogre[0] as CheckBox).button_pressed, "and unchecked")
	if heads.size() == 1:
		var h0 := d.size.y
		(heads[0] as Button).pressed.emit()
		await get_tree().create_timer(0.5).timeout
		await _frames(3)
		check(ogre.size() == 1 and (ogre[0] as CheckBox).is_visible_in_tree(), "the fold opens")
		check(d.size.y > h0 + 20, "the window grows with the opened fold (%d → %d)" % [h0, d.size.y])
	await _close_all()


func _invalid_stays_open() -> void:
	await _start()
	var d := CombatStartDialog.open(_pv)
	await _frames(2)
	var f: LineEdit = _fields(d)[0]
	f.insert_text_at_caret("x")
	f.text_submitted.emit(f.text)
	await _frames(2)
	check(is_instance_valid(d) and d.visible, "a field that is not a number keeps the window open")
	check(Play.initiative.round_no == 0, "and starts nothing")
	check(is_instance_valid(d) and d.gui_get_focus_owner() == f, "the wrong field has the focus")
	await _close_all()


func _fits_every_design() -> void:
	await _start()
	var rows := CombatStart.candidates()
	var party: Array = rows["party"]
	var extra: Dictionary = (party[0] as Dictionary).duplicate()
	extra["name"] = "Cela"
	party.append(extra)
	var en: Array = rows["enemies"]
	for i in 8:
		var r: Dictionary = (en[0] as Dictionary).duplicate()
		r["name"] = "Goblin %d" % (i + 10)
		en.append(r)
	for b: Array in AppLooks.BUILTIN:
		var id := str(b[0])
		AppLooks.apply(id)
		get_tree().root.theme = AppTheme.build()
		var d := CombatStartDialog.open_rows(_pv, rows)
		await _frames(3)
		var sz := Vector2(d.size)
		check(sz.x <= 1100.0 and sz.y <= 680.0, "[%s] the window fits 1100 × 680 (%s)" % [id, str(sz)])
		var ok := d.get_ok_button()
		var r2 := Rect2(Vector2.ZERO, sz)
		check(r2.encloses(Rect2(ok.get_global_rect())), "[%s] “Fight!” is visible" % id)
		await _close_all()
	AppLooks.apply("standard")
	get_tree().root.theme = AppTheme.build()


func _german_texts() -> void:
	I18n.setup("de")
	await _start()
	var d := CombatStartDialog.open(_pv)
	await _frames(2)
	check(d.title == "Kampf beginnen" and d.get_ok_button().text == "Los", "German: “Kampf beginnen” / “Los” (%s / %s)" % [d.title, d.get_ok_button().text])
	await _close_all()
	I18n.setup("en")
