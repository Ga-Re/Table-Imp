extends SceneTree
## Loads every GDScript under res:// and reports the ones that fail to compile.
## Usage: tools/godot.sh -s res://tools/check.gd -- [path-prefix ...]
## Exit code 1 if any script under the given prefixes (default: all) fails.

func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var prefixes := OS.get_cmdline_user_args()
	var failed: Array[String] = []
	var count := 0
	var stack: Array[String] = ["res://"]
	while not stack.is_empty():
		var dir: String = stack.pop_back()
		for d in DirAccess.get_directories_at(dir):
			if not d.begins_with("."):
				stack.append(dir.path_join(d))
		for f in DirAccess.get_files_at(dir):
			if f.get_extension() != "gd":
				continue
			var path := dir.path_join(f)
			var rel := path.trim_prefix("res://")
			var wanted := prefixes.is_empty()
			for p in prefixes:
				if rel.begins_with(p):
					wanted = true
			if not wanted:
				continue
			count += 1
			var res: Variant = load(path)
			if res == null or not (res is GDScript) or not (res as GDScript).can_instantiate():
				# abstract classes cannot be instantiated but are fine
				if res is GDScript and (res as GDScript).is_abstract():
					continue
				failed.append(rel)
	if failed.is_empty():
		print("CHECK OK: %d scripts compiled" % count)
		quit(0)
	else:
		print("CHECK FAILED: %d of %d scripts do not compile:" % [failed.size(), count])
		for f in failed:
			print("  - " + f)
		quit(1)
