class_name MapInnerScale
extends RefCounted
## Inner resolution of a MapView's own picture (the GM's map in the editors and in Play), in one place (performance
## package 6, Settings → "Graphics & performance" → Main view → Resolution).
##
## A MapView renders its world into its own viewport and shows that picture in the control. At 100 % the viewport has
## exactly the control's pixels, as ever. Below, the viewport gets fewer pixels and the picture is enlarged again:
##
##   render size      = control size × factor            (PlayRenderScale.size_for: whole pixels, never empty)
##   size_2d_override = control size, stretched          (the 2D world, the camera and every conversion keep working
##                                                        in the control's pixels)
##
## So nothing outside this file knows the factor: MapCamera reads the viewport's visible rect (the control's size),
## MapView.screen_to_map / map_to_screen / get_view_rect / get_px_size, picking, snapping, gizmo sizes and the tools are
## untouched and exact at every factor. Only the number of pixels the map is drawn in changes. Panels, texts and
## menus of the window are not part of the picture and stay sharp; marks that belong to the map (walls, light rings,
## selection frames, names) get coarser with it.
##
## The player display has its own way (PlayWindow: a camera factor, PlayRenderScale). It was there first and is proven
## with its tests; it is a second viewport on the same world with its own size and camera and never sees this factor.
## Exports and previews render through their own viewports too.
##
## exact: the factor is the panel's own pixels ("Automatic" on a normal screen beside a Retina screen on macOS, see
## PlayRenderScale). The picture is then enlarged pixel for pixel where every picture pixel covers whole pixels of the
## window and the control starts on such a pixel; softly otherwise.

## At or above this the view is drawn in every pixel of the control, exactly as without this class.
const FULL := 0.999


## Give the viewport the pixels of `logical` × f and show its picture in the whole control. -> the render target got
## another size (it is created anew: about one long frame, so callers change the factor rarely).
static func fit(vp: SubViewport, rect: TextureRect, logical: Vector2i, f: float, exact: bool = false) -> bool:
	var full := f >= FULL
	var s := logical if full else PlayRenderScale.size_for(Vector2(logical), clampf(f, PlayRenderScale.MIN, 1.0))
	var over := Vector2i.ZERO if full else logical
	var changed := vp.size != s
	if vp.size_2d_override != over:
		vp.size_2d_override = over
	if vp.size_2d_override_stretch != (not full):
		vp.size_2d_override_stretch = not full
	if changed:
		vp.size = s
	var stretch := TextureRect.STRETCH_KEEP if full else TextureRect.STRETCH_SCALE
	if rect.stretch_mode != stretch:
		rect.stretch_mode = stretch
	var expand := TextureRect.EXPAND_KEEP_SIZE if full else TextureRect.EXPAND_IGNORE_SIZE
	if rect.expand_mode != expand:
		rect.expand_mode = expand
	var filter := CanvasItem.TEXTURE_FILTER_NEAREST if not full and exact and aligned(rect, logical, s) else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	if rect.texture_filter != filter:
		rect.texture_filter = filter
	return changed


## Every pixel of the picture covers a whole block of window pixels, and the control starts on the edge of one.
static func aligned(rect: Control, logical: Vector2i, render: Vector2i) -> bool:
	if not PlayRenderScale.is_whole(Vector2(logical), render):
		return false
	var n := roundi(float(logical.x) / float(render.x))
	if n <= 1 or not rect.is_inside_tree():
		return true
	var at := rect.get_global_transform().origin
	return is_zero_approx(fposmod(at.x, float(n))) and is_zero_approx(fposmod(at.y, float(n)))
