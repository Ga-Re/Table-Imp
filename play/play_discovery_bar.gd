class_name PlayDiscoveryBar
extends VBoxContainer
## The questions of the automatic discovery over the battle map (wiki stage 4): "Should the players know X now?" with
## Yes / No and the reason. Nothing changes without an answer. Also looks now and then which NPC tokens the players see.

const SHOWN := 3
const TOKEN_CHECK := 1.0

var _timer: Timer


func _init() -> void:
	add_theme_constant_override("separation", UI.s(6))
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_timer = Timer.new()
	_timer.wait_time = TOKEN_CHECK
	_timer.timeout.connect(func() -> void:
		if is_visible_in_tree():
			WikiDiscover.check_tokens())
	add_child(_timer)


func _ready() -> void:
	WikiDiscover.watch()
	WikiDiscover.bus().changed.connect(_rebuild)
	_timer.start()
	_rebuild()


func _rebuild() -> void:
	for c: Node in get_children():
		if c != _timer:
			c.queue_free()
	var list := WikiDiscover.pending()
	for p: Dictionary in list.slice(0, SHOWN):
		add_child(_card(p))
	if list.size() > SHOWN:
		var more := UI.muted(tr("+ %d more questions") % (list.size() - SHOWN))
		more.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		add_child(more)


func _card(p: Dictionary) -> Control:
	var key := str(p["key"])
	var state := str(p["state"])
	var q := (tr("Should the players know “%s” now?") if state == "known" else tr("Should the players have heard of “%s”?")) % str(p["title"])
	var text := UI.label(q)
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.custom_minimum_size.x = UI.s(260)
	var why := UI.muted(str(p["why"]), true)
	why.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var pid := str(p["page_id"])
	var look := UI.icon_button("book", tr("Open the page as a card"), func() -> void: WikiCard.show_page(self, pid), 16)
	var yes := UI.button(tr("Yes"), "check", func() -> void: WikiDiscover.answer(key, true), "Primary")
	var no := UI.button(tr("No"), "x", func() -> void: WikiDiscover.answer(key, false))
	var col: Color = WikiPagePanel.STATE_COLORS[state]
	var box := UI.hbox([UI.icon_rect(WikiPagePanel.STATE_ICONS[state], 18, col), UI.vbox([text, why], 2), look, yes, no], 8)
	for c: Node in box.get_children():
		(c as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var panel := UI.panel(box, "")
	panel.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE.blend(Color(col, 0.10)), 8, Color(col, 0.55), 1, 12, 8))
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	return panel
