class_name GenListsPanel
extends HSplitContainer
## Tab "Lists" of the Generators view: what the generators draw from. Left all lists with a switch each (for the selection
## that is in use), by generator; right the entries of the chosen one: on or off, how often, group, conditions, new ones.
## The lists of names stand together; their switch is that of the culture.
## The supplied lists are only covered by the changes, never overwritten; "Reset" takes the changes away.

signal open_generator(tab: String)

const ROW := 34.0
const LINE := 32.0
const COL_GROUP := 150.0
const COL_PRICE := 84.0
const COL_OFTEN := 92.0
const ANY := "*"

var current := ""                            # id of the list shown on the right
var _kind := ""                              # only the lists of this generator
var _query := ""
var _find := ""
var _left: DrawnList
var _filter: OptionButton
var _search: LineEdit
var _none: Label
var _head: VBoxContainer
var _table: DrawnList
var _cols: DrawnHead
var _find_box: LineEdit
var _group := ANY                            # only the entries of this group
var _group_box: OptionButton
var _add_row: HBoxContainer
var _new_text: LineEdit
var _new_group: Control
var _shape := ""                             # what the line for a new entry was built for
var _picked := ""                            # key of the chosen entry
var _queued := false


## Names of the columns over the entries.
class DrawnHead extends Control:
	var panel: GenListsPanel

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size.y = UI.s(22)
		resized.connect(queue_redraw)

	func _draw() -> void:
		var font := get_theme_font("font", "Small")
		var px := get_theme_font_size("font_size", "Small")
		for c: Array in panel._columns(size.x):
			draw_string(font, Vector2(float(c[1]), size.y * 0.72), str(c[3]), HORIZONTAL_ALIGNMENT_LEFT, float(c[2]), px, AppTheme.MUTED)


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	split_offset = UI.s(380)
	_search = UI.search_box(I18n.t("Search the lists …"), func(t: String) -> void:
		_query = t.to_lower().strip_edges()
		_fill_left())
	_search.name = "ListSearch"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var add := UI.primary(I18n.t("New list"), "plus", ask_new)
	add.name = "NewList"
	_filter = UI.option([], "", func(v: Variant) -> void:
		_kind = str(v)
		_fill_left())
	_filter.name = "ListFilter"
	_filter.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_filter.fit_to_longest_item = false
	_filter.clip_text = true
	_filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_left = DrawnList.new()
	_left.name = "ListList"
	_left.paint = _paint_list
	_left.part = func(r: Rect2, l: Dictionary, at: Vector2) -> String:
		return "switch" if l["mode"] != "free" and at.x < r.position.x + UI.s(46) else ""
	_left.tip = _list_tip
	_left.clicked.connect(func(l: Dictionary, part: String, twice: bool) -> void:
		if part == "switch":
			GenLists.switch(str(l["id"]), not GenLists.is_on(str(l["id"])))
		elif not twice:
			show_list(str(l["id"])))
	_left.asked.connect(_list_menu)
	_left.key.connect(func(e: InputEventKey) -> void: _step_list(e))
	_none = UI.muted(I18n.t("Nothing found"))
	_none.visible = false
	var left := UI.panel(UI.vbox([UI.hbox([_search, add], 6), _filter, _none, _left], 8), "Card")
	left.custom_minimum_size.x = UI.s(300)
	add_child(left)
	_head = UI.vbox([], 6)
	_find_box = UI.search_box(I18n.t("Search the entries …"), func(t: String) -> void:
		_find = t.to_lower().strip_edges()
		_fill_table())
	_find_box.name = "EntrySearch"
	_find_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_group_box = UI.option([], "", func(v: Variant) -> void:
		_group = str(v)
		_fill_table()
		_follow_group())
	_group_box.name = "EntryGroup"
	_group_box.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_cols = DrawnHead.new()
	_cols.panel = self
	_table = DrawnList.new()
	_table.name = "EntryList"
	_table.paint = _paint_entry
	_table.part = _entry_part
	_table.tip = _entry_tip
	_table.clicked.connect(_on_entry)
	_table.asked.connect(_entry_menu)
	_table.key.connect(_on_entry_key)
	_add_row = UI.hbox([], 6)
	var right := UI.panel(UI.vbox([_head, UI.hbox([_find_box, _group_box], 6), UI.vbox([_cols, _table], 2), _add_row], 10), "Card")
	((right.get_child(0) as Control).get_child(2) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.custom_minimum_size.x = UI.s(420)
	add_child(right)
	GenLists.hub().changed.connect(_later)
	GenKit.hub().changed.connect(_later)
	WorldContext.bus().changed.connect(_later)
	visibility_changed.connect(_later)


func _ready() -> void:
	refresh()


func _later() -> void:
	if _queued or not is_visible_in_tree():
		return
	_queued = true
	(func() -> void:
		_queued = false
		refresh()).call_deferred()


## Only the lists of a generator, and a certain one.
func show_for(kind: String, list: String = "") -> void:
	_kind = kind
	_query = ""
	_search.text = ""
	if not list.is_empty() and GenLists.exists(list):
		current = str(GenLists.get_list(list)["id"])
	elif not kind.is_empty():
		var of := _groups()
		current = str(of[0][1][0]["id"]) if not of.is_empty() else ""
	refresh()
	_left.reveal(func(l: Dictionary) -> bool: return l["id"] == current)


func refresh() -> void:
	var items: Array = [[I18n.t("All generators"), ""]]
	for g: Array in GenLists.GENS:
		items.append([I18n.t(str(g[1])), g[0]])
	for d: Dictionary in GenKit.all():
		items.append([GenEngine.loc(d["name"]), "own:" + str(d["id"])])
	if not items.any(func(i: Array) -> bool: return i[1] == _kind):
		_kind = ""
	UI.option_set_items(_filter, items, _kind)
	if GenLists.get_list(current).is_empty():
		current = "npc.occupations"
	_fill_left()
	_fill_right()


func show_list(id: String) -> void:
	if id != current:
		current = id
		_picked = ""
		_find = ""
		_group = ANY
		_find_box.text = ""
		_table.scroll_vertical = 0
	_left.redraw()
	_fill_right()

# ================================================================ left: the lists

## [[title, [lists]], …]: every list once, with the generator that uses it first; with a filter all lists of that generator,
## the names apart from the others.
func _groups() -> Array:
	var fits := func(l: Dictionary) -> bool: return _query.is_empty() or str(l["name"]).to_lower().contains(_query) or GenLists.rows(str(l["id"])).any(func(r: Dictionary) -> bool: return str(r["text"]).to_lower().contains(_query))
	if not _kind.is_empty():
		var of := GenLists.lists_for(_kind).filter(fits)
		var names := of.filter(func(l: Dictionary) -> bool: return l["shape"] in ["name", "culture"]) if _kind != "names" else []
		return [[_filter_name(_kind), of.filter(func(l: Dictionary) -> bool: return not names.has(l))], [I18n.t("Names"), names]].filter(func(g: Array) -> bool: return not (g[1] as Array).is_empty())
	var out: Array = []
	var by := {}
	for l: Dictionary in GenLists.all():
		if fits.call(l):
			var key := str(l["users"][0]) if not (l["users"] as Array).is_empty() else ""
			(by.get_or_add(key, []) as Array).append(l)
	for g: Array in GenLists.GENS:
		if by.has(g[0]):
			out.append([I18n.t(str(g[1])), by[g[0]]])
	for key: String in by:
		if key.begins_with("own:"):
			out.append([GenKit.name_of(key.substr(4)), by[key]])
	if by.has(""):
		out.append([I18n.t("Only to refer to"), by[""]])
	return out


func _filter_name(kind: String) -> String:
	return GenKit.name_of(kind.substr(4)) if kind.begins_with("own:") else GenListDialog.gen_name(kind)


func _fill_left() -> void:
	var out: Array = []
	for g: Array in _groups():
		out.append([28.0, {"head": str(g[0])}])
		for l: Dictionary in g[1]:
			out.append([ROW, l])
	_left.set_rows(out)
	_none.visible = out.is_empty()


func _paint_list(r: Rect2, l: Dictionary, hot: bool, _part: String) -> void:
	if l.has("head"):
		_left.put(str(l["head"]).to_upper(), Vector2(UI.s(2), r.position.y + r.size.y * 0.6), r.size.x - UI.s(4), AppTheme.MUTED, "Small")
		return
	var id := str(l["id"])
	_left.put_box(r, id == current, hot)
	var mid := r.get_center().y
	var on: bool = l["mode"] == "free" or GenLists.is_on(id)
	if l["mode"] != "free":
		_left.put_switch(Vector2(r.position.x + UI.s(24), mid), on)
	else:
		_left.put_icon("list", Vector2(r.position.x + UI.s(24), mid), 15, AppTheme.FAINT)
	var n := GenLists.size_of(id)
	var many := str(n["all"]) if l["from"] != "own" else str(n["own"])
	if l["from"] != "own" and int(n["own"]) > 0:
		many += " + %d" % n["own"]
	var right := r.end.x - UI.s(10)
	right -= _left.put(many, Vector2(right, mid), UI.s(80), AppTheme.MUTED, "Small", true) + UI.s(10)
	var x := r.position.x + UI.s(50)
	var badge := I18n.t("own##list") if l["from"] == "own" else I18n.t("changed##list") if GenLists.is_changed(id) else ""
	if l["from"] == "pack":
		badge = I18n.t("package##list") if badge.is_empty() else badge
	var bw := (get_theme_font("font", "Small").get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1, get_theme_font_size("font_size", "Small")).x + UI.s(20)) if not badge.is_empty() else 0.0
	var shown := str(l["name"]) if str(l["culture"]).is_empty() else GenEngine.loc(GenNames.culture(str(l["culture"]))["label"])         # they stand under "Names"
	x += _left.put(shown, Vector2(x, mid), right - x - bw, AppTheme.TEXT if on else AppTheme.FAINT) + UI.s(8)
	if not badge.is_empty():
		_left.put_badge(badge, x, mid, AppTheme.ACCENT if l["from"] != "pack" or GenLists.is_changed(id) else AppTheme.MUTED)


func _list_tip(l: Dictionary, part: String) -> String:
	if part == "switch":
		return I18n.t("On or off in the selection “%s”") % GenLists.set_name_of(GenLists.active())
	return I18n.t("From the package “%s”") % l["pack"] if l["from"] == "pack" else ""


func _step_list(e: InputEventKey) -> void:
	if not e.keycode in [KEY_UP, KEY_DOWN]:
		return
	var rows := _left.rows()
	for i in rows.size():
		if rows[i]["id"] == current:
			show_list(str(rows[clampi(i + (1 if e.keycode == KEY_DOWN else -1), 0, rows.size() - 1)]["id"]))
			_left.reveal(func(l: Dictionary) -> bool: return l["id"] == current)
			break
	_left.sheet.accept_event()


func ask_new() -> void:
	var l := GenLists.get_list(current)
	var start := {"mode": "add", "target": l["id"] if l.get("from", "") == "base" and not bool(l["fixed"]) else ""}
	if _kind == "names":
		start = {"mode": "culture"}
	elif _kind.begins_with("own:"):
		start = {"mode": "row", "row": {"gen": _kind}}
	GenListDialog.open(self, "", start, func(id: String) -> void: show_list.call_deferred(id))


func _list_menu(l: Dictionary) -> void:
	var id := str(l["id"])
	show_list(id)
	var items: Array = []
	if l["from"] == "own":
		items.append([I18n.t("Settings of the list …"), "settings", _ask_settings])
	if not bool(l["fixed"]):
		items.append([I18n.t("Duplicate"), "copy", _duplicate])
		items.append([I18n.t("Paste …"), "clipboard-paste", func() -> void: GenPaste.open(self, id)])
		items.append([I18n.t("Copy as text"), "clipboard", _copy_text])
	if GenLists.is_changed(id):
		items.append([I18n.t("Reset"), "refresh-cw", _reset])
	if l["from"] == "own":
		items.append(null)
		items.append([I18n.t("Delete list"), "trash-2", _delete])
	if not items.is_empty():
		UI.context_menu(self, items)

# ================================================================ right: the chosen list

func _fill_right() -> void:
	UI.clear(_head)
	var l := GenLists.get_list(current)
	if l.is_empty():
		return
	var own: bool = l["from"] == "own"
	var title := UI.label(str(l["name"]), "H2")
	title.name = "ListTitle"
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tools := UI.hbox([], 4)
	if not bool(l["fixed"]):
		tools.add_child(UI.button(I18n.t("Duplicate"), "copy", _duplicate, "Flat", I18n.t("An own list with the same entries")))
		tools.add_child(UI.button(I18n.t("Paste …"), "clipboard-paste", func() -> void: GenPaste.open(self, current), "Flat", I18n.t("Entries from Excel, Numbers, a CSV file or a text")))
	if own:
		tools.add_child(UI.icon_button("settings", I18n.t("Settings of the list …"), _ask_settings))
		tools.add_child(UI.icon_button("trash-2", I18n.t("Delete list"), _delete))
	else:
		var back := UI.button(I18n.t("Reset"), "refresh-cw", _reset, "Flat", I18n.t("Takes away your changes and your own entries"))
		back.disabled = not GenLists.is_changed(current)
		tools.add_child(back)
	_head.add_child(UI.hbox([title, tools], 6))
	var info := PackedStringArray([_purpose(l)])
	if not own:
		info.append(I18n.t("Your own entries and changes stay when the app is updated.") if l["from"] == "base" else I18n.t("From the package “%s”. Your own entries and changes stay when it is updated.") % l["pack"])
	_head.add_child(UI.muted(" ".join(info), true))
	var hint := GenEntryDialog.hint_of(l)
	if not hint.is_empty():
		var line := UI.hbox([UI.icon_rect("lightbulb", 15, AppTheme.ACCENT), UI.muted(hint, true)], 6)
		(line.get_child(1) as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		(line.get_child(0) as Control).size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_head.add_child(line)
	if str(l["shape"]) == "name":
		var learn := UI.check(I18n.t("Also make up new names of the same kind"), bool(l["learn"]), func(on: bool) -> void: GenLists.set_learn(current, on))
		learn.name = "Learn"
		learn.tooltip_text = I18n.t("About four in ten names are then put together from syllables of this culture. They do not stand in the list.") if not str(l["culture"]).is_empty() else \
			I18n.t("More than half of the names are then made after the pattern of these. They do not stand in the list.")
		_head.add_child(learn)
	var many := GenLists.rows(current).size() > 12
	_find_box.visible = many
	var groups := _groups_of(l) if many else []
	if not groups.any(func(g: Array) -> bool: return g[1] == _group):
		_group = ANY
	_group_box.visible = not groups.is_empty()
	UI.option_set_items(_group_box, groups, _group)
	_fill_table()
	_build_add(l)


## [[label, group], …] to choose from: the groups that have entries ([] = the list has none).
func _groups_of(l: Dictionary) -> Array:
	var there := {}
	for r: Dictionary in GenLists.rows(str(l["id"])):
		if not str(r["group"]).is_empty() or str(l["shape"]) == "name":
			there[r["group"]] = true
	if there.size() < 2:
		return []
	var out: Array = [[I18n.t("All groups"), ANY]]
	for g: Array in GenLists.group_items(l):
		if there.erase(g[0]):
			out.append([str(g[1]), g[0]])
	for g: String in there:
		out.append([g, g])
	return out


## A new entry belongs to the group that is shown.
func _follow_group() -> void:
	if _group == ANY or not (_new_group is OptionButton):
		return
	(_new_group as OptionButton).select(maxi(0, ((_new_group as OptionButton).get_meta("values") as Array).find(_group)))


func _purpose(l: Dictionary) -> String:
	var users := GenListDialog.users_text(l)
	match str(l["mode"]):
		"add":
			return I18n.t("Adds to “%s”. Used by: %s.") % [GenLists.get_list(str(l["target"]))["name"], users]
		"replace":
			return I18n.t("Takes the place of “%s”. Used by: %s.") % [GenLists.get_list(str(l["target"]))["name"], users]
		"row":
			return I18n.t("Its own row “%s” in the result of: %s.") % [GenEngine.loc(l["row"].get("label", l["name"])), users]
		"culture":
			return I18n.t("A name culture. It can be chosen wherever names are made.")
		"free":
			return I18n.t("Named in patterns and roll tables with [[list:%s]].") % l["name"] + ("" if users.is_empty() else " " + I18n.t("Used by: %s.") % users)
	return (I18n.t("The names of this culture. The switch on the left is that of the culture.") + " " if l["shape"] == "name" else "") + I18n.t("Used by: %s.") % users


## [key, left end, width, title] of the columns.
func _columns(w: float) -> Array:
	var l := GenLists.get_list(current)
	var out: Array = [["on", UI.s(8.0), UI.s(40.0), I18n.t("on##column")]]
	var x := w - UI.s(COL_OFTEN + 10)
	out.append(["often", x, UI.s(COL_OFTEN), I18n.t("How often")])
	if str(l.get("shape", "")) == "item":
		x -= UI.s(COL_PRICE)
		out.append(["price", x, UI.s(COL_PRICE - 8), I18n.t("Price")])
	if not l.is_empty() and GenLists.rows(current).any(func(r: Dictionary) -> bool: return not str(r["group"]).is_empty()) or str(l.get("shape", "")) == "name":
		var gw := minf(UI.s(COL_GROUP), w * 0.26)
		x -= gw
		out.append(["group", x, gw - UI.s(8), I18n.t("Group##gen")])
	out.append(["text", UI.s(54.0), x - UI.s(62.0), I18n.t("Entry")])
	return out


func _fill_table() -> void:
	var l := GenLists.get_list(current)
	var out: Array = []
	for r: Dictionary in GenLists.rows(current):
		if _group != ANY and str(r["group"]) != _group:
			continue
		if _find.is_empty() or str(r["text"]).to_lower().contains(_find) or _group_of(l, r).to_lower().contains(_find):
			out.append([LINE, r])
	_table.set_rows(out)
	_cols.queue_redraw()


func _group_of(l: Dictionary, r: Dictionary) -> String:
	if str(r["group"]).is_empty() and str(l["shape"]) != "name":
		return ""
	return GenEntryDialog.group_text(GenLists.group_items(l), str(r["group"]))


func _paint_entry(r: Rect2, e: Dictionary, hot: bool, part: String) -> void:
	var l := GenLists.get_list(current)
	_table.put_box(r, e["key"] == _picked, hot)
	var mid := r.get_center().y
	var c := AppTheme.FAINT if e["off"] else AppTheme.TEXT
	for col: Array in _columns(r.size.x):
		var x := float(col[1])
		var w := float(col[2])
		match str(col[0]):
			"on":
				_table.put_switch(Vector2(UI.s(24), mid), not bool(e["off"]))
			"often":
				for i in 3:
					var at := Vector2(x + UI.s(8 + i * 16), mid)
					var full := i < int(e["f"])
					if full:
						_table.sheet.draw_circle(at, UI.s(4.5), Color(AppTheme.ACCENT, 0.4 if e["off"] else 1.0), true, -1, true)
					else:
						_table.sheet.draw_circle(at, UI.s(4), AppTheme.FAINT, false, maxf(1.0, UI.s(1.2)), true)
			"price":
				_table.put(GenEngine.price(int(e["cp"])), Vector2(x, mid), w, AppTheme.MUTED)
			"group":
				_table.put(_group_of(l, e), Vector2(x, mid), w, AppTheme.MUTED)
			"text":
				var right := x + w
				if hot:
					for t: Array in _entry_tools(l, e):
						var tr2 := _tool_rect(r, right, int(t[2]))
						_table.put_icon(str(t[1]), tr2.get_center(), 15, AppTheme.TEXT if part == t[0] else AppTheme.MUTED)
					right -= UI.s(24) * _entry_tools(l, e).size() + UI.s(4)
				if not (e["if"] as Dictionary).is_empty():
					_table.put_icon("filter", Vector2(right - UI.s(10), mid), 13, AppTheme.ACCENT)
					right -= UI.s(22)
				var badge := I18n.t("own##entry") if e["own"] and l["from"] != "own" else I18n.t("changed##entry") if e["changed"] and (GenLists.doc()["changes"].get(l["id"], {}).get(e["key"], {}) as Dictionary).has("text") else ""
				var bw := UI.s(72) if not badge.is_empty() else 0
				x += _table.put(str(e["text"]).replace("\n", " "), Vector2(x, mid), right - x - bw, c) + UI.s(8)
				if not badge.is_empty():
					_table.put_badge(badge, x, mid, AppTheme.ACCENT)


## [part, icon, place from the right]
func _entry_tools(l: Dictionary, e: Dictionary) -> Array:
	if e["own"]:
		return [["bin", "trash-2", 0], ["edit", "pencil", 1]]
	return [["back", "refresh-cw", 0], ["edit", "pencil", 1]] if e["changed"] and not bool(l["fixed"]) else [["edit", "pencil", 0]] if not bool(l["fixed"]) else []


func _tool_rect(r: Rect2, right: float, place: int) -> Rect2:
	var w := float(UI.s(24))
	return Rect2(right - w * (place + 1), r.position.y, w, r.size.y)


func _entry_part(r: Rect2, e: Dictionary, at: Vector2) -> String:
	for col: Array in _columns(r.size.x):
		var x := float(col[1])
		if at.x < x or at.x > x + float(col[2]):
			continue
		match str(col[0]):
			"on":
				return "switch"
			"often":
				var i := floori((at.x - x) / UI.s(16))
				return "f%d" % (i + 1) if i < 3 else ""
			"text":
				for t: Array in _entry_tools(GenLists.get_list(current), e):
					if _tool_rect(r, x + float(col[2]), int(t[2])).has_point(at):
						return str(t[0])
	return ""


func _entry_tip(e: Dictionary, part: String) -> String:
	match part:
		"switch":
			return I18n.t("Off: does not come up any more")
		"f1":
			return I18n.t("Rare##often")
		"f2":
			return I18n.t("Normal##often")
		"f3":
			return I18n.t("Often##often")
		"edit":
			return I18n.t("Change this entry")
		"bin":
			return I18n.t("Delete")
		"back":
			return I18n.t("As it was supplied")
	var when := GenEntryDialog.when_text(e["if"])
	return str(e["text"]) + ("\n" + I18n.t("Only when: %s") % when if not when.is_empty() else "")


func _on_entry(e: Dictionary, part: String, twice: bool) -> void:
	var key := str(e["key"])
	_picked = key
	match part:
		"switch":
			GenLists.set_entry(current, key, {"off": not bool(e["off"])})
		"f1", "f2", "f3":
			GenLists.set_entry(current, key, {"f": int(part.right(1))})
		"edit":
			GenEntryDialog.open(self, current, key)
		"bin":
			_remove(e)
		"back":
			GenLists.reset_entry(current, key)
		_:
			if twice and not bool(GenLists.get_list(current)["fixed"]):
				GenEntryDialog.open(self, current, key)
	_table.redraw()


func _on_entry_key(k: InputEventKey) -> void:
	var rows := _table.rows()
	var at := -1
	for i in rows.size():
		if rows[i]["key"] == _picked:
			at = i
	match k.keycode:
		KEY_UP, KEY_DOWN:
			if not rows.is_empty():
				_picked = str(rows[clampi(at + (1 if k.keycode == KEY_DOWN else -1), 0, rows.size() - 1)]["key"])
				_table.reveal(func(e: Dictionary) -> bool: return e["key"] == _picked)
				_table.redraw()
		KEY_ENTER, KEY_KP_ENTER:
			if at >= 0 and not bool(GenLists.get_list(current)["fixed"]):
				GenEntryDialog.open(self, current, _picked)
		KEY_SPACE:
			if at >= 0:
				GenLists.set_entry(current, _picked, {"off": not bool(rows[at]["off"])})
		KEY_DELETE, KEY_BACKSPACE:
			if at >= 0 and rows[at]["own"]:
				_remove(rows[at])
		_:
			return
	_table.sheet.accept_event()


func _remove(e: Dictionary) -> void:
	var back := GenLists.snapshot()
	GenLists.remove_entry(current, str(e["key"]))
	App.offer(I18n.t("“%s” deleted.") % str(e["text"]).left(60), I18n.t("Undo"), GenLists.put_back.bind(back))


func _entry_menu(e: Dictionary) -> void:
	var key := str(e["key"])
	_picked = key
	_table.redraw()
	var often: Array = []
	for f: Array in [[GenLists.RARE, "Rare##often"], [GenLists.NORMAL, "Normal##often"], [GenLists.OFTEN, "Often##often"]]:
		often.append([I18n.t(str(f[1])), "", func() -> void: GenLists.set_entry(current, key, {"f": f[0]}), {"radio": true, "checked": int(e["f"]) == f[0]}])
	var items: Array = []
	if not bool(GenLists.get_list(current)["fixed"]):
		items.append([I18n.t("Change …"), "pencil", func() -> void: GenEntryDialog.open(self, current, key)])
	items.append([I18n.t("Switch on") if e["off"] else I18n.t("Switch off"), "eye" if e["off"] else "eye-off", func() -> void: GenLists.set_entry(current, key, {"off": not bool(e["off"])})])
	items.append([I18n.t("How often"), "hash", often])
	if e["own"]:
		items.append([I18n.t("Delete"), "trash-2", func() -> void: _remove(e)])
	elif e["changed"]:
		items.append([I18n.t("As it was supplied"), "refresh-cw", func() -> void: GenLists.reset_entry(current, key)])
	UI.context_menu(self, items)


## The line for a new entry stays as it is while the list is the same: typing goes on after Enter.
func _build_add(l: Dictionary) -> void:
	_add_row.visible = not bool(l["fixed"])
	var shape := "%s|%s|%s" % [current, l["groups"], l["shape"]]
	if shape == _shape or bool(l["fixed"]):
		_follow_group()
		return
	_shape = shape
	UI.clear(_add_row)
	_new_text = UI.line_edit(I18n.t("New entry, Enter adds it"))
	_new_text.name = "NewEntry"
	_new_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_new_text.keep_editing_on_text_submit = true
	_new_text.text_submitted.connect(func(_t: String) -> void: add_entry())
	_add_row.add_child(UI.icon_rect("plus", 15, AppTheme.MUTED))
	_add_row.add_child(_new_text)
	_new_group = null
	if GenLists.has_groups(l):
		var groups := GenLists.group_items(l)
		_new_group = GenEntryDialog.group_field(l, str(groups[0][0]) if not groups.is_empty() and l["shape"] != "name" else "", func(_g: String) -> void: pass)
		_new_group.size_flags_horizontal = Control.SIZE_FILL
		_new_group.custom_minimum_size.x = UI.s(150)
		_add_row.add_child(_new_group)
	_add_row.add_child(UI.button(I18n.t("Add"), "", add_entry))


func add_entry() -> void:
	var t := _new_text.text.strip_edges()
	if t.is_empty():
		return
	var e := {"text": t}
	if _new_group != null:
		e["group"] = (_new_group.get_meta("value") as Callable).call()
	if str(GenLists.get_list(current)["shape"]) == "item":
		e["cp"] = 100
	if GenLists.add_entries(current, [e]) == 0:
		App.toast(I18n.t("This entry is in the list already."), "info")
		return
	_new_text.clear()
	var rows := GenLists.rows(current)
	_picked = str(rows[-1]["key"])
	(func() -> void: _table.reveal(func(r: Dictionary) -> bool: return r["key"] == _picked)).call_deferred()

# ================================================================ the whole list

func _duplicate() -> void:
	var id := GenLists.duplicate_list(current)
	if not id.is_empty():
		show_list(id)


func _ask_settings() -> void:
	GenListDialog.open(self, current, {}, func(_id: String) -> void: pass)


func _copy_text() -> void:
	DisplayServer.clipboard_set("\n".join(PackedStringArray(GenLists.rows(current).map(func(r: Dictionary) -> String: return r["text"]))))
	App.toast(I18n.t("Copied to the clipboard."), "success")


func _reset() -> void:
	var back := GenLists.snapshot()
	GenLists.reset(current)
	App.offer(I18n.t("“%s” is as it was supplied.") % GenLists.get_list(current)["name"], I18n.t("Undo"), GenLists.put_back.bind(back))


func _delete() -> void:
	var back := GenLists.snapshot()
	var title := str(GenLists.get_list(current)["name"])
	GenLists.remove_list(current)
	App.offer(I18n.t("List “%s” deleted.") % title, I18n.t("Undo"), GenLists.put_back.bind(back))
