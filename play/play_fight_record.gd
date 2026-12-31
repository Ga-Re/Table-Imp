class_name PlayFightRecord
extends RefCounted
## What happened in the running fight, for the evaluation at its end (31 Dec 2026). PlayInitiative writes every change of
## hit points here; it counts for the figure whose turn it is. Undo takes a blow out again. The finished evaluation
## (summary(), plain data) goes into the session log with the entry "Combat ended".

## {no, by, by_name, by_pc, by_hidden, to, to_name, to_pc, to_hidden, n (points), heal, down, round}, oldest first. Entries are never changed.
var blows: Array = []
var rounds := 0
var _no := 0
var _seconds := 0.0                      # played before _since
var _since := -1.0                       # ticks (s) while the clock runs


func begin() -> void:
	blows = []
	rounds = 1
	_seconds = 0.0
	_since = _now()


func end(last_round: int) -> void:
	rounds = last_round
	_seconds = seconds()
	_since = -1.0


static func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


## How long the fight has lasted at the table.
func seconds() -> float:
	return _seconds + (_now() - _since if _since >= 0.0 else 0.0)


## by: the combatant whose turn it is ({} = nobody), to: {id, name, pc, hidden}. Returns the number of the blow, for drop().
func add(by: Dictionary, to: Dictionary, n: int, heal: bool, down: bool, round_no: int) -> int:
	_no += 1
	var self_made := by.is_empty() or (not heal and str(by.get("id", "")) == str(to["id"]))
	blows.append({"no": _no, "by": "" if self_made else str(by["id"]), "by_name": "" if self_made else str(by["name"]),
		"by_pc": not self_made and str(by["kind"]) == "pc", "by_hidden": not self_made and bool(by["hidden"]),
		"to": str(to["id"]), "to_name": str(to["name"]), "to_pc": bool(to["pc"]), "to_hidden": bool(to["hidden"]),
		"n": n, "heal": heal, "down": down, "round": round_no})
	return _no


func drop(no: int) -> void:
	for i in range(blows.size() - 1, -1, -1):
		if int(blows[i]["no"]) == no:
			blows.remove_at(i)
			return


func is_empty() -> bool:
	return blows.is_empty() and rounds == 0

# ================================================================ saving, undo

func to_dict() -> Dictionary:
	return {"blows": blows.duplicate(), "rounds": rounds, "no": _no, "seconds": roundi(seconds())}


func from_dict(d: Variant, running: bool) -> void:
	blows = []
	rounds = 0
	_no = 0
	_seconds = 0.0
	_since = _now() if running else -1.0
	if not d is Dictionary:
		return
	for b: Variant in d.get("blows", []) if d.get("blows") is Array else []:
		if b is Dictionary and (b as Dictionary).has_all(["no", "by", "by_name", "by_pc", "by_hidden", "to", "to_name", "to_pc", "to_hidden", "n", "heal", "down", "round"]):
			blows.append(b)
	rounds = Store.i(d.get("rounds", 0))
	_no = Store.i(d.get("no", 0))
	_seconds = Store.f(d.get("seconds", 0.0))


## For a step back: without the clock (time that went by is no change).
func snapshot() -> Dictionary:
	return {"blows": blows.duplicate(), "rounds": rounds}


func restore(d: Dictionary, running: bool) -> void:
	blows = (d["blows"] as Array).duplicate()
	rounds = int(d["rounds"])
	if running and _since < 0.0:
		_since = _now()
	elif not running and _since >= 0.0:
		_seconds = seconds()
		_since = -1.0

# ================================================================ the evaluation

## {rounds, seconds, rows: [{id, name, pc, hidden, dealt, taken, healed, downs}] (most damage first), best: {by, to, n, hidden} or {}}
func summary(round_no: int) -> Dictionary:
	var rows := {}
	var best := {}
	for b: Dictionary in blows:
		var n := int(b["n"])
		if not str(b["by"]).is_empty():
			var a := _row(rows, str(b["by"]), str(b["by_name"]), bool(b["by_pc"]), bool(b["by_hidden"]))
			a["healed" if b["heal"] else "dealt"] += n
			if not bool(b["heal"]):
				if bool(b["down"]):
					a["downs"] += 1
				if best.is_empty() or n > int(best["n"]):
					best = {"by": b["by_name"], "to": b["to_name"], "n": n, "hidden": bool(b["by_hidden"]) or bool(b["to_hidden"])}
		if not bool(b["heal"]):
			_row(rows, str(b["to"]), str(b["to_name"]), bool(b["to_pc"]), bool(b["to_hidden"]))["taken"] += n
	var list := rows.values()
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["dealt"] != b["dealt"]:
			return a["dealt"] > b["dealt"]
		return a["taken"] > b["taken"] if a["taken"] != b["taken"] else str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return {"rounds": round_no, "seconds": roundi(seconds()), "rows": list, "best": best}


static func _row(rows: Dictionary, id: String, name: String, pc: bool, hidden: bool) -> Dictionary:
	if not rows.has(id):
		rows[id] = {"id": id, "name": name, "pc": pc, "hidden": hidden, "dealt": 0, "taken": 0, "healed": 0, "downs": 0}
	return rows[id]


## "5 rounds · 23 min"
static func length_text(sum: Dictionary) -> String:
	var rounds := Store.i(sum.get("rounds", 0))
	var secs := Store.i(sum.get("seconds", 0))
	return "%s · %s" % [I18n.t("1 round") if rounds == 1 else I18n.t("%d rounds") % rounds,
		I18n.t("under a minute") if secs < 60 else JournalSummary.duration(roundi(secs / 60.0))]


## The line for the session log. Hidden figures are not named: the players may read it.
static func log_text(sum: Dictionary) -> String:
	var parts := PackedStringArray([I18n.t("Combat ended") + " (%s)" % length_text(sum)])
	var rows: Array = (sum["rows"] as Array).filter(func(r: Dictionary) -> bool: return int(r["dealt"]) > 0 and bool(r["pc"]))
	if not rows.is_empty():
		parts.append(I18n.t("Damage: %s") % ", ".join(PackedStringArray(rows.map(func(r: Dictionary) -> String: return "%s %d" % [r["name"], r["dealt"]]))))
	var best: Dictionary = sum["best"]
	if not best.is_empty() and not bool(best["hidden"]):
		parts.append(best_text(best))
	return " · ".join(parts)


static func best_text(best: Dictionary) -> String:
	return I18n.t("Highest hit: %s, %d against %s") % [best["by"], Store.i(best["n"]), best["to"]]
