class_name StartMap
extends Control
## The moving background of the start screen. On a world map the view wanders from place to place without end (one leg
## every LEG seconds, gently speeding up and slowing down); show_tour() with a place flies there faster (FLY) and the
## tour goes on from it. Another world map fades in over the old one. The parties of the campaigns are pins on the map
## (a pulsing ring, a dot and a label), only the highlighted ones are shown.
## Without a world map: a picture (show_picture, drawn blurred with a slow drift) or nothing (show_none: the design's
## background behind this control shows).
## `motion` false: no tour and no drift, a new place is shown at once (Settings → Start screen).
## The tour and the drift slow down to a stop while another app is in front and after IDLE_S without input, and go on from
## there with the next input: the window is not drawn again without end while nobody looks.

const LEG := 7.0
const FLY := 2.8
const FADE := 1.4
## Where on the control the place in view is put (the title area is on the left, the tiles at the bottom).
const FOCUS := Vector2(0.66, 0.40)
## Zoom per leg (1 = the map just covers the control), so that the tour breathes a little.
const ZOOMS := [1.9, 2.25, 1.8, 2.1, 1.95, 2.3, 1.85]
## The map is drawn a little darker, so that the texts on it stay readable.
const SHADE := Color(0.74, 0.74, 0.74)
const PICTURE_SHADE := Color(0.62, 0.62, 0.62)
## How far the view follows the pointer (logical px).
const PARALLAX := Vector2(26, 18)
const DRIFT_S := 1.0 / 31.0      # the drift needs no more than 30 pictures a second
const IDLE_S := 30.0
const EASE_S := 1.5              # seconds the tour takes to stop and to set off again
## Longer side of the world map behind the start screen, px, at least (memory: ~58 MB instead of ~220 MB); see map_side().
const MAP_SIDE := 4096

var motion := true
## Where on the control the place in view is put (FOCUS; the start screen moves it right of its title area when the
## window is narrow).
var focus := FOCUS
## Rects (local px) the start screen lays its title area, "Next steps", tabs and tiles over: a pin there is not drawn,
## its label goes to the other side of the pin or is left out.
var avoid: Array[Rect2] = []
var _layers: Array = []          # [{key, kind ("map" | "picture"), tex, tour, idx, from, to, t, dur, alpha, fade, pins: {cid: alpha}, want: {cid: true}}]
var _time := 0.0
var _par := Vector2.ZERO
var _par_target := Vector2.ZERO
var _since := 0.0                # seconds since the last redraw
var _drawn: Array = []           # _look() of the last redraw
var _waiting := false            # a map was asked for and is not here yet
var _request := 0                # newest texture request (an older answer arriving late is dropped)
var _focused := true             # this app is in front
var _idle := 0.0                 # seconds without input
var _pace := 1.0                 # how fast the tour and the drift go: 0 = at rest … 1


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	visibility_changed.connect(_on_shown)
	set_process(is_visible_in_tree())
	set_process_input(is_visible_in_tree())


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_focused = false
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_focused = true
		_idle = 0.0


func _input(_event: InputEvent) -> void:
	_idle = 0.0


## Longer side in px a picture behind the start screen is read at: a wide screen needs more than MAP_SIDE. By the screen, not
## by the window: StartWindow reads ahead before the window has its size (the same size = one decode), and a window that is
## enlarged later stays sharp.
static func map_side(screen: int) -> int:
	var s := DisplayServer.screen_get_size(screen)
	return clampi(maxi(s.x, s.y), MAP_SIDE, Library.MAX_TEXTURE_PX)


## The picture of the world map: a Library picture reduced to map_side(), or a map file drawn once (AtlasImage).
func _request_map(asset_id: String, cb: Callable) -> void:
	if str(Library.get_item(asset_id).get("kind", "map")) == "map":
		AtlasImage.request(asset_id, cb)
	else:
		Library.request_texture(asset_id, cb, map_side(get_window().current_screen if is_inside_tree() else DisplayServer.SCREEN_OF_MAIN_WINDOW))


## A large world map takes up to ~200 MB: some seconds after another view was opened it is let go of, and loaded again
## when the start screen comes back.
const REST_S := 10.0
var _hides := 0


func _on_shown() -> void:
	var on := is_visible_in_tree()
	set_process(on)
	set_process_input(on)
	_idle = 0.0
	_hides += 1
	if on:
		_reload()
		return
	var h := _hides
	await get_tree().create_timer(REST_S).timeout
	if h == _hides:
		rest()


## Let go of the maps (the layers stay, without their picture).
func rest() -> void:
	var any := false
	for l: Dictionary in _layers:
		if str(l["kind"]) == "map" and l["tex"] != null:
			l["tex"] = null
			any = true
	if any:
		queue_redraw()                       # the drawing holds the picture too
		Library.drop_unused_textures_soon()


## The map on top again, where the tour was.
func _reload() -> void:
	if _layers.is_empty():
		return
	var top: Dictionary = _layers.back()
	if str(top["kind"]) != "map" or top["tex"] != null or float(top["fade"]) < 0.0:
		return
	var n := _request + 1
	_request = n
	_request_map(str(top["tour"]["asset_id"]), func(tex: Variant) -> void:
		if n == _request and is_instance_valid(self) and tex is Texture2D:
			top["tex"] = tex
			top["alpha"] = 0.0 if motion else 1.0
			queue_redraw())


## Wander over the world map of `tour` (StartData.tour). focus: a position on the map to fly to (null = keep going, or
## the first place for a new map). show_pins: the campaign ids whose pins are shown.
func show_tour(tour: Dictionary, focus: Variant = null, show_pins: Array = []) -> void:
	if tour.is_empty():
		show_none()
		return
	var key := "map:" + str(tour["asset_id"])
	var top: Dictionary = _layers.back() if not _layers.is_empty() else {}
	if not top.is_empty() and str(top["key"]) == key and top["tex"] != null:
		top["tour"] = tour
		_set_pins(top, show_pins)
		if focus is Vector2:
			_fly(top, focus, FLY)
		return
	var layer := _new_layer(key, "map")
	layer["tour"] = tour
	_set_pins(layer, show_pins)
	var start: Vector2 = focus if focus is Vector2 else (tour["stops"][0]["pos"] if not (tour["stops"] as Array).is_empty() else Vector2(0.5, 0.5))
	layer["idx"] = StartData.nearest(tour["stops"], start)
	layer["from"] = {"c": start, "z": float(ZOOMS[0]) * 0.85}
	layer["to"] = {"c": start, "z": float(ZOOMS[0])}
	layer["dur"] = FLY if motion else 0.0
	var n := _request + 1
	_request = n
	_waiting = true
	_request_map(str(tour["asset_id"]), func(tex: Variant) -> void:
		if n != _request or not is_instance_valid(self):
			return
		_waiting = false
		if not (tex is Texture2D):
			return
		if str(App.get_setting(StartWindow.LAST_MAP, "")) != str(tour["asset_id"]):
			App.set_setting(StartWindow.LAST_MAP, str(tour["asset_id"]))      # read first at the next start
		layer["tex"] = tex
		_push(layer))


## A picture instead of a map (already blurred, see blurred()); null = show_none().
func show_picture(key: String, tex: Texture2D) -> void:
	_request += 1
	_waiting = false
	if tex == null:
		show_none()
		return
	if not _layers.is_empty() and str((_layers.back() as Dictionary)["key"]) == "pic:" + key:
		return
	var layer := _new_layer("pic:" + key, "picture")
	layer["tex"] = tex
	_push(layer)


## Nothing: every layer fades out.
func show_none() -> void:
	_request += 1
	_waiting = false
	for l: Dictionary in _layers:
		l["fade"] = -1.0


## The layer on top shows `pins` (campaign ids) only.
func highlight(pins: Array) -> void:
	if not _layers.is_empty():
		_set_pins(_layers.back(), pins)


func _new_layer(key: String, kind: String) -> Dictionary:
	return {"key": key, "kind": kind, "tex": null, "tour": {}, "idx": 0, "from": {"c": Vector2(0.5, 0.5), "z": 1.0},
		"to": {"c": Vector2(0.5, 0.5), "z": 1.0}, "t": 0.0, "dur": 0.0, "alpha": 0.0, "fade": 1.0, "pins": {}, "want": {}}


## Is a map still on its way?
func is_waiting() -> bool:
	return _waiting


## No fading: the newest picture is there at once (app start).
func finish_fade() -> void:
	for l: Dictionary in _layers:
		l["alpha"] = 1.0 if float(l["fade"]) > 0.0 else 0.0
	queue_redraw()


func _push(layer: Dictionary) -> void:
	if _layers.any(func(l: Dictionary) -> bool: return is_same(l, layer)):
		return                               # the sharp picture after the thumbnail (AtlasImage calls twice): only exchanged
	for l: Dictionary in _layers:
		l["fade"] = -1.0
	layer["fade"] = 1.0
	if not motion:
		layer["alpha"] = 1.0
		for l: Dictionary in _layers:
			l["alpha"] = 0.0
	_layers.append(layer)


func _set_pins(layer: Dictionary, show: Array) -> void:
	var want := {}
	for cid: Variant in show:
		want[str(cid)] = true
	layer["want"] = want


## Fly from where the view is now to `pos` (the zoom of the next leg).
func _fly(layer: Dictionary, pos: Vector2, dur: float) -> void:
	layer["from"] = _camera(layer)
	var stops: Array = (layer["tour"] as Dictionary).get("stops", [])
	var i := StartData.nearest(stops, pos)
	layer["idx"] = maxi(i, 0)
	layer["to"] = {"c": pos, "z": float(ZOOMS[layer["idx"] % ZOOMS.size()])}
	layer["t"] = 0.0
	layer["dur"] = dur if motion else 0.0


## Where the view of a layer is now: {c: centre on the map (0..1), z: zoom}.
func _camera(layer: Dictionary) -> Dictionary:
	var dur := float(layer["dur"])
	var k := 1.0 if dur <= 0.0 else clampf(float(layer["t"]) / dur, 0.0, 1.0)
	k = k * k * (3.0 - 2.0 * k)                      # smoothstep: speeds up, slows down
	var a: Dictionary = layer["from"]
	var b: Dictionary = layer["to"]
	return {"c": (a["c"] as Vector2).lerp(b["c"], k), "z": lerpf(float(a["z"]), float(b["z"]), k)}


func _process(delta: float) -> void:
	_idle += delta
	_pace = move_toward(_pace, 1.0 if _focused and _idle < IDLE_S else 0.0, delta / EASE_S)
	var slow := delta * smoothstep(0.0, 1.0, _pace)          # the time of the tour and the drift
	_time += slow
	var target := Vector2.ZERO
	if motion and get_viewport() != null:
		var m := get_local_mouse_position() / size.max(Vector2.ONE) - Vector2(0.5, 0.5)
		target = -Vector2(clampf(m.x, -0.5, 0.5) * UI.s(PARALLAX.x), clampf(m.y, -0.5, 0.5) * UI.s(PARALLAX.y))
	_par_target = target
	_par = _par.lerp(target, clampf(delta * 2.5, 0.0, 1.0))
	var gone: Array = []
	for l: Dictionary in _layers:
		var a := float(l["alpha"]) + float(l["fade"]) * delta / FADE
		l["alpha"] = clampf(a, 0.0, 1.0)
		if float(l["fade"]) < 0.0 and float(l["alpha"]) <= 0.0:
			gone.append(l)
			continue
		for cid: String in (l["want"] as Dictionary).keys() + (l["pins"] as Dictionary).keys():
			var on := (l["want"] as Dictionary).has(cid)
			l["pins"][cid] = clampf(float(l["pins"].get(cid, 0.0)) + (delta if on else -delta) / 0.7, 0.0, 1.0)
		if str(l["kind"]) != "map" or l["tex"] == null:
			continue
		l["t"] = float(l["t"]) + (delta if is_equal_approx(float(l["dur"]), FLY) else slow)      # a flight always arrives
		if motion and float(l["t"]) >= float(l["dur"]):
			_next_leg(l)
	for l: Dictionary in gone:
		_layers.erase(l)
	# the slow drift is drawn 30 times a second, what moves fast in every frame, and a still picture only when it changed
	_since += delta
	var look := _look()
	if look != _drawn or is_moving() or (is_drifting() and _since >= DRIFT_S):
		_drawn = look
		_since = 0.0
		queue_redraw()


## What the picture depends on besides time (a change is drawn at once).
func _look() -> Array:
	var out: Array = [avoid.duplicate(), focus, motion]
	for l: Dictionary in _layers:
		# not the picture itself: a kept reference would hold its memory after rest()
		out.append([l["key"], (l["tex"] as Texture2D).get_instance_id() if l["tex"] != null else 0, l["alpha"], (l["pins"] as Dictionary).duplicate()])
	return out


## On to the next place of the tour (or, with one place, a little to and fro around it).
func _next_leg(layer: Dictionary) -> void:
	var stops: Array = (layer["tour"] as Dictionary).get("stops", [])
	layer["from"] = _camera(layer)
	layer["t"] = 0.0
	layer["dur"] = LEG
	if stops.size() >= 2:
		layer["idx"] = (int(layer["idx"]) + 1) % stops.size()
		layer["to"] = {"c": stops[layer["idx"]]["pos"], "z": float(ZOOMS[layer["idx"] % ZOOMS.size()])}
	else:
		var c: Vector2 = (layer["from"] as Dictionary)["c"]
		var home: Vector2 = stops[0]["pos"] if not stops.is_empty() else Vector2(0.5, 0.5)
		layer["to"] = {"c": home + Vector2(0.04, 0.02) if c.distance_to(home) < 0.01 else home, "z": 1.9}


func _draw() -> void:
	for l: Dictionary in _layers:
		if l["tex"] == null or float(l["alpha"]) <= 0.0:
			continue
		if str(l["kind"]) == "map":
			_draw_map(l)
		else:
			_draw_picture(l)


## The map so that the place in view sits at `focus`; it always covers the whole control (near the edges of the map the
## place moves away from FOCUS instead of showing an empty border).
func _draw_map(l: Dictionary) -> void:
	var tex: Texture2D = l["tex"]
	var ts := Vector2(tex.get_size())
	if ts.x <= 0.0 or ts.y <= 0.0:
		return
	var cam := _camera(l)
	var drift := 1.0 + (0.03 * sin(_time / 9.0) if motion else 0.0)
	var s := maxf(size.x / ts.x, size.y / ts.y) * float(cam["z"]) * drift
	var ds := ts * s
	var pos := size * focus + _par - (cam["c"] as Vector2) * ds
	pos.x = clampf(pos.x, size.x - ds.x, 0.0)
	pos.y = clampf(pos.y, size.y - ds.y, 0.0)
	var a := float(l["alpha"])
	draw_texture_rect(tex, Rect2(pos, ds), false, Color(SHADE, a))
	for p: Dictionary in (l["tour"] as Dictionary).get("pins", []):
		var pa := float((l["pins"] as Dictionary).get(str(p["cid"]), 0.0)) * a
		if pa > 0.0:
			_draw_pin(pos + (p["pos"] as Vector2) * ds, p, pa)


func _draw_pin(at: Vector2, p: Dictionary, a: float) -> void:
	if _blocked(Rect2(at - Vector2.ONE * UI.s(9), Vector2.ONE * UI.s(18))):
		return
	var col: Color = p["color"]
	var k := fmod(_time, 2.4) / 2.4 if motion else 0.35
	draw_arc(at, lerpf(UI.s(6), UI.s(30), k), 0.0, TAU, 48, Color(col, a * (1.0 - k)), UI.s(2), true)
	draw_circle(at, UI.s(9), Color(AppTheme.BG.darkened(0.5), a))
	draw_circle(at, UI.s(6), Color(col, a))
	var label := str(p["label"])
	var text := "%s · %s" % [p["name"], label] if not label.is_empty() else str(p["name"])
	var font := get_theme_default_font()
	var fs := UI.s(13)
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var box := Rect2(at + Vector2(UI.s(20), -UI.s(15)), Vector2(tw + UI.s(22), UI.s(30)))
	if _blocked(box) or box.end.x > size.x:
		box.position.x = at.x - UI.s(20) - box.size.x
		if _blocked(box) or box.position.x < 0.0:
			return                            # no room beside the pin: the pin alone
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(AppTheme.BG.darkened(0.45), 0.86 * a)
	sb.border_color = Color(col, a)
	sb.set_border_width_all(maxi(1, UI.s(1)))
	sb.set_corner_radius_all(UI.s(6))
	draw_style_box(sb, box)
	draw_string(font, box.position + Vector2(UI.s(11), (box.size.y + font.get_ascent(fs) - font.get_descent(fs)) * 0.5), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(AppTheme.TEXT, a))


func _blocked(r: Rect2) -> bool:
	for x: Rect2 in avoid:
		if x.intersects(r):
			return true
	return false


## A blurred picture that covers the control and drifts slowly (zoom and a little sideways).
func _draw_picture(l: Dictionary) -> void:
	var tex: Texture2D = l["tex"]
	var ts := Vector2(tex.get_size())
	if ts.x <= 0.0 or ts.y <= 0.0:
		return
	var z := 1.12 + (0.06 * sin(_time / 14.0) if motion else 0.0)
	var s := maxf(size.x / ts.x, size.y / ts.y) * z
	var ds := ts * s
	var pos := (size - ds) * 0.5 + _par + (Vector2(sin(_time / 17.0), cos(_time / 21.0)) * UI.s(14) if motion else Vector2.ZERO)
	draw_texture_rect(tex, Rect2(pos, ds), false, Color(PICTURE_SHADE, float(l["alpha"])))


## A soft, blurred copy of a picture for the background (small in memory: it is drawn large with linear filtering).
static func blurred(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	var w := 28
	var h := maxi(1, int(round(float(img.get_height()) * w / maxf(1.0, float(img.get_width())))))
	img.resize(w, h, Image.INTERPOLATE_LANCZOS)
	img.resize(w * 12, h * 12, Image.INTERPOLATE_CUBIC)
	return ImageTexture.create_from_image(img)


## The slow tour of the map / drift of the picture (false while it rests).
func is_drifting() -> bool:
	return motion and _pace > 0.0 and not _layers.is_empty()


## True while something moves fast: fading, pins, a flight to another place, following the pointer (the view draws every
## frame only then).
func is_moving() -> bool:
	if not _layers.is_empty() and _par.distance_to(_par_target) > 0.5:
		return true
	for l: Dictionary in _layers:
		if str(l["kind"]) == "map" and is_equal_approx(float(l["dur"]), FLY) and float(l["t"]) < FLY:
			return true
		var a := float(l["alpha"])
		if (float(l["fade"]) > 0.0 and a < 1.0) or (float(l["fade"]) < 0.0 and a > 0.0):
			return true
		for v: float in (l["pins"] as Dictionary).values():
			if v > 0.0 and v < 1.0:
				return true
	return false
