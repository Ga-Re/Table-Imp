class_name GenNamesCard
extends VBoxContainer
## A list of names as a result: one chip each, a click copies it or builds an NPC around it.

signal build_npc(name: String)

var result: Dictionary = {}
var deleted := Callable()
var _title: Label
var _marks: GenMarks
var _flow: HFlowContainer


func _init() -> void:
	add_theme_constant_override("separation", UI.s(10))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title = UI.label("", "H2")
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_marks = GenMarks.new()
	_flow = UI.flow([], 6)
	_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.vbox([UI.label(I18n.t("Names").to_upper(), "Small"), UI.hbox([_title, _marks], 6)], 2))
	add_child(UI.muted(I18n.t("Click a name to copy it or to build an NPC around it."), true))
	add_child(UI.sep())
	add_child(_flow)


func names() -> PackedStringArray:
	return PackedStringArray(GenEngine.get_field(result, "names").get("items", []))


func show_result(r: Dictionary) -> void:
	result = r
	_title.text = str(r.get("title", ""))
	_marks.deleted = deleted
	_marks.show_result(r)
	UI.clear(_flow)
	for n in names():
		var b := UI.button(n, "", func() -> void: _menu(n), "Chip")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_flow.add_child(b)


func _menu(n: String) -> void:
	UI.context_menu(self, [
		[I18n.t("Copy"), "copy", func() -> void:
			DisplayServer.clipboard_set(n)
			App.toast(I18n.t("Copied “%s”.") % n, "success")],
		[I18n.t("Build an NPC with this name"), "user", func() -> void: build_npc.emit(n)]])
