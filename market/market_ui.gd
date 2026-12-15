class_name MarketUi
extends RefCounted
## Small look & feel helpers shared by the marketplace controls.
##
## checkbox (wave 12): the check box / switch look moved into the UI kit (UI.check_icon,
## UI.switch_icon) and the theme (AppTheme._checks) applies it to every control. These helpers are
## thin wrappers kept for the marketplace callers; they no longer override any icon.


static func check_icon(on: bool, disabled: bool = false) -> Texture2D:
	return UI.check_icon("on" if on else "off", disabled)


static func switch_icon(on: bool, disabled: bool = false) -> Texture2D:
	return UI.switch_icon(on, disabled)


## Kept for callers: the theme already draws the box; only the pointer cursor is set.
static func style_check(cb: CheckBox) -> CheckBox:
	cb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return cb


## Kept for callers: the theme already draws the switch; only the pointer cursor is set.
static func style_switch(cb: CheckButton) -> CheckButton:
	cb.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return cb


static func check(text: String, value: bool = false, on_toggle: Callable = Callable()) -> CheckBox:
	return UI.check(text, value, on_toggle)


static func toggle(text: String, value: bool = false, on_toggle: Callable = Callable()) -> CheckButton:
	return UI.toggle(text, value, on_toggle)
