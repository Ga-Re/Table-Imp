class_name LibTagEditor
extends VBoxContainer
## Chip editor for tags: existing tags as removable chips, a text field to add new ones and
## autocomplete suggestions taken from the tags already used in the library.
##
##   var ed := LibTagEditor.new()
##   ed.set_tags(item["tags"])
##   ed.tag_added.connect(func(tag: String) -> void: ...)
##   ed.tag_removed.connect(func(tag: String) -> void: ...)

signal tag_added(tag: String)
signal tag_removed(tag: String)

const MAX_SUGGESTIONS := 8

var _tags: Array = []
var _notes: Dictionary = {}            # tag -> extra text shown on the chip (e.g. "3/5")
var _chips: HFlowContainer
var _chips_box: Collapsible           # chip row folds away when there are no tags
var _input: LineEdit
var _suggest: HFlowContainer
var _suggest_box: Collapsible
var _known := PackedStringArray()


func _init() -> void:
	add_theme_constant_override("separation", UI.s(6))
	_chips = UI.flow([], 5)
	_chips.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED       # tags are user data
	_chips_box = UI.collapsible(_chips, false)
	add_child(_chips_box)
	_input = UI.line_edit(tr("Add tag …"))
	_input.right_icon = UI.icon("tag", 14, AppTheme.MUTED)
	_input.text_submitted.connect(_on_submit)
	_input.text_changed.connect(_on_text)
	_input.focus_entered.connect(func() -> void:
		_known = Library.all_tags()
		_on_text(_input.text))
	_input.focus_exited.connect(func() -> void: _clear_suggestions.call_deferred())
	add_child(_input)
	_suggest = UI.flow([], 4)
	_suggest.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_suggest_box = UI.collapsible(_suggest, false)       # suggestions fold in / out
	add_child(_suggest_box)


## notes: optional tag -> short text appended on the chip (used for "on 3 of 5 items").
func set_tags(tags: Array, notes: Dictionary = {}) -> void:
	_tags = tags.duplicate()
	_notes = notes
	_rebuild()


func get_tags() -> Array:
	return _tags.duplicate()


## animate = the user added / removed a tag (the chip row folds in / out); loading the tags of another
## item swaps the content instantly.
func _rebuild(animate: bool = false) -> void:
	if _tags.is_empty():
		if animate and _chips_box.is_expanded() and is_inside_tree():
			_chips_box.expanded = false         # the last chip stays until the row has folded away
			get_tree().create_timer(Collapsible.DURATION + 0.03).timeout.connect(func() -> void:
				if _tags.is_empty():
					UI.clear(_chips))
			return
		UI.clear(_chips)
		_chips_box.set_expanded(false, false)
		return
	UI.clear(_chips)
	_chips_box.set_expanded(true, animate)
	for t: String in _tags:
		var text := t
		if _notes.has(t):
			text += "  " + str(_notes[t])
		var b := UI.button(text + "  ×", "", _remove.bind(t), "Chip", tr("Remove tag “%s”") % t)
		_chips.add_child(b)


func _remove(tag: String) -> void:
	if not _tags.has(tag):
		return
	_tags.erase(tag)
	_notes.erase(tag)
	_rebuild(true)
	tag_removed.emit(tag)


func _add(raw: String) -> void:
	var tag := LibImport.norm_tag(raw)
	if tag.is_empty():
		return
	for t: String in _tags:
		if t.to_lower() == tag.to_lower():
			if _notes.has(t):               # partially applied tag: apply to all
				_notes.erase(t)
				_rebuild(true)
				tag_added.emit(t)
			return
	# reuse the spelling of an existing library tag
	for k in _known:
		if k.to_lower() == tag.to_lower():
			tag = k
			break
	_tags.append(tag)
	_rebuild(true)
	tag_added.emit(tag)


func _on_submit(text: String) -> void:
	for part in text.split(",", false):
		_add(part)
	_input.clear()
	_on_text("")


func _on_text(text: String) -> void:
	if text.contains(","):
		var parts := text.split(",")
		for i in parts.size() - 1:
			_add(parts[i])
		_input.text = parts[parts.size() - 1].strip_edges(true, false)
		_input.caret_column = _input.text.length()
		text = _input.text
	UI.clear(_suggest)
	var needle := text.strip_edges().to_lower()
	if needle.is_empty() or not _input.has_focus():
		_suggest_box.expanded = false
		return
	var have := {}
	for t: String in _tags:
		if not _notes.has(t):
			have[t.to_lower()] = true
	var starts: Array = []
	var contains: Array = []
	for k in _known:
		var low := k.to_lower()
		if have.has(low):
			continue
		if low.begins_with(needle):
			starts.append(k)
		elif low.contains(needle):
			contains.append(k)
		if starts.size() >= MAX_SUGGESTIONS:
			break
	starts.append_array(contains)
	if starts.size() > MAX_SUGGESTIONS:
		starts.resize(MAX_SUGGESTIONS)
	for k: String in starts:
		var b := UI.button(k, "", Callable(), "Flat", tr("Use tag “%s”") % k)
		b.pressed.connect(func() -> void:
			_add(k)
			_input.clear()
			_input.grab_focus()
			_on_text(""))
		_suggest.add_child(b)
	_suggest_box.expanded = not starts.is_empty()


func _clear_suggestions() -> void:
	if not _input.has_focus():
		# keep them while a suggestion button is being clicked
		var hovered := get_viewport().gui_get_hovered_control() if is_inside_tree() else null
		if hovered != null and _suggest.is_ancestor_of(hovered):
			return
		_suggest_box.expanded = false
