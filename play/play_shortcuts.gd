class_name PlayShortcuts
extends RefCounted
## Every keyboard shortcut of Play in one list ("?" or the toolbar button shows it): the general keys below plus the
## tool keys from PlayTools.TOOLS, so a new tool shows up here by itself.

## [key text, English description (translated at display)]
const GENERAL: Array = [
	["Space", "Next turn (initiative)"],
	["I", "Start a fight"],
	["B", "Blackout on the player display"],
	["F", "Freeze the player display"],
	["W", "World map"],
	["⇧W", "World map on the player display"],
	["O", "Outliner"],
	["H", "Hide from the players / show"],
	["⇧G", "Show the grid in this scene"],
	["⇧1", "Fit the whole map"],
	["⌘K", "Search the wiki"],
	["⌘⇧D", "Dice"],
	["⌘Z / ⌘⇧Z", "Undo / redo"],
	["⌘D", "Duplicate"],
	["⌫", "Remove the selection"],
	["Esc", "Deselect / cancel"],
	["?", "This list"],
]


## [[key text, description], …]: the general keys, then one row per tool.
static func rows() -> Array:
	var out: Array = []
	for g: Array in GENERAL:
		out.append([I18n.t(str(g[0])) if str(g[0]) == "Space" else str(g[0]), I18n.t(str(g[1]))])
	for id: String in PlayTools.ORDER:
		out.append([str(PlayTools.TOOLS[id][2]), PlayTools.tool_label(id)])
	return out


## A small window with both columns; Esc or the close button closes it.
static func open(owner: Control) -> Window:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", UI.s(18))
	grid.add_theme_constant_override("v_separation", UI.s(6))
	for r: Array in rows():
		var k := UI.label(str(r[0]))
		k.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		k.add_theme_color_override("font_color", AppTheme.ACCENT)
		grid.add_child(k)
		var d := UI.label(str(r[1]))
		d.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		grid.add_child(d)
	var dlg := UI.dialog(owner, I18n.t("Keyboard shortcuts"), UI.scroll(UI.margin(grid, 4)), Callable(), I18n.t("Close"), 460, 560)
	dlg.set_meta("play_shortcuts", true)
	dlg.window_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and (e as InputEventKey).pressed and (e as InputEventKey).keycode == KEY_ESCAPE:
			dlg.hide()
			dlg.queue_free())
	return dlg
