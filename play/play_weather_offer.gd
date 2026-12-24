class_name PlayWeatherOffer
extends PanelContainer
## Top of the Sound tab: the calendar weather changed → matching sounds for the mixer (one click adds them). Shown only
## while there is an offer; the Sound tab carries a dot meanwhile (play view). Nothing of it covers the map.

var _box: VBoxContainer


func _init() -> void:
	add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.97), 10.0, AppTheme.INFO, 1.0, 12.0, 8.0))
	_box = UI.vbox([], 6)
	add_child(_box)
	visible = false


func _ready() -> void:
	Play.sky.offer.connect(func(_o: Dictionary) -> void: sync())
	Play.sky.changed.connect(sync)
	sync()


func sync() -> void:
	var o: Dictionary = Play.sky.current_offer if Play.is_running() else {}
	if o.is_empty():
		visible = false
		return
	UI.clear(_box)
	var title := UI.label(tr("Weather: %s") % str(o.get("label", "")), "H3")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var close := UI.icon_button("x", tr("Not now"), func() -> void: Play.sky.dismiss_offer())
	_box.add_child(UI.hbox([UI.icon_rect(str(o.get("icon", "cloud-rain")), 18, AppTheme.INFO), title, close], 8))
	var items: Array = o.get("items", [])
	if not items.is_empty():
		_box.add_child(UI.muted(tr("Matching sounds for the mixer:"), true))
		var flow := UI.flow([], 4)
		for it in items:
			var id := str((it as Dictionary).get("id", ""))
			var nm := str(it.get("name", ""))
			var b := UI.button(nm if nm.length() <= 24 else nm.left(23) + "…", "plus", func() -> void: Play.sky.add_sound(id), "", "%s\n%s" % [nm, tr("Add as an ambience layer")])
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			flow.add_child(b)
		_box.add_child(flow)
	var stale: Array = o.get("stale", [])
	var row := UI.flow([], 6)
	row.alignment = FlowContainer.ALIGNMENT_END
	if not stale.is_empty():
		# playgap: on a level where the weather is not heard the sounds are not "old" — they just stop here
		if bool(o.get("not_heard", false)):
			row.add_child(UI.button(tr("Stop weather sounds"), "volume-x", func() -> void: Play.sky.remove_sounds(stale), "", tr("Fade out the weather sounds: the weather is not heard on this level")))
		else:
			row.add_child(UI.button(tr("Stop old weather sounds"), "volume-x", func() -> void: Play.sky.remove_sounds(stale), "", tr("Fade out the sounds added for the previous weather")))
	if not items.is_empty() or not stale.is_empty():
		row.add_child(UI.button(tr("Apply all"), "check", func() -> void: Play.sky.accept_offer(), "Primary", tr("Add the matching sounds and stop the old weather sounds")))
	_box.add_child(row)
	var auto := UI.check(tr("Always do this automatically"), PlaySky.auto_sounds(), func(on: bool) -> void: Play.sky.set_auto_sounds(on))
	auto.tooltip_text = tr("Weather sounds follow the calendar weather by themselves (setting, also on the Weather tab)")
	_box.add_child(auto)
	visible = true
