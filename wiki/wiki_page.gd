class_name WikiPage
extends VBoxContainer
## A wiki entry by its template (plan docs/PLAN-wiki-merge.md §4.2–4.4), to read and to edit in place:
##   head in the template's colour (WikiPageParts): applies to (world / campaign; moves
##   the file) · what the players of the current campaign know (unknown | rumour + what they heard | known) · map · ⋯
##   the template's symbol, category and name (menu: change template, edit template), title, short description, states
##   (quest status, attitude …) as pills, tags · tabs of the template (hidden ones left out; counts of computed lists) and own tabs
##   (below "%% dmc:tabs %%") · the sections of the tab · a column beside them: the picture in its own format, the
##   short fields, the entries around it (foldable; folded it is not worked out).
## Edit mode: inputs for every field (select fields: WikiSelect), Markdown editors for text sections, editors for
## checklists, wares and relations, "+ Tab". Saves by itself (0.6 s) and on flush().
## Players' view (players = campaign id): unknown → nothing; rumour → the title and what they heard; known → everything
## but the secrets, the GM callouts, held sections / tabs and pages they do not know.

signal open_page(id: String)
signal saved
signal edit_template(key: String)
signal menu_requested
signal edit_requested

const CharacterSheet := preload("res://people/character_sheet.gd")
const NpcPanel := preload("res://people/npc_panel.gd")
const SAVE_DELAY := 0.6
const GM_TINT := Color("#d4a44c")
const OWN := "own:"
const SHORT_TEXT := 420                  # longest text (characters) that shows as a tile beside others
const MAX_TILES := 60                    # more entries in a list than this: plain rows without pictures
const AROUND_OPEN := "wiki_around_open"  # setting: the diagram "Around it" is unfolded
const SHOWN := "shown"                   # meta of a number field's LineEdit: the text it was given (unchanged = not read back)
const NOTED := "noted"                   # meta of a number field's LineEdit: the texts it put into the note (a correction replaces them)

var note: Dictionary = {}
var wid := ""
var tpl: Dictionary = {}
var players := ""                        # players' view of this campaign ("" = the GM)
var cid := ""                            # the current campaign (knowledge, "applies to", party)
var editing := false
var tab := ""
var compact := false

var _ctx: WikiSource.Ctx
var _timer: Timer
var _dirty := false
var _refill := false                     # the page changed outside: the editors hold old text until _refill_now()
var _loading := false
var _title_edit: LineEdit
var _title_was := ""                     # the title field's text as filled or saved (a changed one waits until the field is left)
var _summary_edit: LineEdit
var _tags_edit: TagField
var _field_edits: Dictionary = {}        # field key -> Control (LineEdit / SpinBox / OptionButton) for plain fields
var _values: Dictionary = {}             # select field key -> refs (edit mode)
var _values_was: Dictionary = {}         # the same as filled or saved
var _texts: Dictionary = {}              # section key | "own:<name>" -> MarkdownEditor
var _lists: Dictionary = {}              # section key -> Array (checklist / wares / relations rows being edited)
var _lists_was: Dictionary = {}          # the same as filled or saved
var _sheet: Control
var _todo: Array = []                     # [WeakRef TextureRect, page id, func when there is a picture]: tiles still without their picture
var _body_box: VBoxContainer
var _stamp: Array = []                   # WikiStamp of what is shown (see is_current)
var _files: Dictionary = {}              # picture file shown -> its file time
var _link_titles: Array = []             # titles that become links in the texts
var _from_timer := false                 # save_now() runs from the timer (the GM may still be typing)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(10))
	_timer = Timer.new()
	_timer.one_shot = true
	set_process(false)
	_timer.wait_time = SAVE_DELAY
	_timer.timeout.connect(func() -> void:
		_from_timer = true
		save_now()
		_from_timer = false)
	add_child(_timer)
	App.workspace_leaving.connect(flush)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and editing:
		flush()


func _exit_tree() -> void:
	if editing:
		flush()


## Does the page show exactly this already, and nothing it shows changed since it was built (WikiStamp and the times of its
## picture files)? Then show_page() can be left out. Never while editing.
func is_current(id: String, view: String, current: String) -> bool:
	if editing or note.is_empty() or _stamp.is_empty() or str(note["id"]) != id or players != view or cid != (current if not current.is_empty() else view):
		return false
	Notes.get_note(id)                          # (sees a file changed outside)
	if _stamp != WikiStamp.of(wid, [cid, players]):
		return false
	for f: String in _files:
		if f.is_empty() or _file_time(f) != int(_files[f]):
			return false
	return true


## A picture file the page shows; "" = one that is missing (it may come any time: the page is never current then).
func _uses_file(f: String) -> void:
	_files[f] = _file_time(f)


static func _file_time(f: String) -> int:
	return FileAccess.get_modified_time(f) if not f.is_empty() and FileAccess.file_exists(f) else 0


## Show a page. view: players' campaign ("" = GM); current: the current campaign; edit: edit mode.
func show_page(n: Dictionary, view: String, current: String, edit: bool = false) -> void:
	if not note.is_empty() and str(n.get("id", "")) != str(note.get("id", "")):
		flush()
		tab = ""
	elif editing and not edit:
		flush()
	elif editing:                               # built anew: what is not saved yet goes first
		for k: String in _texts:
			(_texts[k] as MarkdownEditor).flush()
		if _dirty or _title_changed():
			save_now()
	note = Notes.get_note(str(n.get("id", ""))) if not n.is_empty() else {}
	players = view
	cid = current if not current.is_empty() else view
	editing = edit and players.is_empty() and not note.is_empty()
	_build()


func _clear() -> void:
	_stamp = []
	_files.clear()
	_link_titles.clear()
	for c: Node in get_children():
		if c != _timer:
			remove_child(c)
			c.queue_free()
	_refill = false
	_field_edits.clear()
	_values.clear()
	_values_was.clear()
	_texts.clear()
	_lists.clear()
	_lists_was.clear()
	_sheet = null
	_todo.clear()
	_title_edit = null
	_summary_edit = null
	_tags_edit = null


func _build() -> void:
	_loading = true
	_clear()
	if note.is_empty():
		_loading = false
		return
	wid = Wiki.world_id_of(note)
	_stamp = WikiStamp.of(wid, [cid, players])   # before anything is read: a change while building counts
	tpl = WikiTpl.get_tpl(wid, Wiki.kind_of(note))
	_ctx = WikiSource.Ctx.new(wid, cid, note, tpl)
	var state := Wiki.known(players, str(note["id"])) if not players.is_empty() else "known"
	if not players.is_empty() and state != "known":
		add_child(_header())
		_players_limited(state)
		_loading = false
		return
	add_child(_head())
	var tabs := _tabs()
	if tab.is_empty() or not tabs.any(func(t: Array) -> bool: return str(t[0]) == tab):
		tab = str(tabs[0][0]) if not tabs.is_empty() else ""
	if tabs.size() > 1 or editing:
		add_child(_tab_bar(tabs))
	_body_box = UI.vbox([], 14)
	_body_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fill_tab()
	var profile := _profile()
	if compact or profile == null and editing:
		add_child(_body_box)
		if profile != null:
			add_child(profile)
	else:
		var side := UI.vbox([], 12)
		if profile != null:
			side.add_child(profile)
		var near := _neighbours() if not editing else null
		if near != null:
			side.add_child(near)
		if side.get_child_count() > 0:
			add_child(WikiPageParts.Columns.new().setup(_body_box, side))
		else:
			side.free()                          # never in the tree: nothing else would free it
			add_child(_body_box)
	_loading = false


func _plain(l: Label) -> Label:
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


func _t(s: String) -> String:
	return I18n.t(s)

# ================================================================ header

func _color() -> Color:
	return AppTheme.ink(Color(str(tpl.get("color", WikiTpl.DEFAULT_COLOR))))


func _icon() -> String:
	var i := str(tpl.get("icon", ""))
	return i if not i.is_empty() else "file-text"


## The head: what applies to the entry, the template's symbol, category and name, title, states and tags on a wash of
## the template's colour.
func _head() -> Control:
	var h := WikiPageParts.Head.new()
	h.name = "PageHead"
	h.color = _color()
	var pad := UI.s(10 if compact else 14)
	for side: String in ["left", "right", "top", "bottom"]:
		h.add_theme_constant_override("margin_" + side, pad)
	h.add_theme_constant_override("margin_left", pad + UI.s(6))
	var titles := _titles()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(UI.vbox([_header(), UI.hbox([WikiPageParts.emblem(_icon(), _color(), 40 if compact else 60), titles], 14)], 10))
	return h


## "PEOPLE · NPC", the menu of the template.
func _template_button() -> Control:
	var cat := WikiSmart.category_label(wid, WikiTpl.category_of(wid, Wiki.kind_of(note)))
	var label := _t(str(tpl.get("label", "")))
	var tb := UI.button((cat + "  ·  " + label if not cat.is_empty() and cat != label else label).to_upper(), "chevron-down" if players.is_empty() else "", _template_menu, "Flat",
		_t("Template of this entry"))
	tb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	tb.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	tb.add_theme_font_size_override("font_size", UI.s(12))
	tb.add_theme_constant_override("icon_max_width", UI.s(12))
	for st: String in ["normal", "disabled", "hover", "pressed"]:
		var box := AppTheme.sb(Color(_color(), 0.0 if st in ["normal", "disabled"] else 0.15), 4, Color.TRANSPARENT, 0, 4, 1)
		box.content_margin_left = 0.0
		tb.add_theme_stylebox_override(st, box)
	for c: String in ["font_color", "font_disabled_color", "font_hover_color", "font_pressed_color", "icon_normal_color", "icon_hover_color", "icon_pressed_color"]:
		tb.add_theme_color_override(c, _color())
	tb.name = "TemplateChip"
	tb.disabled = not players.is_empty()
	return tb


func _header() -> Control:
	var row := UI.flow([], 6)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var right := UI.hbox([], 6)
	right.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var camp := str(note.get("campaign", ""))
	var scope_text := _t("World") if camp.is_empty() else str(Campaigns.get_campaign(camp).get("name", _t("Campaign")))
	var sb := UI.button(scope_text, "globe" if camp.is_empty() else "scroll", _scope_menu, "Chip", _t("Applies to: the whole world or one campaign"))
	sb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	sb.name = "ScopeChip"
	sb.disabled = not players.is_empty()
	row.add_child(sb)
	if players.is_empty() and not cid.is_empty() and Wiki.world_of(cid).get("id", "") == wid:
		row.add_child(_knowledge())
	var spot := WikiText.marker(note)
	if not spot.is_empty():
		var to := {"region_id": spot["region_id"]} if not str(spot["region_id"]).is_empty() else {"place_id": spot["place_id"]}
		right.add_child(UI.icon_button("map", _t("Show on the map"), func() -> void:
			var camp_id := WorldContext.campaign_id(wid) if players.is_empty() else players
			if camp_id.is_empty():
				App.navigate("world", {"world_id": wid, "tab": "settings", "group": "maps"}.merged(to))
			else:
				App.navigate("campaigns", {"campaign_id": camp_id, "tab": "atlas"}.merged(to))))
	if players.is_empty():
		var more := UI.icon_button("ellipsis", _t("More about this entry"), func() -> void: menu_requested.emit())
		more.name = "PageMenu"
		right.add_child(more)
	return UI.hbox([row, right], 6)


## unknown | rumour | known for the current campaign; a rumour gets a line for what the players heard.
func _knowledge() -> Control:
	var id := str(note["id"])
	var state := Wiki.known(cid, id)
	var seg := UI.hbox([], 0)
	seg.name = "Knowledge"
	for s: String in Wiki.STATES:
		var b := UI.button(_t(WikiPagePanel.STATE_LABELS[s]), WikiPagePanel.STATE_ICONS[s], func() -> void:
			if Wiki.known(cid, id) != s:
				Wiki.set_known(cid, id, s)
				_rebuild_keep(), "Chip", _t("What the players of “%s” know of it") % str(Campaigns.get_campaign(cid).get("name", "")))
		b.name = "Know_" + s
		b.toggle_mode = true
		b.set_pressed_no_signal(s == state)
		if s == state:
			b.add_theme_color_override("font_color", AppTheme.ink(WikiPagePanel.STATE_COLORS[s]))
			b.add_theme_color_override("font_pressed_color", AppTheme.ink(WikiPagePanel.STATE_COLORS[s]))
			b.add_theme_color_override("icon_normal_color", AppTheme.ink(WikiPagePanel.STATE_COLORS[s]))
			b.add_theme_color_override("icon_pressed_color", AppTheme.ink(WikiPagePanel.STATE_COLORS[s]))
		seg.add_child(b)
	if state != "rumour":
		return seg
	var heard := UI.line_edit(_t("What they heard (may be wrong) …"), Wiki.rumour(cid, id))
	heard.name = "RumourText"
	heard.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	heard.custom_minimum_size.x = UI.s(220)
	var store := func(_t2: Variant = null) -> void: Wiki.set_rumour(cid, id, heard.text)
	heard.text_submitted.connect(store)
	heard.focus_exited.connect(store)
	return UI.hbox([seg, heard], 6)


func _template_menu() -> void:
	var key := Wiki.kind_of(note)
	var items: Array = [[_t("Edit the template …"), "settings", func() -> void: edit_template.emit(key)]]
	var change: Array = []
	for k: String in WikiTpl.enabled(wid):
		if k == key or k in ["pc", "party"] or key in ["pc", "party"]:
			continue
		var t := WikiTpl.get_tpl(wid, k)
		change.append([_t(str(t["label"])), str(t.get("icon", "file-text")), func() -> void: _change_template(k)])
	if not change.is_empty():
		items.append(null)
		items.append([_t("Change the template to …"), "", Callable()])
		items.append_array(change)
	UI.context_menu(self, items)


func _change_template(key: String) -> void:
	if str(note.get("campaign", "")).is_empty() and WorldPrefs.refuse(wid):
		return
	flush()
	var n := Notes.get_note(str(note["id"]))
	if n.is_empty():
		return
	if key in ["npc", "enemy"] and Wiki.kind_of(n) in ["npc", "enemy"]:
		n["extra"]["dmc_kind"] = key
	else:
		n["extra"]["dmc_kind"] = key
	Notes.save_note(n)
	tab = ""
	saved.emit()
	show_page(n, players, cid, editing)


func _scope_menu() -> void:
	if str(note.get("campaign", "")).is_empty() and WorldPrefs.refuse(wid):
		return
	var id := str(note["id"])
	var here := str(note.get("campaign", ""))
	var items: Array = []
	items.append([("✓ " if here.is_empty() else "") + _t("The whole world"), "globe", func() -> void: _move_scope(id, "")])
	for c: Dictionary in Wiki.campaigns_of(wid):
		var c_id := str(c["id"])
		items.append([("✓ " if here == c_id else "") + _t("Only the campaign “%s”") % str(c["name"]), "scroll", func() -> void: _move_scope(id, c_id)])
	UI.context_menu(self, items)


func _move_scope(id: String, to: String) -> void:
	flush()
	if not WikiScope.move(id, to):
		App.toast(_t("The entry could not be moved."), "warning")
		return
	saved.emit()
	show_page(Notes.get_note(id), players, cid, editing)


func _rebuild_keep() -> void:
	show_page(Notes.get_note(str(note["id"])), players, cid, editing)

# ================================================================ players' view of a page they do not know (well)

func _players_limited(state: String) -> void:
	var title := UI.h1(str(note["title"]))
	_plain(title)
	if state == "unknown":
		add_child(UI.empty_state("eye-off", _t("The players do not know this entry"), _t("It does not show for them.")))
		return
	add_child(title)
	var heard := Wiki.rumour(players, str(note["id"]))
	var p := UI.panel(UI.margin(UI.vbox([UI.hbox([UI.icon_rect("message-square", 15, AppTheme.ink(WikiPagePanel.STATE_COLORS["rumour"])),
		UI.label(_t("Only heard of it"), "Bold")], 6), _plain(UI.paragraph(heard if not heard.is_empty() else _t("Nothing more is known.")))], 6), 12), "Card")
	add_child(p)

# ================================================================ title, summary, tags

## The fields that tell a state (quest status, attitude, threat …): {field key: [text, colour, label]}, read mode only.
func _states() -> Dictionary:
	var out := {}
	if editing:
		return out
	for f: Dictionary in tpl.get("fields", []):
		var key := str(f["key"])
		if not WikiPageParts.STATE_KEYS.has(key):
			continue
		var v := ""
		if str(f["type"]) == "scale":
			v = str(Wiki.field(note, key))
		elif str(f["type"]) == "select":
			var refs := WikiSource.read(_ctx, note, f)
			if refs.size() == 1 and str(refs[0]).begins_with("opt/"):
				v = str(refs[0]).substr(4)
		if not WikiPageParts.TONES.has(v):
			continue
		var l := _field_view(f) as Control
		var text := (l as Label).text if l is Label else ((l.get_child(0) as Label).text if l != null and l.get_child_count() > 0 and l.get_child(0) is Label else "")
		if l != null:
			l.free()
		if not text.is_empty():
			out[key] = [text, WikiPageParts.tone(v), _t(str(f["label"]))]
	return out


func _titles() -> Control:
	var box := UI.vbox([], 4)
	box.add_child(_template_button())
	if editing:
		_title_edit = UI.line_edit(_t("Title"), str(note["title"]))
		_title_edit.name = "TitleEdit"
		_title_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_title_edit.add_theme_font_size_override("font_size", UI.s(22))
		# a new title renames the links in the other pages: saved when the field is left (or by flush), never half typed
		_title_was = _title_edit.text
		_title_edit.text_submitted.connect(func(_x: String) -> void: save_now())
		_title_edit.focus_exited.connect(func() -> void:
			if not _loading and _title_changed():
				save_now())
		_summary_edit = UI.line_edit(_t("Short description (one line, shows in lists and cards)"), str(Wiki.field(note, "summary")))
		_summary_edit.name = "SummaryEdit"
		_summary_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_summary_edit.text_changed.connect(func(_x: String) -> void: _mark())
		_tags_edit = TagField.new().setup("notes", note.get("tags", []), _tag_counts)
		_tags_edit.name = "Tags"
		_tags_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_tags_edit.changed.connect(_mark)
		box.add_child(_title_edit)
		box.add_child(_summary_edit)
		box.add_child(UI.hbox([UI.icon_rect("tags", 15, AppTheme.MUTED), _tags_edit], 6))
		return box
	var title := UI.h2(str(note["title"])) if compact else UI.h1(str(note["title"]))
	_plain(title)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)
	var summary := str(Wiki.field(note, "summary")).strip_edges()
	if not summary.is_empty():
		var s := _plain(UI.paragraph(summary))
		s.add_theme_color_override("font_color", AppTheme.TEXT.lerp(AppTheme.MUTED, 0.5))
		box.add_child(s)
	var tags: Array = note.get("tags", [])
	var states := _states()
	if not tags.is_empty() or not states.is_empty():
		var chips: Array = []
		for k: String in states:
			var st: Array = states[k]
			var p := WikiPageParts.pill("%s: %s" % [st[2], st[0]], st[1])
			p.name = "State_" + k
			chips.append(p)
		for t: Variant in tags:
			chips.append(WikiPageParts.pill("#" + str(t), AppTheme.MUTED))
		box.add_child(UI.flow(chips, 8))
	return box

# ================================================================ tabs

## [[key, label, own]] the page shows: the template's visible tabs, then the own tabs (players: held tabs left out).
func _tabs() -> Array:
	var out: Array = []
	var hidden := WikiSections.hidden_tabs(note)
	for t: Array in WikiTpl.visible_tabs(tpl, hidden):
		var key := str(t[0])
		if not players.is_empty():
			if Wiki.is_held(players, str(note["id"]), "tab:" + key):
				continue
			var secs := WikiTpl.sections_in(tpl, key).filter(func(s: String) -> bool: return s != "secret")
			if secs.is_empty():
				continue
		out.append([key, _t(str(t[1])), false])
	for name: String in WikiSections.tab_names(note):
		if not players.is_empty() and Wiki.is_held(players, str(note["id"]), "tab:" + name):
			continue
		if hidden.has(OWN + name):
			continue
		out.append([OWN + name, name, true])
	return out


func _tab_bar(tabs: Array) -> Control:
	var row := UI.flow([], 4)                 # no room: the rest goes to a second line
	row.name = "Tabs"
	var group := ButtonGroup.new()
	for t: Array in tabs:
		var key := str(t[0])
		var label := str(t[1])
		var n := _tab_count(key)
		var b := UI.button(label + ("  %d" % n if n > 0 else ""), str(WikiPageParts.TAB_ICONS.get(key, "bookmark" if bool(t[2]) else "file-text")), func() -> void:
			if tab != key:
				_collect_texts()
				tab = key
				_rebuild_tab(), "Tab")
		b.name = "Tab_" + key.replace(":", "_")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.toggle_mode = true
		b.button_group = group
		b.add_theme_constant_override("icon_max_width", UI.s(15))
		b.add_theme_color_override("icon_normal_color", AppTheme.MUTED)
		for c: String in ["icon_pressed_color", "icon_hover_color", "icon_hover_pressed_color"]:
			b.add_theme_color_override(c, _color())
		b.set_pressed_no_signal(key == tab)
		if editing and bool(t[2]):
			b.gui_input.connect(func(e: InputEvent) -> void:
				if e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
					_own_tab_menu(key.substr(OWN.length())))
		row.add_child(b)
	if editing:
		var add := UI.button(_t("+ Tab"), "", _add_tab, "Flat", _t("A tab of its own for this entry"))
		add.name = "AddTab"
		row.add_child(add)
		var hide := UI.icon_button("eye-off", _t("Hide tabs of the template on this entry"), _hide_tabs_menu, 14)
		row.add_child(hide)
	return row


func _tab_count(key: String) -> int:
	if key.begins_with(OWN):
		return 0
	var total := 0
	for s: String in WikiTpl.sections_in(tpl, key):
		var c := WikiComputed.count(_ctx, note, s)
		if c > 0:
			total += c
		elif s == "relations":
			total += WikiRelations.of_page(note).size()
	return total


func _rebuild_tab() -> void:
	for c: Node in _body_box.get_children():
		_body_box.remove_child(c)
		c.queue_free()
	_texts.clear()
	_lists.clear()
	_lists_was.clear()
	_sheet = null
	_todo.clear()
	_link_titles.clear()
	_fill_tab()
	var bar := find_child("Tabs", true, false)
	if bar != null:
		for b: Node in bar.get_children():
			if b is Button and (b as Button).toggle_mode:
				(b as Button).set_pressed_no_signal(b.name == "Tab_" + tab.replace(":", "_"))


func _add_tab() -> void:
	UI.prompt(self, _t("New tab"), _t("Name"), "", func(name: String) -> void:
		var nm := name.strip_edges()
		if nm.is_empty():
			return
		flush()
		var n := Notes.get_note(str(note["id"]))
		if WikiSections.tab_names(n).has(nm):
			App.toast(_t("This entry already has a tab “%s”.") % nm, "warning")
			return
		WikiSections.set_tab(n, nm, "")
		if not WikiSections.tab_names(n).has(nm):
			# an empty tab is kept by its heading only once it has text: give it a line
			WikiSections.set_tab(n, nm, " ")
		NotesOps.save(n)
		tab = OWN + nm
		saved.emit()
		_rebuild_keep())


func _own_tab_menu(name: String) -> void:
	UI.context_menu(self, [
		[_t("Rename …"), "pencil", func() -> void:
			UI.prompt(self, _t("Rename tab"), _t("Name"), name, func(nn: String) -> void:
				flush()
				var n := Notes.get_note(str(note["id"]))
				if WikiSections.rename_tab(n, name, nn.strip_edges()):
					NotesOps.save(n)
					tab = OWN + nn.strip_edges()
					saved.emit()
					_rebuild_keep())],
		[_t("Move left"), "arrow-left", func() -> void: _move_tab(name, -1)],
		[_t("Move right"), "arrow-right", func() -> void: _move_tab(name, 1)],
		null,
		[_t("Remove the tab …"), "trash-2", func() -> void:
			UI.confirm(self, _t("Remove tab"), _t("Remove the tab “%s” with its text?") % name, func() -> void:
				flush()
				var n := Notes.get_note(str(note["id"]))
				WikiSections.remove_tab(n, name)
				NotesOps.save(n)
				tab = ""
				saved.emit()
				_rebuild_keep(), _t("Remove"))],
	])


func _move_tab(name: String, delta: int) -> void:
	flush()
	var n := Notes.get_note(str(note["id"]))
	var names := WikiSections.tab_names(n)
	var i := names.find(name)
	if i < 0:
		return
	WikiSections.move_tab(n, name, clampi(i + delta, 0, names.size() - 1))
	NotesOps.save(n)
	saved.emit()
	_rebuild_keep()


func _hide_tabs_menu() -> void:
	var hidden := WikiSections.hidden_tabs(note)
	var items: Array = []
	for t: Array in tpl["tabs"]:
		if bool(t[2]):
			continue
		var key := str(t[0])
		var on := hidden.has(key)
		items.append([("✓ " if not on else "   ") + _t(str(t[1])), "", func() -> void:
			flush()
			var n := Notes.get_note(str(note["id"]))
			WikiSections.set_tab_hidden(n, key, not on)
			Notes.save_note(n)
			saved.emit()
			_rebuild_keep()])
	UI.context_menu(self, items)

# ================================================================ sections of the tab

func _fill_tab() -> void:
	if tab.begins_with(OWN):
		var name := tab.substr(OWN.length())
		var text := WikiSections.tab_text(note, name).strip_edges()
		if not editing:
			text = _without_secret(text)
		if editing:
			_body_box.add_child(_text_editor(tab, text, 320))
		else:
			_body_box.add_child(_rich(text) if not text.is_empty() else _nothing("bookmark", _t("Nothing written yet.")))
		return
	var any := false
	var short: Array = []                    # short texts in a row (appearance, personality, goals …): tiles side by side
	for s: String in WikiTpl.sections_in(tpl, tab):
		var c := _section(s)
		if c == null:
			continue
		any = true
		if not editing and s.begins_with("f:") and str(WikiTpl.find_field(tpl, s.substr(2)).get("type", "")) == "longtext" \
				and WikiSections.get_text(str(note.get("body", "")), s, tpl).length() <= SHORT_TEXT:
			short.append(c)
			continue
		_add_short(short)
		_body_box.add_child(c)
	_add_short(short)
	if not any:
		_body_box.add_child(_nothing(str(WikiPageParts.TAB_ICONS.get(tab, _icon())),
			_t("Nothing written yet. “Edit” opens the fields and texts.") if players.is_empty() else _t("Nothing the players may read yet.")))


func _add_short(list: Array) -> void:
	if list.size() == 1:
		_body_box.add_child(list[0])
	elif list.size() > 1:
		var flow := UI.flow([], 10)
		flow.name = "ShortTexts"
		for c: Control in list:
			var p := UI.panel(c, "")
			p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, Color(_color(), 0.25), 1, 14, 10))
			p.custom_minimum_size.x = UI.s(220)
			p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			flow.add_child(p)
		_body_box.add_child(flow)
	list.clear()


## An empty tab: its symbol, a line of text and the way to write something.
func _nothing(icon: String, text: String) -> Control:
	if compact or editing:
		return UI.muted(text, true)
	var l := UI.muted(text, true)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var ic := UI.icon_rect(icon, 40, Color(_color(), 0.55))
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var box := UI.vbox([ic, l], 10)
	box.name = "EmptyTab"
	if players.is_empty():
		var b := UI.button(_t("Edit"), "pencil", func() -> void: edit_requested.emit())
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		box.add_child(b)
	return UI.margin(box, 12, 36)


## One section (null = nothing to show).
func _section(s: String) -> Control:
	var id := str(note["id"])
	if not players.is_empty() and (s == "secret" or Wiki.is_held(players, id, s)):
		return null
	var info := WikiTplStd.section_info(s)
	var kind := str(info[2]) if not info.is_empty() else ""
	var content: Control = null
	if s == "body":
		content = _text_section(s, 260)
	elif s == "secret":
		content = _text_section(s, 140)
	elif s.begins_with("f:"):
		var f := WikiTpl.find_field(tpl, s.substr(2))
		match str(f.get("type", "")):
			"checklist":
				content = _checklist(s)
			"wares":
				content = _wares(s)
			_:
				content = _text_section(s, 140)
	elif s == "relations":
		content = _relations()
	elif s == "refs":
		content = _refs()
	elif s == "combat":
		content = _combat()
	elif s == "sheet":
		content = _sheet_embed()
	elif s == "pc_combat":
		content = _pc_combat()
	elif s == "party":
		content = _party()
	elif s == "feast":
		content = _feast()
	elif kind == "computed" or s.begins_with("via:"):
		content = _computed(s)
	if content == null:
		return null
	var title := _t(WikiTpl.section_label(tpl, s))
	var tint := AppTheme.ink(GM_TINT) if s == "secret" else _color()
	var head := WikiPageParts.head(title, WikiPageParts.section_icon(s), tint)
	if s == "secret":
		(head.get_child(1) as Label).add_theme_color_override("font_color", AppTheme.ink(GM_TINT))
	elif players.is_empty() and not cid.is_empty() and Wiki.known(cid, id) != "unknown" and s != "secret":
		var held := Wiki.is_held(cid, id, s)
		var eye := UI.icon_button("eye-off" if held else "eye", _t("Held back: the players do not see this part yet") if held else _t("The players see this part (click to hold it back)"),
			func() -> void:
				Wiki.set_held(cid, id, s, not held)
				_rebuild_tab(), 13)
		eye.name = "Eye_" + s.replace(":", "_")
		if held:
			eye.modulate = Color(1, 1, 1, 0.6)
		head.add_child(eye)
	var box := UI.vbox([head, content], 8)
	box.name = "Section_" + s.replace(":", "_")
	if s == "secret":
		var p := UI.panel(box, "")
		var sb := AppTheme.sb(AppTheme.SURFACE2.blend(Color(GM_TINT, 0.10)), 6, Color(GM_TINT, 0.0), 0, 14, 10)
		sb.border_width_left = UI.s(3)
		sb.border_color = GM_TINT
		p.add_theme_stylebox_override("panel", sb)
		return p
	return box


func _text_section(s: String, min_h: float) -> Control:
	var text := WikiSections.get_text(str(note.get("body", "")), s, tpl).strip_edges()
	if editing:
		return _text_editor(s, text, min_h)
	if text.is_empty():
		return null
	if s != "secret":
		text = _without_secret(text)
	return _rich(text) if not text.is_empty() else null


## A text to read without the GM's callouts: the players never get one, the GM reads the secret in its own section (in
## older notes it stands inside the last section or tab).
func _without_secret(text: String) -> String:
	if not players.is_empty():
		return Wiki.strip_gm(text)
	var secret := Wiki.gm_text(text)
	return Wiki.with_gm_text(text, "") if not secret.is_empty() and secret == Wiki.gm_text(str(note.get("body", ""))) else text


func _text_editor(key: String, text: String, min_h: float) -> MarkdownEditor:
	var md := MarkdownEditor.new()
	md.name = "Editor_" + key.replace(":", "_")
	md.term_place = "wiki"
	md.custom_minimum_size.y = UI.s(min_h)
	md.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	md.set_note(note)
	md.load_text(text)
	md.text_changed.connect(func(_x: String) -> void: _mark())
	md.link_clicked.connect(_on_link)
	_texts[key] = md
	return md


func _rich(md: String) -> RichTextLabel:
	if _link_titles.is_empty():
		for p: Dictionary in _ctx.pages():
			if players.is_empty() or Wiki.known(players, str(p["id"])) != "unknown":
				_link_titles.append(str(p["title"]))
	for ref: Dictionary in Notes.attachment_refs(md, note):
		if not bool(ref["remote"]):
			_uses_file(str(ref["abs_path"]))
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = true
	rt.scroll_active = false
	rt.selection_enabled = true
	rt.context_menu_enabled = true
	rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rt.meta_underlined = true
	rt.text = TermLinker.markdown_bb(WikiText.autolink(md, _link_titles, str(note["title"])), {"place": "wiki"}, {"base_dir": Notes.note_dir(note)})
	rt.meta_clicked.connect(func(meta: Variant) -> void: _on_link(str(meta)))
	AppLinks.wire(rt, self)
	rt.tree_entered.connect(func() -> void: MarkdownEditor.ensure_styles(rt), CONNECT_ONE_SHOT)
	return rt


## A link: pages open here, typed links of pages too; other links of the app their window.
func _on_link(meta: String) -> void:
	if meta.begins_with("note:"):
		var t := meta.trim_prefix("note:")
		var pid := Wiki.find(wid, t)
		if pid.is_empty():
			pid = NotesOps.find_by_title(t)
		if not pid.is_empty():
			open_page.emit(pid)
		else:
			App.toast(_t("There is no page “%s” yet.") % NotesOps.link_title(t), "info")
		return
	if meta.begins_with(TypeLinks.SCHEME):
		var r := TypeLinks.resolve(meta)
		if str(r["kind"]) == "page" and bool(r["exists"]):
			open_page.emit(str(r["id"]))
			return
	if AppLinks.handle(self, meta):
		return
	if meta.begins_with("http://") or meta.begins_with("https://"):
		OS.shell_open(meta)

# ================================================================ lists: checklist, wares, relations, computed

func _checklist(s: String) -> Control:
	var md := WikiSections.get_text(str(note.get("body", "")), s, tpl)
	var items := WikiSections.checklist(md)
	if editing:
		var rows: Array = items.duplicate(true)
		_lists[s] = rows
		_lists_was[s] = items.duplicate(true)
		var box := UI.vbox([], 4)
		var redraw := func(self_ref: Callable) -> void:
			UI.clear(box)
			for i in rows.size():
				var it: Dictionary = rows[i]
				var cb := UI.check("", bool(it["done"]), func(on: bool) -> void:
					it["done"] = on
					_mark())
				var le := UI.line_edit(_t("Step"), str(it["text"]), func(t: String) -> void:
					it["text"] = t
					_mark())
				le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var idx := i
				var rm := UI.icon_button("x", _t("Remove"), func() -> void:
					rows.remove_at(idx)
					_mark()
					self_ref.call(self_ref), 12)
				box.add_child(UI.hbox([cb, le, rm], 6))
			box.add_child(UI.button(_t("+ Step"), "", func() -> void:
				rows.append({"text": "", "done": false})
				self_ref.call(self_ref), "Flat"))
		redraw.call(redraw)
		return box
	if items.is_empty():
		return null
	var ticked := func(list: Array) -> int: return list.filter(func(x: Dictionary) -> bool: return bool(x["done"])).size()
	var bar := WikiPageParts.progress(ticked.call(items), items.size(), _color())
	var out := UI.vbox([bar], 4)
	for i in items.size():
		var it: Dictionary = items[i]
		var idx := i
		var cb := UI.check(str(it["text"]), bool(it["done"]), func(on: bool) -> void:
			var n := Notes.get_note(str(note["id"]))
			var cur := WikiSections.get_text(str(n.get("body", "")), s, tpl)
			n["body"] = WikiSections.set_text(str(n["body"]), s, WikiSections.toggle(cur, idx, on), tpl)
			Notes.save_note(n)
			note = n
			var after := WikiSections.checklist(WikiSections.get_text(str(n["body"]), s, tpl))
			WikiPageParts.set_progress(bar, ticked.call(after), after.size())
			saved.emit())
		cb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		cb.disabled = not players.is_empty()
		out.add_child(cb)
	return out


func _wares(s: String) -> Control:
	var md := WikiSections.get_text(str(note.get("body", "")), s, tpl)
	var rows: Array = WikiSections.wares(md)
	if editing:
		var list: Array = rows.duplicate(true)
		_lists[s] = list
		_lists_was[s] = rows.duplicate(true)
		var box := UI.vbox([], 4)
		var redraw := func(self_ref: Callable) -> void:
			UI.clear(box)
			box.add_child(UI.hbox([UI.expand(_plain(UI.muted(_t("Item##wares"))), true, false), UI.min_size(_plain(UI.muted(_t("Price##wares"))), 90),
				UI.min_size(_plain(UI.muted(_t("Qty##wares"))), 60), UI.spacer(22)], 6))
			for i in list.size():
				var r: Dictionary = list[i]
				var item := UI.line_edit(_t("Item##wares"), str(r.get("item", "")), func(t: String) -> void:
					r["item"] = t
					_mark())
				item.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var price := UI.line_edit("", str(r.get("price", "")), func(t: String) -> void:
					r["price"] = t
					_mark())
				price.custom_minimum_size.x = UI.s(90)
				var qty := UI.line_edit("", str(r.get("qty", "")), func(t: String) -> void:
					r["qty"] = t
					_mark())
				qty.custom_minimum_size.x = UI.s(60)
				for le: LineEdit in [item, price, qty]:
					le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				var idx := i
				box.add_child(UI.hbox([item, price, qty, UI.icon_button("x", _t("Remove"), func() -> void:
					list.remove_at(idx)
					_mark()
					self_ref.call(self_ref), 12)], 6))
			box.add_child(UI.button(_t("+ Row"), "", func() -> void:
				list.append({"item": "", "price": "", "qty": ""})
				self_ref.call(self_ref), "Flat"))
		redraw.call(redraw)
		return box
	if rows.is_empty():
		return null
	var table := UI.vbox([], 0)
	table.name = "Wares"
	for i in range(-1, rows.size()):
		var cells: Array = []
		for k: String in ["item", "price", "qty"]:
			var head: String = {"item": "Item##wares", "price": "Price##wares", "qty": "Qty##wares"}[k]
			var l := _plain(UI.label(_t(head), "Small")) if i < 0 else _plain(UI.label(str((rows[i] as Dictionary).get(k, ""))))
			if k == "item":
				_wrap(l)
			else:
				l.custom_minimum_size.x = UI.s(80 if k == "price" else 56)
				l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			cells.append(l)
		var line := UI.panel(UI.hbox(cells, 12), "")
		line.add_theme_stylebox_override("panel", AppTheme.sb(Color(_color(), 0.16) if i < 0 else Color(AppTheme.TEXT, 0.045 if i % 2 == 0 else 0.0), 4, Color.TRANSPARENT, 0, 12, 6))
		table.add_child(line)
	return table


func _relations() -> Control:
	var own := WikiRelations.of_page(note)
	if editing:
		var rows: Array = own.duplicate(true)
		_lists["relations"] = rows
		_lists_was["relations"] = own.duplicate(true)
		var box := UI.vbox([], 4)
		var kinds: Array = WikiRelations.OFFERED.map(func(k: String) -> Array: return [WikiRelations.label(k), k])
		var target_field := {"key": "_rel", "label": "", "type": "select", "multi": false, "max": 0, "add_option": true, "create": true,
			"default": {}, "sources": [{"kind": "wiki", "templates": [], "categories": [], "where": []}], "rel": "", "reverse": false}
		var redraw := func(self_ref: Callable) -> void:
			UI.clear(box)
			for i in rows.size():
				var r: Dictionary = rows[i]
				var ko := UI.option(kinds, str(r["kind"]) if WikiRelations.OFFERED.has(str(r["kind"])) else "related", func(v: Variant) -> void:
					r["kind"] = str(v)
					_mark())
				ko.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				ko.custom_minimum_size.x = UI.s(140)
				var cur: Array = ["wiki/" + str(r["id"])] if not str(r["id"]).is_empty() else (["text/" + str(r["name"])] if not str(r["name"]).is_empty() else [])
				var sel := WikiSelect.new().setup(_ctx, target_field, cur)
				sel.custom_minimum_size.x = UI.s(180)
				sel.changed.connect(func(refs: Array) -> void:
					var ref := str(refs[0]) if not refs.is_empty() else ""
					if ref.begins_with("wiki/"):
						var p := _ctx.page_of(ref.substr(5))
						r["id"] = ref.substr(5)
						r["type"] = Wiki.kind_of(p)
						r["name"] = str(p.get("title", ""))
					else:
						r["id"] = ""
						r["type"] = ""
						r["name"] = ref.substr(ref.find("/") + 1) if not ref.is_empty() else ""
					_mark())
				var note_e := UI.line_edit(_t("Note"), str(r.get("note", "")), func(t: String) -> void:
					r["note"] = t
					_mark())
				note_e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				note_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var idx := i
				box.add_child(UI.hbox([ko, sel, note_e, UI.icon_button("x", _t("Remove"), func() -> void:
					rows.remove_at(idx)
					_mark()
					self_ref.call(self_ref), 12)], 6))
			box.add_child(UI.button(_t("+ Relation"), "", func() -> void:
				rows.append({"kind": "ally", "name": "", "type": "", "id": "", "note": ""})
				self_ref.call(self_ref), "Flat"))
		redraw.call(redraw)
		var back := WikiRelations.reverse(note)
		if not back.is_empty():
			box.add_child(_plain(UI.muted(_t("Named by other entries (edit them there):"))))
			box.add_child(_relation_rows(back, true))
		return box
	var all: Array = own.duplicate()
	var seen := {}
	for r: Dictionary in own:
		seen[str(r["id"])] = true
	var back: Array = []
	for r: Dictionary in WikiRelations.reverse(note):
		if not seen.has(str(r["id"])):
			back.append(r)
	if all.is_empty() and back.is_empty():
		return null
	var out := UI.vbox([], 3)
	if not all.is_empty():
		out.add_child(_relation_rows(all, false))
	if not back.is_empty():
		out.add_child(_relation_rows(back, true))
	return out


func _relation_rows(list: Array, reverse: bool) -> Control:
	var tiles: Array = []
	for r: Dictionary in list:
		var id := str(r.get("id", ""))
		if not players.is_empty() and (id.is_empty() or Wiki.known(players, id) == "unknown"):
			continue
		var name := str(r.get("title", r.get("name", "")))
		var p := _ctx.page_of(id) if not id.is_empty() else {}
		var sub := WikiRelations.label(str(r["kind"])) + (" – " + str(r["note"]) if not str(r.get("note", "")).is_empty() else "")
		tiles.append(_entry_tile({"id": id, "title": name, "kind": Wiki.kind_of(p) if not p.is_empty() else "", "sub": sub},
			_t("Named on “%s”") % name if reverse else ""))
	return _tiles(tiles)


func _computed(s: String) -> Control:
	var rows := WikiComputed.rows(_ctx, note, s, not players.is_empty())
	if rows.is_empty():
		return UI.muted(_t("Gathered by itself from the other entries – nothing here yet."), true) if editing else null
	if s == "timeline":
		return _timeline(rows)
	return _row_list(rows)


## When a festival is held, from the calendar of the world.
func _feast() -> Control:
	var f := WorldFeasts.of_page(wid, str(note["id"]))
	if f.is_empty():
		if not players.is_empty():
			return null
		var add_ := UI.button(_t("Enter in the calendar …"), "calendar", func() -> void:
			var ids := func(key: String) -> Array:
				return WikiSource.raw_refs(_ctx, note, key).filter(func(r: String) -> bool: return r.begins_with("wiki/")).map(func(r: String) -> String: return r.substr(5))
			var gods: Array = ids.call("honours")
			WorldFeasts.edit(self, wid, {"title": str(note["title"]), "page": str(note["id"]), "where": ids.call("held_in"), "god": str(gods[0]) if not gods.is_empty() else ""}, _rebuild_tab))
		add_.name = "FeastAdd"
		return UI.flow([UI.muted(_t("Not in the calendar of the world yet.")), add_], 10)
	f = WorldFeasts.fill(f)
	var ccid := cid if not cid.is_empty() else CampaignCalendar.for_world(wid)
	var def := CampaignCalendar.defn(ccid)
	var text := WorldFeasts.rule_text(def, f)
	var next := WorldFeasts.next_day(def, f, CalendarDef.day_of_minute(CampaignCalendar.now(ccid))) if not Atlas.is_world(ccid) else -1
	if next >= 0:
		text += " · " + _t("next: %s") % CalendarDef.short_date_text(def, next * CalendarDef.MIN_PER_DAY)
	var row: Array = [_plain(UI.label(text))]
	if players.is_empty():
		var change := UI.icon_button("pencil", _t("Change in the calendar"), func() -> void: WorldFeasts.edit(self, wid, f, _rebuild_tab), 15)
		change.name = "FeastEdit"
		row.append(change)
	return UI.hbox(row, 8)


## Events by year along a line.
func _timeline(rows: Array) -> Control:
	var box := UI.vbox([], 6)
	box.name = "Timeline"
	for i in rows.size():
		var r: Dictionary = (rows[i] as Dictionary).duplicate()
		var rail := WikiPageParts.Rail.new()
		rail.color = _color()
		rail.first = i == 0
		rail.last = i == rows.size() - 1
		var year := _plain(UI.label(str(r["sub"]) if not str(r["sub"]).is_empty() else "–", "Bold"))
		year.add_theme_color_override("font_color", _color())
		year.custom_minimum_size.x = UI.s(48)
		year.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		r["sub"] = str(Wiki.field(_ctx.page_of(str(r["id"])), "summary")).strip_edges()
		box.add_child(UI.hbox([year, rail, _entry_tile(r)], 8))
	return box


func _tiles(list: Array) -> Control:
	var flow := UI.flow(list, 8)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return flow


## Another entry as a tile: its picture (else its template's symbol), title and a line below. row: {id, title, kind, sub}.
func _entry_tile(r: Dictionary, tip: String = "") -> Button:
	var id := str(r["id"])
	var t := WikiTpl.get_tpl(wid, str(r["kind"])) if not str(r["kind"]).is_empty() else {}
	var color := AppTheme.ink(Color(str(t.get("color", WikiTpl.DEFAULT_COLOR)))) if not t.is_empty() else AppTheme.MUTED
	var icon := str(t.get("icon", "")) if not t.is_empty() else "circle-help"
	var b := Button.new()
	b.name = "Entry_" + (id if not id.is_empty() else "none")
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.set_meta("title", str(r["title"]))
	b.tooltip_text = tip if not tip.is_empty() else (_t("Open “%s”") % str(r["title"]) if not id.is_empty() else _t("No page with this title yet"))
	for st: Array in [["normal", 0.0, 0.18], ["hover", 0.14, 0.6], ["pressed", 0.22, 0.8], ["disabled", 0.0, 0.1]]:
		b.add_theme_stylebox_override(st[0], AppTheme.frame(AppTheme.SURFACE2.lerp(color, st[1]), 8, Color(color, st[2]), 1, 6, 6))
	b.disabled = id.is_empty()
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not id.is_empty() else Control.CURSOR_ARROW
	var pic := Panel.new()
	pic.custom_minimum_size = UI.sv(40, 40)
	pic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pic.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2.lerp(color, 0.22), 6))
	var sym := CenterContainer.new()
	sym.add_child(UI.icon_rect(icon if not icon.is_empty() else "file-text", 20, color))
	pic.add_child(UI.full_rect(sym))
	if not id.is_empty():
		var tr_ := TextureRect.new()
		tr_.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr_.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		pic.add_child(UI.full_rect(tr_))
		_todo.append([weakref(tr_), id, func() -> void:
			SoftEdge.round_off(tr_, UI.s(6))
			sym.visible = false])
		set_process(true)
	var texts := UI.vbox([], 0)
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for line: Array in [[str(r["title"]), ""], [str(r.get("sub", "")), "Small"]]:
		if str(line[0]).is_empty():
			continue
		var l := _plain(UI.label(line[0], line[1]))
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		texts.add_child(l)
	var inner := UI.full_rect(UI.margin(UI.hbox([pic, texts], 10), 8, 6))
	b.add_child(inner)
	for c: Node in [inner] + inner.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.custom_minimum_size = UI.sv(210, 54)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not id.is_empty():
		b.pressed.connect(func() -> void: open_page.emit(id))
	return b


## The pictures of the tiles come a few at a time (an entry's file is read for each).
func _process(_d: float) -> void:
	var until := Time.get_ticks_usec() + 3000
	while not _todo.is_empty() and Time.get_ticks_usec() < until:
		var t: Array = _todo.pop_front()
		var tr_ := (t[0] as WeakRef).get_ref() as TextureRect
		if tr_ == null or tr_.is_queued_for_deletion():
			continue
		var n := Notes.get_note(str(t[1]))
		var cover := WikiImages.shown(n, wid, true) if not n.is_empty() else {}
		if not cover.is_empty():
			if cover.has("file"):
				_uses_file(str(cover["file"]))
			WikiImages.load_into(tr_, cover, 128)
			(t[2] as Callable).call()
	if _todo.is_empty():
		set_process(false)


func _row_list(rows: Array) -> Control:
	if rows.size() <= MAX_TILES:
		return _tiles(rows.map(func(r: Dictionary) -> Control: return _entry_tile(r)))
	var box := UI.vbox([], 2)
	for r: Dictionary in rows:
		var t := WikiTpl.get_tpl(wid, str(r["kind"])) if not str(r["kind"]).is_empty() else {}
		var b := UI.button(str(r["title"]), str(t.get("icon", "file-text")) if not t.is_empty() else "circle", func() -> void:
			if not str(r["id"]).is_empty():
				open_page.emit(str(r["id"])), "Flat")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		if not t.is_empty():
			b.add_theme_color_override("icon_normal_color", AppTheme.ink(Color(str(t.get("color", WikiTpl.DEFAULT_COLOR)))))
		var row := UI.hbox([b], 8)
		if not str(r.get("sub", "")).is_empty():
			row.add_child(_plain(UI.muted(str(r["sub"]))))
		box.add_child(row)
	return box


## Links & backlinks: what the entry names, and where it is mentioned (notes, scenes, the log).
func _refs() -> Control:
	var box := UI.vbox([], 4)
	var out_rows: Array = []
	var seen := {}
	for l: Dictionary in TypeLinks.find_all(str(note.get("body", ""))):
		var r := TypeLinks.resolve(TypeLinks.href(str(l["type"]), str(l["id"])))
		if str(r["kind"]) == "page" and bool(r["exists"]) and not seen.has(str(r["id"])) and str(r["id"]) != str(note["id"]):
			seen[str(r["id"])] = true
			var p := _ctx.page_of(str(r["id"]))
			if not p.is_empty() and (players.is_empty() or Wiki.known(players, str(p["id"])) != "unknown"):
				out_rows.append({"id": str(p["id"]), "title": str(p["title"]), "kind": Wiki.kind_of(p), "sub": ""})
	if not out_rows.is_empty():
		box.add_child(_plain(UI.label(_t("Names"), "Bold")))
		box.add_child(_row_list(out_rows))
	var ments := WikiText.mentions(note, players)
	if players.is_empty():                    # notes linked to the NPC or to the place on the map
		var seen_m := {}
		for m: Dictionary in ments:
			seen_m[str(m["id"])] = true
		var npc := NpcStore.get_npc(str(Wiki.field(note, "dmc_npc"))) if Wiki.kind_of(note) in ["npc", "enemy"] else {}
		var spot := WikiText.marker(note)
		var ids: Array = npc.get("note_ids", []) if not npc.is_empty() else (spot.get("note_ids", []) as Array)
		for nid: Variant in ids:
			var e := Notes.get_note(str(nid))
			if not e.is_empty() and not seen_m.has(str(e["id"])):
				ments.append({"kind": "note", "id": str(e["id"]), "title": str(e["title"]), "sub": _t("Linked note")})
	# the scenes an NPC is PLACED in: "Appears in", with a jump into the scene editor
	var placed: Array = ments.filter(func(m: Dictionary) -> bool: return str(m["kind"]) == "scene" and bool(m.get("placed", false)))
	# sessions and scenes still to come that use the entry: "Planned in" (plan §5)
	var planned: Array = ments.filter(func(m: Dictionary) -> bool: return str(m["kind"]) in ["scene", "plan"] and bool(m.get("planned", false)) and not bool(m.get("placed", false)))
	var rest: Array = ments.filter(func(m: Dictionary) -> bool: return not placed.has(m) and not planned.has(m))
	if not planned.is_empty():
		var lrows := UI.vbox([], 2)
		lrows.name = "PlannedIn"
		for m: Dictionary in planned:
			lrows.add_child(_mention_row(m))
		box.add_child(UI.hbox([UI.icon_rect("calendar", 15, AppTheme.MUTED), UI.label(_t("Planned in").to_upper(), "Small"), _plain(UI.muted(str(planned.size())))], 6))
		box.add_child(lrows)
	if not placed.is_empty():
		var prows := UI.vbox([], 2)
		prows.name = "AppearsIn"
		for m: Dictionary in placed:
			prows.add_child(_mention_row(m))
		box.add_child(UI.hbox([UI.icon_rect("film", 15, AppTheme.MUTED), UI.label(_t("Appears in").to_upper(), "Small"), _plain(UI.muted(str(placed.size())))], 6))
		box.add_child(prows)
	if not rest.is_empty():
		var rows := UI.vbox([], 2)
		rows.name = "MentionedIn"
		for m: Dictionary in rest:
			rows.add_child(_mention_row(m))
		box.add_child(UI.hbox([UI.icon_rect("at-sign", 15, AppTheme.MUTED), UI.label(_t("Mentioned in").to_upper(), "Small"), _plain(UI.muted(str(rest.size())))], 6))
		box.add_child(rows)
	if box.get_child_count() == 0:
		box.free()
		return null
	return box


func _mention_row(m: Dictionary) -> Control:
	var icon := {"note": "notebook-pen", "log": "history", "scene": "film", "plan": "list-checks"}.get(str(m["kind"]), "file-text") as String
	if str(m["kind"]) == "page":
		icon = str(WikiTpl.get_tpl(wid, Wiki.kind_of(Notes.get_note(str(m["id"])))).get("icon", "file-text"))
	var b := UI.button(str(m["title"]), icon, func() -> void:
		if str(m["kind"]) in ["page", "note"]:
			open_page.emit(str(m["id"]))
		elif m.has("args"):
			App.navigate("campaigns", m["args"]), "Flat")
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var row := UI.hbox([b, _plain(UI.muted(str(m.get("sub", ""))))], 8)
	if str(m["kind"]) == "scene" and bool(m.get("placed", false)):
		var sid := str((m.get("args", {}) as Dictionary).get("scene_id", m["id"]))
		var go := UI.button(_t("Set up scene"), "square-pen", func() -> void: App.navigate("scene_editor", {"scene_id": sid}), "Flat", _t("Appears in this scene – open it in the scene editor"))
		go.name = "SceneEditor_" + sid
		row.add_child(go)
	return row


# ================================================================ people: combat, sheet, party

func _combat() -> Control:
	var kind := Wiki.kind_of(note)
	var npc := NpcStore.get_npc(str(Wiki.field(note, "dmc_npc"))) if kind in ["npc", "enemy"] else {}
	var md := ""
	if not npc.is_empty():
		var ref := str((npc.get("statblock", {}) as Dictionary).get("ref", ""))
		if not ref.is_empty():
			md = PlayPanel.stat_block_md(EnemyDB.ref_id(ref) if EnemyDB.ref_src(ref) == "mine" else "", EnemyDB.ref_id(ref) if EnemyDB.ref_src(ref) == "compendium" else "", "")
	if md.is_empty():
		for r: String in WikiSource.raw_refs(_ctx, note, "basis"):
			if r.begins_with("monster/"):
				md = PlayPanel.stat_block_md("", r.substr(8), "")
	var box := UI.vbox([], 6)
	if not md.is_empty():
		box.add_child(_rich(md))
	elif players.is_empty():
		box.add_child(UI.muted(_t("No stat block yet."), true))
	if players.is_empty() and not npc.is_empty():
		var nid := str(npc["id"])
		box.add_child(UI.button(_t("Portrait, stat block and actions …"), "user", func() -> void: _npc_dialog(nid), "",
			_t("The NPC's own data: portrait, token, stat block, what it does in a conversation")))
	return box if box.get_child_count() > 0 else null


func _npc_dialog(npc_id: String) -> void:
	flush()
	var panel: Control = NpcPanel.new()
	panel.custom_minimum_size = UI.sv(720, 560)
	panel.call("edit", npc_id)
	var dlg := UI.dialog(self, _t("NPC"), panel, Callable(), _t("Done"), 760, 600)
	dlg.visibility_changed.connect(func() -> void:
		if not dlg.visible and is_instance_valid(panel):
			panel.call("flush")
			_rebuild_keep())
	# after "Duplicate": the copy's page opens
	panel.connect("npc_requested", func(id: String) -> void:
		var pid := NpcStore.ensure_page(id)
		dlg.hide()
		if not pid.is_empty():
			open_page.emit(pid))


func _character() -> Dictionary:
	var ch_id := str(Wiki.field(note, TypeLinks.CHARACTER_KEY))
	return Campaigns.get_character(ch_id) if not ch_id.is_empty() else {}


func _sheet_embed() -> Control:
	var ch := _character()
	if ch.is_empty():
		return UI.muted(_t("This entry has no character sheet."), true) if players.is_empty() else null
	if not players.is_empty():
		return _pc_combat()
	var sh: Control = CharacterSheet.new()
	sh.name = "Sheet"
	sh.custom_minimum_size.y = UI.s(680)
	sh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sh.call("edit", str(ch["id"]))
	var page_id := str(note["id"])
	# "Duplicate" in the sheet's toolbar copies the whole entry (page, sheet, campaigns; no player) and opens the copy
	sh.set("duplicate_override", func() -> void:
		flush()
		var copy := Wiki.duplicate_entry(page_id)
		if not copy.is_empty():
			App.toast(_t("Character duplicated."), "success")
			open_page.emit(str(copy["id"])))
	_sheet = sh
	return sh


## The character sheet shown on the page (null = none): the wiki view hands it the changes of its character.
func shown_sheet() -> Control:
	return _sheet if _sheet != null and is_instance_valid(_sheet) and _sheet.is_inside_tree() else null


func _pc_combat() -> Control:
	var ch := _character()
	if ch.is_empty():
		return null
	var stat := func(label: String, value: String) -> Control:
		var v := _plain(UI.label(value, "H3"))
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var l := _plain(UI.muted(label))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		return UI.panel(UI.margin(UI.vbox([v, l], 0), 8), "Card")
	var hp := "%d / %d" % [Store.i(ch.get("hp", 0)), Store.i(ch.get("hp_max", 0))]
	if Store.i(ch.get("hp_temp", 0)) > 0:
		hp += " (+%d)" % Store.i(ch.get("hp_temp", 0))
	var init := Store.i(ch.get("init_bonus", 0))
	return UI.flow([stat.call(_t("Armour class"), str(Store.i(ch.get("ac", 10)))), stat.call(_t("Hit points"), hp),
		stat.call(_t("Initiative"), ("+%d" % init) if init >= 0 else str(init)), stat.call(_t("Speed"), str(Store.i(ch.get("speed", 30)))),
		stat.call(_t("Passive perception"), str(Store.i(ch.get("passive_perception", 10))))], 8)


## The party of the campaign: the full table (WikiParty: player, class, level, AC, HP, senses, speed, DC, languages,
## conditions); the GM adds or makes characters there. It rebuilds itself when the characters change.
func _party() -> Control:
	var camp := str(note.get("campaign", ""))
	if camp.is_empty():
		camp = cid
	if camp.is_empty():
		return null
	var t := WikiParty.table(camp, players, wid)
	t.open_page.connect(func(id: String) -> void: open_page.emit(id))
	return t

## The entries around this one (1 or 2 steps) as a small graph; null = it has no neighbours. Folded, only its heading is
## there and nothing is worked out or drawn.
func _neighbours() -> Control:
	var open := bool(App.get_setting(AROUND_OPEN, true))
	var steps := clampi(int(App.get_setting("wiki_neighbours", 1)), 1, 2)
	var data := WikiGraphData.build(wid, {"cid": players, "center": str(note["id"]), "radius": steps}) if open else {}
	if open and (data["edges"] as Array).is_empty():
		return null
	var fold := UI.button(_t("Around it"), "chevron-down" if open else "chevron-right", Callable(), "Flat",
		_t("Fold the diagram: it is not worked out then") if open else _t("Show the diagram of the entries around this one"))
	fold.name = "AroundFold"
	fold.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	fold.alignment = HORIZONTAL_ALIGNMENT_LEFT
	fold.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([UI.icon_rect("waypoints", 15, _color()), fold], 6)
	var box := UI.vbox([head], 6)
	var p := UI.panel(UI.margin(box, WikiPageParts.SIDE_PAD), "Card")
	p.name = "Around"
	fold.pressed.connect(func() -> void:
		App.set_setting(AROUND_OPEN, not open)
		_swap_neighbours.call_deferred(p))
	if not open:
		return p
	var g := WikiGraphPanel.new(true)
	g.custom_minimum_size.y = UI.s(260)
	g.open_page.connect(func(id: String) -> void: open_page.emit(id))
	g.selected.connect(func(id: String) -> void:
		if id != str(note["id"]):
			open_page.emit(id))
	g.show_world(wid, players, str(note["id"]), steps, data)
	var pick := UI.option([[_t("1 step"), 1], [_t("2 steps"), 2]], steps, func(v: Variant) -> void:
		App.set_setting("wiki_neighbours", int(v))
		_swap_neighbours.call_deferred(p))
	pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	head.add_child(pick)
	box.add_child(g)
	return p


## Only the diagram is made again (folded, unfolded, other steps).
func _swap_neighbours(old: Control) -> void:
	if not is_instance_valid(old) or old.is_queued_for_deletion() or note.is_empty():
		return
	var side := old.get_parent()
	var now := _neighbours()
	if now == null:                          # unfolded, but it has no connections: say so once
		now = UI.panel(UI.margin(UI.muted(_t("Nothing is connected with this entry yet."), true), WikiPageParts.SIDE_PAD), "Card")
	side.add_child(now)
	side.move_child(now, old.get_index())
	side.remove_child(old)
	old.queue_free()


# ================================================================ profile box

func _profile() -> Control:
	var box := UI.vbox([], 8)
	box.name = "Profile"
	var pic := _picture()
	var pics := WikiImages.list(note)
	if pics.size() < WikiImages.count_named(note):
		_uses_file("")
	if pic != null:
		box.add_child(pic)
		if not pics.is_empty():
			pic.mouse_filter = Control.MOUSE_FILTER_STOP
			pic.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			pic.tooltip_text = _t("Click: show large")
			pic.gui_input.connect(func(e: InputEvent) -> void:
				if e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
					WikiImages.show_viewer(self, WikiImages.list(note), 0))
	if pics.size() > 1 or (editing and not pics.is_empty()):
		box.add_child(_thumbs(pics))
	if editing:
		box.add_child(UI.hbox([UI.button(_t("Picture …") if pics.is_empty() else _t("Another picture …"), "image-plus", _picture_menu, "Flat",
			_t("A picture for the profile box") if pics.is_empty() else _t("More pictures: the first one is the main picture")),
			UI.icon_button("x", _t("Remove the picture"), func() -> void:
				flush()
				WikiImages.remove(Notes.get_note(str(note["id"])), 0)
				saved.emit()
				_rebuild_keep(), 13)], 4))
	var rows := UI.vbox([], 0 if not editing else 2)
	rows.name = "Fields"
	var states := _states()                   # shown in the head already
	for f: Dictionary in tpl.get("fields", []):
		if WikiTplStd.SECTION_TYPES.has(str(f["type"])) or states.has(str(f["key"])):
			continue
		if editing:
			rows.add_child(_plain(UI.label(_t(str(f["label"])), "Small")))
			rows.add_child(_field_input(f))
			continue
		var value := _field_view(f)
		if value == null:
			continue
		var label := _wrap(_plain(UI.muted(_t(str(f["label"])))))
		label.size_flags_stretch_ratio = 0.62
		label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var pair := BoxContainer.new()               # not an HBoxContainer: that one cannot be turned
		pair.add_theme_constant_override("separation", UI.s(10))
		pair.add_child(label)
		pair.add_child(value)
		pair.ready.connect(_keep_words.bind(pair, label, value))
		var line := UI.panel(pair, "")
		var sb := AppTheme.sb(Color.TRANSPARENT, 0, Color.TRANSPARENT, 0, 2, 6)
		if rows.get_child_count() > 0:
			sb.border_width_top = maxi(1, UI.s(1))
			sb.border_color = Color(AppTheme.TEXT, 0.09)
		line.add_theme_stylebox_override("panel", sb)
		rows.add_child(line)
	if rows.get_child_count() > 0:
		box.add_child(rows)
	else:
		rows.free()
	if box.get_child_count() == 0:
		box.free()
		return null
	var p := UI.panel(UI.margin(box, WikiPageParts.SIDE_PAD), "Card")
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return p


## The value of a short field to read (null = empty or not for the players).
func _field_view(f: Dictionary) -> Control:
	var key := str(f["key"])
	match str(f["type"]):
		"select":
			var refs := WikiSource.read(_ctx, note, f)
			if refs.is_empty():
				return null
			var chips: Array = []
			for r: String in refs:
				if r.begins_with("wiki/"):
					var id := r.substr(5)
					if not players.is_empty() and Wiki.known(players, id) == "unknown":
						continue
					chips.append(_chip(WikiSource.label_of(_ctx, r), id))
				elif r.begins_with("opt/"):
					var label := r.substr(4)
					for s: Dictionary in f.get("sources", []):
						for o: Variant in s.get("options", []):
							if o is Array and str(o[0]) == label:
								label = _t(str(o[1]))
					if label.is_empty():
						continue
					chips.append(_wrap(_plain(UI.label(label))))
				elif r.begins_with("player/") and players.is_empty() and not Campaigns.get_player(r.substr(7)).is_empty():
					chips.append(_player_chip(WikiSource.label_of(_ctx, r), r.substr(7)))
				else:
					chips.append(_wrap(_plain(UI.label(WikiSource.label_of(_ctx, r)))))
			if chips.is_empty():
				return null
			return UI.flow(chips, 4)
		"scale":
			var step := WorldFactions.label(_ctx.wid, WorldFactions.standing(_ctx.cid, note) if key == WorldFactions.FIELD else str(Wiki.field(note, key)))
			return _wrap(_plain(UI.label(step))) if not step.is_empty() else null
		"number":
			var shown := WikiMigrate.format_number(Wiki.field(note, key), key)
			return _wrap(_plain(UI.label(shown))) if not shown.is_empty() else null
		_:
			var v := str(Wiki.field(note, key)).strip_edges()
			return _wrap(_plain(UI.label(v))) if not v.is_empty() else null


## The name of a field is wide enough for its longest word; beside a long chip it stands above it instead, so that the
## box does not grow.
func _keep_words(pair: BoxContainer, l: Label, value: Control) -> void:
	var w := 0.0
	for word in l.text.split(" ", false):
		w = maxf(w, l.get_theme_font("font").get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x)
	if w + value.get_combined_minimum_size().x > UI.s(200):
		pair.vertical = true
		pair.add_theme_constant_override("separation", UI.s(4))
	else:
		l.custom_minimum_size.x = ceilf(w) + 1.0


func _wrap(l: Label) -> Label:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## Another people was chosen: its languages come along (WorldTongues) unless somebody changed them.
func _languages_follow(before: Array, now: Array) -> void:
	var sel := find_child("Field_" + WorldTongues.FIELD, true, false) as WikiSelect
	if sel == null or now.is_empty() or not _values.has(WorldTongues.FIELD):
		return
	var who := func(refs: Array) -> String: return WorldTongues.species(WikiSource.label_of(_ctx, str(refs[0]))) if not refs.is_empty() else ""
	var has := sel.refs.map(func(r: Variant) -> String: return WorldTongues.key(WikiSource.label_of(_ctx, str(r))))
	var to := WorldTongues.follow_list(_ctx.wid, has, who.call(before), who.call(now))
	if to != has:
		sel.refs = to.map(func(k: Variant) -> String: return "opt/" + WorldTongues.stored(k))
		sel._fill()
		_values[WorldTongues.FIELD] = sel.refs.duplicate()
		_ctx.values[WorldTongues.FIELD] = sel.refs.duplicate()


func _field_input(f: Dictionary) -> Control:
	var key := str(f["key"])
	match str(f["type"]):
		"select":
			var refs := WikiSource.read(_ctx, note, f)
			_values[key] = refs
			_values_was[key] = refs.duplicate()
			_ctx.values[key] = refs
			var sel := WikiSelect.new().setup(_ctx, f, refs)
			sel.name = "Field_" + key
			sel.changed.connect(func(r: Array) -> void:
				var before: Array = _values[key]
				_values[key] = r
				_ctx.values[key] = r
				if key == "species":
					_languages_follow(before, r)
				_mark())
			return sel
		"scale":
			var items: Array = [[_t("Not set"), ""]]
			for s: Array in WorldFactions.steps(_ctx.wid):
				items.append([s[1], s[0]])
			if key == WorldFactions.FIELD and not _ctx.cid.is_empty():      # the standing belongs to the campaign, not to the page
				var cid := _ctx.cid
				var id := str(note["id"])
				var own := UI.option(items, WorldFactions.standing(cid, note), func(v: Variant) -> void: WorldFactions.put(cid, id, str(v)))
				own.name = "Field_" + key
				own.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				own.tooltip_text = I18n.t("Applies to the campaign “%s”") % str(Campaigns.get_campaign(cid).get("name", ""))
				return own
			var o := UI.option(items, str(Wiki.field(note, key)), func(_v: Variant) -> void: _mark())
			o.name = "Field_" + key
			_field_edits[key] = o
			return o
		"number":
			# shown as the language writes it (12.000); read back only when changed (save_now / _save_number)
			var shown := WikiMigrate.format_number(Wiki.field(note, key), key)
			var le := UI.line_edit("", shown, func(_t2: String) -> void: _mark())
			le.name = "Field_" + key
			le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			le.set_meta(SHOWN, shown)
			le.focus_exited.connect(func() -> void:
				if le.text.strip_edges() != str(le.get_meta(SHOWN, "")).strip_edges():
					_mark())                       # left with "ca. 13.000": read it now
			_field_edits[key] = le
			return le
		_:
			var le := UI.line_edit("", str(Wiki.field(note, key)), func(_t2: String) -> void: _mark())
			le.name = "Field_" + key
			le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			_field_edits[key] = le
			return le


## The main picture, whole and in its own format, as wide as the column.
func _picture() -> Control:
	var file := Wiki.image_path(note)
	var asset := ""
	if file.is_empty():
		var kind := Wiki.kind_of(note)
		if kind in ["npc", "enemy"]:
			var npc := NpcStore.get_npc(str(Wiki.field(note, "dmc_npc")))
			asset = str(npc.get("portrait_asset", "")) if not npc.is_empty() else str(Wiki.field(note, "dmc_portrait"))
		elif kind == "pc":
			var ch := _character()
			asset = PeopleUtil.picture_of(ch) if not ch.is_empty() else ""
		if asset.is_empty():
			return null
	var pic := WikiPageParts.Picture.new()
	pic.name = "Picture"
	pic.max_h = UI.s(360) if compact else 0.0
	if not file.is_empty():
		_uses_file(file)
		pic.set_format(Vector2(RichImage.header_size(file)))
		pic.show_texture(RichImage.texture_async(file))
		return pic
	var ref: WeakRef = weakref(pic)
	Library.request_thumbnail(asset, func(t: Variant) -> void:
		var r := ref.get_ref() as WikiPageParts.Picture
		if r != null and t is Texture2D:
			r.show_texture(t), 512)
	return pic


func _picture_menu() -> void:
	UI.context_menu(self, [
		[_t("Picture from a file …"), "file-image", func() -> void:
			UI.pick_file(self, func(paths: PackedStringArray) -> void:
				if not paths.is_empty():
					_take_pictures(PackedStringArray([paths[0]])), "open", ["*.png,*.jpg,*.jpeg,*.webp,*.gif,*.svg,*.bmp,*.tga;" + _t("Pictures")], _t("Picture of the page"))],
		[_t("Picture from the library …"), "library", func() -> void:
			AssetPicker.pick(self, {"kind": ["image", "handout"]}, func(item: Dictionary) -> void:
				var path := Library.file_path(str(item.get("id", "")))
				if path.is_empty() or not Notes.IMAGE_EXTS.has(path.get_extension().to_lower()):
					App.toast(_t("This library entry has no picture file."), "warning")
				else:
					_take_pictures(PackedStringArray([path])), _t("Picture of the page"))],
	])


## The pictures of the entry as small tiles: click shows them large; while editing a menu (main picture, caption, order, remove).
func _thumbs(pics: Array) -> Control:
	var flow := HFlowContainer.new()
	flow.name = "Pictures"
	flow.add_theme_constant_override("h_separation", UI.s(4))
	flow.add_theme_constant_override("v_separation", UI.s(4))
	for i in pics.size():
		var it: Dictionary = pics[i]
		_uses_file(str(it["file"]))
		var t := TextureRect.new()
		t.custom_minimum_size = UI.sv(52, 52)
		t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		t.texture = RichImage.texture_async(str(it["file"]), true)
		t.tooltip_text = str(it["caption"]) if not str(it["caption"]).is_empty() else (_t("Main picture") if i == 0 else "")
		t.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var idx := i
		t.gui_input.connect(func(e: InputEvent) -> void:
			if not (e is InputEventMouseButton) or not e.pressed:
				return
			var mb := e as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT and not editing:
				WikiImages.show_viewer(self, WikiImages.list(note), idx)
			elif editing and mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
				_thumb_menu(idx))
		flow.add_child(t)
	return flow


func _thumb_menu(i: int) -> void:
	var act := func(fn: Callable) -> Callable:
		return func() -> void:
			flush()
			fn.call(Notes.get_note(str(note["id"])))
			saved.emit()
			_rebuild_keep()
	var items: Array = [[_t("Show large"), "maximize", func() -> void: WikiImages.show_viewer(self, WikiImages.list(note), i)]]
	if i > 0:
		items.append([_t("Make it the main picture"), "star", act.call(func(n: Dictionary) -> void: WikiImages.make_main(n, i))])
		items.append([_t("Move left"), "arrow-left", act.call(func(n: Dictionary) -> void: WikiImages.move(n, i, -1))])
	if i < WikiImages.list(note).size() - 1:
		items.append([_t("Move right"), "arrow-right", act.call(func(n: Dictionary) -> void: WikiImages.move(n, i, 1))])
	items.append([_t("Caption …"), "type", func() -> void:
		var cur := str((WikiImages.list(note)[i] as Dictionary).get("caption", "")) if i < WikiImages.list(note).size() else ""
		UI.prompt(self, _t("Caption"), _t("A few words under the picture"), cur, func(text: String) -> void:
			act.call(func(n: Dictionary) -> void: WikiImages.set_caption(n, i, text)).call())])
	items.append([_t("Remove"), "trash-2", act.call(func(n: Dictionary) -> void: WikiImages.remove(n, i))])
	UI.context_menu(self, items)


## Picture files dropped onto the page: all of them go into its profile box. -> taken?
func drop_pictures(files: PackedStringArray) -> bool:
	var pics := Array(files).filter(func(f: String) -> bool: return Notes.IMAGE_EXTS.has(f.get_extension().to_lower()))
	if pics.is_empty() or not players.is_empty() or note.is_empty():
		return false
	_take_pictures(PackedStringArray(pics))
	return true


## The files are read in the background; the page follows when they are stored.
func _take_pictures(files: PackedStringArray) -> void:
	flush()
	var id := str(note["id"])
	WikiImages.take_files(id, files, _before_pictures.bind(id), _pictures_stored.bind(id, files.size()))


func _before_pictures(id: String) -> void:
	if str(note.get("id", "")) == id:
		flush()


func _pictures_stored(stored: int, id: String, wanted: int) -> void:
	if stored < wanted:
		App.toast(_t("The picture could not be stored."), "warning")
	if stored == 0:
		return
	saved.emit()
	if str(note.get("id", "")) == id:
		_rebuild_keep()


## A page as a chip: click opens it (no page: dimmed).
func _chip(title: String, id: String) -> Control:
	var p := _ctx.page_of(id) if not id.is_empty() else {}
	var t := WikiTpl.get_tpl(wid, Wiki.kind_of(p)) if not p.is_empty() else {}
	var b := UI.button(title, str(t.get("icon", "")), func() -> void:
		if not id.is_empty():
			open_page.emit(id), "Chip", _t("Open “%s”") % title if not id.is_empty() else _t("No page with this title yet"))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if not t.is_empty():
		b.add_theme_constant_override("icon_max_width", UI.s(13))
		b.add_theme_color_override("icon_normal_color", AppTheme.ink(Color(str(t.get("color", WikiTpl.DEFAULT_COLOR)))))
	if id.is_empty():
		b.modulate = Color(1, 1, 1, 0.55)
	elif not players.is_empty() and Wiki.known(players, id) == "rumour":
		b.add_theme_color_override("font_color", AppTheme.ink(WikiPagePanel.STATE_COLORS["rumour"]))
	return b

## A player named in a field (GM view): opens the player's window (people/player_window.gd), not a page.
func _player_chip(title: String, player_id: String) -> Control:
	var b := UI.button(title, "user", func() -> void: PlayerWindow.open(self, player_id), "Chip", _t("Open “%s”") % title)
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.name = "Player_" + player_id.validate_node_name()
	return b

# ================================================================ saving

func _mark() -> void:
	if _loading or note.is_empty() or not editing:
		return
	_dirty = true
	if _timer.is_inside_tree():
		_timer.start()


## Remember the texts of the tab before another tab is shown (its editors go away).
func _collect_texts() -> void:
	if not editing:
		return
	var any := false
	for k: String in _texts:
		(_texts[k] as MarkdownEditor).flush()
		any = true
	if any or not _lists.is_empty():
		save_now()


func flush() -> void:
	if _sheet != null and is_instance_valid(_sheet):
		_sheet.call("flush")
	if not editing or note.is_empty() or _refill:
		return
	for k: String in _texts:
		(_texts[k] as MarkdownEditor).flush()
	if _unsaved():
		save_now()


func _unsaved() -> bool:
	return _dirty or _texts_changed() or _numbers_changed() or _title_changed()


func _title_changed() -> bool:
	if _title_edit == null or not is_instance_valid(_title_edit):
		return false
	var t := _title_edit.text.strip_edges()
	return not t.is_empty() and t != _title_was.strip_edges()


## A number field holds text the timer left for later (the GM was still in the field).
func _numbers_changed() -> bool:
	for key: String in _field_edits:
		var c: Control = _field_edits[key]
		if c is LineEdit and c.has_meta(SHOWN) and (c as LineEdit).text.strip_edges() != str(c.get_meta(SHOWN, "")).strip_edges():
			return true
	return false


func _texts_changed() -> bool:
	for k: String in _texts:
		if (_texts[k] as MarkdownEditor).text.strip_edges() != _text_in(note, k):
			return true
	return false


## The text of a section or own tab (key of _texts) in a note.
func _text_in(n: Dictionary, k: String) -> String:
	return WikiSections.tab_text(n, k.substr(OWN.length())).strip_edges() if k.begins_with(OWN) \
		else WikiSections.get_text(str(n.get("body", "")), k, tpl).strip_edges()


## Saves what the editors hold. When the file changed since they were filled (a sync, another part of the app), only what
## the GM edited here is written, the rest stays as it is in the file; where both sides changed the same thing the GM's
## version stays and the other one is kept as an entry of its own.
func save_now() -> void:
	_timer.stop()
	if note.is_empty() or not Notes.has_note(str(note["id"])) or not editing or _refill:
		return
	var n := Notes.get_note(str(note["id"]))
	if n.is_empty():                            # there, but cannot be read now
		if _from_timer:
			_dirty = true
			return
		n = note.duplicate(true)                # leaving: Store keeps the unreadable file beside the new one
	elif n.has("blank"):                        # the file was cut off to nothing: the editors have the whole page
		n = note.duplicate(true)
	if _tags_edit != null and not _from_timer:
		_tags_edit.commit()                      # leaving: half-typed text is a tag
		_timer.stop()
	var edited := _unsaved()
	_dirty = false
	var outside := _changed_outside(n)
	var theirs := n.duplicate(true) if outside else {}
	var clash := false
	if _title_changed() and not (_from_timer and _title_edit.has_focus()):
		var t := _title_edit.text.strip_edges()
		if t != str(n["title"]):
			clash = outside and str(n["title"]) != str(note["title"])
			n["title"] = Wiki.unique_title(wid, t, str(n["id"]))
		_title_was = _title_edit.text
	if _summary_edit != null:
		clash = _put_field(n, "summary", _summary_edit.text.strip_edges(), outside) or clash
	if _tags_edit != null and not (outside and ", ".join(PackedStringArray(_tags_edit.get_tags())) == _tags_text(note)):
		clash = clash or outside and _tags_text(n) != _tags_text(note)
		n["tags"] = _tags_edit.get_tags()
	var numbers: Array = []
	for key: String in _field_edits:
		var c: Control = _field_edits[key]
		if c is LineEdit and c.has_meta(SHOWN):
			numbers.append(key)
			continue
		var v: Variant = UI.option_value(c as OptionButton) if c is OptionButton else (c as LineEdit).text.strip_edges()
		clash = _put_field(n, key, v, outside) or clash
	for key: String in numbers:                 # after the text fields: a number field may add to its note field
		if outside and Wiki.field(n, key) != Wiki.field(note, key):
			var le := _field_edits[key] as LineEdit
			clash = clash or le.text.strip_edges() != str(le.get_meta(SHOWN, "")).strip_edges()
		_save_number(n, key, _field_edits[key] as LineEdit)
	var others: Array = []
	_ctx.page = n
	for key: String in _values:
		var f := WikiTpl.find_field(tpl, key)
		if f.is_empty() or outside and _values[key] == _values_was.get(key):
			continue
		if outside:
			var stored := str(f["rel"]) if not str(f.get("rel", "")).is_empty() and not bool(f.get("reverse", false)) else key
			clash = clash or Wiki.field(n, stored) != Wiki.field(note, stored)
		others.append_array(WikiSource.write(_ctx, n, f, _values[key]))
		_values_was[key] = (_values[key] as Array).duplicate()
	var body := str(n.get("body", ""))
	for k: String in _texts:
		var text := (_texts[k] as MarkdownEditor).text
		if outside:
			var was := _text_in(note, k)
			var other := _text_in(theirs, k)
			if text.strip_edges() == was or text.strip_edges() == other:
				continue
			if other != was:
				var m := SyncDiff3.merge(was, text.strip_edges(), other)
				if bool(m["clean"]):
					text = str(m["text"])
				else:
					clash = true
		if k.begins_with(OWN):
			n["body"] = body
			WikiSections.set_tab(n, k.substr(OWN.length()), text)
			body = str(n["body"])
		else:
			body = WikiSections.set_text(body, k, text, tpl)
	for k: String in _lists:
		if outside:
			if _lists[k] == _lists_was.get(k):
				continue
			clash = clash or (WikiRelations.of_page(theirs) != WikiRelations.of_page(note) if k == "relations" else _text_in(theirs, k) != _text_in(note, k))
		_lists_was[k] = (_lists[k] as Array).duplicate(true)
		if k == "relations":
			n["body"] = body
			WikiRelations.set_on_page(n, (_lists[k] as Array).filter(func(r: Dictionary) -> bool:
				return not str(r.get("id", "")).is_empty() or not str(r.get("name", "")).strip_edges().is_empty()))
			body = str(n["body"])
			continue
		var f := WikiTpl.find_field(tpl, k.substr(2))
		var md := WikiSections.checklist_md((_lists[k] as Array).filter(func(r: Dictionary) -> bool: return not str(r["text"]).strip_edges().is_empty())) \
			if str(f.get("type", "")) == "checklist" else WikiSections.wares_md((_lists[k] as Array).filter(func(r: Dictionary) -> bool:
				return not str(r.get("item", "")).strip_edges().is_empty()))
		body = WikiSections.set_text(body, k, md, tpl)
	n["body"] = body
	if clash:                                   # first: it must be safe before the file is written
		var kept := _keep_other(theirs)
		App.toast(_t("“%s” was changed elsewhere in the same place. Your version stays, the other one is kept as “%s”.") % [n["title"], kept], "warning")
	elif outside and edited:
		App.toast(_t("“%s” was changed elsewhere in the meantime. Both changes are in the entry now.") % n["title"], "info")
	NotesOps.save(n)
	for o: Dictionary in others:
		Notes.save_note(o)
	var saved_note := Notes.get_note(str(n["id"]))
	note = saved_note if not saved_note.is_empty() else n
	_ctx.page = note
	if outside:
		_refill = true
		_refill_now.call_deferred()
	saved.emit()


## A field into the note n (not saved). outside: only when it was edited here. -> true when both sides changed it.
func _put_field(n: Dictionary, key: String, v: Variant, outside: bool) -> bool:
	if outside and str(v) == str(Wiki.field(note, key)).strip_edges():
		return false
	var both := outside and str(Wiki.field(n, key)) != str(Wiki.field(note, key)) and str(Wiki.field(n, key)) != str(v)
	Wiki.set_field(n, key, v, false)
	return both


## Tags of the world's entries with their number, for the suggestions.
func _tag_counts() -> Dictionary:
	var out := {}
	for p: Dictionary in Wiki.pages(wid):
		for t: Variant in p.get("tags", []):
			out[str(t)] = int(out.get(str(t), 0)) + 1
	return out


func _tags_text(n: Dictionary) -> String:
	return ", ".join(PackedStringArray((n.get("tags", []) as Array).map(func(t: Variant) -> String: return str(t))))


## The file of the page is not the one the editors were filled from.
func _changed_outside(n: Dictionary) -> bool:
	return Notes.compose(n) != Notes.compose(note)


## The other version of the page as an entry of its own (like "keep both" of the sync). -> its title
func _keep_other(theirs: Dictionary) -> String:
	var title := Wiki.unique_title(wid, I18n.t("%s (conflict %s)") % [theirs["title"], Store.today()])
	var c := Notes.create_note(str(theirs["campaign"]), title, {"type": theirs["type"], "session": theirs["session"], "scene": theirs["scene"],
		"tags": (theirs["tags"] as Array).duplicate(), "player_visible": theirs["player_visible"], "folder": theirs["folder"], "body": theirs["body"], "from_path": theirs["path"]})
	var extra := (theirs["extra"] as Dictionary).duplicate(true)
	for k: String in ["dmc_npc", TypeLinks.CHARACTER_KEY, "marker"]:        # one page per NPC, sheet and place
		extra.erase(k)
	c["extra"] = extra
	Notes.save_note(c)
	return title


## The wiki view while the page is edited: a change from outside comes into the editors, edits that wait are kept.
func follow_outside() -> void:
	if not editing or note.is_empty() or _refill:
		return
	var n := Notes.get_note(str(note["id"]))
	if n.is_empty() or n.has("blank") or not _changed_outside(n):
		return
	for k: String in _texts:
		(_texts[k] as MarkdownEditor).flush()
	if _dirty or _texts_changed() or _numbers_changed() or _title_changed() and not _title_edit.has_focus():
		_from_timer = true                      # a title or number that is still being typed waits
		save_now()
		_from_timer = false
	else:
		note = n
		_refill = true
		_refill_now()


## Builds the page anew from `note`; the field with the focus gets it back, with what is still being typed in it.
func _refill_now() -> void:
	if not _refill or note.is_empty():
		return
	var focus := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var field := ""
	var typed := ""
	var caret := 0
	var section := ""
	if focus is LineEdit and is_ancestor_of(focus):
		field = str(focus.name)
		caret = (focus as LineEdit).caret_column
		if focus == _title_edit and _title_changed() or focus.has_meta(SHOWN) and (focus as LineEdit).text != str(focus.get_meta(SHOWN)):
			typed = (focus as LineEdit).text
		elif _tags_edit != null and focus == _tags_edit.input:
			typed = (focus as LineEdit).text
			(focus as LineEdit).text = ""                # not a tag yet: it goes on in the new field
	for k: String in _texts:
		if focus != null and (_texts[k] as Control).is_ancestor_of(focus):
			section = k
	var scroll := get_parent()
	while scroll != null and not scroll is ScrollContainer:
		scroll = scroll.get_parent()
	var at := (scroll as ScrollContainer).scroll_vertical if scroll != null else 0
	_build()
	var le := find_child(field, true, false) as LineEdit if not field.is_empty() else null
	if le != null:
		if not typed.is_empty():
			le.text = typed
		le.grab_focus()
		le.caret_column = caret
	elif _texts.has(section):
		(_texts[section] as MarkdownEditor).focus_editor()
	if scroll != null:
		scroll.set_deferred("scroll_vertical", at)


## A number field into the note n (not saved), by WikiMigrate.typed_number: a number ("12.000", "12 000") is stored as a
## number, an empty field clears it. Text that is more than a number waits while the GM types (the timer) and is read
## when the field is left: with a note field (<key>_note, e.g. "Population note") the number it starts with is stored and
## the text joins the note; without one the number is read from it, or – no number at all – the value stays. Each of
## these says so in a hint. An unchanged field is not read back (the stored value stays exactly as it is).
func _save_number(n: Dictionary, key: String, le: LineEdit) -> void:
	var text := le.text.strip_edges()
	if text == str(le.get_meta(SHOWN, "")).strip_edges():
		return
	var parsed := WikiMigrate.parse_number(text)
	var plain := text.is_empty() or (parsed["value"] != null and bool(parsed["exact"]))
	if not plain and _from_timer and le.has_focus():
		return
	var note_key := key + "_note"
	var nf := WikiTpl.find_field(tpl, note_key)
	if nf.is_empty() or str(nf.get("type", "")) != "text":
		note_key = ""
	var noted: Array = le.get_meta(NOTED, [])
	var res := WikiMigrate.typed_number(n, key, text, note_key, noted)
	if not note_key.is_empty():
		# the texts this field put into the note while the page is open (a correction with a number replaces them)
		if str(res["kind"]) != "note":
			le.set_meta(NOTED, [])
		elif parsed["value"] != null:
			le.set_meta(NOTED, [text])
		else:
			le.set_meta(NOTED, noted + [text])
	var shown := WikiMigrate.format_number(res["value"], key)
	var label := _t(str(WikiTpl.find_field(tpl, key).get("label", key)))
	if plain and le.has_focus():
		le.set_meta(SHOWN, le.text)             # the GM is still in the field: the text stays as typed
	else:
		le.text = shown
		le.set_meta(SHOWN, shown)
	if not note_key.is_empty() and _field_edits.get(note_key) is LineEdit:
		(_field_edits[note_key] as LineEdit).text = str((n["extra"] as Dictionary).get(note_key, ""))
	match str(res["kind"]):
		"note":
			if shown.is_empty() or parsed["value"] == null:
				App.toast(_t("“%s” is not a number: “%s” stays as it was, the text is in the note now.") % [text, label], "info")
			else:
				App.toast(_t("“%s”: “%s” is %s now, the text is in the note.") % [text, label, shown], "info")
		"read":
			App.toast(_t("“%s” was read as %s.") % [text, shown], "info")
		"kept":
			App.toast(_t("“%s” is not a number: “%s” stays as it was.") % [text, label], "warning")
