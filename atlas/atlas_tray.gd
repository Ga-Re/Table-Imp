class_name AtlasTray
extends VBoxContainer
## The list in the side card of the world maps: places (search over all maps, filter), and the scenes, NPCs and notes of
## the campaign to drag onto the map.

signal place_chosen(id: String)
signal place_hovered(id: String)              # "" = none
signal filtered(ids: Variant)                 # {place id: true} or null = no search
signal put_requested(data: Dictionary, title: String)     # an entry without a place was clicked: put it on the map

const MAX_ROWS := 80
const TABS := [["places", "Places##atlas"], ["scenes", "Scenes"], ["npcs", "NPCs"], ["notes", "Notes"]]

var cid := ""
var map_id := ""
var canvas: AtlasCanvas                       # the map beside it: which kinds of places it shows
var tab := "places"

var _search: LineEdit
var _filter: OptionButton
var _rows: VBoxContainer
var _tabs: Dictionary = {}
var _text := {}                               # tab -> what was searched there


func setup(p_cid: String) -> void:
	cid = p_cid
	add_theme_constant_override("separation", UI.s(8))
	var bar := UI.flow([], 4)
	var group := ButtonGroup.new()
	for t: Array in TABS:
		var key := str(t[0])
		if key == "notes" and not CampaignSettings.module_on(cid, "notes") or key in ["scenes", "notes"] and Atlas.is_world(cid):
			continue
		var b := UI.chip(I18n.t(str(t[1])), key == tab)
		b.button_group = group
		b.pressed.connect(func() -> void: show_tab(key))
		b.add_theme_font_size_override("font_size", UI.s(12))
		bar.add_child(b)
		_tabs[key] = b
	add_child(bar)
	_search = UI.search_box(I18n.t("Search …"), func(t: String) -> void:
		_text[tab] = t
		fill())
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter = UI.option([], null, func(_v: Variant) -> void: fill())
	_filter.fit_to_longest_item = false
	_filter.clip_text = true
	_filter.custom_minimum_size.x = UI.s(112)
	add_child(UI.hbox([_search, _filter], 6))
	_rows = UI.vbox([], 2)
	add_child(_rows)
	show_tab(tab)


func show_tab(key: String) -> void:
	tab = key
	for k: String in _tabs:
		(_tabs[k] as Button).set_pressed_no_signal(k == key)
	_search.text = str(_text.get(key, ""))
	_filter.tooltip_text = tr("Filter")
	UI.option_set_items(_filter, [[I18n.t("All##filter"), ""], [I18n.t("Known##place"), "known"], [I18n.t("Rumours##place"), "rumour"], [I18n.t("Unknown##place"), "unknown"], [tr("With scenes"), "scenes"], [tr("With its own map"), "submap"]].filter(func(e: Array) -> bool: return not Atlas.is_world(cid) or e[1] in ["", "submap"]) \
		if key == "places" else [[I18n.t("All##filter"), ""], [tr("Not on a map"), "free"]], "")
	fill()


func focus_search() -> void:
	_search.grab_focus()
	_search.select_all()


func clear_search() -> void:
	_text.clear()
	_search.text = ""
	UI.option_select(_filter, "")
	fill()


func fill() -> void:
	UI.clear(_rows)
	if map_id.is_empty():                     # the panel fills it as soon as it shows a map
		return
	var text := _search.text
	var kind := str(UI.option_value(_filter))
	if tab == "places":
		_fill_places(text, kind)
		return
	filtered.emit(null)
	var rows := _scenes() if tab == "scenes" else (_npcs() if tab == "npcs" else _notes())
	var words := text.strip_edges().to_lower().split(" ", false)
	rows = rows.filter(func(r: Dictionary) -> bool:
		var hay := ("%s %s" % [r["title"], r["where"]]).to_lower()
		return (kind != "free" or str(r["place"]).is_empty()) and Array(words).all(func(w: String) -> bool: return hay.contains(w)))
	_rows.add_child(UI.muted(tr("Drag an entry onto the map or onto a place."), true))
	if rows.is_empty():
		_rows.add_child(UI.muted(tr("Nothing found."), true))
	for i in mini(rows.size(), MAX_ROWS):
		_rows.add_child(_thing_row(rows[i]))
	_more(rows.size())


func _more(n: int) -> void:
	if n > MAX_ROWS:
		_rows.add_child(UI.muted(tr("%d more – use the search.") % (n - MAX_ROWS), true))


func _fill_places(text: String, kind: String) -> void:
	var searching := not text.strip_edges().is_empty() or not kind.is_empty()
	var here := Atlas.find_places(cid, map_id, text, kind)
	var ids := {}
	for p: Dictionary in here:
		ids[str(p["id"])] = true
	filtered.emit(ids if searching else null)
	if here.is_empty():
		_rows.add_child(UI.muted(tr("Nothing found on this map.") if searching else tr("Double-click the map to mark a place."), true))
	if canvas != null:
		var kinds := AtlasTownPages.kinds_row(canvas)
		if kinds != null:
			_rows.add_child(kinds)
	for i in mini(here.size(), MAX_ROWS):
		_rows.add_child(_place_row(here[i], false))
		_add_wares(here[i], text)
	_more(here.size())
	if kind.is_empty():
		_fill_missing(text)
		_fill_unplaced(text)
	if not searching:
		return
	var there := Atlas.find_places(cid, "", text, kind).filter(func(p: Dictionary) -> bool: return str(p["map_id"]) != map_id)
	if not there.is_empty():
		_rows.add_child(UI.label(tr("ON OTHER MAPS"), "Small"))
	for i in mini(there.size(), MAX_ROWS):
		_rows.add_child(_place_row(there[i], true))
		_add_wares(there[i], text)


## What was searched for and is sold there, with its price.
func _add_wares(p: Dictionary, text: String) -> void:
	for t in AtlasFind.wares(cid, p, text):
		var l := UI.muted(t)
		l.name = "Ware"
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_rows.add_child(UI.margin(l, 0, 28, 0))


## On the map of a region: what the larger map shows there and this one lacks.
func _fill_missing(text: String) -> void:
	var words := Array(text.strip_edges().to_lower().split(" ", false))
	var rows := AtlasNest.missing(cid, map_id).filter(func(p: Dictionary) -> bool: return words.all(func(w: String) -> bool: return str(p["name"]).to_lower().contains(w)))
	if rows.is_empty() or WorldPrefs.locked_for(cid):
		return
	_rows.add_child(UI.label(tr("ON THE LARGER MAP"), "Small"))
	for i in mini(rows.size(), MAX_ROWS):
		var title := str(rows[i]["name"])
		var region := AtlasLand.is_region(rows[i])
		_rows.add_child(_thing_row({"title": title, "icon": "pentagon" if region else "map-pin", "place": "", "where": "",
			"data": {"type": "dmc_region", "page_id": str(rows[i]["page_id"])} if region else {"type": "dmc_atlas", "id": str(rows[i]["id"])}}))


## Places and regions of the wiki that are on no map: a click, then a click on the map (a region: draw its borders).
func _fill_unplaced(text: String) -> void:
	var words := Array(text.strip_edges().to_lower().split(" ", false))
	var rows := AtlasHome.unplaced(cid).filter(func(n: Dictionary) -> bool: return words.all(func(w: String) -> bool: return str(n["title"]).to_lower().contains(w)))
	if rows.is_empty():
		return
	_rows.add_child(UI.label(tr("IN THE WIKI, NOT ON A MAP"), "Small"))
	for i in mini(rows.size(), MAX_ROWS):
		var id := str(rows[i]["id"])
		var title := str(rows[i]["title"])
		if Wiki.kind_of(rows[i]) == "region":
			var b := UI.button(title, "pentagon", func() -> void: put_requested.emit({"type": "dmc_region", "page_id": id}, title), "Flat",
				"%s\n%s" % [title, I18n.t("In the wiki, but not on a map. Click to draw its borders.")])
			_flat(b)
			_rows.add_child(b)
		else:
			_rows.add_child(_thing_row({"title": title, "icon": "map-pin", "place": "", "where": "", "data": {"type": "dmc_wiki", "wiki_ids": [id]}}))
	_more(rows.size())


func _place_row(p: Dictionary, other: bool) -> Control:
	var id := str(p["id"])
	var b := UI.button(Atlas.place_path(cid, id) if other else str(p["name"]), str(p["icon"]), func() -> void: place_chosen.emit(id), "Flat", Atlas.place_path(cid, id))
	b.icon = UI.icon(str(p["icon"]) if UI.has_icon(str(p["icon"])) else "map-pin", 18, Color.from_string(str(p["color"]), AppTheme.ACCENT))
	_flat(b)
	b.mouse_entered.connect(func() -> void: place_hovered.emit(id))
	b.mouse_exited.connect(func() -> void: place_hovered.emit(""))
	return b if Atlas.is_world(cid) else UI.hbox([b, state_button(cid, p)], 2)


## One click: unknown → rumour → known → unknown.
static func state_button(p_cid: String, p: Dictionary) -> Button:
	var i := 0
	for j in Atlas.STATES.size():
		if str(Atlas.STATES[j][0]) == Atlas.status(p):
			i = j
	var next := str(Atlas.STATES[(i + 1) % 3][0])
	var b := UI.icon_button(str(Atlas.STATES[i][1]), "%s\n%s" % [I18n.t(str(Atlas.STATES[i][2])), I18n.t("Click to change")], func() -> void: Atlas.set_status(p_cid, str(p["id"]), next), 15)
	b.modulate = Color(1, 1, 1, [0.55, 0.85, 1.0][i])
	return b


static func _flat(b: Button) -> void:
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.clip_text = true

# ================================================================ things to put on the map: {title, icon, where, place, data}

func _scenes() -> Array:
	var out: Array = []
	for s in Campaigns.list_sessions(cid):
		for sc in Campaigns.list_scenes(cid, str(s["id"])):
			var pid := str(sc.get("place_id", ""))
			if Atlas.get_place(cid, pid).is_empty():
				pid = ""
			out.append({"title": str(sc["title"]), "icon": CampaignOps.kind_icon(str(sc["kind"])), "place": pid, "where": Atlas.place_path(cid, pid),
				"data": {"type": CampaignTree.DRAG_TYPE, "meta": {"kind": "scene", "campaign_id": cid, "session_id": str(s["id"]), "scene_id": str(sc["id"])}}})
	return out


## The NPCs of this campaign first, then those of no campaign.
func _npcs() -> Array:
	var mine: Array = []
	var free: Array = []
	var here: Array = Wiki.campaigns_of(Atlas.world_of(cid)).map(func(c: Dictionary) -> String: return str(c["id"])) if Atlas.is_world(cid) else [cid]
	for n in NpcStore.list():
		var camps := NpcStore.live_campaign_ids(n)
		if not camps.is_empty() and not here.any(func(c: String) -> bool: return camps.has(c)):
			continue
		var pid := _place_with("npc_ids", str(n["id"]))
		(free if camps.is_empty() else mine).append({"title": str(n["name"]), "icon": "user", "place": pid, "where": Atlas.place_path(cid, pid), "picture": PeopleUtil.picture_of(n),
			"data": {"type": "dmc_npc", "id": str(n["id"]), "title": str(n["name"])}})
	return mine + free


func _notes() -> Array:
	var out: Array = []
	for n in Notes.list_notes(cid):
		var pid := _place_with("note_ids", str(n["id"]))
		out.append({"title": str(n.get("title", "")), "icon": "file-text", "place": pid, "where": Atlas.place_path(cid, pid), "data": {"type": "dmc_notes", "ids": [str(n["id"])]}})
	return out


func _place_with(key: String, id: String) -> String:
	for p: Dictionary in Atlas.state(cid)["places"]:
		if (p[key] as Array).has(id):
			return str(p["id"])
	return ""


func _thing_row(r: Dictionary) -> Control:
	var placed := not str(r["place"]).is_empty()
	var tip := "%s\n%s" % [r["title"], (tr("On the map: %s") % r["where"]) if placed else tr("Not on a map. Drag it there, or click it and then the map.")]
	var b := UI.button(str(r["title"]), str(r["icon"]), func() -> void:
		if placed:
			place_chosen.emit(str(r["place"]))
		else:
			put_requested.emit(r["data"], str(r["title"])), "Flat", tip)
	_flat(b)
	if not str(r.get("picture", "")).is_empty():
		LibHover.attach(b, func(_at: Vector2) -> Variant: return r["picture"])
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		var l := UI.label(str(r["title"]))
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		if b.get_viewport().gui_is_dragging():
			b.set_drag_preview(UI.panel(UI.hbox([UI.icon_rect(str(r["icon"]), 15, AppTheme.ACCENT), l], 6), "Toast"))
		else:
			l.free()
		return r["data"], Callable(), Callable())
	var mark := UI.icon_rect("map-pin", 14, AppTheme.ACCENT if placed else Color(AppTheme.FAINT, 0.35))
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return UI.hbox([b, mark], 4)
