class_name DesignCard
extends PanelContainer
## A card whose title sits on a plate on the upper edge (design part "plate"). Built by CampaignUi.card() when the design
## is fully ornamented; everything else uses the plain card.

var plate: PanelContainer
var title_label: Label


class Head extends Container:
	var plate: Control
	var actions: Control
	var label: Label
	var full := 0.0                      # width the plate needs for the whole title
	var rise := 0.0                      # device px from the head's top up to the plate's top

	func _get_minimum_size() -> Vector2:
		var a := actions.get_combined_minimum_size() if actions != null else Vector2.ZERO
		return Vector2(maxf(a.x, 120.0 * UI.scale), a.y + (4.0 * UI.scale if a.y > 0.0 else 0.0))

	func _notification(what: int) -> void:
		if what != NOTIFICATION_SORT_CHILDREN:
			return
		var want := plate.get_combined_minimum_size()
		if label != null and label.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING:
			want.x = full
		elif label != null:
			full = want.x
			if want.x > size.x - 20.0 * UI.scale and size.x > 60.0:
				label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS      # a long title in a narrow card
				label.tooltip_text = label.text
		var w := minf(want.x, size.x - 20.0 * UI.scale)
		fit_child_in_rect(plate, Rect2(roundf((size.x - w) * 0.5), -rise, w, want.y))
		if actions != null:
			var a := actions.get_combined_minimum_size()
			fit_child_in_rect(actions, Rect2(size.x - a.x, 4.0 * UI.scale, a.x, a.y))


static func create(title: String, body: Control, actions: Array, icon_name: String) -> DesignCard:
	var c := DesignCard.new()
	c.theme_type_variation = "Card"
	var sb := AppDesign.box("card")
	# the plate is centred on the frame's line
	var rise := UI.s(maxf(0.0, AppDesign.part_size("plate").y * 0.5 - Store.f((AppDesign.parts["card"] as Dictionary).get("line", 0.0))))
	# the plate needs room above the frame: the control keeps it free, the frame starts lower
	sb.set_expand_margin(SIDE_TOP, sb.get_expand_margin(SIDE_TOP) - rise)
	sb.set_content_margin(SIDE_TOP, sb.get_content_margin(SIDE_TOP) + rise + UI.s(4))
	c.add_theme_stylebox_override("panel", sb)
	var plate := PanelContainer.new()
	plate.add_theme_stylebox_override("panel", AppDesign.box("plate"))
	plate.custom_minimum_size.y = UI.s(AppDesign.part_size("plate").y)
	var l := UI.h3(title)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.uppercase = AppDesign.upper()
	l.add_theme_color_override("font_color", AppDesign.color("title"))
	var font := AppDesign.heading_font(l.get_theme_default_font())
	if font != null:
		l.add_theme_font_override("font", font)
	c.title_label = l
	if icon_name.is_empty():
		plate.add_child(l)
	else:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := UI.hbox([UI.icon_rect(icon_name, 15, AppTheme.ACCENT), l], 7)
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		plate.add_child(row)
	c.plate = plate
	var head := Head.new()
	head.plate = plate
	head.label = l
	head.rise = sb.get_content_margin(SIDE_TOP)
	head.add_child(plate)
	var row2: HBoxContainer = null
	for a in actions:
		if a != null:
			if row2 == null:
				row2 = UI.hbox([], 8)
				head.actions = row2
				head.add_child(row2)
			(a as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row2.add_child(a)
	c.add_child(UI.vbox([head, body], 8))
	return c
