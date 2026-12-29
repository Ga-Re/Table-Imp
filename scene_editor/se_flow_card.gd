class_name SeFlowCard
extends RefCounted
## One trigger card of the flow panel (package P5, preview SeAblauf): "<n>. <name>" + mode chip + "Only once", the WHEN
## line (condition, area chip) and the THEN lines (effects; "group appears" as a link chip into the line-up). The
## selected card opens its inline editor: name, conditions (alternatives) with their pickers, effects with their
## pickers (areas of the scene AND the map's rooms, groups, lights, doors, handouts incl. a new text handout, library
## sounds / music, the map's sound sources), mode, "Only once", active, problems (SceneFlow.validate), test / duplicate /
## move / delete. Every change goes through SeFlowEdit (one undo step each); text fields use quiet edits.
##
##   SeFlowCard.new(tool).build(box, trigger, index) -> PanelContainer   (node "Trigger_<id>")
## Node names for tests: Trigger_<id> (Open, TriggerTitle, ModeChip, OnceChip, WhenLine, ThenLines, Editor), in the
## editor: TriggerName, Conditions, Cond_<i> (CondType, CondArea, CondWho, CondRound, CondPhase, RemoveCond),
## AddCondition, Effects, Fx_<i> (FxType, FxText, FxHandout, NewTextHandout, EditHandoutText, FxSound, FxSoundSource,
## FxSoundMode, FxPickSound, FxLight, FxLightOn, FxDoor, FxDoorState, FxSave, FxDc, FxDamage, FxDamageType, FxHalf,
## FxDetectSkill, FxDetectDc, FxGroup, FxArea, FxWeather, FxWeatherWay, FxWeatherScene, FxUp, FxDown, RemoveFx), AddEffect, Mode, ModeHelp, Once, Enabled,
## Problems, TestTrigger, DuplicateTrigger, TriggerUp, TriggerDown, DeleteTrigger.

## Data colours of the previews per effect (SeAblauf).
const FX_COLORS := {
	"read_aloud": Color("#e0a84a"), "gm_note": Color("#e0a84a"), "handout": Color("#e0a84a"), "music": Color("#8fbaff"),
	"sound": Color("#8fbaff"), "light": Color("#d4b25a"), "door": Color("#d4b25a"), "trap": Color("#f08a78"),
	"group_appears": Color("#e8823a"), "start_combat": Color("#f08a78"), "reveal_area": Color("#7fd6ca"),
	"weather": Color("#7db7e8"),
	"room_light": Color("#ffc46b"),
}
const LABEL_W := 84.0

var tool: SeTool
var ops: SeFlowEdit
var names: Dictionary = {}


func _init(p_tool: SeTool) -> void:
	tool = p_tool
	ops = p_tool.get("ops")
	names = p_tool.call("cached_names")


static func mode_color(mode: String) -> Color:
	match mode:
		"confirm":
			return AppTheme.ACCENT
		"manual":
			return AppTheme.INFO
	return AppTheme.SUCCESS


static func fx_color(type: String) -> Color:
	return FX_COLORS.get(type, SeTool.COL_TRIGGER)


func _ed() -> SceneEditorView:
	return tool.se()


## The card of trigger `t` (its number = index + 1). Selected cards are "Card" panels with the editor open.
func build(box: Control, t: Dictionary, index: int) -> PanelContainer:
	var id := str(t.get("id", ""))
	var selected := str(tool.get("sel_trigger")) == id
	var open := selected and str(tool.get("open_trigger")) == id
	var linked := not selected and not str(tool.get("sel_area")).is_empty() \
		and not SceneFlow.triggers_of_area([t], str(tool.get("sel_area"))).is_empty()
	var v := UI.vbox([], 6)
	var strip := ColorRect.new()
	strip.custom_minimum_size.x = UI.s(3)
	strip.color = AppTheme.ACCENT if selected else (SeTool.COL_TRIGGER if linked else Color(0, 0, 0, 0))
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var p := UI.panel(UI.margin(UI.hbox([strip, v], 8), 0, 8, 8), "Card" if selected or linked else "Inset")
	p.name = "Trigger_" + id
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	p.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			tool.call("pick_trigger", id, not open))
	if not bool(t.get("enabled", true)):
		p.modulate.a = 0.65
	# ---- head: number + name, chips, chevron
	var title := UI.label("%d.  %s" % [index + 1, str(t.get("name", ""))], "")
	title.name = "TriggerTitle"
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", UI.s(14))
	var chev := UI.icon_button("chevron-down" if open else "chevron-right", I18n.t("Close the editor") if open else I18n.t("Edit this trigger"),
		func() -> void: tool.call("pick_trigger", id, not open), 15)
	chev.name = "Open"
	var head := UI.hbox([UI.icon_rect("zap", 15, SeTool.COL_TRIGGER), title, chev], 6)
	v.add_child(head)
	var chips := UI.flow([], 4)
	var mode := str(t.get("mode", "auto"))
	var mc := SeTool.tag(SceneFlow.mode_label(mode), mode_color(mode))
	mc.name = "ModeChip"
	chips.add_child(mc)
	if bool(t.get("once", true)):
		var oc := SeTool.tag(I18n.t("Only once"), AppTheme.MUTED)
		oc.name = "OnceChip"
		chips.add_child(oc)
	if not bool(t.get("enabled", true)):
		chips.add_child(SeTool.tag(I18n.t("Switched off"), AppTheme.MUTED))
	var problems := SceneFlow.validate(t, names)
	if not problems.is_empty():
		var w := SeTool.tag(I18n.t("Incomplete"), AppTheme.WARNING)
		w.tooltip_text = "\n".join(problems)
		w.mouse_filter = Control.MOUSE_FILTER_PASS
		chips.add_child(w)
	v.add_child(chips)
	# ---- summary (WHEN / THEN) — refilled in place after quiet edits
	var sum := UI.vbox([], 4)
	sum.name = "Summary"
	v.add_child(sum)
	fill_summary(sum, t)
	if open:
		v.add_child(UI.sep())
		v.add_child(_editor(t))
	box.add_child(p)
	return p


## The WHEN / THEN lines of a card (also used after quiet edits).
func fill_summary(sum: VBoxContainer, t: Dictionary) -> void:
	UI.clear(sum)
	var when_box := UI.vbox([], 2)
	when_box.name = "WhenLine"
	when_box.add_child(_caption(I18n.t("WHEN")))
	var conds: Array = t.get("when", [])
	if conds.is_empty():
		when_box.add_child(_line("circle-help", I18n.t("No condition yet"), AppTheme.MUTED))
	for i in conds.size():
		if not (conds[i] is Dictionary):
			continue
		var c: Dictionary = conds[i]
		var type := str(c.get("type", ""))
		var row := _line(str(SceneFlow.WHEN_ICONS.get(type, "zap")), (I18n.tf("or %s", [SceneFlow.mid_sentence(SceneFlow.describe_condition(c, names))]) if i > 0 else SceneFlow.describe_condition(c, names)), SeTool.COL_TRIGGER)
		if type == "enter_area" and not str(c.get("area_id", "")).is_empty():
			var aid := str(c["area_id"])
			var chip := UI.button(str((names.get("areas", {}) as Dictionary).get(aid, I18n.t("Area"))), "pentagon", func() -> void: tool.call("pick_area", aid), "Chip",
				I18n.t("Show the area on the map"))
			chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			chip.name = "AreaChip"
			chip.clip_text = true
			chip.custom_minimum_size.x = UI.s(60)
			row.add_child(chip)
		when_box.add_child(row)
		var who := SceneFlow.describe_who(c)
		if not who.is_empty():
			when_box.add_child(_sub(who))
	sum.add_child(when_box)
	var then_box := UI.vbox([], 2)
	then_box.name = "ThenLines"
	then_box.add_child(_caption(I18n.t("THEN")))
	var fxs: Array = t.get("then", [])
	if fxs.is_empty():
		then_box.add_child(_line("circle-help", I18n.t("It does nothing yet – add an effect."), AppTheme.MUTED))
	for fx: Variant in fxs:
		if not (fx is Dictionary):
			continue
		var f: Dictionary = fx
		var type := str(f.get("type", ""))
		var d := SceneFlow.describe_effect(f, names)
		if type == "group_appears" and not str(f.get("group_id", "")).is_empty():
			var gid := str(f["group_id"])
			var link := UI.button("→ " + str(d["label"]), "users", func() -> void: tool.call("open_group", gid), "Chip", I18n.t("Open the group in the line-up"))
			link.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			link.name = "GroupLink"
			link.alignment = HORIZONTAL_ALIGNMENT_LEFT
			link.clip_text = true
			link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			link.tooltip_text = str(d["label"])
			then_box.add_child(link)
		else:
			then_box.add_child(_line(str(d["icon"]), str(d["label"]), fx_color(type)))
		if not str(d["sub"]).is_empty():
			then_box.add_child(_sub(str(d["sub"])))
		if not str(d["detect"]).is_empty():
			then_box.add_child(_line("eye", str(d["detect"]), fx_color("reveal_area")))
	sum.add_child(then_box)


func _caption(text: String) -> Label:
	var l := UI.label(text, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", AppTheme.FAINT)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _line(icon: String, text: String, color: Color) -> HBoxContainer:
	var ic := UI.icon_rect(icon, 15, color)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := UI.label(text, "")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = UI.s(120)
	return UI.hbox([ic, l], 6)


## A muted second line, indented under the icon of the line above.
func _sub(text: String) -> MarginContainer:
	var l := UI.label(text, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(120)
	return _indent(l)


func _indent(c: Control) -> MarginContainer:
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", UI.s(21))
	m.add_child(c)
	return m


func _row(label: String, c: Control) -> HBoxContainer:
	var r := UI.form_row(label, c, LABEL_W)
	(r.get_child(0) as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	(r.get_child(0) as Label).clip_text = true
	return r


func _opt(items: Array, value: Variant, on_pick: Callable, node_name: String) -> OptionButton:
	var o := UI.option(items, value, on_pick)
	o.name = node_name
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.clip_text = true
	o.custom_minimum_size.x = UI.s(80)
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.fit_to_longest_item = false
	return o


## [[label, value]] of a SceneFlow label table (translated), in `order`.
static func table(order: Array, labels: Dictionary) -> Array:
	var out: Array = []
	for k: Variant in order:
		out.append([I18n.t(str(labels.get(k, str(k)))), k])
	return out

# ================================================================ the inline editor

func _editor(t: Dictionary) -> VBoxContainer:
	var id := str(t.get("id", ""))
	var ed := UI.vbox([], 8)
	ed.name = "Editor"
	# swallow clicks inside the editor (the card toggles on clicks of its own background only)
	ed.mouse_filter = Control.MOUSE_FILTER_STOP
	var name_e := UI.line_edit(I18n.t("Name of the trigger"), str(t.get("name", "")), func(s: String) -> void:   # i18n-ok
		ops.set_trigger(id, "name", s, true)
		tool.call("refresh_card", id))
	name_e.name = "TriggerName"
	ed.add_child(_row(I18n.t("Name"), name_e))
	# ---- WHEN
	ed.add_child(_caption(I18n.t("WHEN – one of these is enough")))
	var conds := UI.vbox([], 6)
	conds.name = "Conditions"
	var when: Array = t.get("when", [])
	for i in when.size():
		if when[i] is Dictionary:
			if i > 0:
				conds.add_child(_caption(I18n.t("or")))
			conds.add_child(_condition(id, i, when[i]))
	ed.add_child(conds)
	var add_c := UI.button(I18n.t("+ Condition"), "", func() -> void: _menu(SceneFlow.WHEN_TYPES, SceneFlow.WHEN_LABELS, SceneFlow.WHEN_ICONS,
		func(type: String) -> void: ops.add_condition(id, type, _preset_condition(type))), "Flat")
	add_c.name = "AddCondition"
	ed.add_child(add_c)
	# ---- THEN
	ed.add_child(_caption(I18n.t("THEN – in this order")))
	var fxs := UI.vbox([], 6)
	fxs.name = "Effects"
	var then: Array = t.get("then", [])
	for i in then.size():
		if then[i] is Dictionary:
			fxs.add_child(_effect(id, i, then[i], then.size()))
	ed.add_child(fxs)
	var add_e := UI.button(I18n.t("+ Effect"), "", func() -> void: _menu(SceneFlow.THEN_TYPES, SceneFlow.THEN_LABELS, SceneFlow.THEN_ICONS,
		func(type: String) -> void: ops.add_effect(id, type, _preset_effect(type))), "Flat")
	add_e.name = "AddEffect"
	ed.add_child(add_e)
	# ---- MODE, once, active
	ed.add_child(_caption(I18n.t("MODE")))
	var mode := str(t.get("mode", "auto"))
	var seg := tool.segmented(table(SceneFlow.MODES, SceneFlow.MODE_LABELS), mode, func(m: Variant) -> void: ops.set_trigger(id, "mode", str(m)), "Mode")
	ed.add_child(seg)
	var help := UI.muted(SceneFlow.mode_help(mode), true)
	help.name = "ModeHelp"
	help.theme_type_variation = "Small"
	help.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	ed.add_child(help)
	var once := UI.check(I18n.t("Trigger only once"), bool(t.get("once", true)), func(on: bool) -> void: ops.set_trigger(id, "once", on))
	once.name = "Once"
	once.tooltip_text = I18n.t("Off: it fires again every time its condition is met")
	var en := UI.check(I18n.t("Active"), bool(t.get("enabled", true)), func(on: bool) -> void: ops.set_trigger(id, "enabled", on))
	en.name = "Enabled"
	en.tooltip_text = I18n.t("Off: the trigger stays in the flow but never fires")
	ed.add_child(UI.flow([once, en], 12))
	# ---- problems
	var problems := SceneFlow.validate(t, names)
	if not problems.is_empty():
		var pb := UI.vbox([], 2)
		pb.name = "Problems"
		for s in problems:
			var l := _line("triangle-alert", s, AppTheme.WARNING)
			pb.add_child(l)
		ed.add_child(UI.panel(UI.margin(pb, 0, 8, 6), "Inset"))
	# ---- actions
	var test := UI.button(I18n.t("Test in the test run"), "circle-play", func() -> void: tool.call("test_trigger", id), "",
		I18n.t("Runs this trigger in the test run of the scene editor"))
	test.name = "TestTrigger"
	test.disabled = not bool(tool.call("can_test"))
	if test.disabled:
		test.tooltip_text = I18n.t("The test run of the scene editor is not available yet.")
	var dup := UI.icon_button("copy", I18n.t("Duplicate"), func() -> void: tool.call("pick_trigger", ops.duplicate_trigger(id), true), 15)
	dup.name = "DuplicateTrigger"
	var up := UI.icon_button("arrow-up", I18n.t("Earlier in the flow"), func() -> void: ops.move_trigger(id, -1), 15)
	up.name = "TriggerUp"
	var down := UI.icon_button("arrow-down", I18n.t("Later in the flow"), func() -> void: ops.move_trigger(id, 1), 15)
	down.name = "TriggerDown"
	var del := UI.button(I18n.t("Delete"), "trash-2", func() -> void: tool.call("delete_trigger", id), "Danger")
	del.name = "DeleteTrigger"
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ed.add_child(UI.flow([test, dup, up, down, sp, del], 4))
	return ed


## A small menu of types (+ Condition / + Effect).
func _menu(order: Array, labels: Dictionary, icons: Dictionary, on_pick: Callable) -> void:
	var rows: Array = []
	for k: Variant in order:
		var key := str(k)
		rows.append([I18n.t(str(labels.get(key, key))), str(icons.get(key, "")), func() -> void: on_pick.call(key)])
	UI.context_menu(_ed(), rows)


## A new condition starts with the area that is selected on the map / in the list (enter_area).
func _preset_condition(type: String) -> Dictionary:
	if type == "enter_area" and not str(tool.get("sel_area")).is_empty():
		return {"area_id": str(tool.get("sel_area"))}
	return {}


func _preset_effect(type: String) -> Dictionary:
	match type:
		"reveal_area":
			if not str(tool.get("sel_area")).is_empty():
				return {"area_id": str(tool.get("sel_area"))}
		"group_appears":
			var hidden: Array = (_ed().record().get("groups", []) as Array).filter(func(g: Variant) -> bool: return g is Dictionary and not bool((g as Dictionary).get("visible", true)))
			if not hidden.is_empty():
				return {"group_id": str((hidden[0] as Dictionary).get("id", ""))}
		"weather":
			return {"only_scene": WeatherStart.source_of(_ed().record().get("weather")) == "scene"}
	return {}

# ---------------------------------------------------------------- conditions

func _condition(id: String, i: int, c: Dictionary) -> PanelContainer:
	var type := str(c.get("type", ""))
	var v := UI.vbox([], 4)
	var kind := _opt(table(SceneFlow.WHEN_TYPES, SceneFlow.WHEN_LABELS), type, func(nt: Variant) -> void: ops.set_condition_type(id, i, str(nt)), "CondType")
	var rm := UI.icon_button("x", I18n.t("Remove this condition"), func() -> void: ops.remove_condition(id, i), 14)
	rm.name = "RemoveCond"
	v.add_child(UI.hbox([UI.icon_rect(str(SceneFlow.WHEN_ICONS.get(type, "zap")), 15, SeTool.COL_TRIGGER), kind, rm], 6))
	match type:
		"enter_area":
			v.add_child(_row(I18n.t("Area##tool"), _opt(_choose(tool.call("area_items")), str(c.get("area_id", "")),
				func(a: Variant) -> void: ops.set_condition(id, i, "area_id", str(a)), "CondArea")))
			v.add_child(_row(I18n.t("Who counts"), _opt([[I18n.t("Player characters"), "pc"], [I18n.t("Any figure"), "any"]], str(c.get("who", "pc")),
				func(w: Variant) -> void: ops.set_condition(id, i, "who", str(w)), "CondWho")))
			v.add_child(_sub(SceneFlow.describe_who(c)))
		"round":
			var sp := UI.spin(1, 99, 1, maxi(1, int(c.get("round", 1))), func(r: float) -> void:
				ops.set_condition(id, i, "round", int(r), true)
				tool.call("refresh_card", id))
			sp.name = "CondRound"
			v.add_child(_row(I18n.t("Round"), sp))
			v.add_child(_sub(I18n.t("Fires when the round counter of the combat reaches it.")))
		"time":
			v.add_child(_row(I18n.t("Time of day"), _opt(table(SceneFlow.PHASES, SceneFlow.PHASE_BEGINS), str(c.get("phase", "night")),
				func(ph: Variant) -> void: ops.set_condition(id, i, "phase", str(ph)), "CondPhase")))
			v.add_child(_sub(I18n.t("Follows the campaign's clock.")))
		"manual":
			v.add_child(_sub(I18n.t("In play: a button in the triggers of the scene.")))
		"combat_end":
			v.add_child(_sub(I18n.t("When the initiative ends.")))
		"combat_start":
			v.add_child(_sub(I18n.t("When the initiative starts.")))
		"scene_start":
			v.add_child(_sub(I18n.t("When the scene is started in play the first time.")))
	var p := UI.panel(UI.margin(v, 0, 8, 6), "Inset")
	p.name = "Cond_%d" % i
	return p


## A picker list with "— choose —" first (value "").
static func _choose(items: Variant) -> Array:
	var out: Array = [[I18n.t("— choose —"), ""]]
	if items is Array:
		out.append_array(items)
	return out

# ---------------------------------------------------------------- effects

func _effect(id: String, i: int, fx: Dictionary, count: int) -> PanelContainer:
	var type := str(fx.get("type", ""))
	var v := UI.vbox([], 4)
	var kind := _opt(table(SceneFlow.THEN_TYPES, SceneFlow.THEN_LABELS), type, func(nt: Variant) -> void: ops.set_effect_type(id, i, str(nt)), "FxType")
	var up := UI.icon_button("arrow-up", I18n.t("Earlier"), func() -> void: ops.move_effect(id, i, -1), 14)
	up.name = "FxUp"
	up.disabled = i == 0
	var down := UI.icon_button("arrow-down", I18n.t("Later"), func() -> void: ops.move_effect(id, i, 1), 14)
	down.name = "FxDown"
	down.disabled = i >= count - 1
	var rm := UI.icon_button("x", I18n.t("Remove this effect"), func() -> void: ops.remove_effect(id, i), 14)
	rm.name = "RemoveFx"
	v.add_child(UI.hbox([UI.icon_rect(str(SceneFlow.THEN_ICONS.get(type, "zap")), 15, fx_color(type)), kind, up, down, rm], 4))
	match type:
		"read_aloud", "gm_note":
			var te := UI.text_edit(str(fx.get("text", "")), I18n.t("The text you read out to the players …") if type == "read_aloud" else I18n.t("Only you see this note …"), 70.0,
				func(s: String) -> void:
					ops.set_effect(id, i, "text", s, true)
					tool.call("refresh_card", id))
			te.name = "FxText"
			v.add_child(te)
		"handout":
			_handout_rows(v, id, i, fx)
		"music":
			_sound_rows(v, id, i, fx, true)
		"sound":
			_sound_rows(v, id, i, fx, false)
		"light":
			v.add_child(_row(I18n.t("Light##noun"), _opt(_choose(tool.call("light_items")), str(fx.get("light_id", "")),
				func(l: Variant) -> void: ops.set_effect(id, i, "light_id", str(l)), "FxLight")))
			var seg := tool.segmented([[I18n.t("On"), true], [I18n.t("Off"), false]], bool(fx.get("on", true)), func(on: Variant) -> void: ops.set_effect(id, i, "on", bool(on)), "FxLightOn")
			v.add_child(_row(I18n.t("Switch"), seg))
		"door":
			v.add_child(_row(I18n.t("Door"), _opt(_choose(tool.call("door_items")), str(fx.get("door_id", "")),
				func(dd: Variant) -> void: ops.set_effect(id, i, "door_id", str(dd)), "FxDoor")))
			var seg := tool.segmented([[SceneFlow.door_state_label(0), 0], [SceneFlow.door_state_label(1), 1], [SceneFlow.door_state_label(2), 2]],
				int(fx.get("state", 1)), func(s: Variant) -> void: ops.set_effect(id, i, "state", int(s)), "FxDoorState")
			v.add_child(_row(I18n.t("Then"), seg))
		"trap":
			_trap_rows(v, id, i, fx)
		"group_appears":
			v.add_child(_row(I18n.t("Group##noun"), _opt(_choose(tool.call("group_items")), str(fx.get("group_id", "")),
				func(g: Variant) -> void: ops.set_effect(id, i, "group_id", str(g)), "FxGroup")))
			v.add_child(_sub(I18n.t("Its figures are hidden until then (line-up: “Visible at the start” off).")))
		"start_combat":
			v.add_child(_sub(I18n.t("Opens “Start combat” with the figures on the map.")))
		"reveal_area":
			v.add_child(_row(I18n.t("Area##tool"), _opt(_choose(tool.call("area_items")), str(fx.get("area_id", "")),
				func(a: Variant) -> void: ops.set_effect(id, i, "area_id", str(a)), "FxArea")))
			v.add_child(_sub(I18n.t("Lifts the fog over the area for the players.")))
		"weather":
			var kinds: Array = WeatherKinds.KINDS.map(func(k: String) -> Array: return [WeatherKinds.label(k), k])
			v.add_child(_row(I18n.t("Weather"), _opt(kinds, str(fx.get("kind", "rain")), func(k: Variant) -> void: ops.set_effect(id, i, "kind", str(k)), "FxWeather")))
			v.add_child(_row(I18n.t("It comes"), _opt([[I18n.t("At once"), "now"], [I18n.tf("Slowly (%d s)", [int(WeatherStart.SLOW_SECONDS)]), "slow"], [I18n.t("As a front"), "front"]],
				str(fx.get("way", "slow")), func(w: Variant) -> void: ops.set_effect(id, i, "way", str(w)), "FxWeatherWay")))
			var only := bool(fx.get("only_scene", false))
			var here := UI.check(I18n.t("Only this scene"), only, func(on: bool) -> void: ops.set_effect(id, i, "only_scene", on))
			here.name = "FxWeatherScene"
			v.add_child(here)
			v.add_child(_sub(I18n.t("The campaign calendar keeps its weather.") if only else I18n.t("The campaign calendar changes too.")))
		"room_light":
			var moods: Array = [[I18n.t("Leave as it is"), ""], [I18n.t("Back to the scene's own"), "@scene"]]
			moods.append_array(SceneFlow.room_lights("moods").map(func(x: Array) -> Array: return [x[1], x[0]]))
			var effects: Array = [[I18n.t("None##effect"), ""]]
			effects.append_array(SceneFlow.room_lights("effects").map(func(x: Array) -> Array: return [x[1], x[0]]))
			v.add_child(_row(I18n.t("Mood"), _opt(moods, str(fx.get("mood", "")), func(m: Variant) -> void: ops.set_effect(id, i, "mood", str(m)), "FxLightMood")))
			v.add_child(_row(I18n.t("Effect##light"), _opt(effects, str(fx.get("effect", "")), func(e: Variant) -> void: ops.set_effect(id, i, "effect", str(e)), "FxLightEffect")))
			v.add_child(_sub(I18n.t("The mood stays until the scene changes or you choose another one.") if ExtDocks.at("room.light") != null
				else I18n.t("Needs the extension “Light”.")))
	var p := UI.panel(UI.margin(v, 0, 8, 6), "Inset")
	p.name = "Fx_%d" % i
	return p


func _handout_rows(v: VBoxContainer, id: String, i: int, fx: Dictionary) -> void:
	var items: Array = []
	for h: Variant in ops.handouts():
		if h is Dictionary:
			var hd: Dictionary = h
			var kind := I18n.t("text") if not str(hd.get("note_id", "")).is_empty() else I18n.t("picture")
			items.append(["%s (%s)" % [str(hd.get("title", I18n.t("Handout"))), kind], str(hd.get("id", ""))])
	var hid := str(fx.get("handout_id", ""))
	v.add_child(_row(I18n.t("Handout"), _opt(_choose(items), hid, func(h: Variant) -> void: ops.set_effect(id, i, "handout_id", str(h)), "FxHandout")))
	var new_b := UI.button(I18n.t("+ Text handout"), "file-plus", func() -> void:
		UI.prompt(_ed(), I18n.t("Text handout"), I18n.t("Title (e.g. “Letter from the mayor”)"), I18n.t("Letter"), func(title: String) -> void:
			var nh := ops.add_text_handout(title)
			if not nh.is_empty():
				ops.set_effect(id, i, "handout_id", nh)
				tool.call("edit_handout_text", nh)), "Flat", I18n.t("A new handout of this scene with a text you write"))
	new_b.name = "NewTextHandout"
	var row := UI.flow([new_b], 4)
	if not ops.handout_note(hid).is_empty():
		var edit := UI.button(I18n.t("Edit text"), "pencil", func() -> void: tool.call("edit_handout_text", hid), "Flat")
		edit.name = "EditHandoutText"
		row.add_child(edit)
	v.add_child(row)
	v.add_child(_sub(I18n.t("Handouts of the scene page; images are added there.")))


func _sound_rows(v: VBoxContainer, id: String, i: int, fx: Dictionary, music: bool) -> void:
	var sid := str(fx.get("sound_id", ""))
	if not music:
		var map_mode := sid.is_empty() and not str(fx.get("map_sound_id", "")).is_empty()
		var seg := tool.segmented([[I18n.t("From the library"), "lib"], [I18n.t("Sound source of the map"), "map"]], "map" if map_mode else "lib",
			func(m: Variant) -> void:
				if str(m) == "map":
					var srcs: Array = tool.call("map_sound_items")
					ops.set_effect_fields(id, i, {"sound_id": "", "map_sound_id": str((srcs[0] as Array)[1]) if not srcs.is_empty() else ""})
				else:
					ops.set_effect_fields(id, i, {"map_sound_id": ""}), "FxSoundMode")
		v.add_child(seg)
		if map_mode:
			v.add_child(_row(I18n.t("Sound source"), _opt(_choose(tool.call("map_sound_items")), str(fx.get("map_sound_id", "")),
				func(s: Variant) -> void: ops.set_effect(id, i, "map_sound_id", str(s)), "FxSoundSource")))
			v.add_child(_sub(I18n.t("Switches the sound source on.")))
			return
	var o := _opt(_choose(tool.call("sound_items", music, sid)), sid, func(s: Variant) -> void: ops.set_effect(id, i, "sound_id", str(s)), "FxSound")
	var pick := UI.icon_button("library", I18n.t("Choose from the library …"), func() -> void:
		AssetPicker.pick(_ed(), {"kind": "sound"}, func(item: Dictionary) -> void: ops.set_effect(id, i, "sound_id", str(item.get("id", ""))),
			I18n.t("Choose music") if music else I18n.t("Choose a sound")), 15)
	pick.name = "FxPickSound"
	v.add_child(_row(I18n.t("Music") if music else I18n.t("Sound"), UI.hbox([o, pick], 4)))
	if music:
		v.add_child(_sub(I18n.t("Replaces the music that is playing.")))


func _trap_rows(v: VBoxContainer, id: String, i: int, fx: Dictionary) -> void:
	var saves: Array = []
	for s: String in SceneFlow.SAVES:
		saves.append([SceneFlow.save_label(s), s])
	var save := _opt(saves, str(fx.get("save", "dex")), func(s: Variant) -> void: ops.set_effect(id, i, "save", str(s)), "FxSave")
	var dc := UI.spin(1, 40, 1, maxi(1, int(fx.get("dc", 12))), func(n: float) -> void:
		ops.set_effect(id, i, "dc", int(n), true)
		tool.call("refresh_card", id), "")
	dc.name = "FxDc"
	dc.custom_minimum_size.x = UI.s(64)
	dc.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	# one control per row: save + DC side by side made the open card wider than the panel of the smallest window
	v.add_child(_row(I18n.t("Saving throw"), save))
	v.add_child(_row(I18n.t("DC"), dc))
	var dmg := UI.line_edit("2d6", str(fx.get("damage", "")), func(s: String) -> void:
		ops.set_effect(id, i, "damage", s.strip_edges(), true)
		tool.call("refresh_card", id))
	dmg.name = "FxDamage"
	dmg.custom_minimum_size.x = UI.s(64)
	dmg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var dtypes: Array = [[I18n.t("— no type —"), ""]]
	for d: String in SceneFlow.DAMAGE_TYPES:
		dtypes.append([SceneFlow.damage_label(d), d])
	var dtype := _opt(dtypes, str(fx.get("damage_type", "")), func(s: Variant) -> void: ops.set_effect(id, i, "damage_type", str(s)), "FxDamageType")
	v.add_child(_row(I18n.t("Damage"), dmg))
	v.add_child(_row(I18n.t("Damage type"), dtype))
	v.add_child(_row(I18n.t("On a success"), _opt([[I18n.t("half damage"), true], [I18n.t("no damage"), false]], bool(fx.get("half", true)),
		func(h: Variant) -> void: ops.set_effect(id, i, "half", bool(h)), "FxHalf")))
	var skills: Array = [[I18n.t("— cannot be found —"), ""]]
	for k: String in SceneFlow.DETECT_SKILLS:
		skills.append([SceneFlow.skill_label(k), k])
	var skill := _opt(skills, str(fx.get("detect_skill", "")), func(s: Variant) -> void: ops.set_effect(id, i, "detect_skill", str(s)), "FxDetectSkill")
	var ddc := UI.spin(0, 40, 1, int(fx.get("detect_dc", 0)), func(n: float) -> void:
		ops.set_effect(id, i, "detect_dc", int(n), true)
		tool.call("refresh_card", id), "")
	ddc.name = "FxDetectDc"
	ddc.custom_minimum_size.x = UI.s(64)
	ddc.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(_row(I18n.t("Detect"), skill))
	v.add_child(_row(I18n.t("Detect DC"), ddc))
	v.add_child(_sub(I18n.t("Whoever finds it sees the trap on the map; in play you roll the save and the damage with one click.")))
