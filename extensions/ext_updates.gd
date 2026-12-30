class_name ExtUpdates
extends Node
## Looks for new versions of the installed extensions: shortly after the start and every few hours (setting "Look for new
## versions"), and shows how many there are on the marketplace entry of the sidebar. The marketplace tells more (ExtUpdateNote).
## Nothing is downloaded by itself.

const EVERY := 3.0 * 3600.0

static var _it: ExtUpdates


## Once per app run (StartChecks).
static func start() -> void:
	if _it == null:
		_it = ExtUpdates.new()
		_it.name = "ExtUpdates"
		(Engine.get_main_loop() as SceneTree).root.add_child(_it)


func _ready() -> void:
	var t := Timer.new()
	t.wait_time = EVERY
	t.timeout.connect(_look)
	add_child(t)
	t.start()
	ExtCatalog.bus().changed.connect(_show)
	Extensions.bus().changed.connect(_show)
	_look()


func _exit_tree() -> void:
	_it = null


func _look() -> void:
	_show()                                      # what the saved list says already
	if bool(App.get_setting(AppUpdate.SETTING_AUTO, true)) and not ExtCatalog.installed_versions().is_empty():
		ExtCatalog.refresh()


func _show() -> void:
	var n := ExtCatalog.news().size()
	for shell: Node in [get_tree().current_scene] + get_tree().root.get_children():
		if shell != null and shell.has_method("set_nav_badge"):
			shell.call("set_nav_badge", "market", str(n) if n > 0 else "")
			return


## Installs these updates one after the other (await) and says once what came of it.
static func install(ids: Array, owner: Node) -> void:
	var from: WeakRef = weakref(owner)
	var restart := false
	var done := PackedStringArray()
	for id: String in ids:
		var r := await ExtCatalog.install(id)
		if bool(r["ok"]):
			restart = restart or bool(r["restart"])
			done.append(ExtCatalog.title(id))
		elif not str(r["error"]).is_empty():
			App.toast(ExtCatalog.title(id) + ": " + I18n.t(str(r["error"])), "error")
	if restart:
		ExtPage.ask_restart(from.get_ref() as Node)
	elif not done.is_empty():
		App.toast(I18n.t("Updated: %s") % ", ".join(done), "success")
