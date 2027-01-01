class_name SeMapDrop
extends FigureGhosts
## Figures dragged over the scene editor's map stand there already, in their real size on the cells they will get – as many
## as are set, with ⇧ only one. The same layer shows what the next click of a figure tool places.
##   layer.hover(pos, data) -> {}          while something is dragged (map view px): SeFigureCanvas.plan(), {} = not for figures
##   layer.next_click(figures, hint)       [] = nothing is about to be placed

var ed: SceneEditorView
var _data: Variant                       # what is dragged (null = nothing)
var _at := Vector2.ZERO
var _keys := [false, false]


func of(editor: SceneEditorView) -> SeMapDrop:
	ed = editor
	setup(ed.view)
	set_process(false)
	return self


func hover(pos: Vector2, data: Variant) -> Dictionary:
	var p := SeFigureCanvas.plan(ed, view.screen_to_map(pos), data, _now()[1], _now()[0])
	if p.is_empty():
		_leave()
		return p
	_data = data
	_at = pos
	_keys = _now()
	DragCard.say(str(p["text"]), bool(p["ok"]))
	show_figures(p["figures"], {"ok": p["ok"], "ghost": p.get("ghost", false),
		"hint": I18n.t("⇧ only one") if int(p.get("of", 1)) > 1 and not _keys[1] else ""})
	if area().has_area():
		DragCard.keep_clear(area().grow(UI.s(4)))
	set_process(true)
	return p


## ⌥ (without the grid), ⇧ (only one)
static func _now() -> Array:
	return [Input.is_key_pressed(KEY_ALT), Input.is_key_pressed(KEY_SHIFT)]


func _process(_delta: float) -> void:
	if not is_inside_tree() or not get_viewport().gui_is_dragging() or not view.get_global_rect().has_point(DragCard.pointer(self)):
		_leave()
	elif _keys != _now():
		hover(_at, _data)
	else:
		place()


func _leave() -> void:
	if _data != null:
		_data = null
		clear()
	set_process(false)


func next_click(list: Array, text := "") -> void:
	if _data == null:
		show_figures(list, {"hint": text, "frames": true})
