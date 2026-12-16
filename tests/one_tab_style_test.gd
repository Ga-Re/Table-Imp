extends Node
## Package 2, task 8: one tab style – no view builds its own tabs or restyles them.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/one_tab_style_test.gd

var failures := 0
const ALLOWED := ["res://ui/app_tabs.gd", "res://ui/app_tab_pages.gd"]


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	var files: Array = []
	_collect("res://", files)
	check(files.size() > 300, "scripts found (%d)" % files.size())
	for f: String in files:
		var src := FileAccess.get_file_as_string(f)
		var no := 0
		for line: String in src.split("\n"):
			no += 1
			var code := line.split("#")[0]
			if not ALLOWED.has(f) and (code.contains("TabContainer.new()") or code.contains("TabBar.new()")):
				check(false, "%s:%d builds its own tabs" % [f, no])
			if not f.begins_with("res://ui/") and code.contains("add_theme_stylebox_override(\"tab_"):
				check(false, "%s:%d restyles tabs" % [f, no])


func _collect(dir: String, out: Array) -> void:
	for d in DirAccess.get_directories_at(dir):
		if d.begins_with(".") or d in ["tests", "addons", "build", "export"]:
			continue
		_collect(dir.path_join(d), out)
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
