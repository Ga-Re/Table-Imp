class_name LibTagEditor
extends VBoxContainer
## Chip editor for tags: existing tags as removable chips, a text field to add new ones and a suggestion list
## (TagSuggest) of the tags already used in the library – recently used ones in the empty field.
##
##   var ed := LibTagEditor.new()
##   ed.set_tags(item["tags"])
##   ed.tag_added.connect(func(tag: String) -> void: ...)
##   ed.tag_removed.connect(func(tag: String) -> void: ...)

signal tag_added(tag: String)
signal tag_removed(tag: String)

const CHIPS_MAX := 40                  # more tags than this (a big selection): the first ones and "+ n more"
const CHIPS_SLACK := 10                # … but a few more are simply shown

var _tags: Array = []
var _shown: Dictionary = {}            # tag -> true: the ones to draw ({} = all)
var _notes: Dictionary = {}            # tag -> extra text shown on the chip (e.g. "3/5")
var _chips: HFlowContainer
var _chips_box: Collapsible           # chip row folds away when there are no tags
var _input: LineEdit
var _sugg: TagSuggest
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
	_input.focus_entered.connect(func() -> void: _known = Library.all_tags())
	add_child(_input)
	_sugg = TagSuggest.attach(_input, "library", func() -> Dictionary: return Library.tag_counts(), _on_submit, func() -> Array:
		return _tags.filter(func(t: String) -> bool: return not _notes.has(t)))


## notes: optional tag -> short text appended on the chip (used for "on 3 of 5 items"). weights: optional tag -> number;
## of very many tags the heaviest are drawn first, the others after a click on "+ n more". get_tags() always knows all.
func set_tags(tags: Array, notes: Dictionary = {}, weights: Dictionary = {}) -> void:
	_tags = tags.duplicate()
	_notes = notes
	_shown = {}
	if _tags.size() > CHIPS_MAX + CHIPS_SLACK:
		var order := range(_tags.size())
		order.sort_custom(func(a: int, b: int) -> bool:
			var wa := int(weights.get(_tags[a], 0))
			var wb := int(weights.get(_tags[b], 0))
			return wa > wb if wa != wb else a < b)
		for i: int in order.slice(0, CHIPS_MAX):
			_shown[_tags[i]] = true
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
	var hidden := 0
	for t: String in _tags:
		if not _shown.is_empty() and not _shown.has(t):
			hidden += 1
			continue
		var text := t
		if _notes.has(t):
			text += "  " + str(_notes[t])
		var b := UI.button(text + "  ×", "", _remove.bind(t), "Chip", tr("Remove tag “%s”") % t)
		_chips.add_child(b)
	if hidden > 0:
		var more := UI.button(tr("+ %d more") % hidden, "", func() -> void:
			_shown = {}
			_rebuild.call_deferred(), "Flat", tr("Show all tags"))
		more.name = "MoreTags"
		_chips.add_child(more)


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
				_show(t)
				_rebuild(true)
				tag_added.emit(t)
			return
	# reuse the spelling of an existing library tag
	for k in _known:
		if k.to_lower() == tag.to_lower():
			tag = k
			break
	_tags.append(tag)
	_show(tag)
	TagSuggest.remember("library", [tag])
	_rebuild(true)
	tag_added.emit(tag)


## A tag the user just added is drawn even when others are folded away.
func _show(tag: String) -> void:
	if not _shown.is_empty():
		_shown[tag] = true


func _on_submit(text: String) -> void:
	for part in text.split(",", false):
		_add(part)
	_input.clear()
	_on_text("")


func _on_text(text: String) -> void:
	# a comma takes the tags typed before it (the suggestion list completes the part after it)
	if text.contains(","):
		var parts := text.split(",")
		for i in parts.size() - 1:
			_add(parts[i])
		_input.text = parts[parts.size() - 1].strip_edges(true, false)
		_input.caret_column = _input.text.length()
