class_name JournalHpSettings
extends VBoxContainer
## Settings of the session log's HP events for one campaign (journalgap, wave 8): which thresholds are
## logged for the party and for enemies. Saved at once through SessionLog.set_hp_event. Used by the
## session log panel ("HP events …" dialog); self-contained, fits a 480 px dialog.
##
##   var s := JournalHpSettings.new()
##   s.setup(campaign_id)          # before or after adding it to the tree

var campaign_id := ""
var _grid: GridContainer
var _checks: Dictionary = {}     # "event|side" -> CheckBox


func setup(cid: String) -> void:
	campaign_id = cid
	if _grid != null:
		_sync()


func _ready() -> void:
	add_theme_constant_override("separation", UI.s(10))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.muted(tr("Choose which hit point changes Play writes to the session log – of tokens and of the initiative list. Friendly NPCs count as party. Entries about enemies and hidden creatures are GM only."), true))
	_grid = UI.grid(3, [])
	_grid.add_theme_constant_override("h_separation", UI.s(18))
	_grid.add_theme_constant_override("v_separation", UI.s(6))
	var head := UI.label(tr("Event"), "Muted")
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_child(head)
	_grid.add_child(_head(tr("Party"), "users"))
	_grid.add_child(_head(tr("Enemies"), "skull"))
	for ev: String in JournalHp.EVENTS:
		var l := UI.label(JournalHp.label(ev))
		l.tooltip_text = JournalHp.hint(ev)
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_grid.add_child(l)
		for side: String in JournalHp.SIDES:
			var cb := UI.check("", false, _on_toggle.bind(ev, side))
			cb.tooltip_text = "%s · %s" % [JournalHp.label(ev), tr("Party") if side == "party" else tr("Enemies")]
			cb.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			# the theme's default check boxes are tiny and an unchecked one vanishes on the inset panel
			cb.add_theme_icon_override("checked", UI.icon("circle-check", 20, AppTheme.ACCENT))
			cb.add_theme_icon_override("unchecked", UI.icon("circle", 20, AppTheme.MUTED))
			cb.add_theme_icon_override("checked_disabled", UI.icon("circle-check", 20, AppTheme.FAINT))
			cb.add_theme_icon_override("unchecked_disabled", UI.icon("circle", 20, AppTheme.FAINT))
			_checks[ev + "|" + side] = cb
			_grid.add_child(cb)
	add_child(UI.panel(UI.margin(_grid, 12, 14, 10), "Inset"))
	add_child(UI.muted(tr("Enemies at 0 HP are already logged as “defeated”. A big hit logs the most severe threshold that is switched on. A change undone within a few seconds takes its entry back – a new drop to 0 after “Back on their feet” is a new “Down”. HP bouncing around a threshold changes the log at most once every %d seconds; the current state is logged when that time is over.") % int(SessionLog.HP_REPEAT_SECONDS), true))
	var reset := UI.button(tr("Reset to defaults"), "rotate-ccw", func() -> void: SessionLog.reset_hp_settings(campaign_id), "Flat")
	reset.size_flags_horizontal = Control.SIZE_SHRINK_END
	add_child(reset)
	SessionLog.hp_settings_changed.connect(_on_settings_changed)
	_sync()


func _head(text: String, icon_name: String) -> Control:
	var b := UI.label(text, "Muted")
	b.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var box := UI.hbox([UI.icon_rect(icon_name, 14, AppTheme.MUTED), b], 4)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	return box


func _sync() -> void:
	var st := SessionLog.hp_settings(campaign_id)
	var on := not campaign_id.is_empty()
	for key: String in _checks:
		var parts := key.split("|")
		var cb: CheckBox = _checks[key]
		cb.set_pressed_no_signal(JournalHp.enabled(st, parts[0], parts[1]))
		cb.disabled = not on


func _on_toggle(pressed: bool, event: String, side: String) -> void:
	if not SessionLog.set_hp_event(campaign_id, event, side, pressed):
		App.toast(tr("Could not save the HP event settings."), "error")
		_sync()


func _on_settings_changed(cid: String) -> void:
	if cid == campaign_id and is_inside_tree():
		_sync()
