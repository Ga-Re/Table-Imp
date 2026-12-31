class_name PlayTvButton
extends HBoxContainer
## The ONE place that controls the player display (31 Dec 2026): it stands at the right of the scene tabs, in Play as in
## the scene editor. The button says what the players see and opens the menu (PlayTvMenu); while black, pause, freeze or
## the codes cover the picture their symbol stands beside it (a click ends it). Only when there is something to show the
## players does "Present" / "Update display" stand next to it.

var _state: Button
var _covers := UI.hbox([], 0)
var _go: Button
var _playing := false
var _scene := ""                         # the scene of the tab in front
var _panel := Callable()
var _queued := false


## playing: a running scene is in front (it can be presented). panel: opens the panel with all settings (invalid: the
## menu brings them itself).
func setup(playing: bool, scene_id: String, panel := Callable()) -> PlayTvButton:
	name = "TvButton"
	_playing = playing
	_scene = scene_id
	_panel = panel
	add_theme_constant_override("separation", UI.s(4))
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_state = UI.button("", "cast", _open)
	_state.name = "State"
	_state.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_go = UI.primary("", "cast", func() -> void: Play.presentation.publish())
	_go.name = "Present"
	_go.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(_state)
	add_child(_covers)
	add_child(_go)
	_sync()
	return self


func _enter_tree() -> void:
	Play.tv_changed.connect(_later)
	Play.presentation.changed.connect(_later)
	Play.state_changed.connect(_later)
	_sync()


func _exit_tree() -> void:
	Play.tv_changed.disconnect(_later)
	Play.presentation.changed.disconnect(_later)
	Play.state_changed.disconnect(_later)


## Several changes in one frame (opening the display tells more than once): it follows once.
func _later() -> void:
	if not _queued:
		_queued = true
		(func() -> void:
			_queued = false
			if is_inside_tree():
				_sync()).call_deferred()


func _open() -> void:
	PlayTvMenu.open(_state, {"playing": _playing, "panel": _panel})


## What the players see, in one or two words: the state, or the name of a scene other than the one in front.
static func seen(scene_id: String) -> String:
	var st := PlayTvMenu.state()
	var pic := Play.presentation.picture
	if str(st["key"]) in ["shared", "live"] and not pic.is_empty() and str(pic.get("id", "")) != scene_id:
		return str(pic.get("title", ""))
	return str(st["text"])


func _sync() -> void:
	var st := PlayTvMenu.state()
	_state.text = I18n.t("Players: %s") % seen(_scene) if str(st["key"]) != "off" else I18n.t("Player display off")
	_state.tooltip_text = PlayTvMenu.HINTS_T(st["key"]) + "\n" + I18n.t("Click: present, pause, black, freeze, codes, all settings")
	for c: String in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		_state.add_theme_color_override(c, st["color"])
	_state.clip_text = false
	_state.custom_minimum_size.x = 0
	if _state.get_combined_minimum_size().x > UI.s(230):
		_state.clip_text = true
		_state.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_state.custom_minimum_size.x = UI.s(230)
	UI.clear(_covers)
	for def: Array in [["ready", "hourglass", I18n.t("Pause screen is on – click to start"), func() -> void: Play.set_ready_screen(false)],
			["blackout", "eclipse", I18n.t("The player display is black – click to show the picture (B)"), func() -> void: Play.set_blackout(false, str(Play.tv["blackout_text"]))],
			["freeze", "snowflake", I18n.t("The players' picture is frozen – click to go live (F)"), func() -> void: Play.set_freeze(false)],
			["qr", "scan", I18n.t("The players see the codes for their phones – click to hide them"), func() -> void: Play.set_qr_screen(false)]]:
		if Play.tv_qr if def[0] == "qr" else bool(Play.tv[def[0]]):
			var b := UI.icon_button(str(def[1]), str(def[2]), def[3], 16)
			b.modulate = Color(1.0, 0.75, 0.45) if def[0] != "freeze" else Color(0.6, 0.85, 1.0)
			_covers.add_child(b)
	_covers.visible = _covers.get_child_count() > 0
	var step := PlayTvMenu.next_step(_playing)
	_go.visible = not step.is_empty()
	_go.text = step
	_go.disabled = Play.presentation.pending
