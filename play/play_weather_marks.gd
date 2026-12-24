class_name PlayWeatherMarks
extends Control
## Openings and drifting mist of the shown level as pills on the GM's map, while the tab "Weather" is open.
## Opening: click = open / close, right click = kind of the hole. Mist: drag = move, click = menu (style, remove).
##
## GM only by construction, like PlayPassages: a Control on the GM's MapView in screen pixels, no node of the map's world.
## The player display, the TV's level view, the loupe, the player preview and exports never have it.
##
##   shown = true / false (the tab)        press / motion / release / menu / hover_at (PlayTools; true = it was for a pill)
##   pill(key) -> Rect2                    key: "opening:<number from 0>" | "mist:<number from 0>"

const R := 13.0
const LABEL_MAX := 170.0
const DRAG := 5.0

var view: MapView
## Stairs, ladders … of the same map: no pill under them.
var passages: PlayPassages
var shown := false:
	set(on):
		if on != shown:
			shown = on
			visible = on
			touch()
var hovered := "":
	set(key):
		if key != hovered:
			hovered = key
			queue_redraw()

var _p := {}                # key -> {kind, index, at (screen), rect, disc, label, on, icon, area: Rect2 (map) | radius (map px)}
var _dirty := false
var _held := ""
var _from := Vector2.ZERO
var _to := Vector2.INF      # screen place of a mist that is being moved
var _tip := false


func setup(p_view: MapView, p_passages: PlayPassages) -> void:
	view = p_view
	passages = p_passages
	name = "WeatherMarks"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	view.add_child(self)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.view_changed.connect(touch)
	view.level_changed.connect(func(_l: String) -> void: touch())
	resized.connect(touch)
	passages.arranged.connect(touch)
	Play.weather.changed.connect(touch)
	Play.weather.openings_changed.connect(touch)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		touch()


func touch() -> void:
	if _dirty or view == null:
		return
	_dirty = true
	(func() -> void:
		_dirty = false
		_layout()).call_deferred()


func hit(screen: Vector2) -> String:
	if not is_visible_in_tree():
		return ""
	for key: String in _p:
		if (_p[key]["rect"] as Rect2).has_point(screen):
			return key
	return ""


func pill(key: String) -> Rect2:
	return _p[key]["rect"] if _p.has(key) else Rect2()


func hover_at(screen: Vector2) -> bool:
	hovered = hit(screen)
	if not hovered.is_empty():
		view.tooltip_text = _tooltip(_p[hovered])
	elif _tip:
		view.tooltip_text = ""
	_tip = not hovered.is_empty()
	return _tip


func press(screen: Vector2) -> bool:
	var key := hit(screen)
	if key.is_empty():
		return false
	if _p[key]["kind"] == "opening":
		var o := _opening(int(_p[key]["index"]))
		if not o.is_empty():
			Play.weather.set_opening(str(o["id"]), not bool(o["open"]))
		return true
	_held = key
	_from = screen
	_to = Vector2.INF
	return true


func is_held() -> bool:
	return not _held.is_empty()


func motion(screen: Vector2) -> void:
	if _to != Vector2.INF or screen.distance_to(_from) > UI.s(DRAG):
		_to = screen
		queue_redraw()


func release(screen: Vector2) -> bool:
	if _held.is_empty():
		return false
	var key := _held
	var moved := _to != Vector2.INF
	drop()
	if not _p.has(key):
		return true
	if moved:
		var size := view.get_map_size()
		Play.weather.change_mist(int(_p[key]["index"]), {"pos": view.screen_to_map(_p[key]["at"] + screen - _from).clamp(Vector2.ZERO, size)})
	else:
		_mist_menu(int(_p[key]["index"]))
	return true


## A move is given up (Esc).
func drop() -> void:
	_held = ""
	_to = Vector2.INF
	queue_redraw()


## Right click.
func menu(screen: Vector2) -> bool:
	var key := hit(screen)
	if key.is_empty():
		return false
	if _p[key]["kind"] == "opening":
		_opening_menu(int(_p[key]["index"]))
	else:
		_mist_menu(int(_p[key]["index"]))
	return true


func _opening(i: int) -> Dictionary:
	var list := Play.weather.openings()
	return list[i] if i < list.size() else {}


func _opening_menu(i: int) -> void:
	var o := _opening(i)
	if o.is_empty():
		return
	var id := str(o["id"])
	var w := Play.weather
	var own := str(w.roles.get(id, ""))
	var rows: Array = [[I18n.t("Open##hole"), "cloud-rain", func() -> void: w.set_opening(id, not bool(o["open"])), bool(o["open"])], null]
	for r: Array in [["", I18n.t("Detected: hole above") if o["auto_role"] == "ceiling" else I18n.t("Detected: hole in the floor")],
			["ceiling", I18n.t("Hole above")], ["floor", I18n.t("Hole in the floor")]]:
		rows.append([r[1], "", func() -> void: w.set_opening_role(id, r[0]), {"checked": own == r[0], "radio": true}])
	UI.context_menu(self, rows)


func _mist_menu(i: int) -> void:
	var w := Play.weather
	var list := w.mists()
	if i >= list.size():
		return
	var rows: Array = []
	for s: String in WeatherClimate.MIST_STYLES:
		rows.append([I18n.t(str(WeatherClimate.MIST_LABELS[s])), "", func() -> void: w.change_mist(i, {"style": s}), {"checked": str(list[i]["style"]) == s, "radio": true}])
	rows.append(null)
	rows.append([I18n.t("Remove"), "trash-2", func() -> void: w.remove_mist(i)])
	UI.context_menu(self, rows)


func _tooltip(e: Dictionary) -> String:
	if e["kind"] == "mist":
		return "%s\n%s" % [e["label"], I18n.t("Drag: move · click: style, remove")]
	var o := _opening(int(e["index"]))
	if o.is_empty():
		return ""
	var out := "%s\n%s" % [e["label"], I18n.t("Hole above") if o["role"] == "ceiling" else I18n.t("Hole in the floor")]
	if bool(o["open"]) and o["role"] == "ceiling" and float(o["sky"]) <= 0.0:
		out += "\n" + I18n.t("Nothing falls in: the level above is closed here.")
	return out + "\n" + (I18n.t("Click: close · right click: more") if bool(o["open"]) else I18n.t("Click: open · right click: more"))

# ================================================================ layout and drawing

func _layout() -> void:
	_p.clear()
	if shown and Play.has_map() and Play.weather.covers() and not view.is_player_preview() and is_visible_in_tree():
		var list := Play.weather.openings()
		for i in list.size():
			var o: Dictionary = list[i]
			var label := I18n.t("Opening %d") % (i + 1)
			if not bool(o["open"]):
				label += " · " + I18n.t("closed##hole")
			_add("opening:%d" % i, {"kind": "opening", "index": i, "at": view.map_to_screen(o["center"]), "label": label, "on": bool(o["open"]),
				"icon": "cloud-rain" if bool(o["open"]) else "lock", "area": o["rect"]})
		var mists := Play.weather.mists()
		for i in mists.size():
			_add("mist:%d" % i, {"kind": "mist", "index": i, "at": view.map_to_screen(mists[i]["pos"]), "label": I18n.t(str(WeatherClimate.MIST_LABELS[mists[i]["style"]])),
				"on": true, "icon": "cloud-fog", "radius": float(mists[i]["radius"]) * view.get_cell_px()})
	if not hovered.is_empty() and not _p.has(hovered):
		hovered = ""
	queue_redraw()


# at its place; where a passage or another pill is, the nearest free place below or above it
func _add(key: String, e: Dictionary) -> void:
	var at: Vector2 = e["at"]
	if not Rect2(Vector2.ZERO, size).has_point(at):
		return
	var r := float(UI.s(R))
	e["label"] = PlayPassages._short(e["label"], _font(), UI.s(12))
	var wide := r * 2.0 + UI.s(5) + _font().get_string_size(e["label"], HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(12)).x + UI.s(10)
	var taken := passages.blocks()
	for q: Dictionary in _p.values():
		taken.append(q["rect"])
	var area := passages.free_area()
	var best := Rect2()
	var cost := INF
	for k in 9:
		for down: float in [1.0, -1.0]:
			for left: bool in [false, true]:
				var c := at + Vector2(0.0, down * k * (r * 2.0 + UI.s(4)))
				var box := Rect2(c.x - (wide - r if left else r), c.y - r, wide, r * 2.0)
				var bad := k * 2.0 + (0.5 if left else 0.0) + (0.0 if area.encloses(box) else 100.0)
				for t in taken:
					bad += 50.0 if t.intersects(box) else 0.0
				if bad < cost:
					cost = bad
					best = box
					e["disc"] = c
		if cost < 50.0:
			break
	e["rect"] = best
	_p[key] = e


func _font() -> Font:
	var f := get_theme_default_font()
	return f if f != null else ThemeDB.fallback_font


func _draw() -> void:
	var r := float(UI.s(R))
	var font := _font()
	var fs := UI.s(12)
	var zoom := view.get_zoom()
	for key: String in _p:
		var e: Dictionary = _p[key]
		var hot := key == hovered or key == _held
		var by := _to - _from if key == _held and _to != Vector2.INF else Vector2.ZERO
		if hot and e["kind"] == "opening":
			var a: Rect2 = e["area"]
			var pts := PackedVector2Array([a.position, Vector2(a.end.x, a.position.y), a.end, Vector2(a.position.x, a.end.y), a.position])
			for i in 5:
				pts[i] = view.map_to_screen(pts[i])
			draw_polyline(pts, Color(0, 0, 0, 0.55), UI.s(4), true)
			draw_polyline(pts, AppTheme.ACCENT, UI.s(2), true)
		elif hot:
			var c: Vector2 = (e["at"] as Vector2) + by
			draw_arc(c, float(e["radius"]) * zoom, 0.0, TAU, 72, Color(0, 0, 0, 0.55), UI.s(4), true)
			draw_arc(c, float(e["radius"]) * zoom, 0.0, TAU, 72, AppTheme.ACCENT, UI.s(2), true)
		var disc: Vector2 = (e["disc"] as Vector2) + by
		if disc.distance_to((e["at"] as Vector2) + by) > r:
			draw_line((e["at"] as Vector2) + by, disc, AppTheme.ACCENT, UI.s(2), true)
		var box := Rect2((e["rect"] as Rect2).position + by, (e["rect"] as Rect2).size)
		draw_style_box(AppTheme.pill(AppTheme.SURFACE3 if hot else Color(AppTheme.SURFACE, 0.94), r, AppTheme.ACCENT if hot else AppTheme.BORDER, 1.5 if hot else 1.0, 0.0, 0.0), box)
		var fill := AppTheme.ACCENT if bool(e["on"]) else AppTheme.SURFACE3
		draw_circle(disc, r - UI.s(2), fill, true, -1.0, true)
		var tex := UI.icon(str(e["icon"]), 15.0, AppTheme.readable_on(fill) if bool(e["on"]) else AppTheme.MUTED)
		if tex != null:
			var s := Vector2.ONE * UI.s(15)
			draw_texture_rect(tex, Rect2((disc - s * 0.5).round(), s), false)
		var left := disc.x > box.get_center().x
		draw_string(font, Vector2(box.position.x + (UI.s(10) if left else r * 2.0 + UI.s(5)), disc.y + (font.get_ascent(fs) - font.get_descent(fs)) * 0.5).round(),
			e["label"], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AppTheme.readable_on(AppTheme.SURFACE3 if hot else AppTheme.SURFACE) if bool(e["on"]) else AppTheme.MUTED)
