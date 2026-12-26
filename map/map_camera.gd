class_name MapCamera
extends Camera2D
## Camera of a map viewport (GM view inside MapView, or a player Window attached with
## MapView.attach_player_viewport()). Always centered, uniform zoom, no rotation.
##
##   cam.set_view(center_map_px, zoom)     # zoom = screen px per map px
##   cam.fit_rect(Rect2(Vector2.ZERO, map_size))
##   cam.get_view_rect()                   # visible map-space rect
## `moved` fires on every change — MapView uses it to cull lights for all attached views.

signal moved

var _center := Vector2.ZERO
var _zoom := 1.0


func _init() -> void:
	anchor_mode = Camera2D.ANCHOR_MODE_DRAG_CENTER
	position_smoothing_enabled = false
	ignore_rotation = true


# Camera2D (process callback IDLE) runs _update_scroll() every frame through internal processing,
# which re-sets the viewport canvas transform and thereby requests a redraw on every iteration:
# low-processor mode was defeated for the whole session once a map view existed (review-perf P1).
# Without smoothing nothing needs per-frame updates: the scroll is updated on transform changes,
# zoom changes and explicitly by set_view() / refresh(). Camera2D re-enables internal processing
# when it enters the tree, so switch it off after the native ENTER_TREE / READY handlers ran
# (script notifications run after the native ones).
func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE or what == NOTIFICATION_READY or what == NOTIFICATION_POST_ENTER_TREE:
		set_process_internal(false)
		set_physics_process_internal(false)
	elif what == NOTIFICATION_INTERNAL_PROCESS and not position_smoothing_enabled:
		# re-enabled by the engine (e.g. on re-entering the tree): one update, then idle again
		set_process_internal(false)


## Re-apply the scroll (after the viewport was resized or the camera was made current).
func refresh() -> void:
	if is_inside_tree():
		set_process_internal(false)
		set_physics_process_internal(false)
		force_update_scroll()


func set_view(center: Vector2, p_zoom: float) -> void:
	# The player camera is expressed in render pixels, including at the lowest motion scale.
	p_zoom = clampf(p_zoom, 0.005 * PlayRenderScale.MIN, 64.0)
	if center.is_equal_approx(_center) and is_equal_approx(p_zoom, _zoom):
		return
	_center = center
	_zoom = p_zoom
	position = center
	zoom = Vector2(p_zoom, p_zoom)
	if is_inside_tree():
		force_update_scroll()
	moved.emit()


func get_center() -> Vector2:
	return _center


func get_zoom_factor() -> float:
	return _zoom


func viewport_size() -> Vector2:
	var vp := get_viewport()
	return vp.get_visible_rect().size if vp != null else Vector2(1, 1)


## Visible part of the map in map px.
func get_view_rect() -> Rect2:
	var s := viewport_size() / _zoom
	return Rect2(_center - s * 0.5, s)


func screen_to_map(p: Vector2) -> Vector2:
	return (p - viewport_size() * 0.5) / _zoom + _center


func map_to_screen(p: Vector2) -> Vector2:
	return (p - _center) * _zoom + viewport_size() * 0.5


## Zoom factor that makes `rect` fit with `margin` screen px around it.
func zoom_for_rect(rect: Rect2, margin: float = 0.0) -> float:
	var s := viewport_size() - Vector2(margin, margin) * 2.0
	if rect.size.x <= 0.0 or rect.size.y <= 0.0 or s.x <= 1.0 or s.y <= 1.0:
		return _zoom
	return minf(s.x / rect.size.x, s.y / rect.size.y)


func fit_rect(rect: Rect2, margin: float = 0.0) -> void:
	set_view(rect.get_center(), zoom_for_rect(rect, margin))
