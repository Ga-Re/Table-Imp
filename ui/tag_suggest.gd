class_name TagSuggest
extends PanelContainer
## Suggestion list under a tag field: while typing, the matching tags that exist already (beginning first, then
## containing; most used first, with their count); in the empty field the recently used tags (else the most used).
## Up / Down choose, Enter / Tab take the chosen tag, Esc closes; a click takes it too. The field keeps its focus.
##
##   var sugg := TagSuggest.attach(line_edit, "notes", func() -> Dictionary: return {tag: count, …},
##       func(text: String) -> void: add_tags(text), func() -> Array: return tags_already_there)
##   TagSuggest.remember("notes", ["taverne"])        # when tags were added (feeds "Recently used")
##
## The text after the last comma is the part being completed; taking a tag submits the earlier parts with it
## ("a, kup" -> "a, kupferkessel"). The list lives in a CanvasLayer under the field (drawn above everything, freed and
## moved together with the field).

const MAX_ROWS := 8
const RECENT_MAX := 20
const SETTING := "recent_tags"

var edit: LineEdit
var domain := ""
var source: Callable                   # -> Dictionary {tag: count}
var submit: Callable                   # (text) -> void
var exclude: Callable                  # -> Array of tags not to offer (already on the item); optional

var _list: ItemList
var _head: Label
var _tags: Dictionary = {}             # cached source while the field has focus
var _shown: Array = []                 # tags in the list, in order


static func attach(field: LineEdit, domain_key: String, tags_source: Callable, on_submit: Callable, skip: Callable = Callable()) -> TagSuggest:
	var s := TagSuggest.new()
	s.edit = field
	s.domain = domain_key
	s.source = tags_source
	s.submit = on_submit
	s.exclude = skip
	var layer := CanvasLayer.new()
	layer.layer = 90
	field.add_child(layer)
	layer.add_child(s)
	s._wire()
	return s


## Tags were used (added to a note / an item): they lead "Recently used" from now on.
static func remember(domain_key: String, tags: Array) -> void:
	var all: Variant = App.get_setting(SETTING, {})
	var d: Dictionary = (all as Dictionary).duplicate(true) if all is Dictionary else {}
	var list: Array = d.get(domain_key, []) if d.get(domain_key) is Array else []
	for t: Variant in tags:
		var tag := str(t).strip_edges()
		if tag.is_empty():
			continue
		for old: Variant in list.duplicate():
			if str(old).to_lower() == tag.to_lower():
				list.erase(old)
		list.push_front(tag)
	if list.size() > RECENT_MAX:
		list.resize(RECENT_MAX)
	d[domain_key] = list
	App.set_setting(SETTING, d)


static func recent(domain_key: String) -> Array:
	var all: Variant = App.get_setting(SETTING, {})
	return ((all as Dictionary).get(domain_key, []) as Array).duplicate() if all is Dictionary and (all as Dictionary).get(domain_key) is Array else []


## Tags ranked for a typed text: [tag, …] (beginning first, then containing; more uses first, then by name).
static func rank(needle: String, tags: Dictionary, skip: Array = []) -> Array:
	var n := needle.strip_edges().trim_prefix("#").to_lower()
	var have := {}
	for t: Variant in skip:
		have[str(t).to_lower()] = true
	var starts: Array = []
	var contains: Array = []
	for t: Variant in tags:
		var low := str(t).to_lower()
		if have.has(low) or low == n:
			continue
		if low.begins_with(n):
			starts.append(str(t))
		elif low.contains(n):
			contains.append(str(t))
	var by_use := func(a: String, b: String) -> bool:
		var ca := int(tags.get(a, 0))
		var cb := int(tags.get(b, 0))
		return ca > cb if ca != cb else a.naturalnocasecmp_to(b) < 0
	starts.sort_custom(by_use)
	contains.sort_custom(by_use)
	starts.append_array(contains)
	return starts


func _init() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 8, AppTheme.BORDER, 1, 6, 6))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", UI.s(2))
	add_child(box)
	_head = UI.label("", "Small")
	_head.add_theme_color_override("font_color", AppTheme.FAINT)
	box.add_child(_head)
	_list = ItemList.new()
	_list.focus_mode = Control.FOCUS_NONE
	_list.auto_height = true
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED        # tags are user data
	_list.select_mode = ItemList.SELECT_SINGLE
	_list.item_clicked.connect(func(index: int, _at: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_LEFT:
			_take(index))
	box.add_child(_list)


func _wire() -> void:
	edit.focus_entered.connect(func() -> void:
		_tags = source.call() if source.is_valid() else {}
		_update())
	edit.focus_exited.connect(func() -> void: _close_later.call_deferred())
	edit.text_changed.connect(func(_t: String) -> void: _update())
	edit.gui_input.connect(_on_key)
	edit.tree_exiting.connect(func() -> void: visible = false)


## The pointer is over the open list (a field's focus_exited must not take the half-typed text then).
func pointer_over() -> bool:
	return visible and is_inside_tree() and get_global_rect().has_point(get_global_mouse_position())


func is_open() -> bool:
	return visible


func close() -> void:
	visible = false


func _close_later() -> void:
	if not edit.has_focus() and not pointer_over():
		visible = false


## The part of the text being completed (after the last comma) and the parts before it.
func _parts() -> Array:
	var t := edit.text
	var i := t.rfind(",")
	return [t.substr(0, i + 1) if i >= 0 else "", t.substr(i + 1).strip_edges()]


func _skip() -> Array:
	var out: Array = exclude.call() if exclude.is_valid() else []
	for p: String in edit.text.split(",", false):
		out.append(p.strip_edges())
	return out


func _update() -> void:
	if not edit.is_inside_tree() or not edit.has_focus():
		visible = false
		return
	var needle := str(_parts()[1])
	_shown = []
	if needle.is_empty():
		var have := {}
		for t: Variant in _skip():
			have[str(t).to_lower()] = true
		var known := {}
		for t: Variant in _tags:
			known[str(t).to_lower()] = str(t)
		for t: Variant in recent(domain):
			var low := str(t).to_lower()
			if known.has(low) and not have.has(low) and not _shown.has(known[low]):
				_shown.append(known[low])
		_head.text = tr("Recently used")
		if _shown.is_empty():
			_shown = rank("", _tags, _skip())
			_head.text = tr("Used most")
	else:
		_shown = rank(needle, _tags, _skip())
		_head.text = ""
	_head.visible = not _head.text.is_empty()
	if _shown.size() > MAX_ROWS:
		_shown.resize(MAX_ROWS)
	_list.clear()
	for t: String in _shown:
		var n := int(_tags.get(t, 0))
		var i := _list.add_item("#" + t + ("   " + str(n) if n > 0 else ""))
		_list.set_item_tooltip_enabled(i, false)
	if _shown.is_empty():
		visible = false
		return
	if needle.is_empty():
		_list.deselect_all()
	else:
		_list.select(0)
	var r := edit.get_global_rect()
	size = Vector2.ZERO
	custom_minimum_size.x = maxf(r.size.x, UI.s(200))
	global_position = Vector2(r.position.x, r.end.y + UI.s(4))
	visible = true
	reset_size()
	# not enough room below the field: open above it
	var vh := edit.get_viewport_rect().size.y
	if global_position.y + get_combined_minimum_size().y > vh - UI.s(8):
		global_position.y = r.position.y - get_combined_minimum_size().y - UI.s(4)


func _on_key(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or not visible:
		return
	var sel := _list.get_selected_items()
	var cur := int(sel[0]) if not sel.is_empty() else -1
	match k.keycode:
		KEY_DOWN:
			_list.select(mini(cur + 1, _list.item_count - 1))
			_list.ensure_current_is_visible()
			edit.accept_event()
		KEY_UP:
			if cur <= 0:
				_list.deselect_all()
			else:
				_list.select(cur - 1)
			edit.accept_event()
		KEY_ENTER, KEY_KP_ENTER, KEY_TAB:
			if cur >= 0:
				_take(cur)
				edit.accept_event()
		KEY_ESCAPE:
			visible = false
			edit.accept_event()


func _take(index: int) -> void:
	if index < 0 or index >= _shown.size():
		return
	var before := str(_parts()[0])
	var text := (before + " " if not before.is_empty() else "") + str(_shown[index])
	edit.text = ""
	visible = false
	if submit.is_valid():
		submit.call(text)
	if edit.is_inside_tree():
		edit.grab_focus()
		_update.call_deferred()
