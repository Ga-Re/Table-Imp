class_name CropDialog
extends HBoxContainer
## "Token from the portrait" (package A3 token art): choose the round part of a picture a token shows. The picture lies
## under a fixed circle (the rest dimmed); drag it to move, scroll / pinch or the slider to zoom; a live token preview
## with the frame ring sits next to it.
##
##   CropDialog.open(owner, asset_id, crop, done, ring = neutral) -> AcceptDialog   done.call(crop) on "Apply" (not on cancel)
##   CropDialog.new().setup(asset_id, crop, ring)   the content alone (tests): set_crop(c), result(), drag_by(px), zoom_by(f)
##   CropDialog.round_view(px) -> CropDialog.Round  a round token preview (show_art(asset_id, crop, ring))
##
## Crop {x, y, zoom}: x / y = the circle's centre in 0..1 picture coordinates, zoom >= 1 relative to a circle whose
## diameter is the shorter picture side. normalize(c) fills defaults and clamps; uv_rect(size, c) is the square (0..1
## coordinates) whose inscribed circle is shown — its centre is kept inside the picture. Pure math, also for renderers.

signal crop_changed(crop: Dictionary)

const DEFAULT_CROP := {"x": 0.5, "y": 0.4, "zoom": 1.0}
const ZOOM_MAX := 8.0
## The ring colour when none is given (a token without disposition).
const NEUTRAL_RING := Color("#f5c542")
const STAGE_PX := 300.0
## Circle diameter / stage side.
const CIRCLE := 0.78

var asset_id := ""
var crop: Dictionary = DEFAULT_CROP.duplicate()
var ring := NEUTRAL_RING
var texture: Texture2D

var _stage: Control
var _zoom: HSlider
var _preview: Round
var _dragging := false


## A round token preview: the picture's crop (or the whole picture, fitted like a token) inside the frame ring.
class Round extends Control:
	var texture: Texture2D
	var asset := ""
	var crop: Dictionary = {}       # {} = the whole picture (a token picture)
	var ring := CropDialog.NEUTRAL_RING

	func show_art(asset_id: String, p_crop: Dictionary = {}, p_ring: Color = Color(0, 0, 0, 0)) -> void:
		crop = p_crop.duplicate() if not p_crop.is_empty() else {}
		ring = p_ring if p_ring.a > 0.0 else CropDialog.NEUTRAL_RING
		if asset_id != asset:
			asset = asset_id
			texture = null
			if not asset_id.is_empty():
				var me: WeakRef = weakref(self)
				var want := asset_id
				Library.request_thumbnail(asset_id, func(t: Texture2D) -> void:
					var r := me.get_ref() as Round
					if r != null and r.asset == want:
						r.texture = t
						r.queue_redraw(), 256)
		queue_redraw()

	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.5
		if r < 2.0:
			return
		var c := size * 0.5
		var ring_w := maxf(2.0, r * 0.09)
		var inner := r - ring_w * 0.5
		if texture == null:
			draw_circle(c, inner, Color(0.5, 0.5, 0.55, 0.25))
		elif crop.is_empty():
			var ts := texture.get_size()
			var k := 2.0 * r / maxf(1.0, maxf(ts.x, ts.y))
			draw_texture_rect(texture, Rect2(c - ts * k * 0.5, ts * k), false)
		else:
			CropDialog.draw_round(self, texture, crop, c, inner)
		draw_arc(c, inner, 0.0, TAU, 64, ring, ring_w, true)

# ================================================================ crop math (static)

## {x, y, zoom} with defaults filled in and clamped (x, y 0..1; zoom 1..ZOOM_MAX).
static func normalize(c: Dictionary) -> Dictionary:
	return {
		"x": clampf(Store.f(c.get("x", DEFAULT_CROP["x"]), DEFAULT_CROP["x"]), 0.0, 1.0),
		"y": clampf(Store.f(c.get("y", DEFAULT_CROP["y"]), DEFAULT_CROP["y"]), 0.0, 1.0),
		"zoom": clampf(Store.f(c.get("zoom", DEFAULT_CROP["zoom"]), DEFAULT_CROP["zoom"]), 1.0, ZOOM_MAX),
	}


## The square (0..1 coordinates of a picture of `size` px) whose inscribed circle is the crop: side = shorter picture
## side / zoom, centre moved inside so the square never leaves the picture.
static func uv_rect(size: Vector2, c: Dictionary) -> Rect2:
	var n := normalize(c)
	var w := maxf(1.0, size.x)
	var h := maxf(1.0, size.y)
	var d := minf(w, h) / float(n["zoom"])
	var cx := clampf(float(n["x"]) * w, d * 0.5, w - d * 0.5)
	var cy := clampf(float(n["y"]) * h, d * 0.5, h - d * 0.5)
	return Rect2((cx - d * 0.5) / w, (cy - d * 0.5) / h, d / w, d / h)


## Draw the crop of `tex` as a disc of radius `radius` at `centre` on `ci` (a polygon with UVs: no shader, no clip).
static func draw_round(ci: CanvasItem, tex: Texture2D, c: Dictionary, centre: Vector2, radius: float, segments: int = 64) -> void:
	var uv := uv_rect(tex.get_size(), c)
	var pts := PackedVector2Array()
	var uvs := PackedVector2Array()
	for i in segments:
		var a := TAU * float(i) / float(segments)
		var d := Vector2(cos(a), sin(a))
		pts.append(centre + d * radius)
		uvs.append(uv.position + uv.size * (Vector2(0.5, 0.5) + d * 0.5))
	ci.draw_colored_polygon(pts, Color.WHITE, uvs, tex)


static func round_view(px: float) -> Round:
	var r := Round.new()
	r.custom_minimum_size = UI.sv(px, px)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r

# ================================================================ dialog

## Open the dialog for the picture `asset_id` (crop {} = the default). done.call(crop) on "Apply"; nothing on cancel.
static func open(owner: Node, p_asset_id: String, p_crop: Dictionary, done: Callable, p_ring: Color = Color(0, 0, 0, 0)) -> AcceptDialog:
	var content := CropDialog.new()
	content.setup(p_asset_id, p_crop, p_ring)
	return UI.dialog(owner, I18n.t("Token from the portrait"), content, func() -> void:
		if done.is_valid():
			done.call(content.result()), I18n.t("Apply"), 460.0)


func setup(p_asset_id: String, p_crop: Dictionary = {}, p_ring: Color = Color(0, 0, 0, 0)) -> CropDialog:
	asset_id = p_asset_id
	ring = p_ring if p_ring.a > 0.0 else NEUTRAL_RING
	crop = normalize(p_crop)
	add_theme_constant_override("separation", UI.s(16))
	_stage = Control.new()
	_stage.name = "Stage"
	_stage.custom_minimum_size = UI.sv(STAGE_PX, STAGE_PX)
	_stage.clip_contents = true
	_stage.mouse_filter = Control.MOUSE_FILTER_STOP
	_stage.mouse_default_cursor_shape = Control.CURSOR_MOVE
	_stage.draw.connect(_draw_stage)
	_stage.gui_input.connect(_stage_input)
	add_child(_stage)
	_preview = round_view(96)
	_preview.name = "Preview"
	_zoom = UI.slider(1.0, ZOOM_MAX, 0.01, float(crop["zoom"]), func(v: float) -> void: _patch({"zoom": v}))
	_zoom.name = "Zoom"
	_zoom.custom_minimum_size.x = UI.s(110)
	_zoom.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var zoom_row := UI.hbox([UI.icon_rect("zoom-out", 14, AppTheme.MUTED), _zoom, UI.icon_rect("zoom-in", 14, AppTheme.MUTED)], 4)
	var reset := UI.button(I18n.t("Reset"), "rotate-ccw", func() -> void: set_crop(DEFAULT_CROP), "Flat")
	reset.name = "Reset"
	var hint := UI.muted(I18n.t("Drag the picture to move it, scroll to zoom. The token shows what lies inside the circle."), true)
	hint.custom_minimum_size.x = UI.s(120)
	var side := UI.vbox([UI.label(I18n.t("Token"), "Small"), _preview, UI.label(I18n.t("Zoom"), "Small"), zoom_row, reset, hint], 8)
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(side)
	_load_texture()
	_sync()
	return self


## The chosen crop (rounded, so files stay readable).
func result() -> Dictionary:
	return {"x": snappedf(float(crop["x"]), 0.0001), "y": snappedf(float(crop["y"]), 0.0001), "zoom": snappedf(float(crop["zoom"]), 0.001)}


func set_crop(c: Dictionary) -> void:
	crop = normalize(c)
	_clamp()
	_sync()


## Move the picture under the circle by `delta` stage pixels (as a drag does).
func drag_by(delta: Vector2) -> void:
	var k := _scale()
	if k <= 0.0 or texture == null:
		return
	var ts := texture.get_size()
	_patch({"x": float(crop["x"]) - delta.x / k / maxf(1.0, ts.x), "y": float(crop["y"]) - delta.y / k / maxf(1.0, ts.y)})


func zoom_by(factor: float) -> void:
	_patch({"zoom": float(crop["zoom"]) * factor})


func _patch(patch: Dictionary) -> void:
	var c := crop.duplicate()
	c.merge(patch, true)
	crop = normalize(c)
	_clamp()
	_sync()


## The stored centre is the one shown (kept inside the picture at this zoom).
func _clamp() -> void:
	if texture == null:
		return
	var uv := uv_rect(texture.get_size(), crop)
	crop["x"] = uv.get_center().x
	crop["y"] = uv.get_center().y


func _sync() -> void:
	if _zoom != null:
		_zoom.set_value_no_signal(float(crop["zoom"]))
	if _preview != null:
		_preview.show_art(asset_id, crop, ring)
	if _stage != null:
		_stage.queue_redraw()
	crop_changed.emit(result())


func _load_texture() -> void:
	if asset_id.is_empty():
		return
	var me: WeakRef = weakref(self)
	var want := asset_id
	Library.request_texture(asset_id, func(t: Texture2D) -> void:
		var d := me.get_ref() as CropDialog
		if d == null or d.asset_id != want:
			return
		if t != null:
			d._got_texture(t)
		else:
			Library.request_thumbnail(want, func(t2: Texture2D) -> void:
				var d2 := me.get_ref() as CropDialog
				if d2 != null and d2.asset_id == want and t2 != null:
					d2._got_texture(t2), 512))


func _got_texture(t: Texture2D) -> void:
	texture = t
	_clamp()
	_sync()


## Stage pixels per picture pixel.
func _scale() -> float:
	if texture == null or _stage == null:
		return 0.0
	var side := minf(_stage.size.x, _stage.size.y)
	if side <= 0.0:
		side = UI.s(STAGE_PX)
	var uv := uv_rect(texture.get_size(), crop)
	var d := uv.size.x * texture.get_size().x
	return side * CIRCLE / maxf(1.0, d)


func _draw_stage() -> void:
	var s := _stage.size
	_stage.draw_rect(Rect2(Vector2.ZERO, s), Color(0.1, 0.1, 0.12))
	var centre := s * 0.5
	var radius := minf(s.x, s.y) * CIRCLE * 0.5
	if texture == null:
		_stage.draw_circle(centre, radius, Color(0.5, 0.5, 0.55, 0.25))
		return
	var ts := texture.get_size()
	var k := _scale()
	var uv := uv_rect(ts, crop)
	var origin := centre - uv.get_center() * ts * k
	_stage.draw_texture_rect(texture, Rect2(origin, ts * k), false, Color(1, 1, 1, 0.35))
	draw_round(_stage, texture, crop, centre, radius, 96)
	_stage.draw_arc(centre, radius, 0.0, TAU, 96, ring, maxf(2.0, radius * 0.06), true)


func _stage_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb != null:
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(pow(1.1, UI.wheel_factor(mb)))
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(pow(1.1, -UI.wheel_factor(mb)))
		_stage.accept_event()
		return
	var mm := e as InputEventMouseMotion
	if mm != null and _dragging:
		drag_by(mm.relative)
		_stage.accept_event()
		return
	var mg := e as InputEventMagnifyGesture
	if mg != null:
		zoom_by(mg.factor)
		_stage.accept_event()
		return
	var pg := e as InputEventPanGesture
	if pg != null:
		zoom_by(1.0 - clampf(pg.delta.y, -2.0, 2.0) * 0.05)
		_stage.accept_event()
