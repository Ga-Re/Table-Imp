class_name WorldMorePages
extends RefCounted
## Pages of the world window about how the world shows itself and what exists in it (WorldPrefs): map display, travel,
## players, start of new campaigns, allowed content, languages, name lists, tables, protection.

const PICK_MAX := 150                    # rows shown at once when content is chosen


static func make(key: String) -> WorldPages.Page:
	match key:
		"mapview": return MapLook.new()
		"travel": return Travel.new()
		"units": return Units.new()
		"players": return Players.new()
		"start": return Start.new()
		"allowed": return Allowed.new()
		"languages": return Languages.new()
		"names": return Names.new()
		"tables": return Tables.new()
		"guard": return Guard.new()
	return null


## A page over one or more sections of WorldPrefs. It holds what is being dragged or typed and saves a moment later.
class Prefs:
	extends WorldPages.Page
	var _soon: Timer

	func _init() -> void:
		super()
		keeps = true
		_soon = Timer.new()
		_soon.one_shot = true
		_soon.wait_time = 0.35
		_soon.timeout.connect(leave)
		add_child(_soon)

	func prefs(key: String) -> Dictionary:
		return WorldPrefs.sec(wid, key)

	## Saved at once; again = the page shows other rows now.
	func save(again: bool = false) -> void:
		_soon.stop()
		Wiki.save_world(Wiki.get_world(wid))
		if again:
			rebuild.call_deferred()

	func later() -> void:
		_soon.start()

	func leave() -> void:
		if not _soon.is_stopped():
			save()

	func choice(title: String, hint: String, items: Array, s: Dictionary, key: String, help: String = "", again: bool = false) -> Control:
		var row := named(SettingsKit.option(title, hint, items, s[key], func(v: Variant) -> void:
			s[key] = v
			save(again), help), "Opt_" + key)
		for o: Node in row.find_children("*", "OptionButton", true, false):
			(o as OptionButton).custom_minimum_size.x = UI.s(270)
		return row

	func switch(title: String, hint: String, s: Dictionary, key: String, again: bool = false, help: String = "") -> Control:
		return named(SettingsKit.toggle(title, hint, bool(s[key]), func(on: bool) -> void:
			s[key] = on
			save(again), help), "Sw_" + key)

	## A slider for a factor (1 = usual), its value beside it.
	func factor(title: String, hint: String, s: Dictionary, key: String, low: float, high: float) -> Control:
		var number := UI.label("%d %%" % roundi(float(s[key]) * 100.0))
		number.custom_minimum_size.x = UI.s(52)
		number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var sl := UI.slider(low, high, 0.05, float(s[key]), func(v: float) -> void:
			s[key] = v
			number.text = "%d %%" % roundi(v * 100.0)
			moved()
			later())
		sl.scrollable = false
		sl.custom_minimum_size.x = UI.s(180)
		sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		return named(SettingsKit.row(title, hint, UI.hbox([sl, number], 8)), "Factor_" + key)

	## While a slider moves.
	func moved() -> void:
		pass

# ================================================================ maps

class MapLook:
	extends Prefs
	var _sample: AtlasCanvas
	var _now: Label                      # the zoom of the sample

	func build() -> void:
		var s := prefs("map_look")
		_sample = null
		var maps := Atlas.maps(Atlas.world_key(wid))
		if not maps.is_empty():
			_sample = AtlasCanvas.new()
			_sample.name = "Sample"
			_sample.custom_minimum_size.y = UI.s(230)
			_sample.show_map(Atlas.world_key(wid), str(maps[0]["id"]))
			var frame := PanelContainer.new()
			frame.add_theme_stylebox_override("panel", SettingsKit.box(AppTheme.BG, 0))
			frame.add_child(_sample)
			_now = UI.label("")
			_now.name = "SampleZoom"
			_now.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			_sample.draw.connect(func() -> void: _now.text = tr("Zoom: %d %%") % roundi(_sample._zoom * 100.0))
			var about := UI.muted(tr("Your map “%s”. Zoom with the mouse wheel to see what stays.") % maps[0]["name"], true)
			about.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			add(tr("This is how it looks"), [frame, UI.margin(UI.hbox([about, _now], 12), 12)])
		var rows: Array = []
		for k: Array in [["places", tr("Names of towns and places")], ["regions", tr("Names of regions")]]:
			var key := str(k[0])
			var boxes := UI.hbox([], 14)
			for who: Array in [["gm", tr("You (GM)")], ["players", tr("Players")]]:
				var names: Dictionary = s["names"][who[0]]
				var cb := UI.check(str(who[1]), bool(names[key]), func(on: bool) -> void:
					names[key] = on
					save())
				cb.name = "Names_%s_%s" % [key, who[0]]
				boxes.add_child(cb)
			rows.append(SettingsKit.row(str(k[1]), "", boxes))
		add(tr("Labels on the map"), rows, tr("“Players” means the player display and the phones. A single map can still hide all names from the players (map settings, “Names on the player display”). What you select or point at always shows its name."))
		var looks := SettingsKit.pictures([["hide", tr("Small ones appear on zooming in"), _zoomed.bind("hide")], ["dot", tr("Small ones as dots"), _zoomed.bind("dot")],
			["all", tr("Always everything"), _zoomed.bind("all")]], str(s["zoom"]), func(v: Variant) -> void:
				s["zoom"] = str(v)
				save())
		looks.name = "Zoom"
		add(tr("When the map is zoomed out"), [SettingsKit.wide(tr("Pins and names without room"), tr("Large towns stay, small places give way until you zoom in."), looks)],
			tr("How large a place is follows from its population in the wiki, else from its symbol; a place with its own detailed map counts as large. On the card of a place you can set its size yourself."))
		var nest: Array = [SettingsKit.option(tr("Zooming into a place or region with its own map"), tr("A double click always opens it. Zooming out beyond the whole map leads back in the same way."),
			AtlasNestBar.DIVE.map(func(d: Array) -> Array: return [tr(str(d[1])), str(d[0])]), str(s["dive"]), func(v: Variant) -> void:
				s["dive"] = str(v)
				save(true))]
		if str(s["dive"]) != "off":
			nest.append(factor(tr("Places open from this zoom on"), tr("100 % = the whole map. The larger the number, the closer you have to get."), s, "dive_at", 1.1, AtlasCanvas.MAX_ZOOM))
			if _sample != null:
				var take := UI.button(tr("Take the zoom of the map above"), "zoom-in", func() -> void:
					s["dive_at"] = clampf(_sample._zoom, 1.1, AtlasCanvas.MAX_ZOOM)
					var sl := find_child("Factor_dive_at", true, false).find_children("*", "Slider", true, false)[0] as Slider
					sl.value = s["dive_at"], "Flat")
				take.name = "TakeZoom"
				nest.append(SettingsKit.buttons(tr("Try it out"), tr("Zoom the map above until the distance is right."), [take]))
			nest.append(factor(tr("Regions open when they fill this much of the view"), tr("The smaller the number, the earlier a region opens."), s, "dive_fill", 0.2, 1.0))
		nest.append(SettingsKit.option(tr("The party comes to a town with its own map"), tr("Then the map offers the town gates, so that the party goes on inside."),
				[[tr("Ask first"), "ask"], [tr("Never"), "off"]], str(s["door"]), func(v: Variant) -> void:
					s["door"] = str(v)
					save()))
		add(tr("Maps inside maps"), nest)
		var sizes: Array = [switch(tr("The same on all maps"), tr("Off: every map keeps its own size of pins and names."), s, "one", true)]
		if bool(s["one"]):
			sizes.append(factor(tr("Pins"), "", s, "pins", 0.4, 3.0))
			sizes.append(factor(tr("Lettering"), "", s, "labels", 0.4, 3.0))
		sizes.append(factor(tr("Borders of regions"), tr("0 % = only when you point at a region"), s, "borders", 0.0, 3.0))
		sizes.append(factor(tr("Colour of regions"), tr("0 % = no colour"), s, "fill", 0.0, 3.0))
		add(tr("Sizes and strength"), sizes)

	func moved() -> void:
		if _sample != null and is_instance_valid(_sample):
			_sample._forget_look()

	## A few pins as they look zoomed out.
	static func _zoomed(c: Control, lit: bool, kind: String) -> void:
		SettingsArt.draw_map(c, Rect2(Vector2.ZERO, c.size), 0.8)
		var u := c.size.y / 88.0
		for p: Array in [[0.3, 0.42, true], [0.72, 0.6, true], [0.38, 0.6, false], [0.46, 0.36, false], [0.63, 0.44, false], [0.81, 0.42, false], [0.22, 0.68, false]]:
			var at := Vector2(p[0], p[1]) * c.size
			var big := bool(p[2])
			if not big and kind == "hide":
				continue
			var r := (6.5 if big or kind == "all" else 2.2) * u
			c.draw_circle(at, r + 1.2 * u, Color(0.08, 0.08, 0.1), true, -1.0, true)
			c.draw_circle(at, r, (AppTheme.ACCENT if lit or big else Color("#c9c2b2")), true, -1.0, true)
			if big or kind == "all":
				c.draw_line(at + Vector2(-8, 11) * u, at + Vector2(8, 11) * u, Color.WHITE, 2.4 * u, true)


class Units:
	extends Prefs

	func build() -> void:
		add("", [SettingsKit.buttons(tr("Quick choice"), tr("Sets everything on this page; you can change each part afterwards."), [
			_quick(tr("Everything metric"), "metric"), _quick(tr("As in the rules"), "rules"), _quick(tr("Own measures"), "own")])])
		var u := Wiki.section(wid, "units", CampaignUnits.defaults())
		var form := CampaignUnits.form(u, later)
		form.name = "UnitsForm"
		add(tr("Lengths"), [UI.margin(form, 14)], tr("Speeds, ranges and measuring on the battle map."))
		_distances()
		var m := prefs("measures")
		var rows: Array = []
		for kind: String in Measures.KINDS:
			rows.append(UI.margin(named(Measures.form(m[kind], kind, str(u["round"]), later), "Form_" + kind), 14))
		add(tr("Weight and volume"), rows, tr("Equipment, carrying capacity and the texts of the compendium. As in the metric rules texts 1 lb is 0.5 kg and 1 gallon 4 l. The sheets still calculate in pounds."))
		var cal := CampaignCalendar.for_world(wid)
		add(tr("Temperature"), [named(SettingsKit.option(tr("Temperature"), tr("In the weather."), [[tr("Celsius (°C)"), "C"], [tr("Fahrenheit (°F)"), "F"]],
			str(CampaignCalendar.read_state(cal)["temp_unit"]), func(v: Variant) -> void: CampaignCalendar.set_option(cal, "temp_unit", str(v))), "TemperatureRow")])
		add(tr("Converter"), [UI.margin(named(Measures.converter(wid), "Converter"), 14)])

	func _quick(title: String, key: String) -> Button:
		var b := UI.button(title, "", func() -> void:
			WorldOps.set_measures(wid, key)
			rebuild.call_deferred())
		b.name = "Quick_" + key
		return b

	func _distances() -> void:
		var s := prefs("travel")
		var items: Array = [[tr("As on each map"), ""], [tr("Kilometres"), "km"], [tr("Miles"), "mi"], [tr("Kilometres (miles)"), "km_mi"], [tr("Miles (kilometres)"), "mi_km"]]
		if not WorldPrefs.steps(s).is_empty():
			items.append_array([[tr("Own units"), "own"], [tr("Own units (kilometres)"), "own_km"], [tr("Own units (miles)"), "own_mi"]])
		var rows: Array = [choice(tr("Unit"), tr("For measuring, routes and journeys."), items, s, "unit",
			tr("The scale of a map stays as you set it, only the display is converted. Maps in other units (days, leagues) show what they say."))]
		for step: Dictionary in s["own"]:
			rows.append(UI.margin(_step(s, step), 10))
		var more := UI.button(tr("Own unit of distance"), "plus", func() -> void:
			var first := (s["own"] as Array).is_empty()
			(s["own"] as Array).append({"one": tr("league"), "many": tr("leagues"), "km": 5.0} if first else {"one": tr("day’s journey"), "many": tr("days’ journey"), "km": 40.0})
			if first:
				s["unit"] = "own_km"
			save(true), "Flat")
		more.name = "AddStep"
		rows.append(UI.margin(UI.hbox([more, UI.muted(tr("With several units the longest one that fits is used."), true)], 10), 10))
		add(tr("Distances on world maps"), rows)

	func _step(s: Dictionary, step: Dictionary) -> Control:
		var edit := func(key: String, hint: String) -> LineEdit:
			var e := UI.line_edit(hint, str(step.get(key, "")), func(t: String) -> void:
				step[key] = t
				later())
			e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			return e
		var km := UI.spin(0.01, 100000, 0.01, Store.f(step["km"], 1.0), func(v: float) -> void:
			step["km"] = v
			later(), " km")
		return UI.hbox([UI.label("1"), edit.call("one", tr("one, e.g. league")), edit.call("many", tr("several, e.g. leagues")), UI.label("="), km,
			UI.icon_button("trash-2", tr("Remove"), func() -> void:
				(s["own"] as Array).erase(step)
				if (s["own"] as Array).is_empty() and str(s["unit"]).begins_with("own"):
					s["unit"] = ""
				save(true), 15)], 6)


class Travel:
	extends Prefs

	func build() -> void:
		var s := prefs("travel")
		var miles := str(s["unit"]) in ["mi", "mi_km", "own_mi"]
		var per := WorldPrefs.KM_PER_MILE if miles else 1.0
		var unit := I18n.t("mi") if miles else "km"
		var rows: Array = []
		for pc: Array in Atlas.PACES:
			var key := str(pc[0])
			var usual := float(pc[2 if miles else 3])
			var own := float(s[key]) > 0.0
			var value := UI.spin(1, 2000, 1, roundf(float(s[key]) / per) if own else usual, func(v: float) -> void:
				s[key] = 0.0 if absf(v - usual) < 0.01 else v * per
				later(), " " + unit)
			value.name = "Pace_" + key
			rows.append(SettingsKit.row(I18n.t(str(pc[1])), tr("Usual: %s per day") % ("%d %s" % [int(usual), unit]), value))
		var hours := UI.spin(1, 24, 1, float(s["hours"]) if float(s["hours"]) > 0.0 else 8.0, func(v: float) -> void:
			s["hours"] = 0.0 if absf(v - 8.0) < 0.01 else v
			later(), " h")
		hours.name = "Hours"
		rows.append(SettingsKit.row(tr("Hours of travel per day"), tr("Usual: 8 hours"), hours))
		add(tr("Travel pace of the world"), rows, tr("On foot, without a mount. A campaign that has its own pace on its map keeps it."))

# ================================================================ players

class Players:
	extends Prefs

	func build() -> void:
		var s := prefs("players")
		add(tr("What the players know"), [choice(tr("New places and regions"), tr("What the players of all campaigns know about a place you create."),
			[[tr("Nothing yet"), "unknown"], [tr("They heard of it (“?”)"), "rumour"], [tr("They know it"), "known"]], s, "new_state"),
			switch(tr("Hide unknown people"), tr("Players do not read the name of an NPC before you mark the person as known in the wiki."), s, "hide_npcs", true,
				tr("Applies to the initiative on the player display and the phones, and to names that are linked in texts for the players. A name you simply typed into a text stays as it is."))]
			+ ([_name(s)] if bool(s["hide_npcs"]) else []))
		var modes: Array = [[tr("As each campaign says"), ""], [tr("Always"), "on"], [tr("Never"), "off"]]
		add(tr("On the phones of the players"), [
			choice(tr("What we know (wiki)"), tr("The entries the players know."), modes, s, "wiki"),
			choice(tr("World maps"), tr("“Always” opens every map of this world."), modes, s, "maps"),
			switch(tr("Date of the game"), tr("The day in your calendar, at the top of the page."), s, "date")],
			tr("Applies to every campaign of this world. The phones never get what is only for you."))

	func _name(s: Dictionary) -> Control:
		var e := UI.line_edit(I18n.t("Unknown person"), str(s["npc_name"]), func(t: String) -> void:
			s["npc_name"] = t
			later())
		e.name = "NpcName"
		e.custom_minimum_size.x = UI.s(240)
		e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		return SettingsKit.row(tr("Shown instead"), "", e)


class Start:
	extends Prefs

	func build() -> void:
		var s := prefs("start")
		add("", [switch(tr("New campaigns start with this"), tr("Every campaign can change it afterwards. Existing campaigns stay as they are."), s, "on", true)])
		if not bool(s["on"]):
			return
		var rules := CampaignRules.form(s["rules"], later)
		rules.name = "RulesForm"
		add(tr("House rules"), [UI.margin(rules, 14)])
		var modules: Dictionary = s["modules"]
		var form := CampaignSettings.modules_form(func(key: String) -> bool: return bool(modules.get(key, true)),
			func(key: String, on: bool) -> void:
				modules[key] = on
				later())
		add(tr("Areas of a campaign"), [UI.margin(form["control"], 14)])

# ================================================================ content

class Allowed:
	extends Prefs
	const KINDS := [["species", "Species"], ["class", "Classes"], ["spell", "Spells"], ["magic_item", "Magic items"]]

	func build() -> void:
		var banned: Dictionary = prefs("compendium")["banned"]
		add_child(UI.muted(tr("What you take out here is not offered in this world: not in the compendium, not on character sheets, not in loot. Characters who already have it keep it."), true))
		var rows: Array = []
		for k: Array in KINDS:
			var type := str(k[0])
			var gone: Dictionary = banned.get(type, {})
			var pick := UI.button(tr("Choose …"), "list-checks", _pick.bind(type, I18n.t(str(k[1]))))
			pick.name = "Pick_" + type
			var hint := tr("Everything exists") if gone.is_empty() else (tr("1 does not exist here") if gone.size() == 1 else tr("%d do not exist here") % gone.size())
			rows.append(SettingsKit.buttons(I18n.t(str(k[1])), hint, [pick]))
			if not gone.is_empty():
				var flow := UI.flow([], 6)
				flow.name = "Gone_" + type
				var slugs := gone.keys()
				slugs.sort_custom(func(a: String, b: String) -> bool: return str(gone[a]).naturalnocasecmp_to(str(gone[b])) < 0)
				for slug: String in slugs:
					var chip := UI.chip(str(gone[slug]) + "  ×", true, func(_on: bool) -> void: set_gone(type, slug, "", false))
					chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
					chip.tooltip_text = tr("Allow it again")
					flow.add_child(chip)
				rows.append(UI.margin(flow, 14))
		add("", rows)

	func set_gone(type: String, slug: String, title: String, gone: bool) -> void:
		var banned: Dictionary = prefs("compendium")["banned"]
		if not banned.get(type) is Dictionary:
			banned[type] = {}
		if gone:
			banned[type][slug] = title
		else:
			(banned[type] as Dictionary).erase(slug)
		save(true)

	## [[slug, title]] of everything there is, from the compendia and the rules of the character sheets.
	static func everything(type: String) -> Array:
		var found := {}
		for row: Dictionary in Compendium.search("", [type], 0, {"all": true}):
			var slug := WorldPrefs.slug(row)
			if not found.has(slug):
				found[slug] = str(row["name"])
		for info: Dictionary in RuleSets.list():
			var rs := RuleSets.get_set(str(info["id"]))
			if rs == null:
				continue
			for slug: Variant in rs.table({"species": "species", "class": "classes", "spell": "spells", "magic_item": "magic_items"}[type]):
				if not found.has(str(slug)):
					found[str(slug)] = rs.name_of(type, str(slug))
		var out: Array = []
		for slug: String in found:
			out.append([slug, found[slug]])
		out.sort_custom(func(a: Array, b: Array) -> bool: return str(a[1]).naturalnocasecmp_to(str(b[1])) < 0)
		return out

	func _pick(type: String, title: String) -> void:
		var all := everything(type)
		if all.is_empty():
			App.toast(tr("No compendium with this content is installed."), "warning")
			return
		var gone: Dictionary = WorldPrefs.banned(wid, type).duplicate()
		var list := UI.vbox([], 2)
		var note := UI.muted("", true)
		var fill := func(q: String) -> void:
			UI.clear(list)
			var hits := all.filter(func(e: Array) -> bool: return q.strip_edges().is_empty() or str(e[1]).to_lower().contains(q.strip_edges().to_lower()))
			for e: Array in hits.slice(0, PICK_MAX):
				var cb := UI.check(str(e[1]), not gone.has(e[0]), func(on: bool) -> void:
					if on:
						gone.erase(e[0])
					else:
						gone[e[0]] = e[1])
				cb.name = "Item_" + str(e[0]).validate_node_name()
				cb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				list.add_child(cb)
			note.text = tr("%d more – search to find them.") % (hits.size() - PICK_MAX) if hits.size() > PICK_MAX else ""
			note.visible = not note.text.is_empty()
		var scroll := UI.scroll(list)
		scroll.custom_minimum_size.y = UI.s(380)
		fill.call("")
		UI.dialog(self, title, UI.vbox([UI.muted(tr("Ticked = exists in this world."), true), UI.search_box(tr("Search"), fill), scroll, note], 10), func() -> void:
			prefs("compendium")["banned"][type] = gone
			save(true), tr("OK"), 460)


class Languages:
	extends Prefs

	func build() -> void:
		var s := prefs("languages")
		var list: Array = s["list"]
		var rows: Array = []
		for i in list.size():
			if not list[i] is Dictionary:
				continue
			var l: Dictionary = list[i]
			var name := UI.line_edit(tr("Name of the language"), str(l.get("name", "")), func(t: String) -> void:
				l["name"] = t
				later())
			name.name = "Name_%d" % i
			var note := UI.line_edit(tr("Script, who speaks it …"), str(l.get("note", "")), func(t: String) -> void:
				l["note"] = t
				later())
			for e: LineEdit in [name, note]:
				e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			note.size_flags_stretch_ratio = 1.5
			rows.append(UI.margin(UI.hbox([name, note, UI.icon_button("trash-2", tr("Remove"), func() -> void:
				list.remove_at(i)
				save(true), 15)], 8), 10))
		if rows.is_empty():
			rows.append(UI.margin(UI.muted(tr("No language of its own yet. The languages of the rules are always there."), true), 14))
		add(tr("Languages of this world"), rows, tr("They can be chosen on character sheets and for people, cultures and species in the wiki."))
		var more := UI.button(tr("New language"), "plus", func() -> void:
			list.append({"name": "", "note": ""})
			save(true))
		more.name = "AddLanguage"
		more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(more)
		add("", [switch(tr("Only these languages"), tr("The languages of the rules are not offered for new characters. What a character already speaks stays."), s, "only", true)])
		_peoples(s)

	func _peoples(s: Dictionary) -> void:
		var top: Array = [switch(tr("Languages follow the people"), tr("A dwarf speaks Dwarvish, a gnome Gnomish: chosen by itself as soon as a person or a new character gets its people. You can still change it."), s, "follow", true)]
		if not bool(s["follow"]):
			add(tr("Who speaks what"), top)
			return
		var every: Array = [[tr("Nothing in common"), ""]]
		for l: Array in WorldTongues.all(wid):
			every.append([l[1], l[0]])
		top.append(choice(tr("Everyone also speaks"), "", every, s, "everyone"))
		var quiet := WorldTongues.silent(wid)
		if not quiet.is_empty():
			var fill := UI.button(tr("Fill in"), "check", func() -> void:
				if WorldPrefs.refuse(wid):
					return
				App.toast(tr("Languages filled in: %d") % WorldTongues.fill_in(wid), "success")
				rebuild.call_deferred())
			fill.name = "FillIn"
			top.append(SettingsKit.buttons(tr("People in the wiki without a language: %d") % quiet.size(), tr("They get the languages of their people."), [fill]))
		add(tr("Who speaks what"), top)
		var rows: Array = []
		var done := {}
		for p: Dictionary in Wiki.pages(wid, "culture"):
			var id := str(p["id"])
			var slug := WorldTongues.species(str(p["title"]))
			var list := WorldTongues.on_page(p)
			if not list.is_empty():
				done[slug] = true
			rows.append(_people(str(p["title"]), tr("Page in the wiki"), list if not list.is_empty() else WorldTongues.of(wid, slug)["list"], not list.is_empty(), func(to: Variant) -> void:
				var n := Notes.get_note(id)
				if n.is_empty() or WorldPrefs.refuse(wid):
					return
				WorldTongues.put(n, to if to is Array else [])
				Notes.save_note(n)
				rebuild.call_deferred()))
		var gone := WorldPrefs.banned(wid, "species")
		var known := {}
		for e: Array in Allowed.everything("species") + GenEngine.species_list().map(func(x: Dictionary) -> Array: return [x["key"], x["label"]]):
			var slug := WorldTongues.species(str(e[0]))
			if gone.has(e[0]) or done.has(slug) or known.has(slug):
				continue
			known[slug] = str(e[1])
		var order := known.keys()
		order.sort_custom(func(a: String, b: String) -> bool: return str(known[a]).naturalnocasecmp_to(str(known[b])) < 0)
		for slug: String in order:
			rows.append(_people(str(known[slug]), "", WorldTongues.of(wid, slug)["list"], WorldTongues.own(wid).has(slug), func(to: Variant) -> void:
				if to is Array:
					s["species"][slug] = to
				else:
					(s["species"] as Dictionary).erase(slug)
				save(true)))
		add(tr("Languages of the peoples"), rows, tr("Your own peoples appear here as soon as they have a page “People & culture” in the wiki or an entry in the compendium."))

	## A people and what it speaks. put(null) = as usual again.
	func _people(title: String, sub: String, list: Array, changed: bool, set_to: Callable) -> Control:
		var b := UI.button(WorldTongues.text(list) if not list.is_empty() else tr("No language of its own"), "chevron-down")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.name = "Speaks_" + WorldTongues.species(title).validate_node_name()
		b.custom_minimum_size.x = UI.s(270)
		b.clip_text = true
		b.pressed.connect(func() -> void:
			var items: Array = []
			if changed:
				items.append_array([[tr("As usual"), "undo-2", set_to.bind(null)], null])
			for l: Array in WorldTongues.all(wid):
				if l[0] == WorldTongues.COMMON:
					continue
				var on := list.has(l[0])
				items.append([l[1], "", set_to.bind(list.filter(func(x: Variant) -> bool: return x != l[0]) if on else list + [l[0]]), {"checked": on}])
			var fresh := WorldTongues.suggest(title)
			items.append_array([null, [tr("New language …"), "plus", func() -> void:
				UI.prompt(self, tr("New language"), tr("Name of the language"), fresh, func(t: String) -> void:
					var n := t.strip_edges()
					if n.is_empty() or WorldPrefs.refuse(wid):
						return
					if WorldTongues.key(n) == n and not WorldPrefs.languages(wid).has(n):
						(prefs("languages")["list"] as Array).append({"name": n, "note": title})
						Wiki.save_world(Wiki.get_world(wid))
					set_to.call([WorldTongues.key(n)]))]])
			UI.context_menu(b, items))
		return SettingsKit.row(title, sub, b)


class Names:
	extends Prefs

	func build() -> void:
		var s := prefs("names")
		var list: Array = s["list"]
		add_child(UI.muted(tr("Your own names for a people or a region. The generators and new NPCs use them; a list for a people is taken for everyone of that people."), true))
		var species: Array = [[tr("Everyone"), ""]]
		for e: Dictionary in GenEngine.species_list():
			species.append([str(e["label"]), str(e["key"])])
		for i in list.size():
			if not list[i] is Dictionary:
				continue
			var l: Dictionary = list[i]
			var title := UI.line_edit(tr("e.g. “Northern folk”"), str(l.get("name", "")), func(t: String) -> void:
				l["name"] = t
				later())
			title.name = "ListName_%d" % i
			title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			var who := UI.option(species, str(l.get("species", "")), func(v: Variant) -> void:
				l["species"] = str(v)
				save())
			who.tooltip_text = tr("Which people have these names")
			var columns := UI.hbox([], 10)
			for k: Array in [["f", tr("First names, women")], ["m", tr("First names, men")], ["last", tr("Surnames")]]:
				var key := str(k[0])
				var e := UI.text_edit("\n".join(PackedStringArray(WorldPrefs.names_of(l, key))), tr("One per line"), 130, func(t: String) -> void:
					l[key] = _split(t)
					later())
				e.name = "%s_%d" % [key, i]
				e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				var column := UI.vbox([UI.label(str(k[1]), "Small"), e], 4)
				column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				columns.add_child(column)
			var sample := UI.muted("", true)
			sample.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			sample.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var test := UI.button(tr("Try it##names"), "dices", func() -> void:
				var r := RandomNumberGenerator.new()
				r.randomize()
				var out := PackedStringArray()
				if not (WorldPrefs.names_of(l, "f") + WorldPrefs.names_of(l, "m")).is_empty():
					for n in 4:
						out.append(GenNames._own_name(l, "f" if n % 2 == 0 else "m", r, true))
				sample.text = " · ".join(out) if not out.is_empty() else tr("Write a few first names first."), "Flat")
			var similar := UI.check(tr("Also invent similar names (from 5 first names)"), bool(l.get("similar", false)), func(on: bool) -> void:
				l["similar"] = on
				save())
			add("", [UI.margin(UI.vbox([UI.hbox([title, who, UI.icon_button("trash-2", tr("Remove list …"), func() -> void:
				UI.confirm(self, tr("Remove list"), tr("Remove the name list “%s”?") % str(l.get("name", "")), func() -> void:
					list.erase(l)
					save(true), tr("Remove")), 15)], 8), columns, similar, UI.hbox([test, sample], 8)], 10), 14)])
		var more := UI.button(tr("New name list"), "plus", func() -> void:
			list.append({"id": Store.new_id(), "name": tr("Name list %d") % (list.size() + 1), "species": "", "f": [], "m": [], "last": [], "similar": false})
			save(true))
		more.name = "AddNames"
		more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(more)
		if not list.is_empty():
			add("", [switch(tr("Only these names"), tr("The built-in names are no longer used for random people."), s, "only")])

	## Lines or commas, both are how people paste names.
	static func _split(t: String) -> Array:
		var out: Array = []
		for line in t.replace(",", "\n").replace(";", "\n").split("\n", false):
			if not line.strip_edges().is_empty() and not out.has(line.strip_edges()):
				out.append(line.strip_edges())
		return out


class Tables:
	extends Prefs

	func build() -> void:
		var s := prefs("tables")
		var loot: Array = [[tr("None"), ""]]
		for t: Dictionary in LootTables.list():
			loot.append([str(t["name"]), str(t["id"])])
		var meet: Array = [[tr("None (suggestions of the generator)"), ""]]
		meet.append_array(CampaignTableRoll.menu_rows())
		var rows: Array = []
		for k: Array in [["loot", tr("Loot"), tr("For defeated creatures that have no table of their own and fit no rule."), loot, {"tab": "loot"}],
				["meet", tr("Encounters"), tr("On journeys, for regions and maps without a table of their own. Prepared encounters still come first."), meet, {"section": "tables"}]]:
			if not (k[3] as Array).any(func(e: Array) -> bool: return e[1] == s[k[0]]):
				(k[3] as Array).append([tr("Deleted table"), s[k[0]]])
			var o := UI.option(k[3], s[k[0]], func(v: Variant) -> void:
				s[k[0]] = str(v)
				save())
			o.name = "Table_" + str(k[0])
			o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			o.fit_to_longest_item = false
			o.clip_text = true
			o.custom_minimum_size.x = UI.s(290)
			rows.append(SettingsKit.row(str(k[1]), str(k[2]), UI.hbox([o, UI.icon_button("square-pen", tr("Edit the tables"), func() -> void: App.navigate("generators", k[4]), 16)], 4)))
		add("", rows)
		var sets := UI.option(GenLists.sets().map(func(e: Dictionary) -> Array: return [str(e["name"]), str(e["id"])]), GenLists.preset(wid), func(v: Variant) -> void: GenLists.set_preset(wid, str(v)))
		sets.name = "Set"
		sets.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		sets.fit_to_longest_item = false
		sets.clip_text = true
		sets.custom_minimum_size.x = UI.s(290)
		add(tr("Generators"), [SettingsKit.row(tr("Selection of lists"), tr("Which lists the generators draw from in this world. In the generators you can choose another one at any time."),
			UI.hbox([sets, UI.icon_button("square-pen", tr("Edit the lists"), func() -> void: App.navigate("generators", {"tab": "lists"}), 16)], 4))])


class Guard:
	extends Prefs

	func build() -> void:
		var s := prefs("guard")
		add("", [switch(tr("Protect against changes"), tr("Maps, regions, places, wiki pages and these settings can only be read until you switch this off."), s, "locked", false,
			tr("Playing goes on as usual: the party, the veil, what the players know, the date and the entries of a single campaign can still be changed. A sync or an update of the world package still brings changes.")),
			switch(tr("Put into the archive"), tr("The world and its campaigns no longer show on the start page. Nothing is deleted."), s, "archived", false,
				tr("You still find it through the list of worlds: click the name at the top of this window."))])
