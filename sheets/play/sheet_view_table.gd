class_name SheetViewTable
extends SheetView
## Table view (design 5.3, the default of "sheet_view_play"): the template's views.table.columns side by side (three in
## the built-in templates) without any scrolling. Widgets are built for place "play", so they use their compact variants
## (HP bar with the damage / heal field and temporary HP, condition toggles, rest buttons, action roll buttons, slot pips).
##
## Fitting (per column, after every layout change): when a column is taller than the space the view has, its fonts shrink to
## 85 % (a theme on the column that scales every font size of the app theme); when that is not enough, sections are folded
## from the bottom (the first one always stays) behind a "+N" button that opens them in a popover. A folded section is only
## hidden (never reparented while folded), so keyboard focus and widget state survive a refresh; the popover borrows the
## sections while it is open and gives them back when it closes.
##
## Host hooks (5.1): every hook of HOOK_WIDGETS must be resolvable through hook(). A template whose table lacks one of
## them (the built-in tables have no death saves) gets the widget added to the column of the HP widget.

const SHRINK := 0.85
## Host hook -> template node of the widget that provides it (added when the template's view lacks it).
const HOOK_WIDGETS := {
	"_hp_spins": {"w": "hp", "compact": true},
	"_death_box": {"w": "death_saves"},
	"_exh_spin": {"w": "conditions"},
	"_save_hint": {"w": "ability_block", "saves": true, "layout": "row"},
}
## Fit passes after one trigger (the layout of wrapped text settles one frame after a change).
const MAX_PASSES := 3

## Shrunk themes by base theme (instance id) – one per app theme.
static var _themes: Dictionary = {}

var _clip: Control
var _row: HBoxContainer
var _columns: Array[VBoxContainer] = []
var _slots: Array = []                  # per column: Array of slot containers (one section each, in template order)
var _more: Array[Button] = []           # per column: the "+N" button
var _shrunk: Array[bool] = []
var _popup: PopupPanel
var _popup_box: VBoxContainer
var _popup_col := -1
var _fit_queued := false
var _passes := 0


func _init() -> void:
	kind = "table"


## Builds the columns from views.table.columns (falls back to the paper sections in three columns).
func rebuild() -> void:
	clear_view()
	_columns.clear()
	_slots.clear()
	_more.clear()
	_shrunk.clear()
	_popup = null
	_popup_box = null
	_popup_col = -1
	if session == null:
		return
	var t := template()
	if t == null:
		return
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_clip = Control.new()
	_clip.name = "TableClip"
	_clip.clip_contents = true
	_clip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_clip.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_clip)
	_row = UI.hbox([], 12)
	_row.name = "Columns"
	_clip.add_child(_row)
	_row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var refs := column_refs(t)
	for i in refs.size():
		var col := UI.vbox([], 8)
		col.name = "Column%d" % i
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.size_flags_stretch_ratio = 1.0
		_row.add_child(col)
		_columns.append(col)
		_slots.append([])
		_shrunk.append(false)
		for sid: String in refs[i]:
			var box := section_box(sid)
			if box != null:
				_add_slot(i, box)
		var more := UI.button("", "", _open_more.bind(i), "Flat")
		more.name = "More"
		more.visible = false
		col.add_child(more)
		_more.append(more)
	_add_missing_hooks()
	_clip.resized.connect(queue_fit)
	queue_fit()


## Refreshes the widgets, then fits the columns again (content heights may have changed).
func refresh(keys: Array = []) -> void:
	super.refresh(keys)
	queue_fit()


## The section refs per column: views.table.columns, else the paper sections split into three columns.
static func column_refs(t: SheetTemplate) -> Array:
	var out: Array = []
	var cols: Variant = t.view("table").get("columns")
	if cols is Array:
		for c: Variant in cols:
			if c is Array:
				var refs := PackedStringArray()
				for r: Variant in c:
					refs.append(str(r))
				out.append(refs)
	if out.is_empty():
		var all := t.view_sections("paper")
		var per := ceili(all.size() / 3.0)
		for i in 3:
			out.append(all.slice(i * per, mini(all.size(), (i + 1) * per)))
	return out


## Template nodes of the hook widgets this view still lacks (shared with the sidebar view).
static func missing_hook_widgets(view: SheetView) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for h: String in HOOK_WIDGETS:
		if view.hook(h) == null:
			out.append((HOOK_WIDGETS[h] as Dictionary).duplicate())
	return out

# ================================================================ test / host helpers

## The columns (left to right).
func columns() -> Array[VBoxContainer]:
	return _columns


## The "+N" button of a column (null for an unknown column).
func more_button(i: int) -> Button:
	return _more[i] if i >= 0 and i < _more.size() else null


## Sections folded behind the "+N" button of a column.
func folded_count(i: int) -> int:
	if i < 0 or i >= _slots.size():
		return 0
	var n := 0
	for s: Control in _slots[i]:
		if _folded(s) and _section_shown(s):
			n += 1
	return n


## Are the fonts of a column shrunk?
func is_shrunk(i: int) -> bool:
	return i >= 0 and i < _shrunk.size() and _shrunk[i]


## The space the columns have (height of the clip area).
func available_height() -> float:
	return _clip.size.y if _clip != null and is_instance_valid(_clip) else 0.0


## Fits every column now (tests; normally deferred after layout changes).
func fit_now() -> void:
	_fit_queued = false
	_fit()


## The popover of the folded sections (null until first opened).
func more_popup() -> PopupPanel:
	return _popup

# ================================================================ fitting

## Fit after the current frame's layout (coalesced).
func queue_fit() -> void:
	if _fit_queued:
		return
	_fit_queued = true
	_passes = 0
	_fit_deferred.call_deferred()


func _fit_deferred() -> void:
	if not _fit_queued:
		return
	_fit_queued = false
	_fit()


func _fit() -> void:
	if _clip == null or not is_instance_valid(_clip) or not is_inside_tree():
		return
	if _popup != null and is_instance_valid(_popup) and _popup.visible:
		return            # nothing moves while the popover is open; it re-fits when it closes
	var avail := _clip.size.y
	if avail < UI.s(8):
		return
	var changed := false
	for i in _columns.size():
		if _fit_column(i, avail):
			changed = true
	# wrapped text gets its final height only after the containers sorted: check again once the layout settled
	if changed and _passes < MAX_PASSES:
		_passes += 1
		_fit.call_deferred()


## Fits one column into `avail` pixels. -> true when its state (shrink / folded sections) changed.
func _fit_column(i: int, avail: float) -> bool:
	var col := _columns[i]
	if not is_instance_valid(col):
		return false
	var slots: Array = _slots[i]
	var more := _more[i]
	var before := _state_of(i)
	for s: Control in slots:
		_set_folded(s, false)
	more.visible = false
	_set_shrunk(i, false)
	if _height(col) <= avail:
		return before != _state_of(i)
	_set_shrunk(i, true)
	if _height(col) <= avail:
		return before != _state_of(i)
	more.visible = true
	var folded: Array[String] = []
	for j in range(slots.size() - 1, 0, -1):     # the first section always stays
		if _height(col) <= avail:
			break
		var s: Control = slots[j]
		if not _section_shown(s):
			continue
		_set_folded(s, true)
		folded.push_front(_title_of(s))
		more.text = "+%d" % folded.size()
	more.visible = not folded.is_empty()
	more.tooltip_text = I18n.t("More sections: %s") % ", ".join(folded)
	return before != _state_of(i)


func _height(c: Control) -> float:
	return c.get_combined_minimum_size().y


func _state_of(i: int) -> String:
	var parts := PackedStringArray(["1" if _shrunk[i] else "0"])
	for s: Control in _slots[i]:
		parts.append("f" if _folded(s) else "-")
	return "".join(parts)


func _set_shrunk(i: int, on: bool) -> void:
	_shrunk[i] = on
	var th: Theme = _shrink_theme() if on else null
	if _columns[i].theme != th:
		_columns[i].theme = th


## A theme that scales every font size of the effective app theme to 85 % (other items fall through to the app theme).
func _shrink_theme() -> Theme:
	var base := _base_theme()
	var key := base.get_instance_id() if base != null else 0
	var cached: Variant = _themes.get(key)
	if cached is Theme:
		return cached
	var t := Theme.new()
	t.default_font_size = maxi(6, roundi(get_theme_default_font_size() * SHRINK))
	if base != null:
		for ty: StringName in base.get_font_size_type_list():
			for n: StringName in base.get_font_size_list(ty):
				t.set_font_size(n, ty, maxi(6, roundi(base.get_font_size(n, ty) * SHRINK)))
	_themes[key] = t
	return t


func _base_theme() -> Theme:
	var n: Node = self
	while n != null:
		if n is Control and (n as Control).theme != null:
			return (n as Control).theme
		if n is Window and (n as Window).theme != null:
			return (n as Window).theme
		n = n.get_parent()
	return ThemeDB.get_project_theme()

# ================================================================ slots

## Adds a section (or a bare widget) to column i, in a slot of its own (the slot folds, the section keeps its show_if).
func _add_slot(i: int, ctl: Control, at: int = -1) -> void:
	var slot := VBoxContainer.new()
	slot.name = "Slot_" + str(ctl.get_meta("sheet_section", ctl.name))
	slot.add_theme_constant_override("separation", 0)
	slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slot.add_child(ctl)
	slot.set_meta("section", ctl)
	var col := _columns[i]
	var slots: Array = _slots[i]
	if at < 0 or at >= slots.size():
		slots.append(slot)
		col.add_child(slot)
		if i < _more.size() and is_instance_valid(_more[i]):
			col.move_child(slot, _more[i].get_index())     # the "+N" button stays last
	else:
		var next: Control = slots[at]
		slots.insert(at, slot)
		col.add_child(slot)
		col.move_child(slot, next.get_index())


## Adds the widgets of the host hooks the template's table lacks: after the HP widget's slot (death saves belong next to
## the hit points), else at the end of the first column.
func _add_missing_hooks() -> void:
	for node: Dictionary in missing_hook_widgets(self):
		var wd := make_widget(node)
		wd.set_meta("sheet_section", "hook_" + str(node["w"]))
		var pos := _slot_of_hook("_hp_spins")
		if pos.x < 0:
			_add_slot(0, wd)
		else:
			_add_slot(pos.x, wd, pos.y + 1)


## Column and slot index of the slot holding the widget of a hook ((-1, -1) when none).
func _slot_of_hook(h: String) -> Vector2i:
	var o := hook(h)
	if not (o is Node):
		return Vector2i(-1, -1)
	for i in _slots.size():
		var slots: Array = _slots[i]
		for j in slots.size():
			if (slots[j] as Node).is_ancestor_of(o as Node) or slots[j] == o:
				return Vector2i(i, j)
	return Vector2i(-1, -1)


func _section_of(slot: Control) -> Control:
	var s: Variant = slot.get_meta("section", null)
	return s if s is Control and is_instance_valid(s) else null


func _section_shown(slot: Control) -> bool:
	var s := _section_of(slot)
	return s != null and s.visible


func _folded(slot: Control) -> bool:
	return bool(slot.get_meta("folded", false))


func _set_folded(slot: Control, on: bool) -> void:
	slot.set_meta("folded", on)
	var want := not on
	if slot.visible != want:
		slot.visible = want


func _title_of(slot: Control) -> String:
	var s := _section_of(slot)
	if s == null:
		return ""
	var sid := str(s.get_meta("sheet_section", ""))
	var t := template()
	var title := SheetTemplate.text_of(t.section(sid).get("title", ""), "") if t != null else ""
	if title.is_empty():
		var w := SheetTemplate.virtual_widget(sid)
		title = SheetWidgets.title_of(w) if not w.is_empty() else ""
		if title.is_empty():
			title = I18n.t("Section")
	return title

# ================================================================ popover

func _open_more(i: int) -> void:
	if i < 0 or i >= _slots.size():
		return
	if _popup == null or not is_instance_valid(_popup):
		_popup = PopupPanel.new()
		_popup.name = "MorePopup"
		_popup.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10.0, AppTheme.BORDER, 1.0, 10.0, 10.0))
		_popup_box = UI.vbox([], 8)
		_popup_box.name = "Folded"
		_popup.add_child(UI.scroll(_popup_box))
		_popup.popup_hide.connect(_on_popup_hide)
		add_child(_popup)
	elif _popup.visible:
		_popup.hide()
	_popup_col = i
	for s: Control in _slots[i]:
		if _folded(s):
			var sec := _section_of(s)
			if sec != null:
				s.remove_child(sec)
				_popup_box.add_child(sec)
	_popup.theme = _shrink_theme() if _shrunk[i] else null
	var colw := maxf(_columns[i].size.x, UI.s(320))
	_popup_box.custom_minimum_size.x = colw
	var h := minf(_popup_box.get_combined_minimum_size().y + UI.s(24), maxf(available_height(), UI.s(240)))
	var more := _more[i]
	var at := Vector2i(more.get_screen_position()) + Vector2i(0, int(more.size.y))
	_popup.popup(Rect2i(at, Vector2i(int(colw + UI.s(24)), int(h))))


## Gives the borrowed sections back to their slots and fits again.
func _on_popup_hide() -> void:
	if _popup_col >= 0 and _popup_col < _slots.size():
		for s: Control in _slots[_popup_col]:
			var sec := _section_of(s)
			if sec != null and sec.get_parent() == _popup_box:
				_popup_box.remove_child(sec)
				s.add_child(sec)
	_popup_col = -1
	queue_fit()
