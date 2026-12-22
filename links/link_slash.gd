class_name LinkSlash
extends PanelContainer
## The slash menu: "/" in a text field lists characters, NPCs, places, scenes, notes, compendium entries and creatures;
## Enter, Tab or a click puts a link to it into the text. A bare "/" lists only the types ("npc:", "ort:", "zauber:" …,
## LinkWords.type_rows()); choosing one writes its word and lists that type, typing a name searches everything.
## Works in the rich view of every MarkdownEditor (RichEditor), in its Markdown view (CodeEdit) and in single-line fields
## (LineEdit, the session log): there the names stay plain and links_of() gives the Markdown when the text is taken.
##
##   LinkSlash.attach(control)        RichEditor | TextEdit / CodeEdit | LineEdit
## The menu never takes the keyboard focus: the field keeps it, the menu only listens to Up / Down / Enter / Tab / Esc.

const MAX_QUERY := 40
const ROWS := 9                               # rows in view; more scroll (↑ ↓ keep the chosen one in view, wheel, bar)

var field: Control
var campaign := Callable()                    # -> campaign id for the search ("" = context)
var _open := false
var _start := Vector2i(-1, -1)                # where the "/" is (rich: block, offset; text: line, column)
var _query := "\n"
var _rows: Array = []
var _pick := 0
var _scroll: ScrollContainer
var _list: VBoxContainer
var _hint: Label
var _taken: Array = []                        # LineEdit: [[shown name, Markdown], …] put in since the field was empty


static func attach(c: Control, p_campaign: Callable = Callable()) -> LinkSlash:
	var s := LinkSlash.new()
	s.field = c
	s.campaign = p_campaign
	s.visible = false
	s.top_level = true
	s.z_index = 120
	s.mouse_filter = Control.MOUSE_FILTER_STOP
	c.add_child(s)
	c.set_meta("link_slash", s)
	if c is RichEditor:
		(c as RichEditor).key_filter = s._key
		(c as RichEditor).typed.connect(func(ch: String) -> void: s._check_rich(ch == "/"))
	else:
		c.gui_input.connect(s._input_of_field)
	if c is LineEdit:
		(c as LineEdit).text_changed.connect(func(_t: String) -> void: s._changed())
	elif c is TextEdit:
		(c as TextEdit).text_changed.connect(s._changed)
		(c as TextEdit).caret_changed.connect(s._changed)
	return s


static func of(c: Control) -> LinkSlash:
	return c.get_meta("link_slash") if c.has_meta("link_slash") else null


func _init() -> void:
	add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.BORDER, 1.0, 6.0, 6.0))
	_list = UI.vbox([], 1)
	_scroll = UI.scroll(_list)
	_scroll.focus_mode = Control.FOCUS_NONE         # the field keeps the focus, also when the bar is dragged
	_scroll.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	_scroll.get_h_scroll_bar().focus_mode = Control.FOCUS_NONE
	_hint = UI.muted("")
	_hint.add_theme_font_size_override("font_size", UI.s(11))
	add_child(UI.vbox([_scroll, _hint], 4))
	custom_minimum_size.x = UI.s(320)


func is_open() -> bool:
	return _open


## The rich editor reports every key here first. true = the menu used it.
func _key(e: InputEventKey) -> bool:
	if _open and e.pressed and _nav(e):
		return true
	if _open and e.pressed and e.unicode == 0:
		_check_rich.call_deferred(false)        # ⌫, arrows …: look again when the editor has done it (typing: the typed signal)
	return false


func _input_of_field(ev: InputEvent) -> void:
	var e := ev as InputEventKey
	if e != null and _open and e.pressed and _nav(e):
		field.accept_event()


func _nav(e: InputEventKey) -> bool:
	match e.keycode:
		KEY_UP, KEY_DOWN:
			if not _rows.is_empty():
				_pick = posmod(_pick + (1 if e.keycode == KEY_DOWN else -1), _rows.size())
				_mark()
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_TAB:
			if _rows.is_empty():
				close()
				return e.keycode == KEY_TAB
			take(_pick)
			return true
		KEY_ESCAPE:
			close()
			return true
	return false


func close() -> void:
	_open = false
	visible = false
	_query = "\n"

# ================================================================ where is the "/" and what follows it

func _changed() -> void:
	if field is RichEditor:
		_check_rich(false)
		return
	var line := ""
	var col := 0
	var row := 0
	if field is LineEdit:
		line = (field as LineEdit).text
		col = (field as LineEdit).caret_column
	else:
		var te := field as TextEdit
		row = te.get_caret_line()
		line = te.get_line(row)
		col = te.get_caret_column()
	if not _open:
		if col >= 1 and line[col - 1] == "/" and (col == 1 or line[col - 2] in [" ", "\t", "(", "\""]):
			_start = Vector2i(row, col - 1)
			_open = true
	if _open:
		if row != _start.x or col <= _start.y or col - _start.y > MAX_QUERY or line.substr(_start.y, 1) != "/":
			close()
			return
		_update(line.substr(_start.y + 1, col - _start.y - 1))
	if field is LineEdit:
		_forget_gone()


func _check_rich(typed_slash: bool) -> void:
	var ed := field as RichEditor
	if ed == null or not is_instance_valid(ed):
		return
	var doc := ed.document
	var c := doc.caret
	var b := doc.blocks[c.x]
	if typed_slash and not _open and b.is_inline() and c.y >= 1 and b.text[c.y - 1] == "/" and (c.y == 1 or b.text[c.y - 2] in [" ", "\t", "(", " "]):
		_start = Vector2i(c.x, c.y - 1)
		_open = true
	if not _open:
		return
	if doc.has_selection() or c.x != _start.x or c.y <= _start.y or c.y - _start.y > MAX_QUERY or b.text.substr(_start.y, 1) != "/":
		close()
		return
	_update(b.text.substr(_start.y + 1, c.y - _start.y - 1))


func _update(q: String) -> void:
	if q == _query:
		return
	_query = q
	SlowLog.mark("slash menu: search")
	if q.contains("  ") or q.begins_with(" "):
		close()
		return
	var cid := str(campaign.call()) if campaign.is_valid() else AppLinks.context_campaign()
	if q.is_empty():                                # a bare "/": only the types, the entries come with a word or a name
		_rows = LinkWords.type_rows(str(Wiki.world_of(cid).get("id", "")) if not cid.is_empty() else WorldContext.world_id())
	else:
		_rows = AppLinks.search(q, cid, 40)
	_pick = 0
	_show()

# ================================================================ the menu

func _show() -> void:
	UI.clear(_list)
	for i in _rows.size():
		var r: Dictionary = _rows[i]
		var b := UI.button(str(r["title"]), str(r["icon"]), take.bind(i), "Flat")
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		var sub := UI.muted(str(r["sub"]))
		sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		sub.clip_text = true
		sub.custom_minimum_size.x = UI.s(110)
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_list.add_child(UI.hbox([b, sub], 4))
	# ROWS rows in view (rows are alike: a button is as high as its largest style), the rest scroll
	var shown := mini(_rows.size(), ROWS)
	var row_h := (_list.get_child(0) as Control).get_combined_minimum_size().y if shown > 0 else 0.0
	_scroll.custom_minimum_size.y = shown * row_h + maxi(shown - 1, 0) * _list.get_theme_constant("separation")
	_scroll.scroll_vertical = 0
	_mark()
	if _rows.is_empty():
		_hint.text = I18n.t("Nothing found for “%s”.") % _query
	elif _query.is_empty():
		_hint.text = I18n.t("Type to search · ↑ ↓ choose · Enter put in · Esc close")
	else:
		_hint.text = I18n.t("↑ ↓ choose · Enter put in · Esc close")
	visible = true
	reset_size()
	_place()


## Mark the chosen row and scroll it into view (by the row's place in the list, so several keys in one frame scroll right).
func _mark() -> void:
	for i in _list.get_child_count():
		var b := _list.get_child(i).get_child(0) as Button
		if i == _pick:
			b.add_theme_stylebox_override("normal", AppTheme.sb(Color(AppTheme.ACCENT, 0.22), 6, Color.TRANSPARENT, 0, 8, 3))
		else:
			b.remove_theme_stylebox_override("normal")
	if _pick >= _list.get_child_count():
		return
	var row := _list.get_child(_pick) as Control
	var view := _scroll.custom_minimum_size.y
	if row.position.y < _scroll.scroll_vertical:
		_scroll.scroll_vertical = int(row.position.y)
	elif row.position.y + row.size.y > _scroll.scroll_vertical + view:
		_scroll.scroll_vertical = ceili(row.position.y + row.size.y - view)


func _place() -> void:
	var at := Vector2.ZERO
	var line_h := float(UI.s(20))
	if field is RichEditor:
		var r := (field as RichEditor).caret_screen_rect()
		at = r.position
		line_h = r.size.y
	elif field is TextEdit:
		var te := field as TextEdit
		at = field.get_global_rect().position + Vector2(te.get_pos_at_line_column(te.get_caret_line(), te.get_caret_column())) - Vector2(0, line_h)
	else:
		at = field.get_global_rect().position + Vector2(UI.s(8), 0)
		line_h = field.size.y
	var win := field.get_viewport_rect().size
	var pos := at + Vector2(0, line_h + UI.s(4))
	if pos.y + size.y > win.y - UI.s(8):
		pos.y = at.y - size.y - UI.s(4)            # no room below: above the line
	pos.x = clampf(pos.x, UI.s(8), maxf(UI.s(8), win.x - size.x - UI.s(8)))
	global_position = pos


## Put the chosen link in place of "/query".
func take(i: int) -> void:
	if i < 0 or i >= _rows.size():
		return
	var r: Dictionary = _rows[i]
	var start := _start
	var length := _query.length() + 1
	if str(r.get("kind", "")) == "type":            # "/n" → "/npc:" and the menu stays open for that type
		_put_query(str(r["word"]) + ":")
		return
	if str(r.get("kind", "")) == "create":          # "/npc:New name" → the entry is made, then linked
		r = AppLinks.make_entry(r)
		if r.is_empty():
			close()
			return
	close()
	if field is RichEditor:
		var ed := field as RichEditor
		ed.document.select(Vector2i(start.x, start.y), Vector2i(start.x, start.y + length))
		ed.document.delete_selection()
		ed.insert_link(str(r["title"]), str(r["href"]))
	elif field is LineEdit:
		var le := field as LineEdit
		var t := le.text
		le.text = t.substr(0, start.y) + str(r["title"]) + " " + t.substr(start.y + length)
		le.caret_column = start.y + str(r["title"]).length() + 1
		_taken.append([str(r["title"]), str(r["md"])])
	else:
		var te := field as TextEdit
		te.select(start.x, start.y, start.x, start.y + length)
		te.insert_text_at_caret(str(r["md"]) + " ")
	field.grab_focus()


## Replace what follows the "/" with `q` (the caret after it) and search again.
func _put_query(q: String) -> void:
	var start := _start
	var length := _query.length()
	if field is RichEditor:
		var ed := field as RichEditor
		ed.document.select(Vector2i(start.x, start.y + 1), Vector2i(start.x, start.y + 1 + length))
		ed.document.delete_selection()
		ed.document.insert_text(q)
		ed.call("_after_action")
	elif field is LineEdit:
		var le := field as LineEdit
		var t := le.text
		le.text = t.substr(0, start.y + 1) + q + t.substr(start.y + 1 + length)
		le.caret_column = start.y + 1 + q.length()
	else:
		var te := field as TextEdit
		te.select(start.x, start.y + 1, start.x, start.y + 1 + length)
		te.insert_text_at_caret(q)
	_query = "\n"
	_update(q)
	field.grab_focus()


## LineEdit: the text as Markdown, the names that were put in by the menu as links (each the first time it appears).
func markdown_of(text: String) -> String:
	var out := text
	for t: Array in _taken:
		var at := out.find(str(t[0]))
		if at >= 0 and not _inside_link(out, at):
			out = out.substr(0, at) + str(t[1]) + out.substr(at + str(t[0]).length())
	return out


static func _inside_link(s: String, at: int) -> bool:
	var open := s.rfind("[", at)
	return open >= 0 and s.find("]", open) >= at


## LineEdit: the links of a Markdown text that is being edited as plain text.
func remember_links(md: String) -> void:
	for l: Array in SessionLogPanel.links_in(md):
		_taken.append([str(l[0]), "[%s](%s)" % [l[0], l[1]]])
	var re := RegEx.create_from_string("\\[\\[([^\\]|]+)\\]\\]")
	for m in re.search_all(md):
		_taken.append([m.get_string(1), m.get_string(0)])


func forget() -> void:
	_taken.clear()


func _forget_gone() -> void:
	var t := (field as LineEdit).text
	if t.is_empty():
		_taken.clear()
	else:
		_taken = _taken.filter(func(x: Array) -> bool: return t.contains(str(x[0])))
