class_name PlayStepsMenu
extends RefCounted
## The footsteps button in the option bar of the walk tool: switch, volume, whose steps; what the picked figure stands on and
## why nothing is heard right now; the way to "Grounds & footsteps" (LibGroundsPanel). content() is what the popup holds.

const WIDTH_PX := 320
## "Ground" in "Prepare map" (LibPrepareDialog.steps).
const GROUND_STEP := 3
const REASONS := {
	"map_sounds": "“Map sounds” are off, so the steps are silent too.",
	"display": "The player display is paused, black or frozen: no steps are heard meanwhile.",
	"muted": "Map sounds are muted, so the steps are silent too.",
}


static func icon_name(steps: PlaySteps) -> String:
	return "volume-2" if steps.enabled and steps.volume > 0.001 else "volume-x"


static func open(anchor: Control, steps: PlaySteps) -> PopupPanel:
	var pop := PopupPanel.new()
	pop.name = "StepsMenu"
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 12.0, AppTheme.BORDER, 1.0, 14.0, 14.0))
	pop.add_child(content(anchor, steps, pop.hide))
	pop.popup_hide.connect(pop.queue_free)
	UI._host(anchor).add_child(pop)
	var at := Vector2i(anchor.get_screen_position() + Vector2(0, anchor.size.y + UI.s(4)))
	var screen := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen(anchor.get_window().get_window_id()))
	pop.max_size = Vector2i(UI.s(WIDTH_PX) * 2, maxi(200, screen.end.y - at.y - UI.s(8)))
	var fit := func() -> void:           # wrapped texts know their height only with their width
		if is_instance_valid(pop) and pop.visible:
			pop.reset_size()
			pop.position = Vector2i(clampi(at.x, screen.position.x + UI.s(8), maxi(screen.position.x + UI.s(8), screen.end.x - pop.size.x - UI.s(8))), at.y)
	pop.popup(Rect2i(at, Vector2i.ZERO))
	fit.call_deferred()
	return pop


## Why no step is heard right now, translated ("" = steps are heard, or switched off here).
static func why(steps: PlaySteps) -> String:
	var r := steps.quiet_reason()
	return I18n.t(str(REASONS[r])) if REASONS.has(r) else ""


## What the picked figure stands on: {"text", "key"}; unset: true = nobody said what the ground there is.
static func ground_line(steps: PlaySteps) -> Dictionary:
	var t := Play.find_token(Play.selected_token) if not Play.selected_token.is_empty() else {}
	if t.is_empty() or steps.view == null:
		return {"text": "", "key": ""}
	var info := GroundMap.info(steps.view, Store.v2(t.get("pos")))
	var key := str(info["key"])
	var who := str(t.get("name", ""))
	if not GroundKinds.has(key):
		return {"text": I18n.t("%s stands on a ground that is not set: no steps are heard there.") % who, "key": "", "unset": true}
	var text := I18n.t("%s stands on: %s") % [who, GroundKinds.name_of(key)]
	var heard := GroundMap.sounding(info)
	if heard != key:
		return {"text": text + " · " + I18n.t("sounds like %s") % GroundKinds.name_of(heard), "key": key}
	return {"text": text if GroundKinds.has_sounds(key) else text + " · " + I18n.t("No sounds yet"), "key": key}


## Where the ground under the picked figure is set: {"item": the map picture to prepare} or, without one, {"map", "level"}.
static func place_to_set(steps: PlaySteps) -> Dictionary:
	var t := Play.find_token(Play.selected_token) if not Play.selected_token.is_empty() else {}
	if t.is_empty() or steps.view == null:
		return {}
	var id := GroundMap.picture_at(steps.view, Store.v2(t.get("pos")))
	if not id.is_empty():
		return {"item": id}
	var map := str(Play.active_scene().get("map_id", ""))
	return {"map": map, "level": steps.view.get_level()} if Library.has_item(map) else {}


static func _set_button(anchor: Control, steps: PlaySteps, close: Callable, line: Dictionary) -> Button:
	var to := place_to_set(steps) if bool(line.get("unset", false)) else {}
	var b := UI.primary(I18n.t("Set the ground of this map …"), "layers", func() -> void:
		if close.is_valid():
			close.call()
		if to.has("item"):
			LibPrepareDialog.open_item.call_deferred(anchor, str(to["item"]), GROUND_STEP)
		else:
			App.navigate("map_editor", {"map_id": to["map"], "level": to["level"], "section": "size"}))
	b.name = "SetGround"
	b.tooltip_text = I18n.t("Choose what lies almost everywhere, then paint what is different. You keep playing meanwhile.")
	b.visible = not to.is_empty()
	return b


static func content(anchor: Control, steps: PlaySteps, close: Callable = Callable()) -> Control:
	var status := UI.muted("", true)
	status.name = "StepsWhy"
	status.theme_type_variation = "Small"
	status.add_theme_color_override("font_color", AppTheme.WARNING)
	var show := func() -> void:
		status.text = why(steps)
		status.visible = not status.text.is_empty()
	var vol := UI.slider(0.0, 1.0, 0.05, steps.volume, func(v: float) -> void:
		steps.set_volume(v)
		show.call())
	vol.name = "StepsVolume"
	vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var on := UI.toggle(I18n.t("Footsteps while walking"), steps.enabled, func(v: bool) -> void:
		steps.set_enabled(v)
		vol.editable = v
		show.call())
	on.name = "StepsOn"
	vol.editable = steps.enabled
	var others := UI.check(I18n.t("Also visible NPCs and enemies"), steps.others, func(v: bool) -> void: steps.set_others(v))
	others.name = "StepsOthers"
	var line := ground_line(steps)
	var here := UI.muted(str(line["text"]), true)
	here.name = "StepsGround"
	here.theme_type_variation = "Small"
	here.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	here.visible = not here.text.is_empty()
	var pick := _set_button(anchor, steps, close, line)
	var edit := UI.button(I18n.t("Grounds & footsteps …"), "footprints", func() -> void:
		if close.is_valid():
			close.call()
		LibGroundsPanel.open_dialog.call_deferred(anchor, str(line["key"])), "", I18n.t("Sounds, colours and own grounds"))
	edit.name = "OpenGrounds"
	show.call()
	var box := UI.vbox([on, UI.form_row(I18n.t("Volume"), vol, 90), others, status, here, pick, edit], 10)
	box.custom_minimum_size.x = UI.s(WIDTH_PX)
	for l: Label in [status, here]:
		l.custom_minimum_size.x = UI.s(WIDTH_PX)
	return box
