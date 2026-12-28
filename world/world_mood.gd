class_name WorldMood
extends RefCounted
## The mood of a region or town (WorldLocal keys music, sounds, weather): the rows of its dialog and the line that
## suggests it when the party arrives there. The app only suggests; the GM applies it or puts it away.


static func rows(box: Control, e: Dictionary, around: Callable) -> void:
	var refs := {}
	var music := UI.hbox([], 6)
	music.name = "LocalMusic"
	var sounds := UI.vbox([], 4)
	sounds.name = "LocalSounds"
	refs["fill"] = func() -> void:
		UI.clear(music)
		UI.clear(sounds)
		var id := str(e["music"])
		music.add_child(_pick(box, name_of(id) if not id.is_empty() else str(around.call("music", func(v: Variant) -> String: return name_of(str(v)))), "music", func(item: Dictionary) -> void:
			e["music"] = str(item["id"])
			(refs["fill"] as Callable).call_deferred()))
		if not id.is_empty():
			music.add_child(UI.icon_button("x", I18n.t("Remove"), func() -> void:
				e["music"] = ""
				(refs["fill"] as Callable).call_deferred(), 15))
		for s: Variant in e["sounds"]:
			var l := UI.label(name_of(str(s)))
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.clip_text = true
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sounds.add_child(UI.hbox([l, UI.icon_button("x", I18n.t("Remove"), func() -> void:
				e["sounds"] = (e["sounds"] as Array).filter(func(x: Variant) -> bool: return str(x) != str(s))
				(refs["fill"] as Callable).call_deferred(), 15)], 6))
		sounds.add_child(_pick(box, I18n.t("Add sound …"), "volume-2", func(item: Dictionary) -> void:
			if not (e["sounds"] as Array).has(str(item["id"])):
				e["sounds"] = (e["sounds"] as Array) + [str(item["id"])]
			(refs["fill"] as Callable).call_deferred()))
	(refs["fill"] as Callable).call()
	box.add_child(UI.form_row(I18n.t("Music"), UI.expand(music, true, false), 150))
	box.add_child(UI.form_row(I18n.t("Sounds"), UI.expand(sounds, true, false), 150))
	var states: Array = [[around.call("weather", func(v: Variant) -> String: return CalendarWeather.label(str(v))), ""]]
	for st: String in CalendarWeather.STATES:
		states.append([CalendarWeather.label(st), st])
	var weather := UI.option(states, str(e["weather"]), func(v: Variant) -> void: e["weather"] = str(v))
	weather.name = "LocalWeather"
	weather.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(UI.form_row(I18n.t("Usual weather"), UI.expand(weather, true, false), 150))
	box.add_child(UI.min_size(UI.muted(I18n.t("When the party arrives here on the world map, the app suggests music, sounds and weather. Nothing starts by itself."), true), 480))


static func _pick(owner: Control, text: String, icon: String, chosen: Callable) -> Button:
	var filter := {"kind": "sound"}
	var b := UI.button(text, icon, func() -> void: AssetPicker.pick(owner, filter, chosen, I18n.t("Choose sound")), "Flat")
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	AssetPicker.drop_on(b, filter, chosen)
	return b


static func name_of(id: String) -> String:
	var it := Library.get_item(id)
	return str(it.get("name", "")) if not it.is_empty() else I18n.t("Deleted sound")


## The mood where the party of a campaign stands: {key: page, music, sounds, weather}; {} = nothing set there.
static func here(cid: String) -> Dictionary:
	var wid := WorldPrefs.world_for(cid)
	var pages := WorldLocal.here(cid)
	var out := {}
	var from := ""
	for k: String in ["music", "sounds", "weather"]:
		var f := WorldLocal.find(wid, pages, k, null)
		if f[0] != null:
			out[k] = f[0]
			if from.is_empty():
				from = str(f[1])
	var state := AtlasNews.of(cid, pages)        # a siege or a festival has its own
	for k: String in ["music", "sounds", "weather"] if not state.is_empty() else []:
		if not state[k].is_empty():
			out[k] = state[k]
			if from.is_empty():
				from = pages[0]
	if not out.is_empty():
		out["page"] = from
	return out


static func text(mood: Dictionary) -> String:
	var out := PackedStringArray()
	if mood.has("music"):
		out.append(name_of(str(mood["music"])))
	for s: Variant in mood.get("sounds", []):
		out.append(name_of(str(s)))
	if mood.has("weather"):
		out.append(CalendarWeather.label(str(mood["weather"])))
	return " · ".join(out)


static func apply(cid: String, mood: Dictionary) -> void:
	if mood.has("weather"):
		CampaignCalendar.set_weather(cid, str(mood["weather"]))
	if Play.audio == null or not Play.is_running():
		return
	if mood.has("music"):
		Play.audio.play_music(str(mood["music"]))
	for s: Variant in mood.get("sounds", []):
		if Play.audio.find_layer(str(s)) < 0:
			Play.audio.add_layer(str(s))


## The line above the world map; it shows itself when the party has come to a place with another mood.
class Bar:
	extends PanelContainer
	var cid := ""
	var _last := ""

	func setup(p_cid: String) -> void:
		cid = p_cid
		name = "MoodBar"
		_last = str(WorldMood.here(cid))
		visible = false

	func follow() -> void:
		if Atlas.is_world(cid) or AtlasWalk.is_walking(cid):
			return
		var mood := WorldMood.here(cid)
		if str(mood) == _last:
			return
		_last = str(mood)
		UI.clear(self)
		visible = not mood.is_empty()
		if mood.is_empty():
			return
		var l := UI.label(I18n.t("Mood of %s: %s") % [WorldLocal.title(str(mood["page"])), WorldMood.text(mood)])
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.tooltip_text = l.text + ("" if Play.is_running() else "\n" + I18n.t("Music and sounds need a running scene; now only the weather is set."))
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var go := UI.button(I18n.t("Apply"), "check", func() -> void:
			WorldMood.apply(cid, mood)
			visible = false)
		go.name = "ApplyMood"
		go.disabled = not Play.is_running() and not mood.has("weather")
		add_child(UI.margin(UI.hbox([UI.icon_rect("music", 16, AppTheme.ACCENT), l, go, UI.icon_button("x", I18n.t("Not now"), func() -> void: visible = false, 15)], 8), 6))
