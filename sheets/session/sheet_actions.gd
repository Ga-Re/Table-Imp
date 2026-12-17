class_name SheetActions
extends RefCounted
## Table actions on a character document (design 5.8, 6.0): hit points, death saves, spell slots, pact slots, hit dice,
## class resources, inspiration, short and long rests, adding an item by its name, and the dice formula of a roll key.
##
## Every function changes `doc` IN PLACE and returns {ok, changed: [paths], error (translated text), result: {…}}. Nothing
## here saves, rolls dice or touches the calendar: SheetSession / SheetService record, save and roll; the rest dialog
## advances the calendar (5.12). `derived` is the current CharCalc.derive output (with "eff", SheetDoc.effective).
##
## Death saves use the same OPTIONAL top-level key as RemoteApi (`death_saves: {success, fail}`): a missing key means "not
## dying", and every way back to HP above 0 erases it (SRD 5.2, CC BY 4.0, own words: at 0 HP a d20 of 10 or more is a
## success, less a failure, a 1 two failures, a 20 brings the character back with 1 HP; damage at 0 HP is a failure,
## a critical hit two; three successes = stable, three failures = dead).

const DEATH_KEY := "death_saves"
## Action names run() dispatches (the rest goes to CharBuild).
const ACTIONS: Array[String] = ["damage", "heal", "set_temp", "death_save", "use_slot", "use_pact", "spend_hit_die", "use_resource",
	"set_inspiration", "short_rest", "long_rest", "add_item_by_name"]
## Roll key heads roll_formula() understands.
const ROLL_KINDS: Array[String] = ["check", "save", "skill", "init", "attack", "damage", "death", "hit_die", "spell_attack", "formula"]


## Runs an action of ACTIONS by name with an argument dictionary (session / service / phone commands).
static func run(doc: Dictionary, rs: RuleSet, derived: Dictionary, action: String, a: Dictionary) -> Dictionary:
	match action:
		"damage":
			return damage(doc, Store.i(a.get("amount", 0)), bool(a.get("crit", false)))
		"heal":
			return heal(doc, Store.i(a.get("amount", 0)))
		"set_temp":
			return set_temp(doc, Store.i(a.get("value", a.get("amount", 0))))
		"death_save":
			return death_save(doc, a)
		"use_slot":
			return use_slot(doc, derived, Store.i(a.get("level", 0)), Store.i(a.get("delta", 1)))
		"use_pact":
			return use_pact(doc, derived, Store.i(a.get("delta", 1)))
		"spend_hit_die":
			return spend_hit_die(doc, rs, derived, str(a.get("die", "")), Store.i(a.get("roll", 0)))
		"use_resource":
			return use_resource(doc, derived, str(a.get("id", "")), Store.i(a.get("delta", 1)))
		"set_inspiration":
			return set_inspiration(doc, bool(a.get("on", true)))
		"short_rest":
			return short_rest(doc, rs, derived, a)
		"long_rest":
			return long_rest(doc, rs, derived, a)
		"add_item_by_name":
			return add_item_by_name(doc, rs, str(a.get("name", "")), maxi(1, Store.i(a.get("qty", 1), 1)))
	return _fail(I18n.t("Unknown sheet action “%s”.") % action)

# ================================================================ hit points and death saves

## True for a character at 0 HP that tracks HP and is not marked dead (RemoteApi.is_dying).
static func is_dying(doc: Dictionary) -> bool:
	return Store.i(doc.get("hp_max", 0)) > 0 and Store.i(doc.get("hp", 0)) <= 0 and str(doc.get("status", "active")) != "dead"


## {success, fail} (0/0 while the character has HP).
static func death_counts(doc: Dictionary) -> Dictionary:
	var d: Variant = doc.get(DEATH_KEY, {})
	if Store.i(doc.get("hp", 0)) > 0 or not (d is Dictionary):
		return {"success": 0, "fail": 0}
	return {"success": clampi(Store.i((d as Dictionary).get("success", 0)), 0, 3), "fail": clampi(Store.i((d as Dictionary).get("fail", 0)), 0, 3)}


## "dying" | "stable" | "dead" | "" (has HP).
static func death_state(doc: Dictionary) -> String:
	if not is_dying(doc):
		return "dead" if str(doc.get("status", "active")) == "dead" and Store.i(doc.get("hp", 0)) <= 0 else ""
	var d := death_counts(doc)
	if int(d["fail"]) >= 3:
		return "dead"
	if int(d["success"]) >= 3:
		return "stable"
	return "dying"


## Damage: temporary HP absorb first, HP never drop below 0. At 0 HP every hit is a failed death save instead (a critical
## hit two failures).
static func damage(doc: Dictionary, amount: int, crit: bool = false) -> Dictionary:
	if amount <= 0:
		return _fail(I18n.t("Enter an amount above 0."))
	if is_dying(doc):
		var d := death_counts(doc)
		d["fail"] = mini(3, int(d["fail"]) + (2 if crit else 1))
		doc[DEATH_KEY] = d
		return _ok([DEATH_KEY], {"death": _death_result(doc)})
	PeopleUtil.apply_damage(doc, amount)
	return _ok(["hp", "hp_temp"], {"hp": Store.i(doc.get("hp", 0))})


## Healing up to the maximum; any HP above 0 end the death saves.
static func heal(doc: Dictionary, amount: int) -> Dictionary:
	if amount <= 0:
		return _fail(I18n.t("Enter an amount above 0."))
	PeopleUtil.apply_heal(doc, amount)
	var changed: Array[String] = ["hp"]
	if Store.i(doc.get("hp", 0)) > 0 and doc.has(DEATH_KEY):
		doc.erase(DEATH_KEY)
		changed.append(DEATH_KEY)
	return _ok(changed, {"hp": Store.i(doc.get("hp", 0))})


## Temporary hit points: they do not stack, the new value replaces the old one.
static func set_temp(doc: Dictionary, n: int) -> Dictionary:
	doc["hp_temp"] = clampi(n, 0, 999)
	return _ok(["hp_temp"], {"hp_temp": doc["hp_temp"]})


## One death-save step: {roll: d20 total} or {op: "success" | "fail" | "reset"}. Only while dying (reset always).
## A natural 20 brings the character back with 1 HP (the key is erased), a 1 counts as two failures.
static func death_save(doc: Dictionary, result: Dictionary) -> Dictionary:
	var op := str(result.get("op", "roll" if result.has("roll") else ""))
	if op == "reset":
		if is_dying(doc):
			doc[DEATH_KEY] = {"success": 0, "fail": 0}
		else:
			doc.erase(DEATH_KEY)
		return _ok([DEATH_KEY], {"death": _death_result(doc)})
	if not is_dying(doc):
		return _fail(I18n.t("The character is not dying."))
	var d := death_counts(doc)
	match op:
		"success":
			d["success"] = mini(3, int(d["success"]) + 1)
		"fail":
			d["fail"] = mini(3, int(d["fail"]) + 1)
		"roll":
			var n := Store.i(result.get("roll", 0))
			if n < 1 or n > 20:
				return _fail(I18n.t("A death save is a d20 roll (1–20)."))
			if n == 20:
				doc.erase(DEATH_KEY)
				doc["hp"] = mini(1, maxi(1, Store.i(doc.get("hp_max", 1))))
				var out := _death_result(doc)
				out["revived"] = true
				return _ok(["hp", DEATH_KEY], {"death": out, "roll": n})
			if n == 1:
				d["fail"] = mini(3, int(d["fail"]) + 2)
			elif n >= 10:
				d["success"] = mini(3, int(d["success"]) + 1)
			else:
				d["fail"] = mini(3, int(d["fail"]) + 1)
		_:
			return _fail(I18n.t("Unknown death save step."))
	doc[DEATH_KEY] = d
	return _ok([DEATH_KEY], {"death": _death_result(doc)})

# ================================================================ spell slots, resources, inspiration

## Expend (delta > 0) or regain (delta < 0) slots of one spell level; bounded by the slot table.
static func use_slot(doc: Dictionary, derived: Dictionary, level: int, delta: int) -> Dictionary:
	var mx := 0
	for s: Variant in _arr(derived.get("slots")):
		if s is Dictionary and Store.i((s as Dictionary).get("level", 0)) == level:
			mx = Store.i((s as Dictionary).get("max", 0))
	if level < 1 or level > 9 or mx <= 0:
		return _fail(I18n.t("This character has no spell slots of level %d.") % level)
	var sh := _sheet(doc)
	var used: Dictionary = _dict_at(sh, "slots_used")
	var key := str(level)
	var now := Store.i(used.get(key, 0))
	var nxt := now + delta
	if nxt < 0 or nxt > mx:
		return _fail(I18n.t("No spell slot of level %d left.") % level if delta > 0 else I18n.t("All spell slots of level %d are already there.") % level)
	if nxt == 0:
		used.erase(key)
	else:
		used[key] = nxt
	return _ok(["sheet.slots_used"], {"level": level, "used": nxt, "max": mx})


## Pact magic slots (warlock).
static func use_pact(doc: Dictionary, derived: Dictionary, delta: int) -> Dictionary:
	var mx := Store.i(_dict(derived.get("pact")).get("max", 0))
	if mx <= 0:
		return _fail(I18n.t("This character has no pact magic slots."))
	var sh := _sheet(doc)
	var nxt := Store.i(sh.get("pact_used", 0)) + delta
	if nxt < 0 or nxt > mx:
		return _fail(I18n.t("No pact magic slot left.") if delta > 0 else I18n.t("All pact magic slots are already there."))
	sh["pact_used"] = nxt
	return _ok(["sheet.pact_used"], {"used": nxt, "max": mx})


## Spend one hit die ("d10") and heal roll + CON modifier (at least 0). roll = the die's result (1..N).
static func spend_hit_die(doc: Dictionary, _rs: RuleSet, derived: Dictionary, die: String, roll: int) -> Dictionary:
	var hd := _dict(_dict(derived.get("hit_dice")).get(die))
	var sides := die.trim_prefix("d").to_int()
	if hd.is_empty() or sides <= 0:
		return _fail(I18n.t("This character has no hit dice of type %s.") % die)
	var sh := _sheet(doc)
	var spent: Dictionary = _dict_at(sh, "hit_dice_spent")
	var now := Store.i(spent.get(die, 0))
	if now >= Store.i(hd.get("max", 0)):
		return _fail(I18n.t("No hit die %s left.") % die)
	if roll < 1 or roll > sides:
		return _fail(I18n.t("A roll of %s must be between 1 and %d.") % [die, sides])
	spent[die] = now + 1
	var gain := maxi(0, roll + ability_mod(derived, "con"))
	var changed: Array[String] = ["sheet.hit_dice_spent"]
	if gain > 0:
		var r := heal(doc, gain)
		changed.append_array(r["changed"])
	return _ok(changed, {"healed": gain, "die": die, "spent": now + 1})


## Use (delta > 0) or regain (delta < 0) uses of a class resource ("second-wind", "channel-divinity", …).
static func use_resource(doc: Dictionary, derived: Dictionary, id: String, delta: int) -> Dictionary:
	var mx := -1
	for r: Variant in _arr(derived.get("resources")):
		if r is Dictionary and str((r as Dictionary).get("id", "")) == id:
			mx = Store.i((r as Dictionary).get("max", 0))
	if mx < 0:
		return _fail(I18n.t("Unknown resource “%s”.") % id)
	var sh := _sheet(doc)
	var res: Dictionary = _dict_at(sh, "resources")
	var now := Store.i(_dict(res.get(id)).get("used", 0))
	var nxt := now + delta
	if nxt < 0 or nxt > mx:
		return _fail(I18n.t("No use of this resource left.") if delta > 0 else I18n.t("Every use of this resource is already there."))
	if not (res.get(id) is Dictionary):
		res[id] = {}
	res[id]["used"] = nxt
	return _ok(["sheet.resources"], {"id": id, "used": nxt, "max": mx})


## Heroic Inspiration (2024) / Inspiration (2014).
static func set_inspiration(doc: Dictionary, on: bool) -> Dictionary:
	_sheet(doc)["inspiration"] = on
	return _ok(["sheet.inspiration"], {"on": on})

# ================================================================ rests (5.8; the calendar is the rest dialog's job)

## Short rest. args: {spend: {"d10": 2}, rolls: {"d10": [7, 3]}} – each spent die heals its roll + CON modifier (at least 0).
## Resources that reset on a short rest and the pact magic slots come back.
static func short_rest(doc: Dictionary, rs: RuleSet, derived: Dictionary, args: Dictionary) -> Dictionary:
	var spend := _dict(args.get("spend"))
	var rolls := _dict(args.get("rolls"))
	var hd := _dict(derived.get("hit_dice"))
	# check everything first: a refused rest changes nothing
	for die: Variant in spend:
		var n := Store.i(spend[die])
		if n <= 0:
			continue
		var info := _dict(hd.get(str(die)))
		var left := Store.i(info.get("max", 0)) - Store.i(_dict(_sheet(doc).get("hit_dice_spent")).get(str(die), 0))
		if info.is_empty() or n > left:
			return _fail(I18n.t("Not enough hit dice %s left.") % str(die))
		var list := _arr(rolls.get(die))
		if list.size() < n:
			return _fail(I18n.t("Enter a roll for every hit die you spend."))
	var healed := 0
	var changed: Array[String] = []
	for die: Variant in spend:
		var list := _arr(rolls.get(die))
		for i in Store.i(spend[die]):
			var r := spend_hit_die(doc, rs, derived, str(die), Store.i(list[i]))
			if not bool(r["ok"]):
				return r
			healed += int((r["result"] as Dictionary).get("healed", 0))
			changed.append_array(r["changed"])
	var sh := _sheet(doc)
	var reset := _reset_resources(sh, derived, ["short"], ["short_one"])
	if not reset.is_empty():
		changed.append("sheet.resources")
	if Store.i(sh.get("pact_used", 0)) != 0:
		sh["pact_used"] = 0
		changed.append("sheet.pact_used")
	return _ok(_unique(changed), {"healed": healed, "resources": reset})


## Long rest: HP to the maximum, temporary HP gone, hit dice back per edition (2024 all, 2014 half – at least 1), every
## spell and pact slot back, short- and long-rest resources back, exhaustion −1 (2014 only with food and drink:
## args.food, default true), the death saves end, long_rest_one spell replacements and long-rest grants (Heroic
## Inspiration of the 2024 human) are given. Never moves the calendar.
static func long_rest(doc: Dictionary, rs: RuleSet, derived: Dictionary, args: Dictionary) -> Dictionary:
	var sh := _sheet(doc)
	var changed: Array[String] = ["hp", "hp_temp", "sheet.hit_dice_spent", "sheet.slots_used", "sheet.pact_used", "sheet.resources"]
	# exhaustion first: in 2014 level 4 halves the HP maximum, so the new maximum depends on it
	var conds: Array = doc.get("conditions") if doc.get("conditions") is Array else []
	var ex_before := PeopleUtil.exhaustion_level(conds)
	var ex_after := ex_before
	var food := bool(args.get("food", true))
	if ex_before > 0 and (rs == null or rs.edition != "2014" or food):
		ex_after = ex_before - 1
		if not (doc.get("conditions") is Array):
			doc["conditions"] = conds
		PeopleUtil.set_exhaustion(doc["conditions"], ex_after)
		changed.append("conditions")
	var hp_max := Store.i(doc.get("hp_max", 0))
	if ex_before >= 4 and ex_after < 4:
		for p: Variant in _arr(_dict(derived.get("hp_max")).get("parts")):
			if p is Dictionary and str((p as Dictionary).get("src", "")).begins_with("exhaustion"):
				hp_max -= Store.i((p as Dictionary).get("v", 0))     # the part is negative: undo the halving
	doc["hp"] = maxi(Store.i(doc.get("hp", 0)), hp_max)
	doc["hp_temp"] = 0
	if doc.has(DEATH_KEY):
		doc.erase(DEATH_KEY)
		changed.append(DEATH_KEY)
	# hit dice: regain per edition, the biggest dice first
	var hd := _dict(derived.get("hit_dice"))
	var spent: Dictionary = _dict_at(sh, "hit_dice_spent")
	var total := 0
	for die: Variant in hd:
		total += Store.i(_dict(hd[die]).get("max", 0))
	var regain := rs.adapter.long_rest_hit_dice(total) if rs != null and rs.adapter != null else total
	var regained := 0
	var dice: Array = spent.keys()
	dice.sort_custom(func(x: Variant, y: Variant) -> bool: return str(x).trim_prefix("d").to_int() > str(y).trim_prefix("d").to_int())
	for die: Variant in dice:
		var back := mini(Store.i(spent[die]), regain - regained)
		if back <= 0:
			continue
		regained += back
		spent[die] = Store.i(spent[die]) - back
		if Store.i(spent[die]) <= 0:
			spent.erase(die)
	sh["slots_used"] = {}
	sh["pact_used"] = 0
	var reset := _reset_resources(sh, derived, ["short", "short_one", "long"])
	if rs == null:
		sh["resources"] = {}
	# spell replacements allowed after a long rest (2.8 (6))
	if rs != null:
		var g := CharBuild.grant_swaps(doc, rs, {"event": "long_rest"})
		if bool(g.get("ok", false)) and (g["doc"] as Dictionary).get("sheet") is Dictionary:
			sh["swaps"] = ((g["doc"]["sheet"] as Dictionary).get("swaps", {}) as Dictionary).duplicate(true)
			changed.append("sheet.swaps")
	var grants: Array = []
	for gr: Variant in _arr(derived.get("rest_grants")):
		if gr is Dictionary and str((gr as Dictionary).get("on", "long_rest")) == "long_rest" and str((gr as Dictionary).get("what", "")) == "inspiration":
			sh["inspiration"] = true
			grants.append("inspiration")
			changed.append("sheet.inspiration")
	return _ok(_unique(changed), {"hp": doc["hp"], "hit_dice": regained, "resources": reset, "exhaustion": ex_after, "grants": grants})

# ================================================================ items

## Adds an item by its name (NpcActions.give_to, phones): a rules item (armor, weapons, gear, magic items) whose English or
## German name matches, else a compendium item of the rules' system, else a free item with that name.
## -> result {uid, ref, matched: "rules" | "compendium" | "free"}
static func add_item_by_name(doc: Dictionary, rs: RuleSet, name: String, qty: int = 1) -> Dictionary:
	var text := name.strip_edges()
	if text.is_empty():
		return _fail(I18n.t("Enter a name."))
	var ref := find_item_ref(rs, text)
	var matched := "rules" if not ref.is_empty() else ""
	if ref.is_empty():
		ref = _compendium_ref(rs, text)
		matched = "compendium" if not ref.is_empty() else "free"
	var a := {"qty": qty}
	if ref.is_empty():
		a["name"] = text
	else:
		a["ref"] = ref
		if matched == "compendium":
			a["name"] = text
	var r := CharBuild.add_item(doc, rs, a)
	if not bool(r.get("ok", false)):
		return _fail(str(r.get("error", "")))
	_sheet(doc)["items"] = ((r["doc"] as Dictionary)["sheet"] as Dictionary)["items"]
	var res: Dictionary = r.get("result", {})
	return _ok(["sheet.items"], {"uid": str(res.get("uid", "")), "ref": ref, "matched": matched})


## "item:<slug>" / "magic_item:<slug>" of a rules item whose name (any language) or slug matches; "" if none.
static func find_item_ref(rs: RuleSet, text: String) -> String:
	if rs == null:
		return ""
	var want := _norm(text)
	for pair: Array in [["armor", "item:"], ["weapons", "item:"], ["gear", "item:"], ["magic_items", "magic_item:"]]:
		var t := rs.table(str(pair[0]))
		for slug: Variant in t:
			var row: Variant = t[slug]
			if _norm(str(slug).replace("-", " ")) == want:
				return str(pair[1]) + str(slug)
			if row is Dictionary and _name_matches((row as Dictionary).get("name"), want):
				return str(pair[1]) + str(slug)
	return ""

# ================================================================ rolls

## The dice formula of a roll key. Keys: check.<a>, save.<a>, skill.<s>, init, attack.<uid>, damage.<uid>, death,
## hit_die.<dN>, spell_attack, formula:<text>. Effective values (overrides) are used; exhaustion adds its d20 penalty
## (2024) or disadvantage (2014). names(kind, slug) -> String labels skills (optional).
## -> {ok, formula, label, kind, mode ("" | "adv" | "dis"), error}
static func roll_formula(derived: Dictionary, key: String, names: Callable = Callable()) -> Dictionary:
	var eff := _dict(derived.get("eff"))
	var ex := _dict(derived.get("exhaustion"))
	var pen := Store.i(ex.get("d20", 0))
	var head := key.get_slice(".", 0) if not key.begins_with("formula:") else "formula"
	var rest := key.substr(head.length() + 1) if key.length() > head.length() else ""
	var out := {"ok": false, "formula": "", "label": "", "kind": head, "mode": "", "error": ""}
	match head:
		"check":
			if not (rest in SheetDoc.ABILITIES):
				return _bad(out, key)
			var b := Store.i(_dict(derived.get("checks")).get(rest, 0)) + _mod_shift(derived, rest)
			out["formula"] = _d20(b + pen)
			out["label"] = I18n.t("%s check") % SheetDoc.ability_name(rest)
			out["mode"] = "dis" if bool(ex.get("check_dis", false)) else ""
		"save":
			if not (rest in SheetDoc.ABILITIES):
				return _bad(out, key)
			var b := Store.i(eff.get("save." + rest, SheetDoc.dig(derived, ["saves", rest, "bonus"])))
			out["formula"] = _d20(b + pen)
			out["label"] = I18n.t("%s saving throw") % SheetDoc.ability_name(rest)
			out["mode"] = "dis" if bool(ex.get("attack_save_dis", false)) else ""
		"skill":
			var sk := _dict(_dict(derived.get("skills")).get(rest))
			if sk.is_empty():
				return _bad(out, key)
			var b := Store.i(eff.get("skill." + rest, sk.get("bonus", 0)))
			out["formula"] = _d20(b + pen)
			var label := str(names.call("skill", rest)) if names.is_valid() else ""
			out["label"] = label if not label.is_empty() else RuleSet.pretty(rest)
			out["mode"] = "dis" if bool(ex.get("check_dis", false)) else ""
		"init":
			var b := Store.i(eff.get("init", SheetDoc.dig(derived, ["init", "bonus"])))
			out["formula"] = _d20(b + pen)
			out["label"] = I18n.t("Initiative")
			out["mode"] = "dis" if bool(ex.get("check_dis", false)) else ""
		"attack", "damage":
			var at := _attack(derived, rest)
			if at.is_empty():
				return _bad(out, key)
			if head == "attack":
				out["formula"] = _add_pen(str(at.get("roll", "1d20")), pen)
				out["label"] = str(at.get("name", ""))
				out["mode"] = "dis" if bool(ex.get("attack_save_dis", false)) else ""
			else:
				out["formula"] = str(at.get("damage_roll", ""))
				out["label"] = I18n.t("%s: damage") % str(at.get("name", ""))
		"death":
			out["formula"] = "1d20"
			out["label"] = I18n.t("Death save")
		"hit_die":
			var sides := rest.trim_prefix("d").to_int()
			if sides <= 0 or not _dict(derived.get("hit_dice")).has(rest):
				return _bad(out, key)
			var m := ability_mod(derived, "con")
			out["formula"] = "1d%d%s" % [sides, ("%+d" % m) if m != 0 else ""]
			out["label"] = I18n.t("Hit die %s") % rest
		"spell_attack":
			var v: Variant = eff.get("spell_attack", derived.get("spell_attack"))
			var casting: Array = _arr(derived.get("spellcasting"))
			# no spellcasting class and no own value: nothing to roll
			if v == null or (casting.is_empty() and (derived.get("spell_attack") == null or SheetDoc.same(v, derived.get("spell_attack")))):
				return _bad(out, key)
			out["formula"] = _d20(Store.i(v) + pen)
			out["label"] = I18n.t("Spell attack")
			out["mode"] = "dis" if bool(ex.get("attack_save_dis", false)) else ""
		"formula":
			out["formula"] = key.substr(8).strip_edges()
			out["label"] = out["formula"]
			out["kind"] = "roll"
		_:
			return _bad(out, key)
	var p := DiceEngine.parse(str(out["formula"]))
	if not bool(p.get("ok", false)):
		out["error"] = str(p.get("error", ""))
		return out
	out["ok"] = true
	return out


## Effective ability modifier (an ability override counts).
static func ability_mod(derived: Dictionary, a: String) -> int:
	var eff := _dict(derived.get("eff"))
	if eff.has("ability." + a):
		return CharCalc.ability_mod(Store.i(eff["ability." + a], 10))
	return Store.i(SheetDoc.dig(derived, ["abilities", a, "mod"]), 0)

# ================================================================ internals

static func _ok(changed: Array, result: Dictionary = {}) -> Dictionary:
	return {"ok": true, "changed": changed, "error": "", "result": result}


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "changed": [], "error": msg, "result": {}}


static func _bad(out: Dictionary, key: String) -> Dictionary:
	out["ok"] = false
	out["error"] = I18n.t("Unknown roll “%s”.") % key
	return out


static func _death_result(doc: Dictionary) -> Dictionary:
	var d := death_counts(doc)
	d["state"] = death_state(doc)
	return d


## Resets the used counters of resources whose reset is in `resets`; resources whose reset is in `one` regain a single use
## (2024 Rage, Second Wind, Channel Divinity, Wild Shape on a short rest) -> the ids that changed.
static func _reset_resources(sh: Dictionary, derived: Dictionary, resets: Array, one: Array = []) -> Array:
	var res: Dictionary = _dict_at(sh, "resources")
	var out: Array = []
	for r: Variant in _arr(derived.get("resources")):
		if not (r is Dictionary):
			continue
		var reset := str((r as Dictionary).get("reset", "long"))
		if not (reset in resets) and not (reset in one):
			continue
		var id := str((r as Dictionary).get("id", ""))
		if res.get(id) is Dictionary and Store.i((res[id] as Dictionary).get("used", 0)) != 0:
			res[id]["used"] = 0 if reset in resets else maxi(0, Store.i((res[id] as Dictionary).get("used", 0)) - 1)
			out.append(id)
	return out


## Modifier difference of an ability override: checks follow the effective score.
static func _mod_shift(derived: Dictionary, a: String) -> int:
	return ability_mod(derived, a) - Store.i(SheetDoc.dig(derived, ["abilities", a, "mod"]), 0)


static func _attack(derived: Dictionary, uid: String) -> Dictionary:
	for at: Variant in _arr(derived.get("attacks")):
		if at is Dictionary and str((at as Dictionary).get("uid", "")) == uid:
			return at
	return {}


static func _d20(b: int) -> String:
	return "1d20%+d" % b if b != 0 else "1d20"


## "1d20+6" plus a d20 penalty (2024 exhaustion).
static func _add_pen(formula: String, pen: int) -> String:
	if pen == 0 or formula.is_empty():
		return formula
	var m := RegEx.create_from_string("^1d20([+-]\\d+)?$").search(formula.replace(" ", ""))
	if m != null:
		return _d20(m.get_string(1).to_int() + pen)
	return "%s%+d" % [formula, pen]


static func _compendium_ref(rs: RuleSet, text: String) -> String:
	var want := _norm(text)
	var opts := {"system": rs.system} if rs != null else {}
	for row: Dictionary in Compendium.search(text, ["item", "magic_item"], 50, opts):
		if _norm(str(row.get("name", ""))) == want or _norm(str(row.get("name_en", ""))) == want:
			var slug := RulesRefs.slug_of(row)
			if slug.is_empty():
				continue
			return ("magic_item:" if str(row.get("type", "")) == "magic_item" else "item:") + slug
	return ""


static func _name_matches(v: Variant, want: String) -> bool:
	if v is String:
		return _norm(v) == want
	if v is Dictionary:
		for k: Variant in v:
			if _norm(str(v[k])) == want:
				return true
	return false


static func _norm(s: String) -> String:
	return " ".join(s.strip_edges().to_lower().split(" ", false))


static func _sheet(doc: Dictionary) -> Dictionary:
	if not (doc.get("sheet") is Dictionary):
		doc["sheet"] = {}
	return doc["sheet"]


static func _dict_at(d: Dictionary, key: String) -> Dictionary:
	if not (d.get(key) is Dictionary):
		d[key] = {}
	return d[key]


static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}


static func _arr(v: Variant) -> Array:
	return v if v is Array else []


static func _unique(a: Array[String]) -> Array[String]:
	var out: Array[String] = []
	for s: String in a:
		if not (s in out):
			out.append(s)
	return out
