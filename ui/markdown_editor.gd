class_name MarkdownEditor
extends VBoxContainer
## Reusable editor for Markdown documents with two views the user can switch between:
##   * "rich"      WYSIWYG rich-text editing (RichEditor, default)
##   * "markdown"  Markdown source editor + live rendered preview
## Markdown stays the storage format in both views.
##
##   var ed := MarkdownEditor.new()
##   ed.text = note.body
##   ed.text_changed.connect(func(t): ...)      # debounced (0.4 s) + on focus loss
##   ed.link_clicked.connect(func(meta): ...)   # "note:<title>" for [[wikilinks]], URLs otherwise
##   ed.base_dir = note_dir                      # optional: resolves relative image paths (rich view)
##
## Pictures (notesimg, wave 9): give the editor the note it edits —
##   ed.set_note(note)                           # {id, path, campaign, folder, player_visible, title}
## and it stores inserted pictures in the note's attachment folder (Notes.add_attachment) and shows them:
## toolbar "Picture" (file dialog, multi-select / from the library), Cmd+V of a clipboard picture or of copied
## picture files, drag & drop from Finder (the host view forwards drops: drop_files(files, global_pos)),
## right-click on a picture: Show on TV / Show in Finder / Copy / Edit caption / Replace / Remove.
## Without a note the picture button is hidden and pictures are only displayed (base_dir).
##
## The last view chosen by the user is remembered in the App setting "md_editor_mode"
## ("rich" | "markdown") and used by every MarkdownEditor.
## Markdown view layouts (`set_mode`): "edit" | "split" | "preview".

signal text_changed(text: String)
signal link_clicked(meta: String)
## The user (or set_view) switched between "rich" and "markdown".
signal view_changed(view: String)

const SETTING := "md_editor_mode"
## A longer source text (characters) shows in the preview a moment after the last key, not with every key.
const LIVE_PREVIEW := 4000
const PREVIEW_DELAY := 0.2
const COMPACT_BUTTONS := ["bold", "italic", "h2", "bullet", "number", "quote", "link"]

var text: String:
	get:
		if _edit == null:
			return _pending
		return _rich.get_markdown() if _view == "rich" else _edit.text
	set(value):
		_pending = value
		if _edit == null:
			return
		if text == value:
			return
		# a host re-applying the last text it got from us while the user is still typing
		# (unsaved edits pending) must not throw those edits away
		if _dirty and value == _last_synced and _focus_inside():
			return
		_last_synced = value
		_dirty = false
		_debounce.stop()
		if _view == "rich":
			_rich.set_markdown(value)
		else:
			_edit.text = value
			_refresh_preview()

## Directory used to resolve relative image paths in the rich view.
var base_dir := "":
	set(value):
		base_dir = value
		if _rich != null:
			_rich.base_dir = value

## Term links of the rules (TermLinker: rules, conditions, spells … with a hover card) in the rendered preview, for
## this place ("notes", "wiki", "scenes", "sheet"; Settings → Rules & sources). "" = none.
var term_place := "":
	set(value):
		term_place = value
		_refresh_preview()

## For a narrow panel: only the usual buttons, no switch between the views (the last choice counts, source without
## preview). The keys work as always.
var compact := false:
	set(value):
		compact = value
		_toolbar.get_child(1).visible = not compact
		for key: String in _format_buttons:
			_format_buttons[key].visible = not compact or key in COMPACT_BUTTONS
		if compact:
			_mode = "edit"
			_apply_view()

## Hint shown in the rich view while the document is empty.
var placeholder := "":
	set(value):
		placeholder = value
		if _rich != null:
			_rich.placeholder = value

var _pending := ""
var _last_synced := ""
var _edit: CodeEdit
var _rich: RichEditor
var _preview: RichTextLabel
var _split: HSplitContainer
var _mode := "split"
var _view := "rich"
var _mode_buttons: Dictionary = {}
var _view_buttons: Dictionary = {}
var _format_buttons: Dictionary = {}
var _mode_fold: Collapsible
var _debounce: Timer
var _preview_timer: Timer
var _toolbar: HBoxContainer
var _dirty := false
var _editable := true
var _note: Dictionary = {}
var _image_btn: Button


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(6))
	FileDrop.on(self, func(files: PackedStringArray) -> bool: return drop_files(files, get_global_mouse_position()))
	_view = "markdown" if str(App.get_setting(SETTING, "rich")) == "markdown" else "rich"

	var tools := UI.flow([], 2)
	tools.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for def: Variant in [
		["bold", "bold", tr("Bold (Cmd+B)")],
		["italic", "italic", tr("Italic (Cmd+I)")],
		["strike", "strikethrough", tr("Strikethrough (Shift+Cmd+X)")],
		["code", "code", tr("Inline code (Cmd+E)")],
		null,
		["h1", "heading-1", tr("Heading 1")],
		["h2", "heading-2", tr("Heading 2")],
		["h3", "heading-3", tr("Heading 3")],
		null,
		["bullet", "list", tr("Bullet list")],
		["number", "list-ordered", tr("Numbered list")],
		["task", "list-checks", tr("Task list")],
		null,
		["quote", "quote", tr("Quote / read-aloud text")],
		["codeblock", "square-code", tr("Code block")],
		["link", "link", tr("Link (Cmd+K)")],
		["rule", "minus", tr("Horizontal rule")],
		["table", "table", tr("Table – Tab: next cell, Enter: next row, right-click: rows, columns, alignment")],
		["image", "image-plus", tr("Picture: from a file or the library (also drag & drop and Cmd+V)")],
	]:
		if def == null:
			var gap := Control.new()
			gap.custom_minimum_size.x = UI.s(6)
			tools.add_child(gap)
			continue
		var b := Button.new()
		b.theme_type_variation = "Tool"
		b.icon = RichIcons.icon(def[1], 16)
		b.tooltip_text = def[2]
		b.toggle_mode = def[0] != "image"
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_on_format.bind(str(def[0])))
		if def[0] == "image":
			_image_btn = b
			b.visible = false
		else:
			_format_buttons[def[0]] = b
		tools.add_child(b)

	var layouts := UI.hbox([], 2)
	var group := ButtonGroup.new()
	for def: Array in [["edit", "square-pen", tr("Source only")], ["split", "panel-right", tr("Source + preview")], ["preview", "eye", tr("Preview only")]]:
		var b := UI.tool_button(def[1], def[2], group)
		b.icon = UI.icon(def[1], 16)
		b.pressed.connect(set_mode.bind(def[0]))
		_mode_buttons[def[0]] = b
		layouts.add_child(b)
	layouts.add_child(UI.sep(true))
	_mode_fold = UI.collapsible(layouts, _view == "markdown", false)

	var views := UI.hbox([], 2)
	var view_group := ButtonGroup.new()
	for def: Array in [["rich", tr("Rich text"), tr("Edit as formatted text")], ["markdown", tr("Markdown"), tr("Edit the Markdown source")]]:
		var b := Button.new()
		b.theme_type_variation = "Tool"
		b.text = def[1]
		b.tooltip_text = def[2]
		b.toggle_mode = true
		b.button_group = view_group
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", UI.s(12))
		b.pressed.connect(_on_view_pressed.bind(str(def[0])))
		_view_buttons[def[0]] = b
		views.add_child(b)
	var right := UI.hbox([_mode_fold, views], 4)
	right.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_toolbar = UI.hbox([tools, right], 8)
	add_child(_toolbar)

	_rich = RichEditor.new()
	_rich.custom_minimum_size = UI.sv(200, 120)
	_rich.placeholder = tr("Write something …")
	_rich.text_changed.connect(_on_edit_changed)
	_rich.link_clicked.connect(_on_link)
	LinkSlash.attach(_rich, _campaign)
	_rich.format_changed.connect(_sync_toolbar)
	_rich.focus_exited.connect(_flush)
	_rich.image_menu_provider = _image_menu
	_rich.paste_handler = _paste_images
	add_child(_rich)

	_edit = CodeEdit.new()
	_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_edit.custom_minimum_size = UI.sv(200, 120)
	_edit.indent_automatic = true
	_edit.auto_brace_completion_enabled = false
	_edit.scroll_smooth = true
	_edit.caret_blink = true
	_edit.text_changed.connect(_on_edit_changed)
	_edit.focus_exited.connect(_flush)
	_edit.gui_input.connect(_on_edit_input)
	LinkSlash.attach(_edit, _campaign)

	_preview = RichTextLabel.new()
	_preview.bbcode_enabled = true
	_preview.selection_enabled = true
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview.custom_minimum_size = UI.sv(200, 120)
	_preview.meta_clicked.connect(func(meta: Variant) -> void: _on_link(str(meta)))
	_preview.set_script(load("res://links/link_label.gd"))
	TermLinker.attach(_preview, self)
	_preview.theme_changed.connect(func() -> void: ensure_styles(_preview))
	_preview.ready.connect(func() -> void: ensure_styles(_preview))
	var preview_panel := UI.panel(_preview, "Inset")
	preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_split = HSplitContainer.new()
	_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_split.add_child(_edit)
	_split.add_child(preview_panel)
	add_child(_split)

	_debounce = Timer.new()
	_debounce.one_shot = true
	_debounce.wait_time = 0.4
	_debounce.timeout.connect(_flush)
	add_child(_debounce)
	_preview_timer = Timer.new()
	_preview_timer.one_shot = true
	_preview_timer.wait_time = PREVIEW_DELAY
	_preview_timer.timeout.connect(_refresh_preview)
	add_child(_preview_timer)
	if _view == "rich":
		_rich.set_markdown(_pending)
	else:
		_edit.text = _pending
	_last_synced = _pending
	_apply_view()
	App.setting_changed.connect(_on_setting_changed)
	add_to_group(RichImage.GROUP)
	for c: Control in [_rich, _edit]:
		DropVeil.over(c, {"takes": _takes_drop, "plan": _drop_plan.bind(c)})

## Links of the app and notes open their window here (AppLinks); other links go to the host (link_clicked).
func _on_link(meta: String) -> void:
	if AppLinks.handle(self, meta):
		return
	if meta.begins_with("note:") and bool(AppLinks.resolve(meta)["exists"]):
		AppLinks.show(self, meta)
		return
	link_clicked.emit(meta)


## Campaign for the slash menu: the note's, else the one of the running game or the last one opened.
func _campaign() -> String:
	var c := str(_note.get("campaign", ""))
	return c if not c.is_empty() else AppLinks.context_campaign()


# ---------------------------------------------------------------- views / modes

## Switch between the "rich" and the "markdown" view (the text is carried over).
## `remember` stores the choice as the default for all editors (what the toolbar switch does).
func set_view(view: String, remember: bool = false) -> void:
	view = "markdown" if view == "markdown" else "rich"
	if view != _view:
		var current := text
		# keep the user's place: map the caret through the Markdown source
		var src_pos := Vector2i(_edit.get_caret_line(), _edit.get_caret_column())
		if _view == "rich":
			src_pos = _rich.document.source_pos(_rich.document.caret)
		_view = view
		if view == "rich":
			_rich.set_markdown(current)
			_rich.document.set_caret(_rich.document.pos_from_source(src_pos.x, src_pos.y))
		else:
			_edit.text = current
			_edit.clear_undo_history()
			_edit.set_caret_line(src_pos.x)
			_edit.set_caret_column(src_pos.y)
		_apply_view()
		_reveal_caret.call_deferred()
		view_changed.emit(view)
	if remember and str(App.get_setting(SETTING, "rich")) != view:
		App.set_setting(SETTING, view)


func _reveal_caret() -> void:
	if not is_inside_tree():
		return
	if _view == "rich":
		_rich.scroll_to_caret()
	else:
		_edit.center_viewport_to_caret()


## "rich" | "markdown"
func get_view() -> String:
	return _view


## Layout of the Markdown view: "edit" | "split" | "preview". Also accepts "rich" / "markdown"
## as a shortcut for set_view(). The layout does not change which view is shown.
func set_mode(mode: String) -> void:
	if mode == "rich" or mode == "markdown":
		set_view(mode)
		return
	if not ["edit", "split", "preview"].has(mode):
		return
	_mode = mode
	if _mode_buttons.has(mode):
		(_mode_buttons[mode] as Button).button_pressed = true
	_apply_view()


## Layout of the Markdown view ("edit" | "split" | "preview").
func get_mode() -> String:
	return _mode


## The WYSIWYG control (for callers that need its API directly).
func get_rich_editor() -> RichEditor:
	return _rich


func set_editable(on: bool) -> void:
	_editable = on
	_edit.editable = on
	_rich.editable = on
	for b: Button in _format_buttons.values():
		b.disabled = not on
	_image_btn.visible = can_add_images()


## Replace the text as a fresh document (no undo back into the previous one, no change signal).
func load_text(value: String) -> void:
	_debounce.stop()
	_dirty = false
	_pending = value
	_last_synced = value
	if _view == "rich":
		_rich.set_markdown(value)
	else:
		_edit.text = value
		_edit.clear_undo_history()
		_edit.set_caret_line(0)
		_edit.set_caret_column(0)
		_refresh_preview()


func focus_editor() -> void:
	if _view == "rich":
		_rich.grab_focus()
	else:
		_edit.grab_focus()


## Emit pending text_changed immediately (call before switching the edited document).
func flush() -> void:
	_flush()


func _apply_view() -> void:
	var rich := _view == "rich"
	_rich.visible = rich
	_split.visible = not rich
	_edit.visible = _mode != "preview"
	(_preview.get_parent() as Control).visible = _mode != "edit"
	(_view_buttons[_view] as Button).button_pressed = true
	(_mode_buttons[_mode] as Button).button_pressed = true
	if _mode_fold.is_expanded() == rich:
		_mode_fold.expanded = not rich
	_refresh_preview()
	_sync_toolbar()


func _on_view_pressed(view: String) -> void:
	var had_focus := _focus_inside()
	set_view(view, true)
	if had_focus:
		focus_editor()


func _on_setting_changed(key: String) -> void:
	if key == SETTING:
		set_view(str(App.get_setting(SETTING, "rich")))


func _focus_inside() -> bool:
	if not is_inside_tree():
		return false
	var f := get_viewport().gui_get_focus_owner()
	return f != null and (f == _rich or f == _edit)


func _sync_toolbar() -> void:
	var st: Dictionary = _rich.get_format_state() if _view == "rich" else {}
	var block := str(st.get("block", ""))
	var on := {
		"bold": st.get("bold", false), "italic": st.get("italic", false), "strike": st.get("strike", false),
		"code": st.get("code", false), "link": st.get("link", false),
		"h1": block == "h1", "h2": block == "h2", "h3": block == "h3",
		"bullet": block == "bullet", "number": block == "number", "task": block == "task",
		"quote": block == "quote", "codeblock": block == "code", "table": block == "table",
	}
	for id: String in _format_buttons:
		(_format_buttons[id] as Button).set_pressed_no_signal(bool(on.get(id, false)))

# ---------------------------------------------------------------- change tracking

func _on_edit_changed() -> void:
	_dirty = true
	_debounce.start()
	if _view == "markdown" and _mode != "edit":
		if _edit.text.length() <= LIVE_PREVIEW:
			_refresh_preview()
		else:
			_preview_timer.start()


func _flush() -> void:
	_debounce.stop()
	if not _preview_timer.is_stopped():
		_refresh_preview()
	if _dirty:
		_dirty = false
		_last_synced = text
		text_changed.emit(_last_synced)


func _refresh_preview() -> void:
	if _preview_timer != null:
		_preview_timer.stop()
	if _preview == null or _view != "markdown" or _mode == "edit":
		return
	var bb := Markdown.to_bbcode(_edit.text, {"base_dir": base_dir, "images": "async"})
	_preview.text = TermLinker.linkify_bbcode(bb, {"place": term_place}) if not term_place.is_empty() else bb

# ---------------------------------------------------------------- toolbar actions

func _on_format(id: String) -> void:
	if not _editable:
		_sync_toolbar()
		return
	if id == "image":
		_image_button_menu()
		return
	if _view == "rich":
		_rich.grab_focus()
		_rich.apply(id)
		_sync_toolbar()
		return
	match id:
		"bold":
			_wrap("**", "**")
		"italic":
			_wrap("*", "*")
		"strike":
			_wrap("~~", "~~")
		"code":
			_wrap("`", "`")
		"h1":
			_prefix("# ")
		"h2":
			_prefix("## ")
		"h3":
			_prefix("### ")
		"bullet":
			_prefix("- ")
		"number":
			_prefix("1. ")
		"task":
			_prefix("- [ ] ")
		"quote":
			_prefix("> ")
		"codeblock":
			_wrap("```\n", "\n```")
		"link":
			_wrap("[", "](https://)")
		"rule":
			_insert("\n---\n")
		"table":
			_insert("\n" + RichTable.make(3, 2, [tr("Column"), tr("Column"), tr("Column")]) + "\n")
	_sync_toolbar()


func _on_edit_input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and UI.is_cmd_key(e, KEY_V) and _paste_images():
		_edit.accept_event()
		return
	if e is InputEventKey and e.pressed and UI.cmd_pressed(e):
		if e.keycode == KEY_B:
			_wrap("**", "**")
			_edit.accept_event()
		elif e.keycode == KEY_I:
			_wrap("*", "*")
			_edit.accept_event()


func _wrap(before: String, after: String) -> void:
	if not _edit.editable:
		return
	var sel := _edit.get_selected_text()
	_edit.insert_text_at_caret(before + sel + after)
	if sel.is_empty():
		_edit.set_caret_column(_edit.get_caret_column() - after.length())
	_edit.grab_focus()
	_on_edit_changed()


func _prefix(p: String) -> void:
	if not _edit.editable:
		return
	var from := _edit.get_selection_from_line() if _edit.has_selection() else _edit.get_caret_line()
	var to := _edit.get_selection_to_line() if _edit.has_selection() else _edit.get_caret_line()
	for ln in range(from, to + 1):
		var cur := _edit.get_line(ln)
		_edit.set_line(ln, cur.substr(p.length()) if cur.begins_with(p) else p + cur)
	_edit.grab_focus()
	_on_edit_changed()


func _insert(t: String) -> void:
	if not _edit.editable:
		return
	_edit.insert_text_at_caret(t)
	_edit.grab_focus()
	_on_edit_changed()


# ---------------------------------------------------------------- pictures (notesimg, wave 9)

# ---------------------------------------------------------------- things of the app dropped into the text

func _takes_drop(data: Variant) -> bool:
	return (_rich.editable if _view == "rich" else _edit.editable) and (not DragData.markdown(data).is_empty() or _drop_picture(data))


func _drop_picture(data: Variant) -> bool:
	return can_add_images() and not str(DragData.handout_of(data, true).get("asset_id", "")).is_empty()


## An entry becomes a link where it is dropped, a picture a picture, a generator result its text.
func _drop_plan(at: Vector2, data: Variant, c: Control) -> Dictionary:
	if c == _rich:
		_rich.caret_to(at)
	else:
		var lc := _edit.get_line_column_at_pos(Vector2i(at))
		_edit.set_caret_line(lc.y)
		_edit.set_caret_column(lc.x)
	if _drop_picture(data):
		var asset := str(DragData.handout_of(data, true)["asset_id"])
		return {"ok": true, "text": I18n.t("Picture here"), "run": func() -> void:
			insert_library_item(Library.get_item(asset), _rich.insert_index_at(at) if c == _rich else -1)}
	var md := DragData.markdown(data)
	var text := I18n.t("The text goes here") if DragData.type_of(data) == "dmc_gen" else I18n.t("Link here")
	return {"ok": true, "text": text, "run": func() -> void:
		if c == _rich:
			_rich.grab_focus()
			_rich.insert_markdown(md)
		else:
			_insert(md)}


## The note this editor edits ({} = none): pictures are stored in its attachment folder and resolved like
## Notes.resolve_attachment (relative links, Obsidian embeds). Also sets base_dir. Call again after the note
## file moved (path changed).
func set_note(note: Dictionary) -> void:
	_note = {}
	if not note.is_empty():
		for k in ["id", "path", "campaign", "folder", "player_visible", "title"]:
			if note.has(k):
				_note[k] = note[k]
	base_dir = Notes.note_dir(_note) if not _note.is_empty() else ""
	if _note.is_empty():
		_rich.image_resolver = Callable()
	else:
		_rich.image_resolver = _resolve_image
	_image_btn.visible = can_add_images()
	_rich._invalidate_images()
	_refresh_preview()


func get_note() -> Dictionary:
	return _note


## True when pictures can be inserted (a note is attached and the editor is editable).
func can_add_images() -> bool:
	return not _note.is_empty() and not str(_note.get("path", "")).is_empty() and _editable


func _resolve_image(target: String, wiki: bool) -> String:
	return Notes.resolve_attachment(_note, target, wiki)


## RichImage finished a decode: the Markdown preview shows it now.
func _rich_image_loaded(_path: String) -> void:
	if _view == "markdown" and _mode != "edit" and is_visible_in_tree():
		_refresh_preview()


func _image_button_menu() -> void:
	UI.context_menu(self, [
		[tr("Picture from a file …"), "file-image", pick_image_files],
		[tr("Picture from the library …"), "library", pick_library_image],
	])


## File dialog (pictures, several at once) -> stored and inserted at the caret.
func pick_image_files() -> void:
	if not can_add_images():
		return
	UI.pick_file(self, func(paths: PackedStringArray) -> void:
		add_images(Array(paths)), "open_many", ["*.png,*.jpg,*.jpeg,*.webp,*.gif,*.svg,*.bmp,*.tga;" + tr("Pictures")], tr("Insert pictures"))


## Library picker (images and handouts): the chosen file is COPIED into the attachment folder.
func pick_library_image() -> void:
	if not can_add_images():
		return
	AssetPicker.pick(self, {"kind": ["image", "handout"]}, func(item: Dictionary) -> void:
		insert_library_item(item), tr("Insert a picture from the library"))


## Copies the picture of a library item into the attachment folder and inserts it. -> false if it has no picture.
func insert_library_item(item: Dictionary, at: int = -1) -> bool:
	var path := Library.file_path(str(item.get("id", "")))
	if path.is_empty() or not Notes.IMAGE_EXTS.has(path.get_extension().to_lower()):
		App.toast(tr("This library entry has no picture file."), "warning")
		return false
	add_images([{"src": path, "name": str(item.get("name", path.get_file().get_basename())) + "." + path.get_extension()}], at)
	return true


## Pictures dropped from Finder at `global_pos` (screen of this window): inserted where they were dropped.
## -> true when the drop was taken (it held pictures and a note is attached).
func drop_files(files: PackedStringArray, global_pos: Vector2) -> bool:
	if not can_add_images() or not is_visible_in_tree():
		return false
	var pics: Array = []
	for f in files:
		if Notes.IMAGE_EXTS.has(f.get_extension().to_lower()):
			pics.append(f)
	if pics.is_empty():
		return false
	var at := -1
	if _view == "rich" and _rich.get_global_rect().has_point(global_pos):
		at = _rich.insert_index_at(global_pos - _rich.get_global_rect().position)
	add_images(pics, at)
	return true


## True when `global_pos` lies over the text area of this editor.
func has_point(global_pos: Vector2) -> bool:
	var c: Control = _rich if _view == "rich" else (_split as Control)
	return c.is_visible_in_tree() and c.get_global_rect().has_point(global_pos)


## Store pictures (worker thread) and insert them in order at block index `at` (-1 = at the caret).
## sources: file paths | Image | {src: path|Image|PackedByteArray, name: String}. Very large pictures
## (> 20 MB or > 8192 px) ask whether to shrink them first. -> immediately; `images_added` when done.
signal images_added(links: PackedStringArray)

func add_images(sources: Array, at: int = -1) -> void:
	_start_images(sources, {"at": at})


## add_images() with job options: at (block index), replace (RichBlock whose picture is replaced by the first
## stored source — "Replace …", same worker / large-picture path as an insertion).
func _start_images(sources: Array, opts: Dictionary) -> void:
	if not can_add_images() or sources.is_empty():
		return
	var list: Array = []
	for src in sources:
		list.append(src if src is Dictionary else {"src": src, "name": (src as String).get_file() if src is String else "pasted-image.png"})
	var job := {"sources": list, "at": int(opts.get("at", -1)), "note": _note.duplicate(), "view": _view, "replace": opts.get("replace")}
	var wr: WeakRef = weakref(self)
	Store.spawn(func() -> void:
		var infos: Array = []
		for s: Dictionary in list:
			var info := Notes.image_source_info(s["src"], str(s["name"]))
			info.erase("bytes")
			infos.append(info)
		var me: Object = wr.get_ref()
		if me != null:
			me.call_deferred("_images_checked", job, infos), "check pictures")


func _images_checked(job: Dictionary, infos: Array) -> void:
	var ok: Array = []
	var large: Array = []
	for k in infos.size():
		var info: Dictionary = infos[k]
		var src: Dictionary = job["sources"][k]
		if not bool(info["ok"]):
			App.toast("%s: %s" % [str(src["name"]), I18n.t(str(info["error"]))], "warning")
			continue
		ok.append(src)
		if bool(info["large"]):
			large.append("%s (%s, %d × %d px)" % [str(src["name"]), String.humanize_size(int(info["size"])), int(info["w"]), int(info["h"])])
	if ok.is_empty():
		return
	job["sources"] = ok
	if large.is_empty():
		_store_images(job, false)
		return
	var text := tr("Very large pictures make notes slow to open and to sync:") + "\n" + "\n".join(PackedStringArray(large)) + "\n\n" + \
		tr("Shrink them to at most %d px (the longer side)? GIF and SVG files stay as they are.") % Notes.ATTACH_SHRINK_SIDE
	var label := UI.paragraph(text)
	label.custom_minimum_size.x = UI.s(420)
	var dlg := UI.dialog(self, tr("Large picture"), label, func() -> void: _store_images(job, true), tr("Shrink"), 460)
	dlg.add_button(tr("Keep original"), false, "keep")
	dlg.custom_action.connect(func(action: StringName) -> void:
		if action == &"keep":
			dlg.hide()
			dlg.queue_free()
			_store_images(job, false))


func _store_images(job: Dictionary, shrink: bool) -> void:
	var wr: WeakRef = weakref(self)
	Store.spawn(func() -> void:
		var results: Array = []
		for s: Dictionary in job["sources"]:
			results.append(Notes.add_attachment_ex(job["note"], s["src"], str(s["name"]), {"shrink": shrink}))
		var me: Object = wr.get_ref()
		if me != null:
			me.call_deferred("_images_stored", job, results), "store pictures")


func _images_stored(job: Dictionary, results: Array) -> void:
	var job_note: Dictionary = job["note"]
	var links := PackedStringArray()
	var stored: Array = []
	for r: Dictionary in results:
		if not bool(r["ok"]):
			App.toast(I18n.t(str(r["error"])), "error")
			continue
		links.append(str(r["link"]))
		stored.append(r)
	if stored.is_empty():
		return
	# notesimg-fix: the pictures belong to the note they were dropped / pasted into. When the editor shows
	# another note by now (the user switched notes while they were stored), they go into THAT note's file.
	if str(_note.get("id", "")) != str(job_note.get("id", "")):
		_append_to_note_file(job_note, stored, job.get("replace") != null)
		images_added.emit(links)
		return
	if job.get("replace") is RichBlock:
		_finish_replace(job["replace"] as RichBlock, stored[0], job_note)
		images_added.emit(links)
		return
	var at := int(job["at"])
	var md := ""
	for r: Dictionary in stored:
		var link := _link_here(str(r["link"]), job_note)
		if _view == "rich":
			var bi := _rich.insert_image(link, "", at)
			if at >= 0 and bi >= 0:
				at = bi + 1
		else:
			md += "\n![](%s)\n" % link
	if _view == "markdown" and not md.is_empty():
		_insert(md)
	else:
		_rich.grab_focus()
	App.toast(tr("Picture added.") if links.size() == 1 else tr("%d pictures added.") % links.size(), "success")
	images_added.emit(links)


## `link` was made relative to the note as it was when the job started; if that note moved since (other folder,
## other notes root), the link is re-pointed — across roots the picture is copied into the new root's attachments.
func _link_here(link: String, job_note: Dictionary) -> String:
	return _relink(link, str(job_note.get("path", "")), str(_note.get("path", "")))


static func _relink(link: String, old_path: String, new_path: String) -> String:
	if old_path.is_empty() or new_path.is_empty() or old_path == new_path:
		return link
	var md := Notes.relocate_attachments("![](%s)" % link, old_path, new_path)
	var refs := Notes.parse_image_refs(md)
	return str(refs[0]["target"]) if not refs.is_empty() else link


## Pictures stored for a note that is no longer open in this editor: appended to the end of that note's file
## (a replacement cannot find its block any more, so its picture is appended as well).
func _append_to_note_file(job_note: Dictionary, stored: Array, was_replace: bool) -> void:
	var n: Dictionary = Notes.get_note(str(job_note.get("id", ""))) if not str(job_note.get("id", "")).is_empty() else {}
	if n.is_empty():
		App.toast(tr("The note was closed or deleted before the picture was stored – it was not inserted."), "warning")
		return
	var body := str(n.get("body", "")).rstrip("\n")
	for r: Dictionary in stored:
		body += "\n\n![](%s)" % _relink(str(r["link"]), str(job_note.get("path", "")), str(n.get("path", "")))
	n["body"] = body.lstrip("\n") + "\n"
	Notes.save_note(n)
	var title := str(n.get("title", ""))
	if was_replace:
		App.toast(tr("The new picture was added to the end of “%s” (another note was opened meanwhile).") % title, "info")
	else:
		App.toast(tr("Picture added to the end of “%s”.") % title if stored.size() == 1 else tr("%d pictures added to the end of “%s”.") % [stored.size(), title], "success")


## Cmd+V: picture files named on the clipboard, files copied in Finder, or a clipboard picture (screenshot).
## Text (also an app's Markdown that comes with a picture) is pasted as text. -> true when handled here.
func _paste_images() -> bool:
	if not can_add_images():
		return false
	var text := DisplayServer.clipboard_get()
	var paths := NoteImages.image_paths_in_text(text)
	if not paths.is_empty():
		add_images(Array(paths))
		return true
	if App.is_headless():
		return false
	if OS.get_name() == "Windows" and text.is_empty() and not DisplayServer.clipboard_has_image():
		var me_ref: WeakRef = weakref(self)           # files copied in the Explorer: the clipboard has neither text nor picture
		NoteImages.clipboard_files(func(found: PackedStringArray) -> void:
			var pics := Array(found).filter(func(f: String) -> bool: return Notes.IMAGE_EXTS.has(f.get_extension().to_lower()))
			if me_ref.get_ref() != null and not pics.is_empty():
				(me_ref.get_ref() as Object).call("add_images", pics))
		return true
	if not DisplayServer.clipboard_has_image():
		return false
	if NoteImages.looks_like_copied_file_name(text):
		var wr: WeakRef = weakref(self)
		NoteImages.clipboard_files(func(found: PackedStringArray) -> void:
			var me: Object = wr.get_ref()
			if me == null:
				return
			if found.is_empty():
				me.call("_paste_clipboard_picture")
			else:
				me.call("add_images", Array(found)))
		return true
	if not text.strip_edges().is_empty():
		return false
	_paste_clipboard_picture()
	return true


func _paste_clipboard_picture() -> void:
	var img := DisplayServer.clipboard_get_image()
	if img == null or img.is_empty():
		App.toast(tr("The clipboard holds no picture."), "warning")
		return
	add_images([{"src": img, "name": "pasted-image.png"}])


## Context menu of a picture in the rich view.
func _image_menu(bi: int) -> Array:
	var path := _rich.image_path(bi)
	var caption := _rich.document.blocks[bi].alt
	var items: Array = []
	if not path.is_empty():
		items.append([tr("Show on TV"), "tv", func() -> void: NoteImages.show_on_tv(self, path, caption, _note)])
		items.append(null)
		items.append([tr("Show in Finder"), "folder-open", func() -> void: UI.reveal(path)])
		items.append([tr("Copy"), "copy", func() -> void: NoteImages.copy_image(path, _rich.image_markdown(bi))])
	else:
		items.append([tr("Copy"), "copy", func() -> void: DisplayServer.clipboard_set(_rich.image_markdown(bi))])
	if _editable:
		items.append([tr("Edit caption …"), "pencil", func() -> void: _rich.edit_image(bi)])
		if can_add_images():
			items.append([tr("Replace …"), "file-image", func() -> void: _replace_image(bi)])
		items.append(null)
		items.append([tr("Remove"), "trash-2", func() -> void: _rich.remove_image(bi)])
	return items


## Replace the picture of block `bi` by another file (caption and width stay; the old file stays in the
## attachment folder until "Clean up unused pictures"). Stored on a worker thread like an insertion, with the
## same "Large picture" question.
func _replace_image(bi: int) -> void:
	var blk := _rich.document.blocks[bi]
	UI.pick_file(self, func(path: String) -> void:
		replace_image_file(blk, path), "open", ["*.png,*.jpg,*.jpeg,*.webp,*.gif,*.svg,*.bmp,*.tga;" + tr("Pictures")], tr("Replace picture"))


## Replaces the picture of the image block `blk` (a RichBlock of the rich view) by the file `path`
## (worker thread; asks first for very large pictures). Nothing happens when the block is gone by then.
func replace_image_file(blk: RichBlock, path: String) -> void:
	_start_images([{"src": path, "name": path.get_file()}], {"replace": blk})


func _finish_replace(blk: RichBlock, r: Dictionary, job_note: Dictionary) -> void:
	var bi := _rich.document.blocks.find(blk)
	if bi < 0:
		App.toast(tr("The picture was removed meanwhile – nothing was replaced."), "warning")
		return
	var link := _link_here(str(r["link"]), job_note)
	var target := link if blk.mark != "w" else str(r["file"])
	_rich.document.set_image(bi, target, blk.alt)
	_rich.scroll_to_caret()
	App.toast(tr("Picture replaced."), "success")


## The theme's bold / italic SYSTEM fonts can resolve to the regular face (depends on the fonts installed — on this
## Mac "Inter"/"SF Pro Text" at weight 650 gave the regular face), so [b] / [i] in a RichTextLabel looked like plain
## text. Same remedy as the rich editor: synthesise the missing style (embolden / slant) as a font override on the
## label. Idempotent; any RichTextLabel may use it.
static func ensure_styles(label: RichTextLabel) -> void:
	if label == null or not label.is_inside_tree():
		return
	var ts := TextServerManager.get_primary_interface()
	var regular := label.get_theme_font("normal_font")
	var base_weight := _weight(ts, regular)
	var names := ["", "bold_font", "italics_font", "bold_italics_font"]
	for k in range(1, 4):
		var want_bold := (k & 1) != 0
		var want_italic := (k & 2) != 0
		if label.has_theme_font_override(names[k]):
			continue
		var f := label.get_theme_font(names[k])
		var has_bold := _weight(ts, f) > base_weight + 50
		var rids := f.get_rids()
		var has_italic := not rids.is_empty() and (ts.font_get_style(rids[0]) & TextServer.FONT_ITALIC) != 0
		if (want_bold and not has_bold) or (want_italic and not has_italic):
			var fv := FontVariation.new()
			fv.base_font = f
			if want_bold and not has_bold:
				fv.variation_embolden = 0.55
			if want_italic and not has_italic:
				fv.variation_transform = Transform2D(Vector2(1.0, 0.0), Vector2(0.2, 1.0), Vector2.ZERO)
			label.add_theme_font_override(names[k], fv)


static func _weight(ts: TextServer, f: Font) -> int:
	var rids: Array = f.get_rids() if f != null else []
	return ts.font_get_weight(rids[0]) if not rids.is_empty() else 400
