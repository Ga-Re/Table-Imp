class_name CampaignDetailPanel
extends CampaignDetailBase
## Campaign page with tabs: overview (pitch, key facts, next session, description), sessions, party, calendar,
## notes, settings (master data, calendar, modules – CampaignSettings).

const MAX_NOTES := 30

var _world_box: VBoxContainer
var _start_box: VBoxContainer
var _title: Label
var _subtitle: Label
var _crumb: Button                       # "Campaign in <world>" → the world view
var _switch: Button                      # the name: opens the campaign switcher
var _sync_chip: Button
var _cover_box: VBoxContainer
var _sessions_box: VBoxContainer
var _party_box: VBoxContainer
var _notes_box: VBoxContainer
var atlas: AtlasPanel
var _intro_box: VBoxContainer            # overview: cover, pitch, key facts (read only)
var _next_box: VBoxContainer             # overview: the running / next session
var _calendar_label: Label
var _currency_label: Label
var _purse: PurseEditor
var _calendar_card: Control


func build() -> void:
	kind = "campaign"
	var cid := str(doc["id"])
	_title = UI.h1("")
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_subtitle = UI.muted("")
	# world area (December 2026): the world above, the name switches the campaign, whether it is synced
	_crumb = UI.button("", "globe", func() -> void: App.navigate("world", {"world_id": str(doc.get("world_id", ""))}), "Flat", tr("Open the world"))
	_crumb.name = "WorldCrumb"
	_crumb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_crumb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_crumb.add_theme_font_size_override("font_size", UI.s(12))
	var chevron := UI.icon_rect("chevron-down", 18, AppTheme.MUTED)
	chevron.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_switch = WorldView.content_button(UI.hbox([_title, chevron], 6), _open_switcher, tr("Switch campaign"))
	_switch.name = "CampaignSwitcher"
	_switch.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_sync_chip = UI.button("", "refresh-cw", func() -> void: App.navigate("notes", {"panel": "sync"}), "Chip")
	_sync_chip.name = "SyncChip"
	_sync_chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var titles := UI.vbox([_crumb, _switch, UI.hbox([_subtitle, _sync_chip], 10)], 2)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var new_session := UI.button(tr("New session"), "plus", func() -> void: view.new_session(str(doc["id"])))
	new_session.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var play := UI.primary(tr("Play"), "circle-play", func() -> void: WorldOps.play(str(doc["id"])))
	play.name = "Play"
	play.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var more := UI.icon_button("ellipsis", tr("More actions"), func() -> void: view.show_menu(view.meta_for("campaign", doc)))
	more.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tab_page(UI.header_with(titles, [new_session, play, more]))

	# ---- overview
	var body := add_tab("overview", tr("Overview"), "layout-dashboard")
	_intro_box = UI.vbox([], 10)
	body.add_child(CampaignUi.card(tr("Campaign"), _intro_box, [
		UI.button(tr("Edit …"), "pencil", func() -> void: show_tab("settings"), "Flat", tr("Name, pitch and cover image are in the settings tab")),
	], "scroll"))
	_next_box = UI.vbox([], 8)
	body.add_child(CampaignUi.card(tr("Next up"), _next_box, [], "circle-play"))
	body.add_child(CampaignUi.card(tr("Description"), bind_markdown("description", 260), [], "file-text"))

	# ---- sessions
	_sessions_box = UI.vbox([], 10)
	add_tab("sessions", tr("Sessions"), "calendar").add_child(CampaignUi.card(tr("Sessions"), _sessions_box, [], "calendar"))

	# ---- world maps (atlas/)
	atlas = AtlasPanel.new()
	atlas.setup(cid)
	add_fill_tab("atlas", tr("World maps"), "globe", atlas)

	# ---- party
	_party_box = UI.vbox([], 10)
	var party_tab := add_tab("party", tr("Party"), "users")
	# players are global (start screen, tab "Players"); the party's own page lives in the wiki
	var manage := UI.button(tr("Manage players"), "users", func() -> void: App.navigate("dashboard", {"tab": "players"}), "Flat",
		tr("All players of every world and campaign, on the start screen"))
	manage.name = "ManagePlayers"
	var party_page := UI.button(tr("Party page in the wiki"), "book-open", open_party_page, "Flat", tr("The page of this campaign's party in the wiki"))
	party_page.name = "PartyPage"
	party_tab.add_child(CampaignUi.card(tr("Party"), _party_box, [manage, party_page], "users"))
	_purse = PurseEditor.new()
	_purse.setup(cid)
	party_tab.add_child(CampaignUi.card(tr("Party purse"), _purse, [], "package"))

	# ---- calendar (owned by calendar/, wave 7 F6): in-game date, weather, events
	add_tab("calendar", tr("Calendar & weather"), "sun").add_child(CalendarPanel.card(cid))

	# ---- notes
	_notes_box = UI.vbox([], 6)
	add_tab("notes", tr("Notes"), "notebook-pen").add_child(CampaignUi.card(tr("Notes"), _notes_box, [
		UI.button(tr("Open all"), "notebook-pen", func() -> void: App.navigate("notes", {"campaign_id": doc["id"]}), "Flat"),
		UI.button(tr("New note"), "plus", _new_note),
	], "notebook-pen"))

	_build_settings(add_tab("settings", tr("Settings"), "settings"))
	_refresh_all()
	tabs_done()


func _build_settings(body: VBoxContainer) -> void:
	_cover_box = UI.vbox([], 6)
	AssetPicker.drop_on(_cover_box, {"kind": "image"}, _set_cover)
	var pitch := UI.text_edit(str(doc.get("pitch", "")), tr("What is it about? One or two sentences."), 72, func(t: String) -> void:
		doc["pitch"] = t
		changed()
		field_changed("pitch"))
	pitch.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_syncers.append(func() -> void:
		if is_instance_valid(pitch) and not pitch.has_focus() and pitch.text != str(doc.get("pitch", "")):
			pitch.text = str(doc.get("pitch", "")))
	var form := UI.vbox([
		UI.form_row(tr("Name"), bind_line("name", tr("Campaign name")), 96),
		UI.form_row(tr("Rule system"), bind_option("system", _system_options()), 96),
		UI.form_row(tr("Status"), bind_option("status", CampaignOps.localized(CampaignOps.CAMPAIGN_STATUS)), 96),
		UI.form_row(tr("Pitch"), pitch, 96),
	], 8)
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(CampaignUi.card(tr("Campaign"), UI.hbox([_cover_box, form], 18), [], "scroll"))
	_start_box = UI.vbox([], 8)
	body.add_child(CampaignUi.card(tr("Start screen"), _start_box, [], "image"))
	_fill_start()
	_world_box = UI.vbox([], 8)
	body.add_child(CampaignUi.card(tr("World"), _world_box, [], "globe"))
	_fill_world()

	_calendar_label = UI.label("")
	_calendar_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(_calendar_label)
	_calendar_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_calendar_card = CampaignUi.card(tr("Time & calendar"), UI.hbox([_calendar_label,
		UI.button(tr("Change calendar …"), "calendar", func() -> void:
			show_tab("calendar")
			for p in _tabs.page(_tabs.current_key()).find_children("*", "CalendarPanel", true, false):
				(p as CalendarPanel).open_setup(), "", tr("Choose another calendar, define your own or import a calendar file"))], 10), [], "calendar")
	body.add_child(_calendar_card)

	var save := func() -> void: changed()
	# units of length and currency belong to the world (December 2026): shown in the world card, changed on the world page
	body.add_child(CampaignUi.card(tr("House rules"), CampaignRules.form(CampaignSettings.section(str(doc["id"]), "rules", CampaignRules.defaults()), save), [], "list-checks"))

	var modules := CampaignSettings.modules_form(
		func(key: String) -> bool: return CampaignSettings.module_on(str(doc["id"]), key),
		func(key: String, on: bool) -> void:
			CampaignSettings.set_module(doc, key, on)
			changed(true)
			_apply_modules())
	_syncers.append(modules["refresh"])
	body.add_child(CampaignUi.card(tr("Active modules"), UI.vbox([
		UI.muted(tr("Hide what this campaign does not need. Nothing is deleted – switch a module on again and everything is back."), true),
		modules["control"]], 12), [], "sliders-horizontal"))


## Wiki (stage 1): the world of the campaign. Several campaigns can play in one world and share its wiki pages;
## what the players know stays per campaign.
func _fill_world() -> void:
	if not is_instance_valid(_world_box):
		return
	UI.clear(_world_box)
	var wid := str(doc.get("world_id", ""))
	var items: Array = []
	if Wiki.get_world(wid).is_empty():
		items.append([tr("No world yet"), ""])
	for w: Dictionary in Wiki.worlds():
		items.append([str(w["name"]), str(w["id"])])
	items.append([tr("New world …"), "+"])
	var opt := UI.option(items, wid if not Wiki.get_world(wid).is_empty() else "", func(v: Variant) -> void:
		if str(v) == "+":
			UI.prompt(self, tr("New world"), tr("Name"), str(doc.get("name", "")), func(n: String) -> void:
				_set_world(str(Wiki.create_world(n)["id"])))
			_fill_world()
		elif not str(v).is_empty():
			_set_world(str(v)))
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var rename := UI.button(tr("Rename …"), "pencil", func() -> void:
		var w := Wiki.get_world(str(doc.get("world_id", "")))
		if not w.is_empty():
			UI.prompt(self, tr("Rename world"), tr("Name"), str(w["name"]), func(n: String) -> void:
				Wiki.rename_world(str(w["id"]), n)
				_fill_world()))
	rename.disabled = Wiki.get_world(wid).is_empty()
	var open_world := UI.button(tr("Open world"), "globe", func() -> void: view.select_world(str(doc.get("world_id", ""))), "", tr("Calendar, units of length and currency of the world"))
	open_world.disabled = rename.disabled
	_world_box.add_child(UI.hbox([opt, rename, open_world], 8))
	if not Wiki.get_world(wid).is_empty():
		var u := CampaignUnits.of(str(doc["id"]))
		var facts := PackedStringArray()
		facts.append(tr("Currency: %s") % ", ".join(PackedStringArray(CampaignMoney.coins(str(doc["id"])).map(func(c: Dictionary) -> String: return CampaignMoney.short_of(c)))))
		facts.append(tr("Units: %s") % (str(u["many"]) if CampaignUnits.has_own(u) else (tr("Metres") if str(u["base"]) == "m" else tr("feet as in the rules"))))
		var fl := UI.label(" · ".join(facts))
		fl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_world_box.add_child(fl)
	var others: Array = Wiki.campaigns_of(wid).filter(func(c: Dictionary) -> bool: return str(c["id"]) != str(doc["id"])).map(func(c: Dictionary) -> String: return str(c["name"]))
	var text := tr("Places, NPCs, quests and world maps belong to the world, and so do its calendar, units of length and currency. What the players know, the date and the house rules stay with the campaign.")
	if not others.is_empty():
		text += " " + tr("Also played here: %s") % ", ".join(PackedStringArray(others))
	var hint := UI.muted(text, true)
	hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_world_box.add_child(hint)


func _set_world(wid: String) -> void:
	view.flush()
	Wiki.set_world(str(doc["id"]), wid)
	_fill_world.call_deferred()
	_fill_currency()
	_purse.refresh()


func _fill_currency() -> void:
	if not is_instance_valid(_currency_label) or not _currency_label.is_inside_tree():
		return
	var names := PackedStringArray()
	for c: Dictionary in CampaignMoney.coins(str(doc["id"])):
		names.append("%s (%s)" % [c["name"], CampaignMoney.short_of(c)])
	_currency_label.text = ", ".join(names)
	_currency_label.tooltip_text = _currency_label.text


func _apply_modules() -> void:
	hide_module_tabs(str(doc["id"]), {_tab_keys.find("atlas"): "atlas", _tab_keys.find("calendar"): "calendar", _tab_keys.find("notes"): "notes"})
	_calendar_card.visible = CampaignSettings.module_on(str(doc["id"]), "calendar")


func tab_shown(key: String) -> void:
	if key == "overview":
		_fill_intro()          # the in-game date may have moved on in the calendar tab
	elif key == "settings":
		_fill_calendar_label()


func sync() -> bool:
	super.sync()
	_refresh_all()
	return true


func uses_item(id: String) -> bool:
	return str(doc.get("cover_asset", "")) == id


func field_changed(key: String) -> void:
	if key in ["name", "status", "system"]:
		_refresh_titles()
	if key == "pitch":
		_fill_intro()


func _refresh_all() -> void:
	_refresh_titles()
	_fill_cover()
	_fill_sessions()
	_fill_party()
	_fill_notes()
	_fill_intro()
	_fill_next()
	_fill_calendar_label()
	_fill_currency()
	_purse.refresh()
	_apply_modules()


func _refresh_titles() -> void:
	var name := str(doc["name"]).strip_edges()
	_title.text = name if not name.is_empty() else tr("Untitled campaign")
	_crumb.text = tr("Campaign in %s") % str(Wiki.world_of(str(doc["id"])).get("name", ""))
	var sync := WorldOps.campaign_sync_line(str(doc["id"]))
	_sync_chip.visible = not sync.is_empty()
	_sync_chip.text = sync
	_subtitle.text = tr("Campaign · %s · %s") % [CampaignOps.label_of(CampaignOps.CAMPAIGN_STATUS, str(doc["status"])), CampaignOps.label_of(_system_options(), str(doc["system"]))]


## The campaigns of this world: picking one makes it current and opens it.
func switcher_items() -> Array:
	var items: Array = []
	var cid := str(doc["id"])
	for c: Dictionary in Wiki.campaigns_of(str(doc.get("world_id", ""))):
		var id := str(c["id"])
		items.append({"label": str(c["name"]), "sub": str(WorldOps.campaign_info(c)["last_text"]), "current": id == cid,
			"on_pick": func() -> void:
				WorldContext.set_campaign(id)
				App.navigate("campaigns", {"campaign_id": id})})
	return items


func _open_switcher() -> void:
	var wid := str(doc.get("world_id", ""))
	ListPopup.open(_switch, switcher_items(), [
		[tr("New campaign …"), "plus", func() -> void: WorldOps.new_campaign(view, wid)],
		[tr("Open the world"), "globe", func() -> void: App.navigate("world", {"world_id": wid})],
	])


func _system_options() -> Array:
	var out: Array = CampaignOps.localized(CampaignOps.SYSTEMS)
	var known: Array = []
	for p in out:
		known.append(p[1])
	for src in Compendium.sources():
		var sys := str(src.get("system", ""))
		if not sys.is_empty() and not known.has(sys):
			known.append(sys)
			out.insert(out.size() - 1, [sys, sys])
	var cur := str(doc.get("system", ""))
	if not cur.is_empty() and not known.has(cur):
		out.insert(out.size() - 1, [cur, cur])
	return out

# ---------------------------------------------------------------- overview

func _fill_intro() -> void:
	UI.clear(_intro_box)
	var cid := str(doc["id"])
	var pitch := UI.paragraph(str(doc.get("pitch", "")).strip_edges())
	pitch.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if pitch.text.is_empty():
		pitch.free()                # never shown: free it, or it stays in memory until the app quits
		pitch = UI.muted(tr("No pitch yet. Describe the campaign in one or two sentences in the settings tab."), true)
	var facts: Array = []
	var party := CampaignOps.party_of(cid).size()
	facts.append(["users", CampaignOps.plural(party, tr("%d character"), tr("%d characters"))])
	if CampaignSettings.module_on(cid, "calendar"):
		facts.append(["calendar", CampaignCalendar.now_text(cid)])
	if CampaignSettings.module_on(cid, "weather"):
		var w := CampaignCalendar.weather_state(cid)
		facts.append([str(w.get("icon", "sun")), "%s · %s" % [w.get("label", ""), w.get("temp_text", "")]])
	var p := CampaignOps.campaign_progress(cid)
	var flow := UI.flow([], 16)
	for f: Array in facts:
		var l := UI.muted(str(f[1]))
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		flow.add_child(UI.hbox([UI.icon_rect(str(f[0]), 15, AppTheme.MUTED), l], 6))
	var right := UI.vbox([pitch, flow, UI.hbox([CampaignUi.progress(float(p["ratio"])),
		UI.muted(tr("%d of %d sessions played · %d of %d scenes") % [p["sessions_done"], p["sessions"], p["scenes_done"], p["scenes"]])], 10)], 12)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([right], 18)
	if not str(doc.get("cover_asset", "")).is_empty():
		var cover := CampaignUi.thumb(str(doc["cover_asset"]), 224, 140, "image")
		cover.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(cover)
		row.move_child(cover, 0)
	_intro_box.add_child(row)


## The running session, else the first planned one.
func _fill_next() -> void:
	UI.clear(_next_box)
	var cid := str(doc["id"])
	var next := {}
	for s in Campaigns.list_sessions(cid):
		if str(s["status"]) == "running":
			next = s
			break
		if next.is_empty() and str(s["status"]) == "planned":
			next = s
	if next.is_empty():
		_next_box.add_child(UI.hbox([UI.muted(tr("No session is planned.")), UI.spacer(),
			UI.button(tr("New session"), "plus", func() -> void: view.new_session(cid))], 8))
		return
	var card := _session_card(next)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var start := UI.primary(tr("Resume") if str(next["status"]) == "running" else tr("Start session"), "play", func() -> void: view.start_session(next))
	start.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_next_box.add_child(UI.hbox([card, start], 12))


func _fill_calendar_label() -> void:
	var cid := str(doc["id"])
	var def := CampaignCalendar.defn(cid)
	var key := str(def.get("template", ""))
	var label := I18n.t(CalendarDef.TEMPLATE_LABELS["custom"])
	for c: Array in CalendarFiles.choices():
		if c[1] == key:
			label = str(c[0])
	_calendar_label.text = "%s · %s" % [label, CampaignCalendar.now_text(cid)]
	_calendar_label.tooltip_text = _calendar_label.text

# ---------------------------------------------------------------- start screen

## What the start screen shows behind this campaign: [English label, start_bg].
const START_BG := [["Automatic (world map, else the app's setting)", "auto"], ["World map (the view wanders)", "map"],
	["Cover image", "cover"], ["Own picture", "image"], ["Background of the design only", "design"]]
const START_BG_HINTS := {
	"auto": "The world map of the campaign's world; without one, what Settings → Appearance says for the start screen.",
	"map": "The view wanders over the world map. Without a world map the design's background shows.",
	"cover": "The cover image fills the start screen. Without a cover image the design's background shows.",
	"image": "A picture of your choice from the Library fills the start screen.",
	"design": "No picture: only the background of the design.",
}


func _fill_start() -> void:
	UI.clear(_start_box)
	var mode := str(doc.get("start_bg", "auto"))
	var pick := UI.option(CampaignOps.localized(START_BG), mode, func(v: Variant) -> void:
		doc["start_bg"] = str(v)
		changed(true)
		_fill_start.call_deferred())
	pick.name = "StartBg"
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_start_box.add_child(UI.form_row(tr("Background"), pick, 96))
	var col := UI.vbox([UI.muted(tr(str(START_BG_HINTS.get(mode, ""))), true)], 8)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([], 14)
	if mode == "image":
		# the picture is its own button: click it to choose or change it
		var id := str(doc.get("start_bg_asset", ""))
		var chosen := func(item: Dictionary) -> void:
			doc["start_bg_asset"] = str(item.get("id", ""))
			changed(true)
			_fill_start.call_deferred()
		var well := AnimThumb.well_button(84, tr("Choose the picture for the start screen"), func() -> void:
			AssetPicker.pick(self, {"kind": "image"}, chosen, tr("Picture for the start screen")))
		AssetPicker.drop_on(well, {"kind": "image"}, chosen)
		well.name = "StartBgPicture"
		var thumb: AnimThumb = well.get_meta("thumb")
		thumb.cover = true
		thumb.show_asset(id if Library.has_item(id) else "")
		row.add_child(well)
		if id.is_empty():
			col.add_child(UI.muted(tr("Click the field to choose a picture."), true))
	if mode in ["cover", "image"]:
		var blur := UI.check(tr("Blur the picture (a mood only; off: the sharp picture)"), bool(doc.get("start_bg_blur", true)), func(on: bool) -> void:
			doc["start_bg_blur"] = on
			changed(true))
		blur.name = "StartBgBlur"
		col.add_child(blur)
	row.add_child(col)
	_start_box.add_child(UI.form_row("", row, 96))
	var cid := str(doc["id"])
	_start_box.add_child(UI.form_row(tr("Colour"), StartLook.color_row(cid, str(doc.get("accent", "")), func(hex: String) -> void:
		doc["accent"] = hex
		changed(true)), 96))
	_start_box.add_child(UI.form_row("", UI.muted(tr("The colour of this campaign's tile on the start screen: its frame and glow under the pointer, its chips and its button."), true), 96))

# ---------------------------------------------------------------- cover

func _fill_cover() -> void:
	UI.clear(_cover_box)
	var id := str(doc.get("cover_asset", ""))
	_cover_box.add_child(CampaignUi.thumb(id, 176, 110, "image"))
	var row := UI.hbox([UI.button(tr("Choose cover image") if id.is_empty() else tr("Change"), "image-plus", _pick_cover, "Flat"),
		UI.icon_button("mountain", tr("Theme pictures"), func() -> void: ThemePictures.choose(self, _set_cover), 15)], 2)
	if not id.is_empty():
		row.add_child(UI.icon_button("x", tr("Remove cover image"), _set_cover.bind({}), 15))
	_cover_box.add_child(row)


func _pick_cover() -> void:
	AssetPicker.pick(self, {"kind": "image"}, _set_cover, tr("Choose cover image"))


func _set_cover(item: Dictionary) -> void:
	doc["cover_asset"] = str(item.get("id", ""))
	changed(true)
	_fill_cover.call_deferred()
	_fill_intro.call_deferred()

# ---------------------------------------------------------------- sessions

func _fill_sessions() -> void:
	UI.clear(_sessions_box)
	var cid := str(doc["id"])
	var sessions := Campaigns.list_sessions(cid)
	if sessions.is_empty():
		_sessions_box.add_child(CampaignUi.empty_actions("calendar", tr("No sessions yet"),
			tr("A session is one evening of play. In it you plan the scenes with their map, handouts, encounter and music."),
			[[tr("Create first session"), "plus", func() -> void: view.new_session(cid), true]]))
		return
	var p := CampaignOps.campaign_progress(cid)
	var text := tr("%d of %d sessions played · %d of %d scenes") % [p["sessions_done"], p["sessions"], p["scenes_done"], p["scenes"]]
	_sessions_box.add_child(UI.hbox([CampaignUi.progress(float(p["ratio"])), UI.muted("%d %%" % int(round(float(p["ratio"]) * 100.0))), UI.muted(text)], 10))
	var cards := UI.flow([], 10)
	for s in sessions:
		cards.add_child(_session_card(s))
	var add := UI.button(tr("New session"), "plus", func() -> void: view.new_session(cid))
	add.custom_minimum_size = UI.sv(150, 84)
	cards.add_child(add)
	_sessions_box.add_child(cards)


func _session_card(s: Dictionary) -> Control:
	var number := Store.i(s["number"])
	var scenes := Campaigns.list_scenes(str(s["campaign_id"]), str(s["id"])).size()
	var date := CampaignOps.format_date(str(s["date"]), true)
	var title := UI.h3(str(s["title"]))
	CampaignUi.ellipsis(title)
	title.custom_minimum_size.x = UI.s(190)
	var content := UI.vbox([
		UI.hbox([UI.label(tr("SESSION %d") % number, "Small"), UI.spacer(), CampaignUi.status_badge(CampaignOps.SESSION_STATUS, str(s["status"]))], 6),
		title,
		UI.muted("%s · %s" % [date if not date.is_empty() else tr("No date yet"), CampaignOps.plural(int(scenes), tr("%d scene"), tr("%d scenes"))]),
	], 4)
	return CampaignUi.click_card(content, func() -> void: view.select_session(str(s["campaign_id"]), str(s["id"])), 214, 84, tr("Open session"))

# ---------------------------------------------------------------- party

## Players and characters are toggle chips: a click puts them into the campaign or takes them out. Next to each player a
## button opens the player window (PlayerWindow); "+ Player" makes a new player who joins this campaign.
func _fill_party() -> void:
	UI.clear(_party_box)
	var players := Campaigns.list_players()
	var characters := Campaigns.list_characters()
	if players.is_empty() and characters.is_empty():
		_party_box.add_child(UI.muted(tr("No players or characters yet. Add the players of your group: they join this campaign, and their characters get pages in the wiki."), true))
		var setup := UI.button(tr("Set up your group"), "user-plus", new_player, "", tr("New player – joins this campaign"))
		setup.name = "NewPlayer"
		_party_box.add_child(UI.hbox([setup]))
		return
	var player_ids: Array = doc["player_ids"]
	var character_ids: Array = doc["character_ids"]
	var pchips := UI.flow([], 6)
	for p in players:
		var pid := str(p["id"])
		var chip := CampaignUi.chip(str(p["name"]), player_ids.has(p["id"]), _toggle_id.bind("player_ids", pid, ""))
		var open_p := UI.icon_button("external-link", tr("Open player"), func() -> void: PlayerWindow.open(self, pid), 14)
		open_p.name = "OpenPlayer"
		pchips.add_child(UI.hbox([chip, open_p], 2))
	var add := UI.button(tr("Player"), "plus", new_player, "Flat", tr("New player – joins this campaign"))
	add.name = "NewPlayer"
	pchips.add_child(add)
	_party_box.add_child(UI.section(tr("Players"), pchips))
	if not characters.is_empty():
		var chips := UI.flow([], 6)
		for ch in characters:
			var cls := str(ch.get("class_name", ""))
			var text := tr("%s · Lv %d") % [ch["name"], Store.i(ch.get("level", 1), 1)]
			if not cls.is_empty():
				text += " " + cls
			var chip := CampaignUi.chip(text, character_ids.has(ch["id"]), _toggle_id.bind("character_ids", str(ch["id"]), str(ch.get("player_id", ""))))
			var owner_name := str(Campaigns.get_player(str(ch.get("player_id", ""))).get("name", ""))
			chip.tooltip_text = (tr("Played by %s") % owner_name) if not owner_name.is_empty() else tr("Not assigned to a player")
			if character_ids.has(ch["id"]) and str(ch.get("status", "active")) == "active":
				# in the party: one click to the character sheet
				var cid := str(ch["id"])
				var open := UI.icon_button("external-link", tr("Open character"), func() -> void: PlayerWindow.open_character(cid, str(doc["id"])), 14)
				chips.add_child(UI.hbox([chip, open], 2))
			else:
				chips.add_child(chip)
		_party_box.add_child(UI.section(tr("Characters"), chips))
	var party := CampaignOps.party_of(str(doc["id"]))
	if party.is_empty():
		_party_box.add_child(UI.muted(tr("Click players and characters to assign them to the campaign. The party is used for encounter difficulty and during play."), true))
	else:
		var levels: Array = party.map(func(ch: Dictionary) -> int: return Store.i(ch.get("level", 1), 1))
		# the characters are the chips above: here only the active party in numbers (retired ones do not count)
		_party_box.add_child(UI.muted((tr("%d character · avg. level %s") if party.size() == 1 else tr("%d characters · avg. level %s")) % [party.size(), PeopleUtil.avg_level_text(levels)]))


## A new player (the player window opens on it), who joins this campaign at once.
func new_player() -> Window:
	var win := PlayerWindow.open(self, "")
	if win != null:
		_toggle_id(true, "player_ids", str(win.get_meta("player_id", "")), "")
	return win


## The party's page in the wiki (made when the campaign has none yet).
func open_party_page() -> void:
	var cid := str(doc["id"])
	var page := WikiMerge.party_page(cid)
	if page.is_empty():
		page = WikiMerge.make_party(cid)
	if page.is_empty():
		App.toast(tr("The campaign needs a world for its party page."), "warning")
		return
	App.navigate("wiki", {"page_id": str(page["id"])})


func _toggle_id(on: bool, key: String, id: String, player_id: String) -> void:
	var ids: Array = doc[key]
	if on and not ids.has(id):
		ids.append(id)
	elif not on:
		ids.erase(id)
	if on and not player_id.is_empty() and not (doc["player_ids"] as Array).has(player_id) and not Campaigns.get_player(player_id).is_empty():
		(doc["player_ids"] as Array).append(player_id)
	# drop ids of players / characters that no longer exist
	doc["player_ids"] = (doc["player_ids"] as Array).filter(func(x: Variant) -> bool: return not Campaigns.get_player(str(x)).is_empty())
	doc["character_ids"] = (doc["character_ids"] as Array).filter(func(x: Variant) -> bool: return not Campaigns.get_character(str(x)).is_empty())
	changed(true)
	_fill_party.call_deferred()

# ---------------------------------------------------------------- notes

func _fill_notes() -> void:
	UI.clear(_notes_box)
	var entries := Notes.list_notes(str(doc["id"]))
	var shown: Array = entries.slice(0, MAX_NOTES)
	_notes_box.add_child(CampaignUi.note_list(shown, tr("No notes for this campaign yet. Keep lore, NPCs, places and ideas here.")))
	if entries.size() > shown.size():
		_notes_box.add_child(UI.button(tr("… show %d more in the wiki") % (entries.size() - shown.size()), "arrow-right", func() -> void: App.navigate("notes", {"campaign_id": doc["id"]}), "Flat"))


func _new_note() -> void:
	UI.prompt(self, tr("New note"), tr("Note title"), tr("New note"), func(title: String) -> void:
		var n := Notes.create_note(str(doc["id"]), title)
		CampaignUi.open_note(str(n["id"])))
