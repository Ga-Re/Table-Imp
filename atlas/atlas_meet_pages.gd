class_name AtlasMeetPages
extends RefCounted
## Page "Encounters on the road" of the side card: what the GM has prepared for journeys, each with its own scene if wanted.


static func page(panel: AtlasPanel, box: VBoxContainer) -> void:
	var e := AtlasMeet.get_one(panel.cid, panel.meet)
	if e.is_empty():
		_list(panel, box)
	else:
		_one(panel, box, e)


static func _list(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	box.add_child(AtlasLandPages._back(panel, I18n.t("Encounters on the road"), "swords", func() -> void: panel.set_mode("measure")))
	box.add_child(UI.muted(I18n.t("Prepare what may happen on a journey. The app suggests it at a fitting place; you decide whether it happens."), true))
	var add := func(e: Dictionary) -> void:
		panel.meet = str(e["id"])
		panel.fill_card()
	box.add_child(UI.flow([
		UI.button(I18n.t("New encounter"), "plus", func() -> void: add.call(AtlasMeet.prepare(cid))),
		UI.button(I18n.t("Generator …"), "wand-sparkles", func() -> void: AtlasMeetPanel.create(panel, cid, func(r: Dictionary) -> void: add.call(AtlasMeet.prepare_result(cid, r))))], 6))
	var rows := UI.vbox([], 2)
	for e: Dictionary in AtlasMeet.list(cid):
		var id := str(e["id"])
		var b := UI.button(str(e["title"]), "", func() -> void:
			panel.meet = id
			panel.fill_card(), "Flat", Markdown.summary(str(e["text"])) if not str(e["text"]).is_empty() else str(e["title"]))
		b.icon = UI.icon(AtlasMeet.mood_icon(str(e["mood"])), 18, AtlasMeet.mood_color(str(e["mood"])))
		AtlasTray._flat(b)
		var gone := Store.i(e["used"]) > 0 and not bool(e["repeat"])
		b.modulate.a = 0.5 if gone else 1.0
		rows.add_child(UI.hbox([b, UI.muted(I18n.t("happened")) if gone else UI.spacer()], 4))
	box.add_child(rows)
	var travel: Dictionary = Atlas.state(cid)["travel"]
	box.add_child(UI.sep())
	box.add_child(UI.toggle(I18n.t("Suggest encounters by dice"), bool(travel["suggest"]), func(on: bool) -> void:
		travel["suggest"] = on
		Atlas.save(cid)))
	box.add_child(UI.muted(I18n.t("How likely they are, you set in every region. Without dice you add encounters to a travel day by hand."), true))


static func _one(panel: AtlasPanel, box: VBoxContainer, e: Dictionary) -> void:
	var cid := panel.cid
	var id := str(e["id"])
	var back := func() -> void:
		panel.meet = ""
		panel.fill_card()
	box.add_child(AtlasLandPages._back(panel, I18n.t("Encounter"), AtlasMeet.mood_icon(str(e["mood"])), back, [UI.icon_button("trash-2", I18n.t("Delete"), func() -> void:
		panel.meet = ""
		AtlasMeet.remove(cid, id), 15)]))
	box.add_child(UI.line_edit(I18n.t("Name"), str(e["title"]), func(t: String) -> void:
		e["title"] = t
		panel.save_quiet("meet_title")))
	var moods := UI.hbox([], 4)
	var group := ButtonGroup.new()
	for m: Array in AtlasMeet.MOODS:
		var key := str(m[0])
		var b := UI.button(I18n.t(str(m[1])), "", func() -> void:
			e["mood"] = key
			Atlas.save(cid))
		b.toggle_mode = true
		b.button_group = group
		b.set_pressed_no_signal(str(e["mood"]) == key)
		b.add_theme_font_size_override("font_size", UI.s(12))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		moods.add_child(b)
	box.add_child(moods)
	box.add_child(UI.text_edit(str(e["text"]), I18n.t("What happens, and who is there?"), 130, func(t: String) -> void:
		e["text"] = t
		panel.save_quiet("meet_text")))
	var who := AtlasMeet.enemies_text(e["result"])
	if not who.is_empty() and str(e["scene_id"]).is_empty():
		box.add_child(AtlasLandPages._line("skull", who))
	var places: Array = [[I18n.t("Anywhere"), ""], [I18n.t("On roads and ships"), "route"], [I18n.t("Open country"), "open"]]
	for m: Dictionary in Atlas.maps(cid):
		for r: Dictionary in AtlasLand.regions_of(cid, str(m["id"])):
			places.append([AtlasLand.title(r), str(r["id"])])
	var where := UI.option(places, str(e["where"]), func(v: Variant) -> void:
		e["where"] = str(v)
		Atlas.save(cid))
	where.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	where.fit_to_longest_item = false
	where.clip_text = true
	where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.form_row(I18n.t("Where##encounter"), where, 60))
	box.add_child(UI.toggle(I18n.t("May happen more than once"), bool(e["repeat"]), func(on: bool) -> void:
		e["repeat"] = on
		Atlas.save(cid)))
	if Store.i(e["used"]) > 0:
		box.add_child(UI.button(I18n.t("It can happen again"), "rotate-ccw", func() -> void:
			e["used"] = 0
			Atlas.save(cid), "Flat"))
	# ---- own scene
	var scene := Campaigns.find_scene(str(e["scene_id"])) if not str(e["scene_id"]).is_empty() else {}
	var rows := UI.vbox([], 4)
	if scene.is_empty():
		rows.add_child(UI.muted(I18n.t("With a scene of its own you prepare the map, enemies, handouts and music. Without one the app makes a scene when it happens."), true))
		rows.add_child(UI.flow([UI.button(I18n.t("Create scene"), "plus", func() -> void:
			var sc := AtlasTrip.scene_for(cid, AtlasMeet.as_result(e))
			if not sc.is_empty():
				e["scene_id"] = str(sc["id"])
				Atlas.save(cid)), UI.button(I18n.t("Choose scene …"), "film", func() -> void: panel.pick_any_scene(func(sid: String) -> void:
			e["scene_id"] = sid
			Atlas.save(cid)))], 4))
	else:
		var b := UI.button(str(scene["title"]), CampaignOps.kind_icon(str(scene["kind"])), func() -> void: App.navigate("campaigns", {"scene_id": scene["id"]}), "Flat", I18n.t("Open the scene"))
		AtlasTray._flat(b)
		rows.add_child(UI.hbox([b, UI.icon_button("x", I18n.t("Remove the link"), func() -> void:
			e["scene_id"] = ""
			Atlas.save(cid), 14)], 2))
	box.add_child(UI.section(I18n.t("Own scene"), rows))
