class_name SePropsState
extends SePropsBase
## An item of the MAP selected in the scene editor (preview SeAuswahlAsset, "Brückenlaterne"): "From the map – only the
## state can change". The STATE IN THIS SCENE (start value of doors, lights, sound sources, object switches, areas) is
## editable; every other value is shown read-only with a lock and "Edit in the map editor ↗". Triggers of the scene that
## switch this item are listed.


func build() -> void:
	var it := item()
	if it.is_empty():
		return
	var bl := UI.label(I18n.t("From the map – only the state can change"), "")
	bl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var badge := UI.panel(UI.margin(UI.vbox([
		UI.hbox([UI.icon_rect("lock", 14, SeTool.COL_STATE), bl], 6),
	], 2), 0, 10, 6), "Inset")
	badge.name = "FromMapBadge"
	add_child(badge)
	note(self, I18n.tf("It stands on the map “%s” and is there in every scene of it.", [ed.scene.base_name()]))
	# ---- state in this scene
	var head := UI.label(I18n.t("State in this scene").to_upper(), "Small")
	head.add_theme_color_override("font_color", AppTheme.MUTED)
	add_child(head)
	var st := UI.vbox([], 6)
	st.name = "StateRows"
	add_child(st)
	_state_rows(st, it)
	var back := UI.button(I18n.t("Like in the map"), "undo-2", func() -> void: ed.reset_item_state(kind, id), "Flat",
		I18n.t("The start state of the map again"))
	back.name = "LikeInMap"
	st.add_child(back)
	_refreshers.append(func() -> void: back.disabled = ed.origin_of(kind, id) != "changed")
	back.disabled = ed.origin_of(kind, id) != "changed"
	_triggers(self)
	# ---- the map's values (read-only)
	var ro := UI.vbox([], 4)
	ro.name = "MapValues"
	var rh := UI.hbox([UI.label(_ro_title().to_upper(), "Small")], 6)
	(rh.get_child(0) as Label).add_theme_color_override("font_color", AppTheme.MUTED)
	(rh.get_child(0) as Label).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var edit := UI.button(I18n.t("Edit in the map editor ↗"), "", func() -> void: ed.edit_map(), "Flat")
	edit.name = "EditInMapEditor"
	rh.add_child(edit)
	ro.add_child(rh)
	_ro_values(ro, it)
	add_child(ro)


func _ro_title() -> String:
	match kind:
		"light":
			return I18n.t("Light##noun")
		"sound":
			return I18n.t("Sound source")
		"wall":
			return I18n.t("Door")
		"region":
			return I18n.t("Area##tool")
		"object":
			return I18n.t("Object")
		"note":
			return I18n.t("Note pin")
	return EdOps.kind_label(kind)


## The editable start state of the item.
func _state_rows(box: VBoxContainer, it: Dictionary) -> void:
	match kind:
		"wall":
			if int(it.get("door", 0)) == Model.DOOR_NONE:
				note(box, I18n.t("A wall has no state of its own."))
				return
			_seg(box, I18n.t("At the start"), "door_state", [[I18n.t("Closed##door"), 0], [I18n.t("Open##door"), 1], [I18n.t("Locked##door"), 2]])
		"light":
			_seg(box, I18n.t("At the start"), "enabled", [[I18n.t("On"), true], [I18n.t("Off"), false]])
			var fl := UI.check(I18n.t("No flicker in this scene"), bool(it.get("anim_off", false)), func(on: bool) -> void: ed.set_item_state(kind, id, "anim_off", on))
			fl.name = "State_anim_off"
			box.add_child(fl)
			_refreshers.append(func() -> void: fl.set_pressed_no_signal(bool(item().get("anim_off", false))))
		"sound":
			_seg(box, I18n.t("At the start"), "enabled", [[I18n.t("On"), true], [I18n.t("Off"), false]])
		"region":
			_seg(box, I18n.t("At the start"), "revealed", [[I18n.t("Revealed"), true], [I18n.t("Hidden"), false]])
		"roof":
			_seg(box, I18n.t("At the start"), "hidden", [[I18n.t("Shown"), false], [I18n.t("Hidden"), true]])
		"object":
			var sw: Dictionary = it.get("switches", {}) if it.get("switches") is Dictionary else {}
			var acts := ed.map_actions("object", id).filter(func(a: Dictionary) -> bool: return str(a["id"]).begins_with("switch_"))
			if acts.is_empty():
				note(box, I18n.t("This object has no switches – nothing changes in a scene."))
			for a: Dictionary in acts:
				var aid := str(a["id"])
				var b := UI.button(str(a["text"]), str(a.get("icon", "")), func() -> void: ed.run_map_action("object", id, aid), "")
				box.add_child(b)
			if not sw.is_empty():
				note(box, I18n.t("Switches changed in this scene."))
		_:
			note(box, I18n.t("This item has no state that a scene could change."))


## A segmented control (chips) for one state field.
func _seg(box: VBoxContainer, label: String, field: String, items: Array) -> void:
	var group := ButtonGroup.new()
	var flow := UI.flow([], 4)
	flow.name = "State_" + field
	var buttons: Array[Button] = []
	for it2: Array in items:
		var b := UI.chip(str(it2[0]))
		b.button_group = group
		var value: Variant = it2[1]
		b.pressed.connect(func() -> void: ed.set_item_state(kind, id, field, value))
		buttons.append(b)
		flow.add_child(b)
	var upd := func() -> void:
		var v: Variant = item().get(field, _default(field))
		for i in items.size():
			buttons[i].set_pressed_no_signal(MapOverlay.same(items[i][1], v) or (items[i][1] is int and (v is float or v is int) and int(v) == int(items[i][1])))
	upd.call()
	_refreshers.append(upd)
	box.add_child(UI.form_row(label, flow, 110.0))


static func _default(field: String) -> Variant:
	match field:
		"enabled":
			return true
		"door_state":
			return 0
	return false


## Triggers of the scene that switch this item (light / door effects) — with a jump into the flow.
func _triggers(box: Control) -> void:
	var trig: Array = ed.record().get("triggers", [])
	var hits: Array = []
	for t: Variant in trig:
		if not (t is Dictionary):
			continue
		for fx: Variant in (t as Dictionary).get("then", []):
			if fx is Dictionary and ((kind == "light" and str((fx as Dictionary).get("light_id", "")) == id) or (kind == "wall" and str((fx as Dictionary).get("door_id", "")) == id) \
					or (kind == "sound" and str((fx as Dictionary).get("map_sound_id", "")) == id) or (kind == "region" and str((fx as Dictionary).get("area_id", "")) == id)):
				hits.append(t)
				break
		if kind == "region" and not hits.has(t) and not SceneFlow.triggers_of_area([t], id).is_empty():
			hits.append(t)
	if hits.is_empty():
		return
	var v := UI.vbox([], 4)
	v.name = "Triggers"
	for t: Dictionary in hits:
		var b := UI.button(I18n.tf("Changes through the trigger “%s”", [str(t.get("name", ""))]), "zap", func() -> void: ed.set_tool("flow"), "Chip")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		v.add_child(b)
	box.add_child(v)


## The map's values of the item, read-only.
func _ro_values(box: VBoxContainer, it: Dictionary) -> void:
	var cell := maxf(1.0, ed.view.get_cell_px())
	var ft := Store.f(ed.doc["grid"].get("units_per_cell", 5.0), 5.0)
	var unit := str(ed.doc["grid"].get("unit", "ft"))
	match kind:
		"light":
			ro_row(box, I18n.t("Brightness"), I18n.tf("bright %s %s / dim %s %s", [EdOps.num(Store.f(it.get("bright", 0)) * ft, 0.5), unit, EdOps.num(Store.f(it.get("dim", 0)) * ft, 0.5), unit]))
			ro_row(box, I18n.t("Colour"), str(it.get("color", "")))
			var an: Dictionary = it.get("anim", {}) if it.get("anim") is Dictionary else {}
			ro_row(box, I18n.t("Animation"), _anim_label(str(an.get("type", "none"))))
		"sound":
			ro_row(box, I18n.t("Sound file"), str(Library.get_item(str(it.get("asset_id", ""))).get("name", "—")))
			ro_row(box, I18n.t("Radius"), "%s %s" % [EdOps.num(Store.f(it.get("radius", 0)) * ft, 0.5), unit])
			ro_row(box, I18n.t("Volume"), "%d %%" % roundi(Store.f(it.get("volume", 1.0), 1.0) * 100.0))
		"wall":
			ro_row(box, I18n.t("Kind"), I18n.t("Secret door") if int(it.get("door", 0)) == Model.DOOR_SECRET else I18n.t("Door"))
		"region":
			ro_row(box, I18n.t("Name"), str(it.get("name", "")))
			ro_row(box, I18n.t("Corners"), str(EdOps.pts(it).size()))
		"object":
			var b := ed.view.item_bounds("object", id)
			ro_row(box, I18n.t("Size"), I18n.tf("%s × %s cells", [EdOps.num(b.size.x / cell, 0.1), EdOps.num(b.size.y / cell, 0.1)]))
			ro_row(box, I18n.t("Rotation"), "%d°" % roundi(Store.f(it.get("rotation", 0))))
			ro_row(box, I18n.t("Visible to the players"), I18n.t("no") if bool(it.get("gm_only", false)) else I18n.t("yes"))
		"note":
			ro_row(box, I18n.t("Title"), str(it.get("title", "")))
	ro_row(box, I18n.t("Position"), cell_text())


static func _anim_label(t: String) -> String:
	for a: Array in EdForms.ANIM_ITEMS:
		if str(a[1]) == t:
			return I18n.t(str(a[0]))
	return t
