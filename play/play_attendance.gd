class_name PlayAttendance
extends VBoxContainer
## "Who is here today?" (31 Dec 2026): asked once an evening when a scene of a session with more than one character starts,
## and any time from the ⋮ menu of Play. Who is away has no figure on the map, takes no part in fights and gets no share
## (CampaignOps.present_of). Kept in the session: `absent` (character ids) and `attended` (when it was asked, unix time).

const ASK := "play_ask_attendance"
const EVENING := 10 * 3600               # asked again when the same session goes on another day
const FACE := 56.0

var _on := {}                            # character id -> is here


## Is it time to ask?
static func due(session: Dictionary) -> bool:
	return not session.is_empty() and bool(App.get_setting(ASK, true)) and not App.is_headless() \
		and CampaignOps.party_of(str(session["campaign_id"])).size() > 1 \
		and Time.get_unix_time_from_system() - Store.f(session.get("attended", 0.0)) > EVENING


static func session_now() -> Dictionary:
	var sc := Play.active_scene()
	return Campaigns.get_session(str(sc.get("campaign_id", "")), str(sc.get("session_id", ""))) if Play.is_running() else {}


## Asks if it is time (PlayView, when a scene has started).
static func ask(owner: Node) -> void:
	if due(session_now()) and not UI.open_dialogs().any(func(d: AcceptDialog) -> bool: return d.has_meta("attendance")):
		open(owner)


static func open(owner: Node) -> void:
	var session := session_now()
	if session.is_empty():
		return
	var box := PlayAttendance.new().setup(session)
	var d := UI.dialog(owner, I18n.t("Who is here today?"), box, func() -> void: apply(session, box.absent()), I18n.t("Apply"), 520)
	d.set_meta("attendance", true)
	d.canceled.connect(func() -> void: _asked(session))


func setup(session: Dictionary) -> PlayAttendance:
	add_theme_constant_override("separation", UI.s(12))
	var away := CampaignOps.absent_of(session)
	var cards := UI.flow([], 8)
	cards.alignment = FlowContainer.ALIGNMENT_CENTER
	cards.custom_minimum_size.x = UI.s(480)
	for ch: Dictionary in CampaignOps.party_of(str(session["campaign_id"])):
		_on[str(ch["id"])] = not away.has(str(ch["id"]))
		cards.add_child(_card(ch))
	var note := UI.muted(I18n.t("Whoever is away has no figure on the map, takes no part in fights and gets no share of the loot. Comes later? “Who is here today?” in the menu ⋮ of the scene."), true)
	note.custom_minimum_size.x = UI.s(480)
	add_child(cards)
	add_child(note)
	add_child(UI.toggle(I18n.t("Ask every game night"), bool(App.get_setting(ASK, true)), func(on: bool) -> void: App.set_setting(ASK, on)))
	return self


func absent() -> Array:
	return _on.keys().filter(func(id: String) -> bool: return not _on[id])


func _card(ch: Dictionary) -> Control:
	var id := str(ch["id"])
	var b := Button.new()
	b.name = "Who_" + id
	b.toggle_mode = true
	b.button_pressed = _on[id]
	b.custom_minimum_size = UI.sv(148, 124)
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var face := FigureFace.of({"name": ch["name"], "kind": "pc", "character_id": id}, FACE)
	face.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var name := _line(str(ch["name"]))
	var player := _line("")
	player.theme_type_variation = "Small"
	var mark := UI.icon_rect("check", 14, AppTheme.SUCCESS)
	mark.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	mark.position += Vector2(-UI.s(20), UI.s(6))
	var box := UI.vbox([face, name, player], 3)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, UI.s(6))
	for c: Control in [box, face, name, player, mark]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(box)
	b.add_child(mark)
	var show := func(here: bool) -> void:
		_on[id] = here
		box.modulate.a = 1.0 if here else 0.4
		mark.visible = here
		player.text = PeopleUtil.player_name(ch) if here else I18n.t("away today")
		b.tooltip_text = I18n.t("%s is here – click if not") % ch["name"] if here else I18n.t("%s is away – click if not") % ch["name"]
	b.toggled.connect(show)
	show.call(_on[id])
	return b


static func _line(text: String) -> Label:
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return l


# closed without an answer: not again tonight, nobody's place changes
static func _asked(session: Dictionary) -> void:
	session["attended"] = Time.get_unix_time_from_system()
	Campaigns.save_session(session)


## Notes who is away. In the running scene their figures go, those of whoever is back come to the party.
static func apply(session: Dictionary, absent: Array) -> void:
	var was := CampaignOps.absent_of(session)
	session["absent"] = absent.duplicate()
	_asked(session)
	if str(session_now().get("id", "")) != str(session["id"]):
		return
	clear_away()
	if was.any(func(id: String) -> bool: return not absent.has(id)) and Play.has_map():
		var at := Play._party_center()
		if at != Vector2.INF:
			Play.place_party(at)
	Play.initiative_changed.emit()
	Play.tokens_changed.emit()


## Takes the figures of whoever is away off the map (every level) and out of the fight.
static func clear_away() -> void:
	for id: String in CampaignOps.absent_of(session_now()):
		var c := Play.initiative.find_by_character(id)
		if not c.is_empty():
			Play.initiative.remove(str(c["id"]))
		if not Play.has_map():
			continue
		var map := Play.active_map()
		for e: Dictionary in MapLevels.all_tokens(map):
			var t: Dictionary = e["token"]
			if str(t.get("character_id", "")) != id:
				continue
			if str(e["level"]) == MapLevels.active_id(map):
				Play.remove_token(str(t["id"]))
			else:
				(MapLevels.data_of(map, str(e["level"]))["tokens"] as Array).erase(t)
				Play.mark_dirty()
