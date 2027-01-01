class_name GenMarks
extends HBoxContainer
## Star, pin and bin of a rolled result (GenHistory), for the head of a result card. A result that is not in the history any
## more is taken into it again by the star or the pin.

var result: Dictionary = {}
var deleted := Callable()                    # after the bin was pressed
var size_px := 17.0
var _shown := "-"


func _init() -> void:
	name = "Marks"
	add_theme_constant_override("separation", 0)
	GenHistory.hub().changed.connect(_sync)


func show_result(r: Dictionary) -> void:
	result = r
	_sync()


func _sync() -> void:
	var e := GenHistory.of(result)
	var state := "%s|%s|%s|%s" % [result.is_empty(), e.get("id", ""), e.get("star", ""), e.get("pin", "")]
	if state == _shown:
		return
	_shown = state
	UI.clear(self)
	if result.is_empty():
		return
	var star := bool(e.get("star", false))
	var pin := bool(e.get("pin", false))
	_button("Star", "star-filled" if star else "star", I18n.t("Remove from the favourites") if star else I18n.t("Favourite: is kept for good"), AppTheme.WARNING if star else Color(1, 1, 1, 0.75),
		func() -> void: GenHistory.set_star(_id(), not star))
	_button("Pin", "pin-filled" if pin else "pin", I18n.t("No longer pinned") if pin else I18n.t("Pin: stays on top of the history"), AppTheme.ACCENT if pin else Color(1, 1, 1, 0.75),
		func() -> void: GenHistory.set_pin(_id(), not pin))
	if not e.is_empty():
		_button("Bin", "trash-2", I18n.t("Delete from the history"), Color(1, 1, 1, 0.75), func() -> void:
			GenHistoryPanel.delete(str(e["id"]))
			if deleted.is_valid():
				deleted.call())


func _id() -> String:
	var e := GenHistory.of(result)
	return str(e["id"]) if not e.is_empty() else GenHistory.add(result)


func _button(p_name: String, icon: String, tip: String, color: Color, on: Callable) -> void:
	var b := UI.icon_button(icon, tip, on, size_px)
	b.name = p_name
	b.modulate = color
	b.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	add_child(b)
