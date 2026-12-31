class_name PlayDeathRow
extends HBoxContainer
## Death saves of a character at 0 hit points in the fight (31 Dec 2026): three circles for successes, three for
## failures (a click sets them), "Roll" and what came of it. The numbers are the character sheet's own (`death_saves`,
## RemoteApi), so phone, sheet and fight show the same. Small: only the circles, for the rows that are not up.

## Three circles. pressed(n): n of them should be filled now.
class Pips:
	extends Control
	signal pressed(n: int)
	var n := 0
	var color := Color.WHITE
	var px := 12.0
	var _over := -1

	func _init(count: int, col: Color, size_px: float, tip: String, clickable: bool) -> void:
		n = count
		color = col
		px = size_px
		custom_minimum_size = Vector2(UI.s(px) * 3 + UI.s(px * 0.35) * 2, UI.s(px))
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		tooltip_text = tip
		mouse_filter = Control.MOUSE_FILTER_STOP if clickable else Control.MOUSE_FILTER_PASS
		if clickable:
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			mouse_exited.connect(func() -> void:
				_over = -1
				queue_redraw())

	func _at(x: float) -> int:
		return clampi(int(x / (size.x / 3.0)), 0, 2)

	func _gui_input(e: InputEvent) -> void:
		if mouse_filter != Control.MOUSE_FILTER_STOP:
			return
		if e is InputEventMouseMotion and _at(e.position.x) != _over:
			_over = _at(e.position.x)
			queue_redraw()
		elif e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			var i := _at(e.position.x)
			pressed.emit(i if i + 1 == n else i + 1)

	func _draw() -> void:
		var d := float(UI.s(px))
		for i in 3:
			var c := Vector2(d * 0.5 + i * (d + UI.s(px * 0.35)), size.y * 0.5)
			if i < n:
				draw_circle(c, d * 0.5, color, true, -1.0, true)
			else:
				draw_circle(c, d * 0.5 - UI.s(1), Color(color, 1.0 if i == _over else 0.55), false, maxf(1.0, UI.s(1.3)), true)


static func dying(c: Dictionary) -> bool:
	return str(c.get("kind", "")) == "pc" and not bool(c.get("dead", false)) and RemoteApi.is_dying(Campaigns.get_character(str(c.get("character_id", ""))))


## A blow against a character that is down already counts as a failed save. true: that was it, there are no points to lose.
static func hit_while_down(character_id: String, name: String) -> bool:
	var ch: Dictionary = Campaigns.get_character(character_id) if not character_id.is_empty() else {}
	if not RemoteApi.is_dying(ch) or Store.i(ch.get("hp_temp", 0)) > 0:
		return false
	if str(RemoteApi.death_view(ch).get("state", "")) == "stable":
		RemoteApi.set_death_saves(character_id, 0, 1)        # it has to begin again
	else:
		RemoteApi.death_save(character_id, "fail", true)
	App.toast(I18n.t("%s is down: the blow counts as a failed death save.") % name, "warning")
	return true


## c: the combatant. small: circles only.
func setup(c: Dictionary, small := false) -> PlayDeathRow:
	name = "DeathSaves"
	var chid := str(c["character_id"])
	var view := RemoteApi.death_view(Campaigns.get_character(chid))
	var s := int(view.get("success", 0))
	var f := int(view.get("fail", 0))
	var px := 8.0 if small else 14.0
	add_theme_constant_override("separation", UI.s(7 if small else 10))
	var good := Pips.new(s, AppTheme.SUCCESS, px, I18n.t("Death saves: %d of 3 successes") % s, not small)
	var bad := Pips.new(f, AppTheme.DANGER, px, I18n.t("Death saves: %d of 3 failures") % f, not small)
	good.name = "Good"
	bad.name = "Bad"
	if small:
		add_child(good)
		add_child(bad)
		return self
	good.pressed.connect(func(n: int) -> void: RemoteApi.set_death_saves(chid, n, f))
	bad.pressed.connect(func(n: int) -> void: RemoteApi.set_death_saves(chid, s, n))
	var state := str(view.get("state", "dying"))
	var head := UI.label(I18n.t("Against death") if state == "dying" else (I18n.t("Stable") if state == "stable" else I18n.t("Failed##death save")))
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.clip_text = true
	head.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if state != "dying":
		head.add_theme_color_override("font_color", AppTheme.SUCCESS if state == "stable" else AppTheme.DANGER)
	for n: Control in [head, good, bad]:
		add_child(n)
	if state == "dead":
		var end := UI.button(I18n.t("Mark as dead"), "skull", func() -> void: Play.initiative.set_dead(str(c["id"]), true))
		end.name = "Dead"
		add_child(end)
	elif state == "dying":
		var roll := UI.button(I18n.t("Roll##death save"), "dices", func() -> void: RemoteApi.death_save(chid, "roll", true), "",
			I18n.t("Rolls a d20: 10 or more is a success, 1 counts as two failures, 20 brings the character back with 1 hit point"))
		roll.name = "Roll"
		add_child(roll)
	return self
