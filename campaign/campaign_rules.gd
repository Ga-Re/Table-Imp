class_name CampaignRules
extends RefCounted
## House rules of a campaign, campaign.settings.rules: {on: {key: true}, own: [text]}. Rules marked with an effect change
## the app (counters, rest lengths, flanking marks, the maximum on level-up); every rule is listed in Play ("House rules").
## Table settings (TABLE_SETTINGS, e.g. phone_sheet) are stored in the same `on` dict but are permissions, not game rules:
## active() and markdown() never list them.

## [key, label, what it does, has an effect]
const RULES: Array = [
	["potion_bonus", "Healing potion as a bonus action", "Drinking a healing potion yourself only takes a bonus action.", false],
	["ammo", "Count ammunition", "Every character sheet gets a counter; the token menu in Play uses one piece.", true],
	["rations", "Count rations", "Every character sheet gets a counter; each in-game day that passes uses one ration.", true],
	["flanking", "Flanking gives advantage", "In combat the map marks tokens that are attacked from two opposite sides.", true],
	["gritty", "Slow healing (gritty rests)", "A short rest takes 8 hours, a long rest 7 days. The calendar buttons follow.", true],
	["crit_max", "Brutal critical hits", "A critical hit deals the full damage of the dice plus one normal roll.", false],
	["nat20", "Natural 20 and 1 always count", "A 20 always succeeds and a 1 always fails, also for ability checks and saves.", false],
	["secret_death", "Secret death saves", "Only the GM sees the death saving throws.", false],
	["exhausted_down", "Exhaustion at 0 hit points", "Whoever drops to 0 hit points gains one level of exhaustion.", false],
	["encumbrance", "Weight counts", "Characters who carry too much are slowed.", false],
	["hp_max_level", "Maximum hit points on level-up", "On a level-up the character sheet also offers the maximum of the hit die (besides average and roll).", true],
]

## Per-campaign table settings, [key, label, what it does, has an effect]. Stored in settings.rules.on like the rules (absent
## = off), shown in form() under "Players' phones", never listed as house rules.
const TABLE_SETTINGS: Array = [
	["phone_sheet", "Players tick their sheet on their phones", "Spell slots, class resources, hit dice and heroic inspiration of their own character. Off: the phone only shows them.", true],
]


static func defaults() -> Dictionary:
	return {"on": {}, "own": []}


static func of(cid: String) -> Dictionary:
	return CampaignSettings.section(cid, "rules", defaults())


static func is_on(cid: String, key: String) -> bool:
	return not cid.is_empty() and bool((of(cid)["on"] as Dictionary).get(key, false))


## House rule: a level-up also offers the maximum of the hit die (Q3).
static func hp_max_level(cid: String) -> bool:
	return is_on(cid, "hp_max_level")


## Table setting: players may tick slots, resources, hit dice and inspiration of their sheet on their phones (Q2, default off).
static func phone_sheet(cid: String) -> bool:
	return is_on(cid, "phone_sheet")


## [[title, text]] of the active rules, own rules last (title only).
static func active(cid: String) -> Array:
	var r := of(cid)
	var out: Array = []
	for d: Array in RULES:
		if bool((r["on"] as Dictionary).get(str(d[0]), false)):
			out.append([I18n.t(str(d[1])), I18n.t(str(d[2]))])
	for t: Variant in (r["own"] as Array):
		if not str(t).strip_edges().is_empty():
			out.append([str(t).strip_edges(), ""])
	return out


## The rules as Markdown for the player display (without the notes on what the app does).
static func markdown(cid: String) -> String:
	var lines := PackedStringArray()
	for r: Array in active(cid):
		lines.append("- **%s**" % r[0])
	return "\n".join(lines)

# ================================================================ effects

## Counters a character sheet shows: [[field, label]].
static func supplies(cid: String) -> Array:
	var out: Array = []
	if is_on(cid, "ammo"):
		out.append(["ammo", I18n.t("Ammunition")])
	if is_on(cid, "rations"):
		out.append(["rations", I18n.t("Rations")])
	return out


static func rest_minutes(cid: String, long: bool) -> int:
	if is_on(cid, "gritty"):
		return 7 * 1440 if long else 480
	return CampaignCalendar.LONG_REST if long else CampaignCalendar.SHORT_REST


static func rest_label(cid: String, long: bool) -> String:
	if is_on(cid, "gritty"):
		return I18n.t("Long rest (7 days)") if long else I18n.t("Short rest (8 h)")
	return I18n.t("Long rest (8 h)") if long else I18n.t("Short rest (1 h)")


## How long a rest takes, as text ("1 h", "8 h", "7 days"; gritty rests: "8 h" / "7 days").
static func rest_duration(cid: String, long: bool) -> String:
	if is_on(cid, "gritty"):
		return I18n.t("7 days##rest") if long else I18n.t("8 h##rest")
	return I18n.t("8 h##rest") if long else I18n.t("1 h##rest")


## Calendar moved on: every active character eats one ration per day that began. Not when the date is set by hand or
## turned back.
static func on_time(cid: String, from: int, to: int, reason: String) -> void:
	if reason == "set" or to <= from or not is_on(cid, "rations"):
		return
	var days := CalendarDef.day_of_minute(to) - CalendarDef.day_of_minute(from)
	if days <= 0:
		return
	var hungry := PackedStringArray()
	for ch in Campaigns.characters_of_campaign(cid):
		if str(ch.get("status", "active")) != "active":
			continue
		var have := Store.i(ch.get("rations", 0))
		if have < days:
			hungry.append(str(ch["name"]))
		if have > 0:
			ch["rations"] = maxi(0, have - days)
			Campaigns.save_character(ch)
	if hungry.is_empty():
		App.toast(I18n.t("Everyone used %d rations.") % days if days > 1 else I18n.t("Everyone used one ration."), "info")
	else:
		App.toast(I18n.t("No rations left: %s") % ", ".join(hungry), "warning")


## Ids of tokens that are flanked: two opponents next to them on opposite sides (the line between the two goes through
## opposite sides or corners of the token's space). Square grids; tokens = Model.token() list, cell = px per cell.
static func flanked(tokens: Array, cell: float) -> Dictionary:
	var out := {}
	var list: Array = tokens.filter(func(t: Variant) -> bool: return t is Dictionary and _fights(t))
	for t: Dictionary in list:
		var r := _space(t, cell)
		var near: Array = []
		for o: Dictionary in list:
			if _opposed(t, o) and _space(o, cell).grow(cell * 0.5).intersects(r) and not _space(o, cell).grow(-cell * 0.25).intersects(r):
				near.append(Store.v2(o["pos"]))
		for i in near.size():
			for k in range(i + 1, near.size()):
				if _opposite(r, near[i], near[k]):
					out[str(t["id"])] = true
	return out


static func _fights(t: Dictionary) -> bool:
	if str(t.get("kind", "")) == "marker" or bool(t.get("hidden", false)) or str(t.get("disposition", "")) == "neutral":
		return false
	if Store.i(t.get("hp_max", 0)) > 0 and Store.i(t.get("hp", 0)) <= 0:
		return false
	for c: Variant in Conditions.rules_keys(t.get("conditions", [])):   # own conditions count as what they imply
		if str(c) in ["Incapacitated", "Paralyzed", "Petrified", "Stunned", "Unconscious"]:
			return false
	return true


static func _opposed(a: Dictionary, b: Dictionary) -> bool:
	return (str(a.get("disposition", "")) == "hostile") != (str(b.get("disposition", "")) == "hostile")


static func _space(t: Dictionary, cell: float) -> Rect2:
	var s := maxf(1.0, Store.f(t.get("size", 1.0), 1.0)) * cell
	return Rect2(Store.v2(t["pos"]) - Vector2(s, s) * 0.5, Vector2(s, s))


static func _opposite(r: Rect2, a: Vector2, b: Vector2) -> bool:
	# where the segment a–b enters and leaves the space
	var d := b - a
	var t0 := 0.0
	var t1 := 1.0
	for ax in 2:
		if absf(d[ax]) < 0.001:
			if a[ax] < r.position[ax] - 0.001 or a[ax] > r.end[ax] + 0.001:
				return false
			continue
		var u := (r.position[ax] - a[ax]) / d[ax]
		var v := (r.end[ax] - a[ax]) / d[ax]
		t0 = maxf(t0, minf(u, v))
		t1 = minf(t1, maxf(u, v))
	if t0 > t1 + 0.0001:
		return false
	var p := a + d * t0
	var q := a + d * t1
	var eps := r.size.x * 0.02 + 0.01
	for ax in 2:
		if (absf(p[ax] - r.position[ax]) < eps and absf(q[ax] - r.end[ax]) < eps) or (absf(q[ax] - r.position[ax]) < eps and absf(p[ax] - r.end[ax]) < eps):
			return true
	return false

# ================================================================ form

## Check boxes + own rules; edits `rules` in place and calls changed().
static func form(rules: Dictionary, changed: Callable) -> Control:
	Model.fill(rules, defaults())
	var box := UI.vbox([], 10)
	for d: Array in RULES:
		box.add_child(_row(rules, d, "Rule_", changed))
	var own := UI.text_edit("\n".join(PackedStringArray((rules["own"] as Array).map(func(x: Variant) -> String: return str(x)))), I18n.t("One rule per line, e.g. “Rerolling a 1 on initiative is allowed”"), 90, func(t: String) -> void:
		rules["own"] = Array(t.split("\n", false)).filter(func(x: String) -> bool: return not x.strip_edges().is_empty())
		changed.call())
	own.name = "OwnRules"
	box.add_child(UI.section(I18n.t("Own rules"), own))
	var table := UI.vbox([], 10)
	for d: Array in TABLE_SETTINGS:
		table.add_child(_row(rules, d, "Setting_", changed))
	table.name = "TableSettings"
	box.add_child(UI.section(I18n.t("Players' phones##rules"), table))
	return box


## One check box with its note and the "works in the app" badge; edits rules.on[key] (absent = off).
static func _row(rules: Dictionary, d: Array, prefix: String, changed: Callable) -> Control:
	var key := str(d[0])
	if not (rules["on"] is Dictionary):
		rules["on"] = {}
	var cb := UI.check(I18n.t(str(d[1])), bool((rules["on"] as Dictionary).get(key, false)), func(on: bool) -> void:
		if on:
			rules["on"][key] = true
		else:
			(rules["on"] as Dictionary).erase(key)
		changed.call())
	cb.name = prefix + key
	var info := UI.muted(I18n.t(str(d[2])), true)
	var m := UI.margin(info, 0, 0, 0)
	m.add_theme_constant_override("margin_left", UI.s(28))
	var head := UI.hbox([cb], 6)
	if bool(d[3]):
		head.add_child(CampaignUi.badge(I18n.t("works in the app"), AppTheme.SUCCESS))
	return UI.vbox([head, m], 0)
