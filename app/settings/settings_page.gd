class_name SettingsPage
extends VBoxContainer
## A page of the settings window: sections of SettingsKit rows. Rows made with the live_* functions show what is in force
## whenever the page is seen, a setting changes or the window gets the focus: most values have a second place in Play,
## and the window may stay open beside it. Subclasses fill the page in build().

var _live: Array[Callable] = []
var _queued := false


func _init() -> void:
	add_theme_constant_override("separation", UI.s(26))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	AppDesign.plainly(build)
	App.setting_changed.connect(func(_key: String) -> void: sync_later())
	visibility_changed.connect(sync_later)
	get_window().focus_entered.connect(sync_later)


func build() -> void:
	pass


## Removes everything and builds the page again.
func rebuild() -> void:
	for c: Node in get_children():
		remove_child(c)
		c.queue_free()
	_live.clear()
	AppDesign.plainly(build)


func sync_later() -> void:
	if _queued or not is_visible_in_tree():
		return
	_queued = true
	(func() -> void:
		_queued = false
		sync()).call_deferred()


func sync() -> void:
	for c in _live:
		c.call()


func live_toggle(title: String, hint: String, read: Callable, write: Callable, help: String = "") -> MarginContainer:
	var r := SettingsKit.toggle(title, hint, bool(read.call()), write, help)
	var b := SettingsKit.control(r) as BaseButton
	_live.append(func() -> void: b.set_pressed_no_signal(bool(read.call())))
	return r


## A switch that is one app setting.
func setting_toggle(title: String, hint: String, key: String, standard: bool, help: String = "") -> MarginContainer:
	return live_toggle(title, hint, func() -> bool: return bool(App.get_setting(key, standard)), func(on: bool) -> void: App.set_setting(key, on), help)


func live_option(title: String, hint: String, items: Array, read: Callable, write: Callable, help: String = "") -> MarginContainer:
	var r := SettingsKit.option(title, hint, items, read.call(), write, help)
	var o := SettingsKit.control(r) as OptionButton
	_live.append(func() -> void: UI.option_select(o, read.call()))
	return r


func live_percent(title: String, hint: String, read: Callable, write: Callable, help: String = "") -> MarginContainer:
	var r := SettingsKit.percent(title, hint, float(read.call()), write, help)
	_live.append(func() -> void:
		var v := float(read.call())
		(SettingsKit.control(r) as HSlider).set_value_no_signal(v)
		(r.get_meta("number") as Label).text = "%d %%" % roundi(v * 100.0))
	return r


func live_seconds(title: String, hint: String, read: Callable, write: Callable, help: String = "") -> MarginContainer:
	var r := SettingsKit.seconds(title, hint, float(read.call()), write, help)
	_live.append(func() -> void: (SettingsKit.control(r) as SpinBox).set_value_no_signal(float(read.call())))
	return r


func live_pictures(items: Array, read: Callable, write: Callable, w: float = 150.0, h: float = 88.0) -> HFlowContainer:
	var f := SettingsKit.pictures(items, read.call(), write, w, h)
	_live.append(func() -> void: SettingsKit.choose(f, read.call()))
	return f


## A row that leads to a view of the app. shown: its button carries the name of the entry in the app's sidebar.
static func link(title: String, hint: String, view_id: String, args: Dictionary) -> MarginContainer:
	return SettingsKit.buttons(title, hint, [UI.button(I18n.t(str(Views.get_def(view_id).get("title", view_id))), "arrow-right", func() -> void:
		App.navigate(view_id, args))])
