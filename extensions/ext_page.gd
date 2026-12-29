class_name ExtPage
extends VBoxContainer
## Settings → Extensions: the packages as tiles to choose from (ExtShelf); below them the chosen one with its own settings.

## The package chosen last, kept while the app runs.
static var chosen := ""

var _tiles: HFlowContainer
var _detail: VBoxContainer
var _notes: VBoxContainer
var _pics := {}                          # "id version" -> Texture2D


func _init() -> void:
	add_theme_constant_override("separation", UI.s(18))


func _ready() -> void:
	_notes = UI.vbox([], 10)
	add_child(_notes)
	_tiles = UI.flow([], 12)
	_tiles.name = "Packages"
	add_child(_tiles)
	add_child(UI.flow([UI.button(tr("More in the marketplace"), "store", func() -> void: App.navigate("market", {"category": "extensions"})),
		UI.button(tr("Add package …"), "plus", _pick, "Flat")], 8))
	_detail = UI.vbox([], 18)
	_detail.name = "Detail"
	add_child(_detail)
	# only the colours of the design, like the whole settings window
	Extensions.bus().changed.connect(_refill)
	ExtCatalog.bus().changed.connect(_refill)
	_refill()
	ExtCatalog.refresh()


func _pick() -> void:
	UI.pick_file(self, func(p: String) -> void: install_path(self, p), "open", ["*.timp ; Table Imp"], tr("Add package"))


func _refill() -> void:
	AppDesign.plainly(_fill)


func _fill() -> void:
	for c: Node in [_notes, _tiles, _detail]:
		UI.clear(c)
	if Extensions.safe_mode:
		_notes.add_child(UI.card(tr("Extensions are off"), UI.vbox([
			UI.muted(tr("Table Imp was not closed properly last time. The extensions are off for safety."), true),
			UI.flow([UI.button(tr("Switch on again"), "power", Extensions.leave_safe_mode)], 8)], 10), [], "triangle-alert"))
	var all := ExtShelf.packages()
	for e in all:
		if bool(e["installed"]):
			var v := ExtCatalog.newer(str(e["id"]), str(e["update"]) if not str(e["update"]).is_empty() else str((e["manifest"] as Dictionary).get("version", "0")))
			e["online"] = not v.is_empty()
			if e["online"]:
				e["update"] = v
	_notes.visible = _notes.get_child_count() > 0 or all.is_empty()
	_tiles.visible = not all.is_empty()
	if all.is_empty():
		_notes.add_child(UI.muted(tr("There is no package yet. Choose one in the marketplace, or add a file (.timp)."), true))
		return
	if not all.any(func(e: Dictionary) -> bool: return str(e["id"]) == chosen):
		chosen = str(all[0]["id"])
	var group := ButtonGroup.new()
	for e in all:
		_tiles.add_child(_tile(e, group))
		if str(e["id"]) == chosen:
			_detail.add_child(_card(e))


## [text, colour] of the state of a package.
func _state(e: Dictionary) -> Array:
	if not str(e["error"]).is_empty():
		return [tr("Does not work"), AppTheme.DANGER]
	if not bool(e["installed"]):
		return [tr("Not installed"), AppTheme.MUTED]
	if bool(e["restart"]):
		return [tr("Restart needed"), AppTheme.WARNING]
	if not str(e["update"]).is_empty():
		return [tr("Update available"), AppTheme.WARNING]
	if bool(e["on"]) and bool(e["world_off"]):
		return [tr("Off in the current world"), AppTheme.MUTED]
	return [tr("On##ext"), AppTheme.SUCCESS] if bool(e["on"]) else [tr("Off##ext"), AppTheme.MUTED]


func _tile(e: Dictionary, group: ButtonGroup) -> Button:
	var id := str(e["id"])
	var b := Button.new()
	b.name = "Pkg_" + id
	b.toggle_mode = true
	b.button_group = group
	b.button_pressed = id == chosen
	b.custom_minimum_size = UI.sv(220, 178)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var pic: Control
	if e["picture"] != null:
		var key := "%s %s" % [id, e["manifest"].get("version", "")]
		if not _pics.has(key):
			_pics[key] = ImageTexture.create_from_image(e["picture"])
		var t := TextureRect.new()
		t.texture = _pics[key]
		t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		t.clip_contents = true
		pic = t
	else:
		pic = CenterContainer.new()
		pic.add_child(UI.icon_rect("puzzle", 44, AppTheme.MUTED))
	pic.custom_minimum_size = UI.sv(196, 110)
	pic.modulate.a = 1.0 if bool(e["installed"]) else 0.6
	var title := UI.label(ExtShelf.name_of(e), "Bold")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var st := _state(e)
	var state := UI.label(str(st[0]), "Small")
	state.add_theme_color_override("font_color", st[1])
	var v := UI.vbox([pic, title, state], 5)
	var pad := UI.margin(v, 12)
	for c: Control in [pic, title, state, v, pad]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(pad))
	b.pressed.connect(func() -> void:
		if chosen != id:
			chosen = id
			UI.clear(_detail)
			_detail.add_child(AppDesign.plainly(_card.bind(e)) as Control))
	return b


## The chosen package: what it is, install / switch / update / remove, and its own settings.
func _card(e: Dictionary) -> Control:
	var id := str(e["id"])
	var m: Dictionary = e["manifest"]
	var title := ExtShelf.name_of(e)
	var rows := UI.vbox([], 10)
	rows.name = "Rows"
	if bool(e["installed"]):
		var sw := UI.toggle(tr("Switched on"), bool(e["on"]), func(on: bool) -> void:
			var err := Extensions.set_on(id, on)
			if not err.is_empty():
				App.toast(I18n.t(err), "error"))
		sw.name = "On"
		sw.disabled = not bool(e["ok"]) and not bool(e["on"])
		rows.add_child(sw)
		if bool(e["on"]) and bool(e["world_off"]):
			var wid := Extensions.world_in_use()
			var where := UI.muted(tr("The world “%s” switches it off.") % str(Wiki.get_world(wid).get("name", "")), true)
			where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			rows.add_child(UI.hbox([where, UI.button(tr("World settings"), "globe", func() -> void:
				App.navigate("world", {"world_id": wid, "tab": "settings", "group": "extensions"}), "Flat")], 8))
	if not str(e["error"]).is_empty():
		rows.add_child(_colored(I18n.t(str(e["error"])), AppTheme.DANGER))
	elif bool(e["restart"]):
		rows.add_child(_colored(tr("The new version works after a restart of Table Imp."), AppTheme.WARNING))
		rows.add_child(UI.flow([restart_button()], 8))
	var about := ExtFile.text(m.get("description", ""))
	if not about.is_empty():
		var d := UI.muted(about, true)
		d.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rows.add_child(d)
	if not str(e["update"]).is_empty():
		rows.add_child(UI.flow([UI.primary(tr("Update to version %s") % str(e["update"]), "download", func() -> void:
			if bool(e.get("online", false)):
				get_online(id, self)
			else:
				_install(id, self))], 8))
	if Extensions.has_setup(id):
		var setup := UI.primary(tr("Set up …"), "settings", func() -> void: Extensions.open_setup(id))
		setup.name = "Setup"
		rows.add_child(UI.flow([setup], 8))
	if bool(e["installed"]) and bool(e["ok"]):
		var own := ExtSettings.rows(m)
		if not own.is_empty():
			var reset := UI.button(tr("Reset"), "rotate-ccw", func() -> void: ExtSettings.reset(m), "Flat", tr("All settings of this package back to their defaults"))
			reset.name = "Reset"
			rows.add_child(UI.hbox([UI.label(tr("Settings"), "Bold"), UI.spacer(), reset], 8))
			for r: Array in own:
				rows.add_child(UI.form_row(str(r[0]), r[1], 160))
	var foot := UI.hbox([UI.muted(tr("Version %s") % str(m.get("version", "?"))), UI.spacer()], 8)
	if bool(e["installed"]):
		foot.add_child(UI.button(tr("Remove …"), "trash-2", func() -> void:
			UI.confirm(self, tr("Remove extension"), tr("Remove “%s” with its settings from this computer? The package stays in the list and can be installed again.") % title,
				func() -> void: ExtShelf.uninstall(id), tr("Remove")), "Flat"))
	else:
		foot.add_child(UI.button(tr("Delete from the list …"), "trash-2", func() -> void:
			UI.confirm(self, tr("Delete package"), tr("Delete the package “%s” from the list? To use it again you need its file.") % title,
				func() -> void: ExtShelf.forget(id), tr("Delete")), "Flat"))
		if bool(e["ok"]):
			var go := UI.primary(tr("Install##ext"), "download", func() -> void: _install(id, self))
			go.name = "Install"
			foot.add_child(go)
	rows.add_child(foot)
	var c := UI.card(title, rows, [], "puzzle")
	c.name = "Ext_" + id
	return c


func _colored(text: String, color: Color) -> Label:
	var l := UI.muted(text, true)
	l.add_theme_color_override("font_color", color)
	return l


## Also on the card in the marketplace.
static func restart_button() -> Button:
	var b := UI.primary(I18n.t("Restart now"), "refresh-cw", App.restart)
	b.tooltip_text = I18n.t("Everything is saved, also a running game. Then Table Imp opens again.")
	b.name = "Restart"
	return b


static func _install(id: String, owner: Node = null) -> void:
	_report(id, ExtShelf.install(id), owner)


## Downloads and installs it from the marketplace.
static func get_online(id: String, owner: Node = null) -> void:
	var from: WeakRef = weakref(owner)
	var done := await ExtCatalog.install(id)
	_report(id, done, from.get_ref() as Node)


static func _report(id: String, done: Dictionary, owner: Node = null) -> void:
	if not bool(done["ok"]):
		if not str(done["error"]).is_empty():
			App.toast(I18n.t(str(done["error"])), "error")
	elif bool(done["restart"]):
		_ask_restart(owner)
	else:
		var m: Dictionary = ExtFile.verify(ExtFile.read_dir(Extensions.dir(id)))["manifest"]
		App.toast(I18n.t("“%s” is installed and switched on.") % ExtFile.text(m.get("name", id)), "success")


## Now or later: later the button on the card does it.
static func _ask_restart(owner: Node) -> void:
	if owner == null or not owner.is_inside_tree():          # the page was closed while it was loading
		App.toast(I18n.t("The new version works after a restart of Table Imp."), "warning")
		return
	UI.confirm(owner, I18n.t("Restart needed"), I18n.t("The new version works after a restart of Table Imp.") + "\n" + I18n.t("Everything is saved, also a running game. Then Table Imp opens again."),
		App.restart, I18n.t("Restart now"), I18n.t("Later"))


## Puts the file into the list and asks whether to install it (drop on the window, "Add package …").
static func install_path(owner: Node, path: String) -> void:
	var r := ExtShelf.add(path)
	if not bool(r["ok"]):
		UI.alert(owner, I18n.t("Add package"), I18n.t(str(r["error"])))
		return
	var id := str(r["id"])
	var m: Dictionary = ExtFile.verify(ExtFile.read(ExtShelf.path(id)))["manifest"]
	chosen = id
	Extensions.bus().changed.emit()
	UI.confirm(owner, I18n.t("Install extension"), I18n.t("“%s”, version %s, is in the list. Install it now? The signature is valid.") % [ExtFile.text(m.get("name", id)), str(m.get("version", ""))]
		+ "\n\n" + ExtFile.text(m.get("description", "")), func() -> void: _install(id, owner), I18n.t("Install##ext"))
