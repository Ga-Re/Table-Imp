class_name EncounterGen
extends RefCounted
## Random encounter generator (D&D 2024 encounter building, SRD 5.2 "Gameplay Toolbox → Combat
## Encounters") and random encounter TABLE rolling. Pure static, headless-safe, deterministic for a
## given seed and candidate pool.
##
## Encounter building (SRD 5.2): 1. choose a difficulty (Low / Moderate / High); 2. XP budget = the
## table value for each character's level, summed over the party; 3. spend the budget on creatures
## (each costs its XP), stay at or under it. Guidance applied: at most ~2 creatures per character,
## few different stat blocks (default max. 3).
##
## Result dictionary (generate / reroll_one / set_count):
##   {groups: [{ref, name, cr, xp (one creature), count, locked, src, type}], xp: int (total),
##    budget: int (chosen difficulty), budgets: {low, moderate, high}, difficulty, rating (key: "low" |
##    "moderate" | "high" | "over" | "" none), seed, pool: int (candidates), warnings: [English strings]}

## XP Budget per Character, SRD 5.2 (CC-BY-4.0), Gameplay Toolbox, "Combat Encounters":
## level -> [Low, Moderate, High]
const BUDGET := [
	[50, 75, 100], [100, 150, 200], [150, 225, 400], [250, 375, 500], [500, 750, 1100],
	[600, 1000, 1400], [750, 1300, 1700], [1000, 1700, 2100], [1300, 2000, 2600], [1600, 2300, 3100],
	[1900, 2900, 4100], [2200, 3700, 4700], [2600, 4200, 5400], [2900, 4900, 6200], [3300, 5400, 7800],
	[3800, 6100, 9800], [4500, 7200, 11700], [5000, 8700, 14200], [5500, 10700, 17200], [6400, 13200, 22000],
]
const DIFFICULTIES := ["low", "moderate", "high"]
## key -> English label (translate at display)
const DIFFICULTY_LABELS := {"low": "Low##difficulty", "moderate": "Moderate##difficulty", "high": "High##difficulty", "over": "Over budget", "unknown": "Unknown##difficulty", "": "—"}

# ================================================================ budget

## Party levels from opts: opts.levels (Array of ints) or party_level × party_size.
static func party(opts: Dictionary) -> Array:
	var out: Array = []
	var lv: Variant = opts.get("levels", [])
	if lv is Array and not (lv as Array).is_empty():
		for l: Variant in lv:
			out.append(clampi(Store.i(l, 1), 1, 20))
		return out
	var n := clampi(Store.i(opts.get("party_size", 4), 4), 1, 12)
	var level := clampi(Store.i(opts.get("party_level", 1), 1), 1, 20)
	for i in n:
		out.append(level)
	return out


## {low, moderate, high} XP budgets for a party (Array of levels).
static func budgets(levels: Array) -> Dictionary:
	var v := [0, 0, 0]
	for l: Variant in levels:
		var row: Array = BUDGET[clampi(Store.i(l, 1), 1, 20) - 1]
		for i in 3:
			v[i] += int(row[i])
	return {"low": v[0], "moderate": v[1], "high": v[2]}


static func budget(levels: Array, difficulty: String) -> int:
	return int(budgets(levels).get(difficulty, 0))


## Rating key of an XP total: up to the Low budget "low", …, above High "over"; "" for 0 XP / no party.
static func rate(xp: int, levels: Array) -> String:
	if xp <= 0 or levels.is_empty():
		return ""
	var b := budgets(levels)
	if xp <= int(b["low"]):
		return "low"
	if xp <= int(b["moderate"]):
		return "moderate"
	if xp <= int(b["high"]):
		return "high"
	return "over"


static func difficulty_label(key: String) -> String:
	return I18n.t(str(DIFFICULTY_LABELS.get(key, key)))


static func rating_color(key: String) -> Color:
	match key:
		"low": return AppTheme.SUCCESS
		"moderate": return AppTheme.INFO
		"high": return AppTheme.WARNING
		"over": return AppTheme.DANGER
	return AppTheme.MUTED

# ================================================================ candidates

## Candidate pool for opts: opts.pool (Array of EnemyDB records) or all records filtered by
## source / envs / types / sizes / cr_min / cr_max / group_id (EnemyDB.filter keys). Sorted by ref
## so that the same seed gives the same encounter.
static func candidates(opts: Dictionary) -> Array[Dictionary]:
	var recs: Array = opts["pool"] if opts.get("pool") is Array else EnemyDB.records()
	var f := {}
	for k: String in ["source", "envs", "types", "sizes", "cr_min", "cr_max", "group_id", "exclude"]:
		if opts.has(k):
			f[k] = opts[k]
	var out := EnemyDB.filter(recs, f)
	# SRD 5.2: use CR 0 creatures sparingly -> only when the CR filter explicitly starts at 0
	var allow_zero := opts.has("cr_min") and float(opts["cr_min"]) <= 0.0
	out = out.filter(func(r: Dictionary) -> bool: return int(r["xp"]) > 0 and (allow_zero or float(r["cr_num"]) > 0.0))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["ref"]) < str(b["ref"]))
	return out

# ================================================================ generation

static func _group(r: Dictionary, count: int) -> Dictionary:
	return {"ref": r["ref"], "name": r["name"], "cr": r["cr"], "xp": int(r["xp"]), "count": count,
		"locked": false, "src": r["src"], "type": r.get("type", "")}


static func total_xp(groups: Array) -> int:
	var xp := 0
	for g: Variant in groups:
		if g is Dictionary:
			xp += int(g.get("xp", 0)) * maxi(0, int(g.get("count", 0)))
	return xp


static func total_count(groups: Array) -> int:
	var n := 0
	for g: Variant in groups:
		if g is Dictionary:
			n += maxi(0, int(g.get("count", 0)))
	return n


## opts: levels | party_level + party_size, difficulty ("low" | "moderate" | "high", default moderate),
##   seed (int, default random), max_creatures (default 2 per character, 1..30), max_kinds (stat blocks,
##   default 3), same_type (bool: all creatures share the first pick's creature type), locked (Array of
##   groups to keep), pool / filter keys (see candidates()).
static func generate(opts: Dictionary) -> Dictionary:
	var levels := party(opts)
	var diff := str(opts.get("difficulty", "moderate"))
	if not DIFFICULTIES.has(diff):
		diff = "moderate"
	var seed_v: int = int(opts["seed"]) if opts.has("seed") else int(randi())
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var b := budget(levels, diff)
	var max_creatures := clampi(Store.i(opts.get("max_creatures", levels.size() * 2), levels.size() * 2), 1, 30)
	var max_kinds := clampi(Store.i(opts.get("max_kinds", 3), 3), 1, 6)
	var locked: Array = []
	for g: Variant in opts.get("locked", []):
		if g is Dictionary:
			var lg: Dictionary = (g as Dictionary).duplicate(true)
			lg["locked"] = true
			locked.append(lg)
	var pool := candidates(opts)
	var used := {}
	for g: Dictionary in locked:
		used[g["ref"]] = true
	var groups: Array = locked.duplicate(true)
	var spent := total_xp(groups)
	var left := max_creatures - total_count(groups)
	var warnings: Array = []
	var kinds_left := max_kinds - groups.size()
	if pool.is_empty():
		warnings.append("No enemies match the filters.")
	elif b - spent <= 0:
		if locked.is_empty():
			warnings.append("The XP budget is zero.")
	else:
		# number of new stat blocks: 1 (35 %), 2 (40 %), 3+ (25 %)
		var k := 1
		var roll := rng.randf()
		if roll >= 0.35:
			k = 2 if roll < 0.75 else 3
		k = clampi(k, 1, maxi(0, kinds_left))
		if kinds_left <= 0:
			k = 0
		var target := float(b - spent) * rng.randf_range(0.8, 1.0)
		var fill_type := ""
		if bool(opts.get("same_type", false)) and not groups.is_empty():
			fill_type = str(groups[0].get("type", ""))
		for slot in k:
			if left <= 0:
				break
			var remaining := float(b - spent)
			var slot_budget := (target - float(total_xp(groups) - total_xp(locked))) if slot == k - 1 else target * (rng.randf_range(0.45, 0.7) if slot == 0 else rng.randf_range(0.3, 0.6))
			slot_budget = minf(slot_budget, remaining)
			if slot_budget <= 0.0:
				break
			# wanted number of creatures for this slot
			var want := 1
			var r2 := rng.randf()
			if slot > 0 or r2 > 0.4:
				want = rng.randi_range(1, maxi(1, mini(left, 5)))
			# keep at least one creature for each later slot
			var cap := maxi(1, mini(left - (k - slot - 1), maxi(want * 2, 2)))
			var per := slot_budget / float(want)
			# score = XP this enemy can actually use of the slot budget within the creature cap
			var fit: Array = []
			var best: Array = []
			var best_use := 0.0
			for r: Dictionary in pool:
				if used.has(r["ref"]):
					continue
				if not fill_type.is_empty() and r["type"] != fill_type:
					continue
				var xp := float(r["xp"])
				if xp > slot_budget or xp > remaining:
					continue
				var use := xp * float(mini(int(floor(slot_budget / xp)), cap))
				if use >= slot_budget * 0.6 and xp >= per * 0.5:
					fit.append(r)
				if use > best_use + 0.01:
					best_use = use
					best = [r]
				elif absf(use - best_use) <= 0.01:
					best.append(r)
			var pick: Dictionary = {}
			if not fit.is_empty():
				pick = fit[rng.randi_range(0, fit.size() - 1)]
			elif not best.is_empty():
				pick = best[rng.randi_range(0, best.size() - 1)]
			if pick.is_empty():
				continue
			var count := clampi(int(floor(slot_budget / float(pick["xp"]))), 1, cap)
			while count > 1 and spent + count * int(pick["xp"]) > b:
				count -= 1
			if spent + count * int(pick["xp"]) > b:
				continue
			groups.append(_group(pick, count))
			used[pick["ref"]] = true
			spent += count * int(pick["xp"])
			left -= count
			if bool(opts.get("same_type", false)) and fill_type.is_empty():
				fill_type = str(pick.get("type", ""))
		# top up: spend what is left on more of the new groups (cheapest first chance)
		var guard := 0
		while left > 0 and guard < 60:
			guard += 1
			var options: Array = []
			for i in groups.size():
				var g: Dictionary = groups[i]
				if not bool(g["locked"]) and spent + int(g["xp"]) <= b:
					options.append(i)
			if options.is_empty():
				break
			# stop early sometimes, so encounters are not always maxed out (but at least 75 % used)
			if float(spent) >= float(b) * 0.75 and rng.randf() < 0.35:
				break
			var gi: int = options[rng.randi_range(0, options.size() - 1)]
			groups[gi]["count"] = int(groups[gi]["count"]) + 1
			spent += int(groups[gi]["xp"])
			left -= 1
		if total_xp(groups) == total_xp(locked) and k > 0:
			warnings.append("No enemy fits into the XP budget.")
	var res := _result(groups, levels, diff, seed_v, pool.size())
	for w: String in warnings:
		(res["warnings"] as Array).push_front(w)
	return res


static func _result(groups: Array, levels: Array, diff: String, seed_v: int, pool_size: int) -> Dictionary:
	var xp := total_xp(groups)
	var bs := budgets(levels)
	var warnings: Array = []
	var n := total_count(groups)
	if n > levels.size() * 2:
		warnings.append("More than two creatures per character: include some that are quickly defeated.")
	if groups.size() > 3:
		warnings.append("More than three stat blocks can be hard to run.")
	return {
		"groups": groups, "xp": xp, "count": n, "budget": int(bs.get(diff, 0)), "budgets": bs,
		"difficulty": diff, "rating": rate(xp, levels), "levels": levels.duplicate(), "seed": seed_v,
		"pool": pool_size, "warnings": warnings,
	}


## Re-evaluate a result after manual edits (counts changed, entries removed / added).
static func recompute(result: Dictionary) -> Dictionary:
	var levels: Array = result.get("levels", [])
	return _result(result.get("groups", []), levels, str(result.get("difficulty", "moderate")), int(result.get("seed", 0)), int(result.get("pool", 0)))


## Replace entry `index` with another enemy that fits into the budget left by the other entries.
## opts = the generate() opts (filters, party, difficulty); opts.seed varies the pick.
static func reroll_one(result: Dictionary, index: int, opts: Dictionary) -> Dictionary:
	var groups: Array = (result.get("groups", []) as Array).duplicate(true)
	if index < 0 or index >= groups.size():
		return result
	var old: Dictionary = groups[index]
	var keep: Array = []
	for i in groups.size():
		if i != index:
			keep.append(groups[i])
	var o := opts.duplicate(true)
	o["locked"] = keep
	o["max_kinds"] = keep.size() + 1
	var excl: Array = (o.get("exclude", []) as Array).duplicate() if o.get("exclude") is Array else []
	excl.append(old["ref"])
	o["exclude"] = excl
	var max_c := Store.i(o.get("max_creatures", party(o).size() * 2), 8)
	o["max_creatures"] = mini(max_c, total_count(keep) + maxi(int(old["count"]) * 2, 2))
	var res := generate(o)
	var out: Array = (res["groups"] as Array).duplicate(true)
	# restore original lock flags and put the new entry where the old one was
	var fresh: Array = []
	var kept: Array = []
	for g: Dictionary in out:
		var was := false
		for kg: Dictionary in keep:
			if kg["ref"] == g["ref"]:
				g["locked"] = bool(kg.get("locked", false))
				was = true
		if was:
			kept.append(g)
		else:
			fresh.append(g)
	if fresh.is_empty():
		var r := recompute(result)
		(r["warnings"] as Array).push_front("No other enemy fits into the XP budget.")
		return r
	for i in range(fresh.size() - 1, -1, -1):
		kept.insert(mini(index, kept.size()), fresh[i])
	result = result.duplicate(true)
	result["groups"] = kept
	return recompute(result)


## Generate again, keeping the locked groups.
static func reroll_unlocked(result: Dictionary, opts: Dictionary) -> Dictionary:
	var o := opts.duplicate(true)
	var locked: Array = []
	for g: Variant in result.get("groups", []):
		if g is Dictionary and bool(g.get("locked", false)):
			locked.append(g)
	o["locked"] = locked
	return generate(o)


## Model.encounter_entry() dictionaries for a result (or any groups array), ready to append to a
## scene's `encounter`.
static func to_entries(result_or_groups: Variant) -> Array[Dictionary]:
	var groups: Array = result_or_groups.get("groups", []) if result_or_groups is Dictionary else result_or_groups
	var out: Array[Dictionary] = []
	for g: Variant in groups:
		if not (g is Dictionary) or int(g.get("count", 0)) <= 0:
			continue
		if str(g.get("ref", "")).is_empty():
			var e := Model.encounter_entry(str(g.get("name", I18n.t("Creature"))))
			e["count"] = int(g["count"])
			e["cr"] = str(g.get("cr", ""))
			out.append(e)
		else:
			out.append(EnemyDB.encounter_entry(str(g["ref"]), int(g["count"]), str(g.get("name", ""))))
	return out


## Plain text of a result (clipboard). Monsters of a compendium package (e.g. the German SRD 5.2.1) add the package's
## attribution: its licence asks for it wherever its content goes.
static func as_text(result: Dictionary) -> String:
	var lines := PackedStringArray()
	var ids: Array = []
	for g: Dictionary in result.get("groups", []):
		lines.append("%d × %s (%s, %d XP)" % [int(g["count"]), g["name"], I18n.t("CR %s") % str(g["cr"]), int(g["xp"]) * int(g["count"])])
		var ref := str(g.get("ref", ""))
		if EnemyDB.ref_src(ref) == "compendium":
			ids.append(EnemyDB.ref_id(ref))
	lines.append(I18n.t("Total: %d XP of %d XP (%s)") % [int(result.get("xp", 0)), int(result.get("budget", 0)), difficulty_label(str(result.get("rating", "")))])
	var credits := Compendium.credits_for(ids) if not ids.is_empty() else ""
	if not credits.is_empty():
		lines.append("")
		lines.append(credits)
	return "\n".join(lines)

# ================================================================ dice

## Parse "1d4+1", "2d6 - 1", "d8", "3" -> {ok, n, sides, mod}.
static func parse_dice(expr: String) -> Dictionary:
	var s := expr.strip_edges().to_lower().replace(" ", "").replace("w", "d")
	if s.is_empty():
		return {"ok": false, "n": 0, "sides": 0, "mod": 0}
	if s.is_valid_int():
		return {"ok": true, "n": 0, "sides": 0, "mod": s.to_int()}
	var rx := RegEx.create_from_string("^(\\d*)d(\\d+)([+-]\\d+)?$")
	var m := rx.search(s)
	if m == null:
		return {"ok": false, "n": 0, "sides": 0, "mod": 0}
	var n := m.get_string(1).to_int() if not m.get_string(1).is_empty() else 1
	var sides := m.get_string(2).to_int()
	var mod := m.get_string(3).to_int() if not m.get_string(3).is_empty() else 0
	if n < 1 or n > 100 or sides < 1 or sides > 1000:
		return {"ok": false, "n": 0, "sides": 0, "mod": 0}
	return {"ok": true, "n": n, "sides": sides, "mod": mod}


static func valid_dice(expr: String) -> bool:
	return bool(parse_dice(expr)["ok"])


## Roll a dice expression (minimum 0). Invalid -> 0.
static func roll(expr: String, rng: RandomNumberGenerator) -> int:
	var d := parse_dice(expr)
	if not bool(d["ok"]):
		return 0
	var total := int(d["mod"])
	for i in int(d["n"]):
		total += rng.randi_range(1, int(d["sides"]))
	return maxi(0, total)


## [min, max] of an expression.
static func dice_range(expr: String) -> Vector2i:
	var d := parse_dice(expr)
	if not bool(d["ok"]):
		return Vector2i.ZERO
	return Vector2i(maxi(0, int(d["n"]) + int(d["mod"])), maxi(0, int(d["n"]) * int(d["sides"]) + int(d["mod"])))


static func average(expr: String) -> int:
	var d := parse_dice(expr)
	if not bool(d["ok"]):
		return 0
	return maxi(0, int(floor(float(d["n"]) * (float(d["sides"]) + 1.0) / 2.0)) + int(d["mod"]))

# ================================================================ tables

## Sum of row weights = faces of the table's die.
static func table_die(table: Dictionary) -> int:
	var n := 0
	for r: Variant in table.get("rows", []):
		if r is Dictionary:
			n += maxi(1, Store.i(r.get("weight", 1), 1))
	return n


## Face ranges of the rows: [Vector2i(from, to)] (1-based, inclusive).
static func table_ranges(table: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var at := 1
	for r: Variant in table.get("rows", []):
		var w := maxi(1, Store.i((r as Dictionary).get("weight", 1), 1)) if r is Dictionary else 1
		out.append(Vector2i(at, at + w - 1))
		at += w
	return out


static func range_text(v: Vector2i) -> String:
	return str(v.x) if v.x == v.y else "%d–%d" % [v.x, v.y]


## Row index for a die face (1-based), -1 if out of range.
static func row_for_face(table: Dictionary, face: int) -> int:
	var ranges := table_ranges(table)
	for i in ranges.size():
		if face >= ranges[i].x and face <= ranges[i].y:
			return i
	return -1


## Roll a table. opts: seed (int), face (int: force a face, for tests / manual results), levels (party,
## for the rating).
## -> {ok, roll, die, row_index, row, kind, text, groups: [{ref, name, qty, count, cr, xp, src}], xp, rating}
static func roll_table(table: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var die := table_die(table)
	if die <= 0:
		return {"ok": false, "roll": 0, "die": 0, "row_index": -1, "row": {}, "kind": "", "text": "", "groups": [], "xp": 0, "rating": ""}
	var rng := RandomNumberGenerator.new()
	rng.seed = int(opts["seed"]) if opts.has("seed") else int(randi())
	var face := Store.i(opts.get("face", 0)) if opts.has("face") else rng.randi_range(1, die)
	face = clampi(face, 1, die)
	var idx := row_for_face(table, face)
	var row: Dictionary = table["rows"][idx]
	var groups: Array = []
	if str(row.get("kind", "enemies")) == "enemies":
		for en: Variant in row.get("enemies", []):
			if not (en is Dictionary):
				continue
			var qty := str(en.get("qty", "1"))
			var count := roll(qty, rng) if valid_dice(qty) else 1
			if count <= 0:
				continue
			var ref := str(en.get("ref", ""))
			var rec := EnemyDB.record(ref) if not ref.is_empty() else {}
			var cr := str(rec.get("cr", en.get("cr", "")))
			groups.append({
				"ref": ref, "name": str(rec.get("name", en.get("name", "?"))), "qty": qty, "count": count,
				"cr": cr, "xp": int(rec.get("xp", EnemyDB.cr_xp(cr))), "src": str(rec.get("src", "")),
				"type": str(rec.get("type", "")), "locked": false, "missing": not ref.is_empty() and rec.is_empty(),
			})
	var xp := total_xp(groups)
	var levels: Array = opts.get("levels", []) if opts.get("levels") is Array else []
	return {
		"ok": true, "roll": face, "die": die, "row_index": idx, "row": row,
		"kind": str(row.get("kind", "enemies")), "text": str(row.get("text", "")),
		"groups": groups, "xp": xp, "rating": rate(xp, levels),
	}
