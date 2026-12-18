class_name PlayFlowOverlay
extends VBoxContainer
## The scene flow's banners on the play map (scene editor P7, preview "Play"): a stack at the bottom centre of the map,
## right above the quick bar — the last lines of what the triggers did (pills, they fade after a few seconds), the GM's
## cards (read-aloud text with "Show on the TV", trap with "Roll saving throws" / "Roll damage", GM note) and the
## questions of triggers "With confirmation":
##   "Brom enters “Bridge middle” – trigger the trap “Rotten planks”?"   DEX saving throw DC 12 · 2d6 …
##                                              [Never in this scene] [Later] [Trigger]
## Everything comes from Play.flow (PlayFlow: confirms, cards, log_lines); the widget only draws it. GM window only.
## Node names (tests): Confirm_<trigger id> (Never, Later, Fire), Card_<card id> (ShowOnTv, RollSaves, RollDamage,
## CloseCard), Log_<n>.

const MAX_W := 520.0
const GAP := 8.0
const MAX_TEXT_H := 160.0
const MAX_CARDS := 3

var _host: Control
var _timer: Timer
## The frame the stack stands in: as tall as the stack, at most up to the map's top edge — a low map (small window)
## scrolls the stack instead of letting it grow over the top bar.
var _scroll: ScrollContainer
var _place_queued := false
## A panel at the bottom of the map the stack must not cover (the play view's tool hint, bottom left; P8): when it is
## shown under the stack's width, the stack stands above it.
var avoid: Control


func setup(host: Control) -> PlayFlowOverlay:
	_host = host
	name = "FlowOverlay"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", UI.s(GAP))
	alignment = BoxContainer.ALIGNMENT_END
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = ScrollContainer.new()
	_scroll.name = "FlowScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.z_index = 18   # above the world map (16) and the wiki cards (17): a question must not hide under them
	_scroll.add_child(self)
	host.add_child(_scroll)
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_scroll.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_scroll.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(rebuild)
	add_child(_timer)
	host.resized.connect(_queue_place)
	Play.flow.ui_changed.connect(rebuild)
	Play.scene_changed.connect(rebuild)
	minimum_size_changed.connect(_queue_place)
	rebuild()
	return self


func _width() -> float:
	var w := UI.s(MAX_W)
	if _host != null and _host.size.x > 1.0:
		w = minf(w, _host.size.x - UI.s(32))
	return maxf(UI.s(220), w)


## Place the stack again (the panel it avoids moved / changed).
func relayout() -> void:
	_queue_place()


func _queue_place() -> void:
	if not _place_queued:
		_place_queued = true
		_place.call_deferred()


## Bottom centre, above the strip the quick bar reserves (LibActionBanner.RESERVE_META of the host).
func _place() -> void:
	_place_queued = false
	if _host == null or not is_instance_valid(_host) or _scroll == null:
		return
	var w := _width()
	for c in get_children():
		if not (c is Control):
			continue
		var cc := c as Control
		if not cc.has_meta("pill"):
			cc.custom_minimum_size.x = w
			continue
		# a long line is cut with "…" at the stack's width (the whole text is its tooltip)
		var lbl: Label = cc.get_meta("label")
		var natural := lbl.get_theme_font("font").get_string_size(lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			lbl.get_theme_font_size("font_size")).x + 1.0
		lbl.custom_minimum_size.x = minf(natural, maxf(UI.s(40), w - UI.s(44)))
	var reserve := Store.f(_host.get_meta(LibActionBanner.RESERVE_META, 0.0))
	var h := get_combined_minimum_size().y
	var sw := w + float(_scroll.get_v_scroll_bar().get_combined_minimum_size().x)
	var bottom := UI.s(12) + reserve
	var over_hint := _avoid_top(sw)
	if over_hint > 0.0:
		bottom = maxf(bottom, over_hint + UI.s(8))
	var room := maxf(UI.s(60), _host.size.y - UI.s(12) - bottom) if _host.size.y > 1.0 else h
	var over := h > room + 0.5
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if over else ScrollContainer.SCROLL_MODE_DISABLED
	# the frame only takes the mouse wheel when it scrolls (else the map under the gaps keeps every click)
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS if over else Control.MOUSE_FILTER_IGNORE
	if not over:
		sw = w
	_scroll.offset_left = -sw * 0.5
	_scroll.offset_right = sw * 0.5
	_scroll.offset_bottom = -bottom
	_scroll.offset_top = _scroll.offset_bottom - minf(h, room)
	if over:
		_scroll.set_deferred("scroll_vertical", int(h))   # the newest (the question) at the bottom stays in sight


## How far above the map's bottom edge the avoided panel reaches (0 = it is not shown, or not under the stack's
## width `sw`, centred). Read from its offsets (anchored bottom left), so it holds before the next layout pass.
func _avoid_top(sw: float) -> float:
	if avoid == null or not is_instance_valid(avoid) or not avoid.is_visible_in_tree() or avoid.modulate.a < 0.05 \
			or get_child_count() <= 1 or _host == null:
		return 0.0
	var left := (_host.size.x - sw) * 0.5
	if avoid.offset_right <= left or avoid.offset_left >= left + sw:
		return 0.0
	return maxf(0.0, -avoid.offset_top)


func rebuild() -> void:
	for c in get_children():
		if c != _timer:
			remove_child(c)
			c.queue_free()
	var f: PlayFlow = Play.flow
	visible = Play.is_running()
	if _scroll != null:
		_scroll.visible = visible
	if f == null or not visible:
		return
	var recent := f.recent_log()
	for i in recent.size():
		add_child(_pill(recent[i], i))
	# the newest MAX_CARDS cards (closing one brings the one before back), then the open questions
	var first := maxi(0, f.cards.size() - MAX_CARDS)
	for i in range(first, f.cards.size()):
		add_child(_card(f.cards[i]))
	for q: Dictionary in f.confirms:
		add_child(_confirm(q))
	if not recent.is_empty() and _timer.is_inside_tree():
		var oldest := int(recent[0]["ms"])
		var left := PlayFlow.LOG_SECONDS - float(Time.get_ticks_msec() - oldest) / 1000.0
		_timer.start(maxf(0.2, left + 0.05))
	_queue_place()

# ---------------------------------------------------------------- parts

## One line of what happened (a pill like a toast).
func _pill(l: Dictionary, i: int) -> Control:
	var full := str(l["text"])
	var text := UI.label(full if full.length() <= 90 else full.left(88) + "…", "Small")
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # names of the scene (user data)
	text.tooltip_text = full
	text.mouse_filter = Control.MOUSE_FILTER_PASS
	text.clip_text = true
	text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var row := UI.hbox([UI.icon_rect(str(l.get("icon", "zap")), 14, AppTheme.ACCENT), text], 6)
	var p := UI.panel(UI.margin(row, 0, 10, 3), "Toast")
	p.name = "Log_%d" % i
	p.set_meta("pill", true)
	p.set_meta("label", text)
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	return p


## The frame of a card / question: the design's frame in the accent colour (like the spawn bar of the play view).
func _frame(content: Control, accent: bool) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.97), 10.0,
		AppTheme.ACCENT if accent else AppTheme.BORDER, 1.0, 12.0, 10.0))
	p.mouse_filter = Control.MOUSE_FILTER_PASS   # its clicks stay on it; the wheel reaches the frame when the stack scrolls
	p.add_child(content)
	p.custom_minimum_size.x = _width()
	return p


func _icon_disc(icon: String) -> Control:
	var r := UI.icon_rect(icon, 18, AppTheme.ACCENT)
	r.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return r


func _head(icon: String, title: String, sub: String, close: Callable = Callable()) -> HBoxContainer:
	var t := UI.label(title)
	t.name = "Title"
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := UI.vbox([t], 2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not sub.is_empty():
		var s := UI.muted(sub, true)
		s.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		col.add_child(s)
	var row := UI.hbox([_icon_disc(icon), col], 10)
	if close.is_valid():
		var x := UI.icon_button("x", I18n.t("Close"), close, 14)
		x.name = "CloseCard"
		x.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(x)
	return row


func _buttons(list: Array) -> HFlowContainer:
	var f := UI.flow(list, 8)
	f.alignment = FlowContainer.ALIGNMENT_END
	return f


## A question of a trigger "With confirmation".
func _confirm(q: Dictionary) -> Control:
	var id := str(q["trigger_id"])
	var never := UI.button(I18n.t("Never in this scene"), "", func() -> void: Play.flow.answer(id, "never"), "Flat",
		I18n.t("This trigger stays off in this scene (Reset scene allows it again)"))
	never.name = "Never"
	var later := UI.button(I18n.t("Later"), "", func() -> void: Play.flow.answer(id, "later"), "",
		I18n.t("Not now – it asks again the next time"))
	later.name = "Later"
	var fire := UI.button(I18n.t("Trigger##verb"), "zap", func() -> void: Play.flow.answer(id, "yes"), "Primary")
	fire.name = "Fire"
	var box := UI.vbox([_head(str(q.get("icon", "zap")), str(q["title"]), str(q.get("detail", ""))), _buttons([never, later, fire])], 10)
	var p := _frame(box, true)
	p.name = "Confirm_" + id
	return p


## A card for the GM: read-aloud text, trap, GM note.
func _card(c: Dictionary) -> Control:
	var id := str(c["id"])
	var kind := str(c["kind"])
	var close := func() -> void: Play.flow.dismiss_card(id)
	var box := UI.vbox([], 8)
	match kind:
		"read_aloud":
			box.add_child(_head("scroll", str(c["title"]), I18n.t("Read-aloud text"), close))
			box.add_child(_text(str(c["text"])))
			var tv := UI.button(I18n.t("Show on the TV"), "tv", func() -> void: Play.flow.show_card_on_tv(id), "",
				I18n.t("Show the text to the players on the player display"))
			tv.name = "ShowOnTv"
			tv.disabled = str(c["text"]).strip_edges().is_empty()   # nothing to show (never the trigger's name alone)
			box.add_child(_buttons([tv]))
		"trap":
			var who := str((c.get("token", {}) as Dictionary).get("name", ""))
			box.add_child(_head("triangle-alert", I18n.t("Trap “%s”") % str(c["title"]),
				I18n.t("Triggered by %s") % who if not who.is_empty() else "", close))
			var lines := UI.muted(str(c["text"]), true)
			lines.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			box.add_child(lines)
			var saves := UI.button(I18n.t("Roll saving throws"), "shield", func() -> void: Play.flow.roll_trap_saves(id), "Primary",
				I18n.t("The figure that walked in saves (else the selected tokens); the result offers “Apply damage”"))
			saves.name = "RollSaves"
			var dmg := UI.button(I18n.t("Roll damage"), "dices", func() -> void: Play.flow.roll_trap_damage(id), "",
				I18n.t("Roll the trap's damage in the dice tray"))
			dmg.name = "RollDamage"
			dmg.disabled = PlayFlow._dice(str((c.get("fx", {}) as Dictionary).get("damage", ""))).is_empty()
			box.add_child(_buttons([dmg, saves]))
		_:
			box.add_child(_head("notebook-pen", str(c["title"]), I18n.t("Note for the GM"), close))
			box.add_child(_text(str(c["text"])))
	var p := _frame(box, kind == "trap")
	p.name = "Card_" + id
	return p


## Markdown text of a card (scrolls when it is long).
func _text(md: String) -> Control:
	var r := PlayPanel.rich(md if not md.strip_edges().is_empty() else "*" + I18n.t("No text yet.") + "*", "play")
	r.name = "Text"
	var sc := ScrollContainer.new()
	sc.name = "CardText"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.add_child(r)
	sc.custom_minimum_size.y = UI.s(48)
	r.resized.connect(_fit_text.bind(sc, r))
	_fit_text.call_deferred(sc, r)
	return sc


## The text area is as tall as its text, at most MAX_TEXT_H (then it scrolls).
func _fit_text(sc: ScrollContainer, r: RichTextLabel) -> void:
	if not is_instance_valid(sc) or not is_instance_valid(r) or r.size.x <= 1.0:
		return
	sc.custom_minimum_size.y = clampf(r.get_content_height() + 4.0, UI.s(24), UI.s(MAX_TEXT_H))
