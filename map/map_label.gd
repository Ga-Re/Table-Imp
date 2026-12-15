class_name MapLabel
extends MapDecor
## Text on the map (Model.text_label()): size in cells, outline, rotation, GM-only flag.
## Unshaded (always readable); the node sits at `pos` and is rotated.

const RENDER_SIZE := 64                  # glyphs are rasterised at this size and scaled



func _init() -> void:
	kind = "label"
	material = MapView.unshaded_material()


## Font of a label: sans | serif | mono. System fonts are cached on the scene tree root (not in a
## static variable: fonts must be released before the text server shuts down).
static func font_for(name: String) -> Font:
	if name == "sans" or name.is_empty():
		return ThemeDB.fallback_font
	var tree := Engine.get_main_loop() as SceneTree
	var key := "dmc_map_font_" + name
	if tree != null and tree.root.has_meta(key):
		return tree.root.get_meta(key)
	var f := SystemFont.new()
	if name == "mono":
		f.font_names = PackedStringArray(["Menlo", "Consolas", "DejaVu Sans Mono", "monospace"])
	else:
		f.font_names = PackedStringArray(["Palatino", "Georgia", "Book Antiqua", "DejaVu Serif", "Times New Roman", "serif"])
	f.allow_system_fallback = true
	if tree != null:
		tree.root.set_meta(key, f)
	return f


## Unrotated text box relative to `pos` (map px).
static func local_rect(d: Dictionary, cell: float) -> Rect2:
	var font := font_for(str(d.get("font", "serif")))
	var k := maxf(0.02, Store.f(d.get("font_size", 0.6), 0.6)) * cell / RENDER_SIZE
	var text := str(d.get("text", ""))
	var size := font.get_multiline_string_size(text if not text.is_empty() else " ", HORIZONTAL_ALIGNMENT_LEFT, -1, RENDER_SIZE) * k
	var x := 0.0
	match str(d.get("align", "center")):
		"center":
			x = -size.x * 0.5
		"right":
			x = -size.x
	return Rect2(Vector2(x, -size.y * 0.5), size)


## The four corners of the (rotated) text box in map px.
static func corners(d: Dictionary, cell: float) -> PackedVector2Array:
	var r := local_rect(d, cell).grow(cell * 0.05)
	var xf := Transform2D(deg_to_rad(Store.f(d.get("rotation", 0.0))), Store.v2(d.get("pos", [0, 0])))
	return PackedVector2Array([xf * r.position, xf * Vector2(r.end.x, r.position.y), xf * r.end, xf * Vector2(r.position.x, r.end.y)])


## layersedit-fix: set by MapView — the anchor lies under a roof the players still see, so the text is drawn for the
## GM only (labels used to sit below the overhead layer; a closed roof must keep hiding "Treasury" from the TV).
## Labels with `above_roofs` (text written on a roof) ignore it.
var under_roof := false


func set_under_roof(on: bool) -> void:
	if on != under_roof:
		under_roof = on
		_apply_layer()


func _apply_layer() -> void:
	var gm := bool(data.get("gm_only", false)) or (under_roof and not bool(data.get("above_roofs", false)))
	visibility_layer = MapView.LAYER_GM if gm else MapView.LAYER_ALL
	# interact (D12): a label hidden from the players is semi-transparent for the GM (one under a roof is not "hidden")
	modulate = Color(1, 1, 1, clampf(Store.f(data.get("opacity", 1.0), 1.0), 0.0, 1.0) * (MapView.GM_HIDDEN_ALPHA if bool(data.get("gm_only", false)) else 1.0))


func _apply() -> void:
	_apply_layer()
	position = Store.v2(data.get("pos", [0, 0]))
	rotation = deg_to_rad(Store.f(data.get("rotation", 0.0)))
	_refresh_geometry()
	queue_redraw()


func _draw() -> void:
	var text := str(data.get("text", ""))
	if text.is_empty():
		return
	var font := font_for(str(data.get("font", "serif")))
	var k := maxf(0.02, Store.f(data.get("font_size", 0.6), 0.6)) * cell_px / RENDER_SIZE
	var r := local_rect(data, cell_px)
	var align := HORIZONTAL_ALIGNMENT_CENTER
	match str(data.get("align", "center")):
		"left":
			align = HORIZONTAL_ALIGNMENT_LEFT
		"right":
			align = HORIZONTAL_ALIGNMENT_RIGHT
	var width := r.size.x / k
	var origin := Vector2(r.position.x / k, r.position.y / k + font.get_ascent(RENDER_SIZE))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(k, k))
	var outline := int(round(clampf(Store.f(data.get("outline", 0.12), 0.12), 0.0, 0.5) * RENDER_SIZE))
	var oc := Store.color(data.get("outline_color", "#000000"), Color.BLACK)
	if outline > 0 and oc.a > 0.01:
		draw_multiline_string_outline(font, origin, text, align, width, RENDER_SIZE, -1, outline, oc)
	draw_multiline_string(font, origin, text, align, width, RENDER_SIZE, -1, Store.color(data.get("color", "#f4ecd8")))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
