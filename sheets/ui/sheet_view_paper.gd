class_name SheetViewPaper
extends SheetView
## View kind "paper" (design 5.3): the whole sheet as one long page in the official order – the template's views.paper
## pages → rows → columns (column widths from the row's weights), each page on its own sheet with a page separator, at
## most UI.s(1100) wide and centred. The host scrolls this view. Columns wrap below each other when the pane is too
## narrow for them, so nothing overlaps.
##
## The pages stand on a neutral sheet surface of the active design (the widgets keep the design's own colours, so they
## stay readable in dark designs); the printable paper look is the HTML of "Print / PDF …" (SheetPrint).

## "Print / PDF …" on the view. The host connects it to its toolbar; without a listener the view prints by itself.
signal print_requested

const MAX_WIDTH := 1100.0
## Narrowest column before the columns of a row wrap.
const COLUMN_MIN := 280.0

## The page panels (tests).
var page_panels: Array[Control] = []
var print_btn: Button


func rebuild() -> void:
	clear_view()
	page_panels.clear()
	print_btn = null
	add_theme_constant_override("separation", UI.s(12))
	if session == null:
		return
	var t := template()
	if t == null:
		return
	var v := t.view("paper")
	var layout: Array = v.get("pages", []) if v.get("pages") is Array else []
	if layout.is_empty():
		layout = [{"rows": [{"cols": [Array(t.view_sections("tabs")) if not t.view_sections("tabs").is_empty() else (t.data.get("sections", {}) as Dictionary).keys()]}]}]
	else:
		# the paper is the whole sheet: sections the template shows only in its tabs view (conditions, rests, the Table Imp
		# part of the free template …) follow on the last page, so nothing of the sheet is missing here
		var extra := missing_sections(t)
		if not extra.is_empty():
			layout = layout.duplicate(true)
			var last: Dictionary = layout[layout.size() - 1] if layout[layout.size() - 1] is Dictionary else {}
			if not (last.get("rows") is Array):
				last["rows"] = []
			(last["rows"] as Array).append({"cols": [extra]})
			layout[layout.size() - 1] = last
	var sheet := UI.vbox([], 14)
	sheet.name = "Paper"
	print_btn = UI.button(I18n.t("Print / PDF …"), "file-text", _on_print, "Flat", I18n.t("Opens the sheet in the browser: print it or save it as PDF there"))
	print_btn.name = "PaperPrint"
	sheet.add_child(UI.hbox([UI.spacer(), print_btn], 8))
	for i in layout.size():
		if not (layout[i] is Dictionary):
			continue
		if i > 0:
			sheet.add_child(_separator(i + 1))
		var page := _page(layout[i])
		page.name = "Page%d" % (i + 1)
		page_panels.append(page)
		sheet.add_child(page)
	var cap := MaxWidth.new()
	cap.max_width = UI.s(MAX_WIDTH)
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cap.add_child(sheet)
	add_child(cap)


## Sections of the template's tab pages that its paper layout does not place, in tabs order (the header and the strip
## of the tabs view repeat the paper's identity and combat sections and are left out).
static func missing_sections(t: SheetTemplate) -> Array:
	var placed := t.view_sections("paper")
	var out: Array = []
	for tab: Variant in t.view("tabs").get("tabs", []) if t.view("tabs").get("tabs") is Array else []:
		if not (tab is Dictionary):
			continue
		for sid: Variant in (tab as Dictionary).get("sections", []) if (tab as Dictionary).get("sections") is Array else []:
			if sid is String and not (str(sid) in placed) and not (sid in out):
				out.append(str(sid))
	return out


func _page(pg: Dictionary) -> Control:
	var body := UI.vbox([], 12)
	for row: Variant in pg.get("rows", []) if pg.get("rows") is Array else []:
		if row is Dictionary:
			var r := _row(row)
			if r != null:
				body.add_child(r)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE, 6, AppTheme.BORDER, 1, 18, 18))
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_child(body)
	return p


func _row(row: Dictionary) -> Control:
	var cols: Array = row.get("cols", []) if row.get("cols") is Array else []
	if cols.is_empty():
		return null
	var weights: Array = row.get("weights", []) if row.get("weights") is Array else []
	if cols.size() == 1:
		return _column(cols[0], 1.0)
	var flow := UI.flow([], 12)
	flow.add_theme_constant_override("v_separation", UI.s(12))
	for i in cols.size():
		var w := Store.f(weights[i], 1.0) if i < weights.size() else 1.0
		var c := _column(cols[i], maxf(0.1, w))
		c.custom_minimum_size.x = UI.s(COLUMN_MIN)
		flow.add_child(c)
	return flow


func _column(refs: Variant, weight: float) -> Control:
	var col := UI.vbox([], 12)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_stretch_ratio = weight
	for sid: Variant in refs if refs is Array else []:
		var box := section_box(str(sid))
		if box != null:
			col.add_child(box)
	return col


func _separator(n: int) -> Control:
	var l := UI.label(I18n.t("Page %d") % n, "Small")
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	var row := UI.hbox([UI.expand(UI.sep(), true, false), l, UI.expand(UI.sep(), true, false)], 8)
	row.name = "PageBreak%d" % n
	return row


func _on_print() -> void:
	if not print_requested.get_connections().is_empty():
		print_requested.emit()
	elif session != null and not session.is_closed():
		session.flush()
		SheetPrint.open(session.id)


## A container that gives its child at most max_width (centred) and otherwise all the room.
class MaxWidth extends Container:
	var max_width := 1100.0

	func _get_minimum_size() -> Vector2:
		var m := Vector2.ZERO
		for c: Node in get_children():
			if c is Control and (c as Control).visible:
				m = m.max((c as Control).get_combined_minimum_size())
		return m

	func _notification(what: int) -> void:
		if what == NOTIFICATION_SORT_CHILDREN:
			for c: Node in get_children():
				if c is Control and (c as Control).visible:
					var ctl := c as Control
					var w := maxf(ctl.get_combined_minimum_size().x, minf(size.x, max_width))
					fit_child_in_rect(ctl, Rect2(Vector2(maxf(0.0, (size.x - w) * 0.5), 0.0), Vector2(w, size.y)))
