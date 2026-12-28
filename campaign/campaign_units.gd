class_name CampaignUnits
extends RefCounted
## Lengths as a world shows them: feet, metres, both, or an own unit ("3 goblins (30 ft / 9 m)"). settings.units:
##   {base: "" = as the source says | "ft" | "m",
##    on, count (own units per map cell = 5 ft), one, many, short (for the map), combat_original,
##    show: {map: {gm, players}, sheet: {gm, players}}}   each one of MODES
##    round: "" | "half" | "whole" = how converted numbers are rounded,
##    tv_measure: show measurements of the GM on the player display}
## "map" = measuring and templates, "sheet" = speed / darkvision of characters, rules texts of the compendium.
## 5 ft = 1.5 m as in the rules.

const PLACES := [["map", "Measuring on the map"], ["sheet", "Sheets and rules texts"]]
const MODES := ["original", "other", "two", "cells", "cells_unit", "own", "both", "all"]      # unit | the other one | both | squares | squares (unit) | own | own (unit) | own (both)
const EXAMPLES := [["Goblins (half a goblin = 5 ft)", 0.5, "Goblin", "Goblins"], ["Fists (3 fists = 5 ft)", 3.0, "Fist", "Fists"], ["Paces (2 paces = 5 ft)", 2.0, "Pace", "Paces"]]
const M_PER_FT := 0.3

static var _plain: RegEx

const FT_PER_CELL := 5.0


static func defaults() -> Dictionary:
	return {"base": "", "on": false, "count": 0.5, "one": "", "many": "", "short": "", "round": "", "combat_original": false, "tv_measure": false,
		"show": {"map": {"gm": "both", "players": "both"}, "sheet": {"gm": "both", "players": "both"}}}


static func of(cid: String) -> Dictionary:
	return CampaignSettings.section(cid, "units", defaults())


## "3 goblins (30 ft)" or what the settings say. cells = the distance in map cells, original = the usual text.
static func text(cid: String, cells: float, original: String, place: String, players: bool = false) -> String:
	var u := of(cid)
	var mode := str(((u["show"] as Dictionary).get(place, {}) as Dictionary).get("players" if players else "gm", "both"))
	if bool(u["combat_original"]) and _fighting(cid):
		mode = "original"
	return shown(u, mode, cells, original, place == "map")


## One length in one of MODES. Without an own unit the modes with one fall back to the usual units.
static func shown(u: Dictionary, mode: String, cells: float, original: String, short: bool = false) -> String:
	var own := "" if not has_own(u) else own_text(u, cells, short)
	if own.is_empty():
		mode = {"own": "original", "both": "original", "all": "two"}.get(mode, mode)
	if mode == "own":
		return own
	var pair := usual(original, str(u.get("base", "")), str(u.get("round", "")))
	match mode:
		"cells":
			return squares(cells)
		"cells_unit":
			return "%s (%s)" % [squares(cells), pair[0]]
		"other":
			return pair[1]
		"two":
			return pair[0] if pair[0] == pair[1] else "%s (%s)" % pair
		"both":
			return "%s (%s)" % [own, pair[0]]
		"all":
			return "%s (%s)" % [own, pair[0] if pair[0] == pair[1] else "%s / %s" % pair]
	return pair[0]


static func has_own(u: Dictionary) -> bool:
	return bool(u.get("on", false)) and not str(u.get("many", "")).strip_edges().is_empty()


## "30 ft" (or "30/120 ft", "9 m") -> [in the unit wanted ("" = its own), in the other one]. Other texts stay as they are.
static func usual(original: String, base: String, rounding: String = "") -> Array:
	if _plain == null:
		_plain = RegEx.create_from_string("^([\\d.,]+)(?:/([\\d.,]+))? ?(ft|m)$")
	var m := _plain.search(original.strip_edges())
	if m == null:
		return [original, original]
	var metric := m.get_string(3) == "m"
	var other := PackedStringArray()
	for i in [1, 2]:
		if not m.get_string(i).is_empty():
			var v := m.get_string(i).replace(",", ".").to_float()
			other.append(decimal(rounded(v / M_PER_FT if metric else v * M_PER_FT, rounding)))
	var there := "%s %s" % ["/".join(other), "ft" if metric else "m"]
	return [original, there] if base.is_empty() or (base == "m") == metric else [there, original]


static func squares(cells: float) -> String:
	return I18n.t("1 square") if is_equal_approx(cells, 1.0) else I18n.t("%s squares") % number(cells)


## A converted number, as exact as the world wants it; what is not nothing never becomes 0.
static func rounded(v: float, rounding: String) -> float:
	if rounding.is_empty() or v == 0.0:
		return v
	var step := 0.5 if rounding == "half" else 1.0
	return maxf(step, roundf(v / step) * step) if v > 0.0 else roundf(v / step) * step


## Up to two decimals, a comma in German.
static func decimal(v: float) -> String:
	var t := ("%.2f" % v).rstrip("0").rstrip(".")
	return t.replace(".", ",") if I18n.t(MapGeo.DECIMAL_POINT) == "," else t


## Does this campaign show lengths differently from the usual "30 ft"?
static func changes(cid: String, place: String = "sheet", players: bool = false) -> bool:
	return not cid.is_empty() and text(cid, 1.0, "5 ft", place, players) != "5 ft"


static func _fighting(cid: String) -> bool:
	return Play.is_running() and str(Play.active_scene().get("campaign_id", "")) == cid and not Play.initiative.is_empty()


static func own_text(u: Dictionary, cells: float, short: bool = false) -> String:
	var v := cells * Store.f(u.get("count", 1.0), 1.0)
	var one := str(u.get("one", "")).strip_edges()
	var many := str(u.get("many", "")).strip_edges()
	var brief := str(u.get("short", "")).strip_edges()
	if short and not brief.is_empty():
		return "%s %s" % [number(v), brief]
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

## Form that edits `u` in place and calls changed() afterwards (wizard, world settings).
static func form(u: Dictionary, changed: Callable) -> Control:
	Model.fill(u, defaults())
	var box := UI.vbox([], 12)
	var details := UI.vbox([], 8)
	var grid := UI.grid(3)
	grid.add_theme_constant_override("h_separation", UI.s(14))
	grid.add_theme_constant_override("v_separation", UI.s(6))
	var refresh := func() -> void:
		details.visible = bool(u["on"])
		_fill_grid(grid, u, changed)
	var base := UI.option([[I18n.t("As in the source##unit"), ""], [I18n.t("Feet"), "ft"], [I18n.t("Metres"), "m"]], str(u["base"]), func(v: Variant) -> void:
		u["base"] = str(v)
		refresh.call()
		changed.call())
	base.name = "BaseUnit"
	base.custom_minimum_size.x = UI.s(200)
	base.tooltip_text = I18n.t("The unit that applies. “As in the source”: feet, or whatever a map or rules text uses. 5 ft are 1.5 m as in the rules.")
	var texts := UI.label(I18n.t("Unit of length"))
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.hbox([texts, base], 12))
	var rounds := UI.option([[I18n.t("Exact"), ""], [I18n.t("To halves"), "half"], [I18n.t("To whole numbers"), "whole"]], str(u["round"]), func(v: Variant) -> void:
		u["round"] = str(v)
		refresh.call()
		changed.call())
	rounds.name = "Rounding"
	rounds.custom_minimum_size.x = UI.s(200)
	rounds.tooltip_text = I18n.t("How numbers are rounded that were converted into another unit. The rules always count with the exact value.")
	var rounds_text := UI.label(I18n.t("Round converted numbers"))
	rounds_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.hbox([rounds_text, rounds], 12))
	var count := UI.spin(0.01, 1000.0, 0.01, Store.f(u["count"], 0.5), func(v: float) -> void:
		u["count"] = v
		refresh.call()
		changed.call())
	count.custom_minimum_size.x = UI.s(90)
	var edit := func(key: String, hint: String) -> LineEdit:
		var e := UI.line_edit(hint, str(u[key]), func(t: String) -> void:
			u[key] = t
			refresh.call()
			changed.call())
		e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		return e
	var one: LineEdit = edit.call("one", I18n.t("one, e.g. goblin"))
	var many: LineEdit = edit.call("many", I18n.t("several, e.g. goblins"))
	var short: LineEdit = edit.call("short", I18n.t("short, e.g. gob"))
	short.tooltip_text = I18n.t("Short form for measurements on the map, where there is little room. Empty = the whole word.")
	short.size_flags_stretch_ratio = 0.7
	var take := func(ex: Array) -> void:
		u["count"] = float(ex[1])
		u["one"] = I18n.t(str(ex[2]))
		u["many"] = I18n.t(str(ex[3]))
		u["short"] = ""
		count.set_value_no_signal(float(u["count"]))
		one.text = str(u["one"])
		many.text = str(u["many"])
		short.text = ""
	box.add_child(UI.check(I18n.t("Use an own unit of length"), bool(u["on"]), func(on: bool) -> void:
		u["on"] = on
		if on and str(u["many"]).is_empty():
			take.call(EXAMPLES[0])
		refresh.call()
		changed.call()))
	details.add_child(UI.hbox([UI.label(I18n.t("5 ft (one map square) =")), count, one, many, short], 6))
	var chips := UI.flow([], 4)
	for ex: Array in EXAMPLES:
		chips.add_child(UI.button(I18n.t(str(ex[0])), "", func() -> void:
			take.call(ex)
			refresh.call()
			changed.call(), "Flat"))
	details.add_child(chips)
	box.add_child(details)
	box.add_child(UI.section(I18n.t("Who sees what"), grid))
	box.add_child(UI.check(I18n.t("In combat always show the original"), bool(u["combat_original"]), func(on: bool) -> void:
		u["combat_original"] = on
		changed.call()))
	box.add_child(UI.check(I18n.t("Show my measurements on the player display"), bool(u["tv_measure"]), func(on: bool) -> void:
		u["tv_measure"] = on
		changed.call()))
	refresh.call()
	return box


## Who sees which units where. Every choice is written as 15 ft would look.
static func _fill_grid(grid: GridContainer, u: Dictionary, changed: Callable) -> void:
	UI.clear(grid)
	for head: String in ["", I18n.t("You (GM)"), I18n.t("Players")]:
		grid.add_child(UI.label(head, "Small"))
	for pl: Array in PLACES:
		grid.add_child(UI.label(I18n.t(str(pl[1]))))
		for who: String in ["gm", "players"]:
			var show: Dictionary = (u["show"] as Dictionary)[str(pl[0])]
			var modes: Array = MODES if has_own(u) else MODES.slice(0, 5)
			var now := str(show.get(who, "both"))
			if not modes.has(now):
				now = "two" if now == "all" else "original"
			var o := UI.option(modes.map(func(m: String) -> Array: return [shown(u, m, 3.0, "15 ft", str(pl[0]) == "map"), m]), now, func(v: Variant) -> void:
				show[who] = str(v)
				changed.call())
			o.name = "Show_%s_%s" % [pl[0], who]
			o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(o)
