class_name AtlasStrollPages
extends RefCounted
## The card "Ways in the town" (footprints on the map of a town): who goes where, how many minutes that takes, through which
## districts, and whether something happens there (AtlasStroll).


static func travel(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	var map_id := panel.canvas.map_id
	var m := Atlas.get_map(cid, map_id)
	var state: Dictionary = Atlas.state(cid)["travel"]
	box.add_child(UI.h3(I18n.t("Ways in the town")))
	if panel.who != "" and AtlasStroll.group(cid, panel.who).is_empty():
		panel.who = ""
	box.add_child(_who(panel))
	var way := panel.canvas.route
	if way.size() < 2:
		box.add_child(UI.muted(I18n.t("Click where they go. The way follows the streets; with ⌥ / Alt a click goes straight on."), true))
		if str(AtlasStroll.spot(cid, panel.who).get("map_id", "")) == map_id:
			box.add_child(UI.muted(I18n.t("Or right-click a place: “Go here”."), true))
	else:
		_way(panel, box, way)
	if not Atlas.has_scale(m):
		var cross := UI.spin(1, 600, 1, AtlasStroll.cross(cid, map_id), func(v: float) -> void:
			m["cross"] = v
			panel.save_quiet("cross"))
		cross.name = "Cross"
		cross.suffix = I18n.t("min##minutes")
		cross.editable = not WorldPrefs.locked_for(cid)
		cross.tooltip_text = I18n.t("So long the party walks from the left edge of the map to the right one. A scale is more exact.")
		var scale := UI.icon_button("ruler", I18n.t("Set scale …"), panel._start_scale, 16)
		box.add_child(UI.form_row(I18n.t("Across"), UI.expand(UI.hbox([UI.expand(cross, true, false), scale], 4), true, false), 78))
	if not str(AtlasStroll.spot(cid, panel.who).get("map_id", "")) == map_id:
		_come_in(panel, box)
	elif way.size() < 2:
		_wait(panel, box)
	var last := AtlasStroll.last(cid, map_id)
	if not last.is_empty() and way.size() < 2:
		var card := AtlasLandPages.day_card(panel, map_id, last["day"], 0)
		card.name = "LastWay"
		box.add_child(card)
	if way.size() < 2:
		_everybody(panel, box)
		var suggest := UI.toggle(I18n.t("Suggest encounters"), bool(state["suggest"]), func(on: bool) -> void:
			state["suggest"] = on
			panel.save_quiet())
		suggest.tooltip_text = I18n.t("How likely they are is up to the safety of the district.")
		box.add_child(suggest)
	if CampaignSettings.module_on(cid, "calendar") and panel.who.is_empty():
		var clock := UI.toggle(I18n.t("The clock moves on"), bool(state["town_clock"]), func(on: bool) -> void:
			state["town_clock"] = on
			panel.save_quiet())
		clock.name = "TownClock"
		box.add_child(clock)


static func _who(panel: AtlasPanel) -> Control:
	var cid := panel.cid
	var items: Array = [[AtlasStroll.title(cid, ""), ""]]
	for g: Dictionary in AtlasStroll.groups(cid):
		items.append([AtlasStroll.title(cid, str(g["id"])), str(g["id"])])
	var pick := UI.option(items, panel.who, func(v: Variant) -> void:
		panel.who = str(v)
		panel.canvas.clear_route())
	pick.name = "Who"
	pick.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	pick.fit_to_longest_item = false
	pick.clip_text = true
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var some := UI.icon_button("user-plus", I18n.t("Split the party …"), split_dialog.bind(panel), 16)
	some.name = "Split"
	some.disabled = CampaignOps.party_of(cid).size() < 2 or AtlasStroll.spot(cid, "").is_empty()
	return UI.form_row(I18n.t("Who goes"), UI.expand(UI.hbox([pick, some], 4), true, false), 78)


static func _way(panel: AtlasPanel, box: VBoxContainer, way: PackedVector2Array) -> void:
	var cid := panel.cid
	var map_id := panel.canvas.map_id
	var m := Atlas.get_map(cid, map_id)
	var from := AtlasStroll.time_of(cid, panel.who)
	var plan := AtlasStroll.plan(cid, map_id, way, AtlasStroll.is_night(cid, from))
	var big := UI.h2(AtlasStroll.text(float(plan["minutes"])))
	big.name = "Minutes"
	big.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(big)
	var line := PackedStringArray()
	if Atlas.has_scale(m):
		line.append(Atlas.length_text(m, way, cid))
	if from >= 0:
		line.append(I18n.t("there at %s") % CalendarDef.time_text(from + maxi(1, roundi(float(plan["minutes"]))), CampaignCalendar.defn(cid)))
	if not line.is_empty():
		box.add_child(_plain(UI.muted(" · ".join(line), true)))
	var target := AtlasTrip.place_near(cid, map_id, way[way.size() - 1])
	var hours := AtlasTown.hours_text(cid, AtlasTown.page_of(target)) if not target.is_empty() else ""
	if not hours.is_empty():
		box.add_child(AtlasLandPages._line("clock", "%s: %s" % [target["name"], hours]))
	for p: Dictionary in plan["parts"]:
		if float(p["minutes"]) < 0.5 and (plan["parts"] as Array).size() > 1:
			continue
		var step: Array = p["step"]
		var t := "%s · %s" % [p["title"], AtlasStroll.text(float(p["minutes"]))]
		box.add_child(AtlasLandPages._line("map-pin", t + (" · " + I18n.t(str(step[1])) if not step.is_empty() else ""), Color(str(step[3])) if not step.is_empty() else AppTheme.MUTED))
	if float(plan["chance"]) > 0.0 and bool((Atlas.state(cid)["travel"] as Dictionary)["suggest"]):
		box.add_child(_plain(UI.muted(I18n.t("Chance of an encounter: %d %%") % maxi(1, roundi(float(plan["chance"]))), true)))
	box.add_child(panel._tv_toggle())
	var go := UI.primary(I18n.t("Go##walk"), "footprints", panel.stroll)
	go.name = "Go"
	box.add_child(go)
	box.add_child(UI.button(I18n.t("Delete the way"), "x", func() -> void: panel.canvas.clear_route(), "Flat"))


## Whoever is not on this map yet: at the gate, or where the GM clicks.
static func _come_in(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	var town := AtlasNest.owner(cid, panel.canvas.map_id)
	box.add_child(_plain(UI.muted(I18n.t("%s: not on this map yet.") % AtlasStroll.title(cid, panel.who), true)))
	box.add_child(entrances(panel, town, panel.who))


## Buttons for the gates of a town; -> after the click the map of the town is open.
static func entrances(panel: AtlasPanel, town: Dictionary, who: String) -> Control:
	var cid := panel.cid
	var row := UI.flow([], 4)
	row.name = "Entrances"
	var shut := CampaignSettings.module_on(cid, "calendar")
	for p: Dictionary in AtlasStroll.gates(cid, town).slice(0, 4):
		var id := str(p["id"])
		var closed := shut and AtlasTown.closed_places(cid, str(p["map_id"])).has(id)
		var b := UI.button(str(p["name"]) + (" (%s)" % I18n.t("closed##gate") if closed else ""), str(p["icon"]), func() -> void: panel.enter_town(who, town, id), "", AtlasTown.hours_text(cid, AtlasTown.page_of(p)))
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.name = "Gate_" + id.validate_node_name()
		row.add_child(b)
	var middle := UI.button(I18n.t("Into the middle"), "crosshair", func() -> void: panel.enter_town(who, town, ""), "", I18n.t("You can move the marker afterwards. A place of the kind “Town gate” becomes an entrance here."))
	middle.name = "Middle"
	row.add_child(middle)
	return row


static func _wait(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	if not CampaignSettings.module_on(cid, "calendar"):
		return
	var row := UI.flow([], 4)
	for n: int in [10, 60, 240]:
		var b := UI.button(I18n.t("%d min") % n if n < 60 else I18n.t("%d h") % (n / 60), "", func() -> void: panel.stroll_wait(n), "", I18n.t("Time passes where they are. The district may have an encounter for them."))
		b.name = "Wait%d" % n
		row.add_child(b)
	box.add_child(UI.form_row(I18n.t("Stay here"), row, 78))


## Where the parts of the party are, when it is split.
static func _everybody(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	if AtlasStroll.groups(cid).is_empty():
		return
	var rows := UI.vbox([], 4)
	rows.name = "Everybody"
	for who: String in [""] + AtlasStroll.groups(cid).map(func(g: Dictionary) -> String: return str(g["id"])):
		var at := AtlasStroll.spot(cid, who)
		var p := Atlas.get_place(cid, str(at.get("place_id", "")))
		var where := str(p.get("name", "")) if not p.is_empty() else str(AtlasLand.region_at(cid, str(at.get("map_id", "")), Store.v2(at.get("pos", []))).get("name", Atlas.get_map(cid, str(at.get("map_id", ""))).get("name", "")))
		var t := AtlasStroll.time_of(cid, who)
		var now := AtlasStroll.time_of(cid, "")
		var ahead := t > now
		var b := UI.button(AtlasStroll.names(cid, who) if not who.is_empty() or not AtlasStroll.names(cid, "").is_empty() else AtlasStroll.title(cid, ""), "users", func() -> void: panel.show_who(who), "Flat", I18n.t("Show them on the map"))
		AtlasTray._flat(b)
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var line: Array = [b]
		if ahead:
			var tick := UI.icon_button("clock", I18n.t("Set the clock to %s: everybody has got that far") % CalendarDef.time_text(t, CampaignCalendar.defn(cid)), func() -> void: AtlasStroll.catch_up(cid, who), 15)
			tick.name = "CatchUp"
			line.append(tick)
		if not who.is_empty():
			var back := UI.icon_button("users-round", I18n.t("Back to the party"), func() -> void: AtlasStroll.join(cid, who), 15)
			back.name = "Join"
			line.append(back)
		rows.add_child(UI.hbox(line, 2))
		rows.add_child(UI.margin(_plain(UI.muted(where + (" · " + I18n.t("there at %s") % CalendarDef.time_text(t, CampaignCalendar.defn(cid)) if ahead else ""), true)), 26, 0))
	box.add_child(UI.section(I18n.t("Where everybody is"), rows))


static func split_dialog(panel: AtlasPanel) -> void:
	var cid := panel.cid
	var all := CampaignOps.party_of(cid)
	var chosen := {}
	var rows := UI.vbox([UI.muted(I18n.t("Who goes their own way? They get a marker of their own and start where they are now."), true)], 6)
	rows.name = "SplitForm"
	for ch: Dictionary in all:
		var id := str(ch["id"])
		var c := UI.check(str(ch["name"]), false, func(on: bool) -> void:
			chosen[id] = on)
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		c.name = "Ch_" + id.validate_node_name()
		rows.add_child(c)
	UI.dialog(panel, I18n.t("Split the party"), rows, func() -> void:
		var ids := chosen.keys().filter(func(id: String) -> bool: return chosen[id])
		if ids.is_empty():
			return
		var made := AtlasStroll.split(cid, ids)
		if made.is_empty():
			App.toast(I18n.t("Somebody has to stay with the party marker."), "warning")
			return
		panel.show_who(made), I18n.t("Split##party"), 380)


static func _plain(l: Label) -> Label:
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l
