class_name MapTasks
extends RefCounted
## Tracked WorkerThreadPool tasks of the map engine.
##
## A task handed to the pool must be WAITED for (wait_for_task_completion) at some point: the pool
## keeps finished-but-unwaited tasks together with their bound arguments (images: memory leak),
## and an unwaited task still alive at engine teardown crashes on quit (SIGSEGV on macOS).
##
##   MapTasks.spawn(_my_static_task.bind(args), "description")
##
## Use static functions + bound arguments (never lambdas capturing nodes). Finished tasks are
## joined opportunistically on the next spawn() / reap(); everything left is joined when the scene
## tree's root leaves the tree (quit) or with join_all().

static var _tasks: Array[int] = []
static var _hooked := false


## Start `action` on the worker pool and remember its id. Returns the task id.
static func spawn(action: Callable, description: String = "") -> int:
	reap()
	var id := WorkerThreadPool.add_task(action, false, description)
	_tasks.append(id)
	_hook()
	return id


## Join every task that already finished (never blocks).
static func reap() -> void:
	if _tasks.is_empty():
		return
	var keep: Array[int] = []
	for t in _tasks:
		if WorkerThreadPool.is_task_completed(t):
			WorkerThreadPool.wait_for_task_completion(t)
		else:
			keep.append(t)
	_tasks = keep


## Block until every tracked task finished (quit, tests).
static func join_all() -> void:
	for t in _tasks:
		WorkerThreadPool.wait_for_task_completion(t)
	_tasks.clear()


## Number of tracked tasks that were not joined yet.
static func pending() -> int:
	return _tasks.size()


static func _hook() -> void:
	if _hooked:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	_hooked = true
	tree.root.tree_exiting.connect(join_all)
