class_name MapItemLabel
extends Node2D
## wave 10 (KEY assets): the canvas label of a placed picture (MapObject, MapImage), drawn upright and unscaled
## below the item's bounds. It is a CHILD of the item node, so it inherits the item's visibility layer: a hidden /
## GM-only item's label never reaches the TV (the player window culls the GM layer for the whole subtree). The node
## counter-transforms its parent (rotation, scale, flip) — call place() after every transform change of the parent.

var text := ""
var cell_px := 100.0
var _font: Font


func _init() -> void:
	material = MapView.unshaded_material()   # readable in darkness, like token names


## Show `txt` under the parent's map-space bounds (empty = hidden).
func place(parent: Node2D, txt: String, bounds: Rect2, p_cell_px: float) -> void:
	text = txt
	cell_px = maxf(8.0, p_cell_px)
	visible = not txt.strip_edges().is_empty()
	if not visible:
		return
	var anchor := Vector2(bounds.get_center().x, bounds.end.y + cell_px * 0.06)
	transform = parent.get_transform().affine_inverse() * Transform2D(0.0, anchor)
	queue_redraw()


func font_size() -> int:
	return clampi(int(cell_px * 0.2), 9, 96)


func _draw() -> void:
	if text.is_empty():
		return
	if _font == null:
		_font = ThemeDB.fallback_font
	var fs := font_size()
	var line := text.split("\n")[0]
	var w := _font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var h := _font.get_height(fs)
	var pad := Vector2(fs * 0.45, fs * 0.18)
	var r := Rect2(Vector2(-w * 0.5 - pad.x, 0.0), Vector2(w + pad.x * 2.0, h + pad.y * 2.0))
	draw_style_box(_box(fs), r)
	draw_string(_font, Vector2(-w * 0.5, pad.y + _font.get_ascent(fs)), line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, 0.95))


func _box(fs: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.1, 0.78)
	sb.set_corner_radius_all(int(fs * 0.5))
	return sb
