class_name PlayInitiativePanel
extends PlayPanel
## Dock tab "Initiative": tracker UI on top of Play.initiative (PlayInitiative).

var _list: VBoxContainer
var _round: Label
var _start: Button
var _expanded := ""
## Row whose details fold open / shut with the next rebuild (animated once, then cleared).
var _opening := ""
var _closing := ""
var _amount := 1


func setup() -> void:
	Play.initiative_changed.connect(invalidate)
	Play.scene_changed.connect(invalidate)
	Play.selection_changed.connect(_on_selection)
	_round = UI.label(tr("No combat"), "H3")
	_round.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var prev := UI.icon_button("skip-back", tr("Previous turn"), func() -> void: Play.initiative.prev_turn())
	_start = UI.button(I18n.t("Start a fight"), "swords", _on_primary, "Primary", tr("Start a fight: the party and the enemies in sight join the initiative (I)"))
	var menu := UI.icon_button("ellipsis-vertical", tr("More actions"), _show_menu)
	add_child(UI.hbox([_round, prev, _start, menu], 6))
	var add_row := UI.flow([
		UI.button(tr("Party"), "users", func() -> void: Play.add_party_to_initiative(not Input.is_key_pressed(KEY_SHIFT)), "", tr("Add the campaign's characters (initiative is rolled; Shift: enter it manually)")),
		UI.button(tr("Encounter"), "swords", _add_encounter, "", tr("Add the enemies of the scene's encounter and roll initiative")),
		UI.button(tr("Manual"), "plus", _add_manual, "", tr("Add a single combatant")),
		UI.button(tr("Random"), "dices", open_random_encounter, "", tr("Random encounter for the party: place it on the map and add it to the initiative")),
	], 6)
	add_child(add_row)
	_list = UI.vbox([], 6)
	# scene editor P7 (preview "Play"): the scene's triggers under the initiative list
	var col := UI.vbox([_list, PlayFlowSection.new()], 14)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.scroll(col))


## The primary button: "Start a fight" (the window) outside a fight, "Next turn" during one.
func _on_primary() -> void:
	if Play.initiative.in_combat():
		Play.initiative.next_turn()
	else:
		_open_start()


func _open_start() -> void:
	var v := play_view()
	if v != null:
		v.call("open_combat_start")


func _on_selection(token_id: String) -> void:
	var c := Play.initiative.find_by_token(token_id)
	if not c.is_empty():
		_expand(str(c["id"]))
	invalidate()


## Open the details of one row (closing the previously open one); "" closes. Animated on rebuild.
func _expand(id: String) -> void:
	if id == _expanded:
		return
	_closing = _expanded
	_opening = id
	_expanded = id


func rebuild() -> void:
	var ini: PlayInitiative = Play.initiative
	_round.text = (tr("Round %d") % ini.round_no) if ini.in_combat() else (tr("No combat") if ini.is_empty() else tr("Ready (%d)") % ini.combatants.size())
	_start.text = I18n.t("Next##turn") if ini.in_combat() else I18n.t("Start a fight")
	_start.icon = UI.icon("skip-forward" if ini.in_combat() else "swords", 16)
	_start.tooltip_text = tr("Next turn (Space)") if ini.in_combat() else tr("Start a fight: the party and the enemies in sight join the initiative (I)")
	_start.disabled = not Play.is_running()
	UI.clear(_list)
	var opening := _opening
	var closing := _closing
	_opening = ""
	_closing = ""
	if not Play.is_running():
		_list.add_child(UI.muted(tr("No scene running."), true))
		return
	if ini.is_empty():
		_list.add_child(UI.empty_state("swords", tr("No combatants yet"), tr("Start a fight: the party types its rolls, the enemies in sight roll by themselves."), I18n.t("Start a fight"), _open_start))
		return
	for i in ini.combatants.size():
		_list.add_child(_row(ini.combatants[i], i == ini.turn and ini.in_combat(), opening, closing))


func _row(c: Dictionary, current: bool, opening: String = "", closing: String = "") -> Control:
	var id := str(c["id"])
	var dead := bool(c["dead"])
	var selected := not str(c["token_id"]).is_empty() and str(c["token_id"]) == Play.selected_token
	var init_tip := tr("Change initiative")
	if not str(c.get("init_roll", "")).is_empty():
		init_tip = "%s\n%s" % [str(c["init_roll"]), init_tip]   # playint: the DiceEngine roll behind it
	var init_btn := UI.button(_fmt_init(c), "", func() -> void: _edit_init(c), "Flat", init_tip)
	init_btn.custom_minimum_size.x = UI.s(40)
	if not bool(c["rolled"]):
		init_btn.text = "–"
	var name := PlayPanel.title_label(str(c["name"]))
	if current:
		name.theme_type_variation = "H3"
	if dead:
		name.modulate.a = 0.45
	var head := UI.hbox([init_btn, PlayPanel.dot(PlayPanel.kind_color(str(c["kind"]))), name], 6)
	if bool(c["hidden"]):
		var eye := UI.icon_rect("eye-off", 14, AppTheme.FAINT)
		eye.tooltip_text = tr("Hidden from players")
		head.add_child(eye)
	if bool(c["concentration"]):
		var conc := UI.icon_rect("sparkles", 14, AppTheme.INFO)
		conc.tooltip_text = tr("Concentration")
		head.add_child(conc)
	var other_level := _token_level(c)
	if not other_level.is_empty():
		# levels (playint): the token stands on another level of the map — clicking the row goes there
		var lv := UI.icon_rect("layers", 14, AppTheme.INFO)
		lv.tooltip_text = tr("On level “%s”") % MapLevels.level_name(Play.active_map(), other_level)
		head.add_child(lv)
	if Store.i(c["ac"]) > 0:
		var ac := UI.label(tr("AC %d") % Store.i(c["ac"]), "Small")
		head.add_child(ac)
	var hp_text := "†" if dead else ("%d/%d" % [Store.i(c["hp"]), Store.i(c["hp_max"])] if Store.i(c["hp_max"]) > 0 else str(Store.i(c["hp"])))
	if Store.i(c["hp_temp"]) > 0:
		hp_text += " +%d" % Store.i(c["hp_temp"])
	var hp := UI.label(hp_text)
	hp.add_theme_color_override("font_color", _hp_color(c))
	hp.custom_minimum_size.x = UI.s(54)
	hp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(hp)
	var body := UI.vbox([head], 6)
	var conds: Array = c["conditions"]
	if not conds.is_empty() and _expanded != id:
		var names := PackedStringArray()
		for k in conds:
			names.append(PlayPanel.condition_label(str(k), conds))   # playgap: "Exhaustion 3" → its level
		var cl := UI.label(", ".join(names), "Small")
		cl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # review fix C: already translated; own names stay as typed
		cl.add_theme_color_override("font_color", AppTheme.WARNING)
		cl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(cl)
	if _expanded == id or closing == id:
		# details fold open / shut smoothly; rows that were already open are rebuilt as they are
		var animate := opening == id or closing == id
		var fold := UI.collapsible(_details(c), (_expanded == id) != animate)
		body.add_child(fold)
		if animate:
			fold.set_expanded.call_deferred(_expanded == id)
	var panel := PanelContainer.new()
	var bg := AppTheme.SURFACE2
	var border := AppTheme.BORDER
	var bw := 1.0
	if selected:
		border = AppTheme.TEXT
	panel.add_theme_stylebox_override("panel", current_row_style() if current else AppTheme.frame(bg, 8.0, border, bw, 8.0, 6.0))
	panel.add_child(body)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_expand("" if _expanded == id else id)
			_focus_token(c)
			invalidate()
		elif mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			_row_menu(c))
	return panel


## Background of the row whose turn it is: the surface tinted with the accent, as far as the text stays readable on it
## (a dark accent ground made the dark text of a light design unreadable).
## The row of whoever's turn it is: the accent-tinted ground, a frame and a bar on the left that also read with a very
## dark or very light accent.
static func current_row_style() -> StyleBox:
	var bg := current_row_bg()
	var mark := AppTheme.ACCENT if AppLooks.contrast(AppTheme.ACCENT, bg) >= 3.0 else AppTheme.readable_on(bg)
	var sb := AppTheme.sb(bg, 8.0, mark, 1.5, 8.0, 6.0)      # flat on purpose: the bar on the left is part of it
	sb.border_width_left = UI.s(4)
	sb.content_margin_left = UI.s(10)
	return sb


static func current_row_bg() -> Color:
	var t := 0.3
	while t > 0.0:
		var c := AppTheme.SURFACE2.lerp(AppTheme.ACCENT, t)
		if AppLooks.contrast(AppTheme.TEXT, c) >= 4.5:
			return c
		t -= 0.05
	return AppTheme.SURFACE2


func _details(c: Dictionary) -> Control:
	var id := str(c["id"])
	var ini: PlayInitiative = Play.initiative
	var amount := UI.spin(1, 999, 1, _amount, func(v: float) -> void: _amount = int(v))
	amount.custom_minimum_size.x = UI.s(76)
	amount.tooltip_text = tr("Amount for damage / healing")
	var dmg := UI.button(tr("Damage"), "sword", func() -> void:
		var res := ini.damage(id, _amount)
		if Store.i(res.get("concentration_dc", 0)) > 0:
			App.toast(tr("%s: concentration check DC %d.") % [c["name"], Store.i(res["concentration_dc"])], "warning")
		elif bool(res.get("down", false)):
			App.toast(tr("%s goes down.") % c["name"], "info"), "Danger")
	var heal := UI.button(tr("Heal"), "heart-pulse", func() -> void: ini.heal(id, _amount))
	var temp := UI.button(tr("Temp"), "shield-half", func() -> void: ini.set_temp_hp(id, _amount), "", tr("Set temporary HP to the amount"))
	var hp_row := UI.hbox([amount, dmg, heal, temp], 6)
	var chips := UI.flow([], 4)
	for cond: String in _chip_keys(c):   # rule conditions, then own ones (Conditions catalogue of the running world)
		var on := bool(c["concentration"]) if cond == "Concentration" else PlayPanel.condition_on(c["conditions"], cond)   # playgap
		var text := PlayPanel.condition_label(cond, c["conditions"])
		var chip := UI.chip(Conditions.chip_text(text), on, func(_on: bool) -> void: ini.toggle_condition(id, cond))
		chip.tooltip_text = text   # gate: a long own name is cut on the chip
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # review fix C: already translated; own names stay as typed
		chips.add_child(chip)
	chips.add_child(ConditionsPanel.manage_button(self))   # token art (B2)
	var actions := UI.flow([], 6)
	if not str(c["creature_id"]).is_empty() or not str(c["compendium_id"]).is_empty() or not str(c["character_id"]).is_empty():
		actions.add_child(UI.button(tr("Stat block"), "book-open", func() -> void:
			PlayPanel.show_creature(self, str(c["name"]), str(c["creature_id"]), str(c["compendium_id"]), str(c["character_id"]), id)))
	if Play.has_map():
		if str(c["token_id"]).is_empty():
			actions.add_child(UI.button(tr("Link token"), "link", func() -> void: _link_token(c), "", tr("Link to the token selected on the map")))
		else:
			actions.add_child(UI.button(I18n.t("Show##play"), "crosshair", func() -> void: _focus_token(c, true), "", tr("Center the map on the token")))
	actions.add_child(UI.button(tr("Revive") if bool(c["dead"]) else tr("Kill"), "skull", func() -> void: ini.set_dead(id, not bool(c["dead"]))))
	actions.add_child(UI.button(tr("Remove"), "trash-2", func() -> void: ini.remove(id)))
	return UI.vbox([hp_row, chips, actions], 8)


## Condition chips of a combatant: the catalogue's menu keys plus what it carries (a hidden / deleted condition stays
## switchable); a set concentration flag keeps its chip.
static func _chip_keys(c: Dictionary) -> Array:
	var keys := Conditions.chip_keys(c["conditions"])
	if bool(c["concentration"]) and not keys.has("Concentration"):
		keys.append("Concentration")
	return keys


func _fmt_init(c: Dictionary) -> String:
	var v := Store.f(c["init"])
	return str(int(v)) if is_equal_approx(v, round(v)) else String.num(v, 1)


func _hp_color(c: Dictionary) -> Color:
	var m := Store.i(c["hp_max"])
	if bool(c["dead"]) or m <= 0:
		return AppTheme.MUTED
	var f := float(Store.i(c["hp"])) / m
	return AppTheme.DANGER if f <= 0.25 else (AppTheme.WARNING if f <= 0.5 else AppTheme.SUCCESS)


## Level of the combatant's token when it is NOT the shown level ("" = shown level / no token).
func _token_level(c: Dictionary) -> String:
	var tid := str(c["token_id"])
	if tid.is_empty() or not Play.has_map() or not MapLevels.is_multi(Play.active_map()):
		return ""
	if not Play.find_token(tid).is_empty():
		return ""
	for e in MapLevels.all_tokens(Play.active_map()):
		if str((e["token"] as Dictionary).get("id", "")) == tid:
			return str(e["level"])
	return ""


func _focus_token(c: Dictionary, center: bool = false) -> void:
	var tid := str(c["token_id"])
	if tid.is_empty() or not Play.has_map():
		return
	var t := Play.find_token(tid)
	if t.is_empty():
		# levels (playint): jump to the level the token stands on
		var lvl := _token_level(c)
		if lvl.is_empty() or not PlayLevels.show(lvl):
			return
		t = Play.find_token(tid)
		center = true
	if t.is_empty():
		return
	Play.set_selected(tid)
	if center:
		Play.get_view().center_on(Store.v2(t.get("pos")))


func _link_token(c: Dictionary) -> void:
	if Play.selected_token.is_empty():
		App.toast(tr("Select a token on the map first."), "info")
		return
	var other := Play.initiative.find_by_token(Play.selected_token)
	if not other.is_empty():
		other["token_id"] = ""
	c["token_id"] = Play.selected_token
	Play.initiative.changed.emit()


func _edit_init(c: Dictionary) -> void:
	UI.prompt(self, tr("Initiative"), tr("Initiative of %s:") % c["name"], _fmt_init(c), func(text: String) -> void:
		if text.replace(",", ".").is_valid_float():
			Play.initiative.set_init(str(c["id"]), text.replace(",", ".").to_float()))


func _add_encounter() -> void:
	var entries: Array = Play.active_scene().get("encounter", [])
	if entries.is_empty():
		App.toast(tr("The scene has no encounter. Enemies are added in the campaign view."), "info")
		return
	var n := 0
	Play.journal.encounter(entries, false)   # playint: session log
	for e in entries:
		if e is Dictionary:
			n += Play.spawn_entry(e, false, true).size()
	App.toast(tr("1 enemy added.") if n == 1 else tr("%d enemies added.") % n, "success")


func _add_manual() -> void:
	var name := UI.line_edit(tr("Name"), "")
	var kind := UI.option([[tr("Enemy"), "monster"], [tr("NPC"), "npc"], [tr("Player character"), "pc"]], "monster")
	var init := UI.spin(-10, 60, 1, 10)
	var roll := UI.check(tr("roll (d20 + bonus)"), true)
	var bonus := UI.spin(-10, 20, 1, 0)
	var hp := UI.spin(0, 9999, 1, 10)
	var ac := UI.spin(0, 40, 1, 10)
	var count := UI.spin(1, 30, 1, 1)
	var form := UI.vbox([
		UI.form_row(tr("Name"), name), UI.form_row(tr("Kind"), kind), UI.form_row(tr("Count"), count),
		UI.form_row(tr("Initiative"), UI.hbox([init, roll])), UI.form_row(tr("Init bonus"), bonus),
		UI.form_row(tr("Hit points"), hp), UI.form_row(tr("Armor class"), ac),
	], 8)
	UI.dialog(self, tr("Add combatant"), form, func() -> void:
		var base := name.text.strip_edges()
		if base.is_empty():
			base = tr("Combatant")
		var n := int(count.value)
		for i in n:
			var c := PlayInitiative.combatant(Play.initiative.unique_name(base, n > 1), str(UI.option_value(kind)))
			c["init_bonus"] = int(bonus.value)
			if roll.button_pressed:
				var r: Dictionary = Play.initiative.roll_d20(int(bonus.value))   # playint: DiceEngine
				c["init"] = float(r["total"])
				c["init_roll"] = str(r["text"])
			else:
				c["init"] = init.value
			c["rolled"] = true
			c["hp"] = int(hp.value)
			c["hp_max"] = int(hp.value)
			c["ac"] = int(ac.value)
			Play.initiative.add(c), tr("Add"), 420)
	name.grab_focus.call_deferred()


func _show_menu() -> void:
	var ini: PlayInitiative = Play.initiative
	UI.context_menu(self, [
		[tr("Reroll all"), "dices", func() -> void: ini.roll_all()],
		[tr("Roll missing only"), "dice-5", func() -> void: ini.roll_all(true)],
		[tr("Sort by initiative"), "list-ordered", func() -> void: ini.sort()],
		null,
		[tr("End combat (reset round)"), "circle-stop", func() -> void: ini.stop()],
		[tr("Remove enemies"), "skull", func() -> void:
			for c in ini.combatants.duplicate():
				if str(c["kind"]) != "pc":
					ini.remove(str(c["id"]))],
		[tr("Clear list"), "trash-2", func() -> void: UI.confirm(self, tr("Clear initiative"), tr("Remove all combatants from the initiative?"), func() -> void: ini.clear(), I18n.t("Clear##list"))],
	])


func _row_menu(c: Dictionary) -> void:
	var id := str(c["id"])
	var ini: PlayInitiative = Play.initiative
	UI.context_menu(self, [
		[tr("Hide on the player display") if not bool(c["hidden"]) else tr("Show on the player display"), "eye-off" if not bool(c["hidden"]) else "eye", func() -> void:
			c["hidden"] = not bool(c["hidden"])
			ini.changed.emit()],
		[tr("Rename …"), "pencil", func() -> void: UI.prompt(self, tr("Rename"), tr("Name:"), str(c["name"]), func(t: String) -> void:
			c["name"] = t
			ini.changed.emit())],
		[tr("Set hit points …"), "heart-pulse", func() -> void: UI.prompt(self, tr("Hit points"), tr("Current/maximum (e.g. 12/30):"), "%d/%d" % [Store.i(c["hp"]), Store.i(c["hp_max"])], func(t: String) -> void:
			var parts := t.split("/")
			if parts[0].strip_edges().is_valid_int():
				ini.set_hp(id, parts[0].strip_edges().to_int(), parts[1].strip_edges().to_int() if parts.size() > 1 and parts[1].strip_edges().is_valid_int() else -1))],
		null,
		[tr("Remove"), "trash-2", func() -> void: ini.remove(id)],
	])
