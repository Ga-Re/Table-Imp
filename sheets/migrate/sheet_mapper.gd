class_name SheetMapper
extends RefCounted
## Maps the free texts of an existing character (species, class_name, subclass, background, languages) to the keys of a
## rule set (design 1.6 step 3, 3.4). Pure and static.
##
## Names come from the rules package only: the slugs, `name` ({en, de, …}), lineage names, `aliases.<kind>` and, for
## classes, SaveBonus.CLASS_ALIASES. No compendium source is needed.
##
## Text normalisation: lower case, trimmed, "-" and "_" read as spaces, runs of spaces collapsed.
## A match result: {ref, lineage, conf, name, candidates}
##   conf "exact"  a slug or a data name (any language)
##        "alias"  an alias of the rules package / SaveBonus, or a confirmed pick (`confirmed: true`)
##        "fuzzy"  Levenshtein distance <= 2 to a name or alias of at least 6 characters (only a suggestion: callers do
##                 not apply it until the user confirms; `candidates` lists the suggestions)
##        "none"   nothing found
## `confirm` (all functions taking it): {kind: {normalised text: ref}} – answers of the user to earlier suggestions
## ("Meintest du …? [Ja] / [Andere wählen]"; ref "" = "[Frei lassen]": stays free, no suggestion). A species ref may carry a
## lineage as "elf/high-elf".

const KINDS: Array[String] = ["class", "subclass", "species", "background", "language"]
const FUZZY_MIN := 6
const FUZZY_MAX := 2
## Points of one matched name in score(); a found edition signal adds SIGNAL.
const MATCH_POINTS := 2
const SIGNAL := 10

## Edition signals (species / lineage and background words, normalised). They only exist in ONE of the two editions of the
## SRD (SRD 5.1 for 2014, SRD 5.2.1 for 2024). High Elf and Rock Gnome exist in both and decide nothing; Dragonborn
## ancestries exist in both as well.
const SIGNALS_2014: Array[String] = [
	"hill dwarf", "hügelzwerg", "hügelzwergin", "huegelzwerg",   # i18n-ok
	"lightfoot", "lightfoot halfling", "leichtfuß", "leichtfuß halbling", "leichtfuss", "leichtfuss halbling",   # i18n-ok
	"half elf", "halbelf", "halbelfe", "halbelfin",   # i18n-ok
	"half orc", "halbork", "halborkin",   # i18n-ok
]
const SIGNALS_2024: Array[String] = [
	"goliath", "goliathin", "orc", "ork", "orkin",   # i18n-ok
	"drow", "dark elf", "dunkelelf", "dunkelelfe", "dunkelelfin",   # i18n-ok
	"wood elf", "waldelf", "waldelfe", "waldelfin",   # i18n-ok
	"forest gnome", "waldgnom", "waldgnomin",   # i18n-ok
	# goliath giant ancestries and tiefling legacies (sub-choices of SRD 5.2.1 only)
	"cloud giant", "fire giant", "frost giant", "hill giant", "stone giant", "storm giant",
	"wolkenriese", "feuerriese", "frostriese", "hügelriese", "steinriese", "sturmriese",   # i18n-ok
	"abyssal", "chthonic", "infernal", "abyssisch", "chthonisch", "infernalisch",   # i18n-ok
	# backgrounds
	"criminal", "krimineller", "kriminelle", "verbrecher", "verbrecherin",   # i18n-ok
	"sage", "weiser", "weise", "gelehrter", "gelehrte",   # i18n-ok
	"soldier", "soldat", "soldatin",   # i18n-ok
]

static var _index_cache: Dictionary = {}     # "<rs instance id>|<kind>" -> {normalised name: {ref, lineage, conf}}


## Normalised text for matching ("Hügel-Zwerg " -> "hügel zwerg").
static func norm(text: String) -> String:
	var t := text.strip_edges().to_lower().replace("-", " ").replace("_", " ").replace("\t", " ")
	while t.contains("  "):
		t = t.replace("  ", " ")
	return t.strip_edges()


## Every mapping of a character's texts against `rs`:
## {species: {ref, lineage, conf, text, candidates}, background: {…}, subclass: {ref, class, conf, text, candidates},
##  classes: [{name, level, ref, conf, candidates}], languages: {refs: [], rest: [], parts: [{text, ref, conf}]},
##  level: flat level, parsed_level: sum of the parsed class levels, level_mismatch: bool}.
## The class levels are already adjusted to the flat level (1.6 step 3: the flat level wins).
static func map_all(doc: Dictionary, rs: RuleSet, confirm: Dictionary = {}) -> Dictionary:
	var level := clampi(Store.i(doc.get("level"), 1), 1, 20)
	var out := {}
	var sp := match(rs, "species", str(doc.get("species", "")), confirm)
	sp["text"] = str(doc.get("species", "")).strip_edges()
	out["species"] = sp
	var bg := match(rs, "background", str(doc.get("background", "")), confirm)
	bg["text"] = str(doc.get("background", "")).strip_edges()
	out["background"] = bg
	var parsed := parse_classes(str(doc.get("class_name", "")), level)
	var sum := 0
	var numbered := false
	for c: Dictionary in parsed:
		sum += int(c["level"])
		numbered = numbered or bool(c.get("numbered", false))
	var adjusted := adjust_levels(parsed, level)
	var classes: Array = []
	for c: Dictionary in adjusted:
		var m := match(rs, "class", str(c["name"]), confirm)
		classes.append({"name": c["name"], "level": c["level"], "ref": m["ref"], "conf": m["conf"], "candidates": m["candidates"],
			"confirmed": bool(m.get("confirmed", false))})
	out["classes"] = classes
	out["level"] = level
	out["parsed_level"] = sum
	out["level_mismatch"] = not parsed.is_empty() and sum != level and (numbered or parsed.size() > 1)
	var sub := match(rs, "subclass", str(doc.get("subclass", "")), confirm)
	sub["text"] = str(doc.get("subclass", "")).strip_edges()
	sub["class"] = str(rs.subclass(str(sub["ref"])).get("class", "")) if not str(sub["ref"]).is_empty() else ""
	out["subclass"] = sub
	out["languages"] = map_languages(rs, str(doc.get("languages", "")), confirm)
	return out


## Free text of the old `languages` field -> {refs: [rules language keys, exact/alias only], rest: [unmatched words],
## parts: [{text, ref, conf}]}. Separators: , ; / and the words "und", "and".
static func map_languages(rs: RuleSet, text: String, confirm: Dictionary = {}) -> Dictionary:
	var refs: Array = []
	var rest: Array = []
	var parts: Array = []
	var t := text.replace(";", ",").replace("/", ",").replace("\n", ",")
	for w: String in [" und ", " and ", " & "]:   # i18n-ok
		t = t.replace(w, ",")
	for raw: String in t.split(",", false):
		var p := raw.strip_edges()
		if p.is_empty():
			continue
		var m := match(rs, "language", p, confirm)
		parts.append({"text": p, "ref": m["ref"], "conf": m["conf"]})
		if str(m["conf"]) in ["exact", "alias"] and not str(m["ref"]).is_empty():
			if not (m["ref"] in refs):
				refs.append(m["ref"])
		else:
			rest.append(p)
	return {"refs": refs, "rest": rest, "parts": parts}


## One text against one kind of rules key. See the header for the result.
static func match(rs: RuleSet, kind: String, text: String, confirm: Dictionary = {}) -> Dictionary:
	var none := {"ref": "", "lineage": "", "conf": "none", "name": "", "candidates": []}
	var t := norm(text)
	if t.is_empty() or rs == null:
		return none
	var conf_map: Dictionary = confirm.get(kind, {}) if confirm.get(kind) is Dictionary else {}
	if conf_map.has(t):
		var picked := str(conf_map[t])
		if picked.is_empty():
			return none
		var r := _target(rs, kind, picked)
		if not r.is_empty():
			r["conf"] = "alias"
			r["confirmed"] = true
			r["candidates"] = []
			r["name"] = _display(rs, kind, r)
			return r
	var idx := _index(rs, kind)
	# whole text first, then the pieces of texts such as "Elf (Hochelf)" or "Zwerg / Hügelzwerg" – the most specific
	# (best confidence, then a lineage) wins
	var tries: Array[String] = [t]
	for piece: String in _pieces(text):
		if not (piece in tries):
			tries.append(piece)
	var best: Dictionary = {}
	for x: String in tries:
		if not idx.has(x):
			continue
		var hit: Dictionary = (idx[x] as Dictionary).duplicate()
		if best.is_empty() or _rank(hit) > _rank(best):
			best = hit
	if not best.is_empty():
		best["candidates"] = []
		best["name"] = _display(rs, kind, best)
		return best
	# fuzzy: Levenshtein <= 2, names of at least 6 characters
	var cands: Array = []
	for x: String in tries:
		if x.length() < FUZZY_MIN:
			continue
		for key: Variant in idx:
			var k := str(key)
			if k.length() < FUZZY_MIN or absi(k.length() - x.length()) > FUZZY_MAX:
				continue
			var dist := levenshtein(x, k, FUZZY_MAX)
			if dist <= FUZZY_MAX:
				var hit2: Dictionary = (idx[k] as Dictionary).duplicate()
				hit2["dist"] = dist
				cands.append(hit2)
	if cands.is_empty():
		return none
	cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["dist"]) != int(b["dist"]):
			return int(a["dist"]) < int(b["dist"])
		return str(a["ref"]) + "/" + str(a["lineage"]) < str(b["ref"]) + "/" + str(b["lineage"]))
	var uniq: Array = []
	var seen := {}
	for c: Dictionary in cands:
		var key2 := str(c["ref"]) + "/" + str(c["lineage"])
		if seen.has(key2):
			continue
		seen[key2] = true
		uniq.append({"ref": c["ref"], "lineage": c["lineage"], "dist": c["dist"], "name": _display(rs, kind, c)})
	var top: Dictionary = uniq[0]
	return {"ref": top["ref"], "lineage": top["lineage"], "conf": "fuzzy", "name": top["name"], "candidates": uniq}


## The rules key a WHOLE text names exactly – its slug or a data name in any language; no alias, no pieces, no fuzzy match:
## {ref, lineage} or {} ("Zwerg" -> dwarf, "Hochelf" -> elf/high-elf; "Kämpferin" and "Zwerg (Bergvolk)" -> {}).
static func exact(rs: RuleSet, kind: String, text: String) -> Dictionary:
	var t := norm(text)
	if t.is_empty() or rs == null:
		return {}
	var hit: Variant = _index(rs, kind).get(t)
	if hit is Dictionary and str((hit as Dictionary).get("conf", "")) == "exact":
		return {"ref": str(hit["ref"]), "lineage": str((hit as Dictionary).get("lineage", ""))}
	return {}


## "Kämpferin 3 / Magierin 2" -> [{name: "Kämpferin", level: 3, numbered: true}, {name: "Magierin", level: 2, …}].
## Separators: / , ; + & and numbers ("Fighter 3 Wizard 2"). A single class without a number takes `level`; several
## classes without numbers count 1 level each (adjust_levels gives the rest to the first class).
static func parse_classes(text: String, level: int) -> Array:
	var out: Array = []
	var t := text.replace(";", "/").replace(",", "/").replace("+", "/").replace("&", "/").replace("|", "/")
	var rx := RegEx.create_from_string("(?i)^\\s*(.*?)\\s*\\(?\\s*(?:(?:lvl|level|stufe|st\\.)\\s*)?(\\d+)\\s*\\)?\\s*(.*)$")
	for seg: String in t.split("/", false):
		var rest := seg.strip_edges()
		var guard := 0
		while not rest.is_empty() and guard < 10:
			guard += 1
			var m := rx.search(rest)
			if m == null:
				# trailing words without a number; a bracketed remark ("Kämpfer 3 (Champion)") is no class
				if not rest.begins_with("("):
					out.append({"name": rest, "level": 0, "numbered": false})
				break
			var name := m.get_string(1).strip_edges()
			var n := m.get_string(2).to_int()
			if name.is_empty():
				# a number without a name ("3 Kämpfer"?): attach it to what follows
				var follow := m.get_string(3).strip_edges()
				if follow.is_empty():
					break
				out.append({"name": follow, "level": n, "numbered": true})
				break
			out.append({"name": name, "level": n, "numbered": true})
			rest = m.get_string(3).strip_edges()
	var cleaned: Array = []
	for c: Dictionary in out:
		var nm := str(c["name"]).strip_edges().trim_suffix(":").strip_edges()
		if nm.is_empty():
			continue
		cleaned.append({"name": nm, "level": clampi(int(c["level"]), 0, 20), "numbered": bool(c["numbered"])})
	if cleaned.size() == 1 and not bool(cleaned[0]["numbered"]):
		cleaned[0]["level"] = clampi(level, 1, 20)
	else:
		for c: Dictionary in cleaned:
			if int(c["level"]) <= 0:
				c["level"] = 1
	return cleaned


## The flat level wins (1.6 step 3): missing levels go to the first class, surplus levels are taken off the last classes
## (a class keeps at least 1 level; classes are dropped from the end when even that does not fit).
static func adjust_levels(classes: Array, level: int) -> Array:
	var out: Array = []
	for c: Variant in classes:
		if c is Dictionary:
			out.append({"name": str(c["name"]), "level": maxi(1, int(c["level"]))})
	if out.is_empty():
		return out
	var want := clampi(level, 1, 20)
	var sum := 0
	for c: Dictionary in out:
		sum += int(c["level"])
	if sum < want:
		out[0]["level"] = int(out[0]["level"]) + want - sum
	var i := out.size() - 1
	while sum > want and i >= 0:
		var c2: Dictionary = out[i]
		var take := mini(sum - want, int(c2["level"]) - 1)
		c2["level"] = int(c2["level"]) - take
		sum -= take
		if sum > want and i > 0:
			sum -= int(c2["level"])
			out.remove_at(i)
		i -= 1
	return out


## How well `rs` fits the character: MATCH_POINTS per exactly/alias-matched species, lineage, class, subclass and
## background, plus SIGNAL for every edition signal of rs.edition in the species/background texts.
static func score(doc: Dictionary, rs: RuleSet) -> int:
	if rs == null:
		return 0
	var pts := 0
	var sp := match(rs, "species", str(doc.get("species", "")))
	if str(sp["conf"]) in ["exact", "alias"]:
		pts += MATCH_POINTS
		if not str(sp["lineage"]).is_empty():
			pts += MATCH_POINTS
	for c: Dictionary in parse_classes(str(doc.get("class_name", "")), Store.i(doc.get("level"), 1)):
		if str(match(rs, "class", str(c["name"]))["conf"]) in ["exact", "alias"]:
			pts += MATCH_POINTS
	for k: String in ["subclass", "background"]:
		if str(match(rs, k, str(doc.get(k, "")))["conf"]) in ["exact", "alias"]:
			pts += MATCH_POINTS
	var sig := signals(doc)
	if rs.edition == "2014":
		pts += SIGNAL * int(sig["2014"])
	elif rs.edition == "2024":
		pts += SIGNAL * int(sig["2024"])
	return pts


## Edition signals in the species and background texts: {"2014": count, "2024": count}.
static func signals(doc: Dictionary) -> Dictionary:
	var out := {"2014": 0, "2024": 0}
	for key: String in ["species", "background"]:
		var text := str(doc.get(key, ""))
		var tries: Array[String] = [norm(text)]
		for piece: String in _pieces(text):
			if not (piece in tries):
				tries.append(piece)
		var hit14 := false
		var hit24 := false
		for x: String in tries:
			hit14 = hit14 or x in SIGNALS_2014
			hit24 = hit24 or x in SIGNALS_2024
		out["2014"] = int(out["2014"]) + int(hit14)
		out["2024"] = int(out["2024"]) + int(hit24)
	return out


## Levenshtein distance; stops early (returns limit + 1) once every value of a row exceeds `limit` (limit < 0: none).
static func levenshtein(a: String, b: String, limit: int = -1) -> int:
	if a == b:
		return 0
	if a.is_empty():
		return b.length()
	if b.is_empty():
		return a.length()
	var prev: Array[int] = []
	for j in b.length() + 1:
		prev.append(j)
	for i in range(1, a.length() + 1):
		var cur: Array[int] = [i]
		var row_min := i
		for j in range(1, b.length() + 1):
			var cost := 0 if a[i - 1] == b[j - 1] else 1
			var v := mini(mini(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + cost)
			cur.append(v)
			row_min = mini(row_min, v)
		if limit >= 0 and row_min > limit:
			return limit + 1
		prev = cur
	return prev[b.length()]


## Drops the cached name indexes (a rules package was updated in place).
static func clear_cache() -> void:
	_index_cache.clear()

# ---------------------------------------------------------------- internals

## Pieces of a text: split at ( ) / , ; and " - " – each normalised.
static func _pieces(text: String) -> Array[String]:
	var t := text.replace("(", "/").replace(")", "/").replace(",", "/").replace(";", "/").replace(" - ", "/").replace("[", "/").replace("]", "/")
	var out: Array[String] = []
	for p: String in t.split("/", false):
		var n := norm(p)
		if not n.is_empty() and not (n in out):
			out.append(n)
	return out


## exact > alias, then a lineage beats none.
static func _rank(hit: Dictionary) -> int:
	return (2 if str(hit.get("conf", "")) == "exact" else 1) * 10 + (1 if not str(hit.get("lineage", "")).is_empty() else 0)


## {normalised name: {ref, lineage, conf}} of one kind (cached per rule set instance).
static func _index(rs: RuleSet, kind: String) -> Dictionary:
	var ck := "%d|%s|%s" % [rs.get_instance_id(), rs.version, kind]
	if _index_cache.has(ck):
		return _index_cache[ck]
	var idx := {}
	match kind:
		"class":
			for c: String in rs.classes():
				_add_names(idx, c, "", rs.klass(c).get("name"))
		"subclass":
			var subs := rs.table("subclasses")
			for s: Variant in subs:
				_add_names(idx, str(s), "", (subs[s] as Dictionary).get("name") if subs[s] is Dictionary else null)
		"species":
			for s: String in rs.species_list():
				_add_names(idx, s, "", rs.species(s).get("name"))
			# lineages after the species: a lineage name never hides a species of the same name
			for s: String in rs.species_list():
				var lin: Variant = rs.species(s).get("lineages", {})
				if lin is Dictionary:
					for l: Variant in lin:
						var ld: Variant = (lin as Dictionary)[l]
						_add_names(idx, s, str(l), (ld as Dictionary).get("name") if ld is Dictionary else null)
		"background":
			for b: String in rs.backgrounds():
				_add_names(idx, b, "", rs.background(b).get("name"))
		"language":
			var langs: Array = rs.list_values("languages").duplicate()
			var names: Variant = rs.core("names", {})
			var lnames: Dictionary = (names as Dictionary).get("language", {}) if names is Dictionary and (names as Dictionary).get("language") is Dictionary else {}
			for l: Variant in lnames:
				if not (l in langs):
					langs.append(l)
			for l: Variant in langs:
				_add_names(idx, str(l), "", lnames.get(l))
	# aliases of the rules package
	var aliases: Variant = rs.table("aliases").get(kind, {})
	if aliases is Dictionary:
		for a: Variant in aliases:
			var k := norm(str(a))
			if k.is_empty() or idx.has(k):
				continue
			var tgt := _target(rs, kind, str(aliases[a]))
			if not tgt.is_empty():
				tgt["conf"] = "alias"
				idx[k] = tgt
	# class words of SaveBonus (German forms players type)
	if kind == "class":
		for a: Variant in SaveBonus.CLASS_ALIASES:
			var k2 := norm(str(a))
			var c2 := str(SaveBonus.CLASS_ALIASES[a])
			if not idx.has(k2) and not rs.klass(c2).is_empty():
				idx[k2] = {"ref": c2, "lineage": "", "conf": "alias"}
	_index_cache[ck] = idx
	return idx


## Adds the slug and every name of a data row as exact names (the first entry for a name wins).
static func _add_names(idx: Dictionary, ref: String, lineage: String, names: Variant) -> void:
	var keys: Array[String] = [norm(lineage if not lineage.is_empty() else ref)]
	if names is Dictionary:
		for lang: Variant in names:
			keys.append(norm(str(names[lang])))
	elif names is String:
		keys.append(norm(str(names)))
	for k: String in keys:
		if not k.is_empty() and not idx.has(k):
			idx[k] = {"ref": ref, "lineage": lineage, "conf": "exact"}


## A target of an alias / confirmed pick ("dwarf", "elf/high-elf") checked against the rule set; {} when unknown.
## An unknown lineage is dropped (the species stays).
static func _target(rs: RuleSet, kind: String, value: String) -> Dictionary:
	var ref := value.get_slice("/", 0).strip_edges()
	var lin := value.get_slice("/", 1).strip_edges() if value.contains("/") else ""
	match kind:
		"class":
			if rs.klass(ref).is_empty():
				return {}
		"subclass":
			if rs.subclass(ref).is_empty():
				return {}
		"species":
			if rs.species(ref).is_empty():
				return {}
			if not lin.is_empty() and rs.lineage(lin, ref).is_empty():
				lin = ""
		"background":
			if rs.background(ref).is_empty():
				return {}
		"language":
			if not (ref in rs.list_values("languages")):
				var names: Variant = rs.core("names", {})
				if not (names is Dictionary and (names as Dictionary).get("language") is Dictionary and (names["language"] as Dictionary).has(ref)):
					return {}
		_:
			return {}
	return {"ref": ref, "lineage": lin if kind == "species" else ""}


static func _display(rs: RuleSet, kind: String, hit: Dictionary) -> String:
	if kind == "species" and not str(hit.get("lineage", "")).is_empty():
		return rs.name_of("lineage", str(hit["lineage"]))
	return rs.name_of(kind, str(hit.get("ref", "")))
