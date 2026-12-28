class_name AtlasBuildPages
extends RefCounted
## Windows of AtlasBuild: draw a town plan, suggest places, find owners and staff, keep a town as a template and use one.


static func _plain(c: Control) -> Control:
	c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return c


static func _wide(c: Control) -> Control:
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


## Buttons beside "Add a map …" on the card of a place.
static func buttons(panel: AtlasPanel, p: Dictionary) -> Array:
	var id := str(p["id"])
	if AtlasLand.is_region(p) or not AtlasTown.kind(AtlasTown.kind_of(p)).is_empty():
		return []                            # a country or a taproom has no town plan
	var draw := UI.button(I18n.t("Draw a town plan …"), "castle", plan.bind(panel, id), "Flat", I18n.t("The app draws a town with districts, streets, walls and gates."))
	draw.name = "DrawPlan"
	var out: Array = [draw]
	if not AtlasBuild.templates().is_empty():
		var use := UI.button(I18n.t("From a template …"), "copy", use_template.bind(panel, id), "Flat", I18n.t("A town you kept as a template, with its districts and places"))
		use.name = "UseTemplate"
		out.append(use)
	return out

# ================================================================ town plan

static func plan(panel: AtlasPanel, id: String) -> void:
	if panel._refused():
		return
	var cid := panel.cid
	var town := AtlasNest.thing(cid, id)
	var people := Store.i(Wiki.field(AtlasTown.page_of(town), "population"))
	var o := {"size": AtlasPlan.size_for(people), "water": "none", "look": "colour", "wall": true, "seed": randi() % 1000000}
	var parts := {"districts": true, "streets": true, "places": true}
	var refs := {}
	var pic := TextureRect.new()
	pic.name = "PlanPicture"
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.custom_minimum_size = UI.sv(560, 392)
	refs["draw"] = func() -> void:
		var img := AtlasPlan.image(AtlasPlan.make(o), UI.s(560) / AtlasPlan.SIZE.x)
		pic.texture = ImageTexture.create_from_image(img) if img != null else null
	var choice := func(label: String, key: String, items: Array) -> Control:
		var b := UI.option(items.map(func(i: Array) -> Array: return [I18n.t(str(i[1])), i[0]]), o[key], func(v: Variant) -> void:
			o[key] = v
			(refs["draw"] as Callable).call())
		b.name = "Plan_" + key
		return UI.form_row(label, _wide(b), 90)
	var wall := UI.check(I18n.t("Town wall"), true, func(on: bool) -> void:
		o["wall"] = on
		(refs["draw"] as Callable).call())
	var again := UI.button(I18n.t("Another town"), "dices", func() -> void:
		o["seed"] = randi() % 1000000
		(refs["draw"] as Callable).call())
	again.name = "PlanAgain"
	var side := UI.vbox([choice.call(I18n.t("Size##place"), "size", AtlasPlan.SIZES), choice.call(I18n.t("Water"), "water", AtlasPlan.WATERS), choice.call(I18n.t("Look##plan"), "look", AtlasPlan.LOOKS), wall, again], 10)
	var what := UI.vbox([], 4)
	for e: Array in [["districts", I18n.t("Districts"), I18n.t("With a name, wealth and safety")], ["streets", I18n.t("Streets with names"), ""], ["places", I18n.t("Gates, market and harbour"), ""]]:
		var c := UI.check(str(e[1]), true, func(on: bool) -> void: parts[e[0]] = on)
		c.tooltip_text = str(e[2])
		what.add_child(c)
	side.add_child(UI.section(I18n.t("Put on the map too"), what))
	side.add_child(UI.min_size(UI.muted(I18n.t("Everything can be changed afterwards. The scale is set as well."), true), 250))
	side.custom_minimum_size.x = UI.s(260)
	(refs["draw"] as Callable).call()
	AtlasNestBar._named(panel, id, func(level: String) -> void:
		UI.dialog(panel, I18n.t("Town plan of %s") % town["name"], UI.hbox([UI.panel(pic, "Inset"), side], 16), func() -> void:
			var map_id := AtlasBuild.place_plan(cid, id, o, parts, level)
			if map_id.is_empty():
				App.toast(I18n.t("The plan could not be saved."), "error")
			elif is_instance_valid(panel):
				panel.show_map(map_id)
				panel.set_mode("town"), I18n.t("Use this plan"), 860))

# ================================================================ places

static func places(panel: AtlasPanel) -> void:
	if panel._refused():
		return
	var cid := panel.cid
	var map_id := panel.canvas.map_id
	var o := {"region": "", "each": 3, "seed": randi()}
	var extra := {"fill": true, "owners": true}
	var refs := {"rows": []}
	var list := UI.vbox([], 4)
	list.name = "SuggestRows"
	refs["roll"] = func() -> void:
		refs["rows"] = AtlasBuild.suggest(cid, map_id, o)
		UI.clear(list)
		var last := ""
		for row: Dictionary in refs["rows"]:
			row["on"] = true
			if str(row["region"]) != last:
				last = str(row["region"])
				list.add_child(_plain(UI.label(last.to_upper(), "Small")))
			var k := AtlasTown.kind(str(row["kind"]))
			var kind := _plain(UI.min_size(UI.muted(I18n.t(str(k[1]))), 110))
			var name := UI.line_edit("", str(row["name"]), func(t: String) -> void: row["name"] = t)
			list.add_child(UI.hbox([UI.check("", true, func(on: bool) -> void: row["on"] = on), UI.icon_rect(str(k[2]), 16, Color(str(k[3]))), kind, _wide(name)], 6))
		if (refs["rows"] as Array).is_empty():
			list.add_child(UI.muted(I18n.t("There is no room for more places here."), true))
	var regions: Array = [[I18n.t("Every district"), ""]]
	for r: Dictionary in AtlasLand.regions_of(cid, map_id):
		regions.append([str(r["name"]), str(r["id"])])
	var where := UI.option(regions, "", func(v: Variant) -> void:
		o["region"] = str(v)
		(refs["roll"] as Callable).call())
	where.name = "SuggestWhere"
	_plain(where)
	var each := UI.spin(1, 10, 1, 3, func(v: float) -> void:
		o["each"] = int(v)
		(refs["roll"] as Callable).call())
	each.tooltip_text = I18n.t("Places in every district")
	var again := UI.button(I18n.t("Other suggestions"), "dices", func() -> void:
		o["seed"] = randi()
		(refs["roll"] as Callable).call())
	again.name = "SuggestAgain"
	(refs["roll"] as Callable).call()
	var scroll := UI.scroll(list)
	scroll.custom_minimum_size.y = UI.s(360)
	var checks := UI.flow([UI.check(I18n.t("Shops get goods, taverns a menu"), true, func(on: bool) -> void: extra["fill"] = on),
		UI.check(I18n.t("Every place gets an owner"), true, func(on: bool) -> void: extra["owners"] = on)], 16)
	UI.dialog(panel, I18n.t("Suggest places"), UI.vbox([UI.flow([where, each, again], 8), UI.muted(I18n.t("The kinds fit the wealth of the district and what is missing there."), true), scroll, checks], 10), func() -> void:
		var ids := AtlasBuild.create(cid, map_id, (refs["rows"] as Array).filter(func(row: Dictionary) -> bool: return row["on"] and not str(row["name"]).strip_edges().is_empty()), extra["fill"])
		if extra["owners"] and not ids.is_empty():
			AtlasBuild.hire(cid, AtlasBuild.suggest_people(cid, map_id, {"ids": ids}))
		if not ids.is_empty():
			App.toast(I18n.t("%d new places on the map") % ids.size() if ids.size() > 1 else I18n.t("1 new place on the map"), "success"), I18n.t("Put on the map"), 640)

# ================================================================ people

## place_id: only for this place ("" = every place of the map without people).
static func people(panel: AtlasPanel, place_id: String = "") -> void:
	if panel._refused():
		return
	var cid := panel.cid
	var map_id := panel.canvas.map_id
	var o := {"staff": not place_id.is_empty(), "seed": randi()}
	if not place_id.is_empty():
		o["ids"] = [place_id]
	var refs := {"rows": []}
	var list := UI.vbox([], 4)
	list.name = "PeopleRows"
	refs["roll"] = func() -> void:
		refs["rows"] = AtlasBuild.suggest_people(cid, map_id, o)
		UI.clear(list)
		var last := ""
		for row: Dictionary in refs["rows"]:
			row["on"] = true
			if str(row["place"]) != last:
				last = str(row["place"])
				list.add_child(_plain(UI.label(str(row["place_name"]).to_upper(), "Small")))
			var name := UI.line_edit("", str(row["name"]), func(t: String) -> void: row["name"] = t)
			var job := UI.line_edit("", str(row["job"]), func(t: String) -> void: row["job"] = t)
			var about := UI.icon_rect("info", 15, AppTheme.FAINT)
			about.mouse_filter = Control.MOUSE_FILTER_STOP
			about.tooltip_text = "%s\n%s\n%s" % [GenEngine.field_text(row["npc"], "species"), GenEngine.field_text(row["npc"], "appearance"), GenEngine.field_text(row["npc"], "personality")]
			list.add_child(UI.hbox([UI.check("", true, func(on: bool) -> void: row["on"] = on), _wide(name), _wide(job), about], 6))
		if (refs["rows"] as Array).is_empty():
			list.add_child(UI.muted(I18n.t("Every place here has somebody already."), true))
	var staff := UI.check(I18n.t("Staff too, not only the owners"), bool(o["staff"]), func(on: bool) -> void:
		o["staff"] = on
		(refs["roll"] as Callable).call())
	staff.name = "WithStaff"
	var again := UI.button(I18n.t("Other people"), "dices", func() -> void:
		o["seed"] = randi()
		(refs["roll"] as Callable).call())
	again.name = "PeopleAgain"
	(refs["roll"] as Callable).call()
	var scroll := UI.scroll(list)
	scroll.custom_minimum_size.y = UI.s(200 if not place_id.is_empty() else 360)
	UI.dialog(panel, I18n.t("Owners and staff"), UI.vbox([UI.flow([staff, again], 12), UI.muted(I18n.t("They become NPCs with their own page and stand under “Owner & staff” of their place."), true), scroll], 10), func() -> void:
		var n := AtlasBuild.hire(cid, (refs["rows"] as Array).filter(func(row: Dictionary) -> bool: return row["on"] and not str(row["name"]).strip_edges().is_empty()))
		if n > 0:
			App.toast(I18n.t("%d new NPCs") % n if n > 1 else I18n.t("1 new NPC"), "success"), I18n.t("Create NPCs"), 640)

# ================================================================ templates

static func keep(panel: AtlasPanel) -> void:
	var town := AtlasNest.owner(panel.cid, panel.canvas.map_id)
	var name := UI.line_edit(I18n.t("Name"), str(town.get("name", "")))
	name.name = "TemplateName"
	var hint := UI.muted(I18n.t("Kept are the map, districts, streets, places with their goods and the maps inside. People, notices and what the players know are not. A template with the same name is replaced."), true)
	UI.dialog(panel, I18n.t("Keep as a template"), UI.vbox([UI.form_row(I18n.t("Name"), _wide(name), 70), UI.min_size(hint, 440)], 10), func() -> void:
		if not name.text.strip_edges().is_empty() and not AtlasBuild.keep(panel.cid, panel.canvas.map_id, name.text).is_empty():
			App.toast(I18n.t("“%s” is a template now. You find it on the card of a place without a map.") % name.text.strip_edges(), "success")
			panel.fill_card(), I18n.t("Save"), 480)


static func use_template(panel: AtlasPanel, id: String) -> void:
	if panel._refused():
		return
	var cid := panel.cid
	var o := {"file": "", "fresh": true}
	var refs := {}
	var list := UI.vbox([], 2)
	list.name = "Templates"
	refs["fill"] = func() -> void:
		UI.clear(list)
		var group := ButtonGroup.new()
		var all := AtlasBuild.templates()
		o["file"] = str(all[0]["file"]) if not all.is_empty() else ""
		for t: Dictionary in all:
			var file := str(t["file"])
			var b := UI.check("%s  ·  %s" % [t["name"], I18n.t("%d districts, %d places") % [t["districts"], t["places"]]], file == o["file"], func(on: bool) -> void:
				if on:
					o["file"] = file)
			_plain(b)
			b.button_group = group
			list.add_child(UI.hbox([_wide(b), UI.icon_button("trash-2", I18n.t("Delete this template …"), func() -> void:
				UI.confirm(list, I18n.t("Delete template"), I18n.t("Delete the template “%s”? Towns made from it stay.") % t["name"], func() -> void:
					AtlasBuild.remove_template(file)
					(refs["fill"] as Callable).call(), I18n.t("Delete")), 15)], 6))
		if all.is_empty():
			list.add_child(UI.muted(I18n.t("No templates yet."), true))
	(refs["fill"] as Callable).call()
	var scroll := UI.scroll(list)
	scroll.custom_minimum_size.y = UI.s(180)
	var fresh := UI.check(I18n.t("Give taverns, shops and houses new names"), true, func(on: bool) -> void: o["fresh"] = on)
	AtlasNestBar._named(panel, id, func(level: String) -> void:
		UI.dialog(panel, I18n.t("Town from a template"), UI.vbox([scroll, fresh], 10), func() -> void:
			if str(o["file"]).is_empty():
				return
			var map_id := AtlasBuild.use_template(cid, id, str(o["file"]), o["fresh"], level)
			if not map_id.is_empty() and is_instance_valid(panel):
				panel.show_map(map_id)
				panel.set_mode("town"), I18n.t("Use##template"), 480))
