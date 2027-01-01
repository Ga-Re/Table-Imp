class_name GenHistoryPanel
extends VBoxContainer
## The history of everything that was rolled (GenHistory) as a list: pinned results on top, then by days. Search, only
## favourites, only what belongs to the generator that is open. Star, pin and bin show up under the pointer; a set star stays.
##
##   var h := GenHistoryPanel.new().setup()          # small = true: one line of tools instead of the search (Play)
##   h.set_context("NPC", ["npc"])                   # the third filter, "" = there is none
##   h.current = id                                  # the entry that is shown
##   h.picked.connect(func(entry: Dictionary) -> void: …)

signal picked(entry: Dictionary)

const ROW := 46.0
const HEAD := 28.0
const ICON := 17.0
const BTN := 25.0

var current := "":
	set(v):
		if current != v:
			current = v
			if _list != null:
				_list.redraw()
var small := false
var filter := "all"                          # "all" | "star" | "kind"
var _kinds: Array = []
var _query := ""
var _list: DrawnList
var _search: LineEdit
var _btns := {}
var _empty: Label
var _tidy: Button
var _queued := false


func setup(p_small := false) -> GenHistoryPanel:
	small = p_small
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(7))
	_tidy = UI.icon_button("trash-2", "", _on_tidy, 16) if small else UI.button(I18n.t("Tidy up##history"), "trash-2", _on_tidy, "Flat")
	_tidy.name = "Tidy"
	_tidy.tooltip_text = I18n.t("Deletes everything except favourites and what is pinned")
	var gap := UI.spacer()
	if small:
		var star := UI.tool_button("star", I18n.t("Favourites only"), null, func(on: bool) -> void: set_filter("star" if on else "all"))
		star.name = "Star"
		_btns["star"] = star
		add_child(UI.hbox([UI.label(I18n.t("History##gen").to_upper(), "Small"), gap, star, _tidy], 2))
	else:
		var head := UI.label(I18n.t("History##gen"), "H3")
		add_child(UI.hbox([head, gap, _tidy], 4))
		_search = UI.search_box(I18n.t("Search the history …"), func(t: String) -> void:
			_query = t
			fill())
		_search.name = "HistorySearch"
		add_child(_search)
		var seg := UI.hbox([], 2)
		var group := ButtonGroup.new()
		for f: Array in [["all", I18n.t("All##history"), ""], ["star", I18n.t("Favourites"), "star"], ["kind", "", ""]]:
			var key := str(f[0])
			var b := UI.button(str(f[1]), str(f[2]), Callable(), "Tool")
			b.name = "Filter_" + key
			b.toggle_mode = true
			b.button_group = group
			b.button_pressed = key == "all"
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			b.pressed.connect(func() -> void: set_filter(key))
			_btns[key] = b
			seg.add_child(b)
		_btns["kind"].visible = false
		add_child(UI.panel(UI.margin(seg, 0, 2, 2), "Inset"))
	_empty = UI.muted("", true)
	_empty.visible = false
	add_child(_empty)
	_list = DrawnList.new()
	_list.name = "HistoryList"
	_list.custom_minimum_size.y = UI.s(ROW * 2.5)
	_list.paint = _paint
	_list.part = _part_at
	_list.tip = _tip
	_list.drag = _drag
	_list.clicked.connect(_on_clicked)
	_list.asked.connect(_menu)
	_list.key.connect(_on_key)
	add_child(_list)
	GenHistory.hub().changed.connect(_later)
	visibility_changed.connect(_later)
	fill()
	return self


func _exit_tree() -> void:
	GenHistory.flush()


func _later() -> void:
	if _queued or not is_visible_in_tree():
		return
	_queued = true
	(func() -> void:
		_queued = false
		fill()).call_deferred()


## The third filter: only results of these kinds (GenHistory.kind_of).
func set_context(label: String, kinds: Array) -> void:
	_kinds = kinds
	var b: Button = _btns.get("kind")
	if b != null:
		b.visible = not kinds.is_empty()
		var star: Button = _btns["star"]         # with three of them the star alone has to do
		star.text = I18n.t("Favourites") if kinds.is_empty() else ""
		star.tooltip_text = I18n.t("Favourites only")
		b.text = I18n.t("Only %s##history") % label
		b.tooltip_text = b.text
	if filter == "kind":
		set_filter("kind" if not kinds.is_empty() else "all")


func set_filter(f: String) -> void:
	filter = f
	if _btns.has(f):
		(_btns[f] as Button).set_pressed_no_signal(true)
	fill()


func fill() -> void:
	var out: Array = []
	var list := GenHistory.filtered(_query, filter == "star", _kinds if filter == "kind" else [])
	var pinned := list.filter(func(e: Dictionary) -> bool: return bool(e["pin"]))
	if not pinned.is_empty():
		out.append([HEAD, {"head": I18n.t("Pinned##history")}])
		for e: Dictionary in pinned:
			out.append([ROW, e])
	var day := ""
	for e: Dictionary in list:
		if e["pin"]:
			continue
		if e["day"] != day:
			day = str(e["day"])
			out.append([HEAD, {"head": _day_text(day, list)}])
		out.append([ROW, e])
	_list.set_rows(out)
	_empty.visible = list.is_empty()
	_list.visible = not list.is_empty()
	_tidy.disabled = GenHistory.entries().is_empty()
	if list.is_empty():
		_empty.text = I18n.t("What you roll is kept here: all generators, the roll tables and the quick rolls in Play.") if GenHistory.entries().is_empty() \
			else I18n.t("No favourites yet. The star at a result keeps it for good.") if filter == "star" and _query.is_empty() else I18n.t("Nothing found")


## "Today", "Yesterday", "Mon, 28.12.2026"; with the session when everything of the day was rolled in it.
static func _day_text(day: String, list: Array) -> String:
	var out := ""
	var gone := int((Time.get_unix_time_from_datetime_string(GenHistory.today()) - Time.get_unix_time_from_datetime_string(day)) / 86400.0)
	if gone <= 0:
		out = I18n.t("Today##history")
	elif gone == 1:
		out = I18n.t("Yesterday##history")
	else:
		out = CampaignOps.format_date(day, true)
	var session := ""
	for e: Dictionary in list:
		if e["day"] == day:
			var s := str(e.get("session", ""))
			if s.is_empty() or (not session.is_empty() and s != session):
				return out
			session = s
	return out if session.is_empty() else "%s · %s" % [out, session]

# ================================================================ drawing

func _paint(r: Rect2, e: Dictionary, hot: bool, part: String) -> void:
	if e.has("head"):
		_list.put(str(e["head"]).to_upper(), Vector2(UI.s(2), r.position.y + r.size.y * 0.58), r.size.x - UI.s(4), AppTheme.MUTED, "Small")
		return
	var on := str(e["id"]) == current
	_list.put_box(r, on, hot)
	var res := GenHistory.result_of(e)
	var mid := r.get_center().y
	_list.put_icon(GenEngine.kind_icon(res), Vector2(r.position.x + UI.s(8 + ICON * 0.5), mid), ICON, AppTheme.TEXT if on or hot else AppTheme.MUTED)
	var right := r.end.x - UI.s(6)
	for p: Array in _tools(e, hot):
		var at := _tool_at(r, int(p[2]))
		right = minf(right, at.position.x - UI.s(2))
		_list.put_icon(str(p[1]), at.get_center(), 16, p[3] if p[3] != AppTheme.MUTED or part != p[0] else AppTheme.TEXT)
	var x := r.position.x + UI.s(8 + ICON + 9)
	_list.put(str(res.get("title", "?")), Vector2(x, r.position.y + r.size.y * 0.32), right - x, AppTheme.TEXT)
	_list.put(GenHistory.subtitle(res), Vector2(x, r.position.y + r.size.y * 0.7), right - x, AppTheme.MUTED, "Small")


## [part, icon, place from the right, color] of an entry: under the pointer all three, else what is set.
func _tools(e: Dictionary, hot: bool) -> Array:
	var out: Array = []
	var star := bool(e["star"])
	var pin := bool(e["pin"])
	if hot:
		out.append(["bin", "trash-2", 0, AppTheme.MUTED])
		out.append(["pin", "pin-filled" if pin else "pin", 1, AppTheme.ACCENT if pin else AppTheme.MUTED])
		out.append(["star", "star-filled" if star else "star", 2, AppTheme.WARNING if star else AppTheme.MUTED])
	elif star:
		out.append(["star", "star-filled", 0, AppTheme.WARNING])
	return out


func _tool_at(r: Rect2, place: int) -> Rect2:
	var w := float(UI.s(BTN))
	return Rect2(r.end.x - UI.s(5) - w * (place + 1), r.get_center().y - w * 0.5, w, w)


# ================================================================ pointer and keys

func _part_at(r: Rect2, e: Dictionary, p: Vector2) -> String:
	for t: Array in _tools(e, true):
		if _tool_at(r, int(t[2])).has_point(p):
			return str(t[0])
	return ""


func _on_clicked(e: Dictionary, part: String, twice: bool) -> void:
	match part:
		"star":
			GenHistory.set_star(str(e["id"]), not bool(e["star"]))
		"pin":
			GenHistory.set_pin(str(e["id"]), not bool(e["pin"]))
		"bin":
			delete(str(e["id"]))
		_:
			if not twice:
				pick(e)


func _on_key(k: InputEventKey) -> void:
	var rows := _list.rows()
	var at := -1
	for i in rows.size():
		if str(rows[i]["id"]) == current:
			at = i
	match k.keycode:
		KEY_DOWN, KEY_UP:
			var to := clampi(at + (1 if k.keycode == KEY_DOWN else -1), 0, rows.size() - 1)
			if to >= 0 and to != at:
				pick(rows[to])
				_list.reveal(func(e: Dictionary) -> bool: return str(e["id"]) == current)
		KEY_DELETE, KEY_BACKSPACE:
			if at >= 0:
				delete(current)
		_:
			return
	_list.sheet.accept_event()


func pick(e: Dictionary) -> void:
	current = str(e["id"])
	picked.emit(e)


## Deletes one entry; the message at the bottom brings it back.
static func delete(id: String) -> void:
	var e := GenHistory.find(id)
	if e.is_empty():
		return
	var title := str(e["result"].get("title", ""))
	var gone := GenHistory.remove(id)
	App.offer(I18n.t("“%s” deleted from the history.") % title, I18n.t("Undo"), GenHistory.restore.bind(gone))


func _on_tidy() -> void:
	var gone := GenHistory.tidy()
	if gone.is_empty():
		App.toast(I18n.t("There are only favourites and pinned results left."), "info")
		return
	App.offer(I18n.t("%d results deleted. Favourites and pinned ones stay.") % gone.size() if gone.size() > 1 else I18n.t("1 result deleted. Favourites and pinned ones stay."),
		I18n.t("Undo"), GenHistory.restore.bind(gone))


func _tip(e: Dictionary, part: String) -> String:
	match part:
		"star":
			return I18n.t("Remove from the favourites") if e["star"] else I18n.t("Favourite: is kept for good")
		"pin":
			return I18n.t("No longer pinned") if e["pin"] else I18n.t("Pin: stays on top of the history")
		"bin":
			return I18n.t("Delete from the history")
	var text := GenEngine.one_line(GenHistory.result_of(e))
	return text if text.length() < 400 else text.left(398) + " …"


func _drag(e: Dictionary, part: String) -> Variant:
	if not part.is_empty():
		return null
	var r := GenHistory.result_of(e)
	DragCard.put(_list.sheet, str(r.get("title", "")), GenEngine.kind_icon(r))
	return DragData.result(r)


func _menu(e: Dictionary) -> void:
	var id := str(e["id"])
	var r := GenHistory.result_of(e)
	UI.context_menu(self, [
		[I18n.t("Show##history"), "eye", func() -> void: pick(e)],
		[I18n.t("Remove from the favourites") if e["star"] else I18n.t("Add to the favourites"), "star", func() -> void: GenHistory.set_star(id, not bool(e["star"]))],
		[I18n.t("No longer pinned") if e["pin"] else I18n.t("Pin on top"), "pin", func() -> void: GenHistory.set_pin(id, not bool(e["pin"]))],
		null,
		[I18n.t("Copy as Markdown"), "copy", func() -> void: GenActions.copy(r)],
		[GenActions.save_label(r), "notebook-pen", func() -> void: GenActions.save_note(r, GenActions.default_campaign())],
		[I18n.t("Add to scene"), "drama", func() -> void: GenActions.add_to_scene(self, r)],
		null,
		[I18n.t("Delete"), "trash-2", func() -> void: delete(id)]])
