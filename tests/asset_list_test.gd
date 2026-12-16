extends Node
## Package 1, task 5: a new (empty) asset does not show the parts of the previous one.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/asset_list_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	var list := AssetComponentList.new()
	add_child(list)
	var full := AssetSession.new()
	full.load(Model.composite("Fackel"))
	for t: String in ["sprite", "light", "sound", "particles"]:
		full.add_component(t)
	list.set_session(full)
	check(_rows(list) == 4, "4 parts shown (%d)" % _rows(list))
	var empty := AssetSession.new()
	empty.load(Model.composite("Neu"))
	list.set_session(empty)
	check(_rows(list) == 0, "a new asset shows no parts (%d)" % _rows(list))
	list.queue_free()
	# review: no NUL character in the source (Godot logs a Unicode parsing error every time the script loads)
	var src := FileAccess.get_file_as_string("res://asset_editor/asset_component_list.gd")
	check(not src.contains("\\u0000") and not src.contains(char(0xFFFD)), "the list script has no NUL marker")


func _rows(list: AssetComponentList) -> int:
	var root := list.tree.get_root()
	return root.get_child_count() if root != null else 0
