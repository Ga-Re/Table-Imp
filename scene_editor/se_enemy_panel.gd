class_name SeEnemyPanel
extends MarginContainer
## The bestiary as a wide panel of its own (scene editor): more columns, the filters beside the list. It works for the
## Enemies tool: what is chosen or collected here is placed there. While it is open the tool's panel leaves its list out.

var ed: SceneEditorView
var finder: EnemyFinder


func _init(editor: SceneEditorView) -> void:
	ed = editor
	name = "BestiaryPanel"
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and finder == null and is_visible_in_tree():
		_build()


func _build() -> void:
	var tool := ed.tools["enemy"] as SeEnemyTool
	finder = tool.make_finder("scene_wide")
	add_child(finder)
