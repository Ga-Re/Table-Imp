class_name SettingsArt
extends RefCounted
## The pictures of the settings window: a small sample map (put together once from the textures in assets/ and a drawing)
## and what the choices show on it, small drawings of the start screen, and the picture at the head of a page.

const MAP_W := 640
const MAP_H := 360

static var _map: Texture2D
static var _coarse: Dictionary = {}      # step -> Texture2D
static var _surfaces: Dictionary = {}    # texture name -> Texture2D
static var _fade: Shader


## The sample map: a meadow with trees, a road, a brook and a small house.
static func map() -> Texture2D:
	if _map == null:
		_map = ImageTexture.create_from_image(_draw_map())
	return _map


## The sample map with fewer pixels (1 = as it is).
static func coarse_map(step: float) -> Texture2D:
	if not _coarse.has(step):
		var img := map().get_image()
		img.resize(roundi(MAP_W / step), roundi(MAP_H / step), Image.INTERPOLATE_BILINEAR)
		img.resize(MAP_W, MAP_H, Image.INTERPOLATE_NEAREST if step > 1.5 else Image.INTERPOLATE_BILINEAR)
		_coarse[step] = ImageTexture.create_from_image(img)
	return _coarse[step]


## A texture of the app ("terrain/grass"), small.
static func surface(name: String) -> Texture2D:
	if not _surfaces.has(name):
		var img := _tile(name, 256)
		_surfaces[name] = ImageTexture.create_from_image(img)
	return _surfaces[name]


static func _tile(name: String, side: int) -> Image:
	var img := AppAssets.image(AppAssets.find(AppAssets.at("textures/" + name).get_base_dir(), name.get_file(), AppAssets.IMAGES), side)
	if img == null:
		img = Image.create(side, side, false, Image.FORMAT_RGBA8)
		img.fill(Color("#6d6a5f"))
	img.convert(Image.FORMAT_RGBA8)
	return img


static func _fill(img: Image, name: String, area: Rect2i, side: int) -> void:
	var t := _tile(name, side)
	for y in range(area.position.y, area.end.y, t.get_height()):
		for x in range(area.position.x, area.end.x, t.get_width()):
			img.blend_rect(t, Rect2i(Vector2i.ZERO, Vector2i(area.end.x - x, area.end.y - y).min(t.get_size())), Vector2i(x, y))


static func _draw_map() -> Image:
	var img := Image.create(MAP_W, MAP_H, false, Image.FORMAT_RGBA8)
	_fill(img, "terrain/grass", Rect2i(0, 0, MAP_W, MAP_H), 160)
	_fill(img, "path/dirt_road", Rect2i(0, 196, MAP_W, 58), 232)
	# the brook lies over the road, then the bridge, the house and the trees
	var brook := "<path d=\"M196 -10 C 150 70, 236 120, 200 190 S 150 300, 196 372\" fill=\"none\" stroke=\"%s\" stroke-width=\"%d\"/>"
	var svg := brook % ["#5b4a30", 54] + brook % ["#2f7f93", 44] + brook % ["#56abb8", 26] + brook % ["#8fd3d6", 5]
	_over(img, svg)
	_fill(img, "pattern/wood_planks", Rect2i(162, 202, 76, 46), 92)
	_over(img, "<path d=\"M160 201h80M160 249h80\" stroke=\"#3b2a1a\" stroke-width=\"6\" stroke-linecap=\"round\"/>")
	var house := Rect2i(366, 40, 190, 130)
	_fill(img, "pattern/stone_tiles", house, 96)
	svg = "<path d=\"M444 170H366V40H556V170H480\" fill=\"none\" stroke=\"#14110d\" stroke-opacity=\"0.45\" stroke-width=\"17\"/>" \
		+ "<path d=\"M444 170H366V40H556V170H480\" fill=\"none\" stroke=\"#6f675b\" stroke-width=\"12\"/>" \
		+ "<path d=\"M440 166H370V44H552V166H484\" fill=\"none\" stroke=\"#9a9183\" stroke-width=\"3\"/>" \
		+ "<rect x=\"392\" y=\"64\" width=\"58\" height=\"30\" rx=\"4\" fill=\"#6d4527\" stroke=\"#3f2614\" stroke-width=\"3\"/>" \
		+ "<circle cx=\"522\" cy=\"72\" r=\"13\" fill=\"#3a2b22\"/><circle cx=\"522\" cy=\"72\" r=\"8\" fill=\"#ffb347\"/><circle cx=\"522\" cy=\"72\" r=\"4\" fill=\"#fff1b8\"/>"
	for t: Array in [[52, 60, 44], [108, 108, 34], [290, 58, 40], [330, 130, 26], [606, 70, 34], [600, 300, 46], [522, 316, 36], [300, 316, 40], [70, 316, 48], [440, 332, 24], [20, 150, 26]]:
		svg += _tree(t[0], t[1], t[2])
	_over(img, svg)
	return img


static func _tree(x: float, y: float, r: float) -> String:
	var out := "<circle cx=\"%s\" cy=\"%s\" r=\"%s\" fill=\"#0d140a\" fill-opacity=\"0.35\"/>" % [x + r * 0.16, y + r * 0.2, r]
	for i in 7:
		var a := TAU * i / 7.0 + x
		out += "<circle cx=\"%s\" cy=\"%s\" r=\"%s\" fill=\"#2f5527\"/>" % [x + cos(a) * r * 0.52, y + sin(a) * r * 0.52, r * 0.5]
	for i in 6:
		var a := TAU * i / 6.0 + y
		out += "<circle cx=\"%s\" cy=\"%s\" r=\"%s\" fill=\"#457535\"/>" % [x - r * 0.08 + cos(a) * r * 0.36, y - r * 0.1 + sin(a) * r * 0.36, r * 0.36]
	return out + "<circle cx=\"%s\" cy=\"%s\" r=\"%s\" fill=\"#679a4a\"/>" % [x - r * 0.2, y - r * 0.24, r * 0.34]


static func _over(img: Image, svg: String) -> void:
	var top := UI.svg_image(svg, MAP_W, MAP_H, MAP_W, MAP_H, 1.0)
	if top != null:
		top.convert(Image.FORMAT_RGBA8)
		img.blend_rect(top, Rect2i(0, 0, MAP_W, MAP_H), Vector2i.ZERO)

# ================================================================ drawing helpers

## The map cut to fill r; part: which share of the map is seen (1 = as much as fits), at: its centre (0 … 1).
static func draw_map(c: Control, r: Rect2, part: float = 1.0, at: Vector2 = Vector2(0.5, 0.5), tex: Texture2D = null) -> void:
	var t := tex if tex != null else map()
	var full := Vector2(MAP_W, MAP_H)
	var k := maxf(r.size.x / full.x, r.size.y / full.y) / part
	var src := r.size / k
	var pos := (full * at - src * 0.5).clamp(Vector2.ZERO, full - src)
	c.draw_texture_rect_region(t, r, Rect2(pos, src))


static func _grid(c: Control, r: Rect2, cell: float, color: Color) -> void:
	var x := r.position.x + cell * 0.5
	while x < r.end.x:
		c.draw_line(Vector2(x, r.position.y), Vector2(x, r.end.y), color, UI.s(1))
		x += cell
	var y := r.position.y + cell * 0.5
	while y < r.end.y:
		c.draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), color, UI.s(1))
		y += cell


static func _icon(c: Control, name: String, side: float, at: Vector2, color: Color) -> void:
	var t := UI.icon(name, side)
	var p := at - t.get_size() * 0.5
	c.draw_texture(t, p + Vector2(UI.s(1), UI.s(2)), Color(0, 0, 0, color.a * 0.5))
	c.draw_texture(t, p, color)


static func _whole(c: Control) -> Rect2:
	return Rect2(Vector2.ZERO, c.size)


## A figure on the map: a round token.
static func _token(c: Control, at: Vector2, r: float, color: Color) -> void:
	c.draw_circle(at + Vector2(r * 0.1, r * 0.18), r * 1.05, Color(0, 0, 0, 0.4), true, -1.0, true)
	c.draw_circle(at, r, color, true, -1.0, true)
	c.draw_circle(at, r * 0.82, color.darkened(0.45), true, -1.0, true)
	c.draw_circle(at - Vector2(0, r * 0.16), r * 0.3, color.lightened(0.35), true, -1.0, true)
	c.draw_circle(at + Vector2(0, r * 0.42), r * 0.4, color.lightened(0.15), true, -1.0, true)

# ================================================================ choices

## What the players see: "physical" | "fit" | "follow" | "free".
static func tv_view(kind: String) -> Callable:
	return func(c: Control, _lit: bool) -> void:
		var r := _whole(c)
		match kind:
			"physical":
				draw_map(c, r, 0.45, Vector2(0.72, 0.35))
				_grid(c, r, r.size.y / 3.0, Color(1, 1, 1, 0.55))
			"fit":
				c.draw_rect(r, Color("#0c0d10"))
				var h := r.size.y * 0.84
				var w := minf(h * MAP_W / MAP_H, r.size.x * 0.9)
				h = w * MAP_H / MAP_W
				var m := Rect2((r.size - Vector2(w, h)) * 0.5, Vector2(w, h))
				draw_map(c, m)
				c.draw_rect(m, Color(1, 1, 1, 0.6), false, UI.s(1))
			"follow":
				draw_map(c, r)
				c.draw_rect(r, Color(0, 0, 0, 0.45))
				var f := Rect2(r.size * Vector2(0.42, 0.14), r.size * 0.5)
				draw_map(c, f, 0.5, Vector2(0.67, 0.39))
				for e: Array in [[f.position, Vector2(f.end.x, f.position.y)], [Vector2(f.end.x, f.position.y), f.end], [f.end, Vector2(f.position.x, f.end.y)], [Vector2(f.position.x, f.end.y), f.position]]:
					c.draw_dashed_line(e[0], e[1], Color.WHITE, UI.s(2), UI.s(6))
			_:
				draw_map(c, r, 0.7, Vector2(0.3, 0.6))
				_icon(c, "move", 34, r.get_center(), Color.WHITE)


## One of the connected screens: with the app's window on it, or the TV with the map.
static func screen(shape: Vector2, main: bool) -> Callable:
	return func(c: Control, lit: bool) -> void:
		c.draw_rect(_whole(c), AppTheme.SURFACE3)
		var h := c.size.y * 0.62
		var w := minf(h * shape.x / maxf(shape.y, 1.0), c.size.x * 0.8)
		var r := Rect2(Vector2((c.size.x - w) * 0.5, c.size.y * 0.14), Vector2(w, h))
		var foot := r.end.y + UI.s(9)
		c.draw_line(Vector2(c.size.x * 0.5, r.end.y), Vector2(c.size.x * 0.5, foot), Color("#0b0c0f"), UI.s(6))
		c.draw_line(Vector2(c.size.x * 0.5 - w * 0.2, foot), Vector2(c.size.x * 0.5 + w * 0.2, foot), Color("#0b0c0f"), UI.s(3))
		c.draw_rect(r.grow(UI.s(3)), Color("#0b0c0f"))
		if lit:
			draw_map(c, r)
		else:
			c.draw_rect(r, AppTheme.BG)
			if main:
				_app_window(c, r)
			else:
				_icon(c, "monitor", 24, r.get_center(), AppTheme.MUTED)


## The app as a small sign: a sidebar and some lines.
static func _app_window(c: Control, r: Rect2) -> void:
	var u := r.size / Vector2(100, 60)
	c.draw_rect(Rect2(r.position, Vector2(24, 60) * u), AppTheme.SURFACE2)
	for i in 5:
		c.draw_rect(Rect2(r.position + Vector2(5, 8 + i * 9) * u, Vector2(14, 3) * u), AppTheme.ACCENT if i == 1 else Color(AppTheme.TEXT, 0.3))
	for i in 2:
		c.draw_rect(Rect2(r.position + Vector2(32 + i * 32, 10) * u, Vector2(27, 26) * u), Color(AppTheme.TEXT, 0.16))
	c.draw_rect(Rect2(r.position + Vector2(32, 43) * u, Vector2(46, 3) * u), Color(AppTheme.TEXT, 0.3))


## Lightning over the map.
static func flash(soft: bool) -> Callable:
	return func(c: Control, _lit: bool) -> void:
		var r := _whole(c)
		draw_map(c, r, 0.8, Vector2(0.4, 0.5))
		c.draw_rect(r, Color(0.05, 0.07, 0.16, 0.72 if soft else 0.35))
		if not soft:
			c.draw_rect(r, Color(0.86, 0.91, 1.0, 0.5))
		_rain(c, r, Color(0.8, 0.88, 1.0, 0.35))
		var u := r.size / Vector2(100, 60)
		var bolt := PackedVector2Array([Vector2(56, 2), Vector2(46, 26), Vector2(54, 26), Vector2(44, 52)])
		for i in bolt.size():
			bolt[i] *= u
		if not soft:
			c.draw_polyline(bolt, Color(1, 1, 1, 0.45), UI.s(11), true)
		c.draw_polyline(bolt, Color(0.8, 0.87, 1.0, 0.8) if soft else Color.WHITE, UI.s(2.5 if soft else 4.5), true)


static func _rain(c: Control, r: Rect2, color: Color) -> void:
	var step := float(UI.s(17))
	var n := 0
	var x := -r.size.y * 0.3
	while x < r.size.x:
		var y := fmod(n * 37.0, 41.0) / 41.0 * step - step
		while y < r.size.y:
			c.draw_line(Vector2(x, y), Vector2(x - UI.s(3), y + UI.s(11)), color, UI.s(1), true)
			y += step * 1.4
		x += step * 0.6
		n += 1


## How finely a profile draws: the map with its pixels, and small signs for the rest.
static func profile(id: String) -> Callable:
	return func(c: Control, _lit: bool) -> void:
		var step: float = {"max": 1.0, "auto": 1.5, "balanced": 4.0, "performance": 9.0}.get(id, 1.5)
		var r := _whole(c)
		draw_map(c, r, 0.55, Vector2(0.72, 0.36), coarse_map(step) if step > 1.0 else null)
		if id == "auto":
			_icon(c, "wand-sparkles", 26, r.get_center(), Color.WHITE)
		elif id == "custom":
			c.draw_rect(r, Color(0, 0, 0, 0.35))
			_icon(c, "sliders-horizontal", 26, r.get_center(), Color.WHITE)


## Text with marked words, or without.
static func terms(on: bool) -> Callable:
	return func(c: Control, _lit: bool) -> void:
		c.draw_rect(_whole(c), AppTheme.BG)
		var u := c.size / Vector2(100, 60)
		for line: Array in [[12, [[8, 24], [35, 20], [58, 30]]], [22, [[8, 34], [45, 40]]], [32, [[8, 16], [27, 28], [58, 26]]]]:
			for i in (line[1] as Array).size():
				var w: Array = line[1][i]
				var marked := on and (i == 1)
				c.draw_rect(Rect2(Vector2(w[0], line[0]) * u, Vector2(w[1], 4) * u), AppTheme.ACCENT if marked else Color(AppTheme.TEXT, 0.35))
				if marked:
					c.draw_rect(Rect2(Vector2(w[0], line[0] + 5.5) * u, Vector2(w[1], 1) * u), AppTheme.ACCENT)
		if on:
			var card := Rect2(Vector2(38, 38) * u, Vector2(48, 18) * u)
			c.draw_rect(card, AppTheme.SURFACE3)
			c.draw_rect(card, Color(AppTheme.ACCENT, 0.8), false, UI.s(1))
			c.draw_rect(Rect2(Vector2(42, 42) * u, Vector2(20, 3) * u), Color(AppTheme.TEXT, 0.8))
			c.draw_rect(Rect2(Vector2(42, 48) * u, Vector2(38, 2.5) * u), Color(AppTheme.TEXT, 0.3))


## The start screen with its tiles in this place: "half" | "strip" | "side".
static func start_place(place: String) -> Callable:
	return func(c: Control, lit: bool) -> void:
		draw_start(c, _whole(c), place, lit)


static func draw_start(c: Control, r: Rect2, place: String, lit: bool) -> void:
	var u := r.size / Vector2(100, 57)
	draw_map(c, r)
	c.draw_rect(r, Color(AppTheme.ground(0.4), 0.72))
	var put := func(x: float, y: float, w: float, h: float, col: Color) -> void: c.draw_rect(Rect2(r.position + Vector2(x, y) * u, Vector2(w, h) * u), col)
	var soft := Color(AppTheme.TEXT, 0.35)
	var tile := AppTheme.ACCENT if lit else Color(AppTheme.TEXT, 0.6)
	var big := place != "half"
	put.call(5, 8, 34 if big else 26, 6 if big else 4, Color(AppTheme.TEXT, 0.85))
	put.call(5, 17 if big else 14, 40, 2, soft)
	if big:
		put.call(5, 21, 36, 2, soft)
	put.call(5, 26 if big else 18, 14, 5, Color(AppTheme.ACCENT, 0.8))
	match place:
		"half":
			for y in 2:
				for x in 5:
					put.call(5 + x * 18.4, 28 + y * 13, 16.4, 11, tile)
		"strip":
			for x in 5:
				put.call(5 + x * 18.4, 39, 16.4, 13, tile)
		_:
			for i in 7:
				put.call(58, 8 + i * 6.2, 37, 4.6, tile)

# ================================================================ the head of a page

## A drawing for the head of a page that fades into the ground (see Banner). about: icon and texture of a page without a
## picture of its own.
## A few rows of keys, those with an action in Play lit up.
static func draw_keys(c: Control, r: Rect2) -> void:
	var used := {}
	for a: Dictionary in KeyMap.actions("play"):
		var key := KeyMap.assigned(a["id"])
		if key & (KeyMap.CMD | KeyMap.SHIFT | KeyMap.ALT) == 0:
			used[KeyMap.label(key)] = true
	var side := minf(r.size.y * 0.235, r.size.x * 0.066)
	var gap := side * 0.12
	var font := c.get_theme_default_font()
	for i in 3:
		var row: String = ["QWERTZUIOP", "ASDFGHJKL", "YXCVBNM"][i]
		var x: float = r.position.x + r.size.x * 0.97 - (side + gap) * 10.0 + side * [0.0, 0.3, 0.8][i]
		var y := r.position.y + r.size.y * 0.09 + i * (side + gap)
		for letter in row:
			var box := Rect2(x, y, side, side)
			var lit := used.has(letter)
			c.draw_style_box(SettingsKit.box(Color(AppTheme.ACCENT, 0.92) if lit else Color(AppTheme.SURFACE2, 0.86), 7, Color(1, 1, 1, 0.16), 1), box)
			var px := roundi(side * 0.36)
			c.draw_string(font, Vector2(x, y + side * 0.63), letter, HORIZONTAL_ALIGNMENT_CENTER, side, px, AppTheme.ON_ACCENT if lit else AppTheme.MUTED)
			x += side + gap


static func head(key: String, icon_name: String) -> Callable:
	return func(c: Control, r: Rect2) -> void:
		match key:
			"start":
				draw_start(c, r, StartViews.place(), true)
			"tv":
				draw_map(c, r, 0.62, Vector2(0.62, 0.42))
				_grid(c, r, UI.s(44), Color(1, 1, 1, 0.3))
			"play":
				draw_map(c, r, 0.6, Vector2(0.62, 0.44))
				for t: Array in [[0.55, 0.42, "#4a90d9"], [0.67, 0.6, "#46a758"], [0.82, 0.36, "#d9534f"]]:
					_token(c, r.position + r.size * Vector2(t[0], t[1]), UI.s(20), Color(str(t[2])))
			"weather":
				draw_map(c, r, 0.7, Vector2(0.4, 0.5))
				c.draw_rect(r, Color(0.06, 0.09, 0.2, 0.5))
				_rain(c, r, Color(0.8, 0.88, 1.0, 0.45))
			"devices":
				draw_map(c, r, 0.8, Vector2(0.5, 0.5))
				c.draw_rect(r, Color(0, 0, 0, 0.4))
				for i in 3:
					var p := Rect2(r.position + Vector2(r.size.x * (0.46 + i * 0.16), r.size.y * (0.2 - 0.05 * (i % 2))), UI.sv(62, 112))
					c.draw_style_box(SettingsKit.box(Color("#0b0c0f"), 9, Color(1, 1, 1, 0.25), 1), p)
					draw_map(c, p.grow(-UI.s(5)), 0.5, Vector2(0.3 + i * 0.25, 0.4))
			"art":
				var tex := Library.get_texture(ThemePictures.of(""))
				if tex != null:
					var k := maxf(r.size.x / tex.get_width(), r.size.y / tex.get_height())
					c.draw_texture_rect_region(tex, r, Rect2((tex.get_size() - r.size / k) * Vector2(1.0, 0.5), r.size / k))
			"keys":
				c.draw_texture_rect(surface("pattern/wood_planks"), r, true)
				c.draw_rect(r, Color(AppTheme.BG, 0.45))
				draw_keys(c, r)
			"graphics":
				var w := r.size.x / 4.0
				for i in 4:
					var step: float = [1.0, 1.0, 4.0, 9.0][i]
					var cut := Rect2(r.position + Vector2(w * i, 0), Vector2(w, r.size.y))
					var k := r.size.x / (MAP_W * 0.62)
					c.draw_texture_rect_region(map() if step <= 1.0 else coarse_map(step), cut,
						Rect2(Vector2(200 + w * i / k, 40), cut.size / k))
			_:
				var ground: String = {"general": "pattern/stone_tiles", "rules": "pattern/wood_planks", "sheets": "terrain/sand", "notes": "pattern/marble",
					"extensions": "terrain/rock", "storage": "pattern/bricks", "about": "terrain/cave_floor", "developer": "pattern/cobblestone"}.get(key, "terrain/stone")
				c.draw_texture_rect(surface(ground), r, true)
				c.draw_rect(r, Color(AppTheme.BG, 0.45))
				if key == "about":
					var logo := AppIcon.texture(110)
					c.draw_texture(logo, (r.position + r.size * Vector2(0.74, 0.46) - logo.get_size() * 0.5).round())
				else:
					_icon(c, icon_name, 84, r.position + r.size * Vector2(0.74, 0.46), Color(1, 1, 1, 0.92))


## The picture at the right of a page head: it fades out to the left and to the bottom.
class Banner:
	extends Control
	var texture: Texture2D:                # a finished picture (the preview of a design) in place of the drawing
		set(v):
			texture = v
			queue_redraw()
	var painter: Callable

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip_contents = true
		if SettingsArt._fade == null:
			SettingsArt._fade = Shader.new()
			SettingsArt._fade.code = "shader_type canvas_item;
uniform vec2 extent = vec2(1.0);
varying vec2 at;
void vertex() { at = VERTEX / extent; }
void fragment() { COLOR.a *= smoothstep(0.0, 0.42, at.x) * (1.0 - smoothstep(0.45, 1.0, at.y)); }"
		var m := ShaderMaterial.new()
		m.shader = SettingsArt._fade
		material = m
		resized.connect(func() -> void: m.set_shader_parameter("extent", size.max(Vector2.ONE)))

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		if texture != null:
			var k := maxf(r.size.x / texture.get_width(), r.size.y / texture.get_height())
			var src := r.size / k
			draw_texture_rect_region(texture, r, Rect2(Vector2((texture.get_width() - src.x) * 0.5, 0), src))
		elif painter.is_valid():
			painter.call(self, r)
