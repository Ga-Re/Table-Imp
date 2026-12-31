class_name EncounterMath
extends RefCounted
## Encounter helpers: challenge rating → XP, party XP budgets (D&D 5e 2024 and 2014) and
## conversion of compendium / library creatures into Model.encounter_entry() rows.
## Pure functions, no UI.

const CR_XP := {
	"0": 10, "1/8": 25, "1/4": 50, "1/2": 100,
	"1": 200, "2": 450, "3": 700, "4": 1100, "5": 1800, "6": 2300, "7": 2900, "8": 3900, "9": 5000, "10": 5900,
	"11": 7200, "12": 8400, "13": 10000, "14": 11500, "15": 13000, "16": 15000, "17": 18000, "18": 20000,
	"19": 22000, "20": 25000, "21": 33000, "22": 41000, "23": 50000, "24": 62000, "25": 75000, "26": 90000,
	"27": 105000, "28": 120000, "29": 135000, "30": 155000,
}

## D&D 5e (2024) XP budget per character: level -> [low, moderate, high]
const BUDGET_2024 := [
	[50, 75, 100], [100, 150, 200], [150, 225, 400], [250, 375, 500], [500, 750, 1100],
	[600, 1000, 1400], [750, 1300, 1700], [1000, 1700, 2100], [1300, 2000, 2600], [1600, 2300, 3100],
	[1900, 2900, 4100], [2200, 3700, 4700], [2600, 4200, 5400], [2900, 4900, 6200], [3300, 5400, 7800],
	[3800, 6100, 9800], [4500, 7200, 11700], [5000, 8700, 14200], [5500, 10700, 17200], [6400, 13200, 22000],
]

## D&D 5e (2014) XP thresholds per character: level -> [easy, medium, hard, deadly]
const BUDGET_2014 := [
	[25, 50, 75, 100], [50, 100, 150, 200], [75, 150, 225, 400], [125, 250, 375, 500], [250, 500, 750, 1100],
	[300, 600, 900, 1400], [350, 750, 1100, 1700], [450, 900, 1400, 2100], [550, 1100, 1600, 2400], [600, 1200, 1900, 2800],
	[800, 1600, 2400, 3600], [1000, 2000, 3000, 4500], [1100, 2200, 3400, 5100], [1250, 2500, 3800, 5700], [1400, 2800, 4300, 6400],
	[1600, 3200, 4800, 7200], [2000, 3900, 5900, 8800], [2100, 4200, 6300, 9500], [2400, 4900, 7300, 10900], [2800, 5700, 8500, 12700],
]


## Canonical CR text: 0.25 / "0.25" / " 1/4 " -> "1/4", 3.0 -> "3". "" if empty.
static func normalize_cr(v: Variant) -> String:
	if v == null:
		return ""
	if v is String:
		var s := (v as String).strip_edges()
		if s.is_empty() or s.contains("/"):
			return s.replace(" ", "")
		if not s.is_valid_float():
			return s
		v = s.to_float()
	if v is int or v is float:
		var f := float(v)
		if is_equal_approx(f, 0.125):
			return "1/8"
		if is_equal_approx(f, 0.25):
			return "1/4"
		if is_equal_approx(f, 0.5):
			return "1/2"
		if is_equal_approx(f, roundf(f)):
			return str(int(roundf(f)))
		return str(f)
	return str(v)


## Numeric challenge rating, -1.0 if unknown.
static func cr_value(cr: Variant) -> float:
	var s := normalize_cr(cr)
	if s.is_empty():
		return -1.0
	if s.contains("/"):
		var parts := s.split("/")
		if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int() and parts[1].to_int() != 0:
			return float(parts[0].to_int()) / float(parts[1].to_int())
		return -1.0
	return s.to_float() if s.is_valid_float() else -1.0


## XP of one creature with this CR, -1 if the CR is unknown / not on the table.
static func cr_to_xp(cr: Variant) -> int:
	return int(CR_XP.get(normalize_cr(cr), -1))


## Number of creatures in an encounter list (sum of counts).
static func total_count(entries: Array) -> int:
	var n := 0
	for e in entries:
		if e is Dictionary:
			n += maxi(0, Store.i(e.get("count", 1), 1))
	return n


## {xp: int, count: int, unknown: int (creatures without a usable CR), hp: int (sum of hit points)}
static func totals(entries: Array) -> Dictionary:
	var xp := 0
	var count := 0
	var unknown := 0
	var hp := 0
	for e in entries:
		if not (e is Dictionary):
			continue
		var c := maxi(0, Store.i(e.get("count", 1), 1))
		count += c
		hp += c * maxi(0, Store.i(e.get("hp", 0)))
		var one := cr_to_xp(entry_cr(e))
		if one < 0:
			unknown += c
		else:
			xp += one * c
	return {"xp": xp, "count": count, "unknown": unknown, "hp": hp}


static func is_dnd5e(system: String) -> bool:
	return system.begins_with("dnd5e") or system == "5e" or system.begins_with("srd5") or system.begins_with("5e")


static func is_2014(system: String) -> bool:
	return is_dnd5e(system) and system.contains("2014")


## 2014 encounter multiplier by number of monsters.
static func multiplier_2014(count: int) -> float:
	if count <= 1:
		return 1.0
	if count == 2:
		return 1.5
	if count <= 6:
		return 2.0
	if count <= 10:
		return 2.5
	if count <= 14:
		return 3.0
	return 4.0


## Party XP budget. levels: Array of character levels. Returns {} when no budget table applies.
## Labels are ENGLISH source strings — translate with I18n.t() where they are displayed.
## 2024: {labels: ["Low", "Moderate", "High"], values: [..]}
## 2014: {labels: ["Easy", "Medium", "Hard", "Deadly"], values: [..]}
static func budget(levels: Array, system: String) -> Dictionary:
	if levels.is_empty() or not is_dnd5e(system):
		return {}
	var old := is_2014(system)
	var table: Array = BUDGET_2014 if old else BUDGET_2024
	var values: Array = [0, 0, 0, 0] if old else [0, 0, 0]
	for lv in levels:
		var row: Array = table[clampi(Store.i(lv, 1), 1, 20) - 1]
		for n in values.size():
			values[n] += int(row[n])
	return {"labels": ["Easy", "Medium", "Hard", "Deadly"] if old else ["Low", "Moderate", "High"], "values": values}


## CR of an encounter row: its own, else the CR of the library creature it is linked to ("" = unknown).
static func entry_cr(e: Dictionary) -> String:
	var own := normalize_cr(e.get("cr", ""))
	if not own.is_empty():
		return own
	var cid := str(e.get("creature_id", ""))
	if cid.is_empty():
		return ""
	var doc := Library.load_doc(cid)
	return normalize_cr(doc.get("cr", "")) if doc.has("cr") else ""


## Difficulty rating of an encounter for a party.
## Returns {xp, adjusted_xp, count, unknown, hp, budget: {labels, values} or {},
##          label: String (English source string, "" if not rateable), level: int (-1 not rateable, 0 trivial, 1.. tier index,
##          2024: tiers + 1 = over the "High" budget)}
static func rate(entries: Array, levels: Array, system: String) -> Dictionary:
	var out := totals(entries)
	var b := budget(levels, system)
	out["budget"] = b
	out["adjusted_xp"] = out["xp"]
	out["label"] = ""
	out["level"] = -1
	if b.is_empty() or int(out["count"]) == 0:
		return out
	if int(out["xp"]) == 0 and int(out["unknown"]) > 0:
		out["label"] = "Unknown##difficulty"     # nothing to rate: no row has a challenge rating
		out["level"] = 0
		return out
	var xp := float(out["xp"])
	if is_2014(system):
		xp *= multiplier_2014(int(out["count"]))
	out["adjusted_xp"] = int(round(xp))
	var values: Array = b["values"]
	var labels: Array = b["labels"]
	if is_2014(system):
		# thresholds are floors: reaching "Medium" makes it a medium encounter
		var level := 0
		for n in values.size():
			if xp >= float(values[n]):
				level = n + 1
		out["level"] = level
		out["label"] = "Trivial" if level == 0 else str(labels[level - 1])
	else:
		# 2024 budgets are caps: up to the "Low" budget is a low encounter, above "High" is over budget
		var level := values.size() + 1
		for n in range(values.size() - 1, -1, -1):
			if xp <= float(values[n]):
				level = n + 1
		out["level"] = level
		out["label"] = "Over budget" if level > values.size() else str(labels[level - 1])
	return out


## Levels of the active characters attached to a campaign (in a running session: of those who are here).
static func party_levels(campaign_id: String) -> Array:
	var out: Array = []
	for ch: Dictionary in CampaignOps.present_of(campaign_id):
		out.append(clampi(Store.i(ch.get("level", 1), 1), 1, 20))
	return out

# ---------------------------------------------------------------- entry factories

static func _num(v: Variant, default: int = 0) -> int:
	if v is Array:
		if (v as Array).is_empty():
			return default
		v = v[0]
	if v is Dictionary:
		v = (v as Dictionary).get("value", default)
	return Store.i(v, default)


## Encounter entry from a compendium monster (index row or full entry; data may be missing).
static func entry_from_compendium(entry: Dictionary) -> Dictionary:
	var e := Model.encounter_entry(str(entry.get("name", I18n.t("Creature"))))
	e["compendium_id"] = str(entry.get("id", ""))
	var data: Variant = entry.get("data", {})
	if data is Dictionary:
		_apply_stats(e, data)
	return e


## Encounter entry from a library creature item + its Model.creature() doc.
static func entry_from_creature(item: Dictionary, doc: Dictionary) -> Dictionary:
	var e := Model.encounter_entry(str(item.get("name", doc.get("name", I18n.t("Creature")))))
	e["creature_id"] = str(item.get("id", ""))
	e["compendium_id"] = str(doc.get("compendium_id", ""))
	_apply_stats(e, doc)
	return e


static func _apply_stats(e: Dictionary, data: Dictionary) -> void:
	if data.has("hp"):
		e["hp"] = maxi(1, _num(data["hp"], 10))
	if data.has("ac"):
		e["ac"] = _num(data["ac"], 10)
	if data.has("cr"):
		e["cr"] = normalize_cr(data["cr"])
	if data.has("init_bonus"):
		e["init_bonus"] = Store.i(data["init_bonus"])
	else:
		var ab: Variant = data.get("abilities", {})
		if ab is Dictionary and (ab as Dictionary).has("dex"):
			e["init_bonus"] = int(floor((Store.f(ab["dex"], 10.0) - 10.0) / 2.0))
