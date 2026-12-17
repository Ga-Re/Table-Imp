class_name PkgPage
extends VBoxContainer
## Marketplace tab "My packages" (wiki stage 6): build a package, import one, and the packages imported so far with
## where they came from (author, version, licence, credits) and what they brought.

var _list: VBoxContainer


func _init() -> void:
	add_theme_constant_override("separation", UI.s(12))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var build := UI.primary(tr("Build a package …"), "package", func() -> void: PkgBuildDialog.open(self))
	var imp := UI.button(tr("Import package …"), "download", func() -> void:
		UI.pick_file(self, func(p: String) -> void: PkgImportDialog.open(self, p), "open", ["*.timp;" + tr("Table Imp package")], tr("Import package")))
	var hint := UI.muted(tr("A package (.timp) holds your own monsters, NPCs, pregenerated characters and tables with their pictures – to share with others or to move to another computer. Drop a package into the window to import it."), true)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(UI.hbox([hint, build, imp], 10))
	_list = UI.vbox([], 8)
	add_child(UI.scroll(_list))
	Packages.bus().changed.connect(refresh)
	App.setting_changed.connect(_on_setting_changed)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			refresh())
	refresh()


func refresh() -> void:
	UI.clear(_list)
	# wiki stage 8: packages built here – a new version keeps the id, so the others can update
	var mine := Packages.built()
	if not mine.is_empty():
		_list.add_child(UI.label(tr("Built by you").to_upper(), "Small"))
		mine.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("built", "")) > str(b.get("built", "")))
		for b: Dictionary in mine:
			_list.add_child(_built_card(b))
		_list.add_child(UI.label(tr("Imported").to_upper(), "Small"))
	var list := Packages.installed()
	if list.is_empty():
		_list.add_child(UI.empty_state("package", tr("No packages imported yet"), tr("Imported packages appear here with their author and licence.")))
		return
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("imported", "")) > str(b.get("imported", "")))
	for p: Dictionary in list:
		_list.add_child(_card(p))


func _on_setting_changed(key: String) -> void:
	if key == "developer_mode":
		refresh()


func _built_card(b: Dictionary) -> Control:
	var title := UI.label(str(b.get("title", "")), "Bold")
	var sub := UI.muted("%s %s · %s · %s" % [tr("Version"), b.get("version", ""), tr("built %s") % str(b.get("built", "")).left(10), str(b.get("path", "")).get_file()])
	var col := UI.vbox([title, sub], 2)
	for l: Node in col.find_children("*", "Label", true, false):
		(l as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var again := UI.button(tr("Build a new version …"), "package", func() -> void: PkgBuildDialog.open(self, [], b), "",
		tr("Same package with the next version number and “What's new”: whoever has it can update"))
	var publish := UI.button(tr("Publish on GitHub …"), "cloud-upload", func() -> void: PkgPublishDialog.open(self, str(b.get("path", ""))), "",
		tr("Put this version into a public GitHub repository of yours, so that others can add it to their marketplace"))
	publish.visible = bool(App.get_setting("developer_mode", false))     # developer mode (Settings → About)
	var row := UI.hbox([UI.icon_rect("hammer", 20, AppTheme.ACCENT), col, publish, again], 10)
	return UI.panel(UI.margin(row, 10), "Card")


func _card(p: Dictionary) -> Control:
	var counts := {}
	for e: Dictionary in p.get("entries", []):
		counts[str(e["area"])] = int(counts.get(str(e["area"]), 0)) + 1
	var parts := PackedStringArray()
	for area: String in Packages.ORDER:
		if counts.has(area):
			parts.append("%d %s" % [counts[area], PkgAreas.label(area)])
	var title := UI.label(str(p.get("title", "")), "Bold")
	var sub := UI.muted("%s · %s %s · %s · %s" % [str(p.get("author", "")) if not str(p.get("author", "")).is_empty() else tr("Unknown author"), tr("Version"),
		p.get("version", ""), str(p.get("license", "")) if not str(p.get("license", "")).is_empty() else tr("All rights reserved"),
		tr("imported %s") % str(p.get("imported", "")).left(10)])
	var what := UI.muted(", ".join(parts), true)
	var col := UI.vbox([title, sub, what], 2)
	if not str(p.get("attribution", "")).is_empty():
		col.add_child(UI.muted(str(p["attribution"]), true))
	for l: Node in col.find_children("*", "Label", true, false):
		(l as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pid := str(p.get("id", ""))
	var forget := UI.button(tr("Remove from list"), "x", func() -> void:
		UI.confirm(self, tr("Remove from list"), tr("Remove “%s” from this list? What it brought stays.") % p.get("title", ""), func() -> void: Packages.forget(pid), tr("Remove")), "Flat")
	var row := UI.hbox([UI.icon_rect("package", 22, AppTheme.ACCENT), col, forget], 10)
	return UI.panel(UI.margin(row, 10), "Card")
