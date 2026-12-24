class_name LibPrepStep
extends RefCounted
## One step of the "Prepare map" window (LibPrepareDialog). The window owns the map view, the record, the zone mask, the
## undo history and the footer; a step brings its tools, its panel and what happens on the map. Override what is needed.
##
## Order of calls: enter() → (rail from tools(), panel from build_panel()) → input … → leave().
## After a change call dlg.refresh() (buttons, hint, overlay) or dlg.refresh_panel() (also builds the panel again).
## Positions given to a step are MAP px; dlg.to_orig() / to_map() / to_texel() convert.

var dlg: LibPrepareDialog
## Active tool id (of tools()); "" when the step has none.
var tool := ""


func _init(p_dlg: LibPrepareDialog) -> void:
	dlg = p_dlg


## English label of the chip.
func label() -> String:
	return ""


## The step is shown: put its layers on, start its session.
func enter() -> void:
	pass


## Another step is shown or the window saves: finish running gestures and hand open work to the record. Must be safe to
## call at any time after enter(); enter() may follow again.
func leave() -> void:
	cancel_gesture()


## The window closes without saving: running gestures and unfinished work are dropped (leave() follows).
func discard() -> void:
	cancel_gesture()


## Rail rows [{id, label, tooltip, key, icon}] (texts translated); [] = no rail.
func tools() -> Array:
	return []


func set_tool(id: String) -> void:
	cancel_gesture()
	tool = id


func has_panel() -> bool:
	return true


## Fill the right panel (already empty): panel.set_head(…), panel.body.add_child(…).
func build_panel(_panel: SePanel) -> void:
	pass


# ---------------------------------------------------------------- input (true = used)

## Mouse on the map: left button and motion; a right CLICK arrives as press + release (a right drag pans).
func press(_pos: Vector2, _e: InputEventMouseButton) -> void:
	pass


func motion(_pos: Vector2, _e: InputEventMouseMotion) -> void:
	pass


func release(_pos: Vector2, _e: InputEventMouseButton) -> void:
	pass


func right_click(_pos: Vector2, _e: InputEventMouseButton) -> void:
	pass


## The pointer left the map.
func pointer_left() -> void:
	pass


## ⌥ + mouse wheel (dir +1 / -1).
func alt_wheel(_dir: int) -> bool:
	return false


## Keys the window does not use itself (Esc, Enter, ⌘Z / ⇧⌘Z and the tool keys are handled there). No text field has the focus.
func key(_e: InputEventKey) -> bool:
	return false


## Enter: true = used (e.g. closes the polygon), else the window goes on to the next step.
func enter_key() -> bool:
	return false


## Esc, first stage: end what is running (stroke, polygon, drag). true = there was something.
func cancel_gesture() -> bool:
	return false


## Esc, second stage: drop the selection. true = there was one.
func drop_selection() -> bool:
	return false


# ---------------------------------------------------------------- drawing, state

## Handles and previews over the map. p_px = map px per logical screen px.
func draw(_ci: MapDrawNode, _p_px: float) -> void:
	pass


## One line for the footer (translated).
func hint() -> String:
	return ""


## Does the picture already have what this step is for (check mark on the chip)?
func filled() -> bool:
	return false


## Work the undo history does not know yet (a running session, a wall or polygon being drawn).
func dirty() -> bool:
	return false


# ---------------------------------------------------------------- undo and sub-steps of the step itself

func can_undo() -> bool:
	return false


## Undo inside the step (a running gesture or session) before the shared history. true = used.
func undo() -> bool:
	return cancel_gesture()


func can_back() -> bool:
	return false


## Back / Next inside the step. true = used, else the window changes the step.
func back() -> bool:
	return false


func next() -> bool:
	return false


# ---------------------------------------------------------------- parts for the panels

## "… is running" for the panel: a turning icon and what is being done (how long it takes is not known, so no bar).
static func busy_row(text: String) -> Control:
	var icon := UI.icon_rect("loader", 16, AppTheme.ACCENT)
	var holder := Control.new()              # (a container would set the rotation back)
	holder.custom_minimum_size = UI.sv(16, 16)
	holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(icon)
	icon.size = holder.custom_minimum_size
	icon.pivot_offset = icon.size * 0.5
	icon.tree_entered.connect(func() -> void:
		icon.create_tween().set_loops().tween_property(icon, "rotation", TAU, 1.4).from(0.0))
	var l := UI.muted(text, true)
	l.theme_type_variation = "Small"
	l.add_theme_color_override("font_color", AppTheme.MUTED)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([holder, l], 8)


## See ZoneMaskLayer.on_map.
static func on_map(col: Color) -> Color:
	return ZoneMaskLayer.on_map(col)


## Logical px at the top of the map covered by a bar of the step (the picture is fitted below it).
func covered_top() -> float:
	return 0.0
