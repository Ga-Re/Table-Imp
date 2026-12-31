class_name LibFolderSuggestPanel
extends HBoxContainer
## "Suggest folders": the preview of what LibFolders.suggest() proposes. Left the folders (tick, symbol, name, number, menu),
## right the entries of the chosen one. Everything can be changed before it is carried out: rename, untick, merge, move single
## entries (drag onto a folder or "Move to …"). Nothing is sorted before the button at the bottom is pressed; then it is one
## step for "Undo".
##
##   LibFolderSuggestPanel.start(owner, host, cat, done)                the entries of a category that lie in no folder
##   LibFolderSuggestPanel.open_dialog(owner, host, suggestions, done)  [{cat, groups, rest}, …], e.g. after an import
##   done.call([category, …])                                           after sorting: show the folders

signal state_changed

var _sug: Array = []                    # [{cat, groups, rest}]
var _rows: Array = []                   # [{cat: index in _sug, group: index or -1 (rest), panel, count, check, edit}]
var _chosen := -1                       # index in _rows
var _list: VBoxContainer
var _title: Label
var _browser: AssetBrowser
var _move: Button
var _sum: Label
var _why: Label


## Think of folders for a category (on a worker) and show them. Nothing fits: a message.
static func start(owner: Node, host: Control, cat: String, done: Callable = Callable()) -> void:
	if Library.folders.broken or not Library.is_loaded():
		LibFolderOps.done(host, [Library.folders.assign([], "")])
		return
	var s: Dictionary = await Library.folders.suggest_async(cat)
	if not is_instance_valid(owner) or not owner.is_inside_tree():
		return
	if (s["groups"] as Array).is_empty():
		App.toast(I18n.t("Every entry already lies in a folder.") if (s["rest"] as Array).is_empty() else I18n.t("Names and tags give no hint for folders here. You can make your own with “New folder”."), "info")
		return
	open_dialog(owner, host, [s], done)


static func open_dialog(owner: Node, host: Control, suggestions: Array, done: Callable = Callable()) -> LibFolderSuggestPanel:
	var p := LibFolderSuggestPanel.new()
	p.setup(suggestions)
	var offer := UI.check(I18n.t("Offer this for new entries after an import"), App.get_setting(LibFolders.OFFER_KEY, true) == true,
		func(on: bool) -> void: App.set_setting(LibFolders.OFFER_KEY, on))
	offer.name = "Offer"
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var intro := UI.muted(I18n.t("Nothing is sorted yet. Rename, untick or merge folders, or drag entries from the right onto another folder."), true)
	intro.custom_minimum_size.x = UI.s(860)
	var d := UI.dialog(owner, I18n.t("Suggested folders"), UI.vbox([intro, p, offer], 10), func() -> void:
		if p.apply(host) and done.is_valid():
			done.call(p.used_cats()), I18n.t("Sort into folders"), 900, 580)
	var sync := func() -> void: d.get_ok_button().disabled = not p.problem().is_empty() or p.picked_count() == 0
	p.state_changed.connect(sync)
	sync.call()
	return p


func setup(suggestions: Array) -> void:
	_sug = suggestions
	_fill()


func _init() -> void:
	add_theme_constant_override("separation", UI.s(14))
	_list = UI.vbox([], 4)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_right", UI.s(10))      # clear of the scroll bar
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_child(_list)
	var sc := UI.scroll(pad)
	sc.name = "Folders"
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_sum = UI.muted("", true)
	_sum.name = "Sum"
	_sum.custom_minimum_size.x = UI.s(380)      # wrapped labels without a width make the window far too tall when it opens
	_why = UI.label("", "Small")
	_why.name = "Why"
	_why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_why.add_theme_color_override("font_color", AppTheme.DANGER)
	_why.visible = false
	_why.custom_minimum_size.x = UI.s(380)
	var left := UI.vbox([sc, _why, _sum], 8)
	left.custom_minimum_size.x = UI.s(390)
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_title = UI.label("", "H3")
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_move = UI.button(tr("Move to …"), "folder", _move_menu, "", tr("Move the selected entries to another folder"))
	_move.name = "MoveTo"
	_move.disabled = true
	_browser = AssetBrowser.new()
	_browser.folder_mode = "off"
	_browser.show_toolbar = false
	_browser.show_recent = false
	_browser.multi_select = true
	_browser.icon_size = 72.0
	_browser.filter = {"ids": []}
	_browser.selection_changed.connect(func(ids: PackedStringArray) -> void: _move.disabled = ids.is_empty())
	var right := UI.vbox([UI.hbox([_title, _move], 8), _browser], 8)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(left)
	add_child(right)

# ================================================================ the folders

func _group(row: int) -> Dictionary:
	var r: Dictionary = _rows[row]
	return {} if int(r["group"]) < 0 else _sug[r["cat"]]["groups"][r["group"]]


func _ids_of(row: int) -> Array:
	var r: Dictionary = _rows[row]
	return _sug[r["cat"]]["rest"] if int(r["group"]) < 0 else _group(row)["ids"]


func _fill(keep: int = 0) -> void:
	UI.clear(_list)
	_rows.clear()
	_chosen = -1
	for c in _sug.size():
		if _sug.size() > 1:
			_list.add_child(UI.label(LibFolderTree.label_of(str(_sug[c]["cat"])), "Bold"))
		for g in (_sug[c]["groups"] as Array).size():
			_add_row(c, g)
		_add_row(c, -1)
	_choose(clampi(keep, 0, _rows.size() - 1))
	_update()


func _add_row(c: int, g: int) -> void:
	var at := _rows.size()
	var r := {"cat": c, "group": g, "panel": null, "count": null, "check": null, "edit": null}
	_rows.append(r)
	var n := UI.label("", "Muted")
	n.custom_minimum_size.x = UI.s(38)
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	r["count"] = n
	var parts: Array = []
	if g < 0:
		var none := UI.muted(tr("Stay in no folder"))
		none.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		none.clip_text = true
		none.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var pic := UI.icon_rect("inbox", 18, AppTheme.FAINT)
		parts = [_gap(26), pic, none, n, _gap(30)]
	else:
		var grp := _group(at)
		var check := UI.check("", bool(grp["on"]), func(on: bool) -> void:
			grp["on"] = on
			_update())
		check.tooltip_text = tr("Use this folder") if bool(grp["on"]) else tr("This folder is chosen for a single entry. Tick it if you want it.")
		r["check"] = check
		var there := not str(grp["folder"]).is_empty()
		var pic := UI.icon_button(str(grp["icon"]) if not str(grp["icon"]).is_empty() else "folder", tr("Symbol and colour …") if not there else tr("This folder is already there."),
			func() -> void: _look(at) if not there else _choose(at), 18)
		pic.icon = UI.icon(str(grp["icon"]) if not str(grp["icon"]).is_empty() else "folder", 18, LibFolderTree.tint(grp["color"], AppTheme.MUTED))
		LibFolderTree.keep_icon_color(pic, true)
		var name: Control
		if there:
			var l := UI.label(str(grp["name"]))
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.clip_text = true
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var mark := UI.label(tr("already there"), "Small")
			mark.add_theme_color_override("font_color", AppTheme.MUTED)
			name = UI.hbox([l, mark], 6)
			name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			var e := UI.line_edit(tr("Name"), str(grp["name"]), func(t: String) -> void:
				grp["name"] = t
				_update())
			e.max_length = LibFolders.MAX_NAME
			e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			e.focus_entered.connect(func() -> void: _choose(at))
			r["edit"] = e
			name = e
		var more := UI.icon_button("ellipsis", tr("More"), func() -> void:
			_choose(at)
			_menu(row_menu(at)), 16)
		more.name = "More"
		parts = [check, pic, name, n, more]
	var panel := PanelContainer.new()
	panel.name = "Row%d" % at
	panel.add_child(UI.hbox(parts, 6))
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_choose(at))
	r["panel"] = panel
	_list.add_child(panel)
	# the whole row takes entries, whatever part of it is under the pointer
	var can := func(_p: Vector2, data: Variant) -> bool: return can_take(at, data)
	var take := func(_p: Vector2, data: Variant) -> void:
		if can_take(at, data):
			move_entries(data["ids"], at)
	for ctl: Node in [panel] + panel.find_children("*", "Control", true, false):
		(ctl as Control).set_drag_forwarding(Callable(), can, take)


static func _gap(w: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size.x = UI.s(w)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _choose(at: int) -> void:
	if at < 0 or at >= _rows.size():
		return
	var other := at != _chosen
	_chosen = at
	for i in _rows.size():
		(_rows[i]["panel"] as PanelContainer).add_theme_stylebox_override("panel", AppTheme.sb(Color(AppTheme.ACCENT, 0.18) if i == at else Color.TRANSPARENT, 6, Color.TRANSPARENT, 0, 6, 3))
	if other:
		_browser.clear_selection()
	_browser.filter = {"ids": _ids_of(at).duplicate()}
	_update()


func _update() -> void:
	for i in _rows.size():
		var n := _ids_of(i).size()
		(_rows[i]["count"] as Label).text = str(n)
		(_rows[i]["panel"] as Control).modulate.a = 1.0 if n > 0 and (int(_rows[i]["group"]) < 0 or bool(_group(i)["on"])) else 0.5
	if _chosen >= 0:
		_title.text = tr("Stay in no folder") if int(_rows[_chosen]["group"]) < 0 else str(_group(_chosen)["name"])
	var folders := _used().size()
	var n := picked_count()
	var stay := -n
	for s: Dictionary in _sug:
		stay += (s["rest"] as Array).size()
		for g: Dictionary in s["groups"]:
			stay += (g["ids"] as Array).size()
	_sum.text = tr("Will be sorted: %s into %s. Unchanged: %s.") % [LibFolderOps.entries(n), LibFolderOps.folders(folders), LibFolderOps.entries(stay)]
	_why.text = problem()
	_why.visible = not _why.text.is_empty()
	state_changed.emit()


func _used() -> Array:
	var out: Array = []
	for i in _rows.size():
		if int(_rows[i]["group"]) >= 0 and bool(_group(i)["on"]) and not _ids_of(i).is_empty():
			out.append(i)
	return out


## Categories that get folders.
func used_cats() -> Array:
	var out: Array = []
	for i: int in _used():
		var c := str(_sug[_rows[i]["cat"]]["cat"])
		if not out.has(c):
			out.append(c)
	return out


## Number of entries that will be sorted.
func picked_count() -> int:
	var n := 0
	for i: int in _used():
		n += _ids_of(i).size()
	return n


## Why it cannot be carried out like this (a name that is no folder name), "" = it can.
func problem() -> String:
	for i: int in _used():
		var g := _group(i)
		if str(g["folder"]).is_empty() and LibFolders.clean_name(str(g["name"])).is_empty():
			return tr("Every ticked folder needs a name without “/”.")
	return ""

# ================================================================ changes

func can_take(at: int, data: Variant) -> bool:
	if not (data is Dictionary) or str(data.get("type", "")) != "library_item":
		return false
	var ids := _ids_of(at)
	for id: Variant in data.get("ids", []):
		if Library.folders.cat_of(str(id)) == str(_sug[_rows[at]["cat"]]["cat"]) and not ids.has(str(id)):
			return true
	return false


## Entries of the preview to another row.
func move_entries(ids: Array, to: int) -> void:
	var s: Dictionary = _sug[_rows[to]["cat"]]
	var want := {}
	for id: Variant in ids:
		if Library.folders.cat_of(str(id)) == str(s["cat"]):
			want[str(id)] = true
	var goes: Array = []
	for list: Array in [s["rest"]] + (s["groups"] as Array).map(func(g: Dictionary) -> Array: return g["ids"]):
		var stay: Array = []
		for id: Variant in list:
			(goes if want.has(str(id)) else stay).append(id)
		list.assign(stay)
	_ids_of(to).append_array(goes)
	if int(_rows[to]["group"]) >= 0 and not goes.is_empty():
		_group(to)["on"] = true
		(_rows[to]["check"] as CheckBox).set_pressed_no_signal(true)
	_choose(_chosen)


## All entries of one folder into another; the first one goes.
func merge(from: int, to: int) -> void:
	var ids := _ids_of(from).duplicate()
	move_entries(ids, to)
	var s: Dictionary = _sug[_rows[from]["cat"]]
	(s["groups"] as Array).remove_at(int(_rows[from]["group"]))
	_fill(to - 1 if from < to else to)


## A new row for these entries.
func add_folder(cat: int, name: String, ids: Array) -> void:
	(_sug[cat]["groups"] as Array).append({"key": "", "name": name, "icon": "", "color": "", "folder": "", "ids": [], "on": true})
	_fill(_chosen)
	for i in _rows.size():
		if int(_rows[i]["cat"]) == cat and int(_rows[i]["group"]) == (_sug[cat]["groups"] as Array).size() - 1:
			move_entries(ids, i)
			_choose(i)
			return


func _look(at: int) -> void:
	var g := _group(at)
	_choose(at)
	WikiLook.pick(self, str(g["name"]), str(g["icon"]), str(g["color"]), "folder", AppTheme.MUTED, func(icon: String, color: String) -> void:
		g["icon"] = icon
		g["color"] = color
		_fill(at))


## Rows of the same category, as menu entries.
func _targets(at: int, text: String, pick: Callable) -> Array:
	var out: Array = []
	for i in _rows.size():
		if i != at and _rows[i]["cat"] == _rows[at]["cat"] and int(_rows[i]["group"]) >= 0:
			var g := _group(i)
			out.append([text % str(g["name"]), str(g["icon"]) if not str(g["icon"]).is_empty() else "folder", pick.bind(i), null, LibFolderTree.tint(g["color"], AppTheme.MUTED)])
	return out


## Context menu whose folder symbols have the folder's colour (5th value of an item).
func _menu(items: Array) -> void:
	var m := UI.context_menu(self, items)
	for i in items.size():
		if items[i] is Array and (items[i] as Array).size() > 4:
			m.set_item_icon(i, UI.icon(str(items[i][1]), 16, items[i][4]))


func row_menu(at: int) -> Array:
	var items: Array = []
	if str(_group(at)["folder"]).is_empty():
		items.append([tr("Symbol and colour …"), "palette", func() -> void: _look(at)])
	var others := _targets(at, tr("Merge with “%s”"), func(i: int) -> void: merge(at, i))
	if not items.is_empty() and not others.is_empty():
		items.append(null)
	items.append_array(others)
	return items


## "Move to …" for the selected entries.
func move_menu() -> Array:
	var ids := Array(_browser.selected_ids())
	var c := int(_rows[_chosen]["cat"])
	var items: Array = [[tr("New folder …"), "folder-plus", func() -> void:
		LibFolderOps.ask_name(self, tr("New folder"), tr("%d entries go into it.") % ids.size() if ids.size() != 1 else tr("1 entry goes into it."), "",
			func(n: String) -> String: return tr("This name cannot be used for a folder.") if LibFolders.clean_name(n).is_empty() else "",
			func(n: String) -> void: add_folder(c, n, ids), tr("Create"))]]
	for i in _rows.size():
		if i != _chosen and int(_rows[i]["cat"]) == c and int(_rows[i]["group"]) < 0:
			items.append([tr("In no folder"), "inbox", func() -> void: move_entries(ids, i)])
	items.append(null)
	items.append_array(_targets(_chosen, "%s", func(i: int) -> void: move_entries(ids, i)))
	return items


func _move_menu() -> void:
	if not _browser.selected_ids().is_empty():
		_menu(move_menu())


## Carry it out: one step for "Undo".
func apply(host: Control) -> bool:
	var steps: Array = []
	var n := 0
	var made := 0
	for s: Dictionary in _sug:
		var step := Library.folders.apply_suggestion(str(s["cat"]), s["groups"])
		n += int(step.get("moved", 0))
		made += int(step.get("made", 0))
		steps.append(step)
	var text := (tr("1 entry sorted.") if n == 1 else tr("%d entries sorted.") % n)
	if made > 0:
		text += " " + (tr("1 new folder.") if made == 1 else tr("%d new folders.") % made)
	return LibFolderOps.done(host, steps, text)
