class_name WikiList
extends VBoxContainer
## The wiki list (plan docs/PLAN-wiki-merge.md §4.1): the entries of a world and of the current campaign, grouped by
## category (foldable, with counts), places below the place they lie in. Quick filter while typing; the filter button
## beside it unfolds the filter (WikiFilterPanel, several choices per group); sort A–Z or "last edited", optional second
## line (summary).
## Rows: template symbol in its colour, title, what the players of the campaign know. Entries can be dragged onto folders
## and maps (drag data {type: "dmc_wiki", ids}), folders onto folders.
##
## Folders (user decision 21 Dec 2026), in every category:
##   smart folders  (WikiSmart) at the top of their category, their own symbol, name and live count; unfolded they show
##                  the matching entries flat (an entry can show there and at its own place). Players' view: only what
##                  the players know, a smart folder without such an entry is left out. Start folded.
##   normal folders (WikiFolders: real directories inside the template folders) in every category but places, after the
##                  smart folders and before the entries; entries without a folder stay at the top of the category,
##                  entries inside a folder still nest below the place they lie in. Players' view: no empty folder and
##                  none of only entries they do not know. While searching the list is flat (no folders).
## Entries of a category can be put below each other by hand (WikiNest, up to 3 steps): dropped onto an entry, or with the
## menu. Dropped onto the category or a folder they are back on top there.
## A click on a folder row folds / unfolds it (it opens no entry). Right click: the menus of categories, folders, smart
## folders and entries (players' view: a folder's gallery and print only; a smart folder's tooltip is its name, not its
## rules). "Show as gallery" of a folder: the signal show_folder (the wiki view shows its entries; has_folder() follows
## the view, so a folder hidden from the players ends its gallery there).

signal open_page(id: String)
signal new_page(template_key: String)
signal new_page_in(template_key: String, rel: String)  # "New entry here …" of a folder: made, then moved into folder rel
signal new_page_below(template_key: String, parent_id: String)   # "New entry below …": made, then put below that entry
signal show_folder(meta: String)                       # "Show as gallery": META_SMART + id or META_FOLDER + "<cat>|<rel>"
signal files_on_page(id: String, files: PackedStringArray)   # picture files from the Finder dropped onto an entry's tile
signal folded_changed
signal shown_changed                     # the shown entries may have changed (filter, chips, scope): the gallery follows

const NOTES_CAT := "notes"
const META_CAT := "cat:"
const META_FOLDER := "folder:"           # folder:<category id>|<rel> (one folder merged over the category's template folders)
const META_SMART := "smart:"             # smart:<smart folder id>
const META_SUB := "sub:"                 # folded["sub:<page id>"]: an entry with entries below it is folded
const OPEN_KEY := "open:"                # folded["open:smart:<id>"]: an unfolded smart folder (they start folded)
const OPEN_FILTERS := "open:filters"      # folded[…]: the filter is unfolded
## prefs.view: how the entries show ("tree", else a mode of WikiBrowser).
const VIEWS := [["tree", "Tree##wiki view", "list-tree"], ["icons", "Symbols##wiki view", "layout-grid"], ["rows", "Folder list##wiki view", "list"],
	["columns", "Columns##wiki view", "columns-3"]]
const DRAG_TYPE := "dmc_wiki"
const DRAG_FOLDER := "dmc_wiki_folder"   # {type, world_id, cat, rel, locked}
const UNDO_SECONDS := 20.0

var wid := ""
var cid := ""                            # the current campaign (its entries show with the world's)
var view_cid := ""                       # players' view: only what this campaign knows
var page_id := ""
var _pending_open := ""                   # a clicked row that opens on the next idle moment (a refresh meanwhile keeps it)
var folded: Dictionary = {}              # category / folder meta -> true (folded); OPEN_KEY + smart meta -> true (unfolded)
var prefs: Dictionary = {}               # sort, second_line, scope ("both" | "world" | "campaign" | "all") and the filter (WikiFilter)

var _search: LineEdit
var _tree: Tree
var _browser: WikiBrowser                # the other views: folders to click through, made from the tree's rows
var _view_btn: Button
var _filters: WikiFilterPanel
var _filter_btn: Button
var _badge: Label                        # number of filters in use, on the filter button
var _test: WikiFilter.Test
var _test_of := 0                        # what _test was made from (see _filter)
var _undo_bar: HBoxContainer
var _none: VBoxContainer                 # "no entry matches" with a button to take the filter back
var _undo_timer: Timer
var _quiet := false
var _tpl_cache: Dictionary = {}
var _timer: Timer
var _in_tree_signal := 0                 # > 0 while a signal of the tree runs (it must not be cleared then)
var _refresh_queued := false
var _shown := ""                         # signature of what the rows show (see _signature)
var _folders_rev := 0                    # counts Notes.folders_changed (empty folders show too)
var _world_rev := -1                     # Wiki.world_revision() when the rows were built (smart folders, templates)
var _focus := ""                         # a folder row marked instead of an entry (its gallery is shown)
var _focus_reveal := false               # _focus still has to be unfolded and scrolled to (its row was not there yet)
var _press: TreeItem                     # a folder row pressed with the left button (toggled when released on it)
var _light: Dictionary = {}              # page id -> light entry (drop checks), for _light_stamp (world | revision)
var _light_stamp := ""
var refreshes := 0                       # how often the rows were built (tests)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(6))
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.15
	_timer.timeout.connect(refresh)
	add_child(_timer)
	_undo_timer = Timer.new()
	_undo_timer.one_shot = true
	_undo_timer.wait_time = UNDO_SECONDS
	_undo_timer.timeout.connect(_hide_undo)
	add_child(_undo_timer)
	_search = UI.search_box(I18n.t("Filter entries …"), func(_t: String) -> void: _timer.start())
	_search.name = "Filter"
	_search.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and (e as InputEventKey).keycode == KEY_ENTER:
			var first := _first_page(_tree.get_root()) if view() == "tree" else _browser.first_page()
			if not first.is_empty():
				open_page.emit(first))
	_filters = WikiFilterPanel.new()
	_filters.changed.connect(func() -> void:
		prefs = _filters.prefs
		folded_changed.emit()
		refresh.call_deferred())
	_filters.save_requested.connect(func() -> void: save_filter())
	_filter_btn = UI.tool_button("filter", I18n.t("Filters"))
	_filter_btn.name = "FilterButton"
	_filter_btn.icon = UI.icon("filter", 16)
	_filter_btn.pressed.connect(func() -> void: show_filters(_filter_btn.button_pressed))
	_badge = count_badge(_filter_btn)
	var sort_btn := UI.icon_button("arrow-up-down", I18n.t("Sort and show"), _more_menu, 16)
	sort_btn.name = "SortMenu"
	_view_btn = UI.icon_button("list-tree", I18n.t("View"), func() -> void: UI.context_menu(self, view_items()), 16)
	_view_btn.name = "ViewMenu"
	for b: Button in [sort_btn, _view_btn]:
		b.focus_mode = Control.FOCUS_NONE
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resized.connect(_filters.fit)
	_undo_bar = UI.hbox([], 6)
	_undo_bar.name = "UndoBar"
	_undo_bar.visible = false
	_tree = Tree.new()
	_tree.name = "WikiTree"
	_tree.hide_root = true
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tree.select_mode = Tree.SELECT_MULTI
	_tree.allow_rmb_select = false         # a right click shows the menu of its row only (see _tree_input)
	# the tree cannot be cleared or filled inside its own mouse / selection signals: refresh() waits while they run
	_tree.item_selected.connect(func() -> void: _guard(func() -> void: _on_selected(_tree.get_selected())))
	_tree.multi_selected.connect(func(it: TreeItem, _c: int, sel: bool) -> void:
		if sel and not _quiet:
			_guard(func() -> void: _on_selected(it)))
	_tree.button_clicked.connect(func(item: TreeItem, col: int, id: int, mb: int) -> void: _guard(func() -> void: _on_button(item, col, id, mb)))
	_tree.item_collapsed.connect(func(item: TreeItem) -> void:
		var meta := str(item.get_metadata(0))
		if _quiet:
			return
		if meta.begins_with(META_SMART):
			if item.collapsed:
				folded.erase(OPEN_KEY + meta)
			else:
				folded[OPEN_KEY + meta] = true
		elif meta.begins_with(META_CAT) or meta.begins_with(META_FOLDER):
			if item.collapsed:
				folded[meta] = true
			else:
				folded.erase(meta)
		elif meta.is_empty() or item.has_meta("smart"):
			return
		elif item.collapsed:
			folded[META_SUB + meta] = true
		else:
			folded.erase(META_SUB + meta)
		_guard(folded_changed.emit))
	_tree.gui_input.connect(_tree_input)
	_tree.set_drag_forwarding(_drag_data, _can_drop, _drop)
	Notes.folders_changed.connect(func(_c: String) -> void: _folders_rev += 1)
	Wiki.bus().changed.connect(_on_wiki_changed)
	add_child(UI.hbox([_search, _filter_btn, sort_btn, _view_btn], 2))
	add_child(_filters)
	add_child(_undo_bar)
	var none := UI.muted(I18n.t("No entry matches."))
	none.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var all_btn := UI.button(I18n.t("Reset filters"), "x", func() -> void:
		_search.text = ""
		WikiFilter.reset(prefs)
		folded_changed.emit()
		refresh.call_deferred())
	all_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_none = UI.vbox([none, all_btn], 8)
	_none.name = "NoMatch"
	_none.visible = false
	add_child(_none)
	add_child(SoftEdge.wrap(_tree))
	_browser = WikiBrowser.new()
	_browser.name = "WikiBrowser"
	_browser.visible = false
	_browser.setup(self)
	add_child(_browser)


## The view in use: "tree", or a mode of WikiBrowser.
func view() -> String:
	var v := str(prefs.get("view", "tree"))
	return v if VIEWS.any(func(x: Array) -> bool: return x[0] == v) else "tree"


func set_view(v: String) -> void:
	_browser.forget()
	_set_pref("view", v)


func view_items() -> Array:
	return VIEWS.map(func(x: Array) -> Array: return [("✓ " if view() == x[0] else "") + I18n.t(str(x[1])), str(x[2]), set_view.bind(str(x[0]))])


## Are the hits of a search or filter shown (then the folder views show all of them at once)?
func is_flat() -> bool:
	return not _search.text.strip_edges().is_empty() or _filter().active()


func _show_view() -> void:
	var v := view()
	for x: Array in VIEWS:
		if x[0] == v:
			_view_btn.icon = UI.icon(str(x[2]), 16)
	_tree.visible = v == "tree"
	_browser.visible = v != "tree" and not _none.visible
	if v != "tree":
		_browser.mode = v
		_browser.fill()


func _guard(fn: Callable) -> void:
	_in_tree_signal += 1
	fn.call()
	_in_tree_signal -= 1


## A world file changed (smart folders, templates, categories): the rows follow on the next idle moment.
func _on_wiki_changed(world_id: String) -> void:
	if world_id == wid and not _shown.is_empty() and Wiki.world_revision() != _world_rev:
		refresh_soon()


## Show the entries of a world. cur_cid: the current campaign; players: what that campaign's players know ("" = GM).
## The rows are built again only when something they show changed (else the current entry is just marked).
func show_world(world_id: String, cur_cid: String, players: String, current: String) -> void:
	if world_id != wid:
		_hide_undo()
		_focus = ""
		_focus_reveal = false
	wid = world_id
	cid = cur_cid
	view_cid = players
	page_id = current if _pending_open.is_empty() else _pending_open
	var sig := _signature() if not _shown.is_empty() and not _refresh_queued else ""
	if not sig.is_empty() and sig == _shown:
		_mark_current()
		return
	refresh(sig)


## Mark the entry shown on the right (the rows stay; a row that is part of a multi-selection keeps it).
func set_current(id: String) -> void:
	_focus = ""
	_focus_reveal = false
	if not _pending_open.is_empty():
		return                               # a clicked row opens right after: it stays marked
	page_id = id
	_select(id)


## Mark a folder row (META_SMART + id or META_FOLDER + "<cat>|<rel>") instead of an entry: its gallery is shown.
## unfold: its category and parent folders unfold, a smart folder / folder itself too, and the row scrolls into view; a
## filter that hides the row (filter text, a category / template / tag chip, see _clear_hiding_filters) is cleared first.
func mark_folder(meta: String, unfold: bool = true) -> void:
	_focus = meta
	if unfold:
		if meta.begins_with(META_SMART):
			folded[OPEN_KEY + meta] = true
		else:
			folded.erase(meta)
	var it := _find(_tree.get_root(), meta)
	if it == null and unfold and _clear_hiding_filters(meta):
		_focus_reveal = true
		folded_changed.emit()                # the cleared chips are saved with the list's prefs
		refresh()                            # revealed by _mark_current (inside a tree signal: on the next idle moment)
		return
	if it == null:
		_focus_reveal = _focus_reveal or unfold  # not built yet (e.g. just made): unfolded and scrolled to when it is
		return
	_focus_reveal = false
	_quiet = true
	if unfold:
		var up := it.get_parent()
		while up != null and up != _tree.get_root():
			folded.erase(str(up.get_metadata(0)))
			up.collapsed = false
			up = up.get_parent()
		it.collapsed = false
	if not it.is_selected(0):
		_tree.deselect_all()
		it.select(0)
	if unfold:
		_tree.scroll_to_item(it)
	_quiet = false
	if view() != "tree":
		_browser.show_current("")
		if unfold and not is_flat():
			_browser.go_to(WikiBrowser._path_of(it, _tree.get_root()))
	if unfold:
		folded_changed.emit()


## Clear what keeps the row of folder meta out of the list (⌘K or the Play card open a folder while the list is
## filtered): the filter text (no folder rows while searching), a category chip of another category, a template chip
## of another category, and template / tag chips that leave the folder without a matching entry. -> something cleared.
func _clear_hiding_filters(meta: String) -> bool:
	var cat := _folder_category(meta)
	if cat.is_empty():
		return false
	var changed := false
	if not _search.text.strip_edges().is_empty():
		_search.text = ""                    # (setting the text emits no text_changed: no second refresh)
		changed = true
	if not _filter().shows_category(cat):
		prefs.erase("cat")
		prefs.erase("tpl")
		changed = true
	if _filter().active() and not _has_chip_match(meta):
		var sc := scope()
		WikiFilter.reset(prefs)
		if sc != "both":
			prefs["scope"] = sc
		changed = true
	return changed


## Does folder meta hold an entry that passes the template / tag chips (else a narrowed list leaves its row out)?
func _has_chip_match(meta: String) -> bool:
	if meta.begins_with(META_SMART):
		var f := WikiSmart.get_folder(wid, meta.trim_prefix(META_SMART))
		return not f.is_empty() and not _smart_pages(f, true).is_empty()
	var parts := _folder_parts(meta)
	var low := str(parts[1]).to_lower()
	var rows := visible_pages().filter(_passes_chips)
	for e: Dictionary in WikiFolders.tree(wid, str(parts[0]), cid, scope(), rows, view_cid):
		if str(e["rel"]).to_lower() == low:
			return int(e["total"]) > 0
	return false


## Is the list showing this world, campaign and view?
func shows(world_id: String, cur_cid: String, players: String) -> bool:
	return wid == world_id and cid == cur_cid and view_cid == players and not _shown.is_empty()


func focus_filter() -> void:
	_search.grab_focus()
	_search.select_all()

# ================================================================ data

func _tpl(key: String) -> Dictionary:
	if not _tpl_cache.has(key):
		_tpl_cache[key] = WikiTpl.get_tpl(wid, key)
	return _tpl_cache[key]


## The list's scope chip ("both" | "world" | "campaign" | "all").
func scope() -> String:
	var s := str(prefs.get("scope", "both"))
	return s if WikiFolders.SCOPES.has(s) else "both"


## The pages the list shows (world + current campaign, the scope filter, players' view).
func visible_pages() -> Array:
	var sc := scope()
	var out: Array = []
	for p: Dictionary in Wiki.pages(wid):
		var pc := str(p.get("campaign", ""))
		match sc:
			"world":
				if not pc.is_empty():
					continue
			"campaign":
				if pc.is_empty() or pc != cid:
					continue
			"both":
				if not pc.is_empty() and pc != cid:
					continue
		if not view_cid.is_empty():
			if not pc.is_empty() and pc != view_cid:
				continue
			if Wiki.known(view_cid, str(p["id"])) == "unknown":
				continue
		out.append(p)
	return out


## The entries the list shows now (scope, players' view, chips and the filter text), for the gallery.
func shown_pages() -> Array:
	return _shown_of(visible_pages())


func _shown_of(pages: Array) -> Array:
	var words := _search.text.strip_edges().to_lower().split(" ", false) if _search != null else PackedStringArray()
	var test := _filter()
	return pages.filter(func(p: Dictionary) -> bool: return test.passes(p) and _matches(p, words))


func _matches(p: Dictionary, words: PackedStringArray) -> bool:
	if words.is_empty():
		return true
	var hay := (str(p["title"]) + " " + str(Wiki.field(p, "summary")) + " " + " ".join(PackedStringArray((p.get("tags", []) as Array).map(func(t: Variant) -> String: return "#" + str(t))))).to_lower()
	for w in words:
		if not hay.contains(w):
			return false
	return true


func _passes_chips(p: Dictionary) -> bool:
	return _filter().passes(p)


## The filter's choices ready to test entries (made again when they, the world or the campaign changed).
func _filter() -> WikiFilter.Test:
	var know := view_cid if not view_cid.is_empty() else cid
	var h := hash([wid, know, prefs, Wiki.world_revision()])
	if _test == null or h != _test_of:
		_test = WikiFilter.compile(wid, prefs, know)
		_test_of = h
	return _test


## "12 of 80 entries" while something is filtered, else "80 entries".
func count_text() -> String:
	if wid.is_empty():
		return ""
	var seen := visible_pages()
	var n := _shown_of(seen).size()
	var all := seen.size()
	return I18n.t("%d of %d entries") % [n, all] if n != all else I18n.t("%d entries") % n if n != 1 else I18n.t("1 entry")


## Number of filters in use.
func filter_count() -> int:
	return WikiFilter.count(prefs)


## Unfold / fold the filter.
func show_filters(on: bool, animate: bool = true) -> void:
	if on:
		folded[OPEN_FILTERS] = true
	else:
		folded.erase(OPEN_FILTERS)
	_filter_btn.set_pressed_no_signal(on)
	_filters.set_open(on, animate)
	_fill_chips()
	folded_changed.emit()


## A small number on the corner of a button (hidden while its text is empty).
static func count_badge(b: Button) -> Label:
	var l := UI.label("", "Small")
	l.name = "Badge"
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", UI.s(10))
	l.add_theme_color_override("font_color", AppTheme.ON_ACCENT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = AppTheme.ACCENT
	sb.set_corner_radius_all(UI.s(7))
	sb.content_margin_left = UI.s(4)
	sb.content_margin_right = UI.s(4)
	l.add_theme_stylebox_override("normal", sb)
	l.custom_minimum_size = UI.sv(14, 14)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	l.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	l.visible = false
	b.add_child(l)
	return l


static func set_badge(l: Label, n: int) -> void:
	l.text = str(n)
	l.visible = n > 0


## The entries of a smart folder as the list shows them (the engine's pages; without a current campaign only the world's,
## unless the folder looks at all campaigns). chips: also the list's template / tag chips. players: whose view (the
## list's view_cid by default; "" = the GM's).
func _smart_pages(f: Dictionary, chips: bool, players: Variant = null) -> Array:
	var pv := view_cid if players == null else str(players)
	var ps := WikiSmart.pages(wid, f, cid, pv, scope() == "all")
	if cid.is_empty() and pv.is_empty() and str(f.get("campaigns", "")) != "all" and scope() != "all":
		ps = ps.filter(func(p: Dictionary) -> bool: return str(p.get("campaign", "")).is_empty())
	if chips:
		ps = ps.filter(_passes_chips)
	return ps


## The entries of a folder row (META_SMART + id: its matches; META_FOLDER + "<cat>|<rel>": the entries inside it and its
## sub-folders, A–Z), as the list shows them (scope, players' view; not the filter). For the gallery, print and export.
## players: evaluate for the players of that campaign instead of the list's view (a smart folder's rules then only see
## what those players can read), e.g. the players' print from the GM's view.
func folder_pages(meta: String, players: Variant = null) -> Array:
	var pv := view_cid if players == null else str(players)
	if meta.begins_with(META_SMART):
		var f := WikiSmart.get_folder(wid, meta.trim_prefix(META_SMART))
		return [] if f.is_empty() else _smart_pages(f, false, pv)
	if meta.begins_with(META_FOLDER):
		var parts := _folder_parts(meta)
		return WikiTools.folder_pages(wid, parts[0], parts[1], cid, scope(), pv, visible_pages() if pv == view_cid else null)
	return []


## The name of a folder row ("" = unknown).
func folder_title(meta: String) -> String:
	if meta.begins_with(META_SMART):
		return str(WikiSmart.get_folder(wid, meta.trim_prefix(META_SMART)).get("name", ""))
	if meta.begins_with(META_FOLDER):
		return _folder_parts(meta)[1].get_file()
	return ""


## Does the folder of a row exist as the list's view shows it (a smart folder of the world; a normal folder of the
## category, empty ones too)? In the players' view only the folders the list shows them: a smart folder that shows them
## something (WikiSmart.shown), a normal folder with an entry they know (WikiFolders.tree with view_cid).
func has_folder(meta: String) -> bool:
	if meta.begins_with(META_SMART):
		var id := meta.trim_prefix(META_SMART)
		var f := WikiSmart.get_folder(wid, id)
		if f.is_empty():
			return false
		if view_cid.is_empty():
			return true
		return WikiSmart.shown(wid, str(f["category"]), cid, view_cid, scope() == "all").any(func(x: Dictionary) -> bool: return str(x["id"]) == id)
	if meta.begins_with(META_FOLDER):
		return not _folder_entry(meta, view_cid).is_empty()
	return false


## [category id, rel] of a folder meta.
func _folder_parts(meta: String) -> Array:
	var s := meta.trim_prefix(META_FOLDER)
	var at := s.find("|")
	return [s, ""] if at < 0 else [s.substr(0, at), s.substr(at + 1)]


## The WikiFolders.tree entry of a folder meta ({} = none; of the list's scope, the GM's view unless players is given).
func _folder_entry(meta: String, players: String = "") -> Dictionary:
	var parts := _folder_parts(meta)
	var low := str(parts[1]).to_lower()
	if low.is_empty():
		return {}
	for e: Dictionary in WikiFolders.tree(wid, str(parts[0]), cid, scope(), null, players):
		if str(e["rel"]).to_lower() == low:
			return e
	return {}


## The category id of a folder row ("" = unknown smart folder).
func _folder_category(meta: String) -> String:
	if meta.begins_with(META_SMART):
		return str(WikiSmart.get_folder(wid, meta.trim_prefix(META_SMART)).get("category", ""))
	return str(_folder_parts(meta)[0]) if meta.begins_with(META_FOLDER) else ""


## A light page entry by id (for drop checks; Notes.get_note reads the file).
func _light_of(id: String) -> Dictionary:
	var stamp := "%s|%d" % [wid, Wiki.revision()]
	if _light_stamp != stamp:
		_light.clear()
		for p: Dictionary in Wiki.pages(wid):
			_light[str(p["id"])] = p
		_light_stamp = stamp
	return _light.get(id, {})

# ================================================================ filling

## What the rows would show (titles, kinds, places, folders, tags, short descriptions, knowledge, filters, the entries of
## the smart folders): when it is the same, a refresh is not needed.
func _signature() -> String:
	if wid.is_empty():
		return "-"
	var know := view_cid if not view_cid.is_empty() else cid
	var recent := str(prefs.get("sort", "az")) == "recent" or not str(prefs.get("age", "")).is_empty()
	var parts := PackedStringArray([wid, cid, view_cid, str(Wiki.world_revision()), str(_folders_rev), JSON.stringify(prefs),
		_search.text, I18n.t("Other##category")])
	for p: Dictionary in Wiki.pages(wid):
		var id := str(p["id"])
		parts.append("%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [id, p["title"], Wiki.kind_of(p), p.get("campaign", ""), p.get("folder", ""),
			p.get("tags", []), Wiki.field(p, "summary"), Wiki.parent_title(p), Wiki.known(know, id) if not know.is_empty() else "",
			p.get("mtime", 0) if recent else ""])
	for f: Dictionary in WikiSmart.list(wid):
		parts.append("smart|%s|%s" % [f["id"], ",".join(PackedStringArray(_smart_pages(f, false).map(func(p: Dictionary) -> String: return str(p["id"]))))])
	return "\n".join(parts)


## Build the rows again on the next idle moment (several calls: once).
func refresh_soon() -> void:
	if _refresh_queued:
		return
	_refresh_queued = true
	(func() -> void:
		if _refresh_queued:
			refresh()).call_deferred()


## sig: _signature() when the caller has just worked it out.
func refresh(sig: String = "") -> void:
	if _in_tree_signal > 0:
		refresh_soon()                       # the tree cannot be cleared inside its own mouse / selection signals
		return
	_refresh_queued = false
	refreshes += 1
	_shown = sig if not sig.is_empty() else _signature()
	_world_rev = Wiki.world_revision()
	_tpl_cache.clear()
	_press = null
	_fill_chips()
	_none.visible = not wid.is_empty() and (filter_count() > 0 or not _search.text.strip_edges().is_empty()) and shown_pages().is_empty()
	_quiet = true
	_tree.clear()
	shown_changed.emit.call_deferred()
	var root := _tree.create_item()
	if wid.is_empty():
		_quiet = false
		_show_view()
		return
	var words := _search.text.strip_edges().to_lower().split(" ", false)
	var all := shown_pages()
	var by_key := {}
	for p: Dictionary in all:
		var k := Wiki.kind_of(p)
		if not by_key.has(k):
			by_key[k] = []
		(by_key[k] as Array).append(p)
	var searching := not words.is_empty()
	var test := _filter()
	var narrowed := test.active()
	for cat: Dictionary in WikiTpl.categories(wid):
		var cat_id := str(cat["id"])
		if not test.shows_category(cat_id):
			continue                         # the filter names other ones
		var keys: Array = cat["templates"]
		var rows: Array = []
		for k: String in keys:
			rows.append_array(by_key.get(k, []))
		var enabled := keys.filter(func(k: String) -> bool: return WikiTpl.is_on(wid, k))
		var smart: Array = []                # [[folder, its entries], …]
		if not searching:
			for f: Dictionary in WikiSmart.shown(wid, cat_id, cid, view_cid, scope() == "all"):
				var ps := _smart_pages(f, true)
				if not narrowed or not ps.is_empty():
					smart.append([f, ps])
		if rows.is_empty() and smart.is_empty() and (searching or narrowed or enabled.is_empty() or not view_cid.is_empty()):
			continue
		var g := _tree.create_item(root)
		var cid_key := META_CAT + cat_id
		g.set_text(0, "%s  %d" % [_label(str(cat["label"])), rows.size()])
		g.set_metadata(0, cid_key)
		var look := _tpl(str(keys[0])) if not keys.is_empty() else {}
		_note(g, _label(str(cat["label"])), rows.size(), str(look.get("icon", "folder")), AppTheme.ink(Color(str(look.get("color", WikiTpl.DEFAULT_COLOR)))))
		g.set_selectable(0, false)
		g.set_custom_color(0, AppTheme.MUTED)
		g.set_icon(0, UI.icon(str(_tpl(str(keys[0])).get("icon", "folder")) if not keys.is_empty() else "folder", 15, AppTheme.ink(Color(str(look.get("color", WikiTpl.DEFAULT_COLOR))))))
		if not keys.is_empty() and view_cid.is_empty():
			g.add_button(0, UI.icon("plus", 14, AppTheme.MUTED), 1, false, I18n.t("New entry in this category"))
		for s: Array in smart:
			_smart_row(g, s[0], s[1])
		if searching or not WikiFolders.allowed(wid, cat_id):
			_fill_nested(g, _sorted(rows), searching)
		else:
			_fill_folders(g, cat_id, rows, narrowed)
		g.collapsed = folded.has(cid_key) and not searching
	# a key of an unknown template (an old page): show it under "Other"
	var known_keys := {}
	for cat: Dictionary in WikiTpl.categories(wid):
		for k: String in cat["templates"]:
			known_keys[k] = true
	var stray: Array = []
	for k: String in by_key:
		if not known_keys.has(k):
			stray.append_array(by_key[k])
	if not stray.is_empty():
		var g := _tree.create_item(root)
		g.set_text(0, "%s  %d" % [I18n.t("Other##category"), stray.size()])
		g.set_metadata(0, META_CAT + "stray")
		_note(g, I18n.t("Other##category"), stray.size(), "folder", AppTheme.MUTED)
		g.set_selectable(0, false)
		g.set_custom_color(0, AppTheme.MUTED)
		_fill_nested(g, _sorted(stray), searching)
	_quiet = false
	_show_view()
	_mark_current()


## What the folder views show of a folder row.
static func _note(it: TreeItem, name: String, count: int, icon: String, color: Color) -> void:
	it.set_meta("name", name)
	it.set_meta("count", count)
	it.set_meta("icon", icon)
	it.set_meta("color", color)


func _label(s: String) -> String:
	return I18n.t(s)


func _sorted(rows: Array) -> Array:
	var out := rows.duplicate()
	if str(prefs.get("sort", "az")) == "recent":
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("mtime", 0)) > int(b.get("mtime", 0)))
	else:
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out


## Rows below the page they lie in (located_in / part_of, any depth; while searching: flat).
func _fill_nested(g: TreeItem, rows: Array, flat: bool) -> void:
	var by_title := {}
	for p: Dictionary in rows:
		by_title[str(p["title"]).strip_edges().to_lower()] = p
	var items := {}
	var add := func(self_ref: Callable, p: Dictionary, depth: int) -> TreeItem:
		var id := str(p["id"])
		if items.has(id):
			return items[id]
		var parent: TreeItem = g
		var pt := Wiki.parent_title(p).strip_edges().to_lower() if not flat else ""
		if not pt.is_empty() and by_title.has(pt) and str(by_title[pt]["id"]) != id and depth < 8:
			items[id] = null
			parent = self_ref.call(self_ref, by_title[pt], depth + 1)
		var it := _tree.create_item(parent)
		_row(it, p)
		items[id] = it
		return it
	for p: Dictionary in rows:
		if items.get(str(p["id"])) == null:
			items.erase(str(p["id"]))
		add.call(add, p, 0)
	if not flat:
		for id: String in items:
			var it: TreeItem = items[id]
			if it != null and it.get_first_child() != null and folded.has(META_SUB + id):
				it.collapsed = true


## The normal folders of a category (WikiFolders.tree: merged over its template folders, world + campaign) with the
## entries inside them; entries without a folder at the top of the category, after the folders. narrowed (a template or
## tag chip): folders without a matching entry are left out.
func _fill_folders(g: TreeItem, cat_id: String, rows: Array, narrowed: bool) -> void:
	var items := {}                          # lower-case rel -> TreeItem
	var in_folder := {}                      # page id -> lower-case rel
	for e: Dictionary in WikiFolders.tree(wid, cat_id, cid, scope(), rows, view_cid):
		if narrowed and int(e["total"]) == 0:
			continue
		var rel := str(e["rel"])
		var parent: TreeItem = items.get(str(e["parent"]).to_lower(), g)
		var it := _tree.create_item(parent)
		var meta := META_FOLDER + cat_id + "|" + rel
		it.set_text(0, "%s  %d" % [str(e["name"]), int(e["total"])])
		var look := WikiLook.of_folder(wid, cat_id, rel)
		var symbol := str(look["icon"]) if not str(look["icon"]).is_empty() else "folder"
		var tint := WikiLook.color_or(look["color"], AppTheme.MUTED)
		it.set_icon(0, UI.icon(symbol, 15, tint))
		it.set_metadata(0, meta)
		_note(it, str(e["name"]), int(e["total"]), symbol, tint)
		it.set_meta("own_color", not str(look["color"]).is_empty())
		it.set_meta("locked", bool(e.get("locked", false)))
		if bool(e.get("locked", false)):
			it.set_tooltip_text(0, I18n.t("This folder holds the folder of a world: its name and place stay."))
		it.collapsed = folded.has(meta)
		items[rel.to_lower()] = it
		for id: Variant in e["ids"]:
			in_folder[str(id)] = rel.to_lower()
	var top: Array = []
	var inside := {}                         # lower-case rel -> [rows]
	for p: Dictionary in rows:
		var r := str(in_folder.get(str(p["id"]), ""))
		if r.is_empty() or not items.has(r):
			top.append(p)
		else:
			if not inside.has(r):
				inside[r] = []
			(inside[r] as Array).append(p)
	for r: String in inside:
		_fill_nested(items[r], _sorted(inside[r]), false)
	_fill_nested(g, _sorted(top), false)


## A smart folder row with its matching entries (flat, in the folder's own order).
func _smart_row(g: TreeItem, f: Dictionary, pages: Array) -> void:
	var it := _tree.create_item(g)
	var meta := META_SMART + str(f["id"])
	it.set_text(0, "%s  %d" % [str(f["name"]), pages.size()])
	it.set_icon(0, UI.icon(WikiSmart.icon_of(f), 15, WikiSmart.color_of(f)))
	it.set_metadata(0, meta)
	_note(it, str(f["name"]), pages.size(), WikiSmart.icon_of(f), WikiSmart.color_of(f))
	# the rules name GM fields and the texts the GM searches for: the players' view shows only the name
	it.set_tooltip_text(0, WikiSmart.describe(wid, f) if view_cid.is_empty() else str(f["name"]))
	for p: Dictionary in pages:
		var c := _tree.create_item(it)
		_row(c, p)
		c.set_meta("smart", str(f["id"]))
	it.collapsed = not folded.has(OPEN_KEY + meta)


func _row(it: TreeItem, p: Dictionary) -> void:
	var id := str(p["id"])
	var key := Wiki.kind_of(p)
	var t := _tpl(key)
	var color := AppTheme.ink(Color(str(t.get("color", WikiTpl.DEFAULT_COLOR))))
	var text := str(p["title"])
	var summary := str(Wiki.field(p, "summary")).strip_edges()
	if bool(prefs.get("second_line", false)) and not summary.is_empty():
		text += "\n" + summary.left(90)
	it.set_text(0, text)
	it.set_metadata(0, id)
	it.set_meta("page", p)
	it.set_icon(0, UI.icon(str(t.get("icon", "")) if not str(t.get("icon", "")).is_empty() else "file-text", 15, color))
	it.set_tooltip_text(0, "%s · %s%s" % [str(p["title"]), _label(str(t.get("label", key))), ("\n" + summary) if not summary.is_empty() else ""])
	if not str(p.get("campaign", "")).is_empty():
		it.set_suffix(0, "◦")
	var know := view_cid if not view_cid.is_empty() else cid
	if not know.is_empty():
		var state := Wiki.known(know, id)
		if state != "unknown":
			it.add_button(0, UI.icon(WikiPagePanel.STATE_ICONS[state], 12, AppTheme.ink(WikiPagePanel.STATE_COLORS[state])), 9, true, I18n.t(WikiPagePanel.STATE_LABELS[state]))
		elif view_cid.is_empty():
			it.set_custom_color(0, AppTheme.TEXT)


static func _is_group(meta: String) -> bool:
	return meta.begins_with(META_CAT) or meta.begins_with(META_FOLDER) or meta.begins_with(META_SMART)


func _first_page(it: TreeItem) -> String:
	if it == null:
		return ""
	var c := it.get_first_child()
	while c != null:
		var meta := str(c.get_metadata(0))
		if not meta.is_empty() and not _is_group(meta):
			return meta
		var deeper := _first_page(c) if not meta.begins_with(META_SMART) else ""
		if not deeper.is_empty():
			return deeper
		c = c.get_next()
	return ""


func _mark_current() -> void:
	if not _focus.is_empty() and _find(_tree.get_root(), _focus) != null:
		mark_folder(_focus, _focus_reveal)
	else:
		_select(page_id)


func _select(id: String) -> void:
	if view() != "tree":
		_browser.show_current(id)
	var found: Array = []
	_collect(_tree.get_root(), id, found)
	if found.any(func(t: TreeItem) -> bool: return t.is_selected(0)):
		return                               # clicked inside a multi-selection (or in a smart folder): it stays
	var it: TreeItem = _own_row(found)
	_quiet = true
	_tree.deselect_all()
	if it != null:
		var up := it.get_parent()
		while up != null:
			up.collapsed = false
			up = up.get_parent()
		it.select(0)
		_tree.scroll_to_item(it)
	_quiet = false


## The row of an id: an entry's own row before its copies in smart folders (null = none).
func _find(it: TreeItem, id: String) -> TreeItem:
	var found: Array = []
	_collect(it, id, found)
	return _own_row(found)


func _own_row(found: Array) -> TreeItem:
	for t: TreeItem in found:
		if not t.has_meta("smart"):
			return t
	return found[0] if not found.is_empty() else null


func _collect(it: TreeItem, id: String, out: Array) -> void:
	if it == null or id.is_empty():
		return
	if it != _tree.get_root() and str(it.get_metadata(0)) == id:
		out.append(it)
	var c := it.get_first_child()
	while c != null:
		_collect(c, id, out)
		c = c.get_next()


## A row was clicked: the entry opens right after the tree's signal (opening may build the rows again).
func _on_selected(it: TreeItem) -> void:
	if _quiet or it == null:
		return
	var meta := str(it.get_metadata(0))
	if not _is_group(meta) and not meta.is_empty():
		click_page(meta)


## An entry was clicked.
func click_page(meta: String) -> void:
	var was_folder := not _focus.is_empty()  # a folder's gallery was shown: the entry opens even if it is the current one
	_focus = ""
	_focus_reveal = false
	if meta != page_id or was_folder:
		page_id = meta
		_pending_open = meta
		if view() != "tree":
			_browser.show_current(meta)
		_open_later.call_deferred(meta)


## Open the clicked row (of several rows selected in one go, e.g. a range: the last).
func _open_later(id: String) -> void:
	if id == _pending_open:
		_pending_open = ""
		open_page.emit(id)


## Fold / unfold a folder row (a click on it; it opens no entry).
func toggle_folder(meta: String) -> void:
	var it := _find(_tree.get_root(), meta)
	if it != null:
		it.collapsed = not it.collapsed      # item_collapsed remembers it


## Right click: the menu of the row under the mouse (the selection stays; the tree does not select on it).
## Left click on a folder row: it folds / unfolds when the button is released on it (a drag starts from the press).
func _tree_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb == null:
		return
	if mb.button_index == MOUSE_BUTTON_LEFT:
		var at := _tree.get_item_at_position(mb.position)
		var meta := str(at.get_metadata(0)) if at != null else ""
		if mb.pressed:
			_press = at if meta.begins_with(META_FOLDER) or meta.begins_with(META_SMART) else null
			if _press != null:
				_tree.accept_event()
		elif _press != null:
			var was := _press
			_press = null
			if at == was:
				_tree.accept_event()
				toggle_folder(meta)
		return
	if mb.button_index != MOUSE_BUTTON_RIGHT:
		return
	_tree.accept_event()
	if not mb.pressed:
		return
	var it := _tree.get_item_at_position(mb.position)
	_context.call_deferred(str(it.get_metadata(0)) if it != null else "")


func _on_button(item: TreeItem, _col: int, id: int, _mb: int) -> void:
	var meta := str(item.get_metadata(0))
	if id == 1 and meta.begins_with(META_CAT):
		_new_in_category.call_deferred(meta.trim_prefix(META_CAT))

# ================================================================ new entries

## "+" of a category / "New entry here …" of a folder (rel): one switched-on template and none switched off: made
## right away; else a choice — the switched-on templates, then the switched-off ones ("<template> (off) – switch on and
## create": switched on, then made). A folder offers the templates that can lie in folders.
func _new_in_category(cat_id: String, rel: String = "", below: String = "") -> void:
	var direct := new_direct(cat_id, rel, below)
	if not direct.is_empty():
		_make_new(direct, rel, below)
		return
	var items := new_items(cat_id, rel, below)
	if not items.is_empty():
		UI.context_menu(self, items)


## [switched-on keys, switched-off keys] a new entry of the category (rel: of a folder there) can take.
## below: only those that can be put below an entry (no places).
func _new_keys(cat_id: String, rel: String, below: String = "") -> Array:
	var keys: Array = WikiFolders.folder_keys(wid, cat_id) if not rel.is_empty() or not below.is_empty() else WikiSmart.category_templates(wid, cat_id)
	return [keys.filter(func(k: String) -> bool: return WikiTpl.is_on(wid, k)), keys.filter(func(k: String) -> bool: return not WikiTpl.is_on(wid, k))]


## The template a new entry gets without a choice: the only one, switched on, and none switched off ("" = a choice).
func new_direct(cat_id: String, rel: String = "", below: String = "") -> String:
	var k := _new_keys(cat_id, rel, below)
	return str(k[0][0]) if (k[0] as Array).size() == 1 and (k[1] as Array).is_empty() else ""


## The choice of "+" / "New entry here …" as menu items [label, icon, callable] (null = separator): the switched-on
## templates, then the switched-off ones ("<template> (off) – switch on and create").
func new_items(cat_id: String, rel: String = "", below: String = "") -> Array:
	var k := _new_keys(cat_id, rel, below)
	var w := wid
	var items: Array = []
	for key: String in k[0]:
		var t := _tpl(key)
		items.append([_label(str(t.get("label", key))), str(t.get("icon", "file-text")), func() -> void: _make_new(key, rel, below)])
	if not (k[0] as Array).is_empty() and not (k[1] as Array).is_empty():
		items.append(null)
	for key: String in k[1]:
		var t := _tpl(key)
		items.append([I18n.t("%s (off) – switch on and create") % _label(str(t.get("label", key))), str(t.get("icon", "file-text")), func() -> void:
			WikiTpl.set_on(w, key, true)
			_make_new(key, rel, below)])
	return items


func _make_new(key: String, rel: String, below: String = "") -> void:
	if not below.is_empty():
		new_page_below.emit(key, below)
	elif rel.is_empty():
		new_page.emit(key)
	else:
		new_page_in.emit(key, rel)

# ================================================================ filter and sort

func _fill_chips() -> void:
	set_badge(_badge, filter_count())
	_filters.prefs = prefs
	var on := folded.has(OPEN_FILTERS)
	if on != _filters.is_open():
		_filter_btn.set_pressed_no_signal(on)
		_filters.set_open(on, false)
	if wid.is_empty():
		return
	_filters.fill(wid, visible_pages() if on else [], _filter(), not cid.is_empty(), view_cid.is_empty())


## The sort menu: sort, second line and (GM) "Save the current filter as a smart folder …" (off with a hint when the
## filter names no category or template).
func more_items() -> Array:
	var items: Array = [
		[("✓ " if str(prefs.get("sort", "az")) == "az" else "") + I18n.t("A–Z"), "arrow-down", func() -> void: _set_pref("sort", "az")],
		[("✓ " if str(prefs.get("sort", "")) == "recent" else "") + I18n.t("Last edited"), "clock", func() -> void: _set_pref("sort", "recent")],
		null,
		[("✓ " if bool(prefs.get("second_line", false)) else "") + I18n.t("Short description as a second line"), "list", func() -> void:
			_set_pref("second_line", not bool(prefs.get("second_line", false)))],
	]
	if view_cid.is_empty() and not wid.is_empty():
		items.append(null)
		items.append([I18n.t("Save the current filter as a smart folder …"), WikiSmart.DEFAULT_ICON, save_filter])
	return items


func _more_menu() -> void:
	var items := more_items()
	var m := UI.context_menu(self, items)
	if view_cid.is_empty() and not wid.is_empty() and filter_draft().is_empty():
		var i := m.item_count - 1
		m.set_item_disabled(i, true)
		m.set_item_tooltip(i, I18n.t("Choose one category or templates of one category in the filter first."))


## The smart folder the list's filter makes (WikiSmart.from_filter: chips + filter text; {} = no category to tell).
func filter_draft() -> Dictionary:
	return WikiSmart.from_filter(wid, prefs, _search.text) if not wid.is_empty() else {}


## "Save the current filter as a smart folder …": the rule dialog, filled in from the filter.
func save_filter() -> void:
	var draft := filter_draft()
	if draft.is_empty():
		App.toast(I18n.t("Choose one category or templates of one category in the filter first."), "warning")
		return
	if not str(prefs.get("age", "")).is_empty() or not WikiFilter.picked(prefs, "missing").is_empty():
		App.toast(I18n.t("A smart folder has no rules for “Last edited” and “Still to do”: these filters are left out."))
	WikiSmartEditor.open(self, wid, draft, _smart_saved, cid)


func _set_pref(key: String, value: Variant) -> void:
	prefs[key] = value
	folded_changed.emit()
	refresh.call_deferred()

# ================================================================ context menus

## The menu of a row (meta of the row; "" = the empty space below the rows).
func _context(meta: String) -> void:
	var items := menu_items(meta)
	if not items.is_empty():
		UI.context_menu(self, items)


## The items of a row's menu ([label, icon, callable] / null), for the menu and for tests.
func menu_items(meta: String) -> Array:
	var gm := view_cid.is_empty()
	var items: Array = []
	if meta.begins_with(META_SMART):
		var f := WikiSmart.get_folder(wid, meta.trim_prefix(META_SMART))
		if f.is_empty():
			return []
		var id := str(f["id"])
		if gm:
			items.append([I18n.t("Edit …"), "settings", func() -> void: _edit_smart(id)])
			items.append([I18n.t("Rename …"), "pencil", func() -> void:
				UI.prompt(self, I18n.t("Rename folder"), I18n.t("Name"), str(f["name"]), func(name: String) -> void: rename_smart(id, name))])
			items.append([I18n.t("Symbol and colour …"), "palette", func() -> void:
				WikiLook.pick(self, str(f["name"]), str(f["icon"]), str(f.get("color", "")), WikiSmart.DEFAULT_ICON, AppTheme.ACCENT, func(icon: String, color: String) -> void:
					WikiSmart.set_look(wid, id, icon, color)
					refresh_soon())])
			items.append([I18n.t("Duplicate"), "copy", func() -> void: duplicate_smart(id)])
			items.append([I18n.t("Delete"), "trash-2", func() -> void: delete_smart(id)])
			items.append(null)
		items.append_array(_output_items(meta))
	elif meta.begins_with(META_FOLDER):
		var parts := _folder_parts(meta)
		var cat := str(parts[0])
		var rel := str(parts[1])
		var e := _folder_entry(meta)
		if gm:
			var locked := bool(e.get("locked", false))
			items.append([I18n.t("New entry here …"), "plus", func() -> void: _new_in_category(cat, rel)])
			items.append([I18n.t("New subfolder …"), "folder-plus", func() -> void:
				UI.prompt(self, I18n.t("New folder"), I18n.t("Name"), "", func(name: String) -> void: make_folder(cat, rel, name))])
			if not locked:
				items.append([I18n.t("Rename …"), "pencil", func() -> void:
					UI.prompt(self, I18n.t("Rename folder"), I18n.t("Name"), rel.get_file(), func(name: String) -> void: rename_folder(cat, rel, name))])
			var look := WikiLook.of_folder(wid, cat, rel)
			items.append([I18n.t("Symbol and colour …"), "palette", func() -> void:
				WikiLook.pick(self, rel.get_file(), str(look["icon"]), str(look["color"]), "folder", AppTheme.MUTED, func(icon: String, color: String) -> void:
					WikiLook.set_folder(wid, cat, rel, icon, color)
					refresh_soon())])
			items.append([I18n.t("Show in Finder"), "folder-open", func() -> void:
				UI.reveal(WikiFolders.path_for_finder(wid, cat, rel, cid, scope()))])
			if not locked:
				items.append([I18n.t("Delete folder …"), "trash-2", func() -> void: _confirm_delete_folder(cat, rel)])
			items.append(null)
		items.append_array(_output_items(meta))
	elif meta.begins_with(META_CAT):
		var cat := meta.trim_prefix(META_CAT)
		if gm and cat != "stray":
			items.append([I18n.t("New entry …"), "plus", func() -> void: _new_in_category(cat)])
			if WikiFolders.allowed(wid, cat):
				items.append([I18n.t("New folder …"), "folder-plus", func() -> void:
					UI.prompt(self, I18n.t("New folder"), I18n.t("Name"), "", func(name: String) -> void: make_folder(cat, "", name))])
			items.append([I18n.t("New smart folder …"), WikiSmart.DEFAULT_ICON, func() -> void: WikiSmartEditor.open(self, wid, {"category": cat}, _smart_saved, cid)])
	elif not meta.is_empty():
		var ids := selected_ids()
		if not ids.has(meta):
			ids = [meta]
		items.append([I18n.t("Open"), "arrow-right", func() -> void: open_page.emit(meta)])
		var cat := _move_category(meta, ids)
		if gm and not cat.is_empty():
			items.append([I18n.t("Move to folder …"), "folder", func() -> void: _move_dialog(ids, cat)])
		if gm:
			items.append_array(_nest_items(meta, ids))
		items.append([I18n.t("Show in Finder"), "folder-open", func() -> void: UI.reveal(str(Notes.get_note(meta).get("path", "")))])
	return items


## Entries below entries: "New entry below …", "Indent below “<the row above>”", "Put below another entry …", "One step up".
func _nest_items(meta: String, ids: Array) -> Array:
	if not WikiNest.takes(wid, meta):
		return []
	var items: Array = [null]
	if WikiNest.depth(wid, meta) < WikiNest.MAX:
		items.append([I18n.t("New entry below …"), "plus", func() -> void: _new_in_category(WikiTpl.category_of(wid, Wiki.kind_of(_light_of(meta))), "", meta)])
	var above := _row_above(ids)
	if not above.is_empty() and WikiNest.can_put(wid, ids, above):
		items.append([I18n.t("Indent below “%s”") % str(_light_of(above)["title"]).left(40), "chevron-right", func() -> void: put_below(ids, above)])
	if not WikiNest.choices(wid, ids, visible_pages()).is_empty():
		items.append([I18n.t("Put below another entry …"), "list-tree", func() -> void: _below_dialog(ids)])
	if ids.any(func(id: Variant) -> bool: return WikiNest.is_put(wid, str(id))):
		items.append([I18n.t("One step up"), "chevron-left", func() -> void: lift(ids)])
	items.append(null)
	return items if items.size() > 2 else []


## The entry shown right above these on the same level ("" = none).
func _row_above(ids: Array) -> String:
	for id: Variant in ids:
		var it := _find(_tree.get_root(), str(id))
		if it == null or it.has_meta("smart") or ids.has(str(it.get_parent().get_metadata(0))):
			continue
		var up := it.get_prev()
		while up != null and ids.has(str(up.get_metadata(0))):
			up = up.get_prev()
		return str(up.get_metadata(0)) if up != null and up.has_meta("page") else ""
	return ""


func _below_dialog(ids: Array) -> void:
	var opt := UI.option(WikiNest.choices(wid, ids, visible_pages()), "")
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	UI.dialog(self, I18n.t("Put below another entry"), UI.vbox([UI.label(I18n.t("Entry##wiki below")), opt]), func() -> void:
		put_below(ids, str(UI.option_value(opt))), I18n.t("Indent"), 380)


## Put entries below another one (they move into its folder, what is below them comes along). -> how many
func put_below(ids: Array, parent_id: String) -> int:
	var n := WikiNest.put(wid, ids, parent_id)
	folded.erase(META_SUB + parent_id)
	refresh()
	return n


## One step up. -> how many
func lift(ids: Array) -> int:
	var n := WikiNest.lift(wid, ids)
	refresh()
	return n


## Gallery, print and (GM view) Markdown export of a folder row's entries. The GM's "What the players know" print takes
## the entries the players' own view of the folder has (a smart folder's rules evaluated on what they can read). The
## export copies the note files as they are (GM parts, secrets): never in the players' view.
func _output_items(meta: String) -> Array:
	var items: Array = [
		[I18n.t("Show as gallery"), "layout-grid", func() -> void: show_folder.emit(meta)],
		[I18n.t("Print …"), "file-text", func() -> void:
			var players_ids: Variant = _ids(folder_pages(meta, cid)) if view_cid.is_empty() and not cid.is_empty() else null
			WikiTools.print_entries(self, _ids(folder_pages(meta)), folder_title(meta), view_cid, cid, players_ids)],
	]
	if view_cid.is_empty():
		items.append([I18n.t("Export as Markdown …"), "upload", func() -> void: WikiTools.export_markdown(self, _ids(folder_pages(meta)))])
	return items


static func _ids(pages: Array) -> Array:
	return pages.map(func(p: Dictionary) -> String: return str(p["id"]))


func selected_ids() -> Array:
	if view() != "tree":
		return _browser.selected_ids()
	var out: Array = []
	var it := _tree.get_next_selected(null)
	while it != null:
		var meta := str(it.get_metadata(0))
		if not meta.is_empty() and not _is_group(meta) and not out.has(meta):
			out.append(meta)
		it = _tree.get_next_selected(it)
	return out

# ================================================================ normal folders

## The category whose folders "Move to folder …" offers for these entries: the clicked entry's, else the first entry's
## that can lie in a folder ("" = none can: places, other worlds).
func _move_category(meta: String, ids: Array) -> String:
	for id: Variant in [meta] + ids:
		var p := _light_of(str(id))
		if p.is_empty() or Wiki.world_id_of(p) != wid:
			continue
		var key := Wiki.kind_of(p)
		var cat := WikiTpl.category_of(wid, key)
		if WikiFolders.allowed(wid, cat) and not WikiFolders.is_place_key(wid, key):
			return cat
	return ""


func _move_dialog(ids: Array, cat_id: String) -> void:
	var cat_label := WikiSmart.category_label(wid, cat_id)
	var items: Array = [[I18n.t("%s (top)") % cat_label, ""]]
	for e: Dictionary in WikiFolders.tree(wid, cat_id, cid, scope()):
		items.append([" / ".join(str(e["rel"]).split("/")), str(e["rel"])])
	var first := _light_of(str(ids[0])) if not ids.is_empty() else {}
	var current := (WikiFolders.rel_of(first) if not first.is_empty() else "").to_lower()
	var pick := ""                           # the merged spelling of the entry's folder (its own may differ in case)
	for i: Array in items:
		if str(i[1]).to_lower() == current:
			pick = str(i[1])
			break
	var opt := UI.option(items, pick)
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	UI.dialog(self, I18n.t("Move to folder"), UI.vbox([UI.label(I18n.t("Folder")), opt]), func() -> void:
		move_to(ids, cat_id, str(UI.option_value(opt))), I18n.t("Move"), 360)


## Move entries into a folder of a category ("" = its top; only entries of that category that can lie in folders).
## They are not below another entry any more; what is below them comes along. -> how many moved.
func move_to(ids: Array, cat_id: String, rel: String) -> int:
	var freed := WikiNest.release(wid, ids)
	var n := maxi(WikiFolders.move_pages(wid, WikiNest.with_children(wid, ids), rel, cat_id), freed)
	if not rel.is_empty():
		folded.erase(META_FOLDER + cat_id + "|" + rel)
	refresh()
	return n


## A new folder below parent_rel ("" = the top of the category) in the world, or in the campaign when the list shows
## only it. The reason is shown when the name cannot be used. -> made?
func make_folder(cat_id: String, parent_rel: String, name: String) -> bool:
	var problem := WikiFolders.check_name(wid, cat_id, parent_rel, name, cid, "", scope())
	if not problem.is_empty():
		App.toast(problem, "warning")
		return false
	var rel := parent_rel.path_join(WikiFolders.clean_name(name)) if not parent_rel.is_empty() else WikiFolders.clean_name(name)
	if not WikiFolders.create(wid, cat_id, rel, cid, scope() == "campaign"):
		App.toast(I18n.t("The folder could not be made."), "warning")
		return false
	folded.erase(META_CAT + cat_id)
	if not parent_rel.is_empty():
		folded.erase(META_FOLDER + cat_id + "|" + parent_rel)
	refresh()
	return true


## Rename a folder everywhere it exists (its entries and sub-folders come along). -> renamed?
func rename_folder(cat_id: String, rel: String, name: String) -> bool:
	var parent := rel.get_base_dir() if rel.contains("/") else ""
	if WikiFolders.clean_name(name) == rel.get_file() and WikiFolders.named_everywhere(_folder_entry(META_FOLDER + cat_id + "|" + rel), rel.get_file()):
		return false                         # nothing to do (a copy spelled otherwise is unified by the same name)
	var problem := WikiFolders.check_name(wid, cat_id, parent, name, cid, rel, scope())
	if not problem.is_empty():
		App.toast(problem, "warning")
		return false
	if not WikiFolders.rename(wid, cat_id, rel, name, cid, scope()):
		App.toast(I18n.t("The folder could not be renamed."), "warning")
		return false
	var old := META_FOLDER + cat_id + "|" + rel
	if folded.has(old):
		folded.erase(old)
		var new_rel := parent.path_join(WikiFolders.clean_name(name)) if not parent.is_empty() else WikiFolders.clean_name(name)
		folded[META_FOLDER + cat_id + "|" + new_rel] = true
	refresh()
	return true


func _confirm_delete_folder(cat_id: String, rel: String) -> void:
	var e := _folder_entry(META_FOLDER + cat_id + "|" + rel)
	if e.is_empty():
		return
	var subs := WikiFolders.tree(wid, cat_id, cid, scope()).any(func(x: Dictionary) -> bool: return str(x["parent"]).to_lower() == rel.to_lower())
	var text := I18n.t("Delete the empty folder “%s”?") % str(e["name"]) if int(e["total"]) == 0 and not subs \
		else I18n.t("Delete the folder “%s”? What it holds (%d entries) moves one level up; no entry is deleted.") % [str(e["name"]), int(e["total"])]
	UI.confirm(self, I18n.t("Delete folder"), text, func() -> void: delete_folder(cat_id, rel), I18n.t("Delete"))


## Remove a folder: its entries and sub-folders move one level up. -> how many entries moved (-1 = unknown / locked).
func delete_folder(cat_id: String, rel: String) -> int:
	var n := WikiFolders.delete(wid, cat_id, rel, cid, scope())
	folded.erase(META_FOLDER + cat_id + "|" + rel)
	refresh()
	return n

# ================================================================ smart folders

func _edit_smart(id: String) -> void:
	var f := WikiSmart.get_folder(wid, id)
	if not f.is_empty():
		WikiSmartEditor.open(self, wid, f, func(_s: Dictionary) -> void: refresh_soon(), cid)


## A smart folder was saved in the rule dialog: it shows unfolded.
func _smart_saved(f: Dictionary) -> void:
	if f.is_empty():
		return
	folded[OPEN_KEY + META_SMART + str(f["id"])] = true
	folded.erase(META_CAT + str(f.get("category", "")))
	folded_changed.emit()
	refresh_soon()


func rename_smart(id: String, name: String) -> bool:
	var ok := WikiSmart.rename(wid, id, name)
	refresh_soon()
	return ok


func duplicate_smart(id: String) -> Dictionary:
	var copy := WikiSmart.duplicate_folder(wid, id)
	refresh_soon()
	return copy


## Delete a smart folder (no entry is touched); the bar above the rows offers to undo it for a while.
func delete_smart(id: String) -> Dictionary:
	var w := wid
	var gone := WikiSmart.delete_folder(w, id)
	if gone.is_empty():
		return gone
	_offer_undo(I18n.t("Smart folder “%s” deleted.") % str(gone["name"]), func() -> void:
		WikiSmart.save_folder(w, gone)
		refresh_soon())
	refresh_soon()
	return gone


func _offer_undo(text: String, undo: Callable) -> void:
	UI.clear(_undo_bar)
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var b := UI.button(I18n.t("Undo"), "rotate-ccw", func() -> void:
		_hide_undo()
		undo.call(), "Flat")
	b.name = "UndoButton"
	_undo_bar.add_child(l)
	_undo_bar.add_child(b)
	_undo_bar.visible = true
	if _undo_timer.is_inside_tree():
		_undo_timer.start()


func _hide_undo() -> void:
	if _undo_bar != null:
		UI.clear(_undo_bar)
		_undo_bar.visible = false

# ================================================================ drag and drop

func _drag_data(at: Vector2) -> Variant:
	_press = null
	var it := _tree.get_item_at_position(at)
	return _drag_of(it) if it != null else null


## The drag data of a row (null = it stays), with its preview.
func _drag_of(it: TreeItem) -> Variant:
	var meta := str(it.get_metadata(0))
	if meta.begins_with(META_FOLDER):
		if not view_cid.is_empty() or bool(it.get_meta("locked", false)):
			return null
		var parts := _folder_parts(meta)
		set_drag_preview(UI.panel(UI.margin(UI.label(str(parts[1]).get_file()), 6), "Card"))
		return {"type": DRAG_FOLDER, "world_id": wid, "cat": parts[0], "rel": parts[1], "locked": false}
	if meta.is_empty() or _is_group(meta):
		return null
	return _drag_pages(meta, str(it.get_text(0)).get_slice("\n", 0))


## The drag data of an entry and the ones selected with it.
func _drag_pages(meta: String, text: String) -> Variant:
	var ids := selected_ids()
	if not ids.has(meta):
		ids = [meta]
	var preview := UI.label(text + (" +%d" % (ids.size() - 1) if ids.size() > 1 else ""))
	set_drag_preview(UI.panel(UI.margin(preview, 6), "Card"))
	var d := WikiDrop.page_data(ids)
	d["world_id"] = wid
	return d


func _can_drop(at: Vector2, data: Variant) -> bool:
	_tree.drop_mode_flags = Tree.DROP_MODE_ON_ITEM       # (the tree forgets it after every drag) marks the row
	var it := _tree.get_item_at_position(at)
	return it != null and can_drop_on(str(it.get_metadata(0)), data)


func _drop(at: Vector2, data: Variant) -> void:
	var it := _tree.get_item_at_position(at)
	if it != null:
		drop_on(str(it.get_metadata(0)), data)


## [category id, rel] a row takes drops for ([] = none): a folder row, or the row of a category with folders (its top).
func _drop_target(meta: String) -> Array:
	if meta.begins_with(META_FOLDER):
		return _folder_parts(meta)
	if meta.begins_with(META_CAT):
		var cat := meta.trim_prefix(META_CAT)
		if WikiFolders.allowed(wid, cat):
			return [cat, ""]
	return []


## Can data be dropped on the row meta? Entries (dmc_wiki and the like: wiki_ids) onto a folder or the category row of
## THEIR category (all of them; places never); a folder onto another folder or the top of its own category (not into
## itself, not where it is); entries onto an entry of their category: below it (WikiNest). GM view only.
func can_drop_on(meta: String, data: Variant) -> bool:
	if not view_cid.is_empty() or not (data is Dictionary):
		return false
	var d: Dictionary = data
	if not meta.is_empty() and not _is_group(meta):      # an entry takes entries below it (a search shows no levels)
		return d.has("wiki_ids") and str(d.get("world_id", wid)) == wid and _search.text.strip_edges().is_empty() \
			and WikiNest.can_put(wid, d["wiki_ids"], meta)
	var t := _drop_target(meta)
	if t.is_empty():
		return false
	var cat := str(t[0])
	var rel := str(t[1]).to_lower()
	if str(d.get("type", "")) == DRAG_FOLDER:
		var from := str(d.get("rel", "")).to_lower()
		var parent := from.get_base_dir() if from.contains("/") else ""
		return str(d.get("world_id", "")) == wid and str(d.get("cat", "")) == cat and not bool(d.get("locked", false)) \
			and not from.is_empty() and rel != parent and rel != from and not rel.begins_with(from + "/")
	if not d.has("wiki_ids") or str(d.get("world_id", wid)) != wid:
		return false
	var ids: Array = d["wiki_ids"]
	if ids.is_empty():
		return false
	for id: Variant in ids:
		var p := _light_of(str(id))
		if p.is_empty():
			return false
		var key := Wiki.kind_of(p)
		if WikiTpl.category_of(wid, key) != cat or WikiFolders.is_place_key(wid, key):
			return false
	return true


## Drop data on the row meta (see can_drop_on). -> how many entries / folders moved.
func drop_on(meta: String, data: Variant) -> int:
	if not can_drop_on(meta, data):
		return 0
	var d: Dictionary = data
	if not _is_group(meta):
		return put_below(d["wiki_ids"], meta)
	var t := _drop_target(meta)
	if str(d.get("type", "")) == DRAG_FOLDER:
		var moved := WikiFolders.move_folder(wid, str(t[0]), str(d["rel"]), str(t[1]), cid, scope())
		if moved.is_empty():
			App.toast(I18n.t("The folder could not be moved: a folder of that name is there already."), "warning")
			return 0
		if not str(t[1]).is_empty():
			folded.erase(META_FOLDER + str(t[0]) + "|" + str(t[1]))
		refresh()
		return 1
	return move_to(d["wiki_ids"], str(t[0]), str(t[1]))
