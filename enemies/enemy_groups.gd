class_name EnemyGroups
extends VBoxContainer
## The saved groups of enemies as a list: faces, name, how many, how hard. A click takes one onto the card below, dragging
## puts it on the map. The menu renames, copies and deletes.
##   EnemyGroups.new().setup(campaign_id, chosen_id).picked.connect(func(id): …)

signal picked(id: String)

const FACE := 26.0
const FACES := 4

var campaign_id := ""
var chosen := ""
var _box: VBoxContainer


func setup(cid: String, id := "") -> EnemyGroups:
	campaign_id = cid
	chosen = id
	name = "SavedGroups"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_box = UI.vbox([], 4)
	add_child(UI.scroll(_box))
	fill()
	return self


func fill() -> void:
	UI.clear(_box)
	var gs := EnemyDB.groups()
	gs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	if gs.is_empty():
		_box.add_child(UI.empty_state("users", I18n.t("No saved groups yet"), I18n.t("In the bestiary the small “+” on an enemy collects a group. The disk on its card saves it.")))
	for g in gs:
		_box.add_child(_row(g))


func _row(g: Dictionary) -> Control:
	var id := str(g["id"])
	var list := EnemyDB.members_of(g)
	var pick := EnemyPick.new()
	pick.mix = list
	pick.collecting = true
	pick.title = str(g["name"])
	var faces := UI.hbox([], -8)
	for m in list.slice(0, FACES):
		faces.add_child(FigureFace.of(EnemyPick.look_of(str(m["ref"]))["face"], FACE))
	faces.custom_minimum_size.x = UI.s((FACE - 8) * FACES + 8)
	var title := EnemyPickCard._line(pick.title)
	var parts := PackedStringArray()
	for m in list:
		parts.append("%s%s" % ["%d × " % int(m["count"]) if int(m["count"]) > 1 else "", EnemyPick.name_of(str(m["ref"]))])
	var sub := EnemyPickCard._line(", ".join(parts) if not list.is_empty() else I18n.t("Nobody in it (any more)"), "Small", AppTheme.MUTED)
	var col := UI.vbox([title, sub], 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var r := SceneFigures.challenge(pick.entries(), campaign_id) if not list.is_empty() else {}
	var hard := EnemyPickCard._free("", AppTheme.MUTED)
	if bool(r.get("rateable", false)):
		hard = EnemyPickCard._free(str(r["label_text"]), AppTheme.ink(SceneFigures.tone_color(int(r["tone"])), 0.1))
	elif not r.is_empty():
		hard.text = str(r["xp_text"])
	var menu := UI.icon_button("ellipsis", I18n.t("Rename, copy, delete"), func() -> void: _menu(g), 16)
	menu.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var b := Button.new()
	b.name = "Pack_" + id
	b.theme_type_variation = "Nav"
	b.toggle_mode = true
	b.button_pressed = id == chosen
	b.focus_mode = Control.FOCUS_NONE
	b.disabled = list.is_empty()
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = "%s\n%s" % [pick.title, sub.text]
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.pressed.connect(func() -> void:
		chosen = id
		picked.emit(id))
	b.set_drag_forwarding(func(_at: Vector2) -> Variant:
		if list.is_empty():
			return null
		DragCard.put(b, pick.title, "users", pick.total())
		return pick.drag_data(), Callable(), Callable())
	var row := UI.hbox([faces, col, hard, menu], 8)
	for c: Control in [row, faces, col, title, sub, hard]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(UI.margin(row, 0, 8, 4)))
	(b.get_child(0) as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.custom_minimum_size.y = UI.s(48)
	return b


func _menu(g: Dictionary) -> void:
	var id := str(g["id"])
	UI.context_menu(self, [
		[I18n.t("Rename …"), "pencil", func() -> void:
			UI.prompt(self, I18n.t("Name of the group"), I18n.t("Name:"), str(g["name"]), func(t: String) -> void:
				if not t.strip_edges().is_empty():
					EnemyDB.rename_group(id, t.strip_edges())
					fill())],
		[I18n.t("Copy##make"), "copy", func() -> void:
			EnemyDB.save_group("", I18n.t("%s (copy)") % str(g["name"]), EnemyDB.members_of(g))
			fill()],
		[I18n.t("Delete"), "trash-2", func() -> void:
			var keep := EnemyDB.members_of(g)
			EnemyDB.delete_group(id)
			fill()
			App.offer(I18n.t("“%s” is deleted.") % str(g["name"]), I18n.t("Undo"), func() -> void:
				EnemyDB.save_group("", str(g["name"]), keep)
				if is_instance_valid(self):
					fill())]])
