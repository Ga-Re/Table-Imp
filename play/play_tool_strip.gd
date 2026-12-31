class_name PlayToolStrip
extends PanelContainer
## The tools of the battle map as a slim strip: one column at the side of the map, one row above or below it (movable
## panels, EdWorkspace). In a normal panel they wrap.

var _flow := FlowContainer.new()
var _lines: Array[Control] = []


func _init() -> void:
	name = "tools"
	add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0, Color.TRANSPARENT, 0, 6, 6))
	_flow.add_theme_constant_override("h_separation", UI.s(3))
	_flow.add_theme_constant_override("v_separation", UI.s(3))
	add_child(_flow)
	set_form("strip:left")


func add(c: Control) -> void:
	_flow.add_child(c)


func add_line() -> void:
	var l := Control.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.draw.connect(func() -> void:
		var w := maxf(1.0, UI.scale * 0.5)
		var r := Rect2(0, roundf(l.size.y * 0.5), l.size.x, w) if _flow.vertical else Rect2(roundf(l.size.x * 0.5), 0, w, l.size.y)
		l.draw_rect(r, AppTheme.BORDER))
	_lines.append(l)
	_flow.add_child(l)


func set_form(form: String) -> void:
	_flow.vertical = form in ["strip:left", "strip:right"]
	for l in _lines:
		l.custom_minimum_size = UI.sv(8, 7) if _flow.vertical else UI.sv(7, 8)
		l.queue_redraw()
