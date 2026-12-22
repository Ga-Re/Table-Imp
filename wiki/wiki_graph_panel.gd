class_name WikiGraphPanel
extends VBoxContainer
## The graph of a world with its filters (wiki stage 5): kinds, connection types, [[links]] in the text, radius around the
## chosen page. The campaign view (what its players know) comes from the owner (set_view). Click a page: it becomes the
## centre (with a radius); double click: open_page. Dragged pages keep their place (world file).

signal open_page(id: String)
signal selected(id: String)

const SETTING := "wiki_graph"
const RADII := [0, 1, 2, 3]

var wid := ""
var cid := ""
var center := ""
var graph: WikiGraphView
var _kinds_btn: MenuButton
var _rels_btn: MenuButton
var _links: CheckBox
var _radius: OptionButton
var _info: Label
var _prefs: Dictionary = {}
var _small := false


## small: the neighbour graph under a page / a card in Play (no filter bar, radius from the owner).
func _init(small: bool = false) -> void:
	_small = small
	add_theme_constant_override("separation", UI.s(6))
	var all: Variant = App.get_setting(SETTING, {})
	_prefs = (all as Dictionary).duplicate(true) if all is Dictionary else {}
	graph = WikiGraphView.new()
	graph.compact = small
	graph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	graph.node_clicked.connect(func(id: String) -> void:
		selected.emit(id)
		if not _small and int(_prefs.get("radius", 0)) > 0:
			center = id
			refresh())
	graph.node_activated.connect(func(id: String) -> void: open_page.emit(id))
	graph.node_moved.connect(func(id: String, pos: Vector2) -> void:
		if _small:
			return
		var saved := WikiGraphData.positions(wid)
		saved[id] = pos
		WikiGraphData.save_positions(wid, saved))
	if small:
		add_child(graph)
		return
	_kinds_btn = _menu(tr("Kinds"), "layers")
	_kinds_btn.get_popup().id_pressed.connect(func(i: int) -> void: _toggle("hide_kinds", _kinds_btn, i))
	_rels_btn = _menu(tr("Connections"), "link")
	_rels_btn.get_popup().id_pressed.connect(func(i: int) -> void: _toggle("hide_rels", _rels_btn, i))
	_links = UI.check(tr("Links in the text"), bool(_prefs.get("links", true)), func(on: bool) -> void:
		_prefs["links"] = on
		_save()
		refresh())
	_links.tooltip_text = tr("[[Links]] in the text of a page as thin dashed lines")
	_radius = UI.option([[tr("Everything"), 0], [tr("1 step"), 1], [tr("2 steps"), 2], [tr("3 steps"), 3]], int(_prefs.get("radius", 0)), func(v: Variant) -> void:
		_prefs["radius"] = int(v)
		_save()
		refresh())
	_radius.tooltip_text = tr("Only pages this many steps from the chosen page (click a page to choose it)")
	var fit := UI.icon_button("scan", tr("Show everything"), func() -> void: graph.fit())
	_info = UI.muted("")
	_info.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var bar := UI.flow([_kinds_btn, _rels_btn, _links, UI.icon_rect("crosshair", 15, AppTheme.MUTED), _radius, fit, _info], 8)
	add_child(bar)
	add_child(graph)
	var hint := UI.muted(tr("Drag pages to place them · drag the background or use two fingers to move · wheel / pinch to zoom · double click opens"), true)
	add_child(hint)


func _menu(text: String, icon: String) -> MenuButton:
	var m := MenuButton.new()
	m.text = text
	m.icon = UI.icon(icon, 16)
	m.flat = false
	m.get_popup().hide_on_checkable_item_selection = false
	m.get_popup().auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return m


func _toggle(key: String, btn: MenuButton, i: int) -> void:
	var pop := btn.get_popup()
	var idx := pop.get_item_index(i)
	var k := str(pop.get_item_metadata(idx))
	var hidden: Array = (_prefs.get(key, []) as Array).duplicate()
	if hidden.has(k):
		hidden.erase(k)
	else:
		hidden.append(k)
	_prefs[key] = hidden
	pop.set_item_checked(idx, not hidden.has(k))
	_save()
	refresh()


func _save() -> void:
	App.set_setting(SETTING, _prefs.duplicate(true))


## Show the world `w` as the players of `c` know it ("" = the GM), around page `around` (radius from the filter; the small
## graph: radius `small_radius`). data: WikiGraphData.build() the owner made already (the small graph; {} = build it).
func show_world(w: String, c: String, around: String = "", small_radius: int = 1, data: Dictionary = {}) -> void:
	var changed := w != wid
	wid = w
	cid = c
	if not around.is_empty():
		center = around
	if changed and not _small:
		graph._fitted = false
	_fill_menus()
	if _small and not data.is_empty():
		graph.selected = center
		graph.set_data(data, {})
		return
	refresh(small_radius)


func refresh(small_radius: int = 1) -> void:
	if wid.is_empty():
		return
	var opts := {"cid": cid, "links": bool(_prefs.get("links", true)) if not _small else true}
	if _small:
		opts["center"] = center
		opts["radius"] = small_radius
	else:
		var hk: Array = _prefs.get("hide_kinds", [])
		if not hk.is_empty():
			opts["kinds"] = Wiki.kinds(wid).map(func(k: Array) -> String: return str(k[0])).filter(func(k: String) -> bool: return not hk.has(k))
		var hr: Array = _prefs.get("hide_rels", [])
		if not hr.is_empty():
			var all: Array = Wiki.RELATIONS.map(func(r: Array) -> String: return str(r[0]))
			all.append(WikiGraphData.LINK)
			opts["rels"] = all.filter(func(r: String) -> bool: return not hr.has(r))
		var r := int(_prefs.get("radius", 0))
		if r > 0 and not center.is_empty():
			opts["center"] = center
			opts["radius"] = r
	var data := WikiGraphData.build(wid, opts)
	graph.selected = center
	graph.set_data(data, {} if _small else WikiGraphData.positions(wid))
	if _info != null:
		_info.text = tr("%d pages, %d connections") % [(data["nodes"] as Array).size(), (data["edges"] as Array).size()]


func _fill_menus() -> void:
	if _small:
		return
	var pk := _kinds_btn.get_popup()
	pk.clear()
	var hk: Array = _prefs.get("hide_kinds", [])
	var i := 0
	for k: Array in Wiki.kinds(wid):
		pk.add_icon_check_item(UI.icon(str(k[2]), 16, graph.color_of(str(k[0]))), Wiki.kind_label(wid, str(k[0])), i)
		pk.set_item_metadata(pk.get_item_index(i), str(k[0]))
		pk.set_item_checked(pk.get_item_index(i), not hk.has(str(k[0])))
		i += 1
	var pr := _rels_btn.get_popup()
	pr.clear()
	var hr: Array = _prefs.get("hide_rels", [])
	i = 0
	for r: Array in Wiki.RELATIONS:
		pr.add_check_item(I18n.t(str(r[1])), i)
		pr.set_item_metadata(pr.get_item_index(i), str(r[0]))
		pr.set_item_checked(pr.get_item_index(i), not hr.has(str(r[0])))
		i += 1
