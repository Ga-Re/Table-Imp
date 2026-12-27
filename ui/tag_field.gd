class_name TagField
extends HFlowContainer
## Tags as chips with a field behind them: each chip has a small × that takes the tag away; Enter, a comma or leaving the
## field turns the typed text into a chip, Backspace in the empty field takes the last one. With the suggestions of
## TagSuggest (tags in use, recently used ones first).
##
##   var f := TagField.new().setup("notes", note["tags"], func() -> Dictionary: return {tag: count, …})
##   f.changed.connect(…); f.get_tags()
##
## `input` is the text field (name TagsEdit). commit() takes half-typed text over (before a last save).

signal changed

var input: LineEdit

var _tags: Array = []
var _domain := ""
var _sugg: TagSuggest


func _init() -> void:
	add_theme_constant_override("h_separation", UI.s(6))
	add_theme_constant_override("v_separation", UI.s(6))
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED              # tags are user data
	input = UI.line_edit(I18n.t("Add tag …"))
	input.name = "TagsEdit"
	input.custom_minimum_size.x = UI.s(130)
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	input.text_submitted.connect(func(_t: String) -> void: commit())
	input.text_changed.connect(_on_text)
	input.focus_exited.connect(func() -> void:
		if not _sugg.pointer_over():                                     # a click on a suggestion takes that one
			commit())
	input.gui_input.connect(_on_key)
	add_child(input)


func setup(domain: String, tags: Array, source: Callable) -> TagField:
	_domain = domain
	_sugg = TagSuggest.attach(input, domain, source, add_text, get_tags)
	set_tags(tags)
	return self


func set_tags(tags: Array) -> void:
	_tags = tags.map(func(t: Variant) -> String: return str(t))
	_fill()


func get_tags() -> Array:
	return _tags.duplicate()


## Half-typed text becomes a tag. -> was there any?
func commit() -> bool:
	var text := input.text
	if text.strip_edges().is_empty():
		return false
	input.text = ""
	add_text(text)
	return true


## Add tags ("a, #b"); one that is there already is left out.
func add_text(text: String) -> void:
	var fresh: Array = []
	for part: String in text.split(",", false):
		var tag := part.strip_edges().trim_prefix("#").strip_edges()
		if not tag.is_empty() and not _has(tag):
			_tags.append(tag)
			fresh.append(tag)
	if fresh.is_empty():
		return
	TagSuggest.remember(_domain, fresh)
	_fill()
	changed.emit()


func remove(tag: String) -> void:
	if _tags.has(tag):
		_tags.erase(tag)
		_fill()
		changed.emit()


func _has(tag: String) -> bool:
	return _tags.any(func(t: String) -> bool: return t.to_lower() == tag.to_lower())


func _fill() -> void:
	for c in get_children():
		if c != input:
			remove_child(c)
			c.queue_free()                                               # (a chip's own × is still being pressed)
	for t: String in _tags:
		add_child(_chip(t))
	move_child(input, -1)


func _chip(tag: String) -> Control:
	var l := UI.label("#" + tag, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", AppTheme.TEXT.lerp(AppTheme.MUTED, 0.3))
	var x := UI.icon_button("x", I18n.t("Remove tag “%s”") % tag, remove.bind(tag), 12)
	x.name = "Remove"
	x.focus_mode = Control.FOCUS_NONE
	for st: String in ["normal", "hover", "pressed", "disabled"]:
		x.add_theme_stylebox_override(st, AppTheme.sb(Color(AppTheme.DANGER, 0.25) if st in ["hover", "pressed"] else Color.TRANSPARENT, 7, Color.TRANSPARENT, 0, 2, 2))
	x.custom_minimum_size = UI.sv(16, 16)
	x.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var p := UI.panel(UI.hbox([l, x], 4), "")
	p.name = "Tag"
	p.set_meta("tag", tag)
	var box := AppTheme.sb(AppTheme.SURFACE2.lerp(AppTheme.MUTED, 0.16), 10, Color(AppTheme.MUTED, 0.45), 1, 9, 3)
	box.content_margin_right = UI.s(4)
	p.add_theme_stylebox_override("panel", box)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return p


func _on_text(text: String) -> void:
	if text.contains(","):
		var at := text.rfind(",")
		input.text = text.substr(at + 1).strip_edges(true, false)
		input.caret_column = input.text.length()
		add_text(text.substr(0, at))


func _on_key(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode == KEY_BACKSPACE and input.text.is_empty() and not _tags.is_empty():
		input.accept_event()
		remove(str(_tags.back()))
