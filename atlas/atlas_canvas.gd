class_name AtlasCanvas
extends Control
## One atlas map with its places: pan, zoom, pick, move, measure, lift the veil. `player` = the version for the player
## display: known places and rumours ("?"), an opaque veil, no interaction. Positions are 0..1 of the picture everywhere.
## Layers: picture (this control) < veil (TextureRect with the shader of AtlasVeil) < pins, ways and the frame (_top).

signal place_clicked(id: String)              # "" = the empty map was clicked
signal place_activated(id: String)            # double click
signal empty_activated(pos: Vector2)          # double click on the empty map
signal menu_requested(id: String, pos: Vector2)
signal place_moved(id: String, pos: Vector2)
signal party_moved(pos: Vector2, who: String)     # who: AtlasStroll ("" = the party)
signal group_clicked(who: String)
signal mark_menu(id: String)                 # right click on a marker of a player (AtlasMarks)
signal tapped(pos: Vector2)                   # mode "place" / "scale": a point was clicked
signal route_changed
signal dropped(data: Variant, place_id: String, pos: Vector2)      # something was dragged onto the map (see `accepts`)
signal frame_moved(section: Rect2)            # the frame of the player display was dragged / resized (live)
signal shape_drawn(kind: String, points: PackedVector2Array)      # mode "land": a new "region" / "route"
signal shape_picked(id: String)               # mode "select" / "land": a region or route was clicked, "" = nothing there
signal shape_edited(id: String, points: PackedVector2Array)
signal zoomed_into(id: String)                # the GM zooms towards a place or region with a map of its own ("" = no longer)
signal zoomed_out                             # … and out beyond the whole map
signal painted                                # a stroke on the veil is done

const MAX_ZOOM := 16.0
const PIN := 15.0                             # radius of a pin, logical px
const PARTY_ID := "@party"
const GROUP := "@group:"                 # + id: a part of the party (AtlasStroll)
const PARTY_SIZE := 1.25                      # the party is bigger than a place
const MIN_FRAME := 0.05

var cid := ""
var map_id := ""
var player := false
var bare := false                             # only picture, regions, routes and veil (the phones draw pins themselves)
var mode := "select":                         # select | place | measure | scale | veil | land
	set(v):
		mode = v
		mouse_default_cursor_shape = Control.CURSOR_ARROW if v == "select" else Control.CURSOR_CROSS
		queue_redraw()
var selected := "":
	set(v):
		selected = v
		queue_redraw()
var route := PackedVector2Array()             # measured path
var scale_points := PackedVector2Array()
var pin_scale := 1.0
var focus_rect := Rect2()                     # player: the section shown (0..1), empty = the whole picture
var pad := 0.0:                               # GM: so much on the right is covered by the side card
	set(v):
		if not is_equal_approx(v, pad):
			pad = v
			_clamp_view()
			queue_redraw()
var only: Variant = null                      # {place id: true}: the other places are faint (search)
var pointed := "":                            # place to point out (hovered in the list)
	set(v):
		pointed = v
		queue_redraw()
var brush := 0.05                             # veil: radius, 0..1 of the width
var show_sight := false:                      # circle around the party: how far it lifts the veil
	set(v):
		show_sight = v
		queue_redraw()
var brush_cover := false                      # veil: put it back instead of lifting it (Alt = the other way round)
var shape := "":                              # land: the selected region or route
	set(v):
		shape = v
		live.clear()
		queue_redraw()
var live := PackedVector2Array()              # land: its points while one is being dragged
var draft_kind := "":                         # land: "region" | "route" is being drawn
	set(v):
		draft_kind = v
		draft.clear()
		queue_redraw()
var draft := PackedVector2Array()
var journey := "":                            # a journey of the past to point out
	set(v):
		journey = v
		queue_redraw()
var accepts := Callable()                     # func(data) -> bool: may this be dropped here?
var frame := Rect2():                         # what the player display shows (0..1); empty = the whole picture
	set(v):
		frame = v
		queue_redraw()
var frame_on := false:
	set(v):
		frame_on = v
		queue_redraw()
var frame_aspect := 16.0 / 9.0                # width / height of the map area on the player display

var _tex: Texture2D
var _missing := false
var _zoom := 1.0
var _center := Vector2(0.5, 0.5)
var _hover := ""
var _press_id := ""
var _press_pos := Vector2.ZERO
var _pressing := false
var _panning := false
var _drag_pos := Vector2.INF                  # live position of the dragged pin
var _asset := ""
var _stamp := ""                              # AtlasImage.stamp() of the picture shown
var _renewing := false                        # the map file was changed: the old picture stays until the new one is there
var _cursor := Vector2.INF
var _nested: Variant = null                   # see nested(), null = read it anew
var _beyond := 0                              # steps of zooming out at the whole map
var _fitted := true                           # nobody zoomed or panned yet: follows the size of the control
var _veil: TextureRect
var _top: Control
var _goal := Rect2()                          # player: section it glides to
var _gliding := false
var _pics: Dictionary = {}                    # library id -> Texture2D (null = on its way / none)
var _drop_at := Vector2.INF
var _painting := false
var _paint_from := Vector2.ZERO
var _clicks := PackedInt32Array()             # measure: points each click added (a way over routes adds several)
var stops := PackedVector2Array()             # measure: what was clicked, the way leads over these points
var _point := -1                              # land: index of the dragged point
var _grab := ""                               # part of the frame being dragged: "move" | "tl" | "tr" | "bl" | "br"
var _grab_from := Vector2.ZERO
var _grab_rect := Rect2()
var land_hover := "":                         # region or route under the pointer: its border lights up
	set(v):
		if v != land_hover:
			land_hover = v
			queue_redraw()
var paint := "":                              # what the regions are coloured by (AtlasTown.PAINTS), only for the GM
	set(v):
		paint = v
		forget_town()
var hidden_kinds: Dictionary = {}             # {kind of place: true}: not shown on this map, only for the GM
var _painted: Dictionary = {}                 # AtlasTown.paint(), {} = read it anew
var _town: Dictionary = {}                    # {closed: {place id: true}, kinds: {place id: kind}}, {} = read it anew
var _look: Dictionary = {}                    # WorldPrefs.look() of the map, {} = read it anew
var _fits: Dictionary = {}                    # place id -> AtlasPins.FULL … at the present zoom
var _fits_key: Array = []


func _init() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_CLICK
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_veil = TextureRect.new()
	_veil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_veil.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_veil.visible = false
	add_child(_veil)
	_top = Control.new()
	_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top.draw.connect(_draw_top)
	add_child(UI.full_rect(_top))
	set_process(false)


func _ready() -> void:
	Atlas.bus().changed.connect(_on_changed)
	Atlas.bus().walking.connect(_on_walking)
	Wiki.bus().changed.connect(func(_wid: String) -> void: _forget_look())
	if not player:                           # shops open and close
		CampaignCalendar.bus().time_advanced.connect(func(c: String, _from: int, _to: int, _why: String) -> void:
			if c == cid:
				forget_town())
	resized.connect(func() -> void:
		_clamp_view()
		queue_redraw())
	_veil.material = AtlasVeil.material(1.0 if player else 0.55)
	if player:
		mouse_filter = Control.MOUSE_FILTER_IGNORE


func _exit_tree() -> void:
	App.set_continuous(_key(), false)


func _key() -> String:
	return "atlas_%d" % get_instance_id()


func _on_walking(c: String) -> void:
	if c == cid:
		_run()
		queue_redraw()


## Frames are only drawn while something moves: a journey, a gliding section.
func _run() -> void:
	var on := is_visible_in_tree() and (_gliding or AtlasWalk.is_walking(cid, map_id))
	set_process(on)
	App.set_continuous(_key(), on)


func _process(delta: float) -> void:
	if _gliding:
		var here := section_on(focus_rect, _own_aspect(), Atlas.aspect(Atlas.get_map(cid, map_id)))
		var there := section_on(_goal, _own_aspect(), Atlas.aspect(Atlas.get_map(cid, map_id)))
		var w := 1.0 - exp(-delta * 4.5)
		focus_rect = Rect2(here.position.lerp(there.position, w), here.size.lerp(there.size, w))
		if focus_rect.position.distance_to(there.position) + focus_rect.size.distance_to(there.size) < 0.0012:
			focus_rect = _goal
			_gliding = false
	AtlasWalk.tick()                         # past its end it clears itself
	_run()
	queue_redraw()


func _forget_look() -> void:
	_nested = null
	_look = {}
	forget_town()


## {id: true} of the places and regions with a map of their own.
func nested() -> Dictionary:
	if not (_nested is Dictionary):
		_nested = AtlasNest.with_maps(cid)
	return _nested


## Something about the places or districts has changed (kinds, hours, wealth, the clock).
func forget_town() -> void:
	_town = {}
	_painted = {}
	_fits_key = []
	queue_redraw()


func painted_by() -> Dictionary:
	if _painted.is_empty():
		_painted = AtlasTown.paint(cid, map_id, paint)
	return _painted


func hide_kind(key: String, off: bool) -> void:
	if off:
		hidden_kinds[key] = true
	else:
		hidden_kinds.erase(key)
	App.set_setting("atlas_hide_" + map_id, hidden_kinds.keys())
	forget_town()


## Which places are closed now, and of what kind they are.
func town() -> Dictionary:
	if _town.is_empty():
		var kinds := {}
		for p: Dictionary in Atlas.places_of(cid, map_id):
			kinds[str(p["id"])] = AtlasTown.kind_of(p)
		_town = {"closed": AtlasTown.closed_places(cid, map_id) if not player else {}, "kinds": kinds}
	return _town


## The kind of this place is switched off (what the GM works with stays).
func is_hidden(p: Dictionary) -> bool:
	return not player and not hidden_kinds.is_empty() and str(p["id"]) != selected and hidden_kinds.has(town()["kinds"].get(str(p["id"]), ""))


## Sizes, names and zoom behaviour, from the world and the map.
func look() -> Dictionary:
	if _look.is_empty():
		_look = WorldPrefs.look(cid, Atlas.get_map(cid, map_id), player)
	return _look


## The protection of the world: places and borders stay where they are.
func is_locked() -> bool:
	return WorldPrefs.locked_for(cid)


func _on_changed(c: String) -> void:
	_nested = null
	if c.is_empty() or c == cid or WorldPrefs.world_for(c) == WorldPrefs.world_for(cid):
		_forget_look()
	if c.is_empty() or c == cid:
		_load_picture()
		queue_redraw()


func show_map(p_cid: String, p_map: String) -> void:
	_nested = null
	if p_cid != cid or p_map != map_id:
		cid = p_cid
		map_id = p_map
		hidden_kinds = {}
		for k: Variant in (App.get_setting("atlas_hide_" + p_map, []) if not player else []):
			hidden_kinds[str(k)] = true
		_forget_look()
		land_hover = ""
		route.clear()
		_clicks.clear()
		scale_points.clear()
		selected = ""
		shape = ""
		journey = ""
		fit()
	_gliding = false
	_load_picture()
	_run()
	queue_redraw()


## World maps can be huge: nothing is loaded before the map is really looked at.
func _load_picture() -> void:
	if not player and not is_visible_in_tree():
		return
	var asset := str(Atlas.get_map(cid, map_id).get("asset_id", ""))
	var now := AtlasImage.stamp(asset)
	if asset == _asset and now == _stamp and (_tex != null or _missing):
		return
	_renewing = asset == _asset and now != _stamp and _tex != null
	_asset = asset
	_stamp = now
	if not _renewing:
		_tex = null
	_missing = asset.is_empty()
	if asset.is_empty():
		return
	AtlasImage.request(asset, func(tex: Variant) -> void:
		if not is_instance_valid(self) or asset != _asset or now != _stamp:
			return
		if tex is Texture2D:
			var t := (tex as Texture2D).get_size()
			if _tex != null and _tex.get_width() > t.x and maxf(t.x, t.y) <= 512.0:
				return                       # the small preview arrived after the sharp picture
			_renewing = false
			_tex = tex
			_missing = false
			_take_size()
			_clamp_view()
		else:
			_renewing = false
			_missing = _tex == null
		queue_redraw())


## Pictures without a known size (maps): the aspect ratio is needed for distances.
func _take_size() -> void:
	var m := Atlas.get_map(cid, map_id)
	var s := _tex.get_size()
	if not m.is_empty() and s.x > 0.0 and absf(Store.f(m["h"]) * s.x - Store.f(m["w"]) * s.y) > 0.01 * Store.f(m["w"], 1.0) * s.y + 0.5:
		m["w"] = int(s.x)
		m["h"] = int(s.y)
		if not player:
			Atlas.save(cid, "-")


func has_picture() -> bool:
	return _tex != null


func picture_size() -> Vector2:
	return _tex.get_size() if _tex != null else Vector2.ZERO


## The final picture is there. (A map file first shows its thumbnail, until it has been rendered once.)
func is_sharp() -> bool:
	if _missing:
		return true
	return _tex != null and not _renewing and (str(Library.get_item(_asset).get("kind", "")) != "map" or maxf(_tex.get_width(), _tex.get_height()) > 512.0 or FileAccess.file_exists(AtlasImage.cache_path(_asset)))

# ================================================================ view

## The map as big as it fits; a card on the right may cover a part of it.
func fit() -> void:
	_fitted = true
	_clamp_view()
	queue_redraw()


## The whole map beside the card.
func fit_free() -> void:
	_fitted = false
	_zoom = _min_zoom()
	_center = Vector2(0.5, 0.5)
	_clamp_view()
	queue_redraw()


func _min_zoom() -> float:
	if player or _tex == null:
		return 1.0
	var t := _tex.get_size()
	return minf(1.0, minf(_area().x / t.x, _area().y / t.y) / minf(size.x / t.x, size.y / t.y))


func is_zoomed() -> bool:
	return _zoom > 1.05


func centre_on(pos: Vector2, min_zoom: float = 1.0) -> void:
	_fitted = false
	_zoom = maxf(_zoom, min_zoom)
	_center = pos
	_clamp_view()
	queue_redraw()


func _scale() -> float:
	if _tex == null:
		return 1.0
	var t := _tex.get_size()
	if player and focus_rect.has_area():
		return minf(size.x / (t.x * focus_rect.size.x), size.y / (t.y * focus_rect.size.y))
	return minf(size.x / t.x, size.y / t.y) * _zoom


## The part of the control that nothing covers.
func _area() -> Vector2:
	return size if player else Vector2(maxf(64.0, size.x - pad), size.y)


func _own_aspect() -> float:
	return size.x / maxf(1.0, size.y)


func picture_rect() -> Rect2:
	if _tex == null:
		return Rect2(Vector2.ZERO, size)
	var s := _tex.get_size() * _scale()
	var c := focus_rect.get_center() if player and focus_rect.has_area() else _center
	return Rect2(_area() * 0.5 - c * s, s)


func to_screen(p: Vector2) -> Vector2:
	var r := picture_rect()
	return r.position + p * r.size


func to_map(p: Vector2) -> Vector2:
	var r := picture_rect()
	return ((p - r.position) / r.size.max(Vector2.ONE))


## The visible section of the picture (0..1).
func visible_section() -> Rect2:
	return Rect2(to_map(Vector2.ZERO), to_map(_area()) - to_map(Vector2.ZERO)).intersection(Rect2(0, 0, 1, 1))


## What a screen of the given shape really shows of a section (empty = the whole picture): the section, widened to the
## shape of the screen. Can reach over the edge of the picture.
static func section_on(section: Rect2, screen_aspect: float, picture_aspect: float) -> Rect2:
	var s := section if section.has_area() else Rect2(0, 0, 1, 1)
	var w := maxf(s.size.x, s.size.y * screen_aspect / picture_aspect)
	var out := Vector2(w, w * picture_aspect / screen_aspect)
	return Rect2(s.get_center() - out * 0.5, out)


## The same section moved so that the screen stays on the picture where it can.
static func clamp_section(r: Rect2) -> Rect2:
	var c := r.get_center()
	for a in 2:
		c[a] = 0.5 if r.size[a] >= 1.0 else clampf(c[a], r.size[a] * 0.5, 1.0 - r.size[a] * 0.5)
	return Rect2(c - r.size * 0.5, r.size)


## Player display: move softly to another section (empty = the whole picture).
func glide(section: Rect2) -> void:
	if App.is_headless() or not is_visible_in_tree():
		focus_rect = section
		queue_redraw()
		return
	_goal = section
	_gliding = true
	_run()


func zoom_by(f: float, at: Vector2) -> void:
	_fitted = false
	var before := to_map(at)
	_zoom = clampf(_zoom * f, _min_zoom(), MAX_ZOOM)
	var r := picture_rect()
	_center += before - (at - r.position) / r.size.max(Vector2.ONE)
	_clamp_view()
	queue_redraw()
	if player or mode != "select":
		return
	_beyond = _beyond + 1 if f < 1.0 and _zoom <= _min_zoom() * 1.001 else 0
	if _beyond >= 4:
		_beyond = 0
		zoomed_out.emit()
	elif f > 1.0 or _beyond == 0:
		zoomed_into.emit(AtlasNest.under(self, at))


func _pan(d: Vector2) -> void:
	_fitted = false
	_center -= d / picture_rect().size.max(Vector2.ONE)
	_clamp_view()
	queue_redraw()


func _clamp_view() -> void:
	if _fitted:
		_zoom = 1.0
		_center = Vector2(0.0, 0.5)          # from the left edge on, centred below when there is room
	var r := picture_rect().size.max(Vector2.ONE)
	for a in 2:
		var half := _area()[a] * 0.5 / r[a]
		_center[a] = 0.5 if half >= 0.5 else clampf(_center[a], half, 1.0 - half)

# ================================================================ input

func _pin_r() -> float:
	return UI.s(PIN) * pin_scale * float(look()["pins"])


func _name_px(px: float) -> float:
	return UI.s(px) * pin_scale * float(look()["labels"])


## How much of a place there is room for (AtlasPins). What the GM works with is always there.
func fit_of(p: Dictionary) -> int:
	var id := str(p["id"])
	if not player and (id == selected or id == _hover or id == pointed or id == _press_id and _drag_pos != Vector2.INF or only is Dictionary and (only as Dictionary).has(id)):
		return AtlasPins.FULL
	var key := [cid, map_id, picture_rect().size, pin_scale]
	if key != _fits_key:
		_fits_key = key
		var there := Atlas.places_of(cid, map_id).filter(func(pl: Dictionary) -> bool: return (not player or Atlas.status(pl) != "unknown") and not is_hidden(pl))
		var font := get_theme_default_font()
		var fs := maxi(8, int(_name_px(13.0)))
		var names := bool(look()["places"])
		_fits = AtlasPins.arrange(there, str(look()["zoom"]), picture_rect().size, _pin_r(), func(t: String) -> Vector2:
			return font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs) if names else Vector2.ZERO)
	return int(_fits.get(id, AtlasPins.FULL))


## The party marker sits next to a place when it stands on one.
func _party_screen() -> Vector2:
	var party: Dictionary = Atlas.state(cid)["party"]
	if str(party.get("map_id", "")) != map_id or map_id.is_empty():
		return Vector2.INF
	if _press_id == PARTY_ID and _drag_pos != Vector2.INF:
		return to_screen(_drag_pos)
	if AtlasWalk.walks(cid, map_id, ""):
		return to_screen(AtlasWalk.position())
	var at := to_screen(Store.v2(party.get("pos", [0.5, 0.5])))
	return at + (Vector2(_pin_r() * (1.15 + PARTY_SIZE), 0) if not str(party.get("place_id", "")).is_empty() else Vector2.ZERO)


## The marker of a player at a point of the view ({} = none).
func mark_at(p: Vector2) -> Dictionary:
	if player or map_id.is_empty():
		return {}
	for m: Dictionary in AtlasMarks.of(cid, map_id):
		if (to_screen(Store.v2(m["pos"])) - Vector2(0, UI.s(13))).distance_to(p) <= UI.s(12):
			return m
	return {}


func _draw_marks() -> void:
	for m: Dictionary in AtlasMarks.of(cid, map_id):
		var at := to_screen(Store.v2(m["pos"]))
		var s := float(UI.s(9))
		var head := at - Vector2(0, s * 1.5)
		var col := Color(AtlasMarks.color(m))
		for e: Array in [[1.35, Color("#14151a")], [1.0, col]]:
			var r: float = s * float(e[0])
			_top.draw_colored_polygon(PackedVector2Array([at + Vector2(0, (r - s) * 0.8), head + Vector2(-r * 0.85, r * 0.35), head + Vector2(r * 0.85, r * 0.35)]), e[1])
			_top.draw_circle(head, r, e[1], true, -1.0, true)
		_top.draw_texture_rect(UI.icon("message-square", 24, Color("#14151a")), Rect2(head - Vector2(s, s) * 0.6, Vector2(s, s) * 1.2), false)


static func is_marker(id: String) -> bool:
	return id.begins_with("@")


## "" = the party, else the id of the group of a marker.
static func who_of(id: String) -> String:
	return id.trim_prefix(GROUP) if id.begins_with(GROUP) else ""


func _groups() -> Array:
	return AtlasStroll.groups(cid).filter(func(g: Dictionary) -> bool: return str(g["map_id"]) == map_id) if not map_id.is_empty() else []


## Groups at the same spot stand side by side, to the right of the party.
func _group_screen(g: Dictionary) -> Vector2:
	if _press_id == GROUP + str(g["id"]) and _drag_pos != Vector2.INF:
		return to_screen(_drag_pos)
	if AtlasWalk.walks(cid, map_id, str(g["id"])):
		return to_screen(AtlasWalk.position())
	var pos := Store.v2(g["pos"])
	var n := 0
	var party: Dictionary = Atlas.state(cid)["party"]
	if str(party.get("map_id", "")) == map_id and Store.v2(party["pos"]).distance_to(pos) < 0.002:
		n += 1
	for o: Dictionary in _groups():
		if o == g:
			break
		if Store.v2(o["pos"]).distance_to(pos) < 0.002:
			n += 1
	var step := _pin_r() * PARTY_SIZE * 2.0
	return to_screen(pos) + Vector2((_pin_r() * (1.15 + PARTY_SIZE) if not str(g["place_id"]).is_empty() else 0.0) + step * n, 0)


func place_at(p: Vector2) -> String:
	var r := _pin_r() + UI.s(3)
	var party := _party_screen()
	if party != Vector2.INF and party.distance_to(p) <= r * PARTY_SIZE:
		return PARTY_ID
	for g: Dictionary in _groups():
		if _group_screen(g).distance_to(p) <= r * PARTY_SIZE:
			return GROUP + str(g["id"])
	var best := ""
	var d := r
	for pl: Dictionary in Atlas.places_of(cid, map_id):
		if is_hidden(pl):
			continue
		var dist := to_screen(Store.v2(pl["pos"])).distance_to(p)
		if dist <= d:
			var fit_now := fit_of(pl)
			if fit_now == AtlasPins.HIDDEN or fit_now == AtlasPins.DOT and dist > _pin_r() * 0.35 + UI.s(5):
				continue
			d = dist
			best = str(pl["id"])
	return best


func _gui_input(ev: InputEvent) -> void:
	if player or _tex == null:
		return
	if ev is InputEventMagnifyGesture:
		zoom_by((ev as InputEventMagnifyGesture).factor, (ev as InputEventMagnifyGesture).position)
		accept_event()
	elif ev is InputEventPanGesture:
		_pan(-(ev as InputEventPanGesture).delta * 12.0)
		accept_event()
	elif ev is InputEventMouseButton:
		_button(ev)
		accept_event()
	elif ev is InputEventMouseMotion:
		_motion(ev)
	elif ev is InputEventKey and ev.pressed:
		if not draft_kind.is_empty():
			_draft_key(ev)
		elif ev.keycode == KEY_ESCAPE and not route.is_empty():
			clear_route()
			accept_event()
		elif ev.keycode == KEY_BACKSPACE and not route.is_empty():
			var n := _clicks[_clicks.size() - 1] if not _clicks.is_empty() else 1
			if not _clicks.is_empty():
				_clicks.remove_at(_clicks.size() - 1)
			route.resize(maxi(0, route.size() - n))
			if not stops.is_empty():
				stops.remove_at(stops.size() - 1)
			route_changed.emit()
			queue_redraw()
			accept_event()


func _draft_key(ev: InputEventKey) -> void:
	if ev.keycode == KEY_ESCAPE:
		draft_kind = ""
		shape_picked.emit("")
	elif ev.keycode == KEY_BACKSPACE and not draft.is_empty():
		draft.remove_at(draft.size() - 1)
	elif ev.keycode == KEY_ENTER or ev.keycode == KEY_KP_ENTER:
		finish_draft()
	else:
		return
	queue_redraw()
	accept_event()


func finish_draft() -> void:
	if draft.size() >= (3 if draft_kind == "region" else 2):
		var kind := draft_kind
		var points := draft.duplicate()
		draft_kind = ""
		shape_drawn.emit(kind, points)


## Points of regions and routes: exactly on a place or on a point of another shape that is close.
func snap_land(p: Vector2) -> Vector2:
	var id := place_at(p)
	if not id.is_empty() and not is_marker(id):
		return Store.v2(Atlas.get_place(cid, id)["pos"])
	var best := to_map(p).clamp(Vector2.ZERO, Vector2.ONE)
	var reach := float(UI.s(9))
	for r: Dictionary in AtlasLand.regions_of(cid, map_id) + AtlasLand.routes_of(cid, map_id):
		if str(r["id"]) != shape:
			for v in AtlasLand.unpack(r["points"]):
				var d := to_screen(v).distance_to(p)
				if d < reach:
					reach = d
					best = v
	return best


func _press_land(ev: InputEventMouseButton) -> void:
	if not draft_kind.is_empty():
		if ev.double_click:
			finish_draft()
			return
		var first := to_screen(draft[0]).distance_to(ev.position) < UI.s(10) if draft.size() >= 3 else false
		if first and draft_kind == "region":
			finish_draft()
			return
		draft.append(snap_land(ev.position))
		queue_redraw()
		return
	if _press_handle(ev.position):
		return
	var hit := land_at(ev.position)
	if hit != shape:
		shape = hit
		shape_picked.emit(hit)
	_press_id = ""                           # dragging the land moves the view
	_press_pos = ev.position
	_pressing = true


## A handle of the selected region or route: it is dragged from now on.
func _press_handle(at: Vector2) -> bool:
	var r := AtlasLand.get_shape(cid, shape)
	if not r.is_empty() and not is_locked():
		var points := AtlasLand.unpack(r["points"])
		var near := float(UI.s(9))
		for i in points.size():
			if to_screen(points[i]).distance_to(at) <= near:
				live = points
				_point = i
				return true
		for i in points.size():
			if i + 1 < points.size() or AtlasLand.is_region(r):
				var mid := (points[i] + points[(i + 1) % points.size()]) * 0.5
				if to_screen(mid).distance_to(at) <= near:
					points.insert(i + 1, mid)
					live = points
					_point = i + 1
					return true
	return false


## The route or region under the pointer, routes first.
func land_at(p: Vector2) -> String:
	var at := to_map(p)
	var near := AtlasLand.route_near(cid, map_id, at, UI.s(8) / maxf(1.0, picture_rect().size.x))
	return str(near["route"]["id"]) if not near.is_empty() else str(AtlasLand.region_at(cid, map_id, at).get("id", ""))


## Right click on a point of the selected shape takes it out.
func _remove_point(p: Vector2) -> bool:
	var r := AtlasLand.get_shape(cid, shape)
	if r.is_empty() or is_locked():
		return false
	var points := AtlasLand.unpack(r["points"])
	for i in points.size():
		if to_screen(points[i]).distance_to(p) <= UI.s(9) and points.size() > (3 if AtlasLand.is_region(r) else 2):
			points.remove_at(i)
			shape_edited.emit(shape, points)
			return true
	return false


## Lay the way anew through the clicked points (the roads were switched on or off, another means of travel).
func reroute() -> void:
	if stops.size() < 2:
		return
	route = PackedVector2Array([stops[0]])
	_clicks = PackedInt32Array([1])
	for i in range(1, stops.size()):
		var leg := _leg(stops[i - 1], stops[i])
		route.append_array(leg)
		_clicks.append(leg.size())
	route_changed.emit()
	queue_redraw()


func _leg(from: Vector2, to: Vector2) -> PackedVector2Array:
	return AtlasLand.find_way(cid, map_id, from, to, bool((Atlas.state(cid)["travel"] as Dictionary)["roads"]))


func clear_route() -> void:
	route.clear()
	stops.clear()
	_clicks.clear()
	route_changed.emit()
	queue_redraw()


func _button(ev: InputEventMouseButton) -> void:
	match ev.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
			var way := UI.wheel_pan(ev)
			if ev.pressed and way != Vector2.ZERO:
				_pan(way)
			elif ev.pressed and ev.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				zoom_by(pow(1.12 if ev.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.12, UI.wheel_factor(ev)), ev.position)
		MOUSE_BUTTON_MIDDLE:
			_panning = ev.pressed
		MOUSE_BUTTON_RIGHT:
			if mode == "land":
				if ev.pressed:
					_remove_point(ev.position)
			elif ev.pressed and mode == "select" and place_at(ev.position).is_empty() and not mark_at(ev.position).is_empty():
				mark_menu.emit(str(mark_at(ev.position)["id"]))
			elif ev.pressed and not (mode == "select" and place_at(ev.position).is_empty() and _remove_point(ev.position)):
				menu_requested.emit(place_at(ev.position), to_map(ev.position))
		MOUSE_BUTTON_LEFT:
			if ev.pressed:
				_press(ev)
			else:
				_release(ev)


func _inside(p: Vector2) -> bool:
	return Rect2(0, 0, 1, 1).has_point(p)


## Clicking near a place while measuring starts / ends exactly there.
func _snap(p: Vector2) -> Vector2:
	var id := place_at(p)
	if is_marker(id):
		return Store.v2(AtlasStroll.spot(cid, who_of(id))["pos"])
	if not id.is_empty():
		return Store.v2(Atlas.get_place(cid, id)["pos"])
	if mode == "measure":
		var near := AtlasLand.route_near(cid, map_id, to_map(p), UI.s(9) / maxf(1.0, picture_rect().size.x))
		if not near.is_empty():
			return near["pos"]
	return to_map(p)


## Measure: the points from the end of the way to the pointer, over the routes where there are some (Alt = straight on).
func _onward(p: Vector2, straight: bool) -> PackedVector2Array:
	var to := _snap(p)
	if route.is_empty() or straight:
		return PackedVector2Array([to])
	return _leg(route[route.size() - 1], to)


func _press(ev: InputEventMouseButton) -> void:
	grab_focus()
	var at := to_map(ev.position)
	var part := frame_part(ev.position)
	if not part.is_empty():
		_grab = part
		_grab_from = at
		_grab_rect = shown_frame()
		return
	if mode == "veil":
		_painting = true
		_paint_from = at
		_paint(at, ev.alt_pressed)
		return
	if mode == "land":
		_press_land(ev)
		return
	if mode != "select":
		if not _inside(at):
			return
		if mode == "measure":
			var more := _onward(ev.position, ev.alt_pressed)
			if route.is_empty():
				_clicks.clear()
				stops.clear()
			stops.append(more[more.size() - 1])
			route.append_array(more)
			_clicks.append(more.size())
			route_changed.emit()
		elif mode == "scale":
			scale_points.append(_snap(ev.position))
			tapped.emit(at)
		else:
			tapped.emit(at)
		queue_redraw()
		return
	var id := place_at(ev.position)
	if ev.double_click:
		if id.is_empty():
			if _inside(at):
				empty_activated.emit(at)
		elif not is_marker(id):
			place_activated.emit(id)
		return
	if id.is_empty() and _press_handle(ev.position):
		return
	_press_id = id
	_press_pos = ev.position
	_pressing = true
	_drag_pos = Vector2.INF
	if id.is_empty() and not shape.is_empty() and shape == land_at(ev.position):
		return                                # the map is moved, its card stays
	if not is_marker(id):
		selected = id
		if not id.is_empty():
			shape = ""
		place_clicked.emit(id)


func _paint(at: Vector2, alt: bool) -> void:
	AtlasVeil.stroke(cid, Atlas.get_map(cid, map_id), _paint_from, at, brush, brush_cover != alt)
	_paint_from = at
	queue_redraw()


func _release(ev: InputEventMouseButton) -> void:
	if not _grab.is_empty():
		_grab = ""
		queue_redraw()
		return
	if _painting:
		_painting = false
		painted.emit()
		return
	if _point >= 0:
		_point = -1
		var points := live.duplicate()
		live.clear()
		shape_edited.emit(shape, points)
		return
	if not _pressing:
		return
	_pressing = false
	var id := _press_id
	var to := _drag_pos
	_press_id = ""
	_drag_pos = Vector2.INF
	if to != Vector2.INF:
		if is_marker(id):
			party_moved.emit(to, who_of(id))
		elif not id.is_empty():
			place_moved.emit(id, to)
	elif id.begins_with(GROUP):
		group_clicked.emit(who_of(id))
	elif id.is_empty() and mode == "select" and ev.position.distance_to(_press_pos) <= UI.s(5):
		var hit := land_at(ev.position)
		if hit != shape:
			shape = hit
			shape_picked.emit(hit)
	queue_redraw()


func _motion(ev: InputEventMouseMotion) -> void:
	_cursor = ev.position
	if _panning:
		_pan(ev.relative)
		return
	if not _grab.is_empty():
		_drag_frame(to_map(ev.position))
		return
	if _painting:
		_paint(to_map(ev.position), ev.alt_pressed)
		return
	if _point >= 0:
		live[_point] = snap_land(ev.position)
		queue_redraw()
		return
	if _pressing:
		if _press_id.is_empty():
			_pan(ev.relative)
		elif _drag_pos != Vector2.INF or ev.position.distance_to(_press_pos) > UI.s(5) and (is_marker(_press_id) or not is_locked()):
			_drag_pos = to_map(ev.position).clamp(Vector2.ZERO, Vector2.ONE)
			queue_redraw()
		return
	var part := frame_part(ev.position)
	mouse_default_cursor_shape = {"": Control.CURSOR_ARROW if mode == "select" else Control.CURSOR_CROSS, "move": Control.CURSOR_MOVE,
		"tl": Control.CURSOR_FDIAGSIZE, "br": Control.CURSOR_FDIAGSIZE, "tr": Control.CURSOR_BDIAGSIZE, "bl": Control.CURSOR_BDIAGSIZE}[part]
	if not part.is_empty():
		land_hover = ""
		tooltip_text = I18n.t("What the players see. Drag the edge to move it, a corner to zoom.")
		return
	var h := place_at(ev.position)
	if h.is_empty() and _hover.is_empty():
		var note := mark_at(ev.position)
		tooltip_text = AtlasMarks.text(note) if not note.is_empty() else ""
	land_hover = land_at(ev.position) if h.is_empty() and (mode == "select" or mode == "land" and draft_kind.is_empty()) else ""
	if not land_hover.is_empty() and mode == "select":
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if h != _hover:
		_hover = h
		tooltip_text = AtlasStroll.title(cid, who_of(h)) if is_marker(h) else Atlas.place_path(cid, h)
		queue_redraw()
	elif mode != "select":
		queue_redraw()                       # the line to the pointer


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not map_id.is_empty() and is_inside_tree():
		_load_picture()
	if what == NOTIFICATION_MOUSE_EXIT:
		_cursor = Vector2.INF
		_hover = ""
		land_hover = ""
		queue_redraw()
	if what == NOTIFICATION_DRAG_END and _drop_at != Vector2.INF:
		_drop_at = Vector2.INF
		queue_redraw()
	if what == NOTIFICATION_VISIBILITY_CHANGED and is_inside_tree():
		_run()


func _can_drop_data(at: Vector2, data: Variant) -> bool:
	var ok: bool = not player and _tex != null and accepts.is_valid() and bool(accepts.call(data)) and _inside(to_map(at))
	_drop_at = at if ok else Vector2.INF
	queue_redraw()
	return ok


func _drop_data(at: Vector2, data: Variant) -> void:
	_drop_at = Vector2.INF
	var id := place_at(at)
	dropped.emit(data, "" if is_marker(id) else id, to_map(at))

# ================================================================ frame of the player display

## The section the players really see, 0..1.
func shown_frame() -> Rect2:
	return section_on(frame, frame_aspect, Atlas.aspect(Atlas.get_map(cid, map_id)))


func _frame_screen() -> Rect2:
	var f := shown_frame()
	var a := to_screen(f.position)
	return Rect2(a, to_screen(f.end) - a)


## Where the plate "Players" sits: on the upper edge, but always in view.
func _plate() -> Rect2:
	var r := _frame_screen()
	var font := get_theme_default_font()
	var w := font.get_string_size(I18n.t("Players"), HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(12)).x + UI.s(34)
	var h := float(UI.s(22))
	var p := Vector2(r.get_center().x - w * 0.5, r.position.y - h * 0.5)
	return Rect2(p.clamp(Vector2(UI.s(4), UI.s(4)), (_area() - Vector2(w, h) - Vector2.ONE * UI.s(4)).max(Vector2.ONE * UI.s(4))), Vector2(w, h))


## "" | "move" | a corner
func frame_part(p: Vector2) -> String:
	if player or not frame_on or _tex == null:
		return ""
	var r := _frame_screen()
	var near := float(UI.s(11))
	for c: Array in [["tl", r.position], ["tr", Vector2(r.end.x, r.position.y)], ["bl", Vector2(r.position.x, r.end.y)], ["br", r.end]]:
		if (c[1] as Vector2).distance_to(p) <= near:
			return c[0]
	if _plate().has_point(p):
		return "move"
	var edge := float(UI.s(5))
	return "move" if r.grow(edge).has_point(p) and not r.grow(-edge).has_point(p) and place_at(p).is_empty() else ""


func _drag_frame(at: Vector2) -> void:
	var pa := Atlas.aspect(Atlas.get_map(cid, map_id))
	var f := _grab_rect
	if _grab == "move":
		f.position += at - _grab_from
	else:
		var far := Vector2(f.end.x if _grab.ends_with("l") else f.position.x, f.end.y if _grab.begins_with("t") else f.position.y)
		var whole := section_on(Rect2(), frame_aspect, pa)
		var w := clampf(maxf(absf(at.x - far.x), absf(at.y - far.y) * frame_aspect / pa), MIN_FRAME, whole.size.x)
		var s := Vector2(w, w * pa / frame_aspect)
		f = Rect2(Vector2(far.x - s.x if _grab.ends_with("l") else far.x, far.y - s.y if _grab.begins_with("t") else far.y), s)
	frame = clamp_section(f)
	frame_moved.emit(frame)


func _draw_frame() -> void:
	var r := _frame_screen()
	var held := not _grab.is_empty()
	var shade := Color(0, 0, 0, 0.28)        # what the players do not see is a little darker
	var all := Rect2(Vector2.ZERO, size)
	var v := r.intersection(all)
	if v.has_area():
		_top.draw_rect(Rect2(0, 0, size.x, v.position.y), shade)
		_top.draw_rect(Rect2(0, v.end.y, size.x, size.y - v.end.y), shade)
		_top.draw_rect(Rect2(0, v.position.y, v.position.x, v.size.y), shade)
		_top.draw_rect(Rect2(v.end.x, v.position.y, size.x - v.end.x, v.size.y), shade)
	_top.draw_rect(r, Color(0, 0, 0, 0.6), false, UI.s(4))
	_top.draw_rect(r, AppTheme.ACCENT, false, UI.s(3 if held else 2))
	for c: Vector2 in [r.position, r.end, Vector2(r.end.x, r.position.y), Vector2(r.position.x, r.end.y)]:
		var h := float(UI.s(5))
		_top.draw_rect(Rect2(c - Vector2(h, h), Vector2(h, h) * 2.0).grow(UI.s(1)), Color(0, 0, 0, 0.7))
		_top.draw_rect(Rect2(c - Vector2(h, h), Vector2(h, h) * 2.0), AppTheme.ACCENT)
	var p := _plate()
	_top.draw_style_box(AppTheme.sb(AppTheme.ACCENT, 6, Color(0, 0, 0, 0.6), 1), p)
	var ink := Color.BLACK if AppTheme.ACCENT.get_luminance() > 0.4 else Color.WHITE
	_top.draw_texture_rect(UI.icon("tv", 14, ink), Rect2(p.position + Vector2(UI.s(7), (p.size.y - UI.s(14)) * 0.5), Vector2.ONE * UI.s(14)), false)
	_top.draw_string(get_theme_default_font(), p.position + Vector2(UI.s(26), p.size.y * 0.5 + UI.s(12) * 0.36), I18n.t("Players"), HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(12), ink)

# ================================================================ drawing

func _draw() -> void:
	_top.queue_redraw()
	if not player:
		draw_rect(Rect2(Vector2.ZERO, size), AppTheme.BG.darkened(0.35))
	var m := Atlas.get_map(cid, map_id)
	_veil.visible = _tex != null and AtlasVeil.is_on(m)
	if _tex == null:
		return
	var r := picture_rect()
	draw_texture_rect(_tex, r, false)
	if player:
		AtlasLandDraw.draw(self, self, true)
	if _veil.visible:
		_veil.texture = AtlasVeil.texture(cid, m)
		_veil.position = r.position
		_veil.size = r.size
		(_veil.material as ShaderMaterial).set_shader_parameter("aspect", Atlas.aspect(m))


func _draw_top() -> void:
	if bare:
		return
	if _tex == null:
		_text(_area() * 0.5, I18n.t("The picture of this map is missing in the library.") if _missing else I18n.t("Loading …"), UI.s(14), AppTheme.MUTED)
		return
	if not player:
		AtlasLandDraw.draw(self, _top, false)
	AtlasLandDraw.ways(self, _top, player)
	_draw_path(route, AppTheme.ACCENT, mode == "measure")
	_draw_path(scale_points, AppTheme.INFO, mode == "scale")
	var last: Array = []                     # in full size: they lie above the others
	for p: Dictionary in Atlas.places_of(cid, map_id):
		if (not player or Atlas.status(p) != "unknown") and not is_hidden(p):
			var how := fit_of(p)
			if how == AtlasPins.DOT:
				_draw_dot(p)
			elif how != AtlasPins.HIDDEN:
				last.append([p, how])
	for e: Array in last:
		_draw_place(e[0], e[1] == AtlasPins.FULL)
	_draw_party()
	if player:
		_draw_counter()
		return
	_draw_marks()
	if (show_sight or mode == "veil") and AtlasVeil.follows_party(Atlas.get_map(cid, map_id)):
		var here: Dictionary = Atlas.state(cid)["party"]
		if str(here.get("map_id", "")) == map_id:
			var r := AtlasVeil.sight(Atlas.get_map(cid, map_id)) * picture_rect().size.x
			_top.draw_arc(to_screen(Store.v2(here["pos"])), r, 0, TAU, 72, Color(0, 0, 0, 0.6), UI.s(4), true)
			_top.draw_arc(to_screen(Store.v2(here["pos"])), r, 0, TAU, 72, Color("#f4ead2"), UI.s(2), true)
	if frame_on:
		_draw_frame()
	if mode == "land" or mode == "select" and not shape.is_empty():
		AtlasLandDraw.tools(self, _top)
	if mode == "veil" and _cursor != Vector2.INF and frame_part(_cursor).is_empty():
		var r := brush * picture_rect().size.x
		_top.draw_arc(_cursor, r, 0, TAU, 64, Color(0, 0, 0, 0.6), UI.s(3), true)
		_top.draw_arc(_cursor, r, 0, TAU, 64, AppTheme.ACCENT if not brush_cover else AppTheme.INFO, UI.s(1.5), true)
	if _drop_at != Vector2.INF:
		var id := place_at(_drop_at)
		var at := _drop_at if id.is_empty() or is_marker(id) else to_screen(Store.v2(Atlas.get_place(cid, id)["pos"]))
		_top.draw_arc(at, _pin_r() * 1.5, 0, TAU, 40, AppTheme.ACCENT, UI.s(3), true)


func _draw_party() -> void:
	for g: Dictionary in _groups():
		var who := AtlasStroll.members(cid, str(g["id"]))
		var spot := _group_screen(g)
		_pin(spot, "users" if who.size() > 1 else "user", PeopleUtil.picture_of(who[0]) if who.size() == 1 else "", Color("#4f8f9e"), _hover == GROUP + str(g["id"]), 1.0, _pin_r() * PARTY_SIZE * 0.85)
		_label(spot + Vector2(0, _pin_r() * PARTY_SIZE), AtlasStroll.names(cid, str(g["id"])), 11.0, 1.0)
	var at := _party_screen()
	if at == Vector2.INF:
		return
	var st := Atlas.state(cid)
	_pin(at, "users", str(st.get("party_asset", "")), Color("#3f8f6b"), _hover == PARTY_ID, 1.0, _pin_r() * PARTY_SIZE)
	# on a place its name is already there
	if str((st["party"] as Dictionary).get("place_id", "")).is_empty() or _press_id == PARTY_ID or AtlasWalk.walks(cid, map_id, ""):
		_label(at + Vector2(0, _pin_r() * PARTY_SIZE), I18n.t("Party"), 12.0, 1.0)


## A place without room for its pin.
func _draw_dot(p: Dictionary) -> void:
	var at := to_screen(Store.v2(p["pos"]))
	var r := maxf(UI.s(2.5) * pin_scale, _pin_r() * 0.3)
	if not Rect2(Vector2.ZERO, size).grow(r).has_point(at):
		return
	var a := 0.18 if only is Dictionary and not player else 1.0
	_top.draw_circle(at, r * 1.35, Color(0.08, 0.08, 0.1, 0.8 * a), true, -1.0, true)
	_top.draw_circle(at, r, Color(Color("#c9c2b2") if player and Atlas.status(p) == "rumour" else Color.from_string(str(p["color"]), AppTheme.ACCENT), a), true, -1.0, true)


func _draw_place(p: Dictionary, named: bool = true) -> void:
	var id := str(p["id"])
	var at := to_screen(_drag_pos if id == _press_id and _drag_pos != Vector2.INF else Store.v2(p["pos"]))
	if not Rect2(Vector2.ZERO, size).grow(_pin_r() * 4.0).has_point(at):
		return
	var state := Atlas.status(p) if not Atlas.is_world(cid) else "known"
	if player and state == "rumour":
		_mark(at)
		return
	var alpha := 1.0 if state == "known" or player else (0.85 if state == "rumour" else 0.7)
	if only is Dictionary and not player and not (only as Dictionary).has(id) and id != selected:
		alpha = 0.18
	var strong := not player and (id == selected or id == _hover or id == pointed)
	var shut := not player and (town()["closed"] as Dictionary).has(id)
	if shut and not strong:
		alpha *= 0.55
	_pin(at, str(p["icon"]), str(p["icon_asset"]), Color.from_string(str(p["color"]), AppTheme.ACCENT), strong, alpha, _pin_r() * (1.2 if id == pointed and not player else 1.0))
	if not player and alpha > 0.3:
		if shut:
			_badge(at + Vector2(_pin_r(), _pin_r()) * 0.8, "moon", AppTheme.INFO)
		if state != "known":
			_badge(at + Vector2(_pin_r(), -_pin_r()) * 0.8, "eye-off" if state == "unknown" else "circle-help", AppTheme.MUTED if state == "unknown" else AppTheme.INFO)
		if nested().has(id):
			_badge(at + Vector2(-_pin_r(), -_pin_r()) * 0.8, "map", AppTheme.ACCENT)
	if named and (bool(look()["places"]) or strong):
		_label(at + Vector2(0, _pin_r()), str(p["name"]), 13.0, alpha)


func _badge(c: Vector2, icon_name: String, col: Color) -> void:
	var s := maxf(UI.s(10), _pin_r() * 0.85)
	_top.draw_circle(c, s * 0.7, AppTheme.BG)
	_top.draw_texture_rect(UI.icon(icon_name, 12, col), Rect2(c - Vector2(s, s) * 0.5, Vector2(s, s)), false)


## A rumour for the players: only a question mark.
func _mark(at: Vector2) -> void:
	var r := _pin_r()
	_top.draw_circle(at + Vector2(0, r * 0.1), r * 1.12, Color(0, 0, 0, 0.45))
	_top.draw_circle(at, r * 1.08, Color(0.08, 0.08, 0.1))
	_top.draw_circle(at, r * 0.95, Color("#c9c2b2"))
	var f := get_theme_default_font()
	var fs := int(r * 1.5)
	var w := f.get_string_size("?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	_top.draw_string_outline(f, at + Vector2(-w * 0.5, fs * 0.36), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, maxi(1, fs / 12), Color("#14151a"))
	_top.draw_string(f, at + Vector2(-w * 0.5, fs * 0.36), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("#14151a"))


func _pin(at: Vector2, icon_name: String, asset: String, col: Color, strong: bool, alpha: float, r: float) -> void:
	_top.draw_circle(at + Vector2(0, r * 0.1), r * 1.12, Color(0, 0, 0, 0.45 * alpha))
	_top.draw_circle(at, r * 1.08, Color(1, 1, 1, alpha) if strong else Color(0.08, 0.08, 0.1, alpha))
	var tex := _picture(asset)
	if tex != null:
		_top.draw_circle(at, r * 0.98, Color(col, alpha))
		_round(at, r * 0.86, tex, alpha)
		return
	_top.draw_circle(at, r * 0.95, Color(col, alpha))
	var s := r * 1.25
	_top.draw_texture_rect(UI.icon(icon_name if UI.has_icon(icon_name) else "map-pin", 32, Color("#14151a")), Rect2(at - Vector2(s, s) * 0.5, Vector2(s, s)), false, Color(1, 1, 1, alpha))


## Own picture of a place or the party (null = none or not there yet).
func _picture(asset: String) -> Texture2D:
	if asset.is_empty():
		return null
	if not _pics.has(asset):
		_pics[asset] = null
		if Library.has_item(asset):
			Library.request_thumbnail(asset, func(tex: Variant) -> void:
				if is_instance_valid(self) and tex is Texture2D:
					_pics[asset] = tex
					queue_redraw(), 256)
	return _pics[asset]


## The middle of a picture as a disc.
func _round(at: Vector2, r: float, tex: Texture2D, alpha: float) -> void:
	var t := tex.get_size()
	var k := Vector2(minf(t.x, t.y) / t.x, minf(t.x, t.y) / t.y) * 0.5
	var points := PackedVector2Array()
	var uvs := PackedVector2Array()
	for i in 40:
		var d := Vector2.from_angle(TAU * i / 40.0)
		points.append(at + d * r)
		uvs.append(Vector2(0.5, 0.5) + d * k)
	_top.draw_polygon(points, PackedColorArray([Color(1, 1, 1, alpha)]), uvs, tex)


func _draw_path(points: PackedVector2Array, col: Color, on: bool) -> void:
	if points.is_empty():
		return
	var line := PackedVector2Array()
	for p in points:
		line.append(to_screen(p))
	if on and _cursor != Vector2.INF and (mode != "scale" or points.size() < 2):
		if mode == "measure":
			for p in _onward(_cursor, Input.is_key_pressed(KEY_ALT)):
				line.append(to_screen(p))
		else:
			line.append(_cursor)
	if line.size() > 1:
		_top.draw_polyline(line, Color(0, 0, 0, 0.6), UI.s(6), true)
		_top.draw_polyline(line, col, UI.s(3), true)
	for p in points:
		_top.draw_circle(to_screen(p), UI.s(5), Color.BLACK)
		_top.draw_circle(to_screen(p), UI.s(3.5), col)


## Player display: "Day 2 of 4" while the party is on the road (of a journey day by day also between the days).
func _draw_counter() -> void:
	var text := AtlasWalk.counter() if AtlasWalk.is_walking(cid, map_id) else (str(AtlasTrip.of(cid)["label"]) if AtlasTrip.is_on(cid, map_id) else "")
	if text.is_empty():
		return
	var f := get_theme_default_font()
	var fs := maxi(12, int(UI.s(20) * pin_scale))
	var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var box := Rect2(size.x * 0.5 - w * 0.5 - fs, fs * 0.8, w + fs * 2.0, fs * 1.9)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.07, 0.09, 0.86)
	sb.set_corner_radius_all(int(fs * 0.95))
	sb.border_color = Color("#f4ead2")
	sb.set_border_width_all(maxi(1, int(fs * 0.08)))
	_top.draw_style_box(sb, box)
	_top.draw_string(f, Vector2(box.position.x + fs, box.get_center().y + fs * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("#f4ead2"))


## Name below a pin; its size is a setting of the map or the world.
func _label(below: Vector2, text: String, px: float, alpha: float) -> void:
	if player and not bool(look()["places"]):
		return
	var fs := _name_px(px)
	_text(below + Vector2(0, fs * 0.8 + _pin_r() * 0.15), text, fs, Color(1, 1, 1, alpha))


## Name of a region or route; its size follows the names of the map.
func write(ci: CanvasItem, at: Vector2, text: String, px: float, col: Color) -> void:
	_text(at, text, _name_px(px), col, ci)


func _text(at: Vector2, text: String, font_size: float, col: Color, ci: CanvasItem = _top) -> void:
	var f := get_theme_default_font()
	var fs := maxi(8, int(font_size))
	var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var pos := at + Vector2(-w * 0.5, fs * 0.35)
	ci.draw_string_outline(f, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, maxi(3, fs / 3), Color(0, 0, 0, 0.85 * col.a))
	ci.draw_string(f, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
