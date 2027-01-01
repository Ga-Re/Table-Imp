class_name GenListsBox
extends VBoxContainer
## The part "Lists" beside a generator: which selection is in use, how many lists that makes, and the way to change them.

signal adjust(kind: String)

var kinds: Array = []
var _count: Label


func setup(p_kinds: Array) -> GenListsBox:
	kinds = p_kinds
	add_theme_constant_override("separation", UI.s(8))
	add_child(UI.form_row(I18n.t("Selection"), GenSetPicker.new().setup(), 82))
	_count = UI.muted("", true)
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var b := UI.button(I18n.t("Adjust##lists"), "sliders-horizontal", func() -> void: adjust.emit(str(kinds[0])), "Flat", I18n.t("Look at the lists of this generator, change them or make new ones"))
	b.name = "Adjust"
	add_child(UI.hbox([_count, b], 4))
	GenLists.hub().changed.connect(_sync)
	GenKit.hub().changed.connect(_sync)
	WorldContext.bus().changed.connect(_sync)
	visibility_changed.connect(_sync)
	_sync()
	return self


func _sync() -> void:
	if is_inside_tree() and not is_visible_in_tree():
		return
	var n := GenLists.count_for(kinds)
	if str(kinds[0]).begins_with("own:"):      # it names its lists itself: they are used whatever the selection says
		_count.text = I18n.t("Draws from 1 list") if n["all"] == 1 else I18n.t("Draws from %d lists") % n["all"]
		return
	_count.text = I18n.t("%d of %d lists on") % [n["on"], n["all"]]
	if int(n["own"]) > 0:
		_count.text += ", " + I18n.t("%d of your own") % n["own"]
	if int(n["pack"]) > 0:
		_count.text += ", " + I18n.t("%d from packages") % n["pack"]
