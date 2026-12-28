class_name AtlasNestBar
extends VBoxContainer
## Above the world maps: the way down to the map shown ("Aldor › Northmark › Icefurt"), its levels as tabs, and the question
## whether to open the map of what the GM has zoomed into (WorldPrefs map_look.dive: "ask" | "auto" | "off").

const DIVE := [["ask", "Ask first"], ["auto", "Open at once"], ["off", "Never"]]

var panel: AtlasPanel
var _path: HFlowContainer
var _levels: HFlowContainer
var _ask: PanelContainer                 # floats over the map
var _asked := ""                         # what it asks about ("" = nothing, "^" = back to the larger map)
var _door: Array = []                    # [who, map] while it asks at the door of a town
var _no := ""                            # the GM said no to this one


func setup(p: AtlasPanel) -> void:
	panel = p
	name = "NestBar"
	add_theme_constant_override("separation", UI.s(4))
	_path = UI.flow([], 2)
	_path.name = "Path"
	_levels = UI.flow([], 4)
	_levels.name = "Levels"
	add_child(_path)
	add_child(_levels)
	panel.canvas.zoomed_into.connect(_on_zoomed)
	panel.canvas.zoomed_out.connect(func() -> void:
		if not AtlasNest.owner(panel.cid, panel.canvas.map_id).is_empty():
			_on_zoomed("^"))


func follow() -> void:
	var cid := panel.cid
	var here := panel.canvas.map_id
	UI.clear(_path)
	UI.clear(_levels)
	var way := AtlasNest.path(cid, here)
	_path.visible = way.size() > 1
	if way.size() > 1:
		for i in way.size():
			var e: Dictionary = way[i]
			if i > 0:
				var arrow := UI.icon_rect("chevron-right", 13, AppTheme.FAINT)
				arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				_path.add_child(arrow)
			var b := UI.button(str(e["title"]), "", func() -> void: _go(way, i), "Flat", tr("Show this map") if i < way.size() - 1 else tr("You are here"))
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			b.name = "Step%d" % i
			b.disabled = i == way.size() - 1
			_path.add_child(b)
	var up := AtlasNest.owner(cid, here)
	var state := AtlasNews.at(cid, str(up.get("page_id", ""))) if way.size() > 1 else {}
	if not state.is_empty():
		var s := AtlasNews.info(str(state["key"]))
		var b := UI.button(AtlasNews.text(cid, state), str(s[2]), panel.set_mode.bind("town"), "Flat", I18n.t(str(s[7])))
		b.name = "State"
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.add_theme_color_override("font_color", Color(str(s[3])))
		_path.add_child(b)
	var all := AtlasNest.maps_of(cid, up) if not up.is_empty() else []
	_levels.visible = all.size() > 1
	if all.size() > 1:
		var group := ButtonGroup.new()
		for l: Dictionary in all:
			var id := str(l["map_id"])
			var b := UI.chip(level_name(cid, up, l), id == here)
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			b.button_group = group
			b.pressed.connect(func() -> void: panel.show_map(id))
			_levels.add_child(b)
	if _door.is_empty() or str(_door[1]) != here or AtlasStroll.door(cid, str(_door[0])).is_empty():
		_hide()


static func level_name(cid: String, up: Dictionary, l: Dictionary) -> String:
	if not str(l["name"]).is_empty():
		return str(l["name"])
	return str(up["name"]) if str(up.get("submap_id", "")) == str(l["map_id"]) else str(Atlas.get_map(cid, str(l["map_id"])).get("name", ""))


## A step of the way: the larger map with what we came from in its middle.
func _go(way: Array, i: int) -> void:
	if i < way.size() - 1:
		panel.show_thing(str(way[i + 1]["thing"]))

# ================================================================ zooming

func _on_zoomed(id: String) -> void:
	if not _door.is_empty():
		return
	if id != _no:
		_no = ""
	if id.is_empty() or id == _no:
		_hide()
		return
	if id == _asked or panel._page() != "select" or not panel.is_visible_in_tree():
		return
	match str(WorldPrefs.of(panel.cid, "map_look")["dive"]):
		"off":
			return
		"auto":
			_open.call_deferred(id)
			return
	_hide()
	_asked = id
	var up := id == "^"
	var what := AtlasNest.owner(panel.cid, panel.canvas.map_id) if up else AtlasNest.thing(panel.cid, id)
	var way := AtlasNest.path(panel.cid, panel.canvas.map_id)
	var text := UI.label(tr("Back to “%s”?") % str(way[way.size() - 2]["title"]) if up and way.size() > 1 else tr("Open the map of “%s”?") % str(what.get("name", "")))
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var yes := UI.primary(tr("Back##map") if up else tr("Open"), "arrow-up" if up else "map", func() -> void: _open(id))
	yes.name = "DiveYes"
	var no := UI.icon_button("x", tr("Stay here"), func() -> void:
		_no = id
		_hide(), 15)
	no.name = "DiveNo"
	var more := UI.icon_button("settings", tr("When you zoom into a place or region with a map of its own"), _menu, 15)
	_ask = UI.panel(UI.hbox([text, yes, more, no], 8), "Toast")
	_ask.name = "DiveAsk"
	panel._stage.add_child(_ask)
	_place.call_deferred()


## The party (or a group) has come to a town that has a map: where does it go in?
func ask_door(who: String) -> void:
	var town := AtlasStroll.door(panel.cid, who)
	if town.is_empty() or not panel.is_visible_in_tree() or str(town["map_id"]) != panel.canvas.map_id or str(WorldPrefs.of(panel.cid, "map_look")["door"]) == "off":
		return
	_hide()
	_door = [who, panel.canvas.map_id]
	var text := UI.label(I18n.t("%s: into “%s”?") % [AtlasStroll.title(panel.cid, who), town["name"]])
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var ways := AtlasStrollPages.entrances(panel, town, who)
	ways.custom_minimum_size.x = UI.s(360)
	var never := UI.icon_button("settings", tr("When the party comes to a town with a map of its own"), func() -> void:
		UI.context_menu(self, [[tr("Do not ask any more"), "", func() -> void:
			WorldPrefs.put(WorldPrefs.world_for(panel.cid), "map_look", {"door": "off"})
			_hide()]]), 15)
	var no := UI.icon_button("x", tr("Stay outside"), _hide, 15)
	no.name = "DoorNo"
	_ask = UI.panel(UI.vbox([UI.hbox([text, UI.spacer(), never, no], 8), ways], 6), "Toast")
	_ask.name = "DoorAsk"
	panel._stage.add_child(_ask)
	_place.call_deferred()


func _place() -> void:
	if _ask != null and is_instance_valid(_ask):
		_ask.reset_size()
		_ask.position = Vector2(maxf(UI.s(8), (panel.canvas._area().x - _ask.size.x) * 0.5), panel._stage.size.y - _ask.size.y - UI.s(16))


## "Not before the zoom of now" for what is being asked about, and the settings page with the exact values.
func _menu() -> void:
	var now := str(WorldPrefs.of(panel.cid, "map_look")["dive"])
	var wid := WorldPrefs.world_for(panel.cid)
	var more: Array = [null]
	if _asked != "^" and not _asked.is_empty():
		more.append([tr("Only from this zoom on"), "zoom-in", set_from_here.bind(_asked)])
	more.append([tr("Set the distance …"), "settings", func() -> void: WorldWindow.open({"world_id": wid, "group": "mapview"})])
	UI.context_menu(self, DIVE.map(func(d: Array) -> Array:
		return [tr(str(d[1])), "", func() -> void:
			WorldPrefs.put(WorldPrefs.world_for(panel.cid), "map_look", {"dive": str(d[0])})
			if str(d[0]) == "off":
				_hide(), {"radio": true, "checked": now == str(d[0])}]) + more)


## Places (or regions) open from the zoom the map has now.
func set_from_here(id: String) -> void:
	var cv := panel.canvas
	var r := AtlasLand.get_shape(panel.cid, id)
	WorldPrefs.put(WorldPrefs.world_for(panel.cid), "map_look", {"dive_fill": clampf(AtlasNest.fills(r, cv.visible_section()), 0.2, 1.0)} if AtlasLand.is_region(r) \
		else {"dive_at": clampf(cv._zoom, 1.1, AtlasCanvas.MAX_ZOOM)})


func _open(id: String) -> void:
	_hide()
	if id == "^":
		panel._go_up()
	else:
		panel.open_map_of(id)


func _hide() -> void:
	_asked = ""
	_door = []
	if _ask != null and is_instance_valid(_ask):
		_ask.name = "Gone"
		_ask.queue_free()
	_ask = null

# ================================================================ cards

## "Own map" on the card of a place or region.
static func section(p: AtlasPanel, thing: Dictionary) -> Control:
	var cid := p.cid
	var id := str(thing["id"])
	var locked := WorldPrefs.locked_for(cid)
	var rows := UI.vbox([], 2)
	rows.name = "OwnMaps"
	var all := AtlasNest.maps_of(cid, thing)
	for l: Dictionary in all:
		var map_id := str(l["map_id"])
		var title := level_name(cid, thing, l)
		var b := UI.button(title, "map", p.show_map.bind(map_id), "Flat", I18n.t("Open this map"))
		b.name = "Open_" + map_id.validate_node_name()
		AtlasTray._flat(b)
		var line: Array = [b]
		if not p.of_world() and str(WorldPrefs.of(cid, "players")["maps"]).is_empty():
			var open := bool(Atlas.get_map(cid, map_id)["phones"])
			var eye := UI.icon_button("eye" if open else "eye-off", (I18n.t("The players can open this map on their phones.") if open else I18n.t("The players cannot open this map.")) + "\n" + I18n.t("Click to change"), func() -> void:
				Atlas.get_map(cid, map_id)["phones"] = not open
				Atlas.save(cid), 14)
			eye.name = "Phones_" + map_id.validate_node_name()
			line.append(eye)
		if not locked:
			line.append(UI.icon_button("pencil", I18n.t("Name of this level"), func() -> void:
				UI.prompt(p, I18n.t("Level##map"), I18n.t("Name"), title, func(t: String) -> void: AtlasNest.rename_level(cid, id, map_id, t)), 14))
			line.append(UI.icon_button("x", I18n.t("Take this map away from here (the map itself stays)"), func() -> void: AtlasNest.unlink(cid, id, map_id), 14))
		rows.add_child(UI.hbox(line, 2))
	if locked:
		if all.is_empty():
			rows.add_child(UI.muted(I18n.t("No map of its own"), true))
		return UI.section(I18n.t("Own map"), rows)
	var done := func(it: Dictionary) -> void:
		if not it.is_empty():
			_named(p, id, func(level: String) -> void:
				var m := Atlas.add_map(cid, str(it["id"]), level if not level.is_empty() else str(AtlasNest.thing(cid, id).get("name", "")))
				AtlasNest.add_map(cid, id, str(m["id"]), level))
	var add := UI.button(I18n.t("Add a map …") if all.is_empty() else I18n.t("Another level …"), "plus", func() -> void: AssetPicker.pick_map(p, done, I18n.t("Choose map")), "Flat",
		I18n.t("The picture of the town, the country or the taproom. Places you mark on it lie in “%s”.") % str(thing["name"]))
	add.name = "AddMap"
	AssetPicker.drop_on(add, {"kind": "map"}, done)
	var line: Array = [add]
	var above := AtlasNest.path(cid, str(thing["map_id"])).map(func(e: Dictionary) -> String: return e["map_id"])
	var free := Atlas.maps(cid).filter(func(m: Dictionary) -> bool: return not above.has(str(m["id"])) and AtlasNest.owner(cid, str(m["id"])).is_empty())
	if not free.is_empty():
		var items := free.map(func(m: Dictionary) -> Array:
			return [str(m["name"]), "map", _named.bind(p, id, func(level: String) -> void: AtlasNest.add_map(cid, id, str(m["id"]), level))])
		var have := UI.button(I18n.t("One of the maps …"), "layers", func() -> void: UI.context_menu(p, items), "Flat", I18n.t("A map of this world that does not belong to a place yet"))
		have.name = "HaveMap"
		line.append(have)
	line.append_array(AtlasBuildPages.buttons(p, thing))
	rows.add_child(UI.flow(line, 2))
	return UI.section(I18n.t("Own map"), rows)


## The first map needs no name; another one is a level and asks for it. then.call(name).
static func _named(p: AtlasPanel, id: String, then: Callable) -> void:
	var t := AtlasNest.thing(p.cid, id)
	if t.is_empty() or p._refused():
		return
	if AtlasNest.maps_of(p.cid, t).is_empty():
		then.call("")
		return
	UI.prompt(p, I18n.t("Another level"), I18n.t("Name (cellar, sewers, upper town …)"), I18n.t("Level %d##map") % (AtlasNest.maps_of(p.cid, t).size() + 1), func(s: String) -> void: then.call(s.strip_edges()))
