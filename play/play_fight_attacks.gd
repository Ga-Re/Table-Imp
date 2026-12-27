class_name PlayFightAttacks
extends RefCounted
## The attacks of the enemy whose turn it is, read from its stat block (library creature or compendium monster) for the
## fight tab: name, attack bonus, damage formulas — and rolling them. Rolls go through the dice tray (history, session
## log, its choice "GM only" / "public") without opening it; a hidden figure always rolls for the GM only.

const MAX := 6


## {attacks: [{name, bonus, damage: [formula], payload}], bonus: [names of its bonus actions]}
static func of(c: Dictionary) -> Dictionary:
	var out := {"attacks": [], "bonus": []}
	var entry := PlayPanel.monster_entry(str(c.get("creature_id", "")), str(c.get("compendium_id", "")))
	var d: Variant = entry.get("data", {})
	var list: Variant = (d as Dictionary).get("actions", []) if d is Dictionary else []
	for a: Variant in list if list is Array else []:
		if not (a is Dictionary):
			continue
		var kind := str((a as Dictionary).get("kind", "action"))
		if not kind in ["action", "bonus"]:
			continue
		var name := DiceText.action_label(str(a.get("name", "")))
		var hit := _attack(str(a.get("desc", "")), name, str(c.get("name", "")))
		if not hit.is_empty():
			if (out["attacks"] as Array).size() < MAX:
				(out["attacks"] as Array).append(hit)
		elif kind == "bonus" and not name.is_empty():
			(out["bonus"] as Array).append(name)
	return out


static func _attack(desc: String, name: String, who: String) -> Dictionary:
	var payload := {}
	var loose: Array = []            # dice without an average ("2W8+4 Wuchtschaden") after the attack
	for r: Dictionary in DiceText.find_rolls(desc, name, who):
		var p: Dictionary = r["payload"]
		if str(p["k"]) == "attack" and payload.is_empty():
			payload = p
		elif not payload.is_empty():
			if str(p["k"]) != "damage":
				break                # another attack, a save: its dice are not this hit's
			loose.append(str(p["f"]))
	if payload.is_empty():
		return {}
	var dmg: Array = payload.get("d", []) if payload.get("d") is Array else []
	return {"name": name, "bonus": int(payload.get("b", 0)), "damage": dmg if not dmg.is_empty() else loose, "payload": payload}


## "1d6+2[piercing]" -> "1W6+2" in German, "1d6+2" in English (the caption of the button).
static func formula_text(f: String) -> String:
	var t := f.get_slice("[", 0).strip_edges()
	return t.replace("d", "W") if I18n.language == "de" else t


static func _mods(c: Dictionary) -> Dictionary:
	var m := DiceTray.current_mods()
	m["open"] = false
	if bool(c.get("hidden", false)):
		m["visibility"] = "gm"
	return m


## then: Callable(result) when the dice are thrown by an extension (the return value is only {ok, pending}, DiceTray.roll).
static func roll_attack(c: Dictionary, a: Dictionary, then: Callable = Callable()) -> Dictionary:
	return DiceTray.roll_payload(a["payload"], _mods(c).merged(_live(then)))


static func _live(then: Callable) -> Dictionary:
	return {"live": true, "then": then} if then.is_valid() else {}


## Damage of attack `a`; `last` = the attack roll before it ({} = none): a critical hit doubles the dice.
static func roll_damage(c: Dictionary, a: Dictionary, formula: String, last: Dictionary, then: Callable = Callable()) -> Dictionary:
	var m := _mods(c).merged(_live(then))
	if not last.is_empty():
		var hit := last.duplicate()
		if m.has("visibility"):
			hit["visibility"] = m["visibility"]
		return DiceTray.roll_damage(hit, formula, m)
	return DiceTray.roll_payload({"k": "damage", "f": formula, "l": str(a["name"]), "w": str(c.get("name", ""))}, m)
