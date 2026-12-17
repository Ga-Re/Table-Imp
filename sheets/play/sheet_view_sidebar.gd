class_name SheetViewSidebar
extends SheetView
## Sidebar view (design 5.3): a fixed left column (views.sidebar.fixed: identity, combat, abilities in the built-in
## templates) that never scrolls with the rest, the other sections (views.sidebar.sections) in a scrolling column with a
## jump list on top, and – when the template asks for it (views.sidebar.add_panel) – the compendium add panel (5.5) as a
## collapsible column on the right edge. The add panel's open state is remembered for the app run; a view narrower than
## NARROW hides it until it is opened by hand.
##
## Host hooks (5.1): a template whose sidebar lacks a widget of SheetViewTable.HOOK_WIDGETS gets it added to the fixed
## column, so hook() resolves every host hook.

## Is the add panel column open (shared by every sidebar view of this app run)?
static var add_open := true
## Below this width (unscaled px) the add panel column is hidden automatically: the fixed column (320) and the add panel
## (340) would leave the sections no room (the sheet window can be 640 px narrow).
const NARROW := 900

var _fixed_scroll: ScrollContainer
var _fixed: VBoxContainer
var _jump: HFlowContainer
var _scroll: ScrollContainer
var _sections: VBoxContainer
var _add_col: VBoxContainer
var _add_panel: SheetAddPanel
var _add_toggle: Button
var _jumps: Array[Dictionary] = []      # {button: Button, box: Control}
var _narrow := false                    # narrower than NARROW: the add panel waits (unless opened by hand)
var _forced := false                    # opened by hand while narrow


func _init() -> void:
	kind = "sidebar"


func rebuild() -> void:
	clear_view()
	_jumps.clear()
	_add_col = null
	_add_panel = null
	_add_toggle = null
	if session == null:
		return
	var t := template()
	if t == null:
		return
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var v := t.view("sidebar")
	var fixed_refs := _refs(v.get("fixed"))
	var sec_refs := _refs(v.get("sections"))
	if fixed_refs.is_empty() and sec_refs.is_empty():
		var all := t.view_sections("paper")
		fixed_refs = all.slice(0, mini(3, all.size()))
		sec_refs = all.slice(mini(3, all.size()))
	var row := UI.hbox([], 12)
	row.name = "Sidebar"
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(row)
	# fixed left column (its own scroll only when it is taller than the window)
	_fixed = UI.vbox([], 8)
	_fixed.name = "Fixed"
	for sid: String in fixed_refs:
		var box := section_box(sid)
		if box != null:
			_fixed.add_child(box)
	_fixed_scroll = UI.scroll(_fixed)
	_fixed_scroll.name = "FixedColumn"
	_fixed_scroll.custom_minimum_size.x = UI.s(320)
	_fixed_scroll.size_flags_horizontal = Control.SIZE_FILL
	_fixed_scroll.size_flags_stretch_ratio = 0.0
	row.add_child(_fixed_scroll)
	# scrolling sections with the jump list
	var main := UI.vbox([], 8)
	main.name = "Main"
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_jump = UI.flow([], 4)
	_jump.name = "JumpList"
	main.add_child(_jump)
	_sections = UI.vbox([], 10)
	_sections.name = "Sections"
	for sid: String in sec_refs:
		var box := section_box(sid)
		if box == null:
			continue
		_sections.add_child(box)
		var title := SheetTemplate.text_of(t.section(sid).get("title", ""), "")
		if not title.is_empty():
			var b := UI.button(title, "", _jump_to.bind(box), "Flat", I18n.t("Jump to %s") % title)
			b.name = "Jump_" + sid
			_jump.add_child(b)
			_jumps.append({"button": b, "box": box})
	_scroll = UI.scroll(_sections)
	_scroll.name = "SectionScroll"
	main.add_child(_scroll)
	row.add_child(main)
	for node: Dictionary in SheetViewTable.missing_hook_widgets(self):
		var wd := make_widget(node)
		_fixed.add_child(wd)
	# compendium add panel (collapsible column at the right edge)
	if bool(v.get("add_panel", false)) and place != "preview":
		_jump.add_child(UI.spacer())
		_add_toggle = UI.button(I18n.t("Compendium"), "book-open", toggle_add_panel, "Flat", I18n.t("Show or hide the compendium panel"))
		_add_toggle.name = "AddToggle"
		_add_toggle.toggle_mode = true
		_add_toggle.set_pressed_no_signal(add_open)
		_jump.add_child(_add_toggle)
		_add_col = UI.vbox([], 8)
		_add_col.name = "AddColumn"
		_add_col.custom_minimum_size.x = UI.s(340)
		_add_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
		var head := UI.hbox([UI.h3(I18n.t("Add from the compendium")), UI.spacer(),
			UI.icon_button("x", I18n.t("Hide the panel"), func() -> void: set_add_open(false), 16)], 6)
		_add_col.add_child(head)
		_add_panel = SheetAddPanel.make(session, "spell")
		_add_panel.name = "AddPanel"
		_add_col.add_child(_add_panel)
		row.add_child(_add_col)
		_show_add()
	_update_jumps()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_RESIZED:
			update_narrow()
		NOTIFICATION_ENTER_TREE:
			if not get_viewport().size_changed.is_connected(update_narrow):
				get_viewport().size_changed.connect(update_narrow.bind(-1.0))
		NOTIFICATION_EXIT_TREE:
			for c: Dictionary in get_viewport().size_changed.get_connections():
				if (c["callable"] as Callable).get_object() == self:
					get_viewport().size_changed.disconnect(c["callable"])


## Hides the add panel while the room for the view (`avail`; -1 = its own width, at most the rest of its window – the view
## cannot get narrower than its columns' minimum, so its own size alone never tells) is below NARROW.
func update_narrow(avail: float = -1.0) -> void:
	if avail < 0.0:
		if not is_inside_tree():
			return
		avail = size.x
		var vp := get_viewport()
		var vw := vp.get_visible_rect().size.x if vp != null else 0.0
		if vw >= UI.s(320):      # a tiny viewport is no real window (headless runs: 64 px)
			avail = minf(avail, vw - get_global_rect().position.x)
	if avail <= 0.0:
		return
	var n := avail < UI.s(NARROW)
	if n != _narrow:
		_narrow = n
		_forced = false
		_show_add()


func _show_add() -> void:
	if _add_col != null and is_instance_valid(_add_col):
		_add_col.visible = add_open and (not _narrow or _forced)
	if _add_toggle != null and is_instance_valid(_add_toggle):
		_add_toggle.set_pressed_no_signal(add_panel_open())


func refresh(keys: Array = []) -> void:
	super.refresh(keys)
	_update_jumps()

# ================================================================ public helpers

## The compendium add panel (null when the template's sidebar has none).
func add_panel() -> SheetAddPanel:
	return _add_panel if _add_panel != null and is_instance_valid(_add_panel) else null


## Is the add panel column shown?
func add_panel_open() -> bool:
	return _add_col != null and is_instance_valid(_add_col) and _add_col.visible


## Shows / hides the add panel column (remembered for this app run).
func set_add_open(on: bool) -> void:
	add_open = on
	_forced = on and _narrow
	_show_add()


func toggle_add_panel() -> void:
	set_add_open(not add_panel_open())


## The fixed left column, the scrolling sections and the jump list (tests).
func fixed_column() -> VBoxContainer:
	return _fixed


func sections_box() -> VBoxContainer:
	return _sections


func section_scroll() -> ScrollContainer:
	return _scroll


func jump_buttons() -> Array[Button]:
	var out: Array[Button] = []
	for j: Dictionary in _jumps:
		if is_instance_valid(j["button"]):
			out.append(j["button"])
	return out


## Scrolls the section column so that `box` is at the top.
func jump_to(sid: String) -> bool:
	for j: Dictionary in _jumps:
		var box: Control = j["box"]
		if is_instance_valid(box) and str(box.get_meta("sheet_section", "")) == sid:
			_jump_to(box)
			return true
	return false

# ================================================================ internals

static func _refs(v: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if v is Array:
		for r: Variant in v:
			out.append(str(r))
	return out


func _jump_to(box: Control) -> void:
	if _scroll == null or not is_instance_valid(box):
		return
	_scroll.scroll_vertical = int(box.position.y)


## A jump button is shown only while its section is (show_if).
func _update_jumps() -> void:
	for j: Dictionary in _jumps:
		var b: Button = j["button"]
		var box: Control = j["box"]
		if is_instance_valid(b) and is_instance_valid(box):
			b.visible = box.visible
