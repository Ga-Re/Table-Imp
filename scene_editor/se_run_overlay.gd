class_name SeRunOverlay
extends Control
## What the test run (SeDryRun, package P6) shows ON the canvas of the scene editor (approved previews SeAblauf /
## SceneC / Play):
##   * bottom centre, above the quick bar: the banner "Test run: triggers are tested without players – nothing is
##     saved [End]" (node RunBanner, button EndTestRun)
##   * above it: the confirm bar of a "With confirmation" trigger, as in play — "<who> enters “<area>” – trigger
##     “<name>”?" + a detail line + "Never in this scene" · "Later" · "Trigger" (node RunAsk: AskTitle, AskDetail,
##     AskNever, AskLater, AskYes); further questions wait in line
##   * top centre: cards of read-aloud texts, handouts, traps and GM notes (node RunCards, RunCard_<n>: CardTitle,
##     CardText, CardAction_<i>, CardClose); the newest on top, at most MAX_CARDS
## A full-rect control that lets the mouse through everywhere except on its panels.

const MAX_CARDS := 3
const CARD_W := 360.0

var run: SeDryRun
var _cards: VBoxContainer
var _bottom: VBoxContainer
var _ask: PanelContainer
var _ask_title: Label
var _ask_detail: Label
var _ask_queue: Array = []        # [{title, detail, yes, later, never}]
var _ask_cur: Dictionary = {}
var _n := 0
var _banner: PanelContainer
var _banner_lbl: Label


func setup(p_run: SeDryRun) -> SeRunOverlay:
	run = p_run
	name = "RunOverlay"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cards = UI.vbox([], 8)
	_cards.name = "RunCards"
	_cards.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cards.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_cards.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_cards.offset_top = UI.s(14)
	_cards.custom_minimum_size.x = UI.s(CARD_W)
	add_child(_cards)
	_bottom = UI.vbox([], 8)
	_bottom.name = "RunBottom"
	_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bottom.alignment = BoxContainer.ALIGNMENT_END
	_bottom.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_bottom.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_bottom)
	_build_ask()
	_bottom.add_child(_build_banner())
	resized.connect(_layout)
	if run.ed.quick_bar() != null:
		run.ed.quick_bar().bottom_reserve_changed.connect(_layout, CONNECT_DEFERRED)
	_layout.call_deferred()
	return self


func _notification(what: int) -> void:
	if what == NOTIFICATION_PARENTED and get_parent() is Control:
		(get_parent() as Control).resized.connect(_layout)


## Above the quick bar (its strip: LibActionBanner.RESERVE_META on the host).
func _layout() -> void:
	_fit_banner()
	var host := get_parent() as Control
	var reserve := Store.f(host.get_meta(LibActionBanner.RESERVE_META, 0.0)) if host != null else 0.0
	_bottom.offset_bottom = -UI.s(14) - reserve
	_bottom.offset_top = _bottom.offset_bottom - _bottom.get_combined_minimum_size().y
	var half := _bottom.get_combined_minimum_size().x * 0.5
	_bottom.offset_left = -half
	_bottom.offset_right = half
	var cw := _cards.get_combined_minimum_size().x * 0.5
	_cards.offset_left = -cw
	_cards.offset_right = cw


## The banner text wraps when the canvas is narrower than its line (small window: rail + panel leave ~540 px), so
## "End" always stays on the canvas.
func _fit_banner() -> void:
	var host := get_parent() as Control
	if host == null or _banner == null or _banner_lbl == null or host.size.x <= 0.0:
		return
	var font := _banner_lbl.get_theme_font("font")
	var natural: float = UI.s(420)
	if font != null:
		natural = font.get_string_size(_banner_lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			_banner_lbl.get_theme_font_size("font_size")).x + 2.0
	var other := _banner.get_combined_minimum_size().x - _banner_lbl.get_combined_minimum_size().x
	var want := minf(natural, host.size.x - UI.s(28) - other)
	_banner_lbl.custom_minimum_size.x = maxf(UI.s(140), want)
	if _ask != null and _ask_title != null:
		var rest := _ask.get_combined_minimum_size().x - _ask_title.get_combined_minimum_size().x
		_ask_title.custom_minimum_size.x = clampf(host.size.x - UI.s(28) - rest, UI.s(200), UI.s(380))


func _build_banner() -> PanelContainer:
	var ic := UI.icon_rect("circle-play", 16, SeTool.COL_TRIGGER)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := UI.label(I18n.t("Test run: triggers are tested without players – nothing is saved"), "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(420)
	_banner_lbl = l
	var end := UI.button(I18n.t("End##testrun"), "", func() -> void: run.ed.stop_test_run(), "", I18n.t("Ends the test run – everything is as before"))
	end.name = "EndTestRun"
	end.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var p := UI.panel(UI.margin(UI.hbox([ic, l, end], 10), 0, 12, 6), "Overlay")
	p.name = "RunBanner"
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_banner = p
	return p


func _build_ask() -> void:
	_ask_title = UI.label("", "")
	_ask_title.name = "AskTitle"
	_ask_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_ask_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ask_title.custom_minimum_size.x = UI.s(380)
	_ask_detail = UI.label("", "Small")
	_ask_detail.name = "AskDetail"
	_ask_detail.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_ask_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ask_detail.add_theme_color_override("font_color", AppTheme.MUTED)
	var never := UI.button(I18n.t("Never in this scene"), "", func() -> void: _answer("never"), "Flat")
	never.name = "AskNever"
	var later := UI.button(I18n.t("Later##ask"), "", func() -> void: _answer("later"), "Flat")
	later.name = "AskLater"
	var yes := UI.primary(I18n.t("Trigger##verb"), "zap", func() -> void: _answer("yes"))
	yes.name = "AskYes"
	var btns := UI.hbox([UI.spacer(), never, later, yes], 6)
	var ic := UI.icon_rect("zap", 18, SeTool.COL_TRIGGER)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var col := UI.vbox([_ask_title, _ask_detail, btns], 6)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ask = UI.panel(UI.margin(UI.hbox([ic, col], 10), 0, 14, 10), "Overlay")
	_ask.name = "RunAsk"
	_ask.mouse_filter = Control.MOUSE_FILTER_STOP
	_ask.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_ask.visible = false
	_bottom.add_child(_ask)

# ================================================================ confirm question

## A "With confirmation" trigger asks (as in play). The answers call yes / later / never.
func ask(t: Dictionary, token: Dictionary, names: Dictionary, yes: Callable, later: Callable, never: Callable) -> void:
	var who := str(token.get("name", ""))
	var area := ""
	for c: Variant in t.get("when", []):
		if c is Dictionary and str((c as Dictionary).get("type", "")) == "enter_area":
			area = str((names.get("areas", {}) as Dictionary).get(str((c as Dictionary).get("area_id", "")), ""))
			if not area.is_empty():
				break
	var tname := str(t.get("name", ""))
	var title := I18n.tf("“%s” – trigger it?", [tname])
	if not who.is_empty() and not area.is_empty():
		title = I18n.tf("%s enters “%s” – trigger “%s”?", [who, area, tname])
	var detail := ""
	var fx_list: Array = (t.get("then", []) as Array).filter(func(f: Variant) -> bool: return f is Dictionary)
	if not fx_list.is_empty():
		var d := SceneFlow.describe_effect(fx_list[0], names)
		detail = str(d.get("label", ""))
		if not str(d.get("sub", "")).is_empty():
			detail += " · " + str(d["sub"])
		if fx_list.size() > 1:
			detail += I18n.tf(" + %d more", [fx_list.size() - 1])
	_ask_queue.append({"title": title, "detail": detail, "yes": yes, "later": later, "never": never})
	if _ask_cur.is_empty():
		_next_ask()


## The question shown now ({} = none; tests).
func current_question() -> Dictionary:
	return {"title": _ask_title.text, "detail": _ask_detail.text, "waiting": _ask_queue.size()} if not _ask_cur.is_empty() else {}


func _next_ask() -> void:
	_ask_cur = _ask_queue.pop_front() if not _ask_queue.is_empty() else {}
	_ask.visible = not _ask_cur.is_empty()
	if not _ask_cur.is_empty():
		_ask_title.text = str(_ask_cur["title"])
		_ask_detail.text = str(_ask_cur["detail"])
		_ask_detail.visible = not _ask_detail.text.is_empty()
	_layout.call_deferred()


func _answer(choice: String) -> void:
	var cur := _ask_cur
	if cur.is_empty():
		return
	_next_ask()
	var cb: Callable = cur.get(choice, Callable())
	if cb.is_valid():
		cb.call()


## Answer the shown question (tests): "yes" | "later" | "never".
func press_answer(choice: String) -> void:
	_answer(choice)

# ================================================================ cards

## A card at the top of the canvas. actions: [[label, icon, fn() -> String]] — the returned text is shown in the card.
func card(icon: String, title: String, text: String, sub: String = "", actions: Array = []) -> PanelContainer:
	_n += 1
	var ic := UI.icon_rect(icon, 16, SeFlowCard.fx_color(_kind_of(icon)))
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var tl := UI.label(title, "")
	tl.name = "CardTitle"
	tl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tl.clip_text = true
	tl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	tl.tooltip_text = title
	var close := UI.icon_button("x", I18n.t("Close"), Callable(), 14)
	close.name = "CardClose"
	var col := UI.vbox([UI.hbox([ic, tl, close], 8)], 6)
	if not sub.is_empty():
		var sl := UI.label(sub, "Small")
		sl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		sl.add_theme_color_override("font_color", AppTheme.MUTED)
		sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		col.add_child(sl)
	var body := UI.label(text, "")
	body.name = "CardText"
	body.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size.x = UI.s(CARD_W - 40.0)
	body.max_lines_visible = 12
	col.add_child(body)
	if not actions.is_empty():
		var res := UI.label("", "")
		res.name = "CardResult"
		res.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		res.visible = false
		var row := UI.hbox([], 6)
		var i := 0
		for a: Array in actions:
			var fn: Callable = a[2]
			var b := UI.button(str(a[0]), str(a[1]), func() -> void:
				var out: Variant = fn.call()
				if out is String and not (out as String).is_empty():
					res.text = out
					res.visible = true, "Flat")
			b.name = "CardAction_%d" % i
			row.add_child(b)
			i += 1
		col.add_child(row)
		col.add_child(res)
	var p := UI.panel(UI.margin(col, 0, 14, 10), "Overlay")
	p.name = "RunCard_%d" % _n
	close.pressed.connect(func() -> void:
		p.queue_free()
		_layout.call_deferred())
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.custom_minimum_size.x = UI.s(CARD_W)
	_cards.add_child(p)
	_cards.move_child(p, 0)
	while _cards.get_child_count() > MAX_CARDS:
		var old := _cards.get_child(_cards.get_child_count() - 1)
		_cards.remove_child(old)
		old.queue_free()
	_layout.call_deferred()
	return p


## The cards shown now (newest first; tests).
func cards() -> Array[PanelContainer]:
	var out: Array[PanelContainer] = []
	for c in _cards.get_children():
		if c is PanelContainer and not c.is_queued_for_deletion():
			out.append(c)
	return out


func _kind_of(icon: String) -> String:
	for k: String in SceneFlow.THEN_ICONS:
		if str(SceneFlow.THEN_ICONS[k]) == icon:
			return k
	return ""
