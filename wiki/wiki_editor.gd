class_name WikiEditor
extends VBoxContainer
## Editing a wiki page inside the wiki: title, tags, picture, the wiki part (fields, what the players know, connections)
## and the text with the shared editor. Saves by itself (shortly after each change) and when it is left (flush()).

signal open_page(id: String)
signal saved

const SAVE_DELAY := 0.6

var note: Dictionary = {}
var _title: LineEdit
var _tags: LineEdit
var _pic_label: Label
var _pic_remove: Button
var _panel: WikiPagePanel
var _md: MarkdownEditor
var _timer: Timer
var _loading := false
var _dirty := false


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = SAVE_DELAY
	_timer.timeout.connect(save_now)
	add_child(_timer)
	_title = UI.line_edit(tr("Title"))
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.add_theme_font_size_override("font_size", UI.s(20))
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_changed.connect(func(_t: String) -> void: _mark())
	_title.text_submitted.connect(func(_t: String) -> void: save_now())
	_tags = UI.line_edit(tr("Tags, separated by commas"))
	_tags.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tags.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tags.text_changed.connect(func(_t: String) -> void: _mark())
	_pic_label = UI.muted("")
	_pic_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_pic_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_pic_label.custom_minimum_size.x = UI.s(80)
	var pic_btn := UI.button(tr("Picture …"), "image-plus", _picture_menu, "", tr("A picture for the info box of the page"))
	_pic_remove = UI.icon_button("x", tr("Remove the picture"), func() -> void:
		Wiki.set_field(note, "image", "", false)
		_mark()
		_show_picture(), 14)
	add_child(_title)
	add_child(UI.hbox([UI.icon_rect("tags", 15, AppTheme.MUTED), _tags, UI.sep(true), pic_btn, _pic_label, _pic_remove], 8))
	_panel = WikiPagePanel.new()
	_panel.in_wiki = true
	_panel.edited.connect(_mark)
	_panel.open_page.connect(func(id: String) -> void: open_page.emit(id))
	_panel.insert_text.connect(_append)
	add_child(_panel)
	_md = MarkdownEditor.new()
	_md.term_place = "wiki"
	_md.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_md.custom_minimum_size.y = UI.s(440)
	_md.text_changed.connect(func(t: String) -> void:
		if not _loading and t != str(note.get("body", "")):
			_mark())
	_md.link_clicked.connect(func(meta: String) -> void:
		if meta.begins_with("note:"):
			var pid := Wiki.find(Wiki.world_id_of(note), meta.trim_prefix("note:"))
			if not pid.is_empty():
				open_page.emit(pid))
	add_child(_md)


## Edit `n` (a full note with body). Pending edits of the page before are saved first.
func edit(n: Dictionary) -> void:
	flush()
	_loading = true
	note = n
	_dirty = false
	_title.text = str(n.get("title", ""))
	_tags.text = ", ".join(PackedStringArray((n.get("tags", []) as Array).map(func(t: Variant) -> String: return str(t))))
	_md.set_note(n)
	_md.load_text(str(n.get("body", "")))
	_panel.show_note(note)
	_show_picture()
	_loading = false


func focus_title_if_new() -> void:
	if str(note.get("body", "")).strip_edges().is_empty() or str(note.get("title", "")) == I18n.t("New page"):
		_title.grab_focus.call_deferred()
		_title.select_all.call_deferred()


func _show_picture() -> void:
	var v := str(Wiki.field(note, "image"))
	_pic_label.text = v.get_file() if not v.is_empty() else ""
	_pic_label.tooltip_text = v
	_pic_remove.visible = not v.is_empty()


func _picture_menu() -> void:
	UI.context_menu(self, [
		[tr("Picture from a file …"), "file-image", func() -> void:
			UI.pick_file(self, func(paths: PackedStringArray) -> void:
				if not paths.is_empty():
					_take_picture(paths[0]), "open", ["*.png,*.jpg,*.jpeg,*.webp,*.gif,*.svg,*.bmp,*.tga;" + tr("Pictures")], tr("Picture of the page"))],
		[tr("Picture from the library …"), "library", func() -> void:
			AssetPicker.pick(self, {"kind": ["image", "handout"]}, func(item: Dictionary) -> void:
				var path := Library.file_path(str(item.get("id", "")))
				if path.is_empty() or not Notes.IMAGE_EXTS.has(path.get_extension().to_lower()):
					App.toast(tr("This library entry has no picture file."), "warning")
				else:
					_take_picture(path), tr("Picture of the page"))],
	])


func _take_picture(path: String) -> void:
	flush()
	if not Wiki.set_image(note, path):
		App.toast(tr("The picture could not be stored."), "warning")
		return
	note["mtime"] = Notes.get_note(str(note["id"])).get("mtime", 0)
	_show_picture()
	saved.emit()


func _append(text: String) -> void:
	_md.flush()
	var body := _md.text.rstrip("\n ")
	_md.load_text((body + "\n" if not body.is_empty() else "") + text.lstrip("\n"))
	_mark()
	save_now()
	_md.focus_editor()


func _mark() -> void:
	if _loading or note.is_empty():
		return
	_dirty = true
	_timer.start()


## Write pending edits now.
func flush() -> void:
	if note.is_empty():
		return
	_md.flush()
	if _dirty or _md.text != str(note.get("body", "")):
		save_now()


func save_now() -> void:
	_timer.stop()
	if note.is_empty() or not Notes.has_note(str(note["id"])):
		return
	_dirty = false
	var wid := Wiki.world_id_of(note)
	var t := _title.text.strip_edges()
	if t.is_empty():
		t = str(note["title"])
	if t != str(note["title"]):
		t = Wiki.unique_title(wid, t, str(note["id"]))
	note["title"] = t
	var tags: Array = []
	for part in _tags.text.split(",", false):
		var tag := part.strip_edges().trim_prefix("#").strip_edges()
		if not tag.is_empty() and not tags.has(tag):
			tags.append(tag)
	note["tags"] = tags
	note["body"] = _md.text
	var disk := Notes.get_note(str(note["id"]))
	if not disk.is_empty() and not FileAccess.file_exists(str(note.get("path", ""))):
		note["path"] = disk["path"]
		note["folder"] = disk.get("folder", "")
	NotesOps.save(note)
	saved.emit()
