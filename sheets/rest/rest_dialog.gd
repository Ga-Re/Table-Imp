class_name RestDialog
extends VBoxContainer
## The rest dialog of a character sheet (design 5.12, Q4): the content of a dialog that runs a short or a long rest through
## the sheet session (SheetActions does the rules, 5.8) and, only when asked, advances the campaign calendar.
##
## Short rest: per hit die type a spinner "spend" (up to what is left) and one value field per spent die – typed, or rolled
## with the dice tray ("Roll", one tray entry per die type); a live preview shows the healing (each die: roll + CON
## modifier, at least 0). Dice still without a value are rolled when the rest is taken.
## Long rest: what will come back (hit points, hit dice per edition, slots, resources, exhaustion, death saves, spell
## replacements, granted inspiration); 2014 asks whether there was food and drink when exhaustion would drop.
## Calendar: the check box "Advance the campaign calendar (1 h / 8 h …)" is shown only for a character in a campaign whose
## calendar module is on. It is OFF every time the dialog opens; ticked, CampaignCalendar.short_rest / long_rest(cid) runs
## after the rest (with the gritty-rests lengths and the rations rule, as the calendar buttons do).
##
## open() shows it in a dialog; make() builds the content alone (tests, embedding). apply() takes the rest.

## Emitted after a rest was taken: the session action's result plus {calendar: bool}.
signal rested(result: Dictionary)

var session: SheetSession
var long := false
## Campaign of the character ("" = none).
var cid := ""
## The calendar check box (always built; hidden without a campaign calendar).
var calendar_check: CheckBox
## Short rest: die ("d10") -> SpinBox "spend".
var spend_spins: Dictionary = {}
## Short rest: die -> Array of SpinBox (one per spent die, 0 = not rolled yet).
var roll_spins: Dictionary = {}
## Live preview (short rest) or summary heading (long rest).
var preview: Label
## 2014 long rest: food and drink (exhaustion only drops with it). Null when not asked.
var food_check: CheckBox
## The dialog of open() (null for make()).
var dialog: AcceptDialog

var _dice_boxes: Dictionary = {}     # die -> HBoxContainer holding the value spinners
var _summary: VBoxContainer
var _rng: Variant = null             # tests: a RandomNumberGenerator handed to the dice tray


## Texts here are translated where they are made (I18n.t); Godot's automatic translation stays off below this node, so
## names (rules data, user text) and the English fallback of a "Key##context" are never translated a second time (with an
## outdated language package "Save##short" fell back to "Save" and showed the Save button's translation).
func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE and auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED


## Shows the dialog for a short (long = false) or a long rest. Returns the content (its `dialog` is the window).
static func open(p_owner: Node, p_session: SheetSession, p_long: bool) -> RestDialog:
	var c := make(p_session, p_long)
	var title := CampaignRules.rest_label(c.cid, p_long)
	c.dialog = UI.dialog(p_owner, title, c, func() -> void: c._on_ok(), I18n.t("Rest##verb"), 460.0)
	c.dialog.name = "RestDialog"
	return c


## The content alone.
static func make(p_session: SheetSession, p_long: bool) -> RestDialog:
	var c := RestDialog.new()
	c.session = p_session
	c.long = p_long
	c.cid = p_session.campaign_id() if p_session != null else ""
	c.name = "RestContent"
	c._build()
	return c


## Is the calendar check box offered (character in a campaign with the calendar module on)?
static func calendar_offered(campaign_id: String) -> bool:
	return not campaign_id.is_empty() and not Campaigns.get_campaign(campaign_id).is_empty() and CampaignSettings.module_on(campaign_id, "calendar")


## Use this random number generator for the dice rolls (tests).
func use_rng(rng: RandomNumberGenerator) -> void:
	_rng = rng

# ================================================================ build

func _build() -> void:
	add_theme_constant_override("separation", UI.s(10))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if session == null:
		add_child(UI.muted(I18n.t("No character.")))
		return
	if long:
		_build_long()
	else:
		_build_short()
	calendar_check = UI.check(I18n.t("Advance the campaign calendar (%s)") % CampaignRules.rest_duration(cid, long), false)
	calendar_check.name = "CalendarCheck"
	calendar_check.tooltip_text = CampaignRules.rest_label(cid, long)
	calendar_check.visible = calendar_offered(cid)
	add_child(calendar_check)
	if not session.changed.is_connected(_on_session_changed):
		session.changed.connect(_on_session_changed)


func _build_short() -> void:
	var hd := _hit_dice()
	var con := SheetActions.ability_mod(session.derived, "con")
	add_child(UI.muted(I18n.t("Spend hit dice to heal: each die heals its roll + your Constitution modifier (%+d).") % con, true))
	if hd.is_empty():
		add_child(UI.muted(I18n.t("This character has no hit dice."), true))
	var dice: Array = hd.keys()
	dice.sort_custom(func(x: Variant, y: Variant) -> bool: return str(x).trim_prefix("d").to_int() > str(y).trim_prefix("d").to_int())
	for die: Variant in dice:
		var key := str(die)
		var left := _left(key)
		var sp := UI.spin(0, left, 1, 0, func(_v: float) -> void: _sync_rolls(key))
		sp.name = "Spend_" + key
		sp.editable = left > 0
		spend_spins[key] = sp
		var roll := UI.button(I18n.t("Roll"), "dices", func() -> void: roll_missing(key), "Flat", I18n.t("Roll the spent dice in the dice tray"))
		roll.name = "Roll_" + key
		var head := UI.hbox([UI.label(I18n.t("d%d") % key.trim_prefix("d").to_int()), UI.muted(I18n.t("%d of %d left") % [left, int(_dict(hd[key]).get("max", 0))]), sp, UI.muted(I18n.t("spend")), roll], 8)
		var vals := UI.hbox([], 6)
		vals.name = "Values_" + key
		_dice_boxes[key] = vals
		roll_spins[key] = []
		add_child(UI.vbox([head, vals], 4))
	preview = UI.label("")
	preview.name = "Preview"
	preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(preview)
	var res := _resources(["short", "short_one"])
	var back := PackedStringArray()
	if not res.is_empty():
		back.append(I18n.t("Resources: %s") % ", ".join(res))
	if Store.i(_sheet().get("pact_used", 0)) > 0:
		back.append(I18n.t("Pact magic slots"))
	if not back.is_empty():
		add_child(UI.muted(I18n.t("Also back: %s") % "; ".join(back), true))
	_update_preview()


func _build_long() -> void:
	preview = UI.label(I18n.t("After the long rest:"))
	preview.name = "Preview"
	add_child(preview)
	_summary = UI.vbox([], 4)
	_summary.name = "Summary"
	add_child(_summary)
	var conds: Array = session.doc.get("conditions") if session.doc.get("conditions") is Array else []
	if session.rs != null and session.rs.edition == "2014" and PeopleUtil.exhaustion_level(conds) > 0:
		food_check = UI.check(I18n.t("The character ate and drank (exhaustion drops by one)"), true, func(_on: bool) -> void: _fill_summary())
		food_check.name = "FoodCheck"
		add_child(food_check)
	_fill_summary()


## The lines of the long-rest summary ([] = nothing to restore).
func summary_lines() -> Array[String]:
	var out: Array[String] = []
	var doc := session.doc
	var hp := Store.i(doc.get("hp", 0))
	var hp_max := Store.i(doc.get("hp_max", 0))
	if hp_max > 0 and hp < hp_max:
		out.append(I18n.t("Hit points: %d → %d") % [hp, hp_max])
	if Store.i(doc.get("hp_temp", 0)) > 0:
		out.append(I18n.t("Temporary hit points end"))
	var hd := _hit_dice()
	var total := 0
	var spent := 0
	for die: Variant in hd:
		total += Store.i(_dict(hd[die]).get("max", 0))
		spent += mini(Store.i(_dict(_sheet().get("hit_dice_spent")).get(str(die), 0)), Store.i(_dict(hd[die]).get("max", 0)))
	var regain := session.rs.adapter.long_rest_hit_dice(total) if session.rs != null and session.rs.adapter != null else total
	var back := mini(spent, regain)
	if back > 0:
		out.append(I18n.t("Hit dice: %d of %d spent come back") % [back, spent])
	var slots := 0
	for v: Variant in _dict(_sheet().get("slots_used")).values():
		slots += maxi(0, Store.i(v))
	if slots > 0:
		out.append(I18n.t("Spell slots: %d come back") % slots)
	if Store.i(_sheet().get("pact_used", 0)) > 0:
		out.append(I18n.t("Pact magic slots come back"))
	var res := _resources(["short", "short_one", "long"])
	if not res.is_empty():
		out.append(I18n.t("Resources: %s") % ", ".join(res))
	var conds: Array = doc.get("conditions") if doc.get("conditions") is Array else []
	var ex := PeopleUtil.exhaustion_level(conds)
	if ex > 0:
		if food_check != null and not food_check.button_pressed:
			out.append(I18n.t("Exhaustion stays at %d (no food and drink)") % ex)
		else:
			out.append(I18n.t("Exhaustion: %d → %d") % [ex, ex - 1])
	if doc.has(SheetActions.DEATH_KEY):
		out.append(I18n.t("The death saving throws end"))
	if _gets_swaps():
		out.append(I18n.t("Spells may be replaced"))
	for gr: Variant in _arr(session.derived.get("rest_grants")):
		if gr is Dictionary and str((gr as Dictionary).get("on", "long_rest")) == "long_rest" and str((gr as Dictionary).get("what", "")) == "inspiration" \
				and not bool(_sheet().get("inspiration", false)):
			out.append(I18n.t("Heroic Inspiration"))
			break
	return out


func _fill_summary() -> void:
	if _summary == null:
		return
	for c: Node in _summary.get_children():
		_summary.remove_child(c)
		c.queue_free()
	var lines := summary_lines()
	if lines.is_empty():
		_summary.add_child(UI.muted(I18n.t("Nothing to restore – the rest only lets time pass."), true))
	for t: String in lines:
		var l := UI.label("• " + t)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_summary.add_child(l)

# ================================================================ short rest: dice

## One value spinner per spent die of this type (values already typed or rolled stay).
func _sync_rolls(die: String) -> void:
	var box: HBoxContainer = _dice_boxes.get(die)
	var sp: SpinBox = spend_spins.get(die)
	if box == null or sp == null:
		return
	var list: Array = roll_spins[die]
	var want := int(sp.value)
	var sides := die.trim_prefix("d").to_int()
	while list.size() < want:
		var v := UI.spin(0, sides, 1, 0, func(_x: float) -> void: _update_preview())
		v.name = "Value_%s_%d" % [die, list.size()]
		v.tooltip_text = I18n.t("Roll of the die (0 = not rolled yet)")
		v.custom_minimum_size.x = UI.s(70)
		box.add_child(v)
		list.append(v)
	while list.size() > want:
		var v: SpinBox = list.pop_back()
		box.remove_child(v)
		v.queue_free()
	_update_preview()


## Rolls every spent die of this type that has no value yet (one dice tray entry). -> the rolled values
func roll_missing(die: String) -> Array[int]:
	var out: Array[int] = []
	var list: Array = roll_spins.get(die, [])
	var empty: Array[SpinBox] = []
	for v: SpinBox in list:
		if int(v.value) <= 0:
			empty.append(v)
	if empty.is_empty():
		return out
	var opts := {"kind": "hit_die", "who": str(session.doc.get("name", "")), "label": I18n.t("Hit die %s") % (I18n.t("d%d") % die.trim_prefix("d").to_int())}
	if _rng != null:
		opts["rng"] = _rng
	var res := DiceTray.roll("%dd%d" % [empty.size(), die.trim_prefix("d").to_int()], opts)
	if not bool(res.get("ok", false)):
		App.toast(str(res.get("error", "")), "error")
		return out
	var faces: Array[int] = []
	for t: Variant in _arr(res.get("terms")):
		if t is Dictionary and str((t as Dictionary).get("kind", "")) == "dice":
			for dv: Variant in _arr((t as Dictionary).get("dice")):
				if dv is Dictionary and bool((dv as Dictionary).get("kept", true)):
					faces.append(Store.i((dv as Dictionary).get("value", 0)))
	for i in mini(faces.size(), empty.size()):
		empty[i].set_value_no_signal(faces[i])
		out.append(faces[i])
	_update_preview()
	return out


## {spend: {die: n}, rolls: {die: [values]}} of the dialog as it is (values 0 = not rolled yet).
func choice() -> Dictionary:
	var spend := {}
	var rolls := {}
	for die: String in spend_spins:
		var n := int((spend_spins[die] as SpinBox).value)
		if n <= 0:
			continue
		spend[die] = n
		var vals: Array = []
		for v: SpinBox in roll_spins.get(die, []):
			vals.append(int(v.value))
		rolls[die] = vals
	return {"spend": spend, "rolls": rolls}


## Healing of the values entered so far -> {hp, missing (dice without a value)}.
func healing() -> Dictionary:
	var con := SheetActions.ability_mod(session.derived, "con")
	var hp := 0
	var missing := 0
	var ch := choice()
	for die: Variant in ch["rolls"]:
		for v: Variant in ch["rolls"][die]:
			if int(v) <= 0:
				missing += 1
			else:
				hp += maxi(0, int(v) + con)
	return {"hp": hp, "missing": missing}


func _update_preview() -> void:
	if preview == null or long:
		return
	var h := healing()
	var cur := Store.i(session.doc.get("hp", 0))
	var mx := Store.i(session.doc.get("hp_max", 0))
	var after := mini(mx, cur + int(h["hp"])) if mx > 0 else cur + int(h["hp"])
	var t := I18n.t("Heals %d hit points (%d → %d).") % [int(h["hp"]), cur, after]
	if int(h["missing"]) > 0:
		t += " " + I18n.t("%d dice are not rolled yet – they are rolled when you rest.") % int(h["missing"])
	if (choice()["spend"] as Dictionary).is_empty():
		t = I18n.t("No hit dice spent.")
	preview.text = t

# ================================================================ apply

## Takes the rest: rolls missing dice, runs the session action, then advances the calendar when ticked.
## -> the action's result plus {calendar: bool}
func apply() -> Dictionary:
	if session == null or session.is_closed():
		return {"ok": false, "error": I18n.t("The sheet is closed."), "calendar": false}
	var r: Dictionary
	if long:
		var args := {}
		if food_check != null:
			args["food"] = food_check.button_pressed
		r = session.act("long_rest", args)
	else:
		for die: String in spend_spins:
			roll_missing(die)
		r = session.act("short_rest", choice())
	var cal := false
	if bool(r.get("ok", false)) and calendar_check != null and calendar_check.visible and calendar_check.button_pressed:
		if long:
			CampaignCalendar.long_rest(cid)
		else:
			CampaignCalendar.short_rest(cid)
		cal = true
	r["calendar"] = cal
	rested.emit(r)
	return r


func _on_ok() -> void:
	var r := apply()
	if not bool(r.get("ok", false)):
		App.toast(str(r.get("error", "")), "error")
		return
	if long:
		App.toast(I18n.t("%s finished the long rest.") % str(session.doc.get("name", "")), "success")
	else:
		var healed := int(_dict(r.get("result")).get("healed", 0))
		App.toast(I18n.t("%s finished the short rest (+%d hit points).") % [str(session.doc.get("name", "")), healed], "success")


func _on_session_changed(_keys: Array) -> void:
	if session == null or not is_inside_tree():
		return
	if long:
		_fill_summary()
		return
	for die: String in spend_spins:
		var sp: SpinBox = spend_spins[die]
		var left := _left(die)
		sp.max_value = left
		sp.editable = left > 0
	_update_preview()


func _exit_tree() -> void:
	if session != null and session.changed.is_connected(_on_session_changed):
		session.changed.disconnect(_on_session_changed)

# ================================================================ helpers

func _hit_dice() -> Dictionary:
	return _dict(session.derived.get("hit_dice"))


## Hit dice of this type that are not spent.
func _left(die: String) -> int:
	return maxi(0, Store.i(_dict(_hit_dice().get(die)).get("max", 0)) - Store.i(_dict(_sheet().get("hit_dice_spent")).get(die, 0)))


## Display names of the used resources that come back with these resets.
func _resources(resets: Array) -> PackedStringArray:
	var out := PackedStringArray()
	var used := _dict(_sheet().get("resources"))
	for r: Variant in _arr(session.derived.get("resources")):
		if not (r is Dictionary) or not (str((r as Dictionary).get("reset", "long")) in resets):
			continue
		var id := str((r as Dictionary).get("id", ""))
		if Store.i(_dict(used.get(id)).get("used", 0)) > 0:
			var n := str((r as Dictionary).get("name", ""))
			n = n if not n.is_empty() else session.name_of("feature", id)
			# a short rest gives one use back (all on a long rest)
			if str((r as Dictionary).get("reset", "")) == "short_one" and not ("long" in resets):
				n = I18n.t("%s (one use)") % n
			out.append(n)
	return out


## Does a long rest grant spell replacements (2.8 (6))? Tried on a copy.
func _gets_swaps() -> bool:
	if session.rs == null:
		return false
	var before := _dict(_sheet().get("swaps"))
	var g := CharBuild.grant_swaps(session.doc.duplicate(true), session.rs, {"event": "long_rest"})
	if not bool(g.get("ok", false)) or not (g.get("doc") is Dictionary):
		return false
	var after := _dict(_dict((g["doc"] as Dictionary).get("sheet")).get("swaps"))
	return not SheetDoc.same(before, after)


func _sheet() -> Dictionary:
	return _dict(session.doc.get("sheet"))


static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func _arr(v: Variant) -> Array:
	return v if v is Array else []
