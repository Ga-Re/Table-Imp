class_name ExtApi
extends RefCounted
## What a running extension gets from the app (`start(api)` of its entry script). It uses this, its docks (ExtDocks) and
## nothing else of the app, so that the app can change inside.
##
## The entry script `extends Node` and has  start(api: ExtApi) -> void  and optionally  stop() -> void  (before it is freed).

## A setting of this extension was changed (key).
signal setting_changed(key: String)

var id := ""
var manifest: Dictionary = {}
var _docks: Array = []                   # [name, object]


func _init(m: Dictionary) -> void:
	manifest = m
	id = str(m["id"])


## Join a fixed place of the app. false = taken by another extension.
func dock(name: String, o: Object) -> bool:
	if not (manifest.get("docks", []) as Array).has(name):
		return false
	_docks.append([name, o])             # first: who hears of the change asks whose dock it is (Extensions.manifest_at)
	if ExtDocks.dock(name, o):
		return true
	_docks.pop_back()
	return false


## The value of a setting from the manifest (the default when the user chose nothing).
func setting(key: String) -> Variant:
	return ExtSettings.value(manifest, key)


## GameEvents.bus().happened: what happens in the game.
func events() -> GameEvents.Bus:
	return GameEvents.bus()


## Folder for files of this extension on this computer (made when missing).
func data_dir() -> String:
	var d := App.settings_dir().path_join("extension-data").path_join(id)
	Store.ensure_dir(d)
	return d


func language() -> String:
	return I18n.language


func leave_docks() -> void:
	for d: Array in _docks:
		if is_instance_valid(d[1]):
			ExtDocks.undock(d[0], d[1])
	_docks.clear()
