class_name RichEditor
extends Control
## WYSIWYG rich-text editor for Markdown documents (Godot has no editable rich text control).
##
##   var ed := RichEditor.new()
##   ed.base_dir = note_path.get_base_dir()          # resolves relative image paths
##   ed.set_markdown("# Title\n\nSome **bold** text with a [[Wiki link]].")
##   ed.text_changed.connect(func(): save(ed.get_markdown()))      # every edit — debounce yourself
##   ed.link_clicked.connect(func(meta): ...)        # Cmd+click: "note:<title>" for wiki-links, else URL
##   ed.format_changed.connect(func(): update_toolbar(ed.get_format_state()))
##   ed.apply("bold")                                # toolbar actions, see ACTIONS
##
## Model: RichDocument (blocks + selection + undo), Markdown layer: RichMarkdown. This control only
## shapes (TextParagraph per block, cached on the block), draws the visible blocks and maps input
## to document operations. The caret blinks on its own overlay so blinking never redraws the text.

signal text_changed
signal link_clicked(meta: String)
## Caret, selection or formatting at the caret changed (at most once per frame).
signal format_changed
## Sees every key first (the slash menu, links/link_slash.gd): true = used, the editor does nothing with it.
const GM_TINT := Color("#d4a44c")
var key_filter := Callable()
## A character was typed (after it is in the document).
signal typed(ch: String)

## notesimg (wave 9) — hooks a host (MarkdownEditor) sets to give images a home; all optional:
##   image_resolver.call(target: String, wiki: bool) -> String      absolute file of an image link ("" = none)
##   image_menu_provider.call(block_index: int) -> Array            context-menu items for an image block
##                                                                   ([label, icon, Callable] / null, UI.context_menu)
##   paste_handler.call() -> bool                                    Cmd+V: true = the host pasted (pictures)
var image_resolver: Callable
var image_menu_provider: Callable
var paste_handler: Callable

const ACTIONS := ["bold", "italic", "strike", "code", "h1", "h2", "h3", "paragraph", "bullet", "number", "task",
	"quote", "codeblock", "link", "rule", "table", "undo", "redo"]

## Directory used to resolve relative image paths.
var base_dir := "":
	set(value):
		base_dir = value
		_invalidate_images()
## Shown while the document is empty.
var placeholder := "":
	set(value):
		placeholder = value
		queue_redraw()
var editable := true:
	set(value):
		editable = value
		_reset_blink()
## true: the control grows with its content (put it into a ScrollContainer); false: own scrollbar.
var fit_content := false:
	set(value):
		fit_content = value
		_relayout_all()

var document := RichDocument.new()


class Lay extends RefCounted:
	var tp: TextParagraph
	var w := -1.0
	var h := 0.0
	## Full block height computed by _ensure (padding / picture / table included); -1 = not laid out yet.
	var block_h := -1.0
	var starts := PackedInt32Array()
	var ends := PackedInt32Array()
	var tops := PackedFloat32Array()
	var heights := PackedFloat32Array()
	var colored := false
	var tex: Texture2D
	var tex_size := Vector2.ZERO
	## IMAGE: resolved file ("" = remote / not found), RichImage state, caption height below the picture.
	var img_path := ""
	var img_state := ""
	var cap_h := 0.0
	## TABLE block (wave 12): laid out as a grid.
	var table_mode := false
	## rows -> cells {blk: RichBlock (the cell's text as a paragraph; header bold), lay: Lay, start: int (offset in the table)}
	var cells: Array = []
	var col_x := PackedFloat32Array()
	var col_w := PackedFloat32Array()
	var row_y := PackedFloat32Array()
	var row_h := PackedFloat32Array()


# metrics (device px)
var _pad := Vector2(14, 10)
var _line_gap := 3.0
var _font_size := 14
var _fonts: Array[Font] = []          # regular, bold, italic, bold italic, mono
var _ts: TextServer

var _ys := PackedFloat32Array()
var _hs := PackedFloat32Array()
var _ys_dirty := 0
var _total_h := 0.0
var _content_w := 0.0
var _lazy_cursor := -1
var _scroll := 0.0
var _vbar: VScrollBar
var _caret_layer: Control
var _blink: Timer
var _caret_on := true
var _pref_x := -1.0
var _dragging := false
var _click_count := 0
var _click_time := 0
var _click_pos := Vector2.ZERO
var _had_selection := false
var _format_pending := false
var _ime_text := ""
var _code_sb: StyleBoxFlat
var _raw_sb: StyleBoxFlat
var _bg_sb: StyleBoxFlat
var _frame_sb: StyleBoxFlat
var _frame_focus_sb: StyleBoxFlat
var _thead_sb: StyleBoxFlat
var _cell_focus_sb: StyleBoxFlat
var _table_frame_sb: StyleBoxFlat
var _outer: ScrollContainer

## Image block being dragged to another place: {bi, start: Vector2, active: bool, to: int} ({} = none).
var _img_drag: Dictionary = {}
## "Edit as Markdown" block the caret left: turned back into a table at the end of the frame (null = none).
var _restore_ref: RichBlock = null


func _init() -> void:
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	mouse_default_cursor_shape = Control.CURSOR_IBEAM
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = UI.sv(160, 80)
	_ts = TextServerManager.get_primary_interface()
	_pad = UI.sv(14, 10)
	_line_gap = UI.s(3)
	_code_sb = AppTheme.sb(AppTheme.SURFACE2, 6, AppTheme.BORDER, 1, 0, 0)
	_raw_sb = AppTheme.sb(AppTheme.SURFACE, 6, AppTheme.BORDER, 1, 0, 0)
	_bg_sb = AppTheme.sb(AppTheme.BG, 8, AppTheme.BORDER, 1, 0, 0)
	_frame_sb = AppTheme.sb(AppTheme.BG, 8, AppTheme.BORDER, 1, 0, 0)
	_frame_sb.draw_center = false
	_frame_focus_sb = AppTheme.sb(AppTheme.BG, 8, AppTheme.ACCENT_DIM, 1, 0, 0)
	_frame_focus_sb.draw_center = false
	_thead_sb = AppTheme.sb(AppTheme.SURFACE2, 6, AppTheme.SURFACE2, 0, 0, 0)
	_thead_sb.corner_radius_bottom_left = 0
	_thead_sb.corner_radius_bottom_right = 0
	_cell_focus_sb = AppTheme.sb(Color.TRANSPARENT, 2, AppTheme.ACCENT_DIM, 2, 0, 0)
	_cell_focus_sb.draw_center = false
	_table_frame_sb = AppTheme.sb(Color.TRANSPARENT, 6, AppTheme.BORDER.lightened(0.1), 1, 0, 0)
	_table_frame_sb.draw_center = false
	_vbar = VScrollBar.new()
	_vbar.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	_vbar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_vbar.mouse_default_cursor_shape = Control.CURSOR_ARROW
	_vbar.value_changed.connect(_on_vbar)
	_vbar.visible = false
	add_child(_vbar)
	_caret_layer = Control.new()
	_caret_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caret_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_caret_layer.draw.connect(_draw_caret)
	add_child(_caret_layer)
	_blink = Timer.new()
	_blink.wait_time = 0.55
	_blink.timeout.connect(_on_blink)
	add_child(_blink)
	document.changed.connect(_on_doc_changed)
	document.selection_changed.connect(_on_selection_changed)
	set_process(false)
	_load_fonts()
	_on_doc_changed(0, 0, document.blocks.size())

# ====================================================================== public API

## Load a Markdown document (fresh undo history, caret at the start, no text_changed).
func set_markdown(md: String) -> void:
	_scroll = 0.0
	document.set_markdown(md)


## Markdown of the document; byte-identical to the loaded text while nothing was edited.
func get_markdown() -> String:
	return document.get_markdown()


func is_modified() -> bool:
	return document.modified


## {bold, italic, strike, code, link: bool, href: String, block: String} at the caret / selection.
func get_format_state() -> Dictionary:
	return document.format_state()


## Run a formatting / editing action (see ACTIONS).
func apply(action: String) -> void:
	if not editable:
		return
	match action:
		"bold":
			document.toggle_style(RichBlock.BOLD)
		"italic":
			document.toggle_style(RichBlock.ITALIC)
		"strike":
			document.toggle_style(RichBlock.STRIKE)
		"code":
			document.toggle_style(RichBlock.CODE_SPAN)
		"h1":
			document.set_block(RichBlock.H, 1)
		"h2":
			document.set_block(RichBlock.H, 2)
		"h3":
			document.set_block(RichBlock.H, 3)
		"paragraph":
			document.set_block(RichBlock.P)
		"bullet":
			document.set_block(RichBlock.LI, 0, RichBlock.BULLET)
		"number":
			document.set_block(RichBlock.LI, 0, RichBlock.NUMBER)
		"task":
			document.set_block(RichBlock.LI, 0, RichBlock.TASK)
		"quote":
			document.set_block(RichBlock.QUOTE)
		"codeblock":
			document.set_block(RichBlock.CODE)
		"link":
			edit_link()
			return
		"rule":
			document.insert_rule()
		"table":
			# wave 12: a real table (3 columns, header + 2 rows); the first header cell's text is selected
			document.insert_table(3, 2, [tr("Column"), tr("Column"), tr("Column")])
		"undo":
			document.undo()
		"redo":
			document.redo()
	_after_action()


func undo() -> void:
	apply("undo")


func redo() -> void:
	apply("redo")


func select_all() -> void:
	document.select_all()


func copy() -> void:
	if document.has_selection():
		DisplayServer.clipboard_set(document.selection_markdown())
	elif document.blocks[document.caret.x].type == RichBlock.IMAGE:
		DisplayServer.clipboard_set(image_markdown(document.caret.x))


func cut() -> void:
	if document.has_selection() and editable:
		copy()
		document.delete_selection()
		_after_action()


func paste() -> void:
	if not editable:
		return
	if paste_handler.is_valid() and bool(paste_handler.call()):
		return
	insert_markdown(DisplayServer.clipboard_get())

# ====================================================================== images (notesimg, wave 9)

## Insert an image block (see RichDocument.insert_image; at = insertion index, -1 = after the caret's block).
## -> index of the new block.
func insert_image(target: String, alt: String = "", at: int = -1, wiki: bool = false) -> int:
	if not editable:
		return -1
	var bi := document.insert_image(target, alt, at, wiki)
	_after_action()
	return bi


## Insertion index (0..blocks) for something dropped at `local` (control coordinates): before the block under
## the point when the point lies in its upper half, after it otherwise.
func insert_index_at(local: Vector2) -> int:
	if document.blocks.is_empty():
		return 0
	var pt := _to_content(local)
	if pt.y <= 0.0:
		return 0
	_fix_ys()
	if pt.y >= _total_h:
		return document.blocks.size()
	var bi := _block_at_y(pt.y)
	return bi if pt.y < _ys[bi] + _hs[bi] * 0.5 else bi + 1


## Index of the image block under `local` (control coordinates), -1 if none.
func image_block_at(local: Vector2) -> int:
	if document.blocks.is_empty() or _content_w <= 0.0:
		return -1
	var pt := _to_content(local)
	var bi := _block_at_y(pt.y)
	if bi < 0 or bi >= document.blocks.size() or document.blocks[bi].type != RichBlock.IMAGE:
		return -1
	return bi if _image_rect(bi).grow(UI.s(2)).has_point(pt) else -1


## Absolute file shown by image block `bi` ("" when remote / not found).
func image_path(bi: int) -> String:
	if bi < 0 or bi >= document.blocks.size() or document.blocks[bi].type != RichBlock.IMAGE:
		return ""
	return _resolve_path(document.blocks[bi])


## Markdown of image block `bi`.
func image_markdown(bi: int) -> String:
	if bi < 0 or bi >= document.blocks.size():
		return ""
	return RichMarkdown.serialize([document.blocks[bi]] as Array[RichBlock], document.links, document.indent_unit)


## Caption / width dialog of image block `bi`.
func edit_image(bi: int) -> void:
	if not editable or bi < 0 or bi >= document.blocks.size() or document.blocks[bi].type != RichBlock.IMAGE:
		return
	var b := document.blocks[bi]
	var cap := UI.line_edit(tr("Caption (also the alternative text)"), b.alt)
	cap.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var width := UI.spin(0, 4000, 10, b.width, Callable(), " px")
	width.tooltip_text = tr("0 = natural size (fits the page)")
	var hint := UI.muted(tr("The width is stored as “|300” after the caption."), true)
	var content := UI.vbox([UI.form_row(tr("Caption"), cap, 90), UI.form_row(tr("Width"), width, 90), hint], 8)
	var dlg := UI.dialog(self, tr("Picture"), content, func() -> void:
		document.set_image(bi, b.info, cap.text.strip_edges(), int(width.value), 0 if int(width.value) != b.width else b.height)
		_after_action()
		grab_focus(), tr("Apply"), 420)
	dlg.register_text_enter(cap)
	cap.grab_focus.call_deferred()
	cap.select_all.call_deferred()


## Remove image block `bi` (undoable).
func remove_image(bi: int) -> void:
	if not editable or bi < 0 or bi >= document.blocks.size() or document.blocks[bi].type != RichBlock.IMAGE:
		return
	document.remove_block(bi)
	_after_action()


## Puts the caret where something is dropped (control coordinates).
func caret_to(local: Vector2) -> void:
	if document.blocks.is_empty():
		return
	document.set_caret(_pos_at(_to_content(local)))
	_reset_blink()
	queue_redraw()


## Insert Markdown at the caret (what paste does).
func insert_markdown(md: String) -> void:
	if md.is_empty() or not editable:
		return
	document.paste_markdown(md)
	_after_action()


## Open the link dialog for the selection / the link under the caret.
func edit_link() -> void:
	if not editable:
		return
	var info := document.link_info_at(document.caret)
	var current := str(info.get("href", ""))
	if bool(info.get("wiki", false)):
		current = "[[" + current + "]]"
	var input := UI.line_edit("https://…", current)
	var hint := UI.muted(tr("Web address, file path or [[Note title]]. Leave empty to remove the link."), true)
	var content := UI.vbox([input, hint], 8)
	var dlg := UI.dialog(self, tr("Link"), content, func() -> void:
		document.set_link(input.text)
		_after_action()
		grab_focus(), tr("Apply"), 440)
	dlg.register_text_enter(input)
	input.grab_focus.call_deferred()
	input.select_all.call_deferred()


func scroll_to_caret() -> void:
	_ensure_caret_visible()


## Height of the laid out document in device px.
func get_content_height() -> float:
	_fix_ys()
	return _total_h

# ====================================================================== fonts / metrics

func _load_fonts() -> void:
	var regular := get_theme_default_font()
	_font_size = get_theme_default_font_size()
	_fonts = [regular, regular, regular, regular, regular]
	var names := ["", "bold_font", "italics_font", "bold_italics_font", "mono_font"]
	for k in range(1, 5):
		if has_theme_font(names[k], "RichTextLabel"):
			_fonts[k] = get_theme_font(names[k], "RichTextLabel")
	# The theme's bold / italic system fonts may resolve to the regular face (depends on the
	# fonts installed): synthesise the missing styles so formatting is always visible.
	var base_weight := _font_weight(regular)
	for k in range(1, 4):
		var want_bold := (k & 1) != 0
		var want_italic := (k & 2) != 0
		var f := _fonts[k]
		var has_bold := _font_weight(f) > base_weight + 50
		var has_italic := _font_italic(f)
		if (want_bold and not has_bold) or (want_italic and not has_italic):
			var fv := FontVariation.new()
			fv.base_font = f
			if want_bold and not has_bold:
				fv.variation_embolden = 0.55
			if want_italic and not has_italic:
				fv.variation_transform = Transform2D(Vector2(1.0, 0.0), Vector2(0.2, 1.0), Vector2.ZERO)
			_fonts[k] = fv


func _font_weight(f: Font) -> int:
	var rids := f.get_rids()
	return _ts.font_get_weight(rids[0]) if not rids.is_empty() else 400


func _font_italic(f: Font) -> bool:
	var rids := f.get_rids()
	return not rids.is_empty() and (_ts.font_get_style(rids[0]) & TextServer.FONT_ITALIC) != 0


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_THEME_CHANGED:
			_load_fonts()
			_relayout_all()
		NOTIFICATION_RESIZED:
			_on_resized()
		NOTIFICATION_FOCUS_ENTER:
			_reset_blink()
			_set_ime(true)
			queue_redraw()
		NOTIFICATION_FOCUS_EXIT:
			_blink.stop()
			_dragging = false
			_img_drag = {}
			_ime_text = ""
			_set_ime(false)
			document.break_undo()
			_caret_layer.queue_redraw()
			queue_redraw()
		NOTIFICATION_ENTER_TREE:
			_outer = null
			var p := get_parent()
			while p != null:
				if p is ScrollContainer:
					_outer = p
					break
				p = p.get_parent()
			if _outer != null and not _outer.get_v_scroll_bar().value_changed.is_connected(_on_outer_scroll):
				_outer.get_v_scroll_bar().value_changed.connect(_on_outer_scroll)
		NOTIFICATION_EXIT_TREE:
			if _outer != null and is_instance_valid(_outer) and _outer.get_v_scroll_bar().value_changed.is_connected(_on_outer_scroll):
				_outer.get_v_scroll_bar().value_changed.disconnect(_on_outer_scroll)
			_outer = null
		NOTIFICATION_VISIBILITY_CHANGED:
			if not is_visible_in_tree():
				_blink.stop()
			elif has_focus():
				_reset_blink()
		MainLoop.NOTIFICATION_OS_IME_UPDATE:
			if has_focus():
				_ime_text = DisplayServer.ime_get_text()
				_caret_on = true
				_caret_layer.queue_redraw()


func _on_outer_scroll(_v: float) -> void:
	if fit_content:
		queue_redraw()


func _set_ime(on: bool) -> void:
	if not is_inside_tree() or App.is_headless() or not DisplayServer.has_feature(DisplayServer.FEATURE_IME):
		return
	var win := get_window()
	if win != null:
		DisplayServer.window_set_ime_active(on and editable, win.get_window_id())


func _on_resized() -> void:
	var w := size.x - _pad.x * 2.0 - (0.0 if fit_content else _vbar.get_combined_minimum_size().x)
	if absf(w - _content_w) > 0.5:
		_content_w = maxf(w, UI.s(40))
		_start_lazy()
	_update_scrollbar()
	queue_redraw()
	_caret_layer.queue_redraw()


func _relayout_all() -> void:
	for b in document.blocks:
		b.lay = null
	_content_w = -1.0
	if is_inside_tree():
		_on_resized()


func _start_lazy() -> void:
	_lazy_cursor = 0
	set_process(true)


func _process(_dt: float) -> void:
	# lay out the blocks outside the viewport in small time slices
	var n := document.blocks.size()
	if _lazy_cursor < 0 or _lazy_cursor >= n or _content_w <= 0.0:
		_lazy_cursor = -1
		set_process(false)
		return
	var t0 := Time.get_ticks_usec()
	var first_visible := _block_at_y(_view_top())
	var shift := 0.0
	var changed := false
	while _lazy_cursor < n and Time.get_ticks_usec() - t0 < 3000:
		var i := _lazy_cursor
		var before := _hs[i]
		_ensure(i)
		if _hs[i] != before:
			changed = true
			if i < first_visible:
				shift += _hs[i] - before
		_lazy_cursor += 1
	if changed:
		_fix_ys()
		if shift != 0.0 and not fit_content:
			_scroll = maxf(0.0, _scroll + shift)
		_update_scrollbar()
		queue_redraw()
		_caret_layer.queue_redraw()


func _indent(b: RichBlock) -> float:
	match b.type:
		RichBlock.LI:
			return UI.s(26) * (b.level + 1)
		RichBlock.QUOTE:
			return UI.s(16)
	return 0.0


func _inner_pad(b: RichBlock) -> float:
	return float(UI.s(10)) if b.is_verbatim() else 0.0


func _text_x(b: RichBlock) -> float:
	return _pad.x + _indent(b) + _inner_pad(b)


func _text_w(b: RichBlock) -> float:
	return maxf(_content_w - _indent(b) - _inner_pad(b) * 2.0, UI.s(40))


func _margin(i: int) -> float:
	if i <= 0:
		return 0.0
	var b := document.blocks[i]
	var prev := document.blocks[i - 1]
	match b.type:
		RichBlock.H:
			return UI.s([20, 18, 14, 12, 12, 12][clampi(b.level - 1, 0, 5)])
		RichBlock.LI:
			return UI.s(3) if prev.type == RichBlock.LI else UI.s(8)
		RichBlock.CODE, RichBlock.RAW, RichBlock.IMAGE, RichBlock.TABLE:
			return UI.s(10)
		RichBlock.HR:
			return UI.s(6)
	return UI.s(8) if prev.type != RichBlock.H else UI.s(6)


func _block_font_size(b: RichBlock) -> int:
	if b.type == RichBlock.H:
		return int(round(_font_size * [1.7, 1.35, 1.15, 1.0, 1.0, 1.0][clampi(b.level - 1, 0, 5)]))
	if b.is_verbatim():
		return int(round(_font_size * 0.93))
	return _font_size


func _font_for(b: RichBlock, style: int) -> Font:
	if b.is_verbatim() or (style & (RichBlock.CODE_SPAN | RichBlock.RAW_SPAN)):
		return _fonts[4]
	var idx := 0
	if (style & RichBlock.BOLD) or b.type == RichBlock.H:
		idx |= 1
	if style & RichBlock.ITALIC:
		idx |= 2
	return _fonts[idx]

# ====================================================================== layout

func _on_doc_changed(at: int, removed: int, added: int) -> void:
	var n := document.blocks.size()
	if removed != added or _hs.size() != n:
		var hs := _hs.slice(0, at)
		var est := PackedFloat32Array()
		est.resize(added)
		hs.append_array(est)
		hs.append_array(_hs.slice(at + removed))
		_hs = hs
		_hs.resize(n)
		_ys.resize(n)
	_ys_dirty = mini(_ys_dirty, at)
	if added <= 64:
		for i in range(at, mini(at + added, n)):
			_ensure(i)
	else:
		var line_h := _font_size * 1.4 + _line_gap
		var per_line := maxf(_content_w, UI.s(300)) / maxf(_font_size * 0.5, 1.0)
		for i in range(at, mini(at + added, n)):
			var b := document.blocks[i]
			var lines := b.text.count("\n") + 1 + int(b.length() / per_line)
			if b.type == RichBlock.TABLE:
				lines = b.row_count() + b.text.count("\n")
			_hs[i] = lines * line_h + _inner_pad(b) * 2.0
		_start_lazy()
	_ys_dirty = mini(_ys_dirty, at)
	_fix_ys()
	_update_scrollbar()
	queue_redraw()
	_caret_layer.queue_redraw()


## Make sure block `i` has a valid layout for the current width; updates its height.
func _ensure(i: int) -> Lay:
	var b := document.blocks[i]
	var lay: Lay = b.lay
	var w := _text_w(b)
	if lay != null and lay.w == w:
		# notesimg-fix: a block that kept its RichBlock (e.g. the caret paragraph re-reported by an insertion)
		# still has a valid layout, but _on_doc_changed reset its height to the 0 estimate -> sync it here.
		if lay.block_h >= 0.0 and i < _hs.size() and _hs[i] != lay.block_h:
			_hs[i] = lay.block_h
			_ys_dirty = mini(_ys_dirty, i)
		return lay
	if lay == null:
		lay = Lay.new()
		b.lay = lay
		if b.type == RichBlock.TABLE:
			lay.table_mode = true
			_shape_table(b, lay)
		elif b.type == RichBlock.IMAGE:
			_resolve_image(b, lay)
		elif b.type != RichBlock.HR:
			_shape(b, lay)
	lay.w = w
	var h := 0.0
	if b.type == RichBlock.HR:
		h = UI.s(14)
	elif lay.table_mode:
		h = _layout_table(lay, _content_w - _indent(b))
	elif b.type == RichBlock.IMAGE:
		h = _layout_image(b, lay, w)
	else:
		lay.tp.width = w
		_measure(lay)
		h = lay.h + _inner_pad(b) * 2.0
	lay.block_h = h
	if i < _hs.size() and _hs[i] != h:
		_hs[i] = h
		_ys_dirty = mini(_ys_dirty, i)
	return lay


func _shape(b: RichBlock, lay: Lay) -> void:
	var tp := TextParagraph.new()
	var fs := _block_font_size(b)
	var text := b.text
	var n := text.length()
	lay.colored = b.type == RichBlock.LI and b.list == RichBlock.TASK and b.checked
	if b.is_verbatim():
		tp.tab_align(PackedFloat32Array([_fonts[4].get_char_size(32, fs).x * 4.0]))
	if not b.is_inline() or n == 0:
		if n > 0:
			tp.add_string(text, _font_for(b, 0), fs)
	else:
		var from := 0
		var cur := b.st[0] & 0x1ff
		var need_color := b.lk[0] != 0
		for k in range(1, n + 1):
			var v := (b.st[k] & 0x1ff) if k < n else -1
			if k < n and b.lk[k] != 0:
				need_color = true
			if v != cur:
				if cur & (RichBlock.CODE_SPAN | RichBlock.RAW_SPAN | RichBlock.STRIKE | RichBlock.HTML_MASK):
					need_color = true
				var size := fs
				if cur & (RichBlock.CODE_SPAN | RichBlock.RAW_SPAN):
					size = int(round(fs * 0.93))
				elif cur & (RichBlock.SUP | RichBlock.SUB):
					size = int(round(fs * 0.72))
				tp.add_string(text.substr(from, k - from), _font_for(b, cur), size)
				from = k
				cur = v
		if need_color:
			lay.colored = true
	if n == 0 or text.ends_with("\n"):
		tp.add_string("​", _font_for(b, 0), fs)
	lay.tp = tp


func _measure(lay: Lay) -> void:
	var tp := lay.tp
	var n := tp.get_line_count()
	lay.starts.resize(n)
	lay.ends.resize(n)
	lay.tops.resize(n)
	lay.heights.resize(n)
	var y := 0.0
	for li in n:
		var r := tp.get_line_range(li)
		var lh := tp.get_line_size(li).y + _line_gap
		lay.starts[li] = r.x
		lay.ends[li] = r.y
		lay.tops[li] = y
		lay.heights[li] = lh
		y += lh
	lay.h = y


func _fix_ys() -> void:
	var n := document.blocks.size()
	if _ys.size() != n:
		_ys.resize(n)
		_ys_dirty = 0
	if _hs.size() != n:
		_hs.resize(n)
	if _ys_dirty >= n:
		return
	var i := _ys_dirty
	var y := _pad.y if i == 0 else _ys[i - 1] + _hs[i - 1]
	while i < n:
		y += _margin(i)
		_ys[i] = y
		y += _hs[i]
		i += 1
	_total_h = y + _pad.y
	_ys_dirty = n
	if fit_content:
		custom_minimum_size.y = _total_h


func _block_at_y(y: float) -> int:
	_fix_ys()
	var lo := 0
	var hi := _ys.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if _ys[mid] <= y:
			lo = mid
		else:
			hi = mid - 1
	return lo


func _view_top() -> float:
	if fit_content:
		if _outer != null and is_inside_tree():
			return maxf(0.0, _outer.get_global_rect().position.y - get_global_rect().position.y)
		return 0.0
	return _scroll


func _view_height() -> float:
	if fit_content and _outer != null:
		return _outer.size.y
	return size.y


func _update_scrollbar() -> void:
	if fit_content:
		_vbar.visible = false
		_scroll = 0.0
		return
	_fix_ys()
	var max_scroll := maxf(0.0, _total_h - size.y)
	_scroll = clampf(_scroll, 0.0, max_scroll)
	_vbar.visible = max_scroll > 0.5
	_vbar.max_value = _total_h
	_vbar.page = size.y
	_vbar.set_value_no_signal(_scroll)


func _on_vbar(v: float) -> void:
	_scroll = v
	queue_redraw()
	_caret_layer.queue_redraw()


func _scroll_by(d: float) -> bool:
	if fit_content:
		return false
	var before := _scroll
	_scroll = clampf(_scroll + d, 0.0, maxf(0.0, _total_h - size.y))
	if _scroll == before:
		return false
	_vbar.set_value_no_signal(_scroll)
	queue_redraw()
	_caret_layer.queue_redraw()
	return true


func _line_index(lay: Lay, off: int) -> int:
	var n := lay.ends.size()
	if n <= 1:
		return 0
	var lo := 0
	var hi := n - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if off < lay.ends[mid]:
			hi = mid
		else:
			lo = mid + 1
	return lo


## Caret rectangle in content coordinates (before scrolling).
func _caret_rect(p: Vector2i) -> Rect2:
	_fix_ys()
	var b := document.blocks[p.x]
	var lay := _ensure(p.x)
	_fix_ys()
	var top := _ys[p.x]
	if lay.table_mode:
		return _table_caret_rect(p.x, p.y)
	if b.is_void() or lay.tp == null:
		return Rect2(_pad.x - UI.s(4), top, UI.s(2), _hs[p.x])
	var li := _line_index(lay, p.y)
	var x := 0.0
	if p.y > lay.starts[li]:
		var carets := _ts.shaped_text_get_carets(lay.tp.get_line_rid(li), p.y)
		var lr: Rect2 = carets.get("leading_rect", Rect2())
		x = lr.position.x
	return Rect2(_text_x(b) + x, top + _inner_pad(b) + lay.tops[li], UI.s(2), lay.heights[li] - _line_gap)


func _hit_line(bi: int, li: int, x_content: float) -> int:
	var b := document.blocks[bi]
	var lay := _ensure(bi)
	if b.is_void() or lay.tp == null or lay.starts.is_empty():
		return 0
	li = clampi(li, 0, lay.starts.size() - 1)
	var off: int = _ts.shaped_text_hit_test_position(lay.tp.get_line_rid(li), x_content - _text_x(b))
	off = clampi(off, lay.starts[li], lay.ends[li])
	if off >= lay.ends[li] and off > lay.starts[li] and off <= b.length():
		var last := li == lay.starts.size() - 1
		var c := b.text[off - 1]
		if c == "\n" or (not last and c == " "):
			off -= 1
	return clampi(off, 0, b.length())


## Document position under a point in content coordinates.
func _pos_at(pt: Vector2) -> Vector2i:
	var bi := _block_at_y(pt.y)
	if bi + 1 < _ys.size() and pt.y > _ys[bi] + _hs[bi] + (_ys[bi + 1] - _ys[bi] - _hs[bi]) * 0.5:
		bi += 1
	var b := document.blocks[bi]
	var lay := _ensure(bi)
	if lay.table_mode:
		return Vector2i(bi, _table_hit(bi, pt))
	if b.is_void() or lay.tp == null:
		return Vector2i(bi, 0)
	var ly := pt.y - _ys[bi] - _inner_pad(b)
	var li := 0
	for k in lay.tops.size():
		if ly >= lay.tops[k]:
			li = k
		else:
			break
	return Vector2i(bi, _hit_line(bi, li, pt.x))


func _to_content(local: Vector2) -> Vector2:
	return Vector2(local.x, local.y + _scroll)

# ====================================================================== drawing

func _draw() -> void:
	draw_style_box(_bg_sb, Rect2(Vector2.ZERO, size))
	if _content_w <= 0.0:
		return
	_fix_ys()
	var n := document.blocks.size()
	var top := _view_top()
	var bottom := top + _view_height()
	var first := _block_at_y(top)
	# make the visible blocks real (heights may still be estimates)
	var i := first
	while i < n:
		_ensure(i)
		_fix_ys()
		if _ys[i] > bottom:
			break
		i += 1
	var last := mini(i, n - 1)
	if not fit_content and (_vbar.max_value != _total_h or _vbar.page != size.y):
		_update_scrollbar()
	var sel := document.has_selection()
	var sa := document.sel_start()
	var sb := document.sel_end()
	var nums := document.numbers()
	var ci := get_canvas_item()
	var sel_color := Color(AppTheme.ACCENT, 0.32 if has_focus() else 0.18)
	if n == 1 and document.blocks[0].type == RichBlock.P and document.blocks[0].text.is_empty() and not placeholder.is_empty() and _ime_text.is_empty():
		draw_multiline_string(_fonts[0], Vector2(_pad.x, _pad.y - _scroll + _fonts[0].get_ascent(_font_size)), placeholder, HORIZONTAL_ALIGNMENT_LEFT, _content_w, _font_size, -1, AppTheme.FAINT)
	for bi in range(first, last + 1):
		var b := document.blocks[bi]
		var lay: Lay = b.lay
		var y := _ys[bi] - _scroll
		var h := _hs[bi]
		var x0 := _pad.x + _indent(b)
		var in_sel := sel and bi >= sa.x and bi <= sb.x
		var from := -1
		var to := -1
		if in_sel:
			from = sa.y if bi == sa.x else 0
			to = sb.y if bi == sb.x else b.length()
		var color := AppTheme.TEXT
		match b.type:
			RichBlock.H:
				if b.level == 1:
					color = AppTheme.ACCENT
			RichBlock.QUOTE:
				color = AppTheme.ink(AppTheme.MUTED, 0.25)
				if b.text.strip_edges().to_lower().begins_with("[!gm]"):
					# wiki: a section only the GM sees (players never get it)
					draw_rect(Rect2(_pad.x, y - UI.s(2), _content_w, h - _line_gap + UI.s(4)), Color(GM_TINT, 0.10))
					draw_rect(Rect2(_pad.x + UI.s(2), y, UI.s(3), h - _line_gap), GM_TINT)
					draw_string(_fonts[0], Vector2(_pad.x, y + UI.s(15)), tr("Only for you"), HORIZONTAL_ALIGNMENT_RIGHT, _content_w - UI.s(8), int(_font_size * 0.78), GM_TINT)
				else:
					draw_rect(Rect2(_pad.x + UI.s(2), y, UI.s(3), h - _line_gap), AppTheme.ACCENT_DIM)
			RichBlock.CODE:
				draw_style_box(_code_sb, Rect2(x0, y, _content_w - _indent(b), h))
				if not b.info.is_empty():
					draw_string(_fonts[0], Vector2(x0, y + UI.s(16)), b.info, HORIZONTAL_ALIGNMENT_RIGHT, _content_w - UI.s(10), int(_font_size * 0.8), AppTheme.FAINT)
			RichBlock.TABLE:
				if lay != null and lay.table_mode:
					_draw_table(bi, b, lay, Vector2(x0, y), from if in_sel else -1, to, sel_color)
				continue
			RichBlock.RAW:
				color = AppTheme.ink(AppTheme.MUTED, 0.2)
				draw_style_box(_raw_sb, Rect2(x0, y, _content_w - _indent(b), h))
				draw_string(_fonts[0], Vector2(x0, y + UI.s(16)), "Markdown", HORIZONTAL_ALIGNMENT_RIGHT, _content_w - UI.s(10), int(_font_size * 0.8), AppTheme.FAINT)
			RichBlock.HR:
				draw_rect(Rect2(x0, y + h * 0.5 - UI.s(1) * 0.5, _content_w, maxf(1.0, UI.s(1))), AppTheme.BORDER.lightened(0.15))
				if in_sel and (bi != sb.x or bi != sa.x):
					draw_rect(Rect2(x0, y, _content_w, h), sel_color)
				continue
			RichBlock.IMAGE:
				_draw_image(b, lay, Vector2(x0, y), bi)
				if in_sel and (bi != sb.x or bi != sa.x):
					draw_rect(Rect2(x0, y, _content_w, h), sel_color)
				continue
			RichBlock.LI:
				_draw_marker(b, lay, Vector2(x0, y), nums[bi])
				if b.list == RichBlock.TASK and b.checked:
					color = AppTheme.MUTED
		if lay == null or lay.tp == null:
			continue
		var origin := Vector2(_text_x(b), y + _inner_pad(b))
		var lines := lay.starts.size()
		var li := 0
		if lines > 40:
			li = clampi(_line_at_y(lay, -origin.y) - 1, 0, lines - 1)
		while li < lines:
			var ly := origin.y + lay.tops[li]
			if ly > size.y:
				break
			var lh := lay.heights[li]
			if ly + lh >= 0.0:
				var rid := lay.tp.get_line_rid(li)
				if in_sel:
					var s := maxi(from, lay.starts[li])
					var e := mini(to, lay.ends[li])
					if s < e:
						for r: Vector2 in _ts.shaped_text_get_selection(rid, s, e):
							draw_rect(Rect2(origin.x + r.x, ly, r.y - r.x, lh - _line_gap), sel_color)
					if s <= e and (to > lay.ends[li] or (li == lines - 1 and bi < sb.x)) and from <= lay.ends[li]:
						var ex := origin.x + _ts.shaped_text_get_size(rid).x
						draw_rect(Rect2(ex, ly, UI.s(5), lh - _line_gap), sel_color)
				if lay.colored:
					_draw_glyph_line(ci, rid, b, Vector2(origin.x, ly + lay.tp.get_line_ascent(li)), color)
				else:
					lay.tp.draw_line(ci, Vector2(origin.x, ly), li, color)
			li += 1

	_draw_drop_line()


func _line_at_y(lay: Lay, y: float) -> int:
	var lo := 0
	var hi := lay.tops.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if lay.tops[mid] <= y:
			lo = mid
		else:
			hi = mid - 1
	return lo


func _draw_glyph_line(ci: RID, rid: RID, b: RichBlock, base: Vector2, color: Color, links: Array = []) -> void:
	var link_table: Array = links if not links.is_empty() else document.links
	var glyphs := _ts.shaped_text_get_glyphs(rid)
	var n := b.length()
	var inline := b.is_inline()
	var done := b.type == RichBlock.LI and b.list == RichBlock.TASK and b.checked
	var code_color := AppTheme.ink(AppTheme.ACCENT, 0.25)
	var asc := _ts.shaped_text_get_ascent(rid)
	var desc := _ts.shaped_text_get_descent(rid)
	# pass 1: code backgrounds and <mark> highlights
	var x := base.x
	var run_from := -1.0
	var mark_from := -1.0
	var mark_color := Color(AppTheme.WARNING, 0.28)
	for g: Dictionary in glyphs:
		var st: int = g["start"]
		var adv: float = float(g["advance"]) * int(g["repeat"])
		var is_code := inline and st < n and (b.st[st] & RichBlock.CODE_SPAN) != 0
		var is_mark := inline and st < n and (b.st[st] & RichBlock.MARK) != 0
		if is_code and run_from < 0.0:
			run_from = x
		elif not is_code and run_from >= 0.0:
			draw_style_box(_code_sb, Rect2(run_from - UI.s(2), base.y - asc, x - run_from + UI.s(4), asc + desc))
			run_from = -1.0
		if is_mark and mark_from < 0.0:
			mark_from = x
		elif not is_mark and mark_from >= 0.0:
			draw_rect(Rect2(mark_from, base.y - asc, x - mark_from, asc + desc), mark_color)
			mark_from = -1.0
		x += adv
	if run_from >= 0.0:
		draw_style_box(_code_sb, Rect2(run_from - UI.s(2), base.y - asc, x - run_from + UI.s(4), asc + desc))
	if mark_from >= 0.0:
		draw_rect(Rect2(mark_from, base.y - asc, x - mark_from, asc + desc), mark_color)
	# pass 2: glyphs + underline / strike
	x = base.x
	var thick := maxf(1.0, UI.s(1))
	for g: Dictionary in glyphs:
		var st: int = g["start"]
		var style := b.st[st] if inline and st < n else 0
		var link := b.lk[st] if inline and st < n else 0
		var c := color
		if link != 0 and link < link_table.size() and link_table[link] is Dictionary:
			c = AppTheme.ACCENT if bool((link_table[link] as Dictionary).get("wiki", false)) else AppTheme.INFO
		elif style & RichBlock.CODE_SPAN:
			c = code_color
		elif style & RichBlock.RAW_SPAN:
			c = AppTheme.MUTED
		var frid: RID = g["font_rid"]
		var gx := x
		var dy := 0.0
		if style & RichBlock.SUP:
			dy = -asc * 0.38
		elif style & RichBlock.SUB:
			dy = desc * 0.55
		for r in int(g["repeat"]):
			if frid.is_valid():
				_ts.font_draw_glyph(frid, ci, g["font_size"], Vector2(x, base.y + dy) + (g["offset"] as Vector2), g["index"], c)
			x += float(g["advance"])
		if link != 0 or (style & RichBlock.UNDERLINE):
			draw_rect(Rect2(gx, base.y + UI.s(2), x - gx, thick), Color(c, 0.7) if link != 0 else c)
		if (style & RichBlock.STRIKE) or done:
			draw_rect(Rect2(gx, base.y - asc * 0.32, x - gx, thick), c)


func _draw_marker(b: RichBlock, lay: Lay, pos: Vector2, number: int) -> void:
	if lay == null or lay.heights.is_empty():
		return
	var lh := lay.heights[0] - _line_gap
	var cy := pos.y + lh * 0.5
	match b.list:
		RichBlock.NUMBER:
			var asc := _fonts[0].get_ascent(_font_size)
			var desc := _fonts[0].get_descent(_font_size)
			draw_string(_fonts[0], Vector2(pos.x - UI.s(60), cy + (asc - desc) * 0.5), "%d%s" % [number, b.mark if b.mark == ")" else "."], HORIZONTAL_ALIGNMENT_RIGHT, UI.s(54), _font_size, AppTheme.MUTED)
		RichBlock.TASK:
			var r := _check_rect(pos, lh)
			if b.checked:
				draw_style_box(AppTheme.sb(AppTheme.ACCENT, 3, AppTheme.ACCENT, 0, 0, 0), r)
				draw_texture_rect(UI.icon("check", 12, AppTheme.ON_ACCENT), r.grow(-UI.s(1)), false)
			else:
				draw_style_box(AppTheme.sb(Color.TRANSPARENT, 3, AppTheme.MUTED, 1.5, 0, 0), r)
		_:
			var c := Vector2(pos.x - UI.s(12), cy)
			match b.level % 3:
				0:
					draw_circle(c, UI.s(5) * 0.5, AppTheme.MUTED)
				1:
					draw_arc(c, UI.s(5) * 0.5, 0.0, TAU, 16, AppTheme.MUTED, maxf(1.0, UI.s(1)), true)
				_:
					draw_rect(Rect2(c - Vector2.ONE * UI.s(2), Vector2.ONE * UI.s(4)), AppTheme.MUTED)


func _check_rect(pos: Vector2, line_h: float) -> Rect2:
	var s := float(UI.s(14))
	return Rect2(pos.x - UI.s(21), pos.y + (line_h - s) * 0.5, s, s)


func _draw_image(b: RichBlock, lay: Lay, pos: Vector2, bi: int = -1) -> void:
	var focused := bi >= 0 and has_focus() and document.caret.x == bi and not document.has_selection()
	var frame := AppTheme.sb(Color.TRANSPARENT, 4, AppTheme.ACCENT, 2, 0, 0)
	frame.draw_center = false
	if lay != null and lay.tex != null:
		var r := Rect2(pos, lay.tex_size)
		draw_texture_rect(lay.tex, r, false)
		if lay.cap_h > 0.0:
			var fs := int(round(_font_size * 0.9))
			draw_string(_fonts[2], Vector2(pos.x, pos.y + lay.tex_size.y + UI.s(3) + _fonts[2].get_ascent(fs)), b.alt, HORIZONTAL_ALIGNMENT_LEFT, maxf(lay.tex_size.x, minf(_content_w, UI.s(320))), fs, AppTheme.MUTED)
		if focused:
			draw_style_box(frame, r.grow(UI.s(2)))
		return
	var r2 := Rect2(pos, Vector2(_placeholder_w(b, lay), UI.s(40)))
	var state := lay.img_state if lay != null else ""
	var icon := "image"
	var color := AppTheme.MUTED
	var text := _image_label(b)
	match state:
		"loading":
			text = tr("Loading picture …") + "  " + text
		"missing":
			icon = "image-off" if UI.has_icon("image-off") else "triangle-alert"
			color = AppTheme.WARNING
			text = tr("Picture not found: %s") % text
		"fail":
			icon = "triangle-alert"
			color = AppTheme.WARNING
			text = tr("Picture cannot be shown: %s") % text
		"remote":
			icon = "globe" if UI.has_icon("globe") else "image"
			text = tr("Web picture (not loaded): %s") % b.info
			# integrate (wave 9, syncimg request): a Notion picture whose download is still pending (fetched by the next sync)
			if b.info.begins_with("notion-file:"):
				icon = "cloud-download" if UI.has_icon("cloud-download") else "image"
				text = tr("Picture from Notion – it arrives with the next sync: %s") % _image_label(b)
	draw_style_box(_code_sb, r2)
	draw_texture(UI.icon(icon, 16, color), pos + Vector2(UI.s(10), (r2.size.y - UI.s(16)) * 0.5))
	draw_string(_fonts[0], pos + Vector2(UI.s(34), r2.size.y * 0.5 + (_fonts[0].get_ascent(_font_size) - _fonts[0].get_descent(_font_size)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, r2.size.x - UI.s(42), _font_size, color)
	if focused:
		draw_style_box(frame, r2.grow(UI.s(2)))


## Caption, else the file name of an image block.
func _image_label(b: RichBlock) -> String:
	if not b.alt.is_empty():
		return b.alt
	var f := b.info.uri_file_decode().get_file()
	return f if not f.is_empty() else b.info


func _placeholder_w(b: RichBlock, lay: Lay) -> float:
	var label := _image_label(b)
	var extra := 0.0
	if lay != null and lay.img_state in ["missing", "fail", "loading", "remote"]:
		extra = UI.s(200)
	return minf(_content_w - _indent(b), _fonts[0].get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size).x + UI.s(52) + extra)


## Image area of block `bi` in content coordinates (picture or placeholder, without the caption).
func _image_rect(bi: int) -> Rect2:
	var b := document.blocks[bi]
	var lay := _ensure(bi)
	_fix_ys()
	var pos := Vector2(_pad.x + _indent(b), _ys[bi])
	if lay.tex != null:
		return Rect2(pos, lay.tex_size)
	return Rect2(pos, Vector2(_placeholder_w(b, lay), UI.s(40)))


func _layout_image(b: RichBlock, lay: Lay, w: float) -> float:
	lay.cap_h = 0.0
	if lay.tex == null:
		return float(UI.s(40))
	var orig := RichImage.original_size(lay.img_path)
	var nat := Vector2(orig) if orig.x > 0 else lay.tex.get_size()
	nat = Vector2(maxf(nat.x, 1.0), maxf(nat.y, 1.0))
	var tw := float(UI.s(b.width)) if b.width > 0 else nat.x * UI.scale
	tw = minf(tw, w)
	var th := tw * nat.y / nat.x
	if b.height > 0 and th > UI.s(b.height):
		th = float(UI.s(b.height))
		tw = th * nat.x / nat.y
	var max_h := float(UI.s(900)) if b.width > 0 else float(UI.s(420))
	if th > max_h:
		th = max_h
		tw = th * nat.x / nat.y
	lay.tex_size = Vector2(maxf(tw, 1.0), maxf(th, 1.0)).floor()
	var h := lay.tex_size.y
	if not b.alt.is_empty():
		lay.cap_h = _font_size * 1.35 + UI.s(4)
		h += lay.cap_h
	return h


## Accent line where a dragged image block would land.
func _draw_drop_line() -> void:
	if not bool(_img_drag.get("active", false)):
		return
	var to := int(_img_drag.get("to", -1))
	if to < 0:
		return
	_fix_ys()
	var y := _total_h if to >= document.blocks.size() else _ys[to] - _margin(to) * 0.5
	y -= _scroll
	draw_rect(Rect2(_pad.x - UI.s(4), y - UI.s(1), _content_w + UI.s(8), UI.s(3)), AppTheme.ACCENT)


func _draw_caret() -> void:
	# frame on top of the text so scrolled content never covers the rounded border
	_caret_layer.draw_style_box(_frame_focus_sb if has_focus() else _frame_sb, Rect2(Vector2.ZERO, size))
	if not has_focus() or _content_w <= 0.0:
		return
	if document.blocks[document.caret.x].type == RichBlock.IMAGE and not document.has_selection():
		return                                   # a selected picture shows its frame instead of a caret
	var r := _caret_rect(document.caret)
	r.position.y -= _scroll
	if r.end.y < 0.0 or r.position.y > size.y:
		return
	if not _ime_text.is_empty():
		var w := _fonts[0].get_string_size(_ime_text, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size).x
		_caret_layer.draw_rect(Rect2(r.position.x, r.position.y, w + UI.s(4), r.size.y), AppTheme.SURFACE3)
		_caret_layer.draw_string(_fonts[0], Vector2(r.position.x + UI.s(2), r.position.y + _fonts[0].get_ascent(_font_size)), _ime_text, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size, AppTheme.TEXT)
		_caret_layer.draw_rect(Rect2(r.position.x, r.end.y - UI.s(1), w + UI.s(4), UI.s(1)), AppTheme.ACCENT)
		r.position.x += w + UI.s(4)
	if not App.is_headless() and DisplayServer.has_feature(DisplayServer.FEATURE_IME):
		DisplayServer.window_set_ime_position(Vector2i(get_global_position() + r.position + Vector2(0, r.size.y)), get_window().get_window_id())
	if _caret_on and editable:
		_caret_layer.draw_rect(r, AppTheme.ACCENT if document.typing_style > 0 else AppTheme.TEXT)


func _on_blink() -> void:
	_caret_on = not _caret_on
	_caret_layer.queue_redraw()


func _reset_blink() -> void:
	_caret_on = true
	if has_focus() and editable and is_visible_in_tree():
		_blink.start()
	else:
		_blink.stop()
	if _caret_layer != null:
		_caret_layer.queue_redraw()

# ====================================================================== tables

## Shapes every cell of TABLE block `b` (one paragraph per cell; header cells bold).
func _shape_table(b: RichBlock, lay: Lay) -> void:
	lay.cells.clear()
	var cols := maxi(b.cols, 1)
	var row: Array = []
	for k in b.cell_count():
		var r := b.cell_range(k)
		var st := b.st.slice(r.x, r.y)
		if k < cols:
			for q in st.size():
				st[q] = st[q] | RichBlock.BOLD
		var cb := RichBlock.make_inline(RichBlock.P, b.text.substr(r.x, r.y - r.x), st, b.lk.slice(r.x, r.y))
		var cl := Lay.new()
		_shape(cb, cl)
		cl.tp.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
		row.append({"blk": cb, "lay": cl, "start": r.x})
		if row.size() == cols:
			lay.cells.append(row)
			row = []
	if not row.is_empty():
		lay.cells.append(row)


## Lays out a TABLE block as a grid `avail` px wide: natural column widths, the widest columns shrink first when the
## table is wider than the page (cells wrap; a very long word breaks). Returns the block height.
func _layout_table(lay: Lay, avail: float) -> float:
	var rows := lay.cells.size()
	if rows == 0:
		return 0.0
	var cols := (lay.cells[0] as Array).size()
	var cpad := float(UI.s(8))
	var vpad := float(UI.s(5))
	var nat := PackedFloat32Array()
	nat.resize(cols)
	for row: Array in lay.cells:
		for ci in row.size():
			var cl: Lay = (row[ci] as Dictionary)["lay"]
			cl.tp.width = -1
			nat[ci] = maxf(nat[ci], ceilf(cl.tp.get_size().x) + cpad * 2.0 + UI.s(2))
	var min_w := float(UI.s(56))
	if min_w * cols > avail:
		min_w = maxf(float(UI.s(28)), floorf(avail / cols))
	for ci in cols:
		nat[ci] = maxf(nat[ci], min_w)
	var w := nat.duplicate()
	for it in 6:
		var fixed := 0.0
		var flex := 0.0
		for ci in cols:
			if w[ci] <= min_w:
				fixed += w[ci]
			else:
				flex += w[ci]
		var room := avail - fixed
		if flex <= 0.0 or room >= flex or room <= 0.0:
			break
		var k := room / flex
		for ci in cols:
			if w[ci] > min_w:
				w[ci] = maxf(min_w, floorf(w[ci] * k))
	lay.col_w = w
	lay.col_x.resize(cols)
	var x := 0.0
	for ci in cols:
		lay.col_x[ci] = x
		x += lay.col_w[ci]
	lay.row_y.resize(rows)
	lay.row_h.resize(rows)
	var y := 0.0
	for ri in rows:
		var rh := 0.0
		var row: Array = lay.cells[ri]
		for ci in row.size():
			var cl: Lay = (row[ci] as Dictionary)["lay"]
			cl.tp.width = maxf(lay.col_w[ci] - cpad * 2.0, UI.s(8))
			_measure(cl)
			rh = maxf(rh, cl.h)
		lay.row_y[ri] = y
		lay.row_h[ri] = rh + vpad * 2.0
		y += lay.row_h[ri]
	lay.h = y
	return y + 1.0


# Horizontal shift of line `li` of a cell in column `c` (alignment).
func _cell_dx(b: RichBlock, lay: Lay, cl: Lay, li: int, c: int) -> float:
	var al := b.aligns[c] if c < b.aligns.size() else RichTable.NONE
	if al != RichTable.CENTER and al != RichTable.RIGHT:
		return 0.0
	var cw := lay.col_w[c] - UI.s(8) * 2.0
	var lw := _ts.shaped_text_get_size(cl.tp.get_line_rid(li)).x
	return maxf(0.0, (cw - lw) * (0.5 if al == RichTable.CENTER else 1.0))


# Top-left of the text area of cell (r, c) of block `bi` in content coordinates.
func _cell_origin(bi: int, lay: Lay, r: int, c: int) -> Vector2:
	var b := document.blocks[bi]
	return Vector2(_pad.x + _indent(b) + lay.col_x[c] + UI.s(8), _ys[bi] + lay.row_y[r] + UI.s(5))


## Caret rectangle (content coordinates) of offset `off` in TABLE block `bi`.
func _table_caret_rect(bi: int, off: int) -> Rect2:
	var b := document.blocks[bi]
	var lay := _ensure(bi)
	_fix_ys()
	var cols := maxi(b.cols, 1)
	var k := b.cell_at(off)
	var r := k / cols
	var c := k % cols
	if r >= lay.cells.size() or c >= (lay.cells[r] as Array).size():
		return Rect2(_pad.x, _ys[bi], UI.s(2), UI.s(16))
	var cell: Dictionary = lay.cells[r][c]
	var cl: Lay = cell["lay"]
	var in_off := off - int(cell["start"])
	var li := _line_index(cl, in_off)
	var x := 0.0
	if in_off > cl.starts[li]:
		var carets := _ts.shaped_text_get_carets(cl.tp.get_line_rid(li), in_off)
		var lr: Rect2 = carets.get("leading_rect", Rect2())
		x = lr.position.x
	var o := _cell_origin(bi, lay, r, c)
	return Rect2(o.x + _cell_dx(b, lay, cl, li, c) + x, o.y + cl.tops[li], UI.s(2), cl.heights[li] - _line_gap)


## Offset in TABLE block `bi` under the content point `pt`.
func _table_hit(bi: int, pt: Vector2) -> int:
	var b := document.blocks[bi]
	var lay := _ensure(bi)
	if lay.cells.is_empty():
		return 0
	var local := pt - Vector2(_pad.x + _indent(b), _ys[bi])
	var r := 0
	for k in lay.row_y.size():
		if local.y >= lay.row_y[k]:
			r = k
	var c := 0
	for k in lay.col_x.size():
		if local.x >= lay.col_x[k]:
			c = k
	var cell: Dictionary = lay.cells[r][mini(c, (lay.cells[r] as Array).size() - 1)]
	var cl: Lay = cell["lay"]
	var ly := pt.y - _cell_origin(bi, lay, r, c).y
	var li := 0
	for q in cl.tops.size():
		if ly >= cl.tops[q]:
			li = q
	return _table_hit_line(bi, r, c, li, pt.x)


## Offset of the character boundary nearest to content x `x` on line `li` of cell (r, c) of TABLE block `bi`.
func _table_hit_line(bi: int, r: int, c: int, li: int, x: float) -> int:
	var b := document.blocks[bi]
	var lay := _ensure(bi)
	r = clampi(r, 0, lay.cells.size() - 1)
	c = clampi(c, 0, (lay.cells[r] as Array).size() - 1)
	var cell: Dictionary = lay.cells[r][c]
	var cl: Lay = cell["lay"]
	var blk: RichBlock = cell["blk"]
	if cl.starts.is_empty():
		return int(cell["start"])
	li = clampi(li, 0, cl.starts.size() - 1)
	var lx := x - _cell_origin(bi, lay, r, c).x - _cell_dx(b, lay, cl, li, c)
	var off: int = _ts.shaped_text_hit_test_position(cl.tp.get_line_rid(li), lx)
	off = clampi(off, cl.starts[li], cl.ends[li])
	if off >= cl.ends[li] and off > cl.starts[li] and off <= blk.length():
		var ch := blk.text[off - 1]
		if ch == "\n" or (li < cl.starts.size() - 1 and ch == " "):
			off -= 1
	return int(cell["start"]) + clampi(off, 0, blk.length())


## Offset where the caret enters TABLE block `bi` from above (top = true: first row) or below, at content x `x`.
func _table_edge_hit(bi: int, top: bool, x: float) -> int:
	var b := document.blocks[bi]
	var lay := _ensure(bi)
	if lay.cells.is_empty():
		return 0
	var local_x := x - _pad.x - _indent(b)
	var c := 0
	for k in lay.col_x.size():
		if local_x >= lay.col_x[k]:
			c = k
	var r := 0 if top else lay.cells.size() - 1
	var cl: Lay = (lay.cells[r][mini(c, (lay.cells[r] as Array).size() - 1)] as Dictionary)["lay"]
	return _table_hit_line(bi, r, c, 0 if top else cl.starts.size() - 1, x)


## Draws TABLE block `bi` at `pos` (view coordinates). `from` / `to` = the selected offsets of this block (-1 = none).
func _draw_table(bi: int, b: RichBlock, lay: Lay, pos: Vector2, from: int, to: int, sel_color: Color) -> void:
	var cols := lay.col_w.size()
	var rows := lay.cells.size()
	if cols == 0 or rows == 0:
		return
	var w := lay.col_x[cols - 1] + lay.col_w[cols - 1]
	var line := AppTheme.BORDER.lightened(0.1)
	var thick := maxf(1.0, UI.s(1))
	var cpad := float(UI.s(8))
	var vpad := float(UI.s(5))
	draw_style_box(_thead_sb, Rect2(pos, Vector2(w, lay.row_h[0])))
	# what is selected: a cell rectangle, text inside one cell, or (selection from / into other blocks) whole cells
	var rect := Rect2i()
	var text_sel := Vector2i(-1, -1)
	var cell_from := -1
	var cell_to := -1
	if from >= 0 and from < to:
		var same := document.sel_start().x == bi and document.sel_end().x == bi
		if same and b.cell_at(from) != b.cell_at(to):
			rect = document.table_rect(bi, from, to)
		elif same:
			text_sel = Vector2i(from, to)
		else:
			cell_from = b.cell_at(from)
			cell_to = b.cell_at(to) if to < b.length() or document.sel_end().x == bi else b.cell_count() - 1
	var focus_cell := -1
	if has_focus() and document.caret.x == bi and rect.size == Vector2i.ZERO:
		focus_cell = b.cell_at(document.caret.y)
	var ci_rid := get_canvas_item()
	for ri in rows:
		var ry := pos.y + lay.row_y[ri]
		if ri > 0:
			draw_rect(Rect2(pos.x, ry, w, thick), line)
		var row: Array = lay.cells[ri]
		for ci in row.size():
			var k := ri * cols + ci
			var cell: Dictionary = row[ci]
			var cl: Lay = cell["lay"]
			var blk: RichBlock = cell["blk"]
			var cell_rect := Rect2(pos.x + lay.col_x[ci], ry, lay.col_w[ci], lay.row_h[ri])
			if rect.has_point(Vector2i(ci, ri)) or (cell_from >= 0 and k >= cell_from and k <= cell_to):
				draw_rect(cell_rect, sel_color)
			var start := int(cell["start"])
			for li in cl.starts.size():
				var rid := cl.tp.get_line_rid(li)
				var org := Vector2(pos.x + lay.col_x[ci] + cpad + _cell_dx(b, lay, cl, li, ci), ry + vpad + cl.tops[li])
				if text_sel.x >= 0:
					var s := maxi(text_sel.x - start, cl.starts[li])
					var e := mini(text_sel.y - start, cl.ends[li])
					if s < e and s < blk.length() + 1:
						for sr: Vector2 in _ts.shaped_text_get_selection(rid, s, e):
							draw_rect(Rect2(org.x + sr.x, org.y, sr.y - sr.x, cl.heights[li] - _line_gap), sel_color)
				if cl.colored:
					_draw_glyph_line(ci_rid, rid, blk, Vector2(org.x, org.y + cl.tp.get_line_ascent(li)), AppTheme.TEXT)
				else:
					cl.tp.draw_line(ci_rid, org, li, AppTheme.TEXT)
			if k == focus_cell:
				draw_style_box(_cell_focus_sb, cell_rect.grow(-thick))
	for ci in range(1, cols):
		draw_rect(Rect2(pos.x + lay.col_x[ci], pos.y, thick, lay.h), line)
	draw_style_box(_table_frame_sb, Rect2(pos, Vector2(w, lay.h)))


## Puts the caret where a right-click in a table landed (unless it hit the selection) and opens the table menu.
func _table_menu(p: Vector2i) -> void:
	var m := build_table_menu(p)
	m.popup_hide.connect(m.queue_free)
	UI._host(self).add_child(m)
	m.position = Vector2i(DisplayServer.mouse_get_position())
	m.popup()


## The table context menu for a right-click at document position `p` (not shown; the caller adds and pops it up).
## Moves the caret to the clicked cell unless the click hit the selection. Rows: cut / copy / paste, insert row above /
## below, insert column left / right, delete row(s) / column(s) (not the last one), align left / center / right
## (radio), Edit as Markdown, Delete table. Every structural row is one undo step.
func build_table_menu(p: Vector2i) -> PopupMenu:
	var doc := document
	var bi := p.x
	var cell := doc.table_cell(p)
	var rect := doc.table_selection()
	var inside := false
	if rect.size != Vector2i.ZERO and doc.caret.x == bi:
		inside = rect.has_point(cell)
	elif doc.has_selection() and doc.sel_start().x == bi and doc.sel_end().x == bi:
		inside = doc.table_cell(doc.sel_start()) == cell
	if not inside:
		doc.set_caret(p)
	queue_redraw()
	var b := doc.blocks[bi]
	var t := doc.table_selection()
	if t.size == Vector2i.ZERO:
		t = Rect2i(doc.table_cell(doc.caret), Vector2i.ONE)
	var items: Array = []
	var align_rows := {}
	if editable:
		items.append([tr("Cut"), "scissors", cut])
	items.append([tr("Copy"), "copy", copy])
	if editable:
		items.append([tr("Paste"), "clipboard", paste])
		items.append(null)
		items.append([tr("Insert row above"), "arrow-up", func() -> void: _table_op(func() -> void: doc.table_insert_row(false))])
		items.append([tr("Insert row below"), "arrow-down", func() -> void: _table_op(func() -> void: doc.table_insert_row(true))])
		items.append([tr("Insert column left"), "arrow-left", func() -> void: _table_op(func() -> void: doc.table_insert_col(false))])
		items.append([tr("Insert column right"), "arrow-right", func() -> void: _table_op(func() -> void: doc.table_insert_col(true))])
		if t.size.y < b.row_count() or t.size.x < maxi(b.cols, 1):
			items.append(null)
		if t.size.y < b.row_count():
			items.append([tr("Delete row") if t.size.y == 1 else tr("Delete %d rows") % t.size.y, "minus", func() -> void: _table_op(func() -> void: doc.table_delete_rows())])
		if t.size.x < maxi(b.cols, 1):
			items.append([tr("Delete column") if t.size.x == 1 else tr("Delete %d columns") % t.size.x, "minus", func() -> void: _table_op(func() -> void: doc.table_delete_cols())])
		items.append(null)
		var cur := doc.table_align()
		for def: Array in [[tr("Align left"), RichTable.LEFT, "align-left"], [tr("Align center"), RichTable.CENTER, "align-center"], [tr("Align right"), RichTable.RIGHT, "align-right"]]:
			var al: int = def[1]
			var on := cur == al or (al == RichTable.LEFT and cur == RichTable.NONE)
			align_rows[items.size()] = def[2]
			items.append([def[0], "", func() -> void: _table_op(func() -> void: doc.table_set_align(al)), {"checked": on, "radio": true}])
		items.append(null)
		items.append([tr("Edit as Markdown"), "code", func() -> void: _table_op(func() -> void: doc.table_to_markdown(bi))])
		items.append([tr("Delete table"), "trash-2", func() -> void: _table_op(func() -> void: doc.table_delete(bi))])
	var m := UI.context_menu_build(items)
	for i: int in align_rows:
		m.set_item_icon(i, RichIcons.icon(str(align_rows[i]), 16))
	return m


func _table_op(op: Callable) -> void:
	if not editable:
		return
	op.call()
	grab_focus()
	_after_action()

# ====================================================================== images

func _resolve_path(b: RichBlock) -> String:
	if image_resolver.is_valid():
		return str(image_resolver.call(b.info, b.mark == "w"))
	var p := b.info.strip_edges()
	if b.mark != "w":
		p = p.uri_file_decode()
	if p.is_empty() or Notes.is_remote_target(p):
		return ""
	p = Platform.local_path(p)
	if p.is_absolute_path():
		return p if FileAccess.file_exists(p) else ""
	if base_dir.is_empty():
		return ""
	var full := base_dir.path_join(p).simplify_path()
	return full if FileAccess.file_exists(full) else ""


func _resolve_image(b: RichBlock, lay: Lay) -> void:
	lay.img_path = _resolve_path(b)
	if lay.img_path.is_empty():
		lay.img_state = "remote" if b.mark != "w" and Notes.is_remote_target(b.info) else "missing"
		lay.tex = null
		return
	var e := RichImage.request(lay.img_path)
	lay.img_state = str(e["state"])
	lay.tex = e.get("tex")


## RichImage finished decoding `path` (group RichImage.GROUP).
func _rich_image_loaded(path: String) -> void:
	var any := false
	for b in document.blocks:
		if b.type == RichBlock.IMAGE and b.lay != null and (b.lay as Lay).img_path == path:
			b.lay = null
			any = true
	if any and _content_w > 0.0:
		_start_lazy()
		queue_redraw()
		_caret_layer.queue_redraw()


func _invalidate_images() -> void:
	var any := false
	for i in document.blocks.size():
		var b := document.blocks[i]
		if b.type == RichBlock.IMAGE:
			b.lay = null
			any = true
	if any and _content_w > 0.0:
		_start_lazy()
		queue_redraw()


func _enter_tree() -> void:
	add_to_group("_rich_editors")
	add_to_group(RichImage.GROUP)

# ====================================================================== input

func _after_action() -> void:
	_pref_x = -1.0
	_reset_blink()
	_ensure_caret_visible()


var _last_caret_block := -1

func _on_selection_changed() -> void:
	var has := document.has_selection()
	var cb := document.caret.x
	var n := document.blocks.size()
	var lb := _last_caret_block
	var img_frame := (cb >= 0 and cb < n and document.blocks[cb].type == RichBlock.IMAGE) \
		or (lb >= 0 and lb < n and document.blocks[lb].type == RichBlock.IMAGE)
	# wave 12: the active cell is outlined -> redraw when the caret is / was in a table
	var in_table := (cb >= 0 and cb < n and document.blocks[cb].type == RichBlock.TABLE) \
		or (lb >= 0 and lb < n and document.blocks[lb].type == RichBlock.TABLE)
	# "Edit as Markdown": the caret left the Markdown of a table -> it becomes a table again
	if lb != cb and lb >= 0 and lb < n and document.blocks[lb].type == RichBlock.RAW and RichTable.is_table(document.blocks[lb].text):
		_restore_ref = document.blocks[lb]
		_restore_later.call_deferred()
	_last_caret_block = cb
	if has or _had_selection or img_frame or in_table:
		queue_redraw()
	_had_selection = has
	_caret_layer.queue_redraw()
	_queue_format()


func _restore_later() -> void:
	if _restore_ref == null:
		return
	var bi := document.blocks.find(_restore_ref)
	_restore_ref = null
	if bi >= 0 and bi != document.caret.x and bi != document.anchor.x:
		document.restore_table(bi)


func _queue_format() -> void:
	if not _format_pending:
		_format_pending = true
		_emit_format.call_deferred()


func _emit_format() -> void:
	_format_pending = false
	format_changed.emit()


var _last_rev := -1

func _emit_changes() -> void:
	if document.revision != _last_rev:
		_last_rev = document.revision
		if document.modified:
			text_changed.emit()


func _ensure_caret_visible() -> void:
	_emit_changes()
	if _content_w <= 0.0:
		return
	var r := _caret_rect(document.caret)
	var m := float(UI.s(8))
	if fit_content:
		if _outer != null:
			var top := get_global_rect().position.y - _outer.get_global_rect().position.y + _outer.scroll_vertical
			if top + r.position.y - m < _outer.scroll_vertical:
				_outer.scroll_vertical = int(top + r.position.y - m)
			elif top + r.end.y + m > _outer.scroll_vertical + _outer.size.y:
				_outer.scroll_vertical = int(top + r.end.y + m - _outer.size.y)
		return
	_update_scrollbar()
	if r.position.y - m < _scroll:
		_scroll_by(r.position.y - m - _scroll)
	elif r.end.y + m > _scroll + size.y:
		_scroll_by(r.end.y + m - size.y - _scroll)


func _link_meta(info: Dictionary) -> String:
	if info.is_empty():
		return ""
	return ("note:" + str(info.get("href", ""))) if bool(info.get("wiki", false)) else str(info.get("href", ""))


# Link under a local point: {} or the link info.
func _link_at_point(local: Vector2) -> Dictionary:
	var pt := _to_content(local)
	var p := _pos_at(pt)
	var b := document.blocks[p.x]
	if not b.is_inline() or b.text.is_empty():
		return {}
	var r := _caret_rect(p)
	if pt.y < r.position.y - _line_gap or pt.y > r.end.y + _line_gap:
		return {}
	# the hit position rounds to the nearest caret: test the characters on both sides
	for off: int in [p.y, p.y - 1]:
		if off < 0 or off >= b.length() or b.lk[off] == 0:
			continue
		var a := _caret_rect(Vector2i(p.x, off)).position.x
		var e := _caret_rect(Vector2i(p.x, off + 1)).position.x
		if (pt.x >= a and pt.x <= e) or e < a:
			return document.links[b.lk[off]]
	return {}


func _task_at_point(local: Vector2) -> int:
	var pt := _to_content(local)
	var bi := _block_at_y(pt.y)
	var b := document.blocks[bi]
	if b.type != RichBlock.LI or b.list != RichBlock.TASK or b.lay == null:
		return -1
	var lay: Lay = b.lay
	if lay.heights.is_empty():
		return -1
	var r := _check_rect(Vector2(_pad.x + _indent(b), _ys[bi]), lay.heights[0] - _line_gap).grow(UI.s(4))
	return bi if r.has_point(pt) else -1


func _get_tooltip(at: Vector2) -> String:
	var info := _link_at_point(at)
	if info.is_empty():
		return ""
	if _opens_on_click(info):
		return _link_meta(info)                   # the card of the link (_make_custom_tooltip)
	return "%s\n%s" % [str(info.get("href", "")), tr("Cmd+click to open")]


func _make_custom_tooltip(for_text: String) -> Object:
	return AppLinks.card(for_text)


func _opens_on_click(info: Dictionary) -> bool:
	return bool(info.get("wiki", false)) or str(info.get("href", "")).begins_with(AppLinks.SCHEME)


## Put a linked text at the caret (and a plain space after it).
func insert_link(shown: String, href: String) -> void:
	if not editable:
		return
	document.insert_link(shown, href)
	document.break_undo()
	_after_action()


## The caret on the screen (the slash menu sits below it).
func caret_screen_rect() -> Rect2:
	var r := _caret_rect(document.caret)
	return Rect2(get_global_rect().position + r.position - Vector2(0, _scroll) + Vector2(_pad.x * 0.0, 0), r.size)


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		_mouse_button(e)
	elif e is InputEventMouseMotion:
		_mouse_motion(e)
	elif e is InputEventPanGesture:
		if _scroll_by(size.y * (e as InputEventPanGesture).delta.y / 8.0):
			accept_event()
	elif e is InputEventKey and e.pressed:
		_key(e)


func _mouse_button(e: InputEventMouseButton) -> void:
	if e.pressed and (e.button_index == MOUSE_BUTTON_WHEEL_UP or e.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		var d := UI.s(56) * maxf(e.factor, 0.2) * (-1.0 if e.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0)
		if _scroll_by(d):
			accept_event()
		return
	if e.button_index == MOUSE_BUTTON_RIGHT and e.pressed:
		grab_focus()
		_context_menu(e.position)
		accept_event()
		return
	if e.button_index != MOUSE_BUTTON_LEFT:
		return
	accept_event()
	if not e.pressed:
		_dragging = false
		_finish_image_drag()
		return
	grab_focus()
	document.break_undo()
	var task := _task_at_point(e.position)
	if task >= 0 and editable:
		document.toggle_check(task)
		_emit_changes()
		return
	var info := _link_at_point(e.position)
	if not info.is_empty() and (e.meta_pressed or e.ctrl_pressed or _opens_on_click(info) and not e.shift_pressed and not e.alt_pressed):
		link_clicked.emit(_link_meta(info))          # links of the app and notes open with a plain click (⌥-click: put the caret)
		return
	var p := _pos_at(_to_content(e.position))
	var now := Time.get_ticks_msec()
	if now - _click_time < 450 and _click_pos.distance_to(e.position) < UI.s(6):
		_click_count += 1
	else:
		_click_count = 1
	_click_time = now
	_click_pos = e.position
	_pref_x = -1.0
	var ib := image_block_at(e.position)
	if ib >= 0 and not e.shift_pressed:
		# notesimg: a click selects the picture, a double-click edits its caption, a drag moves it
		document.set_caret(Vector2i(ib, 0))
		if _click_count >= 2 and editable:
			_click_count = 0
			edit_image(ib)
		elif editable:
			_img_drag = {"bi": ib, "start": e.position, "active": false, "to": -1}
		_reset_blink()
		queue_redraw()
		return
	if _click_count == 2:
		var wr := document.word_range(p)
		document.select(Vector2i(p.x, wr.x), Vector2i(p.x, wr.y))
	elif _click_count >= 3:
		var pb := document.blocks[p.x]
		if pb.type == RichBlock.TABLE:
			var cr := pb.cell_range(pb.cell_at(p.y))
			document.select(Vector2i(p.x, cr.x), Vector2i(p.x, cr.y))
		else:
			document.select(Vector2i(p.x, 0), Vector2i(p.x, pb.length()))
	else:
		document.set_caret(p, e.shift_pressed)
		_dragging = true
	_reset_blink()


func _mouse_motion(e: InputEventMouseMotion) -> void:
	if not _img_drag.is_empty():
		if not bool(_img_drag["active"]) and (_img_drag["start"] as Vector2).distance_to(e.position) > UI.s(6):
			_img_drag["active"] = true
		if bool(_img_drag["active"]):
			if e.position.y < 0.0:
				_scroll_by(e.position.y * 0.5)
			elif e.position.y > size.y:
				_scroll_by((e.position.y - size.y) * 0.5)
			_img_drag["to"] = insert_index_at(e.position)
			if mouse_default_cursor_shape != Control.CURSOR_DRAG:
				mouse_default_cursor_shape = Control.CURSOR_DRAG
			queue_redraw()
		return
	if _dragging:
		if e.position.y < 0.0:
			_scroll_by(e.position.y * 0.5)
		elif e.position.y > size.y:
			_scroll_by((e.position.y - size.y) * 0.5)
		document.set_caret(_pos_at(_to_content(e.position)), true)
		_reset_blink()
		return
	var shape := Control.CURSOR_IBEAM
	if _task_at_point(e.position) >= 0:
		shape = Control.CURSOR_POINTING_HAND
	elif image_block_at(e.position) >= 0:
		shape = Control.CURSOR_ARROW
	elif not _link_at_point(e.position).is_empty() and (e.meta_pressed or e.ctrl_pressed or _opens_on_click(_link_at_point(e.position)) and not e.alt_pressed):
		shape = Control.CURSOR_POINTING_HAND
	if mouse_default_cursor_shape != shape:
		mouse_default_cursor_shape = shape


## Ends an image drag: moves the block when it was dropped somewhere else.
func _finish_image_drag() -> void:
	if _img_drag.is_empty():
		return
	var d := _img_drag
	_img_drag = {}
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	if bool(d["active"]) and int(d["to"]) >= 0 and editable:
		if document.move_block(int(d["bi"]), int(d["to"])):
			_after_action()
	queue_redraw()


func _context_menu(at: Vector2) -> void:
	var ib := image_block_at(at)
	if ib >= 0:
		document.set_caret(Vector2i(ib, 0))
		queue_redraw()
		var img_items: Array = image_menu_provider.call(ib) if image_menu_provider.is_valid() else []
		if img_items.is_empty():
			if editable:
				img_items.append([tr("Edit caption …"), "pencil", func() -> void: edit_image(ib)])
			img_items.append([tr("Copy"), "copy", copy])
			if editable:
				img_items.append(null)
				img_items.append([tr("Remove"), "trash-2", func() -> void: remove_image(ib)])
		UI.context_menu(self, img_items)
		return
	if not document.blocks.is_empty() and _content_w > 0.0:
		var cpt := _to_content(at)
		var tp := _pos_at(cpt)
		if document.blocks[tp.x].type == RichBlock.TABLE and _ensure(tp.x).table_mode \
				and cpt.y >= _ys[tp.x] and cpt.y <= _ys[tp.x] + _hs[tp.x]:
			_table_menu(tp)
			return
	var items: Array = []
	var info := _link_at_point(at)
	if not info.is_empty():
		items.append([tr("Open link"), "external-link", func() -> void: link_clicked.emit(_link_meta(info))])
		items.append(null)
	if editable:
		items.append([tr("Cut"), "scissors", cut])
	items.append([tr("Copy"), "copy", copy])
	if editable:
		items.append([tr("Paste"), "clipboard", paste])
	items.append(null)
	items.append([tr("Select all"), "", select_all])
	UI.context_menu(self, items)


func _line_bounds(p: Vector2i) -> Vector2i:
	var b := document.blocks[p.x]
	var lay := _ensure(p.x)
	if lay.table_mode:
		# the line inside the caret's cell
		var cols := maxi(b.cols, 1)
		var k := b.cell_at(p.y)
		if k / cols >= lay.cells.size():
			return Vector2i(p.y, p.y)
		var cell: Dictionary = lay.cells[k / cols][k % cols]
		var cl: Lay = cell["lay"]
		var blk: RichBlock = cell["blk"]
		var st0 := int(cell["start"])
		var li := _line_index(cl, p.y - st0)
		var ls := cl.starts[li]
		var le := mini(cl.ends[li], blk.length())
		if le > ls and (blk.text[le - 1] == "\n" or (li < cl.starts.size() - 1 and blk.text[le - 1] == " ")):
			le -= 1
		return Vector2i(st0 + ls, st0 + le)
	if b.is_void() or lay.tp == null or lay.starts.is_empty():
		return Vector2i(0, 0)
	var li := _line_index(lay, p.y)
	var s := lay.starts[li]
	var e := mini(lay.ends[li], b.length())
	if e > s and e <= b.length():
		var c := b.text[e - 1]
		if c == "\n" or (li < lay.starts.size() - 1 and c == " "):
			e -= 1
	return Vector2i(s, e)


func _move_vertical(dir: int, extend: bool, page: bool = false) -> void:
	var p := document.caret
	var r := _caret_rect(p)
	if _pref_x < 0.0:
		_pref_x = r.position.x
	var keep := _pref_x
	var target := p
	if page:
		var y := r.position.y + r.size.y * 0.5 + dir * maxf(_view_height() - UI.s(40), UI.s(40))
		if y < 0.0:
			target = Vector2i.ZERO
		elif y > _total_h:
			target = document.doc_end()
		else:
			target = _pos_at(Vector2(_pref_x, y))
	else:
		var lay := _ensure(p.x)
		var li := _line_index(lay, p.y) if lay.tp != null else 0
		var lines := lay.starts.size() if lay.tp != null else 1
		# wave 12: inside a table the "lines" are the lines of the caret's cell; at its first / last line the caret
		# moves to the cell above / below (same column), at the table's edge out of the table
		var tab := Vector2i(-1, -1)          # (row, column) of the caret's cell
		if lay.table_mode and not lay.cells.is_empty():
			var tb := document.blocks[p.x]
			var k := tb.cell_at(p.y)
			tab = Vector2i(k / maxi(tb.cols, 1), k % maxi(tb.cols, 1))
			var cl: Lay = (lay.cells[tab.x][tab.y] as Dictionary)["lay"]
			li = _line_index(cl, p.y - int((lay.cells[tab.x][tab.y] as Dictionary)["start"]))
			lines = cl.starts.size()
		if dir < 0:
			if li > 0:
				target = Vector2i(p.x, _table_hit_line(p.x, tab.x, tab.y, li - 1, _pref_x) if tab.x >= 0 else _hit_line(p.x, li - 1, _pref_x))
			elif tab.x > 0:
				var above: Lay = (lay.cells[tab.x - 1][tab.y] as Dictionary)["lay"]
				target = Vector2i(p.x, _table_hit_line(p.x, tab.x - 1, tab.y, above.starts.size() - 1, _pref_x))
			elif p.x > 0:
				var pl := _ensure(p.x - 1)
				if pl.table_mode:
					target = Vector2i(p.x - 1, _table_edge_hit(p.x - 1, false, _pref_x))
				else:
					target = Vector2i(p.x - 1, _hit_line(p.x - 1, pl.starts.size() - 1, _pref_x))
			else:
				target = Vector2i.ZERO
		else:
			if li < lines - 1:
				target = Vector2i(p.x, _table_hit_line(p.x, tab.x, tab.y, li + 1, _pref_x) if tab.x >= 0 else _hit_line(p.x, li + 1, _pref_x))
			elif tab.x >= 0 and tab.x < lay.cells.size() - 1:
				target = Vector2i(p.x, _table_hit_line(p.x, tab.x + 1, tab.y, 0, _pref_x))
			elif p.x < document.blocks.size() - 1:
				if _ensure(p.x + 1).table_mode:
					target = Vector2i(p.x + 1, _table_edge_hit(p.x + 1, true, _pref_x))
				else:
					target = Vector2i(p.x + 1, _hit_line(p.x + 1, 0, _pref_x))
			else:
				var b := document.blocks[p.x]
				if editable and not extend and (b.is_void() or b.is_verbatim() or b.type == RichBlock.TABLE):
					document.add_paragraph_after(p.x)
					_after_action()
					return
				target = document.doc_end()
	document.set_caret(target, extend)
	_reset_blink()
	_ensure_caret_visible()
	_pref_x = keep


func _key(e: InputEventKey) -> void:
	if key_filter.is_valid() and bool(key_filter.call(e)):
		accept_event()
		return
	var cmd := UI.cmd_pressed(e)
	var alt := e.alt_pressed
	var shift := e.shift_pressed
	# off the Mac Ctrl does by words what ⌥ does there (← → ⌫ ⌦); the ends of a line are Home and End
	if cmd and not alt and not Platform.mac_keys() and e.keycode in [KEY_LEFT, KEY_RIGHT, KEY_BACKSPACE, KEY_DELETE]:
		cmd = false
		alt = true
	var doc := document
	var handled := true
	var was_typed := false
	match e.keycode:
		KEY_LEFT, KEY_RIGHT:
			var right := e.keycode == KEY_RIGHT
			var p := doc.caret
			if doc.has_selection() and not shift and not cmd and not alt:
				p = doc.sel_end() if right else doc.sel_start()
			elif cmd:
				var lb := _line_bounds(p)
				p = Vector2i(p.x, lb.y if right else lb.x)
			elif alt:
				p = doc.next_word(p) if right else doc.prev_word(p)
			else:
				p = doc.next_pos(p) if right else doc.prev_pos(p)
			doc.set_caret(p, shift)
		KEY_UP, KEY_DOWN:
			var down := e.keycode == KEY_DOWN
			if cmd:
				doc.set_caret(doc.doc_end() if down else Vector2i.ZERO, shift)
			else:
				_move_vertical(1 if down else -1, shift)
				accept_event()
				return
		KEY_PAGEUP, KEY_PAGEDOWN:
			_move_vertical(1 if e.keycode == KEY_PAGEDOWN else -1, shift, true)
			accept_event()
			return
		KEY_HOME, KEY_END:
			var at_end := e.keycode == KEY_END
			if cmd:
				doc.set_caret(doc.doc_end() if at_end else Vector2i.ZERO, shift)
			else:
				var lb2 := _line_bounds(doc.caret)
				doc.set_caret(Vector2i(doc.caret.x, lb2.y if at_end else lb2.x), shift)
		KEY_BACKSPACE:
			if not editable:
				pass
			elif cmd and not doc.has_selection():
				var lb3 := _line_bounds(doc.caret)
				if lb3.x < doc.caret.y:
					doc.delete_range(Vector2i(doc.caret.x, lb3.x), doc.caret)
				else:
					doc.backspace()
			else:
				doc.backspace(alt)
		KEY_DELETE:
			if editable:
				doc.delete_forward(alt or cmd)
		KEY_ENTER, KEY_KP_ENTER:
			if not editable:
				pass
			elif cmd:
				doc.add_paragraph_after(doc.sel_end().x)
			elif shift:
				doc.line_break()
			else:
				doc.enter()
		KEY_TAB:
			if editable:
				var b := doc.blocks[doc.caret.x]
				if b.type == RichBlock.TABLE and not cmd and not alt:
					doc.table_tab(-1 if shift else 1)
				elif b.type == RichBlock.LI:
					doc.indent(-1 if shift else 1)
				elif b.is_verbatim() and not shift:
					doc.insert_text("\t")
		KEY_ESCAPE:
			handled = false
		_:
			handled = false
			if cmd and not alt:
				handled = true
				match e.keycode:
					KEY_A:
						doc.select_all()
					KEY_C:
						copy()
					KEY_X:
						if shift:
							apply("strike")
						else:
							cut()
					KEY_V:
						paste()
					KEY_Z:
						if editable:
							if shift:
								doc.redo()
							else:
								doc.undo()
					KEY_Y:
						if editable:
							doc.redo()
					KEY_B:
						apply("bold")
					KEY_I:
						apply("italic")
					KEY_E:
						apply("code")
					KEY_K:
						apply("link")
					_:
						handled = false
			elif cmd and alt and e.keycode >= KEY_0 and e.keycode <= KEY_3:
				handled = true
				apply(["paragraph", "h1", "h2", "h3"][e.keycode - KEY_0])
			if not handled and e.unicode >= 32 and e.unicode != 127 and (not cmd or (e.ctrl_pressed and e.alt_pressed and not e.meta_pressed)):
				handled = true
				if editable:
					var ch := String.chr(e.unicode)
					doc.insert_text(ch)
					doc.autoformat(ch)
					was_typed = true
					typed.emit(ch)
	if not handled:
		return
	accept_event()
	if not was_typed:
		doc.break_undo()
	_after_action()
