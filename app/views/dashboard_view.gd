extends Control
## Start page: next session, campaigns, quick actions, library stats.

## Campaign status -> English source label (translated at display).
const STATUS_LABELS := {"active": "Active", "paused": "Paused", "finished": "Finished"}

var _body: VBoxContainer
var _dirty := true


func _ready() -> void:
	_body = UI.vbox([], 18)
	add_child(UI.full_rect(UI.scroll(UI.margin(_body, AppDesign.view_margin(28)))))
	Campaigns.changed.connect(func(_k: String, _id: String) -> void: _mark_dirty())
	Library.changed.connect(_mark_dirty)
	NotesSync.targets_changed.connect(_mark_dirty)
	visibility_changed.connect(_refresh_if_needed)
	_refresh_if_needed()


func open(_args: Dictionary) -> void:
	_mark_dirty()


func _mark_dirty() -> void:
	_dirty = true
	_refresh_if_needed.call_deferred()


func _refresh_if_needed() -> void:
	if not _dirty or not is_visible_in_tree():
		return
	_dirty = false
	UI.clear(_body)
	# "Sync notes" only once a sync target is set up (Settings → Notes & Sync)
	var sync := UI.button(tr("Sync notes"), "refresh-cw", func() -> void: NotesSync.sync_now()) if not NotesSync.targets().is_empty() else null
	_body.add_child(UI.header(tr("Dashboard"), [sync, UI.primary(tr("New campaign"), "plus", _new_campaign)], tr("Welcome back, Dungeon Master.")))

	var campaigns := Campaigns.list_campaigns()
	if campaigns.is_empty():
		var empty := UI.empty_state("scroll", tr("No campaigns yet"), tr("Create your first campaign to plan sessions and scenes with maps, handouts and notes."), tr("Create campaign"), _new_campaign)
		empty.custom_minimum_size.y = UI.s(260)
		_body.add_child(UI.panel(empty, "Card"))
	else:
		var next := _next_session()
		if not next.is_empty():
			_body.add_child(_next_session_card(next))
		_body.add_child(AppDesign.trail(UI.h2(tr("Campaigns"))))
		var cards := UI.flow([], 14)
		for c in campaigns:
			cards.add_child(_campaign_card(c))
		_body.add_child(cards)

	_body.add_child(AppDesign.trail(UI.h2(tr("Quick access"))))
	_body.add_child(UI.flow([
		_quick("map", tr("Edit a map"), tr("Draw maps and place walls, lights and fog"), func() -> void: App.navigate("map_editor")),
		_quick("component", tr("Build an asset"), tr("Torch = image + light + sound"), func() -> void: App.navigate("asset_editor")),
		_quick("library", tr("Library"), _count_text(Library.all_items().size(), tr("%d entry"), tr("%d entries")), func() -> void: App.navigate("library")),
		_quick("book-open", tr("Compendium"), tr("Spells, species, classes, monsters"), func() -> void: App.navigate("compendium")),
		_quick("store", tr("Marketplace"), tr("Find and download asset packs"), func() -> void: App.navigate("market")),
		_quick("users", tr("Your group"), "%s · %s" % [
			_count_text(Campaigns.list_players().size(), tr("%d player"), tr("%d players")),
			_count_text(Campaigns.list_characters().size(), tr("%d character"), tr("%d characters"))], func() -> void: App.navigate("people", {"tab": "characters"})),   # integrate (wave 9): explicit tab
	], 14))


func _new_campaign() -> void:
	CampaignWizard.open(self, func(opts: Dictionary) -> void:
		var c := CampaignOps.create_campaign(str(opts["name"]), opts)
		App.navigate("campaigns", {"campaign_id": c["id"]}))


## Earliest planned/running session across all campaigns: {campaign, session}
func _next_session() -> Dictionary:
	var best := {}
	for c in Campaigns.list_campaigns():
		if c["status"] != "active":
			continue
		for s in Campaigns.list_sessions(c["id"]):
			if s["status"] == "done":
				continue
			var date := str(s["date"])
			var key := date if not date.is_empty() else "9999"
			if s["status"] == "running":
				key = "0000"
			if best.is_empty() or key < str(best["key"]):
				best = {"campaign": c, "session": s, "key": key}
	return best


func _next_session_card(next: Dictionary) -> Control:
	var c: Dictionary = next["campaign"]
	var s: Dictionary = next["session"]
	var scenes := Campaigns.list_scenes(c["id"], s["id"])
	var date := str(s["date"])
	var info := "%s · %s" % [c["name"], _count_text(scenes.size(), tr("%d scene"), tr("%d scenes"))]
	if not date.is_empty():
		info += " · " + date
	var left := UI.vbox([
		UI.label(tr("NEXT SESSION") if s["status"] != "running" else tr("SESSION IN PROGRESS"), "Accent"),
		_user_text(UI.h1(str(s["title"]))),
		_user_text(UI.muted(info, true)),
	], 4)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var open_btn := UI.button(tr("Prepare"), "square-pen", func() -> void:
		App.navigate("campaigns", {"campaign_id": c["id"], "session_id": s["id"]}))
	var play_btn := UI.primary(tr("Play"), "play", func() -> void:
		if scenes.is_empty():
			App.toast(tr("This session has no scenes yet."), "warning")
			App.navigate("campaigns", {"campaign_id": c["id"], "session_id": s["id"]})
		else:
			CampaignOps.start_scene(resume_scene(s, scenes)))
	open_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	play_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return UI.panel(UI.hbox([left, open_btn, play_btn], 10), "Card")


## Scene the dashboard's "Play" continues with: the scene Play is running in this session, else the
## scene marked active, else the first scene not done yet, else the last scene.
static func resume_scene(session: Dictionary, scenes: Array) -> Dictionary:
	if scenes.is_empty():
		return {}
	var running: Dictionary = Play.active_scene() if Play.is_running() else {}
	for sc: Dictionary in scenes:
		if not running.is_empty() and str(sc.get("id", "")) == str(running.get("id", "")):
			return sc
	for sc: Dictionary in scenes:
		if str(sc.get("status", "")) == "active":
			return sc
	var first := CampaignOps.first_unplayed_scene(session)
	if not first.is_empty():
		for sc: Dictionary in scenes:
			if str(sc.get("id", "")) == str(first["id"]):
				return sc
		return first
	return scenes[scenes.size() - 1]


func _campaign_card(c: Dictionary) -> Control:
	var sessions := Campaigns.list_sessions(c["id"])
	var done := 0
	for s in sessions:
		if s["status"] == "done":
			done += 1
	var v := UI.vbox([
		UI.hbox([UI.icon_rect("scroll", 18, AppTheme.ACCENT), _user_text(UI.h3(str(c["name"])))], 8),
		UI.muted("%s · %s" % [I18n.t(str(STATUS_LABELS.get(c["status"], ""))),
			tr("%d of %d sessions played") % [done, sessions.size()]], true),
	], 6)
	var desc := str(c["description"])
	if not desc.is_empty():
		v.add_child(_user_text(UI.paragraph(Markdown.summary(desc, 110), "Muted")))
	v.add_child(UI.spacer())
	v.add_child(UI.button(tr("Open"), "arrow-right", func() -> void: App.navigate("campaigns", {"campaign_id": c["id"]})))
	var p := UI.panel(v, "Card")
	p.custom_minimum_size = UI.sv(280, 150)
	return p


## Quick-access card. The card is sized by its content (title + wrapping subtitle), a transparent
## button on top makes the whole card clickable — nothing can clip, whatever the language.
func _quick(icon_name: String, title: String, text: String, action: Callable) -> Control:
	var sub := UI.muted(text, true)
	sub.custom_minimum_size.x = UI.s(190)
	var texts := UI.vbox([UI.h3(title), sub], 2)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.alignment = BoxContainer.ALIGNMENT_CENTER
	var ic := UI.icon_rect(icon_name, 26, AppTheme.ACCENT)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var p := UI.panel(UI.margin(UI.hbox([ic, texts], 14), 0, 16, 12), "Card")
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10, AppTheme.BORDER, 1, 0, 0))
	p.custom_minimum_size = UI.sv(270, 78)
	var b := Button.new()
	b.theme_type_variation = "Flat"
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = title
	b.pressed.connect(action)
	p.add_child(b)
	return p


## Labels showing user data (names, titles) must not be auto-translated by Godot.
func _user_text(l: Label) -> Label:
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


## "1 entry" / "5 entries": pick the already translated singular or plural pattern.
func _count_text(n: int, one: String, many: String) -> String:
	return (one if n == 1 else many) % n
