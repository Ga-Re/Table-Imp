extends SeTool
## Weather at the start (W): what the scene begins with in play (scene.json "weather", WeatherStart): automatic, like the
## calendar, a kind of its own or none, and the values that are fixed. Everything not fixed stays automatic. Play reads it
## at the first start and after "Reset scene"; the weather itself is not drawn here. Every change is one undo step.
##
## On the map (source calendar or scene): mist at single places (button "Place on the map" + click; drag: move, right click:
## remove) and the openings of the level (click: open / shut).
##
## Public (tests): start() -> Dictionary, set_source(s), set_kind(k), set_value(key, v), auto_value(key), add_mist(pos),
## remove_mist(i), move_mist(i, pos), openings() -> [{id, center}], set_open(id, on).

const LABELS := {
	"auto": ["Automatic##weather", "Maps under the open sky that know what lies inside follow the calendar, all others start without weather"],
	"calendar": ["Follows the calendar", "Kind, wind, temperature and time of day come from the campaign calendar"],
	"scene": ["Only this scene", "You choose the weather here. The calendar stays as it is."],
	"off": ["Off##weather", "No weather on this map"],
}
const NAMES := {"power": "Strength", "wind": "Wind##speed", "direction": "Wind direction", "hour": "Time of day",
	"temperature": "Temperature", "pack": "Snow cover", "wetness": "Wet ground", "cloud": "Clouds##weather"}
const COL_OPENING := Color("#9ec9ff")

var _placing := false
var _radius := 2.9
var _style := "haze"
var _drag := -1
var _drag_pos := Vector2.ZERO
var _cur := Vector2.INF
var _found := {}          # openings of the level shown last: {sig, list}


func panel_info() -> String:
	return I18n.t("Weather this scene begins with in play. While you play you change it in the tab “Weather”.")


func hint() -> String:
	if _placing:
		return I18n.t("Click the place for the mist · Esc: cancel")
	return I18n.t("Weather at the start – counts from the first start on and after “Reset scene” · it is not drawn here · Esc: done")


func chip() -> Dictionary:
	if _placing:
		return {"title": I18n.t("Weather at the start"), "text": I18n.t("Click the place for the mist · Esc: cancel"), "color": COL_STATE}
	return {"title": I18n.t("Weather at the start"), "text": WeatherStart.text(start()), "color": COL_STATE}


# a slider lives on while it is dragged; every other edit and undo build the panel anew anyway
func panel_follows_doc() -> bool:
	return false


func start() -> Dictionary:
	return WeatherStart.clean(rec().get("weather"))

# ================================================================ operations

func _write(d: Dictionary, quiet_key: String = "") -> void:
	var fn := func(r: Dictionary) -> void: r["weather"] = WeatherStart.clean(d)
	if quiet_key.is_empty():
		se().edit_record(I18n.t("Weather at the start"), fn)
	else:
		se().edit_record_quiet(I18n.t("Weather at the start"), fn, "weather:" + quiet_key)


func set_source(s: String) -> void:
	var d := start()
	d["source"] = s
	_write(d)


func set_kind(kind: String) -> void:
	var d := start()
	d["source"] = "scene"
	d["kind"] = kind
	_write(d)


## quiet: the slider stays while it is dragged.
func set_value(key: String, v: float, quiet: bool = false) -> void:
	var d := start()
	if WeatherStart.VALUES.has(key) and WeatherStart.source_of(d) in ["calendar", "scene"]:
		d[key] = v
		_write(d, key if quiet else "")


func auto_value(key: String) -> void:
	var d := start()
	d.erase(key)
	_write(d)


# ================================================================ mist and openings

func _map_on() -> bool:
	return WeatherStart.source_of(start()) in ["calendar", "scene"]


func _here() -> String:
	return MapLevels.active_id(doc())


func _mists_here() -> Array[int]:
	var out: Array[int] = []
	var list: Array = start().get("mists", [])
	for i in list.size():
		if str(list[i]["level"]) == _here():
			out.append(i)
	return out


func add_mist(pos: Vector2) -> void:
	var d := start()
	if not _map_on():
		return
	var list: Array = d.get("mists", [])
	var here := _mists_here()
	if here.size() >= WeatherClimate.MAX_SOURCES:
		list.remove_at(here[0])
	list.append({"level": _here(), "pos": Store.arr(pos), "radius": _radius, "style": _style})
	d["mists"] = list
	_write(d)


func remove_mist(i: int) -> void:
	var d := start()
	(d.get("mists", []) as Array).remove_at(i)
	_write(d)


func move_mist(i: int, pos: Vector2) -> void:
	var d := start()
	d["mists"][i]["pos"] = Store.arr(pos)
	_write(d)


## Openings ("Breakthrough" of "Prepare map") of the level shown, with the ids Play uses.
func openings() -> Array:
	var data := MapLevels.data_of(doc(), _here())
	var ranks := MapLayers.rank_map(doc().get("layers", []))
	var images: Array = (data.get("images", []) as Array).filter(func(i: Variant) -> bool: return i is Dictionary)
	var sig := str(hash([_here(), images, images.map(func(i: Dictionary) -> Variant: return Library.get_item(str(i.get("asset_id", ""))).get("meta", {}).get("prep"))]))
	if _found.get("sig") == sig:
		return _found["list"]
	var pics := []
	for n in images.size():
		var item := Library.get_item(str(images[n].get("asset_id", "")))
		var natural := MapPrep.orig_size(item)
		if not item.is_empty() and natural.x > 0.0 and MapPrep.has_prep(item):
			pics.append({"id": str(images[n].get("id", "")), "mask": MapPrep.load_mask(str(images[n]["asset_id"])), "xform": MapFit.xform(images[n], natural),
				"size": natural, "rank": float(ranks.get(str(images[n].get("layer", "ground")), 0.0)) * 1000.0 + n})
	pics.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["rank"] < b["rank"])
	_found = {"sig": sig, "list": WeatherMask.places(view.get_map_size(), pics) if not pics.is_empty() else []}
	return _found["list"]


func is_open(id: String) -> bool:
	return not (start().get("closed", []) as Array).has(id)


func set_open(id: String, on: bool) -> void:
	var d := start()
	if not _map_on():
		return
	var shut: Array = d.get("closed", [])
	shut.erase(id)
	if not on:
		shut.append(id)
	d["closed"] = shut
	_write(d)


func _mist_at(p: Vector2) -> int:
	var here := _mists_here()
	var list: Array = start().get("mists", [])
	here.reverse()
	for i in here:
		if Store.v2(list[i]["pos"]).distance_to(p) <= _grab():
			return i
	return -1


func _opening_at(p: Vector2) -> String:
	for o: Dictionary in openings():
		if (o["center"] as Vector2).distance_to(p) <= _grab():
			return o["id"]
	return ""


func _grab() -> float:
	return maxf(cell() * 0.45, 12.0 * px())


func _place(on: bool) -> void:
	_placing = on
	ed.refresh_hint()
	redraw()


func on_press(p: Vector2, _m: Dictionary) -> void:
	if not _map_on():
		return
	if _placing:
		_place(false)
		add_mist(p)
		return
	_drag = _mist_at(p)
	_drag_pos = p
	if _drag < 0 and not _opening_at(p).is_empty():
		set_open(_opening_at(p), not is_open(_opening_at(p)))


func on_move(p: Vector2, _m: Dictionary) -> void:
	_cur = p
	if _drag >= 0:
		_drag_pos = p
	if _drag >= 0 or _placing:
		redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	var i := _drag
	_drag = -1
	if i >= 0 and Store.v2(start()["mists"][i]["pos"]).distance_to(_drag_pos) > _grab() * 0.25:
		move_mist(i, _drag_pos)
	redraw()


func on_right_click(p: Vector2, _m: Dictionary) -> bool:
	if _placing:
		_place(false)
		return true
	var i := _mist_at(p) if _map_on() else -1
	if i >= 0:
		remove_mist(i)
	return i >= 0


func cancel() -> bool:
	if _drag < 0 and not _placing:
		return false
	_drag = -1
	_place(false)
	return true


func draw(ci: MapDrawNode) -> void:
	if not _map_on() or view.is_player_preview():
		return
	var list := openings()
	for i in list.size():
		var on := is_open(list[i]["id"])
		_mark(ci, list[i]["center"], COL_OPENING, "%s · %s" % [I18n.tf("Opening %d", [i + 1]), I18n.t("open##weather") if on else I18n.t("closed##weather")], on)
	var mists: Array = start().get("mists", [])
	for i in _mists_here():
		_mist(ci, _drag_pos if i == _drag else Store.v2(mists[i]["pos"]), mists[i]["radius"], mists[i]["style"])
	if _placing and _cur != Vector2.INF:
		_mist(ci, _cur, _radius, _style)


func _mist(ci: MapDrawNode, at: Vector2, radius: float, style: String) -> void:
	var c: Color = PlayWeatherPanel.MIST_COLORS[style]
	ci.draw_circle(at, radius * cell(), Color(c, 0.14))
	ci.draw_arc(at, radius * cell(), 0.0, TAU, 64, Color(c, 0.8), 1.6 * px(), true)
	_mark(ci, at, c, I18n.t(str(WeatherClimate.MIST_LABELS[style])), true)


func _mark(ci: MapDrawNode, at: Vector2, c: Color, text: String, full: bool) -> void:
	ci.draw_circle(at, 7.0 * px(), Color(0, 0, 0, 0.55))
	if full:
		ci.draw_circle(at, 5.0 * px(), c)
	ci.draw_arc(at, 6.0 * px(), 0.0, TAU, 24, c, 1.6 * px(), true)
	draw_label(ci, at, text, c.lightened(0.3))


func _map_sections(box: VBoxContainer) -> void:
	var s := section(box, I18n.t("Mist at single places"), str(_mists_here().size()))
	s.name = "WeatherMists"
	note(s, I18n.t("Clouds of mist on this level, in any weather, also inside. On the map: drag one to move it, right click to remove it."))
	var group := ButtonGroup.new()
	var flow := UI.flow([], 6)
	for id in WeatherClimate.MIST_STYLES:
		flow.add_child(_chip(I18n.t(str(WeatherClimate.MIST_LABELS[id])), group, id == _style, func() -> void: _style = id))
	s.add_child(flow)
	var r: Array = WeatherKinds.RANGES["mist_radius"]
	var size_text := UI.label("", "")
	size_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var title := UI.label(I18n.t("Radius"), "")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var show := func() -> void: size_text.text = I18n.tf("%s cells", [PlayWeatherPanel._number(_radius)])
	var sl := UI.slider(ceilf(r[0] / WeatherKinds.CELL * 10.0) / 10.0, snappedf(r[1] / WeatherKinds.CELL, 0.1), 0.1, _radius, func(v: float) -> void:
		_radius = v
		show.call())
	sl.scrollable = false
	show.call()
	s.add_child(UI.vbox([UI.hbox([title, size_text], 6), sl], 2))
	var place := UI.button(I18n.t("Place on the map##mist"), "map-pin", func() -> void: _place(true))
	place.name = "PlaceMist"
	s.add_child(UI.flow([place], 6))
	var list: Array = start().get("mists", [])
	var here := _mists_here()
	for n in here.size():
		var i := here[n]
		var at := Store.v2(list[i]["pos"])
		var rm := UI.icon_button("x", I18n.t("Remove"), func() -> void: remove_mist(i), 14)
		rm.name = "RemoveMist_%d" % (n + 1)
		row(s, "cloud-fog", I18n.t(str(WeatherClimate.MIST_LABELS[list[i]["style"]])), I18n.tf("%s cells", [PlayWeatherPanel._number(float(list[i]["radius"]))]),
			[UI.icon_button("crosshair", I18n.t("Show##map"), func() -> void: view.center_on(at), 14), rm], PlayWeatherPanel.MIST_COLORS[list[i]["style"]])
	var holes := openings()
	if holes.is_empty():
		return
	var s2 := section(box, I18n.t("Openings"), str(holes.size()))
	s2.name = "WeatherOpenings"
	note(s2, I18n.t("Rain, snow and light fall through an open hole. A click on its mark on the map opens or closes it too."))
	for i in holes.size():
		var id := str(holes[i]["id"])
		var center: Vector2 = holes[i]["center"]
		var on := UI.toggle(I18n.tf("Opening %d", [i + 1]), is_open(id), func(v: bool) -> void: set_open(id, v))
		on.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		on.name = "Opening_%d" % (i + 1)
		s2.add_child(UI.hbox([UI.expand(on, true, false), UI.icon_button("crosshair", I18n.t("Show##map"), func() -> void: view.center_on(center), 14)], 6))

# ================================================================ what the automatic start does

func _calendar_ok() -> bool:
	var cid := str(se().scene.scene.get("campaign_id", ""))
	return not cid.is_empty() and not Campaigns.get_campaign(cid).is_empty() and CampaignSettings.module_on(cid, "weather")


# the level the party starts on: its start point, else its tokens, else the level the map opens with (not the one the
# editor shows right now)
func _level() -> String:
	var ids := MapLevels.ids(doc())
	var sp: Variant = rec().get("start_points")
	if sp is Array and not (sp as Array).is_empty() and sp[0] is Dictionary:
		var lid := str((sp[0] as Dictionary).get("level", ""))
		return lid if ids.has(lid) else (ids[0] if not ids.is_empty() else "")
	for e: Dictionary in MapLevels.all_tokens(doc()):
		var t: Dictionary = e["token"]
		if str(t.get("kind", "")) in ["pc", "marker"] and not bool(t.get("hidden", false)):
			return str(e["level"])
	var opens := MapLevels.active_id(se().scene.base)
	return opens if ids.has(opens) else MapLevels.active_id(doc())


func _open_sky() -> bool:
	return bool(MapLevels.find(doc(), _level()).get("outdoor", true))


func _has_zones() -> bool:
	for img: Variant in MapLevels.data_of(doc(), _level()).get("images", []):
		if img is Dictionary and MapPrep.has_prep(Library.get_item(str(img.get("asset_id", "")))) and MapPrep.load_mask(str(img["asset_id"])) != null:
			return true
	return false


func _explain(source: String) -> String:
	match source:
		"off":
			return I18n.t("The scene starts without weather, also if the campaign has some.")
		"auto":
			if not _calendar_ok():
				return I18n.t("Starts without weather: this campaign does not use the weather of the calendar.")
			if not _open_sky():
				return I18n.t("Starts without weather: the party's level is not under the open sky.")
			if not _has_zones():
				return I18n.t("Starts without weather: this map does not know what lies inside. Choose another source to start with weather.")
			return I18n.t("Starts with the weather of the campaign calendar.")
	if source == "calendar" and not _calendar_ok():
		return I18n.t("Starts without weather: this campaign does not use the weather of the calendar.")
	if not _open_sky():
		return I18n.t("The party's level is not under the open sky: weather gets there only through openings.")
	if not _has_zones():
		return I18n.t("This map does not know yet what lies inside: the weather covers everything.")
	return I18n.t("Outside it rains, snows and blows; rooms stay dry.")

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	var d := start()
	var source := WeatherStart.source_of(d)
	var s1 := section(box, I18n.t("Where the weather comes from"))
	var group := ButtonGroup.new()
	var flow := UI.flow([], 6)
	flow.name = "WeatherSource"
	for s in WeatherStart.SOURCES:
		var b := _chip(I18n.t(str(LABELS[s][0])), group, s == source, func() -> void: set_source(s))
		b.tooltip_text = I18n.t(str(LABELS[s][1]))
		b.disabled = s == "calendar" and s != source and not _calendar_ok()
		b.name = "Source_" + s
		flow.add_child(b)
	s1.add_child(flow)
	note(s1, _explain(source)).name = "WeatherWhy"
	if source == "scene":
		var s2 := section(box, I18n.t("Kind##weather"))
		var kinds := UI.flow([], 6)
		var kind_group := ButtonGroup.new()
		for k in WeatherKinds.KINDS:
			var b := _chip(WeatherKinds.label(k), kind_group, k == d["kind"], func() -> void: set_kind(k))
			b.icon = UI.icon(WeatherKinds.icon(k), 16)
			b.name = "Kind_" + k
			kinds.add_child(b)
		s2.add_child(kinds)
	if source in ["scene", "calendar"]:
		var s3 := section(box, I18n.t("Fixed at the start"))
		note(s3, I18n.t("Move a slider to fix a value; everything else is automatic."))
		for key in WeatherStart.VALUES:
			if key != "power" or source == "scene":
				s3.add_child(_direction(d) if key == "direction" else _slider(key, d))
		_map_sections(box)
	if FileAccess.file_exists(Campaigns.scene_dir(se().scene.scene).path_join("state.json")):
		note(box, I18n.t("This scene has already been played. Its weather goes on as it is; what you set here counts again after “Reset scene” in play.")).name = "WeatherPlayed"


func _chip(text: String, group: ButtonGroup, on: bool, act: Callable) -> Button:
	var b := UI.chip(text, on)
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.button_group = group
	b.pressed.connect(act)
	return b


func _head(key: String, fixed: bool, value: String) -> HBoxContainer:
	var title := UI.label(I18n.t(str(NAMES[key])), "")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var back := UI.icon_button("rotate-ccw", I18n.t("Back to automatic"), func() -> void: auto_value(key), 14)
	back.name = "Auto_" + key
	back.visible = fixed and key != "power"
	var l := UI.label(value, "" if fixed else "Muted")
	l.name = "Text_" + key
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return UI.hbox([title, back, l], 6)


# what the slider shows while the value is automatic
func _automatic(key: String, d: Dictionary) -> float:
	if d.has("kind"):
		match key:
			"wind": return float(WeatherKinds.preset(d["kind"])["wind"])
			"temperature": return float(WeatherKinds.TEMPS[d["kind"]])
			"cloud": return float(WeatherKinds.preset(d["kind"])["cloud"])
	return WeatherKinds.range_default(key)


func _slider(key: String, d: Dictionary) -> VBoxContainer:
	var fixed := d.has(key) or key == "power"
	var r: Array = WeatherKinds.RANGES[key]
	var head := _head(key, fixed, _text(key, float(d.get(key, r[3]))) if fixed else I18n.t("automatic##weather"))
	var sl := UI.slider(r[0], r[1], r[2], float(d.get(key, _automatic(key, d))), func(v: float) -> void:
		set_value(key, v, true)
		var l := head.get_node("Text_" + key) as Label
		l.text = _text(key, v)
		l.theme_type_variation = ""
		(head.get_node("Auto_" + key) as Control).visible = key != "power")
	sl.name = "Value_" + key
	sl.scrollable = false          # the wheel scrolls the panel
	return UI.vbox([head, sl], 2)


func _direction(d: Dictionary) -> VBoxContainer:
	var items: Array = [[I18n.t("automatic##weather"), -1.0]]
	for dir: Array in PlayWeatherPanel.DIRECTIONS:
		items.append([I18n.t(str(dir[2])), dir[0]])
	var fixed := d.has("direction")
	var o := UI.option(items, fposmod(float(d["direction"]), 360.0) if fixed else -1.0, func(v: Variant) -> void:
		if float(v) < 0.0:
			auto_value("direction")
		else:
			set_value("direction", float(v)))
	o.name = "Value_direction"
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var head := _head("direction", false, "")
	return UI.vbox([head, o], 2)


func _text(key: String, v: float) -> String:
	match key:
		"wind": return "%d km/h" % roundi(v)
		"hour": return CalendarDef.time_text(roundi(v * 60.0))
		"temperature":
			return CalendarWeather.temp_text(v, str(CampaignCalendar.read_state(str(se().scene.scene.get("campaign_id", ""))).get("temp_unit", "C")))
	return "%d %%" % roundi(v * 100.0)
