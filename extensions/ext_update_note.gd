class_name ExtUpdateNote
extends VBoxContainer
## Marketplace, above everything: "New version: …" for the installed extensions, with the button that updates them. Hidden while
## there is none. One that needs a newer Table Imp says so and leads to the app's own update.

## The button to the category "Extensions"; not needed there.
var show_link := true:
	set(v):
		show_link = v
		_later()
var _queued := false


func _ready() -> void:
	name = "ExtUpdateNote"
	add_theme_constant_override("separation", UI.s(8))
	ExtCatalog.bus().changed.connect(_later)
	Extensions.bus().changed.connect(_later)
	_fill()


func _later() -> void:
	if not _queued:
		_queued = true
		_fill.call_deferred()


func _fill() -> void:
	_queued = false
	if not is_inside_tree():
		return
	UI.clear(self)
	var ready := ExtCatalog.news().filter(func(n: Dictionary) -> bool: return bool(n["fits"]))
	var waiting := ExtCatalog.news().filter(func(n: Dictionary) -> bool: return not bool(n["fits"]))
	visible = not (ready.is_empty() and waiting.is_empty())
	if not ready.is_empty():
		var ids := ready.map(func(n: Dictionary) -> String: return str(n["id"]))
		var busy := ids.any(func(id: String) -> bool: return ExtCatalog.is_busy(id))
		var go := UI.primary(tr("Loading …") if busy else (tr("Update##ext") if ids.size() == 1 else tr("Update all")), "download", func() -> void: ExtUpdates.install(ids, self))
		go.name = "UpdateAll"
		go.disabled = busy
		var text := tr("New version: %s") % ", ".join(ready.map(func(n: Dictionary) -> String: return "%s %s" % [n["name"], n["version"]]))
		add_child(_row("refresh-cw", text, [go] + _link()))
	for n: Dictionary in waiting:
		var look := UI.button(tr("Update Table Imp …"), "download", func() -> void: App.navigate("settings", {"tab": "about"}))
		add_child(_row("refresh-cw", tr("%s %s is there. It needs Table Imp %s or newer.") % [n["name"], n["version"], n["min_app"]], [look] + (_link() if ready.is_empty() and n == waiting[0] else [])))


func _link() -> Array:
	return [UI.button(tr("Show##ext"), "", func() -> void: App.navigate("market", {"category": "extensions"}), "Flat")] if show_link else []


func _row(icon: String, text: String, buttons: Array) -> Control:
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for b: Control in buttons:
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return UI.panel(UI.hbox([UI.icon_rect(icon, 18, AppTheme.WARNING), l] + buttons, 10), "Inset")
