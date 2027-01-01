class_name GenCard
extends PanelContainer
## Shows a GenEngine result: title, one row per field (label · value / list · lock · re-roll) and the
## attribution line. Emits signals; the owner changes the result and calls show_result() again.
## compact = true: smaller paddings, no per-field buttons (quick popup).

signal reroll_field(key: String)
signal lock_changed(key: String, on: bool)

var compact := false
var result: Dictionary = {}
var marks := true                        # star, pin and bin of the history in the head
var deleted := Callable()                # after the bin was pressed
## Without a frame of its own, inside a card that is there already.
var bare := false:
	set(v):
		bare = v
		if v:
			add_theme_stylebox_override("panel", StyleBoxEmpty.new())
var _box: VBoxContainer


func _init() -> void:
	theme_type_variation = "Card"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box = UI.vbox([], 8)
	add_child(_box)


func show_result(r: Dictionary) -> void:
	result = r
	UI.clear(_box)
	if r.is_empty():
		return
	var kind_label := UI.label(GenEngine.kind_label(r).to_upper(), "Small")
	kind_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var title := UI.label(str(r.get("title", "")), "H3" if compact else "H2")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.custom_minimum_size.x = UI.s(120)
	var names := UI.vbox([kind_label, title], 2)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var grip := UI.icon_rect("grip-vertical", 16, AppTheme.FAINT)
	grip.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var head := UI.hbox([grip, names], 6)
	if marks:
		var m := GenMarks.new()
		m.deleted = deleted
		m.show_result(r)
		head.add_child(m)
	head.name = "Head"
	head.mouse_filter = Control.MOUSE_FILTER_STOP
	head.mouse_default_cursor_shape = Control.CURSOR_DRAG
	head.tooltip_text = I18n.t("Drag the result: an NPC onto the map, loot onto a character, anything into a text, the wiki or the log")
	names.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.set_drag_forwarding(func(_at: Vector2) -> Variant:
		DragCard.put(head, str(r.get("title", "")), GenEngine.kind_icon(r))
		return DragData.result(r), Callable(), Callable())
	_box.add_child(head)
	var warn := str(r.get("warning", ""))
	if not warn.is_empty():
		var w := UI.label(warn, "Small")
		w.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		w.custom_minimum_size.x = UI.s(120)
		w.modulate = Color(AppTheme.WARNING, 1.0)
		_box.add_child(w)
	_box.add_child(UI.sep())
	var buttons := not compact and not str(r.get("kind", "")) in ["table", "names", "encounter"]
	for f: Dictionary in r.get("fields", []):
		_box.add_child(_row(f, buttons))
	var attr := str(r.get("attribution", ""))
	if not attr.is_empty() and not compact:
		var a := UI.label(attr, "Small")
		a.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		a.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		a.custom_minimum_size.x = UI.s(120)
		_box.add_child(UI.sep())
		_box.add_child(a)


func _row(f: Dictionary, buttons: bool) -> Control:
	var key := str(f.get("key", ""))
	var said := UI.label(I18n.t(str(f.get("label", key))), "Muted")
	said.custom_minimum_size.x = UI.s(96 if compact else 150)
	said.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	said.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var lab: Control = said
	var val := UI.vbox([], 2)
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var text := str(f.get("text", ""))
	if not text.is_empty():
		val.add_child(_value_label(text))
	# loot: an item that is an entry of the Compendium or the wiki is a link (hover = card, click = its window)
	var items: Array = f.get("items", [])
	var lrows: Array = (f.get("data", {}) as Dictionary).get("rows", []) if f.get("data") is Dictionary and str(result.get("kind", "")) == "treasure" else []
	for i in items.size():
		var linked := LootTables.link_line(str(items[i]), lrows[i]) if lrows.size() == items.size() and lrows[i] is Dictionary else str(items[i])
		var line: Control = _link_label("• " + linked) if linked != str(items[i]) else _value_label("• " + str(items[i]))
		if lrows.size() == items.size() and lrows[i] is Dictionary:      # one thing out of the loot
			line.mouse_filter = Control.MOUSE_FILTER_STOP
			line.mouse_default_cursor_shape = Control.CURSOR_DRAG
			line.set_drag_forwarding(func(_at: Vector2) -> Variant:
				DragCard.put(line, str(lrows[i].get("name", items[i])), "package")
				return DragData.goods([lrows[i]], str(lrows[i].get("name", items[i]))), Callable(), Callable())
		val.add_child(line)
	if bool(f.get("gm", false)):             # never goes to the players
		var gm := UI.icon_rect("eye-off", 14, AppTheme.FAINT)
		gm.tooltip_text = I18n.t("Only for you: players never see this line")
		gm.mouse_filter = Control.MOUSE_FILTER_STOP
		gm.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		lab = UI.hbox([lab, gm], 4)
		(lab.get_child(0) as Control).custom_minimum_size.x = UI.s((96 if compact else 150) - 18)
	var row := UI.hbox([lab, val], 10)
	if not buttons or bool(f.get("derived", false)):
		if bool(f.get("derived", false)) and buttons:
			var pad := Control.new()
			pad.custom_minimum_size.x = UI.s(66)
			row.add_child(pad)
			row.move_child(pad, 0)
		return row
	var locked := bool(f.get("locked", false))
	var lock_btn := UI.icon_button("lock" if locked else "lock-open", I18n.t("Unlock") if locked else I18n.t("Keep this value when re-rolling"), func() -> void:
		lock_changed.emit(key, not locked), 16)
	lock_btn.modulate = AppTheme.ACCENT if locked else Color(1, 1, 1, 0.55)
	var kind := str(result.get("kind", ""))
	var tip := I18n.t("Re-roll only this")
	if not GenEngine.dependants(kind, key, result).is_empty():
		tip = I18n.t("Re-roll this and the fields that depend on it")
	var blocker := GenEngine.reroll_blocker(result, key)
	if not blocker.is_empty():
		var bf := GenEngine.get_field(result, blocker)
		tip = I18n.t("Unlock “%s” first: it depends on this field.") % I18n.t(str(bf.get("label", blocker)))
	var can := not locked and blocker.is_empty()
	var re := UI.icon_button("dices", tip, func() -> void: reroll_field.emit(key), 16)
	re.disabled = not can
	re.modulate = Color(1, 1, 1, 0.3) if not can else Color(1, 1, 1, 0.75)
	for b: Button in [lock_btn, re]:
		b.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	row.add_child(lock_btn)
	row.add_child(re)
	row.move_child(lock_btn, 0)              # both stand in front of the line, so that the text has the whole width
	row.move_child(re, 1)
	return row


func _value_label(t: String) -> Label:
	var l := UI.label(t)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.custom_minimum_size.x = UI.s(80)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## A line of Markdown whose links are links of the app (AppLinks: hover card, click opens the window).
func _link_label(md: String) -> RichTextLabel:
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rt.custom_minimum_size.x = UI.s(80)
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.text = Markdown.inline(md)
	AppLinks.wire(rt, self)
	return rt
