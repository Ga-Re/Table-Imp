class_name LibActionBanner
extends PanelContainer
## wave 11 (KEY fitlibrary): a toast WITH an action button ("… imported. [Align map …]"). The app's toasts
## (App.toast) carry no actions, so the library / campaign views show this small banner at the bottom of their own
## area instead: it fades in, offers one action and a close button, and fades out by itself after `seconds` (or when
## the action was used). One banner per host — a new one replaces the old.
##
##   LibActionBanner.show_on(host_control, text, action_text, func() -> void: …, seconds := 12.0, icon := "crosshair")

const META_KEY := "_lib_action_banner"
## Host meta (float, px): a strip at the bottom of the host another overlay uses (the map canvas' QuickBar) — the banner
## stands above it instead of covering it.
const RESERVE_META := "_bottom_reserve"

var action_button: Button
var text_label: Label
var _tween: Tween


static func show_on(host: Control, text: String, action_text: String, action: Callable, seconds: float = 12.0, icon: String = "crosshair") -> LibActionBanner:
	if host == null or not is_instance_valid(host):
		return null
	var old: Variant = host.get_meta(META_KEY) if host.has_meta(META_KEY) else null
	if is_instance_valid(old) and old is LibActionBanner:   # integrate (wave 11): validity first (a freed banner may stay in the meta)
		(old as LibActionBanner).queue_free()
	var b := LibActionBanner.new()
	b.name = "ActionBanner"
	b._build(text, action_text, action, icon)
	if host.size.x > 0.0:                # a narrow host: the text wraps instead of the banner sticking out
		b.custom_minimum_size.x = minf(b.custom_minimum_size.x, maxf(0.0, host.size.x - UI.s(24)))
		b.text_label.custom_minimum_size.x = clampf(host.size.x - UI.s(300), UI.s(120), UI.s(260))
	host.add_child(b)
	host.set_meta(META_KEY, b)
	b.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	b.grow_horizontal = Control.GROW_DIRECTION_BOTH
	b.grow_vertical = Control.GROW_DIRECTION_BEGIN
	b.offset_bottom = -UI.s(18) - Store.f(host.get_meta(RESERVE_META, 0.0))
	b._appear(seconds)
	return b


func _build(text: String, action_text: String, action: Callable, icon: String) -> void:
	theme_type_variation = "Toast"
	mouse_filter = Control.MOUSE_FILTER_STOP
	text_label = UI.label(text)
	text_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # carries names (user data)
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_label.custom_minimum_size.x = UI.s(260)
	text_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	action_button = UI.primary(action_text, icon, func() -> void:
		dismiss()
		if action.is_valid():
			action.call())
	action_button.name = "BannerAction"
	action_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var close := UI.icon_button("x", I18n.t("Close"), dismiss, 14)
	close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(UI.hbox([UI.icon_rect("circle-check", 18, AppTheme.SUCCESS), text_label, action_button, close], 10))
	custom_minimum_size.x = UI.s(420)


func _appear(seconds: float) -> void:
	modulate.a = 0.0
	_tween = create_tween()
	_tween.tween_property(self, "modulate:a", 1.0, 0.18)
	if seconds > 0.0:
		_tween.tween_interval(seconds)
		_tween.tween_property(self, "modulate:a", 0.0, 0.3)
		_tween.tween_callback(queue_free)


## Fade out now.
func dismiss() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tween = create_tween()
	_tween.tween_property(self, "modulate:a", 0.0, 0.18)
	_tween.tween_callback(queue_free)
