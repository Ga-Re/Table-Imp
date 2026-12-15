class_name LibPreviews
extends RefCounted
## Small preview controls used by the library detail pane: light preset (animated), map (image +
## walls / doors / lights overlay).

## English source labels; use anim_label() for display.
const ANIM_LABELS := {
	"none": "None##animation", "torch": "Torch", "flicker": "Flicker", "pulse": "Pulse",
	"candle": "Candle", "magic": "Magical", "lightning": "Lightning",
}


## Translated label of a light animation type (Model.LIGHT_ANIMS).
static func anim_label(type: String) -> String:
	return I18n.t(str(ANIM_LABELS[type])) if ANIM_LABELS.has(type) else type


## Live preview of a Model.light() dictionary on a dark grid. Animates only while visible.
class LightPreview extends Control:
	var _light: Dictionary = {}
	var _tex: GradientTexture2D
	var _t := 0.0
	var _k := 1.0
	var _flash := 0.0
	var _active := false
	var _key := "library_light_preview"

	func _init() -> void:
		custom_minimum_size = UI.sv(200, 200)
		clip_contents = true
		_tex = GradientTexture2D.new()
		_tex.fill = GradientTexture2D.FILL_RADIAL
		_tex.fill_from = Vector2(0.5, 0.5)
		_tex.fill_to = Vector2(1.0, 0.5)
		_tex.width = 256
		_tex.height = 256
		_tex.gradient = Gradient.new()
		_key += str(get_instance_id())
		visibility_changed.connect(_update_active)

	func set_light(light: Dictionary) -> void:
		_light = light
		var color := Store.color(light.get("color", "#ffb561"), Color("#ffb561"))
		var dim := maxf(0.1, Store.f(light.get("dim", 8.0), 8.0))
		var bright := clampf(Store.f(light.get("bright", 4.0), 4.0), 0.0, dim)
		var ratio := clampf(bright / dim, 0.02, 0.96)
		var g := _tex.gradient
		g.offsets = PackedFloat32Array([0.0, ratio, minf(0.985, ratio + 0.03), 1.0])
		g.colors = PackedColorArray([Color(color.lightened(0.35), 0.95), Color(color, 0.8), Color(color, 0.42), Color(color, 0.0)])
		_update_active()
		queue_redraw()

	func _anim_type() -> String:
		var a: Variant = _light.get("anim", {})
		return str((a as Dictionary).get("type", "none")) if a is Dictionary else "none"

	func _update_active() -> void:
		var on := is_inside_tree() and is_visible_in_tree() and _anim_type() != "none"
		if on == _active:
			return
		_active = on
		set_process(on)
		App.set_continuous(_key, on)
		if not on:
			_k = 1.0
			queue_redraw()

	func _enter_tree() -> void:
		set_process(false)
		_update_active.call_deferred()

	func _exit_tree() -> void:
		if _active:
			_active = false
			App.set_continuous(_key, false)

	func _process(delta: float) -> void:
		var a: Dictionary = _light.get("anim", {})
		var speed := Store.f(a.get("speed", 1.0), 1.0)
		var amount := clampf(Store.f(a.get("intensity", 0.5), 0.5), 0.0, 1.0)
		_t += delta * speed
		var n := 0.0
		match _anim_type():
			"torch":
				n = 0.55 * sin(_t * 9.1) + 0.3 * sin(_t * 23.7 + 1.3) + 0.15 * sin(_t * 41.3 + 4.0)
			"flicker":
				n = 0.6 * sin(_t * 17.0) + 0.4 * sin(_t * 53.0 + 2.0)
			"candle":
				n = 0.7 * sin(_t * 5.3) + 0.3 * sin(_t * 13.1 + 0.7)
			"pulse":
				n = sin(_t * 2.4)
			"magic":
				n = 0.6 * sin(_t * 1.7) + 0.4 * sin(_t * 4.3 + 1.0)
			"lightning":
				_flash = maxf(0.0, _flash - delta * 5.0)
				if randf() < delta * 0.9 * speed:
					_flash = 1.0
				n = _flash * 2.0 - 1.0
		_k = 1.0 + n * amount * 0.35
		queue_redraw()

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color("#0c0d10"))
		var dim := maxf(0.5, Store.f(_light.get("dim", 8.0), 8.0))
		var c := size * 0.5
		var cell := minf(size.x, size.y) * 0.46 / dim
		# grid
		if cell >= 4.0:
			var grid_col := Color(1, 1, 1, 0.07)
			var nx := int(ceil(c.x / cell))
			for i in range(-nx, nx + 1):
				draw_line(Vector2(c.x + i * cell, 0), Vector2(c.x + i * cell, size.y), grid_col, 1.0)
			var ny := int(ceil(c.y / cell))
			for i in range(-ny, ny + 1):
				draw_line(Vector2(0, c.y + i * cell), Vector2(size.x, c.y + i * cell), grid_col, 1.0)
		var r := dim * cell * (0.94 + 0.06 * _k)
		var intensity := clampf(Store.f(_light.get("intensity", 1.0), 1.0), 0.0, 4.0)
		var alpha := clampf(intensity * _k, 0.0, 1.6)
		draw_texture_rect(_tex, Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0), false, Color(1, 1, 1, minf(alpha, 1.0)))
		if alpha > 1.0:
			draw_texture_rect(_tex, Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0), false, Color(1, 1, 1, alpha - 1.0))
		# cone: mask everything outside the opening angle
		var angle := Store.f(_light.get("angle", 360.0), 360.0)
		if angle < 359.0:
			var rot := deg_to_rad(Store.f(_light.get("rotation", 0.0)))
			var half := deg_to_rad(clampf(angle, 1.0, 359.0)) * 0.5
			var pts := PackedVector2Array([c])
			var steps := 40
			var big := size.length()
			for i in steps + 1:
				var a := rot + half + (TAU - 2.0 * half) * float(i) / steps
				pts.append(c + Vector2.from_angle(a) * big)
			draw_colored_polygon(pts, Color("#0c0d10"))
		# radii
		var bright := clampf(Store.f(_light.get("bright", 4.0), 4.0), 0.0, dim)
		draw_arc(c, dim * cell, 0, TAU, 64, Color(1, 1, 1, 0.16), 1.0, true)
		if bright > 0.0:
			draw_arc(c, bright * cell, 0, TAU, 64, Color(1, 1, 1, 0.3), 1.0, true)
		draw_circle(c, maxf(2.0, UI.s(3)), Color.WHITE)


## Map thumbnail with walls, doors and lights drawn on top.
class MapPreview extends Control:
	var texture: Texture2D
	var map_size := Vector2(1000, 1000)
	var walls: Array = []              # [[PackedVector2Array, Color, closed]]
	var lights: Array = []             # [[Vector2, Color]]
	var grid_px := 0.0

	func _init() -> void:
		custom_minimum_size = UI.sv(200, 220)
		clip_contents = true

	func set_doc(doc: Dictionary) -> void:
		map_size = Store.v2(doc.get("size", [1000, 1000]), Vector2(1000, 1000))
		map_size = Vector2(maxf(1.0, map_size.x), maxf(1.0, map_size.y))
		var grid: Variant = doc.get("grid", {})
		grid_px = Store.f((grid as Dictionary).get("px", 0.0)) if grid is Dictionary else 0.0
		walls.clear()
		lights.clear()
		var ws: Variant = doc.get("walls", [])
		if ws is Array:
			for w in ws:
				if not (w is Dictionary):
					continue
				var pts := Store.points(w.get("points", []))
				if pts.size() < 2:
					continue
				var col := Color("#e8d9a8")
				if Store.i(w.get("door", 0)) != 0:
					col = Color("#ff9d4a") if Store.i(w.get("door_state", 0)) != Model.DOOR_OPEN else Color("#7fd68a")
				elif Model.WALL_PRESETS.has(str(w.get("preset", ""))):
					col = Color(str(Model.WALL_PRESETS[str(w["preset"])]["color"]))
				walls.append([pts, col, w.get("closed", false) == true])
		var ls: Variant = doc.get("lights", [])
		if ls is Array:
			for l in ls:
				if l is Dictionary:
					lights.append([Store.v2(l.get("pos", [0, 0])), Store.color(l.get("color", "#ffb561"))])
		queue_redraw()

	func set_texture(tex: Texture2D) -> void:
		texture = tex
		queue_redraw()

	func _draw() -> void:
		var k := minf(size.x / map_size.x, size.y / map_size.y)
		var draw_size := map_size * k
		var origin := (size - draw_size) * 0.5
		draw_rect(Rect2(origin, draw_size), Color("#101114"))
		if texture != null:
			draw_texture_rect(texture, Rect2(origin, draw_size), false)
		elif grid_px * k >= 5.0:
			var gc := Color(1, 1, 1, 0.08)
			var x := 0.0
			while x <= map_size.x:
				draw_line(origin + Vector2(x * k, 0), origin + Vector2(x * k, draw_size.y), gc, 1.0)
				x += grid_px
			var y := 0.0
			while y <= map_size.y:
				draw_line(origin + Vector2(0, y * k), origin + Vector2(draw_size.x, y * k), gc, 1.0)
				y += grid_px
		var lw := maxf(1.0, UI.s(1.5))
		for w: Array in walls:
			var pts: PackedVector2Array = w[0]
			var scaled := PackedVector2Array()
			for p in pts:
				scaled.append(origin + p * k)
			if w[2]:
				scaled.append(scaled[0])
			draw_polyline(scaled, w[1], lw, true)
		for l: Array in lights:
			var p: Vector2 = origin + (l[0] as Vector2) * k
			draw_circle(p, UI.s(4), Color(l[1], 0.35))
			draw_circle(p, UI.s(2), l[1])
		draw_rect(Rect2(origin, draw_size), Color(1, 1, 1, 0.12), false, 1.0)
