class_name WorldLorePages
extends RefCounted
## Pages of the world window that work with the wiki: festivals, chronicle, gods, factions – and "Templates & reset".


static func make(key: String) -> WorldPages.Page:
	match key:
		"feasts": return Feasts.new()
		"chronicle": return Chronicle.new()
		"gods": return Gods.new()
		"factions": return Factions.new()
		"reuse": return Reuse.new()
	return null


static func _said(t: String, kind: String = "") -> Label:
	var l := UI.label(t, kind)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


static func open_page(wid: String, id: String) -> void:
	App.navigate("wiki", {"world_id": wid, "page_id": id})


class Feasts:
	extends WorldMorePages.Prefs

	func build() -> void:
		WorldEntries.read_all(wid)
		var cid := CampaignCalendar.for_world(wid)
		var def := CampaignCalendar.defn(cid)
		var today := CalendarDef.day_of_minute(CampaignCalendar.now(cid))
		add_child(UI.muted(tr("Festivals stand in the calendars of all campaigns of this world. They can be held everywhere or only in some regions and towns; then a campaign is reminded only while its party is there. Every festival has its entry in the wiki."), true))
		var rows: Array = []
		var all := WorldFeasts.list(wid)
		var next := {}
		for f: Dictionary in all:
			next[f] = WorldFeasts.next_day(def, f, today)
		all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var x := int(next[a]) if int(next[a]) >= 0 else 1 << 40
			var y := int(next[b]) if int(next[b]) >= 0 else 1 << 40
			return x < y)
		for f: Dictionary in all:
			var info := PackedStringArray([WorldFeasts.rule_text(def, f)])
			info.append(WorldFeasts.place_text(f) if not WorldFeasts.places(f).is_empty() else tr("everywhere"))
			if Notes.has_note(str(f.get("god", ""))):
				info.append(tr("for %s") % WorldLocal.title(str(f["god"])))
			if int(next[f]) >= 0 and not Atlas.is_world(cid):
				info.append(tr("next: %s") % CalendarDef.short_date_text(def, int(next[f]) * CalendarDef.MIN_PER_DAY))
			var row := SettingsKit.buttons(str(f.get("title", "")), " · ".join(info), [
				UI.icon_button("book-open", tr("Page in the wiki"), func() -> void: WorldEntries.open_feast(wid, f), 16),
				UI.icon_button("pencil", tr("Edit"), func() -> void: WorldFeasts.edit(self, wid, f), 16),
				UI.icon_button("trash-2", tr("Remove"), func() -> void:
					UI.confirm(self, tr("Remove festival"), tr("Remove “%s” from the calendars? Its wiki page stays.") % str(f.get("title", "")), func() -> void: WorldFeasts.remove(wid, str(f["id"])), tr("Remove")), 16)])
			rows.append(named(row, "Feast_" + str(f.get("id", "")).validate_node_name()))
		if not rows.is_empty():
			add("", rows)
		var more := UI.button(tr("New festival"), "plus", func() -> void: WorldFeasts.edit(self, wid, {}))
		more.name = "AddFeast"
		var line := UI.flow([more], 8)
		if rows.is_empty():
			line.add_child(UI.button(tr("Take examples"), "sparkles", _examples, "Flat"))
		add_child(line)

	func _examples() -> void:
		if WorldPrefs.refuse(wid):
			return
		var def := CampaignCalendar.defn(CampaignCalendar.for_world(wid))
		var last := (def["weekdays"] as Array).size() - 1
		var list: Array = [{"title": tr("Market day"), "rule": "week", "weekday": last, "remind": false}]
		if not (def["moons"] as Array).is_empty():
			list.append({"title": tr("Night of the blood moon"), "rule": "moon", "every": 13, "sky": "blood"})
		if not CalendarDef.is_counter(def):
			var seasons := {}
			for i in (def["months"] as Array).size():
				var s := str(def["months"][i]["season"])
				if not seasons.has(s):
					seasons[s] = i + 1
			if seasons.has("autumn"):
				list.append({"title": tr("Harvest festival"), "month": seasons["autumn"], "day": 1, "days": 3})
			if seasons.has("summer"):
				list.append({"title": tr("Great games"), "month": seasons["summer"], "day": 1, "every": 7, "days": 5})
		for f: Dictionary in list:
			WorldFeasts.save(wid, WorldFeasts.fill(f))


class Chronicle:
	extends WorldPages.Page

	func build() -> void:
		WorldEntries.read_all(wid)
		var cid := CampaignCalendar.for_world(wid)
		var def := CampaignCalendar.defn(cid)
		add_child(UI.muted(tr("The history of the world by years. Every event is a page in the wiki of the kind “Event”; what you write there with a year stands here."), true))
		var add_btn := UI.button(tr("New event …"), "plus", _new)
		add_btn.name = "AddHistory"
		add_child(UI.flow([add_btn, UI.button(tr("Eras …"), "hourglass", func() -> void: App.navigate("world", {"tab": "settings", "group": "calendar", "world_id": wid}), "Flat", tr("Eras are part of the calendar"))], 8))
		var events: Array = []
		var open: Array = []
		for n: Dictionary in Wiki.pages(wid, "event"):
			var y := str(Wiki.field(n, "year")).strip_edges()
			if y.is_valid_float():
				events.append([int(y.to_float()), n])
			else:
				open.append(n)
		events.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] if a[0] != b[0] else str(a[1]["title"]).naturalnocasecmp_to(str(b[1]["title"])) < 0)
		var eras := CalendarDef.eras(def)
		var parts: Array = [{"name": tr("Before the first era") if not eras.is_empty() else "", "from": -(1 << 40), "i": -1}]
		for i in eras.size():
			var e: Dictionary = eras[i].duplicate()
			e["i"] = i
			parts.append(e)
		for i in parts.size():
			var rows: Array = []
			for ev: Array in events:
				if ev[0] >= int(parts[i]["from"]) and (i == parts.size() - 1 or ev[0] < int(parts[i + 1]["from"])):
					rows.append(_row(ev[1], CalendarDef.year_text(def, ev[0])))
			if rows.is_empty() and int(parts[i]["i"]) < 0:
				continue
			var title := str(parts[i]["name"])
			if int(parts[i]["i"]) >= 0:
				var page := Notes.get_note(str(parts[i]["page"]))
				rows.push_front(SettingsKit.buttons(tr("From year %d") % int(parts[i]["from"]), WorldLorePages._first_line(page) if not page.is_empty() else tr("No page in the wiki yet"),
					[UI.button(tr("Open") if not page.is_empty() else tr("Create page"), "book-open", func() -> void: WorldEntries.open_era(wid, title, int(parts[i]["from"])), "Flat")]))
			add(title, rows)
		if events.is_empty() and open.is_empty():
			add_child(UI.muted(tr("Nothing has been written down yet."), true))
		if not open.is_empty():
			add(tr("Without a year"), open.map(func(n: Dictionary) -> Control: return _row(n, tr("Write a year on the page to give it a place here."))))

	func _row(n: Dictionary, sub: String) -> Control:
		var row := SettingsKit.buttons(str(n["title"]), sub, [UI.icon_button("book-open", tr("Open in the wiki"), func() -> void: WorldLorePages.open_page(wid, str(n["id"])), 16)])
		return named(row, "Event_" + str(n["id"]).validate_node_name())

	func _new() -> void:
		if WorldPrefs.refuse(wid):
			return
		var cid := CampaignCalendar.for_world(wid)
		var def := CampaignCalendar.defn(cid)
		var v := {"title": "", "text": "", "year": int(CalendarDef.split(def, CampaignCalendar.now(cid))["year"])}
		var said := UI.muted("")
		said.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var show := func() -> void: said.text = CalendarDef.year_text(def, int(v["year"]))
		show.call()
		var title := UI.line_edit(tr("e.g. The fall of the old capital"), "", func(t: String) -> void: v["title"] = t)
		title.name = "HistoryTitle"
		var year := UI.spin(-99999, 99999, 1, int(v["year"]), func(y: float) -> void:
			v["year"] = int(y)
			show.call())
		year.name = "HistoryYear"
		UI.dialog(self, tr("New event in the history"), UI.vbox([UI.form_row(tr("Title"), UI.expand(title, true, false), 90), UI.form_row(tr("Year"), UI.hbox([year, said], 8), 90),
			UI.form_row(tr("Text"), UI.expand(UI.text_edit("", tr("What happened? [[links]] work here too."), 110, func(t: String) -> void: v["text"] = t), true, false), 90)], 10), func() -> void:
				if str(v["title"]).strip_edges().is_empty():
					return
				var n := Wiki.create_page(wid, "event", str(v["title"]).strip_edges(), str(v["text"]))
				if not n.is_empty():
					Wiki.set_field(n, "year", str(v["year"]))
				rebuild.call_deferred(), tr("Create"), 520)


class Gods:
	extends WorldPages.Page

	func build() -> void:
		add_child(UI.muted(tr("The gods of this world. Characters choose one on their sheet, NPCs on their wiki page; festivals can be held in their honour."), true))
		var ctx := WikiSource.Ctx.new(wid)
		var rows: Array = []
		for n: Dictionary in WorldGods.list(wid):
			var id := str(n["id"])
			var info := PackedStringArray()
			var about := WorldGods.about(wid, n)
			if not about.is_empty():
				info.append(about)
			var days := WorldGods.feasts(wid, id).map(func(f: Dictionary) -> String: return str(f["title"]))
			if not days.is_empty():
				info.append(tr("Festivals: %s") % ", ".join(PackedStringArray(days)))
			var people := WikiComputed.count(ctx, n, "followers")
			if people > 0:
				info.append(tr("%d followers in the wiki") % people if people > 1 else tr("1 follower in the wiki"))
			rows.append(named(SettingsKit.buttons(str(n["title"]), " · ".join(info), [
				UI.icon_button("sparkles", tr("New festival in their honour"), func() -> void: WorldFeasts.edit(self, wid, {"god": id}), 16),
				UI.icon_button("pencil", tr("Edit"), func() -> void: WorldGods.edit(self, wid, id), 16),
				UI.icon_button("book-open", tr("Open in the wiki"), func() -> void: WorldLorePages.open_page(wid, id), 16)]), "God_" + id.validate_node_name()))
		if not rows.is_empty():
			add("", rows)
		var more := UI.button(tr("New deity"), "plus", func() -> void: WorldGods.edit(self, wid))
		more.name = "AddGod"
		more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(more)


class Factions:
	extends WorldMorePages.Prefs

	func build() -> void:
		var s := prefs("factions")
		var camps := Wiki.campaigns_of(wid)
		var items: Array = [[tr("Not set"), ""]]
		for st: Array in WorldFactions.steps(wid):
			items.append([st[1], st[0]])
		var rows: Array = []
		for n: Dictionary in Wiki.pages(wid, "faction") + Wiki.pages(wid, "house"):
			var id := str(n["id"])
			var only := str(n.get("campaign", ""))
			var line := UI.vbox([], 6)
			for c: Dictionary in camps:
				var cid := str(c["id"])
				if not only.is_empty() and only != cid:
					continue
				var now := WorldFactions.standing(cid, n)
				var own := items.duplicate()
				if not own.any(func(o: Array) -> bool: return o[1] == now):
					own.append([WorldFactions.label(wid, now) if not WorldFactions.label(wid, now).is_empty() else now, now])
				var o := UI.option(own, now, func(v: Variant) -> void: WorldFactions.put(cid, id, str(v)))
				o.name = "Standing_" + cid.validate_node_name()
				o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				o.tooltip_text = tr("How the party of “%s” stands with them") % str(c["name"])
				o.custom_minimum_size.x = UI.s(190)
				if camps.size() > 1:
					var who := WorldLorePages._said(str(c["name"]), "Small")
					who.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
					who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					line.add_child(UI.hbox([who, o], 8))
				else:
					line.add_child(o)
			var side := UI.hbox([line, UI.icon_button("book-open", tr("Open in the wiki"), func() -> void: WorldLorePages.open_page(wid, id), 16)], 6)
			rows.append(named(SettingsKit.row(str(n["title"]), "", side), "Faction_" + id.validate_node_name()))
		if rows.is_empty():
			add_child(UI.muted(tr("There are no factions in the wiki of this world yet."), true))
		else:
			add(tr("Reputation of the parties"), rows, tr("Every campaign has its own standing. The page of the faction in the wiki shows the one of the campaign you look at."))
		var more := UI.button(tr("New faction"), "plus", func() -> void:
			if WorldPrefs.refuse(wid):
				return
			var n := Wiki.create_page(wid, "faction", tr("New faction"))
			if not n.is_empty():
				App.navigate("wiki", {"world_id": wid, "page_id": str(n["id"]), "edit": true}))
		more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(more)
		_steps(s)
		add(tr("On the phones"), [switch(tr("Players see their reputation"), tr("On the page of a faction they know."), s, "phones")])

	func _steps(s: Dictionary) -> void:
		var list: Array = s["steps"]
		var box := UI.vbox([], 6)
		for i in list.size():
			var st: Dictionary = list[i]
			var e := UI.line_edit(tr("e.g. Sworn enemy"), str(st.get("name", "")), func(t: String) -> void:
				st["name"] = t
				later())
			e.name = "Step_%d" % i
			e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			var up := UI.icon_button("chevron-up", tr("Worse"), func() -> void:
				list.insert(i - 1, list.pop_at(i))
				save(true), 15)
			up.disabled = i == 0
			box.add_child(UI.hbox([UI.min_size(UI.muted(str(i + 1)), 22), e, up, UI.icon_button("trash-2", tr("Remove"), func() -> void:
				list.remove_at(i)
				save(true), 15)], 6))
		if list.is_empty():
			box.add_child(WorldLorePages._said(" → ".join(PackedStringArray(WorldFactions.usual().map(func(x: Array) -> String: return x[1]))), "Muted"))
			var own := UI.button(tr("Own names for the steps"), "pencil", func() -> void:
				s["steps"] = WorldFactions.usual().map(func(x: Array) -> Dictionary: return {"key": x[0], "name": x[1]})
				save(true), "Flat")
			own.name = "OwnSteps"
			box.add_child(UI.hbox([own]))
		else:
			box.add_child(UI.flow([UI.button(tr("Add step"), "plus", func() -> void:
				list.append({"key": "s_" + Store.new_id().left(8), "name": tr("Step %d##reputation") % (list.size() + 1)})
				save(true), "Flat"), UI.button(tr("The usual steps"), "rotate-ccw", func() -> void:
					s["steps"] = []
					save(true), "Flat")], 6))
		var sec := add(tr("Steps from the worst to the best"), [UI.margin(box, 14)])
		sec.name = "Steps"


class Reuse:
	extends WorldPages.Page

	func build() -> void:
		var save := UI.button(tr("Save as template …"), "save", func() -> void:
			var name_ := UI.line_edit(tr("Name"), str(Wiki.get_world(wid).get("name", "")))
			UI.dialog(self, tr("Save as template"), UI.vbox([name_, UI.min_size(UI.muted(tr("All settings of this window, without wiki pages, maps and campaigns."), true), 400)], 8), func() -> void:
				var title := name_.text.strip_edges()
				if title.is_empty():
					title = str(Wiki.get_world(wid).get("name", ""))
				if WorldReuse.store(wid, title):
					App.toast(tr("The template “%s” is saved.") % title, "success")
				rebuild.call_deferred(), tr("Save"), 440))
		save.name = "SaveTemplate"
		add(tr("Keep these settings"), [SettingsKit.buttons(tr("World template"), tr("Calendar, currency, measures and everything else you set up here, for your next world."), [save])])
		var rows: Array = []
		for t: Dictionary in WorldReuse.saved():
			rows.append(named(SettingsKit.buttons(str(t["name"]), "", [_take(str(t["name"]), func() -> Dictionary: return t["data"]),
				UI.icon_button("trash-2", tr("Delete template"), func() -> void:
					UI.confirm(self, tr("Delete template"), tr("Delete the world template “%s”?") % str(t["name"]), func() -> void:
						WorldReuse.forget(str(t["file"]))
						rebuild.call_deferred(), tr("Delete")), 16)]), "Template_" + str(t["file"]).get_basename().validate_node_name()))
		if not rows.is_empty():
			add(tr("Saved templates"), rows)
		var others: Array = []
		for w: Dictionary in WorldContext.worlds():
			if str(w["id"]) != wid:
				var id := str(w["id"])
				others.append(named(SettingsKit.buttons(str(w["name"]), "", [_take(str(w["name"]), func() -> Dictionary: return WorldReuse.collect(id))]), "World_" + id.validate_node_name()))
		if not others.is_empty():
			add(tr("Take over from another world"), others)
		add_child(UI.muted(tr("A single page goes back to how it was at the start with “Reset this page …” at its end."), true))

	func _take(name_: String, data: Callable) -> Button:
		var b := UI.button(tr("Take over …"), "download", func() -> void:
			if WorldPrefs.refuse(wid):
				return
			var d: Dictionary = data.call()
			var on := {}
			var box := UI.vbox([UI.min_size(UI.muted(tr("What you choose replaces the settings of this world. Purses are exchanged and dates keep day, month and year as far as they exist."), true), 480)], 6)
			var grid := GridContainer.new()
			grid.columns = 2
			grid.add_theme_constant_override("h_separation", UI.s(24))
			for part: String in WorldReuse.PARTS:
				if d.get(part) is Dictionary:
					on[part] = true
					var c := UI.check(I18n.t(str(WorldSettings.PAGES[part][0])), true, func(v: bool) -> void: on[part] = v)
					c.name = "Take_" + part
					grid.add_child(c)
			box.add_child(grid)
			UI.dialog(self, tr("Take over from “%s”") % name_, box, func() -> void:
				WorldReuse.apply(wid, d, on.keys().filter(func(k: String) -> bool: return on[k]))
				App.toast(tr("The settings are taken over."), "success"), tr("Take over"), 520))
		b.name = "Take"
		return b


static func _first_line(n: Dictionary) -> String:
	for l in str(n.get("body", "")).split("\n", false):
		var t := l.strip_edges()
		if not t.is_empty() and not t.begins_with("#"):
			return t.left(140)
	return I18n.t("Page in the wiki")
