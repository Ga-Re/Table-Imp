class_name StepAbilities
extends WizardStep
## Creation step "Attribute" (design 5.7 step 5, 2.8 (1)): standard array (assign each value once; "Recommended for
## <class>" fills core.standard_array_by_class), point buy (live budget 27), rolling 4d6 drop lowest six times through
## the dice tray with visibility "gm" (never on the TV, recorded in the roll history; each result used once) and – helper
## off only – manual scores. The final scores below show the species / background bonuses and the cap.
##
## Values: method (standard | point_buy | roll | manual), base ({ability: score}), rolls ([[d, d, d, d] × 6]).

const METHODS: Array[String] = ["standard", "point_buy", "roll", "manual"]
const METHOD_LABELS := {"standard": "Standard array", "point_buy": "Point buy", "roll": "Roll", "manual": "Manual"}


func _init() -> void:
	id = "abilities"


func title() -> String:
	return I18n.t("Ability scores##sheet")


func applies(_before: Dictionary) -> bool:
	return wiz.rules() != null


func method() -> String:
	return str(values.get("method", "standard"))


## The array of the rules (default 15, 14, 13, 12, 10, 8).
func array() -> Array:
	var rs := wiz.rules()
	var out: Array = []
	var sa: Variant = rs.core("standard_array", [15, 14, 13, 12, 10, 8]) if rs != null else [15, 14, 13, 12, 10, 8]
	for v: Variant in (sa if sa is Array else []):
		out.append(Store.i(v))
	return out


## Standard array arranged for the class (core.standard_array_by_class), else in ability order.
func recommended(cls: String) -> Dictionary:
	var rs := wiz.rules()
	var by: Variant = rs.core("standard_array_by_class", {}) if rs != null else {}
	if by is Dictionary and (by as Dictionary).get(cls) is Dictionary:
		var d := {}
		for a: String in CharCalc.ABILITIES:
			d[a] = Store.i((by[cls] as Dictionary).get(a, 10), 10)
		return d
	var arr := array()
	var out := {}
	for i in CharCalc.ABILITIES.size():
		out[CharCalc.ABILITIES[i]] = int(arr[i]) if i < arr.size() else 10
	return out


## The scores to apply (method default: the recommended standard array; point buy starts at 8).
func base(before: Dictionary) -> Dictionary:
	if values.get("base") is Dictionary:
		var d := {}
		for a: String in CharCalc.ABILITIES:
			d[a] = Store.i((values["base"] as Dictionary).get(a, 10), 10)
		return d
	match method():
		"point_buy":
			var d2 := {}
			for a: String in CharCalc.ABILITIES:
				d2[a] = 8
			return d2
		"roll":
			var sums := roll_sums()
			if sums.size() == 6:
				return _arranged(before, sums)
	return recommended(StepBackground._class_of(before))


## The six roll totals (best three of four dice each).
func roll_sums() -> Array:
	var out: Array = []
	for r: Variant in values.get("rolls", []):
		if r is Array:
			var vals: Array = (r as Array).map(func(x: Variant) -> int: return Store.i(x))
			vals.sort()
			var t := 0
			for i in range(maxi(0, vals.size() - 3), vals.size()):
				t += int(vals[i])
			out.append(t)
	return out


## Values sorted like the recommended array of the class (highest roll where the class puts its highest score).
func _arranged(before: Dictionary, vals: Array) -> Dictionary:
	var rec := recommended(StepBackground._class_of(before))
	var order: Array = CharCalc.ABILITIES.duplicate()
	order.sort_custom(func(a: String, b: String) -> bool: return int(rec[a]) > int(rec[b]))
	var sorted := vals.duplicate()
	sorted.sort()
	sorted.reverse()
	var out := {}
	for i in order.size():
		out[order[i]] = int(sorted[i]) if i < sorted.size() else 10
	return out


func set_value(key: String, v: Variant) -> bool:
	if key == "method" and str(v) != method():
		values.erase("base")
		if str(v) != "roll":
			values.erase("rolls")
	if key.begins_with("score:"):
		_set_score(key.substr(6), Store.i(v))
		return true
	values[key] = v
	return true


## One score; with an assigned pool (standard array, rolls) the ability that had this value gets the old one (swap).
func _set_score(ab: String, v: int) -> void:
	var before := wiz.doc_before(wiz.index_of(id))
	var b := base(before)
	var old := int(b.get(ab, 10))
	if method() in ["standard", "roll"]:
		for other: String in CharCalc.ABILITIES:
			if other != ab and int(b[other]) == v:
				b[other] = old
				break
	b[ab] = v
	values["base"] = b


## Rolls 4d6 (drop lowest) six times through the dice tray, hidden from the TV ("gm"). -> the six rolls
func roll_dice() -> Array:
	var rolls: Array = []
	var who := str(wiz.doc_before(wiz.index_of(id)).get("name", ""))
	for i in 6:
		var res := DiceTray.roll("4d6kh3", {"visibility": "gm", "kind": "ability_roll", "who": who, "label": I18n.t("Ability score"),
			"open": false})
		var dice: Array = []
		for t: Variant in res.get("terms", []):
			if t is Dictionary and str((t as Dictionary).get("kind", "")) == "dice":
				for d: Variant in (t as Dictionary).get("dice", []):
					dice.append(Store.i((d as Dictionary).get("value", 0)))
		if dice.size() != 4:
			dice = [Store.i(res.get("total", 10))]
		rolls.append(dice)
	values["method"] = "roll"
	values.erase("base")
	wiz.set_step_value(id, "rolls", rolls)
	return rolls


func apply(before: Dictionary) -> Dictionary:
	var a := {"method": method(), "base": base(before)}
	if method() == "roll":
		a["rolls"] = values.get("rolls", [])
	var r := wiz.build_action(before, "set_abilities", a)
	return {"ok": true, "doc": r["doc"], "errors": r["errors"]}


func validate(before: Dictionary, after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not wiz.strict(after):
		return out
	var rs := wiz.rules()
	var b := base(before)
	match method():
		"standard":
			if not bool(CharValidate.standard_array(b, rs)["ok"]):
				out.append(I18n.t("Use every value of the standard array once."))
		"point_buy":
			var pb := CharValidate.point_buy(b, rs)
			if not bool(pb["ok"]):
				out.append(I18n.t("Point buy: %d of %d points spent; each score 8 to 15.") % [int(pb["spent"]), int(pb["budget"])])
		"roll":
			if roll_sums().size() != 6:
				out.append(I18n.t("Roll the ability scores first."))
			elif not CharValidate.rolls_match(b, values.get("rolls", [])):
				out.append(I18n.t("Use every roll once."))
		"manual":
			out.append(I18n.t("Manual scores need the rules helper off."))
	return out


func build(box: VBoxContainer, before: Dictionary, after: Dictionary) -> void:
	var strict_on := wiz.strict(after)
	var bar := UI.flow([], 6)
	bar.name = "Methods"
	for m: String in METHODS:
		if m == "manual" and strict_on:
			continue
		var chip := UI.chip(I18n.t(str(METHOD_LABELS[m])), m == method(), func(_on: bool) -> void: wiz.set_step_value(id, "method", m))
		chip.name = "Method_" + m
		bar.add_child(chip)
	box.add_child(bar)
	var b := base(before)
	var cls := StepBackground._class_of(before)
	match method():
		"standard":
			if not cls.is_empty():
				box.add_child(UI.button(I18n.t("Recommended for %s") % wiz.name_of("class", cls), "sparkles", func() -> void:
					wiz.set_step_value(id, "base", recommended(cls))))
		"point_buy":
			var pb := CharValidate.point_buy(b, wiz.rules())
			var l := UI.label(I18n.t("Points: %d of %d") % [int(pb["spent"]), int(pb["budget"])])
			l.name = "Budget"
			box.add_child(l)
		"roll":
			var rb := UI.button(I18n.t("Roll 4d6 six times"), "dice-5", func() -> void: roll_dice())
			rb.name = "RollDice"
			rb.tooltip_text = I18n.t("Rolled in the dice tray, visible to the game master only – never on the TV.")
			box.add_child(rb)
			var sums := roll_sums()
			if not sums.is_empty():
				box.add_child(UI.muted(I18n.t("Rolls: %s") % ", ".join(sums.map(func(x: Variant) -> String: return str(x))), true))
	var da := wiz.derive(after)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.name = "Scores"
	grid.add_theme_constant_override("h_separation", UI.s(12))
	for a: String in CharCalc.ABILITIES:
		grid.add_child(UI.label(CharValidate.ability_label(a)))
		grid.add_child(_editor(a, int(b.get(a, 10))))
		var row: Dictionary = (da.get("abilities", {}) as Dictionary).get(a, {})
		var score := int(row.get("score", b.get(a, 10)))
		var mod := CharCalc.ability_mod(score)
		var fin := UI.label("= %d (%s)" % [score, ("+%d" % mod) if mod >= 0 else str(mod)])
		fin.name = "Final_" + a
		fin.tooltip_text = _parts(row, wiz)
		fin.mouse_filter = Control.MOUSE_FILTER_PASS
		grid.add_child(fin)
	box.add_child(grid)
	var cap := Store.i(wiz.rules().core("ability_max", 20), 20) if wiz.rules() != null else 20
	box.add_child(UI.muted(I18n.t("Final scores include the bonuses of species, background and level; the maximum is %d.") % cap, true))


func _editor(a: String, v: int) -> Control:
	var pool: Array = []
	match method():
		"standard":
			pool = array()
		"roll":
			pool = roll_sums()
	if not pool.is_empty():
		var items: Array = []
		for p: Variant in pool:
			items.append([str(p), int(p)])
		var o := UI.option(items, v, func(x: Variant) -> void: wiz.set_step_value(id, "score:" + a, int(x)))
		o.name = "Score_" + a
		return o
	var lo := 8 if method() == "point_buy" else 1
	var hi := 15 if method() == "point_buy" else 30
	var s := UI.spin(lo, hi, 1, v, func(x: float) -> void: wiz.set_step_value(id, "score:" + a, int(x)))
	s.name = "Score_" + a
	return s


## Tooltip of a final score: one line per source in the UI language ("Base value +15", "Soldier +2").
static func _parts(row: Dictionary, w: WizardSteps = null) -> String:
	var out := PackedStringArray()
	for p: Variant in row.get("parts", []):
		if p is Dictionary:
			out.append("%s %+d" % [src_name(str((p as Dictionary).get("src", "")), w), int((p as Dictionary).get("v", 0))])
	return "\n".join(out)


## Readable name of an ability score source ("base", "background:soldier", "feat:…", "species:dwarf" …).
static func src_name(src: String, w: WizardSteps) -> String:
	if src == "base":
		return I18n.t("Base value")
	if src.contains(":"):
		var kind := src.get_slice(":", 0)
		var slug := src.substr(kind.length() + 1).get_slice(":", 0)
		if w != null and kind in ["species", "lineage", "background", "feat", "feature", "class", "subclass", "item", "magic_item"]:
			var n := w.name_of(kind, slug)
			if not n.is_empty():
				return n
		return SheetStatKit.src_label(null, src)
	return SheetStatKit.src_label(null, src)
