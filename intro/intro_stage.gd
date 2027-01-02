class_name IntroStage
extends Control
## The moving pictures of the introduction (IntroPages): each scene is drawn from the time alone, in the colours, icons and
## sample map of the app, so it fits every design and language. A scene is a method `_<name>(t)` that draws for the second t
## of its loop (LOOPS), on a stage of 480 × 300 units.
##   var s := IntroStage.new(); s.play("fog")

const W := 480.0
const H := 300.0
## Seconds of a loop (else 6).
const LOOPS := {"drop": 5.0, "undo": 5.0, "drop_map": 5.0, "sound": 5.0, "layers": 5.0, "canvas": 5.0, "action": 5.0, "folder": 5.0,
	"send": 5.0, "sources": 5.0, "dice": 5.0, "graph": 8.0, "world": 8.0, "turns": 7.2, "stat": 5.5, "parts": 7.0, "flow": 7.0, "enemies": 7.0, "kit": 7.0}
const HERO := Color("#4a90d9")
const HERO2 := Color("#46a758")
const FOE := Color("#d9534f")
const OTHER := Color("#c9a227")

static var _boxes: Dictionary = {}      # key -> StyleBoxFlat

var scene := ""
var time := 0.0
var _k := 1.0
var _o := Vector2.ZERO
var _font: Font


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)


func _ready() -> void:
	set_process(not scene.is_empty())
	visibility_changed.connect(_wake)
	tree_exiting.connect(func() -> void: App.set_continuous("intro", false))
	_wake()


func play(name: String) -> void:
	scene = name if has_method("_" + name) else ""
	time = 0.0
	set_process(not scene.is_empty())
	_wake()
	queue_redraw()


func _wake() -> void:
	if is_inside_tree():
		App.set_continuous("intro", is_visible_in_tree() and not scene.is_empty())


func _process(delta: float) -> void:
	if is_visible_in_tree():
		time = fmod(time + delta, loop())
		queue_redraw()


func loop() -> float:
	return float(LOOPS.get(scene, 6.0))


func _draw() -> void:
	_k = minf(size.x / W, size.y / H)
	_o = (size - Vector2(W, H) * _k) * 0.5
	_font = get_theme_default_font()
	draw_rect(Rect2(Vector2.ZERO, size), _bg())
	if not scene.is_empty():
		call("_" + scene, time)
		var left := loop() - time                 # the end of a loop fades into its beginning
		var veil := maxf(1.0 - time / 0.25, 1.0 - left / 0.35)
		if veil > 0.0:
			draw_rect(Rect2(Vector2.ZERO, size), Color(_bg(), veil))

# ================================================================ time

static func _p(t: float, from: float, to: float) -> float:
	return smoothstep(from, to, t)


## Where the pointer is: points [second, x, y], a pause where two have the same place.
static func _way(t: float, points: Array) -> Vector2:
	var at := Vector2(points[0][1], points[0][2])
	for i in range(1, points.size()):
		var a: Array = points[i - 1]
		var b: Array = points[i]
		if t >= float(a[0]):
			at = Vector2(a[1], a[2]).lerp(Vector2(b[1], b[2]), _p(t, a[0], b[0]))
	return at


static func _in(t: float, from: float, to: float) -> bool:
	return t >= from and t < to

# ================================================================ brushes (stage units)

static func _bg() -> Color:
	return AppTheme.BG.lerp(AppTheme.SURFACE, 0.4)


func _v(x: float, y: float) -> Vector2:
	return _o + Vector2(x, y) * _k


func _r(x: float, y: float, w: float, h: float) -> Rect2:
	return Rect2(_v(x, y), Vector2(w, h) * _k)


func _box(x: float, y: float, w: float, h: float, fill: Color, radius := 6.0, line := Color.TRANSPARENT, lw := 1.0, shade := 0.0) -> void:
	var key := "%s|%.1f|%s|%.1f|%.1f|%.2f" % [fill.to_html(), radius, line.to_html(), lw, shade, _k]
	var sb: StyleBoxFlat = _boxes.get(key)
	if sb == null:
		if _boxes.size() > 400:                  # colours that fade make many
			_boxes.clear()
		sb = StyleBoxFlat.new()
		sb.bg_color = fill
		sb.set_corner_radius_all(roundi(radius * _k))
		sb.corner_detail = 8
		if line.a > 0.0:
			sb.set_border_width_all(maxi(1, roundi(lw * _k)))
			sb.border_color = line
		if shade > 0.0:
			sb.shadow_color = Color(0, 0, 0, 0.35)
			sb.shadow_size = roundi(shade * _k)
			sb.shadow_offset = Vector2(0, shade * 0.4) * _k
		_boxes[key] = sb
	draw_style_box(sb, _r(x, y, w, h))


func _card(x: float, y: float, w: float, h: float, a := 1.0, shade := 0.0) -> void:
	_box(x, y, w, h, Color(AppTheme.SURFACE2, a), 7, Color(AppTheme.BORDER, a), 1, shade)


func _bar(x: float, y: float, w: float, a := 0.4, h := 5.0, color := Color.TRANSPARENT) -> void:
	if w > 0.5:
		_box(x, y, w, h, Color(AppTheme.MUTED if color == Color.TRANSPARENT else color, a), h * 0.5)


func _txt(s: String, x: float, y: float, px := 11.0, color := Color.TRANSPARENT, align := HORIZONTAL_ALIGNMENT_LEFT, w := -1.0) -> void:
	draw_string(_font, _v(x, y), s, align, w * _k if w > 0.0 else -1.0, maxi(6, roundi(px * _k)), AppTheme.TEXT if color == Color.TRANSPARENT else color,
		TextServer.JUSTIFICATION_NONE)


## An icon with its middle at x, y.
func _ico(name: String, x: float, y: float, px := 16.0, color := Color.TRANSPARENT) -> void:
	var tex := UI.icon(name, px * _k / maxf(UI.scale, 0.01))
	if tex != null:
		draw_texture_rect(tex, _r(x - px * 0.5, y - px * 0.5, px, px), false, AppTheme.TEXT if color == Color.TRANSPARENT else color)


func _dot(x: float, y: float, r: float, color: Color) -> void:
	draw_circle(_v(x, y), r * _k, color, true, -1.0, true)


func _ring(x: float, y: float, r: float, color: Color, w := 2.0) -> void:
	draw_circle(_v(x, y), r * _k, color, false, w * _k, true)


func _line(x1: float, y1: float, x2: float, y2: float, color: Color, w := 2.0) -> void:
	draw_line(_v(x1, y1), _v(x2, y2), color, w * _k, true)


func _tok(x: float, y: float, r: float, color: Color, a := 1.0) -> void:
	if a >= 1.0:
		SettingsArt._token(self, _v(x, y), r * _k, color)
	elif a > 0.0:
		_dot(x, y, r, Color(color, a * 0.8))


## The sample map cut to a box.
func _map(x: float, y: float, w: float, h: float, part := 0.75, at := Vector2(0.62, 0.42), dark := 0.0) -> void:
	SettingsArt.draw_map(self, _r(x, y, w, h), part, at)
	if dark > 0.0:
		draw_rect(_r(x, y, w, h), Color(0.03, 0.04, 0.07, dark))


func _frame(x: float, y: float, w: float, h: float, color := Color.TRANSPARENT, lw := 1.0) -> void:
	_box(x, y, w, h, Color.TRANSPARENT, 5, AppTheme.BORDER if color == Color.TRANSPARENT else color, lw)


## The pointer; a ripple while the button is held.
func _cur(at: Vector2, down := false) -> void:
	if down:
		_ring(at.x, at.y, 11, Color(AppTheme.ACCENT, 0.9), 2)
		_dot(at.x, at.y, 11, Color(AppTheme.ACCENT, 0.18))
	var pts := PackedVector2Array()
	for q: Vector2 in [Vector2(0, 0), Vector2(0, 17), Vector2(4.2, 13.2), Vector2(7, 19), Vector2(10, 17.6), Vector2(7.2, 12), Vector2(12.6, 11.6)]:
		pts.append(_v(at.x + q.x, at.y + q.y))
	var shade := pts.duplicate()
	for i in shade.size():
		shade[i] += Vector2(1.5, 2.0) * _k
	draw_colored_polygon(shade, Color(0, 0, 0, 0.35))
	draw_colored_polygon(pts, Color.WHITE)
	pts.append(pts[0])
	draw_polyline(pts, Color("#101318"), 1.2 * _k, true)


## A key, pressed or not, with its middle at x, y.
func _cap(s: String, x: float, y: float, down := false, w := 0.0) -> void:
	if w <= 0.0:
		w = maxf(26.0, 14.0 + 7.5 * s.length())
	var dy := 2.0 if down else 0.0
	_box(x - w * 0.5, y - 13, w, 28, AppTheme.SURFACE.darkened(0.35), 6)
	_box(x - w * 0.5, y - 14 + dy, w, 26, AppTheme.ACCENT if down else AppTheme.SURFACE3, 6, Color(1, 1, 1, 0.18))
	_txt(s, x - w * 0.5, y + 3.5 + dy, 12, AppTheme.ON_ACCENT if down else AppTheme.TEXT, HORIZONTAL_ALIGNMENT_CENTER, w)


## A modifier left of another key: its right edge stays where it is, "Ctrl" is wider than "⌘".
func _cap_mod(s: String, right: float, y: float, down := false) -> void:
	var word := Platform.fit(s)
	_cap(word, right - maxf(26.0, 14.0 + 7.5 * word.length()) * 0.5, y, down)


func _button(s: String, x: float, y: float, w: float, lit := false, icon := "") -> void:
	_box(x, y, w, 20, AppTheme.ACCENT if lit else AppTheme.SURFACE3, 5, Color(AppTheme.BORDER, 0.9))
	var ink := AppTheme.ON_ACCENT if lit else AppTheme.TEXT
	if not icon.is_empty():
		_ico(icon, x + 11, y + 10, 11, ink)
	_txt(s, x + (20 if not icon.is_empty() else 0), y + 13.8, 9.5, ink, HORIZONTAL_ALIGNMENT_LEFT if not icon.is_empty() else HORIZONTAL_ALIGNMENT_CENTER, w - (22 if not icon.is_empty() else 0))


## A row of a list: symbol and a bar of text.
func _row(icon: String, x: float, y: float, w: float, a := 1.0, lit := false, color := Color.TRANSPARENT) -> void:
	if lit:
		_box(x, y, w, 20, Color(AppTheme.ACCENT, 0.2 * a), 4)
	_ico(icon, x + 12, y + 10, 12, Color(AppTheme.MUTED if color == Color.TRANSPARENT else color, a))
	_bar(x + 24, y + 7.5, (w - 40) * (0.55 + 0.4 * absf(sin(y * 1.7))), 0.45 * a)


## A screen on a foot (the player display). Draw into it first.
func _tv(x: float, y: float, w: float, h: float) -> void:
	_box(x - 5, y - 5, w + 10, h + 10, Color.TRANSPARENT, 8, Color("#0b0c0f"), 6)
	_box(x - 6, y - 6, w + 12, h + 12, Color.TRANSPARENT, 9, Color(1, 1, 1, 0.16), 1)
	_box(x + w * 0.5 - 14, y + h + 6, 28, 7, Color("#0b0c0f"), 2)
	_box(x + w * 0.5 - 30, y + h + 12, 60, 4, Color("#0b0c0f"), 2)


func _pic(x: float, y: float, w: float, h: float, ground: String) -> void:
	draw_texture_rect(SettingsArt.surface(ground), _r(x, y, w, h), true)

# ================================================================ everywhere

func _search(t: float) -> void:
	_side(1)
	for i in 6:
		_card(112 + (i % 3) * 120, 24 + (i / 3) * 96, 108, 84, 0.7)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.45 * _p(t, 0.8, 1.1)))
	_cap_mod("⌘", 239, 262, _in(t, 0.5, 1.0))
	_cap("K", 258, 262, _in(t, 0.6, 1.0))
	var open := _p(t, 0.9, 1.2)
	if open <= 0.0:
		return
	var rows := clampi(floori((t - 1.5) / 0.16), 0, 4)
	_card(100, 40, 250, 34 + 26 * rows, open, 12)
	_ico("search", 116, 57, 13, AppTheme.MUTED)
	var word := "Mira".left(clampi(floori((t - 1.2) / 0.18), 0, 4))
	_txt(word + ("|" if fmod(t, 0.8) < 0.5 else ""), 130, 61, 12)
	for i in rows:
		var y := 72.0 + i * 26
		if i == 0 and t > 3.0:
			_box(105, y, 240, 23, Color(AppTheme.ACCENT, 0.22), 5)
		_ico(["user", "map-pin", "skull", "book"][i], 119, y + 11, 13, AppTheme.ACCENT if i == 0 else AppTheme.MUTED)
		if i == 0:
			_txt("Mira Funkenflug", 134, y + 15, 11)
		else:
			_bar(134, y + 9, [0, 120, 90, 140][i])
	var c := _p(t, 3.8, 4.2)
	if c > 0.0:
		_card(300 + 20 * (1 - c), 96, 150, 130, c, 12)
		_tok(328 + 20 * (1 - c), 124, 15, HERO2, c)
		_txt("Mira", 350 + 20 * (1 - c), 128, 12, Color(AppTheme.TEXT, c))
		for i in 4:
			_bar(314 + 20 * (1 - c), 152 + i * 15, [120, 96, 112, 70][i], 0.4 * c)
	_cur(_way(t, [[2.4, 420, 250], [3.2, 200, 84], [3.8, 200, 84], [4.8, 380, 240]]), _in(t, 3.5, 3.8))


## The navigation bar of the app at the left, entry `on` chosen.
func _side(on: int) -> void:
	_box(0, 0, 96, H, AppTheme.SURFACE, 0)
	_line(96, 0, 96, H, AppTheme.BORDER, 1)
	for i in 7:
		var y := 22.0 + i * 27
		if i == on:
			_box(8, y - 11, 80, 22, Color(AppTheme.ACCENT, 0.2), 5)
		_ico(["house", "globe", "scroll", "circle-play", "map", "library", "book"][i], 21, y, 12, AppTheme.ACCENT if i == on else AppTheme.MUTED)
		_bar(33, y - 2.5, [30, 34, 46, 38, 42, 36, 24][i], 0.8 if i == on else 0.4)


func _panels(t: float) -> void:
	var docked := _p(t, 2.9, 3.3)
	var l := 118.0 * docked
	_map(12 + l, 12, 336 - l, 276, 0.8)
	_frame(12 + l, 12, 336 - l, 276)
	_card(356, 12, 112, 276)
	_ico("swords", 372, 27, 12, AppTheme.ACCENT)
	_ico("scroll", 394, 27, 12, AppTheme.MUTED)
	var held := _in(t, 1.0, 2.9)
	if t < 1.0:
		_ico("users", 416, 27, 12, AppTheme.TEXT)
	_line(356, 40, 468, 40, AppTheme.BORDER, 1)
	for i in 6:
		_row("user", 362, 48 + i * 24, 100)
	if docked > 0.0:
		_card(12, 12, l - 8, 276)
		if docked > 0.7:
			_ico("users", 28, 27, 12, AppTheme.ACCENT)
			_line(12, 40, 122, 40, AppTheme.BORDER, 1)
			for i in 5:
				_tok(30, 60 + i * 28, 9, [HERO, HERO2, OTHER, FOE, FOE][i])
				_bar(46, 57 + i * 28, [54, 40, 48, 36, 44][i])
	var at := _way(t, [[0.2, 300, 200], [0.9, 416, 27], [1.1, 416, 27], [2.4, 52, 140], [2.9, 52, 140], [4.0, 180, 210]])
	if held and at.x < 150:
		_box(14, 14, 114, 272, Color(AppTheme.ACCENT, 0.22), 7, AppTheme.ACCENT, 2)
	if held:
		_card(at.x + 4, at.y + 6, 92, 26, 0.95, 10)
		_ico("users", at.x + 18, at.y + 19, 12, AppTheme.ACCENT)
		_bar(at.x + 30, at.y + 16.5, 50, 0.7)
	_cur(at, held)


func _slash(t: float) -> void:
	_card(24, 16, 432, 268)
	_txt("Session 4", 44, 46, 16)
	for i in 3:
		_bar(44, 64 + i * 15, [360, 330, 376][i])
	var done := t > 3.4
	var typed := clampi(floori((t - 0.6) / 0.14), 0, 3)
	_bar(44, 119, 130, 0.7)
	var word: String = ["", "/", "/mi", "/mir"][typed]
	if done:
		var w := 62.0
		_box(182, 111, w, 20, Color(AppTheme.ACCENT, 0.18), 5, Color(AppTheme.ACCENT, 0.6))
		_ico("user", 193, 121, 11, AppTheme.ACCENT)
		_txt("Mira", 203, 125.5, 11, AppTheme.ACCENT)
		_bar(182 + w + 8, 119, 90, 0.7 * _p(t, 3.6, 4.0))
	else:
		_txt(word + ("|" if fmod(t, 0.8) < 0.5 else ""), 182, 125.5, 12)
	if typed > 0 and not done:
		var a := _p(t, 0.7, 1.0)
		_card(182, 136, 190, 118, a, 12)
		for i in 5:
			var on := i == 0
			if on:
				_box(186, 141 + i * 22, 182, 20, Color(AppTheme.ACCENT, 0.2), 4)
			_ico(["user", "map-pin", "skull", "sparkles", "image"][i], 199, 151 + i * 22, 12, AppTheme.ACCENT if on else AppTheme.MUTED)
			if i == 0:
				_txt("Mira Funkenflug", 212, 155, 10)
			else:
				_bar(212, 148.5 + i * 22, [0, 88, 104, 76, 96][i], 0.45 * a)
		_cap(Platform.fit("↩"), 414, 236, t > 3.0)
	for i in 2:
		_bar(44, 148 + i * 15, [120, 96][i] if not done else [350, 210][i], 0.4)
	var c := _p(t, 4.3, 4.6)
	if c > 0.0:
		_card(196, 140, 170, 92, c, 12)
		_tok(220, 164, 13, HERO2, c)
		for i in 4:
			_bar(242 if i < 2 else 208, 156 + i * 17, [96, 60, 140, 110][i], 0.45 * c)
	if done:
		_cur(_way(t, [[3.5, 420, 260], [4.3, 214, 124]]))


func _drop(t: float) -> void:
	_box(16, 46, 130, 190, Color("#e9e9ec"), 8, Color(0, 0, 0, 0.3), 1, 10)
	for i in 3:
		_dot(30 + i * 11, 59, 3.4, [Color("#ff5f57"), Color("#febc2e"), Color("#28c840")][i])
	var at := _way(t, [[0.2, 200, 260], [0.9, 82, 124], [1.2, 82, 124], [2.5, 330, 150], [2.9, 330, 150], [3.8, 420, 250]])
	var held := _in(t, 1.0, 2.8)
	for i in 4:
		var p := Vector2(34 + (i % 2) * 56, 76 + (i / 2) * 74)
		if i == 1 and held:
			continue
		_file(p.x, p.y, 40, i)
	_card(170, 20, 294, 260)
	var landed := _p(t, 2.8, 3.1)
	if held and at.x > 170:
		_box(172, 22, 290, 256, Color(AppTheme.ACCENT, 0.14), 7, AppTheme.ACCENT, 2)
	for i in 8:
		var x := 184.0 + (i % 4) * 68
		var y := 38.0 + (i / 4) * 82
		if i == 5:
			if landed > 0.0:
				var g := 30.0 * landed
				_file(x + 30 - g, y + 30 - g, g * 2, 1)
				_frame(x + 30 - g, y + 30 - g, g * 2, g * 2, AppTheme.ACCENT, 2)
		elif i < 5:
			_file(x, y, 60, i + 4)
	if held:
		_file(at.x - 20, at.y - 18, 44, 1)
	_cur(at, held)


## A small picture of its own per number.
func _file(x: float, y: float, side: float, n: int) -> void:
	if n == 1:
		_map(x, y, side, side, 0.5)
	else:
		_pic(x, y, side, side, ["pattern/stone_tiles", "", "terrain/sand", "pattern/bricks", "terrain/grass", "pattern/wood_planks", "terrain/rock", "pattern/marble", "terrain/cave_floor"][n % 9])
	_frame(x, y, side, side, Color(0, 0, 0, 0.35))


func _undo(t: float) -> void:
	_map(12, 12, 456, 276, 0.72)
	_frame(12, 12, 456, 276)
	var back := _p(t, 3.0, 3.6)
	var out := _p(t, 0.9, 1.9)
	var x := lerpf(150, 330, out - back)
	var y := lerpf(190, 110, out - back)
	if out > 0.0 and back < 1.0:
		_ring(150, 190, 17, Color(1, 1, 1, 0.5), 1.5)
	_tok(x, y, 18, HERO)
	_tok(250, 226, 18, HERO2)
	_card(150, 238, 180, 40, 0.94)
	_cap_mod("⌘", 227, 258, _in(t, 2.7, 3.2))
	_cap("Z", 246, 258, _in(t, 2.8, 3.2))
	_ico("undo-2", 282, 258, 16, AppTheme.ACCENT if _in(t, 2.8, 3.7) else AppTheme.MUTED)
	_cur(_way(t, [[0.1, 90, 250], [0.7, 150, 190], [0.9, 150, 190], [1.9, 330, 110], [2.4, 400, 160]]), _in(t, 0.7, 2.0))


func _tiles(t: float) -> void:
	_map(0, 0, W, H, 0.9, Vector2(0.4 + 0.1 * sin(t * 0.5), 0.5), 0.55)
	var hover := _p(t, 1.0, 1.4)
	_txt("Grauenfels" if hover < 0.5 else "Sturmküste", 28, 66, 24, Color.WHITE)
	for i in 2:
		_bar(28, 84 + i * 13, [210, 160][i], 0.6, 5, Color.WHITE)
	_button(I18n.t("Continue"), 28, 122, 92, t > 3.0, "play")
	for i in 4:
		var up := 10.0 * hover if i == 1 else 0.0
		var x := 28.0 + i * 108
		_card(x, 176 - up, 98, 100, 1.0, 10 if i == 1 and hover > 0 else 4)
		_pic(x + 5, 181 - up, 88, 58, ["terrain/grass", "terrain/sand", "terrain/rock", "pattern/bricks"][i])
		_bar(x + 8, 248 - up, [60, 70, 48, 64][i], 0.8)
		_bar(x + 8, 260 - up, [40, 34, 52, 30][i], 0.4)
		if i == 1 and hover > 0:
			_frame(x, 176 - up, 98, 100, Color(AppTheme.ACCENT, hover), 2)
	_cur(_way(t, [[0.2, 440, 120], [1.1, 190, 220], [2.4, 190, 220], [3.0, 80, 134], [5.0, 80, 134]]), _in(t, 3.2, 3.6))


func _tree(t: float) -> void:
	var items := [["globe", "World##view", 0], ["scroll", "Campaign##view", 1], ["calendar", "Session", 2], ["swords", "Scene", 3], ["swords", "Scene", 3]]
	for i in items.size():
		var a := _p(t, 0.3 + i * 0.55, 0.7 + i * 0.55)
		if a <= 0.0:
			continue
		var x := 34.0 + float(items[i][2]) * 62
		var y := 26.0 + i * 52
		if i > 0:
			var from: float = 26.0 + (i - 1 if i < 4 else 2) * 52 + 36
			_line(x - 40, from, x - 40, y + 18, Color(AppTheme.BORDER, a), 2)
			_line(x - 40, y + 18, x, y + 18, Color(AppTheme.BORDER, a), 2)
		_card(x + 12 * (1 - a), y, 190, 38, a, 4)
		_ico(items[i][0], x + 20 + 12 * (1 - a), y + 19, 16, Color(AppTheme.ACCENT, a))
		_txt(I18n.t(items[i][1]) + ("" if i < 3 else " %d" % (i - 2)), x + 38 + 12 * (1 - a), y + 23, 12, Color(AppTheme.TEXT, a))
	var play := _p(t, 3.4, 3.8)
	if play > 0.0:
		_box(420, 185, 46, 32, Color(AppTheme.ACCENT, play), 6)
		_ico("play", 443, 201, 15, Color(AppTheme.ON_ACCENT, play))
	if t > 3.4:
		_cur(_way(t, [[3.4, 460, 270], [4.2, 445, 204]]), _in(t, 4.4, 4.8))

# ================================================================ playing

func _tabs(t: float) -> void:
	var second := _p(t, 3.0, 3.3)
	_map(12, 44, 456, 244, 0.7, Vector2(0.62, 0.42) if second < 0.5 else Vector2(0.2, 0.6))
	_frame(12, 44, 456, 244)
	_tab("Taverne", 12, 100, second < 0.5)
	if second > 0.0:
		_tab("Hafen", 116, 100 * second, true)
	var plus := 126.0 + 104 * second
	_box(plus, 16, 24, 22, AppTheme.SURFACE3 if _in(t, 0.9, 3.0) else Color(AppTheme.SURFACE3, 0.4), 5)
	_ico("plus", plus + 12, 27, 13)
	if _in(t, 1.1, 3.0):
		var a := _p(t, 1.1, 1.3)
		_card(126, 42, 190, 108, a, 12)
		_txt(I18n.t("Open a scene"), 140, 60, 10, Color(AppTheme.MUTED, a))
		for i in 3:
			_row(["swords", "message-square", "map"][i], 131, 68 + i * 25, 180, a, i == 1 and t > 2.0)
	_cur(_way(t, [[0.1, 260, 200], [0.8, 138, 28], [1.4, 138, 28], [2.2, 200, 104], [3.0, 200, 104], [4.0, 330, 200]]), _in(t, 0.9, 1.2) or _in(t, 2.7, 3.0))


func _tab(s: String, x: float, w: float, on: bool) -> void:
	_box(x, 14, w, 26, AppTheme.SURFACE2 if on else AppTheme.SURFACE, 6, Color(AppTheme.ACCENT, 0.7) if on else AppTheme.BORDER)
	if w > 80:
		_ico("map", x + 14, 27, 12, AppTheme.ACCENT if on else AppTheme.MUTED)
		_txt(s, x + 25, 31, 10.5, AppTheme.TEXT if on else AppTheme.MUTED)
		_ico("x", x + w - 12, 27, 9, AppTheme.MUTED)


func _tv_live(t: float) -> void:
	_card(14, 26, 236, 210)
	_map(20, 56, 224, 174, 0.62)
	_tok(96, 160, 14, HERO)
	_tok(190, 110, 14, FOE, 0.55)
	_ring(190, 110, 17, Color(FOE, 0.9), 1.5)
	_ico("eye-off", 208, 92, 12, Color.WHITE)
	var on := _p(t, 1.6, 2.1)
	_button(I18n.t("Present"), 156, 31, 88, on > 0.0, "cast")
	_txt(I18n.t("GM##role"), 22, 45, 11, AppTheme.MUTED)
	draw_rect(_r(290, 70, 170, 106), Color.BLACK)
	if on > 0.0:
		_map(290, 70, 170, 106, 0.5, Vector2(0.55, 0.45), 1.0 - on)
		var x := lerpf(344, 392, _p(t, 3.0, 4.2))
		_tok(x, 134, 10, HERO, on)
	_tv(290, 70, 170, 106)
	_txt(I18n.t("Players"), 290, 60, 11, AppTheme.MUTED)
	var move := _p(t, 3.0, 4.2)
	if move > 0.0:                               # the figure moves on both
		_map(20, 56, 224, 174, 0.62)
		_tok(lerpf(96, 158, move), 160, 14, HERO)
		_tok(190, 110, 14, FOE, 0.55)
		_ring(190, 110, 17, Color(FOE, 0.9), 1.5)
		_ico("eye-off", 208, 92, 12, Color.WHITE)
	_frame(20, 56, 224, 174)
	_cur(_way(t, [[0.3, 80, 220], [1.3, 200, 42], [1.8, 200, 42], [2.8, 96, 162], [3.0, 96, 162], [4.2, 158, 162]]), _in(t, 1.4, 1.7) or _in(t, 2.9, 4.3))


func _fog(t: float) -> void:
	_map(14, 26, 250, 236, 0.62)
	_map(300, 70, 160, 100, 0.42, Vector2(0.62, 0.42))
	var grow := _p(t, 1.0, 2.4)
	var hole := Rect2(80, 80, 118 * grow, 110 * grow)
	_veil(14, 26, 250, 236, hole, 0.62)
	_veil(300, 70, 160, 100, Rect2(300 + (hole.position.x - 14) * 0.64, 70 + (hole.position.y - 26) * 0.424, hole.size.x * 0.64, hole.size.y * 0.424), 1.0)
	_frame(14, 26, 250, 236)
	if grow > 0.6:
		_tok(130, 150, 13, HERO)
	if _in(t, 0.9, 2.5):
		_frame(80, 80, 118 * grow, 110 * grow, AppTheme.ACCENT, 2)
	_tv(300, 70, 160, 100)
	_txt(I18n.t("Players"), 300, 60, 11, AppTheme.MUTED)
	_card(100, 266, 78, 26)
	for i in 3:
		if i == 1:
			_box(126, 268, 25, 22, Color(AppTheme.ACCENT, 0.3), 4)
		_ico(["brush", "rectangle-horizontal", "pentagon"][i], 113 + i * 26, 279, 13, AppTheme.ACCENT if i == 1 else AppTheme.MUTED)
	_cur(_way(t, [[0.1, 220, 240], [0.8, 80, 80], [1.0, 80, 80], [2.4, 198, 190], [3.4, 226, 226]]), _in(t, 0.9, 2.5))


## Darkness over a box, except for a hole in it.
func _veil(x: float, y: float, w: float, h: float, hole: Rect2, a: float) -> void:
	var c := Color(0, 0, 0, a)
	var g := hole.intersection(Rect2(x, y, w, h))
	if g.size.x <= 1 or g.size.y <= 1:
		draw_rect(_r(x, y, w, h), c)
		return
	draw_rect(_r(x, y, w, g.position.y - y), c)
	draw_rect(_r(x, g.end.y, w, y + h - g.end.y), c)
	draw_rect(_r(x, g.position.y, g.position.x - x, g.size.y), c)
	draw_rect(_r(g.end.x, g.position.y, x + w - g.end.x, g.size.y), c)


func _turns(t: float) -> void:
	var each := 1.8
	var n := floori(t / each)
	var f := _p(fmod(t, each), 0.25, 0.75)
	var spots: Array[Vector2] = [Vector2(0.45, 0.6), Vector2(0.72, 0.36), Vector2(0.39, 0.42), Vector2(0.62, 0.7)]
	var from: Vector2 = spots[(n + 3) % 4]
	var to: Vector2 = spots[n % 4]
	var eye := from.lerp(to, f)
	_map(12, 12, 456, 276, 0.5, eye)
	var colors: Array[Color] = [HERO, FOE, HERO2, FOE]
	for i in 4:
		var p := Vector2(240, 160) + (spots[i] - eye) * Vector2(620, 380)
		if Rect2(20, 20, 440, 260).has_point(p):
			_tok(p.x, p.y, 17, colors[i])
			if i == n % 4 and f > 0.6:
				_ring(p.x, p.y, 23 + sin(t * 6) * 1.5, AppTheme.ACCENT, 3)
	_frame(12, 12, 456, 276)
	_card(120, 20, 240, 44, 0.96, 8)
	for i in 4:
		var on := i == n % 4
		_tok(146 + i * 44, 42, 14 if on else 11, colors[i])
		if on:
			_ring(146 + i * 44, 42, 17, AppTheme.ACCENT, 2)
	_ico("skip-forward", 334, 42, 15, AppTheme.ACCENT if fmod(t, each) < 0.3 else AppTheme.MUTED)
	_cap(I18n.t("Space"), 240, 262, fmod(t, each) < 0.3, 92)


func _figure(t: float) -> void:
	_map(12, 12, 456, 276, 0.55, Vector2(0.7, 0.4))
	_frame(12, 12, 456, 276)
	var hit := _p(t, 2.4, 2.9)
	var poisoned := _p(t, 4.0, 4.3)
	_tok(170, 160, 30, FOE.lerp(Color("#7a3f8f"), 0.0))
	_ring(170, 160, 34, Color(AppTheme.ACCENT, _p(t, 0.9, 1.1)), 3)
	_box(136, 202, 68, 8, Color(0, 0, 0, 0.6), 4)
	_box(137, 203, 66.0 * lerpf(0.9, 0.45, hit), 6, Color("#46a758").lerp(Color("#e0a84a"), hit), 3)
	if poisoned > 0.0:
		_dot(196, 136, 11 * poisoned, Color("#1c1f26"))
		_ico("skull", 196, 136, 13 * poisoned, Color("#8bd450"))
	if hit > 0.0 and t < 3.8:
		_txt("−7", 158, 112 - 14 * _p(t, 2.4, 3.6), 20, Color(1, 0.45, 0.4, 1.0 - _p(t, 3.2, 3.8)))
	var a := _p(t, 1.1, 1.35)
	if a > 0.0:
		_card(248, 84, 176, 150, a, 12)
		_txt("Goblin", 262, 106, 13, Color(AppTheme.TEXT, a))
		_box(262, 116, 60, 24, Color(AppTheme.SURFACE3, a), 5, Color(AppTheme.ACCENT, a if _in(t, 1.9, 2.6) else 0.2))
		_txt("−7" if t > 2.0 else "", 262, 132, 12, Color(AppTheme.TEXT, a), HORIZONTAL_ALIGNMENT_CENTER, 60)
		_ico("heart", 340, 128, 15, Color(FOE, a))
		for i in 3:
			_row(["skull", "eye-off", "trash-2"][i], 254, 150 + i * 25, 164, a, i == 0 and t > 3.4)
	_cur(_way(t, [[0.1, 90, 250], [0.8, 172, 162], [1.3, 172, 162], [1.9, 292, 128], [2.8, 292, 128], [3.5, 300, 160], [4.2, 300, 160]]),
		_in(t, 0.8, 1.1) or _in(t, 2.3, 2.5) or _in(t, 3.8, 4.1))


func _drop_map(t: float) -> void:
	_map(12, 12, 320, 276, 0.6)
	_frame(12, 12, 320, 276)
	_card(342, 12, 126, 276)
	_box(350, 20, 110, 20, AppTheme.SURFACE3, 5)
	_ico("search", 361, 30, 11, AppTheme.MUTED)
	var held := _in(t, 1.0, 2.7)
	for i in 6:
		var y := 58.0 + i * 36
		if i == 1:
			_box(347, y - 14, 116, 30, Color(AppTheme.ACCENT, 0.2 if t < 2.8 else 0.08), 5)
		_tok(364, y, 11, [HERO2, FOE, OTHER, FOE, HERO, OTHER][i])
		_bar(382, y - 6, [60, 48, 66, 40, 56, 50][i], 0.75)
		_bar(382, y + 4, [36, 44, 30, 46, 28, 38][i], 0.35)
	var at := _way(t, [[0.2, 260, 250], [0.9, 366, 96], [1.1, 366, 96], [2.4, 170, 150], [2.7, 170, 150], [3.8, 230, 240]])
	if held and at.x < 332:
		_ring(170, 150, 24, Color(AppTheme.ACCENT, 0.9), 2)
		_dot(170, 150, 24, Color(AppTheme.ACCENT, 0.15))
	var put := _p(t, 2.7, 3.0)
	if put > 0.0:
		_tok(170, 150, 20 * (1.25 - 0.25 * put), FOE)
	if held:
		_tok(at.x, at.y, 15, FOE, 0.7)
	_cur(at, held)


func _walk(t: float) -> void:
	_pic(12, 12, 456, 276, "pattern/stone_tiles")
	draw_rect(_r(12, 12, 456, 276), Color(0, 0, 0, 0.35))
	SettingsArt._grid(self, _r(12, 12, 456, 276), 38 * _k, Color(1, 1, 1, 0.07))
	for w: Array in [[228, 12, 14, 170], [228, 236, 14, 52]]:
		_box(w[0], w[1], w[2], w[3], Color("#8b8272"), 2, Color("#2b2620"), 2)
	var path: Array[Vector2] = [Vector2(110, 90), Vector2(150, 170), Vector2(235, 209), Vector2(310, 170), Vector2(374, 100)]
	var show := _p(t, 0.9, 1.6)
	var go := _p(t, 1.7, 4.2)
	var length := 0.0
	for i in range(1, path.size()):
		length += path[i].distance_to(path[i - 1])
	for d in range(0, int(length * show), 14):
		var p := _along(path, float(d))
		_dot(p.x, p.y, 3, Color(AppTheme.ACCENT, 0.9 if d > go * length else 0.25))
	if show > 0.0:
		_ring(374, 100, 20, Color(AppTheme.ACCENT, show), 2.5)
	var b := _along(path, maxf(0.0, go * length - 44))
	_tok(b.x - (22 if go <= 0.08 else 0), b.y + (26 if go <= 0.08 else 0), 15, HERO2)
	var a := _along(path, go * length)
	_tok(a.x, a.y, 17, HERO)
	_frame(12, 12, 456, 276)
	_card(20, 20, 30, 56)
	_ico("mouse-pointer-2", 35, 34, 13, AppTheme.MUTED)
	_box(22, 48, 26, 26, Color(AppTheme.ACCENT, 0.3), 4)
	_ico("footprints", 35, 61, 13, AppTheme.ACCENT)
	_cur(_way(t, [[0.1, 180, 250], [0.8, 374, 100], [1.6, 374, 100], [2.6, 420, 200]]), _in(t, 0.8, 1.1))


static func _along(path: Array[Vector2], d: float) -> Vector2:
	for i in range(1, path.size()):
		var l := path[i].distance_to(path[i - 1])
		if d <= l:
			return path[i - 1].lerp(path[i], d / l)
		d -= l
	return path[-1]


func _sound(t: float) -> void:
	_card(14, 14, 236, 272)
	var on := t > 1.1
	for i in 9:
		var x := 28.0 + (i % 3) * 72
		var y := 30.0 + (i / 3) * 62
		var lit := i == 4 and on
		_box(x, y, 64, 54, Color(AppTheme.ACCENT, 0.3) if lit else AppTheme.SURFACE3, 7, AppTheme.ACCENT if lit else AppTheme.BORDER, 2 if lit else 1)
		_ico(["flame", "wind", "bell", "swords", "cloud-rain", "skull", "music", "door-open", "zap"][i], x + 32, y + 22, 18, AppTheme.ACCENT if lit else AppTheme.MUTED)
		_bar(x + 14, y + 40, 36, 0.4)
	for i in 26:
		var a := absf(sin(t * 5.0 + i * 0.9) * sin(t * 2.3 + i * 0.4)) if on else 0.06
		_bar(28 + i * 8, 262 - 34 * a, 5, 0.9, 4 + 34 * a, AppTheme.ACCENT)
	_map(266, 14, 200, 272, 0.45, Vector2(0.5, 0.45), 0.45 * _p(t, 1.1, 1.9))
	if on:
		_rain(266, 14, 200, 272, t, _p(t, 1.1, 1.9))
	_frame(266, 14, 200, 272)
	_cur(_way(t, [[0.1, 220, 250], [0.9, 132, 118], [1.5, 132, 118], [2.6, 200, 230]]), _in(t, 0.9, 1.3))


func _rain(x: float, y: float, w: float, h: float, t: float, a: float) -> void:
	for i in 70:
		var px := x + fmod(fposmod(sin(i * 12.9898) * 43758.5, 1.0) * w + t * 30.0, w)
		var py := y + fmod(fposmod(sin(i * 78.233) * 24634.6, 1.0) * h + t * 420.0, h)
		if py + 11 < y + h and px - 3 > x:
			_line(px, py, px - 3, py + 10, Color(0.8, 0.9, 1.0, 0.5 * a), 1.2)


func _display(t: float) -> void:
	_card(14, 20, 226, 256)
	_txt(I18n.t("Display##tab"), 28, 42, 13)
	var dark := _in(t, 1.2, 2.8)
	var pause := t >= 3.8
	for i in 4:
		var x := 28.0 + (i % 2) * 102
		var y := 54.0 + (i / 2) * 78
		var lit := i == 0 and not dark and not pause or i == 1 and dark or i == 3 and pause
		_box(x, y, 94, 70, Color(AppTheme.ACCENT, 0.28) if lit else AppTheme.SURFACE3, 7, AppTheme.ACCENT if lit else AppTheme.BORDER, 2 if lit else 1)
		_ico(["cast", "eclipse", "snowflake", "clock"][i], x + 47, y + 28, 22, AppTheme.ACCENT if lit else AppTheme.MUTED)
		_bar(x + 22, y + 52, 50, 0.45)
	for i in 2:
		_bar(28, 222 + i * 16, [150, 120][i])
	_map(280, 70, 180, 112, 0.5, Vector2(0.55, 0.45), 1.0 if dark else 0.7 if pause else 0.0)
	if not dark:
		_tok(350, 136, 11, HERO, 0.4 if pause else 1.0)
	if pause:
		var left := 1.0 - (t - 3.8) * 0.06
		draw_arc(_v(370, 126), 32 * _k, -PI / 2, -PI / 2 + TAU * left, 40, AppTheme.ACCENT, 5 * _k, true)
		_txt("9:%02d" % (59 - floori((t - 3.8) * 1.0)), 340, 131, 16, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 60)
	_tv(280, 70, 180, 112)
	_txt(I18n.t("Players"), 280, 60, 11, AppTheme.MUTED)
	_cur(_way(t, [[0.1, 60, 250], [1.0, 176, 88], [2.7, 176, 88], [3.6, 176, 166], [5.0, 176, 166]]), _in(t, 1.0, 1.3) or _in(t, 2.6, 2.8) or _in(t, 3.6, 3.9))


func _dice(t: float) -> void:
	_map(12, 12, 456, 276, 0.7)
	draw_rect(_r(12, 12, 456, 276), Color(0, 0, 0, 0.25))
	_frame(12, 12, 456, 276)
	var fly := _p(t, 0.7, 1.9)
	for i in 3:
		var to := Vector2(170 + i * 70, 150 + [10, -20, 16][i])
		var p := Vector2(440, 320).lerp(to, fly) - Vector2(0, absf(sin(fly * PI * 2.5)) * 60 * (1.0 - fly))
		_die(p, 26, (1.0 - fly) * 9.0 + i, str([17, 4, 6][i]) if fly >= 1.0 else str(1 + int(t * 23 + i * 7) % 20), i == 0)
	var a := _p(t, 2.1, 2.4)
	if a > 0.0:
		_card(180, 212, 120, 44, a, 12)
		_txt("27", 180, 242, 24, Color(AppTheme.ACCENT, a), HORIZONTAL_ALIGNMENT_CENTER, 120)


func _die(at: Vector2, r: float, turn: float, face: String, gold: bool) -> void:
	var pts := PackedVector2Array()
	for i in 6:
		pts.append(_v(at.x + cos(turn + TAU * i / 6.0) * r, at.y + sin(turn + TAU * i / 6.0) * r))
	var c := AppTheme.ACCENT if gold else Color("#3a4a63")
	draw_circle(_v(at.x + 2, at.y + 6), r * _k, Color(0, 0, 0, 0.35), true, -1, true)
	draw_colored_polygon(pts, c)
	for i in 3:
		draw_line(pts[i * 2], _v(at.x, at.y), c.lightened(0.25), 1.2 * _k, true)
	pts.append(pts[0])
	draw_polyline(pts, c.lightened(0.35), 1.5 * _k, true)
	_txt(face, at.x - r, at.y + 5, 15, AppTheme.ON_ACCENT if gold else Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, r * 2)

# ================================================================ making maps and scenes

func _room(t: float) -> void:
	_pic(56, 12, 412, 276, "terrain/grass")
	SettingsArt._grid(self, _r(56, 12, 412, 276), 34 * _k, Color(1, 1, 1, 0.1))
	_card(10, 12, 38, 276)
	for i in 7:
		var on := i == 1 and t > 0.8
		if on:
			_box(14, 20 + i * 36, 30, 30, Color(AppTheme.ACCENT, 0.3), 5)
		_ico(["mouse-pointer-2", "square", "brick-wall", "door-closed", "paintbrush", "trees", "lightbulb"][i], 29, 35 + i * 36, 15, AppTheme.ACCENT if on else AppTheme.MUTED)
	var g := _p(t, 1.6, 2.8)
	if g > 0.0:
		var w := 204.0 * g
		var h := 136.0 * g
		_pic(124, 80, w, h, "pattern/stone_tiles")
		_box(120, 76, w + 8, h + 8, Color.TRANSPARENT, 3, Color("#8b8272"), 7)
		if t < 2.9:
			_card(124 + w + 14, 80 + h + 4, 54, 22, 0.96, 4)
			_txt("%d × %d" % [roundi(w / 34), roundi(h / 34)], 124 + w + 14, 80 + h + 19, 11, AppTheme.TEXT, HORIZONTAL_ALIGNMENT_CENTER, 54)
	var door := _p(t, 3.9, 4.1)
	if door > 0.0:
		_box(204, 213, 34, 9, Color("#a9743c"), 2, Color("#3f2614"), 1.5)
	var tree := _p(t, 4.6, 4.9)
	if tree > 0.0:
		_dot(396, 130, 26 * tree, Color("#2f5527"))
		_dot(392, 125, 18 * tree, Color("#457535"))
		_dot(388, 120, 8 * tree, Color("#679a4a"))
	_frame(56, 12, 412, 276)
	_cur(_way(t, [[0.1, 200, 240], [0.7, 30, 72], [1.0, 30, 72], [1.5, 124, 80], [1.7, 124, 80], [2.8, 328, 216], [3.7, 220, 217], [4.0, 220, 217], [4.6, 392, 130]]),
		_in(t, 0.7, 1.0) or _in(t, 1.6, 2.9) or _in(t, 3.8, 4.1) or _in(t, 4.6, 4.9))


func _layers(t: float) -> void:
	_map(12, 12, 316, 276, 0.42, Vector2(0.72, 0.3))
	_frame(12, 12, 316, 276)
	var gone := _p(t, 1.6, 2.0) - _p(t, 3.8, 4.2)
	if gone < 1.0:                               # the roof
		var a := 1.0 - gone
		_box(76, 58, 200, 150, Color(Color("#7d3b2a"), a), 3, Color(Color("#3c1a12"), a), 3)
		for i in 6:
			_line(80, 82 + i * 22, 272, 82 + i * 22, Color(0, 0, 0, 0.3 * a), 2)
		_line(176, 58, 176, 208, Color(Color("#a9573f"), a), 5)
	_card(338, 12, 130, 276)
	for i in 6:
		var y := 26.0 + i * 38
		var off := i == 1 and gone > 0.5
		if i == 1:
			_box(343, y - 4, 120, 30, Color(AppTheme.ACCENT, 0.18), 5)
		_ico("eye-off" if off else "eye", 357, y + 11, 13, AppTheme.MUTED if off else AppTheme.TEXT)
		_ico(["users", "house", "box", "lightbulb", "brick-wall", "mountain"][i], 379, y + 11, 13, AppTheme.ACCENT if i == 1 else AppTheme.MUTED)
		_bar(392, y + 8.5, [50, 34, 44, 38, 48, 40][i], 0.2 if off else 0.55)
	_cur(_way(t, [[0.1, 260, 240], [1.3, 358, 76], [4.4, 358, 76]]), _in(t, 1.4, 1.7) or _in(t, 3.6, 3.9))


func _lineup(t: float) -> void:
	_map(150, 12, 318, 276, 0.6)
	_frame(150, 12, 318, 276)
	_card(12, 12, 130, 276)
	_txt(I18n.t("Line-up"), 24, 32, 12)
	for i in 4:
		var y := 44.0 + i * 34
		if i == 0:
			_box(18, y, 118, 30, Color(AppTheme.ACCENT, 0.22), 5, AppTheme.ACCENT)
		_tok(34, y + 15, 9, [FOE, FOE, OTHER, HERO][i])
		_bar(50, y + 9, [52, 40, 46, 38][i], 0.7)
		_bar(50, y + 18, 26, 0.35)
	_txt("×3", 112, 63, 11, AppTheme.ACCENT)
	for i in 3:
		var a := _p(t, 1.4 + i * 0.7, 1.6 + i * 0.7)
		if a > 0.0:
			_tok([330, 380, 350][i], [90, 130, 170][i], 17 * (1.3 - 0.3 * a), FOE)
	for i in 3:                                  # where the party starts
		var a := _p(t, 3.9 + i * 0.25, 4.1 + i * 0.25)
		if a > 0.0:
			var p := Vector2(196 + (i % 2) * 40, 190 + i * 24)
			_dot(p.x, p.y, 13 * a, Color(HERO, 0.35))
			_ring(p.x, p.y, 13 * a, HERO, 2)
			_ico("star", p.x, p.y, 13 * a, Color.WHITE)
	_cur(_way(t, [[0.1, 200, 250], [0.7, 80, 60], [1.0, 80, 60], [1.4, 330, 90], [1.7, 330, 90], [2.1, 380, 130], [2.4, 380, 130], [2.8, 350, 170], [3.1, 350, 170], [4.0, 236, 240]]),
		_in(t, 0.7, 1.0) or _in(t, 1.4, 1.6) or _in(t, 2.1, 2.3) or _in(t, 2.8, 3.0))


func _flow(t: float) -> void:
	var fired := _p(t, 3.0, 3.3)
	_card(14, 14, 452, 62)
	_step("pentagon", I18n.t("Area entered"), 24, 25, _p(t, 0.3, 0.6), fired > 0.0)
	_step("skull", I18n.t("Group appears"), 174, 25, _p(t, 0.8, 1.1), fired > 0.0)
	_step("lightbulb", I18n.t("Light off"), 324, 25, _p(t, 1.3, 1.6), fired > 0.0)
	for i in 2:
		_ico("chevron-right", 167 + i * 150, 45, 13, AppTheme.ACCENT if fired > 0.0 else AppTheme.MUTED)
	_map(14, 84, 452, 202, 0.72, Vector2(0.62, 0.42), 0.45 * fired)
	_box(230, 116, 120, 130, Color(AppTheme.ACCENT, 0.12 + 0.2 * fired * (1.0 - _p(t, 3.3, 4.2))), 4, Color(AppTheme.ACCENT, 0.9), 2)
	for i in 2:
		var a := _p(t, 3.4 + i * 0.3, 3.7 + i * 0.3)
		if a > 0.0:
			_ring([390, 420][i], [140, 200][i], 17 + 22 * (1 - a), Color(FOE, 1.0 - a * 0.6), 2)
			_tok([390, 420][i], [140, 200][i], 16 * a, FOE)
	_tok(lerpf(112, 262, _p(t, 1.9, 3.0)), 190, 16, HERO)
	_frame(14, 84, 452, 202)


func _step(icon: String, s: String, x: float, y: float, a: float, lit: bool) -> void:
	_box(x, y, 136, 40, Color(AppTheme.SURFACE3, a), 7, Color(AppTheme.ACCENT if lit else AppTheme.BORDER, a), 2 if lit else 1)
	_ico(icon, x + 18, y + 20, 15, Color(AppTheme.ACCENT, a))
	_txt(s, x + 33, y + 24, 9.5, Color(AppTheme.TEXT, a), HORIZONTAL_ALIGNMENT_LEFT, 100)


func _dry(t: float) -> void:
	_map(150, 12, 318, 276, 0.6)
	_card(12, 12, 130, 276)
	var run := t > 0.9
	_button(I18n.t("Test run"), 22, 22, 110, run, "circle-play")
	for i in 5:
		var done := _p(t, 1.6 + i * 0.7, 1.8 + i * 0.7)
		var y := 58.0 + i * 38
		_box(20, y, 114, 32, Color(AppTheme.SURFACE3, 0.6 + 0.4 * done), 5)
		_ico("check" if done > 0.5 else ["pentagon", "message-square", "skull", "music", "door-open"][i], 35, y + 16, 13, AppTheme.SUCCESS if done > 0.5 else AppTheme.MUTED)
		_bar(50, y + 13.5, [66, 50, 58, 44, 60][i], 0.35 + 0.4 * done)
	var x := lerpf(180, 420, _p(t, 1.2, 5.0))
	_tok(x, 190 - 30 * sin(t), 15, HERO)
	for i in 2:
		if t > 3.0 + i * 0.2:
			_tok(360 + i * 34, 90 + i * 30, 15, FOE)
	_frame(150, 12, 318, 276)
	_cur(_way(t, [[0.1, 200, 250], [0.7, 78, 34], [1.1, 78, 34], [2.0, 110, 270]]), _in(t, 0.8, 1.1))


func _mood(t: float) -> void:
	var fog := _p(t, 0.9, 1.4)
	var rain := _p(t, 2.3, 2.9)
	_map(14, 14, 452, 218, 0.8, Vector2(0.6, 0.45), 0.4 * rain)
	if fog > 0.0:
		_veil(14, 14, 452, 218, Rect2(150, 60, 170, 130), 0.8 * fog)
	_tok(230, 140, 15, HERO)
	if rain > 0.0:
		_rain(14, 14, 452, 218, t, rain)
	_frame(14, 14, 452, 218)
	for i in 3:
		var on: bool = t > [0.9, 2.3, 3.7][i]
		var x := 60.0 + i * 124
		_box(x, 246, 112, 34, Color(AppTheme.ACCENT, 0.28) if on else AppTheme.SURFACE3, 7, AppTheme.ACCENT if on else AppTheme.BORDER, 2 if on else 1)
		_ico(["cloud-fog", "cloud-rain", "music"][i], x + 20, 263, 16, AppTheme.ACCENT if on else AppTheme.MUTED)
		if i == 2 and on:
			for j in 9:
				var a := absf(sin(t * 6 + j))
				_bar(x + 36 + j * 7, 271 - 16 * a, 4, 0.9, 4 + 14 * a, AppTheme.ACCENT)
		else:
			_bar(x + 36, 260.5, 58, 0.6 if on else 0.35)
	_cur(_way(t, [[0.1, 420, 200], [0.7, 110, 264], [1.2, 110, 264], [2.1, 234, 264], [2.6, 234, 264], [3.5, 358, 264], [5.0, 358, 264]]), _in(t, 0.8, 1.1) or _in(t, 2.2, 2.5) or _in(t, 3.6, 3.9))

# ================================================================ assets and library

func _parts(t: float) -> void:
	_card(150, 14, 316, 272)
	SettingsArt._grid(self, _r(150, 14, 316, 272), 40 * _k, Color(1, 1, 1, 0.05))
	var names := ["image", "lightbulb", "sparkles", "volume-2"]
	for i in 4:
		var y := 26.0 + i * 62
		_card(14, y, 124, 50)
		_ico(names[i], 36, y + 25, 18, AppTheme.ACCENT if t > 0.8 + i * 1.1 else AppTheme.MUTED)
		_bar(54, y + 17, [56, 44, 62, 50][i], 0.7)
		_bar(54, y + 28, [34, 50, 30, 40][i], 0.35)
	var glow := _p(t, 2.2, 2.7)
	var fire := _p(t, 3.3, 3.8)
	var flick := 0.9 + 0.1 * sin(t * 17) * sin(t * 7.3)
	for i in 7:
		if glow > 0.0:
			_dot(308, 128, (30 + i * 15) * flick, Color(1.0, 0.72, 0.3, 0.075 * glow))
	if t > 1.1:
		_box(302, 140, 12, 84, Color("#6d4527"), 4, Color("#2e1a0c"), 1.5)
		_box(296, 132, 24, 16, Color("#4a4d55"), 4, Color("#1c1e22"), 1.5)
	if fire > 0.0:
		for i in 14:
			var life := fmod(t * 0.9 + i * 0.137, 1.0)
			_dot(308 + sin(i * 2.1 + t * 3) * 9 * (1 - life), 132 - 52 * life, 9 * (1 - life) * fire, Color(1.0, 0.75 - 0.5 * life, 0.2, 0.75 * (1 - life)))
	if t > 4.4:
		for i in 3:
			var g := fmod(t * 0.8 + i * 0.33, 1.0)
			draw_arc(_v(308, 180), (30 + 60 * g) * _k, -0.5, 0.5, 12, Color(AppTheme.ACCENT, 0.7 * (1 - g)), 2 * _k, true)
			draw_arc(_v(308, 180), (30 + 60 * g) * _k, PI - 0.5, PI + 0.5, 12, Color(AppTheme.ACCENT, 0.7 * (1 - g)), 2 * _k, true)
	var i := clampi(floori(t / 1.1), 0, 3)
	var f := fmod(t, 1.1) / 1.1
	if t < 4.4:
		var from := Vector2(38, 52 + i * 62)
		var at := from.lerp(Vector2(308, 160), smoothstep(0.35, 0.95, f))
		_box(at.x - 14, at.y - 14, 28, 28, Color(AppTheme.ACCENT, 0.25), 6, AppTheme.ACCENT)
		_ico(names[i], at.x, at.y, 15)
		_cur(at + Vector2(4, 4), f > 0.3)


func _canvas(t: float) -> void:
	_card(14, 14, 452, 272)
	SettingsArt._grid(self, _r(14, 14, 452, 272), 40 * _k, Color(1, 1, 1, 0.06))
	var s := 1.0 + 0.5 * _p(t, 0.9, 1.9)
	var a := 0.6 * _p(t, 2.6, 3.7)
	draw_set_transform(_v(240, 150), a, Vector2.ONE * s)
	var side := 54.0 * _k
	draw_texture_rect(SettingsArt.surface("pattern/wood_planks"), Rect2(-side, -side * 0.6, side * 2, side * 1.2), true)
	draw_rect(Rect2(-side, -side * 0.6, side * 2, side * 1.2), Color("#2e1a0c"), false, 3 * _k)
	draw_rect(Rect2(-side, -side * 0.6, side * 2, side * 1.2).grow(6 * _k), AppTheme.ACCENT, false, 1.6 * _k / s)
	for q: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		draw_circle(Vector2(side * q.x, side * 0.6 * q.y) + q * 6 * _k, 5 * _k / s, Color.WHITE, true, -1, true)
	draw_line(Vector2(0, -side * 0.6 - 6 * _k), Vector2(0, -side * 0.6 - 26 * _k), AppTheme.ACCENT, 1.6 * _k / s, true)
	draw_circle(Vector2(0, -side * 0.6 - 28 * _k), 6 * _k / s, AppTheme.ACCENT, true, -1, true)
	draw_set_transform(Vector2.ZERO)
	var corner := Vector2(60, 38.4) * s
	var knob := Vector2(0, -60.4 * s).rotated(a)
	var at := Vector2(300, 188)
	if t < 2.2:
		at = Vector2(240, 150) + corner
	elif t < 2.6:
		at = (Vector2(240, 150) + corner).lerp(Vector2(240, 150) + knob, _p(t, 2.2, 2.6))
	else:
		at = Vector2(240, 150) + knob
	_cur(at, _in(t, 0.8, 2.0) or _in(t, 2.6, 3.8))


func _action(t: float) -> void:
	var on := t < 1.6 or t > 3.4
	_pic(14, 14, 452, 272, "pattern/stone_tiles")
	draw_rect(_r(14, 14, 452, 272), Color(0.02, 0.03, 0.08, 0.5 if on else 0.78))
	var flick := 1.0 + 0.04 * sin(t * 15)
	if on:
		for i in 9:
			_dot(180, 140, (20 + i * 12.5) * flick, Color(1.0, 0.75, 0.35, 0.05))
	_dot(180, 140, 17, Color("#3a2b22"))
	_dot(180, 140, 11, Color("#ffb347") if on else Color("#4a4038"))
	_dot(180, 140, 5, Color("#fff1b8") if on else Color("#5c5148"))
	_tok(300, 180, 17, HERO)
	_frame(14, 14, 452, 272)
	var open := _in(t, 0.9, 1.6) or _in(t, 2.8, 3.4)
	if open:
		_card(206, 100, 130, 58, 1.0, 12)
		_row("lightbulb", 211, 105, 120, 1.0, true, AppTheme.ACCENT)
		_row("pencil", 211, 131, 120)
	_cur(_way(t, [[0.1, 90, 250], [0.7, 182, 142], [1.0, 182, 142], [1.4, 250, 116], [1.8, 250, 116], [2.5, 182, 142], [2.9, 182, 142], [3.3, 250, 116]]),
		_in(t, 0.7, 0.95) or _in(t, 1.4, 1.65) or _in(t, 2.6, 2.85) or _in(t, 3.25, 3.5))


func _shelf(t: float) -> void:
	_card(14, 14, 116, 272)
	var on := 0 if t < 1.6 else 3
	for i in 7:
		_row(["layout-grid", "map", "image", "circle-dot", "volume-2", "lightbulb", "component"][i], 20, 24 + i * 27, 104, 1.0, i == on, AppTheme.ACCENT if i == on else Color.TRANSPARENT)
	_box(140, 14, 326, 24, AppTheme.SURFACE3, 6)
	_ico("search", 154, 26, 12, AppTheme.MUTED)
	var word := "Wache".left(clampi(floori((t - 3.2) / 0.13), 0, 5))
	_txt(word, 167, 30, 11)
	var hits := [1, 2, 6]
	var closing := _p(t, 4.0, 4.4)                # the hits move together
	for i in 12:
		var at := Vector2(i % 4, i / 4)
		if hits.has(i):
			at = at.lerp(Vector2(hits.find(i), 0), closing)
		var x := 140.0 + at.x * 83
		var y := 48.0 + at.y * 80
		if on == 0:
			_card(x, y, 76, 72)
			_file(x + 13, y + 6, 50, i)
		elif t < 4.0 or hits.has(i):
			_card(x, y, 76, 72)
			_tok(x + 38, y + 30, 20, [HERO, FOE, OTHER, HERO2, FOE, HERO2, OTHER, HERO, FOE, HERO, HERO2, OTHER][i])
		else:
			continue
		_bar(x + 18, y + 61, 40, 0.5)
	_cur(_way(t, [[0.1, 300, 200], [1.2, 70, 116], [1.8, 70, 116], [2.8, 260, 26], [3.2, 260, 26]]), _in(t, 1.3, 1.6) or _in(t, 2.9, 3.1))


func _folder(t: float) -> void:
	_card(14, 14, 134, 272)
	var at := _way(t, [[0.1, 380, 250], [0.8, 290, 92], [1.0, 290, 92], [2.2, 84, 102], [2.6, 84, 102], [3.6, 200, 220]])
	var held := _in(t, 0.9, 2.5)
	var over := held and at.x < 148
	for i in 5:
		var y := 26.0 + i * 32
		var x := 22.0 + (14 if i in [2, 3] else 0)
		if i == 2 and over:
			_box(18, y - 3, 126, 28, Color(AppTheme.ACCENT, 0.25), 5, AppTheme.ACCENT, 2)
		_ico("folder-open" if i == 2 and t > 2.0 else "folder", x + 10, y + 11, 14, AppTheme.ACCENT if i == 2 else AppTheme.MUTED)
		_bar(x + 24, y + 8.5, [60, 52, 44, 50, 58][i], 0.6)
	_txt("5" if t > 2.5 else "4", 128, 105, 10, AppTheme.ACCENT if t > 2.5 else AppTheme.MUTED)
	for i in 6:
		if i == 1 and t > 0.9:
			continue
		var x := 160.0 + (i % 3) * 104
		var y := 26.0 + (i / 3) * 128
		_card(x, y, 96, 116)
		_file(x + 8, y + 8, 80, i + 3)
		_bar(x + 20, y + 99, 54, 0.5)
	if held:
		_box(at.x - 30, at.y - 26, 60, 60, AppTheme.SURFACE2, 6, AppTheme.ACCENT, 1, 10)
		_file(at.x - 25, at.y - 21, 50, 4)
	_cur(at, held)

# ================================================================ generators

func _roll(t: float) -> void:
	var rolls := (1 if t > 1.0 else 0) + (1 if t > 3.6 else 0)
	var spin := _in(t, 0.9, 1.5) or _in(t, 3.5, 4.1)
	_card(40, 20, 400, 260)
	_txt(["Linina Buschgrund", "Borin Eisenfaust", "Thalia Sturmkind"][rolls] if not spin else "…", 62, 50, 16)
	_button(I18n.t("Reroll"), 336, 34, 86, spin, "dices")
	_line(56, 66, 424, 66, AppTheme.BORDER, 1)
	for i in 5:
		var y := 84.0 + i * 38
		var locked := i == 1 and t > 2.4
		if locked:
			_box(52, y - 12, 376, 30, Color(AppTheme.ACCENT, 0.12), 5)
		_bar(62, y, 60, 0.4)
		var n := rolls if not (locked and rolls > 1) else 1
		var w: float = [[170, 110, 220, 150, 190], [130, 190, 160, 210, 120], [200, 90, 180, 130, 230]][n][i]
		if spin and not locked:
			w = 90 + 130 * absf(sin(t * 20 + i))
		_bar(146, y, w, 0.8, 6, AppTheme.TEXT)
		_ico("lock", 398, y + 3, 13, AppTheme.ACCENT if locked else Color(AppTheme.MUTED, 0.5))
	_cur(_way(t, [[0.1, 420, 260], [0.8, 380, 46], [1.4, 380, 46], [2.1, 400, 126], [2.8, 400, 126], [3.4, 380, 46], [5.0, 380, 46]]), _in(t, 0.9, 1.1) or _in(t, 2.3, 2.5) or _in(t, 3.5, 3.7))


func _send(t: float) -> void:
	_card(14, 30, 176, 220)
	_tok(42, 60, 14, HERO2)
	_txt("Linina", 64, 65, 13)
	_ico("grip-vertical", 176, 46, 12, AppTheme.MUTED)
	for i in 6:
		_bar(30, 92 + i * 22, [130, 96, 140, 110, 124, 80][i])
	_map(210, 30, 256, 130, 0.5)
	_card(210, 172, 256, 78)
	_ico("book", 228, 192, 14, AppTheme.ACCENT)
	_bar(242, 189, 80, 0.7)
	var held := _in(t, 0.9, 2.4)
	var at := _way(t, [[0.1, 100, 270], [0.8, 176, 48], [1.0, 176, 48], [2.1, 330, 96], [2.4, 330, 96], [3.4, 420, 220]])
	if held and at.x > 210:
		_box(211, 31, 254, 128, Color(AppTheme.ACCENT, 0.2), 5, AppTheme.ACCENT, 2)
	_frame(210, 30, 256, 130)
	var put := _p(t, 2.4, 2.7)
	if put > 0.0:
		_tok(330, 96, 17 * (1.3 - 0.3 * put), HERO2)
	var noted := _p(t, 3.0, 3.4)
	if noted > 0.0:
		_tok(230, 222, 9, HERO2, noted)
		_bar(246, 219, 120 * noted, 0.8)
	if held:
		_card(at.x - 80, at.y - 8, 90, 34, 0.95, 10)
		_tok(at.x - 64, at.y + 9, 9, HERO2)
		_bar(at.x - 48, at.y + 6, 48, 0.8)
	_cur(at, held)


func _tables(t: float) -> void:
	_card(14, 14, 290, 272)
	var hit := 4 if t > 2.2 else -1
	for i in 7:
		var y := 28.0 + i * 36
		var run := _in(t, 1.0, 2.2) and floori(t * 14) % 7 == i
		if run or hit == i:
			_box(20, y - 5, 278, 30, Color(AppTheme.ACCENT, 0.24), 5, AppTheme.ACCENT if hit == i else Color.TRANSPARENT, 2)
		_txt(["1–2", "3–5", "6–9", "10–12", "13–16", "17–19", "20"][i], 32, y + 14, 11, AppTheme.ACCENT)
		_bar(84, y + 8, [150, 120, 180, 140, 190, 110, 160][i], 0.75 if hit == i else 0.4)
	_die(Vector2(390, 120), 40, (1.0 - _p(t, 1.0, 2.2)) * 8, "14" if t > 2.2 else str(1 + int(t * 19) % 20) if t > 1.0 else "20", true)
	var a := _p(t, 2.5, 2.9)
	if a > 0.0:
		_card(322, 190, 144, 60, a, 8)
		_bar(338, 208, 110, 0.8 * a)
		_bar(338, 224, 80, 0.4 * a)
	_cur(_way(t, [[0.1, 440, 260], [0.8, 392, 124], [1.4, 392, 124], [2.6, 440, 170]]), _in(t, 0.8, 1.1))

## The bestiary: a creature is chosen, "+" makes a mixed group, the group is dragged onto the map.
func _enemies(t: float) -> void:
	_map(206, 12, 262, 276, 0.6)
	_frame(206, 12, 262, 276)
	_card(12, 12, 184, 276)
	_box(20, 20, 132, 20, AppTheme.SURFACE3, 5)
	_ico("search", 31, 30, 11, AppTheme.MUTED)
	_box(158, 20, 30, 20, AppTheme.SURFACE3, 5)
	_ico("filter", 173, 30, 11, AppTheme.MUTED)
	var at := _way(t, [[0.2, 250, 260], [0.9, 80, 80], [1.3, 80, 80], [2.0, 178, 152], [2.5, 178, 152], [3.3, 70, 250], [3.6, 70, 250], [4.9, 330, 140], [5.2, 330, 140], [6.2, 420, 240]])
	for i in 4:
		var y := 48.0 + i * 36
		var on := i == 0 and t > 1.0 or i == 2 and t > 2.3
		if on:
			_box(17, y, 174, 32, Color(AppTheme.ACCENT, 0.2), 5)
		_tok(36, y + 16, 12, [FOE, OTHER, HERO2, FOE][i])
		_bar(56, y + 9, [62, 48, 70, 54][i], 0.8)
		_bar(56, y + 19, [40, 52, 34, 44][i], 0.35)
		if i == 2 and _in(t, 1.7, 3.0):
			_box(168, y + 6, 20, 20, AppTheme.ACCENT if t > 2.2 else AppTheme.SURFACE3, 5)
			_ico("plus", 178, y + 16, 12, AppTheme.ON_ACCENT if t > 2.2 else AppTheme.TEXT)
	_box(17, 200, 174, 82, AppTheme.SURFACE3, 6, AppTheme.BORDER)
	var many := t > 2.3
	if t > 1.0:
		_tok(40, 222, 12, FOE)
		_txt("× 2", 58, 226, 11)
	if many:
		_tok(108, 222, 12, HERO2)
		_txt("× 1", 126, 226, 11)
	_button(I18n.t("Place"), 30, 250, 148, _in(t, 3.4, 3.7), "map-pin")
	var held := _in(t, 3.5, 5.2)
	var spots := [Vector2(0, 0), Vector2(38, 0), Vector2(0, 38)]
	var put := _p(t, 5.1, 5.4)
	for i in 3:
		var o: Vector2 = spots[i]
		if held and at.x > 206:
			_box(at.x - 19 + o.x, at.y - 19 + o.y, 38, 38, Color(AppTheme.ACCENT, 0.18), 2, AppTheme.ACCENT)
			_tok(at.x + o.x, at.y + o.y, 16, HERO2 if i == 2 else FOE, 0.75)
		elif put > 0.0:
			_tok(330 + o.x, 140 + o.y, 16 * (1.25 - 0.25 * put), HERO2 if i == 2 else FOE)
	_cur(at, _in(t, 0.95, 1.2) or _in(t, 2.2, 2.4) or held)


## The pause screen: a quiet picture, sparks, the clock runs down.
func _pause(t: float) -> void:
	for i in 9:                                  # evening sky down to the ground
		draw_rect(_r(60, 30 + i * 24, 360, 24.6), Color("#182338").lerp(Color("#5a3b3a"), i / 9.0))
	_dot(350, 76, 15, Color("#e8dfc4"))
	_dot(344, 72, 13, Color("#1d2940"))
	for i in 14:
		_dot(80 + fmod(i * 83.0, 320), 40 + fmod(i * 37.0, 80), 1.0 + 0.5 * sin(t * 2 + i), Color(1, 1, 1, 0.55))
	for i in 6:                                  # trees against the light
		var x := 78.0 + i * 64
		var h: float = [70, 96, 58, 64, 104, 76][i]
		draw_colored_polygon(PackedVector2Array([_v(x - 26, 210), _v(x, 210 - h), _v(x + 26, 210)]), Color("#121a24"))
	draw_rect(_r(60, 206, 360, 40), Color("#10151c"))
	var flare := 1.0 + 0.08 * sin(t * 9) + 0.05 * sin(t * 14.3)
	for i in 5:
		_dot(240, 194, (12 + i * 9) * flare, Color(1.0, 0.55, 0.2, 0.08))
	_ico("flame", 240, 196, 36 * flare, Color("#ffb454"))
	for i in 3:
		_tok([172, 202, 284][i], 218, 13, [HERO, HERO2, OTHER][i])
	for i in 9:
		var a := fmod(t * 0.5 + i * 0.37, 1.0)
		_dot(240 + sin(i * 2.1 + t) * 26 * a + (i - 4) * 4, 190 - a * 120, 1.6, Color(1.0, 0.7, 0.35, 0.8 * (1.0 - a)))
	var left := 598 - floori(t)
	_box(326, 206, 84, 30, Color(0, 0, 0, 0.45), 8)
	_txt("%02d:%02d" % [left / 60, left % 60], 326, 227, 17, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER, 84)
	_tv(60, 30, 360, 216)


## The history: results come in on top, one gets a star, one is pinned, one goes.
func _history(t: float) -> void:
	_card(14, 14, 236, 272)
	_txt(I18n.t("NPC"), 32, 40, 13)
	for i in 5:
		_bar(32, 66 + i * 30, 48, 0.4)
		_bar(96, 66 + i * 30, [110, 84, 128, 92, 116][(i + (1 if t > 0.9 else 0)) % 5], 0.8, 6, AppTheme.TEXT)
	_button(I18n.t("Reroll"), 32, 252, 100, _in(t, 0.7, 1.0), "dices")
	_card(262, 14, 204, 272)
	_ico("history", 280, 34, 13, AppTheme.ACCENT)
	_bar(294, 31, 60, 0.6)
	var come := _p(t, 0.9, 1.2)
	var pinned := _p(t, 3.4, 3.8)
	var gone := _p(t, 4.9, 5.2)
	for i in 6:
		var y := 52.0 + (i - 1 + come) * 38
		var a := come if i == 0 else 1.0
		if i == 3:                               # goes up to its place on top
			y = lerpf(y, 52.0, pinned)
		elif i < 3:
			y += 38 * pinned
		elif i > 4:
			y -= 38 * gone
		if i == 4:
			a = 1.0 - gone
		if a <= 0.0 or y > 262:
			continue
		if i == 0 and t < 2.0 or i == 3 and pinned > 0.0:
			_box(268, y - 4, 192, 34, Color(AppTheme.ACCENT, 0.18 * a), 5)
		_ico(["user", "flame", "message-square", "store", "user", "scroll"][i], 282, y + 13, 13, Color(AppTheme.MUTED, a))
		_bar(296, y + 6, [84, 66, 92, 74, 58, 80][i], 0.8 * a)
		_bar(296, y + 17, [60, 88, 50, 64, 76, 46][i], 0.35 * a)
		if i == 1 and t > 2.3:
			_ico("star-filled", 446, y + 13, 14, AppTheme.WARNING)
		if i == 3 and t > 3.4:
			_ico("pin-filled", 446, y + 13, 14, AppTheme.ACCENT)
		if i == 4 and _in(t, 4.3, 5.2):
			_ico("trash-2", 446, y + 13, 14, Color(AppTheme.TEXT, a))
	_cur(_way(t, [[0.1, 200, 200], [0.6, 80, 262], [1.1, 80, 262], [2.1, 446, 106], [2.5, 446, 106], [3.2, 446, 182], [3.5, 446, 182], [4.5, 446, 222], [5.0, 446, 222]]),
		_in(t, 0.7, 0.9) or _in(t, 2.2, 2.45) or _in(t, 3.3, 3.5) or _in(t, 4.8, 5.0))


## The lists behind a generator: one is switched on, an entry comes more often, a new one is written.
func _lists(t: float) -> void:
	_card(14, 14, 170, 272)
	for i in 6:
		var y := 30.0 + i * 42
		var on := i != 1 and (i != 3 or t > 1.0)
		_box(26, y + 2, 26, 14, AppTheme.ACCENT if on else AppTheme.SURFACE3, 7, AppTheme.BORDER)
		_dot(45 if on else 33, y + 9, 5, AppTheme.ON_ACCENT if on else AppTheme.MUTED)
		_bar(62, y + 6, [80, 64, 92, 74, 58, 86][i], 0.8 if on else 0.3)
	_card(196, 14, 270, 272)
	for i in 6:
		var y := 32.0 + i * 34
		var new := i == 5
		var a := _p(t, 4.6, 4.8) if new else 1.0
		if a <= 0.0:
			continue
		_bar(212, y + 4, [130, 96, 150, 110, 84, 122][i], 0.8 * a, 6, AppTheme.TEXT)
		var n := 3 if i == 2 and t > 2.6 else 1 if i == 4 else 2
		for d in 3:
			if d < n:
				_dot(412 + d * 14, y + 7, 4, Color(AppTheme.ACCENT, a))
			else:
				_ring(412 + d * 14, y + 7, 3.6, Color(AppTheme.MUTED, a), 1.2)
	_box(208, 250, 214, 24, AppTheme.SURFACE3, 5, AppTheme.ACCENT if _in(t, 3.2, 4.7) else AppTheme.BORDER)
	_ico("plus", 222, 262, 11, AppTheme.MUTED)
	if t < 4.6:
		_bar(236, 259, 130 * _p(t, 3.4, 4.4), 0.8, 6, AppTheme.TEXT)
	_cap("↵" if Platform.mac_keys() else Platform.fit("↩"), 444, 262, _in(t, 4.4, 4.7))
	_cur(_way(t, [[0.1, 160, 270], [0.8, 38, 165], [1.2, 38, 165], [2.3, 440, 107], [2.8, 440, 107], [3.2, 300, 262], [5.6, 300, 262]]), _in(t, 0.9, 1.1) or _in(t, 2.5, 2.7) or _in(t, 3.15, 3.3))


## A generator of one's own: rows from lists, dice and other generators make a result.
func _kit(t: float) -> void:
	_card(14, 14, 226, 272)
	for i in 5:
		var a := _p(t, 0.4 + i * 0.75, 0.7 + i * 0.75)
		if a <= 0.0:
			continue
		var y := 26.0 + i * 50 + (1.0 - a) * 12
		_box(24, y, 206, 42, Color(AppTheme.SURFACE3, a), 6, Color(AppTheme.BORDER, a))
		_ico("grip-vertical", 36, y + 21, 11, Color(AppTheme.MUTED, a))
		_ico(["type", "list", "dices", "user", "list"][i], 56, y + 21, 14, Color(AppTheme.ACCENT, a))
		_bar(74, y + 13, [48, 62, 54, 40, 58][i], 0.8 * a)
		_bar(74, y + 24, [100, 84, 60, 92, 76][i], 0.35 * a)
		if i == 4:
			_ico("eye-off", 214, y + 21, 13, Color(AppTheme.MUTED, a))
	_card(254, 14, 212, 272, 1.0, 6)
	_ico("sailboat", 278, 42, 20, AppTheme.ACCENT)
	for i in 5:
		var a := _p(t, 0.8 + i * 0.75, 1.1 + i * 0.75)
		if a <= 0.0:
			continue
		if i == 0:
			_bar(296, 38, 110, a, 8, AppTheme.TEXT)
			_line(266, 62, 454, 62, Color(AppTheme.BORDER, a), 1)
		else:
			var y := 80.0 + (i - 1) * 44
			_bar(270, y, 32 if i == 4 else 44, 0.4 * a)
			_bar(326, y, [0, 112, 58, 96, 120][i], 0.8 * a, 6, AppTheme.TEXT)
			if i == 1:
				_bar(326, y + 13, 84, 0.8 * a, 6, AppTheme.TEXT)
			if i == 4:
				_ico("eye-off", 314, y + 3, 11, Color(AppTheme.MUTED, a))
	if t > 4.6:
		_button(I18n.t("Generate"), 270, 254, 180, _in(t, 5.3, 5.7), "dices")
	_cur(_way(t, [[4.2, 300, 330], [5.2, 360, 266], [6.2, 360, 266]]), _in(t, 5.3, 5.6))


# ================================================================ world, campaign, wiki, rules

func _world(t: float) -> void:
	_pic(12, 12, 456, 276, "terrain/sand")
	draw_rect(_r(12, 12, 456, 276), Color("#c9b88a", 0.35))
	var sea := PackedVector2Array()
	for q: Vector2 in [Vector2(330, 12), Vector2(300, 60), Vector2(340, 110), Vector2(322, 170), Vector2(370, 220), Vector2(350, 288), Vector2(468, 288), Vector2(468, 12)]:
		sea.append(_v(q.x, q.y))
	draw_colored_polygon(sea, Color("#3f7f93"))
	for i in 4:
		_dot([70, 96, 120, 150][i], [60, 48, 66, 52][i], 13, Color("#7b7466"))
		_dot([70, 96, 120, 150][i] - 3, [60, 48, 66, 52][i] - 4, 7, Color("#a29a89"))
	for i in 7:
		_dot(180 + i * 17, 236 + 12 * sin(i * 2.0), 11, Color("#3f6b33"))
	var route: Array[Vector2] = [Vector2(66, 214), Vector2(120, 160), Vector2(196, 150), Vector2(250, 104), Vector2(290, 140)]
	var go := _p(t, 0.8, 3.4) * 0.62 + _p(t, 5.0, 6.8) * 0.38
	var length := 0.0
	for i in range(1, route.size()):
		length += route[i].distance_to(route[i - 1])
	for d in range(0, int(length), 13):
		var p := _along(route, float(d))
		_dot(p.x, p.y, 2.8, Color("#4d2f1a") if d > go * length else AppTheme.ACCENT)
	for i in 3:
		var p: Vector2 = [route[0], route[2], route[4]][i]
		_dot(p.x, p.y, 8, Color("#4d2f1a"))
		_ico(["house", "castle", "map-pin"][i], p.x, p.y, 10, Color.WHITE)
	var at := _along(route, go * length)
	_tok(at.x, at.y - 4, 14, HERO)
	_frame(12, 12, 456, 276)
	_card(350, 22, 106, 36, 0.95)
	_ico("calendar", 366, 40, 14, AppTheme.ACCENT)
	_txt(I18n.t("Day %d") % (1 + floori(go * 6)), 380, 44, 12)
	var a := _p(t, 3.5, 3.8) * (1.0 - _p(t, 4.7, 5.0))
	if a > 0.0:
		_card(150, 180, 170, 56, a, 12)
		_ico("swords", 172, 208, 20, Color(AppTheme.DANGER, a))
		_bar(192, 198, 104, 0.8 * a)
		_bar(192, 212, 70, 0.4 * a)


func _calendar(t: float) -> void:
	_card(14, 14, 280, 272)
	_txt("Hammer 1492", 30, 40, 14)
	var day := 9 + floori(_p(t, 0.8, 4.6) * 8)
	for i in 28:
		var x := 30.0 + (i % 7) * 36
		var y := 56.0 + (i / 7) * 54
		var on := i == day
		_box(x, y, 32, 46, Color(AppTheme.ACCENT, 0.9) if on else Color(AppTheme.SURFACE3, 1.0 if i > day else 0.5), 5, AppTheme.BORDER)
		_txt(str(i + 1), x + 6, y + 14, 9, AppTheme.ON_ACCENT if on else AppTheme.MUTED)
		if i in [12, 16]:
			_dot(x + 16, y + 32, 5, FOE if i == 12 else HERO2)
	var rain := day >= 13
	_card(306, 14, 160, 130)
	_ico("cloud-rain" if rain else "sun", 386, 62, 44, Color("#8fb7dd") if rain else Color("#f2c14e"))
	_txt("7 °C" if rain else "16 °C", 306, 116, 16, Color.TRANSPARENT, HORIZONTAL_ALIGNMENT_CENTER, 160)
	_card(306, 156, 160, 130)
	for i in 3:
		_tok(330, 180 + i * 38, 12, [HERO, HERO2, OTHER][i])
		_bar(350, 173 + i * 38, [70, 58, 64][i], 0.7)
		_bar(350, 184 + i * 38, 90.0 * [0.8, 0.5, 0.95][i], 0.9, 4, AppTheme.SUCCESS)


func _switcher(t: float) -> void:
	var second := t > 2.8
	if not second:
		_map(0, 0, W, 130, 0.8, Vector2(0.3, 0.4), 0.45)
	else:
		_pic(0, 0, W, 130, "terrain/sand")
		draw_rect(_r(0, 0, W, 130), Color(0, 0, 0, 0.35))
	_txt("Sturmküste" if second else "Grauenfels", 28, 92, 26, Color.WHITE)
	_ico("chevron-down", 178 if second else 172, 84, 18, Color.WHITE)
	for i in 3:
		_card(28 + i * 146, 150, 134, 130)
		_pic(28 + i * 146 + 6, 156, 122, 64, [["terrain/grass", "pattern/bricks", "terrain/rock"], ["terrain/sand", "pattern/marble", "terrain/cave_floor"]][1 if second else 0][i])
		_bar(40 + i * 146, 232, [80, 64, 90][i], 0.75)
		_bar(40 + i * 146, 246, [50, 70, 40][i], 0.4)
	if _in(t, 1.1, 2.8):
		var a := _p(t, 1.1, 1.3)
		_card(28, 104, 190, 92, a, 12)
		for i in 3:
			_row("globe", 34, 112 + i * 27, 178, a, i == 1 and t > 1.8, AppTheme.ACCENT if i == 0 else Color.TRANSPARENT)
	_cur(_way(t, [[0.1, 380, 220], [0.8, 176, 84], [1.3, 176, 84], [2.0, 110, 148], [2.8, 110, 148], [4.0, 300, 230]]), _in(t, 0.8, 1.1) or _in(t, 2.5, 2.8))


func _page(t: float) -> void:
	_card(14, 10, 452, 280)
	_map(15, 11, 450, 92, 0.75, Vector2(0.35 + 0.02 * t, 0.4), 0.2)
	_dot(66, 104, 32, AppTheme.SURFACE2)
	_tok(66, 104, 28, HERO2)
	_txt("Mira Funkenflug", 108, 128, 17)
	for i in 3:
		var a := _p(t, 0.4 + i * 0.3, 0.7 + i * 0.3)
		_box(108 + i * 88, 138, 80, 18, Color(AppTheme.SURFACE3, a), 9, Color(AppTheme.BORDER, a))
		_bar(120 + i * 88, 145, 54, 0.5 * a, 4)
	for i in 4:
		var a := _p(t, 1.2 + i * 0.2, 1.5 + i * 0.2)
		_bar(34, 176 + i * 16, [250, 226, 262, 170][i], 0.45 * a)
	var link := _p(t, 2.0, 2.3)
	_box(174, 203, 74, 16, Color(AppTheme.ACCENT, 0.2 * link), 4)
	_bar(180, 208, 62, link, 5, AppTheme.ACCENT)
	_card(326, 168, 126, 108)
	for i in 4:
		var a := _p(t, 1.6 + i * 0.25, 1.9 + i * 0.25)
		_bar(338, 182 + i * 24, 38, 0.35 * a)
		_bar(384, 182 + i * 24, [54, 40, 58, 30][i], 0.8 * a)
	var c := _p(t, 3.8, 4.1)
	if c > 0.0:
		_card(150, 224, 168, 58, c, 12)
		_ico("castle", 172, 252, 20, Color(AppTheme.ACCENT, c))
		_bar(190, 242, 100, 0.8 * c)
		_bar(190, 256, 70, 0.4 * c)
	_cur(_way(t, [[2.4, 420, 270], [3.6, 210, 212]]))


func _secret(t: float) -> void:
	var known := t > 2.4
	_card(14, 14, 270, 272)
	_tok(42, 44, 15, OTHER)
	_txt("Baron Aldric", 66, 49, 14)
	for i in 3:
		_bar(30, 76 + i * 15, [220, 190, 206][i])
	_box(24, 128, 250, 74, Color(AppTheme.ACCENT if known else AppTheme.DANGER, 0.12), 6, Color(AppTheme.ACCENT if known else AppTheme.DANGER, 0.6))
	_ico("eye" if known else "eye-off", 42, 146, 15, AppTheme.ACCENT if known else AppTheme.DANGER)
	for i in 3:
		_bar(60 if i == 0 else 36, 143 + i * 17, [180, 214, 150][i], 0.6)
	for i in 3:
		_bar(30, 218 + i * 15, [200, 214, 120][i])
	_box(330, 20, 118, 258, Color("#0b0c0f"), 16, Color(1, 1, 1, 0.25), 1, 8)
	_box(336, 34, 106, 230, AppTheme.SURFACE, 6)
	_tok(356, 56, 10, OTHER)
	_bar(372, 53, 54, 0.8)
	for i in 3:
		_bar(346, 78 + i * 13, [84, 70, 78][i])
	var a := _p(t, 2.7, 3.2)
	if a > 0.0:
		_box(342, 122, 94, 52, Color(AppTheme.ACCENT, 0.16 * a), 5, Color(AppTheme.ACCENT, 0.7 * a))
		for i in 3:
			_bar(350, 131 + i * 13, [74, 80, 50][i], 0.7 * a)
	for i in 3:
		_bar(346, lerpf(122, 186, a) + i * 13, [80, 84, 46][i])
	_cur(_way(t, [[0.1, 220, 260], [1.9, 42, 148], [2.8, 42, 148], [4.0, 200, 250]]), _in(t, 2.1, 2.4))


func _graph(t: float) -> void:
	var nodes: Array = [[240, 150, 24, "castle"], [130, 90, 17, "user"], [350, 84, 17, "user"], [110, 214, 17, "map-pin"], [250, 250, 15, "flag"], [384, 206, 17, "shield"], [60, 146, 13, "swords"], [430, 130, 13, "scroll"], [210, 46, 13, "users"]]
	var links := [[0, 1], [0, 2], [0, 3], [0, 4], [0, 5], [1, 6], [2, 7], [1, 8], [2, 8], [3, 4], [5, 7]]
	var pts: Array[Vector2] = []
	for i in nodes.size():
		pts.append(Vector2(nodes[i][0], nodes[i][1]) + Vector2(sin(t * 0.785 * 2 + i), cos(t * 0.785 + i * 1.7)) * 5)
	var focus := 1 if t > 2.4 and t < 6.4 else -1
	for l: Array in links:
		var on: bool = focus in l
		_line(pts[l[0]].x, pts[l[0]].y, pts[l[1]].x, pts[l[1]].y, AppTheme.ACCENT if on else Color(AppTheme.MUTED, 0.35 if focus < 0 else 0.12), 2.5 if on else 1.5)
	for i in nodes.size():
		var near: bool = focus < 0 or i == focus or links.any(func(l: Array) -> bool: return focus in l and i in l)
		var c: Color = [OTHER, HERO2, HERO2, HERO, FOE, OTHER, FOE, HERO, HERO2][i]
		_dot(pts[i].x, pts[i].y, nodes[i][2] + 2, AppTheme.SURFACE)
		_dot(pts[i].x, pts[i].y, nodes[i][2], Color(c, 1.0 if near else 0.25))
		_ico(nodes[i][3], pts[i].x, pts[i].y, float(nodes[i][2]) * 0.95, Color(1, 1, 1, 1.0 if near else 0.3))
	_cur(_way(t, [[0.4, 420, 270], [2.4, 134, 94], [6.0, 134, 94], [7.0, 200, 200]]))


func _stat(t: float) -> void:
	_card(14, 14, 150, 272)
	_box(22, 22, 134, 22, AppTheme.SURFACE3, 5)
	_ico("search", 34, 33, 11, AppTheme.MUTED)
	var on := t > 1.2
	for i in 7:
		var y := 52.0 + i * 32
		if i == 2 and on:
			_box(18, y - 3, 142, 29, Color(AppTheme.ACCENT, 0.22), 5)
		_tok(34, y + 11, 9, [FOE, OTHER, FOE, HERO2, FOE, OTHER, HERO][i])
		_bar(50, y + 5, [70, 56, 62, 80, 48, 66, 58][i], 0.7)
		_bar(50, y + 15, [40, 34, 46, 30, 38, 28, 42][i], 0.35)
	var a := _p(t, 1.2, 1.6)
	_card(174, 14, 292, 272)
	if a <= 0.0:
		_ico("book-open", 320, 140, 40, Color(AppTheme.MUTED, 0.4))
	else:
		_txt("Oger", 190, 42, 18, Color(AppTheme.TEXT, a))
		_line(190, 52, 450, 52, Color(FOE, a), 2)
		for i in 3:
			_box(190 + i * 62, 62, 56, 38, Color(AppTheme.SURFACE3, a), 5, Color(AppTheme.BORDER, a))
			_txt(["11", "59", "12 m"][i], 190 + i * 62, 80, 13, Color(AppTheme.TEXT, a), HORIZONTAL_ALIGNMENT_CENTER, 56)
			_bar(204 + i * 62, 89, 28, 0.35 * a, 4)
		for i in 6:
			_txt(["19", "8", "16", "5", "7", "7"][i], 190 + i * 43, 124, 12, Color(AppTheme.TEXT, a), HORIZONTAL_ALIGNMENT_CENTER, 38)
			_bar(199 + i * 43, 130, 20, 0.35 * a, 3)
		for i in 5:
			_bar(190, 150 + i * 15, [220, 246, 200, 236, 120][i], 0.4 * a)
		_box(190, 240, 60, 20, Color(AppTheme.ACCENT, 0.25 * a), 5, Color(AppTheme.ACCENT, a))
		_txt("+6", 190, 254, 11, Color(AppTheme.ACCENT, a), HORIZONTAL_ALIGNMENT_CENTER, 60)
		_box(258, 240, 76, 20, Color(AppTheme.ACCENT, 0.25 * a), 5, Color(AppTheme.ACCENT, a))
		_txt("2d8 + 4", 258, 254, 11, Color(AppTheme.ACCENT, a), HORIZONTAL_ALIGNMENT_CENTER, 76)
		_tok(424, 80, 24, FOE, a)
	if t > 3.4:
		var fly := _p(t, 3.4, 4.0)
		_die(Vector2(296, 236).lerp(Vector2(392, 210), fly), 18, (1 - fly) * 6, "13" if fly >= 1 else str(1 + int(t * 17) % 20), true)
	_cur(_way(t, [[0.1, 260, 240], [1.0, 90, 128], [1.6, 90, 128], [2.8, 296, 250], [4.4, 296, 250]]), _in(t, 1.0, 1.3) or _in(t, 3.1, 3.4))


func _sources(t: float) -> void:
	for i in 3:
		var y := 20.0 + i * 88
		_card(40, y, 400, 78)
		_box(52, y + 12, 54, 54, AppTheme.SURFACE3, 6)
		_ico(["book-open", "library", "scroll"][i], 79, y + 39, 24, AppTheme.ACCENT)
		_bar(122, y + 20, [150, 120, 170][i], 0.8, 6)
		_bar(122, y + 36, [220, 190, 160][i])
		var f := _p(t, 1.0, 2.8) if i == 1 else 1.0 if i == 0 else 0.0
		if f >= 1.0:
			_dot(406, y + 39, 13, Color(AppTheme.SUCCESS, 0.25))
			_ico("check", 406, y + 39, 15, AppTheme.SUCCESS)
		elif f > 0.0:
			_bar(122, y + 56, 230, 0.25, 6)
			_bar(122, y + 56, 230 * f, 1.0, 6, AppTheme.ACCENT)
			_txt("%d %%" % roundi(f * 100), 384, y + 43, 11)
		else:
			_button("", 388, y + 29, 36, i == 1 and _in(t, 0.8, 1.0), "")
			_ico("download", 406, y + 39, 13)
	_cur(_way(t, [[0.1, 300, 270], [0.8, 408, 148], [1.4, 408, 148], [2.6, 330, 270]]), _in(t, 0.8, 1.1))


func _shop(t: float) -> void:
	_box(14, 14, 452, 24, AppTheme.SURFACE3, 6)
	_ico("search", 28, 26, 12, AppTheme.MUTED)
	var f := _p(t, 1.3, 2.9)
	for i in 8:
		var x := 14.0 + (i % 4) * 115
		var y := 48.0 + (i / 4) * 122
		_card(x, y, 107, 114)
		if i in [0, 5]:
			_map(x + 1, y + 1, 105, 62, 0.4 + 0.1 * i, Vector2(0.2 + 0.1 * i, 0.5))
		else:
			_pic(x + 1, y + 1, 105, 62, ["", "terrain/rock", "pattern/wood_planks", "pattern/marble", "terrain/sand", "", "pattern/bricks", "terrain/cave_floor"][i])
		_bar(x + 8, y + 74, [70, 60, 80, 54, 66, 72, 58, 76][i], 0.8)
		_bar(x + 8, y + 86, 40, 0.4)
		if i == 5:
			if t > 0.9:
				_frame(x, y, 107, 114, AppTheme.ACCENT, 2)
			if f > 0.0 and f < 1.0:
				_bar(x + 8, y + 100, 90, 0.25, 5)
				_bar(x + 8, y + 100, 90 * f, 1.0, 5, AppTheme.ACCENT)
			elif f >= 1.0:
				_ico("check", x + 92, y + 100, 14, AppTheme.SUCCESS)
	var fly := _p(t, 3.2, 4.0)
	if fly > 0.0:
		_card(330, 250, 136, 40, _p(t, 3.0, 3.2), 10)
		_ico("library", 350, 270, 16, AppTheme.ACCENT)
		_bar(364, 267, 70, 0.7)
		if fly < 1.0:
			var p := Vector2(182, 200).lerp(Vector2(350, 268), fly) - Vector2(0, 60 * sin(fly * PI))
			_file(p.x - 20 * (1 - fly * 0.6), p.y - 20 * (1 - fly * 0.6), 40 * (1 - fly * 0.6), 1)
		else:
			_ring(350, 270, 12 + 14 * _p(t, 4.0, 4.6), Color(AppTheme.ACCENT, 1.0 - _p(t, 4.0, 4.6)), 2)
	_cur(_way(t, [[0.1, 420, 200], [0.9, 190, 250], [1.6, 190, 250], [3.0, 250, 280]]), _in(t, 0.9, 1.2))


func _browser(t: float) -> void:
	_box(14, 14, 220, 200, Color("#f4f4f6"), 8, Color(0, 0, 0, 0.3), 1, 8)
	for i in 3:
		_dot(28 + i * 11, 27, 3.4, [Color("#ff5f57"), Color("#febc2e"), Color("#28c840")][i])
	_box(66, 20, 156, 14, Color("#dcdce2"), 7)
	_map(24, 44, 200, 96, 0.6)
	_bar(24, 150, 120, 0.7, 6, Color("#30343c"))
	_bar(24, 164, 90, 0.4, 5, Color("#30343c"))
	_box(24, 182, 90, 20, Color("#2f7ad9"), 5)
	_ico("download", 69, 192, 12, Color.WHITE)
	var fall := _p(t, 1.2, 2.2)
	_card(256, 130, 210, 156)
	_ico("inbox", 280, 156, 18, AppTheme.ACCENT)
	_bar(298, 153, 120, 0.8)
	if fall > 0.0:
		var p := Vector2(70, 196).lerp(Vector2(290, 204), fall) - Vector2(0, 50 * sin(fall * PI))
		_box(p.x - 14, p.y - 17, 28, 34, AppTheme.SURFACE3, 4, AppTheme.ACCENT)
		_ico("package", p.x, p.y, 15, AppTheme.ACCENT)
	var a := _p(t, 2.4, 2.7)
	if a > 0.0:
		_bar(316, 196, 110, 0.8 * a)
		_bar(316, 209, 70, 0.4 * a)
		_box(274, 244, 100, 24, Color(AppTheme.ACCENT if t < 3.8 else AppTheme.SUCCESS, a), 6)
		_ico("check" if t >= 3.8 else "library", 324, 256, 14, Color(AppTheme.ON_ACCENT, a))
	_cur(_way(t, [[0.1, 180, 260], [0.9, 66, 194], [1.6, 66, 194], [3.2, 326, 258], [5.0, 326, 258]]), _in(t, 0.9, 1.2) or _in(t, 3.5, 3.8))


func _packages(t: float) -> void:
	var names := ["palette", "image", "puzzle", "file-text"]
	for i in 4:
		var a := _p(t, 0.2 + i * 0.25, 0.6 + i * 0.25)
		var x := 24.0 + i * 112
		_card(x, 40 + 14 * (1 - a), 100, 130, a, 6)
		_box(x + 8, 48 + 14 * (1 - a), 84, 60, Color([AppTheme.ACCENT, HERO2, HERO, OTHER][i], 0.25 * a), 5)
		_ico(names[i], x + 50, 78 + 14 * (1 - a), 28, Color([AppTheme.ACCENT, HERO2, HERO, OTHER][i], a))
		_bar(x + 12, 120 + 14 * (1 - a), 64, 0.8 * a)
		_bar(x + 12, 133 + 14 * (1 - a), 44, 0.4 * a)
	var on := _p(t, 2.4, 2.7)
	_card(120, 204, 240, 60, 1.0, 6)
	_ico("puzzle", 144, 234, 18, AppTheme.ACCENT)
	_bar(162, 224, 110, 0.8)
	_bar(162, 238, 80, 0.4)
	_box(306, 224, 36, 20, AppTheme.SURFACE3.lerp(AppTheme.ACCENT, on), 10, AppTheme.BORDER)
	_dot(316 + 16 * on, 234, 7, Color.WHITE)
	if t > 1.2:
		_cur(_way(t, [[1.2, 420, 280], [2.2, 326, 236]]), _in(t, 2.3, 2.6))


func _own_keys(t: float) -> void:
	var down := _in(t, 2.2, 2.7)
	_card(60, 30, 360, 60)
	_ico("eclipse", 90, 60, 18, AppTheme.ACCENT)
	_bar(112, 57, 140, 0.8, 6)
	_cap("X" if t > 2.4 else "B" if t < 1.2 else "…", 380, 60, _in(t, 1.0, 2.4), 40)
	for i in 3:
		var row: String = ["QWERTZUIOP", "ASDFGHJKL", "YXCVBNM"][i]
		for j in row.length():
			var lit := row[j] == "X" and down
			_cap(row[j], 78 + [0, 11, 28][i] + j * 36, 140 + i * 38, lit, 30)
	_cur(_way(t, [[0.1, 260, 270], [0.9, 380, 62], [1.6, 380, 62], [3.4, 440, 280]]), _in(t, 0.9, 1.2))


func _status(t: float) -> void:
	_map(12, 12, 456, 230, 0.8)
	_frame(12, 12, 456, 230)
	_box(12, 250, 456, 30, AppTheme.SURFACE, 5, AppTheme.BORDER)
	_ico("circle-check", 28, 265, 13, AppTheme.SUCCESS)
	_bar(40, 262.5, 44, 0.5)
	var news := _in(t, 1.6, 4.4)
	if news:
		_ico("undo-2", 124, 265, 13, AppTheme.ACCENT)
		_bar(136, 262.5, 120, 0.8)
		_box(264, 256, 54, 18, Color(AppTheme.ACCENT, 0.9), 4)
		_bar(274, 262.5, 34, 0.9, 5, AppTheme.ON_ACCENT)
	else:
		_bar(120, 262.5, 70, 0.8)
		_bar(196, 262.5, 90, 0.4)
	for i in 3:
		_ico(["clock", "zoom-in", "bell"][i], 380 + i * 32, 265, 12, AppTheme.MUTED)
	var x := lerpf(150, 300, _p(t, 0.5, 1.5))
	_tok(x, 130, 17, HERO)
	_cur(_way(t, [[0.1, 150, 130], [0.5, 150, 130], [1.5, 300, 130], [3.4, 290, 266], [4.6, 290, 266]]), _in(t, 0.4, 1.6) or _in(t, 4.1, 4.4))


func _sizes(t: float) -> void:
	_map(0, 0, W, H, 0.9, Vector2(0.5, 0.5), 0.6)
	var mode := 0 if t < 1.6 else 1 if t < 3.6 else 2
	for i in 3:
		_box(360 + i * 34, 18, 28, 24, Color(AppTheme.ACCENT, 0.35) if i == mode else Color(AppTheme.SURFACE2, 0.9), 5, AppTheme.ACCENT if i == mode else AppTheme.BORDER)
		_ico(["layout-grid", "grid-3x3", "list"][i], 374 + i * 34, 30, 13, AppTheme.ACCENT if i == mode else AppTheme.MUTED)
	for i in 3:
		_bar(28 + i * 76, 28, 56, 0.9 if i == 0 else 0.4, 5, Color.WHITE)
	var grounds := ["terrain/grass", "terrain/sand", "terrain/rock", "pattern/bricks", "pattern/marble", "terrain/cave_floor", "pattern/wood_planks", "pattern/stone_tiles"]
	for i in 8:
		var from := _tile_box(i, maxi(0, mode - 1))
		var to := _tile_box(i, mode)
		var f := _p(t, [0.0, 1.6, 3.6][mode], [0.01, 2.0, 4.0][mode])
		var b := Rect2(from.position.lerp(to.position, f), from.size.lerp(to.size, f))
		if b.position.y > H:
			continue
		_card(b.position.x, b.position.y, b.size.x, b.size.y, 1.0, 4)
		var flat := b.size.y < 40
		var pic := Vector2(b.size.y - 8, b.size.y - 8) if flat else Vector2(b.size.x - 8, b.size.y * 0.62)
		_pic(b.position.x + 4, b.position.y + 4, pic.x, pic.y, grounds[i])
		if flat:
			_bar(b.position.x + pic.x + 14, b.position.y + b.size.y * 0.5 - 2.5, 130 + 12 * (i % 3), 0.8)
		else:
			_bar(b.position.x + 8, b.position.y + b.size.y * 0.78, b.size.x * 0.6, 0.8)
		if i == 0 and t > 4.6:
			_ico("bookmark", b.end.x - 14, b.position.y + b.size.y * 0.5, 13, AppTheme.ACCENT)
	_cur(_way(t, [[0.1, 200, 160], [1.3, 408, 32], [1.8, 408, 32], [3.3, 442, 32], [3.8, 442, 32], [4.6, 420, 90]]), _in(t, 1.4, 1.7) or _in(t, 3.4, 3.7))


static func _tile_box(i: int, mode: int) -> Rect2:
	match mode:
		0: return Rect2(28 + i * 146, 110, 134, 160)
		1: return Rect2(28 + (i % 4) * 108, 70 + (i / 4) * 106, 98, 96)
	return Rect2(28, 66 + i * 28, 424, 25)
