extends SceneTree
## Test runner. A `-s` script is compiled BEFORE autoloads exist, so tests must not be run
## directly with -s. Instead write tests as normal scripts and run them through this runner:
##
##   tools/godot.sh -s res://tools/test.gd -- res://tests/library_test.gd [more.gd ...]
##
## Test script contract:  `extends Node` with `func run() -> void` (may use await). It is added
## to the scene tree (autoloads available, isolated temp workspace). Report failures with
## `T.fail("message")` style prints: any line starting with "TEST FAIL" marks the run failed;
## use the helper below via `get_tree().root.get_node("TestRunner")`... or simply:
##     if x != 3: print("TEST FAIL: x should be 3, got ", x)
## Exit code 1 if a test script fails to load or printed TEST FAIL (tracked through `fail()`).

var failures := 0


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	for path in OS.get_cmdline_user_args():
		var script: Variant = load(path)
		if not (script is GDScript) or not (script as GDScript).can_instantiate():
			print("TEST FAIL: cannot load " + path)
			failures += 1
			continue
		var node: Node = (script as GDScript).new()
		node.name = "Test"
		root.add_child(node)
		print("TEST RUN: " + path)
		if node.has_method("run"):
			await node.call("run")
		if node.get("failed") == true or int(node.get("failures") if node.get("failures") != null else 0) > 0:
			failures += 1
		node.queue_free()
		await process_frame
	print("TEST DONE: %s" % ("FAILED" if failures > 0 else "ok"))
	quit(1 if failures > 0 else 0)
