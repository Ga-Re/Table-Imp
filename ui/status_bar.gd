class_name StatusBar
extends PanelContainer
## The bar at the very bottom of Play and of the map, scene and asset editor: state · hint or message · values.
##   var bar := StatusBar.new().setup("play", [{id, title, icon, tip, action, rank, off, sample, node}, …])
##   bar.set_hint(text, opts)            the tool's hint ("Head  —  Click: select · Esc: done"), whole parts only, "+3" = the rest
##   bar.set_state(kind, text)           "ok" | "dirty" | "warn"; set_job(text) stands in its place while something runs
##   bar.take(text, kind, "Undo", fn)    a message, with a button if it has an action (App.toast / App.offer come here)
##   bar.put(id, text, opts)             a value on the right, "" = nothing to show now
##   StatusBar.front()                   the bar in sight (short messages go there, app/main.gd)
##   StatusBar.follow(node, callable)    what lies over the views (the dice tray) ends above the bar: callable(its height)
## What is shown, and in which order, is up to the GM (the sliders at the right end or a right click), for each view:
## setting "status_<view>" = {show: {id: bool}, order: [ids], hidden: bool}.

const MESSAGES := "status_messages"          # setting: short messages stand in the bar (else as cards)
const KEEP := 60                             # messages that the bell remembers
const HOLD := 4.0
const STATE := "state"
const HINT := "hint"

## All messages of the app since its start: {text, kind, time}. Newest last.
static var history: Array[Dictionary] = []
static var _all: Array[StatusBar] = []
static var _followers := {}                  # node -> Callable

var _setting := ""
var _items := {}                             # id -> {title, icon, rank, off, node, filled}
var _row := Container.new()
var _state_icon: TextureRect
var _state_label: Label
var _hint := Hint.new()
var _msg_icon: TextureRect
var _msg_label: Label
var _msg_button: Button
var _msg_action := Callable()
var _bell: Button
var _gear: Button
var _state := {"kind": "", "text": "", "tip": ""}
var _jobs := {}                              # source -> text, the newest last
var _message := false
var _urgent := false
var _lines: Array[float] = []
var _hold := Timer.new()
var _lent := ""
var _own_hint := []


func setup(view: String, items: Array) -> StatusBar:
	_setting = "status_" + view
	name = "StatusBar"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED      # every text here is translated already
	var ground := AppTheme.sb(AppTheme.SURFACE, 0, AppTheme.BORDER, 0, 10, 2)
	ground.border_width_top = maxi(1, UI.s(1) / 2)
	add_theme_stylebox_override("panel", ground)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_row.custom_minimum_size = UI.sv(120, 24)
	_row.mouse_filter = Control.MOUSE_FILTER_PASS
	_row.sort_children.connect(_arrange)
	_row.draw.connect(_draw_lines)
	add_child(_row)
	_state_icon = UI.icon_rect("circle-check", 14, AppTheme.SUCCESS)
	_state_label = _text(AppTheme.TEXT)
	_state_label.name = "State"
	_msg_icon = UI.icon_rect("info", 15)
	_msg_label = _text(AppTheme.TEXT)
	_msg_label.name = "Message"
	_hint.name = "Hint"
	_hint.asked.connect(_show_hints)
	_msg_button = small_button(" ", "", "", _on_msg_action)
	_msg_button.name = "MessageAction"
	_msg_button.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_msg_button.add_theme_color_override("font_color", AppTheme.ACCENT)
	_msg_button.add_theme_color_override("font_hover_color", AppTheme.ACCENT)
	_msg_button.add_theme_stylebox_override("normal", AppTheme.sb(AppTheme.SURFACE3, 4, AppTheme.BORDER, 1, 7, 1))
	_msg_button.add_theme_stylebox_override("hover", AppTheme.sb(AppTheme.SURFACE3, 4, AppTheme.ACCENT, 1, 7, 1))
	for c: Control in [_state_icon, _state_label, _hint, _msg_icon, _msg_label, _msg_button]:
		_row.add_child(c)
	for it: Dictionary in items:
		_add(it)
	_bell = _button("bell", tr("Latest messages"), _show_messages)
	_bell.name = "Messages"
	_gear = _button("sliders-horizontal", tr("Choose what stands here"), choose)
	_gear.name = "Choose"
	_row.add_child(_bell)
	_row.add_child(_gear)
	_hold.one_shot = true
	_hold.timeout.connect(_end_message)
	add_child(_hold)
	_sync_state()
	_sync_shown()
	return self


func _enter_tree() -> void:
	_all.append(self)
	App.setting_changed.connect(_on_setting)
	App.notice_requested.connect(_on_notice)
	App.notice_cleared.connect(_on_notice)
	Library.import_progress.connect(_on_import)
	Library.import_finished.connect(_on_import_finished)
	visibility_changed.connect(_tell)
	resized.connect(_tell)
	_tell()


func _exit_tree() -> void:
	_all.erase(self)
	App.setting_changed.disconnect(_on_setting)
	App.notice_requested.disconnect(_on_notice)
	App.notice_cleared.disconnect(_on_notice)
	Library.import_progress.disconnect(_on_import)
	Library.import_finished.disconnect(_on_import_finished)
	visibility_changed.disconnect(_tell)
	resized.disconnect(_tell)
	_tell()


static func front() -> StatusBar:
	for b in _all:
		if b.is_visible_in_tree():
			return b
	return null


## How much of the window's bottom edge the bar takes (0: none in sight).
static func height() -> float:
	var bar := front()
	return bar.get_combined_minimum_size().y if bar != null else 0.0


static func follow(node: Node, told: Callable) -> void:
	_followers[node] = told
	node.tree_exiting.connect(func() -> void: _followers.erase(node))
	told.call(height())


static func _tell() -> void:
	for told: Callable in _followers.values():
		told.call(height())


## A message of the app for the bell, wherever it is shown.
static func note(text: String, kind: String) -> void:
	history.append({"text": text, "kind": kind, "time": Time.get_time_string_from_system().left(5)})
	while history.size() > KEEP:
		history.pop_front()

# ================================================================ contents

func set_hint(text: String, opts := {}) -> void:
	text = KeyMap.fit_for(self, text)
	if _lent.is_empty():
		_hint.fill(text, opts)
	else:
		_own_hint = [text, opts]
	var urgent: bool = opts.get("urgent", false)
	if urgent != _urgent:                    # without this text one would not know what to do next: a hidden bar comes back
		_urgent = urgent
		_sync_shown()


## The hint as it was given (tests).
func hint_text() -> String:
	return _hint.text


func hint_head() -> String:
	return _hint.head


func set_state(kind: String, text: String, tip := "") -> void:
	_state = {"kind": kind, "text": text, "tip": tip}
	_sync_state()


func set_job(text: String, source := "view") -> void:
	_jobs.erase(source)
	if not text.is_empty():
		_jobs[source] = text
	_sync_state()


func state_text() -> String:
	return _state_label.text


## opts: icon, color, tip. A bar without this value ignores it.
func put(id: String, text: String, opts := {}) -> void:
	if not _items.has(id):
		return
	var it: Dictionary = _items[id]
	it.filled = not text.is_empty()
	var b := it.node as Button
	b.text = text
	b.tooltip_text = opts.get("tip", it.tip)
	var look := str(opts.get("icon", it.icon)) + str(opts.get("color", ""))
	if look != it.get("look", ""):
		it.look = look
		var icon: String = opts.get("icon", it.icon)
		b.icon = null if icon.is_empty() else UI.icon(icon, 14, opts.get("color", AppTheme.MUTED))
		b.add_theme_color_override("font_color", opts.get("color", AppTheme.TEXT))
	_row.queue_sort()


func value(id: String) -> String:
	return (_items[id].node as Button).text if _items[id].filled else ""


## Is it chosen to be shown? (Whether there is room for it is another matter: is_shown.)
func wants(id: String) -> bool:
	return bool(_config().get("show", {}).get(id, not _items[id].off if _items.has(id) else true))


func is_shown(id: String) -> bool:
	return (_items[id].node as Control).is_visible_in_tree()


func set_wanted(id: String, on: bool) -> void:
	var c := _config()
	c.get_or_add("show", {})[id] = on
	App.set_setting(_setting, c)


func set_hidden(on: bool) -> void:
	var c := _config()
	c.hidden = on
	App.set_setting(_setting, c)


func is_hidden() -> bool:
	return bool(_config().get("hidden", false))


## The values from left to right.
func order() -> Array:
	var out: Array = (_config().get("order", []) as Array).filter(func(id: Variant) -> bool: return _items.has(id))
	for id: String in _items:
		if not out.has(id):
			out.append(id)
	return out


func move(id: String, by: int) -> void:
	var list := order()
	var at := list.find(id)
	list.remove_at(at)
	list.insert(clampi(at + by, 0, list.size()), id)
	var c := _config()
	c.order = list
	App.set_setting(_setting, c)


## Shows a message for a few seconds in place of the hint, with a button if it has an action. false: it belongs on a card
## (an error, several lines, no room).
func take(text: String, kind: String, action_text := "", action := Callable()) -> bool:
	if kind == "error" or text.contains("\n") or not is_visible_in_tree() or not bool(App.get_setting(MESSAGES, true)):
		return false
	var button := _msg_button.text
	_msg_button.text = action_text if action.is_valid() else ""
	if _width(_msg_label, text) + UI.s(24) + _action_width() > _row.size.x - _end_width() - UI.s(GAP):
		_msg_button.text = button
		return false
	_msg_action = action
	var look: Array = _looks(kind)
	_msg_icon.texture = UI.icon(look[0], 15, look[1])
	_msg_label.text = text
	_message = true
	_hold.start(HOLD + maxf(text.length() - 60, 0) / 30.0 + (4.0 if action.is_valid() else 0.0))
	_row.queue_sort()
	return true


func message() -> String:
	return _msg_label.text if _message else ""


## What the button of the message does (Undo …).
func _on_msg_action() -> void:
	var action := _msg_action
	_end_message()
	if action.is_valid():
		action.call()


func _action_width() -> float:
	return 0.0 if _msg_button.text.is_empty() else _msg_button.get_combined_minimum_size().x + UI.s(8)


## A hint in place of the tool's while something else is going on (a panel is dragged); "" = the tool's again.
func lend_hint(text: String) -> void:
	if text == _lent:
		return
	if _lent.is_empty():
		_own_hint = [_hint.text, _hint.opts]
	_lent = text
	if text.is_empty():
		_hint.fill(_own_hint[0], _own_hint[1])
	else:
		_end_message()
		_hint.fill(text, {})

# ================================================================ inside

const GAP := 12.0


func _add(it: Dictionary) -> void:
	var def := {"title": it.title, "icon": it.get("icon", ""), "tip": it.get("tip", it.title), "rank": it.get("rank", 5),
		"off": it.get("off", false), "filled": it.has("node"), "node": it.get("node")}
	if def.node == null:
		var b := _button(def.icon, def.tip, it.get("action", Callable()))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		if it.has("sample"):                 # the neighbours stand still while it counts
			_at_least(b, it.sample)
		def.node = b
	def.node.name = "Value_" + str(it.id)
	_items[it.id] = def
	_row.add_child(def.node)


func _button(icon: String, tip: String, action: Callable) -> Button:
	return small_button("", icon, tip, action)


static func small_button(text: String, icon: String, tip: String, action: Callable) -> Button:
	var b := UI.button(text, "", action, "Flat", tip)
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if not icon.is_empty():
		b.icon = UI.icon(icon, 14, AppTheme.MUTED)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if not text.is_empty() else HORIZONTAL_ALIGNMENT_CENTER
	b.ready.connect(func() -> void: b.add_theme_font_size_override("font_size", b.get_theme_font_size("font_size", "Small")))
	b.add_theme_constant_override("h_separation", UI.s(5))
	b.add_theme_color_override("font_color", AppTheme.TEXT)
	for state in ["normal", "pressed", "focus", "disabled"]:
		b.add_theme_stylebox_override(state, AppTheme.sb(Color.TRANSPARENT, 4, Color.TRANSPARENT, 0, 5, 2))
	b.add_theme_stylebox_override("hover", AppTheme.sb(AppTheme.SURFACE3, 4, Color.TRANSPARENT, 0, 5, 2))
	if not action.is_valid():
		b.mouse_default_cursor_shape = Control.CURSOR_ARROW
	return b


## − 52 % + for the zoom of a view; `fit` adds a button that shows everything.
static func zoom_box(step: Callable, middle: Callable, middle_tip: String, fit := Callable(), fit_tip := "") -> HBoxContainer:
	var value := small_button("100 %", "", middle_tip, middle)
	value.name = "Zoom"
	value.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_at_least(value, "100 %")
	var box := UI.hbox([small_button("", "minus", I18n.t("Zoom out"), step.bind(1.0 / 1.25)), value,
		small_button("", "plus", I18n.t("Zoom in"), step.bind(1.25))], 0)
	if fit.is_valid():
		box.add_child(small_button("", "maximize", fit_tip, fit))
	return box


## As wide as this text at least.
static func _at_least(b: Button, sample: String) -> void:
	b.ready.connect(func() -> void:
		var text := b.text
		b.text = sample
		b.custom_minimum_size.x = b.get_combined_minimum_size().x
		b.text = text)


func set_zoom(percent: int) -> void:
	(_items.zoom.node.get_node("Zoom") as Button).text = "%d %%" % percent


## A small text; `whole`: as wide as it needs to be, never cut off.
static func _text(color: Color, whole := false) -> Label:
	var l := UI.label("", "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", color)
	l.clip_text = not whole
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING if whole else TextServer.OVERRUN_TRIM_ELLIPSIS
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	return l


static func _width(l: Label, text: String) -> float:
	return ceilf(l.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x) + 2.0


static func _looks(kind: String) -> Array:
	return {"success": ["circle-check", AppTheme.SUCCESS], "warning": ["triangle-alert", AppTheme.WARNING],
		"error": ["circle-alert", AppTheme.DANGER]}.get(kind, ["info", AppTheme.INFO])


func _config() -> Dictionary:
	return (App.get_setting(_setting, {}) as Dictionary).duplicate(true)


func _sync_shown() -> void:
	visible = _urgent or not is_hidden()
	_row.queue_sort()


func _sync_state() -> void:
	var text: String = _state.text
	var look: Array = {"ok": ["circle-check", AppTheme.SUCCESS], "warn": ["triangle-alert", AppTheme.WARNING]}.get(
		_state.kind, ["circle-dot", AppTheme.ACCENT])
	var tip: String = _state.tip
	if App.notices.has(App.UNSAVED_NOTICE):
		text = tr("Not saved")
		look = ["triangle-alert", AppTheme.DANGER]
		tip = str(App.notice_texts(App.UNSAVED_NOTICE)[0])
	elif not _jobs.is_empty():
		text = str(_jobs.values()[-1])
		look = ["loader", AppTheme.ACCENT]
		tip = text
	_state_label.text = text
	_state_icon.texture = UI.icon(look[0], 14, look[1])
	_state_icon.mouse_filter = Control.MOUSE_FILTER_PASS
	_state_icon.tooltip_text = tip if not tip.is_empty() else text
	_state_label.tooltip_text = _state_icon.tooltip_text
	_row.queue_sort()


## Width of the bell and the sliders at the right end.
func _end_width() -> float:
	return _bell.get_combined_minimum_size().x + _gear.get_combined_minimum_size().x


## From the right: sliders, bell, the values; from the left: the state; the hint takes what is between. Without enough
## room the values with the highest rank go first, then the words of the state.
func _arrange() -> void:
	var w := _row.size.x
	var gap := UI.s(GAP)
	var must := not _jobs.is_empty() or App.notices.has(App.UNSAVED_NOTICE)
	var has_state := not _message and not _state_label.text.is_empty() \
		and (wants(STATE) or must)
	var state_text := _width(_state_label, _state_label.text)
	var icon := UI.s(14)
	var middle := 0.0
	if _message:
		middle = _width(_msg_label, _msg_label.text) + UI.s(24) + _action_width()
	elif wants(HINT):
		middle = minf(_hint.full_width(), maxf(UI.s(220), w * 0.3))
	var by_rank := order().filter(func(id: String) -> bool: return _items[id].filled and wants(id))
	by_rank.sort_custom(func(a: String, b: String) -> bool: return _items[a].rank < _items[b].rank)
	var shown := []
	var words := true
	for with_words: bool in ([true] if must else [true, false]):
		words = with_words
		var left := w - _end_width() - middle - gap
		if has_state:
			left -= icon + gap * 2.0 + (state_text + UI.s(5) if words else 0.0)
		shown = []
		for id: String in by_rank:
			var need: float = _items[id].node.get_combined_minimum_size().x + UI.s(4)
			if need > left:
				break
			left -= need
			shown.append(id)
		if shown.size() == by_rank.size():
			break
	_lines.clear()
	# ---- the right end
	var x := w
	for b: Button in [_gear, _bell]:
		x -= b.get_combined_minimum_size().x
		_put(b, x)
	var list := order()
	list.reverse()
	if not shown.is_empty():
		x -= UI.s(4)
		_lines.append(x)
		x -= UI.s(4)
	for id: String in list:
		var node: Control = _items[id].node
		node.visible = shown.has(id)
		if node.visible:
			x -= node.get_combined_minimum_size().x
			_put(node, x)
			x -= UI.s(4)
	if not shown.is_empty():
		_lines.append(x)
	# ---- the left end
	var at := 0.0
	_state_icon.visible = has_state
	_state_label.visible = has_state and words
	if has_state:
		_put(_state_icon, at, icon)
		at += icon
		if words:
			at += UI.s(5)
			_put(_state_label, at, state_text)
			at += state_text
		at += gap
		_lines.append(at)
		at += gap
	_msg_icon.visible = _message
	_msg_label.visible = _message
	_msg_button.visible = _message and not _msg_button.text.is_empty()
	_hint.visible = not _message and wants(HINT)
	var room := maxf(0.0, x - gap - at)
	if _message:
		_put(_msg_icon, at, UI.s(15))
		var wide := minf(_width(_msg_label, _msg_label.text), maxf(0.0, room - UI.s(22) - _action_width()))
		_put(_msg_label, at + UI.s(22), wide)
		if _msg_button.visible:
			_put(_msg_button, at + UI.s(22) + wide + UI.s(8))
	elif _hint.visible:
		_row.fit_child_in_rect(_hint, Rect2(at, 0, room, _row.size.y))
	_row.queue_redraw()


func _put(c: Control, x: float, w := -1.0) -> void:
	var m := c.get_combined_minimum_size()
	_row.fit_child_in_rect(c, Rect2(x, roundf((_row.size.y - m.y) * 0.5), w if w >= 0.0 else m.x, m.y))


func _draw_lines() -> void:
	for x: float in _lines:
		_row.draw_line(Vector2(x, UI.s(3)), Vector2(x, _row.size.y - UI.s(3)), AppTheme.BORDER, maxf(1.0, UI.s(1) * 0.5))


func _end_message() -> void:
	_message = false
	_row.queue_sort()


func _on_setting(key: String) -> void:
	if key == _setting:
		_sync_shown()


func _on_notice(_id: String, _text := "", _action_text := "", _action := Callable()) -> void:
	_sync_state()


func _on_import(done: int, total: int, label: String) -> void:
	var running := total > 0 and done < total
	set_job(tr("Importing %d %%") % roundi(100.0 * done / total) + ("" if label.is_empty() else " · " + label) if running else "", "import")


func _on_import_finished(_result: Dictionary) -> void:
	set_job("", "import")


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
		choose()
		accept_event()

# ================================================================ windows above the bar

func _show_hints() -> void:
	_open(hints_list(), _hint, false)


func _show_messages() -> void:
	_open(messages_list(), _bell, true)


## The window to choose what the bar shows.
func choose() -> void:
	var box := UI.vbox([], 4)
	_fill_choice(box)
	_open(box, _gear, true)


## Every hint of the tool, one below the other: what you do, what it does.
func hints_list() -> Control:
	var grid := UI.grid(2)
	grid.add_theme_constant_override("h_separation", UI.s(20))
	grid.add_theme_constant_override("v_separation", UI.s(5))
	for p: Array in _hint.all():
		for i in 2:
			var l := _text(AppTheme.TEXT if i == 0 else AppTheme.MUTED, true)
			l.text = p[i] if i == 1 or not p[0].is_empty() else "–"
			if i == 1 and _width(l, l.text) > UI.s(360):
				l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				l.custom_minimum_size.x = UI.s(360)
			grid.add_child(l)
	var box := UI.vbox([grid], 8)
	if not _hint.head.is_empty():
		var head := UI.label(_hint.head, "Bold")
		head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(head)
		box.move_child(head, 0)
	return box


func messages_list() -> Control:
	var box := UI.vbox([UI.label(tr("Latest messages"), "Bold")], 7)
	if history.is_empty():
		box.add_child(UI.muted(tr("No messages yet.")))
	var rows := UI.vbox([], 7)
	for i in range(history.size() - 1, -1, -1):
		var m: Dictionary = history[i]
		var look: Array = _looks(m.kind)
		var text := _text(AppTheme.TEXT, true)
		text.text = m.text
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.custom_minimum_size.x = UI.s(330)
		var time := _text(AppTheme.MUTED, true)
		time.text = m.time
		var row := UI.hbox([UI.icon_rect(look[0], 15, look[1]), text, time], 8)
		for c: Control in row.get_children():
			c.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		rows.add_child(row)
	if history.size() > 10:
		var sc := UI.scroll(rows)
		sc.custom_minimum_size = UI.sv(410, 300)
		box.add_child(sc)
	elif not history.is_empty():
		box.add_child(rows)
	return box


func _fill_choice(box: VBoxContainer) -> void:
	UI.clear(box)
	box.add_child(UI.label(tr("Status bar"), "Bold"))
	box.add_child(_choice(STATE, tr("Saved or not, running imports"), "circle-check"))
	box.add_child(_choice(HINT, tr("Hints of the tool"), "lightbulb"))
	box.add_child(UI.sep())
	box.add_child(UI.muted(tr("Values on the right, from left to right")))
	var list := order()
	for id: String in list:
		var row := _choice(id, _items[id].title, _items[id].icon)
		for by: int in [-1, 1]:
			var b := UI.icon_button("chevron-up" if by < 0 else "chevron-down", tr("Further left") if by < 0 else tr("Further right"), func() -> void:
				move(id, by)
				_fill_choice.call_deferred(box), 15)
			b.disabled = id == (list[0] if by < 0 else list[-1])
			row.add_child(b)
		box.add_child(row)
	box.add_child(UI.sep())
	var cards := UI.toggle(tr("Short messages in the bar"), bool(App.get_setting(MESSAGES, true)), func(on: bool) -> void: App.set_setting(MESSAGES, on))
	cards.name = "InBar"
	cards.tooltip_text = tr("Off: they open as cards at the bottom right. Errors and questions always do.")
	box.add_child(cards)
	var back := UI.button(tr("Back to the default"), "rotate-ccw", func() -> void:
		App.set_setting(_setting, {})
		_fill_choice.call_deferred(box), "Flat")
	back.name = "Default"
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(back)


func _choice(id: String, title: String, icon: String) -> HBoxContainer:
	var t := UI.toggle(title, wants(id), func(on: bool) -> void: set_wanted(id, on))
	t.name = "Show_" + id
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.custom_minimum_size.x = UI.s(270)
	return UI.hbox([UI.icon_rect(icon if not icon.is_empty() else "circle-dot", 16, AppTheme.MUTED), t], 8)


func _open(content: Control, anchor: Control, right: bool) -> PopupPanel:
	var pop := PopupPanel.new()
	pop.name = "StatusPopup"
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10.0, AppTheme.BORDER, 1.0, 14.0, 12.0))
	pop.add_child(content)
	pop.popup_hide.connect(pop.queue_free)
	UI._host(self).add_child(pop)
	var fit := func() -> void:
		if is_instance_valid(pop) and is_inside_tree():
			pop.reset_size()
			var x := anchor.get_screen_position().x + (anchor.size.x - pop.size.x if right else 0.0)
			pop.position = Vector2i(int(x), int(get_screen_position().y - pop.size.y - UI.s(6)))
	content.minimum_size_changed.connect(func() -> void: fit.call_deferred())
	pop.popup(Rect2i(Vector2i(get_screen_position()), Vector2i.ZERO))
	fit.call()
	return pop


## The hint: a head (what is chosen, the tool's name) and parts "what you do: what happens". Only whole parts stand in the
## bar, the button behind them opens all.
class Hint:
	extends Container

	signal asked

	var text := ""
	var opts := {}
	var head := ""
	var parts: Array = []                    # [what you do, what happens]
	var more: Array = []                     # only in the list
	var _shown_head: Label
	var _dot: TextureRect
	var _boxes: Array[Control] = []
	var _rest: Button

	func _init() -> void:
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_PASS

	## opts: head (another head than the one in the text), color (a dot before the head), more (a longer text, only for the
	## list), bare (no head).
	func fill(t: String, with: Dictionary) -> void:
		opts = with
		var key := t + str(opts)
		if get_meta("key", "") == key:
			return
		set_meta("key", key)
		text = t
		var p := StatusBar.parse(t)
		head = "" if opts.get("bare", false) else str(opts.get("head", p.head))
		parts = p.parts
		more = StatusBar.parse(str(opts.get("more", ""))).parts.filter(func(m: Array) -> bool: return not parts.has(m))
		_boxes.clear()
		for c in get_children():
			remove_child(c)
			c.queue_free()
		_dot = null
		_shown_head = null
		if not head.is_empty():
			if opts.has("color"):
				_dot = UI.icon_rect("circle", 9, opts.color)
				add_child(_dot)
			_shown_head = StatusBar._text(AppTheme.TEXT)
			_shown_head.text = head
			add_child(_shown_head)
		for q: Array in parts:
			var box := UI.hbox([], 4)
			box.mouse_filter = Control.MOUSE_FILTER_PASS
			for i in 2:
				if q[i].is_empty():
					continue
				var l := StatusBar._text(AppTheme.TEXT if i == 0 else AppTheme.MUTED, true)
				l.text = q[i] + (":" if i == 0 else "")
				box.add_child(l)
			_boxes.append(box)
			add_child(box)
		_rest = StatusBar.small_button("+9", "", I18n.t("All hints of this tool"), func() -> void: asked.emit())
		_rest.name = "AllHints"
		add_child(_rest)
		tooltip_text = t
		queue_sort()
		var host := get_parent() as Container
		if host != null:
			host.queue_sort()

	func all() -> Array:
		return parts + more

	func full_width() -> float:
		var w := _head_width()
		for b in _boxes:
			w += b.get_combined_minimum_size().x + UI.s(16)
		return w + (_rest.get_combined_minimum_size().x if _rest != null and not more.is_empty() else 0.0)

	func shown_parts() -> int:
		return _boxes.filter(func(b: Control) -> bool: return b.visible).size()

	func _head_width() -> float:
		if _shown_head == null:
			return 0.0
		return StatusBar._width(_shown_head, head) + UI.s(16) + (UI.s(15) if _dot != null else 0.0)

	func _notification(what: int) -> void:
		if what != NOTIFICATION_SORT_CHILDREN or _rest == null:
			return
		var x := 0.0
		if _dot != null:
			_middle(_dot, x, UI.s(9))
			x += UI.s(15)
		if _shown_head != null:
			var hw := minf(StatusBar._width(_shown_head, head), maxf(0.0, size.x - x))
			_middle(_shown_head, x, hw)
			x += hw + UI.s(16)
		var tail := _rest.get_combined_minimum_size().x
		var n := 0
		for i in _boxes.size():
			var w := _boxes[i].get_combined_minimum_size().x
			var last := i == _boxes.size() - 1 and more.is_empty()
			var fits := n == i and x + w + (0.0 if last else UI.s(16) + tail) <= size.x
			_boxes[i].visible = fits
			if fits:
				_middle(_boxes[i], x, w)
				x += w + UI.s(16)
				n += 1
		var left := _boxes.size() - n + more.size()
		_rest.visible = left > 0 and x + tail <= size.x + UI.s(16)
		_rest.text = "+%d" % left
		_middle(_rest, minf(x, maxf(0.0, size.x - tail)), tail)

	func _middle(c: Control, x: float, w: float) -> void:
		var h := c.get_combined_minimum_size().y
		fit_child_in_rect(c, Rect2(x, roundf((size.y - h) * 0.5), w, h))


## "Head  —  Click: select · Esc: done" or "Head – …" -> {head, parts: [[what you do, what happens]]}.
static func parse(text: String) -> Dictionary:
	var out := {"head": "", "parts": []}
	var rest := text.strip_edges()
	var at := rest.find("  —  ")
	if at > 0:
		out.head = rest.left(at).strip_edges()
		rest = rest.substr(at + 5)
	else:
		at = rest.find(" – ")
		var first := rest.find("·")
		if at > 0 and at <= 40 and (first < 0 or at < first) and not rest.left(at).contains(": "):
			out.head = rest.left(at).strip_edges()
			rest = rest.substr(at + 3)
	for p in rest.split("·", false):
		var t := p.strip_edges()
		var colon := t.find(": ")
		if colon > 0:
			out.parts.append([t.left(colon), t.substr(colon + 2)])
		elif not t.is_empty():
			out.parts.append(["", t])
	return out
