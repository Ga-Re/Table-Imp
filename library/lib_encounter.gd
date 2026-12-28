class_name LibEncounter
extends Control
## Offsets are measured in grid cells. A stamp copies the arrangement into a single history step.
var data: Dictionary
var selected := 0
var dragging := false
var thumbs := {}
var rows: VBoxContainer
var win: AcceptDialog


static func ready_set(d: Dictionary) -> bool:
	if d.get("items", []).is_empty():
		return false
	for m: Dictionary in d.items:
		if Library.get_item(m.id).get("kind") not in ["image", "composite"]:
			return false
	return true


static func positions(d: Dictionary, p: Vector2, cell: float, angle: float) -> Array:
	var result := []
	for m: Dictionary in d.items:
		result.append(p + Vector2(m.x, m.y).rotated(deg_to_rad(angle)) * cell)
	return result


static func stamp(ed: MapEditorView, d: Dictionary, p: Vector2, angle: float) -> String:
	if not ready_set(d):
		App.toast(I18n.t("Missing file"))
		return ""
	var deg := angle if is_finite(angle) else 0.0
	var spots := positions(d, p, ed.view.get_cell_px(), deg)
	var entries := []
	for i in d.items.size():
		var m: Dictionary = d.items[i]
		var obj := ed.assets.new_object(Library.get_item(m.id), spots[i], "prop")
		obj.pos = Store.arr(spots[i])
		obj.rotation += deg
		obj.gm_only = m.hidden or obj.gm_only
		entries.append({"kind": "object", "item": obj})
	ed.add_items(d.name, entries, false)
	return entries[0].item.id


static func browse(host: Node, arm := Callable(), tray := Callable()) -> void:
	var list := UI.vbox()
	var box := UI.vbox([UI.button(I18n.t("New set"), "plus", func() -> void: edit(list, [])), UI.scroll(list)])
	var popup := UI.dialog(host, I18n.t("Encounter sets"), box, Callable(), I18n.t("Close"), 520, 360)
	App.workspace_leaving.connect(popup.queue_free)
	var update := func(_section: String) -> void:
		if not is_instance_valid(list):
			return
		UI.clear(list)
		for d: Dictionary in Library.organizer.records("sets").values():
			var line := UI.hbox([CampaignUi.thumb(d.items.front().id, 48, 40), UI.expand(UI.label(d.name), true, false)])
			line.add_child(UI.icon_button("pencil", I18n.t("Edit"), edit.bind(list, [], d)))
			if tray.is_valid():
				line.add_child(UI.icon_button("list-plus", I18n.t("Session tray"), tray.bind([d.id])))
			if arm.is_valid():
				var btn := UI.button(I18n.t("Place"), "plus", func() -> void:
					popup.queue_free()
					arm.call(d))
				btn.disabled = not ready_set(d)
				line.add_child(btn)
			line.add_child(UI.icon_button("trash-2", I18n.t("Delete"), func() -> void:
				UI.confirm(list, I18n.t("Delete"), d.name, Library.organizer.put.bind("sets", d.id, {}))))
			list.add_child(line)
	Library.organizer.changed.connect(update)
	popup.tree_exiting.connect(func() -> void: Library.organizer.changed.disconnect(update))
	update.call("sets")


static func edit(host: Node, ids: Array, existing := {}) -> void:
	var canvas := LibEncounter.new()
	canvas.data = existing.duplicate(true) if not existing.is_empty() else {"id": Store.new_id(), "name": "", "items": []}
	for id: String in ids:
		canvas._append(id)
	canvas.rows = UI.vbox()
	canvas.custom_minimum_size = UI.sv(360, 312)
	canvas.focus_mode = Control.FOCUS_ALL
	canvas.tooltip_text = I18n.t("Drag or use the arrow keys to arrange objects.")
	var title := UI.line_edit(I18n.t("Set name"), canvas.data.name, func(t: String) -> void: canvas.data.name = t.strip_edges())
	var sc := UI.scroll(canvas.rows)
	sc.custom_minimum_size = UI.sv(250, 300)
	var add := UI.button(I18n.t("Add object"), "plus", func() -> void:
		AssetPicker.pick(canvas, {"kind": ["image", "composite"]}, func(item: Dictionary) -> void:
			canvas._append(item.id)
			canvas._refresh()))
	canvas.win = UI.dialog(host, I18n.t("Encounter sets"), UI.vbox([title, UI.hbox([canvas, sc]), add]), Callable(), I18n.t("Cancel"), 680)
	App.workspace_leaving.connect(canvas.win.queue_free)
	canvas.win.add_button(I18n.t("Save"), true, "save")
	canvas.win.custom_action.connect(canvas._save)
	canvas._refresh()


func _save(_action: StringName) -> void:
	if data.name.is_empty() or not ready_set(data):
		App.toast(I18n.t("Enter a name and choose available objects."))
	elif Library.organizer.put("sets", data.id, data):
		win.queue_free()


func _append(id: String) -> void:
	selected = data.items.size()
	@warning_ignore("integer_division")
	data.items.append({"id": id, "x": (selected + 2) % 5 - 2, "y": ((selected + 2) / 5 + 2) % 5 - 2, "hidden": false})


func _refresh() -> void:
	UI.clear(rows)
	for i in data.items.size():
		var m: Dictionary = data.items[i]
		if not thumbs.has(m.id):
			thumbs[m.id] = null
			Library.request_thumbnail(m.id, _thumb.bind(m.id))
		var b := UI.button(Library.get_item(m.id).get("name", I18n.t("Missing file")), "", _select.bind(i), "Flat")
		b.clip_text = true
		b.toggle_mode = true
		b.button_pressed = selected == i
		var hide := UI.icon_button("eye-off" if m.hidden else "eye", I18n.t("Hidden from the players (GM only)"), func() -> void:
			m.hidden = not m.hidden
			_refresh())
		var copy := UI.icon_button("copy", I18n.t("Duplicate"), func() -> void:
			_append(m.id)
			data.items.back().hidden = m.hidden
			_refresh())
		var remove := UI.icon_button("x", I18n.t("Remove"), func() -> void:
			data.items.remove_at(i)
			_select(clampi(selected, 0, data.items.size() - 1)))
		rows.add_child(UI.hbox([UI.expand(b, true, false), hide, copy, remove], 2))
	queue_redraw()


func _thumb(tex: Texture2D, id: String) -> void:
	thumbs[id] = tex
	queue_redraw()


func _select(i: int) -> void:
	selected = i
	grab_focus()
	_refresh()


func _draw() -> void:
	var step := UI.s(32)
	for i in range(-5, 6):
		for j in range(-4, 5):
			draw_rect(Rect2(size / 2 + Vector2(i - 0.5, j - 0.5) * step, Vector2.ONE * step), Color(AppTheme.MUTED, 0.25), false)
	var spots := positions(data, size / 2, step, 0.0)
	for i in spots.size():
		var m: Dictionary = data.items[i]
		var r := Rect2(spots[i] - Vector2.ONE * step * 0.5, Vector2.ONE * step)
		if thumbs.get(m.id) != null:
			draw_texture_rect(thumbs[m.id], r, false, Color(Color.WHITE, 0.4 if m.hidden else 1.0))
		if selected == i:
			draw_rect(r, AppTheme.ACCENT, false, UI.s(2))


func _gui_input(e: InputEvent) -> void:
	if data.items.is_empty():
		return
	var step := UI.s(32)
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		dragging = false
		if e.pressed:
			var spots := positions(data, size / 2, step, 0.0)
			for i in range(spots.size() - 1, -1, -1):
				if e.position.distance_to(spots[i]) < step * 0.65:
					dragging = true
					_select(i)
					break
	var m: Dictionary = data.items[selected]
	var p := Vector2(m.x, m.y)
	if e is InputEventMouseMotion and dragging:
		p = ((e.position - size / 2) / step).snapped(Vector2.ONE * 0.5)
	elif e is InputEventKey and e.pressed and e.keycode in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		p += {KEY_LEFT: Vector2.LEFT, KEY_RIGHT: Vector2.RIGHT, KEY_UP: Vector2.UP, KEY_DOWN: Vector2.DOWN}[e.keycode]
	else:
		return
	m.x = clampf(p.x, -5, 5)
	m.y = clampf(p.y, -4, 4)
	accept_event()
	queue_redraw()
## A preview only in the GM overlay. Rotate the container about the stamp origin.
static func ghost(ed: MapEditorView, d: Dictionary, p: Vector2) -> MapObject:
	var root := MapObject.new()
	root.position = p
	ed.view.overlay.add_child(root)
	ed.view.overlay.move_child(root, 0)
	var cell := ed.view.get_cell_px()
	var spots := positions(d, Vector2.ZERO, cell, 0)
	for i in spots.size():
		var m: Dictionary = d.items[i]
		var item := Library.get_item(m.id)
		if item.is_empty():
			continue
		var obj := ed.assets.new_object(item, p, "prop")
		obj.pos = Store.arr(spots[i])
		obj.opacity = 0.35 if m.hidden else 0.65
		obj.blocks_light = false
		obj.gm_only = false
		var part := MapObject.new()
		root.add_child(part)
		part.setup(obj, cell)
		if part.composite != null:
			for light in part.composite.lights:
				light.set_forced_off(true)
	return root
