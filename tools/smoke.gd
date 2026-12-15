extends SceneTree
## Headless smoke test: boots the real main scene, opens the given views (default: all) and
## runs a few frames each so _ready/open/_process code paths execute.
## Usage: tools/godot.sh -s res://tools/smoke.gd -- [view_id ...]
## Runtime script errors show up as "SCRIPT ERROR" lines in the output (tools/check.sh greps them).

func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await _frames(5)
	var ids := OS.get_cmdline_user_args()
	if ids.is_empty():
		for d in Views.LIST:
			ids.append(d["id"])
	var app: Node = root.get_node("App")
	for id in ids:
		print("SMOKE view: " + id)
		app.call("navigate", id, {})
		await _frames(12)
	print("SMOKE DONE")
	quit(0)


func _frames(n: int) -> void:
	for i in n:
		await process_frame
