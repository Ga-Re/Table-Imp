class_name TermIndex
extends RefCounted
## The terms that texts link to by themselves (TermLinker): names of the compendium entries of the ENABLED sources –
## rules & glossary, conditions, spells, monsters, items and magic items – plus damage types and weapon masteries.
## shared() builds it lazily from Compendium and rebuilds it after Compendium.changed. Tests build their own with build().
##
## Matching (find) is language aware: German names match inflected forms ("kritische Treffer" -> Kritischer Treffer,
## "kampfunfähigen" -> Kampfunfähig), "<type>schaden" compounds (Feuerschaden -> damage type Feuer) and compound words that
## end in a rule ("Geschicklichkeitsrettungswurf" -> Rettungswurf); English names match plurals and possessives. The words
## of a text are looked up by their first letters, so a text costs O(words).
## Case: single-word terms only link when written with a capital (German nouns, English game terms of SRD 5.2) – except
## conditions and damage types, which are adjectives in running text ("ist vergiftet", "is poisoned").

## Compendium types that take part, and the kind of term they become (rules can also be weapon masteries).
const TYPE_KIND := {"rule": "rule", "condition": "condition", "spell": "spell", "monster": "monster", "item": "item", "magic_item": "item"}
## Lower = wins when two entries share a name ("Schild": the armour before the spell).
const KIND_PRIORITY := {"condition": 0, "rule": 1, "mastery": 1, "damage": 2, "item": 3, "spell": 4, "monster": 5}
## [German, English] damage types (SRD 5.2.1 wording).
const DAMAGE_TYPES := [["Säure", "Acid"], ["Wucht", "Bludgeoning"], ["Kälte", "Cold"], ["Feuer", "Fire"], ["Energie", "Force"],   # i18n-ok
	["Blitz", "Lightning"], ["Nekrotisch", "Necrotic"], ["Stich", "Piercing"], ["Gift", "Poison"], ["Psychisch", "Psychic"],   # i18n-ok
	["Gleißend", "Radiant"], ["Hieb", "Slashing"], ["Schall", "Thunder"]]   # i18n-ok
## English names of the weapon masteries (rules entries with these names – or the mastery chapter tag – are masteries).
const MASTERIES_EN := ["cleave", "graze", "nick", "push", "sap", "slow", "topple", "vex"]
const MASTERY_TAG := "chapter:waffenmeisterschaft"
## The rules entry damage types point to (its English name).
const DAMAGE_RULE_EN := "damage types"
## Glossary words too common to link (English names, lower case; German entries carry them as name_en).
const STOP_EN := {"creature": true, "target": true, "object": true, "weapon": true, "damage": true, "spell": true, "monster": true,
	"cube": true, "adventure": true, "campaign": true, "enemy": true, "ally": true, "magic": true, "action": true, "attack": true,
	"player character": true, "character sheet": true, "encounter": true, "hazard": true, "size": true, "condition": true,
	"exploration": true, "social interaction": true, "healing": true, "skill": true, "skills": true, "round down": true}
## German names that are everyday words too ("auf Befehl", "spendet Licht", "der Fluch endet", "im Schatten", "am Tor",
## "seltsame Laute", "in erster Linie", "20 Meilen pro Tag"). A stopped name is no term for any entry of that name.
const STOP_DE := {"licht": true, "befehl": true, "wunsch": true, "alarm": true, "geist": true, "karte": true, "decke": true, "fluch": true,   # i18n-ok
	"schatten": true, "schloss": true, "tor": true, "laute": true, "mimik": true, "notfall": true, "hast": true, "linie": true,   # i18n-ok
	"symbol": true, "stille": true, "traum": true, "pro tag": true}   # i18n-ok
## Words before a German one-word rule that is a verb ("Spalten", "Fliegen", "Streifen") that make it a plain noun
## ("durch die Spalten", "die Fliegen summen", "ein Streifen Land").
const ARTICLES_DE := {"der": true, "die": true, "das": true, "den": true, "dem": true, "des": true, "ein": true, "eine": true,   # i18n-ok
	"einen": true, "einem": true, "einer": true, "eines": true, "kein": true, "keine": true, "keinen": true, "seine": true,   # i18n-ok
	"ihre": true, "diese": true, "dieser": true, "diesen": true, "viele": true, "alle": true, "zwei": true, "drei": true, "beiden": true}   # i18n-ok
## Further spellings of a name (lower case) that texts use.
const ALIASES := {"erschöpfung": ["Erschöpft"]}   # i18n-ok
## German plurals with an umlaut, by the end of a name: "Rettungswurf" -> "Rettungswürfe" (+ "n" as an ending).
const UMLAUT_PLURALS_DE := {"wurf": "würfe"}   # i18n-ok
## German inflection: endings a word may get, and endings a name may lose first ("Kritischer" -> "kritisch" + "e").
const SUFFIX_DE := {"e": true, "en": true, "er": true, "es": true, "em": true, "n": true, "s": true, "ns": true, "ens": true, "ern": true}
const ENDINGS_DE := ["en", "er", "es", "em", "e", "n", "s"]
const SUFFIX_EN := {"s": true, "es": true, "'s": true, "s'": true, "'": true}
const MIN_STEM := 4
## Compound words of at least this length are checked for a rule at their end.
const TAIL_MIN := 7
const KEY_LEN := 4

static var _shared: TermIndex = null
static var _word_rx: RegEx = null

## first-word key (its first KEY_LEN letters, shorter words whole) -> [term], more words / longer names first.
## term: {name, toks: PackedStringArray (lower case), seps: PackedStringArray, lang, cap (needs a capital), bare (damage
##        type without "damage": only with opts.damage_words), targets: [{id, kind, system, frag}] (best first)}
var _keys: Dictionary = {}
var _short_lens: Dictionary = {}      # lengths < KEY_LEN of first words that are keys themselves
var _tails: Dictionary = {}           # last KEY_LEN letters -> [term] (German one-word rules: compounds)
var _damage_de: Dictionary = {}       # German damage type (lower) -> term ("Feuerschaden")
var _terms: Dictionary = {}           # "lang|name" -> term
var _kind_of: Dictionary = {}         # entry id -> kind
var _langs: Dictionary = {}           # languages of the terms
var _dirty := true
var _connected := false


## The index of the app (built from Compendium on first use and after every change of the compendium).
static func shared() -> TermIndex:
	if _shared == null:
		_shared = TermIndex.new()
	if not _shared._connected:
		_shared._connect()
	if _shared._dirty:
		_shared.rebuild()
	return _shared


## Drop the shared index (tests); the next shared() builds a new one.
static func reset_shared() -> void:
	if _shared != null and _shared._connected and Compendium.changed.is_connected(_shared._on_changed):
		Compendium.changed.disconnect(_shared._on_changed)
	_shared = null


func _connect() -> void:
	if not Compendium.changed.is_connected(_on_changed):
		Compendium.changed.connect(_on_changed)
	_connected = true


func _on_changed() -> void:
	_dirty = true


static func word_rx() -> RegEx:
	if _word_rx == null:
		_word_rx = RegEx.create_from_string("[\\p{L}\\p{N}']+")
	return _word_rx


## Languages of the terms ("de", "en" …).
func languages() -> Array:
	return _langs.keys()


## Number of terms.
func size() -> int:
	return _terms.size()


func is_empty() -> bool:
	return _terms.is_empty()


## Kind of a linked entry: rule, condition, spell, monster, item, mastery ("" = not linked by the index).
func kind_of(id: String) -> String:
	return str(_kind_of.get(id, ""))


## Kind of an index row (rules with the mastery chapter tag or a mastery name are weapon masteries).
static func kind_of_row(row: Dictionary) -> String:
	var kind := str(TYPE_KIND.get(str(row.get("type", "")), ""))
	if kind == "rule":
		var tags: Array = row.get("tags", [])
		var en := str(row.get("name_en", "")) if not str(row.get("name_en", "")).is_empty() else str(row.get("name", ""))
		if tags.has(MASTERY_TAG) or MASTERIES_EN.has(en.to_lower()):
			return "mastery"
	return kind


## [German, English] of a damage type by its English name (any case), [] if unknown.
static func damage_type(en: String) -> Array:
	for d: Array in DAMAGE_TYPES:
		if str(d[1]).to_lower() == en.to_lower():
			return d
	return []

# ================================================================ building

## Rebuild from the enabled compendium sources.
func rebuild() -> void:
	var rows: Array = Compendium.search("", TYPE_KIND.keys(), 0)
	var langs := {}
	for s: Dictionary in Compendium.sources():
		langs[str(s["id"])] = str(s.get("language", "en"))
	build(rows, langs)


## Build from index rows ({id, source, system, type, name, name_en, tags}) and {source id: language}.
func build(rows: Array, langs: Dictionary) -> void:
	_keys.clear()
	_short_lens.clear()
	_tails.clear()
	_damage_de.clear()
	_terms.clear()
	_kind_of.clear()
	_langs.clear()
	var damage_rule := {}         # language -> target of the damage types rule
	# a stopped name stops every entry of that name in its language ("Heilung": the rule Healing and the spell Heal)
	var stopped := {}
	for r: Variant in rows:
		if r is Dictionary:
			var nm := str((r as Dictionary).get("name", "")).to_lower()
			var en0 := str((r as Dictionary).get("name_en", "")).to_lower()
			if STOP_EN.has(en0) or STOP_EN.has(nm):
				stopped["%s|%s" % [str(langs.get(str((r as Dictionary).get("source", "")), "en")), nm]] = true
	for r: Variant in rows:
		if not (r is Dictionary):
			continue
		var row: Dictionary = r
		var kind := kind_of_row(row)
		if kind.is_empty():
			continue
		var id := str(row.get("id", ""))
		var name := str(row.get("name", ""))
		var en := str(row.get("name_en", ""))
		if en.is_empty():
			en = name
		_kind_of[id] = kind
		var lang := str(langs.get(str(row.get("source", "")), "en"))
		_langs[lang] = true
		var target := {"id": id, "kind": kind, "system": str(row.get("system", "")), "frag": ""}
		if kind == "rule" and en.to_lower() == DAMAGE_RULE_EN and not damage_rule.has(lang):
			damage_rule[lang] = target
		if stopped.has("%s|%s" % [lang, name.to_lower()]) or STOP_EN.has(en.to_lower()) or STOP_EN.has(name.to_lower()) \
				or (lang == "de" and STOP_DE.has(name.to_lower())):
			continue
		for n in _spellings(name, lang):
			_add(n, lang, target)
	for lang: String in damage_rule:
		var rule: Dictionary = damage_rule[lang]
		for d: Array in DAMAGE_TYPES:
			var t := rule.duplicate()
			t["kind"] = "damage"
			t["frag"] = "dmg:" + str(d[1]).to_lower()
			if lang == "de":
				_add("%s Schaden" % d[0], lang, t)          # "nekrotischen Schaden"   # i18n-ok
				_damage_de[str(d[0]).to_lower()] = _add(str(d[0]), lang, t, true)
			else:
				_add("%s damage" % d[1], lang, t)
				_add(str(d[1]), lang, t, true)
	for k: String in _keys:
		(_keys[k] as Array).sort_custom(_longer)
	_dirty = false


static func _longer(a: Dictionary, b: Dictionary) -> bool:
	var na := (a["toks"] as PackedStringArray).size()
	var nb := (b["toks"] as PackedStringArray).size()
	if na != nb:
		return na > nb
	return str(a["name"]).length() > str(b["name"]).length()


## The name and the spellings texts use for it: without a "(…)" part, the parts of "A/B", aliases, German umlaut plurals.
static func _spellings(name: String, lang: String = "") -> PackedStringArray:
	var out := PackedStringArray([name])
	var paren := name.find("(")
	if paren > 0:
		out.append(name.substr(0, paren).strip_edges().trim_suffix(","))
	if name.contains("/"):
		for p in name.split("/", false):
			out.append(p.strip_edges())
	for a: Variant in ALIASES.get(name.to_lower(), []):
		out.append(str(a))
	if lang == "de" and not name.contains(" "):
		for tail: String in UMLAUT_PLURALS_DE:
			if name.to_lower().ends_with(tail) and name.length() > tail.length():
				var head := name.substr(0, name.length() - tail.length())
				var pl := str(UMLAUT_PLURALS_DE[tail])
				out.append(head + (pl.capitalize() if head.is_empty() else pl))
	return out


## Register a spelling for a target. Returns the term ({} if the name cannot be a term).
func _add(name: String, lang: String, target: Dictionary, bare: bool = false) -> Dictionary:
	var parts := tokenize(name)
	var toks: PackedStringArray = parts[0]
	if toks.is_empty() or name.strip_edges().length() < 3 or name.strip_edges().is_valid_float():
		return {}
	var key := "%s|%s|%s" % [lang, "b" if bare else "", name.strip_edges().to_lower()]
	var term: Dictionary = _terms.get(key, {})
	if term.is_empty():
		term = {"name": name.strip_edges(), "toks": toks, "seps": parts[1], "lang": lang, "cap": true, "strict": false, "bare": bare, "verb": false,
			"targets": []}
		_terms[key] = term
		var first := toks[0]
		var k := first.left(KEY_LEN)
		if first.length() < KEY_LEN:
			_short_lens[first.length()] = true
		if not _keys.has(k):
			_keys[k] = []
		(_keys[k] as Array).append(term)
		if lang == "de" and toks.size() == 1 and first.length() >= TAIL_MIN and str(target["kind"]) == "rule" and not bare:
			var tk := first.right(KEY_LEN)
			if not _tails.has(tk):
				_tails[tk] = []
			(_tails[tk] as Array).append(term)
	# German one-word rules that are verbs ("Verstecken", "Spalten") are no term at the start of a sentence or after an
	# article (any of the term's entries is such a rule: "Fliegen" is the rule Flying and the spell Fly)
	if lang == "de" and toks.size() == 1 and toks[0].ends_with("en") and ["rule", "mastery"].has(str(target["kind"])):
		term["verb"] = true
	var targets: Array = term["targets"]
	for t: Dictionary in targets:
		if str(t["id"]) == str(target["id"]) and str(t["frag"]) == str(target["frag"]):
			return term
	targets.append(target)
	targets.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(KIND_PRIORITY.get(a["kind"], 9)) < int(KIND_PRIORITY.get(b["kind"], 9)))
	var best := str((targets[0] as Dictionary)["kind"])
	# a capital: one-word terms (not conditions / damage types: adjectives) and names of spells and items ("Magische Waffe",
	# not "einer magischen Waffe")
	term["cap"] = (toks.size() == 1 and best != "condition" and best != "damage") or best == "spell" or best == "item"
	# one-word names of things and verbs: no inflection beyond the genitive ("Befehle" is no spell, "Spalte" no mastery)
	term["strict"] = toks.size() == 1 and (bool(term["verb"]) or best == "spell" or best == "monster" or best == "item")
	return term


## [words (lower case), separators between them (whitespace collapsed to " ")] of a name.
static func tokenize(name: String) -> Array:
	var low := name.to_lower().replace("’", "'")
	var toks := PackedStringArray()
	var seps := PackedStringArray()
	var prev := -1
	for m in word_rx().search_all(low):
		if prev >= 0:
			seps.append(_collapse(low.substr(prev, m.get_start() - prev)))
		toks.append(m.get_string())
		prev = m.get_end()
	return [toks, seps]


static func _collapse(s: String) -> String:
	var out := ""
	var ws := false
	for c in s:
		if c == " " or c == "\t" or c == "\n" or c == " ":
			if not ws:
				out += " "
			ws = true
		else:
			out += c
			ws = false
	return out

# ================================================================ matching

## Term matches in a plain text: [{start, end, term}] in order, not overlapping, the longest match wins.
## opts: damage_words (bool) = bare damage type names link too ("Feuer, Gift" in an immunities line) and win over a
##       spell / item of the same name ("Blitz", "Säure"); lang (String) = language of the text: terms of another
##       language only link when written with a capital (no German "blind" in English text) and lose a tie.
func find(text: String, opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _terms.is_empty() or text.is_empty():
		return out
	var low := text.to_lower().replace("’", "'")
	var words := word_rx().search_all(low)
	var bare_ok := bool(opts.get("damage_words", false))
	var want_lang := str(opts.get("lang", ""))
	var n := words.size()
	var i := 0
	while i < n:
		var w: RegExMatch = words[i]
		var tok := w.get_string()
		var capital := _is_capital(text, w.get_start())
		var best: Dictionary = {}
		var best_j := -1
		var lists: Array = []
		var l0: Variant = _keys.get(tok.left(KEY_LEN))
		if l0 != null:
			lists.append(l0)
		for sl: int in _short_lens:
			if tok.length() > sl:
				var ls: Variant = _keys.get(tok.left(sl))
				if ls != null:
					lists.append(ls)
		var sentence_start := _sentence_start(text, w.get_start())
		for lst: Array in lists:
			for t: Dictionary in lst:
				var foreign := not want_lang.is_empty() and str(t["lang"]) != want_lang
				if (bool(t["bare"]) and not bare_ok) or (bool(t["cap"]) and not capital) or (foreign and not bool(t["cap"])):
					continue
				if bool(t["verb"]) and (sentence_start or (i > 0 and ARTICLES_DE.has((words[i - 1] as RegExMatch).get_string()))):
					continue
				# a condition / damage adjective written with a capital inside a sentence only as its exact name
				# ("den Zustand Taub", not "eine Taube")
				var exact := not bool(t["cap"]) and capital and not sentence_start and (t["toks"] as PackedStringArray).size() == 1
				if exact and tok != (t["toks"] as PackedStringArray)[0]:
					continue
				var j := _match(t, words, i, low)
				if j < 0:
					continue
				if j > best_j or (j == best_j and _better_tie(t, best, bare_ok, want_lang)):
					best = t
					best_j = j
		if best.is_empty() and tok.length() >= 10:
			best = _compound(tok, capital)
			best_j = i if not best.is_empty() else -1
		if not best.is_empty():
			out.append({"start": w.get_start(), "end": (words[best_j] as RegExMatch).get_end(), "term": best})
			i = best_j + 1
			continue
		i += 1
	return out


## Two terms that cover the same words: the bare damage type wins with damage_words, the text's language wins.
static func _better_tie(t: Dictionary, best: Dictionary, bare_ok: bool, want_lang: String) -> bool:
	if best.is_empty():
		return true
	if bare_ok and bool(t["bare"]) != bool(best["bare"]):
		return bool(t["bare"])
	if not want_lang.is_empty() and (str(t["lang"]) == want_lang) != (str(best["lang"]) == want_lang):
		return str(t["lang"]) == want_lang
	return false


## Is the word at `at` the first of a sentence (text start, line start, after ". ", "! ", "? ")?
static func _sentence_start(text: String, at: int) -> bool:
	var i := at - 1
	while i >= 0 and (text[i] == " " or text[i] == "\t" or text[i] == "*" or text[i] == "_"):
		i -= 1
	return i < 0 or text[i] == "\n" or text[i] == "." or text[i] == "!" or text[i] == "?"


static func _is_capital(text: String, at: int) -> bool:
	var c := text.substr(at, 1)
	return c != c.to_lower()


## Index of the last word of `words` the term covers when it starts at word i, -1 if it does not match there.
func _match(t: Dictionary, words: Array[RegExMatch], i: int, low: String) -> int:
	var toks: PackedStringArray = t["toks"]
	var m := toks.size()
	if i + m > words.size():
		return -1
	var seps: PackedStringArray = t["seps"]
	var lang := str(t["lang"])
	var prev_end := 0
	for k in m:
		var wk: RegExMatch = words[i + k]
		if k > 0:
			var sep := low.substr(prev_end, wk.get_start() - prev_end)
			if not _sep_ok(sep, seps[k - 1]):
				return -1
		if not tok_matches(wk.get_string(), toks[k], lang, k == m - 1, bool(t["strict"])):
			return -1
		prev_end = wk.get_end()
	return i + m - 1


static func _sep_ok(text_sep: String, name_sep: String) -> bool:
	if text_sep.contains("\n"):
		return false
	if name_sep == " ":
		return not text_sep.is_empty() and text_sep.strip_edges().is_empty()
	return _collapse(text_sep) == name_sep


## Does a word of a text (lower case) stand for a word of a name (lower case)? German: endings added to every word, and
## the words before the last one may change their ending ("Kritischer Treffer" -> "kritischen Treffer"); strict = only the
## genitive. English: plural / possessive of the last word.
static func tok_matches(t: String, n: String, lang: String, last: bool, strict: bool = false) -> bool:
	if t == n:
		return true
	if lang == "de":
		if strict:
			return t == n + "s" or t == n + "es"
		if t.length() > n.length() and t.begins_with(n) and SUFFIX_DE.has(t.substr(n.length())):
			return true
		if last:
			return false
		for e: String in ENDINGS_DE:
			if n.ends_with(e):
				if n.length() - e.length() >= MIN_STEM:
					var stem := n.substr(0, n.length() - e.length())
					if t.begins_with(stem):
						var rest := t.substr(stem.length())
						return rest.is_empty() or SUFFIX_DE.has(rest)
				return false
		return false
	if not last:
		return false
	if t.length() > n.length() and t.begins_with(n) and SUFFIX_EN.has(t.substr(n.length())):
		return true
	if n.ends_with("ies") and n.length() > 4:
		var y := n.substr(0, n.length() - 3) + "y"
		return t == y or t == y + "'s"
	if n.ends_with("s") and not n.ends_with("ss") and n.length() > 3:
		var stem := n.substr(0, n.length() - 1)
		return t == stem or t == stem + "'s"
	if n.ends_with("y") and n.length() > 3:
		return t == n.substr(0, n.length() - 1) + "ies"
	return false


## German compounds: "Feuerschaden" (damage type), "Geschicklichkeitsrettungswurf" (a rule at the end of the word).
func _compound(tok: String, capital: bool) -> Dictionary:
	for ending: String in ["schadens", "schaden"]:
		if tok.ends_with(ending) and tok.length() > ending.length():
			var d: Variant = _damage_de.get(tok.substr(0, tok.length() - ending.length()))
			if d is Dictionary and not (d as Dictionary).is_empty():
				return d
			break
	if _tails.is_empty() or not capital:
		return {}
	for cut in [0, 1, 2]:
		var rest := tok.right(cut) if cut > 0 else ""
		if cut > 0 and not SUFFIX_DE.has(rest):
			continue
		var body := tok.substr(0, tok.length() - cut)
		var lst: Variant = _tails.get(body.right(KEY_LEN))
		if lst == null:
			continue
		for t: Dictionary in lst:
			var name := (t["toks"] as PackedStringArray)[0]
			if body.length() - name.length() >= 3 and body.ends_with(name):
				return t
	return {}


## The target of a term: the first one of the wanted game system, else the best one. self_id never.
static func pick(term: Dictionary, system: String = "", self_id: String = "") -> Dictionary:
	var first := {}
	for t: Dictionary in term.get("targets", []):
		if str(t["id"]) == self_id and not self_id.is_empty():
			continue
		if first.is_empty():
			first = t
		if not system.is_empty() and str(t["system"]) == system:
			return t
	return first
