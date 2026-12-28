class_name AtlasNewsPages
extends RefCounted
## The town at a glance (page "town" of the map card) and the windows for its state and its notice board (AtlasNews).


static func _plain(c: Control) -> Control:
	c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return c


static func _wide(c: Control) -> Control:
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


static func _row(text: String, icon: String, press: Callable, name: String, tip: String = "") -> Button:
	var b := UI.button(text, icon, press, "Flat", tip)
	b.name = name
	AtlasTray._flat(b)
	return b


static func town(panel: AtlasPanel, box: VBoxContainer) -> void:
	var cid := panel.cid
	var t := AtlasNest.owner(cid, panel.canvas.map_id)
	var n := AtlasTown.page_of(t)
	if n.is_empty():
		panel.set_mode.call_deferred("select")
		return
	var pid := str(n["id"])
	var wid := Atlas.world_of(cid)
	var locked := WorldPrefs.locked_for(cid)
	box.add_child(AtlasLandPages._back(panel, str(t["name"]), "landmark", panel.set_mode.bind("select")))
	if not panel.of_world():
		var state := AtlasNews.at(cid, pid)
		var b := _row(AtlasNews.text(cid, state) if not state.is_empty() else I18n.t("Everything as usual"), str(AtlasNews.info(str(state["key"]))[2]) if not state.is_empty() else "circle-check", state_dialog.bind(panel, pid), "TownState",
			I18n.t("Siege, festival, plague … changes prices, opening hours, encounters and mood"))
		box.add_child(UI.form_row(I18n.t("State##town"), UI.expand(b, true, false), 96))
		var board := AtlasNews.notices(cid, pid)
		box.add_child(UI.form_row(I18n.t("Notice board"), UI.expand(_row(I18n.t("%d notices") % board.size() if board.size() != 1 else I18n.t("1 notice"), "scroll", board_dialog.bind(panel, pid), "Board"), true, false), 96))
	# ---- facts
	var people := UI.spin(0, 10000000, 1, Store.i(Wiki.field(n, "population")), func(v: float) -> void:
		var now := Notes.get_note(pid)
		if not now.is_empty():
			Wiki.set_field(now, "population", int(v) if v > 0.0 else ""))
	people.name = "Population"
	people.editable = not locked
	box.add_child(UI.form_row(I18n.t("Population"), UI.expand(people, true, false), 96))
	var who := AtlasTown.rulers(pid)
	var ruler := _row(", ".join(PackedStringArray(who.map(func(w: Dictionary) -> String: return str(w["title"])))) if not who.is_empty() else I18n.t("Nobody yet …"), "crown", AtlasTownPages.pick_ruler.bind(panel, pid), "Ruler")
	ruler.disabled = locked
	box.add_child(UI.form_row(I18n.t("Ruled by"), UI.expand(ruler, true, false), 96))
	var pages := WorldLocal.chain(wid, pid)
	for v: Array in AtlasTownPages.value_options(wid, pid, pages.slice(1)):
		var key := str(v[0])
		var opt: OptionButton = v[2]
		opt.disabled = locked
		opt.item_selected.connect(func(_i: int) -> void:
			var now := WorldLocal.of(wid, pid)
			now[key] = str(UI.option_value(opt))
			WorldLocal.put(wid, pid, now)
			panel.canvas.forget_town())
		box.add_child(UI.form_row(str(v[1]), opt, 96))
	var level := CampaignMoney.prices(cid, pid)
	var facts := PackedStringArray([str(AtlasShop.money(cid, pid)["name"]), I18n.t("prices %d %%") % roundi(CampaignMoney.factor({"percent": level["percent"]}, "") * 100.0)])
	var money := _plain(UI.label(" · ".join(facts)))
	money.name = "Money"
	(money as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_wide(money)
	box.add_child(UI.form_row(I18n.t("Money"), money, 96))
	var feasts := WorldFeasts.list(wid).filter(func(f: Dictionary) -> bool:
		var where := WorldFeasts.places(f)
		return where.is_empty() or Array(pages).any(func(x: String) -> bool: return where.has(x)))
	if not feasts.is_empty():
		box.add_child(UI.form_row(I18n.t("Festivals"), _feasts(cid, wid, feasts), 96))
	if not locked:
		box.add_child(WorldLocal.card_row(panel, wid, pid))
	# ---- places and people
	var kinds := AtlasTownPages.kinds_row(panel.canvas)
	if kinds != null:
		box.add_child(UI.section(I18n.t("Places here"), kinds))
	var known := _people(cid, wid, panel.canvas.map_id, n)
	if known != null:
		box.add_child(UI.section(I18n.t("People"), known))
	if locked:
		box.add_child(AtlasPages.locked_note())
		return
	box.add_child(UI.section(I18n.t("Helpers"), UI.vbox([
		_row(I18n.t("Suggest places …"), "wand-sparkles", AtlasBuildPages.places.bind(panel), "SuggestPlaces"),
		_row(I18n.t("Owners and staff …"), "users", AtlasBuildPages.people.bind(panel), "SuggestPeople"),
		_row(I18n.t("Keep as a template …"), "save", AtlasBuildPages.keep.bind(panel), "KeepTemplate", I18n.t("To build another town from this one"))], 2)))


static func _feasts(cid: String, wid: String, feasts: Array) -> Control:
	var def := CampaignCalendar.defn(cid if not Atlas.is_world(cid) else CampaignCalendar.for_world(wid))
	var out := UI.vbox([], 2)
	out.name = "Feasts"
	for i in mini(feasts.size(), 4):
		var l := _plain(UI.label("%s – %s" % [feasts[i]["title"], WorldFeasts.rule_text(def, feasts[i])], "Small")) as Label
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		out.add_child(_wide(l))
	if feasts.size() > 4:
		out.add_child(_plain(UI.muted(I18n.t("and %d more") % (feasts.size() - 4))))
	return _wide(out)


## NPCs at the places of the map and those who live in the town (null = nobody).
static func _people(cid: String, _wid: String, map_id: String, n: Dictionary) -> Control:
	var rows: Array = []                     # [name, what, page id]
	var seen := {}
	for p: Dictionary in Atlas.places_of(cid, map_id):
		for id: Variant in p["npc_ids"]:
			var npc := NpcStore.get_npc(str(id))
			if not npc.is_empty() and not seen.has(str(npc["page_id"])):
				seen[str(npc["page_id"])] = true
				rows.append([str(npc["name"]), str(npc["occupation"]) + (", " if not str(npc["occupation"]).is_empty() else "") + str(p["name"]), str(npc["page_id"])])
	for r: Dictionary in Wiki.reverse(n):
		if str(r["rel"]) == "lives_in" and not seen.has(str(r["id"])):
			rows.push_front([str(r["title"]), "", str(r["id"])])
	if rows.is_empty():
		return null
	var out := UI.vbox([], 0)
	out.name = "People"
	for i in mini(rows.size(), 8):
		var e: Array = rows[i]
		out.add_child(_row(e[0] + (" – " + e[1] if not str(e[1]).is_empty() else ""), "user", func() -> void: App.navigate("wiki", {"note_id": e[2]}), "Person%d" % i, "%s\n%s" % [e[0], e[1]]))
	if rows.size() > 8:
		out.add_child(_plain(UI.muted(I18n.t("and %d more") % (rows.size() - 8))))
	return out

# ================================================================ state

static func state_dialog(panel: AtlasPanel, page_id: String) -> void:
	var cid := panel.cid
	var was: Dictionary = AtlasNews.of(cid, PackedStringArray([page_id]))
	var refs := {"e": was.duplicate(true) if not was.is_empty() else {}}
	var form := UI.vbox([], 8)
	form.name = "StateForm"
	var calendar := CampaignSettings.module_on(cid, "calendar")
	refs["fill"] = func() -> void:
		UI.clear(form)
		var e: Dictionary = refs["e"]
		if e.is_empty():
			form.add_child(UI.muted(I18n.t("Prices, opening hours and encounters as they are set."), true))
			return
		form.add_child(UI.muted(I18n.t(str(AtlasNews.info(str(e["key"]))[7])), true))
		for v: Array in [["price", I18n.t("Prices"), I18n.t("Percent of what things cost here otherwise")], ["risk", I18n.t("Encounters"), I18n.t("Percent of the usual chance of an encounter")]]:
			var sp := UI.spin(0, 1000, 10, float(e[v[0]]), func(x: float) -> void: e[v[0]] = x, "%")
			sp.name = "State_" + str(v[0])
			sp.tooltip_text = str(v[2])
			form.add_child(UI.form_row(str(v[1]), sp, 150))
		if calendar:
			var left := maxi(0, ceili((Store.i(e["until"]) - CampaignCalendar.now(cid)) / 1440.0)) if Store.i(e["until"]) > 0 else 0
			var days := UI.spin(0, 1000, 1, left, func(x: float) -> void: e["until"] = CampaignCalendar.now(cid) + int(x) * 1440 if x > 0.0 else 0)
			days.name = "StateDays"
			days.tooltip_text = I18n.t("0 = until you end it")
			form.add_child(UI.form_row(I18n.t("Ends after days"), days, 150))
		WorldMood.rows(form, e, func(_k: String, _t: Callable) -> String: return I18n.t("As usual##mood"))
	var items: Array = [[I18n.t("Everything as usual"), ""]]
	for s: Array in AtlasNews.STATES:
		items.append([I18n.t(str(s[1])), s[0]])
	var what := UI.option(items, str((refs["e"] as Dictionary).get("key", "")), func(v: Variant) -> void:
		refs["e"] = AtlasNews.blank(str(v)) if not str(v).is_empty() else {}
		(refs["fill"] as Callable).call_deferred())
	what.name = "StateKey"
	(refs["fill"] as Callable).call()
	UI.dialog(panel, I18n.t("State of %s") % WorldLocal.title(page_id), UI.vbox([UI.form_row(I18n.t("State##town"), _wide(what), 150), form], 10), func() -> void:
		AtlasNews.set_state(cid, page_id, refs["e"])
		panel.canvas.forget_town(), I18n.t("Apply"), 520)

# ================================================================ notice board

static func board_dialog(panel: AtlasPanel, page_id: String) -> AcceptDialog:
	var cid := panel.cid
	var list := UI.vbox([], 8)
	list.name = "Notices"
	var refs := {}
	refs["fill"] = func() -> void:
		UI.clear(list)
		var all := AtlasNews.notices(cid, page_id)
		if all.is_empty():
			list.add_child(UI.muted(I18n.t("Nothing hangs here yet."), true))
		for n: Dictionary in all:
			list.add_child(_notice(panel, n, refs["fill"]))
	(refs["fill"] as Callable).call()
	var make := func(kind: String) -> void:
		AtlasNews.add(cid, page_id, AtlasNews.generate(cid, page_id, kind))
		(refs["fill"] as Callable).call()
	var rumour := UI.button(I18n.t("New rumour"), "message-square", make.bind("rumour"))
	rumour.name = "NewRumour"
	var job := UI.button(I18n.t("New job"), "scroll", make.bind("job"))
	job.name = "NewJob"
	var own := UI.button(I18n.t("Write one yourself …"), "pencil", func() -> void:
		var n := AtlasNews.blank_notice()
		n["kind"] = "job"
		_edit(list, n, func() -> void:
			AtlasNews.add(cid, page_id, n)
			(refs["fill"] as Callable).call()), "Flat")
	var scroll := UI.scroll(list)
	scroll.custom_minimum_size.y = UI.s(380)
	return UI.dialog(panel, I18n.t("Notice board of %s") % WorldLocal.title(page_id), UI.vbox([UI.flow([rumour, job, own], 8), scroll], 10), Callable(), I18n.t("Close"), 600)


static func _notice(panel: AtlasPanel, n: Dictionary, again: Callable) -> Control:
	var cid := panel.cid
	var id := str(n["id"])
	var title := _plain(UI.label(str(n["title"]))) as Label
	title.clip_text = true
	var body := UI.vbox([_plain(UI.label(str(n["text"]), ""))], 4)
	(body.get_child(0) as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if not str(n["reward"]).is_empty():
		body.add_child(_plain(UI.muted("%s: %s" % [I18n.t("Reward"), n["reward"]], true)))
	if not str(n["secret"]).is_empty():
		body.add_child(_plain(UI.muted("%s: %s" % [I18n.t("Only for you"), n["secret"]], true)))
	var line: Array = [UI.icon_rect("scroll" if str(n["kind"]) == "job" else "message-square", 16, AppTheme.ACCENT), _wide(title)]
	var eye := UI.icon_button("eye" if n["public"] else "eye-off", (I18n.t("The players see it on their phones.") if n["public"] else I18n.t("Only you see it.")) + "\n" + I18n.t("Click to change"), func() -> void:
		n["public"] = not n["public"]
		Atlas.save(cid)
		again.call_deferred(), 15)
	eye.name = "Public"
	line.append(eye)
	var has := Notes.has_note(str(n["quest_id"]))
	var quest := UI.button(I18n.t("Open the quest") if has else I18n.t("Make it a quest"), "flag", func() -> void:
		var page := AtlasNews.to_quest(cid, id)
		if page.is_empty():
			return
		if has:
			App.navigate("wiki", {"note_id": page})
			(body.get_window() as Window).hide()
		else:
			App.toast(I18n.t("“%s” is a quest in the wiki now.") % n["title"], "success")
			again.call_deferred(), "Flat")
	quest.name = "Quest"
	line.append(quest)
	line.append(UI.icon_button("pencil", I18n.t("Edit"), func() -> void:
		_edit(body, n, func() -> void:
			Atlas.save(cid)
			again.call()), 15))
	line.append(UI.icon_button("x", I18n.t("Take it down"), func() -> void:
		AtlasNews.remove(cid, id)
		again.call_deferred(), 15))
	return UI.panel(UI.vbox([UI.hbox(line, 6), body], 6), "Inset")


static func _edit(owner: Node, n: Dictionary, done: Callable) -> void:
	var title := UI.line_edit(I18n.t("Title"), str(n["title"]))
	var kind := UI.option([[I18n.t("Job##notice"), "job"], [I18n.t("Rumour"), "rumour"]], str(n["kind"]))
	var text := UI.text_edit(str(n["text"]), I18n.t("What it says"), 120)
	var reward := UI.line_edit(I18n.t("Reward"), str(n["reward"]))
	var secret := UI.text_edit(str(n["secret"]), I18n.t("Only for you"), 60)
	UI.dialog(owner, I18n.t("Notice"), UI.vbox([UI.hbox([_wide(title), kind], 8), text, reward, secret], 10), func() -> void:
		n.merge({"title": title.text.strip_edges() if not title.text.strip_edges().is_empty() else I18n.t("Notice"), "kind": str(UI.option_value(kind)), "text": text.text.strip_edges(), "reward": reward.text.strip_edges(), "secret": secret.text.strip_edges()}, true)
		done.call(), I18n.t("Save"), 480)
