class_name PlayInitiative
extends RefCounted
## Initiative tracker logic (no UI): combatants, ordering, turn / round counter, HP, conditions.
## JSON-safe through to_dict() / from_dict(); persisted per scene by Play.

signal changed

const NO_RANK := 1000
## Hit points went down or up in the game (damage, healing, a figure marked dead; not typed corrections, not undo), for
## GameEvents: {id, token_id, name, kind, hidden, change, down, dead}.
signal struck(info: Dictionary)

var combatants: Array[Dictionary] = []
var round_no := 0                   # 0 = combat not started
var turn := -1                   # index into combatants (-1 = nobody)
var rng := RandomNumberGenerator.new()
## Changes of hit points, newest first (this session only, not saved): undo_hp() takes one back.
## {id (combatant) | token (a figure that is not in the list), name, dhp, dmax, dtemp, before, after (flags, _flags())}
var hp_log: Array[Dictionary] = []
const HP_LOG_MAX := 20
## Turns that counted conditions down, oldest first: prev_turn() gives the rounds back. {id, round, rounds}
var _ticks: Array[Dictionary] = []
const TICKS_MAX := 60
var record := PlayFightRecord.new()  # what happened in this fight, for the evaluation at its end


func _init() -> void:
	rng.randomize()


static func combatant(name: String = "", kind: String = "monster") -> Dictionary:
	return {
		"id": Store.new_id(), "name": name if not name.is_empty() else I18n.t("Combatant##name"),
		"kind": kind,                    # pc | npc | monster
		"init": 0.0, "init_bonus": 0, "rolled": false,
		"hp": 0, "hp_max": 0, "hp_temp": 0, "ac": 0,
		"conditions": [], "concentration": false, "dead": false,
		"cond_rounds": {},               # condition key -> rounds left (0 = ends now); no key = no end
		"hidden": false,                 # not listed on the player display
		"token_id": "", "character_id": "", "creature_id": "", "compendium_id": "",
	}

## Review fix C: "Concentration" is the combatant's `concentration` FLAG, never an entry of its conditions list. A list
## entry (a sheet's Concentration chip, an older saved state) becomes the flag, so Play can switch it off and damage
## asks for the concentration check. Returns true when the combatant changed.
static func take_concentration(c: Dictionary) -> bool:
	if not (c.get("conditions") is Array) or not (c["conditions"] as Array).has("Concentration"):
		return false
	while (c["conditions"] as Array).has("Concentration"):
		(c["conditions"] as Array).erase("Concentration")
	c["concentration"] = true
	return true

# ================================================================ roster

func is_empty() -> bool:
	return combatants.is_empty()


func in_combat() -> bool:
	return round_no > 0


func find(id: String) -> Dictionary:
	for c in combatants:
		if c["id"] == id:
			return c
	return {}


func index_of(id: String) -> int:
	for i in combatants.size():
		if combatants[i]["id"] == id:
			return i
	return -1


func find_by_token(token_id: String) -> Dictionary:
	if token_id.is_empty():
		return {}
	for c in combatants:
		if c["token_id"] == token_id:
			return c
	return {}


func find_by_character(character_id: String) -> Dictionary:
	if character_id.is_empty():
		return {}
	for c in combatants:
		if c["character_id"] == character_id:
			return c
	return {}


## Add a combatant dictionary (missing keys are filled). Keeps the current turn on the same combatant.
func add(c: Dictionary) -> Dictionary:
	Model.fill(c, combatant())
	take_concentration(c)
	var cur := current_id()
	combatants.append(c)
	if in_combat():
		_sort_keep(cur)
	changed.emit()
	return c


## Add a player character (once). init < -99 = roll d20 + bonus.
func add_character(ch: Dictionary, init: float = -100.0) -> Dictionary:
	var existing := find_by_character(str(ch.get("id", "")))
	if not existing.is_empty():
		return existing
	var c := combatant(str(ch.get("name", I18n.t("Character"))), "pc")
	c["character_id"] = str(ch.get("id", ""))
	c["init_bonus"] = Store.i(ch.get("init_bonus", 0))
	c["hp"] = Store.i(ch.get("hp", 0))
	c["hp_max"] = Store.i(ch.get("hp_max", 0))
	c["hp_temp"] = Store.i(ch.get("hp_temp", 0))
	c["ac"] = Store.i(ch.get("ac", 0))
	var conds: Array = []
	for k in ch.get("conditions", []):
		conds.append(str(k))
	c["conditions"] = conds
	_set_init(c, init)
	return add(c)


## Add `count` copies of a scene encounter entry (Model.encounter_entry()); names get numbers when
## count > 1 or the name is already taken. group_roll: all copies share one initiative roll.
func add_encounter_entry(entry: Dictionary, roll: bool = true, group_roll: bool = false) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var count := maxi(1, Store.i(entry.get("count", 1), 1))
	var base := str(entry.get("name", I18n.t("Enemy")))
	var bonus := Store.i(entry.get("init_bonus", 0))
	var shared_roll := roll_d20(bonus)   # playint (wave 7): DiceEngine
	var shared := float(shared_roll["total"])
	var cur := current_id()
	for i in count:
		var c := combatant(unique_name(base, count > 1), "monster")
		c["init_bonus"] = bonus
		c["hp"] = Store.i(entry.get("hp", 0))
		c["hp_max"] = Store.i(entry.get("hp", 0))
		c["ac"] = Store.i(entry.get("ac", 0))
		c["creature_id"] = str(entry.get("creature_id", ""))
		c["compendium_id"] = str(entry.get("compendium_id", ""))
		c["entry_id"] = str(entry.get("id", ""))
		if roll:
			var r := shared_roll if group_roll else roll_d20(bonus)
			c["init"] = float(r["total"])
			c["init_roll"] = str(r["text"])
			c["rolled"] = true
		combatants.append(c)
		out.append(c)
	if in_combat():
		_sort_keep(cur)
	changed.emit()
	return out


## "Goblin" -> "Goblin 1", "Goblin 2" … (numbered = force a number even for the first one).
func unique_name(base: String, numbered: bool = false) -> String:
	var names := {}
	for c in combatants:
		names[str(c["name"])] = true
	if not numbered and not names.has(base):
		return base
	var n := 1
	while names.has("%s %d" % [base, n]):
		n += 1
	return "%s %d" % [base, n]


func remove(id: String) -> void:
	var i := index_of(id)
	if i < 0:
		return
	combatants.remove_at(i)
	hp_log = hp_log.filter(func(e: Dictionary) -> bool: return str(e.get("id", "")) != id)
	if turn > i:
		turn -= 1
	elif turn == i:
		if combatants.is_empty():
			turn = -1
		else:
			turn = turn % combatants.size()
			if _alive_count() > 0 and bool(combatants[turn]["dead"]):
				_step(1, false)
			_begin_turn()
	if combatants.is_empty():
		round_no = 0
		turn = -1
	changed.emit()


func clear() -> void:
	if in_combat():
		record.end(round_no)
	combatants.clear()
	_forget()
	round_no = 0
	turn = -1
	changed.emit()

# ================================================================ initiative values / order

func _set_init(c: Dictionary, init: float) -> void:
	if init < -99.0:
		var r := roll_d20(Store.i(c.get("init_bonus", 0)))
		c["init"] = float(r["total"])
		c["init_roll"] = str(r["text"])
	else:
		c["init"] = init
		c.erase("init_roll")
	c["rolled"] = true


## playint (wave 7): an initiative roll d20 + bonus through the dice engine (DiceEngine, seeded by `rng`):
## {total, text ("1d20 [12] + 2 = 14", a natural 20 / 1 noted), natural (the d20)}.
func roll_d20(bonus: int) -> Dictionary:
	var res := DiceEngine.roll("1d20%+d" % bonus if bonus != 0 else "1d20", {"rng": rng})
	if not bool(res.get("ok", false)):
		var v := rng.randi_range(1, 20)
		return {"total": v + bonus, "text": "1d20%+d = %d" % [bonus, v + bonus], "natural": v}
	var nat := 0
	for t: Dictionary in res.get("terms", []):
		for d: Dictionary in t.get("dice", []):
			if bool(d.get("kept", true)):
				nat = int(d.get("value", 0))
				break
		if nat > 0:
			break
	var text := str(res.get("breakdown", ""))
	if text.is_empty():
		text = "%s = %d" % [str(res.get("notation", "1d20")), int(res.get("total", 0))]
	# playgap (wave 8, dicegap-fix request): the dice module's own wording (same words as the tray / session log)
	var ct := DiceEngine.crit_text(res, true)
	if not ct.is_empty():
		text += " · " + ct
	return {"total": int(res.get("total", 0)), "text": text, "natural": nat}


func set_init(id: String, value: float) -> void:
	var c := find(id)
	if c.is_empty():
		return
	var cur := current_id()
	c["init"] = value
	c["rolled"] = true
	c.erase("init_roll")
	c.erase("rank")
	if in_combat():
		_sort_keep(cur)
	changed.emit()


## Roll d20 + bonus. only_missing: skip combatants that already have a value. kinds: [] = all.
func roll_all(only_missing: bool = false, kinds: Array = []) -> void:
	var cur := current_id()
	for c in combatants:
		if only_missing and bool(c["rolled"]):
			continue
		if not kinds.is_empty() and not kinds.has(c["kind"]):
			continue
		_set_init(c, -100.0)
	if in_combat():
		_sort_keep(cur)
	else:
		sort()
	changed.emit()


## a before b? Higher initiative first; ties: higher bonus, PCs before others, then name.
static func order_less(a: Dictionary, b: Dictionary) -> bool:
	var ia := Store.f(a.get("init", 0.0))
	var ib := Store.f(b.get("init", 0.0))
	if not is_equal_approx(ia, ib):
		return ia > ib
	var ra := Store.i(a.get("rank", NO_RANK), NO_RANK)          # the GM put them in this order (place_at)
	var rb := Store.i(b.get("rank", NO_RANK), NO_RANK)
	if ra != rb:
		return ra < rb
	var ba := Store.i(a.get("init_bonus", 0))
	var bb := Store.i(b.get("init_bonus", 0))
	if ba != bb:
		return ba > bb
	var pa := 0 if str(a.get("kind", "")) == "pc" else 1
	var pb := 0 if str(b.get("kind", "")) == "pc" else 1
	if pa != pb:
		return pa < pb
	return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0


## The GM drags a line of the order to place `index` (counted without itself). It keeps its value where that fits
## between its new neighbours, else it takes the one of the nearer neighbour; equal values stay in the order shown.
func place_at(id: String, index: int) -> void:
	var c := find(id)
	if c.is_empty():
		return
	var cur := current_id()
	var rest := combatants.filter(func(o: Dictionary) -> bool: return str(o["id"]) != id)
	index = clampi(index, 0, rest.size())
	var v := Store.f(c.get("init", 0.0)) if bool(c.get("rolled", true)) else -INF
	if index > 0:
		v = minf(v, Store.f(rest[index - 1].get("init", 0.0)))
	if index < rest.size():
		v = maxf(v, Store.f(rest[index].get("init", 0.0)))
	if v == -INF:
		v = 0.0
	if not is_equal_approx(v, Store.f(c.get("init", 0.0))):
		c.erase("init_roll")
	c["init"] = v
	c["rolled"] = true
	rest.insert(index, c)
	for i in rest.size():
		if is_equal_approx(Store.f(rest[i].get("init", 0.0)), v):
			rest[i]["rank"] = i
	combatants.assign(rest)
	_sort_keep(cur)
	changed.emit()


## Sort by initiative (stable). The combatant whose turn it is stays the current one.
func sort() -> void:
	_sort_keep(current_id())
	changed.emit()


func _sort_keep(cur: String) -> void:
	# insertion sort: stable, lists are tiny
	for i in range(1, combatants.size()):
		var c := combatants[i]
		var j := i - 1
		while j >= 0 and order_less(c, combatants[j]):
			combatants[j + 1] = combatants[j]
			j -= 1
		combatants[j + 1] = c
	if not cur.is_empty():
		turn = index_of(cur)

# ================================================================ turns

func current() -> Dictionary:
	return combatants[turn] if turn >= 0 and turn < combatants.size() else {}


func current_id() -> String:
	return str(current().get("id", ""))


func _alive_count() -> int:
	var n := 0
	for c in combatants:
		if not bool(c["dead"]):
			n += 1
	return n


## Sort, round 1, first living combatant.
func start() -> void:
	if combatants.is_empty():
		return
	turn = -1
	_sort_keep("")
	round_no = 1
	turn = 0
	if _alive_count() > 0 and bool(combatants[0]["dead"]):
		_step(1, false)
	_forget()
	record.begin()
	_begin_turn()
	changed.emit()


## End combat: round counter back to 0, order kept.
func stop() -> void:
	if in_combat():
		record.end(round_no)
	round_no = 0
	turn = -1
	_forget()
	changed.emit()


func _forget() -> void:
	hp_log.clear()
	_ticks.clear()


## The turn of the current combatant begins: its conditions with a duration count one round down (0 = "ends now"; the
## GM takes it off or gives it another round — nothing disappears by itself).
func _begin_turn() -> void:
	var c := current()
	if c.is_empty() or not in_combat():
		return
	var rounds: Dictionary = c["cond_rounds"]
	_ticks.append({"id": str(c["id"]), "round": round_no, "rounds": rounds.duplicate()})
	if _ticks.size() > TICKS_MAX:
		_ticks.pop_front()
	for k: String in rounds.keys():
		if not has_cond(c, k):
			rounds.erase(k)
		else:
			rounds[k] = maxi(0, Store.i(rounds[k]) - 1)


## The turn that is left again (prev_turn): what it counted down comes back.
func _unbegin_turn() -> void:
	if _ticks.is_empty():
		return
	var e: Dictionary = _ticks.back()
	if str(e["id"]) != current_id() or int(e["round"]) != round_no:
		return
	_ticks.pop_back()
	var c := current()
	for k: String in e["rounds"]:
		if has_cond(c, k):
			(c["cond_rounds"] as Dictionary)[k] = e["rounds"][k]


func _step(dir: int, count_rounds: bool = true) -> void:
	var n := combatants.size()
	if n == 0:
		return
	var skip_dead := _alive_count() > 0
	for i in n:
		turn += dir
		if turn >= n:
			turn = 0
			if count_rounds:
				round_no += 1
		elif turn < 0:
			if count_rounds and round_no <= 1:
				turn = 0          # cannot go before the first turn of round 1
				return
			turn = n - 1
			if count_rounds:
				round_no -= 1
		if not skip_dead or not bool(combatants[turn]["dead"]):
			return


## Advance to the next living combatant (starts combat if it is not running). Returns the new current.
func next_turn() -> Dictionary:
	if combatants.is_empty():
		return {}
	if not in_combat():
		start()
		return current()
	_step(1)
	_begin_turn()
	changed.emit()
	return current()


func prev_turn() -> Dictionary:
	if combatants.is_empty() or not in_combat():
		return {}
	var first := _first_alive()
	if round_no <= 1 and turn == first:
		return current()
	_unbegin_turn()
	_step(-1)
	changed.emit()
	return current()


func _first_alive() -> int:
	for i in combatants.size():
		if not bool(combatants[i]["dead"]):
			return i
	return 0

# ================================================================ hp / conditions

## Damage: temp HP first. Returns {hp, hp_temp, dealt, down (hp reached 0), concentration_dc (0 = none)}.
func damage(id: String, amount: int) -> Dictionary:
	var c := find(id)
	if c.is_empty() or amount <= 0:
		return {}
	var was := _hp_state(c)
	var left := amount
	var temp := Store.i(c["hp_temp"])
	var absorbed := mini(temp, left)
	c["hp_temp"] = temp - absorbed
	left -= absorbed
	var before := Store.i(c["hp"])
	c["hp"] = maxi(0, before - left)
	var down := before > 0 and Store.i(c["hp"]) == 0
	var dc := 0
	if bool(c["concentration"]):
		dc = maxi(10, amount / 2)
		if down:
			c["concentration"] = false
			dc = 0
	if down:
		if str(c["kind"]) == "pc":
			_add_cond(c, "Unconscious")
		else:
			c["dead"] = true
	if _log_hp(c, was):
		note_blow(c, amount, false, down)
	changed.emit()
	_tell_struck(c, -amount, down)
	return {"hp": c["hp"], "hp_temp": c["hp_temp"], "dealt": amount, "down": down, "concentration_dc": dc}


## Heal up to hp_max (if hp_max is 0 there is no cap). Revives.
func heal(id: String, amount: int) -> Dictionary:
	var c := find(id)
	if c.is_empty() or amount <= 0:
		return {}
	var was := _hp_state(c)
	var hp := Store.i(c["hp"]) + amount
	var cap := Store.i(c["hp_max"])
	if cap > 0:
		hp = mini(hp, cap)
	c["hp"] = hp
	if hp > 0:
		c["dead"] = false
		(c["conditions"] as Array).erase("Unconscious")
	if _log_hp(c, was) and hp > Store.i(was["hp"]):
		note_blow(c, hp - Store.i(was["hp"]), true, false)
	changed.emit()
	_tell_struck(c, hp - int(was["hp"]), false)
	return {"hp": hp, "hp_temp": c["hp_temp"]}


func _tell_struck(c: Dictionary, change: int, down: bool) -> void:
	if change != 0 or down:
		struck.emit({"id": str(c["id"]), "token_id": str(c["token_id"]), "name": str(c["name"]), "kind": str(c["kind"]), "hidden": bool(c["hidden"]),
			"change": change, "down": down, "dead": bool(c["dead"])})


func set_hp(id: String, hp: int, hp_max: int = -1) -> void:
	var c := find(id)
	if c.is_empty():
		return
	var was := _hp_state(c)
	if hp_max >= 0:
		c["hp_max"] = hp_max
	c["hp"] = maxi(0, hp)
	_log_hp(c, was)
	changed.emit()


func set_temp_hp(id: String, value: int) -> void:
	var c := find(id)
	if not c.is_empty():
		var was := _hp_state(c)
		c["hp_temp"] = maxi(0, value)
		_log_hp(c, was)
		changed.emit()


func _hp_state(c: Dictionary) -> Dictionary:
	return {"hp": Store.i(c["hp"]), "hp_max": Store.i(c["hp_max"]), "hp_temp": Store.i(c["hp_temp"]), "flags": _flags(c)}


## What a change of hit points can switch besides the numbers.
static func _flags(c: Dictionary) -> Dictionary:
	return {"dead": bool(c["dead"]), "concentration": bool(c["concentration"]), "Unconscious": (c["conditions"] as Array).has("Unconscious")}


## false: nothing changed.
func _log_hp(c: Dictionary, was: Dictionary) -> bool:
	var now := _hp_state(c)
	if now == was:
		return false
	_push_log({"id": str(c["id"]), "name": str(c["name"]), "dhp": now["hp"] - was["hp"], "dmax": now["hp_max"] - was["hp_max"],
		"dtemp": now["hp_temp"] - was["hp_temp"], "before": was["flags"], "after": now["flags"]})
	return true


## Play.token_add_hp: a figure that is not in the list.
func log_token_hp(token_id: String, name: String, dhp: int) -> void:
	if dhp != 0:
		_push_log({"token": token_id, "name": name, "dhp": dhp, "dmax": 0, "dtemp": 0, "before": {}, "after": {}})


## Damage or healing for the evaluation. to: a combatant, or {id, name, kind, hidden} of a figure that is not in the list.
## Belongs to the newest entry of hp_log, which takes it back.
func note_blow(to: Dictionary, n: int, heal: bool, down: bool) -> void:
	if not in_combat() or n <= 0:
		return
	var no := record.add(current(), {"id": str(to["id"]), "name": str(to["name"]), "pc": str(to["kind"]) == "pc", "hidden": bool(to["hidden"])}, n, heal, down, round_no)
	if not hp_log.is_empty():
		hp_log[0]["blow"] = no


func _push_log(e: Dictionary) -> void:
	hp_log.push_front(e)
	if hp_log.size() > HP_LOG_MAX:
		hp_log.resize(HP_LOG_MAX)


## Take back entry `i` of hp_log (0 = the last change): only what this change did, later ones stay. A change that put
## the combatant down (dead, unconscious, concentration lost) gives that back too. Figures that are not in the list:
## Play.undo_hp. False when there is nothing to take back.
func undo_hp(i: int = 0) -> bool:
	if i < 0 or i >= hp_log.size():
		return false
	var e := hp_log[i]
	var c := find(str(e.get("id", "")))
	hp_log.remove_at(i)
	record.drop(int(e.get("blow", 0)))
	if c.is_empty():
		return false
	c["hp_max"] = maxi(0, Store.i(c["hp_max"]) - int(e["dmax"]))
	c["hp"] = maxi(0, Store.i(c["hp"]) - int(e["dhp"]))
	if Store.i(c["hp_max"]) > 0:
		c["hp"] = mini(c["hp"], c["hp_max"])
	c["hp_temp"] = maxi(0, Store.i(c["hp_temp"]) - int(e["dtemp"]))
	var now := _flags(c)
	for k: String in e["before"]:
		if e["before"][k] == e["after"][k] or now[k] != e["after"][k]:
			continue
		if k == "Unconscious":
			if bool(e["before"][k]):
				_add_cond(c, k)
			else:
				(c["conditions"] as Array).erase(k)
		else:
			c[k] = e["before"][k]
	changed.emit()
	return true


func _add_cond(c: Dictionary, cond: String) -> void:
	if not (c["conditions"] as Array).has(cond):
		(c["conditions"] as Array).append(cond)


func has_condition(id: String, cond: String) -> bool:
	var c := find(id)
	return not c.is_empty() and PlayPanel.condition_on(c["conditions"], cond)   # playgap: any exhaustion level


## Is the condition on (any exhaustion level; "Concentration" = the flag)?
static func has_cond(c: Dictionary, cond: String) -> bool:
	return bool(c["concentration"]) if cond == "Concentration" else PlayPanel.condition_on(c["conditions"], cond)


static func _rounds_key(cond: String) -> String:
	return "Exhaustion" if cond.begins_with("Exhaustion") else cond


## Rounds a condition of `c` still lasts: -1 = no end, 0 = it ends now.
static func rounds_left(c: Dictionary, cond: String) -> int:
	var r: Variant = c.get("cond_rounds")
	return maxi(0, Store.i(r[_rounds_key(cond)])) if r is Dictionary and (r as Dictionary).has(_rounds_key(cond)) else -1


## How many rounds a condition that is on still lasts (counted at the start of the combatant's own turns); < 1 = no end.
func set_rounds(id: String, cond: String, rounds: int) -> void:
	var c := find(id)
	if c.is_empty() or not has_cond(c, cond):
		return
	if rounds > 0:
		(c["cond_rounds"] as Dictionary)[_rounds_key(cond)] = rounds
	else:
		(c["cond_rounds"] as Dictionary).erase(_rounds_key(cond))
	changed.emit()


## Returns true if the condition is set afterwards. "Concentration" maps to the concentration flag.
func toggle_condition(id: String, cond: String) -> bool:
	var c := find(id)
	if c.is_empty():
		return false
	(c["cond_rounds"] as Dictionary).erase(_rounds_key(cond))
	if cond == "Concentration":
		c["concentration"] = not bool(c["concentration"])
		changed.emit()
		return bool(c["concentration"])
	var on := PlayPanel.toggle_condition_in(c["conditions"], cond)   # playgap: "Exhaustion" = every level
	changed.emit()
	return on


func set_concentration(id: String, on: bool) -> void:
	var c := find(id)
	if not c.is_empty():
		c["concentration"] = on
		changed.emit()


## Mark dead (skipped in the turn order) / alive again.
func set_dead(id: String, dead: bool) -> void:
	var c := find(id)
	if c.is_empty():
		return
	var was := _hp_state(c)
	c["dead"] = dead
	if dead:
		c["hp"] = 0
		c["concentration"] = false
	elif Store.i(c["hp"]) <= 0:
		c["hp"] = 1
	_log_hp(c, was)
	if dead and current_id() == id and _alive_count() > 0:
		_step(1)
		_begin_turn()
	changed.emit()
	if dead and not bool((was["flags"] as Dictionary)["dead"]):
		_tell_struck(c, 0, true)

# ================================================================ player display / persistence

## What the players may see: [{name, kind, current, dead, hp (text, "" for non-PCs), conditions}].
## Hidden combatants are skipped; monsters never expose HP numbers.
func public_order() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in combatants.size():
		var c := combatants[i]
		if bool(c["hidden"]):
			continue
		var hp := ""
		if str(c["kind"]) == "pc" and Store.i(c["hp_max"]) > 0:
			hp = "%d/%d" % [Store.i(c["hp"]), Store.i(c["hp_max"])]
		out.append({"id": c["id"], "name": WorldPrefs.fighter_name(c), "kind": c["kind"], "current": i == turn and in_combat(), "dead": bool(c["dead"]), "hp": hp})
	return out


func to_dict() -> Dictionary:
	var list: Array = []
	for c in combatants:
		list.append(c.duplicate(true))
	return {"round": round_no, "turn": turn, "combatants": list, "record": record.to_dict()}


## Everything a step back needs (PlayHistory): the list, whose turn it is, what was counted down, the last changes of hit points.
func snapshot() -> Dictionary:
	var d := to_dict()
	d["record"] = record.snapshot()
	d["ticks"] = _ticks.duplicate(true)
	d["hp_log"] = hp_log.duplicate(true)
	return d


## Back to a snapshot(). Combatants that are still there keep their dictionaries: open windows hold on to them.
func restore(d: Dictionary) -> void:
	var list: Array[Dictionary] = []
	for want: Dictionary in d["combatants"]:
		var c := find(str(want["id"]))
		c.clear()
		c.merge(want.duplicate(true))
		list.append(c)
	combatants = list
	round_no = int(d["round"])
	turn = int(d["turn"])
	record.restore(d["record"], round_no > 0)
	_ticks.assign((d["ticks"] as Array).duplicate(true))
	hp_log.assign((d["hp_log"] as Array).duplicate(true))
	changed.emit()


func from_dict(d: Dictionary) -> void:
	combatants.clear()
	_forget()
	var list: Variant = d.get("combatants", [])
	if list is Array:
		for c in list:
			if c is Dictionary:
				var cc: Dictionary = Model.fill((c as Dictionary).duplicate(true), combatant())
				for k in ["init_bonus", "hp", "hp_max", "hp_temp", "ac"]:
					cc[k] = Store.i(cc[k])
				cc["init"] = Store.f(cc["init"])
				take_concentration(cc)
				if not (cc["cond_rounds"] is Dictionary):
					cc["cond_rounds"] = {}
				for k: Variant in (cc["cond_rounds"] as Dictionary).keys():
					cc["cond_rounds"][k] = maxi(0, Store.i(cc["cond_rounds"][k]))
				combatants.append(cc)
	round_no = maxi(0, Store.i(d.get("round", 0)))
	turn = clampi(Store.i(d.get("turn", -1), -1), -1, combatants.size() - 1)
	if combatants.is_empty():
		round_no = 0
		turn = -1
	record.from_dict(d.get("record"), round_no > 0)
	changed.emit()
