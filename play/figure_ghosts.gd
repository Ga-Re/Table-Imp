class_name FigureGhosts
extends Control
## Figures that are about to stand on a map, in their real size on their cells: over the map while something is dragged over
## it, or while the next click places them. A layer over a MapView.
##
##   ghosts.show_figures([{pos, cells, face}], {ok, ghost, hint, cells: true})     map px; face = a token or a row of CombatStart
##   ghosts.clear()

var view: MapView
var figures: Array = []
var ok := true
var frames := true                       # the cells they take
var hint := ""
var _faces: Array[FigureFace] = []


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE      # it lies over the whole map: every click belongs to the map


func setup(map: MapView) -> FigureGhosts:
	view = map
	name = "FigureGhosts"
	z_index = 15
	return self


## opts: ok (else red), ghost (pale: hidden from the players), hint (the keys, below them), frames
func show_figures(list: Array, opts := {}) -> void:
	figures = list
	ok = bool(opts.get("ok", true))
	hint = str(opts.get("hint", ""))
	frames = bool(opts.get("frames", true))
	while _faces.size() > list.size():
		_faces.pop_back().queue_free()
	while _faces.size() < list.size():
		var f := FigureFace.new()
		f.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(f)
		_faces.append(f)
	var pale := bool(opts.get("ghost", false))
	for i in list.size():
		var face: Dictionary = list[i]["face"]
		if _faces[i].get_meta("of", {}) != face:
			_faces[i].set_meta("of", face)
			_faces[i].show_figure(face)
		_faces[i].modulate.a = 0.6 if pale else 0.95
	place()


## The map moved below them.
func place() -> void:
	for i in _faces.size():
		var side := view.get_cell_px() * float(figures[i]["cells"]) * view.get_zoom() * 0.9
		_faces[i].size = Vector2(side, side)
		_faces[i].position = at(figures[i]["pos"]) - Vector2(side, side) * 0.5
		_faces[i].queue_redraw()
	queue_redraw()


func clear() -> void:
	if not _faces.is_empty():
		show_figures([])


## The area they take on the screen (Rect2() = none).
func area() -> Rect2:
	var out := Rect2()
	for f in _faces:
		out = f.get_global_rect() if not out.has_area() else out.merge(f.get_global_rect())
	return out


func at(map_pos: Vector2) -> Vector2:
	return view.map_to_screen(map_pos) + view.global_position - global_position


func _draw() -> void:
	var col := AppTheme.ACCENT if ok else AppTheme.DANGER
	if frames:
		for f: Dictionary in figures:
			var side := view.get_cell_px() * view.get_zoom() * float(f["cells"])
			draw_style_box(AppTheme.sb(Color(col, 0.16), 4, col, 2, 0, 0), Rect2(at(f["pos"]) - Vector2(side, side) * 0.5, Vector2(side, side)))
	if hint.is_empty() or _faces.is_empty():
		return
	# the keys, under the lowest figure
	var low := Vector2(0, -INF)
	for f in _faces:
		if f.position.y + f.size.y > low.y:
			low = Vector2(f.position.x + f.size.x * 0.5, f.position.y + f.size.y)
	var font := get_theme_font("font", "Label")
	var px := get_theme_font_size("font_size", "Small")
	var w := font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var r := Rect2(Vector2(low.x - w * 0.5 - UI.s(8), low.y + UI.s(10)), Vector2(w + UI.s(16), font.get_height(px) + UI.s(6)))
	draw_style_box(AppTheme.sb(Color(0, 0, 0, 0.72), 5), r)
	draw_string(font, r.position + Vector2(UI.s(8), UI.s(3) + font.get_ascent(px)), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(1, 1, 1, 0.9))
