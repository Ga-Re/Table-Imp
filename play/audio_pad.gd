class_name AudioPad
extends Button
## One soundboard pad: click = fire (one-shot) or toggle (loop); right-click = menu (handled by the owner via
## `menu_requested`); drag = reorder / copy to the other board; library sounds can be dropped onto it.
## Drag data: {"type": "audio_pad", "id", "favourite"}; accepts {"type": "library_item"} and "audio_pad".

signal menu_requested(pad: AudioPad)
signal dropped(asset_id: String, favourite: bool, index: int)

var asset_id := ""
var favourite := false
var index := 0
var key_no := 0          # 1..9 = keyboard shortcut, 0 = none
var _flash: Tween
var _lit := -1           # last applied look (-1 = never)


func _init(id: String = "", fav: bool = false, i: int = 0, key: int = 0) -> void:
	asset_id = id
	favourite = fav
	index = i
	key_no = key
	focus_mode = Control.FOCUS_NONE
	clip_text = true
	text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	alignment = HORIZONTAL_ALIGNMENT_LEFT
	custom_minimum_size = UI.sv(0, 40)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	gui_input.connect(_on_gui_input)


## Refresh caption / look: lit = loop running or one-shot sounding. Cheap when nothing changed.
func refresh(lit: bool) -> void:
	if _lit == int(lit):
		return
	_lit = int(lit)
	var item: Dictionary = Library.get_item(asset_id)
	var name := str(item.get("name", I18n.t("(missing)")))
	var loop := AudioBoard.pad_mode(asset_id) == "loop"
	text = ("%d  %s" % [key_no, name]) if key_no > 0 else name
	icon = UI.icon("repeat" if loop else "zap", 14, AppTheme.ACCENT if lit else AppTheme.MUTED)
	disabled = item.is_empty()
	var mode := I18n.t("Loop: click starts / stops it") if loop else I18n.t("One-shot: click plays it once")
	tooltip_text = "%s\n%s%s\n%s" % [name, mode, ("\n" + I18n.t("Key %d") % key_no) if key_no > 0 else "", I18n.t("Right-click: options · drag: reorder")]
	var bg := AppTheme.ACCENT_DIM if lit else AppTheme.SURFACE2
	var border := AppTheme.ACCENT if lit else AppTheme.BORDER
	for st in ["normal", "hover", "pressed", "focus", "disabled"]:
		var sb := AppTheme.cell(bg.lightened(0.08) if st == "hover" else bg, 6.0, border, 1.0, 8.0, 4.0)
		add_theme_stylebox_override(st, sb)


## Short highlight after a one-shot fired.
func flash() -> void:
	if not is_inside_tree():
		return
	if _flash != null and _flash.is_valid():
		_flash.kill()
	modulate = Color(1.35, 1.25, 1.0)
	_flash = create_tween()
	_flash.tween_property(self, "modulate", Color.WHITE, 0.35)


func _on_gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		menu_requested.emit(self)
		accept_event()


func _get_drag_data(_at: Vector2) -> Variant:
	var l := UI.label(text)
	set_drag_preview(l)
	return {"type": "audio_pad", "id": asset_id, "favourite": favourite}


func _can_drop_data(_at: Vector2, data: Variant) -> bool:
	return AudioPad.drop_id(data) != ""


func _drop_data(_at: Vector2, data: Variant) -> void:
	dropped.emit(AudioPad.drop_id(data), favourite, index)


## Library sound / pad id of a drag payload ("" if it is not a sound).
static func drop_id(data: Variant) -> String:
	if not (data is Dictionary):
		return ""
	var d: Dictionary = data
	if d.get("type") == "audio_pad":
		return str(d.get("id", ""))
	if d.get("type") == "library_item":
		var id := str(d.get("id", ""))
		if str(Library.get_item(id).get("kind", d.get("kind", ""))) == "sound":
			return id
	return ""
