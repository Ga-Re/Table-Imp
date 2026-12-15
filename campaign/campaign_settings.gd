class_name CampaignSettings
extends RefCounted
## Per-campaign settings (campaign.settings, see Model.campaign). Modules: parts of the app a campaign can do without.
## Switching one off only hides it for this campaign – nothing is deleted. A missing key = switched on.

## [key, label, icon, description]; texts are translated at display.
const MODULES: Array = [
	["combat", "Combat tracker", "swords", "Encounters of the scenes and the initiative tracker in Play"],
	["atlas", "World maps", "globe", "World, region and city maps with places, distances and travel"],
	["notes", "Notes & wiki", "notebook-pen", "Note tabs of the campaign, its sessions and scenes"],
	["audio", "Audio & ambience", "music", "Music, ambience and sound pads; scenes start silently when switched off"],
	["handouts", "Handouts", "image", "Pictures and texts you show to the players"],
	["calendar", "Calendar", "calendar", "In-game date and time of day, also for the light on outdoor maps"],
	["weather", "Weather", "cloud-rain", "Weather that changes on its own, with effects on the player display"],
	["log", "Session log", "scroll", "The list of events; it keeps recording in the background when hidden"],
	["generators", "Generators", "wand-sparkles", "Names, loot and rumours in the Play dock"],
]


## Is the module switched on for this campaign? An unknown campaign has everything.
static func module_on(cid: String, key: String) -> bool:
	var c := Campaigns.get_campaign(cid) if not cid.is_empty() else {}
	if c.is_empty():
		return true
	if key == "weather":     # lives in the calendar, where "Generate weather" switches the same thing
		return module_on(cid, "calendar") and bool(CampaignCalendar.read_state(cid).get("weather_enabled", true))
	return bool(_modules(c).get(key, true))


## Changes `campaign` in place; the caller saves it. The weather is written to the calendar at once.
static func set_module(campaign: Dictionary, key: String, on: bool) -> void:
	if key == "weather":
		CampaignCalendar.set_option(str(campaign["id"]), "weather_enabled", on)
		return
	var m := _modules(campaign)
	if on:
		m.erase(key)
	else:
		m[key] = false


## Settings the WORLD of a campaign holds for all its campaigns (Wiki world.settings); edit them, then Wiki.save_world().
const WORLD_SECTIONS := ["units", "currency"]


## A section of campaign.settings ("rules") or of its world's settings ("units", "currency", WORLD_SECTIONS), filled with `defaults`; editing it changes the campaign
## (save it afterwards). Unknown campaign: the defaults.
static func section(cid: String, key: String, defaults: Dictionary) -> Dictionary:
	var c := Campaigns.get_campaign(cid) if not cid.is_empty() else {}
	if c.is_empty():
		return defaults
	_modules(c)                              # makes sure that settings is a dictionary
	var s: Dictionary = c["settings"]
	if WORLD_SECTIONS.has(key):
		# the world decides (December 2026): all campaigns of a world share currency and units of length
		var w := Wiki.world_of(cid)
		if not w.is_empty():
			var ws: Dictionary = w["settings"]
			if not ws.has(key):
				ws[key] = (s[key] as Dictionary).duplicate(true) if s.get(key) is Dictionary else {}
				Wiki.save_world(w)
			s = ws
	if not (s.get(key) is Dictionary):
		s[key] = {}
	for k: String in defaults:               # a wrong type in a hand-edited file counts as missing
		if (s[key] as Dictionary).has(k) and (defaults[k] is Dictionary or defaults[k] is Array) and typeof(s[key][k]) != typeof(defaults[k]):
			(s[key] as Dictionary).erase(k)
	return Model.fill(s[key], defaults)


static func _modules(c: Dictionary) -> Dictionary:
	if not (c.get("settings") is Dictionary):
		c["settings"] = {}
	var s: Dictionary = c["settings"]
	if not (s.get("modules") is Dictionary):
		s["modules"] = {}
	return s["modules"]


## Check boxes of all modules. is_on(key) -> bool, set_on(key, on). Returns {control, refresh: Callable()}.
static func modules_form(is_on: Callable, set_on: Callable) -> Dictionary:
	var boxes := {}
	var rows := UI.vbox([], 10)
	var refresh := func() -> void:
		for k: String in boxes:
			(boxes[k] as CheckBox).set_pressed_no_signal(bool(is_on.call(k)))
		var cal := bool(is_on.call("calendar"))
		(boxes["weather"] as CheckBox).disabled = not cal
		if not cal:
			(boxes["weather"] as CheckBox).set_pressed_no_signal(false)
	for def: Array in MODULES:
		var key := str(def[0])
		var cb := UI.check(I18n.t(str(def[1])), bool(is_on.call(key)), func(on: bool) -> void:
			set_on.call(key, on)
			refresh.call())
		cb.name = "Module_" + key
		boxes[key] = cb
		var text := UI.vbox([cb, UI.margin(UI.muted(I18n.t(str(def[3])), true), 0, 0, 0)], 0)
		(text.get_child(1) as MarginContainer).add_theme_constant_override("margin_left", UI.s(28))
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ic := UI.icon_rect(str(def[2]), 18, AppTheme.MUTED)
		ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		rows.add_child(UI.hbox([ic, text], 10))
	refresh.call()
	return {"control": rows, "refresh": refresh}
