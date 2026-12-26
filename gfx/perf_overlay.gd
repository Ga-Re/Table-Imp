class_name PerfOverlay
extends Control
## The performance display of Settings → "Graphics & performance": a small box in a corner with pictures per second
## and the time of one picture (PerfMeter holds the rules for honest numbers). One sits on each adopted map view of the
## main window while "main.meter" is on, one on the player window while "tv.meter" is on (PlayWindow.set_meter).
##
## It must not cost anything while the app idles, and must not keep the app or the player display from resting:
##   * It never processes. Pictures are counted where they are drawn anyway: in RenderingServer.frame_post_draw (the
##     main window, while the box is visible) or by the owner (PlayWindow tells every picture of its window). With
##     each of them goes the turn of the main loop (frame), so the meters know a long frame from a pause.
##   * The text changes at most every STEP seconds, through a one-shot timer that a counted picture starts. Without
##     pictures no timer runs.
##   * A new text needs one picture of its own. While the app draws anyway that picture is one of many and counts.
##     Once the app has gone quiet it stands alone: it is not counted and starts no timer, so after the last text
##     ("At rest", with the times of the last run) nothing follows.
##
## Numbers, units and the words "At rest", "last", "longest", "Map" only: nothing of the game, so the players may see it.

const STEP := 0.5
## A picture younger than this at the timer: the app is still drawing, show new numbers and look again.
const FRESH_USEC := 100000

## Pictures of the window this box sits in.
var meter := PerfMeter.new()
## A second line: the players' map pictures among them (player window only; null = no such line).
var map_meter: PerfMeter
## Callable() -> Vector2i: the pixels the map is drawn in, shown in the last line (not valid = no such line).
var pixels: Callable = Callable()
## Called after the text changed (PlayWindow: the window owes one picture). Not valid = the redraw of this control
## is enough.
var told: Callable = Callable()
## Text height and distance from the top left corner, in px of this window.
var font_px := 13.0
var margin := 10.0
## true: font_px and margin are meant for a picture of 1920 x 1080 and grow with this control (the player window has
## no UI scale of its own: its texts are sized from the display, PlayWindow.k()).
var by_size := false
## The box sits in the bottom left corner instead of the top left one.
var bottom := false
## Count the frames the app draws by itself while this box is visible (main window). false: the owner calls count().
var auto := true

var _lines := PackedStringArray()
var _timer: Timer
var _own := false                            # the next picture may be the one our own text asked for
var _hooked := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(_on_step)
	add_child(_timer)
	set_process(false)


func _enter_tree() -> void:
	if auto and not _hooked:
		_hooked = true
		RenderingServer.frame_post_draw.connect(_on_frame)
	_first.call_deferred()


## Switched on while nothing is drawn: the box says so at once instead of staying empty until the next picture.
func _first() -> void:
	if is_inside_tree() and _lines.is_empty():
		_show(Time.get_ticks_usec())


func _exit_tree() -> void:
	if _hooked:
		_hooked = false
		RenderingServer.frame_post_draw.disconnect(_on_frame)
	_timer.stop()


func _on_frame() -> void:
	if is_visible_in_tree():                 # hidden (another view is shown): its frames are told as turns without one
		var now := Time.get_ticks_usec()
		frame(Engine.get_process_frames(), now)
		count(now)


## The app draws a frame in this turn of its main loop, whether this window's picture is part of it or not (the owner
## of a box that is not `auto` calls it for every frame of the app, before count). PerfMeter.frame says why.
func frame(turn: int, now_usec: int = -1) -> void:
	meter.frame(turn, now_usec)
	if map_meter != null:
		map_meter.frame(turn, now_usec)


## The longest time the owner holds a picture back on purpose while the app draws on (PerfMeter.pace_usec).
func pace(usec: int) -> void:
	meter.pace_usec = usec
	if map_meter != null:
		map_meter.pace_usec = usec


## A picture of this window. with_map: the players' map was rendered for it (second line).
func count(now_usec: int, with_map: bool = false) -> void:
	if _own:
		_own = false
		var gap := now_usec - meter.last_usec()
		# alone after a pause, or out of the rhythm of the pictures before it: the picture our text asked for
		if not meter.consecutive() and (meter.last_usec() < 0 or gap > PerfMeter.PAUSE_USEC or gap > 2 * maxi(meter.last_gap_usec(), 1)):
			meter.cut()
			if map_meter != null:
				map_meter.cut()
			return
	meter.add(now_usec)
	if with_map and map_meter != null:
		map_meter.add(now_usec)
	if _timer.is_stopped() and _timer.is_inside_tree():
		_timer.start(STEP)


func _on_step() -> void:
	step(Time.get_ticks_usec())


## The timer rang (tests pass their own time): new numbers while pictures still come, "At rest" once they stopped.
func step(now_usec: int) -> void:
	var age := now_usec - meter.last_usec()
	if meter.last_usec() >= 0 and age < FRESH_USEC:
		_show(now_usec)
		_again(STEP)
	elif meter.last_usec() >= 0 and age < PerfMeter.REST_USEC:
		_again((PerfMeter.REST_USEC - age) / 1000000.0 + 0.02)
	else:
		_show(now_usec)


func _again(sec: float) -> void:
	if _timer.is_inside_tree():
		_timer.start(sec)


## The lines as they would read now.
func lines(now_usec: int) -> PackedStringArray:
	var out := PackedStringArray([PerfMeter.line(meter.read(now_usec))])
	var px := ""
	if pixels.is_valid():
		var s: Vector2i = pixels.call()
		px = "%d × %d px" % [s.x, s.y]
	if map_meter != null:
		out.append("%s: %s" % [I18n.t("Map##meter"), PerfMeter.line(map_meter.read(now_usec))])
	if not px.is_empty():
		out.append(px)
	return out


## What stands in the box right now (tests, drivers).
func shown() -> PackedStringArray:
	return _lines


func _show(now_usec: int) -> void:
	var next := lines(now_usec)
	if next == _lines:
		return
	_lines = next
	_own = true
	queue_redraw()
	if told.is_valid():
		told.call()


func _font() -> Font:
	var f := get_theme_default_font()
	return f if f != null else ThemeDB.fallback_font


func _draw() -> void:
	if _lines.is_empty():
		return
	var f := _font()
	var kk := maxf(0.25, minf(size.x / 1920.0, size.y / 1080.0)) if by_size else 1.0
	var px := font_px * kk
	var fs := maxi(8, int(px))
	var pad := px * 0.55
	var row := f.get_height(fs) + px * 0.1
	var w := 0.0
	for l in _lines:
		w = maxf(w, f.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var box := Rect2(Vector2(margin, margin) * kk, Vector2(w + pad * 2.0, row * _lines.size() + pad * 2.0))
	if bottom:
		box.position.y = size.y - margin * kk - box.size.y
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.035, 0.05, 0.78)
	sb.set_corner_radius_all(int(px * 0.4))
	draw_style_box(sb, box)
	for i in _lines.size():
		draw_string(f, box.position + Vector2(pad, pad + row * i + f.get_ascent(fs)), _lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			Color(1, 1, 1, 0.92) if i == 0 else Color(1, 1, 1, 0.7))
