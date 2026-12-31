class_name AtlasPanel
extends VBoxContainer
## "World maps" tab of the campaign page: tools, the map (AtlasCanvas) and a card floating over its right edge with the
## list (AtlasTray), the selected place, the journey, the veil or the settings of the map (AtlasPages).
## With Atlas.world_key() as cid it edits the maps of a world without a campaign (world settings): no party, no veil, no
## player display, no scenes.
## set_big(): the whole thing over the full window. Keys: ⌘Z / ⇧⌘Z, ⌘F search, Esc.

const CARD_W := 316.0

var cid := ""
var plain := false                       # stands in the world window: colours of the design only
var canvas: AtlasCanvas
var tray: AtlasTray

var _map_opt: OptionButton
var _mood: WorldMood.Bar                 # suggests the mood where the party has arrived
var _tools: Dictionary = {}              # mode -> Button
var _bar: HFlowContainer
var _side: VBoxContainer                 # page in the card (everything but the list)
var _empty: Control
var _main: VBoxContainer
var _stage: Control
var _card: PanelContainer
var _scroll: ScrollContainer
var _card_btn: Button
var _nest: AtlasNestBar
var _undo: Button
var _redo: Button
var _tv: Button
var _big_btn: Button
var _travel_box: VBoxContainer
var _holding := false                    # a slider is being dragged (hold_saving)
var _held: Array = []                    # [undo tag] of its changes that are not written yet
var _own := false                        # this panel writes: the fields in the card keep their focus
var _put: Dictionary = {}                # {data, title}: waits for a click on the map (mode "place")
var who := ""                            # whose way is measured in a town (AtlasStroll)
var _coming := "-"                       # who is walking for this panel: at the end it asks at the door of a town
var _arrival := ""                       # message for the end of the walk
var _over: Control                       # the full-window view (null = in the tab)
var _draw_page := ""                     # the region being drawn belongs to this wiki page
var _typed: Dictionary = {}              # {id, name}: the name being typed for a place or region, not saved yet (commit_name)


func setup(p_cid: String) -> void:
	cid = p_cid
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty = UI.empty_state("globe", tr("No world map yet"), tr("Choose a picture or a map file. Then mark places on it and say where your scenes happen."), tr("Choose world map …"), add_map_dialog)
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_empty)
	canvas = AtlasCanvas.new()
	canvas.accepts = accepts
	canvas.place_clicked.connect(_place_clicked)
	canvas.place_activated.connect(open_map_of)
	canvas.empty_activated.connect(_ground_activated)
	canvas.menu_requested.connect(_menu)
	canvas.place_moved.connect(func(id: String, pos: Vector2) -> void: Atlas.move_place(cid, id, pos))
	canvas.party_moved.connect(_party_dropped)
	canvas.group_clicked.connect(show_who)
	canvas.mark_menu.connect(_mark_menu)
	canvas.tapped.connect(_tapped)
	canvas.route_changed.connect(_fill_side)
	canvas.dropped.connect(put)
	canvas.frame_moved.connect(func(section: Rect2) -> void: Play.move_atlas(section))
	canvas.shape_picked.connect(_shape_clicked)
	canvas.shape_edited.connect(func(id: String, points: PackedVector2Array) -> void: AtlasLand.set_points(cid, id, points))
	canvas.shape_drawn.connect(_shape_drawn)
	canvas.painted.connect(func() -> void:
		AtlasVeil.keep(cid, Atlas.get_map(cid, canvas.map_id))
		Atlas.save(cid))
	_build_bar()
	_stage = Control.new()
	_stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stage.custom_minimum_size = UI.sv(420, 260)
	_stage.clip_contents = true
	_stage.add_child(UI.full_rect(canvas))
	tray = AtlasTray.new()
	tray.canvas = canvas
	tray.setup(cid)
	tray.place_chosen.connect(show_place)
	tray.place_hovered.connect(func(id: String) -> void: canvas.pointed = id)
	tray.filtered.connect(func(ids: Variant) -> void:
		canvas.only = ids
		canvas.queue_redraw())
	tray.put_requested.connect(func(data: Dictionary, title: String) -> void:
		if str(data["type"]) == "dmc_region":
			draw_region(str(data["page_id"]))
			return
		set_mode("place")
		_put = {"data": data, "title": title}
		_fill_side())
	_side = UI.vbox([], 10)
	_scroll = UI.scroll(UI.margin(UI.vbox([tray, _side], 0), 0, 4, 2))
	_card = UI.panel(_scroll)
	_stage.add_child(_card)
	_stage.resized.connect(_layout_card)
	tray.minimum_size_changed.connect(_layout_card_soon)
	_side.minimum_size_changed.connect(_layout_card_soon)
	_mood = WorldMood.Bar.new()
	_mood.setup(cid)
	_nest = AtlasNestBar.new()
	_nest.setup(self)
	_main = UI.vbox([_bar, _nest, _mood, _stage], 8)
	_main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_main)
	Atlas.bus().changed.connect(_on_changed)
	Atlas.bus().replaced.connect(_on_replaced)
	Atlas.bus().walking.connect(func(c: String) -> void:
		if c == cid:
			_fill_side()
			_mood.follow()
			if _coming != "-" and not AtlasWalk.is_walking(cid):
				_nest.ask_door.call_deferred(_coming)
				_coming = "-"
			if not _arrival.is_empty() and not AtlasWalk.is_walking(cid):
				App.toast(_arrival, "success")
				_arrival = "")
	Play.handout_shown.connect(func(_h: Dictionary) -> void: _sync_tv())
	Play.handout_cleared.connect(_sync_tv)
	Play.state_changed.connect(_sync_tv)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			refresh()
		else:
			commit_name()
			set_big(false))
	App.workspace_leaving.connect(commit_name)
	_show_card(bool(App.get_setting("atlas_card", true)))
	var first := str(App.get_setting("atlas_map_" + cid, ""))
	if Atlas.get_map(cid, first).is_empty() and not Atlas.maps(cid).is_empty():
		first = str(Atlas.maps(cid)[0]["id"])
	refresh()
	show_map(first)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		commit_name()


func _exit_tree() -> void:
	commit_name()
	if _over != null:
		_over.queue_free()                   # the page was closed from the big view
		_over = null


func _build_bar() -> void:
	_map_opt = UI.option([], null, func(v: Variant) -> void: show_map(str(v)))
	_map_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_map_opt.clip_text = true
	_map_opt.fit_to_longest_item = false
	_map_opt.custom_minimum_size.x = UI.s(150)
	var group := ButtonGroup.new()
	for t: Array in [["select", "mouse-pointer-2", tr("Select and move places. Double-click the map for a new place.")],
			["place", "map-pin", tr("New place: click the map")], ["measure", "footprints", tr("Measure a way and travel: click point after point")],
			["land", "pentagon", tr("Regions and routes: how fast the party travels and what it meets")],
			["veil", "cloud-fog", tr("Unexplored land: cover the map with a veil and lift it")],
			["town", "landmark", tr("The town at a glance: state, notice board, people, helpers")], ["map", "sliders-horizontal", tr("Map: name, look, scale …")]]:
		var b := UI.tool_button(str(t[1]), str(t[2]), group)
		var key := str(t[0])
		b.pressed.connect(func() -> void: set_mode(key))
		b.visible = not (of_world() and key in ["measure", "veil"])
		_tools[key] = b
	_undo = UI.icon_button("undo-2", tr("Undo (⌘Z)"), undo)
	_redo = UI.icon_button("redo-2", tr("Redo (⇧⌘Z)"), redo)
	_tv = UI.button(tr("Show to players"), "tv", _tv_pressed)
	_tv.visible = not of_world()
	_card_btn = UI.icon_button("panel-right", tr("Show / hide the card on the right"), func() -> void: _show_card(not _card.visible))
	_big_btn = UI.icon_button("maximize", "", func() -> void: set_big(not is_big()))
	_big_tip()
	_bar = UI.flow([_map_opt, UI.icon_button("plus", tr("Add another map (region, city …)"), add_map_dialog),
		_tools["select"], _tools["place"], _tools["measure"], _tools["land"], _tools["veil"], _tools["town"], _tools["map"], _undo, _redo,
		UI.icon_button("zoom-out", tr("Show the whole map"), func() -> void: canvas.fit_free()), _tv, _card_btn, _big_btn], 4)

# ================================================================ card and big view

func _show_card(on: bool) -> void:
	_card.visible = on
	App.set_setting("atlas_card", on)
	_layout_card()


var _layout_due := false


func _layout_card_soon() -> void:
	if not _layout_due:
		_layout_due = true
		_layout_card.call_deferred()


## The card is as high as its content, at most as high as the map.
func _layout_card() -> void:
	_layout_due = false
	var gap := float(UI.s(10))
	var w := minf(UI.s(CARD_W), _stage.size.x * 0.5)
	canvas.pad = w + gap * 2.0 if _card.visible else 0.0
	var frame := _card.get_theme_stylebox("panel").get_minimum_size().y
	var inner := _scroll.get_child(0) as Control
	var h := clampf(inner.get_combined_minimum_size().y + frame + UI.s(2), UI.s(80), maxf(UI.s(80), _stage.size.y - gap * 2.0))
	_card.position = Vector2(_stage.size.x - w - gap, gap)
	_card.size = Vector2(w, h)


func is_big() -> bool:
	return _over != null


## The map over the whole window (and back into the tab).
func set_big(on: bool) -> void:
	if on == is_big() or not is_inside_tree():
		return
	if on:
		var top: Control = self              # the outermost control of the window
		var branch: Control = self
		while top.get_parent() is Control:
			branch = top
			top = top.get_parent()
		var back := ColorRect.new()
		back.color = AppTheme.BG
		_over = Control.new()
		_over.mouse_filter = Control.MOUSE_FILTER_STOP
		_over.add_child(UI.full_rect(back))
		top.add_child(UI.full_rect(_over))
		if branch.get_parent() == top:
			top.move_child(_over, branch.get_index() + 1)        # under the toasts and the dice tray
		_main.reparent(_over, false)
		_main.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, UI.s(10))
	else:
		_main.reparent(self, false)
		_over.queue_free()
		_over = null
	_big_btn.icon = UI.icon("minimize" if on else "maximize", 18)
	_big_tip()
	canvas.fit.call_deferred()


func _big_tip() -> void:
	_big_btn.tooltip_text = tr("Back to the campaign page (Esc)") if is_big() else tr("Large view: the map fills the window")


func _unhandled_key_input(event: InputEvent) -> void:
	var e := KeyMap.read("", event)
	if e == null or not e.pressed or not is_visible_in_tree() or Atlas.maps(cid).is_empty():
		return
	if UI.is_cmd_key(e, KEY_Z, true):
		redo()
	elif UI.is_cmd_key(e, KEY_Z):
		undo()
	elif UI.is_cmd_key(e, KEY_F):
		_show_card(true)
		set_mode("select")
		canvas.selected = ""
		_fill_side()
		tray.focus_search()
	elif e.keycode == KEY_ESCAPE and (_page() != "select" and canvas.draft_kind.is_empty()):
		set_mode("select")
	elif e.keycode == KEY_ESCAPE and is_big():
		set_big(false)
	else:
		return
	accept_event()


## The maps of a world without a campaign.
func of_world() -> bool:
	return Atlas.is_world(cid)


## Draw the borders of a region; page_id: its wiki page when it has one already.
func draw_region(page_id: String = "") -> void:
	if _refused():
		return
	set_mode("land")
	_draw_page = page_id
	canvas.draft_kind = "region"
	canvas.grab_focus()
	_fill_side()


func _shape_drawn(kind: String, points: PackedVector2Array) -> void:
	var page := _draw_page
	_draw_page = ""
	var r := AtlasLand.add_region(cid, canvas.map_id, points, page) if kind == "region" else AtlasLand.add_route(cid, canvas.map_id, points)
	canvas.shape = str(r.get("id", ""))
	_fill_side()
	if kind == "region" and page.is_empty():      # the name comes next
		var name := _side.find_child("RegionName", true, false) as LineEdit
		if name != null:
			name.grab_focus.call_deferred()
			name.select_all.call_deferred()


func undo() -> void:
	commit_name()
	_arrival = ""
	Atlas.undo(cid)


func redo() -> void:
	commit_name()
	Atlas.redo(cid)

# ================================================================ refresh

func _on_changed(c: String) -> void:
	if c.is_empty() or c == cid:
		refresh()
		_mood.follow()


## Undo, sync: the fields in the card hold dead dictionaries, so they are built anew even while one has the focus.
func _on_replaced(c: String) -> void:
	if not (c.is_empty() or c == cid):
		return
	var focus := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if focus != null and _card.is_ancestor_of(focus):
		focus.release_focus()


## Pickers, empty state and the card (unless the user is typing in it).
func refresh() -> void:
	_filled_once(_refresh)


func _refresh() -> void:
	var maps := Atlas.maps(cid)
	_empty.visible = maps.is_empty()
	_main.visible = not maps.is_empty()
	if maps.is_empty() and is_big():
		set_big(false)
	if not maps.is_empty() and Atlas.get_map(cid, canvas.map_id).is_empty():
		show_map(str(maps[0]["id"]))
	UI.option_set_items(_map_opt, maps.map(func(m: Dictionary) -> Array: return [str(m["name"]), str(m["id"])]), canvas.map_id)
	_nest.follow()
	(_tools["town"] as Button).visible = AtlasTown.is_town_map(cid, canvas.map_id)
	_undo.disabled = not Atlas.can_undo(cid)
	_redo.disabled = not Atlas.can_redo(cid)
	if not _own and not CampaignUi.text_focus_inside(_side):
		_fill_side()


func show_map(map_id: String) -> void:
	if map_id.is_empty():
		return
	canvas.show_map(cid, map_id)
	App.set_setting("atlas_map_" + cid, map_id)
	UI.option_select(_map_opt, map_id)
	_nest.follow()
	set_mode("select")
	(_tools["town"] as Button).visible = AtlasTown.is_town_map(cid, map_id)
	_sync_tv()


## Open the map of a place, centred on it.
func show_place(place_id: String) -> void:
	var p := Atlas.get_place(cid, place_id)
	if p.is_empty():
		return
	_filled_once(func() -> void:
		show_map(str(p["map_id"]))
		canvas.pointed = ""
		canvas.shape = ""
		canvas.selected = place_id
		canvas.centre_on(Store.v2(p["pos"]))
		_fill_side())


## Open the map of a region with its card.
func show_region(id: String) -> void:
	var r := AtlasLand.get_shape(cid, id)
	if r.is_empty():
		return
	show_map(str(r["map_id"]))
	canvas.selected = ""
	canvas.shape = id
	var sum := Vector2.ZERO
	var points := AtlasLand.unpack(r["points"])
	for v in points:
		sum += v
	canvas.centre_on(sum / points.size())
	_fill_side()


## A region or route was clicked. While a map page, an encounter or a journey is open the card keeps showing that.
func _shape_clicked(id: String) -> void:
	_leave_town_page(id)
	if not _page() in ["select", "land"]:
		canvas.shape = ""
		return
	_fill_side()
	if not id.is_empty() and not _card.visible:
		_show_card(true)


## A click on something closes the page of the town.
func _leave_town_page(id: String) -> void:
	if _page() == "town" and not id.is_empty():
		_open = "select"
		(_tools["town"] as Button).set_pressed_no_signal(false)
		(_tools["select"] as Button).set_pressed_no_signal(true)


func _place_clicked(id: String) -> void:
	_leave_town_page(id)
	if _page() == "map" or _page() == "measure" and not id.is_empty():
		set_mode("select")
	else:
		_fill_side()


## "select" | "place" | "measure" | "land" | "scale" | "veil" | "map" (the settings page; the pointer works as in "select")
func set_mode(mode: String) -> void:
	if mode in ["place", "scale"] and _refused():
		mode = "select"
	if mode in ["map", "town"]:
		canvas.selected = ""
	_open = mode
	canvas.mode = "select" if mode in ["map", "meet", "town"] else mode
	canvas.scale_points.clear()
	_put = {}
	_draw_page = ""
	canvas.draft_kind = ""
	canvas.show_sight = false
	canvas.shape = ""
	canvas.journey = ""
	_journey = ""
	if mode != "meet":
		meet = ""
	if mode != "measure":
		canvas.clear_route()
	for k: String in _tools:
		(_tools[k] as Button).set_pressed_no_signal(k == mode)
	if mode in ["veil", "land", "map", "meet", "scale", "measure", "town"] and not _card.visible:
		_show_card(true)
	_fill_side()


var _open := "select"                    # page of the card; the canvas can be in "select" meanwhile (map, on the road)
var meet := ""                           # prepared encounter whose page is open
var _journey := ""                       # page of a journey of the past


func _page() -> String:
	return _open

# ================================================================ maps

func _refused() -> bool:
	return WorldPrefs.refuse(WorldPrefs.world_for(cid))


func add_map_dialog() -> void:
	if _refused():
		return
	AssetPicker.pick_map(self, func(it: Dictionary) -> void:
		if it.is_empty():
			return
		var m := Atlas.add_map(cid, str(it["id"]))
		show_map(str(m["id"]))
		refresh(), tr("Choose world map"))


func _go_up() -> void:
	var p := Atlas.parent_place(cid, canvas.map_id)
	if not p.is_empty():
		show_thing(str(p["id"]))


func show_thing(id: String) -> void:
	if AtlasLand.is_region(AtlasNest.thing(cid, id)):
		show_region(id)
	else:
		show_place(id)


## The own map of a place or region.
func open_map_of(id: String) -> void:
	var sub := AtlasNest.detail(cid, AtlasNest.thing(cid, id))
	if not sub.is_empty():
		show_map(sub)
		canvas.fit_free()


## A double click on the land: the map of the region there, else a new place.
func _ground_activated(pos: Vector2) -> void:
	for r: Dictionary in AtlasLand.regions_around(cid, canvas.map_id, pos):
		if not AtlasNest.detail(cid, r).is_empty():
			open_map_of(str(r["id"]))
			return
	_new_place(pos)


func _start_scale() -> void:
	set_mode("scale")


func _tapped(pos: Vector2) -> void:
	if canvas.mode == "place":
		if _put.is_empty():
			_new_place(pos)
		else:
			var id := canvas.place_at(canvas.to_screen(pos))
			put(_put["data"], "" if AtlasCanvas.is_marker(id) else id, pos)
		return
	if canvas.scale_points.size() < 2:
		return
	var points := canvas.scale_points.duplicate()
	var map_id := canvas.map_id
	var m := Atlas.get_map(cid, map_id)
	var value := UI.spin(0.01, 1000000.0, 0.01, 10.0)
	var unit := UI.line_edit(tr("miles, km …"), str(m["unit"]) if not str(m["unit"]).is_empty() else tr("miles"))
	UI.dialog(self, tr("Set scale"), UI.vbox([UI.muted(tr("How long is the line you just drew?"), true), UI.hbox([value, unit], 8)], 10), func() -> void:
		Atlas.set_scale(cid, map_id, points, value.value, unit.text), tr("Set"), 360)
	set_mode("measure")

# ================================================================ places

func _new_place(pos: Vector2) -> void:
	if _refused():
		return
	var map_id := canvas.map_id
	UI.prompt(self, tr("New place"), tr("Name"), tr("New place"), func(t: String) -> void:
		var p := Atlas.add_place(cid, map_id, pos, t)
		set_mode("select")
		canvas.selected = str(p["id"])
		_fill_side())


func _menu(id: String, pos: Vector2) -> void:
	if id.begins_with(AtlasCanvas.GROUP):
		_group_menu(AtlasCanvas.who_of(id))
		return
	if id == AtlasCanvas.PARTY_ID:
		var out := AtlasNest.owner(cid, canvas.map_id)
		var town: Array = []
		if CampaignOps.party_of(cid).size() > 1:
			town.append([tr("Split the party …"), "user-plus", AtlasStrollPages.split_dialog.bind(self)])
		if not AtlasStroll.door(cid, "").is_empty():
			town.append([tr("Into “%s” …") % AtlasStroll.door(cid, "")["name"], "door-open", func() -> void: _nest.ask_door("")])
		if not out.is_empty() and not AtlasLand.is_region(out):
			town.append([tr("Leave “%s”") % out["name"], "arrow-up", leave_town.bind("")])
		UI.context_menu(self, town + ([null] if not town.is_empty() else []) + [[tr("Choose a picture …"), "image", set_mode.bind("map")], [tr("Delete the trail of the journey"), "footprints", func() -> void: Atlas.clear_trail(cid)],
			[tr("Remove the party from the map"), "x", func() -> void: Atlas.remove_party(cid)]])
		return
	if id.is_empty():
		var map_id := canvas.map_id
		UI.context_menu(self, ([[_go_here(), "footprints", travel_to.bind(pos)]] if can_travel_to(pos) else []) + [[tr("New place here …"), "map-pin", _new_place.bind(pos)]] \
			+ ([] if of_world() else [[tr("The party is here"), "users", func() -> void: Atlas.move_party(cid, map_id, pos)]]))
		return
	canvas.selected = id
	_fill_side()
	var p := Atlas.get_place(cid, id)
	var items: Array = []
	if not of_world():
		items = Atlas.STATES.map(func(st: Array) -> Array:
			return [I18n.t(str(st[2])), str(st[1]), func() -> void: Atlas.set_status(cid, id, str(st[0])), {"radio": true, "checked": Atlas.status(p) == str(st[0])}])
		items.append(null)
	if can_travel_to(Store.v2(p["pos"])):
		items.append([_go_here(), "footprints", travel_to.bind(Store.v2(p["pos"]))])
	if not of_world():
		items.append([tr("The party is here"), "users", func() -> void:
			Atlas.party_to_place(cid, id)
			_nest.ask_door.call_deferred("")])
	if not AtlasNest.detail(cid, p).is_empty():
		items.append([tr("Open its map"), "map", open_map_of.bind(id)])
	if Notes.has_note(str(p.get("page_id", ""))):
		items.append([tr("Open in the wiki"), "book-open", open_page.bind(str(p["page_id"]))])
	items.append_array(([null] if not items.is_empty() else []) + [[tr("Delete place …"), "trash-2", _delete_place.bind(id)]])
	UI.context_menu(self, items)


func _delete_place(id: String) -> void:
	if _refused():
		return
	var p := Atlas.get_place(cid, id)
	ask_delete(tr("Delete place"), tr("Delete “%s”? The scenes, notes and NPCs themselves stay.") % p["name"], str(p.get("page_id", "")), func(with_page: bool) -> void:
		canvas.selected = ""
		Atlas.remove_place(cid, id, with_page))


func delete_region(id: String) -> void:
	if _refused():
		return
	var r := AtlasLand.get_shape(cid, id)
	ask_delete(tr("Delete region"), tr("Delete “%s”? The places in it stay.") % AtlasLand.title(r), str(r.get("page_id", "")), func(with_page: bool) -> void:
		canvas.shape = ""
		AtlasLand.remove(cid, id, with_page))


## Off the map only, or its wiki page too? remove.call(with_page).
func ask_delete(title: String, text: String, page_id: String, remove: Callable) -> void:
	text += Atlas.shared_note(cid)
	if not Notes.has_note(page_id):
		UI.confirm(self, title, text, remove.bind(false), tr("Delete"))
		return
	var l := UI.label(text + "\n\n" + tr("What shall happen to its wiki page?"))
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = UI.s(400)
	var d := UI.dialog(self, title, l, remove.bind(false), tr("Only take it off the map"), 420)
	var both := d.add_button(tr("Delete the wiki page too"), true, "page")
	both.name = "DeletePage"
	d.custom_action.connect(func(_a: StringName) -> void:
		remove.call(true)
		d.hide())


func open_page(page_id: String) -> void:
	App.navigate("wiki", {"page_id": page_id})


## "Lies in" and the way to the wiki page, for the cards of places and regions (null = no page).
func page_row(thing: Dictionary) -> Control:
	var pid := str(thing.get("page_id", ""))
	var n := Notes.get_note(pid) if not pid.is_empty() else {}
	if n.is_empty():
		return null
	var up := Wiki.parent_title(n)
	var where := UI.muted(tr("Lies in: %s") % up if not up.is_empty() else tr("Lies in no region"), true)
	where.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	where.name = "LiesIn"
	where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	where.tooltip_text = tr("The entry in the wiki follows the map. If you choose something else in the wiki, that stays.")
	where.mouse_filter = Control.MOUSE_FILTER_STOP
	var open := UI.button(tr("Wiki page"), "book-open", open_page.bind(pid), "Flat", tr("Open in the wiki"))
	open.name = "WikiPage"
	return UI.hbox([where, open], 6)


func _party_dropped(pos: Vector2, whose: String) -> void:
	# dropped on a place: the party is at that place
	var id := canvas.place_at(canvas.to_screen(pos))
	if not id.is_empty() and not AtlasCanvas.is_marker(id):
		AtlasStroll.put(cid, whose, canvas.map_id, Store.v2(Atlas.get_place(cid, id)["pos"]), id)
		_nest.ask_door.call_deferred(whose)
	else:
		AtlasStroll.put(cid, whose, canvas.map_id, pos)

# ================================================================ in a town (AtlasStroll)

func _go_here() -> String:
	return tr("Go here") if AtlasTown.is_town_map(cid, canvas.map_id) else tr("Travel here")


## A marker of a player: keep it as a place, or take it away.
func _mark_menu(id: String) -> void:
	for m: Dictionary in AtlasMarks.of(cid, canvas.map_id):
		if str(m["id"]) != id:
			continue
		UI.context_menu(self, [[AtlasMarks.text(m), "message-square", func() -> void: pass, {"disabled": true}], null,
			[tr("Make a place of it"), "map-pin", func() -> void:
				if _refused():
					return
				var p := Atlas.add_place(cid, str(m["map_id"]), Store.v2(m["pos"]), str(m["text"]))
				AtlasMarks.remove(cid, id)
				show_place(str(p["id"]))],
			[tr("Delete the marker"), "trash-2", func() -> void: AtlasMarks.remove(cid, id)]])
		return


func _group_menu(whose: String) -> void:
	var out := AtlasNest.owner(cid, canvas.map_id)
	var items: Array = [[tr("They go somewhere"), "footprints", show_who.bind(whose)], [tr("Back to the party"), "users-round", func() -> void: AtlasStroll.join(cid, whose)]]
	if not AtlasStroll.door(cid, whose).is_empty():
		items.append([tr("Into “%s” …") % AtlasStroll.door(cid, whose)["name"], "door-open", func() -> void: _nest.ask_door(whose)])
	if not out.is_empty() and not AtlasLand.is_region(out):
		items.append([tr("Leave “%s”") % out["name"], "arrow-up", leave_town.bind(whose)])
	UI.context_menu(self, items)


## The map with a part of the party, and the card for its next way.
func show_who(whose: String) -> void:
	var at := AtlasStroll.spot(cid, whose)
	if at.is_empty():
		return
	if canvas.map_id != str(at["map_id"]):
		show_map(str(at["map_id"]))
	who = whose
	canvas.selected = ""
	set_mode("measure")
	if canvas.is_zoomed():
		canvas.centre_on(Store.v2(at["pos"]))


func enter_town(whose: String, town: Dictionary, gate: String) -> void:
	var map_id := AtlasStroll.enter(cid, whose, town, gate)
	if map_id.is_empty():
		return
	show_map(map_id)
	canvas.fit_free()
	show_who(whose)


func leave_town(whose: String) -> void:
	var map_id := AtlasStroll.leave(cid, whose)
	if not map_id.is_empty():
		show_map(map_id)


## The chosen part of the party walks the measured way.
func stroll() -> void:
	if canvas.route.size() < 2:
		return
	var way := canvas.route.duplicate()
	_show_way(way)
	_coming = who
	canvas.clear_route()
	AtlasStroll.go(cid, who, canvas.map_id, way)
	_fill_side()


func stroll_wait(minutes: int) -> void:
	AtlasStroll.wait(cid, who, minutes)
	_fill_side()


# ================================================================ things dragged onto the map

## Scenes, notes (also from the trees of the campaign and note views) and NPCs.
func accepts(data: Variant) -> bool:
	if not (data is Dictionary):
		return false
	match str((data as Dictionary).get("type", "")):
		CampaignTree.DRAG_TYPE:
			var meta: Dictionary = data["meta"]
			return str(meta.get("kind", "")) == "scene" and str(meta.get("campaign_id", "")) == cid
		"dmc_atlas": return true                  # a place of the larger map (AtlasNest.missing)
		"dmc_notes": return CampaignSettings.module_on(cid, "notes")
		"dmc_npc": return true
		"dmc_wiki", "dmc_pc", "dmc_enemy":       # wiki merge: entries from the wiki list / ⌘K
			return not ((data as Dictionary).get("wiki_ids", []) as Array).is_empty()
	return false


## Link it with a place, or make a new place of its name.
func put(data: Variant, place_id: String, pos: Vector2) -> void:
	if not accepts(data) or _refused():
		return
	var scene := {}
	var key := ""
	var ids: Array = []
	var title := ""
	match str(data["type"]):
		"dmc_atlas":
			var taken := AtlasNest.take(cid, str(data["id"]), canvas.map_id, pos)
			set_mode("select")
			canvas.selected = str(taken.get("id", ""))
			_fill_side()
			return
		"dmc_npc":
			key = "npc_ids"
			ids = [str(data["id"])]
			title = str(NpcStore.get_npc(ids[0]).get("name", ""))
		"dmc_notes":
			key = "note_ids"
			ids = data["ids"]
			title = str(Notes.get_note(str(ids[0])).get("title", "")) if not ids.is_empty() else ""
		"dmc_wiki", "dmc_pc", "dmc_enemy":
			ids = (data["wiki_ids"] as Array).duplicate()
			var first := Notes.get_note(str(ids[0]))
			title = str(first.get("title", ""))
			# a place entry that is on no map yet becomes the place; other entries are linked with the place as notes
			if ids.size() == 1 and Wiki.is_place(first) and WikiText.marker(first).is_empty() and place_id.is_empty():
				var np := Atlas.add_place(cid, canvas.map_id, pos, title)
				np["page_id"] = str(first["id"])
				Atlas._put_status(np, str(Atlas._known_map(cid).get(np["page_id"], "unknown")))
				Atlas.save(cid)
				set_mode("select")
				canvas.selected = str(np["id"])
				_fill_side()
				App.toast(tr("“%s” is on the map.") % title, "success")
				return
			key = "note_ids"
		_:
			scene = Campaigns.find_scene(str(data["meta"]["scene_id"]))
			title = str(scene.get("title", ""))
	if scene.is_empty() and (key.is_empty() or ids.is_empty()):
		return
	var tag := "put%d" % Time.get_ticks_usec()       # new place and link: one undo step
	var p := Atlas.get_place(cid, place_id)
	if p.is_empty():
		p = Atlas.add_place(cid, canvas.map_id, pos, title, tag)
	if not scene.is_empty():
		Atlas.set_scene_place(scene, str(p["id"]), tag)
	else:
		for id: Variant in ids:
			if not (p[key] as Array).has(str(id)):
				(p[key] as Array).append(str(id))
		Atlas.save(cid, tag)
	set_mode("select")
	canvas.selected = str(p["id"])
	_fill_side()
	App.toast(tr("“%s” is now at “%s”.") % [title, p["name"]] if title != str(p["name"]) else tr("“%s” is on the map.") % title, "success")

# ================================================================ player display

## The map this panel shows is on the player display.
func is_on_tv() -> bool:
	var a: Variant = Play.current_handout().get("atlas")
	return a is Dictionary and str(a.get("campaign_id", "")) == cid and str(a.get("map_id", "")) == canvas.map_id


func _sync_tv() -> void:
	var on := is_on_tv()
	canvas.frame_aspect = Play.atlas_aspect()
	canvas.frame_on = on
	if on:
		var s: Variant = (Play.current_handout()["atlas"] as Dictionary).get("section")
		canvas.frame = s if s is Rect2 else Rect2()
	_tv.text = tr("On the player display") if on else tr("Show to players")
	_tv.theme_type_variation = "Primary" if on else ""
	_tv.tooltip_text = tr("The frame on the map is what the players see: drag its edge or its corners.") if on else tr("Show this section on the player display: known places, rumours as “?”")


func _tv_pressed() -> void:
	if not is_on_tv():
		show_to_players()
		return
	UI.context_menu(self, [
		[tr("Show my section"), "crosshair", func() -> void: move_frame(canvas.visible_section())],
		[tr("Show the whole map"), "zoom-out", func() -> void: move_frame(Rect2())],
		null,
		[tr("Hide from the player display"), "eye-off", func() -> void: Play.clear_handout()]])


func move_frame(section: Rect2) -> void:
	canvas.frame = section
	Play.move_atlas(section)


func show_to_players() -> void:
	AtlasPanel.present(cid, canvas.map_id, canvas.visible_section() if canvas.is_zoomed() else Rect2())


## Show a map on the player display (also used by Play). section: empty = the whole picture.
static func present(p_cid: String, map_id: String, section: Rect2 = Rect2()) -> void:
	var m := Atlas.get_map(p_cid, map_id)
	if m.is_empty():
		return
	Play.show_handout({"title": str(m["name"]), "atlas": {"campaign_id": p_cid, "map_id": map_id, "section": section}})
	if Play.is_player_window_open():
		App.toast(I18n.t("“%s” is being shown to the players.") % m["name"], "success")
	else:
		App.toast(I18n.t("The player window is not open. The map appears as soon as you open it under “Play”."), "warning")

# ================================================================ card

## Runs `steps`, which may ask for the card several times, and fills it once afterwards.
func _filled_once(steps: Callable) -> void:
	_fills_held += 1
	steps.call()
	_fills_held -= 1
	if _fills_held == 0 and _fill_asked:
		_fill_asked = false
		_fill_side()


var _fills_held := 0
var _fill_asked := false                 # the card was asked for meanwhile


func _fill_side() -> void:
	if _fills_held > 0:
		commit_name()
		_fill_asked = true
		return
	if plain and AppDesign.level != "off":       # in a window without the drawn frames of the design
		AppDesign.plainly(_fill_side)
		return
	if _side == null:
		return
	commit_name()                            # its field goes away
	UI.clear(_side)
	tray.map_id = canvas.map_id
	var p := Atlas.get_place(cid, canvas.selected)
	var land := _page() == "select" and p.is_empty() and not AtlasLand.get_shape(cid, canvas.shape).is_empty()
	var list := _page() == "select" and p.is_empty() and not land and not AtlasWalk.is_walking(cid)
	tray.visible = list
	if _page() != "select" and canvas.only != null:
		canvas.only = null                   # the search only fades places while you look for one
	match _page():
		"map": AtlasPages.map(self, _side)
		"veil": AtlasPages.veil(self, _side)
		"town": AtlasNewsPages.town(self, _side)
		"land": AtlasLandPages.land(self, _side)
		"meet": AtlasMeetPages.page(self, _side)
		"scale":
			_side.add_child(UI.h3(tr("Set scale")))
			_side.add_child(UI.muted(tr("Click the two ends of a distance you know – for example the scale bar of the map."), true))
			_side.add_child(UI.button(tr("Cancel"), "x", func() -> void: set_mode("select")))
		"place":
			_side.add_child(UI.h3(tr("New place") if _put.is_empty() else tr("Put on the map")))
			_side.add_child(UI.muted(tr("Click the map.") if _put.is_empty() else tr("Click the map or a place to put “%s” there.") % _put["title"], true))
			_side.add_child(UI.button(tr("Cancel"), "x", func() -> void: set_mode("select")))
		"measure": _fill_travel()
		_:
			if not p.is_empty():
				_fill_place(p)
			elif land:
				AtlasLandPages.land(self, _side)
			elif not list:
				_side.add_child(UI.h3(tr("On the road")))
				_side.add_child(UI.muted(tr("The party walks the way. Everything is already saved."), true))
				_side.add_child(UI.button(tr("To the end"), "skip-forward", func() -> void: AtlasWalk.stop(cid)))
			else:
				tray.fill()
	_layout_card_soon()


func fill_card() -> void:
	_fill_side()


## Save without rebuilding the fields that are being edited.
func save_quiet(tag: String = "") -> void:
	_own = true
	if _holding:                             # every view shows it at once, the files are written when the slider is let go
		_held = [tag]
		Atlas.bus().changed.emit(cid)
	else:
		Atlas.save(cid, tag)
	_own = false


## A slider is being dragged: save_quiet() does not write its every step.
func hold_saving() -> void:
	_holding = true


func save_held() -> void:
	_holding = false
	if not _held.is_empty():
		var tag := str(_held[0])
		_held = []
		save_quiet(tag)


## Saves the name typed for a place. It renames its wiki page and the links to it in other pages, so it is only saved when
## the field is left (Enter, another place, undo, closing …), never half typed.
func commit_name() -> void:
	if _typed.is_empty():
		return
	var t := _typed
	_typed = {}
	var p := Atlas.get_place(cid, str(t["id"]))
	if p.is_empty():
		p = AtlasLand.get_shape(cid, str(t["id"]))         # by id: after undo the old dictionaries are dead
	var name := str(t["name"]).strip_edges()
	if p.is_empty() or name.is_empty() or name == str(p["name"]):
		return
	p["name"] = name
	save_quiet()


## The field for the name of a place or region: see commit_name().
func name_field(thing: Dictionary) -> LineEdit:
	var id := str(thing["id"])
	var name := UI.line_edit(tr("Name"), str(thing["name"]), func(t: String) -> void: _typed = {"id": id, "name": t})
	name.editable = not WorldPrefs.locked_for(cid)
	name.text_submitted.connect(func(_t: String) -> void: commit_name())
	name.focus_exited.connect(commit_name)
	return name


func _fill_place(p: Dictionary) -> void:
	var id := str(p["id"])
	_side.add_child(UI.hbox([UI.icon_button("chevron-left", tr("All places"), func() -> void:
		canvas.selected = ""
		_fill_side()), UI.label(tr("PLACE"), "Small"), UI.spacer(), UI.icon_button("trash-2", tr("Delete place …"), _delete_place.bind(id), 15)], 6))
	_side.add_child(name_field(p))
	var home := page_row(p)
	if home != null:
		_side.add_child(home)
	var town := AtlasTownPages.place(self, p)
	if town != null:
		_side.add_child(town)
	_side.add_child(AtlasNestBar.section(self, p))
	var locked := WorldPrefs.locked_for(cid)
	if locked:
		_side.add_child(AtlasPages.locked_note())
	var icons := UI.flow([], 2)
	var of_kind := AtlasTown.kind(AtlasTown.kind_of(p))
	for ic: String in Atlas.ICONS + ([of_kind[2]] if not of_kind.is_empty() and not of_kind[2] in Atlas.ICONS else []):
		var b := UI.tool_button(ic, "", null)
		b.set_pressed_no_signal(ic == str(p["icon"]) and str(p["icon_asset"]).is_empty())
		b.pressed.connect(func() -> void:
			p["icon"] = ic
			p["icon_asset"] = ""
			Atlas.save(cid))
		icons.add_child(b)
	icons.visible = not locked
	_side.add_child(icons)
	if not locked:
		_side.add_child(AtlasPages._picture(self, str(p["icon_asset"]), tr("Choose a picture for this place"), func(asset: String) -> void:
			p["icon_asset"] = asset
			Atlas.save(cid)))
		_side.add_child(color_row(p, "color"))
	var states := UI.hbox([], 4)
	var group := ButtonGroup.new()
	for st: Array in Atlas.STATES:
		var b := UI.button(I18n.t(str({"unknown": "Unknown##place", "rumour": "Rumour", "known": "Known##place"}[str(st[0])])), "", func() -> void: Atlas.set_status(cid, id, str(st[0])), "", I18n.t(str(st[2])))
		b.toggle_mode = true
		b.button_group = group
		b.set_pressed_no_signal(Atlas.status(p) == str(st[0]))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.size_flags_stretch_ratio = b.get_theme_default_font().get_string_size(b.text).x
		b.add_theme_font_size_override("font_size", UI.s(12))
		states.add_child(b)
	if of_world():
		states.free()
	else:
		_side.add_child(UI.section(tr("For the players"), states))
	var size := UI.option(WorldPrefs.RANKS.map(func(k: Array) -> Array: return [I18n.t(str(k[0])), k[1]]), Store.i(p.get("rank", 0)), func(v: Variant) -> void:
		p["rank"] = int(v)
		Atlas.save(cid))
	size.name = "PlaceSize"
	size.disabled = locked
	size.tooltip_text = tr("Large places keep their pin when the map is zoomed out. Automatic goes by the population in the wiki and the symbol.")
	size.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side.add_child(UI.form_row(I18n.t("Size##place"), size, 84))
	var about := UI.text_edit(str(p["description"]), tr("What is this place? (only for you)"), 84, func(t: String) -> void:
		p["description"] = t
		save_quiet("description"))
	about.editable = not locked
	_side.add_child(about)
	if not locked and not str(p["page_id"]).is_empty():
		_side.add_child(WorldLocal.card_row(self, Atlas.world_of(cid), str(p["page_id"])))
	if can_travel_to(Store.v2(p["pos"])):
		_side.add_child(UI.primary(tr("Travel here"), "footprints", travel_to.bind(Store.v2(p["pos"]))))
	if not of_world():
		_side.add_child(UI.button(tr("The party is here"), "users", func() -> void: Atlas.party_to_place(cid, id)))
		# ---- scenes
		_links(tr("Scenes"), "clapperboard", Atlas.scenes_at(cid, id).map(func(sc: Dictionary) -> Array:
			return [str(sc["title"]), CampaignOps.kind_icon(str(sc["kind"])), func() -> void: App.navigate("campaigns", {"scene_id": sc["id"]}), func() -> void: Atlas.set_scene_place(sc, "")]),
			tr("Add scene …"), _pick_scene.bind(id))
	# ---- notes
	if not of_world() and CampaignSettings.module_on(cid, "notes"):
		var notes: Array = []
		for nid: Variant in (p["note_ids"] as Array):
			if Notes.has_note(str(nid)):
				notes.append([str(Notes.get_note(str(nid)).get("title", "")), "notebook-pen", func() -> void: App.navigate("notes", {"note_id": nid}), _unlink.bind(p, "note_ids", nid)])
		_links(tr("Notes"), "notebook-pen", notes, tr("Link note …"), func() -> void: NpcPicker.pick_note(self, func(nid: String) -> void: _link(p, "note_ids", nid)),
			tr("New note"), func() -> void:
				var n := Notes.create_note(cid, str(p["name"]), {"type": "location"})
				_link(p, "note_ids", str(n["id"])))
	# ---- NPCs
	var npcs: Array = []
	for nid: Variant in (p["npc_ids"] as Array):
		var npc := NpcStore.get_npc(str(nid))
		if not npc.is_empty():
			npcs.append([str(npc.get("name", "")), "user", func() -> void: App.navigate("wiki", {"npc_id": str(nid)}), _unlink.bind(p, "npc_ids", nid)])
	_links(tr("NPCs"), "user", npcs, tr("Link NPC …"), _pick_npc.bind(p))


## A titled list of linked things: rows [text, icon, open, unlink].
func _links(title: String, _icon: String, rows: Array, add_text: String, add: Callable, add2_text: String = "", add2: Callable = Callable()) -> void:
	var box := UI.vbox([], 2)
	for r: Array in rows:
		var b := UI.button(str(r[0]), str(r[1]), r[2], "Flat", tr("Open"))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		box.add_child(UI.hbox([b, UI.icon_button("x", tr("Remove the link"), r[3], 14)], 2))
	var row := UI.flow([UI.button(add_text, "plus", add, "Flat")], 2)
	if add2.is_valid():
		row.add_child(UI.button(add2_text, "plus", add2, "Flat"))
	box.add_child(row)
	_side.add_child(UI.section(title, box))


func _link(p: Dictionary, key: String, id: String) -> void:
	if not id.is_empty() and not (p[key] as Array).has(id):
		(p[key] as Array).append(id)
		Atlas.save(cid)


func _unlink(p: Dictionary, key: String, id: Variant) -> void:
	(p[key] as Array).erase(id)
	Atlas.save(cid)


func _pick_scene(place_id: String) -> void:
	_choose_scene(place_id, func(id: String) -> void: Atlas.set_scene_place(Campaigns.find_scene(id), place_id))


## Any scene of the campaign. cb.call(scene id).
func pick_any_scene(cb: Callable) -> void:
	_choose_scene("-", cb)


func _choose_scene(place_id: String, cb: Callable) -> void:
	var rows: Array = []
	for s in Campaigns.list_sessions(cid):
		for sc in Campaigns.list_scenes(cid, str(s["id"])):
			if str(sc.get("place_id", "")) != place_id:
				var where := Atlas.place_path(cid, str(sc.get("place_id", "")))
				rows.append({"id": str(sc["id"]), "name": str(sc["title"]), "text": "%s · %s%s" % [sc["title"], CampaignOps.session_label(s), "" if where.is_empty() else " · " + where]})
	NpcPicker._pick(self, tr("Add scene"), tr("Search scenes …"), rows, tr("There are no other scenes in this campaign."), func(row: Dictionary) -> void: cb.call(str(row["id"])))


func _pick_npc(p: Dictionary) -> void:
	var rows: Array = []
	for n in NpcStore.list():
		if not (p["npc_ids"] as Array).has(str(n["id"])):
			rows.append({"id": str(n["id"]), "name": str(n["name"]), "text": " · ".join(PackedStringArray([n["name"], n.get("occupation", ""), n.get("location", "")].filter(func(x: Variant) -> bool: return not str(x).is_empty())))})
	NpcPicker._pick(self, tr("Link NPC"), tr("Search NPCs …"), rows, tr("There are no NPCs yet."), func(row: Dictionary) -> void: _link(p, "npc_ids", str(row["id"])))

# ================================================================ journey

func _fill_travel() -> void:
	var m := Atlas.get_map(cid, canvas.map_id)
	canvas.mode = "select" if AtlasTrip.is_on(cid, canvas.map_id) or not _journey.is_empty() else "measure"      # nothing to measure on the road
	var past := AtlasTrip.journeys_of(cid, canvas.map_id).filter(func(j: Dictionary) -> bool: return str(j["id"]) == _journey)
	if not past.is_empty():
		AtlasLandPages.journey(self, _side, past[0])
		return
	if AtlasTrip.is_on(cid, canvas.map_id):
		AtlasLandPages.trip(self, _side)
		return
	if AtlasTrip.is_on(cid):
		_side.add_child(UI.muted(tr("The party is on the road on another map."), true))
		_side.add_child(UI.button(tr("Show the journey"), "footprints", func() -> void:
			show_map(str(AtlasTrip.of(cid)["map_id"]))
			set_mode("measure")))
	if AtlasTown.is_town_map(cid, canvas.map_id):
		AtlasStrollPages.travel(self, _side)
		return
	_side.add_child(UI.h3(tr("Measure & travel")))
	if not Atlas.has_scale(m):
		_side.add_child(UI.muted(tr("This map has no scale yet. Draw a distance you know, then the app can measure ways and travel times."), true))
		_side.add_child(UI.button(tr("Set scale …"), "ruler", _start_scale))
		_side.add_child(UI.muted(tr("Without a scale the party can still walk a way you draw."), true))
		if canvas.route.size() >= 2:
			_side.add_child(_tv_toggle())
			_side.add_child(UI.primary(tr("Move the party"), "footprints", travel))
			_side.add_child(UI.button(tr("Delete the way"), "x", func() -> void: canvas.clear_route(), "Flat"))
		else:
			AtlasLandPages.journeys(self, _side)
		return
	if canvas.route.size() < 2:
		_side.add_child(UI.muted(tr("Click point after point along the way. ⌫ removes the last point, Esc the whole way."), true))
		if not AtlasLand.routes_of(cid, canvas.map_id).is_empty():
			_side.add_child(UI.muted(tr("The way follows roads that are near; with ⌥ / Alt a click goes straight on."), true))
	var unit := str(m["unit"])
	var travel: Dictionary = Atlas.state(cid)["travel"]
	_travel_box = UI.vbox([], 8)
	var paces: Array = [[tr("Own value"), "own"]]
	var cur := "own"
	for pc: Array in Atlas.PACES:
		var day := WorldPrefs.pace(cid, str(pc[0]), unit)
		paces.append(["%s (%s)" % [I18n.t(str(pc[1])), WorldPrefs.distance_text(cid, day, unit)], str(pc[0])])
		if absf(day - Atlas.pace(cid, unit)) < 0.01:
			cur = str(pc[0])
	var value := UI.spin(0.1, 100000.0, 0.1, Atlas.pace(cid, unit), func(v: float) -> void:
		travel["pace"] = v
		save_quiet()
		_fill_result())
	value.suffix = unit
	value.visible = cur == "own"
	var pick := UI.option(paces, cur, func(v: Variant) -> void:
		value.visible = str(v) == "own"
		for pc: Array in Atlas.PACES:
			if str(pc[0]) == str(v):
				value.value = WorldPrefs.pace(cid, str(v), unit)
				travel["pace"] = 0.0 if str(v) == "normal" else value.value      # normal follows the world
		save_quiet()
		_fill_result())
	pick.fit_to_longest_item = false
	pick.clip_text = true
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hours := UI.spin(1, 24, 1, Atlas.hours_per_day(cid), func(v: float) -> void:
		travel["hours"] = v
		travel["own_hours"] = true
		save_quiet()
		_fill_result())
	hours.suffix = tr("h")
	_side.add_child(UI.form_row(tr("Per day"), UI.vbox([pick, value], 4), 78))
	_side.add_child(AtlasLandPages.means_row(self, 78, func() -> void:
		canvas.reroute()
		_fill_result()))
	if not AtlasLand.routes_of(cid, canvas.map_id).is_empty():
		_side.add_child(UI.toggle(tr("Use roads"), bool(travel["roads"]), func(on: bool) -> void:
			travel["roads"] = on
			save_quiet()
			canvas.reroute()
			_fill_result()))
	if AtlasVeil.follows_party(m):
		_side.add_child(AtlasPages.sight_row(self, m, 78))
	_side.add_child(UI.form_row(tr("On the road"), hours, 78))
	_side.add_child(_travel_box)
	_fill_result()
	if canvas.route.size() < 2:
		_side.add_child(UI.button(tr("Encounters on the road …"), "swords", set_mode.bind("meet"), "Flat"))
		AtlasLandPages.journeys(self, _side)


## What the measured way means: AtlasLand.plan().
func journey() -> Dictionary:
	return AtlasLand.plan(cid, canvas.map_id, canvas.route)


func _fill_result() -> void:
	UI.clear(_travel_box)
	if canvas.route.size() < 2:
		return
	var m := Atlas.get_map(cid, canvas.map_id)
	var t := journey()
	var big := UI.h2(Atlas.length_text(m, canvas.route, cid))
	big.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_travel_box.add_child(big)
	var days := float(t["days"])
	_travel_box.add_child(UI.muted(tr("%s travel days · %s h on the road") % [Atlas.num(days), Atlas.num(float(t["walk"]) / 60.0)], true))
	if (t["parts"] as Array).size() > 1 or not str(t["parts"][0][2]).is_empty():
		var parts := PackedStringArray()
		for p: Array in t["parts"]:
			if float(p[1]) >= 0.05:
				parts.append("%s %s" % [p[0], Atlas.num(float(p[1]))])
		var l := UI.muted(" · ".join(parts), true)
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.tooltip_text = tr("Travel days in every region and on every route")
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		_travel_box.add_child(l)
	var cal := CampaignSettings.module_on(cid, "calendar")
	if cal:
		_travel_box.add_child(UI.muted(tr("Arrival: %s") % CalendarDef.datetime_text(CampaignCalendar.defn(cid), CampaignCalendar.now(cid) + int(t["total"])), true))
	_travel_box.add_child(_tv_toggle())
	_travel_box.add_child(UI.primary(tr("Start the journey") if cal else tr("Move the party"), "footprints", travel))
	var daily := UI.button(tr("Travel day by day"), "calendar", set_out)
	daily.tooltip_text = tr("Every day with its weather and perhaps an encounter")
	_travel_box.add_child(daily)
	_travel_box.add_child(UI.button(tr("Delete the way"), "x", func() -> void: canvas.clear_route(), "Flat"))


func _tv_toggle() -> Control:
	return UI.toggle(tr("Show the journey to the players"), bool(App.get_setting("atlas_walk_tv", true)), func(on: bool) -> void: App.set_setting("atlas_walk_tv", on))


## The party walks the measured way: the calendar moves on, the marker goes to the end, the maps show the walk.
func travel() -> void:
	if canvas.route.size() < 2:
		return
	var m := Atlas.get_map(cid, canvas.map_id)
	var way := canvas.route.duplicate()
	var t := journey() if Atlas.has_scale(m) else {"total": 0, "days": 0.0}
	var days := float(t["days"]) if Atlas.has_scale(m) else 0.0
	_show_way(way)
	canvas.selected = ""
	set_mode("select")
	_coming = ""
	Atlas.journey(cid, canvas.map_id, way, int(t["total"]), days)
	if int(t["total"]) > 0 and CampaignSettings.module_on(cid, "calendar"):
		_arrival = tr("The party has arrived: %s") % CampaignCalendar.now_text(cid)


## The party (in a town: the part of it chosen there) stands on this map, somewhere else, and is not on the road already.
func can_travel_to(pos: Vector2) -> bool:
	if of_world():
		return false
	if not AtlasTown.is_town_map(cid, canvas.map_id) or AtlasStroll.spot(cid, who).is_empty():
		who = ""
	var party := AtlasStroll.spot(cid, who)
	return str(party.get("map_id", "")) == canvas.map_id and not AtlasTrip.is_on(cid) and Store.v2(party["pos"]).distance_to(pos) > 0.002


## The way from the party to a spot, over the routes where there are some; the GM only has to confirm it.
func travel_to(pos: Vector2) -> void:
	if not can_travel_to(pos):
		return
	var from := Store.v2(AtlasStroll.spot(cid, who)["pos"])
	set_mode("measure")
	canvas.selected = ""
	canvas.stops = PackedVector2Array([from, pos])
	canvas.reroute()


## Leave on the measured way, but day by day.
func set_out() -> void:
	var way := canvas.route.duplicate()
	if not AtlasTrip.set_out(cid, canvas.map_id, way):
		return
	_show_way(way)
	canvas.selected = ""
	canvas.clear_route()
	set_mode("measure")


## The next travel day, or all days until something happens.
func travel_on(effort: float, until_event: bool) -> void:
	var t := AtlasTrip.of(cid)
	if t.is_empty():
		return
	_show_way(AtlasTrip.way(t))
	AtlasTrip.go(cid, effort, until_event)
	if not AtlasTrip.is_on(cid):             # arrived: the journey with all its days
		_coming = ""
		_journey = str((Atlas.state(cid)["journeys"] as Array).back()["id"])
		if CampaignSettings.module_on(cid, "calendar"):
			_arrival = tr("The party has arrived: %s") % CampaignCalendar.now_text(cid)
	_fill_side()


## Play the encounter of a travel day: its scene starts at once; the journey goes on from the same spot later.
func play_encounter(map_id: String, day: Dictionary) -> void:
	var sc := Campaigns.find_scene(str(day["scene_id"])) if not str(day["scene_id"]).is_empty() else {}
	if sc.is_empty():
		sc = AtlasTrip.make_scene(cid, map_id, day)
	if sc.is_empty():
		return
	var section: Variant = (Play.current_handout()["atlas"] as Dictionary).get("section") if is_on_tv() else null
	Play.start_scene(sc)
	if section is Rect2 and not Play.has_map():          # nothing else to see for the players: the world map stays
		AtlasPanel.present(cid, map_id, section)


## Page of a journey of the past ("" = back to the travel page).
func show_journey(id: String) -> void:
	if id.is_empty():
		set_mode("measure")
		return
	_journey = id
	canvas.journey = id
	_fill_side()


## The player display shows a journey: the map when it is not there yet, and a section with the whole way.
func _show_way(way: PackedVector2Array) -> void:
	if bool(App.get_setting("atlas_walk_tv", true)) and (is_on_tv() or Play.is_player_window_open()):
		var here := canvas.shown_frame() if is_on_tv() else Rect2(0, 0, 1, 1)
		if not Array(way).all(func(v: Vector2) -> bool: return here.grow(-0.02 * here.size.x).has_point(v)):
			here = section_around(way)
		if is_on_tv():
			move_frame(here)
		else:
			AtlasPanel.present(cid, canvas.map_id)


## A section of the picture with the whole way in it.
static func section_around(way: PackedVector2Array) -> Rect2:
	var r := Rect2(way[0], Vector2.ZERO)
	for v in way:
		r = r.expand(v)
	return Rect2(r.get_center() - Vector2(0.15, 0.15), Vector2(0.3, 0.3)).merge(r.grow(0.06)).intersection(Rect2(0, 0, 1, 1))


## Swatches and an own colour for a place or a region.
func color_row(p: Dictionary, tag: String) -> Control:
	var colors := UI.hbox([], 6)
	for c: String in Atlas.COLORS:
		var b := Button.new()
		b.custom_minimum_size = UI.sv(24, 24)
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		for st: String in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(st, AppTheme.sb(Color(c), 12, AppTheme.TEXT if c == str(p["color"]) else AppTheme.BORDER, 2 if c == str(p["color"]) else 1, 0, 0))
		b.pressed.connect(func() -> void:
			p["color"] = c
			Atlas.save(cid))
		colors.add_child(b)
	var own := UI.color_button(str(p["color"]), func(c: String) -> void:
		p["color"] = c
		save_quiet(tag)
		canvas.queue_redraw())
	own.custom_minimum_size = UI.sv(34, 24)
	own.tooltip_text = tr("Own colour")
	colors.add_child(own)
	return colors
