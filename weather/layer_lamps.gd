extends SubViewport
## How brightly the app lights every place of the map, without the picture: a grey sheet over the level that only this
## small view sees, under the same darkness (CanvasModulate) and lamps (Light2D, walls included). ground.gdshader tells
## with it lamp light from daylight, which cannot be read from the finished picture (dark ground under a lamp).
## Runs only while weather is drawn over a darkened map, and only in frames that are drawn anyway.

## Bit of its own: no view of the app shows it, and no parent has to carry it (the sheet is top_level).
const BIT := 1 << 12
const PX_PER_CELL := 14.0
const LONG_MIN := 256.0
const LONG_MAX := 1024.0
## The sheet is this grey, so light up to four times the full brightness is told apart. Lamps that overlap reach that;
## a cut at two would take the red of a flame first and leave a green light (ground.gdshader divides it out again).
const GREY := 0.25

var sheet := Sprite2D.new()
var on := false
var _px := Vector2.ONE


func _init() -> void:
	name = "Lamps"
	disable_3d = true
	msaa_2d = Viewport.MSAA_DISABLED
	canvas_cull_mask = BIT
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	sheet.name = "LampSheet"
	sheet.centered = false
	sheet.top_level = true
	sheet.visible = false
	sheet.visibility_layer = BIT
	sheet.self_modulate = Color(GREY, GREY, GREY)


func configure(size_px: Vector2, cells: Vector2) -> void:
	_px = size_px
	var long := maxf(cells.x, cells.y)
	size = Vector2i((cells * (clampf(long * PX_PER_CELL, LONG_MIN, LONG_MAX) / long)).ceil()).max(Vector2i(4, 4))


## layer: the node in the level's canvas whose origin is the corner of the map.
func follow(layer: Node2D, wanted: bool) -> void:
	wanted = wanted and layer.is_inside_tree()
	if wanted:
		var at := layer.global_transform
		if world_2d != layer.get_world_2d():
			world_2d = layer.get_world_2d()
		sheet.global_transform = at * Transform2D(0.0, _px / sheet.texture.get_size(), 0.0, Vector2.ZERO)
		canvas_transform = Transform2D(0.0, Vector2(size) / _px, 0.0, Vector2.ZERO) * at.affine_inverse()
	if on == wanted:
		return
	on = wanted
	sheet.visible = on
	render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
