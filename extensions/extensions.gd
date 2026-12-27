class_name Extensions
extends RefCounted
## The extensions of this computer ("Erweiterungen"; the word modules already means the parts of a campaign):
## installing, checking, switching on and off, safe start. They lie in the settings folder, never in the workspace – a synced
## workspace would carry code to other computers. App setting "ext_on": {id: true}.
##
## The signature is checked when installing AND before every load, so a file changed later never runs.
## Code cannot be replaced while the app runs: an update (or an extension installed again) works after a restart.
##
## Safe start: running.json says which app process runs extensions. It is still there although that process is gone = the
## app crashed; then nothing is loaded and a notice asks.

const SETTING_ON := "ext_on"
const NOTICE := "extensions:safe"

static var _bus: Bus
static var _apis := {}                   # id -> ExtApi of the running ones
static var _nodes := {}                  # id -> its node
static var _loaded := {}                 # id -> sha256 of the pack loaded in this run
static var _errors := {}                 # id -> error (English) of the last try to start it
static var _host: Host
static var _started := false
## true after a crash: nothing is started until the user says so.
static var safe_mode := false


class Bus extends RefCounted:
	signal changed
	signal setting_changed(id: String, key: String)


## Holds the running extensions, beside the main scene: a language or design switch rebuilds only that.
class Host extends Node:
	func _exit_tree() -> void:
		Extensions._quit()


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


static func dir(id: String = "") -> String:
	var d := App.settings_dir().path_join("extensions")
	return d if id.is_empty() else d.path_join(id)


static func _marker() -> String:
	return dir().path_join("running.json")

# ================================================================ list

## [{id, manifest, ok, error (English), on, running, restart (installed version differs from the loaded one)}]
static func installed() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in Store.list_dirs(dir()):
		if not ExtFile.valid_id(id):
			continue
		var r := ExtFile.verify(ExtFile.read_dir(dir(id)))
		var m: Dictionary = r["manifest"]
		if bool(r["ok"]) and str(m["id"]) != id:
			r = {"ok": false, "error": "The file is not an extension or damaged."}
		out.append({"id": id, "manifest": m, "ok": bool(r["ok"]), "error": str(r["error"]) if not bool(r["ok"]) else str(_errors.get(id, "")),
			"on": is_on(id), "running": _nodes.has(id),
			"restart": bool(r["ok"]) and _loaded.has(id) and str(_loaded[id]) != str(m.get("sha256", ""))})
	return out


static func is_on(id: String) -> bool:
	var d: Variant = App.get_setting(SETTING_ON, {})
	return d is Dictionary and bool((d as Dictionary).get(id, false))


static func is_running(id: String) -> bool:
	return _nodes.has(id)


## The manifest of the running extension in a dock ({} = the dock is empty).
static func manifest_at(dock: String) -> Dictionary:
	var o := ExtDocks.at(dock)
	if o != null:
		for id: String in _apis:
			for d: Array in (_apis[id] as ExtApi)._docks:
				if d[0] == dock and d[1] == o:
					return (_apis[id] as ExtApi).manifest
	return {}

# ================================================================ start / stop

## Once per app start (main.gd): starts what is switched on, unless the last run crashed with extensions.
static func start_all() -> void:
	if _started:
		return
	_started = true
	var on := _switched_on()
	if FileAccess.file_exists(_marker()):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(_marker()))
		var pid := Store.i((d as Dictionary).get("pid", 0)) if d is Dictionary else 0
		if pid != OS.get_process_id() and pid > 0 and OS.is_process_running(pid):
			pass                              # a second Table Imp is open: no crash
		else:
			DirAccess.remove_absolute(_marker())
			if not on.is_empty():
				safe_mode = true
				App.notice(NOTICE, func() -> String: return I18n.t("Table Imp was not closed properly last time. The extensions are off for safety."),
					func() -> String: return I18n.t("Switch on again"), leave_safe_mode)
				bus().changed.emit()
				return
	for id in on:
		_start(id)
	bus().changed.emit()


static func _switched_on() -> PackedStringArray:
	var out := PackedStringArray()
	for id in Store.list_dirs(dir()):
		if ExtFile.valid_id(id) and is_on(id):
			out.append(id)
	return out


static func leave_safe_mode() -> void:
	App.clear_notice(NOTICE)
	safe_mode = false
	for id in _switched_on():
		_start(id)
	bus().changed.emit()


## "" or an English error.
static func set_on(id: String, on: bool) -> String:
	var d: Variant = App.get_setting(SETTING_ON, {})
	var next: Dictionary = (d as Dictionary).duplicate() if d is Dictionary else {}
	if on:
		next[id] = true
	else:
		next.erase(id)
	App.set_setting(SETTING_ON, next)
	var err := ""
	if not on:
		_stop(id)
		_errors.erase(id)
	elif not safe_mode:
		err = _start(id)
	bus().changed.emit()
	return err


static func _start(id: String) -> String:
	if _nodes.has(id):
		return ""
	var err := _load_and_run(id)
	if err.is_empty():
		_errors.erase(id)
	else:
		_errors[id] = err
		push_warning("Extension %s: %s" % [id, err])
	return err


static func _load_and_run(id: String) -> String:
	var r := ExtFile.verify(ExtFile.read_dir(dir(id)))
	if not bool(r["ok"]):
		return str(r["error"])
	var m: Dictionary = r["manifest"]
	if str(m["id"]) != id:
		return "The file is not an extension or damaged."
	if _loaded.has(id) and str(_loaded[id]) != str(m["sha256"]):
		return "The new version works after a restart of Table Imp."
	_mark_running(id)                         # before its first line runs: a crash in it counts
	if not _loaded.has(id):
		if not ProjectSettings.load_resource_pack(dir(id).path_join("module.pck"), false):     # false: never replaces a file of the app
			return "The extension could not be loaded."
		_loaded[id] = str(m["sha256"])
	var s := load(str(m["entry"])) as GDScript
	if s == null or not s.can_instantiate():
		return "The extension could not be loaded."
	var n: Variant = s.new()
	if not (n is Node) or not (n as Node).has_method("start"):
		if n is Node:
			(n as Node).free()
		return "The extension could not be loaded."
	if not is_instance_valid(_host):
		_host = Host.new()
		_host.name = "Extensions"
		(Engine.get_main_loop() as SceneTree).root.add_child(_host)
	var node := n as Node
	node.name = id
	var api := ExtApi.new(m)
	_apis[id] = api
	_nodes[id] = node
	_host.add_child(node)
	GameEvents.start()
	node.call("start", api)
	return ""


static func _stop(id: String) -> void:
	if not _nodes.has(id):
		return
	var n: Node = _nodes[id]
	if is_instance_valid(n) and n.has_method("stop"):
		n.call("stop")
	(_apis[id] as ExtApi).leave_docks()
	if is_instance_valid(n):
		n.queue_free()
	_nodes.erase(id)
	_apis.erase(id)
	if _nodes.is_empty():
		GameEvents.stop()
	_write_marker()


static func _mark_running(id: String) -> void:
	var ids: Array = _nodes.keys()
	if not ids.has(id):
		ids.append(id)
	_write_marker(ids)


static func _write_marker(ids: Array = _nodes.keys()) -> void:
	if ids.is_empty():
		if FileAccess.file_exists(_marker()):
			DirAccess.remove_absolute(_marker())
		return
	Store.ensure_dir(dir())
	Store.write_json(_marker(), {"pid": OS.get_process_id(), "ids": ids})


static func _quit() -> void:
	DiceThrow.quit()
	for id: String in _nodes.keys():
		_stop(id)


static func setting_changed(id: String, key: String) -> void:
	if _apis.has(id):
		(_apis[id] as ExtApi).setting_changed.emit(key)
	bus().setting_changed.emit(id, key)

# ================================================================ install / remove

## Installs or updates the extension in the .timp at `path` and switches it on. {ok, error (English), id, restart}
static func install(path: String) -> Dictionary:
	var parts := ExtFile.read(path)
	var r := ExtFile.verify(parts)
	if not bool(r["ok"]):
		return {"ok": false, "error": str(r["error"]), "id": "", "restart": false}
	var m: Dictionary = r["manifest"]
	var id := str(m["id"])
	var target := dir(id)
	var tmp := dir().path_join(".new-" + id)
	Store.remove_recursive(tmp)
	Store.ensure_dir(tmp)
	for n: String in parts:
		if not Store.write_bytes(tmp.path_join(n), parts[n]):
			Store.remove_recursive(tmp)
			return {"ok": false, "error": "The file could not be written.", "id": id, "restart": false}
	Store.remove_recursive(target)
	if DirAccess.rename_absolute(tmp, target) != OK:
		return {"ok": false, "error": "The file could not be written.", "id": id, "restart": false}
	var restart := _loaded.has(id) and str(_loaded[id]) != str(m["sha256"])
	if not restart:
		var err := set_on(id, true)
		if not err.is_empty():
			return {"ok": false, "error": err, "id": id, "restart": false}
	bus().changed.emit()
	return {"ok": true, "error": "", "id": id, "restart": restart}


## Stops and deletes it with its settings. Its data folder is deleted too when `data` is true.
static func remove(id: String, data: bool = true) -> void:
	if not ExtFile.valid_id(id):
		return
	set_on(id, false)
	Store.remove_recursive(dir(id))
	var all: Variant = App.get_setting(ExtSettings.SETTING, {})
	if all is Dictionary and (all as Dictionary).has(id):
		var next: Dictionary = (all as Dictionary).duplicate(true)
		next.erase(id)
		App.set_setting(ExtSettings.SETTING, next)
	if data:
		Store.remove_recursive(App.settings_dir().path_join("extension-data").path_join(id))
	bus().changed.emit()
