class_name AssetActionEditor
extends RefCounted
## Asset editor tool: what an object can do. The preview has no Play, campaign
## or sheet dependencies. As a dialog (library, start screen) it edits a
## private draft until Save; as a panel of the asset editor it keeps by itself
## whatever is complete, like everything else there.

var aid: String
var group: Dictionary
var rules: Array
var current := 0
var win: Node                       # the owner of dialogs and menus: the dialog itself or the asset editor
var nav := UI.vbox([], 4)
var form := UI.vbox([], 10)
var error := UI.muted("", true)
var preview: HBoxContainer
var list_scroll := UI.scroll(nav)
var detail_scroll := UI.scroll(form)
var player := AudioStreamPlayer.new()
var _panel := false
var _kept := 0                      # hash of the rules as they were last looked at
var _drafts := {}                   # asset -> rules that are not complete yet


static func edit(host: Node, asset: String) -> void:
	if Library.get_item(asset).get("kind") not in ["image", "composite"]:
		return
	var editor := AssetActionEditor.new()
	editor._open(host, asset)


func _open(host: Node, asset: String) -> void:
	_load(asset)
	var title := UI.h2(group.name)
	title.clip_text = true
	var top := UI.hbox([CampaignUi.thumb(aid, 48, 48), UI.expand(title, true, false),
		UI.button(I18n.t("Templates"), "layers", _templates),
		UI.icon_button("save", I18n.t("Save as template"), _save_template)])
	list_scroll.custom_minimum_size = UI.sv(208, 330)
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var left := UI.vbox([UI.button(I18n.t("Add action"), "plus", _add), list_scroll])
	detail_scroll.custom_minimum_size = UI.sv(456, 360)
	var body := UI.hbox([left, UI.sep(true), UI.expand(detail_scroll)], 14)
	var content := UI.vbox([top, UI.sep(), UI.expand(body), error], 10)
	var dialog := UI.dialog(host, I18n.t("Asset editor · Actions"), content, Callable(), I18n.t("Cancel"), 774, 568)
	win = dialog
	dialog.unresizable = false
	dialog.add_child(player)
	dialog.set_meta("action_editor", self)
	dialog.add_button(I18n.t("Save"), true, "save")
	dialog.custom_action.connect(_save)
	App.workspace_leaving.connect(dialog.queue_free)
	_render()


func _load(asset: String) -> void:
	aid = asset
	group = AssetActions.definition(aid)
	rules = group.get("actions", []).duplicate(true)
	for a: Dictionary in rules:
		a.merge(AssetActions.rule())


## The panel of the asset editor; `show_asset` fills it.
func panel(host: Node) -> Control:
	win = host
	_panel = true
	var add := UI.button(I18n.t("Add action"), "plus", _add)
	add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top := UI.hbox([add, UI.icon_button("layers", I18n.t("Templates"), _templates),
		UI.icon_button("save", I18n.t("Save as template"), _save_template)], 6)
	list_scroll.size_flags_vertical = Control.SIZE_FILL
	detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := UI.margin(UI.vbox([top, list_scroll, UI.sep(), detail_scroll, error], 8), 10)
	box.name = "actions"
	box.set_meta("action_editor", self)
	box.add_child(player)
	var clock := Timer.new()
	clock.wait_time = 0.7
	clock.autostart = true
	clock.timeout.connect(keep)
	box.add_child(clock)
	Library.changed.connect(_on_library)
	box.tree_exiting.connect(func() -> void: player.stop())
	return box


## Panel: the asset being edited ("" = none).
func show_asset(asset: String) -> void:
	keep()
	if asset == aid:
		return
	current = 0
	if asset.is_empty():
		aid = ""
		rules = []
		return
	_load(asset)
	if _drafts.has(asset):
		rules = _drafts[asset]
	_kept = rules.hash()
	_render()


## Panel: writes the rules once they changed and are complete.
func keep() -> void:
	if not _panel or aid.is_empty() or rules.hash() == _kept:
		return
	_kept = rules.hash()
	group = AssetActions.definition(aid)
	var wrong := AssetActions.validate(group, rules)
	if wrong.is_empty() and not AssetActions.save(aid, rules.duplicate(true)):
		wrong = I18n.t("Could not save library organization.")
	if wrong.is_empty():
		_drafts.erase(aid)
		group = AssetActions.definition(aid)
		error.text = ""
	else:
		_drafts[aid] = rules
		error.text = I18n.t("Not saved yet: %s") % wrong


## Panel: variants, templates or the dialog of the library changed the rules.
func _on_library() -> void:
	if aid.is_empty() or _drafts.has(aid) or rules.hash() != _kept or AssetActions.definition(aid) == group:
		return
	_load(aid)
	_kept = rules.hash()
	current = clampi(current, 0, maxi(0, rules.size() - 1))
	_render()


func _save(_action: StringName) -> void:
	error.text = AssetActions.validate(group, rules)
	if not error.text.is_empty():
		return
	if AssetActions.definition(aid) != group:
		error.text = I18n.t("This asset changed. Reopen the editor.")
		return
	if AssetActions.save(aid, rules):
		win.queue_free()
	else:
		error.text = I18n.t("Could not save library organization.")


func _templates() -> void:
	var menu := []
	for p: Dictionary in AssetActions.presets():
		menu.append([p.name, "layers", _apply.bind(p)])
	var custom := Library.organizer.records("action_templates")
	if not custom.is_empty():
		menu.append(null)
		for p: Dictionary in custom.values():
			menu.append([p.name, "star", _apply.bind(p)])
		menu.append(null)
		menu.append([I18n.t("Manage templates …"), "settings", _manage_templates])
	UI.context_menu(win, menu)


func _manage_templates() -> void:
	var box := UI.vbox()
	var dialog := UI.dialog(win, I18n.t("Templates"), box)
	var custom := Library.organizer.records("action_templates")
	for id: String in custom:
		var record: Dictionary = custom[id]
		var row := UI.hbox()
		row.add_child(UI.expand(UI.label(record.name)))
		row.add_child(UI.icon_button("trash-2", I18n.t("Delete"), func() -> void:
			UI.confirm(dialog, I18n.t("Delete"), record.name, func() -> void:
				if Library.organizer.put("action_templates", id, {}):
					row.queue_free())))
		box.add_child(row)


func _apply(p: Dictionary) -> void:
	current = rules.size()
	rules.append_array(AssetActions.apply_template(group, p))
	_render()
	error.text = I18n.t("Check variant order and select missing targets or tables before saving.")


func _save_template() -> void:
	error.text = AssetActions.validate(group, rules)
	if rules.is_empty():
		error.text = I18n.t("Add an action first.")
	if not error.text.is_empty():
		return
	var field := UI.line_edit(I18n.t("Template name"), group.name)
	UI.dialog(win, I18n.t("Save as template"), field, func() -> void:
		if not field.text.strip_edges().is_empty():
			Library.organizer.put("action_templates", Store.new_id(), AssetActions.template(field.text.strip_edges(), group, rules)), I18n.t("Save"))


func _add() -> void:
	current = rules.size()
	rules.append(AssetActions.rule(I18n.t("New action")))
	_render()


func _remove() -> void:
	rules.remove_at(current)
	current = maxi(0, current - 1)
	_render()


func _select(i: int) -> void:
	current = i
	_render()


func _render() -> void:
	player.stop()
	UI.clear(nav)
	UI.clear(form)
	error.text = ""
	detail_scroll.scroll_vertical = 0
	if _panel:
		list_scroll.visible = not rules.is_empty()
		list_scroll.custom_minimum_size.y = UI.s(36) * clampi(rules.size(), 1, 4)
	for i in rules.size():
		var a: Dictionary = rules[i]
		var b := UI.button(a.name, "zap" if a.enabled else "eye-off", _select.bind(i), "Flat", a.name)
		b.toggle_mode = true
		b.button_pressed = current == i
		b.clip_text = true
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		nav.add_child(b)
		if current == i:
			_reveal.call_deferred(b)
	if rules.is_empty():
		form.add_child(UI.empty_state("zap", I18n.t("What can this asset do?"), I18n.t("Create an action or start with a template. All copies share these rules. Each placed object keeps its own state."), I18n.t("Templates"), _templates))
		return
	_build(rules[current])


func _reveal(b: Button) -> void:
	if is_instance_valid(b) and is_instance_valid(list_scroll) and list_scroll.is_ancestor_of(b):
		list_scroll.ensure_control_visible(b)


func _variant(a: Dictionary, slot: String, empty: String) -> OptionButton:
	var choices := [[empty, ""]]
	for m: Dictionary in group.items:
		choices.append([m.name, m.id])
	if not choices.any(func(c: Array) -> bool: return c[1] == a[slot]):
		choices.append([I18n.t("Choose variant …"), a[slot]])
	var field := UI.option(choices, a[slot], func(v: String) -> void:
		a[slot] = v
		if a.switch_id != "":
			_render.call_deferred()
		else:
			_preview(a))
	field.fit_to_longest_item = false
	field.clip_text = true
	return field


func _preview(a: Dictionary) -> void:
	UI.clear(preview)
	var start: String = aid if a.from == "" else a.from
	var target: String = start if a.to == "" else a.to
	for id: String in [start, target]:
		preview.add_child(CampaignUi.thumb(id, 74, 66))
		if preview.get_child_count() == 1:
			preview.add_child(UI.icon_rect("arrow-right", 18, AppTheme.MUTED))
	preview.add_child(UI.spacer())
	preview.add_child(UI.button(I18n.t("Test action"), "circle-play", _test.bind(a), "Flat"))


func _test(a: Dictionary) -> void:
	error.text = AssetActions.validate(group, [a])
	if not error.text.is_empty():
		return
	var roll := AssetActions.check_roll(a)
	var target: String = a.to if roll.ok else a.fail
	if target.is_empty():
		target = aid if a.from == "" else a.from
	var box := UI.vbox([CampaignUi.thumb(target, 160, 138), UI.h3(a.name), UI.label(roll.text)])
	if roll.ok:
		for key in ["grant", "note", "sound", "switch_id", "link", "loot"]:
			if a[key] == "":
				continue
			var text: String = a[key]
			if key == "loot":
				text = LootTables.get_table(text).name
			elif key == "sound":
				text = Library.get_item(text).name
			elif key == "switch_id":
				text = AssetDoc.switch_label(Library.load_doc(target), text) + " · " + _link_name(a.switch_op)
			elif key == "link":
				text = _link_name(text)
			box.add_child(UI.muted("%s · %s" % [_effect_name(key), text], true))
	box.add_child(UI.muted(I18n.t("Preview only. Keys are assumed available. No effects are applied."), true))
	UI.dialog(win, I18n.t("Test action"), box)


func _build(a: Dictionary) -> void:
	var title := UI.line_edit(I18n.t("Action name"), a.name, func(t: String) -> void:
		a.name = t.strip_edges()
		nav.get_child(current).text = t)
	form.add_child(UI.hbox([UI.expand(title, true, false), UI.check(I18n.t("Active"), a.enabled, func(v: bool) -> void:
		a.enabled = v
		nav.get_child(current).icon = UI.icon("zap" if v else "eye-off")), UI.icon_button("trash-2", I18n.t("Delete action"), _remove)]))
	var start := _variant(a, "from", I18n.t("Any variant"))
	var target := _variant(a, "to", I18n.t("Unchanged"))
	if not _panel or group.items.size() > 1:
		form.add_child(UI.hbox([UI.expand(UI.section(I18n.t("Available for"), start)), UI.expand(UI.section(I18n.t("On success"), target))]))
	preview = UI.hbox()
	_preview(a)
	form.add_child(preview)
	form.add_child(UI.sep())
	var check := UI.check(I18n.t("D20 check"), int(a.dc) > 0, func(v: bool) -> void:
		a.dc = 14 if v else 0
		a.fail = ""
		_render())
	form.add_child(UI.flow([check, UI.check(I18n.t("Once per object"), a.once, func(v: bool) -> void: a.once = v)], 10))
	if int(a.dc) > 0:
		form.add_child(UI.hbox([UI.label(I18n.t("DC")), UI.spin(1, 99, 1, a.dc, func(v: float) -> void: a.dc = int(v)),
			UI.label(I18n.t("Bonus")), UI.spin(-50, 50, 1, a.bonus, func(v: float) -> void: a.bonus = int(v))]))
		form.add_child(UI.form_row(I18n.t("On failure"), _variant(a, "fail", I18n.t("Unchanged"))))
	form.add_child(UI.form_row(I18n.t("Required key"), UI.line_edit(I18n.t("Optional"), a.require, func(t: String) -> void: a.require = t.strip_edges())))
	form.add_child(UI.sep())
	var add := UI.button(I18n.t("Add effect##asset"), "plus", _add_effect.bind(a), "Flat")
	form.add_child(UI.hbox([UI.h3(I18n.t("Effects")), UI.spacer(), add]))
	for key: String in ["grant", "loot", "sound", "switch_id", "link", "note"]:
		if a.get(key, "") != "" or a.has("_" + key):
			_effect(a, key)


func _effect_name(key: String) -> String:
	match key:
		"grant": return I18n.t("Give key")
		"loot": return I18n.t("Loot table")
		"sound": return I18n.t("Sound effect")
		"switch_id": return I18n.t("Asset switch")
		"link": return I18n.t("Linked targets")
	return I18n.t("GM note")


func _add_effect(a: Dictionary) -> void:
	var menu := []
	for key: String in ["grant", "loot", "sound", "switch_id", "link", "note"]:
		if key == "switch_id" and group.items.size() > 0 and Library.get_item(aid).get("kind") != "composite":
			continue
		if a[key] == "" and not a.has("_" + key):
			menu.append([_effect_name(key), "plus", _insert.bind(a, key)])
	if not menu.is_empty():
		UI.context_menu(win, menu)
	else:
		error.text = I18n.t("All available effects have been added.")


func _insert(a: Dictionary, key: String) -> void:
	match key:
		"sound": _sound(a)
		"loot": a.loot = "?"
		"switch_id": a.switch_id = "?"
		"link": a.link = "toggle"
		_: a["_" + key] = true
	_render()
	detail_scroll.set_deferred("scroll_vertical", 9999)


func _listen(a: Dictionary) -> void:
	if player.playing:
		player.stop()
		return
	player.stream = Library.get_audio(a.sound)
	if player.stream != null:
		player.play()
	else:
		error.text = I18n.t("Missing sound for “%s”.") % a.name


func _sound(a: Dictionary) -> void:
	AssetPicker.pick(win, {"kind": "sound"}, func(item: Dictionary) -> void:
		a.sound = item.id
		_render())


func _link_name(op: String) -> String:
	match op:
		"on": return I18n.t("Open / turn on")
		"off": return I18n.t("Close / turn off")
	return I18n.t("Toggle")


func _effect(a: Dictionary, key: String) -> void:
	var field: Control
	var hint := ""
	match key:
		"loot":
			var choices := []
			for table: Dictionary in LootTables.list():
				choices.append([table.name, table.id])
			if LootTables.get_table(a.loot).is_empty():
				choices.push_front([I18n.t("Choose table …"), a.loot])
			var select := UI.option(choices, a.loot, func(v: String) -> void:
				if a.loot == "?" and v != "?":
					for other: Dictionary in rules:
						if other.loot == "?":
							other.loot = v
				a.loot = v)
			select.fit_to_longest_item = false
			select.clip_text = true
			field = UI.hbox([UI.expand(select), UI.icon_button("pencil", I18n.t("Loot tables"), _tables.bind(a))])
			hint = I18n.t("Rolled once per object and table, even when reopened.")
		"sound":
			var pick := UI.button(Library.get_item(a.sound).get("name", I18n.t("Missing file")), "volume-2", _sound.bind(a))
			pick.clip_text = true
			field = UI.hbox([UI.expand(pick), UI.icon_button("circle-play", I18n.t("Preview sound"), _listen.bind(a))])
		"switch_id":
			var target: String = a.to if a.to != "" else (a.from if a.from != "" else aid)
			var opts := []
			for sw: Dictionary in AssetActions.switches(target):
				opts.append([I18n.t("Light") if sw.implicit else sw.label, sw.id])
			if not opts.any(func(o: Array) -> bool: return o[1] == a.switch_id):
				opts.push_front([I18n.t("Choose switch …"), a.switch_id])
			var select := UI.option(opts, a.switch_id, func(v: String) -> void: a.switch_id = v)
			select.clip_text = true
			select.fit_to_longest_item = false
			field = UI.hbox([UI.expand(select), UI.option([[I18n.t("On"), "on"], [I18n.t("Off"), "off"], [I18n.t("Toggle"), "toggle"]], a.switch_op, func(v: String) -> void: a.switch_op = v)])
			if opts.size() == 1 and a.switch_id == "?":
				hint = I18n.t("Add a switch to the target asset first.")
		"link":
			var ops := []
			for op: String in ["toggle", "on", "off"]:
				ops.append([_link_name(op), op])
			field = UI.option(ops, a.link, func(v: String) -> void: a.link = v)
			hint = I18n.t("Connect doors and lights on the map after placement.")
		_:
			field = UI.line_edit(_effect_name(key), a[key], func(t: String) -> void: a[key] = t.strip_edges())
	var remove := UI.icon_button("x", I18n.t("Remove effect##asset"), func() -> void:
		a[key] = ""
		a.erase("_" + key)
		_render())
	form.add_child(UI.form_row(_effect_name(key), UI.hbox([UI.expand(field), remove])))
	if not hint.is_empty():
		form.add_child(UI.muted(hint, true))


func _tables(a: Dictionary) -> void:
	var panel := LootTablesPanel.new()
	var dialog := UI.dialog(win, I18n.t("Loot tables"), panel, Callable(), I18n.t("Close"), 880, 550)
	panel.select_table(a.loot)
	dialog.tree_exited.connect(func() -> void:
		if is_instance_valid(win):
			_render.call_deferred())
