class_name CampaignUnits
extends RefCounted
## Own units of a campaign ("3 goblins (30 ft)"), campaign.settings.units:
##   {on, count (units per map cell = 5 ft), one, many, combat_original,
##    show: {map: {gm, players}, sheet: {gm, players}}}   each "original" | "own" | "both"
##    tv_measure: show measurements of the GM on the player display}
## "map" = measuring and templates, "sheet" = speed / darkvision of characters (party table, Play, phones).

const PLACES := [["map", "Measuring on the map"], ["sheet", "Speed and darkvision"]]
const MODES := [["Original", "original"], ["Own unit", "own"], ["Both", "both"]]
const EXAMPLES := [["Goblins (half a goblin = 5 ft)", 0.5, "Goblin", "Goblins"], ["Fists (3 fists = 5 ft)", 3.0, "Fist", "Fists"], ["Paces (2 paces = 5 ft)", 2.0, "Pace", "Paces"], ["Metres (1.5 m = 5 ft)", 1.5, "m", "m"]]
const FT_PER_CELL := 5.0


static func defaults() -> Dictionary:
	return {"on": false, "count": 0.5, "one": "", "many": "", "combat_original": false, "tv_measure": false,
		"show": {"map": {"gm": "both", "players": "both"}, "sheet": {"gm": "both", "players": "both"}}}


static func of(cid: String) -> Dictionary:
	return CampaignSettings.section(cid, "units", defaults())


## "3 goblins (30 ft)" or what the settings say. cells = the distance in map cells, original = the usual text.
static func text(cid: String, cells: float, original: String, place: String, players: bool = false) -> String:
	var u := of(cid)
	if not bool(u["on"]) or str(u["many"]).strip_edges().is_empty():
		return original
	var mode := str(((u["show"] as Dictionary).get(place, {}) as Dictionary).get("players" if players else "gm", "both"))
	if bool(u["combat_original"]) and _fighting(cid):
		mode = "original"
	match mode:
		"original":
			return original
		"own":
			return own_text(u, cells)
	return "%s (%s)" % [own_text(u, cells), original]


static func _fighting(cid: String) -> bool:
	return Play.is_running() and str(Play.active_scene().get("campaign_id", "")) == cid and not Play.initiative.is_empty()


static func own_text(u: Dictionary, cells: float) -> String:
	var v := cells * Store.f(u.get("count", 1.0), 1.0)
	var one := str(u.get("one", "")).strip_edges()
	var many := str(u.get("many", "")).strip_edges()
	return ("%s %s" % [number(v), one if absf(v) <= 1.001 and v > 0.001 and not one.is_empty() else many]).strip_edges()


## 2.5 → "2½", 0.25 → "¼", 3.0 → "3", 1.3 → "1.3" (decimal comma in German).
static func number(v: float) -> String:
	var whole := floorf(v + 0.001)
	var rest := v - whole
	for f: Array in [[0.25, "¼"], [0.5, "½"], [0.75, "¾"]]:
		if absf(rest - float(f[0])) < 0.02:
			return ("" if whole < 1.0 else str(int(whole))) + str(f[1])
	if absf(rest) < 0.05 or rest > 0.95:
		return str(roundi(v))
	var t := "%.1f" % v
	return t.replace(".", ",") if I18n.t(MapGeo.DECIMAL_POINT) == "," else t


## Speed / darkvision in feet.
static func feet(cid: String, ft: float, players: bool = false) -> String:
	return text(cid, ft / FT_PER_CELL, "%d ft" % roundi(ft), "sheet", players)


## The running campaign or the first unfinished one of a character ("" = none).
static func campaign_of(character_id: String) -> String:
	var found := ""
	for c in Campaigns.list_campaigns():
		if (c.get("character_ids", []) as Array).has(character_id):
			if Play.is_running() and str(Play.active_scene().get("campaign_id", "")) == str(c["id"]):
				return str(c["id"])
			if found.is_empty() and str(c.get("status", "")) != "finished":
				found = str(c["id"])
	return found

# ================================================================ form

## Form that edits `u` in place and calls changed() afterwards (wizard, settings tab).
static func form(u: Dictionary, changed: Callable) -> Control:
	Model.fill(u, defaults())
	var box := UI.vbox([], 10)
	var details := UI.vbox([], 8)
	var sample := UI.label("")
	sample.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var refresh := func() -> void:
		details.visible = bool(u["on"])
		sample.text = I18n.t("Example: 30 ft = %s") % own_text(u, 6.0)
	var count := UI.spin(0.01, 1000.0, 0.01, Store.f(u["count"], 0.5), func(v: float) -> void:
		u["count"] = v
		refresh.call()
		changed.call())
	count.custom_minimum_size.x = UI.s(90)
	var one := UI.line_edit(I18n.t("one, e.g. goblin"), str(u["one"]), func(t: String) -> void:
		u["one"] = t
		refresh.call()
		changed.call())
	var many := UI.line_edit(I18n.t("several, e.g. goblins"), str(u["many"]), func(t: String) -> void:
		u["many"] = t
		refresh.call()
		changed.call())
	for e: LineEdit in [one, many]:
		e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.check(I18n.t("Use an own unit of length"), bool(u["on"]), func(on: bool) -> void:
		u["on"] = on
		if on and str(u["many"]).is_empty():
			u["count"] = float(EXAMPLES[0][1])
			u["one"] = I18n.t(str(EXAMPLES[0][2]))
			u["many"] = I18n.t(str(EXAMPLES[0][3]))
			count.set_value_no_signal(float(u["count"]))
			one.text = str(u["one"])
			many.text = str(u["many"])
		refresh.call()
		changed.call()))
	details.add_child(UI.hbox([UI.label(I18n.t("5 ft (one map square) =")), count, one, many], 6))
	var chips := UI.flow([], 4)
	for ex: Array in EXAMPLES:
		chips.add_child(UI.button(I18n.t(str(ex[0])), "", func() -> void:
			u["count"] = float(ex[1])
			u["one"] = I18n.t(str(ex[2]))
			u["many"] = I18n.t(str(ex[3]))
			count.set_value_no_signal(float(ex[1]))
			one.text = str(u["one"])
			many.text = str(u["many"])
			refresh.call()
			changed.call(), "Flat"))
	details.add_child(chips)
	details.add_child(sample)
	# who sees what where
	var grid := UI.grid(3)
	grid.add_theme_constant_override("h_separation", UI.s(14))
	grid.add_theme_constant_override("v_separation", UI.s(6))
	for head: String in ["", I18n.t("You (GM)"), I18n.t("Players")]:
		grid.add_child(UI.label(head, "Small"))
	for pl: Array in PLACES:
		grid.add_child(UI.label(I18n.t(str(pl[1]))))
		for who: String in ["gm", "players"]:
			var show: Dictionary = (u["show"] as Dictionary)[str(pl[0])]
			var o := UI.option(MODES.map(func(m: Array) -> Array: return [I18n.t(str(m[0])), m[1]]), str(show.get(who, "both")), func(v: Variant) -> void:
				show[who] = str(v)
				changed.call())
			o.name = "Show_%s_%s" % [pl[0], who]
			grid.add_child(o)
	details.add_child(UI.section(I18n.t("Who sees what"), grid))
	details.add_child(UI.check(I18n.t("In combat always show the original"), bool(u["combat_original"]), func(on: bool) -> void:
		u["combat_original"] = on
		changed.call()))
	box.add_child(details)
	box.add_child(UI.check(I18n.t("Show my measurements on the player display"), bool(u["tv_measure"]), func(on: bool) -> void:
		u["tv_measure"] = on
		changed.call()))
	refresh.call()
	return box
