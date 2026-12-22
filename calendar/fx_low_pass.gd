class_name FxLowPass
extends SubViewport
## The soft part (cloud shadows, fog) of a weather shader, drawn at half the resolution: a quarter of the noise per
## frame. It holds the strength of the clouds (R) and of the fog (G) only; the shader of the overlay reads it as
## `low_tex` and colours and blends as before, so thin rain and snow keep the full resolution.
##
##   var low := FxLowPass.new(shader); add_child(low); overlay_material.set_shader_parameter("low_tex", low.get_texture())
##   low.fit(size); low.run(true)         # follows; run(false) = draw nothing (keeps the last picture)

var material: ShaderMaterial

var _rect: ColorRect


func _init(shader: Shader) -> void:
	disable_3d = true
	transparent_bg = false
	gui_disable_input = true
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	material = ShaderMaterial.new()
	material.shader = shader
	_rect = ColorRect.new()
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.material = material
	add_child(_rect)


## s: size of the overlay in px.
func fit(s: Vector2) -> void:
	var half := Vector2i((s * 0.5).ceil()).maxi(2)
	if size != half:
		size = half
	_rect.size = Vector2(half)
	material.set_shader_parameter("px_size", s.maxf(1.0))


func run(on: bool) -> void:
	render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED


## One picture (a still overlay).
func once() -> void:
	render_target_update_mode = SubViewport.UPDATE_ONCE
