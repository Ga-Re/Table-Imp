extends SheetWidget
## Hit dice (design 4.4 "hit_dice"): one row per die type (d10, d6 …) with pips for the dice left and a button that spends
## one die: it rolls the die + Constitution modifier through the dice tray and heals that much (SheetActions). Long rests
## bring them back (rest dialog). A free sheet without rules classes has no hit dice to track.

const H := preload("res://sheets/stats/stat_kit.gd")

var _body: VBoxContainer


func _build() -> void:
	_body = UI.vbox([], 4)
	add_child(_body)


func refresh() -> void:
	if session == null or _body == null:
		return
	UI.clear(_body)
	var hd := H.dict(session.derived.get("hit_dice"))
	var dice: Array = hd.keys()
	dice.sort_custom(func(x: Variant, y: Variant) -> bool: return str(x).trim_prefix("d").to_int() > str(y).trim_prefix("d").to_int())
	if dice.is_empty():
		_body.add_child(UI.muted(I18n.t("No hit dice: they come from the classes of the rules."), true))
		return
	_body.add_child(UI.label(I18n.t("Hit dice"), "Small"))
	for die: Variant in dice:
		var info := H.dict(hd[die])
		var mx := Store.i(info.get("max", 0))
		var spent := clampi(Store.i(info.get("spent", 0)), 0, mx)
		var left := mx - spent
		var pips := UI.label("●".repeat(left) + "○".repeat(spent))
		pips.add_theme_color_override("font_color", AppTheme.ACCENT)
		pips.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		pips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pips.custom_minimum_size.x = UI.s(40)
		var count := UI.label(I18n.t("%d of %d left") % [left, mx], "Small")
		var row := UI.hbox([UI.label(str(die), "H3"), pips, count], 8)
		row.name = "Die_" + str(die)
		row.set_meta("die", str(die))
		row.set_meta("left", left)
		if editable():
			var b := UI.button(I18n.t("Spend"), "dice-5", func() -> void: spend(str(die)), "Flat",
				I18n.t("Roll %s + Constitution modifier and heal that much") % str(die))
			b.name = "Spend"
			b.disabled = left <= 0
			row.add_child(b)
		_body.add_child(UI.flow([row], 6))


## Spends one hit die: rolls it (dice tray, who = the character) and heals the result + CON modifier. roll > 0 uses that
## die result instead of rolling (a physical die). -> the action result.
func spend(die: String, roll: int = 0) -> Dictionary:
	var sides := die.trim_prefix("d").to_int()
	var n := roll
	if n <= 0:
		var r := H.do_roll(session, "hit_die." + die)
		if not bool(r.get("ok", false)):
			return r
		n = clampi(Store.i(r.get("total", 1)) - SheetActions.ability_mod(session.derived, "con"), 1, maxi(1, sides))
	return H.report(session.act("spend_hit_die", {"die": die, "roll": n}))
