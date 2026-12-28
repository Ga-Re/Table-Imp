class_name AtlasLandPages
extends RefCounted
## Pages of the side card: regions and routes ("land"), a journey day by day, a journey of the past.


static func _back(panel: AtlasPanel, text: String, icon_name: String, on_back: Callable, extra: Array = []) -> Control:
	var h := UI.h3(text)
	h.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	CampaignUi.ellipsis(h)
	return UI.hbox([UI.icon_button("chevron-left", I18n.t("Back##navigation"), on_back), UI.icon_rect(icon_name, 18, AppTheme.ACCENT), h] + extra, 6)


static func land(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cv := panel.canvas
	var r := AtlasLand.get_shape(panel.cid, cv.shape)
	if not cv.draft_kind.is_empty():
		_draft(panel, box)
	elif r.is_empty():
		_list(panel, box)
	elif AtlasLand.is_region(r):
		_region(panel, box, r)
	else:
		_route(panel, box, r)


static func _draft(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cv := panel.canvas
	var region := cv.draft_kind == "region"
	var page := Notes.get_note(panel._draw_page) if region and not panel._draw_page.is_empty() else {}
	var title := UI.h3(((I18n.t("New district") if AtlasTown.is_town_map(panel.cid, cv.map_id) else I18n.t("New region")) if region else I18n.t("New route")) if page.is_empty() else I18n.t("Borders of “%s”") % page["title"])
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)
	box.add_child(UI.muted(I18n.t("Click around the land point after point. A click on the first point or a double click closes it.") if region \
		else I18n.t("Click along the road or the course of the ship. Start and end at places or at other routes to join them. A double click ends it."), true))
	box.add_child(UI.muted(I18n.t("⌫ removes the last point, Esc cancels."), true))
	box.add_child(UI.flow([UI.primary(I18n.t("Done##drawing"), "check", cv.finish_draft), UI.button(I18n.t("Cancel"), "x", func() -> void:
		cv.draft_kind = ""
		panel._draw_page = ""
		panel.fill_card())], 6))


static func _list(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	var cv := panel.canvas
	var m := Atlas.get_map(cid, cv.map_id)
	if m.is_empty():
		return
	var town := AtlasTown.is_town_map(cid, cv.map_id)
	box.add_child(_back(panel, I18n.t("Districts and streets") if town else I18n.t("Regions and routes"), "pentagon", func() -> void: panel.set_mode("select")))
	var draw := func(kind: String) -> void:
		if panel._refused():
			return
		cv.draft_kind = kind
		cv.grab_focus()
		panel.fill_card()
	box.add_child(UI.flow([UI.button(I18n.t("Draw district") if town else I18n.t("Draw region"), "pentagon", draw.bind("region")), UI.button(I18n.t("Draw street") if town else I18n.t("Draw route"), "route", draw.bind("route"))], 6))
	var regions := AtlasLand.regions_of(cid, cv.map_id)
	var routes := AtlasLand.routes_of(cid, cv.map_id)
	if not regions.is_empty():
		box.add_child(AtlasTownPages.paint_row(panel))
	if regions.is_empty() and routes.is_empty():
		box.add_child(UI.muted(I18n.t("Districts have their own wealth and safety and somebody who rules them. Streets tell how long the party walks.") if town else I18n.t("Regions say how fast the party gets on and what can happen there. Routes lead a journey along a road or over the water."), true))
	var open := AtlasHome.unplaced(cid).filter(func(n: Dictionary) -> bool: return Wiki.kind_of(n) == "region")
	if not open.is_empty():
		var rows := UI.vbox([], 2)
		rows.name = "UnplacedRegions"
		for n: Dictionary in open:
			var b := UI.button(str(n["title"]), "pentagon", panel.draw_region.bind(str(n["id"])), "Flat", I18n.t("In the wiki, but not on a map. Click to draw its borders."))
			AtlasTray._flat(b)
			rows.add_child(b)
		box.add_child(UI.section(I18n.t("Without borders yet"), rows))
	for g: Array in [[I18n.t("Districts") if town else I18n.t("Regions##atlas"), regions], [I18n.t("Streets") if town else I18n.t("Routes"), routes]]:
		if (g[1] as Array).is_empty():
			continue
		var rows := UI.vbox([], 2)
		for r: Dictionary in g[1]:
			rows.add_child(_row(panel, r))
		box.add_child(UI.section(g[0], rows))
	if not town:
		box.add_child(UI.section(I18n.t("Open country"), UI.vbox([UI.muted(I18n.t("Encounters outside of all regions"), true), _encounters(panel, m["wild"], "wild")], 6)))


static func _row(panel: AtlasPanel, r: Dictionary) -> Control:
	var id := str(r["id"])
	var region := AtlasLand.is_region(r)
	var b := UI.button(AtlasLand.title(r), "", func() -> void:
		panel.canvas.shape = id
		panel.fill_card(), "Flat", I18n.t("Edit"))
	b.icon = UI.icon("pentagon" if region else ("waypoints" if AtlasLand.is_water(r) else "route"), 18, Color.from_string(str(r["color"]), AppTheme.ACCENT) if region else AtlasLandDraw.ROUTE_COLORS.get(str(r["kind"]), AppTheme.ACCENT))
	AtlasTray._flat(b)
	var on := bool(r["shown"])
	var eye := UI.icon_button("eye" if on else "eye-off", (I18n.t("The players see it") if on else I18n.t("Only you see it")) + "\n" + I18n.t("Click to change"), func() -> void:
		r["shown"] = not on
		Atlas.save(panel.cid), 15)
	eye.modulate.a = 1.0 if on else 0.55
	eye.visible = not panel.of_world()
	return UI.hbox([b, eye], 2)


static func _head(panel: AtlasPanel, box: VBoxContainer, r: Dictionary, icon_name: String) -> void:
	var cid := panel.cid
	var id := str(r["id"])
	var back := func() -> void:
		panel.canvas.shape = ""
		panel.fill_card()
	var town := AtlasTown.is_town_map(cid, str(r["map_id"]))
	box.add_child(_back(panel, (I18n.t("District") if town else I18n.t("Region##atlas")) if AtlasLand.is_region(r) else (I18n.t("Street") if town else I18n.t("Route")), icon_name, back, [UI.icon_button("trash-2", I18n.t("Delete"), func() -> void:
		if AtlasLand.is_region(r):
			panel.delete_region(id)
			return
		if panel._refused():
			return
		panel.canvas.shape = ""
		AtlasLand.remove(cid, id), 15)]))
	if AtlasLand.is_region(r):
		var name := panel.name_field(r)
		name.name = "RegionName"
		box.add_child(name)
		return
	var route_name := UI.line_edit(I18n.t("Name"), str(r["name"]), func(t: String) -> void:
		r["name"] = t
		panel.save_quiet("land_name"))
	route_name.editable = not WorldPrefs.locked_for(cid)
	box.add_child(route_name)


static func _foot(panel: AtlasPanel, box: VBoxContainer, r: Dictionary) -> void:
	if not panel.of_world():
		box.add_child(UI.toggle(I18n.t("The players see it"), bool(r["shown"]), func(on: bool) -> void:
			r["shown"] = on
			Atlas.save(panel.cid)))
	if WorldPrefs.locked_for(panel.cid):
		return
	box.add_child(UI.muted(I18n.t("Drag the points. The small ones between them add a point, a right click removes one."), true))


static func _region(panel: AtlasPanel, box: VBoxContainer, r: Dictionary) -> void:
	var cid := panel.cid
	_head(panel, box, r, "pentagon")
	var home := panel.page_row(r)
	if home != null:
		box.add_child(home)
	var about := UI.text_edit(str(r["description"]), I18n.t("What is this district? (only for you)") if AtlasTown.is_town_map(cid, str(r["map_id"])) else I18n.t("What is this region? (only for you)"), 72, func(t: String) -> void:
		r["description"] = t
		panel.save_quiet("land_text"))
	about.editable = not WorldPrefs.locked_for(cid)
	box.add_child(about)
	box.add_child(UI.section(I18n.t("Places here"), _places(panel, r)))
	if WorldPrefs.locked_for(cid):
		box.add_child(AtlasNestBar.section(panel, r))
		box.add_child(AtlasPages.locked_note())
		_foot(panel, box, r)
		return
	box.add_child(panel.color_row(r, "land_color"))
	var town := AtlasTown.is_town_map(cid, str(r["map_id"]))
	if town:
		box.add_child(AtlasTownPages.district(panel, r))
	var terrains: Array = [[I18n.t("No terrain"), ""]]
	for e: Array in EnemyDB.ENVIRONMENTS:
		terrains.append([I18n.t(str(e[1])), str(e[0])])
	var terrain := UI.option(terrains, str(r["terrain"]), func(v: Variant) -> void: AtlasLand.set_terrain(cid, str(r["id"]), str(v)))
	terrain.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not town:
		box.add_child(UI.form_row(I18n.t("Terrain"), terrain, 84))
	else:
		terrain.free()
	var pace := UI.spin(5, 300, 5, roundf(Store.f(r["pace"], 1.0) * 100.0), func(v: float) -> void:
		r["pace"] = v / 100.0
		panel.save_quiet("land_pace"))
	pace.suffix = "%"
	pace.tooltip_text = I18n.t("How fast the party gets on here. 50 % = difficult terrain: half the way per day. Roads are not slowed.")
	if not town:
		box.add_child(UI.form_row(I18n.t("Travel pace"), UI.expand(pace, true, false), 84))
	else:
		pace.free()
	box.add_child(AtlasNestBar.section(panel, r))
	if not str(r["page_id"]).is_empty():
		box.add_child(WorldLocal.card_row(panel, Atlas.world_of(cid), str(r["page_id"])))
	box.add_child(UI.section(I18n.t("Encounters"), _encounters(panel, r, "land", town)))
	_foot(panel, box, r)


## What lies in the region: smaller regions, places, and wiki pages that lie in it but are on no map yet.
static func _places(panel: AtlasPanel, r: Dictionary) -> Control:
	var cid := panel.cid
	var rows := UI.vbox([], 2)
	rows.name = "PlacesHere"
	var there := AtlasHome.inside(cid, r)
	for s: Dictionary in there["regions"]:
		rows.add_child(_row(panel, s))
	for p: Dictionary in there["places"]:
		var b := UI.button(str(p["name"]), "", panel.show_place.bind(str(p["id"])), "Flat", I18n.t("Show the place"))
		b.icon = UI.icon(str(p["icon"]) if UI.has_icon(str(p["icon"])) else "map-pin", 18, Color.from_string(str(p["color"]), AppTheme.ACCENT))
		AtlasTray._flat(b)
		rows.add_child(b)
	if not str(r["page_id"]).is_empty():
		for n: Dictionary in AtlasHome.unplaced(cid, str(r["page_id"])):
			var title := str(n["title"])
			var id := str(n["id"])
			var region := Wiki.kind_of(n) == "region"
			var b := UI.button(title, "pentagon" if region else "map-pin", func() -> void:
				panel.tray.put_requested.emit({"type": "dmc_region", "page_id": id} if region else {"type": "dmc_wiki", "wiki_ids": [id]}, title), "Flat",
				I18n.t("In the wiki, but not on a map. Click it and then the map."))
			b.modulate.a = 0.6
			AtlasTray._flat(b)
			rows.add_child(b)
	if rows.get_child_count() == 0:
		rows.add_child(UI.muted(I18n.t("No place yet. A place you set here is in the wiki at once and lies in this region."), true))
	var add := UI.button(I18n.t("New place"), "plus", panel.set_mode.bind("place"), "Flat")
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	rows.add_child(add)
	return rows


static func _route(panel: AtlasPanel, box: VBoxContainer, r: Dictionary) -> void:
	var cid := panel.cid
	var m := Atlas.get_map(cid, str(r["map_id"]))
	_head(panel, box, r, "route")
	if WorldPrefs.locked_for(cid):
		box.add_child(AtlasPages.locked_note())
		_foot(panel, box, r)
		return
	var kind := UI.option(AtlasLand.KINDS.map(func(k: Array) -> Array: return [I18n.t(str(k[1])), str(k[0])]), str(r["kind"]), func(v: Variant) -> void:
		r["kind"] = str(v)
		Atlas.save(cid))
	kind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.form_row(I18n.t("Kind##route"), kind, 84))
	var own := Store.f(r["pace"]) > 0.0
	var value := UI.spin(1, 100000, 1, AtlasLand.route_pace(cid, m, r), func(v: float) -> void:
		r["pace"] = v
		panel.save_quiet("land_pace"))
	value.suffix = str(m["unit"])
	value.editable = own
	box.add_child(UI.toggle(I18n.t("Own pace"), own, func(on: bool) -> void:
		r["pace"] = AtlasLand.route_pace(cid, m, r) if on else 0.0
		Atlas.save(cid)))
	box.add_child(UI.form_row(I18n.t("Per day"), UI.expand(value, true, false), 84))
	box.add_child(UI.muted(I18n.t("Ships sail day and night.") if AtlasLand.is_water(r) else I18n.t("The party travels at its own pace; difficult terrain does not slow it here."), true))
	if Atlas.has_scale(m):
		var l := UI.muted("%s: %s" % [I18n.t("Length##route"), Atlas.length_text(m, AtlasLand.unpack(r["points"]), cid)])
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(l)
	_foot(panel, box, r)


## How the party travels, and how much faster than on foot that is.
static func means_row(panel: AtlasPanel, label_width: float, on_change: Callable) -> Control:
	var cid := panel.cid
	var travel: Dictionary = Atlas.state(cid)["travel"]
	var now := AtlasLand.means(cid)
	var factor := UI.spin(10, 2000, 5, roundf(float(now["factor"]) * 100.0))
	var pick := UI.option(AtlasLand.MEANS.map(func(m: Array) -> Array: return [I18n.t(str(m[1])), str(m[0])]), str(now["key"]), func(v: Variant) -> void:
		travel["means"] = str(v)
		factor.visible = str(v) != "foot"
		factor.set_value_no_signal(roundf(float(AtlasLand.means(cid)["factor"]) * 100.0))
		panel.save_quiet("means")
		on_change.call())
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.fit_to_longest_item = false
	pick.clip_text = true
	factor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	factor.visible = str(now["key"]) != "foot"                # walking is the measure of all others
	factor.suffix = I18n.t("% of walking")
	factor.tooltip_text = I18n.t("Way per day compared with walking. Carts and coaches only get half as far away from roads; flying is not slowed by any terrain.")
	factor.value_changed.connect(func(v: float) -> void:
		(travel["factors"] as Dictionary)[str(travel["means"])] = v / 100.0
		panel.save_quiet("means")
		on_change.call())
	return UI.form_row(I18n.t("Travels"), UI.vbox([pick, factor], 4), label_width)


## Chance per day and table of a region or of the open country.
static func _encounters(panel: AtlasPanel, rule: Dictionary, tag: String, town: bool = false) -> Control:
	var chance := UI.spin(0, 100, 5, Store.f(rule["chance"]), func(v: float) -> void:
		rule["chance"] = v
		panel.save_quiet(tag + "_chance"))
	chance.suffix = "%"
	chance.tooltip_text = I18n.t("Rolled once for every travel day: a d100 up to this number is an encounter.")
	var usual := EncounterTables.get_table(WorldPrefs.table(WorldPrefs.world_for(panel.cid), "meet"))
	var tables: Array = [[I18n.t("Prepared and generator"), ""]]
	if not usual.is_empty():
		tables = [[I18n.t("As in the world: %s") % usual["name"], ""], [I18n.t("Prepared and generator"), AtlasMeet.GENERATOR]]
	tables.append_array(CampaignTableRoll.menu_rows())
	var id := str(rule["table_id"])
	if id == AtlasMeet.GENERATOR and usual.is_empty():
		id = ""
	if not id.is_empty() and not tables.any(func(t: Array) -> bool: return str(t[1]) == id):
		tables.append([I18n.t("Deleted table"), id])
	var table := UI.option(tables, id, func(v: Variant) -> void:
		rule["table_id"] = str(v)
		Atlas.save(panel.cid))
	table.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	table.fit_to_longest_item = false
	table.clip_text = true
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var edit := UI.icon_button("square-pen", I18n.t("Edit the encounter tables"), func() -> void: App.navigate("generators", {"section": "tables", "table_id": id} if not id in ["", AtlasMeet.GENERATOR] else {"section": "tables"}), 16)
	var per_day := UI.form_row(I18n.t("Per day"), UI.expand(chance, true, false), 84)
	per_day.visible = not town               # in a town the safety of the district says it
	var box := UI.vbox([per_day, UI.form_row(I18n.t("From##encounter"), UI.hbox([table, edit], 4), 84)], 6)
	if id == AtlasMeet.GENERATOR or id.is_empty() and usual.is_empty():
		var peaceful := UI.spin(0, 100, 10, Store.f(rule.get("friendly", 60.0), 60.0), func(v: float) -> void:
			rule["friendly"] = v
			panel.save_quiet(tag + "_friendly"))
		peaceful.suffix = "%"
		peaceful.tooltip_text = I18n.t("So many of the suggested encounters are peaceful: merchants, pilgrims, travelling folk …")
		box.add_child(UI.form_row(I18n.t("Peaceful"), UI.expand(peaceful, true, false), 84))
	return box

# ================================================================ on the road

static func trip(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	var t := AtlasTrip.of(cid)
	var map_id := str(t["map_id"])
	var title := UI.h3(AtlasTrip.name_of(t))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)
	var left := AtlasTrip.days_left(cid)
	var log: Array = t["log"]
	box.add_child(CampaignUi.progress(Store.f(t["f"])))
	box.add_child(UI.muted(I18n.t("On the road for %s · %s travel days to go") % [AtlasTrip.days_text(log.size(), true), Atlas.num(left)] if not log.is_empty() else I18n.t("Ready to leave · %s travel days") % Atlas.num(left), true))
	if not log.is_empty():
		box.add_child(day_card(panel, map_id, log.back(), log.size()))
	box.add_child(means_row(panel, 60, panel.fill_card))
	var m := Atlas.get_map(cid, map_id)
	if AtlasVeil.follows_party(m):
		box.add_child(AtlasPages.sight_row(panel, m, 60))
	var effort := UI.option(AtlasTrip.EFFORTS.map(func(e: Array) -> Array: return [I18n.t(str(e[0])), e[1]]), 1.0)
	effort.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.form_row(I18n.t("Today##travel"), effort, 60))
	box.add_child(panel._tv_toggle())
	box.add_child(UI.primary(I18n.t("Next day") if left > 1.02 else I18n.t("Last day"), "footprints", func() -> void: panel.travel_on(float(UI.option_value(effort)), false)))
	if left > 1.02:
		var on := UI.button(I18n.t("On until something happens"), "skip-forward", func() -> void: panel.travel_on(1.0, true))
		on.tooltip_text = I18n.t("Day after day, until there is an encounter or the party arrives")
		box.add_child(on)
	box.add_child(UI.button(I18n.t("End the journey here"), "flag", func() -> void: AtlasTrip.stop_here(cid), "Flat"))
	box.add_child(UI.button(I18n.t("Encounters on the road …"), "swords", panel.set_mode.bind("meet"), "Flat"))
	if log.size() > 1:
		box.add_child(UI.section(I18n.t("The days before"), _days(panel, map_id, log.slice(0, -1))))


## Weather, land and encounter of one day, with what can be done about it. n = 0: a way in a town (AtlasStroll), its label instead of the day.
static func day_card(panel: AtlasPanel, map_id: String, day: Dictionary, n: int) -> Control:
	var cid := panel.cid
	var rows := UI.vbox([], 6)
	var date := AtlasTrip.date_text(cid, Store.i(day["date"], -1))
	rows.add_child(_line("clock", str(day.get("label", ""))) if n <= 0 else _line("calendar", I18n.t("Day %d") % n + (" · " + date if not date.is_empty() else "") + (" · " + I18n.t("Day of rest") if Store.f(day["effort"]) <= 0.0 else "")))
	var w: Dictionary = day["weather"]
	if not w.is_empty():
		rows.add_child(_line(str(w["icon"]), "%s, %s" % [w["label"], w["temp"]]))
	var terrain := str(day["terrain"])
	rows.add_child(_line("map-pin", str(day["where"]) + (" (%s)" % EnemyDB.env_label(terrain) if not terrain.is_empty() else "")))
	var hit := bool(day["hit"]) and str(day["decided"]) != "no"
	if not hit:
		rows.add_child(_line("check", AtlasTrip.encounter_text(day)))
		rows.add_child(UI.flow([UI.button(I18n.t("Add an encounter …"), "plus", _choose.bind(panel, map_id, day), "Flat")], 4))
		return UI.panel(rows, "Inset")
	var result: Dictionary = day["result"]
	var mood := str(result.get("mood", "neutral"))
	rows.add_child(UI.sep())
	if str(day["decided"]).is_empty():
		rows.add_child(UI.label(I18n.t("SUGGESTION"), "Small"))
	rows.add_child(_line(AtlasMeet.mood_icon(mood), AtlasTrip.encounter_text(day), AtlasMeet.mood_color(mood)))
	if not result.is_empty():
		var info := UI.hbox([], 8)
		info.add_child(CampaignUi.badge(AtlasMeet.mood_label(mood), AtlasMeet.mood_color(mood)))
		var rating := str(result.get("rating", ""))
		if not rating.is_empty():
			info.add_child(CampaignUi.badge("%s · %s" % [EncounterGen.difficulty_label(rating), I18n.t("%d XP") % Store.i(result.get("xp", 0))], EncounterGen.rating_color(rating)))
		rows.add_child(info)
	var text := str(result.get("text", "")).strip_edges()
	if not text.is_empty():
		var short := UI.muted(Markdown.summary(text), true)
		short.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		short.tooltip_text = text
		short.mouse_filter = Control.MOUSE_FILTER_STOP
		rows.add_child(short)
	var buttons := UI.flow([], 4)
	var scene := Campaigns.find_scene(str(day["scene_id"])) if not str(day["scene_id"]).is_empty() else {}
	if str(day["decided"]).is_empty():
		if not result.is_empty():
			buttons.add_child(UI.primary(I18n.t("It happens"), "check", func() -> void: AtlasTrip.decide(cid, day, true)))
		buttons.add_child(UI.button(I18n.t("Does not happen"), "x", func() -> void: AtlasTrip.decide(cid, day, false)))
		buttons.add_child(UI.button(I18n.t("Another one"), "dices", func() -> void: AtlasTrip.reroll(cid, map_id, day), "Flat"))
		buttons.add_child(UI.button(I18n.t("Choose …"), "list", _choose.bind(panel, map_id, day), "Flat"))
	else:
		buttons.add_child(UI.primary(I18n.t("Play it now"), "circle-play", func() -> void: panel.play_encounter(map_id, day)))
		if scene.is_empty():
			buttons.add_child(UI.button(I18n.t("Only make a scene"), "plus", func() -> void:
				var sc := AtlasTrip.make_scene(cid, map_id, day)
				if not sc.is_empty():
					App.toast(I18n.t("New scene “%s” at this spot of the map.") % sc["title"], "success"), "Flat"))
		else:
			buttons.add_child(UI.button(I18n.t("Open the scene"), "arrow-right", func() -> void: App.navigate("campaigns", {"scene_id": scene["id"]}), "Flat"))
		if result.get("npc") is Dictionary and not bool(day.get("npc_saved", false)):
			buttons.add_child(UI.button(I18n.t("Save as NPC"), "user-plus", func() -> void:
				var npc := NpcStore.create_from_result(result["npc"], cid)
				day["npc_saved"] = true
				Atlas.save(cid, "-")
				App.toast(I18n.t("NPC “%s” saved.") % npc.get("name", ""), "success"), "Flat"))
		buttons.add_child(UI.button(I18n.t("Take it off"), "x", func() -> void: AtlasTrip.decide(cid, day, false), "Flat"))
	rows.add_child(buttons)
	return UI.panel(rows, "Inset")


static func _choose(panel: AtlasPanel, map_id: String, day: Dictionary) -> void:
	AtlasMeetPanel.choose(panel, panel.cid, map_id, Store.v2(day["pos"]), func(r: Dictionary) -> void: AtlasTrip.set_encounter(panel.cid, day, r))


static func _line(icon_name: String, text: String, col: Color = AppTheme.MUTED) -> Control:
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ic := UI.icon_rect(icon_name if UI.has_icon(icon_name) else "cloud", 15, col)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return UI.hbox([ic, l], 8)


## All days as lines; days with an encounter open their card.
static func _days(panel: AtlasPanel, map_id: String, log: Array) -> Control:
	var rows := UI.vbox([], 4)
	for i in log.size():
		var day: Dictionary = log[i]
		if bool(day["hit"]):
			rows.add_child(day_card(panel, map_id, day, i + 1))
		else:
			var l := UI.muted("%d  %s" % [i + 1, AtlasTrip.day_line(panel.cid, day)], true)
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			rows.add_child(l)
	return rows

# ================================================================ journeys of the past

## List below the travel page.
static func journeys(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	var map_id := panel.canvas.map_id
	var list := AtlasTrip.journeys_of(cid, map_id)
	if list.is_empty():
		return
	list.reverse()
	var m := Atlas.get_map(cid, map_id)
	var rows := UI.vbox([], 2)
	var show := UI.option([[I18n.t("Trails hidden"), ""], [I18n.t("Trails only for me"), "me"], [I18n.t("Trails for the players too"), "all"]], str(m["old_trails"]), func(v: Variant) -> void:
		m["old_trails"] = str(v)
		Atlas.save(cid))
	show.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_child(show)
	for j: Dictionary in list:
		var id := str(j["id"])
		var b := UI.button(AtlasTrip.name_of(j), "footprints", func() -> void: panel.show_journey(id), "Flat", AtlasTrip.name_of(j))
		AtlasTray._flat(b)
		b.mouse_entered.connect(func() -> void: panel.canvas.journey = id)
		b.mouse_exited.connect(func() -> void:
			if panel.canvas.journey == id:
				panel.canvas.journey = "")
		var d := UI.muted(AtlasTrip.days_text(Store.f(j["days"])) if Store.f(j["days"]) > 0.0 else "")
		rows.add_child(UI.hbox([b, d], 4))
	box.add_child(UI.section(I18n.t("Earlier journeys"), rows))


static func journey(panel: AtlasPanel, box: VBoxContainer, j: Dictionary) -> void:
	var cid := panel.cid
	var id := str(j["id"])
	box.add_child(_back(panel, AtlasTrip.name_of(j), "footprints", func() -> void: panel.show_journey("")))
	var from := AtlasTrip.date_text(cid, Store.i(j["start"], -1))
	var to := AtlasTrip.date_text(cid, Store.i(j["end"], -1))
	if not from.is_empty():
		box.add_child(_line("calendar", from if from == to else "%s – %s" % [from, to]))
	if Store.f(j["days"]) > 0.0:
		box.add_child(_line("clock", AtlasTrip.days_text(Store.f(j["days"]))))
	if not (j["log"] as Array).is_empty():
		box.add_child(_days(panel, str(j["map_id"]), j["log"]))
	if CampaignSettings.module_on(cid, "notes"):
		box.add_child(UI.button(I18n.t("Travel diary as a note"), "notebook-pen", func() -> void:
			var n := Notes.create_note(cid, AtlasTrip.name_of(j), {"body": AtlasTrip.diary(cid, j)})
			App.navigate("notes", {"note_id": n["id"]})))
	box.add_child(UI.button(I18n.t("Delete journey"), "trash-2", func() -> void:
		panel.show_journey("")
		AtlasTrip.forget(cid, id), "Flat"))
