class_name PlayInitiative
extends RefCounted
## Initiative tracker logic (no UI): combatants, ordering, turn / round counter, HP, conditions.
## JSON-safe through to_dict() / from_dict(); persisted per scene by Play.

signal changed

var combatants: Array[Dictionary] = []
var round_no := 0                   # 0 = combat not started
var turn := -1                   # index into combatants (-1 = nobody)
var rng := RandomNumberGenerator.new()


func _init() -> void:
	rng.randomize()


static func combatant(name: String = "", kind: String = "monster") -> Dictionary:
	return {
		"id": Store.new_id(), "name": name if not name.is_empty() else I18n.t("Combatant##name"),
		"kind": kind,                    # pc | npc | monster
		"init": 0.0, "init_bonus": 0, "rolled": false,
		"hp": 0, "hp_max": 0, "hp_temp": 0, "ac": 0,
		"conditions": [], "concentration": false, "dead": false,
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
	if turn > i:
		turn -= 1
	elif turn == i:
		if combatants.is_empty():
			turn = -1
		else:
			turn = turn % combatants.size()
			if _alive_count() > 0 and bool(combatants[turn]["dead"]):
				_step(1, false)
	if combatants.is_empty():
		round_no = 0
		turn = -1
	changed.emit()


func clear() -> void:
	combatants.clear()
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
	var ba := Store.i(a.get("init_bonus", 0))
	var bb := Store.i(b.get("init_bonus", 0))
	if ba != bb:
		return ba > bb
	var pa := 0 if str(a.get("kind", "")) == "pc" else 1
	var pb := 0 if str(b.get("kind", "")) == "pc" else 1
	if pa != pb:
		return pa < pb
	return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0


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
	changed.emit()


## End combat: round counter back to 0, order kept.
func stop() -> void:
	round_no = 0
	turn = -1
	changed.emit()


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
	changed.emit()
	return current()


func prev_turn() -> Dictionary:
	if combatants.is_empty() or not in_combat():
		return {}
	var first := _first_alive()
	if round_no <= 1 and turn == first:
		return current()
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
	changed.emit()
	return {"hp": c["hp"], "hp_temp": c["hp_temp"], "dealt": amount, "down": down, "concentration_dc": dc}


## Heal up to hp_max (if hp_max is 0 there is no cap). Revives.
func heal(id: String, amount: int) -> Dictionary:
	var c := find(id)
	if c.is_empty() or amount <= 0:
		return {}
	var hp := Store.i(c["hp"]) + amount
	var cap := Store.i(c["hp_max"])
	if cap > 0:
		hp = mini(hp, cap)
	c["hp"] = hp
	if hp > 0:
		c["dead"] = false
		(c["conditions"] as Array).erase("Unconscious")
	changed.emit()
	return {"hp": hp, "hp_temp": c["hp_temp"]}


func set_hp(id: String, hp: int, hp_max: int = -1) -> void:
	var c := find(id)
	if c.is_empty():
		return
	if hp_max >= 0:
		c["hp_max"] = hp_max
	c["hp"] = maxi(0, hp)
	changed.emit()


func set_temp_hp(id: String, value: int) -> void:
	var c := find(id)
	if not c.is_empty():
		c["hp_temp"] = maxi(0, value)
		changed.emit()


func _add_cond(c: Dictionary, cond: String) -> void:
	if not (c["conditions"] as Array).has(cond):
		(c["conditions"] as Array).append(cond)


func has_condition(id: String, cond: String) -> bool:
	var c := find(id)
	return not c.is_empty() and PlayPanel.condition_on(c["conditions"], cond)   # playgap: any exhaustion level


## Returns true if the condition is set afterwards. "Concentration" maps to the concentration flag.
func toggle_condition(id: String, cond: String) -> bool:
	var c := find(id)
	if c.is_empty():
		return false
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
	c["dead"] = dead
	if dead:
		c["hp"] = 0
		c["concentration"] = false
	elif Store.i(c["hp"]) <= 0:
		c["hp"] = 1
	if dead and current_id() == id and _alive_count() > 0:
		_step(1)
	changed.emit()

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
		out.append({"id": c["id"], "name": c["name"], "kind": c["kind"], "current": i == turn and in_combat(), "dead": bool(c["dead"]), "hp": hp})
	return out


func to_dict() -> Dictionary:
	var list: Array = []
	for c in combatants:
		list.append(c.duplicate(true))
	return {"round": round_no, "turn": turn, "combatants": list}


func from_dict(d: Dictionary) -> void:
	combatants.clear()
	var list: Variant = d.get("combatants", [])
	if list is Array:
		for c in list:
			if c is Dictionary:
				var cc: Dictionary = Model.fill((c as Dictionary).duplicate(true), combatant())
				for k in ["init_bonus", "hp", "hp_max", "hp_temp", "ac"]:
					cc[k] = Store.i(cc[k])
				cc["init"] = Store.f(cc["init"])
				take_concentration(cc)
				combatants.append(cc)
	round_no = maxi(0, Store.i(d.get("round", 0)))
	turn = clampi(Store.i(d.get("turn", -1), -1), -1, combatants.size() - 1)
	if combatants.is_empty():
		round_no = 0
		turn = -1
	changed.emit()
