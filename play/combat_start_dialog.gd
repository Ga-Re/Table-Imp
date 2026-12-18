class_name CombatStartDialog
extends RefCounted
## The window "Start a fight": the party with one field each (the initiative a player rolled; empty = the app rolls),
## the enemies the party sees (or the selection) ticked, everything else on the level folded under "More on the map".
## Tab moves through the fields, Enter starts the fight, Esc / Cancel leaves the initiative as it was.


## For the running scene (CombatStart.candidates()). on_started runs after round 1 began.
static func open(owner: Node, on_started: Callable = Callable()) -> ConfirmationDialog:
	return open_rows(owner, CombatStart.candidates(), on_started)


static func open_rows(owner: Node, rows: Dictionary, on_started: Callable = Callable()) -> ConfirmationDialog:
	var d := ConfirmationDialog.new()
	d.title = I18n.t("Start a fight")
	d.ok_button_text = I18n.t("Fight!")
	d.cancel_button_text = I18n.t("Cancel")
	d.dialog_hide_on_ok = false
	d.min_size = Vector2i(UI.s(440), 0)
	var body := UI.vbox([], 10)
	var fields: Array[LineEdit] = []
	var field_row: Array[int] = []           # fields[i] belongs to party[field_row[i]]
	var error := _note(I18n.t("Only numbers, e.g. 15 or 12,5."))
	error.add_theme_color_override("font_color", AppTheme.DANGER)
	error.visible = false
	# the party
	body.add_child(UI.h3(I18n.t("Party")))
	var party: Array = rows.get("party", [])
	if party.is_empty():
		body.add_child(_note(I18n.t("No characters in this campaign.")))
	else:
		body.add_child(_note(I18n.t("Initiative (empty = the app rolls)")))
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", UI.s(12))
		grid.add_theme_constant_override("v_separation", UI.s(6))
		for pi in party.size():
			var r: Dictionary = party[pi]
			if str(r["type"]) != "pc":
				# already in the list (a guest added by hand): ticked, keeps its value – no field
				var keep := UI.check(str(r["name"]), bool(r["checked"]), func(on: bool) -> void: r["checked"] = on)
				keep.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				keep.focus_mode = Control.FOCUS_NONE
				grid.add_child(keep)
				var val := UI.muted(str(r["value"]) if not str(r["value"]).is_empty() else "–")
				val.size_flags_horizontal = Control.SIZE_SHRINK_END
				grid.add_child(val)
				continue
			var le := UI.line_edit("–", str(r["value"]))
			le.select_all_on_focus = true
			le.custom_minimum_size.x = UI.s(72)
			le.size_flags_horizontal = Control.SIZE_SHRINK_END
			le.alignment = HORIZONTAL_ALIGNMENT_CENTER
			le.editable = bool(r["checked"])
			le.text_changed.connect(func(_t: String) -> void: le.remove_theme_color_override("font_color"))
			d.register_text_enter(le)
			var cb := UI.check(str(r["name"]), bool(r["checked"]), func(on: bool) -> void:
				r["checked"] = on
				le.editable = on)
			cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cb.focus_mode = Control.FOCUS_NONE        # Tab goes from field to field
			grid.add_child(cb)
			grid.add_child(le)
			fields.append(le)
			field_row.append(pi)
		body.add_child(grid)
		body.add_child(error)
	# the enemies
	var selection := not Play.selected_tokens.is_empty()
	body.add_child(UI.h3(I18n.t("Selected") if selection else I18n.t("Enemies")))
	var enemies: Array = rows.get("enemies", [])
	if enemies.is_empty():
		body.add_child(_note(I18n.t("No enemy in sight – tick one under “More on the map” or add enemies later.")))
	else:
		body.add_child(_list(enemies))
	var more: Array = rows.get("more", [])
	var scroll := UI.scroll(body)
	var cap := [680.0]          # filled in below, once the window's room is known
	# as tall as the rows need, at most what the window has room for (the rest scrolls)
	var fit := func() -> void:
		if not is_instance_valid(d):
			return
		var need := body.get_combined_minimum_size()
		scroll.custom_minimum_size = Vector2(need.x + UI.s(16), minf(need.y, float(cap[0])))
		d.reset_size()
	if not more.is_empty():
		body.add_child(UI.fold(I18n.t("More on the map (%d)") % more.size(), _list(more), false, func(_open: bool) -> void:
			# after the fold's animation: grow or shrink the window with it
			(Engine.get_main_loop() as SceneTree).create_timer(0.25).timeout.connect(fit)))
	d.add_child(scroll)
	d.confirmed.connect(func() -> void:
		for i in fields.size():                    # the fields are read when the fight starts
			(party[field_row[i]] as Dictionary)["value"] = fields[i].text
		var bad := CombatStart.invalid_rows(rows)
		if not bad.is_empty():
			var first: LineEdit = null
			for i in fields.size():
				if bad.has(field_row[i]):
					fields[i].add_theme_color_override("font_color", AppTheme.DANGER)
					if first == null:
						first = fields[i]
			error.visible = true
			first.grab_focus()
			first.select_all()
			return
		if Play.initiative.in_combat():
			# P8: a fight started meanwhile (another way): its ticked figures join it, nobody is dropped from it
			var ids := PackedStringArray()
			for k: String in ["enemies", "more"]:
				for r: Dictionary in rows.get(k, []):
					if bool(r["checked"]) and str(r["type"]) == "token" and str(r["combatant_id"]).is_empty():
						ids.append(str(r["token_id"]))
			Play.flow.join_combat(ids)
			d.hide()
			d.queue_free()
			if on_started.is_valid():
				on_started.call()
			return
		if CombatStart.begin(rows):
			d.hide()
			d.queue_free()
			if on_started.is_valid():
				on_started.call())
	d.canceled.connect(d.queue_free)
	d.close_requested.connect(d.queue_free)
	var host: Node = owner.get_window() if owner != null and owner.is_inside_tree() else (Engine.get_main_loop() as SceneTree).root
	host.add_child(d)
	var room := 680.0
	if host is Window:
		room = float((host as Window).size.y)
	cap[0] = maxf(UI.s(160), room - UI.s(170))
	fit.call()
	d.popup_centered()
	if not fields.is_empty():
		fields[0].grab_focus.call_deferred()
	else:
		d.get_ok_button().grab_focus.call_deferred()
	return d


## A muted note that wraps inside the window's width (a wrapping label without a width would count one letter per line).
static func _note(text: String) -> Label:
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(400)
	return l


## Enemy rows: a box with the name and the initiative bonus; hidden ones carry a crossed-out eye.
static func _list(rows: Array) -> VBoxContainer:
	var box := UI.vbox([], 4)
	for r: Dictionary in rows:
		var cb := UI.check(str(r["name"]), bool(r["checked"]), func(on: bool) -> void: r["checked"] = on)
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.focus_mode = Control.FOCUS_NONE
		var line: Array = [cb]
		if bool(r["hidden"]):
			var eye := TextureRect.new()
			eye.texture = UI.icon("eye-off", 16, AppTheme.MUTED)
			eye.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
			eye.tooltip_text = I18n.t("Hidden from the players")
			eye.mouse_filter = Control.MOUSE_FILTER_PASS
			line.append(eye)
		line.append(UI.muted("%+d" % int(r["bonus"])))
		box.add_child(UI.hbox(line, 8))
	return box
