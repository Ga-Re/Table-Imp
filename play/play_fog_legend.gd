class_name PlayFogLegend
extends PanelContainer
## In-window legend of the 3-state fog of war (review finding: the states were never explained
## where the GM uses them). Opens below the "?" button of the option bar; Esc / click elsewhere closes.

const ROWS: Array = [
	[Color(0.0, 0.0, 0.0), "Unexplored", "Black for the players: never seen. You see it under a dark tint."],
	[Color(0.22, 0.24, 0.28), "Explored", "Dimmed for the players: seen before, but nobody looks there now. Tokens there are hidden."],
	[Color(0.85, 0.82, 0.7), "Currently visible", "Clear: inside the party's sight (vision) or revealed by you (manual)."],
]


func _init() -> void:
	visible = false
	z_index = 20
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.98), 10.0, AppTheme.BORDER, 1.0, 12.0, 10.0))
	var box := UI.vbox([UI.label(I18n.t("Fog of war on the player display"), "H3")], 8)
	box.custom_minimum_size.x = UI.s(340)
	for r: Array in ROWS:
		var sw := ColorRect.new()
		sw.color = r[0]
		sw.custom_minimum_size = UI.sv(26, 26)
		sw.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var title := UI.label(I18n.t(str(r[1])))
		var text := UI.muted(I18n.t(str(r[2])), true)
		text.custom_minimum_size.x = UI.s(290)
		var col := UI.vbox([title, text], 0)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(UI.hbox([sw, col], 10))
	box.add_child(UI.muted(I18n.t("Fog mode: Manual = only you reveal · Vision = what the party tokens / party marker see · Both = vision plus your reveals."), true))
	add_child(box)


## Show below `anchor` (a control of the same window), clamped into the parent.
func open_below(anchor: Control) -> void:
	visible = true
	var host := get_parent() as Control
	size = Vector2.ZERO
	_shrink.call_deferred()
	var p := anchor.get_global_rect().position + Vector2(0, anchor.size.y + UI.s(6))
	if host != null:
		p -= host.get_global_rect().position
		p.x = clampf(p.x, UI.s(6), maxf(UI.s(6), host.size.x - size.x - UI.s(6)))
	position = p


## Wrapped labels know their height only after a layout pass: shrink to the content then.
func _shrink() -> void:
	size = Vector2.ZERO
	reset_size()


func close() -> void:
	visible = false


func _input(e: InputEvent) -> void:
	if not visible:
		return
	if e is InputEventKey and (e as InputEventKey).pressed and (e as InputEventKey).keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
	elif e is InputEventMouseButton and (e as InputEventMouseButton).pressed and not get_global_rect().has_point((e as InputEventMouseButton).global_position):
		close()
