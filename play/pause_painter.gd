class_name PausePainter
extends RefCounted
## Draws the pause screen: on the player display (PlayWindow) and small in the choice of the pictures (PauseDialog).
##   Layer   the picture: moves very slowly, what flies through the air, a new picture fades in
##   words() the clock or the titles over it, at one of PausePics.CLOCKS

const WHITE := Color("#f1efe9")
## The picture is always a little larger than the screen, so that it can move: 2 to 8 %.
const ZOOM := Vector2(1.02, 1.08)
const ROUND := 110.0                     # seconds until the picture is where it was
const FADE := 1.2


class Layer:
	extends Control
	## Something moves (true) or everything stands still: the window's picture is drawn again and again only meanwhile.
	signal moving(on: bool)

	var tex: Texture2D
	var motion := true
	var air := ""
	var _old: Texture2D
	var _old_time := 0.0
	var _fade := 1.0
	var _time := 0.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip_contents = true
		set_process(false)
		visibility_changed.connect(_sync)

	func _enter_tree() -> void:
		_sync.call_deferred()

	func _exit_tree() -> void:
		if is_processing():
			set_process(false)
			moving.emit(false)

	func setup(p_motion: bool, p_air: String) -> void:
		motion = p_motion
		air = p_air if p_motion else ""
		_sync()

	## A sharper version of the same picture (same = true) simply takes its place.
	func show_picture(t: Texture2D, same := false) -> void:
		if t == tex:
			return
		if not same:
			_old = tex
			_old_time = _time
			_fade = 0.0 if tex != null and is_visible_in_tree() else 1.0
			_time = 0.0
		tex = t
		_sync()

	func _sync() -> void:
		var on := is_visible_in_tree() and size.x > 1.0 and (_fade < 1.0 or (tex != null and (motion or not air.is_empty())))
		if on != is_processing():
			set_process(on)
			moving.emit(on)
		queue_redraw()

	func _process(delta: float) -> void:
		_time += minf(delta, 0.1)
		if _fade < 1.0:
			_old_time += minf(delta, 0.1)
			_fade = minf(1.0, _fade + delta / PausePainter.FADE)
			if _fade >= 1.0:
				_old = null
				_sync()
		queue_redraw()

	func _draw() -> void:
		var part := smoothstep(0.0, 1.0, _fade)
		if _old != null and part < 1.0:
			PausePainter.picture(self, _old, _old_time if motion else 0.0, 1.0)
		if tex == null:
			return
		PausePainter.picture(self, tex, _time if motion else 0.0, part)
		if not air.is_empty():
			PausePainter.draw_air(self, air, _time, part * minf(1.0, _time / 2.0))


## The part of the picture that is seen after `time` seconds. It starts in the middle and at rest.
static func region(ts: Vector2, box: Vector2, time: float) -> Rect2:
	var a := TAU * time / ROUND
	var zoom := lerpf(ZOOM.x, ZOOM.y, 0.5 - 0.5 * cos(a))
	var part := box / maxf(box.x / ts.x, box.y / ts.y) / zoom
	var free := ts - part
	# where the picture is much wider or higher than the screen it moves only a little, too
	var way := Vector2(minf(free.x, ts.x * 0.08), minf(free.y, ts.y * 0.08))
	return Rect2(free * 0.5 + way * 0.35 * Vector2(sin(a * 2.0), sin(a)), part)


static func picture(ci: CanvasItem, tex: Texture2D, time: float, alpha: float) -> void:
	var ts := tex.get_size()
	var box: Vector2 = (ci as Control).size
	if ts.x > 0.0 and ts.y > 0.0:
		ci.draw_texture_rect_region(tex, Rect2(Vector2.ZERO, box), region(ts, box, time), Color(1, 1, 1, alpha))

# ================================================================ air

static func _rand(i: int, k: int) -> float:
	return fposmod(sin(float(i) * 127.1 + float(k) * 311.7) * 43758.5453, 1.0)


static var _glow: GradientTexture2D

static func _soft() -> Texture2D:
	if _glow == null:
		var g := Gradient.new()
		g.set_color(0, Color.WHITE)
		g.set_color(1, Color(1, 1, 1, 0))
		g.add_point(0.35, Color(1, 1, 1, 0.55))
		_glow = GradientTexture2D.new()
		_glow.gradient = g
		_glow.width = 48
		_glow.height = 48
		_glow.fill = GradientTexture2D.FILL_RADIAL
		_glow.fill_from = Vector2(0.5, 0.5)
		_glow.fill_to = Vector2(1.0, 0.5)
	return _glow


static func _dot(ci: CanvasItem, at: Vector2, r: float, col: Color) -> void:
	ci.draw_texture_rect(_soft(), Rect2(at - Vector2(r, r), Vector2(r, r) * 2.0), false, col)


## Everything follows from the time: nothing has to be remembered, and it is the same everywhere.
static func draw_air(ci: Control, kind: String, time: float, alpha: float) -> void:
	var s := ci.size
	var k := maxf(0.12, minf(s.x / 1920.0, s.y / 1080.0))
	match kind:
		"sparks":
			for i in 54:
				var life := lerpf(4.0, 9.0, _rand(i, 1))
				var t := fposmod(time / life + _rand(i, 2), 1.0)
				var turn := floorf(time / life + _rand(i, 2))      # comes back somewhere else
				var x := s.x * _rand(i + int(turn) * 53, 3) + sin(t * 9.0 + i) * 26.0 * k + t * 60.0 * k * (_rand(i, 4) - 0.3)
				var y := s.y * lerpf(1.02, 0.25 + 0.5 * _rand(i, 5), t)
				var a := alpha * sin(PI * minf(1.0, t * 1.02)) * (0.65 + 0.35 * sin(time * (7.0 + i % 5) + i))
				var hot := Color("#ffd48a").lerp(Color("#ff7a2e"), t)
				_dot(ci, Vector2(x, y), 18.0 * k, Color(hot, a * 0.4))
				_dot(ci, Vector2(x, y), lerpf(4.0, 7.0, _rand(i, 6)) * k, Color(hot.lightened(0.35), a))
		"snow":
			for i in 120:
				var near := _rand(i, 1)
				var fall := lerpf(24.0, 9.0, near)
				var t := fposmod(time / fall + _rand(i, 2), 1.0)
				var x := fposmod(_rand(i, 3) + 0.05 * sin(time * 0.35 + i) + time * 0.004 * (1.0 + near), 1.0) * (s.x + 40.0 * k) - 20.0 * k
				_dot(ci, Vector2(x, lerpf(-0.03, 1.03, t) * s.y), lerpf(3.0, 9.5, near * near) * k, Color(0.94, 0.97, 1.0, alpha * lerpf(0.4, 0.85, near)))
		"rain":
			for i in 130:
				var near := _rand(i, 1)
				var t := fposmod(time / lerpf(1.1, 0.62, near) + _rand(i, 2), 1.0)
				var len := lerpf(24.0, 62.0, near) * k
				var turn := int(floorf(time / lerpf(1.1, 0.62, near) + _rand(i, 2)))
				var at := Vector2(_rand(i + turn % 97 * 31, 3) * (s.x + 80.0 * k), lerpf(-0.08, 1.05, t) * s.y)
				ci.draw_line(at, at + Vector2(-0.10, 1.0) * len, Color(0.8, 0.88, 0.95, alpha * lerpf(0.07, 0.2, near)), maxf(1.0, 1.6 * k), true)
		"dust":
			for i in 44:
				var slow := lerpf(38.0, 70.0, _rand(i, 1))
				var x := fposmod(_rand(i, 2) + time / slow * (0.4 if i % 2 == 0 else -0.3) + 0.02 * sin(time * 0.2 + i), 1.0)
				var y := fposmod(_rand(i, 3) - time / slow * 0.35 + 0.02 * sin(time * 0.27 + i * 2.0), 1.0)
				var a := alpha * (0.12 + 0.30 * (0.5 + 0.5 * sin(time * lerpf(0.3, 0.9, _rand(i, 4)) + i))) * sin(PI * x) * sin(PI * y)
				_dot(ci, Vector2(x, y) * s, lerpf(3.0, 8.0, _rand(i, 5)) * k, Color(1.0, 0.93, 0.78, a))

# ================================================================ clock and titles

## o: {place: corner | strip | centre, sub (campaign), title (scene), left (seconds, -1 = no clock), length, until, edge (px the
## window's frame takes), picture (there is one), rule: Callable(ci, centre, width, k)}
static func words(ci: Control, o: Dictionary, font: Font, title_font: Font) -> void:
	var k := maxf(0.05, minf(ci.size.x / 1920.0, ci.size.y / 1080.0))
	if title_font == null:
		title_font = font
	match str(o["place"]):
		"corner": _corner(ci, o, font, title_font, k)
		"strip": _strip(ci, o, font, title_font, k)
		_: _centre(ci, o, font, title_font, k)


## Darker towards the lower edge, so that light words stand on it; `left` = also away from the left corner.
static func _shade(ci: Control, high: float, dark: float, left: bool) -> void:
	var s := ci.size
	var top := s.y - high
	var black := Color(0, 0, 0, dark)
	var none := Color(0, 0, 0, 0)
	if not left:
		ci.draw_polygon([Vector2(0, top), Vector2(s.x, top), s, Vector2(0, s.y)], [none, none, black, black])
		return
	var steps := 12
	for i in steps:
		var a := float(i) / steps
		var b := float(i + 1) / steps
		var ca := Color(0, 0, 0, dark * pow(1.0 - a, 1.4))
		var cb := Color(0, 0, 0, dark * pow(1.0 - b, 1.4))
		ci.draw_polygon([Vector2(s.x * 0.62 * a, top), Vector2(s.x * 0.62 * b, top), Vector2(s.x * 0.62 * b, s.y), Vector2(s.x * 0.62 * a, s.y)], [none, none, cb, ca])


static func _fit(font: Font, text: String, px: float, most: float) -> int:
	var fs := maxi(6, int(px))
	while fs > 6 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > most:
		fs = int(fs * 0.92)
	return fs


## y = the middle of the line. align: 0 from the left, 0.5 around x, 1 up to x.
static func _text(ci: Control, font: Font, text: String, x: float, y: float, px: float, col: Color, most: float, align := 0.0) -> float:
	if text.is_empty():
		return 0.0
	var fs := _fit(font, text, px, most)
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	ci.draw_string(font, Vector2(x - w * align, y + (font.get_ascent(fs) - font.get_descent(fs)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	return w


static func _ring(ci: Control, c: Vector2, r: float, line: float, o: Dictionary) -> void:
	ci.draw_circle(c, r, Color(0, 0, 0, 0.3), true, -1.0, true)
	ci.draw_arc(c, r, 0.0, TAU, 128, Color(WHITE, 0.16), line, true)
	if int(o["left"]) > 0:
		ci.draw_arc(c, r, -PI * 0.5, -PI * 0.5 + TAU * share(o), 128, AppTheme.ACCENT, line, true)


static func share(o: Dictionary) -> float:
	return clampf(float(o["left"]) / maxf(1.0, float(o["length"])), 0.0, 1.0)


static func _go_on() -> String:
	return I18n.t("We'll go on in a moment")


static func _corner(ci: Control, o: Dictionary, font: Font, big: Font, k: float) -> void:
	_shade(ci, 430.0 * k, 0.78, true)
	var gap := 64.0 * k + float(o.get("edge", 0.0))
	var x := gap
	var left := int(o["left"])
	if left >= 0:
		var r := 92.0 * k
		var c := Vector2(gap + r, ci.size.y - gap - r)
		_ring(ci, c, r, maxf(1.5, 7.0 * k), o)
		if left > 0:
			_text(ci, big, PlayBreak.clock(left), c.x, c.y, 58.0 * k, WHITE, r * 1.6, 0.5)
		else:
			ci.draw_circle(c, 9.0 * k, AppTheme.ACCENT, true, -1.0, true)
		x = c.x + r + 34.0 * k
		var most := ci.size.x - x - gap
		_text(ci, font, str(o["sub"]).to_upper(), x, c.y - 58.0 * k, 23.0 * k, AppTheme.ACCENT, most)
		_text(ci, big, I18n.t("Break") if left > 0 else _go_on(), x, c.y - 4.0 * k, 64.0 * k, WHITE, most)
		_text(ci, font, I18n.t("On at %s") % o["until"] if left > 0 else "", x, c.y + 54.0 * k, 30.0 * k, Color(WHITE, 0.78), most)
		return
	var wide := ci.size.x - gap * 2.0
	var y := ci.size.y - gap
	_text(ci, font, I18n.t("We'll begin shortly …"), x, y - 18.0 * k, 30.0 * k, Color(WHITE, 0.78), wide)
	_text(ci, big, _title(o), x, y - 82.0 * k, 68.0 * k, WHITE, wide)
	_text(ci, font, str(o["sub"]).to_upper(), x, y - 142.0 * k, 23.0 * k, AppTheme.ACCENT, wide)


static func _title(o: Dictionary) -> String:
	return str(o["title"]) if not str(o["title"]).is_empty() else I18n.t("Ready")


static func _strip(ci: Control, o: Dictionary, font: Font, big: Font, k: float) -> void:
	_shade(ci, 260.0 * k, 0.8, false)
	var gap := 64.0 * k + float(o.get("edge", 0.0))
	var left := int(o["left"])
	var end := ci.size.x - gap
	var bar := Rect2(gap, ci.size.y - gap - 7.0 * k, end - gap, maxf(1.5, 7.0 * k))
	var y := bar.position.y - 44.0 * k
	var clock_w := _text(ci, big, PlayBreak.clock(left), end, y, 58.0 * k, WHITE, 400.0 * k, 1.0) if left > 0 else 0.0
	var most := end - gap - clock_w - 40.0 * k
	var word := (I18n.t("Break") if left > 0 else _go_on()) if left >= 0 else _title(o)
	var w := _text(ci, big, word, gap, y, 52.0 * k, WHITE, most * 0.7)
	var more := I18n.t("On at %s") % o["until"] if left > 0 else (I18n.t("We'll begin shortly …") if left < 0 else "")
	_text(ci, font, more, gap + w + 34.0 * k, y + 7.0 * k, 29.0 * k, Color(WHITE, 0.78), maxf(10.0, most - w - 34.0 * k))
	ci.draw_rect(bar, Color(WHITE, 0.2))
	if left != 0:
		ci.draw_rect(Rect2(bar.position, Vector2(bar.size.x * (share(o) if left > 0 else 1.0), bar.size.y)), Color(AppTheme.ACCENT, 1.0 if left > 0 else 0.7))


## Large in the middle, the picture behind it darker. A ring that empties around the time that is left.
static func _centre(ci: Control, o: Dictionary, font: Font, big: Font, k: float) -> void:
	if bool(o.get("picture", false)):
		ci.draw_rect(Rect2(Vector2.ZERO, ci.size), Color(0, 0, 0, 0.45))
	var c := ci.size * 0.5
	var most := ci.size.x * 0.9
	var left := int(o["left"])
	if left < 0:
		_text(ci, font, str(o["sub"]).to_upper(), c.x, c.y - 110.0 * k, 34.0 * k, AppTheme.ACCENT, most, 0.5)
		_text(ci, big, _title(o), c.x, c.y, 96.0 * k, WHITE, most, 0.5)
		var rule: Callable = o.get("rule", Callable())       # the line of the design
		if rule.is_valid():
			rule.call(ci, c + Vector2(0, 87.0 * k), 220.0 * k, k)
		_text(ci, font, I18n.t("We'll begin shortly …"), c.x, c.y + 150.0 * k, 30.0 * k, Color(WHITE, 0.7), most, 0.5)
		return
	var r := 250.0 * k
	var mid := c - Vector2(0, 20.0 * k)
	_text(ci, font, str(o["sub"]).to_upper(), c.x, mid.y - r - 70.0 * k, 34.0 * k, AppTheme.ACCENT, most, 0.5)
	_ring(ci, mid, r, maxf(2.0, 10.0 * k), o)
	if left > 0:
		_text(ci, big, I18n.t("Break"), c.x, mid.y - 105.0 * k, 40.0 * k, Color(WHITE, 0.75), r * 1.7, 0.5)
		_text(ci, font, PlayBreak.clock(left), c.x, mid.y + 10.0 * k, 150.0 * k, WHITE, r * 1.7, 0.5)
		_text(ci, font, I18n.t("On at %s") % o["until"], c.x, mid.y + 135.0 * k, 32.0 * k, Color(WHITE, 0.75), r * 1.7, 0.5)
	else:
		_text(ci, big, I18n.t("We'll go on"), c.x, mid.y - 30.0 * k, 62.0 * k, WHITE, r * 1.7, 0.5)
		_text(ci, font, I18n.t("in a moment"), c.x, mid.y + 45.0 * k, 40.0 * k, Color(WHITE, 0.75), r * 1.7, 0.5)
