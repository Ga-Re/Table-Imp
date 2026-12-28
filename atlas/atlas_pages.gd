class_name AtlasPages
extends RefCounted
## Two pages of the side card of the world maps: "Map" (name, picture, scale, look of the pins, picture of the party) and
## "Veil over unexplored land". Every control saves at once (a slider when it is let go); slider moves are one undo step (tag).


static func _title(panel: AtlasPanel, text: String, icon_name: String) -> Control:
	return UI.hbox([UI.icon_button("chevron-left", I18n.t("Back to the list"), func() -> void: panel.set_mode("select")), UI.icon_rect(icon_name, 18, AppTheme.ACCENT), UI.h3(text)], 6)


static func _slider(panel: AtlasPanel, value: float, from: float, to: float, step: float, on_value: Callable) -> HSlider:
	var s := UI.slider(from, to, step, value, func(v: float) -> void:
		on_value.call(v)
		panel.canvas.queue_redraw())
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.drag_started.connect(panel.hold_saving)
	s.drag_ended.connect(func(_changed: bool) -> void: panel.save_held())
	s.tree_exiting.connect(func() -> void:       # the card is built anew or closed in the middle of it
		if is_instance_valid(panel):
			panel.save_held())
	return s

# ================================================================ map

static func locked_note() -> Control:
	return UI.hbox([UI.icon_rect("lock", 15, AppTheme.MUTED), UI.expand(UI.muted(I18n.t("Protected in the settings of the world"), true), true, false)], 6)


static func map(panel: AtlasPanel, box: VBoxContainer) -> void:
	var m := Atlas.get_map(panel.cid, panel.canvas.map_id)
	if m.is_empty():
		return
	box.add_child(_title(panel, I18n.t("Map"), "sliders-horizontal"))
	if WorldPrefs.locked_for(panel.cid):
		box.add_child(locked_note())
		if not panel.of_world():
			_for_players(panel, box, m)
		return
	box.add_child(UI.form_row(I18n.t("Name"), UI.expand(UI.line_edit(I18n.t("Name"), str(m["name"]), func(t: String) -> void:
		m["name"] = t
		panel.save_quiet("map_name")), true, false), 70))
	var one := bool(WorldPrefs.of(panel.cid, "map_look")["one"])      # the sizes apply to every map of the world
	var world := UI.button(I18n.t("Names, sizes and zoom of all maps …"), "globe", func() -> void:
		App.navigate("world", {"world_id": WorldPrefs.world_for(panel.cid), "tab": "settings", "group": "mapview"}), "Flat")
	world.name = "WorldLook"
	AtlasTray._flat(world)
	box.add_child(UI.section(I18n.t("Pins and names"), UI.vbox([
		null if one else UI.form_row(I18n.t("Pins"), _slider(panel, Store.f(m["pins"], 1.0), 0.4, 3.0, 0.05, func(v: float) -> void:
			m["pins"] = v
			panel.save_quiet("pins")), 70),
		null if one else UI.form_row(I18n.t("Names##atlas"), _slider(panel, Store.f(m["labels"], 1.0), 0.4, 3.0, 0.05, func(v: float) -> void:
			m["labels"] = v
			panel.save_quiet("labels")), 70),
		null if panel.of_world() else UI.toggle(I18n.t("Names on the player display"), bool(m["tv_names"]), func(on: bool) -> void:
			m["tv_names"] = on
			panel.save_quiet()), world].filter(func(c: Variant) -> bool: return c != null), 6)))
	if not panel.of_world():                 # each campaign has these for itself
		_for_players(panel, box, m)
	_scale_and_file(panel, box, m)


static func _for_players(panel: AtlasPanel, box: VBoxContainer, m: Dictionary) -> void:
	var cid := panel.cid
	var forced := str(WorldPrefs.of(cid, "players")["maps"])
	var open := UI.toggle(I18n.t("Players can open this map"), bool(m["phones"]) if forced.is_empty() else forced == "on", func(on: bool) -> void:
		m["phones"] = on
		Atlas.save(cid))
	open.disabled = not forced.is_empty()
	open.tooltip_text = "" if forced.is_empty() else I18n.t("The settings of the world decide this.")
	box.add_child(UI.section(I18n.t("Phones of the players"), UI.vbox([
		open,
		UI.muted(I18n.t("They see known places, rumours and the explored land, also while the TV shows something else.") if Remote.is_running() else I18n.t("Phones are connected under Play → TV → “Remote & player devices”."), true)], 4)))
	var party := str(Atlas.state(cid)["party_asset"])
	box.add_child(UI.section(I18n.t("Picture of the party"), _picture(panel, party, I18n.t("Choose a picture for the party"), func(asset: String) -> void:
		Atlas.state(cid)["party_asset"] = asset
		Atlas.save(cid))))


static func _scale_and_file(panel: AtlasPanel, box: VBoxContainer, m: Dictionary) -> void:
	var cid := panel.cid
	var id := str(m["id"])
	var scale := UI.muted(I18n.t("The whole width is %s %s.") % [MapGeo.format_distance(Store.f(m["per_width"]), ""), m["unit"]] if Atlas.has_scale(m) else I18n.t("No scale yet: ways and travel times cannot be measured."), true)
	box.add_child(UI.section(I18n.t("Scale##map"), UI.vbox([scale, UI.button(I18n.t("Set scale …"), "ruler", panel.set_mode.bind("scale"))], 6)))
	box.add_child(UI.sep())
	var replaced := func(it: Dictionary) -> void:
		if not it.is_empty():
			Atlas.set_map_asset(cid, id, str(it["id"]))
	box.add_child(UI.flow([
		AssetPicker.drop_on(UI.button(I18n.t("Replace picture …"), "image", func() -> void: AssetPicker.pick_map(panel, replaced, I18n.t("Replace picture"))),
			{"kind": "map"}, replaced),
		UI.button(I18n.t("Remove map …"), "trash-2", func() -> void:
			UI.confirm(panel, I18n.t("Remove map"), I18n.t("Remove “%s” with its %d places? The scenes and notes themselves stay.") % [m["name"], Atlas.places_of(cid, id).size()] + Atlas.shared_note(cid),
				func() -> void:
					panel.set_mode("select")
					Atlas.remove_map(cid, id), I18n.t("Remove"))),
	], 6))


## A small picture with "choose" and "remove" (places, party). picked.call(library id or "").
static func _picture(panel: AtlasPanel, asset: String, title: String, picked: Callable) -> Control:
	var row := UI.hbox([], 8)
	if not asset.is_empty():
		var thumb := TextureRect.new()
		thumb.custom_minimum_size = UI.sv(40, 40)
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		thumb.tooltip_text = str(Library.get_item(asset).get("name", ""))
		Library.request_thumbnail(asset, func(tex: Variant) -> void:
			if is_instance_valid(thumb) and tex is Texture2D:
				thumb.texture = tex, 128)
		LibHover.attach(thumb, func(_at: Vector2) -> Variant: return asset)
		row.add_child(thumb)
	var filter := {"kind": ["image", "creature", "object"]}
	var chosen := func(it: Dictionary) -> void:
		if not it.is_empty() and is_instance_valid(panel):
			picked.call(str(it["id"]))
	row.add_child(UI.button(I18n.t("Own picture …"), "image", func() -> void: AssetPicker.pick(panel, filter, chosen, title), "Flat"))
	AssetPicker.drop_on(row, filter, chosen)
	if not asset.is_empty():
		row.add_child(UI.icon_button("x", I18n.t("Use the symbol again"), func() -> void: picked.call(""), 15))
	return row

# ================================================================ veil

## How far the party sees on its way, with the real distance.
static func sight_row(panel: AtlasPanel, m: Dictionary, label_width: float) -> Control:
	var v := AtlasVeil.of(m)
	var far := UI.label("", "Small")
	far.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	far.custom_minimum_size.x = UI.s(62)
	far.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var tell := func() -> void:
		var s := AtlasVeil.sight(m)
		far.text = WorldPrefs.distance_text(panel.cid, s * Store.f(m["per_width"]), str(m["unit"])) if Atlas.has_scale(m) else "%s %%" % Atlas.num(s * 100.0)
	var slider := _slider(panel, log(AtlasVeil.sight(m)), log(0.002), log(0.2), 0.01, func(x: float) -> void:
		v["sight"] = exp(x)
		tell.call()
		panel.canvas.show_sight = true
		panel.save_quiet("sight"))
	tell.call()
	return UI.form_row(I18n.t("View##distance"), UI.hbox([slider, far], 4), label_width)

static func veil(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	var cv := panel.canvas
	var m := Atlas.get_map(cid, cv.map_id)
	if m.is_empty():
		return
	var v := AtlasVeil.of(m)
	box.add_child(_title(panel, I18n.t("Unexplored land"), "cloud-fog"))
	box.add_child(UI.toggle(I18n.t("Veil over this map"), AtlasVeil.is_on(m), func(on: bool) -> void:
		v["on"] = on
		var party: Dictionary = Atlas.state(cid)["party"]
		if on and bool(v["auto"]) and str(v["data"]).is_empty() and str(party.get("map_id", "")) == str(m["id"]):
			var at := Store.v2(party["pos"])          # the first time: the land around the party is known
			AtlasVeil.stroke(cid, m, at, at, AtlasVeil.sight(m))
			AtlasVeil.keep(cid, m)
		Atlas.save(cid)))
	if not AtlasVeil.is_on(m):
		box.add_child(UI.muted(I18n.t("The players only see the land they have explored. You wipe the veil away with the brush, or it lifts along their journeys."), true))
		return
	var group := ButtonGroup.new()
	var lift := UI.button(I18n.t("Lift##veil"), "eraser")
	var cover := UI.button(I18n.t("Put back##veil"), "cloud-fog")
	for b: Button in [lift, cover]:
		b.toggle_mode = true
		b.button_group = group
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	(cover if cv.brush_cover else lift).button_pressed = true
	lift.pressed.connect(func() -> void: cv.brush_cover = false)
	cover.pressed.connect(func() -> void: cv.brush_cover = true)
	box.add_child(UI.section(I18n.t("Brush"), UI.vbox([
		UI.hbox([lift, cover], 6),
		UI.form_row(I18n.t("Size"), _slider(panel, cv.brush, 0.008, 0.25, 0.002, func(x: float) -> void: cv.brush = x), 70),
		UI.muted(I18n.t("Paint on the map. Hold ⌥ / Alt to do the opposite."), true)], 6)))
	box.add_child(UI.section(I18n.t("Party"), UI.vbox([
		UI.toggle(I18n.t("The veil lifts around the party"), bool(v["auto"]), func(on: bool) -> void:
			v["auto"] = on
			Atlas.save(cid)),
		sight_row(panel, m, 70),
		UI.muted(I18n.t("The circle around the party shows how far it sees. Land that is already uncovered stays uncovered."), true)], 6)))
	box.add_child(UI.flow([
		UI.button(I18n.t("Uncover everything"), "sun", func() -> void:
			AtlasVeil.fill(cid, m, true)
			Atlas.save(cid)),
		UI.button(I18n.t("Cover everything"), "cloud-fog", func() -> void:
			AtlasVeil.fill(cid, m, false)
			Atlas.save(cid))], 6))
	box.add_child(UI.muted(I18n.t("Known places and rumours stay visible above the veil."), true))
