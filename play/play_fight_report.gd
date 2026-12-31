class_name PlayFightReport
extends VBoxContainer
## The evaluation of a fight (PlayFightRecord.summary()): length, highest hit, and for every figure the damage it dealt
## (bar) and took. At the end of a fight and from the session log.

const COLUMN := 62.0


static func open(owner: Node, sum: Dictionary) -> AcceptDialog:
	var r := PlayFightReport.new().setup(sum)
	r.custom_minimum_size.x = UI.s(460)
	for l: Label in r.find_children("*", "Label", true, false):      # a wrapped line without a width makes a very tall window
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
			l.custom_minimum_size.x = UI.s(420)
	return UI.dialog(owner, I18n.t("Evaluation of the fight"), r, Callable(), I18n.t("Close"), 500)


func setup(sum: Dictionary) -> PlayFightReport:
	name = "FightReport"
	add_theme_constant_override("separation", UI.s(6))
	var head := _text(PlayFightRecord.length_text(sum))
	head.name = "Length"
	add_child(head)
	var best: Dictionary = sum.get("best", {})
	if not best.is_empty():
		var hit := _text(PlayFightRecord.best_text(best))
		hit.name = "Best"
		hit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var star := UI.icon_rect("crown", 16, AppTheme.WARNING)
		star.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		add_child(UI.hbox([star, hit], 6))
	var rows: Array = sum.get("rows", [])
	if rows.is_empty():
		add_child(UI.muted(I18n.t("No hit points changed in this fight."), true))
		return self
	add_child(HSeparator.new())
	add_child(_line(UI.label(""), _head(I18n.t("Dealt##damage")), _head(I18n.t("Taken##damage"))))
	var most := 1
	for r: Dictionary in rows:
		most = maxi(most, Store.i(r.get("dealt", 0)))
	for r: Dictionary in rows:
		add_child(_figure(r, most))
	var note := UI.muted(I18n.t("Damage counts for the figure whose turn it was."), true)
	note.theme_type_variation = "Small"
	add_child(note)
	return self


func _figure(r: Dictionary, most: int) -> Control:
	var name := _text(str(r.get("name", "")))
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.tooltip_text = name.text
	name.mouse_filter = Control.MOUSE_FILTER_PASS
	var bar := Bar.new()
	bar.part = Store.i(r.get("dealt", 0)) / float(most)
	bar.color = AppTheme.SUCCESS if bool(r.get("pc", false)) else AppTheme.DANGER
	var who := UI.vbox([name, bar], 2)
	var more := PackedStringArray()
	if Store.i(r.get("downs", 0)) > 0:
		more.append(I18n.t("%d defeated") % Store.i(r["downs"]))
	if Store.i(r.get("healed", 0)) > 0:
		more.append(I18n.t("%d healed") % Store.i(r["healed"]))
	if not more.is_empty():
		var l := _text(" · ".join(more))
		l.theme_type_variation = "Small"
		who.add_child(l)
	var row := _line(who, _number(Store.i(r.get("dealt", 0)), AppTheme.TEXT), _number(Store.i(r.get("taken", 0)), AppTheme.MUTED))
	row.name = "Figure_" + str(r.get("id", ""))
	return row


static func _line(who: Control, dealt: Label, taken: Label) -> HBoxContainer:
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for l: Label in [dealt, taken]:
		l.custom_minimum_size.x = UI.s(COLUMN)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return UI.hbox([who, dealt, taken], 8)


static func _head(text: String) -> Label:
	return UI.label(text, "Small")


static func _number(n: int, col: Color) -> Label:
	var l := _text(str(n) if n > 0 else "–")
	l.add_theme_color_override("font_color", col if n > 0 else AppTheme.FAINT)
	return l


static func _text(text: String) -> Label:
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


## How much of the most.
class Bar:
	extends Control
	var part := 0.0
	var color := Color.WHITE

	func _init() -> void:
		custom_minimum_size.y = UI.s(4)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(AppTheme.BORDER, 0.5))
		if part > 0.0:
			draw_rect(Rect2(0, 0, maxf(UI.s(2), size.x * part), size.y), color)
