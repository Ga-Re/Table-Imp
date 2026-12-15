class_name MapTrace
extends MapDecor
## Trace image (Model.trace_image()): a semi-transparent reference picture to draw over. Lives on
## the GM visibility layer only (never in the player view, never in exports), unshaded.

signal loaded

var _sprite: Sprite2D
var _asset := "?"


func _init() -> void:
	kind = "trace"
	material = MapView.unshaded_material()
	visibility_layer = MapView.LAYER_GM
	_sprite = Sprite2D.new()
	_sprite.centered = false
	_sprite.use_parent_material = true
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	add_child(_sprite)


func _apply() -> void:
	position = Store.v2(data.get("pos", [0, 0]))
	rotation = deg_to_rad(Store.f(data.get("rotation", 0.0)))
	visible = bool(data.get("visible", true))
	modulate = Color(1, 1, 1, clampf(Store.f(data.get("opacity", 0.5), 0.5), 0.0, 1.0))
	var id := str(data.get("asset_id", ""))
	if id != _asset:
		_asset = id
		_sprite.texture = null
		if not id.is_empty():
			MapAssets.request_texture(id, self, &"_on_texture", true)
	_fit()


func _on_texture(tex: Texture2D, id: String) -> void:
	if id != _asset:
		return
	_sprite.texture = tex
	_fit()
	queue_redraw()
	loaded.emit()


func _fit() -> void:
	var sc := maxf(0.001, Store.f(data.get("scale", 1.0), 1.0))
	var k := MapAssets.texture_scale(_asset) if _sprite.texture != null else 1.0
	_sprite.scale = Vector2(sc * k, sc * k)
	_refresh_geometry()
	queue_redraw()


func is_loaded() -> bool:
	return _sprite.texture != null


func _draw() -> void:
	if _sprite.texture != null:
		return
	# placeholder frame while loading / when the image is missing
	var size := MapAssets.image_size(_asset)
	if size.x <= 0.0:
		size = Vector2(cell_px, cell_px) * 4.0
	size *= maxf(0.001, Store.f(data.get("scale", 1.0), 1.0))
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.4, 0.7, 1.0, 0.25))
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.4, 0.7, 1.0, 0.9), false, maxf(2.0, cell_px * 0.03))
