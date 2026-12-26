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


# ================================================================ PNG files (painted masks, fog)

static var _png_lock := Mutex.new()          # guards _png_newest
static var _png_write := Mutex.new()         # one PNG file is written at a time
static var _png_newest: Dictionary = {}      # path -> ticket of the newest save
static var _png_count := 0


## Announces a save of `path`; call it (main thread) when the image is taken. Only the newest ticket of a path is written,
## so a slow older save never replaces a newer one.
static func png_ticket(path: String) -> int:
	_png_lock.lock()
	_png_count += 1
	var n := _png_count
	_png_newest[path] = n
	_png_lock.unlock()
	return n


## Before deleting a scene's fog, retire pending tickets for every level, including files
## not yet created. Keep write_png's lock order. A write that already passed its ticket check
## finishes before deletion. A worker still encoding its image will skip the obsolete write.
static func cancel_level_pngs(path: String) -> void:
	if path.is_empty():
		return
	var prefix := path.get_basename() + "."
	var suffix := "." + path.get_extension()
	_png_write.lock()
	_png_lock.lock()
	for file: String in _png_newest.keys():
		if file == path or (file.begins_with(prefix) and file.ends_with(suffix) and file.get_base_dir() == path.get_base_dir()):
			_png_newest.erase(file)
	_png_lock.unlock()
	_png_write.unlock()


## Encodes `img` and writes it atomically (the old file stays when it fails). Works on any thread. True also when a newer
## save of the path has taken over. retry: a failed write is kept and tried again (Store.write_bytes).
static func write_png(img: Image, path: String, ticket: int, retry: bool = false) -> bool:
	var bytes := img.save_png_to_buffer()
	if bytes.is_empty():
		return false
	_png_write.lock()
	_png_lock.lock()
	var newest := int(_png_newest.get(path, 0)) == ticket
	_png_lock.unlock()
	var ok := not newest or Store.write_bytes(path, bytes, retry)
	_png_write.unlock()
	return ok


## write_png() right now, on this thread.
static func save_png(img: Image, path: String, retry: bool = false) -> bool:
	return write_png(img, path, png_ticket(path), retry)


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
