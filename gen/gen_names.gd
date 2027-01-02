class_name GenNames
extends RefCounted
## Names of a culture (res://assets/data/generators/names.json, own content). More than half of them come out of its list
## ("names": f, m, "" = for everyone, last), which the GM sees and changes as "Names: …" (GenLists, id "names.<culture>");
## the others are made up from its syllables, so that there is always another one:
## a given name = start + mid × k + end (k weighted by the culture's "len"), gendered endings.
## Surname rules per culture (weighted list): patronym | prefix | syllable | compound | epithet |
## template | none. Compound / epithet / template parts are [English, German] pairs, so a surname is
## built in the language active at generation time. All functions are deterministic for a given rng.
## Also: GenNames.markov(samples, rng) — letter-pattern names learned from the user's own example names.

const MAX_TRIES := 24
const FROM_LIST := 0.6                   # how often a name comes out of the list of its culture
const OWN := "own:"                      # culture key of a name list of the world (WorldPrefs.name_lists)


static func data() -> Dictionary:
	return GenEngine.data("names")


static func own_list(key: String) -> Dictionary:
	if key.begins_with(OWN):
		for l: Dictionary in WorldPrefs.name_lists():
			if str(l["id"]) == key.substr(OWN.length()):
				return l
	return {}


## The culture keys a random name can come from.
static func keys() -> Array:
	var own := WorldPrefs.name_lists().map(func(l: Dictionary) -> String: return OWN + str(l["id"]))
	if WorldPrefs.only_own_names():
		return own
	var out := _supplied() + own + GenLists.cultures().map(func(l: Dictionary) -> String: return GenLists.CULTURE + str(l["id"]))
	return out if not out.is_empty() else (data().get("cultures", {}) as Dictionary).keys()


## The supplied cultures that are on (list "Name cultures", GenLists).
static func _supplied() -> Array:
	var all: Array = (data().get("cultures", {}) as Dictionary).keys()
	return all if GenLists.stamp() == 0 else all.filter(func(k: String) -> bool: return GenLists.is_on(GenLists.NAMES + k))


## A culture for someone whose people have none of their own; what is set to "often" comes more often.
static func any_key(rng: RandomNumberGenerator, among: Array = keys()) -> String:
	if GenLists.stamp() == 0:
		return str(GenEngine.pick(among, rng))
	var ws := among.map(func(k: String) -> float:
		var e := GenLists.row_of(GenLists.CULTURES, k)
		return float(GenLists.FACTOR[clampi(int(e.get("f", 2)), 1, 3)]))
	return str(among[GenEngine.weighted_index(ws, rng)]) if not among.is_empty() else "northern"


## The name list of the world for a species ("" = none): its own one, else, when the world uses no others, one for everyone.
static func for_species(species: String, rng: RandomNumberGenerator) -> String:
	var fits := WorldPrefs.name_lists().filter(func(l: Dictionary) -> bool: return str(l.get("species", "")) == species and not species.is_empty())
	if fits.is_empty() and WorldPrefs.only_own_names():
		fits = WorldPrefs.name_lists().filter(func(l: Dictionary) -> bool: return str(l.get("species", "")).is_empty())
		if fits.is_empty():
			fits = WorldPrefs.name_lists()
	if not fits.is_empty():
		return OWN + str(GenEngine.pick(fits, rng)["id"])
	var mine := GenLists.cultures().filter(func(l: Dictionary) -> bool: return l["species"] == species and not species.is_empty())
	return GenLists.CULTURE + str(GenEngine.pick(mine, rng)["id"]) if not mine.is_empty() else ""


## A name out of an own list of names (GenLists, mode "culture"): one of them, or a new one after their pattern.
static func _list_name(l: Dictionary, gender: String, rng: RandomNumberGenerator, surname: bool) -> String:
	var given := _from_list(l, gender, rng, gender)
	if given.is_empty():
		given = _from_list(l, "m" if gender == "f" else "f", rng, gender)
	return given if not surname else (given + " " + _from_list(l, "last", rng, gender)).strip_edges()


static func _from_list(l: Dictionary, group: String, rng: RandomNumberGenerator, gender: String = "") -> String:
	var names := GenLists.names_of(str(l["id"]), group, gender)
	if bool(l["learn"]) and names.size() >= 5 and rng.randf() < 0.6:
		var made := markov(names, rng)
		if not made.is_empty():
			return made
	return GenLists.name_of(str(l["id"]), group, rng, gender)


static func _own_name(l: Dictionary, gender: String, rng: RandomNumberGenerator, surname: bool) -> String:
	var first := WorldPrefs.names_of(l, gender)
	if first.is_empty():
		first = WorldPrefs.names_of(l, "m" if gender == "f" else "f")
	var given := ""
	if bool(l.get("similar", false)) and first.size() >= 5 and rng.randf() < 0.6:
		given = markov(PackedStringArray(first), rng)
	if given.is_empty():
		given = str(GenEngine.pick(first, rng))
	var last := WorldPrefs.names_of(l, "last")
	return given if not surname or last.is_empty() else given + " " + str(GenEngine.pick(last, rng))


## A culture by its key or by the name it is shown with ("Elvish", an own list of names).
static func key_for(key_or_name: String) -> String:
	if not culture(key_or_name).is_empty():
		return key_or_name
	for c: Dictionary in cultures():
		if str(c["key"]) == key_or_name or str(c["label"]).to_lower() == key_or_name.strip_edges().to_lower():
			return str(c["key"])
	return key_or_name


static func culture(key: String) -> Dictionary:
	var c: Variant = (data().get("cultures", {}) as Dictionary).get(key)
	return c if c is Dictionary else {}


## [{key, label (translated for the active language), group ("own" | "human" | "species")}], the lists of the world first.
static func cultures() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l: Dictionary in WorldPrefs.name_lists():
		out.append({"key": OWN + str(l["id"]), "label": str(l.get("name", "")), "group": "own"})
	for l: Dictionary in GenLists.cultures():
		out.append({"key": GenLists.CULTURE + str(l["id"]), "label": str(l["name"]), "group": "own"})
	var all: Dictionary = data().get("cultures", {})
	for k: String in _supplied():
		var c: Dictionary = all[k]
		out.append({"key": k, "label": GenEngine.loc(c.get("label", k)), "group": str(c.get("group", "human"))})
	return out


## Full name. gender "f" | "m" | "" (random). surname: also build a family name / epithet.
static func full(culture_key: String, gender: String, rng: RandomNumberGenerator, lang: String = "", surname: bool = true) -> String:
	var c := culture(culture_key)
	if c.is_empty():
		c = culture("northern")
	if gender != "f" and gender != "m":
		gender = "f" if rng.randf() < 0.5 else "m"
	var own := own_list(culture_key)
	if not own.is_empty():
		return _own_name(own, gender, rng, surname)
	if culture_key.begins_with(GenLists.CULTURE):
		var l := GenLists.get_list(culture_key.substr(GenLists.CULTURE.length()))
		var n := _list_name(l, gender, rng, surname) if str(l.get("mode", "")) == "culture" else ""
		if not n.is_empty():
			return n
	var key := culture_key if not culture(culture_key).is_empty() else "northern"
	var given := given_name(key, gender, rng, lang)
	return given if not surname else (given + " " + family_name(key, gender, rng, lang)).strip_edges()


## A name out of the list of a supplied culture, "" = one is to be made up.
static func _listed(key: String, group: String, gender: String, rng: RandomNumberGenerator, lang: String) -> String:
	var made := rng.randf() >= FROM_LIST and bool(GenLists.get_list(GenLists.NAMES + key)["learn"])
	return "" if made else GenLists.name_of(GenLists.NAMES + key, group, rng, gender, lang)


## First name of a supplied culture.
static func given_name(key: String, gender: String, rng: RandomNumberGenerator, lang: String = "") -> String:
	var listed := _listed(key, gender, gender, rng, lang)
	if not listed.is_empty():
		return listed
	var c := culture(key)
	var ends: Array = c.get("end_f" if gender == "f" else "end_m", [])
	for _i in MAX_TRIES:
		var n := _syllables(c.get("start", []), c.get("mid", []), ends, c.get("len", [1]), rng)
		if acceptable(n):
			return n
	return _syllables(c.get("start", []), [], ends, [1], rng)


## Family name or byname of a supplied culture ("" = its people have none).
static func family_name(key: String, gender: String, rng: RandomNumberGenerator, lang: String = "") -> String:
	var listed := _listed(key, "last", gender, rng, lang)
	var rules: Array = culture(key).get("surname", [])
	if not listed.is_empty() or rules.is_empty() or not bool(GenLists.get_list(GenLists.NAMES + key)["learn"]):
		return listed
	var rule: Dictionary = GenEngine.pick_weighted(rules, rng)
	var de := GenEngine.lang_of(lang) == "de"
	match str(rule.get("type", "none")):
		"patronym":
			var father := given_name(key, "m", rng, lang)
			var end := str(rule.get("f" if gender == "f" else "m", "son"))
			return (father.trim_suffix("s") if end.begins_with("s") else father) + end         # Magnus: Magnusson, Magnusdottir
		"prefix":
			var pre: Array = rule.get("f" if gender == "f" else "m", [""])
			return str(GenEngine.pick(pre, rng)) + given_name(key, "m", rng, lang)
		"syllable":
			var ends: Array = rule.get("end_f", rule.get("end", [])) if gender == "f" else rule.get("end", [])
			for _i in MAX_TRIES:
				var s := _syllables(rule.get("start", []), rule.get("mid", []), ends, rule.get("len", [1]), rng)
				if acceptable(s):
					return str(rule.get("prefix", "")) + s
			return ""
		"compound":
			var a := GenEngine.loc(GenEngine.pick(rule.get("a", []), rng), lang)
			var b := GenEngine.loc(GenEngine.pick(rule.get("b", []), rng), lang)
			if a.to_lower() == b.to_lower():
				b = GenEngine.loc(GenEngine.pick(rule.get("b", []), rng), lang)
			return a + b.to_lower()
		"epithet":
			var ep := GenEngine.loc(GenEngine.pick(rule.get("list", []), rng), lang)
			if de:
				return ("die " if gender == "f" else "der ") + ep  # i18n-ok (German article of a generated epithet)
			return "the " + ep
		"template":
			var s2 := _syllables(rule.get("start", []), rule.get("mid", []), rule.get("end", []), rule.get("len", [1]), rng)
			return str(rule.get("de" if de else "en", "{s}")).replace("{s}", s2)
	return ""


## Place name (village, town): one out of an own list of names that has places, a name of its own, or one of two parts
## ("Brackenford" / "Farnfurt").
static func place(rng: RandomNumberGenerator, lang: String = "") -> String:
	var both := GenLists.has("names.places_a") and GenLists.has("names.places_b")
	var towns := GenLists.cultures().filter(func(l: Dictionary) -> bool: return not GenLists.names_of(str(l["id"]), "place").is_empty())
	if not towns.is_empty() and ((not both and not GenLists.has("names.places")) or rng.randf() < 0.5):
		return _from_list(GenEngine.pick(towns, rng), "place", rng)
	var whole: Variant = GenLists.whole("names.places", rng, {}, not both)
	if whole != null:
		return GenEngine.loc(whole, lang)
	var parts := PackedStringArray()
	for part: String in ["a", "b"]:
		for tries in 3:
			var t := GenEngine.loc(GenLists.draw("names.places_" + part, rng) if both else GenEngine.pick(data()["places"][part], rng), lang)
			if parts.is_empty() or parts[0].to_lower() != t.to_lower():         # no "Brookbrook"
				parts.append(t)
				break
	return "".join(parts)


## Letter-pattern (order-2 Markov) names learned from example names. Needs ≥ 5 samples.
static func markov(samples: PackedStringArray, rng: RandomNumberGenerator, min_len: int = 3, max_len: int = 10) -> String:
	var chain := {}
	var starts: Array[String] = []
	var known := {}
	for s0 in samples:
		var s := s0.strip_edges().to_lower()
		if s.length() < 2:
			continue
		known[s] = true
		var w := "^^" + s + "$"
		starts.append(w.substr(0, 2))
		for i in range(0, w.length() - 2):
			var k := w.substr(i, 2)
			if not chain.has(k):
				chain[k] = []
			(chain[k] as Array).append(w[i + 2])
	if chain.is_empty():
		return ""
	for _try in MAX_TRIES * 2:
		var cur := "^^"
		var out := ""
		while out.length() <= max_len + 1:
			var opts: Array = chain.get(cur, [])
			if opts.is_empty():
				break
			var ch: String = opts[rng.randi_range(0, opts.size() - 1)]
			if ch == "$":
				break
			out += ch
			cur = cur[1] + ch
		if out.length() >= min_len and out.length() <= max_len and not known.has(out) and acceptable(out):
			return cap_words(out)
	return ""


## "mary anne" → "Mary Anne", "jo-beth" → "Jo-Beth" (first letter of every word; "ka'thar" stays "Ka'thar").
static func cap_words(s: String) -> String:
	var out := ""
	var up := true
	for i in s.length():
		var ch := s[i]
		out += ch.to_upper() if up else ch
		up = ch == " " or ch == "-"
	return out


## Rejects unpronounceable / offensive / too short or long results.
static func acceptable(n: String) -> bool:
	var l := n.to_lower()
	if l.length() < 3 or l.length() > 14:
		return false
	for i in range(0, l.length() - 2):
		if l[i] == l[i + 1] and l[i] == l[i + 2]:
			return false
	for bad: Variant in data().get("bad", []):
		if l.contains(str(bad)):
			return false
	return true


static func _syllables(start: Array, mid: Array, ends: Array, len_w: Array, rng: RandomNumberGenerator) -> String:
	if start.is_empty():
		return ""
	var k := 0
	if not mid.is_empty() and len_w.size() > 1:
		k = GenEngine.weighted_index(len_w, rng)
	var s: String = str(GenEngine.pick(start, rng))
	for _i in k:
		s += str(GenEngine.pick(mid, rng))
	if not ends.is_empty():
		var e: String = str(GenEngine.pick(ends, rng))
		# avoid doubled vowels / letters at the seam ("Kaa", "Mirr r")
		if not s.is_empty() and not e.is_empty() and s[s.length() - 1].to_lower() == e[0].to_lower() and "aeiouy".contains(e[0].to_lower()):
			e = e.substr(1)
		s += e
	return s.substr(0, 1).to_upper() + s.substr(1)
