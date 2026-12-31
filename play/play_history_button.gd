class_name PlayHistoryButton
extends HBoxContainer
## The arrow back in Play's header, with the list of the last steps behind the small arrow beside it (PlayHistory).
## A click on a step in the list takes back that one and everything after it; while the pointer is on it, those rows show.

const WIDTH_PX := 330
const ROWS := 12

var _back: Button
var _more: Button
var _step := Callable()                  # PlayView.step_back(back: bool)


func setup(step: Callable) -> PlayHistoryButton:
	name = "History"
	_step = step
	add_theme_constant_override("separation", 0)
	_back = UI.icon_button("undo-2", "", func() -> void: _step.call(true))
	_back.name = "Back"
	_more = UI.icon_button("chevron-down", tr("Last steps: take back several at once, or do something again"), func() -> void: open(_more, _step), 12)
	_more.name = "Steps"
	_more.custom_minimum_size.x = UI.s(16)
	add_child(_back)
	add_child(_more)
	return self


func _enter_tree() -> void:
	Play.history.changed.connect(_sync)
	_sync()


func _exit_tree() -> void:
	Play.history.changed.disconnect(_sync)


func _sync() -> void:
	var list := Play.history.steps
	_back.disabled = list.is_empty()
	_more.disabled = list.is_empty() and Play.history.undone.is_empty()
	_back.tooltip_text = tr("Take back: %s (⌘Z)") % list.back()["title"] if not list.is_empty() else tr("Take back the last step on the map (⌘Z)")


static func open(anchor: Control, step: Callable) -> PopupPanel:
	var pop := PopupPanel.new()
	pop.name = "HistoryMenu"
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 12.0, AppTheme.BORDER, 1.0, 10.0, 10.0))
	pop.add_child(content(step, pop.hide))
	pop.popup_hide.connect(pop.queue_free)
	UI._host(anchor).add_child(pop)
	var at := Vector2i(anchor.get_screen_position() + Vector2(0, anchor.size.y + UI.s(4)))
	var screen := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen(anchor.get_window().get_window_id()))
	var fit := func() -> void:
		if is_instance_valid(pop) and pop.visible:
			pop.reset_size()
			pop.position = Vector2i(clampi(at.x, screen.position.x + UI.s(8), maxi(screen.position.x + UI.s(8), screen.end.x - pop.size.x - UI.s(8))), at.y)
	pop.popup(Rect2i(at, Vector2i.ZERO))
	fit.call_deferred()
	return pop


static func content(step: Callable, close: Callable) -> Control:
	var h := Play.history
	var box := UI.vbox([], 2)
	box.custom_minimum_size.x = UI.s(WIDTH_PX)
	var n := h.steps.size()
	var rows: Array[Button] = []
	if not h.undone.is_empty():
		var again := _row(h.undone.back(), I18n.t("Do again: %s") % h.undone.back()["title"], "redo-2")
		again.name = "Redo"
		again.tooltip_text = I18n.t("Does again what you took back last (⇧⌘Z)")
		again.pressed.connect(func() -> void:
			close.call()
			step.call(false))
		box.add_child(again)
		box.add_child(UI.sep())
	if n == 0:
		box.add_child(UI.margin(UI.muted(I18n.t("Nothing to take back.")), 0, 6, 4))
	for i in range(n - 1, maxi(-1, n - 1 - ROWS), -1):
		var b := _row(h.steps[i], str(h.steps[i]["title"]), str(h.steps[i]["icon"]))
		b.name = "Step%d" % (n - 1 - i)
		var count := n - i
		b.tooltip_text = I18n.t("Take this back (⌘Z)") if count == 1 else I18n.t("Take back this and the %d steps after it") % (count - 1)
		b.pressed.connect(func() -> void:
			close.call()
			if count == 1:
				step.call(true)
				return
			var done := h.undo_to(i)
			App.toast(I18n.t("%d steps taken back") % done, "info"))
		b.mouse_entered.connect(func() -> void: _mark(rows, count))
		b.mouse_exited.connect(func() -> void: _mark(rows, 0))
		rows.append(b)
		box.add_child(b)
	box.add_child(UI.sep())
	var foot := UI.muted(I18n.t("Sound, weather, time and the players' picture are not part of this."), true)
	box.add_child(UI.margin(foot, 0, 6, 2))
	return box


static func _row(s: Dictionary, text: String, icon: String) -> Button:
	var b := UI.button(text, icon, Callable(), "Flat")
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var at := UI.muted(str(s["clock"]))
	at.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	at.mouse_filter = Control.MOUSE_FILTER_IGNORE
	at.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	at.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	at.grow_vertical = Control.GROW_DIRECTION_BOTH
	at.offset_right = -UI.s(8)
	at.offset_left = at.offset_right
	b.add_child(at)
	return b


## The first `count` rows go with a click here.
static func _mark(rows: Array[Button], count: int) -> void:
	for i in rows.size():
		if i < count and count > 1:
			rows[i].add_theme_stylebox_override("normal", rows[i].get_theme_stylebox("hover"))
		else:
			rows[i].remove_theme_stylebox_override("normal")
