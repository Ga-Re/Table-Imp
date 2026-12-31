class_name LibBiomeEditor
extends VBoxContainer
## Edit a private draft. Changing the art style only replaces unassigned roles.
const CATEGORIES := ["terrain", "pattern", "texture", "path", "wall", "roof"]
const BUILTINS := ["terrain", "pattern", "path", "wall", "roof"]

var draft: Dictionary
var _rows := UI.vbox([], 4)
var _active := 0
var _picker: EdTexturePalette


static func assign(host: Node, ids: PackedStringArray) -> void:
	var entries := []
	for biome: Dictionary in LibBiomes.list_all():
		entries.append([biome.name, biome])
	entries.append([I18n.t("New biome"), {}])
	var choice := UI.option(entries)
	var remove := UI.check(I18n.t("Remove from additional textures"), false)
	remove.disabled = entries.size() == 1
	choice.item_selected.connect(func(i: int) -> void:
		remove.disabled = i == entries.size() - 1
		if remove.disabled:
			remove.button_pressed = false)
	var box := UI.vbox([UI.muted(I18n.t("Additional textures for both generators: %d") % ids.size()), choice, remove])
	var win := UI.dialog(host, I18n.t("Assign textures to biome …"), box, func() -> void:
		var entry: Dictionary = UI.option_value(choice)
		var fresh := entry.is_empty()
		var b := LibBiomes.make() if fresh else entry.duplicate(true)
		var variants: Array = b.get("variants", [])
		for id in ids:
			if remove.button_pressed:
				variants.erase(id)
			elif not variants.has(id):
				variants.append(id)
		b.variants = variants
		if fresh:
			for i in mini(4, variants.size()):
				b.sources[LibBiomes.ROLES[i]] = {"asset_id": variants[i]}
		box.tree_exited.connect(edit.bind(host, b), CONNECT_ONE_SHOT | CONNECT_DEFERRED), I18n.t("Continue"))
	App.workspace_leaving.connect(win.queue_free)


static func with_filter(palette: EdTexturePalette, biome: Dictionary, only: bool) -> Control:
	if biome.is_empty():
		return palette
	var filter := UI.check(I18n.t("Only textures from this biome"), only, func(on: bool) -> void:
		palette.set_subset(LibBiomes.subset(biome) if on else {}))
	if only:
		palette.set_subset(LibBiomes.subset(biome))
	return UI.vbox([filter, UI.expand(palette)])


static func manage(host: Node) -> void:
	var rows := UI.vbox()
	var box := UI.vbox([UI.hbox([UI.expand(UI.muted(I18n.t("Available in both map generators.")), true, false),
		UI.button(I18n.t("New biome"), "plus", func() -> void: edit(rows, {}, _refresh_list.bind(rows)), "Primary")]),
		UI.scroll(rows)])
	_refresh_list(rows)
	var win := UI.dialog(host, I18n.t("Texture biomes"), box, Callable(), I18n.t("Close"), 620, 340)
	App.workspace_leaving.connect(win.queue_free)


static func _refresh_list(rows: VBoxContainer) -> void:
	UI.clear(rows)
	var biomes := LibBiomes.list_all()
	if biomes.is_empty():
		rows.add_child(UI.muted(I18n.t("Create a biome to reuse your textures on battle maps and in dungeons."), true))
	for biome: Dictionary in biomes:
		var label := UI.label(biome.name)
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var row := UI.hbox([UI.expand(label, true, false)])
		for role: String in LibBiomes.ROLES:
			var src := LibBiomes.source(biome, role)
			var tile := TextureRect.new()
			tile.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tile.texture = EdTexturePalette.swatch(src, EdTexturePalette.icon_to.bind(tile))
			tile.tooltip_text = EdTexturePalette.source_name(src)
			row.add_child(UI.min_size(tile, 30, 30))
		row.add_child(UI.icon_button("pencil", I18n.t("Edit"), edit.bind(rows, biome, _refresh_list.bind(rows))))
		row.add_child(UI.icon_button("trash-2", I18n.t("Delete"), _delete.bind(rows, biome)))
		rows.add_child(row)


static func _delete(rows: Control, biome: Dictionary) -> void:
	UI.confirm(rows, biome.name, I18n.t("Delete this biome? Textures and existing maps will be kept."), func() -> void:
		if LibBiomes.remove(biome.id):
			_refresh_list(rows)
		else:
			App.toast(I18n.t("Could not save biomes."), "error"), I18n.t("Delete"))


static func edit(host: Node, biome: Dictionary = {}, saved: Callable = Callable()) -> void:
	var box := LibBiomeEditor.new()
	box.draft = LibBiomes.make() if biome.is_empty() else biome.duplicate(true)
	var field := UI.line_edit(I18n.t("Biome name"), box.draft.name)
	field.max_length = 56
	var style := UI.option(LibBiomes.styles())
	style.select(clampi(Store.i(box.draft.style), 0, LibBiomes.GROUND.size() - 1))
	style.item_selected.connect(func(i: int) -> void:
		box.draft.style = i
		box._refresh())
	box.add_child(UI.hbox([UI.expand(field, true, false), UI.label(I18n.t("Base artwork")), style]))
	box.add_child(UI.muted(I18n.t("Select a role on the left, then choose its texture on the right.")))
	box._picker = EdTexturePalette.create(CATEGORIES, BUILTINS, {}, box._assign)
	box._picker.set_rows(3)
	box.add_child(UI.hbox([UI.min_size(box._rows, 320), UI.expand(with_filter(box._picker, box.draft, not box.draft.get("variants", []).is_empty()))], 16))
	box._refresh()
	var win := UI.dialog(host, I18n.t("New biome") if box.draft.name.is_empty() else I18n.t("Edit biome"), box, func() -> void:
		box.draft.name = field.text.strip_edges()
		if not LibBiomes.save(box.draft):
			App.toast(I18n.t("Could not save biomes."), "error")
		elif saved.is_valid():
			saved.call(), I18n.t("Save"), 800)
	var existing := []
	for other: Dictionary in LibBiomes.list_all():
		if other.id != box.draft.id:
			existing.append(other.name.to_lower())
	var validate := func(value: String) -> void:
		var used := existing.has(value.strip_edges().to_lower())
		win.get_ok_button().disabled = value.strip_edges().is_empty() or used
		win.get_ok_button().tooltip_text = I18n.t("This name is already in use.") if used else ""
	field.text_changed.connect(validate)
	validate.call(field.text)
	App.workspace_leaving.connect(win.queue_free)
	field.grab_focus.call_deferred()


func _assign(src: Dictionary) -> void:
	draft.sources[LibBiomes.ROLES[_active]] = src.duplicate()
	_refresh()


func _select(i: int) -> void:
	_active = i
	_refresh()


func _swap(i: int, j: int) -> void:
	var a: String = LibBiomes.ROLES[i]
	var b: String = LibBiomes.ROLES[j]
	var tmp := LibBiomes.source(draft, a)
	draft.sources[a] = LibBiomes.source(draft, b)
	draft.sources[b] = tmp
	_select(j)


func _reset(i: int) -> void:
	draft.sources.erase(LibBiomes.ROLES[i])
	_select(i)


func _refresh() -> void:
	UI.clear(_rows)
	var names := LibBiomes.role_names()
	for i in [0, 1, 7, 2, 3, 4, 5, 6]:
		if i == 0 or i == 4:
			_rows.add_child(UI.muted(I18n.t("Battle maps") if i == 0 else I18n.t("Dungeon textures")))
		var role: String = LibBiomes.ROLES[i]
		var src := LibBiomes.source(draft, role)
		var label := I18n.t("Original artwork") if role == "water" and not draft.sources.has(role) else EdTexturePalette.source_name(src)
		var btn := UI.button("%s · %s" % [names[i], label], "", _select.bind(i), "", label)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.clip_text = true
		btn.toggle_mode = true
		btn.button_pressed = i == _active
		btn.icon = UI.icon("image", 18) if role == "water" and not draft.sources.has(role) else EdTexturePalette.swatch(src, EdTexturePalette.icon_to.bind(btn))
		btn.add_theme_constant_override("icon_max_width", UI.s(28))
		var reset := UI.icon_button("rotate-ccw", I18n.t("Reset texture"), _reset.bind(i))
		reset.disabled = not draft.sources.has(role)
		var row := UI.hbox([UI.expand(btn, true, false)], 2)
		if i < 4:
			var up := UI.icon_button("chevron-up", I18n.t("Move up"), _swap.bind(i, i - 1))
			var down := UI.icon_button("chevron-down", I18n.t("Move down"), _swap.bind(i, i + 1))
			up.disabled = i == 0
			down.disabled = i == 3
			row.add_child(up)
			row.add_child(down)
		row.add_child(reset)
		_rows.add_child(row)
	_picker.set_current(LibBiomes.source(draft, LibBiomes.ROLES[_active]))
