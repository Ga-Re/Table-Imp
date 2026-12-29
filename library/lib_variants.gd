class_name LibVariants
extends RefCounted

var _draft: Dictionary
var _rows: VBoxContainer
var _dialog: AcceptDialog
var _cat := ""
var _error: Label
var _preview: VBoxContainer
var _selected := ""


static func possible(ids: Array) -> bool:
	if ids.size() < 2:
		return false
	var cat := Library.folders.cat_of(ids[0])
	for id: String in ids:
		if Library.folders.cat_of(id) != cat or not Library.organizer.group(id).is_empty():
			return false
	return not cat.is_empty()


static func edit(host: Node, ids: Array) -> void:
	var editor := LibVariants.new()
	editor._open(host, ids)


func _open(host: Node, ids: Array) -> void:
	_cat = Library.folders.cat_of(ids[0])
	_draft = Library.organizer.group(ids[0])
	var existing := not _draft.is_empty()
	if not existing:
		if ids.size() != 1 and not possible(ids):
			return
		_draft = {"id": Store.new_id(), "cover": ids[0], "name": Library.get_item(ids[0]).name, "random": false, "items": []}
		for id: String in ids:
			_draft.items.append({"id": id, "name": Library.get_item(id).name})
	_rows = UI.vbox()
	var title := UI.line_edit(I18n.t("Group name"), _draft.name, func(t: String) -> void: _draft.name = t.strip_edges())
	var sc := UI.scroll(_rows)
	sc.custom_minimum_size = UI.sv(390, 288)
	_selected = ids[0]
	_preview = UI.vbox()
	_preview.custom_minimum_size.x = UI.s(204)
	var add := UI.button(I18n.t("Add variant"), "plus", _add)
	var actions := UI.hbox([add, UI.spacer()])
	if existing:
		actions.add_child(UI.button(I18n.t("Ungroup"), "layers", _ungroup, "Flat"))
	_error = UI.muted("")
	var content := UI.vbox([UI.form_row(I18n.t("Group name"), title), UI.expand(UI.hbox([UI.panel(_preview), sc], 14)), actions, _error])
	if _cat in ["image", "token", "composite"]:
		content.add_child(UI.check(I18n.t("Allow random placement"), _draft.random, func(v: bool) -> void: _draft.random = v))
	_render()
	_dialog = UI.dialog(host, I18n.t("Object variants"), content, Callable(), I18n.t("Cancel"), 724, 490)
	_dialog.unresizable = false
	if _cat in ["image", "token", "composite"]:
		_dialog.add_button(I18n.t("Save & edit actions"), true, "actions")
	_dialog.add_button(I18n.t("Save"), true, "save")
	_dialog.set_meta("variant_editor", self)
	_dialog.custom_action.connect(_save)
	App.workspace_leaving.connect(_dialog.queue_free)


func _save(action: StringName) -> void:
	for a: Dictionary in _draft.get("actions", []):
		for slot in AssetActions.SLOTS:
			if a[slot] != "" and not _draft.items.any(func(m: Dictionary) -> bool: return m.id == a[slot]):
				_error.text = I18n.t("Check the variants for “%s”.") % a.name
				return
	if Library.organizer.save_group(_draft):
		_dialog.queue_free()
		if action == &"actions":
			App.navigate.call_deferred("asset_editor", {"action_asset": _draft.cover})
	else:
		_error.text = I18n.t("Check names and select at least two available entries of the same category.")


func _ungroup() -> void:
	UI.confirm(_dialog, I18n.t("Ungroup"), I18n.t("Keep all files and placed objects?") if _draft.get("actions", []).is_empty() else I18n.t("Remove the group and its actions? Files and placed objects are kept."), func() -> void:
		if Library.organizer.put("groups", _draft.id, {}):
			_dialog.queue_free(), I18n.t("Ungroup"))


func _add() -> void:
	AssetPicker.pick(_dialog, LibFolders.filter_of(_cat), func(item: Dictionary) -> void:
		if not Library.organizer.group(item.id).is_empty():
			_error.text = I18n.t("This entry already belongs to a group.")
			return
		for m: Dictionary in _draft.items:
			if item.id == m.id:
				return
		_draft.items.append({"id": item.id, "name": item.name})
		_render())


func _show_preview(aid: String) -> void:
	_selected = aid
	UI.clear(_preview)
	if not aid.is_empty():
		_preview.add_child(CampaignUi.thumb(aid, 196, 184))
		var label := UI.label(Library.get_item(aid).get("name", ""))
		label.clip_text = true
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_preview.add_child(label)
	var hint := UI.muted(I18n.t("The star sets the cover. The order assigns variants in templates."), true)
	hint.custom_minimum_size.x = UI.s(196)
	_preview.add_child(hint)


func _move(m: Dictionary, offset: int) -> void:
	var index: int = _draft.items.find(m)
	_draft.items.remove_at(index)
	_draft.items.insert(index + offset, m)
	_selected = m.id
	_render()


func _render() -> void:
	UI.clear(_rows)
	if not _draft.items.any(func(m: Dictionary) -> bool: return m.id == _selected):
		_selected = _draft.cover
	_show_preview(_selected)
	for m: Dictionary in _draft.items:
		var cover := UI.icon_button("star", I18n.t("Use as cover"), func() -> void:
			_draft.cover = m.id
			_render())
		cover.toggle_mode = true
		cover.button_pressed = m.id == _draft.cover
		var field := UI.line_edit(I18n.t("Variant name"), m.name, func(v: String) -> void: m.name = v.strip_edges())
		field.tooltip_text = str(Library.get_item(m.id).get("name", I18n.t("Missing file")))
		var erase := UI.icon_button("x", I18n.t("Remove variant"), func() -> void:
			_draft.items.erase(m)
			if _draft.cover == m.id:
				_draft.cover = "" if _draft.items.is_empty() else _draft.items.front().id
			_render())
		var up := UI.icon_button("arrow-up", I18n.t("Move up"), _move.bind(m, -1), 14)
		var down := UI.icon_button("arrow-down", I18n.t("Move down"), _move.bind(m, 1), 14)
		up.disabled = m == _draft.items.front()
		down.disabled = m == _draft.items.back()
		var thumb := UI.button("", "", _show_preview.bind(m.id), "Flat", field.tooltip_text)
		thumb.custom_minimum_size = UI.sv(56, 54)
		thumb.add_theme_constant_override("icon_max_width", UI.s(46))
		Library.request_thumbnail(m.id, EdTexturePalette.icon_to.bind(thumb))
		field.focus_entered.connect(_show_preview.bind(m.id))
		_rows.add_child(UI.hbox([cover, thumb, UI.expand(field, true, false), up, down, erase], 4))


static func picker(id: String, mixed: bool, choose: Callable, allow_random := true) -> Control:
	var g := Library.organizer.group(id)
	var flow := UI.flow([], 4)
	flow.visible = not g.is_empty()
	for m: Dictionary in g.get("items", []):
		if not Library.has_item(m.id):
			continue
		var b := UI.button(m.name, "", choose.bind(m.id, false), "Flat", m.name)
		b.toggle_mode = true
		b.button_pressed = m.id == id and not mixed
		b.add_theme_constant_override("icon_max_width", UI.s(32))
		b.clip_text = true
		b.custom_minimum_size.x = UI.s(clampi(m.name.length() * 8 + 60, 90, 195))
		Library.request_thumbnail(m.id, EdTexturePalette.icon_to.bind(b))
		flow.add_child(b)
	if allow_random and g.get("random", false):
		var rand := UI.button(I18n.t("Random placement"), "shuffle", choose.bind(id, true), "Flat")
		rand.toggle_mode = true
		rand.button_pressed = mixed
		flow.add_child(rand)
	return flow


static func swap(host: Node, id: String, apply: Callable) -> void:
	var box := UI.vbox()
	var win := UI.dialog(host, Library.organizer.group(id).name, box, Callable(), I18n.t("Cancel"))
	App.workspace_leaving.connect(win.queue_free)
	box.add_child(picker(id, false, func(aid: String, _mixed: bool) -> void:
		win.queue_free()
		if aid != id and apply.is_valid():
			apply.call(aid), false))
static func examples(host: Node) -> void:
	UI.confirm(host, I18n.t("Example variants …"), I18n.t("Add chests, stones, trees, crates, barrels and campfires to this workspace? Existing groups stay unchanged."), func() -> void:
		var first := await install_examples()
		if first.is_empty():
			App.toast(I18n.t("Examples already installed or unavailable."))
		elif is_instance_valid(host):
			App.navigate("library", {"kind": "image", "item_id": first}), I18n.t("Import"))


static func _slice() -> Array:
	var images := []
	for path: String in ["objekte.png", "zustaende.png", "natur.png"]:
		var sheet := PlayQuickMap.art(path)
		if sheet == null or sheet.is_empty():
			return []
		var n := 4 if path == "natur.png" else 3
		@warning_ignore("integer_division")
		var cell := sheet.get_size() / n
		for i in n * n:
			@warning_ignore("integer_division")
			var image := sheet.get_region(Rect2i(Vector2i(i % n, i / n) * cell, cell))
			images.append(image.get_region(image.get_used_rect()))
	return images


static func install_examples() -> String:
	var ws := App.workspace
	var images: Array = await Store.run_async(_slice)
	if ws != App.workspace or images.is_empty():
		return ""
	var maker := PlayQuickMap.new()
	var first := ""
	for family: Array in [
		[I18n.t("Treasure chest"), false, [0, 9, 10, 11], [I18n.t("Closed"), I18n.t("Open##state"), I18n.t("Destroyed"), I18n.t("Burnt")]],
		[I18n.t("Stones"), true, [19, 12, 13, 14], [I18n.t("Mossy rock"), I18n.t("Round"), I18n.t("Long"), I18n.t("Split##stone")]],
		[I18n.t("Wooden crate"), false, [2, 15], [I18n.t("Intact"), I18n.t("Destroyed")]],
		[I18n.t("Barrel"), false, [1, 16], [I18n.t("Intact"), I18n.t("Destroyed")]],
		[I18n.t("Campfire"), false, [3, 17], [I18n.t("Burning"), I18n.t("Extinguished")]],
		[I18n.t("Trees"), true, [18, 22, 26, 30], [I18n.t("Oak"), I18n.t("Spruce"), I18n.t("Palm"), I18n.t("Maple")]]
	]:
		var group := {"id": Store.new_id(), "name": family[0], "random": family[1], "items": []}
		for i in family[2].size():
			var id := maker._import(images[family[2][i]], family[0] + " · " + family[3][i], "object")
			if id.is_empty() or not Library.organizer.group(id).is_empty():
				break
			group.items.append({"id": id, "name": family[3][i]})
		if group.items.size() == family[2].size():
			group.cover = group.items[0].id
			if Library.organizer.save_group(group) and first.is_empty():
				first = group.cover
	return first
